---@param building UnitDefID
local function checkBuild(building, dx, dz, assist)
	Test.clearMap()
	local team = Spring.GetLocalTeamID()
	local build = -building ---@as integer
	local x, y, z = Spring.Pos2BuildPos(building, 10392, Spring.GetGroundHeight(10392, 608), 608, 0)
	local first = assert(SyncedProxy.Spring.CreateUnit("armck", x - 110, y, z, 1, team))
	local helper = assert(SyncedProxy.Spring.CreateUnit("armck", x + 294, y, z, 3, team))

	-- Queue both orders before a nanoframe exists so the second order starts as a build.
	Spring.GiveOrderToUnit(helper, CMD.WAIT, {}, 0)
	Spring.GiveOrderToUnit(helper, build, { x + dx, y, z + dz, 0 }, CMD.OPT_SHIFT)
	Spring.GiveOrderToUnit(helper, CMD.MOVE, { x, y, z + 300 }, CMD.OPT_SHIFT)
	Spring.GiveOrderToUnit(first, build, { x, y, z, 0 }, 0)
	Test.waitUntil(function()
		return Spring.GetUnitIsBuilding(first) ~= nil
	end, 120)
	local target = assert(Spring.GetUnitIsBuilding(first))
	local _, _, moveTag = Spring.GetUnitCurrentCommand(helper, 3)
	assert(moveTag)
	SyncedProxy.Spring.SetUnitBuildSpeed(first, 0)
	local _, start = Spring.GetUnitIsBeingBuilt(target)
	Spring.GiveOrderToUnit(helper, CMD.WAIT, {}, 0)
	if not assist then
		Test.waitUntil(function()
			return Spring.GetUnitIsBuilding(helper) ~= nil
		end, 240)
		assert(Spring.GetUnitIsBuilding(helper) ~= target, "expected a separate building")
		return
	end

	Test.waitUntil(function()
		local _, progress = Spring.GetUnitIsBeingBuilt(target)
		return progress > start + 0.05
	end, 240)
	assertEqual(Spring.GetUnitIsBuilding(helper), target)
	assertEqual(select(3, Spring.GetUnitCurrentCommand(helper, 2)), moveTag)
end

local function test()
	checkBuild(UnitDefNames.armwin.id, 32, 0, true)
	checkBuild(UnitDefNames.armwin.id, 48, 0, false)
	-- The corners of two Armada solar collectors can legally overlap.
	checkBuild(UnitDefNames.armsolar.id, 64, 64, false)
end

return { test = test, cleanup = Test.clearMap }
