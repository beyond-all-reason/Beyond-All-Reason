-- Levels of map cells as text: "start length level start length level ...", cells counted from 0,
-- row by row. Cells at level 0 are left out.

local CellRuns = {}

---@param levels table<integer, integer?> by cell index
---@param count integer cells on the map
function CellRuns.encode(levels, count)
	local out = {}
	local start, level = 0, 0
	for index = 0, count do
		local here = index < count and levels[index] or 0
		if here ~= level then
			if level ~= 0 then
				out[#out + 1] = string.format("%d %d %d", start, index - start, level)
			end
			start, level = index, here
		end
	end
	return table.concat(out, " ")
end

--- Calls `fn(index, level)` for every cell of `runs` that is on the map.
---@param runs string
---@param count integer cells on the map
---@param fn fun(index: integer, level: integer)
function CellRuns.each(runs, count, fn)
	for start, length, level in runs:gmatch("(%d+) (%d+) (%d+)") do
		local first = tonumber(start) or 0
		for index = first, math.min(count, first + (tonumber(length) or 0)) - 1 do
			fn(index, tonumber(level) or 0)
		end
	end
end

return CellRuns
