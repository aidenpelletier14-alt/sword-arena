--!strict
-- Reads input and plays swing feedback. This controller has no authority: it
-- asks the server to swing and the server decides what happened. Nothing here
-- applies damage, so an exploiter editing this file changes only their own
-- screen.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local Types = require(Shared:WaitForChild("Types"))

local ASSETS = Config.ASSETS
local player = Players.LocalPlayer

-- Two clicks inside this window count as a lunge, like the classic sword.
local DOUBLE_CLICK_WINDOW = 0.3

local SwordController = {}

local requestSwing: RemoteEvent
local swingEffect: RemoteEvent
local hitConfirm: RemoteEvent

local lastActivation = 0
local trackCache: { [Humanoid]: { [string]: AnimationTrack } } = {}

--------------------------------------------------------------------------------
-- Feedback
--------------------------------------------------------------------------------

-- Animation IDs are optional. If one fails to load (deleted asset, or you have
-- not uploaded your own yet) the swing still happens, just without the pose.
local function trackFor(humanoid: Humanoid, kind: Types.SwingKind): AnimationTrack?
	local animator = humanoid:FindFirstChildOfClass("Animator")
	if not animator then
		return nil
	end

	local perHumanoid = trackCache[humanoid]
	if not perHumanoid then
		perHumanoid = {}
		trackCache[humanoid] = perHumanoid

		humanoid.Destroying:Once(function()
			trackCache[humanoid] = nil
		end)
	end

	local cached = perHumanoid[kind]
	if cached then
		return cached
	end

	local animation = Instance.new("Animation")
	animation.AnimationId = if kind == "Lunge" then ASSETS.ANIM_LUNGE else ASSETS.ANIM_SLASH

	local ok, track = pcall(function()
		return animator:LoadAnimation(animation)
	end)
	animation:Destroy()

	if not ok or not track then
		return nil
	end

	track.Priority = Enum.AnimationPriority.Action
	perHumanoid[kind] = track
	return track
end

local function playSwing(character: Model, kind: Types.SwingKind)
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		local track = trackFor(humanoid, kind)
		if track then
			track:Play(0.1)
		end
	end

	local tool = character:FindFirstChild("Sword")
	local handle = if tool then tool:FindFirstChild("Handle") else nil
	if handle then
		local soundName = if kind == "Lunge" then "LungeSound" else "SlashSound"
		local sound = handle:FindFirstChild(soundName)
		if sound and sound:IsA("Sound") then
			sound:Play()
		end
	end
end

-- A short, cheap camera kick so landing a hit feels like it connected.
local function shakeCamera(strength: number)
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end

	local humanoid = if player.Character
		then player.Character:FindFirstChildOfClass("Humanoid")
		else nil
	if not humanoid then
		return
	end

	local original = humanoid.CameraOffset
	local kick = Vector3.new((math.random() - 0.5) * strength, (math.random() - 0.5) * strength, 0)

	humanoid.CameraOffset = original + kick
	TweenService:Create(
		humanoid,
		TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ CameraOffset = original }
	):Play()
end

--------------------------------------------------------------------------------
-- Input
--------------------------------------------------------------------------------

local function onActivated()
	local now = os.clock()
	local kind: Types.SwingKind = if now - lastActivation <= DOUBLE_CLICK_WINDOW
		then "Lunge"
		else "Slash"
	lastActivation = now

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
end

function SwordController.start()
	swingEffect.OnClientEvent:Connect(function(character: Model, kind: Types.SwingKind)
		if character and character.Parent then
			playSwing(character, kind)
		end
	end)

	hitConfirm.OnClientEvent:Connect(function(_target: Model, kind: Types.SwingKind)
		shakeCamera(if kind == "Lunge" then 2.5 else 1.2)
	end)

	-- Tools live in the Backpack when stowed and in the character when held, so
	-- both containers need watching, across every respawn.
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
