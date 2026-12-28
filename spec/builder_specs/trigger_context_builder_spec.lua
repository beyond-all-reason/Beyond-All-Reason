local TriggerBuilder = VFS.Include("spec/builders/trigger_builder.lua")
local ConditionContextBuilder = VFS.Include("spec/builders/condition_context_builder.lua")

describe("ConditionContextBuilder", function()
	describe("defaults", function()
		it("answers name and ownership questions in the affirmative", function()
			local context = ConditionContextBuilder.new():Build()

			assert.is_true(context.DoesUnitHaveName(1, "bots"))
			assert.is_true(context.DoesFeatureHaveName(1, "wreck"))
			assert.is_true(context.IsBuildFrameOwner(1, nil, nil))
			assert.is_true(context.IsFeatureInArea(1, {}))
			assert.is_false(context.InFactory(1))
		end)

		it("treats every unit as having been under construction", function()
			assert.is_true(ConditionContextBuilder.new():Build().WasUnderConstruction[100])
		end)

		it("exposes the shared state tables the handlers write into", function()
			local context = ConditionContextBuilder.new():Build()

			assert.are.same({}, context.ConstructionState)
			assert.are.same({}, context.DwellingUnitsInAreas)
		end)

		it("reports no reclaim income", function()
			local context = ConditionContextBuilder.new():Build()

			assert.is_nil(context.GetReclaimIncomeSnapshot(0))
		end)
	end)

	describe("ActivateTrigger", function()
		it("counts and records activations", function()
			local context = ConditionContextBuilder.new():Build()
			local condition = TriggerBuilder.new():BuildCondition()

			context.ActivateTrigger(condition)

			assert.are.equal(1, context.timesFired())
			assert.are.equal(condition, context.calls.activateTrigger[1].condition)
		end)
	end)

	describe("ActivateTriggerOncePerBuildee", function()
		it("activates each condition once for a buildee", function()
			local context = ConditionContextBuilder.new():Build()
			local condition = TriggerBuilder.new():BuildCondition()
			local otherCondition = TriggerBuilder.new():BuildCondition()

			context.ActivateTriggerOncePerBuildee(condition, 100)
			context.ActivateTriggerOncePerBuildee(condition, 100)
			assert.are.equal(1, context.timesFired())

			context.ActivateTriggerOncePerBuildee(otherCondition, 100)
			context.ActivateTriggerOncePerBuildee(condition, 101)
			assert.are.equal(3, context.timesFired())
		end)
	end)

	describe("overrides", function()
		it("reports a build frame inside a factory", function()
			assert.is_true(ConditionContextBuilder.new():WithInFactory(true):Build().InFactory(100))
		end)

		it("takes a function, for an answer that varies by buildee", function()
			local context = ConditionContextBuilder.new()
				:WithInFactory(function(buildeeID)
					return buildeeID == 100
				end)
				:Build()

			assert.is_true(context.InFactory(100))
			assert.is_false(context.InFactory(101))
		end)
	end)

	it("gives each built context its own state", function()
		local first = ConditionContextBuilder.new():Build()
		local second = ConditionContextBuilder.new():Build()

		first.ActivateTrigger(TriggerBuilder.new():Build())

		assert.are.equal(1, first.timesFired())
		assert.are.equal(0, second.timesFired())
	end)
end)
