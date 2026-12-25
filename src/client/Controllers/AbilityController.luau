--!strict
-- The Owner Sword's abilities on this screen: a bar of buttons on the left
-- side while the owner holds the Owner Sword, their keys on a keyboard, their
-- cooldowns, and drawing every ability's effect for everyone.
--
-- The buttons are sized from the screen's height, so they are big enough to
-- tap on a phone, and sit above the thumbstick. Nothing here decides anything:
-- a button or key sends only the ability's id, and the server checks the
-- sender is the owner holding the Owner Sword, and the cooldown.

local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local HudController = require(script.Parent:WaitForChild("HudController"))

local ABILITIES = Config.ABILITIES
local player = Players.LocalPlayer

local GOLD = Color3.fromRGB(255, 212, 96)
local INK = {
	button = Color3.fromRGB(20, 22, 34),
	text = Color3.fromRGB(240, 244, 252),
	dim = Color3.fromRGB(170, 178, 200),
	ok = Color3.fromRGB(130, 230, 150),
	fail = Color3.fromRGB(255, 120, 120),
}

local COLUMNS = 2

local AbilityController = {}

local useAbility: RemoteEvent
local abilityReply: RemoteEvent
local abilityEffect: RemoteEvent

type Slot = {
	button: TextButton,
	cover: Frame,
	countdown: TextLabel,
	info: Config.AbilityInfo,
}
local slots: { [string]: Slot } = {}
local readyAt: { [string]: number } = {}
local bar: Frame
local status: TextLabel
local statusToken = 0

local function isOwner(): boolean
	return player:GetAttribute("IsOwner") == true
end

local function holdingOwnerSword(): boolean
	local character = player.Character
	local tool = if character then character:FindFirstChild("Sword") else nil
	return tool ~= nil and tool:GetAttribute("SwordId") == "Owner"
end

local function showStatus(message: string, ok: boolean)
	statusToken += 1
	local token = statusToken
	status.Text = message
	status.TextColor3 = if ok then INK.ok else INK.fail
	status.Visible = true
	task.delay(2.5, function()
		if token == statusToken then
			status.Visible = false
		end
	end)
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

-- How big each button is on a screen this tall: big enough for a thumb on a
-- phone, not huge on a monitor.
function AbilityController.buttonSize(screenHeight: number): number
	return math.clamp(math.floor(screenHeight * 0.1), 50, 76)
end

local function layout()
	local camera = workspace.CurrentCamera
	local height = if camera then camera.ViewportSize.Y else 720
	local size = AbilityController.buttonSize(height)
	local gap = math.floor(size * 0.14)
	local rows = math.ceil(#ABILITIES.LIST / COLUMNS)
	bar.Size =
		UDim2.fromOffset(COLUMNS * size + (COLUMNS - 1) * gap, rows * size + (rows - 1) * gap)
	for index, info in ABILITIES.LIST do
		local slot = slots[info.id]
		local column = (index - 1) % COLUMNS
		local row = (index - 1) // COLUMNS
		slot.button.Position = UDim2.fromOffset(column * (size + gap), row * (size + gap))
		slot.button.Size = UDim2.fromOffset(size, size)
	end
end

local function refresh()
	bar.Visible = isOwner() and holdingOwnerSword()
	local now = os.clock()
	for id, slot in slots do
		local left = (readyAt[id] or 0) - now
		slot.cover.Visible = left > 0
		slot.countdown.Text = if left > 0 then tostring(math.ceil(left)) else ""
	end
end

function AbilityController.barVisible(): boolean
	return bar.Visible
end

--------------------------------------------------------------------------------
-- The bar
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
	text.Parent = parent
	return text
end

local function corner(parent: Instance, radius: number)
	local item = Instance.new("UICorner")
	item.CornerRadius = UDim.new(0, radius)
	item.Parent = parent
end

local function buildBar()
	local gui = Instance.new("ScreenGui")
	gui.Name = "SwordArenaAbilities"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 3
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

	-- On the left, about the middle: under the kill feed and, on a phone,
	-- above most of the thumbstick's corner. A button wins a tap over the
	-- thumbstick anyway.
	bar = Instance.new("Frame")
	bar.Name = "Bar"
	bar.AnchorPoint = Vector2.new(0, 0.5)
	bar.Position = UDim2.fromScale(0.012, if HudController.TOUCH then 0.52 else 0.42)
	bar.BackgroundTransparency = 1
	bar.Visible = false
	bar.Parent = gui

	for _, info in ABILITIES.LIST do
		local b = Instance.new("TextButton")
		b.Name = `Ability_{info.id}`
		b.Text = ""
		b.AutoButtonColor = true
		b.BackgroundColor3 = INK.button
		b.BackgroundTransparency = 0.12
		b.BorderSizePixel = 0
		b.Parent = bar
		corner(b, 12)
		local edge = Instance.new("UIStroke")
		edge.Color = GOLD
		edge.Thickness = 1.5
		edge.Transparency = 0.25
		edge.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		edge.Parent = b

		local icon = label(
			"Icon",
			b,
			UDim2.fromScale(0.15, 0.08),
			UDim2.fromScale(0.7, 0.56),
			Enum.Font.GothamBold,
			INK.text
		)
		icon.Text = info.icon
		local name = label(
			"Name",
			b,
			UDim2.fromScale(0.05, 0.68),
			UDim2.fromScale(0.9, 0.24),
			Enum.Font.GothamBold,
			INK.dim
		)
		name.Text = info.name
		-- The key, for a keyboard. A phone has no keys to show.
		local key = label(
			"Key",
			b,
			UDim2.fromScale(0.04, 0.03),
			UDim2.fromScale(0.28, 0.24),
			Enum.Font.GothamBold,
			GOLD
		)
		key.Text = info.keyLabel
		key.Visible = not HudController.TOUCH

		local cover = Instance.new("Frame")
		cover.Name = "Cooldown"
		cover.BackgroundColor3 = Color3.new(0, 0, 0)
		cover.BackgroundTransparency = 0.4
		cover.Size = UDim2.fromScale(1, 1)
		cover.Visible = false
		cover.ZIndex = 5
		cover.Parent = b
		corner(cover, 12)
		local countdown = label(
			"Seconds",
			cover,
			UDim2.fromScale(0.15, 0.2),
			UDim2.fromScale(0.7, 0.6),
			Enum.Font.FredokaOne,
			INK.text
		)
		countdown.ZIndex = 6

		b.Activated:Connect(function()
			AbilityController.use(info.id)
		end)

		slots[info.id] = { button = b, cover = cover, countdown = countdown, info = info }
	end

	status = label(
		"Status",
		gui,
		UDim2.fromScale(0.012, if HudController.TOUCH then 0.78 else 0.66),
		UDim2.fromScale(0.3, 0.035),
		Enum.Font.GothamBold,
		INK.ok
	)
	status.TextXAlignment = Enum.TextXAlignment.Left
	status.TextStrokeTransparency = 0.4
	status.Visible = false

	layout()
	gui.Parent = player:WaitForChild("PlayerGui")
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

-- A golden halo spinning over a character's head for `seconds`.
local function halo(character: Instance, seconds: number, color: Color3)
	local head = character:FindFirstChild("Head")
	if not head or not head:IsA("BasePart") then
		return
	end
	local bars: { BasePart } = {}
	local count = 14
	for _ = 1, count do
		table.insert(bars, effectPart("Halo", Vector3.new(0.18, 0.18, 0.55), head.CFrame, color))
	end
	local started = os.clock()
	local connection: RBXScriptConnection
	connection = RunService.Heartbeat:Connect(function()
		if os.clock() - started >= seconds or head.Parent == nil then
			connection:Disconnect()
			for _, piece in bars do
				piece:Destroy()
			end
			return
		end
		local center = head.Position + Vector3.new(0, 1.6, 0)
		local spin = (os.clock() - started) * 2
		for index, piece in bars do
			local a = index / count * math.pi * 2 + spin
			local here = center + Vector3.new(math.cos(a) * 1.1, 0, math.sin(a) * 1.1)
			local ahead = center + Vector3.new(math.cos(a + 0.3) * 1.1, 0, math.sin(a + 0.3) * 1.1)
			piece.CFrame = CFrame.lookAt(here, ahead)
		end
	end)
end

local EFFECTS: { [string]: (data: { [string]: any }) -> () } = {}

EFFECTS.Judgement = function(data)
	local spots = data.spots
	if typeof(spots) ~= "table" then
		return
	end
	for _, spot in spots :: { Vector3 } do
		-- A column of light slamming down, then a burst where it lands.
		local pillar = effectPart(
			"JudgementPillar",
			Vector3.new(80, 5, 5),
			CFrame.new(spot + Vector3.new(0, 38, 0)) * CFrame.Angles(0, 0, math.rad(90)),
			GOLD
		)
		pillar.Shape = Enum.PartType.Cylinder
		pillar.Transparency = 0.15
		fadeAway(pillar, 0.7, { Size = Vector3.new(80, 0.5, 0.5) })
		flash(spot, 12, Color3.fromRGB(255, 250, 220), 0.5)
		burstRing(spot - Vector3.new(0, 2.6, 0), 9, GOLD, 0.6)
	end
end

EFFECTS.BlackHole = function(data)
	local at = data.at :: Vector3
	local seconds = data.seconds :: number
	local radius = data.radius :: number
	local core =
		effectPart("BlackHoleCore", Vector3.new(1, 1, 1), CFrame.new(at), Color3.new(0, 0, 0))
	core.Shape = Enum.PartType.Ball
	core.Material = Enum.Material.SmoothPlastic
	TweenService:Create(core, TweenInfo.new(0.4), { Size = Vector3.new(7, 7, 7) }):Play()

	-- Two rings swirling round it, opposite ways.
	local rings: { { part: Part, tilt: CFrame, speed: number } } = {}
	for index, ringRadius in { radius * 0.9, radius * 0.6 } do
		for step = 1, 18 do
			local piece = effectPart(
				"BlackHoleRing",
				Vector3.new(0.3, 0.3, ringRadius * 0.35),
				CFrame.new(at),
				if index == 1 then Color3.fromRGB(150, 70, 255) else Color3.fromRGB(255, 80, 210)
			)
			table.insert(rings, {
				part = piece,
				tilt = CFrame.Angles(
					math.rad(if index == 1 then 14 else -20),
					step / 18 * math.pi * 2,
					0
				) * CFrame.new(ringRadius, 0, 0),
				speed = if index == 1 then 3 else -4.5,
			})
		end
	end
	local started = os.clock()
	local connection: RBXScriptConnection
	connection = RunService.Heartbeat:Connect(function()
		local t = os.clock() - started
		if t >= seconds then
			connection:Disconnect()
			for _, ring in rings do
				ring.part:Destroy()
			end
			core:Destroy()
			flash(at, radius * 2.4, Color3.fromRGB(190, 120, 255), 0.5)
			burstRing(at, radius * 2, Color3.fromRGB(150, 70, 255), 0.6)
			return
		end
		for _, ring in rings do
			ring.part.CFrame = CFrame.new(at) * CFrame.Angles(0, t * ring.speed, 0) * ring.tilt
		end
	end)
end

EFFECTS.TimeStop = function(data)
	local at = data.at :: Vector3
	local seconds = data.seconds :: number
	flash(at, 60, Color3.fromRGB(200, 220, 255), 0.8)
	-- The world goes grey while time is stopped, then the colour comes back.
	local grey = Instance.new("ColorCorrectionEffect")
	grey.Name = "TimeStop"
	grey.Saturation = -1
	grey.Contrast = 0.15
	grey.TintColor = Color3.fromRGB(220, 230, 255)
	grey.Parent = Lighting
	task.delay(seconds, function()
		TweenService:Create(grey, TweenInfo.new(0.5), { Saturation = 0, Contrast = 0 }):Play()
		task.delay(0.55, function()
			grey:Destroy()
		end)
	end)
end

EFFECTS.Inferno = function(data)
	local from = data.from :: Vector3
	local direction = data.direction :: Vector3
	local range = data.range :: number
	local angle = math.rad(data.angle :: number)
	-- Bursts of fire spreading out across the cone, nearest first.
	for step = 1, 6 do
		local distance = range * step / 6
		local width = math.tan(angle) * distance
		for _, side in { -1, 0, 1 } do
			local across = Vector3.new(-direction.Z, 0, direction.X) * side * width * 0.6
			local spot = from + direction * distance + across
			task.delay(step * 0.04, function()
				flash(spot, 4 + distance * 0.18, Color3.fromRGB(255, 120 + step * 15, 40), 0.45)
			end)
		end
	end
end

EFFECTS.Assassinate = function(data)
	local from, to, target = data.from :: Vector3, data.to :: Vector3, data.target :: Vector3
	flash(from, 6, Color3.fromRGB(140, 60, 220), 0.3)
	flash(to, 6, Color3.fromRGB(140, 60, 220), 0.3)
	-- A slash across the victim.
	local cut = effectPart(
		"AssassinateSlash",
		Vector3.new(0.3, 7, 0.3),
		CFrame.new(target) * CFrame.Angles(0, 0, math.rad(45)),
		Color3.fromRGB(255, 230, 255)
	)
	fadeAway(cut, 0.35, { Size = Vector3.new(0.05, 9, 0.05) })
end

EFFECTS.Ascension = function(data)
	local character = data.character
	local seconds = data.seconds :: number
	if typeof(character) ~= "Instance" then
		return
	end
	halo(character, seconds, GOLD)
	local root = character:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		flash(root.Position, 14, GOLD, 0.5)
		burstRing(root.Position - Vector3.new(0, 2.6, 0), 14, GOLD, 0.6)
	end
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
	buildBar()
end

function AbilityController.start()
	abilityReply.OnClientEvent:Connect(
		function(id: string, ok: boolean, message: string, cooldown: number)
			if typeof(cooldown) == "number" and cooldown > 0 then
				readyAt[id] = os.clock() + cooldown
			end
			showStatus(message, ok)
			refresh()
		end
	)

	abilityEffect.OnClientEvent:Connect(AbilityController.drawEffect)

	-- The keys, for using abilities mid-fight on a keyboard.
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

	-- Resize the buttons if the screen changes (a phone turning, say).
	local camera = workspace.CurrentCamera
	if camera then
		camera:GetPropertyChangedSignal("ViewportSize"):Connect(layout)
	end

	task.spawn(function()
		while true do
			task.wait(0.2)
			refresh()
		end
	end)
end

return AbilityController
