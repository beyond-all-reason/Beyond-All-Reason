-- techer.lua ------------------------------------------------------------------
-- The team that goes to tech level 2 for its side: how safe each base is, by which cooperation.lua chooses that team, and
-- what it does with its T1 factories. They make army until its T2 factory is well under way. Then its builders reclaim them,
-- so that their metal finishes that one. A team that follows does it once its own T2 factory is finished. And how long the
-- allies protect the first one, which cannot make army units in between.

---@param ai SimpleAIContext
return function(ai)
	-- Seen from the middle of the side towards the middle of the enemy's starts. An ally that is so far AHEAD of a base, and no
	-- further to the side than BESIDE, stands between that base and the enemy. A base without an ally further than OUTSIDE to
	-- its left, or to its right, is at an end of the line, where the enemy can come from the flank.
	local SAFETY = { AHEAD = 500, BESIDE = 1500, OUTSIDE = 500 }

	-- T1 factories go once so much of the T2 factory is built, as their metal is then most of what it still needs: 0 = as soon
	-- as it has begun, 1 = when it is finished. One stays while the team has fewer CONSTRUCTORS than this that can build it
	-- again. Its turrets for construction in reach and so many BUILDERS at a time within RANGE reclaim the others. ON = false:
	-- nobody does. One whose order came to nothing does something else for LEFT_OUT frames, 0 = it tries again at once.
	local RECLAIM = {
		ON = true,
		FROM_PROGRESS = 0.6,
		CONSTRUCTORS = 2,
		BUILDERS = 2,
		RANGE = 1500,
		FRAMES = 900,
		LEFT_OUT = 900,
	}
	-- Whether allies protect the team that builds T2 for its side, from when its T1 factories go until it has a T2 army unit:
	-- a watch of the nearest one stands at its base, and all answer an alarm there, see army.lua.
	local IS_PROTECTED = true

	local CMD_RECLAIM, CMD_STOP, OPT_SHIFT = CMD.RECLAIM, CMD.STOP, CMD.OPT_SHIFT
	local TAKE_ALL_BACK = CMD.OPT_RIGHT + CMD.OPT_SHIFT + CMD.OPT_CTRL -- up to 100 of a type out of a build queue
	local max, abs, distance2d, math_huge = math.max, math.abs, math.distance2d, math.huge

	local spGiveOrderToUnit = Spring.GiveOrderToUnit
	local spGetTeamUnitsByDefs = Spring.GetTeamUnitsByDefs
	local spGetUnitCurrentCommand = Spring.GetUnitCurrentCommand
	local spGetUnitIsBeingBuilt = Spring.GetUnitIsBeingBuilt
	local spGetUnitPosition = Spring.GetUnitPosition
	local spGetUnitTeam = Spring.GetUnitTeam

	local allyTeamOf, teams, sites, buildDistance = ai.allyTeamOf, ai.teams, ai.sites, ai.buildDistance
	local isNanoTurret, isConstructor, BuildOptions = ai.isNanoTurret, ai.isConstructor, ai.BuildOptions
	local nextProject, searchRing, areaWorkEnds = ai.nextProject, ai.searchRing, ai.areaWorkEnds
	local leftOutNeeds, hasLeftT1, isProtected = ai.leftOutNeeds, ai.hasLeftT1, ai.isProtected

	local plainFactoryDefs = {} ---@type integer[]
	local rebuilderDefs = {} ---@type table<integer, integer[]> of such a factory, the constructors that can build it
	for factoryDefID in pairs(ai.SimpleFactoriesDefs) do -- the order does not matter
		if not ai.isAdvancedFactory[factoryDefID] then
			plainFactoryDefs[#plainFactoryDefs + 1], rebuilderDefs[factoryDefID] = factoryDefID, {}
		end
	end
	for unitDefID in pairs(isConstructor) do
		for _, factoryDefID in ipairs(BuildOptions[unitDefID].factories) do
			local defs = rebuilderDefs[factoryDefID] ---@type integer[]? nil for a T2 factory
			if defs then
				defs[#defs + 1] = unitDefID
			end
		end
	end
	local advancedArmyDefs, isListed = {}, {} ---@type integer[], table<integer, true?> of the T2 factories
	for factoryDefID, isAdvanced in pairs(ai.isAdvancedFactory) do -- the order does not matter
		for _, unitDefID in ipairs(isAdvanced and BuildOptions[factoryDefID].army or {}) do
			if not isListed[unitDefID] then
				advancedArmyDefs[#advancedArmyDefs + 1], isListed[unitDefID] = unitDefID, true
			end
		end
	end

	local oldFactories = {} ---@type table<integer, integer[]?> by teamID, those that it reclaims, with the lowest unitID first
	local reclaimers = {} ---@type table<integer, table<integer, integer?>?> teamID -> unitID -> the factory that it was sent to

	local function MiddleOf(places)
		local x, z = 0, 0 ---@type number, number
		for _, place in ipairs(places) do
			x, z = x + place.x / #places, z + place.z / #places
		end
		return x, z
	end

	function ai.SafetyOf(teamID)
		local base, bases, starts = ai.BaseOf(teamID), {}, ai.EnemyStarts(teamID)
		for _, allyID in ipairs(Spring.GetTeamList(allyTeamOf[teamID]) or {}) do
			local isDead = select(3, Spring.GetTeamInfo(allyID, false))
			bases[#bases + 1] = not isDead and ai.BaseOf(allyID) or nil
		end
		local nearest = math_huge ---@type number
		for _, start in ipairs(starts) do
			nearest = math.min(nearest, distance2d(base.x, base.z, start.x, start.z))
		end
		local x, z = MiddleOf(bases)
		local enemyX, enemyZ = MiddleOf(starts)
		local way = max(distance2d(x, z, enemyX, enemyZ), 1)
		local dirX, dirZ = (enemyX - x) / way, (enemyZ - z) / way
		local guards, hasLeft, hasRight = 0, false, false ---@type integer, boolean, boolean
		for _, other in ipairs(bases) do
			local dx, dz = other.x - base.x, other.z - base.z
			local ahead, beside = dx * dirX + dz * dirZ, dx * dirZ - dz * dirX
			guards = guards + (ahead >= SAFETY.AHEAD and abs(beside) <= SAFETY.BESIDE and 1 or 0)
			hasLeft, hasRight = hasLeft or beside >= SAFETY.OUTSIDE, hasRight or beside <= -SAFETY.OUTSIDE
		end
		return nearest, not (hasLeft and hasRight), guards
	end

	-- Takes units out of the build queue, also the one in work, whose metal the engine gives back.
	local function EmptyQueue(factoryID, staysConstructor)
		local isGone = {} ---@type table<integer, true?>
		for _, command in ipairs(Spring.GetFactoryCommands(factoryID, -1) or {}) do
			local unitDefID = -command.id
			if unitDefID > 0 and not isGone[unitDefID] and not (staysConstructor and isConstructor[unitDefID]) then
				isGone[unitDefID] = true
				spGiveOrderToUnit(factoryID, command.id, 0, TAKE_ALL_BACK)
			end
		end
	end

	-- Ends the work of those whose factory stays after all. They may have other orders by now, or be gone.
	local function CallBack(teamID, listed)
		local sent = reclaimers[teamID] or {}
		for unitID, factoryID in pairs(sent) do -- the order does not matter
			if not listed[factoryID] then
				sent[unitID] = nil
				local cmdID, _, _, targetID = spGetUnitCurrentCommand(unitID)
				local isAtIt = cmdID == CMD_RECLAIM and targetID == factoryID and spGetUnitTeam(unitID) == teamID
				if isAtIt and isNanoTurret[Spring.GetUnitDefID(unitID)] then
					ai.StartNanoTurret(unitID)
				elseif isAtIt then
					ai.DropPlan(unitID)
					areaWorkEnds[unitID] = nil
					spGiveOrderToUnit(unitID, CMD_STOP, 0, 0)
				end
			end
		end
	end

	-- From the start of its role on, each turn.
	local function RenewProtection(teamID)
		if isProtected[teamID] == nil then
			isProtected[teamID] = IS_PROTECTED and (oldFactories[teamID] or hasLeftT1[teamID]) and true or nil
		elseif isProtected[teamID] then
			for _, unitID in ipairs(spGetTeamUnitsByDefs(teamID, advancedArmyDefs) or {}) do
				isProtected[teamID] = isProtected[teamID] and spGetUnitIsBeingBuilt(unitID)
			end
		end
	end

	---@param isFirst boolean of its side, not one that follows
	function ai.StartTechRole(teamID, isFirst)
		ai.techers[teamID] = true
		if not isFirst then
			isProtected[teamID] = false
		end
	end

	local function ListOldFactories(teamID, mayReclaim)
		local before, list, listed = oldFactories[teamID], {}, {} ---@type integer[]?, integer[], table<integer, true?>
		if not (before or mayReclaim) then
			return
		end
		for _, factoryID in ipairs(mayReclaim and RECLAIM.ON and spGetTeamUnitsByDefs(teamID, plainFactoryDefs) or {}) do
			local rebuilders = 0
			local factoryDefID = Spring.GetUnitDefID(factoryID) --[[@as integer]]
			for _, unitID in ipairs(spGetTeamUnitsByDefs(teamID, rebuilderDefs[factoryDefID]) or {}) do
				rebuilders = rebuilders + (spGetUnitIsBeingBuilt(unitID) and 0 or 1)
			end
			if rebuilders >= RECLAIM.CONSTRUCTORS and not spGetUnitIsBeingBuilt(factoryID) then
				list[#list + 1], listed[factoryID] = factoryID, true
				if not table.contains(before or {}, factoryID) then
					EmptyQueue(factoryID)
				end
			end
		end
		table.sort(list)
		oldFactories[teamID] = list[1] and list or nil
		CallBack(teamID, listed)
	end

	function ai.LeaveT1(teamID, progress, isInAlarm)
		if progress >= 1 and not hasLeftT1[teamID] then
			for _, factoryID in ipairs(spGetTeamUnitsByDefs(teamID, plainFactoryDefs) or {}) do
				EmptyQueue(factoryID, true)
			end
		end
		hasLeftT1[teamID] = progress >= 1 or nil
		ListOldFactories(teamID, progress > 0 and progress >= RECLAIM.FROM_PROGRESS and not isInAlarm)
		RenewProtection(teamID)
	end

	function ai.IsOldFactory(factoryID, teamID)
		return table.contains(oldFactories[teamID] or {}, factoryID)
	end

	-- Whether the builder was sent to that factory already and its order is gone, though the factory still stands.
	local function HasFailed(unitID, teamID, factoryID, hasOrder)
		local sent = reclaimers[teamID]
		if hasOrder or RECLAIM.LEFT_OUT <= 0 or not sent or sent[unitID] ~= factoryID then
			return false
		end
		sent[unitID] = nil
		leftOutNeeds[unitID] = leftOutNeeds[unitID] or {}
		leftOutNeeds[unitID].recycle = ai.slotFrame + RECLAIM.LEFT_OUT
		return true
	end

	-- Sends a free builder, or a turret for construction, to the nearest one that it may go to.
	---@param home { x: number, z: number }? of a commander that has to stay near it
	function ai.ReclaimOldFactory(unitID, unitDefID, teamID, home)
		local factories, isFixed = oldFactories[teamID] or {}, isNanoTurret[unitDefID]
		local leftOut = leftOutNeeds[unitID]
		if #factories == 0 or ai.isAdvancedConstructor[unitDefID] then
			return false
		elseif not isFixed and teams[teamID].planned.recycle >= RECLAIM.BUILDERS then
			return false
		elseif leftOut and ai.slotFrame < (leftOut.recycle or 0) then
			return false
		end
		local x, _, z = spGetUnitPosition(unitID)
		---@cast x number
		---@cast z number
		local nearestID, nearest = nil, isFixed and buildDistance[unitDefID] or RECLAIM.RANGE ---@type integer?, number
		for _, factoryID in ipairs(factories) do
			local isAlive = Spring.GetUnitIsDead(factoryID) == false -- nil once it is gone
			local site = isAlive and sites[factoryID] ---@type any
			local distance = site and distance2d(x, z, site.x, site.z) or math_huge
			local isOpen = distance < nearest and not (home and not ai.IsNearHome(home, site.x, site.z))
			if isOpen and (isFixed or ai.IsReachable(ai.GroundOf(unitDefID), x, z, site.x, site.z)) then
				nearestID, nearest = factoryID, distance
			end
		end
		if not nearestID then
			return false
		end
		local cmdID, _, _, targetID = spGetUnitCurrentCommand(unitID)
		local hasOrder = cmdID == CMD_RECLAIM and targetID == nearestID
		if not isFixed then
			if HasFailed(unitID, teamID, nearestID, hasOrder) then
				return false
			end
			ai.SetPlan(unitID, teamID, "recycle", 1)
			nextProject[unitID], searchRing[unitID] = nil, nil
			areaWorkEnds[unitID] = ai.slotFrame + RECLAIM.FRAMES
		end
		if not hasOrder then
			reclaimers[teamID] = reclaimers[teamID] or {}
			reclaimers[teamID][unitID] = nearestID
			spGiveOrderToUnit(unitID, CMD_RECLAIM, nearestID, 0)
			if isFixed then
				ai.StartNanoTurret(unitID, OPT_SHIFT) -- what it did before, after that
			end
		end
		return true
	end

	function ai.LeaveTechRole(teamID)
		CallBack(teamID, {}) -- or they would take away the only factory that is left
		ai.techers[teamID], hasLeftT1[teamID], isProtected[teamID] = nil, nil, nil
		oldFactories[teamID], reclaimers[teamID] = nil, nil
	end
end
