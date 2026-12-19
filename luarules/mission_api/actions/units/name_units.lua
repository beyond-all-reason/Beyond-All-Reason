local ParameterTypes = GG['MissionAPI'].Modules.ParameterTypes.Types
local getMatchingUnits = GG['MissionAPI'].Modules.UnitQuery.GetMatchingUnits
local getIncludedUnits = GG['MissionAPI'].Modules.UnitQuery.GetIncludedUnits

local function nameUnits(unitName, teamID, unitDefName, area)
	if area then
		area = GG['MissionAPI'].Modules.Areas.ResolveArea(area)
		if not area then
			return
		end
	end

	local unitsToName
	if unitDefName then
		unitsToName = getMatchingUnits(nil, unitDefName, teamID)
	elseif not area then
		unitsToName = getIncludedUnits({ includeUnit = { teamName = teamID } })
	end
	if area then
		local unitsInArea = GG['MissionAPI'].Modules.AreaTracking.GetUnitsInArea(area, teamID)
		unitsToName = unitsToName and table.valueIntersection(unitsToName, unitsInArea) or unitsInArea
	end

	local trackUnit = GG['MissionAPI'].Modules.Tracking.TrackUnit
	for _, unitID in pairs(unitsToName) do
		trackUnit(unitName, unitID)
	end
end

return {
	{
		type = 'NameUnits',
		parameters = {
			{ name = 'unitName', required = true, type = ParameterTypes.UnitName },
			{ name = 'teamName', required = false, type = ParameterTypes.TeamName },
			{ name = 'unitDefName', required = false, type = ParameterTypes.String },
			{ name = 'area', required = false, type = ParameterTypes.Area },
			requiresOneOf = { 'teamName', 'unitDefName', 'area' },
		},
		actionFunction = nameUnits,
	}
}
