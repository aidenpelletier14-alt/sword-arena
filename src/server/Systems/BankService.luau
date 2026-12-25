--!strict
-- Deposits and withdrawals, from the BANK tab.
--
-- Carried time is lost when you die -- whoever killed you takes it -- and
-- banked time is safe. The bank works from anywhere, with one rule: no
-- deposits for a few seconds after you were hit, so a fight you are losing
-- cannot be escaped by banking.
--
-- Every request is checked here. The client says only "deposit" or
-- "withdraw" and how much (a number, or "all"), and the amount must be time
-- the player really has.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local Format = require(Shared:WaitForChild("Util"):WaitForChild("Format"))

local SwordService = require(script.Parent:WaitForChild("SwordService"))
local TimeService = require(script.Parent:WaitForChild("TimeService"))

local BANK = Config.BANK

local BankService = {}

local requestBank: RemoteEvent
local bankReply: RemoteEvent

local lastRequest: { [Player]: number } = {}

-- Returns the message to show and whether time moved. Exposed so the smoke
-- test can call it directly.
function BankService.handle(
	player: Player,
	rawAction: unknown,
	rawAmount: unknown
): (string, boolean)
	if rawAction ~= "deposit" and rawAction ~= "withdraw" then
		return "Unknown bank action.", false
	end
	local depositing = rawAction == "deposit"

	if TimeService.isLoading(player) then
		return "Your save is still loading. Try again in a moment.", false
	end

	if depositing then
		local since = SwordService.secondsSinceHit(player)
		if since and since < BANK.COMBAT_LOCK then
			local left = math.ceil(BANK.COMBAT_LOCK - since)
			return `You were just hit! You can deposit again in {left}s.`, false
		end
	end

	local available =
		math.floor(if depositing then TimeService.totalFor(player) else TimeService.bankFor(player))

	local amount: number
	if rawAmount == "all" then
		amount = available
	elseif
		typeof(rawAmount) == "number"
		and rawAmount == rawAmount -- not NaN
		and rawAmount >= 1
		and rawAmount <= BANK.MAX_AMOUNT
	then
		amount = math.floor(rawAmount)
	else
		return "Type how much time to move.", false
	end

	if amount <= 0 then
		return if depositing then "You have no time on you to deposit." else "Your bank is empty.",
			false
	end
	if amount > available then
		if depositing then
			return `You only have {Format.commas(available)} time on you.`, false
		end
		return `You only have {Format.commas(available)} time in the bank.`, false
	end

	if depositing then
		if TimeService.deposit(player, amount) then
			return `Deposited {Format.commas(amount)} time. It's safe in the bank.`, true
		end
	elseif TimeService.withdraw(player, amount) then
		return `Withdrew {Format.commas(amount)} time. Careful: you lose it if you die!`, true
	end
	return "That didn't go through. Try again.", false
end

local function onRequest(player: Player, rawAction: unknown, rawAmount: unknown)
	-- A spammed button is dropped, not answered.
	local now = os.clock()
	local last = lastRequest[player]
	if last and now - last < BANK.MIN_REQUEST_GAP then
		return
	end
	lastRequest[player] = now

	local message, ok = BankService.handle(player, rawAction, rawAmount)
	bankReply:FireClient(player, message, ok)
end

function BankService.init()
	requestBank = Remotes.get("RequestBank")
	bankReply = Remotes.get("BankReply")
end

function BankService.start()
	requestBank.OnServerEvent:Connect(onRequest)
	Players.PlayerRemoving:Connect(function(player)
		lastRequest[player] = nil
	end)
end

return BankService
