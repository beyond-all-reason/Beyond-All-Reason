--- Sends analytics events as "complex-match-event" Lua messages. Call `stepPendingEvents` once per frame.
local analyticsEvents = {}

local spGetPlayerInfo = Spring.GetPlayerInfo
local spGetMyPlayerID = Spring.GetLocalPlayerID
local spGetGameFrame = Spring.GetGameFrame
local spLog = Spring.Log
local spSendLuaUIMsg = Spring.SendLuaUIMsg
local spGetGameRulesParam = Spring.GetGameRulesParam

local pendingAnalytics = {}

local function analyticsCoroutine(eventType, eventData)
	local myPlayerName = spGetPlayerInfo(spGetMyPlayerID())
	local frameNumber = spGetGameFrame()
	local gameID = spGetGameRulesParam("GameID")
	local jsondict = {}
	-- Add static fields
	jsondict.eventtype = eventType
	jsondict.username = myPlayerName
	jsondict.frame = frameNumber
	jsondict.gameID = gameID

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

	local jsonstr = Json.encode(jsondict)
	coroutine.yield()

	local b64str = string.base64Encode(jsonstr)
	coroutine.yield()

	local complexMatchEvent = "complex-match-event:" .. b64str
	-- TODO would ideally be forwarded via lobby, for privacy and to avoid bloating replays
	spSendLuaUIMsg(complexMatchEvent)
end

---Sends an analytics event to the telemetry system.
---WARNING: Do NOT include any personal information in eventType or eventData.
---WARNING: Data sent via this function may be intercepted by other players (including opponents!).
---Only send anonymized, non-personal game-related data.
---This function is intended for gameplay analytics and debugging, not for user tracking.
---@param eventType string The type of event to send (must not contain personal info)
---@param eventData table? Additional event data (must not contain personal info)
function analyticsEvents.sendEvent(eventType, eventData)
	local co = coroutine.create(function()
		analyticsCoroutine(eventType, eventData)
	end)
	table.insert(pendingAnalytics, co)
end

function analyticsEvents.stepPendingEvents()
	local finished = {}
	for i, co in ipairs(pendingAnalytics) do
		coroutine.resume(co)
		if coroutine.status(co) == "dead" then
			finished[#finished + 1] = i
		end
	end
	for j = #finished, 1, -1 do
		table.remove(pendingAnalytics, finished[j])
	end
end

return analyticsEvents
