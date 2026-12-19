local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local MissionSpecEnv = require("mission_api.spec_helper")

local env = MissionSpecEnv.new()

-- Action files read GG['MissionAPI'].Modules.ParameterTypes at load time.
MissionApiBuilder.new():Install()

local actions = MissionSpecEnv.include(env, "luarules/mission_api/actions/campaign_ai/assemble_squad.lua")
local assembleSquad = actions[1]
local summarizeSchema = require("mission_api.schema_spec_helper")

local TEAM_ID = 3
local OTHER_TEAM_ID = 5

describe("mission_api.actions.assemble_squad", function()
	local squads ---@type table
	local sent ---@type table[]
	local unitTeams ---@type table<integer, integer>

	before_each(function()
		squads = MissionSpecEnv.include(env, "luarules/mission_api/squads.lua")
		MissionApiBuilder.new()
			:WithModule("Squads", squads)
			:WithTrackedUnit("convoy", 201)
			:WithTrackedUnit("convoy", 202)
			:WithTrackedUnit("convoy", 203)
			:Install()

		unitTeams = { [201] = TEAM_ID, [202] = OTHER_TEAM_ID, [203] = TEAM_ID }
		env.Spring.GetUnitTeam = function(unitID)
			return unitTeams[unitID]
		end

		sent = {}
		GG.CampaignAI = {
			AssembleSquad = function(squadID, unitIDs, teamID)
				table.sort(unitIDs)
				sent[#sent + 1] = { squadID, unitIDs, teamID }
			end,
		}
	end)

	after_each(function()
		GG.CampaignAI = nil
	end)

	it("declares its type and parameters", function()
		assert.are.same(
			{ type = "AssembleSquad", squadName = "SquadName!", teamName = "AiTeamName!", unitName = "UnitName!" },
			summarizeSchema(assembleSquad)
		)
	end)

	it("assembles a squad from the named units on its team", function()
		assembleSquad.actionFunction("raiders", TEAM_ID, "convoy")
		assert.are.same({ { 1, { 201, 203 }, TEAM_ID } }, sent)
	end)

	it("records the squad as assembled immediately, since the AI assembles it as it reads the message", function()
		assembleSquad.actionFunction("raiders", TEAM_ID, "convoy")
		assert.are.same({ 1, TEAM_ID, true }, { squads.Get("raiders") })
	end)

	it("defines no squad when none of the named units are on its team", function()
		unitTeams[201], unitTeams[203] = OTHER_TEAM_ID, OTHER_TEAM_ID
		assembleSquad.actionFunction("raiders", TEAM_ID, "convoy")
		assert.are.same({}, sent)
		assert.is_nil(squads.Get("raiders"))
	end)

	it("defines no squad for a name no unit has", function()
		assembleSquad.actionFunction("raiders", TEAM_ID, "ghost")
		assert.are.same({}, sent)
		assert.is_nil(squads.Get("raiders"))
	end)
end)
