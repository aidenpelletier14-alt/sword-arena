--!strict
-- Types that cross the client/server boundary. Both sides require this module
-- so the shape of every remote payload is agreed in exactly one place.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))

export type SwingKind = "Slash" | "Lunge"

export type SwordId = Config.SwordId

-- Everything the HUD needs, sent once a second and again whenever something
-- changes. One payload rather than four remotes keeps the client's picture
-- internally consistent.
export type PlayerSnapshot = {
	-- Time carried: spendable, and taken by whoever kills you.
	time: number,
	-- Time in the bank: safe, but has to be withdrawn at the bank to spend.
	bank: number,
	-- Ring multiplier being earned right now (1, 2 or 3).
	multiplier: number,
	alive: boolean,
	-- True while standing on the plaza: no PvP, no time earned.
	safe: boolean,
	-- Ids of swords this player has unlocked.
	owned: { string },
	equipped: string,
}

export type KillFeedEntry = {
	killer: string,
	victim: string,
	kind: SwingKind,
	-- Time the killer took from the victim, if any.
	stolen: number?,
	-- True when the victim left the game mid-fight rather than died.
	fled: boolean?,
}

export type BankAction = "deposit" | "withdraw"

return nil
