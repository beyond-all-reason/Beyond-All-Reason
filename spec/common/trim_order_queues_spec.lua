local TrimOrderQueues = require("common/trim_order_queues")

local function trim(queues, orderBudget, queueCount)
	local result = TrimOrderQueues.trimQueuesToBudget({
		queues = queues,
		queueCount = queueCount,
		orderBudget = orderBudget,
	})
	local countedQueues = queueCount or #queues
	local lengths = {}
	for queueIndex = 1, countedQueues do
		lengths[queueIndex] = queues[queueIndex] and #queues[queueIndex] or 0
	end
	return result, lengths
end

describe("trim_order_queues", function()
	it("leaves queues that already fit the budget", function()
		local queues = {
			{ 1, 2 },
			{ 3 },
		}
		local result, lengths = trim(queues, 4)
		assert.are.equal(3, result.totalOrders)
		assert.is_false(result.trimmed)
		assert.are.equal(queues, result.queues)
		assert.are.same({ 2, 1 }, lengths)
		assert.are.same({ 1, 2 }, queues[1])
	end)

	it("drops the tail of the longest queue and keeps the lower index on a tie", function()
		local queues = {
			{ 1, 2, 3, 4, 5 },
			{ 6, 7, 8 },
			{ 9, 10, 11, 12, 13 },
		}
		local result, lengths = trim(queues, 10)
		assert.are.equal(10, result.totalOrders)
		assert.is_true(result.trimmed)
		assert.are.equal(queues, result.queues)
		assert.are.same({ 3, 3, 4 }, lengths)
		assert.are.same({ 1, 2, 3 }, queues[1])
		assert.are.same({ 9, 10, 11, 12 }, queues[3])
	end)

	it("clears every queue when the budget is zero", function()
		local queues = {
			{ 1, 2 },
			{ 3 },
		}
		local result, lengths = trim(queues, 0)
		assert.are.equal(0, result.totalOrders)
		assert.is_true(result.trimmed)
		assert.are.same({ 0, 0 }, lengths)
	end)

	it("keeps every order when no budget is given", function()
		local queues = {
			{ 1, 2, 3 },
		}
		local result, lengths = trim(queues, nil)
		assert.are.equal(3, result.totalOrders)
		assert.is_false(result.trimmed)
		assert.are.same({ 3 }, lengths)
	end)

	it("keeps counting queues after a missing one", function()
		local queues = {
			{ 1, 2, 3, 4 },
			nil,
			{ 5, 6, 7 },
		}
		local result, lengths = trim(queues, 4, 3)
		assert.are.equal(4, result.totalOrders)
		assert.is_true(result.trimmed)
		assert.are.same({ 2, 0, 2 }, lengths)
		assert.are.same({ 1, 2 }, queues[1])
		assert.are.same({ 5, 6 }, queues[3])
	end)

	it("ignores a missing queue", function()
		local queues = {
			{ 1, 2, 3, 4 },
		}
		queues[2] = nil
		local result, lengths = trim(queues, 2, 2)
		assert.are.equal(2, result.totalOrders)
		assert.is_true(result.trimmed)
		assert.are.same({ 2, 0 }, lengths)
		assert.is_nil(queues[2])
	end)
end)
