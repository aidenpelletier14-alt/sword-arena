--!strict
-- Round HUD: time counter, phase banner, timer, winner announcement, kill
-- feed, and the sword selection panel.
--
-- Built in code rather than as Rojo-defined instances so there is one place to
-- read, and so restyling means editing values here instead of clicking through
-- the Explorer. Everything is positioned in scale, not offset, so it holds up
-- on phone, tablet and desktop.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local Types = require(Shared:WaitForChild("Types"))

local player = Players.LocalPlayer

local FEED_LIMIT = 5
local FEED_LIFETIME = 6

local HudController = {}

local roundState: RemoteEvent
local killFeed: RemoteEvent
local timeUpdate: RemoteEvent
local requestSword: RemoteEvent
local swordEquipped: RemoteEvent

local statusLabel: TextLabel
local timerLabel: TextLabel
local bannerLabel: TextLabel
local timeLabel: TextLabel
local multiplierLabel: TextLabel
local feedFrame: Frame

local swordButtons: { [string]: TextButton } = {}
local equippedId: string = Config.DEFAULT_SWORD

--------------------------------------------------------------------------------
-- Construction helpers
--------------------------------------------------------------------------------

local function label(name: string, parent: Instance): TextLabel
	local text = Instance.new("TextLabel")
	text.Name = name
	text.BackgroundTransparency = 1
	text.Font = Enum.Font.GothamBold
	text.TextColor3 = Color3.fromRGB(255, 255, 255)
	text.TextStrokeTransparency = 0.5
	text.TextStrokeColor3 = Color3.fromRGB(0, 0, 0)
	text.TextScaled = true
	text.Text = ""
	text.Parent = parent
	return text
end

local function panel(name: string, parent: Instance): Frame
	local frame = Instance.new("Frame")
	frame.Name = name
	frame.BackgroundColor3 = Color3.fromRGB(18, 20, 28)
	frame.BackgroundTransparency = 0.25
	frame.BorderSizePixel = 0
	frame.Parent = parent

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 8)
	corner.Parent = frame

	local stroke = Instance.new("UIStroke")
	stroke.Color = Color3.fromRGB(80, 90, 115)
	stroke.Thickness = 1.5
	stroke.Transparency = 0.3
	stroke.Parent = frame

	return frame
end

--------------------------------------------------------------------------------
-- Sword selection panel
--------------------------------------------------------------------------------

local function refreshSwordButtons()
	for id, button in swordButtons do
		local isEquipped = id == equippedId
		button.BackgroundColor3 = if isEquipped
			then Color3.fromRGB(55, 95, 150)
			else Color3.fromRGB(38, 42, 55)
		button.AutoButtonColor = not isEquipped
	end
end

local function buildSwordPanel(gui: ScreenGui)
	local holder = panel("SwordPanel", gui)
	holder.AnchorPoint = Vector2.new(1, 0.5)
	holder.Position = UDim2.fromScale(0.985, 0.5)
	holder.Size = UDim2.fromScale(0.19, 0.4)

	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0, 8)
	padding.PaddingBottom = UDim.new(0, 8)
	padding.PaddingLeft = UDim.new(0, 8)
	padding.PaddingRight = UDim.new(0, 8)
	padding.Parent = holder

	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Vertical
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 6)
	layout.Parent = holder

	local title = label("Title", holder)
	title.Size = UDim2.fromScale(1, 0.14)
	title.LayoutOrder = 0
	title.Text = "OTHER SWORDS"
	title.TextColor3 = Color3.fromRGB(190, 205, 230)

	for index, stats in Config.SWORDS do
		local button = Instance.new("TextButton")
		button.Name = stats.id
		button.LayoutOrder = index
		button.Size = UDim2.fromScale(1, 0.26)
		button.BackgroundColor3 = Color3.fromRGB(38, 42, 55)
		button.BorderSizePixel = 0
		button.Text = ""
		button.Parent = holder

		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 6)
		corner.Parent = button

		-- A colour chip so each sword is identifiable at a glance.
		local chip = Instance.new("Frame")
		chip.Name = "Chip"
		chip.AnchorPoint = Vector2.new(0, 0.5)
		chip.Position = UDim2.new(0, 6, 0.5, 0)
		chip.Size = UDim2.new(0, 6, 0.7, 0)
		chip.BackgroundColor3 = stats.bladeColor
		chip.BorderSizePixel = 0
		chip.Parent = button

		local chipCorner = Instance.new("UICorner")
		chipCorner.CornerRadius = UDim.new(0, 3)
		chipCorner.Parent = chip

		local name = label("Name", button)
		name.AnchorPoint = Vector2.new(0, 0)
		name.Position = UDim2.new(0, 18, 0, 4)
		name.Size = UDim2.new(1, -24, 0.5, -4)
		name.TextXAlignment = Enum.TextXAlignment.Left
		name.Text = stats.displayName

		local desc = label("Desc", button)
		desc.AnchorPoint = Vector2.new(0, 1)
		desc.Position = UDim2.new(0, 18, 1, -4)
		desc.Size = UDim2.new(1, -24, 0.42, -4)
		desc.TextXAlignment = Enum.TextXAlignment.Left
		desc.Text = stats.description
		desc.Font = Enum.Font.Gotham
		desc.TextColor3 = Color3.fromRGB(175, 185, 205)

		-- The click only asks. The server decides, and answers on
		-- SwordEquipped, which is what actually updates the highlight.
		button.Activated:Connect(function()
			requestSword:FireServer(stats.id)
		end)

		swordButtons[stats.id] = button
	end

	refreshSwordButtons()
end

--------------------------------------------------------------------------------
-- Main HUD
--------------------------------------------------------------------------------

local function build(): ScreenGui
	local gui = Instance.new("ScreenGui")
	gui.Name = "SwordArenaHud"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

	-- Top centre: time earned, then phase and clock beneath it.
	local top = Instance.new("Frame")
	top.Name = "Status"
	top.AnchorPoint = Vector2.new(0.5, 0)
	top.Position = UDim2.fromScale(0.5, 0.02)
	top.Size = UDim2.fromScale(0.3, 0.17)
	top.BackgroundTransparency = 1
	top.Parent = gui

	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Vertical
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = top

	timeLabel = label("Time", top)
	timeLabel.Size = UDim2.fromScale(1, 0.38)
	timeLabel.LayoutOrder = 1
	timeLabel.TextColor3 = Color3.fromRGB(255, 220, 120)
	timeLabel.Text = "TIME 0"

	multiplierLabel = label("Multiplier", top)
	multiplierLabel.Size = UDim2.fromScale(1, 0.18)
	multiplierLabel.LayoutOrder = 2
	multiplierLabel.TextColor3 = Color3.fromRGB(255, 180, 90)
	multiplierLabel.Visible = false

	statusLabel = label("Phase", top)
	statusLabel.Size = UDim2.fromScale(1, 0.2)
	statusLabel.LayoutOrder = 3
	statusLabel.TextColor3 = Color3.fromRGB(190, 205, 225)

	timerLabel = label("Timer", top)
	timerLabel.Size = UDim2.fromScale(1, 0.3)
	timerLabel.LayoutOrder = 4

	-- Centre: winner banner, hidden most of the time.
	bannerLabel = label("Banner", gui)
	bannerLabel.AnchorPoint = Vector2.new(0.5, 0.5)
	bannerLabel.Position = UDim2.fromScale(0.5, 0.38)
	bannerLabel.Size = UDim2.fromScale(0.6, 0.1)
	bannerLabel.TextColor3 = Color3.fromRGB(255, 215, 120)
	bannerLabel.Visible = false

	-- Bottom right: kill feed, below the sword panel.
	feedFrame = Instance.new("Frame")
	feedFrame.Name = "KillFeed"
	feedFrame.AnchorPoint = Vector2.new(1, 1)
	feedFrame.Position = UDim2.fromScale(0.985, 0.96)
	feedFrame.Size = UDim2.fromScale(0.26, 0.16)
	feedFrame.BackgroundTransparency = 1
	feedFrame.Parent = gui

	local feedLayout = Instance.new("UIListLayout")
	feedLayout.FillDirection = Enum.FillDirection.Vertical
	feedLayout.HorizontalAlignment = Enum.HorizontalAlignment.Right
	feedLayout.VerticalAlignment = Enum.VerticalAlignment.Bottom
	feedLayout.Padding = UDim.new(0, 4)
	feedLayout.SortOrder = Enum.SortOrder.LayoutOrder
	feedLayout.Parent = feedFrame

	buildSwordPanel(gui)

	gui.Parent = player:WaitForChild("PlayerGui")
	return gui
end

--------------------------------------------------------------------------------
-- Updates
--------------------------------------------------------------------------------

local function formatClock(seconds: number): string
	local whole = math.max(0, math.floor(seconds))
	return string.format("%d:%02d", whole // 60, whole % 60)
end

local function onRoundState(state: Types.RoundSnapshot)
	if state.phase == "Waiting" then
		statusLabel.Text = "WAITING FOR PLAYERS"
		timerLabel.Text = `{state.alive} in server`
	elseif state.phase == "Intermission" then
		statusLabel.Text = "NEXT MATCH IN"
		timerLabel.Text = formatClock(state.timeLeft)
	elseif state.phase == "Match" then
		statusLabel.Text = if state.alive == 1 then "SURVIVE" else `{state.alive} FIGHTERS LEFT`
		timerLabel.Text = formatClock(state.timeLeft)
	elseif state.phase == "PostMatch" then
		statusLabel.Text = "MATCH OVER"
		timerLabel.Text = formatClock(state.timeLeft)
	end

	if state.phase ~= "Match" then
		multiplierLabel.Visible = false
	end

	if state.phase == "PostMatch" then
		bannerLabel.Text = if state.winner then `{state.winner} WINS` else "DRAW"
		bannerLabel.Visible = true
	else
		bannerLabel.Visible = false
	end
end

local function onTimeUpdate(snapshot: Types.TimeSnapshot)
	timeLabel.Text = `TIME {math.floor(snapshot.total)}`

	if snapshot.multiplier > 1 then
		multiplierLabel.Text = `{snapshot.multiplier}x RING`
		multiplierLabel.Visible = true
	else
		multiplierLabel.Visible = false
	end
end

local feedOrder = 0

local function onKillFeed(entry: Types.KillFeedEntry)
	feedOrder += 1

	local verb = if entry.kind == "Lunge" then "lunged" else "slashed"
	local line = label(`Entry{feedOrder}`, feedFrame)
	line.Size = UDim2.fromScale(1, 0.18)
	line.LayoutOrder = feedOrder
	line.TextXAlignment = Enum.TextXAlignment.Right
	line.Text = `{entry.killer} {verb} {entry.victim}`

	-- Highlight lines the local player is part of.
	if entry.killer == player.DisplayName then
		line.TextColor3 = Color3.fromRGB(140, 235, 150)
	elseif entry.victim == player.DisplayName then
		line.TextColor3 = Color3.fromRGB(240, 120, 120)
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
	roundState = Remotes.get("RoundState")
	killFeed = Remotes.get("KillFeed")
	timeUpdate = Remotes.get("TimeUpdate")
	requestSword = Remotes.get("RequestSword")
	swordEquipped = Remotes.get("SwordEquipped")
	build()
end

function HudController.start()
	roundState.OnClientEvent:Connect(onRoundState)
	killFeed.OnClientEvent:Connect(onKillFeed)
	timeUpdate.OnClientEvent:Connect(onTimeUpdate)

	swordEquipped.OnClientEvent:Connect(function(id: string)
		equippedId = id
		refreshSwordButtons()
	end)
end

return HudController
