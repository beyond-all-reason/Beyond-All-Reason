---
--- How a player's interface events (clicks, hotkeys) get from their client to the conditions:
--- api_mission_interface_events.lua sends them, api_missions_triggers.lua reads them.
---

local PREFIX = "MissionInterfaceEvent:"
local PATTERN = "^" .. PREFIX .. "(%a+):(.+)$"

return {
	-- Game rules param: the kinds of event the loaded mission waits for, separated by commas.
	KindsParam = "missionInterfaceEvents",

	---@param kind string
	---@param id string
	---@return string message the Lua rules message that carries the event
	Message = function(kind, id)
		return PREFIX .. kind .. ":" .. id
	end,

	---@param message string
	---@return string? kind nil for a message that carries no interface event
	---@return string? id
	Read = function(message)
		return message:match(PATTERN)
	end,
}
