local ParameterTypes = GG["MissionAPI"].Modules.ParameterTypes.Types
local getMatchingUnits = GG["MissionAPI"].Modules.UnitQuery.GetMatchingUnits

local revealNames = GG["MissionAPI"].revealNames
local dummyTeams = GG["MissionAPI"].DummyTeams

-- Dead units leave the list for good, as the engine reuses unit IDs.
local function getLivingCenter(unitIDs)
	for i = #unitIDs, 1, -1 do
		if Spring.GetUnitIsDead(unitIDs[i]) ~= false then
			table.remove(unitIDs, i)
		end
	end
	return Spring.GetUnitArrayCentroid(unitIDs)
end

local function unrevealLocation(revealName)
	local grantID = revealNames[revealName]
	if grantID then
		revealNames[revealName] = nil
		GG.Sight.Remove(grantID)
	end
end

-- Several units under one name share one sight, at their middle.
local function revealLocation(revealName, unitName, position, radius, allyTeamID, duration)
	local x, y, z
	local unitIDs
	if position then
		x, y, z = position.x, position.y, position.z
	else
		unitIDs = getMatchingUnits(unitName)
		x, y, z = getLivingCenter(unitIDs)
		if not x then
			return
		end
	end

	unrevealLocation(revealName)
	-- a variable can still name an alliance without a dummy team
	local dummyTeamID = dummyTeams[allyTeamID]
	if not dummyTeamID then
		return
	end
	local grantID = GG.Sight.Add(dummyTeamID, x, y, z, radius, duration)
	revealNames[revealName] = grantID
	if grantID and unitIDs then
		GG.Sight.Follow(grantID, function()
			return getLivingCenter(unitIDs)
		end)
	end
end

return {
	{
		type = "RevealLocation",
		parameters = {
			{ name = "revealName", required = true, type = ParameterTypes.RevealName },
			{ name = "unitName", required = false, type = ParameterTypes.UnitName },
			{ name = "position", required = false, type = ParameterTypes.Position },
			{ name = "radius", required = true, type = ParameterTypes.PositiveQuantity },
			{ name = "allianceName", required = true, type = ParameterTypes.AllianceName },
			{ name = "duration", required = false, type = ParameterTypes.PositiveQuantity }, -- default := until unrevealed
			requiresOneOf = { "unitName", "position" },
		},
		actionFunction = revealLocation,
	},
	{
		type = "UnrevealLocation",
		parameters = {
			{ name = "revealName", required = true, type = ParameterTypes.RevealName },
		},
		actionFunction = unrevealLocation,
	},
}
