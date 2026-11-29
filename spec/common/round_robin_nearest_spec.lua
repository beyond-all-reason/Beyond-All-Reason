local RoundRobinNearest = require("common/round_robin_nearest")

local function assertNoDuplicateTargets(result)
	for agentIndex = 1, #result.queues do
		local seen = {}
		local targets = result.queues[agentIndex]
		for targetIndex = 1, #targets do
			local assignedTarget = targets[targetIndex]
			assert.is_nil(seen[assignedTarget])
			seen[assignedTarget] = true
		end
	end
end

describe("round_robin_nearest", function()
	describe("assignRoundRobinNearest", function()
		it("gives one unit the closest targets first", function()
			local result = RoundRobinNearest.assignRoundRobinNearest({
				units = { x = { 0 }, y = { 0 } },
				targets = { x = { 10, 1, 4 }, y = { 0, 0, 0 } },
				exclusive = true,
			})
			assert.are.same({ 2, 3, 1 }, result.queues[1])
			assert.are.equal(3, result.totalOrders)
			assert.is_false(result.trimmed)
		end)

		it("splits targets between units standing at opposite ends", function()
			local function assertEndsSplit(targetCount)
				local targetX = {}
				local targetY = {}
				for targetIndex = 1, targetCount do
					targetX[targetIndex] = targetIndex
					targetY[targetIndex] = 0
				end
				local result = RoundRobinNearest.assignRoundRobinNearest({
					units = { x = { 0, targetCount + 1 }, y = { 0, 0 } },
					targets = { x = targetX, y = targetY, count = targetCount },
					exclusive = true,
				})
				assert.are.equal(targetCount, result.totalOrders)
				assert.is_false(result.trimmed)
				assertNoDuplicateTargets(result)
				local leftMax = 0
				local rightMin = targetCount + 1
				for targetIndex = 1, #result.queues[1] do
					local assignedTarget = result.queues[1][targetIndex]
					if assignedTarget > leftMax then
						leftMax = assignedTarget
					end
				end
				for targetIndex = 1, #result.queues[2] do
					local assignedTarget = result.queues[2][targetIndex]
					if assignedTarget < rightMin then
						rightMin = assignedTarget
					end
				end
				assert.is_true(leftMax < rightMin)
				assert.are.equal(math.floor(targetCount / 2), #result.queues[1])
				assert.are.equal(targetCount - #result.queues[1], #result.queues[2])
			end
			assertEndsSplit(8)
			assertEndsSplit(70)
		end)

		it("caps shared targets when the KD-tree path has more units than targets", function()
			local agentCount = 60
			local targetCount = 50
			local agentX = {}
			local agentY = {}
			local targetX = {}
			local targetY = {}
			for agentIndex = 1, agentCount do
				agentX[agentIndex] = agentIndex
				agentY[agentIndex] = 0
			end
			for targetIndex = 1, targetCount do
				targetX[targetIndex] = targetIndex
				targetY[targetIndex] = 0
			end
			local result = RoundRobinNearest.assignRoundRobinNearest({
				units = { x = agentX, y = agentY, count = agentCount },
				targets = { x = targetX, y = targetY, count = targetCount },
				exclusive = true,
			})
			assert.are.equal(agentCount, result.totalOrders)
			assert.is_false(result.trimmed)
			local targetUses = {}
			for agentIndex = 1, agentCount do
				assert.are.equal(1, #result.queues[agentIndex])
				local targetIndex = result.queues[agentIndex][1]
				targetUses[targetIndex] = (targetUses[targetIndex] or 0) + 1
			end
			for targetIndex = 1, targetCount do
				local uses = targetUses[targetIndex] or 0
				assert.is_true(uses <= 2)
				assert.is_true(uses >= 1)
			end
		end)

		it("shares targets when there are more units than targets", function()
			local result = RoundRobinNearest.assignRoundRobinNearest({
				units = { x = { 0, 10, 20 }, y = { 0, 0, 0 } },
				targets = { x = { 0, 20 }, y = { 0, 0 } },
				exclusive = true,
			})
			assert.are.equal(3, result.totalOrders)
			assert.is_false(result.trimmed)
			assert.are.same({ 1 }, result.queues[1])
			assert.are.same({ 2 }, result.queues[3])
			assert.are.equal(1, #result.queues[2])
			assertNoDuplicateTargets(result)
		end)

		it("keeps a compact share for each unit inside the order budget", function()
			local result = RoundRobinNearest.assignRoundRobinNearest({
				units = { x = { 0, 10 }, y = { 0, 0 } },
				targets = { x = { 0, 10, 3 }, y = { 0, 0, 0 } },
				orderBudget = 4,
				exclusive = false,
			})
			assert.are.equal(4, result.totalOrders)
			assert.is_false(result.trimmed)
			assertNoDuplicateTargets(result)
			assert.are.same({ 1, 3 }, result.queues[1])
			assert.are.same({ 2, 3 }, result.queues[2])
		end)

		it("does not mark an exact budget fill as trimmed", function()
			local result = RoundRobinNearest.assignRoundRobinNearest({
				units = { x = { 0, 5 }, y = { 0, 0 } },
				targets = { x = { 0, 5 }, y = { 0, 0 } },
				orderBudget = 4,
				exclusive = false,
			})
			assert.are.equal(4, result.totalOrders)
			assert.is_false(result.trimmed)
		end)

		it("skips a nearer target the unit is not allowed to claim", function()
			local result = RoundRobinNearest.assignRoundRobinNearest({
				units = { x = { 0 }, y = { 0 } },
				targets = { x = { 1, 30 }, y = { 0, 0 } },
				exclusive = true,
				canClaim = function(agentIndex, targetIndex)
					return agentIndex == 1 and targetIndex ~= 1
				end,
			})
			assert.are.same({ 2 }, result.queues[1])
			assert.are.equal(1, result.totalOrders)
			assert.is_false(result.trimmed)
		end)

		it("balances a larger exclusive set across the KD-tree path", function()
			local agentCount = 50
			local targetCount = 200
			local agentX = {}
			local agentY = {}
			local targetX = {}
			local targetY = {}
			for agentIndex = 1, agentCount do
				agentX[agentIndex] = agentIndex * 3
				agentY[agentIndex] = (agentIndex % 5) * 2
			end
			for targetIndex = 1, targetCount do
				targetX[targetIndex] = targetIndex * 0.75
				targetY[targetIndex] = (targetIndex % 7) * 1.5
			end
			local result = RoundRobinNearest.assignRoundRobinNearest({
				units = { x = agentX, y = agentY, count = agentCount },
				targets = { x = targetX, y = targetY, count = targetCount },
				exclusive = true,
			})
			assert.are.equal(targetCount, result.totalOrders)
			assert.is_false(result.trimmed)
			assertNoDuplicateTargets(result)
			local seen = {}
			local minimumCount = targetCount
			local maximumCount = 0
			for agentIndex = 1, agentCount do
				local assignedCount = #result.queues[agentIndex]
				if assignedCount < minimumCount then
					minimumCount = assignedCount
				end
				if assignedCount > maximumCount then
					maximumCount = assignedCount
				end
				for orderIndex = 1, assignedCount do
					local targetIndex = result.queues[agentIndex][orderIndex]
					assert.is_nil(seen[targetIndex])
					seen[targetIndex] = true
				end
			end
			assert.is_true(maximumCount - minimumCount <= 1)
			local seenCount = 0
			for targetIndex = 1, targetCount do
				if seen[targetIndex] then
					seenCount = seenCount + 1
				end
			end
			assert.are.equal(targetCount, seenCount)
		end)

		it("stays inside a multi-pass budget without repeating a pair", function()
			local agentCount = 80
			local targetCount = 140
			local agentX = {}
			local agentY = {}
			local targetX = {}
			local targetY = {}
			for agentIndex = 1, agentCount do
				agentX[agentIndex] = (agentIndex % 17) * 11
				agentY[agentIndex] = math.floor(agentIndex / 17) * 13
			end
			for targetIndex = 1, targetCount do
				targetX[targetIndex] = (targetIndex % 19) * 9
				targetY[targetIndex] = math.floor(targetIndex / 19) * 8
			end
			local orderBudget = 1000
			local result = RoundRobinNearest.assignRoundRobinNearest({
				units = { x = agentX, y = agentY, count = agentCount },
				targets = { x = targetX, y = targetY, count = targetCount },
				orderBudget = orderBudget,
				exclusive = false,
			})
			assert.is_true(result.totalOrders <= orderBudget)
			assert.is_true(result.totalOrders >= targetCount)
			assert.is_false(result.trimmed)
			assertNoDuplicateTargets(result)
			local minimumCount = orderBudget
			local maximumCount = 0
			local targetUses = {}
			for agentIndex = 1, agentCount do
				local assignedCount = #result.queues[agentIndex]
				if assignedCount < minimumCount then
					minimumCount = assignedCount
				end
				if assignedCount > maximumCount then
					maximumCount = assignedCount
				end
				local assignedTargets = result.queues[agentIndex]
				for orderIndex = 1, assignedCount do
					local targetIndex = assignedTargets[orderIndex]
					targetUses[targetIndex] = (targetUses[targetIndex] or 0) + 1
				end
			end
			assert.is_true(maximumCount - minimumCount <= 1)
			for targetIndex = 1, targetCount do
				assert.is_true((targetUses[targetIndex] or 0) >= 1)
			end
		end)

		it("covers both clusters with even queues when the cap allows", function()
			local agentCount = 40
			local nearTargetCount = 15
			local farTargetCount = 45
			local targetCount = nearTargetCount + farTargetCount
			local agentX = {}
			local agentY = {}
			local targetX = {}
			local targetY = {}
			for agentIndex = 1, agentCount do
				agentX[agentIndex] = (agentIndex % 5) * 2
				agentY[agentIndex] = math.floor(agentIndex / 5) * 2
			end
			for targetIndex = 1, nearTargetCount do
				targetX[targetIndex] = targetIndex % 4
				targetY[targetIndex] = math.floor(targetIndex / 4)
			end
			for targetIndex = 1, farTargetCount do
				local pointIndex = nearTargetCount + targetIndex
				targetX[pointIndex] = 800 + (targetIndex % 9) * 40
				targetY[pointIndex] = math.floor(targetIndex / 9) * 40
			end
			local orderBudget = 150
			local result = RoundRobinNearest.assignRoundRobinNearest({
				units = { x = agentX, y = agentY, count = agentCount },
				targets = { x = targetX, y = targetY, count = targetCount },
				orderBudget = orderBudget,
				exclusive = false,
			})
			assert.is_true(result.totalOrders <= orderBudget)
			assert.is_true(result.totalOrders >= targetCount)
			assert.is_false(result.trimmed)
			assertNoDuplicateTargets(result)
			local targetUses = {}
			local minimumCount = orderBudget
			local maximumCount = 0
			for agentIndex = 1, agentCount do
				local assignedTargets = result.queues[agentIndex]
				local assignedCount = #assignedTargets
				if assignedCount < minimumCount then
					minimumCount = assignedCount
				end
				if assignedCount > maximumCount then
					maximumCount = assignedCount
				end
				for orderIndex = 1, assignedCount do
					local targetIndex = assignedTargets[orderIndex]
					targetUses[targetIndex] = (targetUses[targetIndex] or 0) + 1
				end
			end
			assert.is_true(maximumCount - minimumCount <= 1)
			for targetIndex = 1, targetCount do
				assert.is_true((targetUses[targetIndex] or 0) >= 1)
			end
		end)

		it("sends co-located units through the near cluster before the far one", function()
			local nearCount = 6
			local farCount = 6
			local targetX = {}
			local targetY = {}
			for targetIndex = 1, nearCount do
				targetX[targetIndex] = targetIndex
				targetY[targetIndex] = 0
			end
			for targetIndex = 1, farCount do
				targetX[nearCount + targetIndex] = 1000 + targetIndex
				targetY[nearCount + targetIndex] = 0
			end
			local result = RoundRobinNearest.assignRoundRobinNearest({
				units = { x = { 0, 1 }, y = { 0, 0 } },
				targets = { x = targetX, y = targetY },
				exclusive = true,
			})
			assert.are.equal(nearCount + farCount, result.totalOrders)
			assert.is_false(result.trimmed)
			assertNoDuplicateTargets(result)
			for agentIndex = 1, 2 do
				local assignedTargets = result.queues[agentIndex]
				local hasNearTarget = false
				local hasFarTarget = false
				local seenFarTarget = false
				assert.are.equal(nearCount, #assignedTargets)
				for orderIndex = 1, #assignedTargets do
					if assignedTargets[orderIndex] <= nearCount then
						hasNearTarget = true
						assert.is_false(seenFarTarget)
					else
						hasFarTarget = true
						seenFarTarget = true
					end
				end
				assert.is_true(hasNearTarget)
				assert.is_true(hasFarTarget)
			end
		end)

		it("keeps the closest targets when there are more targets than the budget", function()
			local result = RoundRobinNearest.assignRoundRobinNearest({
				units = { x = { 0, 0 }, y = { 0, 0 } },
				targets = { x = { 1, 2, 100, 101 }, y = { 0, 0, 0, 0 } },
				orderBudget = 2,
				exclusive = false,
			})
			local issued = {}
			assert.are.equal(2, result.totalOrders)
			assert.is_true(result.trimmed)
			for agentIndex = 1, 2 do
				local assignedTargets = result.queues[agentIndex]
				for orderIndex = 1, #assignedTargets do
					local targetIndex = assignedTargets[orderIndex]
					issued[targetIndex] = true
					assert.is_true(targetIndex <= 2)
				end
			end
			assert.is_true(issued[1] == true)
			assert.is_true(issued[2] == true)
		end)

		it("marks the budget trimmed when targets are left without an order", function()
			local result = RoundRobinNearest.assignRoundRobinNearest({
				units = { x = { 0, 10, 20, 30 }, y = { 0, 0, 0, 0 } },
				targets = { x = { 0, 10, 20, 30, 40, 50 }, y = { 0, 0, 0, 0, 0, 0 } },
				orderBudget = 3,
				exclusive = false,
			})
			assert.are.equal(3, result.totalOrders)
			assert.is_true(result.trimmed)
		end)

		it("returns empty assignments when there is nothing to assign", function()
			local result = RoundRobinNearest.assignRoundRobinNearest({
				units = { x = {}, y = {} },
				targets = { x = { 1 }, y = { 1 } },
			})
			assert.are.equal(0, result.totalOrders)
			assert.is_false(result.trimmed)
			local budgetResult = RoundRobinNearest.assignRoundRobinNearest({
				units = { x = { 0 }, y = { 0 } },
				targets = { x = { 1, 2 }, y = { 0, 0 } },
				orderBudget = 0,
			})
			assert.are.equal(0, budgetResult.totalOrders)
			assert.is_true(budgetResult.trimmed)
			assert.are.same({}, budgetResult.queues[1])
		end)
	end)
end)
