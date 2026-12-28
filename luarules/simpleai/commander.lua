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

		DGUN_RANGE = 250,
		DGUN_FOLLOW_UP_RANGE = 300,
		-- The d-gun cannot fire under water, where its order would block the commander's queue.
		DGUN_MIN_HEIGHT = -30,
		-- Its shot passes over targets that are deeper. Large raptors that float count as such, too.
		DGUN_TARGET_MIN_HEIGHT = -20,

		THREAT_RANGE = 1000,
		REFUGE_DRAWS = 30,
		-- Distance that a refuge keeps from the weapon range of the threat.
		REFUGE_MARGIN = 200,
		STEP_AWAY = 500,
		REACT_FRAMES = 150,

		DODGE_FRAMES = 300,
		DODGE_DISTANCE = 120,
		DODGE_MAX_HEIGHT_CHANGE = 60,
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
	local spSetTeamResource = Spring.SetTeamResource

	local BUILDER_SIGHT_RANGE, cheatsOf, allyTeamOf = ai.BUILDER_SIGHT_RANGE, ai.cheatsOf, ai.allyTeamOf
	local aiCommanders, commanderHome, commanderStart = ai.aiCommanders, ai.commanderHome, ai.commanderStart
	local commanderRetreats, interruptedBuild = ai.commanderRetreats, ai.interruptedBuild
	local lastHealth, nextMove = ai.lastHealth, ai.nextMove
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

	local function MoveHome(unitID, teamID, options)
		local home = commanderHome[teamID]
		GiveOrderAt(unitID, CMD_MOVE, home.x, spGetGroundHeight(home.x, home.z), home.z, nil, options)
	end

	function ai.CloakCommander(unitID, unitTeam)
		local ecurrent = spGetTeamResources(unitTeam, "energy")
		local nearestEnemyCloak = spGetUnitNearestEnemy(unitID, 2000, false)
		spGiveOrderToUnit(unitID, CMD_WANT_CLOAK, nearestEnemyCloak and ecurrent > 1000 and 1 or 0, 0)
	end

	local function IsInDgunReach(unitID, enemy, range)
		local x, y, z = spGetUnitPosition(unitID)
		local enemyX, enemyY, enemyZ = spGetUnitPosition(enemy)
		---@cast x number
		---@cast enemyX number
		local dx, dz = enemyX - x, enemyZ - z
		return y >= COMMANDER_CARE.DGUN_MIN_HEIGHT
			and enemyY >= COMMANDER_CARE.DGUN_TARGET_MIN_HEIGHT
			and dx * dx + dz * dz <= range * range
	end

	-- The engine pursues the target of an attack order for as long as it is on radar.
	local function PursuesDgunTarget(unitID)
		local cmdID, _, _, enemy = spGetUnitCurrentCommand(unitID)
		---@cast enemy integer
		return cmdID == CMD_DGUN
			and spGetUnitDefID(enemy) ~= nil
			and not IsInDgunReach(unitID, enemy, COMMANDER_CARE.DGUN_FOLLOW_UP_RANGE)
	end

	local function ResumeBuild(unitID)
		local build = interruptedBuild[unitID]
		if build then
			GiveOrderAt(unitID, build[1], build[2], build[3], build[4], build[5], OPT_SHIFT)
		end
	end

	local function DgunEnemy(unitID, unitTeam, nearestEnemy)
		local ecurrent, estorage = spGetTeamResources(unitTeam, "energy")
		local shootsForFree = cheatsOf[unitTeam].dgunEnergy
		if ecurrent < estorage * 0.9 and shootsForFree then
			spSetTeamResource(unitTeam, "e", estorage * 0.9)
		end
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
		-- A team that has to pay for each shot gets one at a time.
		local nearestEnemies = shootsForFree and spGetUnitsInCylinder(x, z, COMMANDER_CARE.DGUN_FOLLOW_UP_RANGE) or {}
		local nearestEnemyTeam = spGetUnitTeam(nearestEnemy)
		for i = 1, #nearestEnemies do
			local enemy = nearestEnemies[i]
			local isOfTeam = enemy ~= nearestEnemy and spGetUnitTeam(enemy) == nearestEnemyTeam
			if
				isOfTeam
				and not dgunImmune[spGetUnitDefID(enemy)]
				and IsInDgunReach(unitID, enemy, COMMANDER_CARE.DGUN_FOLLOW_UP_RANGE)
			then
				spGiveOrderToUnit(unitID, CMD_DGUN, enemy, OPT_SHIFT)
			end
		end
		GiveOrderAt(unitID, CMD_MOVE, x, y, z, nil, OPT_SHIFT)
		ResumeBuild(unitID)
	end

	-- The nearest place out of the threat's reach and not towards it: the team's home, a building nearby or a step away.
	local function FindRefuge(x, z, teamID, threat)
		local places = { commanderHome[teamID] }
		local position = { x = x, z = z }
		local units = spGetTeamUnits(teamID)
		---@cast units integer[]
		for _ = 1, COMMANDER_CARE.REFUGE_DRAWS do
			local unitID = units[random(1, #units)] --[[@as integer]]
			if isBuilding[spGetUnitDefID(unitID)] then
				local placeX, _, placeZ = spGetUnitPosition(unitID)
				-- Within this range of its home the commander also works when it cannot reach it.
				if IsNearHome(position, placeX, placeZ) then
					places[#places + 1] = { x = placeX, z = placeZ }
				end
			end
		end

		local threatX, _, threatZ = spGetUnitPosition(threat)
		---@cast threatX number
		local toThreatX, toThreatZ = threatX - x, threatZ - z
		local safeDist = maxWeaponRange[spGetUnitDefID(threat)] + COMMANDER_CARE.REFUGE_MARGIN
		local refuge ---@type { x: number, z: number }?
		local refugeDistSq = math_huge
		for i = 1, #places do
			local place = places[i]
			local dx, dz = place.x - x, place.z - z
			local threatDx, threatDz = place.x - threatX, place.z - threatZ
			local distSq = dx * dx + dz * dz
			local isSafe = threatDx * threatDx + threatDz * threatDz > safeDist * safeDist
			if isSafe and distSq < refugeDistSq and dx * toThreatX + dz * toThreatZ <= 0 then
				refuge, refugeDistSq = place, distSq
			end
		end
		if refuge then
			return refuge
		end

		local scale = COMMANDER_CARE.STEP_AWAY / max(math_sqrt(toThreatX * toThreatX + toThreatZ * toThreatZ), 1)
		return {
			x = math_clamp(x - toThreatX * scale, 0, mapsizeX - 1),
			z = math_clamp(z - toThreatZ * scale, 0, mapsizeZ - 1),
		}
	end

	-- Returns true when the commander was sent somewhere.
	local function RetreatCommander(unitID, teamID, attacker)
		nextMove[unitID] = ai.slotFrame + COMMANDER_CARE.REACT_FRAMES
		local x, _, z = spGetUnitPosition(unitID)
		local threat = attacker or spGetUnitNearestEnemy(unitID, COMMANDER_CARE.THREAT_RANGE, true)
		if threat and not canFly[spGetUnitDefID(threat)] then
			commanderHome[teamID] = FindRefuge(x, z, teamID, threat)
		elseif IsNearHome(commanderHome[teamID], x, z) then
			return false
		end
		MoveHome(unitID, teamID, 0)
		return true
	end

	-- A step aside, out of the blast of the next shell; the commander's queue continues after it.
	local insertParams = { 0, CMD_MOVE, 0, 0, 0, 0 } ---@type number[]
	local function DodgeAttacker(unitID, attacker)
		if not attacker or canFly[spGetUnitDefID(attacker)] then
			return
		end
		local x, y, z = spGetUnitPosition(unitID)
		local attackerX, _, attackerZ = spGetUnitPosition(attacker)
		---@cast x number
		---@cast attackerX number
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

	-- An own building still stands at the start, no armed enemy is seen there and the last attacker is no turret.
	local function IsStartSafe(unitID, teamID)
		-- The home belongs to all commanders of the team, so it stays where another one of them retreats to.
		for otherID in pairs(commanderRetreats) do
			if aiCommanders[otherID] == teamID then
				return false
			end
		end
		local attacker = spGetUnitLastAttacker(unitID)
		if attacker and isBuilding[spGetUnitDefID(attacker)] then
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
				and maxWeaponRange[otherDefID] > 0
				and not canFly[otherDefID]
				and spIsUnitInLos(units[i], allyTeamID)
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

		local retreatHealth = IsCareful(teamID) and COMMANDER_CARE.CAREFUL_RETREAT_HEALTH
			or COMMANDER_CARE.RETREAT_HEALTH
		if healthPercentage >= COMMANDER_CARE.RESUME_HEALTH then
			commanderRetreats[unitID] = nil
			if commanderHome[teamID] ~= commanderStart[teamID] and IsStartSafe(unitID, teamID) then
				commanderHome[teamID] = commanderStart[teamID]
			end
		elseif not commanderRetreats[unitID] and healthPercentage < retreatHealth then
			commanderRetreats[unitID] = true
			nextMove[unitID] = nil
			interruptedBuild[unitID] = nil
		end

		local attacker = lostHealth and spGetUnitLastAttacker(unitID)
		if attacker and canFly[spGetUnitDefID(attacker)] then
			AnswerAirAttack(teamID, 0)
		end

		local nearestEnemy = spGetUnitNearestEnemy(unitID, BUILDER_SIGHT_RANGE, true)
		NoticeAircraft(teamID, nearestEnemy)
		local isTarget = nearestEnemy and not dgunImmune[spGetUnitDefID(nearestEnemy)]
		local manualFire = not cheatsOf[teamID].dgunEnergy and SimpleManualFireDefs[spGetUnitDefID(unitID)]
		-- Without the energy for its shot the order would never end.
		local canShoot = not manualFire or spGetTeamResources(teamID, "energy") >= manualFire[6]
		if canShoot and isTarget and IsInDgunReach(unitID, nearestEnemy, COMMANDER_CARE.DGUN_RANGE) then
			DgunEnemy(unitID, teamID, nearestEnemy)
			return
		end

		local moveFrame = nextMove[unitID]
		local reacts = lostHealth and ai.slotFrame >= (moveFrame or 0)
		if commanderRetreats[unitID] then
			local isSent = (reacts or not moveFrame) and RetreatCommander(unitID, teamID, attacker)
			if not isSent and spGetUnitCurrentCommand(unitID) == CMD_DGUN then
				MoveHome(unitID, teamID, 0)
			end
		elseif PursuesDgunTarget(unitID) or (not canShoot and spGetUnitCurrentCommand(unitID) == CMD_DGUN) then
			spGiveOrderToUnit(unitID, CMD_STOP, 0, 0)
			ResumeBuild(unitID)
		elseif reacts and spGetUnitCurrentCommand(unitID) ~= CMD_MOVE then
			nextMove[unitID] = ai.slotFrame + COMMANDER_CARE.DODGE_FRAMES
			if random(1, 2) == 1 then
				DodgeAttacker(unitID, attacker)
			end
		end
	end

	ai.IsCareful = IsCareful
	ai.IsNearHome = IsNearHome
	ai.MoveHome = MoveHome
end
