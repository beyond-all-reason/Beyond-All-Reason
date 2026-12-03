---
--- Mission variables, and the parameters that read them.
---
--- Parameters and fields in mission scripts can receive values like { variable = <key> }.
--- References resolve in-place after difficulties do and before any other parameter changes.
--- Action and trigger paramters then re-resolve whenever their variables are written into,
--- so trigger and action code receive plain values. Objective fields and condition thresholds
--- (count, atLeast, atMost) populate only at init.
---

local objectivesLoader = VFS.Include("luarules/mission_api/objectives_loader.lua")

local referencingParameters = {} ---@type table<string, { parameters:table, name:string, type:string, raw:any }?>
local processParameterValue ---@type (fun(parameterType:string, value:any):any)?
local onVariableWritten

local function isVariableReference(value)
	return type(value) == "table" and value.variable ~= nil
end

local function hasVariableReference(value)
	if type(value) ~= "table" then
		return false
	elseif isVariableReference(value) then
		return true
	end
	for _, nested in pairs(value) do
		if hasVariableReference(nested) then
			return true
		end
	end
	return false
end

local function callOnVariableKeys(value, func)
	if isVariableReference(value) then
		func(value.variable)
	elseif type(value) == "table" then
		for _, nested in pairs(value) do
			callOnVariableKeys(nested, func)
		end
	end
end

local function resolveValue(value)
	if isVariableReference(value) then
		local variableValue = GG["MissionAPI"].Variables[value.variable]
		return type(variableValue) == "table" and table.copy(variableValue) or variableValue
	elseif type(value) ~= "table" then
		return value
	end
	local resolved = {}
	for key, nested in pairs(value) do
		resolved[key] = resolveValue(nested)
	end
	return resolved
end

local function hasUndeclaredVariable(value)
	if isVariableReference(value) then
		return GG["MissionAPI"].Variables[value.variable] == nil
	elseif type(value) ~= "table" then
		return false
	end
	for _, nested in pairs(value) do
		if hasUndeclaredVariable(nested) then
			return true
		end
	end
	return false
end

local function registerParameters(parameters, schema, registered)
	if parameters == nil or registered[parameters] then
		return
	end
	registered[parameters] = true

	for _, parameter in ipairs(schema or {}) do
		local value = parameters[parameter.name]
		if hasVariableReference(value) then
			local reference = {
				parameters = parameters,
				name = parameter.name,
				type = parameter.type,
				raw = value,
			}
			callOnVariableKeys(value, function(key)
				local references = table.ensureTable(referencingParameters, key)
				if references[#references] ~= reference then
					references[#references + 1] = reference
				end
			end)
			parameters[parameter.name] = resolveValue(value)
		end
	end
end

--- Objective fields and condition thresholds resolve once, when the mission starts.
--- objectives_loader built each objective's condition record before variables were
--- known, so the resolved threshold is copied onto it here.
local function resolveObjectiveFields(objectives, triggers)
	for objectiveID, objective in pairs(objectives) do
		for fieldName, value in pairs(objective) do
			if fieldName ~= "parameters" and hasVariableReference(value) then
				objective[fieldName] = resolveValue(value)
			end
		end
		objectivesLoader.ApplyThresholds(objectiveID, objective, triggers)
	end
end

local function resolveTriggerThresholds(triggers)
	for _, trigger in pairs(triggers) do
		for _, condition in ipairs(trigger.conditions) do
			for _, fieldName in ipairs(objectivesLoader.ThresholdFields) do
				if hasVariableReference(condition[fieldName]) then
					condition[fieldName] = resolveValue(condition[fieldName])
				end
			end
		end
	end
end

--- Resolves every reference in validated triggers, actions, and objectives, after difficulties.
--- processValue(parameterType, value) is rerun on each write within parameter_processing.
local function resolveReferences(triggers, actions, objectives, processValue)
	processParameterValue = processValue

	local registered = {}
	local conditionSchema = GG["MissionAPI"].ConditionDefinitions.Parameters
	for _, trigger in pairs(triggers) do
		for _, condition in ipairs(trigger.conditions) do
			registerParameters(condition.parameters, conditionSchema[condition.type], registered)
		end
	end
	local actionSchema = GG["MissionAPI"].ActionDefinitions.Parameters
	for _, action in pairs(actions) do
		registerParameters(action.parameters, actionSchema[action.type], registered)
	end
	for _, objective in pairs(objectives) do
		registerParameters(objective.parameters, conditionSchema[objective.type], registered)
	end

	resolveTriggerThresholds(triggers)
	resolveObjectiveFields(objectives, triggers)
end

--- Variables start at their declared values. Persistent variables start at the saved value instead,
--- when the save has one of the declared value's type.
local function getStartingValues(declared, declaredPersistent, saved)
	local values = {}
	for key, value in pairs(type(declared) == "table" and declared or {}) do
		values[key] = type(value) == "table" and table.copy(value) or value
	end
	for key, value in pairs(type(declaredPersistent) == "table" and declaredPersistent or {}) do
		local savedValue = saved[key]
		if savedValue ~= nil and type(savedValue) == type(value) then
			value = savedValue
		end
		values[key] = type(value) == "table" and table.copy(value) or value
	end
	return values
end

--- @return table<string, true>
local function getPersistentKeys(declaredPersistent)
	local persistentKeys = {}
	for key in pairs(type(declaredPersistent) == "table" and declaredPersistent or {}) do
		persistentKeys[key] = true
	end
	return persistentKeys
end

local function getVariable(key)
	return GG["MissionAPI"].Variables[key]
end

--- Write to the variable and rebuild action and trigger parameters that reference it.
---
--- A nil write works as though the mission omitted it. Optional parameters stop applying.
--- Required ones are passed as nil, which validation already warned about at load-time.
local function setVariable(key, value)
	GG["MissionAPI"].Variables[key] = value

	for _, reference in ipairs(referencingParameters[key] or {}) do
		local resolved = resolveValue(reference.raw)
		if resolved ~= nil and processParameterValue then
			resolved = processParameterValue(reference.type, resolved)
		end
		reference.parameters[reference.name] = resolved
	end

	if onVariableWritten then
		onVariableWritten(key)
	end
end

--- Calls onVariableWritten(key) after each write.
local function variableWritten(callback)
	onVariableWritten = callback
end

return {
	IsVariableReference = isVariableReference,
	HasVariableReference = hasVariableReference,
	CallOnVariableKeys = callOnVariableKeys,
	HasUndeclaredVariable = hasUndeclaredVariable,
	ResolveValue = resolveValue,
	ResolveReferences = resolveReferences,
	GetStartingValues = getStartingValues,
	GetPersistentKeys = getPersistentKeys,
	Get = getVariable,
	Set = setVariable,
	VariableWritten = variableWritten,
}
