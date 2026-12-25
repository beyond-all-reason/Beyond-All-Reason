local function createScenario()
	local sub = assert(Spring.CreateUnit("corsub", 6095, -45, 2081, 0, 0))
	local aa = assert(Spring.CreateUnit("corarch", 6200, 0, 2020, 0, 0))
	local cruiser = assert(Spring.CreateUnit("armcrus", 6070, 0, 1750, 0, 0))
	local plane = assert(Spring.CreateUnit("armsb", 6336, 0, 1792, 0, 1))
	Spring.MoveCtrl.Enable(plane)
	Spring.SetUnitMaxHealth(plane, 100000)
	Spring.SetUnitHealth(plane, 100000)
	return sub, aa, cruiser, plane
end

local function setHeight(plane, height)
	SyncedRun(function(locals)
		Spring.MoveCtrl.SetPosition(locals.plane, 6336, locals.height, 1792)
	end)
	Test.waitFrames(65)
end

local function attack(unit, plane)
	Spring.GiveOrderToUnit(unit, CMD.ATTACK, { plane }, 0)
	Spring.GiveOrderToUnit(unit, CMD.MOVE, { 5500, 0, 2400 }, CMD.OPT_SHIFT)
	Test.waitUntil(function()
		return Spring.GetUnitCommandCount(unit) == 2
	end, 30)
	local cmd, _, _, target = Spring.GetUnitCurrentCommand(unit)
	assert(cmd == CMD.ATTACK and target == plane, "expected a valid attack")
	local _, _, moveTag = Spring.GetUnitCurrentCommand(unit, 2)
	return moveTag
end

local function checkMove(unit, tag)
	local cmd, _, current = Spring.GetUnitCurrentCommand(unit)
	assert(cmd == CMD.MOVE and current == tag, "queued move should be active")
end

local function checkQueuedAttack(sub, moveTag, plane)
	Spring.GiveOrderToUnit(sub, CMD.ATTACK, { plane }, CMD.OPT_SHIFT)
	Spring.GiveOrderToUnit(sub, CMD.ATTACK, { 6200, 0, 2100 }, CMD.OPT_SHIFT)
	Test.waitUntil(function()
		return Spring.GetUnitCommandCount(sub) == 3
	end, 30)
	Spring.GiveOrderToUnit(sub, CMD.REMOVE, { moveTag }, 0)
	Test.waitUntil(function()
		local id, _, _, x, _, z = Spring.GetUnitCurrentCommand(sub)
		return id == CMD.ATTACK and x == 6200 and z == 2100
	end, 40)
end

local function test()
	Test.clearMap()
	local sub, aa, cruiser, plane = SyncedRun(createScenario)
	setHeight(plane, 0)
	local subMove = attack(sub, plane)
	local aaMove = attack(aa, plane)
	attack(cruiser, plane)
	Test.waitFrames(20)

	setHeight(plane, 140)
	assert(not Spring.GetUnitWeaponTestTarget(sub, 1, plane))
	assert(Spring.GetUnitWeaponTestTarget(cruiser, 2, plane))
	checkMove(sub, subMove)
	assert(Spring.GetUnitCurrentCommand(aa) == CMD.ATTACK)
	Spring.GiveOrderToUnit(sub, CMD.ATTACK, { plane }, CMD.OPT_RIGHT)
	Test.waitFrames(20)
	checkMove(sub, subMove)
	checkQueuedAttack(sub, subMove, plane)

	setHeight(plane, 0)
	assert(Spring.GetUnitCurrentCommand(aa) == CMD.ATTACK)
	attack(sub, plane)
	setHeight(plane, -52)
	assert(not Spring.GetUnitWeaponTestTarget(aa, 1, plane))
	assert(Spring.GetUnitWeaponTestTarget(cruiser, 3, plane))
	checkMove(aa, aaMove)
	assert(Spring.GetUnitCurrentCommand(sub) == CMD.ATTACK)
	assert(Spring.GetUnitCurrentCommand(cruiser) == CMD.ATTACK, "cruiser can switch to torpedoes")
	Spring.GiveOrderToUnit(aa, CMD.ATTACK, { plane }, CMD.OPT_RIGHT)
	Test.waitFrames(20)
	checkMove(aa, aaMove)
end

return { test = test, cleanup = Test.clearMap }
