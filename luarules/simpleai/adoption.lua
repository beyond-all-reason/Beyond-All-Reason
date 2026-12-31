-- adoption.lua ----------------------------------------------------------------
-- Teams whose own AI is gone: SimpleAI plays them from the middle of a game on, and can give them back.

---@param ai SimpleAIContext
return function(ai)
	local CMD_STOP = CMD.STOP

	local spGiveOrderToUnit = Spring.GiveOrderToUnit
	local spGetUnitDefID = Spring.GetUnitDefID
	local spGetUnitPosition = Spring.GetUnitPosition
	local spGetUnitIsDead = Spring.GetUnitIsDead
	local spGetTeamUnits = Spring.GetTeamUnits

	local SimpleAITeamIDs, isAdopted = ai.SimpleAITeamIDs, ai.isAdopted
	local needsCount, firstOrders = ai.needsCount, ai.firstOrders
	local SimpleFactories, teams = ai.SimpleFactories, ai.teams
	local antiAirCount, antiAirWanted = ai.antiAirCount, ai.antiAirWanted
	local isDefenderAI, isConstructorAI = ai.isDefenderAI, ai.isConstructorAI
	local commanderHome, commanderStart, areaWorkEnds = ai.commanderHome, ai.commanderStart, ai.areaWorkEnds
	local SimpleCommanderDefs, AddTeam, ForgetUnit = ai.SimpleCommanderDefs, ai.AddTeam, ai.ForgetUnit
	local levelOf, seesAll, armies, aiCommanders = ai.levelOf, ai.seesAll, ai.armies, ai.aiCommanders
	local SetLevel, JoinView, LeaveView, SetCallIns = ai.SetLevel, ai.JoinView, ai.LeaveView, ai.SetCallIns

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
		JoinView(teamID)
		SetCallIns(true)

		-- Orders for all units in one frame would cost too much, so they wait for their visits.
		local waiting = {}
		local units = spGetTeamUnits(teamID)
		for i = 1, #units do
			local unitID = units[i]
			local isAlive = not spGetUnitIsDead(unitID) -- not in its death animation
			waiting[unitID] = isAlive or nil
			if isAlive and not commanderHome[teamID] and SimpleCommanderDefs[spGetUnitDefID(unitID)] then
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

	-- Gives an adopted team back. Its units finish their orders, except for the area work and the guard that may never end,
	-- and its commanders are visible again.
	function ai.ReleaseTeam(teamID)
		if not isAdopted[teamID] then
			return
		end
		local units = spGetTeamUnits(teamID)
		for i = 1, #units do
			local unitID = units[i]
			if areaWorkEnds[unitID] then
				spGiveOrderToUnit(unitID, CMD_STOP, 0, 0)
			end
			if aiCommanders[unitID] and Spring.GetUnitRulesParam(unitID, "wantcloak") == 1 then
				spGiveOrderToUnit(unitID, GameCMD.WANT_CLOAK, 0, 0)
			end
			ForgetUnit(unitID, teamID)
		end
		ai.LeaveCooperation(teamID)

		table.removeFirst(SimpleAITeamIDs, teamID)
		ai.SimpleAITeamIDsCount = ai.SimpleAITeamIDsCount - 1
		SimpleFactories[teamID] = nil
		antiAirCount[teamID] = nil
		antiAirWanted[teamID] = nil
		teams[teamID] = nil
		isDefenderAI[teamID] = nil
		isConstructorAI[teamID] = nil
		isAdopted[teamID] = nil
		levelOf[teamID] = nil
		ai.RenewHarvesting()
		seesAll[teamID] = nil
		needsCount[teamID] = nil
		firstOrders.waiting[teamID] = nil
		commanderHome[teamID] = nil
		commanderStart[teamID] = nil
		armies[teamID] = nil
		ai.forwardPoints[teamID] = nil
		LeaveView(teamID)
		if ai.slotTeamID == teamID then
			ai.slotUnits, ai.slotVisits = {}, {}
		end
		if ai.SimpleAITeamIDsCount == 0 then
			SetCallIns(false)
		end
	end
end
