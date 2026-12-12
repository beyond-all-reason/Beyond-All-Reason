-- Loadout features with their own resources; each is checked at 12 s.

local conditionTypes = GG["MissionAPI"].ConditionDefinitions.Types
local actionTypes = GG["MissionAPI"].ActionDefinitions.Types

local function featureOf(name)
	for featureID in pairs(GG["MissionAPI"].trackedFeatureIDs[name] or {}) do
		if Spring.ValidFeatureID(featureID) then
			return featureID
		end
	end
end

local function check(name, passed, text)
	Spring.Echo(string.format("[Feature Stats Test] %s %s: %s", passed and "PASS" or "FAIL", name, text))
end

local function checkAll()
	local statRock = featureOf("statRock")
	if statRock then
		local _, maxMetal, _, maxEnergy, _, reclaimTime = Spring.GetFeatureResources(statRock)
		check(
			"statRock",
			maxMetal == 300 and maxEnergy == 50 and reclaimTime == 900,
			string.format("metal %s energy %s reclaimTime %s, expected 300 50 900", maxMetal, maxEnergy, reclaimTime)
		)
	else
		check("statRock", false, "missing")
	end

	local slowRock = featureOf("slowRock")
	if slowRock then
		local _, _, _, _, reclaimLeft = Spring.GetFeatureResources(slowRock)
		check(
			"slowRock",
			reclaimLeft < 1 and reclaimLeft > 0.9,
			string.format("reclaimLeft %s, expected just under 1 (its own long reclaim time)", reclaimLeft)
		)
	else
		check("slowRock", false, "gone, expected present (its own long reclaim time)")
	end

	check("plainRock", featureOf("plainRock") == nil, "expected gone (reclaimed by its def's time)")

	local late = featureOf("lateRock")
	if late then
		local _, maxMetal = Spring.GetFeatureResources(late)
		check("lateRock", maxMetal == 75, string.format("metal %s, expected 75", maxMetal))
	else
		check("lateRock", false, "missing")
	end
end

local triggers = {
	start = {
		type = conditionTypes.MissionStarted,
		actions = { "ordersCountdown", "checkCountdown" },
	},
	orders = {
		type = conditionTypes.CountdownFinished,
		parameters = { countdownID = "orders" },
		actions = { "orderSlowReclaim", "orderPlainReclaim", "createLateRock" },
	},
	check = {
		type = conditionTypes.CountdownFinished,
		parameters = { countdownID = "check" },
		actions = { "check" },
	},
}

local actions = {
	ordersCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = "orders", seconds = 1, displayed = false },
	},
	orderSlowReclaim = {
		type = actionTypes.IssueOrders,
		parameters = { unitName = "slowReclaimer", orders = { { CMD.RECLAIM, { featureName = "slowRock" } } } },
	},
	orderPlainReclaim = {
		type = actionTypes.IssueOrders,
		parameters = { unitName = "plainReclaimer", orders = { { CMD.RECLAIM, { featureName = "plainRock" } } } },
	},
	createLateRock = {
		type = actionTypes.CreateFeatures,
		parameters = {
			featureLoadout = {
				{
					featureDefName = "rocks30_def_01",
					position = { x = 4200, z = 3300 },
					featureName = "lateRock",
					metal = 75,
				},
			},
		},
	},
	checkCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = "check", seconds = 12, displayed = false },
	},
	check = { type = actionTypes.Custom, parameters = { ["function"] = checkAll } },
}

local featureLoadout = {
	{
		featureDefName = "rocks30_def_01",
		position = { x = 3000, z = 3000 },
		featureName = "statRock",
		metal = 300,
		energy = 50,
		reclaimTime = 900,
	},
	{
		featureDefName = "rocks30_def_01",
		position = { x = 3000, z = 3300 },
		featureName = "slowRock",
		reclaimTime = 100000,
	},
	{ featureDefName = "rocks30_def_01", position = { x = 3300, z = 3300 }, featureName = "plainRock" },
}

local unitLoadout = {
	{
		unitDefName = "armck",
		position = { x = 3000, z = 3400 },
		teamName = "player",
		unitName = "slowReclaimer",
	},
	{
		unitDefName = "armck",
		position = { x = 3300, z = 3400 },
		teamName = "player",
		unitName = "plainReclaimer",
	},
}

return {
	Triggers = triggers,
	Actions = actions,
	FeatureLoadout = featureLoadout,
	UnitLoadout = unitLoadout,
}
