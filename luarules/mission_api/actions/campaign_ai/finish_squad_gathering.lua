local ParameterTypes = GG["MissionAPI"].Modules.ParameterTypes.Types

local function finishSquadGathering(squadName)
	local squadID, teamID = GG["MissionAPI"].Modules.Squads.Get(squadName)
	if squadID then
		GG["CampaignAI"].FinishSquadGathering(squadID, teamID)
	end
end

return {
	{
		type = "FinishSquadGathering",
		parameters = {
			{ name = "squadName", required = true, type = ParameterTypes.SquadName },
		},
		actionFunction = finishSquadGathering,
	},
}
