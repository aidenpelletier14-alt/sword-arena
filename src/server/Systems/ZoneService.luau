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
}

--------------------------------------------------------------------------------
-- Queries
--------------------------------------------------------------------------------

-- The best multiplier at a point: the highest of any zone covering it, or 1.
function ZoneService.multiplierAt(position: Vector3): number
	local best = 1
	for _, zone in active do
		local flat = Vector3.new(position.X - zone.center.X, 0, position.Z - zone.center.Z)
		if flat.Magnitude <= zone.kind.radius and math.abs(position.Y - zone.center.Y) <= 12 then
			best = math.max(best, zone.kind.multiplier)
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

local function buildZone(kind: ZoneKind, center: Vector3): (Model, TextLabel)
	local model = Instance.new("Model")
	model.Name = `{kind.id}TimeZone`
	model:SetAttribute("ZoneKind", kind.id)

	local radius = kind.radius
	local floor = center + Vector3.new(0, 0.16, 0)
	-- The black zone needs light lettering and a darker tint to read.
	local dark = kind.color.R + kind.color.G + kind.color.B < 0.4

	-- The edge: one thin, unbroken ring.
	local segments = math.max(28, math.floor(radius * 2.6))
	for step = 0, segments - 1 do
		local a0 = step / segments * math.pi * 2
		local a1 = (step + 1) / segments * math.pi * 2
		local p0 = floor + Vector3.new(math.cos(a0) * radius, 0, math.sin(a0) * radius)
		local p1 = floor + Vector3.new(math.cos(a1) * radius, 0, math.sin(a1) * radius)
		part(
			"Ring",
			Vector3.new(0.5, 0.14, (p1 - p0).Magnitude + 0.04),
			CFrame.lookAt((p0 + p1) / 2, p1),
			kind.color,
			model
		)
	end

	-- A soft tint over the snow inside, so the area reads as a zone. Plain
	-- plastic, not neon, and no light: tinted, not glowing.
	local fill = part(
		"Fill",
		Vector3.new(0.06, radius * 2, radius * 2),
		CFrame.new(floor - Vector3.new(0, 0.05, 0)) * CFrame.Angles(0, 0, math.rad(90)),
		kind.color,
		model
	)
	fill.Material = Enum.Material.SmoothPlastic
	fill.Shape = Enum.PartType.Cylinder
	-- The black zone is black: a near-solid floor, not a grey tint.
	fill.Transparency = if dark then 0.12 else 0.8

	-- The part that circles: a ring of dashes just inside the edge. Each
	-- client spins it slowly (WorldController), so it moves smoothly without
	-- the server sending every frame.
	local spinner = Instance.new("Model")
	spinner.Name = "Spinner"
	spinner:SetAttribute("SpinCenter", floor)
	spinner:SetAttribute("SpinSpeed", 0.5)
	spinner.Parent = model
	local dashes = 14
	local inner = radius - 1.4
	for index = 0, dashes - 1 do
		local a = index / dashes * math.pi * 2
		local half = (math.pi / dashes) * 0.55
		local p0 = floor + Vector3.new(math.cos(a - half) * inner, 0, math.sin(a - half) * inner)
		local p1 = floor + Vector3.new(math.cos(a + half) * inner, 0, math.sin(a + half) * inner)
		part(
			"Dash",
			Vector3.new(0.42, 0.12, (p1 - p0).Magnitude),
			CFrame.lookAt((p0 + p1) / 2, p1),
			kind.color,
			spinner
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
	sparkles.Rate = 3 + radius * 0.3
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
	sparkles.Color = ColorSequence.new(kind.color)
	sparkles.LightEmission = if dark then 0 else 0.6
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
	stroke(title, 3, if dark then Color3.fromRGB(235, 235, 240) else nil)

	-- Light at the top fading to the deep colour, like the reference signs.
	-- The black zone is black all the way down, outlined in white.
	local gradient = Instance.new("UIGradient")
	gradient.Color = if dark
		then ColorSequence.new(Color3.fromRGB(60, 60, 68), kind.deepColor)
		else ColorSequence.new(kind.color, kind.deepColor)
	gradient.Rotation = 90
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
local function findSpot(kind: ZoneKind): Vector3?
	local siblings: { number } = {}
	for _, zone in active do
		if zone.kind.id == kind.id then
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
				zone.kind.id == kind.id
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
-- that kind is at its cap or there is no room.
function ZoneService.spawnZone(id: string): Model?
	local kind = byId[id]
	if not kind or ZoneService.countOf(id) >= kind.maxActive then
		return nil
	end

	local folder = ArenaService.arenaFolder()
	if not folder then
		return nil
	end

	local spot = findSpot(kind)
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

	notice:FireAllClients(`A {kind.title} zone appeared {WHERE[kind.id] or "on the snow"}!`)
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
