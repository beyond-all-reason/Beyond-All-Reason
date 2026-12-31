---
--- Puts spawned units aboard a transport at once, without the flight and the pickup.
---

local function warn(message, unitID)
	Spring.Log("passengers.lua", LOG.WARNING, "[Mission API] " .. message .. ": " .. unitID)
end

--- The attach point is lowered by the passenger's height first, as when the engine loads one.
local function attachToScriptedLink(transportID, passengerID)
	local height = Spring.GetUnitHeight(passengerID) * COBSCALE
	if Spring.GetCOBScriptID(transportID, "BeginTransport") then
		Spring.CallCOBScript(transportID, "BeginTransport", 0, height)
	end
	local _, scriptPiece = Spring.CallCOBScript(transportID, "QueryTransport", 1, 0, height)
	local piece = Spring.GetUnitScriptPiece(transportID, scriptPiece) or 0
	-- Forced: whether it fits is validated, and the ground under the transport does not matter.
	Spring.UnitAttach(transportID, passengerID, piece, true)
	-- Landing would push the passenger into the ground.
	Spring.MoveCtrl.SetGunshipMoveTypeData(transportID, "dontLand", true)
end

--- Whether a transport has room for one more unit of this def. Without tractor beams the validation has checked it.
local function hasRoom(transportID, passengerDefName)
	local transportAPI = GG.TransportAPI
	if not (transportAPI and transportAPI.IsTractorTransport(transportID)) then
		return true
	end
	local seats = transportAPI.GetPassengerSizeForDef(UnitDefNames[passengerDefName].id)
	return Spring.GetUnitRulesParam(transportID, "transporterHasSlotOfSize" .. seats) == true
		and not transportAPI.IsTransportFull(transportID, seats - 1)
end

local function board(transportID, passengerID)
	local scriptEnv = Spring.UnitScript.GetScriptEnv(transportID)
	if scriptEnv and scriptEnv.PerformLoadInstant then
		Spring.UnitScript.CallAsUnit(transportID, scriptEnv.PerformLoadInstant, passengerID)
	elseif Spring.GetCOBScriptID(transportID, "QueryTransport") then
		attachToScriptedLink(transportID, passengerID)
	end
	if Spring.GetUnitTransporter(passengerID) ~= transportID then
		warn("A passenger could not board its transport", passengerID)
	end
end

return {
	HasRoom = hasRoom,
	Board = board,
}
