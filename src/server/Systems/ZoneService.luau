--!strict
-- Time zones: glowing rings that appear at random spots on the floor for a
-- while. Stand inside one and the time you earn is multiplied -- gold for 2x,
-- red (rarer) for 3x. When the timer runs out the ring is gone.
--
-- The multiplier is worked out here, from the player's position, every time
-- TimeService asks. There is no remote and nothing for a client to claim: you
-- get the bonus because the server can see you standing in the ring.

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

--------------------------------------------------------------------------------
-- Queries
--------------------------------------------------------------------------------

-- The best multiplier at a point: the highest of any zone covering it, or 1.
function ZoneService.multiplierAt(position: Vector3): number
	local best = 1
	for _, zone in active do
		local flat = Vector3.new(position.X - zone.center.X, 0, position.Z - zone.center.Z)
		if flat.Magnitude <= ZONES.RADIUS and math.abs(position.Y - zone.center.Y) <= 12 then
			best = math.max(best, zone.kind.multiplier)
		end
	end
	return best
end

function ZoneService.activeCount(): number
	return #active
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

local function stroke(label: TextLabel, thickness: number)
	local outline = Instance.new("UIStroke")
	outline.Color = Color3.fromRGB(30, 18, 10)
	outline.Thickness = thickness
	outline.Transparency = 0.1
	outline.Parent = label
end

local function buildZone(kind: ZoneKind, center: Vector3): (Model, TextLabel)
	local model = Instance.new("Model")
	model.Name = `{kind.id}TimeZone`

	local radius = ZONES.RADIUS
	local floor = center + Vector3.new(0, 0.18, 0)

	-- The ring: three arcs with small gaps, like a target marker, each arc a
	-- run of short neon bars laid along the circle.
	local arcs = 3
	local gap = math.rad(16)
	local perArc = 10
	local arcSpan = (math.pi * 2) / arcs - gap
	for arc = 0, arcs - 1 do
		local start = arc * (math.pi * 2) / arcs + gap / 2
		for step = 0, perArc - 1 do
			local a0 = start + step / perArc * arcSpan
			local a1 = start + (step + 1) / perArc * arcSpan
			local p0 = floor + Vector3.new(math.cos(a0) * radius, 0, math.sin(a0) * radius)
			local p1 = floor + Vector3.new(math.cos(a1) * radius, 0, math.sin(a1) * radius)
			part(
				"RingArc",
				Vector3.new(1.1, 0.22, (p1 - p0).Magnitude + 0.08),
				CFrame.lookAt((p0 + p1) / 2, p1),
				kind.color,
				model
			)
		end
	end

	-- A soft halo filling the ring, so the area reads as a zone and not just
	-- an outline.
	local halo = part(
		"Halo",
		Vector3.new(0.1, radius * 2 + 1.5, radius * 2 + 1.5),
		CFrame.new(floor - Vector3.new(0, 0.06, 0)) * CFrame.Angles(0, 0, math.rad(90)),
		kind.deepColor,
		model
	)
	halo.Transparency = 0.8
	local haloShape = Instance.new("SpecialMesh")
	haloShape.MeshType = Enum.MeshType.Cylinder
	haloShape.Parent = halo

	local light = Instance.new("PointLight")
	light.Color = kind.color
	light.Brightness = 3
	light.Range = radius * 3
	light.Parent = halo

	-- Sparkles rising out of the zone.
	local emitter = part(
		"Sparkles",
		Vector3.new(radius * 1.6, 0.2, radius * 1.6),
		CFrame.new(floor),
		kind.color,
		model
	)
	emitter.Transparency = 1

	local sparkles = Instance.new("ParticleEmitter")
	sparkles.Rate = 14
	sparkles.Lifetime = NumberRange.new(1.2, 2.2)
	sparkles.Speed = NumberRange.new(2, 4)
	sparkles.EmissionDirection = Enum.NormalId.Top
	sparkles.SpreadAngle = Vector2.new(8, 8)
	sparkles.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.28),
		NumberSequenceKeypoint.new(1, 0),
	})
	sparkles.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(1, 1),
	})
	sparkles.Color = ColorSequence.new(kind.color)
	sparkles.LightEmission = 1
	sparkles.Parent = emitter

	-- The sign: an hourglass, a big gradient title, and a countdown.
	local anchor = part(
		"SignAnchor",
		Vector3.new(0.2, 0.2, 0.2),
		CFrame.new(floor + Vector3.new(0, 7.5, 0)),
		kind.color,
		model
	)
	anchor.Transparency = 1

	local sign = Instance.new("BillboardGui")
	sign.Name = "Sign"
	sign.Size = UDim2.fromScale(16, 5.2)
	sign.MaxDistance = 380
	sign.LightInfluence = 0
	sign.Adornee = anchor
	sign.Parent = anchor

	local icon = Instance.new("TextLabel")
	icon.Name = "Icon"
	icon.BackgroundTransparency = 1
	icon.Size = UDim2.fromScale(1, 0.3)
	icon.Font = Enum.Font.GothamBold
	icon.TextScaled = true
	icon.TextColor3 = kind.color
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
	stroke(title, 3)

	-- Light at the top fading to the deep colour, like the reference signs.
	local gradient = Instance.new("UIGradient")
	gradient.Color = ColorSequence.new(kind.color, kind.deepColor)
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
-- Spawning and expiry
--------------------------------------------------------------------------------

local function rollKind(): ZoneKind
	local total = 0
	for _, kind in ZONES.KINDS do
		total += kind.weight
	end

	local pick = math.random() * total
	for _, kind in ZONES.KINDS do
		pick -= kind.weight
		if pick <= 0 then
			return kind
		end
	end
	return ZONES.KINDS[1]
end

-- A spot on open snow that does not overlap another live zone.
local function freeSpot(): Vector3?
	for _ = 1, 25 do
		local spot = ArenaService.randomOpenSpot(ZONES.RADIUS + 6)
		local clear = true
		for _, zone in active do
			if (spot - zone.center).Magnitude < ZONES.RADIUS * 2 + 6 then
				clear = false
				break
			end
		end
		if clear then
			return spot
		end
	end
	return nil
end

local function remove(zone: Zone)
	local index = table.find(active, zone)
	if index then
		table.remove(active, index)
	end
	zone.model:Destroy()
end

-- Places a zone on the floor. `id` forces a kind; nil rolls the odds. Returns
-- the zone's model, or nil if the cap is reached or there is no room.
function ZoneService.spawnZone(id: string?): Model?
	if #active >= ZONES.MAX_ACTIVE then
		return nil
	end

	local folder = ArenaService.arenaFolder()
	if not folder then
		return nil
	end

	local kind = if id then byId[id] else rollKind()
	if not kind then
		return nil
	end

	local spot = freeSpot()
	if not spot then
		return nil
	end

	local model, countdown = buildZone(kind, spot)
	local zone: Zone = {
		kind = kind,
		center = spot,
		model = model,
		expires = os.clock() + ZONES.LIFETIME,
		countdown = countdown,
	}
	countdown.Text = `+{kind.multiplier} TIME/s  ·  {ZONES.LIFETIME}s`
	model.Parent = folder
	table.insert(active, zone)

	notice:FireAllClients(`A {kind.title} zone appeared on the snow!`)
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
			zone.countdown.Text = `+{zone.kind.multiplier} TIME/s  ·  {left}s`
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
					if math.random() < ZONES.ROLL_CHANCE then
						ZoneService.spawnZone(nil)
					end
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
