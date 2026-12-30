---
--- Handling for the campaign AI's signals. Covers squads, regions, and base plans.
--- Messages are read out as the condition callins that they raise.
---

local signals = VFS.Include("luarules/Utilities/campaign_ai_msg.lua").Signal

local MESSAGE_TYPE = "ChaiSignal"

local unknownSignals = {}

local function readBasePlanFinished(teamID, basePlanID)
	local basePlanName = GG["MissionAPI"].Modules.BasePlans.GetName(teamID, basePlanID)
	if basePlanName then
		return "BasePlanFinished", basePlanName, teamID
	end
end

local function readSquadFinished(teamID, squadID)
	local squadName = GG["MissionAPI"].Modules.Squads.Assemble(teamID, squadID)
	if squadName then
		return "SquadAssembled", squadName, teamID
	end
end

local function readSquadDisbanded(teamID, squadID, gathersAgain)
	local squadName = GG["MissionAPI"].Modules.Squads.End(teamID, squadID, gathersAgain and gathersAgain == 1)
	if squadName then
		return "SquadDisbanded", squadName, teamID
	end
end

local function readSquadRetreated(teamID, squadID)
	local squadName = GG["MissionAPI"].Modules.Squads.GetName(teamID, squadID)
	if squadName then
		return "SquadRetreated", squadName, teamID
	end
end

local function readSquadPointReached(teamID, squadID)
	local squadName = GG["MissionAPI"].Modules.Squads.GetName(teamID, squadID)
	if squadName then
		return "SquadReachedPosition", squadName, teamID
	end
end

local function readRegionCrossed(callinName, teamID, regionID, squadID)
	local regionName = GG["MissionAPI"].Modules.AiRegions.GetName(teamID, regionID)
	local squadName = GG["MissionAPI"].Modules.Squads.GetName(teamID, squadID)
	if regionName and squadName then
		return callinName, regionName, squadName, teamID
	end
end

local function readRegionEntered(teamID, regionID, squadID)
	return readRegionCrossed("SquadEnteredRegion", teamID, regionID, squadID)
end

local function readRegionExited(teamID, regionID, squadID)
	return readRegionCrossed("SquadLeftRegion", teamID, regionID, squadID)
end

local readersBySignal = {
	[signals.BASE_PLAN_FINISHED] = readBasePlanFinished,
	[signals.SQUAD_FINISHED] = readSquadFinished,
	[signals.SQUAD_DISBANDED] = readSquadDisbanded,
	[signals.SQUAD_RETREATED] = readSquadRetreated,
	[signals.SQUAD_POINT_REACHED] = readSquadPointReached,
	[signals.REGION_ENTER] = readRegionEntered,
	[signals.REGION_EXIT] = readRegionExited,
}

---@return string? callinName `nil` unless the AI's host sent a signal.
---@return any ... the callin's arguments
local function readSignal(payload, playerID)
	local teamID, signal, id, detail = GG.CampaignAI.ReadSignal(payload, playerID)
	if not teamID then
		return
	end

	local reader = readersBySignal[signal]
	if not reader then
		if not unknownSignals[signal] then
			unknownSignals[signal] = true
			Spring.Log("ai_signals.lua", LOG.WARNING, "[Mission API] Unknown campaign AI signal: " .. signal)
		end
		return
	end

	return reader(teamID, id, detail)
end

return {
	MessageType = MESSAGE_TYPE,
	ReadSignal = readSignal,
}
