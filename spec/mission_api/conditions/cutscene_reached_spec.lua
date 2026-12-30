local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local TriggerBuilder = VFS.Include("spec/builders/trigger_builder.lua")
local ConditionContextBuilder = VFS.Include("spec/builders/condition_context_builder.lua")

-- The trigger file reads GG['MissionAPI'].Modules.ParameterTypes at load time.
MissionApiBuilder.new():Install()

local cutsceneReached = VFS.Include("luarules/mission_api/conditions/cutscene_reached.lua")
local summarizeSchema = require("mission_api.schema_spec_helper")

describe("mission_api.conditions.cutscene_reached", function()
	local function timesFired(timeElapsed, cutsceneID, framesElapsed)
		local context = ConditionContextBuilder.new():Build()
		local condition = TriggerBuilder.new()
			:WithParameters({ cutsceneID = "landing", timeElapsed = timeElapsed })
			:BuildCondition()
		cutsceneReached.callins.CutsceneTick(condition, context, cutsceneID, framesElapsed)
		return context.timesFired()
	end

	it("declares its type and parameters", function()
		assert.are.same({
			type = "CutsceneReached",
			cutsceneID = "CutsceneID!",
			timeElapsed = "Quantity!",
		}, summarizeSchema(cutsceneReached))
	end)

	it("fires on the frame of its time", function()
		assert.are.equal(1, timesFired(2.5, "landing", 75))
		assert.are.equal(1, timesFired(0, "landing", 0))
	end)

	it("rounds a time between two frames up", function()
		assert.are.equal(0, timesFired(1.01, "landing", 30))
		assert.are.equal(1, timesFired(1.01, "landing", 31))
	end)

	it("ignores other times and other cutscenes", function()
		assert.are.equal(0, timesFired(2.5, "landing", 76))
		assert.are.equal(0, timesFired(2.5, "briefing", 75))
	end)
end)
