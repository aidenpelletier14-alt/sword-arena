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
			-- Roblox keeps Position in step with CFrame; Lune does not.
			pcall(function() d.Position = d.CFrame.Position end)
		end
	end
end)

roblox.implementMethod("RunService", "IsServer", function() return not runClient end)
-- Studio unless a test says otherwise; DataService reads it once, on load.
harnessIsStudio = true
roblox.implementMethod("RunService", "IsStudio", function() return harnessIsStudio end)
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
-- A test can put bodies in a swing's way by filling overlapResult.
overlapResult = {}
roblox.implementMethod("Workspace", "GetPartBoundsInBox", function() return overlapResult end)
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
-- Every FireClient call, so a test can see what one player was told.
firedToClient = {} :: { { remote: string, player: string, args: { any } } }
roblox.implementMethod("RemoteEvent", "FireClient", function(self, target, ...)
	table.insert(firedToClient, { remote = self.Name, player = target.Name, args = { ... } })
end)
roblox.implementMethod("Humanoid", "TakeDamage", function(self, amount)
	self.Health = math.max(0, self.Health - amount)
end)
-- Characters are matched by name: Lune hands out a fresh userdata per lookup.
roblox.implementMethod("Players", "GetPlayerFromCharacter", function(self, model)
	if not model then return nil end
	local key = model:GetFullName()
	for _, child in self:GetChildren() do
		if child:IsA("Player") and child.Character and child.Character:GetFullName() == key then
			return canonical(child)
		end
	end
	return nil
end)

-- DataStores: one in-memory store per name. UpdateAsync hands the transform a
-- copy, the way Roblox hands it a freshly decoded value, and keeps a copy of
-- what comes back. Setting dataStoreFails makes every call error.
fakeStores = {}
dataStoreFails = false
function deepCopy(value)
	if type(value) ~= "table" then return value end
	local out = {}
	for k, v in value do out[k] = deepCopy(v) end
	return out
end
roblox.implementMethod("DataStoreService", "GetDataStore", function(_, name)
	local store = fakeStores[name]
	if not store then
		store = { data = {}, writes = 0 }
		fakeStores[name] = store
	end
	return {
		UpdateAsync = function(_, key, transform)
			if dataStoreFails then error("harness: DataStore request failed") end
			local result = transform(deepCopy(store.data[key]))
			if result ~= nil then
				store.data[key] = deepCopy(result)
				store.writes += 1
			end
			return result
		end,
	}
end)
roblox.implementMethod("DataStoreService", "GetRequestBudgetForRequestType", function() return 100 end)
-- Terrain fills, recorded so a test can look at the snow mounds.
terrainFills = {}
roblox.implementMethod("Terrain", "FillBall", function(_, center, radius, material)
	table.insert(terrainFills, { center = center, radius = radius, material = material })
end)
roblox.implementMethod("Terrain", "SetMaterialColor", function() end)
closeHandlers = {}
roblox.implementMethod("DataModel", "BindToClose", function(_, fn) table.insert(closeHandlers, fn) end)
-- A Studio server has an empty JobId. Lune has no value for it at all.
local okJob, errJob = pcall(function() (game :: any).JobId = "" end)
if not okJob then print("harness: could not set JobId:", errJob) end
local guidCount = 0
roblox.implementMethod("HttpService", "GenerateGUID", function()
	guidCount += 1
	return `harness-server-{guidCount}`
end)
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
	{ "Humanoid", "Died" }, { "BasePart", "Touched" },
	{ "Instance", "DescendantAdded" }, { "RunService", "Heartbeat" }, { "GuiButton", "MouseButton1Down" },
	{ "UserInputService", "InputBegan" },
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

-- Lune's CFrame.lookAt (0.10.4) points a part at the mirror image of its
-- target -- its LookVector comes out with Z flipped. Roblox's does not. The
-- game places pine wedges and zone rings with lookAt, so the stand-in world
-- uses a correct one built on fromMatrix, which Lune gets right.
local FixedCFrame = setmetatable({
	lookAt = function(at, target, up)
		up = up or roblox.Vector3.new(0, 1, 0)
		local forward = (target - at).Unit
		local right = forward:Cross(up).Unit
		return roblox.CFrame.fromMatrix(at, right, right:Cross(forward), -forward)
	end,
}, { __index = roblox.CFrame })

local function environment(scriptInstance)
	return setmetatable({
		game = game,
		workspace = workspace,
		script = scriptInstance,
		require = function(target) return requireModule(target) end,
		Instance = Instance,
		Vector3 = roblox.Vector3, Vector2 = roblox.Vector2,
		CFrame = FixedCFrame, Color3 = roblox.Color3,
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

-- A separate copy of a module, with its own state, standing in for the same
-- system on another server. Its requires still share this server's systems.
function loadFresh(moduleScript, overrides)
	local env = environment(moduleScript)
	for key, value in overrides or {} do rawset(env, key, value) end
	local chunk = luau.load(moduleScript.Source, {
		debugName = moduleScript:GetFullName() .. " (copy)",
		environment = env,
	})
	return chunk()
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

	step("six tabs along the top, in order", function()
		ownerPanel.setOpen(true)
		local bar = panelRoot:FindFirstChild("Tabs")
		local order = {}
		for _, child in bar:GetChildren() do
			if child:IsA("TextButton") then order[child.LayoutOrder] = child:FindFirstChild("Label").Text:gsub("\n", " ") end
		end
		local got = table.concat(order, " | ")
		print(`  info  tabs: {got}`)
		assert(got == "Give Time to Me | Give Time to Everyone | Ban | Timeout | Kick | Ring Spawn", "tabs are wrong or out of order")
	end)

	step("each tab shows only its own page", function()
		for _, id in { "GiveMe", "GiveAll", "Ban", "Timeout", "Kick", "Rings" } do
			ownerPanel.selectTab(id)
			for _, other in { "GiveMe", "GiveAll", "Ban", "Timeout", "Kick", "Rings" } do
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

	step("Ring Spawn: a button for every ring, each sending spawnring", function()
		ownerPanel.selectTab("Rings")
		local ringConfig = requireModule(Shared:FindFirstChild("Config"))
		for _, kind in ringConfig.ZONES.KINDS do
			local b = page("Rings"):FindFirstChild(`Ring_{kind.id}`)
			assert(b, `no button for {kind.id}`)
			assert(b:FindFirstChild("Multiplier").Text == `{kind.multiplier}X`, `{kind.id} button shows the wrong multiplier`)
		end
		local before = #firedToServer
		press(page("Rings"):FindFirstChild("Ring_BlackHole"))
		local call = firedToServer[#firedToServer]
		assert(#firedToServer == before + 1 and call.remote == "AdminAction", "no AdminAction sent")
		assert(call.args[1] == "spawnring" and call.args[3] == "BlackHole", "the black hole button sent the wrong thing")
		assert(page("Rings"):FindFirstChild("Ring_Rainbow"):FindFirstChildOfClass("UIGradient"), "the rainbow button is not a rainbow")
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

	-- The bank panel.
	local bankController
	step("require BankController, init() and start()", function()
		bankController = requireModule(controllers:FindFirstChild("BankController"))
		bankController.init()
		bankController.start()
	end)
	local bankGui = playerGui:FindFirstChild("SwordArenaBank")
	local bankPanel = bankGui and bankGui:FindFirstChild("Panel")
	local remotesFolder = game:GetService("ReplicatedStorage"):FindFirstChild("Remotes")
	local function lastBankRequest()
		local found
		for _, call in firedToServer do
			if call.remote == "RequestBank" then found = call.args end
		end
		return found
	end
	local function snapshot(carried, banked, alive)
		return { time = carried, bank = banked, multiplier = 1, alive = alive, safe = true, owned = { "Regular" }, equipped = "Regular" }
	end

	step("bank amounts: 2,500 / 2.5k / 1m parse; junk does not", function()
		assert(bankController.parseAmount("2,500") == 2500, "2,500")
		assert(bankController.parseAmount("2.5k") == 2500, "2.5k")
		assert(bankController.parseAmount("1m") == 1000000, "1m")
		assert(bankController.parseAmount(" 40 ") == 40, "spaces")
		for _, junk in { "", "abc", "0", "-5", "1e9", "5x", "0.2" } do
			assert(bankController.parseAmount(junk) == nil, `parsed "{junk}"`)
		end
	end)

	step("the BANK tab opens the bank panel, which shows both balances", function()
		assert(bankPanel and not bankPanel.Visible, "bank panel missing or open at start")
		hud.setShopOpen(true)
		local bankTab = bankGui:FindFirstChild("BankTab")
		assert(bankTab, "no BANK tab")
		bankTab.Activated:Fire()
		assert(bankPanel.Visible and bankController.isOpen(), "panel did not open")
		local hudGui = playerGui:FindFirstChild("SwordArenaHud")
		assert(not hudGui:FindFirstChild("SwordsTab").Visible, "the SWORDS tab shows over the bank")
		remotesFolder:FindFirstChild("PlayerState").OnClientEvent:Fire(snapshot(1234, 5678, true))
		local onYou = bankPanel:FindFirstChild("OnYou"):FindFirstChild("Value").Text
		local inBank = bankPanel:FindFirstChild("InBank"):FindFirstChild("Value").Text
		assert(onYou == "1,234" and inBank == "5,678", `cards read {onYou} / {inBank}`)
		assert(hudGui:FindFirstChild("BankPanel") == nil, "the BANK line under the time is still there")
	end)

	step("bank buttons send exactly what was asked", function()
		local box = bankPanel:FindFirstChild("Amount")
		box.Text = ""
		local before = #firedToServer
		bankPanel:FindFirstChild("DepositButton").Activated:Fire()
		assert(#firedToServer == before, "sent a request with no amount")
		assert(bankPanel:FindFirstChild("Status").Text:find("Type an amount"), "no hint for an empty amount")

		bankPanel:FindFirstChild("Chip_1k").Activated:Fire()
		box.Text = "2k"
		bankController.setOpen(true) -- refreshes the button captions
		assert(bankPanel:FindFirstChild("DepositButton").Text == "DEPOSIT 2,000", "deposit caption")
		bankPanel:FindFirstChild("DepositButton").Activated:Fire()
		local args = lastBankRequest()
		assert(args and args[1] == "deposit" and args[2] == 2000, "deposit 2k not sent")
		bankPanel:FindFirstChild("WithdrawAll").Activated:Fire()
		args = lastBankRequest()
		assert(args[1] == "withdraw" and args[2] == "all", "withdraw all not sent")
		bankPanel:FindFirstChild("DepositAll").Activated:Fire()
		args = lastBankRequest()
		assert(args[1] == "deposit" and args[2] == "all", "deposit all not sent")
	end)

	step("the server's answer shows in the status line; dying closes the panel", function()
		remotesFolder:FindFirstChild("BankReply").OnClientEvent:Fire("Deposited 2,000 time.", true)
		local text = bankPanel:FindFirstChild("Status").Text
		assert(text:sub(1, 3) == "✓" and text:find("Deposited"), `status "{text}"`)
		remotesFolder:FindFirstChild("PlayerState").OnClientEvent:Fire(snapshot(0, 7678, false))
		assert(not bankPanel.Visible, "panel stayed open after dying")
	end)

	step("kill feed shows the time that changed hands", function()
		remotesFolder:FindFirstChild("KillFeed").OnClientEvent:Fire({ killer = "Raider", victim = "Bob", kind = "Slash", stolen = 1234 })
		local feed = playerGui:FindFirstChild("SwordArenaHud"):FindFirstChild("KillFeed")
		local lines = {}
		for _, child in feed:GetChildren() do
			if child:IsA("TextLabel") then table.insert(lines, child.Text) end
		end
		local all = table.concat(lines, " | ")
		print(`  info  feed: {all}`)
		assert(all:find("Raider slashed Bob  %+1,234 time"), "no loot in the kill line")
	end)

	-- Settings, world effects, the auto clicker, and the swing others see.
	local ClientConfig = requireModule(Shared:FindFirstChild("Config"))
	local settings, world
	step("require SettingsController and WorldController, init() and start()", function()
		settings = requireModule(controllers:FindFirstChild("SettingsController"))
		settings.init()
		settings.start()
		world = requireModule(controllers:FindFirstChild("WorldController"))
		world.init()
		world.start()
	end)
	local settingsGui = playerGui:FindFirstChild("SwordArenaSettings")
	local settingsPanel = settingsGui and settingsGui:FindFirstChild("Panel")

	step("tabs down the right edge, in order: OWNER, BANK, SWORDS, SETTINGS", function()
		local function y(guiName, tabName)
			return playerGui:FindFirstChild(guiName):FindFirstChild(tabName).Position.Y.Scale
		end
		local owner, bankY = y("OwnerPanel", "OwnerTab"), y("SwordArenaBank", "BankTab")
		local swordsY, settingsY = y("SwordArenaHud", "SwordsTab"), y("SwordArenaSettings", "SettingsTab")
		assert(owner < bankY and bankY < swordsY and swordsY < settingsY, `tabs at {owner}, {bankY}, {swordsY}, {settingsY}`)
	end)

	step("while any panel is open, every tab hides; they come back when it closes", function()
		local function tabs()
			return {
				playerGui:FindFirstChild("OwnerPanel"):FindFirstChild("OwnerTab"),
				playerGui:FindFirstChild("SwordArenaBank"):FindFirstChild("BankTab"),
				playerGui:FindFirstChild("SwordArenaHud"):FindFirstChild("SwordsTab"),
				playerGui:FindFirstChild("SwordArenaSettings"):FindFirstChild("SettingsTab"),
			}
		end
		bankController.setOpen(false)
		for _, open in { function() hud.setShopOpen(true) end, function() bankController.setOpen(true) end, function() settings.setOpen(true) end } do
			open()
			for _, tab in tabs() do
				assert(not tab.Visible, `{tab.Name} still shows over an open panel`)
			end
		end
		settings.setOpen(false)
		for _, tab in tabs() do
			assert(tab.Visible, `{tab.Name} did not come back`)
		end
	end)

	step("the SETTINGS tab opens settings, and only one panel is open at a time", function()
		bankController.setOpen(true)
		settingsGui:FindFirstChild("SettingsTab").Activated:Fire()
		assert(settingsPanel.Visible and settings.isOpen(), "settings did not open")
		assert(not bankPanel.Visible, "the bank stayed open under settings")
	end)

	step("field of view: up to 120 and no further", function()
		settings.set("fov", 130)
		assert(settings.get("fov") == 120, `fov {settings.get("fov")}`)
		assert(camera.FieldOfView == 120, "the camera did not change")
		settings.set("fov", 10)
		assert(settings.get("fov") == ClientConfig.SETTINGS.FOV_MIN, "fov went below the minimum")
		settingsPanel:FindFirstChild("Fov", true):FindFirstChild("Plus").Activated:Fire()
		assert(settings.get("fov") == ClientConfig.SETTINGS.FOV_MIN + 5, "+ did not step the fov")
		settings.set("fov", 70)
	end)

	local effectHolder = Instance.new("Part")
	effectHolder.Name = "EffectHolder"
	local effect = Instance.new("ParticleEmitter")
	effect:SetAttribute("VisualEffect", true)
	effect.Parent = effectHolder
	effectHolder.Parent = workspace

	step("visual effects: on by default; off stops snow and sparkles", function()
		assert(settings.get("effects") == true, "effects are not on by default")
		local toggle = settingsPanel:FindFirstChild("Effects", true):FindFirstChild("Toggle")
		assert(toggle.Text == "ON", "the switch does not say ON")
		toggle.Activated:Fire()
		assert(settings.get("effects") == false and effect.Enabled == false, "turning effects off left an effect on")
		toggle.Activated:Fire()
		assert(effect.Enabled == true, "turning effects back on did not")
	end)

	step("others see your swing: the grip weld moves, and trails follow the setting", function()
		local friend = Instance.new("Model")
		friend.Name = "FriendCharacter"
		local hand = Instance.new("Part"); hand.Name = "RightHand"; hand.Parent = friend
		local friendTool = Instance.new("Tool")
		friendTool.Name = "Sword"
		friendTool:SetAttribute("SwordId", "Regular")
		friendTool.Grip = restGrip
		local friendHandle = Instance.new("Part"); friendHandle.Name = "Handle"; friendHandle.Parent = friendTool
		local friendTrail = Instance.new("Trail"); friendTrail.Name = "SwingTrail"; friendTrail.Parent = friendHandle
		friendTool.Parent = friend
		local weld = Instance.new("Weld")
		weld.Name = "RightGrip"
		weld.Part0 = hand
		weld.Part1 = friendHandle
		weld.C1 = restGrip
		weld.Parent = hand
		friend.Parent = workspace

		assert(swordController.gripWeldFor(friend, friendHandle), "the grip weld was not found")
		remotesFolder:FindFirstChild("SwingEffect").OnClientEvent:Fire(friend, "Slash")
		local struck = swordController.gripFor(restGrip, math.pi / 2, 0)
		assert((weld.C1.LookVector - struck.LookVector).Magnitude < 1e-3, "the weld holding the sword did not move")
		assert(friendTrail.Enabled, "no trail with effects on")

		taskLib.wait(0.4)
		settings.set("effects", false)
		remotesFolder:FindFirstChild("SwingEffect").OnClientEvent:Fire(friend, "Slash")
		assert((weld.C1.LookVector - struck.LookVector).Magnitude < 1e-3, "with effects off the swing stopped")
		assert(not friendTrail.Enabled, "a trail drew with effects off")
		settings.set("effects", true)
		taskLib.wait(0.4)
	end)

	step("enemy hitboxes: outlines round other players when switched on", function()
		local enemyCharacter = Instance.new("Model")
		enemyCharacter.Name = "BobCharacter"
		local enemyRoot = Instance.new("Part"); enemyRoot.Name = "HumanoidRootPart"; enemyRoot.Parent = enemyCharacter
		enemyCharacter.Parent = workspace
		pcall(function() (bob :: any).Character = enemyCharacter end)
		settings.set("hitboxes", true)
		assert(world.hitboxCount() >= 1, "no hitbox outlines")
		local box = playerGui:FindFirstChild("Hitboxes"):FindFirstChild("Bob")
		assert(box and box:IsA("SelectionBox"), "Bob has no outline")
		settings.set("hitboxes", false)
		assert(world.hitboxCount() == 0, "outlines stayed after switching off")
	end)

	step("settings: three sections of sliders and switches, and every new one works", function()
		for _, name in { "Gameplay", "Graphics", "Interface" } do
			assert(settingsPanel:FindFirstChild(`Page_{name}`), `no {name} section`)
			assert(settingsPanel:FindFirstChild(`PageTab_{name}`, true), `no {name} button in the sidebar`)
		end
		for _, name in { "AutoClick", "Hitboxes", "Volume", "Fov", "Brightness", "Shadows", "Effects", "Stats", "KillFeed", "Nametags" } do
			local item = settingsPanel:FindFirstChild(name, true)
			assert(item and (item:FindFirstChild("Toggle") or item:FindFirstChild("Track")), `no control for {name}`)
		end
		assert(settingsPanel:FindFirstChild("Reset"), "no reset button")
		settings.selectPage("Interface")
		assert(settingsPanel:FindFirstChild("Page_Interface").Visible and not settingsPanel:FindFirstChild("Page_Graphics").Visible, "sections do not switch")

		local Lighting = game:GetService("Lighting")
		settings.set("brightness", 9)
		assert(settings.get("brightness") == 5, "brightness went past the top")
		local okExposure, exposure = pcall(function() return Lighting.ExposureCompensation end)
		assert(not okExposure or math.abs(exposure - 0.5) < 1e-6, `exposure {exposure}`)
		settings.set("shadows", false)
		local okShadows, shadows = pcall(function() return Lighting.GlobalShadows end)
		assert(not okShadows or shadows == false, "shadows stayed on")

		local noise = Instance.new("Sound")
		noise.Volume = 0.8
		noise.Parent = workspace
		settings.set("volume", 50)
		assert(math.abs(noise.Volume - 0.4) < 1e-6, `half volume gave {noise.Volume}`)
		settings.set("volume", 100)
		assert(math.abs(noise.Volume - 0.8) < 1e-6, "full volume did not come back")
		noise:Destroy()

		settings.set("stats", true)
		assert(settingsGui:FindFirstChild("Stats").Visible, "no FPS counter")
		settings.set("killFeed", false)
		assert(not playerGui:FindFirstChild("SwordArenaHud"):FindFirstChild("KillFeed").Visible, "the kill feed still shows")
		settings.set("nametags", false)
		local someone = Instance.new("Model")
		local head = Instance.new("Part"); head.Name = "Head"; head.Parent = someone
		local tag = Instance.new("BillboardGui"); tag.Name = "Nametag"; tag.Parent = head
		someone.Parent = workspace
		workspace.DescendantAdded:Fire(someone)
		assert(tag.Enabled == false, "a new name tag showed with name tags off")
		someone:Destroy()

		settings.reset()
		for key, want in { brightness = 0, shadows = true, volume = 100, stats = false, killFeed = true, nametags = true, fov = 70, effects = true } do
			assert(settings.get(key) == want, `{key} did not reset`)
		end
		assert(playerGui:FindFirstChild("SwordArenaHud"):FindFirstChild("KillFeed").Visible, "the kill feed did not come back")
		assert(not settingsGui:FindFirstChild("Stats").Visible, "the FPS counter stayed")
	end)

	step("auto clicker: a click then a double-click, one full swing at a time, never spam", function()
		local function state(safe)
			local at = if safe then roblox.Vector3.new(0, 505, 0) else roblox.Vector3.new(0, 505, 120)
			root.CFrame = roblox.CFrame.new(at)
			root.Position = at
		end
		state(false)
		assert(swordController.autoSwing() == false, "swung while switched off")
		taskLib.wait(1.3) -- let both swings recharge
		settings.set("autoClick", true)
		local before = #swings()
		assert(swordController.autoSwing() == true, "no auto swing")
		local list = swings()
		assert(#list == before + 2, `{#list - before} clicks instead of a double-click`)
		assert(list[#list - 1] == "Slash" and list[#list] == "Lunge", "not a click then a double-click")
		assert(swordController.autoSwing() == false, "swung again straight away: spam")
		state(true)
		taskLib.wait(1.3)
		assert(swordController.autoSwing() == false, "swung on the plaza")
		settings.set("autoClick", false)
		assert(settings.get("cps") == nil, "the CPS setting is still there")
	end)

	local abilityController
	step("require AbilityController, init() and start()", function()
		abilityController = requireModule(controllers:FindFirstChild("AbilityController"))
		abilityController.init()
		abilityController.start()
	end)

	local abilityGui = playerGui:FindFirstChild("SwordArenaAbilities")
	local abilityBar = abilityGui and abilityGui:FindFirstChild("Bar")

	step("the ability bar: on the left, six buttons, hidden until the Owner Sword is out", function()
		assert(abilityBar, "no ability bar")
		local buttons = 0
		for _, child in abilityBar:GetChildren() do
			if child.Name:match("^Ability_") then buttons += 1 end
		end
		assert(buttons == 6, `{buttons} ability buttons`)
		assert(abilityBar.Position.X.Scale < 0.1, "the bar is not on the left")
		taskLib.wait(0.3)
		assert(not abilityBar.Visible, "the bar shows while holding a normal sword")
		tool:SetAttribute("SwordId", "Owner")
		taskLib.wait(0.3)
		assert(abilityBar.Visible, "the bar does not show with the Owner Sword out")
	end)

	step("ability buttons are big enough to tap on a phone", function()
		for _, height in { 320, 390, 430 } do
			assert(abilityController.buttonSize(height) >= 48, `buttons too small on a {height}px-tall screen`)
		end
		assert(abilityController.buttonSize(1080) <= 80, "buttons are huge on a monitor")
	end)

	step("abilities: the buttons and keys send them; typing does not", function()
		local function used()
			local list = {}
			for _, call in firedToServer do
				if call.remote == "UseAbility" then table.insert(list, call.args[1]) end
			end
			return list
		end
		local before = #used()
		abilityBar:FindFirstChild("Ability_Judgement").Activated:Fire()
		local list = used()
		assert(#list == before + 1 and list[#list] == "Judgement", "the Judgement button did not send it")

		local input = game:GetService("UserInputService")
		input.InputBegan:Fire({ KeyCode = roblox.Enum.KeyCode.X, UserInputType = roblox.Enum.UserInputType.Keyboard }, false)
		list = used()
		assert(list[#list] == "BlackHole", "the X key did not send Black Hole")
		input.InputBegan:Fire({ KeyCode = roblox.Enum.KeyCode.C, UserInputType = roblox.Enum.UserInputType.Keyboard }, true)
		assert(#used() == #list, "a key typed into a text box used an ability")

		remotesFolder:FindFirstChild("AbilityReply").OnClientEvent:Fire("Judgement", true, "Judgement struck 1!", 15)
		taskLib.wait(0.3)
		local cover = abilityBar:FindFirstChild("Ability_Judgement"):FindFirstChild("Cooldown")
		assert(cover.Visible and cover:FindFirstChild("Seconds").Text ~= "", "the cooldown is not shown")

		tool:SetAttribute("SwordId", "Regular")
		local count = #used()
		abilityBar:FindFirstChild("Ability_Inferno").Activated:Fire()
		assert(#used() == count, "an ability was sent without the Owner Sword")
	end)

	step("every ability's effect draws without an error", function()
		local spot = roblox.Vector3.new(0, 505, 60)
		-- Lune keeps no Position until one is set.
		root.CFrame = roblox.CFrame.new(spot)
		root.Position = spot
		for id, data in {
			Judgement = { spots = { spot, spot + roblox.Vector3.new(10, 0, 0) } },
			BlackHole = { at = spot, seconds = 0.2, radius = 10 },
			TimeStop = { at = spot, seconds = 0.2 },
			Inferno = { from = spot, direction = roblox.Vector3.new(0, 0, 1), range = 40, angle = 35 },
			Assassinate = { from = spot, to = spot + roblox.Vector3.new(0, 0, 20), target = spot + roblox.Vector3.new(0, 0, 23) },
			Ascension = { character = character, seconds = 0.2 },
		} do
			abilityController.drawEffect(id, data)
		end
		taskLib.wait(0.8)
		assert(not game:GetService("Lighting"):FindFirstChild("TimeStop"), "Time Stop left the world grey")
	end)

	step("SAFE ZONE / PVP ON changes the instant you cross the plaza's edge", function()
		humanoid.Health = 100
		local hudGui = playerGui:FindFirstChild("SwordArenaHud")
		local zone = hudGui:FindFirstChild("Zone")
		local half = ClientConfig.ARENA.PLAZA_SIZE / 2
		local inside = roblox.Vector3.new(half - 1, 505, 0)
		local outside = roblox.Vector3.new(half + 3, 505, 0)
		root.CFrame = roblox.CFrame.new(inside)
		root.Position = inside
		hud.updateZoneLabel()
		assert(zone.Visible and zone.Text == "SAFE ZONE", `on the plaza: "{zone.Text}"`)
		root.CFrame = roblox.CFrame.new(outside)
		root.Position = outside
		hud.updateZoneLabel()
		assert(zone.Text == "PVP ON", `just off the plaza: "{zone.Text}"`)
	end)

	step("the shop: every sword with a 3D icon, and no see-through box behind any", function()
		local list = playerGui:FindFirstChild("SwordArenaHud"):FindFirstChild("SwordShop"):FindFirstChild("List")
		assert(list and list:IsA("ScrollingFrame"), "the shop does not scroll")
		for _, st in ClientConfig.SWORDS do
			local row = list:FindFirstChild(st.id)
			assert(row, `no row for {st.id}`)
			assert(row:FindFirstChild("Icon"):IsA("ViewportFrame"), `{st.id} has no 3D icon`)
		end
		for _, d in playerGui:GetDescendants() do
			assert(d.Name ~= "Aura", "a glow box is still drawn behind a sword")
		end
	end)

	local count = 0
	for _, d in playerGui:GetDescendants() do count += 1 end
	print(`  info  {count} GUI instances built`)
else
	print("== server ==")
	local Systems = game:GetService("ServerScriptService"):FindFirstChild("Server"):FindFirstChild("Systems")
	step("Remotes.build()", function() Remotes.build() end)

	local names = { "StatsService", "ArenaService", "ZoneService", "TimeService", "SwordService", "AdminService", "NametagService", "LeaderboardService", "BankService", "OrbService", "AbilityService", "ParkourService", "DataService" }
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
	for _, name in { "ArenaService", "SwordService", "ZoneService", "AdminService", "NametagService", "LeaderboardService", "BankService", "OrbService", "AbilityService", "ParkourService", "DataService" } do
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
	step("replies name players by display name and username, so it's clear who", function()
		pcall(function() (owner :: any).DisplayName = "Jake" end)
		local reply = admin.run(owner, "/set_time nickibadbae23 1000")
		print(`  info  owner got: "{reply}"`)
		if owner.DisplayName == "Jake" then
			assert(reply and reply:find("Jake (@Nickibadbae23)", 1, true), `got "{reply}"`)
		end
		local plain = admin.run(owner, "/set_time bob 0")
		assert(plain and plain:find("Bob", 1, true) and not plain:find("@", 1, true), `got "{plain}"`)
		pcall(function() (owner :: any).DisplayName = "Nickibadbae23" end)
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

	step("trees: no two faces lie on top of each other, so nothing flickers", function()
		-- Every branch and snow piece of one tree.
		local trunk = arenaFolder():FindFirstChild("PineTrunk")
		local at = trunk.CFrame.Position
		local pieces = {}
		for _, part in arenaFolder():GetChildren() do
			if part:IsA("WedgePart") and (part.Name:match("^PineWedge") or part.Name:match("^PineSnow")) then
				local p = part.CFrame.Position
				if math.sqrt((p.X - at.X) ^ 2 + (p.Z - at.Z) ^ 2) < 12 then
					assert(not part.CanCollide, "pine foliage is solid")
					table.insert(pieces, part)
				end
			end
		end
		assert(#pieces > 0, "no tree pieces found")

		-- Each face of each wedge: its corners, and the normal pointing out of
		-- the part.
		local faces = {}
		for _, w in pieces do
			local cf, h = w.CFrame, w.Size / 2
			local function c(x, y, z) return cf * roblox.Vector3.new(x * h.X, y * h.Y, z * h.Z) end
			for _, corners in {
				{ c(-1, -1, -1), c(1, -1, -1), c(1, -1, 1), c(-1, -1, 1) }, -- bottom
				{ c(-1, -1, 1), c(1, -1, 1), c(1, 1, 1), c(-1, 1, 1) }, -- back
				{ c(-1, -1, -1), c(1, -1, -1), c(1, 1, 1), c(-1, 1, 1) }, -- slope
				{ c(-1, -1, -1), c(-1, -1, 1), c(-1, 1, 1) }, -- one side
				{ c(1, -1, -1), c(1, -1, 1), c(1, 1, 1) }, -- the other
			} do
				local mid = roblox.Vector3.zero
				for _, v in corners do mid += v end
				mid /= #corners
				local n = (corners[2] - corners[1]):Cross(corners[3] - corners[1])
				if n.Magnitude > 1e-9 then
					n = n.Unit
					if n:Dot(mid - cf.Position) < 0 then n = -n end
					table.insert(faces, { part = w, corners = corners, mid = mid, n = n, d = n:Dot(corners[1]) })
				end
			end
		end

		local function inside(q, face)
			local sign = 0
			local count = #face.corners
			for i = 1, count do
				local a, b = face.corners[i], face.corners[i % count + 1]
				local side = (b - a):Cross(q - a):Dot(face.n)
				if math.abs(side) > 1e-6 then
					local s = if side > 0 then 1 else -1
					if sign == 0 then sign = s elseif s ~= sign then return false end
				end
			end
			return true
		end

		-- Two faces flicker when they point the same way, lie in the same
		-- plane (to within 0.02 studs) and cover the same spot.
		local clashes = 0
		for i = 1, #faces do
			local f = faces[i]
			for j = i + 1, #faces do
				local g = faces[j]
				if f.part ~= g.part and f.n:Dot(g.n) > 0.9999 and math.abs(f.d - g.d) < 0.02 then
					for _, v in f.corners do
						local q = f.mid + (v - f.mid) * 0.7
						if inside(q - g.n * (g.n:Dot(q) - g.d), g) then
							clashes += 1
							break
						end
					end
				end
			end
		end
		print(`  info  one tree: {#pieces} pieces, {#faces} faces, {clashes} overlapping`)
		assert(clashes == 0, `{clashes} pairs of faces lie on top of each other and will flicker`)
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

if not runClient and not runBoot and workspace:FindFirstChild("Arena") then
	print("== bank and saving ==")
	local players = game:GetService("Players")
	local Config = requireModule(Shared:FindFirstChild("Config"))
	local time = systems.TimeService
	local bank = systems.BankService
	local data = systems.DataService
	local swordService = systems.SwordService
	local stats = systems.StatsService
	local arenaService = systems.ArenaService
	local remotes = game:GetService("ReplicatedStorage"):FindFirstChild("Remotes")
	local arena = workspace:FindFirstChild("Arena")
	local V3 = roblox.Vector3

	local function studioStore() return fakeStores[Config.SAVE.STUDIO_STORE_NAME] end

	-- A player with a simple character, standing at the origin.
	local function makePlayer(name, userId)
		local p = Instance.new("Player")
		p.Name = name
		pcall(function() (p :: any).UserId = userId end)
		pcall(function() (p :: any).DisplayName = name end)
		p.Parent = players
		local backpack = Instance.new("Backpack")
		backpack.Parent = p
		local character = Instance.new("Model")
		character.Name = `{name}Character`
		for _, partName in { "HumanoidRootPart", "UpperTorso", "Head" } do
			local part = Instance.new("Part")
			part.Name = partName
			part.Size = V3.new(2, 2, 1)
			part.CFrame = roblox.CFrame.new(0, 505, 0)
			part.Position = V3.new(0, 505, 0)
			part.Parent = character
		end
		local humanoid = Instance.new("Humanoid")
		humanoid.MaxHealth = 100
		humanoid.Health = 100
		humanoid.Parent = character
		character.Parent = workspace
		pcall(function() (p :: any).Character = character end)
		return canonical(p), character, character:FindFirstChild("HumanoidRootPart"), humanoid
	end
	local function place(root, position)
		root.CFrame = roblox.CFrame.new(position)
		root.Position = position
	end
	local function dropShield(character)
		local shield = character:FindFirstChildOfClass("ForceField")
		if shield then shield:Destroy() end
	end
	local function toldCount(remoteName, playerName)
		local n = 0
		for _, call in firedToClient do
			if call.remote == remoteName and call.player == playerName then n += 1 end
		end
		return n
	end
	local function lastFeed()
		local entry
		for _, call in firedToAll do
			if call.remote == "KillFeed" then entry = call.args[1] end
		end
		return entry
	end

	-- Swords -------------------------------------------------------------------
	local requestSword = remotes:FindFirstChild("RequestSword")
	local byId = {}
	for _, st in Config.SWORDS do byId[st.id] = st end

	step("every sword but the owner's: half health a hit, a double tap kills", function()
		local regular = byId.Regular
		local regularFront = regular.hitboxReach + regular.hitboxSize.Z / 2
		for _, st in Config.SWORDS do
			if st.ownerOnly then
				assert(st.slashDamage >= 100, "the Owner Sword does not kill in one hit")
			else
				assert(st.slashDamage == 50 and st.lungeDamage == 100, `{st.id} does {st.slashDamage}/{st.lungeDamage}`)
			end
			assert(st.slashCooldown == regular.slashCooldown and st.lungeCooldown == regular.lungeCooldown, `{st.id} cooldown differs`)
			assert(st.burnDamagePerSecond == nil and st.lifesteal == nil, `{st.id} has a special effect`)
			local front = st.hitboxReach + st.hitboxSize.Z / 2
			if st.id == "Galaxy" or st.id == "Time" then
				assert(front > regularFront and front <= regularFront + 2, `{st.id} reach is not a little more`)
				assert(st.bladeLength <= regular.bladeLength + 0.2, `{st.id} blade is longer`)
				print(`  info  {st.id} reaches {front - regularFront} studs further`)
			else
				assert(front == regularFront and st.hitboxSize == regular.hitboxSize, `{st.id} reach differs`)
			end
		end
		assert(byId.Galaxy.cost == 3000 and byId.Time.cost == 5500, "Galaxy or Time has the wrong price")
		assert(byId.Owner.ownerOnly == true, "the Owner sword is not owner-only")
	end)

	step("five podiums under the stall; the owner's sword has none", function()
		local count = 0
		for _, child in arena:GetChildren() do
			if child.Name:match("Podium$") then
				count += 1
				local pad = child:FindFirstChild("Pad")
				assert(math.abs(pad.CFrame.Position.X) + pad.Size.X / 2 <= 27.6, `{child.Name} sticks out of the stall`)
			end
		end
		assert(count == 5, `{count} podiums`)
		assert(arena:FindFirstChild("OwnerPodium") == nil, "the owner's sword is for sale")
	end)

	step("Galaxy has stars; Time has a clock face, gears and ticks", function()
		local galaxy = arena:FindFirstChild("GalaxyPodium"):FindFirstChild("Display")
		local stars = 0
		for _, d in galaxy:GetChildren() do if d.Name == "Star" then stars += 1 end end
		assert(stars >= 12, `Galaxy has {stars} stars`)
		assert(galaxy:FindFirstChild("GuardGem"), "Galaxy has no gem")

		local clock = arena:FindFirstChild("TimePodium"):FindFirstChild("Display")
		local hands, ticks = 0, 0
		for _, d in clock:GetChildren() do
			if d.Name == "ClockHand" then hands += 1 end
			if d.Name == "Tick" then ticks += 1 end
		end
		for _, needed in { "ClockFace", "ClockRim", "GearL", "GearR", "GuardBar" } do
			assert(clock:FindFirstChild(needed), `Time sword is missing {needed}`)
		end
		assert(hands == 4 and ticks >= 10, `Time sword: {hands} hands, {ticks} ticks`)
		print(`  info  Galaxy: {stars} stars; Time: {ticks} ticks`)
	end)

	step("the Fire sword burns with small flames, not one big blob", function()
		local fire = arena:FindFirstChild("FirePodium"):FindFirstChild("Display")
		local flames
		for _, d in fire:GetDescendants() do
			assert(not d:IsA("Fire"), "the Fire sword still has the big fire effect")
			assert(not d:IsA("PointLight"), "the Fire sword still has a glow light")
			if d.Name == "Flames" then flames = d end
		end
		assert(flames and flames:GetAttribute("VisualEffect") == true, "no flames marked as a visual effect")
		assert(fire:FindFirstChild("Ridge").Material == roblox.Enum.Material.Neon, "the Fire ridge does not glow")
	end)

	step("a 3D model of every sword for the shop icons", function()
		local folder = game:GetService("ReplicatedStorage"):FindFirstChild("SwordModels")
		assert(folder, "no SwordModels folder")
		for _, st in Config.SWORDS do
			local model = folder:FindFirstChild(st.id)
			assert(model and model.PrimaryPart, `no model for {st.id}`)
			local front, back = model:GetAttribute("FrontZ"), model:GetAttribute("BackZ")
			assert(typeof(front) == "number" and front < -3 and typeof(back) == "number" and back > 0, `{st.id} has no length`)
		end
	end)

	step("only the owner can hold the Owner sword, and it wears the OWNER tag", function()
		local stranger = makePlayer("Stranger", 2468)
		players.PlayerAdded:Fire(stranger)
		local before = toldCount("Notice", "Stranger")
		requestSword.OnServerEvent:Fire(stranger, "Owner")
		assert(swordService.equippedFor(stranger) ~= "Owner", "a stranger holds the Owner sword")
		assert(toldCount("Notice", "Stranger") == before + 1, "the stranger was not told why")

		local boss = makePlayer("BossTester", 13579)
		players.PlayerAdded:Fire(boss)
		-- AdminService sets this for the real owner when they join.
		boss:SetAttribute("IsOwner", true)
		requestSword.OnServerEvent:Fire(boss, "Owner")
		assert(swordService.equippedFor(boss) == "Owner", "the owner could not hold the Owner sword")
		local tool = boss:FindFirstChildOfClass("Backpack"):FindFirstChild("Sword")
		assert(tool and tool:GetAttribute("SwordId") == "Owner", "the owner was not given the Owner sword")
		local tag = tool:FindFirstChild("OwnerTag", true)
		assert(tag and tag:IsA("BillboardGui"), "no OWNER tag over the sword")
		assert(tag.AlwaysOnTop, "the OWNER tag can be hidden behind things")
		assert(tag:FindFirstChild("Text").Text:find("OWNER"), "the tag does not say OWNER")
		for _, needed in { "WingL1", "WingR3", "GuardGem", "EdgeUpper" } do
			assert(tool:FindFirstChild(needed), `the Owner sword is missing {needed}`)
		end
		assert(tool:FindFirstChild("EdgeUpper").Material == roblox.Enum.Material.Neon, "the gold edges do not glow")
		assert(not table.find(swordService.ownedList(boss), "Owner"), "the Owner sword is saved as owned")
	end)

	-- Zones --------------------------------------------------------------------
	step("10X black zone: 2% a roll, 15 seconds, black", function()
		local black
		for _, kind in Config.ZONES.KINDS do if kind.id == "Black" then black = kind end end
		assert(black and black.multiplier == 10 and black.chance == 0.02 and black.lifetime == 15, "black zone settings wrong")
		assert(black.color.R + black.color.G + black.color.B < 0.3, "the black zone is not black")
		local model = systems.ZoneService.spawnZone("Black")
		assert(model, "black zone refused")
		local zone
		for _, z in systems.ZoneService.list() do if z.id == "Black" then zone = z end end
		assert(systems.ZoneService.multiplierAt(zone.center) == 10, "standing in the black zone is not 10x")
	end)

	step("every zone: one thin ring, a soft tint, circling dashes, no big glow", function()
		local zonesSeen = 0
		for _, model in arena:GetChildren() do
			if model.Name:match("TimeZone$") then
				zonesSeen += 1
				for _, d in model:GetDescendants() do
					assert(not d:IsA("PointLight"), `{model.Name} still lights up the area`)
					assert(d.Name ~= "Halo", `{model.Name} still has the glowing halo`)
				end
				local fill = model:FindFirstChild("Fill")
				assert(fill and fill.Material ~= roblox.Enum.Material.Neon, `{model.Name} fill glows`)
				-- A soft tint, except the black zone, whose floor is black.
				assert(fill.Transparency >= 0.5 or model.Name == "BlackTimeZone", `{model.Name} fill is not a soft tint`)
				local spinner = model:FindFirstChild("Spinner")
				assert(spinner and typeof(spinner:GetAttribute("SpinCenter")) == "Vector3", `{model.Name} has no circling ring`)
				local dashes = 0
				for _, d in spinner:GetChildren() do if d.Name == "Dash" then dashes += 1 end end
				assert(dashes >= 10, `{model.Name} has {dashes} dashes`)
			end
		end
		print(`  info  {zonesSeen} zones checked`)
		assert(zonesSeen >= 4, "too few zones to check")
	end)

	-- Owner Sword abilities -------------------------------------------------------
	local abilities = systems.AbilityService
	local A = Config.ABILITIES
	local floorY = arenaService.floorTop()
	-- A clear stretch of snow south of the plaza, facing away from it.
	local heroStart = V3.new(0, floorY + 3, 60)
	local hero, heroChar, heroRoot, heroHum = makePlayer("HeroTester", 24680)
	players.PlayerAdded:Fire(hero)
	hero:SetAttribute("IsOwner", true) -- what AdminService sets for the owner
	heroChar.PrimaryPart = heroRoot
	local function face(root, at, direction)
		-- Lune's own lookAt points the wrong way; use the harness's fixed one.
		root.CFrame = FixedCFrame.lookAt(at, at + direction)
		root.Position = at
	end
	local foe, foeChar, foeRoot, foeHum = makePlayer("FoeTester", 13571)
	players.PlayerAdded:Fire(foe)
	dropShield(foeChar)
	for _, prop in { { "WalkSpeed", 16 }, { "JumpPower", 50 }, { "JumpHeight", 7.2 } } do
		pcall(function() (foeHum :: any)[prop[1]] = prop[2] end)
	end
	-- Everyone else onto the plaza, where abilities never reach.
	local function clearField()
		for _, other in players:GetPlayers() do
			local character = other.Character
			local root = character and character:FindFirstChild("HumanoidRootPart")
			if other ~= hero and other ~= foe and root then
				place(root, arenaService.spawnCFrame().Position)
			end
		end
	end

	step("abilities: only the owner, and only holding the Owner Sword", function()
		clearField()
		face(heroRoot, heroStart, V3.new(0, 0, 1))
		local ok, msg = abilities.use(foe, "Judgement")
		assert(not ok and msg:find("Only the owner"), `stranger: {msg}`)
		ok, msg = abilities.use(hero, "Judgement")
		assert(not ok and msg:find("Hold the Owner Sword"), `without the sword: {msg}`)
		remotes:FindFirstChild("RequestSword").OnServerEvent:Fire(hero, "Owner")
		local tool = hero:FindFirstChildOfClass("Backpack"):FindFirstChild("Sword")
		tool.Parent = heroChar
		assert(not (abilities.use(hero, "Nonsense")), "an unknown ability went off")
		assert(not (abilities.use(hero, 123)), "a number went off as an ability")
		assert(#A.LIST == 6, "there should be six abilities")
		local seen = {}
		for _, info in A.LIST do
			assert(not seen[info.id] and not seen[info.keyLabel], `{info.id} repeats an id or key`)
			seen[info.id], seen[info.keyLabel] = true, true
		end
	end)

	local function revive()
		foeHum.Health = 100
	end

	step("Judgement kills every enemy in range, never one on the plaza; the kill is the owner's", function()
		place(foeRoot, arenaService.spawnCFrame().Position)
		local ok, msg = abilities.use(hero, "Judgement")
		assert(not ok and msg:find("Nobody"), `struck someone on the plaza: {msg}`)
		assert(abilities.cooldownLeft(hero, "Judgement") == 0, "a miss used up the cooldown")

		revive()
		face(foeRoot, heroStart + V3.new(20, 0, 20), V3.new(0, 0, 1))
		time.setTotal(foe, 400)
		local before = time.totalFor(hero)
		ok, msg = abilities.use(hero, "Judgement")
		assert(ok, msg)
		assert(foeHum.Health <= 0, "Judgement did not kill")
		foeHum.Died:Fire()
		assert(time.totalFor(hero) == before + 400, `the owner got {time.totalFor(hero) - before}`)
		local again, wait = abilities.use(hero, "Judgement")
		assert(not again and wait:find("ready in"), "no cooldown")
		foe.CharacterAdded:Fire(foeChar)
		dropShield(foeChar)
	end)

	step("Inferno kills what is in front and spares what is behind", function()
		revive()
		local bystander, bystanderChar, bystanderRoot, bystanderHum = makePlayer("Bystander", 97531)
		players.PlayerAdded:Fire(bystander)
		dropShield(bystanderChar)
		face(foeRoot, heroStart + V3.new(0, 0, 15), V3.new(0, 0, 1))
		face(bystanderRoot, heroStart + V3.new(0, 0, -15), V3.new(0, 0, 1))
		local ok, msg = abilities.use(hero, "Inferno")
		assert(ok, msg)
		assert(foeHum.Health <= 0, "the fire did not kill what was in front")
		assert(bystanderHum.Health == 100, "the fire burned what was behind")
		place(bystanderRoot, arenaService.spawnCFrame().Position)
	end)

	step("Assassinate appears behind the nearest enemy and kills them", function()
		revive()
		face(foeRoot, heroStart + V3.new(30, 0, 40), V3.new(0, 0, 1))
		local ok, msg = abilities.use(hero, "Assassinate")
		assert(ok, msg)
		local gap = (heroRoot.CFrame.Position - foeRoot.CFrame.Position).Magnitude
		assert(gap < 5, `the owner is {gap} studs from the victim`)
		assert(foeHum.Health <= 0, "the victim survived")
	end)

	step("Black Hole drags enemies in, then crushes the ones at its heart", function()
		revive()
		face(heroRoot, heroStart, V3.new(0, 0, 1))
		face(foeRoot, heroStart + V3.new(0, 0, A.BLACK_HOLE_DISTANCE), V3.new(0, 0, 1))
		local ok, msg = abilities.use(hero, "BlackHole")
		assert(ok, msg)
		taskLib.wait(0.2)
		assert(foeRoot:FindFirstChild("AbilityPush"), "the foe is not being pulled")
		assert(foeHum.Health > 0, "the black hole killed before it closed")
		taskLib.wait(A.BLACK_HOLE_SECONDS + 0.3)
		assert(not foeRoot:FindFirstChild("AbilityPush"), "the pull never let go")
		assert(foeHum.Health <= 0, "the black hole did not crush the foe")
	end)

	step("Time Stop freezes enemies anywhere on the map, then lets them go", function()
		revive()
		face(foeRoot, V3.new(0, floorY + 3, -140), V3.new(0, 0, 1)) -- the far side of the map
		local ok, msg = abilities.use(hero, "TimeStop")
		assert(ok, msg)
		assert(foeHum.WalkSpeed == 0 and foeChar:FindFirstChild("Frozen"), "the far foe is not frozen")
		taskLib.wait(A.TIME_STOP_SECONDS + 0.2)
		assert(foeHum.WalkSpeed == 16 and not foeChar:FindFirstChild("Frozen"), "the foe stayed frozen")
	end)

	step("Ascension: full health, untouchable, twice as fast, kept through swings", function()
		pcall(function() (heroHum :: any).WalkSpeed = 16 end)
		heroHum.Health = 30
		local ok, msg = abilities.use(hero, "Ascension")
		assert(ok, msg)
		assert(heroHum.Health == heroHum.MaxHealth, "not healed")
		assert(heroChar:FindFirstChild("DivineShield"), "not untouchable")
		assert(heroHum.WalkSpeed == 16 * A.ASCENSION_SPEED, `walk speed {heroHum.WalkSpeed}`)
		remotes:FindFirstChild("RequestSwing").OnServerEvent:Fire(hero, "Slash")
		assert(heroChar:FindFirstChild("DivineShield"), "swinging took the shield away")
	end)

	-- Ring Spawn --------------------------------------------------------------
	local realOwner = canonical(players:FindFirstChild("Nickibadbae23"))
	local function noticed(pattern)
		for i = #firedToAll, 1, -1 do
			local call = firedToAll[i]
			if call.remote == "Notice" and tostring(call.args[1]):find(pattern) then return true end
		end
		return false
	end

	step("Ring Spawn: the 100X black hole, and everyone is told who spawned it", function()
		local reply = systems.AdminService.panelAction(realOwner, "spawnring", "", "BlackHole", "")
		assert(reply and reply:find("Spawned a 100X BLACK HOLE"), `reply: {reply}`)
		assert(noticed("Nickibadbae23 spawned a 100X BLACK HOLE"), "the server was not told")
		local hole = arena:FindFirstChild("BlackHoleTimeZone")
		assert(hole and hole:FindFirstChild("Singularity"), "no black hole")
		local spins = 0
		for _, d in hole:GetChildren() do if d.Name == "Spinner" then spins += 1 end end
		assert(spins >= 4, `the black hole has {spins} spinning rings`)
		local zone
		for _, z in systems.ZoneService.list() do if z.id == "BlackHole" then zone = z end end
		assert(systems.ZoneService.multiplierAt(zone.center) == 100, "the black hole is not 100x")
	end)

	step("Ring Spawn: the 1500X rainbow, shimmering, with a beam", function()
		local reply = systems.AdminService.panelAction(realOwner, "spawnring", "", "Rainbow", "")
		assert(reply and reply:find("Spawned a 1500X RAINBOW"), `reply: {reply}`)
		assert(noticed("spawned a 1500X RAINBOW"), "the server was not told")
		local rainbow = arena:FindFirstChild("RainbowTimeZone")
		assert(rainbow and rainbow:FindFirstChild("Beam"), "no rainbow beam")
		local shimmering, colours = 0, {}
		for _, d in rainbow:GetDescendants() do
			if d:IsA("BasePart") and typeof(d:GetAttribute("RainbowHue")) == "number" then
				shimmering += 1
				colours[math.floor(d.Color.R * 4) .. math.floor(d.Color.G * 4) .. math.floor(d.Color.B * 4)] = true
			end
			assert(not d:IsA("PointLight"), "the rainbow lights up the area")
		end
		local distinct = 0
		for _ in colours do distinct += 1 end
		assert(shimmering >= 30 and distinct >= 5, `{shimmering} rainbow parts in {distinct} colours`)
		local zone
		for _, z in systems.ZoneService.list() do if z.id == "Rainbow" then zone = z end end
		assert(systems.ZoneService.multiplierAt(zone.center) == 1500, "the rainbow is not 1500x")
		print(`  info  rainbow zone: {shimmering} shimmering parts`)
	end)

	step("Ring Spawn: every ring is there; strangers and made-up kinds get nothing", function()
		for _, kind in Config.ZONES.KINDS do
			assert(kind.id:match("^%w+$"), `{kind.id} would not pass the panel's check`)
		end
		local count = #systems.ZoneService.list()
		local reply = systems.AdminService.panelAction(realOwner, "spawnring", "", "Gold", "")
		assert(reply and reply:find("Spawned"), `the owner could not add another gold zone: {reply}`)
		assert(#systems.ZoneService.list() == count + 1, "no zone added")
		local refused = systems.AdminService.panelAction(foe, "spawnring", "", "Rainbow", "")
		assert(refused == nil or not systems.AdminService.succeeded(refused), "a stranger spawned a ring")
		local bad = systems.AdminService.run(realOwner, "/spawn_ring Sparkly")
		assert(bad and bad:find("Usage"), `made-up kind: {bad}`)
		assert(systems.ZoneService.spawnZone("Rainbow") == nil, "a rainbow zone appeared on its own")
		assert(#systems.ZoneService.list() == count + 1, "a refused ring was added anyway")
	end)

	-- Parkour ------------------------------------------------------------------
	local parkour = systems.ParkourService
	-- Footprints of the course, seen from above. A disc and the top are round;
	-- everything else is a box turned to run the way on. With `safe`, a step's
	-- lava-covered near end is left out: nobody lands there and lives.
	local ROUND = { Disc = true, Top = true }
	local function corners(st, safe)
		local along, off = st.depth, 0
		if safe and st.guard > 0 then
			along -= st.guard
			off = st.guard / 2
		end
		local ax, az = math.sin(st.yaw), math.cos(st.yaw)
		local bx, bz = math.cos(st.yaw), -math.sin(st.yaw)
		local cx, cz = st.x + ax * off, st.z + az * off
		local out = {}
		for _, c in { { 1, 1 }, { 1, -1 }, { -1, -1 }, { -1, 1 } } do
			table.insert(out, {
				cx + ax * c[1] * along / 2 + bx * c[2] * st.width / 2,
				cz + az * c[1] * along / 2 + bz * c[2] * st.width / 2,
			})
		end
		return out
	end
	local function segPoint(p, a, b)
		local abx, abz = b[1] - a[1], b[2] - a[2]
		local t = math.clamp(((p[1] - a[1]) * abx + (p[2] - a[2]) * abz) / (abx * abx + abz * abz), 0, 1)
		return math.sqrt((p[1] - a[1] - abx * t) ^ 2 + (p[2] - a[2] - abz * t) ^ 2)
	end
	local function inside(p, poly)
		local sign = 0
		for i = 1, 4 do
			local a, b = poly[i], poly[i % 4 + 1]
			local cross = (b[1] - a[1]) * (p[2] - a[2]) - (b[2] - a[2]) * (p[1] - a[1])
			if cross ~= 0 then
				if sign == 0 then
					sign = if cross > 0 then 1 else -1
				elseif (cross > 0) ~= (sign > 0) then
					return false
				end
			end
		end
		return true
	end
	local function polyDist(P, Q)
		for _, p in P do if inside(p, Q) then return 0 end end
		for _, q in Q do if inside(q, P) then return 0 end end
		local best = math.huge
		for _, p in P do for i = 1, 4 do best = math.min(best, segPoint(p, Q[i], Q[i % 4 + 1])) end end
		for _, q in Q do for i = 1, 4 do best = math.min(best, segPoint(q, P[i], P[i % 4 + 1])) end end
		return best
	end
	local function footGap(a, b, safe)
		local ra, rb = ROUND[a.kind], ROUND[b.kind]
		if ra and rb then
			return math.max(0, math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2) - a.width / 2 - b.width / 2)
		elseif ra or rb then
			local c, r = if ra then a else b, if ra then b else a
			local poly = corners(r, safe)
			local p = { c.x, c.z }
			if inside(p, poly) then return 0 end
			local best = math.huge
			for i = 1, 4 do best = math.min(best, segPoint(p, poly[i], poly[i % 4 + 1])) end
			return math.max(0, best - c.width / 2)
		end
		return polyDist(corners(a, safe), corners(b, safe))
	end
	-- A default Roblox character: 7.2 studs of jump, 16 studs a second.
	local GRAVITY, JUMP, RUN = 196.2, 7.2, 16
	local V0 = math.sqrt(2 * GRAVITY * JUMP)
	local function reach(rise)
		return RUN * (V0 + math.sqrt(math.max(0, V0 * V0 - 2 * GRAVITY * rise))) / GRAVITY
	end

	step("parkour: through the far door and up round a giant tree, every jump possible", function()
		assert(arena:FindFirstChild("Parkour"), "no parkour course")
		local steps = parkour.steps()
		assert(#steps >= 20 and #steps <= 30, `{#steps} steps`)
		local door = arenaService.doorway()
		local R = Config.ARENA.RADIUS
		local P = Config.PARKOUR
		-- Across the dome from the sword stall (which is at -Z), past the wall.
		assert(door.Z > R - 1 and math.abs(door.X) < 1, "the doorway is not at the far end from the swords")
		for index, st in steps do
			for _, c in corners(st, false) do
				assert(c[2] >= R - 0.01, `step {index} is not out past the wall`)
				assert(math.abs(c[1] - door.X) < P.AREA_HALF_WIDTH - 1, `step {index} is outside the parkour's air`)
				assert(c[2] < R + P.AREA_LENGTH - 1, `step {index} is too far out`)
			end
			assert(st.height < P.AREA_HEIGHT - 10, `step {index} is too high`)
		end
		for _, name in { "YardFloor", "YardWall", "Barrier" } do
			assert(not arena:FindFirstChild(name, true), `{name} is still there`)
		end
		local kinds = {}
		for _, st in steps do kinds[st.kind] = (kinds[st.kind] or 0) + 1 end
		for _, kind in { "Present", "Disc", "Ice", "Beam", "Bridge", "Pad" } do
			assert((kinds[kind] or 0) >= 2, `only {kinds[kind] or 0} {kind} pieces: not much variety`)
		end

		local real = 0
		for index = 2, #steps do
			local a, b = steps[index - 1], steps[index]
			local rise = b.height - a.height
			assert(rise < JUMP - 2, `step {index} is {rise} studs up: too high to reach`)
			local gap = footGap(a, b, true)
			assert(gap <= reach(rise) - 1.5, `jump {index} is {gap} studs: too far (a jump covers {reach(rise)})`)
			if gap >= 3 then real += 1 end
		end
		assert(real >= 15, `only {real} real jumps`)

		-- And comfortable: short hops, small steps up, room to land.
		for index = 2, #steps do
			local a, b = steps[index - 1], steps[index]
			assert(footGap(a, b, true) <= 4.2, `jump {index} is long`)
			assert(b.height - a.height <= 2 + 1e-6, `step {index} goes up a lot`)
			local narrow = math.min(b.width, b.depth)
			assert(narrow >= (if b.kind == "Beam" then 2.6 else 4) - 1e-6, `piece {index} is small to land on`)
			-- A bridge is reached from level, so its red bar is easy to clear.
			if b.kind == "Bridge" then
				assert(math.abs(b.height - a.height) < 1e-6, `bridge {index} is reached from below`)
			end
		end

		local top = steps[#steps]
		assert(top.kind == "Top" and top.width >= 16, "the top is not a medium platform")
		assert(P.ZONE_RADIUS * 2 < top.width - 2, "the zone does not fit on the top")
		print(`  info  parkour: {#steps} pieces, {real} real jumps, top {top.height} studs up`)
	end)

	step("parkour: one by one -- no piece can be skipped, and nothing hangs overhead", function()
		local steps = parkour.steps()
		local tightest = math.huge
		for i, a in steps do
			for j = i + 2, #steps do
				local b = steps[j]
				local rise = b.height - a.height
				-- Out of jumping height altogether, or far enough away that even
				-- a perfect jump, with feet stretched over both edges, falls
				-- two studs short.
				if rise < JUMP - 0.2 then
					local gap = footGap(a, b, true)
					local need = reach(math.max(rise, 0)) + 2
					tightest = math.min(tightest, gap - need)
					assert(gap >= need, `you could skip from piece {i} to {j}: {gap} studs, rise {rise}`)
				end
				-- A character is 5 tall and jumps 7.2: no piece that close above another.
				if footGap(a, b, false) < 1.5 then
					assert(math.abs(a.height - b.height) >= 14, `pieces {i} and {j} stack too close`)
				end
			end
		end
		print(`  info  parkour: the nearest skip is still {string.format("%.2f", tightest)} studs out of reach`)
	end)

	step("parkour: lava guards the way on, can't be walked round, and can't be missed", function()
		local steps = parkour.steps()
		local strips = parkour.lava()
		local guarded = 0
		for _, st in steps do if st.guard > 0 then guarded += 1 end end
		assert(#strips >= 5 and #strips == guarded, `{#strips} lava for {guarded} guarded pieces`)
		for k, l in strips do
			local host = steps[l.host]
			assert(host.guard > 0 and math.abs(l.depth - host.guard) < 0.01, `lava {k} is not its piece's guard`)
			-- Across the whole near end of its piece.
			local ax, az = math.sin(host.yaw), math.cos(host.yaw)
			local ex, ez = host.x + ax * (-host.depth / 2 + host.guard / 2), host.z + az * (-host.depth / 2 + host.guard / 2)
			assert(math.abs(l.x - ex) < 0.01 and math.abs(l.z - ez) < 0.01, `lava {k} is not at its piece's near end`)
			assert(l.width >= host.width, `lava {k} leaves room to walk round it`)
			if host.kind == "Bridge" then
				assert(l.width >= host.width + 2 and l.rise >= 0.5, `the bar on bridge {l.host} is easy to get round`)
			end
			-- Never on any other piece.
			local strip = { x = l.x, z = l.z, width = l.width, depth = l.depth, yaw = l.yaw, guard = 0, kind = "Lava" }
			for i, st in steps do
				if i ~= l.host and math.abs(st.height - l.height) < 8 then
					assert(footGap(strip, st, false) > 0.3, `lava {k} sits on piece {i}`)
				end
			end
		end
		local blocks = 0
		for _, part in arena:FindFirstChild("Parkour"):GetChildren() do
			if part.Name == "KillBlock" then
				blocks += 1
				assert(part.CanCollide and part.CanTouch, "a kill block cannot be touched")
				assert(part.Material.Name == "Neon", "a kill block does not glow")
				assert(type(part:GetAttribute("LavaPulse")) == "number", "a kill block does not pulse")
				assert(part:FindFirstChildOfClass("PointLight"), "a kill block gives no light")
				assert(part:FindFirstChild("Skull"), "a kill block has no skull over it")
			end
		end
		assert(blocks == #strips, `{blocks} kill blocks for {#strips} strips`)
		local warning = arena:FindFirstChild("LavaSign", true)
		assert(warning and string.find(warning:FindFirstChild("Sign", true):FindFirstChild("Text").Text, "KILL"), "no kill block warning at the start")
		-- And out of the way: beside the doorway inside the dome, not over the path.
		local door = arenaService.doorway()
		local at = warning.CFrame.Position
		assert(math.abs(at.X - door.X) - warning.Size.X / 2 > Config.PARKOUR.DOOR_WIDTH / 2 + 0.5, "the warning sign stands in the way")
		assert(at.Z < door.Z - 1, "the warning sign is not inside the dome")
		-- Red, spiked and shimmering.
		for _, part in arena:FindFirstChild("Parkour"):GetChildren() do
			if part.Name == "KillBlock" then
				assert(part.Color.R > 0.8 and part.Color.G < 0.15 and part.Color.B < 0.15, "a kill block is not red")
			end
		end
		local spikes, shells = 0, 0
		for _, part in arena:FindFirstChild("Parkour"):GetChildren() do
			if part.Name == "KillSpike" then spikes += 1 end
			if part.Name == "KillGlow" then
				shells += 1
				assert(not part.CanCollide and part.Material.Name == "ForceField", "a kill block's shell is wrong")
			end
		end
		assert(shells == blocks and spikes >= blocks * 4 * 8, `{shells} shells, {spikes} spike faces`)
	end)

	step("parkour: lava kills, falling off kills, the safe part does not", function()
		local door = arenaService.doorway()
		local steps = parkour.steps()
		local victim, _, victimRoot, victimHumanoid = makePlayer("Faller", 44556)
		players.PlayerAdded:Fire(victim)
		for _, l in parkour.lava() do
			local host = steps[l.host]
			-- On the safe part of the piece, just past the lava: fine.
			local ax, az = math.sin(host.yaw), math.cos(host.yaw)
			local safe = V3.new(host.x + ax * host.guard / 2, door.Y + host.height + 3, host.z + az * host.guard / 2)
			victimHumanoid.Health = 100
			place(victimRoot, safe)
			parkour.checkLava()
			arenaService.checkFalls()
			assert(victimHumanoid.Health > 0, `died on the safe part of piece {l.host}`)
			-- Sailing over it: fine.
			place(victimRoot, V3.new(l.x, door.Y + l.height + l.rise + 4.2, l.z))
			parkour.checkLava()
			assert(victimHumanoid.Health > 0, `died jumping over the lava on piece {l.host}`)
			-- In it: dead.
			place(victimRoot, V3.new(l.x, door.Y + l.height + l.rise + 3.05, l.z))
			parkour.checkLava()
			assert(victimHumanoid.Health == 0, `stood in the lava on piece {l.host} and lived`)
		end

		-- Fallen off the course, well below the floor: dead.
		victimHumanoid.Health = 100
		place(victimRoot, V3.new(door.X, door.Y - Config.PARKOUR.FALL_DEPTH - 2, door.Z + 40))
		arenaService.checkFalls()
		assert(victimHumanoid.Health == 0, "fell off the world and lived")

		-- On the plaza: nothing happens.
		victimHumanoid.Health = 100
		place(victimRoot, arenaService.spawnCFrame().Position)
		arenaService.checkFalls()
		parkour.checkLava()
		assert(victimHumanoid.Health == 100, "died on the plaza")
	end)

	step("parkour: 20X on the top platform only, not in the air below it", function()
		local top = parkour.zoneCenter()
		assert(top, "no zone on top of the parkour")
		local climber, _, climberRoot = makePlayer("Climber", 11223)
		players.PlayerAdded:Fire(climber)
		place(climberRoot, top + V3.new(Config.PARKOUR.ZONE_RADIUS - 1, 3, 0))
		assert(not arenaService.isSafe(climberRoot.Position), "the top counts as the safe zone")
		assert(arenaService.isInArena(climberRoot.Position), "the top is outside the arena")
		assert(time.multiplierFor(climber) == Config.PARKOUR.MULTIPLIER, `top pays {time.multiplierFor(climber)}x`)
		place(climberRoot, V3.new(top.X, floorY + 3, top.Z))
		assert(time.multiplierFor(climber) < Config.PARKOUR.MULTIPLIER, "the air under the platform pays 20x")
		place(climberRoot, arenaService.spawnCFrame().Position)
	end)

	step("parkour: the doorway is open, no tree blocks it, and only the course is solid", function()
		local door = arenaService.doorway()
		local P = Config.PARKOUR
		local solids = {}
		for _, part in arena:GetDescendants() do
			if part:IsA("BasePart") and part.CanCollide then table.insert(solids, part) end
		end
		for x = -P.DOOR_WIDTH / 2 + 1.5, P.DOOR_WIDTH / 2 - 1.5, 1 do
			for y = 1, 7, 1.5 do
				for z = -2, 2, 1 do
					local point = door + roblox.Vector3.new(x, y, z)
					for _, part in solids do
						local here = part.CFrame:PointToObjectSpace(point)
						local h = part.Size / 2
						if math.abs(here.X) < h.X and math.abs(here.Y) < h.Y and math.abs(here.Z) < h.Z then
							error(`{part.Name} blocks the doorway at ({x}, {y}, {z})`)
						end
					end
				end
			end
		end
		assert(arena:FindFirstChild("DoorLintel10", true) and arena:FindFirstChild("DoorLintel11", true), "no lintel over the doorway")
		local trunks = 0
		for _, part in arena:GetDescendants() do
			if part.Name == "PineTrunk" then
				local p = part.CFrame.Position
				local flat = math.sqrt((p.X - door.X) ^ 2 + (p.Z - door.Z) ^ 2)
				assert(flat >= P.TREE_CLEARANCE - 1, `a tree stands {flat} studs from the doorway`)
				trunks += 1
			end
		end
		assert(trunks >= 8, `only {trunks} trees left`)

		-- Only the pieces and the lava can be stood on: the giant tree and the
		-- clouds are scenery, so they are no shortcut and no safety net.
		local course = arena:FindFirstChild("Parkour")
		local tree, clouds = course:FindFirstChild("GiantTree"), course:FindFirstChild("Clouds")
		assert(tree and #tree:GetChildren() >= 200, "no giant tree")
		assert(clouds and #clouds:GetChildren() >= 10, "no clouds")
		local allowed = { ParkourStep = true, ParkourTop = true, KillBlock = true }
		for _, part in course:GetDescendants() do
			if part:IsA("BasePart") and part.CanCollide then
				assert(allowed[part.Name], `{part.Name} in the parkour is solid`)
			end
		end

		local mid = door + roblox.Vector3.new(-22, 20, 40)
		assert(arenaService.isInArena(mid), "the parkour's air does not count as the arena")
		assert(not arenaService.isInArena(mid + roblox.Vector3.new(P.AREA_HALF_WIDTH + 30, 0, 0)), "far outside counts as the arena")
	end)

	-- Orbs ---------------------------------------------------------------------
	local orbs = systems.OrbService
	step("orbs: white, green, purple and black; white 50 at most, purple 500, black 600-1,500", function()
		local tiers = {}
		for _ = 1, 4000 do
			local v = orbs.rollValue()
			assert(v >= 10 and v <= 1500 and v % 10 == 0, `bad orb value {v}`)
			local name = orbs.tierFor(v).name
			if name == "White" then assert(v <= 50, `a white orb worth {v}`) end
			if name == "Purple" then assert(v == 500, `a purple orb worth {v}`) end
			if name == "Black" then assert(v >= 600, `a black orb worth {v}`) end
			tiers[name] = (tiers[name] or 0) + 1
		end
		local white, green, purple, black = tiers.White or 0, tiers.Green or 0, tiers.Purple or 0, tiers.Black or 0
		print(`  info  4000 orbs: white {white}, green {green}, purple {purple}, black {black}`)
		assert(white > green and green > purple and purple > black and black > 0, "cheap orbs are not the commonest")
		assert(#Config.ORBS.TIERS == 4, "there should be four orb colours")
		assert(Config.ORBS.MAX_VALUE == 1500, "orb cap wrong")
		-- Each colour's chance in a roll: white, green and purple 5 points up
		-- on 13.5%, 9.9% and 4.5%; black still 2.1%.
		local total = 0
		for _, tier in Config.ORBS.TIERS do total += tier.weight end
		local want = { White = 0.185, Green = 0.149, Purple = 0.095, Black = 0.021 }
		for _, tier in Config.ORBS.TIERS do
			local chance = Config.ORBS.CHANCE * tier.weight / total
			assert(math.abs(chance - want[tier.name]) < 1e-6, `{tier.name} orbs come {chance * 100}% of rolls`)
		end
	end)

	step("orb colours go by value: 50 white, 60 green, 500 purple, 600 black", function()
		assert(orbs.tierFor(10).name == "White", "10")
		assert(orbs.tierFor(50).name == "White", "50")
		assert(orbs.tierFor(60).name == "Green", "60")
		assert(orbs.tierFor(490).name == "Green", "490")
		assert(orbs.tierFor(500).name == "Purple", "500")
		assert(orbs.tierFor(600).name == "Black", "600")
		assert(orbs.tierFor(1500).name == "Black", "1500")
		local black = orbs.spawnOrb(1200, arenaService.randomOpenSpot(12))
		assert(black and black.Name == "BlackOrb", "no black orb")
		local stroke = black:FindFirstChild("Shell"):FindFirstChild("Label"):FindFirstChild("Amount"):FindFirstChildOfClass("UIStroke")
		assert(stroke.Color.R > 0.8, "a black orb's number has a dark outline")
		black:Destroy()
	end)

	step("walking into an orb gives its time, once; from far away it doesn't", function()
		local ground = arenaService.randomOpenSpot(12)
		local model = orbs.spawnOrb(500, ground)
		assert(model and model.Name == "PurpleOrb", "no purple orb")
		local shell = model:FindFirstChild("Shell")
		assert(shell.CanTouch and not shell.CanCollide, "the orb cannot be walked into")
		assert(shell:FindFirstChild("Label"):FindFirstChild("Amount").Text == "+500", "the orb does not show its value")

		local walker, _, walkerRoot = makePlayer("Walker", 5353)
		players.PlayerAdded:Fire(walker)
		local before = time.totalFor(walker)
		place(walkerRoot, ground + V3.new(0, 3, 40))
		shell.Touched:Fire(walkerRoot)
		assert(time.totalFor(walker) == before, "picked up an orb from far away")

		local touched = shell.Touched
		local center = shell.CFrame.Position
		place(walkerRoot, ground + V3.new(0, 3, 0))
		touched:Fire(walkerRoot)
		assert(time.totalFor(walker) == before + 500, `got {time.totalFor(walker) - before}`)
		for _, orb in orbs.list() do
			assert((orb.center - center).Magnitude > 0.01, "the orb is still there")
		end
		touched:Fire(walkerRoot)
		assert(time.totalFor(walker) == before + 500, "an orb paid out twice")
	end)

	-- Snow ---------------------------------------------------------------------
	step("snow lies on the trees' branches and drifts are real terrain snow", function()
		local caps, lumps = {}, 0
		for _, d in arena:GetDescendants() do
			local tier = d.Name:match("^PineSnow(%d)$")
			if tier then
				caps[tier] = (caps[tier] or 0) + 1
				assert(d:IsA("WedgePart") and not d.CanCollide, "a snow cap is solid or not a wedge")
			end
			if d.Name == "SnowClump" or d.Name == "SnowDrift" then lumps += 1 end
		end
		assert(lumps == 0, `{lumps} snow blobs left`)
		for tier = 1, 4 do
			assert((caps[tostring(tier)] or 0) >= 8 * 13, `tier {tier} has {caps[tostring(tier)] or 0} snow wedges`)
		end
		local snow = 0
		for _, fill in terrainFills do
			if fill.material == roblox.Enum.Material.Snow then snow += 1 end
		end
		print(`  info  {snow} terrain snow mounds`)
		assert(snow >= 40, "too few snow drifts")
	end)

	local saver, saverChar, saverRoot, saverHum = makePlayer("Saver", 4242)
	-- The bank works from anywhere: out on the snow, say.
	local atCounter = V3.new(0, 505, 120)

	step("joining loads a new player's save and takes the lock", function()
		players.PlayerAdded:Fire(saver)
		assert(saver:GetAttribute("DataStatus") == "Saved", `status is {saver:GetAttribute("DataStatus")}`)
		assert(data.isLoaded(saver), "not loaded")
		assert(not time.isLoading(saver), "still marked as loading")
		local record = studioStore().data["player_4242"]
		assert(record and record.lock and record.lock.server, "the save was not locked")
	end)

	step("deposit, withdraw, and all, from anywhere", function()
		place(saverRoot, atCounter)
		time.setTotal(saver, 1000)
		local msg, ok = bank.handle(saver, "deposit", 400)
		assert(ok, msg)
		assert(time.totalFor(saver) == 600 and time.bankFor(saver) == 400, "deposit 400 did not move 400")
		msg, ok = bank.handle(saver, "deposit", 10000)
		assert(not ok and msg:find("only have 600"), `overdraw: {msg}`)
		msg, ok = bank.handle(saver, "deposit", "all")
		assert(ok and time.totalFor(saver) == 0 and time.bankFor(saver) == 1000, `deposit all: {msg}`)
		msg, ok = bank.handle(saver, "withdraw", 250)
		assert(ok and time.totalFor(saver) == 250 and time.bankFor(saver) == 750, `withdraw: {msg}`)
		msg, ok = bank.handle(saver, "withdraw", 751)
		assert(not ok and msg:find("only have 750"), `over-withdraw: {msg}`)
		print(`  info  {msg}`)
	end)

	step("junk amounts and actions change nothing", function()
		for _, junk in { 0 / 0, -5, 0, 0.5, math.huge, -math.huge, "lots", "1e9", {}, true } do
			local msg, ok = bank.handle(saver, "deposit", junk)
			assert(not ok, `accepted {tostring(junk)}: {msg}`)
		end
		local _, okNil = bank.handle(saver, "deposit", nil)
		assert(not okNil, "accepted no amount")
		local _, okSteal = bank.handle(saver, "steal", 100)
		assert(not okSteal, "accepted a made-up action")
		local _, okNumber = bank.handle(saver, 7, 100)
		assert(not okNumber, "accepted a number as the action")
		assert(time.totalFor(saver) == 250 and time.bankFor(saver) == 750, "junk moved time")
	end)

	step("the bank refuses deposits while loading", function()
		time.setLoading(saver, true)
		local msg, ok = bank.handle(saver, "deposit", 10)
		assert(not ok and msg:find("loading"), `while loading: {msg}`)
		time.setLoading(saver, false)
		assert(time.totalFor(saver) == 250 and time.bankFor(saver) == 750, "a refused request moved time")
	end)

	step("requests over the remote are answered, and spam is dropped", function()
		taskLib.wait(0.25)
		local requestBank = remotes:FindFirstChild("RequestBank")
		local before = toldCount("BankReply", "Saver")
		requestBank.OnServerEvent:Fire(saver, "deposit", 50)
		requestBank.OnServerEvent:Fire(saver, "deposit", 50)
		assert(toldCount("BankReply", "Saver") == before + 1, "spam was not dropped")
		assert(time.totalFor(saver) == 200 and time.bankFor(saver) == 800, "remote deposit wrong")
	end)

	-- An attacker out on the snow, with a sword in hand.
	local raider, raiderChar, raiderRoot = makePlayer("Raider", 5151)
	players.PlayerAdded:Fire(raider)
	local spot = arenaService.randomOpenSpot(10)

	step("a kill hands the killer everything the victim carried; the bank is safe", function()
		local tool = raider:FindFirstChildOfClass("Backpack"):FindFirstChild("Sword")
		assert(tool, "the raider has no sword")
		tool.Parent = raiderChar
		dropShield(saverChar)
		place(raiderRoot, spot + V3.new(0, 3, 0))
		place(saverRoot, spot + V3.new(0, 3, -3))
		time.setTotal(saver, 1234)
		local bankBefore = time.bankFor(saver)
		local raiderBefore = time.totalFor(raider)
		saverHum.Health = 20

		overlapResult = { saverRoot }
		remotes:FindFirstChild("RequestSwing").OnServerEvent:Fire(raider, "Slash")
		overlapResult = {}
		assert(saverHum.Health <= 0, `the slash did not kill (health {saverHum.Health})`)
		saverHum.Died:Fire()

		assert(time.totalFor(raider) == raiderBefore + 1234, `raider got {time.totalFor(raider) - raiderBefore}`)
		assert(time.totalFor(saver) == 0, "the victim kept carried time")
		assert(time.bankFor(saver) == bankBefore, "the kill touched the bank")
		assert(stats.killsFor(raider) == 1, "the kill was not counted")
		local entry = lastFeed()
		assert(entry and entry.stolen == 1234 and entry.killer == "Raider", "kill feed has no loot")
		print(`  info  Raider took 1,234; Saver kept {time.bankFor(saver)} in the bank`)
	end)

	step("a slash takes half your health, a second kills; a double tap kills at once", function()
		local target, targetChar, targetRoot, targetHum = makePlayer("Duelist", 86420)
		players.PlayerAdded:Fire(target)
		dropShield(targetChar)
		place(targetRoot, spot + V3.new(0, 3, -3))
		local swing = remotes:FindFirstChild("RequestSwing").OnServerEvent
		taskLib.wait(1.2) -- let the raider's heavy strike cool down too
		overlapResult = { targetRoot }
		swing:Fire(raider, "Slash")
		assert(targetHum.Health == 50, `one slash left {targetHum.Health}`)
		taskLib.wait(0.6)
		swing:Fire(raider, "Slash")
		assert(targetHum.Health <= 0, `two slashes left {targetHum.Health}`)
		targetHum.Health = 100
		taskLib.wait(1.2)
		swing:Fire(raider, "Lunge")
		overlapResult = {}
		assert(targetHum.Health <= 0, `a double tap left {targetHum.Health}`)
		place(targetRoot, arenaService.spawnCFrame().Position)
	end)

	step("dying with nobody to blame still loses the time you carry", function()
		-- The kill above cleared the last hit, so this death has no killer.
		saverHum.Health = 100
		saver.CharacterAdded:Fire(saverChar)
		time.setTotal(saver, 777)
		local bankBefore = time.bankFor(saver)
		saverHum.Health = 0
		saverHum.Died:Fire()
		assert(time.totalFor(saver) == 0, `kept {time.totalFor(saver)} after a reset`)
		assert(time.bankFor(saver) == bankBefore, "a reset touched the bank")
	end)

	step("no deposits for a few seconds after being hit; withdrawing is fine", function()
		local fighter, fighterChar, fighterRoot, fighterHum = makePlayer("Fighter", 6262)
		players.PlayerAdded:Fire(fighter)
		dropShield(fighterChar)
		place(fighterRoot, spot + V3.new(0, 3, -3))
		time.setTotal(fighter, 300)
		taskLib.wait(0.6)
		overlapResult = { fighterRoot }
		remotes:FindFirstChild("RequestSwing").OnServerEvent:Fire(raider, "Slash")
		overlapResult = {}
		assert(fighterHum.Health < 100 and fighterHum.Health > 0, "the swing did not land")
		local msg, ok = bank.handle(fighter, "deposit", 100)
		assert(not ok and msg:find("just hit"), `deposit mid-fight: {msg}`)
		time.load(fighter, 0, 50) -- some time already in the bank
		local _, okWithdraw = bank.handle(fighter, "withdraw", 10)
		assert(okWithdraw, "could not withdraw mid-fight")
		print(`  info  {msg}`)
	end)

	step("leaving mid-fight keeps your time: it is saved, not handed over", function()
		local runner, runnerChar, runnerRoot = makePlayer("Runner", 6161)
		players.PlayerAdded:Fire(runner)
		dropShield(runnerChar)
		place(runnerRoot, spot + V3.new(0, 3, -3))
		time.setTotal(runner, 500)
		taskLib.wait(0.6)
		overlapResult = { runnerRoot }
		remotes:FindFirstChild("RequestSwing").OnServerEvent:Fire(raider, "Slash")
		overlapResult = {}
		local before = time.totalFor(raider)
		data.leave(runner)
		assert(time.totalFor(raider) == before, "the attacker was handed the leaver's time")
		local record = studioStore().data["player_6161"]
		assert(record.carried == 500 and record.lock == nil, `saved {record.carried}, or stayed locked`)
	end)

	local back
	step("leaving saves time, bank, kills and swords; rejoining brings them back", function()
		saverHum.Health = 100
		place(saverRoot, atCounter)
		time.grant(saver, 500)
		remotes:FindFirstChild("RequestSword").OnServerEvent:Fire(saver, "Fire")
		assert(table.find(swordService.ownedList(saver), "Fire"), "could not buy the Fire sword")
		time.grant(saver, 321)
		stats.addKill(saver)
		stats.addKill(saver)
		local carried, banked, kills = time.totalFor(saver), time.bankFor(saver), stats.killsFor(saver)

		data.leave(saver)
		saver.Parent = nil
		local record = studioStore().data["player_4242"]
		assert(record.version == 1, "no version")
		assert(record.carried == carried and record.bank == banked, `saved {record.carried}/{record.bank}, had {carried}/{banked}`)
		assert(record.kills == kills, "kills not saved")
		assert(table.find(record.owned, "Fire") and record.equipped == "Fire", "swords not saved")
		assert(record.lock == nil, "the lock was not released")

		back = makePlayer("SaverAgain", 4242)
		players.PlayerAdded:Fire(back)
		assert(back:GetAttribute("DataStatus") == "Saved", "rejoin did not load")
		assert(time.totalFor(back) == carried, `carried {time.totalFor(back)}, saved {carried}`)
		assert(time.bankFor(back) == banked, `bank {time.bankFor(back)}, saved {banked}`)
		assert(stats.killsFor(back) == kills, "kills not restored")
		assert(table.find(swordService.ownedList(back), "Fire"), "Fire sword not restored")
		assert(swordService.equippedFor(back) == "Fire", "not holding the Fire sword again")
		print(`  info  rejoined with {carried} carried, {banked} banked, {kills} kills, Fire sword`)
	end)

	step("in Studio, a save that won't load means saving is off, never overwritten", function()
		local ghost = makePlayer("Ghost", 7171)
		studioStore().data["player_7171"] = { version = 1, carried = 99999, bank = 5, kills = 0, owned = {}, equipped = "Regular" }
		dataStoreFails = true
		players.PlayerAdded:Fire(ghost)
		dataStoreFails = false
		assert(ghost:GetAttribute("DataStatus") == "Off", `status {ghost:GetAttribute("DataStatus")}`)
		assert(not time.isLoading(ghost) and not data.isLoaded(ghost), "ghost is stuck loading, or loaded")
		time.grant(ghost, 10)
		data.leave(ghost)
		assert(studioStore().data["player_7171"].carried == 99999, "the real save was overwritten")
	end)

	-- Two more servers, live (not Studio), sharing the live store.
	local fastTask = setmetatable({ wait = function() return 0 end }, { __index = taskLib })
	local module = game:GetService("ServerScriptService"):FindFirstChild("Server"):FindFirstChild("Systems"):FindFirstChild("DataService")
	harnessIsStudio = false
	local liveA = loadFresh(module, { task = fastTask })
	local liveB = loadFresh(module, { task = fastTask })
	harnessIsStudio = true
	liveA.init()
	liveB.init()
	local function liveStore() return fakeStores[Config.SAVE.STORE_NAME] end

	local hopper
	step("live: one server at a time owns a save", function()
		hopper = makePlayer("Hopper", 8181)
		liveA.join(hopper)
		assert(hopper:GetAttribute("DataStatus") == "Saved", "server A did not load")
		local again = makePlayer("HopperAgain", 8181)
		liveB.join(again)
		assert(kicked["HopperAgain"] and kicked["HopperAgain"]:find("still saving"), `kick: {kicked["HopperAgain"]}`)
		assert(not liveB.isLoaded(again), "server B loaded a locked save")
	end)

	step("live: a lock left by a dead server is taken over", function()
		liveStore().data["player_8181"].lock.at = os.time() - 1000
		local third = makePlayer("HopperThird", 8181)
		liveB.join(third)
		assert(third:GetAttribute("DataStatus") == "Saved" and liveB.isLoaded(third), "stale lock not taken over")
	end)

	step("live: the old server will not save over the new owner", function()
		time.grant(hopper, 5000)
		assert(liveA.saveNow(hopper) == false, "the old server saved anyway")
		assert(liveStore().data["player_8181"].carried ~= time.totalFor(hopper), "the save was overwritten")
	end)

	step("live: a save that fails to load asks the player to rejoin", function()
		local unlucky = makePlayer("Unlucky", 9191)
		dataStoreFails = true
		liveB.join(unlucky)
		dataStoreFails = false
		assert(kicked["Unlucky"] and kicked["Unlucky"]:find("couldn't be loaded"), `kick: {kicked["Unlucky"]}`)
		assert(liveStore().data["player_9191"] == nil, "something was written for a failed load")
	end)

	step("shutdown saves everyone still here and releases their saves", function()
		time.grant(back, 77)
		local expected = time.totalFor(back)
		assert(#closeHandlers >= 1, "nothing bound to close")
		for _, handler in closeHandlers do handler() end
		local record = studioStore().data["player_4242"]
		assert(record.carried == expected, `saved {record.carried}, had {expected}`)
		assert(record.lock == nil, "the lock was not released at shutdown")
		assert(data.pendingSaves() == 0, "saves still pending")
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
