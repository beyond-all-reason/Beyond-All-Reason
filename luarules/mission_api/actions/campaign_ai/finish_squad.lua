local ParameterTypes = GG["MissionAPI"].Modules.ParameterTypes.Types

local function finishSquad(squadName)
	local squadID, teamID = GG["MissionAPI"].Modules.Squads.Get(squadName)
	if squadID then
		GG["CampaignAI"].FinishSquad(squadID, teamID)
	end
end

return {
	{
		type = "FinishSquad",
		parameters = {
			{ name = "squadName", required = true, type = ParameterTypes.SquadName },
		},
		actionFunction = finishSquad,
	},
}
