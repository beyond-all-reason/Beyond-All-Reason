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

local InterfaceEvents = VFS.Include("luarules/mission_api/interface_events.lua")

local isKindAwaited = {}

-- Sent as a Lua rules message, the event reaches RecvLuaMsg on every client on the same frame.
function gadget:InterfaceEvent(kind, id)
	if isKindAwaited[kind] and not Spring.GetSpectatingState() then
		Spring.SendLuaRulesMsg(InterfaceEvents.Message(kind, id))
	end
end

function gadget:Initialize()
	local kinds = Spring.GetGameRulesParam(InterfaceEvents.KindsParam)
	-- While a gadget has the call-in LuaUI works its interface events out, so it is not kept without need.
	if not kinds then
		gadgetHandler:RemoveGadget()
		return
	end
	for _, kind in ipairs(string.split(kinds, ",")) do
		isKindAwaited[kind] = true
	end
end
