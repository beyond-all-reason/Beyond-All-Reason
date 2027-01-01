-- army.lua --------------------------------------------------------------------
-- The units of an army and the groups that they are in, those at home and what alarms them, guards of builders, manually fired
-- weapons, and how many anti-air turrets a team wants for the aircraft it met. The attack groups and the turn of a whole army
-- are in waves.lua.

---@param ai SimpleAIContext
return function(ai)
	-- Distances in elmos, times in frames.
	local RALLY_DISTANCE, HOME_MOVED = 600, 600 -- the rally point is chosen again when home has moved this far
	local DEFENDER_RALLY_DISTANCE = 300 -- out of the way of a player's first expansions
	local ARRIVED_RANGE = 500
	-- A unit that stays behind its wave walks from an armed enemy for so long before it looks again, 0 = it never does.
	local FLEE_FRAMES = 300
	local REPEAT_FRAMES = 600 -- between two equal orders for a member that stands idle too far away
	local ALARM_RANGE, ALARM_MOVED = 1500, 400
	local HELP_RANGE = 4000 -- within which the enemies near an ally's base are answered too
	local LOSS_RANGE = 6000 -- of a lost building that calls the army, but not away from an attack on the base
	local LOSS_STRENGTH = 100 -- at least, of whoever destroyed a building
	-- A building lost further away than this calls neither a wave nor a home that is weaker than the enemies known there.
	local FAR_LOSS = 1500 -- math.huge = none is far
	local COVER_RANGE = 1000 -- of a wave, for the builders that follow it, 0 = none
	local LEAST_COVER = 300 -- strength that opens a place to builders, as whoever killed one there may not be known
	local STAY_SHARE = 0.7 -- of the dial `alarmOdds`, under which those who answer an alarm turn back
	local HOME_RANGE = 2000 -- from the base or the alarm, of those who count for that dial
	-- With the dial `spread` members of a line stand STEP apart, up to MOST to each side, and when they attack no further from
	-- the middle than RANGE of their own range. The toughest ones stand AHEAD of the others.
	local SPREAD = { STEP = 60, MOST = 10, RANGE = 0.7, AHEAD = 150 }
	-- A wave that forms a line before its attack, see waves.lua, leaves a GAP between two units and makes another row, DEPTH
	-- behind the first one, from WIDTH on.
	local LINE = { GAP = 24, WIDTH = 1000, DEPTH = 80, MOST_BACK = 400 }
	-- Those that are more than RANGE before the centre of a march that closes up go at this SHARE of its pace.
	local CLOSE_UP = { RANGE = 150, SHARE = 0.7 }
	local SIEGE_THERE = 150 -- from its place beside a turret, where a unit of a long range begins to shoot
	-- A place this far from the base makes a constructor ask for a guard, and so many units at home let one go.
	local ESCORT = { DISTANCE = 2500, LEAST_HOME = 5 }
	-- A resurrected unit gets no order while the game makes it wait for its healing, see unit_resurrected.lua.
	local LETS_RESURRECTED_WAIT = true
	-- At the base of an ally that is protected: this SHARE of those at home, at least so many UNITS, but never all.
	local WATCH = { SHARE = 0.25, UNITS = 3 }
	local UNITS_PER_QUERY = 10 -- a list of so many units that are looked at takes as long as one more query
	local SCOUT_ORDER_FRAMES = 1800 -- until a scout that was ordered but never came is ordered again

	local random, min, max, clamp, distance2d = math.random, math.min, math.max, math.clamp, math.distance2d
	local math_ceil, math_floor, math_huge = math.ceil, math.floor, math.huge
	local CMD_MANUALFIRE, CMD_ATTACK, CMD_FIGHT, CMD_MOVE = CMD.MANUALFIRE, CMD.ATTACK, CMD.FIGHT, CMD.MOVE
	local CMD_WANTED_SPEED, OPT_SHIFT = GameCMD.WANTED_SPEED, CMD.OPT_SHIFT
	local COLUMNS = ai.CELLS.COLUMNS ---@type integer
	local mapsizeX = Game.mapSizeX --[[@as number]]
	local mapsizeZ = Game.mapSizeZ --[[@as number]]

	local spGetUnitNearestEnemy = Spring.GetUnitNearestEnemy
	local spGetUnitsInCylinder = Spring.GetUnitsInCylinder
	local spGetGroundHeight = Spring.GetGroundHeight
	local spGetUnitDefID = Spring.GetUnitDefID
	local spGetUnitPosition = Spring.GetUnitPosition
	local spGetUnitCommandCount = Spring.GetUnitCommandCount
	local spGetUnitAllyTeam = Spring.GetUnitAllyTeam
	local spIsUnitInLos = Spring.IsUnitInLos
	local spGetUnitIsBeingBuilt = Spring.GetUnitIsBeingBuilt
	local spGetUnitCurrentCommand = Spring.GetUnitCurrentCommand

	local ANTI_AIR, allyTeamOf, isDefenderAI = ai.ANTI_AIR, ai.allyTeamOf, ai.isDefenderAI
	local antiAirCount, antiAirWanted = ai.antiAirCount, ai.antiAirWanted
	local isBuilding, isCommander, canFly = ai.isBuilding, ai.isCommander, ai.canFly
	local isSupport, isScout, isFixed = ai.isSupport, ai.isScout, ai.isFixed
	local standsOnLand, standsOnWater = ai.standsOnLand, ai.standsOnWater
	local threat, staysBehind, standBack, speedOf = ai.threat, ai.staysBehind, ai.standBack, ai.speedOf
	local SimpleAITeamIDs, levelOf, viewOf, armies = ai.SimpleAITeamIDs, ai.levelOf, ai.viewOf, ai.armies
	local groupOf, orderOf, orderedAt, arrivedAt = ai.groupOf, ai.orderOf, ai.orderedAt, ai.arrivedAt
	local memberOf, guardOf, inRepair, fleesUntil = ai.memberOf, ai.guardOf, ai.inRepair, ai.fleesUntil
	local teams, TURNS, isProtected = ai.teams, ai.TURNS, ai.isProtected
	local RandomOwnBuilding, FightTowards, GiveOrderAt = ai.RandomOwnBuilding, ai.FightTowards, ai.GiveOrderAt
	local ThreatAt, IsReachable, BestTarget = ai.ThreatAt, ai.IsReachable, ai.BestTarget
	local Look, Seen = ai.Look, ai.Seen

	-- The type of an enemy that is only on radar is not known.
	function ai.NoticeAircraft(teamID, enemy)
		if enemy and spIsUnitInLos(enemy, allyTeamOf[teamID]) and canFly[spGetUnitDefID(enemy)] then
			antiAirWanted[teamID] = max(antiAirWanted[teamID], ANTI_AIR.SEEN)
		end
	end

	function ai.AnswerAirAttack(teamID, lostTurrets)
		local wanted = min(antiAirCount[teamID] + lostTurrets + 1, ANTI_AIR.MAX)
		antiAirWanted[teamID] = max(antiAirWanted[teamID], wanted)
	end

	-- Runs inside of Look, as enemies stand there too.
	local function IsOwnBaseWithin(unitID, x, z, radius)
		local allyTeamID = spGetUnitAllyTeam(unitID)
		local units = spGetUnitsInCylinder(x, z, radius)
		for i = 1, #units do
			local otherDefID = spGetUnitDefID(units[i])
			if (isBuilding[otherDefID] or isCommander[otherDefID]) and spGetUnitAllyTeam(units[i]) == allyTeamID then
				return true
			end
		end
		return false
	end

	-- Returns true after ordering a shot, which another order in the same visit would replace.
	function ai.FireManualWeapon(unitID, manualFire)
		local range, reload, canManualFire, stockpiles = manualFire[1], manualFire[2], manualFire[3], manualFire[4]
		local blastRadius = manualFire[5]
		if stockpiles and Spring.GetUnitStockpile(unitID) <= 0 then
			return false
		end
		if random(0, math_ceil(reload / (ai.SimpleAITeamIDsCount * 2))) ~= 0 then
			return false
		end
		local nearestEnemy = spGetUnitNearestEnemy(unitID, range, true, true, false)
		if not nearestEnemy then
			return false
		end
		local teamID = ai.slotTeamID
		local enemyX, _, enemyZ, enemyDefID = Seen(teamID, nearestEnemy) -- no type for an unknown radar dot, which is shot at
		if not (enemyX and enemyZ) then
			return false
		elseif stockpiles then
			if Look(teamID, IsOwnBaseWithin, unitID, enemyX, enemyZ, blastRadius) then
				return false
			end
		elseif canFly[enemyDefID] then
			return false -- the shot goes to the ground below it and would replace the unit's queue
		end
		local cmdID = canManualFire and CMD_MANUALFIRE or CMD_ATTACK
		GiveOrderAt(unitID, cmdID, enemyX, spGetGroundHeight(enemyX, enemyZ), enemyZ, 0)
		return true
	end

	---@alias SimpleAIPlace { x: number, z: number }

	-- Members with one goal. Each one gets its order at its next visit after the goal changed.
	---@class SimpleAIGroup
	---@field teamID integer
	---@field state "gather" | "alarm" | "march" | "attack" | "hold" | "scout"
	---@field kind SimpleAIGround of a wave or scout, on which all its members can stand
	---@field goal SimpleAIPlace
	---@field waterGoal SimpleAIPlace of members that cannot stand on land
	---@field target SimpleAIPlace? of a wave, also while it marches to a place before it
	---@field cell integer? of its target, or of the place a scout looks at
	---@field cmdID integer CMD.FIGHT or CMD.MOVE
	---@field order integer number of the goal
	---@field count integer members
	---@field threat number of all members
	---@field share number of the margins of its level: the strength it needs at its target when it has marched there, 0 = any
	---@field nextGoal SimpleAIPlace? where it goes on to while its goal is a place on the way around turrets
	---@field isAtFront boolean? it gathers at the forward point first and marches from there
	---@field lowAt number? the first scan that showed it under the odds of `leave`, until they are even again
	---@field isInContact boolean? of a wave, it met enemies who are enough to stop it at its last turn
	---@field endedBy string? why it is over: alarm, beaten, left, stuck, no_target or joined
	---@field since integer frame in which it got the goal
	---@field gatherFrom integer? frame in which the first members were there, on the march
	---@field from SimpleAIPlace? where it comes from, when its members stand in lines
	---@field lines table<number, SimpleAIPlace> their goals by the distance behind the first line, filled as they are needed
	---@field pace number? elmos per second that no member in front goes beyond
	---@field nearest number least distance from the goal so far, of the members that have not reached it
	---@field progressAt integer frame in which one of them last came closer or reached it
	---@field place SimpleAIPlace of a wave, where that one was, at first where it gathered
	---@field launched number threat of all that ever joined, without those that come back from their repair
	---@field centre SimpleAIPlace? the mean of its members' places, until the first one use `place`
	---@field follow SimpleAIPlace? the centre as those that follow it last heard of it
	---@field rear SimpleAIPlace? behind that place, for the units that stay behind
	---@field followOrder integer? number of these two
	---@field joined SimpleAIGroup? the larger wave that took its members in
	---@field isThere boolean? a member has reached the goal
	---@field inLine table<number, integer?> by the same distance, how many have got a place in that line
	---@field isWaiting boolean? those at home stand beside their turret for construction, as an alarm is too much for them
	---@field siege SimpleAISiege? of a turret near its target, while units of a longer range shoot at it
	---@field muster SimpleAIMuster? while it forms its line before an attack
	---@field closesUp boolean? on the march, those ahead wait for those behind
	---@field isFormed boolean? its members have got their own places in a line for this goal
	---@field linedAt integer? frame in which it last began to form one
	--- What waves.lua notes about the walk to its goal:
	---@field walk integer? number of that goal
	---@field mark SimpleAIPlace? where its centre was when it last had moved on
	---@field walkEnds number? frame in which it counts as stuck when nobody has arrived
	--- And about what it does on the side:
	---@field field SimpleAIFieldObjective? of a wave, the field of wrecks at its target, listed in ai.heldFields
	---@field isQueued boolean? ReactInContact will look at it
	---@field holdsUntil integer? frame until which it stays at the field, in the state "hold"
	---@field lookAt integer? frame in which it asks again which of the outer metal spots it should hold
	---@field mendsUntil integer? frame until which it waits for its repair where it won a fight
	---@field loots integer? extractors beside its way that it took on this march
	---@field resume SimpleAIResume? what it goes on with when it is done at its present target
	--- Counted at the start of each turn:
	---@field fighters integer members that do not stay behind
	---@field present number threat of the members near its centre
	---@field expected number threat of those of them that have to gather
	---@field arrived number threat of those of them that are where it gathers

	---@class SimpleAIMember
	---@field x number? where it was at its last visit
	---@field z number?
	---@field isAway boolean? too far from the centre of its wave
	---@field isBack boolean? it comes from a forward point and was not near its wave yet, so it is not lost
	---@field lateFor integer? number of the goal of a march that it joined on the way, for which nobody waits for it
	---@field line SimpleAIPlace? its own place in a line or around a turret
	---@field lineOrder integer? number of the goal that this belongs to

	---@class SimpleAISiege
	---@field x number of the turret
	---@field z number
	---@field cell integer
	---@field reach number its range
	---@field from SimpleAIPlace where the wave came from
	---@field stands table<integer, number?> by unitDefID, how far from the turret the types stop that reach it from there
	---@field order integer number of their goal
	---@field since integer frame
	---@field startedAt integer? frame in which the first of them was there
	---@field waitsAt SimpleAIPlace? out of its reach, for the others while they wait
	---@field waitOrder integer number of that goal
	---@field inLine integer how many have got a place

	---@class SimpleAIMuster
	---@field reach number of the enemy units there, as far as their types are known
	---@field units integer[] those that form the line
	---@field ends number frame in which it goes at the latest

	---@class SimpleAIResume
	---@field state "march" | "hold"
	---@field goal SimpleAIPlace
	---@field nextGoal SimpleAIPlace?
	---@field target SimpleAIPlace
	---@field cell integer
	---@field field SimpleAIFieldObjective?
	---@field holdsUntil integer?

	---@class SimpleAIAlarm
	---@field x number
	---@field z number
	---@field strength number
	---@field answerAt number frame from which home reacts
	---@field last integer frame in which the danger was last seen
	---@field isFar boolean? only a building far from the base was lost
	---@field isAtProtected boolean? at the base of an ally that is protected, whatever the odds

	local paceOf = {} ---@type table<integer, number?> by unitID, elmos per second to which it is limited

	---@return SimpleAIGroup
	local function NewGroup(teamID)
		return { teamID = teamID, count = 0, threat = 0, arrived = 0, launched = 0 } --[[@as SimpleAIGroup]]
	end

	local function IsOnMap(x, z)
		return x == clamp(x, 0, mapsizeX - 1) and z == clamp(z, 0, mapsizeZ - 1)
	end

	-- Unarmed aircraft are of no kind.
	local function IsOfKind(unitDefID, kind)
		if canFly[unitDefID] or kind == "air" then
			return canFly[unitDefID] and kind == "air" and threat[unitDefID] > 0
		end
		return (kind == "water" or standsOnLand[unitDefID]) and (kind == "land" or standsOnWater[unitDefID])
	end

	local function CountMember(group, unitDefID, change)
		group.count = group.count + change
		group.threat = group.threat + threat[unitDefID] * change
	end

	local function JoinGroup(unitID, unitDefID, group)
		if groupOf[unitID] then
			CountMember(groupOf[unitID], unitDefID, -1)
		end
		CountMember(group, unitDefID, 1)
		group.launched = group.launched + threat[unitDefID]
		groupOf[unitID], orderOf[unitID], arrivedAt[unitID] = group, nil, nil
		local member = memberOf[unitID] or {}
		member.isAway, member.isBack, member.lateFor = nil, nil, group.state == "march" and group.order or nil
		memberOf[unitID] = member
	end

	-- The same members, or all without a kind, change to another group, except for those that fit into `staying`.
	local function MoveMembers(from, to, kind, staying)
		for _, unitID in ipairs(ai.slotUnits) do
			local unitDefID = groupOf[unitID] == from and spGetUnitDefID(unitID)
			if unitDefID and (not kind or (arrivedAt[unitID] and IsOfKind(unitDefID, kind))) then
				local value = threat[unitDefID]
				if value > 0 and value <= staying then
					staying = staying - value
				else
					JoinGroup(unitID, unitDefID, to)
				end
			end
		end
	end

	local function SetGoal(group, state, cmdID, goal, waterGoal)
		ai.lastGroupOrder = ai.lastGroupOrder + 1
		group.order, group.state, group.cmdID = ai.lastGroupOrder, state, cmdID
		group.goal, group.waterGoal = goal, waterGoal or goal
		group.since, group.arrived = ai.slotFrame, 0
		group.nearest, group.progressAt = math_huge, ai.slotFrame
		group.gatherFrom, group.from, group.pace = nil, nil, nil
		group.nextGoal, group.isAtFront, group.isThere = nil, nil, nil
		group.siege, group.isWaiting, group.mendsUntil, group.holdsUntil = nil, nil, nil, nil
		group.muster, group.isFormed = nil, nil
	end

	local SHARES = { 1, 1.5, 0.5 } -- of the distance from home

	-- The first place that the kind can get to, or the base.
	---@return SimpleAIPlace
	local function RallyPoint(base, kind, enemyX, enemyZ, distance)
		local way = max(distance2d(base.x, base.z, enemyX, enemyZ), 1)
		local dirX, dirZ = (enemyX - base.x) / way * distance, (enemyZ - base.z) / way * distance
		for _, turn in ipairs(TURNS) do
			for _, share in ipairs(SHARES) do
				local x = base.x + (dirX * turn[1] - dirZ * turn[2]) * share
				local z = base.z + (dirX * turn[2] + dirZ * turn[1]) * share
				if IsOnMap(x, z) and IsReachable(kind, base.x, base.z, x, z) then
					return { x = x, z = z }
				end
			end
		end
		return base
	end

	-- Of a number for each cell, those around a place.
	local function SumAround(perCell, x, z)
		local cell, sum = ai.CellAt(x, z), 0 ---@type integer, number
		local column = (cell - 1) % COLUMNS
		for rowStart = cell - COLUMNS, cell + COLUMNS, COLUMNS do
			for other = rowStart - (column > 0 and 1 or 0), rowStart + (column < COLUMNS - 1 and 1 or 0) do
				sum = sum + (perCell[other] or 0)
			end
		end
		return sum
	end

	-- Of those at home, but not the members of a wave that was called back and is still far out. Once in each turn of the team.
	local function StrengthAtHome(teamID, army)
		if army.atHome then
			return army.atHome
		end
		local strength, base, alarm = 0, army.base, army.alarm ---@type number, SimpleAIPlace, SimpleAIAlarm
		for _, unitID in ipairs(Spring.GetTeamUnits(teamID) or {}) do
			local member = groupOf[unitID] == army.home and memberOf[unitID]
			local x, z = member and member.x, member and member.z
			if x and z and min(distance2d(x, z, base.x, base.z), distance2d(x, z, alarm.x, alarm.z)) <= HOME_RANGE then
				local unitDefID = spGetUnitDefID(unitID) --[[@as integer]]
				strength = strength + threat[unitDefID]
			end
		end
		ai.queriesLeft = ai.queriesLeft - 1 - army.home.count / UNITS_PER_QUERY
		army.atHome = strength
		return strength
	end

	-- With the dial `alarmOdds`: whether those at home of all teams that have this alarm are a match for the danger, with the
	-- waves and the units of humans that are there already.
	local function DaresToAnswer(teamID, home, alarm)
		local odds = levelOf[teamID].alarmOdds * (home.state == "alarm" and STAY_SHARE or 1)
		if odds <= 0 or alarm.isAtProtected then
			return true
		end
		local strength = SumAround(viewOf[teamID].humanCover, alarm.x, alarm.z) + ai.CoverAt(teamID, alarm.x, alarm.z)
		for _, otherID in ipairs(SimpleAITeamIDs) do
			local army = allyTeamOf[otherID] == allyTeamOf[teamID] and armies[otherID]
			local other = army and army.alarm
			if army and other and distance2d(other.x, other.z, alarm.x, alarm.z) <= ALARM_RANGE then
				strength = strength + StrengthAtHome(otherID, army)
			end
		end
		return strength >= odds * alarm.strength
	end

	-- Where those at home wait for a danger that is too much for them.
	---@return SimpleAIPlace
	local function RefugeOf(teamID, army)
		local x, z, turretID = ai.RepairPlace(teamID)
		return turretID and { x = x, z = z } or army.rally
	end

	function ai.PlanHome(teamID, army, alarm)
		local home, base, last = army.home, army.base, army.rallyBase
		local hasMoved = not last or distance2d(base.x, base.z, last.x, last.z) > HOME_MOVED
		if hasMoved then
			local enemyX, enemyZ = BestTarget(teamID, "air", base.x, base.z, levelOf[teamID].waveMetal, 0)
			if not enemyX then -- most maps are symmetrical
				enemyX, enemyZ = mapsizeX - base.x, mapsizeZ - base.z
			end
			local distance = isDefenderAI[teamID] and DEFENDER_RALLY_DISTANCE or RALLY_DISTANCE
			army.rally = RallyPoint(base, "land", enemyX, enemyZ, distance)
			army.waterRally = RallyPoint(base, "water", enemyX, enemyZ, distance)
			army.rallyBase = base
		end
		army.atHome = nil
		if alarm and not DaresToAnswer(teamID, home, alarm) then
			local place = RefugeOf(teamID, army)
			local isThere = home.isWaiting and distance2d(home.goal.x, home.goal.z, place.x, place.z) <= ALARM_MOVED
			if not isThere then
				SetGoal(home, "gather", CMD_MOVE, place, army.waterRally)
				home.isWaiting = true
			end
		elseif alarm then
			if home.state ~= "alarm" or distance2d(home.goal.x, home.goal.z, alarm.x, alarm.z) > ALARM_MOVED then
				SetGoal(home, "alarm", CMD_FIGHT, alarm)
			end
		elseif home.state ~= "gather" or hasMoved or home.isWaiting then
			SetGoal(home, "gather", CMD_MOVE, army.rally, army.waterRally) -- a beaten wave would stop to fight
		end
	end

	-- The ally that this team watches over: a protected one to whose base no other team of SimpleAI is nearer.
	---@return integer? teamID
	local function WatchedBy(teamID)
		for _, protectedID in ipairs(next(isProtected) and SimpleAITeamIDs or {}) do
			local base = isProtected[protectedID] and armies[protectedID] and armies[protectedID].base
			if base and allyTeamOf[protectedID] == allyTeamOf[teamID] then
				local nearestID, least = nil, math_huge ---@type integer?, number
				for _, otherID in ipairs(SimpleAITeamIDs) do
					local isAlly = allyTeamOf[otherID] == allyTeamOf[teamID] and not ai.isAdopted[otherID]
					local other = isAlly and not isProtected[otherID] and armies[otherID]
					if other and not select(3, Spring.GetTeamInfo(otherID, false)) then
						local distance = distance2d(base.x, base.z, other.base.x, other.base.z)
						if distance < least or (distance == least and otherID < nearestID) then
							nearestID, least = otherID, distance
						end
					end
				end
				if nearestID == teamID then
					return protectedID
				end
			end
		end
	end

	-- From those at home, the nearest to the place first.
	local function FillWatch(army, place)
		local home, watch = army.home, army.watch
		local all = home.count + watch.count
		local missing = min(max(math_ceil(WATCH.SHARE * all), WATCH.UNITS), all - 1) - watch.count
		if missing <= 0 then
			return
		end
		ai.queriesLeft = ai.queriesLeft - home.count / UNITS_PER_QUERY
		local free = {} ---@type table[]
		for _, unitID in ipairs(ai.slotUnits) do
			local unitDefID, member = groupOf[unitID] == home and spGetUnitDefID(unitID), memberOf[unitID]
			local x, z = member and member.x, member and member.z
			if unitDefID and x and z and distance2d(x, z, army.base.x, army.base.z) <= HOME_RANGE then
				local isFit = threat[unitDefID] > 0 and not (canFly[unitDefID] or staysBehind[unitDefID])
				if isFit and IsReachable(ai.GroundOf(unitDefID), x, z, place.x, place.z) then
					local distance = distance2d(x, z, place.x, place.z)
					free[#free + 1] = { unitID = unitID, defID = unitDefID, distance = distance }
				end
			end
		end
		table.sort(free, function(a, b)
			return a.distance < b.distance or (a.distance == b.distance and a.unitID < b.unitID)
		end)
		for i, unit in ipairs(free) do
			if i <= missing then
				JoinGroup(unit.unitID, unit.defID, watch)
			end
		end
	end

	-- They stand on the enemy's side of that base and go home when it can defend itself again, or when their own base is
	-- attacked.
	function ai.PlanWatch(teamID, army, alarm)
		local watchedID, watch = WatchedBy(teamID), army.watch
		local isCalled = alarm and alarm.isAtProtected
		local isAttacked = alarm
			and not isCalled
			and distance2d(alarm.x, alarm.z, army.base.x, army.base.z) <= ALARM_RANGE
		if not watchedID or isAttacked then
			if watch then
				MoveMembers(watch, army.home, nil, 0)
				army.watch = nil
			end
			return
		end
		watch = watch or NewGroup(teamID)
		army.watch = watch
		local other = armies[watchedID]
		local state, place = isCalled and "alarm" or "gather", isCalled and alarm or other.rally
		if watch.state ~= state or distance2d(watch.goal.x, watch.goal.z, place.x, place.z) > ALARM_MOVED then
			SetGoal(watch, state, CMD_FIGHT, place, not isCalled and other.waterRally or nil)
		end
		FillWatch(army, place)
	end

	---@return SimpleAIArmy
	function ai.NewArmy(teamID)
		-- With everything in sight a scout would get a new goal at home in every turn.
		local mayScout = not (isDefenderAI[teamID] or ai.seesAll[teamID])
		local x, _, z = spGetUnitPosition(RandomOwnBuilding(10) or ai.slotUnits[1]) ---@type any, any, any
		---@class SimpleAIArmy
		local army = {
			base = { x = x, z = z }, ---@type SimpleAIPlace where the team is at home in this turn
			home = NewGroup(teamID),
			atHome = nil, ---@type number? strength of those of them that are there in this turn, once somebody asks for it
			waves = {}, ---@type SimpleAIGroup[] those that are out
			guards = NewGroup(teamID), -- each one follows a builder, see guardOf, so it has no goal
			watch = nil, ---@type SimpleAIGroup? those at the base of an ally that is protected
			scout = nil, ---@type SimpleAIGroup?
			frontGroup = nil, ---@type SimpleAIGroup? those that wait at the forward point, neither in `waves` nor at home
			isFarAhead = false, -- its side, at the last search for a target
			-- Frame from which it may have a new scout, math.huge = never.
			scoutFrom = mayScout and levelOf[teamID].scout < math_huge and 0 or math_huge, ---@type number
			scoutOrderFrom = 0, -- frame from which a factory may get an order for one
			alarm = nil, ---@type SimpleAIAlarm?
			nextWaveAt = (ai.isAdopted[teamID] and ai.slotFrame or 0) + levelOf[teamID].firstWave, -- at the earliest
			waitFrom = ai.slotFrame, -- the last frame with nobody at home
			waveFactor = random(80, 120) / 100, -- its own share of the wave size
			skip = {}, ---@type table<integer, integer?> cell -> frame until which it is no target
			unreached = {}, ---@type table<integer, integer?> the same, of cells that an attack did not get to
			rally = nil, ---@type any the SimpleAIPlace where home gathers
			waterRally = nil, ---@type any the same for units that cannot stand on land
			rallyBase = nil, ---@type SimpleAIPlace? its base when these two were chosen
			follower = nil, ---@type integer? the resurrection bot that goes behind its largest wave, see repair.lua
			wonAt = nil, ---@type { x: number, z: number, ends: integer }? where that bot goes for wrecks after a won fight
		}
		return army
	end

	local function GetAlarm(teamID)
		local alarm = armies[teamID] and armies[teamID].alarm
		return alarm and ai.slotFrame >= alarm.answerAt and alarm or nil
	end

	-- At the end of the builder's work, also of one without a guard.
	function ai.DropEscort(builderID)
		local guardID = guardOf[builderID]
		local group = guardID and groupOf[guardID]
		if guardID and group then
			guardOf[builderID] = nil
			JoinGroup(guardID, spGetUnitDefID(guardID), armies[group.teamID].home)
		end
	end

	-- Strength of the waves of its side near the place, for builders that go where the army stands. Aircraft hold no ground.
	function ai.CoverAt(teamID, x, z)
		local cover = 0 ---@type number
		for _, otherID in ipairs(SimpleAITeamIDs) do
			local army = allyTeamOf[otherID] == allyTeamOf[teamID] and armies[otherID]
			for _, wave in ipairs(army and army.waves or {}) do
				local isNear = distance2d(x, z, wave.place.x, wave.place.z) <= COVER_RANGE
				cover = cover + (isNear and wave.kind ~= "air" and wave.threat or 0)
			end
		end
		return cover
	end

	-- By units of its side on the ground, also those of a human, as the last scan counted them.
	function ai.IsCovered(x, z, teamID)
		local share = levelOf[teamID].cover
		local cover = share > 0 and SumAround(viewOf[teamID].cover, x, z) or 0
		if cover < LEAST_COVER then
			return false
		end
		local mobile, fixed = ai.KnownAround(teamID, x, z)
		return cover >= share * (mobile + fixed)
	end

	-- A guard for a constructor with a place far from the base: the nearest armed unit at home that can get there. Asked for
	-- at each place that a builder is sent to; it may already have begun to build there.
	function ai.AskEscort(builderID, teamID, x, z)
		local army = armies[teamID]
		if not army or army.guards.count >= levelOf[teamID].escorts or army.home.count < ESCORT.LEAST_HOME then
			return
		elseif guardOf[builderID] or distance2d(x, z, army.base.x, army.base.z) <= ESCORT.DISTANCE then
			return
		end
		local builderDefID = spGetUnitDefID(builderID) --[[@as integer]]
		if isCommander[builderDefID] or canFly[builderDefID] or GetAlarm(teamID) then
			return
		end
		local builderX, _, builderZ = spGetUnitPosition(builderID)
		---@cast builderX number
		local units = Spring.GetTeamUnits(teamID) -- the slot can be another team's
		ai.queriesLeft = ai.queriesLeft - 1 - army.home.count / UNITS_PER_QUERY
		local guardID, guardDefID, least = nil, nil, math_huge ---@type integer?, integer?, number
		for i = 1, #units do
			local unitID = units[i]
			local unitDefID = groupOf[unitID] == army.home and spGetUnitDefID(unitID)
			if unitDefID and threat[unitDefID] > 0 and not canFly[unitDefID] then
				local unitX, _, unitZ = spGetUnitPosition(unitID)
				---@cast unitX number
				local distance = distance2d(unitX, unitZ, builderX, builderZ)
				if distance < least and IsReachable(ai.GroundOf(unitDefID), unitX, unitZ, x, z) then
					guardID, guardDefID, least = unitID, unitDefID, distance
				end
			end
		end
		if guardID then
			JoinGroup(guardID, guardDefID, army.guards)
			guardOf[builderID] = guardID
			Spring.GiveOrderToUnit(guardID, CMD.GUARD, builderID, 0)
		end
	end

	local function LimitSpeed(unitID, pace)
		if paceOf[unitID] ~= pace then
			paceOf[unitID] = pace
			ai.armyOrdersLeft = ai.armyOrdersLeft - 1
			Spring.GiveOrderToUnit(unitID, CMD_WANTED_SPEED, pace or 0, 0)
		end
	end

	-- Whether a unit that stays behind walks from an enemy now. Its orders do not tell, as it always has one to move.
	local function Flees(unitID, teamID)
		local now = ai.slotFrame
		if now < (fleesUntil[unitID] or 0) and spGetUnitCommandCount(unitID) > 0 then
			return true
		end
		local enemy = FLEE_FRAMES > 0 and ai.ThreatNear(unitID, teamID) or nil
		fleesUntil[unitID] = enemy and now + FLEE_FRAMES or nil
		if enemy then
			ai.armyOrdersLeft = ai.armyOrdersLeft - 1
			ai.FleeFrom(unitID, teamID, enemy)
			orderOf[unitID] = nil
		end
		return enemy ~= nil
	end

	-- How far beside the middle the next one of a line stands, left and right in turn. Then the line fills up again.
	local function BesideOf(taken, most)
		local number = taken % (2 * most + 1)
		return math_ceil(number / 2) * SPREAD.STEP * (number % 2 == 0 and -1 or 1)
	end

	-- Whether the unit could stand there, as far as the ground tells. Its place in a line can be beside a cliff.
	local function CanStandAt(unitDefID, kind, from, x, z)
		return IsOnMap(x, z)
			and IsReachable(kind, from.x, from.z, x, z)
			and Spring.TestMoveOrder(unitDefID, x, spGetGroundHeight(x, z), z, 0, 0, 0, true, false)
	end

	-- Its own place in the line of its range, across the way on which the wave comes. Chosen once for each goal.
	local function SpreadGoal(wave, unitDefID, member, line, back)
		if member.lineOrder ~= wave.order then
			local goal, from = wave.goal, wave.from
			local way = max(distance2d(goal.x, goal.z, from.x, from.z), 1)
			local most = SPREAD.MOST ---@type integer
			if wave.state == "attack" then
				most = min(most, math_floor(SPREAD.RANGE * ai.groundRange[unitDefID] / SPREAD.STEP))
			end
			local beside = BesideOf(wave.inLine[back] or 0, most)
			wave.inLine[back] = (wave.inLine[back] or 0) + 1
			local x, z = line.x + (goal.z - from.z) / way * beside, line.z - (goal.x - from.x) / way * beside
			member.line = CanStandAt(unitDefID, wave.kind, line, x, z) and { x = x, z = z } or nil
			member.lineOrder = wave.order
		end
		return member.line or line
	end

	-- Units of a longer range stay behind the others, as far as their range allows and the ground too.
	local function LineGoal(wave, unitDefID, member)
		local goal, from, level = wave.goal, wave.from, levelOf[wave.teamID]
		if not from or canFly[unitDefID] then
			return goal
		end
		if wave.isFormed then
			return member.lineOrder == wave.order and member.line or goal -- the middle for those that joined since then
		end
		local isSpread, back = level.spread > 0, level.lines > 0 and standBack[unitDefID] or 0
		back = isSpread and ai.isFront[unitDefID] and -SPREAD.AHEAD or back
		local line = back == 0 and goal or wave.lines[back]
		if not line then
			local share = min(back / max(distance2d(goal.x, goal.z, from.x, from.z), 1), 1) ---@type number
			local x, z = goal.x + (from.x - goal.x) * share, goal.z + (from.z - goal.z) * share
			line = IsOnMap(x, z) and IsReachable(wave.kind, goal.x, goal.z, x, z) and { x = x, z = z } or goal
			wave.lines[back] = line
		end
		return isSpread and SpreadGoal(wave, unitDefID, member, line, back) or line
	end

	-- All members on the ground that are there, by rows of the same distance behind the goal: those of a longer range stand so
	-- much further behind that all begin to shoot at the same time.
	local function RowsOf(wave, dirX, dirZ)
		local rows, backs = {}, {} ---@type table<number, table[]>, number[]
		local places, shortest = {}, math_huge ---@type table[], number
		for _, unitID in ipairs(ai.slotUnits) do
			local unitDefID, member = groupOf[unitID] == wave and spGetUnitDefID(unitID), memberOf[unitID]
			local stands = unitDefID and not (canFly[unitDefID] or staysBehind[unitDefID])
			local x, z = member and member.x, member and member.z
			if unitDefID and stands and member and x and z and not member.isAway then
				local width = UnitDefs[unitDefID].xsize * 8 + LINE.GAP
				local side = z * dirX - x * dirZ -- across the way
				places[#places + 1] =
					{ unitID = unitID, defID = unitDefID, member = member, side = side, width = width }
				shortest = min(shortest, ai.groundRange[unitDefID])
			end
		end
		for _, place in ipairs(places) do
			local back = min(ai.groundRange[place.defID] - shortest, LINE.MOST_BACK) ---@type number
			back = math_floor(back / LINE.DEPTH + 0.5) * LINE.DEPTH
			if not rows[back] then
				rows[back], backs[#backs + 1] = {}, back
			end
			table.insert(rows[back], place)
		end
		table.sort(backs)
		return rows, backs
	end

	local function IsLeftOf(a, b)
		return a.side < b.side or (a.side == b.side and a.unitID < b.unitID)
	end

	-- Each of them gets its own place in a line through the goal of the wave, across the way there, in the order in which they
	-- stand now. At the attack no further beside the target than they reach.
	---@param dirX number of the way
	---@param dirZ number
	---@param isAttack boolean?
	---@return integer[] units that have got one
	function ai.LineUp(wave, dirX, dirZ, isAttack)
		local rows, backs = RowsOf(wave, dirX, dirZ)
		local goal, units = wave.goal, {} ---@type SimpleAIPlace, integer[]
		for _, back in ipairs(backs) do
			local row, width = rows[back], 0 ---@type table[], number
			table.sort(row, IsLeftOf)
			for _, place in ipairs(row) do
				width = width + place.width
			end
			local count = math_ceil(width / LINE.WIDTH) ---@type integer
			local half, at = width / count / 2, 0 ---@type number, number
			for i, place in ipairs(row) do
				local unitDefID, member = place.defID, place.member
				local beside, behind = (at + place.width / 2) / count - half, back ---@type number, number
				at = at + place.width
				if isAttack then
					beside = beside * min(SPREAD.RANGE * ai.groundRange[unitDefID] / half, 1)
				else
					behind = behind + (i - 1) % count * LINE.DEPTH
				end
				local x, z = goal.x - dirX * behind - dirZ * beside, goal.z - dirZ * behind + dirX * beside
				member.line = CanStandAt(unitDefID, wave.kind, goal, x, z) and { x = x, z = z } or nil
				member.lineOrder = wave.order
				units[#units + 1] = place.unitID
			end
		end
		ai.queriesLeft = ai.queriesLeft - #units / UNITS_PER_QUERY
		return units
	end

	-- On an arc around the turret, from which the type just reaches it.
	local function SiegeGoal(wave, unitDefID, member)
		local siege = wave.siege
		if member.lineOrder ~= siege.order then
			local distance, x, z = siege.stands[unitDefID], siege.from.x - siege.x, siege.from.z - siege.z
			local beside = BesideOf(siege.inLine, SPREAD.MOST)
			siege.inLine = siege.inLine + 1
			local way = max(distance2d(x, z, 0, 0), 1)
			x, z = x / way * distance - z / way * beside, z / way * distance + x / way * beside
			local scale = distance / distance2d(x, z, 0, 0)
			x, z = siege.x + x * scale, siege.z + z * scale
			member.line = CanStandAt(unitDefID, wave.kind, siege.from, x, z) and { x = x, z = z } or nil
			member.lineOrder = siege.order
		end
		return member.line or siege.from
	end

	-- Where a member should go, the number of that goal and the order. Nothing before a new wave knows its centre.
	---@return SimpleAIPlace?, any, any
	local function DutyOf(unitDefID, army, group, member)
		local isBehind, flies = staysBehind[unitDefID], canFly[unitDefID]
		if group.target and isBehind then
			return group.rear, group.followOrder, CMD_MOVE
		elseif group.target then
			local isEarly = flies and group.kind ~= "air" and group.state == "march"
			if group.follow and (member.isAway or isEarly) then
				return group.follow, group.followOrder, CMD_MOVE
			end
			local siege = group.siege
			if siege and siege.stands[unitDefID] then
				return SiegeGoal(group, unitDefID, member), siege.order, CMD_ATTACK
			elseif siege and siege.waitsAt then
				return siege.waitsAt, siege.waitOrder, CMD_FIGHT
			end
			return LineGoal(group, unitDefID, member), group.order, group.cmdID
		elseif isBehind and group.state == "alarm" then
			return standsOnLand[unitDefID] and army.rally or army.waterRally, group.order, CMD_MOVE
		end
		return (standsOnLand[unitDefID] or flies) and group.goal or group.waterGoal, group.order, group.cmdID
	end

	-- On a march that closes up those ahead of the centre go slower and those behind it as fast as they can.
	---@return number?
	local function PaceIn(wave, distance)
		local centre, goal = wave.centre, wave.goal
		if not (wave.closesUp and centre) or wave.isAtFront then
			return wave.pace
		end
		local ahead = distance2d(centre.x, centre.z, goal.x, goal.z) - distance
		return ahead > CLOSE_UP.RANGE and CLOSE_UP.SHARE * wave.pace or ahead >= -CLOSE_UP.RANGE and wave.pace or nil
	end

	function ai.VisitArmyUnit(unitID, unitDefID, teamID)
		local pace, isBehind = paceOf[unitID], staysBehind[unitDefID]
		if ai.SendToRepair(unitID, unitDefID, teamID) then
			paceOf[unitID] = pace -- LeaveGroup forgot it
			LimitSpeed(unitID, nil)
			return
		elseif isSupport[unitDefID] and not isBehind then
			if ai.canResurrect[unitDefID] then
				ai.VisitResurrector(unitID, unitDefID, teamID)
				return
			end
			local targetUnit = spGetUnitCommandCount(unitID) == 0 and RandomOwnBuilding(10)
			if targetUnit then
				FightTowards(unitID, targetUnit)
			end
			return
		end
		local army = armies[teamID] --[[@as SimpleAIArmy]]
		local group, now = groupOf[unitID], ai.slotFrame
		if not group then
			local isWaiting = LETS_RESURRECTED_WAIT and spGetUnitCurrentCommand(unitID) == CMD.WAIT
			if isWaiting or spGetUnitIsBeingBuilt(unitID) then
				return
			end
			group = army.home
			if isScout[unitDefID] and not (isBehind or army.scout) and now >= army.scoutFrom then
				group = NewGroup(teamID)
				group.kind = canFly[unitDefID] and "air" or standsOnLand[unitDefID] and "land" or "water"
				SetGoal(group, "scout", CMD_MOVE, army.base) -- until the next turn
				army.scout = group
			end
			JoinGroup(unitID, unitDefID, group)
		elseif group == army.guards then
			LimitSpeed(unitID, nil)
			return
		elseif group == army.frontGroup and canFly[unitDefID] then -- aircraft wait at home for the next attack
			group = army.home
			JoinGroup(unitID, unitDefID, group)
		end

		local unitX, _, unitZ = spGetUnitPosition(unitID)
		---@cast unitX number
		---@cast unitZ number
		if group == army.home and army.waves[1] and levelOf[teamID].regroup > 0 then
			local wave = ai.WaveNear(army, unitDefID, unitX, unitZ)
			if wave then
				JoinGroup(unitID, unitDefID, wave)
				group = wave
			end
		end
		local member = memberOf[unitID] --[[@as SimpleAIMember]]
		member.x, member.z = unitX, unitZ
		if isBehind and Flees(unitID, teamID) then
			return
		end
		local goal, order, cmdID = DutyOf(unitDefID, army, group, member)
		if not goal then
			return
		end
		local distance = distance2d(unitX, unitZ, goal.x, goal.z)
		local isThere, siege = distance <= ARRIVED_RANGE, group.siege
		if group == army.scout then
			group.centre = { x = unitX, z = unitZ }
		elseif siege and order == siege.order and distance <= SIEGE_THERE then
			siege.startedAt = siege.startedAt or now
		end
		if order == group.order then -- the others do not tell how far the group is
			if isThere and arrivedAt[unitID] ~= order then
				arrivedAt[unitID] = order
				group.nearest, group.progressAt, group.isThere = math_huge, now, true
			elseif not isThere and distance <= group.nearest - 100 then
				group.nearest, group.progressAt = distance, now
				group.place = { x = unitX, z = unitZ }
			end
		end
		local isRecent = now - (orderedAt[unitID] or 0) <= REPEAT_FRAMES
		local hasOrder = orderOf[unitID] == order and (isThere or isRecent or spGetUnitCommandCount(unitID) > 0)
		if not hasOrder and ai.armyOrdersLeft > 0 then -- when none is left, its next visit gives it the order
			local isSiege = cmdID == CMD_ATTACK
			ai.armyOrdersLeft = ai.armyOrdersLeft - (isSiege and 2 or 1)
			orderOf[unitID], orderedAt[unitID] = order, now
			local x, z = goal.x, goal.z
			if goal ~= member.line then -- a place that others have too
				x = clamp(x + random(-100, 100), 0, mapsizeX - 1)
				z = clamp(z + random(-100, 100), 0, mapsizeZ - 1)
			end
			GiveOrderAt(unitID, isSiege and CMD_MOVE or cmdID, x, spGetGroundHeight(x, z), z, nil, 0)
			if isSiege and siege then
				-- At the ground, as it may not see the turret from there. A new goal ends it.
				GiveOrderAt(unitID, cmdID, siege.x, spGetGroundHeight(siege.x, siege.z), siege.z, nil, OPT_SHIFT)
			end
		end
		if ai.armyOrdersLeft > 0 then
			local limit = group.pace and PaceIn(group, distance) ---@type number?
			-- Those behind the wave have to catch up when they started later.
			local isFree = member.isAway or isBehind or canFly[unitDefID]
			if limit and (isFree or speedOf[unitDefID] <= limit) then
				limit = nil
			end
			LimitSpeed(unitID, limit)
		end
	end

	-- For units that are gone, change team or go away for their repair.
	function ai.LeaveGroup(unitID)
		local group = groupOf[unitID] --[[@as SimpleAIGroup]]
		local unitDefID = group and spGetUnitDefID(unitID)
		if unitDefID then
			CountMember(group, unitDefID, -1)
		end
		local army = group and armies[group.teamID]
		if army and army.scout == group then
			army.scout, army.scoutFrom = nil, ai.slotFrame + levelOf[group.teamID].scout
		elseif army and army.guards == group then
			for builderID, guardID in pairs(guardOf) do -- the order does not matter
				guardOf[builderID] = guardID ~= unitID and guardID or nil
			end
		end
		groupOf[unitID], orderOf[unitID], orderedAt[unitID], arrivedAt[unitID] = nil, nil, nil, nil
		inRepair[unitID], memberOf[unitID] = nil, nil
		paceOf[unitID] = nil -- the game lifts the limit of a unit that is dead or given away
	end

	-- A unit that comes back from its repair joins the wave that it left, unless that is over or the unit was at home and
	-- would be lost on the way. The wave launched it already, so it does not count again, but it does for a larger one that
	-- took in its wave. When its wave is over, one at a forward point joins those that wait at the point of its team.
	function ai.RejoinGroup(unitID, unitDefID, group, wasAhead)
		local teamID = group.teamID
		local army, regroups = armies[teamID], levelOf[teamID].regroup > 0
		local hasLaunched = not group.joined
		while group.joined do
			group = group.joined
		end
		local x, _, z = spGetUnitPosition(unitID)
		---@cast x number
		---@cast z number
		if not table.contains(army.waves, group) then
			local front = wasAhead and ai.OpenFront(teamID, army, GetAlarm(teamID)) or nil
			if front then
				JoinGroup(unitID, unitDefID, front)
			end
			return front ~= nil
		elseif regroups and not wasAhead and ai.IsLost(army, group, x, z) then
			return false
		end
		local launched = group.launched
		JoinGroup(unitID, unitDefID, group)
		group.launched = hasLaunched and launched or group.launched
		local member = memberOf[unitID] --[[@as SimpleAIMember]]
		member.isAway = regroups or nil -- until it is seen to be near its wave
		member.isBack = wasAhead or nil
		return true
	end

	-- Of an own team or an ally. Allies know each other's start.
	---@return SimpleAIPlace
	local function BaseOf(teamID)
		local start = GG.teamStartPoints and GG.teamStartPoints[teamID] or { Spring.GetTeamStartPosition(teamID) }
		return armies[teamID] and armies[teamID].base or { x = start[1], z = start[3] }
	end

	-- Armed enemies in these cells near the base of a team: the place of the most, and the strength of all.
	---@return table? danger x, z and strength
	local function EnemiesNear(view, seenCells, teamID)
		local base = BaseOf(teamID)
		local enemyX, enemyZ ---@type number?, number?
		local strength, strongest = 0, 0
		for _, cell in ipairs(seenCells) do
			local x, z, here = view.mobileX[cell], view.mobileZ[cell], view.mobile[cell]
			if distance2d(base.x, base.z, x, z) <= ALARM_RANGE then
				strength = strength + here
				if here > strongest then
					enemyX, enemyZ, strongest = x, z, here
				end
			end
		end
		return enemyX and { x = enemyX, z = enemyZ, strength = strength } or nil
	end

	local function SetAlarm(teamID, x, z, strength, now, isFar)
		local army = armies[teamID] --[[@as SimpleAIArmy]]
		local alarm = army.alarm
		local answerAt = alarm and alarm.answerAt or now + levelOf[teamID].react * random(70, 130) / 100
		army.alarm = { x = x, z = z, strength = strength, answerAt = answerAt, last = now, isFar = isFar }
	end

	-- After each scan of the view. A team answers the enemies that are nearest to it, near its own base or that of an ally.
	-- The base of an ally that is protected counts as its own one, however far away it is.
	function ai.RaiseAlarms(view)
		-- One list of cells for all bases, and one of dangers for all teams: a large map with many teams costs too much else.
		local seenCells, dangers = {}, {}
		for cell = 1, #view.mobile do
			if view.mobile[cell] > 0 and view.mobileAt[cell] == view.scannedAt then
				seenCells[#seenCells + 1] = cell
			end
		end
		for _, allyID in ipairs(Spring.GetTeamList(view.allyTeamID) or {}) do
			local danger = EnemiesNear(view, seenCells, allyID)
			if danger then
				danger.protectedID = isProtected[allyID] and allyID or nil
				dangers[#dangers + 1] = danger
			end
		end
		for _, teamID in ipairs(SimpleAITeamIDs) do
			local army = viewOf[teamID] == view and armies[teamID] ---@type any
			local nearest, danger = isDefenderAI[teamID] and math_huge or HELP_RANGE, nil ---@type number, any
			for _, place in ipairs(army and dangers or {}) do
				local distance = distance2d(army.base.x, army.base.z, place.x, place.z)
				distance = place.protectedID and min(distance, ALARM_RANGE) or distance
				if distance < nearest or (distance == nearest and place.protectedID) then -- the same enemies
					nearest, danger = distance, place
				end
			end
			if danger then
				SetAlarm(teamID, danger.x, danger.z, danger.strength, view.scannedAt)
				army.alarm.isAtProtected = (danger.protectedID or teamID) ~= teamID or nil
			end
		end
	end

	function ai.NoticeLoss(unitID, unitDefID, teamID)
		local army = armies[teamID]
		if not (army and isFixed[unitDefID]) or spGetUnitIsBeingBuilt(unitID) then
			return
		end
		local x, _, z = spGetUnitPosition(unitID)
		---@cast x number
		local base, alarm = army.base, army.alarm
		local isAttacked = alarm and distance2d(alarm.x, alarm.z, base.x, base.z) <= ALARM_RANGE
		local distance, known = distance2d(x, z, base.x, base.z), (ThreatAt(teamID, x, z))
		local isFar = distance > FAR_LOSS or nil ---@type boolean?
		if distance <= (isAttacked and ALARM_RANGE or LOSS_RANGE) and not (isFar and army.home.threat < known) then
			SetAlarm(teamID, x, z, max(LOSS_STRENGTH, known), Spring.GetGameFrame(), isFar)
		end
	end

	ai.GetAlarm, ai.BaseOf, ai.NewGroup, ai.SetGoal = GetAlarm, BaseOf, NewGroup, SetGoal
	ai.JoinGroup, ai.MoveMembers, ai.IsOfKind, ai.IsOnMap = JoinGroup, MoveMembers, IsOfKind, IsOnMap

	-- Whether a factory has to build a scout now. "Yes" counts as the order for it.
	function ai.WantsScout(teamID, factoryDefID)
		local army, now = armies[teamID], ai.slotFrame
		local mayOrder = army and not army.scout and now >= max(army.scoutFrom, army.scoutOrderFrom)
		if not (mayOrder and ai.scoutOf[factoryDefID]) or teams[teamID].constructors < 2 then
			return false
		end
		army.scoutOrderFrom = now + SCOUT_ORDER_FRAMES
		return true
	end
end
