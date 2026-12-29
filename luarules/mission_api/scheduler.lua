---
--- Defers calls, such as the activations of triggers, and runs them in "rounds".
--- What each round's calls defer then queues for the next round.
---
--- A round tries every activation, then makes its calls in the order they were deferred.
---

local MAX_CASCADE_ROUNDS = 100

local isDeferring = false
local deferredCount = 0
local deferredActivations = {} ---@type table<integer, function?>
local deferredFunctions = {} ---@type table<integer, function?>
local deferredFirstArguments, deferredSecondArguments, deferredThirdArguments = {}, {}, {}
local isDeferredOncePerRound = {}
local onCallFailed ---@type fun(message: string)?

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

local function tryDeferredActivations(first, last)
	for i = first, last do
		local tryActivate = deferredActivations[i]
		if tryActivate then
			deferredActivations[i] = nil
			local success, result =
				pcall(tryActivate, deferredFirstArguments[i], deferredSecondArguments[i], deferredThirdArguments[i])
			if not success then
				logFailure(result)
			end
			if not success or not result then
				deferredFunctions[i] = nil
			end
		end
	end
end

local function runRounds()
	local first, rounds = 1, 0
	while first <= deferredCount do
		rounds = rounds + 1
		if rounds > MAX_CASCADE_ROUNDS then
			Spring.Log(
				"scheduler.lua",
				LOG.ERROR,
				(
					"[Mission API] Triggers activated each other for %d rounds and %d calls, "
					.. "so the scheduler dropped the remaining calls"
				):format(rounds - 1, deferredCount)
			)
			clearDeferredOncePerRound()
			break
		end

		-- Anything deferred by the calls in this round waits for the next round.
		local last = deferredCount
		tryDeferredActivations(first, last)
		for i = first, last do
			local func = deferredFunctions[i]
			deferredFunctions[i] = nil
			-- PERF: This is faster and lighter than variadic args. We have no fourth argument to pass.
			local a, b, c = deferredFirstArguments[i], deferredSecondArguments[i], deferredThirdArguments[i]
			deferredFirstArguments[i], deferredSecondArguments[i], deferredThirdArguments[i] = nil, nil, nil
			if func then
				local success, message = pcall(func, a, b, c)
				if not success then
					logFailure(message)
				end
			end
		end
		first = last + 1
	end
	for i = first, deferredCount do
		deferredActivations[i], deferredFunctions[i] = nil, nil
		deferredFirstArguments[i], deferredSecondArguments[i], deferredThirdArguments[i] = nil, nil, nil
	end
	deferredCount = 0
end

---Calls `func(...)` for a new event, or for the event that is being handled.
---Its deferrals run before the outer `HandleEvent` returns.
local function handleEvent(func, ...)
	local wasDeferring = isDeferring
	isDeferring = true
	local success, message = pcall(func, ...)
	if not success then
		logFailure(message)
	end
	if not wasDeferring then
		runRounds()
		isDeferring = false
	end
end

---Calls `func(a, b, c)` in the next round, or immediately when calls are not being deferred.
local function defer(func, a, b, c)
	if not isDeferring then
		handleEvent(func, a, b, c)
		return
	end
	deferredCount = deferredCount + 1
	deferredFunctions[deferredCount] = func
	deferredFirstArguments[deferredCount], deferredSecondArguments[deferredCount] = a, b
	deferredThirdArguments[deferredCount] = c
end

---Calls `func(condition, b, c)` in the next round, if `tryActivate(condition, b, c)` returns true as the round starts.
local function deferActivation(tryActivate, func, condition, b, c)
	if not isDeferring then
		handleEvent(deferActivation, tryActivate, func, condition, b, c)
		return
	end
	defer(func, condition, b, c)
	deferredActivations[deferredCount] = tryActivate
end

local function tryActivationOncePerRound(condition, tryActivate)
	isDeferredOncePerRound[condition] = nil
	return tryActivate(condition)
end

---Tries each condition once in a round, no matter how many times it is deferred.
local function deferActivationOncePerRound(tryActivate, func, condition)
	if not isDeferredOncePerRound[condition] then
		isDeferredOncePerRound[condition] = true
		deferActivation(tryActivationOncePerRound, func, condition, tryActivate)
	end
end

---Calls `onFailed(message)` for each call that fails with an error.
local function reportFailedCalls(onFailed)
	onCallFailed = onFailed
end

return {
	HandleEvent = handleEvent,
	Defer = defer,
	DeferActivation = deferActivation,
	DeferActivationOncePerRound = deferActivationOncePerRound,
	ReportFailedCalls = reportFailedCalls,
}
