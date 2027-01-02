local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Take Manager",
		desc = "Handles players AFK and drops",
		author = "BrainDamage",
		date = "2012",
		license = "WTFPL",
		layer = 1,
		enabled = true,
	}
end

local maxIdleTreshold = 80 --in seconds
local warningPeriod = 15
local maxPing = 33 -- in seconds
local finishedResumingPing = 2 --in seconds
local maxInitialQueueSlack = 150 -- in seconds
local takeCommand = "take2"
local minTimeToTake = 12 -- in seconds
local checkQueueTime = 25 -- in seconds
local standInStartDelay = 10 -- in seconds without its host, before SimpleAI plays an AI's team
local standInEndDelay = 10 -- in seconds after the host's return, whose ping reads 0 at first
-- in chose ingame startpostype, players must place beforehand, so take an action, grace period can be shorter
minTimeToTake = Spring.GetModOptions().startpostype == 2 and 1 or minTimeToTake

local AFKMessage = "idleplayers "
local AFKMessageSize = #AFKMessage
local NullAIMessage = "nullai "
local NullAIMessageSize = #NullAIMessage
local PlayingAIMessage = "playingai "
local PlayingAIMessageSize = #PlayingAIMessage

local errorKeys = {
	shareAFK = "shareAFK",
	takeEnemies = "takeEnemies",
	nothingToTake = "nothingToTake",
}

if gadgetHandler:IsSyncedCode() then
	local playerInfoTable = {}
	local nullAiTeams = {}
	local currentGameFrame = 0
	local gamePaused = false

	local GetUnitTeam = Spring.GetUnitTeam
	local GetPlayerList = Spring.GetPlayerList
	local ShareTeamResource = Spring.ShareTeamResource
	local GetTeamResources = Spring.GetTeamResources
	local GetPlayerInfo = Spring.GetPlayerInfo
	local GetTeamLuaAI = Spring.GetTeamLuaAI
	local GetAIInfo = Spring.GetAIInfo
	local SetTeamRulesParam = Spring.SetTeamRulesParam
	local GetTeamRulesParam = Spring.GetTeamRulesParam
	local GetTeamUnits = Spring.GetTeamUnits
	local GetTeamUnitCount = Spring.GetTeamUnitCount
	local GetGameFrame = Spring.GetGameFrame
	local GetTeamInfo = Spring.GetTeamInfo
	local GetTeamList = Spring.GetTeamList
	local IsCheatingEnabled = Spring.IsCheatingEnabled

	local resourceList = { "metal", "energy" }
	local gaiaTeamID = Spring.GetGaiaTeamID()
	local gameSpeed = Game.gameSpeed
	local isSinglePlayer = BAR.Utilities.Gametype.IsSinglePlayer()

	---@class HostedTeam a team whose AI runs on a player's machine
	---@field teamID integer
	---@field changeFrame integer? since when SimpleAI should start or stop to play it
	---@field isAdopted boolean SimpleAI plays it

	-- Listed at load, as a team whose host quit no longer looks like an AI team.
	local hostedTeams = {} ---@type HostedTeam[]
	local isHostedTeam = {}
	if not isSinglePlayer and Spring.GetModOptions().missionoptions == nil then
		for _, teamID in ipairs(GetTeamList()) do
			if select(4, GetTeamInfo(teamID, false)) and (GetTeamLuaAI(teamID) or "") == "" then
				hostedTeams[#hostedTeams + 1] = { teamID = teamID, isAdopted = false }
				isHostedTeam[teamID] = true
			end
		end
	end

	-- The hosted teams that SimpleAI may play. Only the host's client can tell an AI from NullAI, so it announces them.
	local playingAiTeams = {} ---@type table<integer, true?>
	GG.playingAiTeams = playingAiTeams

	-- AI teams that stay in the game without their host: those on sides where no team has players.
	-- Lua AIs are listed at load, because game_end initializes first and already checks the sides then.
	-- Hosted teams follow when they are announced.
	local playsWithoutHost = {} ---@type table<integer, true?>
	GG.playsWithoutHost = playsWithoutHost
	local isOnAISide = {} ---@type table<integer, true?>
	for _, allyTeamID in ipairs(Spring.GetAllyTeamList()) do
		local allyTeamHasPlayers = false
		local teamList = GetTeamList(allyTeamID)
		for _, teamID in ipairs(teamList) do
			allyTeamHasPlayers = allyTeamHasPlayers or #GetPlayerList(teamID) > 0
		end
		if not allyTeamHasPlayers then
			for _, teamID in ipairs(teamList) do
				isOnAISide[teamID] = true
				if (GetTeamLuaAI(teamID) or "") ~= "" then
					playsWithoutHost[teamID] = true
				end
			end
		end
	end

	local authToken = string.randomString(2)
	_G.authTokenIdle = authToken

	-- Cache prefix bytes for allocation-free hot-path check
	local tokenByte1, tokenByte2 = string.byte(authToken, 1, 2)
	local afk_b1 = string.byte(AFKMessage, 1) -- first byte of "idleplayers "
	local nullai_b1 = string.byte(NullAIMessage, 1) -- first byte of "nullai "
	local playingai_b1 = string.byte(PlayingAIMessage, 1) -- first byte of "playingai "

	local function CheckPlayerState(playerID)
		local newval = playerInfoTable[playerID]
		if not newval then
			return false
		end
		local ok = true
		ok = ok and newval.connected
		ok = ok and newval.player
		ok = ok and newval.pingOK
		ok = ok and newval.present
		return ok
	end

	local function updatePlayersInfo()
		local TeamToRemainingPlayers = {}
		local aiOwners = {}
		for _, teamID in ipairs(GetTeamList()) do --initialize team count
			if select(4, GetTeamInfo(teamID, false)) and not nullAiTeams[teamID] then
				-- store who hosts that engine ai, team will be controlled if player is present
				local aiHost = select(3, GetAIInfo(teamID))
				local hostedAis = aiOwners[aiHost] or {}
				hostedAis[#hostedAis + 1] = teamID
				aiOwners[aiHost] = hostedAis
			end
			-- lua ai and gaia are always controlled
			local luaAI = GetTeamLuaAI(teamID)
			if teamID == gaiaTeamID or (luaAI and luaAI ~= "") then
				TeamToRemainingPlayers[teamID] = 1
			else
				TeamToRemainingPlayers[teamID] = 0
			end
		end
		for _, playerID in ipairs(GetPlayerList()) do -- update player infos
			local name, active, spectator, teamID, allyTeamID, ping = GetPlayerInfo(playerID, false)
			local playerInfoTableEntry = playerInfoTable[playerID] or {}
			playerInfoTableEntry.connected = active
			playerInfoTableEntry.player = not spectator
			local pingTreshold = maxPing
			local oldPingOk = playerInfoTableEntry.pingOK
			if oldPingOk == false then
				pingTreshold = finishedResumingPing -- use smaller threshold to determine finished resuming
			end
			playerInfoTableEntry.pingOK = ping < pingTreshold
			if not spectator then
				if oldPingOk and not playerInfoTableEntry.pingOK then
					SendToUnsynced("PlayerLagging", name)
				elseif oldPingOk == false and playerInfoTableEntry.pingOK and playerInfoTableEntry.connected then
					SendToUnsynced("PlayerResumed", name)
				end
			end
			if playerInfoTableEntry.present == nil then
				playerInfoTableEntry.present = false -- initialize to afk
			end
			playerInfoTable[playerID] = playerInfoTableEntry

			-- mark hosted ais as controlled
			local hostedAis = aiOwners[playerID]
			if hostedAis then
				-- a player only needs to be connected and low enough ping to host an ai
				if playerInfoTableEntry.connected and playerInfoTableEntry.pingOK then
					for _, aiTeamID in ipairs(hostedAis) do
						TeamToRemainingPlayers[aiTeamID] = TeamToRemainingPlayers[aiTeamID] + 1
					end
				end
			end

			if CheckPlayerState(playerID) then -- bump amount of active players in a team
				TeamToRemainingPlayers[teamID] = TeamToRemainingPlayers[teamID] + 1
			end
		end

		for teamID, teamCount in pairs(TeamToRemainingPlayers) do
			-- set to a public readable value that there's nobody controlling the team
			SetTeamRulesParam(teamID, "numActivePlayers", teamCount)
		end
	end

	local blockedHosts = {} ---@type table<integer, integer?> teamID -> host of its AI while SimpleAI plays the team
	local isCommandBlocking = false
	local endedFrame ---@type integer? the last frame that ended while commands are blocked

	-- The AI of a host that rejoins replays the past and gives outdated orders until it has caught up.
	-- They arrive between frames. The engine's own orders, such as leaving the factory, have the host's player ID too, but
	-- come during a frame. Orders of gadgets have player ID -1.
	local function allowCommand(_, _, _, teamID, _, _, _, _, playerID)
		return playerID ~= blockedHosts[teamID] or GetGameFrame() ~= endedFrame
	end

	local function gameFramePost(_, frame)
		endedFrame = frame
	end

	-- Attached only while needed: the gadget handler registers every AllowCommand that exists after Initialize.
	local function setCommandBlocking(enabled)
		if enabled == isCommandBlocking then
			return
		end
		isCommandBlocking = enabled
		if enabled then
			gadget.AllowCommand, gadget.GameFramePost = allowCommand, gameFramePost
			gadgetHandler:RegisterAllowCommand(CMD.ANY)
			gadgetHandler:UpdateCallIn("AllowCommand")
			gadgetHandler:UpdateCallIn("GameFramePost")
		else
			gadgetHandler:DeregisterAllowCommand(CMD.ANY)
			gadgetHandler:RemoveCallIn("AllowCommand")
			gadgetHandler:RemoveCallIn("GameFramePost")
			gadget.AllowCommand, gadget.GameFramePost = nil, nil
		end
	end

	local adoptedNames = {} ---@type (string|integer)[] of the teams adopted since the last message

	-- SimpleAI plays the teams whose AI is gone, until it is back. A host that only lags still runs its AI.
	-- One team changes per call, as each one costs time. The others wait, and one message names all that SimpleAI got.
	local function updateHostedTeams(frame)
		local SimpleAI = GG.SimpleAI
		if not SimpleAI or not hostedTeams[1] then
			return
		end
		local hasChanged, waitsForSimpleAI = false, false
		for i = 1, #hostedTeams do
			local team = hostedTeams[i]
			local teamID = team.teamID
			local hostID = select(3, GetAIInfo(teamID)) -- nil after a quit or crash of the AI
			local host = hostID and playerInfoTable[hostID]
			local isAIRunning = host and host.connected
			local isPlayable = playingAiTeams[teamID]
				and not select(3, GetTeamInfo(teamID, false))
				and GetTeamUnitCount(teamID) > 0

			local shouldChange, delay
			if team.isAdopted then
				shouldChange = not isPlayable or (isAIRunning and host.pingOK)
				delay = isPlayable and standInEndDelay or 0
			else
				shouldChange = isPlayable and not isAIRunning
				delay = standInStartDelay
			end
			team.changeFrame = shouldChange and (team.changeFrame or frame) or nil

			local isDue = shouldChange and frame - team.changeFrame >= delay * gameSpeed
			if isDue and hasChanged then
				waitsForSimpleAI = waitsForSimpleAI or not team.isAdopted
			elseif isDue then
				hasChanged = true
				team.changeFrame = nil
				team.isAdopted = not team.isAdopted
				if team.isAdopted then
					SimpleAI.AdoptTeam(teamID)
					blockedHosts[teamID] = hostID
					adoptedNames[#adoptedNames + 1] = Spring.GetGameRulesParam("ainame_" .. teamID) or teamID
				else
					SimpleAI.ReleaseTeam(teamID)
					blockedHosts[teamID] = nil
				end
			end
		end
		setCommandBlocking(next(blockedHosts) ~= nil)
		if adoptedNames[1] and not waitsForSimpleAI then
			SendToUnsynced("StandInStarted", table.concat(adoptedNames, ", "))
			adoptedNames = {}
		end
	end

	local function isPlayerControlled(teamID)
		if gamePaused and GetTeamRulesParam(teamID, "numActivePlayers") == 0 then
			updatePlayersInfo()
		end
		return GetTeamRulesParam(teamID, "numActivePlayers") ~= 0
	end

	local function takeTeam(cmd, line, words, playerID)
		if gamePaused then
			updatePlayersInfo()
		end
		if not isSinglePlayer and not CheckPlayerState(playerID) then
			SendToUnsynced("NotifyError", playerID, errorKeys.shareAFK)
			return -- exclude taking rights from lagged players, etc
		end
		local targetTeam = tonumber(words[1])
		local _, _, _, takerID, allyTeamID = GetPlayerInfo(playerID, false)
		local teamList = GetTeamList(allyTeamID)
		if targetTeam then
			if select(6, GetTeamInfo(targetTeam, false)) ~= allyTeamID then
				-- don't let enemies take
				SendToUnsynced("NotifyError", playerID, errorKeys.takeEnemies)
				return
			end
			teamList = { targetTeam }
		end
		local numTaken = 0
		for _, teamID in ipairs(teamList) do
			if not isSinglePlayer and GetTeamRulesParam(teamID, "numActivePlayers") > 0 then
				--
			elseif teamID ~= takerID then
				-- Transfer all units and unit limit. Kill an emptied AI team.
				local teamUnits = GetTeamUnits(teamID)
				local unitsTaken = 0
				for i = 1, #teamUnits do
					if GetUnitTeam(teamUnits[i]) == teamID then
						GG.ForceUnitTransfer(teamUnits[i], takerID)
					end
				end
				for i = 1, #teamUnits do
					if GetUnitTeam(teamUnits[i]) == takerID then
						unitsTaken = unitsTaken + 1
					end
				end
				-- send all resources en-block to the taker
				local taken = {}
				for _, resourceName in ipairs(resourceList) do
					local shareAmount = GetTeamResources(teamID, resourceName)
					local current, storage, _, _, _, shareSlider = GetTeamResources(takerID, resourceName)
					-- a taker above their share slider has no room: a negative amount would send resources back
					shareAmount = math.max(0, math.min(shareAmount, shareSlider * storage - current))
					ShareTeamResource(teamID, takerID, resourceName, shareAmount)
					taken[resourceName] = math.floor(shareAmount)
				end
				if unitsTaken > 0 or taken.metal > 0 or taken.energy > 0 then
					numTaken = numTaken + 1
					SendToUnsynced("TeamTaken", playerID, teamID, unitsTaken, taken.energy, taken.metal)
					local isAI = select(4, GetTeamInfo(teamID, false))
					local isEliminableAI = isAI and (isSinglePlayer or nullAiTeams[teamID])
					if isEliminableAI and #GetTeamUnits(teamID) == 0 then
						Spring.KillTeam(teamID) -- game_end won't eliminate an empty AI team
					end
				end
			end
		end
		if numTaken == 0 then
			SendToUnsynced("NotifyError", playerID, errorKeys.nothingToTake)
		end
	end

	function gadget:Initialize()
		gadgetHandler:AddChatAction(takeCommand, takeTeam, "Take control of units and resources from inactive players")
		if isSinglePlayer then
			gadgetHandler:RemoveCallIn("GameStart")
			gadgetHandler:RemoveCallIn("GameFrame")
			gadgetHandler:RemoveCallIn("RecvLuaMsg")
			gadgetHandler:RemoveCallIn("AllowResourceTransfer")
			gadgetHandler:RemoveCallIn("AllowUnitTransfer")
			return
		end
		updatePlayersInfo()
	end

	function gadget:Shutdown()
		gadgetHandler:RemoveChatAction(takeCommand)
	end

	function gadget:GameStart()
		updatePlayersInfo()
	end

	function gadget:GameFrame(currentFrame)
		currentGameFrame = currentFrame
		if currentFrame == 10 then
			SendToUnsynced("OnGameStart")
		end
		if currentFrame % 15 ~= 0 then
			return
		end
		updatePlayersInfo()
		updateHostedTeams(currentFrame)
	end

	function gadget:GamePaused(playerID, paused)
		gamePaused = paused
	end

	function gadget:RecvLuaMsg(msg, playerID)
		if #msg < 2 + NullAIMessageSize then
			return
		end
		local b1, b2, b3 = string.byte(msg, 1, 3)
		if b1 ~= tokenByte1 or b2 ~= tokenByte2 then
			return
		end -- invalid message
		if b3 == nullai_b1 and msg:sub(3, 2 + NullAIMessageSize) == NullAIMessage then
			local teamID = tonumber(msg:sub(2 + NullAIMessageSize + 1)) --[[@as TeamID?]]
			if
				teamID
				and not nullAiTeams[teamID]
				and select(4, GetTeamInfo(teamID, false))
				and select(3, GetAIInfo(teamID)) == playerID
			then
				nullAiTeams[teamID] = true
				playingAiTeams[teamID] = nil
				playsWithoutHost[teamID] = nil
				updatePlayersInfo()
			end
			return
		end
		if b3 == playingai_b1 and msg:sub(3, 2 + PlayingAIMessageSize) == PlayingAIMessage then
			local teamID = tonumber(msg:sub(2 + PlayingAIMessageSize + 1)) --[[@as TeamID?]]
			-- An announcement as NullAI wins, whichever comes first: a team that is meant to idle must never be played.
			if
				teamID
				and isHostedTeam[teamID]
				and not nullAiTeams[teamID]
				and select(3, GetAIInfo(teamID)) == playerID
			then
				playingAiTeams[teamID] = true
				playsWithoutHost[teamID] = isOnAISide[teamID]
			end
			return
		end
		if #msg < 2 + AFKMessageSize or b3 ~= afk_b1 or msg:sub(3, 2 + AFKMessageSize) ~= AFKMessage then
			return
		end
		local afk = tonumber(msg:sub(2 + AFKMessageSize + 1))
		local playerInfoTableEntry = playerInfoTable[playerID] or {}
		local previousPresent = playerInfoTableEntry.present
		playerInfoTableEntry.present = afk == 0
		playerInfoTable[playerID] = playerInfoTableEntry
		local name, _, spectator, _, allyTeamID, _ = GetPlayerInfo(playerID, false)
		if not spectator and name ~= nil then
			if currentGameFrame > minTimeToTake * gameSpeed then
				if previousPresent and not playerInfoTableEntry.present then
					SendToUnsynced("PlayerAFK", allyTeamID, name)
				elseif not previousPresent and playerInfoTableEntry.present then
					SendToUnsynced("PlayerReturned", allyTeamID, name)
				end
			end
		end
	end

	function gadget:AllowResourceTransfer(fromTeamID, toTeamID, restype, level)
		-- prevent resources to leak to uncontrolled teams
		return isPlayerControlled(toTeamID) or IsCheatingEnabled()
	end

	function gadget:AllowUnitTransfer(unitID, unitDefID, fromTeamID, toTeamID, capture)
		-- prevent units to be shared to uncontrolled teams
		return capture or isPlayerControlled(toTeamID) or IsCheatingEnabled()
	end
else -- UNSYNCED
	local GetLastUpdateSeconds = Spring.GetLastUpdateSeconds
	local SendLuaRulesMsg = Spring.SendLuaRulesMsg
	local GetMouseState = Spring.GetMouseState
	local GetGameSeconds = Spring.GetGameSeconds
	local GetUnitDefID = Spring.GetUnitDefID
	local GetRealBuildQueue = Spring.GetRealBuildQueue

	local min = math.min
	local max = math.max

	local lastActionTime = 0
	local timer = 0
	local updateTimer = 0
	local gameStartTime = 0
	local isIdle = true
	local updateRefreshTime = 1 --in seconds
	local initialQueueTime
	local mx, my = GetMouseState()
	local authToken = SYNCED.authTokenIdle
	local warningGiven = false

	local anonymousMode = Spring.GetModOptions().teamcolors_anonymous_mode ~= "disabled"
	local myTeamID = Spring.GetLocalTeamID()
	local myAllyTeamID = Spring.GetLocalAllyTeamID()
	local gaiaTeamID = Spring.GetGaiaTeamID()

	local isBuilder = {}
	local unitBuildSpeedTime = {}

	for unitDefID, unitDef in pairs(UnitDefs) do
		if unitDef.isBuilder then
			isBuilder[unitDefID] = true
		end
		unitBuildSpeedTime[unitDefID] = unitDef.buildTime / unitDef.buildSpeed
	end

	local function onInitialQueueTime(_, _, words)
		initialQueueTime = tonumber(words[1])
		if initialQueueTime then
			initialQueueTime = min(initialQueueTime, maxInitialQueueSlack)
		end
		return true
	end

	local function notIdle()
		lastActionTime = max(timer, lastActionTime)
		warningGiven = false
		if isIdle then
			SendLuaRulesMsg(authToken .. AFKMessage .. "0")
			isIdle = false
		end
	end

	local function onGameStart()
		if initialQueueTime then
			notIdle()
			-- allow the user to slack while initial queue is unrolling
			lastActionTime = timer + initialQueueTime
		end
		gameStartTime = timer
	end

	local function wentIdle()
		if not isIdle then
			SendLuaRulesMsg(authToken .. AFKMessage .. "1")
			isIdle = true
		end
	end

	local function notifyError(_, playerID, errorKey)
		if Script.LuaUI("GadgetMessageProxy") then
			local translationKey = "ui.idlePlayers." .. errorKey
			Spring.SendMessageToPlayer(playerID, Script.LuaUI.GadgetMessageProxy(translationKey))
		end
	end

	local function getDisplayName(playerName)
		if
			anonymousMode
			and playerName ~= Spring.GetPlayerInfo(Spring.GetLocalPlayerID(), false)
			and not Spring.GetSpectatingState()
			and not Spring.IsGameOver()
		then
			return "?????"
		else
			return playerName
		end
	end

	local function playerLagging(_, playerName)
		if Script.LuaUI("GadgetMessageProxy") then
			Spring.Echo(
				Script.LuaUI.GadgetMessageProxy("ui.idlePlayers.lagging", { name = getDisplayName(playerName) })
			)
		end
	end

	local function playerResumed(_, playerName)
		if Script.LuaUI("GadgetMessageProxy") then
			Spring.Echo(
				Script.LuaUI.GadgetMessageProxy("ui.idlePlayers.resumed", { name = getDisplayName(playerName) })
			)
		end
	end

	local function standInStarted(_, names)
		if Script.LuaUI("GadgetMessageProxy") then
			local message = Script.LuaUI.GadgetMessageProxy("ui.idlePlayers.standIn", { name = names })
			Spring.Echo("\255\225\225\255" .. message)
		end
	end

	-- same "<name> Allies: > key:params" line as game_message, so gui_chat translates it for each reader
	local function teamTaken(_, playerID, teamID, units, energy, metal)
		local takerName, _, _, _, takerAllyTeamID = Spring.GetPlayerInfo(playerID, false)
		local takenName = Spring.GetGameRulesParam("ainame_" .. teamID)
		if not takenName then
			local _, leaderID, _, isAiTeam = Spring.GetTeamInfo(teamID, false)
			if isAiTeam then
				takenName = select(2, Spring.GetAIInfo(teamID)) -- use the player name hosting the AI
			else
				takenName = leaderID and leaderID >= 0 and Spring.GetPlayerInfo(leaderID, false)
			end
		end
		if not takerName or not takenName then
			return
		end
		if takerAllyTeamID == Spring.GetLocalAllyTeamID() or Spring.GetSpectatingState() then
			Spring.SendMessageToPlayer(
				Spring.GetLocalPlayerID(),
				"<"
					.. takerName
					.. "> Allies: > ui.playersList.chat.takeTeamAmount:name="
					.. takenName
					.. ":units="
					.. units
					.. ":energy="
					.. energy
					.. ":metal="
					.. metal
			)
		end
	end

	local function playerAFK(_, allyTeamID, playerName)
		if Script.LuaUI("GadgetMessageProxy") then
			local message = Script.LuaUI.GadgetMessageProxy("ui.idlePlayers.afk", { name = getDisplayName(playerName) })
			Spring.SendMessageToAllyTeam(allyTeamID, message)
		end
	end

	local function playerReturned(_, allyTeamID, playerName)
		if Script.LuaUI("GadgetMessageProxy") then
			local message =
				Script.LuaUI.GadgetMessageProxy("ui.idlePlayers.returned", { name = getDisplayName(playerName) })
			Spring.SendMessageToAllyTeam(allyTeamID, message)
		end
	end

	function gadget:Initialize()
		if BAR.Utilities.Gametype.IsSinglePlayer() then
			gadgetHandler:AddSyncAction("NotifyError", notifyError)
			gadgetHandler:AddSyncAction("TeamTaken", teamTaken)
			gadgetHandler:RemoveCallIn("Update")
			gadgetHandler:RemoveCallIn("MousePress")
			gadgetHandler:RemoveCallIn("MouseWheel")
			gadgetHandler:RemoveCallIn("KeyPress")
			return
		end
		gadgetHandler:AddSyncAction("OnGameStart", onGameStart)
		gadgetHandler:AddSyncAction("NotifyError", notifyError)
		gadgetHandler:AddSyncAction("PlayerLagging", playerLagging)
		gadgetHandler:AddSyncAction("PlayerResumed", playerResumed)
		gadgetHandler:AddSyncAction("PlayerAFK", playerAFK)
		gadgetHandler:AddSyncAction("PlayerReturned", playerReturned)
		gadgetHandler:AddSyncAction("StandInStarted", standInStarted)
		gadgetHandler:AddSyncAction("TeamTaken", teamTaken)
		gadgetHandler:AddChatAction("initialQueueTime", onInitialQueueTime)
		notIdle()

		local myPlayerID = Spring.GetMyPlayerID()
		for _, teamID in ipairs(Spring.GetTeamList() or {}) do
			if select(4, Spring.GetTeamInfo(teamID, false)) then
				local _, _, aiHost, aiShortName = Spring.GetAIInfo(teamID)
				if aiHost == myPlayerID and aiShortName == "NullAI" then
					SendLuaRulesMsg(authToken .. NullAIMessage .. teamID)
				elseif aiHost == myPlayerID and (Spring.GetTeamLuaAI(teamID) or "") == "" then
					SendLuaRulesMsg(authToken .. PlayingAIMessage .. teamID)
				end
			end
		end
	end

	function gadget:Shutdown()
		gadgetHandler:RemoveChatAction("initialQueueTime")
		gadgetHandler:RemoveSyncAction("OnGameStart")
		gadgetHandler:RemoveSyncAction("TeamTaken")
	end

	function gadget:Update()
		local dt = GetLastUpdateSeconds()
		timer = timer + dt
		updateTimer = updateTimer + dt
		if updateTimer < updateRefreshTime then
			return
		end
		updateTimer = 0

		if checkQueueTime and GetGameSeconds() > checkQueueTime then
			local teamID = Spring.GetLocalTeamID()
			local myUnits = Spring.GetTeamUnits(teamID)
			local queueTime = 0
			for i = 1, #myUnits do
				local unitID = myUnits[i]
				local thisQueueTime = 0
				if isBuilder[GetUnitDefID(unitID)] then
					local buildQueue = GetRealBuildQueue(unitID)
					if buildQueue then
						for uDID, _ in pairs(buildQueue) do
							thisQueueTime = thisQueueTime + unitBuildSpeedTime[uDID]
						end
					end
				end
				if queueTime < thisQueueTime then
					queueTime = thisQueueTime
				end
			end
			lastActionTime = min(max(lastActionTime, timer + queueTime), gameStartTime + maxInitialQueueSlack) --treat this queue as though is was an initial queue
			checkQueueTime = nil
		end

		-- check if the mouse moved
		local x, y = GetMouseState()
		if mx ~= x or my ~= y then
			notIdle()
		end
		my = y
		mx = x

		if timer - lastActionTime > maxIdleTreshold - warningPeriod then
			if not warningGiven then
				warningGiven = true
				local spectator = Spring.GetSpectatingState()
				if not spectator then
					-- check first if user has team players... that could possibly take... and then give warning
					local teamList = Spring.GetTeamList(myAllyTeamID)
					for _, teamID in ipairs(teamList) do
						local luaAI = Spring.GetTeamLuaAI(teamID)
						local _, leader, isDead, isAiTeam, side, allyTeamID, incomeMultiplier, customTeamKeys =
							Spring.GetTeamInfo(teamID, false)
						if
							Script.LuaUI("GadgetMessageProxy")
							and teamID ~= myTeamID
							and teamID ~= gaiaTeamID
							and not isDead
							and not isAiTeam
							and (not luaAI or luaAI == "")
							and Spring.GetTeamRulesParam(teamID, "numActivePlayers") > 0
						then
							Spring.Echo("\255\255\166\166" .. Script.LuaUI.GadgetMessageProxy("ui.idlePlayers.warning"))
							break
						end
					end
				end
			elseif timer - lastActionTime > maxIdleTreshold then
				wentIdle()
			end
		end
	end

	function gadget:MousePress()
		notIdle()
	end

	function gadget:MouseWheel()
		notIdle()
	end

	function gadget:KeyPress()
		notIdle()
	end
end
