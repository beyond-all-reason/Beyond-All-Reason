local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local TriggerBuilder = VFS.Include("spec/builders/trigger_builder.lua")
local ConditionContextBuilder = VFS.Include("spec/builders/condition_context_builder.lua")

-- The trigger file reads GG['MissionAPI'].Modules.ParameterTypes at load time.
MissionApiBuilder.new():Install()

local squadEnteredRegion = VFS.Include("luarules/mission_api/conditions/squad_entered_region.lua")
local onSquadEnteredRegion = squadEnteredRegion.callins.SquadEnteredRegion
local summarizeSchema = require("mission_api.schema_spec_helper")

local TEAM_ID = 3

describe("mission_api.conditions.squad_entered_region", function()
	local function timesFired(parameters, regionName, squadName, teamID)
		local context = ConditionContextBuilder.new():Build()
		local condition = TriggerBuilder.new():WithParameters(parameters):BuildCondition()
		onSquadEnteredRegion(condition, context, regionName, squadName, teamID)
		return context.timesFired()
	end

	it("declares its type and parameters", function()
		assert.are.same({
			type = "SquadEnteredRegion",
			regionName = "RegionName",
			squadName = "SquadName",
			teamName = "AiTeamName",
			requiresOneOf = { "regionName", "squadName", "teamName" },
		}, summarizeSchema(squadEnteredRegion))
	end)

	it("fires when a squad enters its region", function()
		assert.are.equal(1, timesFired({ regionName = "gate" }, "gate", "raiders", TEAM_ID))
	end)

	it("ignores other regions", function()
		assert.are.equal(0, timesFired({ regionName = "gate" }, "bridge", "raiders", TEAM_ID))
	end)

	it("fires when its squad enters a region", function()
		assert.are.equal(1, timesFired({ squadName = "raiders" }, "gate", "raiders", TEAM_ID))
	end)

	it("ignores other squads", function()
		assert.are.equal(0, timesFired({ squadName = "raiders" }, "gate", "guards", TEAM_ID))
	end)

	it("fires for any squad and region of its team", function()
		assert.are.equal(1, timesFired({ teamName = TEAM_ID }, "gate", "raiders", TEAM_ID))
	end)

	it("ignores other teams", function()
		assert.are.equal(0, timesFired({ teamName = TEAM_ID }, "gate", "raiders", TEAM_ID + 1))
	end)

	it("needs its region and its squad both to match", function()
		local parameters = { regionName = "gate", squadName = "raiders" }
		assert.are.equal(0, timesFired(parameters, "gate", "guards", TEAM_ID))
	end)
end)
