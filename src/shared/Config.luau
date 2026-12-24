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

	-- Optional effects. Applied server-side; nil means the sword lacks it.
	-- Burn: damage per second for a duration, refreshed rather than stacked.
	burnDamagePerSecond: number?,
	burnDuration: number?,
	-- Lifesteal: fraction of damage dealt returned to the attacker.
	lifesteal: number?,

	-- Appearance. The sword model is assembled from parts at runtime, so
	-- these drive both the 3D weapon and its icon in the shop.
	-- The blade is two layers: a wide thin plate for the cutting edges, and a
	-- narrower thicker spine down the middle. Different colours on the two is
	-- what makes it read as a forged blade rather than a flat slab.
	edgeColor: Color3,
	edgeMaterial: Enum.Material,
	edgeReflectance: number,
	bladeColor: Color3,
	bladeMaterial: Enum.Material,
	guardColor: Color3,
	gripColor: Color3,
	gripBandColor: Color3,
	-- A jewel set in the middle of the crossguard; nil for none.
	gemColor: Color3?,
	glowColor: Color3?,
	-- Fire sword: flames and embers along the blade.
	flames: boolean?,
	-- Void sword: pale chips broken out of the cutting edge, and dark wisps.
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
			edgeColor = Color3.fromRGB(226, 230, 238),
			edgeMaterial = Enum.Material.Metal,
			edgeReflectance = 0.25,
			bladeColor = Color3.fromRGB(150, 156, 168),
			bladeMaterial = Enum.Material.Metal,
			guardColor = Color3.fromRGB(232, 182, 48),
			gripColor = Color3.fromRGB(58, 40, 30),
			gripBandColor = Color3.fromRGB(232, 182, 48),
			gemColor = nil,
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
			burnDamagePerSecond = 6,
			burnDuration = 4,
			edgeColor = Color3.fromRGB(255, 104, 36),
			edgeMaterial = Enum.Material.Neon,
			edgeReflectance = 0,
			bladeColor = Color3.fromRGB(92, 18, 16),
			bladeMaterial = Enum.Material.Metal,
			guardColor = Color3.fromRGB(70, 22, 18),
			gripColor = Color3.fromRGB(36, 14, 12),
			gripBandColor = Color3.fromRGB(176, 40, 30),
			gemColor = Color3.fromRGB(255, 150, 40),
			glowColor = Color3.fromRGB(255, 96, 32),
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
			lifesteal = 0.35,
			edgeColor = Color3.fromRGB(44, 42, 54),
			edgeMaterial = Enum.Material.Metal,
			edgeReflectance = 0.15,
			bladeColor = Color3.fromRGB(14, 14, 18),
			bladeMaterial = Enum.Material.Metal,
			guardColor = Color3.fromRGB(22, 22, 28),
			gripColor = Color3.fromRGB(26, 26, 32),
			gripBandColor = Color3.fromRGB(200, 204, 218),
			gemColor = Color3.fromRGB(168, 96, 255),
			glowColor = Color3.fromRGB(120, 60, 210),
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
		-- Centre to wall. The floor is twice this across.
		RADIUS = 150,
		-- Solid wall around the rim. The glass roof springs from the top of
		-- it, so raising this lifts the dome too.
		WALL_HEIGHT = 15,
		-- The safe plaza in the middle: no PvP either way. Step off it and you
		-- are fair game.
		PLAZA_RADIUS = 26,
		-- Roof density. Panels are generated per rib/segment cell, so these
		-- also set how smooth the glass looks. Part count is roughly
		-- ribs x segments x 2.
		DOME_RIBS = 24,
		DOME_SEGMENTS = 9,
	}),

	-- Time is earned every second you are alive, anywhere. Out on the floor
	-- the band you stand in multiplies it; further from safety pays more.
	-- Listed innermost first: the first band whose radius covers you wins.
	TIME = table.freeze({
		PER_SECOND = 1,
		RINGS = table.freeze({
			table.freeze({ radius = 75, multiplier = 1, color = Color3.fromRGB(236, 242, 250) }),
			table.freeze({ radius = 112, multiplier = 2, color = Color3.fromRGB(46, 140, 70) }),
			table.freeze({ radius = 150, multiplier = 3, color = Color3.fromRGB(168, 36, 44) }),
		}) :: { { radius: number, multiplier: number, color: Color3 } },
	}),

	-- Rare wings that turn up somewhere on the arena floor. Walk up and collect
	-- them and they sit on your back for the rest of the session, through
	-- deaths. Cosmetic only.
	WINGS = table.freeze({
		-- Seconds between rolls, and the chance each roll produces a pickup.
		-- Only one pickup exists at a time.
		ROLL_INTERVAL = 45,
		ROLL_CHANCE = 0.6,
		-- An uncollected pickup vanishes after this long.
		PICKUP_LIFETIME = 75,
		-- Tip to tip, in studs.
		SPAN = 6,
		-- `weight` is relative odds once a roll succeeds: Red turns up three
		-- times as often as Golden.
		KINDS = table.freeze({
			table.freeze({
				id = "Red",
				displayName = "Red Wings",
				rarity = "RARE",
				weight = 3,
				color = Color3.fromRGB(214, 34, 48),
				tipColor = Color3.fromRGB(255, 120, 110),
			}),
			table.freeze({
				id = "Golden",
				displayName = "Golden Wings",
				rarity = "LEGENDARY",
				weight = 1,
				color = Color3.fromRGB(240, 176, 40),
				tipColor = Color3.fromRGB(255, 236, 150),
			}),
		}) :: {
			{
				id: string,
				displayName: string,
				rarity: string,
				weight: number,
				color: Color3,
				tipColor: Color3,
			}
		},
	}),

	WORLD = table.freeze({
		CLEAR_DEFAULT_BASEPLATE = true,
	}),

	MAX_SWINGS_PER_SECOND = 8,
})
