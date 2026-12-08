---
--- Difficulty-dependent parameter values for Mission API triggers, actions, and objectives.
---
--- Any parameter may be authored as { difficulties = { <difficultyName> = <value>, ... } }
--- instead of a plain value. Resolution replaces with the value for the current difficulty,
--- else the highest-ranked entry below the current rank, else the lowest-ranked entry.
---

local difficulties = GG["MissionAPI"].Modules.ParameterTypes.Enums.Difficulty
local parameterTypes = GG["MissionAPI"].Modules.ParameterTypes.Types
local objectivesLoader = VFS.Include("luarules/mission_api/objectives_loader.lua")
local objectiveFields = VFS.Include("luarules/mission_api/objectives_schema.lua").Settings

--- Whether a trigger would be included in the final mission script at a given difficulty level.
local function includesTrigger(trigger, difficulty)
	local difficultyNames = type(trigger.settings) == "table" and trigger.settings.difficulties
	if type(difficultyNames) ~= "table" or next(difficultyNames) == nil then
		return true
	end
	for _, name in ipairs(difficultyNames) do
		if difficulties[name] == difficulty then
			return true
		end
	end
	return false
end

local function isDifficultiesTable(value)
	return type(value) == "table" and value.difficulties ~= nil
end

--- Every value a parameter can take, across all difficulties. Validation checks them all,
--- since the difficulty is only known once the mission runs.
local function possibleValues(value)
	if not isDifficultiesTable(value) then
		return { value }
	end

	local values = {}
	if type(value.difficulties) == "table" then
		for _, difficultyValue in pairs(value.difficulties) do
			values[#values + 1] = difficultyValue
		end
	end
	return values
end

--- Only called on validated missions, so every name in value.difficulties is a difficulty.
local function resolve(value)
	local currentDifficulty = GG["MissionAPI"].Difficulty

	local chosenDifficulty, chosenValue, lowestDifficulty, lowestValue
	for difficultyName, difficultyValue in pairs(value.difficulties) do
		local difficulty = difficulties[difficultyName]
		if difficulty == currentDifficulty then
			return difficultyValue
		end

		if lowestDifficulty == nil or difficulty < lowestDifficulty then
			lowestDifficulty, lowestValue = difficulty, difficultyValue
		end
		if difficulty < currentDifficulty and (chosenDifficulty == nil or difficulty > chosenDifficulty) then
			chosenDifficulty, chosenValue = difficulty, difficultyValue
		end
	end

	if chosenDifficulty ~= nil then
		return chosenValue
	end
	return lowestValue
end

local function resolveParameters(parameters)
	if parameters == nil then -- e.g. Event triggers declare no parameters
		return
	end
	for name, value in pairs(parameters) do
		if isDifficultiesTable(value) then
			parameters[name] = resolve(value)
		end
	end
end

local thresholdFields = { "count", "atLeast", "atMost" }

local function resolveThresholds(condition)
	for _, fieldName in ipairs(thresholdFields) do
		if isDifficultiesTable(condition[fieldName]) then
			condition[fieldName] = resolve(condition[fieldName])
		end
	end
end

--- Resolve trigger parameters and remove any triggers excluded by the mission difficulty.
local function resolveTriggers(triggers)
	local difficulty = GG["MissionAPI"].Difficulty
	for triggerID, trigger in pairs(triggers) do
		if not includesTrigger(trigger, difficulty) then
			triggers[triggerID] = nil
		end
	end

	for _, trigger in pairs(triggers) do
		for _, condition in ipairs(trigger.conditions) do
			resolveParameters(condition.parameters)
			resolveThresholds(condition)
		end

		local prerequisites = trigger.settings.prerequisites
		for i = #prerequisites, 1, -1 do
			if triggers[prerequisites[i]] == nil then
				table.remove(prerequisites, i)
			end
		end
	end
end

local function resolveActions(actions)
	for _, action in pairs(actions) do
		resolveParameters(action.parameters)
	end
end

local function resolveCutscenes(cutscenes)
	for _, cutscene in pairs(cutscenes) do
		resolveParameters(cutscene)
	end
end

--- Resolve objective fields and the parameters of their inline condition in place, and remove
--- the event triggers that were excluded by the mission difficulty.
--- objectives_loader built each objective's trigger before the difficulty was known, so
--- the resolved threshold is copied onto it here.
local function resolveObjectives(objectives)
	local triggers = GG["MissionAPI"].Triggers
	for objectiveID, objective in pairs(objectives) do
		for fieldName, value in pairs(objective) do
			if fieldName ~= "parameters" and isDifficultiesTable(value) then
				objective[fieldName] = resolve(value)
			end
		end
		for fieldName, fieldType in pairs(objectiveFields) do
			if fieldType == parameterTypes.TriggerID and triggers[objective[fieldName]] == nil then
				objective[fieldName] = nil
			end
		end
		resolveParameters(objective.parameters)
		objectivesLoader.ApplyThresholds(objectiveID, objective, triggers)
	end
end

---@param name string?
---@return integer
local function fromName(name)
	if name ~= nil and difficulties[name] ~= nil then
		return difficulties[name]
	end
	if name ~= nil then
		Spring.Log("difficulty.lua", LOG.ERROR, "[Mission API] Unknown difficulty: " .. tostring(name))
	end

	return table.reduce(difficulties, function(lowest, difficulty)
		return math.min(lowest, difficulty)
	end, math.huge)
end

return {
	FromName = fromName,
	IncludesTrigger = includesTrigger,
	IsDifficultiesTable = isDifficultiesTable,
	PossibleValues = possibleValues,
	ResolveTriggers = resolveTriggers,
	ResolveActions = resolveActions,
	ResolveObjectives = resolveObjectives,
	ResolveCutscenes = resolveCutscenes,
}
