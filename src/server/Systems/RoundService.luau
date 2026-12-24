--!strict
-- The match loop: intermission in the lobby, then a last-one-standing fight in
-- the arena, then a short winner banner, forever.
--
-- This is the only system that decides who is armed and where people stand, so
-- it is the one place to change if you want teams, rounds-best-of-3, or a
-- different victory condition.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local Types = require(Shared:WaitForChild("Types"))
local Character = require(Shared:WaitForChild("Util"):WaitForChild("Character"))

local ArenaService = require(script.Parent:WaitForChild("ArenaService"))
local StatsService = require(script.Parent:WaitForChild("StatsService"))
local SwordService = require(script.Parent:WaitForChild("SwordService"))

local ROUND = Config.ROUND

local RoundService = {}

local roundState: RemoteEvent

local snapshot: Types.RoundSnapshot = {
	phase = "Waiting",
	timeLeft = 0,
	alive = 0,
	winner = nil,
}

--------------------------------------------------------------------------------
-- State broadcasting
--------------------------------------------------------------------------------

local function publish(phase: Types.RoundPhase, timeLeft: number, alive: number)
	snapshot = {
		phase = phase,
		timeLeft = math.max(0, math.floor(timeLeft + 0.5)),
		alive = alive,
		winner = snapshot.winner,
	}
	roundState:FireAllClients(snapshot)
end

local function setWinner(name: string?)
	snapshot = {
		phase = snapshot.phase,
		timeLeft = snapshot.timeLeft,
		alive = snapshot.alive,
		winner = name,
	}
end

--------------------------------------------------------------------------------
-- Phases
--------------------------------------------------------------------------------

local function eligiblePlayers(): { Player }
	local list: { Player } = {}
	for _, player in Players:GetPlayers() do
		if Character.isAlive(player.Character) then
			table.insert(list, player)
		end
	end
	return list
end

-- Holds in the lobby until enough people are present. With MIN_PLAYERS at 1
-- this returns as soon as anyone is in the server, so the "waiting" phase is
-- only ever seen by an empty server.
local function waitForPlayers()
	while #Players:GetPlayers() < ROUND.MIN_PLAYERS do
		publish("Waiting", 0, #Players:GetPlayers())
		task.wait(1)
	end
end

-- Counts down in the lobby. Returns false if players left and we dropped below
-- the minimum, so the caller can go back to waiting.
local function runIntermission(): boolean
	for remaining = ROUND.INTERMISSION, 1, -1 do
		if #Players:GetPlayers() < ROUND.MIN_PLAYERS then
			return false
		end
		publish("Intermission", remaining, #Players:GetPlayers())
		task.wait(1)
	end
	return true
end

local function runMatch()
	local participants = eligiblePlayers()
	if #participants < ROUND.MIN_PLAYERS then
		return
	end

	local eliminated: { [Player]: true } = {}
	local connections: { RBXScriptConnection } = {}

	local function countAlive(): number
		local count = 0
		for _, player in participants do
			if not eliminated[player] and player.Parent and Character.isAlive(player.Character) then
				count += 1
			end
		end
		return count
	end

	-- A player who dies or leaves is out for the rest of the match. They
	-- respawn at the lobby spawn, which is what turns them into a spectator.
	for _, player in participants do
		local rig = Character.rig(player.Character)
		if rig then
			table.insert(
				connections,
				rig.humanoid.Died:Connect(function()
					eliminated[player] = true
					SwordService.removeSword(player)
				end)
			)
		end
	end

	table.insert(
		connections,
		Players.PlayerRemoving:Connect(function(player)
			eliminated[player] = true
		end)
	)

	setWinner(nil)
	ArenaService.teleportToArena(participants)
	for _, player in participants do
		SwordService.giveSword(player)
	end

	SwordService.setCombatEnabled(true)

	local deadline = os.clock() + ROUND.MATCH_LENGTH
	local alive = countAlive()

	-- With a single fighter there is nobody to outlast, so the match runs the
	-- full clock and ends only if they die. Checking `alive <= 1` here would
	-- end a solo match on the first tick.
	local solo = #participants < 2

	while os.clock() < deadline do
		alive = countAlive()
		if alive == 0 or (not solo and alive <= 1) then
			break
		end
		publish("Match", deadline - os.clock(), alive)
		task.wait(1)
	end

	SwordService.setCombatEnabled(false)
	for _, connection in connections do
		connection:Disconnect()
	end

	-- Work out the winner. One survivor takes it; if the clock ran out with
	-- several people standing, nobody wins. Change this block for a different
	-- tiebreak (most kills, highest health, sudden death).
	local survivors: { Player } = {}
	for _, player in participants do
		if not eliminated[player] and player.Parent and Character.isAlive(player.Character) then
			table.insert(survivors, player)
		end
	end

	if #survivors == 1 then
		local winner = survivors[1]
		StatsService.addWin(winner)
		setWinner(winner.DisplayName)
	else
		setWinner(nil)
	end

	for _, player in Players:GetPlayers() do
		SwordService.removeSword(player)
	end

	for remaining = ROUND.POST_MATCH, 1, -1 do
		publish("PostMatch", remaining, #survivors)
		task.wait(1)
	end

	ArenaService.teleportAllToSpawn()
	setWinner(nil)
end

--------------------------------------------------------------------------------
-- Lifecycle
--------------------------------------------------------------------------------

function RoundService.init()
	roundState = Remotes.get("RoundState")
end

function RoundService.start()
	-- Catch late joiners up with the current phase.
	Players.PlayerAdded:Connect(function(player)
		roundState:FireClient(player, snapshot)
	end)

	while true do
		waitForPlayers()

		if runIntermission() then
			runMatch()
		end

		task.wait(1)
	end
end

return RoundService
