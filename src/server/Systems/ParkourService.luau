--!strict
-- The parkour world: a doorway in the ice wall at the far end of the dome,
-- straight across from the sword stall, opens onto a course floating in the
-- open sky. Fall and you die -- there is nothing underneath -- so carried
-- time is lost, as with any death.
--
-- Not all the same blocks: wrapped presents, narrow candy-cane beams, round
-- peppermint discs, clear ice, and dark stone slabs with strips of
-- glowing lava across them that kill on touch, so you have to jump them. It
-- climbs to a medium platform about forty-eight studs up, with a 20x time
-- zone that never ends.
--
-- Every jump is inside what a default Roblox character can do (7.2 studs of
-- jump at 16 studs a second); the smoke test checks each one, and that no
-- lava sits on a landing spot.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Character = require(Shared:WaitForChild("Util"):WaitForChild("Character"))

local ArenaService = require(script.Parent:WaitForChild("ArenaService"))
local ZoneService = require(script.Parent:WaitForChild("ZoneService"))

local PARKOUR = Config.PARKOUR

export type StepKind = "Landing" | "Present" | "Beam" | "Disc" | "Ice" | "Slab" | "Top"

-- One step of the climb, relative to the doorway: across from its middle (x),
-- height of the top above the floor, and how far out from the wall (z); then
-- how big it is across (x) and along (z). A disc's width is its diameter.
export type Step = {
	x: number,
	height: number,
	z: number,
	width: number,
	depth: number,
	kind: StepKind,
}

-- A strip of lava, the same way round. Its top sits a little above the slab
-- around it, so walking onto it is touching it.
export type Lava = { x: number, height: number, z: number, width: number, depth: number }

local LAYOUT: { Step } = {
	{ x = 0, height = 0, z = 2.5, width = 10, depth = 5, kind = "Landing" },
	{ x = 0, height = 1.6, z = 9.5, width = 4, depth = 4, kind = "Present" },
	{ x = 6, height = 4.4, z = 15, width = 3, depth = 3, kind = "Disc" },
	-- Stone with lava across it: jump the lava.
	{ x = 6, height = 7.2, z = 22.25, width = 4, depth = 3.5, kind = "Slab" },
	{ x = 6, height = 7.2, z = 28.75, width = 4, depth = 3.5, kind = "Slab" },
	{ x = 0, height = 10, z = 34, width = 2.6, depth = 2.6, kind = "Ice" },
	{ x = -10.3, height = 10.4, z = 34, width = 8, depth = 1, kind = "Beam" },
	{ x = -16, height = 13.2, z = 39.5, width = 2.4, depth = 2.4, kind = "Present" },
	{ x = -11, height = 16, z = 45, width = 2.4, depth = 2.4, kind = "Disc" },
	{ x = -4, height = 18.8, z = 48, width = 2.4, depth = 2.4, kind = "Ice" },
	{ x = 3, height = 21.6, z = 46, width = 2.2, depth = 2.2, kind = "Present" },
	-- More stone and lava, running sideways.
	{ x = 8.75, height = 24.4, z = 50, width = 3.5, depth = 4, kind = "Slab" },
	{ x = 15.75, height = 24.4, z = 50, width = 3.5, depth = 4, kind = "Slab" },
	{ x = 16, height = 24.8, z = 59, width = 1, depth = 8, kind = "Beam" },
	{ x = 11, height = 27.6, z = 66, width = 2.2, depth = 2.2, kind = "Disc" },
	{ x = 4, height = 30.4, z = 63, width = 2.2, depth = 2.2, kind = "Present" },
	{ x = -3, height = 33.2, z = 60, width = 2.2, depth = 2.2, kind = "Ice" },
	{ x = -12.1, height = 33.6, z = 60, width = 8, depth = 1, kind = "Beam" },
	{ x = -19, height = 36.4, z = 65, width = 2.2, depth = 2.2, kind = "Disc" },
	{ x = -14, height = 39.2, z = 71, width = 2.2, depth = 2.2, kind = "Present" },
	-- The long one: three stretches of stone with lava between each.
	{ x = -8.5, height = 42, z = 76, width = 3, depth = 4, kind = "Slab" },
	{ x = -2.5, height = 42, z = 76, width = 3, depth = 4, kind = "Slab" },
	{ x = 3.5, height = 42, z = 76, width = 3, depth = 4, kind = "Slab" },
	{ x = 10, height = 44.8, z = 80.2, width = 2.4, depth = 2.4, kind = "Ice" },
	-- The top: a medium platform, with nothing underneath it.
	{ x = 2, height = 47.6, z = 94, width = 16, depth = 16, kind = "Top" },
}

local LAVA: { Lava } = {
	{ x = 6, height = 7.2, z = 25.5, width = 4, depth = 3 },
	{ x = 12.25, height = 24.4, z = 50, width = 3.5, depth = 4 },
	{ x = -5.5, height = 42, z = 76, width = 3, depth = 4 },
	{ x = 0.5, height = 42, z = 76, width = 3, depth = 4 },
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
local CLEAR_ICE = Color3.fromRGB(160, 214, 248)
local STONE = Color3.fromRGB(58, 60, 70)
local LAVA_ORANGE = Color3.fromRGB(255, 96, 36)
local SNOW = Color3.fromRGB(240, 244, 250)
local GOLD = Color3.fromRGB(255, 200, 70)
local WOOD = Color3.fromRGB(92, 62, 40)

local ParkourService = {}

local top: Vector3? = nil
local lavaParts: { BasePart } = {}

local function place(entry: { x: number, height: number, z: number }): Vector3
	local door = ArenaService.doorway()
	return Vector3.new(door.X + entry.x, door.Y + entry.height, door.Z + entry.z)
end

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

-- The lava strips, placed in the world the same way.
function ParkourService.lava(): { Lava }
	local door = ArenaService.doorway()
	local placed: { Lava } = {}
	for _, strip in LAVA do
		table.insert(placed, {
			x = door.X + strip.x,
			height = strip.height,
			z = door.Z + strip.z,
			width = strip.width,
			depth = strip.depth,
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

-- Lying flat: a cylinder's round faces turned up and down.
local FLAT = CFrame.Angles(0, 0, math.rad(90))

--------------------------------------------------------------------------------
-- The doorway
--------------------------------------------------------------------------------

-- Candy-cane posts either side of the doorway, inside the dome, and a sign
-- over it facing into the dome.
local function buildDoorway(door: Vector3, parent: Instance)
	local inside = door.Z - 2.2
	local postHeight = PARKOUR.DOOR_HEIGHT + 0.8
	for _, side in { -1, 1 } do
		local x = door.X + side * (PARKOUR.DOOR_WIDTH / 2 + 0.9)
		local post = block(
			"DoorPost",
			Vector3.new(postHeight, 1.2, 1.2),
			CFrame.new(x, door.Y + postHeight / 2, inside) * FLAT,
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
					CFrame.new(x, door.Y + band * 2.1, inside) * FLAT,
					CANDY_RED,
					Enum.Material.SmoothPlastic,
					parent
				)
			)
			stripe.Shape = Enum.PartType.Cylinder
		end
	end

	local signAt = Vector3.new(door.X, door.Y + PARKOUR.DOOR_HEIGHT + 2, door.Z - 1.3)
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

local function mark(p: Part, index: number): Part
	p:SetAttribute("Step", index)
	return p
end

local function buildPresent(index: number, step: Step, at: Vector3, parent: Instance)
	local colour = ((index - 1) % #WRAPPING) + 1
	mark(
		block(
			"ParkourStep",
			Vector3.new(step.width, 1.2, step.depth),
			CFrame.new(at - Vector3.new(0, 0.6, 0)),
			WRAPPING[colour],
			Enum.Material.SmoothPlastic,
			parent
		),
		index
	)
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
	local alongX = step.width > step.depth
	local long = if alongX then step.width else step.depth
	local thin = if alongX then step.depth else step.width
	local pieces = math.max(2, math.floor(long + 0.5))
	local length = long / pieces
	for piece = 0, pieces - 1 do
		local offset = -long / 2 + (piece + 0.5) * length
		mark(
			block(
				"ParkourStep",
				if alongX then Vector3.new(length, 0.6, thin) else Vector3.new(thin, 0.6, length),
				CFrame.new(
					at
						+ (
							if alongX
								then Vector3.new(offset, -0.3, 0)
								else Vector3.new(0, -0.3, offset)
						)
				),
				if piece % 2 == 0 then CANDY_RED else CANDY_WHITE,
				Enum.Material.SmoothPlastic,
				parent
			),
			index
		)
	end
end

-- A round peppermint: red, with a white middle.
local function buildDisc(index: number, step: Step, at: Vector3, parent: Instance)
	local disc = mark(
		block(
			"ParkourStep",
			Vector3.new(1, step.width, step.width),
			CFrame.new(at - Vector3.new(0, 0.5, 0)) * FLAT,
			CANDY_RED,
			Enum.Material.SmoothPlastic,
			parent
		),
		index
	)
	disc.Shape = Enum.PartType.Cylinder
	local middle = trim(
		block(
			"Peppermint",
			Vector3.new(0.06, step.width * 0.55, step.width * 0.55),
			CFrame.new(at + Vector3.new(0, 0.04, 0)) * FLAT,
			CANDY_WHITE,
			Enum.Material.SmoothPlastic,
			parent
		)
	)
	middle.Shape = Enum.PartType.Cylinder
end

-- A block of clear blue ice.
local function buildIce(index: number, step: Step, at: Vector3, parent: Instance)
	local ice = mark(
		block(
			"ParkourStep",
			Vector3.new(step.width, 1.4, step.depth),
			CFrame.new(at - Vector3.new(0, 0.7, 0)),
			CLEAR_ICE,
			Enum.Material.Ice,
			parent
		),
		index
	)
	ice.Transparency = 0.15
end

-- Dark stone, where the lava runs.
local function buildSlab(index: number, step: Step, at: Vector3, parent: Instance)
	mark(
		block(
			"ParkourStep",
			Vector3.new(step.width, 1.4, step.depth),
			CFrame.new(at - Vector3.new(0, 0.7, 0)),
			STONE,
			Enum.Material.Basalt,
			parent
		),
		index
	)
end

-- A wooden landing just outside the doorway, level with the floor, so the
-- first step out is not a fall.
local function buildLanding(index: number, step: Step, at: Vector3, parent: Instance)
	mark(
		block(
			"ParkourStep",
			Vector3.new(step.width, 1, step.depth),
			CFrame.new(at - Vector3.new(0, 0.5, 0)),
			WOOD,
			Enum.Material.WoodPlanks,
			parent
		),
		index
	)
end

local function buildTop(index: number, step: Step, at: Vector3, parent: Instance)
	mark(
		block(
			"ParkourTop",
			Vector3.new(step.width, 1.6, step.depth),
			CFrame.new(at - Vector3.new(0, 1, 0)),
			ICE,
			Enum.Material.Ice,
			parent
		),
		index
	)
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
	local segments = 32
	for segmentIndex = 0, segments - 1 do
		local a0 = segmentIndex / segments * math.pi * 2
		local a1 = (segmentIndex + 1) / segments * math.pi * 2
		local p0 = floor + Vector3.new(math.cos(a0) * radius, 0, math.sin(a0) * radius)
		local p1 = floor + Vector3.new(math.cos(a1) * radius, 0, math.sin(a1) * radius)
		local ring = trim(
			block(
				"ZoneRing",
				Vector3.new(0.45, 0.1, (p1 - p0).Magnitude + 0.04),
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
	local dashes = 12
	for dash = 0, dashes - 1 do
		local a = dash / dashes * math.pi * 2
		local half = (math.pi / dashes) * 0.5
		local inner = radius - 1.1
		local p0 = floor + Vector3.new(math.cos(a - half) * inner, 0, math.sin(a - half) * inner)
		local p1 = floor + Vector3.new(math.cos(a + half) * inner, 0, math.sin(a + half) * inner)
		local piece = trim(
			block(
				"Dash",
				Vector3.new(0.34, 0.1, (p1 - p0).Magnitude),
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
			CFrame.new(at + Vector3.new(0, 8, 0)),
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

--------------------------------------------------------------------------------
-- Lava
--------------------------------------------------------------------------------

local function kill(hit: BasePart)
	local model = hit:FindFirstAncestorOfClass("Model")
	local player = if model then Players:GetPlayerFromCharacter(model) else nil
	local rig = if player then Character.rig(player.Character) else nil
	if rig then
		rig.humanoid.Health = 0
	end
end

-- A strip of glowing lava set into a slab, a little proud of it. Touch it and
-- you die.
local function buildLava(strip: Lava, parent: Instance)
	local at = place(strip)
	local lava = block(
		"KillBlock",
		Vector3.new(strip.width, 1.5, strip.depth),
		CFrame.new(at - Vector3.new(0, 0.6, 0)),
		LAVA_ORANGE,
		Enum.Material.CrackedLava,
		parent
	)
	lava.CanTouch = true
	lava.Touched:Connect(kill)

	local embers = Instance.new("ParticleEmitter")
	embers.Name = "Embers"
	embers.Rate = 8
	embers.Lifetime = NumberRange.new(0.6, 1.2)
	embers.Speed = NumberRange.new(1, 3)
	embers.EmissionDirection = Enum.NormalId.Top
	embers.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.25),
		NumberSequenceKeypoint.new(1, 0),
	})
	embers.Color = ColorSequence.new(Color3.fromRGB(255, 200, 80), Color3.fromRGB(255, 60, 20))
	embers.LightEmission = 1
	embers:SetAttribute("VisualEffect", true)
	embers.Parent = lava

	table.insert(lavaParts, lava)
end

-- Kills anyone standing in lava. Touched can miss a fast fall onto a part, so
-- this is checked a few times a second as well.
function ParkourService.checkLava()
	if #lavaParts == 0 then
		return
	end
	for _, player in Players:GetPlayers() do
		local rig = Character.rig(player.Character)
		if not rig or rig.humanoid.Health <= 0 then
			continue
		end
		local feet = rig.root.Position - Vector3.new(0, 3, 0)
		for _, lava in lavaParts do
			local here = lava.CFrame:PointToObjectSpace(feet)
			local half = lava.Size / 2
			if
				math.abs(here.X) <= half.X
				and math.abs(here.Z) <= half.Z
				and here.Y <= half.Y + 0.6
				and here.Y >= -half.Y
			then
				rig.humanoid.Health = 0
				break
			end
		end
	end
end

--------------------------------------------------------------------------------
-- Lifecycle
--------------------------------------------------------------------------------

local BUILDERS: { [StepKind]: (number, Step, Vector3, Instance) -> () } = {
	Landing = buildLanding,
	Present = buildPresent,
	Beam = buildBeam,
	Disc = buildDisc,
	Ice = buildIce,
	Slab = buildSlab,
	Top = buildTop,
}

local function build(folder: Instance)
	local model = Instance.new("Model")
	model.Name = "Parkour"

	local door = ArenaService.doorway()
	buildDoorway(door, model)
	for index, step in LAYOUT do
		BUILDERS[step.kind](index, step, place(step), model)
	end
	for _, strip in LAVA do
		buildLava(strip, model)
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
	if not folder then
		warn("[SwordArena] no Arena folder; skipping the parkour")
		return
	end
	build(folder)

	task.spawn(function()
		while true do
			task.wait(0.2)
			local ok, err = pcall(function(): string?
				ParkourService.checkLava()
				return nil
			end)
			if not ok then
				warn(`[SwordArena] lava check failed: {err}`)
			end
		end
	end)
end

return ParkourService
