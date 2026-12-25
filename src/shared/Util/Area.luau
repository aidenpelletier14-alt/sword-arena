--!strict
-- Where the safe plaza is, worked out the same way on the server and on every
-- client. The server decides who can be hit; the client uses the same test to
-- show SAFE ZONE or PVP ON the instant you cross the line, rather than a
-- second later when the server next says so.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))

local ARENA = Config.ARENA
local CENTER = ARENA.CENTER
local HALF = ARENA.PLAZA_SIZE / 2

local Area = {}

-- On the plaza: inside its square, with a little give at the edge.
function Area.isSafe(position: Vector3): boolean
	if math.abs(position.Y - CENTER.Y) > ARENA.RADIUS then
		return false
	end
	return math.abs(position.X - CENTER.X) <= HALF + 1.2
		and math.abs(position.Z - CENTER.Z) <= HALF + 1.2
end

return Area
