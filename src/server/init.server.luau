--!strict
-- SwordArena server entry point.
--
-- Two-phase bootstrap: every system's init() runs first (wiring remotes,
-- building the map, creating leaderstats), then every start() runs. That split
-- means a system can safely assume, inside start(), that every other system has
-- already finished setting itself up.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Remotes = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Remotes"))

-- Remotes must exist before any system's init() asks for one, and before any
-- client finishes WaitForChild on the folder.
Remotes.build()

local Systems = script:WaitForChild("Systems")

-- Auto-discovery: dropping a new file into Systems/ is enough to load it, no
-- registration list to keep in sync. The cast is what that costs — `require`
-- on a path the type-checker cannot resolve statically is an error in strict
-- mode, so this one call is deliberately untyped. Every system keeps its own
-- strict types inside its own file.
local function load(module: ModuleScript): any
	return (require :: any)(module)
end

-- Each require is isolated. A stale or broken module -- most often one Rojo
-- left behind after the source file was deleted -- then warns and is skipped,
-- instead of throwing and taking every other system down with it.
local loaded: { [string]: any } = {}
for _, child in Systems:GetChildren() do
	if child:IsA("ModuleScript") then
		local ok, result = pcall(load, child)
		if ok and typeof(result) == "table" then
			loaded[child.Name] = result
		else
			warn(`[SwordArena] could not load {child.Name}: {result}`)
		end
	end
end

for name, system in loaded do
	if typeof(system.init) == "function" then
		local ok, err = pcall(system.init)
		if not ok then
			warn(`[SwordArena] {name}.init() failed: {err}`)
		end
	end
end

for name, system in loaded do
	if typeof(system.start) == "function" then
		task.spawn(function()
			local ok, err = pcall(system.start)
			if not ok then
				warn(`[SwordArena] {name}.start() failed: {err}`)
			end
		end)
	end
end

print("[SwordArena] server started")
