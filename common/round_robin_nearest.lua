local KdTree = VFS.Include("common/kd_tree.lua")

local mathCeil = math.ceil

local GLOBAL_CLAIM_STATE = 1

local buildKdTree = KdTree.buildKdTree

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

local function emptyResult(agentCount, trimmed)
	local queues = {}
	for agentIndex = 1, agentCount do
		queues[agentIndex] = {}
	end
	return {
		queues = queues,
		totalOrders = 0,
		trimmed = trimmed == true,
	}
end

local function assignRoundRobinNearest(request)
	if request == nil then
		return emptyResult(0, false)
	end
	local agentX, agentY, agentCount = readPoints(request.units)
	local targetX, targetY, targetCount = readPoints(request.targets)
	local exclusive = request.exclusive == true
	local canClaim = request.canClaim
	local coverageGoal = agentCount * targetCount
	if exclusive and agentCount > 0 and targetCount > 0 then
		if agentCount > targetCount then
			coverageGoal = agentCount
		else
			coverageGoal = targetCount
		end
	end
	local orderBudget = request.orderBudget
	if orderBudget == nil or orderBudget > coverageGoal then
		orderBudget = coverageGoal
	end
	if orderBudget < 0 then
		orderBudget = 0
	end
	if agentCount < 1 or targetCount < 1 then
		return emptyResult(agentCount, false)
	end
	if orderBudget < 1 then
		return emptyResult(agentCount, coverageGoal > 0)
	end

	local tree = buildKdTree({
		x = targetX,
		y = targetY,
		count = targetCount,
	})
	local unitClaimState = {}
	local claimCount = {}
	local queues = {}
	local orderCounts = {}
	for agentIndex = 1, agentCount do
		unitClaimState[agentIndex] = tree.addClaimState()
		queues[agentIndex] = {}
		orderCounts[agentIndex] = 0
	end
	for targetIndex = 1, targetCount do
		claimCount[targetIndex] = 0
	end
	local claimCap = 1
	if exclusive and agentCount > targetCount then
		claimCap = mathCeil(agentCount / targetCount)
	end
	local totalOrders = 0
	local repeats = false

	local function acceptsTarget(agentIndex, pointIndex)
		if canClaim ~= nil and not canClaim(agentIndex, pointIndex) then
			return false
		end
		if not exclusive then
			return true
		end
		if repeats then
			return claimCount[pointIndex] < claimCap
		end
		return claimCount[pointIndex] == 0
	end

	local function nearestForUnit(agentIndex)
		local claimState = unitClaimState[agentIndex]
		if not exclusive and not repeats then
			claimState = GLOBAL_CLAIM_STATE
		end
		local pointIndex = tree.nearestInState(
			claimState,
			agentX[agentIndex],
			agentY[agentIndex],
			function(candidateIndex)
				return acceptsTarget(agentIndex, candidateIndex)
			end
		)
		return pointIndex
	end

	while totalOrders < orderBudget do
		local chosenAgent = nil
		local chosenCount = nil
		local chosenTarget = nil
		for agentIndex = 1, agentCount do
			local orderCount = orderCounts[agentIndex]
			if orderCount < targetCount and (chosenCount == nil or orderCount < chosenCount) then
				local targetIndex = nearestForUnit(agentIndex)
				if targetIndex ~= nil then
					chosenAgent = agentIndex
					chosenCount = orderCount
					chosenTarget = targetIndex
				end
			end
		end
		if chosenAgent == nil then
			if repeats then
				break
			end
			repeats = true
		else
			local queue = queues[chosenAgent]
			queue[#queue + 1] = chosenTarget
			orderCounts[chosenAgent] = chosenCount + 1
			claimCount[chosenTarget] = claimCount[chosenTarget] + 1
			totalOrders = totalOrders + 1
			tree.claimInState(unitClaimState[chosenAgent], chosenTarget)
			if not exclusive and claimCount[chosenTarget] == 1 then
				tree.claimInState(GLOBAL_CLAIM_STATE, chosenTarget)
			end
		end
	end

	local missedTargets = 0
	for targetIndex = 1, targetCount do
		if claimCount[targetIndex] == 0 then
			missedTargets = missedTargets + 1
		end
	end
	local missedTarget = missedTargets > 0
	local trimmed = totalOrders >= orderBudget and totalOrders < coverageGoal
	if not exclusive then
		trimmed = totalOrders >= orderBudget and missedTarget
	end
	return {
		queues = queues,
		totalOrders = totalOrders,
		trimmed = trimmed,
	}
end

return {
	assignRoundRobinNearest = assignRoundRobinNearest,
}
