--!strict
-- The bank on the plaza: a little stone building with columns, a vault door
-- at the back and a counter you walk up to. Using its prompt opens the bank
-- panel; the panel asks to deposit or withdraw.
--
-- Carried time is lost to whoever kills you; banked time is safe. So the bank
-- only works if you are standing at it: on the plaza, alive, within reach of
-- the counter. Every request is checked here. The client says only "deposit"
-- or "withdraw" and how much (a number, or "all"), and the amount is clamped
-- to what the player really has.

local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local Character = require(Shared:WaitForChild("Util"):WaitForChild("Character"))
local Format = require(Shared:WaitForChild("Util"):WaitForChild("Format"))

local ArenaService = require(script.Parent:WaitForChild("ArenaService"))
local TimeService = require(script.Parent:WaitForChild("TimeService"))

local BANK = Config.BANK

local STONE = Color3.fromRGB(198, 192, 184)
local STONE_DARK = Color3.fromRGB(164, 158, 150)
local BRICK = Color3.fromRGB(128, 48, 42)
local GOLD = Color3.fromRGB(196, 156, 72)
local IRON = Color3.fromRGB(70, 74, 82)
local WOOD = Color3.fromRGB(92, 62, 40)
local SNOW = Color3.fromRGB(240, 244, 250)
local PINE = Color3.fromRGB(40, 92, 58)
local BERRY = Color3.fromRGB(176, 28, 36)
local CARPET = Color3.fromRGB(150, 30, 40)

local BankService = {}

local bankOpen: RemoteEvent
local requestBank: RemoteEvent
local bankReply: RemoteEvent

-- Where the counter is, for the distance check. Set once the bank is built.
local counterPosition: Vector3? = nil
local lastRequest: { [Player]: number } = {}

--------------------------------------------------------------------------------
-- The building
--------------------------------------------------------------------------------

-- Everything is placed in the bank's own frame: origin on the floor in the
-- middle of the building, -Z out of the front toward the spawn. The building
-- is symmetric left to right.
local function part(
	name: string,
	size: Vector3,
	frame: CFrame,
	color: Color3,
	material: Enum.Material,
	parent: Instance
): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.Size = size
	p.CFrame = frame
	p.Color = color
	p.Material = material
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

local function ball(
	name: string,
	diameter: number,
	at: Vector3,
	color: Color3,
	parent: Instance
): Part
	local p = part(
		name,
		Vector3.new(diameter, diameter, diameter),
		CFrame.new(at),
		color,
		Enum.Material.SmoothPlastic,
		parent
	)
	p.Shape = Enum.PartType.Ball
	p.CanCollide = false
	return p
end

-- A cylinder whose round faces point along `axis` of `frame`: "Y" stands it
-- up, "Z" faces it toward the front.
local function cylinder(
	name: string,
	length: number,
	diameter: number,
	frame: CFrame,
	axis: "Y" | "Z",
	color: Color3,
	material: Enum.Material,
	parent: Instance
): Part
	-- A Roblox cylinder runs along its own X.
	local turn = if axis == "Y"
		then CFrame.Angles(0, 0, math.pi / 2)
		else CFrame.Angles(0, math.pi / 2, 0)
	local p =
		part(name, Vector3.new(length, diameter, diameter), frame * turn, color, material, parent)
	p.Shape = Enum.PartType.Cylinder
	return p
end

local function sign(board: Part, words: string)
	local gui = Instance.new("SurfaceGui")
	gui.Name = "Sign"
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 40
	gui.LightInfluence = 1
	gui.Parent = board

	local label = Instance.new("TextLabel")
	label.Name = "Text"
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.Font = Enum.Font.Garamond
	label.TextScaled = true
	label.TextColor3 = GOLD
	label.Text = words
	label.Parent = gui

	local stroke = Instance.new("UIStroke")
	stroke.Color = Color3.fromRGB(60, 34, 14)
	stroke.Thickness = 2
	stroke.Parent = label
end

local function buildBank(base: CFrame, parent: Instance): Model
	local model = Instance.new("Model")
	model.Name = "Bank"

	local function at(x: number, y: number, z: number): CFrame
		return base * CFrame.new(x, y, z)
	end

	-- Plinth and a step up to the door.
	part("Plinth", Vector3.new(13.4, 1, 9.4), at(0, 0.5, 0), STONE_DARK, Enum.Material.Slate, model)
	part(
		"Step",
		Vector3.new(8, 0.5, 1.6),
		at(0, 0.25, -5.5),
		STONE_DARK,
		Enum.Material.Slate,
		model
	)
	local floorTop = 1

	-- Brick walls on three sides; the front is open between the columns.
	local wallHeight = 8.6
	part(
		"BackWall",
		Vector3.new(13, wallHeight, 1),
		at(0, floorTop + wallHeight / 2, 4),
		BRICK,
		Enum.Material.Brick,
		model
	)
	for _, side in { -1, 1 } do
		part(
			"SideWall",
			Vector3.new(1, wallHeight, 7.5),
			at(side * 6, floorTop + wallHeight / 2, 0.25),
			BRICK,
			Enum.Material.Brick,
			model
		)
	end

	-- Four columns across the front, a wider gap in the middle to walk in.
	for _, x in { -5, -2.6, 2.6, 5 } do
		cylinder(
			"Column",
			wallHeight - 0.8,
			1.1,
			at(x, floorTop + wallHeight / 2, -3.9),
			"Y",
			STONE,
			Enum.Material.Marble,
			model
		)
		part(
			"ColumnBase",
			Vector3.new(1.6, 0.4, 1.6),
			at(x, floorTop + 0.2, -3.9),
			STONE,
			Enum.Material.Marble,
			model
		)
		part(
			"ColumnCap",
			Vector3.new(1.6, 0.4, 1.6),
			at(x, floorTop + wallHeight - 0.2, -3.9),
			STONE,
			Enum.Material.Marble,
			model
		)
	end

	-- The beam over the columns, with the sign on its face.
	local beamY = floorTop + wallHeight + 0.7
	part("Beam", Vector3.new(13.6, 1.4, 9.6), at(0, beamY, 0), STONE, Enum.Material.Marble, model)
	local board = part(
		"SignBoard",
		Vector3.new(7, 1.1, 0.2),
		at(0, beamY, -4.85),
		BRICK,
		Enum.Material.SmoothPlastic,
		model
	)
	board.CanCollide = false
	sign(board, "BANK")

	-- A triangular pediment, two wedges meeting at the ridge, snow on both
	-- slopes. A wedge is full height at its back (+Z) and runs down to an
	-- edge at its front, so each is turned to put its tall side in the middle.
	local roofBase = beamY + 0.7
	local rise, halfSpan, depth = 3, 7, 9.8
	local slope = math.atan2(rise, halfSpan)
	local slopeLength = math.sqrt(rise * rise + halfSpan * halfSpan)
	for _, side in { -1, 1 } do
		local wedge = Instance.new("WedgePart")
		wedge.Name = "Pediment"
		wedge.Anchored = true
		wedge.Size = Vector3.new(depth, rise, halfSpan)
		wedge.CFrame = at(side * halfSpan / 2, roofBase + rise / 2, 0)
			* CFrame.Angles(0, -side * math.pi / 2, 0)
		wedge.Color = STONE
		wedge.Material = Enum.Material.Marble
		wedge.Parent = model

		-- Snow lying on the slope, nudged out along its normal.
		local middle = Vector3.new(side * halfSpan / 2, roofBase + rise / 2, 0)
		local normal = Vector3.new(side * math.sin(slope), math.cos(slope), 0)
		local snow = part(
			"RoofSnow",
			Vector3.new(slopeLength + 0.4, 0.4, depth + 0.6),
			base * (CFrame.new(middle + normal * 0.2) * CFrame.Angles(0, 0, -side * slope)),
			SNOW,
			Enum.Material.Snow,
			model
		)
		snow.CanCollide = false
	end
	local ridgeSnow = part(
		"RidgeSnow",
		Vector3.new(0.9, 0.5, depth + 0.6),
		at(0, roofBase + rise + 0.1, 0),
		SNOW,
		Enum.Material.Snow,
		model
	)
	ridgeSnow.CanCollide = false

	-- A wreath on the pediment, with a red bow.
	local wreathCenter = base * Vector3.new(0, roofBase + 1.25, -depth / 2 - 0.25)
	local right = base.RightVector
	local up = base.UpVector
	for index = 1, 12 do
		local a = (index / 12) * math.pi * 2
		ball(
			"Wreath",
			0.6,
			wreathCenter + right * math.cos(a) * 0.8 + up * math.sin(a) * 0.8,
			PINE,
			model
		)
	end
	for index, a in { 0.5, 2.3, 4.1 } do
		ball(
			`Berry{index}`,
			0.28,
			wreathCenter + right * math.cos(a) * 0.85 + up * math.sin(a) * 0.85,
			BERRY,
			model
		)
	end
	local bow = part(
		"Bow",
		Vector3.new(0.9, 0.45, 0.25),
		CFrame.new(wreathCenter - up * 0.85) * base.Rotation,
		BERRY,
		Enum.Material.SmoothPlastic,
		model
	)
	bow.CanCollide = false

	-- The vault door on the back wall: gold rim, iron door, a hub and three
	-- spokes, bolts round the edge.
	local vaultY = floorTop + 4.4
	local wallFace = 3.5
	cylinder(
		"VaultRim",
		0.3,
		6.2,
		at(0, vaultY, wallFace - 0.15),
		"Z",
		GOLD,
		Enum.Material.Metal,
		model
	).CanCollide =
		false
	cylinder(
		"VaultDoor",
		0.5,
		5.6,
		at(0, vaultY, wallFace - 0.35),
		"Z",
		IRON,
		Enum.Material.DiamondPlate,
		model
	).CanCollide =
		false
	cylinder(
		"VaultHub",
		0.9,
		1.3,
		at(0, vaultY, wallFace - 0.7),
		"Z",
		GOLD,
		Enum.Material.Metal,
		model
	).CanCollide =
		false
	for index = 0, 2 do
		local spoke = part(
			"VaultSpoke",
			Vector3.new(3.4, 0.28, 0.28),
			at(0, vaultY, wallFace - 0.75) * CFrame.Angles(0, 0, index * math.pi / 3),
			GOLD,
			Enum.Material.Metal,
			model
		)
		spoke.CanCollide = false
	end
	for index = 1, 8 do
		local a = (index / 8) * math.pi * 2
		local bolt = ball(
			"VaultBolt",
			0.35,
			(at(math.cos(a) * 2.45, vaultY + math.sin(a) * 2.45, wallFace - 0.65)).Position,
			GOLD,
			model
		)
		bolt.Material = Enum.Material.Metal
	end

	-- A red carpet in, and the counter you walk up to.
	local carpet = part(
		"Carpet",
		Vector3.new(3, 0.06, 5.6),
		at(0, floorTop + 0.03, -1.4),
		CARPET,
		Enum.Material.Fabric,
		model
	)
	carpet.CanCollide = false
	part(
		"Counter",
		Vector3.new(7, 3, 1.3),
		at(0, floorTop + 1.5, 0.6),
		WOOD,
		Enum.Material.Wood,
		model
	)
	part(
		"CounterTop",
		Vector3.new(7.6, 0.3, 1.8),
		at(0, floorTop + 3.15, 0.6),
		STONE,
		Enum.Material.Marble,
		model
	)
	-- A brass bell on the counter.
	local bell = ball("Bell", 0.6, (at(2.4, floorTop + 3.55, 0.5)).Position, GOLD, model)
	bell.Material = Enum.Material.Metal

	-- The prompt hangs from an invisible anchor at the front of the counter.
	local anchor = part(
		"BankCounter",
		Vector3.new(1, 1, 1),
		at(0, floorTop + 2.5, -0.4),
		STONE,
		Enum.Material.SmoothPlastic,
		model
	)
	anchor.Transparency = 1
	anchor.CanCollide = false
	anchor.CanQuery = false

	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "BankPrompt"
	prompt.ActionText = "Open Bank"
	prompt.ObjectText = "Bank"
	prompt.KeyboardKeyCode = Enum.KeyCode.E
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = 10
	prompt.RequiresLineOfSight = false
	prompt:SetAttribute("BankPrompt", true)
	prompt.Parent = anchor

	model.Parent = parent
	counterPosition = anchor.CFrame.Position
	return model
end

--------------------------------------------------------------------------------
-- Requests
--------------------------------------------------------------------------------

-- Standing at the bank: alive, on the plaza, within reach of the counter.
function BankService.isAtBank(player: Player): boolean
	local at = counterPosition
	local rig = Character.rig(player.Character)
	if not at or not rig or not Character.isAlive(player.Character) then
		return false
	end
	local position = rig.root.Position
	return (position - at).Magnitude <= BANK.RANGE and ArenaService.isSafe(position)
end

local function reply(player: Player, message: string, ok: boolean)
	bankReply:FireClient(player, message, ok)
end

-- Returns the message to show and whether time moved. Exposed so the smoke
-- test can call it directly.
function BankService.handle(
	player: Player,
	rawAction: unknown,
	rawAmount: unknown
): (string, boolean)
	if rawAction ~= "deposit" and rawAction ~= "withdraw" then
		return "Unknown bank action.", false
	end
	local depositing = rawAction == "deposit"

	if TimeService.isLoading(player) then
		return "Your save is still loading. Try again in a moment.", false
	end
	if not BankService.isAtBank(player) then
		return "Walk up to the bank counter to use it.", false
	end

	local available =
		math.floor(if depositing then TimeService.totalFor(player) else TimeService.bankFor(player))

	local amount: number
	if rawAmount == "all" then
		amount = available
	elseif
		typeof(rawAmount) == "number"
		and rawAmount == rawAmount -- not NaN
		and rawAmount >= 1
		and rawAmount <= BANK.MAX_AMOUNT
	then
		amount = math.floor(rawAmount)
	else
		return "Type how much time to move.", false
	end

	if amount <= 0 then
		return if depositing then "You have no time on you to deposit." else "Your bank is empty.",
			false
	end
	if amount > available then
		if depositing then
			return `You only have {Format.commas(available)} time on you.`, false
		end
		return `You only have {Format.commas(available)} time in the bank.`, false
	end

	if depositing then
		if TimeService.deposit(player, amount) then
			return `Deposited {Format.commas(amount)} time. It's safe in the bank.`, true
		end
	elseif TimeService.withdraw(player, amount) then
		return `Withdrew {Format.commas(amount)} time. Careful: you lose it if you die!`, true
	end
	return "That didn't go through. Try again.", false
end

local function onRequest(player: Player, rawAction: unknown, rawAmount: unknown)
	-- A spammed button is dropped, not answered.
	local now = os.clock()
	local last = lastRequest[player]
	if last and now - last < BANK.MIN_REQUEST_GAP then
		return
	end
	lastRequest[player] = now

	local message, ok = BankService.handle(player, rawAction, rawAmount)
	reply(player, message, ok)
end

--------------------------------------------------------------------------------
-- Lifecycle
--------------------------------------------------------------------------------

function BankService.init()
	bankOpen = Remotes.get("BankOpen")
	requestBank = Remotes.get("RequestBank")
	bankReply = Remotes.get("BankReply")
end

function BankService.start()
	local folder = ArenaService.arenaFolder()
	if folder then
		buildBank(ArenaService.bankCFrame(), folder)
	else
		warn("[SwordArena] no Arena folder; skipping the bank")
	end

	requestBank.OnServerEvent:Connect(onRequest)

	ProximityPromptService.PromptTriggered:Connect(function(prompt, player)
		if prompt:GetAttribute("BankPrompt") == true and BankService.isAtBank(player) then
			bankOpen:FireClient(player)
		end
	end)

	Players.PlayerRemoving:Connect(function(player)
		lastRequest[player] = nil
	end)
end

return BankService
