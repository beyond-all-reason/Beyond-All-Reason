local ParameterTypes = GG["MissionAPI"].Modules.ParameterTypes.Types

local isUnitTargetCommand = {
	[CMD.ATTACK] = true,
	[CMD.FIGHT] = true,
	[CMD.MANUALFIRE] = true,
}

local function removeAttackOrders(allyTeamID, otherAllyTeamID)
	local unitOrders = {}
	for _, teamID in ipairs(Spring.GetTeamList(allyTeamID)) do
		for _, unitID in ipairs(Spring.GetTeamUnits(teamID)) do
			local tags ---@type integer[]?
			for _, command in ipairs(Spring.GetUnitCommands(unitID, -1)) do
				local params = command.params
				if
					isUnitTargetCommand[command.id]
					and #params == 1
					and Spring.GetUnitAllyTeam(params[1]) == otherAllyTeamID
				then
					tags = tags or {}
					tags[#tags + 1] = command.tag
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

local function makeCeasefire(allyTeamID, otherAllyTeamID, mutual)
	Spring.SetAlly(allyTeamID, otherAllyTeamID, true)
	removeAttackOrders(allyTeamID, otherAllyTeamID)
	if mutual ~= false then
		Spring.SetAlly(otherAllyTeamID, allyTeamID, true)
		removeAttackOrders(otherAllyTeamID, allyTeamID)
	end
end

local function breakCeasefire(allyTeamID, otherAllyTeamID, mutual)
	Spring.SetAlly(allyTeamID, otherAllyTeamID, false)
	if mutual ~= false then
		Spring.SetAlly(otherAllyTeamID, allyTeamID, false)
	end
end

return {
	{
		type = "MakeCeasefire",
		parameters = {
			{ name = "allianceName", required = true, type = ParameterTypes.AllianceName },
			{ name = "otherAllianceName", required = true, type = ParameterTypes.AllianceName },
			{ name = "mutual", required = false, type = ParameterTypes.Boolean },
		},
		actionFunction = makeCeasefire,
	},
	{
		type = "BreakCeasefire",
		parameters = {
			{ name = "allianceName", required = true, type = ParameterTypes.AllianceName },
			{ name = "otherAllianceName", required = true, type = ParameterTypes.AllianceName },
			{ name = "mutual", required = false, type = ParameterTypes.Boolean },
		},
		actionFunction = breakCeasefire,
	},
}
