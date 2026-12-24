--!strict
-- Classic sword combat, decided entirely on the server.
--
-- The client is allowed to say exactly one thing: "I pressed the mouse, and it
-- was a slash or a lunge". It does not send a target, a damage number, or a
-- position. The server runs the hitbox, so the worst an exploiter can do is
-- swing at the legal rate while standing somewhere legal.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local Types = require(Shared:WaitForChild("Types"))
local Character = require(Shared:WaitForChild("Util"):WaitForChild("Character"))

local StatsService = require(script.Parent:WaitForChild("StatsService"))

type SwingKind = Types.SwingKind

type SwingState = {
	lastSlash: number,
	lastLunge: number,
	-- Rolling count for the hard spam ceiling, reset every second.
	windowStart: number,
	windowCount: number,
}

type DamageRecord = {
	attacker: Player,
	kind: SwingKind,
	at: number,
}

local STATS = Config.SWORD
local ASSETS = Config.ASSETS

-- How long after a hit the attacker still gets the kill credit.
local CREDIT_WINDOW = 10

local SwordService = {}

local combatEnabled = false
local swingState: { [Player]: SwingState } = {}
local lastDamagedBy: { [Player]: DamageRecord } = {}

local requestSwing: RemoteEvent
local swingEffect: RemoteEvent
local hitConfirm: RemoteEvent
local killFeed: RemoteEvent

--------------------------------------------------------------------------------
-- Tool construction
--------------------------------------------------------------------------------

-- Built in code so the game runs with no uploaded assets. Replace the parts
-- with a MeshPart handle whenever you have a model you like.
local function buildSword(): Tool
	local tool = Instance.new("Tool")
	tool.Name = "Sword"
	tool.ToolTip = "Click to slash, double-click to lunge"
	tool.RequiresHandle = true
	tool.CanBeDropped = false
	-- Pushes the handle forward out of the fist. The blade runs along the
	-- handle's local Z, so no rotation is needed. Nudge this if the grip looks
	-- off on your rig.
	tool.Grip = CFrame.new(0, 0, -2)

	local handle = Instance.new("Part")
	handle.Name = "Handle"
	handle.Size = Vector3.new(0.2, 1, 5)
	handle.Material = Enum.Material.Metal
	handle.Color = Color3.fromRGB(190, 195, 205)
	handle.CanCollide = false
	handle.Massless = true
	handle.TopSurface = Enum.SurfaceType.Smooth
	handle.BottomSurface = Enum.SurfaceType.Smooth
	handle.Parent = tool

	local guard = Instance.new("Part")
	guard.Name = "Guard"
	guard.Size = Vector3.new(0.3, 2, 0.4)
	guard.Material = Enum.Material.Metal
	guard.Color = Color3.fromRGB(120, 95, 50)
	guard.CanCollide = false
	guard.Massless = true
	guard.Parent = tool

	-- Position first: a WeldConstraint captures the offset when it is enabled,
	-- so moving the part afterwards would drag the weld with it.
	guard.CFrame = handle.CFrame * CFrame.new(0, 0, 2.2)

	local weld = Instance.new("WeldConstraint")
	weld.Part0 = handle
	weld.Part1 = guard
	weld.Parent = guard

	local sounds: { [string]: string } = {
		SlashSound = ASSETS.SOUND_SLASH,
		LungeSound = ASSETS.SOUND_LUNGE,
		UnsheathSound = ASSETS.SOUND_UNSHEATH,
	}

	for name, id in sounds do
		local sound = Instance.new("Sound")
		sound.Name = name
		sound.SoundId = id
		sound.Volume = 0.6
		sound.Parent = handle
	end

	return tool
end

--------------------------------------------------------------------------------
-- Hit detection
--------------------------------------------------------------------------------

-- True when nothing solid sits between the two rigs. Stops swings that would
-- otherwise reach through a wall the hitbox happens to overlap.
local function hasLineOfSight(from: Character.Rig, to: Character.Rig): boolean
	local origin = from.root.Position
	local direction = to.root.Position - origin
	if direction.Magnitude < 0.1 then
		return true
	end

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = Character.parts(from.character)
	params.RespectCanCollide = true

	local result = workspace:Raycast(origin, direction, params)
	if not result then
		return true
	end

	return result.Instance:IsDescendantOf(to.character)
end

-- Every living enemy rig inside the swing box in front of `attacker`.
local function findTargets(attacker: Player, rig: Character.Rig): { Character.Rig }
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = Character.parts(rig.character)
	params.MaxParts = 50

	local box = rig.root.CFrame * CFrame.new(0, 0, -STATS.hitboxReach)
	local overlapping = workspace:GetPartBoundsInBox(box, STATS.hitboxSize, params)

	local seen: { [Model]: true } = {}
	local targets: { Character.Rig } = {}

	for _, part in overlapping do
		local model = part:FindFirstAncestorOfClass("Model")
		if not model or seen[model] then
			continue
		end

		local victim = Players:GetPlayerFromCharacter(model)
		if not victim or victim == attacker then
			continue
		end

		local victimRig = Character.rig(model)
		if not victimRig then
			continue
		end

		seen[model] = true

		-- A ForceField means spawn protection; leave them alone.
		if model:FindFirstChildOfClass("ForceField") then
			continue
		end

		if hasLineOfSight(rig, victimRig) then
			table.insert(targets, victimRig)
		end
	end

	return targets
end

--------------------------------------------------------------------------------
-- Swing handling
--------------------------------------------------------------------------------

local function stateFor(player: Player): SwingState
	local existing = swingState[player]
	if existing then
		return existing
	end

	local fresh: SwingState = {
		lastSlash = 0,
		lastLunge = 0,
		windowStart = os.clock(),
		windowCount = 0,
	}
	swingState[player] = fresh
	return fresh
end

-- Returns false when the request arrived too soon. We silently drop rather than
-- kick: a laggy client and an exploiter look identical from here.
local function consumeCooldown(player: Player, kind: SwingKind): boolean
	local state = stateFor(player)
	local now = os.clock()

	if now - state.windowStart >= 1 then
		state.windowStart = now
		state.windowCount = 0
	end

	state.windowCount += 1
	if state.windowCount > Config.MAX_SWINGS_PER_SECOND then
		return false
	end

	if kind == "Lunge" then
		if now - state.lastLunge < STATS.lungeCooldown then
			return false
		end
		state.lastLunge = now
		-- A lunge also blocks the next slash, same as the classic sword.
		state.lastSlash = now
		return true
	end

	if now - state.lastSlash < STATS.slashCooldown then
		return false
	end
	state.lastSlash = now
	return true
end

-- Pushes the attacker forward and slightly up for the duration of the thrust.
--
-- Done with a LinearVelocity rather than by setting AssemblyLinearVelocity
-- directly: the character's physics are owned by its own client, which would
-- simply overwrite a velocity the server assigned. A constraint replicates and
-- is simulated there.
local function applyLungeImpulse(rig: Character.Rig)
	local attachment = Instance.new("Attachment")
	attachment.Name = "LungeAttachment"
	attachment.Parent = rig.root

	local push = Instance.new("LinearVelocity")
	push.Name = "LungeImpulse"
	push.Attachment0 = attachment
	push.RelativeTo = Enum.ActuatorRelativeTo.World
	push.MaxForce = 1e5
	push.VectorVelocity = rig.root.CFrame.LookVector * STATS.lungeVelocity
		+ Vector3.new(0, STATS.lungeVelocity * 0.35, 0)
	push.Parent = rig.root

	task.delay(0.18, function()
		push:Destroy()
		attachment:Destroy()
	end)
end

local function onSwingRequested(player: Player, rawKind: unknown)
	-- Validate the one value the client is trusted to send.
	if rawKind ~= "Slash" and rawKind ~= "Lunge" then
		return
	end
	local kind: SwingKind = rawKind :: SwingKind

	if not combatEnabled then
		return
	end

	local rig = Character.rig(player.Character)
	if not rig then
		return
	end

	-- The sword must actually be equipped, not merely owned.
	local tool = rig.character:FindFirstChild("Sword")
	if not tool or not tool:IsA("Tool") then
		return
	end

	if not consumeCooldown(player, kind) then
		return
	end

	-- Everyone sees the swing, hit or miss.
	swingEffect:FireAllClients(rig.character, kind)

	if kind == "Lunge" then
		applyLungeImpulse(rig)
		-- The classic lunge lands at the end of the thrust, not the start.
		task.wait(0.15)
		rig = Character.rig(player.Character) or rig
		if not Character.isAlive(player.Character) then
			return
		end
	end

	local damage = if kind == "Lunge" then STATS.lungeDamage else STATS.slashDamage
	local targets = findTargets(player, rig)

	for _, target in targets do
		local victim = Players:GetPlayerFromCharacter(target.character)
		if not victim then
			continue
		end

		lastDamagedBy[victim] = { attacker = player, kind = kind, at = os.clock() }
		target.humanoid:TakeDamage(damage)
		hitConfirm:FireClient(player, target.character, kind)
	end
end

--------------------------------------------------------------------------------
-- Death and credit
--------------------------------------------------------------------------------

local function onDied(victim: Player)
	local record = lastDamagedBy[victim]
	lastDamagedBy[victim] = nil

	if not record then
		return
	end
	if os.clock() - record.at > CREDIT_WINDOW then
		return
	end

	local killer = record.attacker
	if killer == victim or killer.Parent == nil then
		return
	end

	StatsService.addKill(killer)

	local entry: Types.KillFeedEntry = {
		killer = killer.DisplayName,
		victim = victim.DisplayName,
		kind = record.kind,
	}
	killFeed:FireAllClients(entry)
end

local function watchCharacter(player: Player, character: Model)
	local humanoid = character:WaitForChild("Humanoid", 10)
	if not humanoid or not humanoid:IsA("Humanoid") then
		return
	end

	local connection: RBXScriptConnection
	connection = humanoid.Died:Connect(function()
		connection:Disconnect()
		onDied(player)
	end)

	-- Deliberately no sword on respawn: RoundService decides who is armed, so
	-- a player eliminated mid-match respawns in the lobby as a spectator.
end

--------------------------------------------------------------------------------
-- Public API, called by RoundService
--------------------------------------------------------------------------------

function SwordService.giveSword(player: Player)
	local character = player.Character
	if not character then
		return
	end

	local backpack = player:FindFirstChildOfClass("Backpack")
	if not backpack then
		return
	end

	if character:FindFirstChild("Sword") or backpack:FindFirstChild("Sword") then
		return
	end

	local tool = buildSword()
	tool.Parent = backpack

	-- Equip it for them. A sword left in the hotbar means the round starts with
	-- everyone unarmed until they think to press 1.
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid:EquipTool(tool)
	end
end

function SwordService.removeSword(player: Player)
	-- Checked one at a time rather than as a list: Luau arrays are invariant,
	-- so a `{ Model?, Backpack? }` literal does not type-check in strict mode.
	local function clear(container: Instance?)
		if not container then
			return
		end

		local tool = container:FindFirstChild("Sword")
		if tool then
			tool:Destroy()
		end
	end

	clear(player.Character)
	clear(player:FindFirstChildOfClass("Backpack"))
end

function SwordService.setCombatEnabled(enabled: boolean)
	combatEnabled = enabled
end

function SwordService.init()
	requestSwing = Remotes.get("RequestSwing")
	swingEffect = Remotes.get("SwingEffect")
	hitConfirm = Remotes.get("HitConfirm")
	killFeed = Remotes.get("KillFeed")
end

function SwordService.start()
	requestSwing.OnServerEvent:Connect(onSwingRequested)

	local function track(player: Player)
		player.CharacterAdded:Connect(function(character)
			watchCharacter(player, character)
		end)
		if player.Character then
			watchCharacter(player, player.Character)
		end
	end

	for _, player in Players:GetPlayers() do
		track(player)
	end
	Players.PlayerAdded:Connect(track)

	Players.PlayerRemoving:Connect(function(player)
		swingState[player] = nil
		lastDamagedBy[player] = nil
		for victim, record in lastDamagedBy do
			if record.attacker == player then
				lastDamagedBy[victim] = nil
			end
		end
	end)
end

return SwordService
