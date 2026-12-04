local CONDITIONS_DIR = "luarules/mission_api/conditions/"
local CONDITION_FILES_PATTERN = "*.lua"
local VALID_KINDS = table.invert(VFS.Include("luarules/mission_api/condition_kinds.lua"))

-- Every condition declares a `kind` from ConditionKinds (condition_kinds.lua).
-- Statistics conditions (TotalUnits*, UnitsOwned) declare no callins; their
-- evaluation is centralised in api_missions_triggers.lua (shared bookkeeping).
local function loadConditionDefinitions()

	local conditionFiles = VFS.DirList(CONDITIONS_DIR, CONDITION_FILES_PATTERN)

	local types = {}
	local kinds = {}
	local parameters = {}
	local callins = {}

	for typeID, filePath in ipairs(conditionFiles) do
		local conditionDefinition = VFS.Include(filePath)
		local conditionType = conditionDefinition.type
		local kind = conditionDefinition.kind

		if not VALID_KINDS[kind] then
			Spring.Log(
				"conditions_loader",
				LOG.ERROR,
				"[Mission API] Condition '"
					.. tostring(conditionType)
					.. "' has invalid kind: "
					.. tostring(kind)
					.. ". Must be 'event' or 'metric'."
			)
		end

		types[conditionType] = typeID
		kinds[typeID] = kind
		parameters[typeID] = conditionDefinition.parameters or {}

		for callinName, handler in pairs(conditionDefinition.callins or {}) do
			callins[callinName] = callins[callinName] or {}
			callins[callinName][typeID] = handler
		end
	end

	-- Shared trigger settings schema (global, not per-trigger).
	local settings = VFS.Include("luarules/mission_api/triggers_schema.lua").Settings

	return {
		Types = types,
		Kinds = kinds,
		Settings = settings,
		Parameters = parameters,
		Callins = callins,
	}
end

local function getRawConditions(rawTrigger)
	if rawTrigger.conditions ~= nil then
		return rawTrigger.conditions
	end
	return { rawTrigger }
end

local function copyValue(value)
	if type(value) == "table" then
		return table.copy(value)
	end
	return value
end

local function processRawTriggers(rawTriggers)
	local triggers = {}

	for triggerID, rawTrigger in pairs(rawTriggers) do
		local settings = copyValue(rawTrigger.settings) or {}
		settings.prerequisites = settings.prerequisites or {}
		settings.repeating = settings.repeating or false
		settings.difficulties = settings.difficulties or nil
		settings.coop = settings.coop or false
		settings.active = settings.active == nil and true or settings.active
		settings.stages = settings.stages or {}

		local trigger = {
			conditions = {},
			settings = settings,
			actions = copyValue(rawTrigger.actions),
			onActivate = rawTrigger.onActivate,
			onProgress = rawTrigger.onProgress,
			triggered = false,
			repeatCount = 0,
			isCompound = rawTrigger.conditions ~= nil,
			armed = true,
		}
		for index, rawCondition in ipairs(getRawConditions(rawTrigger)) do
			trigger.conditions[index] = {
				trigger = trigger,
				type = rawCondition.type,
				parameters = copyValue(rawCondition.parameters),
				count = copyValue(rawCondition.count),
				atLeast = copyValue(rawCondition.atLeast),
				atMost = copyValue(rawCondition.atMost),
				-- Threshold bookkeeping:
				-- - `occurrences` tallies event conditions towards their `count`
				-- - `satisfied` is whether a compound trigger's condition is met
				occurrences = 0,
				satisfied = false,
			}
		end

		triggers[triggerID] = trigger
	end

	return triggers
end

--- Groups conditions by type once at load, so per-frame call-in dispatch does not
--- have to scan every condition for every type registered on that call-in.
local function indexConditionsByType(triggers)
	local byType = {}

	for _, trigger in pairs(triggers) do
		for _, condition in ipairs(trigger.conditions) do
			local ofType = byType[condition.type]
			if not ofType then
				ofType = {}
				byType[condition.type] = ofType
			end
			ofType[#ofType + 1] = condition
		end
	end

	return byType
end

return {
	LoadConditionDefinitions = loadConditionDefinitions,
	GetRawConditions = getRawConditions,
	IndexConditionsByType = indexConditionsByType,
	ProcessRawTriggers = processRawTriggers,
}
