local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local TriggerBuilder = VFS.Include("spec/builders/trigger_builder.lua")
local ConditionContextBuilder = VFS.Include("spec/builders/condition_context_builder.lua")

-- The trigger file reads GG['MissionAPI'].Modules.ParameterTypes at load time.
MissionApiBuilder.new():Install()

local countdownFinished = VFS.Include("luarules/mission_api/conditions/countdown_finished.lua")
local onCountdownEnded = countdownFinished.callins.CountdownEnded
local summarizeSchema = require("mission_api.schema_spec_helper")

describe("mission_api.conditions.countdown_finished", function()
	local function condition(parameters)
		return TriggerBuilder.new():WithParameters(parameters):BuildCondition()
	end

	it("declares its type and parameters", function()
		assert.are.same({
			type = "CountdownFinished",
			countdownID = "CountdownID!",
		}, summarizeSchema(countdownFinished))
	end)

	it("fires when its countdown ends", function()
		local context = ConditionContextBuilder.new():Build()
		onCountdownEnded(condition({ countdownID = "evacuate" }), context, "evacuate")
		assert.are.equal(1, context.timesFired())
	end)

	it("ignores other countdowns ending", function()
		local context = ConditionContextBuilder.new():Build()
		onCountdownEnded(condition({ countdownID = "evacuate" }), context, "other")
		assert.are.equal(0, context.timesFired())
	end)
end)
