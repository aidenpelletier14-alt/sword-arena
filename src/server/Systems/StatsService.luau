--!strict
-- Session-only leaderstats. Nothing is written to a DataStore, so these reset
-- when a player leaves. If you later want them to persist, this is the single
-- file that has to learn about saving.

local Players = game:GetService("Players")

local StatsService = {}

local function statsFor(player: Player): Folder?
	local folder = player:FindFirstChild("leaderstats")
	if folder and folder:IsA("Folder") then
		return folder
	end
	return nil
end

local function bump(player: Player, statName: string, amount: number)
	local folder = statsFor(player)
	if not folder then
		return
	end

	local stat = folder:FindFirstChild(statName)
	if stat and stat:IsA("IntValue") then
		stat.Value += amount
	end
end

function StatsService.addKill(player: Player)
	bump(player, "Kills", 1)
end

function StatsService.addWin(player: Player)
	bump(player, "Wins", 1)
end

-- Time is a running total owned by TimeService, so it is set rather than
-- incremented; this just mirrors it onto the leaderboard.
function StatsService.setTime(player: Player, value: number)
	local folder = statsFor(player)
	if not folder then
		return
	end

	local stat = folder:FindFirstChild("Time")
	if stat and stat:IsA("IntValue") then
		stat.Value = math.floor(value)
	end
end

local function setup(player: Player)
	if statsFor(player) then
		return
	end

	local folder = Instance.new("Folder")
	folder.Name = "leaderstats"

	local kills = Instance.new("IntValue")
	kills.Name = "Kills"
	kills.Parent = folder

	local wins = Instance.new("IntValue")
	wins.Name = "Wins"
	wins.Parent = folder

	local timeStat = Instance.new("IntValue")
	timeStat.Name = "Time"
	timeStat.Parent = folder

	folder.Parent = player
end

function StatsService.init()
	for _, player in Players:GetPlayers() do
		setup(player)
	end
	Players.PlayerAdded:Connect(setup)
end

return StatsService
