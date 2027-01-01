local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Game End",
		desc = "Handles team/allyteam deaths and declares gameover",
		author = "Andrea Piras",
		date = "June, 2013",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

--[[
	A dead AllyTeam blows up all units it still contains

	AllyTeam is dead when:
	- no longer has any units
	- has no alive teams
]]

local MESSAGE_CHECK_END = "gameEndChanged"
local MESSAGE_PREGAME_HEARTBEAT = "pc" -- also read by game_draft_spawn_order
local PREGAME_HEARTBEAT_INTERVAL = 3 -- in seconds

if gadgetHandler:IsSyncedCode() then
	local sharedDynamicAllianceVictory = Spring.GetModOptions().shareddynamicalliancevictory
	local fixedallies = Spring.GetModOptions().fixedallies ---@as boolean

	local gaiaTeamID = Spring.GetGaiaTeamID()
	local gaiaAllyTeamID = select(6, Spring.GetTeamInfo(gaiaTeamID, false))

	local earlyDropGrace = Game.gameSpeed * 60 * 1 -- in frames

	-- Exclude Scavengers / Raptors AI
	local ignoredTeams = {
		[gaiaTeamID] = true,
	}
	local allyteamList = Spring.GetAllyTeamList()
	local teamList = Spring.GetTeamList()
	for i = 1, #teamList do
		if BAR.Utilities.IsPvETeam(teamList[i]) then
			ignoredTeams[teamList[i]] = true

			-- ignore all other teams in this allyteam as well
			local allyTeamID = select(6, Spring.GetTeamInfo(teamList[i], false))
			local teammates = Spring.GetTeamList(allyTeamID)
			for j = 1, #teammates do
				ignoredTeams[teammates[j]] = true
			end
		end
	end

	local isCommander = {}
	local unitDecoration = {}
	-- units that keep no team alive
	local unitUncounted = {}
	for udefID, def in ipairs(UnitDefs) do
		if def.customParams.iscommander then
			isCommander[udefID] = true
		end
		if def.customParams.decoration then
			unitDecoration[udefID] = true
		end
		if def.customParams.not_counted then
			unitUncounted[udefID] = true
		end
	end

	local KillTeam = Spring.KillTeam
	local GetPlayerInfo = Spring.GetPlayerInfo
	local GetPlayerList = Spring.GetPlayerList
	local GetTeamInfo = Spring.GetTeamInfo
	local GetTeamUnitCount = Spring.GetTeamUnitCount
	local GetAIInfo = Spring.GetAIInfo
	local GetTeamLuaAI = Spring.GetTeamLuaAI
	local GetTeamUnits = Spring.GetTeamUnits
	local GetUnitDefID = Spring.GetUnitDefID
	local GameOver = Spring.GameOver
	local AreTeamsAllied = Spring.AreTeamsAllied
	local GetGameFrame = Spring.GetGameFrame
	local EMPTY_TABLE = {}

	local playerQuitIsDead = true -- gets turned off for 1v1's
	local teamToAllyTeam = { [gaiaTeamID] = gaiaAllyTeamID }
	local playerIDtoAIs = {}
	local playerInfoCache = {}
	local teamEvalFrame = {}
	local allyTeamEvalFrame = {}
	local playerList = GetPlayerList()
	local killTeamQueue = {}
	local isFFA = BAR.Utilities.Gametype.IsFFA()
	local isGamePaused = false

	local pregameAbsenceLimit = 60 / PREGAME_HEARTBEAT_INTERVAL -- in heartbeats of a single client
	local pregameAbsence = {} -- [playerID] = heartbeats received since a player was last seen
	local playerWasPresent = false -- players who are still loading are not listed as active
	local gameStarted = GetGameFrame() > 0

	local gameoverFrame
	local gameoverWinners
	local gameoverAnimFrame
	local gameoverAnimUnits
	local singleWinnerScratch = {}
	local sharedWinnerScratch = {}

	local globalLosGranted = false

	local allyTeamInfos = {}
	--[[
	allyTeamInfos structure: (excluding gaia)
	 allyTeamInfos = {
		[allyTeamID] = {
			teams = {
				[teamID]= {
					players = {
						[playerID] = isControlling
					},
					unitCount,
					dead,
					isAI,
					isLuaAI,
					isControlled,
				},
			},
			unitCount,
			unitDecorationCount,
			dead,
		},
	}
	]]
	--

	local function UpdateAllyTeamIsDead(allyTeamID, gf)
		if gf == 0 then
			return
		end

		local wipeout = true
		local allyTeamInfo = allyTeamInfos[allyTeamID]
		local playsWithoutHost = GG.playsWithoutHost or EMPTY_TABLE -- set by the Take Manager
		for teamID, team in pairs(allyTeamInfo.teams) do
			local isAbandoned = playerQuitIsDead and not team.isControlled or not team.hasLeader
			wipeout = wipeout and (team.dead or (isAbandoned and not playsWithoutHost[teamID]))
		end
		if wipeout and not allyTeamInfos[allyTeamID].dead then
			if isFFA and gf < earlyDropGrace then
				for teamID, team in pairs(allyTeamInfos[allyTeamID].teams) do
					local teamUnits = GetTeamUnits(teamID) or EMPTY_TABLE
					for i = 1, #teamUnits do
						Spring.DestroyUnit(teamUnits[i], false, true) -- reclaim, dont want to leave FFA comwreck for idling starts
					end
				end
			else
				GG.wipeoutAllyTeam(allyTeamID)
			end
			allyTeamInfos[allyTeamID].dead = true
		end
	end

	local function CheckPlayer(playerID, gf)
		local cachedPlayerInfo = playerInfoCache[playerID]
		local active = cachedPlayerInfo and cachedPlayerInfo.active
		local spectator = cachedPlayerInfo and cachedPlayerInfo.spectator
		local teamID = cachedPlayerInfo and cachedPlayerInfo.teamID
		local allyTeamID = cachedPlayerInfo and cachedPlayerInfo.allyTeamID
		if teamID == nil then
			_, active, spectator, teamID, allyTeamID = GetPlayerInfo(playerID, false)
		end
		local team = allyTeamInfos[allyTeamID].teams[teamID]

		if not spectator and active then
			team.players[playerID] = gf
		end
		if teamEvalFrame[teamID] ~= gf then
			teamEvalFrame[teamID] = gf

			team.hasLeader = select(2, GetTeamInfo(teamID, false)) >= 0

			local allResigned = true
			if not team.dead then
				if team.isAI then
					allResigned = false
				else
					for trackedPlayerID in pairs(team.players) do
						local trackedInfo = playerInfoCache[trackedPlayerID]
						local spec = trackedInfo and trackedInfo.spectator
						if spec == nil then
							_, _, spec = GetPlayerInfo(trackedPlayerID, false)
						end
						allResigned = allResigned and (spec == true)
						if not allResigned then
							break
						end
					end
				end
			end
			if not team.dead and allResigned then
				killTeamQueue[teamID] = gf
			else
				-- The engine takes the leader from an AI team when its host quits. Lua AIs play on, and SimpleAI plays for
				-- the AIs that the Take Manager lists and for the teams that the dev command gave it.
				local playsOn = team.isLuaAI
					or (GG.playingAiTeams or EMPTY_TABLE)[teamID]
					or (GG.SimpleAI and GG.SimpleAI.isAdopted[teamID])
				if not team.hasLeader and not playsOn and not team.dead then
					if not killTeamQueue[teamID] then
						killTeamQueue[teamID] = gf + (Game.gameSpeed * (isFFA and 20 or 12)) -- add a grace period before killing the team
					end
				elseif killTeamQueue[teamID] then
					killTeamQueue[teamID] = nil
				end
			end
			if killTeamQueue[teamID] and gf >= killTeamQueue[teamID] then
				KillTeam(teamID)
				killTeamQueue[teamID] = nil
			end

			-- if team isn't AI controlled, then we need to check if we have attached players
			if not team.isAI then
				team.isControlled = false
				for _, isControlling in pairs(team.players) do
					if isControlling and isControlling > (gf - 60) then -- this entire crap is needed because GetPlayerInfo returns active = false for the next 30 gameframes after savegame load, and results in immediate end of loaded games if > 1v1 game
						team.isControlled = true
						break
					end
				end
			end
		end

		-- if player is an AI controller, then mark all hosted AIs as uncontrolled
		for AITeam, AIAllyTeam in pairs(playerIDtoAIs[playerID] or EMPTY_TABLE) do
			allyTeamInfos[AIAllyTeam].teams[AITeam].isControlled = active
		end

		if allyTeamEvalFrame[allyTeamID] ~= gf then
			allyTeamEvalFrame[allyTeamID] = gf
			UpdateAllyTeamIsDead(allyTeamID, gf)
		end
	end

	local function CheckAllPlayers(gf)
		playerList = GetPlayerList()
		for i = 1, #playerList do
			local playerID = playerList[i]
			local _, active, spectator, teamID, allyTeamID = GetPlayerInfo(playerID, false)
			local info = playerInfoCache[playerID] or {}
			info.active = active
			info.spectator = spectator
			info.teamID = teamID
			info.allyTeamID = allyTeamID
			playerInfoCache[playerID] = info
		end
		for i = 1, #playerList do
			CheckPlayer(playerList[i], gf)
		end
	end

	function gadget:GameOver()
		gadgetHandler:RemoveGadget(self)
	end

	function gadget:Initialize()
		-- editor_sandbox=1 is the map editor's start-script flag (New Map / Open
		-- Project): the session must never end, whatever deathmode it inherited.
		if
			Spring.GetModOptions().deathmode == "neverend"
			or tostring(Spring.GetModOptions().editor_sandbox or "") == "1"
		then
			gadgetHandler:RemoveGadget(self)
			return
		end

		local teamCount = 0
		for _, teamID in ipairs(teamList) do
			if teamID ~= gaiaTeamID then
				teamCount = teamCount + 1
			end
		end
		if #allyteamList - 1 < 2 then -- sandbox mode
			gadgetHandler:RemoveGadget(self)
			return
		elseif teamCount == 2 or isFFA then -- let player quit & rejoin in 1v1
			playerQuitIsDead = false
		end

		-- at start, fill in the table of all alive allyteams
		for _, allyTeamID in ipairs(allyteamList) do
			if allyTeamID ~= gaiaAllyTeamID then
				local allyteamTeams = Spring.GetTeamList(allyTeamID)
				local allyTeamInfo = {
					unitCount = 0,
					unitDecorationCount = 0,
					teams = {},
					dead = (#allyteamTeams == 0),
				}
				for _, teamID in ipairs(allyteamTeams) do
					teamToAllyTeam[teamID] = allyTeamID
					local teamInfo = {
						players = {},
						hasLeader = select(2, GetTeamInfo(teamID, false)) >= 0,
					}
					local teamPlayers = GetPlayerList(teamID) or EMPTY_TABLE
					for p = 1, #teamPlayers do
						teamInfo.players[teamPlayers[p]] = false
					end
					-- engine AI
					teamInfo.isAI = select(4, GetTeamInfo(teamID, false)) ---@as boolean
					if teamInfo.isAI then
						-- store who hosts that engine AI
						local AIHostPlayerID = select(3, GetAIInfo(teamID))
						playerIDtoAIs[AIHostPlayerID] = playerIDtoAIs[AIHostPlayerID] or {}
						playerIDtoAIs[AIHostPlayerID][teamID] = allyTeamID
					end
					-- lua AI
					local luaAi = GetTeamLuaAI(teamID)
					if luaAi and luaAi ~= "" then
						teamInfo.isAI = true
						teamInfo.isLuaAI = true
						teamInfo.isControlled = true
					end

					teamInfo.unitCount = GetTeamUnitCount(teamID)
					allyTeamInfo.unitCount = allyTeamInfo.unitCount + teamInfo.unitCount
					local units = GetTeamUnits(teamID) or EMPTY_TABLE
					for u = 1, #units do
						local unitDefID = GetUnitDefID(units[u])
						if unitDecoration[unitDefID] then
							allyTeamInfo.unitDecorationCount = allyTeamInfo.unitDecorationCount + 1
						end
						if unitUncounted[unitDefID] then
							teamInfo.unitCount = teamInfo.unitCount - 1
							allyTeamInfo.unitCount = allyTeamInfo.unitCount - 1
						end
					end
					allyTeamInfo.teams[teamID] = teamInfo
				end
				allyTeamInfos[allyTeamID] = allyTeamInfo
			end
		end

		CheckAllPlayers(GetGameFrame())
	end

	local function AreAllyTeamsDoubleAllied(firstAllyTeamID, secondAllyTeamID)
		-- we need to check for both directions of alliance
		for teamA in pairs(allyTeamInfos[firstAllyTeamID].teams) do
			for teamB in pairs(allyTeamInfos[secondAllyTeamID].teams) do
				if not AreTeamsAllied(teamA, teamB) or not AreTeamsAllied(teamB, teamA) then
					return false
				end
			end
		end
		return true
	end

	-- find the last remaining allyteam
	local function CheckSingleAllyVictoryEnd()
		for i = #singleWinnerScratch, 1, -1 do
			singleWinnerScratch[i] = nil
		end
		local winnerCount = 0
		for allyTeamID in pairs(allyTeamInfos) do
			if not allyTeamInfos[allyTeamID].dead then
				winnerCount = winnerCount + 1
				singleWinnerScratch[winnerCount] = allyTeamID
			end
		end
		if winnerCount > 1 then
			return false
		end
		return singleWinnerScratch
	end

	-- we have to cross check all the alliances
	local function CheckSharedAllyVictoryEnd()
		for allyTeamID in pairs(sharedWinnerScratch) do
			sharedWinnerScratch[allyTeamID] = nil
		end
		local winnerCountSquared = 0
		local aliveCount = 0
		for allyTeamA in pairs(allyTeamInfos) do
			if not allyTeamInfos[allyTeamA].dead then
				aliveCount = aliveCount + 1
				for allyTeamB in pairs(allyTeamInfos) do
					if not allyTeamInfos[allyTeamB].dead and AreAllyTeamsDoubleAllied(allyTeamA, allyTeamB) then
						-- store both check directions
						-- since we're gonna check if we're allied against ourself, only secondAllyTeamID needs to be stored
						sharedWinnerScratch[allyTeamB] = true
						winnerCountSquared = winnerCountSquared + 1
					end
				end
			end
		end

		if aliveCount * aliveCount ~= winnerCountSquared then
			return false
		end

		-- all the allyteams alive are bidirectionally allied against each other, they are all winners
		--local winnersCorrectFormat = {}
		local winnersCorrectFormatCount = 0
		for winner in pairs(sharedWinnerScratch) do
			winnersCorrectFormatCount = winnersCorrectFormatCount + 1
			--winnersCorrectFormat[winnersCorrectFormatCount] = winner
		end
		return winnersCorrectFormatCount
	end

	local function getWinners()
		if fixedallies then
			return CheckSingleAllyVictoryEnd()
		end
		return sharedDynamicAllianceVictory and CheckSharedAllyVictoryEnd() or CheckSingleAllyVictoryEnd()
	end

	local function declareWinners(winners, gf)
		gadgetHandler:RemoveCallIn("TeamChanged")

		if Spring.GetModOptions().scenariooptions then
			Spring.Echo("winners", winners[1])
			SendToUnsynced("scenariogameend", winners[1])
		end

		-- delay gameover to let everything blow up gradually first
		local delay = GG.maxDeathFrame or 250
		gameoverFrame = gf + delay + 70
		gameoverWinners = winners

		-- make all winner commanders dance!
		gameoverAnimFrame = gf + 55 -- delay a bit because walking commanders need to stop walking + a delay look nice
		gameoverAnimUnits = {}
		if type(winners) == "table" then
			local winnerSet = {}
			for u = 1, #winners do
				winnerSet[winners[u]] = true
			end
			local units = Spring.GetAllUnits()
			for i = 1, #units do
				local unitID = units[i]
				if isCommander[Spring.GetUnitDefID(unitID)] and winnerSet[Spring.GetUnitAllyTeam(unitID)] then
					Spring.GiveOrderToUnit(unitID, CMD.STOP, 0, 0) -- give stop cmd so commanders can animate in place
					gameoverAnimUnits[unitID] = true
				end
			end
		end
	end

	local function checkGameEnd()
		if gameoverFrame or not isGamePaused then
			return
		end
		local gameFrame = GetGameFrame()
		teamEvalFrame = {}
		allyTeamEvalFrame = {}
		CheckAllPlayers(gameFrame)
		local winners = getWinners()
		if winners then
			declareWinners(winners, gameFrame)
			GameOver(winners)
		end
	end

	function gadget:GameFrame(gf)
		if gameoverFrame then
			if not globalLosGranted then
				for _, allyTeamId in ipairs(gameoverWinners) do
					Spring.SetGlobalLos(allyTeamId, true)
				end

				globalLosGranted = true
			end

			if gf == gameoverFrame then
				GameOver(gameoverWinners)
			end

			if gf == gameoverAnimFrame then
				for unitID, _ in pairs(gameoverAnimUnits) do
					if Spring.ValidUnitID(unitID) then
						if Spring.GetCOBScriptID(unitID, "GameOverAnim") then
							Spring.CallCOBScript(unitID, "GameOverAnim", 0, true)
						else
							local scriptEnv = Spring.UnitScript.GetScriptEnv(unitID)
							if scriptEnv and scriptEnv.GameOverAnim then
								Spring.UnitScript.CallAsUnit(unitID, scriptEnv.GameOverAnim, true)
							end
						end
					end
				end
			end
		else
			if fixedallies then
				if gf < 30 or gf % 30 == 1 then
					CheckAllPlayers(gf)
				end
			else
				if gf < 30 or gf % 15 == 1 then
					CheckAllPlayers(gf)
				end
			end

			local winners = getWinners()
			if winners then
				declareWinners(winners, gf)
			end
		end
	end

	function gadget:TeamChanged(teamID)
		CheckAllPlayers(GetGameFrame())
	end

	function gadget:TeamDied(teamID)
		local gf = GetGameFrame()
		local allyTeamID = teamToAllyTeam[teamID]
		allyTeamInfos[allyTeamID].teams[teamID].dead = true
		UpdateAllyTeamIsDead(allyTeamID, gf)
		CheckAllPlayers(gf)
	end

	function gadget:GamePaused(playerID, isPaused)
		isGamePaused = isPaused
		if isPaused and gameoverFrame then
			GameOver(gameoverWinners) -- Make sure games can end while paused.
		end
	end

	function gadget:UnitCreated(unitID, unitDefID, unitTeamID, builderID)
		if not ignoredTeams[unitTeamID] and not unitUncounted[unitDefID] then
			local allyTeamID = teamToAllyTeam[unitTeamID]
			local allyTeamInfo = allyTeamInfos[allyTeamID]
			allyTeamInfo.teams[unitTeamID].unitCount = allyTeamInfo.teams[unitTeamID].unitCount + 1
			allyTeamInfo.unitCount = allyTeamInfo.unitCount + 1
			if unitDecoration[unitDefID] then
				allyTeamInfo.unitDecorationCount = allyTeamInfo.unitDecorationCount + 1
			end
		end
	end
	gadget.UnitGiven = gadget.UnitCreated

	function gadget:UnitDestroyed(unitID, unitDefID, unitTeam, attackerID, attackerDefID, attackerTeam, weaponDefID)
		if not ignoredTeams[unitTeam] and not unitUncounted[unitDefID] then
			local allyTeamID = teamToAllyTeam[unitTeam]
			local allyTeamInfo = allyTeamInfos[allyTeamID]
			local teamUnitCount = allyTeamInfo.teams[unitTeam].unitCount - 1
			local allyTeamUnitCount = allyTeamInfo.unitCount - 1
			allyTeamInfo.teams[unitTeam].unitCount = teamUnitCount
			allyTeamInfo.unitCount = allyTeamUnitCount
			if unitDecoration[unitDefID] then
				allyTeamInfo.unitDecorationCount = allyTeamInfo.unitDecorationCount - 1
			end
			if allyTeamUnitCount <= allyTeamInfo.unitDecorationCount then
				for teamID in pairs(allyTeamInfo.teams) do
					KillTeam(teamID)
					killTeamQueue[teamID] = nil
				end
			end
		end
	end
	gadget.UnitTaken = gadget.UnitDestroyed

	function gadget:GameStart()
		gameStarted = true
	end

	local function isAnyPlayerPresent()
		local connected = GetPlayerList(true)
		for i = 1, #connected do
			local _, _, spectator = GetPlayerInfo(connected[i], false)
			if not spectator then
				return true
			end
		end
		return false
	end

	-- synced code has no clock before the first frame, so absence is timed by each client's own heartbeats
	local function checkPregameAbandoned(senderID)
		if isAnyPlayerPresent() then
			playerWasPresent = true
			pregameAbsence = {}
			return
		end
		if not playerWasPresent then
			return
		end
		pregameAbsence[senderID] = (pregameAbsence[senderID] or 0) + 1
		if pregameAbsence[senderID] > pregameAbsenceLimit then
			GameOver({})
		end
	end

	function gadget:RecvLuaMsg(msg, playerID)
		if msg == MESSAGE_CHECK_END then
			checkGameEnd()
		elseif msg == MESSAGE_PREGAME_HEARTBEAT and not gameStarted then
			checkPregameAbandoned(playerID)
		end
	end
else -- Unsynced
	local sec = 0
	local cheated = false
	local IsCheatingEnabled = Spring.IsCheatingEnabled

	function gadget:Update(dt)
		if Spring.GetGameFrame() == 0 then
			sec = sec + Spring.GetLastUpdateSeconds()
			if sec > PREGAME_HEARTBEAT_INTERVAL then
				sec = 0
				Spring.SendLuaRulesMsg(MESSAGE_PREGAME_HEARTBEAT)
			end
		end
	end

	function gadget:GameFrame(gf)
		if not cheated and gf % 30 == 0 then
			cheated = IsCheatingEnabled()
		end
	end

	function gadget:PlayerChanged(playerID)
		local paused = select(3, Spring.GetGameSpeed())
		if paused and playerID == Spring.GetMyPlayerID() then
			Spring.SendLuaRulesMsg(MESSAGE_CHECK_END)
		end
	end

	local function ScenarioGameEnd(_, winners)
		if Spring.IsReplay() then
			return
		end
		local myTeamID = Spring.GetLocalAllyTeamID()
		local cur_max = Spring.GetTeamStatsHistory(myTeamID)
		local stats = Spring.GetTeamStatsHistory(myTeamID, cur_max, cur_max)
		stats = stats[1]
		stats.cheated = cheated
		stats.winners = winners
		stats.won = (myTeamID == winners)
		stats.endtime = Spring.GetGameFrame() / 30
		stats.scenariooptions = Spring.GetModOptions().scenariooptions -- pass it back so we know difficulty

		if Spring.GetMenuName and string.find(string.lower(Spring.GetMenuName()), "chobby") ~= nil then
			local message = Json.encode(stats)
			Spring.SendLuaMenuMsg("ScenarioGameEnd " .. message)
		end
	end

	function gadget:Initialize()
		if Spring.GetModOptions().scenariooptions then
			gadgetHandler:AddSyncAction("scenariogameend", ScenarioGameEnd)
		end
	end

	function gadget:Shutdown()
		if Spring.GetModOptions().scenariooptions then
			gadgetHandler:RemoveSyncAction("scenariogameend")
		end
	end
end
