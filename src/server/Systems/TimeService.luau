--!strict
-- "Time" is both the score and the currency: one point for every second you
-- spend alive out on the snow -- doubled or tripled inside a time zone -- and
-- spent on unlocking swords. The safe plaza pays nothing, so leaving it is the
-- price of earning.
--
-- A player has two balances. Carried time is what you spend, and you lose
-- all of it when you die: whoever killed you takes it, and if nobody did, it
-- is gone. Banked time is safe; the BANK tab moves time either way.
--
-- This system owns both balances. SwordService asks it to spend and to hand a
-- victim's time to their killer, BankService asks it to move time between the
-- two, and DataService loads and saves them; none of them writes a total
-- itself, so there is exactly one place where time can be created, moved or
-- destroyed.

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
local banks: { [Player]: number } = {}
-- Players whose save is still loading. They earn nothing and cannot bank
-- until it arrives, so nothing they do can be overwritten by the load.
local loading: { [Player]: boolean } = {}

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

-- Carried time.
function TimeService.totalFor(player: Player): number
	return totals[player] or 0
end

-- Banked time.
function TimeService.bankFor(player: Player): number
	return banks[player] or 0
end

-- Carried plus banked: what a player is worth, for the TOP TIME board.
function TimeService.wealthFor(player: Player): number
	return (totals[player] or 0) + (banks[player] or 0)
end

local function setCarried(player: Player, value: number)
	totals[player] = value
	StatsService.setTime(player, value)
end

local function setBanked(player: Player, value: number)
	banks[player] = value
	StatsService.setBank(player, value)
end

-- DataService marks a player as loading when they join and clears it once
-- their save has been applied (or, in Studio, once it gives up).
function TimeService.setLoading(player: Player, isLoading: boolean)
	if isLoading then
		loading[player] = true
	else
		loading[player] = nil
	end
end

function TimeService.isLoading(player: Player): boolean
	return loading[player] == true
end

-- Applies a loaded save. Added to whatever the player already has rather than
-- replacing it, so time granted or taken in a kill while the save was still
-- loading is kept.
function TimeService.load(player: Player, carried: number, banked: number)
	setCarried(player, (totals[player] or 0) + math.max(0, math.floor(carried)))
	setBanked(player, (banks[player] or 0) + math.max(0, math.floor(banked)))
	loading[player] = nil
	notify(player)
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
	setCarried(player, (totals[player] or 0) + amount)
	notify(player)
end

-- Sets a balance outright. Used by owner commands.
function TimeService.setTotal(player: Player, amount: number)
	setCarried(player, math.max(0, amount))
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

	setCarried(player, balance - amount)
	notify(player)
	return true
end

-- Moves whole seconds of carried time into the bank. Returns false, changing
-- nothing, if the player does not carry that much. Where the player is
-- standing is BankService's business, not this one's.
function TimeService.deposit(player: Player, amount: number): boolean
	local whole = math.floor(amount)
	local carried = math.floor(totals[player] or 0)
	if whole <= 0 or whole > carried then
		return false
	end
	setCarried(player, (totals[player] or 0) - whole)
	setBanked(player, (banks[player] or 0) + whole)
	notify(player)
	return true
end

-- Moves whole seconds of banked time back into the player's pocket.
function TimeService.withdraw(player: Player, amount: number): boolean
	local whole = math.floor(amount)
	local banked = math.floor(banks[player] or 0)
	if whole <= 0 or whole > banked then
		return false
	end
	setBanked(player, (banks[player] or 0) - whole)
	setCarried(player, (totals[player] or 0) + whole)
	notify(player)
	return true
end

-- A death with nobody to credit -- a reset, a fall: the carried time is
-- simply gone. Banked time is untouched. Returns how much was lost.
function TimeService.loseAll(player: Player): number
	local amount = math.floor(totals[player] or 0)
	if amount <= 0 then
		return 0
	end
	setCarried(player, 0)
	notify(player)
	return amount
end

-- A kill: the killer takes every second the victim was carrying. Banked time
-- is untouched. Returns how much changed hands.
function TimeService.takeAll(victim: Player, killer: Player): number
	local amount = math.floor(totals[victim] or 0)
	if amount <= 0 or victim == killer then
		return 0
	end
	setCarried(victim, 0)
	setCarried(killer, (totals[killer] or 0) + amount)
	notify(victim)
	notify(killer)
	return amount
end

--------------------------------------------------------------------------------
-- Earning
--------------------------------------------------------------------------------

local function tick()
	for _, player in Players:GetPlayers() do
		if loading[player] or not Character.isAlive(player.Character) then
			continue
		end

		local earned = TIME.PER_SECOND * TimeService.multiplierFor(player)
		if earned > 0 then
			setCarried(player, (totals[player] or 0) + earned)
		end
	end

	for _, player in Players:GetPlayers() do
		notify(player)
	end
end

local function watch(player: Player)
	totals[player] = totals[player] or 0
	banks[player] = banks[player] or 0
end

function TimeService.init()
	for _, player in Players:GetPlayers() do
		watch(player)
	end
	Players.PlayerAdded:Connect(watch)
end

function TimeService.start()
	-- Forgotten a little after leaving, not at once: DataService reads the
	-- balances in its own PlayerRemoving handler to save them, and the order
	-- handlers run in is not guaranteed.
	Players.PlayerRemoving:Connect(function(player)
		task.delay(10, function()
			totals[player] = nil
			banks[player] = nil
			loading[player] = nil
		end)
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
