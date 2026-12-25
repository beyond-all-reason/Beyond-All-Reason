local MissionSpecEnv = require("mission_api.spec_helper")

local SCHEDULER_PATH = "luarules/mission_api/scheduler.lua"

describe("mission_api.scheduler", function()
	local scheduler, logged ---@type table, string[]

	before_each(function()
		logged = {}
		local env = MissionSpecEnv.new({
			Spring = {
				Log = function(_, _, message)
					logged[#logged + 1] = message
				end,
			},
		})
		scheduler = MissionSpecEnv.include(env, SCHEDULER_PATH)
	end)

	describe("Handling an event", function()
		it("passes the arguments to the function", function()
			local received
			scheduler.HandleEvent(function(...)
				received = { ... }
			end, 1, "two", 3)

			assert.are.same({ 1, "two", 3 }, received)
		end)

		it("makes every call deferred for the event before it returns", function()
			local ran = {}
			scheduler.HandleEvent(function()
				scheduler.Defer(function()
					ran[#ran + 1] = "deferred"
				end)
				ran[#ran + 1] = "handler"
			end)

			assert.are.same({ "handler", "deferred" }, ran)
		end)

		it("defers to the end of the outermost event when called inside one", function()
			local ran = {}
			scheduler.HandleEvent(function()
				scheduler.HandleEvent(function()
					scheduler.Defer(function()
						ran[#ran + 1] = "deferred"
					end)
				end)
				ran[#ran + 1] = "after the inner event"
			end)

			assert.are.same({ "after the inner event", "deferred" }, ran)
		end)

		it("logs an error in its function and still makes the calls deferred before it", function()
			local ran = false
			scheduler.HandleEvent(function()
				scheduler.Defer(function()
					ran = true
				end)
				error("call failed")
			end)

			assert.is_true(ran)
			assert.are.equal(1, #logged)
			assert.matches("call failed", logged[1])
		end)
	end)

	describe("Deferring calls", function()
		it("calls the function immediately, with its arguments, outside an event", function()
			local received
			scheduler.Defer(function(...)
				received = { ... }
			end, "a", "b", "c", "d")

			assert.are.same({ "a", "b", "c", "d" }, received)
		end)

		it("makes the calls that a function outside an event defers before returning", function()
			local ran = {}
			scheduler.Defer(function()
				scheduler.Defer(function()
					ran[#ran + 1] = "deferred"
				end)
				ran[#ran + 1] = "function"
			end)

			assert.are.same({ "function", "deferred" }, ran)
		end)

		it("makes deferred calls in the order they were deferred", function()
			local ran = {}
			scheduler.HandleEvent(function()
				for i = 1, 5 do
					scheduler.Defer(function()
						ran[#ran + 1] = i
					end)
				end
			end)

			assert.are.same({ 1, 2, 3, 4, 5 }, ran)
		end)

		it("makes a round's calls before any that they defer", function()
			local ran = {}
			scheduler.HandleEvent(function()
				scheduler.Defer(function()
					ran[#ran + 1] = "first"
					scheduler.Defer(function()
						ran[#ran + 1] = "deferred by first"
					end)
				end)
				scheduler.Defer(function()
					ran[#ran + 1] = "second"
				end)
			end)

			assert.are.same({ "first", "second", "deferred by first" }, ran)
		end)

		it("logs an error in a deferred call and still makes the rest", function()
			local ran = {}
			scheduler.HandleEvent(function()
				scheduler.Defer(function()
					error("deferred call failed")
				end)
				scheduler.Defer(function()
					ran[#ran + 1] = "after the failure"
				end)
			end)

			assert.are.same({ "after the failure" }, ran)
			assert.are.equal(1, #logged)
			assert.matches("deferred call failed", logged[1])
		end)

		it("reports each failed call to the function given to ReportFailedCalls", function()
			local reported = {}
			scheduler.ReportFailedCalls(function(message)
				reported[#reported + 1] = message
			end)
			scheduler.HandleEvent(function()
				scheduler.Defer(function()
					error("deferred call failed")
				end)
				error("call failed")
			end)

			assert.are.equal(2, #reported)
			assert.matches("call failed", reported[1])
			assert.matches("deferred call failed", reported[2])
		end)

		it("ends a cascade that never stops deferring, with an error, and handles the next event normally", function()
			local cascadeCount = 0
			local function deferAgain()
				cascadeCount = cascadeCount + 1
				scheduler.Defer(deferAgain)
			end
			scheduler.HandleEvent(scheduler.Defer, deferAgain)

			assert.is_true(cascadeCount > 1)
			assert.are.equal(1, #logged)

			local ran = false
			scheduler.HandleEvent(scheduler.Defer, function()
				ran = true
			end)
			assert.is_true(ran)
			assert.are.equal(1, #logged)
		end)
	end)

	describe("Calls deferred once per round", function()
		it("are made once for a condition deferred several times, after the last change", function()
			local condition = { value = 1 }
			local readValues = {}
			local function readCondition(deferred)
				readValues[#readValues + 1] = deferred.value
			end

			scheduler.HandleEvent(function()
				scheduler.DeferOncePerRound(readCondition, condition)
				condition.value = 2
				scheduler.DeferOncePerRound(readCondition, condition)
				condition.value = 3
			end)

			assert.are.same({ 3 }, readValues)
		end)

		it("are made once for each condition", function()
			local calledWith = {}
			local first, second = {}, {}
			scheduler.HandleEvent(function()
				scheduler.DeferOncePerRound(function(condition)
					calledWith[#calledWith + 1] = condition
				end, first)
				scheduler.DeferOncePerRound(function(condition)
					calledWith[#calledWith + 1] = condition
				end, second)
			end)

			assert.are.equal(2, #calledWith)
			assert.are.equal(first, calledWith[1])
			assert.are.equal(second, calledWith[2])
		end)

		-- A change made after the condition was read would otherwise be lost.
		it("are made again for a condition deferred after its call, with the later value", function()
			local condition = { value = 1 }
			local readValues = {}
			local function readCondition(deferred)
				readValues[#readValues + 1] = deferred.value
			end

			scheduler.HandleEvent(function()
				scheduler.DeferOncePerRound(readCondition, condition)
				scheduler.Defer(function()
					scheduler.Defer(function()
						condition.value = 2
						scheduler.DeferOncePerRound(readCondition, condition)
					end)
				end)
			end)

			assert.are.same({ 1, 2 }, readValues)
		end)

		it("are made again for a condition that its function defers", function()
			local condition = {}
			local callCount = 0
			local function changeConditionOnce(deferred)
				callCount = callCount + 1
				if callCount == 1 then
					scheduler.DeferOncePerRound(changeConditionOnce, deferred)
				end
			end

			scheduler.HandleEvent(scheduler.DeferOncePerRound, changeConditionOnce, condition)

			assert.are.equal(2, callCount)
		end)

		it("are made for the condition in the next event after a cascade was ended", function()
			local condition = {}
			local function deferAgain()
				scheduler.DeferOncePerRound(function() end, condition)
				scheduler.Defer(deferAgain)
			end
			scheduler.HandleEvent(scheduler.Defer, deferAgain)

			local called = false
			scheduler.HandleEvent(scheduler.DeferOncePerRound, function()
				called = true
			end, condition)
			assert.is_true(called)
		end)
	end)
end)
