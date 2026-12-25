--!strict
-- Reads input and plays everything you see and hear when a sword swings: the
-- swing itself, the trail through the air, the sound, sparks and a flash on a
-- hit, and a camera kick when your own swing connects.
--
-- None of it has authority. The server decides whether a swing lands; this
-- only draws it. An exploiter editing this file changes their own screen.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local Types = require(Shared:WaitForChild("Types"))
local Area = require(Shared:WaitForChild("Util"):WaitForChild("Area"))

local SettingsController = require(script.Parent:WaitForChild("SettingsController"))

type SwordStats = Config.SwordStats
type SwingKind = Types.SwingKind

local player = Players.LocalPlayer

-- Two clicks inside this window count as a heavy strike.
local DOUBLE_CLICK_WINDOW = 0.3
-- A hair longer than the server's cooldowns, so a swing drawn here is one the
-- server will accept even with some network jitter.
local COOLDOWN_MARGIN = 0.03

local SwordController = {}

local requestSwing: RemoteEvent
local swingEffect: RemoteEvent
local hitConfirm: RemoteEvent
local hitSpark: RemoteEvent
-- Whether we stand on the plaza right now, where swings do nothing, so the
-- auto clicker rests there. Worked out here, not waited for from the server.
local function onPlaza(): boolean
	local character = player.Character
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	if not root or not root:IsA("BasePart") then
		return true
	end
	return Area.isSafe(root.Position)
end

local byId: { [string]: SwordStats } = {}
for _, stats in Config.SWORDS do
	byId[stats.id] = stats
end

local lastActivation = 0
local lastSlash = 0
local lastLunge = 0

--------------------------------------------------------------------------------
-- The swing motion
--------------------------------------------------------------------------------

-- The swing moves the sword itself, by animating Tool.Grip -- the offset of
-- the sword from the hand. That is how the classic Roblox sword did it, and it
-- works on any avatar: it does not depend on the body's joints, which differ
-- between R6, R15 and Roblox's newer joint system. (An earlier version turned
-- the shoulder joint instead, and on avatars without the joint it looked for,
-- the sword simply never moved.)
--
-- Every client animates every swing it is told about, so everyone sees it.
-- What it moves is the RightGrip weld that holds the sword in the hand: its
-- C1 is the grip. Changing Tool.Grip alone only moved the sword on your own
-- screen -- on everyone else's, the weld holding your sword did not follow,
-- so your friends saw you swing a sword that never moved. Tool.Grip is the
-- fallback for a sword that has no weld yet.

type Frame = {
	-- How far the blade is turned from upright: negative swings it back over
	-- the shoulder, positive forward and down.
	aim: number,
	-- A sideways tilt, so a slash cuts on a slight diagonal.
	roll: number,
	time: number,
	style: Enum.EasingStyle,
	direction: Enum.EasingDirection,
	-- The trail draws only during the strike.
	trail: boolean,
}

-- Straight swings, like the classic Roblox sword: the blade only ever tips
-- forward in one plane -- no wind-up behind the shoulder, no sideways tilt.
-- aim = pi/2 is the blade pointing straight out in front.
SwordController.SWINGS = {
	-- A quick chop forward and back.
	Slash = {
		{
			aim = math.pi / 2,
			roll = 0,
			time = 0.09,
			style = Enum.EasingStyle.Quad,
			direction = Enum.EasingDirection.Out,
			trail = true,
		},
		{
			aim = math.pi / 2,
			roll = 0,
			time = 0.05,
			style = Enum.EasingStyle.Linear,
			direction = Enum.EasingDirection.Out,
			trail = false,
		},
		{
			aim = 0,
			roll = 0,
			time = 0.14,
			style = Enum.EasingStyle.Quad,
			direction = Enum.EasingDirection.In,
			trail = false,
		},
	},
	-- The heavy strike: the classic lunge pose, blade thrust straight out and
	-- held there for a moment.
	Lunge = {
		{
			aim = math.pi / 2,
			roll = 0,
			time = 0.08,
			style = Enum.EasingStyle.Quad,
			direction = Enum.EasingDirection.Out,
			trail = true,
		},
		{
			aim = math.pi / 2,
			roll = 0,
			time = 0.32,
			style = Enum.EasingStyle.Linear,
			direction = Enum.EasingDirection.Out,
			trail = false,
		},
		{
			aim = 0,
			roll = 0,
			time = 0.16,
			style = Enum.EasingStyle.Quad,
			direction = Enum.EasingDirection.In,
			trail = false,
		},
	},
} :: { [string]: { Frame } }

-- The grip for a pose, relative to the sword's resting grip. Turning the grip
-- about the hand's X axis tips the blade forward or back; about Z, sideways.
function SwordController.gripFor(rest: CFrame, aim: number, roll: number): CFrame
	return rest * CFrame.Angles(aim, 0, 0) * CFrame.Angles(0, 0, roll)
end

-- Each sword's grip at rest, captured the first time it swings, and a counter
-- so a new swing can take over from one still playing.
local restGrips: { [Tool]: CFrame } = {}
local swingTokens: { [Tool]: number } = {}

-- The weld holding `handle` in the character's hand, if it has one.
function SwordController.gripWeldFor(character: Model, handle: Instance): JointInstance?
	for _, descendant in character:GetDescendants() do
		if
			descendant.Name == "RightGrip"
			and descendant:IsA("JointInstance")
			and descendant.Part1 == handle
		then
			return descendant
		end
	end
	return nil
end

local function playSwing(character: Model, kind: SwingKind)
	local tool = character:FindFirstChild("Sword")
	if not tool or not tool:IsA("Tool") then
		return
	end

	local handle = tool:FindFirstChild("Handle")
	local weld: JointInstance? = if handle
		then SwordController.gripWeldFor(character, handle)
		else nil
	local trail: Trail? = nil
	if handle then
		local sound = handle:FindFirstChild(if kind == "Lunge" then "LungeSound" else "SlashSound")
		if sound and sound:IsA("Sound") then
			sound:Play()
		end
		local found = handle:FindFirstChild("SwingTrail")
		-- Trails are a visual effect, and can be turned off in Settings.
		if found and found:IsA("Trail") and SettingsController.get("effects") then
			trail = found
		end
	end

	local rest = restGrips[tool]
	if not rest then
		rest = tool.Grip
		restGrips[tool] = rest
		tool.Destroying:Once(function()
			restGrips[tool] = nil
			swingTokens[tool] = nil
		end)
	end

	local token = (swingTokens[tool] or 0) + 1
	swingTokens[tool] = token
	local frames = SwordController.SWINGS[kind] or SwordController.SWINGS.Slash
	local restGrip: CFrame = rest

	task.spawn(function()
		for _, frame in frames do
			if swingTokens[tool] ~= token or tool.Parent == nil then
				return
			end
			if trail then
				trail.Enabled = frame.trail
			end
			local grip = SwordController.gripFor(restGrip, frame.aim, frame.roll)
			local info = TweenInfo.new(frame.time, frame.style, frame.direction)
			if weld and weld.Parent then
				TweenService:Create(weld, info, { C1 = grip }):Play()
			else
				TweenService:Create(tool, info, { Grip = grip }):Play()
			end
			task.wait(frame.time)
		end
		if trail and swingTokens[tool] == token then
			trail.Enabled = false
		end
	end)
end

--------------------------------------------------------------------------------
-- Hit feedback
--------------------------------------------------------------------------------

local function sparksAt(character: Model, color: Color3)
	local root = character:FindFirstChild("HumanoidRootPart")
	if not root or not root:IsA("BasePart") then
		return
	end

	-- The flash always shows; the burst of sparks is a visual effect.
	local showSparks = SettingsController.get("effects") == true

	local anchor = Instance.new("Part")
	anchor.Name = "HitSpark"
	anchor.Size = Vector3.new(0.4, 0.4, 0.4)
	anchor.CFrame = root.CFrame
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.CanQuery = false
	anchor.CanTouch = false
	anchor.Transparency = 1
	anchor.Parent = workspace

	local burst = Instance.new("ParticleEmitter")
	burst.Rate = 0
	burst.Speed = NumberRange.new(12, 22)
	burst.Lifetime = NumberRange.new(0.18, 0.36)
	burst.SpreadAngle = Vector2.new(180, 180)
	burst.Drag = 8
	burst.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.32),
		NumberSequenceKeypoint.new(1, 0),
	})
	burst.Color = ColorSequence.new(color)
	burst.LightEmission = 1
	burst.Parent = anchor
	if showSparks then
		burst:Emit(18)
	end

	-- A quick white flash over the victim, so a hit reads even mid-crowd.
	local flash = Instance.new("Highlight")
	flash.FillColor = Color3.new(1, 1, 1)
	flash.FillTransparency = 0.45
	flash.OutlineTransparency = 1
	flash.DepthMode = Enum.HighlightDepthMode.Occluded
	flash.Parent = character

	task.delay(0.12, function()
		flash:Destroy()
	end)
	task.delay(0.6, function()
		anchor:Destroy()
	end)
end

-- A short, cheap camera kick so landing a hit feels like it connected.
local function shakeCamera(strength: number)
	local humanoid = if player.Character
		then player.Character:FindFirstChildOfClass("Humanoid")
		else nil
	if not humanoid then
		return
	end

	local original = humanoid.CameraOffset
	humanoid.CameraOffset = original
		+ Vector3.new((math.random() - 0.5) * strength, (math.random() - 0.5) * strength, 0)
	TweenService:Create(
		humanoid,
		TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ CameraOffset = original }
	):Play()
end

--------------------------------------------------------------------------------
-- Input
--------------------------------------------------------------------------------

local function equippedStats(): SwordStats
	local character = player.Character
	local tool = if character then character:FindFirstChild("Sword") else nil
	local id = if tool then tool:GetAttribute("SwordId") else nil
	return (if typeof(id) == "string" then byId[id] else nil) or byId[Config.DEFAULT_SWORD]
end

-- Swings if the sword's cooldown allows, drawing it straight away and asking
-- the server. Returns whether it swung.
local function trySwing(kind: SwingKind): boolean
	local now = os.clock()

	-- Mirror the server's cooldowns, so the swing drawn now is one it will
	-- accept. Drawn straight away rather than waiting for the server to echo
	-- it back, which made every swing feel late.
	local stats = equippedStats()
	if kind == "Lunge" then
		if now - lastLunge < stats.lungeCooldown + COOLDOWN_MARGIN then
			return false
		end
		lastLunge = now
		lastSlash = now
	else
		if now - lastSlash < stats.slashCooldown + COOLDOWN_MARGIN then
			return false
		end
		lastSlash = now
	end

	local character = player.Character
	if character then
		playSwing(character, kind)
	end
	requestSwing:FireServer(kind)
	return true
end

local function onActivated()
	local now = os.clock()
	local kind: SwingKind = if now - lastActivation <= DOUBLE_CLICK_WINDOW then "Lunge" else "Slash"
	lastActivation = now
	trySwing(kind)
end

-- The gap between the two clicks of the auto clicker's double-click: well
-- inside the double-click window, well over the server's smallest gap.
local AUTO_SECOND_CLICK = 0.15

-- Whether both swings are ready again, so a full double-click can go through.
local function bothReady(): boolean
	local stats = equippedStats()
	local now = os.clock()
	return now - lastSlash >= stats.slashCooldown + COOLDOWN_MARGIN
		and now - lastLunge >= stats.lungeCooldown + COOLDOWN_MARGIN
end

-- One go of the auto clicker: exactly what a person's double-click does --
-- a normal click, then a second one straight after, which is the full heavy
-- swing -- and only once both are ready again, so it never spams. Only while
-- the sword is out and off the plaza. Returns whether it swung. Exposed for
-- the smoke test.
function SwordController.autoSwing(): boolean
	if not SettingsController.get("autoClick") or onPlaza() then
		return false
	end
	local character = player.Character
	local tool = if character then character:FindFirstChild("Sword") else nil
	if not tool or not tool:IsA("Tool") or not bothReady() then
		return false
	end
	if not trySwing("Slash") then
		return false
	end
	task.wait(AUTO_SECOND_CLICK)
	trySwing("Lunge")
	return true
end

-- Tools already wired up. A sword passes through two watched containers --
-- the Backpack, then the character when it is equipped -- and used to be
-- wired up in both, so every click fired twice. The second came inside the
-- double-click window, so every click was a heavy strike, and the server
-- took both: a slash and a heavy strike's damage from one click.
local boundTools: { [Tool]: boolean } = {}

function SwordController.bindTool(tool: Tool)
	if tool.Name ~= "Sword" or boundTools[tool] then
		return
	end
	boundTools[tool] = true
	tool.Activated:Connect(onActivated)
	tool.Destroying:Once(function()
		boundTools[tool] = nil
	end)
end

local function watchContainer(container: Instance)
	container.ChildAdded:Connect(function(child)
		if child:IsA("Tool") then
			SwordController.bindTool(child)
		end
	end)

	for _, child in container:GetChildren() do
		if child:IsA("Tool") then
			SwordController.bindTool(child)
		end
	end
end

--------------------------------------------------------------------------------
-- Lifecycle
--------------------------------------------------------------------------------

function SwordController.init()
	requestSwing = Remotes.get("RequestSwing")
	swingEffect = Remotes.get("SwingEffect")
	hitConfirm = Remotes.get("HitConfirm")
	hitSpark = Remotes.get("HitSpark")
end

function SwordController.start()
	swingEffect.OnClientEvent:Connect(function(character: Model, kind: SwingKind)
		-- Our own swing was already drawn the moment we clicked.
		if character == player.Character then
			return
		end
		if character and character.Parent then
			playSwing(character, kind)
		end
	end)

	hitConfirm.OnClientEvent:Connect(function(_target: Model, kind: SwingKind)
		shakeCamera(if kind == "Lunge" then 2.5 else 1.2)
	end)

	hitSpark.OnClientEvent:Connect(function(target: Model, swordId: string)
		if target and target.Parent then
			local stats = byId[swordId] or byId[Config.DEFAULT_SWORD]
			sparksAt(target, stats.trailColor)
		end
	end)

	-- Tools live in the Backpack when stowed and in the character when held,
	-- so both need watching, across every respawn.
	local function onCharacter(character: Model)
		watchContainer(character)

		local backpack = player:WaitForChild("Backpack", 10)
		if backpack then
			watchContainer(backpack)
		end
	end

	player.CharacterAdded:Connect(onCharacter)
	if player.Character then
		onCharacter(player.Character)
	end

	-- The auto clicker: a double-click each time the sword is ready. Two
	-- clicks, then a wait for the heavy strike to recharge, keeps it far
	-- under the click cap; it also never starts a new one sooner than the
	-- cap allows.
	task.spawn(function()
		local minimumGap = 2 / Config.SETTINGS.AUTO_CLICK_MAX_CPS
		while true do
			task.wait(0.1)
			local started = os.clock()
			if SwordController.autoSwing() then
				task.wait(math.max(0, minimumGap - (os.clock() - started)))
			end
		end
	end)
end

return SwordController
