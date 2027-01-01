local packets = VFS.Include("common/luaUtilities/command_packets.lua")

return function(selectedUnits, targetIDs, options, giveOrderArrayToUnitArray)
	if #selectedUnits == 0 or #targetIDs == 0 then
		return false
	end
	local prepend = options.meta and not options.shift
	local baseOptions = packets.baseOptions(options)
	local shiftedOptions = baseOptions + CMD.OPT_SHIFT
	-- IDs and parameter counts are shared by all commands. Replacing a queue
	-- mixes options (first Attack vs shifted tail), costing one byte per command.
	local mixedOptions = not prepend and not options.shift and #targetIDs > 1
	local commandBytes = (prepend and 4 or 1) * packets.paramBytes + (mixedOptions and 1 or 0)
	local sourceBatchSize = #selectedUnits
	if commandBytes * #targetIDs > packets.commandBytes(sourceBatchSize) then
		sourceBatchSize = math.min(sourceBatchSize, packets.preferredSourceBatchSize)
	end
	local commandsPerPacket = math.floor(packets.commandBytes(sourceBatchSize) / commandBytes)

	for firstSource = 1, #selectedUnits, sourceBatchSize do
		local sources = {}
		for index = firstSource, math.min(firstSource + sourceBatchSize - 1, #selectedUnits) do
			sources[#sources + 1] = selectedUnits[index]
		end
		for firstCommand = 1, #targetIDs, commandsPerPacket do
			local commands = {}
			for index = firstCommand, math.min(firstCommand + commandsPerPacket - 1, #targetIDs) do
				if prepend then
					-- Every insertion is at zero; reverse the entire sequence, including
					-- packet boundaries, to preserve the requested final queue order.
					commands[#commands + 1] =
						{ CMD.INSERT, { 0, CMD.ATTACK, baseOptions, targetIDs[#targetIDs - index + 1] }, CMD.OPT_ALT }
				else
					local commandOptions = (options.shift or index > 1) and shiftedOptions or baseOptions
					commands[#commands + 1] = { CMD.ATTACK, { targetIDs[index] }, commandOptions }
				end
			end
			giveOrderArrayToUnitArray(sources, commands, false)
		end
	end
	return true
end
