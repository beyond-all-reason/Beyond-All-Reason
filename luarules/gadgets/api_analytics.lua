local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Analytics API",
		desc = "Sends analytics events for moderation and gameplay reporting",
		author = "efrec",
		date = "2026-12-13",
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
