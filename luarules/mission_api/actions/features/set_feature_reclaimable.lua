local ParameterTypes = GG["MissionAPI"].Modules.ParameterTypes.Types

local function removeReclaimOrders(featureIDs)
	local offsetID = BAR.Utilities.FeatureBaseID
	local unitOrders = {}
	for _, unitID in ipairs(Spring.GetAllUnits()) do
		local tags = {} ---@type integer[]
		for index = 1, Spring.GetUnitCommandCount(unitID) do
			local commandID, _, commandTag, p1, p2, _, _, p5 = Spring.GetUnitCurrentCommand(unitID, index)
			local hasAreaParams = p1 ~= nil and p2 ~= nil and p5 == nil
			if commandID == CMD.RECLAIM and not hasAreaParams and featureIDs[p1 - offsetID] then
				tags[#tags + 1] = commandTag
			end
		end
		if tags[1] ~= nil then
			unitOrders[unitID] = { { CMD.REMOVE, tags } }
		end
	end
	if next(unitOrders) ~= nil then
		GG["MissionAPI"].Modules.Orders.GiveUnitOrders(unitOrders)
	end
end

local function setFeatureReclaimable(featureName, reclaimable)
	local tracking = GG["MissionAPI"].Modules.Tracking
	if tracking.IsFeatureNameUntracked(featureName) then
		return
	end

	local featureIDs = GG["MissionAPI"].trackedFeatureIDs[featureName]
	for featureID in pairs(featureIDs) do
		Spring.SetFeatureReclaimable(featureID, reclaimable)
	end

	if not reclaimable and next(featureIDs) ~= nil then
		removeReclaimOrders(featureIDs)
	end
end

return {
	{
		type = "SetFeatureReclaimable",
		parameters = {
			{ name = "featureName", required = true, type = ParameterTypes.FeatureName },
			{ name = "reclaimable", required = true, type = ParameterTypes.Boolean },
		},
		actionFunction = setFeatureReclaimable,
	},
}
