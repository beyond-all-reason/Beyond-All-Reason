---
--- Post-validation parameter processing for Mission API actions and triggers.
---

VFS.Include("common/wav.lua")

local ParameterTypes = GG["MissionAPI"].Modules.ParameterTypes.Types
local internalTypes = GG["MissionAPI"].Modules.ParameterTypes.InternalTypes
local enums = GG["MissionAPI"].Modules.ParameterTypes.Enums
local enumSets = GG["MissionAPI"].Modules.ParameterTypes.EnumSets
local actionDefinitions = GG["MissionAPI"].ActionDefinitions
local actionsSchemaParameters = actionDefinitions.Parameters
local conditionsSchemaParameters = GG["MissionAPI"].ConditionDefinitions.Parameters
local unitEntryFields = VFS.Include("luarules/mission_api/loadout_schema.lua").UnitEntryFields
local unitFilterFields = VFS.Include("luarules/mission_api/unit_filter_schema.lua").UnitFilterFields
local teams = GG["MissionAPI"].Teams
local alliances = GG["MissionAPI"].Alliances

----------------------------------------------------------------
--- Parameter processors:
----------------------------------------------------------------

local function processPosition(position)
	position.y = position.y or Spring.GetGroundHeight(position.x, position.z)
end

local function processPositions(positions)
	for _, position in ipairs(positions) do
		processPosition(position)
	end
end

local function processDirection(position)
	if position.x and position.z then
		position.y = position.y or Spring.GetGroundHeight(position.x, position.z)
	end
end

local function processOrders(orders)
	for _, order in ipairs(orders) do
		local commandIndex = order[1] == CMD.INSERT and 3 or 1
		local commandID = order[commandIndex]
		if type(commandID) == "string" then
			-- A build order names the unit to build, which the engine takes as a negative ID.
			order[commandIndex] = -UnitDefNames[commandID].id
		end
	end
end

local function processCommand(command)
	if command == CMD.ANY or command == CMD.BUILD then
		return
	end
	if type(command) == "string" then
		local unitDef = UnitDefNames[command]
		if unitDef then
			return -unitDef.id
		end
	end
end

local function processTeamName(teamName)
	return teams[teamName]
end

local function processAllianceName(allianceName)
	return alliances[allianceName]
end

local function processAllianceNames(allianceNames)
	local allyTeamIDs = {}
	for _, allianceName in ipairs(allianceNames) do
		local allyTeamID = processAllianceName(allianceName)
		if allyTeamID == nil then
			Spring.Log(
				"parameter_processing.lua",
				LOG.ERROR,
				"[Mission API] Unknown " .. ParameterTypes.AllianceName .. " " .. tostring(allianceName)
			)
		else
			allyTeamIDs[#allyTeamIDs + 1] = allyTeamID
		end
	end
	return allyTeamIDs
end

local function processUnitDefNames(unitDefNames)
	if type(unitDefNames) == "string" then
		unitDefNames = { unitDefNames }
	end
	local unitDefIDs = {}
	for _, unitDefName in ipairs(unitDefNames) do
		unitDefIDs[UnitDefNames[unitDefName].id] = true
	end
	return unitDefIDs
end

local processParameter ---@type function

local function processUnitLoadout(unitLoadout)
	for _, unit in ipairs(unitLoadout) do
		for _, field in ipairs(unitEntryFields) do
			if internalTypes[field.type] then
				processParameter(unit, field)
			end
		end
	end
end

local function processUnitFilter(unitFilter)
	for _, field in ipairs(unitFilterFields) do
		if internalTypes[field.type] then
			processParameter(unitFilter, field)
		end
	end
end

local function processUnitFilters(unitFilters)
	for _, unitFilter in ipairs(unitFilters) do
		processUnitFilter(unitFilter)
	end
end

local function processSoundFile(soundfile)
	GG["MissionAPI"].soundFiles[soundfile] = ReadWAV(soundfile).Length
end

local function processCameraKeyframes(keyframes)
	for _, keyframe in ipairs(keyframes) do
		if keyframe.position then
			processPosition(keyframe.position)
		end
		if keyframe.lookAtPosition then
			processPosition(keyframe.lookAtPosition)
		end
	end
end

local function processMessageType(messageType)
	return enums[ParameterTypes.MessageType][messageType]
end

local function processEnumSet(values)
	local valueSet = {}
	for _, value in ipairs(values) do
		valueSet[value] = true
	end
	return valueSet
end

-- The engine's {r, g, b}
local function processColor(color)
	return { color.r, color.g, color.b }
end

local processors = {
	[ParameterTypes.Position] = processPosition,
	[ParameterTypes.Positions] = processPositions,
	[ParameterTypes.Direction] = processDirection,
	[ParameterTypes.Orders] = processOrders,
	[ParameterTypes.Command] = processCommand,
	[ParameterTypes.SoundFile] = processSoundFile,
	[ParameterTypes.TeamName] = processTeamName,
	[ParameterTypes.AiTeamName] = processTeamName,
	[ParameterTypes.AllianceName] = processAllianceName,
	[ParameterTypes.AllianceNames] = processAllianceNames,
	[ParameterTypes.UnitDefNames] = processUnitDefNames,
	[ParameterTypes.UnitLoadout] = processUnitLoadout,
	[ParameterTypes.Color] = processColor,
	[ParameterTypes.CameraKeyframes] = processCameraKeyframes,
	[ParameterTypes.UnitFilter] = processUnitFilter,
	[ParameterTypes.UnitFilters] = processUnitFilters,
	[ParameterTypes.MessageType] = processMessageType,
}
for enumSetType in pairs(enumSets) do
	processors[enumSetType] = processEnumSet
end

----------------------------------------------------------------
--- Public processing functions:
----------------------------------------------------------------

local function processValue(parameterType, value)
	local processor = processors[parameterType]
	if processor == nil then
		return value
	end
	local result = processor(value)
	if internalTypes[parameterType] then
		if result == nil then
			Spring.Log(
				"parameter_processing.lua",
				LOG.ERROR,
				"[Mission API] Unknown " .. parameterType .. " " .. tostring(value)
			)
		end
		return result
	end
	if result ~= nil then
		return result
	end
	return value
end

function processParameter(parameters, parameter)
	local value = parameters[parameter.name]
	if value ~= nil then
		parameters[parameter.name] = processValue(parameter.type, value)
	end
end

local function processSchemaParameters(parameters, schema)
	for _, parameter in ipairs(schema or {}) do
		processParameter(parameters, parameter)
	end
end

local function processParameters(actionsOrConditions, schemaParameters)
	for _, actionOrCondition in pairs(actionsOrConditions) do
		processSchemaParameters(actionOrCondition.parameters or {}, schemaParameters[actionOrCondition.type])
	end
end

local function processActionParameters(actions)
	processParameters(actions, actionsSchemaParameters)
end

local function processTriggerParameters(triggers)
	for _, trigger in pairs(triggers) do
		local condition = trigger.condition
		processSchemaParameters(condition.parameters or {}, conditionsSchemaParameters[condition.type])
	end
end

return {
	ProcessValue = processValue,
	ProcessParameter = processParameter,
	ProcessActionParameters = processActionParameters,
	ProcessTriggerParameters = processTriggerParameters,
}
