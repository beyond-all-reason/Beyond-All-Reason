-- Use real build orders without relying on the Area Mex widget's choice of placement.
local function findSite()
	for _, spot in ipairs(WG.resource_spot_finder.metalSpotsList) do
		local positions = WG.resource_spot_finder.GetBuildingPositions(spot, UnitDefNames.armmex.id, 0, true)
		for _, a in ipairs(positions) do
			if a.y > 5 and a.z > 400 and a.x > 400 then
				for _, b in ipairs(positions) do
					if b.x == a.x + 80 and b.z == a.z and Spring.GetGroundHeight(b.x, b.z + 80) > 0 then
						return a, b
					end
				end
			end
		end
	end
	error("Expected two non-overlapping land mex positions on one metal spot")
end

local function create(name, x, z)
	return assert(SyncedProxy.Spring.CreateUnit(name, x, Spring.GetGroundHeight(x, z), z, 0, Spring.GetLocalTeamID()))
end

local function checkQueue(a, b, upgrade)
	Test.clearMap()
	local builder = create(upgrade and "armack" or "armck", a.x, a.z + 96)
	local build = -(upgrade and UnitDefNames.armmoho.id or UnitDefNames.armmex.id)
	---@cast build integer
	Spring.GiveOrderToUnit(builder, CMD.WAIT, {}, 0)
	Spring.GiveOrderToUnit(builder, build, { a.x, a.y, a.z, 1 }, CMD.OPT_SHIFT)
	Spring.GiveOrderToUnit(builder, CMD.MOVE, { a.x, a.y, a.z + 160 }, CMD.OPT_SHIFT)
	Test.waitUntil(function()
		return Spring.GetUnitCommandCount(builder) == 3
	end, 30)
	local _, _, waitTag = Spring.GetUnitCurrentCommand(builder)
	local _, _, moveTag = Spring.GetUnitCurrentCommand(builder, 3)
	local _, options, _, originalX = Spring.GetUnitCurrentCommand(builder, 2)
	assertEqual(originalX, a.x)
	local mex
	if upgrade then
		mex = create("armmex", b.x, b.z)
	else
		local first = create("armck", b.x + 96, b.z)
		Spring.GiveOrderToUnit(first, build, { b.x, b.y, b.z, 0 }, 0)
		Test.waitUntil(function()
			return Spring.GetUnitIsBuilding(first) ~= nil
		end, 120)
		mex = assert(Spring.GetUnitIsBuilding(first))
	end
	Test.waitFrames(3)
	assertEqual(Spring.GetUnitIsBeingBuilt(mex), not upgrade)
	local id, flags, _, x, _, z, facing = Spring.GetUnitCurrentCommand(builder, 2)
	assertEqual(select(3, Spring.GetUnitCurrentCommand(builder)), waitTag)
	assertEqual(select(3, Spring.GetUnitCurrentCommand(builder, 3)), moveTag)
	assertEqual(id, build)
	assertEqual(flags, options)
	assertEqual(x, b.x, "expected the queued build to follow the allied mex")
	assertEqual(z, b.z)
	assertEqual(facing, 1)
	if not upgrade then
		Spring.GiveOrderToUnit(builder, CMD.WAIT, {}, 0)
		Test.waitUntil(function()
			return Spring.GetUnitIsBuilding(builder) == mex
		end, 120)
	end
end

local function createWreck(name, x, z)
	local unit = create(name, x, z)
	local wreck = assert(SyncedProxy.Spring.CreateUnitWreck(unit, 1, false))
	SyncedProxy.Spring.DestroyUnit(unit, false, true)
	Test.waitFrames(2)
	assertEqual(Spring.GetFeatureResurrect(wreck), name)
	return wreck
end

local function checkResurrection(a, b)
	Test.clearMap()
	local rez = create("armrectr", b.x, b.z + 80)
	local wreck = createWreck("armmex", b.x, b.z)
	local mex = create("armmex", a.x, a.z)
	Spring.GiveOrderToUnit(rez, CMD.RESURRECT, { Game.maxUnits + wreck }, 0)
	Test.waitFrames(8)
	assertEqual(Spring.GetUnitCommandCount(rez), 0, "direct resurrection should be denied")
	Spring.GiveOrderToUnit(rez, CMD.RESURRECT, { b.x, b.y, b.z, 96 }, 0)
	Test.waitFrames(90)
	assertEqual(Spring.GetUnitCommandCount(rez), 0, "area resurrection should skip the occupied spot")
	assertEqual(Spring.GetFeatureResurrect(wreck), "armmex")
	-- The closest target is blocked, but the same area also contains a valid wreck.
	local otherWreck = createWreck("armck", b.x + 112, b.z)
	Spring.GiveOrderToUnit(rez, CMD.RESURRECT, { b.x, b.y, b.z, 160 }, 0)
	Test.waitUntil(function()
		local id, _, _, target = Spring.GetUnitCurrentCommand(rez)
		return id == CMD.RESURRECT and target == Game.maxUnits + otherWreck
	end, 120)
	Spring.GiveOrderToUnit(rez, CMD.STOP, {}, 0)
	SyncedProxy.Spring.DestroyUnit(mex, false, true)
	Test.waitFrames(3)
	Spring.GiveOrderToUnit(rez, CMD.RESURRECT, { Game.maxUnits + wreck }, 0)
	Test.waitFrames(5)
	assertEqual(Spring.GetUnitCurrentCommand(rez), CMD.RESURRECT, "the wreck should be usable again on a free spot")
end

local function test()
	local a, b = findSite()
	checkQueue(a, b, false)
	checkQueue(a, b, true)
	checkResurrection(a, b)
end

return { setup = Test.clearMap, test = test, cleanup = Test.clearMap }
