-- Runs SwordArena's real server systems against a Rojo-built place, inside a
-- workspace that mimics Roblox's default Baseplate template. Lune validates
-- every property name and enum against the real Roblox API, which catches the
-- runtime errors a type-checker cannot.
--
-- Usage:
--   rojo build default.project.json -o smoke.rbxl
--   lune run tools/smoke.luau smoke.rbxl          # server systems
--   lune run tools/smoke.luau smoke.rbxl client   # client HUD

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local roblox = require("@lune/roblox")
local taskLib = require("@lune/task")

local Instance = roblox.Instance
local placePath = process.args[1]
local runClient = process.args[2] == "client"

local game = roblox.deserializePlace(fs.readFile(placePath))
local workspace = game:GetService("Workspace")

--------------------------------------------------------------------------------
-- Roblox behaviour Lune does not have
--------------------------------------------------------------------------------

local function signal()
	return {
		Connect = function() return { Disconnect = function() end } end,
		Once = function() return { Disconnect = function() end } end,
	}
end

roblox.implementMethod("Instance", "WaitForChild", function(self, name)
	local child = self:FindFirstChild(name)
	if not child then
		error(`WaitForChild would hang forever: no {name} under {self:GetFullName()}`)
	end
	return child
end)

-- Roblox refuses to destroy Terrain. Lune does not, so mirror the real error.
roblox.implementMethod("Terrain", "Destroy", function()
	error("The Parent property of Terrain is locked, current parent: Workspace, new parent NULL")
end)

roblox.implementMethod("Model", "PivotTo", function(self, target)
	local primary = self.PrimaryPart
	if not primary then
		error("harness: PivotTo needs a PrimaryPart")
	end
	local current = primary.CFrame
	for _, d in self:GetDescendants() do
		if d:IsA("BasePart") then
			d.CFrame = target * current:Inverse() * d.CFrame
		end
	end
end)

roblox.implementMethod("RunService", "IsServer", function() return not runClient end)
roblox.implementMethod("RunService", "IsStudio", function() return true end)
roblox.implementMethod("Players", "GetPlayers", function() return {} end)
roblox.implementMethod("Humanoid", "EquipTool", function() end)
for _, method in { "FireAllClients", "FireClient", "FireServer" } do
	roblox.implementMethod("RemoteEvent", method, function() end)
end
roblox.implementMethod("Instance", "GetAttributeChangedSignal", function() return signal() end)
roblox.implementMethod("TweenService", "Create", function()
	return { Play = function() end, Completed = signal() }
end)

for _, pair in {
	{ "Players", "PlayerAdded" }, { "Players", "PlayerRemoving" },
	{ "RemoteEvent", "OnServerEvent" }, { "RemoteEvent", "OnClientEvent" },
	{ "ProximityPromptService", "PromptTriggered" },
	{ "GuiButton", "Activated" }, { "Tween", "Completed" },
} do
	roblox.implementProperty(pair[1], pair[2], function() return signal() end)
end

if runClient then
	-- LocalPlayer is a real property, so it cannot be shimmed; set it.
	local players = game:GetService("Players")
	local localPlayer = Instance.new("Player")
	local playerGui = Instance.new("PlayerGui")
	playerGui.Parent = localPlayer
	localPlayer.Parent = players
	local ok, err = pcall(function() (players :: any).LocalPlayer = localPlayer end)
	if not ok then
		print("harness: could not set LocalPlayer:", err)
	end
end

-- Make the workspace look like a fresh File > New > Baseplate place.
local function seed(className: string, name: string, size)
	local part = Instance.new(className)
	part.Name = name
	if size then part.Size = size end
	part.Parent = workspace
	return part
end

seed("Part", "Baseplate", roblox.Vector3.new(2048, 16, 2048))
seed("SpawnLocation", "SpawnLocation", roblox.Vector3.new(12, 1, 12))
if not workspace:FindFirstChildOfClass("Terrain") then
	seed("Terrain", "Terrain", nil)
end

--------------------------------------------------------------------------------
-- Module loading
--------------------------------------------------------------------------------

local cache = {}
local requireModule

local function environment(scriptInstance)
	return setmetatable({
		game = game,
		workspace = workspace,
		script = scriptInstance,
		require = function(target) return requireModule(target) end,
		Instance = Instance,
		Vector3 = roblox.Vector3, Vector2 = roblox.Vector2,
		CFrame = roblox.CFrame, Color3 = roblox.Color3,
		UDim = roblox.UDim, UDim2 = roblox.UDim2,
		Enum = roblox.Enum,
		NumberSequence = roblox.NumberSequence, NumberRange = roblox.NumberRange,
		NumberSequenceKeypoint = roblox.NumberSequenceKeypoint,
		ColorSequence = roblox.ColorSequence, ColorSequenceKeypoint = roblox.ColorSequenceKeypoint,
		TweenInfo = { new = function() return {} end },
		task = taskLib,
		warn = function(...) print("[warn]", ...) end,
		typeof = typeof,
	}, { __index = _G })
end

function requireModule(moduleScript)
	if cache[moduleScript] ~= nil then
		return cache[moduleScript]
	end
	local source = moduleScript.Source
	local chunk = luau.load(source, {
		debugName = moduleScript:GetFullName(),
		environment = environment(moduleScript),
	})
	local result = chunk()
	cache[moduleScript] = result
	return result
end

--------------------------------------------------------------------------------
-- Run
--------------------------------------------------------------------------------

local failures = 0
local function step(label: string, fn)
	local ok, err = pcall(fn)
	if ok then
		print(`  PASS  {label}`)
	else
		failures += 1
		print(`  FAIL  {label}\n        {err}`)
	end
end

local systems = {}

local function main()
local Shared = game:GetService("ReplicatedStorage"):FindFirstChild("Shared")
local Remotes = requireModule(Shared:FindFirstChild("Remotes"))

if runClient then
	print("== client ==")
	-- The client expects the server to have built the remotes already.
	runClient = false
	Remotes.build()
	runClient = true
	cache = {}
	Remotes = requireModule(Shared:FindFirstChild("Remotes"))

	local controllers = game:GetService("StarterPlayer")
		:FindFirstChild("StarterPlayerScripts"):FindFirstChild("Client"):FindFirstChild("Controllers")
	local hud
	step("require HudController", function() hud = requireModule(controllers:FindFirstChild("HudController")) end)
	step("HudController.init()  -- builds every GUI element", function() hud.init() end)
	step("HudController.start()", function() hud.start() end)
	step("shop opens and closes", function() hud.setShopOpen(true); hud.setShopOpen(false) end)

	local playerGui = game:GetService("Players").LocalPlayer:FindFirstChild("PlayerGui")
	local count = 0
	for _, d in playerGui:GetDescendants() do count += 1 end
	print(`  info  {count} GUI instances built`)
else
	print("== server ==")
	local Systems = game:GetService("ServerScriptService"):FindFirstChild("Server"):FindFirstChild("Systems")
	step("Remotes.build()", function() Remotes.build() end)

	local names = { "StatsService", "ArenaService", "TimeService", "SwordService", "WingService" }
	for _, name in names do
		step(`require {name}`, function() systems[name] = requireModule(Systems:FindFirstChild(name)) end)
	end
	for _, name in names do
		if systems[name] and systems[name].init then
			step(`{name}.init()`, function() systems[name].init() end)
		end
	end
	-- TimeService.start() is an endless loop, so it is left out. WingService
	-- starts its loop in a task that waits first, which is harmless here.
	for _, name in { "ArenaService", "SwordService", "WingService" } do
		if systems[name] and systems[name].start then
			step(`{name}.start()`, function() systems[name].start() end)
		end
	end

	print("== resulting world ==")
	local arena = workspace:FindFirstChild("Arena")
	local parts = 0
	if arena then
		for _, d in arena:GetDescendants() do if d:IsA("BasePart") then parts += 1 end end
	end
	local terrainOk = workspace:FindFirstChildOfClass("Terrain") ~= nil
	print(`  Terrain still present:      {terrainOk}`)
	if not terrainOk then
		failures += 1
		print("  FAIL  code called Terrain:Destroy() -- in Roblox that throws and aborts ArenaService.init()")
	end
	print(`  default Baseplate removed:  {workspace:FindFirstChild("Baseplate") == nil}`)
	print(`  default SpawnLocation gone: {workspace:FindFirstChild("SpawnLocation") == nil}`)
	print(`  Arena built:                {arena ~= nil}  ({parts} parts)`)
	if arena then
		local spawn = arena:FindFirstChild("ArenaSpawnLocation", true)
		print(`  plaza SpawnLocation:        {spawn ~= nil}`)
		local deck = arena:FindFirstChild("PlazaDeck")
		if spawn and deck then
			-- The deck is a cylinder mesh rolled onto its side, so its local X
			-- is world vertical.
			local deckTop = deck.CFrame.Position.Y + deck.Size.X / 2
			local padBottom = spawn.CFrame.Position.Y - spawn.Size.Y / 2
			local gap = math.abs(padBottom - deckTop)
			print(`  pad sits on deck (gap):     {string.format("%.3f", gap)} studs`)
			print(`  pad is solid:               {spawn.CanCollide}`)
			if gap > 0.01 or not spawn.CanCollide then
				failures += 1
				print("  FAIL  spawn pad is not flush and solid -- players would drop onto it")
			end
		end
		local podiums = 0
		for _, c in arena:GetChildren() do if c.Name:match("Podium$") then podiums += 1 end end
		print(`  sword podiums:              {podiums}`)
	end
end

if not runClient and workspace:FindFirstChild("Arena") then
	print("== swords and wings ==")

	-- A stand-in player with an R15-ish character, so the code that dresses a
	-- real character can run.
	local player = Instance.new("Player")
	local backpack = Instance.new("Backpack")
	backpack.Parent = player
	local character = Instance.new("Model")
	character.Name = "TestCharacter"
	for _, partName in { "HumanoidRootPart", "UpperTorso" } do
		local part = Instance.new("Part")
		part.Name = partName
		part.Size = roblox.Vector3.new(2, 2, 1)
		part.CFrame = roblox.CFrame.new(0, 505, 0)
		part.Parent = character
	end
	Instance.new("Humanoid").Parent = character
	character.Parent = workspace
	local okChar, errChar = pcall(function() (player :: any).Character = character end)
	if not okChar then print("  harness: could not set Character:", errChar) end

	-- Bounding extent of every box in `model`, measured along the X axis of
	-- `frame`.
	local function spanAlongX(model, frame)
		local low, high = math.huge, -math.huge
		for _, d in model:GetDescendants() do
			if d:IsA("BasePart") and d.Transparency < 1 then
				local half = d.Size / 2
				for _, sx in { -1, 1 } do for _, sy in { -1, 1 } do for _, sz in { -1, 1 } do
					local corner = d.CFrame * roblox.Vector3.new(half.X * sx, half.Y * sy, half.Z * sz)
					local x = frame:PointToObjectSpace(corner).X
					low = math.min(low, x)
					high = math.max(high, x)
				end end end
			end
		end
		return high - low
	end

	local wings = systems.WingService
	step("spawn a Golden Wings pickup", function()
		local pickup = wings.spawnPickup("Golden")
		assert(pickup, "spawnPickup returned nil")
		assert(pickup:FindFirstChild("Collect", true), "pickup has no ProximityPrompt")
		local spot = pickup.PrimaryPart.CFrame.Position
		local arena = workspace:FindFirstChild("Arena")
		print(`  info  pickup at ({math.floor(spot.X)}, {math.floor(spot.Y)}, {math.floor(spot.Z)})`)
	end)
	step("second pickup refused while one exists", function()
		assert(wings.spawnPickup("Red") == nil, "a second pickup was allowed")
	end)
	step("put Red Wings on a player", function()
		wings.giveWings(player, "Red")
		local worn = character:FindFirstChild("Wings")
		assert(worn, "no Wings model on the character")
		local count = 0
		for _, d in worn:GetDescendants() do if d:IsA("BasePart") then count += 1 end end
		local torso = character:FindFirstChild("UpperTorso")
		local span = spanAlongX(worn, torso.CFrame)
		print(`  info  {count} wing parts, span {string.format("%.2f", span)} studs`)
		assert(span > 5.2 and span < 7.2, `wing span {span} is not about 6 studs`)
	end)

	step("give the player a sword", function()
		systems.SwordService.giveSword(player)
		local tool = backpack:FindFirstChild("Sword") or character:FindFirstChild("Sword")
		assert(tool, "no Sword tool")
		local parts, wingParts = 0, 0
		for _, d in tool:GetDescendants() do
			if d:IsA("BasePart") then parts += 1 end
			if d.Name:match("^GuardWing") then wingParts += 1 end
		end
		assert(wingParts == 0, "sword still has GuardWing parts")
		for _, needed in { "Crossguard", "GuardEndL", "GuardEndR", "BladeEdges", "BladeSpine", "TipUpper", "TipLower", "Pommel" } do
			assert(tool:FindFirstChild(needed), `sword is missing {needed}`)
		end
		print(`  info  sword has {parts} parts, no crossguard wings`)
	end)
end

end

-- Systems start background loops, so an error escaping main() must still end
-- the process rather than leave Lune waiting on them forever.
local ok, err = pcall(main)
if not ok then
	failures += 1
	print(`  FAIL  harness error: {err}`)
end

print(if failures == 0 then "RESULT: all steps passed" else `RESULT: {failures} step(s) failed`)
process.exit(if failures == 0 then 0 else 1)
