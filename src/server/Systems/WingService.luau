--!strict
-- Rare wings. Every so often a pair turns up somewhere on the arena floor,
-- glowing, with its name over it. Walk up and collect them and they sit on
-- your back for the rest of the session -- through deaths -- until you leave.
-- Purely cosmetic.
--
-- Collection runs through a ProximityPrompt handled here on the server, so
-- there is no remote for a client to call: you have to be standing next to the
-- pickup when Roblox fires the prompt.

local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local ArenaService = require(script.Parent:WaitForChild("ArenaService"))

local WINGS = Config.WINGS

type WingKind = typeof(WINGS.KINDS[1])

local WingService = {}

local notice: RemoteEvent
local byId: { [string]: WingKind } = {}
for _, kind in WINGS.KINDS do
	byId[kind.id] = kind
end

-- Which wings each player has collected this session.
local worn: { [Player]: string } = {}

-- The pickup currently in the arena, if any. Only one exists at a time.
local activePickup: Model? = nil

--------------------------------------------------------------------------------
-- The wing model
--------------------------------------------------------------------------------

-- Feathers fanning out from the shoulder: angle above horizontal in degrees,
-- and length before scaling. Longest in the middle, like a real wing.
local FEATHERS = {
	{ 64, 2.2 },
	{ 42, 2.8 },
	{ 20, 3.0 },
	{ -2, 2.7 },
	{ -22, 2.0 },
}

-- Unscaled tip-to-tip span of the layout above, used to hit WINGS.SPAN.
local NATURAL_SPAN = 6.4

-- Builds a pair of wings as a Model. Space: origin between the shoulder
-- blades, +X to the wearer's right, +Y up, +Z behind them. `root` is the
-- invisible part everything is welded to.
local function buildWings(kind: WingKind): (Model, BasePart)
	local scale = WINGS.SPAN / NATURAL_SPAN

	local model = Instance.new("Model")
	model.Name = `{kind.id}Wings`

	local root = Instance.new("Part")
	root.Name = "WingRoot"
	root.Size = Vector3.new(0.4, 0.4, 0.4)
	root.Transparency = 1
	root.CanCollide = false
	root.CanQuery = false
	root.CanTouch = false
	root.Massless = true
	root.Parent = model
	model.PrimaryPart = root

	local function attach(part: BasePart)
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.Massless = true
		part.CastShadow = false
		part.TopSurface = Enum.SurfaceType.Smooth
		part.BottomSurface = Enum.SurfaceType.Smooth
		part.Parent = model

		local weld = Instance.new("WeldConstraint")
		weld.Part0 = root
		weld.Part1 = part
		weld.Parent = part
	end

	for _, side in { 1, -1 } do
		-- Sweep the wing back a little so it does not stick straight out
		-- sideways like a plank.
		local sweep = -side * 0.35
		local shoulder = Vector3.new(side * 0.3 * scale, 0.3 * scale, 0)

		for index, feather in FEATHERS do
			local length = feather[2] * scale
			local angle = math.rad(feather[1])
			-- Left wing mirrors the right by pointing the other way.
			local heading = if side > 0 then angle else math.pi - angle

			local part = Instance.new("Part")
			part.Name = `Feather{if side > 0 then "R" else "L"}{index}`
			part.Size = Vector3.new(length, 0.72 * scale, 0.14)
			part.Material = Enum.Material.Neon
			-- Lighter towards the outer feathers.
			part.Color = kind.color:Lerp(kind.tipColor, (index - 1) / (#FEATHERS - 1) * 0.6)
			part.Transparency = 0.12
			-- Slight Z stagger so overlapping feathers do not flicker.
			part.CFrame = root.CFrame
				* CFrame.new(shoulder + Vector3.new(0, 0, index * 0.03))
				* CFrame.Angles(0, sweep, 0)
				* CFrame.Angles(0, 0, heading)
				* CFrame.new(length / 2, 0, 0)
			attach(part)

			-- A brighter tip on each feather.
			local tip = Instance.new("Part")
			tip.Name = `{part.Name}Tip`
			tip.Size = Vector3.new(0.5 * scale, 0.74 * scale, 0.16)
			tip.Material = Enum.Material.Neon
			tip.Color = kind.tipColor
			tip.CFrame = part.CFrame * CFrame.new(length / 2 - 0.25 * scale, 0, 0)
			attach(tip)
		end

		local joint = Instance.new("Part")
		joint.Name = `Joint{if side > 0 then "R" else "L"}`
		joint.Shape = Enum.PartType.Ball
		joint.Size = Vector3.new(0.6, 0.6, 0.6) * scale
		joint.Material = Enum.Material.Neon
		joint.Color = kind.tipColor
		joint.CFrame = root.CFrame * CFrame.new(shoulder)
		attach(joint)
	end

	local glow = Instance.new("PointLight")
	glow.Color = kind.color
	glow.Brightness = 1.5
	glow.Range = 10
	glow.Parent = root

	local sparkle = Instance.new("ParticleEmitter")
	sparkle.Name = "Sparkle"
	sparkle.Rate = 8
	sparkle.Lifetime = NumberRange.new(0.8, 1.4)
	sparkle.Speed = NumberRange.new(0.5, 1.5)
	sparkle.SpreadAngle = Vector2.new(180, 180)
	sparkle.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.18),
		NumberSequenceKeypoint.new(1, 0),
	})
	sparkle.Color = ColorSequence.new(kind.tipColor)
	sparkle.LightEmission = 1
	sparkle.Parent = root

	return model, root
end

--------------------------------------------------------------------------------
-- Wearing
--------------------------------------------------------------------------------

local function torsoOf(character: Model): BasePart?
	local torso = character:FindFirstChild("UpperTorso") or character:FindFirstChild("Torso")
	if torso and torso:IsA("BasePart") then
		return torso
	end
	return nil
end

local function attachTo(character: Model, kind: WingKind)
	local existing = character:FindFirstChild("Wings")
	if existing then
		existing:Destroy()
	end

	local torso = torsoOf(character)
	if not torso then
		return
	end

	local model, root = buildWings(kind)
	model.Name = "Wings"
	-- Just behind the upper back.
	model:PivotTo(torso.CFrame * CFrame.new(0, 0.35, 0.75))

	local weld = Instance.new("WeldConstraint")
	weld.Part0 = torso
	weld.Part1 = root
	weld.Parent = root

	model.Parent = character
end

-- Gives a player a set of wings and puts them on now. Public so the smoke
-- test, and any future reward, can grant them without a pickup.
function WingService.giveWings(player: Player, id: string)
	local kind = byId[id]
	if not kind then
		return
	end

	worn[player] = kind.id
	if player.Character then
		attachTo(player.Character, kind)
	end
end

--------------------------------------------------------------------------------
-- Pickups
--------------------------------------------------------------------------------

local function rollKind(): WingKind
	local total = 0
	for _, kind in WINGS.KINDS do
		total += kind.weight
	end

	local pick = math.random() * total
	for _, kind in WINGS.KINDS do
		pick -= kind.weight
		if pick <= 0 then
			return kind
		end
	end
	return WINGS.KINDS[1]
end

-- Puts a pickup on the open floor. `id` forces a kind; nil rolls the odds.
-- Returns the pickup, or nil if one already exists or there is no arena.
function WingService.spawnPickup(id: string?): Model?
	if activePickup and activePickup.Parent then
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

	local spot = ArenaService.randomOpenSpot(12)
	local model, root = buildWings(kind)
	model.Name = "WingPickup"

	-- Displayed upright, as if worn by someone invisible.
	model:PivotTo(
		CFrame.new(spot + Vector3.new(0, 4.5, 0)) * CFrame.Angles(0, math.random() * math.pi * 2, 0)
	)
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") then
			part.Anchored = true
		end
	end

	-- A ring of light on the floor beneath, visible from across the arena.
	local marker = Instance.new("Part")
	marker.Name = "Marker"
	marker.Shape = Enum.PartType.Cylinder
	marker.Size = Vector3.new(0.2, 8, 8)
	marker.CFrame = CFrame.new(spot + Vector3.new(0, 0.15, 0)) * CFrame.Angles(0, 0, math.rad(90))
	marker.Anchored = true
	marker.CanCollide = false
	marker.CanQuery = false
	marker.Material = Enum.Material.Neon
	marker.Color = kind.color
	marker.Transparency = 0.45
	marker.Parent = model

	local beacon = Instance.new("PointLight")
	beacon.Color = kind.color
	beacon.Brightness = 4
	beacon.Range = 30
	beacon.Parent = marker

	local sign = Instance.new("BillboardGui")
	sign.Name = "Sign"
	sign.Size = UDim2.fromScale(10, 2.6)
	sign.StudsOffsetWorldSpace = Vector3.new(0, 4.2, 0)
	sign.MaxDistance = 400
	sign.Adornee = root
	sign.Parent = root

	local title = Instance.new("TextLabel")
	title.BackgroundTransparency = 1
	title.Size = UDim2.fromScale(1, 0.6)
	title.Font = Enum.Font.GothamBlack
	title.TextScaled = true
	title.TextColor3 = kind.tipColor
	title.TextStrokeTransparency = 0.3
	title.Text = string.upper(kind.displayName)
	title.Parent = sign

	local rarity = Instance.new("TextLabel")
	rarity.BackgroundTransparency = 1
	rarity.Position = UDim2.fromScale(0, 0.6)
	rarity.Size = UDim2.fromScale(1, 0.4)
	rarity.Font = Enum.Font.GothamBold
	rarity.TextScaled = true
	rarity.TextColor3 = Color3.fromRGB(255, 255, 255)
	rarity.TextStrokeTransparency = 0.4
	rarity.Text = kind.rarity
	rarity.Parent = sign

	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "Collect"
	prompt.ActionText = "Collect"
	prompt.ObjectText = kind.displayName
	prompt.HoldDuration = 0.4
	prompt.MaxActivationDistance = 10
	prompt.RequiresLineOfSight = false
	prompt:SetAttribute("WingId", kind.id)
	prompt.Parent = root

	model.Parent = folder
	activePickup = model

	notice:FireAllClients(`{kind.displayName} appeared somewhere in the arena!`)

	-- Gone if nobody claims it in time.
	task.delay(WINGS.PICKUP_LIFETIME, function()
		if activePickup == model and model.Parent then
			model:Destroy()
			activePickup = nil
		end
	end)

	return model
end

local function onPrompt(prompt: ProximityPrompt, player: Player)
	local id = prompt:GetAttribute("WingId")
	if typeof(id) ~= "string" then
		return
	end

	local pickup = activePickup
	if not pickup or not prompt:IsDescendantOf(pickup) then
		return
	end

	-- Claimed. Clear it before anything else so two players triggering on the
	-- same frame cannot both collect it.
	activePickup = nil
	pickup:Destroy()

	WingService.giveWings(player, id)

	local kind = byId[id]
	if kind then
		notice:FireAllClients(`{player.DisplayName} found the {kind.displayName}!`)
	end
end

--------------------------------------------------------------------------------
-- Lifecycle
--------------------------------------------------------------------------------

function WingService.init()
	notice = Remotes.get("Notice")
end

function WingService.start()
	ProximityPromptService.PromptTriggered:Connect(onPrompt)

	local function track(player: Player)
		-- Wings come back after every respawn.
		player.CharacterAdded:Connect(function(character)
			local id = worn[player]
			local kind = if id then byId[id] else nil
			if not kind then
				return
			end

			-- The torso can arrive a moment after the model itself.
			character:WaitForChild("HumanoidRootPart", 10)
			attachTo(character, kind)
		end)
	end

	for _, player in Players:GetPlayers() do
		track(player)
	end
	Players.PlayerAdded:Connect(track)

	Players.PlayerRemoving:Connect(function(player)
		worn[player] = nil
	end)

	task.spawn(function()
		while true do
			task.wait(WINGS.ROLL_INTERVAL)
			if math.random() < WINGS.ROLL_CHANCE then
				local ok, err = pcall(function(): string?
					WingService.spawnPickup(nil)
					return nil
				end)
				if not ok then
					warn(`[SwordArena] wing spawn failed: {err}`)
				end
			end
		end
	end)
end

return WingService
