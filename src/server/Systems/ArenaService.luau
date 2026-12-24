--!strict
-- Builds the domed fighting arena. There is no lobby: players spawn, wait and
-- fight inside the dome.
--
-- Everything is generated from code so the place is playable the moment Rojo
-- syncs, with no map to build first. Set Config.ARENA.GENERATE_PLACEHOLDER to
-- false once you have your own arena model; the rest keeps working as long as
-- that model contains parts named "ArenaSpawn".

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Character = require(Shared:WaitForChild("Util"):WaitForChild("Character"))

local ARENA = Config.ARENA
local WORLD = Config.WORLD
local RINGS = Config.TIME.RINGS

local ArenaService = {}

-- The SpawnLocation in the middle of the dome. Players are pointed at it
-- explicitly rather than left to Roblox's choice, so nothing else in the
-- place can win the spawn.
local arenaSpawn: SpawnLocation? = nil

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

--------------------------------------------------------------------------------
-- Clearing Roblox's default scene
--------------------------------------------------------------------------------

-- A new baseplate place ships with a 512-stud Baseplate and a SpawnLocation
-- sitting on it. Both are deleted so the dome is the only thing in the world
-- and nothing is visible floating beneath it.
--
-- The Baseplate is found by class and position rather than only by name, so a
-- renamed one still goes. Anything inside the Arena folder is left alone.
local function clearDefaultScene()
	if not WORLD.CLEAR_DEFAULT_BASEPLATE then
		return
	end

	for _, child in workspace:GetChildren() do
		if child.Name == "Arena" or child.Name == "Lobby" then
			continue
		end

		if child:IsA("SpawnLocation") then
			child:Destroy()
		elseif child:IsA("BasePart") and (child.Name == "Baseplate" or child.Size.X >= 400) then
			child:Destroy()
		end
	end
end

--------------------------------------------------------------------------------
-- Arena
--------------------------------------------------------------------------------

local function buildFloor(folder: Folder)
	local floor = makePart(
		"ArenaFloor",
		Vector3.new(4, ARENA.RADIUS * 2, ARENA.RADIUS * 2),
		CFrame.new(ARENA.CENTER) * CFrame.Angles(0, 0, math.rad(90)),
		folder
	)
	floor.Color = Color3.fromRGB(72, 76, 88)
	floor.Material = Enum.Material.Slate

	local shape = Instance.new("SpecialMesh")
	shape.MeshType = Enum.MeshType.Cylinder
	shape.Parent = floor

	-- Scoring rings, drawn as flat discs stacked a hair above the floor.
	-- Smallest last so it sits on top of the larger one.
	for index = #RINGS, 1, -1 do
		local ring = RINGS[index]
		local disc = makePart(
			`TimeRing{ring.multiplier}x`,
			Vector3.new(0.4, ring.radius * 2, ring.radius * 2),
			CFrame.new(ARENA.CENTER + Vector3.new(0, 2 + (#RINGS - index) * 0.08, 0))
				* CFrame.Angles(0, 0, math.rad(90)),
			folder
		)
		disc.Color = ring.color
		disc.Material = Enum.Material.Neon
		disc.Transparency = 0.45
		disc.CanCollide = false

		local discShape = Instance.new("SpecialMesh")
		discShape.MeshType = Enum.MeshType.Cylinder
		discShape.Parent = disc
	end
end

-- A lattice hemisphere: curved ribs running pole-to-rim, plus horizontal
-- rings. Roblox has no hollow-dome primitive, so the shape is approximated
-- with straight segments — enough of them and it reads as a dome.
local function buildDome(folder: Folder)
	local radius = ARENA.RADIUS
	local base = ARENA.CENTER + Vector3.new(0, 2, 0)

	local function pointOn(ribAngle: number, climb: number): Vector3
		return base
			+ Vector3.new(
				math.cos(ribAngle) * math.cos(climb) * radius,
				math.sin(climb) * radius,
				math.sin(ribAngle) * math.cos(climb) * radius
			)
	end

	-- Ribs: meridians from the rim up to the apex.
	for rib = 1, ARENA.DOME_RIBS do
		local ribAngle = (rib - 1) / ARENA.DOME_RIBS * math.pi * 2

		for segment = 0, ARENA.DOME_SEGMENTS - 1 do
			local from = pointOn(ribAngle, segment / ARENA.DOME_SEGMENTS * (math.pi / 2))
			local to = pointOn(ribAngle, (segment + 1) / ARENA.DOME_SEGMENTS * (math.pi / 2))
			local span = (to - from).Magnitude

			local beam = makePart(
				`DomeRib{rib}_{segment}`,
				Vector3.new(0.8, 0.8, span),
				CFrame.lookAt((from + to) / 2, to),
				folder
			)
			beam.Color = Color3.fromRGB(58, 62, 76)
			beam.Material = Enum.Material.Metal
			beam.CanCollide = false
		end
	end

	-- Glass shell: one panel per lattice cell, each a thin slab laid flat
	-- against the sphere. Roblox has no curved surface, so the dome is this
	-- many small flat faces; at 20x10 the seams read as panelling rather than
	-- as a mistake.
	for rib = 1, ARENA.DOME_RIBS do
		local a = (rib - 1) / ARENA.DOME_RIBS * math.pi * 2
		local b = rib / ARENA.DOME_RIBS * math.pi * 2

		for segment = 0, ARENA.DOME_SEGMENTS - 1 do
			local low = segment / ARENA.DOME_SEGMENTS * (math.pi / 2)
			local high = (segment + 1) / ARENA.DOME_SEGMENTS * (math.pi / 2)

			local corners = {
				pointOn(a, low),
				pointOn(b, low),
				pointOn(a, high),
				pointOn(b, high),
			}

			local center = (corners[1] + corners[2] + corners[3] + corners[4]) / 4
			local width = (corners[2] - corners[1]).Magnitude
			local height = (corners[3] - corners[1]).Magnitude
			local normal = (center - base).Unit

			local panel = makePart(
				`DomePanel{rib}_{segment}`,
				Vector3.new(width + 0.6, height + 0.6, 0.2),
				CFrame.lookAt(center, center + normal),
				folder
			)
			panel.Color = Color3.fromRGB(150, 190, 225)
			panel.Material = Enum.Material.Glass
			panel.Transparency = 0.78
			panel.Reflectance = 0.08
			-- Solid. The shell itself is the barrier, so there is no way out
			-- over the top either; the rim wall below only covers the seams
			-- where flat panels meet on a curve.
			panel.CanCollide = true
			panel.CastShadow = false
		end
	end

	-- Parallels: horizontal hoops tying the ribs together.
	for hoop = 1, ARENA.DOME_RINGS do
		local climb = hoop / (ARENA.DOME_RINGS + 1) * (math.pi / 2)
		local hoopRadius = math.cos(climb) * radius
		local height = math.sin(climb) * radius
		local steps = ARENA.DOME_RIBS * 2

		for step = 1, steps do
			local a = (step - 1) / steps * math.pi * 2
			local b = step / steps * math.pi * 2
			local from = base
				+ Vector3.new(math.cos(a) * hoopRadius, height, math.sin(a) * hoopRadius)
			local to = base
				+ Vector3.new(math.cos(b) * hoopRadius, height, math.sin(b) * hoopRadius)

			local beam = makePart(
				`DomeHoop{hoop}_{step}`,
				Vector3.new(0.5, 0.5, (to - from).Magnitude + 0.2),
				CFrame.lookAt((from + to) / 2, to),
				folder
			)
			beam.Color = Color3.fromRGB(96, 104, 125)
			beam.Material = Enum.Material.Metal
			beam.CanCollide = false
		end
	end
end

-- The glass shell is solid, but flat panels on a curve leave hairline seams
-- near the floor where a fast-moving character could squeeze through. This
-- invisible wall closes the bottom of the dome so that cannot happen.
local function buildContainment(folder: Folder)
	local radius = ARENA.RADIUS
	local segments = 24

	for step = 1, segments do
		local a = (step - 1) / segments * math.pi * 2
		local b = step / segments * math.pi * 2
		local from = ARENA.CENTER + Vector3.new(math.cos(a) * radius, 0, math.sin(a) * radius)
		local to = ARENA.CENTER + Vector3.new(math.cos(b) * radius, 0, math.sin(b) * radius)

		-- Tall enough to reach the dome shell, so the lattice is decoration
		-- and this is what actually keeps everyone inside.
		local height = radius
		local wall = makePart(
			`ArenaWall{step}`,
			Vector3.new(1, height, (to - from).Magnitude + 1),
			CFrame.lookAt(
				(from + to) / 2 + Vector3.new(0, height / 2, 0),
				to + Vector3.new(0, height / 2, 0)
			),
			folder
		)
		wall.Transparency = 1
	end
end

-- One spawn pad at the dead centre of the dome. Roblox's own respawn uses it,
-- so every life starts in the middle -- which is also the 3x time ring.
local function buildSpawn(folder: Folder)
	local pad = makePart(
		"SpawnPad",
		Vector3.new(0.3, 16, 16),
		CFrame.new(ARENA.CENTER + Vector3.new(0, 2.3, 0)) * CFrame.Angles(0, 0, math.rad(90)),
		folder
	)
	pad.Color = Color3.fromRGB(120, 205, 255)
	pad.Material = Enum.Material.Neon
	pad.Transparency = 0.35
	pad.CanCollide = false

	local padShape = Instance.new("SpecialMesh")
	padShape.MeshType = Enum.MeshType.Cylinder
	padShape.Parent = pad

	local glow = Instance.new("PointLight")
	glow.Color = Color3.fromRGB(120, 200, 255)
	glow.Brightness = 2
	glow.Range = 24
	glow.Parent = pad

	local spawnLocation = Instance.new("SpawnLocation")
	spawnLocation.Name = "ArenaSpawnLocation"
	spawnLocation.Size = Vector3.new(14, 0.4, 14)
	spawnLocation.CFrame = CFrame.new(ARENA.CENTER + Vector3.new(0, 3, 0))
	spawnLocation.Anchored = true
	spawnLocation.Transparency = 1
	spawnLocation.CanCollide = false
	-- Neutral so it is not tied to a team. Duration 0 because spawn protection
	-- is handled by SwordService, which also drops it when you attack.
	spawnLocation.Duration = 0
	spawnLocation.Neutral = true
	spawnLocation.Parent = folder

	arenaSpawn = spawnLocation
end

local function buildArena(): Folder
	local folder = Instance.new("Folder")
	folder.Name = "Arena"

	buildFloor(folder)
	buildDome(folder)
	buildContainment(folder)
	buildSpawn(folder)

	folder.Parent = workspace
	return folder
end

-- Where a life should begin: the middle of the dome, with a little scatter so
-- two people respawning together do not land inside each other.
function ArenaService.spawnCFrame(): CFrame
	local scatter = Vector3.new(math.random(-6, 6), 0, math.random(-6, 6))
	return CFrame.new(ARENA.CENTER + Vector3.new(0, 5, 0) + scatter)
end

-- Horizontal distance from the arena centre, used for the scoring rings.
function ArenaService.distanceFromCenter(position: Vector3): number
	local flat = Vector3.new(position.X - ARENA.CENTER.X, 0, position.Z - ARENA.CENTER.Z)
	return flat.Magnitude
end

-- Pointing RespawnLocation at the arena pad means Roblox places the character
-- there to begin with. The position check afterwards is only a backstop for
-- the case where the pad is somehow missing; normally it never fires, which
-- is the point -- being moved after spawning is what looked like a fling.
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
		for _, name in { "Lobby", "Arena" } do
			local existing = workspace:FindFirstChild(name)
			if existing then
				existing:Destroy()
			end
		end

		clearDefaultScene()
		buildArena()
	else
		-- A custom arena must supply its own SpawnLocation.
		workspace:WaitForChild("Arena")
	end
end

return ArenaService
