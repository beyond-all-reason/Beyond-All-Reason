local function createScenario()
	local tank = assert(Spring.CreateUnit("corraid", 7270, 0, 1800, 0, 0))
	local sub = assert(Spring.CreateUnit("corsub", 6100, -45, 1800, 0, 0))
	local amphib = assert(Spring.CreateUnit("armcroc", 7050, 0, 1800, 0, 1))
	Spring.MoveCtrl.Enable(amphib)
	Spring.SetUnitMaxHealth(amphib, 100000)
	Spring.SetUnitHealth(amphib, 100000)
	Spring.GiveOrderToUnit(amphib, CMD.FIRE_STATE, { 0 }, 0)
	return tank, sub, amphib
end

local function moveTo(unit, x)
	SyncedRun(function(locals)
		Spring.MoveCtrl.SetPosition(locals.unit, locals.x, Spring.GetGroundHeight(locals.x, 1800), 1800)
	end)
	Test.waitFrames(65)
end

local function attack(unit, target)
	Spring.GiveOrderToUnit(unit, CMD.ATTACK, { target }, 0)
	Test.waitFrames(20)
	local cmd, _, tag, id = Spring.GetUnitCurrentCommand(unit)
	assert(cmd == CMD.ATTACK and id == target, "attack should be active")
	return tag
end

local function test()
	Test.clearMap()
	local tank, sub, amphib = SyncedRun(createScenario)
	moveTo(amphib, 7050)
	attack(tank, amphib)
	moveTo(amphib, 6336)
	assert(not Spring.GetUnitWeaponTestTarget(tank, 1, amphib))
	assert(Spring.GetUnitCurrentCommand(tank) ~= CMD.ATTACK, "tank should release submerged target")
	attack(sub, amphib)
	moveTo(amphib, 7050)
	assert(not Spring.GetUnitWeaponTestTarget(sub, 1, amphib))
	assert(Spring.GetUnitCurrentCommand(sub) ~= CMD.ATTACK, "sub should release target on land")
end

return { test = test, cleanup = Test.clearMap }
