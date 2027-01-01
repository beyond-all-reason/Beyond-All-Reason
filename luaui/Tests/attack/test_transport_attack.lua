local function createScenario()
	local manual = assert(Spring.CreateUnit("corraid", 7270, 0, 2040, 0, 0))
	local internal = assert(Spring.CreateUnit("corraid", 7270, 0, 2110, 0, 0))
	local auto = assert(Spring.CreateUnit("corraid", 7150, 0, 2050, 0, 0))
	local cargo = assert(Spring.CreateUnit("armpw", 7050, 0, 2050, 0, 1))
	local transport = assert(Spring.CreateUnit("armatlas", 7050, 140, 2050, 0, 1))
	Spring.MoveCtrl.Enable(transport)
	Spring.MoveCtrl.SetPosition(transport, 7050, 140, 2050)
	Spring.SetUnitMaxHealth(cargo, 100000)
	Spring.SetUnitHealth(cargo, 100000)
	Spring.GiveOrderToUnitArray({ manual, internal, cargo, auto }, CMD.FIRE_STATE, { 0 }, 0)
	return manual, internal, cargo, transport, auto
end

local function load(transport, cargo)
	SyncedRun(function(locals)
		Spring.UnitAttach(locals.transport, locals.cargo, 1)
	end)
	Test.waitFrames(32)
	assert(Spring.GetUnitTransporter(cargo) == transport)
end

local function test()
	Test.clearMap()
	local manual, internal, cargo, transport, auto = SyncedRun(createScenario)
	Test.waitFrames(30)
	Spring.GiveOrderToUnit(auto, CMD.FIRE_STATE, { 2 }, 0)
	Test.waitUntil(function()
		local cmd, _, _, target = Spring.GetUnitCurrentCommand(auto)
		return cmd == CMD.ATTACK and target == cargo
	end, 60)
	SyncedRun(function(locals)
		Spring.GiveOrderToUnit(locals.manual, CMD.ATTACK, { locals.cargo }, CMD.OPT_RIGHT)
		Spring.GiveOrderToUnit(locals.manual, CMD.MOVE, { 7700, 0, 2100 }, CMD.OPT_SHIFT)
		Spring.GiveOrderToUnit(locals.internal, CMD.ATTACK, { locals.cargo }, CMD.OPT_INTERNAL)
	end)
	Test.waitFrames(25)
	local cmd, _, tag = Spring.GetUnitCurrentCommand(manual)
	local _, _, moveTag = Spring.GetUnitCurrentCommand(manual, 2)
	assert(cmd == CMD.ATTACK and Spring.GetUnitCurrentCommand(internal) == CMD.ATTACK)
	load(transport, cargo)
	local targetable = Spring.GetUnitWeaponTestTarget(manual, 1, cargo)
	assert(
		(Spring.GetUnitCurrentCommand(internal) == CMD.ATTACK) == targetable,
		"internal order should follow weapon eligibility"
	)
	local autoCmd, _, _, autoTarget = Spring.GetUnitCurrentCommand(auto)
	assert((autoCmd == CMD.ATTACK and autoTarget == cargo) == targetable, "automatic attack should follow eligibility")
	local _, _, briefTag = Spring.GetUnitCurrentCommand(manual)
	assert(briefTag == tag, "brief transport should preserve manual focus")
	SyncedRun(function(locals)
		Spring.UnitDetach(locals.cargo)
	end)
	Test.waitFrames(30)
	assert(Spring.GetUnitWeaponTestTarget(manual, 1, cargo))
	load(transport, cargo)
	local _, _, secondTag = Spring.GetUnitCurrentCommand(manual)
	assert(secondTag == tag, "unloading should reset the grace period")
	Test.waitFrames(50)
	local nextCmd, _, nextTag = Spring.GetUnitCurrentCommand(manual)
	if targetable then
		assert(nextCmd == CMD.ATTACK and nextTag == tag, "targetable cargo should retain focus")
	else
		assert(nextCmd == CMD.MOVE and nextTag == moveTag, "unreachable cargo should release the queue")
		Spring.GiveOrderToUnit(manual, CMD.ATTACK, { cargo }, CMD.OPT_RIGHT)
		Test.waitFrames(20)
		local _, _, finalTag = Spring.GetUnitCurrentCommand(manual)
		assert(finalTag == moveTag, "invalid click should preserve the move")
	end
end

return { test = test, cleanup = Test.clearMap }
