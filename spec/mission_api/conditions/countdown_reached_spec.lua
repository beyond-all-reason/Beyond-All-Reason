local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local TriggerBuilder = VFS.Include("spec/builders/trigger_builder.lua")
local ConditionContextBuilder = VFS.Include("spec/builders/condition_context_builder.lua")

-- The trigger file reads GG['MissionAPI'].Modules.ParameterTypes at load time.
MissionApiBuilder.new():Install()

local countdownReached = VFS.Include("luarules/mission_api/conditions/countdown_reached.lua")
local onCountdownTick = countdownReached.callins.CountdownTick
local summarizeSchema = require("mission_api.schema_spec_helper")

describe("mission_api.conditions.countdown_reached", function()
	local function condition(parameters)
		return TriggerBuilder.new():WithParameters(parameters):BuildCondition()
	end

	it("declares its type and parameters", function()
		assert.are.same({
			type = "CountdownReached",
			countdownID = "CountdownID!",
			timeRemaining = "PositiveInteger!",
		}, summarizeSchema(countdownReached))
	end)

	it("fires when its countdown ticks down to the watched time", function()
		local context = ConditionContextBuilder.new():Build()
		onCountdownTick(condition({ countdownID = "evacuate", timeRemaining = 10 }), context, "evacuate", 10)
		assert.are.equal(1, context.timesFired())
	end)

	it("ignores ticks of other countdowns", function()
		local context = ConditionContextBuilder.new():Build()
		onCountdownTick(condition({ countdownID = "evacuate", timeRemaining = 10 }), context, "other", 10)
		assert.are.equal(0, context.timesFired())
	end)

	it("ignores ticks to other times", function()
		local context = ConditionContextBuilder.new():Build()
		onCountdownTick(condition({ countdownID = "evacuate", timeRemaining = 10 }), context, "evacuate", 11)
		assert.are.equal(0, context.timesFired())
	end)

end)
