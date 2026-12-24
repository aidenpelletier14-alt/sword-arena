-- Runs SwordArena's real server systems against a Rojo-built place, inside a
-- workspace that mimics Roblox's default Baseplate template. Lune validates
-- every property name and enum against the real Roblox API, which catches the
-- runtime errors a type-checker cannot.
--
-- Usage:
--   rojo build default.project.json -o smoke.rbxl
--   lune run tools/smoke.luau smoke.rbxl          # server systems
--   lune run tools/smoke.luau smoke.rbxl client   # client HUD
--   lune run tools/smoke.luau smoke.rbxl boot     # the real server startup script

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local roblox = require("@lune/roblox")
local taskLib = require("@lune/task")

local Instance = roblox.Instance
local placePath = process.args[1]
local mode = process.args[2] or "server"
local runClient = mode == "client"
local runBoot = mode == "boot"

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
roblox.implementMethod("Player", "LoadCharacter", function() end)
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

-- Cached by full path, not by the Instance: Lune hands back a fresh userdata
-- each time an instance is looked up, so an Instance key never hits twice and
-- every require would load a separate copy -- with its own state. Roblox
-- caches require per ModuleScript, so modules must be singletons here too.
function requireModule(moduleScript)
	local key = moduleScript:GetFullName()
	if cache[key] ~= nil then
		return cache[key]
	end
	local source = moduleScript.Source
	local chunk = luau.load(source, {
		debugName = moduleScript:GetFullName(),
		environment = environment(moduleScript),
	})
	local result = chunk()
	cache[key] = result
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

if runBoot then
	print("== real server startup ==")
	local serverScript = game:GetService("ServerScriptService"):FindFirstChild("Server")
	local Systems = serverScript:FindFirstChild("Systems")

	-- Plant the leftovers a place from an older version can still hold. The
	-- source throws on require, the way the real stale RoundService does.
	for _, stale in { "RoundService", "WingService" } do
		local module = Instance.new("ModuleScript")
		module.Name = stale
		module.Source = "local missing = nil\nreturn missing.field"
		module.Parent = Systems
	end

	step("init.server.luau runs to the end", function()
		local chunk = luau.load(serverScript.Source, {
			debugName = "ServerScriptService.Server",
			environment = environment(serverScript),
		})
		chunk()
	end)

	local replicated = game:GetService("ReplicatedStorage")
	local errors = replicated:GetAttribute("StartupErrors")
	print(`  stale modules removed:      {Systems:FindFirstChild("RoundService") == nil and Systems:FindFirstChild("WingService") == nil}`)
	print(`  startup errors reported:    {if errors and errors ~= "" then errors else "none"}`)
	print(`  arena built:                {workspace:FindFirstChild("Arena") ~= nil}`)
	if Systems:FindFirstChild("RoundService") or Systems:FindFirstChild("WingService") then
		failures += 1
		print("  FAIL  stale modules were not removed")
	end
	if errors and errors ~= "" then
		failures += 1
		print("  FAIL  startup reported errors")
	end
	if not workspace:FindFirstChild("Arena") then
		failures += 1
		print("  FAIL  arena was not built")
	end
elseif runClient then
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

	local names = { "StatsService", "ArenaService", "ZoneService", "TimeService", "SwordService" }
	for _, name in names do
		step(`require {name}`, function() systems[name] = requireModule(Systems:FindFirstChild(name)) end)
	end
	for _, name in names do
		if systems[name] and systems[name].init then
			step(`{name}.init()`, function() systems[name].init() end)
		end
	end
	-- TimeService.start() is an endless loop, so it is left out. ZoneService
	-- starts its loop in a task that waits first, which is harmless here.
	for _, name in { "ArenaService", "SwordService", "ZoneService" } do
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
		local tile = arena:FindFirstChild("PlazaTile")
		if spawn and tile then
			local tileTop = tile.CFrame.Position.Y + tile.Size.Y / 2
			local padBottom = spawn.CFrame.Position.Y - spawn.Size.Y / 2
			local gap = math.abs(padBottom - tileTop)
			print(`  pad sits on plaza (gap):    {string.format("%.3f", gap)} studs`)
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

if not runClient and not runBoot and workspace:FindFirstChild("Arena") then
	print("== swords, zones and time ==")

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
	-- Lune has no default for Health, so a fresh Humanoid cannot be read as
	-- alive until it is set.
	local humanoid = Instance.new("Humanoid")
	humanoid.MaxHealth = 100
	humanoid.Health = 100
	humanoid.Parent = character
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

	local zones = systems.ZoneService
	local time = systems.TimeService
	local root = character:FindFirstChild("HumanoidRootPart")
	-- Roblox keeps Position in step with CFrame; Lune stores them separately,
	-- so set both.
	local function standAt(position)
		local at = position + roblox.Vector3.new(0, 3, 0)
		root.CFrame = roblox.CFrame.new(at)
		root.Position = at
	end

	local redCenter
	step("spawn a 3X TIME zone", function()
		local zone = zones.spawnZone("Red")
		assert(zone, "spawnZone returned nil")
		redCenter = zone:FindFirstChild("Halo").CFrame.Position
		local arcs = 0
		for _, d in zone:GetChildren() do if d.Name == "RingArc" then arcs += 1 end end
		print(`  info  zone at ({math.floor(redCenter.X)}, {math.floor(redCenter.Z)}), {arcs} ring segments`)
		assert(zones.multiplierAt(redCenter) == 3, "standing in the red zone is not 3x")
	end)
	step("spawn a 2X zone, then refuse a third", function()
		assert(zones.spawnZone("Gold"), "second zone refused")
		assert(zones.spawnZone("Gold") == nil, "third zone allowed past MAX_ACTIVE")
	end)

	step("no time on the plaza", function()
		standAt(roblox.Vector3.new(0, 503, 0))
		local m = time.multiplierFor(player)
		assert(m == 0, `plaza multiplier is {m}, expected 0`)
	end)
	step("3x time inside the red zone", function()
		standAt(redCenter)
		local m = time.multiplierFor(player)
		assert(m == 3, `red zone multiplier is {m}, expected 3`)
	end)
	step("1x time on open snow", function()
		local spot
		for _ = 1, 50 do
			local candidate = systems.ArenaService.randomOpenSpot(10)
			if zones.multiplierAt(candidate) == 1 then spot = candidate break end
		end
		assert(spot, "could not find open snow clear of zones")
		standAt(spot)
		local m = time.multiplierFor(player)
		assert(m == 1, `open snow multiplier is {m}, expected 1`)
	end)

	step("give the player a sword", function()
		systems.SwordService.giveSword(player)
		local tool = backpack:FindFirstChild("Sword") or character:FindFirstChild("Sword")
		assert(tool, "no Sword tool")
		local parts = 0
		for _, d in tool:GetDescendants() do if d:IsA("BasePart") then parts += 1 end end
		for _, needed in { "BladeCore", "EdgeUpper", "EdgeLower", "Ridge", "TipUpper", "TipLower", "GuardCore", "GuardArmL5", "GuardArmR5", "Pommel" } do
			assert(tool:FindFirstChild(needed), `Regular sword is missing {needed}`)
		end
		print(`  info  Regular sword: {parts} parts`)
	end)

	-- Which way each guard arm bends, measured in the sword's own frame,
	-- where the blade runs toward -Z.
	local function armTips(model)
		local handle = model:FindFirstChild("Handle")
		local core = model:FindFirstChild("GuardCore")
		local function z(name)
			return handle.CFrame:PointToObjectSpace(model:FindFirstChild(name).CFrame.Position).Z
		end
		local guardZ = handle.CFrame:PointToObjectSpace(core.CFrame.Position).Z
		return z("GuardArmL5") - guardZ, z("GuardArmR5") - guardZ
	end

	local arena = workspace:FindFirstChild("Arena")
	step("Regular guard is a crescent: both arms toward the blade", function()
		local display = arena:FindFirstChild("RegularPodium"):FindFirstChild("Display")
		local left, right = armTips(display)
		print(`  info  arm tips vs guard: L {string.format("%+.2f", left)}, R {string.format("%+.2f", right)} (negative = toward blade)`)
		assert(left < -0.1 and right < -0.1, "Regular guard arms do not both sweep toward the blade")
	end)
	step("Fire guard is twisted: one arm each way", function()
		local display = arena:FindFirstChild("FirePodium"):FindFirstChild("Display")
		local left, right = armTips(display)
		print(`  info  arm tips vs guard: L {string.format("%+.2f", left)}, R {string.format("%+.2f", right)}`)
		assert(left > 0.1 and right < -0.1, "Fire guard is not twisted")
	end)
	step("Void sword has a cross guard and cracks", function()
		local display = arena:FindFirstChild("VoidPodium"):FindFirstChild("Display")
		local cracks = 0
		for _, d in display:GetChildren() do if d.Name:match("^Crack") then cracks += 1 end end
		for _, needed in { "GuardBar", "QuillonL", "QuillonR", "PommelCap" } do
			assert(display:FindFirstChild(needed), `Void sword is missing {needed}`)
		end
		assert(display:FindFirstChild("GuardArmL1") == nil, "Void sword should not have curved arms")
		print(`  info  Void sword: {cracks} crack segments`)
		assert(cracks >= 6, "Void sword has too few cracks")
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
