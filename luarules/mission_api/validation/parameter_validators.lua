---
--- The parameter validators: one per parameter type.
---
--- A validator takes a value and returns a list of results, or nil when the value is valid.
--- A result is { message, parameterNameSuffix }, where the suffix names the part of the
--- parameter the message is about, e.g. "[2].unitDefName", if any.
---

VFS.Include("common/wav.lua")

local attributeDefinitions = require("luarules/gadgets/include/unit_attributes")
local attributeRules = require("luarules/gadgets/include/unit_attributes_rules")
local loadoutSchema = VFS.Include("luarules/mission_api/loadout_schema.lua")
local stateCommands = VFS.Include("common/stateCommands.lua")
local cameraKeyframeSchema = VFS.Include("luarules/mission_api/camera_keyframe_schema.lua")
local unitFilterSchema = VFS.Include("luarules/mission_api/unit_filter_schema.lua")
local cutscenesSchema = VFS.Include("luarules/mission_api/cutscenes_schema.lua")

local isCompactSequence = table.isCompactSequence

--------------------------------------------------------------------------------
-- Helper functions
--------------------------------------------------------------------------------

local function validateLuaType(value, expectedType)
	local actualType = type(value)
	if value ~= nil and actualType ~= expectedType then
		return "Unexpected parameter type, expected " .. expectedType .. ", got " .. actualType
	end
end

--- Validates a named field of a value, e.g. the x of a position.
local function validateField(value, fieldName, expectedType)
	if value == nil then
		return { message = "Missing required parameter", parameterNameSuffix = "." .. fieldName }
	end
	if type(value) ~= expectedType then
		return {
			message = "Unexpected parameter type, expected " .. expectedType .. ", got " .. type(value),
			parameterNameSuffix = "." .. fieldName,
		}
	end
end

--- Adds results to a result list, naming each one after the part it came from,
--- e.g. the index of a list element or the name of a field.
local function appendResults(results, addedResults, parameterNamePrefix)
	for _, addedResult in ipairs(addedResults or {}) do
		results[#results + 1] = {
			message = addedResult.message,
			parameterNameSuffix = (parameterNamePrefix or "") .. (addedResult.parameterNameSuffix or ""),
			isWarning = addedResult.isWarning,
		}
	end
	return results
end

-- Wraps validateLuaType as a validator, which returns a list of results
local function getLuaTypeValidator(expectedType)
	return function(value)
		local luaTypeResult = validateLuaType(value, expectedType)
		return luaTypeResult and { { message = luaTypeResult } } or nil
	end
end

local validateTableType = getLuaTypeValidator("table")

--- Validates that a value of a valid type also exists, e.g. a stage ID or a unit def name.
--- The lookup is a function, so engine def tables are read when the value is validated.
local function getLookupValidator(typeValidator, valueName, lookup)
	return function(value)
		local typeResult = typeValidator(value)
		if typeResult then
			return typeResult
		end

		if not lookup(value) then
			return { { message = "Invalid " .. valueName .. ": " .. value } }
		end
	end
end

--- Validates list elements with provided validator, naming results after the index.
--- Pass emptyMessage for lists that must not be empty.
local function getListValidator(elementValidator, emptyMessage)
	return function(values)
		local luaTypeResult = validateTableType(values)
		if luaTypeResult then
			return luaTypeResult
		end

		if emptyMessage and table.isNilOrEmpty(values) then
			return { { message = emptyMessage } }
		end

		local results = {}
		for index, value in pairs(values) do
			appendResults(results, elementValidator(value), "[" .. index .. "]")
		end
		return results
	end
end

--- Validates each field of a table against its type in a settings schema.
local function validateSettingsFields(parameterValidators, value, settings, objectName)
	-- Fields in name order, so the messages come out in the same order every run.
	local fields = {}
	for field in pairs(value) do
		fields[#fields + 1] = tostring(field)
	end
	table.sort(fields)

	local results = {}
	for _, field in ipairs(fields) do
		local fieldType = settings[field]
		if fieldType then
			appendResults(results, parameterValidators[fieldType](value[field]), "." .. field)
		else
			results[#results + 1] = { message = "Unknown " .. objectName .. " field '" .. field .. "'" }
		end
	end
	return results
end

local function validateRequiredFields(value, required)
	local results = {}
	for _, field in ipairs(required) do
		if value[field] == nil then
			results[#results + 1] = { message = "Missing required parameter", parameterNameSuffix = "." .. field }
		end
	end
	return results
end

--------------------------------------------------------------------------------
-- Value validators: Lua types, strings, numbers and enum sets
--------------------------------------------------------------------------------

local function getEnumSetValidator(enums, enumSetName, enumSetList)
	local valueSet = enums[enumSetName]
	local allowedList = "'" .. table.concat(enumSetList, "', '") .. "'"

	return function(values)
		local luaTypeResult = validateTableType(values)
		if luaTypeResult then
			return luaTypeResult
		end
		if #values == 0 then
			return -- Empty table matches the empty set and is permissive.
		end

		local results = {}
		for index, value in ipairs(values) do
			if not valueSet[value] then
				results[#results + 1] = {
					message = "Invalid "
						.. enumSetName
						.. ": '"
						.. tostring(value)
						.. "'. Must be one of: "
						.. allowedList,
					parameterNameSuffix = "[" .. index .. "]",
				}
			end
		end
		if #results > 0 then
			return results
		end
	end
end

local function registerValueValidators(parameterValidators, context)
	local Types = context.Types
	local enums = context.Enums

	--- Lua type validators:
	parameterValidators[Types.Table] = validateTableType
	parameterValidators[Types.String] = getLuaTypeValidator("string")
	parameterValidators[Types.Number] = getLuaTypeValidator("number")
	parameterValidators[Types.Boolean] = getLuaTypeValidator("boolean")
	parameterValidators[Types.Function] = getLuaTypeValidator("function")

	--- Enum set validators:
	for enumSetName, valuesList in pairs(context.EnumSets) do
		parameterValidators[enumSetName] = getEnumSetValidator(enums, enumSetName, valuesList)
	end

	--- String validators:
	local validateString = parameterValidators[Types.String]

	parameterValidators[Types.AiState] = getLookupValidator(validateString, "state", function(state)
		return enums[Types.AiState][state]
	end)

	parameterValidators[Types.SquadTask] = getLookupValidator(validateString, "task", function(task)
		return enums[Types.SquadTask][task]
	end)

	parameterValidators[Types.StageID] = getLookupValidator(validateString, "stageID", function(stageID)
		return context.Stages[stageID]
	end)
	parameterValidators[Types.ObjectiveID] = getLookupValidator(validateString, "objectiveID", function(objectiveID)
		return context.Objectives[objectiveID]
	end)
	parameterValidators[Types.TriggerID] = getLookupValidator(validateString, "triggerID", function(triggerID)
		return context.Triggers[triggerID]
	end)
	parameterValidators[Types.ActionID] = getLookupValidator(validateString, "actionID", function(actionID)
		return context.Actions[actionID]
	end)

	parameterValidators[Types.UnitDefName] = getLookupValidator(validateString, "unitDefName", function(unitDefName)
		return UnitDefNames[unitDefName]
	end)
	parameterValidators[Types.WeaponDefName] = getLookupValidator(
		validateString,
		"weaponDefName",
		function(weaponDefName)
			return WeaponDefNames[weaponDefName]
		end
	)
	parameterValidators[Types.FeatureDefName] = getLookupValidator(
		validateString,
		"featureDefName",
		function(featureDefName)
			return FeatureDefNames[featureDefName]
		end
	)

	-- Names of runtime-created entities: existence can't be checked at load time,
	-- only cross-referenced (see references.lua) and guarded at runtime.
	parameterValidators[Types.UnitName] = validateString
	parameterValidators[Types.FeatureName] = validateString
	parameterValidators[Types.AreaName] = validateString
	parameterValidators[Types.EffectName] = validateString
	parameterValidators[Types.RevealName] = validateString
	parameterValidators[Types.SquadName] = validateString
	parameterValidators[Types.RegionName] = validateString
	parameterValidators[Types.BuildAreaName] = validateString
	parameterValidators[Types.BasePlanName] = validateString
	parameterValidators[Types.CountdownID] = validateString
	parameterValidators[Types.CutsceneID] = validateString
	parameterValidators[Types.CutsceneScript] = function(script)
		local luaTypeResult = validateTableType(script)
		if luaTypeResult then
			return luaTypeResult
		end

		local results = validateSettingsFields(parameterValidators, script, cutscenesSchema.ScriptSettings, "script")
		appendResults(results, validateRequiredFields(script, cutscenesSchema.ScriptRequired))
		if type(script.duration) == "number" and type(script.steps) == "table" then
			for index, step in pairs(script.steps) do
				if
					type(step) == "table"
					and type(step.timeElapsed) == "number"
					and step.timeElapsed > script.duration
				then
					results[#results + 1] = {
						message = "Step comes after the script's end, so it never runs",
						parameterNameSuffix = ".steps[" .. tostring(index) .. "].timeElapsed",
						isWarning = true,
					}
				end
			end
		end
		return results
	end

	local function validateCutsceneStep(step)
		local luaTypeResult = validateTableType(step)
		if luaTypeResult then
			return luaTypeResult
		end

		local results = validateSettingsFields(parameterValidators, step, cutscenesSchema.StepSettings, "step")
		return appendResults(results, validateRequiredFields(step, cutscenesSchema.StepRequired))
	end
	local validateStepList = getListValidator(validateCutsceneStep)
	parameterValidators[Types.CutsceneSteps] = function(steps)
		if type(steps) == "table" and not isCompactSequence(steps) then
			return { { message = "Expected a list of steps without gaps" } }
		end
		return validateStepList(steps)
	end

	parameterValidators[Types.TeamName] = getLookupValidator(validateString, "teamName", function(teamName)
		return context.Teams[teamName]
	end)
	-- Synced code cannot read which skirmish AI runs a team, only that one does.
	parameterValidators[Types.AiTeamName] = function(teamName)
		local teamResult = parameterValidators[Types.TeamName](teamName)
		if teamResult then
			return teamResult
		end

		local teamID = context.Teams[teamName]
		if not Spring.GetAIInfo(teamID) or (Spring.GetTeamLuaAI(teamID) or "") ~= "" then
			return { { message = "Team is not run by a skirmish AI: " .. teamName } }
		end
	end
	parameterValidators[Types.AllianceName] = getLookupValidator(validateString, "allianceName", function(allianceName)
		return context.Alliances[allianceName]
	end)
	parameterValidators[Types.AllianceNames] =
		getListValidator(parameterValidators[Types.AllianceName], "allianceNames table is empty")

	--- List validators, checking each element with its own type's validator:
	parameterValidators[Types.StageIDs] = getListValidator(parameterValidators[Types.StageID])
	local validateTriggerIDList = getListValidator(parameterValidators[Types.TriggerID])
	parameterValidators[Types.TriggerIDs] = function(triggerIDs)
		if type(triggerIDs) == "table" and not isCompactSequence(triggerIDs) then
			return { { message = "Expected a list of trigger IDs without gaps" } }
		end
		return validateTriggerIDList(triggerIDs)
	end
	parameterValidators[Types.ObjectiveIDs] = getListValidator(parameterValidators[Types.ObjectiveID])
	local validateActionIDList = getListValidator(parameterValidators[Types.ActionID], "actionIDs table is empty")
	parameterValidators[Types.ActionIDs] = function(actionIDs)
		if type(actionIDs) == "table" and not isCompactSequence(actionIDs) then
			return { { message = "Expected a list of action IDs without gaps" } }
		end
		return validateActionIDList(actionIDs)
	end

	parameterValidators[Types.UnitDefCounts] = function(unitDefCounts)
		local luaTypeResult = validateTableType(unitDefCounts)
		if luaTypeResult then
			return luaTypeResult
		end

		if next(unitDefCounts) == nil then
			return { { message = "unitDefCounts table is empty" } }
		end

		local results = {}
		for unitDefName, count in pairs(unitDefCounts) do
			local suffix = "[" .. tostring(unitDefName) .. "]"
			appendResults(results, parameterValidators[Types.UnitDefName](unitDefName), suffix)
			appendResults(results, parameterValidators[Types.PositiveInteger](count), suffix)
		end
		return results
	end

	-- One unit def name, or a list of them.
	local validateUnitDefNameList =
		getListValidator(parameterValidators[Types.UnitDefName], "unitDefName list is empty")
	parameterValidators[Types.UnitDefNames] = function(unitDefNames)
		if type(unitDefNames) == "string" then
			return parameterValidators[Types.UnitDefName](unitDefNames)
		end
		if type(unitDefNames) ~= "table" then
			return { { message = "Unexpected parameter type, expected string or table, got " .. type(unitDefNames) } }
		end
		if not isCompactSequence(unitDefNames) then
			return { { message = "Expected a list of unit def names without gaps" } }
		end
		return validateUnitDefNameList(unitDefNames)
	end

	parameterValidators[Types.Difficulty] = getLookupValidator(validateString, "difficulty", function(difficulty)
		return enums[Types.Difficulty][difficulty]
	end)
	local validateDifficultyList = getListValidator(parameterValidators[Types.Difficulty])
	parameterValidators[Types.Difficulties] = function(difficulties)
		if type(difficulties) == "table" and not isCompactSequence(difficulties) then
			return { { message = "Expected a list of difficulty names without gaps" } }
		end
		return validateDifficultyList(difficulties)
	end

	parameterValidators[Types.MessageType] = getLookupValidator(validateString, "messageType", function(messageType)
		return enums[Types.MessageType][messageType]
	end)

	parameterValidators[Types.Facing] = function(facing)
		local expectedTypes = { string = true, number = true }
		local actualType = type(facing)
		if not expectedTypes[actualType] then
			return { { message = "Unexpected parameter type, expected string or number, got " .. actualType } }
		end

		if not enums[Types.Facing][facing] then
			return {
				{
					message = "Invalid facing: "
						.. facing
						.. ". Must be one of 'n', 's', 'e', 'w', 'north', 'south', 'east', 'west'",
				},
			}
		end
	end

	parameterValidators[Types.Resource] = function(resource)
		local typeResult = validateString(resource)
		if typeResult then
			return typeResult
		end

		if not enums[Types.Resource][resource] then
			return { { message = "Invalid resource: " .. resource .. ". Must be one of 'metal', 'energy'" } }
		end
	end

	parameterValidators[Types.SoundFile] = function(soundfile)
		local luaTypeResult = validateString(soundfile)
		if luaTypeResult then
			return luaTypeResult
		end

		if not VFS.FileExists(soundfile) then
			return { { message = "Invalid soundfile: " .. soundfile .. ". File does not exist" } }
		end

		if not ReadWAV(soundfile) then
			return { { message = "Invalid soundfile: " .. soundfile .. ". File is not a RIFF .wav file" } }
		end
	end

	local function validateFileExtension(label, file, extensions)
		local extension = file:match("%.([^%./]+)$")
		if not extension or not table.contains(extensions, extension:lower()) then
			local expected = table.concat(extensions, ", ")
			return { { message = "Invalid " .. label .. ": " .. file .. ". Expected a file of type: " .. expected } }
		end
	end

	-- TODO: Whatever our file extensions are:
	local videoFileExtensions = { "mp4", "webm" }

	parameterValidators[Types.VideoFile] = function(videoFile)
		local luaTypeResult = validateString(videoFile)
		if luaTypeResult then
			return luaTypeResult
		end

		local extensionResult = validateFileExtension("videoFile", videoFile, videoFileExtensions)
		if extensionResult then
			return extensionResult
		end

		-- TODO: Read the video file as well.
		if not VFS.FileExists(videoFile) then
			return { { message = "Invalid videoFile: " .. videoFile .. ". File does not exist" } }
		end
	end

	-- Whether it is a cubemap is only known once the texture loads, in api_map_lighting.lua.
	parameterValidators[Types.SkyboxFile] = function(skyboxFile)
		local luaTypeResult = validateString(skyboxFile)
		if luaTypeResult then
			return luaTypeResult
		end

		if not skyboxFile:lower():match("%.dds$") then
			return { { message = "Invalid skyboxFile: " .. skyboxFile .. ". Expected a .dds cubemap" } }
		end

		if not VFS.FileExists(skyboxFile) then
			return { { message = "Invalid skyboxFile: " .. skyboxFile .. ". File does not exist" } }
		end
	end

	local imageFileExtensions = { "png", "jpg", "jpeg", "tga", "dds" }

	parameterValidators[Types.ImageFile] = function(imageFile)
		local luaTypeResult = validateString(imageFile)
		if luaTypeResult then
			return luaTypeResult
		end

		local extensionResult = validateFileExtension("imageFile", imageFile, imageFileExtensions)
		if extensionResult then
			return extensionResult
		end

		if not VFS.FileExists(imageFile) then
			return { { message = "Invalid imageFile: " .. imageFile .. ". File does not exist" } }
		end
	end

	--- Attribute validators. Whether an attribute suits the action, value and unit def it
	--- is used with is checked per action, see sections.lua.
	parameterValidators[Types.UnitAttribute] = function(attribute)
		local luaTypeResult = validateString(attribute)
		if luaTypeResult then
			return luaTypeResult
		end

		local ok, reason = attributeRules.CanSetUnitAttribute(attributeDefinitions.AttributeDefinitions[attribute])
		if not ok then
			return { { message = "Unit attribute '" .. attribute .. "' " .. reason } }
		end
	end

	parameterValidators[Types.WeaponAttribute] = function(attribute)
		local luaTypeResult = validateString(attribute)
		if luaTypeResult then
			return luaTypeResult
		end

		local ok, reason =
			attributeRules.CanSetUnitWeaponAttribute(attributeDefinitions.AttributeDefinitions[attribute])
		if not ok then
			return { { message = "Weapon attribute '" .. attribute .. "' " .. reason } }
		end
	end

	parameterValidators[Types.EffectType] = getLookupValidator(validateString, "effectType", function(effectType)
		return enums[Types.EffectType][effectType]
	end)

	parameterValidators[Types.WeaponNumber] = function(weapon)
		if enums[Types.WeaponNumber][weapon] then
			return
		end
		if type(weapon) ~= "number" or weapon <= 0 or weapon % 1 ~= 0 then
			return { { message = "Expected a weapon number, 'explode' or 'selfDestruct', got " .. tostring(weapon) } }
		end
	end

	parameterValidators[Types.AttributeValue] = function(value)
		local valueType = type(value)
		if valueType ~= "number" and valueType ~= "string" and valueType ~= "boolean" then
			return {
				{ message = "Unexpected parameter type, expected number, string or boolean, got " .. valueType },
			}
		end
	end

	--- Variables contain plain values, or tables of them nested to any depth.
	local function validateVariableType(value)
		local valueType = type(value)
		if valueType == "number" or valueType == "string" or valueType == "boolean" then
			return
		elseif valueType ~= "table" then
			return {
				{ message = "Unexpected parameter type, expected number, string, boolean or table, got " .. valueType },
			}
		end

		local results = {}
		for key, entry in pairs(value) do
			local keyType = type(key)
			if keyType ~= "number" and keyType ~= "string" then
				results[#results + 1] = {
					message = "Unexpected table key type, expected number or string, got " .. keyType,
					parameterNameSuffix = "." .. tostring(key),
				}
			end
			appendResults(results, validateVariableType(entry), "." .. tostring(key))
		end
		return results
	end
	parameterValidators[Types.VariableType] = validateVariableType

	parameterValidators[Types.VariableKey] = function(key)
		local typeResult = validateString(key)
		if typeResult then
			return typeResult
		end

		if context.Variables[key] == nil then
			return { { message = "Variable is not declared: " .. key } }
		end
	end

	parameterValidators[Types.Color] = function(color)
		local luaTypeResult = validateTableType(color)
		if luaTypeResult then
			return luaTypeResult
		end

		local result = {}
		for _, field in ipairs({ "r", "g", "b" }) do
			local value = color[field]
			local fieldResult = validateField(value, field, "number")
			if not fieldResult and value < 0 then
				fieldResult =
					{ message = "Color channel must be >= 0, got " .. value, parameterNameSuffix = "." .. field }
			end
			if fieldResult then
				result[#result + 1] = fieldResult
			end
		end

		return result
	end

	--- Number validators:
	parameterValidators[Types.Quantity] = function(quantity)
		local luaTypeResult = parameterValidators[Types.Number](quantity)
		if luaTypeResult then
			return luaTypeResult
		end

		if quantity < 0 then
			return { { message = "Quantity must be >= 0, got " .. quantity } }
		end
	end

	parameterValidators[Types.PositiveQuantity] = function(quantity)
		local luaTypeResult = parameterValidators[Types.Number](quantity)
		if luaTypeResult then
			return luaTypeResult
		end

		if quantity <= 0 then
			return { { message = "PositiveQuantity must be > 0, got " .. quantity } }
		end
	end

	parameterValidators[Types.Integer] = function(value)
		local luaTypeResult = parameterValidators[Types.Number](value)
		if luaTypeResult then
			return luaTypeResult
		end

		if value % 1 ~= 0 then
			return { { message = "Integer must be a whole number, got " .. value } }
		end
	end

	parameterValidators[Types.PositiveInteger] = function(value)
		local luaTypeResult = parameterValidators[Types.Number](value)
		if luaTypeResult then
			return luaTypeResult
		end

		if value <= 0 or value % 1 ~= 0 then
			return { { message = "PositiveInteger must be a whole number > 0, got " .. value } }
		end
	end

	parameterValidators[Types.Fraction] = function(fraction)
		local luaTypeResult = parameterValidators[Types.Number](fraction)
		if luaTypeResult then
			return luaTypeResult
		end

		if fraction < 0.0 or fraction > 1.0 then
			return { { message = "Fraction must be between 0 and 1, got " .. fraction } }
		end
	end

	parameterValidators[Types.TimeOfDay] = function(hour)
		local luaTypeResult = parameterValidators[Types.Number](hour)
		if luaTypeResult then
			return luaTypeResult
		end

		if hour < 0 or hour > 24 then
			return { { message = "TimeOfDay must be an hour from 0 to 24, got " .. hour } }
		end
	end

	-- Any number of degrees: 450 is 90, east.
	parameterValidators[Types.CompassAngle] = parameterValidators[Types.Number]

	parameterValidators[Types.Elevation] = function(degrees)
		local luaTypeResult = parameterValidators[Types.Number](degrees)
		if luaTypeResult then
			return luaTypeResult
		end

		if degrees < -90 or degrees > 90 then
			return { { message = "Elevation must be between -90 and 90 degrees, got " .. degrees } }
		end
	end
end

--------------------------------------------------------------------------------
-- Spatial validators: Position, Positions, Area, Direction and FacingOrDirection
--------------------------------------------------------------------------------

-- Height is optional, so a position without y is only checked for x and z.
local positionFields = { "x", "z" }
local positionFieldsWithHeight = { "x", "y", "z" }

local function registerSpatialValidators(parameterValidators, context)
	local Types = context.Types

	parameterValidators[Types.Position] = function(position)
		local luaTypeResult = validateTableType(position)
		if luaTypeResult then
			return luaTypeResult
		end

		local result = {}
		local fields = position.y ~= nil and positionFieldsWithHeight or positionFields
		for _, field in ipairs(fields) do
			local fieldResult = validateField(position[field], field, "number")
			if fieldResult then
				result[#result + 1] = fieldResult
			end
		end

		return result
	end

	local validatePositionList = getListValidator(parameterValidators[Types.Position])

	parameterValidators[Types.Positions] = function(positions)
		local result = validatePositionList(positions)

		-- Counting only makes sense once the list validator has confirmed a table
		if type(positions) == "table" and #positions < 2 then
			table.insert(result, 1, { message = "Positions table needs at least two positions" })
		end

		return result
	end

	parameterValidators[Types.Area] = function(area)
		if type(area) == "string" then
			return parameterValidators[Types.AreaName](area)
		end

		local luaTypeResult = validateTableType(area)
		if luaTypeResult then
			return luaTypeResult
		end

		local isRectangle = area.x1 and area.z1 and area.x2 and area.z2
		local isCircle = area.x and area.z and area.radius
		if not isRectangle and not isCircle then
			return {
				{
					message = "Invalid area parameter, must be either rectangle { x1, z1, x2, z2 } with x1 < x2 and z1 < z2, or circle { x, z, radius }",
				},
			}
		end

		-- Every field of an area is a number, whether it is a rectangle or a circle.
		local result = {}
		for key, value in pairs(area) do
			local fieldResult = validateField(value, key, "number")
			if fieldResult then
				result[#result + 1] = fieldResult
			end
		end
		if not table.isEmpty(result) then
			return result
		end

		-- Corners can only be compared once every field is known to be a number.
		if isRectangle then
			if area.x1 >= area.x2 then
				result[#result + 1] = { message = "Invalid area rectangle parameter, x1 must be less than x2" }
			end
			if area.z1 >= area.z2 then
				result[#result + 1] = { message = "Invalid area rectangle parameter, z1 must be less than z2" }
			end
		end

		return result
	end

	--- A direction is either an angle or a vector, which is validated as a position.
	parameterValidators[Types.Direction] = function(direction)
		local luaTypeResult = validateTableType(direction)
		if luaTypeResult then
			return luaTypeResult
		end

		local isAngle = direction.angle ~= nil
		local isVector = direction.x ~= nil and direction.z ~= nil
		if not isAngle and not isVector then
			return {
				{
					message = "Invalid direction parameter, must be either angle { angle }, or direction { x, z, optional y }",
				},
			}
		end
		if isAngle and isVector then
			return {
				{
					message = "Invalid direction parameter, must be either angle { angle }, or direction { x, z, optional y }, not both",
				},
			}
		end

		if isVector then
			return parameterValidators[Types.Position](direction)
		end

		local angleResult = validateField(direction.angle, "angle", "number")
		return angleResult and { angleResult } or nil
	end

	parameterValidators[Types.FacingOrDirection] = function(value)
		local valueType = type(value)
		if valueType == "table" then
			return parameterValidators[Types.Direction](value)
		end
		if valueType ~= "string" and valueType ~= "number" then
			return { { message = "Unexpected parameter type, expected string, number or table, got " .. valueType } }
		end
		return parameterValidators[Types.Facing](value)
	end
end

--------------------------------------------------------------------------------
-- Order validators: command IDs, their parameters, and their options
--
-- An order is { commandID, parameters, options }, so results are named after the position
-- they came from, e.g. "[2][4]" for the fourth parameter. The index of the order itself is
-- added by the list validator.
--------------------------------------------------------------------------------

local validOrderOptions = { right = true, alt = true, ctrl = true, shift = true, meta = true }

local function addResult(results, message, parameterNameSuffix, isWarning)
	results[#results + 1] = {
		message = message,
		parameterNameSuffix = parameterNameSuffix,
		isWarning = isWarning,
	}
end

--- Command parameter validators take (params, results), so they can be built once.
local function getNumberArrayValidator(sizes, message, nameKeys)
	return function(params, results)
		local luaTypeResult = validateLuaType(params, "table")
		if luaTypeResult then
			return addResult(results, luaTypeResult, "[2]")
		end
		params = params or {}

		if nameKeys and table.any(nameKeys, function(nameKey)
			return params[nameKey] ~= nil
		end) then
			-- params names a unit or feature instead of giving coordinates
			return
		end

		if not table.contains(sizes, #params) then
			return addResult(results, "Parameter must be an array of " .. message, "[2]")
		end

		for index, param in ipairs(params) do
			local paramTypeResult = validateLuaType(param, "number")
			if paramTypeResult then
				return addResult(results, paramTypeResult, "[2][" .. index .. "]")
			end
		end
	end
end

--- Commands like GUARD take the name of a unit or feature instead of coordinates.
local function getNameValidator(nameKey, message)
	return function(params, results)
		local luaTypeResult = validateLuaType(params, "table")
		if luaTypeResult then
			addResult(results, luaTypeResult, "[2]")
		elseif params == nil or params[nameKey] == nil then
			addResult(results, "Parameter must be " .. message, "[2]")
		end
	end
end

local function validateNoParams(params, results)
	local luaTypeResult = validateLuaType(params, "table")
	if luaTypeResult then
		addResult(results, luaTypeResult, "[2]")
	elseif params ~= nil and next(params) ~= nil then
		addResult(results, "Command takes no parameters", "[2]")
	end
end

-- One command's validator: it takes one of that command's states, bare or as {state}.
local function getStateValidator(commandStates)
	local allowed, named = {}, {}
	for name, value in pairs(commandStates) do
		named[#named + 1] = { name = name, value = value }
		allowed[value] = true
	end
	table.sort(named, function(a, b)
		return a.value < b.value
	end)
	for index, state in ipairs(named) do
		named[index] = state.name .. " (" .. state.value .. ")"
	end
	local message = "Parameter must be one of: " .. table.concat(named, ", ")
	return function(params, results)
		local value = params
		if type(params) == "table" and #params == 1 then
			value = params[1]
		end
		if not allowed[value] then
			addResult(results, message, "[2]")
		end
	end
end

local validateUnitNameParam = getNameValidator("unitName", "{ unitName = 'aUnitName' }")
local validate3 = getNumberArrayValidator({ 3 }, "3 numbers {x, y, z}")
local validate3orUnitName = getNumberArrayValidator({ 3 }, "3 numbers {x, y, z}, or a unit name", { "unitName" })
local validate3or4 = getNumberArrayValidator({ 3, 4 }, "3 or 4 numbers {x, y, z, optional radius}")
local validate4 = getNumberArrayValidator({ 4 }, "4 numbers {x, y, z, radius}")
local validate4orUnitName = getNumberArrayValidator(
	{ 4 },
	"4 numbers {x, y, z, radius}, or a unit name",
	{ "unitName" }
)
local validate4orFeatureName = getNumberArrayValidator(
	{ 4 },
	"4 numbers {x, y, z, radius}, or a feature name",
	{ "featureName" }
)
local validate4orEitherName = getNumberArrayValidator(
	{ 4 },
	"4 numbers {x, y, z, radius}, or a unit/feature name",
	{ "unitName", "featureName" }
)

local validateSeconds = getNumberArrayValidator({ 1 }, "1 number {seconds}")
local validateSquadSizeArray = getNumberArrayValidator({ 1 }, "1 number {squad size}")

local function validateSquadSize(params, results)
	local resultCount = #results
	validateSquadSizeArray(params, results)
	if #results == resultCount and (params[1] < 2 or params[1] % 1 ~= 0) then
		addResult(results, "Squad size must be a whole number of at least 2", "[2][1]")
	end
end

-- Build commands are unitDefName strings, see https://springrts.com/wiki/Lua_CMDs#CMD.INTERNAL
local validateBuildOrder =
	getNumberArrayValidator({ 0, 3, 4 }, "3 or 4 numbers {x, y, z, optional facing}, or no parameters for factories")

--- Parameter validator per command name.
local validatorsByCommandName = {
	-- No parameters:
	STOP = validateNoParams,
	SELFD = validateNoParams, -- a toggle: a second SELFD cancels the first
	WAIT = validateNoParams, -- a toggle: a second WAIT cancels the first
	GATHERWAIT = validateNoParams,
	-- Wait parameters:
	TIMEWAIT = validateSeconds,
	SQUADWAIT = validateSquadSize,
	-- Unit name parameter:
	GUARD = validateUnitNameParam,
	-- 3 number parameters:
	DGUN = validate3,
	MOVE = validate3,
	FIGHT = validate3,
	PATROL = validate3,
	-- 3 or 4 number parameters:
	UNLOAD_UNITS = validate3or4,
	-- 4 number parameters:
	-- Only fighters and bombers carry out AREA_ATTACK, and a landed one never takes off for it,
	-- see https://github.com/beyond-all-reason/RecoilEngine/issues/1722
	AREA_ATTACK = validate4,
	AREA_ATTACK_GROUND = validate4, -- Only artillery units (customParams.canareaattack = 1) support this
	RESTORE = validate4,
	-- 3 number parameters, or unit name:
	ATTACK = validate3orUnitName,
	-- 4 number parameters, or unit name:
	CAPTURE = validate4orUnitName,
	REPAIR = validate4orUnitName,
	LOAD_UNITS = validate4orUnitName,
	-- 4 number parameters, or feature name:
	RESURRECT = validate4orFeatureName,
	-- 4 number parameters, or either unit or feature name:
	RECLAIM = validate4orEitherName,
}
for commandName, commandStates in pairs(stateCommands) do
	validatorsByCommandName[commandName] = getStateValidator(commandStates)
end

local function validateOrderOptions(options, results)
	if not options then
		return
	end

	local luaTypeResult = validateLuaType(options, "table")
	if luaTypeResult then
		return addResult(results, luaTypeResult, "[3]")
	end

	for _, optionName in pairs(options) do
		if not validOrderOptions[optionName] then
			addResult(results, "Invalid order option: " .. optionName, "[3]")
		end
	end
end

local function registerOrderValidators(parameterValidators, context)
	local Types = context.Types
	local facingEnum = context.Enums[Types.Facing]

	-- Set of command IDs from CMD and GameCMD:
	local knownCMDs = {}
	for cmdID in pairs(CMD) do
		knownCMDs[cmdID] = true
	end
	for cmdID in pairs(GameCMD) do
		knownCMDs[cmdID] = true
	end

	-- These commands use an allow-consume pattern that causes them never to reach :UnitCommand.
	-- Rather, the :AllowCommand callin catches them, executes their behavior and returns false.
	local consumedInAllowCommand = {}
	for _, entry in ipairs({
		{ command = CMD.CLOAK, reason = "unit_cloak (replaced by WANT_CLOAK)" },
		{ command = GameCMD.UNIT_SET_TARGET, reason = "unit_target_on_the_move" },
		{ command = GameCMD.UNIT_SET_TARGET_NO_GROUND, reason = "unit_target_on_the_move" },
		{ command = GameCMD.UNIT_SET_TARGET_RECTANGLE, reason = "unit_target_on_the_move" },
		{ command = GameCMD.UNIT_CANCEL_TARGET, reason = "unit_target_on_the_move" },
		{ command = GameCMD.PRIORITY, reason = "unit_builder_priority" },
		{ command = GameCMD.FACTORY_GUARD, reason = "unit_factory_guard" },
		{ command = GameCMD.STOP_PRODUCTION, reason = "cmd_factory_stop_production" },
		{ command = GameCMD.QUOTA_BUILD_TOGGLE, reason = "unit_factory_quota" },
		{ command = GameCMD.LAND_AT, reason = "unit_air_plants" },
		{ command = GameCMD.SMART_TOGGLE, reason = "unit_weapon_smart_select_helper" },
		{ command = GameCMD.CARRIER_SPAWN_ONOFF, reason = "unit_carrier_spawner" },
		{ command = GameCMD.MANUAL_LAUNCH, reason = "cmd_manual_launch (reissued as CMD.MANUALFIRE)" },
	}) do
		if entry.command then
			consumedInAllowCommand[entry.command] = entry.reason
		end
	end

	parameterValidators[Types.Command] = function(command)
		if command == CMD.ANY or command == CMD.BUILD then
			return
		end
		if type(command) == "number" then
			local results = {}
			if not knownCMDs[command] then
				addResult(results, "Unknown command ID: " .. tostring(command))
				return results
			end
			if consumedInAllowCommand[command] then
				addResult(
					results,
					"Command "
						.. tostring(CMD[command] or GameCMD[command] or command)
						.. " may fail to trigger in UnitOrdered",
					nil,
					true
				)
				return results
			end
		elseif type(command) == "string" then
			if not UnitDefNames[command] then
				return { { message = "Invalid unitDefName: " .. command } }
			end
		else
			return { { message = "Unexpected parameter type, expected number or string, got " .. type(command) } }
		end
	end

	-- DEATHWAIT waits on the units in an area, or on the units with a name.
	local validateArea = parameterValidators[Types.Area]
	validatorsByCommandName.DEATHWAIT = function(params, results)
		if params == nil then
			addResult(results, "Parameter must be an area or a unit name", "[2]")
		elseif type(params) ~= "table" or params.unitName == nil then
			appendResults(results, validateArea(params), "[2]")
		end
	end

	-- Validators by command ID, skipping any command this engine version does not define.
	local commandValidators = {}
	for commandName, commandValidator in pairs(validatorsByCommandName) do
		local commandID = CMD[commandName] or GameCMD[commandName]
		if commandID ~= nil then
			commandValidators[commandID] = commandValidator
		end
	end

	local function validateCommandAndParams(order, results)
		local commandID = order[1]
		local params = order[2]
		local commandValidator = commandValidators[commandID]

		if commandID == nil then
			addResult(results, "Order is missing a command ID")
		elseif commandValidator then
			commandValidator(params, results)
		elseif type(commandID) == "string" then
			-- Build order: the command ID is a unitDefName.
			if not UnitDefNames[commandID] then
				addResult(results, "Invalid build order unitDefName: " .. commandID, "[1]")
			end

			validateBuildOrder(params, results)
			if #(params or {}) == 4 and not facingEnum[params[4]] then
				addResult(
					results,
					"Invalid build order facing: " .. params[4] .. ". Must be one of 0, 1, 2, 3",
					"[2][4]"
				)
			end
		elseif not knownCMDs[commandID] then
			addResult(results, "Unknown command ID: " .. tostring(commandID), "[1]")
		else
			-- A command the engine knows, but this module does not check yet
			addResult(
				results,
				"No validator implemented for orders with command ID: " .. tostring(commandID),
				"[1]",
				true
			)
		end
	end

	local function validateOrder(order)
		local orderTypeResult = validateTableType(order)
		if orderTypeResult then
			return orderTypeResult
		end

		local results = {}
		validateCommandAndParams(order, results)
		validateOrderOptions(order[3], results)

		local params = order[2]
		if type(params) == "table" and params.unitName ~= nil and params.featureName ~= nil then
			addResult(results, "Give a unitName or a featureName, not both", "[2]")
		end
		return results
	end

	local validateOrderList = getListValidator(validateOrder, "Orders table is empty")

	local isWaitCommand = {}
	for _, commandName in ipairs({ "WAIT", "TIMEWAIT", "DEATHWAIT", "SQUADWAIT", "GATHERWAIT" }) do
		local commandID = CMD[commandName] ---@as any
		if commandID then
			isWaitCommand[commandID] = true
		end
	end

	-- Orders are given in sequence and stop at the first gap, so an order past one is never given.
	parameterValidators[Types.Orders] = function(orders)
		local results = validateOrderList(orders)
		if type(orders) ~= "table" then
			return results
		end

		local reachable = 0
		while orders[reachable + 1] ~= nil do
			reachable = reachable + 1
		end
		for key in pairs(orders) do
			if not (type(key) == "number" and key >= 1 and key <= reachable and key % 1 == 0) then
				results = results or {}
				addResult(
					results,
					"Order is never given: orders stop at the first gap",
					"[" .. tostring(key) .. "]",
					true
				)
			end
		end

		local isWait, isQueuedWait = {}, {}
		for index = 1, reachable do
			local order = orders[index]
			isWait[index] = type(order) == "table" and isWaitCommand[order[1]]
			isQueuedWait[index] = isWait[index] and type(order[3]) == "table" and table.contains(order[3], "shift")
		end
		local queueEndsInWait = isWait[1]
		for index = 2, reachable do
			if isQueuedWait[index] and queueEndsInWait then
				results = results or {}
				addResult(
					results,
					"A queued wait right after another wait can cancel both, so neither is kept",
					"[" .. index .. "]",
					true
				)
				queueEndsInWait = false
			else
				queueEndsInWait = isQueuedWait[index]
			end
		end
		return results
	end
end

--------------------------------------------------------------------------------
-- Loadout validators: unit and feature loadout entries
--------------------------------------------------------------------------------

local function registerLoadoutValidators(parameterValidators, context)
	local Types = context.Types

	local function getEntryValidator(fields)
		return function(entry)
			local entryTypeResult = validateTableType(entry)
			if entryTypeResult then
				return entryTypeResult
			end

			local results = {}
			for _, field in ipairs(fields) do
				local value = entry[field.name]
				if value == nil then
					if field.required then
						results[#results + 1] =
							{ message = "Missing required parameter", parameterNameSuffix = "." .. field.name }
					end
				else
					appendResults(results, parameterValidators[field.type](value), "." .. field.name)
				end
			end

			return results
		end
	end

	local isCodedWaitCommand = {}
	for _, commandName in ipairs({ "TIMEWAIT", "DEATHWAIT", "SQUADWAIT", "GATHERWAIT" }) do
		local commandID = CMD[commandName] ---@as any
		if commandID then
			isCodedWaitCommand[commandID] = true
		end
	end

	parameterValidators[Types.Passengers] = getListValidator(getEntryValidator(loadoutSchema.PassengerFields))

	--- What the engine asks of a load, so a mission learns of a wrong passenger when it is checked.
	local function validateFit(results, unitDef, passengers)
		if not unitDef.isTransport then
			addResult(results, "Only a transport can have passengers", ".passengers")
			return
		end
		if #passengers > unitDef.transportCapacity then
			local message = "Too many passengers, the transport takes " .. unitDef.transportCapacity
			addResult(results, message, ".passengers")
		end
		local mass = 0 ---@type number
		for index, passenger in ipairs(passengers) do
			local passengerDef = type(passenger) == "table" and UnitDefNames[passenger.unitDefName] ---@type table?
			if passengerDef then
				mass = mass + passengerDef.mass
				if
					passengerDef.cantBeTransported
					or passengerDef.xsize > unitDef.transportSize * Game.footprintScale
					or mass > unitDef.transportMass
				then
					local message = "The transport cannot carry " .. passenger.unitDefName
					addResult(results, message, ".passengers[" .. index .. "]")
				end
			end
		end
	end

	-- Only loadout entries are checked, since only they specify unit defs.
	local validateUnitEntryFields = getEntryValidator(loadoutSchema.UnitEntryFields)
	local function validateUnitEntry(entry)
		local results = validateUnitEntryFields(entry)
		if type(entry) ~= "table" then
			return results
		end

		local unitDef = UnitDefNames[entry.unitDefName]
		local firstOrder = type(entry.orders) == "table" and entry.orders[1]
		if unitDef and unitDef.isFactory and type(firstOrder) == "table" and isCodedWaitCommand[firstOrder[1]] then
			addResult(
				results,
				"A factory drops a wait given before its other orders, so the units it builds skip it",
				".orders[1]",
				true
			)
		end
		if unitDef and type(entry.passengers) == "table" then
			validateFit(results, unitDef, entry.passengers)
		end
		return results
	end

	parameterValidators[Types.UnitLoadout] = getListValidator(validateUnitEntry)
	parameterValidators[Types.FeatureLoadout] = getListValidator(getEntryValidator(loadoutSchema.FeatureEntryFields))
end

--------------------------------------------------------------------------------
-- Camera validators: the camera enums and keyframes
--------------------------------------------------------------------------------

local function quotedList(names)
	return "'" .. table.concat(names, "', '") .. "'"
end

--- Validates a string that must be one of an enum's values, listing them when it is not.
local function getEnumValidator(enums, enumType, valueName)
	local valueSet = enums[enumType]
	local names = {}
	for name in pairs(valueSet) do
		names[#names + 1] = name
	end
	table.sort(names)
	local allowedList = quotedList(names)

	return function(value)
		local luaTypeResult = validateLuaType(value, "string")
		if luaTypeResult then
			return { { message = luaTypeResult } }
		end
		if not valueSet[value] then
			return { { message = "Invalid " .. valueName .. ": '" .. value .. "'. Must be one of: " .. allowedList } }
		end
	end
end

local function countPresent(keyframe, fields)
	local count = 0
	for _, field in ipairs(fields) do
		if keyframe[field] ~= nil then
			count = count + 1
		end
	end
	return count
end

local function registerCameraValidators(parameterValidators, context)
	local Types = context.Types
	local enums = context.Enums

	parameterValidators[Types.CameraEasing] = getEnumValidator(enums, Types.CameraEasing, "easing")
	parameterValidators[Types.CameraSequenceEnd] =
		getEnumValidator(enums, Types.CameraSequenceEnd, "camera sequence end")
	parameterValidators[Types.CameraPath] = getEnumValidator(enums, Types.CameraPath, "camera path")
	parameterValidators[Types.CameraClock] = getEnumValidator(enums, Types.CameraClock, "camera clock")

	local eyeFields, lookAtFields = cameraKeyframeSchema.ExactlyOneOf, cameraKeyframeSchema.AtMostOneOf

	local function validateKeyframe(keyframe)
		local luaTypeResult = validateTableType(keyframe)
		if luaTypeResult then
			return luaTypeResult
		end

		local results = validateSettingsFields(parameterValidators, keyframe, cameraKeyframeSchema.Settings, "keyframe")

		local eyeCount = countPresent(keyframe, eyeFields)
		if eyeCount == 0 then
			results[#results + 1] = { message = "Keyframe needs one of: " .. quotedList(eyeFields) }
		elseif eyeCount > 1 then
			results[#results + 1] = { message = "Keyframe places the eye twice, use one of: " .. quotedList(eyeFields) }
		end
		if keyframe.relativeToHeading ~= nil and keyframe.unitName == nil then
			results[#results + 1] = {
				message = "Keyframe relativeToHeading needs a unitName to take the heading from",
				isWarning = true,
			}
		end

		local lookAtCount = countPresent(keyframe, lookAtFields)
		if lookAtCount > 1 then
			results[#results + 1] =
				{ message = "Keyframe has more than one look-at target, use one of: " .. quotedList(lookAtFields) }
		elseif lookAtCount == 1 and (keyframe.pitch ~= nil or keyframe.yaw ~= nil) then
			results[#results + 1] =
				{ message = "Keyframe pitch and yaw are ignored while it looks at a target", isWarning = true }
		end

		return results
	end

	parameterValidators[Types.CameraKeyframes] = getListValidator(validateKeyframe, "Keyframes table is empty")
end

--------------------------------------------------------------------------------
-- Unit filter validators: UnitFilter and UnitFilters
--------------------------------------------------------------------------------

local function registerUnitFilterValidators(parameterValidators, context)
	local Types = context.Types
	local unitFilterFields, exclusiveFields = unitFilterSchema.UnitFilterFields, unitFilterSchema.AtMostOneOf

	local fieldNames = {}
	for index, field in ipairs(unitFilterFields) do
		fieldNames[index] = field.name
	end

	local function validateUnitFilter(unitFilter)
		local luaTypeResult = validateTableType(unitFilter)
		if luaTypeResult then
			return luaTypeResult
		end
		-- Only a filter inside a list reaches this as a difficulties table.
		if context.IsDifficultiesTable(unitFilter) then
			return {
				{
					message = "Unit filter in a list cannot differ by difficulty, give the whole list per difficulty",
				},
			}
		end

		local results = {}
		local fieldCount = 0
		for _, field in ipairs(unitFilterFields) do
			local value = unitFilter[field.name]
			if context.IsDifficultiesTable(value) then
				addResult(
					results,
					"Unit filter field cannot differ by difficulty, give the whole filter per difficulty",
					"." .. field.name
				)
			elseif value ~= nil then
				fieldCount = fieldCount + 1
				appendResults(results, parameterValidators[field.type](value), "." .. field.name)
			end
		end

		if fieldCount == 0 and #results == 0 then
			addResult(results, "Unit filter is empty, give at least one of: " .. quotedList(fieldNames))
		end

		if countPresent(unitFilter, exclusiveFields) > 1 then
			addResult(results, "Unit filter takes only one of: " .. quotedList(exclusiveFields))
		end
		return results
	end

	parameterValidators[Types.UnitFilter] = validateUnitFilter

	local validateUnitFilterList = getListValidator(validateUnitFilter)
	parameterValidators[Types.UnitFilters] = function(unitFilters)
		local results = validateUnitFilterList(unitFilters)
		if type(unitFilters) == "table" and not isCompactSequence(unitFilters) then
			addResult(results, "Expected a list of unit filters without gaps")
		end
		return results
	end
end

--------------------------------------------------------------------------------

local function createParameterValidators(context)
	local parameterValidators = {}

	-- Registered in dependency order: later groups build on the earlier types.
	registerValueValidators(parameterValidators, context)
	registerSpatialValidators(parameterValidators, context)
	registerOrderValidators(parameterValidators, context)
	registerLoadoutValidators(parameterValidators, context)
	registerCameraValidators(parameterValidators, context)
	registerUnitFilterValidators(parameterValidators, context)

	return parameterValidators
end

return {
	CreateParameterValidators = createParameterValidators,
}
