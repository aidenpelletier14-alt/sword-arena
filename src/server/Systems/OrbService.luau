--!strict
-- Time orbs: now and then an orb floats over the snow with some time inside.
-- Walk into it and the time is yours (carried, so bank it).
--
-- Every 15 seconds there is a 30% chance one appears, up to four at once.
-- Four colours, cheapest first: white (50 at most), green, purple (always
-- 500) and black (600 to 1,500). The cheaper the colour, the more often it
-- turns up.
--
-- Touching is checked here, on the server: the player must be alive, loaded,
-- and really standing at the orb.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local Character = require(Shared:WaitForChild("Util"):WaitForChild("Character"))
local Format = require(Shared:WaitForChild("Util"):WaitForChild("Format"))

local ArenaService = require(script.Parent:WaitForChild("ArenaService"))
local TimeService = require(script.Parent:WaitForChild("TimeService"))

local ORBS = Config.ORBS

type Orb = {
	model: Model,
	center: Vector3,
	value: number,
	tier: Config.OrbTier,
	expires: number,
	taken: boolean,
}

local OrbService = {}

local active: { Orb } = {}
local notice: RemoteEvent

--------------------------------------------------------------------------------
-- Values and colours
--------------------------------------------------------------------------------

function OrbService.tierFor(value: number): Config.OrbTier
	local chosen = ORBS.TIERS[1]
	for _, tier in ORBS.TIERS do
		if value >= tier.from then
			chosen = tier
		end
	end
	return chosen
end

-- A random amount: first a colour, by weight, then a value in that colour's
-- range, in tens. Within a range the low end is likelier, so a 1,500 black
-- orb is rare.
function OrbService.rollValue(): number
	local total = 0
	for _, tier in ORBS.TIERS do
		total += tier.weight
	end
	local pick = math.random() * total
	local chosen = ORBS.TIERS[#ORBS.TIERS]
	for _, tier in ORBS.TIERS do
		pick -= tier.weight
		if pick <= 0 then
			chosen = tier
			break
		end
	end
	local value = chosen.from + (chosen.to - chosen.from) * math.random() ^ 2
	local rounded = math.floor(value / 10 + 0.5) * 10
	return math.clamp(rounded, chosen.from, math.min(chosen.to, ORBS.MAX_VALUE))
end

function OrbService.list(): { { value: number, center: Vector3, model: Model } }
	local out = {}
	for _, orb in active do
		table.insert(out, { value = orb.value, center = orb.center, model = orb.model })
	end
	return out
end

--------------------------------------------------------------------------------
-- Building
--------------------------------------------------------------------------------

local function ball(
	name: string,
	diameter: number,
	at: Vector3,
	color: Color3,
	parent: Instance
): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Shape = Enum.PartType.Ball
	p.Size = Vector3.new(diameter, diameter, diameter)
	p.CFrame = CFrame.new(at)
	p.Color = color
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

local function remove(orb: Orb)
	local index = table.find(active, orb)
	if index then
		table.remove(active, index)
	end
	orb.model:Destroy()
end

local function collect(orb: Orb, hit: BasePart)
	if orb.taken then
		return
	end
	local model = hit:FindFirstAncestorOfClass("Model")
	local player = if model then Players:GetPlayerFromCharacter(model) else nil
	if not player then
		return
	end
	local rig = Character.rig(player.Character)
	if not rig or TimeService.isLoading(player) then
		return
	end
	if (rig.root.Position - orb.center).Magnitude > ORBS.PICKUP_RANGE then
		return
	end

	orb.taken = true
	TimeService.grant(player, orb.value)
	notice:FireClient(
		player,
		`+{Format.commas(orb.value)} time from a {string.lower(orb.tier.name)} orb!`
	)
	remove(orb)
end

-- A glass shell with a glowing core in the tier's colour, the amount floating
-- over it. Each client bobs it gently (WorldController).
local function buildOrb(value: number, spot: Vector3): (Model, BasePart)
	local tier = OrbService.tierFor(value)
	local model = Instance.new("Model")
	model.Name = `{tier.name}Orb`
	model:SetAttribute("OrbValue", value)

	local center = spot + Vector3.new(0, 2.8, 0)
	-- A black orb needs a light outline on its number to be read.
	local dark = tier.color.R + tier.color.G + tier.color.B < 0.4
	model:SetAttribute("BobCenter", center)

	local shell = ball("Shell", 2.4, center, tier.color, model)
	shell.Material = Enum.Material.Glass
	shell.Transparency = 0.45
	shell.CanTouch = true
	local core = ball("Core", 1.05, center, tier.color, model)
	core.Material = Enum.Material.Neon
	model.PrimaryPart = shell

	local label = Instance.new("BillboardGui")
	label.Name = "Label"
	label.Size = UDim2.fromScale(4, 1.3)
	label.StudsOffsetWorldSpace = Vector3.new(0, 2.2, 0)
	label.MaxDistance = 140
	label.LightInfluence = 0
	label.Adornee = shell
	label.Parent = shell

	local text = Instance.new("TextLabel")
	text.Name = "Amount"
	text.BackgroundTransparency = 1
	text.Size = UDim2.fromScale(1, 1)
	text.Font = Enum.Font.FredokaOne
	text.TextScaled = true
	text.TextColor3 = tier.color
	text.Text = `+{Format.commas(value)}`
	text.Parent = label
	local outline = Instance.new("UIStroke")
	outline.Color = if dark then Color3.fromRGB(235, 235, 240) else Color3.fromRGB(20, 16, 30)
	outline.Thickness = 2
	outline.Parent = text

	local glints = Instance.new("ParticleEmitter")
	glints.Name = "Glints"
	glints.Rate = 3
	glints.Lifetime = NumberRange.new(0.8, 1.4)
	glints.Speed = NumberRange.new(0.3, 0.8)
	glints.SpreadAngle = Vector2.new(180, 180)
	glints.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.18),
		NumberSequenceKeypoint.new(1, 0),
	})
	glints.Color = ColorSequence.new(tier.color)
	glints.LightEmission = if dark then 0 else 0.8
	glints:SetAttribute("VisualEffect", true)
	glints.Parent = core

	return model, shell
end

-- Puts an orb on the snow. `value` and `spot` are for the smoke test; by
-- default both are random. Returns its model, or nil if there is no room.
function OrbService.spawnOrb(value: number?, spot: Vector3?): Model?
	if #active >= ORBS.MAX_ACTIVE then
		return nil
	end
	local folder = ArenaService.arenaFolder()
	if not folder then
		return nil
	end

	local at = spot or ArenaService.randomSpotInBand(0.3, 0.92, 4)
	if not at then
		return nil
	end

	local amount = math.clamp(math.floor(value or OrbService.rollValue()), 1, ORBS.MAX_VALUE)
	local model, shell = buildOrb(amount, at)
	local orb: Orb = {
		model = model,
		center = shell.CFrame.Position,
		value = amount,
		tier = OrbService.tierFor(amount),
		expires = os.clock() + ORBS.LIFETIME,
		taken = false,
	}
	shell.Touched:Connect(function(hit: BasePart)
		collect(orb, hit)
	end)
	model.Parent = folder
	table.insert(active, orb)
	return model
end

--------------------------------------------------------------------------------
-- Lifecycle
--------------------------------------------------------------------------------

function OrbService.init()
	notice = Remotes.get("Notice")
end

function OrbService.start()
	task.spawn(function()
		while true do
			task.wait(ORBS.ROLL_INTERVAL)
			local now = os.clock()
			for _, orb in table.clone(active) do
				if now >= orb.expires then
					remove(orb)
				end
			end
			if math.random() < ORBS.CHANCE then
				OrbService.spawnOrb()
			end
		end
	end)
end

return OrbService
