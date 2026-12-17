-- API poisoning and user widget wrapping for anonymous gameplay, generally FFA.

local string_byte = string.byte
local string_find = string.find
local string_gsub = string.gsub
local string_lower = string.lower
local string_match = string.match
local string_sub = string.sub
local table_sort = table.sort

local spGetConsoleBuffer = Spring.GetConsoleBuffer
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
local spSendCommands = Spring.SendCommands
local spSendMessage = Spring.SendMessage
local spSendMessageToAllyTeam = Spring.SendMessageToAllyTeam
local spSendMessageToPlayer = Spring.SendMessageToPlayer
local spSendMessageToSpectators = Spring.SendMessageToSpectators
local spSendMessageToTeam = Spring.SendMessageToTeam

local ANONYMOUS_NAME = "?????"
local COLORCODE_WHITE = "\255\255\255\255"
local TOOLTIP_AI_LIST_SEP = ", AI: "
local CHAT_NAME_BRACKETS = { ["<"] = "> ", ["["] = "] " }

local localPlayerID = Spring.GetLocalPlayerID()
local localPlayerName = spGetPlayerInfo(localPlayerID, false)

local function isAnonymous()
	return not (spGetSpectatingState() or spIsGameOver())
end

local function anonymizeTooltipLine(line)
	local color = ""
	if string_sub(line, 1, #COLORCODE_WHITE) == COLORCODE_WHITE then
		color, line = COLORCODE_WHITE, string_sub(line, #COLORCODE_WHITE + 1)
	end
	local playerIDs = spGetPlayerList() ---@as PlayerID[]
	for _, playerID in ipairs(playerIDs) do
		if playerID ~= localPlayerID then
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
			if tonumber(playerID) ~= localPlayerID then
				return ANONYMOUS_NAME
			end
		end)
	)
end

local function getPlayerNamesLongestFirst()
	local names = {}
	local playerIDs = spGetPlayerList() ---@as PlayerID[]
	for _, playerID in ipairs(playerIDs) do
		local name = spGetPlayerInfo(playerID, false)
		if name ~= "" then
			names[#names + 1] = name
		end
	end
	table_sort(names, function(a, b)
		return #a > #b
	end)
	return names
end

local function isFullWord(text, first, last)
	local afterColorCode = first > 4 and string_byte(text, first - 4) == 255
	local startsWord = afterColorCode or not string_find(string_sub(text, first - 1, first), "^[%w_][%w_]$")
	local endsWord = not string_find(string_sub(text, last, last + 1), "^[%w_][%w_]$")
	return startsWord and endsWord
end

local function anonymizeNamesInText(text, names)
	for _, name in ipairs(names) do
		if name ~= localPlayerName then
			local namePattern = "()" .. string_gsub(name, "%W", "%%%0") .. "()"
			text = string_gsub(text, namePattern, function(first, nextPosition)
				if isFullWord(text, first, nextPosition - 1) then
					return ANONYMOUS_NAME
				end
			end)
		end
	end
	return text
end

local function consoleLine(line)
	if not isAnonymous() then
		return line
	end
	local names = getPlayerNamesLongestFirst()
	local bracket = string_sub(line, 1, 1)
	local closing = CHAT_NAME_BRACKETS[bracket]
	if closing then
		for _, name in ipairs(names) do
			local speaker = bracket .. name .. closing
			if string_sub(line, 1, #speaker) == speaker then
				local message = string_sub(line, #speaker + 1)
				-- Gadgets send messages to translate, with names in them, as a player's chat.
				if string_find(message, "> ui.", 1, true) then
					message = anonymizeNamesInText(message, names)
				end
				if name ~= localPlayerName then
					speaker = bracket .. ANONYMOUS_NAME .. closing
				end
				return speaker .. message
			end
		end
	end
	return anonymizeNamesInText(line, names)
end

local function isIdentifyingCommand(command)
	if not isAnonymous() then
		return false
	end
	local text = string_gsub(string_lower(command), "^@[^@]*@", "") -- required and forced modifier keys
	local name, arguments = string_match(text, "^%s*(%S+)%s*(.-)%s*$")
	---@cast arguments string
	if name == "info" then
		return arguments ~= "0"
	elseif name == "bind" then
		return string_find(arguments, "%f[%w_]info%f[^%w_]") ~= nil
			or string_find(arguments, "%f[%w_]sharedialog%f[^%w_]") ~= nil
	end
	return name == "sharedialog"
end

---ANONYMOUS MODE: Masks information on other players before and during gameplay.
Spring.GetPlayerInfo = function(playerID, getPlayerOpts)
	if playerID == localPlayerID or not isAnonymous() then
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
			if entry[2] ~= localPlayerID then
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
	if playerID == localPlayerID or playerID == -1 or not isAnonymous() then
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
		return (string_gsub(tooltip, "[^\n]+", anonymizeTooltipLine))
	end
	return tooltip
end

---ANONYMOUS MODE: Masks player names in past console lines.
Spring.GetConsoleBuffer = function(...)
	local buffer = spGetConsoleBuffer(...) ---@as table[]
	for _, entry in ipairs(buffer) do
		entry.text = consoleLine(entry.text)
	end
	return buffer
end

---ANONYMOUS MODE: Disabled so many teams using one color cannot be distinguished.
Spring.SetTeamColor = function(teamID, r, g, b)
	if not isAnonymous() then
		spSetTeamColor(teamID, r, g, b)
	end
end

---ANONYMOUS MODE: Drops commands that show player names next to their teams.
Spring.SendCommands = function(...)
	local commands = type((...)) == "table" and (...) or { ... }
	local allowed = {}
	for _, command in pairs(commands) do
		if type(command) == "string" and not isIdentifyingCommand(command) then
			allowed[#allowed + 1] = command
		end
	end
	spSendCommands(allowed)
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

return {
	ConsoleLine = consoleLine,
	IsIdentifyingCommand = isIdentifyingCommand,
}
