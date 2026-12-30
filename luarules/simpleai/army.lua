-- army.lua --------------------------------------------------------------------
-- Where army units go, manually fired weapons, and how many anti-air turrets a team wants for the aircraft it met.

---@param ai SimpleAIContext
return function(ai)
	-- Distances in elmos, times in frames.
	local RALLY_DISTANCE, HOME_MOVED = 600, 600 -- the rally point is chosen again when home has moved this far
	local DEFENDER_RALLY_DISTANCE = 300 -- out of the way of a player's first expansions
	local MARCH_STOP, MARCH_STEP = 1200, 600 -- a wave gathers once more before its target, unless that is near
	local MARCH_ARRIVED = 0.6 -- share of a wave that has to be there
	local ARRIVED_RANGE, NEXT_PLACE_RANGE = 500, 3000
	local STUCK_FRAMES = 1800 -- in which nobody came closer to the goal or reached it
	local SPARED_SHARE = 0.2 -- of a wave or of those at home: what they can do without
	local REPEAT_FRAMES = 600 -- between two equal orders for a member that stands idle too far away
	local PATIENCE = 7200 -- waits after which half the size of a wave will do, and any target
	local LEFT_OUT, EMPTY_LEFT_OUT = 9000, 1800 -- for places that nobody reached, and those found empty
	local ALARM_RANGE, ALARM_MOVED, ALARM_FRAMES = 1500, 400, 600 -- the last one after the last sighting
	local HELP_RANGE = 4000 -- within which the enemies near an ally's base are answered too
	local LOSS_RANGE = 6000 -- of a lost building that calls the army, but not away from an attack on the base
	local LOSS_STRENGTH = 100 -- at least, of whoever destroyed a building
	local SCOUT_ORDER_FRAMES = 1800 -- until a scout that was ordered but never came is ordered again
	local LAUNCH_QUERIES = 10 -- that the search for a wave's target takes from the budget of its frame

	local random, min, max, clamp, distance2d = math.random, math.min, math.max, math.clamp, math.distance2d
	local math_ceil, math_huge = math.ceil, math.huge
	local CMD_MANUALFIRE, CMD_ATTACK, CMD_FIGHT, CMD_MOVE = CMD.MANUALFIRE, CMD.ATTACK, CMD.FIGHT, CMD.MOVE
	local RESURRECT_OPTIONS = CMD.OPT_ALT + CMD.OPT_CTRL -- see FightTowards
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

	local ANTI_AIR, allyTeamOf, isDefenderAI = ai.ANTI_AIR, ai.allyTeamOf, ai.isDefenderAI
	local antiAirCount, antiAirWanted = ai.antiAirCount, ai.antiAirWanted
	local isBuilding, isCommander, canFly = ai.isBuilding, ai.isCommander, ai.canFly
	local isSupport, isScout, isFixed, canResurrect = ai.isSupport, ai.isScout, ai.isFixed, ai.canResurrect
	local standsOnLand, standsOnWater = ai.standsOnLand, ai.standsOnWater
	local threat = ai.threat
	local SimpleAITeamIDs, levelOf, viewOf, armies = ai.SimpleAITeamIDs, ai.levelOf, ai.viewOf, ai.armies
	local groupOf, orderOf, orderedAt, arrivedAt = ai.groupOf, ai.orderOf, ai.orderedAt, ai.arrivedAt
	local commanderHome, firstOrders, teams = ai.commanderHome, ai.firstOrders, ai.teams
	local RandomOwnBuilding, FightTowards, GiveOrderAt = ai.RandomOwnBuilding, ai.FightTowards, ai.GiveOrderAt
	local ThreatAt, IsReachable, BestTarget, NextPlace = ai.ThreatAt, ai.IsReachable, ai.BestTarget, ai.NextPlace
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
	---@field odds number strength it needs for each strength at its target when it has marched there
	---@field since integer frame in which it got the goal
	---@field arrived number threat of the members that reached the goal
	---@field nearest number least distance from the goal so far, of the members that have not reached it
	---@field progressAt integer frame in which one of them last came closer or reached it
	---@field place SimpleAIPlace of a wave, where that one was, at first where it gathered
	---@field launched number threat of all that ever joined

	---@class SimpleAIAlarm
	---@field x number
	---@field z number
	---@field strength number
	---@field answerAt number frame from which home reacts
	---@field last integer frame in which the danger was last seen

	---@return SimpleAIGroup
	local function NewGroup(teamID)
		return { teamID = teamID, count = 0, threat = 0, arrived = 0, launched = 0 } --[[@as SimpleAIGroup]]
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
				local isOnMap = x == clamp(x, 0, mapsizeX - 1) and z == clamp(z, 0, mapsizeZ - 1)
				if isOnMap and IsReachable(kind, base.x, base.z, x, z) then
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

	-- Aircraft wait at home until now, as they would arrive long before the others.
	local function Attack(army, wave)
		SetGoal(wave, "attack", CMD_FIGHT, wave.target)
		if wave.kind ~= "air" then
			MoveMembers(army.home, wave, "air", 0)
		end
	end

	-- The strongest kind that has a target goes.
	local function Launch(teamID, army)
		local level, home, wave = levelOf[teamID], army.home, NewGroup(teamID)
		local size = max(level.waveMetal, level.waveSeconds * teams[teamID].metalIncome) * army.waveFactor
		local odds = level.odds
		if ai.slotFrame - max(army.waitFrom, army.nextWaveAt) >= PATIENCE then
			size, odds = size / 2, 0
		end
		-- Units that cannot get to any known enemy stay, instead of looking around at home.
		local knowsEnemy = home.threat >= size and BestTarget(teamID, "air", army.rally.x, army.rally.z, size, 0)
		if home.threat < size then
			return
		end
		ai.queriesLeft = ai.queriesLeft - LAUNCH_QUERIES
		local force, from = 0, nil ---@type number, SimpleAIPlace?
		for _, kind in ipairs(KINDS) do
			local value = ForceOf(home, kind)
			if value >= size and value > force then
				local rally = kind == "water" and army.waterRally or army.rally
				local x, z, cell ---@type any, any, any the results of either search
				if knowsEnemy then -- none while all are too strong
					x, z, cell = BestTarget(teamID, kind, rally.x, rally.z, (1 - SPARED_SHARE) * value, odds)
				else
					x, z, cell = NextPlace(teamID, kind, rally.x, rally.z, math_huge)
				end
				if x then
					force, from, wave.kind, wave.target, wave.cell = value, rally, kind, { x = x, z = z }, cell
				end
			end
		end
		if not from then
			return
		end

		MoveMembers(home, wave, wave.kind, SPARED_SHARE * force)
		army.waves[#army.waves + 1] = wave
		wave.place, wave.odds, army.nextWaveAt = from, 0.7 * odds, ai.slotFrame + level.firstWave / 3
		-- Further back when it cannot stand there, or the enemy is stronger, as units arrive one by one.
		local target = wave.target --[[@as SimpleAIPlace]]
		local way = distance2d(from.x, from.z, target.x, target.z)
		for stop = MARCH_STOP, way - MARCH_STEP, MARCH_STEP do
			local share = 1 - stop / way
			local x, z = from.x + (target.x - from.x) * share, from.z + (target.z - from.z) * share
			if IsReachable(wave.kind, from.x, from.z, x, z) and odds * ThreatAt(teamID, x, z) <= wave.threat then
				SetGoal(wave, "march", CMD_FIGHT, { x = x, z = z })
				return
			end
		end
		Attack(army, wave)
	end

	-- A wave that is beaten, stuck, needed at home or without a target ends: its members go home and join the others.
	local function PlanWave(teamID, army, wave, alarm)
		local level, view, now, cell = levelOf[teamID], viewOf[teamID], ai.slotFrame, wave.cell
		local isMarching, strength = wave.state == "march", ThreatAt(teamID, wave.target.x, wave.target.z)
		local isNeeded = alarm and alarm.strength > max(army.home.threat, SPARED_SHARE * wave.threat)
		-- Most of the enemies that beat it meet it on the way.
		local strongest = max(strength, (ThreatAt(teamID, wave.place.x, wave.place.z)))
		local isBeaten = wave.count == 0 or (wave.threat < level.retreat * wave.launched and strongest > wave.threat)
		local isStuck = now - wave.progressAt >= STUCK_FRAMES
		local isEmpty = view.lookedAt[cell] >= wave.since
			and view.mobile[cell] + view.mobileWorth[cell] + view.fixed[cell] + view.worth[cell] == 0
		local isGathered = isMarching and wave.arrived >= MARCH_ARRIVED * wave.threat
		if isEmpty or isStuck then
			army.skip[cell] = now + (isEmpty and EMPTY_LEFT_OUT or LEFT_OUT)
		end
		if not (isNeeded or isBeaten or isStuck) then
			if not (isEmpty or isGathered) then
				return
			end
			if isEmpty or wave.odds * strength > wave.threat then
				local x, z, nextCell = BestTarget(teamID, wave.kind, wave.goal.x, wave.goal.z, wave.threat, wave.odds)
				if not (x or isMarching) then
					x, z, nextCell = NextPlace(teamID, wave.kind, wave.goal.x, wave.goal.z, NEXT_PLACE_RANGE)
				end
				wave.target, wave.cell = x and { x = x, z = z }, nextCell
			end
			if wave.target then
				Attack(army, wave)
				return
			end
		end
		MoveMembers(wave, army.home, nil, 0)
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
			scout = nil, ---@type SimpleAIGroup?
			-- Frame from which it may have a new scout, math.huge = never.
			scoutFrom = mayScout and levelOf[teamID].scout < math_huge and 0 or math_huge, ---@type number
			scoutOrderFrom = 0, -- frame from which a factory may get an order for one
			alarm = nil, ---@type SimpleAIAlarm?
			nextWaveAt = (ai.isAdopted[teamID] and ai.slotFrame or 0) + levelOf[teamID].firstWave, -- at the earliest
			waitFrom = ai.slotFrame, -- the last frame with nobody at home
			waveFactor = random(80, 120) / 100, -- its own share of the wave size
			skip = {}, ---@type table<integer, integer?> cell -> frame until which it is no target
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
		PlanHome(teamID, army, alarm)
		for i = #army.waves, 1, -1 do -- it takes those that end off the list
			PlanWave(teamID, army, army.waves[i], alarm)
		end
		if army.home.count == 0 then
			army.waitFrom = now
		end
		if army.scout then
			PlanScout(teamID, army)
		end

		local newcomers = firstOrders.waiting[teamID] -- of an adopted team, they join after their first orders
		local isInDanger = army.alarm and army.alarm.strength > SPARED_SHARE * army.home.threat
		local isBusy = isInDanger or (newcomers and next(newcomers))
		if now >= army.nextWaveAt and not (isDefenderAI[teamID] or isBusy) then
			Launch(teamID, army)
		end
	end

	-- A unit that resurrects walks away from armed enemies like a constructor, and goes to the best wreck field when idle.
	local function VisitResurrector(unitID, unitDefID, teamID)
		ai.DefendConstructor(unitID)
		if spGetUnitCommandCount(unitID) > 0 then
			return
		end
		ai.ReleaseField(unitID)
		local x, z, cell = ai.BestField(teamID, unitID, unitDefID, levelOf[teamID].harvestRange)
		if x and z and cell then
			ai.ClaimField(unitID, cell)
			GiveOrderAt(unitID, CMD_FIGHT, x, spGetGroundHeight(x, z), z, nil, RESURRECT_OPTIONS)
		end
	end

	function ai.VisitArmyUnit(unitID, unitDefID, teamID)
		if isSupport[unitDefID] then
			if canResurrect[unitDefID] and levelOf[teamID].harvest > 0 and not spGetUnitIsBeingBuilt(unitID) then
				VisitResurrector(unitID, unitDefID, teamID)
			end
			local targetUnit = spGetUnitCommandCount(unitID) == 0 and RandomOwnBuilding(10)
			if targetUnit then
				FightTowards(unitID, unitDefID, targetUnit)
			end
			return
		end
		local army = armies[teamID] --[[@as SimpleAIArmy]]
		local group, now = groupOf[unitID], ai.slotFrame
		if not group then
			if spGetUnitIsBeingBuilt(unitID) then
				return
			end
			group = army.home
			if isScout[unitDefID] and not army.scout and now >= army.scoutFrom then
				group = NewGroup(teamID)
				group.kind = canFly[unitDefID] and "air" or standsOnLand[unitDefID] and "land" or "water"
				SetGoal(group, "scout", CMD_MOVE, army.base) -- until the next turn
				army.scout = group
			end
			JoinGroup(unitID, unitDefID, group)
		end

		local goal = (standsOnLand[unitDefID] or canFly[unitDefID]) and group.goal or group.waterGoal
		local unitX, _, unitZ = spGetUnitPosition(unitID)
		---@cast unitX number
		local distance = distance2d(unitX, unitZ, goal.x, goal.z)
		local isThere = distance <= ARRIVED_RANGE
		if isThere and arrivedAt[unitID] ~= group.order then
			arrivedAt[unitID] = group.order
			group.arrived = group.arrived + threat[unitDefID]
			group.nearest, group.progressAt = math_huge, now
		elseif not isThere and distance <= group.nearest - 100 then
			group.nearest, group.progressAt = distance, now
			group.place = { x = unitX, z = unitZ }
		end
		local isRecent = now - (orderedAt[unitID] or 0) <= REPEAT_FRAMES
		local hasOrder = orderOf[unitID] == group.order and (isThere or isRecent or spGetUnitCommandCount(unitID) > 0)
		if hasOrder or ai.armyOrdersLeft <= 0 then
			return -- when none is left, its next visit gives it the order
		end
		ai.armyOrdersLeft = ai.armyOrdersLeft - 1
		orderOf[unitID], orderedAt[unitID] = group.order, now
		local x = clamp(goal.x + random(-100, 100), 0, mapsizeX - 1)
		local z = clamp(goal.z + random(-100, 100), 0, mapsizeZ - 1)
		GiveOrderAt(unitID, group.cmdID, x, spGetGroundHeight(x, z), z, nil, 0)
	end

	-- For units that are gone or change team.
	function ai.LeaveGroup(unitID)
		local group = groupOf[unitID] --[[@as SimpleAIGroup]]
		local unitDefID = group and spGetUnitDefID(unitID)
		if unitDefID then
			CountMember(group, unitDefID, -1)
		end
		local army = group and armies[group.teamID]
		if army and army.scout == group then
			army.scout, army.scoutFrom = nil, ai.slotFrame + levelOf[group.teamID].scout
		end
		groupOf[unitID], orderOf[unitID], orderedAt[unitID], arrivedAt[unitID] = nil, nil, nil, nil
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

	local function SetAlarm(teamID, x, z, strength, now)
		local army = armies[teamID] --[[@as SimpleAIArmy]]
		local alarm = army.alarm
		local answerAt = alarm and alarm.answerAt or now + levelOf[teamID].react * random(70, 130) / 100
		army.alarm = { x = x, z = z, strength = strength, answerAt = answerAt, last = now }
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
		if distance2d(x, z, base.x, base.z) <= (isAttacked and ALARM_RANGE or LOSS_RANGE) then
			SetAlarm(teamID, x, z, max(LOSS_STRENGTH, (ThreatAt(teamID, x, z))), Spring.GetGameFrame())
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
