--!strict
-- Builds the lobby and the domed fighting arena, and moves players between
-- them.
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
local LOBBY = Config.LOBBY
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
-- Lobby
--------------------------------------------------------------------------------

-- Roblox's own Baseplate is reused as the lobby floor rather than generating a
-- second platform next to it. It ships at 512x512, which is far too big for a
-- waiting area, so it gets shrunk to Config.LOBBY.BASEPLATE_SIZE.
local function shapeBaseplate()
	local baseplate = workspace:FindFirstChild("Baseplate")
	if baseplate and baseplate:IsA("BasePart") then
		baseplate.Size = LOBBY.BASEPLATE_SIZE
		baseplate.Position = LOBBY.CENTER - Vector3.new(0, LOBBY.BASEPLATE_SIZE.Y / 2, 0)
		baseplate.Anchored = true
	end
end

-- A raised plinth with a glowing rim, rather than a flat blue square. Players
-- respawn here, which is what turns an eliminated fighter into a spectator.
local function buildLobby(): Folder
	local folder = Instance.new("Folder")
	folder.Name = "Lobby"

	-- A round plinth. A Cylinder SpecialMesh runs along the part's X axis, so
	-- the part is sized (thickness, diameter, diameter) and rolled 90 degrees
	-- about Z to stand its flat face up. Same trick as the arena floor.
	local plinth = makePart(
		"SpawnPlinth",
		Vector3.new(2, 26, 26),
		CFrame.new(LOBBY.CENTER + Vector3.new(0, 1, 0)) * CFrame.Angles(0, 0, math.rad(90)),
		folder
	)
	plinth.Color = Color3.fromRGB(42, 46, 58)
	plinth.Material = Enum.Material.Slate

	local plinthShape = Instance.new("SpecialMesh")
	plinthShape.MeshType = Enum.MeshType.Cylinder
	plinthShape.Parent = plinth

	-- Thin glowing disc sitting just proud of the plinth's top face.
	local inlay = makePart(
		"SpawnInlay",
		Vector3.new(0.2, 20, 20),
		CFrame.new(LOBBY.CENTER + Vector3.new(0, 2.1, 0)) * CFrame.Angles(0, 0, math.rad(90)),
		folder
	)
	inlay.Color = Color3.fromRGB(80, 190, 255)
	inlay.Material = Enum.Material.Neon
	inlay.CanCollide = false

	local inlayShape = Instance.new("SpecialMesh")
	inlayShape.MeshType = Enum.MeshType.Cylinder
	inlayShape.Parent = inlay

	local glow = Instance.new("PointLight")
	glow.Color = Color3.fromRGB(90, 180, 255)
	glow.Brightness = 2
	glow.Range = 26
	glow.Parent = inlay

	local spawnLocation = Instance.new("SpawnLocation")
	spawnLocation.Name = "LobbySpawn"
	spawnLocation.Size = Vector3.new(12, 0.4, 12)
	spawnLocation.CFrame = CFrame.new(LOBBY.CENTER + Vector3.new(0, 2.3, 0))
	spawnLocation.Anchored = true
	spawnLocation.Transparency = 1
	spawnLocation.CanCollide = false
	-- Duration 0 means no forcefield, so spawn protection never follows a
	-- player into the arena.
	spawnLocation.Duration = 0
	spawnLocation.Parent = folder

	folder.Parent = workspace
	return folder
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

function ArenaService.teleportToLobby(player: Player)
	local rig = Character.rig(player.Character)
	if not rig then
		return
	end

	local jitter = Vector3.new(math.random(-8, 8), 5, math.random(-8, 8))
	rig.character:PivotTo(CFrame.new(LOBBY.CENTER + jitter))
	rig.root.AssemblyLinearVelocity = Vector3.zero
end

function ArenaService.teleportAllToLobby()
	for _, player in Players:GetPlayers() do
		ArenaService.teleportToLobby(player)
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

		shapeBaseplate()
		buildLobby()
		arena = buildArena()
	else
		arena = workspace:WaitForChild("Arena")
	end

	collectSpawns(arena)
end

return ArenaService
