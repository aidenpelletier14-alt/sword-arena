--!strict
-- Small things in the world that only your own screen needs:
--   * each time zone's ring of dashes circling slowly,
--   * orbs bobbing gently,
--   * the rainbow zone shimmering through the colours,
--   * visual effects (snowfall, sparkles, flames) on or off, from Settings,
--   * outlines round other players' hitboxes, from Settings.
--
-- None of it changes anything for anyone else. Moving a part here moves it on
-- this screen only; the server's copy stays where it was put.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local SettingsController = require(script.Parent:WaitForChild("SettingsController"))

local player = Players.LocalPlayer

local HITBOX_COLOR = Color3.fromRGB(255, 70, 70)

type Spinner = {
	model: Instance,
	center: Vector3,
	speed: number,
	parts: { BasePart },
	offsets: { CFrame },
}

type Bobber = {
	model: Instance,
	center: Vector3,
	parts: { BasePart },
	phase: number,
}

local WorldController = {}

local spinners: { Spinner } = {}
local bobbers: { Bobber } = {}
type Shimmer = { part: BasePart, hue: number }
local shimmers: { Shimmer } = {}
local turningGradients: { UIGradient } = {}
-- Lava on the parkour, with where each one is in its throb.
local lavaPulses: { { part: BasePart, phase: number } } = {}
-- Soft lights that breathe slowly: the presents at spawn.
local breathers: { { light: PointLight, base: number, phase: number } } = {}
local LAVA_DEEP = Color3.fromRGB(150, 0, 0)
local LAVA_HOT = Color3.fromRGB(255, 40, 34)
local hitboxFolder: Folder
local hitboxes: { [Player]: SelectionBox } = {}

--------------------------------------------------------------------------------
-- Visual effects
--------------------------------------------------------------------------------

-- Anything the server marked as a visual effect follows the setting.
local function applyEffect(instance: Instance)
	if instance:GetAttribute("VisualEffect") ~= true then
		return
	end
	local on = SettingsController.get("effects") == true
	if instance:IsA("ParticleEmitter") then
		instance.Enabled = on
	elseif instance:IsA("Trail") then
		instance.Enabled = on
	elseif instance:IsA("Beam") then
		instance.Enabled = on
	end
end

function WorldController.applyEffects()
	for _, descendant in workspace:GetDescendants() do
		applyEffect(descendant)
	end
end

--------------------------------------------------------------------------------
-- Spinning rings and bobbing orbs
--------------------------------------------------------------------------------

local function track(instance: Instance)
	if instance:IsA("PointLight") then
		local base = instance:GetAttribute("GlowPulse")
		if typeof(base) == "number" then
			table.insert(
				breathers,
				{ light = instance, base = base, phase = math.random() * math.pi * 2 }
			)
		end
	end
	if instance:IsA("BasePart") then
		local hue = instance:GetAttribute("RainbowHue")
		if typeof(hue) == "number" then
			table.insert(shimmers, { part = instance, hue = hue })
		end
		local phase = instance:GetAttribute("LavaPulse")
		if typeof(phase) == "number" then
			table.insert(lavaPulses, { part = instance, phase = phase })
		end
	elseif instance:IsA("UIGradient") and instance:GetAttribute("RainbowShift") == true then
		table.insert(turningGradients, instance)
	end

	if instance.Name == "Spinner" then
		local center = instance:GetAttribute("SpinCenter")
		local speed = instance:GetAttribute("SpinSpeed")
		if typeof(center) ~= "Vector3" then
			return
		end
		local spinner: Spinner = {
			model = instance,
			center = center,
			speed = if typeof(speed) == "number" then speed else 0.5,
			parts = {},
			offsets = {},
		}
		local pivot = CFrame.new(center)
		for _, child in instance:GetChildren() do
			if child:IsA("BasePart") then
				table.insert(spinner.parts, child)
				table.insert(spinner.offsets, pivot:ToObjectSpace(child.CFrame))
			end
		end
		table.insert(spinners, spinner)
	end

	local bob = instance:GetAttribute("BobCenter")
	if typeof(bob) == "Vector3" then
		local bobber: Bobber =
			{ model = instance, center = bob, parts = {}, phase = math.random() * 6 }
		for _, child in instance:GetChildren() do
			if child:IsA("BasePart") then
				table.insert(bobber.parts, child)
			end
		end
		table.insert(bobbers, bobber)
	end
end

-- Moves everything for this frame. Exposed for the smoke test.
function WorldController.step(now: number)
	for index = #breathers, 1, -1 do
		local breather = breathers[index]
		if breather.light.Parent == nil then
			table.remove(breathers, index)
		else
			breather.light.Brightness = breather.base
				* (0.7 + 0.3 * math.sin(now * 1.4 + breather.phase))
		end
	end

	-- Kill blocks throb between dark red and bright red, and their glow with them.
	for index = #lavaPulses, 1, -1 do
		local pulse = lavaPulses[index]
		if pulse.part.Parent == nil then
			table.remove(lavaPulses, index)
		else
			local heat = (math.sin(now * 4 + pulse.phase) + 1) / 2
			pulse.part.Color = LAVA_DEEP:Lerp(LAVA_HOT, heat)
			local glow = pulse.part:FindFirstChildOfClass("PointLight")
			if glow then
				glow.Brightness = 1.5 + heat * 2
			end
		end
	end
	for index = #shimmers, 1, -1 do
		local shimmer = shimmers[index]
		if shimmer.part.Parent == nil then
			table.remove(shimmers, index)
		else
			shimmer.part.Color = Color3.fromHSV((shimmer.hue + now * 0.25) % 1, 0.9, 1)
		end
	end
	for index = #turningGradients, 1, -1 do
		local gradient = turningGradients[index]
		if gradient.Parent == nil then
			table.remove(turningGradients, index)
		else
			gradient.Rotation = (now * 90) % 360
		end
	end

	for index = #spinners, 1, -1 do
		local spinner = spinners[index]
		if spinner.model.Parent == nil then
			table.remove(spinners, index)
			continue
		end
		local turn = CFrame.new(spinner.center) * CFrame.Angles(0, now * spinner.speed, 0)
		for i, part in spinner.parts do
			part.CFrame = turn * spinner.offsets[i]
		end
	end

	for index = #bobbers, 1, -1 do
		local bobber = bobbers[index]
		if bobber.model.Parent == nil then
			table.remove(bobbers, index)
			continue
		end
		local lift = math.sin(now * 2 + bobber.phase) * 0.35
		local at = CFrame.new(bobber.center + Vector3.new(0, lift, 0))
		for _, part in bobber.parts do
			part.CFrame = at
		end
	end
end

--------------------------------------------------------------------------------
-- Hitboxes
--------------------------------------------------------------------------------

-- An outline round each other player's character: the box a sword has to
-- reach to hit them.
function WorldController.refreshHitboxes()
	local on = SettingsController.get("hitboxes") == true
	for other, box in hitboxes do
		if not on or other.Parent == nil or box.Adornee ~= other.Character then
			box:Destroy()
			hitboxes[other] = nil
		end
	end
	if not on then
		return
	end
	for _, other in Players:GetPlayers() do
		local character = other.Character
		if other ~= player and character and not hitboxes[other] then
			local box = Instance.new("SelectionBox")
			box.Name = other.Name
			box.Adornee = character
			box.Color3 = HITBOX_COLOR
			box.LineThickness = 0.04
			box.SurfaceColor3 = HITBOX_COLOR
			box.SurfaceTransparency = 0.88
			box.Parent = hitboxFolder
			hitboxes[other] = box
		end
	end
end

function WorldController.hitboxCount(): number
	local n = 0
	for _ in hitboxes do
		n += 1
	end
	return n
end

--------------------------------------------------------------------------------
-- Lifecycle
--------------------------------------------------------------------------------

function WorldController.init()
	hitboxFolder = Instance.new("Folder")
	hitboxFolder.Name = "Hitboxes"
	hitboxFolder.Parent = player:WaitForChild("PlayerGui")
end

function WorldController.start()
	for _, descendant in workspace:GetDescendants() do
		track(descendant)
	end
	workspace.DescendantAdded:Connect(function(descendant)
		applyEffect(descendant)
		-- A zone or orb arrives as a model whose parts follow it in; wait a
		-- moment so they are all there.
		if descendant.Name == "Spinner" or descendant:GetAttribute("BobCenter") ~= nil then
			task.delay(0.2, track, descendant)
		elseif
			descendant:GetAttribute("RainbowHue") ~= nil
			or descendant:GetAttribute("RainbowShift") ~= nil
			or descendant:GetAttribute("LavaPulse") ~= nil
		then
			track(descendant)
		end
	end)

	SettingsController.onChanged(function(key: string)
		if key == "effects" then
			WorldController.applyEffects()
		elseif key == "hitboxes" then
			WorldController.refreshHitboxes()
		end
	end)
	WorldController.applyEffects()

	RunService.Heartbeat:Connect(function()
		WorldController.step(os.clock())
	end)

	-- Players come, go and respawn; keep the outlines on the right bodies.
	task.spawn(function()
		while true do
			task.wait(0.5)
			WorldController.refreshHitboxes()
		end
	end)
end

return WorldController
