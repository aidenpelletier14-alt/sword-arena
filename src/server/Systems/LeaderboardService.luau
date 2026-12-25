--!strict
-- Two boards on the plaza: TOP TIME and TOP KILLS, ten rows each, refreshed
-- every few seconds. Session figures, like everything else -- nothing is
-- saved between visits.

local Players = game:GetService("Players")

local ArenaService = require(script.Parent:WaitForChild("ArenaService"))
local NametagService = require(script.Parent:WaitForChild("NametagService"))
local TimeService = require(script.Parent:WaitForChild("TimeService"))

local ROWS = 10
local REFRESH_SECONDS = 3

local SNOW = Color3.fromRGB(244, 247, 252)
local BARK = Color3.fromRGB(88, 58, 38)
local PANEL = Color3.fromRGB(26, 30, 44)
local GOLD = Color3.fromRGB(255, 206, 70)
local DEEP_GOLD = Color3.fromRGB(255, 150, 30)
local PODIUM_COLORS = {
	Color3.fromRGB(255, 206, 70),
	Color3.fromRGB(210, 220, 232),
	Color3.fromRGB(214, 140, 80),
}

type Row = { name: TextLabel, value: TextLabel }
type Board = { title: string, rows: { Row }, score: (Player) -> number }

local LeaderboardService = {}

local boards: { Board } = {}

local function killsOf(player: Player): number
	local stats = player:FindFirstChild("leaderstats")
	local kills = if stats then stats:FindFirstChild("Kills") else nil
	return if kills and kills:IsA("IntValue") then kills.Value else 0
end

local function part(
	name: string,
	size: Vector3,
	cframe: CFrame,
	color: Color3,
	material: Enum.Material,
	parent: Instance
): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.CFrame = cframe
	p.Color = color
	p.Material = material
	p.Anchored = true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

local function text(name: string, parent: Instance, font: Enum.Font, color: Color3): TextLabel
	local label = Instance.new("TextLabel")
	label.Name = name
	label.BackgroundTransparency = 1
	label.Font = font
	label.TextScaled = true
	label.TextColor3 = color
	label.Text = ""
	label.Parent = parent
	return label
end

local function buildBoard(title: string, stand: CFrame, score: (Player) -> number, parent: Instance)
	local model = Instance.new("Model")
	model.Name = `Leaderboard{string.gsub(title, " ", "")}`

	local width, height = 12, 15
	local lift = 2

	-- Wooden posts either side, a snow cap along the top.
	for _, side in { -1, 1 } do
		part(
			"Post",
			Vector3.new(0.8, height + lift + 1, 0.8),
			stand * CFrame.new(side * (width / 2 + 0.4), (height + lift + 1) / 2, 0),
			BARK,
			Enum.Material.Wood,
			model
		)
	end
	local board = part(
		"Board",
		Vector3.new(width, height, 0.5),
		stand * CFrame.new(0, lift + height / 2, 0),
		PANEL,
		Enum.Material.SmoothPlastic,
		model
	)
	local snow = part(
		"Snow",
		Vector3.new(width + 2.2, 0.7, 1.4),
		stand * CFrame.new(0, lift + height + 0.6, 0),
		SNOW,
		Enum.Material.Snow,
		model
	)
	snow.CanCollide = false

	local surface = Instance.new("SurfaceGui")
	surface.Face = Enum.NormalId.Front
	surface.CanvasSize = Vector2.new(480, 600)
	surface.LightInfluence = 0
	surface.Parent = board

	local header = text("Title", surface, Enum.Font.FredokaOne, Color3.new(1, 1, 1))
	header.Position = UDim2.fromScale(0.05, 0.02)
	header.Size = UDim2.fromScale(0.9, 0.12)
	header.Text = title
	local headerStroke = Instance.new("UIStroke")
	headerStroke.Color = Color3.fromRGB(40, 24, 10)
	headerStroke.Thickness = 3
	headerStroke.Parent = header
	local gradient = Instance.new("UIGradient")
	gradient.Color = ColorSequence.new(GOLD, DEEP_GOLD)
	gradient.Rotation = 90
	gradient.Parent = header

	local rows: { Row } = {}
	local top, rowHeight = 0.17, 0.08
	for index = 1, ROWS do
		local y = top + (index - 1) * rowHeight

		local stripe = Instance.new("Frame")
		stripe.BorderSizePixel = 0
		stripe.BackgroundColor3 = Color3.new(1, 1, 1)
		stripe.BackgroundTransparency = if index % 2 == 0 then 0.94 else 1
		stripe.Position = UDim2.fromScale(0.03, y)
		stripe.Size = UDim2.fromScale(0.94, rowHeight)
		stripe.Parent = surface

		local rankColor = PODIUM_COLORS[index] or Color3.fromRGB(150, 160, 182)
		local rank = text("Rank", surface, Enum.Font.FredokaOne, rankColor)
		rank.Position = UDim2.fromScale(0.04, y + 0.008)
		rank.Size = UDim2.fromScale(0.1, rowHeight - 0.016)
		rank.Text = `{index}`

		local name =
			text("Name", surface, Enum.Font.GothamBold, if index <= 3 then rankColor else SNOW)
		name.Position = UDim2.fromScale(0.16, y + 0.012)
		name.Size = UDim2.fromScale(0.5, rowHeight - 0.024)
		name.TextXAlignment = Enum.TextXAlignment.Left

		local value = text("Value", surface, Enum.Font.GothamBold, SNOW)
		value.Position = UDim2.fromScale(0.62, y + 0.012)
		value.Size = UDim2.fromScale(0.34, rowHeight - 0.024)
		value.TextXAlignment = Enum.TextXAlignment.Right

		table.insert(rows, { name = name, value = value })
	end

	model.Parent = parent
	table.insert(boards, { title = title, rows = rows, score = score })
end

-- Re-sorts every board and rewrites its rows. Public so the smoke test can
-- force a refresh.
function LeaderboardService.refresh()
	local players = Players:GetPlayers()

	for _, board in boards do
		local ranked = table.clone(players)
		table.sort(ranked, function(a, b)
			local sa, sb = board.score(a), board.score(b)
			if sa ~= sb then
				return sa > sb
			end
			return a.DisplayName < b.DisplayName
		end)

		for index, row in board.rows do
			local player = ranked[index]
			row.name.Text = if player then player.DisplayName else ""
			row.value.Text = if player then NametagService.withCommas(board.score(player)) else ""
		end
	end
end

function LeaderboardService.start()
	local folder = ArenaService.arenaFolder()
	if not folder then
		warn("[SwordArena] no Arena folder; skipping leaderboards")
		return
	end

	local spots = ArenaService.leaderboardCFrames()
	if spots[1] then
		buildBoard("TOP TIME", spots[1], TimeService.wealthFor, folder)
	end
	if spots[2] then
		buildBoard("TOP KILLS", spots[2], killsOf, folder)
	end

	LeaderboardService.refresh()
	task.spawn(function()
		while true do
			task.wait(REFRESH_SECONDS)
			local ok, err = pcall(function(): string?
				LeaderboardService.refresh()
				return nil
			end)
			if not ok then
				warn(`[SwordArena] leaderboard refresh failed: {err}`)
			end
		end
	end)
end

return LeaderboardService
