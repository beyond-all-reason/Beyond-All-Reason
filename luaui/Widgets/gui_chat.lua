local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Chat",
		desc = "chat/console (do /clearconsole to wipe history)",
		author = "Floris",
		date = "May 2021",
		license = "GNU GPL, v2 or later",
		layer = -95000,
		enabled = true,
		handler = true,
		modalExempt = true, -- chat stays readable and usable while a window is open
		component = "chat",
		hidesItself = true, -- hidden, its input line still opens: Enter would else reach the engine's prompt
	}
end

-- Forward declarations to avoid upvalue limit (200 max per function)
local drawGameTime, drawConsoleLine, drawChatLine, drawChatInputCursor, drawChatInput, drawUi, drawTextInput

-- Localized functions for performance
local mathFloor = math.floor
local mathMin = math.min

-- Localized Spring API for performance
local spGetMyTeamID = Spring.GetLocalTeamID
local spGetMouseState = Spring.GetMouseState
local spEcho = Spring.Echo
local spGetSpectatingState = Spring.GetSpectatingState
local spGetActiveCommand = Spring.GetActiveCommand

local LineTypes = {
	Console = -1,
	Player = 1,
	Spectator = 2,
	Mapmark = 3,
	Battleroom = 4,
	System = 5,
}

local ChatEmoji = require("luaui/Include/chat_emoji")
local badWords = require("luaui/configs/badwords")
local utf8 = require("common/luaUtilities/utf8")

local L_DEPRECATED = LOG.DEPRECATED
local isDevSingle = (BAR.Utilities.IsDevMode() and BAR.Utilities.Gametype.IsSinglePlayer())

-- Configuration consolidated into table to reduce local variable count
local vsx, vsy = gl.GetViewSizes()
local config = {
	showHistoryWhenChatInput = true,
	showHistoryWhenCtrlShift = true,
	enableShortcutClick = true,
	posY = 0.81,
	posX = 0.3,
	posX2 = 0.74,
	charSize = 21 - (3.5 * ((vsx / vsy) - 1.78)),
	consoleFontSizeMult = 0.85,
	maxLines = 5,
	maxConsoleLines = 2,
	maxLinesScrollFull = 16,
	maxLinesScrollChatInput = 9,
	lineHeightMult = 1.36,
	lineTTL = 40,
	consoleLineCleanupTarget = BAR.Utilities.IsDevMode() and 1200 or 400,
	orgLineCleanupTarget = BAR.Utilities.IsDevMode() and 1400 or 600,
	backgroundOpacity = 0.25,
	handleTextInput = true,
	maxTextInputChars = 127,
	inputButton = true,
	allowMultiAutocomplete = true,
	allowMultiAutocompleteMax = BAR.Utilities.IsDevMode() and 18 or 12,
	soundErrorsLimit = BAR.Utilities.IsDevMode() and 999 or 10,
	ui_scale = Spring.GetConfigFloat("ui_scale", 1),
	ui_opacity = Spring.GetConfigFloat("ui_opacity", 0.7),
	widgetScale = 1,
	maxLinesScroll = 16, -- maxLinesScrollFull
	hide = false,
	fontsizeMult = 1,
	scrollingPosY = 0.66,
	consolePosY = 0.9,
	hideSpecChat = (Spring.GetConfigInt("HideSpecChat", 0) == 1),
	hideSpecChatPlayer = (Spring.GetConfigInt("HideSpecChatPlayer", 1) == 1),
	playSound = true,
	sndChatFile = "beep4",
	sndChatFileVolume = 0.55,
}

-- Mutable config values (can be changed at runtime and saved)
local maxConsoleLines = config.maxConsoleLines
local fontsizeMult = config.fontsizeMult
local backgroundOpacity = config.backgroundOpacity
local handleTextInput = config.handleTextInput
local inputButton = config.inputButton
local hide = config.hide
local showHistoryWhenChatInput = config.showHistoryWhenChatInput
local showHistoryWhenCtrlShift = config.showHistoryWhenCtrlShift
local enableShortcutClick = config.enableShortcutClick

-- Access config/state/colors/layout via tables to stay under 200 locals
local usedFontSize = config.charSize * config.widgetScale * config.fontsizeMult
local usedConsoleFontSize = usedFontSize * config.consoleFontSizeMult

-- Essential config aliases (most frequently accessed)
local posY, posX, maxLines = config.posY, config.posX, config.maxLines
local lineHeightMult, hideSpecChat, hideSpecChatPlayer =
	config.lineHeightMult, config.hideSpecChat, config.hideSpecChatPlayer
local consoleFontSizeMult, posX2 = config.consoleFontSizeMult, config.posX2
local ui_scale, ui_opacity, lineHeight =
	config.ui_scale, config.ui_opacity, mathFloor(usedFontSize * config.lineHeightMult)
local consoleLineHeight = mathFloor(usedConsoleFontSize * config.lineHeightMult)
local orgLineCleanupTarget, maxTextInputChars = config.orgLineCleanupTarget, config.maxTextInputChars
local allowMultiAutocomplete, allowMultiAutocompleteMax, maxLinesScrollFull =
	config.allowMultiAutocomplete, config.allowMultiAutocompleteMax, config.maxLinesScrollFull
local lineTTL, consoleLineCleanupTarget, soundErrorsLimit =
	config.lineTTL, config.consoleLineCleanupTarget, config.soundErrorsLimit
local maxLinesScrollChatInput = config.maxLinesScrollChatInput
local maxLinesScroll = config.maxLinesScroll
local scrollingPosY = config.scrollingPosY

-- Color configuration (keep local for performance)
local colorOther, colorAlly, colorSpec, colorSpecName = { 1, 1, 1 }, { 0, 1, 0 }, { 1, 1, 0 }, { 1, 1, 1 }
local colorOtherAlly, colorGame, colorConsole = { 1, 0.7, 0.45 }, { 0.4, 1, 1 }, { 0.85, 0.85, 0.85 }
local msgColor, msgHighlightColor = "\255\180\180\180", "\255\215\215\215"
local metalColor, metalValueColor = "\255\233\233\233", "\255\255\255\255"
local energyColor, energyValueColor = "\255\255\255\180", "\255\255\255\140"
local chatSeparator, pointSeparator = "\255\210\210\210:", "\255\255\255\255*"
local colorSpecStr, colorAllyStr, colorOtherAllyStr, colorGameStr, colorConsoleStr = "", "", "", "", ""

-- Layout (keep local for performance)
local maxPlayernameWidth, lineSpaceWidth, backgroundPadding = 50, 24 * config.widgetScale, usedFontSize
local channelTagSize = 0.72

-- State tables to reduce local variable count
local state = {
	i18nStrings = {},
	orgLines = {},
	chatLines = {},
	consoleLines = {},
	ignoredAccounts = {},
	activationArea = { 0, 0, 0, 0 },
	consoleActivationArea = { 0, 0, 0, 0 },
	currentChatLine = 0,
	currentConsoleLine = 0,
	gadgetPaused = false,
	historyMode = false,
	prevCurrentConsoleLine = -1,
	prevCurrentChatLine = -1,
	prevHistoryMode = false,
	displayedChatLines = 0,
	lastMapmarkCoords = nil,
	lastUnitShare = nil,
	lastLineUnitShare = nil,
	expectedLines = {},
	-- chat/console lines are drawn into a texture (uiTex) and only redrawn when what they show changes
	uiDirty = true, ---@type boolean
	uiShown = false, ---@type boolean
	uiExpiry = math.huge,
	uiBuildTime = 0.0,
	uiTextLeft = math.huge,
	uiTextRight = 0.0,
	gameFrameHappened = false,
	deferredDrawWork = false,
	skipOptionalDrawWork = false,
	myName = Spring.GetPlayerInfo(Spring.GetLocalPlayerID(), false),
	mySpec = spGetSpectatingState(),
	myTeamID = spGetMyTeamID(),
	myAllyTeamID = Spring.GetLocalAllyTeamID(),
	font = nil,
	font2 = nil,
	font3 = nil,
	chobbyInterface = nil,
	hovering = nil,
	RectRound = nil,
	UiElement = nil,
	UiSelectHighlight = nil,
	UiScroller = nil,
	elementCorner = nil,
	elementPadding = nil,
	elementMargin = nil,
	prevGameID = nil,
	prevOrgLines = nil,
	gameOver = false,
	serverGone = false --[[@as boolean]], -- after game over: chat reaches nobody anymore
	serverTraffic = -1,
	serverSilence = 0,
	textInputDlist = nil,
	updateTextInputDlist = true,
	textCursorRect = nil,
	showTextInput = false,
	inputText = "",
	inputTextPosition = 0,
	inputSelectionStart = nil,
	cursorBlinkTimer = 0,
	cursorBlinkDuration = 1,
	inputMode = nil,
	inputModeBeforeLabel = nil,
	mapmarkWorldX = nil,
	mapmarkWorldY = nil,
	mapmarkWorldZ = nil,
	mapmarkTriggerKey = nil,
	mapmarkTriggerScanCode = nil,
	mapmarkTriggerDown = false,
	mapmarkTextInputPending = false,
	mapmarkAwaitingFreshKeyPress = false,
	mapmarkTriggerIdentityCaptured = false,
	mapmarkPressedKeys = nil,
	mapmarkPressedScans = nil,
	mapmarkHistoryDraftIndex = nil,
	mapmarkHistoryDraft = nil,
	mapDrawActive = false,
	mapDrawKey = nil,
	mapDrawScanCode = nil,
	mapDrawLastX = nil,
	mapDrawLastZ = nil,
	mapDrawLastTime = 0,
	mapDrawLastLeftClickTime = 0,
	inputTextInsertActive = false,
	minimapViewportY = select(4, Spring.GetViewGeometry()),
	minimapToWorld = require("luaui/Include/minimap_utils").minimapToWorld,
	inputHistory = {},
	inputHistoryCurrent = 0,
	inputButtonRect = nil,
	emojiButtonRect = nil,
	emojiPickerRect = nil,
	emojiPickerOpen = false,
	emojiPickerItemSize = 0,
	emojiPickerColumns = 0,
	emojiPickerPadding = 0,
	emojiPickerPressFromButton = false,
	emojiPickerOpenBeforePress = false,
	autocompleteWords = {},
	autocompleteInfoText = nil,
	autocompleteDisplayPrefix = nil,
	prevAutocompleteLetters = nil,
	scrolling = false,
}

-- Essential state aliases (heavily accessed - keep as locals)
local i18nStrings, orgLines, chatLines, consoleLines =
	state.i18nStrings, state.orgLines, state.chatLines, state.consoleLines
local activationArea, font = state.activationArea, state.font
local showTextInput, inputText, cursorBlinkTimer, cursorBlinkDuration = false, "", 0, 1
local inputSelectionStart = nil
local inputMode, inputHistory, autocompleteWords, prevAutocompleteLetters = nil, {}, {}, nil
local scrolling, playSound, sndChatFile, sndChatFileVolume =
	false, config.playSound, config.sndChatFile, config.sndChatFileVolume
local myName, mySpec = state.myName, state.mySpec
local displayedChatLines = state.displayedChatLines
local currentChatLine, currentConsoleLine = state.currentChatLine, state.currentConsoleLine
local historyMode = state.historyMode
local prevCurrentChatLine, prevCurrentConsoleLine, prevHistoryMode =
	state.prevCurrentChatLine, state.prevCurrentConsoleLine, state.prevHistoryMode
local gameOver = state.gameOver
local prevGameID, prevOrgLines = state.prevGameID, state.prevOrgLines
local ignoredAccounts = state.ignoredAccounts
local emojiAutocompleteAliases = ChatEmoji.GetAutocompleteAliases()
state.emojiButtonTexture = ChatEmoji.GetImagePath("slight_smile")

local anonymousMode = Spring.GetModOptions().teamcolors_anonymous_mode
local anonymousTeamColor = {
	Spring.GetConfigInt("anonymousColorR", 255) / 255,
	Spring.GetConfigInt("anonymousColorG", 0) / 255,
	Spring.GetConfigInt("anonymousColorB", 0) / 255,
}

-- Keep only essential locals for GL/Spring/strings (heavily used in loops)
local glPopMatrix, glPushMatrix, glDeleteList, glCreateList, glCallList, glTranslate, glColor =
	gl.PopMatrix, gl.PushMatrix, gl.DeleteList, gl.CreateList, gl.CallList, gl.Translate, gl.Color
local string_lines, schar, slen, ssub, sfind = string.lines, string.char, string.len, string.sub, string.find
local math_isInRect, floor, clock = math.isInRect, mathFloor, os.clock
local spGetTeamColor, spGetPlayerInfo, spPlaySoundFile = Spring.GetTeamColor, Spring.GetPlayerInfo, Spring.PlaySoundFile
local spGetGameFrame, spGetTeamInfo = Spring.GetGameFrame, Spring.GetTeamInfo
local ColorString, ColorIsDark =
	BAR.Utilities and BAR.Utilities.Color and BAR.Utilities.Color.ToString,
	BAR.Utilities and BAR.Utilities.Color and BAR.Utilities.Color.ColorIsDark

local soundErrors = {}
local teamNames = {} -- engine names, as playernames is keyed

-- Map points and unit shares: the engine delivers their console line later, so what a click on it needs waits here,
-- by the line's text. A line that never comes is dropped after a while.
function state.expectLine(line, data)
	local now = clock()
	for text, waiting in pairs(state.expectedLines) do
		if now - waiting[#waiting].time > 10 then
			state.expectedLines[text] = nil
		end
	end
	local waiting = state.expectedLines[line] or {}
	waiting[#waiting + 1] = { data = data, time = now }
	state.expectedLines[line] = waiting
end

function state.takeExpectedLine(line)
	local waiting = state.expectedLines[line]
	if not waiting then
		return nil
	end
	local expected = table.remove(waiting, 1)
	if not waiting[1] then
		state.expectedLines[line] = nil
	end
	return expected.data
end

-- Filter color codes and control characters from player input to prevent injection
-- Based on engine TextWrap.h constants
local function stripColorCodes(text)
	local result = text
	-- Remove color codes and control characters according to Spring's TextWrap.h:
	-- ColorCodeIndicator (0xFF / \255) - followed by 3 bytes RGB
	result = result:gsub("\255...", "")
	result = result:gsub("\255", "") -- ÿ
	result = result:gsub("ÿ", "") -- ÿ
	-- ColorCodeIndicatorEx (0xFE / \254) - followed by 8 bytes RGBA + outline RGBA
	result = result:gsub("\254........", "")
	result = result:gsub("\254", "") -- þ
	result = result:gsub("þ", "") -- þ
	-- ColorResetIndicator (0x08 / \008) - reset to default color
	result = result:gsub("\008", "")
	-- SetColorIndicator (0x01 / \001) - followed by 3 bytes RGB (legacy)
	result = result:gsub("\001...", "")
	-- Also strip any remaining standalone control characters that might affect rendering
	result = result:gsub("\001", "") -- SOH
	return result
end

-- Helper function to cleanup line tables when they grow too large
local function cleanupLineTable(prevTable, maxLines)
	local newTable = {}
	local start = #prevTable - maxLines
	for i = 1, maxLines do
		newTable[i] = prevTable[start + i]
	end
	return newTable
end

local autocompleteCommands = {}

local autocompleteCommandRefs = {}
local autocompleteCommandSources = {
	engine = {},
	widget = {},
	synced = {},
	unsynced = {},
}
local autocompleteGivecatFilters = {
	descriptions = {},
	configParams = {},
	unitCodenameCommands = {
		give = true,
		givecat = true,
		removeunitdef = true,
		spawnunitexplosion = true,
		benchmark = true,
		fightertest = true,
		buildicon = true,
		buildicons = true,
		buildblock = true,
		buildunblock = true,
	},
}

local function formatAutocompleteCommand(source, cmd)
	if source == "synced" or source == "unsynced" then
		return "luarules " .. cmd
	end
	return cmd
end

local function addAutocompleteCommand(source, cmd)
	local sourceCommands = autocompleteCommandSources[source]
	if not sourceCommands or sourceCommands[cmd] or type(cmd) ~= "string" or cmd == "" then
		return
	end
	sourceCommands[cmd] = true
	local displayCmd = formatAutocompleteCommand(source, cmd)
	local refCount = autocompleteCommandRefs[displayCmd] or 0
	if refCount == 0 then
		autocompleteCommands[#autocompleteCommands + 1] = displayCmd
	end
	autocompleteCommandRefs[displayCmd] = refCount + 1
end

local function removeAutocompleteCommand(source, cmd)
	local sourceCommands = autocompleteCommandSources[source]
	if not sourceCommands or not sourceCommands[cmd] then
		return
	end
	sourceCommands[cmd] = nil
	local displayCmd = formatAutocompleteCommand(source, cmd)
	local refCount = (autocompleteCommandRefs[displayCmd] or 0) - 1
	if refCount > 0 then
		autocompleteCommandRefs[displayCmd] = refCount
		return
	end
	autocompleteCommandRefs[displayCmd] = nil
	for i = 1, #autocompleteCommands do
		if autocompleteCommands[i] == displayCmd then
			table.remove(autocompleteCommands, i)
			break
		end
	end
end

local function clearAutocompleteSource(source)
	local sourceCommands = autocompleteCommandSources[source]
	if not sourceCommands then
		return
	end
	for cmd in pairs(sourceCommands) do
		removeAutocompleteCommand(source, cmd)
	end
end

function state.applyAutocompleteCommandSnapshot(source, payload)
	local sourceCommands = autocompleteCommandSources[source]
	if not sourceCommands then
		return
	end
	local commands = {}
	local pos = 1
	local payloadLen = slen(payload)
	while pos <= payloadLen do
		local sepStart, sepEnd = sfind(payload, ":", pos, true)
		if not sepStart then
			return
		end
		local cmdLen = tonumber(ssub(payload, pos, sepStart - 1))
		if not cmdLen or cmdLen < 0 then
			return
		end
		local cmdStart = sepEnd + 1
		local cmdEnd = cmdStart + cmdLen - 1
		if cmdEnd > payloadLen then
			return
		end
		commands[#commands + 1] = ssub(payload, cmdStart, cmdEnd)
		pos = cmdEnd + 1
	end
	clearAutocompleteSource(source)
	for i = 1, #commands do
		addAutocompleteCommand(source, commands[i])
	end
end

local function refreshWidgetAutocompleteCommands()
	clearAutocompleteSource("widget")
	for textAction in pairs(widgetHandler.actionHandler.textActions) do
		if type(textAction) == "string" then
			addAutocompleteCommand("widget", textAction)
		end
	end
end

local function requestGadgetAutocompleteCommands()
	if Spring.SendLuaRulesMsg then
		Spring.SendLuaRulesMsg("gui_chat:requestChatActions")
	end
end

local function getGivecatAutocompletePrefix(text)
	local body = text
	if ssub(body, 1, 1) == "/" then
		body = ssub(body, 2)
	end

	local words = {}
	for word in body:gmatch("%S+") do
		words[#words + 1] = word
	end

	if words[1] ~= "luarules" or words[2] ~= "givecat" then
		return nil
	end

	if ssub(text, -1) == " " then
		return ""
	end

	return words[#words] or ""
end

local function refreshGivecatAutocompleteFilters()
	autocompleteGivecatFilters = {
		descriptions = {},
		cmdTree = nil,
		configParams = {},
		unitCodenameCommands = autocompleteGivecatFilters.unitCodenameCommands,
	}
	if Spring.GetConfigParams then
		for _, configParam in ipairs(Spring.GetConfigParams()) do
			if type(configParam.name) == "string" and configParam.name ~= "" then
				autocompleteGivecatFilters.configParams[#autocompleteGivecatFilters.configParams + 1] = configParam.name
			end
		end
		table.sort(autocompleteGivecatFilters.configParams)
	end

	local language = Spring.GetConfigString("language", "en")
	local interfaceFile = VFS.LoadFile("language/" .. language .. "/interface.json")
		or VFS.LoadFile("language/en/interface.json")
	clearAutocompleteSource("engine")
	addAutocompleteCommand("engine", "set")
	if not interfaceFile then
		for _, keybinding in pairs(Spring.GetKeyBindings() or {}) do
			local cmd = keybinding and keybinding.command
			if type(cmd) == "string" and cmd ~= "" then
				addAutocompleteCommand("engine", cmd)
			end
		end
		return
	end

	local ok, interfaceData = pcall(Json.decode, interfaceFile)
	if not ok or type(interfaceData) ~= "table" then
		for _, keybinding in pairs(Spring.GetKeyBindings() or {}) do
			local cmd = keybinding and keybinding.command
			if type(cmd) == "string" and cmd ~= "" then
				addAutocompleteCommand("engine", cmd)
			end
		end
		return
	end
	autocompleteGivecatFilters.cmdTree = interfaceData.cmd

	-- Do not add top-level interface.json cmd keys as static suggestions.
	-- They include many LuaUI widget chat-actions that must appear/disappear live
	-- with widget enable state. We still keep cmdTree for descriptions/help text.
	for _, keybinding in pairs(Spring.GetKeyBindings() or {}) do
		local cmd = keybinding and keybinding.command
		if type(cmd) == "string" and cmd ~= "" then
			addAutocompleteCommand("engine", cmd)
		end
	end

	if type(autocompleteGivecatFilters.cmdTree) == "table" then
		local luauiNode = autocompleteGivecatFilters.cmdTree.luaui
		if type(luauiNode) == "table" then
			for subcmd, subvalue in pairs(luauiNode) do
				if subcmd ~= "_description" and (type(subvalue) == "string" or type(subvalue) == "table") then
					addAutocompleteCommand("engine", "luaui " .. subcmd)
				end
			end
		end
	end
	addAutocompleteCommand("engine", "lr")

	local givecatFilters
	if type(autocompleteGivecatFilters.cmdTree) == "table" then
		local luarulesNode = autocompleteGivecatFilters.cmdTree.luarules
		if type(luarulesNode) == "table" then
			if type(luarulesNode.givecat) == "table" then
				givecatFilters = luarulesNode.givecat
			else
				givecatFilters = luarulesNode.givecat_filters
			end
		end
	end
	if type(givecatFilters) ~= "table" then
		if
			type(autocompleteGivecatFilters.cmdTree) == "table"
			and type(autocompleteGivecatFilters.cmdTree.givecat) == "table"
		then
			givecatFilters = autocompleteGivecatFilters.cmdTree.givecat
		else
			givecatFilters = interfaceData.cmd and interfaceData.cmd.givecat_filters
		end
	end
	if type(givecatFilters) ~= "table" then
		return
	end

	local filterNames = {}
	for filterName, filterDescription in pairs(givecatFilters) do
		if filterName ~= "_description" and type(filterDescription) == "string" then
			filterNames[#filterNames + 1] = filterName
			autocompleteGivecatFilters.descriptions[filterName] = filterDescription
		end
	end
	table.sort(filterNames)

	for i = 1, #filterNames do
		autocompleteGivecatFilters[#autocompleteGivecatFilters + 1] = filterNames[i]
	end
end

---@type table<string, [AllyTeamID, boolean, TeamID, PlayerID, number[]?, boolean, string, integer?]>
local playernames = {}
local playersList = Spring.GetPlayerList()
local chatProcessors = {}
local unitTranslatedHumanName = {}
local autocompleteText
local autocompletePlayernames = {}
local autocompleteUnitNames = {}
local autocompleteUnitCodename = {}

local function refreshUnitDefs()
	autocompleteUnitNames = {}
	autocompleteUnitCodename = {}
	local uniqueHumanNames = {}
	unitTranslatedHumanName = {}
	for unitDefID, unitDef in pairs(UnitDefs) do
		if not uniqueHumanNames[unitDef.translatedHumanName] then
			uniqueHumanNames[unitDef.translatedHumanName] = true
			autocompleteUnitNames[#autocompleteUnitNames + 1] = unitDef.translatedHumanName
		end
		if not string.find(unitDef.name, "_scav", nil, true) then
			autocompleteUnitCodename[#autocompleteUnitCodename + 1] = unitDef.name:lower()
		end
		unitTranslatedHumanName[unitDefID] = unitDef.translatedHumanName
	end
	uniqueHumanNames = nil
	for featureDefID, featureDef in pairs(FeatureDefs) do
		autocompleteUnitCodename[#autocompleteUnitCodename + 1] = featureDef.name:lower()
	end
end

function widget:LanguageChanged()
	i18nStrings = {
		channelScopeAll = BAR.I18N("ui.chat.channelScopeAll"),
		channelScopeTeam = BAR.I18N("ui.chat.channelScopeTeam"),
		channelScopeSpec = BAR.I18N("ui.chat.channelScopeSpec"),
		channelScopePrivate = BAR.I18N("ui.chat.channelScopePrivate"),
		energy = BAR.I18N("ui.topbar.resources.energy"):lower(),
		metal = BAR.I18N("ui.topbar.resources.metal"):lower(),
		everyone = BAR.I18N("ui.chat.everyone"),
		allies = BAR.I18N("ui.chat.allies"),
		label = BAR.I18N("ui.chat.label"),
		spectators = BAR.I18N("ui.chat.spectators"),
		cmd = BAR.I18N("ui.chat.cmd"),
		noConnection = BAR.I18N("ui.chat.noConnection.mode"),
		shortcut = BAR.I18N("ui.chat.shortcut"),
		nohistory = BAR.I18N("ui.chat.nohistory"),
		scroll = BAR.I18N("ui.chat.scroll", { textColor = "\255\255\255\255", highlightColor = "\255\255\255\001" }),
	}
	refreshGivecatAutocompleteFilters()
	refreshUnitDefs()
	-- Cache color strings after language change (optimization)
	if ColorString then
		colorSpecStr = ColorString(colorSpec[1], colorSpec[2], colorSpec[3]) or ""
		colorAllyStr = ColorString(colorAlly[1], colorAlly[2], colorAlly[3]) or ""
		colorOtherAllyStr = ColorString(colorOtherAlly[1], colorOtherAlly[2], colorOtherAlly[3]) or ""
		colorGameStr = ColorString(colorGame[1], colorGame[2], colorGame[3]) or ""
		colorConsoleStr = ColorString(colorConsole[1], colorConsole[2], colorConsole[3]) or ""
	else
		colorSpecStr = ""
		colorAllyStr = ""
		colorOtherAllyStr = ""
		colorGameStr = ""
		colorConsoleStr = ""
	end
	state.uiDirty = true
end
widget:LanguageChanged()

local function getAIName(teamID)
	local _, _, _, name, _, options = Spring.GetAIInfo(teamID)
	local niceName = Spring.GetGameRulesParam("ainame_" .. teamID)
	if niceName then
		name = niceName
		if BAR.Utilities.ShowDevUI() and options.profile then
			name = name .. " [" .. options.profile .. "]"
		end
	end
	return BAR.I18N("ui.playersList.aiName", { name = name })
end

local lastMessage

local function addConsoleLine(gameFrame, lineType, text, orgLineID, consoleLineID)
	if not text or text == "" then
		return
	end

	consoleLineID = consoleLineID and consoleLineID or #consoleLines + 1

	-- convert /n into lines
	local textLines = string_lines(text)

	-- Console lines are always plain text for performance.
	local wordwrappedText = ChatEmoji.WordWrapPlain(textLines, consoleLineMaxWidth, font, usedConsoleFontSize)

	local lineColor = #wordwrappedText > 1 and ChatEmoji.GetLeadingColorPrefix(wordwrappedText[1]) or ""
	local startTime = clock()
	for i, line in ipairs(wordwrappedText) do
		consoleLines[consoleLineID] = {
			startTime = startTime,
			gameFrame = i == 1 and gameFrame,
			lineType = lineType,
			text = (i > 1 and lineColor or "") .. line,
			richText = false,
			orgLineID = orgLineID,
		}
		consoleLineID = consoleLineID + 1
	end

	if historyMode ~= "console" then
		currentConsoleLine = consoleLineID
	end
	state.uiDirty = true
end

local function getPlayerColorString(playername, gameFrame)
	if not ColorString then
		return ""
	end
	local color
	if playernames[playername] then
		if
			playernames[playername][5]
			and (not gameFrame or not playernames[playername][8] or gameFrame < playernames[playername][8])
		then
			if not mySpec and anonymousMode ~= "disabled" then
				color = ColorString(anonymousTeamColor[1], anonymousTeamColor[2], anonymousTeamColor[3])
			else
				color = ColorString(
					playernames[playername][5][1],
					playernames[playername][5][2],
					playernames[playername][5][3]
				)
			end
		else
			color = ColorString(colorSpecName[1], colorSpecName[2], colorSpecName[3])
		end
	else
		color = ColorString(0.7, 0.7, 0.7)
	end
	return color or ""
end

local function setCurrentChatLine(line)
	local i = line
	while i > 0 do
		if not chatLines[i].ignore then
			currentChatLine = i
			break
		end
		i = i - 1
	end
end

local function teamChatColor(allyTeamID)
	return allyTeamID == myAllyTeamID and colorAllyStr or colorOtherAllyStr
end

local shareMessageParams = { amount = true, amount2 = true, name = true, units = true, energy = true, metal = true }

local function addChatLine(
	gameFrame,
	lineType,
	name,
	nameText,
	text,
	orgLineID,
	ignore,
	chatLineID,
	noProcessors,
	channelScope,
	nameTag,
	formerTeamSquare
)
	chatLineID = chatLineID and chatLineID or #chatLines + 1

	if not noProcessors then
		for _, processor in pairs(chatProcessors) do
			if text == nil then
				break
			end
			text = processor(gameFrame, lineType, name, nameText, text, orgLineID, ignore, chatLineID)
		end
	end

	if not text or text == "" then
		return
	end

	-- determine text typing start time
	local startTime = clock()

	local shareToMe = false

	-- metal/energy given: relayed as ally chat, by allies only unless spectating
	-- (an enemy can type the "Allies: " prefix in all-chat, so the scope alone proves nothing)
	if
		lineType == LineTypes.Player
		and channelScope == "TEAM"
		and ssub(text, 5, 6) == "> "
		and (mySpec or (playernames[name] and playernames[name][1] == myAllyTeamID))
	then
		-- game_message.lua relays the key with a colon in front
		local message = ssub(text, 7):gsub("^:", "")
		local params = string.split(message, ":")
		-- the relays send at most 4 parameters, each a number or a name (the game's longest is 20 bytes)
		local withinLimits = #params <= 7
		for i = 2, #params do
			withinLimits = withinLimits and slen(params[i]) <= 72
		end
		-- any player can type such a line, so only these keys and parameters may reach BAR.I18N
		if withinLimits and params[1] and params[1]:find("^ui%.playersList%.chat%.[%w_]+$") then
			text = message
			lineType = LineTypes.System
			-- a share sent to me is a transfer, not chat, so it shows when the sender is muted
			-- (digits-only amounts: a muted player can't pass text through a fake share)
			local resource, recipient = string.match(text, "^ui%.playersList%.chat%.give(%a+):amount=%d+:name=([^:]+)$")
			if not resource then
				resource, recipient =
					string.match(text, "^ui%.playersList%.chat%.give(%a+)_taxed:amount=%d+:name=([^:]+):amount2=%d+$")
			end
			shareToMe = (resource == "Metal" or resource == "Energy") and recipient == myName
			if shareToMe then
				ignore = nil
			end
			local t = {}
			for k, v in pairs(params) do
				if k > 1 then
					local pair = string.split(v, "=")
					if pair[2] and shareMessageParams[pair[1]] then
						-- BAR.I18N looks for placeholders in the values too
						local value = pair[2]:gsub("%%", "")
						if playernames[pair[2]] then
							t[pair[1]] = getPlayerColorString(pair[2], gameFrame) .. playernames[pair[2]][7] .. msgColor
						elseif params[1]:lower():find("energy", nil, true) then
							t[pair[1]] = energyValueColor .. value .. msgColor
						elseif params[1]:lower():find("metal", nil, true) then
							t[pair[1]] = metalValueColor .. value .. msgColor
						else
							t[pair[1]] = value
						end
					end
				end
			end
			text = BAR.I18N(params[1], t)
			if text:lower():find(i18nStrings.energy, nil, true) then
				local pos = text:lower():find(i18nStrings.energy, nil, true)
				local len = slen(i18nStrings.energy)
				text = ssub(text, 1, pos - 1)
					.. energyColor
					.. ssub(text, pos, pos + len - 1)
					.. msgColor
					.. ssub(text, pos + len)
			end
			if text:lower():find(i18nStrings.metal, nil, true) then
				local pos = text:lower():find(i18nStrings.metal, nil, true)
				local len = slen(i18nStrings.metal)
				text = ssub(text, 1, pos - 1)
					.. metalColor
					.. ssub(text, pos, pos + len - 1)
					.. msgColor
					.. ssub(text, pos + len)
			end
			text = msgColor .. text
		end
	end

	local channelTag, channelTagWidth
	if
		(channelScope == "ALL" or channelScope == "PRIVATE")
		and (lineType == LineTypes.Player or lineType == LineTypes.Spectator)
	then
		channelTag = "["
			.. (channelScope == "ALL" and i18nStrings.channelScopeAll or i18nStrings.channelScopePrivate)
			.. "]"
		channelTagWidth = floor(font3:GetTextWidth(channelTag .. " ") * usedFontSize * channelTagSize)
	end

	-- convert /n into lines
	local textLines = string_lines(text)
	local hasEmoji = (lineType == LineTypes.Player or lineType == LineTypes.Spectator)
		and ChatEmoji.HasEmojiCandidate(text)

	-- word wrap text into lines
	local wordwrappedText
	if hasEmoji then
		wordwrappedText = ChatEmoji.WordWrapRichText(textLines, lineMaxWidth, usedFontSize, font, channelTagWidth)
	else
		wordwrappedText = ChatEmoji.WordWrapPlain(textLines, lineMaxWidth, font, usedFontSize, channelTagWidth)
	end

	local lineColor = ChatEmoji.GetLeadingColorPrefix(wordwrappedText[1])
	local teamChatAllyTeamID
	if
		channelScope == "TEAM"
		and (lineType == LineTypes.Player or lineType == LineTypes.Mapmark)
		and playernames[name]
	then
		local allyTeamID = playernames[name][1]
		-- Processors may supply their own color. Only defer the normal team-chat color.
		if lineColor == teamChatColor(allyTeamID) then
			teamChatAllyTeamID = allyTeamID
		end
	end
	for i, line in ipairs(wordwrappedText) do
		local lineText = line
		if teamChatAllyTeamID then
			-- Wrapping can repeat the leading color when it splits a long word.
			if ssub(line, 1, #lineColor) == lineColor then
				lineText = ssub(line, #lineColor + 1)
			end
		elseif i > 1 then
			lineText = lineColor .. line
		end
		chatLines[chatLineID] = {
			startTime = startTime,
			gameFrame = i == 1 and gameFrame,
			lineType = lineType,
			playerName = name,
			playerNameText = nameText,
			playerNameTag = nameTag,
			playerFormerTeamSquare = formerTeamSquare,
			channelTag = i == 1 and channelTag or nil,
			textOutline = (
				lineType ~= LineTypes.Spectator
				and playernames[name]
				and not playernames[name][2]
				and playernames[name][5]
				and ColorIsDark(playernames[name][5][1], playernames[name][5][2], playernames[name][5][3])
			) or false,
			text = lineText,
			teamChatAllyTeamID = teamChatAllyTeamID,
			richText = hasEmoji and ChatEmoji.HasEmojiCandidate(line),
			orgLineID = orgLineID,
			ignore = ignore,
			shareToMe = shareToMe,
		}
		if lineType == LineTypes.Mapmark and lastMapmarkCoords then
			chatLines[chatLineID].coords = lastMapmarkCoords
			lastMapmarkCoords = nil
		end
		if lineType == LineTypes.System then
			chatLines[chatLineID].text = line
			if lastLineUnitShare and lastLineUnitShare.newTeamID == myTeamID then
				chatLines[chatLineID].selectUnits = lastLineUnitShare.unitIDs
			end
			lastLineUnitShare = nil
		end
		chatLineID = chatLineID + 1
	end

	if historyMode ~= "chat" and not ignore then
		setCurrentChatLine(#chatLines)
	end
	state.uiDirty = true

	-- play sound for new player/spectator chat
	if
		not ignore
		and #orgLines == orgLineID
		and (lineType == LineTypes.Player or lineType == LineTypes.Spectator)
		and playSound
		and not Spring.IsGUIHidden()
	then
		spPlaySoundFile(sndChatFile, sndChatFileVolume, nil, "ui")
	end
end

local function cancelChatInput()
	showTextInput = false
	state.emojiPickerOpen = false
	state.emojiButtonRect = nil
	state.emojiPickerRect = nil
	if showHistoryWhenChatInput then
		historyMode = false
		setCurrentChatLine(#chatLines)
	end
	inputText = ""
	inputTextPosition = 0
	inputSelectionStart = nil
	inputTextInsertActive = false
	if inputMode == "label" then
		if state.mapmarkHistoryDraftIndex ~= nil then
			inputHistory[state.mapmarkHistoryDraftIndex] = state.mapmarkHistoryDraft
		end
		inputMode = state.inputModeBeforeLabel
	end
	state.inputModeBeforeLabel = nil
	state.mapmarkWorldX = nil
	state.mapmarkWorldY = nil
	state.mapmarkWorldZ = nil
	state.mapmarkTriggerKey = nil
	state.mapmarkTriggerScanCode = nil
	state.mapmarkTriggerDown = false
	state.mapmarkTextInputPending = false
	state.mapmarkAwaitingFreshKeyPress = false
	state.mapmarkTriggerIdentityCaptured = false
	state.mapmarkPressedKeys = nil
	state.mapmarkPressedScans = nil
	state.mapmarkHistoryDraftIndex = nil
	state.mapmarkHistoryDraft = nil
	inputHistoryCurrent = #inputHistory
	autocompleteText = nil
	state.autocompleteInfoText = nil
	state.autocompleteDisplayPrefix = nil
	autocompleteWords = {}
	state.clearChatInputGuishader()
	if WG.guishader then
		WG.guishader.RemoveRect("chatinputautocomplete")
		WG.guishader.RemoveRect("chatinputinfo")
		WG.guishader.RemoveRect("chatinputemojipicker")
	end
	Spring.SDLStopTextInput()
	widgetHandler.textOwner = nil -- non handler = true: widgetHandler:DisownText()
	state.uiDirty = true
end

local function findBadWords(str)
	str = string.lower(str)
	for w in str:gmatch("%w+") do
		for _, bw in ipairs(badWords) do
			if sfind(w, bw) then
				return w
			end
		end
	end
end

local function alertBadWords(badWord)
	addChatLine(
		Spring.GetGameFrame(),
		LineTypes.System,
		"Moderation",
		"\255\255\000\000" .. BAR.I18N("ui.chat.moderation.prefix"),
		BAR.I18N("ui.chat.moderation.blocked", { badWord = badWord })
	)
end

state.startMapmarkInput = function(x, y, z, triggerKey, triggerScanCode, waitForTriggerRelease)
	if not handleTextInput or chobbyInterface or Spring.IsGUIHidden() or showTextInput or widgetHandler.textOwner then
		return false
	end

	cancelChatInput()
	state.inputModeBeforeLabel = inputMode
	state.mapmarkHistoryDraftIndex = #inputHistory
	state.mapmarkHistoryDraft = inputHistory[#inputHistory]
	inputMode = "label"
	state.mapmarkWorldX = x
	state.mapmarkWorldY = y
	state.mapmarkWorldZ = z
	state.mapmarkTriggerKey = triggerKey
	state.mapmarkTriggerScanCode = triggerScanCode
	state.mapmarkPressedKeys = waitForTriggerRelease and Spring.GetPressedKeys() or nil
	state.mapmarkPressedScans = waitForTriggerRelease and Spring.GetPressedScans() or nil
	state.mapmarkTriggerIdentityCaptured = triggerKey ~= nil
		or triggerScanCode ~= nil
		or (state.mapmarkPressedKeys and next(state.mapmarkPressedKeys) ~= nil)
		or (state.mapmarkPressedScans and next(state.mapmarkPressedScans) ~= nil)
	state.mapmarkTriggerDown = waitForTriggerRelease or state.mapmarkTriggerIdentityCaptured
	state.mapmarkAwaitingFreshKeyPress = state.mapmarkTriggerDown
	showTextInput = true
	widgetHandler.textOwner = widget
	if not state.mapmarkTriggerDown then
		Spring.SDLStartTextInput()
	end
	updateTextInputDlist = true
	state.uiDirty = true
	return true
end

state.areMapmarkTriggerKeysPressed = function()
	if not state.mapmarkTriggerIdentityCaptured then
		return true
	end

	local pressedKeys = Spring.GetPressedKeys()
	if state.mapmarkTriggerKey and Spring.GetKeyState(state.mapmarkTriggerKey) then
		return true
	end
	if state.mapmarkPressedKeys then
		for key in pairs(state.mapmarkPressedKeys) do
			if pressedKeys[key] then
				return true
			end
		end
	end

	local pressedScans = Spring.GetPressedScans()
	if state.mapmarkTriggerScanCode and pressedScans[state.mapmarkTriggerScanCode] then
		return true
	end
	if state.mapmarkPressedScans then
		for scanCode in pairs(state.mapmarkPressedScans) do
			if pressedScans[scanCode] then
				return true
			end
		end
	end
	return false
end

state.finishMapmarkTriggerWait = function()
	state.mapmarkTriggerKey = nil
	state.mapmarkTriggerScanCode = nil
	state.mapmarkTriggerDown = false
	state.mapmarkTriggerIdentityCaptured = false
	state.mapmarkPressedKeys = nil
	state.mapmarkPressedScans = nil
	inputText = ""
	inputTextPosition = 0
	inputSelectionStart = nil
	if state.mapmarkHistoryDraftIndex ~= nil then
		inputHistory[state.mapmarkHistoryDraftIndex] = ""
	end
	state.mapmarkTextInputPending = true
	state.mapmarkAwaitingFreshKeyPress = true
	updateTextInputDlist = true
end

state.getMapmarkWorldPosition = function(mx, my)
	if not mx or not my then
		mx, my = spGetMouseState()
	end
	for pipNumber = 0, 4 do
		local pipApi = WG["pip" .. pipNumber]
		if pipApi and pipApi.ScreenToWorld then
			local x, z = pipApi.ScreenToWorld(mx, my)
			if x and z then
				return x, Spring.GetGroundHeight(x, z) + 5, z
			end
		end
	end
	if Spring.IsAboveMiniMap(mx, my) then
		local x, y, z = state.minimapToWorld(mx, my, state.minimapViewportY)
		if x and y and z then
			return x, y + 5, z
		end
	end

	local _, pos = Spring.TraceScreenRay(mx, my, true)
	if type(pos) == "table" then
		return pos[1], Spring.GetGroundHeight(pos[1], pos[3]) + 5, pos[3]
	end
end

state.mapActionMatchesCurrentModifiers = function(command, actions)
	local alt, ctrl, meta, shift = Spring.GetModKeyState()
	for i = 1, #actions do
		local action = actions[i]
		if action.command == command and type(action.boundWith) == "string" then
			local keySet = action.boundWith:match("([^,]+)$"):lower():gsub("%s+", "")
			local expectedAlt, expectedCtrl, expectedMeta, expectedShift = false, false, false, false
			local anyModifiers = false
			while true do
				if keySet:find("^any%+") then
					anyModifiers = true
					keySet = keySet:sub(5)
				elseif keySet:find("^%*%+") then
					anyModifiers = true
					keySet = keySet:sub(3)
				elseif keySet:find("^alt%+") then
					expectedAlt = true
					keySet = keySet:sub(5)
				elseif keySet:find("^a%+") then
					expectedAlt = true
					keySet = keySet:sub(3)
				elseif keySet:find("^ctrl%+") then
					expectedCtrl = true
					keySet = keySet:sub(6)
				elseif keySet:find("^c%+") then
					expectedCtrl = true
					keySet = keySet:sub(3)
				elseif keySet:find("^meta%+") then
					expectedMeta = true
					keySet = keySet:sub(6)
				elseif keySet:find("^m%+") then
					expectedMeta = true
					keySet = keySet:sub(3)
				elseif keySet:find("^shift%+") then
					expectedShift = true
					keySet = keySet:sub(7)
				elseif keySet:find("^s%+") then
					expectedShift = true
					keySet = keySet:sub(3)
				elseif keySet:find("^up%+") then
					keySet = keySet:sub(4)
				elseif keySet:find("^u%+") then
					keySet = keySet:sub(3)
				else
					break
				end
			end
			if
				anyModifiers
				or (alt == expectedAlt and ctrl == expectedCtrl and meta == expectedMeta and shift == expectedShift)
			then
				return true
			end
		end
	end
	return false
end

state.handleMapmarkAction = function(_, _, _, _, _, _, actions, key, scanCode)
	if not state.mapActionMatchesCurrentModifiers("drawlabel", actions) then
		return false
	end
	local x, y, z = state.getMapmarkWorldPosition()
	if x and y and z then
		state.stopMapDraw()
		state.startMapmarkInput(x, y, z, key, scanCode, true)
	end
	return true
end

state.handleMapDrawAction = function(_, _, _, _, _, release, actions, key, scanCode)
	if release then
		if state.mapDrawActive and (key == state.mapDrawKey or (scanCode and scanCode == state.mapDrawScanCode)) then
			state.stopMapDraw()
			return true
		end
		return false
	end
	if not state.mapActionMatchesCurrentModifiers("drawinmap", actions) then
		return false
	end
	if state.mapActionMatchesCurrentModifiers("drawlabel", actions) then
		return false
	end
	if not state.mapDrawActive and not Spring.IsGUIHidden() then
		state.mapDrawActive = true
		state.mapDrawKey = key
		state.mapDrawScanCode = scanCode
		state.mapDrawLastX = nil
		state.mapDrawLastZ = nil
		state.mapDrawLastLeftClickTime = 0
	end
	return true
end

state.stopMapDraw = function()
	state.mapDrawActive = false
	state.mapDrawKey = nil
	state.mapDrawScanCode = nil
	state.mapDrawLastX = nil
	state.mapDrawLastZ = nil
end

state.isMapDrawKeyPressed = function()
	if state.mapDrawKey and Spring.GetKeyState(state.mapDrawKey) then
		return true
	end
	return state.mapDrawScanCode ~= nil and Spring.GetPressedScans()[state.mapDrawScanCode] and true or false
end

local function ensureInputHistoryDraft()
	if #inputHistory == 0 or inputHistory[#inputHistory] ~= "" then
		inputHistory[#inputHistory + 1] = ""
	end
	inputHistoryCurrent = #inputHistory
end

local function commitInputHistory(text)
	if not text or text == "" then
		ensureInputHistoryDraft()
		return
	end

	if #inputHistory > 0 and inputHistory[#inputHistory] == "" then
		table.remove(inputHistory, #inputHistory)
	end

	for i = #inputHistory, 1, -1 do
		if inputHistory[i] == text then
			table.remove(inputHistory, i)
			break
		end
	end

	inputHistory[#inputHistory + 1] = text
	inputHistory[#inputHistory + 1] = ""
	inputHistoryCurrent = #inputHistory
end

function state.getInputTextWidth(text, fontSize, usedFont, isCmd)
	if isCmd then
		return usedFont:GetTextWidth(text) * fontSize
	end
	return ChatEmoji.GetRichTextWidth(text, fontSize, usedFont)
end

function state.closeEmojiPicker()
	state.emojiPickerOpen = false
	state.emojiPickerRect = nil
	state.emojiPickerPressFromButton = false
	state.emojiPickerOpenBeforePress = false
	if WG.guishader then
		WG.guishader.RemoveRect("chatinputemojipicker")
	end
end

function state.clearChatInputGuishader()
	if WG.guishader then
		WG.guishader.RemoveDlist("chatinput")
	end
	if state.chatInputGuishaderDlist then
		state.chatInputGuishaderDlist = glDeleteList(state.chatInputGuishaderDlist)
	end
end

function state.updateChatInputGuishader(left, bottom, right, top)
	if not WG.guishader then
		if state.chatInputGuishaderDlist then
			state.chatInputGuishaderDlist = glDeleteList(state.chatInputGuishaderDlist)
		end
		return
	end
	state.chatInputGuishaderDlist = glDeleteList(state.chatInputGuishaderDlist)
	state.chatInputGuishaderDlist = glCreateList(function()
		RectRound(left, bottom, right, top, elementCorner)
	end)
	WG.guishader.RemoveDlist("chatinput")
	WG.guishader.InsertDlist(state.chatInputGuishaderDlist, "chatinput", nil, "Chat")
end

function state.drawEmojiPickerButton(rect, iconSize)
	if not rect then
		return
	end
	local uvInset = ChatEmoji.GetTexcoordInset()
	glColor(0, 0, 0, state.emojiPickerOpen and 0.42 or 0.26)
	RectRound(rect[1], rect[2], rect[3], rect[4], elementCorner * 0.6, 0, 1, 1, 0)
	glColor(1, 1, 1, 0.05)
	gl.Rect(rect[3] - 1, rect[2], rect[3], rect[4])
	if state.emojiButtonTexture then
		local inset = floor(iconSize * 0.18)
		glColor(1, 1, 1, 1)
		gl.Texture(state.emojiButtonTexture)
		gl.TexRect(
			rect[1] + inset,
			rect[2] + inset,
			rect[3] - inset,
			rect[4] - inset,
			uvInset,
			1 - uvInset,
			1 - uvInset,
			uvInset
		)
		gl.Texture(false)
	end
end

function state.drawEmojiPickerGrid(inputAlpha, inputFontSize)
	if not state.emojiPickerOpen or not state.emojiButtonRect then
		state.emojiPickerRect = nil
		if WG.guishader then
			WG.guishader.RemoveRect("chatinputemojipicker")
		end
		return
	end

	local pickerColumns = mathMin(8, #emojiAutocompleteAliases)
	local pickerPadding = floor(elementPadding * 1.1)
	local pickerItemSize = floor(inputFontSize * 1.7)
	local pickerRows = math.ceil(#emojiAutocompleteAliases / pickerColumns)
	local pickerWidth = (pickerColumns * pickerItemSize) + ((pickerColumns + 1) * pickerPadding)
	local pickerHeight = (pickerRows * pickerItemSize) + ((pickerRows + 1) * pickerPadding)
	local pickerRight = state.emojiButtonRect[3]
	local pickerLeft = pickerRight - pickerWidth
	local pickerTop = state.emojiButtonRect[2] - pickerPadding
	local pickerBottom = pickerTop - pickerHeight
	local iconInset = floor(pickerItemSize * 0.14)
	local uvInset = ChatEmoji.GetTexcoordInset()

	state.emojiPickerRect = { pickerLeft, pickerBottom, pickerRight, pickerTop }
	state.emojiPickerItemSize = pickerItemSize
	state.emojiPickerColumns = pickerColumns
	state.emojiPickerPadding = pickerPadding
	glColor(0, 0, 0, inputAlpha * 1.12)
	RectRound(pickerLeft, pickerBottom, pickerRight, pickerTop, elementCorner * 0.7, 0, 0, 1, 1)
	if WG.guishader then
		WG.guishader.InsertRect(pickerLeft, pickerBottom, pickerRight, pickerTop, "chatinputemojipicker", "Chat")
	end
	for i = 1, #emojiAutocompleteAliases do
		local col = (i - 1) % pickerColumns
		local row = math.floor((i - 1) / pickerColumns)
		local iconLeft = pickerLeft + pickerPadding + (col * (pickerItemSize + pickerPadding))
		local iconBottom = pickerTop - pickerPadding - pickerItemSize - (row * (pickerItemSize + pickerPadding))
		local iconRight = iconLeft + pickerItemSize
		local iconTop = iconBottom + pickerItemSize
		local texturePath = ChatEmoji.GetImagePath(emojiAutocompleteAliases[i])
		if texturePath then
			gl.Texture(false)
			glColor(1, 1, 1, 0.08)
			RectRound(iconLeft, iconBottom, iconRight, iconTop, elementCorner * 0.35, 1, 1, 1, 1)
			glColor(1, 1, 1, 1)
			gl.Texture(texturePath)
			gl.TexRect(
				iconLeft + iconInset,
				iconBottom + iconInset,
				iconRight - iconInset,
				iconTop - iconInset,
				uvInset,
				1 - uvInset,
				1 - uvInset,
				uvInset
			)
			gl.Texture(false)
		end
	end
	gl.Texture(false)
end

function state.getEmojiPickerHoverRect(x, y)
	if not state.emojiPickerOpen or not state.emojiPickerRect then
		return nil
	end
	if
		not math_isInRect(
			x,
			y,
			state.emojiPickerRect[1],
			state.emojiPickerRect[2],
			state.emojiPickerRect[3],
			state.emojiPickerRect[4]
		)
	then
		return nil
	end
	local localX = x - state.emojiPickerRect[1] - state.emojiPickerPadding
	local localY = state.emojiPickerRect[4] - y - state.emojiPickerPadding
	local stride = state.emojiPickerItemSize + state.emojiPickerPadding
	local col = math.floor(localX / stride)
	local row = math.floor(localY / stride)
	if col < 0 or col >= state.emojiPickerColumns or row < 0 then
		return nil
	end
	if (localX % stride) >= state.emojiPickerItemSize or (localY % stride) >= state.emojiPickerItemSize then
		return nil
	end
	local index = (row * state.emojiPickerColumns) + col + 1
	if not emojiAutocompleteAliases[index] then
		return nil
	end
	local iconLeft = state.emojiPickerRect[1] + state.emojiPickerPadding + (col * stride)
	local iconBottom = state.emojiPickerRect[4] - state.emojiPickerPadding - state.emojiPickerItemSize - (row * stride)
	return index, iconLeft, iconBottom, iconLeft + state.emojiPickerItemSize, iconBottom + state.emojiPickerItemSize
end

function state.getEmojiAliasDeleteLength(cursorPos, backwards)
	if backwards then
		if cursorPos <= 0 then
			return 0
		end
		local leftText = utf8.sub(inputText, 1, cursorPos)
		local aliasToken = leftText:match("(:[^:%s]+:)$")
		if aliasToken and ChatEmoji.GetImagePath(aliasToken) then
			return #aliasToken
		end
		return 0
	end
	if cursorPos >= utf8.len(inputText) then
		return 0
	end
	local rightText = utf8.sub(inputText, cursorPos + 1)
	local aliasToken = rightText:match("^(:[^:%s]+:)")
	if aliasToken and ChatEmoji.GetImagePath(aliasToken) then
		return #aliasToken
	end
	return 0
end

local function commonUnitName(unitIDs)
	local commonUnitDefID = nil
	for _, unitID in pairs(unitIDs) do
		local unitDefID = Spring.GetUnitDefID(unitID)

		-- unitDefID will be nil if shared units are visible only as unidentified radar dots
		-- (when spectating with PlayerView ON from enemy team's point of view)
		if not unitDefID or (commonUnitDefID and unitDefID ~= commonUnitDefID) then
			return #unitIDs > 1 and "units" or "unit"
		end

		commonUnitDefID = unitDefID
	end
	return unitTranslatedHumanName[commonUnitDefID]
end

-- Helper function to clean user text input
local function cleanUserText(text)
	-- Filter occasional starting space
	if ssub(text, 1, 1) == " " then
		text = ssub(text, 2)
	end
	-- Filter color codes from user input
	return stripColorCodes(text)
end

-- Helper function to check if spectator messages should be hidden
local function shouldHideSpecMessage()
	-- Check config values directly to ensure we have the latest settings
	local currentHideSpecChat = (Spring.GetConfigInt("HideSpecChat", 0) == 1)
	local currentHideSpecChatPlayer = (Spring.GetConfigInt("HideSpecChatPlayer", 1) == 1)
	return currentHideSpecChat and (not currentHideSpecChatPlayer or not mySpec)
end

-- Helper function to extract channel prefix and apply color
local function extractChannelPrefix(text)
	if sfind(text, "Allies: ", nil, true) == 1 then
		return ssub(text, 9), "allies"
	elseif sfind(text, "Spectators: ", nil, true) == 1 then
		return ssub(text, 13), "spectators"
	elseif sfind(text, "Private: ", nil, true) == 1 then
		return ssub(text, 10), "private"
	end
	return text, "all"
end

local function getChannelScopeLabel(channelScope)
	if channelScope == "ALL" then
		return "[" .. i18nStrings.channelScopeAll .. "]"
	elseif channelScope == "TEAM" then
		return "[" .. i18nStrings.channelScopeTeam .. "]"
	elseif channelScope == "SPEC" then
		return "[" .. i18nStrings.channelScopeSpec .. "]"
	end
	return "[" .. channelScope .. "]"
end

-- Helper function to get colored player name
local function getColoredPlayerName(name, gameFrame, isSpectator)
	local displayName = (playernames[name] and playernames[name][7]) or name
	if isSpectator then
		local formerTeamColor = playernames[name] and playernames[name][5]
		local becameSpectatorFrame = playernames[name] and playernames[name][8]
		local likelyFormerPlayer = false
		if formerTeamColor and becameSpectatorFrame then
			likelyFormerPlayer = true
		elseif formerTeamColor and playernames[name] then
			local teamID = playernames[name][3]
			if teamID and teamID ~= Spring.GetGaiaTeamID() then
				local _, leader = spGetTeamInfo(teamID, false)
				if leader == playernames[name][4] then
					likelyFormerPlayer = true
				end
			end
		end
		if likelyFormerPlayer then
			local teamColor = colorSpecStr
			if ColorString then
				if not mySpec and anonymousMode ~= "disabled" then
					teamColor = ColorString(anonymousTeamColor[1], anonymousTeamColor[2], anonymousTeamColor[3])
						or colorSpecStr
				else
					teamColor = ColorString(formerTeamColor[1], formerTeamColor[2], formerTeamColor[3]) or colorSpecStr
				end
			end
			return colorSpecStr .. displayName, getChannelScopeLabel("SPEC"), teamColor .. "■"
		end
		return colorSpecStr .. displayName, getChannelScopeLabel("SPEC")
	end
	return getPlayerColorString(name, gameFrame) .. displayName
end

-- Helper function to format system message with player name
local function formatSystemMessage(i18nKey, playername, gameFrame, lineColor, extraParams)
	local params = extraParams or {}
	local displayName = (playernames[playername] and playernames[playername][7]) or playername
	params.name = getPlayerColorString(playername, gameFrame) .. displayName
	params.textColor = lineColor
	return BAR.I18N(i18nKey, params)
end

local function processAddConsoleLine(gameFrame, line, orgLineID, reprocessID)
	local orgLine = line
	local name = ""
	local nameText = ""
	local nameTag, formerTeamSquare
	local text = ""
	local lineType = 0
	local bypassThisMessage = false
	local skipThisMessage = false
	local textcolor, c
	local channelScope = nil
	lastMapmarkCoords, lastLineUnitShare = nil, nil

	-- player message
	if playernames[ssub(line, 2, (sfind(line, "> ", nil, true) or 1) - 1)] ~= nil then
		lineType = LineTypes.Player
		name = ssub(line, 2, sfind(line, "> ", nil, true) - 1)
		text = ssub(line, slen(name) + 4)

		local channel
		text, channel = extractChannelPrefix(text)
		text = cleanUserText(text)
		-- the engine cuts typed chat to 127 bytes, but game_message.lua relays any length, slow to word wrap
		if slen(text) > 512 then
			text = ssub(text, 1, 512):gsub("[\192-\255]?[\128-\191]*$", "") -- no part of a character at the end
		end
		if channel == "all" then
			channelScope = "ALL"
		elseif channel == "allies" then
			channelScope = "TEAM"
		elseif channel == "spectators" then
			channelScope = "SPEC"
		elseif channel == "private" then
			channelScope = "PRIVATE"
		end

		if channel == "allies" then
			c = teamChatColor(playernames[name][1])
		elseif channel == "spectators" then
			c = colorSpecStr
		else
			c = ColorString(colorOther[1], colorOther[2], colorOther[3])
		end

		nameText = getColoredPlayerName(name, gameFrame, false)
		line = c .. text

	-- spectator message
	elseif
		playernames[ssub(line, 2, (sfind(line, "] ", nil, true) or 1) - 1)] ~= nil
		or playernames[ssub(line, 2, (sfind(line, " (replay)] ", nil, true) or 1) - 1)] ~= nil
	then
		lineType = LineTypes.Spectator
		if playernames[ssub(line, 2, (sfind(line, "] ", nil, true) or 1) - 1)] ~= nil then
			name = ssub(line, 2, sfind(line, "] ", nil, true) - 1)
			text = ssub(line, slen(name) + 4)
		else
			name = ssub(line, 2, sfind(line, " (replay)] ", nil, true) - 1)
			text = ssub(line, slen(name) + 13)
		end

		skipThisMessage = shouldHideSpecMessage()

		local channel
		text, channel = extractChannelPrefix(text)
		text = cleanUserText(text)
		if channel == "all" then
			channelScope = "ALL"
		elseif channel == "spectators" then
			channelScope = "SPEC"
		elseif channel == "private" then
			channelScope = "PRIVATE"
		end
		c = (channel == "all" or channel == "private") and ColorString(colorOther[1], colorOther[2], colorOther[3])
			or colorSpecStr

		nameText, nameTag, formerTeamSquare = getColoredPlayerName(name, gameFrame, true)
		line = c .. text

	-- point
	elseif playernames[ssub(line, 1, (sfind(line, " added point: ", nil, true) or 1) - 1)] ~= nil then
		lineType = LineTypes.Mapmark
		name = ssub(line, 1, sfind(line, " added point: ", nil, true) - 1)
		text = ssub(line, slen(name .. " added point: ") + 1)
		text = cleanUserText(text)

		if text == "" then
			text = "Look here!"
		end

		local spectator = playernames[name] and playernames[name][2] or false
		if spectator then
			skipThisMessage = shouldHideSpecMessage()
			textcolor = colorSpecStr
		else
			channelScope = "TEAM"
			textcolor = teamChatColor(playernames[name][1])
		end

		nameText, nameTag, formerTeamSquare = getColoredPlayerName(name, gameFrame, spectator)
		line = textcolor .. text
		lastMapmarkCoords = not orgLineID and state.takeExpectedLine(orgLine) or nil

	-- battleroom message
	elseif ssub(line, 1, 1) == ">" then
		lineType = LineTypes.Spectator
		text = ssub(line, 3)
		if ssub(line, 1, 3) == "> <" then -- player speaking in battleroom
			local i = sfind(ssub(line, 4, slen(line)), ">", nil, true)
			if i then
				name = ssub(line, 4, i + 2)
				text = ssub(line, i + 5)
			else
				name = "unknown "
			end
		else
			bypassThisMessage = true
		end

		local spectator = playernames[name] and playernames[name][2] or false
		skipThisMessage = hideSpecChat
			and (not playernames[name] or spectator)
			and (not hideSpecChatPlayer or not mySpec)
		text = cleanUserText(text)

		nameText = colorGameStr .. "<" .. (playernames[name] and playernames[name][7] or name) .. ">"
		line = colorGameStr .. text

		-- units given
	elseif playernames[ssub(line, 1, (sfind(line, " shared units to ", nil, true) or 1) - 1)] ~= nil then
		lineType = LineTypes.System

		-- Player1 shared units to Player2: 5 Wind Turbine
		local format = "(.+) shared units to (.+): (.+)"
		local oldTeamName, newTeamName, shareDesc = string.match(line, format)

		-- shared 5 Wind Turbine to Player2
		if newTeamName and newTeamName ~= "" and shareDesc and shareDesc ~= "" then
			local displayName = (playernames[newTeamName] and playernames[newTeamName][7]) or newTeamName
			text = msgColor
				.. BAR.I18N("ui.unitShare.shared", {
					units = msgHighlightColor .. shareDesc .. msgColor,
					name = getPlayerColorString(newTeamName, gameFrame) .. displayName,
				})
			nameText = getColoredPlayerName(oldTeamName, gameFrame, false)
		end

		line = text
		lastLineUnitShare = not orgLineID and state.takeExpectedLine(orgLine) or nil

	-- several console lines in one message
	elseif sfind(line, "\n", nil, true) then
		for consoleLine in line:gmatch("[^\n]+") do
			processAddConsoleLine(gameFrame, consoleLine, orgLineID)
		end
		return

	-- console chat
	else
		lineType = LineTypes.Console
		local lineColor = ""

		-- Define bypass patterns to avoid repetitive checks
		local bypassPatterns = {
			"Input grabbing is ",
			" to access the quit menu",
			"VSync::SetInterval",
			" now spectating team ",
			"TotalHideLobbyInterface, ",
			"HandleLobbyOverlay",
			"Chobby]",
			"liblobby]",
			"[LuaMenu",
			"ClientMessage]",
			"ServerMessage]",
			"->",
			"-> Version",
			"ClientReadNet",
			"Address",
			"self%-destruct in ",
			"Set UnitIconScaleUI to ", -- options re-apply the resolution-adjusted icon scale on load and resize
		}

		-- Check bypass patterns
		for _, pattern in ipairs(bypassPatterns) do
			if sfind(line, pattern, nil, true) then
				bypassThisMessage = true
				break
			end
		end

		if not bypassThisMessage then
			if
				sfind(line, "server=[0-9a-z][0-9a-z][0-9a-z][0-9a-z]")
				or sfind(line, "client=[0-9a-z][0-9a-z][0-9a-z][0-9a-z]")
			then
				bypassThisMessage = true
			elseif sfind(line, "could not load sound", nil, true) then
				if soundErrors[line] or #soundErrors > soundErrorsLimit then
					bypassThisMessage = true
				else
					soundErrors[line] = true
				end
			elseif gameOver and sfind(line, "left the game", nil, true) then
				bypassThisMessage = true
			elseif ssub(line, 1, 6) == "[i18n]" or ssub(line, 1, 6) == "[Font]" then
				lineColor = msgColor
			elseif sfind(line, "Wrong network version", nil, true) then
				local n = sfind(line, "Message", nil, true)
				if n then
					line = ssub(line, 1, n - 3)
				end
			elseif sfind(line, " paused the game", nil, true) then
				if not orgLineID then -- a reprocessed line was shown
					state.gadgetPaused = (Spring.GetGameRulesParam("gamePaused") or 0) == 1
					bypassThisMessage = state.gadgetPaused
				end
				if not bypassThisMessage then
					lineColor = "\255\225\225\255"
					local playername = ssub(line, 1, sfind(line, " paused the game", nil, true) - 1)
					line = formatSystemMessage("ui.chat.pausedthegame", playername, gameFrame, lineColor)
				end
			elseif sfind(line, " unpaused the game", nil, true) then
				if state.gadgetPaused and not orgLineID then
					state.gadgetPaused = false
					bypassThisMessage = true
				else
					lineColor = "\255\225\255\225"
					local playername = ssub(line, 1, sfind(line, " unpaused the game", nil, true) - 1)
					line = formatSystemMessage("ui.chat.unpausedthegame", playername, gameFrame, lineColor)
				end
			elseif sfind(line, "^Sync error for .+ in frame") then
				local playername = ssub(line, 16, sfind(line, " in frame", nil, true) - 1)
				lineColor = (playernames[playername] and not playernames[playername][2]) and "\255\255\133\133"
					or "\255\255\200\200"
				line = formatSystemMessage("ui.chat.syncerrorfor", playername, gameFrame, lineColor)
			elseif sfind(line, " is lagging behind", nil, true) then
				local playername = ssub(line, 1, sfind(line, " is lagging behind", nil, true) - 1)
				lineColor = (playernames[playername] and not playernames[playername][2]) and "\255\255\133\133"
					or "\255\255\200\200"
				line = formatSystemMessage("ui.chat.laggingbehind", playername, gameFrame, lineColor)
			elseif sfind(line, "Connection attempt from ", nil, true) then
				lineColor = msgHighlightColor
				local startPos, endPos = sfind(line, "Connection attempt from ", nil, true)
				local playername = ssub(line, endPos + 1)
				local spectator = (playernames[playername] and playernames[playername][2])
						and msgColor .. " (" .. BAR.I18N("ui.chat.spectator") .. ")"
					or ""
				-- Format message and append spectator suffix if needed
				local params = { textColor = lineColor, textColor2 = msgColor }
				params.name = getPlayerColorString(playername, gameFrame) .. playername .. spectator
				line = BAR.I18N("ui.chat.connectionattemptfrom", params)
			elseif sfind(line, " left the game:  normal quit", nil, true) then
				local isSpec = sfind(line, "Spectator", nil, true)
				local playername = ssub(line, isSpec and 11 or 8, sfind(line, " left the game", nil, true) - 1)
				lineColor = isSpec and msgHighlightColor or "\255\255\133\133"
				local spectator = isSpec and msgColor .. " (" .. BAR.I18N("ui.chat.spectator") .. ")" or ""
				line = formatSystemMessage(
					"ui.chat.leftthegamenormal",
					playername,
					gameFrame,
					lineColor,
					{ textColor2 = isSpec and msgColor or lineColor }
				)
				line = line .. spectator
			elseif sfind(line, " left the game:  timeout", nil, true) then
				local isSpec = sfind(line, "Spectator", nil, true)
				local playername = ssub(line, isSpec and 11 or 8, sfind(line, " left the game", nil, true) - 1)
				lineColor = isSpec and msgHighlightColor or "\255\255\133\133"
				local spectator = isSpec and msgColor .. " (" .. BAR.I18N("ui.chat.spectator") .. ")" or ""
				line = formatSystemMessage(
					"ui.chat.leftthegametimeout",
					playername,
					gameFrame,
					lineColor,
					{ textColor2 = isSpec and msgColor or lineColor }
				)
				line = line .. spectator
			elseif sfind(line, "Error", nil, true) then
				lineColor = "\255\255\133\133"
			elseif sfind(line, "Warning", nil, true) then
				lineColor = "\255\255\190\170"
			elseif sfind(line, "Failed to load", nil, true) then
				lineColor = "\255\200\200\255"
			elseif
				sfind(line, "Loaded ", nil, true)
				or sfind(ssub(line, 1, 25), "Loading ", nil, true)
				or sfind(ssub(line, 1, 25), "Loading: ", nil, true)
			then
				lineColor = "\255\200\255\200"
			elseif sfind(line, "Removed: ", nil, true) or sfind(line, "Removed widget: ", nil, true) then
				lineColor = "\255\255\230\200"
			end
		end

		if string.byte(line, 1) ~= 255 then
			line = (lineColor ~= "" and lineColor or colorConsoleStr) .. line
		end
	end

	if not bypassThisMessage then
		-- bot command or player ID message
		if (ssub(text, 1, 1) == "!" and ssub(text, 1, 2) ~= "!!") or sfind(line, "My player ID is", nil, true) then
			bypassThisMessage = true
		end

		if not bypassThisMessage and line ~= "" then
			if name ~= "" and ignoredAccounts[name] then
				skipThisMessage = true
			end
			if not orgLineID then
				orgLineID = #orgLines + 1
				orgLines[orgLineID] = { gameFrame, orgLine }
				-- if your name has been mentioned, pass it on
				if lineType > 0 and WG.logo and sfind(text, myName, nil, true) then
					WG.logo.mention()
				end
			end
			if lineType < 1 then
				addConsoleLine(gameFrame, lineType, line, orgLineID, reprocessID)
			else
				addChatLine(
					gameFrame,
					lineType,
					name,
					nameText,
					line,
					orgLineID,
					skipThisMessage,
					reprocessID,
					nil,
					channelScope,
					nameTag,
					formerTeamSquare
				)
			end
		end
	end
end

local function addLastUnitShareMessage(gameFrame)
	if not lastUnitShare then
		return
	end
	for _, unitShare in pairs(lastUnitShare) do
		-- half a second: shares from one action can be spread over several sim frames by the network
		if gameFrame - unitShare.frame < 15 then
			return
		end
	end
	for _, unitShare in pairs(lastUnitShare) do
		local oldTeamName = teamNames[unitShare.oldTeamID]
		local newTeamName = teamNames[unitShare.newTeamID]
		if oldTeamName and newTeamName then
			local shareDescription = commonUnitName(unitShare.unitIDs)
			if #unitShare.unitIDs > 1 then
				shareDescription = #unitShare.unitIDs .. " " .. shareDescription
			end
			-- Player1 shared units to Player2: 5 Wind Turbine
			local line = oldTeamName .. " shared units to " .. newTeamName .. ": " .. shareDescription
			state.expectLine(line, unitShare)
			spEcho(line)
		end
	end
	lastUnitShare = nil
end

function widget:UnitTaken(unitID, _, oldTeamID, newTeamID)
	local oldAllyTeamID = select(6, spGetTeamInfo(oldTeamID))
	local newAllyTeamID = select(6, spGetTeamInfo(newTeamID))

	local allyTeamShare = (oldAllyTeamID == myAllyTeamID and newAllyTeamID == myAllyTeamID)
	local selfShare = (oldTeamID == newTeamID) -- may happen if took other player

	local _, _, _, captureProgress, _ = Spring.GetUnitHealth(unitID)
	local captured = (captureProgress == 1)
	if (not mySpec and not allyTeamShare) or selfShare or captured then
		return
	end

	-- units shared by the Share Unit command (luarules/gadgets/cmd_share_unit.lua) aren't announced
	-- when used as part of a factory rally. Otherwise, it would spam the chat.
	if Spring.GetUnitRulesParam(unitID, "isRallyShare") then
		return
	end

	if not lastUnitShare then
		lastUnitShare = {}
	end

	-- I think it's possible for multiple teams to share in the same frame?
	local key = oldTeamID .. "to" .. newTeamID

	if not lastUnitShare[key] then
		lastUnitShare[key] = {
			oldTeamID = oldTeamID,
			newTeamID = newTeamID,
			unitIDs = {},
			frame = spGetGameFrame(),
		}
	end
	lastUnitShare[key].unitIDs[#lastUnitShare[key].unitIDs + 1] = unitID
	lastUnitShare[key].frame = spGetGameFrame()
end

drawGameTime = function(gameFrame)
	local minutes = floor((gameFrame / 30 / 60))
	local seconds = floor((gameFrame - ((minutes * 60) * 30)) / 30)
	if seconds == 0 then
		seconds = "00"
	elseif seconds < 10 then
		seconds = "0" .. seconds
	end
	local offset = 0
	if minutes >= 100 then
		offset = (usedFontSize * 0.2 * widgetScale)
	end
	font3:Begin(true)
	font3:SetOutlineColor(0, 0, 0, 1)
	font3:Print(
		"\255\200\200\200" .. minutes .. ":" .. seconds,
		maxTimeWidth + offset,
		usedFontSize * 0.3,
		usedFontSize * 0.82,
		"ro"
	)
	font3:End()
end

-- right edge of text printed at x, to spot lines wider than the chat texture
function state.textRight(usedFont, text, x, fontSize, richText)
	if richText then
		return x + ChatEmoji.GetRichTextWidth(text, fontSize, usedFont)
	end
	return x + usedFont:GetTextWidth(text) * fontSize
end

drawConsoleLine = function(i)
	if consoleLines[i].richText then
		ChatEmoji.DrawRichText(
			font,
			consoleLines[i].text,
			0,
			usedFontSize * 0.3,
			usedConsoleFontSize,
			"o",
			{ 0, 0, 0, 1 }
		)
	else
		font:Begin(true)
		font:SetOutlineColor(0, 0, 0, 1)
		font:Print(consoleLines[i].text, 0, usedFontSize * 0.3, usedConsoleFontSize, "o")
		font:End()
	end
	return state.textRight(font, consoleLines[i].text, 0, usedConsoleFontSize, consoleLines[i].richText)
end

-- returns the right and left edge of what it drew
drawChatLine = function(i)
	local fontHeightOffset = usedFontSize * 0.3
	local textPosX = maxPlayernameWidth + lineSpaceWidth
	local left = 0.0
	if chatLines[i].gameFrame then
		if chatLines[i].lineType == LineTypes.Mapmark then
			font2:Begin(true)
			if chatLines[i].textOutline then
				font2:SetOutlineColor(1, 1, 1, 1)
			else
				font2:SetOutlineColor(0, 0, 0, 1)
			end
			font2:Print(
				chatLines[i].playerNameText,
				maxPlayernameWidth,
				fontHeightOffset * 1.06,
				usedFontSize * 1.03,
				"or"
			)
			font2:End()
			font:Begin(true)
			font:SetOutlineColor(0, 0, 0, 1)
			font:Print(
				pointSeparator,
				maxPlayernameWidth + (lineSpaceWidth / 2),
				fontHeightOffset * 0.07,
				usedFontSize,
				"oc"
			)
			font:End()
		elseif chatLines[i].lineType == LineTypes.System then -- sharing resources, taken player
			font3:Begin(true)
			if chatLines[i].textOutline then
				font3:SetOutlineColor(1, 1, 1, 1)
			else
				font3:SetOutlineColor(0, 0, 0, 1)
			end
			font3:Print(
				chatLines[i].playerNameText,
				maxPlayernameWidth,
				fontHeightOffset * 1.2,
				usedFontSize * 0.9,
				"or"
			)
			font3:End()
		else
			font2:Begin(true)
			if chatLines[i].textOutline then
				font2:SetOutlineColor(1, 1, 1, 1)
			else
				font2:SetOutlineColor(0, 0, 0, 1)
			end
			font2:Print(
				chatLines[i].playerNameText,
				maxPlayernameWidth,
				fontHeightOffset * 1.06,
				usedFontSize * 1.03,
				"or"
			)
			font2:End()
			font:Begin(true)
			font:SetOutlineColor(0, 0, 0, 1)
			font:Print(
				chatSeparator,
				maxPlayernameWidth + (lineSpaceWidth / 3.75),
				fontHeightOffset,
				usedFontSize,
				"oc"
			)
			font:End()
		end
		-- names right-align on maxPlayernameWidth, which only covers the players present at load
		if chatLines[i].lineType == LineTypes.System then
			left = maxPlayernameWidth - font3:GetTextWidth(chatLines[i].playerNameText) * usedFontSize * 0.9
		else
			left = maxPlayernameWidth - font2:GetTextWidth(chatLines[i].playerNameText) * usedFontSize * 1.03
		end
		if chatLines[i].playerNameTag then
			local nameFontSize = usedFontSize * 1.03
			local tagFontSize = usedFontSize * channelTagSize
			local spaceWidth = font2:GetTextWidth(" ") * nameFontSize
			local posX = maxPlayernameWidth
				- font2:GetTextWidth(chatLines[i].playerNameText) * nameFontSize
				- spaceWidth
			font3:Begin(true)
			font3:SetOutlineColor(0, 0, 0, 1)
			font3:SetTextColor(colorSpec[1], colorSpec[2], colorSpec[3], 0.92)
			font3:Print(chatLines[i].playerNameTag, posX, fontHeightOffset * 1.63, tagFontSize, "or")
			font3:End()
			left = posX - font3:GetTextWidth(chatLines[i].playerNameTag) * tagFontSize
			if chatLines[i].playerFormerTeamSquare then
				posX = posX - font3:GetTextWidth(chatLines[i].playerNameTag) * tagFontSize - spaceWidth
				font2:Begin(true)
				font2:SetOutlineColor(0, 0, 0, 1)
				font2:Print(chatLines[i].playerFormerTeamSquare, posX, fontHeightOffset * 1.06, nameFontSize, "or")
				font2:End()
				left = posX - font2:GetTextWidth(chatLines[i].playerFormerTeamSquare) * nameFontSize
			end
		end
	end
	if chatLines[i].channelTag then
		local channelTagFontSize = usedFontSize * channelTagSize
		font3:Begin(true)
		font3:SetOutlineColor(0, 0, 0, 1)
		font3:SetTextColor(0.78, 0.78, 0.78, 0.92)
		font3:Print(chatLines[i].channelTag, textPosX, fontHeightOffset * 1.63, channelTagFontSize, "o")
		font3:End()
		textPosX = textPosX + floor(font3:GetTextWidth(chatLines[i].channelTag .. " ") * channelTagFontSize)
	end
	if chatLines[i].lineType == LineTypes.System then -- sharing resources, taken player
		if chatLines[i].richText then
			ChatEmoji.DrawRichText(
				font3,
				chatLines[i].text,
				maxPlayernameWidth + lineSpaceWidth - (usedFontSize * 0.5),
				fontHeightOffset * 1.2,
				usedFontSize * 0.88,
				"o",
				{ 0, 0, 0, 1 }
			)
		else
			font3:Begin(true)
			font3:SetOutlineColor(0, 0, 0, 1)
			font3:Print(
				chatLines[i].text,
				maxPlayernameWidth + lineSpaceWidth - (usedFontSize * 0.5),
				fontHeightOffset * 1.2,
				usedFontSize * 0.88,
				"o"
			)
			font3:End()
		end
		local right = state.textRight(
			font3,
			chatLines[i].text,
			maxPlayernameWidth + lineSpaceWidth - (usedFontSize * 0.5),
			usedFontSize * 0.88,
			chatLines[i].richText
		)
		return right, left
	else
		local allyTeamID = chatLines[i].teamChatAllyTeamID
		local text = allyTeamID and teamChatColor(allyTeamID) .. chatLines[i].text or chatLines[i].text
		if chatLines[i].richText then
			ChatEmoji.DrawRichText(font, text, textPosX, fontHeightOffset, usedFontSize, "o", { 0, 0, 0, 1 })
		else
			font:Begin(true)
			font:SetOutlineColor(0, 0, 0, 1)
			font:Print(text, textPosX, fontHeightOffset, usedFontSize, "o")
			font:End()
		end
		return state.textRight(font, text, textPosX, usedFontSize, chatLines[i].richText), left
	end
end

local uiSec = 0
function widget:GameFrame(gameFrame)
	state.gameFrameHappened = true
	addLastUnitShareMessage(gameFrame)
end

-- After game over the engine stops watching the connection, and chat sent over a closed one just vanishes.
-- The server sends each player's info every 2 seconds, also while paused: silence means it is gone.
function state.watchServerLink(dt)
	local traffic = Spring.GetPlayerTraffic(Spring.GetMyPlayerID())
	if traffic ~= state.serverTraffic then
		state.serverTraffic, state.serverSilence = traffic, 0
	else
		state.serverSilence = state.serverSilence + dt
	end
	local gone = traffic > 0 and state.serverSilence > 6
	if gone ~= state.serverGone then
		state.serverGone = gone
		updateTextInputDlist = true
	end
end

-- The input is open while no one has the keyboard: a window took it meanwhile (the settings' search) and let it go
-- on closing, so typing would trigger hotkeys. Take it back.
function state.reclaimText()
	if widgetHandler.textOwner or not showTextInput then
		return
	end
	widgetHandler.textOwner = widget
	if not state.mapmarkTriggerDown and not state.mapmarkTextInputPending then
		Spring.SDLStartTextInput() -- (the window stopped it)
	end
	updateTextInputDlist = true
end

-- Hidden as an interface component (widgetHandler:HideComponents) only the input line stays. The history
-- that opens with it comes back with the panel.
function state.followComponentHidden()
	local wasHidden = state.componentHidden
	state.componentHidden = widgetHandler:IsComponentHidden("chat")
	if wasHidden and not state.componentHidden and showTextInput and showHistoryWhenChatInput then
		historyMode = "chat"
		maxLinesScroll = maxLinesScrollChatInput
	end
end

function widget:Update(dt)
	if gameOver and not Spring.IsReplay() then
		state.watchServerLink(dt)
	end

	-- The key's release can go to a text owner or RmlUi instead of reaching this widget.
	if state.mapDrawActive and not state.isMapDrawKeyPressed() then
		state.stopMapDraw()
	end

	state.reclaimText()

	if inputMode == "label" and state.mapmarkTriggerDown then
		if state.areMapmarkTriggerKeysPressed() == false then
			state.finishMapmarkTriggerWait()
		end
	elseif inputMode == "label" and state.mapmarkTextInputPending then
		state.mapmarkTextInputPending = false
		inputText = ""
		inputTextPosition = 0
		inputSelectionStart = nil
		if state.mapmarkHistoryDraftIndex ~= nil then
			inputHistory[state.mapmarkHistoryDraftIndex] = ""
		end
		Spring.SDLStartTextInput()
		updateTextInputDlist = true
	end

	cursorBlinkTimer = cursorBlinkTimer + dt
	if cursorBlinkTimer > cursorBlinkDuration then
		cursorBlinkTimer = 0
	end

	uiSec = uiSec + dt
	if uiSec > 1 then
		uiSec = 0

		-- the top bar can change its bottom after the chat placed itself under it (a top bar laid
		-- out later, or one taking over from another): follow it
		local area = WG.topbar and WG.topbar.GetPosition and WG.topbar.GetPosition()
		local moved = area and (not topbarArea or area[1] ~= topbarArea[1] or area[2] ~= topbarArea[2])
		if moved and widget.ViewResize then
			widget:ViewResize(vsx, vsy)
		end

		-- restore pregame reconnection messages
		--if prevOrgLines and Spring.GetGameRulesParam("GameID") then
		--	if prevGameID == Spring.GetGameRulesParam("GameID") then
		--		orgLines = prevOrgLines
		--	end
		--	prevOrgLines = nil
		--	prevGameID = nil
		--
		--	chatLines = {}
		--	consoleLines = {}
		--	for orgLineID, params in ipairs(orgLines) do
		--		processAddConsoleLine(params[1], params[2], orgLineID)
		--	end
		--	setCurrentChatLine(#chatLines)
		--end

		if WG.ignoredAccounts then
			-- unhide chats from players that used to be ignored
			for accountID_or_name, _ in pairs(ignoredAccounts) do
				if not WG.ignoredAccounts[accountID_or_name] then
					for i = 1, #chatLines do
						if chatLines[i].playerName == accountID_or_name then
							chatLines[i].ignore = nil
							state.uiDirty = true
						end
					end
				end
			end
			-- hide chats from players that are now ignored
			for accountID_or_name, _ in pairs(WG.ignoredAccounts) do
				if not ignoredAccounts[accountID_or_name] then
					for i = 1, #chatLines do
						if chatLines[i].playerName == accountID_or_name and not chatLines[i].shareToMe then
							chatLines[i].ignore = true
							state.uiDirty = true
						end
					end
				end
			end
			ignoredAccounts = table.copy(WG.ignoredAccounts)
		end

		-- add settings option commands
		if not addedOptionsList and WG.options and WG.options.getOptionsList then
			local optionsList = WG.options.getOptionsList()
			if optionsList and #optionsList > 0 then
				addedOptionsList = true
				for i, option in ipairs(optionsList) do
					autocompleteCommands[#autocompleteCommands + 1] = "option " .. option
				end
			end
		end
	end

	local x, y, _ = spGetMouseState()

	if topbarArea then
		scrollingPosY = floor(
			topbarArea[2] - elementMargin - backgroundPadding - backgroundPadding - (lineHeight * maxLinesScroll)
		) / vsy
	end

	local chatlogHeightDiff = historyMode and floor(vsy * (scrollingPosY - posY)) or 0
	state.followComponentHidden()
	if (WG.topbar and WG.topbar.showingQuit()) or state.componentHidden then
		historyMode = false
		setCurrentChatLine(#chatLines)
	elseif math_isInRect(x, y, activationArea[1], activationArea[2], activationArea[3], activationArea[4]) then
		local alt, ctrl, meta, shift = Spring.GetModKeyState()
		local _, actCmdID, _, _ = spGetActiveCommand()
		if showHistoryWhenCtrlShift and ctrl and shift and not actCmdID then
			if
				math_isInRect(
					x,
					y,
					consoleActivationArea[1],
					consoleActivationArea[2],
					consoleActivationArea[3],
					consoleActivationArea[4]
				)
			then
				historyMode = "console"
			else
				historyMode = "chat"
			end
			maxLinesScroll = maxLinesScrollFull
		end
	elseif
		historyMode
		and math_isInRect(
			x,
			y,
			activationArea[1],
			activationArea[2] + chatlogHeightDiff,
			activationArea[3],
			activationArea[2]
		)
	then
		-- do nothing
	else
		if not showHistoryWhenChatInput or not showTextInput then
			historyMode = false
			setCurrentChatLine(#chatLines)
		end
	end
end

function widget:RecvLuaMsg(msg, playerID)
	if msg:sub(1, 18) == "LobbyOverlayActive" then
		chobbyInterface = (msg:sub(1, 19) == "LobbyOverlayActive1")
		if not chobbyInterface and not state.mapmarkTriggerDown and not state.mapmarkTextInputPending then
			Spring.SDLStartTextInput() -- because: touch chobby's text edit field once and widget:TextInput is gone for the game, so we make sure its started!
		end
	elseif sfind(msg, "gui_chat:chataction:", 1, true) == 1 then
		-- Every client's handler broadcasts the same list, so only our own copy is used.
		if playerID ~= Spring.GetMyPlayerID() then
			return
		end
		local source, mode, cmd = ssub(msg, 21):match("^([^:]+):([^:]+):?(.*)$")
		if source and mode then
			if mode == "snapshot" then
				state.applyAutocompleteCommandSnapshot(source, cmd or "")
			elseif mode == "clear" then
				clearAutocompleteSource(source)
			elseif mode == "add" and cmd ~= "" then
				addAutocompleteCommand(source, cmd)
			elseif mode == "remove" and cmd ~= "" then
				removeAutocompleteCommand(source, cmd)
			end
		end
	end
end

drawChatInputCursor = function()
	if textCursorRect then
		local a = 1 - (cursorBlinkTimer * (1 / cursorBlinkDuration)) + 0.15
		glColor(0.7, 0.7, 0.7, a)
		gl.Rect(textCursorRect[1], textCursorRect[2], textCursorRect[3], textCursorRect[4])
		glColor(1, 1, 1, 1)
	end
end

drawChatInput = function()
	if showTextInput then
		if topbarArea then
			scrollingPosY = floor(
				topbarArea[2] - elementMargin - backgroundPadding - backgroundPadding - (lineHeight * maxLinesScroll)
			) / vsy
		end
		local chatlogHeightDiff = historyMode and floor(vsy * (scrollingPosY - posY)) or 0
		local inputFontSize = floor(usedFontSize * 1.03)
		local inputHeight = floor(inputFontSize * 2.3)
		local leftOffset = floor(lineHeight * 0.7)
		local distance = (historyMode and inputHeight + elementMargin + elementMargin or elementMargin)
		local isLabel = inputMode == "label"
		local isCmd = not isLabel and ssub(inputText, 1, 1) == "/"
		local usedFont = isCmd and font3 or font
		local inputBottom = activationArea[2] + chatlogHeightDiff - distance - inputHeight
		local inputTop = activationArea[2] + chatlogHeightDiff - distance
		local noConnection = state.serverGone and not isLabel and not isCmd
		local modeText = i18nStrings.everyone
		if isLabel then
			modeText = i18nStrings.label
		elseif isCmd then
			modeText = i18nStrings.cmd
		elseif noConnection then
			modeText = i18nStrings.noConnection
		elseif inputMode == "a:" then
			modeText = i18nStrings.allies
		elseif inputMode == "s:" then
			modeText = i18nStrings.spectators
		end
		local modeTextPosX = floor(activationArea[1] + elementPadding + elementPadding + leftOffset)
		local baseTextPosX =
			floor(modeTextPosX + (usedFont:GetTextWidth(modeText) * inputFontSize) + leftOffset + inputFontSize)
		local showEmojiButton = not isCmd and not isLabel
		local emojiButtonSize = (inputTop - elementPadding) - (inputBottom + elementPadding)
		local emojiButtonSpacing = floor(elementPadding * 1.4)
		local buttonReserve = showEmojiButton and (emojiButtonSize + emojiButtonSpacing + elementPadding) or 0
		local x2 = math.max(
			baseTextPosX
				+ lineHeight
				+ floor(state.getInputTextWidth(inputText .. (autocompleteText or ""), inputFontSize, usedFont, isCmd))
				+ floor(inputFontSize * 4)
				+ buttonReserve,
			floor(activationArea[1] + ((activationArea[3] - activationArea[1]) / 3))
		)
		state.updateChatInputGuishader(activationArea[1], inputBottom, x2, inputTop)
		updateTextInputDlist = false
		textInputDlist = glDeleteList(textInputDlist)
		textInputDlist = glCreateList(function()
			local modeTextPosX = floor(activationArea[1] + elementPadding + elementPadding + leftOffset)
			local baseTextPosX =
				floor(modeTextPosX + (usedFont:GetTextWidth(modeText) * inputFontSize) + leftOffset + inputFontSize)
			local textPosX = baseTextPosX
			local emojiButtonY1 = inputBottom + elementPadding
			local emojiButtonY2 = inputTop - elementPadding
			local textCursorWidth = 1 + mathFloor(inputFontSize / 14)
			if inputTextInsertActive then
				textCursorWidth = mathFloor(textCursorWidth * 5)
			end

			-- background
			local r, g, b, a
			local inputAlpha = mathMin(0.36, ui_opacity * 0.66)
			if showEmojiButton then
				state.emojiButtonRect =
					{ x2 - elementPadding - emojiButtonSize, emojiButtonY1, x2 - elementPadding, emojiButtonY2 }
			else
				state.emojiButtonRect = nil
				state.emojiPickerOpen = false
				state.emojiPickerRect = nil
			end
			local textCursorPos = floor(
				state.getInputTextWidth(utf8.sub(inputText, 1, inputTextPosition), inputFontSize, usedFont, isCmd)
			)
			UiElement(activationArea[1], inputBottom, x2, inputTop, nil, nil, nil, nil, nil, nil, nil, nil, inputAlpha)

			-- button background
			state.inputButtonRect = {
				activationArea[1] + elementPadding,
				inputBottom + elementPadding,
				baseTextPosX - inputFontSize,
				inputTop - elementPadding,
			}
			if isCmd then
				r, g, b = 0, 0, 0
			elseif noConnection then
				r, g, b = 0.16, 0, 0
			elseif inputMode == "a:" then
				r, g, b = 0, 0.1, 0
			elseif inputMode == "s:" then
				r, g, b = 0.1, 0.094, 0
			else
				r, g, b = 0, 0, 0
			end
			glColor(r, g, b, 0.3)
			RectRound(
				state.inputButtonRect[1],
				state.inputButtonRect[2],
				state.inputButtonRect[3],
				state.inputButtonRect[4],
				elementCorner * 0.6,
				1,
				0,
				0,
				1
			)
			glColor(1, 1, 1, 0.033)
			gl.Rect(
				state.inputButtonRect[3] - 1,
				state.inputButtonRect[2],
				state.inputButtonRect[3],
				state.inputButtonRect[4]
			)

			if showEmojiButton then
				state.drawEmojiPickerButton(state.emojiButtonRect, emojiButtonSize)
			end

			-- button text
			usedFont:Begin(true)
			usedFont:SetOutlineColor(0.22, 0.22, 0.22, 1)
			if isCmd then
				r, g, b = 0.65, 0.65, 0.65
			elseif noConnection then
				r, g, b = 0.9, 0.4, 0.4
			elseif inputMode == "a:" then
				r, g, b = 0.55, 0.72, 0.55
			elseif inputMode == "s:" then
				r, g, b = 0.73, 0.73, 0.54
			else
				r, g, b = 0.7, 0.7, 0.7
			end
			usedFont:SetTextColor(r, g, b, 1)
			usedFont:Print(
				modeText,
				modeTextPosX,
				activationArea[2] + chatlogHeightDiff - distance - (inputHeight * 0.61),
				inputFontSize,
				"o"
			)

			-- colon
			if not isCmd then
				if noConnection then
					r, g, b = 0.8, 0.36, 0.36
				elseif inputMode == "a:" then
					r, g, b = 0.53, 0.66, 0.53
				elseif inputMode == "s:" then
					r, g, b = 0.66, 0.66, 0.5
				else
					r, g, b = 0.55, 0.55, 0.55
				end
				usedFont:SetTextColor(r, g, b, 1)
				usedFont:Print(
					":",
					state.inputButtonRect[3] - 0.5,
					activationArea[2] + chatlogHeightDiff - distance - (inputHeight * 0.61),
					inputFontSize,
					"co"
				)
			end

			-- text selection highlight
			if inputSelectionStart and inputSelectionStart ~= inputTextPosition then
				local selStart = math.min(inputSelectionStart, inputTextPosition)
				local selEnd = math.max(inputSelectionStart, inputTextPosition)
				local selStartPos =
					floor(state.getInputTextWidth(utf8.sub(inputText, 1, selStart), inputFontSize, usedFont, isCmd))
				local selEndPos =
					floor(state.getInputTextWidth(utf8.sub(inputText, 1, selEnd), inputFontSize, usedFont, isCmd))
				glColor(0.55, 0.55, 0.55, 0.5)
				gl.Rect(
					textPosX + selStartPos,
					activationArea[2] + chatlogHeightDiff - distance - (inputHeight * 0.5) - (inputFontSize * 0.6),
					textPosX + selEndPos,
					activationArea[2] + chatlogHeightDiff - distance - (inputHeight * 0.5) + (inputFontSize * 0.64)
				)
				glColor(1, 1, 1, 1)
			end

			-- text cursor
			textCursorRect = {
				textPosX + textCursorPos,
				activationArea[2] + chatlogHeightDiff - distance - (inputHeight * 0.5) - (inputFontSize * 0.6),
				textPosX + textCursorPos + textCursorWidth,
				activationArea[2] + chatlogHeightDiff - distance - (inputHeight * 0.5) + (inputFontSize * 0.64),
			}
			--a = 1 - (cursorBlinkTimer * (1 / cursorBlinkDuration)) + 0.15
			--glColor(0.7,0.7,0.7,a)
			--gl.Rect(textPosX + textCursorPos, activationArea[2]+chatlogHeightDiff-distance-(inputHeight*0.5)-(inputFontSize*0.6), textPosX + textCursorPos + textCursorWidth, activationArea[2]+chatlogHeightDiff-distance-(inputHeight*0.5)+(inputFontSize*0.64))
			--glColor(1,1,1,1)

			-- text message
			if isCmd then
				r, g, b = 0.85, 0.85, 0.85
			elseif noConnection then
				r, g, b = 0.6, 0.6, 0.6
			elseif inputMode == "a:" then
				r, g, b = 0.2, 1, 0.2
			elseif inputMode == "s:" then
				r, g, b = 1, 1, 0.2
			else
				r, g, b = 0.95, 0.95, 0.95
			end
			usedFont:End()
			if isCmd then
				usedFont:Begin(true)
				usedFont:SetOutlineColor(0.22, 0.22, 0.22, 1)
				usedFont:SetTextColor(r, g, b, 1)
				usedFont:Print(
					inputText,
					textPosX,
					activationArea[2] + chatlogHeightDiff - distance - (inputHeight * 0.61),
					inputFontSize,
					"o"
				)
				usedFont:End()
			else
				local inputColorPrefix = ColorString and ColorString(r, g, b) or ""
				ChatEmoji.DrawRichText(
					usedFont,
					inputColorPrefix .. inputText,
					textPosX,
					activationArea[2] + chatlogHeightDiff - distance - (inputHeight * 0.61),
					inputFontSize,
					"o",
					{ 0.22, 0.22, 0.22, 1 }
				)
			end
			usedFont:Begin(true)
			usedFont:SetOutlineColor(0.22, 0.22, 0.22, 1)
			if autocompleteText and autocompleteWords[1] then
				usedFont:SetTextColor(r, g, b, 0.35)
				usedFont:Print(
					autocompleteText,
					textPosX + floor(state.getInputTextWidth(inputText, inputFontSize, usedFont, isCmd)),
					activationArea[2] + chatlogHeightDiff - distance - (inputHeight * 0.61),
					inputFontSize,
					""
				)
			end

			state.drawEmojiPickerGrid(inputAlpha, inputFontSize)

			-- autocomplete multi-suggestions
			if autocompleteText and autocompleteWords[2] then
				--local letters = ''
				--local isCmd = ssub(inputText, 1, 1) == '/'
				--local textWordCount = 0
				--for word in (ssub(inputText, isCmd and 2 or 1)):gmatch("%S+") do
				--	textWordCount = textWordCount + 1
				--	letters = word
				--end

				local letters = state.autocompleteDisplayPrefix
				if not letters then
					letters = getGivecatAutocompletePrefix(inputText)
				end
				if letters == nil then
					letters = ""
					for word in (isCmd and ssub(inputText, 2) or inputText):gmatch("%S+") do
						letters = word
					end
					if ssub(inputText, #inputText) == " " then
						letters = letters .. " "
					elseif prevAutocompleteLetters then
						letters = prevAutocompleteLetters .. letters
					end
				end
				local letterCount = #letters
				local scale = 0.8
				local autocLineHeight = floor(inputFontSize * scale * 1.3)
				local lettersWidth = floor(usedFont:GetTextWidth(letters) * inputFontSize * scale)
				local xPos = floor(textPosX + textCursorPos - lettersWidth)
				local yPos = activationArea[2] + chatlogHeightDiff - distance - inputHeight
				local height = (
					autocLineHeight * mathMin(allowMultiAutocompleteMax, #autocompleteWords - 1) + leftOffset
				) + (#autocompleteWords > allowMultiAutocompleteMax + 1 and autocLineHeight or 0)
				glColor(0, 0, 0, inputAlpha)
				RectRound(xPos - leftOffset, yPos - height, x2 - elementMargin, yPos, elementCorner * 0.6, 0, 0, 1, 1)
				if WG.guishader then
					WG.guishader.InsertRect(
						xPos - leftOffset,
						yPos - height,
						x2 - elementPadding,
						yPos,
						"chatinputautocomplete",
						"Chat"
					)
				end
				local addHeight = floor((inputFontSize * scale) * 1.35) - autocLineHeight
				for i, word in ipairs(autocompleteWords) do
					if i > 1 then
						addHeight = addHeight + autocLineHeight
						usedFont:SetTextColor(r, g, b, 0.8)
						usedFont:Print(letters, xPos, yPos - addHeight, inputFontSize * scale, "")
						usedFont:SetTextColor(r, g, b, 0.35)
						if i <= allowMultiAutocompleteMax + 1 then
							usedFont:Print(
								ssub(word, letterCount + 1),
								xPos + lettersWidth,
								yPos - addHeight,
								inputFontSize * scale,
								""
							)
						else
							local text = ""
							for i = 1, #word do
								text = text .. "."
							end
							usedFont:Print(text, xPos + lettersWidth, yPos - addHeight, inputFontSize * scale, "")
							break
						end
					end
				end
			else
				if WG.guishader then
					WG.guishader.RemoveRect("chatinputautocomplete")
				end
			end

			if state.autocompleteInfoText then
				local infoTop = activationArea[2] + chatlogHeightDiff - distance - inputHeight
				local infoHeight = floor(inputFontSize * 1.6)
				local infoBottom = infoTop - infoHeight
				local infoLeft = activationArea[1] + (elementPadding * 10)
				local infoTextX = infoLeft + leftOffset
				local infoTextWidth = floor(usedFont:GetTextWidth(state.autocompleteInfoText) * (inputFontSize * 0.92))
				local infoRight = infoTextX + infoTextWidth + leftOffset
				glColor(0, 0, 0, inputAlpha * 0.9)
				RectRound(infoLeft, infoBottom, infoRight, infoTop, elementCorner * 0.45, 0, 1, 1, 1)
				usedFont:SetTextColor(r, g, b, 0.62)
				usedFont:Print(
					state.autocompleteInfoText,
					infoTextX,
					infoBottom + floor(infoHeight * 0.34),
					inputFontSize * 0.92,
					"o"
				)
				if WG.guishader then
					WG.guishader.InsertRect(infoLeft, infoBottom, infoRight, infoTop, "chatinputinfo", "Chat")
				end
			else
				if WG.guishader then
					WG.guishader.RemoveRect("chatinputinfo")
				end
			end

			usedFont:End()
		end)
	end
end

function widget:FontsChanged()
	textInputDlist = glDeleteList(textInputDlist)
	updateTextInputDlist = true
	state.uiDirty = true
end

-- draws into uiTex (see state.updateUiCache), noting when the next shown line expires and how far the text reaches
drawUi = function(now)
	local expiry = math.huge
	local textLeft, textRight = math.huge, 0.0
	if not historyMode then
		-- draw background
		if backgroundOpacity > 0 and displayedChatLines > 0 then
			glColor(1, 1, 1, 0.1 * backgroundOpacity)
			local borderSize = 1
			RectRound(
				activationArea[1] - borderSize,
				activationArea[2] - borderSize,
				activationArea[3] + borderSize,
				activationArea[2]
					+ borderSize
					+ ((displayedChatLines + 1) * lineHeight)
					+ (displayedChatLines == maxLines and 0 or elementPadding),
				elementCorner * 1.2
			)

			glColor(0, 0, 0, backgroundOpacity)
			RectRound(
				activationArea[1],
				activationArea[2],
				activationArea[3],
				activationArea[2]
					+ ((displayedChatLines + 1) * lineHeight)
					+ (displayedChatLines == maxLines and 0 or elementPadding),
				elementCorner
			)
			if hovering then --and Spring.GetGameFrame() < 30*60*7 then
				font:Begin(true)
				font:SetTextColor(0.1, 0.1, 0.1, 0.66)
				font:Print(
					i18nStrings.shortcut,
					activationArea[3] - elementPadding - elementPadding,
					activationArea[2] + elementPadding + elementPadding,
					usedConsoleFontSize,
					"r"
				)
				font:End()
			end
		end

		-- draw console lines
		if consoleLines[1] then
			glPushMatrix()
			local consoleX = (vsx * posX) + backgroundPadding
			glTranslate(consoleX, (consolePosY * vsy) + (usedConsoleFontSize * 0.24), 0)
			local checkedLines = 0
			local i = #consoleLines
			while i > 0 do
				if now - consoleLines[i].startTime < lineTTL then
					textRight = math.max(textRight, consoleX + drawConsoleLine(i))
					expiry = mathMin(expiry, consoleLines[i].startTime + lineTTL)
				else
					break
				end
				checkedLines = checkedLines + 1
				if checkedLines >= maxConsoleLines then
					break
				end
				glTranslate(0, consoleLineHeight, 0)
				i = i - 1
			end
			if i - 1 > consoleLineCleanupTarget * 1.15 then
				consoleLines = cleanupLineTable(consoleLines, consoleLineCleanupTarget)
			end
			glPopMatrix()

			if #orgLines > orgLineCleanupTarget * 1.15 then
				orgLines = cleanupLineTable(orgLines, orgLineCleanupTarget)
			end
		end
	end

	-- draw chat lines or chat/console history ui panel
	if historyMode or chatLines[currentChatLine] then
		if #chatLines == 0 and historyMode == "chat" then
			font:Begin(true)
			font:SetTextColor(0.35, 0.35, 0.35, 0.66)
			font:Print(
				i18nStrings.nohistory,
				activationArea[1] + (activationArea[3] - activationArea[1]) / 2,
				activationArea[2] + elementPadding + elementPadding,
				usedConsoleFontSize * 1.1,
				"c"
			)
			font:End()
		end
		local checkedLines = 0
		glPushMatrix()
		local translatedX = (vsx * posX) + backgroundPadding
		local translatedY = vsy * (historyMode and scrollingPosY or posY) + backgroundPadding
		glTranslate(translatedX, translatedY, 0)
		local i = historyMode == "console" and currentConsoleLine or currentChatLine
		local usedMaxLines = maxLines
		if historyMode then
			usedMaxLines = maxLinesScroll
		end
		local width = floor(maxTimeWidth + (lineHeight * 0.75))
		while i > 0 do
			if (historyMode and historyMode == "console") or (chatLines[i] and not chatLines[i].ignore) then
				if historyMode or now - chatLines[i].startTime < lineTTL then
					if historyMode == "console" then
						-- R2T mode: no processConsoleLineGL needed
					else
						if chatLines[i].reprocess then
							chatLines[i].reprocess = nil
							local orgLineID = chatLines[i].orgLineID
							if orgLines[orgLineID] then
								local firstWordrappedChatLine = i
								for c = 1, 6 do
									if
										not chatLines[firstWordrappedChatLine - c]
										or chatLines[firstWordrappedChatLine - c].orgLineID ~= orgLineID
									then
										break
									else
										firstWordrappedChatLine = firstWordrappedChatLine - c
									end
								end
								processAddConsoleLine(
									orgLines[orgLineID][1],
									orgLines[orgLineID][2],
									orgLineID,
									firstWordrappedChatLine
								)
							end
						end
					end
					if historyMode then
						if historyMode == "console" then
							if consoleLines[i] and consoleLines[i].gameFrame then
								drawGameTime(consoleLines[i].gameFrame)
							end
						elseif chatLines[i] and chatLines[i].gameFrame then
							drawGameTime(chatLines[i].gameFrame)
						end
						glTranslate(width, 0, 0)
					else
						expiry = mathMin(expiry, chatLines[i].startTime + lineTTL)
					end
					local lineX = translatedX + (historyMode and width or 0)
					if historyMode == "console" then
						if consoleLines[i] then
							textRight = math.max(textRight, lineX + drawConsoleLine(i))
						end
					elseif chatLines[i] then
						local right, left = drawChatLine(i)
						textLeft = mathMin(textLeft, lineX + left)
						textRight = math.max(textRight, lineX + right)
					end
					if historyMode then
						glTranslate(-width, 0, 0)
					end
				else
					break
				end
				checkedLines = checkedLines + 1
				if checkedLines >= usedMaxLines then
					break
				end
				glTranslate(0, lineHeight, 0)
			end
			i = i - 1
		end
		glPopMatrix()

		-- show newest chat line while browsing history
		if historyMode then
			local lastUnignoredChatLineID = #chatLines
			local i = #chatLines
			while i > 0 do
				if not chatLines[i].ignore then
					lastUnignoredChatLineID = i
					break
				end
				i = i - 1
			end
			if chatLines[lastUnignoredChatLineID] and not chatLines[lastUnignoredChatLineID].ignore then
				if
					currentChatLine < lastUnignoredChatLineID
					and now - chatLines[lastUnignoredChatLineID].startTime < lineTTL
				then
					glPushMatrix()
					glTranslate(vsx * posX, vsy * (scrollingPosY - 0.02) - backgroundPadding, 0)
					local right, left = drawChatLine(lastUnignoredChatLineID)
					textLeft = mathMin(textLeft, vsx * posX + left)
					textRight = math.max(textRight, vsx * posX + right)
					expiry = mathMin(expiry, chatLines[lastUnignoredChatLineID].startTime + lineTTL)
					glPopMatrix()
				end
			end
		end
	end
	state.uiExpiry = expiry
	state.uiTextLeft, state.uiTextRight = textLeft, textRight
end

-- history view panel behind the lines: background element, player name column and scrollbar
function state.drawHistoryPanel(chatlogHeightDiff)
	UiElement(activationArea[1], activationArea[2] + chatlogHeightDiff, activationArea[3], activationArea[4])

	-- player name background
	if historyMode == "chat" then
		local gametimeEnd = floor(backgroundPadding + maxTimeWidth + (backgroundPadding * 0.75))
		local playernameEnd = gametimeEnd + maxPlayernameWidth + (lineSpaceWidth / 1.8)
		glColor(1, 1, 1, 0.045)
		RectRound(
			activationArea[1] + gametimeEnd,
			activationArea[2] + elementPadding + chatlogHeightDiff,
			activationArea[1] + playernameEnd,
			activationArea[4] - elementPadding,
			elementCorner * 0.66,
			0,
			0,
			0,
			0
		)
		-- vertical line at start and end
		glColor(1, 1, 1, 0.045)
		RectRound(
			activationArea[1] + playernameEnd - 1,
			activationArea[2] + elementPadding + chatlogHeightDiff,
			activationArea[1] + playernameEnd,
			activationArea[4] - elementPadding,
			0,
			0,
			0,
			0,
			0
		)
		RectRound(
			activationArea[1] + gametimeEnd,
			activationArea[2] + elementPadding + chatlogHeightDiff,
			activationArea[1] + gametimeEnd + 1,
			activationArea[4] - elementPadding,
			0,
			0,
			0,
			0,
			0
		)
	end

	local totalUnignoredChatLines = 0
	for i = 1, #chatLines do
		if not chatLines[i].ignore then
			totalUnignoredChatLines = totalUnignoredChatLines + 1
		end
	end

	local scrollbarMargin = floor(16 * widgetScale)
	local scrollbarWidth = floor(11 * widgetScale)
	UiScroller(
		floor(activationArea[3] - scrollbarMargin - scrollbarWidth),
		floor(activationArea[2] + chatlogHeightDiff + scrollbarMargin),
		floor(activationArea[3] - scrollbarMargin),
		floor(activationArea[4] - scrollbarMargin),
		historyMode == "console" and #consoleLines * lineHeight or totalUnignoredChatLines * lineHeight,
		historyMode == "console" and (currentConsoleLine - maxLinesScroll) * lineHeight
			or (currentChatLine - maxLinesScroll) * lineHeight
	)
end

-- draws rows bottom..top of the texture covering area, which holds premultiplied alpha
function state.blitUi(tex, area, bottom, top)
	local height = area[4] - area[2]
	gl.Blending(GL.ONE, GL.ONE_MINUS_SRC_ALPHA)
	glColor(1, 1, 1, 1)
	gl.Texture(tex)
	gl.TexRect(area[1], bottom, area[3], top, 0, (bottom - area[2]) / height, 1, (top - area[2]) / height)
	gl.Texture(false)
	gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
end

-- Redraws the lines into uiTex only when what they show changes: new or ignored lines, a line expiring,
-- scrolling, switching view or hovering (the shortcut hint). Every other frame just blits the texture.
function state.updateUiCache(now, chatlogHeightDiff)
	-- new lines also move the current line; only scrolling through history counts as a view change
	local viewChanged = historyMode ~= prevHistoryMode
		or (historyMode and (currentChatLine ~= prevCurrentChatLine or currentConsoleLine ~= prevCurrentConsoleLine))
		or hovering ~= state.uiHovering
		or maxLinesScroll ~= state.uiMaxLinesScroll
		or scrollingPosY ~= state.uiScrollingPosY
	if not viewChanged and not state.uiDirty and now < state.uiExpiry and currentChatLine == prevCurrentChatLine then
		return
	end
	-- content changes can wait for a draw-only frame, and bursts of new lines (console spam) are gathered
	if not viewChanged and (state.skipOptionalDrawWork or now - state.uiBuildTime < 0.05) then
		return
	end
	prevHistoryMode, prevCurrentChatLine, prevCurrentConsoleLine = historyMode, currentChatLine, currentConsoleLine
	state.uiHovering, state.uiMaxLinesScroll, state.uiScrollingPosY = hovering, maxLinesScroll, scrollingPosY
	state.uiDirty = false
	state.uiBuildTime = now

	local consoleShown = false
	if historyMode then
		glDeleteList(state.uiHistoryList)
		state.uiHistoryList = glCreateList(state.drawHistoryPanel, chatlogHeightDiff)
	else
		-- the background is sized by the number of chat lines shown, so count them before drawing
		displayedChatLines = 0
		local i = currentChatLine
		while i > 0 and displayedChatLines < maxLines do
			if chatLines[i] and not chatLines[i].ignore then
				if now - chatLines[i].startTime >= lineTTL then
					break
				end
				displayedChatLines = displayedChatLines + 1
			end
			i = i - 1
		end
		local lastConsoleLine = consoleLines[#consoleLines]
		consoleShown = lastConsoleLine and now - lastConsoleLine.startTime < lineTTL or false
		if displayedChatLines == 0 and not consoleShown then
			state.uiExpiry = math.huge
			state.uiShown = false
			return
		end
	end

	-- one texture covers both views: from below the history list (and its newest line notice) to above the console lines
	local historyBottomY = scrollingPosY
	if topbarArea then
		historyBottomY = floor(
			topbarArea[2] - elementMargin - backgroundPadding - backgroundPadding - (lineHeight * maxLinesScrollFull)
		) / vsy
	end
	local bottom = math.max(
		0,
		activationArea[2] + floor(vsy * (historyBottomY - posY)) - floor(0.02 * vsy) - backgroundPadding - lineHeight
	)
	local top = mathMin(vsy, activationArea[4] + 2)
	local outlineMargin = usedFontSize * 0.25
	local left, right
	for _ = 1, 2 do
		-- reach past the panel only for text that does (a long word, a name longer than any at load), and back once it is gone
		left = math.max(0, mathMin(activationArea[1] - 2, floor(state.uiTextLeft - outlineMargin)))
		right = math.max(activationArea[3] + 2, mathMin(vsx, math.ceil(state.uiTextRight + outlineMargin)))
		local area = state.uiArea
		if not area or area[1] ~= left or area[2] ~= bottom or area[3] ~= right or area[4] ~= top then
			if state.uiTex then
				gl.DeleteTexture(state.uiTex)
			end
			state.uiTex = gl.CreateTexture(floor(right - left), floor(top - bottom), {
				target = GL.TEXTURE_2D,
				fbo = true,
			})
			state.uiArea = { left, bottom, right, top }
		end
		if not state.uiTex then
			state.uiShown = false
			return
		end
		gl.R2tHelper.RenderInRect(state.uiTex, left, bottom, right, top, function()
			drawUi(now)
		end, true)
		if
			(left <= 0 or state.uiTextLeft - outlineMargin >= left)
			and (right >= vsx or state.uiTextRight + outlineMargin <= right)
		then
			break
		end
	end

	-- blit only the rows in use: the chat background and/or the console lines
	local blitBottom, blitTop = bottom, top
	if not historyMode then
		if displayedChatLines == 0 then
			blitBottom = math.max(bottom, floor(consolePosY * vsy - usedConsoleFontSize))
		else
			blitBottom = math.max(bottom, activationArea[2] - 2)
		end
		if not consoleShown then
			blitTop = mathMin(top, activationArea[2] + 2 + ((displayedChatLines + 1) * lineHeight) + elementPadding)
		end
	end
	glDeleteList(state.uiBlitList)
	state.uiBlitList = glCreateList(state.blitUi, state.uiTex, state.uiArea, blitBottom, blitTop)
	state.uiShown = true
end

-- the guishader blur behind the history view, re-registered only when its area changes
function state.setChatBlurArea(left, bottom, right, top)
	local area = state.chatBlurArea
	local guishader = WG.guishader
	if left then
		if
			guishader
			and (
				not area
				or area[1] ~= left
				or area[2] ~= bottom
				or area[3] ~= right
				or area[4] ~= top
				or area[5] ~= guishader
			)
		then
			guishader.InsertRect(left, bottom, right, top, "chat", "Chat")
			state.chatBlurArea = { left, bottom, right, top, guishader }
		end
	elseif area then
		if guishader then
			guishader.RemoveRect("chat")
		end
		state.chatBlurArea = nil
	end
end

-- Commands (area reclaim, build placement, ...) use the mouse and CTRL themselves,
-- so the chat box must not grab the cursor or clicks while one is active.
function state.hasActiveCommand()
	local _, activeCmdID = spGetActiveCommand()
	return activeCmdID ~= nil
end

drawTextInput = function()
	if handleTextInput then
		if showTextInput and updateTextInputDlist then
			drawChatInput()
		end
		if showTextInput and textInputDlist then
			glCallList(textInputDlist)
			drawChatInputCursor()
			-- button hover
			local x, y, _ = spGetMouseState()
			if state.hasActiveCommand() then
				return
			end
			local hoveredEmojiIndex, hoverLeft, hoverBottom, hoverRight, hoverTop = state.getEmojiPickerHoverRect(x, y)
			if hoveredEmojiIndex then
				Spring.SetMouseCursor("cursornormal")
				glColor(1, 1, 1, 0.14)
				RectRound(hoverLeft, hoverBottom, hoverRight, hoverTop, elementCorner * 0.35, 1, 1, 1, 1)
			end
			if
				state.emojiButtonRect
				and math_isInRect(
					x,
					y,
					state.emojiButtonRect[1],
					state.emojiButtonRect[2],
					state.emojiButtonRect[3],
					state.emojiButtonRect[4]
				)
			then
				Spring.SetMouseCursor("cursornormal")
				glColor(1, 1, 1, 0.075)
				RectRound(
					state.emojiButtonRect[1],
					state.emojiButtonRect[2],
					state.emojiButtonRect[3],
					state.emojiButtonRect[4],
					elementCorner * 0.6,
					1,
					1,
					1,
					1
				)
			end
			if
				inputMode ~= "label"
				and state.inputButtonRect
				and state.inputButtonRect[1]
				and math_isInRect(
					x,
					y,
					state.inputButtonRect[1],
					state.inputButtonRect[2],
					state.inputButtonRect[3],
					state.inputButtonRect[4]
				)
			then
				Spring.SetMouseCursor("cursornormal")
				glColor(1, 1, 1, 0.075)
				RectRound(
					state.inputButtonRect[1],
					state.inputButtonRect[2],
					state.inputButtonRect[3],
					state.inputButtonRect[4],
					elementCorner * 0.6,
					1,
					0,
					0,
					1
				)
			end
		elseif textInputDlist then
			-- input just closed: drop its list and blur regions once
			state.clearChatInputGuishader()
			if WG.guishader then
				WG.guishader.RemoveRect("chatinputautocomplete")
				WG.guishader.RemoveRect("chatinputinfo")
				WG.guishader.RemoveRect("chatinputemojipicker")
			end
			textInputDlist = glDeleteList(textInputDlist)
		end
	end
end

function widget:DrawScreen()
	-- Prefer a draw-only frame for cache rebuilds, but never defer them twice.
	state.skipOptionalDrawWork = state.gameFrameHappened and not state.deferredDrawWork
	state.deferredDrawWork = state.skipOptionalDrawWork
	state.gameFrameHappened = false

	if chobbyInterface then
		return
	end
	if not chatLines[1] and not consoleLines[1] and not showTextInput then
		return
	end

	local now = clock()
	local _, ctrl, _, _ = Spring.GetModKeyState()
	local x, y, b = spGetMouseState()
	local chatlogHeightDiff = historyMode and floor(vsy * (scrollingPosY - posY)) or 0

	if state.componentHidden or (hide and not historyMode) then
		state.setChatBlurArea(nil)
		drawTextInput()
		return
	end

	if
		(showHistoryWhenChatInput and showTextInput)
		or math_isInRect(
			x,
			y,
			activationArea[1],
			activationArea[2] + chatlogHeightDiff,
			activationArea[3],
			activationArea[4]
		)
		or (
			scrolling
			and math_isInRect(
				x,
				y,
				activationArea[1],
				activationArea[2] + chatlogHeightDiff,
				activationArea[3],
				activationArea[2]
			)
		)
	then
		hovering = true
	else
		if not showHistoryWhenChatInput or not showTextInput then
			hovering = false
			historyMode = false
			setCurrentChatLine(#chatLines)
		end
	end

	state.updateUiCache(now, chatlogHeightDiff)

	if historyMode then
		glCallList(state.uiHistoryList)
		state.setChatBlurArea(
			activationArea[1],
			activationArea[2] + chatlogHeightDiff,
			activationArea[3],
			activationArea[4]
		)
	elseif state.chatBlurArea then
		state.setChatBlurArea(nil)
	end

	local activeCmdID
	if ctrl or historyMode == "chat" then
		activeCmdID = select(2, spGetActiveCommand())
	end
	local ctrlHover = enableShortcutClick
		and ctrl
		and not activeCmdID
		and math_isInRect(
			x,
			y,
			activationArea[1],
			activationArea[2] + chatlogHeightDiff,
			activationArea[3],
			activationArea[4]
		)
	if ctrlHover or (historyMode and historyMode == "chat") then
		glPushMatrix()
		local translatedX = (vsx * posX) + backgroundPadding
		local translatedY = vsy * (historyMode and scrollingPosY or posY) + backgroundPadding
		glTranslate(translatedX, translatedY, 0)
		local i = currentChatLine
		local usedMaxLines = maxLines
		if historyMode then
			usedMaxLines = maxLinesScroll
		end
		local width = floor(maxTimeWidth + (lineHeight * 0.75))
		local checkedLines = 0
		while i > 0 do
			if chatLines[i] and not chatLines[i].ignore then
				if historyMode or now - chatLines[i].startTime < lineTTL or ctrlHover then
					local isClickableLine = chatLines[i].coords or chatLines[i].selectUnits
					if isClickableLine then
						local lineArea = {
							translatedX + width,
							translatedY + (lineHeight * checkedLines),
							floor(
								translatedX
									+ width
									+ (activationArea[3] - activationArea[1])
									- backgroundPadding
									- backgroundPadding
									- maxTimeWidth
									- (38 * widgetScale)
							),
							translatedY + (lineHeight * checkedLines) + lineHeight,
						}
						if
							not activeCmdID and math_isInRect(x, y, lineArea[1], lineArea[2], lineArea[3], lineArea[4])
						then
							UiSelectHighlight(
								lineArea[1] - translatedX,
								lineArea[2] - translatedY - (lineHeight * checkedLines),
								lineArea[3] - translatedX,
								lineArea[4] - translatedY - (lineHeight * checkedLines),
								nil,
								historyMode and (b and 0.4 or 0.3) or (b and 0.52 or 0.42)
							)
							if b then
								-- mapmark highlight
								if chatLines[i].coords then
									Spring.SetCameraTarget(
										chatLines[i].coords[1],
										chatLines[i].coords[2],
										chatLines[i].coords[3]
									)
								end
								-- unit share
								if chatLines[i].selectUnits then
									Spring.SelectUnitArray(chatLines[i].selectUnits)
									Spring.SendCommands("viewselection")
								end
							end
						end
					end
				else
					break
				end
				checkedLines = checkedLines + 1
				if checkedLines >= usedMaxLines then
					break
				end
				glTranslate(0, lineHeight, 0)
			end
			i = i - 1
		end
		glPopMatrix()
	end

	if state.uiShown then
		glCallList(state.uiBlitList)
	end
	drawTextInput()
end

local function runAutocompleteSet(wordsSet, searchStr, multi, lower)
	autocompleteWords = {}
	local charCount = slen(searchStr)
	for i, word in ipairs(wordsSet) do
		if
			slen(word) > charCount
			and (
				searchStr == ssub(word, 1, charCount)
				or (lower and searchStr:lower() == ssub(word:lower(), 1, charCount))
			)
		then
			autocompleteWords[#autocompleteWords + 1] = word
			if not autocompleteText then
				autocompleteText = ssub(word, charCount + 1)
				if not multi then
					return true
				end
			end
		end
	end
	return autocompleteText ~= nil
end

local loadedAutocompleteCommands = false
autocomplete = function(text, fresh)
	if inputMode == "label" then
		autocompleteText = nil
		state.autocompleteInfoText = nil
		state.autocompleteDisplayPrefix = nil
		autocompleteWords = {}
		return
	end

	if not loadedAutocompleteCommands then
		loadedAutocompleteCommands = true
	end
	refreshWidgetAutocompleteCommands()

	autocompleteText = nil
	state.autocompleteInfoText = nil
	state.autocompleteDisplayPrefix = nil
	if fresh then
		autocompleteWords = {}
	end
	if text == "" then
		return
	end
	local letters = ""
	local isCmd = ssub(text, 1, 1) == "/"
	local trailingSpace = ssub(text, -1) == " "
	local rawWords = {}
	local words = {}
	for word in (ssub(text, isCmd and 2 or 1)):gmatch("%S+") do
		rawWords[#rawWords + 1] = word
		words[#words + 1] = word
		letters = word
	end
	if isCmd and rawWords[1] == "set" and ((trailingSpace and #rawWords >= 2) or #rawWords > 2) then
		autocompleteWords = {}
		prevAutocompleteLetters = nil
	end
	if isCmd then
		if rawWords[1] == "luarules" and not state.gadgetAutocompleteRequestSent then
			local hasGadgetActions = false
			for _ in pairs(autocompleteCommandSources.synced) do
				hasGadgetActions = true
				break
			end
			if not hasGadgetActions then
				for _ in pairs(autocompleteCommandSources.unsynced) do
					hasGadgetActions = true
					break
				end
			end
			if not hasGadgetActions then
				state.gadgetAutocompleteRequestSent = true
				requestGadgetAutocompleteCommands()
			end
		end
	end
	local givecatLetters = getGivecatAutocompletePrefix(text)
	-- if there are still suggestions then try to continue before starting fresh with a new word
	if ssub(inputText, #text) == " " then
		letters = letters .. " "
		if autocompleteWords[1] then
			prevAutocompleteLetters = letters
		end
	else
		if prevAutocompleteLetters and autocompleteWords[1] then
			letters = prevAutocompleteLetters .. letters
			if isCmd then
				words = { [1] = letters }
			end
		else
			prevAutocompleteLetters = nil
		end
	end

	-- find autocompleteWords
	local usedCachedAutocompleteSet = false
	if givecatLetters ~= nil then
		state.autocompleteDisplayPrefix = givecatLetters
		runAutocompleteSet(autocompleteGivecatFilters, givecatLetters, allowMultiAutocomplete, true)
		if not autocompleteWords[1] and rawWords[1] == "luarules" and rawWords[2] == "givecat" and #rawWords == 3 then
			runAutocompleteSet(autocompleteUnitCodename, givecatLetters, allowMultiAutocomplete, true)
		end
	elseif autocompleteWords[2] then
		state.autocompleteDisplayPrefix = letters
		usedCachedAutocompleteSet = runAutocompleteSet(autocompleteWords, letters, allowMultiAutocomplete, true)
	else
		usedCachedAutocompleteSet = false
	end

	if not usedCachedAutocompleteSet and givecatLetters == nil then
		if #letters >= 2 then
			state.autocompleteDisplayPrefix = letters
			runAutocompleteSet(autocompletePlayernames, letters)
		end
		if not autocompleteWords[1] then
			local commandNode
			local commandAutocompleteSet
			if isCmd then
				local cmdTree = autocompleteGivecatFilters.cmdTree
				local typedFromLuarulesNode = rawWords[1] == "luarules" and rawWords[2] ~= nil
				if type(cmdTree) == "table" then
					if typedFromLuarulesNode then
						local luarulesNode = cmdTree.luarules
						if type(luarulesNode) == "table" then
							commandNode = luarulesNode[rawWords[2]]
						end
					elseif rawWords[1] then
						commandNode = cmdTree[rawWords[1]]
					end
				end
				if
					rawWords[1] == "set"
					and ((trailingSpace and #rawWords == 1) or (not trailingSpace and #rawWords == 2))
				then
					commandAutocompleteSet = autocompleteGivecatFilters.configParams
				end

				if type(commandNode) == "table" or commandAutocompleteSet then
					local paramNode = commandNode
					local paramStart = typedFromLuarulesNode and 3 or 2
					if not commandAutocompleteSet then
						local paramEnd = trailingSpace and #rawWords or (#rawWords - 1)
						for i = paramStart, paramEnd do
							if type(paramNode) ~= "table" then
								break
							end
							local token = rawWords[i]
							if not token or token == "" then
								break
							end
							local nextNode = paramNode[token]
							if nextNode == nil and ssub(token, 1, 2) == "no" and #token > 2 then
								nextNode = paramNode[ssub(token, 3)]
							end
							if nextNode == nil then
								break
							end
							paramNode = nextNode
						end
					end

					if not commandAutocompleteSet and rawWords[1] ~= "set" and type(paramNode) == "table" then
						local children = {}
						for key, value in pairs(paramNode) do
							if key ~= "_description" and (type(value) == "string" or type(value) == "table") then
								children[#children + 1] = key
							end
						end
						if #children > 0 then
							table.sort(children)
							commandAutocompleteSet = children
						end
					end
					local paramLetters = trailingSpace and "" or letters
					if commandAutocompleteSet and (trailingSpace or paramLetters ~= "") then
						state.autocompleteDisplayPrefix = paramLetters
						runAutocompleteSet(commandAutocompleteSet, paramLetters, allowMultiAutocomplete, true)
					end
				end
			end

			if isCmd then
				if
					not autocompleteWords[1]
					and words[1] == "luarules"
					and (#words == 1 or (#words == 2 and not trailingSpace))
				then
					local luarulesSearch = trailingSpace and "luarules " or "luarules"
					if #words == 2 and not trailingSpace then
						luarulesSearch = "luarules " .. words[2]
					end
					state.autocompleteDisplayPrefix = luarulesSearch
					runAutocompleteSet(autocompleteCommands, luarulesSearch, allowMultiAutocomplete)
				elseif not autocompleteWords[1] and #words <= 1 then
					state.autocompleteDisplayPrefix = letters
					runAutocompleteSet(autocompleteCommands, letters, allowMultiAutocomplete)
				elseif
					not autocompleteWords[1]
					and (
						rawWords[1] == "give"
						or (rawWords[1] == "luarules" and autocompleteGivecatFilters.unitCodenameCommands[rawWords[2]])
					)
				then
					state.autocompleteDisplayPrefix = letters
					runAutocompleteSet(autocompleteUnitCodename, letters, allowMultiAutocomplete)
				end
			else
				if ssub(letters, 1, 1) == ":" and #letters >= 2 then
					state.autocompleteDisplayPrefix = letters
					runAutocompleteSet(emojiAutocompleteAliases, letters, allowMultiAutocomplete)
				elseif #letters >= 2 then
					state.autocompleteDisplayPrefix = letters
					runAutocompleteSet(autocompleteUnitNames, letters, allowMultiAutocomplete, true)
				end
			end
		end
	end

	-- if prev autocomplete words didn't result in suggestions, redo it freshly
	if prevAutocompleteLetters and not autocompleteWords[1] and ssub(inputText, #text) ~= " " then
		prevAutocompleteLetters = nil
		autocomplete(text, true)
	elseif isCmd and not autocompleteWords[2] then
		local commandName
		local hasExactTypedCommand = false
		local typedFromLuarules = false
		if rawWords[1] then
			if rawWords[1] == "luarules" and rawWords[2] then
				commandName = rawWords[2]
				typedFromLuarules = true
				local exactLuarules = "luarules " .. commandName
				for i = 1, #autocompleteCommands do
					if autocompleteCommands[i] == exactLuarules then
						hasExactTypedCommand = true
						break
					end
				end
			else
				commandName = rawWords[1]
				for i = 1, #autocompleteCommands do
					if autocompleteCommands[i] == commandName then
						hasExactTypedCommand = true
						break
					end
				end
			end
		end

		if not hasExactTypedCommand and autocompleteWords[1] then
			if ssub(autocompleteWords[1], 1, 9) == "luarules " then
				commandName = ssub(autocompleteWords[1], 10)
				typedFromLuarules = true
			else
				commandName = autocompleteWords[1]:match("^(%S+)")
			end
		end

		if commandName then
			local cmdTree = autocompleteGivecatFilters.cmdTree
			local node
			if type(cmdTree) == "table" then
				if typedFromLuarules then
					local luarulesNode = cmdTree.luarules
					if type(luarulesNode) == "table" then
						node = luarulesNode[commandName]
					end
				else
					node = cmdTree[commandName]
				end
			end
			if type(node) == "string" then
				state.autocompleteInfoText = node
			elseif type(node) == "table" then
				if type(node._description) == "string" then
					state.autocompleteInfoText = node._description
				end
				local paramStart = typedFromLuarules and 3 or 2
				for i = paramStart, #rawWords do
					local token = rawWords[i]
					if not token or token == "" then
						break
					end
					local nextNode = node[token]
					if nextNode == nil and commandName == "set" then
						for key, value in pairs(node) do
							if type(key) == "string" and key:lower() == token:lower() then
								nextNode = value
								break
							end
						end
					end
					if nextNode == nil and ssub(token, 1, 2) == "no" and #token > 2 then
						nextNode = node[ssub(token, 3)]
					end
					if nextNode == nil then
						break
					end
					if type(nextNode) == "string" then
						state.autocompleteInfoText = nextNode
						break
					elseif type(nextNode) == "table" then
						if type(nextNode._description) == "string" then
							state.autocompleteInfoText = nextNode._description
						end
						node = nextNode
					else
						break
					end
				end
			end

			if not state.autocompleteInfoText then
				local isGadgetChatAction = autocompleteCommandSources.synced[commandName]
					or autocompleteCommandSources.unsynced[commandName]
				if typedFromLuarules and isGadgetChatAction then
					local rulesDescriptionKey = "cmd.luarules." .. commandName .. "._description"
					local rulesDescriptionValue = BAR.I18N(rulesDescriptionKey)
					if type(rulesDescriptionValue) == "string" and rulesDescriptionValue ~= rulesDescriptionKey then
						state.autocompleteInfoText = rulesDescriptionValue
					else
						local rulesKey = "cmd.luarules." .. commandName
						local rulesValue = BAR.I18N(rulesKey)
						if type(rulesValue) == "string" and rulesValue ~= rulesKey then
							state.autocompleteInfoText = rulesValue
						end
					end
				else
					local cmdDescriptionKey = "cmd." .. commandName .. "._description"
					local cmdDescriptionValue = BAR.I18N(cmdDescriptionKey)
					if type(cmdDescriptionValue) == "string" and cmdDescriptionValue ~= cmdDescriptionKey then
						state.autocompleteInfoText = cmdDescriptionValue
					else
						local cmdKey = "cmd." .. commandName
						local cmdValue = BAR.I18N(cmdKey)
						if type(cmdValue) == "string" and cmdValue ~= cmdKey then
							state.autocompleteInfoText = cmdValue
						end
					end
				end
			end
		end
	end
end

-- the limit counts bytes, the cursor counts characters: drops whole characters off the end
function state.limitInputText()
	if slen(inputText) <= maxTextInputChars then
		return
	end
	local cut = maxTextInputChars
	while cut > 0 and ssub(inputText, cut + 1, cut + 1):find("[\128-\191]") do
		cut = cut - 1
	end
	inputText = ssub(inputText, 1, cut)
	if inputTextPosition > utf8.len(inputText) then
		inputTextPosition = utf8.len(inputText)
	end
end

function state.insertInputTextAtCursor(text)
	if not text or text == "" then
		return
	end
	if inputSelectionStart and inputSelectionStart ~= inputTextPosition then
		local selStart = math.min(inputSelectionStart, inputTextPosition)
		local selEnd = math.max(inputSelectionStart, inputTextPosition)
		inputText = utf8.sub(inputText, 1, selStart) .. utf8.sub(inputText, selEnd + 1)
		inputTextPosition = selStart
		inputSelectionStart = nil
	end
	local replaceCharCount = inputTextInsertActive and 1 or 0
	if inputTextInsertActive then
		inputText = utf8.sub(inputText, 1, inputTextPosition)
			.. text
			.. utf8.sub(inputText, inputTextPosition + 1 + replaceCharCount)
	else
		inputText = utf8.sub(inputText, 1, inputTextPosition) .. text .. utf8.sub(inputText, inputTextPosition + 1)
	end
	inputTextPosition = inputTextPosition + utf8.len(text)
	state.limitInputText()
	inputHistory[#inputHistory] = inputText
	cursorBlinkTimer = 0
	autocomplete(inputText)
	updateTextInputDlist = true
	if WG.limitidlefps and WG.limitidlefps.update then
		WG.limitidlefps.update()
	end
end

function widget:TextInput(char) -- if it isn't working: chobby probably hijacked it
	if handleTextInput and not chobbyInterface and not Spring.IsGUIHidden() and showTextInput then
		if
			inputMode == "label"
			and (state.mapmarkTriggerDown or state.mapmarkTextInputPending or state.mapmarkAwaitingFreshKeyPress)
		then
			return true
		end
		state.insertInputTextAtCursor(char)
		return true
	end
end

function widget:cycleInputMode(reverse)
	local inputModeOrder = mySpec and { "", "s:" } or { "", "s:", "a:" }
	local modeIndex = table.getKeyOf(inputModeOrder, inputMode) or 1
	local direction = reverse and -1 or 1

	inputMode = inputModeOrder[(modeIndex - 1 + direction) % #inputModeOrder + 1]

	updateTextInputDlist = true
end

function widget:KeyRelease(key, mods, label, unicode, scanCode)
	-- Since we grab the keyboard, we need to specify a KeyRelease to make sure other release actions can be triggered
	if
		inputMode == "label"
		and state.mapmarkTriggerDown
		and (
			not state.mapmarkTriggerIdentityCaptured
			or key == state.mapmarkTriggerKey
			or (scanCode and scanCode == state.mapmarkTriggerScanCode)
		)
	then
		state.finishMapmarkTriggerWait()
		return true
	end
	if state.mapDrawActive and (key == state.mapDrawKey or (scanCode and scanCode == state.mapDrawScanCode)) then
		state.stopMapDraw()
		return true
	end
	return false
end

function widget:KeyPress(key, mods, isRepeat, label, unicode, scanCode, actions)
	if Spring.IsGUIHidden() or not handleTextInput then
		return
	end
	if
		inputMode == "label"
		and state.mapmarkAwaitingFreshKeyPress
		and not state.mapmarkTriggerDown
		and not state.mapmarkTextInputPending
		and not isRepeat
	then
		state.mapmarkAwaitingFreshKeyPress = false
	end

	local alt, ctrl, _, shift = Spring.GetModKeyState()

	if key == 13 or key == 271 then -- RETURN / keypad enter
		if showTextInput then
			if inputMode == "label" then
				local badWord = findBadWords(inputText)
				if badWord ~= nil and inputText ~= lastMessage then
					alertBadWords(badWord)
					lastMessage = inputText
					inputText = ""
				end
				if state.mapmarkWorldX and state.mapmarkWorldY and state.mapmarkWorldZ then
					Spring.MarkerAddPoint(
						state.mapmarkWorldX,
						state.mapmarkWorldY,
						state.mapmarkWorldZ,
						inputText,
						false
					)
				end
				cancelChatInput()
			elseif ctrl or alt or shift then
				-- switch mode
				if ctrl then
					inputMode = ""
				elseif alt and not mySpec then
					inputMode = (inputMode == "a:" and "" or "a:")
				else
					inputMode = (inputMode == "s:" and "" or "s:")
				end
			else
				-- send chat/cmd
				if inputText ~= "" then
					local executedInput = inputText
					if ssub(inputText, 1, 1) == "/" then
						local command = ssub(inputText, 2)
						if command == "lr" then
							command = "luaui reload"
						elseif command:lower():find("^take%f[%W]") then
							command = "luarules take2" .. ssub(command, 5)
						else
							local configKey, commandSuffix = command:match("^[sS][eE][tT]%s+(%S+)(.*)$")
							if configKey then
								for _, configParam in ipairs(autocompleteGivecatFilters.configParams) do
									if configParam:lower() == configKey:lower() then
										command = "set " .. configParam .. commandSuffix
										break
									end
								end
							end
						end
						commitInputHistory(executedInput)
						cancelChatInput()
						Spring.SendCommands(command)
					else
						local badWord = findBadWords(inputText)
						if badWord ~= nil and inputText ~= lastMessage then
							alertBadWords(badWord)
						else
							if inputMode == "a:" then
								Spring.SendAllyChat(inputText)
							elseif inputMode == "s:" then
								Spring.SendSpectatorChat(inputText)
							else
								Spring.SendPublicChat(inputText)
							end
							if state.serverGone then
								addChatLine(
									Spring.GetGameFrame(),
									LineTypes.System,
									"Connection",
									"\255\255\000\000" .. BAR.I18N("ui.chat.noConnection.prefix"),
									BAR.I18N("ui.chat.noConnection.message")
								)
							end
						end
						lastMessage = inputText
						commitInputHistory(executedInput)
						cancelChatInput()
					end
				else
					ensureInputHistoryDraft()
					cancelChatInput()
				end
			end
		else
			cancelChatInput()
			showTextInput = true
			if showHistoryWhenChatInput and not state.componentHidden then
				historyMode = "chat"
				maxLinesScroll = maxLinesScrollChatInput
			end
			widgetHandler.textOwner = self -- non handler = true: widgetHandler:OwnText()
			ensureInputHistoryDraft()
			if ctrl then
				inputMode = ""
			elseif alt then
				inputMode = mySpec and "s:" or "a:"
			elseif shift then
				inputMode = "s:"
			elseif inputMode == nil then
				-- First time opening chat - default to allies/spectators
				inputMode = mySpec and "s:" or "a:"
			end
			-- again just to be safe, had report locking could still happen
			Spring.SDLStartTextInput() -- because: touch chobby's text edit field once and widget:TextInput is gone for the game, so we make sure its started!
		end

		updateTextInputDlist = true
		return true
	end

	-- history view: PGUP/PGDN page through it, HOME/END jump to its oldest/newest line
	-- (while typing HOME/END move the text cursor, so there it takes CTRL + HOME/END)
	if historyMode then
		local page = key == 280 or key == 281
		if page or ((key == 278 or key == 279) and (ctrl or not showTextInput)) then
			state.scrollHistory(key == 280 or key == 278, page and maxLinesScroll or math.huge)
			return true
		end
	end

	if not showTextInput then
		return false
	end

	if ctrl and key == 118 then -- CTRL + V
		-- Delete selection if any
		if inputSelectionStart and inputSelectionStart ~= inputTextPosition then
			local selStart = math.min(inputSelectionStart, inputTextPosition)
			local selEnd = math.max(inputSelectionStart, inputTextPosition)
			inputText = utf8.sub(inputText, 1, selStart) .. utf8.sub(inputText, selEnd + 1)
			inputTextPosition = selStart
			inputSelectionStart = nil
		end
		local clipboardText = Spring.GetClipboard()
		inputText = utf8.sub(inputText, 1, inputTextPosition)
			.. clipboardText
			.. utf8.sub(inputText, inputTextPosition + 1)
		inputTextPosition = inputTextPosition + utf8.len(clipboardText)
		state.limitInputText()
		inputHistory[#inputHistory] = inputText
		cursorBlinkTimer = 0
		autocomplete(inputText, true)
	elseif ctrl and key == 99 then -- CTRL + C
		if inputSelectionStart and inputSelectionStart ~= inputTextPosition then
			local selStart = math.min(inputSelectionStart, inputTextPosition)
			local selEnd = math.max(inputSelectionStart, inputTextPosition)
			local selectedText = utf8.sub(inputText, selStart + 1, selEnd)
			Spring.SetClipboard(selectedText)
		end
	elseif ctrl and key == 120 then -- CTRL + X
		if inputSelectionStart and inputSelectionStart ~= inputTextPosition then
			local selStart = math.min(inputSelectionStart, inputTextPosition)
			local selEnd = math.max(inputSelectionStart, inputTextPosition)
			local selectedText = utf8.sub(inputText, selStart + 1, selEnd)
			Spring.SetClipboard(selectedText)
			inputText = utf8.sub(inputText, 1, selStart) .. utf8.sub(inputText, selEnd + 1)
			inputTextPosition = selStart
			inputSelectionStart = nil
			inputHistory[#inputHistory] = inputText
			cursorBlinkTimer = 0
			autocomplete(inputText, true)
		end
	elseif ctrl and key == 97 then -- CTRL + A
		inputSelectionStart = 0
		inputTextPosition = utf8.len(inputText)
		cursorBlinkTimer = 0
	elseif ctrl and key == 276 then -- CTRL + LEFT (word jump)
		if shift then
			if not inputSelectionStart then
				inputSelectionStart = inputTextPosition
			end
		else
			inputSelectionStart = nil
		end
		-- Move to previous word boundary
		local pos = inputTextPosition
		-- Skip any spaces before current position
		while pos > 0 and utf8.sub(inputText, pos, pos):match("%s") do
			pos = pos - 1
		end
		-- Skip the word
		while pos > 0 and not utf8.sub(inputText, pos, pos):match("%s") do
			pos = pos - 1
		end
		inputTextPosition = pos
		cursorBlinkTimer = 0
	elseif ctrl and key == 275 then -- CTRL + RIGHT (word jump)
		if shift then
			if not inputSelectionStart then
				inputSelectionStart = inputTextPosition
			end
		else
			inputSelectionStart = nil
		end
		-- Move to next word boundary
		local textLen = utf8.len(inputText)
		local pos = inputTextPosition
		-- Skip the current word
		while pos < textLen and not utf8.sub(inputText, pos + 1, pos + 1):match("%s") do
			pos = pos + 1
		end
		-- Skip any spaces after the word
		while pos < textLen and utf8.sub(inputText, pos + 1, pos + 1):match("%s") do
			pos = pos + 1
		end
		inputTextPosition = pos
		cursorBlinkTimer = 0
	elseif not alt and not ctrl then
		if key == 27 then -- ESC
			cancelChatInput()
		elseif key == 8 then -- BACKSPACE
			if inputSelectionStart and inputSelectionStart ~= inputTextPosition then
				-- Delete selection
				local selStart = math.min(inputSelectionStart, inputTextPosition)
				local selEnd = math.max(inputSelectionStart, inputTextPosition)
				inputText = utf8.sub(inputText, 1, selStart) .. utf8.sub(inputText, selEnd + 1)
				inputTextPosition = selStart
				inputSelectionStart = nil
				inputHistory[#inputHistory] = inputText
				prevAutocompleteLetters = nil
			elseif inputTextPosition > 0 then
				local deleteLen = state.getEmojiAliasDeleteLength(inputTextPosition, true)
				if deleteLen > 0 then
					inputText = utf8.sub(inputText, 1, inputTextPosition - deleteLen)
						.. utf8.sub(inputText, inputTextPosition + 1)
					inputTextPosition = inputTextPosition - deleteLen
				else
					inputText = utf8.sub(inputText, 1, inputTextPosition - 1)
						.. utf8.sub(inputText, inputTextPosition + 1)
					inputTextPosition = inputTextPosition - 1
				end
				inputHistory[#inputHistory] = inputText
				prevAutocompleteLetters = nil
			end
			cursorBlinkTimer = 0
			autocomplete(inputText, true)
		elseif key == 127 then -- DELETE
			if inputSelectionStart and inputSelectionStart ~= inputTextPosition then
				-- Delete selection
				local selStart = math.min(inputSelectionStart, inputTextPosition)
				local selEnd = math.max(inputSelectionStart, inputTextPosition)
				inputText = utf8.sub(inputText, 1, selStart) .. utf8.sub(inputText, selEnd + 1)
				inputTextPosition = selStart
				inputSelectionStart = nil
				inputHistory[#inputHistory] = inputText
			elseif inputTextPosition < utf8.len(inputText) then
				local deleteLen = state.getEmojiAliasDeleteLength(inputTextPosition, false)
				if deleteLen > 0 then
					inputText = utf8.sub(inputText, 1, inputTextPosition)
						.. utf8.sub(inputText, inputTextPosition + deleteLen + 1)
				else
					inputText = utf8.sub(inputText, 1, inputTextPosition) .. utf8.sub(inputText, inputTextPosition + 2)
				end
				inputHistory[#inputHistory] = inputText
			end
			cursorBlinkTimer = 0
			autocomplete(inputText, true)
		elseif key == 277 then -- INSERT
			inputTextInsertActive = not inputTextInsertActive
		elseif key == 276 then -- LEFT
			if shift then
				-- Start or extend selection
				if not inputSelectionStart then
					inputSelectionStart = inputTextPosition
				end
			else
				-- Clear selection
				inputSelectionStart = nil
			end
			local jumpLen = state.getEmojiAliasDeleteLength(inputTextPosition, true)
			if jumpLen > 0 then
				inputTextPosition = inputTextPosition - jumpLen
			else
				inputTextPosition = inputTextPosition - 1
			end
			if inputTextPosition < 0 then
				inputTextPosition = 0
			end
			cursorBlinkTimer = 0
		elseif key == 275 then -- RIGHT
			if shift then
				-- Start or extend selection
				if not inputSelectionStart then
					inputSelectionStart = inputTextPosition
				end
			else
				-- Clear selection
				inputSelectionStart = nil
			end
			local jumpLen = state.getEmojiAliasDeleteLength(inputTextPosition, false)
			if jumpLen > 0 then
				inputTextPosition = inputTextPosition + jumpLen
			else
				inputTextPosition = inputTextPosition + 1
			end
			if inputTextPosition > utf8.len(inputText) then
				inputTextPosition = utf8.len(inputText)
			end
			cursorBlinkTimer = 0
		elseif key == 278 or key == 280 then -- HOME / PGUP
			if shift then
				if not inputSelectionStart then
					inputSelectionStart = inputTextPosition
				end
			else
				inputSelectionStart = nil
			end
			inputTextPosition = 0
			cursorBlinkTimer = 0
		elseif key == 279 or key == 281 then -- END / PGDN
			if shift then
				if not inputSelectionStart then
					inputSelectionStart = inputTextPosition
				end
			else
				inputSelectionStart = nil
			end
			inputTextPosition = utf8.len(inputText)
			cursorBlinkTimer = 0
		elseif key == 273 and inputMode ~= "label" then -- UP
			inputSelectionStart = nil
			inputHistoryCurrent = inputHistoryCurrent - 1
			if inputHistoryCurrent < 1 then
				inputHistoryCurrent = 1
			end
			if inputHistory[inputHistoryCurrent] then
				inputText = inputHistory[inputHistoryCurrent]
			end
			inputTextPosition = utf8.len(inputText)
			cursorBlinkTimer = 0
			prevAutocompleteLetters = nil
			autocomplete(inputText, true)
		elseif key == 274 and inputMode ~= "label" then -- DOWN
			inputSelectionStart = nil
			inputHistoryCurrent = inputHistoryCurrent + 1
			if inputHistoryCurrent >= #inputHistory then
				inputHistoryCurrent = #inputHistory
			end
			inputText = inputHistory[inputHistoryCurrent]
			inputTextPosition = utf8.len(inputText)
			cursorBlinkTimer = 0
			prevAutocompleteLetters = nil
			autocomplete(inputText, true)
		elseif key == 9 and inputMode ~= "label" then -- TAB
			inputSelectionStart = nil
			if inputText == "" and not isRepeat then
				self:cycleInputMode(shift)
			elseif autocompleteText and autocompleteWords[1] then
				inputText = utf8.sub(inputText, 1, inputTextPosition)
					.. autocompleteText
					.. utf8.sub(inputText, inputTextPosition + 1)
				inputTextPosition = inputTextPosition + utf8.len(autocompleteText)
				state.limitInputText()
				inputHistory[#inputHistory] = inputText
				autocompleteText = nil
				autocompleteWords = {}
			end
		else
			-- regular chars/keys handled in widget:TextInput
		end
	end

	updateTextInputDlist = true
	return true
end

function widget:MousePress(x, y, button)
	if state.mapDrawActive then
		local worldX, worldY, worldZ = state.getMapmarkWorldPosition(x, y)
		if worldX and worldY and worldZ then
			local now = clock()
			if button == 1 then
				if now - state.mapDrawLastLeftClickTime < 0.3 then
					local triggerKey = state.mapDrawKey
					local triggerScanCode = state.mapDrawScanCode
					state.stopMapDraw()
					state.startMapmarkInput(worldX, worldY, worldZ, triggerKey, triggerScanCode, true)
					return true
				end
				state.mapDrawLastLeftClickTime = now
				state.mapDrawLastX = worldX
				state.mapDrawLastZ = worldZ
				state.mapDrawLastTime = now
			elseif button == 2 then
				Spring.MarkerAddPoint(worldX, worldY, worldZ, "", false)
			elseif button == 3 then
				Spring.MarkerErasePosition(worldX, worldY, worldZ)
				state.mapDrawLastTime = now
			end
		end
		return true
	end

	if button ~= 1 or not handleTextInput or not showTextInput or Spring.IsGUIHidden() then
		return false
	end
	if state.hasActiveCommand() then
		return false
	end
	state.emojiPickerPressFromButton = false

	if
		state.emojiPickerOpen
		and state.emojiPickerRect
		and math_isInRect(
			x,
			y,
			state.emojiPickerRect[1],
			state.emojiPickerRect[2],
			state.emojiPickerRect[3],
			state.emojiPickerRect[4]
		)
	then
		local localX = x - state.emojiPickerRect[1] - state.emojiPickerPadding
		local localY = state.emojiPickerRect[4] - y - state.emojiPickerPadding
		local stride = state.emojiPickerItemSize + state.emojiPickerPadding
		local col = math.floor(localX / stride)
		local row = math.floor(localY / stride)
		if
			col >= 0
			and col < state.emojiPickerColumns
			and row >= 0
			and (localX % stride) < state.emojiPickerItemSize
			and (localY % stride) < state.emojiPickerItemSize
		then
			local index = (row * state.emojiPickerColumns) + col + 1
			local alias = emojiAutocompleteAliases[index]
			if alias then
				state.insertInputTextAtCursor(alias)
				state.closeEmojiPicker()
				return true
			end
		end
	end

	if
		inputButton
		and state.emojiButtonRect
		and math_isInRect(
			x,
			y,
			state.emojiButtonRect[1],
			state.emojiButtonRect[2],
			state.emojiButtonRect[3],
			state.emojiButtonRect[4]
		)
	then
		state.emojiPickerOpenBeforePress = state.emojiPickerOpen
		state.emojiPickerOpen = true
		state.emojiPickerPressFromButton = true
		updateTextInputDlist = true
		return true
	end

	if state.emojiPickerOpen then
		state.closeEmojiPicker()
		updateTextInputDlist = true
	end

	if
		inputMode ~= "label"
		and inputButton
		and state.inputButtonRect
		and math_isInRect(
			x,
			y,
			state.inputButtonRect[1],
			state.inputButtonRect[2],
			state.inputButtonRect[3],
			state.inputButtonRect[4]
		)
	then
		self:cycleInputMode()
		return true
	end

	return false
end

function widget:MouseMove(x, y, dx, dy, button)
	if not state.mapDrawActive or (button ~= 1 and button ~= 3) then
		return
	end

	local now = clock()
	if now - state.mapDrawLastTime >= 0.05 then
		local worldX, worldY, worldZ = state.getMapmarkWorldPosition(x, y)
		if worldX and worldY and worldZ then
			if button == 1 and state.mapDrawLastX and state.mapDrawLastZ then
				local lastY = Spring.GetGroundHeight(state.mapDrawLastX, state.mapDrawLastZ) + 5
				Spring.MarkerAddLine(worldX, worldY, worldZ, state.mapDrawLastX, lastY, state.mapDrawLastZ, false)
				state.mapDrawLastX = worldX
				state.mapDrawLastZ = worldZ
			elseif button == 3 then
				Spring.MarkerErasePosition(worldX, worldY, worldZ)
			end
			state.mapDrawLastTime = now
		end
	end
	return true
end

function widget:MouseRelease(x, y, button)
	if state.mapDrawActive and (button == 1 or button == 2 or button == 3) then
		state.mapDrawLastX = nil
		state.mapDrawLastZ = nil
		return true
	end

	if button ~= 1 or not handleTextInput or not showTextInput or Spring.IsGUIHidden() then
		return false
	end

	if not state.emojiPickerPressFromButton then
		return false
	end

	state.emojiPickerPressFromButton = false

	local hoveredEmojiIndex = state.getEmojiPickerHoverRect(x, y)
	if hoveredEmojiIndex then
		local alias = emojiAutocompleteAliases[hoveredEmojiIndex]
		if alias then
			state.insertInputTextAtCursor(alias)
		end
		state.closeEmojiPicker()
		updateTextInputDlist = true
		return true
	end

	local releasedOnEmojiButton = inputButton
		and state.emojiButtonRect
		and math_isInRect(
			x,
			y,
			state.emojiButtonRect[1],
			state.emojiButtonRect[2],
			state.emojiButtonRect[3],
			state.emojiButtonRect[4]
		)
	local releasedInsidePicker = state.emojiPickerRect
		and math_isInRect(
			x,
			y,
			state.emojiPickerRect[1],
			state.emojiPickerRect[2],
			state.emojiPickerRect[3],
			state.emojiPickerRect[4]
		)

	if releasedOnEmojiButton and not state.emojiPickerOpenBeforePress then
		state.emojiPickerOpenBeforePress = false
		updateTextInputDlist = true
		return true
	end

	if releasedInsidePicker then
		state.emojiPickerOpenBeforePress = false
		updateTextInputDlist = true
		return true
	end

	state.closeEmojiPicker()
	updateTextInputDlist = true
	return true
end

-- scrolls the history view by scrollAmount lines (math.huge: to its oldest/newest line)
function state.scrollHistory(up, scrollAmount)
	if historyMode == "chat" then
		local scrollCount = 0
		local i = currentChatLine
		while i > 0 and i <= #chatLines do
			i = i + (up and -1 or 1)
			if chatLines[i] and not chatLines[i].ignore then
				currentChatLine = i
				scrollCount = scrollCount + 1
				if scrollCount == scrollAmount then
					break
				end
			end
		end
		if currentChatLine < maxLinesScroll then
			currentChatLine = maxLinesScroll
		end
	else
		if up then
			currentConsoleLine = currentConsoleLine - scrollAmount
			if currentConsoleLine < maxLinesScroll then
				currentConsoleLine = maxLinesScroll
				if currentConsoleLine > #consoleLines then
					currentConsoleLine = #consoleLines
				end
			end
		else
			currentConsoleLine = currentConsoleLine + scrollAmount
			if currentConsoleLine > #consoleLines then
				currentConsoleLine = #consoleLines
			end
			currentChatLine = currentChatLine + scrollAmount
			if currentChatLine > #chatLines then
				currentChatLine = #chatLines
			end
		end
	end
end

function widget:MouseWheel(up, value)
	if historyMode and not Spring.IsGUIHidden() then
		local alt, ctrl, meta, shift = Spring.GetModKeyState()
		state.scrollHistory(up, shift and maxLinesScroll or (ctrl and 3 or 1))
		return true
	else
		return false
	end
end

function widget:WorldTooltip(ttType, data1, data2, data3)
	local x, y, _ = spGetMouseState()
	local chatlogHeightDiff = historyMode and floor(vsy * (scrollingPosY - posY)) or 0
	if
		#chatLines > 0
		and not state.componentHidden
		and math_isInRect(
			x,
			y,
			activationArea[1],
			activationArea[2] + chatlogHeightDiff,
			activationArea[3],
			activationArea[4]
		)
	then
		return i18nStrings.scroll
	end
end

function widget:MapDrawCmd(playerID, cmdType, x, y, z, a, b, c)
	-- an ignored player's point is dropped and prints no "added point" line to pair with
	if cmdType == "point" and not (WG.ignoreList and WG.ignoreList.isPlayerIgnored(playerID)) then
		-- as the engine words it
		local line = (spGetPlayerInfo(playerID, false) or "") .. " added point: " .. (a or "")
		state.expectLine(line, { x, y, z })
	end
end

function widget:AddConsoleLine(lines, priority)
	if priority and priority == L_DEPRECATED and not isDevSingle then
		return
	end
	lines = lines:match("^%[f=[0-9]+%] (.*)$") or lines
	-- kept whole: only the start of a message says who sent it
	if sfind(lines, "[^\n]") then
		processAddConsoleLine(spGetGameFrame(), lines)
	end
end

-- the spectator chat filter changed (the options, /hidespecchat): the lines already there follow
function widget:SettingChanged(key)
	if key ~= "HideSpecChat" and key ~= "HideSpecChatPlayer" then
		return
	end
	hideSpecChat = (Spring.GetConfigInt("HideSpecChat", 0) == 1)
	hideSpecChatPlayer = (Spring.GetConfigInt("HideSpecChatPlayer", 1) == 1)
	local ignored = WG.ignoredAccounts or {}
	for i = 1, #chatLines do
		local line = chatLines[i]
		local spectatorLine = line.lineType == LineTypes.Spectator
		if not spectatorLine and line.lineType == LineTypes.Mapmark then
			-- spectator map points
			spectatorLine = playernames[line.playerName] and playernames[line.playerName][2] or false
		end
		if spectatorLine then
			if shouldHideSpecMessage() then
				line.ignore = true
			else
				line.ignore = ignored[line.playerName] and true or nil
			end
		end
	end
	state.uiDirty = true
end

function widget:TeamColorsChanged()
	for _, player in pairs(playernames) do
		if player[5] then
			local r, g, b = spGetTeamColor(player[3])
			if r then
				player[5] = { r, g, b }
				player[6] = ColorIsDark(r, g, b)
			end
		end
	end
	-- the names on the lines already there follow (a line's first row draws the name)
	for i = 1, #chatLines do
		local line = chatLines[i]
		local player = playernames[line.playerName]
		-- (not a battleroom line: that one has the name in brackets, in its own color)
		if line.gameFrame and player and player[5] and ssub(line.playerNameText or "", 5) == player[7] then
			local spectatorLine = line.playerNameTag ~= nil
			line.playerNameText, line.playerNameTag, line.playerFormerTeamSquare =
				getColoredPlayerName(line.playerName, line.gameFrame, spectatorLine)
			line.textOutline = not spectatorLine
				and (not player[8] or line.gameFrame < player[8])
				and ColorIsDark(player[5][1], player[5][2], player[5][3])
		end
	end
	state.uiDirty = true
end

function widget:ViewResize()
	vsx, vsy = Spring.GetViewGeometry()
	ui_scale = Spring.GetConfigFloat("ui_scale", 1)
	ui_opacity = Spring.GetConfigFloat("ui_opacity", 0.7)
	state.minimapViewportY = select(4, Spring.GetViewGeometry())

	widgetScale = vsy * 0.00075 * ui_scale

	UiElement = WG.FlowUI.Draw.Element
	UiScroller = WG.FlowUI.Draw.Scroller
	UiSelectHighlight = WG.FlowUI.Draw.SelectHighlight
	elementCorner = WG.FlowUI.elementCorner
	elementPadding = WG.FlowUI.elementPadding
	elementMargin = WG.FlowUI.elementMargin
	RectRound = WG.FlowUI.Draw.RectRound
	charSize = 21 * math.clamp(1 + ((1 - (vsy / 1200)) * 0.5), 1, 1.2) -- increase for small resolutions
	usedFontSize = charSize * widgetScale * fontsizeMult
	usedConsoleFontSize = usedFontSize * consoleFontSizeMult

	font = WG.fonts.getFont()
	font2 = WG.fonts.getFont(2, 1.2, 0.13, 20)
	font3 = WG.fonts.getFont(3)

	-- get longest player name and calc its width
	if not font then
		return
	end
	local nameFontSize = usedFontSize * 1.03
	local nameSpaceWidth = font2:GetTextWidth(" ") * nameFontSize
	local formerTeamSquareWidth = font2:GetTextWidth("■") * nameFontSize
	local nameTagWidth = font3:GetTextWidth(getChannelScopeLabel("SPEC")) * usedFontSize * channelTagSize
	local namePrefixWidth = formerTeamSquareWidth + nameSpaceWidth + nameTagWidth + nameSpaceWidth
	maxPlayernameWidth = namePrefixWidth
	for _, playerID in ipairs(playersList) do
		local name = spGetPlayerInfo(playerID, false)
		name = ((WG.playernames and WG.playernames.getPlayername) and WG.playernames.getPlayername(playerID)) or name
		local nameWidth = namePrefixWidth + font2:GetTextWidth(name) * nameFontSize
		if nameWidth > maxPlayernameWidth then
			maxPlayernameWidth = nameWidth
		end
	end
	maxTimeWidth = font3:GetTextWidth("00:00") * usedFontSize
	lineSpaceWidth = 24 * widgetScale
	lineHeight = floor(usedFontSize * lineHeightMult)
	consoleLineHeight = mathFloor(usedConsoleFontSize * lineHeightMult)
	backgroundPadding = elementPadding + floor(lineHeight * 0.5)

	local posY2 = 0.94
	if WG.topbar ~= nil then
		topbarArea = WG.topbar.GetPosition()
		posY2 = floor(topbarArea[2] - elementMargin) / vsy
		posX = topbarArea[1] / vsx
		scrollingPosY = floor(
			topbarArea[2] - elementMargin - backgroundPadding - backgroundPadding - (lineHeight * maxLinesScroll)
		) / vsy
	end
	consolePosY = floor((vsy * posY2) - backgroundPadding - (maxConsoleLines * consoleLineHeight)) / vsy
	posY = floor((consolePosY * vsy) - (backgroundPadding * 1.5) - (lineHeight * maxLines)) / vsy

	activationArea = {
		floor(vsx * posX),
		floor(vsy * posY),
		floor(vsx * posX2),
		floor(vsy * posY2),
	}
	consoleActivationArea = {
		floor(vsx * posX),
		floor(vsy * consolePosY),
		floor(vsx * posX2),
		floor(vsy * posY2),
	}

	local chatPanelWidth = activationArea[3] - activationArea[1]
	local chatTextStartOffset = maxTimeWidth + maxPlayernameWidth + lineSpaceWidth
	local chatTextEndMargin = floor(48 * widgetScale) -- clear of the history view's scrollbar
	lineMaxWidth =
		floor(math.max(120, chatPanelWidth - chatTextStartOffset - chatTextEndMargin - (backgroundPadding * 2)))
	consoleLineMaxWidth = floor((activationArea[3] - activationArea[1]) * 0.88)

	state.uiTextLeft, state.uiTextRight = math.huge, 0
	state.uiDirty = true
end

function widget:PlayerChanged(playerID)
	mySpec = spGetSpectatingState()
	myTeamID = spGetMyTeamID()
	local allyTeamID = Spring.GetLocalAllyTeamID()
	if myAllyTeamID ~= allyTeamID then
		myAllyTeamID = allyTeamID
		state.uiDirty = true
	end
	if mySpec and inputMode == "a:" then
		inputMode = "s:"
	end
	local name, _, isSpec, teamID, allyTeamID = spGetPlayerInfo(playerID, false)
	--local historyName = ((WG.playernames and WG.playernames.getPlayername) and WG.playernames.getPlayername(playerID)) or name
	if not playernames[name] then
		widget:PlayerAdded(playerID)
	else
		playernames[name][1] = allyTeamID
		playernames[name][3] = teamID
		if not isSpec and teamID and teamID ~= Spring.GetGaiaTeamID() then
			playernames[name][5] = { spGetTeamColor(teamID) }
		end
		if isSpec ~= playernames[name][2] then
			playernames[name][2] = isSpec
			if isSpec then
				playernames[name][8] = Spring.GetGameFrame() -- log frame of death
				if (not playernames[name][5]) and teamID and teamID ~= Spring.GetGaiaTeamID() then
					playernames[name][5] = { spGetTeamColor(teamID) }
				end
			end
		end
	end
end

function widget:PlayerAdded(playerID)
	local name, _, isSpec, teamID, allyTeamID = spGetPlayerInfo(playerID, false)
	local historyName = ((WG.playernames and WG.playernames.getPlayername) and WG.playernames.getPlayername(playerID))
		or name
	local teamColor = nil
	if teamID and teamID ~= Spring.GetGaiaTeamID() then
		local _, leader = spGetTeamInfo(teamID, false)
		if (not isSpec) or leader == playerID then
			teamColor = { spGetTeamColor(teamID) }
		end
	end
	playernames[name] = {
		allyTeamID,
		isSpec,
		teamID,
		playerID,
		teamColor,
		teamColor and ColorIsDark(teamColor[1], teamColor[2], teamColor[3]) or false,
		historyName,
	}
	autocompletePlayernames[#autocompletePlayernames + 1] = name
	if historyName ~= name then
		autocompletePlayernames[#autocompletePlayernames + 1] = historyName
	end
end

local function clearconsoleCmd(_, _, params)
	orgLines = {}
	chatLines = {}
	consoleLines = {}
	currentChatLine = 0
	currentConsoleLine = 0

	state.uiDirty = true
end

local function hidespecchatCmd(_, _, params)
	if params[1] then
		hideSpecChat = (params[1] == "1")
	else
		hideSpecChat = not hideSpecChat
	end
	Spring.SetConfigInt("HideSpecChat", hideSpecChat and 1 or 0)
	if hideSpecChat then
		spEcho("Hiding all spectator chat")
	else
		spEcho("Showing all spectator chat again")
	end
end

local function hidespecchatplayerCmd(_, _, params)
	if params[1] then
		hideSpecChatPlayer = (params[1] == "1")
	else
		hideSpecChatPlayer = not hideSpecChatPlayer
	end
	Spring.SetConfigInt("HideSpecChatPlayer", hideSpecChatPlayer and 1 or 0)
	if hideSpecChatPlayer then
		spEcho("Hiding all spectator chat when player")
	else
		spEcho("Showing all spectator chat when player again")
	end
end

local function preventhistorymodeCmd(_, _, params)
	showHistoryWhenCtrlShift = not showHistoryWhenCtrlShift
	enableShortcutClick = not enableShortcutClick
	if not showHistoryWhenCtrlShift then
		spEcho("Preventing toggling historymode via CTRL+SHIFT")
	else
		spEcho("Enabled toggling historymode via CTRL+SHIFT")
	end
end

function state.readAINames()
	for _, teamID in ipairs(Spring.GetTeamList()) do
		local _, playerID, _, isAiTeam, _, allyTeamID = spGetTeamInfo(teamID, false)
		if isAiTeam then
			local r, g, b = spGetTeamColor(teamID)
			local aiName = getAIName(teamID)
			playernames[aiName] = { allyTeamID, false, teamID, playerID, { r, g, b }, ColorIsDark(r, g, b), aiName }
			teamNames[teamID] = aiName
		end
	end
end

-- the AIs get their own names after the widgets have loaded
function widget:GameStart()
	state.readAINames()
end

function widget:Initialize()
	gameOver = Spring.IsGameOver()
	Spring.SDLStartTextInput() -- because: touch chobby's text edit field once and widget:TextInput is gone for the game, so we make sure its started!

	-- Ensure ColorString and ColorIsDark are initialized
	if not ColorString and BAR.Utilities and BAR.Utilities.Color then
		ColorString = BAR.Utilities.Color.ToString
		ColorIsDark = BAR.Utilities.Color.ColorIsDark
	end

	if WG.ignoredAccounts then
		ignoredAccounts = table.copy(WG.ignoredAccounts)
	end

	-- Initialize team data
	state.readAINames()
	local gaiaTeamID = Spring.GetGaiaTeamID()
	local teams = Spring.GetTeamList()
	for i = 1, #teams do
		local teamID = teams[i]
		local _, playerID, _, isAiTeam = spGetTeamInfo(teamID, false)
		if teamID == gaiaTeamID then
			teamNames[teamID] = "Gaia"
		elseif not isAiTeam then
			local name, _, spec, _ = spGetPlayerInfo(playerID, false)
			if not spec then
				teamNames[teamID] = name
			end
		end
	end

	widget:ViewResize()
	widget:PlayerChanged(Spring.GetLocalPlayerID())

	Spring.SendCommands("console 0")

	WG.chat = {}
	WG.chat.isInputActive = function()
		return showTextInput
	end
	WG.chat.isMapDrawActive = function()
		return state.mapDrawActive
	end
	WG.chat.startMapmarkInput = function(x, y, z, triggerKey, triggerScanCode)
		return state.startMapmarkInput(x, y, z, triggerKey, triggerScanCode)
	end
	WG.chat.getInputButton = function()
		return inputButton
	end
	WG.chat.setHide = function(value)
		hide = value
	end
	WG.chat.getHide = function()
		return hide
	end
	WG.chat.setChatInputHistory = function(value)
		showHistoryWhenChatInput = value
	end
	WG.chat.getChatInputHistory = function()
		return showHistoryWhenChatInput
	end
	WG.chat.setInputButton = function(value)
		inputButton = value
	end
	WG.chat.getHandleInput = function()
		return handleTextInput
	end
	WG.chat.setHandleInput = function(value)
		handleTextInput = value
		if not handleTextInput then
			cancelChatInput()
		end
		if not state.mapmarkTriggerDown and not state.mapmarkTextInputPending then
			Spring.SDLStartTextInput() -- because: touch chobby's text edit field once and widget:TextInput is gone for the game, so we make sure its started!
		end
	end
	WG.chat.getChatVolume = function()
		return sndChatFileVolume
	end
	WG.chat.setChatVolume = function(value)
		sndChatFileVolume = value
	end
	WG.chat.getBackgroundOpacity = function()
		return backgroundOpacity
	end
	WG.chat.setBackgroundOpacity = function(value)
		backgroundOpacity = value
		state.uiDirty = true
	end
	WG.chat.getMaxLines = function()
		return maxLines
	end
	WG.chat.setMaxLines = function(value)
		maxLines = value
		widget:ViewResize()
	end
	WG.chat.getMaxConsoleLines = function()
		return maxConsoleLines
	end
	WG.chat.setMaxConsoleLines = function(value)
		maxConsoleLines = value
		widget:ViewResize()
	end
	WG.chat.getFontsize = function()
		return fontsizeMult
	end
	WG.chat.setFontsize = function(value)
		fontsizeMult = value
		widget:ViewResize()
	end
	WG.chat.addChatLine = function(
		gameFrame,
		lineType,
		name,
		nameText,
		text,
		orgLineID,
		ignore,
		chatLineID,
		channelScope
	)
		addChatLine(gameFrame, lineType, name, nameText, text, orgLineID, ignore, chatLineID, true, channelScope)
	end
	WG.chat.addChatProcessor = function(id, func)
		if type(func) == "function" then
			chatProcessors[id] = func
		end
	end
	WG.chat.removeChatProcessor = function(id)
		chatProcessors[id] = nil
	end

	for orgLineID, params in ipairs(orgLines) do
		processAddConsoleLine(params[1], params[2], orgLineID)
	end

	widgetHandler.actionHandler:AddAction(self, "drawlabel", state.handleMapmarkAction, nil, "p")
	widgetHandler.actionHandler:AddAction(self, "drawinmap", state.handleMapDrawAction, nil, "pRr")
	widgetHandler.actionHandler:AddAction(self, "clearconsole", clearconsoleCmd, nil, "t")
	widgetHandler.actionHandler:AddAction(self, "hidespecchat", hidespecchatCmd, nil, "t")
	widgetHandler.actionHandler:AddAction(self, "hidespecchatplayer", hidespecchatplayerCmd, nil, "t")
	widgetHandler.actionHandler:AddAction(self, "preventhistorymode", preventhistorymodeCmd, nil, "t")

	for _, playerID in ipairs(playersList) do
		local name, _, isSpec, teamID, allyTeamID = spGetPlayerInfo(playerID, false)
		local historyName = (
			(WG.playernames and WG.playernames.getPlayername) and WG.playernames.getPlayername(playerID)
		) or name
		local teamColor = nil
		if teamID and teamID ~= Spring.GetGaiaTeamID() then
			local _, leader = spGetTeamInfo(teamID, false)
			if (not isSpec) or leader == playerID then
				teamColor = { spGetTeamColor(teamID) }
			end
		end
		playernames[name] = {
			allyTeamID,
			isSpec,
			teamID,
			playerID,
			teamColor,
			teamColor and ColorIsDark(teamColor[1], teamColor[2], teamColor[3]) or false,
			historyName,
		}
		autocompletePlayernames[#autocompletePlayernames + 1] = name
		if historyName ~= name then
			autocompletePlayernames[#autocompletePlayernames + 1] = historyName
		end
	end
end

function widget:Shutdown()
	glDeleteList(textInputDlist)
	glDeleteList(state.uiBlitList)
	glDeleteList(state.uiHistoryList)
	WG.chat = nil
	state.clearChatInputGuishader()
	if WG.guishader then
		WG.guishader.RemoveRect("chat")
		WG.guishader.RemoveRect("chatinputautocomplete")
		WG.guishader.RemoveRect("chatinputinfo")
	end
	if state.uiTex then
		gl.DeleteTexture(state.uiTex)
		state.uiTex = nil
	end

	widgetHandler.actionHandler:RemoveAction(self, "drawlabel", "p")
	widgetHandler.actionHandler:RemoveAction(self, "drawinmap", "pRr")
	widgetHandler.actionHandler:RemoveAction(self, "clearconsole")
	widgetHandler.actionHandler:RemoveAction(self, "hidespecchat")
	widgetHandler.actionHandler:RemoveAction(self, "hidespecchatplayer")
	widgetHandler.actionHandler:RemoveAction(self, "preventhistorymode")
end

function widget:GameOver()
	gameOver = true
end

local function escapePackedField(str)
	return (tostring(str):gsub("%%", "%%25"):gsub("|", "%%7C"):gsub(";", "%%3B"):gsub("\n", "%%0A"))
end

local function unescapePackedField(str)
	if not str or str == "" then
		return ""
	end
	return (str:gsub("%%(%x%x)", function(hex)
		return string.char(tonumber(hex, 16))
	end))
end

local function packOrgLines(lines)
	if not lines or #lines == 0 then
		return nil
	end

	local packed = {}
	for i = 1, #lines do
		local entry = lines[i]
		if type(entry) == "table" and type(entry[1]) == "number" and type(entry[2]) == "string" then
			packed[#packed + 1] = string.format("%d|%s", entry[1], escapePackedField(entry[2]))
		end
	end

	if #packed == 0 then
		return nil
	end

	return table.concat(packed, ";")
end

local function unpackOrgLines(packed)
	if type(packed) ~= "string" or packed == "" then
		return nil
	end

	local lines = {}
	for record in string.gmatch(packed, "([^;]+)") do
		local frameStr, packedText = string.match(record, "^([^|]+)|(.+)$")
		local frame = tonumber(frameStr)
		if frame and packedText then
			lines[#lines + 1] = { frame, unescapePackedField(packedText) }
		end
	end

	return lines
end

function widget:GetConfigData(data)
	local inputHistoryLimited = {}
	for k, v in ipairs(inputHistory) do
		if k >= (#inputHistory - 50) then
			inputHistoryLimited[#inputHistoryLimited + 1] = v
		end
	end

	local maxOrgLines = orgLineCleanupTarget
	if #orgLines > maxOrgLines then
		local prunedOrgLines = {}
		for i = 1, maxOrgLines do
			prunedOrgLines[i] = orgLines[(#orgLines - maxOrgLines) + i]
		end
		orgLines = prunedOrgLines
	end

	return {
		gameFrame = Spring.GetGameFrame(),
		gameID = Game.gameID and Game.gameID or Spring.GetGameRulesParam("GameID"),
		orgLinesPacked = gameOver and nil or packOrgLines(orgLines),
		orgLinesPackedFormat = 1,
		inputHistory = inputHistoryLimited,
		maxLines = maxLines,
		maxConsoleLines = maxConsoleLines,
		fontsizeMult = fontsizeMult,
		chatBackgroundOpacity = backgroundOpacity,
		sndChatFileVolume = sndChatFileVolume,
		shutdownTime = os.clock(),
		handleTextInput = handleTextInput,
		inputButton = inputButton,
		hide = hide,
		showHistoryWhenChatInput = showHistoryWhenChatInput,
		showHistoryWhenCtrlShift = showHistoryWhenCtrlShift,
		enableShortcutClick = enableShortcutClick,
		soundErrors = soundErrors,
		playernames = playernames,
		version = 1,
	}
end

function widget:SetConfigData(data)
	local loadedOrgLines = unpackOrgLines(data.orgLinesPacked) or data.orgLines
	if loadedOrgLines ~= nil then
		if
			Spring.GetGameFrame() > 0
			or (data.gameID and data.gameID == (Game.gameID and Game.gameID or Spring.GetGameRulesParam("GameID")))
		then
			if data.playernames then
				playernames = data.playernames
			end
			orgLines = loadedOrgLines
			if data.soundErrors then
				soundErrors = data.soundErrors
			end
		elseif data.gameID then
			prevGameID = data.gameID
			prevOrgLines = loadedOrgLines
		end
	end
	if data.inputHistory ~= nil then
		inputHistory = data.inputHistory
		inputHistoryCurrent = #inputHistory
	end
	if data.sndChatFileVolume ~= nil then
		sndChatFileVolume = data.sndChatFileVolume
	end
	if data.showHistoryWhenCtrlShift ~= nil then
		showHistoryWhenCtrlShift = data.showHistoryWhenCtrlShift
	end
	if data.enableShortcutClick ~= nil then
		enableShortcutClick = data.enableShortcutClick
	end
	if data.chatBackgroundOpacity ~= nil then
		backgroundOpacity = data.chatBackgroundOpacity
	end
	if data.hide ~= nil then
		hide = data.hide
	end
	if data.showHistoryWhenChatInput ~= nil then
		showHistoryWhenChatInput = data.showHistoryWhenChatInput
	end
	if data.maxLines ~= nil then
		maxLines = data.maxLines
	end
	if data.maxConsoleLines ~= nil then
		maxConsoleLines = data.maxConsoleLines
	end
	if data.fontsizeMult ~= nil then
		fontsizeMult = data.fontsizeMult
	end
	if data.inputButton ~= nil then
		inputButton = data.inputButton
	end
	if data.version ~= nil then
		if data.handleTextInput ~= nil then
			handleTextInput = data.handleTextInput
		end
	end
end
