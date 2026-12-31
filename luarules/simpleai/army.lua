-- army.lua --------------------------------------------------------------------
-- Where army units go, manually fired weapons, and how many anti-air turrets a team wants for the aircraft it met.

---@param ai SimpleAIContext
return function(ai)
	-- Distances in elmos, times in frames.
	local RALLY_DISTANCE, HOME_MOVED = 600, 600 -- the rally point is chosen again when home has moved this far
	local DEFENDER_RALLY_DISTANCE = 300 -- out of the way of a player's first expansions
	local MARCH_STOP, MARCH_STEP = 1200, 600 -- a wave gathers once more before its target, unless that is near
	-- So long after the first ones arrived the wave goes on without the others, only with the dial `regather`. math.huge = it
	-- waits until it counts as stuck.
	local GATHER_FRAMES = 2700
	local ARRIVED_RANGE, NEXT_PLACE_RANGE = 500, 3000
	-- A member FAR from the centre of its wave does not count and is sent there until it is NEAR. One that is LOST goes home
	-- when the base is nearer.
	local AWAY = { FAR = 1200, NEAR = 600, LOST = 3000 }
	-- Units further than BASE from home join a wave this near. A smaller wave joins one this near when it has less than UNITS
	-- armed units or than SHARE of its strength. RANGE = -1: neither.
	local JOIN = { RANGE = 1000, BASE = 1500, UNITS = 5, SHARE = 0.4 }
	local LEAST_PACE = 45 -- elmos per second, of a march with the dial `pace`
	-- Anti-air units and unarmed ones with a sensor stay so far BEHIND the centre of their wave, on the side of home. What
	-- follows the centre gets a new goal when that has moved by STEP. Such a unit walks from an armed enemy for up to
	-- FLEE_FRAMES before it looks again, 0 = it never does.
	local FOLLOW = { BEHIND = 500, STEP = 300, FLEE_FRAMES = 300 }
	-- A wave meets units in RANGE of its centre, and turrets that reach it but for MARGIN. It looks so many CELLS to each side.
	-- Less than SHARE of its own strength does not stop it.
	local CONTACT = { RANGE = 800, MARGIN = 200, CELLS = 2, SHARE = 0.1 }
	-- One that is under the odds of the dial `leave` in two scans, FRAMES apart, leaves whole. Nobody goes for its target again
	-- for LEFT_OUT.
	local LOSING = { FRAMES = 60, LEFT_OUT = 1800 }
	local WAY_STEP = 512 -- between the places on a way where the enemies known around it are looked up
	local WAY_NEAR = 600 -- so near to a place on its way around turrets a wave goes on
	local GUARD_RANGE = 3000 -- from the base: the enemies known there are what home has to be a match for, with the dial `guard`
	local STUCK_FRAMES = 1800 -- in which nobody came closer to the goal or reached it
	local SPARED_SHARE = 0.2 -- of a wave or of those at home: what they can do without
	local TARGET_SHARE = 0.7 -- of the margins of its level that a wave needs once it is out
	local REPEAT_FRAMES = 600 -- between two equal orders for a member that stands idle too far away
	local PATIENCE = 7200 -- waits after which half the size of a wave will do, and any target
	local LEFT_OUT, EMPTY_LEFT_OUT = 9000, 1800 -- for places that nobody reached, and those found empty
	local ALARM_RANGE, ALARM_MOVED, ALARM_FRAMES = 1500, 400, 600 -- the last one after the last sighting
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
	local LAUNCH_QUERIES = 10 -- that the search for a wave's target takes from the budget of its frame

	local random, min, max, clamp, distance2d = math.random, math.min, math.max, math.clamp, math.distance2d
	local math_ceil, math_floor, math_huge = math.ceil, math.floor, math.huge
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
	local guardOf, inRepair, fleesUntil = ai.guardOf, ai.inRepair, ai.fleesUntil
	local commanderHome, firstOrders, teams = ai.commanderHome, ai.firstOrders, ai.teams
	local RandomOwnBuilding, FightTowards, GiveOrderAt = ai.RandomOwnBuilding, ai.FightTowards, ai.GiveOrderAt
	local ThreatAt, IsReachable, BestTarget, NextPlace = ai.ThreatAt, ai.IsReachable, ai.BestTarget, ai.NextPlace
	local Look, Seen, CellAt = ai.Look, ai.Seen, ai.CellAt
	local forwardPoints = ai.forwardPoints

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
	---@field state "gather" | "alarm" | "march" | "attack" | "scout"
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
	---@field holds boolean? it fights enemies who are not stronger, so its damaged members stay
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

	local memberOf = {} ---@type table<integer, SimpleAIMember?> by unitID, of the units that have a group
	local paceOf = {} ---@type table<integer, number?> by unitID, elmos per second to which it is limited

	---@return SimpleAIGroup
	local function NewGroup(teamID)
		return { teamID = teamID, count = 0, threat = 0, arrived = 0, launched = 0 } --[[@as SimpleAIGroup]]
	end

	local function IsOnMap(x, z)
		return x == clamp(x, 0, mapsizeX - 1) and z == clamp(z, 0, mapsizeZ - 1)
	end

	local KINDS = { "land", "water", "both", "air" } ---@type SimpleAIGround[] the first one goes in a tie

	-- Unarmed aircraft are of no kind.
	local function IsOfKind(unitDefID, kind)
		if canFly[unitDefID] or kind == "air" then
			return canFly[unitDefID] and kind == "air" and threat[unitDefID] > 0
		end
		return (kind == "water" or standsOnLand[unitDefID]) and (kind == "land" or standsOnWater[unitDefID])
	end

	-- What the members of a kind are worth together. Those that did not reach a goal of the group yet do not count: they
	-- may never get out of their factory, or come back from a wave.
	local function ForceOf(group, kind)
		local force = 0 ---@type number
		for _, unitID in ipairs(ai.slotUnits) do
			local unitDefID = groupOf[unitID] == group and arrivedAt[unitID] and spGetUnitDefID(unitID)
			force = force + (unitDefID and IsOfKind(unitDefID, kind) and threat[unitDefID] or 0)
		end
		return force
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

	-- Straight towards the enemy, or up to a right angle away from there: cosine and sine.
	local TURNS = { { 1, 0 }, { 0.707, 0.707 }, { 0.707, -0.707 }, { 0, 1 }, { 0, -1 } }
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

	local function PlanHome(teamID, army, alarm)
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

	-- With the dial `lines` its members stand in lines, seen from where it comes from.
	local function SendWave(wave, state, goal, from)
		SetGoal(wave, state, CMD_FIGHT, goal)
		if levelOf[wave.teamID].lines > 0 then
			wave.from, wave.lines = from, {}
		end
	end

	-- Aircraft wait at home until now, as they would arrive long before the others.
	local function Attack(army, wave, from)
		SendWave(wave, "attack", wave.target, from)
		if wave.kind ~= "air" then
			MoveMembers(army.home, wave, "air", 0)
		end
	end

	-- Aircraft do not count, as the game does not limit them.
	local function PaceOf(wave)
		local slowest = math_huge
		for _, unitID in ipairs(ai.slotUnits) do
			local unitDefID = groupOf[unitID] == wave and spGetUnitDefID(unitID)
			if unitDefID and not canFly[unitDefID] then
				slowest = min(slowest, speedOf[unitDefID])
			end
		end
		return max(slowest, LEAST_PACE)
	end

	-- The game refuses a limit to the units of a team that has lost its AI.
	local function SetPace(wave)
		wave.pace = levelOf[wave.teamID].pace > 0 and not ai.isAdopted[wave.teamID] and PaceOf(wave) or nil
	end

	-- What a wave needs against the enemies known around a place, and their strength. That of units is what the army remembers.
	---@param share number of the margins of its level
	---@return number needed
	---@return number known
	local function NeedAt(teamID, x, z, share)
		local level = levelOf[teamID]
		if level.marginMobile == level.marginFixed and level.memory <= 0 then
			local known = (ThreatAt(teamID, x, z))
			return share * level.marginMobile * known, known
		end
		local mobile, fixed = ai.KnownAround(teamID, x, z)
		return share * (level.marginMobile * mobile + level.marginFixed * fixed), mobile + fixed
	end

	-- The most enemies known anywhere on a straight way.
	local function WorstOnWay(teamID, from, x, z)
		local steps, worst = math_ceil(distance2d(from.x, from.z, x, z) / WAY_STEP), 0 ---@type integer, number
		for i = 1, steps do
			local _, known = NeedAt(teamID, from.x + (x - from.x) * i / steps, from.z + (z - from.z) * i / steps, 0)
			worst = max(worst, known)
		end
		return worst
	end

	-- Where a wave gathers, so far before its target. Straight before it, or with the dial `flank` where the fewest enemies
	-- are known: at a side with that share less of them, to which the way is no worse.
	---@return SimpleAIPlace?
	local function GatherPlace(wave, from, share, stop)
		local teamID, target, flank = wave.teamID, wave.target, levelOf[wave.teamID].flank
		local way = max(distance2d(from.x, from.z, target.x, target.z), 1)
		local dirX, dirZ = (from.x - target.x) / way, (from.z - target.z) / way
		local start = wave.centre or from
		local goal, least, straight, worst = nil, math_huge, 0, nil ---@type SimpleAIPlace?, number, number, number?
		for i = 1, flank > 0 and #TURNS or 1 do
			local turn = TURNS[i] ---@type any
			local x = target.x + (dirX * turn[1] - dirZ * turn[2]) * stop
			local z = target.z + (dirX * turn[2] + dirZ * turn[1]) * stop
			local needed, known = NeedAt(teamID, x, z, share)
			straight = i == 1 and known or straight
			local isBetter = known < least and (i == 1 or (straight > 0 and known <= (1 - flank) * straight))
			if
				isBetter
				and needed <= wave.present
				and IsOnMap(x, z)
				and IsReachable(wave.kind, from.x, from.z, x, z)
			then
				if i > 1 then
					worst = worst or WorstOnWay(teamID, start, target.x + dirX * stop, target.z + dirZ * stop)
				end
				if not worst or WorstOnWay(teamID, start, x, z) <= worst then
					goal, least = { x = x, z = z }, known
				end
			end
		end
		return goal
	end

	-- To a place before its target where the wave gathers, or right to the target when none will do. Further back when it
	-- cannot stand there, or the enemy is stronger, as units arrive one by one. With the dial `route` around turrets.
	local function March(army, wave, from, share)
		local teamID, way = wave.teamID, distance2d(from.x, from.z, wave.target.x, wave.target.z)
		local start = wave.centre or from -- it can get a new target on its way
		for stop = MARCH_STOP, way - MARCH_STEP, MARCH_STEP do
			local goal = GatherPlace(wave, from, share, stop)
			if goal then
				local isRouted = levelOf[teamID].route > 0
				local via = isRouted and ai.WayAround(teamID, wave.kind, start.x, start.z, goal.x, goal.z) or nil
				SendWave(wave, "march", via or goal, from)
				wave.nextGoal = via and goal
				SetPace(wave)
				return
			end
		end
		Attack(army, wave, from)
	end

	-- From the place beside the turrets to where it gathers.
	local function GoOnMarching(wave)
		SendWave(wave, "march", wave.nextGoal, wave.goal)
		SetPace(wave)
	end

	-- With the dial `guard` a side that is far ahead keeps at home what the enemies known near the base ask for, else a share.
	local function SparedOf(teamID, army, force)
		if levelOf[teamID].guard > 0 and army.isFarAhead then
			return min(ai.KnownWithin(teamID, army.base.x, army.base.z, GUARD_RANGE), force)
		end
		return SPARED_SHARE * force
	end

	-- The strongest kind that has a target goes. Those that wait at the forward point go too, and the others gather there.
	local function Launch(teamID, army)
		local level, home, front, wave = levelOf[teamID], army.home, army.frontGroup, NewGroup(teamID)
		local size = max(level.waveMetal, level.waveSeconds * teams[teamID].metalIncome) * army.waveFactor
		local share, strength = 1, home.threat + (front and front.threat or 0)
		if ai.slotFrame - max(army.waitFrom, army.nextWaveAt) >= PATIENCE then
			size, share = size / 2, 0
		end
		-- Units that cannot get to any known enemy stay, instead of looking around at home.
		local knowsEnemy = strength >= size and BestTarget(teamID, "air", army.rally.x, army.rally.z, size, 0)
		if strength < size then
			return
		end
		ai.queriesLeft = ai.queriesLeft - LAUNCH_QUERIES
		local force, from, spared, isAtFront = 0, nil, 0, false ---@type number, SimpleAIPlace?, number, boolean
		for _, kind in ipairs(KINDS) do
			local atHome = ForceOf(home, kind)
			local atFront = front and (kind == "land" or kind == "both") and ForceOf(front, kind) or 0
			local value, stays = atHome + atFront, SparedOf(teamID, army, atHome)
			if value >= size and value > force and value > stays then
				local start = kind == "water" and army.waterRally or army.rally
				if front and atFront > 0 then
					start = front.goal
				end
				local x, z, cell ---@type any, any, any the results of either search
				if knowsEnemy then -- none while all are too strong
					x, z, cell = BestTarget(teamID, kind, start.x, start.z, value - stays, share)
				else
					x, z, cell = NextPlace(teamID, kind, start.x, start.z, math_huge)
				end
				if x then
					force, from, wave.kind, wave.target, wave.cell = value, start, kind, { x = x, z = z }, cell
					spared, isAtFront = stays, atFront > 0
				end
			end
		end
		if not from then
			return
		end

		MoveMembers(home, wave, wave.kind, spared)
		army.waves[#army.waves + 1] = wave
		wave.place, wave.share, army.nextWaveAt = from, TARGET_SHARE * share, ai.slotFrame + level.firstWave / 3
		if front and isAtFront then
			MoveMembers(front, wave, wave.kind, 0)
			if front.count == 0 then
				front.joined, army.frontGroup = wave, nil -- for those that come back from their repair
			end
			wave.present = wave.threat
			SendWave(wave, "march", from, army.rally)
			wave.isAtFront = true
			SetPace(wave)
			return
		end
		wave.present = wave.threat
		March(army, wave, from, share)
	end

	local function IsLost(army, wave, x, z)
		local centre = wave.centre
		local distance = centre and distance2d(x, z, centre.x, centre.z) or 0
		return distance > AWAY.LOST and distance2d(x, z, army.base.x, army.base.z) < distance
	end

	-- The middle of the members that go in front and are not away, else the first of them that has a place.
	local function CentreOf(wave, members)
		local sumX, sumZ, count, first = 0, 0, 0, nil ---@type number, number, integer, any
		for _, unitID in ipairs(members) do
			local unitDefID, member = spGetUnitDefID(unitID), memberOf[unitID] ---@type any, any
			local leads = not (staysBehind[unitDefID] or (canFly[unitDefID] and wave.kind ~= "air"))
			if leads and member.x then
				first = first or { x = member.x, z = member.z }
				if not member.isAway then
					sumX, sumZ, count = sumX + member.x, sumZ + member.z, count + 1
				end
			end
		end
		return count > 0 and { x = sumX / count, z = sumZ / count } or first, first
	end

	-- With the dial `regroup` those that are away do not count. One that died or left counts nowhere. Nobody is lost on the
	-- way to a forward point, and the wave waits there also for those that are far from it.
	local function CountPresent(army, wave, members)
		local centre, regroups = wave.centre, levelOf[wave.teamID].regroup > 0
		wave.fighters, wave.present, wave.expected, wave.arrived = 0, 0, 0, 0
		for _, unitID in ipairs(members) do
			local unitDefID, member = spGetUnitDefID(unitID), memberOf[unitID] ---@type any, any
			local value, isGrounded = threat[unitDefID] or 0, not canFly[unitDefID]
			if groupOf[unitID] == wave and not staysBehind[unitDefID] then
				if regroups and centre and member.x and isGrounded then
					local distance = distance2d(member.x, member.z, centre.x, centre.z)
					member.isAway = distance > (member.isAway and AWAY.NEAR or AWAY.FAR) or nil
					member.isBack = member.isAway and (member.isBack or wave.isAtFront)
				end
				if member.isAway and not member.isBack and member.x and IsLost(army, wave, member.x, member.z) then
					JoinGroup(unitID, unitDefID, army.home)
				else
					wave.fighters = wave.fighters + 1
					wave.present = wave.present + (member.isAway and 0 or value)
					local isExpected = not member.isAway or wave.isAtFront
					if isExpected and member.lateFor ~= wave.order and (isGrounded or wave.kind == "air") then
						wave.expected = wave.expected + value
						wave.arrived = wave.arrived + (arrivedAt[unitID] == wave.order and value or 0)
					end
				end
			end
		end
	end

	-- For those that walk to the centre and those that stay behind it.
	local function MoveFollowers(army, wave)
		local centre, last = wave.centre, wave.follow
		if not centre or (last and distance2d(centre.x, centre.z, last.x, last.z) <= FOLLOW.STEP) then
			return
		end
		ai.lastGroupOrder = ai.lastGroupOrder + 1
		wave.followOrder, wave.follow = ai.lastGroupOrder, centre
		local base = army.base
		local share = min(FOLLOW.BEHIND / max(distance2d(centre.x, centre.z, base.x, base.z), 1), 1)
		local x, z = centre.x + (base.x - centre.x) * share, centre.z + (base.z - centre.z) * share
		wave.rear = IsReachable(wave.kind, centre.x, centre.z, x, z) and { x = x, z = z } or centre
	end

	-- At the start of each turn: where the waves are and what of them is there, without a query besides the types.
	local function CountWaves(army)
		local membersOf = {} ---@type table<SimpleAIGroup, integer[]>
		for _, wave in ipairs(army.waves) do
			membersOf[wave] = {}
		end
		for _, unitID in ipairs(ai.slotUnits) do
			local members = membersOf[groupOf[unitID]]
			if members then
				members[#members + 1] = unitID
			end
		end
		for _, wave in ipairs(army.waves) do
			local first ---@type SimpleAIPlace?
			wave.centre, first = CentreOf(wave, membersOf[wave])
			wave.centre = wave.isAtFront and wave.goal or wave.centre
			CountPresent(army, wave, membersOf[wave])
			if wave.present == 0 and first and not wave.isAtFront then -- in two halves, nobody is near the middle
				wave.centre = first
				CountPresent(army, wave, membersOf[wave])
			end
			if wave.arrived > 0 then
				wave.gatherFrom = wave.gatherFrom or ai.slotFrame
			end
			MoveFollowers(army, wave)
		end
	end

	local function AreNear(one, other)
		local a, b = one.centre, other.centre
		return a and b and one.kind == other.kind and distance2d(a.x, a.z, b.x, b.z) <= JOIN.RANGE
	end

	-- A small wave joins a larger one near it and goes for its target. One at a forward point does not join one that only
	-- passes there, as the others are still on their way to it.
	local function MergeWaves(army)
		local waves = army.waves
		for i = #waves, 2, -1 do
			for k = 1, i - 1 do
				local small, large = waves[i], waves[k] ---@type any, any
				if small.present > large.present then
					small, large = large, small
				end
				local isSmall = small.fighters < JOIN.UNITS or small.present < JOIN.SHARE * large.present
				local mayJoin = large.isAtFront or not small.isAtFront
				if isSmall and mayJoin and AreNear(small, large) then
					MoveMembers(small, large, nil, 0)
					large.present, large.fighters = large.present + small.present, large.fighters + small.fighters
					table.removeFirst(waves, small)
					small.joined, small.endedBy = large, "joined"
					break
				end
			end
		end
	end

	-- What a wave has to do with: the strength of all units known near its centre and of the turrets that reach it, but not of
	-- those that it only passes. Whether any of them, of units those that the last scan saw, are enough to stop it. Then the
	-- strongest ones of these to which it can go: a place where a wave stood in vain is none, but one that it left is.
	---@return number known
	---@return boolean isInContact
	---@return SimpleAIPlace?
	---@return integer? cell
	local function EnemiesAround(army, wave, view)
		local known, least, isInContact = 0, CONTACT.SHARE * wave.present, false ---@type number, number, boolean
		local most, place, contactCell = least, nil, nil ---@type number, SimpleAIPlace?, integer?
		local centre, COLUMNS, ROWS = wave.centre or wave.place, ai.CELLS.COLUMNS, ai.CELLS.ROWS
		local centreCell = CellAt(centre.x, centre.z) - 1
		local centreColumn, centreRow = centreCell % COLUMNS, math_floor(centreCell / COLUMNS)
		for row = max(centreRow - CONTACT.CELLS, 0), min(centreRow + CONTACT.CELLS, ROWS - 1) do
			for column = max(centreColumn - CONTACT.CELLS, 0), min(centreColumn + CONTACT.CELLS, COLUMNS - 1) do
				local cell = row * COLUMNS + column + 1
				local x, z, strength = view.mobileX[cell], view.mobileZ[cell], 0 ---@type number, number, number
				if view.mobile[cell] > 0 and distance2d(centre.x, centre.z, x, z) <= CONTACT.RANGE then
					known = known + view.mobile[cell]
					strength = view.mobileAt[cell] == view.scannedAt and view.mobile[cell] or 0
				end
				local turretX, turretZ, reach = view.turretX[cell], view.turretZ[cell], view.turretRange[cell]
				if reach > 0 and distance2d(centre.x, centre.z, turretX, turretZ) <= reach + CONTACT.MARGIN then
					known = known + view.fixed[cell]
					x, z, strength = turretX, turretZ, strength + view.fixed[cell]
				end
				isInContact = isInContact or strength > least
				local isOpen = strength > most and (army.unreached[cell] or 0) <= ai.slotFrame
				if isOpen and IsReachable(wave.kind, centre.x, centre.z, x, z) then
					most, place, contactCell = strength, { x = x, z = z }, cell
				end
			end
		end
		return known, isInContact, place, contactCell
	end

	-- With the dial `leave`, on the march and at the attack: whether those present are too weak for the enemies known around
	-- them in two scans, without being as strong in between.
	---@return boolean isLosing
	---@return boolean isWeaker they are too weak at the moment
	local function IsLosing(wave, level, view, known)
		if wave.present >= known then
			wave.lowAt = nil
		elseif wave.present < level.leave * known then
			wave.lowAt = wave.lowAt or view.scannedAt
			return view.scannedAt - wave.lowAt >= LOSING.FRAMES, true
		end
		return false, false
	end

	-- Whether an alarm is too much for those at home, who can do without a few.
	local function CallsFront(army, alarm)
		return alarm and not alarm.isFar and alarm.strength > SPARED_SHARE * army.home.threat
	end

	-- Those that wait at the forward point of the team instead of at home, with the dial `fallback`. Only while a repairer is
	-- there and home does not need them.
	---@return SimpleAIGroup?
	local function OpenFront(teamID, army, alarm)
		local point = forwardPoints[teamID]
		if levelOf[teamID].fallback <= 0 or not (point and point.isStaffed) or CallsFront(army, alarm) then
			return
		end
		if not army.frontGroup then
			army.frontGroup = NewGroup(teamID)
			SetGoal(army.frontGroup, "gather", CMD_MOVE, { x = point.x, z = point.z })
		end
		return army.frontGroup
	end

	-- They follow the point, and go home when it closes or an alarm calls them.
	local function PlanFront(teamID, army, alarm)
		local front, point = army.frontGroup, forwardPoints[teamID] ---@type any, SimpleAIForwardPoint?
		if front.count == 0 then
			army.frontGroup = nil
		elseif not point or CallsFront(army, alarm) then
			MoveMembers(front, army.home, nil, 0)
			army.frontGroup = nil
		elseif point.x ~= front.goal.x or point.z ~= front.goal.z then
			SetGoal(front, "gather", CMD_MOVE, { x = point.x, z = point.z })
		end
	end

	-- To the forward point when that is nearer than home, else home.
	local function FallBack(teamID, army, wave, alarm)
		local place, base, point = wave.centre or wave.place, army.base, forwardPoints[teamID]
		local isAhead = point
			and (wave.kind == "land" or wave.kind == "both")
			and distance2d(place.x, place.z, point.x, point.z) < distance2d(place.x, place.z, base.x, base.z)
		return isAhead and OpenFront(teamID, army, alarm) or army.home
	end

	-- A wave that is beaten, stuck, needed at home or without a target ends: its members go home and join the others, or
	-- gather for the next one at the forward point.
	local function PlanWave(teamID, army, wave, alarm)
		local level, view, now, cell = levelOf[teamID], viewOf[teamID], ai.slotFrame, wave.cell
		local isMarching, centre = wave.state == "march", wave.centre or wave.place
		local isNeeded = alarm
			and not alarm.isFar
			and alarm.strength > max(army.home.threat, SPARED_SHARE * wave.threat)
		local known, isInContact, place, contactCell = 0, false, nil, nil ---@type number, boolean, SimpleAIPlace?, integer?
		if wave.kind ~= "air" and (level.contact > 0 or level.leave > 0 or level.holdMend > 0) then
			known, isInContact, place, contactCell = EnemiesAround(army, wave, view)
		end
		wave.holds = level.holdMend > 0 and isInContact and wave.present >= known
		-- One that was sent against any enemy only counts its losses. Most of the enemies that beat it meet it on the way.
		local isLosing, isWeaker, isWeak = false, false, false
		if level.leave > 0 and wave.share > 0 and wave.kind ~= "air" then
			isLosing, isWeaker = IsLosing(wave, level, view, known)
		elseif wave.present < level.retreat * wave.launched then
			local atTarget = ThreatAt(teamID, wave.target.x, wave.target.z)
			isWeak = max(atTarget, (ThreatAt(teamID, wave.place.x, wave.place.z))) > wave.present
		end
		local isBeaten = wave.fighters == 0 or isWeak -- anti-air alone wins nothing
		-- While it gathers, that ends by itself.
		local endsBySelf = level.regather < math_huge and GATHER_FRAMES < math_huge
		local gatherFrom = endsBySelf and isMarching and wave.gatherFrom or nil
		local isStuck = not gatherFrom and now - wave.progressAt >= STUCK_FRAMES
		local isEmpty = view.lookedAt[cell] >= wave.since
			and view.mobile[cell] + view.mobileWorth[cell] + view.fixed[cell] + view.worth[cell] == 0
		local isLate = gatherFrom and now - gatherFrom >= GATHER_FRAMES
		local isGathered = isMarching and (isLate or wave.arrived >= level.gather * wave.expected)
		local isPastTurrets = wave.nextGoal
			and (isGathered or isStuck or distance2d(centre.x, centre.z, wave.goal.x, wave.goal.z) <= WAY_NEAR)

		if isEmpty or (isStuck and not isPastTurrets) then
			army.skip[cell] = now + (isEmpty and EMPTY_LEFT_OUT or LEFT_OUT)
			army.unreached[cell] = not (isEmpty or isMarching) and now + LEFT_OUT or nil
		elseif isLosing then
			army.skip[cell] = now + LOSING.LEFT_OUT
		end
		if not (isNeeded or isBeaten or isLosing or (isStuck and not isPastTurrets)) then
			if place and level.contact > 0 and not isWeaker and (isMarching or isEmpty) then
				wave.target, wave.cell = place, contactCell
				Attack(army, wave, centre)
				return
			elseif isPastTurrets and not isEmpty then
				GoOnMarching(wave)
				return
			elseif not (isEmpty or isGathered) then
				return
			end
			local goal, way, startsHere = wave.goal, 0, wave.isAtFront ---@type SimpleAIPlace, number, boolean?
			local isTooStrong = NeedAt(teamID, wave.target.x, wave.target.z, wave.share) > wave.present
			if isTooStrong and startsHere and not (isEmpty or isLate) and wave.present < wave.expected then
				return -- more of them are on their way to the forward point
			elseif isEmpty or isTooStrong then
				local x, z, nextCell ---@type any, any, any the results of either search
				x, z, nextCell = BestTarget(teamID, wave.kind, goal.x, goal.z, wave.present, wave.share)
				if not (x or isMarching) then
					x, z, nextCell = NextPlace(teamID, wave.kind, goal.x, goal.z, NEXT_PLACE_RANGE)
				end
				wave.target, wave.cell = x and { x = x, z = z }, nextCell
				way = x and distance2d(goal.x, goal.z, x, z --[[@as number]]) or 0
			end
			if wave.target and (startsHere or way > level.regather) then
				March(army, wave, goal, wave.share)
				return
			elseif wave.target then
				Attack(army, wave, goal)
				return
			end
		end
		wave.endedBy = isNeeded and "alarm"
			or isBeaten and "beaten"
			or isLosing and "left"
			or isStuck and "stuck"
			or "no_target"
		local goesHome = isNeeded or isStuck
		MoveMembers(wave, goesHome and army.home or FallBack(teamID, army, wave, alarm), nil, 0)
		table.removeFirst(army.waves, wave)
	end

	-- A place counts as looked at from a distance too, so a scout need not go all the way.
	local function PlanScout(teamID, army)
		local scout, cell = army.scout, army.scout.cell
		if cell and viewOf[teamID].lookedAt[cell] < scout.since then
			if ai.slotFrame - scout.progressAt < STUCK_FRAMES then
				return
			end
			army.skip[cell] = ai.slotFrame + LEFT_OUT
		end
		local x, z, nextCell = NextPlace(teamID, scout.kind, scout.goal.x, scout.goal.z, math_huge, true)
		scout.cell = nextCell
		if x then
			SetGoal(scout, "scout", CMD_MOVE, { x = x, z = z })
		end
	end

	local function NewArmy(teamID)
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

	-- Each turn of the team, before its units are visited: goals and states of its groups.
	function ai.PlanArmy(teamID)
		if #ai.slotUnits == 0 then
			return
		end
		local now, army = ai.slotFrame, armies[teamID] or NewArmy(teamID)
		armies[teamID] = army
		army.base = commanderHome[teamID] or army.base

		if army.alarm and now - army.alarm.last > ALARM_FRAMES then
			teams[teamID].pastAlarm, army.alarm = army.alarm, nil
		end
		local alarm = GetAlarm(teamID)
		if alarm and army.guards.count > 0 then
			for builderID, guardID in pairs(guardOf) do -- the order does not matter
				if groupOf[guardID] == army.guards then
					ai.DropEscort(builderID)
				end
			end
		end
		PlanHome(teamID, army, alarm)
		if army.waves[1] then
			CountWaves(army)
			if levelOf[teamID].regroup > 0 then
				MergeWaves(army)
			end
		end
		if army.frontGroup then
			PlanFront(teamID, army, alarm)
		end
		for i = #army.waves, 1, -1 do -- it takes those that end off the list
			PlanWave(teamID, army, army.waves[i], alarm)
		end
		local waiting = army.home.threat + (army.frontGroup and army.frontGroup.threat or 0)
		if army.home.count == 0 and not army.frontGroup then
			army.waitFrom = now
		end
		if army.scout then
			PlanScout(teamID, army)
		end

		local newcomers = firstOrders.waiting[teamID] -- of an adopted team, they join after their first orders
		local isInDanger = army.alarm and army.alarm.strength > SPARED_SHARE * waiting
		local isBusy = isInDanger or (newcomers and next(newcomers))
		if now >= army.nextWaveAt and not (isDefenderAI[teamID] or isBusy) then
			Launch(teamID, army)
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
		local enemy = FOLLOW.FLEE_FRAMES > 0 and ai.ThreatNear(unitID, teamID) or nil
		fleesUntil[unitID] = enemy and now + FOLLOW.FLEE_FRAMES or nil
		if enemy then
			ai.armyOrdersLeft = ai.armyOrdersLeft - 1
			ai.FleeFrom(unitID, teamID, enemy)
			orderOf[unitID] = nil
		end
		return enemy ~= nil
	end

	-- The first wave of its kind near a unit that is out without one, as after its repair or the end of its wave.
	local function WaveNear(army, unitDefID, x, z)
		local isOut = army.home.state ~= "alarm" and distance2d(x, z, army.base.x, army.base.z) > JOIN.BASE
		for _, wave in ipairs(isOut and army.waves or {}) do
			local centre = wave.centre
			local isNear = centre and distance2d(x, z, centre.x, centre.z) <= JOIN.RANGE
			if isNear and IsOfKind(unitDefID, wave.kind) then
				return wave
			end
		end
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
			local wave = WaveNear(army, unitDefID, unitX, unitZ)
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
		if not table.contains(army.waves, group) then
			local front = wasAhead and OpenFront(teamID, army, GetAlarm(teamID)) or nil
			if front then
				JoinGroup(unitID, unitDefID, front)
			end
			return front ~= nil
		elseif regroups and not wasAhead and IsLost(army, group, x, z) then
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

	function ai.IsAwayFromWave(unitID)
		local member = memberOf[unitID]
		return member ~= nil and member.isAway == true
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

	ai.GetAlarm, ai.BaseOf = GetAlarm, BaseOf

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
