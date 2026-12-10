local ParameterTypes = GG["MissionAPI"].Modules.ParameterTypes.Types
local tracking = GG["MissionAPI"].Modules.Tracking
local trackedUnitIDs = GG["MissionAPI"].trackedUnitIDs

local function collectUnitIDs(unitName, teamID)
	local unitIDs = {}
	if tracking.IsUnitNameUntracked(unitName) then
		return unitIDs
	end

	for id in pairs(trackedUnitIDs[unitName]) do
		if Spring.GetUnitTeam(id) == teamID then
			table.insert(unitIDs, id)
		end
	end
	return unitIDs
end

local function assembleSquad(squadName, teamID, unitName)
	local unitIDs = collectUnitIDs(unitName, teamID)
	if #unitIDs == 0 then
		return
	end

	local squadID = GG["MissionAPI"].Modules.Squads.Define(squadName, teamID)
	if not squadID then
		return
	end

	GG["CampaignAI"].AssembleSquad(squadID, unitIDs, teamID)
	GG["MissionAPI"].Modules.Squads.Assemble(teamID, squadID)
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
