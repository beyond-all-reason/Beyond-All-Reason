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
	-- Waves in contact look at their odds again after each scan, not only in the turn of their team.
	local FAST = { ON = false }
	-- One that is under the odds of the dial `leave` in two scans, FRAMES apart, leaves whole. Nobody goes for its target again
	-- for LEFT_OUT.
	local LOSING = { FRAMES = 60, LEFT_OUT = 1800 }
	local WAY_STEP = 512 -- between the places on a way where the enemies known around it are looked up
	local WAY_NEAR = 600 -- so near to a place on its way around turrets a wave goes on
	local GUARD_RANGE = 3000 -- from the base: the enemies known there are what home has to be a match for, with the dial `guard`
	local STUCK_FRAMES = 1800 -- in which nobody came closer to the goal or reached it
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
		if wave.kind ~= "air" and (level.contact > 0 or level.leave > 0) then
			known, isInContact, place, contactCell = EnemiesAround(army, wave, view)
		end
		wave.isInContact = isInContact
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
			---@cast z number
			SetGoal(scout, "scout", CMD_MOVE, { x = x, z = z })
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

	-- Round 6, open: nobody does.
	function ai.ReactInContact() end

	-- Round 6, open: no wave waits.
	function ai.WaitingGroup() end

	ai.reactsInContact = FAST.ON
	ai.IsLost, ai.OpenFront = IsLost, OpenFront
end
