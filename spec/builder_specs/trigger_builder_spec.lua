local TriggerBuilder = VFS.Include("spec/builders/trigger_builder.lua")

describe("TriggerBuilder", function()
	it("builds the trigger shape the call-in handlers receive", function()
		local trigger = TriggerBuilder.new():Build()
		local condition = trigger.conditions[1]

		assert.are.same({}, condition.parameters)
		assert.are.same({
			prerequisites = {},
			repeating = false,
			coop = false,
			active = true,
			stages = {},
		}, trigger.settings)
		assert.is_false(trigger.triggered)
		assert.are.equal(0, trigger.repeatCount)
		assert.are.equal(0, condition.occurrences)
		assert.is_false(condition.metricSatisfied)
		assert.are.equal(trigger, condition.trigger)
	end)

	it("collects parameters and settings", function()
		local builder = TriggerBuilder.new():WithParameters({ unitDefName = "armpw" })
		builder:WithParameters({ teamID = 0 }):WithSettings({ repeating = true, coop = true })

		local trigger = builder:Build()

		assert.are.same({ unitDefName = "armpw", teamID = 0 }, trigger.conditions[1].parameters)
		assert.is_true(trigger.settings.repeating)
		assert.is_true(trigger.settings.coop)
	end)

	it("ignores a nil parameter table, for specs that build a bare trigger", function()
		assert.are.same({}, TriggerBuilder.new():WithParameters(nil):BuildCondition().parameters)
	end)

	it("leaves the raw table as a mission declares it, before the loader fills it in", function()
		local raw = TriggerBuilder.new():WithParameters({ teamID = 0 }):BuildRaw()

		assert.are.same({ teamID = 0 }, raw.parameters)
		assert.are.same({}, raw.settings)
		assert.is_nil(raw.triggered)
	end)

	it("gives each built trigger its own tables", function()
		local builder = TriggerBuilder.new():WithParameters({ teamID = 0 })
		local first = builder:Build()
		local second = builder:Build()

		first.conditions[1].parameters.teamID = 9
		first.settings.stages[1] = "briefing"

		assert.are.equal(0, second.conditions[1].parameters.teamID)
		assert.are.same({}, second.settings.stages)
	end)
end)
