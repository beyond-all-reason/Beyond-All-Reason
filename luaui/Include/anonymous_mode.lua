-- API poisoning and user widget wrapping for anonymous gameplay, generally FFA.

local string_gsub = string.gsub
local string_sub = string.sub
local table_sort = table.sort

local spGetCurrentTooltip = Spring.GetCurrentTooltip
local spGetPlayerInfo = Spring.GetPlayerInfo
local spGetPlayerList = Spring.GetPlayerList
local spGetPlayerRoster = Spring.GetPlayerRoster
local spGetPlayerTraffic = Spring.GetPlayerTraffic
local spGetSpectatingState = Spring.GetSpectatingState
local spGetTeamColor = Spring.GetTeamColor
local spGetTeamOrigColor = Spring.GetTeamOrigColor
local spSetTeamColor = Spring.SetTeamColor
local spIsGameOver = Spring.IsGameOver
local spSendMessage = Spring.SendMessage
local spSendMessageToAllyTeam = Spring.SendMessageToAllyTeam
local spSendMessageToPlayer = Spring.SendMessageToPlayer
local spSendMessageToSpectators = Spring.SendMessageToSpectators
local spSendMessageToTeam = Spring.SendMessageToTeam

local ANONYMOUS_NAME = "?????"
local COLORCODE_WHITE = "\255\255\255\255"
local TOOLTIP_AI_LIST_SEP = ", AI: "

local myPlayerID = Spring.GetMyPlayerID()

local function isAnonymous()
	return not (spGetSpectatingState() or spIsGameOver())
end

local function anonymizePlayerNames(line)
	local color = ""
	if string_sub(line, 1, #COLORCODE_WHITE) == COLORCODE_WHITE then
		color, line = COLORCODE_WHITE, string_sub(line, #COLORCODE_WHITE + 1)
	end
	local playerIDs = spGetPlayerList() ---@as PlayerID[]
	for _, playerID in ipairs(playerIDs) do
		if playerID ~= myPlayerID then
			local name = spGetPlayerInfo(playerID, false)
			local rest = string_sub(line, #name + 1)
			if
				string_sub(line, 1, #name) == name
				and (rest == "" or string_sub(rest, 1, #TOOLTIP_AI_LIST_SEP) == TOOLTIP_AI_LIST_SEP)
			then
				return color .. ANONYMOUS_NAME .. rest
			end
		end
	end
end

local function anonymizePlayerTags(message)
	if not isAnonymous() then
		return message
	end
	return (
		string_gsub(message, "<PLAYER([^>]*)>", function(playerID)
			if tonumber(playerID) ~= myPlayerID then
				return ANONYMOUS_NAME
			end
		end)
	)
end

---ANONYMOUS MODE: Masks information on other players before and during gameplay.
Spring.GetPlayerInfo = function(playerID, getPlayerOpts)
	if playerID == myPlayerID or not isAnonymous() then
		return spGetPlayerInfo(playerID, getPlayerOpts)
	end
	local name, active, spectator, teamID, allyTeamID, _, _, _, _, hasSkirmishAIs, _, desynced =
		spGetPlayerInfo(playerID, false)
	if name == nil then
		return
	end
	local noPlayerOptions = getPlayerOpts ~= false and {} or nil
	return ANONYMOUS_NAME, active, spectator, teamID, allyTeamID, 0, 0, "", 0, hasSkirmishAIs, noPlayerOptions, desynced
end

---ANONYMOUS MODE: Returns the roster shuffled.
Spring.GetPlayerRoster = function(...)
	local roster = spGetPlayerRoster(...) ---@as table[]
	if isAnonymous() then
		for _, entry in ipairs(roster) do
			if entry[2] ~= myPlayerID then
				entry[1], entry[6], entry[7] = ANONYMOUS_NAME, 0, 0
			end
		end
		-- For now: shuffle deterministically via playerID. Should improve.
		table_sort(roster, function(a, b)
			return a[2] < b[2]
		end)
	end
	return roster
end

---ANONYMOUS MODE: Returns a nonsense value whether a player has sent chat packets or not.
Spring.GetPlayerTraffic = function(playerID, packetID)
	if playerID == myPlayerID or playerID == -1 or not isAnonymous() then
		return spGetPlayerTraffic(playerID, packetID)
	end
	return -1
end

---ANONYMOUS MODE: Gets the team's current color.
Spring.GetTeamOrigColor = function(teamID)
	if isAnonymous() then
		return spGetTeamColor(teamID)
	end
	return spGetTeamOrigColor(teamID)
end

---ANONYMOUS MODE: Masks player names in the tooltip but partially identifies an AI.
Spring.GetCurrentTooltip = function()
	local tooltip = spGetCurrentTooltip()
	if isAnonymous() then
		return (string_gsub(tooltip, "[^\n]+", anonymizePlayerNames))
	end
	return tooltip
end

---ANONYMOUS MODE: Disabled so many teams using one color cannot be distinguished.
Spring.SetTeamColor = function(teamID, r, g, b)
	if not isAnonymous() then
		spSetTeamColor(teamID, r, g, b)
	end
end

---ANONYMOUS MODE: Strips player tags from the message.
Spring.SendMessage = function(message)
	spSendMessage(anonymizePlayerTags(message))
end

---ANONYMOUS MODE: Strips player tags from the message.
Spring.SendMessageToPlayer = function(playerID, message)
	spSendMessageToPlayer(playerID, anonymizePlayerTags(message))
end

---ANONYMOUS MODE: Strips player tags from the message.
Spring.SendMessageToTeam = function(teamID, message)
	spSendMessageToTeam(teamID, anonymizePlayerTags(message))
end

---ANONYMOUS MODE: Strips player tags from the message.
Spring.SendMessageToAllyTeam = function(allyTeamID, message)
	spSendMessageToAllyTeam(allyTeamID, anonymizePlayerTags(message))
end

---ANONYMOUS MODE: Strips player tags from the message.
Spring.SendMessageToSpectators = function(message)
	spSendMessageToSpectators(anonymizePlayerTags(message))
end
