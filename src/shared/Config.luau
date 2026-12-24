--!strict
-- Tunable gameplay values.
--
-- NOTE: this module lives in ReplicatedStorage, so clients can read it.
-- Nothing secret goes here, and the server never trusts a client-sent value
-- just because it matches something in this file. Prices in particular are
-- re-read server-side on every purchase.

export type SwordId = "Regular" | "Fire" | "Void"

export type SwordStats = {
	id: SwordId,
	displayName: string,
	tagline: string,
	-- Time needed to unlock. 0 means everyone owns it from the start.
	cost: number,

	slashDamage: number,
	lungeDamage: number,
	slashCooldown: number,
	lungeCooldown: number,
	-- Full size of the box swept in front of the attacker, in studs.
	hitboxSize: Vector3,
	-- How far forward from the attacker's torso the hitbox is centred.
	hitboxReach: number,
	lungeVelocity: number,

	-- Optional effects. Applied server-side; nil means the sword lacks it.
	-- Burn: damage per second for a duration, refreshed rather than stacked.
	burnDamagePerSecond: number?,
	burnDuration: number?,
	-- Lifesteal: fraction of damage dealt returned to the attacker.
	lifesteal: number?,

	bladeColor: Color3,
	bladeMaterial: Enum.Material,
	guardColor: Color3,
	glowColor: Color3?,
}

local function sword(stats: SwordStats): SwordStats
	return table.freeze(stats)
end

return table.freeze({
	-- Free-for-all: no rounds, no intermission. Everyone spawns armed inside
	-- the dome and fights continuously.
	COMBAT = table.freeze({
		-- Seconds of immunity after respawning, so you cannot be spawn-killed.
		SPAWN_PROTECTION = 3,
	}),

	SWORDS = table.freeze({
		sword({
			id = "Regular",
			displayName = "Regular Sword",
			tagline = "Balanced. Free.",
			cost = 0,
			slashDamage = 25,
			lungeDamage = 50,
			slashCooldown = 0.5,
			lungeCooldown = 1.1,
			hitboxSize = Vector3.new(4, 5, 7),
			hitboxReach = 3.5,
			lungeVelocity = 60,
			bladeColor = Color3.fromRGB(196, 201, 212),
			bladeMaterial = Enum.Material.Metal,
			guardColor = Color3.fromRGB(122, 96, 52),
			glowColor = nil,
		}),
		sword({
			id = "Fire",
			displayName = "Fire Sword",
			tagline = "Hits harder and sets them burning.",
			cost = 500,
			slashDamage = 38,
			lungeDamage = 70,
			slashCooldown = 0.6,
			lungeCooldown = 1.3,
			hitboxSize = Vector3.new(4.5, 5, 7.5),
			hitboxReach = 3.75,
			lungeVelocity = 58,
			burnDamagePerSecond = 6,
			burnDuration = 4,
			bladeColor = Color3.fromRGB(255, 122, 40),
			bladeMaterial = Enum.Material.Neon,
			guardColor = Color3.fromRGB(78, 34, 14),
			glowColor = Color3.fromRGB(255, 130, 45),
		}),
		sword({
			id = "Void",
			displayName = "Void Sword",
			tagline = "Fast, long reach, drains life on hit.",
			cost = 1500,
			slashDamage = 34,
			lungeDamage = 66,
			slashCooldown = 0.35,
			lungeCooldown = 0.9,
			hitboxSize = Vector3.new(4, 5, 9.5),
			hitboxReach = 4.75,
			lungeVelocity = 78,
			lifesteal = 0.35,
			bladeColor = Color3.fromRGB(158, 76, 240),
			bladeMaterial = Enum.Material.Neon,
			guardColor = Color3.fromRGB(32, 18, 52),
			glowColor = Color3.fromRGB(145, 62, 235),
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
		GENERATE_PLACEHOLDER = true,
		-- High in the sky, so the dome is the whole world and there is
		-- nothing visible beneath it.
		CENTER = Vector3.new(0, 500, 0),
		RADIUS = 60,
		SPAWN_COUNT = 12,
		DOME_RIBS = 16,
		DOME_SEGMENTS = 9,
		DOME_RINGS = 4,
	}),

	-- Concentric scoring zones on the arena floor, measured from the centre.
	-- Innermost first: the first match wins.
	TIME = table.freeze({
		PER_SECOND = 1,
		RINGS = table.freeze({
			table.freeze({ radius = 14, multiplier = 3, color = Color3.fromRGB(255, 203, 72) }),
			table.freeze({ radius = 30, multiplier = 2, color = Color3.fromRGB(236, 131, 56) }),
		}) :: { { radius: number, multiplier: number, color: Color3 } },
	}),

	WORLD = table.freeze({
		CLEAR_DEFAULT_BASEPLATE = true,
	}),

	MAX_SWINGS_PER_SECOND = 8,
})
