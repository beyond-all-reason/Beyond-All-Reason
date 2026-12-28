---
--- Tests whether a trigger's prerequisites activated or will activate in the same round.
--- One event activates at most one trigger in a chain of unmet prerequisites.
--- Metrics are exempt, because they use a net value instead of an event.
---

local ConditionKinds = VFS.Include("luarules/mission_api/condition_kinds.lua")
local scheduler = GG["MissionAPI"].Modules.Scheduler

local MAX_TESTED_EVENT_SETS = 1000

local triggers ---@type table<string, table>
local conditionKinds ---@type table<string, string>
local isTriggerActiveInStage ---@type fun(trigger: table): boolean
local isMetricSatisfied ---@type fun(condition: table): boolean
local isOccurrenceRetried ---@type fun(condition: table, occurrence: table): boolean
local canEventsMeetPrerequisites ---@type fun(trigger: table, matching: EventMatching): boolean

local function init(dependencies)
	triggers = dependencies.triggers
	conditionKinds = dependencies.conditionKinds
	isTriggerActiveInStage = dependencies.isTriggerActiveInStage
	isMetricSatisfied = dependencies.isMetricSatisfied
	isOccurrenceRetried = dependencies.isOccurrenceRetried
end

local function isMetric(trigger)
	return conditionKinds[trigger.condition.type] == ConditionKinds.Metric
end

local function getUnmetPrerequisites(trigger)
	local unmetPrerequisites = {}
	for _, prerequisiteTriggerID in pairs(trigger.settings.prerequisites) do
		local prerequisite = triggers[prerequisiteTriggerID]
		if not prerequisite.triggered then
			unmetPrerequisites[#unmetPrerequisites + 1] = prerequisite
		end
	end
	return unmetPrerequisites
end

local function getTriggersInGraph(trigger)
	local triggersInGraph = { trigger }
	local unmetPrerequisites = { [trigger] = getUnmetPrerequisites(trigger) }
	for _, graphTrigger in ipairs(triggersInGraph) do
		for _, prerequisite in ipairs(unmetPrerequisites[graphTrigger]) do
			if not unmetPrerequisites[prerequisite] then
				unmetPrerequisites[prerequisite] = getUnmetPrerequisites(prerequisite)
				triggersInGraph[#triggersInGraph + 1] = prerequisite
			end
		end
	end
	return triggersInGraph, unmetPrerequisites
end

local function getEvents(triggersInGraph)
	local events = {}
	for _, graphTrigger in ipairs(triggersInGraph) do
		if not isMetric(graphTrigger) then
			local condition = graphTrigger.condition
			local eventNumbers, occurrences = scheduler.GetRoundEvents(condition)
			for index, eventNumber in ipairs(eventNumbers) do
				local event = events[eventNumber]
				if not event then
					event = { attempts = {} }
					events[eventNumber] = event
				end
				local attempt = table.ensureTable(event.attempts, graphTrigger)
				attempt.count = (attempt.count or 0) + 1
				local occurrence = occurrences[index]
				if occurrence then
					event.occurrence = occurrence
					attempt.isRetried = isOccurrenceRetried(condition, occurrence)
				end
			end
		end
	end
	return events
end

local function getAttemptsKey(event, triggersInGraph)
	local parts = {}
	for index, graphTrigger in ipairs(triggersInGraph) do
		local attempt = event.attempts[graphTrigger]
		parts[index] = attempt and attempt.count .. (attempt.isRetried and "r" or "") or "0"
	end
	return table.concat(parts, ",")
end

local function getEventCountsByOccurrence(events)
	local eventCounts = {}
	for _, event in pairs(events) do
		local occurrence = event.occurrence
		if occurrence then
			eventCounts[occurrence] = (eventCounts[occurrence] or 0) + 1
		end
	end
	return eventCounts
end

local function groupInterchangeableEvents(triggersInGraph)
	local events = getEvents(triggersInGraph)
	local eventCountsByOccurrence = getEventCountsByOccurrence(events)

	local eventGroups, unsharedGroups, groupsByOccurrence = {}, {}, {}
	for _, event in pairs(events) do
		local isShared = event.occurrence and eventCountsByOccurrence[event.occurrence] > 1
		local groupsByAttempts = isShared and table.ensureTable(groupsByOccurrence, event.occurrence) or unsharedGroups
		local attemptsKey = getAttemptsKey(event, triggersInGraph)
		local eventGroup = groupsByAttempts[attemptsKey]
		if not eventGroup then
			eventGroup = { attempts = event.attempts, eventCount = 0, sharedOccurrence = isShared and event.occurrence }
			groupsByAttempts[attemptsKey] = eventGroup
			eventGroups[#eventGroups + 1] = eventGroup
		end
		eventGroup.eventCount = eventGroup.eventCount + 1
	end
	return eventGroups
end

local function getOccurrenceCount(trigger, eventGroups, eventCounts, isRetryCounted)
	local occurrenceCount, isSharedCounted = 0, {}
	for index, eventGroup in ipairs(eventGroups) do
		local attempt = eventGroup.attempts[trigger]
		if attempt and eventCounts[index] > 0 and (isRetryCounted or not attempt.isRetried) then
			if not eventGroup.sharedOccurrence then
				occurrenceCount = occurrenceCount + attempt.count * eventCounts[index]
			elseif not isSharedCounted[eventGroup.sharedOccurrence] then
				isSharedCounted[eventGroup.sharedOccurrence] = true
				occurrenceCount = occurrenceCount + 1
			end
		end
	end
	return occurrenceCount
end

local function couldPrerequisitesActivate(trigger, unmetPrerequisites, couldActivate)
	for _, prerequisite in ipairs(unmetPrerequisites[trigger]) do
		if couldActivate[prerequisite] == nil then
			local condition = prerequisite.condition
			-- Triggers that are prerequisites of each other never activate.
			couldActivate[prerequisite] = false
			couldActivate[prerequisite] = #scheduler.GetRoundEvents(condition) > 0
				and isTriggerActiveInStage(prerequisite)
				and (not isMetric(prerequisite) or isMetricSatisfied(condition))
				and (not condition.count or condition.occurrenceCount >= condition.count)
				and couldPrerequisitesActivate(prerequisite, unmetPrerequisites, couldActivate)
		end
		if not couldActivate[prerequisite] then
			return false
		end
	end
	return true
end

local function getMatching(triggersInGraph, unmetPrerequisites)
	local eventGroups, unmatchedEventCounts = groupInterchangeableEvents(triggersInGraph), {}
	for index, eventGroup in ipairs(eventGroups) do
		unmatchedEventCounts[index] = eventGroup.eventCount
	end
	local newOccurrenceCounts = {}
	for _, graphTrigger in ipairs(triggersInGraph) do
		newOccurrenceCounts[graphTrigger] = getOccurrenceCount(graphTrigger, eventGroups, unmatchedEventCounts, false)
	end

	---@class EventMatching
	---@field unmetPrerequisites table<table, table[]> by trigger
	---@field eventGroups table[]
	---@field unmatchedEventCounts integer[] by event group
	---@field newOccurrenceCounts table<table, integer> by trigger
	---@field results table<table, table<string, boolean>> by trigger and unmatchedEventCounts
	---@field testedSetCount integer
	local matching = {
		unmetPrerequisites = unmetPrerequisites,
		eventGroups = eventGroups,
		unmatchedEventCounts = unmatchedEventCounts,
		newOccurrenceCounts = newOccurrenceCounts,
		results = {},
		testedSetCount = 0,
	}
	return matching
end

local function isCountReached(trigger, matching)
	local condition = trigger.condition
	if not condition.count or condition.count <= 1 then
		return true
	end
	local matchedOccurrenceCount = matching.newOccurrenceCounts[trigger]
		- getOccurrenceCount(trigger, matching.eventGroups, matching.unmatchedEventCounts, false)
	return condition.occurrenceCount - matchedOccurrenceCount >= condition.count
end

local function canOtherEventsMeetPrerequisites(groupIndex, trigger, matching)
	local unmatchedEventCounts = matching.unmatchedEventCounts
	unmatchedEventCounts[groupIndex] = unmatchedEventCounts[groupIndex] - 1
	local met = canEventsMeetPrerequisites(trigger, matching)
	unmatchedEventCounts[groupIndex] = unmatchedEventCounts[groupIndex] + 1
	return met
end

local function findActivatingGroup(trigger, matching, activatedOccurrences)
	for index, eventGroup in ipairs(matching.eventGroups) do
		local attempt = eventGroup.attempts[trigger]
		if
			attempt
			and matching.unmatchedEventCounts[index] > 0
			and not (activatedOccurrences and activatedOccurrences[eventGroup.sharedOccurrence])
			and canOtherEventsMeetPrerequisites(index, trigger, matching)
		then
			return index
		end
	end
end

local function willTriggerActivate(trigger, matching)
	if isMetric(trigger) then
		return canEventsMeetPrerequisites(trigger, matching)
	end

	-- PERF: Without the results, a chain of prerequisites tests every combination of the round's events.
	local results = table.ensureTable(matching.results, trigger)
	local resultKey = table.concat(matching.unmatchedEventCounts, ",")
	if results[resultKey] == nil then
		results[resultKey] = isCountReached(trigger, matching) and findActivatingGroup(trigger, matching) ~= nil
	end
	return results[resultKey]
end

local function findBlockingPrerequisite(trigger, matching)
	for _, prerequisite in ipairs(matching.unmetPrerequisites[trigger]) do
		if not willTriggerActivate(prerequisite, matching) then
			return prerequisite
		end
	end
end

canEventsMeetPrerequisites = function(trigger, matching)
	return findBlockingPrerequisite(trigger, matching) == nil
end

local function inActivationGraph(eventGroup, trigger, matching)
	if eventGroup.attempts[trigger] then
		return true
	end
	for _, prerequisite in ipairs(matching.unmetPrerequisites[trigger]) do
		if inActivationGraph(eventGroup, prerequisite, matching) then
			return true
		end
	end
	return false
end

local function canActivateForOccurrences(occurrenceCount, activatingEventCounts, trigger, matching)
	matching.testedSetCount = matching.testedSetCount + 1
	local blockingPrerequisite = findBlockingPrerequisite(trigger, matching)
	if not blockingPrerequisite then
		return true
	end
	local unmatchedEventCounts = matching.unmatchedEventCounts
	for index, eventGroup in ipairs(matching.eventGroups) do
		if matching.testedSetCount >= MAX_TESTED_EVENT_SETS then
			return false
		end
		if activatingEventCounts[index] > 0 and inActivationGraph(eventGroup, blockingPrerequisite, matching) then
			activatingEventCounts[index] = activatingEventCounts[index] - 1
			unmatchedEventCounts[index] = unmatchedEventCounts[index] + 1
			local canActivate = getOccurrenceCount(trigger, matching.eventGroups, activatingEventCounts, true)
					>= occurrenceCount
				and canActivateForOccurrences(occurrenceCount, activatingEventCounts, trigger, matching)
			activatingEventCounts[index] = activatingEventCounts[index] + 1
			unmatchedEventCounts[index] = unmatchedEventCounts[index] - 1
			if canActivate then
				return true
			end
		end
	end
	return false
end

local function getMaxRepeatingActivationCount(minActivationCount, trigger, matching)
	local activatingEventCounts = {}
	for index, eventGroup in ipairs(matching.eventGroups) do
		activatingEventCounts[index] = eventGroup.attempts[trigger] and eventGroup.eventCount or 0
		matching.unmatchedEventCounts[index] = eventGroup.eventCount - activatingEventCounts[index]
	end
	local totalOccurrenceCount = getOccurrenceCount(trigger, matching.eventGroups, activatingEventCounts, true)
	for occurrenceCount = totalOccurrenceCount, minActivationCount + 1, -1 do
		if canActivateForOccurrences(occurrenceCount, activatingEventCounts, trigger, matching) then
			return occurrenceCount
		end
	end
	return minActivationCount
end

local function getMaxActivationCount(trigger)
	local triggersInGraph, unmetPrerequisites = getTriggersInGraph(trigger)
	if not couldPrerequisitesActivate(trigger, unmetPrerequisites, {}) then
		return 0
	end
	local matching = getMatching(triggersInGraph, unmetPrerequisites)
	if isMetric(trigger) then
		return canEventsMeetPrerequisites(trigger, matching) and 1 or 0
	end

	-- An event that activates the trigger cannot meet its prerequisites for another event.
	local activationCount, activatedOccurrences = 0, {}
	local groupIndex = findActivatingGroup(trigger, matching)
	while groupIndex do
		local eventGroup = matching.eventGroups[groupIndex]
		activationCount = activationCount + eventGroup.attempts[trigger].count
		if eventGroup.sharedOccurrence then
			activatedOccurrences[eventGroup.sharedOccurrence] = true
		end
		matching.unmatchedEventCounts[groupIndex] = matching.unmatchedEventCounts[groupIndex] - 1
		groupIndex = trigger.settings.repeating and findActivatingGroup(trigger, matching, activatedOccurrences)
	end
	if trigger.settings.repeating and activationCount > 0 then
		return getMaxRepeatingActivationCount(activationCount, trigger, matching)
	end
	return activationCount
end

local function havePrerequisitesActivated(trigger)
	for _, prerequisiteTriggerID in pairs(trigger.settings.prerequisites) do
		if not triggers[prerequisiteTriggerID].triggered then
			return false
		end
	end
	return true
end

local function arePrerequisitesMet(trigger)
	if havePrerequisitesActivated(trigger) then
		return true
	end
	local roundRepeatLimits = scheduler.GetRoundCache("prerequisites")
	if not roundRepeatLimits then
		return false
	end
	if not roundRepeatLimits[trigger] then
		roundRepeatLimits[trigger] = trigger.repeatCount + getMaxActivationCount(trigger)
	end
	return trigger.repeatCount < roundRepeatLimits[trigger]
end

return {
	Init = init,
	ArePrerequisitesMet = arePrerequisitesMet,
}
