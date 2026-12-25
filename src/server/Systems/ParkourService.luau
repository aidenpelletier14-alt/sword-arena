--!strict
-- The parkour world: a doorway in the ice wall at the far end of the dome,
-- straight across from the sword stall, opens onto the sky. Out there a giant
-- Christmas tree rises out of the clouds, and the course winds up round it --
-- one lap, piece by piece -- to a round platform perched on the tree's tip,
-- under a great gold star, with a 20x time zone that never ends.
--
-- Every piece has to be taken in turn: the layout is checked (here and in the
-- smoke test) so that from any piece only the next one is in reach, with
-- three studs to spare, and the next lap is always far overhead. Every jump
-- is still inside what a default Roblox character can do (7.2 studs of jump
-- at 16 studs a second).
--
-- Fall and you die: there is nothing under the course but cloud. The tree and
-- the clouds are only scenery, so nobody climbs the tree or lands on a cloud.
--
-- Kill blocks are glowing, spiked, red -- no mistaking them -- and they guard
-- the way on: a red bar across the near end of each gingerbread bridge,
-- wider than the bridge, so the only way on is over it; and a red pool
-- across the near half of each stone pad, so you land past it.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Character = require(Shared:WaitForChild("Util"):WaitForChild("Character"))

local ArenaService = require(script.Parent:WaitForChild("ArenaService"))
local ZoneService = require(script.Parent:WaitForChild("ZoneService"))

local PARKOUR = Config.PARKOUR

export type StepKind = "Landing" | "Present" | "Disc" | "Pad" | "Ice" | "Bridge" | "Beam" | "Top"

-- One piece of the course, relative to the doorway: across from its middle
-- (x), height of its top above the floor, and how far out from the wall (z);
-- how wide it is (width) and how long along the way (depth); which way the
-- way runs over it (yaw, about the vertical); and how much of its near end is
-- lava (guard). A disc or the top is round, `width` across.
export type Step = {
	x: number,
	height: number,
	z: number,
	width: number,
	depth: number,
	yaw: number,
	guard: number,
	kind: StepKind,
}

-- A piece of lava, in the world: where its footprint sits, the top of the
-- piece it lies on (height), how far it stands proud of that (rise), and
-- which step it guards (host).
export type Lava = {
	x: number,
	height: number,
	z: number,
	width: number,
	depth: number,
	yaw: number,
	rise: number,
	host: number,
}

-- Laid out along a path straight out from the doorway that then circles the
-- tree once, rising all the way (tools/smoke.luau checks every jump).
local LAYOUT: { Step } = {
	{ x = 0, height = 0, z = 2.5, width = 10, depth = 5, yaw = 0, guard = 0, kind = "Landing" },
	{ x = 0, height = 1.4, z = 10, width = 4.4, depth = 4.4, yaw = 0, guard = 0, kind = "Present" },
	{ x = 0, height = 3.4, z = 17.9, width = 4.2, depth = 4.2, yaw = 0, guard = 0, kind = "Disc" },
	{ x = 0, height = 4.6, z = 24.9, width = 4.2, depth = 7, yaw = 0, guard = 2.2, kind = "Pad" },
	{
		x = 0,
		height = 6.6,
		z = 34.1,
		width = 4.2,
		depth = 4.2,
		yaw = 0,
		guard = 0,
		kind = "Present",
	},
	{
		x = -0.074,
		height = 8.6,
		z = 41.798,
		width = 4,
		depth = 4,
		yaw = -0.082,
		guard = 0,
		kind = "Ice",
	},
	{
		x = -3.73,
		height = 8.6,
		z = 52.257,
		width = 4,
		depth = 12,
		yaw = -0.591,
		guard = 0.8,
		kind = "Bridge",
	},
	{
		x = -12.469,
		height = 10.6,
		z = 59.828,
		width = 4.2,
		depth = 4.2,
		yaw = -1.123,
		guard = 0,
		kind = "Disc",
	},
	{
		x = -19.846,
		height = 12.6,
		z = 61.894,
		width = 4,
		depth = 4,
		yaw = -1.473,
		guard = 0,
		kind = "Present",
	},
	{
		x = -29.301,
		height = 13,
		z = 60.753,
		width = 2.6,
		depth = 8,
		yaw = -1.909,
		guard = 0,
		kind = "Beam",
	},
	{
		x = -37.388,
		height = 15,
		z = 55.723,
		width = 4,
		depth = 4,
		yaw = -2.345,
		guard = 0,
		kind = "Ice",
	},
	{
		x = -41.488,
		height = 16.2,
		z = 50.208,
		width = 4.2,
		depth = 7,
		yaw = -2.659,
		guard = 2.2,
		kind = "Pad",
	},
	{
		x = -43.955,
		height = 18.2,
		z = 41.414,
		width = 4.2,
		depth = 4.2,
		yaw = -3.077,
		guard = 0,
		kind = "Disc",
	},
	{
		x = -43.108,
		height = 20.2,
		z = 33.8,
		width = 4,
		depth = 4,
		yaw = 2.856,
		guard = 0,
		kind = "Present",
	},
	{
		x = -37.41,
		height = 20.2,
		z = 24.299,
		width = 4,
		depth = 12,
		yaw = 2.347,
		guard = 0.8,
		kind = "Bridge",
	},
	{
		x = -27.416,
		height = 22.2,
		z = 18.677,
		width = 4,
		depth = 4,
		yaw = 1.82,
		guard = 0,
		kind = "Ice",
	},
	{
		x = -17.897,
		height = 22.6,
		z = 18.386,
		width = 2.6,
		depth = 8,
		yaw = 1.383,
		guard = 0,
		kind = "Beam",
	},
	{
		x = -9.065,
		height = 24.6,
		z = 22.204,
		width = 4.2,
		depth = 4.2,
		yaw = 0.942,
		guard = 0,
		kind = "Disc",
	},
	{
		x = -4.147,
		height = 25.8,
		z = 27.144,
		width = 4.2,
		depth = 7,
		yaw = 0.624,
		guard = 2.2,
		kind = "Pad",
	},
	{
		x = -0.445,
		height = 27.8,
		z = 35.6,
		width = 4,
		depth = 4,
		yaw = 0.201,
		guard = 0,
		kind = "Present",
	},
	{
		x = -1.033,
		height = 27.8,
		z = 46.664,
		width = 4,
		depth = 12,
		yaw = -0.308,
		guard = 0.8,
		kind = "Bridge",
	},
	{
		x = -7.234,
		height = 29.8,
		z = 56.308,
		width = 4,
		depth = 4,
		yaw = -0.835,
		guard = 0,
		kind = "Ice",
	},
	{
		x = -16.41,
		height = 31.8,
		z = 53.379,
		width = 4,
		depth = 4,
		yaw = -2.746,
		guard = 0,
		kind = "Present",
	},
	{ x = -22, height = 33.8, z = 40, width = 17, depth = 17, yaw = 0, guard = 0, kind = "Top" },
}

-- The giant tree stands under the top, in the middle of the lap.
local TREE = { x = -22, z = 40, bottom = -24, tiers = 8, scale = 0.8 }

-- How far a lava bar stands above its bridge, and how far it reaches past
-- each side of it.
local BAR_RISE = 0.6
local BAR_OVERHANG = 1.5
-- A pool of lava stands just proud of its pad.
local POOL_RISE = 0.2

local WRAPPING = {
	Color3.fromRGB(196, 32, 44),
	Color3.fromRGB(32, 128, 72),
	Color3.fromRGB(44, 92, 196),
	Color3.fromRGB(150, 60, 170),
	Color3.fromRGB(232, 184, 64),
}
local RIBBON = {
	Color3.fromRGB(250, 214, 96),
	Color3.fromRGB(196, 32, 44),
	Color3.fromRGB(244, 244, 250),
	Color3.fromRGB(250, 214, 96),
	Color3.fromRGB(196, 32, 44),
}
local CANDY_RED = Color3.fromRGB(206, 30, 40)
local CANDY_WHITE = Color3.fromRGB(246, 246, 250)
local ICE = Color3.fromRGB(150, 206, 246)
local SNOW = Color3.fromRGB(242, 246, 252)
local STONE = Color3.fromRGB(46, 46, 56)
local GINGER = Color3.fromRGB(168, 96, 48)
local ICING = Color3.fromRGB(252, 250, 246)
local GOLD = Color3.fromRGB(255, 196, 64)
local WOOD = Color3.fromRGB(110, 72, 44)
local PINE = Color3.fromRGB(30, 92, 56)
local PINE_LIGHT = Color3.fromRGB(44, 116, 70)
local BARK = Color3.fromRGB(84, 56, 38)
local KILL_RED = Color3.fromRGB(235, 18, 18)
local KILL_SPIKE = Color3.fromRGB(190, 8, 8)
local HAZARD_YELLOW = Color3.fromRGB(250, 204, 30)
local HAZARD_BLACK = Color3.fromRGB(24, 24, 28)
local BULBS = {
	Color3.fromRGB(255, 70, 70),
	Color3.fromRGB(255, 210, 80),
	Color3.fromRGB(90, 220, 120),
	Color3.fromRGB(90, 170, 255),
	Color3.fromRGB(255, 130, 220),
}

local ParkourService = {}

local top: Vector3? = nil
local lavaParts: { BasePart } = {}

--------------------------------------------------------------------------------
-- Where things are
--------------------------------------------------------------------------------

-- The top middle of a step, in the world.
local function placeOf(entry: { x: number, height: number, z: number }): Vector3
	local door = ArenaService.doorway()
	return Vector3.new(door.X + entry.x, door.Y + entry.height, door.Z + entry.z)
end

-- A frame on the top middle of a step, with +Z running the way on.
local function frameOf(step: Step): CFrame
	return CFrame.new(placeOf(step)) * CFrame.Angles(0, step.yaw, 0)
end

-- The steps, placed in the world: x and z here are world positions.
function ParkourService.steps(): { Step }
	local placed: { Step } = {}
	for _, step in LAYOUT do
		local at = placeOf(step)
		table.insert(placed, {
			x = at.X,
			height = step.height,
			z = at.Z,
			width = step.width,
			depth = step.depth,
			yaw = step.yaw,
			guard = step.guard,
			kind = step.kind,
		})
	end
	return placed
end

-- The lava, worked out from the steps it guards, placed in the world.
function ParkourService.lava(): { Lava }
	local strips: { Lava } = {}
	for index, step in LAYOUT do
		if step.guard > 0 then
			local bar = step.kind == "Bridge"
			local center = (frameOf(step) * CFrame.new(0, 0, -step.depth / 2 + step.guard / 2)).Position
			table.insert(strips, {
				x = center.X,
				height = step.height,
				z = center.Z,
				width = step.width + if bar then BAR_OVERHANG * 2 else 0.4,
				depth = step.guard,
				yaw = step.yaw,
				rise = if bar then BAR_RISE else POOL_RISE,
				host = index,
			})
		end
	end
	return strips
end

-- Where the zone on the top platform sits.
function ParkourService.zoneCenter(): Vector3?
	return top
end

--------------------------------------------------------------------------------
-- Building blocks
--------------------------------------------------------------------------------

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

local function deco(
	name: string,
	size: Vector3,
	cframe: CFrame,
	color: Color3,
	material: Enum.Material,
	parent: Instance
): Part
	return trim(block(name, size, cframe, color, material, parent))
end

local function ball(
	name: string,
	diameter: number,
	at: Vector3,
	color: Color3,
	material: Enum.Material,
	parent: Instance
): Part
	local p = deco(
		name,
		Vector3.new(diameter, diameter, diameter),
		CFrame.new(at),
		color,
		material,
		parent
	)
	p.Shape = Enum.PartType.Ball
	return p
end

-- A part you stand on, numbered with the step it belongs to.
local function solid(
	index: number,
	size: Vector3,
	cframe: CFrame,
	color: Color3,
	material: Enum.Material,
	parent: Instance
): Part
	local p = block("ParkourStep", size, cframe, color, material, parent)
	p:SetAttribute("Step", index)
	return p
end

-- A cylinder's round faces turned up and down.
local FLAT = CFrame.Angles(0, 0, math.rad(90))

-- A round post in red and white, with stripes turned a little each time so
-- they read as a spiral.
local function candyPost(
	name: string,
	foot: Vector3,
	height: number,
	width: number,
	parent: Instance
)
	local post = deco(
		name,
		Vector3.new(height, width, width),
		CFrame.new(foot + Vector3.new(0, height / 2, 0)) * FLAT,
		CANDY_WHITE,
		Enum.Material.SmoothPlastic,
		parent
	)
	post.Shape = Enum.PartType.Cylinder
	local bands = math.max(2, math.floor(height / 1.1))
	for band = 1, bands do
		local stripe = deco(
			"Stripe",
			Vector3.new(0.34, width + 0.06, width + 0.06),
			CFrame.new(foot + Vector3.new(0, (band - 0.5) * height / bands, 0))
				* CFrame.Angles(0, band * 0.6, 0)
				* CFrame.Angles(0, 0, math.rad(90 - 22)),
			CANDY_RED,
			Enum.Material.SmoothPlastic,
			parent
		)
		stripe.Shape = Enum.PartType.Cylinder
	end
end

-- A sign on a wooden board, read from its front (the -Z side of `cframe`).
local function sign(
	name: string,
	size: Vector2,
	cframe: CFrame,
	text: string,
	color: Color3,
	parent: Instance
)
	local board = deco(
		name,
		Vector3.new(size.X, size.Y, 0.25),
		cframe,
		WOOD,
		Enum.Material.WoodPlanks,
		parent
	)
	local gui = Instance.new("SurfaceGui")
	gui.Name = "Sign"
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 40
	gui.LightInfluence = 0.4
	gui.Parent = board
	local label = Instance.new("TextLabel")
	label.Name = "Text"
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(0.94, 0.86)
	label.Position = UDim2.fromScale(0.03, 0.07)
	label.Font = Enum.Font.FredokaOne
	label.TextScaled = true
	label.TextColor3 = color
	label.Text = text
	label.Parent = gui
	local stroke = Instance.new("UIStroke")
	stroke.Color = Color3.fromRGB(30, 16, 8)
	stroke.Thickness = 3
	stroke.Parent = label
end

-- A small faceted spike, pointing down from `at`.
local function icicle(at: Vector3, length: number, width: number, parent: Instance)
	ArenaService.cone("Icicle", at, width, -length, 4, 0.4, ICE, Enum.Material.Ice, parent)
end

--------------------------------------------------------------------------------
-- The doorway
--------------------------------------------------------------------------------

-- Candy-cane posts either side of the doorway, inside the dome, and a sign
-- over it facing into the dome.
local function buildDoorway(door: Vector3, parent: Instance)
	local inside = door.Z - 2.2
	for _, side in { -1, 1 } do
		local foot = Vector3.new(door.X + side * (PARKOUR.DOOR_WIDTH / 2 + 0.9), door.Y, inside)
		candyPost("DoorPost", foot, PARKOUR.DOOR_HEIGHT + 0.8, 1.2, parent)
		ball(
			"DoorBulb",
			0.9,
			foot + Vector3.new(0, PARKOUR.DOOR_HEIGHT + 1.4, 0),
			GOLD,
			Enum.Material.Neon,
			parent
		)
	end
	-- The warning stands on its own post beside the doorway, inside the dome:
	-- read on the way in, never in front of anyone.
	local postAt = Vector3.new(door.X + PARKOUR.DOOR_WIDTH / 2 + 4.6, door.Y, door.Z - 3.4)
	deco(
		"LavaSignPost",
		Vector3.new(0.4, 3.2, 0.4),
		CFrame.new(postAt + Vector3.new(0, 1.6, 0)),
		WOOD,
		Enum.Material.Wood,
		parent
	)
	local warnAt = postAt + Vector3.new(0, 3.9, 0)
	-- Turned a little toward players walking up to the doorway.
	local facing = CFrame.lookAt(warnAt, warnAt - Vector3.new(0, 0, 1))
		* CFrame.Angles(0, math.rad(-20), 0)
	sign(
		"LavaSign",
		Vector2.new(4.6, 1.5),
		facing,
		"☠ RED BLOCKS KILL ☠",
		Color3.fromRGB(255, 90, 80),
		parent
	)

	local signAt = Vector3.new(door.X, door.Y + PARKOUR.DOOR_HEIGHT + 2, door.Z - 1.3)
	sign(
		"DoorSign",
		Vector2.new(PARKOUR.DOOR_WIDTH + 2, 3),
		CFrame.lookAt(signAt, signAt - Vector3.new(0, 0, 1)),
		`PARKOUR · {PARKOUR.MULTIPLIER}X TIME AT THE TOP`,
		Color3.fromRGB(255, 220, 120),
		parent
	)
end

--------------------------------------------------------------------------------
-- Lava
--------------------------------------------------------------------------------

local function kill(hit: BasePart)
	local model = hit:FindFirstAncestorOfClass("Model")
	local player = if model then Players:GetPlayerFromCharacter(model) else nil
	local rig = if player then Character.rig(player.Character) else nil
	if rig and rig.humanoid.Health > 0 then
		rig.humanoid.Health = 0
	end
end

-- A kill block you cannot miss: a glowing red core that throbs (see
-- WorldController) inside a shimmering red energy shell, bristling with red
-- spikes, lit red, throwing sparks, with a red skull over it. A bar has a
-- black-and-yellow post at each end; a black-and-yellow edge marks where the
-- safe part starts. The spikes stand exactly as high as the kill zone over
-- the block (checkLava), so what you see is what kills you.
local SPIKE_HEIGHT = 0.4
-- How far over a kill block's top it still kills: its spikes, and a hair.
local KILL_REACH = SPIKE_HEIGHT + 0.1

local function spike(at: Vector3, radius: number, height: number, parent: Instance)
	ArenaService.cone(
		"KillSpike",
		at,
		radius,
		height,
		4,
		math.pi / 4,
		KILL_SPIKE,
		Enum.Material.Neon,
		parent
	)
end

local function buildLava(strip: Lava, parent: Instance)
	local floor = Vector3.new(strip.x, ArenaService.doorway().Y + strip.height, strip.z)
	local frame = CFrame.new(floor) * CFrame.Angles(0, strip.yaw, 0)
	local bar = strip.rise >= 1
	local sunk = 0.5
	local core = frame * CFrame.new(0, (strip.rise - sunk) / 2, 0)
	local lava = block(
		"KillBlock",
		Vector3.new(strip.width, strip.rise + sunk, strip.depth),
		core,
		KILL_RED,
		Enum.Material.Neon,
		parent
	)
	lava.CanTouch = true
	lava.CastShadow = false
	lava:SetAttribute("LavaPulse", math.random() * math.pi * 2)
	lava.Touched:Connect(kill)

	-- The energy shell round it.
	local shell = deco(
		"KillGlow",
		Vector3.new(strip.width + 0.3, strip.rise + sunk + 0.3, strip.depth + 0.3),
		core,
		KILL_RED,
		Enum.Material.ForceField,
		parent
	)
	shell.CastShadow = false

	-- Spikes: a row along the top of a bar, a grid poking out of a pool.
	local topY = strip.rise
	if bar then
		local count = math.max(3, math.floor(strip.width / 0.75))
		for index = 0, count - 1 do
			local x = -strip.width / 2 + (index + 0.5) * strip.width / count
			spike((frame * CFrame.new(x, topY, 0)).Position, 0.24, SPIKE_HEIGHT, parent)
		end
		-- Black-and-yellow posts at its ends, out past the bridge.
		for _, side in { -1, 1 } do
			local x = side * (strip.width / 2 + 0.2)
			local height = strip.rise + 1.6
			deco(
				"KillPost",
				Vector3.new(0.5, height, 0.5),
				frame * CFrame.new(x, height / 2 - sunk, 0),
				HAZARD_BLACK,
				Enum.Material.Metal,
				parent
			)
			for band = 0, 2 do
				deco(
					"KillPostBand",
					Vector3.new(0.54, 0.3, 0.54),
					frame * CFrame.new(x, -sunk + 0.35 + band * 0.62, 0),
					HAZARD_YELLOW,
					Enum.Material.SmoothPlastic,
					parent
				)
			end
			ball(
				"KillPostLight",
				0.45,
				(frame * CFrame.new(x, height - sunk + 0.2, 0)).Position,
				KILL_RED,
				Enum.Material.Neon,
				parent
			)
		end
	else
		local across = math.max(2, math.floor(strip.width / 1.1))
		local along = math.max(2, math.floor(strip.depth / 1.1))
		for i = 0, across - 1 do
			for j = 0, along - 1 do
				local x = -strip.width / 2 + (i + 0.5) * strip.width / across
				local z = -strip.depth / 2 + (j + 0.5) * strip.depth / along
				spike((frame * CFrame.new(x, topY, z)).Position, 0.2, SPIKE_HEIGHT - 0.05, parent)
			end
		end
	end

	local glow = Instance.new("PointLight")
	glow.Name = "Glow"
	glow.Color = Color3.fromRGB(255, 40, 30)
	glow.Range = 12
	glow.Brightness = 2.5
	glow.Parent = lava

	local sparks = Instance.new("ParticleEmitter")
	sparks.Name = "Sparks"
	sparks.Rate = 16
	sparks.Lifetime = NumberRange.new(0.5, 1.1)
	sparks.Speed = NumberRange.new(2, 4.5)
	sparks.SpreadAngle = Vector2.new(30, 30)
	sparks.EmissionDirection = Enum.NormalId.Top
	sparks.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.26),
		NumberSequenceKeypoint.new(1, 0),
	})
	sparks.Color = ColorSequence.new(Color3.fromRGB(255, 120, 110), Color3.fromRGB(200, 0, 0))
	sparks.LightEmission = 1
	sparks:SetAttribute("VisualEffect", true)
	sparks.Parent = lava

	-- Black and yellow stripes across the step just past it: the warning edge.
	local across = LAYOUT[strip.host].width
	local stripes = math.max(4, math.floor(across / 0.6))
	local stripeWidth = across / stripes
	for index = 0, stripes - 1 do
		deco(
			"Hazard",
			Vector3.new(stripeWidth, 0.06, 0.5),
			frame
				* CFrame.new(
					-across / 2 + (index + 0.5) * stripeWidth,
					0.03,
					strip.depth / 2 + 0.25
				),
			if index % 2 == 0 then HAZARD_YELLOW else HAZARD_BLACK,
			Enum.Material.SmoothPlastic,
			parent
		)
	end

	-- A red skull floating over it.
	local skull = Instance.new("BillboardGui")
	skull.Name = "Skull"
	skull.Size = UDim2.fromScale(2.6, 2.6)
	skull.StudsOffsetWorldSpace = Vector3.new(0, strip.rise + 2.6, 0)
	skull.MaxDistance = 90
	skull.LightInfluence = 0
	skull.Adornee = lava
	skull.Parent = lava
	local face = Instance.new("TextLabel")
	face.Name = "Face"
	face.BackgroundTransparency = 1
	face.Size = UDim2.fromScale(1, 1)
	face.Font = Enum.Font.GothamBlack
	face.TextScaled = true
	face.Text = "☠"
	face.TextColor3 = Color3.fromRGB(255, 36, 36)
	face.Parent = skull
	local outline = Instance.new("UIStroke")
	outline.Color = Color3.fromRGB(30, 0, 0)
	outline.Thickness = 2.5
	outline.Parent = face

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
				and here.Y <= half.Y + KILL_REACH
				and here.Y >= -half.Y
			then
				rig.humanoid.Health = 0
				break
			end
		end
	end
end

--------------------------------------------------------------------------------
-- The pieces
--------------------------------------------------------------------------------

-- A wooden landing just outside the doorway, level with the floor, with a
-- lantern at each outer corner.
local function buildLanding(index: number, step: Step, parent: Instance)
	local frame = frameOf(step)
	solid(
		index,
		Vector3.new(step.width, 1, step.depth),
		frame * CFrame.new(0, -0.5, 0),
		WOOD,
		Enum.Material.WoodPlanks,
		parent
	)
	deco(
		"Snow",
		Vector3.new(step.width, 0.12, 0.6),
		frame * CFrame.new(0, 0.04, step.depth / 2 - 0.3),
		SNOW,
		Enum.Material.Snow,
		parent
	)
	for _, side in { -1, 1 } do
		local foot = (frame * CFrame.new(side * (step.width / 2 - 0.5), 0, step.depth / 2 - 0.5)).Position
		candyPost("Lantern", foot, 6.6, 0.6, parent)
		local bulb =
			ball("LanternBulb", 0.9, foot + Vector3.new(0, 7, 0), GOLD, Enum.Material.Neon, parent)
		local light = Instance.new("PointLight")
		light.Color = GOLD
		light.Range = 10
		light.Brightness = 1.2
		light.Parent = bulb
	end
end

-- A wrapped present: a box under a lid, ribbon round it both ways, a bow on top.
local function buildPresent(index: number, step: Step, parent: Instance)
	local frame = frameOf(step)
	local colour = ((index - 1) % #WRAPPING) + 1
	local wrap, ribbon = WRAPPING[colour], RIBBON[colour]
	local w, d = step.width, step.depth
	solid(
		index,
		Vector3.new(w - 0.16, 1.3, d - 0.16),
		frame * CFrame.new(0, -0.35 - 0.65, 0),
		wrap,
		Enum.Material.SmoothPlastic,
		parent
	)
	solid(
		index,
		Vector3.new(w, 0.35, d),
		frame * CFrame.new(0, -0.175, 0),
		wrap,
		Enum.Material.SmoothPlastic,
		parent
	)
	local band = 0.34
	local plastic = Enum.Material.SmoothPlastic
	deco(
		"Ribbon",
		Vector3.new(w + 0.04, 0.05, band),
		frame * CFrame.new(0, 0.025, 0),
		ribbon,
		plastic,
		parent
	)
	deco(
		"Ribbon",
		Vector3.new(band, 0.06, d + 0.04),
		frame * CFrame.new(0, 0.03, 0),
		ribbon,
		plastic,
		parent
	)
	for _, side in { -1, 1 } do
		deco(
			"Ribbon",
			Vector3.new(0.05, 1.62, band),
			frame * CFrame.new(side * (w / 2 + 0.02), -0.82, 0),
			ribbon,
			plastic,
			parent
		)
		deco(
			"Ribbon",
			Vector3.new(band, 1.62, 0.05),
			frame * CFrame.new(0, -0.82, side * (d / 2 + 0.02)),
			ribbon,
			plastic,
			parent
		)
		-- The bow's two loops.
		deco(
			"Bow",
			Vector3.new(0.55, 0.3, 0.3),
			frame * CFrame.new(side * 0.26, 0.24, 0) * CFrame.Angles(0, 0, side * math.rad(-32)),
			ribbon,
			plastic,
			parent
		)
	end
	ball("BowKnot", 0.3, (frame * CFrame.new(0, 0.16, 0)).Position, ribbon, plastic, parent)
end

-- A peppermint: a white disc with red stripes swirling out from the middle,
-- and a red band round its edge.
local function buildDisc(index: number, step: Step, parent: Instance)
	local frame = frameOf(step)
	local diameter = step.width
	local centre = frame * CFrame.new(0, -0.45, 0) * FLAT
	local disc = solid(
		index,
		Vector3.new(0.9, diameter, diameter),
		centre,
		CANDY_WHITE,
		Enum.Material.SmoothPlastic,
		parent
	)
	disc.Shape = Enum.PartType.Cylinder
	local rim = deco(
		"Rim",
		Vector3.new(0.4, diameter + 0.06, diameter + 0.06),
		centre,
		CANDY_RED,
		Enum.Material.SmoothPlastic,
		parent
	)
	rim.Shape = Enum.PartType.Cylinder
	for spoke = 0, 5 do
		local angle = spoke / 6 * math.pi * 2
		deco(
			"Swirl",
			Vector3.new(0.42, 0.03, diameter * 0.44),
			frame
				* CFrame.Angles(0, angle, 0)
				* CFrame.new(0, 0.015, diameter * 0.24)
				* CFrame.Angles(0, 0.35, 0),
			CANDY_RED,
			Enum.Material.SmoothPlastic,
			parent
		)
	end
	ball(
		"Middle",
		0.5,
		(frame * CFrame.new(0, -0.18, 0)).Position,
		CANDY_RED,
		Enum.Material.SmoothPlastic,
		parent
	)
end

-- A block of blue ice with snow on top and icicles hanging under it.
local function buildIce(index: number, step: Step, parent: Instance)
	local frame = frameOf(step)
	local w, d = step.width, step.depth
	solid(
		index,
		Vector3.new(w, 0.28, d),
		frame * CFrame.new(0, -0.14, 0),
		SNOW,
		Enum.Material.Snow,
		parent
	)
	local body = solid(
		index,
		Vector3.new(w - 0.1, 1.5, d - 0.1),
		frame * CFrame.new(0, -0.28 - 0.75, 0),
		ICE,
		Enum.Material.Ice,
		parent
	)
	body.Transparency = 0.12
	body.Reflectance = 0.1
	local under = -0.28 - 1.5
	for _, spot in
		{ { -0.28, -0.25, 1.1 }, { 0.3, 0.2, 0.8 }, { 0.05, -0.3, 0.6 }, { -0.25, 0.3, 0.7 } }
	do
		icicle(
			(frame * CFrame.new(spot[1] * w, under, spot[2] * d)).Position,
			spot[3],
			0.22,
			parent
		)
	end
end

-- A candy-cane plank: flat on top so it is easy to land on, white with
-- red bands, and a snow cap at each end.
local function buildBeam(index: number, step: Step, parent: Instance)
	local frame = frameOf(step)
	local w, d = step.width, step.depth
	local thick = 0.7
	solid(
		index,
		Vector3.new(w, thick, d),
		frame * CFrame.new(0, -thick / 2, 0),
		CANDY_WHITE,
		Enum.Material.SmoothPlastic,
		parent
	)
	local bands = math.floor(d / 0.9)
	for band = 0, bands - 1 do
		if band % 2 == 0 then
			local z = -d / 2 + (band + 0.5) * d / bands
			deco(
				"Stripe",
				Vector3.new(w + 0.04, thick + 0.04, d / bands),
				frame * CFrame.new(0, -thick / 2, z),
				CANDY_RED,
				Enum.Material.SmoothPlastic,
				parent
			)
		end
	end
	for _, side in { -1, 1 } do
		deco(
			"Snow",
			Vector3.new(w + 0.08, 0.12, 0.6),
			frame * CFrame.new(0, 0.06, side * (d / 2 - 0.3)),
			SNOW,
			Enum.Material.Snow,
			parent
		)
	end
end

-- A gingerbread bridge: a slab with white icing along the edges, a wavy line
-- of icing down each side and a gumdrop at each far corner. Its near end is
-- the lava bar.
local function buildBridge(index: number, step: Step, parent: Instance)
	local frame = frameOf(step)
	local w, d = step.width, step.depth
	solid(
		index,
		Vector3.new(w, 0.9, d),
		frame * CFrame.new(0, -0.45, 0),
		GINGER,
		Enum.Material.SmoothPlastic,
		parent
	)
	for _, side in { -1, 1 } do
		deco(
			"Icing",
			Vector3.new(0.3, 0.08, d),
			frame * CFrame.new(side * (w / 2 - 0.15), 0.04, 0),
			ICING,
			Enum.Material.SmoothPlastic,
			parent
		)
		for dot = 0, math.floor(d / 0.8) - 1 do
			local y = -0.45 + (if dot % 2 == 0 then 0.18 else -0.18)
			ball(
				"IcingDot",
				0.26,
				(frame * CFrame.new(side * (w / 2 + 0.02), y, -d / 2 + 0.4 + dot * 0.8)).Position,
				ICING,
				Enum.Material.SmoothPlastic,
				parent
			)
		end
		ball(
			"Gumdrop",
			0.6,
			(frame * CFrame.new(side * (w / 2 - 0.35), 0.15, d / 2 - 0.35)).Position,
			BULBS[(index + side) % #BULBS + 1],
			Enum.Material.SmoothPlastic,
			parent
		)
	end
end

-- A dark stone pad, with snow on the half past its pool of lava.
local function buildPad(index: number, step: Step, parent: Instance)
	local frame = frameOf(step)
	solid(
		index,
		Vector3.new(step.width, 1.4, step.depth),
		frame * CFrame.new(0, -0.7, 0),
		STONE,
		Enum.Material.Slate,
		parent
	)
	local safe = step.depth - step.guard - 0.5
	deco(
		"Snow",
		Vector3.new(step.width - 0.3, 0.08, safe - 0.2),
		frame * CFrame.new(0, 0.04, step.depth / 2 - safe / 2 - 0.1),
		SNOW,
		Enum.Material.Snow,
		parent
	)
end

-- A ring of short neon pieces lying flat.
local function ring(
	name: string,
	center: Vector3,
	radius: number,
	segments: number,
	color: Color3,
	parent: Instance
)
	for segment = 0, segments - 1 do
		local a0 = segment / segments * math.pi * 2
		local a1 = (segment + 1) / segments * math.pi * 2
		local p0 = center + Vector3.new(math.cos(a0) * radius, 0, math.sin(a0) * radius)
		local p1 = center + Vector3.new(math.cos(a1) * radius, 0, math.sin(a1) * radius)
		local piece = deco(
			name,
			Vector3.new(0.42, 0.12, (p1 - p0).Magnitude + 0.04),
			CFrame.lookAt((p0 + p1) / 2, p1),
			color,
			Enum.Material.Neon,
			parent
		)
		piece.CastShadow = false
	end
end

local function zoneSign(at: Vector3, parent: Instance)
	local anchor = deco(
		"ZoneSign",
		Vector3.new(0.2, 0.2, 0.2),
		CFrame.new(at),
		GOLD,
		Enum.Material.SmoothPlastic,
		parent
	)
	anchor.Transparency = 1
	local board = Instance.new("BillboardGui")
	board.Name = "Sign"
	board.Size = UDim2.fromScale(14, 4)
	board.MaxDistance = 300
	board.LightInfluence = 0
	board.Adornee = anchor
	board.Parent = anchor
	local title = Instance.new("TextLabel")
	title.Name = "Title"
	title.BackgroundTransparency = 1
	title.Size = UDim2.fromScale(1, 0.62)
	title.Font = Enum.Font.FredokaOne
	title.TextScaled = true
	title.TextColor3 = Color3.new(1, 1, 1)
	title.Text = `{PARKOUR.MULTIPLIER}X PARKOUR ZONE`
	title.Parent = board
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
	line.Parent = board
	local lineOutline = Instance.new("UIStroke")
	lineOutline.Color = Color3.fromRGB(30, 20, 10)
	lineOutline.Thickness = 2
	lineOutline.Parent = line
end

-- The top: a round platform of ice and snow on the tree's tip, ringed in
-- gold, with candy-cane posts strung with lights, the zone in the middle and
-- a great star hanging over it.
local function buildTop(index: number, step: Step, parent: Instance)
	local at = placeOf(step)
	local radius = step.width / 2
	local snow = block(
		"ParkourTop",
		Vector3.new(0.3, radius * 2, radius * 2),
		CFrame.new(at - Vector3.new(0, 0.15, 0)) * FLAT,
		SNOW,
		Enum.Material.Snow,
		parent
	)
	snow.Shape = Enum.PartType.Cylinder
	snow:SetAttribute("Step", index)
	local body = block(
		"ParkourTop",
		Vector3.new(1.6, radius * 2 - 0.4, radius * 2 - 0.4),
		CFrame.new(at - Vector3.new(0, 0.3 + 0.8, 0)) * FLAT,
		ICE,
		Enum.Material.Ice,
		parent
	)
	body.Shape = Enum.PartType.Cylinder
	body:SetAttribute("Step", index)
	for _, spot in
		{ { 0.6, 1.8 }, { -0.4, 1.2 }, { 0.1, 2.4 }, { -0.75, 1.5 }, { 0.85, 1 }, { -0.1, 1.9 } }
	do
		local a = spot[1] * math.pi
		local edge = at
			+ Vector3.new(math.cos(a) * (radius - 1.2), -1.9, math.sin(a) * (radius - 1.2))
		icicle(edge, spot[2], 0.3, parent)
	end

	local floor = at + Vector3.new(0, 0.06, 0)
	ring("Rim", floor, radius - 0.2, 44, GOLD, parent)

	-- Candy-cane posts round the edge with lights strung between them.
	local posts = 8
	local tops: { Vector3 } = {}
	for post = 0, posts - 1 do
		local a = (post + 0.5) / posts * math.pi * 2
		local foot = at + Vector3.new(math.cos(a) * (radius - 0.7), 0, math.sin(a) * (radius - 0.7))
		candyPost("TopPost", foot, 3.4, 0.5, parent)
		ball("PostBulb", 0.6, foot + Vector3.new(0, 3.7, 0), GOLD, Enum.Material.Neon, parent)
		table.insert(tops, foot + Vector3.new(0, 3.3, 0))
	end
	for post = 1, posts do
		local a, b = tops[post], tops[post % posts + 1]
		for bulb = 1, 5 do
			local t = bulb / 6
			local sag = math.sin(t * math.pi) * 0.9
			local spot = a:Lerp(b, t) - Vector3.new(0, sag, 0)
			ball(
				"StringBulb",
				0.3,
				spot,
				BULBS[(post + bulb) % #BULBS + 1],
				Enum.Material.Neon,
				parent
			).CastShadow =
				false
		end
	end

	-- The zone: a gold ring with cyan dashes circling inside it.
	local zoneRadius = PARKOUR.ZONE_RADIUS
	ring("ZoneRing", floor, zoneRadius, 36, GOLD, parent)
	ZoneService.dial(floor, zoneRadius, GOLD, parent)
	local spinner = Instance.new("Model")
	spinner.Name = "Spinner"
	spinner:SetAttribute("SpinCenter", floor)
	spinner:SetAttribute("SpinSpeed", 1.2)
	spinner.Parent = parent
	local dashes = 14
	for dash = 0, dashes - 1 do
		local a = dash / dashes * math.pi * 2
		local half = (math.pi / dashes) * 0.5
		local inner = zoneRadius - 1.45
		local p0 = floor + Vector3.new(math.cos(a - half) * inner, 0, math.sin(a - half) * inner)
		local p1 = floor + Vector3.new(math.cos(a + half) * inner, 0, math.sin(a + half) * inner)
		deco(
			"Dash",
			Vector3.new(0.34, 0.1, (p1 - p0).Magnitude),
			CFrame.lookAt((p0 + p1) / 2, p1),
			Color3.fromRGB(110, 230, 255),
			Enum.Material.Neon,
			spinner
		).CastShadow =
			false
	end

	-- The star: rays in two planes round a glowing heart, high over the zone.
	local starAt = at + Vector3.new(0, 15, 0)
	for _, plane in { 0, math.rad(90) } do
		for _, tilt in { 0, 45, 90, 135 } do
			deco(
				"StarRay",
				Vector3.new(1, 8, 1),
				CFrame.new(starAt)
					* CFrame.Angles(0, plane, 0)
					* CFrame.Angles(0, 0, math.rad(tilt)),
				GOLD,
				Enum.Material.Neon,
				parent
			).CastShadow =
				false
		end
	end
	local heart = ball("Star", 3.6, starAt, GOLD, Enum.Material.Neon, parent)
	heart.CastShadow = false
	local shine = Instance.new("PointLight")
	shine.Color = GOLD
	shine.Range = 40
	shine.Brightness = 1.6
	shine.Parent = heart

	zoneSign(at + Vector3.new(0, 8, 0), parent)
	top = floor
end

--------------------------------------------------------------------------------
-- The giant tree and the clouds
--------------------------------------------------------------------------------

-- Scenery only: nothing in it can be stood on, hit or touched.
local function scenery(model: Instance)
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") then
			part.CanCollide = false
			part.CanQuery = false
			part.CanTouch = false
		end
	end
end

-- Radius and height of each tier of the giant tree, bottom first; each tier
-- starts two thirds of the way up the one below.
local function treeTiers(): { { y: number, radius: number, height: number } }
	local tiers = {}
	local y = 0
	for tier = 0, TREE.tiers - 1 do
		local t = tier / (TREE.tiers - 1)
		local height = (15 + (10 - 15) * t) * TREE.scale
		table.insert(tiers, { y = y, radius = 16 + (4 - 16) * t, height = height })
		y += height * 0.66
	end
	return tiers
end

local function buildTree(parent: Instance)
	local tree = Instance.new("Model")
	tree.Name = "GiantTree"
	local door = ArenaService.doorway()
	local base = Vector3.new(door.X + TREE.x, door.Y + TREE.bottom, door.Z + TREE.z)
	local sides = 12
	local tiers = treeTiers()

	-- The trunk, down into the clouds.
	local trunk = deco(
		"Trunk",
		Vector3.new(30, 5, 5),
		CFrame.new(base - Vector3.new(0, 11, 0)) * FLAT,
		BARK,
		Enum.Material.Wood,
		tree
	)
	trunk.Shape = Enum.PartType.Cylinder

	for index, tier in tiers do
		local t = (index - 1) / (#tiers - 1)
		local tierBase = base + Vector3.new(0, tier.y, 0)
		local turn = if index % 2 == 0 then math.pi / sides else 0
		local green = if index % 2 == 0 then PINE_LIGHT else PINE
		ArenaService.cone(
			`TreeTier{index}`,
			tierBase,
			tier.radius,
			tier.height,
			sides,
			turn,
			green,
			Enum.Material.SmoothPlastic,
			tree
		)
		ArenaService.cone(
			`TreeSnow{index}`,
			tierBase,
			tier.radius,
			tier.height,
			sides,
			turn,
			SNOW,
			Enum.Material.Snow,
			tree,
			0.78,
			0.5
		)

		-- Baubles round the tier's lower edge.
		local baubles = 9 - math.floor((index - 1) / 2)
		for bauble = 0, baubles - 1 do
			local a = turn + (bauble + index * 0.37) / baubles * math.pi * 2
			local reach = tier.radius * 0.88 + 0.4
			local spot = tierBase
				+ Vector3.new(math.cos(a) * reach, tier.height * 0.12 - 0.4, math.sin(a) * reach)
			ball(
				"Bauble",
				1.3 - t * 0.4,
				spot,
				BULBS[(bauble + index) % #BULBS + 1],
				Enum.Material.Neon,
				tree
			).CastShadow =
				false
		end
	end

	-- A string of lights winding up the tree, just off its branches.
	local last = tiers[#tiers]
	local height = last.y + last.height - 6
	local bulbs = 90
	for bulb = 0, bulbs - 1 do
		local t = bulb / bulbs
		local h = 2 + t * height
		local radius = 0
		for _, tier in tiers do
			if h >= tier.y and h <= tier.y + tier.height then
				radius = math.max(radius, tier.radius * (1 - (h - tier.y) / tier.height))
			end
		end
		local a = t * math.pi * 2 * 5
		local spot = base
			+ Vector3.new(math.cos(a) * (radius + 0.25), h, math.sin(a) * (radius + 0.25))
		ball("TreeLight", 0.45, spot, BULBS[bulb % #BULBS + 1], Enum.Material.Neon, tree).CastShadow =
			false
	end

	tree.Parent = parent
	scenery(tree)
end

-- A sea of cloud far below the course, which you fall into, not onto.
local function buildClouds(parent: Instance)
	local clouds = Instance.new("Model")
	clouds.Name = "Clouds"
	local door = ArenaService.doorway()
	local level = door.Y - PARKOUR.FALL_DEPTH - 12
	-- The same clouds every time: a small fixed sequence of numbers.
	local seed = 1225
	local function between(low: number, high: number): number
		seed = (seed * 1103515245 + 12345) % 2147483648
		return low + (high - low) * seed / 2147483648
	end
	for _ = 1, 22 do
		local x = door.X + TREE.x + between(-48, 48)
		local z = door.Z + TREE.z + between(-40, 40)
		local width = between(18, 34)
		local puff = deco(
			"Cloud",
			Vector3.new(1, 1, 1),
			CFrame.new(x, level + between(-4, 3), z),
			Color3.fromRGB(246, 248, 255),
			Enum.Material.SmoothPlastic,
			clouds
		)
		puff.Transparency = 0.08
		puff.CastShadow = false
		local mesh = Instance.new("SpecialMesh")
		mesh.MeshType = Enum.MeshType.Sphere
		mesh.Scale = Vector3.new(width, between(6, 10), width * between(0.6, 1))
		mesh.Parent = puff
	end
	clouds.Parent = parent
	scenery(clouds)
end

--------------------------------------------------------------------------------
-- Lifecycle
--------------------------------------------------------------------------------

local BUILDERS: { [StepKind]: (number, Step, Instance) -> () } = {
	Landing = buildLanding,
	Present = buildPresent,
	Disc = buildDisc,
	Pad = buildPad,
	Ice = buildIce,
	Bridge = buildBridge,
	Beam = buildBeam,
	Top = buildTop,
}

local SOLID = { ParkourStep = true, ParkourTop = true, KillBlock = true }

local function build(folder: Instance)
	local model = Instance.new("Model")
	model.Name = "Parkour"

	buildDoorway(ArenaService.doorway(), model)
	for index, step in LAYOUT do
		BUILDERS[step.kind](index, step, model)
	end
	for _, strip in ParkourService.lava() do
		buildLava(strip, model)
	end
	buildTree(model)
	buildClouds(model)
	-- Everything but the pieces and the kill blocks is dressing: spikes,
	-- icicles, ribbons and the rest are never in the way of a foot or a sword.
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") and not SOLID[part.Name] then
			part.CanCollide = false
			part.CanQuery = false
			part.CanTouch = false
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
