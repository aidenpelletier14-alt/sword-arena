--!strict
-- The owner's control panel. An OWNER tab at the top of the right edge opens it; tabs
-- along the top, in order -- Give Time to Me, Give Time to Everyone, Ban,
-- Timeout, Kick, Ring Spawn -- each open one page that does one job: a short explanation,
-- the inputs it needs, and one big button that says exactly what it will do.
-- A status bar along the bottom shows what the server did.
--
-- Only shown to the owner, and only as a convenience: every button sends an
-- AdminAction to the server, which checks the sender is the owner and
-- validates every argument before doing anything. A client that showed itself
-- this panel would get nowhere.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local HudController = require(script.Parent:WaitForChild("HudController"))

local player = Players.LocalPlayer

local INK = {
	panel = Color3.fromRGB(18, 20, 30),
	card = Color3.fromRGB(28, 32, 44),
	field = Color3.fromRGB(40, 44, 60),
	edge = Color3.fromRGB(70, 80, 104),
	text = Color3.fromRGB(240, 244, 252),
	dim = Color3.fromRGB(150, 160, 182),
	gold = Color3.fromRGB(255, 206, 92),
	tabOn = Color3.fromRGB(58, 48, 24),
	owner = Color3.fromRGB(255, 84, 84),
	good = Color3.fromRGB(64, 170, 96),
	warn = Color3.fromRGB(220, 132, 44),
	bad = Color3.fromRGB(200, 50, 58),
	ok = Color3.fromRGB(130, 230, 150),
	fail = Color3.fromRGB(255, 120, 120),
}

local WIDTH, HEIGHT = 780, 540

local TABS = {
	{ id = "GiveMe", icon = "⏱️", label = "Give Time\nto Me" },
	{ id = "GiveAll", icon = "🎁", label = "Give Time\nto Everyone" },
	{ id = "Ban", icon = "⛔", label = "Ban" },
	{ id = "Timeout", icon = "⏳", label = "Timeout" },
	{ id = "Kick", icon = "👢", label = "Kick" },
	{ id = "Rings", icon = "🌀", label = "Ring\nSpawn" },
}

local AMOUNT_CHIPS = { "100", "1k", "10k", "100k", "1m", "10m" }
local LENGTH_CHIPS = { "1m", "5m", "10m", "30m", "1h", "1d" }

local OwnerPanelController = {}

local adminAction: RemoteEvent
local adminReply: RemoteEvent

local gui: ScreenGui
local tab: TextButton
local panel: Frame
local fit: UIScale
local status: TextLabel

local isOpen = false
local currentTab = "GiveMe"
local selected: Player? = nil
local includeMe = true

local tabButtons: { [string]: TextButton } = {}
local pages: { [string]: Frame } = {}
-- Labels and buttons that read the current inputs, refreshed by updateLabels.
local refreshers: { () -> () } = {}

type Card = { button: TextButton, detail: TextLabel, ring: UIStroke }
type Picker = { list: ScrollingFrame, cards: { [Player]: Card } }
local pickers: { Picker } = {}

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

local function padded(parent: Instance, pixels: number)
	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0, pixels)
	padding.PaddingBottom = UDim.new(0, pixels)
	padding.PaddingLeft = UDim.new(0, pixels)
	padding.PaddingRight = UDim.new(0, pixels)
	padding.Parent = parent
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
	padded(b, 6)
	return b
end

local function field(
	name: string,
	parent: Instance,
	position: UDim2,
	size: UDim2,
	placeholder: string,
	default: string
): TextBox
	local box = Instance.new("TextBox")
	box.Name = name
	box.Position = position
	box.Size = size
	box.BackgroundColor3 = INK.field
	box.BorderSizePixel = 0
	box.ClearTextOnFocus = false
	box.Font = Enum.Font.GothamBold
	box.TextScaled = true
	box.TextColor3 = INK.text
	box.PlaceholderColor3 = INK.dim
	box.PlaceholderText = placeholder
	box.Text = default
	box.TextXAlignment = Enum.TextXAlignment.Left
	box.Parent = parent
	corner(box, 8)
	padded(box, 7)
	return box
end

local function caption(parent: Instance, position: UDim2, words: string)
	text("Caption", parent, position, UDim2.fromOffset(300, 14), Enum.Font.GothamBold, INK.dim).Text =
		words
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

local SUFFIX: { [string]: number } = { k = 1e3, m = 1e6, b = 1e9, t = 1e12 }

-- The same reading of "1.5k" the server does, for showing it on the button.
local function parseAmount(raw: string): number?
	local digits, suffix = string.match(string.lower(raw), "^%s*([%d%.]+)([kmbt]?)%s*$")
	local value = if digits then tonumber(digits) else nil
	if not value then
		return nil
	end
	local whole = math.floor(value * (SUFFIX[suffix or ""] or 1))
	return if whole > 0 then whole else nil
end

local function squash(raw: string): string
	return (string.gsub(raw, "%s", ""))
end

local function timeOf(target: Player): number
	local stats = target:FindFirstChild("leaderstats")
	local value = if stats then stats:FindFirstChild("Time") else nil
	return if value and value:IsA("IntValue") then value.Value else 0
end

local function showStatus(message: string, ok: boolean)
	status.Text = (if ok then "✓  " else "✕  ") .. message
	status.TextColor3 = if ok then INK.ok else INK.fail
end

local function send(action: string, target: string, value: string, reason: string)
	adminAction:FireServer(action, target, squash(value), reason)
end

local function updateLabels()
	for _, refresh in refreshers do
		refresh()
	end
end

-- A destructive button asks once before it acts: the first press changes it
-- to ARE YOU SURE?, a second within three seconds goes through.
local function guarded(b: TextButton, act: () -> ())
	local armedUntil = 0
	b.Activated:Connect(function()
		if os.clock() < armedUntil then
			armedUntil = 0
			act()
			updateLabels()
			return
		end
		if not selected then
			act()
			return
		end
		armedUntil = os.clock() + 3
		b.Text = "ARE YOU SURE? PRESS AGAIN"
		task.delay(3, function()
			if os.clock() >= armedUntil then
				updateLabels()
			end
		end)
	end)
end

--------------------------------------------------------------------------------
-- Pieces shared between pages
--------------------------------------------------------------------------------

local function pageHeader(page: Frame, title: string, description: string)
	text(
		"Title",
		page,
		UDim2.fromOffset(0, 0),
		UDim2.fromOffset(500, 28),
		Enum.Font.FredokaOne,
		INK.text
	).Text =
		title
	local about = text(
		"About",
		page,
		UDim2.fromOffset(0, 32),
		UDim2.fromOffset(740, 34),
		Enum.Font.Gotham,
		INK.dim
	)
	about.TextWrapped = true
	about.TextYAlignment = Enum.TextYAlignment.Top
	about.TextScaled = false
	about.TextSize = 14
	about.Text = description
end

-- An amount box with quick-pick chips beneath it.
local function amountControl(page: Frame, y: number): TextBox
	caption(page, UDim2.fromOffset(0, y), "AMOUNT")
	local box = field(
		"Amount",
		page,
		UDim2.fromOffset(0, y + 18),
		UDim2.fromOffset(220, 38),
		"e.g. 2.5k",
		"1k"
	)
	box:GetPropertyChangedSignal("Text"):Connect(updateLabels)

	for index, chip in AMOUNT_CHIPS do
		local b = button(
			`Chip_{chip}`,
			page,
			UDim2.fromOffset(232 + (index - 1) * 82, y + 18),
			UDim2.fromOffset(76, 38),
			INK.card,
			string.upper(chip)
		)
		b.Activated:Connect(function()
			box.Text = chip
			updateLabels()
		end)
		table.insert(refreshers, function()
			b.BackgroundColor3 = if squash(box.Text) == chip then INK.tabOn else INK.card
		end)
	end
	return box
end

-- A scrolling list of everyone in the server; pressing a card selects that
-- player for the page's action. Owners are listed but cannot be picked.
local function playerPicker(page: Frame, position: UDim2, size: UDim2): Picker
	caption(page, position + UDim2.fromOffset(0, -18), "PICK A PLAYER")

	local list = Instance.new("ScrollingFrame")
	list.Name = "Picker"
	list.Position = position
	list.Size = size
	list.BackgroundColor3 = INK.card
	list.BorderSizePixel = 0
	list.CanvasSize = UDim2.new()
	list.AutomaticCanvasSize = Enum.AutomaticSize.Y
	list.ScrollBarThickness = 6
	list.ScrollBarImageColor3 = INK.edge
	list.Parent = page
	corner(list, 10)
	padded(list, 6)

	local layout = Instance.new("UIListLayout")
	layout.Padding = UDim.new(0, 6)
	layout.SortOrder = Enum.SortOrder.Name
	layout.Parent = list

	local picker: Picker = { list = list, cards = {} }
	table.insert(pickers, picker)
	return picker
end

local function buildCard(picker: Picker, target: Player)
	local isOwner = target:GetAttribute("IsOwner") == true

	local card = Instance.new("TextButton")
	card.Name = `Card_{target.Name}`
	card.Size = UDim2.new(1, -8, 0, 52)
	card.BackgroundColor3 = INK.field
	card.BorderSizePixel = 0
	card.AutoButtonColor = not isOwner
	card.Text = ""
	card.Parent = picker.list
	corner(card, 8)
	local selectedRing = ring(card, INK.gold, 2)
	selectedRing.Transparency = 1

	local face = Instance.new("ImageLabel")
	face.Name = "Headshot"
	face.Position = UDim2.fromOffset(6, 6)
	face.Size = UDim2.fromOffset(40, 40)
	face.BackgroundColor3 = INK.card
	face.Image = `rbxthumb://type=AvatarHeadShot&id={target.UserId}&w=150&h=150`
	face.Parent = card
	corner(face, 20)

	text(
		"Name",
		card,
		UDim2.fromOffset(54, 6),
		UDim2.new(1, -130, 0, 20),
		Enum.Font.GothamBold,
		INK.text
	).Text =
		target.DisplayName
	local detail = text(
		"Detail",
		card,
		UDim2.fromOffset(54, 28),
		UDim2.new(1, -130, 0, 16),
		Enum.Font.Gotham,
		INK.dim
	)

	if isOwner then
		local badge = text(
			"OwnerTag",
			card,
			UDim2.new(1, -74, 0, 16),
			UDim2.fromOffset(64, 20),
			Enum.Font.GothamBold,
			INK.owner
		)
		badge.TextXAlignment = Enum.TextXAlignment.Right
		badge.Text = "OWNER"
	end

	card.Activated:Connect(function()
		if isOwner then
			showStatus("Owners can't be banned, timed out or kicked.", false)
			return
		end
		selected = target
		OwnerPanelController.refresh()
	end)

	picker.cards[target] = { button = card, detail = detail, ring = selectedRing }
end

local function syncPickers()
	if selected and selected.Parent == nil then
		selected = nil
	end

	for _, picker in pickers do
		for target, card in picker.cards do
			if target.Parent == nil then
				card.button:Destroy()
				picker.cards[target] = nil
			end
		end
		for _, target in Players:GetPlayers() do
			if not picker.cards[target] then
				buildCard(picker, target)
			end
		end
		for target, card in picker.cards do
			card.detail.Text = `@{target.Name}  ·  {withCommas(timeOf(target))} time`
			card.ring.Transparency = if target == selected then 0 else 1
		end
	end
end

-- The right-hand column on Ban, Timeout and Kick: who is picked.
local function selectedBlock(page: Frame, x: number)
	caption(page, UDim2.fromOffset(x, 82), "SELECTED")
	local who = text(
		"Selected",
		page,
		UDim2.fromOffset(x, 100),
		UDim2.fromOffset(380, 30),
		Enum.Font.FredokaOne,
		INK.gold
	)
	table.insert(refreshers, function()
		who.Text = if selected
			then `{selected.DisplayName}  (@{selected.Name})`
			else "Nobody yet — pick on the left"
		who.TextColor3 = if selected then INK.gold else INK.dim
	end)
end

--------------------------------------------------------------------------------
-- The five pages
--------------------------------------------------------------------------------

local function buildGiveMe(page: Frame)
	pageHeader(
		page,
		"Give Time to Me",
		"Adds time to your own balance straight away. Type an amount or pick one of the quick amounts, then press the button."
	)

	caption(page, UDim2.fromOffset(0, 82), "YOUR TIME NOW")
	local balance = text(
		"Balance",
		page,
		UDim2.fromOffset(0, 100),
		UDim2.fromOffset(400, 40),
		Enum.Font.FredokaOne,
		INK.gold
	)
	table.insert(refreshers, function()
		balance.Text = withCommas(timeOf(player))
	end)

	local amount = amountControl(page, 156)

	local go =
		button("GoButton", page, UDim2.fromOffset(0, 236), UDim2.fromOffset(740, 60), INK.good, "")
	table.insert(refreshers, function()
		local value = parseAmount(amount.Text)
		go.Text = if value then `GIVE ME {withCommas(value)} TIME` else "TYPE AN AMOUNT FIRST"
	end)
	go.Activated:Connect(function()
		if not parseAmount(amount.Text) then
			showStatus("Type an amount first, like 1000 or 2.5k.", false)
			return
		end
		send("giveme", "", amount.Text, "")
	end)
end

local function buildGiveAll(page: Frame)
	pageHeader(
		page,
		"Give Time to Everyone",
		"Adds the same amount to every player in this server at once. Untick Include me to leave yourself out."
	)

	caption(page, UDim2.fromOffset(0, 82), "PLAYERS ONLINE")
	local online = text(
		"Online",
		page,
		UDim2.fromOffset(0, 100),
		UDim2.fromOffset(300, 40),
		Enum.Font.FredokaOne,
		INK.gold
	)

	local toggle = button(
		"IncludeMe",
		page,
		UDim2.fromOffset(420, 100),
		UDim2.fromOffset(200, 40),
		INK.card,
		""
	)
	toggle.Activated:Connect(function()
		includeMe = not includeMe
		updateLabels()
	end)

	local amount = amountControl(page, 156)

	local go =
		button("GoButton", page, UDim2.fromOffset(0, 236), UDim2.fromOffset(740, 60), INK.good, "")
	table.insert(refreshers, function()
		local count = #Players:GetPlayers() - (if includeMe then 0 else 1)
		online.Text = `{#Players:GetPlayers()}`
		toggle.Text = if includeMe then "☑  Include me" else "☐  Include me"
		local value = parseAmount(amount.Text)
		local who = if includeMe then "EVERYONE" else "EVERYONE ELSE"
		local players = math.max(count, 0)
		local noun = if players == 1 then "player" else "players"
		go.Text = if value
			then `GIVE {who} {withCommas(value)} TIME  ({players} {noun})`
			else "TYPE AN AMOUNT FIRST"
	end)
	go.Activated:Connect(function()
		if not parseAmount(amount.Text) then
			showStatus("Type an amount first, like 1000 or 2.5k.", false)
			return
		end
		send(if includeMe then "giveall" else "giveothers", "", amount.Text, "")
	end)
end

local function buildBan(page: Frame)
	pageHeader(
		page,
		"Ban",
		"Removes a player and stops them coming back. In a published game the ban holds across every server; in Studio it lasts until the server closes. Press the button twice to confirm."
	)

	playerPicker(page, UDim2.fromOffset(0, 100), UDim2.fromOffset(350, 222))
	selectedBlock(page, 370)

	caption(page, UDim2.fromOffset(370, 140), "REASON (THEY SEE THIS)")
	local reason =
		field("Reason", page, UDim2.fromOffset(370, 158), UDim2.fromOffset(370, 36), "optional", "")

	local go =
		button("GoButton", page, UDim2.fromOffset(370, 204), UDim2.fromOffset(370, 50), INK.bad, "")
	table.insert(refreshers, function()
		go.Text = if selected then `BAN {selected.DisplayName}` else "PICK A PLAYER FIRST"
	end)
	guarded(go, function()
		local target = selected
		if not target then
			showStatus("Pick a player on the left first.", false)
			return
		end
		send("ban", target.Name, "", reason.Text)
	end)

	caption(page, UDim2.fromOffset(370, 268), "UNBAN BY USERNAME")
	local unbanName = field(
		"UnbanName",
		page,
		UDim2.fromOffset(370, 286),
		UDim2.fromOffset(260, 36),
		"username",
		""
	)
	local unban = button(
		"UnbanButton",
		page,
		UDim2.fromOffset(640, 286),
		UDim2.fromOffset(100, 36),
		INK.card,
		"UNBAN"
	)
	unban.Activated:Connect(function()
		if squash(unbanName.Text) == "" then
			showStatus("Type the username to unban.", false)
			return
		end
		send("unban", "", unbanName.Text, "")
	end)
end

local function buildTimeout(page: Frame)
	pageHeader(
		page,
		"Timeout",
		"Removes a player for a set time. When it runs out they can come back. Pick a length or type one: 30s, 10m, 2h, 1d."
	)

	playerPicker(page, UDim2.fromOffset(0, 100), UDim2.fromOffset(350, 222))
	selectedBlock(page, 370)

	caption(page, UDim2.fromOffset(370, 138), "HOW LONG")
	local length =
		field("Length", page, UDim2.fromOffset(370, 156), UDim2.fromOffset(110, 34), "10m", "10m")
	length:GetPropertyChangedSignal("Text"):Connect(updateLabels)
	for index, chip in LENGTH_CHIPS do
		local column = (index - 1) % 3
		local row = (index - 1) // 3
		local b = button(
			`Length_{chip}`,
			page,
			UDim2.fromOffset(488 + column * 86, 156 + row * 40),
			UDim2.fromOffset(80, 34),
			INK.card,
			string.upper(chip)
		)
		b.Activated:Connect(function()
			length.Text = chip
			updateLabels()
		end)
		table.insert(refreshers, function()
			b.BackgroundColor3 = if squash(length.Text) == chip then INK.tabOn else INK.card
		end)
	end

	caption(page, UDim2.fromOffset(370, 236), "REASON (THEY SEE THIS)")
	local reason =
		field("Reason", page, UDim2.fromOffset(370, 252), UDim2.fromOffset(370, 32), "optional", "")

	local go = button(
		"GoButton",
		page,
		UDim2.fromOffset(370, 290),
		UDim2.fromOffset(370, 40),
		INK.warn,
		""
	)
	table.insert(refreshers, function()
		go.Text = if selected
			then `TIME OUT {selected.DisplayName} FOR {string.upper(squash(length.Text))}`
			else "PICK A PLAYER FIRST"
	end)
	go.Activated:Connect(function()
		local target = selected
		if not target then
			showStatus("Pick a player on the left first.", false)
			return
		end
		send("timeout", target.Name, length.Text, reason.Text)
	end)
end

local function buildKick(page: Frame)
	pageHeader(
		page,
		"Kick",
		"Removes a player from this server right now. They can join again straight away, so use Timeout or Ban to keep them out."
	)

	playerPicker(page, UDim2.fromOffset(0, 100), UDim2.fromOffset(350, 222))
	selectedBlock(page, 370)

	caption(page, UDim2.fromOffset(370, 140), "REASON (THEY SEE THIS)")
	local reason =
		field("Reason", page, UDim2.fromOffset(370, 158), UDim2.fromOffset(370, 36), "optional", "")

	local go = button(
		"GoButton",
		page,
		UDim2.fromOffset(370, 204),
		UDim2.fromOffset(370, 50),
		INK.warn,
		""
	)
	table.insert(refreshers, function()
		go.Text = if selected then `KICK {selected.DisplayName}` else "PICK A PLAYER FIRST"
	end)
	go.Activated:Connect(function()
		local target = selected
		if not target then
			showStatus("Pick a player on the left first.", false)
			return
		end
		send("kick", target.Name, "", reason.Text)
	end)
end

local function buildRings(page: Frame)
	pageHeader(
		page,
		"Ring Spawn",
		"Spawns a time zone somewhere on the snow, right now. Everyone in the server is told you spawned it. The 100x black hole and the 1500x rainbow only ever appear when you spawn them."
	)

	local columns, width, height, gap = 3, 240, 104, 10
	for index, kind in Config.ZONES.KINDS do
		local column = (index - 1) % columns
		local row = (index - 1) // columns
		local style = kind.style or "Standard"
		local dark = kind.color.R + kind.color.G + kind.color.B < 0.4
		local face = if style == "BlackHole"
			then Color3.fromRGB(40, 16, 70)
			elseif dark then Color3.fromRGB(26, 26, 30)
			else kind.deepColor

		local b = button(
			`Ring_{kind.id}`,
			page,
			UDim2.fromOffset(column * (width + gap), 84 + row * (height + gap)),
			UDim2.fromOffset(width, height),
			face,
			""
		)
		b.TextTransparency = 1
		ring(b, if style == "BlackHole" then kind.color else Color3.fromRGB(255, 255, 255), 1.5).Transparency =
			0.5
		if style == "Rainbow" then
			b.BackgroundColor3 = Color3.new(1, 1, 1)
			local gradient = Instance.new("UIGradient")
			gradient.Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 70, 70)),
				ColorSequenceKeypoint.new(0.25, Color3.fromRGB(255, 220, 60)),
				ColorSequenceKeypoint.new(0.5, Color3.fromRGB(70, 220, 110)),
				ColorSequenceKeypoint.new(0.75, Color3.fromRGB(70, 160, 255)),
				ColorSequenceKeypoint.new(1, Color3.fromRGB(200, 80, 255)),
			})
			gradient.Parent = b
		end

		local multiplier = text(
			"Multiplier",
			b,
			UDim2.fromScale(0.06, 0.1),
			UDim2.fromScale(0.88, 0.5),
			Enum.Font.FredokaOne,
			INK.text
		)
		multiplier.TextXAlignment = Enum.TextXAlignment.Center
		multiplier.Text = `{kind.multiplier}X`
		local outline = Instance.new("UIStroke")
		outline.Color = Color3.fromRGB(20, 16, 30)
		outline.Thickness = 1.5
		outline.Parent = multiplier

		local name = text(
			"KindName",
			b,
			UDim2.fromScale(0.06, 0.62),
			UDim2.fromScale(0.88, 0.26),
			Enum.Font.GothamBold,
			INK.text
		)
		name.TextXAlignment = Enum.TextXAlignment.Center
		name.Text = if style == "BlackHole"
			then "BLACK HOLE"
			elseif style == "Rainbow" then "RAINBOW"
			else `{string.upper(kind.id)} · {kind.lifetime}s`
		local nameOutline = Instance.new("UIStroke")
		nameOutline.Color = Color3.fromRGB(20, 16, 30)
		nameOutline.Thickness = 1
		nameOutline.Parent = name

		b.Activated:Connect(function()
			send("spawnring", "", kind.id, "")
		end)
	end
end

--------------------------------------------------------------------------------
-- The panel
--------------------------------------------------------------------------------

function OwnerPanelController.selectTab(id: string)
	currentTab = id
	for tabId, b in tabButtons do
		local on = tabId == id
		b.BackgroundColor3 = if on then INK.tabOn else INK.card
		local stroke = b:FindFirstChildOfClass("UIStroke")
		if stroke then
			stroke.Color = if on then INK.gold else INK.edge
		end
		local label = b:FindFirstChild("Label")
		if label and label:IsA("TextLabel") then
			label.TextColor3 = if on then INK.gold else INK.dim
		end
	end
	for pageId, page in pages do
		page.Visible = pageId == id
	end
	updateLabels()
end

function OwnerPanelController.refresh()
	syncPickers()
	updateLabels()
end

local function build()
	gui = Instance.new("ScreenGui")
	gui.Name = "OwnerPanel"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 5

	-- The tab on the right edge, above the SWORDS tab.
	tab = Instance.new("TextButton")
	tab.Name = "OwnerTab"
	tab.AnchorPoint = Vector2.new(1, 0.5)
	tab.Position = UDim2.fromScale(0.99, HudController.TAB_Y.Owner)
	tab.Size = UDim2.fromScale(0.095, 0.075)
	tab.BackgroundColor3 = INK.panel
	tab.BackgroundTransparency = 0.1
	tab.BorderSizePixel = 0
	tab.Text = ""
	tab.Visible = false
	tab.Parent = gui
	corner(tab, 10)
	ring(tab, INK.owner, 1.5).Transparency = 0.25

	local crown = text(
		"Crown",
		tab,
		UDim2.fromScale(0.06, 0.15),
		UDim2.fromScale(0.3, 0.7),
		Enum.Font.GothamBold,
		INK.gold
	)
	crown.TextXAlignment = Enum.TextXAlignment.Center
	crown.Text = "👑"
	text(
		"Text",
		tab,
		UDim2.fromScale(0.42, 0.25),
		UDim2.fromScale(0.52, 0.5),
		Enum.Font.GothamBold,
		INK.text
	).Text =
		"OWNER"

	-- The panel, centred on screen.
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
	ring(panel, INK.owner, 1.5).Transparency = 0.4

	-- Shrinks the whole panel to fit small screens.
	fit = Instance.new("UIScale")
	fit.Parent = panel

	text(
		"Title",
		panel,
		UDim2.fromOffset(20, 14),
		UDim2.fromOffset(420, 30),
		Enum.Font.FredokaOne,
		INK.text
	).Text =
		"👑  OWNER PANEL"
	text(
		"Subtitle",
		panel,
		UDim2.fromOffset(20, 46),
		UDim2.fromOffset(600, 16),
		Enum.Font.Gotham,
		INK.dim
	).Text =
		"Only you can see this. The server checks every action before it happens."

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
		OwnerPanelController.setOpen(false)
	end)

	-- The tab bar, in order.
	local bar = Instance.new("Frame")
	bar.Name = "Tabs"
	bar.BackgroundTransparency = 1
	bar.Position = UDim2.fromOffset(20, 74)
	bar.Size = UDim2.fromOffset(WIDTH - 40, 60)
	bar.Parent = panel

	local barLayout = Instance.new("UIListLayout")
	barLayout.FillDirection = Enum.FillDirection.Horizontal
	barLayout.Padding = UDim.new(0, 8)
	barLayout.SortOrder = Enum.SortOrder.LayoutOrder
	barLayout.Parent = bar

	local tabWidth = math.floor((WIDTH - 40 - 8 * (#TABS - 1)) / #TABS)
	for index, info in TABS do
		local b = Instance.new("TextButton")
		b.Name = `Tab_{info.id}`
		b.LayoutOrder = index
		b.Size = UDim2.fromOffset(tabWidth, 60)
		b.BackgroundColor3 = INK.card
		b.BorderSizePixel = 0
		b.Text = ""
		b.Parent = bar
		corner(b, 10)
		ring(b, INK.edge, 1.5)

		local icon = text(
			"Icon",
			b,
			UDim2.fromScale(0, 0.06),
			UDim2.fromScale(1, 0.4),
			Enum.Font.GothamBold,
			INK.text
		)
		icon.TextXAlignment = Enum.TextXAlignment.Center
		icon.Text = info.icon
		local label = text(
			"Label",
			b,
			UDim2.fromScale(0.06, 0.46),
			UDim2.fromScale(0.88, 0.48),
			Enum.Font.GothamBold,
			INK.dim
		)
		label.TextXAlignment = Enum.TextXAlignment.Center
		label.TextWrapped = true
		label.Text = info.label

		b.Activated:Connect(function()
			OwnerPanelController.selectTab(info.id)
		end)
		tabButtons[info.id] = b
	end

	-- The pages, one per tab.
	local builders: { [string]: (Frame) -> () } = {
		GiveMe = buildGiveMe,
		GiveAll = buildGiveAll,
		Ban = buildBan,
		Timeout = buildTimeout,
		Kick = buildKick,
		Rings = buildRings,
	}
	for _, info in TABS do
		local page = Instance.new("Frame")
		page.Name = `Page_{info.id}`
		page.BackgroundTransparency = 1
		page.Position = UDim2.fromOffset(20, 148)
		page.Size = UDim2.fromOffset(WIDTH - 40, 330)
		page.Visible = false
		page.Parent = panel
		builders[info.id](page)
		pages[info.id] = page
	end

	-- What the server last said.
	local bar2 = Instance.new("Frame")
	bar2.Name = "StatusBar"
	bar2.BackgroundColor3 = INK.card
	bar2.BorderSizePixel = 0
	bar2.Position = UDim2.fromOffset(20, HEIGHT - 54)
	bar2.Size = UDim2.fromOffset(WIDTH - 40, 40)
	bar2.Parent = panel
	corner(bar2, 10)

	status = text(
		"Status",
		bar2,
		UDim2.fromOffset(14, 10),
		UDim2.new(1, -28, 0, 20),
		Enum.Font.GothamBold,
		INK.dim
	)
	status.Text = "Pick a tab, fill it in, and press the big button. The result shows here."

	tab.Activated:Connect(function()
		OwnerPanelController.setOpen(not isOpen)
	end)

	gui.Parent = player:WaitForChild("PlayerGui")
	OwnerPanelController.selectTab(currentTab)
end

local function fitToScreen()
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	local view = camera.ViewportSize
	fit.Scale = math.clamp(math.min((view.X - 40) / WIDTH, (view.Y - 80) / HEIGHT), 0.5, 1)
end

function OwnerPanelController.setOpen(open: boolean)
	isOpen = open
	HudController.notePanel("Owner", open)
	if open then
		-- One panel at a time.
		HudController.closeOtherPanels("Owner")
		fitToScreen()
		OwnerPanelController.refresh()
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

local function updateVisibility()
	local owner = player:GetAttribute("IsOwner") == true
	HudController.refreshTabs()
	if not owner and isOpen then
		OwnerPanelController.setOpen(false)
	end
end

--------------------------------------------------------------------------------
-- Lifecycle
--------------------------------------------------------------------------------

function OwnerPanelController.init()
	adminAction = Remotes.get("AdminAction")
	adminReply = Remotes.get("AdminReply")
	build()
end

function OwnerPanelController.start()
	-- Shown only to the owner, and hidden like every tab while a panel is open.
	HudController.registerTab(tab, function(): boolean
		return player:GetAttribute("IsOwner") == true
	end)
	updateVisibility()
	player:GetAttributeChangedSignal("IsOwner"):Connect(updateVisibility)

	adminReply.OnClientEvent:Connect(function(message: string, ok: boolean)
		showStatus(message, ok)
		OwnerPanelController.refresh()
	end)

	HudController.registerPanel("Owner", function(open: boolean)
		if not open and isOpen then
			OwnerPanelController.setOpen(false)
		end
	end)

	task.spawn(function()
		while true do
			task.wait(1)
			if isOpen then
				OwnerPanelController.refresh()
			end
		end
	end)
end

return OwnerPanelController
