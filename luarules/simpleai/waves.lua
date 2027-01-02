-- waves.lua -------------------------------------------------------------------
-- The attack groups of an army, the waves: when one goes and where to, how it marches, what it does about the enemies that it
-- meets, and when it is over. Also those that wait at the forward point, the scout, and the turn of a whole army. Groups and
-- their members are in army.lua.

---@param ai SimpleAIContext
return function(ai)
	-- Distances in elmos, times in frames.
	local MARCH_STOP, MARCH_STEP = 1200, 600 -- a wave gathers once more before its target, unless that is near
	-- So long after the first ones arrived the wave goes on without the others, only with the dial `regather`. math.huge = it
	-- waits until it counts as stuck.
	local GATHER_FRAMES = 2700
	local NEXT_PLACE_RANGE = 3000
	-- A member FAR from the centre of its wave does not count and is sent there until it is NEAR. One that is LOST goes home
	-- when the base is nearer.
	local AWAY = { FAR = 1200, NEAR = 600, LOST = 3000 }
	-- Units further than BASE from home join a wave this near. A smaller wave joins one this near when it has less than UNITS
	-- armed units or than SHARE of its strength. RANGE = -1: neither.
	local JOIN = { RANGE = 1000, BASE = 1500, UNITS = 5, SHARE = 0.4 }
	local LEAST_PACE = 45 -- elmos per second, of a march with the dial `pace`
	-- Anti-air units and unarmed ones with a sensor stay so far BEHIND the centre of their wave, on the side of home. What
	-- follows the centre gets a new goal when that has moved by STEP.
	local FOLLOW = { BEHIND = 500, STEP = 300 }
	-- A wave meets units in RANGE of its centre, and turrets that reach it but for MARGIN. It looks so many CELLS to each side.
	-- Less than SHARE of its own strength does not stop it.
	local CONTACT = { RANGE = 800, MARGIN = 200, CELLS = 2, SHARE = 0.1 }
	-- While a turn of a team comes later than LEAST_TURN after the last one, its waves that meet enemies also look at their
	-- odds after each scan, one in a frame, and then up to VISITS of the members whose order changed get it in each frame, as
	-- long as more than ORDERS_KEPT are left for the units of the turn. And no frame compares the ways of two waves.
	local FAST = { ON = true, LEAST_TURN = 60, VISITS = 6, ORDERS_KEPT = 2 }
	-- Extractors beside its way that a wave takes on one march, with the dial `loot`.
	local MOST_LOOTS = 2
	-- A wave holds a field of wrecks from RANGE on, for FRAMES. One without a target holds the metal spot of its team that is
	-- nearest to the enemy, with the dial `hold`: further than OUTER from the base, with enemies known within ENEMIES, and
	-- only with LEAST_SHARE of the smallest wave. It asks again after LOOK_FRAMES, and goes when that spot is MOVED away.
	local HOLD = {
		RANGE = 500,
		FRAMES = 2700,
		OUTER = 1000,
		ENEMIES = 3000,
		LEAST_SHARE = 0.5,
		LOOK_FRAMES = 900,
		MOVED = 500,
	}
	-- So long a hurt wave waits at most where it won a fight, or until it is HEALED. For WON_FRAMES more the bot stays there.
	local MENDING = { FRAMES = 600, HEALED = 0.95, WON_FRAMES = 1800 }
	-- With the dial `siege` units whose SHARE of their range is more than that of a turret shoot at it from there. The others
	-- wait MARGIN out of its reach, for FRAMES from when the first one is at its place, or MOST_FRAMES.
	local SIEGE = { SHARE = 0.9, MARGIN = 200, FRAMES = 450, MOST_FRAMES = 1800 }
	-- One that is under the odds of the dial `leave` in two scans, FRAMES apart, leaves whole. Nobody goes for its target again
	-- for LEFT_OUT.
	local LOSING = { FRAMES = 60, LEFT_OUT = 1800 }
	-- With the dial `lineUp` a wave of UNITS or more forms a line before it attacks, and every attack goes off at once.
	--  - It does so when more than SHARE of its strength is known at its target or, on its march, within RANGE. Its line is
	--    MARGIN out of their reach, or up to SLACK more. Units of types that nobody knows reach REACH far, others count with
	--    MOST_REACH at most.
	--  - It goes once READY of its strength is NEAR its places, FRAMES after it should be there, or when enemies are CLOSE to
	--    reaching it. Then all get their order within ORDER_FRAMES, and go at one pace until enemies are MET, or for PACE_FRAMES.
	local LINE = {
		UNITS = 4,
		SHARE = 0.2,
		RANGE = 1600,
		CELLS = 4,
		AHEAD = 0.5, -- cosine: the march turns aside by no more than this for enemies out of contact
		MARGIN = 300,
		SLACK = 200,
		REACH = 500,
		MOST_REACH = 800,
		KNOWN_FRAMES = 900, -- older sightings of units do not move the line
		READY = 0.8,
		NEAR = 150,
		FRAMES = 300,
		CLOSE = 100,
		MET = 200, -- and CLOSE more
		LOOK_FRAMES = 15,
		ORDER_FRAMES = 3,
		PACE_FRAMES = 600,
		AGAIN = 900, -- from the start of one line to the next
	}
	local WAY_STEP = 512 -- between the places on a way where the enemies known around it are looked up
	local WAY_NEAR = 600 -- so near to a place on its way around turrets a wave goes on
	local GUARD_RANGE = 3000 -- from the base: the enemies known there are what home has to be a match for, with the dial `guard`
	-- A group is stuck when for FRAMES nobody came closer to the goal or reached it. On the way there it is none while its
	-- centre keeps moving by MOVED, as a way can lead away from the goal first, but for no longer than TIMES what the way
	-- should take. MOVED = 0: only what comes closer counts.
	local STUCK = { FRAMES = 1800, MOVED = 300, TIMES = 3 }
	local SPARED_SHARE = 0.2 -- of a wave or of those at home: what they can do without
	local TARGET_SHARE = 0.7 -- of the margins of its level that a wave needs once it is out
	local PATIENCE = 7200 -- waits after which half the size of a wave will do, and any target
	local LEFT_OUT, EMPTY_LEFT_OUT = 9000, 1800 -- for places that nobody reached, and those found empty
	local ALARM_FRAMES = 600 -- until an alarm is over, after the last sighting
	local LAUNCH_QUERIES = 10 -- that the search for a wave's target takes from the budget of its frame

	local min, max, distance2d = math.min, math.max, math.distance2d
	local math_ceil, math_floor, math_huge = math.ceil, math.floor, math.huge
	local CMD_FIGHT, CMD_MOVE = CMD.FIGHT, CMD.MOVE

	local spGetUnitDefID = Spring.GetUnitDefID
	local spGetUnitPosition = Spring.GetUnitPosition

	local SimpleAITeamIDs, heldFields, allyTeamOf = ai.SimpleAITeamIDs, ai.heldFields, ai.allyTeamOf
	local canFly, threat, staysBehind, speedOf = ai.canFly, ai.threat, ai.staysBehind, ai.speedOf
	local levelOf, viewOf, armies, teams = ai.levelOf, ai.viewOf, ai.armies, ai.teams
	local groupOf, memberOf, arrivedAt, guardOf = ai.groupOf, ai.memberOf, ai.arrivedAt, ai.guardOf
	local isDefenderAI, commanderHome, firstOrders = ai.isDefenderAI, ai.commanderHome, ai.firstOrders
	local ThreatAt, IsReachable, BestTarget, NextPlace = ai.ThreatAt, ai.IsReachable, ai.BestTarget, ai.NextPlace
	local CellAt, forwardPoints, TURNS = ai.CellAt, ai.forwardPoints, ai.TURNS
	local NewGroup, JoinGroup, MoveMembers, SetGoal = ai.NewGroup, ai.JoinGroup, ai.MoveMembers, ai.SetGoal
	local IsOfKind, IsOnMap, GetAlarm = ai.IsOfKind, ai.IsOnMap, ai.GetAlarm

	local KINDS = { "land", "water", "both", "air" } ---@type SimpleAIGround[] the first one goes in a tie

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

	-- With the dials `lines`, `spread` or `lineUp` its members stand in lines, seen from where it comes from.
	local function SendWave(wave, state, goal, from)
		SetGoal(wave, state, CMD_FIGHT, goal)
		local level = levelOf[wave.teamID]
		if level.lines > 0 or level.spread > 0 or level.lineUp > 0 then
			wave.from, wave.lines, wave.inLine = from, {}, {}
		end
		wave.closesUp = level.lineUp > 0 and state == "march"
	end

	-- The turret at its target or beside it that it would meet first.
	---@return integer? cell
	local function FirstTurret(wave, view, centre)
		local COLUMNS, cell, least = ai.CELLS.COLUMNS, nil, math_huge ---@type integer, integer?, number
		local column = (wave.cell - 1) % COLUMNS
		for rowStart = wave.cell - COLUMNS, wave.cell + COLUMNS, COLUMNS do
			for other = rowStart - (column > 0 and 1 or 0), rowStart + (column < COLUMNS - 1 and 1 or 0) do
				local reach = view.turretRange[other] or 0
				if reach > 0 then
					local way = distance2d(centre.x, centre.z, view.turretX[other], view.turretZ[other]) - reach
					if way > 0 and way < least then
						cell, least = other, way
					end
				end
			end
		end
		return cell
	end

	-- Of its members that outrange the turret: by type, how far from it they stop.
	---@return table<integer, number?>?
	local function StandsOf(wave, reach)
		local stands ---@type table<integer, number?>?
		for _, unitID in ipairs(ai.slotUnits) do
			local unitDefID = groupOf[unitID] == wave and spGetUnitDefID(unitID)
			local distance = unitDefID and ai.isSiege[unitDefID] and SIEGE.SHARE * ai.groundRange[unitDefID] or 0
			if unitDefID and distance > reach then
				stands = stands or {}
				stands[unitDefID] = distance
			end
		end
		return stands
	end

	---@return integer? cell of a turret that some of its members can shoot at from out of its reach
	---@return table<integer, number?>? stands
	local function Besieges(wave)
		local view, centre = viewOf[wave.teamID], wave.centre or wave.place
		local mayShoot = levelOf[wave.teamID].siege > 0 and wave.kind ~= "air"
		local cell = mayShoot and FirstTurret(wave, view, centre) ---@type any
		local stands = cell and StandsOf(wave, view.turretRange[cell])
		return stands and cell, stands
	end

	local function StartSiege(wave)
		local view, centre = viewOf[wave.teamID], wave.centre or wave.place
		local cell, stands = Besieges(wave) ---@type any, any
		if not (cell and stands) then
			return
		end
		local x, z, reach = view.turretX[cell], view.turretZ[cell], view.turretRange[cell] ---@type any, any, any
		local share = min((reach + SIEGE.MARGIN) / distance2d(centre.x, centre.z, x, z), 1)
		local waitX, waitZ = x + (centre.x - x) * share, z + (centre.z - z) * share
		local canWait = IsReachable(wave.kind, centre.x, centre.z, waitX, waitZ)
		ai.lastGroupOrder = ai.lastGroupOrder + 2
		wave.siege = {
			x = x,
			z = z,
			cell = cell,
			reach = reach,
			from = { x = centre.x, z = centre.z },
			stands = stands,
			order = ai.lastGroupOrder - 1,
			since = ai.slotFrame,
			waitsAt = canWait and { x = waitX, z = waitZ } or centre,
			waitOrder = ai.lastGroupOrder,
			inLine = 0,
		}
	end

	-- The next turret once this one is gone, and after a while the others go too, while those of the long range go on.
	local function PlanSiege(wave, view)
		local siege, now = wave.siege, ai.slotFrame ---@type any, integer
		local isSame = view.turretX[siege.cell] == siege.x and view.turretZ[siege.cell] == siege.z
		if not isSame or view.turretRange[siege.cell] <= 0 then
			wave.siege, wave.progressAt = nil, now
			StartSiege(wave)
		elseif siege.waitsAt then
			local isOver = siege.startedAt and now - siege.startedAt >= SIEGE.FRAMES
			if isOver or now - siege.since >= SIEGE.MOST_FRAMES then
				siege.waitsAt, wave.progressAt = nil, now
			end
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

	-- Waves that form a line or go from there, and lists of units that get their orders together: from `first` to `last`.
	local linedWaves, volleys = {}, { first = 1, last = 0 } ---@type SimpleAIGroup[], any

	local function SendTogether(units)
		volleys.last = volleys.last + 1
		volleys[volleys.last] = { units = units, at = 1, perFrame = math_ceil(#units / LINE.ORDER_FRAMES) }
	end

	local function NoteLined(wave)
		if not table.contains(linedWaves, wave) then
			linedWaves[#linedWaves + 1] = wave
		end
	end

	local function MayLineUp(wave)
		local isRecent = wave.linedAt and ai.slotFrame - wave.linedAt < LINE.AGAIN
		local mayForm = levelOf[wave.teamID].lineUp > 0 and wave.kind ~= "air"
		return mayForm and wave.count >= LINE.UNITS and not isRecent
	end

	-- Inside of Look. Of those that are not in sight the type is not known.
	local function LongestRange(units)
		local range = 0 ---@type number
		for _, unit in ipairs(units) do
			local unitDefID = spGetUnitDefID(unit.unitID)
			range = max(range, unitDefID and ai.groundRange[unitDefID] or 0)
		end
		return range
	end

	local function ReachAround(teamID, x, z)
		local view, units = viewOf[teamID], {} ---@type any, SimpleAIRememberedUnit[]
		for _, unit in ipairs(view.units or {}) do
			local isNear = distance2d(x, z, unit.x, unit.z) <= LINE.RANGE
			if isNear and not unit.isDead and view.scannedAt - unit.seenAt <= LINE.KNOWN_FRAMES then
				units[#units + 1] = unit
			end
		end
		local range = (units[1] and ai.Look(teamID, LongestRange, units) or 0) --[[@as number]]
		return range > 0 and min(range, LINE.MOST_REACH) or LINE.REACH
	end

	-- Units that were seen so many frames before the last scan at most, and turrets, in the cells around a place.
	---@return { x: number, z: number, reach: number, strength: number }[]
	local function ArmedAround(view, x, z, unitReach, age)
		local armed, COLUMNS, ROWS, cell = {}, ai.CELLS.COLUMNS, ai.CELLS.ROWS, CellAt(x, z) - 1
		local column, row = cell % COLUMNS, math_floor(cell / COLUMNS)
		for rowStart = max(row - LINE.CELLS, 0) * COLUMNS, min(row + LINE.CELLS, ROWS - 1) * COLUMNS, COLUMNS do
			for other = rowStart + max(column - LINE.CELLS, 0) + 1, rowStart + min(column + LINE.CELLS, COLUMNS - 1) + 1 do
				local mobile, reach = view.mobile[other], view.turretRange[other]
				if mobile > 0 and view.scannedAt - view.mobileAt[other] <= age then
					armed[#armed + 1] =
						{ x = view.mobileX[other], z = view.mobileZ[other], reach = unitReach, strength = mobile }
				end
				if reach > 0 then
					local strength = view.fixed[other]
					armed[#armed + 1] =
						{ x = view.turretX[other], z = view.turretZ[other], reach = reach, strength = strength }
				end
			end
		end
		return armed
	end

	-- Strength of those that reach one of the members or nearly do, and the one that is the nearest to that.
	local function ComingClose(wave, units, armed)
		local strength, nearest, least = 0, nil, math_huge ---@type number, any, number
		for _, enemy in ipairs(armed) do
			local way = math_huge ---@type number
			for _, unitID in ipairs(units) do
				local member = groupOf[unitID] == wave and memberOf[unitID]
				if member and member.x and member.z then
					way = min(way, distance2d(member.x, member.z, enemy.x, enemy.z) - enemy.reach)
				end
			end
			if way <= LINE.CLOSE then
				strength = strength + enemy.strength
				if way < least then
					nearest, least = enemy, way
				end
			end
		end
		return strength, nearest
	end

	local function DirectionTo(from, target)
		local way = max(distance2d(from.x, from.z, target.x, target.z), 1)
		return (target.x - from.x) / way, (target.z - from.z) / way
	end

	-- Whether it forms its line now instead of going to its target: neither for a few enemies nor in reach of them.
	local function FormsLine(wave, from)
		if not MayLineUp(wave) or Besieges(wave) then
			return false
		end
		local teamID, target, now = wave.teamID, wave.target, ai.slotFrame
		local _, known = NeedAt(teamID, target.x, target.z, 0)
		if known <= LINE.SHARE * wave.present then
			return false
		end
		local view, centre, members = viewOf[teamID], wave.centre or from, {}
		for _, unitID in ipairs(ai.slotUnits) do
			members[#members + 1] = groupOf[unitID] == wave and unitID or nil
		end
		local reach = ReachAround(teamID, target.x, target.z)
		local armed = ArmedAround(view, centre.x, centre.z, reach, LINE.KNOWN_FRAMES)
		if ComingClose(wave, members, armed) > CONTACT.SHARE * wave.present then
			return false
		end
		armed[#armed + 1] = { x = target.x, z = target.z, reach = reach, strength = known }
		local dirX, dirZ = DirectionTo(centre, target)
		local step = math_huge ---@type number
		for _, enemy in ipairs(armed) do
			local isAhead = (enemy.x - centre.x) * dirX + (enemy.z - centre.z) * dirZ > 0
			local way, least = distance2d(centre.x, centre.z, enemy.x, enemy.z), enemy.reach + LINE.MARGIN
			step = isAhead and min(step, way - math.clamp(way, least, least + LINE.SLACK)) or step
		end
		step = step < math_huge and step or 0
		local x, z = centre.x + dirX * step, centre.z + dirZ * step
		local canStand = IsOnMap(x, z) and IsReachable(wave.kind, centre.x, centre.z, x, z)
		SetGoal(wave, "attack", CMD_MOVE, canStand and { x = x, z = z } or { x = centre.x, z = centre.z })
		wave.from, wave.isFormed, wave.linedAt = centre, true, now
		local pace = PaceOf(wave)
		wave.muster = {
			reach = reach,
			units = ai.LineUp(wave, dirX, dirZ),
			ends = now + LINE.FRAMES + (pace < math_huge and 30 * math.abs(step) / pace or 0),
		}
		SendTogether(wave.muster.units)
		NoteLined(wave)
		return true
	end

	-- All at once, each one to its own place beside the target. Aircraft wait at home until now, as they would arrive long
	-- before the others.
	local function Charge(army, wave, from)
		SendWave(wave, "attack", wave.target, from)
		if wave.kind ~= "air" then
			MoveMembers(army.home, wave, "air", 0)
		end
		StartSiege(wave)
		if levelOf[wave.teamID].lineUp > 0 and wave.kind ~= "air" and not wave.siege then
			SetPace(wave)
			wave.isFormed = true
			local dirX, dirZ = DirectionTo(from, wave.target)
			SendTogether(ai.LineUp(wave, dirX, dirZ, true))
			NoteLined(wave)
		end
	end

	local function Attack(army, wave, from)
		if not FormsLine(wave, from) then
			Charge(army, wave, levelOf[wave.teamID].lineUp > 0 and wave.centre or from)
		end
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

	local comparedAt = -1 ---@type integer the last frame in which a wave compared its ways
	local function ComparesWays(level)
		return level.flank > 0 or level.route > 0
	end

	-- Whether another wave has done so in this frame, and a wave of this team may have to do it too.
	local function WaitsToCompare(teamID)
		return FAST.ON and comparedAt == ai.slotFrame and ComparesWays(levelOf[teamID])
	end

	-- To a place before its target where the wave gathers, or right to the target when none will do. Further back when it
	-- cannot stand there, or the enemy is stronger, as units arrive one by one. With the dial `route` around turrets.
	local function March(army, wave, from, share)
		local teamID, way = wave.teamID, distance2d(from.x, from.z, wave.target.x, wave.target.z)
		local start = wave.centre or from -- it can get a new target on its way
		comparedAt = ComparesWays(levelOf[teamID]) and ai.slotFrame or comparedAt
		wave.loots = 0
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

	-- The rich field of wrecks in the cell of its target, with the dial `fieldWorth`.
	---@return SimpleAIFieldObjective?
	local function FieldAt(wave, cell)
		for _, field in ipairs(wave.kind ~= "air" and ai.FieldObjectives(wave.teamID) or {}) do
			if field.cell == cell then
				return field
			end
		end
	end

	-- Also the one to which it would go back.
	local function LeaveField(wave)
		local held, field = heldFields[allyTeamOf[wave.teamID]], wave.field or (wave.resume and wave.resume.field)
		if field and held[field.cell] == wave then
			held[field.cell] = nil
		end
		wave.field, wave.resume = nil, nil
	end

	-- No other wave of its side goes to the field of wrecks there.
	local function SetTarget(wave, x, z, cell)
		LeaveField(wave)
		wave.target, wave.cell = x and { x = x, z = z } or nil, cell
		local field, held = x and FieldAt(wave, cell), heldFields[allyTeamOf[wave.teamID]]
		if field and not (held[cell] and held[cell].count > 0) then
			wave.field, held[cell] = field, wave
		end
	end

	-- The wave without a target that holds a metal spot, which the next one comes to as to those at the forward point.
	---@return SimpleAIGroup?
	local function HolderOf(army)
		for _, wave in ipairs(army.waves) do
			if wave.state == "hold" and not (wave.field or wave.mendsUntil) then
				return wave
			end
		end
	end

	-- With the dial `guard` a side that is far ahead keeps at home what the enemies known near the base ask for, else a share.
	local function SparedOf(teamID, army, force)
		if levelOf[teamID].guard > 0 and army.isFarAhead then
			return min(ai.KnownWithin(teamID, army.base.x, army.base.z, GUARD_RANGE), force)
		end
		return SPARED_SHARE * force
	end

	-- The strongest kind that has a target goes. Those that wait at the forward point or hold a metal spot go too, and the
	-- others gather there.
	local function Launch(teamID, army)
		local level, home, wave = levelOf[teamID], army.home, NewGroup(teamID)
		local front = army.frontGroup or HolderOf(army)
		local size = max(level.waveMetal, level.waveSeconds * teams[teamID].metalIncome) * army.waveFactor
		local share, strength = 1, home.threat + (front and front.threat or 0)
		if ai.slotFrame - max(army.waitFrom, army.nextWaveAt) >= PATIENCE then
			size, share = size / 2, 0
		end
		-- Units that cannot get to any known enemy stay, instead of looking around at home.
		local isReady = strength >= size and not WaitsToCompare(teamID) -- else in its next turn
		local knowsEnemy = isReady and BestTarget(teamID, "air", army.rally.x, army.rally.z, size, 0)
		if not isReady then
			return
		end
		ai.queriesLeft = ai.queriesLeft - LAUNCH_QUERIES
		local force, from, spared, isAtFront = 0, nil, 0, false ---@type number, SimpleAIPlace?, number, boolean
		for _, kind in ipairs(KINDS) do
			local atHome = ForceOf(home, kind)
			local goesAhead = front and (kind == "land" or kind == "both" or kind == front.kind)
			local atFront = goesAhead and ForceOf(front, kind) or 0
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
		local target = wave.target ---@type any
		SetTarget(wave, target.x, target.z, wave.cell)
		if front and isAtFront then
			MoveMembers(front, wave, wave.kind, 0)
			if front.count == 0 then
				front.joined, front.endedBy = wave, "joined" -- for those that come back from their repair
				army.frontGroup = front ~= army.frontGroup and army.frontGroup or nil
				table.removeFirst(army.waves, front)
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
					LeaveField(small)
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
	local function EnemiesAround(army, wave, view, range, cells, share)
		local known, least, isInContact = 0, share * wave.present, false ---@type number, number, boolean
		local most, place, contactCell = least, nil, nil ---@type number, SimpleAIPlace?, integer?
		local centre, COLUMNS, ROWS = wave.centre or wave.place, ai.CELLS.COLUMNS, ai.CELLS.ROWS
		local centreCell = CellAt(centre.x, centre.z) - 1
		local centreColumn, centreRow = centreCell % COLUMNS, math_floor(centreCell / COLUMNS)
		for row = max(centreRow - cells, 0), min(centreRow + cells, ROWS - 1) do
			for column = max(centreColumn - cells, 0), min(centreColumn + cells, COLUMNS - 1) do
				local cell = row * COLUMNS + column + 1
				local x, z, strength = view.mobileX[cell], view.mobileZ[cell], 0 ---@type number, number, number
				if view.mobile[cell] > 0 and distance2d(centre.x, centre.z, x, z) <= range then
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
	-- them in two scans, without being as strong in between. They attack only from the dial `marchOdds` on.
	---@return boolean isLosing
	---@return boolean isWeaker they are too weak at the moment
	local function IsLosing(wave, level, view, known)
		local isOut = wave.state ~= "attack" or wave.muster
		local odds = isOut and level.marchOdds > 0 and level.marchOdds or level.leave
		if wave.present >= known then
			wave.lowAt = nil
		elseif wave.present < odds * known then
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

	-- At the start of its way it notes where it is and how long that may take.
	local function IsStuck(group)
		local now, centre = ai.slotFrame, group.centre or group.place
		if STUCK.MOVED > 0 and centre and not (group.isThere or group.isAtFront) then
			if group.walk ~= group.order then
				local way, pace = distance2d(centre.x, centre.z, group.goal.x, group.goal.z), PaceOf(group)
				local frames = pace < math_huge and max(30 * STUCK.TIMES * way / pace, STUCK.FRAMES) or math_huge
				group.walk, group.mark, group.walkEnds = group.order, centre, now + frames
			elseif now >= group.walkEnds then
				return true
			elseif distance2d(centre.x, centre.z, group.mark.x, group.mark.z) >= STUCK.MOVED then
				group.mark, group.progressAt = centre, now
			end
		end
		return now - group.progressAt >= STUCK.FRAMES
	end

	-- With the dial `loot`: the nearest known extractor beside the way of a wave, if that can take it by the margins of its
	-- level.
	---@return SimpleAIPlace?
	---@return integer? cell
	local function LootNear(army, wave, view, centre)
		local range, COLUMNS, ROWS = levelOf[wave.teamID].loot, ai.CELLS.COLUMNS, ai.CELLS.ROWS
		local least, place, lootCell = range, nil, nil ---@type number, SimpleAIPlace?, integer?
		local centreCell, reach = CellAt(centre.x, centre.z) - 1, math_ceil(range / ai.CELLS.SIZE)
		local centreColumn, centreRow = centreCell % COLUMNS, math_floor(centreCell / COLUMNS)
		for row = max(centreRow - reach, 0), min(centreRow + reach, ROWS - 1) do
			for column = max(centreColumn - reach, 0), min(centreColumn + reach, COLUMNS - 1) do
				local cell = row * COLUMNS + column + 1
				if view.extractors[cell] > 0 and cell ~= wave.cell and (army.skip[cell] or 0) <= ai.slotFrame then
					local x, z = view.x[cell], view.z[cell]
					local distance = distance2d(centre.x, centre.z, x, z)
					local isNearer = distance < least or (distance == least and not place)
					if isNearer and IsReachable(wave.kind, centre.x, centre.z, x, z) then
						local needed = NeedAt(wave.teamID, x, z, 1)
						if needed <= wave.present then
							least, place, lootCell = distance, { x = x, z = z }, cell
						end
					end
				end
			end
		end
		return place, lootCell
	end

	-- What it does now is kept for when it is done with that extractor.
	local function TakeLoot(wave, place, cell, centre)
		wave.resume = {
			state = "march",
			goal = wave.goal,
			nextGoal = wave.nextGoal,
			target = wave.target,
			cell = wave.cell,
			field = wave.field,
		}
		wave.target, wave.cell, wave.field = place, cell, nil
		wave.loots = (wave.loots or 0) + 1
		SendWave(wave, "attack", place, centre)
		StartSiege(wave)
	end

	local function Resume(wave, centre)
		local saved = wave.resume ---@type any
		wave.target, wave.cell, wave.field, wave.resume = saved.target, saved.cell, saved.field, nil
		SendWave(wave, saved.state, saved.goal, centre)
		wave.nextGoal = saved.nextGoal
		if saved.state == "march" then
			SetPace(wave)
		else
			wave.holdsUntil = saved.holdsUntil or ai.slotFrame + HOLD.FRAMES
		end
	end

	-- Share of their health that its members have, by their strength.
	local function HealthOf(wave)
		local left, full = 0, 0 ---@type number, number
		for _, unitID in ipairs(ai.slotUnits) do
			local unitDefID = groupOf[unitID] == wave and spGetUnitDefID(unitID)
			if unitDefID then
				local health, maxHealth = Spring.GetUnitHealth(unitID)
				---@cast health number
				left, full = left + threat[unitDefID] * health / maxHealth, full + threat[unitDefID]
			end
		end
		return full > 0 and left / full or 1
	end

	-- Whether the bot that follows a wave of the team, this one or another, can be there before the others would go on.
	local function HasFollower(army, wave, centre)
		local unitID, waiting = army.follower, ai.WaitingGroup(wave.teamID) or wave
		if not unitID or ai.menders[unitID] ~= wave.teamID or waiting ~= wave then
			return false
		end
		local x, _, z = spGetUnitPosition(unitID)
		---@cast x number
		---@cast z number
		local unitDefID = spGetUnitDefID(unitID) ---@type any
		local seconds = distance2d(x, z, centre.x, centre.z) / speedOf[unitDefID]
		return seconds <= MENDING.FRAMES / 30 and ai.IsReachable(ai.GroundOf(unitDefID), x, z, centre.x, centre.z)
	end

	-- With the dial `fieldMend` a hurt wave stays where it won a fight until the bot has repaired it. It keeps its target.
	local function WaitsForRepair(army, wave, centre)
		local least = levelOf[wave.teamID].fieldMend
		if least <= 0 or not HasFollower(army, wave, centre) or HealthOf(wave) >= least then
			return false
		end
		SetGoal(wave, "hold", CMD_FIGHT, { x = centre.x, z = centre.z })
		wave.mendsUntil = ai.slotFrame + MENDING.FRAMES
		return true
	end

	-- Whether armed enemies are known so near to the place. It looks at the cells around it, as the list of all that are known
	-- is long on a large map.
	local function KnowsEnemyWithin(view, x, z, radius)
		local COLUMNS, ROWS, reach = ai.CELLS.COLUMNS, ai.CELLS.ROWS, math_ceil(radius / ai.CELLS.SIZE)
		local cell = CellAt(x, z) - 1
		local column, row = cell % COLUMNS, math_floor(cell / COLUMNS)
		ai.queriesLeft = ai.queriesLeft - 1 -- about as long as one
		for rowStart = max(row - reach, 0) * COLUMNS, min(row + reach, ROWS - 1) * COLUMNS, COLUMNS do
			for other = rowStart + max(column - reach, 0) + 1, rowStart + min(column + reach, COLUMNS - 1) + 1 do
				if view.mobile[other] + view.fixed[other] > 0 then
					local cellX, cellZ = ai.CellCentre(other)
					if distance2d(x, z, cellX, cellZ) <= radius then
						return true
					end
				end
			end
		end
		return false
	end

	-- Its own and planned extractors far from the base, the one nearest to where the enemy started first.
	local function OuterSpots(army, teamID)
		local spots, starts = {}, ai.EnemyStarts(teamID) ---@type { x: number, z: number, distance: number }[], any
		local function Add(place)
			local distance = math_huge ---@type number
			for _, start in ipairs(starts) do
				distance = min(distance, distance2d(place.x, place.z, start.x, start.z))
			end
			if distance2d(place.x, place.z, army.base.x, army.base.z) > HOLD.OUTER then
				spots[#spots + 1] = { x = place.x, z = place.z, distance = distance }
			end
		end
		for _, unitID in ipairs(ai.slotUnits) do
			local site = ai.sites[unitID]
			if site and ai.SimpleExtractorDefs[site.defID] then
				Add(site)
			end
		end
		for spot, builderID in pairs(ai.claims[allyTeamOf[teamID]]) do -- sorted below
			local plan = ai.plans[builderID]
			if plan and plan.teamID == teamID then
				Add(spot)
			end
		end
		table.sort(spots, function(a, b)
			if a.distance ~= b.distance then
				return a.distance < b.distance
			end
			return a.x < b.x or (a.x == b.x and a.z < b.z)
		end)
		return spots
	end

	-- The first of them near which enemies are known that the wave could beat there.
	---@return SimpleAIPlace?
	local function OuterSpot(army, wave, centre)
		local teamID = wave.teamID
		for _, spot in ipairs(OuterSpots(army, teamID)) do
			local isReachable = IsReachable(wave.kind, centre.x, centre.z, spot.x, spot.z)
			if isReachable and KnowsEnemyWithin(viewOf[teamID], spot.x, spot.z, HOLD.ENEMIES) then
				local needed = NeedAt(teamID, spot.x, spot.z, wave.share)
				if needed <= wave.present then
					return { x = spot.x, z = spot.z }
				end
			end
		end
	end

	local function HoldSpot(wave, spot, centre)
		LeaveField(wave)
		wave.target, wave.cell = spot, CellAt(spot.x, spot.z)
		SendWave(wave, "hold", spot, centre)
		wave.lookAt = ai.slotFrame + HOLD.LOOK_FRAMES
	end

	-- One without a target goes there, with the dial `hold`, unless little is left of it.
	local function HoldsOuterSpot(army, wave, centre)
		local level = levelOf[wave.teamID]
		local mayHold = level.hold > 0 and wave.kind ~= "air" and wave.present >= HOLD.LEAST_SHARE * level.waveMetal
		local spot = mayHold and OuterSpot(army, wave, centre) or nil
		if spot then
			HoldSpot(wave, spot, centre)
		end
		return spot ~= nil
	end

	-- Whether a wave in the state "hold" stays there for now.
	local function KeepsHolding(army, wave, centre)
		local now, field = ai.slotFrame, wave.field
		if wave.mendsUntil then
			if now < wave.mendsUntil and HasFollower(army, wave, centre) and HealthOf(wave) < MENDING.HEALED then
				return true
			end
			army.wonAt = { x = wave.goal.x, z = wave.goal.z, ends = now + MENDING.WON_FRAMES }
			return false
		elseif field then
			return now < (wave.holdsUntil or 0) and FieldAt(wave, field.cell) ~= nil
		elseif now < (wave.lookAt or 0) then
			return true
		end
		local spot = OuterSpot(army, wave, centre)
		if spot and distance2d(spot.x, spot.z, wave.goal.x, wave.goal.z) > HOLD.MOVED then
			HoldSpot(wave, spot, centre)
		end
		wave.lookAt = now + HOLD.LOOK_FRAMES
		return spot ~= nil
	end

	-- In its line it also weighs its odds against those at its target, which are further away.
	---@param known number around it
	local function KnownTo(wave, known)
		if not wave.muster then
			return known
		end
		local _, atTarget = NeedAt(wave.teamID, wave.target.x, wave.target.z, 0)
		return max(known, atTarget)
	end

	-- Too weak by the dials it stays in its line, until the next scan has it leave whole.
	local function IsMatch(army, wave, view)
		local level = levelOf[wave.teamID]
		local known = EnemiesAround(army, wave, view, CONTACT.RANGE, CONTACT.CELLS, CONTACT.SHARE)
		return level.leave <= 0 or wave.present >= max(level.marchOdds, level.leave) * KnownTo(wave, known)
	end

	-- Enemies for whom a wave on its march forms a line before they are in contact, when it is a match for them.
	---@return SimpleAIPlace?
	---@return integer? cell
	local function EnemiesAhead(army, wave, level, view)
		local known, isSeen, place, cell = EnemiesAround(army, wave, view, LINE.RANGE, LINE.CELLS, LINE.SHARE)
		if not (isSeen and place) or wave.present < max(level.marchOdds, level.leave) * known then
			return
		end
		local centre = wave.centre or wave.place
		local dirX, dirZ = DirectionTo(centre, place)
		local wayX, wayZ = DirectionTo(centre, wave.goal)
		if wave.muster or dirX * wayX + dirZ * wayZ >= LINE.AHEAD then
			return place, cell
		end
	end

	-- Waves that ReactInContact looks at, and members that it visits: lists from `first` to `last`.
	local looks, visits = { first = 1, last = 0 }, { first = 1, last = 0 } ---@type any, any
	local function Push(list, value)
		list.last = list.last + 1
		list[list.last] = value
	end

	local function Pop(list)
		local value = list[list.first]
		if value then
			list[list.first], list.first = nil, list.first + 1
		end
		return value
	end

	local function LookSoon(wave)
		if not wave.isQueued then
			wave.isQueued = true
			Push(looks, wave)
		end
	end

	-- A wave that is beaten, stuck, needed at home or without a target ends: its members go home and join the others, or
	-- gather for the next one at the forward point.
	local function PlanWave(teamID, army, wave, alarm)
		local level, view, now, cell = levelOf[teamID], viewOf[teamID], ai.slotFrame, wave.cell
		local isMarching, isHolding, centre = wave.state == "march", wave.state == "hold", wave.centre or wave.place
		local isNeeded = alarm
			and not alarm.isFar
			and alarm.strength > max(army.home.threat, SPARED_SHARE * wave.threat)
		local known, isInContact, place, contactCell = 0, false, nil, nil ---@type number, boolean, SimpleAIPlace?, integer?
		if wave.kind ~= "air" and (level.contact > 0 or level.leave > 0) then
			known, isInContact, place, contactCell =
				EnemiesAround(army, wave, view, CONTACT.RANGE, CONTACT.CELLS, CONTACT.SHARE)
		end
		local looksAhead = wave.muster or (isMarching and not wave.isAtFront and MayLineUp(wave))
		if level.contact > 0 and not place and looksAhead then
			place, contactCell = EnemiesAhead(army, wave, level, view)
		end
		local hasWon = wave.isInContact and not isInContact and wave.state == "attack" and not wave.muster
		wave.isInContact = isInContact
		if wave.siege then
			PlanSiege(wave, view)
		end
		-- One that was sent against any enemy only counts its losses. Most of the enemies that beat it meet it on the way.
		local isLosing, isWeaker, isWeak = false, false, false
		if level.leave > 0 and wave.share > 0 and wave.kind ~= "air" then
			isLosing, isWeaker = IsLosing(wave, level, view, KnownTo(wave, known))
		elseif wave.present < level.retreat * wave.launched then
			local atTarget = ThreatAt(teamID, wave.target.x, wave.target.z)
			isWeak = max(atTarget, (ThreatAt(teamID, wave.place.x, wave.place.z))) > wave.present
		end
		local isBeaten = wave.fighters == 0 or isWeak -- anti-air alone wins nothing
		-- While it gathers, that ends by itself.
		local endsBySelf = level.regather < math_huge and GATHER_FRAMES < math_huge
		local gatherFrom = endsBySelf and isMarching and wave.gatherFrom or nil
		local isWaiting = gatherFrom or isHolding or wave.muster or (wave.siege and wave.siege.waitsAt)
		local isStuck = not isWaiting and IsStuck(wave)
		local isEmpty = view.lookedAt[cell] >= wave.since
			and view.mobile[cell] + view.mobileWorth[cell] + view.fixed[cell] + view.worth[cell] == 0
		local field, mayGoOn = wave.field, not (isNeeded or isBeaten or isLosing)
		-- Nobody is at the field of wrecks that it goes for, so it is its target until it is eaten.
		local isClear = field and isEmpty and not isHolding and FieldAt(wave, field.cell) ~= nil ---@type any
		isEmpty = isEmpty and not (isClear or isHolding)
		local isLate = gatherFrom and now - gatherFrom >= GATHER_FRAMES
		local isGathered = isMarching and (isLate or wave.arrived >= level.gather * wave.expected)
		local isPastTurrets = wave.nextGoal
			and (isGathered or isStuck or distance2d(centre.x, centre.z, wave.goal.x, wave.goal.z) <= WAY_NEAR)

		local meets = place and level.contact > 0 and not isWeaker and (isMarching or isEmpty or isClear or isHolding)
		if mayGoOn and isHolding and not meets then
			if KeepsHolding(army, wave, centre) then
				return
			elseif wave.mendsUntil then
				Attack(army, wave, centre)
				return
			end
			isEmpty = true
		end
		if isEmpty or (isStuck and not isPastTurrets) then
			army.skip[cell] = now + (isEmpty and EMPTY_LEFT_OUT or LEFT_OUT)
			army.unreached[cell] = not (isEmpty or isMarching) and now + LEFT_OUT or nil
		elseif isLosing then
			army.skip[cell] = now + LOSING.LEFT_OUT
		end
		if mayGoOn and wave.muster and (place or not isEmpty) then
			if place and isEmpty then -- they have moved
				wave.target, wave.cell = place, contactCell
			end
			return
		elseif mayGoOn and not meets and wave.resume and (isEmpty or isStuck) then
			Resume(wave, centre)
			return
		elseif mayGoOn and not (isStuck and not isPastTurrets) then
			if place and meets then
				if field and (isClear or isHolding) then -- it comes back
					local saved = { state = "hold", goal = field, target = wave.target, cell = cell, field = field }
					saved.holdsUntil = wave.holdsUntil
					wave.resume, wave.field = saved, nil
				elseif field then
					LeaveField(wave)
				end
				wave.target, wave.cell = place, contactCell
				Attack(army, wave, centre)
				return
			elseif hasWon and WaitsForRepair(army, wave, centre) then
				return
			elseif isClear and field and distance2d(centre.x, centre.z, field.x, field.z) <= HOLD.RANGE then
				SendWave(wave, "hold", field, centre)
				wave.holdsUntil = now + HOLD.FRAMES
				return
			elseif isPastTurrets and not isEmpty then
				GoOnMarching(wave)
				return
			end
			local isOnWay = isMarching and not (isEmpty or wave.gatherFrom or wave.isAtFront or isInContact)
			if isOnWay and level.loot > 0 and wave.kind ~= "air" and (wave.loots or 0) < MOST_LOOTS then
				local loot, lootCell = LootNear(army, wave, view, centre)
				if loot then
					TakeLoot(wave, loot, lootCell, centre)
					return
				end
			end
			if not (isEmpty or isGathered) then
				return
			end
			local goal, way, startsHere = wave.goal, 0, wave.isAtFront ---@type SimpleAIPlace, number, boolean?
			local isTooStrong = NeedAt(teamID, wave.target.x, wave.target.z, wave.share) > wave.present
			if isTooStrong and startsHere and not (isEmpty or isLate) and wave.present < wave.expected then
				return -- more of them are on their way to the forward point
			elseif (isEmpty or isTooStrong or startsHere) and WaitsToCompare(teamID) then
				LookSoon(wave)
				return
			elseif isEmpty or isTooStrong then
				local x, z, nextCell ---@type any, any, any the results of either search
				x, z, nextCell = BestTarget(teamID, wave.kind, goal.x, goal.z, wave.present, wave.share)
				if not (x or isMarching) then
					x, z, nextCell = NextPlace(teamID, wave.kind, goal.x, goal.z, NEXT_PLACE_RANGE)
				end
				SetTarget(wave, x, z, nextCell)
				way = x and distance2d(goal.x, goal.z, x, z --[[@as number]]) or 0
			end
			if wave.target and (startsHere or way > level.regather) then
				March(army, wave, goal, wave.share)
				return
			elseif wave.target then
				Attack(army, wave, goal)
				return
			elseif HoldsOuterSpot(army, wave, centre) then
				return
			end
		end
		wave.endedBy = isNeeded and "alarm"
			or isBeaten and "beaten"
			or isLosing and "left"
			or isStuck and "stuck"
			or "no_target"
		LeaveField(wave)
		local goesHome = isNeeded or isStuck
		MoveMembers(wave, goesHome and army.home or FallBack(teamID, army, wave, alarm), nil, 0)
		table.removeFirst(army.waves, wave)
	end

	-- A place counts as looked at from a distance too, so a scout need not go all the way.
	local function PlanScout(teamID, army)
		local scout, cell = army.scout, army.scout.cell
		if cell and viewOf[teamID].lookedAt[cell] < scout.since then
			if not IsStuck(scout) then
				return
			end
			army.skip[cell] = ai.slotFrame + LEFT_OUT
		end
		local x, z, nextCell = NextPlace(teamID, scout.kind, scout.goal.x, scout.goal.z, math_huge, true)
		scout.cell = nextCell
		if x then
			---@cast z number
			SetGoal(scout, "scout", CMD_MOVE, { x = x, z = z })
		end
	end

	local function VisitNow(unitID, frame)
		local group, unitDefID = groupOf[unitID], spGetUnitDefID(unitID)
		if not (group and unitDefID) then
			return -- it died or left the team since then
		end
		local slotTeamID, slotFrame = ai.slotTeamID, ai.slotFrame
		ai.slotTeamID, ai.slotFrame = group.teamID, frame
		ai.VisitArmyUnit(unitID, unitDefID, group.teamID)
		ai.slotTeamID, ai.slotFrame = slotTeamID, slotFrame
	end

	-- A part of one wave in each frame, however many orders are left, but the units of the turn keep theirs.
	local function SendVolley(frame)
		local volley, left = volleys[volleys.first], ai.armyOrdersLeft
		if not volley or volleys.sentAt == frame then
			return
		end
		volleys.sentAt = frame
		local last = min(volley.at + volley.perFrame - 1, #volley.units) --[[@as integer]]
		for i = volley.at, last do
			ai.armyOrdersLeft = 2 -- its goal and its speed
			VisitNow(volley.units[i], frame)
		end
		ai.armyOrdersLeft = max(left - (last - volley.at + 1), min(left, FAST.ORDERS_KEPT)) --[[@as integer]]
		volley.at = last + 1
		if volley.at > #volley.units then
			Pop(volleys)
		end
	end

	-- Each turn of the team, before its units are visited: goals and states of its groups.
	function ai.PlanArmy(teamID)
		if #ai.slotUnits == 0 then
			return
		end
		local now, army = ai.slotFrame, armies[teamID] or ai.NewArmy(teamID)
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
		ai.PlanHome(teamID, army, alarm)
		ai.PlanWatch(teamID, army, alarm)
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
		if army.home.count == 0 and not (army.frontGroup or HolderOf(army)) then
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
		SendVolley(now)
	end

	-- The first wave of its kind near a unit that is out without one, as after its repair or the end of its wave.
	function ai.WaveNear(army, unitDefID, x, z)
		local isOut = army.home.state ~= "alarm" and distance2d(x, z, army.base.x, army.base.z) > JOIN.BASE
		for _, wave in ipairs(isOut and army.waves or {}) do
			local centre = wave.centre
			local isNear = centre and distance2d(x, z, centre.x, centre.z) <= JOIN.RANGE
			if isNear and IsOfKind(unitDefID, wave.kind) then
				return wave
			end
		end
	end

	-- As in a turn of its team, but with the places where its members are now. Those whose goal changed are visited next.
	local function LookAgain(wave, frame)
		local teamID, units = wave.teamID, Spring.GetTeamUnits(wave.teamID) ---@type integer, any
		local army = armies[teamID] ---@type SimpleAIArmy?
		wave.isQueued = nil
		if not army or not table.contains(army.waves, wave) then
			return
		end
		local slotTeamID, slotUnits, slotFrame = ai.slotTeamID, ai.slotUnits, ai.slotFrame
		ai.slotTeamID, ai.slotUnits, ai.slotFrame = teamID, units, frame
		local members = {} ---@type integer[]
		for _, unitID in ipairs(units) do
			local member = groupOf[unitID] == wave and memberOf[unitID]
			if member and member.x then
				local x, _, z = spGetUnitPosition(unitID)
				member.x, member.z = x, z
				members[#members + 1] = unitID
			end
		end
		CountWaves(army)
		local order, siege, isWaiting = wave.order, wave.siege, wave.siege and wave.siege.waitsAt
		PlanWave(teamID, army, wave, GetAlarm(teamID))
		local isSame = wave.siege == siege and (siege and siege.waitsAt) == isWaiting
		for _, unitID in ipairs(members) do
			local isSent = wave.isFormed and groupOf[unitID] == wave -- together with the others
			if not (isSent or (isSame and wave.order == order and groupOf[unitID] == wave)) then
				Push(visits, unitID)
			end
		end
		ai.slotTeamID, ai.slotUnits, ai.slotFrame = slotTeamID, slotUnits, slotFrame
	end

	-- Forming its line: whether it goes now. On its way from there: whether it has met the enemies, so that each one may go as
	-- fast as it can.
	local function LookAtLine(army, wave, frame)
		local muster, view, centre = wave.muster, viewOf[wave.teamID], wave.centre or wave.goal
		local units, strength, ready = muster and muster.units or ai.slotUnits, 0, 0 ---@type integer[], number, number
		local sumX, sumZ, count = 0, 0, 0 ---@type number, number, integer
		for _, unitID in ipairs(units) do
			local member, unitDefID = groupOf[unitID] == wave and memberOf[unitID], spGetUnitDefID(unitID)
			local x, _, z = nil, nil, nil ---@type number?, number?, number?
			if member and unitDefID then
				x, _, z = spGetUnitPosition(unitID)
			end
			if member and unitDefID and x and z then
				local place = member.lineOrder == wave.order and member.line or wave.goal
				member.x, member.z, strength = x, z, strength + threat[unitDefID]
				sumX, sumZ, count = sumX + x, sumZ + z, count + 1
				ready = ready + (distance2d(x, z, place.x, place.z) <= LINE.NEAR and threat[unitDefID] or 0)
			end
		end
		local armed = ArmedAround(view, centre.x, centre.z, muster and muster.reach or LINE.MET, 0)
		local coming, nearest = ComingClose(wave, units, armed)
		local isMet = coming > CONTACT.SHARE * strength
		if muster and count > 0 then
			wave.centre = { x = sumX / count, z = sumZ / count }
		elseif not muster then
			wave.pace = not isMet and frame - wave.since < LINE.PACE_FRAMES and wave.pace or nil
			return
		end
		if isMet then
			if wave.field then
				LeaveField(wave)
			end
			wave.target, wave.cell = { x = nearest.x, z = nearest.z }, CellAt(nearest.x, nearest.z)
		end
		local isReady = ready >= LINE.READY * strength or frame >= muster.ends
		if isMet or (isReady and IsMatch(army, wave, view)) then
			Charge(army, wave, wave.goal)
		end
	end

	-- Each of them in every 15th frame, whoever has the turn.
	local function LookAtLines(frame)
		for i = #linedWaves, 1, -1 do
			local wave, teamID = linedWaves[i], linedWaves[i].teamID
			local army = armies[teamID]
			local isOut = army and table.contains(army.waves, wave) and (wave.muster or (wave.isFormed and wave.pace))
			if not isOut then
				table.remove(linedWaves, i)
			elseif (frame - wave.since) % LINE.LOOK_FRAMES == 0 and frame > wave.since then
				local slotTeamID, slotUnits, slotFrame = ai.slotTeamID, ai.slotUnits, ai.slotFrame
				ai.slotTeamID, ai.slotUnits, ai.slotFrame = teamID, Spring.GetTeamUnits(teamID) or {}, frame
				LookAtLine(army, wave, frame)
				ai.slotTeamID, ai.slotUnits, ai.slotFrame = slotTeamID, slotUnits, slotFrame
			end
		end
	end

	-- After the step of the scan, for teams that weigh their odds. Also waves that met nobody at their last turn, but have
	-- enemies near them now.
	function ai.ReactInContact(frame)
		LookAtLines(frame)
		SendVolley(frame)
		for _, teamID in ipairs(FAST.ON and ai.turnFrames > FAST.LEAST_TURN and SimpleAITeamIDs or {}) do
			local army = levelOf[teamID].leave > 0 and viewOf[teamID].scannedAt == frame and armies[teamID]
			for _, wave in ipairs(army and army.waves or {}) do
				local centre = wave.centre
				if wave.isInContact or (centre and ThreatAt(teamID, centre.x, centre.z) > 0) then
					LookSoon(wave)
				end
			end
		end
		local wave = Pop(looks)
		if wave then
			LookAgain(wave, frame)
		end
		local left = FAST.VISITS ---@type integer
		while left > 0 and ai.armyOrdersLeft > FAST.ORDERS_KEPT and visits.first <= visits.last do
			VisitNow(Pop(visits), frame)
			left = left - 1
		end
	end

	function ai.WaitingGroup(teamID)
		for _, wave in ipairs(armies[teamID] and armies[teamID].waves or {}) do
			if wave.mendsUntil then
				return wave
			end
		end
	end

	ai.IsLost, ai.OpenFront = IsLost, OpenFront
end
