local ParameterTypes = GG["MissionAPI"].Modules.ParameterTypes.Types
local tracking = GG["MissionAPI"].Modules.Tracking
local trackedUnitIDs = GG["MissionAPI"].trackedUnitIDs

local function collectUnitIDs(unitName)
	if tracking.IsUnitNameUntracked(unitName) then
		return false
	end

	local unitIDs = {}
	for id in pairs(trackedUnitIDs[unitName]) do
		table.insert(unitIDs, id)
	end
	return unitIDs
end

local function assembleSquad(squadName, teamID, unitName)
	local unitIDs = collectUnitIDs(unitName)
	if not unitIDs then
		return
	end

	local squadID = GG["MissionAPI"].Modules.Squads.Define(squadName, teamID)
	if not squadID then
		return
	end

	GG["CampaignAI"].AssembleSquad(squadID, unitIDs, teamID)
end

return {
	{
		type = "AssembleSquad",
		parameters = {
			{ name = "squadName", required = true, type = ParameterTypes.SquadName },
			{ name = "teamName", required = true, type = ParameterTypes.AiTeamName },
			{ name = "unitName", required = true, type = ParameterTypes.UnitName },
		},
		actionFunction = assembleSquad,
	},
}
