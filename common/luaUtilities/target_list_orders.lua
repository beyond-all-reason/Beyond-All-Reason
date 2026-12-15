-- Sends ordered target lists without exceeding the engine command packet limit.
-- Both area-command widgets use this path so source batching, Shift-append and
-- Space-prepend keep the same target order.

local CMD_UNIT_SET_TARGETS = GameCMD.UNIT_SET_TARGETS
local CMD_ATTACK_TARGETS = GameCMD.ATTACK_TARGETS

local packets = VFS.Include("common/luaUtilities/command_packets.lua")
local sourceBatchSize = packets.preferredSourceBatchSize
local paramsPerPacket = math.floor(packets.commandBytes(sourceBatchSize) / packets.paramBytes)
local insertCommandParamCount = 3

local function giveTargetList(listCommandID, selectedUnits, targetIDs, options, giveOrderToUnitArray)
	if not listCommandID or #targetIDs == 0 then
		return false
	end

	local baseCommandOptions = packets.baseOptions(options)
	if options.shift then
		baseCommandOptions = baseCommandOptions + CMD.OPT_SHIFT
	end
	if options.meta and listCommandID == CMD_UNIT_SET_TARGETS then
		baseCommandOptions = baseCommandOptions + CMD.OPT_META
	end

	local prepend = options.meta and not options.shift
	local extraParamCount = prepend and insertCommandParamCount or 0
	local maxTargetsPerPacket = paramsPerPacket - extraParamCount

	local targetChunks = {}
	for firstTargetIndex = 1, #targetIDs, maxTargetsPerPacket do
		local lastTargetIndex = math.min(firstTargetIndex + maxTargetsPerPacket - 1, #targetIDs)
		local targetChunk = {}
		for targetIndex = firstTargetIndex, lastTargetIndex do
			targetChunk[#targetChunk + 1] = targetIDs[targetIndex]
		end
		targetChunks[#targetChunks + 1] = targetChunk
	end

	local function giveTargetChunk(targetChunk, chunkIndex)
		local commandOptions = baseCommandOptions
		if chunkIndex > 1 and not options.shift and (not prepend or listCommandID == CMD_ATTACK_TARGETS) then
			commandOptions = commandOptions + CMD.OPT_SHIFT
		end

		local commandID = listCommandID
		local params = targetChunk
		local outerOptions = commandOptions
		if prepend then
			params = { 0, listCommandID, commandOptions }
			for targetIndex = 1, #targetChunk do
				params[targetIndex + insertCommandParamCount] = targetChunk[targetIndex]
			end
			commandID = CMD.INSERT
			outerOptions = CMD.OPT_ALT
		end

		for firstSourceIndex = 1, #selectedUnits, sourceBatchSize do
			local lastSourceIndex = math.min(firstSourceIndex + sourceBatchSize - 1, #selectedUnits)
			local sourceBatch = {}
			for sourceIndex = firstSourceIndex, lastSourceIndex do
				sourceBatch[#sourceBatch + 1] = selectedUnits[sourceIndex]
			end
			giveOrderToUnitArray(sourceBatch, commandID, params, outerOptions)
		end
	end

	if prepend then
		-- Every insert is placed at queue position zero. Send chunks backwards so
		-- they end up in their original order. Set Target consumes each inserted
		-- command immediately and prepends it; Attack keeps shifted later chunks
		-- adjacent so its controller can combine them.
		for chunkIndex = #targetChunks, 1, -1 do
			giveTargetChunk(targetChunks[chunkIndex], chunkIndex)
		end
	else
		for chunkIndex = 1, #targetChunks do
			giveTargetChunk(targetChunks[chunkIndex], chunkIndex)
		end
	end
	return true
end

return giveTargetList
