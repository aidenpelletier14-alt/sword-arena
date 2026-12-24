--!strict
-- Round HUD: phase banner, timer, players alive, winner announcement, kill feed.
--
-- Built in code rather than as Rojo-defined instances so there is one place to
-- read, and so restyling means editing values here instead of clicking through
-- the Explorer. Everything is positioned in scale, not offset, so it holds up
-- on phone, tablet and desktop.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))
local Types = require(Shared:WaitForChild("Types"))

local player = Players.LocalPlayer

local FEED_LIMIT = 5
local FEED_LIFETIME = 6

local HudController = {}

local roundState: RemoteEvent
local killFeed: RemoteEvent

local statusLabel: TextLabel
local timerLabel: TextLabel
local bannerLabel: TextLabel
local feedFrame: Frame

--------------------------------------------------------------------------------
-- Construction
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

local function build(): ScreenGui
	local gui = Instance.new("ScreenGui")
	gui.Name = "SwordArenaHud"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

	-- Top centre: what phase we are in and how long is left.
	local top = Instance.new("Frame")
	top.Name = "Status"
	top.AnchorPoint = Vector2.new(0.5, 0)
	top.Position = UDim2.fromScale(0.5, 0.03)
	top.Size = UDim2.fromScale(0.3, 0.11)
	top.BackgroundTransparency = 1
	top.Parent = gui

	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Vertical
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = top

	statusLabel = label("Phase", top)
	statusLabel.Size = UDim2.fromScale(1, 0.4)
	statusLabel.LayoutOrder = 1
	statusLabel.TextColor3 = Color3.fromRGB(190, 205, 225)

	timerLabel = label("Timer", top)
	timerLabel.Size = UDim2.fromScale(1, 0.6)
	timerLabel.LayoutOrder = 2

	-- Centre: winner banner, hidden most of the time.
	bannerLabel = label("Banner", gui)
	bannerLabel.AnchorPoint = Vector2.new(0.5, 0.5)
	bannerLabel.Position = UDim2.fromScale(0.5, 0.38)
	bannerLabel.Size = UDim2.fromScale(0.6, 0.1)
	bannerLabel.TextColor3 = Color3.fromRGB(255, 215, 120)
	bannerLabel.Visible = false

	-- Bottom right: kill feed.
	feedFrame = Instance.new("Frame")
	feedFrame.Name = "KillFeed"
	feedFrame.AnchorPoint = Vector2.new(1, 1)
	feedFrame.Position = UDim2.fromScale(0.98, 0.95)
	feedFrame.Size = UDim2.fromScale(0.26, 0.22)
	feedFrame.BackgroundTransparency = 1
	feedFrame.Parent = gui

	local feedLayout = Instance.new("UIListLayout")
	feedLayout.FillDirection = Enum.FillDirection.Vertical
	feedLayout.HorizontalAlignment = Enum.HorizontalAlignment.Right
	feedLayout.VerticalAlignment = Enum.VerticalAlignment.Bottom
	feedLayout.Padding = UDim.new(0, 4)
	feedLayout.SortOrder = Enum.SortOrder.LayoutOrder
	feedLayout.Parent = feedFrame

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
		statusLabel.Text = `{state.alive} FIGHTERS LEFT`
		timerLabel.Text = formatClock(state.timeLeft)
	elseif state.phase == "PostMatch" then
		statusLabel.Text = "MATCH OVER"
		timerLabel.Text = formatClock(state.timeLeft)
	end

	if state.phase == "PostMatch" then
		bannerLabel.Text = if state.winner then `{state.winner} WINS` else "DRAW"
		bannerLabel.Visible = true
	else
		bannerLabel.Visible = false
	end
end

local feedOrder = 0

local function onKillFeed(entry: Types.KillFeedEntry)
	feedOrder += 1

	local verb = if entry.kind == "Lunge" then "lunged" else "slashed"
	local line = label(`Entry{feedOrder}`, feedFrame)
	line.Size = UDim2.fromScale(1, 0.16)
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
	build()
end

function HudController.start()
	roundState.OnClientEvent:Connect(onRoundState)
	killFeed.OnClientEvent:Connect(onKillFeed)
end

return HudController
