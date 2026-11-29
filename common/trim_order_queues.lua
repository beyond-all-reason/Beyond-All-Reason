local function trimResult(queues, totalOrders, trimmed)
	return {
		queues = queues,
		totalOrders = totalOrders,
		trimmed = trimmed == true,
	}
end

local function trimQueuesToBudget(request)
	if request == nil then
		return trimResult({}, 0, false)
	end
	local queues = request.queues or {}
	local queueCount = request.queueCount
	if queueCount == nil then
		queueCount = #queues
	end
	local orderCounts = {}
	local totalOrders = 0
	for queueIndex = 1, queueCount do
		local queue = queues[queueIndex]
		local orderCount = 0
		if queue ~= nil then
			orderCount = #queue
		end
		orderCounts[queueIndex] = orderCount
		totalOrders = totalOrders + orderCount
	end
	local orderBudget = request.orderBudget
	if orderBudget == nil then
		return trimResult(queues, totalOrders, false)
	end
	if orderBudget < 0 then
		orderBudget = 0
	end
	if totalOrders <= orderBudget then
		return trimResult(queues, totalOrders, false)
	end
	local excessOrders = totalOrders - orderBudget
	while excessOrders > 0 do
		local longestQueueIndex = 1
		for queueIndex = 2, queueCount do
			if orderCounts[queueIndex] > orderCounts[longestQueueIndex] then
				longestQueueIndex = queueIndex
			end
		end
		if orderCounts[longestQueueIndex] < 1 then
			break
		end
		orderCounts[longestQueueIndex] = orderCounts[longestQueueIndex] - 1
		excessOrders = excessOrders - 1
	end
	local keptOrders = 0
	for queueIndex = 1, queueCount do
		local queue = queues[queueIndex]
		local keepCount = orderCounts[queueIndex]
		keptOrders = keptOrders + keepCount
		if queue ~= nil then
			for orderIndex = keepCount + 1, #queue do
				queue[orderIndex] = nil
			end
		end
	end
	return trimResult(queues, keptOrders, keptOrders < totalOrders)
end

return {
	trimQueuesToBudget = trimQueuesToBudget,
}
