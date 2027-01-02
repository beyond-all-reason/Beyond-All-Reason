-- NETMSG_AICOMMANDS carries one source array and one command array.
local packetLimit, fixedBytes, sourceBytes = 8192, 17, 2
local packets = {
	paramBytes = 4,
	preferredSourceBatchSize = 256,
}

function packets.commandBytes(sourceCount)
	return packetLimit - fixedBytes - sourceBytes * sourceCount
end

-- Shift and Meta depend on the command and its position in the queue.
function packets.baseOptions(options)
	return (options.ctrl and CMD.OPT_CTRL or 0)
		+ (options.alt and CMD.OPT_ALT or 0)
		+ (options.right and CMD.OPT_RIGHT or 0)
end

return packets
