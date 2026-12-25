--!strict
-- SwordArena client entry point. Same two-phase bootstrap as the server:
-- every controller's init() builds its UI and grabs its remotes, then every
-- start() begins listening.

local Players = game:GetService("Players")

local Controllers = script:WaitForChild("Controllers")

-- Failures are recorded on the local player as an attribute, which the HUD
-- shows on screen in Studio next to the server's. Without this, a controller
-- that failed to start -- the sword input, say -- left no trace on screen.
local startupErrors: { string } = {}

local function report(message: string)
	warn(`[SwordArena] {message}`)
	table.insert(startupErrors, message)
	Players.LocalPlayer:SetAttribute("ClientStartupErrors", table.concat(startupErrors, "\n"))
end

-- Auto-discovery: dropping a new file into Controllers/ is enough to load it, no
-- registration list to keep in sync. The cast is what that costs — `require`
-- on a path the type-checker cannot resolve statically is an error in strict
-- mode, so this one call is deliberately untyped. Every controller keeps its own
-- strict types inside its own file.
local function load(module: ModuleScript): any
	return (require :: any)(module)
end

-- Each require is isolated. A stale or broken module -- most often one Rojo
-- left behind after the source file was deleted -- then warns and is skipped,
-- instead of throwing and taking every other controller down with it.
local loaded: { [string]: any } = {}
for _, child in Controllers:GetChildren() do
	if child:IsA("ModuleScript") then
		local ok, result = pcall(load, child)
		if ok and typeof(result) == "table" then
			loaded[child.Name] = result
		else
			report(`could not load {child.Name}: {result}`)
		end
	end
end

for name, controller in loaded do
	if typeof(controller.init) == "function" then
		local ok, err = pcall(controller.init)
		if not ok then
			report(`{name}.init() failed: {err}`)
		end
	end
end

for name, controller in loaded do
	if typeof(controller.start) == "function" then
		task.spawn(function()
			local ok, err = pcall(controller.start)
			if not ok then
				report(`{name}.start() failed: {err}`)
			end
		end)
	end
end

print("[SwordArena] client started")
