---
--- A test mission's tests are its variables named "test.<testID>". The mission writes "pass" to a
--- test's variable, or "fail: <reason>", and the first verdict is final. A test without one fails.
---

local TEST_RESULT = require("common/testing/results").TEST_RESULT

local TEST_VARIABLE_PREFIX = "test."
local PASS_VERDICT = "pass"
local FAIL_VERDICT_PREFIX = "fail: "
local NO_VERDICT_MESSAGE = "The test has no verdict"

local function getTestID(variableKey)
	if type(variableKey) == "string" and variableKey:sub(1, #TEST_VARIABLE_PREFIX) == TEST_VARIABLE_PREFIX then
		return variableKey:sub(#TEST_VARIABLE_PREFIX + 1)
	end
end

local function readVerdict(value)
	if value == PASS_VERDICT then
		return TEST_RESULT.PASS
	elseif type(value) == "string" and value:sub(1, #FAIL_VERDICT_PREFIX) == FAIL_VERDICT_PREFIX then
		return TEST_RESULT.FAIL, value:sub(#FAIL_VERDICT_PREFIX + 1)
	end
	return TEST_RESULT.ERROR, "The test's variable is not a verdict: " .. tostring(value)
end

---Records each verdict written since the last call, and returns whether any result changed.
---@param results table<string, table> testID to its result, kept by the caller between calls
---@param variables table<string, any> the mission's variables
local function recordVerdicts(results, variables, frame)
	local changed = false
	for key, value in pairs(variables) do
		local testID = getTestID(key)
		if testID then
			local test = results[testID]
			if test == nil then
				test = { result = TEST_RESULT.FAIL, message = NO_VERDICT_MESSAGE, frame = frame }
				results[testID] = test
				changed = true
			end
			if not test.hasVerdict and value ~= "" then
				test.hasVerdict = true
				test.result, test.message = readVerdict(value)
				test.frame = frame
				changed = true
			end
		end
	end
	return changed
end

---Gives each test without a verdict an error, since the mission no longer runs as written.
local function recordError(results, message, frame)
	for _, test in pairs(results) do
		if not test.hasVerdict then
			test.hasVerdict = true
			test.result = TEST_RESULT.ERROR
			test.message = tostring(message)
			test.frame = frame
		end
	end
end

local function getRecords(results)
	local records = {}
	for testID, test in pairs(results) do
		records[#records + 1] = { testID = testID, result = test.result, message = test.message, frame = test.frame }
	end
	table.sort(records, function(a, b)
		return a.testID < b.testID
	end)
	return records
end

return {
	RecordVerdicts = recordVerdicts,
	RecordError = recordError,
	GetRecords = getRecords,
}
