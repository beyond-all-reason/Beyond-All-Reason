--- Sends analytics events as "complex-match-event" Lua messages. Call `stepPendingEvents` once per frame.
local analyticsEvents = {}

local spGetGameFrame = Spring.GetGameFrame
local spLog = Spring.Log
local spSendLuaUIMsg = Spring.SendLuaUIMsg
local spGetGameRulesParam = Spring.GetGameRulesParam
local isSinglePlayer = BAR.Utilities.Gametype.IsSinglePlayer

local pendingAnalytics = {}

local function analyticsCoroutine(jsondict)
	local jsonstr = Json.encode(jsondict)
	coroutine.yield()

	local b64str = string.base64Encode(jsonstr)
	coroutine.yield()

	local complexMatchEvent = "complex-match-event:" .. b64str
	-- TODO would ideally be forwarded via lobby, for privacy and to avoid bloating replays
	spSendLuaUIMsg(complexMatchEvent, "a")
end

---Sends an analytics event to the telemetry system.
---WARNING: Do NOT include any personal information in eventType or eventData.
---WARNING: Data sent via this function may be intercepted by other players (including opponents!).
---Only send anonymized, non-personal game-related data.
---This function is intended for gameplay analytics and debugging, not for user tracking.
---@param eventType string The type of event to send (must not contain personal info)
---@param eventData table? Additional event data (must not contain personal info)
function analyticsEvents.sendEvent(eventType, eventData)
	if isSinglePlayer() then
		return
	end

	local jsondict = {}
	-- Add static fields
	jsondict.eventtype = eventType
	jsondict.frame = spGetGameFrame()
	jsondict.gameID = spGetGameRulesParam("GameID")

	-- Add eventData incrementally
	if type(eventData) == "table" then
		local keys = {}
		for k in pairs(eventData) do
			keys[#keys + 1] = k
		end
		local i = 1
		while i <= #keys do
			local k = keys[i]
			if jsondict[k] == nil then
				jsondict[k] = eventData[k]
			else
				spLog("Analytics API", LOG.WARNING, "Key conflict, skipping", k)
			end
			i = i + 1
		end
	end

	local co = coroutine.create(function()
		analyticsCoroutine(jsondict)
	end)
	table.insert(pendingAnalytics, co)
end

function analyticsEvents.stepPendingEvents()
	if not pendingAnalytics[1] then
		return
	end

	local finished = {}
	for i, co in ipairs(pendingAnalytics) do
		local ok, err = coroutine.resume(co)
		if not ok then
			spLog("Analytics API", LOG.WARNING, "Event dropped:", err)
		end
		if coroutine.status(co) == "dead" then
			finished[#finished + 1] = i
		end
	end
	for j = #finished, 1, -1 do
		table.remove(pendingAnalytics, finished[j])
	end
end

return analyticsEvents
