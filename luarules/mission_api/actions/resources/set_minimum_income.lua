local ParameterTypes = GG['MissionAPI'].Modules.ParameterTypes.Types

local function setMinimumIncome(teamID, metal, energy)
	if metal then
		GG["MissionAPIActionHelper"].setMinimumMetalIncome(teamID, metal)
	end
	if energy then
		GG["MissionAPIActionHelper"].setMinimumEnergyIncome(teamID, energy)
	end
end

return {
	{
		type = 'SetMinimumIncome',
		parameters = {
			{ name = 'teamName', required = true, type = ParameterTypes.TeamName },
			{ name = 'metal', required = false, type = ParameterTypes.Quantity },
			{ name = 'energy', required = false, type = ParameterTypes.Quantity },
			requiresOneOf = { 'metal', 'energy' },
		},
		actionFunction = setMinimumIncome,
	}
}
