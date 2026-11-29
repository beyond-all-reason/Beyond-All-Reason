local ParameterTypes = GG["MissionAPI"].Modules.ParameterTypes.Types

local function forEachUnit(unitName, apply)
	if GG["MissionAPI"].Modules.Tracking.IsUnitNameUntracked(unitName) then
		return
	end
	for unitID in pairs(GG["MissionAPI"].trackedUnitIDs[unitName]) do
		apply(unitID)
	end
end

local function setUnitColor(unitName, color)
	forEachUnit(unitName, function(unitID)
		GG["MissionAPI"].Modules.UnitColor.Set(unitID, color)
	end)
end

local function clearUnitColor(unitName)
	forEachUnit(unitName, GG["MissionAPI"].Modules.UnitColor.Clear)
end

return {
	{
		type = "SetUnitColor",
		parameters = {
			{ name = "unitName", required = true, type = ParameterTypes.UnitName },
			{ name = "color", required = true, type = ParameterTypes.Color },
		},
		actionFunction = setUnitColor,
	},
	{
		type = "ClearUnitColor",
		parameters = {
			{ name = "unitName", required = true, type = ParameterTypes.UnitName },
		},
		actionFunction = clearUnitColor,
	},
}
