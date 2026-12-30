-- builders.lua ----------------------------------------------------------------
-- Builders in danger or in trouble: where it is safe, what they do about enemies, and those that are stuck. Also what
-- turrets for construction do.

---@param ai SimpleAIContext
return function(ai)
	local UNITS_PER_QUERY = 10 -- a list of so many units that are looked at takes as long as one more query

	-- A builder that stays within the radius for this long without work cannot reach its place. The engine keeps the order.
	local STUCK = {
		FRAMES = 300,
		RADIUS = 64,
	}

	-- Builders take no metal spot and no wrecks this close to an alarm or to where one died, there for so many frames.
	local DANGER = { RADIUS = 800, FRAMES = 4500, MARKS = 8 }

	local ESCAPE_DISTANCE = 500 -- that a constructor walks away from an enemy at a time

	-- The engine ends a builder's FIGHT order within 64 elmos of its goal.
	local NANO_TURRET_GOAL_DISTANCE = 100

	local mapsizeX = Game.mapSizeX --[[@as number]]
	local mapsizeZ = Game.mapSizeZ --[[@as number]]
	local max, abs, clamp = math.max, math.abs, math.clamp
	local CMD_MOVE, CMD_RECLAIM = CMD.MOVE, CMD.RECLAIM

	local spGiveOrderToUnit = Spring.GiveOrderToUnit
	local spGetUnitNearestEnemy = Spring.GetUnitNearestEnemy
	local spGetUnitsInCylinder = Spring.GetUnitsInCylinder
	local spGetGroundHeight = Spring.GetGroundHeight
	local spGetUnitDefID = Spring.GetUnitDefID
	local spGetUnitTeam = Spring.GetUnitTeam
	local spGetUnitPosition = Spring.GetUnitPosition
	local spGetUnitCurrentCommand = Spring.GetUnitCurrentCommand
	local spGetUnitWorkerTask = Spring.GetUnitWorkerTask
	local spGetUnitIsStunned = Spring.GetUnitIsStunned

	local BUILDER_SIGHT_RANGE, buildWaits, areaWorkEnds = ai.BUILDER_SIGHT_RANGE, ai.buildWaits, ai.areaWorkEnds
	local canFly, maxWeaponRange, allyTeamOf, viewOf = ai.canFly, ai.maxWeaponRange, ai.allyTeamOf, ai.viewOf
	local GiveOrderAt, DropPlan, NoticeAircraft = ai.GiveOrderAt, ai.DropPlan, ai.NoticeAircraft
	local GetAlarm, Look, Seen = ai.GetAlarm, ai.Look, ai.Seen

	-- On the ground. A radar dot of unknown type counts as armed.
	local function IsArmed(unitDefID)
		return not unitDefID or (maxWeaponRange[unitDefID] > 0 and not canFly[unitDefID])
	end

	-- An armed enemy on the ground, of a known type, that a builder at the place would meet. Runs inside of Look.
	local function FindThreat(x, z, allyTeamID)
		local units = spGetUnitsInCylinder(x, z, BUILDER_SIGHT_RANGE)
		ai.queriesLeft = ai.queriesLeft - 1 - #units / UNITS_PER_QUERY
		for i = 1, #units do
			local unitID = units[i]
			if allyTeamOf[spGetUnitTeam(unitID)] ~= allyTeamID then
				local unitDefID = spGetUnitDefID(unitID)
				if unitDefID and IsArmed(unitDefID) then
					return unitID
				end
			end
		end
	end

	local function IsMarked(x, z, teamID)
		local alarm = GetAlarm(teamID)
		if alarm and math.distance2d(x, z, alarm.x, alarm.z) < DANGER.RADIUS then
			return true
		end
		local marks = ai.danger[allyTeamOf[teamID]]
		for i = 1, #marks do
			local dx, dz = x - marks[i].x, z - marks[i].z
			if ai.slotFrame < marks[i].ends and dx * dx + dz * dz < DANGER.RADIUS * DANGER.RADIUS then
				return true
			end
		end
		return false
	end

	-- Next to any known enemy building the other spots are likely taken as well.
	function ai.IsSafe(x, z, teamID)
		return not IsMarked(x, z, teamID)
			and viewOf[teamID].worth[ai.CellAt(x, z)] == 0
			and ai.ThreatAt(teamID, x, z) == 0
	end

	-- Builders keep away from where an enemy destroyed one.
	function ai.RememberLoss(unitID, unitDefID, teamID)
		if ai.SimpleConstructorDefs[unitDefID] or ai.isCommander[unitDefID] then
			local x, _, z = spGetUnitPosition(unitID)
			---@cast x number
			local marks = ai.danger[allyTeamOf[teamID]]
			marks[#marks + 1] = { x = x, z = z, ends = ai.slotFrame + DANGER.FRAMES }
			if #marks > DANGER.MARKS then
				table.remove(marks, 1)
			end
		end
	end

	-- A constructor leaves its work when an enemy comes close: it walks away from an armed one and reclaims others.
	function ai.DefendConstructor(unitID)
		local teamID = ai.slotTeamID --[[@as integer]]
		local enemy = spGetUnitNearestEnemy(unitID, BUILDER_SIGHT_RANGE, true)
		NoticeAircraft(teamID, enemy)
		local enemyDefID = enemy and select(4, Seen(teamID, enemy))
		if not enemy or canFly[enemyDefID] then
			return
		end
		local x, _, z = spGetUnitPosition(unitID)
		---@cast x number
		---@cast z number
		local threat = IsArmed(enemyDefID) and enemy or Look(teamID, FindThreat, x, z, allyTeamOf[teamID])
		local cmdID, _, _, target = spGetUnitCurrentCommand(unitID)
		if threat and cmdID ~= CMD_MOVE then
			DropPlan(unitID)
			areaWorkEnds[unitID] = nil
			local threatX, _, threatZ = Seen(teamID, threat)
			---@cast threatX number
			---@cast threatZ number
			local dx, dz = x - threatX, z - threatZ
			local scale = ESCAPE_DISTANCE / max(math.sqrt(dx * dx + dz * dz), 1)
			local goalX = clamp(x + dx * scale, 0, mapsizeX - 1)
			local goalZ = clamp(z + dz * scale, 0, mapsizeZ - 1)
			GiveOrderAt(unitID, CMD_MOVE, goalX, spGetGroundHeight(goalX, goalZ), goalZ, nil, 0)
		elseif not threat and (cmdID ~= CMD_RECLAIM or target ~= enemy) then
			DropPlan(unitID)
			areaWorkEnds[unitID] = nil
			spGiveOrderToUnit(unitID, CMD_RECLAIM, enemy, 0)
		end
	end

	-- Repairs, assists and reclaims in reach for good, as an immobile builder never arrives at the goal. With SHIFT as its
	-- options it does so after the orders that it has.
	function ai.StartNanoTurret(unitID, options)
		local x, y, z = spGetUnitPosition(unitID)
		---@cast x number
		local offset = x < mapsizeX / 2 and NANO_TURRET_GOAL_DISTANCE or -NANO_TURRET_GOAL_DISTANCE
		GiveOrderAt(unitID, CMD.FIGHT, x + offset, y, z, nil, options or 0)
	end

	-- Stops a builder that neither moves nor works for its build order.
	function ai.ReleaseStuckBuilder(unitID)
		local cmdID = spGetUnitCurrentCommand(unitID)
		local task = spGetUnitWorkerTask(unitID) ---@type integer?
		-- GetUnitIsStunned is also true for units under construction or transported.
		if not cmdID or cmdID >= 0 or task or spGetUnitIsStunned(unitID) then
			buildWaits[unitID] = nil
			return
		end
		local x, _, z = spGetUnitPosition(unitID)
		---@cast x number
		local wait = buildWaits[unitID]
		if not wait or abs(x - wait.x) > STUCK.RADIUS or abs(z - wait.z) > STUCK.RADIUS then
			wait = wait or {}
			wait.x, wait.z, wait.frame = x, z, ai.slotFrame
			buildWaits[unitID] = wait
		elseif ai.slotFrame - wait.frame >= STUCK.FRAMES then
			buildWaits[unitID] = nil
			spGiveOrderToUnit(unitID, CMD.STOP, 0, 0)
		end
	end

	ai.IsMarked = IsMarked
end
