local mathFloor = math.floor
local mathHuge = math.huge

local AXIS_X = 1
local AXIS_Y = 2
local NO_NODE = 0
local NO_POINT = 0

local function coordinateLess(pointIndexA, pointIndexB, axis, pointX, pointY)
	local coordinateA = pointX[pointIndexA]
	local coordinateB = pointX[pointIndexB]
	if axis == AXIS_Y then
		coordinateA = pointY[pointIndexA]
		coordinateB = pointY[pointIndexB]
	end
	if coordinateA == coordinateB then
		return pointIndexA < pointIndexB
	end
	return coordinateA < coordinateB
end

local function siftDown(indexOrder, startIndex, count, rootOffset, axis, pointX, pointY)
	while true do
		local leftOffset = rootOffset * 2 + 1
		if leftOffset >= count then
			return
		end
		local largestOffset = rootOffset
		local largestIndex = startIndex + largestOffset
		local leftIndex = startIndex + leftOffset
		if coordinateLess(indexOrder[largestIndex], indexOrder[leftIndex], axis, pointX, pointY) then
			largestOffset = leftOffset
			largestIndex = leftIndex
		end
		local rightOffset = leftOffset + 1
		if rightOffset < count then
			local rightIndex = startIndex + rightOffset
			if coordinateLess(indexOrder[largestIndex], indexOrder[rightIndex], axis, pointX, pointY) then
				largestOffset = rightOffset
			end
		end
		if largestOffset == rootOffset then
			return
		end
		local rootIndex = startIndex + rootOffset
		local swapIndex = startIndex + largestOffset
		local swappedPoint = indexOrder[rootIndex]
		indexOrder[rootIndex] = indexOrder[swapIndex]
		indexOrder[swapIndex] = swappedPoint
		rootOffset = largestOffset
	end
end

local function sortSlice(indexOrder, startIndex, endIndex, axis, pointX, pointY)
	local count = endIndex - startIndex + 1
	if count < 2 then
		return
	end
	for rootOffset = mathFloor(count / 2) - 1, 0, -1 do
		siftDown(indexOrder, startIndex, count, rootOffset, axis, pointX, pointY)
	end
	for lastOffset = count - 1, 1, -1 do
		local startValue = indexOrder[startIndex]
		indexOrder[startIndex] = indexOrder[startIndex + lastOffset]
		indexOrder[startIndex + lastOffset] = startValue
		siftDown(indexOrder, startIndex, lastOffset, 0, axis, pointX, pointY)
	end
end

local function noop() end

local function nearestNone()
	return nil
end

local function countNone()
	return 0
end

local function emptySpatialIndex()
	return {
		nearest = nearestNone,
		claim = noop,
		unclaim = noop,
		resetClaims = noop,
		unclaimedCount = countNone,
	}
end

local function readPoints(points)
	if points == nil then
		return nil, nil, 0
	end
	local pointX = points.x
	local pointY = points.y
	local pointCount = points.count
	if pointCount == nil then
		pointCount = pointX and #pointX or 0
	end
	return pointX, pointY, pointCount
end

local function buildKdTree(points)
	local pointX, pointY, pointCount = readPoints(points)
	if pointCount < 1 then
		return emptySpatialIndex()
	end

	local indexOrder = {}
	for pointIndex = 1, pointCount do
		indexOrder[pointIndex] = pointIndex
	end

	local nodePointIndex = {}
	local nodeLeft = {}
	local nodeRight = {}
	local nodeParent = {}
	local nodeAxis = {}
	local nodeSplit = {}
	local nodeUnclaimed = {}
	local nodeSubtree = {}
	local nodeClaimed = {}
	local nodeByPoint = {}
	local stackNode = {}
	local stackPhase = {}
	local nodeCount = 0

	local function buildRange(startIndex, endIndex, axis)
		if startIndex > endIndex then
			return NO_NODE
		end
		sortSlice(indexOrder, startIndex, endIndex, axis, pointX, pointY)
		local medianOffset = mathFloor((endIndex - startIndex) / 2)
		local medianIndex = startIndex + medianOffset
		local pointIndex = indexOrder[medianIndex]
		local splitCoordinate = pointX[pointIndex]
		local nextAxis = AXIS_Y
		if axis == AXIS_Y then
			splitCoordinate = pointY[pointIndex]
			nextAxis = AXIS_X
		end
		nodeCount = nodeCount + 1
		local node = nodeCount
		nodePointIndex[node] = pointIndex
		nodeByPoint[pointIndex] = node
		nodeAxis[node] = axis
		nodeSplit[node] = splitCoordinate
		nodeClaimed[node] = false
		nodeParent[node] = NO_NODE
		nodeLeft[node] = NO_NODE
		nodeRight[node] = NO_NODE
		local leftNode = buildRange(startIndex, medianIndex - 1, nextAxis)
		local rightNode = buildRange(medianIndex + 1, endIndex, nextAxis)
		nodeLeft[node] = leftNode
		nodeRight[node] = rightNode
		local subtree = 1
		if leftNode ~= NO_NODE then
			nodeParent[leftNode] = node
			subtree = subtree + nodeSubtree[leftNode]
		end
		if rightNode ~= NO_NODE then
			nodeParent[rightNode] = node
			subtree = subtree + nodeSubtree[rightNode]
		end
		nodeSubtree[node] = subtree
		nodeUnclaimed[node] = subtree
		return node
	end

	local root = buildRange(1, pointCount, AXIS_X)
	local activeStateBase = 0
	local claimStateCount = 1

	local function adjustUnclaimed(node, delta)
		while node ~= NO_NODE do
			local slot = activeStateBase + node
			nodeUnclaimed[slot] = nodeUnclaimed[slot] + delta
			node = nodeParent[node]
		end
	end

	local function claim(pointIndex)
		local node = nodeByPoint[pointIndex]
		if node == nil or nodeClaimed[activeStateBase + node] then
			return false
		end
		nodeClaimed[activeStateBase + node] = true
		adjustUnclaimed(node, -1)
		return true
	end

	local function unclaim(pointIndex)
		local node = nodeByPoint[pointIndex]
		if node == nil or not nodeClaimed[activeStateBase + node] then
			return
		end
		nodeClaimed[activeStateBase + node] = false
		adjustUnclaimed(node, 1)
	end

	local function resetClaims()
		for stateIndex = 1, claimStateCount do
			local stateBase = (stateIndex - 1) * nodeCount
			for node = 1, nodeCount do
				local slot = stateBase + node
				nodeClaimed[slot] = false
				nodeUnclaimed[slot] = nodeSubtree[node]
			end
		end
	end

	local function unclaimedCount()
		return nodeUnclaimed[activeStateBase + root] or 0
	end

	local function nearest(originX, originY, acceptPoint)
		if root == NO_NODE or nodeUnclaimed[activeStateBase + root] == 0 then
			return nil
		end
		local bestDistance = mathHuge
		local bestPointIndex = NO_POINT
		local stackSize = 1
		local visitCount = 0
		local visitCap = pointCount * 3 + 4
		local stateBase = activeStateBase
		stackNode[1] = root
		stackPhase[1] = 0
		while stackSize > 0 do
			visitCount = visitCount + 1
			if visitCount > visitCap then
				break
			end
			local node = stackNode[stackSize]
			local phase = stackPhase[stackSize]
			if node == NO_NODE or nodeUnclaimed[stateBase + node] == 0 then
				stackSize = stackSize - 1
			elseif phase == 0 then
				if not nodeClaimed[stateBase + node] then
					local pointIndex = nodePointIndex[node]
					if acceptPoint == nil or acceptPoint(pointIndex) then
						local offsetX = pointX[pointIndex] - originX
						local offsetY = pointY[pointIndex] - originY
						local distance = offsetX * offsetX + offsetY * offsetY
						if
							bestPointIndex == NO_POINT
							or distance < bestDistance
							or (distance == bestDistance and pointIndex < bestPointIndex)
						then
							bestDistance = distance
							bestPointIndex = pointIndex
						end
					end
				end
				stackPhase[stackSize] = 1
				local originCoordinate = originX
				if nodeAxis[node] == AXIS_Y then
					originCoordinate = originY
				end
				local nearNode = nodeLeft[node]
				if originCoordinate > nodeSplit[node] then
					nearNode = nodeRight[node]
				end
				if nearNode ~= NO_NODE and nodeUnclaimed[stateBase + nearNode] > 0 then
					stackSize = stackSize + 1
					stackNode[stackSize] = nearNode
					stackPhase[stackSize] = 0
				end
			else
				local originCoordinate = originX
				if nodeAxis[node] == AXIS_Y then
					originCoordinate = originY
				end
				local splitCoordinate = nodeSplit[node]
				local farNode = nodeRight[node]
				if originCoordinate > splitCoordinate then
					farNode = nodeLeft[node]
				end
				local planeOffset = originCoordinate - splitCoordinate
				local planeDistance = planeOffset * planeOffset
				stackSize = stackSize - 1
				if planeDistance <= bestDistance and farNode ~= NO_NODE and nodeUnclaimed[stateBase + farNode] > 0 then
					stackSize = stackSize + 1
					stackNode[stackSize] = farNode
					stackPhase[stackSize] = 0
				end
			end
		end
		if bestPointIndex == NO_POINT then
			return nil
		end
		return bestPointIndex, bestDistance
	end

	local function useClaimState(state)
		activeStateBase = (state - 1) * nodeCount
	end

	local function addClaimState()
		claimStateCount = claimStateCount + 1
		local stateBase = (claimStateCount - 1) * nodeCount
		for node = 1, nodeCount do
			nodeClaimed[stateBase + node] = false
			nodeUnclaimed[stateBase + node] = nodeSubtree[node]
		end
		return claimStateCount
	end

	local function nearestInState(state, originX, originY, acceptPoint)
		local previousBase = activeStateBase
		useClaimState(state)
		local pointIndex, distance = nearest(originX, originY, acceptPoint)
		activeStateBase = previousBase
		return pointIndex, distance
	end

	local function claimInState(state, pointIndex)
		local previousBase = activeStateBase
		useClaimState(state)
		local claimedNow = claim(pointIndex)
		activeStateBase = previousBase
		return claimedNow
	end

	return {
		nearest = nearest,
		claim = claim,
		unclaim = unclaim,
		resetClaims = resetClaims,
		unclaimedCount = unclaimedCount,
		addClaimState = addClaimState,
		nearestInState = nearestInState,
		claimInState = claimInState,
	}
end

return {
	buildKdTree = buildKdTree,
}
