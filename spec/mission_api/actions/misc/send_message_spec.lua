local MissionSpecEnv = require("mission_api.spec_helper")

local env = MissionSpecEnv.new()

GG["MissionAPI"] = GG["MissionAPI"] or {}
GG["MissionAPI"].Modules = GG["MissionAPI"].Modules or {}
GG["MissionAPI"].Modules.ParameterTypes = MissionSpecEnv.include(env, "luarules/mission_api/parameter_types.lua")
GG["MissionAPI"].Modules.BattleLog = MissionSpecEnv.include(env, "luarules/mission_api/battle_log.lua")

local MessageTypes = GG["MissionAPI"].Modules.ParameterTypes.Enums.MessageType

local actions = MissionSpecEnv.include(env, "luarules/mission_api/actions/misc/send_message.lua")
local action = actions[1]
local summarizeSchema = require("mission_api.schema_spec_helper")

describe("mission_api.actions.send_message", function()
	before_each(function()
		GG["MissionAPI"].BattleLogRaw = {}
		env.Spring.SetGameRulesParam = function() end
		env.SendToUnsynced = function() end
	end)

	it("declares its type and parameters", function()
		assert.are.same({
			type = "SendMessage",
			messageKey = "String!",
			messageData = "Table",
			messageType = "MessageType",
			speakerKey = "String",
			image = "ImageFile",
		}, summarizeSchema(action))
	end)

	describe("actionFunction", function()
		it("logs the message with its data", function()
			action.actionFunction("mission.intro", { name = "Cmdr" })

			assert.are.same({
				{ messageType = MessageTypes.Message, messageKey = "mission.intro", messageData = { name = "Cmdr" } },
			}, GG["MissionAPI"].BattleLogRaw)
		end)

		it("logs the message with its type", function()
			action.actionFunction("mission.reinforcements", nil, MessageTypes.Notification)

			assert.are.same({
				{ messageType = MessageTypes.Notification, messageKey = "mission.reinforcements" },
			}, GG["MissionAPI"].BattleLogRaw)
		end)

		it("logs the speaker and the image with the message", function()
			local image = "luaui/images/missionportraits/gawain.png"
			action.actionFunction("mission.gawain_1", nil, nil, "mission.speaker_gawain", image)

			assert.are.same({
				{
					messageType = MessageTypes.Message,
					messageKey = "mission.gawain_1",
					speakerKey = "mission.speaker_gawain",
					image = image,
				},
			}, GG["MissionAPI"].BattleLogRaw)
		end)
	end)
end)
