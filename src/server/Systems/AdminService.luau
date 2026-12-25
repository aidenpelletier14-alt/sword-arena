--!strict
-- Owner commands, typed in chat.
--
--   /help
--   /give_time <amount>                    give yourself time
--   /give_others_time <players> <amount>   give time to other players
--   /set_time <players> <amount>           set a balance outright
--   /kick <player> [reason]
--   /ban <player> [reason]                 permanent
--   /timeout <player> <length> [reason]    temporary ban: 30s, 10m, 2h, 1d
--   /unban <username>
--
-- <players> is a name or display name (the start of one is enough if it is
-- unambiguous), several separated by commas, or me / all / others. Amounts
-- take k, m, b and t: 500, 2.5k, 1m.
--
-- Who counts as the owner is decided here, on the server, by UserId: the
-- username in Config is looked up once at startup. Nothing a client sends can
-- make it think otherwise. Everyone else who types a command gets told no.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextChatService = game:GetService("TextChatService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local TimeService = require(script.Parent:WaitForChild("TimeService"))
local ZoneService = require(script.Parent:WaitForChild("ZoneService"))

local ADMIN = Config.ADMIN

local AdminService = {}

local notice: RemoteEvent
local adminAction: RemoteEvent
local adminReply: RemoteEvent

-- UserIds with owner powers: the configured ones, plus whatever the owner's
-- username resolves to at startup.
local ownerIds: { [number]: boolean } = {}
for _, id in ADMIN.OWNER_USER_IDS do
	ownerIds[id] = true
end

-- Bans that only live as long as this server, used when Roblox's ban API is
-- unavailable (it does not work in Studio). UserId -> os.time() it ends.
local sessionBans: { [number]: number } = {}

--------------------------------------------------------------------------------
-- Who is the owner
--------------------------------------------------------------------------------

function AdminService.isOwner(player: Player): boolean
	if ownerIds[player.UserId] then
		return true
	end
	-- Fallback while the lookup is pending or if it failed. A username is
	-- unique while someone holds it, so this is sound for the account that
	-- has it now.
	return string.lower(player.Name) == string.lower(ADMIN.OWNER_USERNAME)
end

--------------------------------------------------------------------------------
-- Parsing
--------------------------------------------------------------------------------

local SUFFIX: { [string]: number } = { k = 1e3, m = 1e6, b = 1e9, t = 1e12 }

local function parseAmount(text: string?, allowZero: boolean): number?
	if not text then
		return nil
	end
	local digits, suffix = string.match(string.lower(text), "^([%d%.]+)([kmbt]?)$")
	local value = if digits then tonumber(digits) else nil
	if not value then
		return nil
	end
	value = math.floor(value * (SUFFIX[suffix or ""] or 1))
	if value < 0 or (value == 0 and not allowZero) or value > ADMIN.MAX_AMOUNT then
		return nil
	end
	return value
end

local UNIT: { [string]: number } = { s = 1, m = 60, h = 3600, d = 86400 }

-- "30s", "10m", "2h", "1d". A bare number means minutes.
local function parseDuration(text: string?): number?
	if not text then
		return nil
	end
	local digits, unit = string.match(string.lower(text), "^([%d%.]+)([smhd]?)$")
	local value = if digits then tonumber(digits) else nil
	if not value or value <= 0 then
		return nil
	end
	local seconds = math.floor(value * (UNIT[unit or ""] or 60))
	return math.clamp(seconds, 1, 365 * 86400)
end

local function describeDuration(seconds: number): string
	if seconds % 86400 == 0 then
		return `{seconds // 86400}d`
	elseif seconds % 3600 == 0 then
		return `{seconds // 3600}h`
	elseif seconds % 60 == 0 then
		return `{seconds // 60}m`
	end
	return `{seconds}s`
end

local function words(text: string): { string }
	local out = {}
	for word in string.gmatch(text, "%S+") do
		table.insert(out, word)
	end
	return out
end

-- Exact name or display name first, then an unambiguous prefix of either.
local function findOne(query: string): Player?
	local q = string.lower(query)
	for _, player in Players:GetPlayers() do
		if string.lower(player.Name) == q or string.lower(player.DisplayName) == q then
			return player
		end
	end

	local match: Player? = nil
	for _, player in Players:GetPlayers() do
		local name, display = string.lower(player.Name), string.lower(player.DisplayName)
		if string.sub(name, 1, #q) == q or string.sub(display, 1, #q) == q then
			if match and match ~= player then
				return nil -- ambiguous
			end
			match = player
		end
	end
	return match
end

-- me / all / others / name / several,names. Returns the players, or an error.
local function findPlayers(caller: Player, query: string?): ({ Player }, string?)
	if not query then
		return {}, "Say which player."
	end

	local q = string.lower(query)
	if q == "me" then
		return { caller }, nil
	elseif q == "all" then
		return Players:GetPlayers(), nil
	elseif q == "others" then
		local others = {}
		for _, player in Players:GetPlayers() do
			if player ~= caller then
				table.insert(others, player)
			end
		end
		return others, nil
	end

	local found: { Player } = {}
	for name in string.gmatch(query, "[^,]+") do
		local player = findOne(name)
		if not player then
			return {}, `No single player matches "{name}".`
		end
		if not table.find(found, player) then
			table.insert(found, player)
		end
	end
	return found, nil
end

-- How a reply names a player: the display name, and the username after it
-- when they differ, so "Jake (@nickibadbae23)" leaves no doubt who it was.
local function label(player: Player): string
	if player.DisplayName ~= "" and player.DisplayName ~= player.Name then
		return `{player.DisplayName} (@{player.Name})`
	end
	return player.Name
end

local function names(players: { Player }): string
	if #players == 0 then
		return "nobody"
	elseif #players > 3 then
		return `{#players} players`
	end
	local list = {}
	for _, player in players do
		table.insert(list, label(player))
	end
	return table.concat(list, ", ")
end

-- The one target for kick, ban and timeout, refusing yourself and any owner.
local function findTarget(caller: Player, query: string?): (Player?, string?)
	if not query then
		return nil, "Say which player."
	end
	local target = findOne(query)
	if not target then
		return nil, `No single player matches "{query}".`
	end
	if target == caller or AdminService.isOwner(target) then
		return nil, "You can't use that on an owner."
	end
	return target, nil
end

--------------------------------------------------------------------------------
-- Banning
--------------------------------------------------------------------------------

-- Bans through Roblox's own ban system, which survives server restarts and
-- rejoins. That only works in a published game; in Studio it errors, so fall
-- back to a ban for this server only. Returns true for a real ban.
local function ban(target: Player, seconds: number?, reason: string, by: Player): boolean
	local ok = pcall(function()
		Players:BanAsync({
			UserIds = { target.UserId },
			ApplyToUniverse = true,
			Duration = seconds or -1,
			DisplayReason = reason,
			PrivateReason = `{if seconds then "Timeout" else "Ban"} by {by.Name}`,
			ExcludeAltAccounts = false,
		})
	end)

	if not ok then
		sessionBans[target.UserId] = if seconds then os.time() + seconds else math.huge
		target:Kick(reason)
	end
	return ok
end

--------------------------------------------------------------------------------
-- Commands
--------------------------------------------------------------------------------

type Command = {
	usage: string,
	run: (caller: Player, args: { string }, rest: string) -> string,
}

local COMMANDS: { [string]: Command } = {}

COMMANDS.help = {
	usage = "/help",
	run = function()
		return "Commands: /give_time  /give_others_time  /set_time  /kick  /ban  /timeout  /unban  /spawn_ring"
	end,
}

-- Spawns a time zone somewhere on the snow, any kind, including the owner's
-- own 100x black hole and 1500x rainbow. The whole server is told.
COMMANDS.spawn_ring = {
	usage = "/spawn_ring <kind>",
	run = function(caller, args)
		local wanted = string.lower(args[1] or "")
		local names: { string } = {}
		for _, kind in Config.ZONES.KINDS do
			table.insert(names, kind.id)
			if string.lower(kind.id) == wanted then
				if ZoneService.spawnZone(kind.id, caller) then
					return `Spawned a {kind.title} zone.`
				end
				return "That failed: there's no room for another zone right now."
			end
		end
		return `Usage: /spawn_ring <kind>  kinds: {table.concat(names, ", ")}`
	end,
}

COMMANDS.give_time = {
	usage = "/give_time <amount>",
	run = function(caller, args)
		local amount = parseAmount(args[1], false)
		if not amount then
			return "Usage: /give_time <amount>  e.g. /give_time 2.5k"
		end
		TimeService.grant(caller, amount)
		return `Gave you {amount} time.`
	end,
}

COMMANDS.give_others_time = {
	usage = "/give_others_time <players> <amount>",
	run = function(caller, args)
		local amount = parseAmount(args[2], false)
		if not amount then
			return "Usage: /give_others_time <players> <amount>  e.g. /give_others_time all 500"
		end
		local targets, err = findPlayers(caller, args[1])
		if err then
			return err
		end
		for _, target in targets do
			TimeService.grant(target, amount)
		end
		return `Gave {amount} time to {names(targets)}.`
	end,
}

COMMANDS.set_time = {
	usage = "/set_time <players> <amount>",
	run = function(caller, args)
		local amount = parseAmount(args[2], true)
		if not amount then
			return "Usage: /set_time <players> <amount>  e.g. /set_time me 0"
		end
		local targets, err = findPlayers(caller, args[1])
		if err then
			return err
		end
		for _, target in targets do
			TimeService.setTotal(target, amount)
		end
		return `Set {names(targets)} to {amount} time.`
	end,
}

COMMANDS.kick = {
	usage = "/kick <player> [reason]",
	run = function(caller, args, rest)
		local target, err = findTarget(caller, args[1])
		if not target then
			return err or "Usage: /kick <player> [reason]"
		end
		local reason = if rest ~= "" then rest else "Kicked by the owner."
		target:Kick(reason)
		return `Kicked {label(target)}.`
	end,
}

COMMANDS.ban = {
	usage = "/ban <player> [reason]",
	run = function(caller, args, rest)
		local target, err = findTarget(caller, args[1])
		if not target then
			return err or "Usage: /ban <player> [reason]"
		end
		local name = label(target)
		local reason = if rest ~= "" then rest else "Banned by the owner."
		if ban(target, nil, reason, caller) then
			return `Banned {name}.`
		end
		return `Banned {name} from this server. (Roblox bans only work in a published game.)`
	end,
}

COMMANDS.timeout = {
	usage = "/timeout <player> <length> [reason]",
	run = function(caller, args)
		local seconds = parseDuration(args[2])
		if not seconds then
			return "Usage: /timeout <player> <length> [reason]  e.g. /timeout Bob 10m"
		end
		local target, err = findTarget(caller, args[1])
		if not target then
			return err or "Usage: /timeout <player> <length> [reason]"
		end
		local name = label(target)
		local reason = table.concat(args, " ", 3)
		reason = if reason ~= "" then reason else `Timed out for {describeDuration(seconds)}.`
		if ban(target, seconds, reason, caller) then
			return `Timed out {name} for {describeDuration(seconds)}.`
		end
		return `Timed out {name} from this server for {describeDuration(seconds)}. (Roblox bans only work in a published game.)`
	end,
}

COMMANDS.unban = {
	usage = "/unban <username>",
	run = function(_caller, args)
		local username = args[1]
		if not username then
			return "Usage: /unban <username>"
		end

		local found, userId = pcall(function(): number
			return Players:GetUserIdFromNameAsync(username)
		end)
		if not found or typeof(userId) ~= "number" then
			return `No Roblox user called "{username}".`
		end

		sessionBans[userId] = nil
		local ok = pcall(function()
			Players:UnbanAsync({ UserIds = { userId }, ApplyToUniverse = true })
		end)
		return if ok then `Unbanned {username}.` else `Unbanned {username} on this server.`
	end,
}

--------------------------------------------------------------------------------
-- Running a command
--------------------------------------------------------------------------------

-- Every refusal and error reply starts with one of these. Anything else is a
-- command that went through.
local FAILURE_PREFIXES = {
	"Usage",
	"Only the owner",
	"No single player",
	"No Roblox user",
	"Say which",
	"You can't",
	"That failed",
}

function AdminService.succeeded(reply: string): boolean
	for _, prefix in FAILURE_PREFIXES do
		if string.sub(reply, 1, #prefix) == prefix then
			return false
		end
	end
	return true
end

-- Parses and runs one chat line. Returns the reply it sent, or nil if the line
-- was not a command. Public so the smoke test can drive it.
function AdminService.run(player: Player, text: string): string?
	local name, rest = string.match(text, "^/([%w_]+)%s*(.*)$")
	if not name then
		return nil
	end

	local command = COMMANDS[string.lower(name)]
	if not command then
		return nil
	end

	local reply: string
	if not AdminService.isOwner(player) then
		reply = "Only the owner can use that."
	else
		local args = words(rest or "")
		-- Everything after the first word, kept whole, for reasons.
		local tail = string.match(rest or "", "^%S+%s+(.+)$") or ""
		local ok, result = pcall(command.run, player, args, tail)
		reply = if ok then result else `That failed: {result}`
		print(`[SwordArena] {player.Name} ran /{name} {rest}: {reply}`)
	end

	if notice then
		notice:FireClient(player, reply)
	end
	if adminReply then
		adminReply:FireClient(player, reply, AdminService.succeeded(reply))
	end
	return reply
end

--------------------------------------------------------------------------------
-- The owner panel
--------------------------------------------------------------------------------

-- Each panel button becomes the same command the owner could have typed, so
-- both paths share one set of checks. Everything from the client is treated
-- as hostile until proven otherwise: the action must be one of these, the
-- target must look like a Roblox username, and values and reasons are
-- length-limited and stripped of anything a command could trip on.
local PANEL_ACTIONS: { [string]: (target: string, value: string, reason: string) -> string } = {
	giveme = function(_target, value)
		return `/give_time {value}`
	end,
	giveothers = function(_target, value)
		return `/give_others_time others {value}`
	end,
	give = function(target, value)
		return `/give_others_time {target} {value}`
	end,
	set = function(target, value)
		return `/set_time {target} {value}`
	end,
	kick = function(target, _value, reason)
		return `/kick {target} {reason}`
	end,
	timeout = function(target, value, reason)
		return `/timeout {target} {value} {reason}`
	end,
	ban = function(target, _value, reason)
		return `/ban {target} {reason}`
	end,
	giveall = function(_target, value)
		return `/give_others_time all {value}`
	end,
	unban = function(_target, value)
		return `/unban {value}`
	end,
	spawnring = function(_target, value)
		return `/spawn_ring {value}`
	end,
}

local function clean(value: unknown, pattern: string, limit: number): string?
	if typeof(value) ~= "string" or #value > limit then
		return nil
	end
	if value ~= "" and not string.match(value, pattern) then
		return nil
	end
	return value
end

-- Runs one panel action. Returns the reply sent, or nil if the request was
-- malformed. Public so the smoke test can drive it.
function AdminService.panelAction(
	player: Player,
	action: unknown,
	target: unknown,
	value: unknown,
	reason: unknown
): string?
	if typeof(action) ~= "string" then
		return nil
	end
	local build = PANEL_ACTIONS[action]
	local cleanTarget = clean(target, "^[%w_]+$", 20)
	local cleanValue = clean(value, "^[%w%.]+$", 20)
	local cleanReason = if typeof(reason) == "string"
		then string.sub(string.gsub(reason, "[%c]", " "), 1, 80)
		else ""
	if not build or not cleanTarget or not cleanValue then
		return nil
	end
	return AdminService.run(player, build(cleanTarget, cleanValue, cleanReason))
end

-- Flags each player's owner status on the player, where every client can read
-- it: the panel uses it to decide whether to show itself. It grants nothing --
-- the server checks again on every action.
function AdminService.markOwners()
	for _, player in Players:GetPlayers() do
		player:SetAttribute("IsOwner", AdminService.isOwner(player))
	end
end

--------------------------------------------------------------------------------
-- Chat
--------------------------------------------------------------------------------

-- Modern chat (TextChatService) delivers commands through TextChatCommand
-- objects; old chat through Player.Chatted. Only one is wired up, so no line
-- can run twice.
local function hookChat()
	if TextChatService.ChatVersion == Enum.ChatVersion.TextChatService then
		local folder = TextChatService:FindFirstChild("TextChatCommands")
		if not folder then
			local created = Instance.new("Folder")
			created.Name = "TextChatCommands"
			created.Parent = TextChatService
			folder = created
		end

		for name in COMMANDS do
			local command = Instance.new("TextChatCommand")
			command.Name = `SwordArena_{name}`
			command.PrimaryAlias = `/{name}`
			-- Kept out of everyone's autocomplete; the owner knows them.
			command.AutocompleteVisible = false
			command.Triggered:Connect(function(source: TextSource, text: string)
				local player = Players:GetPlayerByUserId(source.UserId)
				if player then
					AdminService.run(player, text)
				end
			end)
			command.Parent = folder
		end
	else
		local function listen(player: Player)
			player.Chatted:Connect(function(message)
				AdminService.run(player, message)
			end)
		end
		for _, player in Players:GetPlayers() do
			listen(player)
		end
		Players.PlayerAdded:Connect(listen)
	end
end

--------------------------------------------------------------------------------
-- Lifecycle
--------------------------------------------------------------------------------

function AdminService.init()
	notice = Remotes.get("Notice")
	adminAction = Remotes.get("AdminAction")
	adminReply = Remotes.get("AdminReply")
end

function AdminService.start()
	hookChat()

	adminAction.OnServerEvent:Connect(function(player, action, target, value, reason)
		AdminService.panelAction(player, action, target, value, reason)
	end)

	AdminService.markOwners()
	Players.PlayerAdded:Connect(function(player)
		player:SetAttribute("IsOwner", AdminService.isOwner(player))
	end)

	-- Turn session-banned players away if they rejoin this server.
	local function check(player: Player)
		local untilTime = sessionBans[player.UserId]
		if untilTime and os.time() < untilTime then
			player:Kick("You are banned from this server.")
		end
	end
	for _, player in Players:GetPlayers() do
		check(player)
	end
	Players.PlayerAdded:Connect(check)

	-- Pin the owner to a UserId, so the powers follow the account rather than
	-- the name.
	task.spawn(function()
		local ok, id = pcall(function(): number
			return Players:GetUserIdFromNameAsync(ADMIN.OWNER_USERNAME)
		end)
		if ok and typeof(id) == "number" then
			ownerIds[id] = true
			AdminService.markOwners()
		else
			warn(
				`[SwordArena] could not look up owner "{ADMIN.OWNER_USERNAME}"; matching by name instead`
			)
		end
	end)
end

return AdminService
