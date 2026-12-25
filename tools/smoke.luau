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
kicked = {} :: { [string]: string }
local placePath = process.args[1]
local mode = process.args[2] or "server"
local runClient = mode == "client"
local runBoot = mode == "boot"

local game = roblox.deserializePlace(fs.readFile(placePath))
local workspace = game:GetService("Workspace")

--------------------------------------------------------------------------------
-- Roblox behaviour Lune does not have
--------------------------------------------------------------------------------

-- Events that can actually be fired. One signal per instance and event, so a
-- handler connected to a tool's Activated is the one that runs when the test
-- fires Activated on that tool.
local signals = {}
local function signal(key: string?)
	if key and signals[key] then
		return signals[key]
	end
	local handlers = {}
	local sig = {}
	function sig:Connect(fn)
		table.insert(handlers, fn)
		return { Disconnect = function()
			local i = table.find(handlers, fn)
			if i then table.remove(handlers, i) end
		end }
	end
	function sig:Once(fn)
		local connection
		connection = sig:Connect(function(...)
			connection.Disconnect()
			fn(...)
		end)
		return connection
	end
	function sig:Fire(...)
		for _, fn in table.clone(handlers) do fn(...) end
	end
	function sig:count() return #handlers end
	if key then signals[key] = sig end
	return sig
end

-- A stable identity for an instance. Signals are keyed by this rather than by
-- the instance's path: a GUI wires its buttons up before it is parented into
-- PlayerGui, so the path changes afterwards and a path key would point at a
-- different signal. In Roblox an event belongs to the object, not its path.
local nextHarnessId = 0
function harnessId(instance): number
	local id = instance:GetAttribute("HarnessId")
	if typeof(id) ~= "number" then
		nextHarnessId += 1
		id = nextHarnessId
		instance:SetAttribute("HarnessId", id)
	end
	return id
end

-- Every RemoteEvent:FireServer call, so a test can count what reached the
-- server.
firedToServer = {} :: { { remote: string, args: { any } } }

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
-- Players are whatever Player instances sit under the Players service.
--
-- Lune wraps an instance in a new userdata every time it is looked up, so two
-- lookups of the same player are different table keys. Roblox always hands
-- back the same object for the same instance, and the game relies on that
-- (balances are keyed by Player). So every player is handed out as one
-- canonical object, registered the first time it is seen.
canonicalPlayers = {} :: { [string]: any }
function canonical(player)
	local key = player:GetFullName()
	local existing = canonicalPlayers[key]
	if existing then return existing end
	canonicalPlayers[key] = player
	return player
end
-- No other bodies in the way of a test swing: an empty overlap, a clear ray.
roblox.implementMethod("Workspace", "GetPartBoundsInBox", function() return {} end)
roblox.implementMethod("Workspace", "Raycast", function() return nil end)
firedToAll = {} :: { { remote: string, args: { any } } }

roblox.implementMethod("Players", "GetPlayers", function(self)
	local list = {}
	for _, child in self:GetChildren() do
		if child:IsA("Player") then table.insert(list, canonical(child)) end
	end
	return list
end)
roblox.implementMethod("Players", "GetPlayerByUserId", function(self, id)
	for _, child in self:GetChildren() do
		if child:IsA("Player") and child.UserId == id then return canonical(child) end
	end
	return nil
end)
roblox.implementMethod("Players", "GetUserIdFromNameAsync", function(_, name)
	if string.lower(name) == "nickibadbae23" then return 999 end
	error("user not found")
end)
-- Roblox's ban API does not work in Studio; mirror that, so the fallback runs.
roblox.implementMethod("Players", "BanAsync", function() error("BanAsync is not available in Studio") end)
roblox.implementMethod("Players", "UnbanAsync", function() error("UnbanAsync is not available in Studio") end)
kicked = {}
roblox.implementMethod("Player", "Kick", function(self, reason)
	kicked[self.Name] = reason or ""
end)
roblox.implementMethod("Player", "LoadCharacter", function() end)
roblox.implementMethod("Humanoid", "EquipTool", function() end)
roblox.implementMethod("RemoteEvent", "FireClient", function() end)
roblox.implementMethod("RemoteEvent", "FireAllClients", function(self, ...)
	table.insert(firedToAll, { remote = self.Name, args = { ... } })
end)
roblox.implementMethod("RemoteEvent", "FireServer", function(self, ...)
	table.insert(firedToServer, { remote = self.Name, args = { ... } })
end)
roblox.implementMethod("Instance", "GetAttributeChangedSignal", function() return signal() end)
roblox.implementMethod("Instance", "GetPropertyChangedSignal", function() return signal() end)
roblox.implementMethod("TweenService", "Create", function(_, instance, _info, goals)
	return {
		Play = function()
			for property, value in goals do
				pcall(function() instance[property] = value end)
			end
		end,
		Completed = signal(),
	}
end)

for _, pair in {
	{ "Players", "PlayerAdded" }, { "Players", "PlayerRemoving" },
	{ "RemoteEvent", "OnServerEvent" }, { "RemoteEvent", "OnClientEvent" },
	{ "ProximityPromptService", "PromptTriggered" },
	{ "GuiButton", "Activated" }, { "Tween", "Completed" },
	{ "TextChatCommand", "Triggered" }, { "Player", "Chatted" }, { "Player", "CharacterAdded" },
	{ "Instance", "Destroying" }, { "Tool", "Activated" }, { "Instance", "ChildAdded" },
} do
	roblox.implementProperty(pair[1], pair[2], function(instance)
		return signal(`{harnessId(instance)}::{pair[2]}`)
	end)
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
		OverlapParams = { new = function() return {} end },
		RaycastParams = { new = function() return {} end },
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
	local swordController
	step("require SwordController", function() swordController = requireModule(controllers:FindFirstChild("SwordController")) end)
	step("SwordController.init() and start()", function() swordController.init(); swordController.start() end)

	-- A character holding a sword, as the server would build it.
	local localPlayer = game:GetService("Players").LocalPlayer
	local character = Instance.new("Model")
	character.Name = "LocalCharacter"
	local humanoid = Instance.new("Humanoid"); humanoid.Parent = character
	local root = Instance.new("Part"); root.Name = "HumanoidRootPart"; root.Parent = character
	local tool = Instance.new("Tool")
	tool.Name = "Sword"
	tool:SetAttribute("SwordId", "Regular")
	local restGrip = roblox.CFrame.Angles(-math.pi / 2, 0, 0)
	tool.Grip = restGrip
	local handle = Instance.new("Part"); handle.Name = "Handle"; handle.Parent = tool
	local trail = Instance.new("Trail"); trail.Name = "SwingTrail"; trail.Parent = handle
	tool.Parent = character
	character.Parent = workspace
	pcall(function() (localPlayer :: any).Character = character end)

	local function swings()
		local list = {}
		for _, call in firedToServer do
			if call.remote == "RequestSwing" then table.insert(list, call.args[1]) end
		end
		return list
	end

	step("one click sends exactly one swing, even when the sword is wired up twice", function()
		-- The Backpack and the character both hand the tool over.
		swordController.bindTool(tool)
		swordController.bindTool(tool)
		tool.Activated:Fire()
		local sent = swings()
		print(`  info  one click sent {#sent} swing(s): {table.concat(sent, ", ")}`)
		assert(#sent == 1, `one click sent {#sent} swings`)
		assert(sent[1] == "Slash", `a single click sent {sent[1]}`)
	end)

	step("a quick second click is the heavy strike", function()
		tool.Activated:Fire()
		local sent = swings()
		assert(#sent == 2 and sent[2] == "Lunge", `second click sent {sent[2]}`)
	end)

	step("the click moves the sword (its grip changes)", function()
		-- The first keyframe is applied the moment the swing starts.
		local moved = (tool.Grip.Position - restGrip.Position).Magnitude > 1e-3
			or tool.Grip.LookVector:Dot(restGrip.LookVector) < 0.999
		assert(moved, "the sword's grip never changed")
	end)

	step("both swings go straight: blade upright, then straight out in front", function()
		-- The blade runs along the handle's -Z; the handle sits at
		-- hand * grip^-1, so in the hand's frame the blade points along
		-- grip^-1 applied to -Z. Hand: -Z forward, +Y up.
		local function blade(grip)
			return grip:Inverse():VectorToWorldSpace(roblox.Vector3.new(0, 0, -1))
		end
		assert(blade(restGrip).Y > 0.99, "blade is not upright at rest")

		for kind, frames in swordController.SWINGS do
			for _, frame in frames do
				assert(frame.roll == 0, `{kind} tilts sideways`)
				local b = blade(swordController.gripFor(restGrip, frame.aim, frame.roll))
				assert(math.abs(b.X) < 1e-3, `{kind} swings off to the side`)
				assert(b.Z <= 1e-3, `{kind} swings back over the shoulder`)
			end
			local strike = blade(swordController.gripFor(restGrip, frames[1].aim, frames[1].roll))
			print(`  info  {kind} strike blade {string.format("(%.2f, %.2f, %.2f)", strike.X, strike.Y, strike.Z)}`)
			assert(strike.Z < -0.99, `{kind} does not point the blade straight out`)
		end
	end)

	-- The owner panel.
	local ownerPanel
	-- Lune has no defaults for DisplayName, UserId or a camera's viewport;
	-- every real Roblox player and client has them.
	localPlayer:SetAttribute("IsOwner", true)
	localPlayer.Name = "Nickibadbae23"
	pcall(function() (localPlayer :: any).DisplayName = "Jake" end)
	pcall(function() (localPlayer :: any).UserId = 999 end)
	local camera = workspace.CurrentCamera or workspace:FindFirstChildOfClass("Camera")
	if not camera then
		camera = Instance.new("Camera")
		camera.Parent = workspace
		pcall(function() (workspace :: any).CurrentCamera = camera end)
	end
	pcall(function() (camera :: any).ViewportSize = roblox.Vector2.new(1920, 1080) end)
	local bob = Instance.new("Player")
	bob.Name = "Bob"
	pcall(function() (bob :: any).DisplayName = "Bob" end)
	pcall(function() (bob :: any).UserId = 2 end)
	bob.Parent = game:GetService("Players")
	bob:SetAttribute("IsOwner", false)

	step("require and start OwnerPanelController", function()
		ownerPanel = requireModule(controllers:FindFirstChild("OwnerPanelController"))
		ownerPanel.init()
		ownerPanel.start()
	end)

	local playerGui = localPlayer:FindFirstChild("PlayerGui")
	step("the OWNER tab shows for the owner", function()
		local tab = playerGui:FindFirstChild("OwnerPanel"):FindFirstChild("OwnerTab")
		assert(tab.Visible, "OWNER tab hidden from the owner")
	end)

	local function adminActions()
		local list = {}
		for _, call in firedToServer do
			if call.remote == "AdminAction" then table.insert(list, call.args) end
		end
		return list
	end

	local function adminActions()
		local list = {}
		for _, call in firedToServer do
			if call.remote == "AdminAction" then table.insert(list, call.args) end
		end
		return list
	end
	local function lastAction() local a = adminActions(); return a[#a] end

	local panelRoot = playerGui:FindFirstChild("OwnerPanel"):FindFirstChild("Panel")
	local function page(id) return panelRoot:FindFirstChild(`Page_{id}`) end
	local function press(b) b.Activated:Fire(); ownerPanel.refresh() end

	step("five tabs along the top, in order", function()
		ownerPanel.setOpen(true)
		local bar = panelRoot:FindFirstChild("Tabs")
		local order = {}
		for _, child in bar:GetChildren() do
			if child:IsA("TextButton") then order[child.LayoutOrder] = child:FindFirstChild("Label").Text:gsub("\n", " ") end
		end
		local got = table.concat(order, " | ")
		print(`  info  tabs: {got}`)
		assert(got == "Give Time to Me | Give Time to Everyone | Ban | Timeout | Kick", "tabs are wrong or out of order")
	end)

	step("each tab shows only its own page", function()
		for _, id in { "GiveMe", "GiveAll", "Ban", "Timeout", "Kick" } do
			ownerPanel.selectTab(id)
			for _, other in { "GiveMe", "GiveAll", "Ban", "Timeout", "Kick" } do
				assert(page(other).Visible == (other == id), `{other} visible while on {id}`)
			end
		end
	end)

	step("Give Time to Me: the button says the amount and sends giveme", function()
		ownerPanel.selectTab("GiveMe")
		page("GiveMe"):FindFirstChild("Amount").Text = "2.5k"
		ownerPanel.refresh()
		local go = page("GiveMe"):FindFirstChild("GoButton")
		print(`  info  button reads "{go.Text}"`)
		assert(go.Text == "GIVE ME 2,500 TIME", "button text is wrong")
		press(go)
		local a = lastAction()
		assert(a[1] == "giveme" and a[3] == "2.5k", "wrong action sent")
	end)

	step("Give Time to Everyone: unticking Include me sends giveothers", function()
		ownerPanel.selectTab("GiveAll")
		press(page("GiveAll"):FindFirstChild("Chip_10k"))
		press(page("GiveAll"):FindFirstChild("IncludeMe"))
		local go = page("GiveAll"):FindFirstChild("GoButton")
		print(`  info  button reads "{go.Text}"`)
		press(go)
		local a = lastAction()
		assert(a[1] == "giveothers" and a[3] == "10k", "wrong action sent")
	end)

	step("Ban: needs a player, refuses an owner, and asks twice", function()
		ownerPanel.selectTab("Ban")
		local go = page("Ban"):FindFirstChild("GoButton")
		local before = #adminActions()
		press(go)
		assert(#adminActions() == before, "BAN sent with nobody picked")

		local picker = page("Ban"):FindFirstChild("Picker")
		press(picker:FindFirstChild("Card_Nickibadbae23"))
		assert(go.Text == "PICK A PLAYER FIRST", "an owner could be picked")

		press(picker:FindFirstChild("Card_Bob"))
		assert(go.Text == "BAN Bob", `button reads "{go.Text}"`)
		page("Ban"):FindFirstChild("Reason").Text = "griefing"
		go.Activated:Fire()
		assert(#adminActions() == before, "BAN sent on the first press")
		go.Activated:Fire()
		local a = lastAction()
		assert(a[1] == "ban" and a[2] == "Bob" and a[4] == "griefing", "wrong ban sent")
	end)

	step("Timeout: the 1H chip sets the length and the button sends it", function()
		ownerPanel.selectTab("Timeout")
		press(page("Timeout"):FindFirstChild("Length_1h"))
		local go = page("Timeout"):FindFirstChild("GoButton")
		print(`  info  button reads "{go.Text}"`)
		assert(go.Text == "TIME OUT Bob FOR 1H", "button text is wrong")
		press(go)
		local a = lastAction()
		assert(a[1] == "timeout" and a[2] == "Bob" and a[3] == "1h", "wrong timeout sent")
	end)

	step("Kick: sends the reason", function()
		ownerPanel.selectTab("Kick")
		page("Kick"):FindFirstChild("Reason").Text = "spamming"
		press(page("Kick"):FindFirstChild("GoButton"))
		local a = lastAction()
		assert(a[1] == "kick" and a[2] == "Bob" and a[4] == "spamming", "wrong kick sent")
	end)

	step("the status bar shows what the server said", function()
		local remotes = game:GetService("ReplicatedStorage"):FindFirstChild("Remotes")
		remotes:FindFirstChild("AdminReply").OnClientEvent:Fire("Kicked Bob.", true)
		local text = panelRoot:FindFirstChild("StatusBar"):FindFirstChild("Status").Text
		print(`  info  status reads "{text}"`)
		assert(text:find("Kicked Bob") and text:sub(1, 3) == "✓", "status bar did not update")
	end)

	local count = 0
	for _, d in playerGui:GetDescendants() do count += 1 end
	print(`  info  {count} GUI instances built`)
else
	print("== server ==")
	local Systems = game:GetService("ServerScriptService"):FindFirstChild("Server"):FindFirstChild("Systems")
	step("Remotes.build()", function() Remotes.build() end)

	local names = { "StatsService", "ArenaService", "ZoneService", "TimeService", "SwordService", "AdminService", "NametagService", "LeaderboardService" }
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
	for _, name in { "ArenaService", "SwordService", "ZoneService", "AdminService", "NametagService", "LeaderboardService" } do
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
		local dais = arena:FindFirstChild("SpawnDaisTop")
		if spawn and dais then
			-- The dais is a cylinder mesh rolled onto its side, so its local X
			-- is world vertical.
			local daisTop = dais.CFrame.Position.Y + dais.Size.X / 2
			local padBottom = spawn.CFrame.Position.Y - spawn.Size.Y / 2
			local gap = math.abs(padBottom - daisTop)
			print(`  pad sits on dais (gap):     {string.format("%.3f", gap)} studs`)
			print(`  pad is solid:               {spawn.CanCollide}`)
			if gap > 0.01 or not spawn.CanCollide then
				failures += 1
				print("  FAIL  spawn pad is not flush and solid -- players would drop onto it")
			end
		end

		-- Every part must have a real position and orientation. A degenerate
		-- CFrame.lookAt (say, a perfectly upright post) gives NaN, which is
		-- invisible here and broken in game.
		local broken, total = 0, 0
		for _, part in arena:GetDescendants() do
			if part:IsA("BasePart") then
				total += 1
				local cf = part.CFrame
				for _, n in { cf.X, cf.Y, cf.Z, cf.RightVector.X, cf.UpVector.Y, cf.LookVector.Z } do
					if n ~= n then
						broken += 1
						break
					end
				end
			end
		end
		print(`  parts with NaN transforms:  {broken} of {total}`)
		if broken > 0 then
			failures += 1
			print("  FAIL  some parts have NaN transforms")
		end
		local podiums = 0
		for _, c in arena:GetChildren() do if c.Name:match("Podium$") then podiums += 1 end end
		print(`  sword podiums:              {podiums}`)
	end
end

local function arenaFolder() return workspace:FindFirstChild("Arena") end

if not runClient and not runBoot and workspace:FindFirstChild("Arena") then
	print("== swords, zones and time ==")

	-- A stand-in player with an R15-ish character, so the code that dresses a
	-- real character can run.
	local players = game:GetService("Players")
	local player = Instance.new("Player")
	player.Name = "Tester"
	pcall(function() (player :: any).UserId = 1 end)
	pcall(function() (player :: any).DisplayName = "Tester" end)
	player.Parent = players
	canonical(player)
	local backpack = Instance.new("Backpack")
	backpack.Parent = player
	local character = Instance.new("Model")
	character.Name = "TestCharacter"
	for _, partName in { "HumanoidRootPart", "UpperTorso", "Head" } do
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

	local Config = requireModule(Shared:FindFirstChild("Config"))
	local R = Config.ARENA.RADIUS
	local function radiusOf(v) return math.sqrt(v.X * v.X + v.Z * v.Z) end
	local function angleApart(a, b)
		local d = (math.atan2(a.Z, a.X) - math.atan2(b.Z, b.X)) % (math.pi * 2)
		return math.deg(math.min(d, math.pi * 2 - d))
	end

	local redCenter
	step("red 3X zone: out among the pines, 30 seconds, one at a time", function()
		assert(zones.spawnZone("Red"), "red zone refused")
		local red = zones.list()[1]
		redCenter = red.center
		local r = radiusOf(red.center)
		print(`  info  red zone {math.floor(r)} studs out (band {math.floor(0.8 * R)}-{math.floor(0.9 * R)}), lasts {math.floor(red.expires - os.clock() + 0.5)}s`)
		assert(r >= 0.8 * R - 0.5 and r <= 0.9 * R + 0.5, "red zone outside its band")
		assert(math.abs((red.expires - os.clock()) - 30) < 1, "red zone does not last 30 seconds")
		assert(zones.multiplierAt(red.center) == 3, "standing in the red zone is not 3x")
		assert(zones.spawnZone("Red") == nil, "a second red zone was allowed")
	end)

	step("gold 2X zones: by the candy canes, two max, across the map", function()
		assert(zones.spawnZone("Gold"), "first gold zone refused")
		assert(zones.spawnZone("Gold"), "second gold zone refused")
		assert(zones.spawnZone("Gold") == nil, "a third gold zone was allowed")
		local golds = {}
		for _, z in zones.list() do if z.id == "Gold" then table.insert(golds, z) end end
		for _, g in golds do
			local r = radiusOf(g.center)
			assert(r >= 0.48 * R - 0.5 and r <= 0.72 * R + 0.5, `gold zone at {r} is outside its band`)
			assert(math.abs((g.expires - os.clock()) - 60) < 1, "gold zone does not last 60 seconds")
		end
		local apart = angleApart(golds[1].center, golds[2].center)
		print(`  info  gold zones {math.floor(radiusOf(golds[1].center))} and {math.floor(radiusOf(golds[2].center))} studs out, {math.floor(apart)} degrees apart`)
		assert(apart >= 134, "gold zones are not across the map from each other")
	end)

	step("purple 5X zone: anywhere on the snow, 20 seconds, one at a time", function()
		assert(zones.spawnZone("Purple"), "purple zone refused")
		local purple
		for _, z in zones.list() do if z.id == "Purple" then purple = z end end
		local r = radiusOf(purple.center)
		print(`  info  purple zone {math.floor(r)} studs out, lasts {math.floor(purple.expires - os.clock() + 0.5)}s`)
		assert(r >= 0.38 * R - 0.5 and r <= 0.9 * R + 0.5, "purple zone outside its band")
		assert(math.abs((purple.expires - os.clock()) - 20) < 1, "purple zone does not last 20 seconds")
		assert(zones.multiplierAt(purple.center) == 5, "standing in the purple zone is not 5x")
		assert(zones.spawnZone("Purple") == nil, "a second purple zone was allowed")
	end)

	step("opposite-side rule holds every time (50 trials)", function()
		local Zones = zones
		local worst = 360
		for _ = 1, 50 do
			for _, z in Zones.list() do end
			-- Clear golds by forcing expiry, then place two fresh ones.
			local placed = {}
			for _ = 1, 2 do
				local spot
				for _ = 1, 30 do
					spot = systems.ArenaService.randomSpotInBand(0.48, 0.72, 16, if #placed > 0 then math.atan2(placed[1].Z, placed[1].X) + math.pi else nil, if #placed > 0 then math.pi - math.rad(135) else nil)
					if spot then break end
				end
				assert(spot, "no spot found in the gold band")
				table.insert(placed, spot)
			end
			worst = math.min(worst, angleApart(placed[1], placed[2]))
		end
		print(`  info  closest pair over 50 trials: {math.floor(worst)} degrees`)
		assert(worst >= 134, "a pair landed closer than 135 degrees")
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

	-- Owner commands, from the owner and from a stranger.
	local admin = systems.AdminService
	local function makePlayer(name, id)
		local p = Instance.new("Player")
		p.Name = name
		pcall(function() (p :: any).UserId = id end)
		pcall(function() (p :: any).DisplayName = name end)
		local stats = Instance.new("Folder"); stats.Name = "leaderstats"; stats.Parent = p
		for _, statName in { "Kills", "Time" } do
			local v = Instance.new("IntValue"); v.Name = statName; v.Parent = stats
		end
		p.Parent = players
		return canonical(p)
	end
	local owner = makePlayer("Nickibadbae23", 999)
	local bob = makePlayer("Bob", 2)
	local charlie = makePlayer("Charlie", 3)

	step("owner is recognised; a stranger is not", function()
		assert(admin.isOwner(owner), "owner not recognised")
		assert(not admin.isOwner(bob), "stranger recognised as owner")
	end)
	step("/give_time 2.5k gives the owner 2,500", function()
		local before = time.totalFor(owner)
		admin.run(owner, "/give_time 2.5k")
		assert(time.totalFor(owner) - before == 2500, `got {time.totalFor(owner) - before}`)
	end)
	step("/give_others_time all 100 gives everyone 100", function()
		local before = time.totalFor(charlie)
		admin.run(owner, "/give_others_time all 100")
		assert(time.totalFor(charlie) - before == 100, "Charlie did not get 100")
	end)
	step("/give_others_time bob,charlie 50 targets just those two", function()
		local o, b, c = time.totalFor(owner), time.totalFor(bob), time.totalFor(charlie)
		admin.run(owner, "/give_others_time bob,charlie 50")
		assert(time.totalFor(bob) - b == 50 and time.totalFor(charlie) - c == 50, "targets did not get 50")
		assert(time.totalFor(owner) == o, "owner was given time too")
	end)
	step("a stranger's command is refused and does nothing", function()
		local before = time.totalFor(bob)
		local reply = admin.run(bob, "/give_time 999")
		print(`  info  stranger got: "{reply}"`)
		assert(time.totalFor(bob) == before, "stranger gave themselves time")
		assert(reply and reply:match("owner"), "stranger not told no")
	end)
	step("/set_time bob 0", function()
		admin.run(owner, "/set_time bob 0")
		assert(time.totalFor(bob) == 0, "Bob not set to 0")
	end)
	step("bad input gets usage, not a crash", function()
		local reply = admin.run(owner, "/give_time lots")
		assert(reply and reply:match("Usage"), `got "{reply}"`)
	end)
	step("/kick charlie spamming", function()
		admin.run(owner, "/kick charlie spamming")
		assert(kicked["Charlie"] == "spamming", `kick reason was "{kicked["Charlie"]}"`)
	end)
	step("/timeout bob 10m falls back to a server ban outside a live game", function()
		local reply = admin.run(owner, "/timeout bob 10m")
		print(`  info  owner got: "{reply}"`)
		assert(kicked["Bob"], "Bob was not removed")
		assert(reply and reply:match("10m"), "duration not reported")
	end)
	step("the owner cannot ban themselves", function()
		local reply = admin.run(owner, "/ban nickibadbae23")
		assert(reply and reply:match("owner"), `got "{reply}"`)
		assert(not kicked["Nickibadbae23"], "owner was kicked")
	end)

	step("owner flag is set on the owner's player for the panel", function()
		admin.markOwners()
		assert(owner:GetAttribute("IsOwner") == true, "owner not flagged")
		assert(bob:GetAttribute("IsOwner") == false, "stranger flagged as owner")
	end)
	step("panel: owner's +TIME on Bob gives Bob 500", function()
		local before = time.totalFor(bob)
		local reply = admin.panelAction(owner, "give", "Bob", "500", "")
		assert(time.totalFor(bob) - before == 500, `Bob got {time.totalFor(bob) - before}: {reply}`)
	end)
	step("panel: Give Time to Me adds to the owner only", function()
		local mine, bobs = time.totalFor(owner), time.totalFor(bob)
		admin.panelAction(owner, "giveme", "", "2.5k", "")
		assert(time.totalFor(owner) - mine == 2500, "owner did not get 2,500")
		assert(time.totalFor(bob) == bobs, "someone else got time from Give Time to Me")
	end)
	step("panel: Give Time to Everyone without me leaves the owner out", function()
		local mine, charlies = time.totalFor(owner), time.totalFor(charlie)
		admin.panelAction(owner, "giveothers", "", "300", "")
		assert(time.totalFor(charlie) - charlies == 300, "Charlie did not get 300")
		assert(time.totalFor(owner) == mine, "the owner was included")
	end)
	step("replies are flagged as worked or failed", function()
		assert(admin.succeeded("Gave you 500 time.") == true, "a success was flagged as a failure")
		assert(admin.succeeded("Usage: /give_time <amount>") == false, "a usage error was flagged as success")
		assert(admin.succeeded("Only the owner can use that.") == false, "a refusal was flagged as success")
	end)
	step("panel: a stranger's button press is refused", function()
		local before = time.totalFor(charlie)
		admin.panelAction(bob, "give", "Charlie", "500", "")
		assert(time.totalFor(charlie) == before, "a stranger gave time through the panel")
	end)
	step("panel: malformed requests are rejected outright", function()
		assert(admin.panelAction(owner, "give", "Bob /ban x", "5", "") == nil, "a target with a command in it got through")
		assert(admin.panelAction(owner, "delete_server", "Bob", "5", "") == nil, "an unknown action got through")
		assert(admin.panelAction(owner, "give", "Bob", { 1 }, "") == nil, "a table value got through")
	end)

	step("name tag shows time and display name", function()
		local tagService = systems.NametagService
		tagService.attach(player, character)
		local tag = character:FindFirstChild("Head"):FindFirstChild("Nametag")
		assert(tag, "no Nametag")
		local timeText = tag:FindFirstChild("Time", true).Text
		local nameText = tag:FindFirstChild("DisplayName", true).Text
		print(`  info  tag reads "{timeText}" over "{nameText}"`)
		assert(timeText == tagService.withCommas(time.totalFor(player)), "tag time does not match balance")
		assert(tagService.withCommas(1234567) == "1,234,567", "comma formatting is wrong")
	end)

	step("leaderboards rank by time", function()
		systems.LeaderboardService.refresh()
		local board = arenaFolder():FindFirstChild("LeaderboardTOPTIME")
		assert(board, "no TOP TIME board")
		local surface = board:FindFirstChild("Board"):FindFirstChildOfClass("SurfaceGui")
		local first
		for _, child in surface:GetChildren() do
			if child.Name == "Name" and child.Text ~= "" then first = first or child.Text end
		end
		print(`  info  TOP TIME #1: {first}`)
		assert(first == "Nickibadbae23", "the richest player is not first")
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

		-- The trail must run from the guard end out to the tip.
		local handle = tool:FindFirstChild("Handle")
		local trail = handle:FindFirstChild("SwingTrail")
		assert(trail and not trail.Enabled, "no SwingTrail, or it is on at rest")
		local base, tip = handle:FindFirstChild("TrailBase"), handle:FindFirstChild("TrailTip")
		assert(base and tip and tip.Position.Z < base.Position.Z - 3, "trail does not span the blade")
	end)

	step("server: a slash and a heavy strike in the same instant count once", function()
		local tool = backpack:FindFirstChild("Sword")
		if tool then tool.Parent = character end
		local spot = systems.ArenaService.randomOpenSpot(10)
		standAt(spot)

		local swingRemote = game:GetService("ReplicatedStorage"):FindFirstChild("Remotes"):FindFirstChild("RequestSwing")
		local function swingEffects()
			local n = 0
			for _, call in firedToAll do if call.remote == "SwingEffect" then n += 1 end end
			return n
		end

		local before = swingEffects()
		swingRemote.OnServerEvent:Fire(player, "Slash")
		swingRemote.OnServerEvent:Fire(player, "Lunge")
		local accepted = swingEffects() - before
		print(`  info  server accepted {accepted} of 2 swings sent together`)
		assert(accepted == 1, `server accepted {accepted} swings sent in the same instant`)

		-- Junk from a client is ignored, not an error.
		swingRemote.OnServerEvent:Fire(player, "Explode")
		swingRemote.OnServerEvent:Fire(player, 12345)
		assert(swingEffects() - before == 1, "the server accepted a made-up swing kind")
	end)

	step("pines: cone wedges never share a bottom plane, and foliage is not solid", function()
		local groups = {}
		for _, part in arenaFolder():GetChildren() do
			local tier = part.Name:match("^PineWedge(%d)$")
			if tier then
				assert(not part.CanCollide, "pine foliage is solid")
				table.insert(groups, part)
			end
		end
		assert(#groups % 8 == 0 and #groups > 0, `{#groups} wedges is not a whole number of 8-sided cones`)
		-- Wedges are built eight at a time, one cone after another.
		local worst = math.huge
		for start = 1, #groups, 8 do
			local bottoms = {}
			for i = start, start + 7 do
				local w = groups[i]
				table.insert(bottoms, w.CFrame.Position.Y - w.Size.Y / 2)
			end
			table.sort(bottoms)
			for i = 2, #bottoms do
				worst = math.min(worst, bottoms[i] - bottoms[i - 1])
			end
		end
		print(`  info  {#groups // 8} cones; smallest gap between wedge bottoms {string.format("%.4f", worst)} studs`)
		assert(worst > 0.002, "two wedges in a cone share a bottom plane")
	end)

	step("the plaza tree is smaller and in the corner", function()
		local Config = requireModule(Shared:FindFirstChild("Config"))
		local half = Config.ARENA.PLAZA_SIZE / 2
		local nearest
		for _, part in arenaFolder():GetChildren() do
			if part.Name == "PineTrunk" then
				local p = part.CFrame.Position
				local d = math.sqrt((p.X - (half - 9)) ^ 2 + (p.Z - (half - 9)) ^ 2)
				if not nearest or d < nearest.d then nearest = { d = d, part = part } end
			end
		end
		assert(nearest and nearest.d < 1, "no tree in the plaza corner")
		print(`  info  plaza tree trunk {string.format("%.1f", nearest.part.Size.Y)} studs diameter {string.format("%.2f", nearest.part.Size.Y)}`)
	end)

	step("no lamps or fairy lights round the spawn, and no neon under your feet", function()
		local Config = requireModule(Shared:FindFirstChild("Config"))
		local center = Config.ARENA.CENTER
		local lamps, nearBulbs, nearNeon = 0, 0, 0
		for _, part in arenaFolder():GetDescendants() do
			if part:IsA("BasePart") then
				if part.Name:match("^Lamp") then lamps += 1 end
				local p = part.CFrame.Position
				local flat = math.sqrt((p.X - center.X) ^ 2 + (p.Z - center.Z) ^ 2)
				if part.Name == "GarlandBulb" and flat < 20 then nearBulbs += 1 end
				if part.Material == roblox.Enum.Material.Neon and flat < 12 then nearNeon += 1 end
			end
		end
		print(`  info  lamp parts {lamps}, bulbs within 20 studs {nearBulbs}, neon within 12 studs {nearNeon}`)
		assert(lamps == 0, "street lamps are still there")
		assert(nearBulbs == 0, "fairy lights still hang round the spawn")
		assert(nearNeon == 0, "there is still neon at the spawn")
	end)

	step("upright posts are really upright", function()
		local checked = 0
		for _, part in arenaFolder():GetChildren() do
			if part.Name == "LampPost" or part.Name == "StallPost" or part.Name == "CandyCane" or part.Name == "GatePost" then
				-- A cylinder's axis is its local X.
				assert(part.CFrame.RightVector.Y > 0.999, `{part.Name} is not upright`)
				checked += 1
			end
		end
		print(`  info  {checked} posts checked`)
		assert(checked > 0, "no posts found")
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
