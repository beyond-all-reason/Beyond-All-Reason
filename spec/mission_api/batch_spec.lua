local MissionSpecEnv = require("mission_api.spec_helper")

local BATCH_PATH = "luarules/mission_api/batch.lua"

describe("mission_api.batch", function()
	local batch, logged ---@type table, string[]

	before_each(function()
		logged = {}
		local env = MissionSpecEnv.new({
			Spring = {
				Log = function(_, _, message)
					logged[#logged + 1] = message
				end,
			},
		})
		batch = MissionSpecEnv.include(env, BATCH_PATH)
	end)

	describe("Executing a batch", function()
		it("passes the arguments to the call", function()
			local received
			batch.Run(function(...)
				received = { ... }
			end, 1, "two", 3)

			assert.are.same({ 1, "two", 3 }, received)
		end)

		it("runs every call deferred in the batch before it returns", function()
			local ran = {}
			batch.Run(function()
				batch.Defer(function()
					ran[#ran + 1] = "deferred"
				end)
				ran[#ran + 1] = "batch"
			end)

			assert.are.same({ "batch", "deferred" }, ran)
		end)

		it("defers to the outermost batch when called inside one", function()
			local ran = {}
			batch.Run(function()
				batch.Run(function()
					batch.Defer(function()
						ran[#ran + 1] = "deferred"
					end)
				end)
				ran[#ran + 1] = "after the inner batch"
			end)

			assert.are.same({ "after the inner batch", "deferred" }, ran)
		end)

		it("logs an error in its call and still runs the calls deferred before it", function()
			local ran = false
			batch.Run(function()
				batch.Defer(function()
					ran = true
				end)
				error("call failed")
			end)

			assert.is_true(ran)
			assert.are.equal(1, #logged)
			assert.matches("call failed", logged[1])
		end)
	end)

	describe("Deferred execution within a batch", function()
		it("runs the call at once, with its arguments, outside a batch", function()
			local received
			batch.Defer(function(...)
				received = { ... }
			end, "a", "b", "c", "d")

			assert.are.same({ "a", "b", "c", "d" }, received)
		end)

		it("runs the calls a call outside a batch defers before returning", function()
			local ran = {}
			batch.Defer(function()
				batch.Defer(function()
					ran[#ran + 1] = "deferred"
				end)
				ran[#ran + 1] = "call"
			end)

			assert.are.same({ "call", "deferred" }, ran)
		end)

		it("runs deferred calls in the order they were deferred", function()
			local ran = {}
			batch.Run(function()
				for i = 1, 5 do
					batch.Defer(function()
						ran[#ran + 1] = i
					end)
				end
			end)

			assert.are.same({ 1, 2, 3, 4, 5 }, ran)
		end)

		it("runs every call deferred before a call ahead of any call that call defers", function()
			local ran = {}
			batch.Run(function()
				batch.Defer(function()
					ran[#ran + 1] = "first"
					batch.Defer(function()
						ran[#ran + 1] = "deferred by first"
					end)
				end)
				batch.Defer(function()
					ran[#ran + 1] = "second"
				end)
			end)

			assert.are.same({ "first", "second", "deferred by first" }, ran)
		end)

		it("logs an error in a deferred call and still runs the rest", function()
			local ran = {}
			batch.Run(function()
				batch.Defer(function()
					error("deferred call failed")
				end)
				batch.Defer(function()
					ran[#ran + 1] = "after the failure"
				end)
			end)

			assert.are.same({ "after the failure" }, ran)
			assert.are.equal(1, #logged)
			assert.matches("deferred call failed", logged[1])
		end)

		it("reports each failed call to the function given to ReportFailedCalls", function()
			local reported = {}
			batch.ReportFailedCalls(function(message)
				reported[#reported + 1] = message
			end)
			batch.Run(function()
				batch.Defer(function()
					error("deferred call failed")
				end)
				error("call failed")
			end)

			assert.are.equal(2, #reported)
			assert.matches("call failed", reported[1])
			assert.matches("deferred call failed", reported[2])
		end)

		it("ends a cascade that never stops deferring, with an error, and runs the next batch normally", function()
			local cascadeCount = 0
			local function deferAgain()
				cascadeCount = cascadeCount + 1
				batch.Defer(deferAgain)
			end
			batch.Run(batch.Defer, deferAgain)

			assert.is_true(cascadeCount > 1)
			assert.are.equal(1, #logged)

			local ran = false
			batch.Run(batch.Defer, function()
				ran = true
			end)
			assert.is_true(ran)
			assert.are.equal(1, #logged)
		end)
	end)

	describe("Deferred execution with values that must resolve", function()
		it("calls once for a subject deferred several times, after the last change", function()
			local subject = { value = 1 }
			local readValues = {}
			local function readSubject(deferred)
				readValues[#readValues + 1] = deferred.value
			end

			batch.Run(function()
				batch.DeferNetValue(readSubject, subject)
				subject.value = 2
				batch.DeferNetValue(readSubject, subject)
				subject.value = 3
			end)

			assert.are.same({ 3 }, readValues)
		end)

		it("calls once for each subject", function()
			local calledWith = {}
			local first, second = {}, {}
			batch.Run(function()
				batch.DeferNetValue(function(subject)
					calledWith[#calledWith + 1] = subject
				end, first)
				batch.DeferNetValue(function(subject)
					calledWith[#calledWith + 1] = subject
				end, second)
			end)

			assert.are.equal(2, #calledWith)
			assert.are.equal(first, calledWith[1])
			assert.are.equal(second, calledWith[2])
		end)

		-- A change made after the subject was read would otherwise be lost.
		it("calls again for a subject deferred after its call, with the later value", function()
			local subject = { value = 1 }
			local readValues = {}
			local function readSubject(deferred)
				readValues[#readValues + 1] = deferred.value
			end

			batch.Run(function()
				batch.DeferNetValue(readSubject, subject)
				batch.Defer(function()
					batch.Defer(function()
						subject.value = 2
						batch.DeferNetValue(readSubject, subject)
					end)
				end)
			end)

			assert.are.same({ 1, 2 }, readValues)
		end)

		it("calls again for a subject its own call defers", function()
			local subject = {}
			local callCount = 0
			local function changeSubjectOnce(deferred)
				callCount = callCount + 1
				if callCount == 1 then
					batch.DeferNetValue(changeSubjectOnce, deferred)
				end
			end

			batch.Run(batch.DeferNetValue, changeSubjectOnce, subject)

			assert.are.equal(2, callCount)
		end)

		it("calls for its subject in the next batch after a cascade was ended", function()
			local subject = {}
			local function deferAgain()
				batch.DeferNetValue(function() end, subject)
				batch.Defer(deferAgain)
			end
			batch.Run(batch.Defer, deferAgain)

			local called = false
			batch.Run(batch.DeferNetValue, function()
				called = true
			end, subject)
			assert.is_true(called)
		end)
	end)
end)
