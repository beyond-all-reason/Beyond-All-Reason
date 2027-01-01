local ParameterTypes = GG["MissionAPI"].Modules.ParameterTypes.Types
local MessageTypes = GG["MissionAPI"].Modules.ParameterTypes.Enums[ParameterTypes.MessageType]

local function sendMessage(messageKey, messageData, messageType, speakerKey, image)
	local addMessage = GG["MissionAPI"].Modules.BattleLog.AddMessage
	addMessage(messageType or MessageTypes.Message, messageKey, messageData, speakerKey, image)
end

return {
	{
		type = "SendMessage",
		parameters = {
			{ name = "messageKey", required = true, type = ParameterTypes.String },
			{ name = "messageData", required = false, type = ParameterTypes.Table },
			{ name = "messageType", required = false, type = ParameterTypes.MessageType }, -- default := Message
			{ name = "speakerKey", required = false, type = ParameterTypes.String },
			{ name = "image", required = false, type = ParameterTypes.ImageFile },
		},
		actionFunction = sendMessage,
	},
}
