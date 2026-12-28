---
--- Defers calls until the outermost event has been handled, which is deferred coupling, and makes them in rounds.
--- What a round's calls defer waits for the next round, which is an iterative cycle policy.
---

local MAX_CASCADE_ROUNDS = 100

local isDeferring = false
local deferredCount = 0
local deferredFunctions = {} ---@type table<integer, function>
local deferredFirstArguments, deferredSecondArguments = {}, {}
local deferredThirdArguments, deferredFourthArguments = {}, {}
local isDeferredOncePerRound = {}
local onCallFailed ---@type fun(message: string)?

local function logFailure(message)
	Spring.Log("scheduler.lua", LOG.ERROR, "[Mission API] " .. tostring(message))
	if onCallFailed then
		onCallFailed(message)
	end
end

local function clearDeferredOncePerRound()
	for argument in pairs(isDeferredOncePerRound) do
		isDeferredOncePerRound[argument] = nil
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
				"[Mission API] Deferred calls cascaded past " .. MAX_CASCADE_ROUNDS .. " rounds; the rest were dropped"
			)
			clearDeferredOncePerRound()
			break
		end

		-- Anything deferred by the calls in this round waits for the next round.
		local last = deferredCount
		for i = first, last do
			local func = deferredFunctions[i]
			deferredFunctions[i] = nil
			-- PERF: This is faster and lighter than variadic args. We have no fifth argument to pass.
			local a, b = deferredFirstArguments[i], deferredSecondArguments[i]
			deferredFirstArguments[i], deferredSecondArguments[i] = nil, nil
			local c, d = deferredThirdArguments[i], deferredFourthArguments[i]
			deferredThirdArguments[i], deferredFourthArguments[i] = nil, nil
			local success, message = pcall(func, a, b, c, d)
			if not success then
				logFailure(message)
			end
		end
		first = last + 1
	end
	for i = first, deferredCount do
		deferredFunctions[i], deferredFirstArguments[i], deferredSecondArguments[i] = nil, nil, nil
		deferredThirdArguments[i], deferredFourthArguments[i] = nil, nil
	end
	deferredCount = 0
end

---Calls `func(...)` for a new event, or for the event that is being handled.
---The calls that it defers are made before the outermost `HandleEvent` returns.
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

---Calls `func(a, b, c, d)` in the next round, or immediately when calls are not being deferred.
local function defer(func, a, b, c, d)
	if not isDeferring then
		handleEvent(func, a, b, c, d)
		return
	end
	deferredCount = deferredCount + 1
	deferredFunctions[deferredCount] = func
	deferredFirstArguments[deferredCount], deferredSecondArguments[deferredCount] = a, b
	deferredThirdArguments[deferredCount], deferredFourthArguments[deferredCount] = c, d
end

local function callOncePerRound(func, argument)
	isDeferredOncePerRound[argument] = nil
	func(argument)
end

---As `Defer`, but calls `func(argument)` once per round for each argument, so it reads the argument's net value.
local function deferOncePerRound(func, argument)
	if not isDeferredOncePerRound[argument] then
		isDeferredOncePerRound[argument] = true
		defer(callOncePerRound, func, argument)
	end
end

---Calls `onFailed(message)` for each call that fails with an error.
local function reportFailedCalls(onFailed)
	onCallFailed = onFailed
end

return {
	HandleEvent = handleEvent,
	Defer = defer,
	DeferOncePerRound = deferOncePerRound,
	ReportFailedCalls = reportFailedCalls,
}
