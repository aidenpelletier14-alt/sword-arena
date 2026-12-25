--!strict
-- A name tag over every player: their time in big gold numbers, their display
-- name beneath it, and an OWNER badge for the owner. Roblox's own name display
-- is switched off so the two do not stack.
--
-- Built on the server and parented to the character's head, so it replicates
-- to every client: everyone in the server sees the same tag, owner badge
-- included. The number is refreshed whenever TimeService reports a change.

local Players = game:GetService("Players")

local AdminService = require(script.Parent:WaitForChild("AdminService"))
local TimeService = require(script.Parent:WaitForChild("TimeService"))

local NametagService = {}

local GOLD = Color3.fromRGB(255, 206, 70)
local DEEP_GOLD = Color3.fromRGB(255, 150, 30)
local INK = Color3.fromRGB(28, 20, 14)

local timeLabels: { [Player]: TextLabel } = {}

-- 1234567 -> "1,234,567"
function NametagService.withCommas(value: number): string
	local digits = tostring(math.floor(value))
	local formatted = digits
	while true do
		local next, count = string.gsub(formatted, "^(-?%d+)(%d%d%d)", "%1,%2")
		formatted = next
		if count == 0 then
			break
		end
	end
	return formatted
end

local function outline(label: TextLabel, thickness: number)
	local stroke = Instance.new("UIStroke")
	stroke.Color = INK
	stroke.Thickness = thickness
	stroke.Parent = label
end

local function build(player: Player, character: Model)
	local head = character:WaitForChild("Head", 10)
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not head or not head:IsA("BasePart") then
		return
	end

	if humanoid then
		humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	end

	local existing = head:FindFirstChild("Nametag")
	if existing then
		existing:Destroy()
	end

	local isOwner = AdminService.isOwner(player)

	local tag = Instance.new("BillboardGui")
	tag.Name = "Nametag"
	tag.Size = UDim2.fromScale(if isOwner then 8.5 else 7, if isOwner then 3.5 else 2)
	tag.StudsOffset = Vector3.new(0, if isOwner then 3.3 else 2.5, 0)
	tag.MaxDistance = 150
	tag.LightInfluence = 0
	tag.Adornee = head

	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Vertical
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	layout.VerticalAlignment = Enum.VerticalAlignment.Bottom
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = tag

	if isOwner then
		-- The owner badge: big, a red-to-gold crown line with a dark outline,
		-- so it reads from across the arena.
		local badge = Instance.new("TextLabel")
		badge.Name = "Owner"
		badge.LayoutOrder = 0
		badge.BackgroundTransparency = 1
		badge.Size = UDim2.fromScale(1, 0.36)
		badge.Font = Enum.Font.FredokaOne
		badge.TextScaled = true
		badge.TextColor3 = Color3.new(1, 1, 1)
		badge.Text = "👑 OWNER 👑"
		badge.Parent = tag
		outline(badge, 3)

		local shine = Instance.new("UIGradient")
		shine.Color = ColorSequence.new(Color3.fromRGB(255, 90, 80), Color3.fromRGB(255, 200, 70))
		shine.Rotation = 90
		shine.Parent = badge
	end

	local timeLabel = Instance.new("TextLabel")
	timeLabel.Name = "Time"
	timeLabel.LayoutOrder = 1
	timeLabel.BackgroundTransparency = 1
	timeLabel.Size = UDim2.fromScale(1, if isOwner then 0.38 else 0.56)
	timeLabel.Font = Enum.Font.FredokaOne
	timeLabel.TextScaled = true
	timeLabel.TextColor3 = Color3.new(1, 1, 1)
	timeLabel.Text = NametagService.withCommas(TimeService.totalFor(player))
	timeLabel.Parent = tag
	outline(timeLabel, 2.5)

	local gradient = Instance.new("UIGradient")
	gradient.Color = ColorSequence.new(GOLD, DEEP_GOLD)
	gradient.Rotation = 90
	gradient.Parent = timeLabel

	local nameLabel = Instance.new("TextLabel")
	nameLabel.Name = "DisplayName"
	nameLabel.LayoutOrder = 2
	nameLabel.BackgroundTransparency = 1
	nameLabel.Size = UDim2.fromScale(1, if isOwner then 0.26 else 0.4)
	nameLabel.Font = Enum.Font.GothamBold
	nameLabel.TextScaled = true
	nameLabel.TextColor3 = Color3.fromRGB(245, 246, 250)
	nameLabel.Text = player.DisplayName
	nameLabel.Parent = tag
	outline(nameLabel, 1.5)

	tag.Parent = head
	timeLabels[player] = timeLabel
end

local function refresh(player: Player)
	local label = timeLabels[player]
	if not label or label.Parent == nil then
		return
	end
	local text = NametagService.withCommas(TimeService.totalFor(player))
	if label.Text ~= text then
		label.Text = text
	end
end

-- Builds a tag on a character now. Public so the smoke test can drive it.
function NametagService.attach(player: Player, character: Model)
	build(player, character)
end

function NametagService.start()
	TimeService.onChanged(refresh)

	local function track(player: Player)
		player.CharacterAdded:Connect(function(character)
			build(player, character)
		end)
		if player.Character then
			task.spawn(build, player, player.Character)
		end
	end

	for _, player in Players:GetPlayers() do
		track(player)
	end
	Players.PlayerAdded:Connect(track)
	Players.PlayerRemoving:Connect(function(player)
		timeLabels[player] = nil
	end)
end

return NametagService
