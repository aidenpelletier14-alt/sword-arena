--!strict
-- The Owner Sword's six abilities: Judgement, Black Hole, Time Stop, Inferno,
-- Assassinate and Ascension. They are meant to be overpowered: they belong to
-- the owner alone.
--
-- Only the owner can use them, and only while holding the Owner Sword. Both
-- are checked here on every use, with each ability's cooldown; the client
-- sends nothing but the ability's id. Nobody standing on the plaza, or under
-- spawn protection, is ever touched. Damage goes through SwordService, so a
-- kill from an ability is the owner's kill like any other.
--
-- The server does what matters -- damage, pulling, freezing, teleporting --
-- and tells every client to draw the effect (AbilityController), so the
-- visuals are smooth on every screen.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local Character = require(Shared:WaitForChild("Util"):WaitForChild("Character"))

local ArenaService = require(script.Parent:WaitForChild("ArenaService"))
local SwordService = require(script.Parent:WaitForChild("SwordService"))

local ABILITIES = Config.ABILITIES

type Rig = Character.Rig
type Target = { player: Player, rig: Rig, distance: number }

local AbilityService = {}

local useAbility: RemoteEvent
local abilityReply: RemoteEvent
local abilityEffect: RemoteEvent

local byId: { [string]: Config.AbilityInfo } = {}
for _, info in ABILITIES.LIST do
	byId[info.id] = info
end

-- When each of a player's abilities is next ready.
local readyAt: { [Player]: { [string]: number } } = {}

--------------------------------------------------------------------------------
-- Helpers
--------------------------------------------------------------------------------

-- The owner's rig, if they are the owner, alive, and holding the Owner Sword.
local function ownerRig(player: Player): Rig?
	if player:GetAttribute("IsOwner") ~= true then
		return nil
	end
	local rig = Character.rig(player.Character)
	if not rig then
		return nil
	end
	local tool = rig.character:FindFirstChild("Sword")
	if not tool or not tool:IsA("Tool") or tool:GetAttribute("SwordId") ~= "Owner" then
		return nil
	end
	return rig
end

-- Everyone else within `radius` of `at` who can be hurt: alive, off the
-- plaza, not under a forcefield. Nearest first.
local function targetsNear(owner: Player, at: Vector3, radius: number): { Target }
	local found: { Target } = {}
	for _, other in Players:GetPlayers() do
		if other == owner then
			continue
		end
		local rig = Character.rig(other.Character)
		if not rig or rig.character:FindFirstChildOfClass("ForceField") then
			continue
		end
		local position = rig.root.Position
		if ArenaService.isSafe(position) then
			continue
		end
		local distance = (position - at).Magnitude
		if distance <= radius then
			table.insert(found, { player = other, rig = rig, distance = distance })
		end
	end
	table.sort(found, function(a, b)
		return a.distance < b.distance
	end)
	return found
end

-- Which way the owner faces, flat along the ground.
local function facing(rig: Rig): Vector3
	local look = rig.root.CFrame.LookVector
	local flat = Vector3.new(look.X, 0, look.Z)
	if flat.Magnitude < 0.01 then
		return Vector3.new(0, 0, -1)
	end
	return flat.Unit
end

-- Pulls a point back toward the middle until it is inside the dome.
local function keepInside(from: Vector3, to: Vector3): Vector3
	local point = to
	for _ = 1, 8 do
		if ArenaService.isInArena(point) then
			return point
		end
		point = from + (point - from) * 0.6
	end
	return from
end

local function effect(id: string, data: { [string]: any })
	abilityEffect:FireAllClients(id, data)
end

--------------------------------------------------------------------------------
-- The abilities. Each returns whether it went off, and a message.
--------------------------------------------------------------------------------

type Ability = (owner: Player, rig: Rig) -> (boolean, string)

local RUN: { [string]: Ability } = {}

local function flatten(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function kill(owner: Player, victim: Player, kind: "Slash" | "Lunge")
	SwordService.dealDamage(owner, victim, ABILITIES.KILL_DAMAGE, kind)
end

-- Pillars of light on every enemy in range: all of them die.
RUN.Judgement = function(owner, rig)
	local targets = targetsNear(owner, rig.root.Position, ABILITIES.JUDGEMENT_RANGE)
	if #targets == 0 then
		return false, "Nobody within 60 studs."
	end
	local spots: { Vector3 } = {}
	for _, target in targets do
		table.insert(spots, target.rig.root.Position)
		kill(owner, target.player, "Lunge")
	end
	effect("Judgement", { spots = spots })
	return true, `Judgement struck {#targets}!`
end

-- A black hole ahead: everyone near it is dragged in for a few seconds, then
-- whoever is at its heart is crushed.
RUN.BlackHole = function(owner, rig)
	local from = rig.root.Position
	local center = keepInside(from, from + facing(rig) * ABILITIES.BLACK_HOLE_DISTANCE)
	local seconds = ABILITIES.BLACK_HOLE_SECONDS
	effect(
		"BlackHole",
		{ at = center, seconds = seconds, radius = ABILITIES.BLACK_HOLE_KILL_RADIUS }
	)

	task.spawn(function()
		type Pull = { attachment: Attachment, mover: LinearVelocity }
		local pulls: { [Player]: Pull } = {}
		local untilAt = os.clock() + seconds
		while os.clock() < untilAt do
			for _, target in targetsNear(owner, center, ABILITIES.BLACK_HOLE_PULL_RADIUS) do
				local existing = pulls[target.player]
				local pull: Pull
				if existing and existing.mover.Parent ~= nil then
					pull = existing
				else
					local attachment = Instance.new("Attachment")
					attachment.Name = "AbilityPush"
					attachment.Parent = target.rig.root
					local mover = Instance.new("LinearVelocity")
					mover.Name = "AbilityPush"
					mover.Attachment0 = attachment
					mover.RelativeTo = Enum.ActuatorRelativeTo.World
					mover.MaxForce = 1e6
					mover.Parent = target.rig.root
					pull = { attachment = attachment, mover = mover }
					pulls[target.player] = pull
				end
				local toward = center - target.rig.root.Position
				pull.mover.VectorVelocity = if toward.Magnitude > 1
					then toward.Unit * ABILITIES.BLACK_HOLE_PULL_SPEED
					else Vector3.zero
			end
			task.wait(0.1)
		end
		for _, pull in pulls do
			pull.mover:Destroy()
			pull.attachment:Destroy()
		end
		for _, target in targetsNear(owner, center, ABILITIES.BLACK_HOLE_KILL_RADIUS) do
			kill(owner, target.player, "Lunge")
		end
	end)
	return true, "Black hole!"
end

-- Frozen players keep their own speeds here, so a second freeze does not
-- overwrite them with zeros.
local frozen: { [Humanoid]: { walk: number, jump: number, height: number, untilAt: number } } = {}

local function freeze(rig: Rig, seconds: number)
	local humanoid = rig.humanoid
	local untilAt = os.clock() + seconds
	local was = frozen[humanoid]
	if was then
		was.untilAt = untilAt
	else
		frozen[humanoid] = {
			walk = humanoid.WalkSpeed,
			jump = humanoid.JumpPower,
			height = humanoid.JumpHeight,
			untilAt = untilAt,
		}
		humanoid.WalkSpeed = 0
		humanoid.JumpPower = 0
		humanoid.JumpHeight = 0

		local ice = Instance.new("Highlight")
		ice.Name = "Frozen"
		ice.FillColor = Color3.fromRGB(150, 220, 255)
		ice.FillTransparency = 0.45
		ice.OutlineColor = Color3.fromRGB(220, 245, 255)
		ice.Parent = rig.character
	end

	task.delay(seconds, function()
		local state = frozen[humanoid]
		if not state or os.clock() < state.untilAt - 0.01 then
			return
		end
		frozen[humanoid] = nil
		if humanoid.Parent then
			humanoid.WalkSpeed = state.walk
			humanoid.JumpPower = state.jump
			humanoid.JumpHeight = state.height
		end
		local ice = rig.character:FindFirstChild("Frozen")
		if ice then
			ice:Destroy()
		end
	end)
end

-- Every enemy on the map, wherever they are, frozen.
RUN.TimeStop = function(owner, rig)
	local count = 0
	for _, target in targetsNear(owner, rig.root.Position, math.huge) do
		freeze(target.rig, ABILITIES.TIME_STOP_SECONDS)
		count += 1
	end
	effect("TimeStop", { at = rig.root.Position, seconds = ABILITIES.TIME_STOP_SECONDS })
	return true, if count > 0 then `Time stopped for {count}.` else "Time stopped."
end

-- A wall of fire in front: anyone inside the cone dies.
RUN.Inferno = function(owner, rig)
	local origin = rig.root.Position
	local ahead = facing(rig)
	local reach = math.cos(math.rad(ABILITIES.INFERNO_ANGLE))
	local burned = 0
	for _, target in targetsNear(owner, origin, ABILITIES.INFERNO_RANGE) do
		local to = flatten(target.rig.root.Position - origin)
		if to.Magnitude < 2 or ahead:Dot(to.Unit) >= reach then
			kill(owner, target.player, "Lunge")
			burned += 1
		end
	end
	effect("Inferno", {
		from = origin,
		direction = ahead,
		range = ABILITIES.INFERNO_RANGE,
		angle = ABILITIES.INFERNO_ANGLE,
	})
	return true, if burned > 0 then `Inferno burned {burned}!` else "Inferno!"
end

-- Appear behind the nearest enemy and finish them.
RUN.Assassinate = function(owner, rig)
	local target = targetsNear(owner, rig.root.Position, ABILITIES.ASSASSINATE_RANGE)[1]
	if not target then
		return false, "Nobody within 80 studs."
	end
	local from = rig.root.Position
	local victim = target.rig.root
	local behind = (victim.CFrame * CFrame.new(0, 0, 3)).Position
	local at = Vector3.new(behind.X, victim.Position.Y, behind.Z)
	local look = Vector3.new(victim.Position.X, at.Y, victim.Position.Z)
	if (look - at).Magnitude < 0.1 then
		look = at + Vector3.new(0, 0, -1)
	end
	rig.character:PivotTo(CFrame.lookAt(at, look))
	kill(owner, target.player, "Slash")
	effect("Assassinate", { from = from, to = at, target = victim.Position })
	return true, `Assassinated {target.player.DisplayName}!`
end

-- Untouchable and twice as fast for a while.
local ascended: { [Humanoid]: { walk: number, untilAt: number } } = {}

RUN.Ascension = function(_owner, rig)
	local humanoid = rig.humanoid
	local seconds = ABILITIES.ASCENSION_SECONDS
	humanoid.Health = humanoid.MaxHealth

	local old = rig.character:FindFirstChild("DivineShield")
	if old then
		old:Destroy()
	end
	-- Named DivineShield so swinging does not take it away.
	local shield = Instance.new("ForceField")
	shield.Name = "DivineShield"
	shield.Visible = true
	shield.Parent = rig.character
	task.delay(seconds, function()
		if shield.Parent then
			shield:Destroy()
		end
	end)

	local untilAt = os.clock() + seconds
	local state = ascended[humanoid]
	if state then
		state.untilAt = untilAt
	else
		ascended[humanoid] = { walk = humanoid.WalkSpeed, untilAt = untilAt }
		humanoid.WalkSpeed = humanoid.WalkSpeed * ABILITIES.ASCENSION_SPEED
	end
	task.delay(seconds, function()
		local current = ascended[humanoid]
		if not current or os.clock() < current.untilAt - 0.01 then
			return
		end
		ascended[humanoid] = nil
		if humanoid.Parent then
			humanoid.WalkSpeed = current.walk
		end
	end)

	effect("Ascension", { character = rig.character, seconds = seconds })
	return true, "Ascension!"
end

--------------------------------------------------------------------------------
-- Using one
--------------------------------------------------------------------------------

-- Returns whether it went off and the message for the owner. Exposed so the
-- smoke test can call it directly.
function AbilityService.use(player: Player, rawId: unknown): (boolean, string)
	if typeof(rawId) ~= "string" then
		return false, "Unknown ability."
	end
	local info = byId[rawId]
	local run = RUN[rawId]
	if not info or not run then
		return false, "Unknown ability."
	end
	if player:GetAttribute("IsOwner") ~= true then
		return false, "Only the owner has abilities."
	end
	local rig = ownerRig(player)
	if not rig then
		return false, "Hold the Owner Sword to use abilities."
	end

	local times = readyAt[player]
	if not times then
		times = {}
		readyAt[player] = times
	end
	local now = os.clock()
	local ready = times[info.id] or 0
	if now < ready then
		return false, `{info.name} is ready in {math.ceil(ready - now)}s.`
	end

	local ok, message = run(player, rig)
	if ok then
		times[info.id] = now + info.cooldown
	end
	return ok, message
end

-- Seconds until an ability is ready, for the reply.
function AbilityService.cooldownLeft(player: Player, id: string): number
	local times = readyAt[player]
	local ready = if times then times[id] else nil
	if not ready then
		return 0
	end
	return math.max(0, ready - os.clock())
end

function AbilityService.init()
	useAbility = Remotes.get("UseAbility")
	abilityReply = Remotes.get("AbilityReply")
	abilityEffect = Remotes.get("AbilityEffect")
end

function AbilityService.start()
	useAbility.OnServerEvent:Connect(function(player: Player, rawId: unknown)
		local ok, message = AbilityService.use(player, rawId)
		local id = if typeof(rawId) == "string" then rawId else ""
		abilityReply:FireClient(player, id, ok, message, AbilityService.cooldownLeft(player, id))
	end)

	Players.PlayerRemoving:Connect(function(player)
		readyAt[player] = nil
	end)
end

return AbilityService
