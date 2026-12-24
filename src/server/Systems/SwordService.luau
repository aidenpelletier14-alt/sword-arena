--!strict
-- Free-for-all sword combat, decided entirely on the server.
--
-- The client is allowed to say two things: "I pressed the mouse, and it was a
-- slash or a lunge", and "I'd like sword X". It does not send a target, a
-- position, a damage number, or a price. Sword stats and costs are read from
-- Config server-side, and the hitbox runs here, so the worst an exploiter can
-- do is swing at the legal rate while standing somewhere legal.

local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local Types = require(Shared:WaitForChild("Types"))
local Character = require(Shared:WaitForChild("Util"):WaitForChild("Character"))

local ArenaService = require(script.Parent:WaitForChild("ArenaService"))
local StatsService = require(script.Parent:WaitForChild("StatsService"))
local TimeService = require(script.Parent:WaitForChild("TimeService"))

type SwingKind = Types.SwingKind
type SwordStats = Config.SwordStats

type SwingState = {
	lastSlash: number,
	lastLunge: number,
	windowStart: number,
	windowCount: number,
}

type DamageRecord = {
	attacker: Player,
	kind: SwingKind,
	at: number,
}

local ASSETS = Config.ASSETS
local COMBAT = Config.COMBAT

-- How long after a hit the attacker still gets the kill credit.
local CREDIT_WINDOW = 10

local SwordService = {}

local swingState: { [Player]: SwingState } = {}
local lastDamagedBy: { [Player]: DamageRecord } = {}
local chosenSword: { [Player]: string } = {}
local owned: { [Player]: { [string]: boolean } } = {}
local burnUntil: { [Player]: number } = {}

-- Id -> stats, built once from the Config array so lookups are O(1) and an
-- unknown id from a client is simply nil.
local byId: { [string]: SwordStats } = {}
for _, stats in Config.SWORDS do
	byId[stats.id] = stats
end

local requestSwing: RemoteEvent
local requestSword: RemoteEvent
local swingEffect: RemoteEvent
local hitConfirm: RemoteEvent
local playerState: RemoteEvent
local notice: RemoteEvent
local killFeed: RemoteEvent

local function statsFor(player: Player): SwordStats
	local id = chosenSword[player] or Config.DEFAULT_SWORD
	return byId[id] or byId[Config.DEFAULT_SWORD]
end

local function ownedBy(player: Player): { [string]: boolean }
	local existing = owned[player]
	if existing then
		return existing
	end

	-- Written as an early return rather than `if not set then set = {} end`:
	-- inside that branch Luau narrows the variable to nil, and assigning a
	-- table to it is a type error.
	local set: { [string]: boolean } = {}

	-- Free swords are owned from the start.
	for _, stats in Config.SWORDS do
		if stats.cost <= 0 then
			set[stats.id] = true
		end
	end

	owned[player] = set
	return set
end

--------------------------------------------------------------------------------
-- State replication
--------------------------------------------------------------------------------

local function pushState(player: Player)
	if player.Parent == nil then
		return
	end

	local ownedList: { string } = {}
	for id, has in ownedBy(player) do
		if has then
			table.insert(ownedList, id)
		end
	end
	table.sort(ownedList)

	local snapshot: Types.PlayerSnapshot = {
		time = math.floor(TimeService.totalFor(player)),
		multiplier = TimeService.multiplierFor(player),
		aliveFor = TimeService.aliveForSeconds(player),
		alive = Character.isAlive(player.Character),
		safe = (function(): boolean
			local rig = Character.rig(player.Character)
			return rig ~= nil and ArenaService.isSafe(rig.root.Position)
		end)(),
		owned = ownedList,
		equipped = chosenSword[player] or Config.DEFAULT_SWORD,
	}
	playerState:FireClient(player, snapshot)
end

--------------------------------------------------------------------------------
-- Tool construction
--------------------------------------------------------------------------------

-- The sword is assembled from parts at runtime so the game needs no uploaded
-- meshes. Local axes: the blade runs along -Z, out of the fist. The Handle is
-- the grip itself, which is why Tool.Grip is near-identity -- the hand closes
-- where a hand actually would.
--
-- Swap the whole thing for a MeshPart named Handle when you have a model you
-- like; nothing else in the file cares how the sword is shaped.
local function buildSword(stats: SwordStats): Tool
	local tool = Instance.new("Tool")
	tool.Name = "Sword"
	tool.ToolTip = `{stats.displayName} — click to slash, double-click to lunge`
	tool.RequiresHandle = true
	tool.CanBeDropped = false
	-- Blade up, not out. With an identity grip the handle's -Z (the blade)
	-- lies along the hand's -Z, which points forward -- so the sword stuck
	-- straight out of the fist. Rolling the grip a quarter turn about X maps
	-- that -Z onto the hand's +Y, and the sword stands upright in the hand.
	-- For a readier-looking pose, add a few degrees back: math.rad(15).
	tool.Grip = CFrame.Angles(-math.pi / 2, 0, 0)
	tool:SetAttribute("SwordId", stats.id)

	local handle = Instance.new("Part")
	handle.Name = "Handle"
	handle.Size = Vector3.new(0.36, 0.46, 1.7)
	handle.Material = Enum.Material.SmoothPlastic
	handle.Color = stats.gripColor
	handle.CanCollide = false
	handle.Massless = true
	handle.TopSurface = Enum.SurfaceType.Smooth
	handle.BottomSurface = Enum.SurfaceType.Smooth
	handle.Parent = tool

	-- Every other piece is positioned relative to the handle and welded. The
	-- CFrame must be set before the WeldConstraint is enabled, or the weld
	-- captures the wrong offset.
	local function piece(name: string, size: Vector3, offset: CFrame, color: Color3): Part
		local part = Instance.new("Part")
		part.Name = name
		part.Size = size
		part.Color = color
		part.Material = stats.bladeMaterial
		part.CanCollide = false
		part.Massless = true
		part.TopSurface = Enum.SurfaceType.Smooth
		part.BottomSurface = Enum.SurfaceType.Smooth
		part.CFrame = handle.CFrame * offset
		part.Parent = tool

		local weld = Instance.new("WeldConstraint")
		weld.Part0 = handle
		weld.Part1 = part
		weld.Parent = part

		return part
	end

	-- Grip wrap: bands across the handle, like a bound leather hilt.
	for index = -1, 1 do
		local band = piece(
			`GripBand{index + 2}`,
			Vector3.new(0.42, 0.52, 0.13),
			CFrame.new(0, 0, index * 0.45),
			stats.gripBandColor
		)
		band.Material = Enum.Material.SmoothPlastic
	end

	local pommel =
		piece("Pommel", Vector3.new(0.6, 0.6, 0.4), CFrame.new(0, 0, 0.95), stats.guardColor)
	pommel.Shape = Enum.PartType.Ball
	pommel.Material = Enum.Material.Metal

	-- Crossguard, with the ends angled forward so it reads as curved rather
	-- than as a plain bar.
	local guard =
		piece("Guard", Vector3.new(0.24, 2.3, 0.46), CFrame.new(0, 0, -0.98), stats.guardColor)
	guard.Material = Enum.Material.Metal

	for _, side in { -1, 1 } do
		local wing = piece(
			`GuardWing{if side < 0 then "L" else "R"}`,
			Vector3.new(0.24, 0.62, 0.42),
			CFrame.new(0, side * 1.08, -1.08) * CFrame.Angles(math.rad(side * -28), 0, 0),
			stats.guardColor
		)
		wing.Material = Enum.Material.Metal
	end

	-- Ricasso: the short unsharpened stub where the blade meets the guard.
	piece("Ricasso", Vector3.new(0.2, 0.64, 0.5), CFrame.new(0, 0, -1.35), stats.bladeColor)

	local blade =
		piece("Blade", Vector3.new(0.17, 0.86, 4.5), CFrame.new(0, 0, -3.6), stats.bladeColor)

	-- Fuller: the groove down the middle, set a hair proud so it is visible
	-- against the blade rather than hidden inside it.
	local fuller =
		piece("Fuller", Vector3.new(0.19, 0.26, 4.0), CFrame.new(0, 0, -3.6), stats.accentColor)
	fuller.Material = Enum.Material.Metal

	-- Tip, tapered in three steps. Stacked boxes rather than a WedgePart:
	-- a wedge's slope direction is easy to get wrong and impossible to check
	-- without opening Studio, while this reads as a point from any angle.
	local taper = { { 0.66, 0.34 }, { 0.44, 0.3 }, { 0.22, 0.26 } }
	local tipZ = -5.85
	for index, step in taper do
		piece(
			`Tip{index}`,
			Vector3.new(0.17, step[1], step[2]),
			CFrame.new(0, 0, tipZ - (index - 1) * 0.28),
			stats.bladeColor
		)
	end

	if stats.chips then
		-- Pale breaks along the cutting edge.
		local chipSpots = { { -2.4, 0.34 }, { -3.7, -0.34 }, { -4.9, 0.3 } }
		for index, spot in chipSpots do
			local chip = piece(
				`Chip{index}`,
				Vector3.new(0.19, 0.3, 0.62),
				CFrame.new(0, spot[2], spot[1]) * CFrame.Angles(math.rad(14 * index), 0, 0),
				stats.gripBandColor
			)
			chip.Material = Enum.Material.SmoothPlastic
		end
	end

	if stats.flames then
		local fire = Instance.new("Fire")
		fire.Heat = 9
		fire.Size = 4
		fire.Color = Color3.fromRGB(255, 142, 48)
		fire.SecondaryColor = Color3.fromRGB(128, 22, 10)
		fire.Parent = blade
	end

	if stats.glowColor then
		local light = Instance.new("PointLight")
		light.Color = stats.glowColor
		light.Brightness = 2.5
		light.Range = 14
		light.Parent = blade
	end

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
-- Giving and taking
--------------------------------------------------------------------------------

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

function SwordService.giveSword(player: Player)
	local character = player.Character
	if not character then
		return
	end

	local backpack = player:FindFirstChildOfClass("Backpack")
	if not backpack then
		return
	end

	SwordService.removeSword(player)

	local tool = buildSword(statsFor(player))
	tool.Parent = backpack

	-- Equip it for them. A sword left in the hotbar means spawning unarmed
	-- until the player thinks to press 1.
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid:EquipTool(tool)
	end
end

--------------------------------------------------------------------------------
-- Hit detection
--------------------------------------------------------------------------------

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

local function findTargets(
	attacker: Player,
	rig: Character.Rig,
	stats: SwordStats
): { Character.Rig }
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = Character.parts(rig.character)
	params.MaxParts = 50

	local box = rig.root.CFrame * CFrame.new(0, 0, -stats.hitboxReach)
	local overlapping = workspace:GetPartBoundsInBox(box, stats.hitboxSize, params)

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

		-- So does standing on the plaza.
		if ArenaService.isSafe(victimRig.root.Position) then
			continue
		end

		if hasLineOfSight(rig, victimRig) then
			table.insert(targets, victimRig)
		end
	end

	return targets
end

--------------------------------------------------------------------------------
-- Sword effects
--------------------------------------------------------------------------------

-- Burn is refreshed, never stacked: a second hit extends the timer instead of
-- starting a parallel damage loop.
local function applyBurn(victim: Player, attacker: Player, stats: SwordStats)
	local perSecond = stats.burnDamagePerSecond
	local duration = stats.burnDuration
	if not perSecond or not duration then
		return
	end

	local alreadyBurning = (burnUntil[victim] or 0) > os.clock()
	burnUntil[victim] = os.clock() + duration

	if alreadyBurning then
		return
	end

	task.spawn(function()
		local rig = Character.rig(victim.Character)
		local flame: Fire? = nil
		if rig then
			local fire = Instance.new("Fire")
			fire.Heat = 12
			fire.Size = 6
			fire.Parent = rig.root
			flame = fire
		end

		while os.clock() < (burnUntil[victim] or 0) do
			task.wait(1)

			local current = Character.rig(victim.Character)
			if not current then
				break
			end

			-- Refresh the credit so a burn kill is attributed, not unassigned.
			lastDamagedBy[victim] = { attacker = attacker, kind = "Slash", at = os.clock() }
			current.humanoid:TakeDamage(perSecond)
		end

		burnUntil[victim] = nil
		if flame then
			flame:Destroy()
		end
	end)
end

local function applyLifesteal(attacker: Player, stats: SwordStats, damage: number)
	local fraction = stats.lifesteal
	if not fraction then
		return
	end

	local rig = Character.rig(attacker.Character)
	if not rig then
		return
	end

	rig.humanoid.Health = math.min(rig.humanoid.MaxHealth, rig.humanoid.Health + damage * fraction)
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

-- Returns false when the request arrived too soon. We silently drop rather
-- than kick: a laggy client and an exploiter look identical from here.
local function consumeCooldown(player: Player, kind: SwingKind, stats: SwordStats): boolean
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
		if now - state.lastLunge < stats.lungeCooldown then
			return false
		end
		state.lastLunge = now
		-- A lunge also blocks the next slash, same as the classic sword.
		state.lastSlash = now
		return true
	end

	if now - state.lastSlash < stats.slashCooldown then
		return false
	end
	state.lastSlash = now
	return true
end

local function applyLungeImpulse(rig: Character.Rig, stats: SwordStats)
	local attachment = Instance.new("Attachment")
	attachment.Name = "LungeAttachment"
	attachment.Parent = rig.root

	local push = Instance.new("LinearVelocity")
	push.Name = "LungeImpulse"
	push.Attachment0 = attachment
	push.RelativeTo = Enum.ActuatorRelativeTo.World
	push.MaxForce = 1e5
	push.VectorVelocity = rig.root.CFrame.LookVector * stats.lungeVelocity
		+ Vector3.new(0, stats.lungeVelocity * 0.35, 0)
	push.Parent = rig.root

	task.delay(0.18, function()
		push:Destroy()
		attachment:Destroy()
	end)
end

local function onSwingRequested(player: Player, rawKind: unknown)
	if rawKind ~= "Slash" and rawKind ~= "Lunge" then
		return
	end
	local kind: SwingKind = rawKind :: SwingKind

	local rig = Character.rig(player.Character)
	if not rig then
		return
	end

	-- No swinging from the plaza. Checked on the attacker as well as on each
	-- target, so you cannot stand in safety and reach out.
	if ArenaService.isSafe(rig.root.Position) then
		return
	end

	local tool = rig.character:FindFirstChild("Sword")
	if not tool or not tool:IsA("Tool") then
		return
	end

	-- Stats come from the tool in hand, not from whatever the player has since
	-- selected in the menu.
	local equippedId = tool:GetAttribute("SwordId")
	local stats = (typeof(equippedId) == "string" and byId[equippedId]) or statsFor(player)

	if not consumeCooldown(player, kind, stats) then
		return
	end

	-- Attacking gives up spawn protection; otherwise you could farm kills from
	-- inside a forcefield.
	local shield = rig.character:FindFirstChildOfClass("ForceField")
	if shield then
		shield:Destroy()
	end

	swingEffect:FireAllClients(rig.character, kind)

	if kind == "Lunge" then
		applyLungeImpulse(rig, stats)
		-- The classic lunge lands at the end of the thrust, not the start.
		task.wait(0.15)
		if not Character.isAlive(player.Character) then
			return
		end
		rig = Character.rig(player.Character) or rig
	end

	local damage = if kind == "Lunge" then stats.lungeDamage else stats.slashDamage
	local targets = findTargets(player, rig, stats)

	for _, target in targets do
		local victim = Players:GetPlayerFromCharacter(target.character)
		if not victim then
			continue
		end

		lastDamagedBy[victim] = { attacker = player, kind = kind, at = os.clock() }
		target.humanoid:TakeDamage(damage)

		applyBurn(victim, player, stats)
		applyLifesteal(player, stats, damage)

		hitConfirm:FireClient(player, target.character, kind)
	end
end

--------------------------------------------------------------------------------
-- Buying and equipping
--------------------------------------------------------------------------------

-- Shared by the shop panel and the plaza podiums: buy it if they do not own
-- it, then equip it. The price is read from Config here, never sent by the
-- client, so neither entry point can be talked into a discount.
local function equipOrBuy(player: Player, id: string)
	local stats = byId[id]
	if not stats then
		return
	end

	local set = ownedBy(player)

	if not set[stats.id] then
		-- Price comes from Config, never from the client.
		if not TimeService.trySpend(player, stats.cost) then
			local short = stats.cost - math.floor(TimeService.totalFor(player))
			notice:FireClient(player, `Need {short} more time for the {stats.displayName}`)
			return
		end

		set[stats.id] = true
		notice:FireClient(player, `Unlocked the {stats.displayName}`)
	end

	chosenSword[player] = stats.id

	if Character.isAlive(player.Character) then
		SwordService.giveSword(player)
	end

	pushState(player)
end

local function onSwordRequested(player: Player, rawId: unknown)
	if typeof(rawId) ~= "string" then
		return
	end
	equipOrBuy(player, rawId)
end

--------------------------------------------------------------------------------
-- Plaza podiums
--------------------------------------------------------------------------------

-- A stand per sword around the plaza: pedestal, the weapon itself held above
-- it, a sign, and a prompt to buy or equip. The prompt is handled on the
-- server, so walking up to a podium goes through exactly the same checks as
-- clicking the shop panel.
local function buildPodium(stats: SwordStats, stand: CFrame, parent: Instance)
	local model = Instance.new("Model")
	model.Name = `{stats.id}Podium`

	local base = Instance.new("Part")
	base.Name = "Base"
	base.Size = Vector3.new(7, 1.2, 7)
	base.CFrame = stand * CFrame.new(0, 0.6, 0)
	base.Anchored = true
	base.Color = Color3.fromRGB(44, 52, 70)
	base.Material = Enum.Material.Marble
	base.TopSurface = Enum.SurfaceType.Smooth
	base.BottomSurface = Enum.SurfaceType.Smooth
	base.Parent = model

	local column = Instance.new("Part")
	column.Name = "Column"
	column.Size = Vector3.new(2.6, 4.2, 2.6)
	column.CFrame = stand * CFrame.new(0, 3.3, 0)
	column.Anchored = true
	column.Color = Color3.fromRGB(62, 72, 96)
	column.Material = Enum.Material.Marble
	column.TopSurface = Enum.SurfaceType.Smooth
	column.BottomSurface = Enum.SurfaceType.Smooth
	column.Parent = model

	-- Light in the sword's own colour, washing up the column.
	local halo = Instance.new("Part")
	halo.Name = "Halo"
	halo.Size = Vector3.new(5, 0.3, 5)
	halo.CFrame = stand * CFrame.new(0, 5.5, 0)
	halo.Anchored = true
	halo.CanCollide = false
	halo.Transparency = 0.5
	halo.Color = stats.glowColor or stats.bladeColor
	halo.Material = Enum.Material.Neon
	halo.Parent = model

	local haloShape = Instance.new("SpecialMesh")
	haloShape.MeshType = Enum.MeshType.Cylinder
	haloShape.Scale = Vector3.new(0.06, 1, 1)
	haloShape.Parent = halo
	halo.CFrame = stand * CFrame.new(0, 5.5, 0) * CFrame.Angles(0, 0, math.rad(90))

	local light = Instance.new("PointLight")
	light.Color = stats.glowColor or Color3.fromRGB(190, 210, 240)
	light.Brightness = 3
	light.Range = 22
	light.Parent = halo

	-- The weapon itself, floating above the column, blade up. Built with the
	-- same function as the real thing, then anchored so it just hangs there.
	local display = buildSword(stats)
	local blade = Instance.new("Model")
	blade.Name = "Display"

	local handle = display:FindFirstChild("Handle")
	for _, child in display:GetChildren() do
		if child:IsA("BasePart") then
			child.Anchored = true
			child.CanCollide = false
			child.Parent = blade
		end
	end
	display:Destroy()

	if handle and handle:IsA("BasePart") then
		blade.PrimaryPart = handle
	end
	-- Rotate so the blade, which runs along -Z, points at the sky.
	blade:PivotTo(stand * CFrame.new(0, 8.5, 0) * CFrame.Angles(math.pi / 2, 0, 0))
	blade.Parent = model

	local sign = Instance.new("BillboardGui")
	sign.Name = "Sign"
	sign.Size = UDim2.fromScale(9, 3)
	sign.StudsOffsetWorldSpace = Vector3.new(0, 13.5, 0)
	sign.AlwaysOnTop = false
	sign.MaxDistance = 220
	sign.Adornee = column
	sign.Parent = column

	local title = Instance.new("TextLabel")
	title.BackgroundTransparency = 1
	title.Size = UDim2.fromScale(1, 0.55)
	title.Font = Enum.Font.GothamBold
	title.TextScaled = true
	title.TextColor3 = Color3.fromRGB(255, 255, 255)
	title.TextStrokeTransparency = 0.4
	title.Text = string.upper(stats.displayName)
	title.Parent = sign

	local price = Instance.new("TextLabel")
	price.BackgroundTransparency = 1
	price.Position = UDim2.fromScale(0, 0.55)
	price.Size = UDim2.fromScale(1, 0.45)
	price.Font = Enum.Font.GothamBold
	price.TextScaled = true
	price.TextStrokeTransparency = 0.5
	price.TextColor3 = if stats.cost > 0
		then Color3.fromRGB(255, 206, 92)
		else Color3.fromRGB(140, 235, 150)
	price.Text = if stats.cost > 0 then `{stats.cost} TIME` else "FREE"
	price.Parent = sign

	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "Take"
	prompt.ActionText = if stats.cost > 0 then "Buy / Equip" else "Equip"
	prompt.ObjectText = stats.displayName
	prompt.HoldDuration = 0.2
	prompt.MaxActivationDistance = 11
	prompt.RequiresLineOfSight = false
	prompt:SetAttribute("SwordId", stats.id)
	prompt.Parent = column

	model.Parent = parent
end

local function buildPodiums()
	local folder = ArenaService.arenaFolder()
	if not folder then
		warn("[SwordArena] no Arena folder; skipping sword podiums")
		return
	end

	local stands = ArenaService.podiumCFrames(#Config.SWORDS)
	for index, stats in Config.SWORDS do
		local stand = stands[index]
		if stand then
			buildPodium(stats, stand, folder)
		end
	end
end

--------------------------------------------------------------------------------
-- Death and credit
--------------------------------------------------------------------------------

local function onDied(victim: Player)
	local record = lastDamagedBy[victim]
	lastDamagedBy[victim] = nil
	burnUntil[victim] = nil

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

local function onCharacterAdded(player: Player, character: Model)
	local humanoid = character:WaitForChild("Humanoid", 10)
	if not humanoid or not humanoid:IsA("Humanoid") then
		return
	end

	local connection: RBXScriptConnection
	connection = humanoid.Died:Connect(function()
		connection:Disconnect()
		onDied(player)
		pushState(player)
	end)

	-- Brief immunity so you cannot be cut down the instant you appear. It is
	-- dropped early if you swing.
	if COMBAT.SPAWN_PROTECTION > 0 then
		local shield = Instance.new("ForceField")
		shield.Visible = true
		shield.Parent = character

		task.delay(COMBAT.SPAWN_PROTECTION, function()
			if shield.Parent then
				shield:Destroy()
			end
		end)
	end

	-- Free-for-all: everyone is armed, always.
	SwordService.giveSword(player)
	pushState(player)
end

--------------------------------------------------------------------------------
-- Lifecycle
--------------------------------------------------------------------------------

function SwordService.init()
	requestSwing = Remotes.get("RequestSwing")
	requestSword = Remotes.get("RequestSword")
	swingEffect = Remotes.get("SwingEffect")
	hitConfirm = Remotes.get("HitConfirm")
	playerState = Remotes.get("PlayerState")
	notice = Remotes.get("Notice")
	killFeed = Remotes.get("KillFeed")
end

function SwordService.start()
	requestSwing.OnServerEvent:Connect(onSwingRequested)
	requestSword.OnServerEvent:Connect(onSwordRequested)

	-- Podiums are built in start(), not init(), because they need the arena
	-- and the loader runs every init() before any start().
	buildPodiums()

	ProximityPromptService.PromptTriggered:Connect(function(prompt, player)
		local id = prompt:GetAttribute("SwordId")
		if typeof(id) == "string" then
			equipOrBuy(player, id)
		end
	end)

	-- The HUD is refreshed whenever the balance moves, so this system is the
	-- only one that talks to the client about player state.
	TimeService.onChanged(pushState)

	local function track(player: Player)
		chosenSword[player] = Config.DEFAULT_SWORD
		ownedBy(player)

		player.CharacterAdded:Connect(function(character)
			onCharacterAdded(player, character)
		end)
		if player.Character then
			onCharacterAdded(player, player.Character)
		end
	end

	for _, player in Players:GetPlayers() do
		track(player)
	end
	Players.PlayerAdded:Connect(track)

	Players.PlayerRemoving:Connect(function(player)
		swingState[player] = nil
		lastDamagedBy[player] = nil
		chosenSword[player] = nil
		owned[player] = nil
		burnUntil[player] = nil
		for victim, record in lastDamagedBy do
			if record.attacker == player then
				lastDamagedBy[victim] = nil
			end
		end
	end)
end

return SwordService
