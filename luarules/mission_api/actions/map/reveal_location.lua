local ParameterTypes = GG["MissionAPI"].Modules.ParameterTypes.Types

local revealNames = GG["MissionAPI"].revealNames
local dummyTeams = GG["MissionAPI"].DummyTeams
local addSight, removeSight = GG.Sight.Add, GG.Sight.Remove

local function unrevealLocation(revealName)
	local grantID = revealNames[revealName]
	if grantID then
		revealNames[revealName] = nil
		removeSight(grantID)
	end
end

local function revealLocation(revealName, position, radius, allyTeamID, duration)
	unrevealLocation(revealName)
	-- a variable can still name an alliance without a dummy team
	local dummyTeamID = dummyTeams[allyTeamID]
	if dummyTeamID then
		revealNames[revealName] = addSight(dummyTeamID, position.x, position.y, position.z, radius, duration)
	end
end

return {
	{
		type = "RevealLocation",
		parameters = {
			{ name = "revealName", required = true, type = ParameterTypes.RevealName },
			{ name = "position", required = true, type = ParameterTypes.Position },
			{ name = "radius", required = true, type = ParameterTypes.PositiveQuantity },
			{ name = "allianceName", required = true, type = ParameterTypes.AllianceName },
			{ name = "duration", required = false, type = ParameterTypes.PositiveQuantity }, -- default := until unrevealed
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
