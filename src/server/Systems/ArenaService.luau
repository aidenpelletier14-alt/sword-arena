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
local Area = require(Shared:WaitForChild("Util"):WaitForChild("Area"))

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
-- How far out from the middle the carpet runners start: just past the dais.
local DAIS_RUNNER_START = 11.2
local PARKOUR = Config.PARKOUR
-- The plaza is raised a little off the snow.
local PLAZA_BASE_TOP = FLOOR_TOP + 0.8
local TILE_THICKNESS = 0.4
local PLAZA_TOP = PLAZA_BASE_TOP + TILE_THICKNESS
-- The spawn is a three-step marble dais in the middle of the plaza.
local DAIS_STEP = 0.5
local DAIS_TOP = PLAZA_TOP + DAIS_STEP * 3
-- Roblox stands a new character on a SpawnLocation's top face. The pad is a
-- thin invisible sheet lying on the dais, so you appear on your feet on the
-- marble -- no drop.
local PAD_HEIGHT = 0.2

-- The palette. Everything below draws from these.
local SNOW = Color3.fromRGB(244, 247, 252)
local CREAM = Color3.fromRGB(240, 232, 220)
local CANDY_RED = Color3.fromRGB(196, 30, 42)
local DEEP_RED = Color3.fromRGB(150, 24, 34)
local PINE = Color3.fromRGB(38, 98, 60)
local PINE_LIGHT = Color3.fromRGB(52, 120, 74)
local BARK = Color3.fromRGB(88, 58, 38)
local GOLD = Color3.fromRGB(255, 200, 70)
local IRON = Color3.fromRGB(34, 34, 40)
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

-- A frame whose X axis runs from `from` to `to`, centred between them.
--
-- Built from axes directly rather than with CFrame.lookAt: for an upright
-- line -- every post, trunk and pole -- the look direction is parallel to
-- lookAt's default up vector, which is a degenerate case.
local function alongLine(from: Vector3, to: Vector3): CFrame
	local direction = (to - from).Unit
	local helper = if math.abs(direction.Y) > 0.99
		then Vector3.new(1, 0, 0)
		else Vector3.new(0, 1, 0)
	return CFrame.fromMatrix((from + to) / 2, direction, direction:Cross(helper).Unit)
end

-- A round bar from `from` to `to`. A cylinder's axis is its local X.
local function rod(
	name: string,
	from: Vector3,
	to: Vector3,
	diameter: number,
	color: Color3,
	material: Enum.Material,
	parent: Instance
): Part
	local part = makePart(
		name,
		Vector3.new((to - from).Magnitude, diameter, diameter),
		alongLine(from, to),
		color,
		material,
		parent
	)
	part.Shape = Enum.PartType.Cylinder
	return part
end

-- An upright round post standing on `base`.
local function post(
	name: string,
	base: Vector3,
	height: number,
	diameter: number,
	color: Color3,
	material: Enum.Material,
	parent: Instance
): Part
	return rod(name, base, base + Vector3.new(0, height, 0), diameter, color, material, parent)
end

-- A flat triangle a, b, c, `thickness` thick, made of two WedgeParts. A wedge
-- has a right-angled triangle for each side face, so any triangle is two of
-- them back to back, split along its height. This is the usual way to draw an
-- arbitrary triangle in Roblox.
local function triangle(
	name: string,
	a: Vector3,
	b: Vector3,
	c: Vector3,
	thickness: number,
	color: Color3,
	material: Enum.Material,
	parent: Instance
)
	-- Make bc the longest edge, so the split falls inside the triangle.
	local ab, ac, bc = b - a, c - a, c - b
	local abd, acd, bcd = ab:Dot(ab), ac:Dot(ac), bc:Dot(bc)
	if abd > acd and abd > bcd then
		c, a = a, c
	elseif acd > bcd and acd > abd then
		a, b = b, a
	end
	ab, ac, bc = b - a, c - a, c - b

	local right = ac:Cross(ab).Unit
	local up = bc:Cross(right).Unit
	local back = bc.Unit
	local height = math.abs(ab:Dot(up))

	for _, half in
		{
			{ length = math.abs(ab:Dot(back)), at = (a + b) / 2, right = right, back = back },
			{ length = math.abs(ac:Dot(back)), at = (a + c) / 2, right = -right, back = -back },
		}
	do
		local wedge = Instance.new("WedgePart")
		wedge.Name = name
		wedge.Size = Vector3.new(thickness, height, half.length)
		wedge.CFrame = CFrame.fromMatrix(half.at, half.right, up, half.back)
		wedge.Color = color
		wedge.Material = material
		wedge.Anchored = true
		wedge.CanCollide = false
		wedge.CastShadow = true
		wedge.TopSurface = Enum.SurfaceType.Smooth
		wedge.BottomSurface = Enum.SurfaceType.Smooth
		wedge.Parent = parent
	end
end

-- A faceted cone: `sides` flat triangles from the rim up to the peak, each a
-- thin panel. The panels only meet along their edges -- nothing overlaps --
-- so no two faces share a plane and flicker as the camera moves. (Cones used
-- to be overlapping solid wedges, whose faces lay on top of one another.)
-- `lift` raises the whole cone, `cover` keeps only the top part of it: snow
-- on a tier is the tier's own cone, lifted a little and cut short, so it
-- matches the branches exactly and leaves their tips showing.
local function cone(
	name: string,
	base: Vector3,
	radius: number,
	height: number,
	sides: number,
	turn: number,
	color: Color3,
	material: Enum.Material,
	parent: Instance,
	cover: number?,
	lift: number?
)
	local keep = cover or 1
	local apex = base + Vector3.new(0, height + (lift or 0), 0)
	-- `radius` reaches the middle of each flat side; the corners are further.
	local corner = radius / math.cos(math.pi / sides)
	local function rim(index: number): Vector3
		local angle = turn + index / sides * math.pi * 2
		local point = base
			+ Vector3.new(math.cos(angle) * corner, lift or 0, math.sin(angle) * corner)
		return apex + (point - apex) * keep
	end
	for side = 0, sides - 1 do
		triangle(name, apex, rim(side), rim(side + 1), 0.08, color, material, parent)
	end
end

-- The parkour's giant tree is built from the same flicker-free cones.
ArenaService.cone = cone

-- A mound of real terrain snow: a ball of Snow sunk into the floor so only a
-- smooth, low cap shows. Terrain blends into itself, so overlapping mounds
-- run together like drifted snow, which parts never do.
local function snowMound(at: Vector3, radius: number, rise: number)
	local terrain = workspace:FindFirstChildOfClass("Terrain")
	if not terrain then
		return
	end
	terrain:FillBall(at - Vector3.new(0, radius - rise, 0), radius, Enum.Material.Snow)
end

-- A round post in red and white. The stripes are short wider rings, each
-- tilted and turned a little further round than the last, so they read as a
-- spiral running up the pole.
local function candyPole(
	name: string,
	base: Vector3,
	height: number,
	width: number,
	parent: Instance
)
	local pole = post(name, base, height, width, SNOW, Enum.Material.SmoothPlastic, parent)
	pole.Reflectance = 0.06

	local pitch = width * 1.7
	local stripes = math.floor(height / pitch)
	for index = 0, stripes - 1 do
		local y = (index + 0.55) * pitch
		local stripe = makePart(
			`{name}Stripe{index}`,
			Vector3.new(width * 0.46, width * 1.07, width * 1.07),
			CFrame.new(base + Vector3.new(0, y, 0))
				* CFrame.Angles(0, index * 0.95, 0)
				* CFrame.Angles(0, 0, math.rad(62)),
			CANDY_RED,
			Enum.Material.SmoothPlastic,
			parent
		)
		stripe.Shape = Enum.PartType.Cylinder
		stripe.Reflectance = 0.06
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

	-- Drifts: low banks of terrain snow, each a few mounds running together,
	-- so the snowfield is not a flat plate.
	local terrain = workspace:FindFirstChildOfClass("Terrain")
	if terrain then
		terrain:SetMaterialColor(Enum.Material.Snow, SNOW)
	end
	for index = 1, 10 do
		local spot = around(ARENA.RADIUS * (0.45 + (index % 3) * 0.13), index + 0.3, 10)
		local along = Vector3.new(math.cos(index * 0.9), 0, math.sin(index * 0.9))
		local top = Vector3.new(spot.X, FLOOR_TOP, spot.Z)
		snowMound(top, 7, 1.6)
		snowMound(top + along * 6, 5.5, 1.1)
		snowMound(top - along * 5, 5, 0.9)
	end
end

--------------------------------------------------------------------------------
-- Trees, presents, candy canes
--------------------------------------------------------------------------------

-- Where each pine stands and how wide it is, so zones can keep clear of them.
local pines: { { position: Vector3, radius: number } } = {}

-- A pine: a round trunk and four faceted cones, each tier overlapping the one
-- below so no trunk shows between them, with lumps of snow on the branch
-- tips. `decorated` adds baubles and fairy lights, for the plaza tree. Only the
-- trunk is solid, so nobody snags on the branches.
local function buildPine(base: Vector3, scale: number, decorated: boolean, folder: Instance)
	local trunkHeight = 3.2 * scale
	post("PineTrunk", base, trunkHeight + 1, 1.3 * scale, BARK, Enum.Material.Wood, folder)

	-- Radius and height of each tier.
	local tiers = { { 5.4, 4.4 }, { 4.3, 4 }, { 3.2, 3.6 }, { 2.1, 3.2 } }
	local y = trunkHeight * 0.7
	local sides = 8

	for index, tier in tiers do
		local radius, height = tier[1] * scale, tier[2] * scale
		local tierBase = base + Vector3.new(0, y, 0)
		-- Alternate tiers turned half a facet, so the edges do not line up
		-- into one long ridge down the tree.
		local turn = if index % 2 == 0 then math.pi / sides else 0
		cone(
			`PineWedge{index}`,
			tierBase,
			radius,
			height,
			sides,
			turn,
			if index % 2 == 0 then PINE_LIGHT else PINE,
			Enum.Material.SmoothPlastic,
			folder
		)

		-- Snow lying on the branches: the tier's own cone, lifted a little and
		-- stopping short of the edge, so a fringe of green branch tips shows
		-- beneath it.
		cone(
			`PineSnow{index}`,
			tierBase,
			radius,
			height,
			sides,
			turn,
			SNOW,
			Enum.Material.Snow,
			folder,
			0.8,
			0.22 * scale
		)

		if decorated then
			-- Baubles sit just proud of the cone's surface, partway up.
			for bauble = 1, 4 do
				local angle = turn + (bauble * 2 - 1 + index) / sides * math.pi * 2
				local up = 0.3 + (bauble % 2) * 0.15
				local reach = radius * (1 - up) + 0.35 * scale
				local spot = tierBase
					+ Vector3.new(math.cos(angle) * reach, height * up, math.sin(angle) * reach)
				local ball = makeBall(
					"Bauble",
					0.8 * scale,
					spot,
					BULBS[((bauble + index) % #BULBS) + 1],
					Enum.Material.Neon,
					folder
				)
				ball.CanCollide = false
			end
		end

		y += height * 0.58
	end

	-- Star: four crossed rays in two planes round a ball, so it reads from
	-- every side.
	local top = base + Vector3.new(0, y + tiers[#tiers][2] * scale * 0.42 + 0.9 * scale, 0)
	for _, plane in { 0, math.rad(90) } do
		for _, tilt in { 45, -45 } do
			local ray = makePart(
				"StarRay",
				Vector3.new(0.3 * scale, 2 * scale, 0.3 * scale),
				CFrame.new(top) * CFrame.Angles(0, plane, 0) * CFrame.Angles(0, 0, math.rad(tilt)),
				GOLD,
				Enum.Material.Neon,
				folder
			)
			ray.CanCollide = false
		end
	end
	local heart = makeBall("Star", 0.9 * scale, top, GOLD, Enum.Material.Neon, folder)
	heart.CanCollide = false

	if decorated then
		local shine = Instance.new("PointLight")
		shine.Color = GOLD
		shine.Brightness = 0.8
		shine.Range = 12 * scale
		shine.Parent = heart
	end

	-- Snow banked round the foot of the trunk.
	snowMound(base, 4.5 * scale, 0.9 * scale)

	table.insert(pines, { position = base, radius = 5.4 * scale })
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
	local box = makePart("Present", size, frame, color, Enum.Material.SmoothPlastic, folder)

	-- A soft glow in the present's own colour, breathing slowly on each
	-- screen (WorldController), and the odd twinkle. Gentle on purpose.
	local glow = Instance.new("PointLight")
	glow.Name = "Glow"
	glow.Color = color:Lerp(Color3.fromRGB(255, 236, 200), 0.45)
	glow.Brightness = 0.55
	glow.Range = 7
	glow.Shadows = false
	glow:SetAttribute("GlowPulse", 0.55)
	glow.Parent = box
	local twinkle = Instance.new("ParticleEmitter")
	twinkle.Name = "Twinkle"
	twinkle.Rate = 1.2
	twinkle.Lifetime = NumberRange.new(1.2, 2)
	twinkle.Speed = NumberRange.new(0.3, 0.8)
	twinkle.SpreadAngle = Vector2.new(30, 30)
	twinkle.EmissionDirection = Enum.NormalId.Top
	twinkle.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(0.3, 0.14),
		NumberSequenceKeypoint.new(1, 0),
	})
	twinkle.Color = ColorSequence.new(Color3.fromRGB(255, 240, 200), ribbon)
	twinkle.LightEmission = 1
	twinkle:SetAttribute("VisualEffect", true)
	twinkle.Parent = box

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

-- A candy cane: a round striped pole with a smooth hook. The hook is a chain
-- of short round segments with a ball at every joint, which hides the seams
-- where the segments turn. A green bow sits where the hook begins.
local function buildCandyCane(base: Vector3, facing: number, folder: Instance)
	local height = 11
	local width = 1.15
	candyPole("CandyCane", base, height, width, folder)

	local top = base + Vector3.new(0, height, 0)
	local frame = CFrame.new(top) * CFrame.Angles(0, facing, 0)
	local bend = 1.5
	local steps = 7

	local points: { Vector3 } = {}
	for step = 0, steps do
		local angle = step / steps * math.pi
		table.insert(
			points,
			(frame * CFrame.new(bend - math.cos(angle) * bend, math.sin(angle) * bend, 0)).Position
		)
	end
	-- A short tail hanging down from the end of the curl.
	table.insert(points, (frame * CFrame.new(bend * 2, -bend * 0.5, 0)).Position)

	for index = 1, #points - 1 do
		local color = if index % 2 == 0 then CANDY_RED else SNOW
		local segment = rod(
			"CandyHook",
			points[index],
			points[index + 1],
			width,
			color,
			Enum.Material.SmoothPlastic,
			folder
		)
		segment.Reflectance = 0.06
		segment.CanCollide = false
		local joint = makeBall(
			"CandyJoint",
			width,
			points[index + 1],
			color,
			Enum.Material.SmoothPlastic,
			folder
		)
		joint.Reflectance = 0.06
		joint.CanCollide = false
	end

	-- The bow.
	local knot = (frame * CFrame.new(0, -0.5, 0)).Position
	local green = Color3.fromRGB(40, 132, 70)
	makeBall(
		"CaneKnot",
		0.6,
		knot + (frame.LookVector * -0.55),
		green,
		Enum.Material.SmoothPlastic,
		folder
	).CanCollide =
		false
	for _, side in { -1, 1 } do
		local loop = makePart(
			"CaneBow",
			Vector3.new(0.9, 0.55, 0.3),
			frame * CFrame.new(side * 0.55, -0.45, 0.6) * CFrame.Angles(0, 0, math.rad(side * 28)),
			green,
			Enum.Material.SmoothPlastic,
			folder
		)
		loop.CanCollide = false
	end
end

local function buildDecorations(folder: Folder)
	-- A ring of pines just inside the wall, out of the fighting lanes -- but
	-- none in front of the parkour's doorway.
	local count = 12
	local door = ArenaService.doorway()
	for index = 1, count do
		local spot = around(ARENA.RADIUS * 0.86, index, count)
		local flat = Vector3.new(spot.X - door.X, 0, spot.Z - door.Z)
		if flat.Magnitude >= PARKOUR.TREE_CLEARANCE then
			buildPine(spot, 1.15 + (index % 3) * 0.2, false, folder)
		end
	end

	-- Candy canes in a looser ring, between the pines and the plaza, each with
	-- its hook turned to face the middle.
	local canes = 8
	for index = 1, canes do
		local spot = around(ARENA.RADIUS * 0.6, index + 0.5, canes)
		local facing = math.atan2(spot.X - CENTER.X, spot.Z - CENTER.Z) + math.pi / 2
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

-- A string of fairy lights on a green rope, sagging between two points.
local function buildGarland(from: Vector3, to: Vector3, sag: number, folder: Instance)
	local bulbs = 8
	local points: { Vector3 } = {}
	for step = 0, bulbs + 1 do
		local t = step / (bulbs + 1)
		table.insert(points, from:Lerp(to, t) - Vector3.new(0, sag * 4 * t * (1 - t), 0))
	end
	for index = 1, #points - 1 do
		local rope = rod(
			"GarlandRope",
			points[index],
			points[index + 1],
			0.2,
			PINE,
			Enum.Material.SmoothPlastic,
			folder
		)
		rope.CanCollide = false
	end
	for index = 2, #points - 1 do
		local bulb = makeBall(
			"GarlandBulb",
			0.45,
			points[index] - Vector3.new(0, 0.25, 0),
			BULBS[(index % #BULBS) + 1],
			Enum.Material.Neon,
			folder
		)
		bulb.CanCollide = false
	end
end

-- A wooden market stall over the sword pads: posts, an A-frame roof with snow
-- on it, a sign, and lights along the front.
local function buildStall(folder: Instance)
	local back, front = CENTER.Z - PLAZA_HALF + 2.5, CENTER.Z - PLAZA_HALF + 15.5
	local halfWidth = 28
	local eave, ridge = 13, 15.6

	for _, x in { -halfWidth, halfWidth } do
		for _, z in { back, front } do
			post(
				"StallPost",
				Vector3.new(CENTER.X + x, PLAZA_TOP, z),
				eave,
				0.8,
				BARK,
				Enum.Material.Wood,
				folder
			)
		end
	end

	local middle = (back + front) / 2
	local ridgeLine = Vector3.new(CENTER.X, PLAZA_TOP + ridge, middle)
	for _, edgeZ in { back - 1.2, front + 1.2 } do
		local edge = Vector3.new(CENTER.X, PLAZA_TOP + eave - 0.4, edgeZ)
		local slope = edge - ridgeLine
		local mid = (edge + ridgeLine) / 2
		local plank = makePart(
			"StallRoof",
			Vector3.new(halfWidth * 2 + 3, 0.5, slope.Magnitude),
			CFrame.lookAt(mid, edge),
			Color3.fromRGB(122, 44, 38),
			Enum.Material.WoodPlanks,
			folder
		)
		plank.CanCollide = false
		local snow = makePart(
			"StallSnow",
			Vector3.new(halfWidth * 2 + 2.4, 0.45, slope.Magnitude - 0.5),
			CFrame.lookAt(mid, edge) * CFrame.new(0, 0.45, 0),
			SNOW,
			Enum.Material.Snow,
			folder
		)
		snow.CanCollide = false
	end
	-- The ridge beam along the top of the roof.
	local beam = rod(
		"StallRidge",
		Vector3.new(CENTER.X - halfWidth - 1.5, PLAZA_TOP + ridge + 0.1, middle),
		Vector3.new(CENTER.X + halfWidth + 1.5, PLAZA_TOP + ridge + 0.1, middle),
		0.7,
		BARK,
		Enum.Material.Wood,
		folder
	)
	beam.CanCollide = false

	-- The sign along the front.
	local board = makePart(
		"StallSign",
		Vector3.new(16, 2.6, 0.4),
		CFrame.new(CENTER.X, PLAZA_TOP + eave + 0.4, front + 1.3),
		CREAM,
		Enum.Material.WoodPlanks,
		folder
	)
	board.CanCollide = false
	local surface = Instance.new("SurfaceGui")
	surface.Face = Enum.NormalId.Back
	surface.CanvasSize = Vector2.new(560, 92)
	surface.LightInfluence = 0
	surface.Parent = board
	local title = Instance.new("TextLabel")
	title.BackgroundTransparency = 1
	title.Size = UDim2.fromScale(1, 1)
	title.Font = Enum.Font.FredokaOne
	title.TextScaled = true
	title.TextColor3 = DEEP_RED
	title.Text = "⚔ SWORDS ⚔"
	title.Parent = surface

	-- Lights strung along the front eave.
	buildGarland(
		Vector3.new(CENTER.X - halfWidth, PLAZA_TOP + eave - 0.3, front + 0.5),
		Vector3.new(CENTER.X + halfWidth, PLAZA_TOP + eave - 0.3, front + 0.5),
		1.2,
		folder
	)
end

-- A park bench: wooden slats on iron legs.
local function buildBench(base: Vector3, facing: number, folder: Instance)
	local frame = CFrame.new(base) * CFrame.Angles(0, facing, 0)
	for _, side in { -2.1, 2.1 } do
		makePart(
			"BenchLeg",
			Vector3.new(0.3, 1.6, 1.4),
			frame * CFrame.new(side, 0.8, 0),
			IRON,
			Enum.Material.Metal,
			folder
		)
	end
	makePart(
		"BenchSeat",
		Vector3.new(5, 0.3, 1.5),
		frame * CFrame.new(0, 1.65, 0),
		BARK,
		Enum.Material.WoodPlanks,
		folder
	)
	local back = makePart(
		"BenchBack",
		Vector3.new(5, 1.1, 0.25),
		frame * CFrame.new(0, 2.5, 0.65) * CFrame.Angles(math.rad(-12), 0, 0),
		BARK,
		Enum.Material.WoodPlanks,
		folder
	)
	back.CanCollide = false
	local seatSnow = makePart(
		"BenchSnow",
		Vector3.new(1.8, 0.14, 0.9),
		frame * CFrame.new(1.2, 1.78, 0),
		SNOW,
		Enum.Material.Snow,
		folder
	)
	seatSnow.CanCollide = false
end

-- A snowman: three balls of snow, coal eyes and buttons, a carrot nose, a top
-- hat, a scarf, and stick arms.
local function buildSnowman(base: Vector3, facing: number, folder: Instance)
	local frame = CFrame.new(base) * CFrame.Angles(0, facing, 0)
	local coal = Color3.fromRGB(28, 28, 32)
	local sizes = { 4.4, 3.3, 2.4 }
	local y = 0
	local centers: { number } = {}
	for index, size in sizes do
		y += size * (if index == 1 then 0.5 else 0.42)
		table.insert(centers, y)
		makeBall(
			"SnowmanBall",
			size,
			(frame * CFrame.new(0, y, 0)).Position,
			SNOW,
			Enum.Material.Snow,
			folder
		)
		y += size * 0.42
	end

	local headY = centers[3]
	for _, side in { -0.42, 0.42 } do
		makeBall(
			"SnowmanEye",
			0.32,
			(frame * CFrame.new(side, headY + 0.3, -1.08)).Position,
			coal,
			Enum.Material.SmoothPlastic,
			folder
		).CanCollide =
			false
	end
	local noseFrom = (frame * CFrame.new(0, headY, -1.1)).Position
	local noseTo = (frame * CFrame.new(0, headY - 0.1, -2.1)).Position
	rod(
		"SnowmanNose",
		noseFrom,
		noseTo,
		0.32,
		Color3.fromRGB(240, 120, 30),
		Enum.Material.SmoothPlastic,
		folder
	).CanCollide =
		false

	for button = 1, 3 do
		local by = centers[2] + 0.7 - button * 0.55
		makeBall(
			"SnowmanButton",
			0.3,
			(frame * CFrame.new(0, by, -1.6 + math.abs(button - 2) * 0.08)).Position,
			coal,
			Enum.Material.SmoothPlastic,
			folder
		).CanCollide =
			false
	end

	local hatBase = (frame * CFrame.new(0, headY + 1.05, 0)).Position
	post("SnowmanBrim", hatBase, 0.18, 2.4, coal, Enum.Material.SmoothPlastic, folder).CanCollide =
		false
	post("SnowmanHat", hatBase, 1.5, 1.6, coal, Enum.Material.SmoothPlastic, folder).CanCollide =
		false
	post(
		"SnowmanHatBand",
		hatBase + Vector3.new(0, 0.2, 0),
		0.3,
		1.66,
		CANDY_RED,
		Enum.Material.SmoothPlastic,
		folder
	).CanCollide =
		false

	local neck = (frame * CFrame.new(0, centers[3] - 1, 0)).Position
	post(
		"SnowmanScarf",
		neck - Vector3.new(0, 0.25, 0),
		0.5,
		2.5,
		CANDY_RED,
		Enum.Material.Fabric,
		folder
	).CanCollide =
		false
	local tail = makePart(
		"SnowmanScarfTail",
		Vector3.new(0.5, 1.4, 0.2),
		frame * CFrame.new(0.6, centers[3] - 1.7, -1.15) * CFrame.Angles(0, 0, math.rad(12)),
		CANDY_RED,
		Enum.Material.Fabric,
		folder
	)
	tail.CanCollide = false

	for _, side in { -1, 1 } do
		local shoulder = (frame * CFrame.new(side * 1.4, centers[2] + 0.3, 0)).Position
		local hand = (frame * CFrame.new(side * 3, centers[2] + 1.3, 0)).Position
		rod("SnowmanArm", shoulder, hand, 0.18, BARK, Enum.Material.Wood, folder).CanCollide = false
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
		Color3.fromRGB(150, 140, 128),
		Enum.Material.Slate,
		folder
	)

	-- The floor: soft two-tone stone, ringed by a band of red brick.
	for row = 0, count - 1 do
		for column = 0, count - 1 do
			local x = -PLAZA_HALF + (column + 0.5) * tile
			local z = -PLAZA_HALF + (row + 0.5) * tile
			local border = row == 0 or column == 0 or row == count - 1 or column == count - 1
			makePart(
				"PlazaTile",
				Vector3.new(tile, TILE_THICKNESS, tile),
				CFrame.new(CENTER.X + x, PLAZA_BASE_TOP + TILE_THICKNESS / 2, CENTER.Z + z),
				if border
					then Color3.fromRGB(128, 48, 42)
					elseif (row + column) % 2 == 0 then Color3.fromRGB(176, 168, 158)
					else Color3.fromRGB(156, 148, 138),
				if border then Enum.Material.Brick else Enum.Material.SmoothPlastic,
				folder
			)
		end
	end

	-- A gold line where the brick meets the stone.
	local inner = PLAZA_HALF - tile
	for side = 0, 3 do
		local turn = side * math.pi / 2
		local offset = CFrame.Angles(0, turn, 0) * Vector3.new(0, 0, inner)
		local line = makePart(
			"PlazaInlay",
			Vector3.new(inner * 2 + 0.4, 0.04, 0.4),
			CFrame.new(Vector3.new(CENTER.X, PLAZA_TOP + 0.02, CENTER.Z) + offset)
				* CFrame.Angles(0, turn, 0),
			GOLD,
			Enum.Material.SmoothPlastic,
			folder
		)
		line.Color = Color3.fromRGB(184, 146, 62)
		line.Reflectance = 0.1
		line.CanCollide = false
	end

	-- A stone kerb round the outside, low enough to step over, with snow along
	-- the top and drifts banked in the corners.
	for side = 0, 3 do
		local turn = side * math.pi / 2
		local offset = CFrame.Angles(0, turn, 0) * Vector3.new(0, 0, PLAZA_HALF + 0.6)
		local frame = CFrame.new(Vector3.new(CENTER.X, PLAZA_TOP + 0.05, CENTER.Z) + offset)
			* CFrame.Angles(0, turn, 0)
		makePart(
			"Kerb",
			Vector3.new(size + 2.4, 0.9, 1.2),
			frame,
			Color3.fromRGB(116, 120, 130),
			Enum.Material.Slate,
			folder
		)
		local snow = makePart(
			"KerbSnow",
			Vector3.new(size + 1.6, 0.3, 0.9),
			frame * CFrame.new(0, 0.55, 0),
			SNOW,
			Enum.Material.Snow,
			folder
		)
		snow.CanCollide = false
	end
	-- Snow drifted up against the kerb at each corner: a bank round the
	-- corner and a tail along each side, all terrain, so they run together.
	for _, corner in
		{ Vector2.new(1, 1), Vector2.new(1, -1), Vector2.new(-1, 1), Vector2.new(-1, -1) }
	do
		local out = PLAZA_HALF + 3.4
		local function at(x: number, z: number): Vector3
			return Vector3.new(CENTER.X + corner.X * x, FLOOR_TOP, CENTER.Z + corner.Y * z)
		end
		snowMound(at(out, out), 4.6, 1.5)
		snowMound(at(out - 0.4, PLAZA_HALF - 4), 4, 1.1)
		snowMound(at(PLAZA_HALF - 4, out - 0.4), 4, 1.1)
		snowMound(at(out - 0.8, PLAZA_HALF - 10), 3.4, 0.7)
		snowMound(at(PLAZA_HALF - 10, out - 0.8), 3.4, 0.7)
	end

	-- A gate in the middle of each side.
	for side = 0, 3 do
		local turn = side * math.pi / 2
		local spot = Vector3.new(CENTER.X, PLAZA_TOP, CENTER.Z)
			+ CFrame.Angles(0, turn, 0) * Vector3.new(0, 0, PLAZA_HALF + 0.6)
		buildGate(spot, turn, folder)
	end

	-- The dais: three marble steps, a gold compass star on top.
	local marble = Color3.fromRGB(198, 192, 184)
	for step, radius in { 11, 9, 7 } do
		local disc = makeDisc(
			if step == 3 then "SpawnDaisTop" else `SpawnDais{step}`,
			radius,
			PLAZA_TOP + DAIS_STEP * (step - 0.5),
			DAIS_STEP,
			folder
		)
		disc.Color = if step == 2 then Color3.fromRGB(172, 166, 158) else marble
		disc.Material = Enum.Material.Marble
	end
	for index, turn in { 0, math.rad(45) } do
		local point = makePart(
			"CompassStar",
			Vector3.new(5.6, 0.06, 5.6),
			CFrame.new(CENTER.X, DAIS_TOP + 0.03 + index * 0.01, CENTER.Z)
				* CFrame.Angles(0, turn, 0),
			Color3.fromRGB(184, 146, 62),
			Enum.Material.SmoothPlastic,
			folder
		)
		point.Reflectance = 0.15
		point.CanCollide = false
	end

	-- A ring of red and gold laid into the floor round the dais.
	local mosaic = 13.2
	local pieces = 48
	for index = 0, pieces - 1 do
		local a0 = index / pieces * math.pi * 2
		local a1 = (index + 1) / pieces * math.pi * 2
		local p0 = Vector3.new(
			CENTER.X + math.cos(a0) * mosaic,
			PLAZA_TOP + 0.02,
			CENTER.Z + math.sin(a0) * mosaic
		)
		local p1 = Vector3.new(
			CENTER.X + math.cos(a1) * mosaic,
			PLAZA_TOP + 0.02,
			CENTER.Z + math.sin(a1) * mosaic
		)
		local band = makePart(
			"Mosaic",
			Vector3.new(1.3, 0.04, (p1 - p0).Magnitude + 0.04),
			CFrame.lookAt((p0 + p1) / 2, p1),
			if index % 2 == 0 then Color3.fromRGB(150, 40, 40) else Color3.fromRGB(122, 30, 32),
			Enum.Material.SmoothPlastic,
			folder
		)
		band.CanCollide = false
		if index % 4 == 0 then
			local a = (a0 + a1) / 2
			local stud = makePart(
				"MosaicStar",
				Vector3.new(0.7, 0.05, 0.7),
				CFrame.new(
					CENTER.X + math.cos(a) * mosaic,
					PLAZA_TOP + 0.03,
					CENTER.Z + math.sin(a) * mosaic
				) * CFrame.Angles(0, a + math.rad(45), 0),
				Color3.fromRGB(196, 156, 70),
				Enum.Material.SmoothPlastic,
				folder
			)
			stud.Reflectance = 0.12
			stud.CanCollide = false
		end
	end

	-- Red runners from the dais: one to the sword stall, one to the gate on
	-- the parkour's side.
	for _, run in
		{
			{ from = -DAIS_RUNNER_START, to = -PLAZA_HALF + 16 },
			{ from = DAIS_RUNNER_START, to = PLAZA_HALF - 1.5 },
		}
	do
		local length = math.abs(run.to - run.from)
		local mid = CENTER.Z + (run.from + run.to) / 2
		local carpet = makePart(
			"Runner",
			Vector3.new(4.2, 0.05, length),
			CFrame.new(CENTER.X, PLAZA_TOP + 0.03, mid),
			Color3.fromRGB(150, 28, 34),
			Enum.Material.Fabric,
			folder
		)
		carpet.CanCollide = false
		for _, side in { -1, 1 } do
			local trim = makePart(
				"RunnerTrim",
				Vector3.new(0.3, 0.06, length),
				CFrame.new(CENTER.X + side * 2.25, PLAZA_TOP + 0.035, mid),
				Color3.fromRGB(196, 156, 70),
				Enum.Material.SmoothPlastic,
				folder
			)
			trim.CanCollide = false
		end
	end

	-- Two wooden planters with small snowy pines, in the corners either side
	-- of the stall.
	for _, side in { -1, 1 } do
		local spot =
			Vector3.new(CENTER.X + side * (PLAZA_HALF - 6), PLAZA_TOP, CENTER.Z - PLAZA_HALF + 6)
		makePart(
			"Planter",
			Vector3.new(4.4, 1.6, 4.4),
			CFrame.new(spot + Vector3.new(0, 0.8, 0)),
			Color3.fromRGB(104, 66, 42),
			Enum.Material.WoodPlanks,
			folder
		)
		local soil = makePart(
			"PlanterSnow",
			Vector3.new(4, 0.2, 4),
			CFrame.new(spot + Vector3.new(0, 1.62, 0)),
			SNOW,
			Enum.Material.Snow,
			folder
		)
		soil.CanCollide = false
		buildPine(spot + Vector3.new(0, 1.6, 0), 0.6, false, folder)
	end

	-- The spawn itself: a thin invisible sheet lying on the dais.
	local spawnLocation = Instance.new("SpawnLocation")
	spawnLocation.Name = "ArenaSpawnLocation"
	spawnLocation.Size = Vector3.new(8, PAD_HEIGHT, 8)
	spawnLocation.CFrame = CFrame.new(CENTER.X, DAIS_TOP + PAD_HEIGHT / 2, CENTER.Z)
	spawnLocation.Anchored = true
	spawnLocation.CanCollide = true
	spawnLocation.Transparency = 1
	-- Duration 0 because spawn protection is handled by SwordService, which
	-- also drops it when you attack. Neutral so it is not tied to a team.
	spawnLocation.Duration = 0
	spawnLocation.Neutral = true
	spawnLocation.Parent = folder
	arenaSpawn = spawnLocation

	buildStall(folder)

	-- The tree, tucked into the far corner, with the presents under it on the
	-- side facing the dais.
	local treeSpot = Vector3.new(CENTER.X + PLAZA_HALF - 9, PLAZA_TOP, CENTER.Z + PLAZA_HALF - 9)
	buildPine(treeSpot, 1.3, true, folder)

	local presents = {
		{
			offset = Vector3.new(-8.5, 0, -1.5),
			size = Vector3.new(2.6, 2.2, 2.6),
			color = CANDY_RED,
			ribbon = GOLD,
		},
		{
			offset = Vector3.new(-7.2, 0, -5),
			size = Vector3.new(2, 1.6, 2.2),
			color = Color3.fromRGB(46, 132, 76),
			ribbon = SNOW,
		},
		{
			offset = Vector3.new(-3.5, 0, -7.8),
			size = Vector3.new(2.8, 1.9, 2.2),
			color = Color3.fromRGB(60, 100, 190),
			ribbon = GOLD,
		},
		{
			offset = Vector3.new(-1, 0, -8.8),
			size = Vector3.new(2, 2.4, 2),
			color = GOLD,
			ribbon = CANDY_RED,
		},
		{
			offset = Vector3.new(-9.2, 0, 2.5),
			size = Vector3.new(1.8, 1.4, 1.8),
			color = SNOW,
			ribbon = CANDY_RED,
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

	buildSnowman(
		Vector3.new(CENTER.X - PLAZA_HALF + 10, PLAZA_TOP, CENTER.Z + PLAZA_HALF - 10),
		math.rad(-135),
		folder
	)

	-- Two benches on the east side, facing the dais.
	for _, z in { -15, 15 } do
		buildBench(
			Vector3.new(CENTER.X + PLAZA_HALF - 7, PLAZA_TOP, CENTER.Z + z),
			math.rad(-90),
			folder
		)
	end
end

--------------------------------------------------------------------------------
-- Wall and glass roof
--------------------------------------------------------------------------------

local function buildWall(folder: Folder)
	local segments = 40
	local height = ARENA.WALL_HEIGHT

	local ice = Color3.fromRGB(198, 216, 238)
	-- A piece of wall from `a` to `b` along the floor, between two heights.
	local function wallPiece(
		name: string,
		a: Vector3,
		b: Vector3,
		bottom: number,
		top: number,
		extra: number
	)
		local length = (b - a).Magnitude + extra
		local mid = (a + b) / 2 + Vector3.new(0, (bottom + top) / 2, 0)
		makePart(
			name,
			Vector3.new(2, top - bottom, length),
			CFrame.lookAt(mid, mid + (b - a)),
			ice,
			Enum.Material.Ice,
			folder
		)
	end

	-- The doorway into the parkour sits where pieces 10 and 11 meet: the
	-- point of the wall straight across the dome from the sword stall.
	local door = around(ARENA.RADIUS, 11, segments)
	local halfDoor = PARKOUR.DOOR_WIDTH / 2

	for index = 1, segments do
		local from = around(ARENA.RADIUS, index, segments)
		local to = around(ARENA.RADIUS, index + 1, segments)
		local span = (to - from).Magnitude
		local mid = (from + to) / 2
		local up = Vector3.new(0, height / 2, 0)

		if index == 10 or index == 11 then
			-- Full height up to the doorway's edge, then a lintel over the gap.
			local far = if index == 10 then from else to
			local edge = door + (far - door).Unit * halfDoor
			wallPiece(`Wall{index}`, far, edge, 0, height, 0.5)
			wallPiece(`DoorLintel{index}`, edge, door, PARKOUR.DOOR_HEIGHT, height, 0.2)
		else
			makePart(
				`Wall{index}`,
				Vector3.new(2, height, span + 1),
				CFrame.lookAt(mid + up, to + up),
				ice,
				Enum.Material.Ice,
				folder
			)
		end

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
	-- A visual effect: Settings can turn the snowfall off.
	snow:SetAttribute("VisualEffect", true)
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
-- The same test the client uses to show SAFE ZONE the moment you step in.
function ArenaService.isSafe(position: Vector3): boolean
	return Area.isSafe(position)
end

-- True anywhere inside the dome.
-- The open air the parkour sits in, past the doorway at the far end. It counts
-- as part of the arena, so time keeps ticking out there.
local function inParkour(position: Vector3): boolean
	local x = position.X - CENTER.X
	local z = position.Z - CENTER.Z
	return math.abs(x) <= PARKOUR.AREA_HALF_WIDTH
		and z >= ARENA.RADIUS - 3
		and z <= ARENA.RADIUS + PARKOUR.AREA_LENGTH
		and position.Y >= FLOOR_TOP - PARKOUR.FALL_DEPTH
		and position.Y <= FLOOR_TOP + PARKOUR.AREA_HEIGHT
end

function ArenaService.isInArena(position: Vector3): boolean
	if inParkour(position) then
		return true
	end
	if math.abs(position.Y - CENTER.Y) > ARENA.RADIUS then
		return false
	end
	return ArenaService.distanceFromCenter(position) <= ARENA.RADIUS
end

-- The middle of the doorway through the far wall, at floor level. The yard
-- runs away from the dome in +Z from here.
function ArenaService.doorway(): Vector3
	return Vector3.new(CENTER.X, FLOOR_TOP, CENTER.Z + ARENA.RADIUS)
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
	return CFrame.new(Vector3.new(CENTER.X, DAIS_TOP + PAD_HEIGHT + 3, CENTER.Z) + scatter)
end

-- The sword pads, in a row along the back of the plaza, facing the spawn.
-- SwordService fills them in because it is the system that knows what swords
-- exist.
function ArenaService.podiumCFrames(count: number): { CFrame }
	local spots: { CFrame } = {}
	local spacing = 11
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

-- Anyone who falls off the world -- off the parkour, say, with nothing
-- underneath -- dies once they are well below the dome's floor, rather than
-- falling for ages first.
function ArenaService.checkFalls()
	local lowest = FLOOR_TOP - PARKOUR.FALL_DEPTH
	for _, player in Players:GetPlayers() do
		local rig = Character.rig(player.Character)
		if rig and rig.humanoid.Health > 0 and rig.root.Position.Y < lowest then
			rig.humanoid.Health = 0
		end
	end
end

function ArenaService.start()
	task.spawn(function()
		while true do
			task.wait(0.25)
			local ok, err = pcall(function(): string?
				ArenaService.checkFalls()
				return nil
			end)
			if not ok then
				warn(`[SwordArena] fall check failed: {err}`)
			end
		end
	end)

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
