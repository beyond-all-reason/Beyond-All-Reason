-- Shared by the build placement previews (defense ranges, radar and jammer coverage)

local spGetMouseState = Spring.GetMouseState
local spGetGroundHeight = Spring.GetGroundHeight
local spTraceScreenRay = Spring.TraceScreenRay

local mapSizeX = Game.mapSizeX
local mapSizeZ = Game.mapSizeZ

---World position under the cursor: through a PIP window, the minimap or the world view.
---@return number? x nil on the sky or off the map
---@return number? y
---@return number? z
local function cursorWorldPos()
	local mx, my = spGetMouseState()
	-- Hovering a PIP (or the PIP-minimap: WG.pip_minimap is the same object as WG.pipN)
	-- maps to the world position under the cursor in that view, not the ground behind it
	for pipNumber = 0, 4 do
		local pipApi = WG["pip" .. pipNumber]
		if pipApi and pipApi.ScreenToWorld then
			local wx, wz = pipApi.ScreenToWorld(mx, my)
			if wx and wz then
				if wx < 0 or wz < 0 or wx > mapSizeX or wz > mapSizeZ then
					return nil
				end
				return wx, spGetGroundHeight(wx, wz), wz
			end
		end
	end
	-- useMiniMap=true: over the engine minimap, trace through it instead of the world behind it
	local _, coords = spTraceScreenRay(mx, my, true, true)
	if not coords or coords[1] < 0 or coords[3] < 0 or coords[1] > mapSizeX or coords[3] > mapSizeZ then
		return nil
	end
	return coords[1], coords[2], coords[3]
end

return cursorWorldPos
