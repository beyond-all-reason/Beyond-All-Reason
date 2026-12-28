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
				scheduler.Defer("trigger", function()
					ran[#ran + 1] = "deferred"
				end)
				ran[#ran + 1] = "handler"
			end)

			assert.are.same({ "handler", "deferred" }, ran)
		end)

		it("defers to the end of the outer event when called inside one", function()
			local ran = {}
			scheduler.HandleEvent(function()
				scheduler.HandleEvent(function()
					scheduler.Defer("trigger", function()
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
				scheduler.Defer("trigger", function()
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
			scheduler.Defer("trigger", function(...)
				received = { ... }
			end, "a", "b")

			assert.are.same({ "a", "b" }, received)
		end)

		it("makes the calls that a function outside an event defers before returning", function()
			local ran = {}
			scheduler.Defer("trigger", function()
				scheduler.Defer("trigger", function()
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
					scheduler.Defer("trigger", function()
						ran[#ran + 1] = i
					end)
				end
			end)

			assert.are.same({ 1, 2, 3, 4, 5 }, ran)
		end)

		it("makes a round's calls before any that they defer", function()
			local ran = {}
			scheduler.HandleEvent(function()
				scheduler.Defer("trigger", function()
					ran[#ran + 1] = "first"
					scheduler.Defer("trigger", function()
						ran[#ran + 1] = "deferred by first"
					end)
				end)
				scheduler.Defer("trigger", function()
					ran[#ran + 1] = "second"
				end)
			end)

			assert.are.same({ "first", "second", "deferred by first" }, ran)
		end)

		it("runs a later round in the order of the outer events, and the groups of one event by name", function()
			local ran = {}
			local function deferForGroups(groupKeys)
				for _, groupKey in ipairs(groupKeys) do
					scheduler.Defer(groupKey, function()
						ran[#ran + 1] = groupKey
					end)
				end
			end
			scheduler.HandleEvent(function()
				deferForGroups({ "b", "a" })
				scheduler.Defer("c", function()
					scheduler.HandleEvent(deferForGroups, { "f", "e" })
					scheduler.HandleEvent(deferForGroups, { "d", "c" })
				end)
			end)

			assert.are.same({ "a", "b", "e", "f", "c", "d" }, ran)
		end)

		it("makes the calls that one call defers in the same order, whatever their names", function()
			local ran = {}
			local function deferCall(groupKey)
				scheduler.Defer(groupKey, function()
					ran[#ran + 1] = groupKey
				end)
			end
			scheduler.HandleEvent(scheduler.Defer, "first", function()
				deferCall("e")
				deferCall("d")
				scheduler.HandleEvent(deferCall, "c")
				deferCall("b")
				scheduler.HandleEvent(deferCall, "a")
			end)

			assert.are.same({ "e", "d", "c", "b", "a" }, ran)
		end)

		it("runs a round's triggers before its other groups, whatever their names and events", function()
			local ran = {}
			local function deferBoth(suffix)
				scheduler.Defer("a", function()
					ran[#ran + 1] = "a" .. suffix
				end)
				scheduler.HandleEvent(scheduler.Defer, { triggerID = "b" }, function()
					ran[#ran + 1] = "trigger b" .. suffix
				end)
			end
			scheduler.HandleEvent(function()
				deferBoth("")
				scheduler.Defer("c", scheduler.HandleEvent, deferBoth, " later")
				scheduler.Defer("d", scheduler.HandleEvent, deferBoth, " last")
			end)

			assert.are.same({ "trigger b", "a", "trigger b later", "trigger b last", "a later", "a last" }, ran)
		end)

		it("logs an error in a deferred call and still makes the rest", function()
			local ran = {}
			scheduler.HandleEvent(function()
				scheduler.Defer("trigger", function()
					error("deferred call failed")
				end)
				scheduler.Defer("trigger", function()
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
				scheduler.Defer("trigger", function()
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
				scheduler.Defer("trigger", deferAgain)
			end
			scheduler.HandleEvent(scheduler.Defer, "trigger", deferAgain)

			assert.are.equal(100, cascadeCount)
			assert.are.equal(1, #logged)
			assert.matches("for 100 rounds and 101 calls", logged[1])

			local ran = false
			scheduler.HandleEvent(scheduler.Defer, "trigger", function()
				ran = true
			end)
			assert.is_true(ran)
			assert.are.equal(1, #logged)
		end)

		it("ends a cascade inside a round that defers too many calls", function()
			local runCount = 0
			local function deferTen()
				runCount = runCount + 1
				for _ = 1, 10 do
					scheduler.Defer("trigger", deferTen)
				end
			end
			scheduler.HandleEvent(scheduler.Defer, "trigger", deferTen)

			assert.are.equal(30001, runCount)
			assert.are.equal(1, #logged)
			assert.matches("for 6 rounds and 300011 calls", logged[1])
		end)

		it("ends a cascade whose calls handle too many events", function()
			local runCount = 0
			local function handleEvents()
				runCount = runCount + 1
				for _ = 1, 1000 do
					scheduler.HandleEvent(function() end)
				end
				scheduler.Defer("trigger", handleEvents)
			end
			scheduler.HandleEvent(scheduler.Defer, "trigger", handleEvents)

			assert.are.equal(51, runCount)
			assert.are.equal(1, #logged)
		end)

		it("limits the calls after the first round, in however many rounds they are made", function()
			local runCount
			local function deferRounds(roundCount)
				runCount = runCount + 1
				if roundCount > 1 then
					scheduler.Defer("trigger", deferRounds, roundCount - 1)
				end
			end
			local function runCascades(cascadeCount, roundCount)
				runCount = 0
				scheduler.HandleEvent(function()
					for _ = 1, cascadeCount do
						scheduler.Defer("trigger", deferRounds, roundCount)
					end
				end)
			end

			for errorCount, roundCount in ipairs({ 2, 61 }) do
				local cascadeCount = 300000 / (roundCount - 1)
				runCascades(cascadeCount, roundCount)
				assert.are.equal(cascadeCount * roundCount, runCount)
				assert.are.equal(errorCount - 1, #logged)

				runCascades(cascadeCount + 1, roundCount)
				assert.is_true(runCount < (cascadeCount + 1) * roundCount)
				assert.are.equal(errorCount, #logged)
			end
		end)

		it("never ends a cascade for the net values that each round reads", function()
			local conditions = {}
			for index = 1, 6000 do
				conditions[index] = {}
			end
			local runCount = 0
			local function deferRounds(roundCount)
				runCount = runCount + 1
				for _, condition in ipairs(conditions) do
					scheduler.DeferActivationOncePerRound(function() end, function() end, condition)
				end
				if roundCount > 1 then
					scheduler.Defer("trigger", deferRounds, roundCount - 1)
				end
			end
			scheduler.HandleEvent(scheduler.Defer, "trigger", deferRounds, 60)

			assert.are.equal(60, runCount)
			assert.are.equal(0, #logged)
		end)

		it("makes every call deferred before the first round, however many there are", function()
			local runCount = 0
			scheduler.HandleEvent(function()
				for _ = 1, 20000 do
					scheduler.Defer("trigger", function()
						runCount = runCount + 1
					end)
				end
			end)

			assert.are.equal(20000, runCount)
			assert.are.equal(0, #logged)
		end)

		it("makes every call that one function defers, however many there are, and what they defer", function()
			local runCount = 0
			local function countRun()
				runCount = runCount + 1
			end
			scheduler.HandleEvent(scheduler.Defer, "trigger", function()
				for _ = 1, 20000 do
					scheduler.Defer("trigger", countRun)
				end
				scheduler.Defer("trigger", scheduler.Defer, "trigger", countRun)
			end)

			assert.are.equal(20001, runCount)
			assert.are.equal(0, #logged)
		end)

		it("runs the next round after one that tries thousands of activations", function()
			for _, isAccepted in ipairs({ true, false }) do
				local attemptCount, hasRun = 0, false
				local function tryActivate()
					attemptCount = attemptCount + 1
					return isAccepted
				end
				scheduler.HandleEvent(scheduler.Defer, "trigger", scheduler.Defer, "trigger", function()
					for _ = 1, 20000 do
						scheduler.DeferActivation(tryActivate, function() end, "trigger")
					end
					scheduler.Defer("trigger", scheduler.Defer, "trigger", function()
						hasRun = true
					end)
				end)

				assert.are.equal(20000, attemptCount)
				assert.is_true(hasRun)
				assert.are.equal(0, #logged)
			end
		end)

		it("makes the later calls of one event in the order of the groups' names", function()
			for _, groupKeys in ipairs({ { "a", "b" }, { "b", "a" } }) do
				local ran = {}
				scheduler.HandleEvent(scheduler.Defer, "trigger", function()
					scheduler.HandleEvent(function()
						for _, groupKey in ipairs(groupKeys) do
							scheduler.HandleKeyedEvent("unit", scheduler.Defer, groupKey, function()
								ran[#ran + 1] = groupKey
							end)
						end
					end)
				end)
				assert.are.same({ "a", "b" }, ran)
			end
		end)
	end)

	describe("Waiting for a run", function()
		local ran ---@type string[]

		local function run(label)
			ran[#ran + 1] = label
		end

		before_each(function()
			ran = {}
			scheduler.Wait()
		end)

		it("makes the calls that separate events defer at the next run", function()
			scheduler.HandleEvent(scheduler.Defer, "a", run, "a")
			scheduler.Defer("b", run, "b")
			scheduler.DeferActivation(function()
				return true
			end, run, "c")
			assert.are.same({}, ran)

			scheduler.Run()
			assert.are.same({ "a", "b", "c" }, ran)

			scheduler.Defer("after", run, "after")
			assert.are.same({ "a", "b", "c", "after" }, ran)
		end)

		it("runs the first round in the order of the groups' names, and later rounds event by event", function()
			local function deferForGroups(...)
				for _, groupKey in ipairs({ ... }) do
					scheduler.Defer(groupKey, run, groupKey)
				end
			end
			scheduler.Defer("b", function()
				run("b")
				scheduler.HandleEvent(deferForGroups, "f", "e")
				scheduler.HandleEvent(deferForGroups, "d", "c")
			end)
			scheduler.Defer("a", run, "a")
			scheduler.Run()

			assert.are.same({ "a", "b", "e", "f", "c", "d" }, ran)
		end)

		it("calls the functions given to DeferFirst before the first round, and immediately during a round", function()
			scheduler.Defer("trigger", function()
				scheduler.DeferFirst(run, "during the round")
				run("round")
			end)
			scheduler.DeferFirst(run, "first")
			scheduler.Run()

			assert.are.same({ "first", "during the round", "round" }, ran)
		end)

		it(
			"calls the functions given to DeferLast after the last round, and then makes the calls that they defer",
			function()
				scheduler.DeferLast(function()
					run("last")
					scheduler.Defer("trigger", run, "deferred by last")
				end)
				scheduler.Defer("trigger", function()
					scheduler.Defer("trigger", run, "second round")
				end)
				scheduler.Run()

				assert.are.same({ "second round", "last", "deferred by last" }, ran)
			end
		)
	end)

	describe("Deferred activations", function()
		local ran ---@type string[]

		local function run(label)
			ran[#ran + 1] = "ran " .. label
		end

		local function accept(label)
			ran[#ran + 1] = "accepted " .. label
			return true
		end

		local function refuse(label)
			ran[#ran + 1] = "refused " .. label
			return false
		end

		before_each(function()
			ran = {}
		end)

		it("are all tried before the round makes any call", function()
			scheduler.HandleEvent(function()
				scheduler.DeferActivation(accept, run, "first")
				scheduler.Defer("trigger", run, "function")
				scheduler.DeferActivation(accept, run, "second")
			end)

			assert.are.same({ "accepted first", "accepted second", "ran first", "ran second", "ran function" }, ran)
		end)

		it("make only the calls whose attempts returned true", function()
			scheduler.HandleEvent(function()
				scheduler.DeferActivation(refuse, run, "first")
				scheduler.DeferActivation(accept, run, "second")
			end)

			assert.are.same({ "refused first", "accepted second", "ran second" }, ran)
		end)

		it("log an error in an attempt, drop its call, and try the rest", function()
			scheduler.HandleEvent(function()
				scheduler.DeferActivation(function()
					error("attempt failed")
				end, run, "first")
				scheduler.DeferActivation(accept, run, "second")
			end)

			assert.are.same({ "accepted second", "ran second" }, ran)
			assert.are.equal(1, #logged)
			assert.matches("attempt failed", logged[1])
		end)

		it("are tried in the next round when a round defers them", function()
			scheduler.HandleEvent(function()
				scheduler.Defer("trigger", function()
					scheduler.DeferActivation(accept, run, "later")
				end)
				scheduler.Defer("trigger", run, "function")
			end)

			assert.are.same({ "ran function", "accepted later", "ran later" }, ran)
		end)

		it("pass their arguments to the attempt and the function, outside an event", function()
			local received = {}
			scheduler.DeferActivation(function(...)
				received[1] = { ... }
				return true
			end, function(a, b)
				received[2] = { a, b }
			end, "a", "b")

			assert.are.same({ { "a", "b" }, { "a", "b" } }, received)
		end)

		it("never keep an occurrence after the last round", function()
			local occurrences = setmetatable({ {} }, { __mode = "v" })
			scheduler.HandleEvent(function()
				scheduler.DeferActivationForOccurrence(function() end, run, "trigger", occurrences[1])
			end)
			collectgarbage()
			assert.is_nil(occurrences[1])
		end)

		it("run in the round that starts when RoundStarted's callback defers them", function()
			local evaluated = {}
			local function readEvents(groupKey)
				evaluated[#evaluated + 1] = groupKey .. " with " .. #scheduler.GetRoundEvents("a") .. " of a"
				return true
			end
			scheduler.RoundStarted(function()
				scheduler.DeferActivation(readEvents, run, "a")
			end)

			scheduler.HandleEvent(scheduler.DeferActivation, readEvents, function()
				scheduler.DeferActivation(readEvents, run, "c")
			end, "b")

			assert.are.same({ "a with 1 of a", "b with 1 of a", "c with 1 of a", "a with 1 of a" }, evaluated)
		end)
	end)

	describe("While a round tries its activations,", function()
		local function run() end

		it("GetRoundEvents returns every event of the group key's deferrals", function()
			local first, second = {}, {}
			local roundEvents = {}
			local function readEvents(groupKey)
				roundEvents[groupKey] = scheduler.GetRoundEvents(groupKey)
			end
			local function deferTwice()
				scheduler.HandleEvent(scheduler.DeferActivation, readEvents, run, first)
				scheduler.HandleEvent(scheduler.DeferActivation, readEvents, run, second)
			end

			scheduler.Wait()
			scheduler.HandleEvent(deferTwice)
			scheduler.DeferActivation(readEvents, run, first)
			scheduler.Run()

			assert.are.same({ 1, 2 }, roundEvents[first])
			assert.are.same({ 1 }, roundEvents[second])
			assert.are.same({}, scheduler.GetRoundEvents(first))
		end)

		it("GetRoundEvents returns the occurrence of each event that has one", function()
			local roundOccurrences
			local function readOccurrences(groupKey)
				local _, occurrences = scheduler.GetRoundEvents(groupKey)
				roundOccurrences = occurrences
			end

			local occurrence = {}
			scheduler.HandleEvent(scheduler.DeferActivationForOccurrence, readOccurrences, run, "trigger", occurrence)
			assert.are.equal(occurrence, roundOccurrences[1])

			scheduler.HandleEvent(scheduler.DeferActivation, readOccurrences, run, "trigger")
			assert.is_nil(roundOccurrences[1])
		end)

		it("GetRoundEvents returns one event for everything handled with the same key before a run", function()
			local roundEvents
			local function readEvents(groupKey)
				roundEvents = scheduler.GetRoundEvents(groupKey)
			end

			for _ = 1, 2 do
				scheduler.Wait()
				scheduler.HandleKeyedEvent("a", scheduler.DeferActivation, readEvents, run, "trigger")
				scheduler.HandleKeyedEvent("b", scheduler.DeferActivation, readEvents, run, "trigger")
				scheduler.HandleKeyedEvent("a", scheduler.DeferActivation, readEvents, run, "trigger")
				scheduler.HandleEvent(
					scheduler.HandleKeyedEvent,
					"a",
					scheduler.DeferActivation,
					readEvents,
					run,
					"trigger"
				)
				scheduler.Run()
				assert.are.same({ 1, 2, 1, 1 }, roundEvents)
			end
		end)

		it("GetRoundCache returns the same table for each activation, and a new one in the next round", function()
			local cachedCounts = {}
			local function read()
				local roundCache = scheduler.GetRoundCache("counts")
				roundCache.count = (roundCache.count or 0) + 1
				cachedCounts[#cachedCounts + 1] = roundCache.count
				return true
			end

			scheduler.HandleEvent(function()
				scheduler.DeferActivation(read, function()
					scheduler.DeferActivation(read, run, "a")
				end, "a")
				scheduler.DeferActivation(read, run, "a")
				scheduler.DeferActivation(read, run, "b")
			end)

			assert.are.same({ 1, 2, 3, 1 }, cachedCounts)
		end)
	end)

	describe("Activations deferred once per round", function()
		local function run() end

		it("are tried once for a condition deferred several times, after the last change", function()
			local condition = { value = 1 }
			local readValues = {}
			local function readCondition(deferred)
				readValues[#readValues + 1] = deferred.value
			end

			scheduler.HandleEvent(function()
				scheduler.DeferActivationOncePerRound(readCondition, run, condition)
				condition.value = 2
				scheduler.DeferActivationOncePerRound(readCondition, run, condition)
				condition.value = 3
			end)

			assert.are.same({ 3 }, readValues)
		end)

		it("are tried once for each condition", function()
			local calledWith = {}
			local first, second = {}, {}
			scheduler.HandleEvent(function()
				scheduler.DeferActivationOncePerRound(function(condition)
					calledWith[#calledWith + 1] = condition
				end, run, first)
				scheduler.DeferActivationOncePerRound(function(condition)
					calledWith[#calledWith + 1] = condition
				end, run, second)
			end)

			assert.are.equal(2, #calledWith)
			assert.are.equal(first, calledWith[1])
			assert.are.equal(second, calledWith[2])
		end)

		-- A change made after the condition was read would otherwise be lost.
		it("are tried again for a condition deferred after its attempt, with the later value", function()
			local condition = { value = 1 }
			local readValues = {}
			local function readCondition(deferred)
				readValues[#readValues + 1] = deferred.value
			end

			scheduler.HandleEvent(function()
				scheduler.DeferActivationOncePerRound(readCondition, run, condition)
				scheduler.Defer("trigger", function()
					scheduler.Defer("trigger", function()
						condition.value = 2
						scheduler.DeferActivationOncePerRound(readCondition, run, condition)
					end)
				end)
			end)

			assert.are.same({ 1, 2 }, readValues)
		end)

		it("are tried again for a condition that its function defers", function()
			local condition = {}
			local attemptCount = 0
			local function tryActivate()
				attemptCount = attemptCount + 1
				return attemptCount == 1
			end
			local function changeCondition(deferred)
				scheduler.DeferActivationOncePerRound(tryActivate, changeCondition, deferred)
			end

			scheduler.HandleEvent(scheduler.DeferActivationOncePerRound, tryActivate, changeCondition, condition)

			assert.are.equal(2, attemptCount)
		end)

		it("are tried for the condition in the next event after a cascade was ended", function()
			local condition = {}
			local function deferAgain()
				scheduler.DeferActivationOncePerRound(function() end, run, condition)
				scheduler.Defer("trigger", deferAgain)
			end
			scheduler.HandleEvent(scheduler.Defer, "trigger", deferAgain)

			local tried = false
			scheduler.HandleEvent(scheduler.DeferActivationOncePerRound, function()
				tried = true
			end, run, condition)
			assert.is_true(tried)
		end)
	end)
end)
