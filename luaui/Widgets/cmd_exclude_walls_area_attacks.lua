local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Exclude walls from area attacks",
		desc = "Stops walls from being included in area attacks if units are present",
		date = "April 2025",
		author = "Slouse",
		license = "GNU GPL, v2 or later",
		layer = 1,
		enabled = true,
	}
end

local CMD_UNIT_CANCEL_TARGET = GameCMD.UNIT_CANCEL_TARGET
local CMD_UNIT_SET_TARGET = GameCMD.UNIT_SET_TARGET
local CMD_ATTACK = CMD.ATTACK
local CMD_STOP = CMD.STOP

local excludedUnitsDefID = {}

local spGetUnitDefID = Spring.GetUnitDefID
local spGetUnitNeutral = Spring.GetUnitNeutral
local spGetSelectedUnits = Spring.GetSelectedUnits
local spGiveOrderArrayToUnitArray = Spring.GiveOrderArrayToUnitArray

local spGetUnitPosition = Spring.GetUnitPosition
local spGetUnitArrayCentroid = Spring.GetUnitArrayCentroid

-- Keep in sync with unit_areaattack_limiter.lua
local COMMAND_LIMIT = 2000

local function splitRivers(...)
	return require("modules/split_targets").Rivers(...)
end

local compactAttack = VFS.Include("common/luaUtilities/attack_list_supported.lua")
local sendNativeAttackOrders = VFS.Include("common/luaUtilities/native_attack_orders.lua")
local sendTargetList = VFS.Include("common/luaUtilities/target_list_orders.lua")
local spGiveOrderToUnitArray = Spring.GiveOrderToUnitArray

local function sendAttackOrders(units, targets, options)
	if compactAttack then
		return sendTargetList(GameCMD.ATTACK_TARGETS, units, targets, options, spGiveOrderToUnitArray)
	end
	return sendNativeAttackOrders(units, targets, options, spGiveOrderArrayToUnitArray)
end

for id, unitDef in pairs(UnitDefs) do
	if unitDef.customParams.objectify then
		excludedUnitsDefID[id] = true
	end
end

local function sortClosestToUnits(units, targets)
	local x, _, z = spGetUnitArrayCentroid(units)
	local distances = {}
	for i = 1, #targets do
		local targetX, _, targetZ = spGetUnitPosition(targets[i])
		distances[targets[i]] = targetX and (targetX - x) ^ 2 + (targetZ - z) ^ 2 or math.huge
	end
	table.sort(targets, function(a, b)
		return distances[a] < distances[b]
	end)
end

local function addNewCommand(newCmds, unitID, cmdOpts, cmdID, reissueOpts)
	if #newCmds == 0 and not cmdOpts.shift then
		-- Need to clear orders if not in shift, since just sending the first one
		-- as not-shift would sometimes fail if that unit is in the end not valid
		local stopCmd = (cmdID == CMD_ATTACK) and CMD_STOP or CMD_UNIT_CANCEL_TARGET
		newCmds[1] = { stopCmd, {}, {} }
	end
	newCmds[#newCmds + 1] = { cmdID, unitID, reissueOpts }
end

function widget:CommandNotify(cmdID, cmdParams, cmdOpts)
	if (cmdID ~= CMD_UNIT_SET_TARGET and cmdID ~= CMD_ATTACK) or #cmdParams ~= 4 then
		return
	end

	local selected = spGetSelectedUnits()

	if cmdID == CMD_ATTACK then
		-- Ctrl on an area Attack is the engine's "remove matching queued attacks" (SelectAttackNet).
		-- It adds no orders, so there is nothing to exclude walls from; leave it to the engine.
		if cmdOpts.ctrl then
			return false
		end
	end

	-- Set Target with Ctrl marks the targets as sticky (they survive Stop). Keep it on the re-issued orders.
	local reissueOpts = CMD.OPT_SHIFT
	if cmdID == CMD_UNIT_SET_TARGET and cmdOpts.ctrl then
		reissueOpts = reissueOpts + CMD.OPT_CTRL
	end
	local cmdX, _, cmdZ, cmdRadius = unpack(cmdParams)
	local areaUnits = Spring.GetUnitsInCylinder(cmdX, cmdZ, cmdRadius, Spring.ENEMY_UNITS)

	local newCmds = {}
	local targetIDs = {}
	local somethingWasExcluded = false
	for i = 1, #areaUnits do
		local unitID = areaUnits[i]
		local unitDefID = spGetUnitDefID(unitID)

		if not excludedUnitsDefID[unitDefID] or not spGetUnitNeutral(unitID) then
			if cmdID == CMD_ATTACK then
				targetIDs[#targetIDs + 1] = unitID
			else
				addNewCommand(newCmds, unitID, cmdOpts, cmdID, reissueOpts)
			end
		else
			somethingWasExcluded = true
		end
	end
	if #targetIDs > 0 and somethingWasExcluded then
		-- The command limiter excludes walls already and splits what batching cannot reduce.
		if not compactAttack and #selected * #targetIDs > COMMAND_LIMIT then
			return false
		end
		local commandInsert = WG and WG.CommandInsert
		if commandInsert then
			local orders = {}
			for i, targetID in ipairs(targetIDs) do
				orders[i] = { targetID }
			end
			if commandInsert.GiveOrders(cmdID, cmdParams, cmdOpts, { { units = selected, orders = orders } }) then
				return true
			end
		end
		if cmdOpts.shift and cmdOpts.meta then
			local assignments = splitRivers(selected, targetIDs, spGetUnitPosition, sortClosestToUnits, #selected)
			for _, unitID in ipairs(selected) do
				sendAttackOrders({ unitID }, assignments[unitID], cmdOpts)
			end
		else
			sendAttackOrders(selected, targetIDs, cmdOpts)
		end
		return true
	end
	if #newCmds > 0 and somethingWasExcluded then
		Spring.GiveOrderArrayToUnitArray(selected, newCmds)
		return true
	end
end
