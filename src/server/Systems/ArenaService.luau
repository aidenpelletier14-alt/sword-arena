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

local spawnPoints: { CFrame } = {}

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

-- The lattice is decorative and non-colliding, so an invisible wall around the
-- rim is what actually keeps fighters inside.
local function buildContainment(folder: Folder)
	local radius = ARENA.RADIUS
	local segments = 24

	for step = 1, segments do
		local a = (step - 1) / segments * math.pi * 2
		local b = step / segments * math.pi * 2
		local from = ARENA.CENTER + Vector3.new(math.cos(a) * radius, 0, math.sin(a) * radius)
		local to = ARENA.CENTER + Vector3.new(math.cos(b) * radius, 0, math.sin(b) * radius)

		local wall = makePart(
			`ArenaWall{step}`,
			Vector3.new(1, 18, (to - from).Magnitude + 1),
			CFrame.lookAt((from + to) / 2 + Vector3.new(0, 9, 0), to + Vector3.new(0, 9, 0)),
			folder
		)
		wall.Transparency = 1
	end
end

local function buildSpawns(folder: Folder)
	-- One real SpawnLocation at the centre so Roblox's own respawn puts people
	-- back inside the dome. Invisible, because the markers below are the thing
	-- players should actually look at.
	local spawnLocation = Instance.new("SpawnLocation")
	spawnLocation.Name = "ArenaSpawnLocation"
	spawnLocation.Size = Vector3.new(12, 0.4, 12)
	spawnLocation.CFrame = CFrame.new(ARENA.CENTER + Vector3.new(0, 3, 0))
	spawnLocation.Anchored = true
	spawnLocation.Transparency = 1
	spawnLocation.CanCollide = false
	-- Duration 0 means no forcefield, so spawn protection never lingers into a
	-- fight. Neutral so it is not tied to a team.
	spawnLocation.Duration = 0
	spawnLocation.Neutral = true
	spawnLocation.Parent = folder

	for index = 1, ARENA.SPAWN_COUNT do
		local angle = (index - 1) / ARENA.SPAWN_COUNT * math.pi * 2
		local offset = Vector3.new(math.cos(angle), 0, math.sin(angle)) * (ARENA.RADIUS * 0.78)
		local position = ARENA.CENTER + offset + Vector3.new(0, 4, 0)

		local marker = makePart(
			"ArenaSpawn",
			Vector3.new(4, 0.2, 4),
			CFrame.lookAt(position, Vector3.new(ARENA.CENTER.X, position.Y, ARENA.CENTER.Z)),
			folder
		)
		marker.Color = Color3.fromRGB(120, 200, 255)
		marker.Material = Enum.Material.Neon
		marker.Transparency = 0.5
		marker.CanCollide = false
	end
end

local function buildArena(): Folder
	local folder = Instance.new("Folder")
	folder.Name = "Arena"

	buildFloor(folder)
	buildDome(folder)
	buildContainment(folder)
	buildSpawns(folder)

	folder.Parent = workspace
	return folder
end

--------------------------------------------------------------------------------
-- Movement
--------------------------------------------------------------------------------

local function collectSpawns(root: Instance)
	table.clear(spawnPoints)

	for _, descendant in root:GetDescendants() do
		if descendant:IsA("BasePart") and descendant.Name == "ArenaSpawn" then
			-- Lift the spawn so the rig's feet clear the marker.
			table.insert(spawnPoints, descendant.CFrame + Vector3.new(0, 3, 0))
		end
	end

	if #spawnPoints == 0 then
		warn("[ArenaService] no parts named ArenaSpawn found; falling back to arena centre")
		table.insert(spawnPoints, CFrame.new(ARENA.CENTER + Vector3.new(0, 5, 0)))
	end
end

-- Spreads players across the spawn ring, starting at a random offset so the
-- same two people don't always begin next to each other.
function ArenaService.teleportToArena(players: { Player })
	local offset = math.random(0, math.max(#spawnPoints - 1, 0))

	for index, player in players do
		local rig = Character.rig(player.Character)
		if not rig then
			continue
		end

		local point = spawnPoints[((index + offset - 1) % #spawnPoints) + 1]
		rig.character:PivotTo(point)
		rig.root.AssemblyLinearVelocity = Vector3.zero
	end
end

-- Between matches everyone is placed back on the spawn ring, since there is
-- nowhere else to be.
function ArenaService.teleportToSpawn(player: Player)
	local rig = Character.rig(player.Character)
	if not rig then
		return
	end

	local point = spawnPoints[math.random(1, #spawnPoints)]
	rig.character:PivotTo(point)
	rig.root.AssemblyLinearVelocity = Vector3.zero
end

function ArenaService.teleportAllToSpawn()
	for _, player in Players:GetPlayers() do
		ArenaService.teleportToSpawn(player)
	end
end

-- Horizontal distance from the arena centre, used for the scoring rings.
function ArenaService.distanceFromCenter(position: Vector3): number
	local flat = Vector3.new(position.X - ARENA.CENTER.X, 0, position.Z - ARENA.CENTER.Z)
	return flat.Magnitude
end

function ArenaService.init()
	local arena: Instance

	if ARENA.GENERATE_PLACEHOLDER then
		for _, name in { "Lobby", "Arena" } do
			local existing = workspace:FindFirstChild(name)
			if existing then
				existing:Destroy()
			end
		end

		clearDefaultScene()
		arena = buildArena()
	else
		arena = workspace:WaitForChild("Arena")
	end

	collectSpawns(arena)
end

return ArenaService
