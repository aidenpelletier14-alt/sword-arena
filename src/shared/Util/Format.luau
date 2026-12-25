--!strict
-- Number formatting shared by the server's messages and the client's panels.

local Format = {}

-- 1234567 -> "1,234,567"
function Format.commas(value: number): string
	local formatted = tostring(math.floor(value))
	while true do
		local next, count = string.gsub(formatted, "^(-?%d+)(%d%d%d)", "%1,%2")
		formatted = next
		if count == 0 then
			break
		end
	end
	return formatted
end

return Format
