local NearestNeighborOrder = require("common/nearest_neighbor_order")

local function orderedQueue(originX, originY, pointX, pointY, tieBreak, pointCount)
	local origin = nil
	if originX ~= nil and originY ~= nil then
		origin = {
			x = originX,
			y = originY,
		}
	end
	local result = NearestNeighborOrder.orderNearestNeighbor({
		origin = origin,
		points = {
			x = pointX,
			y = pointY,
			count = pointCount or #pointX,
		},
		tieBreak = tieBreak,
	})
	return result.queue
end

describe("nearest_neighbor_order", function()
	it("walks to the nearest remaining point", function()
		local queue = orderedQueue(0, 0, { 10, 1, 4 }, { 0, 0, 0 })
		assert.are.same({ 2, 3, 1 }, queue)
	end)

	it("starts at the lowest tie break when there is no origin", function()
		local queue = orderedQueue(nil, nil, { 0, 10, 3 }, { 0, 0, 0 }, { 30, 10, 20 })
		assert.are.same({ 2, 3, 1 }, queue)
	end)

	it("breaks an equal distance toward the lower tie break", function()
		local queue = orderedQueue(0, 0, { 5, -5 }, { 0, 0 }, { 8, 2 })
		assert.are.equal(2, queue[1])
	end)

	it("leaves a point with no coordinates until a position can be measured", function()
		local queue = orderedQueue(0, 0, { nil, 4, 1 }, { nil, 0, 0 }, { 1, 50, 40 }, 3)
		assert.are.same({ 3, 2, 1 }, queue)
	end)

	it("returns an empty order for no points", function()
		local result = NearestNeighborOrder.orderNearestNeighbor({
			points = {
				x = {},
				y = {},
				count = 0,
			},
		})
		assert.are.same({}, result.queue)
		assert.are.equal(0, result.totalOrders)
	end)
end)
