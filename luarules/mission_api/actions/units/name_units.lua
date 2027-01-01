local ParameterTypes = GG['MissionAPI'].Modules.ParameterTypes.Types
local getIncludedUnits = GG['MissionAPI'].Modules.UnitQuery.GetIncludedUnits

local function nameUnits(unitName, teamID, unitDefIDs, area)
	if area then
		area = GG['MissionAPI'].Modules.Areas.ResolveArea(area)
		if not area then
			return
		end
	end

	local unitsToName
	if unitDefIDs or not area then
		unitsToName = getIncludedUnits({ includeUnit = { teamName = teamID, unitDefName = unitDefIDs } })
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
			{ name = 'unitDefName', required = false, type = ParameterTypes.UnitDefNames },
			{ name = 'area', required = false, type = ParameterTypes.Area },
			requiresOneOf = { 'teamName', 'unitDefName', 'area' },
		},
		actionFunction = nameUnits,
	}
}
