--!strict
-- The Owner Sword's abilities on this screen: the ABILITIES page of the
-- SETTINGS tab (the owner's only), their keys, their cooldowns, and drawing
-- every ability's effect for everyone.
--
-- Nothing here decides anything. Pressing a key or a USE button sends only the
-- ability's id; the server checks the sender is the owner holding the Owner
-- Sword, and the cooldown, and then tells every client what to draw.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local SettingsController = require(script.Parent:WaitForChild("SettingsController"))

local ABILITIES = Config.ABILITIES
local player = Players.LocalPlayer

local GOLD = Color3.fromRGB(255, 212, 96)
local INK = {
	card = Color3.fromRGB(28, 32, 44),
	text = Color3.fromRGB(240, 244, 252),
	dim = Color3.fromRGB(150, 160, 182),
	ready = Color3.fromRGB(196, 150, 40),
	waiting = Color3.fromRGB(60, 64, 82),
	ok = Color3.fromRGB(130, 230, 150),
	fail = Color3.fromRGB(255, 120, 120),
}

local AbilityController = {}

local useAbility: RemoteEvent
local abilityReply: RemoteEvent
local abilityEffect: RemoteEvent

type Row = { button: TextButton, info: Config.AbilityInfo }
local rows: { [string]: Row } = {}
local readyAt: { [string]: number } = {}
local status: TextLabel

local function isOwner(): boolean
	return player:GetAttribute("IsOwner") == true
end

local function holdingOwnerSword(): boolean
	local character = player.Character
	local tool = if character then character:FindFirstChild("Sword") else nil
	return tool ~= nil and tool:GetAttribute("SwordId") == "Owner"
end

local function showStatus(message: string, ok: boolean)
	status.Text = (if ok then "✓  " else "✕  ") .. message
	status.TextColor3 = if ok then INK.ok else INK.fail
end

-- Asks the server to use an ability. Exposed for the smoke test. Returns
-- whether it was sent.
function AbilityController.use(id: string): boolean
	if not isOwner() then
		return false
	end
	if not holdingOwnerSword() then
		showStatus("Hold the Owner Sword to use abilities.", false)
		return false
	end
	if os.clock() < (readyAt[id] or 0) then
		return false
	end
	useAbility:FireServer(id)
	return true
end

local function refreshRows()
	local now = os.clock()
	for id, row in rows do
		local left = (readyAt[id] or 0) - now
		if left > 0 then
			row.button.Text = `{math.ceil(left)}s`
			row.button.BackgroundColor3 = INK.waiting
		else
			row.button.Text = `USE  [{row.info.keyLabel}]`
			row.button.BackgroundColor3 = INK.ready
		end
	end
end

--------------------------------------------------------------------------------
-- The page
--------------------------------------------------------------------------------

local function label(
	name: string,
	parent: Instance,
	position: UDim2,
	size: UDim2,
	font: Enum.Font,
	color: Color3
): TextLabel
	local text = Instance.new("TextLabel")
	text.Name = name
	text.BackgroundTransparency = 1
	text.Position = position
	text.Size = size
	text.Font = font
	text.TextScaled = true
	text.TextColor3 = color
	text.TextXAlignment = Enum.TextXAlignment.Left
	text.Parent = parent
	return text
end

local function corner(parent: Instance, radius: number)
	local item = Instance.new("UICorner")
	item.CornerRadius = UDim.new(0, radius)
	item.Parent = parent
end

local function buildPage()
	local page = SettingsController.addPage("Abilities", "ABILITIES", isOwner)

	label(
		"About",
		page,
		UDim2.fromOffset(20, 0),
		UDim2.fromOffset(440, 18),
		Enum.Font.Gotham,
		INK.dim
	).Text =
		"Owner only. Hold the Owner Sword, then press the key or USE."

	for index, info in ABILITIES.LIST do
		local row = Instance.new("Frame")
		row.Name = `Ability_{info.id}`
		row.Position = UDim2.fromOffset(20, 24 + (index - 1) * 54)
		row.Size = UDim2.fromOffset(440, 48)
		row.BackgroundColor3 = INK.card
		row.BorderSizePixel = 0
		row.Parent = page
		corner(row, 8)

		local icon = label(
			"Icon",
			row,
			UDim2.fromOffset(8, 8),
			UDim2.fromOffset(32, 32),
			Enum.Font.GothamBold,
			INK.text
		)
		icon.TextXAlignment = Enum.TextXAlignment.Center
		icon.Text = info.icon
		label(
			"Name",
			row,
			UDim2.fromOffset(48, 5),
			UDim2.fromOffset(250, 20),
			Enum.Font.GothamBold,
			INK.text
		).Text =
			`{info.name}  ·  {info.cooldown}s`
		label(
			"Note",
			row,
			UDim2.fromOffset(48, 26),
			UDim2.fromOffset(270, 16),
			Enum.Font.Gotham,
			INK.dim
		).Text =
			info.description

		local use = Instance.new("TextButton")
		use.Name = "Use"
		use.Position = UDim2.fromOffset(330, 8)
		use.Size = UDim2.fromOffset(100, 32)
		use.BackgroundColor3 = INK.ready
		use.BorderSizePixel = 0
		use.Font = Enum.Font.GothamBold
		use.TextScaled = true
		use.TextColor3 = INK.text
		use.Parent = row
		corner(use, 8)
		local padding = Instance.new("UIPadding")
		padding.PaddingTop = UDim.new(0, 6)
		padding.PaddingBottom = UDim.new(0, 6)
		padding.Parent = use
		use.Activated:Connect(function()
			AbilityController.use(info.id)
		end)

		rows[info.id] = { button = use, info = info }
	end

	status = label(
		"Status",
		page,
		UDim2.fromOffset(20, 24 + #ABILITIES.LIST * 54 + 4),
		UDim2.fromOffset(440, 18),
		Enum.Font.GothamBold,
		INK.dim
	)
	status.Text = "Abilities never touch anyone on the spawn plaza."
	refreshRows()
end

--------------------------------------------------------------------------------
-- Effects, drawn on every screen
--------------------------------------------------------------------------------

local function effectPart(name: string, size: Vector3, cframe: CFrame, color: Color3): Part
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
	p.Parent = workspace
	return p
end

local function fadeAway(p: BasePart, seconds: number, goal: { [string]: any })
	goal.Transparency = 1
	TweenService
		:Create(p, TweenInfo.new(seconds, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), goal)
		:Play()
	task.delay(seconds + 0.05, function()
		p:Destroy()
	end)
end

-- A flat ring that grows from nothing to `radius` and fades.
local function burstRing(at: Vector3, radius: number, color: Color3, seconds: number)
	local ring = effectPart(
		"AbilityRing",
		Vector3.new(0.3, 1, 1),
		CFrame.new(at) * CFrame.Angles(0, 0, math.rad(90)),
		color
	)
	ring.Shape = Enum.PartType.Cylinder
	ring.Transparency = 0.25
	fadeAway(ring, seconds, { Size = Vector3.new(0.3, radius * 2, radius * 2) })
end

local function flash(at: Vector3, size: number, color: Color3, seconds: number)
	local ball = effectPart("AbilityFlash", Vector3.new(1, 1, 1), CFrame.new(at), color)
	ball.Shape = Enum.PartType.Ball
	ball.Transparency = 0.2
	fadeAway(ball, seconds, { Size = Vector3.new(size, size, size) })
end

local EFFECTS: { [string]: (data: { [string]: any }) -> () } = {}

EFFECTS.Shockwave = function(data)
	local at = data.at :: Vector3
	local radius = data.radius :: number
	local ground = at - Vector3.new(0, 2.6, 0)
	burstRing(ground, radius, GOLD, 0.5)
	burstRing(ground + Vector3.new(0, 0.2, 0), radius * 0.7, Color3.new(1, 1, 1), 0.4)
	flash(at, 8, GOLD, 0.3)
end

EFFECTS.Blink = function(data)
	local from, to = data.from :: Vector3, data.to :: Vector3
	flash(from, 7, GOLD, 0.35)
	flash(to, 7, Color3.new(1, 1, 1), 0.35)
	local length = (to - from).Magnitude
	if length > 0.5 then
		local streak = effectPart(
			"BlinkStreak",
			Vector3.new(0.5, 0.5, length),
			CFrame.lookAt((from + to) / 2, to),
			GOLD
		)
		streak.Transparency = 0.3
		fadeAway(streak, 0.35, { Size = Vector3.new(0.05, 0.05, length) })
	end
end

EFFECTS.Lightning = function(data)
	local at = data.at :: Vector3
	-- A jagged bolt from the sky, in short straight pieces.
	local points = {}
	local top = at + Vector3.new(0, 60, 0)
	for step = 0, 9 do
		local t = step / 9
		local jitter = if step == 0 or step == 9
			then Vector3.zero
			else Vector3.new(math.random() * 5 - 2.5, 0, math.random() * 5 - 2.5)
		table.insert(points, top:Lerp(at, t) + jitter)
	end
	for index = 1, #points - 1 do
		local a, b = points[index], points[index + 1]
		local piece = effectPart(
			"Bolt",
			Vector3.new(0.45, 0.45, (b - a).Magnitude + 0.2),
			CFrame.lookAt((a + b) / 2, b),
			Color3.fromRGB(255, 250, 200)
		)
		fadeAway(piece, 0.3, {})
	end
	flash(at, 9, Color3.fromRGB(255, 245, 170), 0.3)
end

EFFECTS.Freeze = function(data)
	local at = data.at :: Vector3
	local radius = data.radius :: number
	burstRing(at - Vector3.new(0, 2.6, 0), radius, Color3.fromRGB(150, 220, 255), 0.6)
	flash(at, 10, Color3.fromRGB(200, 240, 255), 0.4)
end

EFFECTS.Shield = function(data)
	local character = data.character
	local seconds = data.seconds :: number
	if typeof(character) ~= "Instance" then
		return
	end
	local head = character:FindFirstChild("Head")
	if not head or not head:IsA("BasePart") then
		return
	end
	-- A golden halo over the head for as long as the shield lasts.
	local halo: { BasePart } = {}
	local count = 14
	for index = 1, count do
		local bar = effectPart("Halo", Vector3.new(0.18, 0.18, 0.55), head.CFrame, GOLD)
		bar:SetAttribute("Index", index)
		table.insert(halo, bar)
	end
	local started = os.clock()
	local connection: RBXScriptConnection
	connection = RunService.Heartbeat:Connect(function()
		local alive = os.clock() - started < seconds and head.Parent ~= nil
		if not alive then
			connection:Disconnect()
			for _, bar in halo do
				bar:Destroy()
			end
			return
		end
		local center = head.Position + Vector3.new(0, 1.6, 0)
		local spin = (os.clock() - started) * 2
		for index, bar in halo do
			local a = index / count * math.pi * 2 + spin
			local here = center + Vector3.new(math.cos(a) * 1.1, 0, math.sin(a) * 1.1)
			local ahead = center + Vector3.new(math.cos(a + 0.3) * 1.1, 0, math.sin(a + 0.3) * 1.1)
			bar.CFrame = CFrame.lookAt(here, ahead)
		end
	end)
	flash(head.Position, 6, GOLD, 0.4)
end

EFFECTS.Meteor = function(data)
	local at = data.at :: Vector3
	local fall = data.fall :: number
	local radius = data.radius :: number

	-- A red warning circle where it will land.
	local warning = effectPart(
		"MeteorWarning",
		Vector3.new(0.1, radius * 2, radius * 2),
		CFrame.new(at + Vector3.new(0, 0.1, 0)) * CFrame.Angles(0, 0, math.rad(90)),
		Color3.fromRGB(255, 60, 40)
	)
	warning.Shape = Enum.PartType.Cylinder
	warning.Material = Enum.Material.SmoothPlastic
	warning.Transparency = 0.55

	-- The meteor, dropping from the sky.
	local rock = effectPart(
		"Meteor",
		Vector3.new(4, 4, 4),
		CFrame.new(at + Vector3.new(14, 70, 10)),
		Color3.fromRGB(255, 120, 40)
	)
	rock.Shape = Enum.PartType.Ball
	if SettingsController.get("effects") then
		local fire = Instance.new("ParticleEmitter")
		fire.Texture = "rbxasset://textures/particles/fire_main.dds"
		fire.Rate = 60
		fire.Lifetime = NumberRange.new(0.3, 0.6)
		fire.Speed = NumberRange.new(1, 3)
		fire.Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 2.5),
			NumberSequenceKeypoint.new(1, 0.5),
		})
		fire.Color = ColorSequence.new(Color3.fromRGB(255, 200, 80), Color3.fromRGB(220, 50, 20))
		fire.LightEmission = 0.9
		fire.Parent = rock
	end
	TweenService:Create(
		rock,
		TweenInfo.new(fall, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
		{ CFrame = CFrame.new(at) }
	):Play()

	task.delay(fall, function()
		rock:Destroy()
		warning:Destroy()
		flash(at, radius * 2, Color3.fromRGB(255, 140, 50), 0.5)
		burstRing(at + Vector3.new(0, 0.2, 0), radius * 1.3, Color3.fromRGB(255, 90, 40), 0.6)
	end)
end

-- Draws one ability's effect. Exposed for the smoke test.
function AbilityController.drawEffect(id: string, data: { [string]: any })
	local draw = EFFECTS[id]
	if draw and typeof(data) == "table" then
		draw(data)
	end
end

--------------------------------------------------------------------------------
-- Lifecycle
--------------------------------------------------------------------------------

function AbilityController.init()
	useAbility = Remotes.get("UseAbility")
	abilityReply = Remotes.get("AbilityReply")
	abilityEffect = Remotes.get("AbilityEffect")
	buildPage()
end

function AbilityController.start()
	abilityReply.OnClientEvent:Connect(
		function(id: string, ok: boolean, message: string, cooldown: number)
			if typeof(cooldown) == "number" and cooldown > 0 then
				readyAt[id] = os.clock() + cooldown
			end
			showStatus(message, ok)
			refreshRows()
		end
	)

	abilityEffect.OnClientEvent:Connect(AbilityController.drawEffect)

	-- The keys, for using abilities mid-fight without opening the panel.
	UserInputService.InputBegan:Connect(function(input: InputObject, typing: boolean)
		if typing or not isOwner() then
			return
		end
		for _, info in ABILITIES.LIST do
			if input.KeyCode == info.key then
				AbilityController.use(info.id)
				return
			end
		end
	end)

	-- The page appears once the server marks this player as the owner.
	player:GetAttributeChangedSignal("IsOwner"):Connect(SettingsController.refreshPages)

	task.spawn(function()
		while true do
			task.wait(0.25)
			refreshRows()
		end
	end)
end

return AbilityController
