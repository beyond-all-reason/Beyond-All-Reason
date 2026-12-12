local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Analytics API",
		desc = "Sends analytics events for gadgets, independently of LuaUI",
		author = "efrec",
		date = "December 2026",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

if gadgetHandler:IsSyncedCode() then
	return
end

local analyticsEvents = require("common/analyticsEvents")

function gadget:Update()
	analyticsEvents.stepPendingEvents()
end

function gadget:Initialize()
	GG.Analytics = {
		SendEvent = analyticsEvents.sendEvent,
	}
end

function gadget:Shutdown()
	GG.Analytics = nil
end
