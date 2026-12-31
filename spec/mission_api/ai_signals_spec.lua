---
--- The AiSignals module is the system under test, with the real squads module. The campaign AI gadget's
--- ReadSignal is a fake at its boundary: it returns one signal as the gadget parses it, with a detail of nil
--- when the AI's message omits it.
---

local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local MissionSpecEnv = require("mission_api.spec_helper")
local aiMsg = VFS.Include("luarules/Utilities/campaign_ai_msg.lua")

local env = MissionSpecEnv.new()

local TEAM_ID = 3
local AI_HOST_PLAYER_ID = 2

describe("mission_api.ai_signals", function()
	local aiSignals ---@type table
	local squads ---@type table

	local function readSignal(signal, squadID, detail)
		GG.CampaignAI = {
			ReadSignal = function()
				return TEAM_ID, signal, squadID, detail
			end,
		}
		return aiSignals.ReadSignal("", AI_HOST_PLAYER_ID)
	end

	before_each(function()
		squads = MissionSpecEnv.include(env, "luarules/mission_api/squads.lua")
		MissionApiBuilder.new():WithModule("Squads", squads):Install()
		aiSignals = MissionSpecEnv.include(env, "luarules/mission_api/ai_signals.lua")
	end)

	after_each(function()
		GG.CampaignAI = nil
	end)

	it("receives the message type that the campaign AI gadget sends", function()
		assert.equal("string", type(aiMsg.Signal.MESSAGE_TYPE))
		assert.equal(aiMsg.Signal.MESSAGE_TYPE, aiSignals.MessageType)
	end)

	it("keeps a squad that regathers when the AI does not say whether it gathers again", function()
		local squadID = squads.Define("raiders", TEAM_ID)
		squads.SetRegathers("raiders", true)

		assert.are.same(
			{ "SquadDisbanded", "raiders", TEAM_ID },
			{ readSignal(aiMsg.Signal.SQUAD_DISBANDED, squadID, nil) }
		)
		assert.are.same({ squadID, TEAM_ID, false }, { squads.Get("raiders") })
	end)

	it("reads that a squad reached a position", function()
		local squadID = squads.Define("raiders", TEAM_ID)

		assert.are.same(
			{ "SquadReachedPosition", "raiders", TEAM_ID },
			{ readSignal(aiMsg.Signal.SQUAD_POINT_REACHED, squadID) }
		)
	end)

	it("reads nothing when a squad the mission does not know reached a position", function()
		assert.are.same({}, { readSignal(aiMsg.Signal.SQUAD_POINT_REACHED, 99) })
	end)
end)
