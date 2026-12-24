--!strict
-- Reads input and plays everything you see and hear when a sword swings: the
-- arm motion, the trail through the air, the sound, sparks and a flash on a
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

-- The swing is animated in code by turning the right shoulder joint, rather
-- than by an uploaded animation. The classic sword animations are R6 assets
-- and play nothing on an R15 avatar -- which is why the sword never moved.
-- Rotating the shoulder works on both rigs and needs no assets.
--
-- This changes Motor6D.C0 on this client only. Every client animates every
-- swing it is told about, so everyone sees it, and the server's copy of the
-- joint is never touched.

type Joint = {
	motor: Motor6D,
	rest: CFrame,
	r15: boolean,
	token: number,
}

type Frame = {
	raise: number,
	twist: number,
	time: number,
	style: Enum.EasingStyle,
	direction: Enum.EasingDirection,
	trail: boolean,
}

local joints: { [Motor6D]: Joint } = {}

-- Keyframes, relative to the normal tool-holding pose. `raise` lifts the arm
-- up and back (positive) or drives it down and forward (negative); `twist`
-- turns it across the body. The trail draws only during the strike.
local SWINGS: { [string]: { Frame } } = {
	Slash = {
		{
			raise = 1.15,
			twist = -0.35,
			time = 0.09,
			style = Enum.EasingStyle.Quad,
			direction = Enum.EasingDirection.Out,
			trail = false,
		},
		{
			raise = -0.95,
			twist = 0.45,
			time = 0.11,
			style = Enum.EasingStyle.Quad,
			direction = Enum.EasingDirection.In,
			trail = true,
		},
		{
			raise = 0,
			twist = 0,
			time = 0.18,
			style = Enum.EasingStyle.Quad,
			direction = Enum.EasingDirection.Out,
			trail = false,
		},
	},
	-- The heavy strike: a big overhead wind-up and a chop straight down.
	Lunge = {
		{
			raise = 1.7,
			twist = 0,
			time = 0.14,
			style = Enum.EasingStyle.Quad,
			direction = Enum.EasingDirection.Out,
			trail = false,
		},
		{
			raise = -1.15,
			twist = 0.1,
			time = 0.12,
			style = Enum.EasingStyle.Quad,
			direction = Enum.EasingDirection.In,
			trail = true,
		},
		{
			raise = -1.15,
			twist = 0.1,
			time = 0.06,
			style = Enum.EasingStyle.Linear,
			direction = Enum.EasingDirection.Out,
			trail = false,
		},
		{
			raise = 0,
			twist = 0,
			time = 0.22,
			style = Enum.EasingStyle.Quad,
			direction = Enum.EasingDirection.Out,
			trail = false,
		},
	},
}

local function jointFor(character: Model): Joint?
	local motor: Motor6D? = nil
	local r15 = false

	local arm = character:FindFirstChild("RightUpperArm")
	local shoulder = if arm then arm:FindFirstChild("RightShoulder") else nil
	if shoulder and shoulder:IsA("Motor6D") then
		motor = shoulder
		r15 = true
	else
		local torso = character:FindFirstChild("Torso")
		local classic = if torso then torso:FindFirstChild("Right Shoulder") else nil
		if classic and classic:IsA("Motor6D") then
			motor = classic
		end
	end

	if not motor then
		return nil
	end

	local existing = joints[motor]
	if existing then
		return existing
	end

	local joint: Joint = { motor = motor, rest = motor.C0, r15 = r15, token = 0 }
	joints[motor] = joint
	motor.Destroying:Once(function()
		joints[motor] = nil
	end)
	return joint
end

-- The two rigs orient their shoulder joints differently. On R15 the joint's
-- X axis points to the character's right; on R6 that role is played by the
-- joint's Z axis.
local function pose(joint: Joint, raise: number, twist: number): CFrame
	if joint.r15 then
		return joint.rest * CFrame.Angles(raise, twist, 0)
	end
	return joint.rest * CFrame.Angles(0, twist, raise)
end

local function swordParts(character: Model): (BasePart?, Trail?)
	local tool = character:FindFirstChild("Sword")
	local handle = if tool then tool:FindFirstChild("Handle") else nil
	if not handle or not handle:IsA("BasePart") then
		return nil, nil
	end
	local trail = handle:FindFirstChild("SwingTrail")
	return handle, if trail and trail:IsA("Trail") then trail else nil
end

local function playSwing(character: Model, kind: SwingKind)
	local handle, trail = swordParts(character)

	if handle then
		local sound = handle:FindFirstChild(if kind == "Lunge" then "LungeSound" else "SlashSound")
		if sound and sound:IsA("Sound") then
			sound:Play()
		end
	end

	local joint = jointFor(character)
	if not joint then
		return
	end

	-- A new swing takes over from wherever the last one had got to.
	joint.token += 1
	local token = joint.token
	local frames = SWINGS[kind] or SWINGS.Slash

	task.spawn(function()
		for _, frame in frames do
			if joint.token ~= token or joint.motor.Parent == nil then
				return
			end
			if trail then
				trail.Enabled = frame.trail
			end
			TweenService:Create(
				joint.motor,
				TweenInfo.new(frame.time, frame.style, frame.direction),
				{ C0 = pose(joint, frame.raise, frame.twist) }
			):Play()
			task.wait(frame.time)
		end
		if trail and joint.token == token then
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
	burst:Emit(18)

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

local function onActivated()
	local now = os.clock()
	local kind: SwingKind = if now - lastActivation <= DOUBLE_CLICK_WINDOW then "Lunge" else "Slash"
	lastActivation = now

	-- Mirror the server's cooldowns, so the swing drawn now is one it will
	-- accept. Drawn straight away rather than waiting for the server to echo
	-- it back, which made every swing feel late.
	local stats = equippedStats()
	if kind == "Lunge" then
		if now - lastLunge < stats.lungeCooldown + COOLDOWN_MARGIN then
			return
		end
		lastLunge = now
		lastSlash = now
	else
		if now - lastSlash < stats.slashCooldown + COOLDOWN_MARGIN then
			return
		end
		lastSlash = now
	end

	local character = player.Character
	if character then
		playSwing(character, kind)
	end
	requestSwing:FireServer(kind)
end

local function bindTool(tool: Tool)
	if tool.Name ~= "Sword" then
		return
	end
	tool.Activated:Connect(onActivated)
end

local function watchContainer(container: Instance)
	container.ChildAdded:Connect(function(child)
		if child:IsA("Tool") then
			bindTool(child)
		end
	end)

	for _, child in container:GetChildren() do
		if child:IsA("Tool") then
			bindTool(child)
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
end

return SwordController
