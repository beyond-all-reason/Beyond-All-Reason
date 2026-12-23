local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Wanted Speed",
		desc = "Limits the move speed of AI-controlled units",
		author = "efrec",
		date = "2026-12-10",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true, -- auto disables
	}
end

if not gadgetHandler:IsSyncedCode() then
	return
end

local CMD_WANTED_SPEED = GameCMD.WANTED_SPEED
local isSkirmishAITeam = BAR.Utilities.IsSkirmishAITeam
local ATTRIBUTE_SOURCE = "wantedSpeed"

local isStrafeAirUnit = {}
for unitDefID, unitDef in pairs(UnitDefs) do
	if unitDef.isAirUnit and not unitDef.isHoveringAirUnit then
		isStrafeAirUnit[unitDefID] = true
	end
end

local wantedSpeeds = {} ---@type table<UnitID, number?>
local reapplySpeeds = {} ---@type table<UnitID, true?>

local function setWantedSpeed(unitID, speed)
	wantedSpeeds[unitID] = speed
	GG.UnitAttributes.SetUnitAttribute(unitID, "maxWantedSpeed", speed, ATTRIBUTE_SOURCE)
end

local function clearWantedSpeed(unitID)
	if wantedSpeeds[unitID] ~= nil then
		wantedSpeeds[unitID] = nil
		reapplySpeeds[unitID] = nil
		GG.UnitAttributes.SetUnitAttribute(unitID, "maxWantedSpeed", nil, ATTRIBUTE_SOURCE)
	end
end

function gadget:AllowCommand(unitID, unitDefID, unitTeam, cmdID, cmdParams)
	if not isStrafeAirUnit[unitDefID] and isSkirmishAITeam(unitTeam) then
		local speed = cmdParams[1]
		if speed ~= nil and speed > 0 then
			setWantedSpeed(unitID, speed)
		else
			clearWantedSpeed(unitID)
		end
	end
	return false
end

function gadget:UnitCommand(unitID)
	if wantedSpeeds[unitID] ~= nil then
		reapplySpeeds[unitID] = true
	end
end

function gadget:UnitCmdDone(unitID)
	if wantedSpeeds[unitID] ~= nil then
		reapplySpeeds[unitID] = true
	end
end

function gadget:GameFrame()
	for unitID in pairs(reapplySpeeds) do
		reapplySpeeds[unitID] = nil
		setWantedSpeed(unitID, wantedSpeeds[unitID])
	end
end

function gadget:UnitDestroyed(unitID)
	wantedSpeeds[unitID] = nil
	reapplySpeeds[unitID] = nil
end

function gadget:UnitGiven(unitID)
	clearWantedSpeed(unitID)
end

function gadget:Initialize()
	if not table.any(Spring.GetTeamList(), isSkirmishAITeam) then
		gadgetHandler:RemoveGadget()
		return
	end
	gadgetHandler:RegisterAllowCommand(CMD_WANTED_SPEED)
end

function gadget:Shutdown()
	if GG.UnitAttributes then
		for unitID in pairs(wantedSpeeds) do
			clearWantedSpeed(unitID)
		end
	end
end
