----------------------------------------------------------------
-- global variables
----------------------------------------------------------------
local versionNumber = "v1.3"
local delay = 12
local postponedDelay = 60
local endTime
local mx, my
local postponed = false

----------------------------------------------------------------
-- speedups
----------------------------------------------------------------
local DiffTimers = Spring.DiffTimers
local GetTimer = Spring.GetTimer
local SendCommands = Spring.SendCommands
local Echo = Spring.Echo
local GetMouseState = Spring.GetMouseState

----------------------------------------------------------------
-- callins
----------------------------------------------------------------

local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Autoquit",
		desc = versionNumber
			.. " Automatically quits "
			.. delay
			.. "s after the game ends. Any mouse or keyboard input postpones it. (every "
			.. postponedDelay
			.. " seconds) ",
		author = "Evil4Zerggin & zwzsg",
		date = "25 December 2008",
		license = "GNU LGPL, v2.1 or later",
		layer = 0,
		enabled = true,
		handler = true, -- to read widgetHandler.textOwner
	}
end

local chobbyLoaded = false
if Spring.GetMenuName and string.find(string.lower(Spring.GetMenuName()), "chobby") ~= nil then
	chobbyLoaded = true
end

-- these only run after the game has ended
local inputCallins = { "Update", "KeyPress", "MouseWheel" }

local function postpone()
	postponed = true
	endTime = GetTimer() -- set new endtime, because I've had times that game was running for ages because i wasn't attending pc but somehow it detect a move
end

function widget:Initialize()
	for _, name in ipairs(inputCallins) do
		widgetHandler:RemoveWidgetCallIn(name, widget)
	end
end

function widget:GameOver()
	endTime = GetTimer()
	mx, my = GetMouseState()
	for _, name in ipairs(inputCallins) do
		widgetHandler:UpdateWidgetCallIn(name, widget)
	end
	Echo("<autoquit> " .. BAR.I18N("ui.autoquit.countdown", { delay = delay, postponedDelay = postponedDelay }))
end

function widget:KeyPress()
	postpone()
end

function widget:MouseWheel()
	postpone()
end

function widget:Update(dt)
	local nmx, nmy, leftPressed, middlePressed, rightPressed = GetMouseState()
	if nmx ~= mx or nmy ~= my or leftPressed or middlePressed or rightPressed then
		mx, my = nmx, nmy
		postpone()
	elseif widgetHandler.textOwner then
		-- an open chat line keeps its key presses from other widgets
		postpone()
	elseif DiffTimers(GetTimer(), endTime) > (postponed and postponedDelay or delay) then
		Echo("<autoquit> " .. BAR.I18N("ui.autoquit.quitting"))
		if chobbyLoaded then
			Spring.Reload("")
		else
			SendCommands("quitforce")
		end
	end
end
