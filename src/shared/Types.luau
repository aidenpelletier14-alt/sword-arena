--!strict
-- Types that cross the client/server boundary. Both sides require this module
-- so the shape of every remote payload is agreed in exactly one place.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))

export type SwingKind = "Slash" | "Lunge"

export type SwordId = Config.SwordId

export type RoundPhase = "Waiting" | "Intermission" | "Match" | "PostMatch"

export type RoundSnapshot = {
	phase: RoundPhase,
	-- Seconds remaining in the current phase, rounded by the server.
	timeLeft: number,
	alive: number,
	-- Display name of the last winner, or nil if there hasn't been one yet.
	winner: string?,
}

-- Sent once a second to each living player while a match is running.
export type TimeSnapshot = {
	-- Running total of time earned this session.
	total: number,
	-- Multiplier from the ring they are standing in right now (1, 2 or 3).
	multiplier: number,
}

export type KillFeedEntry = {
	killer: string,
	victim: string,
	kind: SwingKind,
}

return nil
