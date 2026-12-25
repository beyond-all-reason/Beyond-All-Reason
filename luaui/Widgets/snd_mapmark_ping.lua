local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Mapmark Ping",
		desc = "Plays a sound when a point mapmark is placed by an allied player.",
		author = "hihoman23",
		date = "June 2024",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

local mapmarkFile = "sounds/ui/mappoint2.wav"
local volume = 0.6

function widget:Initialize()
	WG.mapmarkping = {}
	WG.mapmarkping.getMapmarkVolume = function()
		return volume
	end
	WG.mapmarkping.setMapmarkVolume = function(value)
		volume = value
	end
end

function widget:MapDrawCmd(playerID, cmdType, x, y, z, a, b, c)
	if WG.ignoreList and WG.ignoreList.isPlayerIgnored(playerID) then
		return
	end
	if WG.continuouslyClearMapmarks or (WG.clearmapmarks and WG.clearmapmarks.continuous) then
		return
	end
	if cmdType == "point" then
		-- the channel has to follow the last argument in use: after nils the engine does not see it
		Spring.PlaySoundFile(mapmarkFile, volume * 20, x, y, z, "ui")
		Spring.PlaySoundFile(mapmarkFile, volume * 0.3, "ui") -- to make sure it's still somewhat audible when far away
	end
end

function widget:GetConfigData(data)
	return {
		volume = volume,
	}
end

function widget:SetConfigData(data)
	if data.volume ~= nil then
		volume = data.volume
	end
end
