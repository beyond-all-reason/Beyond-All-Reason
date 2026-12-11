local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local TriggerBuilder = VFS.Include("spec/builders/trigger_builder.lua")
local ConditionContextBuilder = VFS.Include("spec/builders/condition_context_builder.lua")

-- The trigger file reads GG['MissionAPI'].Modules.ParameterTypes at load time.
MissionApiBuilder.new():Install()

local squadRetreated = VFS.Include("luarules/mission_api/conditions/squad_retreated.lua")
local onSquadRetreated = squadRetreated.callins.SquadRetreated
local summarizeSchema = require("mission_api.schema_spec_helper")

local TEAM_ID = 3

describe("mission_api.conditions.squad_retreated", function()
	local function trigger(parameters)
		return TriggerBuilder.new():WithParameters(parameters):Build()
	end

	it("declares its type and parameters", function()
		assert.are.same({
			type = "SquadRetreated",
			squadName = "SquadName",
			teamName = "AiTeamName",
			requiresOneOf = { "squadName", "teamName" },
		}, summarizeSchema(squadRetreated))
	end)

	it("fires when its squad has retreated", function()
		local context = ConditionContextBuilder.new():Build()
		onSquadRetreated(trigger({ squadName = "raiders" }), "t", context, "raiders", TEAM_ID)
		assert.are.equal(1, context.timesFired())
	end)

	it("ignores the retreats of other squads", function()
		local context = ConditionContextBuilder.new():Build()
		onSquadRetreated(trigger({ squadName = "raiders" }), "t", context, "guards", TEAM_ID)
		assert.are.equal(0, context.timesFired())
	end)

	it("fires for any squad of its team", function()
		local context = ConditionContextBuilder.new():Build()
		onSquadRetreated(trigger({ teamName = TEAM_ID }), "t", context, "guards", TEAM_ID)
		assert.are.equal(1, context.timesFired())
	end)

	it("ignores the squads of other teams", function()
		local context = ConditionContextBuilder.new():Build()
		onSquadRetreated(trigger({ teamName = TEAM_ID }), "t", context, "guards", TEAM_ID + 1)
		assert.are.equal(0, context.timesFired())
	end)
end)
