--!strict
-- Single source of truth for remote instances.
--
-- The server creates the folder and every remote inside it during init, before
-- any system starts. Clients call get() which waits for them. Keeping the names
-- in one table means a typo is a type error, not a silent runtime nil.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local FOLDER_NAME = "Remotes"

-- Annotated with an indexer so `for name in EVENTS` yields `string` rather than
-- `unknown`: a table written with fixed keys gets a struct type, which the
-- strict type-checker refuses to iterate as strings.
local EVENTS: { [string]: boolean } = {
	-- client -> server: "I pressed the mouse". Carries only the swing kind;
	-- the server decides whether it lands and on whom.
	RequestSwing = true,
	-- client -> server: "equip this sword, buying it if I must". Carries only
	-- an id, which the server looks up in Config and rejects if unknown.
	RequestSword = true,
	-- server -> clients: play the swing animation/sound on a character.
	SwingEffect = true,
	-- server -> one client: your swing connected, shake the screen.
	HitConfirm = true,
	-- server -> clients: a hit landed on this character; draw the sparks.
	HitSpark = true,
	-- server -> one client: time, multiplier, alive timer, owned swords.
	PlayerState = true,
	-- server -> one client: a short message to show, e.g. "Need 500 time".
	Notice = true,
	-- server -> clients: somebody died.
	KillFeed = true,
	-- client -> server: a button pressed in the owner panel. The server checks
	-- the sender is the owner and validates every argument; the panel itself
	-- grants nothing.
	AdminAction = true,
	-- server -> the owner: the result of a command, and whether it worked, for
	-- the panel's status bar.
	AdminReply = true,
	-- client -> server: deposit or withdraw. Carries an action and an amount
	-- (a number, or "all"); the server checks the amount is yours to move,
	-- and refuses deposits straight after you were hit.
	RequestBank = true,
	-- server -> one client: what the bank did, and whether it worked.
	BankReply = true,
	-- client -> server: use an Owner Sword ability. Carries only its id; the
	-- server checks the sender is the owner holding the Owner Sword, and the
	-- cooldown.
	UseAbility = true,
	-- server -> the owner: whether the ability went off, a message, and its
	-- cooldown.
	AbilityReply = true,
	-- server -> clients: draw an ability's effect.
	AbilityEffect = true,
}

local Remotes = {}

local function folder(): Folder
	if RunService:IsServer() then
		local existing = ReplicatedStorage:FindFirstChild(FOLDER_NAME)
		if existing and existing:IsA("Folder") then
			return existing
		end

		local created = Instance.new("Folder")
		created.Name = FOLDER_NAME
		created.Parent = ReplicatedStorage
		return created
	end

	return ReplicatedStorage:WaitForChild(FOLDER_NAME) :: Folder
end

-- Server only. Call once during bootstrap.
function Remotes.build()
	assert(RunService:IsServer(), "Remotes.build() is server-only")

	local parent = folder()
	for name in EVENTS do
		if not parent:FindFirstChild(name) then
			local remote = Instance.new("RemoteEvent")
			remote.Name = name
			remote.Parent = parent
		end
	end
end

function Remotes.get(name: string): RemoteEvent
	assert(EVENTS[name], `unknown remote "{name}"`)

	local parent = folder()
	if RunService:IsServer() then
		local remote = parent:FindFirstChild(name)
		assert(
			remote and remote:IsA("RemoteEvent"),
			`remote "{name}" missing; call Remotes.build() first`
		)
		return remote
	end

	return parent:WaitForChild(name) :: RemoteEvent
end

return Remotes
