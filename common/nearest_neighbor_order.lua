local mathHuge = math.huge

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

local function orderNearestNeighbor(request)
	local queue = {}
	if request == nil then
		return {
			queue = queue,
			totalOrders = 0,
		}
	end
	local pointX, pointY, pointCount = readPoints(request.points)
	if pointCount < 1 then
		return {
			queue = queue,
			totalOrders = 0,
		}
	end
	local tieBreak = request.tieBreak
	local origin = request.origin
	local used = {}
	local hasCursor = origin ~= nil and origin.x ~= nil and origin.y ~= nil
	local cursorX = nil
	local cursorY = nil
	if hasCursor then
		cursorX = origin.x
		cursorY = origin.y
	end
	for orderIndex = 1, pointCount do
		local bestIndex = nil
		local bestDistance = mathHuge
		local bestTie = nil
		for pointIndex = 1, pointCount do
			if not used[pointIndex] then
				local pointTie = pointIndex
				if tieBreak ~= nil then
					pointTie = tieBreak[pointIndex]
				end
				local distance = mathHuge
				local pointXValue = pointX[pointIndex]
				local pointYValue = pointY[pointIndex]
				if hasCursor and pointXValue ~= nil and pointYValue ~= nil then
					local offsetX = pointXValue - cursorX
					local offsetY = pointYValue - cursorY
					distance = offsetX * offsetX + offsetY * offsetY
				end
				if bestIndex == nil or distance < bestDistance or (distance == bestDistance and pointTie < bestTie) then
					bestDistance = distance
					bestIndex = pointIndex
					bestTie = pointTie
				end
			end
		end
		used[bestIndex] = true
		queue[orderIndex] = bestIndex
		local chosenX = pointX[bestIndex]
		local chosenY = pointY[bestIndex]
		if chosenX ~= nil and chosenY ~= nil then
			cursorX = chosenX
			cursorY = chosenY
			hasCursor = true
		end
	end
	return {
		queue = queue,
		totalOrders = pointCount,
	}
end

return {
	orderNearestNeighbor = orderNearestNeighbor,
}
