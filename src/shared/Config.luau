--!strict
-- Tunable gameplay values.
--
-- NOTE: this module lives in ReplicatedStorage, so clients can read it.
-- Nothing secret goes here, and the server never trusts a client-sent value
-- just because it matches something in this file.

export type SwordId = "Regular" | "Fire" | "Void"

export type SwordStats = {
	id: SwordId,
	displayName: string,
	description: string,
	slashDamage: number,
	lungeDamage: number,
	slashCooldown: number,
	lungeCooldown: number,
	-- Full size of the box swept in front of the attacker, in studs.
	hitboxSize: Vector3,
	-- How far forward from the attacker's torso the hitbox is centred.
	hitboxReach: number,
	-- Forward impulse applied to the attacker on a lunge.
	lungeVelocity: number,
	bladeColor: Color3,
	bladeMaterial: Enum.Material,
	guardColor: Color3,
	-- Colour of the light on the blade, or nil for no glow.
	glowColor: Color3?,
}

local function sword(stats: SwordStats): SwordStats
	return table.freeze(stats)
end

return table.freeze({
	ROUND = table.freeze({
		-- Seconds spent in the lobby between matches.
		INTERMISSION = 10,
		-- Hard time limit for a match.
		MATCH_LENGTH = 150,
		-- One player is enough to start. A solo match runs the full clock
		-- instead of ending instantly, so you can test alone.
		MIN_PLAYERS = 1,
		-- Seconds the winner banner stays up before returning to the lobby.
		POST_MATCH = 6,
	}),

	-- Every sword in the game. The server reads stats from here by id, so a
	-- client asking to equip something can only ever name one of these.
	SWORDS = table.freeze({
		sword({
			id = "Regular",
			displayName = "Regular Sword",
			description = "Balanced. 4 slashes to kill.",
			slashDamage = 25,
			lungeDamage = 50,
			slashCooldown = 0.5,
			lungeCooldown = 1.1,
			hitboxSize = Vector3.new(4, 5, 7),
			hitboxReach = 3.5,
			lungeVelocity = 60,
			bladeColor = Color3.fromRGB(190, 195, 205),
			bladeMaterial = Enum.Material.Metal,
			guardColor = Color3.fromRGB(120, 95, 50),
			glowColor = nil,
		}),
		sword({
			id = "Fire",
			displayName = "Fire Sword",
			description = "Heavy hitter, slower swing.",
			slashDamage = 34,
			lungeDamage = 65,
			slashCooldown = 0.75,
			lungeCooldown = 1.6,
			hitboxSize = Vector3.new(4.5, 5, 7.5),
			hitboxReach = 3.75,
			lungeVelocity = 55,
			bladeColor = Color3.fromRGB(255, 120, 40),
			bladeMaterial = Enum.Material.Neon,
			guardColor = Color3.fromRGB(80, 35, 15),
			glowColor = Color3.fromRGB(255, 130, 40),
		}),
		sword({
			id = "Void",
			displayName = "Void Sword",
			description = "Fast and long, hits softer.",
			slashDamage = 18,
			lungeDamage = 38,
			slashCooldown = 0.32,
			lungeCooldown = 0.85,
			hitboxSize = Vector3.new(4, 5, 9),
			hitboxReach = 4.5,
			lungeVelocity = 75,
			bladeColor = Color3.fromRGB(150, 70, 230),
			bladeMaterial = Enum.Material.Neon,
			guardColor = Color3.fromRGB(35, 20, 55),
			glowColor = Color3.fromRGB(140, 60, 230),
		}),
	}) :: { SwordStats },

	DEFAULT_SWORD = "Regular" :: SwordId,

	-- Classic Roblox sword asset IDs. All optional: if one fails to load the
	-- game still plays, just without that sound or pose.
	ASSETS = table.freeze({
		SOUND_SLASH = "rbxassetid://12222216",
		SOUND_LUNGE = "rbxassetid://12222208",
		SOUND_UNSHEATH = "rbxassetid://12222225",
		ANIM_SLASH = "rbxassetid://129967390",
		ANIM_LUNGE = "rbxassetid://129967478",
	}),

	ARENA = table.freeze({
		-- The dome is generated at runtime so the game is playable before you
		-- build a map. Set false and supply your own model named "Arena"
		-- containing parts named "ArenaSpawn".
		GENERATE_PLACEHOLDER = true,
		CENTER = Vector3.new(0, 0, 0),
		-- Radius of the circular floor, and of the dome over it.
		RADIUS = 60,
		SPAWN_COUNT = 12,
		-- Dome lattice density.
		DOME_RIBS = 16,
		DOME_SEGMENTS = 9,
		DOME_RINGS = 4,
	}),

	-- Concentric scoring zones on the arena floor, measured from the centre.
	-- Checked outermost-last, so order matters: first match wins.
	TIME = table.freeze({
		-- Time granted per second alive, before any ring multiplier.
		PER_SECOND = 1,
		RINGS = table.freeze({
			table.freeze({ radius = 14, multiplier = 3, color = Color3.fromRGB(255, 200, 70) }),
			table.freeze({ radius = 30, multiplier = 2, color = Color3.fromRGB(235, 130, 55) }),
		}) :: { { radius: number, multiplier: number, color: Color3 } },
	}),

	-- There is no lobby. Players spawn, wait and fight inside the dome, and
	-- Roblox's default Baseplate and SpawnLocation are deleted at startup so
	-- nothing is floating underneath it.
	WORLD = table.freeze({
		CLEAR_DEFAULT_BASEPLATE = true,
	}),

	-- Anti-spam ceiling. The server drops swings that arrive faster than this,
	-- on top of the per-sword cooldown.
	MAX_SWINGS_PER_SECOND = 8,
})
