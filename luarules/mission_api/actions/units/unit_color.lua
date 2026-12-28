local ParameterTypes = GG["MissionAPI"].Modules.ParameterTypes.Types

local function forEachUnit(unitName, apply)
	if GG["MissionAPI"].Modules.Tracking.IsUnitNameUntracked(unitName) then
		return
	end
	if not GG.UnitColor then
		Spring.Log("unit_color.lua", LOG.WARNING, "No GG.UnitColor, so no color change for " .. unitName)
		return
	end
	for unitID in pairs(GG["MissionAPI"].trackedUnitIDs[unitName]) do
		apply(unitID)
	end
end

local function setUnitColor(unitName, color)
	forEachUnit(unitName, function(unitID)
		GG.UnitColor.Set(unitID, color)
	end)
end

local function clearUnitColor(unitName)
	forEachUnit(unitName, function(unitID)
		GG.UnitColor.Clear(unitID)
	end)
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
