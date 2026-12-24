--!strict
-- Tunable gameplay values.
--
-- NOTE: this module lives in ReplicatedStorage, so clients can read it.
-- Nothing secret goes here, and the server never trusts a client-sent value
-- just because it matches something in this file.

export type SwordStats = {
	slashDamage: number,
	lungeDamage: number,
	slashCooldown: number,
	lungeCooldown: number,
	-- Half-extents of the box swept in front of the attacker, in studs.
	hitboxSize: Vector3,
	-- How far forward from the attacker's torso the hitbox is centred.
	hitboxReach: number,
	-- Upward + forward impulse applied to the attacker on a lunge.
	lungeVelocity: number,
}

return table.freeze({
	ROUND = table.freeze({
		-- Seconds spent in the lobby between matches.
		INTERMISSION = 15,
		-- Hard time limit for a match; whoever is alive at the end shares the win.
		MATCH_LENGTH = 150,
		-- A match needs at least this many players. Below it, we stay in intermission.
		MIN_PLAYERS = 2,
		-- Seconds the winner banner stays up before returning to the lobby.
		POST_MATCH = 6,
	}),

	SWORD = table.freeze({
		slashDamage = 25,
		lungeDamage = 50,
		slashCooldown = 0.5,
		lungeCooldown = 1.1,
		hitboxSize = Vector3.new(4, 5, 7),
		hitboxReach = 3.5,
		lungeVelocity = 60,
	}) :: SwordStats,

	-- Classic Roblox sword asset IDs. Replace with your own if you want a
	-- distinct identity; every one of these is optional and the game still
	-- plays if an ID fails to load.
	ASSETS = table.freeze({
		SOUND_SLASH = "rbxassetid://12222216",
		SOUND_LUNGE = "rbxassetid://12222208",
		SOUND_UNSHEATH = "rbxassetid://12222225",
		ANIM_SLASH = "rbxassetid://129967390",
		ANIM_LUNGE = "rbxassetid://129967478",
	}),

	ARENA = table.freeze({
		-- The placeholder arena is generated at runtime so the game is playable
		-- before you build a map. Swap in your own model and set this false.
		GENERATE_PLACEHOLDER = true,
		CENTER = Vector3.new(0, 100, 0),
		RADIUS = 70,
		SPAWN_COUNT = 12,
	}),

	LOBBY = table.freeze({
		CENTER = Vector3.new(0, 10, 0),
		SIZE = Vector3.new(60, 1, 60),
	}),

	-- Anti-spam: the server drops swing requests that arrive faster than the
	-- cooldown allows, and kicks nobody for it. Exploiters just get ignored.
	MAX_SWINGS_PER_SECOND = 6,
})
