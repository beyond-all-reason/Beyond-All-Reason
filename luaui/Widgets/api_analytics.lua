local widget = widget --- @type Widget

function widget:GetInfo()
	return {
		name = "Analytics API",
		desc = "Provides an API for sending analytics events using SendLuaUIMsg ",
		author = "uBdead",
		date = "Oct 2025",
		license = "GPL-v2",
		layer = -1, -- expose API at init arbitrarily early, hopefully before want to use the API
		enabled = true,
	}
end

local analyticsEvents = require("common/analyticsEvents")

function widget:Update()
	analyticsEvents.stepPendingEvents()
end

function widget:Initialize()
	local Analytics = {}

	Analytics.SendEvent = analyticsEvents.sendEvent

	-- Initialize the analytics API
	if not WG.Analytics then
		WG.Analytics = Analytics
	end

	widgetHandler:RegisterGlobal("SendAnalyticsEvent", analyticsEvents.sendEvent)
end

function widget:Shutdown()
	widgetHandler:DeregisterGlobal("SendAnalyticsEvent")
	WG.Analytics = nil
end
