--!strict
-- The bank panel. Opens when you use the prompt at the bank counter on the
-- plaza: what you carry on one side, what is safe in the bank on the other,
-- an amount box, and buttons to deposit or withdraw.
--
-- The panel only asks. Every request goes to the server, which checks you
-- are standing at the bank and that the time is yours to move, and answers
-- with a message for the status line. Walking away closes the panel.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))
local Types = require(Shared:WaitForChild("Types"))
local Format = require(Shared:WaitForChild("Util"):WaitForChild("Format"))

local HudController = require(script.Parent:WaitForChild("HudController"))

local player = Players.LocalPlayer

local INK = {
	panel = Color3.fromRGB(18, 20, 30),
	card = Color3.fromRGB(28, 32, 44),
	field = Color3.fromRGB(40, 44, 60),
	text = Color3.fromRGB(240, 244, 252),
	dim = Color3.fromRGB(150, 160, 182),
	gold = Color3.fromRGB(255, 206, 92),
	green = Color3.fromRGB(150, 230, 175),
	deposit = Color3.fromRGB(52, 150, 88),
	withdraw = Color3.fromRGB(196, 120, 40),
	warn = Color3.fromRGB(255, 150, 110),
	ok = Color3.fromRGB(130, 230, 150),
	fail = Color3.fromRGB(255, 120, 120),
}

local WIDTH, HEIGHT = 560, 430
-- Further than this from the counter and the panel closes itself.
local CLOSE_DISTANCE = 22

local CHIPS = { "100", "1k", "10k", "100k" }
local SUFFIX: { [string]: number } = { k = 1e3, m = 1e6, b = 1e9, t = 1e12 }

local BankController = {}

local bankOpen: RemoteEvent
local requestBank: RemoteEvent
local bankReply: RemoteEvent
local playerState: RemoteEvent

local panel: Frame
local fit: UIScale
local carriedValue: TextLabel
local bankValue: TextLabel
local amountBox: TextBox
local depositButton: TextButton
local withdrawButton: TextButton
local status: TextLabel

local isOpen = false
local carried = 0
local banked = 0

--------------------------------------------------------------------------------
-- Small helpers
--------------------------------------------------------------------------------

local function corner(parent: Instance, radius: number)
	local item = Instance.new("UICorner")
	item.CornerRadius = UDim.new(0, radius)
	item.Parent = parent
end

local function ring(parent: Instance, color: Color3, thickness: number): UIStroke
	local stroke = Instance.new("UIStroke")
	stroke.Color = color
	stroke.Thickness = thickness
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = parent
	return stroke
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
	padding.PaddingTop = UDim.new(0, 7)
	padding.PaddingBottom = UDim.new(0, 7)
	padding.PaddingLeft = UDim.new(0, 8)
	padding.PaddingRight = UDim.new(0, 8)
	padding.Parent = b
	return b
end

-- "2,500", "2.5k", "1m" -> a whole number, or nil if it is not one.
function BankController.parseAmount(raw: string): number?
	local cleaned = string.lower((string.gsub(raw, "[,%s]", "")))
	local digits, suffix = string.match(cleaned, "^(%d*%.?%d+)([kmbt]?)$")
	if not digits then
		return nil
	end
	local value = tonumber(digits)
	if not value then
		return nil
	end
	if suffix and suffix ~= "" then
		value *= SUFFIX[suffix]
	end
	value = math.floor(value)
	if value < 1 then
		return nil
	end
	return value
end

local function counterPosition(): Vector3?
	local arena = workspace:FindFirstChild("Arena")
	local bank = arena and arena:FindFirstChild("Bank")
	local counter = bank and bank:FindFirstChild("BankCounter")
	if counter and counter:IsA("BasePart") then
		return counter.CFrame.Position
	end
	return nil
end

--------------------------------------------------------------------------------
-- State
--------------------------------------------------------------------------------

local function showStatus(message: string, ok: boolean)
	status.Text = (if ok then "✓  " else "✕  ") .. message
	status.TextColor3 = if ok then INK.ok else INK.fail
end

local function refresh()
	carriedValue.Text = Format.commas(carried)
	bankValue.Text = Format.commas(banked)

	local amount = BankController.parseAmount(amountBox.Text)
	if amount then
		depositButton.Text = `DEPOSIT {Format.commas(amount)}`
		withdrawButton.Text = `WITHDRAW {Format.commas(amount)}`
	else
		depositButton.Text = "DEPOSIT"
		withdrawButton.Text = "WITHDRAW"
	end
end

local function send(action: Types.BankAction, amount: number | string)
	requestBank:FireServer(action, amount)
end

local function sendTyped(action: Types.BankAction)
	local amount = BankController.parseAmount(amountBox.Text)
	if not amount then
		showStatus("Type an amount first, like 500 or 2k.", false)
		return
	end
	send(action, amount)
end

--------------------------------------------------------------------------------
-- Build
--------------------------------------------------------------------------------

local function balanceCard(
	name: string,
	parent: Instance,
	x: number,
	heading: string,
	valueColor: Color3,
	note: string,
	noteColor: Color3
): TextLabel
	local card = Instance.new("Frame")
	card.Name = name
	card.Position = UDim2.fromOffset(x, 80)
	card.Size = UDim2.fromOffset(250, 120)
	card.BackgroundColor3 = INK.card
	card.BorderSizePixel = 0
	card.Parent = parent
	corner(card, 10)
	ring(card, valueColor, 1.5).Transparency = 0.5

	text(
		"Heading",
		card,
		UDim2.fromOffset(16, 12),
		UDim2.fromOffset(220, 16),
		Enum.Font.GothamBold,
		INK.dim
	).Text =
		heading
	local value = text(
		"Value",
		card,
		UDim2.fromOffset(16, 34),
		UDim2.fromOffset(220, 46),
		Enum.Font.FredokaOne,
		valueColor
	)
	value.Text = "0"
	text(
		"Note",
		card,
		UDim2.fromOffset(16, 88),
		UDim2.fromOffset(220, 16),
		Enum.Font.GothamMedium,
		noteColor
	).Text =
		note
	return value
end

local function build()
	local gui = Instance.new("ScreenGui")
	gui.Name = "SwordArenaBank"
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
	ring(panel, INK.green, 1.5).Transparency = 0.4

	-- Shrinks the whole panel to fit small screens.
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
		"🏦  BANK"
	text(
		"Subtitle",
		panel,
		UDim2.fromOffset(20, 48),
		UDim2.fromOffset(470, 16),
		Enum.Font.Gotham,
		INK.dim
	).Text =
		"Whoever kills you takes the time on you. Time in the bank is safe."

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
		BankController.setOpen(false)
	end)

	carriedValue =
		balanceCard("OnYou", panel, 20, "ON YOU", INK.gold, "⚠ Taken if you die", INK.warn)
	bankValue =
		balanceCard("InBank", panel, 290, "IN THE BANK", INK.green, "✓ Safe, and saved", INK.ok)

	-- The amount, with quick picks.
	text(
		"AmountCaption",
		panel,
		UDim2.fromOffset(20, 214),
		UDim2.fromOffset(200, 14),
		Enum.Font.GothamBold,
		INK.dim
	).Text =
		"AMOUNT"
	amountBox = Instance.new("TextBox")
	amountBox.Name = "Amount"
	amountBox.Position = UDim2.fromOffset(20, 232)
	amountBox.Size = UDim2.fromOffset(190, 40)
	amountBox.BackgroundColor3 = INK.field
	amountBox.BorderSizePixel = 0
	amountBox.ClearTextOnFocus = false
	amountBox.Font = Enum.Font.GothamBold
	amountBox.TextScaled = true
	amountBox.TextColor3 = INK.text
	amountBox.PlaceholderColor3 = INK.dim
	amountBox.PlaceholderText = "e.g. 500 or 2k"
	amountBox.Text = ""
	amountBox.TextXAlignment = Enum.TextXAlignment.Left
	amountBox.Parent = panel
	corner(amountBox, 8)
	local boxPadding = Instance.new("UIPadding")
	boxPadding.PaddingLeft = UDim.new(0, 10)
	boxPadding.PaddingRight = UDim.new(0, 10)
	boxPadding.PaddingTop = UDim.new(0, 8)
	boxPadding.PaddingBottom = UDim.new(0, 8)
	boxPadding.Parent = amountBox
	amountBox:GetPropertyChangedSignal("Text"):Connect(refresh)

	for index, chip in CHIPS do
		local b = button(
			`Chip_{chip}`,
			panel,
			UDim2.fromOffset(222 + (index - 1) * 80, 232),
			UDim2.fromOffset(72, 40),
			INK.card,
			chip
		)
		b.Activated:Connect(function()
			amountBox.Text = chip
		end)
	end

	-- The two moves, for the typed amount and for everything.
	depositButton = button(
		"DepositButton",
		panel,
		UDim2.fromOffset(20, 288),
		UDim2.fromOffset(255, 48),
		INK.deposit,
		"DEPOSIT"
	)
	depositButton.Activated:Connect(function()
		sendTyped("deposit")
	end)
	withdrawButton = button(
		"WithdrawButton",
		panel,
		UDim2.fromOffset(285, 288),
		UDim2.fromOffset(255, 48),
		INK.withdraw,
		"WITHDRAW"
	)
	withdrawButton.Activated:Connect(function()
		sendTyped("withdraw")
	end)

	local depositAll = button(
		"DepositAll",
		panel,
		UDim2.fromOffset(20, 344),
		UDim2.fromOffset(255, 34),
		INK.card,
		"DEPOSIT ALL"
	)
	depositAll.TextColor3 = INK.green
	depositAll.Activated:Connect(function()
		send("deposit", "all")
	end)
	local withdrawAll = button(
		"WithdrawAll",
		panel,
		UDim2.fromOffset(285, 344),
		UDim2.fromOffset(255, 34),
		INK.card,
		"WITHDRAW ALL"
	)
	withdrawAll.TextColor3 = INK.gold
	withdrawAll.Activated:Connect(function()
		send("withdraw", "all")
	end)

	status = text(
		"Status",
		panel,
		UDim2.fromOffset(20, 392),
		UDim2.fromOffset(520, 20),
		Enum.Font.GothamBold,
		INK.dim
	)
	status.Text = "Deposit before you go fighting!"

	refresh()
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

--------------------------------------------------------------------------------
-- Public API
--------------------------------------------------------------------------------

function BankController.isOpen(): boolean
	return isOpen
end

function BankController.setOpen(open: boolean)
	isOpen = open
	if open then
		-- One panel at a time.
		HudController.setShopOpen(false)
		fitToScreen()
		refresh()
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

function BankController.init()
	bankOpen = Remotes.get("BankOpen")
	requestBank = Remotes.get("RequestBank")
	bankReply = Remotes.get("BankReply")
	playerState = Remotes.get("PlayerState")
	build()
end

function BankController.start()
	bankOpen.OnClientEvent:Connect(function()
		BankController.setOpen(true)
	end)

	bankReply.OnClientEvent:Connect(function(message: string, ok: boolean)
		showStatus(message, ok)
	end)

	playerState.OnClientEvent:Connect(function(snapshot: Types.PlayerSnapshot)
		carried = snapshot.time
		banked = snapshot.bank
		refresh()
		if isOpen and not snapshot.alive then
			BankController.setOpen(false)
		end
	end)

	HudController.onShopOpened(function()
		if isOpen then
			BankController.setOpen(false)
		end
	end)

	-- Walking away from the counter closes the panel.
	task.spawn(function()
		while true do
			task.wait(0.5)
			if isOpen then
				local at = counterPosition()
				local character = player.Character
				local root = character and character:FindFirstChild("HumanoidRootPart")
				if
					at
					and root
					and root:IsA("BasePart")
					and (root.Position - at).Magnitude > CLOSE_DISTANCE
				then
					BankController.setOpen(false)
				end
			end
		end
	end)
end

return BankController
