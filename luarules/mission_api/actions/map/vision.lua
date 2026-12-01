local ParameterTypes = GG["MissionAPI"].Modules.ParameterTypes.Types

local function removeVision(visionName)
	local visionGrants = GG["MissionAPI"].visionGrants
	local grantID = visionGrants[visionName]
	if grantID then
		visionGrants[visionName] = nil
		GG.Sight.Remove(grantID)
	end
end

local function grantVision(visionName, position, radius, allyTeamID, duration)
	removeVision(visionName)
	-- validation checks for the dummy team, but a variable may name another alliance later
	local dummyTeamID = GG["MissionAPI"].DummyTeams[allyTeamID]
	local grantID = dummyTeamID
		and GG.Sight
		and GG.Sight.Add(dummyTeamID, position.x, position.y, position.z, radius, duration)
	if not grantID then
		local message = "[Mission API] The alliance's dummy team is missing, dead or at its unit limit, no sight for "
		Spring.Log("vision.lua", LOG.WARNING, message .. visionName)
	end
	GG["MissionAPI"].visionGrants[visionName] = grantID
end

return {
	{
		type = "GrantVision",
		parameters = {
			{ name = "visionName", required = true, type = ParameterTypes.String },
			{ name = "position", required = true, type = ParameterTypes.Position },
			{ name = "radius", required = true, type = ParameterTypes.Quantity },
			{ name = "allianceName", required = true, type = ParameterTypes.AllianceName },
			{ name = "duration", required = false, type = ParameterTypes.Quantity }, -- default := until removed
		},
		actionFunction = grantVision,
	},
	{
		type = "RemoveVision",
		parameters = {
			{ name = "visionName", required = true, type = ParameterTypes.String },
		},
		actionFunction = removeVision,
	},
}
