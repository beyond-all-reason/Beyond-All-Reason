local spGetMouseState = Spring.GetMouseState
local spTraceScreenRay = Spring.TraceScreenRay

local pipWorldPos = VFS.Include("luaui/Include/pip_cursor.lua").worldPos

local mapSizeX = Game.mapSizeX
local mapSizeZ = Game.mapSizeZ

---World position under the cursor: through a PIP window, the minimap or the world view.
---@return number? x nil on the sky or off the map
---@return number? y
---@return number? z
local function cursorWorldPos()
	local mx, my = spGetMouseState()
	-- in a PIP, the position in that view and not the ground behind it
	local pip, x, y, z = pipWorldPos(mx, my)
	if pip then
		return x, y, z
	end
	-- useMiniMap=true: over the engine minimap, trace through it instead of the world behind it
	local _, coords = spTraceScreenRay(mx, my, true, true)
	if not coords or coords[1] < 0 or coords[3] < 0 or coords[1] > mapSizeX or coords[3] > mapSizeZ then
		return nil
	end
	return coords[1], coords[2], coords[3]
end

return cursorWorldPos
