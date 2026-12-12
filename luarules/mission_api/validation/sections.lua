---
--- Validation of a mission's top level sections: stages, objectives, triggers, actions, cutscenes, and loadouts.
---

local SECTIONS = VFS.Include("luarules/mission_api/validation/report.lua").Sections
local stageFieldTypes = VFS.Include("luarules/mission_api/stages_schema.lua").Settings
local objectiveFieldTypes = VFS.Include("luarules/mission_api/objectives_schema.lua").Settings
local triggerSettingTypes = VFS.Include("luarules/mission_api/triggers_schema.lua").Settings
local cutsceneFieldTypes = VFS.Include("luarules/mission_api/cutscenes_schema.lua").Settings
local schemaUtils = VFS.Include("luarules/mission_api/schema_utils.lua")
local ConditionKinds = VFS.Include("luarules/mission_api/condition_kinds.lua")
local getTypesWithParameterType = schemaUtils.GetTypesWithParameterType
local getTypesWithParameterName = schemaUtils.GetTypesWithParameterName
local attributeDefinitions = require("luarules/gadgets/include/unit_attributes")
local attributeRules = require("luarules/gadgets/include/unit_attributes_rules")

--------------------------------------------------------------------------------
-- Shared helpers
--------------------------------------------------------------------------------

local function reporterFor(report, section, label)
	return {
		Error = function(id, message, details)
			report.Error(section, label, id, message, details)
		end,
		Warn = function(id, message, details)
			report.Warn(section, label, id, message, details)
		end,
		--- For a problem with the section as a whole, belonging to no single entity.
		SectionError = function(message)
			report.Error(section, nil, nil, message)
		end,
	}
end

--- @param validateValue function(valueType, value, fieldName): results, see createValueValidators
local function validateTypedFields(reporter, id, validateValue, fieldTypes, values, valueLabel)
	for fieldName, fieldType in pairs(fieldTypes) do
		local value = values[fieldName]
		if value ~= nil then
			for _, result in ipairs(validateValue(fieldType, value, fieldName)) do
				local details = valueLabel .. ": " .. fieldName .. (result.parameterNameSuffix or "")
				local reportResult = result.isWarning and reporter.Warn or reporter.Error
				reportResult(id, result.message, details)
			end
		end
	end
end

--- Returns three value validators, each returning a list of results:
--- - one for values that must be given as is,
--- - one that also accepts { difficulties = { <difficultyName> = <value> } }, which difficulty.lua
---   resolves once the difficulty is known. Every difficulty's value is validated, including
---   those under an invalid difficulty name.
--- - one that also accepts { variable = <key> } anywhere in the value, or in a difficulty's value,
---   which variables.lua resolves after difficulties.
local function createValueValidators(context, parameterValidators)
	local knownDifficulties = context.Enums[context.Types.Difficulty]
	local validateTableType = parameterValidators[context.Types.Table]

	local function validateValue(valueType, value)
		return parameterValidators[valueType](value) or {}
	end

	--- The value is checked as the variables are at the start of the mission. While any is
	--- undeclared it can't be checked, and references.lua reports that variable instead.
	local function validateValueWithVariables(valueType, value)
		if not context.HasVariableReference(value) then
			return validateValue(valueType, value)
		end

		local results = {}
		context.CallOnVariableKeys(value, function(key)
			if type(key) ~= "string" then
				results[#results + 1] = { message = "Variable key must be a string, got " .. type(key) }
			end
		end)
		if #results > 0 or context.HasUndeclaredVariable(value) then
			return results
		end
		return validateValue(valueType, context.ResolveValue(value))
	end

	local function validateDifficulties(validateDifficultyValue, valueType, value)
		local results = {}
		for key in pairs(value) do
			if key ~= "difficulties" then
				results[#results + 1] = {
					message = "Difficulties parameter must have no keys other than 'difficulties', got: "
						.. tostring(key),
				}
			end
		end

		local difficulties = value.difficulties
		local typeResult = validateTableType(difficulties)
		if typeResult then
			results[#results + 1] = { message = typeResult[1].message, parameterNameSuffix = ".difficulties" }
			return results
		end
		if next(difficulties) == nil then
			results[#results + 1] = { message = "Difficulties table is empty", parameterNameSuffix = ".difficulties" }
			return results
		end

		for difficultyName, difficultyValue in pairs(difficulties) do
			local suffix = ".difficulties." .. tostring(difficultyName)
			if not knownDifficulties[difficultyName] then
				results[#results + 1] =
					{ message = "Invalid difficulty: " .. tostring(difficultyName), parameterNameSuffix = suffix }
			end
			-- A nested difficulties table is rejected by the value's own validator.
			for _, result in ipairs(validateDifficultyValue(valueType, difficultyValue)) do
				results[#results + 1] = {
					message = result.message,
					parameterNameSuffix = suffix .. (result.parameterNameSuffix or ""),
					isWarning = result.isWarning,
				}
			end
		end
		return results
	end

	local function validateValueWithDifficulties(valueType, value)
		if context.IsDifficultiesTable(value) then
			return validateDifficulties(validateValue, valueType, value)
		end
		return validateValue(valueType, value)
	end

	local function validateValueWithDifficultiesAndVariables(valueType, value)
		if context.IsDifficultiesTable(value) then
			return validateDifficulties(validateValueWithVariables, valueType, value)
		end
		return validateValueWithVariables(valueType, value)
	end

	return validateValue, validateValueWithDifficulties, validateValueWithDifficultiesAndVariables
end

--- Reports every string key not in `allowedKeys`, so that a misspelt field fails loudly
--- instead of being silently ignored at runtime.
local function validateNoUnknownKeys(reporter, id, values, allowedKeys, valueLabel)
	local unknownKeys = {}
	for key in pairs(values) do
		if type(key) == "string" and not allowedKeys[key] then
			unknownKeys[#unknownKeys + 1] = key
		end
	end
	table.sort(unknownKeys)
	for _, key in ipairs(unknownKeys) do
		reporter.Error(id, "Unknown " .. string.lower(valueLabel), valueLabel .. ": " .. key)
	end
end

local THRESHOLD_FIELDS = { "count", "atLeast", "atMost" }
local CONDITION_FIELDS = { "type", "parameters", "count", "atLeast", "atMost" }

--- Checks a condition's threshold against its kind, so that picking a type from the
--- wrong family is an error rather than a silently ignored field:
---   event  - an occurrence tallied upwards, thresholded with `count`
---   metric - a level sampled now, thresholded with `atLeast` / `atMost`
--- Thresholds may differ by difficulty and read variables, which resolve at mission start.
local function validateConditionThreshold(context, reporter, id, condition, validateValue)
	local Types = context.Types
	local fieldTypes = { count = Types.PositiveInteger, atLeast = Types.Number, atMost = Types.Number }
	for _, fieldName in ipairs(THRESHOLD_FIELDS) do
		local value = condition[fieldName]
		if value ~= nil then
			for _, result in ipairs(validateValue(fieldTypes[fieldName], value)) do
				local details = "Field: " .. fieldName .. (result.parameterNameSuffix or "")
				local reportResult = result.isWarning and reporter.Warn or reporter.Error
				reportResult(id, result.message, details)
			end
		end
	end

	local kind = context.ConditionKinds[condition.type]
	if kind == ConditionKinds.Metric then
		if condition.count ~= nil then
			reporter.Error(id, "Metric conditions are thresholded with atLeast/atMost, not count")
		end
		if condition.atLeast == nil and condition.atMost == nil then
			reporter.Error(id, "Metric conditions require atLeast and/or atMost")
		end
		if
			type(condition.atLeast) == "number"
			and type(condition.atMost) == "number"
			and condition.atLeast > condition.atMost
		then
			reporter.Error(id, "atLeast must not be greater than atMost")
		end
	elseif kind == ConditionKinds.Event then
		if condition.atLeast ~= nil or condition.atMost ~= nil then
			reporter.Error(id, "Event conditions are thresholded with count, not atLeast/atMost")
		end
	end
end

local function createEntryValidator(context, validateValue)
	return function(reporter, id, data)
		for _, result in ipairs(validateValue(context.Types.String, id)) do
			reporter.Error(id, result.message, "Field: ID")
		end

		local dataResults = validateValue(context.Types.Table, data)
		for _, result in ipairs(dataResults) do
			reporter.Error(id, result.message, "Field: data")
		end
		return #dataResults == 0
	end
end

--------------------------------------------------------------------------------
-- Schema driven parameter validation, shared by triggers, actions and objective conditions
--------------------------------------------------------------------------------

--- Every parameter may differ by difficulty, and read its value from variables.
local function createSchemaValidator(context, parameterValidators, validateParameterValue)
	local validateTableType = parameterValidators[context.Types.Table]

	--- @param name string what the entity is called in messages. An objective's inline
	---        condition is reported against the objective, but named 'Objective condition'.
	--- @param schemaParameters table parameter schemas indexed by entity type
	return function(reporter, id, name, schemaParameters, entityType, parameters)
		if not entityType then
			return reporter.Error(id, name .. " missing type")
		end

		local schema = schemaParameters[entityType]
		if not schema then
			return reporter.Error(id, name .. " has invalid type")
		end

		local parametersTypeResult = validateTableType(parameters)
		if parametersTypeResult then
			reporter.Error(id, parametersTypeResult[1].message, "Parameter: parameters")
			parameters = nil
		end
		parameters = parameters or {}

		local requiresOneOf = schema.requiresOneOf
		local function isMissing(parameterName)
			return parameters[parameterName] == nil
		end
		if requiresOneOf and table.all(requiresOneOf, isMissing) then
			reporter.Error(
				id,
				name
					.. " is missing required parameter, at least one of "
					.. table.toString(requiresOneOf)
					.. " is required"
			)
		end

		local declaredParameters = {}
		for _, parameter in ipairs(schema) do
			declaredParameters[parameter.name] = true
			local value = parameters[parameter.name]
			if value == nil then
				if parameter.required then
					reporter.Error(id, name .. " missing required parameter", "Parameter: " .. parameter.name)
				end
			else
				for _, result in ipairs(validateParameterValue(parameter.type, value)) do
					local details = "Parameter: " .. parameter.name .. (result.parameterNameSuffix or "")
					local reportResult = result.isWarning and reporter.Warn or reporter.Error
					reportResult(id, result.message, details)
				end
			end
		end
		validateNoUnknownKeys(reporter, id, parameters, declaredParameters, "Parameter")
	end
end

--------------------------------------------------------------------------------
-- Stages: stage shape and the mission's initial stage
--------------------------------------------------------------------------------

local function validateStages(stages, stageReport, validateValue, validateEntry)
	for stageID, stageData in pairs(stages) do
		if validateEntry(stageReport, stageID, stageData) then
			if stageData.objectives == nil then
				stageReport.Error(stageID, "Stage missing 'objectives' field")
			else
				-- A stage with no objectives is valid
				validateTypedFields(stageReport, stageID, validateValue, stageFieldTypes, stageData, "Field")
			end
		end
	end
end

local function validateInitialStage(stages, initialStage, stageReport)
	if next(stages) then
		if not initialStage then
			stageReport.SectionError("Stages are defined, but initialStage is not provided")
		elseif stages[initialStage] == nil then
			stageReport.Error(initialStage, "Initial stage does not exist in stages")
		end
	elseif initialStage then
		stageReport.Warn(initialStage, "initialStage is set, but no stages are defined")
	end
end

local function validateStagesSection(context, report, validateValue, validateEntry)
	local stageReport = reporterFor(report, SECTIONS.Stages, "Stage")

	validateStages(context.Stages, stageReport, validateValue, validateEntry)
	validateInitialStage(context.Stages, context.InitialStage, stageReport)
end

--------------------------------------------------------------------------------
-- Stockpile conditions, on triggers and on objectives
--------------------------------------------------------------------------------

--- A unit def known only by name, as in the standalone validator, has no weapons to check.
local function hasStockpileWeapon(unitDef)
	if type(unitDef.weapons) ~= "table" then
		return true
	end
	for _, weapon in ipairs(unitDef.weapons) do
		if WeaponDefs[weapon.weaponDef].stockpile then
			return true
		end
	end
	return false
end

-- A unit filter's unitDefName is one name or a list of them.
local function getUnitDefNames(unitDefName)
	if type(unitDefName) == "table" then
		return unitDefName
	end
	return { unitDefName }
end

-- A unit def without a stockpiling weapon never changes its stockpile, so the trigger could never fire.
local function validateStockpileTrigger(context, reporter, id, trigger)
	local conditionTypes = context.ConditionTypes
	if trigger.type ~= conditionTypes.StockpileCount and trigger.type ~= conditionTypes.StockpileProgress then
		return
	end
	if type(trigger.parameters) ~= "table" then
		return
	end

	for _, includeUnit in ipairs(context.PossibleValues(trigger.parameters.includeUnit)) do
		local unitDefNames = type(includeUnit) == "table" and getUnitDefNames(includeUnit.unitDefName) or {}
		for _, unitDefName in ipairs(unitDefNames) do
			local unitDef = type(unitDefName) == "string" and UnitDefNames[unitDefName] or nil
			if unitDef and not hasStockpileWeapon(unitDef) then
				reporter.Error(
					id,
					"Unit '" .. unitDefName .. "' has no stockpiling weapon",
					"Parameter: includeUnit.unitDefName"
				)
			end
		end
	end
end

-- Whether every unit the filter matches meets an exclusion's criterion for this field.
local function doesFilterImplyCriterion(context, filter, field, value)
	if field == "allianceName" and type(filter.teamName) == "string" then
		local teamID = context.Teams[filter.teamName]
		return teamID ~= nil and Spring.GetTeamAllyTeamID(teamID) == context.Alliances[value]
	end
	if field ~= "unitDefName" then
		return filter[field] == value
	end
	if filter.unitDefName == nil then
		return false
	end
	local isExcludedDef = {}
	for _, unitDefName in ipairs(getUnitDefNames(value)) do
		isExcludedDef[unitDefName] = true
	end
	for _, unitDefName in ipairs(getUnitDefNames(filter.unitDefName)) do
		if not isExcludedDef[unitDefName] then
			return false
		end
	end
	return true
end

-- An exclusion whose every criterion is met by every unit includeUnit matches removes them all.
local function validateUnitFilterExclusions(context, reporter, id, trigger)
	local parameters = trigger.parameters
	if type(parameters) ~= "table" then
		return
	end

	for _, includeUnit in ipairs(context.PossibleValues(parameters.includeUnit)) do
		for _, excludeUnit in ipairs(context.PossibleValues(parameters.excludeUnit)) do
			if type(includeUnit) == "table" and type(excludeUnit) == "table" then
				for index, excluded in ipairs(excludeUnit) do
					local removesAll = type(excluded) == "table" and next(excluded) ~= nil
					if removesAll then
						for field, value in pairs(excluded) do
							if not doesFilterImplyCriterion(context, includeUnit, field, value) then
								removesAll = false
								break
							end
						end
					end
					if removesAll then
						reporter.Error(
							id,
							"excludeUnit[" .. index .. "] removes every unit includeUnit matches",
							"Parameter: excludeUnit"
						)
					end
				end
			end
		end
	end
end

local function validateVariableValueCondition(context, reporter, id, condition)
	if condition.type ~= context.ConditionTypes.VariableValue or type(condition.parameters) ~= "table" then
		return
	end

	for _, key in ipairs(context.PossibleValues(condition.parameters.key)) do
		local value = context.Variables[key]
		if value ~= nil and type(value) ~= "number" then
			reporter.Error(
				id,
				"Variable '" .. key .. "' is a " .. type(value) .. ", so VariableValue cannot check it",
				"Parameter: key"
			)
		end
	end
end

--------------------------------------------------------------------------------
-- Objectives: fields and inline conditions
--------------------------------------------------------------------------------

--- Objectives declare their condition inline, in the same flat shape as a trigger:
--- `type`, `parameters` and a threshold. An objective without a `type` is completed by
--- actions alone; `count` then sets how many UpdateObjective steps complete it.
local function validateObjectiveCondition(
	context,
	objectiveReport,
	validateSchema,
	validateValue,
	objective,
	objectiveID
)
	if objective.type == nil then
		if objective.parameters ~= nil then
			objectiveReport.Error(objectiveID, "Objective has parameters but no condition type")
		end
		if objective.atLeast ~= nil or objective.atMost ~= nil then
			objectiveReport.Error(objectiveID, "Objective has atLeast/atMost but no condition type")
		end
		validateConditionThreshold(context, objectiveReport, objectiveID, objective, validateValue)
		return
	end
	if objective.type == context.ConditionTypes.Compound then
		objectiveReport.Error(objectiveID, "A Compound is a trigger type, so it cannot be an objective's condition")
		return
	end

	validateSchema(
		objectiveReport,
		objectiveID,
		"Objective condition",
		context.ConditionParameters,
		objective.type,
		objective.parameters
	)
	validateConditionThreshold(context, objectiveReport, objectiveID, objective, validateValue)
	validateStockpileTrigger(context, objectiveReport, objectiveID, objective)
	validateUnitFilterExclusions(context, objectiveReport, objectiveID, objective)
	validateVariableValueCondition(context, objectiveReport, objectiveID, objective)
end

local function validateObjectivesSection(context, report, validateFieldValue, validateEntry, validateSchema)
	local objectiveReport = reporterFor(report, SECTIONS.Objectives, "Objective")

	local allowedKeys = table.copy(objectiveFieldTypes)
	for _, fieldName in ipairs(CONDITION_FIELDS) do
		allowedKeys[fieldName] = true
	end

	for objectiveID, objective in pairs(context.Objectives) do
		if validateEntry(objectiveReport, objectiveID, objective) then
			if not objective.textKey then
				objectiveReport.Error(objectiveID, "Objective missing textKey")
			elseif objective.textKey == "" then
				objectiveReport.Error(objectiveID, "Objective has empty textKey")
			end

			validateNoUnknownKeys(objectiveReport, objectiveID, objective, allowedKeys, "Field")
			validateTypedFields(
				objectiveReport,
				objectiveID,
				validateFieldValue,
				objectiveFieldTypes,
				objective,
				"Field"
			)
			-- The objective's trigger is built before the difficulty and variables are resolved,
			-- so its type can't vary. Its parameters and threshold can, as any trigger's.
			if type(objective.type) == "table" then
				objectiveReport.Error(
					objectiveID,
					"Objective condition type does not support difficulties or variables"
				)
			else
				validateObjectiveCondition(
					context,
					objectiveReport,
					validateSchema,
					validateFieldValue,
					objective,
					objectiveID
				)
			end
		end
	end
end

--------------------------------------------------------------------------------
-- Triggers: actions, settings and parameters
--------------------------------------------------------------------------------

local function validateTriggerActions(context, triggerReport, trigger, triggerID)
	if trigger.actions ~= nil and type(trigger.actions) ~= "table" then
		triggerReport.Error(triggerID, "Trigger 'actions' field must be a table, got " .. type(trigger.actions))
		return
	end

	if table.isNilOrEmpty(trigger.actions) then
		triggerReport.Error(triggerID, "Trigger has no actions")
		return
	end

	for _, actionID in pairs(trigger.actions) do
		if actionID == "" then
			triggerReport.Error(triggerID, "Trigger has empty action ID")
		elseif not context.Actions[actionID] then
			triggerReport.Error(triggerID, "Trigger has invalid action ID", "Action: " .. tostring(actionID))
		end
	end
end

--- Settings are optional in raw missions; conditions_loader.lua applies the defaults later.
local function validateTriggerSettings(triggerReport, validateValue, validateTableType, trigger, triggerID)
	local settings = trigger.settings
	if settings == nil then
		return
	end

	local settingsTypeResult = validateTableType(settings)
	if settingsTypeResult then
		triggerReport.Error(triggerID, settingsTypeResult[1].message, "Setting: settings")
		return
	end

	-- The TriggerIDs and StageIDs types also check that all prerequisite triggers and stages exists.
	validateNoUnknownKeys(triggerReport, triggerID, settings, triggerSettingTypes, "Setting")
	validateTypedFields(triggerReport, triggerID, validateValue, triggerSettingTypes, settings, "Setting")

	if settings.maxRepeats and not settings.repeating then
		triggerReport.Error(triggerID, "Trigger has maxRepeats setting but is not set to repeating")
	end
end

local ALLOWED_TRIGGER_KEYS = {
	type = true,
	parameters = true,
	settings = true,
	actions = true,
	count = true,
	atLeast = true,
	atMost = true,
	conditions = true,
}

local ALLOWED_CONDITION_KEYS = table.invert(CONDITION_FIELDS)

--- Reports against the trigger, naming the condition's position before any other details.
local function conditionReporter(triggerReport, position)
	local label = "Condition: " .. position
	local function withLabel(details)
		return details and (label .. ", " .. details) or label
	end
	return {
		Error = function(id, message, details)
			triggerReport.Error(id, message, withLabel(details))
		end,
		Warn = function(id, message, details)
			triggerReport.Warn(id, message, withLabel(details))
		end,
	}
end

local function validateTriggerCondition(context, reporter, triggerID, condition, validateSchema, validateThresholdValue)
	validateConditionThreshold(context, reporter, triggerID, condition, validateThresholdValue)
	validateSchema(reporter, triggerID, "Trigger", context.ConditionParameters, condition.type, condition.parameters)
	validateStockpileTrigger(context, reporter, triggerID, condition)
	validateUnitFilterExclusions(context, reporter, triggerID, condition)
	validateVariableValueCondition(context, reporter, triggerID, condition)
end

local function validateTriggerConditions(
	context,
	triggerReport,
	triggerID,
	trigger,
	validateTableType,
	validateSchema,
	validateThresholdValue
)
	if trigger.parameters ~= nil then
		triggerReport.Error(
			triggerID,
			"Trigger has conditions, so this field goes on each condition",
			"Field: parameters"
		)
	end
	for _, fieldName in ipairs(THRESHOLD_FIELDS) do
		if trigger[fieldName] ~= nil then
			triggerReport.Error(
				triggerID,
				"Trigger has conditions, so this field goes on each condition",
				"Field: " .. fieldName
			)
		end
	end

	if trigger.conditions == nil then
		triggerReport.Error(triggerID, "Trigger has no conditions")
		return
	end
	local conditionsTypeResult = validateTableType(trigger.conditions)
	if conditionsTypeResult then
		triggerReport.Error(triggerID, conditionsTypeResult[1].message, "Field: conditions")
		return
	end
	local conditionCount = 0
	for _ in pairs(trigger.conditions) do
		conditionCount = conditionCount + 1
	end
	if conditionCount == 0 then
		triggerReport.Error(triggerID, "Trigger has no conditions")
		return
	end
	for key in pairs(trigger.conditions) do
		if type(key) ~= "number" or key < 1 or key > conditionCount or key % 1 ~= 0 then
			triggerReport.Error(
				triggerID,
				"Trigger conditions must be a list numbered from 1, with no gaps",
				"Key: " .. tostring(key)
			)
		end
	end

	for position, condition in ipairs(trigger.conditions) do
		local reporter = conditionReporter(triggerReport, position)
		local conditionTypeResult = validateTableType(condition)
		if conditionTypeResult then
			reporter.Error(triggerID, conditionTypeResult[1].message)
		elseif condition.type == context.ConditionTypes.Event then
			reporter.Error(
				triggerID,
				"An Event is raised by naming its trigger, so it cannot be one of several conditions"
			)
		elseif condition.type == context.ConditionTypes.Compound then
			reporter.Error(triggerID, "A Compound is a trigger type, so it cannot be one of several conditions")
		else
			validateNoUnknownKeys(reporter, triggerID, condition, ALLOWED_CONDITION_KEYS, "Field")
			validateTriggerCondition(context, reporter, triggerID, condition, validateSchema, validateThresholdValue)
		end
	end
end

local function validateTriggersSection(
	context,
	report,
	parameterValidators,
	validateValue,
	validateEntry,
	validateSchema,
	validateThresholdValue
)
	local triggerReport = reporterFor(report, SECTIONS.Triggers, "Trigger")
	local validateTableType = parameterValidators[context.Types.Table]

	for triggerID, trigger in pairs(context.Triggers) do
		if validateEntry(triggerReport, triggerID, trigger) then
			validateNoUnknownKeys(triggerReport, triggerID, trigger, ALLOWED_TRIGGER_KEYS, "Field")
			validateTriggerActions(context, triggerReport, trigger, triggerID)
			validateTriggerSettings(triggerReport, validateValue, validateTableType, trigger, triggerID)
			if trigger.type == context.ConditionTypes.Compound then
				validateTriggerConditions(
					context,
					triggerReport,
					triggerID,
					trigger,
					validateTableType,
					validateSchema,
					validateThresholdValue
				)
			elseif trigger.conditions ~= nil then
				triggerReport.Error(triggerID, "Only a Compound trigger has conditions", "Field: conditions")
			else
				validateTriggerCondition(
					context,
					triggerReport,
					triggerID,
					trigger,
					validateSchema,
					validateThresholdValue
				)
			end
		end
	end
end

--------------------------------------------------------------------------------
-- Actions: parameters, and whether an attribute suits the value and unit def it is set with
--------------------------------------------------------------------------------

--- Unknown attributes and malformed weapons are reported by their parameter validators.
--- Each of a value's difficulties is checked, as any of them may be the one used.
local function createAttributeActionValidator(context, parameterValidators)
	local Types = context.Types
	local actionParameters = context.ActionParameters
	local unitAttributeActions = getTypesWithParameterType(actionParameters, Types.UnitAttribute)
	local weaponAttributeActions = getTypesWithParameterType(actionParameters, Types.WeaponAttribute)
	local setActions = getTypesWithParameterName(actionParameters, "value")
	local modifierActions = getTypesWithParameterName(actionParameters, "multiplier")
	local unitScopeActions = getTypesWithParameterType(actionParameters, Types.UnitName)
	local validateWeapon = parameterValidators[Types.WeaponNumber]
	local explosions = context.Enums[Types.WeaponNumber]

	local function getUnitCheck(actionType)
		if setActions[actionType] then
			return "value",
				unitScopeActions[actionType] and attributeRules.CanSetUnitAttribute
					or attributeRules.CanSetUnitDefAttribute
		elseif modifierActions[actionType] then
			return "multiplier",
				unitScopeActions[actionType] and attributeRules.CanSetUnitModifier
					or attributeRules.CanSetUnitDefModifier
		end
	end

	local function getWeaponCheck(actionType)
		if setActions[actionType] then
			return "value", attributeRules.CanSetUnitWeaponAttribute
		elseif modifierActions[actionType] then
			return "multiplier", attributeRules.CanSetUnitWeaponModifier
		end
	end

	return function(actionReport, actionID, action)
		local actionType = action.type
		local parameters = type(action.parameters) == "table" and action.parameters or {}
		local attribute = parameters.attribute
		local unitDefName = parameters.unitDefName
		local unitDef = type(unitDefName) == "string" and UnitDefNames[unitDefName] or nil

		local unitEntry = unitAttributeActions[actionType] and attributeDefinitions.UnitAttributeDefinitions[attribute]
		local weaponEntry = weaponAttributeActions[actionType]
			and attributeDefinitions.WeaponAttributeDefinitions[attribute]

		local valueName, check
		if unitEntry then
			local canSet
			valueName, canSet = getUnitCheck(actionType)
			check = canSet and function(value)
				return canSet(unitEntry, value)
			end
		elseif weaponEntry then
			local canSet
			valueName, canSet = getWeaponCheck(actionType)
			local weapon = parameters.weapon
			if weapon ~= nil and validateWeapon(weapon) then
				weapon = nil
			end
			weapon = explosions[weapon] or weapon
			check = canSet and function(value)
				return canSet(weaponEntry, value, weapon, unitDef)
			end
		end

		if check then
			for _, value in ipairs(context.PossibleValues(parameters[valueName])) do
				local ok, reason, parameter = check(value)
				if not ok then
					local kind = unitEntry and "Unit" or "Weapon"
					actionReport.Error(
						actionID,
						kind .. " attribute '" .. attribute .. "' " .. reason,
						"Parameter: " .. parameter
					)
				end
			end
		end

		if unitEntry and unitDef then
			local affects, warning = attributeRules.AffectsUnitDef(unitEntry, unitDef)
			if not affects then
				actionReport.Warn(actionID, "Unit attribute '" .. attribute .. "' " .. warning)
			end
		end
	end
end

-- Recoil cannot move an AI to another team, so ChangeTeam moves only the players of oldTeamName.
-- Gaia's team has no players, and no player may join it.
local function validateChangeTeamAction(context, actionReport, actionID, action)
	if action.type ~= context.ActionTypes.ChangeTeam or type(action.parameters) ~= "table" then
		return
	end

	for _, parameterName in ipairs({ "oldTeamName", "newTeamName" }) do
		for _, teamName in ipairs(context.PossibleValues(action.parameters[parameterName])) do
			if teamName == "gaia" then
				actionReport.Error(
					actionID,
					"ChangeTeam cannot move players to or from Gaia's team",
					"Parameter: " .. parameterName
				)
			end
		end
	end

	for _, oldTeamName in ipairs(context.PossibleValues(action.parameters.oldTeamName)) do
		local oldTeamID = type(oldTeamName) == "string" and context.Teams[oldTeamName]
		if oldTeamID then
			local _, _, _, hasAI = Spring.GetTeamInfo(oldTeamID, false)
			---@cast hasAI +boolean
			if hasAI then
				actionReport.Warn(
					actionID,
					"ChangeTeam moves players only, the AI of team '" .. oldTeamName .. "' stays"
				)
			end
		end
	end
end

local function validateCeasefireAction(context, actionReport, actionID, action)
	local parameters = action.parameters
	local isCeasefire = action.type == context.ActionTypes.StartCeasefire
		or action.type == context.ActionTypes.EndCeasefire
	if not isCeasefire or type(parameters) ~= "table" then
		return
	end

	local otherAllianceNames = {}
	for _, otherAllianceName in ipairs(context.PossibleValues(parameters.otherAllianceName)) do
		otherAllianceNames[otherAllianceName] = true
	end
	for _, allianceName in ipairs(context.PossibleValues(parameters.allianceName)) do
		if otherAllianceNames[allianceName] then
			actionReport.Error(
				actionID,
				"Alliance '" .. tostring(allianceName) .. "' is on both sides of the ceasefire",
				"Parameter: otherAllianceName"
			)
		end
	end
end

-- direction turns a marching group only, elsewhere it is ignored
local function validateIssueOrdersAction(context, actionReport, actionID, action)
	local parameters = action.parameters
	if action.type ~= context.ActionTypes.IssueOrders or type(parameters) ~= "table" then
		return
	end

	if parameters.direction ~= nil and parameters.marching ~= true then
		actionReport.Warn(actionID, "Parameter 'direction' is ignored without marching", "Parameter: direction")
	end
end

-- a menu slot needs a builder type
local function validateAddBuildOptionAction(context, actionReport, actionID, action)
	local parameters = action.parameters
	if action.type ~= context.ActionTypes.AddBuildOption or type(parameters) ~= "table" then
		return
	end

	if parameters.buildMenuPosition ~= nil and parameters.builderDefName == nil then
		actionReport.Error(
			actionID,
			"Parameter 'buildMenuPosition' needs builderDefName",
			"Parameter: buildMenuPosition"
		)
	end
end

local followEndingParameters =
	{ "ending", "restoreSlot", "restoreDuration", "restoreEasing", "releaseDuration", "releaseEasing" }

-- A FollowCamera without a duration runs until the next camera action replaces it, so it never ends.
local function validateFollowCameraEnding(context, actionReport, actionID, action)
	local parameters = action.parameters
	if action.type ~= context.ActionTypes.FollowCamera or type(parameters) ~= "table" then
		return
	end

	local endingParameters = {}
	for _, name in ipairs(followEndingParameters) do
		if parameters[name] ~= nil then
			endingParameters[#endingParameters + 1] = name
		end
	end
	if #endingParameters == 0 then
		return
	end

	if parameters.duration == nil then
		actionReport.Warn(
			actionID,
			"FollowCamera without a duration runs until the next camera action, so its ending never runs: "
				.. table.concat(endingParameters, ", ")
		)
	end
end

-- A variable keeps the type of its starting value.
local function validateWriteVariableAction(context, actionReport, actionID, action)
	if action.type ~= context.ActionTypes.WriteVariable or type(action.parameters) ~= "table" then
		return
	end

	for _, key in ipairs(context.PossibleValues(action.parameters.key)) do
		local current = context.Variables[key]
		if current ~= nil then
			for _, value in ipairs(context.PossibleValues(action.parameters.value)) do
				if value ~= nil and type(value) ~= type(current) then
					actionReport.Error(
						actionID,
						"Variable '"
							.. key
							.. "' is a "
							.. type(current)
							.. ", so WriteVariable cannot write a "
							.. type(value)
							.. " to it",
						"Parameter: value"
					)
				end
			end
		end
	end
end

local function validateAddToVariableAction(context, actionReport, actionID, action)
	if action.type ~= context.ActionTypes.AddToVariable or type(action.parameters) ~= "table" then
		return
	end

	for _, key in ipairs(context.PossibleValues(action.parameters.key)) do
		local current = context.Variables[key]
		if current ~= nil and type(current) ~= "number" then
			actionReport.Error(
				actionID,
				"Variable '" .. key .. "' is a " .. type(current) .. ", so AddToVariable cannot add to it",
				"Parameter: key"
			)
		end
	end
end

-- The sight is a hidden unit, which only a dummy team may hold.
local function validateRevealLocationAction(context, actionReport, actionID, action)
	if action.type ~= context.ActionTypes.RevealLocation or type(action.parameters) ~= "table" then
		return
	end

	for _, allianceName in ipairs(context.PossibleValues(action.parameters.allianceName)) do
		local allyTeamID = type(allianceName) == "string" and context.Alliances[allianceName]
		if allyTeamID and not context.DummyTeams[allyTeamID] then
			actionReport.Error(
				actionID,
				"RevealLocation needs a dummy team in alliance " .. allianceName .. ", the start script gives it none",
				"Parameter: allianceName"
			)
		end
	end
end

local function validateActionsSection(context, report, parameterValidators, validateEntry, validateSchema)
	local actionReport = reporterFor(report, SECTIONS.Actions, "Action")
	local validateAttributeAction = createAttributeActionValidator(context, parameterValidators)

	for actionID, action in pairs(context.Actions) do
		if validateEntry(actionReport, actionID, action) then
			validateSchema(actionReport, actionID, "Action", context.ActionParameters, action.type, action.parameters)
			validateAttributeAction(actionReport, actionID, action)
			validateChangeTeamAction(context, actionReport, actionID, action)
			validateCeasefireAction(context, actionReport, actionID, action)
			validateIssueOrdersAction(context, actionReport, actionID, action)
			validateAddBuildOptionAction(context, actionReport, actionID, action)
			validateFollowCameraEnding(context, actionReport, actionID, action)
			validateWriteVariableAction(context, actionReport, actionID, action)
			validateAddToVariableAction(context, actionReport, actionID, action)
			validateRevealLocationAction(context, actionReport, actionID, action)
		end
	end
end

--------------------------------------------------------------------------------
-- Cutscenes: a video or a scripted control session, started by actions
--------------------------------------------------------------------------------

local function validateCutscenesSection(context, report, validateValueWithDifficulties, validateEntry)
	local cutsceneReport = reporterFor(report, SECTIONS.Cutscenes, "Cutscene")

	for cutsceneID, cutscene in pairs(context.Cutscenes) do
		if validateEntry(cutsceneReport, cutsceneID, cutscene) then
			if (cutscene.videoFile == nil) == (cutscene.script == nil) then
				cutsceneReport.Error(cutsceneID, "Cutscene must have either a videoFile or a script, but not both")
			end

			validateTypedFields(
				cutsceneReport,
				cutsceneID,
				validateValueWithDifficulties,
				cutsceneFieldTypes,
				cutscene,
				"Field"
			)
		end
	end
end

--------------------------------------------------------------------------------
-- Loadouts: the mission's own unit and feature loadouts
--
-- Loadouts in actions are validated as action parameters instead.
--------------------------------------------------------------------------------

local function validateLoadoutsSection(context, report, parameterValidators)
	local loadoutReport = reporterFor(report, SECTIONS.Loadouts, "Loadout")
	local Types = context.Types
	local loadouts = {
		{ name = "UnitLoadout", value = context.UnitLoadout, type = Types.UnitLoadout },
		{ name = "FeatureLoadout", value = context.FeatureLoadout, type = Types.FeatureLoadout },
	}

	for _, loadout in ipairs(loadouts) do
		for _, result in ipairs(parameterValidators[loadout.type](loadout.value) or {}) do
			local reportResult = result.isWarning and loadoutReport.Warn or loadoutReport.Error
			reportResult(loadout.name .. (result.parameterNameSuffix or ""), result.message)
		end
	end
end

--------------------------------------------------------------------------------
-- Variables: the mission's variables and their starting values
--------------------------------------------------------------------------------

local function validateVariablesSection(context, report, parameterValidators)
	local variableReport = reporterFor(report, SECTIONS.Variables, "Variable")
	local validateVariableType = parameterValidators[context.Types.VariableType]
	local declarations = {
		{ field = "Variables", values = context.DeclaredVariables },
		{ field = "PersistentVariables", values = context.DeclaredPersistentVariables },
	}

	for _, declaration in ipairs(declarations) do
		for key, value in pairs(declaration.values) do
			local id = tostring(key)
			if type(key) ~= "string" then
				variableReport.Error(
					id,
					"Variable key must be a string, got " .. type(key),
					"In: " .. declaration.field
				)
			end
			for _, result in ipairs(validateVariableType(value) or {}) do
				variableReport.Error(
					id .. (result.parameterNameSuffix or ""),
					result.message,
					"In: " .. declaration.field
				)
			end
		end
	end

	for key, value in pairs(context.DeclaredPersistentVariables) do
		if context.DeclaredVariables[key] ~= nil then
			variableReport.Error(tostring(key), "Variable is declared in both Variables and PersistentVariables")
		end
		local savedValue = context.SavedVariables[key]
		if savedValue ~= nil and type(savedValue) ~= type(value) then
			variableReport.Warn(
				tostring(key),
				"Saved value is a "
					.. type(savedValue)
					.. ", but the variable is a "
					.. type(value)
					.. ", so the saved value is ignored",
				"In: PersistentVariables"
			)
		end
	end
end

--------------------------------------------------------------------------------

local function validate(context, report, parameterValidators)
	local validateValue, validateValueWithDifficulties, validateValueWithDifficultiesAndVariables =
		createValueValidators(context, parameterValidators)
	local validateEntry = createEntryValidator(context, validateValue)
	local validateSchema =
		createSchemaValidator(context, parameterValidators, validateValueWithDifficultiesAndVariables)

	-- Same order here as in the report:
	validateStagesSection(context, report, validateValue, validateEntry)
	validateObjectivesSection(context, report, validateValueWithDifficultiesAndVariables, validateEntry, validateSchema)
	validateTriggersSection(
		context,
		report,
		parameterValidators,
		validateValue,
		validateEntry,
		validateSchema,
		validateValueWithDifficultiesAndVariables
	)
	validateActionsSection(context, report, parameterValidators, validateEntry, validateSchema)
	validateCutscenesSection(context, report, validateValueWithDifficulties, validateEntry)
	validateLoadoutsSection(context, report, parameterValidators)
	validateVariablesSection(context, report, parameterValidators)
end

return {
	Validate = validate,
}
