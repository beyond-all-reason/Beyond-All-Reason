-- System under test: common/testing/mission_test_verdicts.lua, reading test verdicts from mission variables.
-- No doubles: the variables are a plain table, as GG['MissionAPI'].Variables is.

local MissionTestVerdicts = require("common/testing/mission_test_verdicts")

describe("common.testing.mission_test_verdicts", function()
	local results

	local function recordsAt(variables, frame)
		MissionTestVerdicts.RecordVerdicts(results, variables, frame)
		return MissionTestVerdicts.GetRecords(results)
	end

	before_each(function()
		results = {}
	end)

	describe("Reading verdicts", function()
		it("passes a test whose variable is pass", function()
			assert.are.same(
				{ { testID = "retaliates", result = "PASS", frame = 300 } },
				recordsAt({ ["test.retaliates"] = "pass" }, 300)
			)
		end)

		it("fails a test whose variable is a failure, with its reason", function()
			assert.are.same(
				{ { testID = "retaliates", result = "FAIL", message = "The squad stayed put", frame = 300 } },
				recordsAt({ ["test.retaliates"] = "fail: The squad stayed put" }, 300)
			)
		end)

		it("fails a test without a verdict", function()
			assert.are.same(
				{ { testID = "retaliates", result = "FAIL", message = "The test has no verdict", frame = 0 } },
				recordsAt({ ["test.retaliates"] = "" }, 0)
			)
		end)

		it("gives an error to a test whose variable is not a verdict", function()
			local record = recordsAt({ ["test.retaliates"] = "passed" }, 300)[1]

			assert.are.same(
				{ "ERROR", "The test's variable is not a verdict: passed" },
				{ record.result, record.message }
			)
		end)

		it("leaves out variables that are not tests", function()
			assert.are.same({}, recordsAt({ squadsAlive = 3, testRuns = "pass" }, 0))
		end)

		it("keeps the first verdict", function()
			recordsAt({ ["test.retaliates"] = "fail: The squad stayed put" }, 300)

			assert.are.equal("FAIL", recordsAt({ ["test.retaliates"] = "pass" }, 600)[1].result)
		end)

		it("returns the records in order of their test IDs", function()
			local records = recordsAt({ ["test.second"] = "", ["test.first"] = "" }, 0)

			assert.are.same({ "first", "second" }, { records[1].testID, records[2].testID })
		end)

		it("reports a change only when a result changes", function()
			local variables = { ["test.retaliates"] = "" }

			assert.is_true(MissionTestVerdicts.RecordVerdicts(results, variables, 0))
			assert.is_false(MissionTestVerdicts.RecordVerdicts(results, variables, 30))
			variables["test.retaliates"] = "pass"
			assert.is_true(MissionTestVerdicts.RecordVerdicts(results, variables, 60))
		end)
	end)

	describe("Errors", function()
		it("gives an error to each test without a verdict", function()
			MissionTestVerdicts.RecordVerdicts(results, { ["test.passed"] = "pass", ["test.waiting"] = "" }, 0)
			MissionTestVerdicts.RecordError(results, "attempt to index a nil value", 90)

			local records = MissionTestVerdicts.GetRecords(results)
			assert.are.equal("PASS", records[1].result)
			assert.are.same(
				{ "ERROR", "attempt to index a nil value", 90 },
				{ records[2].result, records[2].message, records[2].frame }
			)
		end)
	end)
end)
