function widget:GetInfo()
	return {
		name = "Player Status Notifications",
		desc = "Sends player status events to the Notification Widget",
		author = "Damgam",
		date = "2025",
		layer = 5,
		enabled = true, --  loaded by default?
	}
end

if BAR.Utilities.Gametype.IsSinglePlayer() then
	return
end

-- Localized Spring API for performance
local spGetSpectatingState = Spring.GetSpectatingState
local spGetPlayerInfo = Spring.GetPlayerInfo
local spGetLocalAllyTeamID = Spring.GetLocalAllyTeamID
local spGetLocalTeamID = Spring.GetLocalTeamID

local gameOver = false
local lockPlayerID

PlayersInformationMemory = {}

local function notify(event, forceplay)
	if WG.notifications then -- (the Notifications widget can be off)
		WG.notifications.queueNotification(event, forceplay)
	end
end

function UpdatePlayerData(playerID)
	if playerID then
		local playerName = select(1, spGetPlayerInfo(playerID))
		--spEcho("Player Changed", playerID, playerName)

		if not PlayersInformationMemory[playerName] then
			PlayersInformationMemory[playerName] = {}
		end

		PlayersInformationMemory[playerName].id = playerID
		PlayersInformationMemory[playerName].spectator = select(3, spGetPlayerInfo(playerID))
		PlayersInformationMemory[playerName].teamID = select(4, spGetPlayerInfo(playerID))
		PlayersInformationMemory[playerName].allyTeamID = select(5, spGetPlayerInfo(playerID))
		PlayersInformationMemory[playerName].ping = select(6, spGetPlayerInfo(playerID))
	end
end

function ComparePlayerData(playerID)
	if playerID then
		local Differences = {}

		local playerName = select(1, spGetPlayerInfo(playerID))

		local id = playerID
		local spectator = select(3, spGetPlayerInfo(playerID))
		local teamID = select(4, spGetPlayerInfo(playerID))
		local allyTeamID = select(5, spGetPlayerInfo(playerID))
		local ping = select(6, spGetPlayerInfo(playerID))

		if id ~= PlayersInformationMemory[playerName].id then
			Differences.id = true
		end
		if spectator ~= PlayersInformationMemory[playerName].spectator then
			Differences.spectator = spectator
		end
		if teamID ~= PlayersInformationMemory[playerName].teamID then
			Differences.teamID = teamID
		end
		if allyTeamID ~= PlayersInformationMemory[playerName].allyTeamID then
			Differences.allyteamid = allyTeamID
		end
		if ping then
			Differences.ping = ping
		end

		return Differences
	end
	return {}
end

UpdateTimer = 0
function widget:Update(dt)
	UpdateTimer = UpdateTimer + dt
	if UpdateTimer >= 1 and not gameOver and Spring.GetGameFrame() > 90 then
		UpdateTimer = UpdateTimer - 1
		if WG.lockcamera and WG.lockcamera.GetPlayerID ~= nil then
			lockPlayerID = WG.lockcamera.GetPlayerID()
		end
		for playerName, data in pairs(PlayersInformationMemory) do
			local ping = select(6, spGetPlayerInfo(data.id))
			if ping and (ping > 5 or ping == 0) and not PlayersInformationMemory[playerName].timingout then
				if
					not PlayersInformationMemory[playerName].spectator
					and not PlayersInformationMemory[playerName].resigned
				then
					if
						(spGetSpectatingState() and lockPlayerID == nil)
						or PlayersInformationMemory[playerName].teamID == spGetLocalTeamID()
					then
						notify("NeutralPlayerLagging", true)
					elseif PlayersInformationMemory[playerName].allyTeamID == spGetLocalAllyTeamID() then
						notify("TeammateLagging", true)
					else
						notify("EnemyPlayerLagging", true)
					end
				end
				PlayersInformationMemory[playerName].timingout = true
			elseif
				ping
				and ping <= 2
				and ping > 0
				and PlayersInformationMemory[playerName].timingout
				and not PlayersInformationMemory[playerName].hasDisconnected
			then
				if
					not PlayersInformationMemory[playerName].spectator
					and not PlayersInformationMemory[playerName].resigned
				then
					if
						(spGetSpectatingState() and lockPlayerID == nil)
						or PlayersInformationMemory[playerName].teamID == spGetLocalTeamID()
					then
						notify("NeutralPlayerCaughtUp", true)
					elseif PlayersInformationMemory[playerName].allyTeamID == spGetLocalAllyTeamID() then
						notify("TeammateCaughtUp", true)
					else
						notify("EnemyPlayerCaughtUp", true)
					end
				end
				PlayersInformationMemory[playerName].timingout = false
			end
		end
	end
end

function widget:Initialize()
	local players = Spring.GetPlayerList()
	for i = 1, #players do
		UpdatePlayerData(players[i])
	end
end

function widget:PlayerChanged(playerID)
	if playerID and not gameOver then
		local playerName = select(1, spGetPlayerInfo(playerID))
		local Differences = {}
		if PlayersInformationMemory[playerName] then
			Differences = ComparePlayerData(playerID)

			if not PlayersInformationMemory[playerName].resigned then
				if Differences.spectator then
					if
						(spGetSpectatingState() and lockPlayerID == nil)
						or PlayersInformationMemory[playerName].teamID == spGetLocalTeamID()
					then
						notify("NeutralPlayerResigned", true)
					elseif PlayersInformationMemory[playerName].allyTeamID == spGetLocalAllyTeamID() then
						notify("TeammateResigned", true)
					else
						notify("EnemyPlayerResigned", true)
					end
					PlayersInformationMemory[playerName].resigned = true
				end
				if
					PlayersInformationMemory[playerName].hasDisconnected
					and not (Differences.spectator or PlayersInformationMemory[playerName].spectator)
				then
					if
						(spGetSpectatingState() and lockPlayerID == nil)
						or PlayersInformationMemory[playerName].teamID == spGetLocalTeamID()
					then
						notify("NeutralPlayerReconnected", true)
					elseif PlayersInformationMemory[playerName].allyTeamID == spGetLocalAllyTeamID() then
						notify("TeammateReconnected", true)
					else
						notify("EnemyPlayerReconnected", true)
					end
					PlayersInformationMemory[playerName].hasDisconnected = false
				end
			end
		end

		UpdatePlayerData(playerID)
	end
end

function widget:PlayerRemoved(playerID)
	if playerID and not gameOver then
		local playerName = select(1, spGetPlayerInfo(playerID))
		--local Differences = {}
		if PlayersInformationMemory[playerName] then
			--Differences = ComparePlayerData(playerID)

			if
				not PlayersInformationMemory[playerName].spectator
				and not PlayersInformationMemory[playerName].resigned
			then
				if PlayersInformationMemory[playerName].timingout then
					if
						(spGetSpectatingState() and lockPlayerID == nil)
						or PlayersInformationMemory[playerName].teamID == spGetLocalTeamID()
					then
						notify("NeutralPlayerTimedout", true)
					elseif PlayersInformationMemory[playerName].allyTeamID == spGetLocalAllyTeamID() then
						notify("TeammateTimedout", true)
					else
						notify("EnemyPlayerTimedout", true)
					end
				else
					if
						(spGetSpectatingState() and lockPlayerID == nil)
						or PlayersInformationMemory[playerName].teamID == spGetLocalTeamID()
					then
						notify("NeutralPlayerDisconnected", true)
					elseif PlayersInformationMemory[playerName].allyTeamID == spGetLocalAllyTeamID() then
						notify("TeammateDisconnected", true)
					else
						notify("EnemyPlayerDisconnected", true)
					end
				end
				PlayersInformationMemory[playerName].hasDisconnected = true
			end
		end

		UpdatePlayerData(playerID)
	end
end

function widget:GameOver(winningAllyTeams)
	gameOver = true
end
