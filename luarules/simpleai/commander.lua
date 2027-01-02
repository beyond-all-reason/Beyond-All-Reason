-- commander.lua ---------------------------------------------------------------
-- How commanders stay alive: their home, retreats, steps aside, the d-gun and the cloak.

---@param ai SimpleAIContext
return function(ai)
	local COMMANDER_CARE = {
		-- Below its retreat health, in percent, a commander stays out of danger until it reaches the resume health.
		RETREAT_HEALTH = 50,
		CAREFUL_RETREAT_HEALTH = 75,
		RESUME_HEALTH = 85,
		HOME_RANGE = 1500,
		-- The base at the start stands while the team has a building within this range.
		START_BASE_RANGE = 1000,

		DGUN_BY_WEAPON = true, -- with the range that the type has, else with the next one
		DGUN_RANGE = 250,
		DGUN_FOLLOW_UP = 50, -- beyond it, for a target that got away after the order
		-- The d-gun cannot fire under water, where its order would block the commander's queue.
		DGUN_MIN_HEIGHT = -30,
		-- Its shot passes over targets that are deeper. Large raptors that float count as such, too.
		DGUN_TARGET_MIN_HEIGHT = -20,

		THREAT_RANGE = 1000,
		REFUGE_DRAWS = 30,
		-- Distance that a refuge keeps from the weapon range of the threat.
		REFUGE_MARGIN = 200,
		LOST_THREAT = 1000, -- by which the known enemies are stronger than the units at home in a lost base
		UNKNOWN_RANGE = 400, -- of a radar dot without a type
		ARMY_RANGE = 500, -- within which it is with the army
		STEP_AWAY = 500,
		REACT_FRAMES = 150,

		DODGE_FRAMES = 300,
		DODGE_DISTANCE = 120,
		DODGE_MAX_HEIGHT_CHANGE = 60,
	}
	-- A cloak costs about 100 energy per second, and 1,000 while walking.
	local CLOAK = {
		RANGE = 1000, -- of a known enemy, 0 = never
		ENERGY = 1000, -- besides what the d-gun needs
		WALK_ENERGY = 5000,
		KEEP = 0.5, -- share of these two above which it stays cloaked, so that it does not flicker
	}

	local mapsizeX = Game.mapSizeX --[[@as number]]
	local mapsizeZ = Game.mapSizeZ --[[@as number]]
	local random = math.random
	local max = math.max
	local CMD_STOP = CMD.STOP
	local CMD_MOVE = CMD.MOVE
	local CMD_DGUN = CMD.DGUN
	local CMD_INSERT = CMD.INSERT
	local CMD_WANT_CLOAK = GameCMD.WANT_CLOAK
	local OPT_ALT = CMD.OPT_ALT
	local OPT_SHIFT = CMD.OPT_SHIFT
	local math_abs = math.abs
	local math_clamp = math.clamp
	local math_huge = math.huge
	local math_sqrt = math.sqrt
	local distance2d = math.distance2d
	local deathmode = Spring.GetModOptions().deathmode

	local spGiveOrderToUnit = Spring.GiveOrderToUnit
	local spGetUnitNearestEnemy = Spring.GetUnitNearestEnemy
	local spGetUnitsInCylinder = Spring.GetUnitsInCylinder
	local spGetGroundHeight = Spring.GetGroundHeight
	local spGetUnitDefID = Spring.GetUnitDefID
	local spGetUnitTeam = Spring.GetUnitTeam
	local spGetUnitPosition = Spring.GetUnitPosition
	local spGetUnitHealth = Spring.GetUnitHealth
	local spGetUnitAllyTeam = Spring.GetUnitAllyTeam
	local spGetUnitLastAttacker = Spring.GetUnitLastAttacker
	local spGetUnitCurrentCommand = Spring.GetUnitCurrentCommand
	local spIsUnitInLos = Spring.IsUnitInLos
	local spGetTeamResources = Spring.GetTeamResources
	local spGetTeamUnits = Spring.GetTeamUnits
	local spGetUnitRulesParam = Spring.GetUnitRulesParam

	local BUILDER_SIGHT_RANGE, seesAll, allyTeamOf = ai.BUILDER_SIGHT_RANGE, ai.seesAll, ai.allyTeamOf
	local aiCommanders, commanderHome, commanderStart = ai.aiCommanders, ai.commanderHome, ai.commanderStart
	local commanderRetreats, interruptedBuild = ai.commanderRetreats, ai.interruptedBuild
	local lastHealth, nextMove = ai.lastHealth, ai.nextMove
	local dgunFrom, nextShot, hitUntil, lostFrom = ai.dgunFrom, ai.nextShot, ai.hitUntil, ai.lostFrom
	local Look, Seen, ThreatAt, levelOf, armies = ai.Look, ai.Seen, ai.ThreatAt, ai.levelOf, ai.armies
	local IsReachable = ai.IsReachable
	local SimpleManualFireDefs, isBuilding, canFly = ai.SimpleManualFireDefs, ai.isBuilding, ai.canFly
	local dgunImmune, maxWeaponRange = ai.dgunImmune, ai.maxWeaponRange
	local GiveOrderAt, NoticeAircraft, AnswerAirAttack = ai.GiveOrderAt, ai.NoticeAircraft, ai.AnswerAirAttack

	-- The loss of the commander can end the game for the team.
	local function IsCareful(teamID)
		return deathmode == "own_com"
			or ((deathmode == "com" or deathmode == "dominion") and ai.allyCommanders[allyTeamOf[teamID]] == 1)
	end

	local function IsNearHome(home, x, z)
		local dx, dz = x - home.x, z - home.z
		return dx * dx + dz * dz <= COMMANDER_CARE.HOME_RANGE * COMMANDER_CARE.HOME_RANGE
	end

	local function MoveTo(unitID, place, options)
		GiveOrderAt(unitID, CMD_MOVE, place.x, spGetGroundHeight(place.x, place.z), place.z, nil, options)
	end

	local function MoveHome(unitID, teamID, options)
		MoveTo(unitID, commanderHome[teamID], options)
	end

	-- Only while it retreats from enemies nearby and the energy for its d-gun stays. A commander that was cloaked by someone
	-- else before is uncovered as well.
	function ai.CloakCommander(unitID, teamID)
		local isCloaked, wantsCloak = spGetUnitRulesParam(unitID, "wantcloak") == 1, false
		if commanderRetreats[unitID] then
			local isWalking = spGetUnitCurrentCommand(unitID) == CMD_MOVE
			local spare = (isWalking and CLOAK.WALK_ENERGY or CLOAK.ENERGY) * (isCloaked and CLOAK.KEEP or 1)
			local energy = spGetTeamResources(teamID, "energy") --[[@as number]]
			wantsCloak = energy >= ai.DgunEnergy(teamID) + spare
				and spGetUnitNearestEnemy(unitID, CLOAK.RANGE, not seesAll[teamID]) ~= nil
		end
		if wantsCloak ~= isCloaked then
			spGiveOrderToUnit(unitID, CMD_WANT_CLOAK, wantsCloak and 1 or 0, 0)
		end
	end

	-- The frame in which a team answers what happens now.
	local function AnswerFrame(teamID)
		return ai.slotFrame + levelOf[teamID].react * random(70, 130) / 100
	end

	-- Commanders have different ones.
	---@return number
	local function DgunRange(unitID)
		local commanderDefID = spGetUnitDefID(unitID) --[[@as integer]]
		local manualFire = COMMANDER_CARE.DGUN_BY_WEAPON and SimpleManualFireDefs[commanderDefID]
		return manualFire and manualFire[1] or COMMANDER_CARE.DGUN_RANGE
	end

	-- For Look, like the next one. nil = the team does not see the enemy, or it is a radar dot without a type.
	local function IsDgunTarget(unitID, enemy, range)
		local enemyDefID = spGetUnitDefID(enemy)
		if not enemyDefID then
			return nil
		end
		local x, y, z = spGetUnitPosition(unitID)
		local enemyX, enemyY, enemyZ = spGetUnitPosition(enemy)
		---@cast x number
		---@cast enemyX number
		local dx, dz = enemyX - x, enemyZ - z
		return not dgunImmune[enemyDefID]
			and y >= COMMANDER_CARE.DGUN_MIN_HEIGHT
			and enemyY >= COMMANDER_CARE.DGUN_TARGET_MIN_HEIGHT
			and dx * dx + dz * dz <= range * range
	end

	local function DgunTargets(unitID)
		local x, _, z = spGetUnitPosition(unitID)
		---@cast x number
		local allyTeamID, range = spGetUnitAllyTeam(unitID), DgunRange(unitID)
		local units = spGetUnitsInCylinder(x, z, range + COMMANDER_CARE.DGUN_FOLLOW_UP) -- it measures from other points
		local targets = {} ---@type integer[]
		for i = 1, #units do
			local isEnemy = spGetUnitAllyTeam(units[i]) ~= allyTeamID
			if isEnemy and IsDgunTarget(unitID, units[i], range) then
				targets[#targets + 1] = units[i]
			end
		end
		return targets
	end

	-- Has it an order for a shot, and may that go on? The engine pursues the target for as long as it is on radar.
	local function DgunOrder(unitID, teamID)
		local cmdID, _, _, enemy = spGetUnitCurrentCommand(unitID)
		local isShooting = cmdID == CMD_DGUN
		local range = isShooting and DgunRange(unitID) + COMMANDER_CARE.DGUN_FOLLOW_UP
		return isShooting, range and Look(teamID, IsDgunTarget, unitID, enemy, range)
	end

	local function ResumeBuild(unitID)
		local build = interruptedBuild[unitID]
		if build then
			GiveOrderAt(unitID, build[1], build[2], build[3], build[4], build[5], OPT_SHIFT)
		end
	end

	-- One shot at a time, as each has to be paid for.
	local function DgunEnemy(unitID, unitTeam, nearestEnemy)
		if not commanderRetreats[unitID] then
			-- A step aside or a wreck on the site can be in front of the build order.
			for i = 1, 2 do
				local cmdID, _, _, buildX, buildY, buildZ, facing = spGetUnitCurrentCommand(unitID, i)
				if cmdID and cmdID < 0 then
					interruptedBuild[unitID] = { cmdID, buildX, buildY, buildZ, facing }
					break
				end
			end
		end
		spGiveOrderToUnit(unitID, CMD_DGUN, nearestEnemy, 0)
		if commanderRetreats[unitID] then
			MoveHome(unitID, unitTeam, OPT_SHIFT)
			return
		end
		local x, y, z = spGetUnitPosition(unitID)
		GiveOrderAt(unitID, CMD_MOVE, x, y, z, nil, OPT_SHIFT)
		ResumeBuild(unitID)
	end

	-- Out of the threat's reach, and the way from x, z does not lead towards it.
	local function IsRefuge(place, x, z, threatX, threatZ, threatDefID)
		local safeDist = (maxWeaponRange[threatDefID] or COMMANDER_CARE.UNKNOWN_RANGE) + COMMANDER_CARE.REFUGE_MARGIN
		local threatDx, threatDz = place.x - threatX, place.z - threatZ
		return threatDx * threatDx + threatDz * threatDz > safeDist * safeDist
			and (place.x - x) * (threatX - x) + (place.z - z) * (threatZ - z) <= 0
	end

	-- The enemies known there are far stronger than the units that the team has at home.
	local function IsLost(teamID, x, z)
		local army = armies[teamID]
		return army and ThreatAt(teamID, x, z) > army.home.threat + COMMANDER_CARE.LOST_THREAT
	end

	-- Where the fewest enemies are known, the nearest of several: the team's home or a building nearby, else a step away.
	-- Out of a lost base any building that it can walk to will do, or the base of an ally, but nil when all are as bad.
	local function FindRefuge(x, z, teamID, threatX, threatZ, threatDefID, isLost)
		local places = { commanderHome[teamID] }
		local position = { x = x, z = z }
		local units = spGetTeamUnits(teamID)
		---@cast units integer[]
		for _ = 1, COMMANDER_CARE.REFUGE_DRAWS do
			local unitID = units[random(1, #units)] --[[@as integer]]
			if isBuilding[spGetUnitDefID(unitID)] then
				local placeX, _, placeZ = spGetUnitPosition(unitID)
				---@cast placeX number
				---@cast placeZ number
				-- Within this range of its home the commander also works when it cannot reach it.
				if IsNearHome(position, placeX, placeZ) or (isLost and IsReachable("land", x, z, placeX, placeZ)) then
					places[#places + 1] = { x = placeX, z = placeZ }
				end
			end
		end
		for _, allyID in ipairs(isLost and Spring.GetTeamList(allyTeamOf[teamID]) or {}) do
			local base = allyID ~= teamID and not select(3, Spring.GetTeamInfo(allyID, false)) and ai.BaseOf(allyID)
			if base and IsReachable("land", x, z, base.x, base.z) then
				places[#places + 1] = base
			end
		end

		local refuge ---@type { x: number, z: number }?
		local refugeDistSq = math_huge
		local least = isLost and ThreatAt(teamID, x, z) / 2 or math_huge ---@type number
		for i = 1, #places do
			local place = places[i]
			local dx, dz = place.x - x, place.z - z
			local distSq, threat = dx * dx + dz * dz, ThreatAt(teamID, place.x, place.z)
			local isBetter = threat < least or (threat == least and distSq < refugeDistSq)
			if isBetter and (not threatX or IsRefuge(place, x, z, threatX, threatZ, threatDefID)) then
				refuge, refugeDistSq, least = place, distSq, threat
			end
		end
		if refuge or isLost then
			return refuge
		end

		local toThreatX, toThreatZ = threatX - x, threatZ - z
		local scale = COMMANDER_CARE.STEP_AWAY / max(math_sqrt(toThreatX * toThreatX + toThreatZ * toThreatZ), 1)
		return {
			x = math_clamp(x - toThreatX * scale, 0, mapsizeX - 1),
			z = math_clamp(z - toThreatZ * scale, 0, mapsizeZ - 1),
		}
	end

	-- Away from the attacker or the nearest enemy. Returns true when the commander was sent somewhere.
	local function RetreatCommander(unitID, teamID, threatX, threatZ, threatDefID, isLost)
		nextMove[unitID] = ai.slotFrame + COMMANDER_CARE.REACT_FRAMES
		local x, _, z = spGetUnitPosition(unitID)
		local enemy = not threatX and spGetUnitNearestEnemy(unitID, COMMANDER_CARE.THREAT_RANGE, true)
		if enemy then
			threatX, _, threatZ, threatDefID = Seen(teamID, enemy)
		end
		local place = commanderHome[teamID]
		if isLost or (threatX and not canFly[threatDefID]) then
			local refuge = FindRefuge(x, z, teamID, threatX, threatZ, threatDefID, isLost)
			if not refuge then
				return false
			end
			place = refuge
			if isLost or commanderRetreats[unitID] then -- an unhurt one returns to its work
				commanderHome[teamID] = place
			end
		elseif IsNearHome(place, x, z) then
			return false
		end
		MoveTo(unitID, place, 0)
		return true
	end

	-- For Look: the place and type of an armed target whose delay is over, of the nearest enemy if it is one.
	local function DueTarget(targets, from, nearestEnemy)
		local x, z, enemyDefID, _
		for i = 1, #targets do
			local targetDefID = spGetUnitDefID(targets[i])
			if from[targets[i]] <= ai.slotFrame and maxWeaponRange[targetDefID] > 0 and not canFly[targetDefID] then
				x, _, z = spGetUnitPosition(targets[i])
				enemyDefID = targetDefID
				if targets[i] == nearestEnemy then
					break
				end
			end
		end
		return x, z, enemyDefID
	end

	-- Its attacker is unknown, or it can shoot from where the d-gun does not reach.
	local function IsOutranged(unitID, attackerX, attackerZ, attackerDefID)
		if not attackerX then
			return true
		end
		local x, _, z = spGetUnitPosition(unitID)
		---@cast x number
		local range = DgunRange(unitID)
		return not canFly[attackerDefID]
			and (maxWeaponRange[attackerDefID] or COMMANDER_CARE.UNKNOWN_RANGE) > range
			and distance2d(x, z, attackerX, attackerZ) > range
	end

	-- To where the army gathers, when that is stronger than the enemies known there. Returns true when it was sent.
	local function JoinArmy(unitID, teamID, attackerX, attackerZ, attackerDefID)
		local army = armies[teamID]
		local rally = army and army.rally
		if not rally or army.home.threat <= ThreatAt(teamID, rally.x, rally.z) then
			return false
		end
		local x, _, z = spGetUnitPosition(unitID)
		---@cast x number
		if
			distance2d(x, z, rally.x, rally.z) <= COMMANDER_CARE.ARMY_RANGE
			or (attackerX and not IsRefuge(rally, x, z, attackerX, attackerZ, attackerDefID))
		then
			return false
		end
		nextMove[unitID] = ai.slotFrame + COMMANDER_CARE.REACT_FRAMES
		MoveTo(unitID, rally, 0)
		return true
	end

	-- A step aside, out of the blast of the next shell; the commander's queue continues after it.
	local insertParams = { 0, CMD_MOVE, 0, 0, 0, 0 } ---@type number[]
	local function DodgeAttacker(unitID, attackerX, attackerZ, attackerDefID)
		if not attackerX or canFly[attackerDefID] then
			return
		end
		local x, y, z = spGetUnitPosition(unitID)
		---@cast x number
		local dx, dz = attackerX - x, attackerZ - z
		local step = random(0, 1) == 0 and COMMANDER_CARE.DODGE_DISTANCE or -COMMANDER_CARE.DODGE_DISTANCE
		local scale = step / max(math_sqrt(dx * dx + dz * dz), 1)
		local goalX = math_clamp(x - dz * scale, 0, mapsizeX - 1)
		local goalZ = math_clamp(z + dx * scale, 0, mapsizeZ - 1)
		local goalY = spGetGroundHeight(goalX, goalZ)
		if math_abs(goalY - y) <= COMMANDER_CARE.DODGE_MAX_HEIGHT_CHANGE then
			insertParams[4], insertParams[5], insertParams[6] = goalX, goalY, goalZ
			spGiveOrderToUnit(unitID, CMD_INSERT, insertParams, OPT_ALT)
		end
	end

	-- An own building still stands at the start, no armed enemy is seen there and the last attacker is no turret. For Look.
	local function IsStartSafe(teamID, attackerDefID)
		-- The home belongs to all commanders of the team, so it stays where another one of them retreats to.
		for otherID in pairs(commanderRetreats) do
			if aiCommanders[otherID] == teamID then
				return false
			end
		end
		if isBuilding[attackerDefID] then
			return false
		end
		local start = commanderStart[teamID]
		local allyTeamID = allyTeamOf[teamID]
		local units = spGetUnitsInCylinder(start.x, start.z, COMMANDER_CARE.START_BASE_RANGE)
		local stands = false ---@type boolean
		for i = 1, #units do
			local otherDefID = spGetUnitDefID(units[i])
			if spGetUnitTeam(units[i]) == teamID then
				if isBuilding[otherDefID] then
					stands = true
				end
			elseif
				spGetUnitAllyTeam(units[i]) ~= allyTeamID
				and spIsUnitInLos(units[i], allyTeamID)
				and maxWeaponRange[otherDefID] > 0
				and not canFly[otherDefID]
			then
				return false
			end
		end
		return stands
	end

	-- The only place that gives a commander defence orders, in every slot, whatever team's it is.
	function ai.CareForCommander(unitID, teamID)
		local health, maxHealth = spGetUnitHealth(unitID)
		---@cast health number
		local healthPercentage = health / maxHealth * 100
		local lostHealth = health < (lastHealth[unitID] or 0)
		lastHealth[unitID] = health
		local attackerX, attackerZ, attackerDefID, _
		local attacker = Look(teamID, spGetUnitLastAttacker, unitID)
		if attacker then
			attackerX, _, attackerZ, attackerDefID = Seen(teamID, attacker)
		end

		local retreatHealth = IsCareful(teamID) and COMMANDER_CARE.CAREFUL_RETREAT_HEALTH
			or COMMANDER_CARE.RETREAT_HEALTH
		if healthPercentage >= COMMANDER_CARE.RESUME_HEALTH then
			commanderRetreats[unitID] = nil
			local start = commanderStart[teamID]
			if
				commanderHome[teamID] ~= start
				and not IsLost(teamID, start.x, start.z)
				and Look(teamID, IsStartSafe, teamID, attackerDefID)
			then
				commanderHome[teamID] = start
			end
		elseif not commanderRetreats[unitID] and healthPercentage < retreatHealth then
			commanderRetreats[unitID] = true
			nextMove[unitID] = nil
			interruptedBuild[unitID] = nil
			hitUntil[unitID] = not lostHealth and hitUntil[unitID] or nil -- the hit that makes it retreat has a whole delay
		end

		if lostHealth then
			hitUntil[unitID] = hitUntil[unitID] or AnswerFrame(teamID)
			if canFly[attackerDefID] then
				AnswerAirAttack(teamID, 0)
			end
		end
		local answersHit = ai.slotFrame >= (hitUntil[unitID] or math_huge)
		if answersHit then
			hitUntil[unitID] = nil
		end

		local nearestEnemy = spGetUnitNearestEnemy(unitID, BUILDER_SIGHT_RANGE, true)
		NoticeAircraft(teamID, nearestEnemy)
		-- Each enemy has a delay of its own, which starts again when it leaves the range and returns.
		local targets = nearestEnemy and Look(teamID, DgunTargets, unitID) or {}
		local before, from = dgunFrom[unitID] or {}, {} ---@type table<integer, number>, table<integer, number>
		for i = 1, #targets do
			from[targets[i]] = before[targets[i]] or AnswerFrame(teamID)
		end
		dgunFrom[unitID] = from
		local manualFire = SimpleManualFireDefs[spGetUnitDefID(unitID)]
		local canPay = not manualFire or spGetTeamResources(teamID, "energy") >= manualFire[6]
		-- Without the energy for its shot the order would never end.
		local shootFrom = canPay and nearestEnemy and from[nearestEnemy]
		if shootFrom and ai.slotFrame >= max(shootFrom, nextShot[unitID] or 0) then
			nextShot[unitID] = ai.slotFrame + 2 * levelOf[teamID].react
			DgunEnemy(unitID, teamID, nearestEnemy)
			return
		end
		local isShooting, mayGoOn = DgunOrder(unitID, teamID)
		if shootFrom and isShooting and mayGoOn then
			return -- another order would replace the shot
		end

		local moveFrame = nextMove[unitID]
		local commanderX, _, commanderZ = spGetUnitPosition(unitID)
		lostFrom[unitID] = IsLost(teamID, commanderX, commanderZ) and (lostFrom[unitID] or AnswerFrame(teamID)) or nil
		if ai.slotFrame >= max(lostFrom[unitID] or math_huge, moveFrame or 0) then
			if RetreatCommander(unitID, teamID, attackerX, attackerZ, attackerDefID, true) then
				return
			end
		end
		local reacts = answersHit and ai.slotFrame >= (moveFrame or 0)
		local leaves = false -- also when it is not hurt
		if not canPay and targets[1] and spGetUnitCurrentCommand(unitID) ~= CMD_MOVE then
			local x, z, enemyDefID = Look(teamID, DueTarget, targets, from, nearestEnemy)
			if x then
				leaves, attackerX, attackerZ, attackerDefID = true, x, z, enemyDefID
			end
		end
		if not leaves and reacts and IsOutranged(unitID, attackerX, attackerZ, attackerDefID) then
			if JoinArmy(unitID, teamID, attackerX, attackerZ, attackerDefID) then
				return
			end
			leaves = attackerX ~= nil
		end
		if leaves or (commanderRetreats[unitID] and (moveFrame or not hitUntil[unitID])) then
			local isSent = (leaves or reacts or not moveFrame)
				and RetreatCommander(unitID, teamID, (leaves or answersHit) and attackerX, attackerZ, attackerDefID)
			if not isSent and isShooting then
				MoveHome(unitID, teamID, 0)
			end
		elseif isShooting and not (canPay and mayGoOn) then
			spGiveOrderToUnit(unitID, CMD_STOP, 0, 0)
			ResumeBuild(unitID)
		elseif reacts and spGetUnitCurrentCommand(unitID) ~= CMD_MOVE then
			nextMove[unitID] = ai.slotFrame + COMMANDER_CARE.DODGE_FRAMES
			if random(1, 2) == 1 then
				DodgeAttacker(unitID, attackerX, attackerZ, attackerDefID)
			end
		end
	end

	ai.IsCareful = IsCareful
	ai.IsNearHome = IsNearHome
	ai.MoveHome = MoveHome
end
