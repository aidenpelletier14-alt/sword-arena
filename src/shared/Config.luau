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

	-- Appearance. The sword model is assembled from parts at runtime, so
	-- these drive both the 3D weapon and its icon in the shop.
	bladeColor: Color3,
	bladeMaterial: Enum.Material,
	-- Colour of the fuller, the groove running down the blade.
	accentColor: Color3,
	guardColor: Color3,
	gripColor: Color3,
	gripBandColor: Color3,
	glowColor: Color3?,
	-- Fire sword: flames along the blade.
	flames: boolean?,
	-- Void sword: pale chips broken out of the cutting edge.
	chips: boolean?,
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
			bladeColor = Color3.fromRGB(201, 205, 214),
			bladeMaterial = Enum.Material.Metal,
			accentColor = Color3.fromRGB(154, 159, 170),
			guardColor = Color3.fromRGB(238, 186, 44),
			gripColor = Color3.fromRGB(52, 55, 64),
			gripBandColor = Color3.fromRGB(214, 218, 226),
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
			bladeColor = Color3.fromRGB(116, 24, 24),
			bladeMaterial = Enum.Material.Metal,
			accentColor = Color3.fromRGB(196, 44, 32),
			guardColor = Color3.fromRGB(148, 28, 28),
			gripColor = Color3.fromRGB(48, 14, 14),
			gripBandColor = Color3.fromRGB(104, 22, 22),
			glowColor = Color3.fromRGB(226, 72, 36),
			flames = true,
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
			bladeColor = Color3.fromRGB(24, 24, 28),
			bladeMaterial = Enum.Material.Metal,
			accentColor = Color3.fromRGB(58, 58, 66),
			guardColor = Color3.fromRGB(18, 18, 22),
			gripColor = Color3.fromRGB(30, 30, 36),
			gripBandColor = Color3.fromRGB(236, 238, 245),
			glowColor = nil,
			chips = true,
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
		CENTER = Vector3.new(0, 500, 0),
		RADIUS = 200,
		-- Solid wall around the rim. The glass roof springs from the top of
		-- it, so raising this lifts the dome too.
		WALL_HEIGHT = 15,
		-- The safe plaza in the middle: no PvP, no time earned. Step off it
		-- and you are fair game.
		PLAZA_RADIUS = 45,
		-- Roof density. Panels are generated per rib/segment cell, so these
		-- also set how smooth the glass looks. Raising them multiplies part
		-- count: ribs x segments x 2, roughly.
		DOME_RIBS = 24,
		DOME_SEGMENTS = 10,
		DOME_RINGS = 3,
	}),

	-- Concentric bands on the floor, measured from the centre and listed
	-- innermost first: the first band whose radius covers you wins. Further
	-- out is further from safety, so it pays more.
	TIME = table.freeze({
		PER_SECOND = 1,
		RINGS = table.freeze({
			table.freeze({ radius = 100, multiplier = 1, color = Color3.fromRGB(236, 242, 250) }),
			table.freeze({ radius = 155, multiplier = 2, color = Color3.fromRGB(46, 140, 70) }),
			table.freeze({ radius = 200, multiplier = 3, color = Color3.fromRGB(168, 36, 44) }),
		}) :: { { radius: number, multiplier: number, color: Color3 } },
	}),

	WORLD = table.freeze({
		CLEAR_DEFAULT_BASEPLATE = true,
	}),

	MAX_SWINGS_PER_SECOND = 8,
})
