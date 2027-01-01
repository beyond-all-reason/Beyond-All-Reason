local widget = widget ---@type RulesUnsyncedCallins

-- When performing an area command for one of the `allowedCommands` below:
-- - If enemy unit is targeted then targetAllegiance=ENEMY_UNITS otherwise targetAllegiance=targetTeamId
-- - If Ctrl is pressed and hovering over a unit, targets all units in the area.
--   For wrecks, it targets all wrecks with the same tech level unless splitting with Shift+Meta.
--   Ctrl has special-case interactions with area commands:
--   - Attack + Ctrl removes matching queued attacks instead of adding any.
--   - Attack + Ctrl + Meta filters as usual (queue front; split targets with Shift).
--   - Set Target + Ctrl also issues "sticky" orders that are kept after Stop.
-- - If Alt is pressed and hovering over a unit, targets all units that share the same unitDefId in the area.
-- - If Meta is pressed, orders are put in front of the order queue.
-- - If Meta and Shift are pressed, splits orders between selected units. Orders are placed at the end of the queue
function widget:GetInfo()
	return {
		name = "Area Command Filter",
		desc = "Hold Alt or Ctrl with an area command (Reclaim, Load, Attack, etc.) centered on a unit or feature to filter targets.",
		author = "SuperKitowiec. Based on Specific Unit Reclaimer and Loader by Google Frog",
		date = "October 16, 2025",
		license = "GNU GPL, v2 or later",
		layer = -1, -- Has to be run before Smart Area Reclaim widget
		enabled = true,
	}
end

-- Localized functions for performance
local tableInsert = table.insert
local tableSort = table.sort
local mathFloor = math.floor
local mathMax = math.max

local spGiveOrderToUnitArray = Spring.GiveOrderToUnitArray
local spGiveOrderArrayToUnitArray = Spring.GiveOrderArrayToUnitArray
local spGetSelectedUnits = Spring.GetSelectedUnits
local spGetUnitsInCylinder = Spring.GetUnitsInCylinder
local spWorldToScreenCoords = Spring.WorldToScreenCoords
local spTraceScreenRay = Spring.TraceScreenRay
local spGetUnitDefID = Spring.GetUnitDefID
local spGetUnitAllyTeam = Spring.GetUnitAllyTeam
local spGetUnitTeam = Spring.GetUnitTeam
local spGetUnitNeutral = Spring.GetUnitNeutral
local spGetFeatureDefID = Spring.GetFeatureDefID
local spGetFeaturesInCylinder = Spring.GetFeaturesInCylinder
local spGetSpectatingState = Spring.GetSpectatingState
local spGetMyAllyTeamID = Spring.GetLocalAllyTeamID
local spGetUnitIsTransporting = Spring.GetUnitIsTransporting
local spGetUnitPosition = Spring.GetUnitPosition
local spGetFeaturePosition = Spring.GetFeaturePosition
local spGetUnitArrayCentroid = Spring.GetUnitArrayCentroid
local spGetFeatureResurrect = Spring.GetFeatureResurrect

local ENEMY_UNITS = Spring.ENEMY_UNITS
local ALLY_UNITS = Spring.ALLY_UNITS
local ALL_UNITS = Spring.ALL_UNITS
local FEATURE = "feature"
local UNIT = "unit"
local compactAttack = VFS.Include("common/luaUtilities/attack_list_supported.lua")
local giveNativeAttackOrders = VFS.Include("common/luaUtilities/native_attack_orders.lua")
local CMD_UNIT_SET_TARGETS = GameCMD.UNIT_SET_TARGETS

local objectifiedUnitDefs = {}
for unitDefID, unitDef in pairs(UnitDefs) do
	if unitDef.customParams.objectify then
		objectifiedUnitDefs[unitDefID] = true
	end
end

local commandLimit = 2000

local function splitRivers(...)
	return require("modules/split_targets").Rivers(...)
end
local function splitRoundRobin(...)
	return require("modules/split_targets").RoundRobin(...)
end
local sendTargetList = VFS.Include("common/luaUtilities/target_list_orders.lua")

local myAllyTeamID

---------------------------------------------------------------------------------------
--- Target sorting logic (pick the closest first)
---------------------------------------------------------------------------------------

---@param position1 table {x, y, z}
---@param position2 table {x, y, z}
local function distanceSq(position1, position2)
	local dx = position1.x - position2.x
	local dz = position1.z - position2.z
	return dx * dx + dz * dz
end

---@return table {x, y, z}
local function toPositionTable(x, y, z)
	return { x = x, y = y, z = z }
end

----------------------------------------------------------------------------------------------------------
--- Logic which distributes targets between transports. Should be split and extracted to separate widget
--- Preferably after https://github.com/beyond-all-reason/Beyond-All-Reason/pull/5738 will be merged
----------------------------------------------------------------------------------------------------------

-- Multiplier to convert footprints sizes
-- see SPRING_FOOTPRINT_SCALE in GlobalConstants.h in recoil engine repo for details
-- https://github.com/beyond-all-reason/RecoilEngine/blob/master/rts%2FSim%2FMisc%2FGlobalConstants.h
local springFootprintScale = Game.footprintScale

---@type table<number, TransportDef>
local transportDefs = {}
local cantBeTransported = {}
local unitMass = {}
local unitXSize = {}

for defId, def in pairs(UnitDefs) do
	if def.transportSize and def.transportSize > 0 then
		---@class TransportDef
		transportDefs[defId] = {
			massLimit = def.transportMass,
			maxCapacity = def.transportCapacity,
			sizeLimit = def.transportSize,
			health = def.health,
		}
	end
	unitMass[defId] = def.mass
	unitXSize[defId] = def.xsize
	cantBeTransported[defId] = def.cantBeTransported
end

local canAttack, canCapture, canReclaim = {}, {}, {}
local canGuard, canRepair, canResurrect = {}, {}, {}
local canSetTarget = {}

for unitDefID, unitDef in pairs(UnitDefs) do
	canAttack[unitDefID] = unitDef.canAttack and unitDef.maxWeaponRange > 0 or nil
	-- TODO: can_set_target seems like a good customparam to verify at alldefs.
	if (unitDef.canAttack or unitDef.customParams.allow_set_target) and unitDef.maxWeaponRange > 0 then
		for _, weapon in pairs(unitDef.weapons) do
			local weaponDef = WeaponDefs[weapon.weaponDef] ---@as table
			if
				weapon.slavedTo == 0
				and weaponDef.type ~= "Shield"
				and not (unitDef.canManualFire and weaponDef.manualFire)
				and weaponDef.range > 10
			then
				canSetTarget[unitDefID] = true
				break
			end
		end
	end
	canCapture[unitDefID] = unitDef.canCapture or nil
	canGuard[unitDefID] = unitDef.canGuard or nil
	canRepair[unitDefID] = not unitDef.isFactory and (unitDef.canRepair or unitDef.canAssist) or nil
	canReclaim[unitDefID] = unitDef.canReclaim or nil
	canResurrect[unitDefID] = unitDef.canResurrect or nil
end

--- @return table<number,table<number>> Map of transportId -> array of passengerIds
local function distributeTargetsToTransports(transports, targets)
	---@type table<number,TransportData>
	local transportTypeDataMap = {}
	local validTransportsForUnitTypeMap = {}
	local passengerPriorities = {}
	local passengerPositions = {}

	-- 1. Find transports with capacity
	for _, transportUnitId in ipairs(transports) do
		local transportDefId = spGetUnitDefID(transportUnitId)
		if transportDefId then
			local transportDef = transportDefs[transportDefId]
			if transportDef then
				local transportedUnits = spGetUnitIsTransporting(transportUnitId)
				local maxCapacity = transportDef.maxCapacity
				local remainingCapacity = maxCapacity - (transportedUnits and #transportedUnits or 0)

				if remainingCapacity > 0 then
					if not transportTypeDataMap[transportDefId] then
						---@class TransportData
						---@field transportsInfo table<number,TransportInfo>
						transportTypeDataMap[transportDefId] = {
							transportsInfo = {},
							transportIdsList = {},
							allValidPassengers = {},
							passengersByPriority = {},
							maxPriority = -1,
							transportHealth = transportDef.health,
						}
					end
					local position = toPositionTable(spGetUnitPosition(transportUnitId))
					---@class TransportInfo
					local transportInfo = { capacity = remainingCapacity, position = position }
					transportTypeDataMap[transportDefId].transportsInfo[transportUnitId] = transportInfo
					tableInsert(transportTypeDataMap[transportDefId].transportIdsList, transportUnitId)
				end
			end
		end
	end

	-- 2. Match passengers to transport types
	for transDefId, transportTypeData in pairs(transportTypeDataMap) do
		local transportDef = transportDefs[transDefId]
		local transportMassLimit = transportDef.massLimit
		local transportSizeLimit = transportDef.sizeLimit

		for _, targetId in ipairs(targets) do
			local passengerDefId = spGetUnitDefID(targetId)
			if passengerDefId then
				local isValid = false
				local position = toPositionTable(spGetUnitPosition(targetId))
				passengerPositions[targetId] = position
				validTransportsForUnitTypeMap[passengerDefId] = validTransportsForUnitTypeMap[passengerDefId] or {}

				if validTransportsForUnitTypeMap[passengerDefId][transDefId] then
					isValid = true
				elseif not cantBeTransported[passengerDefId] then
					local passengerFootprintX = unitXSize[passengerDefId] / springFootprintScale
					if unitMass[passengerDefId] <= transportMassLimit and passengerFootprintX <= transportSizeLimit then
						isValid = true
						validTransportsForUnitTypeMap[passengerDefId][transDefId] = true
					end
				end
				if isValid then
					passengerPriorities[targetId] = (passengerPriorities[targetId] or 0) + 1
					tableInsert(transportTypeData.allValidPassengers, targetId)
				end
			end
		end
		if #transportTypeData.allValidPassengers == 0 then
			transportTypeDataMap[transDefId] = nil
		end
	end

	local orderedTransportDefs = {}

	for transDefId, transportTypeData in pairs(transportTypeDataMap) do
		local maxPriority = -1

		-- 3. Sort passengers (hardest to transport first)
		tableSort(transportTypeData.allValidPassengers, function(a, b)
			return passengerPriorities[a] < passengerPriorities[b]
		end)

		-- 4. Group passengers by priority
		for _, passengerId in ipairs(transportTypeData.allValidPassengers) do
			local priority = passengerPriorities[passengerId]
			if priority > maxPriority then
				maxPriority = priority
			end
			if not transportTypeData.passengersByPriority[priority] then
				transportTypeData.passengersByPriority[priority] = {}
			end
			tableInsert(transportTypeData.passengersByPriority[priority], passengerId)
		end
		transportTypeData.maxPriority = maxPriority

		tableInsert(orderedTransportDefs, transDefId)
	end

	-- 5. Sort transport types
	tableSort(orderedTransportDefs, function(a, b)
		local passengerA = transportTypeDataMap[a].allValidPassengers[1]
		local passengerB = transportTypeDataMap[b].allValidPassengers[1]

		-- Transports with lowest capabilities are chosen first.
		if passengerPriorities[passengerA] ~= passengerPriorities[passengerB] then
			return passengerPriorities[passengerA] > passengerPriorities[passengerB]
		end

		-- In case of tie, we want the sturdier transport first as it will be the first to pick up bigger units
		return transportTypeDataMap[a].transportHealth > transportTypeDataMap[b].transportHealth
	end)

	-- 6. Distribute passengers.
	local alreadyAssignedPassengers = {}
	local passengerAssignments = {}

	--- We want to fill 'smallest' transports first to avoid situation where "bigger" transports get filled
	--- with small units and "small" transports remain empty. After picking transport we search for passengers.
	--- Passengers are grouped by priority - the smaller the number, the harder they are to transport.
	--- We start with the hardest passengers and pick the one which is the closest to the transport. We look at lower
	--- priority passengers only when there are no one left in the higher bracket.
	for _, transDefId in ipairs(orderedTransportDefs) do
		local transportTypeData = transportTypeDataMap[transDefId]
		local passengersByPriority = transportTypeData.passengersByPriority
		local transportIds = transportTypeData.transportIdsList
		local transportsInfo = transportTypeData.transportsInfo

		for _, transportId in ipairs(transportIds) do
			local transportInfo = transportsInfo[transportId]
			local transportPos = transportInfo.position

			while transportInfo.capacity > 0 do
				local bestPassengerId
				local passengerFound = false

				for priority = 1, transportTypeData.maxPriority do
					local passengers = passengersByPriority[priority]
					if passengers then
						local closestPassengerId
						local closestDistSq

						for _, passengerId in ipairs(passengers) do
							if not alreadyAssignedPassengers[passengerId] then
								local passengerPos = passengerPositions[passengerId]
								local distSq = distanceSq(transportPos, passengerPos)

								if closestDistSq == nil or distSq < closestDistSq then
									closestDistSq = distSq
									closestPassengerId = passengerId
								end
							end
						end

						if closestPassengerId then
							bestPassengerId = closestPassengerId

							if not passengerAssignments[transportId] then
								passengerAssignments[transportId] = {}
							end
							tableInsert(passengerAssignments[transportId], bestPassengerId)

							alreadyAssignedPassengers[bestPassengerId] = true
							transportInfo.capacity = transportInfo.capacity - 1
							passengerFound = true
							break
						end
					end
				end

				if not passengerFound then
					break
				end
			end
		end
	end

	return passengerAssignments
end

-- Tractor beam transports seat, claim and queue their passengers their own way.
if Spring.GetModOptions and Spring.GetModOptions().beta_tractorbeam then
	distributeTargetsToTransports = VFS.Include("luaui/Include/tractor_load_split.lua")
end

---------------------------------------------------------------------------------------
--- End of transport logic
---------------------------------------------------------------------------------------

local function sortTargetsByDistance(selectedUnits, filteredTargets, closestFirst)
	local avgPosition = toPositionTable(spGetUnitArrayCentroid(selectedUnits))
	tableSort(filteredTargets, function(targetIdA, targetIdB)
		local positionA, positionB

		-- Have to convert back to featureId
		if targetIdA >= Game.maxUnits then
			positionA = toPositionTable(spGetFeaturePosition(targetIdA - Game.maxUnits))
			positionB = toPositionTable(spGetFeaturePosition(targetIdB - Game.maxUnits))
		else
			positionA = toPositionTable(spGetUnitPosition(targetIdA))
			positionB = toPositionTable(spGetUnitPosition(targetIdB))
		end

		if closestFirst then
			return distanceSq(avgPosition, positionA) < distanceSq(avgPosition, positionB)
		else
			return distanceSq(avgPosition, positionA) > distanceSq(avgPosition, positionB)
		end
	end)
end

-- Keep Set Target orders sticky after Stop.
local commandInheritsCtrl = {
	[GameCMD.UNIT_SET_TARGET] = true,
	[GameCMD.UNIT_SET_TARGET_NO_GROUND] = true,
}

-- Keep Ctrl removal consistent for drags starting on ground or units; Meta retains queue insertion/splitting.
local function leaveToEngine(cmdId, options)
	return cmdId == CMD.ATTACK and options.ctrl and not options.meta
end

-- The engine only reads these, so one table per modifier set is shared by all orders.
local OPTS_NONE = {}
local OPTS_SHIFT = { "shift" }
local OPTS_CTRL = { "ctrl" }
local OPTS_CTRL_SHIFT = { "ctrl", "shift" }

local function giveOrders(cmdId, selectedUnits, filteredTargets, options, maxCommands)
	maxCommands = maxCommands or commandLimit
	local selectedUnitsLen = #selectedUnits
	local keepCtrl = options.ctrl and commandInheritsCtrl[cmdId]

	-- Every order after the first is queued; the first one only when Shift is held.
	local queuedOpts = keepCtrl and OPTS_CTRL_SHIFT or OPTS_SHIFT
	local firstOpts = options.shift and queuedOpts or (keepCtrl and OPTS_CTRL or OPTS_NONE)
	local insertFront = options.meta and not options.shift
	local insertedOptions = keepCtrl and CMD.OPT_CTRL or 0

	for i, targetId in ipairs(filteredTargets) do
		if insertFront then
			spGiveOrderToUnitArray(selectedUnits, CMD.INSERT, { 0, cmdId, insertedOptions, targetId }, CMD.OPT_ALT)
		else
			spGiveOrderToUnitArray(selectedUnits, cmdId, { targetId }, i == 1 and firstOpts or queuedOpts)
		end
		if i * selectedUnitsLen > maxCommands then
			return
		end
	end
end

local function sortClosestToGroup(units, targets)
	sortTargetsByDistance(units, targets, true)
end

local function giveTargetList(listCommandID, selectedUnits, targetIDs, options)
	if listCommandID == CMD.ATTACK then
		return giveNativeAttackOrders(selectedUnits, targetIDs, options, spGiveOrderArrayToUnitArray)
	end
	return sendTargetList(listCommandID, selectedUnits, targetIDs, options, spGiveOrderToUnitArray)
end

local function splitTargetsPerUnit(selectedUnits, filteredTargets, splitStrategy)
	local split = splitStrategy or splitRivers
	return split(selectedUnits, filteredTargets, spGetUnitPosition, sortClosestToGroup, #selectedUnits)
end

--- Each unit gets a chunk of the queue
local function splitOrders(cmdId, selectedUnits, filteredTargets, options, splitStrategy)
	local selectedUnitsLen = #selectedUnits
	local maxAllowedTargetsPerUnit = mathMax(mathFloor(commandLimit / selectedUnitsLen), 1)

	local unitTargetsMap = splitTargetsPerUnit(selectedUnits, filteredTargets, splitStrategy)
	for selectedUnitId, targets in pairs(unitTargetsMap) do
		giveOrders(cmdId, { selectedUnitId }, targets, options, maxAllowedTargetsPerUnit)
	end
end

--- All units share the same order queue. Queue can be distributed with shift+meta
local function defaultHandler(cmdId, selectedUnits, filteredTargets, options, splitStrategy)
	if options.shift and options.meta then
		splitOrders(cmdId, selectedUnits, filteredTargets, options, splitStrategy)
	else
		-- when meta is held it puts orders at the front of the queue so it reverses their order.
		-- sorting has to be reversed to fix that
		local closestFirst = not options.meta
		sortTargetsByDistance(selectedUnits, filteredTargets, closestFirst)
		giveOrders(cmdId, selectedUnits, filteredTargets, options)
	end
end

--- Batching shrinks the packets, but the engine still queues one Attack per unit and target.
--- Above the command limit those orders stay with the splitter. Set Target lists are shared, so they have no such product.
local function exceedsCommandLimit(cmdId, selectedUnits, filteredTargets)
	return not compactAttack and cmdId == CMD.ATTACK and #selectedUnits * #filteredTargets > commandLimit
end

local function targetListHandler(cmdId, selectedUnits, filteredTargets, options, splitStrategy)
	if exceedsCommandLimit(cmdId, selectedUnits, filteredTargets) then
		return defaultHandler(cmdId, selectedUnits, filteredTargets, options, splitStrategy)
	end
	local attackCommand = compactAttack and GameCMD.ATTACK_TARGETS or CMD.ATTACK
	local listCommandID = cmdId == CMD.ATTACK and attackCommand or CMD_UNIT_SET_TARGETS
	if options.shift and options.meta then
		local unitTargetsMap = splitTargetsPerUnit(selectedUnits, filteredTargets, splitStrategy)
		for selectedUnitID, targetIDs in pairs(unitTargetsMap) do
			giveTargetList(listCommandID, { selectedUnitID }, targetIDs, options)
		end
	else
		sortTargetsByDistance(selectedUnits, filteredTargets, true)
		giveTargetList(listCommandID, selectedUnits, filteredTargets, options)
	end
end

--- Each transport picks one target. Every selected unit is a transport by this point.
local function loadUnitsHandler(cmdId, selectedUnits, filteredTargets, options)
	local passengerAssignments = distributeTargetsToTransports(selectedUnits, filteredTargets, options.shift)
	-- distributeTargetsToTransports already sorted the targets so no sortTargetsByDistance call here
	for transportId, targetIds in pairs(passengerAssignments) do
		giveOrders(cmdId, { transportId }, targetIds, options)
	end
end

---@class CommandConfig
---@field handle function
---@field allowedTargetTypes table
---@field targetAllegiance number AllUnits = -1, MyUnits = -2, AllyUnits = -3, EnemyUnits = -4
---@field capableDefs table<number, true>
---@field splitStrategy function? Pins the split strategy instead of choosing it by selection size.

local function commandConfig(targetTypes, targetAllegiance, capableDefs, handler, splitStrategy)
	local config = {} --- @type CommandConfig
	config.handle = handler or defaultHandler
	config.allowedTargetTypes = table.toSet(targetTypes)
	config.targetAllegiance = targetAllegiance
	config.capableDefs = capableDefs
	config.splitStrategy = splitStrategy
	return config
end

---@type table<number, CommandConfig>
local allowedCommands = {
	[CMD.ATTACK] = commandConfig({ UNIT }, ENEMY_UNITS, canAttack, targetListHandler),
	[CMD.CAPTURE] = commandConfig({ UNIT }, ENEMY_UNITS, canCapture),
	-- Set Target does not move the unit, so its split has no distance to shorten:
	[GameCMD.UNIT_SET_TARGET] = commandConfig({ UNIT }, ENEMY_UNITS, canSetTarget, targetListHandler, splitRoundRobin),
	[GameCMD.UNIT_SET_TARGET_NO_GROUND] = commandConfig(
		{ UNIT },
		ENEMY_UNITS,
		canSetTarget,
		targetListHandler,
		splitRoundRobin
	),
	[CMD.GUARD] = commandConfig({ UNIT }, ALLY_UNITS, canGuard),
	[CMD.REPAIR] = commandConfig({ UNIT }, ALLY_UNITS, canRepair),
	[CMD.RECLAIM] = commandConfig({ UNIT, FEATURE }, ALL_UNITS, canReclaim),
	[CMD.LOAD_UNITS] = commandConfig({ UNIT }, ALL_UNITS, transportDefs, loadUnitsHandler),
	[CMD.RESURRECT] = commandConfig({ FEATURE }, nil, canResurrect),
}

local function getCapableUnits(selectedUnits, capableDefs)
	local firstDrop
	for index = 1, #selectedUnits do
		if not capableDefs[spGetUnitDefID(selectedUnits[index])] then
			firstDrop = index
			break
		end
	end

	if not firstDrop then
		return selectedUnits[1] and selectedUnits or nil
	end

	local keep, count = {}, firstDrop - 1
	for index = 1, count do
		keep[index] = selectedUnits[index]
	end
	for index = firstDrop + 1, #selectedUnits do
		local unitID = selectedUnits[index]
		if capableDefs[spGetUnitDefID(unitID)] then
			count = count + 1
			keep[count] = unitID
		end
	end
	return count > 0 and keep or nil
end

local function filterUnits(targetId, cmdX, cmdZ, radius, options, targetAllegiance)
	local ctrl = options.ctrl
	local filteredTargets = {}
	local unitDefId = spGetUnitDefID(targetId)
	if not (ctrl or unitDefId) then
		return nil
	end

	local isEnemyTarget = spGetUnitAllyTeam(targetId) ~= myAllyTeamID
	if isEnemyTarget and targetAllegiance ~= ALL_UNITS and targetAllegiance ~= ENEMY_UNITS then
		-- targeting enemy when only allies are allowed
		return nil
	end

	if isEnemyTarget then
		targetAllegiance = ENEMY_UNITS
	else
		targetAllegiance = spGetUnitTeam(targetId)
	end

	local unitsInArea = spGetUnitsInCylinder(cmdX, cmdZ, radius, targetAllegiance)

	if not unitsInArea then
		return nil
	end

	if ctrl then
		return unitsInArea
	end

	for i = 1, #unitsInArea do
		local unitID = unitsInArea[i]
		if spGetUnitDefID(unitID) == unitDefId then
			tableInsert(filteredTargets, unitID)
		end
	end

	return filteredTargets
end

--- Attack and Set Target skip neutral walls unless the area holds nothing else.
local excludesWalls = {
	[CMD.ATTACK] = true,
	[GameCMD.UNIT_SET_TARGET] = true,
	[GameCMD.UNIT_SET_TARGET_NO_GROUND] = true,
}

local function excludeNeutralWalls(targets)
	if not targets or not targets[1] then
		return
	end

	local targetsWithoutNeutralWalls = {}
	for index = 1, #targets do
		local targetID = targets[index]
		---@cast targetID integer
		if not objectifiedUnitDefs[spGetUnitDefID(targetID)] or not spGetUnitNeutral(targetID) then
			targetsWithoutNeutralWalls[#targetsWithoutNeutralWalls + 1] = targetID
		end
	end
	return targetsWithoutNeutralWalls[1] and targetsWithoutNeutralWalls or targets
end

local function getTechLevel(unitDefName)
	local unitDef = UnitDefNames[unitDefName]
	return unitDef and unitDef.customParams.techlevel
end

local function filterFeatures(targetId, cmdX, cmdZ, radius, options, targetUnitDefName)
	local alt = options.alt
	local ctrl = options.ctrl
	-- Ctrl selects the area for splitting, rather than restricting wrecks by tech level.
	local split = ctrl and options.shift and options.meta
	local filteredTargets = {}
	local featureDefId = spGetFeatureDefID(targetId)
	if not featureDefId then
		return nil
	end

	local featuresInArea = spGetFeaturesInCylinder(cmdX, cmdZ, radius)
	if not featuresInArea then
		return nil
	end

	local targetTechLevel
	if ctrl and not split then
		targetTechLevel = getTechLevel(targetUnitDefName)
	end

	for i = 1, #featuresInArea do
		local featureId = featuresInArea[i]
		---@cast featureId integer
		local shouldInsert = alt and spGetFeatureDefID(featureId) == featureDefId
		if split and not alt then
			shouldInsert = true
		elseif ctrl and not split then
			local unitDefName = spGetFeatureResurrect(featureId)
			local unitTechLevel = getTechLevel(unitDefName)
			if unitTechLevel == targetTechLevel then
				shouldInsert = true
			end
		end
		if shouldInsert then
			if not Engine.FeatureSupport.noOffsetForFeatureID then
				-- featureId is normalised to Game.maxUnits + featureId because of:
				-- https://springrts.com/wiki/Lua_CMDs#CMDTYPE.ICON_UNIT_FEATURE_OR_AREA
				-- "expect 1 parameter in return (unitd or Game.maxUnits+featureid)"
				-- offset due to be removed in future engine version
				featureId = featureId + Game.maxUnits
			end
			tableInsert(filteredTargets, featureId)
		end
	end
	return filteredTargets
end

-- Keep the object under the cursor when the drag starts. Reconstructing it
-- from the ground-space area center can pick a different object for aircraft.
local areaStart

local MINIMAP_FEATURE_PIXELS = 8 -- how far from the cursor a feature is found on the minimap
local WORLD_SEARCH_RADIUS = 60 -- how far from an area's center its target is found outside the view

local function findNearest(x, z, objectIDs, getPosition, isHidden)
	local nearestID, nearestDistSq
	for _, objectID in ipairs(objectIDs) do
		local objectX, _, objectZ = getPosition(objectID)
		if objectX and not (isHidden and isHidden(objectID)) then
			local dx, dz = objectX - x, objectZ - z
			local distSq = dx * dx + dz * dz
			if not nearestDistSq or distSq < nearestDistSq then
				nearestID, nearestDistSq = objectID, distSq
			end
		end
	end
	return nearestID, nearestDistSq
end

local function findNearestFeature(x, z, radius)
	local shroud = WG.shroud
	local isHidden = shroud and shroud.active and shroud.isFeatureHidden
	return findNearest(x, z, spGetFeaturesInCylinder(x, z, radius), spGetFeaturePosition, isHidden)
end

-- An area drawn in a PIP can be outside the view, where no screen ray reaches its center.
local function findTargetInWorld(x, z, command)
	local unitID, unitDistSq, featureID, featureDistSq
	if command.allowedTargetTypes[UNIT] then
		local units = spGetUnitsInCylinder(x, z, WORLD_SEARCH_RADIUS, command.targetAllegiance)
		unitID, unitDistSq = findNearest(x, z, units, spGetUnitPosition)
	end
	if command.allowedTargetTypes[FEATURE] then
		featureID, featureDistSq = findNearestFeature(x, z, WORLD_SEARCH_RADIUS)
	end
	if featureID and not (unitID and unitDistSq <= featureDistSq) then
		return FEATURE, featureID
	elseif unitID then
		return UNIT, unitID
	end
end

-- A trace through the minimap returns a unit or the ground, never a feature.
local function traceMinimapFeature(x, y)
	local _, position = spTraceScreenRay(x, y, true, true)
	local _, _, sizeX, sizeY = Spring.GetMiniMapGeometry()
	if not (position and sizeX and sizeX > 0 and sizeY > 0) then
		return
	end
	local elmosPerPixel = mathMax(Game.mapSizeX, Game.mapSizeZ) / mathMax(sizeX, sizeY)
	local radius = MINIMAP_FEATURE_PIXELS * elmosPerPixel
	local nearestID = findNearestFeature(position[1], position[3], radius)
	if nearestID then
		return FEATURE, nearestID
	end
end

function widget:MousePress(x, y, button)
	areaStart = nil
	if button ~= 1 and button ~= 3 then
		return false
	end
	local _, commandID = Spring.GetActiveCommand()
	local command = allowedCommands[commandID]
	if not command then
		return false
	end
	local allowedTargetTypes = command.allowedTargetTypes
	if allowedTargetTypes[UNIT] then
		-- through the minimap when the cursor is over it
		local targetType, targetID = spTraceScreenRay(x, y, false, true)
		areaStart = { commandID = commandID, button = button, targetType = targetType, targetID = targetID }
	end
	if
		allowedTargetTypes[FEATURE]
		and not (areaStart and areaStart.targetType == UNIT)
		and Spring.IsAboveMiniMap(x, y)
	then
		local targetType, targetID = traceMinimapFeature(x, y)
		areaStart = { commandID = commandID, button = button, targetType = targetType, targetID = targetID }
	end
	return false
end

function widget:Update()
	if not areaStart then
		return
	end
	-- This widget does not own the mouse, so it receives no MouseRelease.
	-- CommandNotify runs before Update when the engine handles the release.
	local _, _, leftPressed, _, rightPressed = Spring.GetMouseState()
	if not ((areaStart.button == 1 and leftPressed) or (areaStart.button == 3 and rightPressed)) then
		areaStart = nil
	end
end

function widget:CommandNotify(cmdId, params, options)
	local start = areaStart
	areaStart = nil

	if #params ~= 4 then
		return false
	end
	if leaveToEngine(cmdId, options) then
		return false
	end

	local currentCommand = allowedCommands[cmdId]
	if not currentCommand then
		return false
	end

	local capableUnits = getCapableUnits(spGetSelectedUnits(), currentCommand.capableDefs)
	if not capableUnits then
		return false
	end

	local cmdX, cmdY, cmdZ, radius = params[1], params[2], params[3], params[4]
	if not (options.alt or options.ctrl) then
		if not excludesWalls[cmdId] then
			return false
		end
		local targets = excludeNeutralWalls(spGetUnitsInCylinder(cmdX, cmdZ, radius, ENEMY_UNITS))
		if not targets then
			-- Preserve ground/empty-area behavior for the original command.
			return false
		end
		if exceedsCommandLimit(cmdId, capableUnits, targets) then
			-- The area attack limiter splits the original command.
			return false
		end
		currentCommand.handle(cmdId, capableUnits, targets, options, currentCommand.splitStrategy)
		return true
	end
	local targetType, targetId
	if start and start.commandID == cmdId and start.button == (options.right and 3 or 1) then
		targetType, targetId = start.targetType, start.targetID
	elseif Spring.IsSphereInView(cmdX, cmdY, cmdZ) then
		local mouseX, mouseY = spWorldToScreenCoords(cmdX, cmdY, cmdZ)
		targetType, targetId = spTraceScreenRay(mouseX, mouseY)
	else
		targetType, targetId = findTargetInWorld(cmdX, cmdZ, currentCommand)
	end

	if not currentCommand.allowedTargetTypes[targetType] then
		return false
	end

	local filteredTargets

	if targetType == UNIT then
		---@cast targetId integer
		filteredTargets = filterUnits(targetId, cmdX, cmdZ, radius, options, currentCommand.targetAllegiance)
	elseif targetType == FEATURE then
		---@cast targetId integer
		local unitDefName = spGetFeatureResurrect(targetId)
		-- filter only wrecks which can be resurrected
		if unitDefName == nil or unitDefName == "" then
			return false
		end
		filteredTargets = filterFeatures(targetId, cmdX, cmdZ, radius, options, unitDefName)
	end

	if not filteredTargets or #filteredTargets == 0 then
		return false
	end

	if excludesWalls[cmdId] then
		filteredTargets = excludeNeutralWalls(filteredTargets)
	end
	currentCommand.handle(cmdId, capableUnits, filteredTargets, options, currentCommand.splitStrategy)
	return true
end

local function initialize()
	if spGetSpectatingState() then
		widgetHandler:RemoveWidget()
	end
	myAllyTeamID = spGetMyAllyTeamID()
end

function widget:PlayerChanged()
	initialize()
end

function widget:Initialize()
	initialize()
end
