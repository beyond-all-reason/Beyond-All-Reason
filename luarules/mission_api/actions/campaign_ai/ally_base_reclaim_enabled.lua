local ParameterTypes = GG["MissionAPI"].Modules.ParameterTypes.Types

local function enableAllyBaseReclaim(teamID)
	GG["CampaignAI"].SetAllyBaseReclaimEnabled(true, teamID)
end

local function disableAllyBaseReclaim(teamID)
	GG["CampaignAI"].SetAllyBaseReclaimEnabled(false, teamID)
end

return {
	{
		type = "EnableAllyBaseReclaim",
		parameters = {
			{ name = "teamName", required = true, type = ParameterTypes.AiTeamName },
		},
		actionFunction = enableAllyBaseReclaim,
	},
	{
		type = "DisableAllyBaseReclaim",
		parameters = {
			{ name = "teamName", required = true, type = ParameterTypes.AiTeamName },
		},
		actionFunction = disableAllyBaseReclaim,
	},
}
