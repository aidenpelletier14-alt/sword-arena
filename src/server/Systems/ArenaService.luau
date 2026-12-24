--!strict
-- Builds the whole world: a snowfield inside an ice wall under a glass roof,
-- with a checker-tiled spawn plaza in the middle that is also the safe zone.
--
-- One art direction throughout -- low-poly Christmas: snow white, pine green,
-- deep red and warm gold. Things are grouped on purpose (presents under the
-- tree, lights along the wall) rather than sprinkled at random.
--
-- Everything is generated from code so the place is playable the moment Rojo
-- syncs. Set ARENA.GENERATE_PLACEHOLDER to false once you have your own model
-- named "Arena"; it then needs its own SpawnLocation.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Character = require(Shared:WaitForChild("Util"):WaitForChild("Character"))

local ARENA = Config.ARENA
local WORLD = Config.WORLD

local ArenaService = {}

-- The SpawnLocation in the middle of the plaza. Players are pointed at it
-- explicitly, so nothing else in the place can win the spawn.
local arenaSpawn: SpawnLocation? = nil

-- Anything that went wrong building the world, for the bootstrap to surface.
local buildFailures: { string } = {}

local CENTER = ARENA.CENTER
local FLOOR_TOP = CENTER.Y + 2
local PLAZA_HALF = ARENA.PLAZA_SIZE / 2
-- The plaza is raised a little off the snow.
local PLAZA_BASE_TOP = FLOOR_TOP + 0.8
local TILE_THICKNESS = 0.4
local PLAZA_TOP = PLAZA_BASE_TOP + TILE_THICKNESS
-- Roblox stands a new character on a SpawnLocation's top face, so with the pad
-- solid and sitting on the tiles you appear on your feet -- no drop.
local PAD_HEIGHT = 1

-- The palette. Everything below draws from these.
local SNOW = Color3.fromRGB(244, 247, 252)
local CREAM = Color3.fromRGB(240, 232, 220)
local CANDY_RED = Color3.fromRGB(196, 30, 42)
local DEEP_RED = Color3.fromRGB(150, 24, 34)
local PINE = Color3.fromRGB(38, 98, 60)
local PINE_LIGHT = Color3.fromRGB(52, 120, 74)
local BARK = Color3.fromRGB(88, 58, 38)
local GOLD = Color3.fromRGB(255, 200, 70)
local BULBS = {
	Color3.fromRGB(232, 52, 52),
	Color3.fromRGB(255, 196, 60),
	Color3.fromRGB(60, 190, 100),
	Color3.fromRGB(80, 150, 255),
}

--------------------------------------------------------------------------------
-- Building blocks
--------------------------------------------------------------------------------

local function makePart(
	name: string,
	size: Vector3,
	cframe: CFrame,
	color: Color3,
	material: Enum.Material,
	parent: Instance
): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.CFrame = cframe
	part.Color = color
	part.Material = material
	part.Anchored = true
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Parent = parent
	return part
end

local function makeBall(
	name: string,
	diameter: number,
	position: Vector3,
	color: Color3,
	material: Enum.Material,
	parent: Instance
): Part
	local part = makePart(
		name,
		Vector3.new(diameter, diameter, diameter),
		CFrame.new(position),
		color,
		material,
		parent
	)
	part.Shape = Enum.PartType.Ball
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
		CFrame.new(CENTER.X, y, CENTER.Z) * CFrame.Angles(0, 0, math.rad(90)),
		SNOW,
		Enum.Material.Snow,
		parent
	)
	local shape = Instance.new("SpecialMesh")
	shape.MeshType = Enum.MeshType.Cylinder
	shape.Parent = disc
	return disc
end

-- A point on the floor, relative to the arena centre.
local function floorAt(x: number, z: number): Vector3
	return Vector3.new(CENTER.X + x, FLOOR_TOP, CENTER.Z + z)
end

local function around(radius: number, index: number, count: number): Vector3
	local angle = (index - 1) / count * math.pi * 2
	return floorAt(math.cos(angle) * radius, math.sin(angle) * radius)
end

-- A vertical pole in alternating red and white bands, which is most of what
-- makes something read as candy.
local function candyPole(
	name: string,
	base: Vector3,
	height: number,
	width: number,
	parent: Instance
)
	makePart(
		name,
		Vector3.new(width, height, width),
		CFrame.new(base + Vector3.new(0, height / 2, 0)),
		SNOW,
		Enum.Material.SmoothPlastic,
		parent
	)

	local bands = math.floor(height / 1.6)
	for band = 1, bands, 2 do
		local stripe = makePart(
			`{name}Stripe{band}`,
			Vector3.new(width + 0.12, 0.8, width + 0.12),
			-- A slight tilt on each stripe suggests the spiral.
			CFrame.new(base + Vector3.new(0, band * 1.6 - 0.4, 0))
				* CFrame.Angles(0, 0, math.rad(14)),
			CANDY_RED,
			Enum.Material.SmoothPlastic,
			parent
		)
		stripe.CanCollide = false
	end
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
-- used to abort this whole function, and with it the arena build. Each delete
-- is also wrapped, so no single locked instance can stop the world being built.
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
-- Floor
--------------------------------------------------------------------------------

local function buildFloor(folder: Folder)
	makeDisc("ArenaFloor", ARENA.RADIUS, CENTER.Y, 4, folder)

	-- Drifts: low flattened mounds so the snowfield is not a flat plate.
	for index = 1, 10 do
		local spot = around(ARENA.RADIUS * (0.45 + (index % 3) * 0.13), index + 0.3, 10)
		local mound = makePart(
			"SnowDrift",
			Vector3.new(14, 3, 10),
			CFrame.new(spot) * CFrame.Angles(0, index * 0.9, 0),
			SNOW,
			Enum.Material.Snow,
			folder
		)
		local shape = Instance.new("SpecialMesh")
		shape.MeshType = Enum.MeshType.Sphere
		shape.Parent = mound
		mound.CanCollide = false
	end
end

--------------------------------------------------------------------------------
-- Trees, presents, candy canes
--------------------------------------------------------------------------------

-- A low-poly pine. Roblox has no cone, so each tier is two square slabs, one
-- turned 45 degrees, which makes an octagon -- the faceted look Roblox
-- Christmas maps use. Each tier carries its own cap of snow.
-- Where each pine stands and how wide it is, so zones can keep clear of them.
local pines: { { position: Vector3, radius: number } } = {}

-- A low-poly pine. Roblox has no cone, so each tier is two square slabs, one
-- turned 45 degrees, which makes an octagon -- the faceted look Roblox
-- Christmas maps use. Each tier carries its own cap of snow.
--
-- No two faces may share a plane, or they flicker against each other
-- (z-fighting): the turned slab is a little shorter than the square one, and
-- each snow cap is a different width from the tier that sits on it. Only the
-- trunk is solid, so nobody snags on the branches.
local function buildPine(base: Vector3, scale: number, ornaments: boolean, folder: Instance)
	local trunkHeight = 4 * scale
	makePart(
		"PineTrunk",
		Vector3.new(1.4 * scale, trunkHeight, 1.4 * scale),
		CFrame.new(base + Vector3.new(0, trunkHeight / 2, 0)),
		BARK,
		Enum.Material.Wood,
		folder
	)

	local tiers = { { 10, 3.2 }, { 7.6, 3 }, { 5.4, 2.8 }, { 3.2, 2.6 } }
	local y = trunkHeight * 0.75

	for index, tier in tiers do
		local width, height = tier[1] * scale, tier[2] * scale
		local center = base + Vector3.new(0, y + height / 2, 0)

		local square = makePart(
			`PineTier{index}`,
			Vector3.new(width, height, width),
			CFrame.new(center),
			PINE,
			Enum.Material.SmoothPlastic,
			folder
		)
		square.CanCollide = false

		local turned = makePart(
			`PineTier{index}Turned`,
			Vector3.new(width * 0.98, height * 0.92, width * 0.98),
			CFrame.new(center) * CFrame.Angles(0, math.rad(45), 0),
			PINE_LIGHT,
			Enum.Material.SmoothPlastic,
			folder
		)
		turned.CanCollide = false

		-- Two caps, different widths and thicknesses, neither matching the
		-- next tier up.
		for turn = 0, 1 do
			local snow = makePart(
				`PineSnow{index}`,
				Vector3.new(
					width * (0.88 - turn * 0.05),
					(0.46 - turn * 0.06) * scale,
					width * (0.88 - turn * 0.05)
				),
				CFrame.new(center + Vector3.new(0, height / 2 + (0.2 - turn * 0.04) * scale, 0))
					* CFrame.Angles(0, turn * math.rad(45), 0),
				SNOW,
				Enum.Material.Snow,
				folder
			)
			snow.CanCollide = false
		end

		if ornaments then
			for corner = 1, 4 do
				local angle = corner / 4 * math.pi * 2 + index * 0.6
				local spot = center
					+ Vector3.new(
						math.cos(angle) * width * 0.56,
						-height * 0.3,
						math.sin(angle) * width * 0.56
					)
				local bauble = makeBall(
					"Bauble",
					0.9 * scale,
					spot,
					BULBS[((corner + index) % #BULBS) + 1],
					Enum.Material.Neon,
					folder
				)
				bauble.CanCollide = false
			end
		end

		-- Tiers overlap so no gap of trunk shows between them.
		y += height * 0.72
	end

	-- Star: two thin bars crossed in a vertical plane, round a ball.
	local top = base + Vector3.new(0, y + 1.6 * scale, 0)
	for _, tilt in { 45, -45 } do
		local ray = makePart(
			"StarRay",
			Vector3.new(0.35 * scale, 2.4 * scale, 0.3 * scale),
			CFrame.new(top) * CFrame.Angles(0, 0, math.rad(tilt)),
			GOLD,
			Enum.Material.Neon,
			folder
		)
		ray.CanCollide = false
	end
	local heart = makeBall("Star", 1.1 * scale, top, GOLD, Enum.Material.Neon, folder)
	heart.CanCollide = false

	local shine = Instance.new("PointLight")
	shine.Color = GOLD
	shine.Brightness = 2
	shine.Range = 18 * scale
	shine.Parent = heart

	table.insert(pines, { position = base, radius = 5 * scale })
end

local function buildPresent(
	base: Vector3,
	size: Vector3,
	color: Color3,
	ribbon: Color3,
	turn: number,
	folder: Instance
)
	local frame = CFrame.new(base + Vector3.new(0, size.Y / 2, 0)) * CFrame.Angles(0, turn, 0)
	makePart("Present", size, frame, color, Enum.Material.SmoothPlastic, folder)

	for _, across in
		{
			Vector3.new(size.X + 0.08, size.Y + 0.08, size.Z * 0.2),
			Vector3.new(size.X * 0.2, size.Y + 0.08, size.Z + 0.08),
		}
	do
		local band = makePart("Ribbon", across, frame, ribbon, Enum.Material.SmoothPlastic, folder)
		band.CanCollide = false
	end

	-- A bow: two small loops on top.
	for _, side in { -1, 1 } do
		local loop = makePart(
			"Bow",
			Vector3.new(0.7, 0.5, 0.35),
			frame
				* CFrame.new(side * 0.35, size.Y / 2 + 0.2, 0)
				* CFrame.Angles(0, 0, math.rad(side * 30)),
			ribbon,
			Enum.Material.SmoothPlastic,
			folder
		)
		loop.CanCollide = false
	end
end

local function buildCandyCane(base: Vector3, facing: number, folder: Instance)
	local height = 11
	candyPole("CandyCane", base, height, 1.1, folder)

	-- The hook: a short chain of bars curving over and down.
	local top = base + Vector3.new(0, height, 0)
	local hook = CFrame.new(top) * CFrame.Angles(0, facing, 0)
	local radius = 1.3
	for step = 1, 4 do
		local a0 = (step - 1) / 4 * math.pi
		local a1 = step / 4 * math.pi
		local p0 = hook * Vector3.new(radius - math.cos(a0) * radius, math.sin(a0) * radius, 0)
		local p1 = hook * Vector3.new(radius - math.cos(a1) * radius, math.sin(a1) * radius, 0)
		local bend = makePart(
			"CandyHook",
			Vector3.new(1.1, 1.1, (p1 - p0).Magnitude + 0.3),
			CFrame.lookAt((p0 + p1) / 2, p1),
			if step % 2 == 0 then CANDY_RED else SNOW,
			Enum.Material.SmoothPlastic,
			folder
		)
		bend.CanCollide = false
	end
end

local function buildDecorations(folder: Folder)
	-- A ring of pines just inside the wall, out of the fighting lanes.
	local pines = 14
	for index = 1, pines do
		local spot = around(ARENA.RADIUS * 0.86, index, pines)
		buildPine(spot, 1.2 + (index % 3) * 0.22, false, folder)
	end

	-- Candy canes in a looser ring, between the pines and the plaza.
	local canes = 8
	for index = 1, canes do
		local spot = around(ARENA.RADIUS * 0.6, index + 0.5, canes)
		local facing = math.atan2(spot.X - CENTER.X, spot.Z - CENTER.Z)
		buildCandyCane(spot, facing, folder)
	end
end

--------------------------------------------------------------------------------
-- The spawn plaza
--------------------------------------------------------------------------------

-- A "SAFE ZONE" gate: two candy poles, a snow-capped beam, and a sign that
-- reads from both sides.
local function buildGate(center: Vector3, facing: number, folder: Instance)
	local frame = CFrame.new(center) * CFrame.Angles(0, facing, 0)
	local span = 14
	local height = 11

	for _, side in { -1, 1 } do
		local foot = (frame * CFrame.new(side * span / 2, 0, 0)).Position
		candyPole("GatePost", foot, height, 1.2, folder)
		local finial = makeBall(
			"GateFinial",
			1.4,
			foot + Vector3.new(0, height + 0.6, 0),
			GOLD,
			Enum.Material.Neon,
			folder
		)
		finial.CanCollide = false
	end

	local beam = makePart(
		"GateBeam",
		Vector3.new(span + 1.6, 1, 1.2),
		frame * CFrame.new(0, height - 0.4, 0),
		DEEP_RED,
		Enum.Material.SmoothPlastic,
		folder
	)
	beam.CanCollide = false
	local snow = makePart(
		"GateSnow",
		Vector3.new(span + 2, 0.5, 1.6),
		frame * CFrame.new(0, height + 0.35, 0),
		SNOW,
		Enum.Material.Snow,
		folder
	)
	snow.CanCollide = false

	local board = makePart(
		"GateSign",
		Vector3.new(span - 2, 2.6, 0.3),
		frame * CFrame.new(0, height - 2.4, 0),
		CREAM,
		Enum.Material.SmoothPlastic,
		folder
	)
	board.CanCollide = false

	for _, face in { Enum.NormalId.Front, Enum.NormalId.Back } do
		local surface = Instance.new("SurfaceGui")
		surface.Face = face
		surface.CanvasSize = Vector2.new(480, 104)
		surface.LightInfluence = 0
		surface.Parent = board

		local title = Instance.new("TextLabel")
		title.BackgroundTransparency = 1
		title.AnchorPoint = Vector2.new(0.5, 0.5)
		title.Position = UDim2.fromScale(0.5, 0.5)
		title.Size = UDim2.fromScale(0.92, 0.8)
		title.Font = Enum.Font.FredokaOne
		title.TextScaled = true
		title.TextColor3 = Color3.fromRGB(40, 140, 72)
		title.Text = "SAFE ZONE"
		title.Parent = surface
	end
end

local function buildPlaza(folder: Folder)
	local size = ARENA.PLAZA_SIZE
	local tile = ARENA.PLAZA_TILE
	local count = math.floor(size / tile)

	makePart(
		"PlazaDeck",
		Vector3.new(size, PLAZA_BASE_TOP - FLOOR_TOP, size),
		CFrame.new(CENTER.X, (FLOOR_TOP + PLAZA_BASE_TOP) / 2, CENTER.Z),
		DEEP_RED,
		Enum.Material.SmoothPlastic,
		folder
	)

	-- Checker floor in deep red and cream.
	for row = 0, count - 1 do
		for column = 0, count - 1 do
			local x = -PLAZA_HALF + (column + 0.5) * tile
			local z = -PLAZA_HALF + (row + 0.5) * tile
			makePart(
				"PlazaTile",
				Vector3.new(tile, TILE_THICKNESS, tile),
				CFrame.new(CENTER.X + x, PLAZA_BASE_TOP + TILE_THICKNESS / 2, CENTER.Z + z),
				if (row + column) % 2 == 0 then DEEP_RED else CREAM,
				Enum.Material.SmoothPlastic,
				folder
			)
		end
	end

	-- Candy-stripe curb around the edge: low enough to walk over, there to
	-- mark the safe line.
	local block = tile
	local perSide = math.floor(size / block)
	for side = 0, 3 do
		local turn = side * math.pi / 2
		for index = 0, perSide - 1 do
			local along = -PLAZA_HALF + (index + 0.5) * block
			local offset = CFrame.Angles(0, turn, 0) * Vector3.new(along, 0, PLAZA_HALF + 0.6)
			local curb = makePart(
				"Curb",
				Vector3.new(block, 0.9, 1.2),
				CFrame.new(Vector3.new(CENTER.X, PLAZA_TOP + 0.05, CENTER.Z) + offset)
					* CFrame.Angles(0, turn, 0),
				if index % 2 == 0 then CANDY_RED else SNOW,
				Enum.Material.SmoothPlastic,
				folder
			)
			curb.TopSurface = Enum.SurfaceType.Smooth
		end
	end

	-- A gate in the middle of each side.
	for side = 0, 3 do
		local turn = side * math.pi / 2
		local spot = Vector3.new(CENTER.X, PLAZA_TOP, CENTER.Z)
			+ CFrame.Angles(0, turn, 0) * Vector3.new(0, 0, PLAZA_HALF + 0.6)
		buildGate(spot, turn, folder)
	end

	-- The centrepiece: a big decorated tree in one corner with the presents
	-- piled underneath it, where presents belong.
	local treeSpot =
		Vector3.new(CENTER.X + PLAZA_HALF * 0.58, PLAZA_TOP, CENTER.Z + PLAZA_HALF * 0.58)
	buildPine(treeSpot, 2, true, folder)

	-- Named fields: a positional { Vector3, Vector3, Color3, Color3 } is typed by
	-- its first element in Luau, and the colours then fail to convert.
	local presents = {
		{
			offset = Vector3.new(-5, 0, 3),
			size = Vector3.new(3, 2.4, 3),
			color = CANDY_RED,
			ribbon = GOLD,
		},
		{
			offset = Vector3.new(-3, 0, 6),
			size = Vector3.new(2.2, 1.8, 2.6),
			color = Color3.fromRGB(46, 132, 76),
			ribbon = SNOW,
		},
		{
			offset = Vector3.new(3, 0, -5.5),
			size = Vector3.new(3.4, 2, 2.4),
			color = Color3.fromRGB(60, 100, 190),
			ribbon = GOLD,
		},
		{
			offset = Vector3.new(5.5, 0, -2.5),
			size = Vector3.new(2.4, 2.8, 2.4),
			color = GOLD,
			ribbon = CANDY_RED,
		},
		{
			offset = Vector3.new(-6.5, 0, -1),
			size = Vector3.new(2, 1.6, 2),
			color = SNOW,
			ribbon = CANDY_RED,
		},
		{
			offset = Vector3.new(1, 0, 6.5),
			size = Vector3.new(2.6, 2.2, 2.6),
			color = CANDY_RED,
			ribbon = SNOW,
		},
	}
	for index, present in presents do
		buildPresent(
			treeSpot + present.offset,
			present.size,
			present.color,
			present.ribbon,
			index * 0.7,
			folder
		)
	end

	-- The spawn pad: solid, sitting on the tiles, with a gold frame.
	local spawnLocation = Instance.new("SpawnLocation")
	spawnLocation.Name = "ArenaSpawnLocation"
	spawnLocation.Size = Vector3.new(12, PAD_HEIGHT, 12)
	spawnLocation.CFrame = CFrame.new(CENTER.X, PLAZA_TOP + PAD_HEIGHT / 2, CENTER.Z)
	spawnLocation.Anchored = true
	spawnLocation.CanCollide = true
	spawnLocation.Color = CREAM
	spawnLocation.Material = Enum.Material.Marble
	spawnLocation.TopSurface = Enum.SurfaceType.Smooth
	spawnLocation.BottomSurface = Enum.SurfaceType.Smooth
	-- Duration 0 because spawn protection is handled by SwordService, which
	-- also drops it when you attack. Neutral so it is not tied to a team.
	spawnLocation.Duration = 0
	spawnLocation.Neutral = true
	spawnLocation.Parent = folder

	for _, edge in
		{
			{ Vector3.new(12.4, 0.3, 0.6), Vector3.new(0, 0, 5.9) },
			{ Vector3.new(12.4, 0.3, 0.6), Vector3.new(0, 0, -5.9) },
			{ Vector3.new(0.6, 0.3, 12.4), Vector3.new(5.9, 0, 0) },
			{ Vector3.new(0.6, 0.3, 12.4), Vector3.new(-5.9, 0, 0) },
		}
	do
		local frame = makePart(
			"SpawnFrame",
			edge[1],
			CFrame.new(Vector3.new(CENTER.X, PLAZA_TOP + PAD_HEIGHT + 0.15, CENTER.Z) + edge[2]),
			GOLD,
			Enum.Material.Neon,
			folder
		)
		frame.CanCollide = false
	end

	local glow = Instance.new("PointLight")
	glow.Color = Color3.fromRGB(255, 220, 160)
	glow.Brightness = 2
	glow.Range = 22
	glow.Parent = spawnLocation

	arenaSpawn = spawnLocation
end

--------------------------------------------------------------------------------
-- Wall and glass roof
--------------------------------------------------------------------------------

local function buildWall(folder: Folder)
	local segments = 40
	local height = ARENA.WALL_HEIGHT

	for index = 1, segments do
		local from = around(ARENA.RADIUS, index, segments)
		local to = around(ARENA.RADIUS, index + 1, segments)
		local span = (to - from).Magnitude
		local mid = (from + to) / 2
		local up = Vector3.new(0, height / 2, 0)

		makePart(
			`Wall{index}`,
			Vector3.new(2, height, span + 1),
			CFrame.lookAt(mid + up, to + up),
			Color3.fromRGB(198, 216, 238),
			Enum.Material.Ice,
			folder
		)

		local capHeight = Vector3.new(0, height + 0.5, 0)
		local cap = makePart(
			`WallSnow{index}`,
			Vector3.new(3, 1, span + 1),
			CFrame.lookAt(mid + capHeight, to + capHeight),
			SNOW,
			Enum.Material.Snow,
			folder
		)
		cap.CanCollide = false
	end

	-- String lights along the top of the wall.
	local bulbs = 48
	for index = 1, bulbs do
		local spot = around(ARENA.RADIUS - 0.6, index, bulbs) + Vector3.new(0, height + 1.3, 0)
		local color = BULBS[(index % #BULBS) + 1]
		local bulb = makeBall("WallBulb", 1, spot, color, Enum.Material.Neon, folder)
		bulb.CanCollide = false

		-- A light on every fourth bulb keeps the glow without the cost.
		if index % 4 == 0 then
			local light = Instance.new("PointLight")
			light.Color = color
			light.Brightness = 1.5
			light.Range = 14
			light.Parent = bulb
		end
	end
end

-- The roof: a lattice hemisphere springing from the top of the wall, clad in
-- glass. Roblox has no curved surface, so it is many flat faces -- dense enough
-- and the seams read as panelling.
local function buildRoof(folder: Folder)
	local radius = ARENA.RADIUS
	local base = Vector3.new(CENTER.X, FLOOR_TOP + ARENA.WALL_HEIGHT, CENTER.Z)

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

			local from = pointOn(a, low)
			local to = pointOn(a, high)
			local beam = makePart(
				`RoofRib{rib}_{segment}`,
				Vector3.new(1.1, 1.1, (to - from).Magnitude),
				CFrame.lookAt((from + to) / 2, to),
				Color3.fromRGB(64, 72, 92),
				Enum.Material.Metal,
				folder
			)
			beam.CanCollide = false

			local corners = { pointOn(a, low), pointOn(b, low), pointOn(a, high), pointOn(b, high) }
			local center = (corners[1] + corners[2] + corners[3] + corners[4]) / 4
			local width = (corners[2] - corners[1]).Magnitude
			local tall = (corners[3] - corners[1]).Magnitude
			local normal = (center - base).Unit

			local pane = makePart(
				`RoofPane{rib}_{segment}`,
				Vector3.new(width + 0.8, tall + 0.8, 0.3),
				CFrame.lookAt(center, center + normal),
				Color3.fromRGB(180, 214, 244),
				Enum.Material.Glass,
				folder
			)
			pane.Transparency = 0.82
			pane.Reflectance = 0.08
			-- Solid, so there is no way out over the top either.
			pane.CanCollide = true
			pane.CastShadow = false
		end
	end
end

local function buildSnowfall(folder: Folder)
	local sky = makePart(
		"Snowfall",
		Vector3.new(ARENA.RADIUS * 1.5, 1, ARENA.RADIUS * 1.5),
		-- Low enough that the emitter's footprint stays inside the roof.
		CFrame.new(CENTER.X, FLOOR_TOP + ARENA.WALL_HEIGHT + ARENA.RADIUS * 0.4, CENTER.Z),
		SNOW,
		Enum.Material.SmoothPlastic,
		folder
	)
	sky.Transparency = 1
	sky.CanCollide = false
	sky.CanQuery = false

	local snow = Instance.new("ParticleEmitter")
	snow.Name = "Snow"
	snow.Rate = 110
	snow.Lifetime = NumberRange.new(10, 15)
	snow.Speed = NumberRange.new(9, 15)
	snow.SpreadAngle = Vector2.new(12, 12)
	snow.Size = NumberSequence.new(0.6)
	snow.Transparency = NumberSequence.new(0.2)
	snow.Color = ColorSequence.new(Color3.new(1, 1, 1))
	snow.Rotation = NumberRange.new(0, 360)
	snow.RotSpeed = NumberRange.new(-40, 40)
	snow.EmissionDirection = Enum.NormalId.Bottom
	snow.Acceleration = Vector3.new(2, -5, 1)
	snow.Parent = sky
end

--------------------------------------------------------------------------------
-- Assembly
--------------------------------------------------------------------------------

local function buildArena(): Folder
	local folder = Instance.new("Folder")
	folder.Name = "Arena"

	-- Each stage on its own, so a fault in the decorations cannot cost you the
	-- floor or the spawn. The spawn stages go first for the same reason. Named
	-- fields, not { name, fn } pairs: Luau has no tuple types.
	local stages: { { name: string, build: (Folder) -> () } } = {
		{ name = "floor", build = buildFloor },
		{ name = "plaza", build = buildPlaza },
		{ name = "wall", build = buildWall },
		{ name = "roof", build = buildRoof },
		{ name = "decorations", build = buildDecorations },
		{ name = "snowfall", build = buildSnowfall },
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

function ArenaService.failures(): { string }
	return buildFailures
end

-- Horizontal distance from the arena centre.
function ArenaService.distanceFromCenter(position: Vector3): number
	return Vector3.new(position.X - CENTER.X, 0, position.Z - CENTER.Z).Magnitude
end

-- True on the plaza: no PvP, no time earned. The plaza is square, so this is a
-- box test, not a radius.
function ArenaService.isSafe(position: Vector3): boolean
	if math.abs(position.Y - CENTER.Y) > ARENA.RADIUS then
		return false
	end
	return math.abs(position.X - CENTER.X) <= PLAZA_HALF + 1.2
		and math.abs(position.Z - CENTER.Z) <= PLAZA_HALF + 1.2
end

-- True anywhere inside the dome.
function ArenaService.isInArena(position: Vector3): boolean
	if math.abs(position.Y - CENTER.Y) > ARENA.RADIUS then
		return false
	end
	return ArenaService.distanceFromCenter(position) <= ARENA.RADIUS
end

-- World Y of the walkable floor.
function ArenaService.floorTop(): number
	return FLOOR_TOP
end

-- A random point on the open snow, clear of the plaza by `margin` and of the
-- wall by the same. Uniform by area: picking the radius directly would bunch
-- points near the middle.
function ArenaService.randomOpenSpot(margin: number): Vector3
	local outer = ARENA.RADIUS - margin
	for _ = 1, 40 do
		local radius = math.sqrt(math.random()) * outer
		local angle = math.random() * math.pi * 2
		local x, z = math.cos(angle) * radius, math.sin(angle) * radius
		if math.abs(x) > PLAZA_HALF + margin or math.abs(z) > PLAZA_HALF + margin then
			return floorAt(x, z)
		end
	end
	-- Practically unreachable with a plaza this size relative to the floor.
	return floorAt(PLAZA_HALF + margin + 10, 0)
end

-- A random spot in a ring of the arena, `minFraction` to `maxFraction` of the
-- way from the centre to the wall, at least `clearance` from the plaza and
-- from any pine. `angle`, if given, says which way round the arena to aim,
-- within `spread` radians either side. Returns nil if nowhere fits.
function ArenaService.randomSpotInBand(
	minFraction: number,
	maxFraction: number,
	clearance: number,
	angle: number?,
	spread: number?
): Vector3?
	local inner = ARENA.RADIUS * minFraction
	local outer = math.min(ARENA.RADIUS * maxFraction, ARENA.RADIUS - clearance)

	for _ = 1, 60 do
		-- Uniform by area within the ring.
		local radius = math.sqrt(math.random() * (outer * outer - inner * inner) + inner * inner)
		local heading = if angle
			then angle + (math.random() * 2 - 1) * (spread or math.pi)
			else math.random() * math.pi * 2
		local x, z = math.cos(heading) * radius, math.sin(heading) * radius

		local clearOfPlaza = math.abs(x) > PLAZA_HALF + clearance
			or math.abs(z) > PLAZA_HALF + clearance
		local clearOfPines = true
		if clearOfPlaza then
			local spot = floorAt(x, z)
			for _, pine in pines do
				local flat = Vector3.new(spot.X - pine.position.X, 0, spot.Z - pine.position.Z)
				if flat.Magnitude < pine.radius + clearance then
					clearOfPines = false
					break
				end
			end
			if clearOfPines then
				return spot
			end
		end
	end

	return nil
end

-- Angle of a floor position around the arena centre, in radians.
function ArenaService.angleOf(position: Vector3): number
	return math.atan2(position.Z - CENTER.Z, position.X - CENTER.X)
end

-- Two boards on the west side of the plaza, facing the spawn, either side of
-- the gate.
function ArenaService.leaderboardCFrames(): { CFrame }
	local spots: { CFrame } = {}
	for _, z in { -16, 16 } do
		local position = Vector3.new(CENTER.X - PLAZA_HALF + 8, PLAZA_TOP, CENTER.Z + z)
		table.insert(spots, CFrame.lookAt(position, position + Vector3.new(1, 0, 0)))
	end
	return spots
end

-- Where a life should begin: on the pad, standing. The root part sits about 3
-- studs above the feet.
function ArenaService.spawnCFrame(): CFrame
	local scatter = Vector3.new(math.random(-3, 3), 0, math.random(-3, 3))
	return CFrame.new(Vector3.new(CENTER.X, PLAZA_TOP + PAD_HEIGHT + 3, CENTER.Z) + scatter)
end

-- The sword pads, in a row along the back of the plaza, facing the spawn.
-- SwordService fills them in because it is the system that knows what swords
-- exist.
function ArenaService.podiumCFrames(count: number): { CFrame }
	local spots: { CFrame } = {}
	local spacing = 18
	local z = -PLAZA_HALF + 9

	for index = 1, count do
		local x = (index - (count + 1) / 2) * spacing
		local position = Vector3.new(CENTER.X + x, PLAZA_TOP, CENTER.Z + z)
		table.insert(spots, CFrame.lookAt(position, position + Vector3.new(0, 0, 1)))
	end

	return spots
end

function ArenaService.arenaFolder(): Instance?
	return workspace:FindFirstChild("Arena")
end

--------------------------------------------------------------------------------
-- Lifecycle
--------------------------------------------------------------------------------

-- Pointing RespawnLocation at the pad means Roblox places the character there
-- to begin with. The position check is only a backstop for when the pad is
-- missing; normally it never fires -- being moved after spawning is what
-- looked like a fling.
local function placeInArena(character: Model)
	local rig = Character.rig(character)
	if not rig then
		return
	end

	if not ArenaService.isInArena(rig.root.Position) then
		character:PivotTo(ArenaService.spawnCFrame())
		rig.root.AssemblyLinearVelocity = Vector3.zero
	end
end

function ArenaService.start()
	local function track(player: Player)
		-- Guarded because the pad does not exist when a custom arena is in
		-- use; the position backstop covers that case.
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
