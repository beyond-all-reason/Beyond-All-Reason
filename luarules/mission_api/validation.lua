---
--- Mission API validation entrypoint.
--- Validates raw mission data, returning the collected messages, ordered.
--- LogResult writes the messages.
---

local validationReport = VFS.Include("luarules/mission_api/validation/report.lua")
local createReport = validationReport.Create
local sections = validationReport.Sections
local createParameterValidators =
	VFS.Include("luarules/mission_api/validation/parameter_validators.lua").CreateParameterValidators
local sectionsValidation = VFS.Include("luarules/mission_api/validation/sections.lua")
local referencesValidation = VFS.Include("luarules/mission_api/validation/references.lua")

--- Mission tables are normalised here so no validator has to handle a missing or
--- misdeclared one. A wrong type is reported once, in the section it belongs to.
local function missionTable(value, fieldName, section, report)
	if value == nil then
		return {}
	end
	if type(value) ~= "table" then
		report.Error(section, nil, nil, fieldName .. " must be a table, got " .. type(value))
		return {}
	end
	return value
end

--- Read-only view of the raw mission data and the loaded definitions.
--- Definitions are read when validation runs, not when this file is included, so that
--- including it does not depend on how far GG["MissionAPI"] has been populated.
--- @param mission table raw mission table, exactly as returned by the mission file
local function createValidationContext(mission, report)
	local missionAPI = GG["MissionAPI"]
	local parameterTypes = missionAPI.Modules.ParameterTypes
	local difficulty = missionAPI.Modules.Difficulty
	local variables = missionAPI.Modules.Variables
	local conditionDefinitions = missionAPI.ConditionDefinitions
	local actionDefinitions = missionAPI.ActionDefinitions

	return {
		-- Raw mission data:
		InitialStage = mission.InitialStage,
		Stages = missionTable(mission.Stages, "Stages", sections.Stages, report),
		Objectives = missionTable(mission.Objectives, "Objectives", sections.Objectives, report),
		Triggers = missionTable(mission.Triggers, "Triggers", sections.Triggers, report),
		Actions = missionTable(mission.Actions, "Actions", sections.Actions, report),
		UnitLoadout = missionTable(mission.UnitLoadout, "UnitLoadout", sections.Loadouts, report),
		FeatureLoadout = missionTable(mission.FeatureLoadout, "FeatureLoadout", sections.Loadouts, report),
		Cutscenes = missionTable(mission.Cutscenes, "Cutscenes", sections.Cutscenes, report),
		DeclaredVariables = missionTable(mission.Variables, "Variables", sections.Variables, report),
		DeclaredPersistentVariables = missionTable(
			mission.PersistentVariables,
			"PersistentVariables",
			sections.Variables,
			report
		),

		-- Game setup:
		Teams = missionAPI.Teams or {},
		Alliances = missionAPI.Alliances or {},
		DummyTeams = missionAPI.DummyTeams or {},
		SavedVariables = missionAPI.SavedVariables or {},
		GameSetupErrors = missionAPI.GameSetupErrors or {},

		-- Parameter types:
		Types = parameterTypes.Types,
		Enums = parameterTypes.Enums,
		EnumSets = parameterTypes.EnumSets,

		-- Difficulties, since any parameter may hold one value per difficulty:
		IsDifficultiesTable = difficulty.IsDifficultiesTable,
		IncludesTrigger = difficulty.IncludesTrigger,
		-- Variables are resolved first, to their values at the start of the mission.
		PossibleValues = function(value)
			if variables.HasVariableReference(value) then
				value = variables.ResolveValue(value)
			end
			return difficulty.PossibleValues(value)
		end,

		-- Variables, since most parameters may read their value from one:
		Variables = missionAPI.Variables or {},
		IsVariableReference = variables.IsVariableReference,
		HasVariableReference = variables.HasVariableReference,
		CallOnVariableKeys = variables.CallOnVariableKeys,
		HasUndeclaredVariable = variables.HasUndeclaredVariable,
		ResolveValue = variables.ResolveValue,

		-- Condition definitions:
		ConditionTypes = conditionDefinitions.Types,
		ConditionParameters = conditionDefinitions.Parameters,
		ConditionKinds = conditionDefinitions.Kinds,

		-- Action definitions:
		ActionTypes = actionDefinitions.Types,
		ActionParameters = actionDefinitions.Parameters,
	}
end

local function runValidation(mission, report)
	local context = createValidationContext(mission, report)
	local parameterValidators = createParameterValidators(context)

	for _, message in ipairs(context.GameSetupErrors) do
		report.Error(sections.GameSetup, nil, nil, message)
	end
	sectionsValidation.Validate(context, report, parameterValidators)
	referencesValidation.Validate(context, report)
end

--- @param mission table raw mission table, exactly as returned by the mission file
--- @return table result { ok = boolean, errors = string[], warnings = string[] }
local function validateMission(mission)
	local report = createReport()

	local succeeded, err = pcall(runValidation, mission, report)

	local result = report.GetResult()
	if not succeeded then
		-- Validation is incomplete after an internal error, so the mission cannot be trusted.
		result.ok = false
		result.errors[#result.errors + 1] = "Validation failed unexpectedly: " .. tostring(err)
	end

	return result
end

return {
	ValidateMission = validateMission,
	LogResult = validationReport.Log,
}
