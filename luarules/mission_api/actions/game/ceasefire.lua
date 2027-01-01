local ParameterTypes = GG["MissionAPI"].Modules.ParameterTypes.Types

local isUnitTargetCommand = {
	[CMD.ATTACK] = true,
	[CMD.FIGHT] = true,
	[CMD.MANUALFIRE] = true,
}

local function removeAttackOrders(allyTeamID, otherAllyTeamID)
	local unitOrders = {}
	local teamIDs = Spring.GetTeamList(allyTeamID) ---@as TeamID[]
	for _, teamID in ipairs(teamIDs) do
		local unitIDs = Spring.GetTeamUnits(teamID) ---@as UnitID[]
		for _, unitID in ipairs(unitIDs) do
			local tags ---@type integer[]?
			for index = 1, Spring.GetUnitCommandCount(unitID) do
				local commandID, _, commandTag, targetID, secondParameter = Spring.GetUnitCurrentCommand(unitID, index)
				if
					isUnitTargetCommand[commandID]
					and secondParameter == nil
					and Spring.GetUnitAllyTeam(targetID) == otherAllyTeamID
				then
					tags = tags or {}
					tags[#tags + 1] = commandTag
				end
			end
			if tags then
				unitOrders[unitID] = { { CMD.REMOVE, tags } }
			end
		end
	end
	if next(unitOrders) then
		GG["MissionAPI"].Modules.Orders.GiveUnitOrders(unitOrders)
	end
end

local function startCeasefire(allyTeamID, otherAllyTeamID, mutual)
	Spring.SetAlly(allyTeamID, otherAllyTeamID, true)
	removeAttackOrders(allyTeamID, otherAllyTeamID)
	if mutual ~= false then
		Spring.SetAlly(otherAllyTeamID, allyTeamID, true)
		removeAttackOrders(otherAllyTeamID, allyTeamID)
	end
	GG["CampaignAI"].UpdateCeasefires()
end

local function endCeasefire(allyTeamID, otherAllyTeamID, mutual)
	Spring.SetAlly(allyTeamID, otherAllyTeamID, false)
	if mutual ~= false then
		Spring.SetAlly(otherAllyTeamID, allyTeamID, false)
	end
	GG["CampaignAI"].UpdateCeasefires()
end

return {
	{
		type = "StartCeasefire",
		parameters = {
			{ name = "allianceName", required = true, type = ParameterTypes.AllianceName },
			{ name = "otherAllianceName", required = true, type = ParameterTypes.AllianceName },
			{ name = "mutual", required = false, type = ParameterTypes.Boolean },
		},
		actionFunction = startCeasefire,
	},
	{
		type = "EndCeasefire",
		parameters = {
			{ name = "allianceName", required = true, type = ParameterTypes.AllianceName },
			{ name = "otherAllianceName", required = true, type = ParameterTypes.AllianceName },
			{ name = "mutual", required = false, type = ParameterTypes.Boolean },
		},
		actionFunction = endCeasefire,
	},
}
