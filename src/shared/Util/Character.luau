--!strict
-- Small helpers for the character rig. These exist mainly to turn the
-- `Instance?` results of FindFirstChild into narrowed, typed values once,
-- instead of nil-checking the same three things in every system.

export type Rig = {
	character: Model,
	humanoid: Humanoid,
	root: BasePart,
}

local Character = {}

-- Returns nil if the character is still loading, already dead, or missing a
-- part. Callers treat nil as "not a valid target right now".
function Character.rig(character: Model?): Rig?
	if not character then
		return nil
	end

	local model = character :: Model
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then
		return nil
	end

	local root = model:FindFirstChild("HumanoidRootPart")
	if not root or not root:IsA("BasePart") then
		return nil
	end

	return {
		character = model,
		humanoid = humanoid,
		root = root,
	}
end

function Character.isAlive(character: Model?): boolean
	return Character.rig(character) ~= nil
end

-- Every BasePart in the rig, for raycast/overlap filtering.
--
-- Typed as { Instance } rather than { BasePart } on purpose: that is what
-- FilterDescendantsInstances takes, and Luau arrays are invariant, so a
-- { BasePart } would not convert.
function Character.parts(character: Model): { Instance }
	local list: { Instance } = {}
	for _, descendant in character:GetDescendants() do
		if descendant:IsA("BasePart") then
			table.insert(list, descendant)
		end
	end
	return list
end

return Character
