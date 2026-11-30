local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Mission interface events",
		desc = "Sends the player's interface events that the Mission API waits for to synced code",
		date = "2026-11-30",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

if gadgetHandler:IsSyncedCode() then
	return false
end

-- Shared with api_missions_triggers.lua, which names the kinds its mission waits for and reads the message.
local INTERFACE_EVENT_KINDS_PARAM = "missionInterfaceEvents"
local MESSAGE_INTERFACE_EVENT = "MissionInterfaceEvent:"

local isKindAwaited = {}

-- Sent as a Lua rules message, the event reaches RecvLuaMsg on every client on the same frame.
function gadget:InterfaceEvent(kind, id)
	if isKindAwaited[kind] and not Spring.GetSpectatingState() then
		Spring.SendLuaRulesMsg(MESSAGE_INTERFACE_EVENT .. kind .. ":" .. id)
	end
end

function gadget:Initialize()
	local kinds = Spring.GetGameRulesParam(INTERFACE_EVENT_KINDS_PARAM)
	-- While a gadget has the call-in LuaUI works its interface events out, so it is not kept without need.
	if not kinds then
		gadgetHandler:RemoveGadget()
		return
	end
	for _, kind in ipairs(string.split(kinds, ",")) do
		isKindAwaited[kind] = true
	end
end
