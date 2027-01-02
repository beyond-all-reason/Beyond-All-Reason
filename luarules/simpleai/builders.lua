-- builders.lua ----------------------------------------------------------------
-- Builders in danger or in trouble: where it is safe, what they do about enemies, and those that are stuck. Also what
-- turrets for construction do.

---@param ai SimpleAIContext
return function(ai)
	local UNITS_PER_QUERY = 10 -- a list of so many units that are looked at takes as long as one more query

	-- A builder that stays within the radius for this long without work cannot reach its place. The engine keeps the order.
	-- PROGRESS = 0: only that counts. Else one on its way is stuck, too, when for so many frames it got neither NEARER to
	-- its goal nor MOVED from where it last did one of both, for twice as many while the goal is further than FAR away. So
	-- is one that walks for more than WAYS times as long as the straight way takes. Nearer to the goal than its build distance
	-- and AT_GOAL the way is not what failed. One that fails again within SHUT_IN frames where it failed before leaves that need
	-- out for LEFT_OUT frames, or it would get the same place again and again.
	local STUCK = {
		FRAMES = 300,
		RADIUS = 64,
		PROGRESS = 450,
		NEARER = 48,
		MOVED = 300,
		FAR = 1500,
		WAYS = 3,
		AT_GOAL = 64,
		SHUT_IN = 3600,
		LEFT_OUT = 900,
	} ---@type table<string, integer>
	-- Standing counts for orders to build and for these. Without them a harvester never counts as stuck.
	local WRECK_ORDERS = { [CMD.RECLAIM] = true, [CMD.RESURRECT] = true } ---@type table<CMD, true?>

	-- Builders take no metal spot and no wrecks this close to an alarm or to where one died, there for so many frames.
	local DANGER = { RADIUS = 800, FRAMES = 4500, MARKS = 8 }

	-- So far a constructor walks from an armed enemy at a time: straight away from it, or towards a base that is further away
	-- than HOME and that the enemy is not nearer to. HOME = math.huge: always straight away.
	local ESCAPE = { AWAY = 500, HOME = 1000 }

	-- So long a builder that fled keeps what it was on the way to build, 0 = not at all.
	local RESUME_FRAMES = 1800 ---@type integer

	-- An unarmed enemy unit is left alone, as a constructor would follow it without end. Unarmed buildings are reclaimed.
	local IGNORES_UNITS = true ---@type boolean

	-- The engine ends a builder's FIGHT order within 64 elmos of its goal.
	local NANO_TURRET_GOAL_DISTANCE = 100

	local mapsizeX = Game.mapSizeX --[[@as number]]
	local mapsizeZ = Game.mapSizeZ --[[@as number]]
	local max, abs, clamp, distance2d = math.max, math.abs, math.clamp, math.distance2d
	local CMD_MOVE, CMD_RECLAIM, CMD_REPAIR = CMD.MOVE, CMD.RECLAIM, CMD.REPAIR

	local spGiveOrderToUnit = Spring.GiveOrderToUnit
	local spGetUnitNearestEnemy = Spring.GetUnitNearestEnemy
	local spGetUnitsInCylinder = Spring.GetUnitsInCylinder
	local spGetGroundHeight = Spring.GetGroundHeight
	local spGetUnitDefID = Spring.GetUnitDefID
	local spGetUnitTeam = Spring.GetUnitTeam
	local spGetUnitPosition = Spring.GetUnitPosition
	local spGetUnitCurrentCommand = Spring.GetUnitCurrentCommand
	local spGetUnitCommandCount = Spring.GetUnitCommandCount
	local spGetUnitWorkerTask = Spring.GetUnitWorkerTask
	local spGetUnitIsStunned = Spring.GetUnitIsStunned

	local BUILDER_SIGHT_RANGE, buildWaits, areaWorkEnds = ai.BUILDER_SIGHT_RANGE, ai.buildWaits, ai.areaWorkEnds
	local canFly, maxWeaponRange, allyTeamOf, viewOf = ai.canFly, ai.maxWeaponRange, ai.allyTeamOf, ai.viewOf
	local GiveOrderAt, DropPlan, NoticeAircraft = ai.GiveOrderAt, ai.DropPlan, ai.NoticeAircraft
	local GetAlarm, Look, Seen, BaseOf = ai.GetAlarm, ai.Look, ai.Seen, ai.BaseOf
	local isFixed, isCommander, plans, storedJobs = ai.isFixed, ai.isCommander, ai.plans, ai.storedJobs
	local levelOf, LogFailure = ai.levelOf, ai.LogFailure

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
		if alarm and distance2d(x, z, alarm.x, alarm.z) < DANGER.RADIUS then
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
	local function IsSafe(x, z, teamID)
		return not IsMarked(x, z, teamID)
			and viewOf[teamID].worth[ai.CellAt(x, z)] == 0
			and ai.ThreatAt(teamID, x, z) == 0
	end

	-- Against what is known there, or what killed a builder there.
	local function IsHeld(x, z, teamID)
		return levelOf[teamID].cover > 0 and ai.IsCovered(x, z, teamID)
	end

	function ai.MayBuildAt(x, z, teamID)
		return IsSafe(x, z, teamID) or IsHeld(x, z, teamID)
	end

	-- Builders keep away from where an enemy destroyed one, and take the place of a lost extractor again.
	function ai.RememberLoss(unitID, unitDefID, teamID)
		if ai.SimpleExtractorDefs[unitDefID] then
			ai.RememberLostSpot(unitID, teamID)
		elseif ai.SimpleConstructorDefs[unitDefID] or isCommander[unitDefID] or ai.canResurrect[unitDefID] then
			local x, _, z = spGetUnitPosition(unitID)
			---@cast x number
			local marks = ai.danger[allyTeamOf[teamID]]
			marks[#marks + 1] = { x = x, z = z, ends = ai.slotFrame + DANGER.FRAMES }
			if #marks > DANGER.MARKS then
				table.remove(marks, 1)
			end
		end
	end

	-- Before an order that replaces what the builder does, for a resurrection bot too.
	local function LeaveWork(unitID)
		DropPlan(unitID)
		ai.ReleaseField(unitID)
		areaWorkEnds[unitID] = nil
	end

	-- Before a flight: economy.lua takes the job up again once its place is open. It marks one that it took up with isRetry,
	-- and then there is no second time.
	local function StoreJob(unitID, teamID)
		local plan, jobs = plans[unitID], storedJobs[unitID] or {}
		local isLast = jobs.resumed and jobs.resumed.isRetry
		if RESUME_FRAMES > 0 and levelOf[teamID].cover > 0 and plan and plan.site and not isLast then
			jobs.resumed = {
				need = plan.need,
				defID = plan.defID,
				x = plan.x,
				z = plan.z,
				facing = plan.facing,
				spot = plan.spot,
				post = plan.post,
				ends = ai.slotFrame + RESUME_FRAMES,
			}
			storedJobs[unitID] = jobs
		end
	end

	---@class SimpleAIBuilderWay what is known of the way of a builder
	---@field x number? where it stands without work since `frame`
	---@field z number?
	---@field frame integer?
	---@field goal number? of its order: x, or the unit that it goes to; nil when the next one counts as new
	---@field goalZ number?
	---@field markX number? where it last made progress, at markedAt
	---@field markZ number?
	---@field markedAt integer?
	---@field least number? distance to the goal so far
	---@field ends number? frame after which the walk took too long
	---@field fleeX number? where its last flight leads to
	---@field fleeZ number?
	---@field failedX number? where it was when it last got nowhere
	---@field failedZ number?
	---@field failedAt integer? frame of that

	local function WayOf(unitID)
		local way = buildWaits[unitID] or {} ---@type any a SimpleAIBuilderWay
		buildWaits[unitID] = way
		return way
	end

	-- Where to walk from the enemy: straight away from it can lead a builder far from home ever further out.
	local function EscapePlace(teamID, x, z, threatX, threatZ)
		local dx, dz, distance = x - threatX, z - threatZ, ESCAPE.AWAY
		local base = BaseOf(teamID)
		local way = distance2d(x, z, base.x, base.z)
		if way > ESCAPE.HOME and distance2d(threatX, threatZ, base.x, base.z) > way then
			dx, dz, distance = base.x - x, base.z - z, ESCAPE.HOME
		end
		local scale = distance / max(math.sqrt(dx * dx + dz * dz), 1)
		return clamp(x + dx * scale, 0, mapsizeX - 1), clamp(z + dz * scale, 0, mapsizeZ - 1)
	end

	-- The armed enemy on the ground that a unit should walk away from. Then the nearest enemy and its type, nothing when that
	-- one flies.
	local function ThreatNear(unitID, teamID)
		local enemy = spGetUnitNearestEnemy(unitID, BUILDER_SIGHT_RANGE, true)
		NoticeAircraft(teamID, enemy)
		local enemyDefID = enemy and select(4, Seen(teamID, enemy))
		if not enemy or canFly[enemyDefID] then
			return
		end
		local x, _, z = spGetUnitPosition(unitID)
		local threat = IsArmed(enemyDefID) and enemy or Look(teamID, FindThreat, x, z, allyTeamOf[teamID])
		return threat, enemy, enemyDefID
	end

	-- Sends the unit away from an enemy that ThreatNear just gave. Returns where to.
	local function FleeFrom(unitID, teamID, enemy)
		local x, _, z = spGetUnitPosition(unitID)
		local enemyX, _, enemyZ = Seen(teamID, enemy)
		local goalX, goalZ = EscapePlace(teamID, x, z, enemyX, enemyZ)
		GiveOrderAt(unitID, CMD_MOVE, goalX, spGetGroundHeight(goalX, goalZ), goalZ, nil, 0)
		return goalX, goalZ
	end

	-- A constructor leaves its work when an enemy comes close: it walks away from an armed one, unless allied units hold the
	-- place, and reclaims a building.
	function ai.DefendConstructor(unitID)
		local teamID = ai.slotTeamID --[[@as integer]]
		local threat, enemy, enemyDefID = ThreatNear(unitID, teamID)
		if not enemy then
			return
		end
		local cmdID, _, _, target = spGetUnitCurrentCommand(unitID)
		-- A walk that belongs to its work, as to a repair point, is no flight. LeaveWork ends that work.
		if threat and (cmdID ~= CMD_MOVE or areaWorkEnds[unitID]) then
			local x, _, z = spGetUnitPosition(unitID)
			if IsHeld(x, z, teamID) then
				return
			end
			StoreJob(unitID, teamID)
			LeaveWork(unitID)
			local way = WayOf(unitID)
			way.fleeX, way.fleeZ = FleeFrom(unitID, teamID, threat)
		elseif threat or (IGNORES_UNITS and not isFixed[enemyDefID]) then
			return
		elseif cmdID ~= CMD_RECLAIM or target ~= enemy then
			LeaveWork(unitID)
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

	-- Closes a place that a builder did not get to for all of its kind. One that soon fails again where it failed before is
	-- shut in itself, which says nothing of the places. An extractor has other metal spots, as the builder avoids this one.
	local function LogUnreached(unitID, unitDefID, teamID, x, z, goalX, goalZ)
		local way, plan, now = WayOf(unitID), plans[unitID], ai.slotFrame
		local lastX, lastZ, isOld = way.failedX, way.failedZ, now - (way.failedAt or now) > STUCK.SHUT_IN
		way.failedX, way.failedZ, way.failedAt = x, z, now
		if not lastX or isOld or distance2d(x, z, lastX, lastZ) >= STUCK.MOVED then
			LogFailure(teamID, unitDefID, goalX, goalZ, "reach")
		elseif plan and not plan.spot then
			ai.leftOutNeeds[unitID] = ai.leftOutNeeds[unitID] or {}
			ai.leftOutNeeds[unitID][plan.need] = now + STUCK.LEFT_OUT
		end
	end

	-- From how far away a builder can work on the building, a bit more than the engine allows, or has come to another goal.
	local function ReachOf(unitDefID, buildingDefID)
		local size = ai.fixedSize[buildingDefID]
		return ai.buildDistance[unitDefID] + (size and max(size.x, size.z) / 2 + 16 or STUCK.AT_GOAL)
	end

	-- The engine ends an order to build, before the building begins, when it finds no way or something stands there. A
	-- commander can also have walked away from a danger in between, so for that one it tells nothing.
	local function NoticeRefusal(unitID, unitDefID, teamID)
		local plan = plans[unitID]
		if STUCK.PROGRESS <= 0 or not (plan and plan.site) or isCommander[unitDefID] then
			return
		end
		local x, _, z = spGetUnitPosition(unitID)
		---@cast x number
		---@cast z number
		local site = plan.site --[[@as SimpleAISite]]
		local y, facing = spGetGroundHeight(site.x, site.z), plan.facing or 0
		local isNear = distance2d(x, z, site.x, site.z) <= ReachOf(unitDefID, site.defID)
		if isNear or Look(teamID, Spring.TestBuildOrder, site.defID, site.x, y, site.z, facing) == 0 then
			LogFailure(teamID, site.defID, site.x, site.z, "room")
		else
			LogUnreached(unitID, unitDefID, teamID, x, z, site.x, site.z)
		end
		DropPlan(unitID, true)
	end

	-- The goal of an order out of its parameters, as far as it has one, and the radius of an area. What the engine puts before
	-- an order for an area goes to one thing in it: that, then the area.
	---@return number? x
	---@return number? z
	---@return number radius
	local function GoalOf(cmdID, first, second, third, fourth, fifth)
		if cmdID >= 0 and not second then
			local x, _, z ---@type number?, any, number?
			if cmdID == CMD_REPAIR then -- one of the own side
				x, _, z = spGetUnitPosition(first)
			end
			return x, z, 0
		elseif fifth then
			return second, fourth, fifth
		end
		return first, third, WRECK_ORDERS[cmdID] and fourth or 0
	end

	-- Whether the way of a builder leads to nothing any more.
	local function IsGettingNowhere(way, unitDefID, x, z, goalX, goalZ)
		local now, distance = ai.slotFrame, goalX and distance2d(x, z, goalX, goalZ) or 0
		if not way.goal then
			way.markX, way.markZ, way.markedAt, way.least = x, z, now, distance
			local wayFrames = goalX and 30 * distance / max(ai.speedOf[unitDefID], 1) or math.huge
			way.ends = now + STUCK.PROGRESS + STUCK.WAYS * wayFrames
			return false
		elseif distance <= way.least - STUCK.NEARER or distance2d(x, z, way.markX, way.markZ) >= STUCK.MOVED then
			way.markX, way.markZ, way.markedAt, way.least = x, z, now, math.min(way.least, distance)
		end
		local patience = distance > STUCK.FAR and 2 * STUCK.PROGRESS or STUCK.PROGRESS
		return now - way.markedAt >= patience or now >= way.ends
	end

	-- Tells the side why a builder got no further with its order, as far as that tells something about the goal. The end of a
	-- flight and the home of a commander do not, nor does a unit that moves.
	local function LogStuck(unitID, unitDefID, teamID, x, z, cmdID, target, goalX, goalZ, radius)
		local way = WayOf(unitID)
		if cmdID == CMD_MOVE then
			local isFlight = way.fleeX and distance2d(goalX, goalZ, way.fleeX, way.fleeZ) < 1
			if isFlight or isCommander[unitDefID] then
				return
			end
		elseif not goalX or (cmdID == CMD_REPAIR and not isFixed[spGetUnitDefID(target)]) then
			return
		end
		if distance2d(x, z, goalX, goalZ) > ReachOf(unitDefID, -cmdID) + radius then
			LogUnreached(unitID, unitDefID, teamID, x, z, goalX, goalZ)
		elseif cmdID < 0 then
			LogFailure(teamID, -cmdID, goalX, goalZ, "room")
		end
	end

	-- Stops a builder that gets no further with its order to build or for wrecks, on a walk or to one thing that it should
	-- repair. It avoids a field that it had.
	function ai.ReleaseStuckBuilder(unitID)
		local cmdID, _, _, first, second, third, fourth, fifth = spGetUnitCurrentCommand(unitID) ---@type any, any, any, any, any, any, any, any
		local unitDefID = spGetUnitDefID(unitID) --[[@as integer]]
		local teamID = spGetUnitTeam(unitID) --[[@as integer]]
		if not cmdID and spGetUnitCommandCount(unitID) == 0 then
			NoticeRefusal(unitID, unitDefID, teamID)
		end
		local isWork = cmdID and (cmdID < 0 or WRECK_ORDERS[cmdID]) ---@type boolean?
		local isWalk = cmdID == CMD_MOVE and not ai.commanderRetreats[unitID]
		if cmdID == CMD_REPAIR and not second then -- the engine puts such orders before a guard, which ends by itself
			isWalk = spGetUnitCurrentCommand(unitID, -1) == CMD_REPAIR
		end
		local isWatched = isWork or (isWalk and STUCK.PROGRESS > 0) ---@type boolean?
		local way, task = WayOf(unitID), spGetUnitWorkerTask(unitID) ---@type any, integer?
		-- GetUnitIsStunned is also true for units under construction or transported.
		if not isWatched or task or spGetUnitIsStunned(unitID) then
			way.frame, way.goal = nil, nil
			return
		end
		local x, _, z = spGetUnitPosition(unitID)
		---@cast x number
		---@cast z number
		if not way.frame or abs(x - way.x) > STUCK.RADIUS or abs(z - way.z) > STUCK.RADIUS then
			way.x, way.z, way.frame = x, z, ai.slotFrame
		end
		local isStuck = isWork and ai.slotFrame - way.frame >= STUCK.FRAMES ---@type boolean?
		local goalX, goalZ, radius = GoalOf(cmdID, first, second, third, fourth, fifth)
		local isInArea = radius > 0 and goalX and goalZ and distance2d(x, z, goalX, goalZ) <= radius
		if STUCK.PROGRESS > 0 and not isInArea then
			local goal = goalX and second and goalX or first -- a unit to repair can move
			if goal ~= way.goal or (second and goalZ ~= way.goalZ) then
				way.goal = nil
			end
			isStuck = IsGettingNowhere(way, unitDefID, x, z, goalX, goalZ) or isStuck
			way.goal, way.goalZ = goal, goalZ
		end
		if not isStuck then
			return
		end
		way.frame, way.goal, areaWorkEnds[unitID] = nil, nil, nil
		LogStuck(unitID, unitDefID, teamID, x, z, cmdID, first, goalX, goalZ, radius)
		ai.AvoidField(unitID)
		DropPlan(unitID, true)
		spGiveOrderToUnit(unitID, CMD.STOP, 0, 0)
	end

	ai.IsMarked, ai.IsSafe, ai.ThreatNear, ai.FleeFrom = IsMarked, IsSafe, ThreatNear, FleeFrom
end
