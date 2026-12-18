local ParameterTypes = GG["MissionAPI"].Modules.ParameterTypes.Types

local AI_DEFAULT_RETREAT = -1 -- each unit by its own type's setting
local AI_DEFAULT_GROUP_RANGE = -1 -- calculates based on units count in a squad

-- One unit, the one with the lowest ID, so every run picks the same.
local function getUnitID(unitName)
	local unitIDs = table.keys(GG["MissionAPI"].trackedUnitIDs[unitName] or {})
	table.sort(unitIDs)
	return unitIDs[1]
end

local function setSquadRetreatThreshold(squadName, threshold)
	local squadID, teamID, isAssembled = GG["MissionAPI"].Modules.Squads.Get(squadName)
	if squadID then
		GG["CampaignAI"].SetSquadRetreat(squadID, threshold or AI_DEFAULT_RETREAT, isAssembled, teamID)
	end
end

local function setSquadGatherPoint(squadName, position, gatherRange)
	local squadID, teamID, isAssembled = GG["MissionAPI"].Modules.Squads.Get(squadName)
	if not squadID then
		return
	end

	local x, z
	if position then
		x, z = position.x, position.z
	end
	GG["CampaignAI"].SetSquadGatherPoint(squadID, x, z, gatherRange, isAssembled, teamID)
end

local function setSquadTarget(squadName, unitName)
	local unitID = getUnitID(unitName)
	local squadID, teamID = GG["MissionAPI"].Modules.Squads.GetAssembled(squadName)
	if squadID and unitID then
		GG["CampaignAI"].SetSquadTarget(squadID, unitID, teamID)
	end
end

local function setSquadEscort(squadName, unitName)
	local unitID = getUnitID(unitName)
	local squadID, teamID = GG["MissionAPI"].Modules.Squads.GetAssembled(squadName)
	if not squadID or not unitID then
		return
	end

	if not Spring.AreTeamsAllied(Spring.GetUnitTeam(unitID), teamID) then
		local message = "[Mission API] Squad escorts only a unit of its team or an ally, not " .. unitName .. ": "
		Spring.Log("squad_settings.lua", LOG.WARNING, message .. squadName)
		return
	end

	GG["CampaignAI"].SetSquadEscort(squadID, unitID, teamID)
end

local function setSquadRoute(squadName, positions)
	local squadID, teamID = GG["MissionAPI"].Modules.Squads.GetAssembled(squadName)
	if not squadID then
		return
	end

	local flatPositions = {}
	for i = 1, #positions do
		local pos = positions[i]
		table.insert(flatPositions, pos.x)
		table.insert(flatPositions, pos.z)
	end

	GG["CampaignAI"].SetSquadRoute(squadID, flatPositions, teamID)
end

local function setSquadPatrol(squadName, positions)
	local squadID, teamID = GG["MissionAPI"].Modules.Squads.GetAssembled(squadName)
	if not squadID then
		return
	end

	local flatPositions = {}
	for i = 1, #positions do
		local pos = positions[i]
		table.insert(flatPositions, pos.x)
		table.insert(flatPositions, pos.z)
	end

	GG["CampaignAI"].SetSquadPatrol(squadID, flatPositions, teamID)
end

local function setSquadRegatherDelay(squadName, seconds, variance)
	local squadID, teamID = GG["MissionAPI"].Modules.Squads.Get(squadName)
	if squadID then
		GG["CampaignAI"].SetSquadRegatherDelay(squadID, seconds, variance or 0, teamID)
	end
end

local function setSquadGroupRange(squadName, range)
	local squadID, teamID = GG["MissionAPI"].Modules.Squads.GetAssembled(squadName)
	if squadID then
		GG["CampaignAI"].SetSquadGroupRange(squadID, range or AI_DEFAULT_GROUP_RANGE, teamID)
	end
end

local function enableSquadSameSpeed(squadName)
	local squadID, teamID = GG["MissionAPI"].Modules.Squads.GetAssembled(squadName)
	if squadID then
		GG["CampaignAI"].SetSquadSameSpeed(squadID, true, teamID)
	end
end

local function disableSquadSameSpeed(squadName)
	local squadID, teamID = GG["MissionAPI"].Modules.Squads.GetAssembled(squadName)
	if squadID then
		GG["CampaignAI"].SetSquadSameSpeed(squadID, false, teamID)
	end
end

return {
	{
		type = "SetSquadRetreatThreshold",
		parameters = {
			{ name = "squadName", required = true, type = ParameterTypes.SquadName },
			{ name = "threshold", required = false, type = ParameterTypes.Fraction }, -- of a unit's health; 0 never retreats
		},
		actionFunction = setSquadRetreatThreshold,
	},
	{
		type = "SetSquadGatherPoint",
		parameters = {
			{ name = "squadName", required = true, type = ParameterTypes.SquadName },
			{ name = "position", required = false, type = ParameterTypes.Position },
			{ name = "gatherRange", required = false, type = ParameterTypes.Quantity }, -- elmos
			requiresOneOf = { "position", "gatherRange" },
		},
		actionFunction = setSquadGatherPoint,
	},
	{
		type = "SetSquadTarget",
		parameters = {
			{ name = "squadName", required = true, type = ParameterTypes.SquadName },
			{ name = "unitName", required = true, type = ParameterTypes.UnitName },
		},
		actionFunction = setSquadTarget,
	},
	{
		type = "SetSquadEscort",
		parameters = {
			{ name = "squadName", required = true, type = ParameterTypes.SquadName },
			{ name = "unitName", required = true, type = ParameterTypes.UnitName },
		},
		actionFunction = setSquadEscort,
	},
	{
		type = "SetSquadRoute",
		parameters = {
			{ name = "squadName", required = true, type = ParameterTypes.SquadName },
			{ name = "positions", required = true, type = ParameterTypes.Positions },
		},
		actionFunction = setSquadRoute,
	},
	{
		type = "SetSquadPatrol",
		parameters = {
			{ name = "squadName", required = true, type = ParameterTypes.SquadName },
			{ name = "positions", required = true, type = ParameterTypes.Positions },
		},
		actionFunction = setSquadPatrol,
	},
	{
		type = "SetSquadRegatherDelay",
		parameters = {
			{ name = "squadName", required = true, type = ParameterTypes.SquadName },
			{ name = "seconds", required = true, type = ParameterTypes.Quantity },
			{ name = "variance", required = false, type = ParameterTypes.Quantity }, -- seconds either way
		},
		actionFunction = setSquadRegatherDelay,
	},
	{
		type = "SetSquadGroupRange",
		parameters = {
			{ name = "squadName", required = true, type = ParameterTypes.SquadName },
			{ name = "range", required = false, type = ParameterTypes.Fraction },
		},
		actionFunction = setSquadGroupRange,
	},
	{
		type = "EnableSquadSameSpeed",
		parameters = {
			{ name = "squadName", required = true, type = ParameterTypes.SquadName },
		},
		actionFunction = enableSquadSameSpeed,
	},
	{
		type = "DisableSquadSameSpeed",
		parameters = {
			{ name = "squadName", required = true, type = ParameterTypes.SquadName },
		},
		actionFunction = disableSquadSameSpeed,
	},
}
