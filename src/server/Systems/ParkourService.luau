--!strict
-- The parkour course: straight past the sword stall, out through the north
-- gate. A short climb of floating presents and candy-cane beams to an ice
-- platform about thirty studs up, with a 20x time zone that never ends.
--
-- Small, and a little hard: the landing spots are small, two of the steps are
-- narrow beams, and the gaps are wide, but every jump is inside what a
-- default Roblox character can do (7.2 studs of jump at 16 studs a second).
-- The smoke test checks each one against that. Fall off and you land on the
-- snow and try again.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))

local ArenaService = require(script.Parent:WaitForChild("ArenaService"))
local ZoneService = require(script.Parent:WaitForChild("ZoneService"))

local PARKOUR = Config.PARKOUR

-- One step of the climb, relative to the middle of the arena: where its top
-- is (x, height above the snow, z) and how big it is across (x) and along
-- (z). North, out past the swords, is -z.
type Step = {
	x: number,
	height: number,
	z: number,
	width: number,
	depth: number,
	kind: "Present" | "Beam" | "Top",
}

local STEPS: { Step } = {
	{ x = 0, height = 1.4, z = -50, width = 6, depth = 4, kind = "Present" },
	{ x = 0, height = 3.8, z = -56, width = 4, depth = 4, kind = "Present" },
	{ x = 6, height = 6.6, z = -63, width = 3, depth = 3, kind = "Present" },
	{ x = 6, height = 7, z = -71, width = 1.4, depth = 8, kind = "Beam" },
	{ x = 0, height = 9.8, z = -78, width = 3, depth = 3, kind = "Present" },
	{ x = -6, height = 12.4, z = -82, width = 2.6, depth = 2.6, kind = "Present" },
	{ x = -6, height = 13, z = -89.5, width = 2.6, depth = 2.6, kind = "Present" },
	{ x = 0, height = 15.8, z = -94, width = 3, depth = 3, kind = "Present" },
	{ x = 6, height = 18.4, z = -90, width = 2.6, depth = 2.6, kind = "Present" },
	{ x = 11, height = 18.8, z = -82, width = 1.2, depth = 9, kind = "Beam" },
	{ x = 11, height = 21.4, z = -71.5, width = 2.6, depth = 2.6, kind = "Present" },
	{ x = 4, height = 24, z = -68, width = 2.6, depth = 2.6, kind = "Present" },
	{ x = -3, height = 26.6, z = -71, width = 2.6, depth = 2.6, kind = "Present" },
	{ x = -5, height = 29.2, z = -80, width = 9, depth = 9, kind = "Top" },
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
local SNOW = Color3.fromRGB(240, 244, 250)
local GOLD = Color3.fromRGB(255, 200, 70)

local ParkourService = {}

local top: Vector3? = nil

function ParkourService.steps(): { Step }
	return STEPS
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

-- Decoration lying on a surface: never in the way, never hit by a sword.
local function trim(p: Part): Part
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	return p
end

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
		local part = block(
			"ParkourStep",
			Vector3.new(step.width, 0.6, length),
			CFrame.new(at + Vector3.new(0, -0.3, z)),
			if piece % 2 == 0 then CANDY_RED else CANDY_WHITE,
			Enum.Material.SmoothPlastic,
			parent
		)
		part:SetAttribute("Step", index)
	end
end

local function buildTop(index: number, step: Step, at: Vector3, parent: Instance)
	local ice = block(
		"ParkourStep",
		Vector3.new(step.width, 1.6, step.depth),
		CFrame.new(at - Vector3.new(0, 0.8 + 0.2, 0)),
		ICE,
		Enum.Material.Ice,
		parent
	)
	ice:SetAttribute("Step", index)
	ice.Name = "ParkourTop"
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

-- A wooden signpost at the start, facing the plaza.
local function buildStartSign(at: Vector3, parent: Instance)
	local wood = Color3.fromRGB(92, 62, 40)
	block(
		"SignPost",
		Vector3.new(0.5, 6, 0.5),
		CFrame.new(at + Vector3.new(0, 3, 0)),
		wood,
		Enum.Material.Wood,
		parent
	)
	local boardAt = at + Vector3.new(0, 5.2, 0.3)
	local board = block(
		"SignBoard",
		Vector3.new(6, 2.2, 0.3),
		CFrame.lookAt(boardAt, boardAt + Vector3.new(0, 0, 1)),
		wood,
		Enum.Material.WoodPlanks,
		parent
	)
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
	text.Text = `PARKOUR\n{PARKOUR.MULTIPLIER}X TIME AT THE TOP`
	text.Parent = gui
end

local function build(folder: Instance)
	local model = Instance.new("Model")
	model.Name = "Parkour"

	local middle = Config.ARENA.CENTER
	local origin = Vector3.new(middle.X, ArenaService.floorTop(), middle.Z)

	local low = math.huge
	local high = -math.huge
	for index, step in STEPS do
		local at = origin + Vector3.new(step.x, step.height, step.z)
		if step.kind == "Beam" then
			buildBeam(index, step, at, model)
		elseif step.kind == "Top" then
			buildTop(index, step, at, model)
		else
			buildPresent(index, step, at, model)
		end
		low = math.min(low, step.z)
		high = math.max(high, step.z)
	end
	buildStartSign(origin + Vector3.new(8, 0, -47), model)
	model.Parent = folder

	-- Keep time zones and orbs from turning up underneath the course.
	local length = high - low
	ArenaService.reserve(origin + Vector3.new(2, 0, (low + high) / 2), length / 2 + 8)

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
