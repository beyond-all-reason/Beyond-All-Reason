-- The command IDs of common/stateCommands.lua as a set. The engine runs these without touching the order queue.
local isStateCommand = {} ---@type table<integer, true>
for commandName in pairs(require("common/stateCommands")) do
	local commandID = CMD[commandName] or GameCMD[commandName]
	if commandID then
		isStateCommand[commandID] = true
	end
end

return isStateCommand
