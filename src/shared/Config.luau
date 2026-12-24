--!strict
-- Tunable gameplay values.
--
-- NOTE: this module lives in ReplicatedStorage, so clients can read it.
-- Nothing secret goes here, and the server never trusts a client-sent value
-- just because it matches something in this file. Prices in particular are
-- re-read server-side on every purchase.

export type SwordId = "Regular" | "Fire" | "Void"

-- Crescent: both arms sweep toward the blade, like the classic Roblox sword.
-- Twisted:  one arm sweeps toward the blade and the other toward the pommel.
-- Cross:    a straight bar with short square quillons at each end.
export type GuardStyle = "Crescent" | "Twisted" | "Cross"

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

	-- Optional effects. Applied server-side; nil means the sword lacks it.
	-- Burn: damage per second for a duration, refreshed rather than stacked.
	burnDamagePerSecond: number?,
	burnDuration: number?,
	-- Lifesteal: fraction of damage dealt returned to the attacker.
	lifesteal: number?,

	-- Appearance. The model is assembled from parts at runtime, so these
	-- drive both the 3D weapon and its icon in the shop. Lengths in studs.
	bladeColor: Color3,
	bladeMaterial: Enum.Material,
	bladeReflectance: number,
	-- The raised line down the middle of the blade.
	ridgeColor: Color3,
	bladeLength: number,
	-- Width at the guard, and where the point begins. The blade tapers
	-- evenly between the two.
	bladeWidth: number,
	tipWidth: number,
	tipLength: number,

	guardStyle: GuardStyle,
	guardColor: Color3,

	gripLength: number,
	-- The grip alternates between these two, like a bound wrap.
	gripColor: Color3,
	gripBandColor: Color3,

	pommelStyle: "Ball" | "Cap",
	pommelColor: Color3,

	glowColor: Color3?,
	-- Fire sword: flames and embers along the blade.
	flames: boolean?,
	-- Void sword: pale cracks breaking across the blade, and dark wisps.
	cracks: boolean?,
	crackColor: Color3?,
}

local function sword(stats: SwordStats): SwordStats
	return table.freeze(stats)
end

export type ZoneKind = {
	id: string,
	title: string,
	multiplier: number,
	-- Relative odds once a roll succeeds.
	weight: number,
	color: Color3,
	deepColor: Color3,
}

return table.freeze({
	-- Free-for-all: no rounds, no intermission. Everyone spawns armed in the
	-- safe plaza and fights continuously outside it.
	COMBAT = table.freeze({
		-- Seconds of immunity after respawning, so you cannot be spawn-killed
		-- the moment you step out. Dropped early if you swing.
		SPAWN_PROTECTION = 3,
	}),

	SWORDS = table.freeze({
		-- The classic Roblox sword: steel blade, gold crescent guard, wrapped
		-- blue-and-white grip, gold pommel.
		sword({
			id = "Regular",
			displayName = "Regular Sword",
			tagline = "The classic. Free.",
			cost = 0,
			slashDamage = 25,
			lungeDamage = 50,
			slashCooldown = 0.5,
			lungeCooldown = 1.1,
			hitboxSize = Vector3.new(4, 5, 7),
			hitboxReach = 3.5,
			bladeColor = Color3.fromRGB(188, 194, 204),
			bladeMaterial = Enum.Material.Metal,
			bladeReflectance = 0.2,
			ridgeColor = Color3.fromRGB(228, 232, 240),
			bladeLength = 3.6,
			bladeWidth = 0.78,
			tipWidth = 0.5,
			tipLength = 0.95,
			guardStyle = "Crescent",
			guardColor = Color3.fromRGB(245, 190, 42),
			gripLength = 1.2,
			gripColor = Color3.fromRGB(78, 90, 124),
			gripBandColor = Color3.fromRGB(228, 232, 240),
			pommelStyle = "Ball",
			pommelColor = Color3.fromRGB(245, 190, 42),
			glowColor = nil,
		}),
		-- Crimson all over, with a guard that twists one way up and one way
		-- down.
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
			burnDamagePerSecond = 6,
			burnDuration = 4,
			bladeColor = Color3.fromRGB(132, 20, 26),
			bladeMaterial = Enum.Material.Metal,
			bladeReflectance = 0.15,
			ridgeColor = Color3.fromRGB(196, 40, 44),
			bladeLength = 3.8,
			bladeWidth = 0.8,
			tipWidth = 0.48,
			tipLength = 1.05,
			guardStyle = "Twisted",
			guardColor = Color3.fromRGB(176, 24, 32),
			gripLength = 1.25,
			gripColor = Color3.fromRGB(72, 14, 18),
			gripBandColor = Color3.fromRGB(118, 22, 28),
			pommelStyle = "Ball",
			pommelColor = Color3.fromRGB(196, 30, 38),
			glowColor = Color3.fromRGB(255, 84, 40),
			flames = true,
		}),
		-- Black, broad and long, with pale cracks across the blade and a plain
		-- cross guard.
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
			lifesteal = 0.35,
			bladeColor = Color3.fromRGB(24, 24, 28),
			bladeMaterial = Enum.Material.Metal,
			bladeReflectance = 0.1,
			ridgeColor = Color3.fromRGB(52, 52, 60),
			bladeLength = 4.3,
			bladeWidth = 0.94,
			tipWidth = 0.82,
			tipLength = 0.7,
			guardStyle = "Cross",
			guardColor = Color3.fromRGB(36, 36, 42),
			gripLength = 1.5,
			gripColor = Color3.fromRGB(20, 20, 24),
			gripBandColor = Color3.fromRGB(40, 40, 48),
			pommelStyle = "Cap",
			pommelColor = Color3.fromRGB(30, 30, 36),
			glowColor = nil,
			cracks = true,
			crackColor = Color3.fromRGB(240, 242, 248),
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
		-- Centre to wall. The floor is twice this across.
		RADIUS = 175,
		-- Solid wall around the rim. The glass roof springs from the top of
		-- it, so raising this lifts the dome too.
		WALL_HEIGHT = 15,
		-- The spawn plaza: a square, checker-tiled, and a safe zone. No PvP
		-- either way and no time earned while you stand on it.
		PLAZA_SIZE = 80,
		PLAZA_TILE = 8,
		-- Roof density. Part count is roughly ribs x segments x 2.
		DOME_RIBS = 24,
		DOME_SEGMENTS = 8,
	}),

	-- Time is earned one per second, but only out on the floor. The plaza
	-- pays nothing, so leaving it is the price of earning.
	TIME = table.freeze({
		PER_SECOND = 1,
	}),

	-- Time zones: glowing rings that appear at random spots on the floor for
	-- a while. Stand inside one to multiply the time you earn.
	ZONES = table.freeze({
		-- Every ROLL_INTERVAL seconds, a ROLL_CHANCE of a new zone, up to
		-- MAX_ACTIVE at once.
		ROLL_INTERVAL = 15,
		ROLL_CHANCE = 0.7,
		MAX_ACTIVE = 2,
		-- Seconds a zone lasts before it fades.
		LIFETIME = 60,
		-- Centre to ring, in studs.
		RADIUS = 6,
		KINDS = table.freeze({
			table.freeze({
				id = "Gold",
				title = "2X TIME",
				multiplier = 2,
				weight = 3,
				color = Color3.fromRGB(255, 206, 46),
				deepColor = Color3.fromRGB(255, 140, 20),
			}),
			table.freeze({
				id = "Red",
				title = "3X TIME",
				multiplier = 3,
				weight = 1,
				color = Color3.fromRGB(255, 64, 78),
				deepColor = Color3.fromRGB(196, 18, 44),
			}),
		}) :: { ZoneKind },
	}),

	WORLD = table.freeze({
		CLEAR_DEFAULT_BASEPLATE = true,
	}),

	MAX_SWINGS_PER_SECOND = 8,
})
