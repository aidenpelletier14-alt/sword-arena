--!strict
-- The parkour world: a doorway in the ice wall at the far end of the dome,
-- straight across from the sword stall, leads into a walled yard outside.
-- Inside, a climb of floating presents and narrow candy-cane beams rises to
-- an ice platform about forty studs up, with a 20x time zone that never ends.
--
-- Hard but fair: the landing spots are small, three of the steps are narrow
-- beams, and the gaps are wide, but every jump is inside what a default
-- Roblox character can do (7.2 studs of jump at 16 studs a second). The smoke
-- test checks each one against that. Fall off and you land on the yard's
-- snow and try again; walls with invisible barriers above them keep everyone
-- in.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))

local ArenaService = require(script.Parent:WaitForChild("ArenaService"))
local ZoneService = require(script.Parent:WaitForChild("ZoneService"))

local PARKOUR = Config.PARKOUR

-- One step of the climb, in the yard's own terms: across from the doorway's
-- middle (x), height above the snow, and how far in from the doorway (z);
-- then how big it is across (x) and along (z).
type Step = {
	x: number,
	height: number,
	z: number,
	width: number,
	depth: number,
	kind: "Present" | "Beam" | "Top",
}

local LAYOUT: { Step } = {
	{ x = 0, height = 1.6, z = 8, width = 5, depth = 4, kind = "Present" },
	{ x = 0, height = 4.4, z = 15, width = 3, depth = 3, kind = "Present" },
	{ x = -6, height = 7.2, z = 20, width = 2.6, depth = 2.6, kind = "Present" },
	{ x = -12, height = 7.6, z = 27, width = 1, depth = 8, kind = "Beam" },
	{ x = -12, height = 10.6, z = 37.5, width = 2.4, depth = 2.4, kind = "Present" },
	{ x = -6, height = 13.4, z = 43, width = 2.4, depth = 2.4, kind = "Present" },
	{ x = 2, height = 16.2, z = 41, width = 2.2, depth = 2.2, kind = "Present" },
	{ x = 9, height = 16.6, z = 47, width = 1, depth = 8, kind = "Beam" },
	{ x = 9, height = 19.4, z = 57, width = 2.2, depth = 2.2, kind = "Present" },
	{ x = 3, height = 22.2, z = 62, width = 2.2, depth = 2.2, kind = "Present" },
	{ x = -4, height = 25, z = 60, width = 2.2, depth = 2.2, kind = "Present" },
	{ x = -11, height = 25.4, z = 54, width = 1, depth = 8, kind = "Beam" },
	{ x = -17, height = 28.2, z = 46, width = 2.2, depth = 2.2, kind = "Present" },
	{ x = -22, height = 31, z = 53, width = 2.2, depth = 2.2, kind = "Present" },
	{ x = -16, height = 33.8, z = 59, width = 2.2, depth = 2.2, kind = "Present" },
	{ x = -9, height = 36.6, z = 64, width = 2.2, depth = 2.2, kind = "Present" },
	{ x = -2, height = 39.4, z = 69, width = 2.6, depth = 2.6, kind = "Present" },
	{ x = 8, height = 42.2, z = 74, width = 9, depth = 9, kind = "Top" },
}

local WRAPPING = {
	Color3.fromRGB(186, 36, 44),
	Color3.fromRGB(46, 132, 76),
	Color3.fromRGB(60, 100, 190),
	Color3.fromRGB(226, 180, 70),
	Color3.fromRGB(236, 238, 244),
}
local RIBBON = {
	Color3.fromRGB(236, 238, 244),
	Color3.fromRGB(226, 180, 70),
	Color3.fromRGB(236, 238, 244),
	Color3.fromRGB(186, 36, 44),
	Color3.fromRGB(186, 36, 44),
}
local CANDY_RED = Color3.fromRGB(196, 36, 44)
local CANDY_WHITE = Color3.fromRGB(242, 242, 246)
local ICE = Color3.fromRGB(176, 214, 240)
local WALL_ICE = Color3.fromRGB(198, 216, 238)
local SNOW = Color3.fromRGB(240, 244, 250)
local GOLD = Color3.fromRGB(255, 200, 70)
local WOOD = Color3.fromRGB(92, 62, 40)

local ParkourService = {}

local top: Vector3? = nil

-- The steps, placed in the world: x and z here are world positions.
function ParkourService.steps(): { Step }
	local door = ArenaService.doorway()
	local placed: { Step } = {}
	for _, step in LAYOUT do
		table.insert(placed, {
			x = door.X + step.x,
			height = step.height,
			z = door.Z + step.z,
			width = step.width,
			depth = step.depth,
			kind = step.kind,
		})
	end
	return placed
end

-- Where the zone on the top platform sits.
function ParkourService.zoneCenter(): Vector3?
	return top
end

local function block(
	name: string,
	size: Vector3,
	cframe: CFrame,
	color: Color3,
	material: Enum.Material,
	parent: Instance
): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.CFrame = cframe
	p.Color = color
	p.Material = material
	p.Anchored = true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

-- Decoration: never in the way, never hit by a sword.
local function trim(p: Part): Part
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	return p
end

-- A wall nobody can see, to keep everyone in the yard.
local function barrier(size: Vector3, cframe: CFrame, parent: Instance)
	local p = block("Barrier", size, cframe, WALL_ICE, Enum.Material.SmoothPlastic, parent)
	p.Transparency = 1
	p.CanQuery = false
	p.CastShadow = false
end

--------------------------------------------------------------------------------
-- The yard
--------------------------------------------------------------------------------

local function buildYard(door: Vector3, parent: Instance)
	local width, length = PARKOUR.YARD_WIDTH, PARKOUR.YARD_LENGTH
	local wallHeight = Config.ARENA.WALL_HEIGHT
	-- A hair under the dome's floor, where the two overlap under the doorway.
	local floorTop = door.Y - 0.1
	local back = door.Z + length

	-- The floor starts a little inside the wall, under the dome's own floor,
	-- so there is no gap at the doorway or where the yard meets the curve of
	-- the wall.
	local start = door.Z - 6
	block(
		"YardFloor",
		Vector3.new(width + 4, 4, back - start),
		CFrame.new(door.X, floorTop - 2, (start + back) / 2),
		SNOW,
		Enum.Material.Snow,
		parent
	)

	-- Ice walls on three sides with snow along the top, and invisible ones
	-- above them.
	local sideStart = door.Z - 3.5
	local sideLength = back - sideStart + 2
	local barrierHeight = PARKOUR.BARRIER_HEIGHT - wallHeight
	local barrierMid = floorTop + (wallHeight + PARKOUR.BARRIER_HEIGHT) / 2
	for _, side in { -1, 1 } do
		local x = door.X + side * (width / 2 + 1)
		local z = sideStart + sideLength / 2
		block(
			"YardWall",
			Vector3.new(2, wallHeight, sideLength),
			CFrame.new(x, floorTop + wallHeight / 2, z),
			WALL_ICE,
			Enum.Material.Ice,
			parent
		)
		trim(
			block(
				"YardWallSnow",
				Vector3.new(3, 1, sideLength),
				CFrame.new(x, floorTop + wallHeight + 0.5, z),
				SNOW,
				Enum.Material.Snow,
				parent
			)
		)
		barrier(Vector3.new(2, barrierHeight, sideLength), CFrame.new(x, barrierMid, z), parent)
	end
	block(
		"YardWall",
		Vector3.new(width + 4, wallHeight, 2),
		CFrame.new(door.X, floorTop + wallHeight / 2, back + 1),
		WALL_ICE,
		Enum.Material.Ice,
		parent
	)
	trim(
		block(
			"YardWallSnow",
			Vector3.new(width + 4, 1, 3),
			CFrame.new(door.X, floorTop + wallHeight + 0.5, back + 1),
			SNOW,
			Enum.Material.Snow,
			parent
		)
	)
	barrier(
		Vector3.new(width + 4, barrierHeight, 2),
		CFrame.new(door.X, barrierMid, back + 1),
		parent
	)
	-- And one just outside the dome wall, so nobody climbs from the yard onto
	-- the top of the dome wall and walks off the edge of the world.
	barrier(
		Vector3.new(width + 4, barrierHeight, 1),
		CFrame.new(door.X, barrierMid, door.Z + 1.5),
		parent
	)

	-- Candy-cane posts either side of the doorway, inside the dome, and a sign
	-- over it facing into the dome.
	local inside = door.Z - 2.2
	local postHeight = PARKOUR.DOOR_HEIGHT + 0.8
	for _, side in { -1, 1 } do
		local x = door.X + side * (PARKOUR.DOOR_WIDTH / 2 + 0.9)
		local post = block(
			"DoorPost",
			Vector3.new(postHeight, 1.2, 1.2),
			CFrame.new(x, floorTop + postHeight / 2, inside) * CFrame.Angles(0, 0, math.rad(90)),
			CANDY_WHITE,
			Enum.Material.SmoothPlastic,
			parent
		)
		post.Shape = Enum.PartType.Cylinder
		for band = 1, 5 do
			local stripe = trim(
				block(
					"DoorStripe",
					Vector3.new(0.5, 1.26, 1.26),
					CFrame.new(x, floorTop + band * 2.1, inside) * CFrame.Angles(0, 0, math.rad(90)),
					CANDY_RED,
					Enum.Material.SmoothPlastic,
					parent
				)
			)
			stripe.Shape = Enum.PartType.Cylinder
		end
	end
	local signAt = Vector3.new(door.X, floorTop + PARKOUR.DOOR_HEIGHT + 2, door.Z - 1.3)
	local board = block(
		"DoorSign",
		Vector3.new(PARKOUR.DOOR_WIDTH + 2, 3, 0.3),
		CFrame.lookAt(signAt, signAt - Vector3.new(0, 0, 1)),
		WOOD,
		Enum.Material.WoodPlanks,
		parent
	)
	board.CanCollide = false
	local gui = Instance.new("SurfaceGui")
	gui.Name = "Sign"
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 40
	gui.LightInfluence = 1
	gui.Parent = board
	local text = Instance.new("TextLabel")
	text.Name = "Text"
	text.BackgroundTransparency = 1
	text.Size = UDim2.fromScale(1, 1)
	text.Font = Enum.Font.FredokaOne
	text.TextScaled = true
	text.TextColor3 = Color3.fromRGB(255, 220, 120)
	text.Text = `PARKOUR · {PARKOUR.MULTIPLIER}X TIME AT THE TOP`
	text.Parent = gui
end

--------------------------------------------------------------------------------
-- The steps
--------------------------------------------------------------------------------

local function buildPresent(index: number, step: Step, at: Vector3, parent: Instance)
	local colour = ((index - 1) % #WRAPPING) + 1
	local height = 1.2
	block(
		"ParkourStep",
		Vector3.new(step.width, height, step.depth),
		CFrame.new(at - Vector3.new(0, height / 2, 0)),
		WRAPPING[colour],
		Enum.Material.SmoothPlastic,
		parent
	):SetAttribute("Step", index)
	-- A ribbon both ways across the top, just proud of it.
	for _, size in
		{ Vector3.new(step.width + 0.04, 0.08, 0.32), Vector3.new(0.32, 0.09, step.depth + 0.04) }
	do
		trim(
			block(
				"Ribbon",
				size,
				CFrame.new(at + Vector3.new(0, size.Y / 2 + 0.01, 0)),
				RIBBON[colour],
				Enum.Material.SmoothPlastic,
				parent
			)
		)
	end
end

-- A narrow plank of red and white, like a candy cane laid flat.
local function buildBeam(index: number, step: Step, at: Vector3, parent: Instance)
	local pieces = math.max(2, math.floor(step.depth + 0.5))
	local length = step.depth / pieces
	for piece = 0, pieces - 1 do
		local z = -step.depth / 2 + (piece + 0.5) * length
		block(
			"ParkourStep",
			Vector3.new(step.width, 0.6, length),
			CFrame.new(at + Vector3.new(0, -0.3, z)),
			if piece % 2 == 0 then CANDY_RED else CANDY_WHITE,
			Enum.Material.SmoothPlastic,
			parent
		):SetAttribute("Step", index)
	end
end

local function buildTop(index: number, step: Step, at: Vector3, parent: Instance)
	local ice = block(
		"ParkourTop",
		Vector3.new(step.width, 1.6, step.depth),
		CFrame.new(at - Vector3.new(0, 0.8 + 0.2, 0)),
		ICE,
		Enum.Material.Ice,
		parent
	)
	ice:SetAttribute("Step", index)
	-- Snow on top, a little in from the edge.
	block(
		"ParkourSnow",
		Vector3.new(step.width - 0.4, 0.2, step.depth - 0.4),
		CFrame.new(at - Vector3.new(0, 0.1, 0)),
		SNOW,
		Enum.Material.Snow,
		parent
	)

	-- The zone: a gold ring with cyan dashes circling inside it.
	local floor = at + Vector3.new(0, 0.06, 0)
	local radius = PARKOUR.ZONE_RADIUS
	local segments = 28
	for segmentIndex = 0, segments - 1 do
		local a0 = segmentIndex / segments * math.pi * 2
		local a1 = (segmentIndex + 1) / segments * math.pi * 2
		local p0 = floor + Vector3.new(math.cos(a0) * radius, 0, math.sin(a0) * radius)
		local p1 = floor + Vector3.new(math.cos(a1) * radius, 0, math.sin(a1) * radius)
		local ring = trim(
			block(
				"ZoneRing",
				Vector3.new(0.4, 0.1, (p1 - p0).Magnitude + 0.04),
				CFrame.lookAt((p0 + p1) / 2, p1),
				GOLD,
				Enum.Material.Neon,
				parent
			)
		)
		ring.CastShadow = false
	end

	local spinner = Instance.new("Model")
	spinner.Name = "Spinner"
	spinner:SetAttribute("SpinCenter", floor)
	spinner:SetAttribute("SpinSpeed", 1.2)
	spinner.Parent = parent
	local dashes = 10
	for dash = 0, dashes - 1 do
		local a = dash / dashes * math.pi * 2
		local half = (math.pi / dashes) * 0.5
		local inner = radius - 1
		local p0 = floor + Vector3.new(math.cos(a - half) * inner, 0, math.sin(a - half) * inner)
		local p1 = floor + Vector3.new(math.cos(a + half) * inner, 0, math.sin(a + half) * inner)
		local piece = trim(
			block(
				"Dash",
				Vector3.new(0.32, 0.1, (p1 - p0).Magnitude),
				CFrame.lookAt((p0 + p1) / 2, p1),
				Color3.fromRGB(110, 230, 255),
				Enum.Material.Neon,
				spinner
			)
		)
		piece.CastShadow = false
	end

	-- The sign over it.
	local anchor = trim(
		block(
			"ZoneSign",
			Vector3.new(0.2, 0.2, 0.2),
			CFrame.new(at + Vector3.new(0, 7, 0)),
			GOLD,
			Enum.Material.SmoothPlastic,
			parent
		)
	)
	anchor.Transparency = 1

	local sign = Instance.new("BillboardGui")
	sign.Name = "Sign"
	sign.Size = UDim2.fromScale(14, 4)
	sign.MaxDistance = 300
	sign.LightInfluence = 0
	sign.Adornee = anchor
	sign.Parent = anchor

	local title = Instance.new("TextLabel")
	title.Name = "Title"
	title.BackgroundTransparency = 1
	title.Size = UDim2.fromScale(1, 0.62)
	title.Font = Enum.Font.FredokaOne
	title.TextScaled = true
	title.TextColor3 = Color3.new(1, 1, 1)
	title.Text = `{PARKOUR.MULTIPLIER}X PARKOUR ZONE`
	title.Parent = sign
	local gradient = Instance.new("UIGradient")
	gradient.Color = ColorSequence.new(Color3.fromRGB(255, 236, 140), Color3.fromRGB(255, 150, 40))
	gradient.Rotation = 90
	gradient.Parent = title
	local outline = Instance.new("UIStroke")
	outline.Color = Color3.fromRGB(40, 24, 10)
	outline.Thickness = 3
	outline.Parent = title

	local line = Instance.new("TextLabel")
	line.Name = "Rate"
	line.BackgroundTransparency = 1
	line.Position = UDim2.fromScale(0, 0.64)
	line.Size = UDim2.fromScale(1, 0.34)
	line.Font = Enum.Font.GothamBold
	line.TextScaled = true
	line.TextColor3 = Color3.fromRGB(245, 245, 250)
	line.Text = `+{PARKOUR.MULTIPLIER} TIME/s · always on`
	line.Parent = sign
	local lineOutline = Instance.new("UIStroke")
	lineOutline.Color = Color3.fromRGB(30, 20, 10)
	lineOutline.Thickness = 2
	lineOutline.Parent = line

	top = floor
end

local function build(folder: Instance)
	local model = Instance.new("Model")
	model.Name = "Parkour"

	local door = ArenaService.doorway()
	buildYard(door, model)
	for index, step in ParkourService.steps() do
		local at = Vector3.new(step.x, door.Y + step.height, step.z)
		if step.kind == "Beam" then
			buildBeam(index, step, at, model)
		elseif step.kind == "Top" then
			buildTop(index, step, at, model)
		else
			buildPresent(index, step, at, model)
		end
	end
	model.Parent = folder

	local zoneAt = top
	if zoneAt then
		-- Only while standing on the platform: a few studs either way of it.
		ZoneService.addFixedZone(zoneAt, PARKOUR.ZONE_RADIUS, 6, PARKOUR.MULTIPLIER)
	end
end

function ParkourService.start()
	local folder = ArenaService.arenaFolder()
	if folder then
		build(folder)
	else
		warn("[SwordArena] no Arena folder; skipping the parkour")
	end
end

return ParkourService
