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

	-- Free swords are owned from the start. The owner's sword is not owned by
	-- anyone; the owner may simply use it.
	for _, stats in Config.SWORDS do
		if stats.cost <= 0 and not stats.ownerOnly then
			set[stats.id] = true
		end
	end

	owned[player] = set
	return set
end

-- The owner flag is set by AdminService, on the server, so a client cannot
-- give it to itself.
local function isOwner(player: Player): boolean
	return player:GetAttribute("IsOwner") == true
end

-- Whether a player may hold this sword: they own it, or it is the owner's
-- and they are the owner.
local function canUse(player: Player, stats: SwordStats): boolean
	if stats.ownerOnly then
		return isOwner(player)
	end
	return ownedBy(player)[stats.id] == true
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
	for _, stats in Config.SWORDS do
		if stats.ownerOnly and isOwner(player) then
			table.insert(ownedList, stats.id)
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

	local stats = byId[equipped]
	if stats and canUse(player, stats) then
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

	-- A metal ring at each end of the wrap.
	for _, z in { -gripEnd + 0.05, gripEnd - 0.05 } do
		cylinder("Ferrule", 0.1, 0.5, z, stats.pommelColor, Enum.Material.Metal)
	end

	---------------------------------------------------------------- pommel

	local gemAt: number
	if stats.pommelStyle == "Ball" then
		cylinder("PommelCollar", 0.12, 0.46, gripEnd + 0.06, stats.pommelColor, Enum.Material.Metal)
		ball("Pommel", 0.58, gripEnd + 0.34, stats.pommelColor)
		gemAt = gripEnd + 0.6
	else
		cylinder("PommelCap", 0.3, 0.52, gripEnd + 0.15, stats.pommelColor, Enum.Material.Metal)
		cylinder("PommelRim", 0.08, 0.6, gripEnd + 0.3, stats.pommelColor, Enum.Material.Metal)
		gemAt = gripEnd + 0.35
	end
	if stats.pommelGem then
		local gem = piece(
			"PommelGem",
			"Part",
			Vector3.new(0.22, 0.22, 0.22),
			CFrame.new(0, 0, gemAt),
			stats.pommelGem,
			Enum.Material.Neon
		);
		(gem :: Part).Shape = Enum.PartType.Ball
	end

	---------------------------------------------------------------- guard

	-- The block the guard grows from. The clock face takes its place on the
	-- Time sword; a core thicker than the face would poke through it.
	if stats.guardStyle ~= "Clock" then
		piece(
			"GuardCore",
			"Part",
			Vector3.new(0.34, 0.52, 0.36),
			CFrame.new(0, 0, guardZ),
			stats.guardColor,
			Enum.Material.Metal
		)
	end

	if stats.guardStyle == "Clock" then
		-- A clock face at the heart of the guard, showing on both faces of the
		-- sword, with short straight quillons ending in gears.
		piece(
			"GuardBar",
			"Part",
			Vector3.new(0.22, 1.9, 0.2),
			CFrame.new(0, 0, guardZ),
			stats.guardColor,
			Enum.Material.Metal
		)
		local function disc(
			name: string,
			thickness: number,
			diameter: number,
			y: number,
			color: Color3,
			material: Enum.Material
		)
			-- A cylinder runs along its own X, which is across the blade, so
			-- its round faces show on both faces of the sword.
			local part = piece(
				name,
				"Part",
				Vector3.new(thickness, diameter, diameter),
				CFrame.new(0, y, guardZ),
				color,
				material
			);
			(part :: Part).Shape = Enum.PartType.Cylinder
			return part
		end
		for _, side in { -1, 1 } do
			local tag = if side < 0 then "L" else "R"
			disc(`Gear{tag}`, 0.3, 0.46, side * 0.98, stats.guardColor, Enum.Material.Metal)
			for tooth = 0, 7 do
				local a = tooth / 8 * math.pi * 2
				piece(
					`GearTooth{tag}`,
					"Part",
					Vector3.new(0.3, 0.1, 0.1),
					CFrame.new(0, side * 0.98 + math.cos(a) * 0.26, guardZ + math.sin(a) * 0.26),
					stats.guardColor,
					Enum.Material.Metal
				)
			end
		end
		-- Thicker than the grip, so the top of the grip stays hidden inside.
		disc("ClockRim", 0.42, 1.1, 0, stats.guardColor, Enum.Material.Metal)
		disc("ClockFace", 0.48, 0.94, 0, Color3.fromRGB(246, 240, 226), Enum.Material.SmoothPlastic)
		local ink = Color3.fromRGB(34, 28, 24)
		for _, face in { -1, 1 } do
			local x = face * 0.25
			for mark = 0, 11 do
				local a = mark * math.pi / 6
				-- Longer marks at twelve, three, six and nine.
				local long = mark % 3 == 0
				local reach = if long then 0.35 else 0.38
				piece(
					"ClockMark",
					"Part",
					Vector3.new(0.03, if long then 0.05 else 0.03, if long then 0.13 else 0.07),
					CFrame.new(x, math.cos(a) * reach, guardZ + math.sin(a) * reach)
						* CFrame.Angles(a, 0, 0),
					ink,
					Enum.Material.SmoothPlastic
				)
			end
			-- Ten past ten, as clocks always are in pictures.
			for _, hand in
				{
					{ angle = math.rad(-60), length = 0.26 },
					{ angle = math.rad(60), length = 0.36 },
				}
			do
				piece(
					"ClockHand",
					"Part",
					Vector3.new(0.03, hand.length, 0.05),
					CFrame.new(x, 0, guardZ)
						* CFrame.Angles(hand.angle, 0, 0)
						* CFrame.new(0, hand.length / 2, 0),
					ink,
					Enum.Material.SmoothPlastic
				)
			end
		end
	elseif stats.guardStyle == "Wings" then
		-- Three feathers each side, fanning out and up toward the blade,
		-- gold and pearl in turn.
		local feathers = {
			{ angle = math.rad(12), length = 1.5, color = stats.guardColor },
			{ angle = math.rad(32), length = 1.25, color = stats.bladeColor },
			{ angle = math.rad(52), length = 1, color = stats.guardColor },
		}
		for _, side in { -1, 1 } do
			for index, feather in feathers do
				local from = Vector2.new(side * 0.12, guardZ)
				local to = from
					+ Vector2.new(side * math.cos(feather.angle), -math.sin(feather.angle))
						* feather.length
				bar(
					`Wing{if side < 0 then "L" else "R"}{index}`,
					from,
					to,
					0.26 - index * 0.03,
					0.2,
					feather.color
				)
			end
			-- A short curl back toward the pommel under the wing.
			bar(
				`WingCurl{if side < 0 then "L" else "R"}`,
				Vector2.new(side * 0.12, guardZ),
				Vector2.new(side * 0.55, guardZ + 0.28),
				0.16,
				0.18,
				stats.guardColor
			)
		end
	elseif stats.guardStyle == "Cross" then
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

	if stats.gemColor and stats.guardStyle ~= "Clock" then
		for _, face in { -1, 1 } do
			local gem = piece(
				"GuardGem",
				"Part",
				Vector3.new(0.26, 0.26, 0.26),
				CFrame.new(face * 0.17, 0, guardZ),
				stats.gemColor,
				Enum.Material.Neon
			);
			(gem :: Part).Shape = Enum.PartType.Ball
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
				stats.edgeColor or stats.bladeColor,
				stats.edgeMaterial or stats.bladeMaterial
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
		stats.ridgeMaterial or stats.bladeMaterial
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

	---------------------------------------------------------------- detail

	-- A collar where the blade leaves the guard. (The clock face covers it on
	-- the Time sword.)
	if stats.guardStyle ~= "Clock" then
		piece(
			"Collar",
			"Part",
			Vector3.new(BLADE_THICKNESS + 0.08, stats.bladeWidth + 0.06, 0.22),
			CFrame.new(0, 0, bladeStart - 0.09),
			stats.guardColor,
			Enum.Material.Metal
		)
	end

	-- A thin line on both faces of the blade, `from` and `to` in the blade's
	-- plane (across, along), standing just proud of the face.
	local function faceLine(
		name: string,
		from: Vector2,
		to: Vector2,
		width: number,
		color: Color3,
		material: Enum.Material
	): { BasePart }
		local made = {}
		local delta = to - from
		local mid = (from + to) / 2
		local angle = math.atan2(delta.Y, delta.X)
		for _, face in { -1, 1 } do
			table.insert(
				made,
				piece(
					name,
					"Part",
					Vector3.new(0.012, delta.Magnitude + 0.02, width),
					CFrame.new(face * (BLADE_THICKNESS / 2 + 0.006), mid.X, mid.Y)
						* CFrame.Angles(angle, 0, 0),
					color,
					material
				)
			)
		end
		return made
	end

	-- How wide the blade is at a point along it, 0 at the guard, 1 where the
	-- point begins.
	local function widthAt(fraction: number): number
		return stats.bladeWidth - (stats.bladeWidth - stats.tipWidth) * fraction
	end

	-- The sharpened bevel: a bright line just inside each edge, from the
	-- guard all the way into the point.
	if stats.edgeLine then
		local material = stats.edgeLineMaterial or Enum.Material.SmoothPlastic
		for _, side in { -1, 1 } do
			local inset = 0.06
			local base = Vector2.new(side * (stats.bladeWidth / 2 - inset), bladeStart - 0.22)
			local shoulder = Vector2.new(side * (stats.tipWidth / 2 - inset), bladeEnd)
			local t = 1 - (inset + 0.02) / (stats.tipWidth / 2)
			local point = Vector2.new(side * 0.02, bladeEnd - stats.tipLength * t)
			for _, line in faceLine("EdgeLine", base, shoulder, 0.04, stats.edgeLine, material) do
				line.Reflectance = 0.25
			end
			faceLine("EdgeLine", shoulder, point, 0.04, stats.edgeLine, material)
		end
	end

	-- Fire: molten veins zigzagging down both faces.
	if stats.veins then
		for _, side in { -1, 1 } do
			local points: { Vector2 } = {}
			local steps = 10
			for index = 0, steps do
				local fraction = 0.06 + index / steps * 0.88
				local half = widthAt(fraction) / 2
				local wobble = if index % 2 == 0 then 0.05 else -0.05
				table.insert(
					points,
					Vector2.new(side * (half * 0.55 + wobble), bladeStart - length * fraction)
				)
			end
			for index = 1, #points - 1 do
				faceLine(
					"Vein",
					points[index],
					points[index + 1],
					0.035,
					stats.veins,
					Enum.Material.Neon
				)
			end
		end
	end

	-- Galaxy: faint clouds of colour among the stars.
	if stats.nebula then
		local clouds = {
			{
				fraction = 0.18,
				across = 0.15,
				size = Vector2.new(0.34, 0.7),
				color = Color3.fromRGB(255, 110, 200),
			},
			{
				fraction = 0.4,
				across = -0.12,
				size = Vector2.new(0.3, 0.8),
				color = Color3.fromRGB(90, 190, 255),
			},
			{
				fraction = 0.62,
				across = 0.1,
				size = Vector2.new(0.28, 0.6),
				color = Color3.fromRGB(170, 110, 255),
			},
			{
				fraction = 0.82,
				across = -0.06,
				size = Vector2.new(0.22, 0.5),
				color = Color3.fromRGB(255, 140, 220),
			},
		}
		for index, cloud in clouds do
			for _, face in { -1, 1 } do
				local patch = piece(
					"Nebula",
					"Part",
					Vector3.new(0.01, cloud.size.X, cloud.size.Y),
					CFrame.new(
						face * (BLADE_THICKNESS / 2 + 0.004),
						cloud.across,
						bladeStart - length * cloud.fraction
					) * CFrame.Angles(math.rad(index * 23 - 30), 0, 0),
					cloud.color,
					Enum.Material.Neon
				)
				patch.Transparency = 0.55
				-- Soft ovals, not boxes.
				local oval = Instance.new("SpecialMesh")
				oval.MeshType = Enum.MeshType.Sphere
				oval.Parent = patch
			end
		end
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
		wisps:SetAttribute("VisualEffect", true)
		wisps.Parent = core
	end

	if stats.stars then
		-- Tiny diamond specks scattered over both faces, the same pattern
		-- every time.
		local seed = 7
		local function nextRandom(): number
			seed = (seed * 1103515245 + 12345) % 2147483648
			return seed / 2147483648
		end
		for index = 1, 18 do
			local fraction = (index - 0.5) / 18 * 0.92 + (nextRandom() - 0.5) * 0.04
			local width = stats.bladeWidth - (stats.bladeWidth - stats.tipWidth) * fraction
			local y = (nextRandom() - 0.5) * (width - 0.16)
			local face = if index % 2 == 0 then 1 else -1
			local speck = 0.06 + nextRandom() * 0.05
			piece(
				"Star",
				"Part",
				Vector3.new(0.03, speck, speck),
				CFrame.new(face * (BLADE_THICKNESS / 2 + 0.008), y, bladeStart - length * fraction)
					* CFrame.Angles(math.rad(45), 0, 0),
				if index % 3 == 0
					then Color3.fromRGB(150, 230, 255)
					else Color3.fromRGB(255, 255, 255),
				Enum.Material.Neon
			)
		end

		local dust = Instance.new("ParticleEmitter")
		dust.Name = "Stardust"
		dust.Rate = 5
		dust.Lifetime = NumberRange.new(0.8, 1.4)
		dust.Speed = NumberRange.new(0.1, 0.4)
		dust.SpreadAngle = Vector2.new(180, 180)
		dust.Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.12),
			NumberSequenceKeypoint.new(1, 0),
		})
		dust.Color = ColorSequence.new(Color3.fromRGB(255, 255, 255), Color3.fromRGB(150, 120, 255))
		dust.LightEmission = 1
		dust:SetAttribute("VisualEffect", true)
		dust.Parent = core
	end

	if stats.ticks then
		-- Clock ticks down both edges, a long one every other.
		for index = 1, 7 do
			local fraction = index / 8
			local width = stats.bladeWidth - (stats.bladeWidth - stats.tipWidth) * fraction
			local long = index % 2 == 0
			local mark = if long then 0.2 else 0.12
			for _, side in { -1, 1 } do
				piece(
					"Tick",
					"Part",
					Vector3.new(BLADE_THICKNESS + 0.02, mark, 0.05),
					CFrame.new(
						0,
						side * (width / 2 - mark / 2 - 0.05),
						bladeStart - length * fraction
					),
					stats.ridgeColor,
					Enum.Material.Metal
				)
			end
		end
	end

	if stats.sparkles then
		local glitter = Instance.new("ParticleEmitter")
		glitter.Name = "Glitter"
		glitter.Rate = 4
		glitter.Lifetime = NumberRange.new(0.8, 1.4)
		glitter.Speed = NumberRange.new(0.2, 0.6)
		glitter.SpreadAngle = Vector2.new(180, 180)
		glitter.Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.16),
			NumberSequenceKeypoint.new(1, 0),
		})
		glitter.Color = ColorSequence.new(stats.sparkles)
		glitter.LightEmission = 1
		glitter:SetAttribute("VisualEffect", true)
		glitter.Parent = core
	end

	if stats.ownerTag then
		-- The OWNER tag floats over the tip of the sword, wherever the blade
		-- is, drawn on top of everything so nothing -- a wall, a player, a
		-- name tag -- can hide it from anyone.
		local tag = Instance.new("BillboardGui")
		tag.Name = "OwnerTag"
		tag.Adornee = core
		tag.Size = UDim2.fromScale(3.8, 0.95)
		tag.StudsOffsetWorldSpace = Vector3.new(0, length / 2 + stats.tipLength + 1, 0)
		tag.AlwaysOnTop = true
		tag.MaxDistance = 150
		tag.LightInfluence = 0
		tag.Parent = core

		local text = Instance.new("TextLabel")
		text.Name = "Text"
		text.BackgroundTransparency = 1
		text.Size = UDim2.fromScale(1, 1)
		text.Font = Enum.Font.FredokaOne
		text.TextScaled = true
		text.TextColor3 = Color3.new(1, 1, 1)
		text.Text = "👑 OWNER"
		text.Parent = tag

		local gradient = Instance.new("UIGradient")
		gradient.Color =
			ColorSequence.new(Color3.fromRGB(255, 90, 90), Color3.fromRGB(255, 214, 96))
		gradient.Parent = text

		local outline = Instance.new("UIStroke")
		outline.Color = Color3.fromRGB(60, 20, 10)
		outline.Thickness = 1.5
		outline.Parent = text
	end

	if stats.flames then
		-- Small licks of flame all along the blade, instead of one big blob
		-- of fire round it.
		local flames = Instance.new("ParticleEmitter")
		flames.Name = "Flames"
		flames.Texture = "rbxasset://textures/particles/fire_main.dds"
		flames.Rate = 28
		flames.Lifetime = NumberRange.new(0.22, 0.42)
		flames.Speed = NumberRange.new(0.4, 1.2)
		flames.SpreadAngle = Vector2.new(180, 180)
		flames.Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.38),
			NumberSequenceKeypoint.new(1, 0.05),
		})
		flames.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.25),
			NumberSequenceKeypoint.new(1, 1),
		})
		flames.Color = ColorSequence.new(Color3.fromRGB(255, 180, 70), Color3.fromRGB(230, 50, 20))
		flames.LightEmission = 0.9
		flames.Acceleration = Vector3.new(0, 5, 0)
		flames:SetAttribute("VisualEffect", true)
		flames.Parent = core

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
		embers:SetAttribute("VisualEffect", true)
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

	-- How far the sword runs each way along its length, so a shop icon can
	-- frame it.
	tool:SetAttribute("FrontZ", bladeEnd - stats.tipLength)
	tool:SetAttribute("BackZ", gripEnd + 0.7)

	local trail = Instance.new("Trail")
	trail.Name = "SwingTrail"
	trail.Attachment0 = trailBase
	trail.Attachment1 = trailTip
	trail.Lifetime = 0.2
	trail.MinLength = 0.05
	trail.FaceCamera = false
	trail.LightEmission = if stats.flames then 0.8 else 0.5
	trail.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.new(1, 1, 1):Lerp(stats.trailColor, 0.35)),
		ColorSequenceKeypoint.new(0.35, stats.trailColor),
		ColorSequenceKeypoint.new(1, stats.trailColor),
	})
	trail.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.1),
		NumberSequenceKeypoint.new(0.6, 0.6),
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
	-- inside a forcefield. The owner's Divine Shield is an ability, not spawn
	-- protection, and lasts its full time.
	for _, child in rig.character:GetChildren() do
		if child:IsA("ForceField") and child.Name ~= "DivineShield" then
			child:Destroy()
		end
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

	if stats.ownerOnly then
		if not isOwner(player) then
			notice:FireClient(player, "Only the owner can use this sword.")
			return
		end
	elseif not set[stats.id] then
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

	local accent = stats.trailColor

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
	local padSize = 8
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
	price.Text = if stats.cost > 0 then `{Format.commas(stats.cost)} TIME` else "FREE"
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

	local forSale: { SwordStats } = {}
	for _, stats in Config.SWORDS do
		if not stats.ownerOnly then
			table.insert(forSale, stats)
		end
	end

	local stands = ArenaService.podiumCFrames(#forSale)
	for index, stats in forSale do
		local stand = stands[index]
		if stand then
			buildPodium(stats, stand, folder)
		end
	end
end

-- A model of every sword, in ReplicatedStorage, for the shop's 3D icons. Same
-- builder as the real thing, so an icon always matches the sword.
local function buildTemplates()
	local existing = ReplicatedStorage:FindFirstChild("SwordModels")
	if existing then
		existing:Destroy()
	end
	local folder = Instance.new("Folder")
	folder.Name = "SwordModels"

	for _, stats in Config.SWORDS do
		local tool = buildSword(stats)
		local model = Instance.new("Model")
		model.Name = stats.id
		model:SetAttribute("FrontZ", tool:GetAttribute("FrontZ"))
		model:SetAttribute("BackZ", tool:GetAttribute("BackZ"))
		for _, child in tool:GetChildren() do
			if child:IsA("BasePart") then
				child.Anchored = true
				child.Parent = model
				-- An icon needs only the shape.
				for _, extra in child:GetChildren() do
					if not extra:IsA("DataModelMesh") then
						extra:Destroy()
					end
				end
			end
		end
		local handle = model:FindFirstChild("Handle")
		if handle and handle:IsA("BasePart") then
			model.PrimaryPart = handle
		end
		tool:Destroy()
		model.Parent = folder
	end

	folder.Parent = ReplicatedStorage
end

--------------------------------------------------------------------------------
-- Death and credit
--------------------------------------------------------------------------------

local function onDied(victim: Player)
	local record = lastDamagedBy[victim]
	lastDamagedBy[victim] = nil
	burnUntil[victim] = nil

	local killer: Player? = nil
	if
		record
		and os.clock() - record.at <= CREDIT_WINDOW
		and record.attacker ~= victim
		and record.attacker.Parent ~= nil
	then
		killer = record.attacker
	end

	if not killer or not record then
		-- Nobody to credit -- a reset, say. The carried time is lost all the
		-- same, so resetting is no way to save it.
		local lost = TimeService.loseAll(victim)
		if lost > 0 then
			notice:FireClient(
				victim,
				`You died and lost {Format.commas(lost)} time. Bank it to keep it safe!`
			)
		end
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

-- Damage from something other than a swing -- an Owner Sword ability. Same
-- rules as a sword hit: nobody on the plaza or under a forcefield is hurt, and
-- a kill is credited to `attacker`, who takes the victim's carried time.
-- Returns whether it landed.
function SwordService.dealDamage(
	attacker: Player,
	victim: Player,
	amount: number,
	kind: SwingKind
): boolean
	local rig = Character.rig(victim.Character)
	if not rig or victim == attacker then
		return false
	end
	if
		rig.character:FindFirstChildOfClass("ForceField") or ArenaService.isSafe(rig.root.Position)
	then
		return false
	end
	lastDamagedBy[victim] = { attacker = attacker, kind = kind, at = os.clock() }
	rig.humanoid:TakeDamage(amount)
	hitSpark:FireAllClients(rig.character, "Owner")
	return true
end

-- Seconds since this player was last hit, or nil if not recently. The bank
-- uses it to refuse deposits mid-fight.
function SwordService.secondsSinceHit(player: Player): number?
	local record = lastDamagedBy[player]
	if not record then
		return nil
	end
	return os.clock() - record.at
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
	buildTemplates()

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
