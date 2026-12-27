function widget:GetInfo()
	return {
		name = "PvE Status Notifications",
		desc = "Sends PvE status events to the Notification Widget",
		author = "Damgam",
		date = "2025",
		layer = 5,
		enabled = true, --  loaded by default?
	}
end

local mode
for _, candidate in ipairs(require("common/pve_modes")) do
	if BAR.Utilities.Gametype[candidate.gametype]() then
		mode = candidate
		break
	end
end
if not mode then
	return false
end

local spGetGameRulesParam = Spring.GetGameRulesParam

local params = mode.rulesParams
local messages = mode.notifications
local endless = Spring.GetModOptions()[mode.modOptions.endless]

-- Each row plays once, all rows that apply in the same second.
local antiNukeReminders = {
	{ at = 50, message = messages.antiNukeReminder },
	{ at = 60, message = messages.antiNukeReminder },
	{ at = 65, message = messages.antiNukeReminder },
}
local bossProgress = {
	{ at = 50, message = messages.boss50Ready },
	{ at = 75, message = messages.boss75Ready },
	{ at = 90, message = messages.boss90Ready },
	{ at = 95, message = messages.boss95Ready },
	{ at = 98, message = messages.boss98Ready },
}
local bossHealthLeft = {
	{ at = 50, message = messages.boss50HealthLeft },
	{ at = 25, message = messages.boss25HealthLeft },
	{ at = 10, message = messages.boss10HealthLeft },
	{ at = 5, message = messages.boss5HealthLeft },
}

local played = {} -- by message or row
local bossIsAlive = false
local bossIsStaggered = false
local timer = 0

local function notify(message)
	if WG.notifications then -- (the Notifications widget can be off)
		WG.notifications.queueNotification(message)
	end
end

local function playOnce(message, key)
	if not played[key] then
		notify(message)
		played[key] = true
	end
end

function widget:Update(dt)
	timer = timer + dt
	if timer < 1 then
		return
	end
	timer = timer - 1

	local anger = spGetGameRulesParam(params.bossAnger)
	local health = spGetGameRulesParam(params.bossHealth)
	local techAnger = spGetGameRulesParam(params.techAnger)

	if techAnger then
		for _, row in ipairs(antiNukeReminders) do
			if techAnger >= row.at then
				playOnce(row.message, row)
			end
		end
	end
	if not anger or not health then
		return
	end

	if anger < 100 then
		for _, row in ipairs(bossProgress) do
			if anger >= row.at then
				playOnce(row.message, row)
			end
		end
		-- the death of the last boss resets its health and its anger in the same frame
		if bossIsAlive and health <= 0 then
			playOnce(messages.bossIsDestroyed, messages.bossIsDestroyed)
			if endless then
				bossIsAlive = false
				bossIsStaggered = false
				played = {}
			end
		end
	end

	if health > 0 then
		bossIsAlive = true
		if anger >= 100 then
			playOnce(messages.bossIsReady, messages.bossIsReady)
		end
		for _, row in ipairs(bossHealthLeft) do
			if health <= row.at then
				playOnce(row.message, row)
			end
		end

		local staggered = spGetGameRulesParam(params.bossStaggerActive)
		if staggered == true and not bossIsStaggered then
			bossIsStaggered = true
			notify(messages.bossGotStaggered)
		elseif staggered == false and bossIsStaggered then
			bossIsStaggered = false
			notify(messages.bossNoLongerStaggered)
		end
	end
end
