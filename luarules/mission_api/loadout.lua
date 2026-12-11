---
--- Loadout spawning logic used in :GamePreload() and the SpawnUnits and CreateFeatures actions.
---

local tracking = GG["MissionAPI"].Modules.Tracking
local missionOrders = GG["MissionAPI"].Modules.Orders

--- Orientation of unit and feature entries

local function orientationOf(entry)
	local orientation = entry.orientation
	if type(orientation) == "table" then
		local heading = BAR.Utilities.DirectionToHeading(entry.position.x, entry.position.z, orientation)
		return heading, BAR.Utilities.HeadingToFacing(heading)
	end
	local facing = orientation or 0
	return BAR.Utilities.FacingToHeading(facing), facing
end

--- Units

local BUILD_GRID_SIZE = Game.squareSize * Game.footprintScale

local function generateGridPositions(centerX, centerY, centerZ, quantity, xSpacing, zSpacing)
	local positions = {}
	if quantity <= 0 then
		return positions
	end

	-- Rows of the nearest square, and only the columns the quantity fills, centered on the point.
	local rows = math.ceil(math.sqrt(quantity))
	local columns = math.ceil(quantity / rows)
	-- From the first unit to the last, one spacing fewer than the units in a row or column.
	local xSpan = (columns - 1) * xSpacing
	local zSpan = (rows - 1) * zSpacing
	local left = centerX - math.floor(xSpan / 2)
	local top = centerZ - math.floor(zSpan / 2)
	local count = 0

	for x = left, left + xSpan, xSpacing do
		for z = top, top + zSpan, zSpacing do
			if count >= quantity then
				return positions
			end
			table.insert(positions, { x = x, y = centerY or Spring.GetGroundHeight(x, z), z = z })
			count = count + 1
		end
	end
	return positions
end

local function spawnUnit(unit, pos, facing, heading)
	-- Make unitName available to MetaUnitAdded call-in which gets triggered by Spring.CreateUnit
	-- A trigger there can spawn units inside this CreateUnit, so the outer values are put back after it
	local mapi = GG.MissionAPI
	local inProgressSpawnName = mapi.nameOfUnitBeingSpawned
	local inProgressSpawnIsBeingBuilt = mapi.spawnedUnitIsBeingBuilt
	local inProgressSpawnUnitID = mapi.unitIDBeingSpawned
	mapi.nameOfUnitBeingSpawned = unit.unitName
	mapi.spawnedUnitIsBeingBuilt = unit.construction
	mapi.unitIDBeingSpawned = nil
	local unitID = Spring.CreateUnit(unit.unitDefName, pos.x, pos.y, pos.z, facing, unit.teamName, unit.construction)
	mapi.nameOfUnitBeingSpawned = inProgressSpawnName
	mapi.spawnedUnitIsBeingBuilt = inProgressSpawnIsBeingBuilt
	mapi.unitIDBeingSpawned = inProgressSpawnUnitID

	if unitID and heading then
		-- Keep the slope the unit was created standing on.
		local _, upDir = Spring.GetUnitVectors(unitID)
		Spring.SetUnitHeadingAndUpDir(unitID, heading, upDir[1], upDir[2], upDir[3])
	end

	if unitID and unit.neutral then
		Spring.SetUnitNeutral(unitID, true)
	end

	if unitID and unit.color and GG.UnitColor then
		GG.UnitColor.Set(unitID, unit.color)
	end

	tracking.TrackUnit(unit.unitName, unitID)

	return unitID
end

local function spawnUnitLoadout(unitLoadout)
	local entryUnitIDs = {}
	for index, unit in ipairs(unitLoadout or {}) do
		local spacing = unit.spacing or 0
		---@type table
		local unitDef = UnitDefNames[unit.unitDefName]
		local xsize = unitDef.xsize * Game.squareSize + spacing
		local zsize = unitDef.zsize * Game.squareSize + spacing

		-- Buildings keep the nearest of the four facings.
		local heading, facing = orientationOf(unit)
		local turnTo = nil
		if type(unit.orientation) == "table" and not unitDef.isImmobile then
			turnTo = heading
		end

		-- adjust for facing of non-square units
		if BAR.Utilities.IsFacingEW(facing) then
			xsize, zsize = zsize, xsize
		end

		local snapToBuildGrid = unitDef.isImmobile
		local buildFacing
		if snapToBuildGrid then
			-- Round up to whole grid cells so snapping keeps the buildings evenly spaced.
			xsize = math.ceil(xsize / BUILD_GRID_SIZE) * BUILD_GRID_SIZE
			zsize = math.ceil(zsize / BUILD_GRID_SIZE) * BUILD_GRID_SIZE
			buildFacing = BAR.Utilities.FacingToNumber(facing)
		end

		local center = unit.position
		local positions = generateGridPositions(center.x, center.y, center.z, unit.quantity or 1, xsize, zsize)
		local spawnedUnitIDs = {}
		for _, pos in ipairs(positions) do
			if snapToBuildGrid then
				pos.x, pos.y, pos.z = Spring.Pos2BuildPos(unitDef.id, pos.x, pos.y, pos.z, buildFacing)
			end
			spawnedUnitIDs[spawnUnit(unit, pos, facing, turnTo)] = true
		end
		entryUnitIDs[index] = spawnedUnitIDs
	end

	-- Orders can target the units of any entry.
	for index, unit in ipairs(unitLoadout or {}) do
		missionOrders.GiveOrders(entryUnitIDs[index], unit.orders)
	end
end

--- Spawns units of several unit defs as one grid, with cells that fit the largest of them.
---@param unitDefCounts table<string, integer>
---@return integer[] unitIDs
local function spawnUnitGroup(unitDefCounts, position, teamID, orientation, unitName)
	local unitDefNames = table.keys(unitDefCounts)
	table.sort(unitDefNames)

	local quantity = 0
	local cellSize = 0
	for _, unitDefName in ipairs(unitDefNames) do
		local unitDef = UnitDefNames[unitDefName]
		---@cast unitDef table
		quantity = quantity + unitDefCounts[unitDefName]
		cellSize = math.max(cellSize, unitDef.xsize, unitDef.zsize)
	end
	cellSize = cellSize * Game.squareSize

	local unit = { position = position, orientation = orientation, teamName = teamID, unitName = unitName }
	local heading, facing = orientationOf(unit)
	local turnTo = type(orientation) == "table" and heading or nil
	-- Without a height, each unit stands on the ground under it.
	local positions = generateGridPositions(position.x, nil, position.z, quantity, cellSize, cellSize)

	local unitIDs = {}
	local positionIndex = 0
	for _, unitDefName in ipairs(unitDefNames) do
		unit.unitDefName = unitDefName
		for _ = 1, unitDefCounts[unitDefName] do
			positionIndex = positionIndex + 1
			unitIDs[#unitIDs + 1] = spawnUnit(unit, positions[positionIndex], facing, turnTo)
		end
	end
	return unitIDs
end

--- Features

local gaiaTeamID = Spring.GetGaiaTeamID()

local corpseToUnitDefName = {}
for _, unitDef in pairs(UnitDefs) do
	if unitDef.corpse and FeatureDefNames[unitDef.corpse] then
		corpseToUnitDefName[unitDef.corpse] = unitDef.name
	end
end

local function spawnFeature(featureDefName, x, y, z, heading, facing, featureName)
	-- A trigger in FeatureCreated can create features inside this CreateFeature.
	local mapi = GG.MissionAPI
	local inProgressSpawnName = mapi.nameOfFeatureBeingSpawned
	local inProgressSpawnDefID = mapi.defIDOfFeatureBeingSpawned
	mapi.nameOfFeatureBeingSpawned = featureName
	mapi.defIDOfFeatureBeingSpawned = FeatureDefNames[featureDefName].id
	local featureID = Spring.CreateFeature(featureDefName, x, y, z, heading, gaiaTeamID)
	mapi.nameOfFeatureBeingSpawned = inProgressSpawnName
	mapi.defIDOfFeatureBeingSpawned = inProgressSpawnDefID
	local unitDefName = corpseToUnitDefName[featureDefName]

	if featureID and unitDefName then
		Spring.SetFeatureResurrect(featureID, unitDefName, facing)
	end
	tracking.TrackFeature(featureName, featureID)
end

local function spawnFeatureLoadout(featureLoadout)
	for _, feature in ipairs(featureLoadout or {}) do
		local x, y, z = feature.position.x, feature.position.y, feature.position.z
		y = y or Spring.GetGroundHeight(x, z)
		local heading, facing = orientationOf(feature)
		spawnFeature(feature.featureDefName, x, y, z, heading, facing, feature.featureName)
	end
end

return {
	SpawnUnitLoadout = spawnUnitLoadout,
	SpawnUnitGroup = spawnUnitGroup,
	SpawnFeatureLoadout = spawnFeatureLoadout,
}
