--!strict
-- "Time" is both the score and the currency: one point for every second you
-- spend alive out on the snow -- doubled or tripled inside a time zone -- and
-- spent on unlocking swords. The safe plaza pays nothing, so leaving it is the
-- price of earning.
--
-- This system owns the balance. SwordService asks it to spend, and never
-- writes a total itself, so there is exactly one place where time can be
-- created or destroyed.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Character = require(Shared:WaitForChild("Util"):WaitForChild("Character"))

local ArenaService = require(script.Parent:WaitForChild("ArenaService"))
local StatsService = require(script.Parent:WaitForChild("StatsService"))
local ZoneService = require(script.Parent:WaitForChild("ZoneService"))

local TIME = Config.TIME

local TimeService = {}

local totals: { [Player]: number } = {}

-- Set by whoever wants telling when a player's numbers move, so the HUD can be
-- pushed without this system knowing what a HUD is.
local listeners: { (Player) -> () } = {}

local function notify(player: Player)
	for _, listener in listeners do
		task.spawn(listener, player)
	end
end

--------------------------------------------------------------------------------
-- Public API
--------------------------------------------------------------------------------

function TimeService.onChanged(listener: (Player) -> ())
	table.insert(listeners, listener)
end

function TimeService.totalFor(player: Player): number
	return totals[player] or 0
end

-- What a second of being alive is worth right now: nothing on the plaza or
-- outside the dome, 1 on the open snow, and the zone's multiplier inside a
-- time zone.
function TimeService.multiplierFor(player: Player): number
	local rig = Character.rig(player.Character)
	if not rig then
		return 0
	end

	local position = rig.root.Position
	if ArenaService.isSafe(position) or not ArenaService.isInArena(position) then
		return 0
	end
	return ZoneService.multiplierAt(position)
end

-- Adds time outright. Used by owner commands; everything else earns it.
function TimeService.grant(player: Player, amount: number)
	if amount <= 0 then
		return
	end
	local total = (totals[player] or 0) + amount
	totals[player] = total
	StatsService.setTime(player, total)
	notify(player)
end

-- Sets a balance outright. Used by owner commands.
function TimeService.setTotal(player: Player, amount: number)
	local total = math.max(0, amount)
	totals[player] = total
	StatsService.setTime(player, total)
	notify(player)
end

-- Deducts `amount` and returns true, or returns false and changes nothing.
-- The caller must treat false as "the purchase did not happen".
function TimeService.trySpend(player: Player, amount: number): boolean
	if amount <= 0 then
		return true
	end

	local balance = totals[player] or 0
	if balance < amount then
		return false
	end

	totals[player] = balance - amount
	StatsService.setTime(player, balance - amount)
	notify(player)
	return true
end

--------------------------------------------------------------------------------
-- Earning
--------------------------------------------------------------------------------

local function tick()
	for _, player in Players:GetPlayers() do
		if not Character.isAlive(player.Character) then
			continue
		end

		local earned = TIME.PER_SECOND * TimeService.multiplierFor(player)
		if earned > 0 then
			local total = (totals[player] or 0) + earned
			totals[player] = total
			StatsService.setTime(player, total)
		end
	end

	for _, player in Players:GetPlayers() do
		notify(player)
	end
end

local function watch(player: Player)
	totals[player] = totals[player] or 0
end

function TimeService.init()
	for _, player in Players:GetPlayers() do
		watch(player)
	end
	Players.PlayerAdded:Connect(watch)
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
