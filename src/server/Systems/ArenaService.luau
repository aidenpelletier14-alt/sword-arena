--!strict
-- Builds the lobby and the fighting arena, and moves players between them.
--
-- Both are generated from code so the place is playable the moment Rojo syncs,
-- with no map to build first. Set Config.ARENA.GENERATE_PLACEHOLDER to false
-- once you have your own arena model; everything else keeps working as long as
-- the model contains parts named "ArenaSpawn".

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Character = require(Shared:WaitForChild("Util"):WaitForChild("Character"))

local ARENA = Config.ARENA
local LOBBY = Config.LOBBY

local ArenaService = {}

local spawnPoints: { CFrame } = {}

local function makePart(
	name: string,
	size: Vector3,
	cframe: CFrame,
	color: Color3,
	parent: Instance
): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.CFrame = cframe
	part.Color = color
	part.Anchored = true
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Material = Enum.Material.Slate
	part.Parent = parent
	return part
end

local function buildLobby(): Folder
	local folder = Instance.new("Folder")
	folder.Name = "Lobby"

	makePart("LobbyFloor", LOBBY.SIZE, CFrame.new(LOBBY.CENTER), Color3.fromRGB(70, 80, 95), folder)

	-- Spawning here is what makes eliminated players become spectators: they
	-- respawn in the lobby, far below the arena.
	local spawnLocation = Instance.new("SpawnLocation")
	spawnLocation.Name = "LobbySpawn"
	spawnLocation.Size = Vector3.new(12, 1, 12)
	spawnLocation.CFrame = CFrame.new(LOBBY.CENTER + Vector3.new(0, 1, 0))
	spawnLocation.Anchored = true
	spawnLocation.Color = Color3.fromRGB(95, 140, 200)
	spawnLocation.Material = Enum.Material.Neon
	spawnLocation.Duration = 0
	spawnLocation.Parent = folder

	folder.Parent = workspace
	return folder
end

local function buildArena(): Folder
	local folder = Instance.new("Folder")
	folder.Name = "Arena"

	makePart(
		"ArenaFloor",
		Vector3.new(ARENA.RADIUS * 2, 2, ARENA.RADIUS * 2),
		CFrame.new(ARENA.CENTER),
		Color3.fromRGB(105, 100, 95),
		folder
	)

	-- Low walls so fights stay in the middle instead of everyone falling off.
	local wallHeight = 8
	local half = ARENA.RADIUS
	local walls = {
		{ Vector3.new(half * 2, wallHeight, 2), Vector3.new(0, wallHeight / 2, -half) },
		{ Vector3.new(half * 2, wallHeight, 2), Vector3.new(0, wallHeight / 2, half) },
		{ Vector3.new(2, wallHeight, half * 2), Vector3.new(-half, wallHeight / 2, 0) },
		{ Vector3.new(2, wallHeight, half * 2), Vector3.new(half, wallHeight / 2, 0) },
	}

	for index, wall in walls do
		local part = makePart(
			`ArenaWall{index}`,
			wall[1],
			CFrame.new(ARENA.CENTER + wall[2] + Vector3.new(0, 1, 0)),
			Color3.fromRGB(60, 58, 56),
			folder
		)
		part.Material = Enum.Material.Concrete
	end

	-- Spawn markers around a circle, evenly spaced and facing the centre.
	for index = 1, ARENA.SPAWN_COUNT do
		local angle = (index - 1) / ARENA.SPAWN_COUNT * math.pi * 2
		local offset = Vector3.new(math.cos(angle), 0, math.sin(angle)) * (ARENA.RADIUS * 0.75)
		local position = ARENA.CENTER + offset + Vector3.new(0, 4, 0)

		local marker = makePart(
			"ArenaSpawn",
			Vector3.new(4, 0.2, 4),
			CFrame.lookAt(position, Vector3.new(ARENA.CENTER.X, position.Y, ARENA.CENTER.Z)),
			Color3.fromRGB(200, 70, 70),
			folder
		)
		marker.Material = Enum.Material.Neon
		marker.Transparency = 0.6
		marker.CanCollide = false
	end

	folder.Parent = workspace
	return folder
end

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

	local jitter = Vector3.new(math.random(-8, 8), 4, math.random(-8, 8))
	rig.character:PivotTo(CFrame.new(LOBBY.CENTER + jitter))
	rig.root.AssemblyLinearVelocity = Vector3.zero
end

function ArenaService.teleportAllToLobby()
	for _, player in Players:GetPlayers() do
		ArenaService.teleportToLobby(player)
	end
end

function ArenaService.init()
	local arena: Instance

	if ARENA.GENERATE_PLACEHOLDER then
		local existingLobby = workspace:FindFirstChild("Lobby")
		if existingLobby then
			existingLobby:Destroy()
		end
		local existingArena = workspace:FindFirstChild("Arena")
		if existingArena then
			existingArena:Destroy()
		end

		buildLobby()
		arena = buildArena()
	else
		arena = workspace:WaitForChild("Arena")
	end

	collectSpawns(arena)
end

return ArenaService
