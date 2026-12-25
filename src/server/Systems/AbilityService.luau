--!strict
-- The Owner Sword's six abilities: Shockwave, Blink, Lightning, Freeze, Divine
-- Shield and Meteor.
--
-- Only the owner can use them, and only while holding the Owner Sword. Both
-- are checked here on every use, with each ability's cooldown; the client
-- sends nothing but the ability's id. Nobody standing on the plaza, or under
-- spawn protection, is ever touched. Damage goes through SwordService, so a
-- kill from an ability is the owner's kill like any other.
--
-- The server does what matters -- damage, knockback, freezing, teleporting --
-- and tells every client to draw the effect (AbilityController), so the
-- visuals are smooth on every screen.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local Character = require(Shared:WaitForChild("Util"):WaitForChild("Character"))

local ArenaService = require(script.Parent:WaitForChild("ArenaService"))
local SwordService = require(script.Parent:WaitForChild("SwordService"))

local ABILITIES = Config.ABILITIES

type Rig = Character.Rig
type Target = { player: Player, rig: Rig, distance: number }

local AbilityService = {}

local useAbility: RemoteEvent
local abilityReply: RemoteEvent
local abilityEffect: RemoteEvent

local byId: { [string]: Config.AbilityInfo } = {}
for _, info in ABILITIES.LIST do
	byId[info.id] = info
end

-- When each of a player's abilities is next ready.
local readyAt: { [Player]: { [string]: number } } = {}

--------------------------------------------------------------------------------
-- Helpers
--------------------------------------------------------------------------------

-- The owner's rig, if they are the owner, alive, and holding the Owner Sword.
local function ownerRig(player: Player): Rig?
	if player:GetAttribute("IsOwner") ~= true then
		return nil
	end
	local rig = Character.rig(player.Character)
	if not rig then
		return nil
	end
	local tool = rig.character:FindFirstChild("Sword")
	if not tool or not tool:IsA("Tool") or tool:GetAttribute("SwordId") ~= "Owner" then
		return nil
	end
	return rig
end

-- Everyone else within `radius` of `at` who can be hurt: alive, off the
-- plaza, not under a forcefield. Nearest first.
local function targetsNear(owner: Player, at: Vector3, radius: number): { Target }
	local found: { Target } = {}
	for _, other in Players:GetPlayers() do
		if other == owner then
			continue
		end
		local rig = Character.rig(other.Character)
		if not rig or rig.character:FindFirstChildOfClass("ForceField") then
			continue
		end
		local position = rig.root.Position
		if ArenaService.isSafe(position) then
			continue
		end
		local distance = (position - at).Magnitude
		if distance <= radius then
			table.insert(found, { player = other, rig = rig, distance = distance })
		end
	end
	table.sort(found, function(a, b)
		return a.distance < b.distance
	end)
	return found
end

-- Which way the owner faces, flat along the ground.
local function facing(rig: Rig): Vector3
	local look = rig.root.CFrame.LookVector
	local flat = Vector3.new(look.X, 0, look.Z)
	if flat.Magnitude < 0.01 then
		return Vector3.new(0, 0, -1)
	end
	return flat.Unit
end

-- Throws a character for a moment. A character's physics run on its own
-- player's machine, so the push is a LinearVelocity placed in it, which that
-- machine obeys, rather than a velocity set here that it would ignore.
local function push(rig: Rig, velocity: Vector3, seconds: number)
	local attachment = Instance.new("Attachment")
	attachment.Name = "AbilityPush"
	attachment.Parent = rig.root
	local mover = Instance.new("LinearVelocity")
	mover.Name = "AbilityPush"
	mover.Attachment0 = attachment
	mover.RelativeTo = Enum.ActuatorRelativeTo.World
	mover.MaxForce = 1e6
	mover.VectorVelocity = velocity
	mover.Parent = rig.root
	task.delay(seconds, function()
		mover:Destroy()
		attachment:Destroy()
	end)
end

-- Pulls a point back toward the middle until it is inside the dome.
local function keepInside(from: Vector3, to: Vector3): Vector3
	local point = to
	for _ = 1, 8 do
		if ArenaService.isInArena(point) then
			return point
		end
		point = from + (point - from) * 0.6
	end
	return from
end

local function effect(id: string, data: { [string]: any })
	abilityEffect:FireAllClients(id, data)
end

--------------------------------------------------------------------------------
-- The abilities. Each returns whether it went off, and a message.
--------------------------------------------------------------------------------

type Ability = (owner: Player, rig: Rig) -> (boolean, string)

local RUN: { [string]: Ability } = {}

RUN.Shockwave = function(owner, rig)
	local origin = rig.root.Position
	local hit = 0
	for _, target in targetsNear(owner, origin, ABILITIES.SHOCKWAVE_RADIUS) do
		if SwordService.dealDamage(owner, target.player, ABILITIES.SHOCKWAVE_DAMAGE, "Lunge") then
			hit += 1
		end
		local away = target.rig.root.Position - origin
		away = Vector3.new(away.X, 0, away.Z)
		local direction = if away.Magnitude > 0.1 then away.Unit else facing(rig)
		push(target.rig, direction * 75 + Vector3.new(0, 38, 0), 0.25)
	end
	effect("Shockwave", { at = origin, radius = ABILITIES.SHOCKWAVE_RADIUS })
	return true, if hit > 0 then `Shockwave hit {hit}.` else "Shockwave!"
end

RUN.Blink = function(owner, rig)
	local from = rig.root.Position
	local direction = facing(rig)
	local distance = ABILITIES.BLINK_DISTANCE

	-- Stop short of anything solid in the way.
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { rig.character }
	params.RespectCanCollide = true
	local hit = workspace:Raycast(from, direction * distance, params)
	if hit then
		distance = math.max(0, hit.Distance - 2.5)
	end

	local to = keepInside(from, from + direction * distance)
	rig.character:PivotTo(CFrame.lookAt(to, to + direction))
	effect("Blink", { from = from, to = to })
	return true, "Blink!"
end

RUN.Lightning = function(owner, rig)
	local target = targetsNear(owner, rig.root.Position, ABILITIES.LIGHTNING_RANGE)[1]
	if not target then
		return false, "Nobody to strike within 60 studs."
	end
	SwordService.dealDamage(owner, target.player, ABILITIES.LIGHTNING_DAMAGE, "Slash")
	effect("Lightning", { at = target.rig.root.Position })
	return true, `Struck {target.player.DisplayName}!`
end

-- Frozen players keep their own speeds here, so a second freeze does not
-- overwrite them with zeros.
local frozen: { [Humanoid]: { walk: number, jump: number, height: number, untilAt: number } } = {}

local function freeze(rig: Rig, seconds: number)
	local humanoid = rig.humanoid
	local untilAt = os.clock() + seconds
	local was = frozen[humanoid]
	if was then
		was.untilAt = untilAt
	else
		frozen[humanoid] = {
			walk = humanoid.WalkSpeed,
			jump = humanoid.JumpPower,
			height = humanoid.JumpHeight,
			untilAt = untilAt,
		}
		humanoid.WalkSpeed = 0
		humanoid.JumpPower = 0
		humanoid.JumpHeight = 0

		local ice = Instance.new("Highlight")
		ice.Name = "Frozen"
		ice.FillColor = Color3.fromRGB(150, 220, 255)
		ice.FillTransparency = 0.45
		ice.OutlineColor = Color3.fromRGB(220, 245, 255)
		ice.Parent = rig.character
	end

	task.delay(seconds, function()
		local state = frozen[humanoid]
		if not state or os.clock() < state.untilAt - 0.01 then
			return
		end
		frozen[humanoid] = nil
		if humanoid.Parent then
			humanoid.WalkSpeed = state.walk
			humanoid.JumpPower = state.jump
			humanoid.JumpHeight = state.height
		end
		local ice = rig.character:FindFirstChild("Frozen")
		if ice then
			ice:Destroy()
		end
	end)
end

RUN.Freeze = function(owner, rig)
	local origin = rig.root.Position
	local count = 0
	for _, target in targetsNear(owner, origin, ABILITIES.FREEZE_RADIUS) do
		freeze(target.rig, ABILITIES.FREEZE_SECONDS)
		count += 1
	end
	effect("Freeze", { at = origin, radius = ABILITIES.FREEZE_RADIUS })
	return true, if count > 0 then `Froze {count}.` else "Freeze!"
end

RUN.Shield = function(_owner, rig)
	rig.humanoid.Health = rig.humanoid.MaxHealth
	local old = rig.character:FindFirstChild("DivineShield")
	if old then
		old:Destroy()
	end
	local shield = Instance.new("ForceField")
	shield.Name = "DivineShield"
	shield.Visible = true
	shield.Parent = rig.character
	task.delay(ABILITIES.SHIELD_SECONDS, function()
		if shield.Parent then
			shield:Destroy()
		end
	end)
	effect("Shield", { character = rig.character, seconds = ABILITIES.SHIELD_SECONDS })
	return true, "Divine Shield!"
end

RUN.Meteor = function(owner, rig)
	local from = rig.root.Position
	local ahead = keepInside(from, from + facing(rig) * ABILITIES.METEOR_DISTANCE)
	local ground = Vector3.new(ahead.X, ArenaService.floorTop(), ahead.Z)
	effect(
		"Meteor",
		{ at = ground, fall = ABILITIES.METEOR_FALL, radius = ABILITIES.METEOR_RADIUS }
	)

	task.delay(ABILITIES.METEOR_FALL, function()
		for _, target in targetsNear(owner, ground, ABILITIES.METEOR_RADIUS) do
			SwordService.dealDamage(owner, target.player, ABILITIES.METEOR_DAMAGE, "Lunge")
			local away = target.rig.root.Position - ground
			away = Vector3.new(away.X, 0, away.Z)
			local direction = if away.Magnitude > 0.1 then away.Unit else Vector3.new(0, 0, 1)
			push(target.rig, direction * 40 + Vector3.new(0, 30, 0), 0.2)
		end
	end)
	return true, "Meteor incoming!"
end

--------------------------------------------------------------------------------
-- Using one
--------------------------------------------------------------------------------

-- Returns whether it went off and the message for the owner. Exposed so the
-- smoke test can call it directly.
function AbilityService.use(player: Player, rawId: unknown): (boolean, string)
	if typeof(rawId) ~= "string" then
		return false, "Unknown ability."
	end
	local info = byId[rawId]
	local run = RUN[rawId]
	if not info or not run then
		return false, "Unknown ability."
	end
	if player:GetAttribute("IsOwner") ~= true then
		return false, "Only the owner has abilities."
	end
	local rig = ownerRig(player)
	if not rig then
		return false, "Hold the Owner Sword to use abilities."
	end

	local times = readyAt[player]
	if not times then
		times = {}
		readyAt[player] = times
	end
	local now = os.clock()
	local ready = times[info.id] or 0
	if now < ready then
		return false, `{info.name} is ready in {math.ceil(ready - now)}s.`
	end

	local ok, message = run(player, rig)
	if ok then
		times[info.id] = now + info.cooldown
	end
	return ok, message
end

-- Seconds until an ability is ready, for the reply.
function AbilityService.cooldownLeft(player: Player, id: string): number
	local times = readyAt[player]
	local ready = if times then times[id] else nil
	if not ready then
		return 0
	end
	return math.max(0, ready - os.clock())
end

function AbilityService.init()
	useAbility = Remotes.get("UseAbility")
	abilityReply = Remotes.get("AbilityReply")
	abilityEffect = Remotes.get("AbilityEffect")
end

function AbilityService.start()
	useAbility.OnServerEvent:Connect(function(player: Player, rawId: unknown)
		local ok, message = AbilityService.use(player, rawId)
		local id = if typeof(rawId) == "string" then rawId else ""
		abilityReply:FireClient(player, id, ok, message, AbilityService.cooldownLeft(player, id))
	end)

	Players.PlayerRemoving:Connect(function(player)
		readyAt[player] = nil
	end)
end

return AbilityService
