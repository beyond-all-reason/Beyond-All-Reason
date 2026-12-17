local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local MissionSpecEnv = require("mission_api.spec_helper")

local env = MissionSpecEnv.new()

-- Action files read GG['MissionAPI'].Modules.ParameterTypes at load time.
MissionApiBuilder.new():Install()

local actions = MissionSpecEnv.include(env, "luarules/mission_api/actions/campaign_ai/finish_squad_gathering.lua")
local action = actions[1]
local summarizeSchema = require("mission_api.schema_spec_helper")

local TEAM_ID = 3

describe("mission_api.actions.finish_squad_gathering", function()
	local squads ---@type table
	local sent ---@type table[]

	before_each(function()
		squads = MissionSpecEnv.include(env, "luarules/mission_api/squads.lua")
		MissionApiBuilder.new():WithModule("Squads", squads):Install()

		sent = {}
		GG.CampaignAI = {
			FinishSquadGathering = function(...)
				sent[#sent + 1] = { ... }
			end,
		}
	end)

	after_each(function()
		GG.CampaignAI = nil
	end)

	it("declares its type and parameters", function()
		assert.are.same({ type = "FinishSquadGathering", squadName = "SquadName!" }, summarizeSchema(action))
	end)

	describe("actionFunction", function()
		it("has the AI finish a squad that is still gathering", function()
			local squadID = squads.Define("raiders", TEAM_ID)
			action.actionFunction("raiders")
			assert.are.same({ { squadID, TEAM_ID } }, sent)
		end)

		it("leaves the squad gathering until the AI's signal that it has assembled", function()
			squads.Define("raiders", TEAM_ID)
			action.actionFunction("raiders")
			local _, _, isAssembled = squads.Get("raiders")
			assert.is_false(isAssembled)
		end)

		it("sends nothing for a squad that is not live", function()
			action.actionFunction("raiders")
			assert.are.same({}, sent)
		end)
	end)
end)
