--!strict
-- The SETTINGS tab, under SWORDS. Three sections down a sidebar:
--
--   GAMEPLAY   auto clicker, enemy hitboxes, sound effects volume
--   GRAPHICS   field of view, brightness, shadows, visual effects
--   INTERFACE  FPS and ping counter, kill feed, name tags
--
-- with sliders you can drag or step, animated switches, and a reset button.
--
-- Everything here is your own screen and your own input. Other systems read
-- the values with SettingsController.get and hear about changes with
-- onChanged. Nothing is sent to the server except, through the auto clicker,
-- ordinary swings -- which the server caps for everyone alike. Settings last
-- for the visit.

local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))

local HudController = require(script.Parent:WaitForChild("HudController"))

local SETTINGS = Config.SETTINGS
local player = Players.LocalPlayer

local INK = {
	panel = Color3.fromRGB(15, 17, 26),
	side = Color3.fromRGB(21, 24, 36),
	card = Color3.fromRGB(27, 31, 45),
	cardHover = Color3.fromRGB(33, 38, 55),
	track = Color3.fromRGB(46, 51, 70),
	text = Color3.fromRGB(240, 244, 252),
	dim = Color3.fromRGB(146, 156, 180),
	faint = Color3.fromRGB(96, 104, 126),
	accent = Color3.fromRGB(120, 170, 255),
	accentDeep = Color3.fromRGB(70, 110, 220),
	on = Color3.fromRGB(56, 170, 100),
	off = Color3.fromRGB(64, 68, 88),
	knob = Color3.fromRGB(248, 250, 255),
}

local WIDTH, HEIGHT = 660, 470
local SIDE_WIDTH = 168
local TOP = 78
local CONTENT_X = SIDE_WIDTH + 28
local CONTENT_WIDTH = WIDTH - CONTENT_X - 18
local FOOT = 56

export type Key =
	"fov"
	| "effects"
	| "hitboxes"
	| "autoClick"
	| "brightness"
	| "shadows"
	| "volume"
	| "stats"
	| "killFeed"
	| "nametags"

-- Numbers: their range, the step of the − and + buttons, and what a drag
-- snaps to.
type Limit = { min: number, max: number, step: number, snap: number }
local LIMITS: { [string]: Limit } = {
	fov = { min = SETTINGS.FOV_MIN, max = SETTINGS.FOV_MAX, step = 5, snap = 1 },
	brightness = { min = -5, max = 5, step = 1, snap = 1 },
	volume = { min = 0, max = 100, step = 10, snap = 5 },
}

local DEFAULTS: { [string]: any } = {
	fov = SETTINGS.FOV_DEFAULT,
	effects = true,
	hitboxes = false,
	autoClick = false,
	brightness = 0,
	shadows = true,
	volume = 100,
	stats = false,
	killFeed = true,
	nametags = true,
}

local SettingsController = {}

local values: { [string]: any } = table.clone(DEFAULTS)
local listeners: { (string, any) -> () } = {}

local panel: Frame
local tab: TextButton
local sidebar: Frame
local pageTitle: TextLabel
local pageNote: TextLabel
local statsLabel: TextLabel

type Page = {
	frame: ScrollingFrame,
	button: TextButton,
	label: string,
	note: string,
	shown: () -> boolean,
	rows: number,
	nextY: number,
}
local pages: { [string]: Page } = {}
local pageOrder: { string } = {}
local currentPage = "Gameplay"
local fit: UIScale
local isOpen = false
-- Redraws each control from `values`.
local redraws: { () -> () } = {}
-- What the world looked like before any setting touched it.
local baseExposure = 0
local baseShadows = true

--------------------------------------------------------------------------------
-- Values
--------------------------------------------------------------------------------

function SettingsController.get(key: Key): any
	return values[key]
end

function SettingsController.onChanged(listener: (string, any) -> ())
	table.insert(listeners, listener)
end

local function applyFov()
	local camera = workspace.CurrentCamera
	if camera then
		camera.FieldOfView = values.fov
	end
end

local function applyLighting()
	pcall(function()
		Lighting.ExposureCompensation = baseExposure + values.brightness * 0.1
		Lighting.GlobalShadows = baseShadows and values.shadows == true
	end)
end

-- Every sound remembers how loud it was made, and plays at that times the
-- volume setting.
local function applyVolumeTo(sound: Sound)
	local base = sound:GetAttribute("BaseVolume")
	if typeof(base) ~= "number" then
		local ok, volume = pcall(function(): number
			return sound.Volume
		end)
		base = if ok then volume else 0.5
		sound:SetAttribute("BaseVolume", base)
	end
	sound.Volume = (base :: number) * values.volume / 100
end

local function applyVolume()
	for _, root in { workspace, SoundService } do
		for _, descendant in (root :: Instance):GetDescendants() do
			if descendant:IsA("Sound") then
				applyVolumeTo(descendant)
			end
		end
	end
end

local function applyNametag(tag: Instance)
	if tag:IsA("BillboardGui") and tag.Name == "Nametag" then
		tag.Enabled = values.nametags == true
	end
end

local function applyNametags()
	for _, other in Players:GetPlayers() do
		local character = other.Character
		local head = if character then character:FindFirstChild("Head") else nil
		local tag = if head then head:FindFirstChild("Nametag") else nil
		if tag then
			applyNametag(tag)
		end
	end
end

local function apply(key: string)
	if key == "fov" then
		applyFov()
	elseif key == "brightness" or key == "shadows" then
		applyLighting()
	elseif key == "volume" then
		applyVolume()
	elseif key == "nametags" then
		applyNametags()
	elseif key == "killFeed" then
		HudController.setKillFeedShown(values.killFeed == true)
	elseif key == "stats" and statsLabel then
		statsLabel.Visible = values.stats == true
	end
end

-- Sets a value, kept to what is allowed, and tells everyone who asked.
function SettingsController.set(key: Key, value: any)
	local limit = LIMITS[key]
	if limit then
		local number = tonumber(value) or DEFAULTS[key]
		number = math.floor(number / limit.snap + 0.5) * limit.snap
		value = math.clamp(number, limit.min, limit.max)
	else
		value = value == true
	end
	values[key] = value
	apply(key)
	for _, redraw in redraws do
		redraw()
	end
	for _, listener in listeners do
		task.spawn(listener, key, value)
	end
end

-- Everything back to how it started.
function SettingsController.reset()
	for key, value in DEFAULTS do
		if values[key] ~= value then
			SettingsController.set(key :: Key, value)
		end
	end
end

--------------------------------------------------------------------------------
-- Small helpers
--------------------------------------------------------------------------------

local function corner(parent: Instance, radius: number)
	local item = Instance.new("UICorner")
	item.CornerRadius = UDim.new(0, radius)
	item.Parent = parent
end

local function text(
	name: string,
	parent: Instance,
	position: UDim2,
	size: UDim2,
	font: Enum.Font,
	color: Color3
): TextLabel
	local label = Instance.new("TextLabel")
	label.Name = name
	label.BackgroundTransparency = 1
	label.Position = position
	label.Size = size
	label.Font = font
	label.TextScaled = true
	label.TextColor3 = color
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.Text = ""
	label.Parent = parent
	return label
end

-- Small print at a fixed size, wrapping onto more lines as it needs.
local function small(label: TextLabel, size: number): TextLabel
	label.TextScaled = false
	label.TextSize = size
	label.TextWrapped = true
	label.TextYAlignment = Enum.TextYAlignment.Top
	return label
end

local function button(
	name: string,
	parent: Instance,
	position: UDim2,
	size: UDim2,
	color: Color3,
	caption: string
): TextButton
	local b = Instance.new("TextButton")
	b.Name = name
	b.Position = position
	b.Size = size
	b.BackgroundColor3 = color
	b.BorderSizePixel = 0
	b.AutoButtonColor = true
	b.Font = Enum.Font.GothamBold
	b.TextScaled = true
	b.TextColor3 = INK.text
	b.Text = caption
	b.Parent = parent
	corner(b, 8)
	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0, 7)
	padding.PaddingBottom = UDim.new(0, 7)
	padding.Parent = b
	return b
end

local function tween(instance: Instance, seconds: number, goal: { [string]: any })
	TweenService
		:Create(
			instance,
			TweenInfo.new(seconds, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			goal
		)
		:Play()
end

--------------------------------------------------------------------------------
-- Pages and rows
--------------------------------------------------------------------------------

local function refreshPages()
	local index = 0
	for _, name in pageOrder do
		local page = pages[name]
		local visible = page.shown()
		page.button.Visible = visible
		if visible then
			page.button.Position = UDim2.fromOffset(10, 12 + index * 50)
			index += 1
		end
	end
	local current = pages[currentPage]
	if not current or not current.shown() then
		currentPage = pageOrder[1]
		current = pages[currentPage]
	end
	for name, page in pages do
		local on = name == currentPage
		page.frame.Visible = on
		page.button.BackgroundColor3 = if on then INK.card else INK.side
		page.button.BackgroundTransparency = if on then 0 else 1
		local caption = page.button:FindFirstChild("Caption")
		if caption and caption:IsA("TextLabel") then
			caption.TextColor3 = if on then INK.text else INK.dim
		end
		local bar = page.button:FindFirstChild("Marker")
		if bar and bar:IsA("Frame") then
			bar.Visible = on
		end
	end
	if current and pageTitle then
		pageTitle.Text = current.label
		pageNote.Text = current.note
	end
end

function SettingsController.selectPage(name: string)
	currentPage = name
	refreshPages()
end

function SettingsController.currentPage(): string
	return currentPage
end

-- Adds a section to the sidebar, shown while `shown` says so. Returns the
-- scrolling frame its rows go in.
function SettingsController.addPage(
	name: string,
	label: string,
	shown: (() -> boolean)?,
	icon: string?,
	note: string?
): ScrollingFrame
	local frame = Instance.new("ScrollingFrame")
	frame.Name = `Page_{name}`
	frame.BackgroundTransparency = 1
	frame.BorderSizePixel = 0
	frame.Position = UDim2.fromOffset(CONTENT_X, TOP + 46)
	frame.Size = UDim2.fromOffset(CONTENT_WIDTH, HEIGHT - TOP - 46 - FOOT)
	frame.CanvasSize = UDim2.fromOffset(0, 0)
	frame.AutomaticCanvasSize = Enum.AutomaticSize.Y
	frame.ScrollBarThickness = 4
	frame.ScrollBarImageColor3 = INK.faint
	frame.ScrollingDirection = Enum.ScrollingDirection.Y
	frame.Visible = false
	frame.Parent = panel

	local b = Instance.new("TextButton")
	b.Name = `PageTab_{name}`
	b.Text = ""
	b.AutoButtonColor = false
	b.BackgroundColor3 = INK.side
	b.BorderSizePixel = 0
	b.Size = UDim2.fromOffset(SIDE_WIDTH - 20, 42)
	b.Parent = sidebar
	corner(b, 9)
	local marker = Instance.new("Frame")
	marker.Name = "Marker"
	marker.BackgroundColor3 = INK.accent
	marker.BorderSizePixel = 0
	marker.Position = UDim2.fromOffset(0, 9)
	marker.Size = UDim2.fromOffset(3, 24)
	marker.Visible = false
	marker.Parent = b
	corner(marker, 2)
	local glyph = text(
		"Icon",
		b,
		UDim2.fromOffset(12, 10),
		UDim2.fromOffset(22, 22),
		Enum.Font.GothamBold,
		INK.text
	)
	glyph.Text = icon or "•"
	glyph.TextXAlignment = Enum.TextXAlignment.Center
	text(
		"Caption",
		b,
		UDim2.fromOffset(42, 12),
		UDim2.fromOffset(SIDE_WIDTH - 70, 18),
		Enum.Font.GothamBold,
		INK.dim
	).Text =
		label
	b.Activated:Connect(function()
		SettingsController.selectPage(name)
	end)

	pages[name] = {
		frame = frame,
		button = b,
		label = label,
		note = note or "",
		shown = shown or function(): boolean
			return true
		end,
		rows = 0,
		nextY = 0,
	}
	table.insert(pageOrder, name)
	refreshPages()
	return frame
end

function SettingsController.refreshPages()
	refreshPages()
end

-- A row on a page: an icon, a title and a line of explanation; controls go
-- on its right.
local function row(
	pageName: string,
	name: string,
	height: number,
	icon: string,
	title: string,
	note: string
): Frame
	local page = pages[pageName]
	local frame = Instance.new("Frame")
	frame.Name = name
	frame.Position = UDim2.fromOffset(0, page.nextY)
	frame.Size = UDim2.new(1, -10, 0, height)
	frame.BackgroundColor3 = INK.card
	frame.BorderSizePixel = 0
	frame.Parent = page.frame
	corner(frame, 10)
	local edge = Instance.new("UIStroke")
	edge.Color = Color3.fromRGB(255, 255, 255)
	edge.Transparency = 0.94
	edge.Parent = frame
	page.nextY += height + 8
	page.rows += 1

	local badge = Instance.new("Frame")
	badge.Name = "Badge"
	badge.BackgroundColor3 = INK.track
	badge.BorderSizePixel = 0
	badge.Position = UDim2.fromOffset(12, 12)
	badge.Size = UDim2.fromOffset(34, 34)
	badge.Parent = frame
	corner(badge, 9)
	local glyph = text(
		"Icon",
		badge,
		UDim2.fromScale(0.15, 0.15),
		UDim2.fromScale(0.7, 0.7),
		Enum.Font.GothamBold,
		INK.text
	)
	glyph.Text = icon
	glyph.TextXAlignment = Enum.TextXAlignment.Center

	-- Room on the right for the control: a slider row's − value + is wider
	-- than a switch.
	local reserve = if height >= 90 then 160 else 96
	local heading = text(
		"Title",
		frame,
		UDim2.fromOffset(58, 11),
		UDim2.new(1, -(58 + reserve), 0, 18),
		Enum.Font.GothamBold,
		INK.text
	)
	heading.TextScaled = false
	heading.TextSize = 16
	heading.Text = title
	local explain = small(
		text(
			"Note",
			frame,
			UDim2.fromOffset(58, 32),
			UDim2.new(1, -(58 + reserve), 0, height - 38),
			Enum.Font.Gotham,
			INK.dim
		),
		13
	)
	explain.Text = note
	return frame
end

-- A switch for a true/false setting: a pill with a knob that slides across.
local function switch(parent: Frame, key: Key)
	local toggle = Instance.new("TextButton")
	toggle.Name = "Toggle"
	toggle.AutoButtonColor = false
	toggle.AnchorPoint = Vector2.new(1, 0)
	toggle.Position = UDim2.new(1, -14, 0, 14)
	toggle.Size = UDim2.fromOffset(64, 30)
	toggle.BackgroundColor3 = INK.off
	toggle.BorderSizePixel = 0
	toggle.Font = Enum.Font.GothamBold
	toggle.TextSize = 11
	toggle.TextColor3 = INK.text
	toggle.Text = "OFF"
	toggle.Parent = parent
	corner(toggle, 15)
	local knob = Instance.new("Frame")
	knob.Name = "Knob"
	knob.BackgroundColor3 = INK.knob
	knob.BorderSizePixel = 0
	knob.Size = UDim2.fromOffset(24, 24)
	knob.Position = UDim2.fromOffset(3, 3)
	knob.Parent = toggle
	corner(knob, 12)
	local padding = Instance.new("UIPadding")
	padding.Parent = toggle

	toggle.Activated:Connect(function()
		SettingsController.set(key, not values[key])
	end)
	table.insert(redraws, function()
		local on = values[key] == true
		toggle.Text = if on then "ON" else "OFF"
		-- The word sits on the side the knob is not.
		padding.PaddingLeft = UDim.new(0, if on then 0 else 26)
		padding.PaddingRight = UDim.new(0, if on then 26 else 0)
		tween(toggle, 0.15, { BackgroundColor3 = if on then INK.on else INK.off })
		tween(knob, 0.15, { Position = UDim2.fromOffset(if on then 37 else 3, 3) })
	end)
end

local function shown(key: Key, value: number): string
	if key == "fov" then
		return `{value}°`
	elseif key == "volume" then
		return `{value}%`
	elseif key == "brightness" then
		return if value > 0 then `+{value}` else tostring(value)
	end
	return tostring(value)
end

-- A number: − and + either side of its value, and a bar under the row you
-- can click or drag.
local function slider(parent: Frame, key: Key)
	local limit = LIMITS[key]
	local minus = button(
		"Minus",
		parent,
		UDim2.new(1, -146, 0, 12),
		UDim2.fromOffset(32, 32),
		INK.track,
		"−"
	)
	local value = text(
		"Value",
		parent,
		UDim2.new(1, -110, 0, 16),
		UDim2.fromOffset(60, 24),
		Enum.Font.FredokaOne,
		INK.text
	)
	value.TextXAlignment = Enum.TextXAlignment.Center
	local plus =
		button("Plus", parent, UDim2.new(1, -46, 0, 12), UDim2.fromOffset(32, 32), INK.track, "+")
	minus.Activated:Connect(function()
		SettingsController.set(key, values[key] - limit.step)
	end)
	plus.Activated:Connect(function()
		SettingsController.set(key, values[key] + limit.step)
	end)

	local track = Instance.new("TextButton")
	track.Name = "Track"
	track.Text = ""
	track.AutoButtonColor = false
	track.Position = UDim2.fromOffset(58, 70)
	track.Size = UDim2.new(1, -74, 0, 8)
	track.BackgroundColor3 = INK.track
	track.BorderSizePixel = 0
	track.Parent = parent
	corner(track, 4)
	local fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.BackgroundColor3 = INK.accent
	fill.BorderSizePixel = 0
	fill.Parent = track
	corner(fill, 4)
	local gradient = Instance.new("UIGradient")
	gradient.Color = ColorSequence.new(INK.accentDeep, INK.accent)
	gradient.Parent = fill
	local knob = Instance.new("Frame")
	knob.Name = "Knob"
	knob.AnchorPoint = Vector2.new(0.5, 0.5)
	knob.BackgroundColor3 = INK.knob
	knob.BorderSizePixel = 0
	knob.Size = UDim2.fromOffset(18, 18)
	knob.Parent = track
	corner(knob, 9)
	local ring = Instance.new("UIStroke")
	ring.Color = INK.accent
	ring.Thickness = 2
	ring.Parent = knob

	local function setFrom(x: number)
		local width = track.AbsoluteSize.X
		if width <= 0 then
			return
		end
		local fraction = math.clamp((x - track.AbsolutePosition.X) / width, 0, 1)
		SettingsController.set(key, limit.min + fraction * (limit.max - limit.min))
	end
	local dragging = false
	track.MouseButton1Down:Connect(function(x: number)
		dragging = true
		setFrom(x)
	end)
	pcall(function()
		UserInputService.InputChanged:Connect(function(input: InputObject)
			if
				dragging
				and (
					input.UserInputType == Enum.UserInputType.MouseMovement
					or input.UserInputType == Enum.UserInputType.Touch
				)
			then
				setFrom(input.Position.X)
			end
		end)
		UserInputService.InputEnded:Connect(function(input: InputObject)
			if
				input.UserInputType == Enum.UserInputType.MouseButton1
				or input.UserInputType == Enum.UserInputType.Touch
			then
				dragging = false
			end
		end)
	end)

	table.insert(redraws, function()
		value.Text = shown(key, values[key])
		local fraction = (values[key] - limit.min) / (limit.max - limit.min)
		fill.Size = UDim2.fromScale(math.clamp(fraction, 0, 1), 1)
		knob.Position = UDim2.fromScale(math.clamp(fraction, 0, 1), 0.5)
	end)
end

--------------------------------------------------------------------------------
-- FPS and ping
--------------------------------------------------------------------------------

local function buildStats(gui: ScreenGui)
	statsLabel = Instance.new("TextLabel")
	statsLabel.Name = "Stats"
	statsLabel.AnchorPoint = Vector2.new(1, 0)
	statsLabel.Position = UDim2.new(1, -12, 0, 48)
	statsLabel.Size = UDim2.fromOffset(150, 26)
	statsLabel.BackgroundColor3 = INK.panel
	statsLabel.BackgroundTransparency = 0.25
	statsLabel.BorderSizePixel = 0
	statsLabel.Font = Enum.Font.GothamBold
	statsLabel.TextSize = 14
	statsLabel.TextColor3 = INK.text
	statsLabel.Text = "— FPS · — ms"
	statsLabel.Visible = false
	statsLabel.Parent = gui
	corner(statsLabel, 8)

	local frames, since = 0, os.clock()
	RunService.Heartbeat:Connect(function()
		frames += 1
		local now = os.clock()
		if now - since < 0.5 then
			return
		end
		local fps = math.floor(frames / (now - since) + 0.5)
		frames, since = 0, now
		if not statsLabel.Visible then
			return
		end
		local ok, ping = pcall(function(): number
			return (player :: any):GetNetworkPing() * 1000
		end)
		statsLabel.Text = if ok then `{fps} FPS · {math.floor(ping + 0.5)} ms` else `{fps} FPS`
		statsLabel.TextColor3 = if fps >= 50
			then INK.text
			elseif fps >= 30 then Color3.fromRGB(255, 214, 110)
			else Color3.fromRGB(255, 110, 110)
	end)
end

--------------------------------------------------------------------------------
-- Build
--------------------------------------------------------------------------------

local function build()
	local gui = Instance.new("ScreenGui")
	gui.Name = "SwordArenaSettings"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 5
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

	panel = Instance.new("Frame")
	panel.Name = "Panel"
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5)
	panel.Size = UDim2.fromOffset(WIDTH, HEIGHT)
	panel.BackgroundColor3 = INK.panel
	panel.BackgroundTransparency = 0.03
	panel.BorderSizePixel = 0
	panel.Visible = false
	panel.Parent = gui
	corner(panel, 16)
	local ring = Instance.new("UIStroke")
	ring.Color = INK.accent
	ring.Thickness = 1.5
	ring.Transparency = 0.55
	ring.Parent = panel
	local sheen = Instance.new("UIGradient")
	sheen.Rotation = 90
	sheen.Transparency = NumberSequence.new(0, 0.08)
	sheen.Parent = panel

	fit = Instance.new("UIScale")
	fit.Parent = panel

	-- Header.
	local heading = text(
		"Title",
		panel,
		UDim2.fromOffset(22, 16),
		UDim2.fromOffset(260, 30),
		Enum.Font.FredokaOne,
		INK.text
	)
	heading.Text = "⚙️  SETTINGS"
	small(
		text(
			"Subtitle",
			panel,
			UDim2.fromOffset(24, 50),
			UDim2.fromOffset(340, 16),
			Enum.Font.Gotham,
			INK.faint
		),
		12
	).Text =
		"Your own screen and controls · lasts this visit"
	local close = button(
		"Close",
		panel,
		UDim2.fromOffset(WIDTH - 52, 16),
		UDim2.fromOffset(36, 36),
		INK.card,
		"X"
	)
	close.TextColor3 = INK.dim
	close.Activated:Connect(function()
		SettingsController.setOpen(false)
	end)
	local rule = Instance.new("Frame")
	rule.Name = "Rule"
	rule.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	rule.BackgroundTransparency = 0.93
	rule.BorderSizePixel = 0
	rule.Position = UDim2.fromOffset(18, TOP - 6)
	rule.Size = UDim2.fromOffset(WIDTH - 36, 1)
	rule.Parent = panel

	-- Sidebar.
	sidebar = Instance.new("Frame")
	sidebar.Name = "Sidebar"
	sidebar.BackgroundColor3 = INK.side
	sidebar.BorderSizePixel = 0
	sidebar.Position = UDim2.fromOffset(14, TOP + 4)
	sidebar.Size = UDim2.fromOffset(SIDE_WIDTH, HEIGHT - TOP - 18)
	sidebar.Parent = panel
	corner(sidebar, 12)

	-- The open section's name over its rows.
	pageTitle = text(
		"PageTitle",
		panel,
		UDim2.fromOffset(CONTENT_X + 2, TOP + 4),
		UDim2.fromOffset(260, 22),
		Enum.Font.FredokaOne,
		INK.text
	)
	pageNote = text(
		"PageNote",
		panel,
		UDim2.fromOffset(CONTENT_X + 2, TOP + 27),
		UDim2.fromOffset(CONTENT_WIDTH, 16),
		Enum.Font.Gotham,
		INK.faint
	)
	small(pageNote, 13)

	SettingsController.addPage("Gameplay", "GAMEPLAY", nil, "🎮", "How the game plays for you.")
	SettingsController.addPage(
		"Graphics",
		"GRAPHICS",
		nil,
		"🎨",
		"How the world looks on your screen."
	)
	SettingsController.addPage(
		"Interface",
		"INTERFACE",
		nil,
		"🖥️",
		"What the screen shows you."
	)

	-- Gameplay.
	switch(
		row(
			"Gameplay",
			"AutoClick",
			84,
			"🖱️",
			"Auto clicker",
			"A click then a double-click: one full heavy swing each time your sword is ready. No spam."
		),
		"autoClick"
	)
	switch(
		row(
			"Gameplay",
			"Hitboxes",
			70,
			"🎯",
			"Show enemy hitboxes",
			"Outlines other players' hitboxes."
		),
		"hitboxes"
	)
	slider(
		row("Gameplay", "Volume", 90, "🔊", "Sound effects", "Swords, steps and the rest."),
		"volume"
	)

	-- Graphics.
	slider(
		row(
			"Graphics",
			"Fov",
			90,
			"👁️",
			"Field of view",
			`How wide you see. {SETTINGS.FOV_MIN}° to {SETTINGS.FOV_MAX}°; Roblox's normal is 70.`
		),
		"fov"
	)
	slider(
		row(
			"Graphics",
			"Brightness",
			90,
			"☀️",
			"Brightness",
			"Lighter or darker, on your screen only."
		),
		"brightness"
	)
	switch(
		row("Graphics", "Shadows", 70, "🌗", "Shadows", "Off can help a slow device."),
		"shadows"
	)
	switch(
		row(
			"Graphics",
			"Effects",
			70,
			"✨",
			"Visual effects",
			"Snow, trails, sparkles. Swings always show."
		),
		"effects"
	)

	-- Interface.
	switch(
		row("Interface", "Stats", 70, "📈", "FPS and ping", "A small counter in the top corner."),
		"stats"
	)
	switch(
		row("Interface", "KillFeed", 70, "⚔️", "Kill feed", "Who took down whom."),
		"killFeed"
	)
	switch(
		row(
			"Interface",
			"Nametags",
			70,
			"🏷️",
			"Name tags",
			"Names and time over everyone's heads."
		),
		"nametags"
	)

	-- Footer.
	local reset = button(
		"Reset",
		panel,
		UDim2.fromOffset(CONTENT_X, HEIGHT - FOOT + 10),
		UDim2.fromOffset(210, 34),
		INK.card,
		"↺  RESET TO DEFAULTS"
	)
	reset.TextScaled = false
	reset.TextSize = 13
	reset.TextColor3 = INK.dim
	reset.Activated:Connect(function()
		SettingsController.reset()
	end)

	buildStats(gui)

	tab = HudController.makeTab(
		gui,
		"SettingsTab",
		"⚙️",
		"SETTINGS",
		HudController.TAB_Y.Settings,
		INK.accent
	)
	tab.Activated:Connect(function()
		SettingsController.setOpen(not isOpen)
	end)

	for _, redraw in redraws do
		redraw()
	end
	refreshPages()
	gui.Parent = player:WaitForChild("PlayerGui")
end

local function fitToScreen()
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	local view = camera.ViewportSize
	fit.Scale = math.clamp(math.min((view.X - 40) / WIDTH, (view.Y - 80) / HEIGHT), 0.45, 1)
end

function SettingsController.isOpen(): boolean
	return isOpen
end

function SettingsController.setOpen(open: boolean)
	isOpen = open
	HudController.notePanel("Settings", open)
	if open then
		HudController.closeOtherPanels("Settings")
		refreshPages()
		fitToScreen()
		panel.Visible = true
		panel.Position = UDim2.fromScale(0.5, 0.54)
		tween(panel, 0.2, { Position = UDim2.fromScale(0.5, 0.5) })
		return
	end
	panel.Visible = false
end

--------------------------------------------------------------------------------
-- Lifecycle
--------------------------------------------------------------------------------

function SettingsController.init()
	pcall(function()
		baseExposure = Lighting.ExposureCompensation
		baseShadows = Lighting.GlobalShadows
	end)
	build()
end

function SettingsController.start()
	HudController.registerPanel("Settings", function(open: boolean)
		if not open and isOpen then
			SettingsController.setOpen(false)
		end
	end)

	-- Keep the field of view through respawns and camera changes.
	applyFov()
	player.CharacterAdded:Connect(function()
		task.wait()
		applyFov()
	end)
	workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(applyFov)

	-- New sounds and name tags follow the settings as they appear.
	workspace.DescendantAdded:Connect(function(descendant: Instance)
		if descendant:IsA("Sound") then
			if values.volume ~= 100 then
				applyVolumeTo(descendant)
			end
		elseif descendant.Name == "Nametag" then
			applyNametag(descendant)
		elseif descendant:IsA("Model") and values.nametags ~= true then
			-- A character arriving with its tag already on.
			local tag = descendant:FindFirstChild("Nametag", true)
			if tag then
				applyNametag(tag)
			end
		end
	end)
end

return SettingsController
