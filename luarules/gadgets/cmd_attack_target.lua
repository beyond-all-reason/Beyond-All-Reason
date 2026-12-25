local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Attack target validation",
		desc = "Release targets that no weapon can attack",
		layer = 0,
		enabled = true,
	}
end

if not gadgetHandler:IsSyncedCode() then
	return
end

local CMD_ATTACK, INTERNAL = CMD.ATTACK, CMD.OPT_INTERNAL
local IN_WATER, UNDER_WATER = 2, 4
local INTERVAL, LOST_CHECKS = 15, 4
local bitAnd = math.bit_and
local getCommand = Spring.GetUnitCurrentCommand
local testTarget = Spring.GetUnitWeaponTestTarget
local getState = Spring.GetUnitPhysicalState
---@class (private) AttackWeapons
---@field count integer
---@field subMissile boolean?

local attackers = {} ---@type table<UnitDefID, AttackWeapons>
local buckets, mobile = {}, {}
local scanFrames = 0
local activeTag, misses = {}, {}

for i = 0, INTERVAL - 1 do
	buckets[i], mobile[i] = {}, {}
end

for id, def in pairs(UnitDefs) do
	local count = #def.weapons
	if count > 0 and not def.canKamikaze and not def.isFactory then
		local info = { count = count } ---@type AttackWeapons
		attackers[id] = info
		for i = 1, count do
			local weapon = WeaponDefs[def.weapons[i].weaponDef]
			info.subMissile = info.subMissile or (weapon and weapon.subMissile)
		end
	end
end

local function invalidTarget(unitID, targetID, info)
	for i = 1, info.count do
		if testTarget(unitID, i, targetID) then
			return false
		end
	end
	local los = Spring.GetUnitLosState(targetID, Spring.GetUnitAllyTeam(unitID), true)
	if not los or los % 2 == 0 then
		return false
	end
	if Spring.GetUnitTransporter(targetID) then
		return true
	end
	-- A submerged attacker may need to surface before it can fire.
	return not info.subMissile
		and not (
			bitAnd(getState(unitID), UNDER_WATER) ~= 0
			and bitAnd(getState(targetID), IN_WATER + UNDER_WATER) == IN_WATER
		)
end

local function watch(unitID, unitDefID)
	buckets[unitID % INTERVAL][unitID] = attackers[unitDefID]
end

local function registerMobile(unitID, unitDefID)
	if UnitDefs[unitDefID].canMove then
		mobile[unitID % INTERVAL][unitID] = attackers[unitDefID]
	end
end

function gadget:UnitCreated(unitID, unitDefID)
	registerMobile(unitID, unitDefID)
end

function gadget:Initialize()
	gadgetHandler:RegisterAllowCommand(CMD_ATTACK)
	gadgetHandler:RegisterUnitCommand(CMD_ATTACK)
	gadgetHandler:RegisterUnitCommand(CMD.WAIT)
	for _, id in ipairs(Spring.GetAllUnits()) do
		local defID = Spring.GetUnitDefID(id)
		registerMobile(id, defID)
		watch(id, defID)
	end
end

function gadget:UnitCommand(unitID, unitDefID)
	watch(unitID, unitDefID)
end

function gadget:UnitCmdDone(unitID, unitDefID)
	watch(unitID, unitDefID)
end

function gadget:AllowCommand(unitID, unitDefID, teamID, cmdID, params, options, tag, playerID, synced, lua, fromInsert)
	local info = attackers[unitDefID]
	if info and #params == 1 and not options.shift and not fromInsert then
		return not invalidTarget(unitID, params[1], info)
	end
	return true
end

-- Recoil can insert attacks without UnitCommand. Check mobile queues once per transition.
local function scanMobile()
	scanFrames = INTERVAL
end

gadget.UnitLoaded = scanMobile
gadget.UnitUnloaded = scanMobile
gadget.UnitEnteredWater = scanMobile
gadget.UnitLeftWater = scanMobile
gadget.UnitEnteredUnderwater = scanMobile
gadget.UnitLeftUnderwater = scanMobile

function gadget:UnitDestroyed(unitID)
	buckets[unitID % INTERVAL][unitID] = nil
	mobile[unitID % INTERVAL][unitID] = nil
	activeTag[unitID], misses[unitID] = nil, nil
end

local function shouldFinish(unitID, info, target, tag, options)
	if not invalidTarget(unitID, target, info) then
		activeTag[unitID], misses[unitID] = tag, nil
		return false
	end
	if bitAnd(options, INTERNAL) ~= 0 then
		return true
	end
	if activeTag[unitID] ~= tag then
		if bitAnd(options, CMD.OPT_SHIFT) ~= 0 then
			return true
		end
		activeTag[unitID], misses[unitID] = tag, 0
	end
	misses[unitID] = (misses[unitID] or 0) + 1
	return misses[unitID] >= LOST_CHECKS
end

function gadget:GameFrame(frame)
	local index = frame % INTERVAL
	local bucket = buckets[index]
	if scanFrames > 0 then
		scanFrames = scanFrames - 1
		for unitID, info in pairs(mobile[index]) do
			if not bucket[unitID] and getCommand(unitID) == CMD_ATTACK then
				bucket[unitID] = info
			end
		end
	end
	for unitID, info in pairs(bucket) do
		local cmd, options, tag, target, second = getCommand(unitID)
		if cmd == CMD_ATTACK and target and not second then
			if shouldFinish(unitID, info, target, tag, options) then
				activeTag[unitID], misses[unitID] = nil, nil
				Spring.ClearUnitGoal(unitID)
				Spring.UnitFinishCommand(unitID)
			end
		else
			bucket[unitID] = nil
			activeTag[unitID], misses[unitID] = nil, nil
		end
	end
end
