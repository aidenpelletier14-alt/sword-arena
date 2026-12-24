--!strict
-- Builds the whole world: a snowed arena floor banded into scoring rings, a
-- solid wall, a glass roof, a safe plaza in the middle, and the Christmas
-- dressing around it.
--
-- Everything is generated from code so the place is playable the moment Rojo
-- syncs, with no map to build first. Set ARENA.GENERATE_PLACEHOLDER to false
-- once you have your own model named "Arena"; it then needs its own
-- SpawnLocation.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Character = require(Shared:WaitForChild("Util"):WaitForChild("Character"))

local ARENA = Config.ARENA
local WORLD = Config.WORLD
local RINGS = Config.TIME.RINGS

local ArenaService = {}

-- The SpawnLocation on the plaza. Players are pointed at it explicitly rather
-- than left to Roblox's choice, so nothing else in the place can win the spawn.
local arenaSpawn: SpawnLocation? = nil

-- Anything that went wrong building the world, for the bootstrap to surface.
local buildFailures: { string } = {}

function ArenaService.failures(): { string }
	return buildFailures
end

-- Height of the walkable floor surface, in world Y.
local FLOOR_TOP = ARENA.CENTER.Y + 2
local PLAZA_TOP = FLOOR_TOP + 1.5

-- The spawn pad's top sits exactly on the plaza deck. Roblox places a new
-- character standing on a SpawnLocation's top face, so with the pad flush and
-- solid you appear on your feet -- no drop.
local PAD_HEIGHT = 1

--------------------------------------------------------------------------------
-- Building blocks
--------------------------------------------------------------------------------

local function makePart(name: string, size: Vector3, cframe: CFrame, parent: Instance): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.CFrame = cframe
	part.Anchored = true
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Parent = parent
	return part
end

-- A flat disc. A Cylinder SpecialMesh runs along the part's X axis, so the
-- part is sized (thickness, diameter, diameter) and rolled 90 degrees about Z
-- to stand its face up.
local function makeDisc(
	name: string,
	radius: number,
	y: number,
	thickness: number,
	parent: Instance
): Part
	local disc = makePart(
		name,
		Vector3.new(thickness, radius * 2, radius * 2),
		CFrame.new(ARENA.CENTER.X, y, ARENA.CENTER.Z) * CFrame.Angles(0, 0, math.rad(90)),
		parent
	)

	local shape = Instance.new("SpecialMesh")
	shape.MeshType = Enum.MeshType.Cylinder
	shape.Parent = disc

	return disc
end

local function around(radius: number, index: number, count: number): Vector3
	local angle = (index - 1) / count * math.pi * 2
	return ARENA.CENTER + Vector3.new(math.cos(angle) * radius, 0, math.sin(angle) * radius)
end

--------------------------------------------------------------------------------
-- Clearing Roblox's default scene
--------------------------------------------------------------------------------

-- A new baseplate place ships with a 2048-stud Baseplate and a SpawnLocation
-- sitting on it. Both are deleted so the arena is the only thing in the world.
--
-- Terrain is skipped by class before anything else is looked at. It inherits
-- from BasePart and reports a huge Size, so a rule like "delete any part over
-- 400 studs" matches it -- and Roblox throws on Terrain:Destroy(). That error
-- used to abort this whole function, and with it the arena build, which is
-- why the dome never appeared. Each delete is also wrapped, so no single
-- locked instance can stop the world from being built again.
local function clearDefaultScene()
	if not WORLD.CLEAR_DEFAULT_BASEPLATE then
		return
	end

	for _, child in workspace:GetChildren() do
		if child:IsA("Terrain") or child:IsA("Camera") or child.Name == "Arena" then
			continue
		end

		local isDefaultSpawn = child:IsA("SpawnLocation")
		local isBaseplate = child:IsA("BasePart")
			and (child.Name == "Baseplate" or child.Size.X >= 400)

		if isDefaultSpawn or isBaseplate then
			local ok, err = pcall(function()
				child:Destroy()
			end)
			if not ok then
				warn(`[SwordArena] could not remove {child:GetFullName()}: {err}`)
			end
		end
	end
end

--------------------------------------------------------------------------------
-- Floor and scoring bands
--------------------------------------------------------------------------------

-- Bands are drawn as stacked discs, largest and lowest first, so each smaller
-- one covers the middle of the one beneath. That gives clean concentric rings
-- without anybody having to model an annulus.
local function buildFloor(folder: Folder)
	local base = makeDisc("ArenaFloor", ARENA.RADIUS, ARENA.CENTER.Y, 4, folder)
	base.Color = Color3.fromRGB(232, 238, 247)
	base.Material = Enum.Material.Snow

	for index = #RINGS, 1, -1 do
		local ring = RINGS[index]
		local lift = 0.1 + (#RINGS - index) * 0.08
		local disc =
			makeDisc(`TimeBand{ring.multiplier}x`, ring.radius, FLOOR_TOP + lift, 0.4, folder)
		disc.Color = ring.color
		disc.Material = if ring.multiplier > 1 then Enum.Material.Neon else Enum.Material.Snow
		disc.Transparency = if ring.multiplier > 1 then 0.55 else 0
		disc.CanCollide = false
	end
end

--------------------------------------------------------------------------------
-- Safe plaza
--------------------------------------------------------------------------------

-- The spawn and safe zone. No PvP in either direction while you stand on it,
-- which is what makes stepping off a decision.
local function buildPlaza(folder: Folder)
	-- Glowing rim: a neon disc a little wider than the deck, sitting under it,
	-- so only a bright band shows around the edge.
	local rim = makeDisc("PlazaRim", ARENA.PLAZA_RADIUS + 1.2, FLOOR_TOP + 0.6, 1.2, folder)
	rim.Color = Color3.fromRGB(110, 200, 255)
	rim.Material = Enum.Material.Neon
	rim.CanCollide = false

	local deck = makeDisc("PlazaDeck", ARENA.PLAZA_RADIUS, FLOOR_TOP + 0.75, 1.5, folder)
	deck.Color = Color3.fromRGB(40, 52, 78)
	deck.Material = Enum.Material.Marble

	-- Inlaid ring halfway out, so the deck is not one flat colour.
	local inlay = makeDisc("PlazaInlay", ARENA.PLAZA_RADIUS * 0.55, PLAZA_TOP + 0.02, 0.1, folder)
	inlay.Color = Color3.fromRGB(64, 82, 120)
	inlay.Material = Enum.Material.Marble
	inlay.CanCollide = false

	-- The safe zone made visible: a shimmering bubble over the plaza. The
	-- lower half sits below the floor and is never seen.
	local bubble = makePart(
		"SafeZoneBubble",
		Vector3.new(ARENA.PLAZA_RADIUS * 2, ARENA.PLAZA_RADIUS * 2, ARENA.PLAZA_RADIUS * 2),
		CFrame.new(ARENA.CENTER.X, PLAZA_TOP, ARENA.CENTER.Z),
		folder
	)
	bubble.Shape = Enum.PartType.Ball
	bubble.Material = Enum.Material.ForceField
	bubble.Color = Color3.fromRGB(120, 200, 255)
	bubble.Transparency = 0.35
	bubble.CanCollide = false
	bubble.CanQuery = false
	bubble.CastShadow = false

	-- Lamp posts around the edge, alternating Christmas red and green.
	local posts = 10
	for index = 1, posts do
		local spot = around(ARENA.PLAZA_RADIUS - 1.6, index, posts)

		local post = makePart(
			`PlazaPost{index}`,
			Vector3.new(0.7, 8, 0.7),
			CFrame.new(Vector3.new(spot.X, PLAZA_TOP + 4, spot.Z)),
			folder
		)
		post.Color = Color3.fromRGB(32, 38, 54)
		post.Material = Enum.Material.Metal

		local lamp = makePart(
			`PlazaLamp{index}`,
			Vector3.new(1.6, 1.6, 1.6),
			CFrame.new(Vector3.new(spot.X, PLAZA_TOP + 8.6, spot.Z)),
			folder
		)
		lamp.Shape = Enum.PartType.Ball
		lamp.Color = if index % 2 == 0
			then Color3.fromRGB(226, 62, 62)
			else Color3.fromRGB(70, 200, 110)
		lamp.Material = Enum.Material.Neon
		lamp.CanCollide = false

		local bulb = Instance.new("PointLight")
		bulb.Color = lamp.Color
		bulb.Brightness = 2
		bulb.Range = 18
		bulb.Parent = lamp
	end

	-- The pad itself. Solid and visible, top flush with the deck, so a new
	-- character stands on it from the first frame.
	local spawnLocation = Instance.new("SpawnLocation")
	spawnLocation.Name = "ArenaSpawnLocation"
	spawnLocation.Size = Vector3.new(10, PAD_HEIGHT, 10)
	spawnLocation.CFrame = CFrame.new(ARENA.CENTER.X, PLAZA_TOP + PAD_HEIGHT / 2, ARENA.CENTER.Z)
	spawnLocation.Anchored = true
	spawnLocation.CanCollide = true
	spawnLocation.Color = Color3.fromRGB(150, 215, 255)
	spawnLocation.Material = Enum.Material.Glass
	spawnLocation.Transparency = 0.15
	spawnLocation.TopSurface = Enum.SurfaceType.Smooth
	spawnLocation.BottomSurface = Enum.SurfaceType.Smooth
	-- Duration 0 because spawn protection is handled by SwordService, which
	-- also drops it when you attack. Neutral so it is not tied to a team.
	spawnLocation.Duration = 0
	spawnLocation.Neutral = true
	spawnLocation.Parent = folder

	local padGlow = Instance.new("PointLight")
	padGlow.Color = Color3.fromRGB(150, 215, 255)
	padGlow.Brightness = 3
	padGlow.Range = 20
	padGlow.Parent = spawnLocation

	-- A floating sign over the pad so nobody wonders where they are.
	local sign = Instance.new("BillboardGui")
	sign.Name = "SafeZoneSign"
	sign.Size = UDim2.fromScale(18, 3)
	sign.StudsOffsetWorldSpace = Vector3.new(0, 16, 0)
	sign.MaxDistance = 250
	sign.Adornee = spawnLocation
	sign.Parent = spawnLocation

	local text = Instance.new("TextLabel")
	text.BackgroundTransparency = 1
	text.Size = UDim2.fromScale(1, 1)
	text.Font = Enum.Font.GothamBlack
	text.TextScaled = true
	text.TextColor3 = Color3.fromRGB(140, 235, 160)
	text.TextStrokeTransparency = 0.3
	text.Text = "SAFE ZONE"
	text.Parent = sign

	arenaSpawn = spawnLocation
end

--------------------------------------------------------------------------------
-- Wall and glass roof
--------------------------------------------------------------------------------

local function buildWall(folder: Folder)
	local segments = 36
	local height = ARENA.WALL_HEIGHT

	for index = 1, segments do
		local from = around(ARENA.RADIUS, index, segments)
		local to = around(ARENA.RADIUS, index + 1, segments)
		local span = (to - from).Magnitude
		local mid = (from + to) / 2

		local wall = makePart(
			`ArenaWall{index}`,
			Vector3.new(2, height, span + 1),
			CFrame.lookAt(
				Vector3.new(mid.X, FLOOR_TOP + height / 2, mid.Z),
				Vector3.new(to.X, FLOOR_TOP + height / 2, to.Z)
			),
			folder
		)
		wall.Color = Color3.fromRGB(196, 214, 236)
		wall.Material = Enum.Material.Ice

		-- Snow along the top of the wall.
		local cap = makePart(
			`ArenaWallCap{index}`,
			Vector3.new(3, 1, span + 1),
			CFrame.lookAt(
				Vector3.new(mid.X, FLOOR_TOP + height + 0.5, mid.Z),
				Vector3.new(to.X, FLOOR_TOP + height + 0.5, to.Z)
			),
			folder
		)
		cap.Color = Color3.fromRGB(246, 250, 255)
		cap.Material = Enum.Material.Snow
	end
end

-- The roof: a lattice hemisphere springing from the top of the wall, clad in
-- glass. Roblox has no curved surface, so it is many flat faces -- dense
-- enough and the seams read as panelling rather than as a mistake.
local function buildRoof(folder: Folder)
	local radius = ARENA.RADIUS
	local base = Vector3.new(ARENA.CENTER.X, FLOOR_TOP + ARENA.WALL_HEIGHT, ARENA.CENTER.Z)

	local function pointOn(ribAngle: number, climb: number): Vector3
		return base
			+ Vector3.new(
				math.cos(ribAngle) * math.cos(climb) * radius,
				math.sin(climb) * radius,
				math.sin(ribAngle) * math.cos(climb) * radius
			)
	end

	for rib = 1, ARENA.DOME_RIBS do
		local a = (rib - 1) / ARENA.DOME_RIBS * math.pi * 2
		local b = rib / ARENA.DOME_RIBS * math.pi * 2

		for segment = 0, ARENA.DOME_SEGMENTS - 1 do
			local low = segment / ARENA.DOME_SEGMENTS * (math.pi / 2)
			local high = (segment + 1) / ARENA.DOME_SEGMENTS * (math.pi / 2)

			-- Rib beam along this cell's leading edge.
			local from = pointOn(a, low)
			local to = pointOn(a, high)
			local beam = makePart(
				`RoofRib{rib}_{segment}`,
				Vector3.new(1.1, 1.1, (to - from).Magnitude),
				CFrame.lookAt((from + to) / 2, to),
				folder
			)
			beam.Color = Color3.fromRGB(58, 66, 84)
			beam.Material = Enum.Material.Metal
			beam.CanCollide = false

			-- Glass pane filling the cell, laid flat against the sphere.
			local corners = { pointOn(a, low), pointOn(b, low), pointOn(a, high), pointOn(b, high) }
			local center = (corners[1] + corners[2] + corners[3] + corners[4]) / 4
			local width = (corners[2] - corners[1]).Magnitude
			local tall = (corners[3] - corners[1]).Magnitude
			local normal = (center - base).Unit

			local pane = makePart(
				`RoofPane{rib}_{segment}`,
				Vector3.new(width + 0.8, tall + 0.8, 0.3),
				CFrame.lookAt(center, center + normal),
				folder
			)
			pane.Color = Color3.fromRGB(176, 214, 244)
			pane.Material = Enum.Material.Glass
			pane.Transparency = 0.8
			pane.Reflectance = 0.1
			-- Solid, so there is no way out over the top either.
			pane.CanCollide = true
			pane.CastShadow = false
		end

		-- Fairy light at the foot of each rib.
		local lightSpot = pointOn(a, 0)
		local bulb =
			makePart(`RoofLight{rib}`, Vector3.new(1.6, 1.6, 1.6), CFrame.new(lightSpot), folder)
		bulb.Shape = Enum.PartType.Ball
		bulb.Color = if rib % 3 == 0
			then Color3.fromRGB(255, 208, 92)
			elseif rib % 3 == 1 then Color3.fromRGB(226, 62, 62)
			else Color3.fromRGB(70, 200, 110)
		bulb.Material = Enum.Material.Neon
		bulb.CanCollide = false
	end
end

--------------------------------------------------------------------------------
-- Christmas dressing
--------------------------------------------------------------------------------

-- Roblox has no cone primitive, so a tree is stacked cylinders of decreasing
-- radius. It reads as a stylised pine, which suits the rest of the art.
local function buildTree(position: Vector3, scale: number, folder: Folder)
	local trunk = makePart(
		"TreeTrunk",
		Vector3.new(2 * scale, 6 * scale, 2 * scale),
		CFrame.new(position + Vector3.new(0, 3 * scale, 0)),
		folder
	)
	trunk.Color = Color3.fromRGB(86, 56, 36)
	trunk.Material = Enum.Material.Wood

	local tiers = { { 11, 5 }, { 8, 4.4 }, { 5.4, 3.8 } }
	local height = 6 * scale

	for index, tier in tiers do
		local diameter, thickness = tier[1] * scale, tier[2] * scale

		local tierPart = makePart(
			`TreeTier{index}`,
			Vector3.new(thickness, diameter, diameter),
			CFrame.new(position + Vector3.new(0, height + thickness / 2, 0))
				* CFrame.Angles(0, 0, math.rad(90)),
			folder
		)
		tierPart.Color = Color3.fromRGB(34, 92, 52)
		tierPart.Material = Enum.Material.Grass
		tierPart.CanCollide = index == 1

		local shape = Instance.new("SpecialMesh")
		shape.MeshType = Enum.MeshType.Cylinder
		shape.Parent = tierPart

		-- Snow sitting on each tier.
		local snow = makePart(
			`TreeSnow{index}`,
			Vector3.new(0.5 * scale, diameter * 0.92, diameter * 0.92),
			CFrame.new(position + Vector3.new(0, height + thickness + 0.1, 0))
				* CFrame.Angles(0, 0, math.rad(90)),
			folder
		)
		snow.Color = Color3.fromRGB(248, 251, 255)
		snow.Material = Enum.Material.Snow
		snow.CanCollide = false

		local snowShape = Instance.new("SpecialMesh")
		snowShape.MeshType = Enum.MeshType.Cylinder
		snowShape.Parent = snow

		height += thickness
	end

	local star = makePart(
		"TreeStar",
		Vector3.new(2.2 * scale, 2.2 * scale, 2.2 * scale),
		CFrame.new(position + Vector3.new(0, height + 1.6 * scale, 0)),
		folder
	)
	star.Shape = Enum.PartType.Ball
	star.Color = Color3.fromRGB(255, 212, 96)
	star.Material = Enum.Material.Neon
	star.CanCollide = false

	local shine = Instance.new("PointLight")
	shine.Color = star.Color
	shine.Brightness = 3
	shine.Range = 26
	shine.Parent = star
end

local function buildGift(position: Vector3, size: number, color: Color3, folder: Folder)
	local box = makePart(
		"Gift",
		Vector3.new(size, size, size),
		CFrame.new(position + Vector3.new(0, size / 2, 0)),
		folder
	)
	box.Color = color
	box.Material = Enum.Material.SmoothPlastic

	for _, axis in { Vector3.new(1, 0, 0), Vector3.new(0, 0, 1) } do
		local ribbon = makePart(
			"GiftRibbon",
			Vector3.new(
				if axis.X > 0 then size + 0.1 else size * 0.22,
				size + 0.1,
				if axis.Z > 0 then size + 0.1 else size * 0.22
			),
			box.CFrame,
			folder
		)
		ribbon.Color = Color3.fromRGB(255, 214, 102)
		ribbon.Material = Enum.Material.SmoothPlastic
		ribbon.CanCollide = false
	end
end

local function buildCandyCane(position: Vector3, folder: Folder)
	local pole = makePart(
		"CandyCane",
		Vector3.new(1.2, 14, 1.2),
		CFrame.new(position + Vector3.new(0, 7, 0)),
		folder
	)
	pole.Color = Color3.fromRGB(248, 250, 255)
	pole.Material = Enum.Material.SmoothPlastic

	for band = 1, 5 do
		local stripe = makePart(
			`CandyStripe{band}`,
			Vector3.new(1.35, 1.2, 1.35),
			CFrame.new(position + Vector3.new(0, band * 2.4, 0)),
			folder
		)
		stripe.Color = Color3.fromRGB(214, 48, 54)
		stripe.Material = Enum.Material.SmoothPlastic
		stripe.CanCollide = false
	end
end

local function buildDecorations(folder: Folder)
	-- Trees and candy canes just inside the wall, out of the fighting lanes.
	local treeCount = 12
	for index = 1, treeCount do
		local spot = around(ARENA.RADIUS * 0.88, index, treeCount)
		buildTree(Vector3.new(spot.X, FLOOR_TOP, spot.Z), 1.1 + (index % 3) * 0.25, folder)
	end

	for index = 1, 8 do
		local spot = around(ARENA.RADIUS * 0.7, index + 0.5, 8)
		buildCandyCane(Vector3.new(spot.X, FLOOR_TOP, spot.Z), folder)
	end

	-- Presents scattered around the plaza edge.
	local palette = {
		Color3.fromRGB(198, 44, 50),
		Color3.fromRGB(46, 140, 70),
		Color3.fromRGB(72, 108, 196),
		Color3.fromRGB(236, 196, 84),
	}
	local giftRing = (ARENA.PLAZA_RADIUS + ARENA.RADIUS * 0.7) / 2
	for index = 1, 14 do
		local spot = around(giftRing + (index % 3 - 1) * 5, index, 14)
		buildGift(
			Vector3.new(spot.X, FLOOR_TOP, spot.Z),
			3 + (index % 3),
			palette[(index % #palette) + 1],
			folder
		)
	end

	-- Snowfall. One emitter high over the middle, wide enough to cover the
	-- whole floor, is far cheaper than scattering emitters around.
	local sky = makePart(
		"Snowfall",
		Vector3.new(ARENA.RADIUS * 1.5, 1, ARENA.RADIUS * 1.5),
		CFrame.new(
			ARENA.CENTER.X,
			FLOOR_TOP + ARENA.WALL_HEIGHT + ARENA.RADIUS * 0.75,
			ARENA.CENTER.Z
		),
		folder
	)
	sky.Transparency = 1
	sky.CanCollide = false

	local snow = Instance.new("ParticleEmitter")
	snow.Name = "Snow"
	snow.Rate = 90
	snow.Lifetime = NumberRange.new(9, 14)
	snow.Speed = NumberRange.new(10, 18)
	snow.SpreadAngle = Vector2.new(12, 12)
	snow.Size = NumberSequence.new(0.7)
	snow.Transparency = NumberSequence.new(0.25)
	snow.Color = ColorSequence.new(Color3.fromRGB(255, 255, 255))
	snow.Rotation = NumberRange.new(0, 360)
	snow.RotSpeed = NumberRange.new(-40, 40)
	snow.EmissionDirection = Enum.NormalId.Bottom
	snow.Acceleration = Vector3.new(2, -6, 1)
	snow.Parent = sky
end

--------------------------------------------------------------------------------
-- Assembly
--------------------------------------------------------------------------------

local function buildArena(): Folder
	local folder = Instance.new("Folder")
	folder.Name = "Arena"

	-- Each stage on its own, so a fault in the decorations cannot cost you
	-- the floor or the spawn. The spawn stages go first for the same reason.
	-- Named fields, not { name, fn } pairs: Luau has no tuple types, so a
	-- table type like { string, (Folder) -> () } is a syntax error.
	local stages: { { name: string, build: (Folder) -> () } } = {
		{ name = "floor", build = buildFloor },
		{ name = "plaza", build = buildPlaza },
		{ name = "wall", build = buildWall },
		{ name = "roof", build = buildRoof },
		{ name = "decorations", build = buildDecorations },
	}

	for _, stage in stages do
		-- Annotated `string?` so pcall's second return value is typed: on a
		-- function that returns nothing, pcall hands back only a boolean.
		local ok, err = pcall(function(): string?
			stage.build(folder)
			return nil
		end)
		if not ok then
			warn(`[SwordArena] arena stage "{stage.name}" failed: {err}`)
			table.insert(buildFailures, `arena {stage.name}: {err}`)
		end
	end

	folder.Parent = workspace
	return folder
end

--------------------------------------------------------------------------------
-- Queries used by the other systems
--------------------------------------------------------------------------------

-- Horizontal distance from the arena centre.
function ArenaService.distanceFromCenter(position: Vector3): number
	local flat = Vector3.new(position.X - ARENA.CENTER.X, 0, position.Z - ARENA.CENTER.Z)
	return flat.Magnitude
end

-- True on the plaza: no PvP, no time earned.
function ArenaService.isSafe(position: Vector3): boolean
	if math.abs(position.Y - ARENA.CENTER.Y) > ARENA.RADIUS then
		return false
	end
	return ArenaService.distanceFromCenter(position) <= ARENA.PLAZA_RADIUS
end

-- Where a life should begin: the plaza, with a little scatter so two people
-- respawning together do not land inside each other.
function ArenaService.spawnCFrame(): CFrame
	local scatter = Vector3.new(math.random(-8, 8), 0, math.random(-8, 8))
	return CFrame.new(Vector3.new(ARENA.CENTER.X, PLAZA_TOP + 4, ARENA.CENTER.Z) + scatter)
end

-- Evenly spaced stands around the plaza, facing inward, for the sword
-- podiums. SwordService fills them in because it is the system that knows
-- what swords exist.
function ArenaService.podiumCFrames(count: number): { CFrame }
	local spots: { CFrame } = {}
	local radius = ARENA.PLAZA_RADIUS * 0.6

	for index = 1, count do
		-- Offset by a half step so no podium sits directly on the spawn.
		local angle = ((index - 0.5) / count) * math.pi * 2
		local position = Vector3.new(
			ARENA.CENTER.X + math.cos(angle) * radius,
			PLAZA_TOP,
			ARENA.CENTER.Z + math.sin(angle) * radius
		)
		table.insert(
			spots,
			CFrame.lookAt(position, Vector3.new(ARENA.CENTER.X, PLAZA_TOP, ARENA.CENTER.Z))
		)
	end

	return spots
end

-- World Y of the walkable floor.
function ArenaService.floorTop(): number
	return FLOOR_TOP
end

-- A random point on the open floor between the plaza and the wall, at floor
-- height. Uniform by area -- picking the radius directly would bunch points
-- up near the middle.
function ArenaService.randomOpenSpot(margin: number): Vector3
	local inner = ARENA.PLAZA_RADIUS + margin
	local outer = ARENA.RADIUS - margin
	local radius = math.sqrt(math.random() * (outer * outer - inner * inner) + inner * inner)
	local angle = math.random() * math.pi * 2

	return Vector3.new(
		ARENA.CENTER.X + math.cos(angle) * radius,
		FLOOR_TOP,
		ARENA.CENTER.Z + math.sin(angle) * radius
	)
end

function ArenaService.arenaFolder(): Instance?
	return workspace:FindFirstChild("Arena")
end

--------------------------------------------------------------------------------
-- Lifecycle
--------------------------------------------------------------------------------

-- Pointing RespawnLocation at the plaza pad means Roblox places the character
-- there to begin with. The position check afterwards is only a backstop for
-- the case where the pad is missing; normally it never fires, which is the
-- point -- being moved after spawning is what looked like a fling.
local function placeInArena(character: Model)
	local rig = Character.rig(character)
	if not rig then
		return
	end

	local position = rig.root.Position
	local outside = ArenaService.distanceFromCenter(position) > ARENA.RADIUS
		or math.abs(position.Y - ARENA.CENTER.Y) > ARENA.RADIUS

	if outside then
		character:PivotTo(ArenaService.spawnCFrame())
		rig.root.AssemblyLinearVelocity = Vector3.zero
	end
end

function ArenaService.start()
	local function track(player: Player)
		-- Guarded because the pad does not exist when a custom arena is in
		-- use; the position backstop below covers that case.
		if arenaSpawn then
			player.RespawnLocation = arenaSpawn
		end

		player.CharacterAdded:Connect(placeInArena)
		if player.Character then
			placeInArena(player.Character)
		end
	end

	for _, player in Players:GetPlayers() do
		track(player)
	end
	Players.PlayerAdded:Connect(track)
end

function ArenaService.init()
	if ARENA.GENERATE_PLACEHOLDER then
		local existing = workspace:FindFirstChild("Arena")
		if existing then
			existing:Destroy()
		end

		clearDefaultScene()
		buildArena()
	else
		-- A custom arena must supply its own SpawnLocation.
		workspace:WaitForChild("Arena")
	end
end

return ArenaService
