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
	-- A place this far from the base makes a constructor ask for a guard, and so many units at home let one go.
	local ESCORT = { DISTANCE = 2500, LEAST_HOME = 5 }
	-- A resurrected unit gets no order while the game makes it wait for its healing, see unit_resurrected.lua.
	local LETS_RESURRECTED_WAIT = true
	local UNITS_PER_QUERY = 10 -- a list of so many units that are looked at takes as long as one more query
	local SCOUT_ORDER_FRAMES = 1800 -- until a scout that was ordered but never came is ordered again

	local random, min, max, clamp, distance2d = math.random, math.min, math.max, math.clamp, math.distance2d
	local math_ceil, math_huge = math.ceil, math.huge
	local CMD_MANUALFIRE, CMD_ATTACK, CMD_FIGHT, CMD_MOVE = CMD.MANUALFIRE, CMD.ATTACK, CMD.FIGHT, CMD.MOVE
	local CMD_WANTED_SPEED = GameCMD.WANTED_SPEED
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
	local teams, TURNS = ai.teams, ai.TURNS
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

	---@class SimpleAIAlarm
	---@field x number
	---@field z number
	---@field strength number
	---@field answerAt number frame from which home reacts
	---@field last integer frame in which the danger was last seen
	---@field isFar boolean? only a building far from the base was lost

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
		group.nextGoal, group.isAtFront = nil, nil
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
		if alarm then
			if home.state ~= "alarm" or distance2d(home.goal.x, home.goal.z, alarm.x, alarm.z) > ALARM_MOVED then
				SetGoal(home, "alarm", CMD_FIGHT, alarm)
			end
		elseif home.state ~= "gather" or hasMoved then
			SetGoal(home, "gather", CMD_MOVE, army.rally, army.waterRally) -- a beaten wave would stop to fight
		end
	end

	---@return SimpleAIArmy
	function ai.NewArmy(teamID)
		-- With everything in sight a scout would get a new goal at home in every turn.
		local mayScout = not (isDefenderAI[teamID] or ai.isConstructorAI[teamID] or ai.seesAll[teamID])
		local x, _, z = spGetUnitPosition(RandomOwnBuilding(10) or ai.slotUnits[1]) ---@type any, any, any
		---@class SimpleAIArmy
		local army = {
			base = { x = x, z = z }, ---@type SimpleAIPlace where the team is at home in this turn
			home = NewGroup(teamID),
			waves = {}, ---@type SimpleAIGroup[] those that are out
			guards = NewGroup(teamID), -- each one follows a builder, see guardOf, so it has no goal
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

	-- Round 6, open: nothing is covered.
	function ai.IsCovered()
		return false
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

	-- Units of a longer range stay behind the others, as far as their range allows and the ground too.
	local function LineGoal(wave, unitDefID)
		local goal, from, back = wave.goal, wave.from, standBack[unitDefID]
		if not from or back == 0 or canFly[unitDefID] then
			return goal
		end
		local place = wave.lines[back]
		if not place then
			local share = min(back / max(distance2d(goal.x, goal.z, from.x, from.z), 1), 1) ---@type number
			local x, z = goal.x + (from.x - goal.x) * share, goal.z + (from.z - goal.z) * share
			place = IsReachable(wave.kind, goal.x, goal.z, x, z) and { x = x, z = z } or goal
			wave.lines[back] = place
		end
		return place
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
			return LineGoal(group, unitDefID), group.order, group.cmdID
		elseif isBehind and group.state == "alarm" then
			return standsOnLand[unitDefID] and army.rally or army.waterRally, group.order, CMD_MOVE
		end
		return (standsOnLand[unitDefID] or flies) and group.goal or group.waterGoal, group.order, group.cmdID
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
		local isThere = distance <= ARRIVED_RANGE
		if order == group.order then -- the others do not tell how far the group is
			if isThere and arrivedAt[unitID] ~= order then
				arrivedAt[unitID] = order
				group.nearest, group.progressAt = math_huge, now
			elseif not isThere and distance <= group.nearest - 100 then
				group.nearest, group.progressAt = distance, now
				group.place = { x = unitX, z = unitZ }
			end
		end
		local isRecent = now - (orderedAt[unitID] or 0) <= REPEAT_FRAMES
		local hasOrder = orderOf[unitID] == order and (isThere or isRecent or spGetUnitCommandCount(unitID) > 0)
		if not hasOrder and ai.armyOrdersLeft > 0 then -- when none is left, its next visit gives it the order
			ai.armyOrdersLeft = ai.armyOrdersLeft - 1
			orderOf[unitID], orderedAt[unitID] = order, now
			local x = clamp(goal.x + random(-100, 100), 0, mapsizeX - 1)
			local z = clamp(goal.z + random(-100, 100), 0, mapsizeZ - 1)
			GiveOrderAt(unitID, cmdID, x, spGetGroundHeight(x, z), z, nil, 0)
		end
		if ai.armyOrdersLeft > 0 then
			local limit = group.pace ---@type number?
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
	function ai.RaiseAlarms(view)
		-- One list of cells for all bases, and one of dangers for all teams: a large map with many teams costs too much else.
		local seenCells, dangers = {}, {}
		for cell = 1, #view.mobile do
			if view.mobile[cell] > 0 and view.mobileAt[cell] == view.scannedAt then
				seenCells[#seenCells + 1] = cell
			end
		end
		for _, allyID in ipairs(Spring.GetTeamList(view.allyTeamID) or {}) do
			dangers[#dangers + 1] = EnemiesNear(view, seenCells, allyID)
		end
		for _, teamID in ipairs(SimpleAITeamIDs) do
			local army = viewOf[teamID] == view and armies[teamID] ---@type any
			local nearest, danger = isDefenderAI[teamID] and math_huge or HELP_RANGE, nil ---@type number, any
			for _, place in ipairs(army and dangers or {}) do
				local distance = distance2d(army.base.x, army.base.z, place.x, place.z)
				if distance < nearest then
					nearest, danger = distance, place
				end
			end
			if danger then
				SetAlarm(teamID, danger.x, danger.z, danger.strength, view.scannedAt)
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
