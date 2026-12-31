---
--- Checks references: any identity authored through the mission script and reused within it.
--- Malformed entries are skipped, as sections.lua already reports them. A value that differs
--- by difficulty refers to each of its difficulties' values, see context.PossibleValues.
---

local SECTION = VFS.Include("luarules/mission_api/validation/report.lua").Sections.References
local schemaUtils = VFS.Include("luarules/mission_api/schema_utils.lua")
local getTypesWithParameterType = schemaUtils.GetTypesWithParameterType
local getParameterNamesWithType = schemaUtils.GetParameterNamesWithType
local cameraKeyframeSchema = VFS.Include("luarules/mission_api/camera_keyframe_schema.lua")
local unitFilterFields = VFS.Include("luarules/mission_api/unit_filter_schema.lua").UnitFilterFields
local thresholdFields = VFS.Include("luarules/mission_api/objectives_loader.lua").ThresholdFields

--------------------------------------------------------------------------------
-- Shared helpers
--------------------------------------------------------------------------------

local function parametersOf(actionOrTrigger)
	if type(actionOrTrigger) ~= "table" or type(actionOrTrigger.parameters) ~= "table" then
		return nil
	end
	return actionOrTrigger.parameters
end

local function recordSource(sourcesByName, name, source)
	local sources = table.ensureTable(sourcesByName, name)
	sources[#sources + 1] = source
end

local function describeSources(sources)
	table.sort(sources)
	return table.concat(sources, ", ")
end

--- A name nothing creates can never match, so unlike the unreferenced case below it is
--- always a mistake. It warns anyway: nothing breaks, and naming one before writing the
--- action that creates it is ordinary while a mission is being written.
local function reportUncreatedNames(report, label, createdNames, referencedNames)
	for name, sources in pairs(referencedNames) do
		if not createdNames[name] then
			report.Warn(
				SECTION,
				label,
				name,
				label .. " is referenced, but never created",
				"Referenced in: " .. describeSources(sources)
			)
		end
	end
end

--- A name nothing refers to is only a mistake for names whose sole purpose is to be referred
--- to later. A map marker left standing for the rest of the mission is ordinary, for instance.
local function reportUnreferencedNames(report, label, createdNames, referencedNames)
	for name, sources in pairs(createdNames) do
		if not referencedNames[name] then
			report.Warn(
				SECTION,
				label,
				name,
				label .. " is created, but never referenced",
				"Created in: " .. describeSources(sources)
			)
		end
	end
end

--------------------------------------------------------------------------------
-- Action references
--------------------------------------------------------------------------------

--- An action only ever runs because a trigger or a cutscene step names it.
local function validateActionReferences(context, report)
	local referencedActionIDs = {}
	local function recordActions(actionIDs)
		if type(actionIDs) == "table" then
			for _, actionID in pairs(actionIDs) do
				referencedActionIDs[actionID] = true
			end
		end
	end
	for _, trigger in pairs(context.Triggers) do
		if type(trigger) == "table" then
			recordActions(trigger.actions)
		end
	end
	for _, cutscene in pairs(context.Cutscenes) do
		if type(cutscene) == "table" then
			for _, script in ipairs(context.PossibleValues(cutscene.script)) do
				if type(script) == "table" and type(script.steps) == "table" then
					for _, step in pairs(script.steps) do
						if type(step) == "table" then
							recordActions(step.actions)
						end
					end
				end
			end
		end
	end

	local unreferencedActionIDs = {}
	for actionID in pairs(context.Actions) do
		if type(actionID) == "string" and not referencedActionIDs[actionID] then
			unreferencedActionIDs[#unreferencedActionIDs + 1] = actionID
		end
	end

	if not table.isEmpty(unreferencedActionIDs) then
		table.sort(unreferencedActionIDs)
		report.Warn(
			SECTION,
			nil,
			nil,
			"Actions not referenced by any trigger or cutscene step: " .. table.concat(unreferencedActionIDs, ", ")
		)
	end
end

--------------------------------------------------------------------------------
-- Stage and objective references
--------------------------------------------------------------------------------

--- The objective fields that name an Event trigger, raised when the objective reaches
--- that state. sections.lua checks each names an existing trigger; here we check the
--- named trigger is an Event, and that every Event trigger has an owner to raise it.
local objectiveEventFields =
	{ "onActivated", "onCanceled", "onProgress", "onCompleted", "onFailed", "onHidden", "onShown" }

local function validateObjectiveEventReferences(context, report)
	local namedTriggerIDs = {}

	for objectiveID, objective in pairs(context.Objectives) do
		if type(objective) == "table" then
			for _, fieldName in ipairs(objectiveEventFields) do
				for _, triggerID in ipairs(context.PossibleValues(objective[fieldName])) do
					if type(triggerID) == "string" then
						namedTriggerIDs[triggerID] = true

						local trigger = context.Triggers[triggerID]
						if type(trigger) == "table" and trigger.type ~= context.ConditionTypes.Event then
							report.Error(
								SECTION,
								"Objective",
								objectiveID,
								"Objective event must name an Event trigger",
								"Field: " .. fieldName .. ", Trigger: " .. triggerID
							)
						end
					end
				end
			end
		end
	end

	for triggerID, trigger in pairs(context.Triggers) do
		if
			type(trigger) == "table"
			and trigger.type == context.ConditionTypes.Event
			and not namedTriggerIDs[triggerID]
		then
			report.Warn(SECTION, "Trigger", triggerID, "Event trigger has no owners, so it can never fire")
		end
	end
end

--------------------------------------------------------------------------------
-- Trigger prerequisite references
--------------------------------------------------------------------------------

local function validateTriggerPrerequisites(context, report)
	local difficulties = context.Enums[context.Types.Difficulty]
	local difficultyNameList = {}
	for difficultyName in pairs(difficulties) do
		difficultyNameList[#difficultyNameList + 1] = difficultyName
	end
	table.sort(difficultyNameList, function(a, b)
		return difficulties[a] < difficulties[b]
	end)

	for triggerID, trigger in pairs(context.Triggers) do
		local prerequisites = type(trigger) == "table"
			and type(trigger.settings) == "table"
			and trigger.settings.prerequisites
		if type(prerequisites) == "table" and next(prerequisites) ~= nil then
			local hasMissingPrerequisites = {}
			for _, difficultyName in ipairs(difficultyNameList) do
				local difficulty = difficulties[difficultyName]
				if context.IncludesTrigger(trigger, difficulty) then
					local includesPrerequisite = false
					for _, prerequisiteID in ipairs(prerequisites) do
						local prerequisite = context.Triggers[prerequisiteID]
						if type(prerequisite) ~= "table" or context.IncludesTrigger(prerequisite, difficulty) then
							includesPrerequisite = true
							break
						end
					end
					if not includesPrerequisite then
						hasMissingPrerequisites[#hasMissingPrerequisites + 1] = difficultyName
					end
				end
			end
			if hasMissingPrerequisites[1] ~= nil then
				report.Error(
					SECTION,
					"Trigger",
					triggerID,
					"Trigger has prerequisites, but none are loaded at these difficulties",
					"Difficulties: " .. table.concat(hasMissingPrerequisites, ", ")
				)
			end
		end
	end
end

--------------------------------------------------------------------------------
-- Map marker and line name references
--------------------------------------------------------------------------------

--- Only actions use marker, line, and effect names. Only the removing side is checked: a
--- marker, line, or effect left in place for the rest of the mission is ordinary, so one that
--- is never removed does not warn.
local function validateDrawnNameReferences(context, report, label, nameKey, addingActionType, removingActionType)
	local addedNames = {}
	local referencedNames = {}

	for actionID, action in pairs(context.Actions) do
		local parameters = parametersOf(action)
		if parameters then
			for _, name in ipairs(context.PossibleValues(parameters[nameKey])) do
				if type(name) == "string" then
					if action.type == addingActionType then
						addedNames[name] = true
					elseif action.type == removingActionType then
						recordSource(referencedNames, name, "action " .. actionID)
					end
				end
			end
		end
	end

	reportUncreatedNames(report, label, addedNames, referencedNames)
end

--------------------------------------------------------------------------------
-- Unit and feature name references
--------------------------------------------------------------------------------

--- Unit names and feature names work the same way. A loadout, either top level or in an action,
--- gives units or features a name. Other triggers and actions then refer to that name. Only the
--- wording differs between the unit names and feature names, so validateNameReferences walks
--- both, and takes a NameKind to tell it which words to use.
---@class NameKind
---@field label string								  "Unit name" or "Feature name" to use in log messages
---@field nameKey string							  the key holding the name, "unitName" or "featureName"
---@field nameType string							  the parameter type, so every parameter taking one can be found
---@field loadout table								  the mission's top level UnitLoadout or FeatureLoadout
---@field loadoutLabel string                         "UnitLoadout" or "FeatureLoadout" to use in log messages
---@field loadoutParameter string 					  the action parameter "unitLoadout" or "featureLoadout"
---@field loadoutActionType string					  SpawnUnits or CreateFeatures
---@field creatingActionTypes table<string, boolean>  the action types that can create the name. Any other
---												      action naming it is referencing it instead.

--- Every name a loadout entry gives: its own, and its passengers'.
local function collectEntryNames(nameKind, entry, source, createdNames)
	if type(entry) ~= "table" then
		return
	end
	if type(entry[nameKind.nameKey]) == "string" then
		recordSource(createdNames, entry[nameKind.nameKey], source)
	end
	for _, passenger in ipairs(type(entry.passengers) == "table" and entry.passengers or {}) do
		if type(passenger) == "table" and type(passenger[nameKind.nameKey]) == "string" then
			recordSource(createdNames, passenger[nameKind.nameKey], source)
		end
	end
end

--- A top level loadout entry creates every name it gives.
local function collectLoadoutNames(nameKind, createdNames)
	for index, entry in ipairs(nameKind.loadout) do
		collectEntryNames(nameKind, entry, nameKind.loadoutLabel .. "[" .. index .. "]", createdNames)
	end
end

--- An action can carry a loadout inline, which creates names just as a top level one does.
local function collectInlineLoadoutNames(context, nameKind, actionID, parameters, createdNames)
	for _, entries in ipairs(context.PossibleValues(parameters[nameKind.loadoutParameter])) do
		if type(entries) == "table" then
			for index, entry in ipairs(entries) do
				local source = "action " .. actionID .. " (" .. nameKind.loadoutParameter .. "[" .. index .. "])"
				collectEntryNames(nameKind, entry, source, createdNames)
			end
		end
	end
end

--- IssueOrders action can name an order's target.
local function collectOrderNames(context, nameKind, actionID, parameters, referencedNames)
	for _, orders in ipairs(context.PossibleValues(parameters.orders)) do
		if type(orders) == "table" then
			for _, order in ipairs(orders) do
				local orderParameters = type(order) == "table" and order[2]
				if type(orderParameters) == "table" and type(orderParameters[nameKind.nameKey]) == "string" then
					recordSource(
						referencedNames,
						orderParameters[nameKind.nameKey],
						"action " .. actionID .. " (orders)"
					)
				end
			end
		end
	end
end

--- The keyframe fields holding a name of this type, e.g. unitName and lookAtUnitName.
local function keyframeFieldsOfType(nameType)
	local fields = {}
	for field, fieldType in pairs(cameraKeyframeSchema.Settings) do
		if fieldType == nameType then
			fields[#fields + 1] = field
		end
	end
	table.sort(fields)
	return fields
end

--- Camera keyframes can ride along with a unit or look at one.
local function collectKeyframeNames(context, nameFields, parameterNames, actionID, parameters, referencedNames)
	local seen = {}
	for _, parameterName in ipairs(parameterNames) do
		for _, keyframes in ipairs(context.PossibleValues(parameters[parameterName])) do
			for _, keyframe in ipairs(type(keyframes) == "table" and keyframes or {}) do
				for _, field in ipairs(type(keyframe) == "table" and nameFields or {}) do
					local name = keyframe[field]
					if type(name) == "string" and not seen[name] then
						seen[name] = true
						recordSource(referencedNames, name, "action " .. actionID .. " (" .. parameterName .. ")")
					end
				end
			end
		end
	end
end

--- The unit filter fields with a name of this type.
local function getUnitFilterFieldsOfType(nameType)
	local fields = {}
	for _, field in ipairs(unitFilterFields) do
		if field.type == nameType then
			fields[#fields + 1] = field.name
		end
	end
	return fields
end

--- A condition's unit filters refer to the names they ask a unit about.
local function collectUnitFilterNames(
	context,
	nameFields,
	filterNames,
	filterListNames,
	parameters,
	source,
	referencedNames
)
	local seen = {}
	local function collect(unitFilter)
		if type(unitFilter) ~= "table" then
			return
		end
		for _, field in ipairs(nameFields) do
			local name = unitFilter[field]
			if type(name) == "string" and not seen[name] then
				seen[name] = true
				recordSource(referencedNames, name, source)
			end
		end
	end

	for _, parameterName in ipairs(filterNames or {}) do
		for _, unitFilter in ipairs(context.PossibleValues(parameters[parameterName])) do
			collect(unitFilter)
		end
	end
	for _, parameterName in ipairs(filterListNames or {}) do
		for _, unitFilters in ipairs(context.PossibleValues(parameters[parameterName])) do
			if type(unitFilters) == "table" then
				for _, unitFilter in ipairs(unitFilters) do
					collect(unitFilter)
				end
			end
		end
	end
end

--- Records every distinct name held by the entity's parameters of this kind. A trigger
--- can name several units at once, e.g. a passenger and the transport carrying it.
local function collectParameterNames(context, parameterNames, parameters, source, referencedNames)
	local seen = {}
	for _, parameterName in ipairs(parameterNames or {}) do
		for _, name in ipairs(context.PossibleValues(parameters[parameterName])) do
			if type(name) == "string" and not seen[name] then
				seen[name] = true
				recordSource(referencedNames, name, source)
			end
		end
	end
end

--- An action either creates a name or refers to one, never both.
local function collectActionNames(context, nameKind, createdNames, referencedNames)
	-- Any action taking the name as a parameter references it, unless it creates it.
	local referencingParameterNames = getParameterNamesWithType(context.ActionParameters, nameKind.nameType)
	for actionType in pairs(nameKind.creatingActionTypes) do
		referencingParameterNames[actionType] = nil
	end
	local keyframeParameterNames = getParameterNamesWithType(context.ActionParameters, context.Types.CameraKeyframes)
	local keyframeNameFields = keyframeFieldsOfType(nameKind.nameType)

	for actionID, action in pairs(context.Actions) do
		local parameters = parametersOf(action)
		if parameters then
			if action.type == nameKind.loadoutActionType then
				collectInlineLoadoutNames(context, nameKind, actionID, parameters, createdNames)
			end
			if action.type == context.ActionTypes.IssueOrders then
				collectOrderNames(context, nameKind, actionID, parameters, referencedNames)
			end
			if keyframeParameterNames[action.type] then
				collectKeyframeNames(
					context,
					keyframeNameFields,
					keyframeParameterNames[action.type],
					actionID,
					parameters,
					referencedNames
				)
			end

			if nameKind.creatingActionTypes[action.type] then
				for _, name in ipairs(context.PossibleValues(parameters[nameKind.nameKey])) do
					if type(name) == "string" then
						recordSource(createdNames, name, "action " .. actionID)
					end
				end
			else
				collectParameterNames(
					context,
					referencingParameterNames[action.type],
					parameters,
					"action " .. actionID,
					referencedNames
				)
			end
		end
	end
end

--- Triggers only ever refer to names, never create them.
local function collectTriggerNames(context, nameKind, referencedNames)
	local referencingParameterNames = getParameterNamesWithType(context.ConditionParameters, nameKind.nameType)
	local unitFilterNameFields = getUnitFilterFieldsOfType(nameKind.nameType)
	local filterNames = getParameterNamesWithType(context.ConditionParameters, context.Types.UnitFilter)
	local filterListNames = getParameterNamesWithType(context.ConditionParameters, context.Types.UnitFilters)

	for triggerID, trigger in pairs(context.Triggers) do
		local parameters = parametersOf(trigger)
		if parameters then
			collectParameterNames(
				context,
				referencingParameterNames[trigger.type],
				parameters,
				"trigger " .. triggerID,
				referencedNames
			)
			collectUnitFilterNames(
				context,
				unitFilterNameFields,
				filterNames[trigger.type],
				filterListNames[trigger.type],
				parameters,
				"trigger " .. triggerID,
				referencedNames
			)
		end
	end
end

--- An objective's condition is inline, and refers to names as any trigger does.
local function collectObjectiveTriggerNames(context, nameKind, referencedNames)
	local referencingParameterNames = getParameterNamesWithType(context.ConditionParameters, nameKind.nameType)
	local unitFilterNameFields = getUnitFilterFieldsOfType(nameKind.nameType)
	local filterNames = getParameterNamesWithType(context.ConditionParameters, context.Types.UnitFilter)
	local filterListNames = getParameterNamesWithType(context.ConditionParameters, context.Types.UnitFilters)

	for objectiveID, objective in pairs(context.Objectives) do
		local parameters = parametersOf(objective)
		if parameters then
			collectParameterNames(
				context,
				referencingParameterNames[objective.type],
				parameters,
				"objective " .. objectiveID .. " (condition)",
				referencedNames
			)
			collectUnitFilterNames(
				context,
				unitFilterNameFields,
				filterNames[objective.type],
				filterListNames[objective.type],
				parameters,
				"objective " .. objectiveID .. " (condition)",
				referencedNames
			)
		end
	end
end

--- For both unit and feature names
---@param nameKind NameKind
local function validateNameReferences(context, report, nameKind)
	local createdNames = {}
	local referencedNames = {}

	collectLoadoutNames(nameKind, createdNames)
	collectActionNames(context, nameKind, createdNames, referencedNames)
	collectTriggerNames(context, nameKind, referencedNames)
	collectObjectiveTriggerNames(context, nameKind, referencedNames)

	reportUncreatedNames(report, nameKind.label, createdNames, referencedNames)
	reportUnreferencedNames(report, nameKind.label, createdNames, referencedNames)
end

--------------------------------------------------------------------------------
-- Countdown ID and squad, region, base plan and reveal name references
--------------------------------------------------------------------------------

--- For a name that some actions create and others refer to. A created name need not be referred
--- to, so only a reference to a name that nothing creates warns.
local function validateCreatedNameReferences(context, report, label, parameterName, parameterType, creatingActionTypes)
	local createdNames = {}
	local referencedNames = {}

	-- The creating actions take the name too, but they create rather than refer to one.
	local referencingActionTypes = getTypesWithParameterType(context.ActionParameters, parameterType)
	for creatingActionType in pairs(creatingActionTypes) do
		referencingActionTypes[creatingActionType] = nil
	end

	local function namesOf(parameters)
		local names = {}
		for _, name in ipairs(context.PossibleValues(parameters and parameters[parameterName])) do
			if type(name) == "string" then
				names[#names + 1] = name
			end
		end
		return names
	end

	for actionID, action in pairs(context.Actions) do
		for _, name in ipairs(namesOf(parametersOf(action))) do
			if creatingActionTypes[action.type] then
				createdNames[name] = true
			elseif referencingActionTypes[action.type] then
				recordSource(referencedNames, name, "action " .. actionID)
			end
		end
	end

	local referencingConditionTypes = getTypesWithParameterType(context.ConditionParameters, parameterType)
	for triggerID, trigger in pairs(context.Triggers) do
		if referencingConditionTypes[type(trigger) == "table" and trigger.type] then
			for _, name in ipairs(namesOf(parametersOf(trigger))) do
				recordSource(referencedNames, name, "trigger " .. triggerID)
			end
		end
	end

	-- An objective's condition is inline, and refers to a name as any trigger does.
	for objectiveID, objective in pairs(context.Objectives) do
		for _, name in ipairs(namesOf(parametersOf(objective))) do
			recordSource(referencedNames, name, "objective " .. objectiveID .. " (condition)")
		end
	end

	reportUncreatedNames(report, label, createdNames, referencedNames)
end

--------------------------------------------------------------------------------
-- Area name references
--------------------------------------------------------------------------------

--- AddArea adds an area under its areaName. Every other area name parameter refers to one,
--- and so does an area parameter given a name in place of a shape.
local function validateAreaNameReferences(context, report)
	local addedNames = {}
	local referencedNames = {}

	local actionAreaNameParameters = getParameterNamesWithType(context.ActionParameters, context.Types.AreaName)
	actionAreaNameParameters[context.ActionTypes.AddArea] = nil
	local actionAreaParameters = getParameterNamesWithType(context.ActionParameters, context.Types.Area)
	local triggerAreaNameParameters = getParameterNamesWithType(context.ConditionParameters, context.Types.AreaName)
	local triggerAreaParameters = getParameterNamesWithType(context.ConditionParameters, context.Types.Area)

	local function collectTriggerReferences(trigger, source)
		local parameters = parametersOf(trigger)
		if parameters then
			collectParameterNames(context, triggerAreaNameParameters[trigger.type], parameters, source, referencedNames)
			collectParameterNames(context, triggerAreaParameters[trigger.type], parameters, source, referencedNames)
		end
	end

	for actionID, action in pairs(context.Actions) do
		local parameters = parametersOf(action)
		if parameters then
			local source = "action " .. actionID
			if action.type == context.ActionTypes.AddArea then
				collectParameterNames(context, { "areaName" }, parameters, source, addedNames)
			end
			collectParameterNames(context, actionAreaNameParameters[action.type], parameters, source, referencedNames)
			collectParameterNames(context, actionAreaParameters[action.type], parameters, source, referencedNames)
		end
	end

	for triggerID, trigger in pairs(context.Triggers) do
		collectTriggerReferences(trigger, "trigger " .. triggerID)
	end
	for objectiveID, objective in pairs(context.Objectives) do
		if type(objective) == "table" then
			collectTriggerReferences(objective, "objective " .. objectiveID .. " (condition)")
		end
	end

	reportUncreatedNames(report, "Area name", addedNames, referencedNames)
end

--------------------------------------------------------------------------------
-- Cutscene ID references
--------------------------------------------------------------------------------

--- Unlike the names above, a cutscene is defined up front, so starting one that is not
--- defined would fail at runtime.
local function validateCutsceneIDReferences(context, report)
	local referencedIDs = {}

	local function recordCutsceneIDs(parameters, source)
		for _, cutsceneID in ipairs(context.PossibleValues(parameters and parameters.cutsceneID)) do
			if type(cutsceneID) == "string" then
				recordSource(referencedIDs, cutsceneID, source)
			end
		end
	end

	local referencingActionTypes = getTypesWithParameterType(context.ActionParameters, context.Types.CutsceneID)
	for actionID, action in pairs(context.Actions) do
		if referencingActionTypes[type(action) == "table" and action.type] then
			recordCutsceneIDs(parametersOf(action), "action " .. actionID)
		end
	end

	local referencingConditionTypes = getTypesWithParameterType(context.ConditionParameters, context.Types.CutsceneID)
	for triggerID, trigger in pairs(context.Triggers) do
		if referencingConditionTypes[type(trigger) == "table" and trigger.type] then
			recordCutsceneIDs(parametersOf(trigger), "trigger " .. triggerID)
		end
	end
	for objectiveID, objective in pairs(context.Objectives) do
		if referencingConditionTypes[type(objective) == "table" and objective.type] then
			recordCutsceneIDs(parametersOf(objective), "objective " .. objectiveID .. " (condition)")
		end
	end

	for cutsceneID, sources in pairs(referencedIDs) do
		if context.Cutscenes[cutsceneID] == nil then
			report.Error(
				SECTION,
				"Cutscene",
				cutsceneID,
				"Cutscene is referenced, but not defined in Cutscenes",
				"Referenced in: " .. describeSources(sources)
			)
		end
	end
	for cutsceneID in pairs(context.Cutscenes) do
		if referencedIDs[cutsceneID] == nil then
			report.Warn(SECTION, "Cutscene", cutsceneID, "Cutscene is defined, but never referenced")
		end
	end
end

--- A script counts its time up to its duration, and a video does not count at all.
local function validateCutsceneTimes(context, report)
	local function longestDuration(cutscene)
		local longest = -1
		for _, script in ipairs(context.PossibleValues(cutscene.script)) do
			if type(script) == "table" and type(script.duration) == "number" then
				longest = math.max(longest, script.duration)
			end
		end
		return longest
	end

	local function checkCondition(condition, label, id)
		local parameters = parametersOf(condition)
		if not parameters or condition.type ~= context.ConditionTypes.CutsceneReached then
			return
		end
		for _, cutsceneID in ipairs(context.PossibleValues(parameters.cutsceneID)) do
			local cutscene = context.Cutscenes[cutsceneID]
			for _, timeElapsed in ipairs(context.PossibleValues(parameters.timeElapsed)) do
				if
					type(cutscene) == "table"
					and type(timeElapsed) == "number"
					and timeElapsed > longestDuration(cutscene)
				then
					report.Warn(
						SECTION,
						label,
						id,
						"Cutscene '" .. cutsceneID .. "' never reaches " .. timeElapsed .. " s"
					)
				end
			end
		end
	end

	for triggerID, trigger in pairs(context.Triggers) do
		checkCondition(trigger, "Trigger", triggerID)
	end
	for objectiveID, objective in pairs(context.Objectives) do
		checkCondition(objective, "Objective", objectiveID)
	end
end

--------------------------------------------------------------------------------
-- Variable references
--------------------------------------------------------------------------------

local function validateVariableReferences(context, report)
	local referencedKeys = {}

	local function recordKeys(values, source, skippedField)
		for name, value in pairs(type(values) == "table" and values or {}) do
			if name ~= skippedField then
				context.CallOnVariableKeys(value, function(key)
					if type(key) == "string" then
						recordSource(referencedKeys, key, source .. " (" .. tostring(name) .. ")")
					end
				end)
			end
		end
	end

	for triggerID, trigger in pairs(context.Triggers) do
		recordKeys(parametersOf(trigger), "trigger " .. triggerID)
		if type(trigger) == "table" then
			recordKeys(
				{ count = trigger.count, atLeast = trigger.atLeast, atMost = trigger.atMost },
				"trigger " .. triggerID
			)
		end
	end
	for actionID, action in pairs(context.Actions) do
		recordKeys(parametersOf(action), "action " .. actionID)
	end
	for objectiveID, objective in pairs(context.Objectives) do
		if type(objective) == "table" then
			recordKeys(objective, "objective " .. objectiveID, "parameters")
			recordKeys(parametersOf(objective), "objective " .. objectiveID .. " condition")
		end
	end

	for key, sources in pairs(referencedKeys) do
		if context.Variables[key] == nil then
			report.Error(
				SECTION,
				"Variable",
				key,
				"Variable is not declared",
				"Referenced in: " .. describeSources(sources)
			)
		end
	end
end

local function validateThresholdVariableReferences(context, report)
	local actionTypes = context.ActionTypes
	local writtenKeys = {}
	for _, action in pairs(context.Actions) do
		local parameters = parametersOf(action)
		if parameters and (action.type == actionTypes.WriteVariable or action.type == actionTypes.AddToVariable) then
			for _, key in ipairs(context.PossibleValues(parameters.key)) do
				writtenKeys[key] = true
			end
		end
	end
	if next(writtenKeys) == nil then
		return
	end

	local function checkThresholdField(value, fieldName, label, id)
		context.CallOnVariableKeys(value, function(key)
			if writtenKeys[key] then
				report.Error(
					SECTION,
					label,
					id,
					"Threshold reads variable '" .. tostring(key) .. "', which the mission writes",
					"Field: " .. fieldName
				)
			end
		end)
	end

	local function checkThresholds(condition, label, id)
		if type(condition) == "table" then
			for _, fieldName in ipairs(thresholdFields) do
				checkThresholdField(condition[fieldName], fieldName, label, id)
			end
		end
	end

	for triggerID, trigger in pairs(context.Triggers) do
		checkThresholds(trigger, "Trigger", triggerID)
	end
	for objectiveID, objective in pairs(context.Objectives) do
		checkThresholds(objective, "Objective", objectiveID)
	end
end

--------------------------------------------------------------------------------

local function validate(context, report)
	local actionTypes = context.ActionTypes
	local Types = context.Types

	validateActionReferences(context, report)
	validateObjectiveEventReferences(context, report)
	validateTriggerPrerequisites(context, report)
	validateDrawnNameReferences(
		context,
		report,
		"Marker name",
		"markerName",
		actionTypes.AddMapMarker,
		actionTypes.RemoveMapMarker
	)
	validateDrawnNameReferences(context, report, "Line name", "lineName", actionTypes.DrawLines, actionTypes.RemoveLine)
	validateDrawnNameReferences(
		context,
		report,
		"Effect name",
		"effectName",
		actionTypes.ApplyStatusEffect,
		actionTypes.ClearStatusEffect
	)

	validateNameReferences(context, report, {
		label = "Unit name",
		nameKey = "unitName",
		nameType = Types.UnitName,
		loadout = context.UnitLoadout,
		loadoutLabel = "UnitLoadout",
		loadoutParameter = "unitLoadout",
		loadoutActionType = actionTypes.SpawnUnits,
		creatingActionTypes = {
			[actionTypes.SpawnUnits] = true,
			[actionTypes.NameUnits] = true,
			[actionTypes.SpawnSquad] = true,
		},
	})

	validateNameReferences(context, report, {
		label = "Feature name",
		nameKey = "featureName",
		nameType = Types.FeatureName,
		loadout = context.FeatureLoadout,
		loadoutLabel = "FeatureLoadout",
		loadoutParameter = "featureLoadout",
		loadoutActionType = actionTypes.CreateFeatures,
		creatingActionTypes = { [actionTypes.CreateFeatures] = true },
	})

	validateAreaNameReferences(context, report)
	validateCreatedNameReferences(
		context,
		report,
		"Countdown",
		"countdownID",
		Types.CountdownID,
		{ [actionTypes.AddCountdown] = true }
	)
	validateCreatedNameReferences(context, report, "Squad name", "squadName", Types.SquadName, {
		[actionTypes.DefineSquad] = true,
		[actionTypes.AssembleSquad] = true,
		[actionTypes.SpawnSquad] = true,
	})
	validateCreatedNameReferences(
		context,
		report,
		"Region name",
		"regionName",
		Types.RegionName,
		{ [actionTypes.DefineAiRegion] = true }
	)
	validateCreatedNameReferences(
		context,
		report,
		"Base plan name",
		"basePlanName",
		Types.BasePlanName,
		{ [actionTypes.AddToBasePlan] = true }
	)
	validateCreatedNameReferences(
		context,
		report,
		"Reveal name",
		"revealName",
		Types.RevealName,
		{ [actionTypes.RevealLocation] = true }
	)
	validateCutsceneIDReferences(context, report)
	validateCutsceneTimes(context, report)
	validateVariableReferences(context, report)
	validateThresholdVariableReferences(context, report)
end

return {
	Validate = validate,
}
