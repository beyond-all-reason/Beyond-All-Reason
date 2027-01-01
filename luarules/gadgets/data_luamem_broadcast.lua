local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Lua mem Broadcast",
		desc = "Broadcasts Lua mem usage",
		author = "Floris",
		date = "June 2026",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

--------------------------------------------------------------------------------
-- config
--------------------------------------------------------------------------------

local sendPacketEvery = 10

local MESSAGE_TYPE = "%"

--------------------------------------------------------------------------------
-- synced
--------------------------------------------------------------------------------
if gadgetHandler:IsSyncedCode() then
	local authToken = string.randomString(2)
	_G.authTokenLuaMem = authToken

	local function onLuaMemory(payload, playerID)
		local um = tonumber(payload)
		if um then
			SendToUnsynced("luamemBroadcast", playerID, um)
		end
	end

	function gadget:Initialize()
		gadgetHandler:RegisterLuaMsg(MESSAGE_TYPE, onLuaMemory, authToken)
	end
else
	--------------------------------------------------------------------------------
	-- unsynced
	--------------------------------------------------------------------------------

	local GetLastUpdateSeconds = Spring.GetLastUpdateSeconds
	local SendLuaRulesMsg = Spring.SendLuaRulesMsg
	local GetLuaMemUsage = Spring.GetLuaMemUsage
	local authToken = SYNCED.authTokenLuaMem
	local updateTimer = 0

	function gadget:Initialize()
		gadgetHandler:AddSyncAction("luamemBroadcast", handleEvent)
	end

	function gadget:Shutdown()
		gadgetHandler:RemoveSyncAction("luamemBroadcast")
	end

	function handleEvent(_, playerID, um)
		Script.LuaUI.LuaMemEvent(playerID, um)
	end

	function gadget:Update()
		updateTimer = updateTimer + GetLastUpdateSeconds()
		if updateTimer > sendPacketEvery then
			local _, _, _, _, um = GetLuaMemUsage()
			if type(um) == "number" then
				SendLuaRulesMsg(MESSAGE_TYPE .. authToken .. ":" .. math.ceil(um / 1024))
				updateTimer = 0
			end
		end
	end
end
