--!strict
-- Tunable gameplay values.
--
-- NOTE: this module lives in ReplicatedStorage, so clients can read it.
-- Nothing secret goes here, and the server never trusts a client-sent value
-- just because it matches something in this file. Prices in particular are
-- re-read server-side on every purchase.

export type SwordId = "Regular" | "Fire" | "Void" | "Galaxy" | "Time" | "Owner"

-- Crescent: both arms sweep toward the blade, like the classic Roblox sword.
-- Twisted:  one arm sweeps toward the blade and the other toward the pommel.
-- Cross:    a straight bar with short square quillons at each end.
-- Clock:    a clock face at the centre, short straight quillons with gears.
-- Wings:    layered feathers sweeping up toward the blade on each side.
export type GuardStyle = "Crescent" | "Twisted" | "Cross" | "Clock" | "Wings"

export type SwordStats = {
	id: SwordId,
	displayName: string,
	tagline: string,
	-- Time needed to unlock. 0 means everyone owns it from the start.
	cost: number,
	-- Only the owner can hold it. Never sold, never saved as owned.
	ownerOnly: boolean?,

	slashDamage: number,
	lungeDamage: number,
	slashCooldown: number,
	lungeCooldown: number,
	-- Full size of the box swept in front of the attacker, in studs.
	hitboxSize: Vector3,
	-- How far forward from the attacker's torso the hitbox is centred.
	hitboxReach: number,

	-- Optional effects. Applied server-side; nil means the sword lacks it.
	-- No sword uses them at the moment. Every sword but the owner's hits the
	-- same: half your health a hit, so two hits kill, and a double tap kills
	-- outright. Galaxy and Time only reach a little further. The Owner Sword
	-- kills in one hit.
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
	ridgeMaterial: Enum.Material?,
	-- The sharpened edges, a shade off the blade so they catch the eye.
	edgeColor: Color3?,
	edgeMaterial: Enum.Material?,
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
	-- The streak the blade leaves through the air during a swing, and the
	-- colour of the sparks when it connects.
	trailColor: Color3,
	-- Fire sword: flames and embers along the blade.
	flames: boolean?,
	-- Void sword: pale cracks breaking across the blade, and dark wisps.
	cracks: boolean?,
	crackColor: Color3?,
	-- Galaxy sword: tiny stars on both faces, and stardust.
	stars: boolean?,
	-- Time sword: tick marks across the blade, like a clock's.
	ticks: boolean?,
	-- A bright bevel line just inside both edges, on both faces.
	edgeLine: Color3?,
	edgeLineMaterial: Enum.Material?,
	-- A small gem at the very end of the pommel.
	pommelGem: Color3?,
	-- Fire sword: glowing molten veins down both faces.
	veins: Color3?,
	-- Galaxy sword: faint clouds of colour among the stars.
	nebula: boolean?,
	-- A gem in the middle of the guard (not on the clock guard).
	gemColor: Color3?,
	-- Owner sword: golden sparkles and the OWNER tag.
	sparkles: Color3?,
	ownerTag: boolean?,
}

local function sword(stats: SwordStats): SwordStats
	return table.freeze(stats)
end

export type OrbTier = {
	name: string,
	-- The smallest and largest value with this colour.
	from: number,
	to: number,
	-- How often this colour is picked, relative to the others.
	weight: number,
	color: Color3,
}

export type ZoneKind = {
	id: string,
	title: string,
	multiplier: number,
	-- Chance this kind appears on each roll.
	chance: number,
	maxActive: number,
	-- Seconds a zone lasts.
	lifetime: number,
	-- Centre to ring, in studs.
	radius: number,
	-- Inner and outer limit of where it may appear, as fractions of the arena
	-- radius.
	band: { number },
	-- Minimum angle between two zones of this kind, in radians.
	apart: number,
	color: Color3,
	deepColor: Color3,
	-- How it looks. Standard: one ring, a tint and circling dashes.
	-- BlackHole: a black floor, rings swirling both ways, a dark sphere.
	-- Rainbow: rainbow rings cycling through the colours, and a beam of light.
	style: ("Standard" | "BlackHole" | "Rainbow")?,
	-- Never rolls by itself; only the owner can spawn it.
	ownerOnly: boolean?,
}

export type AbilityInfo = {
	id: string,
	name: string,
	icon: string,
	key: Enum.KeyCode,
	keyLabel: string,
	-- Seconds before it can be used again.
	cooldown: number,
	description: string,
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
			slashDamage = 50,
			lungeDamage = 100,
			slashCooldown = 0.5,
			lungeCooldown = 1.1,
			hitboxSize = Vector3.new(4, 5, 7),
			hitboxReach = 3.5,
			bladeColor = Color3.fromRGB(188, 194, 204),
			bladeMaterial = Enum.Material.Metal,
			bladeReflectance = 0.2,
			ridgeColor = Color3.fromRGB(228, 232, 240),
			edgeColor = Color3.fromRGB(222, 228, 238),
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
			trailColor = Color3.fromRGB(236, 242, 255),
			edgeLine = Color3.fromRGB(248, 250, 255),
			pommelGem = Color3.fromRGB(70, 140, 255),
			gemColor = Color3.fromRGB(70, 140, 255),
		}),
		-- Crimson all over, with a guard that twists one way up and one way
		-- down.
		sword({
			id = "Fire",
			displayName = "Fire Sword",
			tagline = "A blade that burns. Same power as the classic.",
			cost = 500,
			slashDamage = 50,
			lungeDamage = 100,
			slashCooldown = 0.5,
			lungeCooldown = 1.1,
			hitboxSize = Vector3.new(4, 5, 7),
			hitboxReach = 3.5,
			bladeColor = Color3.fromRGB(120, 18, 24),
			bladeMaterial = Enum.Material.Metal,
			bladeReflectance = 0.15,
			ridgeColor = Color3.fromRGB(255, 112, 40),
			ridgeMaterial = Enum.Material.Neon,
			edgeColor = Color3.fromRGB(196, 46, 34),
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
			glowColor = nil,
			trailColor = Color3.fromRGB(255, 120, 40),
			edgeLine = Color3.fromRGB(255, 150, 60),
			veins = Color3.fromRGB(255, 120, 30),
			pommelGem = Color3.fromRGB(255, 130, 40),
			gemColor = Color3.fromRGB(255, 110, 30),
			flames = true,
		}),
		-- Black, broad and long, with pale cracks across the blade and a plain
		-- cross guard.
		sword({
			id = "Void",
			displayName = "Void Sword",
			tagline = "Cracked black steel. Same power as the classic.",
			cost = 1500,
			slashDamage = 50,
			lungeDamage = 100,
			slashCooldown = 0.5,
			lungeCooldown = 1.1,
			hitboxSize = Vector3.new(4, 5, 7),
			hitboxReach = 3.5,
			bladeColor = Color3.fromRGB(24, 24, 28),
			bladeMaterial = Enum.Material.Metal,
			bladeReflectance = 0.1,
			ridgeColor = Color3.fromRGB(52, 52, 60),
			edgeColor = Color3.fromRGB(58, 44, 84),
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
			trailColor = Color3.fromRGB(150, 90, 255),
			edgeLine = Color3.fromRGB(170, 90, 255),
			edgeLineMaterial = Enum.Material.Neon,
			pommelGem = Color3.fromRGB(150, 70, 255),
			gemColor = Color3.fromRGB(150, 70, 255),
			cracks = true,
			crackColor = Color3.fromRGB(240, 242, 248),
		}),
		-- Deep indigo with tiny stars on both faces, a violet glowing ridge
		-- and a silver crescent guard. Reaches a little further.
		sword({
			id = "Galaxy",
			displayName = "Galaxy Sword",
			tagline = "Full of stars. A little more reach.",
			cost = 3000,
			slashDamage = 50,
			lungeDamage = 100,
			slashCooldown = 0.5,
			lungeCooldown = 1.1,
			hitboxSize = Vector3.new(4, 5, 8),
			hitboxReach = 4,
			bladeColor = Color3.fromRGB(30, 22, 74),
			bladeMaterial = Enum.Material.SmoothPlastic,
			bladeReflectance = 0.12,
			ridgeColor = Color3.fromRGB(196, 150, 255),
			ridgeMaterial = Enum.Material.Neon,
			edgeColor = Color3.fromRGB(104, 66, 196),
			edgeMaterial = Enum.Material.SmoothPlastic,
			bladeLength = 3.7,
			bladeWidth = 0.8,
			tipWidth = 0.5,
			tipLength = 1,
			guardStyle = "Crescent",
			guardColor = Color3.fromRGB(176, 170, 220),
			gripLength = 1.2,
			gripColor = Color3.fromRGB(34, 26, 70),
			gripBandColor = Color3.fromRGB(120, 92, 200),
			pommelStyle = "Ball",
			pommelColor = Color3.fromRGB(176, 170, 220),
			glowColor = nil,
			trailColor = Color3.fromRGB(150, 120, 255),
			edgeLine = Color3.fromRGB(205, 180, 255),
			edgeLineMaterial = Enum.Material.Neon,
			nebula = true,
			pommelGem = Color3.fromRGB(110, 230, 255),
			stars = true,
			gemColor = Color3.fromRGB(110, 230, 255),
		}),
		-- Polished brass with clock ticks down the blade and a clock face for
		-- a guard. The most reach of any sword.
		sword({
			id = "Time",
			displayName = "Time Sword",
			tagline = "Ticks like a clock. The most reach.",
			cost = 5500,
			slashDamage = 50,
			lungeDamage = 100,
			slashCooldown = 0.5,
			lungeCooldown = 1.1,
			hitboxSize = Vector3.new(4, 5, 8.5),
			hitboxReach = 4.25,
			bladeColor = Color3.fromRGB(206, 170, 92),
			bladeMaterial = Enum.Material.Metal,
			bladeReflectance = 0.2,
			ridgeColor = Color3.fromRGB(124, 88, 42),
			edgeColor = Color3.fromRGB(244, 226, 172),
			bladeLength = 3.7,
			bladeWidth = 0.8,
			tipWidth = 0.52,
			tipLength = 0.95,
			guardStyle = "Clock",
			guardColor = Color3.fromRGB(196, 150, 64),
			gripLength = 1.2,
			gripColor = Color3.fromRGB(70, 44, 24),
			gripBandColor = Color3.fromRGB(196, 150, 64),
			pommelStyle = "Cap",
			pommelColor = Color3.fromRGB(196, 150, 64),
			glowColor = nil,
			trailColor = Color3.fromRGB(255, 220, 130),
			pommelGem = Color3.fromRGB(255, 196, 90),
			ticks = true,
		}),
		-- Only Nickibadbae23 holds this one: a pearl blade with glowing gold
		-- edges, golden wings for a guard, a ruby at the heart, and the OWNER
		-- tag floating over it. Kills in one hit, and has six abilities.
		sword({
			id = "Owner",
			displayName = "Owner Sword",
			tagline = "Only the owner holds this one. One hit kills.",
			cost = 0,
			ownerOnly = true,
			slashDamage = 100,
			lungeDamage = 100,
			slashCooldown = 0.5,
			lungeCooldown = 1.1,
			hitboxSize = Vector3.new(4, 5, 7),
			hitboxReach = 3.5,
			bladeColor = Color3.fromRGB(242, 238, 228),
			bladeMaterial = Enum.Material.SmoothPlastic,
			bladeReflectance = 0.15,
			ridgeColor = Color3.fromRGB(232, 186, 70),
			edgeColor = Color3.fromRGB(255, 212, 96),
			edgeMaterial = Enum.Material.Neon,
			bladeLength = 3.8,
			bladeWidth = 0.84,
			tipWidth = 0.52,
			tipLength = 1.05,
			guardStyle = "Wings",
			guardColor = Color3.fromRGB(232, 186, 70),
			gripLength = 1.25,
			gripColor = Color3.fromRGB(140, 18, 30),
			gripBandColor = Color3.fromRGB(232, 186, 70),
			pommelStyle = "Ball",
			pommelColor = Color3.fromRGB(232, 186, 70),
			glowColor = nil,
			trailColor = Color3.fromRGB(255, 214, 110),
			pommelGem = Color3.fromRGB(230, 30, 50),
			gemColor = Color3.fromRGB(230, 30, 50),
			sparkles = Color3.fromRGB(255, 220, 120),
			ownerTag = true,
		}),
	}) :: { SwordStats },

	DEFAULT_SWORD = "Regular" :: SwordId,

	-- Classic Roblox sword sounds. Optional: if one fails to load the game
	-- still plays, just quieter. There are no animation assets -- the swing is
	-- animated in code (SwordController), which works on R6 and R15 alike.
	ASSETS = table.freeze({
		SOUND_SLASH = "rbxassetid://12222216",
		SOUND_LUNGE = "rbxassetid://12222208",
		SOUND_UNSHEATH = "rbxassetid://12222225",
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

	-- Time zones: glowing rings that appear on the snow for a while. Stand
	-- inside one to multiply the time you earn. Each kind rolls on its own
	-- every ROLL_INTERVAL seconds.
	--
	-- `band` is where a kind may appear, as fractions of the arena radius:
	-- gold around the candy canes (0.6), red out among the pines (0.86),
	-- purple anywhere on the open snow.
	-- Zones of the same kind keep at least `apart` radians between them, so a
	-- second gold zone always turns up on the far side of the map.
	ZONES = table.freeze({
		ROLL_INTERVAL = 15,
		KINDS = table.freeze({
			table.freeze({
				id = "Gold",
				title = "2X TIME",
				multiplier = 2,
				chance = 0.25,
				maxActive = 2,
				lifetime = 60,
				radius = 16,
				band = table.freeze({ 0.48, 0.72 }),
				apart = math.rad(135),
				color = Color3.fromRGB(255, 206, 46),
				deepColor = Color3.fromRGB(255, 140, 20),
			}),
			table.freeze({
				id = "Red",
				title = "3X TIME",
				multiplier = 3,
				chance = 0.15,
				maxActive = 1,
				lifetime = 30,
				radius = 15,
				band = table.freeze({ 0.8, 0.9 }),
				apart = math.rad(135),
				color = Color3.fromRGB(255, 64, 78),
				deepColor = Color3.fromRGB(196, 18, 44),
			}),
			-- The rarest: anywhere on the open snow, one at a time, and gone
			-- quickly.
			table.freeze({
				id = "Purple",
				title = "5X TIME",
				multiplier = 5,
				chance = 0.065,
				maxActive = 1,
				lifetime = 20,
				radius = 15,
				band = table.freeze({ 0.38, 0.9 }),
				apart = math.rad(135),
				color = Color3.fromRGB(196, 110, 255),
				deepColor = Color3.fromRGB(118, 36, 214),
			}),
			-- Rarer still: pitch black, anywhere on the snow, 15 seconds.
			table.freeze({
				id = "Black",
				title = "10X TIME",
				multiplier = 10,
				chance = 0.02,
				maxActive = 1,
				lifetime = 15,
				radius = 15,
				band = table.freeze({ 0.38, 0.9 }),
				apart = math.rad(135),
				color = Color3.fromRGB(20, 20, 24),
				deepColor = Color3.fromRGB(0, 0, 0),
			}),
			-- Owner only, from the Ring Spawn tab: a black hole.
			table.freeze({
				id = "BlackHole",
				title = "100X BLACK HOLE",
				multiplier = 100,
				chance = 0,
				maxActive = 1,
				lifetime = 30,
				radius = 16,
				band = table.freeze({ 0.38, 0.9 }),
				apart = math.rad(135),
				color = Color3.fromRGB(150, 70, 255),
				deepColor = Color3.fromRGB(12, 4, 24),
				style = "BlackHole",
				ownerOnly = true,
			}),
			-- Owner only: the rainbow zone.
			table.freeze({
				id = "Rainbow",
				title = "1500X RAINBOW",
				multiplier = 1500,
				chance = 0,
				maxActive = 1,
				lifetime = 20,
				radius = 18,
				band = table.freeze({ 0.38, 0.9 }),
				apart = math.rad(135),
				color = Color3.fromRGB(255, 255, 255),
				deepColor = Color3.fromRGB(255, 90, 210),
				style = "Rainbow",
				ownerOnly = true,
			}),
		}) :: { ZoneKind },
		-- The most zones there can be at once, counting the owner's.
		MAX_TOTAL = 12,
	}),

	-- Time orbs: floating on the snow now and then. Walk into one to take the
	-- time inside it. Four colours, cheapest first: white (50 at most), green,
	-- purple (always 500) and black. The cheaper the colour, the more often it
	-- turns up. Every ROLL_INTERVAL seconds there is a CHANCE of an orb, and
	-- the weights are each colour's share of it in percent of a roll: white
	-- 18.5%, green 14.9%, purple 9.5% and black 2.1% (each was 5 points less
	-- but black, which stays where it was).
	ORBS = table.freeze({
		ROLL_INTERVAL = 15,
		CHANCE = 0.45,
		MAX_ACTIVE = 4,
		LIFETIME = 90,
		MAX_VALUE = 1500,
		-- From the orb's centre, checked on the server when it is touched.
		PICKUP_RANGE = 7,
		-- Ascending. An orb's value is picked within its colour's range, in
		-- tens; `weight` is how often each colour is picked.
		TIERS = table.freeze({
			table.freeze({
				name = "White",
				from = 10,
				to = 50,
				weight = 18.5,
				color = Color3.fromRGB(236, 242, 255),
			}),
			table.freeze({
				name = "Green",
				from = 60,
				to = 490,
				weight = 14.9,
				color = Color3.fromRGB(96, 222, 120),
			}),
			table.freeze({
				name = "Purple",
				from = 500,
				to = 500,
				weight = 9.5,
				color = Color3.fromRGB(176, 96, 255),
			}),
			table.freeze({
				name = "Black",
				from = 600,
				to = 1500,
				weight = 2.1,
				color = Color3.fromRGB(22, 22, 26),
			}),
		}) :: { OrbTier },
	}),

	-- Owner commands. Checked by UserId on the server: the username is looked
	-- up once at startup. Add more UserIds to OWNER_USER_IDS to give another
	-- account the same powers.
	ADMIN = table.freeze({
		OWNER_USERNAME = "Nickibadbae23",
		OWNER_USER_IDS = table.freeze({}) :: { number },
		-- Largest amount a single command can give or set.
		MAX_AMOUNT = 1e12,
	}),

	-- The bank, opened from the BANK tab. Time you carry is lost when you die
	-- (whoever killed you takes it); banked time is safe.
	BANK = table.freeze({
		-- No deposits for this long after being hit, so you cannot bank your
		-- way out of a fight you are losing.
		COMBAT_LOCK = 10,
		-- Smallest gap between two bank requests from one player.
		MIN_REQUEST_GAP = 0.2,
		-- Largest single deposit or withdrawal.
		MAX_AMOUNT = 1e15,
	}),

	-- The Owner Sword's abilities: buttons on the left of the screen while the
	-- owner holds the Owner Sword, and these keys. Only the owner can use them;
	-- the server checks that, the sword and the cooldowns. Nobody standing on
	-- the plaza, or under spawn protection, is ever touched.
	ABILITIES = table.freeze({
		LIST = table.freeze({
			table.freeze({
				id = "Judgement",
				name = "Judgement",
				icon = "🌟",
				key = Enum.KeyCode.Z,
				keyLabel = "Z",
				cooldown = 15,
				description = "Pillars of light strike every enemy within 60 studs. Instant kill.",
			}),
			table.freeze({
				id = "BlackHole",
				name = "Black Hole",
				icon = "🌀",
				key = Enum.KeyCode.X,
				keyLabel = "X",
				cooldown = 12,
				description = "A black hole ahead pulls everyone in for 3 seconds, then crushes them.",
			}),
			table.freeze({
				id = "TimeStop",
				name = "Time Stop",
				icon = "⏱️",
				key = Enum.KeyCode.C,
				keyLabel = "C",
				cooldown = 20,
				description = "Every enemy on the map freezes for 5 seconds.",
			}),
			table.freeze({
				id = "Inferno",
				name = "Inferno",
				icon = "🔥",
				key = Enum.KeyCode.V,
				keyLabel = "V",
				cooldown = 8,
				description = "A wall of fire burns everything in front of you. Instant kill.",
			}),
			table.freeze({
				id = "Assassinate",
				name = "Assassinate",
				icon = "🗡️",
				key = Enum.KeyCode.B,
				keyLabel = "B",
				cooldown = 4,
				description = "Teleport behind the nearest enemy within 80 studs and finish them.",
			}),
			table.freeze({
				id = "Ascension",
				name = "Ascension",
				icon = "👑",
				key = Enum.KeyCode.N,
				keyLabel = "N",
				cooldown = 25,
				description = "Invincible and twice as fast for 10 seconds.",
			}),
		}) :: { AbilityInfo },
		-- Enough to kill anyone.
		KILL_DAMAGE = 1000,
		JUDGEMENT_RANGE = 60,
		BLACK_HOLE_DISTANCE = 25,
		BLACK_HOLE_PULL_RADIUS = 30,
		BLACK_HOLE_KILL_RADIUS = 10,
		BLACK_HOLE_SECONDS = 3,
		BLACK_HOLE_PULL_SPEED = 40,
		TIME_STOP_SECONDS = 5,
		INFERNO_RANGE = 40,
		-- Half the width of the fire, in degrees either side of straight ahead.
		INFERNO_ANGLE = 35,
		ASSASSINATE_RANGE = 80,
		ASCENSION_SECONDS = 10,
		ASCENSION_SPEED = 2,
	}),

	-- The SETTINGS tab.
	SETTINGS = table.freeze({
		FOV_MIN = 50,
		FOV_MAX = 120,
		FOV_DEFAULT = 70,
		-- The auto clicker does a double-click -- a full heavy swing -- each time
		-- the sword is ready, and never clicks more than this many times a
		-- second.
		AUTO_CLICK_MAX_CPS = 3,
	}),

	-- Saving. Carried time, banked time, kills, and owned swords are kept
	-- between visits.
	SAVE = table.freeze({
		STORE_NAME = "SwordArenaPlayers_v1",
		-- Studio playtests save to a separate store, so testing can never
		-- touch real players' saves.
		STUDIO_STORE_NAME = "SwordArenaPlayers_Studio_v1",
		AUTOSAVE_SECONDS = 60,
		-- A lock older than this belongs to a server that died without
		-- releasing it, and can be taken over.
		LOCK_STALE_SECONDS = 180,
		LOAD_ATTEMPTS = 5,
		SAVE_ATTEMPTS = 5,
	}),

	-- The parkour world: through a doorway in the ice wall at the far end of
	-- the dome, opposite the sword stall, out into the sky, where the course
	-- winds up a giant tree. A zone that never ends waits on top. Fall, or
	-- touch the lava, and you die.
	PARKOUR = table.freeze({
		MULTIPLIER = 20,
		-- Radius of the zone on the top platform.
		ZONE_RADIUS = 5.5,
		-- The doorway through the dome wall.
		DOOR_WIDTH = 10,
		DOOR_HEIGHT = 11,
		-- The open air the course sits in, past the doorway, which counts as
		-- part of the arena: either side of the doorway's middle, how far out
		-- from the wall, and how high above the floor.
		AREA_HALF_WIDTH = 50,
		AREA_LENGTH = 70,
		AREA_HEIGHT = 85,
		-- Anyone this far below the dome's floor has fallen, and dies.
		FALL_DEPTH = 25,
		-- No tree stands this close to the doorway, so nothing blocks it.
		TREE_CLEARANCE = 32,
	}),

	WORLD = table.freeze({
		CLEAR_DEFAULT_BASEPLATE = true,
	}),

	MAX_SWINGS_PER_SECOND = 8,
	-- No two swings closer together than this, whatever they are. A real
	-- double-click is well over this apart; a slash and a heavy strike sent in
	-- the same instant -- which a bug once did on every click -- is not.
	MIN_SWING_GAP = 0.1,
})
