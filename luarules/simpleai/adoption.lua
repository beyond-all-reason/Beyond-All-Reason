-- adoption.lua ----------------------------------------------------------------
-- Teams whose own AI is gone: SimpleAI plays them from the middle of a game on, and can give them back.

---@param ai SimpleAIContext
return function(ai)
	local CMD_STOP = CMD.STOP
	local CMD_RECLAIM = CMD.RECLAIM
	local CMD_REPAIR = CMD.REPAIR

	local spGiveOrderToUnit = Spring.GiveOrderToUnit
	local spGetUnitDefID = Spring.GetUnitDefID
	local spGetUnitPosition = Spring.GetUnitPosition
	local spGetUnitIsDead = Spring.GetUnitIsDead
	local spGetUnitCurrentCommand = Spring.GetUnitCurrentCommand
	local spGetTeamUnits = Spring.GetTeamUnits

	local AREA_WORK_RADIUS, SimpleAITeamIDs, isAdopted = ai.AREA_WORK_RADIUS, ai.SimpleAITeamIDs, ai.isAdopted
	local needsCount, firstOrders = ai.needsCount, ai.firstOrders
	local SimpleFactoriesCount, SimpleFactories = ai.SimpleFactoriesCount, ai.SimpleFactories
	local SimpleT1Mexes, SimpleFactoryDelay = ai.SimpleT1Mexes, ai.SimpleFactoryDelay
	local antiAirCount, antiAirWanted = ai.antiAirCount, ai.antiAirWanted
	local isDefenderAI, isConstructorAI = ai.isDefenderAI, ai.isConstructorAI
	local commanderHome, commanderStart, areaWorkEnds = ai.commanderHome, ai.commanderStart, ai.areaWorkEnds
	local SimpleCommanderDefs, AddTeam, ForgetUnit = ai.SimpleCommanderDefs, ai.AddTeam, ai.ForgetUnit
	local levelOf, cheatsOf, SetLevel, SetCallIns = ai.levelOf, ai.cheatsOf, ai.SetLevel, ai.SetCallIns

	-- Plays a living team from the next frame on, until it is released.
	function ai.AdoptTeam(teamID)
		if SimpleFactories[teamID] then
			return
		end
		-- The handler adds the callins when the running one has ended, so the units created until then are missed. The next
		-- frame counts them.
		AddTeam(teamID, false, false)
		isAdopted[teamID] = true
		SetLevel(teamID)
		SetCallIns(true)

		-- Orders for all units in one frame would cost too much, so they wait for their visits.
		local waiting = {}
		local units = spGetTeamUnits(teamID)
		for i = 1, #units do
			local unitID = units[i]
			waiting[unitID] = true
			local isCommanderSought = not commanderHome[teamID] and SimpleCommanderDefs[spGetUnitDefID(unitID)]
			if isCommanderSought and not spGetUnitIsDead(unitID) then
				local x, _, z = spGetUnitPosition(unitID)
				---@cast x number
				commanderHome[teamID] = { x = x, z = z }
			end
		end
		firstOrders.waiting[teamID] = waiting

		-- IsStartSafe moves the home to the start point, where the base should be.
		local spawnPoint = GG.teamStartPoints and GG.teamStartPoints[teamID]
		local startX, _, startZ, isValid = Spring.GetTeamStartPosition(teamID)
		---@cast startX number
		---@cast startZ number
		if spawnPoint then
			commanderStart[teamID] = { x = spawnPoint[1], z = spawnPoint[3] }
		elseif isValid then
			commanderStart[teamID] = { x = startX, z = startZ }
		else
			commanderStart[teamID] = commanderHome[teamID]
		end
		commanderHome[teamID] = commanderHome[teamID] or commanderStart[teamID]
	end

	-- Gives an adopted team back. Its units finish their orders, except for the area work that may never end.
	function ai.ReleaseTeam(teamID)
		if not isAdopted[teamID] then
			return
		end
		local units = spGetTeamUnits(teamID)
		for i = 1, #units do
			local unitID = units[i]
			if areaWorkEnds[unitID] then
				-- The engine puts an order for one target in front of the area order: the target, then the same area.
				local cmdID, _, _, _, _, _, param4, param5 = spGetUnitCurrentCommand(unitID)
				if (cmdID == CMD_RECLAIM or cmdID == CMD_REPAIR) and (param5 or param4) == AREA_WORK_RADIUS then
					spGiveOrderToUnit(unitID, CMD_STOP, 0, 0)
				end
			end
			ForgetUnit(unitID)
		end

		table.removeFirst(SimpleAITeamIDs, teamID)
		ai.SimpleAITeamIDsCount = ai.SimpleAITeamIDsCount - 1
		SimpleFactoriesCount[teamID] = nil
		SimpleFactories[teamID] = nil
		SimpleT1Mexes[teamID] = nil
		SimpleFactoryDelay[teamID] = nil
		antiAirCount[teamID] = nil
		antiAirWanted[teamID] = nil
		isDefenderAI[teamID] = nil
		isConstructorAI[teamID] = nil
		isAdopted[teamID] = nil
		levelOf[teamID] = nil
		cheatsOf[teamID] = nil
		needsCount[teamID] = nil
		firstOrders.waiting[teamID] = nil
		commanderHome[teamID] = nil
		commanderStart[teamID] = nil
		if ai.slotTeamID == teamID then
			ai.slotUnits = {}
		end
		if ai.SimpleAITeamIDsCount == 0 then
			SetCallIns(false)
		end
	end
end
