---
--- Spawns the mission's units and features.
---

local tracking = GG["MissionAPI"].Modules.Tracking
local missionOrders = GG["MissionAPI"].Modules.Orders
local passengers = VFS.Include("luarules/mission_api/passengers.lua")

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

--- The grid cell each of an entry's units fills, and the way each faces.
local function placementOf(unit)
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

	local buildFacing = nil
	if unitDef.isImmobile then
		-- Round up to whole grid cells so snapping keeps the buildings evenly spaced.
		xsize = math.ceil(xsize / BUILD_GRID_SIZE) * BUILD_GRID_SIZE
		zsize = math.ceil(zsize / BUILD_GRID_SIZE) * BUILD_GRID_SIZE
		buildFacing = BAR.Utilities.FacingToNumber(facing)
	end

	return {
		unitDefID = unitDef.id,
		xsize = xsize,
		zsize = zsize,
		facing = facing,
		turnTo = turnTo,
		buildFacing = buildFacing,
	}
end

local function spawnPlacedUnit(unit, placement, pos)
	if placement.buildFacing then
		pos.x, pos.y, pos.z = Spring.Pos2BuildPos(placement.unitDefID, pos.x, pos.y, pos.z, placement.buildFacing)
	end
	return spawnUnit(unit, pos, placement.facing, placement.turnTo)
end

--- Spawns an entry's passengers aboard one of its transports.
local function spawnPassengers(unit, transportID)
	for _, passenger in ipairs(unit.passengers or {}) do
		-- A trigger on an earlier spawn can remove the transport.
		if not Spring.ValidUnitID(transportID) or Spring.GetUnitIsDead(transportID) then
			return
		end
		if passengers.HasRoom(transportID, passenger.unitDefName) then
			local x, y, z = Spring.GetUnitPosition(transportID)
			y = math.max(y, 0) -- tractor beams lift nothing that is under water
			local passengerID = spawnUnit({
				unitDefName = passenger.unitDefName,
				unitName = passenger.unitName,
				teamName = unit.teamName,
			}, { x = x, y = y, z = z }, 0)
			if passengerID and not Spring.GetUnitIsDead(passengerID) then
				passengers.Board(transportID, passengerID)
			end
		else
			local message = "[Mission API] No room in the transport for " .. passenger.unitDefName
			Spring.Log("loadout.lua", LOG.WARNING, message .. ": " .. tostring(unit.unitName or unit.unitDefName))
		end
	end
end

local function spawnUnitLoadout(unitLoadout)
	local entryUnitIDs = {}
	for index, unit in ipairs(unitLoadout or {}) do
		local placement = placementOf(unit)
		local center = unit.position
		local positions =
			generateGridPositions(center.x, center.y, center.z, unit.quantity or 1, placement.xsize, placement.zsize)
		local spawnedUnitIDs = {}
		for _, pos in ipairs(positions) do
			local unitID = spawnPlacedUnit(unit, placement, pos)
			spawnedUnitIDs[unitID] = true
			spawnPassengers(unit, unitID)
		end
		entryUnitIDs[index] = spawnedUnitIDs
	end

	-- Orders can target the units of any entry.
	for index, unit in ipairs(unitLoadout or {}) do
		if unit.orders then
			missionOrders.GiveOrders(entryUnitIDs[index], unit.orders)
		end
	end
end

--- Spawns units of several unit defs as one grid, with cells that fit the largest of them. Each unit is
--- placed as an entry's units are.
---@param unitDefCounts table<string, integer>
---@return integer[] unitIDs
local function spawnUnitGroup(unitDefCounts, position, teamID, orientation, unitName)
	local unitDefNames = table.keys(unitDefCounts)
	table.sort(unitDefNames)

	local units = {}
	local placements = {}
	local quantity, xsize, zsize = 0, 0.0, 0.0
	for index, unitDefName in ipairs(unitDefNames) do
		local unit = {
			unitDefName = unitDefName,
			position = position,
			orientation = orientation,
			teamName = teamID,
			unitName = unitName,
		}
		local placement = placementOf(unit)
		units[index], placements[index] = unit, placement
		quantity = quantity + unitDefCounts[unitDefName]
		xsize = math.max(xsize, placement.xsize)
		zsize = math.max(zsize, placement.zsize)
	end

	local positions = generateGridPositions(position.x, position.y, position.z, quantity, xsize, zsize)
	local unitIDs = {}
	local positionIndex = 0
	for index, unit in ipairs(units) do
		for _ = 1, unitDefCounts[unit.unitDefName] do
			positionIndex = positionIndex + 1
			unitIDs[#unitIDs + 1] = spawnPlacedUnit(unit, placements[index], positions[positionIndex])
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
