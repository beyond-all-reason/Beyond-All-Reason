---
--- Defers calls, such as the activations of triggers, and runs them in "rounds".
--- What each round's calls defer then queues for the next round.
---
--- A round tries every activation, then runs its triggers, then makes its other calls.
--- The first round runs the triggers in the order of their names.
--- Later rounds run them in the order they were deferred, or by name when one event deferred them.
---

local MAX_CASCADE_ROUNDS = 100
local MAX_CASCADE_CALLS = 300000
local MAX_CASCADE_OUTER_EVENTS = 50000
local EMPTY = {}

local isWaiting = false
local isRunning = false
local eventCount = 0
local eventsByKey = {} ---@type table<string, integer?>
local currentEvent ---@type integer?
local outerEventCount = 0
local outerEventStart = 0
local nextCallGroups, nextGroupsByKey = {}, {}
local roundGroups = EMPTY
local roundCache = {}
local firstCalls = {} ---@type { func: function, argument: any }[]
local lastCalls = {} ---@type { func: function, argument: any }[]
local deferredCount = 0
local deferredActivations = {} ---@type table<integer, function?>
local deferredFunctions = {} ---@type table<integer, function?>
local deferringEvents = {} ---@type integer[]
local deferredOccurrences = {} ---@type table<integer, table?>
local deferredFirstArguments, deferredSecondArguments = {}, {}
local isDeferredOncePerRound = {}
local maxDeferredCount, maxOuterEventCount = 0, 0
local onCallFailed ---@type fun(message: string)?
local onRoundStarted ---@type fun()?

local function logFailure(message)
	Spring.Log("scheduler.lua", LOG.ERROR, "[Mission API] " .. tostring(message))
	if onCallFailed then
		onCallFailed(message)
	end
end

local function clearDeferredOncePerRound()
	for condition in pairs(isDeferredOncePerRound) do
		isDeferredOncePerRound[condition] = nil
	end
end

local function clearDeferredCall(i)
	deferredActivations[i], deferredFunctions[i], deferredFirstArguments[i] = nil, nil, nil
	if deferredSecondArguments[i] ~= nil then
		deferredSecondArguments[i] = nil
	end
end

local function addCallGroup(groupKey)
	local isTrigger = type(groupKey) == "table"
	local callGroup = {
		isTrigger = isTrigger,
		name = isTrigger and tostring(groupKey.triggerID) or groupKey,
		eventStart = currentEvent and outerEventStart or deferredCount,
	}
	nextCallGroups[#nextCallGroups + 1] = callGroup
	nextGroupsByKey[groupKey] = callGroup
	return callGroup
end

local function sortCallGroups(callGroups, areEventsOrdered)
	table.sort(callGroups, function(a, b)
		if a.isTrigger ~= b.isTrigger then
			return a.isTrigger
		end
		if areEventsOrdered and a.eventStart ~= b.eventStart then
			return a.eventStart < b.eventStart
		end
		return a.name < b.name
	end)
end

local function tryDeferredActivations(callGroup)
	for index = 1, #callGroup do
		local i = callGroup[index]
		local tryActivate = deferredActivations[i]
		if tryActivate then
			deferredActivations[i] = nil
			local success, result = pcall(tryActivate, deferredFirstArguments[i], deferredSecondArguments[i])
			if not success then
				logFailure(result)
			end
			if not success or not result then
				clearDeferredCall(i)
			end
		end
	end
end

local function callProtected(func, ...)
	local success, message = pcall(func, ...)
	if not success then
		logFailure(message)
	end
end

local function makeDeferredCall(i)
	local func = deferredFunctions[i]
	-- PERF: This is faster and lighter than variadic args. We have no third argument to pass.
	local a, b = deferredFirstArguments[i], deferredSecondArguments[i]
	clearDeferredCall(i)
	local success, message = pcall(func, a, b)
	if not success then
		logFailure(message)
	end
end

local function isCascadeTooLarge()
	return deferredCount > maxDeferredCount or outerEventCount > maxOuterEventCount
end

local function makeCallsInGroup(callGroup)
	for index = 1, #callGroup do
		local i = callGroup[index]
		if deferredCount > maxDeferredCount or outerEventCount > maxOuterEventCount then
			clearDeferredCall(i)
		elseif deferredFunctions[i] then
			makeDeferredCall(i)
		end
	end
end

local function runRounds()
	local first, rounds = 1, 0
	maxDeferredCount = deferredCount + MAX_CASCADE_CALLS
	maxOuterEventCount = outerEventCount + MAX_CASCADE_OUTER_EVENTS
	while first <= deferredCount do
		rounds = rounds + 1
		if rounds > MAX_CASCADE_ROUNDS or isCascadeTooLarge() then
			Spring.Log(
				"scheduler.lua",
				LOG.ERROR,
				("[Mission API] Triggers activated each other for %d rounds and %d calls, so the scheduler dropped the remaining calls"):format(
					rounds - 1,
					deferredCount
				)
			)
			clearDeferredOncePerRound()
			nextCallGroups, nextGroupsByKey = {}, {}
			break
		end
		if onRoundStarted then
			callProtected(onRoundStarted)
		end

		-- Anything deferred by the calls in this round waits for the next round.
		local last = deferredCount
		local callGroups = nextCallGroups
		roundGroups = nextGroupsByKey
		nextCallGroups, nextGroupsByKey = {}, {}
		if callGroups[2] then
			sortCallGroups(callGroups, rounds > 1)
		end
		for _, callGroup in ipairs(callGroups) do
			tryDeferredActivations(callGroup)
		end
		roundGroups = EMPTY
		if next(roundCache) then
			roundCache = {}
		end
		for _, callGroup in ipairs(callGroups) do
			makeCallsInGroup(callGroup)
		end
		first = last + 1
	end
	for i = first, deferredCount do
		clearDeferredCall(i)
	end
	deferredCount = 0
	if next(deferredOccurrences) then
		deferredOccurrences = {}
	end
end

local function makeCalls(calls)
	for _, deferred in ipairs(calls) do
		callProtected(deferred.func, deferred.argument)
	end
	for i = #calls, 1, -1 do
		calls[i] = nil
	end
end

local function makeAllDeferredCalls()
	isRunning = true
	makeCalls(firstCalls)
	runRounds()
	while lastCalls[1] do
		makeCalls(lastCalls)
		runRounds()
	end
	isRunning = false
	eventCount, outerEventCount = 0, 0
	if next(eventsByKey) then
		eventsByKey = {}
	end
end

local function getNextEvent()
	eventCount = eventCount + 1
	return eventCount
end

local function isIdle()
	return not (currentEvent or isWaiting or isRunning)
end

---Calls `func(...)` for a new event, or for the event that is being handled.
---Its deferrals run before this returns, unless the scheduler is waiting, running, or handling another event.
local function handleEvent(func, ...)
	local enclosingEvent = currentEvent
	if not enclosingEvent then
		outerEventCount = outerEventCount + 1
		outerEventStart = deferredCount + 1
		currentEvent = getNextEvent()
	end
	local success, message = pcall(func, ...)
	if not success then
		logFailure(message)
	end
	currentEvent = enclosingEvent
	if not (enclosingEvent or isWaiting or isRunning) then
		makeAllDeferredCalls()
	end
end

---Calls with the same key handle the same event, until the next run ends.
---@param key string
local function handleKeyedEvent(key, func, ...)
	local enclosingEvent = currentEvent
	if not enclosingEvent then
		outerEventCount = outerEventCount + 1
		outerEventStart = deferredCount + 1
	end
	eventsByKey[key] = eventsByKey[key] or getNextEvent()
	currentEvent = eventsByKey[key]
	handleEvent(func, ...)
	currentEvent = enclosingEvent
	if isIdle() then
		makeAllDeferredCalls()
	end
end

local function wait()
	isWaiting = true
end

---Executes the deferrals made since `Wait`. Inside an event, that happens when the event ends.
local function run()
	isWaiting = false
	if isIdle() then
		makeAllDeferredCalls()
	end
end

local function deferCall(tryActivate, occurrence, groupKey, func, a, b)
	if not groupKey then
		error("A deferred call needs a group key", 3)
	end
	if not (currentEvent or isWaiting or isRunning) then
		handleEvent(deferCall, tryActivate, occurrence, groupKey, func, a, b)
		return
	end
	deferredCount = deferredCount + 1
	local callGroup = nextGroupsByKey[groupKey] or addCallGroup(groupKey)
	callGroup[#callGroup + 1] = deferredCount
	deferredFunctions[deferredCount], deferredFirstArguments[deferredCount] = func, a
	deferringEvents[deferredCount] = currentEvent or getNextEvent()
	-- PERF: Writing nil to a missing key inserts the key, which is slower than this test.
	if b ~= nil then
		deferredSecondArguments[deferredCount] = b
	end
	if tryActivate then
		deferredActivations[deferredCount] = tryActivate
	end
	if occurrence then
		deferredOccurrences[deferredCount] = occurrence
	end
end

---Calls `func(a, b)` in the next round, or immediately when calls are not being deferred.
---@param groupKey table|string
local function defer(groupKey, func, a, b)
	deferCall(nil, nil, groupKey, func, a, b)
end

---Calls `func(condition, b)` in the next round, if `tryActivate(condition, b)` returns true as the round starts.
local function deferActivation(tryActivate, func, condition, b)
	deferCall(tryActivate, nil, condition, func, condition, b)
end

---Defers an activation for an occurrence that several events share, such as a construction with several builders.
---@param occurrence table
local function deferActivationForOccurrence(tryActivate, func, condition, occurrence)
	deferCall(tryActivate, occurrence, condition, func, condition, occurrence)
end

local function tryActivationOncePerRound(condition, tryActivate)
	isDeferredOncePerRound[condition] = nil
	return tryActivate(condition)
end

---Tries each condition once in a round, no matter how many times it is deferred.
local function deferActivationOncePerRound(tryActivate, func, condition)
	if not isDeferredOncePerRound[condition] then
		isDeferredOncePerRound[condition] = true
		maxDeferredCount = maxDeferredCount + 1
		deferActivation(tryActivationOncePerRound, func, condition, tryActivate)
	end
end

---Returns the events and occurrences of the group key's deferrals.
---@return integer[] events
---@return table<integer, table?> occurrences
local function getRoundEvents(groupKey)
	local callGroup = roundGroups[groupKey]
	if not callGroup then
		return EMPTY, EMPTY
	end
	if not callGroup.events then
		callGroup.events, callGroup.occurrences = {}, {}
		for index, i in ipairs(callGroup) do
			callGroup.events[index] = deferringEvents[i]
			callGroup.occurrences[index] = deferredOccurrences[i]
		end
	end
	return callGroup.events, callGroup.occurrences
end

---Returns a table that lasts while a round tries its activations, and nil at any other time.
---@param name string
---@return table?
local function getRoundCache(name)
	if roundGroups ~= EMPTY then
		return table.ensureTable(roundCache, name)
	end
end

---Calls `func(argument)` before the first round, or immediately when the scheduler is idle or running.
local function deferFirst(func, argument)
	if isRunning or isIdle() then
		func(argument)
		return
	end
	firstCalls[#firstCalls + 1] = { func = func, argument = argument }
end

---Calls `func(argument)` after the last round.
local function deferLast(func, argument)
	if isIdle() then
		handleEvent(func, argument)
		return
	end
	lastCalls[#lastCalls + 1] = { func = func, argument = argument }
end

---Calls `onFailed(message)` for each call that fails with an error.
local function reportFailedCalls(onFailed)
	onCallFailed = onFailed
end

---Calls `callback()` as each round starts, and the calls that it defers are made in that round.
local function roundStarted(callback)
	onRoundStarted = callback
end

return {
	HandleEvent = handleEvent,
	HandleKeyedEvent = handleKeyedEvent,
	Wait = wait,
	Run = run,
	Defer = defer,
	DeferActivation = deferActivation,
	DeferActivationForOccurrence = deferActivationForOccurrence,
	DeferActivationOncePerRound = deferActivationOncePerRound,
	GetRoundEvents = getRoundEvents,
	GetRoundCache = getRoundCache,
	DeferFirst = deferFirst,
	DeferLast = deferLast,
	ReportFailedCalls = reportFailedCalls,
	RoundStarted = roundStarted,
}
