local ParameterTypes = GG["MissionAPI"].Modules.ParameterTypes.Types

local function setAiMexCap(teamID, share, countsAllies)
	GG["CampaignAI"].SetMexCap(share, countsAllies or false, teamID)
end

local function setAiMilitaryTasks(teamID, canScout, canRaid, canAttack)
	GG["CampaignAI"].SetMilitaryTasks(canScout, canRaid, canAttack, teamID)
end

local function setUnitDefRetreatThreshold(unitDefName, teamID, threshold)
	GG["CampaignAI"].SetUnitDefRetreat(UnitDefNames[unitDefName].id, threshold, teamID)
end

return {
	{
		type = "SetAiMexCap",
		parameters = {
			{ name = "teamName", required = true, type = ParameterTypes.AiTeamName },
			{ name = "share", required = true, type = ParameterTypes.Fraction }, -- of the map's metal spots; 1 is no cap
			{ name = "countsAllies", required = false, type = ParameterTypes.Boolean },
		},
		actionFunction = setAiMexCap,
	},
	{
		type = "SetAiMilitaryTasks",
		parameters = {
			{ name = "teamName", required = true, type = ParameterTypes.AiTeamName },
			{ name = "canScout", required = false, type = ParameterTypes.Boolean },
			{ name = "canRaid", required = false, type = ParameterTypes.Boolean },
			{ name = "canAttack", required = false, type = ParameterTypes.Boolean },
			requiresOneOf = { "canScout", "canRaid", "canAttack" },
		},
		actionFunction = setAiMilitaryTasks,
	},
	{
		type = "SetUnitDefRetreatThreshold",
		parameters = {
			{ name = "unitDefName", required = true, type = ParameterTypes.UnitDefName },
			{ name = "teamName", required = true, type = ParameterTypes.AiTeamName },
			{ name = "threshold", required = true, type = ParameterTypes.Fraction }, -- of a unit's health
		},
		actionFunction = setUnitDefRetreatThreshold,
	},
}
