--!strict
-- Saving and loading. Each player has one save (one DataStore key) holding
-- their carried time, banked time, kills, the swords they own and the one
-- they were holding.
--
-- The rules this follows, because lost progress is the fastest way to lose a
-- player:
--   * Every DataStore call is retried with growing waits.
--   * Every read-and-write is one UpdateAsync, never a Get then a Set.
--   * One server at a time owns a save. Loading writes this server's id into
--     the save as a lock; another server that finds a fresh lock does not
--     load, and asks the player to rejoin in a moment. Without that, quickly
--     hopping servers could copy time.
--   * A save that failed to load is never written over. In a live game the
--     player is asked to rejoin; in Studio they play on with saving off.
--   * Saves happen every minute, when a player leaves, and when the server
--     shuts down.
--
-- Gameplay systems never touch the DataStore. They keep the numbers; this
-- system reads them to save and hands them back on load.

local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))

local StatsService = require(script.Parent:WaitForChild("StatsService"))
local SwordService = require(script.Parent:WaitForChild("SwordService"))
local TimeService = require(script.Parent:WaitForChild("TimeService"))

local SAVE = Config.SAVE

-- Bump this, and add a step to `upgrade`, whenever the shape of a save
-- changes.
local VERSION = 1

local IS_STUDIO = RunService:IsStudio()
-- Studio servers have no JobId, so make one up.
local SERVER_ID = if game.JobId ~= "" then game.JobId else HttpService:GenerateGUID(false)

type Saved = {
	carried: number,
	bank: number,
	kills: number,
	owned: { string },
	equipped: string,
}

type Lock = { server: string, at: number }

type Profile = {
	player: Player,
	key: string,
	-- An autosave is in flight.
	saving: boolean,
	-- The final save has started; no more autosaves.
	released: boolean,
	nextSave: number,
}

type ClaimResult = "loaded" | "locked" | "failed"

local DataService = {}

local store: DataStore? = nil
-- Players whose save loaded. Only these are ever saved.
local profiles: { [Player]: Profile } = {}
local loadingNow: { [Player]: boolean } = {}
-- Final saves still running, counted per UserId, so a player who rejoins this
-- same server cannot load before their last visit has finished saving.
local finishing: { [number]: number } = {}
local finishingTotal = 0

--------------------------------------------------------------------------------
-- Helpers
--------------------------------------------------------------------------------

-- Runs `fn` up to `times` times, waiting 1, 2, 4... seconds between tries.
local function retry(times: number, label: string, fn: () -> ()): boolean
	local pause = 1
	for attempt = 1, times do
		-- Typed `string?` so pcall's second value has a type; pcall on a
		-- function that returns nothing gives back only a boolean.
		local ok, err = pcall(function(): string?
			fn()
			return nil
		end)
		if ok then
			return true
		end
		warn(`[SwordArena] {label} failed (try {attempt} of {times}): {err}`)
		if attempt < times then
			task.wait(pause)
			pause = math.min(pause * 2, 16)
		end
	end
	return false
end

local function keyFor(player: Player): string
	return `player_{player.UserId}`
end

local function wholeNumber(value: unknown): number
	if typeof(value) == "number" and value == value and value >= 0 and value < math.huge then
		return math.floor(value)
	end
	return 0
end

-- Reads a stored save into a Saved, whatever state it is in. Anything
-- missing or malformed falls back to a new player's value.
local function decode(raw: unknown): Saved
	local saved: Saved = {
		carried = 0,
		bank = 0,
		kills = 0,
		owned = {},
		equipped = Config.DEFAULT_SWORD,
	}
	if typeof(raw) ~= "table" then
		return saved
	end

	local data = raw :: { [string]: unknown }
	saved.carried = wholeNumber(data.carried)
	saved.bank = wholeNumber(data.bank)
	saved.kills = wholeNumber(data.kills)

	local owned = data.owned
	if typeof(owned) == "table" then
		for _, id in owned :: { unknown } do
			if typeof(id) == "string" then
				table.insert(saved.owned, id)
			end
		end
	end

	local equipped = data.equipped
	if typeof(equipped) == "string" then
		saved.equipped = equipped
	end
	return saved
end

local function lockOf(raw: unknown): Lock?
	if typeof(raw) ~= "table" then
		return nil
	end
	local lock = (raw :: { [string]: unknown }).lock
	if typeof(lock) ~= "table" then
		return nil
	end
	local fields = lock :: { [string]: unknown }
	local server, at = fields.server, fields.at
	if typeof(server) == "string" and typeof(at) == "number" then
		return { server = server, at = at }
	end
	return nil
end

-- A lock held by another server that is still alive. In Studio there is only
-- ever your own test, and the Studio store is separate from the real one, so
-- a lock left by an earlier test is simply taken over.
local function heldElsewhere(lock: Lock?): boolean
	if not lock or lock.server == SERVER_ID or IS_STUDIO then
		return false
	end
	return os.time() - lock.at < SAVE.LOCK_STALE_SECONDS
end

local function encode(saved: Saved, lock: Lock?): { [string]: any }
	return {
		version = VERSION,
		carried = saved.carried,
		bank = saved.bank,
		kills = saved.kills,
		owned = saved.owned,
		equipped = saved.equipped,
		lock = lock,
		updated = os.time(),
	}
end

-- What a player has right now, read in one go. Never yields.
local function gather(player: Player): Saved
	return {
		carried = math.floor(TimeService.totalFor(player)),
		bank = math.floor(TimeService.bankFor(player)),
		kills = StatsService.killsFor(player),
		owned = SwordService.ownedList(player),
		equipped = SwordService.equippedFor(player),
	}
end

local function hasBudget(): boolean
	local ok, budget = pcall(function(): number
		return DataStoreService:GetRequestBudgetForRequestType(
			Enum.DataStoreRequestType.UpdateAsync
		)
	end)
	-- If even asking fails, try the save anyway.
	return not ok or budget > 5
end

--------------------------------------------------------------------------------
-- Loading
--------------------------------------------------------------------------------

-- Reads the save and, in the same write, takes the lock on it.
local function claim(key: string): (ClaimResult, Saved?)
	local ds = store
	if not ds then
		return "failed", nil
	end

	local result: ClaimResult = "failed"
	local saved: Saved? = nil
	local attempts = if IS_STUDIO then 1 else SAVE.LOAD_ATTEMPTS

	local ok = retry(attempts, `loading {key}`, function()
		ds:UpdateAsync(key, function(old: any): any
			-- UpdateAsync can call this more than once; the last call wins,
			-- so set everything fresh each time.
			if heldElsewhere(lockOf(old)) then
				result = "locked"
				saved = nil
				return nil -- leave the save untouched
			end

			local decoded = decode(old)
			result = "loaded"
			saved = decoded

			-- Keep whatever is stored and only add the lock.
			local record = if typeof(old) == "table" then old else encode(decoded, nil)
			record.lock = { server = SERVER_ID, at = os.time() }
			return record
		end)
	end)

	if not ok then
		return "failed", nil
	end
	return result, saved
end

local function apply(player: Player, saved: Saved)
	TimeService.load(player, saved.carried, saved.bank)
	StatsService.addKills(player, saved.kills)
	SwordService.loadOwned(player, saved.owned, saved.equipped)
end

-- Writes a save. `release` gives up the lock (the player is leaving). Will not
-- write over a save another server has since taken.
local function write(key: string, saved: Saved, release: boolean): boolean
	local ds = store
	if not ds then
		return false
	end

	local refused = false
	local ok = retry(SAVE.SAVE_ATTEMPTS, `saving {key}`, function()
		ds:UpdateAsync(key, function(old: any): any
			local lock = lockOf(old)
			if lock and lock.server ~= SERVER_ID and not IS_STUDIO then
				refused = true
				return nil
			end
			refused = false
			local newLock: Lock? = if release then nil else { server = SERVER_ID, at = os.time() }
			return encode(saved, newLock)
		end)
	end)

	if refused then
		warn(`[SwordArena] {key} is owned by another server now; not overwriting it`)
	end
	return ok and not refused
end

local function begin(player: Player)
	if loadingNow[player] or profiles[player] then
		return
	end
	loadingNow[player] = true
	TimeService.setLoading(player, true)
	player:SetAttribute("DataStatus", "Loading")

	task.spawn(function()
		-- If this server is still saving this player's last visit, let that
		-- finish first.
		local waited = 0
		while (finishing[player.UserId] or 0) > 0 and waited < 30 do
			task.wait(0.25)
			waited += 0.25
		end

		local key = keyFor(player)
		local result: ClaimResult, saved: Saved? = "failed", nil
		-- A lock may just be the previous server finishing its save; give it
		-- a few chances.
		for round = 1, 4 do
			result, saved = claim(key)
			if result ~= "locked" or player.Parent == nil then
				break
			end
			task.wait(round * 2)
		end
		loadingNow[player] = nil

		if player.Parent == nil then
			-- Left while loading. If the lock was taken, hand it back.
			if result == "loaded" and saved then
				write(key, saved, true)
			end
			return
		end

		if result == "loaded" and saved then
			apply(player, saved)
			profiles[player] = {
				player = player,
				key = key,
				saving = false,
				released = false,
				-- Spread autosaves out so everyone does not save on one tick.
				nextSave = os.clock() + SAVE.AUTOSAVE_SECONDS + (player.UserId % 30),
			}
			player:SetAttribute("DataStatus", "Saved")
		elseif IS_STUDIO then
			-- Most often Studio has no access to DataStores. Play on, but
			-- never save, so nothing real can be written over.
			TimeService.setLoading(player, false)
			player:SetAttribute("DataStatus", "Off")
		elseif result == "locked" then
			player:Kick(
				"Your progress is still saving from your last server. Please rejoin in a moment!"
			)
		else
			player:Kick(
				"Your save couldn't be loaded right now, so nothing was lost. Please rejoin!"
			)
		end
	end)
end

--------------------------------------------------------------------------------
-- Saving
--------------------------------------------------------------------------------

local function autosave(profile: Profile)
	profile.saving = true
	local saved = gather(profile.player)
	write(profile.key, saved, false)
	profile.saving = false
end

-- The last save of a visit: reads everything now, then writes and releases
-- the lock in the background.
local function finish(player: Player, settle: boolean)
	-- Leaving mid-fight hands your carried time to whoever was fighting you.
	-- Done before reading the balances, so the save reflects it. Skipped at
	-- shutdown, when everyone is leaving at once.
	if settle then
		SwordService.settleLeaver(player)
	end

	local profile = profiles[player]
	profiles[player] = nil
	if not profile or profile.released then
		return
	end
	profile.released = true

	local saved = gather(player)
	local userId = player.UserId
	finishing[userId] = (finishing[userId] or 0) + 1
	finishingTotal += 1

	task.spawn(function()
		-- Let an autosave already under way land first, so it cannot arrive
		-- after the release and lock the save again.
		local waited = 0
		while profile.saving and waited < 30 do
			task.wait(0.1)
			waited += 0.1
		end

		write(profile.key, saved, true)

		finishing[userId] = (finishing[userId] or 1) - 1
		if finishing[userId] <= 0 then
			finishing[userId] = nil
		end
		finishingTotal -= 1
	end)
end

--------------------------------------------------------------------------------
-- Public API, mostly for the smoke test
--------------------------------------------------------------------------------

-- Starts loading a player's save. Called for everyone who joins; exposed so
-- the smoke test can load a player into a second, stand-in server.
function DataService.join(player: Player)
	begin(player)
end

function DataService.isLoaded(player: Player): boolean
	return profiles[player] ~= nil
end

function DataService.saveNow(player: Player): boolean
	local profile = profiles[player]
	if not profile then
		return false
	end
	return write(profile.key, gather(player), false)
end

function DataService.leave(player: Player)
	finish(player, true)
end

function DataService.pendingSaves(): number
	return finishingTotal
end

--------------------------------------------------------------------------------
-- Lifecycle
--------------------------------------------------------------------------------

function DataService.init()
	local name = if IS_STUDIO then SAVE.STUDIO_STORE_NAME else SAVE.STORE_NAME
	local ok, result = pcall(function(): DataStore
		return DataStoreService:GetDataStore(name)
	end)
	if ok then
		store = result
	else
		warn(`[SwordArena] could not open the save store: {result}`)
	end
end

function DataService.start()
	for _, player in Players:GetPlayers() do
		begin(player)
	end
	Players.PlayerAdded:Connect(begin)
	Players.PlayerRemoving:Connect(function(player)
		finish(player, true)
	end)

	game:BindToClose(function()
		local leaving: { Player } = {}
		for player in profiles do
			table.insert(leaving, player)
		end
		for _, player in leaving do
			finish(player, false)
		end

		-- Roblox gives about 30 seconds. In Studio, don't hold up the stop
		-- button for long.
		local deadline = os.clock() + (if IS_STUDIO then 6 else 25)
		while finishingTotal > 0 and os.clock() < deadline do
			task.wait(0.1)
		end
	end)

	task.spawn(function()
		while true do
			task.wait(5)
			local now = os.clock()
			for _, profile in profiles do
				if not profile.released and not profile.saving and now >= profile.nextSave then
					if hasBudget() then
						profile.nextSave = now + SAVE.AUTOSAVE_SECONDS
						task.spawn(autosave, profile)
					end
				end
			end
		end
	end)
end

return DataService
