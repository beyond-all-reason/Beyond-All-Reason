local widget = widget --- @type Widget

function widget:GetInfo()
	return {
		name = "Analytics API",
		desc = "Provides an API for sending analytics events using SendLuaUIMsg ",
		author = "uBdead",
		date = "Oct 2025",
		license = "GPL-v2",
		layer = -1, -- arbitrarily early, hopefully before want to use the API
		enabled = true,
		hidden = true,
	}
end

local analyticsEvents = require("common/analyticsEvents")

function widget:Update()
	analyticsEvents.stepPendingEvents()
end

function widget:Initialize()
	if WG.Analytics ~= nil or analyticsEvents == nil then
		return
	end

	WG.Analytics = {
		SendEvent = analyticsEvents.sendEvent,
	}
end

function widget:Shutdown()
	WG.Analytics = nil
end
