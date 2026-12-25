--!strict
-- The SETTINGS tab, under SWORDS: field of view, visual effects, enemy
-- hitboxes, and the auto clicker.
--
-- Everything here is your own screen and your own input. Other systems read
-- the values with SettingsController.get and hear about changes with
-- onChanged. Nothing is sent to the server except, through the auto clicker,
-- ordinary swings -- which the server caps for everyone alike.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))

local HudController = require(script.Parent:WaitForChild("HudController"))

local SETTINGS = Config.SETTINGS
local player = Players.LocalPlayer

local INK = {
	panel = Color3.fromRGB(18, 20, 30),
	card = Color3.fromRGB(28, 32, 44),
	track = Color3.fromRGB(44, 48, 64),
	text = Color3.fromRGB(240, 244, 252),
	dim = Color3.fromRGB(150, 160, 182),
	accent = Color3.fromRGB(120, 170, 255),
	on = Color3.fromRGB(52, 150, 88),
	off = Color3.fromRGB(70, 74, 92),
}

local WIDTH, HEIGHT = 480, 496
-- Where the pages start, under the title and the page tabs.
local PAGE_TOP = 104

export type Key = "fov" | "effects" | "hitboxes" | "autoClick" | "cps"

local SettingsController = {}

local values: { [string]: any } = {
	fov = SETTINGS.FOV_DEFAULT,
	effects = true,
	hitboxes = false,
	autoClick = false,
	cps = SETTINGS.AUTO_CLICK_DEFAULT_CPS,
}

local listeners: { (string, any) -> () } = {}

local panel: Frame
local tab: TextButton
-- Where cards go while building: the GENERAL page.
local cardParent: Frame
local pageBar: Frame

type Page = { frame: Frame, button: TextButton, shown: () -> boolean }
local pages: { [string]: Page } = {}
local pageOrder: { string } = {}
local currentPage = "General"
local fit: UIScale
local isOpen = false
-- Redraws each control from `values`.
local redraws: { () -> () } = {}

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

-- Sets a value, clamped to what is allowed, and tells everyone who asked.
function SettingsController.set(key: Key, value: any)
	if key == "fov" then
		value = math.clamp(
			math.floor(tonumber(value) or SETTINGS.FOV_DEFAULT),
			SETTINGS.FOV_MIN,
			SETTINGS.FOV_MAX
		)
	elseif key == "cps" then
		value = math.clamp(math.floor(tonumber(value) or 1), 1, SETTINGS.AUTO_CLICK_MAX_CPS)
	else
		value = value == true
	end
	values[key] = value

	if key == "fov" then
		applyFov()
	end
	for _, redraw in redraws do
		redraw()
	end
	for _, listener in listeners do
		task.spawn(listener, key, value)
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
	padding.PaddingTop = UDim.new(0, 6)
	padding.PaddingBottom = UDim.new(0, 6)
	padding.Parent = b
	return b
end

-- A card with a title and a line of explanation; controls go on its right.
local function card(
	name: string,
	y: number,
	height: number,
	title: string,
	note: string
): (Frame, TextLabel)
	local frame = Instance.new("Frame")
	frame.Name = name
	frame.Position = UDim2.fromOffset(20, y)
	frame.Size = UDim2.fromOffset(WIDTH - 40, height)
	frame.BackgroundColor3 = INK.card
	frame.BorderSizePixel = 0
	frame.Parent = cardParent
	corner(frame, 10)
	text(
		"Title",
		frame,
		UDim2.fromOffset(14, 10),
		UDim2.fromOffset(250, 20),
		Enum.Font.GothamBold,
		INK.text
	).Text =
		title
	local explain = text(
		"Note",
		frame,
		UDim2.fromOffset(14, 34),
		UDim2.fromOffset(250, 28),
		Enum.Font.Gotham,
		INK.dim
	)
	explain.TextWrapped = true
	explain.Text = note
	return frame, explain
end

-- An ON/OFF switch for a true/false setting.
local function switch(parent: Frame, key: Key)
	local toggle =
		button("Toggle", parent, UDim2.new(1, -96, 0, 16), UDim2.fromOffset(82, 34), INK.off, "OFF")
	toggle.Activated:Connect(function()
		SettingsController.set(key, not values[key])
	end)
	table.insert(redraws, function()
		local on = values[key] == true
		toggle.Text = if on then "ON" else "OFF"
		toggle.BackgroundColor3 = if on then INK.on else INK.off
	end)
end

-- A number with − and + buttons either side.
local function stepper(parent: Frame, key: Key, step: number, suffix: string, y: number)
	local minus = button(
		"Minus",
		parent,
		UDim2.new(1, -150, 0, y),
		UDim2.fromOffset(34, 34),
		INK.track,
		"−"
	)
	local value = text(
		"Value",
		parent,
		UDim2.new(1, -112, 0, y + 4),
		UDim2.fromOffset(66, 26),
		Enum.Font.FredokaOne,
		INK.text
	)
	value.TextXAlignment = Enum.TextXAlignment.Center
	local plus =
		button("Plus", parent, UDim2.new(1, -44, 0, y), UDim2.fromOffset(34, 34), INK.track, "+")
	minus.Activated:Connect(function()
		SettingsController.set(key, values[key] - step)
	end)
	plus.Activated:Connect(function()
		SettingsController.set(key, values[key] + step)
	end)
	table.insert(redraws, function()
		value.Text = `{values[key]}{suffix}`
	end)
end

--------------------------------------------------------------------------------
-- Pages
--------------------------------------------------------------------------------

local function refreshPages()
	local index = 0
	for _, name in pageOrder do
		local page = pages[name]
		local visible = page.shown()
		page.button.Visible = visible
		if visible then
			page.button.Position = UDim2.fromOffset(20 + index * 132, 0)
			index += 1
		end
	end
	local current = pages[currentPage]
	if not current or not current.shown() then
		currentPage = "General"
	end
	for name, page in pages do
		local on = name == currentPage
		page.frame.Visible = on
		page.button.BackgroundColor3 = if on then INK.accent else INK.card
		page.button.TextColor3 = if on then Color3.fromRGB(14, 18, 30) else INK.dim
	end
end

function SettingsController.selectPage(name: string)
	currentPage = name
	refreshPages()
end

function SettingsController.currentPage(): string
	return currentPage
end

-- Adds a page under its own tab at the top of the panel, shown while
-- `shown` says so. Returns the frame to fill; it is WIDTH wide.
function SettingsController.addPage(name: string, label: string, shown: (() -> boolean)?): Frame
	local frame = Instance.new("Frame")
	frame.Name = `Page_{name}`
	frame.BackgroundTransparency = 1
	frame.Position = UDim2.fromOffset(0, PAGE_TOP)
	frame.Size = UDim2.fromOffset(WIDTH, HEIGHT - PAGE_TOP - 12)
	frame.Visible = false
	frame.Parent = panel

	local b = button(
		`PageTab_{name}`,
		pageBar,
		UDim2.fromOffset(0, 0),
		UDim2.fromOffset(124, 32),
		INK.card,
		label
	)
	b.Activated:Connect(function()
		SettingsController.selectPage(name)
	end)

	pages[name] = {
		frame = frame,
		button = b,
		shown = shown or function(): boolean
			return true
		end,
	}
	table.insert(pageOrder, name)
	refreshPages()
	return frame
end

function SettingsController.refreshPages()
	refreshPages()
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
	panel.BackgroundTransparency = 0.04
	panel.BorderSizePixel = 0
	panel.Visible = false
	panel.Parent = gui
	corner(panel, 14)
	local ring = Instance.new("UIStroke")
	ring.Color = INK.accent
	ring.Thickness = 1.5
	ring.Transparency = 0.4
	ring.Parent = panel

	fit = Instance.new("UIScale")
	fit.Parent = panel

	text(
		"Title",
		panel,
		UDim2.fromOffset(20, 14),
		UDim2.fromOffset(300, 30),
		Enum.Font.FredokaOne,
		INK.text
	).Text =
		"⚙️  SETTINGS"
	local close = button(
		"Close",
		panel,
		UDim2.fromOffset(WIDTH - 50, 14),
		UDim2.fromOffset(34, 34),
		INK.card,
		"X"
	)
	close.TextColor3 = INK.dim
	close.Activated:Connect(function()
		SettingsController.setOpen(false)
	end)

	pageBar = Instance.new("Frame")
	pageBar.Name = "PageBar"
	pageBar.BackgroundTransparency = 1
	pageBar.Position = UDim2.fromOffset(0, 58)
	pageBar.Size = UDim2.fromOffset(WIDTH, 32)
	pageBar.Parent = panel

	cardParent = SettingsController.addPage("General", "GENERAL")

	-- Field of view: a bar you can click, and − / + for fine steps.
	local fov = card(
		"Fov",
		0,
		104,
		"Field of view",
		`How wide you see. {SETTINGS.FOV_MIN} to {SETTINGS.FOV_MAX}; Roblox's normal is 70.`
	)
	stepper(fov, "fov", 5, "", 14)
	local track = Instance.new("TextButton")
	track.Name = "Track"
	track.Text = ""
	track.AutoButtonColor = false
	track.Position = UDim2.fromOffset(14, 74)
	track.Size = UDim2.new(1, -28, 0, 12)
	track.BackgroundColor3 = INK.track
	track.BorderSizePixel = 0
	track.Parent = fov
	corner(track, 6)
	local fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.BackgroundColor3 = INK.accent
	fill.BorderSizePixel = 0
	fill.Parent = track
	corner(fill, 6)
	track.MouseButton1Down:Connect(function(x: number)
		local width = track.AbsoluteSize.X
		if width <= 0 then
			return
		end
		local fraction = math.clamp((x - track.AbsolutePosition.X) / width, 0, 1)
		SettingsController.set(
			"fov",
			SETTINGS.FOV_MIN + fraction * (SETTINGS.FOV_MAX - SETTINGS.FOV_MIN)
		)
	end)
	table.insert(redraws, function()
		local fraction = (values.fov - SETTINGS.FOV_MIN) / (SETTINGS.FOV_MAX - SETTINGS.FOV_MIN)
		fill.Size = UDim2.fromScale(math.clamp(fraction, 0.02, 1), 1)
	end)

	local effects =
		card("Effects", 116, 70, "Visual effects", "Snow, trails, sparkles. Swings always show.")
	switch(effects, "effects")
	local hitboxes =
		card("Hitboxes", 198, 70, "Show enemy hitboxes", "Outlines other players' hitboxes.")
	switch(hitboxes, "hitboxes")

	local auto, autoNote = card(
		"AutoClick",
		280,
		96,
		"Auto clicker",
		`Swings for you while your sword is out. Max {SETTINGS.AUTO_CLICK_MAX_CPS} CPS; sword cooldowns still apply.`
	)
	autoNote.Size = UDim2.fromOffset(260, 46)
	switch(auto, "autoClick")
	stepper(auto, "cps", 1, " CPS", 56)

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
	gui.Parent = player:WaitForChild("PlayerGui")
end

local function fitToScreen()
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	local view = camera.ViewportSize
	fit.Scale = math.clamp(math.min((view.X - 40) / WIDTH, (view.Y - 80) / HEIGHT), 0.5, 1)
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
		TweenService:Create(
			panel,
			TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ Position = UDim2.fromScale(0.5, 0.5) }
		):Play()
		return
	end
	panel.Visible = false
end

--------------------------------------------------------------------------------
-- Lifecycle
--------------------------------------------------------------------------------

function SettingsController.init()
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
end

return SettingsController
