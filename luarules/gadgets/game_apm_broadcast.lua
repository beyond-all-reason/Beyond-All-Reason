local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "APM Broadcast",
		desc = "Broadcasts ActionsPerMinute",
		author = "Floris",
		date = "May 2024",
		license = "GNU GPL, v2 or later",
		layer = 99999999,
		enabled = true,
	}
end

if gadgetHandler:IsSyncedCode() then
	-- An action is a frame in which a player's order reaches a unit that is not on hold.
	-- Orders of the engine, gadgets and widgets must stay out of it.

	local SPAM_HOLD = 7 -- frames a unit stays on hold after an order: dont count severe cmd spam
	local NEW_UNIT_HOLD = 30 -- same for a finished or received unit: widgets then set its states, over the net

	local CMD_REMOVE = CMD.REMOVE
	local CMD_FIGHT = CMD.FIGHT

	local spGetGameFrame = Spring.GetGameFrame
	local spGetUnitIsBeingBuilt = Spring.GetUnitIsBeingBuilt

	local teamAddedActionFrame = {}
	local ignoreUnits = {}
	local startFrame = spGetGameFrame() -- used in case of luarules reload
	local gameFrame = startFrame > 0 and startFrame or -1 -- the last frame the sim finished

	local totalTeamActions = {}
	local teamList = Spring.GetTeamList()
	for i = 1, #teamList do
		totalTeamActions[teamList[i]] = 0
	end
	-- construction turrets: a widget hands them a fight order whenever they run out of work
	local isImmobileBuilder = {}
	for uDefID, uDef in pairs(UnitDefs) do
		if uDef.isBuilder and not uDef.canMove and not uDef.isFactory then
			isImmobileBuilder[uDefID] = true
		end
	end

	---Excludes the unit's next order from the team's APM count for one game frame.
	---@param unitID UnitID
	local function addSkipOrder(unitID)
		ignoreUnits[unitID] = gameFrame + 1
	end

	function gadget:Initialize()
		GG.apm = {}
		GG.apm.addSkipOrder = addSkipOrder

		gadgetHandler:RegisterAllowCommand(CMD.ANY)
	end

	function gadget:UnitFinished(unitID, unitDefID, teamID, builderID)
		ignoreUnits[unitID] = gameFrame + NEW_UNIT_HOLD
	end

	function gadget:UnitGiven(unitID, unitDefID, newTeamID, oldTeamID)
		ignoreUnits[unitID] = gameFrame + NEW_UNIT_HOLD
	end

	function gadget:AllowCommandBatch()
		return true
	end

	function gadget:AllowCommandBatchCommit(unitID, unitDefID, teamID, commands, playerID, fromSynced, fromLua)
		-- One non-internal attack accounts for the entire batch in this frame.
		for index = 1, commands:GetCount() do
			if math.floor(commands:GetOptions(index) / CMD.OPT_INTERNAL) % 2 == 0 then
				self:AllowCommand(unitID, unitDefID, teamID, CMD.ATTACK, nil, {}, nil, playerID, fromSynced, fromLua)
				return
			end
		end
	end

	-- be aware that these aren't exclusively user actioned commands
	function gadget:AllowCommand(unitID, unitDefID, teamID, cmdID, _, cmdOptions, _, playerID, fromSynced, fromLua)
		-- A player's orders come in between two sim frames. Inside a frame they are a gadget's or the
		-- engine's own: rally points, inherited states, the move of a dropped passenger.
		if fromLua or spGetGameFrame() ~= gameFrame then
			return true
		end
		-- Widgets at work: tidying a queue (the interface itself never sends a remove), orders they
		-- flag as internal (idle builders repairing, factory quotas), turrets put back on patrol.
		if cmdID == CMD_REMOVE or cmdOptions.internal or (cmdID == CMD_FIGHT and isImmobileBuilder[unitDefID]) then
			return true
		end

		local ignoreUntil = ignoreUnits[unitID]
		if not ignoreUntil or ignoreUntil <= gameFrame then
			-- limit to 1 action per gameframe
			-- a unit under construction gets its orders from widgets
			-- (believe it or not but unitcreated can come after AllowCommand, with nocost at least)
			local countable = teamAddedActionFrame[teamID] ~= gameFrame and totalTeamActions[teamID]
			if countable and not spGetUnitIsBeingBuilt(unitID) then
				totalTeamActions[teamID] = totalTeamActions[teamID] + 1
				teamAddedActionFrame[teamID] = gameFrame
			end
			ignoreUnits[unitID] = gameFrame + SPAM_HOLD
		elseif ignoreUntil < gameFrame + SPAM_HOLD then
			ignoreUnits[unitID] = gameFrame + SPAM_HOLD
		end
		return true
	end

	local SendToUnsynced = SendToUnsynced
	local mathFloor = math.floor

	function gadget:GameFramePost(gf)
		gameFrame = gf
		if gf % 300 == 1 then -- every 10 secs
			local frameToMinute = 1 / ((gf - startFrame) / 1800)
			for teamID, totalActions in pairs(totalTeamActions) do
				local apm = mathFloor(totalActions * frameToMinute + 0.5)
				SendToUnsynced("apmBroadcast", teamID, apm)
			end
			-- entries up to the current frame count as expired, they are pruned only now and then
			for unitID, frame in pairs(ignoreUnits) do
				if frame <= gf then
					ignoreUnits[unitID] = nil
				end
			end
		end
	end

	function gadget:TeamDied(teamID)
		totalTeamActions[teamID] = nil
	end
else -- unsynced
	-- The last figure per team, kept for other unsynced gadgets: the team stats gadget
	-- samples it into its history.
	local teamAPM = {}

	local function handleApmEvent(_, teamID, apm)
		teamAPM[teamID] = apm
		if Script.LuaUI("ApmEvent") then
			Script.LuaUI.ApmEvent(teamID, apm)
		end
	end

	function gadget:Initialize()
		GG.teamAPM = teamAPM
		gadgetHandler:AddSyncAction("apmBroadcast", handleApmEvent)
	end

	function gadget:Shutdown()
		GG.teamAPM = nil
		gadgetHandler:RemoveSyncAction("apmBroadcast")
	end
end
