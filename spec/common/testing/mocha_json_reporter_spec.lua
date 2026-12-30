-- System under test: common/testing/mocha_json_reporter.lua, recording one result per test.
-- No doubles: recording a result touches neither the clock nor the file system.

local MochaJSONReporter = require("common/testing/mocha_json_reporter")
local TEST_RESULT = require("common/testing/results").TEST_RESULT

describe("common.testing.mocha_json_reporter", function()
	local reporter

	before_each(function()
		reporter = MochaJSONReporter:new()
	end)

	it("records a passing test with an empty error", function()
		reporter:testResult("passes", "test_file.lua", TEST_RESULT.PASS, 10)

		assert.are.same({}, reporter.tests[1].err)
		assert.are.equal(1, reporter.totalPasses)
	end)

	it("records a failed test with its message and no error type", function()
		reporter:testResult("fails", "test_file.lua", TEST_RESULT.FAIL, 10, "expected 1, got 2")

		assert.are.same({ message = "expected 1, got 2", stack = "expected 1, got 2" }, reporter.tests[1].err)
		assert.are.equal(1, reporter.totalFailures)
		assert.are.equal(0, reporter.totalErrors)
	end)

	it("drops the position from the message and keeps it in the stack", function()
		local stack = '[string "LuaUI/Tests/test_gl4.lua"]:12: boom'
		reporter:testResult("fails", "test_gl4.lua", TEST_RESULT.FAIL, 10, stack)

		assert.are.same({ message = "boom", stack = stack }, reporter.tests[1].err)
	end)

	it("records an errored test as an error, not a failure", function()
		reporter:testResult("errors", "test_file.lua", TEST_RESULT.ERROR, 10, "test file did not load")

		assert.are.equal("error", reporter.tests[1].err.type)
		assert.are.equal(1, reporter.totalErrors)
		assert.are.equal(0, reporter.totalFailures)
	end)

	it("records a skipped test as skipped", function()
		reporter:testResult("skips", "test_file.lua", TEST_RESULT.SKIP, 0)

		assert.are.same({}, reporter.tests[1].err)
		assert.are.equal(1, reporter.totalSkipped)
		assert.are.same({ { fullTitle = "skips" } }, reporter.skipped)
	end)
end)
