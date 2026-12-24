--!strict
-- Types that cross the client/server boundary. Both sides require this module
-- so the shape of every remote payload is agreed in exactly one place.

export type SwingKind = "Slash" | "Lunge"

export type RoundPhase = "Waiting" | "Intermission" | "Match" | "PostMatch"

export type RoundSnapshot = {
	phase: RoundPhase,
	-- Seconds remaining in the current phase, rounded by the server.
	timeLeft: number,
	alive: number,
	-- Display name of the last winner, or nil if there hasn't been one yet.
	winner: string?,
}

export type KillFeedEntry = {
	killer: string,
	victim: string,
	kind: SwingKind,
}

-- Fired to every client so swings look and sound the same for spectators.
export type SwingEffect = {
	character: Model,
	kind: SwingKind,
}

return nil
