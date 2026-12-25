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
local targetableCargo = require("common/configs/transportability").targetableTransportedUnits
local defCategories, unitCategories = {}, {}
local attackers = {} ---@type table<UnitDefID, table>
local buckets, mobile = {}, {}
local scanFrames = 0
local activeTag, misses = {}, {}

for i = 0, INTERVAL - 1 do
	buckets[i], mobile[i] = {}, {}
end

local function addWeapon(targets, slot, canManualFire)
	local weapon = WeaponDefs[slot.weaponDef]
	if not weapon or weapon.name == "noweapon" or weapon.isShield or weapon.interceptor ~= 0 then
		return
	end
	if canManualFire and weapon.manualFire then
		return
	end

	for category in pairs(slot.onlyTargets) do
		targets.surface[category] = true
		if weapon.type ~= "TorpedoLauncher" or weapon.subMissile then
			targets.dry[category] = true
		end
		if weapon.waterWeapon and weapon.type ~= "AircraftBomb" then
			targets.submerged[category] = true
		end
	end
end

for id, def in pairs(UnitDefs) do
	defCategories[id] = def.springCategories
	if #def.weapons > 0 and not def.canKamikaze and not def.isFactory then
		local targets = { dry = {}, surface = {}, submerged = {} }
		for _, slot in ipairs(def.weapons) do
			addWeapon(targets, slot, def.canManualFire)
		end
		attackers[id] = targets
	end
end

local function canTarget(targetID, targets, targetCategories)
	if not targetableCargo and Spring.GetUnitTransporter(targetID) then
		return false
	end
	local state = Spring.GetUnitPhysicalState(targetID)
	local allowed = targets.dry
	if bitAnd(state, UNDER_WATER) ~= 0 then
		allowed = targets.submerged
	elseif bitAnd(state, IN_WATER) ~= 0 then
		allowed = targets.surface
	end
	for category in pairs(allowed) do
		if targetCategories[category] then
			return true
		end
	end
	return false
end

local function invalidTarget(unitID, targetID, targets)
	local targetCategories = unitCategories[targetID]
	if not targetCategories or canTarget(targetID, targets, targetCategories) then
		return false
	end
	local los = Spring.GetUnitLosState(targetID, Spring.GetUnitAllyTeam(unitID), true)
	return los and los % 2 == 1
end

local function watch(unitID, unitDefID)
	buckets[unitID % INTERVAL][unitID] = attackers[unitDefID]
end

local function registerUnit(unitID, unitDefID)
	unitCategories[unitID] = defCategories[unitDefID]
	if UnitDefs[unitDefID].canMove then
		mobile[unitID % INTERVAL][unitID] = attackers[unitDefID]
	end
end

function gadget:UnitCreated(unitID, unitDefID)
	registerUnit(unitID, unitDefID)
end

function gadget:Initialize()
	gadgetHandler:RegisterAllowCommand(CMD_ATTACK)
	gadgetHandler:RegisterUnitCommand(CMD_ATTACK)
	gadgetHandler:RegisterUnitCommand(CMD.WAIT)
	for _, id in ipairs(Spring.GetAllUnits()) do
		local defID = Spring.GetUnitDefID(id)
		registerUnit(id, defID)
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
	unitCategories[unitID] = nil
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
