local ParameterTypes = GG["MissionAPI"].Modules.ParameterTypes.Types

local function spawnSquad(squadName, teamID, position, composition, orientation, unitName)
	local squads = GG["MissionAPI"].Modules.Squads
	local squadID = squads.Define(squadName, teamID)
	if not squadID then
		return
	end

	local spawnUnitGroup = GG["MissionAPI"].Modules.Loadout.SpawnUnitGroup
	local unitIDs = spawnUnitGroup(composition, position, teamID, orientation, unitName)
	if #unitIDs == 0 then
		squads.Cancel(squadName)
		return
	end

	GG["CampaignAI"].AssembleSquad(squadID, unitIDs, teamID)
	-- The AI assembles the squad as it reads the message, so a task can follow in the same trigger.
	squads.Assemble(teamID, squadID)
end

return {
	{
		type = "SpawnSquad",
		parameters = {
			{ name = "squadName", required = true, type = ParameterTypes.SquadName },
			{ name = "teamName", required = true, type = ParameterTypes.AiTeamName },
			{ name = "position", required = true, type = ParameterTypes.Position },
			{ name = "composition", required = true, type = ParameterTypes.UnitDefCounts },
			{ name = "orientation", required = false, type = ParameterTypes.FacingOrDirection },
			{ name = "unitName", required = false, type = ParameterTypes.UnitName },
		},
		actionFunction = spawnSquad,
	},
}
