--------------------------------------------------------------------------------
-- commands.lua ----------------------------------------------------------------

local bit_and = math.bit_and
local modf = math.modf

local spGetActiveCmdDesc = Spring.GetActiveCmdDesc
local spGetCmdDescIndex = Spring.GetCmdDescIndex
local spFindUnitCmdDesc = Spring.FindUnitCmdDesc
local spGetUnitCmdDescs = Spring.GetUnitCmdDescs
local spGetUnitCommandCount = Spring.GetUnitCommandCount
local spGetUnitCurrentCommand = Spring.GetUnitCurrentCommand
local spGiveOrderToUnit = Spring.GiveOrderToUnit

local CMD_INSERT = CMD.INSERT

local OPT_INTERNAL = CMD.OPT_INTERNAL
local OPT_ALT = CMD.OPT_ALT
local OPT_CTRL = CMD.OPT_CTRL
local OPT_META = CMD.OPT_META
local OPT_RIGHT = CMD.OPT_RIGHT
local OPT_SHIFT = CMD.OPT_SHIFT

local CMDTYPE_ICON_MODE = CMDTYPE.ICON_MODE

local function packInsertParams(cmdID, cmdParams, cmdOptions, cmdIndex)
	for i = #cmdParams, 1, -1 do
		cmdParams[i + 3] = cmdParams[i]
	end
	cmdParams[1], cmdParams[2], cmdParams[3] = cmdIndex, cmdID, cmdOptions.coded
	return cmdParams
end

-- Module functions ------------------------------------------------------------

---Unpack the inner command from the params of a `CMD_INSERT`.
---@param cmdParams [number, number, number, number...]
---@return integer tagOrPos The command tag value or, when `CMD.OPT_ALT` is true, the queue position. See CCommandAI::ExecuteInsert.
---@return CMD innerCommand
---@return CommandOptions innerOptions
local function unpackInsertParams(cmdParams)
	-- tag/pos has no rounding rule; the engine truncates the inner command; the inner options are a bit set:
	local tagOrPos, innerCommand, innerOptionBits = cmdParams[1], modf(cmdParams[2]), cmdParams[3]

	-- Update in-place, and assume n >= 3:
	local n = #cmdParams
	for i = 1, n - 3 do
		cmdParams[i] = cmdParams[i + 3]
	end
	cmdParams[n] = nil
	cmdParams[n - 1] = nil
	cmdParams[n - 2] = nil

	local band = bit_and
	local innerOptions = {
		coded = innerOptionBits,
		keepheight = CMD.OPT_KEEP_HEIGHT and 0 ~= band(innerOptionBits, CMD.OPT_KEEP_HEIGHT),
		internal = 0 ~= band(innerOptionBits, OPT_INTERNAL),
		alt = 0 ~= band(innerOptionBits, OPT_ALT),
		ctrl = 0 ~= band(innerOptionBits, OPT_CTRL),
		meta = 0 ~= band(innerOptionBits, OPT_META),
		right = 0 ~= band(innerOptionBits, OPT_RIGHT),
		shift = 0 ~= band(innerOptionBits, OPT_SHIFT),
	}

	---@diagnostic disable-next-line:return-type-mismatch -- OK: CMD/number
	return tagOrPos, innerCommand, innerOptions
end

---Efficiently repack a command's `cmdParams` table in-place to use with `CMD_INSERT`.
---@param unitID UnitID
---@param cmdID integer|CMD
---@param cmdParams number[]|CMD[]
---@param cmdOptions CommandOptions
---@param cmdTag integer
---@param insertOptions CommandOptions|integer
local function giveInsertOrderToUnit(unitID, cmdID, cmdParams, cmdOptions, cmdTag, insertOptions)
	packInsertParams(cmdID, cmdParams, cmdOptions, cmdTag)
	spGiveOrderToUnit(unitID, CMD_INSERT, cmdParams, insertOptions)
end

---Resend a modified command, repacking its `cmdParams` table if it was an inserted command.
---@param unitID UnitID
---@param cmdID integer|CMD
---@param cmdParams number[]|CMD[]
---@param cmdOptions CommandOptions
---@param cmdTag integer
---@param fromInsert CommandOptions
local function reissueOrder(unitID, cmdID, cmdParams, cmdOptions, cmdTag, fromInsert)
	if fromInsert then
		giveInsertOrderToUnit(unitID, cmdID, cmdParams, cmdOptions, cmdTag, fromInsert.coded)
	else
		spGiveOrderToUnit(unitID, cmdID, cmdParams, cmdOptions)
	end
end

---Whether a command is processed immediately or placed in the command queue.
---
---NB: queueing is default `true`: /Sim/Units/CommandAI/CommandDescription.h.
local function isQueueingCommand(cmdID)
	local cmdIndex = spGetCmdDescIndex(cmdID)
	if cmdIndex then
		local cmdDescription = spGetActiveCmdDesc(cmdIndex)
		if cmdDescription then
			return cmdDescription.queueing -- TODO: It should be sufficient to check this.
				or cmdDescription.type ~= CMDTYPE_ICON_MODE -- But it is not so do this.
		end
	end
	return false
end

---Whether a command is processed immediately or placed in the command queue.
---
---NB: queueing is default `true`: /Sim/Units/CommandAI/CommandDescription.h.
local function isQueuingUnitCommand(unitID, cmdID)
	local cmdIndex = spFindUnitCmdDesc(unitID, cmdID)
	if not cmdIndex then
		return false
	end
	local cmdDesc = spGetUnitCmdDescs(unitID, cmdIndex, cmdIndex)[1]
	return cmdDesc.queueing and cmdDesc.type == CMDTYPE_ICON_MODE
end

---Test a command for its anticipated position in the unit's command queue.
---@param unitID UnitID
---@param tagOrIndex integer
---@param options CommandOptions
---@param insertOptions CommandOptions?
local function isEnqueuedFirst(unitID, command, tagOrIndex, options, insertOptions)
	if insertOptions ~= nil then
		if not insertOptions.alt then
			if insertOptions.right then
				return false
			end
			local _, _, tag = spGetUnitCurrentCommand(unitID)
			return tag == tagOrIndex
		else
			local count = spGetUnitCommandCount(unitID)
			if count == 0 then
				return true
			end
			local index = modf(tagOrIndex)
			return (index >= 0 and index or count + index + 1) <= 0
		end
	end

	if not isQueuingUnitCommand(unitID, command) then
		return true -- cannot enqueue ~= processes immediately, but we can pretend
	end

	if not options.shift or spGetUnitCommandCount(unitID) == 0 then
		return true
	end

	return false
end

-- Export module ---------------------------------------------------------------

return {
	UnpackInsertParams = unpackInsertParams,
	GiveInsertOrderToUnit = giveInsertOrderToUnit,
	ReissueOrder = reissueOrder,
	IsQueueingCommand = isQueueingCommand,
	IsQueuingUnitCommand = isQueuingUnitCommand,
	IsEnqueuedFirst = isEnqueuedFirst,
}
