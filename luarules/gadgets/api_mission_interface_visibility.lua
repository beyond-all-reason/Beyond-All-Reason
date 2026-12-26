local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Mission interface visibility",
		desc = "Tells LuaUI when the Mission API hides or shows interface components",
		date = "2026-12-22",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

if gadgetHandler:IsSyncedCode() then
	return false
end

local SYNC_ACTION = "MissionInterfaceVisibilityChanged"

local function onVisibilityChanged()
	if Script.LuaUI("MissionInterfaceVisibilityChanged") then
		Script.LuaUI.MissionInterfaceVisibilityChanged()
	end
	return true
end

function gadget:Initialize()
	if not Spring.GetGameRulesParam("inMission") then
		gadgetHandler:RemoveGadget()
		return
	end
	gadgetHandler:AddSyncAction(SYNC_ACTION, onVisibilityChanged)
end

function gadget:Shutdown()
	gadgetHandler:RemoveSyncAction(SYNC_ACTION)
end
