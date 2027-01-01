local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Activity Broadcast",
		desc = "Checks if there is keyboard/mouse activity or camera changes",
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

local MESSAGE_TYPE = "^"

--------------------------------------------------------------------------------
-- synced
--------------------------------------------------------------------------------
if gadgetHandler:IsSyncedCode() then
	local authToken = string.randomString(2)
	_G.authTokenActivity = authToken

	local function onActivity(_, playerID)
		SendToUnsynced("activityBroadcast", playerID)
	end

	function gadget:Initialize()
		gadgetHandler:RegisterLuaMsg(MESSAGE_TYPE, onActivity, authToken)
	end
else
	--------------------------------------------------------------------------------
	-- unsynced
	--------------------------------------------------------------------------------

	local GetMouseState = Spring.GetMouseState
	local GetLastUpdateSeconds = Spring.GetLastUpdateSeconds
	local SendLuaRulesMsg = Spring.SendLuaRulesMsg
	local GetCameraState = Spring.GetCameraState

	local activity = false
	local old_mx, old_my = 0, 0
	local updateTimer = 0
	local prevCameraState = GetCameraState()
	local authToken = SYNCED.authTokenActivity

	function gadget:Initialize()
		gadgetHandler:AddSyncAction("activityBroadcast", handleActivityEvent)
	end

	function gadget:Shutdown()
		gadgetHandler:RemoveSyncAction("activityBroadcast")
	end

	function handleActivityEvent(_, playerID)
		Script.LuaUI.ActivityEvent(playerID)
	end

	function gadget:Update()
		updateTimer = updateTimer + GetLastUpdateSeconds()
		if updateTimer > sendPacketEvery then
			-- mouse
			local mx, my = GetMouseState()
			if mx ~= old_mx or my ~= old_my then
				old_mx, old_my = mx, my
				activity = true
			end
			-- camera
			if not activity then
				local cameraState = GetCameraState()
				for i, stateindex in next, cameraState do
					if stateindex ~= prevCameraState[i] then
						activity = true
						prevCameraState = cameraState
						break
					end
				end
				if not activity then
					prevCameraState = cameraState
				end
			end

			if activity then
				SendLuaRulesMsg(MESSAGE_TYPE .. authToken)
				activity = false
			end
			updateTimer = 0
		end
	end

	function gadget:KeyPress(key, mods, isRepeat)
		activity = true
	end
end
