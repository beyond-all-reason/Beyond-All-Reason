local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Player-TV",
		desc = "Automatically tracks players camera, (shows player-switch countdown on top of the playerlist)",
		author = "Floris",
		date = "January 2018",
		license = "GNU GPL, v2 or later",
		layer = -2,
		enabled = true,
	}
end

-- Localized functions for performance
local mathFloor = math.floor
local mathRandom = math.random
local tableSort = table.sort

-- Localized Spring API for performance
local spGetGameFrame = Spring.GetGameFrame
local spGetMyTeamID = Spring.GetLocalTeamID
local spGetMouseState = Spring.GetMouseState
local spGetViewGeometry = Spring.GetViewGeometry
local spGetSpectatingState = Spring.GetSpectatingState
local spGetPlayerList = Spring.GetPlayerList
local spGetTeamInfo = Spring.GetTeamInfo

--[[ Commands
	/playerview #playerID		(playerID is optional)
	/playertv #playerID			(playerID is optional)
	/playercamera
]]
--

local displayPlayername = true
local alwaysDisplayName = true
local playerChangeDelay = 40
local widgetHeight = 22

local parentPos = {}
local drawlistsCountdown = {}
local drawlistsPlayername = {}
local fontSize = 12 -- countdown font
local top, left, bottom, right = 0, 0, 0, 0
local rejoining = false
local initGameframe = spGetGameFrame()
local prevOrderID = 1

local currentTrackedPlayer
local playersTS = {}
local nextTrackingPlayerChange = os.clock() - 200
local savedTimeLeft -- seconds the tracked player had left before a luaui reload

local tsOrderedPlayers = {}

local teamList = Spring.GetTeamList()
local isSpec, fullview = spGetSpectatingState()
local myTeamID = spGetMyTeamID()
local myTeamPlayerID = select(2, Spring.GetTeamInfo(myTeamID))
local vsx, vsy = spGetViewGeometry()
local widgetScale = (0.7 + (vsx * vsy / 5000000))

local toggled = false
local toggled2 = not fullview
local drawlist = {}
local desiredLosmodeChanged = 0
local showTrackingButtons = true
local playerStateDirty = false
local playerNameDrawlistsDirty = false

local math_isInRect = math.isInRect

local playersList = spGetPlayerList()
local spGetTeamColor = Spring.GetTeamColor
local spGetPlayerInfo = Spring.GetPlayerInfo

local ColorIsDark = BAR.Utilities.Color.ColorIsDark

local aiTeams = {}
local teamColorKeys = {}
for i = 1, #teamList do
	local r, g, b, _ = spGetTeamColor(teamList[i])
	teamColorKeys[teamList[i]] = r .. "_" .. g .. "_" .. b
	local _, _, _, isAiTeam = Spring.GetTeamInfo(teamList[i], false)
	if isAiTeam then
		aiTeams[teamList[i]] = true
	end
end

local font, font2, lockPlayerID, toggleButton, toggleButton2, toggleButton3, backgroundGuishader, showBackgroundGuishader, scheduledSpecFullView, desiredLosmode
local RectRound, elementCorner, bgpadding
local guishaderWasActive = false

local anonymousMode = Spring.GetModOptions().teamcolors_anonymous_mode
local anonymousTeamColor = { BAR.Utilities.Color.GetAnonymousTeamColor() }

local function comparePlayerTs(a, b)
	return a[1] > b[1]
end

local function tsOrderPlayers()
	local prevCount = #tsOrderedPlayers
	local count = 0
	for i = 1, #playersList do
		local playerID = playersList[i]
		local playerTs = playersTS[playerID]
		if playerTs then
			local _, _, spec, _ = spGetPlayerInfo(playerID, false)
			if not spec then
				count = count + 1
				local orderedPlayer = tsOrderedPlayers[count]
				if orderedPlayer then
					orderedPlayer[1] = playerTs
					orderedPlayer[2] = playerID
				else
					tsOrderedPlayers[count] = { playerTs, playerID }
				end
			end
		end
	end
	for i = count + 1, prevCount do
		tsOrderedPlayers[i] = nil
	end
	tableSort(tsOrderedPlayers, comparePlayerTs)
end

local function updateTrackingButtonAvailability()
	local humanPlayers = 0
	playersList = spGetPlayerList()
	if isSpec and not Spring.CanSpectateAllTeams() then
		local myAllyTeam = Spring.GetMyAllyTeamID()
		for i = #playersList, 1, -1 do
			local _, _, spec, _, allyTeam = spGetPlayerInfo(playersList[i], false)
			if spec or allyTeam ~= myAllyTeam then
				table.remove(playersList, i)
			end
		end
	end
	for i = 1, #playersList do
		local playerID = playersList[i]
		local _, _, spec, team = spGetPlayerInfo(playerID, false)
		if not spec then
			local isDestroyable, isDead = select(3, spGetTeamInfo(team, false))
			if not isDestroyable and not isDead then
				humanPlayers = humanPlayers + 1
			end
		end
	end
	showTrackingButtons = humanPlayers > 0
	return humanPlayers
end

local function refreshPlayerState()
	local prevTeamID = myTeamID
	local prevTeamPlayerID = myTeamPlayerID
	local prevIsSpec = isSpec
	local prevFullview = fullview
	myTeamID = spGetMyTeamID()
	myTeamPlayerID = select(2, spGetTeamInfo(myTeamID))
	isSpec, fullview = spGetSpectatingState()
	if
		prevTeamID ~= myTeamID
		or prevTeamPlayerID ~= myTeamPlayerID
		or prevIsSpec ~= isSpec
		or prevFullview ~= fullview
	then
		updateDrawing = true
		playerNameDrawlistsDirty = true
	end
	local prevShowTrackingButtons = showTrackingButtons
	updateTrackingButtonAvailability()
	if prevShowTrackingButtons ~= showTrackingButtons then
		if not showTrackingButtons then
			toggled = false
			lockPlayerID = nil
		end
		updateDrawing = true
	end
	tsOrderPlayers()
end

local function clearPlayernameDrawlists()
	local cleared = false
	for name, playernameDrawlist in pairs(drawlistsPlayername) do
		gl.DeleteList(playernameDrawlist)
		drawlistsPlayername[name] = nil
		cleared = true
	end
	return cleared
end

local function GetSkill(playerID)
	local customtable = select(11, spGetPlayerInfo(playerID)) -- player custom table
	local tsMu = customtable.skill
	return tsMu and tonumber(tsMu:match("-?%d+%.?%d*")) or 0
end

local function SelectTrackingPlayer(playerID)
	local newTrackedPlayer
	local active = false
	local spec = false
	if playerID then
		_, active, spec = spGetPlayerInfo(playerID, false)
	end

	if playerID and not spec and active then
		newTrackedPlayer = playerID
	else
		local highestTs = 0
		for _, playerID in ipairs(playersList) do
			local _, active, spec = spGetPlayerInfo(playerID, false)
			if not spec and active then
				if playersTS[playerID] ~= nil and playersTS[playerID] > highestTs + mathRandom(-10, 10) then
					highestTs = playersTS[playerID]
					newTrackedPlayer = playerID
				end
			end
		end
	end

	if newTrackedPlayer ~= nil then
		currentTrackedPlayer = newTrackedPlayer

		-- the lock can change outside this widget, and Lockcamera cancels when given the player it already follows
		if WG.lockcamera and WG.lockcamera.GetPlayerID() ~= newTrackedPlayer then
			WG.lockcamera.SetPlayerID(newTrackedPlayer)
		end
	end
end

-- pairs, not #: these tables have gaps, and the countdown starts at 0
local function freeLists(lists)
	for _, list in pairs(lists) do
		gl.DeleteList(list)
	end
	return {}
end

local function createCountdownLists()
	drawlistsCountdown = freeLists(drawlistsCountdown)
	local i = 0
	local rightPadding = 10 * widgetScale
	while i < playerChangeDelay do
		drawlistsCountdown[i] = gl.CreateList(function()
			font:Begin()
			font:SetOutlineColor(0.15, 0.15, 0.15, 1)
			font:SetTextColor(0, 0, 0, 0.6)
			font:Print(
				i,
				right - rightPadding - (0.7 * widgetScale),
				bottom + (widgetHeight * 1.2 * widgetScale),
				fontSize * widgetScale,
				"rn"
			)
			font:Print(
				i,
				right - rightPadding + (0.7 * widgetScale),
				bottom + (widgetHeight * 1.2 * widgetScale),
				fontSize * widgetScale,
				"rn"
			)
			font:SetTextColor(0.88, 0.88, 0.88, 1)
			font:Print(
				i,
				right - rightPadding,
				bottom + (widgetHeight * 1.22 * widgetScale),
				fontSize * widgetScale,
				"rn"
			)
			font:End()
		end)
		i = i + 1
	end
end

local function refreshUiDrawing()
	drawlist = freeLists(drawlist)

	local buttonOpacity = 0.66
	local mult = 1

	drawlist[1] = gl.CreateList(function()
		local fontSize = (widgetHeight * widgetScale) * 0.5 * math.clamp(1 + ((1 - (vsy / 1200)) * 0.33), 1, 1.15)
		local canShowTrackingButtons = showTrackingButtons
		local showTvButton = canShowTrackingButtons and not aiTeams[myTeamID] and (isSpec or lockPlayerID)
		local showCameraButton = canShowTrackingButtons
			and isSpec
			and not toggled
			and not lockPlayerID
			and not aiTeams[myTeamID]
		local buttonAnchorLeft = right

		local text, color1, color2
		font:Begin()
		font:SetOutlineColor(0.15, 0.15, 0.15, 1)

		-- Player TV Button
		if showTvButton then
			if not toggled and not lockPlayerID then
				text = "\255\222\255\222   " .. BAR.I18N("ui.playerTV.playerTV") .. "    "
				color1 = { 0, 0.8 * mult, 0, buttonOpacity }
				color2 = { 0, 0.55 * mult, 0, buttonOpacity }
			else
				text = "\255\255\222\222   "
					.. (nextTrackingPlayerChange - os.clock() > -1 and BAR.I18N("ui.playerTV.cancelPlayerTV") or BAR.I18N(
						"ui.playerTV.cancelCamera"
					))
					.. "    "
				color1 = { 0.88 * mult, 0.1 * mult, 0.1 * mult, buttonOpacity }
				color2 = { 0.6 * mult, 0.05 * mult, 0.05 * mult, buttonOpacity }
			end
			local textWidth = font:GetTextWidth(text) * fontSize
			toggleButton = { buttonAnchorLeft - textWidth, bottom, buttonAnchorLeft, top }
			RectRound(
				toggleButton[1],
				toggleButton[2],
				toggleButton[3],
				toggleButton[4],
				elementCorner,
				1,
				0,
				1,
				0,
				color1,
				color2
			)
			RectRound(
				toggleButton[1] + bgpadding,
				toggleButton[2],
				toggleButton[3],
				toggleButton[4] - bgpadding,
				elementCorner * 0.66,
				1,
				0,
				1,
				0,
				{ 0.3, 0.3, 0.3, 0.25 * mult },
				{ 0.05, 0.05, 0.05, 0.25 * mult }
			)
			font:Print(
				text,
				toggleButton[3] - ((toggleButton[3] - toggleButton[1]) / 2),
				toggleButton[2] + (7 * widgetScale),
				fontSize,
				"oc"
			)
			buttonAnchorLeft = toggleButton[1] - bgpadding
		else
			toggleButton = { buttonAnchorLeft, bottom, buttonAnchorLeft, top }
		end

		-- Player Camera Button
		if showCameraButton then
			text = "\255\255\255\255   " .. BAR.I18N("ui.playerTV.playerCamera") .. "   "
			color1 = { 0.6 * mult, 0.6 * mult, 0.6 * mult, buttonOpacity }
			color2 = { 0.4 * mult, 0.4 * mult, 0.4 * mult, buttonOpacity }
			local textWidth = mathFloor(font:GetTextWidth(text) * fontSize)
			toggleButton3 = { buttonAnchorLeft - textWidth, bottom, buttonAnchorLeft, top }
			RectRound(
				toggleButton3[1],
				toggleButton3[2],
				toggleButton3[3],
				toggleButton3[4],
				elementCorner,
				1,
				1,
				0,
				toggleButton3[1] < left and 1 or 0,
				color1,
				color2
			)
			RectRound(
				toggleButton3[1] + bgpadding,
				toggleButton3[2],
				toggleButton3[3] - bgpadding,
				toggleButton3[4] - bgpadding,
				elementCorner * 0.66,
				1,
				1,
				0,
				toggleButton3[1] < left and 1 or 0,
				{ 0.3, 0.3, 0.3, 0.25 * mult },
				{ 0.05, 0.05, 0.05, 0.25 * mult }
			)
			font:Print(
				text,
				toggleButton3[3] - ((toggleButton3[3] - toggleButton3[1]) / 2),
				toggleButton3[2] + (7 * widgetScale),
				fontSize,
				"oc"
			)
			buttonAnchorLeft = toggleButton3[1] - bgpadding
		else
			toggleButton3 = { buttonAnchorLeft, bottom, buttonAnchorLeft, top }
		end

		-- Player Viewpoint Button
		if not Spring.CanSpectateAllTeams() then
			toggleButton2 = nil
			font:End()
			return
		end
		if not toggled2 then
			text = "\255\255\255\255   " .. BAR.I18N("ui.playerTV.playerView") .. "   "
			color1 = { 0.6 * mult, 0.6 * mult, 0.6 * mult, buttonOpacity }
			color2 = { 0.4 * mult, 0.4 * mult, 0.4 * mult, buttonOpacity }
		else
			text = "\255\255\255\255   " .. BAR.I18N("ui.playerTV.globalView") .. "   "
			color1 = { 0.88 * mult, 0.1 * mult, 0.1 * mult, buttonOpacity }
			color2 = { 0.6 * mult, 0.05 * mult, 0.05 * mult, buttonOpacity }
		end
		local textWidth = mathFloor(font:GetTextWidth(text) * fontSize)
		toggleButton2 = { buttonAnchorLeft - textWidth, bottom, buttonAnchorLeft, top }
		if isSpec then
			RectRound(
				toggleButton2[1],
				toggleButton2[2],
				toggleButton2[3],
				toggleButton2[4],
				elementCorner,
				1,
				1,
				0,
				toggleButton2[1] < left and 1 or 0,
				color1,
				color2
			)
			RectRound(
				toggleButton2[1] + bgpadding,
				toggleButton2[2],
				toggleButton2[3] - bgpadding,
				toggleButton2[4] - bgpadding,
				elementCorner * 0.66,
				1,
				1,
				0,
				toggleButton2[1] < left and 1 or 0,
				{ 0.3, 0.3, 0.3, 0.25 * mult },
				{ 0.05, 0.05, 0.05, 0.25 * mult }
			)
			font:Print(
				text,
				toggleButton2[3] - ((toggleButton2[3] - toggleButton2[1]) / 2),
				toggleButton2[2] + (7 * widgetScale),
				fontSize,
				"oc"
			)
		end
		font:End()
	end)
	if showTrackingButtons and not aiTeams[myTeamID] and (isSpec or lockPlayerID) then
		drawlist[2] = gl.CreateList(function()
			-- Player TV Button highlight
			if toggled or lockPlayerID then
				gl.Color(1 * mult, 0.2 * mult, 0.2 * mult, buttonOpacity)
			else
				gl.Color(0.2 * mult, 1 * mult, 0.2 * mult, buttonOpacity)
			end
			RectRound(toggleButton[1], toggleButton[2], toggleButton[3], toggleButton[4], elementCorner, 1, 1, 1, 0)
			gl.Color(0, 0, 0, 0.14 * mult)
			RectRound(
				toggleButton[1] + bgpadding,
				toggleButton[2],
				toggleButton[3],
				toggleButton[4] - bgpadding,
				elementCorner * 0.66,
				1,
				1,
				1,
				0
			)

			local text = "\255\255\225\225   "
				.. (nextTrackingPlayerChange - os.clock() > -1 and BAR.I18N("ui.playerTV.cancelPlayerTV") or BAR.I18N(
					"ui.playerTV.cancelCamera"
				))
				.. "    "
			if not toggled and not lockPlayerID then
				text = "\255\225\255\225   " .. BAR.I18N("ui.playerTV.playerTV") .. "    "
			end
			local fontSize = (widgetHeight * widgetScale) * 0.5 * math.clamp(1 + ((1 - (vsy / 1200)) * 0.33), 1, 1.15)
			local textWidth = mathFloor(font:GetTextWidth(text) * fontSize)
			font:Begin()
			font:SetOutlineColor(0.15, 0.15, 0.15, 1)
			font:Print(
				text,
				toggleButton[3] - (textWidth / 2),
				toggleButton[2] + (0.32 * widgetHeight * widgetScale),
				fontSize,
				"oc"
			)
			font:End()
		end)
	end
	drawlist[3] = gl.CreateList(function()
		-- Player Viewpoint Button highlight
		if not toggleButton2 then
			return
		end
		if toggled2 then
			gl.Color(0.85 * mult, 0.2 * mult, 0.2 * mult, 0.4 * mult)
		else
			gl.Color(0.85 * mult, 0.85 * mult, 0.85 * mult, 0.4 * mult)
		end
		RectRound(
			toggleButton2[1],
			toggleButton2[2],
			toggleButton2[3],
			toggleButton2[4],
			elementCorner,
			1,
			1,
			0,
			toggleButton2[1] < left and 1 or 0
		)
		gl.Color(0, 0, 0, 0.14 * mult)
		RectRound(
			toggleButton2[1] + bgpadding,
			toggleButton2[2],
			toggleButton2[3] - bgpadding,
			toggleButton2[4] - bgpadding,
			elementCorner * 0.66,
			1,
			1,
			0,
			toggleButton2[1] < left and 1 or 0
		)

		local text = "\255\255\255\244   " .. BAR.I18N("ui.playerTV.globalView") .. "   "
		if not toggled2 then
			text = "\255\255\255\255   " .. BAR.I18N("ui.playerTV.playerView") .. "   "
		end
		local fontSize = (widgetHeight * widgetScale) * 0.5 * math.clamp(1 + ((1 - (vsy / 1200)) * 0.33), 1, 1.15)
		local textWidth = mathFloor(font:GetTextWidth(text) * fontSize)
		font:Begin()
		font:SetOutlineColor(0.15, 0.15, 0.15, 1)
		font:Print(
			text,
			toggleButton2[3] - (textWidth / 2),
			toggleButton2[2] + (0.32 * widgetHeight * widgetScale),
			fontSize,
			"oc"
		)
		font:End()
	end)
	if showTrackingButtons and not toggled and not aiTeams[myTeamID] then
		drawlist[4] = gl.CreateList(function()
			-- Player Camera Button highlight
			if toggled2 then
				gl.Color(0.85 * mult, 0.2 * mult, 0.2 * mult, 0.4 * mult)
			else
				gl.Color(0.85 * mult, 0.85 * mult, 0.85 * mult, 0.4 * mult)
			end
			RectRound(
				toggleButton3[1],
				toggleButton3[2],
				toggleButton3[3],
				toggleButton3[4],
				elementCorner,
				1,
				1,
				0,
				toggleButton3[1] < left and 1 or 0
			)
			gl.Color(0, 0, 0, 0.14 * mult)
			RectRound(
				toggleButton3[1] + bgpadding,
				toggleButton3[2],
				toggleButton3[3] - bgpadding,
				toggleButton3[4] - bgpadding,
				elementCorner * 0.66,
				1,
				1,
				0,
				toggleButton3[1] < left and 1 or 0
			)

			local text = "\255\255\255\244   " .. BAR.I18N("ui.playerTV.playerCamera") .. "   "
			local fontSize = (widgetHeight * widgetScale) * 0.5 * math.clamp(1 + ((1 - (vsy / 1200)) * 0.33), 1, 1.15)
			local textWidth = mathFloor(font:GetTextWidth(text) * fontSize)
			font:Begin()
			font:SetOutlineColor(0.15, 0.15, 0.15, 1)
			font:Print(
				text,
				toggleButton3[3] - (textWidth / 2),
				toggleButton3[2] + (0.32 * widgetHeight * widgetScale),
				fontSize,
				"oc"
			)
			font:End()
		end)
	end

	if WG.guishader and (isSpec or lockPlayerID) then
		if backgroundGuishader then
			backgroundGuishader = gl.DeleteList(backgroundGuishader)
		end
		backgroundGuishader = gl.CreateList(function()
			if showTrackingButtons and not aiTeams[myTeamID] then
				RectRound(toggleButton[1], toggleButton[2], toggleButton[3], toggleButton[4], elementCorner, 1, 0, 0, 0)
			end
			if isSpec and toggleButton2 then
				RectRound(
					toggleButton2[1],
					toggleButton2[2],
					toggleButton2[3],
					toggleButton2[4],
					elementCorner,
					1,
					1,
					0,
					toggleButton2[1] < left and 1 or 0
				)
			end
			if showTrackingButtons and not toggled and not lockPlayerID and not aiTeams[myTeamID] then
				RectRound(
					toggleButton3[1],
					toggleButton3[2],
					toggleButton3[3],
					toggleButton3[4],
					elementCorner,
					1,
					1,
					0,
					toggleButton3[1] < left and 1 or 0
				)
			end
		end)
		WG.guishader.InsertDlist(backgroundGuishader, "playertv", true)
		showBackgroundGuishader = true
	else
		backgroundGuishader = WG.FlowUI.guishaderRemoveDlist(backgroundGuishader, "playertv")
	end
end

local function updatePosition()
	local prevPos = parentPos
	if WG.displayinfo ~= nil then
		parentPos = WG.displayinfo.GetPosition() -- returns {top,left,bottom,right,widgetScale}
	elseif WG.unittotals ~= nil then
		parentPos = WG.unittotals.GetPosition() -- returns {top,left,bottom,right,widgetScale}
	elseif WG.music ~= nil then
		parentPos = WG.music.GetPosition() -- returns {top,left,bottom,right,widgetScale}
	elseif WG.advplayerlist_api ~= nil then
		parentPos = WG.advplayerlist_api.GetPosition() -- returns {top,left,bottom,right,widgetScale}
	else
		local scale = (vsy / 880) * (1 + (Spring.GetConfigFloat("ui_scale", 1) - 1) / 1.25)
		parentPos = { 0, vsx - (220 * scale), 0, vsx, scale }
	end
	if parentPos[5] ~= nil then
		left = parentPos[2]
		bottom = parentPos[1]
		right = parentPos[4]
		top = parentPos[1] + mathFloor(widgetHeight * parentPos[5])
		widgetScale = parentPos[5]
		if
			prevPos[1] == nil
			or prevPos[1] ~= parentPos[1]
			or prevPos[2] ~= parentPos[2]
			or prevPos[5] ~= parentPos[5]
		then
			widget:ViewResize()
		end
	end
end

function widget:GameStart()
	isSpec, fullview = spGetSpectatingState()
	nextTrackingPlayerChange = os.clock() - 0.3
	tsOrderPlayers()
	if isSpec and not rejoining and toggled then
		SelectTrackingPlayer()
	end
	if isSpec or lockPlayerID then
		updateDrawing = true
	end
end

function widget:PlayerChanged(playerID)
	playerStateDirty = true
	if playerID == myTeamPlayerID then
		playerNameDrawlistsDirty = true
	end
	if not rejoining then
		if playerID == currentTrackedPlayer then
			SelectTrackingPlayer()
			updateDrawing = true
		end
	end
end

local function switchPlayerCam()
	local tsOrderedPlayerCount = #tsOrderedPlayers
	if tsOrderedPlayerCount == 0 then
		return
	end
	nextTrackingPlayerChange = os.clock() + playerChangeDelay
	if tsOrderedPlayerCount == 1 then
		SelectTrackingPlayer(tsOrderedPlayers[1][2])
		return
	end
	local scope = 1 + mathFloor(1 + tsOrderedPlayerCount / 1.33)
	if tsOrderedPlayerCount <= 2 then
		scope = 2
	elseif tsOrderedPlayerCount <= 6 then
		scope = 1 + mathFloor(1 + tsOrderedPlayerCount / 1.15)
	elseif tsOrderedPlayerCount <= 10 then
		scope = 1 + mathFloor(1 + tsOrderedPlayerCount / 1.22)
	end
	scope = math.min(scope, tsOrderedPlayerCount)
	local orderID = mathRandom(1, scope)

	local r = mathRandom()
	orderID = 1 + mathFloor((r * (r * r)) * scope)
	if orderID == prevOrderID then
		-- prevent same player POV again
		orderID = orderID - 1
		if orderID < 1 then
			orderID = math.min(2, tsOrderedPlayerCount)
		end
	end
	prevOrderID = orderID
	if tsOrderedPlayers[orderID] then
		SelectTrackingPlayer(tsOrderedPlayers[orderID][2])
	end
end

local sec = 0.5
local posCheckTimer = 0
function widget:Update(dt)
	if playerStateDirty then
		playerStateDirty = false
		refreshPlayerState()
	end
	if playerNameDrawlistsDirty then
		playerNameDrawlistsDirty = false
		if clearPlayernameDrawlists() then
			updateDrawing = true
		end
	end

	sec = sec + dt
	if sec > 1 then
		sec = 0

		-- check if team colors have changed
		local detectedChanges = false
		for i = 1, #teamList do
			local r, g, b, _ = spGetTeamColor(teamList[i])
			if teamColorKeys[teamList[i]] ~= r .. "_" .. g .. "_" .. b then
				teamColorKeys[teamList[i]] = r .. "_" .. g .. "_" .. b
				detectedChanges = true
			end
		end
		if detectedChanges then
			widget:ViewResize()
		end
	end

	-- throttle position updates and guishader check
	posCheckTimer = posCheckTimer + dt
	if posCheckTimer > 0.05 then
		posCheckTimer = 0
		local currentTeamID = spGetMyTeamID()
		if currentTeamID ~= myTeamID then
			myTeamID = currentTeamID
			myTeamPlayerID = select(2, spGetTeamInfo(myTeamID))
			updateDrawing = true
		end
		updatePosition()

		-- detect guishader toggle: force refresh when it comes back on
		local guishaderActive = WG.guishader ~= nil
		if guishaderActive and not guishaderWasActive then
			showBackgroundGuishader = nil
			updateDrawing = true
		end
		guishaderWasActive = guishaderActive

		-- a lock starts and ends in other widgets too (the player list, a broadcast that stops)
		local lockedPlayerID = WG.lockcamera and WG.lockcamera.GetPlayerID()
		if lockedPlayerID ~= lockPlayerID then
			lockPlayerID = lockedPlayerID
			updateDrawing = true
		end
	end

	-- non-spectator early exit: no buttons or tracking logic needed
	if not isSpec and not lockPlayerID then
		return
	end

	if scheduledSpecFullView ~= nil then
		-- this is needed else the minimap/world doesn't update properly
		Spring.SendCommands("specfullview")
		scheduledSpecFullView = scheduledSpecFullView - 1
		if scheduledSpecFullView == 0 then
			scheduledSpecFullView = nil
		end
	end
	if desiredLosmodeChanged + 0.3 > os.clock() then
		if desiredLosmode ~= Spring.GetMapDrawMode() then
			-- this is needed else the minimap/world doesn't update properly
			Spring.SendCommands("togglelos")
		end
	end

	local prevRejoining = rejoining
	if WG.rejoin then
		rejoining = WG.rejoin.showingRejoining()
	end
	if isSpec and toggled and spGetGameFrame() % 30 == 5 then
		if rejoining and prevRejoining ~= rejoining then
			SelectTrackingPlayer()
		elseif rejoining and WG.lockcamera and WG.lockcamera.GetPlayerID() ~= nil then
			WG.lockcamera.SetPlayerID()
			nextTrackingPlayerChange = 0
		end

		if currentTrackedPlayer ~= nil and not rejoining then
			local _, active, spec = spGetPlayerInfo(currentTrackedPlayer, false)
			if not active or spec then
				SelectTrackingPlayer()
			end
		end
	end
	if not toggled2 and not fullview then
		toggled2 = true
		updateDrawing = true
	elseif toggled2 and fullview then
		toggled2 = false
		updateDrawing = true
	end

	local mx, my = spGetMouseState()
	local prevButtonHovered = buttonHovered
	buttonHovered = nil
	if math_isInRect(mx, my, left, bottom, right, top) then
		if
			showTrackingButtons
			and not aiTeams[myTeamID]
			and (isSpec or lockPlayerID)
			and toggleButton ~= nil
			and drawlist[2]
			and math_isInRect(mx, my, toggleButton[1], toggleButton[2], toggleButton[3], toggleButton[4])
		then
			buttonHovered = 1
		end
		if
			isSpec
			and toggleButton2 ~= nil
			and drawlist[3]
			and math_isInRect(mx, my, toggleButton2[1], toggleButton2[2], toggleButton2[3], toggleButton2[4])
		then
			buttonHovered = 2
		end
		if
			(isSpec and not lockPlayerID)
			and not toggled
			and toggleButton3 ~= nil
			and drawlist[4]
			and math_isInRect(mx, my, toggleButton3[1], toggleButton3[2], toggleButton3[3], toggleButton3[4])
		then
			buttonHovered = 3
		end
	end
	if
		(buttonHovered and buttonHovered ~= prevButtonHovered)
		or (prevButtonHovered and prevButtonHovered ~= buttonHovered)
	then
		updateDrawing = true
	end

	if (isSpec or lockPlayerID) and not rejoining then
		if WG.tooltip and not toggled and not lockPlayerID then
			if buttonHovered and buttonHovered == 1 and not aiTeams[myTeamID] then
				Spring.SetMouseCursor("cursornormal")
				WG.tooltip.ShowTooltip("playertv", BAR.I18N("ui.playerTV.tooltip"))
			end
			if buttonHovered and buttonHovered == 2 then
				Spring.SetMouseCursor("cursornormal")
				WG.tooltip.ShowTooltip("playertv", BAR.I18N("ui.playerTV.playerViewTooltip"))
			end
			if buttonHovered and buttonHovered == 3 then
				Spring.SetMouseCursor("cursornormal")
				WG.tooltip.ShowTooltip("playertv", BAR.I18N("ui.playerTV.playerCameraTooltip"))
			end
		end

		-- Player TV: switch player
		if toggled and os.clock() > nextTrackingPlayerChange and spGetGameFrame() > initGameframe + 70 then
			switchPlayerCam()
		end
	end
end

local function drawContent()
	local gameFrame = spGetGameFrame()
	if (rejoining or gameFrame == 0) and not lockPlayerID then
		if WG.guishader then
			WG.guishader.RemoveDlist("playertv")
		end
	elseif backgroundGuishader and not showBackgroundGuishader then
		WG.guishader.InsertDlist(backgroundGuishader, "playertv", true)
		showBackgroundGuishader = true
	end

	-- hover highlight
	if drawlist[1] then
		gl.PushMatrix()
		gl.CallList(drawlist[1])
		gl.PopMatrix()
		local mx, my, _ = spGetMouseState()
		if
			showTrackingButtons
			and not aiTeams[myTeamID]
			and (isSpec or lockPlayerID)
			and toggleButton ~= nil
			and drawlist[2]
			and math_isInRect(mx, my, toggleButton[1], toggleButton[2], toggleButton[3], toggleButton[4])
		then
			gl.CallList(drawlist[2])
		end
		if
			isSpec
			and toggleButton2 ~= nil
			and drawlist[3]
			and math_isInRect(mx, my, toggleButton2[1], toggleButton2[2], toggleButton2[3], toggleButton2[4])
		then
			gl.CallList(drawlist[3])
		end
		if
			(isSpec and not lockPlayerID)
			and not toggled
			and toggleButton3 ~= nil
			and drawlist[4]
			and math_isInRect(mx, my, toggleButton3[1], toggleButton3[2], toggleButton3[3], toggleButton3[4])
		then
			gl.CallList(drawlist[4])
		end
	end

	if displayPlayername then
		if WG.advplayerlist_api and WG.lockcamera then
			if myTeamPlayerID and alwaysDisplayName and isSpec then
				local name, _, spec, _, _, _, _, _, _ = spGetPlayerInfo(myTeamPlayerID, false)
				name = (
					(WG.playernames and WG.playernames.getPlayername) and WG.playernames.getPlayername(myTeamPlayerID)
				) or name
				if select(4, Spring.GetTeamInfo(myTeamID, false)) then -- is AI?
					local _, _, _, aiName = Spring.GetAIInfo(myTeamID)
					local niceName = Spring.GetGameRulesParam("ainame_" .. myTeamID)
					name = niceName or aiName
					name = BAR.I18N("ui.playersList.aiName", { name = name })
				end
				if not name then
					name = "---"
				end
				-- create player name
				if not drawlistsPlayername[name] then
					drawlistsPlayername[name] = gl.CreateList(function()
						local r, g, b = 1, 1, 1
						if (not isSpec) and anonymousMode ~= "disabled" then
							r, g, b = anonymousTeamColor[1], anonymousTeamColor[2], anonymousTeamColor[3]
						elseif not spec then
							r, g, b, _ = spGetTeamColor(myTeamID)
						end
						font2:Begin()
						font2:SetTextColor(r, g, b, 1)
						if ColorIsDark(r, g, b) then
							font2:SetOutlineColor(1, 1, 1, 1)
						else
							font2:SetOutlineColor(0, 0, 0, 1)
						end
						font2:Print(name, vsx * 0.985, vsy * 0.0215, 26 * widgetScale, "ron")
						font2:End()
					end)
				end
				-- draw player name
				if drawlistsPlayername[name] then
					gl.PushMatrix()
					gl.Translate(0, top, 0)
					gl.CallList(drawlistsPlayername[name])
					gl.PopMatrix()
				end
			end
		end
	end
end

function widget:DrawScreen()
	if updateDrawing then
		updateDrawing = false
		refreshUiDrawing()
		if right - left >= 1 and top - bottom >= 1 then
			uiTexTopExtra = mathFloor(vsy * 0.06)
			uiTexLeftExtra = mathFloor(vsy * 0.08)
			if not uiTex then
				uiTex = gl.CreateTexture(
					(mathFloor(right - left) + uiTexLeftExtra),
					(mathFloor(top - bottom) + uiTexTopExtra),
					{
						target = GL.TEXTURE_2D,
						format = GL.RGBA8,
						fbo = true,
					}
				)
			end
			gl.R2tHelper.RenderToTexture(uiTex, function()
				gl.Translate(-1, -1, 0)
				gl.Scale(2 / ((right - left) + uiTexLeftExtra), 2 / ((top - bottom) + uiTexTopExtra), 0)
				gl.Translate(-left + uiTexLeftExtra, -bottom, 0)
				drawContent()
			end, true)
		end
	end

	if uiTex then
		gl.R2tHelper.BlendTexRect(uiTex, left - uiTexLeftExtra, bottom, right, top + uiTexTopExtra, true)

		-- outside the texture, which is only drawn again on a change
		if toggled and not rejoining then
			local countDown = mathFloor(nextTrackingPlayerChange - os.clock())
			if drawlistsCountdown[countDown] ~= nil then
				gl.CallList(drawlistsCountdown[countDown])
			end
		end
	end
end

local function togglePlayerTV(state)
	if not showTrackingButtons or aiTeams[myTeamID] then
		toggled = false
		updateDrawing = true
		return
	end
	prevOrderID = nil
	currentTrackedPlayer = nil
	if (state ~= nil and not state) or toggled or lockPlayerID then
		toggled = false
		toggled2 = false
		if WG.lockcamera then
			WG.lockcamera.SetPlayerID()
		end
		nextTrackingPlayerChange = 0
		lockPlayerID = nil
		updateDrawing = true
	elseif not rejoining then
		toggled = true
		toggled2 = true
		if WG.lockcamera and WG.lockcamera.SetLosMode then
			WG.lockcamera.SetLosMode("los")
		end
		switchPlayerCam()
		updateDrawing = true
	end
end

local function togglePlayerCamera()
	prevOrderID = nil
	currentTrackedPlayer = nil
	toggled2 = true
	if WG.lockcamera then
		WG.lockcamera.SetPlayerID(myTeamPlayerID)
	end
	lockPlayerID = nil
	updateDrawing = true
end

local function togglePlayerView(state)
	if isSpec and not Spring.CanSpectateAllTeams() then
		return
	end
	prevOrderID = nil
	currentTrackedPlayer = nil
	toggled2 = (state ~= nil and state or not toggled2)
	if not toggled2 then
		-- global viewpoint
		if not fullview then
			Spring.SendCommands("specfullview")
		end
		if WG.lockcamera and WG.lockcamera.SetLosMode then
			WG.lockcamera.SetLosMode("normal")
		elseif Spring.GetMapDrawMode() == "los" then
			Spring.SendCommands("togglelos")
		end
	else
		-- player viewpoint
		if fullview then
			scheduledSpecFullView = 2 -- this is needed else the minimap/world doesn't update properly
			Spring.SendCommands("specfullview")
		end
		if WG.lockcamera and WG.lockcamera.SetLosMode then
			WG.lockcamera.SetLosMode("los")
		elseif Spring.GetMapDrawMode() ~= "los" then
			desiredLosmode = "los"
			desiredLosmodeChanged = os.clock()
		end
	end
	updateDrawing = true
end

local function playerviewCmd(_, _, params)
	if params[1] then
		local playerID = tonumber(params[1])
		local teamID = select(4, spGetPlayerInfo(playerID))
		if teamID then
			Spring.SendCommands("specteam " .. teamID)
		end
	end
	togglePlayerView()
end

local function playercameraCmd(_, _, params)
	togglePlayerCamera()
end

local function playertvCmd(_, _, params)
	if params[1] then
		local playerID = tonumber(params[1])
		local teamID = select(4, spGetPlayerInfo(playerID))
		if teamID and WG.lockcamera and WG.lockcamera.SetPlayerID then
			Spring.SendCommands("specteam " .. teamID)
			WG.lockcamera.SetPlayerID(playerID)
		else
			togglePlayerTV()
		end
	else
		togglePlayerTV()
	end
end

function widget:Initialize()
	widget:ViewResize()
	isSpec, fullview = spGetSpectatingState()

	if isSpec and not fullview then
		toggled2 = true
	end
	if WG.advplayerlist_api == nil then
		widgetHandler:RemoveWidget()
		return
	end

	for _, playerID in ipairs(playersList) do
		local _, _, spec, _ = spGetPlayerInfo(playerID, false)
		if not spec then
			playersTS[playerID] = GetSkill(playerID)
		end
	end
	updateTrackingButtonAvailability()
	if not showTrackingButtons then
		toggled = false
		lockPlayerID = nil
	end
	-- Lockcamera keeps its player through a luaui reload: stay with them for the time they had left
	if toggled and savedTimeLeft and WG.lockcamera then
		currentTrackedPlayer = WG.lockcamera.GetPlayerID()
		if currentTrackedPlayer then
			nextTrackingPlayerChange = os.clock() + savedTimeLeft
		end
	end
	-- if humanPlayers == 0 then
	-- 	widgetHandler:RemoveWidget()
	-- 	return
	-- end

	tsOrderPlayers()

	updatePosition()
	WG.playertv = {}
	---Where the PlayerTV panel sits, so a neighbour can stack against it.
	---@return DockedPanelPosition position
	WG.playertv.GetPosition = function()
		return { top, left, bottom, right, widgetScale }
	end
	WG.playertv.isActive = function()
		return (toggled and isSpec)
	end
	WG.playertv.GetPlayerChangeDelay = function()
		return playerChangeDelay
	end
	WG.playertv.SetPlayerChangeDelay = function(value)
		playerChangeDelay = value
		createCountdownLists()
	end
	WG.playertv.GetAlwaysDisplayName = function()
		return alwaysDisplayName
	end
	WG.playertv.SetAlwaysDisplayName = function(value)
		alwaysDisplayName = value
		updateDrawing = true
	end

	widgetHandler:AddAction("playerview", playerviewCmd, nil, "t")
	widgetHandler:AddAction("playercamera", playercameraCmd, nil, "t")
	widgetHandler:AddAction("playertv", playertvCmd, nil, "t")
end

function widget:MousePress(mx, my, mb)
	if Spring.IsGUIHidden() then
		return
	end
	if isSpec or lockPlayerID then
		-- player tv
		if
			showTrackingButtons
			and not aiTeams[myTeamID]
			and toggleButton ~= nil
			and math_isInRect(mx, my, toggleButton[1], toggleButton[2], toggleButton[3], toggleButton[4])
		then
			if mb == 1 then
				togglePlayerTV()
			end
			return true
		end
		-- player viewpoint
		if
			isSpec
			and toggleButton2 ~= nil
			and math_isInRect(mx, my, toggleButton2[1], toggleButton2[2], toggleButton2[3], toggleButton2[4])
		then
			isSpec, fullview = spGetSpectatingState()
			if mb == 1 then
				togglePlayerView()
			end
			return true
		end
		-- player camera
		if
			showTrackingButtons
			and (isSpec or lockPlayerID)
			and toggleButton3 ~= nil
			and math_isInRect(mx, my, toggleButton3[1], toggleButton3[2], toggleButton3[3], toggleButton3[4])
		then
			isSpec, fullview = spGetSpectatingState()
			if mb == 1 then
				togglePlayerCamera()
			end
			return true
		end
	end
end

function widget:ViewResize()
	vsx, vsy = spGetViewGeometry()

	bgpadding = WG.FlowUI.elementPadding
	elementCorner = WG.FlowUI.elementCorner
	RectRound = WG.FlowUI.Draw.RectRound

	font = WG.fonts.getFont()
	font2 = WG.fonts.getFont(2, 2, 0.2, 3)

	drawlistsPlayername = freeLists(drawlistsPlayername)
	if WG.guishader and backgroundGuishader then
		if backgroundGuishader then
			backgroundGuishader = gl.DeleteList(backgroundGuishader)
		end
		showBackgroundGuishader = nil
	end
	drawlist = freeLists(drawlist)

	if uiTex then
		gl.DeleteTexture(uiTex)
		uiTex = nil
	end

	updateDrawing = true

	createCountdownLists()
end

function widget:Shutdown()
	drawlistsCountdown = freeLists(drawlistsCountdown)
	drawlistsPlayername = freeLists(drawlistsPlayername)
	if WG.guishader then
		WG.guishader.DeleteDlist("playertv")
	end
	drawlist = freeLists(drawlist)
	if uiTex then
		gl.DeleteTexture(uiTex)
		uiTex = nil
	end
	if toggled and WG.lockcamera then
		WG.lockcamera.SetPlayerID()
	end

	widgetHandler:RemoveAction("playerview")
	widgetHandler:RemoveAction("playercamera")
	widgetHandler:RemoveAction("playertv")
end

function widget:GetConfigData(data)
	return {
		toggled = toggled,
		timeLeft = toggled and nextTrackingPlayerChange - os.clock() or nil,
		alwaysDisplayName = alwaysDisplayName,
		playerChangeDelay = playerChangeDelay,
	}
end

function widget:SetConfigData(data)
	if spGetGameFrame() > 0 and data.toggled ~= nil then
		toggled = data.toggled
		savedTimeLeft = data.timeLeft
	end
	if data.alwaysDisplayName ~= nil then
		alwaysDisplayName = data.alwaysDisplayName
	end
	if data.playerChangeDelay then
		playerChangeDelay = data.playerChangeDelay
	end
end

function widget:LanguageChanged()
	widget:ViewResize()
end
