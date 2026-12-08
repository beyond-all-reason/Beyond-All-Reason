local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local TriggerBuilder = VFS.Include("spec/builders/trigger_builder.lua")
local ConditionContextBuilder = VFS.Include("spec/builders/condition_context_builder.lua")

-- The trigger file reads GG['MissionAPI'].Modules.ParameterTypes at load time.
MissionApiBuilder.new():Install()

local basePlanFinished = VFS.Include("luarules/mission_api/conditions/base_plan_finished.lua")
local onBasePlanFinished = basePlanFinished.callins.BasePlanFinished
local summarizeSchema = require("mission_api.schema_spec_helper")

local TEAM_ID = 3

describe("mission_api.conditions.base_plan_finished", function()
	local function trigger(parameters)
		return TriggerBuilder.new():WithParameters(parameters):Build()
	end

	it("declares its type and parameters", function()
		assert.are.same({
			type = "BasePlanFinished",
			basePlanName = "BasePlanName",
			teamName = "AiTeamName",
			requiresOneOf = { "basePlanName", "teamName" },
		}, summarizeSchema(basePlanFinished))
	end)

	it("fires when its base plan finishes", function()
		local context = ConditionContextBuilder.new():Build()
		onBasePlanFinished(trigger({ basePlanName = "north" }), "t", context, "north", TEAM_ID)
		assert.are.equal(1, context.timesFired())
	end)

	it("ignores other base plans finishing", function()
		local context = ConditionContextBuilder.new():Build()
		onBasePlanFinished(trigger({ basePlanName = "north" }), "t", context, "south", TEAM_ID)
		assert.are.equal(0, context.timesFired())
	end)

	it("fires for any base plan of its team", function()
		local context = ConditionContextBuilder.new():Build()
		onBasePlanFinished(trigger({ teamName = TEAM_ID }), "t", context, "south", TEAM_ID)
		assert.are.equal(1, context.timesFired())
	end)

	it("ignores the base plans of other teams", function()
		local context = ConditionContextBuilder.new():Build()
		onBasePlanFinished(trigger({ teamName = TEAM_ID }), "t", context, "south", TEAM_ID + 1)
		assert.are.equal(0, context.timesFired())
	end)
end)
