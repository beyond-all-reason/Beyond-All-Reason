local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local MissionSpecEnv = require("mission_api.spec_helper")

local env = MissionSpecEnv.new()

-- Action files read GG['MissionAPI'].Modules.ParameterTypes at load time.
MissionApiBuilder.new():Install()

local actions = MissionSpecEnv.include(env, "luarules/mission_api/actions/campaign_ai/spawn_squad.lua")
local action = actions[1]
local summarizeSchema = require("mission_api.schema_spec_helper")

local missionApi = GG["MissionAPI"]

local TEAM_ID = 3
local POSITION = { x = 4300, y = 320, z = 1600 }

describe("mission_api.actions.spawn_squad", function()
	local squads ---@type table
	local assembled ---@type table[]

	before_each(function()
		squads = MissionSpecEnv.include(env, "luarules/mission_api/squads.lua")
		MissionApiBuilder.new():WithModule("Squads", squads):Install()

		assembled = {}
		GG.CampaignAI = {
			AssembleSquad = function(...)
				assembled[#assembled + 1] = { ... }
			end,
		}
	end)

	after_each(function()
		GG.CampaignAI = nil
	end)

	it("declares its type and parameters", function()
		assert.are.same({
			type = "SpawnSquad",
			squadName = "SquadName!",
			teamName = "AiTeamName!",
			position = "Position!",
			composition = "UnitDefCounts!",
			orientation = "FacingOrDirection",
			unitName = "UnitName",
		}, summarizeSchema(action))
	end)

	describe("actionFunction", function()
		it("spawns the composition for the team as one group", function()
			action.actionFunction("wave", TEAM_ID, POSITION, { corak = 3, corthud = 2 }, "west", "waveUnits")
			assert.are.same({
				{
					unitDefCounts = { corak = 3, corthud = 2 },
					position = POSITION,
					teamID = TEAM_ID,
					orientation = "west",
					unitName = "waveUnits",
				},
			}, missionApi.calls.spawnUnitGroup)
		end)

		it("gives the team's AI the spawned units as a squad", function()
			action.actionFunction("wave", TEAM_ID, POSITION, { corak = 3, corthud = 2 })
			assert.are.same({ { 1, { 1, 2, 3, 4, 5 }, TEAM_ID } }, assembled)
		end)

		it("records the squad as assembled at once, so a task can follow in the same trigger", function()
			action.actionFunction("wave", TEAM_ID, POSITION, { corak = 3 })
			assert.are.same({ 1, TEAM_ID, true }, { squads.Get("wave") })
		end)

		it("spawns nothing while a squad of that name is live", function()
			action.actionFunction("wave", TEAM_ID, POSITION, { corak = 3 })
			action.actionFunction("wave", TEAM_ID, POSITION, { corak = 5 })
			assert.are.equal(1, #missionApi.calls.spawnUnitGroup)
			assert.are.equal(1, #assembled)
		end)

		it("leaves a squad of that name that gathers again as it is", function()
			action.actionFunction("wave", TEAM_ID, POSITION, { corak = 3 })
			squads.SetRegathers("wave", true)
			-- The AI disbands the wave, and it gathers again under its ID.
			squads.End(TEAM_ID, 1, true)

			action.actionFunction("wave", TEAM_ID, POSITION, { corak = 5 })
			assert.are.same({ 1, TEAM_ID, false }, { squads.Get("wave") })
			assert.are.equal(1, #missionApi.calls.spawnUnitGroup)
		end)

		it("frees the squad name when the engine creates no unit", function()
			MissionApiBuilder.new()
				:WithModule("Squads", squads)
				:WithModule("Loadout", {
					SpawnUnitGroup = function()
						return {}
					end,
				})
				:Install()

			action.actionFunction("wave", TEAM_ID, POSITION, { corak = 3 })
			assert.are.same({}, assembled)
			assert.is_nil(squads.Get("wave"))
		end)
	end)
end)
