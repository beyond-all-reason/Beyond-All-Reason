--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--
--	Copyright (C) 2007.
--	Licensed under the terms of the GNU GPL, v2 or later.
--
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Cursor Broadcast",
		desc = "Shows the mouse pos of allied players",
		author = "jK,TheFatController",
		date = "Apr,2009",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

--------------------------------------------------------------------------------

local numMousePos = 1 -- num mouse pos in 1 packet
local sendPacketEveryMin = 0.12
local sendPacketEveryMax = 0.35
local sendPacketEveryWhenSpec = 0.5
local playerCountScalingStart = 8
local playerCountScalingEnd = 64

--------------------------------------------------------------------------------

local PackU16 = VFS.PackU16
local MESSAGE_TYPE = "£"
local MOUSE_POS_BYTES = numMousePos * 4

if gadgetHandler:IsSyncedCode() then
	local authToken = string.randomString(2)
	_G.authTokenMouse = authToken

	local SendToUnsynced = SendToUnsynced
	local paused = false

	local function onMousePosition(payload, playerID)
		if paused or #payload ~= MOUSE_POS_BYTES then
			return
		end
		SendToUnsynced("mouseBroadcast", playerID, payload)
	end

	function gadget:GamePaused(_, isPaused)
		paused = isPaused
	end

	function gadget:Initialize()
		gadgetHandler:RegisterLuaMsg(MESSAGE_TYPE, onMousePosition, authToken)
	end
else
	--------------------------------------------------------------------------------

	--------------------------------------------------------------------------------

	local GetMouseState = Spring.GetMouseState
	local TraceScreenRay = Spring.TraceScreenRay
	local SendLuaRulesMsg = Spring.SendLuaRulesMsg
	local GetSpectatingState = Spring.GetSpectatingState
	local GetPlayerInfo = Spring.GetPlayerInfo
	local GetPlayerList = Spring.GetPlayerList
	local GetTeamInfo = Spring.GetTeamInfo
	local GetLastUpdateSeconds = Spring.GetLastUpdateSeconds
	local GetGameSpeed = Spring.GetGameSpeed
	local LuaUICallIn = Script.LuaUI
	local LuaUI = Script.LuaUI

	local floor = math.floor
	local abs = math.abs
	local strByte = string.byte

	local authToken = SYNCED.authTokenMouse
	local msgPrefix = MESSAGE_TYPE .. authToken .. ":"

	local myPlayerID = Spring.GetLocalPlayerID()
	local spec, _ = GetSpectatingState()
	local myAllyTeamID = select(5, GetPlayerInfo(myPlayerID, false))

	local playerBroadcastPeriod = sendPacketEveryMin
	local saveEach = playerBroadcastPeriod / numMousePos
	local updateTick = saveEach

	local updateTimer = 0
	local poshistory = {}

	local lastx, lastz = 0, 0
	local n = 0
	local wasBroadcastActive = false

	local tableConcat = table.concat
	local sendParts = { msgPrefix, false, false, false, false }

	local function ResetCursorBroadcastState()
		for i = 0, numMousePos * 2 + 1 do
			poshistory[i] = nil
		end
		lastx, lastz = 0, 0
		n = 0
		updateTimer = 0
		updateTick = saveEach
	end

	local function IsCursorBroadcastActive()
		local _, _, paused = GetGameSpeed()
		return not paused
	end

	local function RefreshSendInterval()
		local humanPlayerCount = 0
		local playerList = GetPlayerList() or {}
		for _, playerID in ipairs(playerList) do
			local _, _, isSpec, teamID = GetPlayerInfo(playerID, false)
			if not isSpec and not select(4, GetTeamInfo(teamID, false)) then
				humanPlayerCount = humanPlayerCount + 1
			end
		end

		if humanPlayerCount <= playerCountScalingStart then
			playerBroadcastPeriod = sendPacketEveryMin
		elseif humanPlayerCount >= playerCountScalingEnd then
			playerBroadcastPeriod = sendPacketEveryMax
		else
			playerBroadcastPeriod = sendPacketEveryMin
				+ (sendPacketEveryMax - sendPacketEveryMin)
					* (humanPlayerCount - playerCountScalingStart)
					/ (playerCountScalingEnd - playerCountScalingStart)
		end

		saveEach = (spec and sendPacketEveryWhenSpec or playerBroadcastPeriod) / numMousePos
		updateTick = updateTimer + saveEach
	end

	local function sendPositionPacket()
		local pn = 1
		for i = numMousePos, 1, -1 do
			local xStr = poshistory[i * 2]
			local zStr = poshistory[i * 2 + 1]
			if xStr and zStr then
				pn = pn + 1
				sendParts[pn] = xStr
				pn = pn + 1
				sendParts[pn] = zStr
			end
		end
		SendLuaRulesMsg(tableConcat(sendParts, "", 1, pn))
	end

	function gadget:Initialize()
		RefreshSendInterval()
		gadgetHandler:AddSyncAction("mouseBroadcast", handleMouseBroadcastEvent)
	end

	function gadget:Shutdown()
		gadgetHandler:RemoveSyncAction("mouseBroadcast")
	end

	function gadget:PlayerChanged(playerID)
		if playerID == myPlayerID then
			spec, _ = Spring.GetSpectatingState()
			myAllyTeamID = select(5, GetPlayerInfo(myPlayerID, false))
		end
		RefreshSendInterval()
	end

	function gadget:PlayerAdded()
		RefreshSendInterval()
	end

	function gadget:PlayerRemoved()
		RefreshSendInterval()
	end

	function handleMousePosEvent(_, playerID, x1, z1, x2, z2, click)
		if not Spring.CanSpectateAllTeams() then
			local _, _, targetSpec, _, allyTeamID = GetPlayerInfo(playerID, false)
			if targetSpec or allyTeamID ~= myAllyTeamID then
				return
			end
		end
		if LuaUICallIn("MouseCursorEvent") then
			LuaUI.MouseCursorEvent(playerID, x1, z1, x2, z2, click)
		end
	end

	function handleMouseBroadcastEvent(_, playerID, payload)
		if not payload or #payload ~= MOUSE_POS_BYTES then
			return
		end
		if not LuaUICallIn("MouseCursorEvent") then
			return
		end

		local x1b1, x1b2, z1b1, z1b2 = strByte(payload, 1, MOUSE_POS_BYTES)
		local x1 = x1b1 + x1b2 * 256
		local z1 = z1b1 + z1b2 * 256
		if Spring.CanSpectateAllTeams() then
			LuaUI.MouseCursorEvent(playerID, x1, z1, x1, z1, false)
		else
			local _, _, targetSpec, _, allyTeamID = GetPlayerInfo(playerID, false)
			if not targetSpec and allyTeamID == myAllyTeamID then
				LuaUI.MouseCursorEvent(playerID, x1, z1, x1, z1, false)
			end
		end
	end

	function gadget:Update()
		if not IsCursorBroadcastActive() then
			if wasBroadcastActive then
				ResetCursorBroadcastState()
			end
			wasBroadcastActive = false
			return
		end
		if not wasBroadcastActive then
			ResetCursorBroadcastState()
			wasBroadcastActive = true
		end

		updateTimer = updateTimer + GetLastUpdateSeconds()

		if updateTimer > updateTick then
			local mx, my = GetMouseState()
			local _, pos = TraceScreenRay(mx, my, true)

			if pos and (n == 1 or pos[1] ~= lastx or pos[3] ~= lastz) then -- only record change in position unless packet is already being instigated previous update tick
				local historyIdx = (n + 1) * 2
				poshistory[historyIdx] = PackU16(floor(pos[1]))
				poshistory[historyIdx + 1] = PackU16(floor(pos[3]))
				lastx, lastz = pos[1], pos[3]
				n = n + 1
			end
			updateTick = updateTimer + saveEach
		end

		if n >= numMousePos then
			n = 0
			updateTimer = 0
			updateTick = saveEach
			sendPositionPacket()
		end
	end

	function gadget:MousePress(x, y, button)
		if button == 2 then
			return
		end
		if not IsCursorBroadcastActive() then
			return
		end
		local mx, my = GetMouseState()
		local _, pos = TraceScreenRay(mx, my, true)

		if not pos then
			return
		end
		if abs(pos[1] - lastx) > 300 or abs(pos[3] - lastz) > 300 then
			for i = 0, 5 do
				local posindex = i % 2 == 0 and 1 or 3
				poshistory[i] = PackU16(floor(pos[posindex]))
			end
			lastx, lastz = pos[1], pos[3]
			updateTick = saveEach
			updateTimer = 0
			n = 0
			sendPositionPacket()
		end
	end
end
