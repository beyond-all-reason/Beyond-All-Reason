local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local MissionSpecEnv = require("mission_api.spec_helper")

local env = MissionSpecEnv.new()
env.UnitDefNames = { corak = { id = 7 } }

-- Action files read GG['MissionAPI'].Modules.ParameterTypes at load time.
MissionApiBuilder.new():Install()

local actions = MissionSpecEnv.include(env, "luarules/mission_api/actions/campaign_ai/ai_settings.lua")
local setAiMexCap, setAiMilitaryTasks, setUnitDefRetreatThreshold = actions[1], actions[2], actions[3]
local summarizeSchema = require("mission_api.schema_spec_helper")

local TEAM_ID = 3

describe("mission_api.actions.ai_settings", function()
	local sent ---@type table[]

	before_each(function()
		sent = {}
		GG.CampaignAI = {
			SetMexCap = function(...)
				sent[#sent + 1] = { "mexCap", ... }
			end,
			SetMilitaryTasks = function(...)
				sent[#sent + 1] = { "militaryTasks", ... }
			end,
			SetUnitDefRetreat = function(...)
				sent[#sent + 1] = { "retreat", ... }
			end,
		}
	end)

	after_each(function()
		GG.CampaignAI = nil
	end)

	describe("SetAiMexCap", function()
		it("declares its type and parameters", function()
			assert.are.same(
				{ type = "SetAiMexCap", teamName = "AiTeamName!", share = "Fraction!", countsAllies = "Boolean" },
				summarizeSchema(setAiMexCap)
			)
		end)

		it("caps the AI's own extractors unless told to count its allies' too", function()
			setAiMexCap.actionFunction(TEAM_ID, 0.25)
			assert.are.same({ { "mexCap", 0.25, false, TEAM_ID } }, sent)
		end)

		it("can count the allies' extractors against the cap", function()
			setAiMexCap.actionFunction(TEAM_ID, 0.25, true)
			assert.are.same({ { "mexCap", 0.25, true, TEAM_ID } }, sent)
		end)
	end)

	describe("SetAiMilitaryTasks", function()
		it("declares its type and parameters", function()
			assert.are.same({
				type = "SetAiMilitaryTasks",
				teamName = "AiTeamName!",
				canScout = "Boolean",
				canRaid = "Boolean",
				canAttack = "Boolean",
				requiresOneOf = { "canScout", "canRaid", "canAttack" },
			}, summarizeSchema(setAiMilitaryTasks))
		end)

		it("passes on the tasks that are given", function()
			setAiMilitaryTasks.actionFunction(TEAM_ID, nil, false, true)
			assert.are.same({ "militaryTasks", nil, false, true, TEAM_ID }, sent[1])
		end)
	end)

	describe("SetUnitDefRetreatThreshold", function()
		it("declares its type and parameters", function()
			assert.are.same({
				type = "SetUnitDefRetreatThreshold",
				unitDefName = "UnitDefName!",
				teamName = "AiTeamName!",
				threshold = "Fraction!",
			}, summarizeSchema(setUnitDefRetreatThreshold))
		end)

		it("sets the threshold for the unit def by its ID", function()
			setUnitDefRetreatThreshold.actionFunction("corak", TEAM_ID, 0.4)
			assert.are.same({ { "retreat", 7, 0.4, TEAM_ID } }, sent)
		end)
	end)
end)
