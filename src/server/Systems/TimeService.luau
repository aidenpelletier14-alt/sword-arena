--!strict
-- "Time" is both the score and the currency: one point for every second you
-- are alive, multiplied by the band you are standing in out on the floor, and
-- spent on unlocking swords.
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

local TIME = Config.TIME
local ARENA = Config.ARENA

local TimeService = {}

local totals: { [Player]: number } = {}

-- Set by whoever wants telling when a player's numbers move, so the HUD can be
-- pushed without this system knowing what a HUD is.
local listeners: { (Player) -> () } = {}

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

-- Inside the dome, measured against the dome itself rather than a fixed
-- tolerance, so this keeps working whatever ARENA.RADIUS is set to.
local function inArena(position: Vector3): boolean
	if math.abs(position.Y - ARENA.CENTER.Y) > ARENA.RADIUS then
		return false
	end
	return ArenaService.distanceFromCenter(position) <= ARENA.RADIUS
end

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

-- 1x on the plaza or anywhere outside the dome; the band's multiplier out on
-- the floor.
function TimeService.multiplierFor(player: Player): number
	local rig = Character.rig(player.Character)
	if not rig then
		return 1
	end

	local position = rig.root.Position
	if not inArena(position) or ArenaService.isSafe(position) then
		return 1
	end
	return multiplierAt(position)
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

		local total = (totals[player] or 0) + TIME.PER_SECOND * TimeService.multiplierFor(player)
		totals[player] = total
		StatsService.setTime(player, total)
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
