local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "FPS Broadcast",
		desc = "Broadcasts FramesPerSecond",
		author = "Floris",
		date = "July,2016",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

--------------------------------------------------------------------------------
-- config
--------------------------------------------------------------------------------

local sendPacketEvery = 2
local MESSAGE_TYPE = "@" -- has special meaning in the demo-parser

--------------------------------------------------------------------------------
-- synced
--------------------------------------------------------------------------------
if gadgetHandler:IsSyncedCode() then
	local authToken = string.randomString(2)
	_G.authTokenFps = authToken

	local function onFps(payload, playerID)
		SendToUnsynced("fpsBroadcast", playerID, tonumber(payload))
	end

	function gadget:Initialize()
		gadgetHandler:RegisterLuaMsg(MESSAGE_TYPE, onFps, authToken)
	end
else
	--------------------------------------------------------------------------------
	-- unsynced
	--------------------------------------------------------------------------------

	local GetLastUpdateSeconds = Spring.GetLastUpdateSeconds
	local SendLuaRulesMsg = Spring.SendLuaRulesMsg
	local GetFPS = Spring.GetFPS

	local updateTimer = 0
	local avgFps = GetFPS()
	local numFrames = 0
	local authToken = SYNCED.authTokenFps

	function gadget:Initialize()
		gadgetHandler:AddSyncAction("fpsBroadcast", handleFpsEvent)
	end

	function gadget:Shutdown()
		gadgetHandler:RemoveSyncAction("fpsBroadcast")
	end

	function handleFpsEvent(_, playerID, fps)
		if Script.LuaUI("FpsEvent") then
			Script.LuaUI.FpsEvent(playerID, fps)
		end
	end

	function gadget:Update()
		updateTimer = updateTimer + GetLastUpdateSeconds()
		numFrames = numFrames + 1
		avgFps = ((avgFps * (numFrames - 1)) + GetFPS()) / numFrames
		if updateTimer > sendPacketEvery then
			SendLuaRulesMsg(MESSAGE_TYPE .. authToken .. ":" .. math.floor(avgFps + 0.5))
			updateTimer = 0
			avgFps = 0
			numFrames = 0
		end
	end
end
