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
local Format = require(Shared:WaitForChild("Util"):WaitForChild("Format"))

local ArenaService = require(script.Parent:WaitForChild("ArenaService"))
local StatsService = require(script.Parent:WaitForChild("StatsService"))
local TimeService = require(script.Parent:WaitForChild("TimeService"))

type SwingKind = Types.SwingKind
type SwordStats = Config.SwordStats

type SwingState = {
	lastSlash: number,
	lastLunge: number,
	-- The last swing of either kind.
	lastAny: number,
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
local hitSpark: RemoteEvent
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
		bank = math.floor(TimeService.bankFor(player)),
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
-- Saved swords
--------------------------------------------------------------------------------

-- What DataService saves: the ids of every sword the player owns, sorted.
function SwordService.ownedList(player: Player): { string }
	local list: { string } = {}
	for id, has in ownedBy(player) do
		if has then
			table.insert(list, id)
		end
	end
	table.sort(list)
	return list
end

function SwordService.equippedFor(player: Player): string
	return chosenSword[player] or Config.DEFAULT_SWORD
end

-- Applies a loaded save: adds the swords it lists (ids this game does not
-- know are ignored) and equips the one it was holding, if it is owned.
function SwordService.loadOwned(player: Player, ids: { string }, equipped: string)
	local set = ownedBy(player)
	for _, id in ids do
		if byId[id] then
			set[id] = true
		end
	end

	if byId[equipped] and set[equipped] then
		chosenSword[player] = equipped
		if Character.isAlive(player.Character) then
			SwordService.giveSword(player)
		end
	end

	-- Before init() the remote does not exist yet; the first CharacterAdded
	-- pushes state anyway.
	if playerState then
		pushState(player)
	end
end

--------------------------------------------------------------------------------
-- Tool construction
--------------------------------------------------------------------------------

-- The sword is assembled from parts at runtime so the game needs no uploaded
-- meshes. Local axes: the blade runs along -Z, the blade's width along Y, its
-- thickness along X. The Handle is an invisible core in the middle of the
-- grip, so Tool.Grip only has to turn the sword upright.
--
-- Every proportion and colour comes from the sword's entry in Config, so the
-- three swords share this one builder and differ only in their numbers and
-- guard style.

local BLADE_THICKNESS = 0.12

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
	handle.Size = Vector3.new(0.4, 0.4, stats.gripLength)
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
	-- the sword.
	local alongSword = CFrame.Angles(0, math.pi / 2, 0)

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
			CFrame.new(0, 0, z) * alongSword,
			color,
			material
		);
		(part :: Part).Shape = Enum.PartType.Cylinder
		return part
	end

	local function ball(name: string, diameter: number, z: number, color: Color3)
		local part = piece(
			name,
			"Part",
			Vector3.new(diameter, diameter, diameter),
			CFrame.new(0, 0, z),
			color,
			Enum.Material.Metal
		);
		(part :: Part).Shape = Enum.PartType.Ball
		return part
	end

	-- A straight bar between two points in the sword's Y-Z plane, `band` wide
	-- in that plane and `depth` thick across it. The bar's long axis is local
	-- Y, turned about X until it lies along the segment.
	local function bar(
		name: string,
		from: Vector2,
		to: Vector2,
		band: number,
		depth: number,
		color: Color3
	)
		local delta = to - from
		local mid = (from + to) / 2
		local angle = math.atan2(delta.Y, delta.X)
		return piece(
			name,
			"Part",
			Vector3.new(depth, delta.Magnitude + 0.06, band),
			CFrame.new(0, mid.X, mid.Y) * CFrame.Angles(angle, 0, 0),
			color,
			Enum.Material.Metal
		)
	end

	local gripEnd = stats.gripLength / 2
	local guardZ = -gripEnd - 0.18
	local bladeStart = guardZ - 0.16
	local bladeEnd = bladeStart - stats.bladeLength

	---------------------------------------------------------------- grip

	-- Short bands alternating in two colours read as a bound wrap. Every other
	-- band is a touch wider, which gives the grip a ridged feel.
	local bandCount = math.max(4, math.floor(stats.gripLength / 0.15 + 0.5))
	local bandLength = stats.gripLength / bandCount
	for index = 1, bandCount do
		local z = -gripEnd + (index - 0.5) * bandLength
		local even = index % 2 == 0
		cylinder(
			`Grip{index}`,
			bandLength + 0.01,
			if even then 0.44 else 0.41,
			z,
			if even then stats.gripBandColor else stats.gripColor,
			Enum.Material.Fabric
		)
	end

	---------------------------------------------------------------- pommel

	if stats.pommelStyle == "Ball" then
		cylinder("PommelCollar", 0.12, 0.46, gripEnd + 0.06, stats.pommelColor, Enum.Material.Metal)
		ball("Pommel", 0.58, gripEnd + 0.34, stats.pommelColor)
	else
		cylinder("PommelCap", 0.3, 0.52, gripEnd + 0.15, stats.pommelColor, Enum.Material.Metal)
		cylinder("PommelRim", 0.08, 0.6, gripEnd + 0.3, stats.pommelColor, Enum.Material.Metal)
	end

	---------------------------------------------------------------- guard

	piece(
		"GuardCore",
		"Part",
		Vector3.new(0.34, 0.52, 0.36),
		CFrame.new(0, 0, guardZ),
		stats.guardColor,
		Enum.Material.Metal
	)

	if stats.guardStyle == "Cross" then
		piece(
			"GuardBar",
			"Part",
			Vector3.new(0.28, 2.2, 0.26),
			CFrame.new(0, 0, guardZ),
			stats.guardColor,
			Enum.Material.Metal
		)
		for _, side in { -1, 1 } do
			-- Square quillon blocks standing across each end.
			piece(
				`Quillon{if side < 0 then "L" else "R"}`,
				"Part",
				Vector3.new(0.3, 0.26, 0.62),
				CFrame.new(0, side * 1.08, guardZ),
				stats.guardColor,
				Enum.Material.Metal
			)
		end
	else
		-- Curved arms, each a short chain of bars along a curve that runs flat
		-- out of the middle and sweeps hard at the tip. The chain tapers so the
		-- tip comes to a point.
		local reach = 1.22
		local sweep = 0.55
		local steps = 5

		for _, side in { -1, 1 } do
			-- Crescent: both arms sweep toward the blade (-Z). Twisted: the
			-- right arm toward the blade, the left back toward the pommel.
			local toward = if stats.guardStyle == "Twisted" and side < 0 then 1 else -1

			local function at(t: number): Vector2
				return Vector2.new(side * reach * t, guardZ + toward * sweep * t * t)
			end

			for step = 0, steps - 1 do
				local t0, t1 = step / steps, (step + 1) / steps
				local thinning = 1 - t0 * 0.6
				bar(
					`GuardArm{if side < 0 then "L" else "R"}{step + 1}`,
					at(t0),
					at(t1),
					0.34 * thinning,
					0.3 * thinning,
					stats.guardColor
				)
			end
		end
	end

	---------------------------------------------------------------- blade

	local length = stats.bladeLength
	local bladeMid = bladeStart - length / 2

	-- Core: as wide as the blade is where the point begins.
	local core = piece(
		"BladeCore",
		"Part",
		Vector3.new(BLADE_THICKNESS, stats.tipWidth, length),
		CFrame.new(0, 0, bladeMid),
		stats.bladeColor,
		stats.bladeMaterial
	)
	core.Reflectance = stats.bladeReflectance

	-- Taper: a long WedgePart on each edge. A wedge is full height at its back
	-- (+Z) and comes to an edge at its front (-Z), with a full bottom face.
	-- Laid with that bottom face against the core and the back toward the
	-- guard, it adds full width at the guard and none at the point -- so the
	-- blade narrows evenly. The second is the first turned half a revolution
	-- about the blade's axis, which mirrors it onto the other edge.
	local taper = (stats.bladeWidth - stats.tipWidth) / 2
	if taper > 0.01 then
		for _, turn in { 0, math.pi } do
			local edge = piece(
				if turn == 0 then "EdgeUpper" else "EdgeLower",
				"WedgePart",
				Vector3.new(BLADE_THICKNESS, taper, length),
				CFrame.Angles(0, 0, turn) * CFrame.new(0, stats.tipWidth / 2 + taper / 2, bladeMid),
				stats.bladeColor,
				stats.bladeMaterial
			)
			edge.Reflectance = stats.bladeReflectance
		end
	end

	-- Ridge down the centre: a square bar turned 45 degrees about the blade's
	-- axis, so its corners stand proud of both faces.
	piece(
		"Ridge",
		"Part",
		Vector3.new(0.13, 0.13, length * 0.94),
		CFrame.new(0, 0, bladeStart - length * 0.47) * CFrame.Angles(0, 0, math.rad(45)),
		stats.ridgeColor,
		stats.bladeMaterial
	)

	-- Point: two wedges, same trick as the taper, meeting on the centre line.
	local tipZ = bladeEnd - stats.tipLength / 2
	for _, turn in { 0, math.pi } do
		local half = piece(
			if turn == 0 then "TipUpper" else "TipLower",
			"WedgePart",
			Vector3.new(BLADE_THICKNESS, stats.tipWidth / 2, stats.tipLength),
			CFrame.Angles(0, 0, turn) * CFrame.new(0, stats.tipWidth / 4, tipZ),
			stats.bladeColor,
			stats.bladeMaterial
		)
		half.Reflectance = stats.bladeReflectance
	end

	---------------------------------------------------------------- effects

	if stats.cracks then
		-- Zigzag breaks across the blade, slightly thicker than the blade so
		-- they show on both faces.
		local crackColor = stats.crackColor or Color3.new(1, 1, 1)
		for index, fraction in { 0.28, 0.6, 0.84 } do
			local z = bladeStart - length * fraction
			local width = stats.bladeWidth - (stats.bladeWidth - stats.tipWidth) * fraction
			local half = width / 2 - 0.03
			local points = {
				Vector2.new(-half, z + 0.05),
				Vector2.new(-half * 0.3, z - 0.16),
				Vector2.new(half * 0.25, z + 0.12),
				Vector2.new(half, z - 0.08),
			}
			for segment = 1, #points - 1 do
				local from, to = points[segment], points[segment + 1]
				local delta = to - from
				piece(
					`Crack{index}_{segment}`,
					"Part",
					Vector3.new(BLADE_THICKNESS + 0.04, delta.Magnitude + 0.04, 0.06),
					CFrame.new(0, (from.X + to.X) / 2, (from.Y + to.Y) / 2)
						* CFrame.Angles(math.atan2(delta.Y, delta.X), 0, 0),
					crackColor,
					Enum.Material.SmoothPlastic
				)
			end
		end

		local wisps = Instance.new("ParticleEmitter")
		wisps.Name = "VoidWisps"
		wisps.Rate = 6
		wisps.Lifetime = NumberRange.new(0.6, 1.1)
		wisps.Speed = NumberRange.new(0.3, 0.8)
		wisps.SpreadAngle = Vector2.new(180, 180)
		wisps.Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.3),
			NumberSequenceKeypoint.new(1, 0),
		})
		wisps.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.3),
			NumberSequenceKeypoint.new(1, 1),
		})
		wisps.Color = ColorSequence.new(Color3.fromRGB(70, 40, 120), Color3.fromRGB(8, 6, 14))
		wisps.Parent = core
	end

	if stats.flames then
		local fire = Instance.new("Fire")
		fire.Heat = 5
		fire.Size = 2.4
		fire.Color = Color3.fromRGB(255, 132, 44)
		fire.SecondaryColor = Color3.fromRGB(140, 20, 12)
		fire.Parent = core

		local embers = Instance.new("ParticleEmitter")
		embers.Name = "Embers"
		embers.Rate = 12
		embers.Lifetime = NumberRange.new(0.5, 1.1)
		embers.Speed = NumberRange.new(1.2, 2.6)
		embers.SpreadAngle = Vector2.new(25, 25)
		embers.Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.14),
			NumberSequenceKeypoint.new(1, 0),
		})
		embers.Color = ColorSequence.new(Color3.fromRGB(255, 200, 80), Color3.fromRGB(255, 70, 20))
		embers.LightEmission = 1
		embers.Acceleration = Vector3.new(0, 4, 0)
		embers.Parent = core
	end

	if stats.glowColor then
		local light = Instance.new("PointLight")
		light.Color = stats.glowColor
		light.Brightness = 2
		light.Range = 11
		light.Parent = core
	end

	-- Swing trail: a ribbon between the base and the tip of the blade. Off at
	-- rest; each client switches it on for the strike of a swing, so it draws
	-- the arc the blade cuts through the air.
	local trailBase = Instance.new("Attachment")
	trailBase.Name = "TrailBase"
	trailBase.Position = Vector3.new(0, 0, bladeStart - 0.2)
	trailBase.Parent = handle

	local trailTip = Instance.new("Attachment")
	trailTip.Name = "TrailTip"
	trailTip.Position = Vector3.new(0, 0, bladeEnd - stats.tipLength * 0.7)
	trailTip.Parent = handle

	local trail = Instance.new("Trail")
	trail.Name = "SwingTrail"
	trail.Attachment0 = trailBase
	trail.Attachment1 = trailTip
	trail.Lifetime = 0.16
	trail.MinLength = 0.05
	trail.FaceCamera = false
	trail.LightEmission = if stats.flames then 0.8 else 0.4
	trail.Color = ColorSequence.new(stats.trailColor)
	trail.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.15),
		NumberSequenceKeypoint.new(1, 1),
	})
	trail.Enabled = false
	trail.Parent = handle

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
		lastAny = 0,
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

	-- The slash and heavy cooldowns are tracked separately, so without this a
	-- slash and a heavy strike could land in the same instant for double
	-- damage.
	if now - state.lastAny < Config.MIN_SWING_GAP then
		return false
	end

	if kind == "Lunge" then
		if now - state.lastLunge < stats.lungeCooldown then
			return false
		end
		state.lastLunge = now
		-- A lunge also blocks the next slash, same as the classic sword.
		state.lastSlash = now
		state.lastAny = now
		return true
	end

	if now - state.lastSlash < stats.slashCooldown then
		return false
	end
	state.lastSlash = now
	state.lastAny = now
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
		hitSpark:FireAllClients(target.character, stats.id)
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
			if TimeService.bankFor(player) >= short then
				notice:FireClient(
					player,
					`Need {Format.commas(short)} more time on you. Withdraw it at the bank.`
				)
			else
				notice:FireClient(
					player,
					`Need {Format.commas(short)} more time for the {stats.displayName}`
				)
			end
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

	local accent = stats.glowColor or stats.guardColor

	local function slab(
		name: string,
		size: Vector3,
		offset: CFrame,
		color: Color3,
		material: Enum.Material
	): Part
		local part = Instance.new("Part")
		part.Name = name
		part.Size = size
		part.CFrame = stand * offset
		part.Anchored = true
		part.Color = color
		part.Material = material
		part.TopSurface = Enum.SurfaceType.Smooth
		part.BottomSurface = Enum.SurfaceType.Smooth
		part.Parent = model
		return part
	end

	-- A purchase pad: dark slab with a neon frame in the sword's own colour,
	-- the way shop pads look in simulator spawns.
	local padSize = 9
	slab(
		"Pad",
		Vector3.new(padSize, 0.4, padSize),
		CFrame.new(0, 0.2, 0),
		Color3.fromRGB(30, 34, 46),
		Enum.Material.Slate
	)
	for _, edge in
		{
			{
				size = Vector3.new(padSize, 0.12, 0.5),
				offset = CFrame.new(0, 0.46, padSize / 2 - 0.25),
			},
			{
				size = Vector3.new(padSize, 0.12, 0.5),
				offset = CFrame.new(0, 0.46, -padSize / 2 + 0.25),
			},
			{
				size = Vector3.new(0.5, 0.12, padSize),
				offset = CFrame.new(padSize / 2 - 0.25, 0.46, 0),
			},
			{
				size = Vector3.new(0.5, 0.12, padSize),
				offset = CFrame.new(-padSize / 2 + 0.25, 0.46, 0),
			},
		}
	do
		local frame = slab("PadFrame", edge.size, edge.offset, accent, Enum.Material.Neon)
		frame.CanCollide = false
	end

	local column = slab(
		"Column",
		Vector3.new(2.2, 3.6, 2.2),
		CFrame.new(0, 2.2, 0),
		Color3.fromRGB(240, 244, 250),
		Enum.Material.Marble
	)
	-- Snow on top of the column.
	local cap = slab(
		"ColumnSnow",
		Vector3.new(2.6, 0.35, 2.6),
		CFrame.new(0, 4.15, 0),
		Color3.fromRGB(250, 252, 255),
		Enum.Material.Snow
	)
	cap.CanCollide = false

	local light = Instance.new("PointLight")
	light.Color = accent
	light.Brightness = 0.9
	light.Range = 10
	light.Parent = column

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
	blade:PivotTo(stand * CFrame.new(0, 6.6, 0) * CFrame.Angles(math.pi / 2, 0, 0))
	blade.Parent = model

	local sign = Instance.new("BillboardGui")
	sign.Name = "Sign"
	sign.Size = UDim2.fromScale(9, 3)
	sign.StudsOffsetWorldSpace = Vector3.new(0, 10.5, 0)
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

	-- The killer takes everything the victim was carrying. Banked time is
	-- safe.
	local stolen = TimeService.takeAll(victim, killer)
	if stolen > 0 then
		notice:FireClient(killer, `+{Format.commas(stolen)} time from {victim.DisplayName}`)
		notice:FireClient(
			victim,
			`{killer.DisplayName} took your {Format.commas(stolen)} time. Bank it at spawn to keep it safe!`
		)
	end

	local entry: Types.KillFeedEntry = {
		killer = killer.DisplayName,
		victim = victim.DisplayName,
		kind = record.kind,
		stolen = if stolen > 0 then stolen else nil,
	}
	killFeed:FireAllClients(entry)
end

-- Leaving the game mid-fight is not a way to keep your time: if someone hit
-- you in the last few seconds, they get it, as if they had finished you off.
-- DataService calls this when a player leaves, before it saves them.
function SwordService.settleLeaver(player: Player)
	local record = lastDamagedBy[player]
	lastDamagedBy[player] = nil
	if not record or os.clock() - record.at > CREDIT_WINDOW then
		return
	end

	local attacker = record.attacker
	if attacker == player or attacker.Parent == nil then
		return
	end

	local stolen = TimeService.takeAll(player, attacker)
	if stolen <= 0 then
		return
	end

	notice:FireClient(
		attacker,
		`{player.DisplayName} left mid-fight. +{Format.commas(stolen)} time!`
	)
	local entry: Types.KillFeedEntry = {
		killer = attacker.DisplayName,
		victim = player.DisplayName,
		kind = record.kind,
		stolen = stolen,
		fled = true,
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
	hitSpark = Remotes.get("HitSpark")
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
		-- A save can load before this runs; keep what it set.
		chosenSword[player] = chosenSword[player] or Config.DEFAULT_SWORD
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
		burnUntil[player] = nil
		for victim, record in lastDamagedBy do
			if record.attacker == player then
				lastDamagedBy[victim] = nil
			end
		end

		-- Kept a little longer: DataService saves the swords, and settles a
		-- mid-fight exit, from its own PlayerRemoving handler, and the order
		-- handlers run in is not guaranteed.
		task.delay(10, function()
			lastDamagedBy[player] = nil
			chosenSword[player] = nil
			owned[player] = nil
		end)
	end)
end

return SwordService
