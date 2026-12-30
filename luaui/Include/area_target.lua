-- The unit or feature an area order is centered on. Each widget includes its own copy, as it keeps the last press.

local spGetFeaturePosition = Spring.GetFeaturePosition
local spGetUnitPosition = Spring.GetUnitPosition
local spTraceScreenRay = Spring.TraceScreenRay

local SEARCH_RADIUS = 60 -- from the center, for orders that were not dragged over the world, like those of a PIP
local PRESS_TOLERANCE = 16 -- between the area's center and where the press traced to

local pressKind, pressID, pressX, pressZ

---Call from MousePress: a model can stand away from the ground behind it, which is the area's center.
---@param commandID integer the area command to remember the target of
local function press(x, y, commandID)
	pressX = nil
	local _, command = Spring.GetActiveCommand()
	if not command then
		_, command = Spring.GetDefaultCommand()
	end
	if command ~= commandID then
		return
	end
	-- like the engine's area center, the ground under the water
	local _, ground = spTraceScreenRay(x, y, true, true, false, true)
	if ground then
		pressX, pressZ = ground[1], ground[3]
		pressKind, pressID = spTraceScreenRay(x, y, false, true)
	end
end

local function nearest(x, z, ids, getPosition, isHidden)
	local nearestID, nearestDistance = nil, math.huge
	for i = 1, #ids do
		local objectX, _, objectZ = getPosition(ids[i])
		if objectX and not (isHidden and isHidden(ids[i])) then
			local distance = math.distance2dSquared(objectX, objectZ, x, z)
			if distance < nearestDistance then
				nearestID, nearestDistance = ids[i], distance
			end
		end
	end
	return nearestID, nearestDistance
end

---@param x number the area's center
---@param z number
---@return "unit"|"feature"|"ground" kind
---@return integer? id
local function at(x, z)
	local dragged = pressX and math.distance2dSquared(pressX, pressZ, x, z) < PRESS_TOLERANCE * PRESS_TOLERANCE
	pressX = nil
	if dragged then
		if pressKind ~= "feature" then
			return pressKind, pressKind == "unit" and pressID or nil
		elseif Spring.ValidFeatureID(pressID) then
			return pressKind, pressID
		end
	end

	local shroud = WG.shroud
	local isHidden = shroud and shroud.active and shroud.isFeatureHidden
	local featureID, featureDistance =
		nearest(x, z, Spring.GetFeaturesInCylinder(x, z, SEARCH_RADIUS), spGetFeaturePosition, isHidden)
	local unitID, unitDistance = nearest(x, z, Spring.GetUnitsInCylinder(x, z, SEARCH_RADIUS), spGetUnitPosition)
	if unitID and unitDistance <= featureDistance then
		return "unit", unitID
	elseif featureID then
		return "feature", featureID
	end
	return "ground"
end

return { press = press, at = at }
