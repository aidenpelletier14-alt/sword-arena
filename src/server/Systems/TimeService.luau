--!strict
-- "Time" is the score: one point per second you stay alive in the arena,
-- multiplied by the ring you are standing in.
--
-- Earning is gated on holding a sword inside the dome, rather than on a flag
-- set by RoundService. That keeps this system self-contained and still gets
-- every case right: swords only exist while a match is running, and a player
-- who is eliminated has theirs taken away, so neither someone waiting between
-- matches nor a dead spectator can farm time by standing around.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local Types = require(Shared:WaitForChild("Types"))
local Character = require(Shared:WaitForChild("Util"):WaitForChild("Character"))

local ArenaService = require(script.Parent:WaitForChild("ArenaService"))
local StatsService = require(script.Parent:WaitForChild("StatsService"))

local TIME = Config.TIME
local ARENA = Config.ARENA

-- How far above or below the arena floor still counts as "in the arena".
local VERTICAL_TOLERANCE = 60

local TimeService = {}

local totals: { [Player]: number } = {}
local timeUpdate: RemoteEvent

-- Innermost matching ring wins, so Config orders them smallest-first.
local function multiplierAt(position: Vector3): number
	local distance = ArenaService.distanceFromCenter(position)

	for _, ring in TIME.RINGS do
		if distance <= ring.radius then
			return ring.multiplier
		end
	end

	return 1
end

local function inArena(position: Vector3): boolean
	if math.abs(position.Y - ARENA.CENTER.Y) > VERTICAL_TOLERANCE then
		return false
	end
	return ArenaService.distanceFromCenter(position) <= ARENA.RADIUS
end

function TimeService.totalFor(player: Player): number
	return totals[player] or 0
end

local function tick()
	for _, player in Players:GetPlayers() do
		local rig = Character.rig(player.Character)
		if not rig then
			continue
		end

		-- Armed means "in the fight". See the note at the top of the file.
		if not rig.character:FindFirstChild("Sword") then
			continue
		end

		local position = rig.root.Position
		if not inArena(position) then
			continue
		end

		local multiplier = multiplierAt(position)
		local earned = TIME.PER_SECOND * multiplier
		local total = (totals[player] or 0) + earned
		totals[player] = total

		StatsService.setTime(player, total)

		local snapshot: Types.TimeSnapshot = {
			total = total,
			multiplier = multiplier,
		}
		timeUpdate:FireClient(player, snapshot)
	end
end

function TimeService.init()
	timeUpdate = Remotes.get("TimeUpdate")
end

function TimeService.start()
	Players.PlayerRemoving:Connect(function(player)
		totals[player] = nil
	end)

	while true do
		task.wait(1)

		-- The closure is annotated `string?` so pcall's second return value
		-- has a type. pcall on a function that returns nothing gives back
		-- only a boolean, leaving no message to log.
		local ok, err = pcall(function(): string?
			tick()
			return nil
		end)

		if not ok then
			warn(`[SwordArena] TimeService tick failed: {err}`)
		end
	end
end

return TimeService
