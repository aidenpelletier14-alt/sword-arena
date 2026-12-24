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
-- meshes. Local axes: the blade runs along -Z, the blade's width along Y, its
-- thickness along X. The Handle is an invisible core at the centre of the
-- grip, so Tool.Grip only has to turn the sword upright.
--
-- Swap the whole thing for a MeshPart named Handle when you have a model you
-- like; nothing else in the file cares how the sword is shaped.

-- Lengths, in studs, measured along the sword from the middle of the grip.
local GRIP_LENGTH = 1.3
local BLADE_LENGTH = 3.7
local BLADE_WIDTH = 0.78
local TIP_LENGTH = 1.05
local GUARD_SPAN = 2.4

local function buildSword(stats: SwordStats): Tool
	local tool = Instance.new("Tool")
	tool.Name = "Sword"
	tool.ToolTip = `{stats.displayName} — click to slash, double-click for a heavy strike`
	tool.RequiresHandle = true
	tool.CanBeDropped = false
	-- Blade up, not out. With an identity grip the handle's -Z (the blade)
	-- lies along the hand's -Z, which points forward -- so the sword stuck
	-- straight out of the fist. Rolling the grip a quarter turn about X maps
	-- that -Z onto the hand's +Y, and the sword stands upright in the hand.
	tool.Grip = CFrame.Angles(-math.pi / 2, 0, 0)
	tool:SetAttribute("SwordId", stats.id)

	local handle = Instance.new("Part")
	handle.Name = "Handle"
	handle.Size = Vector3.new(0.4, 0.4, GRIP_LENGTH)
	handle.Transparency = 1
	handle.CanCollide = false
	handle.CanQuery = false
	handle.Massless = true
	handle.Parent = tool

	-- Every visible piece is positioned relative to the handle and welded. The
	-- CFrame must be set before the WeldConstraint is enabled, or the weld
	-- captures the wrong offset.
	local function piece(
		name: string,
		className: string,
		size: Vector3,
		offset: CFrame,
		color: Color3,
		material: Enum.Material
	): BasePart
		local part = Instance.new(className) :: BasePart
		part.Name = name
		part.Size = size
		part.Color = color
		part.Material = material
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.Massless = true
		part.CastShadow = false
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

	-- A cylinder's axis is its local X; a quarter turn about Y lays it along
	-- the sword's Z.
	local alongBlade = CFrame.Angles(0, math.pi / 2, 0)

	local function cylinder(
		name: string,
		length: number,
		diameter: number,
		z: number,
		color: Color3,
		material: Enum.Material
	)
		local part = piece(
			name,
			"Part",
			Vector3.new(length, diameter, diameter),
			CFrame.new(0, 0, z) * alongBlade,
			color,
			material
		);
		(part :: Part).Shape = Enum.PartType.Cylinder
		return part
	end

	local function ball(
		name: string,
		diameter: number,
		offset: CFrame,
		color: Color3,
		material: Enum.Material
	)
		local part =
			piece(name, "Part", Vector3.new(diameter, diameter, diameter), offset, color, material);
		(part :: Part).Shape = Enum.PartType.Ball
		return part
	end

	local gripEnd = GRIP_LENGTH / 2
	local guardZ = -gripEnd - 0.22
	local bladeStart = guardZ - 0.2
	local bladeEnd = bladeStart - BLADE_LENGTH

	---------------------------------------------------------------- hilt

	cylinder("Grip", GRIP_LENGTH, 0.42, 0, stats.gripColor, Enum.Material.Fabric)

	-- Wrap bands, like cord bound round a leather grip.
	for index = -1, 1 do
		cylinder(
			`GripWrap{index + 2}`,
			0.09,
			0.47,
			index * 0.42,
			stats.gripBandColor,
			Enum.Material.Metal
		)
	end

	cylinder("PommelCollar", 0.14, 0.5, gripEnd + 0.05, stats.guardColor, Enum.Material.Metal)
	ball("Pommel", 0.62, CFrame.new(0, 0, gripEnd + 0.36), stats.guardColor, Enum.Material.Metal)

	cylinder("Ferrule", 0.2, 0.5, -gripEnd - 0.08, stats.guardColor, Enum.Material.Metal)

	-- Crossguard: a straight bar finished with a ball at each end.
	piece(
		"Crossguard",
		"Part",
		Vector3.new(0.34, GUARD_SPAN, 0.32),
		CFrame.new(0, 0, guardZ),
		stats.guardColor,
		Enum.Material.Metal
	)
	for _, side in { -1, 1 } do
		ball(
			`GuardEnd{if side < 0 then "L" else "R"}`,
			0.5,
			CFrame.new(0, side * GUARD_SPAN / 2, guardZ),
			stats.guardColor,
			Enum.Material.Metal
		)
	end

	if stats.gemColor then
		-- A jewel on each face of the guard.
		for _, face in { -1, 1 } do
			local gem = ball(
				`Gem{if face < 0 then "Front" else "Back"}`,
				0.32,
				CFrame.new(face * 0.15, 0, guardZ),
				stats.gemColor,
				Enum.Material.Neon
			)
			gem.Transparency = 0.05
		end
	end

	---------------------------------------------------------------- blade

	-- Ricasso: the short blunt stub where the blade meets the guard.
	piece(
		"Ricasso",
		"Part",
		Vector3.new(0.2, BLADE_WIDTH * 0.8, 0.3),
		CFrame.new(0, 0, bladeStart + 0.05),
		stats.bladeColor,
		stats.bladeMaterial
	)

	-- Edges: the wide, thin plate. This is what catches the light.
	local edges = piece(
		"BladeEdges",
		"Part",
		Vector3.new(0.1, BLADE_WIDTH, BLADE_LENGTH),
		CFrame.new(0, 0, bladeStart - BLADE_LENGTH / 2),
		stats.edgeColor,
		stats.edgeMaterial
	)
	edges.Reflectance = stats.edgeReflectance

	-- Spine: narrower and thicker, standing proud of both faces, ending short
	-- of the point the way a fuller does.
	piece(
		"BladeSpine",
		"Part",
		Vector3.new(0.17, BLADE_WIDTH * 0.32, BLADE_LENGTH * 0.86),
		CFrame.new(0, 0, bladeStart - BLADE_LENGTH * 0.43),
		stats.bladeColor,
		stats.bladeMaterial
	)

	-- Point: two wedges, mirrored across the blade's centre line. A WedgePart
	-- is full height at its back (+Z) and comes to an edge at its front (-Z),
	-- with a full bottom face. Laid with the bottom face on the centre line
	-- and the front pointing down the blade, each one is half of a triangular
	-- point; the second is the first turned half a revolution about the
	-- blade's axis.
	local tipZ = bladeEnd - TIP_LENGTH / 2
	for _, turn in { 0, math.pi } do
		local half = piece(
			if turn == 0 then "TipUpper" else "TipLower",
			"WedgePart",
			Vector3.new(0.1, BLADE_WIDTH / 2, TIP_LENGTH),
			CFrame.Angles(0, 0, turn) * CFrame.new(0, BLADE_WIDTH / 4, tipZ),
			stats.edgeColor,
			stats.edgeMaterial
		)
		half.Reflectance = stats.edgeReflectance
	end

	---------------------------------------------------------------- effects

	if stats.chips then
		-- Pale breaks along both cutting edges.
		local chipSpots = { { 0.22, 1 }, { 0.48, -1 }, { 0.71, 1 }, { 0.86, -1 } }
		for index, spot in chipSpots do
			local z = bladeStart - BLADE_LENGTH * spot[1]
			piece(
				`Chip{index}`,
				"Part",
				Vector3.new(0.12, 0.17, 0.42),
				CFrame.new(0, spot[2] * (BLADE_WIDTH / 2 - 0.06), z)
					* CFrame.Angles(math.rad(18 * spot[2]), 0, 0),
				stats.gripBandColor,
				Enum.Material.SmoothPlastic
			)
		end

		local wisps = Instance.new("ParticleEmitter")
		wisps.Name = "VoidWisps"
		wisps.Rate = 9
		wisps.Lifetime = NumberRange.new(0.6, 1.1)
		wisps.Speed = NumberRange.new(0.4, 1)
		wisps.SpreadAngle = Vector2.new(180, 180)
		wisps.Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.35),
			NumberSequenceKeypoint.new(1, 0),
		})
		wisps.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.2),
			NumberSequenceKeypoint.new(1, 1),
		})
		wisps.Color = ColorSequence.new(Color3.fromRGB(90, 40, 170), Color3.fromRGB(10, 6, 20))
		wisps.LightEmission = 0.3
		wisps.Parent = edges
	end

	if stats.flames then
		local fire = Instance.new("Fire")
		fire.Heat = 7
		fire.Size = 3
		fire.Color = Color3.fromRGB(255, 142, 48)
		fire.SecondaryColor = Color3.fromRGB(128, 22, 10)
		fire.Parent = edges

		local embers = Instance.new("ParticleEmitter")
		embers.Name = "Embers"
		embers.Rate = 14
		embers.Lifetime = NumberRange.new(0.5, 1.2)
		embers.Speed = NumberRange.new(1.5, 3)
		embers.SpreadAngle = Vector2.new(25, 25)
		embers.Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.16),
			NumberSequenceKeypoint.new(1, 0),
		})
		embers.Color = ColorSequence.new(Color3.fromRGB(255, 200, 80), Color3.fromRGB(255, 70, 20))
		embers.LightEmission = 1
		embers.Acceleration = Vector3.new(0, 4, 0)
		embers.Parent = edges
	end

	if stats.glowColor then
		local light = Instance.new("PointLight")
		light.Color = stats.glowColor
		light.Brightness = 2.5
		light.Range = 12
		light.Parent = edges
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

	-- A double-click is a heavy strike: more damage and a longer cooldown, and
	-- it lands where you stand. It used to throw you forward as a dash.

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
