--!strict
-- Time zones: glowing rings that appear on the snow for a while. Stand inside
-- one and the time you earn is multiplied.
--
--   Gold    2x  around the candy canes  25% a roll, up to 2, 60s each
--   Red     3x  out among the pines     15% a roll, 1 at a time, 30s
--   Purple  5x  anywhere on the snow    6.5% a roll, 1 at a time, 20s
--
-- (The numbers live in Config.ZONES.) A second zone of the same kind is aimed
-- at the far side of the arena from the first, so two gold zones are always
-- across the map from each other -- otherwise where they land is random.
--
-- The multiplier is worked out here from the player's position whenever
-- TimeService asks. There is no remote and nothing to claim: you get the bonus
-- because the server can see you standing in the ring.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local ArenaService = require(script.Parent:WaitForChild("ArenaService"))

local ZONES = Config.ZONES

type ZoneKind = Config.ZoneKind

type Zone = {
	kind: ZoneKind,
	center: Vector3,
	model: Model,
	expires: number,
	countdown: TextLabel,
}

local ZoneService = {}

local notice: RemoteEvent
local active: { Zone } = {}

local byId: { [string]: ZoneKind } = {}
for _, kind in ZONES.KINDS do
	byId[kind.id] = kind
end

-- Where each kind turns up, for the announcement.
local WHERE: { [string]: string } = {
	Gold = "by the candy canes",
	Red = "out among the trees",
	Purple = "somewhere on the snow",
	Black = "somewhere on the snow",
	BlackHole = "somewhere on the snow",
	Rainbow = "somewhere on the snow",
}

--------------------------------------------------------------------------------
-- Queries
--------------------------------------------------------------------------------

-- The best multiplier at a point: the highest of any zone covering it, or 1.
-- Zones that never expire, such as the one at the top of the parkour. Each
-- counts only within `height` studs of its centre, so standing on the snow
-- under a raised one earns nothing extra.
type FixedZone = { center: Vector3, radius: number, height: number, multiplier: number }
local fixed: { FixedZone } = {}

function ZoneService.addFixedZone(
	center: Vector3,
	radius: number,
	height: number,
	multiplier: number
)
	table.insert(
		fixed,
		{ center = center, radius = radius, height = height, multiplier = multiplier }
	)
end

function ZoneService.multiplierAt(position: Vector3): number
	local best = 1
	for _, zone in active do
		local flat = Vector3.new(position.X - zone.center.X, 0, position.Z - zone.center.Z)
		if flat.Magnitude <= zone.kind.radius and math.abs(position.Y - zone.center.Y) <= 12 then
			best = math.max(best, zone.kind.multiplier)
		end
	end
	for _, zone in fixed do
		local flat = Vector3.new(position.X - zone.center.X, 0, position.Z - zone.center.Z)
		if
			flat.Magnitude <= zone.radius
			and math.abs(position.Y - zone.center.Y) <= zone.height
		then
			best = math.max(best, zone.multiplier)
		end
	end
	return best
end

function ZoneService.countOf(id: string): number
	local count = 0
	for _, zone in active do
		if zone.kind.id == id then
			count += 1
		end
	end
	return count
end

-- Live zones, for the smoke test and anything else that wants to look.
function ZoneService.list(): { { id: string, center: Vector3, expires: number } }
	local out = {}
	for _, zone in active do
		table.insert(out, { id = zone.kind.id, center = zone.center, expires = zone.expires })
	end
	return out
end

--------------------------------------------------------------------------------
-- Building a zone
--------------------------------------------------------------------------------

local function part(
	name: string,
	size: Vector3,
	cframe: CFrame,
	color: Color3,
	parent: Instance
): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.CFrame = cframe
	p.Color = color
	p.Material = Enum.Material.Neon
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Parent = parent
	return p
end

local function stroke(label: TextLabel, thickness: number, color: Color3?)
	local outline = Instance.new("UIStroke")
	outline.Color = color or Color3.fromRGB(30, 18, 10)
	outline.Thickness = thickness
	outline.Transparency = 0.1
	outline.Parent = label
end

local RAINBOW = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 70, 70)),
	ColorSequenceKeypoint.new(0.17, Color3.fromRGB(255, 160, 50)),
	ColorSequenceKeypoint.new(0.33, Color3.fromRGB(255, 235, 70)),
	ColorSequenceKeypoint.new(0.5, Color3.fromRGB(80, 230, 110)),
	ColorSequenceKeypoint.new(0.67, Color3.fromRGB(70, 170, 255)),
	ColorSequenceKeypoint.new(0.83, Color3.fromRGB(150, 90, 255)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(255, 80, 200)),
})

local function rainbow(hue: number): Color3
	return Color3.fromHSV(hue % 1, 0.9, 1)
end

-- A ring of short bars round the middle of `frame`, in its flat (X-Z) plane.
-- `fill` is how much of each step a bar covers: 1 for an unbroken ring, less
-- for dashes. `color` gives a bar its colour from how far round it is (0 to
-- 1); `shimmer` marks the bars for the rainbow shimmer each client plays.
local function ringOf(
	name: string,
	frame: CFrame,
	radius: number,
	width: number,
	count: number,
	fill: number,
	color: (number) -> Color3,
	parent: Instance,
	shimmer: boolean?
): { Part }
	local made: { Part } = {}
	for step = 0, count - 1 do
		local around = step / count
		local a = around * math.pi * 2
		local half = (math.pi / count) * fill
		local p0 = frame * Vector3.new(math.cos(a - half) * radius, 0, math.sin(a - half) * radius)
		local p1 = frame * Vector3.new(math.cos(a + half) * radius, 0, math.sin(a + half) * radius)
		local bar = part(
			name,
			Vector3.new(width, 0.14, (p1 - p0).Magnitude + (if fill >= 1 then 0.04 else 0)),
			CFrame.lookAt((p0 + p1) / 2, p1, frame.UpVector),
			color(around),
			parent
		)
		if shimmer then
			bar:SetAttribute("RainbowHue", around)
		end
		table.insert(made, bar)
	end
	return made
end

-- A model of parts that each client spins slowly about the vertical through
-- `center` (WorldController), so it moves smoothly without the server sending
-- every frame.
local function spinner(center: Vector3, speed: number, parent: Instance): Model
	local spin = Instance.new("Model")
	spin.Name = "Spinner"
	spin:SetAttribute("SpinCenter", center)
	spin:SetAttribute("SpinSpeed", speed)
	spin.Parent = parent
	return spin
end

-- Dial dressing for a ring, since these are time zones: a thin bezel just
-- outside the ring, hour ticks just inside it (longer at the quarters), and a
-- clock hand sweeping slowly round a hub in the middle. Matte, not neon, so
-- it reads as crisp detail rather than more glow. `shimmer` runs it through
-- the rainbow with the rest of a rainbow ring.
function ZoneService.dial(
	floor: Vector3,
	radius: number,
	color: Color3,
	parent: Instance,
	shimmer: boolean?
)
	local flat = CFrame.new(floor)
	local function matte(bars: { Part }, transparency: number)
		for _, bar in bars do
			bar.Material = Enum.Material.SmoothPlastic
			bar.Transparency = transparency
		end
	end
	local function solid(): Color3
		return color
	end
	local pale = color:Lerp(Color3.new(1, 1, 1), 0.45)

	matte(
		ringOf(
			"Bezel",
			flat,
			radius + 0.45,
			0.14,
			math.max(28, math.floor(radius * 3)),
			1,
			solid,
			parent,
			shimmer
		),
		0.15
	)

	local ticks = 24
	for tick = 0, ticks - 1 do
		local around = tick / ticks
		local a = around * math.pi * 2
		local long = tick % 6 == 0
		local length = if long then 0.7 else 0.42
		local from = radius - 0.32
		local direction = Vector3.new(math.cos(a), 0, math.sin(a))
		local mid = floor + direction * (from - length / 2) + Vector3.new(0, 0.01, 0)
		local mark = part(
			"Tick",
			Vector3.new(if long then 0.2 else 0.12, 0.12, length),
			CFrame.lookAt(mid, mid + direction),
			if long then pale else color,
			parent
		)
		mark.Material = Enum.Material.SmoothPlastic
		if shimmer then
			mark:SetAttribute("RainbowHue", around)
		end
	end

	-- The hub, and the hand turning once every twelve seconds.
	local hub = part(
		"Hub",
		Vector3.new(0.16, 1, 1),
		CFrame.new(floor + Vector3.new(0, 0.03, 0)) * CFrame.Angles(0, 0, math.rad(90)),
		pale,
		parent
	)
	hub.Shape = Enum.PartType.Cylinder
	hub.Material = Enum.Material.SmoothPlastic
	local sweep = spinner(floor, math.pi * 2 / 12, parent)
	local reach = radius * 0.55
	local hand = part(
		"Hand",
		Vector3.new(0.22, 0.1, reach),
		CFrame.new(floor + Vector3.new(0, 0.02, -reach / 2 + 0.2)),
		pale,
		sweep
	)
	hand.Material = Enum.Material.SmoothPlastic
	local tail = part(
		"Hand",
		Vector3.new(0.22, 0.1, 0.9),
		CFrame.new(floor + Vector3.new(0, 0.02, 0.45)),
		pale,
		sweep
	)
	tail.Material = Enum.Material.SmoothPlastic
	if shimmer then
		for _, bit in { hub, hand, tail } do
			bit:SetAttribute("RainbowHue", 0)
		end
	end
end

local function buildZone(kind: ZoneKind, center: Vector3): (Model, TextLabel)
	local model = Instance.new("Model")
	model.Name = `{kind.id}TimeZone`
	model:SetAttribute("ZoneKind", kind.id)

	local radius = kind.radius
	local floor = center + Vector3.new(0, 0.16, 0)
	local flat = CFrame.new(floor)
	local style = kind.style or "Standard"
	-- The black zone needs light lettering and a darker tint to read.
	local dark = kind.color.R + kind.color.G + kind.color.B < 0.4
	local function solid(color: Color3): (number) -> Color3
		return function()
			return color
		end
	end

	-- The floor of the zone: a tint over the snow, plain plastic rather than
	-- neon, and no light.
	local fill = part(
		"Fill",
		Vector3.new(0.06, radius * 2, radius * 2),
		CFrame.new(floor - Vector3.new(0, 0.05, 0)) * CFrame.Angles(0, 0, math.rad(90)),
		if style == "BlackHole" then kind.deepColor else kind.color,
		model
	)
	fill.Material = Enum.Material.SmoothPlastic
	fill.Shape = Enum.PartType.Cylinder

	-- What the sparkles look like.
	local sparkleColor = ColorSequence.new(kind.color)
	local sparkleGlow = if dark then 0 else 0.6
	local sparkleRate = 3 + radius * 0.3

	if style == "BlackHole" then
		-- A black floor ringed in purple, three rings of dashes swirling at
		-- different speeds and both ways, and a dark sphere hanging over the
		-- middle with a tilted ring spinning round it.
		fill.Transparency = 0.05
		ringOf(
			"Ring",
			flat,
			radius,
			0.6,
			math.max(28, math.floor(radius * 2.6)),
			1,
			solid(kind.color),
			model
		)
		ringOf(
			"Dash",
			flat,
			radius - 1.6,
			0.45,
			16,
			0.55,
			solid(kind.color),
			spinner(floor, 1.4, model)
		)
		ringOf(
			"Dash",
			flat,
			radius * 0.62,
			0.4,
			12,
			0.5,
			solid(Color3.fromRGB(255, 70, 200)),
			spinner(floor, -2.2, model)
		)
		ringOf(
			"Dash",
			flat,
			radius * 0.32,
			0.35,
			8,
			0.5,
			solid(Color3.fromRGB(220, 180, 255)),
			spinner(floor, 3.4, model)
		)

		local heart = floor + Vector3.new(0, 4.5, 0)
		local core =
			part("Singularity", Vector3.new(5, 5, 5), CFrame.new(heart), Color3.new(0, 0, 0), model)
		core.Material = Enum.Material.SmoothPlastic
		core.Shape = Enum.PartType.Ball
		ringOf(
			"Disc",
			CFrame.new(heart) * CFrame.Angles(math.rad(18), 0, math.rad(10)),
			3.8,
			0.35,
			28,
			1,
			solid(Color3.fromRGB(255, 120, 230)),
			spinner(heart, 2.5, model)
		)
		ringOf(
			"Disc",
			CFrame.new(heart) * CFrame.Angles(math.rad(-28), 0, math.rad(-16)),
			4.6,
			0.25,
			32,
			0.7,
			solid(Color3.fromRGB(170, 110, 255)),
			spinner(heart, -1.7, model)
		)
		local field =
			part("Field", Vector3.new(7.2, 7.2, 7.2), CFrame.new(heart), kind.color, model)
		field.Shape = Enum.PartType.Ball
		field.Material = Enum.Material.ForceField
		ZoneService.dial(floor, radius, kind.color, model)

		sparkleColor = ColorSequence.new(Color3.fromRGB(150, 70, 255), Color3.fromRGB(30, 10, 60))
		sparkleGlow = 0.3
	elseif style == "Rainbow" then
		-- Rainbow everything, shimmering through the colours: the ring, two
		-- rings of dashes turning opposite ways, a halo above, and a tall beam
		-- of light in the middle.
		-- A night-sky floor, so the colours stand out against the snow.
		fill.Color = Color3.fromRGB(22, 16, 54)
		fill.Transparency = 0.3
		ringOf(
			"Ring",
			flat,
			radius,
			0.85,
			math.max(36, math.floor(radius * 2.6)),
			1,
			rainbow,
			model,
			true
		)
		ringOf("Dash", flat, radius - 1.8, 0.6, 18, 0.55, rainbow, spinner(floor, 0.9, model), true)
		ZoneService.dial(floor, radius, rainbow(0), model, true)
		ringOf(
			"Dash",
			flat,
			radius * 0.6,
			0.55,
			12,
			0.5,
			rainbow,
			spinner(floor, -1.5, model),
			true
		)

		local haloAt = floor + Vector3.new(0, 7, 0)
		ringOf(
			"Halo",
			CFrame.new(haloAt) * CFrame.Angles(math.rad(12), 0, 0),
			5,
			0.4,
			24,
			1,
			rainbow,
			spinner(haloAt, 1.2, model),
			true
		)

		local beam = part(
			"Beam",
			Vector3.new(36, 2.2, 2.2),
			CFrame.new(floor + Vector3.new(0, 18, 0)) * CFrame.Angles(0, 0, math.rad(90)),
			rainbow(0),
			model
		)
		beam.Shape = Enum.PartType.Cylinder
		beam.Transparency = 0.55
		beam:SetAttribute("RainbowHue", 0)
		local core = part(
			"BeamCore",
			Vector3.new(36, 0.8, 0.8),
			CFrame.new(floor + Vector3.new(0, 18, 0)) * CFrame.Angles(0, 0, math.rad(90)),
			Color3.new(1, 1, 1),
			model
		)
		core.Shape = Enum.PartType.Cylinder
		core.Transparency = 0.3

		sparkleColor = RAINBOW
		sparkleGlow = 1
		sparkleRate = 14
	else
		-- One thin, unbroken ring, a soft tint, and a ring of dashes just
		-- inside the edge, circling slowly.
		fill.Transparency = if dark then 0.12 else 0.8
		ringOf(
			"Ring",
			flat,
			radius,
			0.5,
			math.max(28, math.floor(radius * 2.6)),
			1,
			solid(kind.color),
			model
		)
		ringOf(
			"Dash",
			flat,
			radius - 1.4,
			0.42,
			14,
			0.55,
			solid(kind.color),
			spinner(floor, 0.5, model)
		)
		ZoneService.dial(
			floor,
			radius,
			if dark then Color3.fromRGB(200, 200, 212) else kind.color,
			model
		)
	end

	-- A few sparkles rising out of it. A visual effect: Settings can turn
	-- them off.
	local emitter = part(
		"Sparkles",
		Vector3.new(radius * 1.6, 0.2, radius * 1.6),
		CFrame.new(floor),
		kind.color,
		model
	)
	emitter.Transparency = 1

	local sparkles = Instance.new("ParticleEmitter")
	sparkles.Rate = sparkleRate
	sparkles.Lifetime = NumberRange.new(1.2, 2.2)
	sparkles.Speed = NumberRange.new(1.5, 3.5)
	sparkles.EmissionDirection = Enum.NormalId.Top
	sparkles.SpreadAngle = Vector2.new(8, 8)
	sparkles.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.22),
		NumberSequenceKeypoint.new(1, 0),
	})
	sparkles.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.1),
		NumberSequenceKeypoint.new(1, 1),
	})
	sparkles.Color = sparkleColor
	sparkles.LightEmission = sparkleGlow
	sparkles:SetAttribute("VisualEffect", true)
	sparkles.Parent = emitter

	-- The sign: an hourglass, a big gradient title, and a countdown.
	local anchor = part(
		"SignAnchor",
		Vector3.new(0.2, 0.2, 0.2),
		CFrame.new(floor + Vector3.new(0, 8 + radius * 0.2, 0)),
		kind.color,
		model
	)
	anchor.Transparency = 1

	local sign = Instance.new("BillboardGui")
	sign.Name = "Sign"
	sign.Size = UDim2.fromScale(18, 5.8)
	sign.MaxDistance = 420
	sign.LightInfluence = 0
	sign.Adornee = anchor
	sign.Parent = anchor

	local icon = Instance.new("TextLabel")
	icon.Name = "Icon"
	icon.BackgroundTransparency = 1
	icon.Size = UDim2.fromScale(1, 0.3)
	icon.Font = Enum.Font.GothamBold
	icon.TextScaled = true
	icon.TextColor3 = if dark then Color3.fromRGB(235, 235, 240) else kind.color
	icon.Text = "⏳"
	icon.Parent = sign

	local title = Instance.new("TextLabel")
	title.Name = "Title"
	title.BackgroundTransparency = 1
	title.Position = UDim2.fromScale(0, 0.28)
	title.Size = UDim2.fromScale(1, 0.44)
	title.Font = Enum.Font.FredokaOne
	title.TextScaled = true
	title.TextColor3 = Color3.new(1, 1, 1)
	title.Text = `{kind.title} ZONE`
	title.Parent = sign
	stroke(title, 3, if dark or style == "BlackHole" then Color3.fromRGB(235, 235, 240) else nil)

	-- Light at the top fading to the deep colour, like the reference signs.
	-- The black zone is black all the way down, outlined in white; the
	-- rainbow zone is a rainbow that turns.
	local gradient = Instance.new("UIGradient")
	if style == "Rainbow" then
		gradient.Color = RAINBOW
		gradient:SetAttribute("RainbowShift", true)
	elseif dark then
		gradient.Color = ColorSequence.new(Color3.fromRGB(60, 60, 68), kind.deepColor)
	else
		gradient.Color = ColorSequence.new(kind.color, kind.deepColor)
	end
	if style ~= "Rainbow" then
		gradient.Rotation = 90
	end
	gradient.Parent = title

	local countdown = Instance.new("TextLabel")
	countdown.Name = "Countdown"
	countdown.BackgroundTransparency = 1
	countdown.Position = UDim2.fromScale(0, 0.72)
	countdown.Size = UDim2.fromScale(1, 0.26)
	countdown.Font = Enum.Font.GothamBold
	countdown.TextScaled = true
	countdown.TextColor3 = Color3.fromRGB(245, 245, 250)
	countdown.Text = ""
	countdown.Parent = sign
	stroke(countdown, 2)

	return model, countdown
end

--------------------------------------------------------------------------------
-- Placement
--------------------------------------------------------------------------------

local function angleBetween(a: number, b: number): number
	local d = (a - b) % (math.pi * 2)
	return math.min(d, math.pi * 2 - d)
end

-- A spot in this kind's band that keeps clear of every live zone and, for
-- zones of the same kind, at least `apart` radians round the arena from them.
-- Somewhere for a zone, clear of the others. `relaxed` (the owner spawning
-- one) drops the rule that two of a kind sit across the map from each other.
local function findSpot(kind: ZoneKind, relaxed: boolean): Vector3?
	local siblings: { number } = {}
	for _, zone in active do
		if zone.kind.id == kind.id and not relaxed then
			table.insert(siblings, ArenaService.angleOf(zone.center))
		end
	end

	-- With a sibling out there, aim at the opposite side of the arena and
	-- allow only angles that keep `apart` from it. With none, anywhere.
	local aim: number? = nil
	local spread: number? = nil
	if #siblings > 0 then
		aim = siblings[1] + math.pi
		spread = math.pi - kind.apart
	end

	for _ = 1, 30 do
		local spot =
			ArenaService.randomSpotInBand(kind.band[1], kind.band[2], kind.radius + 3, aim, spread)
		if not spot then
			continue
		end

		local ok = true
		for _, zone in active do
			if (spot - zone.center).Magnitude < kind.radius + zone.kind.radius + 6 then
				ok = false
				break
			end
			if
				not relaxed
				and zone.kind.id == kind.id
				and angleBetween(ArenaService.angleOf(spot), ArenaService.angleOf(zone.center))
					< kind.apart
			then
				ok = false
				break
			end
		end

		if ok then
			return spot
		end
	end

	return nil
end

--------------------------------------------------------------------------------
-- Spawning and expiry
--------------------------------------------------------------------------------

local function remove(zone: Zone)
	local index = table.find(active, zone)
	if index then
		table.remove(active, index)
	end
	zone.model:Destroy()
end

local function countdownText(zone: Zone, left: number): string
	return `+{zone.kind.multiplier} TIME/s  ·  {left}s`
end

-- Places a zone of the given kind on the floor. Returns its model, or nil if
-- that kind is at its cap or there is no room. `spawnedBy` is the owner, from
-- the Ring Spawn tab: their zones may go past a kind's cap (not past
-- MAX_TOTAL), and the whole server is told who spawned it. The owner-only
-- kinds appear no other way.
function ZoneService.spawnZone(id: string, spawnedBy: Player?): Model?
	local kind = byId[id]
	if not kind or #active >= ZONES.MAX_TOTAL then
		return nil
	end
	if not spawnedBy and (kind.ownerOnly or ZoneService.countOf(id) >= kind.maxActive) then
		return nil
	end

	local folder = ArenaService.arenaFolder()
	if not folder then
		return nil
	end

	local spot = findSpot(kind, spawnedBy ~= nil)
	if not spot then
		return nil
	end

	local model, countdown = buildZone(kind, spot)
	local zone: Zone = {
		kind = kind,
		center = spot,
		model = model,
		expires = os.clock() + kind.lifetime,
		countdown = countdown,
	}
	countdown.Text = countdownText(zone, kind.lifetime)
	model.Parent = folder
	table.insert(active, zone)

	local where = WHERE[kind.id] or "on the snow"
	if spawnedBy then
		notice:FireAllClients(`👑 {spawnedBy.DisplayName} spawned a {kind.title} zone {where}!`)
	else
		notice:FireAllClients(`A {kind.title} zone appeared {where}!`)
	end
	return model
end

-- Once a second: count every zone down and clear the expired ones.
local function tick()
	local now = os.clock()
	-- Walk a copy, since remove() edits `active`.
	for _, zone in table.clone(active) do
		local left = math.ceil(zone.expires - now)
		if left <= 0 then
			remove(zone)
		else
			zone.countdown.Text = countdownText(zone, left)
		end
	end
end

-- Each kind rolls on its own odds.
local function roll()
	for _, kind in ZONES.KINDS do
		if ZoneService.countOf(kind.id) < kind.maxActive and math.random() < kind.chance then
			ZoneService.spawnZone(kind.id)
		end
	end
end

--------------------------------------------------------------------------------
-- Lifecycle
--------------------------------------------------------------------------------

function ZoneService.init()
	notice = Remotes.get("Notice")
end

function ZoneService.start()
	task.spawn(function()
		local sinceRoll = 0
		while true do
			task.wait(1)
			sinceRoll += 1

			local ok, err = pcall(function(): string?
				tick()
				if sinceRoll >= ZONES.ROLL_INTERVAL then
					sinceRoll = 0
					roll()
				end
				return nil
			end)
			if not ok then
				warn(`[SwordArena] time zone tick failed: {err}`)
			end
		end
	end)
end

return ZoneService
