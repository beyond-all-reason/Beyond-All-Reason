local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "LOS View",
		desc = "Turns LOS view on when playing and off when becoming spectator.",
		author = "Bluestone",
		date = "",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

-- Localized Spring API for performance
local spGetGameFrame = Spring.GetGameFrame
local spGetSpectatingState = Spring.GetSpectatingState

local myPlayerID = Spring.GetLocalPlayerID()
local lastMapDrawMode = Spring.GetMapDrawMode()
local hasShutDown = false
local isSpectating = spGetSpectatingState()

local function TurnOnLOS()
	if Spring.GetMapDrawMode() ~= "los" then
		Spring.SendCommands("togglelos")
	end
end

local function TurnOffLOS()
	if Spring.GetMapDrawMode() == "los" then
		Spring.SendCommands("togglelos")
	end
end

function widget:Initialize()
	myPlayerID = Spring.GetLocalPlayerID()
	isSpectating = spGetSpectatingState()
	if spGetGameFrame() > 0 and lastMapDrawMode == "los" then
		TurnOnLOS()
	else
		TurnOffLOS()
	end
	if spGetGameFrame() > 0 then
		widgetHandler:RemoveCallIn("GameFrame")
	end
end

function widget:GameFrame(frame) -- somehow widget:GameStart() didn't work
	if frame == 1 then
		widgetHandler:RemoveCallIn("GameFrame")
		myPlayerID = Spring.GetLocalPlayerID()
		isSpectating = spGetSpectatingState()
		if isSpectating then
			TurnOffLOS()
		else
			TurnOnLOS()
		end
	end
end

function widget:Shutdown()
	lastMapDrawMode = Spring.GetMapDrawMode()
	hasShutDown = true
	TurnOffLOS()
end

function widget:PlayerChanged(playerID)
	if playerID == myPlayerID then
		local nowSpectating = spGetSpectatingState()
		if nowSpectating ~= isSpectating then
			isSpectating = nowSpectating
			if spGetGameFrame() > 0 then
				if isSpectating then
					TurnOffLOS()
				else
					TurnOnLOS()
				end
			end
		end
	end
end

function widget:GetConfigData() --save config
	-- saved before Shutdown, and sometimes again after it has turned the LOS view off
	if not hasShutDown then
		lastMapDrawMode = Spring.GetMapDrawMode()
	end
	return { lastMapDrawMode = lastMapDrawMode }
end

function widget:SetConfigData(data) --load config
	if data.lastMapDrawMode then
		lastMapDrawMode = data.lastMapDrawMode
	end
end
