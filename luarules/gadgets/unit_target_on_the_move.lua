local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Target on the move",
		desc = "Adds a command to set a priority attack target",
		author = "Google Frog, adapted by BrainDamage, added priority to Dgun by doo",
		date = "06/05/2013",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

local CMD_UNIT_SET_TARGET_NO_GROUND = GameCMD.UNIT_SET_TARGET_NO_GROUND
local CMD_UNIT_SET_TARGET = GameCMD.UNIT_SET_TARGET
local CMD_UNIT_CANCEL_TARGET = GameCMD.UNIT_CANCEL_TARGET
local CMD_UNIT_SET_TARGET_RECTANGLE = GameCMD.UNIT_SET_TARGET_RECTANGLE

if gadgetHandler:IsSyncedCode() then
	local ghostRules = VFS.Include("luarules/configs/ghost_targeting.lua")
	local deleteMaxDistance = 30
	local targetListLengthMax = 128
	local unseenGraceTime = 1.5

	local spInsertUnitCmdDesc = Spring.InsertUnitCmdDesc
	local spGetUnitAllyTeam = Spring.GetUnitAllyTeam
	local spSetUnitTarget = Spring.SetUnitTarget
	local spValidUnitID = Spring.ValidUnitID
	local spGetUnitDefID = Spring.GetUnitDefID
	local spGetUnitIsDead = Spring.GetUnitIsDead
	local crashing = table.ensureTable(GG, "Crashing")
	local spGetUnitLosState = Spring.GetUnitLosState
	local spGetUnitTeam = Spring.GetUnitTeam
	local spAreTeamsAllied = Spring.AreTeamsAllied
	local spGetUnitsInRectangle = Spring.GetUnitsInRectangle
	local spGetUnitsInCylinder = Spring.GetUnitsInCylinder
	local spGetUnitCurrentCommand = Spring.GetUnitCurrentCommand
	local spUnitFinishCommand = Spring.UnitFinishCommand
	local spGetUnitWeaponTarget = Spring.GetUnitWeaponTarget
	local spGetUnitWeaponTryTarget = Spring.GetUnitWeaponTryTarget
	local spGetUnitWeaponTestTarget = Spring.GetUnitWeaponTestTarget
	local spGetUnitWeaponTestRange = Spring.GetUnitWeaponTestRange
	local spGetUnitWeaponHaveFreeLineOfFire = Spring.GetUnitWeaponHaveFreeLineOfFire
	local spGetGroundHeight = Spring.GetGroundHeight
	local spGetAllUnits = Spring.GetAllUnits
	local spGetPlayerInfo = Spring.GetPlayerInfo
	local spGetUnitStates = Spring.GetUnitStates
	local spSetUnitRulesParam = Spring.SetUnitRulesParam

	local tremove = table.remove
	local ensureTable = table.ensureTable
	local max = math.max
	local min = math.min
	local clamp = math.clamp
	local diag = math.diag
	local bit_and = math.bit_and
	local pairsNext = next
	local type = type

	local isEnqueuedFirst = Game.Commands.IsEnqueuedFirst

	local CMD_ATTACK = CMD.ATTACK
	local CMD_FIGHT = CMD.FIGHT
	local CMD_GUARD = CMD.GUARD
	local CMD_MANUALFIRE = CMD.MANUALFIRE
	local CMD_STOP = CMD.STOP
	local CMD_WAIT = CMD.WAIT
	local CMD_AREA_ATTACK_GROUND = GameCMD.AREA_ATTACK_GROUND
	local OPT_INTERNAL = CMD.OPT_INTERNAL
	local FIRESTATE_RETURNFIRE = CMD.FIRESTATE_RETURNFIRE

	local isAttackCommand = {
		[CMD_ATTACK] = true,
		[CMD_MANUALFIRE] = true,
		[CMD.AREA_ATTACK] = true,
		[CMD_AREA_ATTACK_GROUND] = true,
	}

	local issuesAttack = {
		[CMD_FIGHT] = true,
		[CMD.AREA_ATTACK] = true,
		[CMD_AREA_ATTACK_GROUND] = true,
	}

	local validUnits = {}
	local unitWeapons = {}
	local unitHasWaterWeapon = {} -- places targets on sea floor even if it has other weapons
	local unitAlwaysSeen = {}

	local WATERWEAPON = 0
	do
		local function hasTargeting(weapon, canManualFire)
			local weaponDef = WeaponDefs[weapon.weaponDef]
			return weapon.slavedTo == 0
				and weaponDef.type ~= "Shield"
				and not (canManualFire and weaponDef.manualFire)
				and weaponDef.range > 10
		end

		local function canSetTarget(unitDef)
			-- customparams.allow_set_target: fastpass for units that don't have an attack command for other reasons
			if (unitDef.canAttack or unitDef.customParams.allow_set_target) and unitDef.maxWeaponRange > 0 then
				local canManualFire = unitDef.canManualFire
				for _, weapon in pairs(unitDef.weapons) do
					if hasTargeting(weapon, canManualFire) then
						return true
					end
				end
			end
			return false
		end

		-- FIXME: We don't know which weaponDefs have submissile. We can check `nuclear`, for now.
		local function getWeaponType(weapon, canManualFire)
			if hasTargeting(weapon, canManualFire) then
				local weaponDef = WeaponDefs[weapon.weaponDef]
				return weaponDef.waterWeapon and not weaponDef.customParams.nuclear and WATERWEAPON or 1
			else
				return false
			end
		end

		for unitDefID = 1, #UnitDefs do
			local unitDef = UnitDefs[unitDefID]
			if canSetTarget(unitDef) then
				validUnits[unitDefID] = true
				unitWeapons[unitDefID] = table.map(unitDef.weapons, function(weapon, index)
					return getWeaponType(weapon, unitDef.canManualFire), index
				end)
				for index, weaponType in pairs(unitWeapons[unitDefID]) do
					if weaponType == WATERWEAPON and WeaponDefs[unitDef.weapons[index].weaponDef].canAttackGround then
						unitHasWaterWeapon[unitDefID] = true
						break
					end
				end
			end
			unitAlwaysSeen[unitDefID] = unitDef.isBuilding or unitDef.speed == 0
		end
	end

	local setTargetData = {} -- holds all unit data
	local activeTargets = {}
	local pausedTargets = {}

	-- Unlike the physical sim, unit, command, and "AI" AI respond to performance bottlenecks.
	-- Use a work queue with a sliding index to process target lists in chunks on every frame.
	local updateWorkQueue = {} -- unitID[] for target updates
	local workQueueLookup = {} -- unitID => queue index lookup -- TODO: shadows activeTargets
	local workQueueLength = 0
	local workQueueIndex = 1
	-- At most chunkSizeMin units will be processed on every frame except slow update frames.
	-- So the update interval below is matched only from (updateFrames x chunkSizeMin) units,
	-- and up to (updateFrames x chunkSizeMax) units, and could be lower or higher otherwise.
	local updateFrames = 0.1667 * Game.gameSpeed
	local chunkSizeMin = 32
	local chunkSizeMax = 1024

	local function addToQueue(unitID)
		if not workQueueLookup[unitID] then
			workQueueLength = workQueueLength + 1
			updateWorkQueue[workQueueLength] = unitID
			workQueueLookup[unitID] = workQueueLength
		end
	end

	local function removeFromQueue(unitID)
		local index = workQueueLookup[unitID]
		if index then
			if index ~= workQueueLength then
				local moveID = updateWorkQueue[workQueueLength]
				updateWorkQueue[index] = moveID
				workQueueLookup[moveID] = index
			end
			updateWorkQueue[workQueueLength] = nil
			workQueueLength = workQueueLength - 1
			workQueueLookup[unitID] = nil
			if workQueueIndex > index then
				workQueueIndex = workQueueIndex - 1
			end
		end
	end

	-- Units without an active target test their whole list, so each does it once per updateFrames.
	-- They are spread over that many slots by list length, to test a similar number of targets per frame.
	local scanSlotCount = math.floor(updateFrames)
	local scanSlotIndex = 1
	local scanSlots = {}
	for index = 1, scanSlotCount do
		scanSlots[index] = { units = {}, targetCount = 0 }
	end

	local function addToScan(unitData)
		local targetCount = #unitData.targets
		local slot = unitData.scanSlot
		if slot then
			slot.targetCount = slot.targetCount - unitData.scanCount + targetCount
		else
			slot = scanSlots[1]
			for index = 2, scanSlotCount do
				if scanSlots[index].targetCount < slot.targetCount then
					slot = scanSlots[index]
				end
			end
			local scanIndex = #slot.units + 1
			slot.units[scanIndex] = unitData
			slot.targetCount = slot.targetCount + targetCount
			unitData.scanSlot = slot
			unitData.scanIndex = scanIndex
		end
		unitData.scanCount = targetCount
	end

	local function removeFromScan(unitData)
		local slot = unitData.scanSlot
		if slot then
			local units = slot.units
			local lastIndex = #units
			local lastData = units[lastIndex]
			units[unitData.scanIndex] = lastData
			lastData.scanIndex = unitData.scanIndex
			units[lastIndex] = nil
			slot.targetCount = slot.targetCount - unitData.scanCount
			unitData.scanSlot = nil
		end
	end

	-- Active targets are often lost for only a moment, so the unit first keeps testing on every pass.
	local retryPasses = 15

	local unseenGracePasses = math.floor(unseenGraceTime / 0.5)

	--------------------------------------------------------------------------------
	-- Commands

	local tooltipText = "Set a priority attack target,\nto be used when within range\n(not removed by move commands)"

	local unitSetTargetNoGroundCmdDesc = {
		id = CMD_UNIT_SET_TARGET_NO_GROUND,
		type = CMDTYPE.ICON_UNIT_OR_AREA,
		name = "Set Unit Target",
		action = "settargetnoground",
		cursor = "settarget",
		tooltip = tooltipText,
		hidden = true,
		queueing = false,
	}

	local unitSetTargetCircleCmdDesc = {
		id = CMD_UNIT_SET_TARGET,
		type = CMDTYPE.ICON_UNIT_OR_AREA,
		name = "Set Target", --extra spaces center the 'Set' text
		action = "settarget",
		cursor = "settarget",
		tooltip = tooltipText,
		hidden = false,
		queueing = false,
	}

	local unitCancelTargetCmdDesc = {
		id = CMD_UNIT_CANCEL_TARGET,
		type = CMDTYPE.ICON,
		name = "Cancel Target",
		action = "canceltarget",
		tooltip = "Removes top priority target, if set",
		hidden = false,
		queueing = false,
	}

	--------------------------------------------------------------------------------
	-- Target Handling

	local function isAlliedUnit(teamID, unitID)
		local unitTeam = spGetUnitTeam(unitID)
		return unitTeam and spAreTeamsAllied(unitTeam, teamID)
	end

	local function testTargetUnit(unitID, weaponList, target)
		for weaponNum = 1, #weaponList do
			if weaponList[weaponNum] and spGetUnitWeaponTryTarget(unitID, weaponNum, target) then
				return weaponNum
			end
		end
	end

	local function testTargetPos(unitID, weaponList, x, y, z)
		local yAboveWater = max(y, 0)
		for weaponNum = 1, #weaponList do
			local weaponType = weaponList[weaponNum]
			if weaponType then
				local weaponY = weaponType == WATERWEAPON and y or yAboveWater
				if
					spGetUnitWeaponTestTarget(unitID, weaponNum, x, weaponY, z)
					and spGetUnitWeaponTestRange(unitID, weaponNum, x, weaponY, z)
					and spGetUnitWeaponHaveFreeLineOfFire(unitID, weaponNum, nil, nil, nil, x, weaponY, z)
				then
					return weaponNum
				end
			end
		end
	end

	local function testTarget(unitID, teamID, weaponList, target)
		if type(target) == "number" then
			return CallAsTeam(teamID, testTargetUnit, unitID, weaponList, target)
		else
			return CallAsTeam(teamID, testTargetPos, unitID, weaponList, target[1], target[2], target[3])
		end
	end

	local checkedTargets = {} -- list index => target, or false when it failed checkTarget

	local function findTestedTarget(unitID, weaponList, first, last)
		for index = first, last do
			local target = checkedTargets[index]
			if target then
				if type(target) == "number" then
					if testTargetUnit(unitID, weaponList, target) then
						return index
					end
				elseif testTargetPos(unitID, weaponList, target[1], target[2], target[3]) then
					return index
				end
			end
		end
	end

	local function isDeadOrCrashing(target)
		if spGetUnitIsDead(target) ~= false then
			return true
		end
		return crashing[target] ~= nil
	end

	local function checkTarget(teamID, target)
		return type(target) ~= "number" or (not isDeadOrCrashing(target) and not isAlliedUnit(teamID, target))
	end

	local validTargets = {} -- teamID => target => checkTarget result, kept for one frame

	-- checkTarget needs full read access, so it runs ahead of the tests made from the team's view.
	local function findTarget(unitID, unitData, first, last)
		local targets, teamID = unitData.targets, unitData.teamID
		local teamValidTargets = ensureTable(validTargets, teamID)
		local anyValid = false
		for index = first, last do
			local target = targets[index].target
			local valid = teamValidTargets[target]
			if valid == nil then
				valid = checkTarget(teamID, target)
				teamValidTargets[target] = valid
			end
			checkedTargets[index] = valid and target
			anyValid = anyValid or valid
		end
		if anyValid then
			return CallAsTeam(teamID, findTestedTarget, unitID, unitData.weapons, first, last)
		end
	end

	local function inReturnFire(unitID)
		return spGetUnitStates(unitID, false) == FIRESTATE_RETURNFIRE
	end

	local function inRetaliationAttack(aggressorID, protectID)
		local _, isUserTarget, target = spGetUnitWeaponTarget(aggressorID, 1)
		return not isUserTarget and target == protectID
	end

	local function hasAutoTarget(cmdOptions)
		return bit_and(cmdOptions, OPT_INTERNAL) ~= 0
	end

	local function hasTargetPrecedence(unitID, unitData)
		local inCommand, options, _, param1, param2 = spGetUnitCurrentCommand(unitID)
		if inCommand == CMD_WAIT then
			return false
		elseif inCommand == nil or isAttackCommand[inCommand] == nil then
			return true
		elseif inCommand ~= CMD_ATTACK then
			return false
		elseif param1 == nil then
			return true
		elseif param2 ~= nil and not hasAutoTarget(options) then
			return false
		end

		local nextCommand, nextOptions, _, nextParam1 = spGetUnitCurrentCommand(unitID, 2)
		if nextCommand then
			-- Automatic attacks may target ground positions, too.
			if param2 ~= nil then
				return not issuesAttack[nextCommand] or hasAutoTarget(nextOptions)
			end
			-- ! FIXME: We assume the Attack command originated from within Fight but cannot be sure.
			if nextCommand == CMD_FIGHT then
				return true
			end
			-- Retaliation behaviors take priority to protect the guardee despite being automatic.
			if nextCommand == CMD_GUARD and inRetaliationAttack(param1, nextParam1) then
				return false
			elseif inReturnFire(unitID) and inRetaliationAttack(param1, unitID) then
				return false
			end
		end

		return hasAutoTarget(options) or not testTarget(unitID, unitData.teamID, unitData.weapons, param1)
	end

	local function setTargetActive(unitID, unitData, targetIndex)
		local targetData = unitData.targets[targetIndex]
		local target = targetData.target
		unitData.activeTarget = target
		unitData.currentIndex = targetIndex
		local targetID
		if type(target) == "number" then
			targetID = target
			spSetUnitTarget(unitID, target, false, targetData.userTarget)
		else
			spSetUnitTarget(unitID, target[1], target[2], target[3], false, targetData.userTarget)
		end
		if unitData.rulesTargetID ~= targetID then
			unitData.rulesTargetID = targetID
			spSetUnitRulesParam(unitID, "unitTargetID", targetID)
		end
		if unitData.sentIndex ~= targetIndex then
			unitData.sentIndex = targetIndex
			SendToUnsynced("targetIndex", unitID, targetIndex, true)
		end
	end

	-- Drop any automatic command that would restore a dropped target to the unit or its weapons.
	local function dropAutomaticTargets(unitID, activeTarget)
		local inCommand, options, _, param1, param2 = spGetUnitCurrentCommand(unitID)
		if inCommand ~= CMD_ATTACK or not hasAutoTarget(options) then
			return
		elseif param2 then
			local nextCommand = spGetUnitCurrentCommand(unitID, 2)
			if issuesAttack[nextCommand] then
				return
			end
		elseif param1 ~= activeTarget then
			return
		end
		spUnitFinishCommand(unitID)
	end

	local function restoreCommandTarget(unitID)
		local inCommand, options, _, param1, param2, param3 = spGetUnitCurrentCommand(unitID)
		if not inCommand or not isAttackCommand[inCommand] then
			return false
		end
		if inCommand == CMD_ATTACK or inCommand == CMD_MANUALFIRE then
			local manualFire = inCommand == CMD_MANUALFIRE
			local userTarget = not hasAutoTarget(options)
			if param2 then
				spSetUnitTarget(unitID, param1, param2, param3, manualFire, userTarget)
			else
				spSetUnitTarget(unitID, param1, manualFire, userTarget)
			end
		end
		return true
	end

	local function setTargetPassive(unitID, unitData)
		local activeTarget = unitData.activeTarget
		if not activeTarget then
			return
		end
		unitData.activeTarget = nil
		unitData.currentIndex = 1
		unitData.retriesLeft = retryPasses
		dropAutomaticTargets(unitID, activeTarget)
		if not restoreCommandTarget(unitID) then
			spSetUnitTarget(unitID, nil)
		end
		unitData.rulesTargetID = nil
		unitData.sentIndex = nil
		spSetUnitRulesParam(unitID, "unitTargetID", nil)
		SendToUnsynced("targetIndex", unitID, 1, false)
	end

	local TARGET_AVAILABLE = 1
	local TARGET_UNSEEN = 2
	local TARGET_GONE = 3

	local function getLosTrackingState(target, allyTeam)
		local losState = spGetUnitLosState(target, allyTeam, true)
		if not losState then
			return TARGET_GONE
		end
		if losState % 4 == 0 then
			-- Neither LOS_INLOS nor LOS_INRADAR is set
			return TARGET_UNSEEN
		end
		return TARGET_AVAILABLE
	end

	-- Units often share targets, so each result is kept for the rest of the slow update.
	local goneTargets = {} -- target => boolean
	local losTrackingStates = {} -- allyTeam => target => state

	local function getTargetTrackingState(target, alwaysSeen, allyTeam)
		if type(target) ~= "number" then
			-- Target is a ground attack
			return TARGET_AVAILABLE
		end
		local gone = goneTargets[target]
		if gone == nil then
			gone = isDeadOrCrashing(target)
			goneTargets[target] = gone
		end
		if gone then
			return TARGET_GONE
		end
		if alwaysSeen then
			return TARGET_AVAILABLE
		end
		local losStates = ensureTable(losTrackingStates, allyTeam)
		local state = losStates[target]
		if not state then
			state = getLosTrackingState(target, allyTeam)
			losStates[target] = state
		end
		return state
	end

	--------------------------------------------------------------------------------
	-- Unit adding/removal

	-- Sends the list from startIndex on as userTarget, target pairs. Unsynced drops any entries past its end.
	local function sendTargetsToUnsynced(unitID, unitData, startIndex)
		local targetList = unitData.targets
		local entries
		local count = 0
		for index = startIndex, #targetList do
			local targetData = targetList[index]
			targetData.sent = true
			entries = entries or {}
			entries[count + 1] = targetData.userTarget or false
			entries[count + 2] = targetData.target
			count = count + 2
		end
		unitData.sentIndex = nil
		SendToUnsynced("targetList", unitID, startIndex, entries)
	end

	local function sendNewTargetsToUnsynced(unitID, unitData)
		local targetList = unitData.targets
		local startIndex = #targetList + 1
		while startIndex > 1 and not targetList[startIndex - 1].sent do
			startIndex = startIndex - 1
		end
		sendTargetsToUnsynced(unitID, unitData, startIndex)
	end

	local function removeUnit(unitID)
		local unitData = setTargetData[unitID]
		if not unitData then
			return
		end
		setTargetPassive(unitID, unitData)
		setTargetData[unitID] = nil
		activeTargets[unitID] = nil
		pausedTargets[unitID] = nil
		removeFromQueue(unitID)
		removeFromScan(unitData)
		SendToUnsynced("targetList", unitID, 0) -- clear command gfx
		spSetUnitRulesParam(unitID, "hasPriorityTarget", nil)
	end

	local function pauseTargeting(unitID, unitData)
		setTargetPassive(unitID, unitData)
		activeTargets[unitID] = nil
		pausedTargets[unitID] = unitData
		removeFromQueue(unitID)
		removeFromScan(unitData)
	end

	local function unpauseTargeting(unitID, unitData)
		activeTargets[unitID] = unitData
		pausedTargets[unitID] = nil
		addToQueue(unitID)
		addToScan(unitData)
	end

	-- A sighting can occupy the same coordinates as another. Negative keys
	-- keep its identity separate from engine unit IDs in the membership index.
	local function targetKey(entry)
		return entry.ghostID and -entry.ghostID or entry.target
	end

	local function addUnitTargets(unitID, unitDefID, targetList, append)
		if not spValidUnitID(unitID) then
			return
		end

		local data = setTargetData[unitID]
		if not data then
			data = {
				unitID = unitID,
				targets = {},
				currentTargets = {},
				teamID = spGetUnitTeam(unitID),
				allyTeam = spGetUnitAllyTeam(unitID),
				weapons = unitWeapons[unitDefID],
				currentIndex = 1,
				retriesLeft = 0,
				rulesTargetID = false, -- unknown, as the rules param outlives a gadget reload
			}
		elseif not append then
			data.targets = {}
			data.currentTargets = {}
		end

		local teamID = data.teamID
		local targets, currentTargets = data.targets, data.currentTargets
		local targetCount = #targets
		local limitCount = targetListLengthMax - targetCount
		for i = 1, #targetList do
			if limitCount == 0 then
				break
			end
			local targetData = targetList[i]
			local target = targetData.target
			local key = targetKey(targetData)
			if not currentTargets[key] and checkTarget(teamID, target) then
				limitCount = limitCount - 1
				targetCount = targetCount + 1
				targets[targetCount] = targetData
				if type(key) == "number" then
					currentTargets[key] = true
				end
				targetData.sent = false
			end
		end

		if targetCount == 0 then
			if setTargetData[unitID] then
				removeUnit(unitID)
			end
			return
		end

		setTargetData[unitID] = data
		spSetUnitRulesParam(unitID, "hasPriorityTarget", 1)
		activeTargets[unitID] = data
		pausedTargets[unitID] = nil
		addToQueue(unitID)
		addToScan(data)
		sendNewTargetsToUnsynced(unitID, data)

		if not hasTargetPrecedence(unitID, data) then
			pauseTargeting(unitID, data)
		elseif not data.activeTarget and testTarget(unitID, data.teamID, data.weapons, targets[1].target) then
			setTargetActive(unitID, data, 1)
		end
	end

	local function refreshSendData(unitID, unitData, minIndex)
		sendTargetsToUnsynced(unitID, unitData, minIndex or 1)
		SendToUnsynced("targetIndex", unitID, unitData.currentIndex, unitData.activeTarget ~= nil)
	end

	local function removeTarget(unitID, unitData, index)
		local removed = tremove(unitData.targets, index)
		if removed then
			unitData.currentTargets[targetKey(removed)] = nil
			if index == unitData.currentIndex then
				setTargetPassive(unitID, unitData)
			elseif index < unitData.currentIndex then
				unitData.currentIndex = unitData.currentIndex - 1
			end
			SendToUnsynced("targetDrop", unitID, index)
		end
	end

	local function removeWithStop(unitID)
		local unitData = setTargetData[unitID]
		local targetList = unitData.targets
		local n = #targetList
		-- It is highly likely that we remove the unit:
		local canRemoveAll = true
		for i = 1, n do
			if targetList[i].ignoreStop then
				canRemoveAll = false
				break
			end
		end
		if canRemoveAll then
			removeUnit(unitID)
			return
		end
		-- Otherwise there really are targets to keep:
		local currentTargets = unitData.currentTargets
		local oldIndex = unitData.currentIndex
		local currentIndex = oldIndex
		local minIndex
		local moveToIndex = 0
		for i = 1, n do
			if targetList[i].ignoreStop then
				moveToIndex = moveToIndex + 1
				if oldIndex == i then
					currentIndex = moveToIndex
				end
				if moveToIndex ~= i then
					targetList[moveToIndex] = targetList[i]
				end
			else
				currentTargets[targetKey(targetList[i])] = nil
				if not minIndex then
					minIndex = i
				end
				if oldIndex == i then
					currentIndex = 0 -- invalid, see below
				end
			end
		end
		if not minIndex then
			return
		end
		for i = moveToIndex + 1, n do
			targetList[i] = nil
		end
		if currentIndex == 0 then
			setTargetPassive(unitID, unitData)
		else
			unitData.currentIndex = currentIndex
			-- The active target remains the same.
		end
		refreshSendData(unitID, unitData, minIndex)
	end

	---A single entry in a unit's target queue, as tracked on the synced side.
	---@class UnitTargetEntry
	---@field followGhost boolean? Direct, non-internal single-target order eligible to continue after contact loss.
	---@field ghostID integer? Sighting backing a positional target.
	---@field target UnitOrPosition
	---@field alwaysSeen boolean? Target does not need to stay in sensor range to be kept.
	---@field ignoreStop boolean? Target survives a Stop command.
	---@field userTarget boolean? Target was set by the player rather than by Lua.
	---@field unseen integer Number of slow updates an unseen unit remains tracked.
	---@field sent boolean? Target has already been pushed to the unit's weapons.

	---Returns the unit's currently active target.
	---@param unitID UnitID
	---@return UnitOrPosition? target `nil` when untargeted.
	function GG.GetUnitTarget(unitID)
		local unitData = activeTargets[unitID]
		local targetData = unitData and unitData.targets[unitData.currentIndex]
		return targetData and targetData.target
	end

	---Returns the unit's whole target queue.
	---@param unitID UnitID
	---@return UnitTargetEntry[]? targets `nil` when the unit has no targets.
	function GG.GetUnitTargetList(unitID)
		return activeTargets[unitID] and activeTargets[unitID].targets
	end

	---Returns the position in the target queue that is currently active.
	---@param unitID UnitID
	---@return integer? index `nil` when the unit has no targets.
	function GG.GetUnitTargetIndex(unitID)
		return activeTargets[unitID] and activeTargets[unitID].currentIndex
	end

	function gadget:Initialize()
		if Spring.GetGhostPosition then
			gadgetHandler:RegisterCMDID(GameCMD.GHOST_SET_TARGET)
			gadgetHandler:RegisterAllowCommand(GameCMD.GHOST_SET_TARGET)
		end
		gadgetHandler:RegisterCMDID(CMD_UNIT_SET_TARGET)
		gadgetHandler:RegisterCMDID(CMD_UNIT_CANCEL_TARGET)
		gadgetHandler:RegisterCMDID(CMD_UNIT_SET_TARGET_RECTANGLE)
		gadgetHandler:RegisterCMDID(CMD_UNIT_SET_TARGET_NO_GROUND)
		gadgetHandler:RegisterAllowCommand(CMD_UNIT_SET_TARGET_NO_GROUND)
		gadgetHandler:RegisterAllowCommand(CMD_UNIT_SET_TARGET)
		gadgetHandler:RegisterAllowCommand(CMD_UNIT_SET_TARGET_RECTANGLE)
		gadgetHandler:RegisterAllowCommand(CMD_UNIT_CANCEL_TARGET)
		gadgetHandler:RegisterUnitCommand(CMD_STOP)

		local allUnits = spGetAllUnits()
		for i = 1, #allUnits do
			local unitID = allUnits[i]
			gadget:UnitCreated(unitID, spGetUnitDefID(unitID), spGetUnitTeam(unitID))
		end
	end

	function gadget:UnitCreated(unitID, unitDefID, unitTeam, builderID)
		if validUnits[unitDefID] then
			spInsertUnitCmdDesc(unitID, unitSetTargetNoGroundCmdDesc)
			spInsertUnitCmdDesc(unitID, unitSetTargetCircleCmdDesc)
			spInsertUnitCmdDesc(unitID, unitCancelTargetCmdDesc)
			local builderData = setTargetData[builderID]
			if builderData and builderData.allyTeam == spGetUnitAllyTeam(unitID) then
				addUnitTargets(unitID, unitDefID, table.copy(builderData.targets), false)
			end
		end
	end

	function gadget:UnitGiven(unitID, unitDefID, unitTeam)
		removeUnit(unitID)
	end

	function gadget:UnitTaken(unitID, unitDefID, unitTeam)
		removeUnit(unitID)
	end

	function gadget:UnitDestroyed(unitID, unitDefID, unitTeam, attackerID, attackerDefID, attackerTeam, weaponDefID)
		removeUnit(unitID)
	end

	--------------------------------------------------------------------------------
	-- Command Tracking

	local teamQueryCaches = {}
	local ENEMY_UNITS = -4 -- From UnitAllegiance enum. Includes Gaia and ceasefired targets.

	local function allowTargetUnit(unitID, weaponList, targetID)
		for weaponNum = 1, #weaponList do
			-- This only tests the validity of the target type, not range or other variable things.
			if weaponList[weaponNum] and spGetUnitWeaponTestTarget(unitID, weaponNum, targetID) then
				return true
			end
		end
		return false
	end

	local function allowTargetPos(unitID, weaponList, xyz)
		local x, y, z = xyz[1], xyz[2], xyz[3]
		local yAboveWater = max(y, 0)
		for weaponNum = 1, #weaponList do
			local weaponType = weaponList[weaponNum]
			-- Quirk: Targets are not adjusted engine-side for water level, unlike Attack commands and weapon aiming.
			if
				weaponType
				and spGetUnitWeaponTestTarget(unitID, weaponNum, x, weaponType == WATERWEAPON and y or yAboveWater, z)
			then
				return true
			end
		end
		return false
	end

	local function inCancelDistance(posA, posB)
		return diag(posA[1] - posB[1], posA[2] - posB[2], posA[3] - posB[3]) < deleteMaxDistance
	end

	local function processCommand(unitID, unitDefID, unitTeam, cmdID, cmdParams, cmdOptions)
		--tracy.ZoneBeginN(string.format("processCommand %d %d %d %d %s %s", unitID, unitDefID, teamID, cmdID, tostring(cmdParams), tostring(cmdOptions)))
		--tracy.Message(string.format("processCommand params=%s oprt=%s", Json.encode(cmdParams), Json.encode(cmdOptions)))
		local unitData = setTargetData[unitID]
		local nParams = #cmdParams

		if nParams == 4 and cmdParams[4] < 1 then
			cmdParams[4] = nil
			nParams = 3
		end

		if
			cmdID == CMD_UNIT_SET_TARGET_NO_GROUND
			or cmdID == CMD_UNIT_SET_TARGET
			or cmdID == CMD_UNIT_SET_TARGET_RECTANGLE
			or cmdID == GameCMD.GHOST_SET_TARGET
		then
			local addTargetList
			local ghostID
			if
				(cmdID == CMD_UNIT_SET_TARGET or cmdID == CMD_UNIT_SET_TARGET_NO_GROUND)
				and nParams == 1
				and not cmdOptions.internal
				and GG.GetLostUnitGhost
			then
				local lostID, x, y, z = GG.GetLostUnitGhost(cmdParams[1], spGetUnitAllyTeam(unitID))
				if lostID then
					ghostID = lostID
					cmdParams, nParams = { x, y, z }, 3
				end
			elseif cmdID == GameCMD.GHOST_SET_TARGET then
				if nParams ~= 1 or not Spring.GetGhostPosition then
					return false
				end
				local x, y, z, contact = Spring.GetGhostPosition(cmdParams[1], spGetUnitAllyTeam(unitID))
				if not x then
					return false
				end
				if contact and ghostRules.switchGhostTargetToUnit then
					cmdParams = { contact }
				else
					ghostID = cmdParams[1]
					cmdParams, nParams = { x, y, z }, 3
				end
			end

			local weaponList = unitWeapons[unitDefID]
			local append = cmdOptions.shift or false
			local userTarget = not cmdOptions.internal
			local ignoreStop = cmdOptions.ctrl

			if nParams > 3 then
				if not cmdOptions.internal then
					SendToUnsynced("settarget_line_sound", unitTeam, -1, unitID, cmdID)
				end

				local targets
				if nParams == 6 then
					local top, bot, left, right
					if cmdParams[1] < cmdParams[4] then
						left = cmdParams[1]
						right = cmdParams[4]
					else
						left = cmdParams[4]
						right = cmdParams[1]
					end
					if cmdParams[3] < cmdParams[6] then
						top = cmdParams[3]
						bot = cmdParams[6]
					else
						bot = cmdParams[6]
						top = cmdParams[3]
					end
					local teamCache = ensureTable(teamQueryCaches, spGetUnitAllyTeam(unitID))
					local hash = left + top + right + bot
					targets = teamCache[hash]
					if not targets then
						targets = CallAsTeam(unitTeam, spGetUnitsInRectangle, left, top, right, bot, ENEMY_UNITS)
						teamCache[hash] = targets
					end
				elseif nParams == 4 then
					local teamCache = ensureTable(teamQueryCaches, spGetUnitAllyTeam(unitID))
					local hash = -(cmdParams[1] + cmdParams[2] + cmdParams[3] + cmdParams[4])
					targets = teamCache[hash]
					if not targets then
						targets = CallAsTeam(
							unitTeam,
							spGetUnitsInCylinder,
							cmdParams[1],
							cmdParams[3],
							cmdParams[4],
							ENEMY_UNITS
						)
						teamCache[hash] = targets
					end
				end
				if targets and targets[1] then
					local targetList, count = {}, 0
					for i = 1, #targets do
						local target = targets[i]
						if allowTargetUnit(unitID, weaponList, target) then
							count = count + 1
							targetList[count] = {
								alwaysSeen = unitAlwaysSeen[spGetUnitDefID(target)],
								ignoreStop = ignoreStop,
								userTarget = userTarget,
								target = target,
								unseen = unseenGracePasses,
								sent = false,
							}
						end
					end
					if count > 0 then
						addTargetList = targetList
					end
				end
			elseif nParams == 3 then
				if cmdID == CMD_UNIT_SET_TARGET_NO_GROUND and not ghostID then
					SendToUnsynced("failCommand", unitTeam)
					--tracy.ZoneEnd()
					return false
				end

				local target = cmdParams
				local elevation = spGetGroundHeight(target[1], target[3])
				if not ghostID and target[2] > elevation then
					target[2] = elevation
				end
				if not unitHasWaterWeapon[unitDefID] then
					target[2] = max(target[2], 0)
				end
				if allowTargetPos(unitID, weaponList, target) then
					addTargetList = {
						{
							alwaysSeen = true,
							ghostID = ghostID,
							followGhost = ghostID ~= nil and userTarget,
							ignoreStop = ignoreStop,
							userTarget = userTarget,
							target = target,
							unseen = unseenGracePasses,
							sent = false,
						},
					}
				end
			elseif nParams == 1 then
				local target = cmdParams[1]
				if spValidUnitID(target) and not spAreTeamsAllied(spGetUnitTeam(target), unitTeam) then
					if allowTargetUnit(unitID, weaponList, target) then
						addTargetList = {
							{
								alwaysSeen = unitAlwaysSeen[spGetUnitDefID(target)],
								ignoreStop = ignoreStop,
								userTarget = userTarget,
								followGhost = userTarget,
								target = target,
								unseen = unseenGracePasses,
								sent = false,
							},
						}
					end
				end
			end

			if addTargetList then
				addUnitTargets(unitID, unitDefID, addTargetList, append)
			elseif unitData and not append then
				removeUnit(unitID)
			end
			--tracy.ZoneEnd()
			return true
		elseif cmdID == CMD_UNIT_CANCEL_TARGET then
			if not unitData then
				SendToUnsynced("targetList", unitID, 0) -- Force clear drawings in unsynced when synced holds no data.
			else
				if nParams == 0 then
					removeUnit(unitID)
				elseif nParams == 1 then
					if cmdOptions.alt then
						local targetIndex = cmdParams[1]
						removeTarget(unitID, unitData, targetIndex)
					else
						local targetID = cmdParams[1]
						for index, targetData in ipairs(unitData.targets) do
							if targetData.target == targetID then
								removeTarget(unitID, unitData, index)
								break
							end
						end
					end
				elseif nParams == 3 then
					for index, targetData in ipairs(unitData.targets) do
						if type(targetData.target) == "table" and inCancelDistance(targetData.target, cmdParams) then
							removeTarget(unitID, unitData, index)
						end
					end
				end
				if not unitData.targets[1] then
					removeUnit(unitID)
				end
			end
			--tracy.ZoneEnd()
			return true
		end
		--tracy.ZoneEnd()
	end

	function gadget:UnitCommand(unitID, unitDefID, teamID, cmdID, cmdParams, cmdOptions, cmdTag, _, _, _, fromInsert)
		if
			cmdID == CMD_STOP
			and setTargetData[unitID]
			and (not fromInsert or isEnqueuedFirst(unitID, cmdID, cmdTag, cmdOptions, fromInsert))
		then
			removeWithStop(unitID)
		end
	end

	function gadget:AllowCommand(unitID, unitDefID, teamID, cmdID, cmdParams, cmdOptions)
		-- Accepts: CMD_UNIT_SET_TARGET_NO_GROUND, CMD_UNIT_SET_TARGET, CMD_UNIT_SET_TARGET_RECTANGLE, CMD_UNIT_CANCEL_TARGET.
		--tracy.ZoneBeginN(string.format("AllowCommand %s %s", tostring(fromSynced), tostring(fromLua)))
		--tracy.Message(string.format("Allowcommand params %s %s", table.toString(cmdOptions), table.toString(cmdParams)))
		if validUnits[unitDefID] then
			processCommand(unitID, unitDefID, teamID, cmdID, cmdParams, cmdOptions)
		end
		--tracy.ZoneEnd()
		return false -- consume command
	end

	function gadget:RecvLuaMsg(msg, playerID)
		if msg == "settarget_line" then
			local _, _, _, teamID = spGetPlayerInfo(playerID)
			if teamID then
				SendToUnsynced("settarget_line_sound", teamID, playerID, nil, CMD_UNIT_SET_TARGET)
			end
		end
	end

	--------------------------------------------------------------------------------
	-- Target update

	-- A player can queue the same target once by sighting and once by unit ID.
	-- When the two become identical, retain the earlier priority slot.
	local function retainFirstTarget(unitID, data, index, key)
		if data.currentTargets[key] then
			for other, entry in ipairs(data.targets) do
				if targetKey(entry) == key then
					removeTarget(unitID, data, math.max(index, other))
					return index < other
				end
			end
		end
		return true
	end

	-- The event identifies the original sighting even if another ghost occupies the same point.
	local function updateGhostContact(_, targetID, _, allyTeam, _, ghostID)
		if not ghostID or not next(setTargetData) then
			return
		end
		local x, y, z, contact = Spring.GetGhostPosition(ghostID, allyTeam)
		if
			not x
			or (contact and not ghostRules.switchGhostTargetToUnit)
			or (not contact and not ghostRules.switchUnitTargetToGhost)
		then
			return
		end
		for unitID, data in pairsNext, setTargetData do
			if data.allyTeam == allyTeam and data.currentTargets[contact and -ghostID or targetID] then
				for i, entry in ipairs(data.targets) do
					if
						(contact and entry.ghostID == ghostID)
						or (not contact and entry.followGhost and entry.target == targetID)
					then
						local key = contact or -ghostID
						if not retainFirstTarget(unitID, data, i, key) then
							break
						end
						data.currentTargets[targetKey(entry)] = nil
						data.currentTargets[key] = true
						entry.target = contact or { x, y, z }
						entry.ghostID = not contact and ghostID or nil
						entry.alwaysSeen = not contact or unitAlwaysSeen[spGetUnitDefID(targetID)]
						entry.unseen = unseenGracePasses
						if data.activeTarget and data.currentIndex == i then
							if testTarget(unitID, data.teamID, data.weapons, entry.target) then
								setTargetActive(unitID, data, i)
							else
								setTargetPassive(unitID, data)
							end
						end
						refreshSendData(unitID, data, i)
						break
					end
				end
			end
		end
	end

	gadget.UnitEnteredLos = updateGhostContact
	gadget.UnitEnteredRadar = updateGhostContact
	gadget.UnitLeftLos = updateGhostContact
	gadget.UnitLeftRadar = updateGhostContact

	local function processSlowListUpdates()
		goneTargets, losTrackingStates = {}, {}
		for unitID, unitData in pairsNext, setTargetData do
			local targets = unitData.targets
			for index = #targets, 1, -1 do
				local targetData = targets[index]
				local targetState = getTargetTrackingState(targetData.target, targetData.alwaysSeen, unitData.allyTeam)
				if targetData.ghostID and not Spring.GetGhostPosition(targetData.ghostID, unitData.allyTeam) then
					if ghostRules.dropTargetWhenGhostExpires then
						targetState = TARGET_GONE
					else
						unitData.currentTargets[-targetData.ghostID] = nil
						targetData.ghostID = nil
					end
				end
				if targetState == TARGET_AVAILABLE then
					targetData.unseen = unseenGracePasses
				elseif targetState == TARGET_GONE or targetData.unseen == 0 then
					removeTarget(unitID, unitData, index)
				else -- TARGET_UNSEEN
					targetData.unseen = targetData.unseen - 1
				end
			end
			if not targets[1] then
				removeUnit(unitID)
			elseif activeTargets[unitID] then
				if not hasTargetPrecedence(unitID, unitData) then
					pauseTargeting(unitID, unitData)
				end
			else
				if hasTargetPrecedence(unitID, unitData) then
					unpauseTargeting(unitID, unitData)
				end
			end
		end
	end

	local function updateTargetList(unitID)
		local unitData = activeTargets[unitID]
		if not unitData then
			removeFromQueue(unitID)
			return
		end
		local targets, currentTargets = unitData.targets, unitData.currentTargets
		local targetCount = #targets
		-- An active target usually remains the first available one, so try no further than that at first.
		local tryCount = unitData.activeTarget and min(unitData.currentIndex, targetCount) or targetCount
		local foundIndex = findTarget(unitID, unitData, 1, tryCount)
		if not foundIndex and tryCount < targetCount then
			foundIndex = findTarget(unitID, unitData, tryCount + 1, targetCount)
		end
		local activeIndex = 0
		local updateIndex = 0 -- table.remove is slow, as is iterating forward then backward, so we do an erase-remove
		for index = 1, foundIndex or targetCount do
			local targetData = targets[index]
			if checkedTargets[index] then
				updateIndex = updateIndex + 1
				if updateIndex ~= index then
					targets[updateIndex] = targetData
				end
			else
				currentTargets[targetKey(targetData)] = nil
				SendToUnsynced("targetDrop", unitID, updateIndex + 1)
			end
		end
		if foundIndex then
			activeIndex = updateIndex
			updateIndex = foundIndex
		end
		if updateIndex == 0 then
			removeUnit(unitID)
		elseif activeIndex == 0 then
			setTargetPassive(unitID, unitData)
			if updateIndex + 1 <= targetCount then
				-- Remove entries only once we are done shifting indices.
				for index = updateIndex + 1, targetCount do
					targets[index] = nil
				end
				SendToUnsynced("targetList", unitID, updateIndex + 1)
			end
		else
			setTargetActive(unitID, unitData, activeIndex)
			-- We broke iter early so have to finish shifting indices.
			local removedCount = updateIndex - activeIndex
			local removeFromIndex = targetCount - removedCount + 1
			for index = activeIndex + 1, targetCount - removedCount do
				updateIndex = updateIndex + 1
				targets[index] = targets[updateIndex]
			end
			if removeFromIndex <= targetCount then
				for index = removeFromIndex, targetCount do
					targets[index] = nil
				end
				SendToUnsynced("targetList", unitID, removeFromIndex)
			end
		end
	end

	local function processTargetListChunk()
		if workQueueLength == 0 then
			return
		end
		local processCount = clamp(workQueueLength / updateFrames, min(workQueueLength, chunkSizeMin), chunkSizeMax)
		for _ = 1, processCount do
			if workQueueIndex > workQueueLength then
				workQueueIndex = 1
			end
			local unitID = updateWorkQueue[workQueueIndex]
			workQueueIndex = workQueueIndex + 1
			local unitData = activeTargets[unitID]
			if not unitData or unitData.activeTarget then
				updateTargetList(unitID)
			elseif unitData.retriesLeft > 0 then
				unitData.retriesLeft = unitData.retriesLeft - 1
				updateTargetList(unitID)
			end
		end
	end

	local function processTargetScanSlot()
		scanSlotIndex = scanSlotIndex % scanSlotCount + 1
		local units = scanSlots[scanSlotIndex].units
		for index = #units, 1, -1 do
			local unitData = units[index]
			if not unitData.activeTarget and unitData.retriesLeft == 0 then
				updateTargetList(unitData.unitID)
			end
		end
	end

	-- Weapons re-read the unit target on any frame, and an Attack command will replace it whenever
	-- the unit is able to fire. So we re-apply the target every frame to prevent target jittering.
	-- Units that have no active target are only scanned in turns.
	function gadget:GameFrame(frame)
		teamQueryCaches = {}
		if frame % 15 == 0 then
			processSlowListUpdates()
		else
			validTargets = {}
			processTargetListChunk()
			processTargetScanSlot()
		end
	end
else -- UNSYNCED
	-- How many units' target lists are fully drawn before any are skipped.
	-- We then skip units in small batches/chunks that slowly grow in size.
	local unitsFullDrawCount = 100 -- So we then skip n+1 and draw n+2 etc.

	-- Large selections of units tend to target a small number of enemies with high repetition.
	-- So though the backoff eventually skips 15 of 16 units, we don't notice anything is culled.
	-- ~1/8th of 32,000 max units => 4k target lists, which is enough to explode a potato PC.
	-- 4k * 100 list length maximum is enough to assume target saturation with 32,000 unit cap.

	local math_min = math.min
	local table_remove = table.remove
	local pairsNext = next

	local glVertex = gl.Vertex
	local glPushAttrib = gl.PushAttrib
	local glLineStipple = gl.LineStipple
	local glDepthTest = gl.DepthTest
	local glLineWidth = gl.LineWidth
	local glColor = gl.Color
	local glBeginEnd = gl.BeginEnd
	local glPopAttrib = gl.PopAttrib
	local GL_LINE_STRIP = GL.LINE_STRIP
	local GL_LINES = GL.LINES

	local spGetUnitPosition = Spring.GetUnitPosition
	local spValidUnitID = Spring.ValidUnitID
	local spGetMyAllyTeamID = Spring.GetLocalAllyTeamID
	local spGetMyTeamID = Spring.GetLocalTeamID
	local spIsUnitSelected = Spring.IsUnitSelected
	local spGetSelectedUnits = Spring.GetSelectedUnits
	local spGetSelectedUnitsCount = Spring.GetSelectedUnitsCount
	local spGetSpectatingState = Spring.GetSpectatingState
	local spGetUnitAllyTeam = Spring.GetUnitAllyTeam
	local spGetUnitTeam = Spring.GetUnitTeam
	local spPlaySoundFile = Spring.PlaySoundFile
	local spSetActiveCommand = Spring.SetActiveCommand
	local spAssignMouseCursor = Spring.AssignMouseCursor
	local spGetUnitWeaponTarget = Spring.GetUnitWeaponTarget
	local spSetCustomCommandDrawData = Spring.SetCustomCommandDrawData
	local spAddWorldIcon = Spring.AddWorldIcon

	local myAllyTeam = spGetMyAllyTeamID()
	local myTeam = spGetMyTeamID()
	local mySpec, fullview = spGetSpectatingState()

	local lineWidth = 1.4
	local queueColour = { 1, 0.75, 0, 0.3 }
	local commandColour = { 1, 0.5, 0, 0.62 }

	local drawAllTargets = {}
	local drawTarget = {}
	local targetList = {}
	local targetListCount = 0 -- units in targetList

	function gadget:Initialize()
		gadgetHandler:AddChatAction(
			"targetdrawteam",
			handleTargetDrawEvent,
			"toggles drawing targets for units, params: teamID doDraw"
		)
		gadgetHandler:AddChatAction(
			"targetdrawunit",
			handleUnitTargetDrawEvent,
			"toggles drawing targets for units, params: unitID"
		)
		gadgetHandler:AddSyncAction("targetList", handleTargetListEvent)
		gadgetHandler:AddSyncAction("targetDrop", handleTargetDropEvent)
		gadgetHandler:AddSyncAction("targetIndex", handleTargetIndexEvent)
		gadgetHandler:AddSyncAction("failCommand", handleFailCommand)

		-- register cursor
		spAssignMouseCursor("settarget", "cursorsettarget", false)
		--show the command in the queue
		spSetCustomCommandDrawData(CMD_UNIT_SET_TARGET, "settarget", queueColour, true)
		spSetCustomCommandDrawData(CMD_UNIT_SET_TARGET_NO_GROUND, "settargetrectangle", queueColour, true)
		spSetCustomCommandDrawData(CMD_UNIT_SET_TARGET_RECTANGLE, "settargetnoground", queueColour, true)
	end

	function gadget:PlayerChanged(playerID)
		myAllyTeam = spGetMyAllyTeamID()
		myTeam = spGetMyTeamID()
		mySpec, fullview = spGetSpectatingState()
	end

	function gadget:Shutdown()
		gadgetHandler:RemoveChatAction("targetdrawteam")
		gadgetHandler:RemoveChatAction("targetdrawunit")
		gadgetHandler:RemoveSyncAction("targetList")
		gadgetHandler:RemoveSyncAction("targetDrop")
		gadgetHandler:RemoveSyncAction("targetIndex")
		gadgetHandler:RemoveSyncAction("failCommand")
	end

	---An entry in the unsynced mirror of a unit's target queue, kept for drawing.
	---@class UnitTargetEntryUnsynced
	---@field target UnitOrPosition
	---@field userTarget boolean? Target was set by the player rather than by Lua.

	---Returns the unsynced mirror of the unit's target queue.
	---@param unitID UnitID
	---@return table<integer, UnitTargetEntryUnsynced>? targets `nil` when the unit has no known targets.
	function GG.getUnitTargetList(unitID)
		return targetList[unitID] and targetList[unitID].targets
	end

	---Returns the position in the unsynced target queue that is currently active.
	---@param unitID UnitID
	---@return integer? index `nil` when the unit has no known targets.
	function GG.getUnitTargetIndex(unitID)
		return targetList[unitID] and targetList[unitID].currentIndex
	end

	function handleFailCommand(_, teamID)
		if teamID == myTeam and not mySpec then
			spPlaySoundFile("FailedCommand", 0.75, "ui")
			spSetActiveCommand("settargetnoground")
		end
	end

	local function getUnitTargetList(unitID, removeFromIndex)
		local unitData = targetList[unitID]
		if removeFromIndex == 0 then
			if unitData then
				targetList[unitID] = nil
				targetListCount = targetListCount - 1
			end
			return
		end
		if not unitData then
			targetListCount = targetListCount + 1
			unitData = {
				targets = {},
				targetIndex = 1,
				targetActive = false,
			}
			targetList[unitID] = unitData
		end
		if removeFromIndex then
			local targets = unitData.targets
			for i = #targets, removeFromIndex, -1 do
				targets[i] = nil
			end
			if removeFromIndex <= unitData.targetIndex then
				unitData.targetIndex = 1
				unitData.targetActive = false
			end
		end
		return unitData
	end

	-- Replaces the list from index on with the userTarget, target pairs in entries. Index 0 clears the unit.
	function handleTargetListEvent(_, unitID, index, entries)
		--tracy.ZoneBeginN(string.format("handleTargetListEvent %d %d ", unitID, index))
		if entries then
			local unitData = getUnitTargetList(unitID)
			---@cast unitData -?
			local targets = unitData.targets
			for i = 1, #entries, 2 do
				targets[index] = { userTarget = entries[i], target = entries[i + 1] }
				if index == unitData.targetIndex then
					unitData.targetActive = false
				end
				index = index + 1
			end
		end
		getUnitTargetList(unitID, index)
		--tracy.ZoneEnd()
	end

	function handleTargetDropEvent(_, unitID, index)
		local unitData = getUnitTargetList(unitID, false)
		if unitData then
			table_remove(unitData.targets, index)
		end
	end

	function handleTargetIndexEvent(_, unitID, index, active)
		if not targetList[unitID] then
			return
		end
		targetList[unitID].targetIndex = index
		targetList[unitID].targetActive = active
	end

	function handleUnitTargetDrawEvent(_, _, params)
		drawTarget[tonumber(params[1])] = true
		return true
	end

	function handleTargetDrawEvent(_, _, params)
		local teamID = tonumber(params[1])
		local doDraw = tonumber(params[2]) ~= 0
		drawAllTargets[teamID] = doDraw or nil
		return true
	end

	local unitIconsDrawn = {}
	local function drawUnitTarget(cacheKey, x, y, z)
		glVertex(x, y, z)
		if not unitIconsDrawn[cacheKey] then
			-- avoid sending WorldIcons to engine at the same unit/location
			spAddWorldIcon(CMD_UNIT_SET_TARGET, x, y, z)
			unitIconsDrawn[cacheKey] = true
		end
	end

	local function drawTargetCommand(targetData)
		if targetData and targetData.userTarget then
			local target = targetData.target
			local isUnitTarget = type(target) == "number"

			if isUnitTarget and spValidUnitID(target) then
				local _, _, _, x2, y2, z2 = spGetUnitPosition(target, false, true)
				drawUnitTarget(target, x2, y2, z2)
			elseif not isUnitTarget and target then
				-- 3d coordinate target
				local x2, y2, z2 = target[1], target[2], target[3]
				drawUnitTarget(x2 + y2 + z2, x2, y2, z2)
			end
		end
	end

	local function isValidTargetData(targetData)
		return type(targetData.target) == "table" or spValidUnitID(targetData.target)
	end

	local function getFirstValidTarget(targets)
		for i = 1, #targets do
			if isValidTargetData(targets[i]) then
				return i, targets[i]
			end
		end
	end

	local function isActiveTargetUnit(unitID, target)
		local weaponNum = 0
		local result
		repeat
			weaponNum = weaponNum + 1
			local _, _, currentTarget = spGetUnitWeaponTarget(unitID, weaponNum)
			if currentTarget then
				result = currentTarget == target
			else
				result = nil
			end
		until result ~= false
		return result == true
	end

	local function isActiveTargetPos(unitID, x, y, z)
		local weaponNum = 0
		local result
		repeat
			weaponNum = weaponNum + 1
			local _, _, currentTarget = spGetUnitWeaponTarget(unitID, weaponNum)
			if type(currentTarget) == "table" then
				result = currentTarget[1] == x and currentTarget[2] == y and currentTarget[3] == z
			else
				result = nil
			end
		until result ~= false
		return result == true
	end

	local function isActiveTarget(unitID, target)
		if type(target) == "number" then
			return isActiveTargetUnit(unitID, target)
		else
			return isActiveTargetPos(unitID, target[1], target[2], target[3])
		end
	end

	local function drawCurrentTarget(unitID, unitData)
		local targetIndex, targetActive = unitData.targetIndex, unitData.targetActive
		local targetData = unitData.targets[targetIndex]

		if not targetData or not isValidTargetData(targetData) then
			-- Unit died or cloaked, LOS lost, etc., so find any target in the list.
			targetIndex, targetData = getFirstValidTarget(unitData.targets)
			if not targetIndex then
				return -- We cannot remove since units can reenter LOS, for example.
			end
			targetActive = isActiveTarget(unitID, targetData.target)
		end

		local _, _, _, x1, y1, z1 = spGetUnitPosition(unitID, true)
		glVertex(x1, y1, z1)

		if targetActive then
			glColor(commandColour)
			drawTargetCommand(targetData)
			glColor(queueColour)
		else
			drawTargetCommand(targetData)
		end
	end

	local function drawTargetQueue(unitData)
		for _, targetData in ipairs(unitData.targets) do
			drawTargetCommand(targetData)
		end
	end

	local function initDrawing()
		glPushAttrib(GL.LINE_BITS)
		glLineStipple("any") -- use spring's default line stipple pattern, moving
		glDepthTest(false)
		glLineWidth(lineWidth)
		glColor(queueColour)
		return true
	end

	local function stopDrawing()
		glColor(1, 1, 1, 1)
		glLineStipple(false)
		glPopAttrib()
	end

	local function drawUnitTargets(unitID, unitData)
		glBeginEnd(GL_LINES, drawCurrentTarget, unitID, unitData)
		glBeginEnd(GL_LINE_STRIP, drawTargetQueue, unitData)
	end

	local function drawSelectedDecorations()
		local init = false
		local selectedUnits = spGetSelectedUnits()
		for i = 1, #selectedUnits do
			local unitID = selectedUnits[i]
			local unitData = targetList[unitID]
			if unitData and (fullview or spGetUnitAllyTeam(unitID) == myAllyTeam) then
				if not init then
					init = initDrawing()
				end
				drawUnitTargets(unitID, unitData)
			end
		end
		if init then
			stopDrawing()
			unitIconsDrawn = {}
		end
	end

	local function shouldDrawDecorations(unitID)
		return spIsUnitSelected(unitID) or drawTarget[unitID] or drawAllTargets[spGetUnitTeam(unitID)]
	end

	local function drawDecorations()
		local init = false
		local skipChunkSize, skipChunkLeft = 8, unitsFullDrawCount
		local skipSize, skipLeft = 0, 0
		for unitID, unitData in pairsNext, targetList do
			if fullview or spGetUnitAllyTeam(unitID) == myAllyTeam then
				if shouldDrawDecorations(unitID) then
					if skipLeft == 0 then
						if not init then
							init = initDrawing()
						end

						drawUnitTargets(unitID, unitData)

						-- Use a gradual backoff to skip drawing commands at high unit counts.
						skipChunkLeft = skipChunkLeft - 1
						if skipChunkLeft == 0 then
							skipChunkLeft = skipChunkSize
							skipSize = math_min(16, 2 * (skipSize > 0 and skipSize or 1))
						end
						skipLeft = skipSize
					else
						skipLeft = skipLeft - 1
					end
				end
			end
		end
		if init then
			stopDrawing()
		end
		drawTarget = {}
		unitIconsDrawn = {}
	end

	function gadget:DrawWorld()
		if Spring.IsGUIHidden() then
			return
		end

		local draw = drawDecorations
		if pairsNext(drawTarget) == nil and pairsNext(drawAllTargets) == nil then
			local selectedCount = spGetSelectedUnitsCount()
			if selectedCount == 0 or targetListCount == 0 then
				return
			elseif selectedCount <= math_min(unitsFullDrawCount, targetListCount) then
				draw = drawSelectedDecorations
			end
		end

		if fullview then
			draw()
		else
			CallAsTeam(myTeam, draw)
		end
	end
end
