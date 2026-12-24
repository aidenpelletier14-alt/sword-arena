--!strict
-- SwordArena client entry point. Same two-phase bootstrap as the server:
-- every controller's init() builds its UI and grabs its remotes, then every
-- start() begins listening.

local Controllers = script:WaitForChild("Controllers")

-- Auto-discovery: dropping a new file into Controllers/ is enough to load it, no
-- registration list to keep in sync. The cast is what that costs — `require`
-- on a path the type-checker cannot resolve statically is an error in strict
-- mode, so this one call is deliberately untyped. Every controller keeps its own
-- strict types inside its own file.
local function load(module: ModuleScript): any
	return (require :: any)(module)
end

local loaded: { [string]: any } = {}
for _, child in Controllers:GetChildren() do
	if child:IsA("ModuleScript") then
		loaded[child.Name] = load(child)
	end
end

for name, controller in loaded do
	if typeof(controller.init) == "function" then
		local ok, err = pcall(controller.init)
		if not ok then
			warn(`[SwordArena] {name}.init() failed: {err}`)
		end
	end
end

for name, controller in loaded do
	if typeof(controller.start) == "function" then
		task.spawn(function()
			local ok, err = pcall(controller.start)
			if not ok then
				warn(`[SwordArena] {name}.start() failed: {err}`)
			end
		end)
	end
end

print("[SwordArena] client started")
