local statistics = VFS.Include("luarules/mission_api/statistics.lua")

describe("mission_api.statistics", function()
	-- TotalUnits* are cumulative tallies, so they are events; UnitsOwned is a
	-- level that moves both ways, so it is a metric. The engine routes them
	-- differently: events report each occurrence, metrics report their value.
	local EVENT_TYPE = 1
	local METRIC_TYPE = 2

	local conditionKinds = { [EVENT_TYPE] = "event", [METRIC_TYPE] = "metric" }

	---@type table<string, table>
	local conditions -- name -> condition
	---@type table[]
	local activated -- conditions passed to activateTrigger, in order
	---@type table[]
	local measured -- ordered list of { condition, value } handed to EvaluateMetric
	local scheduler ---@type table

	-- Fakes injected in place of the gadget's trigger core:
	local function processConditionsOfType(conditionType, func)
		for _, condition in pairs(conditions) do
			if condition.type == conditionType then
				func(condition)
			end
		end
	end

	local function activateTrigger(condition)
		activated[#activated + 1] = condition
		return true
	end

	local function evaluateLastValue(condition)
		measured[#measured + 1] = { condition = condition, value = condition.lastValue }
	end

	local function makeCondition(conditionType, parameters)
		return { type = conditionType, parameters = parameters }
	end

	before_each(function()
		conditions = {}
		activated = {}
		measured = {}
		GG["MissionAPI"] = {}
		scheduler = VFS.Include("luarules/mission_api/scheduler.lua")
		statistics.Init({
			processConditionsOfType = processConditionsOfType,
			activateTrigger = activateTrigger,
			evaluateLastValue = evaluateLastValue,
			conditionKinds = conditionKinds,
			scheduler = scheduler,
		})
	end)

	describe("event conditions (TotalUnits*)", function()

		it("reports every matching occurrence, leaving `count` to the caller", function()
			conditions.eventEach = makeCondition(EVENT_TYPE, { teamName = 0 })

			statistics.Increment(EVENT_TYPE, 0, "armwar", {})
			statistics.Increment(EVENT_TYPE, 0, "armwar", {})
			statistics.Increment(EVENT_TYPE, 0, "armwar", {})

			assert.are.equal(3, #activated)
		end)

		it("does not report decrements, since a tally only rises", function()
			conditions.eventDown = makeCondition(EVENT_TYPE, { teamName = 0 })

			statistics.Decrement(EVENT_TYPE, 0, "armwar", {})

			assert.are.equal(0, #activated)
		end)

		it("never routes an event through EvaluateMetric", function()
			conditions.eventNotMetric = makeCondition(EVENT_TYPE, { teamName = 0 })

			statistics.Increment(EVENT_TYPE, 0, "armwar", {})

			assert.are.equal(0, #measured)
		end)

		it("activates once the callin is done; never during the callin", function()
			conditions.eventDeferred = makeCondition(EVENT_TYPE, { teamName = 0 })

			local activatedDuringCallin
			scheduler.HandleEvent(function()
				statistics.Increment(EVENT_TYPE, 0, "armwar", {})
				activatedDuringCallin = #activated
			end)

			assert.are.equal(0, activatedDuringCallin)
			assert.are.equal(1, #activated)
		end)
	end)

	describe("metric conditions (UnitsOwned)", function()

		it("reports the running value on increment", function()
			conditions.metricUp = makeCondition(METRIC_TYPE, { teamName = 0 })

			statistics.Increment(METRIC_TYPE, 0, "armwar", {})
			statistics.Increment(METRIC_TYPE, 0, "armwar", {})

			assert.are.equal(2, #measured)
			assert.are.equal(1, measured[1].value)
			assert.are.equal(2, measured[2].value)
		end)

		it("reports the running value on decrement, because a level moves both ways", function()
			conditions.metricDown = makeCondition(METRIC_TYPE, { teamName = 0 })

			statistics.Increment(METRIC_TYPE, 0, "armwar", {})
			statistics.Decrement(METRIC_TYPE, 0, "armwar", {})

			assert.are.equal(2, #measured)
			assert.are.equal(1, measured[1].value)
			assert.are.equal(0, measured[2].value)
		end)

		it("never routes a metric through ActivateTrigger directly", function()
			conditions.metricNotEvent = makeCondition(METRIC_TYPE, { teamName = 0 })

			statistics.Increment(METRIC_TYPE, 0, "armwar", {})
			statistics.Decrement(METRIC_TYPE, 0, "armwar", {})

			assert.are.equal(0, #activated)
		end)

		it("reports an event's changes once, with the net value; never an intermediate result", function()
			conditions.metricNetValue = makeCondition(METRIC_TYPE, { teamName = 0 })

			scheduler.HandleEvent(function()
				statistics.Increment(METRIC_TYPE, 0, "armwar", {})
				statistics.Increment(METRIC_TYPE, 0, "armwar", {})
			end)

			assert.are.equal(1, #measured)
			assert.are.equal(2, measured[1].value)
		end)
	end)

	describe("filters", function()

		it("filters by teamName", function()
			conditions.filterTeam = makeCondition(EVENT_TYPE, { teamName = 0 })

			statistics.Increment(EVENT_TYPE, 1, "armwar", {})
			assert.are.equal(0, #activated)

			statistics.Increment(EVENT_TYPE, 0, "armwar", {})
			assert.are.equal(1, #activated)
		end)

		it("filters by unitDefName", function()
			conditions.filterDef = makeCondition(EVENT_TYPE, { teamName = 0, unitDefName = "armwar" })

			statistics.Increment(EVENT_TYPE, 0, "corak", {})
			assert.are.equal(0, #activated)

			statistics.Increment(EVENT_TYPE, 0, "armwar", {})
			assert.are.equal(1, #activated)
		end)

		it("filters by unitName", function()
			conditions.filterName = makeCondition(EVENT_TYPE, { teamName = 0, unitName = "bots" })

			statistics.Increment(EVENT_TYPE, 0, "armwar", { others = true })
			assert.are.equal(0, #activated)

			statistics.Increment(EVENT_TYPE, 0, "armwar", { bots = true })
			assert.are.equal(1, #activated)
		end)

		it("applies filters to metrics too", function()
			conditions.filterMetric = makeCondition(METRIC_TYPE, { teamName = 0, unitDefName = "armwar" })

			statistics.Increment(METRIC_TYPE, 0, "corak", {})
			assert.are.equal(0, #measured)

			statistics.Increment(METRIC_TYPE, 0, "armwar", {})
			assert.are.equal(1, #measured)
		end)
	end)

end)
