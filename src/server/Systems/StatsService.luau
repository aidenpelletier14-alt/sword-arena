--!strict
-- The player list's columns: Kills, Time (carried) and Bank.
--
-- Kills are counted here, in a table, and only mirrored onto the IntValue.
-- DataService saves the count, and a count read back off a leaderstats value
-- would be 0 if the save happened before the folder existed. Time and Bank
-- belong to TimeService, which sets them.

local Players = game:GetService("Players")

local StatsService = {}

local kills: { [Player]: number } = {}

local function statsFor(player: Player): Folder?
	local folder = player:FindFirstChild("leaderstats")
	if folder and folder:IsA("Folder") then
		return folder
	end
	return nil
end

local function mirror(player: Player, statName: string, value: number)
	local folder = statsFor(player)
	if not folder then
		return
	end

	local stat = folder:FindFirstChild(statName)
	if stat and stat:IsA("IntValue") then
		stat.Value = math.floor(value)
	end
end

function StatsService.addKill(player: Player)
	StatsService.addKills(player, 1)
end

-- Adds to the kill count. Used for each kill, and by DataService to add the
-- kills from a loaded save.
function StatsService.addKills(player: Player, amount: number)
	local total = (kills[player] or 0) + math.max(0, math.floor(amount))
	kills[player] = total
	mirror(player, "Kills", total)
end

function StatsService.killsFor(player: Player): number
	return kills[player] or 0
end

-- Time and Bank are running totals owned by TimeService, so they are set
-- rather than incremented; these just mirror them onto the player list.
function StatsService.setTime(player: Player, value: number)
	mirror(player, "Time", value)
end

function StatsService.setBank(player: Player, value: number)
	mirror(player, "Bank", value)
end

local function setup(player: Player)
	if statsFor(player) then
		return
	end

	local folder = Instance.new("Folder")
	folder.Name = "leaderstats"

	-- Created in the order the player list shows them.
	for _, statName in { "Kills", "Time", "Bank" } do
		local stat = Instance.new("IntValue")
		stat.Name = statName
		stat.Parent = folder
	end

	folder.Parent = player
	mirror(player, "Kills", kills[player] or 0)
end

function StatsService.init()
	for _, player in Players:GetPlayers() do
		setup(player)
	end
	Players.PlayerAdded:Connect(setup)

	-- Forgotten a little after leaving, so DataService can still read the
	-- count while saving.
	Players.PlayerRemoving:Connect(function(player)
		task.delay(10, function()
			kills[player] = nil
		end)
	end)
end

return StatsService
