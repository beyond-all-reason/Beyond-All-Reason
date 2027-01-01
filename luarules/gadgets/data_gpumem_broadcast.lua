local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "GPU mem Broadcast",
		desc = "Broadcasts GPU mem usage",
		author = "Floris",
		date = "May 2018",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

--------------------------------------------------------------------------------
-- config
--------------------------------------------------------------------------------

local sendPacketEvery = 15
local MESSAGE_TYPE = "gpumem"

--------------------------------------------------------------------------------
-- synced
--------------------------------------------------------------------------------
if gadgetHandler:IsSyncedCode() then
	local authToken = string.randomString(2)
	_G.authTokenGpuMem = authToken

	local function onGpuMemory(payload, playerID)
		SendToUnsynced("gpumemBroadcast", playerID, tonumber(payload))
	end

	function gadget:Initialize()
		gadgetHandler:RegisterLuaMsg(MESSAGE_TYPE, onGpuMemory, authToken)
	end
else
	--------------------------------------------------------------------------------
	-- unsynced
	--------------------------------------------------------------------------------

	local GetLastUpdateSeconds = Spring.GetLastUpdateSeconds
	local SendLuaRulesMsg = Spring.SendLuaRulesMsg
	local authToken = SYNCED.authTokenGpuMem
	local updateTimer = 0

	function gadget:Initialize()
		gadgetHandler:AddSyncAction("gpumemBroadcast", handleEvent)
	end

	function gadget:Shutdown()
		gadgetHandler:RemoveSyncAction("gpumemBroadcast")
	end

	function handleEvent(_, playerID, mem)
		Script.LuaUI.GpuMemEvent(playerID, mem)
	end

	function gadget:Update()
		updateTimer = updateTimer + GetLastUpdateSeconds()
		if updateTimer > sendPacketEvery then
			local used, max = Spring.GetVidMemUsage()
			if type(used) == "number" and used > 0 then
				SendLuaRulesMsg(MESSAGE_TYPE .. authToken .. ":" .. math.ceil((used / max) * 100))
				updateTimer = 0
			end
		end
	end
end
