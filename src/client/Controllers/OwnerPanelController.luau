--!strict
-- The owner's control panel: an OWNER tab above the SWORDS tab that opens a
-- list of everyone in the server, with buttons to give or set time, kick,
-- time out and ban, plus give-everyone and unban.
--
-- Only shown to the owner, and only as a convenience: every button sends an
-- AdminAction to the server, which checks the sender is the owner and
-- validates every argument before doing anything. A client that showed itself
-- this panel would get nowhere.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))

local HudController = require(script.Parent:WaitForChild("HudController"))

local player = Players.LocalPlayer

local INK = {
	panel = Color3.fromRGB(16, 18, 26),
	edge = Color3.fromRGB(74, 84, 110),
	row = Color3.fromRGB(30, 34, 46),
	field = Color3.fromRGB(40, 44, 58),
	text = Color3.fromRGB(240, 244, 252),
	dim = Color3.fromRGB(150, 160, 182),
	gold = Color3.fromRGB(255, 206, 92),
	owner = Color3.fromRGB(255, 84, 84),
	give = Color3.fromRGB(56, 150, 84),
	set = Color3.fromRGB(64, 110, 190),
	warn = Color3.fromRGB(214, 128, 40),
	ban = Color3.fromRGB(190, 44, 52),
}

local OPEN = UDim2.fromScale(0.985, 0.5)
local SHUT = UDim2.fromScale(1.4, 0.5)

local OwnerPanelController = {}

local adminAction: RemoteEvent

local gui: ScreenGui
local tab: TextButton
local panel: Frame
local list: ScrollingFrame
local amountBox: TextBox
local lengthBox: TextBox
local reasonBox: TextBox
local unbanBox: TextBox

local isOpen = false
local rows: { [Player]: { frame: Frame, time: TextLabel } } = {}

--------------------------------------------------------------------------------
-- Building blocks
--------------------------------------------------------------------------------

local function corner(parent: Instance, radius: number)
	local item = Instance.new("UICorner")
	item.CornerRadius = UDim.new(0, radius)
	item.Parent = parent
end

local function text(name: string, parent: Instance, color: Color3, font: Enum.Font): TextLabel
	local label = Instance.new("TextLabel")
	label.Name = name
	label.BackgroundTransparency = 1
	label.Font = font
	label.TextScaled = true
	label.TextColor3 = color
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.Text = ""
	label.Parent = parent
	return label
end

local function button(name: string, caption: string, color: Color3, parent: Instance): TextButton
	local b = Instance.new("TextButton")
	b.Name = name
	b.BackgroundColor3 = color
	b.BorderSizePixel = 0
	b.AutoButtonColor = true
	b.Font = Enum.Font.GothamBold
	b.TextScaled = true
	b.TextColor3 = INK.text
	b.Text = caption
	b.Parent = parent
	corner(b, 6)

	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0, 4)
	padding.PaddingBottom = UDim.new(0, 4)
	padding.PaddingLeft = UDim.new(0, 4)
	padding.PaddingRight = UDim.new(0, 4)
	padding.Parent = b
	return b
end

local function field(name: string, placeholder: string, default: string, parent: Instance): TextBox
	local box = Instance.new("TextBox")
	box.Name = name
	box.BackgroundColor3 = INK.field
	box.BorderSizePixel = 0
	box.ClearTextOnFocus = false
	box.Font = Enum.Font.GothamBold
	box.TextScaled = true
	box.TextColor3 = INK.text
	box.PlaceholderColor3 = INK.dim
	box.PlaceholderText = placeholder
	box.Text = default
	box.Parent = parent
	corner(box, 6)

	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0, 6)
	padding.PaddingRight = UDim.new(0, 6)
	padding.PaddingTop = UDim.new(0, 4)
	padding.PaddingBottom = UDim.new(0, 4)
	padding.Parent = box
	return box
end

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

local function timeOf(target: Player): number
	local stats = target:FindFirstChild("leaderstats")
	local value = if stats then stats:FindFirstChild("Time") else nil
	return if value and value:IsA("IntValue") then value.Value else 0
end

--------------------------------------------------------------------------------
-- Sending actions
--------------------------------------------------------------------------------

local function send(action: string, target: string, value: string, reason: string)
	adminAction:FireServer(action, target, value, reason)
end

-- A destructive button asks once before it acts: the first press changes it
-- to SURE?, a second within three seconds goes through.
local function guarded(b: TextButton, caption: string, act: () -> ())
	local armedUntil = 0
	b.Activated:Connect(function()
		if os.clock() < armedUntil then
			armedUntil = 0
			b.Text = caption
			act()
			return
		end
		armedUntil = os.clock() + 3
		b.Text = "SURE?"
		task.delay(3, function()
			if os.clock() >= armedUntil then
				b.Text = caption
			end
		end)
	end)
end

--------------------------------------------------------------------------------
-- The player list
--------------------------------------------------------------------------------

local function buildRow(target: Player)
	local frame = Instance.new("Frame")
	frame.Name = `Row_{target.Name}`
	frame.BackgroundColor3 = INK.row
	frame.BorderSizePixel = 0
	frame.Size = UDim2.new(1, -8, 0, 58)
	frame.Parent = list
	corner(frame, 8)

	local name = text("DisplayName", frame, INK.text, Enum.Font.GothamBold)
	name.Position = UDim2.new(0, 10, 0, 6)
	name.Size = UDim2.new(0.36, -10, 0, 22)
	name.Text = target.DisplayName

	local detail = text("Detail", frame, INK.dim, Enum.Font.Gotham)
	detail.Position = UDim2.new(0, 10, 0, 30)
	detail.Size = UDim2.new(0.36, -10, 0, 18)

	local actions = Instance.new("Frame")
	actions.Name = "Actions"
	actions.BackgroundTransparency = 1
	actions.AnchorPoint = Vector2.new(1, 0.5)
	actions.Position = UDim2.new(1, -8, 0.5, 0)
	actions.Size = UDim2.new(0.64, -8, 0, 34)
	actions.Parent = frame

	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Right
	layout.VerticalAlignment = Enum.VerticalAlignment.Center
	layout.Padding = UDim.new(0, 4)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = actions

	local function add(
		buttonName: string,
		caption: string,
		color: Color3,
		order: number
	): TextButton
		local b = button(buttonName, caption, color, actions)
		b.LayoutOrder = order
		b.Size = UDim2.new(0.19, 0, 1, 0)
		return b
	end

	add("GiveButton", "+TIME", INK.give, 1).Activated:Connect(function()
		send("give", target.Name, amountBox.Text, "")
	end)
	add("SetButton", "SET", INK.set, 2).Activated:Connect(function()
		send("set", target.Name, amountBox.Text, "")
	end)

	-- Nobody can kick, time out or ban an owner, so those buttons are left off
	-- owners' rows rather than offered and refused.
	if not target:GetAttribute("IsOwner") then
		add("KickButton", "KICK", INK.warn, 3).Activated:Connect(function()
			send("kick", target.Name, "", reasonBox.Text)
		end)
		add("TimeoutButton", "TIMEOUT", INK.warn, 4).Activated:Connect(function()
			send("timeout", target.Name, lengthBox.Text, reasonBox.Text)
		end)
		local ban = add("BanButton", "BAN", INK.ban, 5)
		guarded(ban, "BAN", function()
			send("ban", target.Name, "", reasonBox.Text)
		end)
	end

	rows[target] = { frame = frame, time = detail }
end

local function refresh()
	if not isOpen then
		return
	end

	-- Drop rows for players who have left, add rows for new ones.
	for target, row in rows do
		if target.Parent == nil then
			row.frame:Destroy()
			rows[target] = nil
		end
	end
	for _, target in Players:GetPlayers() do
		if not rows[target] then
			buildRow(target)
		end
	end

	for target, row in rows do
		row.time.Text = `@{target.Name}  ·  {withCommas(timeOf(target))} time`
	end
end

--------------------------------------------------------------------------------
-- The panel
--------------------------------------------------------------------------------

local function build()
	gui = Instance.new("ScreenGui")
	gui.Name = "OwnerPanel"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 2

	-- The tab, above the SWORDS tab.
	tab = Instance.new("TextButton")
	tab.Name = "OwnerTab"
	tab.AnchorPoint = Vector2.new(1, 0.5)
	tab.Position = UDim2.fromScale(0.99, 0.41)
	tab.Size = UDim2.fromScale(0.095, 0.075)
	tab.BackgroundColor3 = INK.panel
	tab.BackgroundTransparency = 0.1
	tab.BorderSizePixel = 0
	tab.Text = ""
	tab.Visible = false
	tab.Parent = gui
	corner(tab, 10)

	local tabEdge = Instance.new("UIStroke")
	tabEdge.Color = INK.owner
	tabEdge.Thickness = 1.5
	tabEdge.Transparency = 0.25
	tabEdge.Parent = tab

	local crown = text("Crown", tab, INK.gold, Enum.Font.GothamBold)
	crown.TextXAlignment = Enum.TextXAlignment.Center
	crown.Position = UDim2.fromScale(0.06, 0.15)
	crown.Size = UDim2.fromScale(0.3, 0.7)
	crown.Text = "👑"

	local tabText = text("Text", tab, INK.text, Enum.Font.GothamBold)
	tabText.Position = UDim2.fromScale(0.42, 0.25)
	tabText.Size = UDim2.fromScale(0.52, 0.5)
	tabText.Text = "OWNER"

	-- The panel.
	panel = Instance.new("Frame")
	panel.Name = "Panel"
	panel.AnchorPoint = Vector2.new(1, 0.5)
	panel.Position = SHUT
	panel.Size = UDim2.fromScale(0.34, 0.66)
	panel.BackgroundColor3 = INK.panel
	panel.BackgroundTransparency = 0.06
	panel.BorderSizePixel = 0
	panel.Visible = false
	panel.Parent = gui
	corner(panel, 12)

	local edge = Instance.new("UIStroke")
	edge.Color = INK.owner
	edge.Thickness = 1.5
	edge.Transparency = 0.35
	edge.Parent = panel

	local header = text("Title", panel, INK.text, Enum.Font.FredokaOne)
	header.Position = UDim2.new(0, 14, 0, 10)
	header.Size = UDim2.new(1, -60, 0, 30)
	header.Text = "👑 OWNER"

	local close = button("Close", "X", INK.row, panel)
	close.AnchorPoint = Vector2.new(1, 0)
	close.Position = UDim2.new(1, -10, 0, 10)
	close.Size = UDim2.new(0, 30, 0, 30)
	close.TextColor3 = INK.dim
	close.Activated:Connect(function()
		OwnerPanelController.setOpen(false)
	end)

	-- Settings used by the row buttons.
	local controls = Instance.new("Frame")
	controls.Name = "Controls"
	controls.BackgroundTransparency = 1
	controls.Position = UDim2.new(0, 12, 0, 48)
	controls.Size = UDim2.new(1, -24, 0, 32)
	controls.Parent = panel

	local controlLayout = Instance.new("UIListLayout")
	controlLayout.FillDirection = Enum.FillDirection.Horizontal
	controlLayout.Padding = UDim.new(0, 6)
	controlLayout.SortOrder = Enum.SortOrder.LayoutOrder
	controlLayout.Parent = controls

	amountBox = field("Amount", "amount", "1000", controls)
	amountBox.LayoutOrder = 1
	amountBox.Size = UDim2.new(0.22, 0, 1, 0)

	lengthBox = field("Length", "length", "10m", controls)
	lengthBox.LayoutOrder = 2
	lengthBox.Size = UDim2.new(0.16, 0, 1, 0)

	reasonBox = field("Reason", "reason (optional)", "", controls)
	reasonBox.LayoutOrder = 3
	reasonBox.Size = UDim2.new(0.6, -12, 1, 0)

	-- Whole-server actions.
	local tools = Instance.new("Frame")
	tools.Name = "Tools"
	tools.BackgroundTransparency = 1
	tools.Position = UDim2.new(0, 12, 0, 88)
	tools.Size = UDim2.new(1, -24, 0, 32)
	tools.Parent = panel

	local toolLayout = Instance.new("UIListLayout")
	toolLayout.FillDirection = Enum.FillDirection.Horizontal
	toolLayout.Padding = UDim.new(0, 6)
	toolLayout.SortOrder = Enum.SortOrder.LayoutOrder
	toolLayout.Parent = tools

	local giveAll = button("GiveAllButton", "GIVE EVERYONE", INK.give, tools)
	giveAll.LayoutOrder = 1
	giveAll.Size = UDim2.new(0.34, 0, 1, 0)
	giveAll.Activated:Connect(function()
		send("giveall", "", amountBox.Text, "")
	end)

	unbanBox = field("UnbanName", "username to unban", "", tools)
	unbanBox.LayoutOrder = 2
	unbanBox.Size = UDim2.new(0.42, 0, 1, 0)

	local unban = button("UnbanButton", "UNBAN", INK.set, tools)
	unban.LayoutOrder = 3
	unban.Size = UDim2.new(0.24, -12, 1, 0)
	unban.Activated:Connect(function()
		if unbanBox.Text ~= "" then
			send("unban", "", unbanBox.Text, "")
		end
	end)

	local caption = text("PlayersCaption", panel, INK.dim, Enum.Font.GothamBold)
	caption.Position = UDim2.new(0, 14, 0, 128)
	caption.Size = UDim2.new(1, -28, 0, 16)
	caption.Text = "PLAYERS IN THIS SERVER"

	list = Instance.new("ScrollingFrame")
	list.Name = "Players"
	list.BackgroundTransparency = 1
	list.BorderSizePixel = 0
	list.Position = UDim2.new(0, 12, 0, 150)
	list.Size = UDim2.new(1, -16, 1, -162)
	list.CanvasSize = UDim2.new()
	list.AutomaticCanvasSize = Enum.AutomaticSize.Y
	list.ScrollBarThickness = 6
	list.ScrollBarImageColor3 = INK.edge
	list.Parent = panel

	local listLayout = Instance.new("UIListLayout")
	listLayout.Padding = UDim.new(0, 6)
	listLayout.SortOrder = Enum.SortOrder.Name
	listLayout.Parent = list

	tab.Activated:Connect(function()
		OwnerPanelController.setOpen(not isOpen)
	end)

	gui.Parent = player:WaitForChild("PlayerGui")
end

function OwnerPanelController.setOpen(open: boolean)
	isOpen = open
	if open then
		-- One panel at a time on the right edge.
		HudController.setShopOpen(false)
		panel.Visible = true
		panel.Position = SHUT
		refresh()
		TweenService:Create(
			panel,
			TweenInfo.new(0.22, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ Position = OPEN }
		):Play()
		return
	end

	local slide = TweenService:Create(
		panel,
		TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
		{ Position = SHUT }
	)
	slide.Completed:Once(function()
		if not isOpen then
			panel.Visible = false
		end
	end)
	slide:Play()
end

local function updateVisibility()
	local owner = player:GetAttribute("IsOwner") == true
	tab.Visible = owner
	if not owner and isOpen then
		OwnerPanelController.setOpen(false)
	end
end

--------------------------------------------------------------------------------
-- Lifecycle
--------------------------------------------------------------------------------

function OwnerPanelController.init()
	adminAction = Remotes.get("AdminAction")
	build()
end

function OwnerPanelController.start()
	updateVisibility()
	player:GetAttributeChangedSignal("IsOwner"):Connect(updateVisibility)

	-- Close this panel when the sword shop opens.
	HudController.onShopOpened(function()
		if isOpen then
			OwnerPanelController.setOpen(false)
		end
	end)

	task.spawn(function()
		while true do
			task.wait(1)
			refresh()
		end
	end)
end

return OwnerPanelController
