-- army.lua --------------------------------------------------------------------
-- Where army units go, manually fired weapons, and how many anti-air turrets a team wants for the aircraft it met.

---@param ai SimpleAIContext
return function(ai)
	local random = math.random
	local min = math.min
	local max = math.max
	local CMD_MANUALFIRE = CMD.MANUALFIRE
	local CMD_ATTACK = CMD.ATTACK
	local math_ceil = math.ceil

	local spGetUnitNearestEnemy = Spring.GetUnitNearestEnemy
	local spGetUnitsInCylinder = Spring.GetUnitsInCylinder
	local spGetGroundHeight = Spring.GetGroundHeight
	local spGetUnitDefID = Spring.GetUnitDefID
	local spGetUnitPosition = Spring.GetUnitPosition
	local spGetUnitCommandCount = Spring.GetUnitCommandCount
	local spGetUnitAllyTeam = Spring.GetUnitAllyTeam
	local spIsUnitInLos = Spring.IsUnitInLos
	local spGetAllUnits = Spring.GetAllUnits
	local spGetUnitStockpile = Spring.GetUnitStockpile

	local ANTI_AIR, allyTeamOf, isDefenderAI = ai.ANTI_AIR, ai.allyTeamOf, ai.isDefenderAI
	local antiAirCount, antiAirWanted = ai.antiAirCount, ai.antiAirWanted
	local isBuilding, isCommander, canFly = ai.isBuilding, ai.isCommander, ai.canFly
	local isSupport, isArmyBuilder = ai.isSupport, ai.isArmyBuilder
	local RandomOwnBuilding, FightTowards, GiveOrderAt = ai.RandomOwnBuilding, ai.FightTowards, ai.GiveOrderAt

	-- The type of an enemy that is only on radar is not known.
	function ai.NoticeAircraft(teamID, enemy)
		if enemy and canFly[spGetUnitDefID(enemy)] and spIsUnitInLos(enemy, allyTeamOf[teamID]) then
			antiAirWanted[teamID] = max(antiAirWanted[teamID], ANTI_AIR.SEEN)
		end
	end

	function ai.AnswerAirAttack(teamID, lostTurrets)
		local wanted = min(antiAirCount[teamID] + lostTurrets + 1, ANTI_AIR.MAX)
		antiAirWanted[teamID] = max(antiAirWanted[teamID], wanted)
	end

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

	function ai.FireManualWeapon(unitID, manualFire)
		local range, reload, canManualFire, stockpiles = manualFire[1], manualFire[2], manualFire[3], manualFire[4]
		local blastRadius = manualFire[5]
		if stockpiles and spGetUnitStockpile(unitID) <= 0 then
			return
		end
		if random(0, math_ceil(reload / (ai.SimpleAITeamIDsCount * 2))) ~= 0 then
			return
		end
		local nearestEnemy = spGetUnitNearestEnemy(unitID, range, true, true, false)
		if nearestEnemy then
			local enemyX, _, enemyZ = spGetUnitPosition(nearestEnemy)
			if stockpiles then
				if IsOwnBaseWithin(unitID, enemyX, enemyZ, blastRadius) then
					return
				end
			elseif canFly[spGetUnitDefID(nearestEnemy)] then
				return -- the shot goes to the ground below it and would replace the unit's queue
			end
			local cmdID = canManualFire and CMD_MANUALFIRE or CMD_ATTACK
			GiveOrderAt(unitID, cmdID, enemyX, spGetGroundHeight(enemyX, enemyZ), enemyZ, 0)
		end
	end

	function ai.SendArmyUnit(unitID, unitDefID, unitTeam)
		if isDefenderAI[unitTeam] then
			local slotAllUnits = ai.slotAllUnits or spGetAllUnits()
			ai.slotAllUnits = slotAllUnits
			local allyTeamID = spGetUnitAllyTeam(unitID)
			for _ = 1, 10 do
				local targetUnit = slotAllUnits[random(1, #slotAllUnits)]
				if spGetUnitAllyTeam(targetUnit) == allyTeamID then
					FightTowards(unitID, unitDefID, targetUnit)
					return
				end
			end
		elseif isSupport[unitDefID] then
			local targetUnit = RandomOwnBuilding(10)
			if targetUnit then
				FightTowards(unitID, unitDefID, targetUnit)
			end
		else
			local targetUnit = spGetUnitNearestEnemy(unitID, 2000, false)
				or (ai.slotAttacksFar and spGetUnitNearestEnemy(unitID, 999999, false))
			if targetUnit then
				FightTowards(unitID, unitDefID, targetUnit)
			end
		end
	end

	-- Army builders keep a FIGHT order whose goal they cannot reach, so the far attack replaces it.
	function ai.NeedsArmyOrder(unitID, unitDefID)
		return (ai.slotAttacksFar and isArmyBuilder[unitDefID]) or spGetUnitCommandCount(unitID) == 0
	end
end
