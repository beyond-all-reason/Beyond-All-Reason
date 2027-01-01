local ParameterTypes = GG["MissionAPI"].Modules.ParameterTypes.Types

local function retreatSquad(squadName)
	local squadID, teamID = GG["MissionAPI"].Modules.Squads.GetAssembled(squadName)
	if squadID then
		GG["CampaignAI"].RetreatSquad(squadID, teamID)
	end
end

return {
	{
		type = "RetreatSquad",
		parameters = {
			{ name = "squadName", required = true, type = ParameterTypes.SquadName },
		},
		actionFunction = retreatSquad,
	},
}
