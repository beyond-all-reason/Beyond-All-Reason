local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local MissionSpecEnv = require("mission_api.spec_helper")

local env = MissionSpecEnv.new()

-- Action files read GG['MissionAPI'].Modules.ParameterTypes at load time.
MissionApiBuilder.new():Install()

local actions = MissionSpecEnv.include(env, "luarules/mission_api/actions/campaign_ai/retreat_squad.lua")
local action = actions[1]
local summarizeSchema = require("mission_api.schema_spec_helper")

local TEAM_ID = 3

describe("mission_api.actions.retreat_squad", function()
	local squads ---@type table
	local retreats ---@type table[]

	before_each(function()
		squads = MissionSpecEnv.include(env, "luarules/mission_api/squads.lua")
		MissionApiBuilder.new():WithModule("Squads", squads):Install()

		retreats = {}
		GG.CampaignAI = {
			RetreatSquad = function(...)
				retreats[#retreats + 1] = { ... }
			end,
		}
	end)

	after_each(function()
		GG.CampaignAI = nil
	end)

	it("declares its type and parameters", function()
		assert.are.same({
			type = "RetreatSquad",
			squadName = "SquadName!",
		}, summarizeSchema(action))
	end)

	describe("actionFunction", function()
		it("orders an assembled squad to retreat", function()
			local squadID = squads.Define("raiders", TEAM_ID)
			squads.Assemble(TEAM_ID, squadID)

			action.actionFunction("raiders")

			assert.are.same({ { squadID, TEAM_ID } }, retreats)
		end)

		it("sends nothing to a squad that is still gathering", function()
			squads.Define("raiders", TEAM_ID)
			action.actionFunction("raiders")
			assert.are.same({}, retreats)
		end)

		it("sends nothing for a squad that is not live", function()
			action.actionFunction("raiders")
			assert.are.same({}, retreats)
		end)
	end)
end)
