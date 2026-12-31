---
--- Covers the trigger gadget's metric evaluation and event counting.
--- `deferEvaluation` and `deferActivation` are file locals, handed out through
--- the dependency table the gadget injects into the statistics module. Stubbing
--- that module out captures the real functions and lets them be called directly.
---
--- The behaviour under test is that a condition reports progress only when it is
--- actually eligible to fire. A condition outside the current stage still has
--- its value or tally tracked, so earlier play still counts once the stage
--- arrives, but it must not report progress to the player before then.
---

local MissionSpecEnv = require("mission_api.spec_helper")

local STATISTICS_PATH = "luarules/mission_api/statistics.lua"

local conditionsLoader = VFS.Include("luarules/mission_api/conditions_loader.lua")

local deferEvaluation, deferActivation
local increments = {}

local function installMissionApi(currentStageID)
	GG["MissionAPI"] = {
		Difficulty = 0,
		CurrentStageID = currentStageID,
		Triggers = {},
		Objectives = {},
		trackedUnitNames = {},
		ConditionDefinitions = {
			Types = {},
			Callins = {},
			Kinds = {},
		},
		Modules = {
			SeismicContacts = { UpdateInterval = 30 },
			UnitQuery = { DoesUnitMatch = function() end },
			AreaTracking = { TrackUnitsInArea = function() end },
			DetectionLevels = {},
			Scheduler = VFS.Include("luarules/mission_api/scheduler.lua"),
			Variables = { VariableWritten = function() end },
			CameraAreas = { UpdateIntervalFrames = 15, Watch = function() end, Update = function() end },
			Camera = { CameraControlChanged = function() end, CameraActionChanged = function() end },
			Cutscenes = { CutsceneChanged = function() end, CutsceneTicked = function() end },
			Interface = { PublishAwaitedKinds = function() end },
			AiSignals = {},
			Stages = {
				GetCurrentStageID = function()
					return GG["MissionAPI"].CurrentStageID
				end,
				StageChanged = function() end,
			},
			Tracking = {
				DoesUnitHaveName = function()
					return false
				end,
				UntrackUnitID = function() end,
				DoesFeatureHaveName = function()
					return false
				end,
				UntrackFeatureID = function() end,
			},
		},
	}
end

local function loadGadget()
	local env = MissionSpecEnv.new({
		-- The gadget removes itself outside a mission.
		Spring = {
			GetGameRulesParam = function(name)
				return name == "inMission"
			end,
		},
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
			RemoveGadget = function() end,
			RemoveCallIn = function() end,
			UpdateCallIn = function() end,
			RegisterLuaMsg = function() end,
		},
		includes = {
			-- The real action invoker needs loaded action definitions, and no action fires here.
			["luarules/mission_api/action_invoker.lua"] = { Invoke = function() end },
			-- Hand back a statistics stub whose Init keeps the injected functions.
			[STATISTICS_PATH] = {
				Init = function(dependencies)
					deferEvaluation = dependencies.deferEvaluation
					deferActivation = dependencies.deferActivation
				end,
				Increment = function(conditionType, teamID)
					increments[#increments + 1] = { conditionType, teamID }
				end,
				Decrement = function() end,
			},
		},
	})

	-- The gadget defines itself onto the env's `gadget` as a side effect.
	MissionSpecEnv.include(env, "luarules/gadgets/api_missions_triggers.lua")
	env.gadget:Initialize()
	return env
end

--- Loads a trigger from its mission form into GG["MissionAPI"].Triggers, as api_missions.lua does,
--- and returns its condition.
local function loadCondition(triggerID, rawTrigger)
	local trigger = conditionsLoader.ProcessRawTriggers({ [triggerID] = rawTrigger })[triggerID]
	GG["MissionAPI"].Triggers[triggerID] = trigger
	return trigger.condition
end

--- A metric condition and its trigger, shaped the way objectives_loader builds them.
local function metricCondition(stages, reported)
	return loadCondition("metric", {
		type = "UnitsOwned",
		parameters = {},
		atMost = 0,
		settings = { stages = stages },
		onProgress = function(value)
			reported[#reported + 1] = value
		end,
	})
end

describe("mission_api trigger gadget metric evaluation", function()
	before_each(function()
		installMissionApi("secondStage")
		loadGadget()
	end)

	it("exposes deferEvaluation through the statistics injection", function()
		assert.is_function(deferEvaluation)
	end)

	it("reports progress for a metric in the current stage", function()
		local reported = {}
		deferEvaluation(metricCondition({ "secondStage" }, reported), 4)

		assert.are.same({ 4 }, reported)
	end)

	it("reports progress for a metric with no stage restriction", function()
		local reported = {}
		deferEvaluation(metricCondition({}, reported), 7)

		assert.are.same({ 7 }, reported)
	end)

	-- An objective listed only under a later stage would otherwise announce its
	-- progress from the first frame, before the player can act on it.
	it("stays quiet for a metric belonging to another stage", function()
		local reported = {}
		deferEvaluation(metricCondition({ "thirdStage" }, reported), 4)

		assert.are.same({}, reported)
	end)

	it("still tracks the value while out of stage, so the edge is not lost", function()
		local reported = {}
		local condition = metricCondition({ "thirdStage" }, reported)

		-- 0 satisfies `atMost = 0`, so only the stage keeps the edge unconsumed.
		deferEvaluation(condition, 0)

		assert.are.equal(0, condition.lastValue)
		assert.is_false(condition.metricSatisfied)
	end)
end)

--- An event condition with a `count` and its trigger, shaped the way the loaders build them.
local function eventCondition(stages, count, reported, fired)
	return loadCondition("event", {
		type = "TotalUnitsKilled",
		parameters = {},
		count = count,
		settings = { stages = stages },
		onProgress = function(occurrences)
			reported[#reported + 1] = occurrences
		end,
		onActivate = function()
			fired[#fired + 1] = true
		end,
	})
end

describe("mission_api trigger gadget event counting", function()
	before_each(function()
		installMissionApi("secondStage")
		loadGadget()
	end)

	it("reports each occurrence and fires on the count", function()
		local reported, fired = {}, {}
		local condition = eventCondition({ "secondStage" }, 3, reported, fired)

		deferActivation(condition)
		deferActivation(condition)
		deferActivation(condition)

		assert.are.same({ 1, 2 }, reported)
		assert.are.equal(1, #fired)
	end)

	it("counts occurrences while out of stage, without reporting or firing", function()
		local reported, fired = {}, {}
		local condition = eventCondition({ "thirdStage" }, 3, reported, fired)

		deferActivation(condition)
		deferActivation(condition)
		deferActivation(condition)

		assert.are.equal(3, condition.occurrenceCount)
		assert.are.same({}, reported)
		assert.are.same({}, fired)
	end)

	-- Kills made before the stage began still count towards its objective, as
	-- statistics conditions always have.
	it("fires on the next occurrence once its stage arrives with the count already met", function()
		local reported, fired = {}, {}
		local condition = eventCondition({ "thirdStage" }, 3, reported, fired)

		deferActivation(condition)
		deferActivation(condition)
		deferActivation(condition)
		GG["MissionAPI"].CurrentStageID = "thirdStage"
		deferActivation(condition)

		assert.are.equal(1, #fired)
	end)
end)

describe("mission_api trigger gadget metric samples within one callin", function()
	local scheduler ---@type table

	before_each(function()
		installMissionApi(nil)
		loadGadget()
		scheduler = GG["MissionAPI"].Modules.Scheduler
	end)

	--- A repeating metric trigger that has activated once and whose value is still in range.
	local function satisfiedRepeatingCondition()
		local condition = loadCondition("t", {
			type = "UnitsOwned",
			parameters = {},
			atLeast = 5,
			settings = { repeating = true },
			actions = {},
		})
		condition.metricSatisfied = true
		condition.lastValue = 7
		condition.trigger.triggered = true
		condition.trigger.repeatCount = 1
		return condition
	end

	it("does not fire again for a value that leaves its range and comes back before the callin ends", function()
		local condition = satisfiedRepeatingCondition()

		scheduler.HandleEvent(function()
			GG["MissionAPI"].EvaluateMetric("t", 3)
			GG["MissionAPI"].EvaluateMetric("t", 7)
		end)

		assert.are.equal(1, condition.trigger.repeatCount)
	end)

	it("fires on each callin's net value, for every sequence of samples", function()
		local IN_RANGE, OUT_OF_RANGE = 7, 3
		local MAX_SAMPLES_PER_CALLIN, MAX_CALLINS = 4, 3

		-- Every sequence of in- and out-of-range samples, one to MAX_SAMPLES_PER_CALLIN long.
		local callinSamples = {}
		local function addCallinSamples(samples)
			if #samples > 0 then
				callinSamples[#callinSamples + 1] = samples
			end
			if #samples < MAX_SAMPLES_PER_CALLIN then
				for _, value in ipairs({ IN_RANGE, OUT_OF_RANGE }) do
					local longer = { unpack(samples) }
					longer[#longer + 1] = value
					addCallinSamples(longer)
				end
			end
		end
		addCallinSamples({})

		local failures = {}

		local function runCase(callins, startsSatisfied, repeating)
			local condition = loadCondition("t", {
				type = "UnitsOwned",
				parameters = {},
				atLeast = 5,
				settings = { repeating = repeating },
				actions = {},
			})
			local trigger = condition.trigger
			condition.metricSatisfied = startsSatisfied
			condition.lastValue = startsSatisfied and IN_RANGE or OUT_OF_RANGE
			trigger.triggered = startsSatisfied
			trigger.repeatCount = startsSatisfied and 1 or 0

			-- The specification: fire when the net value enters the range, re-arm when it leaves.
			local netValueInRange, expectedRepeatCount = startsSatisfied, trigger.repeatCount
			for callinIndex, samples in ipairs(callins) do
				scheduler.HandleEvent(function()
					for _, value in ipairs(samples) do
						GG["MissionAPI"].EvaluateMetric("t", value)
					end
				end)

				local inRange = samples[#samples] >= condition.atLeast
				if inRange and not netValueInRange and (repeating or expectedRepeatCount == 0) then
					expectedRepeatCount = expectedRepeatCount + 1
				end
				netValueInRange = inRange

				if trigger.repeatCount ~= expectedRepeatCount then
					local described = {}
					for i = 1, callinIndex do
						described[i] = "{" .. table.concat(callins[i], ",") .. "}"
					end
					failures[#failures + 1] = string.format(
						"start %s, %s, callins %s: activated %d times, expected %d",
						startsSatisfied and "satisfied" or "unsatisfied",
						repeating and "repeating" or "once",
						table.concat(described, " "),
						trigger.repeatCount,
						expectedRepeatCount
					)
					break
				end
			end

			-- Leaves the condition out of range, so the gadget's pending conditions drop it when they are next evaluated.
			scheduler.HandleEvent(GG["MissionAPI"].EvaluateMetric, "t", OUT_OF_RANGE)
		end

		local function runCallins(callins, startsSatisfied, repeating)
			if #callins > 0 then
				runCase(callins, startsSatisfied, repeating)
			end
			if #callins < MAX_CALLINS then
				for _, samples in ipairs(callinSamples) do
					local longer = { unpack(callins) }
					longer[#longer + 1] = samples
					runCallins(longer, startsSatisfied, repeating)
				end
			end
		end

		for _, startsSatisfied in ipairs({ true, false }) do
			for _, repeating in ipairs({ true, false }) do
				runCallins({}, startsSatisfied, repeating)
			end
		end

		assert.are.equal(0, #failures, table.concat(failures, ";", 1, math.min(#failures, 12)))
	end)
end)

describe("mission_api trigger gadget kill statistic", function()
	local env ---@type table

	before_each(function()
		installMissionApi(nil)
		GG["MissionAPI"].ConditionDefinitions.Types = {
			TotalUnitsLost = "TotalUnitsLost",
			TotalUnitsKilled = "TotalUnitsKilled",
		}
		GG["MissionAPI"].Modules.UnitMarkers = { RemoveUnitMarkers = function() end }
		env = loadGadget()
		env.UnitDefs[1] = { name = "armpw" }
		increments = {}
	end)

	local function killedTeams()
		local teams = {}
		for _, increment in ipairs(increments) do
			if increment[1] == "TotalUnitsKilled" then
				teams[#teams + 1] = increment[2]
			end
		end
		return teams
	end

	it("counts a kill of another alliance's unit under a ceasefire", function()
		env.Spring.AreTeamsAllied = function()
			return true
		end
		env.gadget:UnitDestroyed(100, 1, 0, 50, 1, 1, 7)
		assert.are.same({ 1 }, killedTeams())
	end)

	it("does not count a kill of a unit in the killer's alliance", function()
		env.gadget:UnitDestroyed(100, 1, 0, 50, 1, 0, 7)
		assert.are.same({}, killedTeams())
	end)
end)
