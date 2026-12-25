--!strict
-- The HUD: survival timer, time balance, sword shop and kill feed.
--
-- Built in code rather than as Rojo-defined instances so there is one place to
-- read, and so restyling means editing values here instead of clicking through
-- the Explorer. Everything is positioned in scale, not offset, so it holds up
-- on phone, tablet and desktop.
--
-- The sword icons are drawn from Frames — blade, guard, grip, pommel — rather
-- than uploaded images, so the shop looks like something without needing any
-- asset uploaded to Roblox first.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local Types = require(Shared:WaitForChild("Types"))
local Area = require(Shared:WaitForChild("Util"):WaitForChild("Area"))

local player = Players.LocalPlayer

local FEED_LIMIT = 5
local FEED_LIFETIME = 6

local INK = {
	panel = Color3.fromRGB(16, 18, 26),
	panelEdge = Color3.fromRGB(74, 84, 110),
	row = Color3.fromRGB(30, 34, 46),
	rowEquipped = Color3.fromRGB(38, 68, 112),
	rowLocked = Color3.fromRGB(24, 26, 34),
	text = Color3.fromRGB(240, 244, 252),
	dim = Color3.fromRGB(150, 160, 182),
	gold = Color3.fromRGB(255, 206, 92),
	good = Color3.fromRGB(130, 230, 150),
	bad = Color3.fromRGB(240, 118, 118),
}

local HudController = {}

local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

-- A phone or tablet: a touch screen and no keyboard. The layout makes room
-- for thumbs (bigger tabs, a wider shop) and for Roblox's own thumbstick in
-- the bottom-left corner and jump button in the bottom-right.
HudController.TOUCH = (function(): boolean
	local ok, touch = pcall(function(): boolean
		return UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
	end)
	return ok and touch == true
end)()

-- The size of every tab on the right edge.
HudController.TAB_SIZE = if HudController.TOUCH
	then UDim2.fromScale(0.15, 0.095)
	else UDim2.fromScale(0.095, 0.075)

local killFeed: RemoteEvent
local playerState: RemoteEvent
local notice: RemoteEvent
local requestSword: RemoteEvent

local zoneLabel: TextLabel
local timeLabel: TextLabel
local multiplierLabel: TextLabel
local noticeLabel: TextLabel
local feedFrame: Frame

type Row = {
	button: TextButton,
	status: TextLabel,
	stats: SwordStatsLike,
}

type SwordStatsLike = Config.SwordStats

local rows: { [string]: Row } = {}

local shopPanel: Frame
local shopOpen = false

local SHOP_OPEN_POSITION = UDim2.fromScale(0.985, 0.5)
local SHOP_SHUT_POSITION = UDim2.fromScale(1.3, 0.5)

--------------------------------------------------------------------------------
-- Small builders
--------------------------------------------------------------------------------

local function corner(parent: Instance, radius: number)
	local item = Instance.new("UICorner")
	item.CornerRadius = UDim.new(0, radius)
	item.Parent = parent
end

local function label(name: string, parent: Instance): TextLabel
	local text = Instance.new("TextLabel")
	text.Name = name
	text.BackgroundTransparency = 1
	text.Font = Enum.Font.GothamBold
	text.TextColor3 = INK.text
	text.TextScaled = true
	text.Text = ""
	text.Parent = parent
	return text
end

local function block(name: string, parent: Instance, color: Color3): Frame
	local frame = Instance.new("Frame")
	frame.Name = name
	frame.BackgroundColor3 = color
	frame.BorderSizePixel = 0
	frame.Parent = parent
	return frame
end

-- An upright sword drawn from four rectangles. `holder` is expected to be
-- roughly square; everything inside is positioned in scale so it survives any
-- size the layout gives it.
local function drawSword(holder: Frame, blade: Color3, guard: Color3, grip: Color3)
	local bladeFrame = block("Blade", holder, blade)
	bladeFrame.AnchorPoint = Vector2.new(0.5, 0)
	bladeFrame.Position = UDim2.fromScale(0.5, 0.04)
	bladeFrame.Size = UDim2.fromScale(0.17, 0.56)
	corner(bladeFrame, 2)

	-- A lighter sliver down one edge reads as a bevel.
	local shine = block("Shine", bladeFrame, Color3.fromRGB(255, 255, 255))
	shine.BackgroundTransparency = 0.6
	shine.Position = UDim2.fromScale(0.1, 0.06)
	shine.Size = UDim2.fromScale(0.22, 0.88)

	local tip = block("Tip", holder, blade)
	tip.AnchorPoint = Vector2.new(0.5, 1)
	tip.Position = UDim2.fromScale(0.5, 0.06)
	tip.Size = UDim2.fromScale(0.12, 0.08)
	tip.Rotation = 45

	local crossguard = block("Guard", holder, guard)
	crossguard.AnchorPoint = Vector2.new(0.5, 0.5)
	crossguard.Position = UDim2.fromScale(0.5, 0.63)
	crossguard.Size = UDim2.fromScale(0.66, 0.08)
	corner(crossguard, 3)

	local gripFrame = block("Grip", holder, grip)
	gripFrame.AnchorPoint = Vector2.new(0.5, 0)
	gripFrame.Position = UDim2.fromScale(0.5, 0.68)
	gripFrame.Size = UDim2.fromScale(0.13, 0.22)
	corner(gripFrame, 2)

	local pommel = block("Pommel", holder, guard)
	pommel.AnchorPoint = Vector2.new(0.5, 1)
	pommel.Position = UDim2.fromScale(0.5, 0.96)
	pommel.Size = UDim2.fromScale(0.26, 0.09)
	corner(pommel, 4)
end

-- A 3D picture of the real sword, from the models the server keeps in
-- ReplicatedStorage. Blade up and to the right, the flat of it facing you.
local function swordIcon(parent: Instance, id: string): ViewportFrame
	local view = Instance.new("ViewportFrame")
	view.Name = "Icon"
	view.BackgroundColor3 = Color3.fromRGB(22, 26, 38)
	view.BorderSizePixel = 0
	view.Ambient = Color3.fromRGB(150, 150, 165)
	view.LightColor = Color3.fromRGB(255, 250, 240)
	view.LightDirection = Vector3.new(-0.4, -1, -0.6)
	view.Parent = parent
	corner(view, 8)

	local camera = Instance.new("Camera")
	camera.FieldOfView = 30
	camera.Parent = view
	view.CurrentCamera = camera

	task.spawn(function()
		-- The server makes the models when it starts; a client can get here
		-- first, so wait a little.
		local ok, folder = pcall(function(): Instance?
			return ReplicatedStorage:WaitForChild("SwordModels", 30)
		end)
		local template = if ok and folder then folder:FindFirstChild(id) else nil
		if not template or not template:IsA("Model") then
			return
		end
		local model = template:Clone()
		local front = model:GetAttribute("FrontZ")
		local back = model:GetAttribute("BackZ")
		if typeof(front) ~= "number" or typeof(back) ~= "number" then
			return
		end
		local middle = (front + back) / 2
		-- The blade runs along the model's -Z; this turns it to point up and
		-- right, with the flat toward the camera, and puts its middle at the
		-- origin.
		local diagonal =
			CFrame.fromMatrix(Vector3.zero, Vector3.new(0, 0, 1), Vector3.new(-0.7071, 0.7071, 0))
		model:PivotTo(diagonal * CFrame.new(0, 0, -middle))
		model.Parent = view

		local fit = (back - front) * 0.8
		local distance = fit / (2 * math.tan(math.rad(camera.FieldOfView / 2)))
		camera.CFrame = CFrame.lookAt(Vector3.new(0, 0, distance), Vector3.zero)
	end)

	return view
end

local function formatTime(value: number): string
	if value >= 1000 then
		return string.format("%.1fk", value / 1000)
	end
	return tostring(math.floor(value))
end

--------------------------------------------------------------------------------
-- Sword shop
--------------------------------------------------------------------------------

local function buildShop(gui: ScreenGui)
	local holder = block("SwordShop", gui, INK.panel)
	holder.AnchorPoint = Vector2.new(1, 0.5)
	holder.Position = SHOP_SHUT_POSITION
	holder.Size = if HudController.TOUCH
		then UDim2.fromScale(0.42, 0.8)
		else UDim2.fromScale(0.24, 0.62)
	holder.BackgroundTransparency = 0.1
	holder.Visible = false
	corner(holder, 12)
	shopPanel = holder

	local edge = Instance.new("UIStroke")
	edge.Color = INK.panelEdge
	edge.Thickness = 1.5
	edge.Transparency = 0.35
	edge.Parent = holder

	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0, 10)
	padding.PaddingBottom = UDim.new(0, 10)
	padding.PaddingLeft = UDim.new(0, 10)
	padding.PaddingRight = UDim.new(0, 10)
	padding.Parent = holder

	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Vertical
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 8)
	layout.Parent = holder

	-- Header: a small sword glyph beside the word SWORDS.
	local header = Instance.new("Frame")
	header.Name = "Header"
	header.BackgroundTransparency = 1
	header.LayoutOrder = 0
	header.Size = UDim2.new(1, 0, 0, 34)
	header.Parent = holder

	local glyph = Instance.new("Frame")
	glyph.Name = "Glyph"
	glyph.BackgroundTransparency = 1
	glyph.AnchorPoint = Vector2.new(0, 0.5)
	glyph.Position = UDim2.fromScale(0.02, 0.5)
	glyph.Size = UDim2.new(0, 26, 0, 26)
	glyph.Parent = header
	drawSword(glyph, INK.gold, Color3.fromRGB(120, 92, 40), Color3.fromRGB(52, 55, 64))

	local title = label("Title", header)
	title.AnchorPoint = Vector2.new(0, 0.5)
	title.Position = UDim2.new(0, 34, 0.5, 0)
	title.Size = UDim2.new(1, -74, 0.8, 0)
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.Text = "SWORDS"
	title.TextColor3 = INK.text

	local close = Instance.new("TextButton")
	close.Name = "Close"
	close.AnchorPoint = Vector2.new(1, 0.5)
	close.Position = UDim2.fromScale(1, 0.5)
	close.Size = UDim2.new(0, 26, 0, 26)
	close.BackgroundColor3 = INK.row
	close.BorderSizePixel = 0
	close.Font = Enum.Font.GothamBold
	close.TextColor3 = INK.dim
	close.TextSize = 16
	close.Text = "X"
	close.Parent = header
	corner(close, 6)

	close.Activated:Connect(function()
		HudController.setShopOpen(false)
	end)

	local rule = block("Rule", holder, INK.panelEdge)
	rule.LayoutOrder = 1
	rule.Size = UDim2.new(1, 0, 0, 1)
	rule.BackgroundTransparency = 0.5

	local list = Instance.new("ScrollingFrame")
	list.Name = "List"
	list.LayoutOrder = 2
	list.Size = UDim2.new(1, 0, 1, -52)
	list.BackgroundTransparency = 1
	list.BorderSizePixel = 0
	list.ScrollBarThickness = 4
	list.ScrollBarImageColor3 = INK.panelEdge
	list.CanvasSize = UDim2.new()
	list.AutomaticCanvasSize = Enum.AutomaticSize.Y
	list.Parent = holder

	local listLayout = Instance.new("UIListLayout")
	listLayout.FillDirection = Enum.FillDirection.Vertical
	listLayout.SortOrder = Enum.SortOrder.LayoutOrder
	listLayout.Padding = UDim.new(0, 8)
	listLayout.Parent = list

	for index, stats in Config.SWORDS do
		local button = Instance.new("TextButton")
		button.Name = stats.id
		button.LayoutOrder = index
		button.Size = UDim2.new(1, -8, 0, 78)
		button.BackgroundColor3 = INK.row
		button.BorderSizePixel = 0
		button.AutoButtonColor = true
		button.Text = ""
		-- The owner's sword is listed for the owner only.
		button.Visible = not stats.ownerOnly
		button.Parent = list
		corner(button, 8)

		local icon = swordIcon(button, stats.id)
		icon.AnchorPoint = Vector2.new(0, 0.5)
		icon.Position = UDim2.new(0, 6, 0.5, 0)
		icon.Size = UDim2.new(0, 66, 0, 66)

		local name = label("Name", button)
		name.AnchorPoint = Vector2.new(0, 0)
		name.Position = UDim2.new(0, 80, 0, 7)
		name.Size = UDim2.new(1, -88, 0, 22)
		name.TextXAlignment = Enum.TextXAlignment.Left
		name.Text = stats.displayName

		local tagline = label("Tagline", button)
		tagline.Position = UDim2.new(0, 80, 0, 31)
		tagline.Size = UDim2.new(1, -88, 0, 16)
		tagline.TextXAlignment = Enum.TextXAlignment.Left
		tagline.Font = Enum.Font.Gotham
		tagline.TextColor3 = INK.dim
		tagline.Text = stats.tagline

		local status = label("Status", button)
		status.AnchorPoint = Vector2.new(0, 1)
		status.Position = UDim2.new(0, 80, 1, -7)
		status.Size = UDim2.new(1, -88, 0, 18)
		status.TextXAlignment = Enum.TextXAlignment.Left
		status.TextColor3 = INK.gold
		status.Text = if stats.cost > 0 then `{formatTime(stats.cost)} time` else "Owned"

		-- The click only asks. The server decides whether it is a purchase,
		-- an equip, or a refusal, and answers on PlayerState.
		button.Activated:Connect(function()
			requestSword:FireServer(stats.id)
		end)

		rows[stats.id] = { button = button, status = status, stats = stats }
	end

	-- The owner's row appears once the server says this player is the owner.
	local function showOwnerRows()
		local owner = player:GetAttribute("IsOwner") == true
		for _, row in rows do
			if row.stats.ownerOnly then
				row.button.Visible = owner
			end
		end
	end
	showOwnerRows()
	player:GetAttributeChangedSignal("IsOwner"):Connect(showOwnerRows)
end

-- Where each tab sits on the right edge, top to bottom. Bigger tabs on a
-- touch screen need more space between them; all stay above the jump button.
HudController.TAB_Y = if HudController.TOUCH
	then table.freeze({
		Owner = 0.25,
		Bank = 0.36,
		Swords = 0.47,
		Settings = 0.58,
	})
	else table.freeze({
		Owner = 0.32,
		Bank = 0.41,
		Swords = 0.5,
		Settings = 0.59,
	})

-- Every tab on the right edge, and which panels are open. While any panel is
-- open, every tab hides, so the tabs never sit on top of a panel; they come
-- back when the last panel closes. `shown` is an extra condition, such as
-- "this player is the owner".
type TabEntry = { button: GuiObject, shown: (() -> boolean)? }
local tabs: { TabEntry } = {}
local openPanels: { [string]: boolean } = {}

function HudController.refreshTabs()
	local anyOpen = next(openPanels) ~= nil
	for _, entry in tabs do
		local shown = entry.shown
		entry.button.Visible = not anyOpen and (shown == nil or shown())
	end
end

function HudController.registerTab(button: GuiObject, shown: (() -> boolean)?)
	table.insert(tabs, { button = button, shown = shown })
	HudController.refreshTabs()
end

-- Each panel calls this as it opens and closes.
function HudController.notePanel(name: string, open: boolean)
	if open then
		openPanels[name] = true
	else
		openPanels[name] = nil
	end
	HudController.refreshTabs()
end

function HudController.anyPanelOpen(): boolean
	return next(openPanels) ~= nil
end

-- A tab on the right edge, styled like the others: an icon and a word.
function HudController.makeTab(
	parent: Instance,
	name: string,
	icon: string,
	caption: string,
	y: number,
	accent: Color3
): TextButton
	local button = Instance.new("TextButton")
	button.Name = name
	button.AnchorPoint = Vector2.new(1, 0.5)
	button.Position = UDim2.fromScale(0.99, y)
	button.Size = HudController.TAB_SIZE
	button.BackgroundColor3 = INK.panel
	button.BackgroundTransparency = 0.1
	button.BorderSizePixel = 0
	button.AutoButtonColor = true
	button.Text = ""
	button.Parent = parent
	corner(button, 10)

	local edge = Instance.new("UIStroke")
	edge.Color = accent
	edge.Thickness = 1.5
	edge.Transparency = 0.3
	edge.Parent = button

	local glyph = label("Icon", button)
	glyph.AnchorPoint = Vector2.new(0, 0.5)
	glyph.Position = UDim2.fromScale(0.06, 0.5)
	glyph.Size = UDim2.fromScale(0.3, 0.7)
	glyph.TextXAlignment = Enum.TextXAlignment.Center
	glyph.Text = icon

	local text = label("Text", button)
	text.AnchorPoint = Vector2.new(0, 0.5)
	text.Position = UDim2.fromScale(0.4, 0.5)
	text.Size = UDim2.fromScale(0.56, 0.48)
	text.TextXAlignment = Enum.TextXAlignment.Left
	text.Text = caption
	HudController.registerTab(button)
	return button
end

-- Panels that open from the tabs. Opening one closes the rest, so they never
-- pile up on screen.
local panels: { [string]: (boolean) -> () } = {}

function HudController.registerPanel(name: string, setOpen: (boolean) -> ())
	panels[name] = setOpen
end

function HudController.closeOtherPanels(name: string)
	for other, setOpen in panels do
		if other ~= name then
			setOpen(false)
		end
	end
end

-- The SWORDS tab. The shop is hidden until it is clicked, so the screen is
-- clear while fighting.
local function buildShopToggle(gui: ScreenGui)
	local button = Instance.new("TextButton")
	button.Name = "SwordsTab"
	button.AnchorPoint = Vector2.new(1, 0.5)
	button.Position = UDim2.fromScale(0.99, HudController.TAB_Y.Swords)
	button.Size = HudController.TAB_SIZE
	button.BackgroundColor3 = INK.panel
	button.BackgroundTransparency = 0.1
	button.BorderSizePixel = 0
	button.AutoButtonColor = true
	button.Text = ""
	button.Parent = gui
	corner(button, 10)

	local edge = Instance.new("UIStroke")
	edge.Color = INK.panelEdge
	edge.Thickness = 1.5
	edge.Transparency = 0.35
	edge.Parent = button

	local glyph = Instance.new("Frame")
	glyph.Name = "Glyph"
	glyph.BackgroundTransparency = 1
	glyph.AnchorPoint = Vector2.new(0, 0.5)
	glyph.Position = UDim2.fromScale(0.08, 0.5)
	glyph.Size = UDim2.new(0.3, 0, 0.78, 0)
	glyph.Parent = button
	drawSword(glyph, INK.gold, Color3.fromRGB(120, 92, 40), Color3.fromRGB(52, 55, 64))

	local text = label("Text", button)
	text.AnchorPoint = Vector2.new(0, 0.5)
	text.Position = UDim2.fromScale(0.42, 0.5)
	text.Size = UDim2.fromScale(0.52, 0.5)
	text.TextXAlignment = Enum.TextXAlignment.Left
	text.Text = "SWORDS"

	button.Activated:Connect(function()
		HudController.setShopOpen(not shopOpen)
	end)

	HudController.registerTab(button)
end

-- Settings can hide the kill feed.
function HudController.setKillFeedShown(shown: boolean)
	if feedFrame then
		feedFrame.Visible = shown
	end
end

function HudController.setShopOpen(open: boolean)
	if not open and not shopOpen then
		return
	end
	shopOpen = open
	HudController.notePanel("Shop", open)

	if open then
		HudController.closeOtherPanels("Shop")
		shopPanel.Visible = true
		shopPanel.Position = SHOP_SHUT_POSITION
		TweenService:Create(
			shopPanel,
			TweenInfo.new(0.22, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ Position = SHOP_OPEN_POSITION }
		):Play()
		return
	end

	local slide = TweenService:Create(
		shopPanel,
		TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
		{ Position = SHOP_SHUT_POSITION }
	)
	slide.Completed:Once(function()
		if not shopOpen then
			shopPanel.Visible = false
		end
	end)
	slide:Play()
end

local function refreshShop(snapshot: Types.PlayerSnapshot)
	local ownedSet: { [string]: boolean } = {}
	for _, id in snapshot.owned do
		ownedSet[id] = true
	end

	for id, row in rows do
		local isOwned = ownedSet[id]
		local isEquipped = snapshot.equipped == id
		local affordable = snapshot.time >= row.stats.cost

		if isEquipped then
			row.button.BackgroundColor3 = INK.rowEquipped
			row.status.Text = "EQUIPPED"
			row.status.TextColor3 = INK.good
		elseif row.stats.ownerOnly then
			row.button.BackgroundColor3 = INK.row
			row.status.Text = "Owner only · tap to equip"
			row.status.TextColor3 = INK.gold
		elseif isOwned then
			row.button.BackgroundColor3 = INK.row
			row.status.Text = "Tap to equip"
			row.status.TextColor3 = INK.dim
		else
			row.button.BackgroundColor3 = INK.rowLocked
			row.status.Text = `{formatTime(row.stats.cost)} time`
			row.status.TextColor3 = if affordable then INK.gold else INK.bad
		end
	end
end

--------------------------------------------------------------------------------
-- Top readout
--------------------------------------------------------------------------------

local timeScale: UIScale
local shownTime = -1

local function withCommas(value: number): string
	local formatted = tostring(math.floor(value))
	while true do
		local next, count = string.gsub(formatted, "^(-?%d+)(%d%d%d)", "%1,%2")
		formatted = next
		if count == 0 then
			break
		end
	end
	return formatted
end

local function outline(label: TextLabel, color: Color3, thickness: number)
	local stroke = Instance.new("UIStroke")
	stroke.Color = color
	stroke.Thickness = thickness
	stroke.Parent = label
end

local function buildTop(gui: ScreenGui)
	-- The balance, as a pill: a gold hourglass badge on the left, the number in
	-- big gold figures on the right. Time is what you spend on swords, so it is
	-- the one number that needs to be big.
	local holder = block("TimePanel", gui, Color3.fromRGB(18, 22, 36))
	holder.AnchorPoint = Vector2.new(0.5, 0)
	holder.Position = UDim2.fromScale(0.5, 0.022)
	holder.Size = UDim2.fromScale(0.21, 0.082)
	holder.BackgroundTransparency = 0.08
	corner(holder, 40)

	local ring = Instance.new("UIStroke")
	ring.Color = INK.gold
	ring.Thickness = 2
	ring.Transparency = 0.15
	ring.Parent = holder

	timeScale = Instance.new("UIScale")
	timeScale.Parent = holder

	local badge = block("Badge", holder, INK.gold)
	badge.AnchorPoint = Vector2.new(0, 0.5)
	badge.Position = UDim2.new(0, 6, 0.5, 0)
	badge.Size = UDim2.new(0.8, 0, 0.8, 0)
	badge.SizeConstraint = Enum.SizeConstraint.RelativeYY
	corner(badge, 100)

	local badgeGradient = Instance.new("UIGradient")
	badgeGradient.Color =
		ColorSequence.new(Color3.fromRGB(255, 226, 120), Color3.fromRGB(240, 150, 30))
	badgeGradient.Rotation = 90
	badgeGradient.Parent = badge

	local hourglass = label("Hourglass", badge)
	hourglass.AnchorPoint = Vector2.new(0.5, 0.5)
	hourglass.Position = UDim2.fromScale(0.5, 0.5)
	hourglass.Size = UDim2.fromScale(0.7, 0.7)
	hourglass.Text = "⏳"

	local caption = label("Caption", holder)
	caption.AnchorPoint = Vector2.new(0, 0)
	caption.Position = UDim2.fromScale(0.3, 0.1)
	caption.Size = UDim2.fromScale(0.4, 0.28)
	caption.TextXAlignment = Enum.TextXAlignment.Left
	caption.Font = Enum.Font.GothamBold
	caption.TextColor3 = INK.dim
	caption.Text = "TIME"

	timeLabel = label("Time", holder)
	timeLabel.Position = UDim2.fromScale(0.3, 0.34)
	timeLabel.Size = UDim2.fromScale(0.52, 0.58)
	timeLabel.TextXAlignment = Enum.TextXAlignment.Left
	timeLabel.Font = Enum.Font.FredokaOne
	timeLabel.TextColor3 = Color3.new(1, 1, 1)
	timeLabel.Text = "0"
	outline(timeLabel, Color3.fromRGB(40, 24, 10), 2)

	local numberGradient = Instance.new("UIGradient")
	numberGradient.Color =
		ColorSequence.new(Color3.fromRGB(255, 236, 150), Color3.fromRGB(255, 170, 40))
	numberGradient.Rotation = 90
	numberGradient.Parent = timeLabel

	-- 2X / 3X, lit while you stand in a zone.
	multiplierLabel = label("Multiplier", holder)
	multiplierLabel.AnchorPoint = Vector2.new(1, 0.5)
	multiplierLabel.Position = UDim2.new(1, -10, 0.5, 0)
	multiplierLabel.Size = UDim2.fromScale(0.16, 0.5)
	multiplierLabel.Font = Enum.Font.FredokaOne
	multiplierLabel.Visible = false
	outline(multiplierLabel, Color3.fromRGB(40, 24, 10), 1.5)

	zoneLabel = label("Zone", gui)
	zoneLabel.AnchorPoint = Vector2.new(0.5, 0)
	zoneLabel.Position = UDim2.fromScale(0.5, 0.112)
	zoneLabel.Size = UDim2.fromScale(0.16, 0.034)
	zoneLabel.Font = Enum.Font.FredokaOne
	zoneLabel.TextXAlignment = Enum.TextXAlignment.Center
	zoneLabel.Text = "SAFE ZONE"
	outline(zoneLabel, Color3.fromRGB(10, 20, 14), 1.5)

	noticeLabel = label("Notice", gui)
	noticeLabel.AnchorPoint = Vector2.new(0.5, 0)
	noticeLabel.Position = UDim2.fromScale(0.5, 0.155)
	noticeLabel.Size = UDim2.fromScale(0.42, 0.036)
	noticeLabel.TextColor3 = INK.gold
	noticeLabel.Visible = false
	outline(noticeLabel, Color3.fromRGB(30, 20, 10), 1.5)
end

--------------------------------------------------------------------------------
-- Build
--------------------------------------------------------------------------------

local function build()
	local gui = Instance.new("ScreenGui")
	gui.Name = "SwordArenaHud"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

	buildTop(gui)
	buildShop(gui)
	buildShopToggle(gui)

	feedFrame = Instance.new("Frame")
	feedFrame.Name = "KillFeed"
	-- Bottom-left on a computer. On a phone that is where the thumbstick is,
	-- so the feed moves up under the top bar.
	feedFrame.AnchorPoint = if HudController.TOUCH then Vector2.new(0, 0) else Vector2.new(0, 1)
	feedFrame.Position = if HudController.TOUCH
		then UDim2.fromScale(0.015, 0.1)
		else UDim2.fromScale(0.015, 0.96)
	feedFrame.Size = if HudController.TOUCH
		then UDim2.fromScale(0.3, 0.12)
		else UDim2.fromScale(0.28, 0.18)
	feedFrame.BackgroundTransparency = 1
	feedFrame.Parent = gui

	local feedLayout = Instance.new("UIListLayout")
	feedLayout.FillDirection = Enum.FillDirection.Vertical
	feedLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
	feedLayout.VerticalAlignment = if HudController.TOUCH
		then Enum.VerticalAlignment.Top
		else Enum.VerticalAlignment.Bottom
	feedLayout.Padding = UDim.new(0, 4)
	feedLayout.SortOrder = Enum.SortOrder.LayoutOrder
	feedLayout.Parent = feedFrame

	-- In Studio only: if any server system failed to start, say so in red at
	-- the top of the screen. A failure used to be a quiet line in Output, and
	-- the game simply looked half-built with no clue why.
	if RunService:IsStudio() then
		local banner = label("StartupErrors", gui)
		banner.AnchorPoint = Vector2.new(0, 0)
		banner.Position = UDim2.fromScale(0.01, 0.01)
		banner.Size = UDim2.fromScale(0.3, 0.12)
		banner.TextScaled = false
		banner.TextSize = 14
		banner.TextWrapped = true
		banner.TextXAlignment = Enum.TextXAlignment.Left
		banner.TextYAlignment = Enum.TextYAlignment.Top
		banner.TextColor3 = INK.bad
		banner.TextStrokeTransparency = 0.3
		banner.Visible = false

		local function show()
			local lines = {}
			local serverErrors = ReplicatedStorage:GetAttribute("StartupErrors")
			if typeof(serverErrors) == "string" and serverErrors ~= "" then
				table.insert(lines, `SERVER: {serverErrors}`)
			end
			local clientErrors = player:GetAttribute("ClientStartupErrors")
			if typeof(clientErrors) == "string" and clientErrors ~= "" then
				table.insert(lines, `CLIENT: {clientErrors}`)
			end
			if #lines > 0 then
				banner.Text = `STARTUP ERRORS (Studio only)\n{table.concat(lines, "\n")}`
				banner.Visible = true
			end
		end

		show()
		ReplicatedStorage:GetAttributeChangedSignal("StartupErrors"):Connect(show)
		player:GetAttributeChangedSignal("ClientStartupErrors"):Connect(show)

		-- If Studio cannot reach DataStores, the game runs with saving off.
		-- Say so, and say how to turn it on.
		local saveNote = label("StudioSaveNote", gui)
		saveNote.AnchorPoint = Vector2.new(0, 0)
		saveNote.Position = UDim2.fromScale(0.01, 0.135)
		saveNote.Size = UDim2.fromScale(0.3, 0.06)
		saveNote.TextScaled = false
		saveNote.TextSize = 14
		saveNote.TextWrapped = true
		saveNote.TextXAlignment = Enum.TextXAlignment.Left
		saveNote.TextYAlignment = Enum.TextYAlignment.Top
		saveNote.TextColor3 = INK.gold
		saveNote.TextStrokeTransparency = 0.3
		saveNote.Text = "SAVING IS OFF in this Studio test (Studio only).\n"
			.. "To test saving: Game Settings > Security > Enable Studio Access to API Services."
		saveNote.Visible = false

		local function showSaveNote()
			saveNote.Visible = player:GetAttribute("DataStatus") == "Off"
		end
		showSaveNote()
		player:GetAttributeChangedSignal("DataStatus"):Connect(showSaveNote)
	end

	gui.Parent = player:WaitForChild("PlayerGui")
end

--------------------------------------------------------------------------------
-- Updates
--------------------------------------------------------------------------------

local function onPlayerState(snapshot: Types.PlayerSnapshot)
	timeLabel.Text = withCommas(snapshot.time)

	-- A small pulse each time the balance goes up.
	if shownTime >= 0 and snapshot.time > shownTime then
		timeScale.Scale = 1.07
		TweenService:Create(
			timeScale,
			TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
			{ Scale = 1 }
		):Play()
	end
	shownTime = snapshot.time

	if snapshot.multiplier > 1 and snapshot.alive and not snapshot.safe then
		multiplierLabel.Text = `{snapshot.multiplier}X`
		multiplierLabel.TextColor3 = if snapshot.multiplier >= 3
			then Color3.fromRGB(255, 90, 100)
			else INK.gold
		multiplierLabel.Visible = true
	else
		multiplierLabel.Visible = false
	end

	refreshShop(snapshot)
end

local noticeToken = 0

local function onNotice(message: string)
	noticeToken += 1
	local token = noticeToken

	noticeLabel.Text = message
	noticeLabel.TextTransparency = 0
	noticeLabel.Visible = true

	task.delay(2.5, function()
		if token ~= noticeToken then
			return
		end
		local fade = TweenService:Create(noticeLabel, TweenInfo.new(0.4), { TextTransparency = 1 })
		fade.Completed:Once(function()
			if token == noticeToken then
				noticeLabel.Visible = false
			end
		end)
		fade:Play()
	end)
end

local feedOrder = 0

local function onKillFeed(entry: Types.KillFeedEntry)
	feedOrder += 1

	local verb = if entry.kind == "Lunge" then "smashed" else "slashed"
	local line = label(`Entry{feedOrder}`, feedFrame)
	line.Size = UDim2.fromScale(1, 0.18)
	line.LayoutOrder = feedOrder
	line.TextXAlignment = Enum.TextXAlignment.Left
	line.TextStrokeTransparency = 0.5
	local stolen = entry.stolen
	local loot = if stolen and stolen > 0 then `  +{withCommas(stolen)} time` else ""
	line.Text = `{entry.killer} {verb} {entry.victim}{loot}`

	if entry.killer == player.DisplayName then
		line.TextColor3 = INK.good
	elseif entry.victim == player.DisplayName then
		line.TextColor3 = INK.bad
	end

	local existing = {}
	for _, child in feedFrame:GetChildren() do
		if child:IsA("TextLabel") then
			table.insert(existing, child)
		end
	end
	table.sort(existing, function(a, b)
		return a.LayoutOrder < b.LayoutOrder
	end)
	for index = 1, #existing - FEED_LIMIT do
		existing[index]:Destroy()
	end

	task.delay(FEED_LIFETIME, function()
		if not line.Parent then
			return
		end
		local fade = TweenService:Create(
			line,
			TweenInfo.new(0.5),
			{ TextTransparency = 1, TextStrokeTransparency = 1 }
		)
		fade.Completed:Once(function()
			line:Destroy()
		end)
		fade:Play()
	end)
end

--------------------------------------------------------------------------------
-- Lifecycle
--------------------------------------------------------------------------------

function HudController.init()
	killFeed = Remotes.get("KillFeed")
	playerState = Remotes.get("PlayerState")
	notice = Remotes.get("Notice")
	requestSword = Remotes.get("RequestSword")
	build()
	HudController.registerPanel("Shop", HudController.setShopOpen)
end

-- SAFE ZONE or PVP ON, worked out on this screen from where the character is
-- right now -- the moment you cross the plaza's edge. It used to wait for the
-- server's once-a-second update, which felt like a delay. The server still
-- decides who can actually be hit, with the same test.
local zoneState: string? = nil

function HudController.updateZoneLabel()
	local character = player.Character
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
	local state = "hidden"
	if root and root:IsA("BasePart") and humanoid and humanoid.Health > 0 then
		state = if Area.isSafe(root.Position) then "safe" else "pvp"
	end
	if state == zoneState then
		return
	end
	zoneState = state
	zoneLabel.Visible = state ~= "hidden"
	if state == "safe" then
		zoneLabel.Text = "SAFE ZONE"
		zoneLabel.TextColor3 = INK.good
	elseif state == "pvp" then
		zoneLabel.Text = "PVP ON"
		zoneLabel.TextColor3 = INK.bad
	end
end

function HudController.start()
	playerState.OnClientEvent:Connect(onPlayerState)
	RunService.Heartbeat:Connect(HudController.updateZoneLabel)
	notice.OnClientEvent:Connect(onNotice)
	killFeed.OnClientEvent:Connect(onKillFeed)
end

return HudController
