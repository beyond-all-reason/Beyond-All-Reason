--------------------------------------------------------------------------------
--- Detection levels and per-condition latches for UnitDetected and UnitUndetected.
---
--- Both condition types read the same level stream and must agree on when a unit rises
--- into, or falls out of, the sensors that each of them was configured to watch.
--------------------------------------------------------------------------------

-- Each unit sits at exactly one of these levels per allyTeam (allied and enemy).
-- Levels have an engine-implied order, e.g. vision suppresses seismic detection.
local LEVEL = {
	UNSEEN = 2 ^ 0,
	SEISMIC = 2 ^ 1,
	RADAR = 2 ^ 2,
	IDENTIFIED = 2 ^ 3,
	VISION = 2 ^ 4,
}
--
-- All levels other than SEISMIC are engine state that we read directly.
-- The sensor callins are trigger-edges, and LosStatus is backing state.

-- The levels each sensor coerces a detected unit towards.
local SENSOR_LEVEL = {
	seismic = LEVEL.SEISMIC,
	radar = LEVEL.RADAR + LEVEL.IDENTIFIED,
	vision = LEVEL.VISION,
}
--
-- IDENTIFIED is not addressable separately. It is a mix of radar and vision.
-- If that ever needs to change, because of game-side code updating LosState,
-- then that level is already there, and only sensorType will need splitting.

-- From LosMask in the engine (rts/Lua/LuaSyncedCtrl.cpp):
--     INLOS 1    INRADAR 2    PREVLOS 4    CONTRADAR 8
-- Radar detection is tied to unit identification, as seen in the double-
-- detection events when updating both radar and vision together; radar's
-- PREVLOS and CONTRADAR are used in the engine's own unit isTyped tests.

local bit_and = math.bit_and

local LOS_INLOS = 1
local LOS_INRADAR = 2
local LOS_ISTYPED = 12

local LEVEL_UNSEEN = LEVEL.UNSEEN
local LEVEL_SEISMIC = LEVEL.SEISMIC
local LEVEL_RADAR = LEVEL.RADAR
local LEVEL_IDENTIFIED = LEVEL.IDENTIFIED
local LEVEL_VISION = LEVEL.VISION

local isSeismicContact = GG["MissionAPI"].Modules.SeismicContacts.IsContact

local latches = {}

-- When the allyTeam is unspecified, this is the default: every allyTeam but the gaiaAllyTeam.
local sensorAllyTeams = {}
local sensorAllyTeamCount = 0
do
	local gaiaTeamID = Spring.GetGaiaTeamID()
	local gaiaAllyTeamID = gaiaTeamID and Spring.GetTeamAllyTeamID(gaiaTeamID)
	for _, allyTeamID in ipairs(Spring.GetAllyTeamList()) do
		-- Monitor Gaia directly by specifying it. Otherwise, it is excluded.
		if allyTeamID ~= gaiaAllyTeamID then
			sensorAllyTeamCount = sensorAllyTeamCount + 1
			sensorAllyTeams[sensorAllyTeamCount] = allyTeamID
		end
	end
end

---@param allyTeamID integer required; synced handles read as AllAccessTeam otherwise
local function resolveLevel(unitID, allyTeamID)
	local losStatus = Spring.GetUnitLosState(unitID, allyTeamID, true)
	if not losStatus then
		return LEVEL_UNSEEN
	end
	if bit_and(losStatus, LOS_INLOS) ~= 0 then
		return LEVEL_VISION
	end
	if bit_and(losStatus, LOS_INRADAR) ~= 0 then
		return bit_and(losStatus, LOS_ISTYPED) == LOS_ISTYPED and LEVEL_IDENTIFIED or LEVEL_RADAR
	end
	return isSeismicContact(unitID, allyTeamID) and LEVEL_SEISMIC or LEVEL_UNSEEN
end

-- Detection levels are resolved once by the first trigger to see each [allyTeamID][unitID].
-- That same detection level then is used by all remaining triggers in the sweep; so actions
-- that set LOS bitmasks should not be invoked from same-frame triggers for detection level.
local resolvedLevels = {}
local previousLevels = {}

local function levelForAllyTeam(unitID, allyTeamID)
	local levels = table.ensureTable(resolvedLevels, allyTeamID)
	local level = levels[unitID]
	if not level then
		level = resolveLevel(unitID, allyTeamID)
		levels[unitID] = level
	end
	return level
end

local function update(changedAllyTeamsByUnit, dispatchCallin)
	for allyTeamID, levels in pairs(resolvedLevels) do
		local previousLevelByUnit = table.ensureTable(previousLevels, allyTeamID)
		for unitID, level in pairs(levels) do
			previousLevelByUnit[unitID] = level
			levels[unitID] = nil
		end
	end
	dispatchCallin("DetectionUpdate", changedAllyTeamsByUnit)
end

---The level bit a unit currently sits at. Without a sensorAllyTeam, the highest level held
---by any allyTeam other than the unit's own wins, so a unit seen by one and unheard by
---another reads as seen. The owner is skipped because an allyTeam always has vision of
---its own units, which would otherwise report every unit as seen by every sensor.
---@return integer levelBit
local function levelBitOf(unitID, sensorAllyTeam)
	if sensorAllyTeam then
		return levelForAllyTeam(unitID, sensorAllyTeam)
	end

	local ownerAllyTeam = Spring.GetUnitAllyTeam(unitID)

	local level = LEVEL_UNSEEN
	for index = 1, sensorAllyTeamCount do
		local allyTeamID = sensorAllyTeams[index]
		if allyTeamID ~= ownerAllyTeam then
			local allyTeamLevel = levelForAllyTeam(unitID, allyTeamID)
			if allyTeamLevel > level then
				if allyTeamLevel == LEVEL_VISION then
					return LEVEL_VISION -- nothing outranks vision, so stop looking
				end
				level = allyTeamLevel
			end
		end
	end
	return level
end

---Bitmask for detection level bits so comparison uses a single bit_and.
---An omitted sensorTypes param permits all detection levels but UNSEEN.
---@return integer levelMask
local function compileLevelMask(sensorTypes)
	local levelMask = 0
	if sensorTypes then
		for sensorType in pairs(sensorTypes) do
			levelMask = levelMask + SENSOR_LEVEL[sensorType]
		end
	else
		for _, sensorBits in pairs(SENSOR_LEVEL) do
			levelMask = levelMask + sensorBits
		end
	end
	return levelMask
end

local function getLevelWithoutChange(unitID, changedAllyTeam, ownerAllyTeam)
	local previousLevelByUnit = previousLevels[changedAllyTeam]
	local level = previousLevelByUnit and previousLevelByUnit[unitID] or LEVEL_UNSEEN
	for index = 1, sensorAllyTeamCount do
		local allyTeamID = sensorAllyTeams[index]
		if allyTeamID ~= changedAllyTeam and allyTeamID ~= ownerAllyTeam then
			level = math.max(level, levelForAllyTeam(unitID, allyTeamID))
		end
	end
	return level
end

local function findSensorAllyTeam(unitID, levelMask, isDetected, changedAllyTeams)
	local ownerAllyTeam = Spring.GetUnitAllyTeam(unitID)
	local sensorAllyTeam
	for index = 1, sensorAllyTeamCount do
		local allyTeamID = sensorAllyTeams[index]
		if changedAllyTeams[allyTeamID] and allyTeamID ~= ownerAllyTeam then
			local levelWithoutChange = getLevelWithoutChange(unitID, allyTeamID, ownerAllyTeam)
			if (bit_and(levelWithoutChange, levelMask) ~= 0) ~= isDetected then
				return allyTeamID
			end
			sensorAllyTeam = sensorAllyTeam or allyTeamID
		end
	end
	return sensorAllyTeam
end

---Build the DetectionUpdate artificial callin for UnitDetected and UnitUndetected.
---Each runs the same update on its conditions except for one boolean comparison, and both
---share one set of detection levels.
---@param fireOnDetection boolean true := rising, false := falling
---@param matchesUnit fun(parameters, context, unitID, unitDefID): boolean
local function newDetectionUpdate(fireOnDetection, matchesUnit)
	---@param changedAllyTeamsByUnit table<UnitID, table<AllyTeamID, true?>?>
	return function(condition, context, changedAllyTeamsByUnit)
		local parameters = condition.parameters
		local sensorAllyTeam = parameters.sensorAllianceName
		local latched = table.ensureTable(latches, condition)

		local levelMask = condition.levelMask
		if not levelMask then
			levelMask = compileLevelMask(parameters.sensorTypes)
			condition.levelMask = levelMask
		end

		for unitID, changedAllyTeams in pairs(changedAllyTeamsByUnit) do
			local levelBit = levelBitOf(unitID, sensorAllyTeam)
			local isDetected = bit_and(levelBit, levelMask) ~= 0

			if isDetected ~= (latched[unitID] == true) then
				latched[unitID] = isDetected or nil
				-- Unit tracking can change between updates.
				if
					isDetected == fireOnDetection
					and matchesUnit(parameters, context, unitID, Spring.GetUnitDefID(unitID))
				then
					-- Two allyTeams that detect one unit are two events.
					local allyTeamID = sensorAllyTeam
						or findSensorAllyTeam(unitID, levelMask, isDetected, changedAllyTeams)
					context.ActivateTriggerForUnit(condition, unitID, allyTeamID)
				end
			end
		end
	end
end

---Remove any detection latches against a unit without reporting anything.
---Use this to match the engine behavior, i.e. death is not non-detection.
local function clear(condition, unitID)
	local latch = latches[condition]
	if latch then
		latch[unitID] = nil
	end
end

local function removeUnitLevels(unitID)
	for _, levels in pairs(resolvedLevels) do
		levels[unitID] = nil
	end
	for _, levels in pairs(previousLevels) do
		levels[unitID] = nil
	end
end

return {
	LevelBitOf = levelBitOf,
	CompileLevelMask = compileLevelMask,
	NewDetectionUpdate = newDetectionUpdate,
	Update = update,
	Clear = clear,
	RemoveUnitLevels = removeUnitLevels,
}
