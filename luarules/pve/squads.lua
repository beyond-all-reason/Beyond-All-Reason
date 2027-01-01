-- squads.lua ------------------------------------------------------------------
-- What the units of the PvE team do: squads with a role and a target, and the orders for them.
--
-- A squad gets a target in refreshSquad, squadCommanderGiveOrders makes it the goal of the squad and queues the units,
-- and orderUnit gives each one the order of its role. Roles are the rows of squadRoles in the spawn_defs file.

local WorkQueue = require("luarules/gadgets/include/work_queue")

---@param pve PveContext
return function(pve)
	local GetGroundHeight = Spring.GetGroundHeight
	local GetUnitCommandCount = Spring.GetUnitCommandCount
	local GetUnitDefID = Spring.GetUnitDefID
	local GetUnitNeutral = Spring.GetUnitNeutral
	local GetUnitPosition = Spring.GetUnitPosition
	local CMD_FIGHT = CMD.FIGHT
	local CMD_MOVE = CMD.MOVE
	local CMD_RESURRECT = CMD.RESURRECT
	local CMD_STOP = CMD.STOP

	local ipairs = ipairs
	local mRandom = math.random
	local mathMax = math.max
	local mathMin = math.min

	local GOAL_SPREAD = 256 -- elmos around the goal of a squad
	local SCATTERED_DISTANCE = 512 -- elmos from the middle of a squad, along x or z
	local REGROUP_ROLE = "raid" -- what a scattered squad does until it is together
	local MIN_REGROUP_LIFE = 3 -- waves; a squad that has less left goes for its target, together or not
	local FOUGHT_LIFE = 10 -- waves for a squad that fights near its end
	local FOUGHT_TIMEOUT = 60 -- seconds
	local HEAL_JOBS = { CMD_RESURRECT, CMD.CAPTURE, CMD.REPAIR } -- in this order
	local HEAL_CHANCE = 0.75 -- of each job
	local HEAL_RADIUS = 20000 -- elmos
	local HEAL_AGAIN_OFFSET = 512 -- elmos, enough to stay apart where giveOrder moves both places onto the map
	local MAP_MIDDLE_X = Game.mapSizeX * 0.5
	local SHIFT = { "shift" }

	local config = pve.config
	local isStatic, heldUnits = pve.isStatic, pve.heldUnits
	local mobileUnits = pve.mobileUnits
	local squadsTable, unitSquadTable, unitTargetPool = pve.squadsTable, pve.unitSquadTable, pve.unitTargetPool
	local unitCowardCooldown = pve.unitCowardCooldown
	local unitLifetimeResetTimeout = pve.unitLifetimeResetTimeout
	local orderPending = pve.orderPending

	--------------------------------------------------------------------------------
	-- Roles
	--------------------------------------------------------------------------------

	-- By the `order` of a role. Each returns how many orders it gave.
	---@type table<string, fun(unitID: UnitID, x: number, y: number, z: number, hasSquad: boolean): integer>
	local squadOrders = {
		MOVE = function(unitID, x, y, z)
			pve.giveOrder(unitID, CMD_MOVE, x, y, z)
			return 1
		end,
		FIGHT = function(unitID, x, y, z)
			pve.giveOrder(unitID, CMD_FIGHT, x, y, z)
			return 1
		end,
		-- Some of the jobs on the whole map, then everything that can be resurrected, then a fight, or for half of the
		-- units without a squad a move. The engine leaves out what the unit cannot do.
		HEAL = function(unitID, x, y, z, hasSquad)
			local orders = 3
			pve.giveOrder(unitID, CMD_STOP)
			for i = 1, #HEAL_JOBS do
				if mRandom() < HEAL_CHANCE then
					pve.giveOrder(unitID, HEAL_JOBS[i], x, y, z, HEAL_RADIUS, SHIFT)
					orders = orders + 1
				end
			end
			-- Not at the same place: the engine then takes the first one back and drops this one too.
			local againX = x + (x < MAP_MIDDLE_X and HEAL_AGAIN_OFFSET or -HEAL_AGAIN_OFFSET)
			pve.giveOrder(unitID, CMD_RESURRECT, againX, y, z, HEAL_RADIUS, SHIFT)
			local lastOrder = (hasSquad or mRandom() < 0.5) and CMD_FIGHT or CMD_MOVE
			pve.giveOrder(unitID, lastOrder, x, y, z, nil, SHIFT)
			return orders
		end,
	}

	local roleByName, roleOfDef = config.roleByName, config.roleOfDef

	for _, role in ipairs(config.squadRoles) do
		local wrongField = not squadOrders[role.order] and "order"
			or role.target ~= "squad" and role.target ~= "random" and "target"
			or type(role.life) ~= "number" and "life"
			or role.regroup ~= nil and type(role.regroup) ~= "number" and "regroup"
		if wrongField then
			local value = tostring(role[wrongField])
			error(("spawn_defs: the squad role %s has a wrong %s: %s"):format(role.name, wrongField, value))
		end
	end
	if not roleByName[REGROUP_ROLE] then
		error(("spawn_defs: squadRoles has no %s, which squads need to regroup"):format(REGROUP_ROLE))
	end

	---@param odds table<string, number>
	---@return { name: string, weight: number }[] rows in the same order on every machine
	local function sortedOdds(odds)
		local rows = {}
		for _, name in ipairs(table.sortedKeys(odds)) do
			if not roleByName[name] then
				error(("spawn_defs: the odds of squad roles have an unknown role %s"):format(name))
			end
			rows[#rows + 1] = { name = name, weight = odds[name] }
		end
		return rows
	end

	local squadRoleOdds = sortedOdds(config.squadRoleOdds)
	local loneRoleOdds = sortedOdds(config.loneRoleOdds)

	---@return string
	local function rollRole(rows)
		local totalWeight = 0
		for i = 1, #rows do
			totalWeight = totalWeight + rows[i].weight
		end
		local random = mRandom() * totalWeight
		for i = 1, #rows - 1 do
			random = random - rows[i].weight
			if random < 0 then
				return rows[i].name
			end
		end
		return rows[#rows].name
	end

	--------------------------------------------------------------------------------
	-- Squads
	--------------------------------------------------------------------------------

	local function isUnused(squad)
		return #squad.squadUnits == 0 and not squad.isFilling
	end

	function pve.createSquad(newSquad)
		local squadID = 1
		while squadsTable[squadID] and not isUnused(squadsTable[squadID]) do
			squadID = squadID + 1
		end

		local roleName = newSquad.role or rollRole(squadRoleOdds)
		local role = roleByName[roleName]
		squadsTable[squadID] = {
			squadUnits = newSquad.units,
			squadRole = roleName,
			squadLife = newSquad.life or role.life,
			squadRegroupEnabled = role.regroup ~= nil and mRandom() >= 1 - role.regroup,
			squadRegrouping = false,
			isFilling = newSquad.isFilling,
		} --[[@as PveSquadRow]] -- refreshSquad fills in the rest
		for _, unitID in ipairs(newSquad.units) do
			unitSquadTable[unitID] = squadID
		end
		pve.refreshSquad(squadID)
		return squadID
	end

	function pve.addToSquad(squadID, unitID)
		local squad = squadsTable[squadID] --[[@as PveSquadRow]]
		local units = squad.squadUnits
		units[#units + 1] = unitID
		unitSquadTable[unitID] = squadID
		pve.queueOrder(unitID)
	end

	local function forgetTargetIfUnused(squadID)
		if isUnused(squadsTable[squadID]) then
			unitTargetPool[squadID] = nil
		end
	end

	function pve.finishSquad(squadID)
		local squad = squadsTable[squadID] --[[@as PveSquadRow]]
		squad.isFilling = nil
		forgetTargetIfUnused(squadID)
	end

	function pve.leaveSquad(unitID)
		local squadID = unitSquadTable[unitID] ---@type integer?
		if squadID then
			unitSquadTable[unitID] = nil
			local squad = squadsTable[squadID] --[[@as PveSquadRow]]
			table.removeFirst(squad.squadUnits, unitID)
			forgetTargetIfUnused(squadID)
		end
	end

	function pve.refreshSquad(squadID) -- Get new target for a squad
		local x, y, z, pickedTarget = pve.getRandomEnemyPos()
		unitTargetPool[squadID] = pickedTarget
		local squad = squadsTable[squadID] --[[@as PveSquadRow]]
		squad.target = { x = x, y = y, z = z }
		if squad.goalX and roleByName[squad.squadRole].finishesOrders then
			squad.hasNewTarget = true
		else
			pve.squadCommanderGiveOrders(squadID, x, y, z)
		end
	end

	function pve.refreshSquadsTargeting(unitID)
		for squadID = 1, #squadsTable do -- not ipairs(unitTargetPool): a squad without a target unit is a hole in it
			if unitTargetPool[squadID] == unitID then
				pve.refreshSquad(squadID)
			end
		end
	end

	-- The average position of the units, or nil when the squad is together or never regroups
	local function getMiddleIfScattered(squad)
		local units = squad.squadUnits
		local count = #units
		if not squad.squadRegroupEnabled or count == 0 then
			return nil
		end
		local xmin, xmax, xsum = math.huge, -math.huge, 0 ---@type number, number, number
		local zmin, zmax, zsum = math.huge, -math.huge, 0 ---@type number, number, number
		for i = 1, count do
			local x, _, z = GetUnitPosition(units[i])
			---@cast x number
			---@cast z number
			xmin, xmax, xsum = mathMin(xmin, x), mathMax(xmax, x), xsum + x
			zmin, zmax, zsum = mathMin(zmin, z), mathMax(zmax, z), zsum + z
		end
		local xaverage, zaverage = xsum / count, zsum / count
		if
			xmin < xaverage - SCATTERED_DISTANCE
			or xmax > xaverage + SCATTERED_DISTANCE
			or zmin < zaverage - SCATTERED_DISTANCE
			or zmax > zaverage + SCATTERED_DISTANCE
		then
			return xaverage, zaverage
		end
	end

	-- To the target, or to its own middle while the squad is scattered
	function pve.squadCommanderGiveOrders(squadID, targetx, targety, targetz)
		local squad = squadsTable[squadID] --[[@as PveSquadRow]]
		squad.hasNewTarget = nil
		local middleX, middleZ = getMiddleIfScattered(squad)
		if middleX then
			squad.squadRegrouping = true
			squad.orderRole = REGROUP_ROLE
			squad.goalX, squad.goalY, squad.goalZ = middleX, GetGroundHeight(middleX, middleZ), middleZ
		else
			squad.squadRegrouping = false
			squad.orderRole = squad.squadRole
			squad.goalX, squad.goalY, squad.goalZ = targetx, targety, targetz
		end
		local units = squad.squadUnits
		for i = 1, #units do
			pve.queueOrder(units[i])
		end
	end

	local function manageSquad(squad)
		local squadID = unitSquadTable[squad.squadUnits[1]]
		if not squadID then
			return -- no units
		end
		if not unitTargetPool[squadID] then
			pve.refreshSquad(squadID)
		elseif (getMiddleIfScattered(squad) ~= nil) ~= squad.squadRegrouping then
			pve.squadCommanderGiveOrders(squadID, squad.target.x, squad.target.y, squad.target.z)
		end
	end

	function pve.manageAllSquads()
		WorkQueue.sweep(pve.squadSweep, squadsTable, manageSquad)
	end

	--------------------------------------------------------------------------------
	-- Life of a squad, in waves
	--------------------------------------------------------------------------------

	function pve.squadManagerKillerLoop() -- Kills squads that have been alive for too long (most likely stuck somewhere on the map)
		local burrowCount = table.count(pve.burrows)
		for i = 1, #squadsTable do
			local squad = squadsTable[i]
			squad.squadLife = squad.squadLife - 1
			if squad.squadLife < MIN_REGROUP_LIFE then
				squad.squadRegroupEnabled = false
			end
			-- below 0 when there were too few burrows at the end of its life
			if squad.squadLife <= 0 and burrowCount > 2 and not squad.squadExpired and not squad.isFilling then
				squad.squadExpired = true
				for _, unitID in ipairs(squad.squadUnits) do
					WorkQueue.push(pve.deathQueue, unitID)
				end
			end
		end
	end

	local function prolongSquad(squad)
		if squad and squad.squadLife < 2 then
			squad.squadLife = FOUGHT_LIFE
		end
	end

	function pve.onUnitFought(unitID, attackerID)
		if (unitLifetimeResetTimeout[unitID] or 0) >= pve.gameSeconds - FOUGHT_TIMEOUT then
			return
		end
		unitLifetimeResetTimeout[unitID] = pve.gameSeconds
		prolongSquad(squadsTable[unitSquadTable[unitID]])
		if attackerID then
			prolongSquad(squadsTable[unitSquadTable[attackerID]])
		end
	end

	--------------------------------------------------------------------------------
	-- Orders
	--------------------------------------------------------------------------------

	function pve.queueOrder(unitID)
		if not orderPending[unitID] then
			orderPending[unitID] = true
			WorkQueue.push(pve.orderQueue, unitID)
		end
	end

	function pve.orderUnit(unitID)
		if not orderPending[unitID] then
			return 0 -- forgotten since then
		end
		orderPending[unitID] = nil
		local unitDefID = GetUnitDefID(unitID)
		if
			isStatic[unitDefID]
			or heldUnits[unitID]
			or unitCowardCooldown[unitID]
			or not pve.isPveUnit(unitID)
			or GetUnitNeutral(unitID)
		then
			return 0
		end

		local squad = squadsTable[unitSquadTable[unitID]]
		local role ---@type PveSquadRole
		if squad then
			role = roleByName[squad.orderRole]
		else
			role = roleOfDef[unitDefID] or roleByName[rollRole(loneRoleOdds)]
		end

		local x, y, z, spread
		if squad and role.target == "squad" then
			x, y, z, spread = squad.goalX, squad.goalY, squad.goalZ, GOAL_SPREAD
		else
			x, y, z = pve.getRandomEnemyPos()
			spread = config.randomTargetSpread
		end
		if spread > 0 then
			x, z = x + mRandom(-spread, spread), z + mRandom(-spread, spread)
		end
		return squadOrders[role.order](unitID, x, y, z, squad ~= nil)
	end

	local function checkIdleUnit(unitID)
		if orderPending[unitID] then
			return
		end
		if GetUnitCommandCount(unitID) > 0 then
			local cooldown = unitCowardCooldown[unitID]
			if not cooldown or pve.frame <= cooldown then
				return
			end
			pve.giveOrder(unitID, CMD_STOP) -- the engine then lets it attack what is in range
		end
		unitCowardCooldown[unitID] = nil
		if GetUnitCommandCount(unitID) > 0 then
			return
		end

		local squadID = unitSquadTable[unitID]
		local squad = squadsTable[squadID]
		if squad and (squad.squadRegrouping or squad.hasNewTarget) then
			-- the whole squad: to its new middle, or on to its target
			pve.squadCommanderGiveOrders(squadID, squad.target.x, squad.target.y, squad.target.z)
		else
			pve.queueOrder(unitID)
		end
	end

	function pve.updateIdleUnits()
		WorkQueue.sweep(pve.idleSweep, mobileUnits.list, checkIdleUnit)
	end
end
