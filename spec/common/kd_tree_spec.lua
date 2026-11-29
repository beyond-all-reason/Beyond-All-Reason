local KdTree = require("common/kd_tree")

local function points(pointX, pointY, pointCount)
	return {
		x = pointX,
		y = pointY,
		count = pointCount,
	}
end

local function bruteNearest(pointX, pointY, pointCount, claimed, originX, originY, acceptPoint)
	local bestDistance = math.huge
	local bestPointIndex = nil
	for pointIndex = 1, pointCount do
		if not claimed[pointIndex] and (acceptPoint == nil or acceptPoint(pointIndex)) then
			local offsetX = pointX[pointIndex] - originX
			local offsetY = pointY[pointIndex] - originY
			local distance = offsetX * offsetX + offsetY * offsetY
			if
				bestPointIndex == nil
				or distance < bestDistance
				or (distance == bestDistance and pointIndex < bestPointIndex)
			then
				bestDistance = distance
				bestPointIndex = pointIndex
			end
		end
	end
	return bestPointIndex, bestDistance
end

local function gridPoints()
	local pointX = {}
	local pointY = {}
	local pointCount = 0
	for column = 0, 19 do
		for row = 0, 19 do
			pointCount = pointCount + 1
			pointX[pointCount] = column * 10 + (row % 3) * 0.1
			pointY[pointCount] = row * 10 + (column % 5) * 0.25
		end
	end
	return pointX, pointY, pointCount
end

describe("kd_tree", function()
	describe("buildKdTree", function()
		it("matches a linear scan for nearest, including claims", function()
			local pointX, pointY, pointCount = gridPoints()
			local tree = KdTree.buildKdTree(points(pointX, pointY, pointCount))
			local claimed = {}
			local origins = {
				{ -25, -25 },
				{ 0, 0 },
				{ 95, 5 },
				{ 47, 188 },
				{ 200, 20 },
				{ 33.2, 71.4 },
			}
			for originIndex = 1, #origins do
				local originX = origins[originIndex][1]
				local originY = origins[originIndex][2]
				local treePoint, treeDistance = tree.nearest(originX, originY)
				local brutePoint, bruteDistance = bruteNearest(pointX, pointY, pointCount, claimed, originX, originY)
				assert.are.equal(brutePoint, treePoint)
				assert.are.equal(bruteDistance, treeDistance)
			end
			local claimedTotal = 0
			for pointIndex = 1, pointCount, 7 do
				tree.claim(pointIndex)
				claimed[pointIndex] = true
				claimedTotal = claimedTotal + 1
			end
			assert.are.equal(pointCount - claimedTotal, tree.unclaimedCount())
			for originIndex = 1, #origins do
				local originX = origins[originIndex][1]
				local originY = origins[originIndex][2]
				local treePoint, treeDistance = tree.nearest(originX, originY)
				local brutePoint, bruteDistance = bruteNearest(pointX, pointY, pointCount, claimed, originX, originY)
				assert.are.equal(brutePoint, treePoint)
				assert.are.equal(bruteDistance, treeDistance)
			end
			tree.unclaim(1)
			claimed[1] = nil
			local restoredPoint = tree.nearest(0, 0)
			local bruteRestored = bruteNearest(pointX, pointY, pointCount, claimed, 0, 0)
			assert.are.equal(bruteRestored, restoredPoint)
			tree.resetClaims()
			local resetPoint = tree.nearest(0, 0)
			local bruteReset = bruteNearest(pointX, pointY, pointCount, {}, 0, 0)
			assert.are.equal(bruteReset, resetPoint)
			assert.are.equal(pointCount, tree.unclaimedCount())
		end)

		it("skips points rejected by the acceptor and keeps the nearer accepted point", function()
			local pointX = { 0, 1, 5, 9 }
			local pointY = { 0, 0, 0, 0 }
			local tree = KdTree.buildKdTree(points(pointX, pointY, 4))
			local function acceptPoint(pointIndex)
				return pointIndex ~= 2 and pointIndex ~= 3
			end
			local pointIndex, distance = tree.nearest(2, 0, acceptPoint)
			assert.are.equal(1, pointIndex)
			assert.are.equal(4, distance)
		end)

		it("breaks distance ties toward the lower point index", function()
			local pointX = { 5, -5 }
			local pointY = { 0, 0 }
			local tree = KdTree.buildKdTree(points(pointX, pointY, 2))
			local pointIndex = tree.nearest(0, 0)
			assert.are.equal(1, pointIndex)
		end)

		it("returns nil when every point is claimed", function()
			local tree = KdTree.buildKdTree(points({ 1, 2 }, { 0, 0 }, 2))
			tree.claim(1)
			tree.claim(2)
			assert.is_nil(tree.nearest(0, 0))
			assert.are.equal(0, tree.unclaimedCount())
		end)

		it("finds the nearest point when many points share a coordinate", function()
			local pointX = {}
			local pointY = {}
			local pointCount = 80
			for pointIndex = 1, pointCount - 1 do
				pointX[pointIndex] = 4
				pointY[pointIndex] = 4
			end
			pointX[pointCount] = 100
			pointY[pointCount] = 4
			local tree = KdTree.buildKdTree(points(pointX, pointY, pointCount))
			assert.are.equal(1, tree.nearest(4, 4))
			assert.are.equal(pointCount, tree.nearest(100, 4))
			assert.are.equal(pointCount, tree.nearest(70, 4))
			tree.claim(pointCount)
			assert.are.equal(1, tree.nearest(70, 4))
		end)

		it("returns nil for an empty tree", function()
			local tree = KdTree.buildKdTree(points({}, {}, 0))
			assert.is_nil(tree.nearest(0, 0))
			assert.are.equal(0, tree.unclaimedCount())
		end)
	end)
end)
