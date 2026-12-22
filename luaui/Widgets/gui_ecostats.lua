--if #Spring.GetAllyTeamList()-1 > 16 then
--	return
--end

local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Ecostats",
		desc = "Display team eco",
		author = "Floris (original by Jools)",
		date = "nov, 2015",
		license = "GNU GPL, v2 or later",
		layer = 1,
		enabled = true,
		component = "ecostats",
	}
end

-- Localized functions for performance
local mathCeil = math.ceil
local mathFloor = math.floor
local mathMax = math.max
local mathClamp = math.clamp
local mathSin = math.sin
local mathIsInRect = math.isInRect
local stringFormatSI = string.formatSI
local pairs = pairs
local ipairs = ipairs
local type = type
local select = select
local osClock = os.clock

-- Localized Spring API for performance
local spGetGameFrame = Spring.GetGameFrame
local spGetMyTeamID = Spring.GetLocalTeamID
local spEcho = Spring.Echo
local spGetSpectatingState = Spring.GetSpectatingState
local spGetGameSeconds = Spring.GetGameSeconds
local spGetGameSpeed = Spring.GetGameSpeed
local spGetTeamUnitCount = Spring.GetTeamUnitCount
local spGetMyAllyTeamID = Spring.GetLocalAllyTeamID
local spGetTeamList = Spring.GetTeamList
local spGetTeamInfo = Spring.GetTeamInfo
local spGetPlayerInfo = Spring.GetPlayerInfo
local spGetTeamColor = Spring.GetTeamColor
local spGetTeamResources = Spring.GetTeamResources
local spGetUnitResources = Spring.GetUnitResources
local spGetMyPlayerID = Spring.GetLocalPlayerID
local spGetGaiaTeamID = Spring.GetGaiaTeamID
local spGetAllyTeamList = Spring.GetAllyTeamList
local spIsReplay = Spring.IsReplay
local spGetLocalAllyTeamID = Spring.GetLocalAllyTeamID
local spGetViewGeometry = Spring.GetViewGeometry
local spGetTeamStartPosition = Spring.GetTeamStartPosition
local spGetTeamUnitDefCount = Spring.GetTeamUnitDefCount
local spGetUnitIsDead = Spring.GetUnitIsDead
local spGetTeamUnitsByDefs = Spring.GetTeamUnitsByDefs
local spGetUnitDefID = Spring.GetUnitDefID
local spGetMouseState = Spring.GetMouseState
local spSetMouseCursor = Spring.SetMouseCursor
local spGetConfigFloat = Spring.GetConfigFloat

-- Localized GL API
local glColor = gl.Color
local glTexRect = gl.TexRect
local glTexture = gl.Texture
local glDeleteTexture = gl.DeleteTexture
local glGetViewSizes = gl.GetViewSizes
local GL_SRC_ALPHA = GL.SRC_ALPHA
local GL_ONE_MINUS_SRC_ALPHA = GL.ONE_MINUS_SRC_ALPHA

local cfgResText = true
local cfgSticktotopbar = true
local cfgRemoveDead = false
local cfgTrackReclaim = true

local teamData = {}
local allyData = {}
local allyIDdata = {}
local allyTeamRanking = nil
local reclaimerUnits = {}
local avgData = {}
local uiElementRects = {}
local uiElementRectsCount = 0
local tooltipAreas = {}
local teamTooltipAreas = {}
local guishaderRects = {}
local guishaderRectsDlists = {}
local guishaderWasActive = false
local lastTextListUpdate = os.clock() - 10
local lastBarsUpdate = os.clock() - 10
local gamestarted = false
local gameover = false
local inSpecMode = false

-- Consolidated scratch/cache table to stay under 200-local limit
local eco = {
	ecoKey = {}, -- ecoKey[allyID] = 'ecostats_' .. allyID
	ecoTeamKey = {}, -- ecoTeamKey[tID] = 'ecostats_team_' .. tID
	isTeamRealCache = {},
	isTeamRealDirty = true,
	gameSeconds = 0,
	-- pre-computed geometry (refreshed on resize)
	tctSpecDxOffset = 0,
	tctBorderOffset = 0,
}
local isReplay = spIsReplay()
local myAllyID = spGetLocalAllyTeamID()
local vsx, vsy = spGetViewGeometry()
local topbarShowButtons = true
local prevTopbar = false

local sin = mathSin
local floor = mathFloor
local math_isInRect = mathIsInRect

local RectRound, UiElement

local font

local Button = {}

local lastPlayerChange = 0
local aliveAllyTeams = 0
local right = true
local widgetHeight = 0
local widgetWidth = 125
local tH = 40 -- team row height
local WBadge = 14 -- width of player badge (team rect)
local HBadge = 14 -- width of player badge (team rect)
local cW = 100 -- column width
local ctrlDown = false
local textsize = 14
local maxPlayers = 0
local refreshCaptions = false
local maxMetal, maxEnergy = 0, 0

local ui_scale = tonumber(spGetConfigFloat("ui_scale", 1) or 1)

local maxTeamsize = 0
local allyTeamListLen = #spGetAllyTeamList()
for i = 0, allyTeamListLen - 1 do
	local teamListLen = #spGetTeamList(i)
	if teamListLen > maxTeamsize then
		maxTeamsize = teamListLen
	end
end
local playerScale = mathClamp(14 / maxTeamsize, 0.15, 1)

local widgetScale = 0.95 + (vsx * vsy / 7500000) -- only used for rounded corners atm
local sizeMultiplier = 1
local borderPadding = 4.5
local avgFrames = 8
local xRelPos, yRelPos = 1, 1
local widgetPosX, widgetPosY = xRelPos * vsx, yRelPos * vsy
local teamListLen = #spGetTeamList()
local allyTeamListLen2 = #spGetAllyTeamList()
local singleTeams = (teamListLen - 1 == allyTeamListLen2 - 1)
local enableStartposbuttons = not BAR.Utilities.Gametype.IsFFA() -- spots won't match when ffa
local myFullview = select(2, spGetSpectatingState())
local myTeamID = spGetMyTeamID()
local myPlayerID = spGetMyPlayerID()
local gaiaID = spGetGaiaTeamID()
local gaiaAllyID = select(6, spGetTeamInfo(gaiaID, false))

local images = {
	bar = "LuaUI/Images/ecostats/bar.png",
	barbg = "LuaUI/Images/ecostats/barbg.png",
	barglowcenter = ":n:LuaUI/Images/ecostats/barglow-center.png",
	barglowedge = ":n:LuaUI/Images/ecostats/barglow-edge.png",
}

local comDefs = {}
local comDefList = {}
local reclaimerUnitDefs = {}
local reclaimerDefIDList = {}
for udefID, def in ipairs(UnitDefs) do
	if def.isBuilder and not def.isFactory then
		reclaimerUnitDefs[udefID] = { def.metalMake, def.energyMake }
		reclaimerDefIDList[#reclaimerDefIDList + 1] = udefID
	end
	if def.customParams.iscommander then
		comDefs[udefID] = true
		comDefList[#comDefList + 1] = udefID
	end
end

local function getTeamSums(allyIndex)
	local tE, tEr, tM, tMr, sx, sy = 0, 0, 0, 0, 0, 0
	local teamList = allyData[allyIndex].teams
	local teamListLen = #teamList
	for i = 1, teamListLen do
		local tID = teamList[i]
		if tID ~= gaiaID then
			local d = teamData[tID]
			if d then
				tE = tE + (d.einc or 0)
				tEr = tEr + (d.erecl or 0)
				tM = tM + (d.minc or 0)
				tMr = tMr + (d.mrecl or 0)
				sx = sx + (d.startx or 0)
				sy = sy + (d.starty or 0)
			end
		end
	end
	return tE, tEr, tM, tMr, sx, sy
end

local function isTeamRealUncached(allyID)
	local leaderID, isDead, unitCount, leaderName
	for _, tID in ipairs(spGetTeamList(allyID)) do
		_, leaderID, isDead = spGetTeamInfo(tID, false)
		unitCount = spGetTeamUnitCount(tID)
		leaderName = spGetPlayerInfo(leaderID, false)
		leaderName = ((WG.playernames and WG.playernames.getPlayername) and WG.playernames.getPlayername(leaderID))
			or leaderName
		if leaderName ~= nil or isDead or unitCount > 0 then
			return true
		end
	end
	return false
end

local function refreshIsTeamRealCache()
	if not eco.isTeamRealDirty then
		return
	end
	eco.isTeamRealDirty = false
	for _, data in ipairs(allyData) do
		local aID = data.aID
		if aID then
			eco.isTeamRealCache[aID] = isTeamRealUncached(aID)
		end
	end
end

local function isTeamReal(allyID)
	if allyID == nil then
		return false
	end
	local cached = eco.isTeamRealCache[allyID]
	if cached ~= nil then
		return cached
	end
	local result = isTeamRealUncached(allyID)
	eco.isTeamRealCache[allyID] = result
	return result
end

local function isTeamAlive(allyID)
	local teams = allyData[allyID + 1].teams
	local teamsLen = #teams
	for i = 1, teamsLen do
		local tID = teams[i]
		if teamData[tID] and not teamData[tID].isDead then
			return true
		end
	end
	return false
end

local function getNbTeams()
	local nbTeams = 0
	for _, data in ipairs(allyData) do
		if #data.teams > 0 then
			nbTeams = nbTeams + 1
		end
	end
	return nbTeams
end

local function getMaxPlayers()
	local maxPlayers = 0
	local myNum
	for _, data in ipairs(allyData) do
		myNum = #data.teams
		if myNum > maxPlayers then
			maxPlayers = myNum
		end
	end
	return maxPlayers
end

local function getNbPlacedPositions(teamID)
	local nbPlayers = 0
	local startx, starty, active, leaderID, leaderName, isDead

	for _, pID in ipairs(spGetTeamList(teamID)) do
		if teamData[pID] == nil then
			spEcho("getNbPlacedPositions returned nil:", teamID)
			return nil
		end
		leaderID = teamData[pID].leaderID
		if leaderID == nil then
			spEcho("getNbPlacedPositions returned nil:", teamID)
			return nil
		end
		startx = teamData[pID].startx or -1
		starty = teamData[pID].starty or -1
		active = teamData[pID].active
		leaderName, active = spGetPlayerInfo(leaderID, false)
		leaderName = ((WG.playernames and WG.playernames.getPlayername) and WG.playernames.getPlayername(leaderID))
			or leaderName

		isDead = teamData[pID].isDead
		if (active and startx >= 0 and starty >= 0 and leaderName ~= nil) or isDead then
			nbPlayers = nbPlayers + 1
		end
	end
	return nbPlayers
end

local function updateDrawPos()
	local drawpos = 0
	aliveAllyTeams = 0
	local orderChanged = false
	local currentMyAllyID = spGetMyAllyTeamID()
	if allyTeamRanking then
		for _, allyID in pairs(allyTeamRanking) do
			local dataID = allyIDdata[allyID]
			if allyData[dataID] then
				if isTeamReal(allyID) and (allyID == currentMyAllyID or inSpecMode) and allyData[dataID].isAlive then
					aliveAllyTeams = aliveAllyTeams + 1
					drawpos = drawpos + 1
					if allyData[dataID].drawpos ~= drawpos then
						allyData[dataID].drawpos = drawpos
						orderChanged = true
					end
				end
			end
		end
	else
		for _, data in ipairs(allyData) do
			local allyID = data.aID
			if isTeamReal(allyID) and (allyID == currentMyAllyID or inSpecMode) and data.isAlive then
				aliveAllyTeams = aliveAllyTeams + 1
				drawpos = drawpos + 1
			end
			if data.drawpos ~= drawpos then
				data.drawpos = drawpos
				orderChanged = true
			end
		end
	end
	if orderChanged then
		-- rows moved: the per-allyteam background rects (whose width depends on
		-- each allyteam's player count) are baked into uiBgTex and the guishader
		-- blur lists, so force those to be rebuilt from freshly computed positions
		uiElementRectsCount = 0
		refreshTeamCompositionList = true
	end
end

local function updateButtons()
	if widgetPosX < 0 then
		widgetPosX = 0
	elseif widgetPosX + widgetWidth > vsx then
		widgetPosX = vsx - widgetWidth
	end

	if widgetPosY < 0 then
		widgetPosY = 0
	elseif widgetPosY + widgetHeight > vsy then
		widgetPosY = vsy - widgetHeight
	end

	if cfgSticktotopbar and WG.topbar ~= nil then
		-- Hang under the menu button strip, right-aligned with it. Its widget owns that
		-- rect (no height while auto-hidden); without it fall back to the top bar, and to
		-- the screen top without that.
		local buttonsArea = WG.topbar.GetButtonsPosition and WG.topbar.GetButtonsPosition()
		local topbarArea = WG.topbar.GetPosition and WG.topbar.GetPosition()
		if buttonsArea then
			widgetPosX = buttonsArea[3] - widgetWidth
			widgetPosY = buttonsArea[2] - widgetHeight
		elseif topbarArea then
			-- no buttons in the way, so sit right under the bar itself
			widgetPosX = topbarArea[3] - widgetWidth
			widgetPosY = topbarArea[2] - widgetHeight
		end
	end

	if widgetPosX + widgetWidth / 2 > vsx / 2 then
		right = true
	else
		right = false
	end

	updateDrawPos()
end

local function setDefaults()
	widgetWidth = 125 -- just the bars area
	right = true
	tH = 32
	widgetPosX, widgetPosY = xRelPos * vsx, yRelPos * vsy
	borderPadding = 4.5
	HBadge = tH * 0.5
	WBadge = mathFloor(HBadge * playerScale)
	cW = 88
	textsize = 14
end

local updateTctGeometry -- forward declaration

local function processScaling()
	setDefaults()
	sizeMultiplier = ((vsy / 700) * 0.55) * (1 + (ui_scale - 1) / 1.5)
	local numAllyteams = #spGetAllyTeamList() - 1
	if numAllyteams > 5 then
		sizeMultiplier = sizeMultiplier * 0.96
	elseif numAllyteams > 8 then
		sizeMultiplier = sizeMultiplier * 0.88
	elseif numAllyteams > 11 then
		sizeMultiplier = sizeMultiplier * 0.82
	elseif numAllyteams > 14 then
		sizeMultiplier = sizeMultiplier * 0.77
	end

	tH = mathFloor(tH * sizeMultiplier)
	widgetWidth = mathFloor(widgetWidth * sizeMultiplier)
	HBadge = mathFloor(HBadge * sizeMultiplier)
	WBadge = mathFloor(HBadge * playerScale)
	cW = mathFloor(cW * sizeMultiplier)
	textsize = mathFloor(textsize * sizeMultiplier)
	borderPadding = mathFloor(borderPadding * sizeMultiplier)
	widgetHeight = getNbTeams() * tH + (2 * sizeMultiplier)
	updateTctGeometry()
end

local function getTeamReclaim(teamID)
	local totalEnergyReclaim, totalMetalReclaim = 0, 0
	if cfgTrackReclaim then
		if inSpecMode and reclaimerUnits[teamID] ~= nil then
			local teamUnits = reclaimerUnits[teamID]
			for unitID, unitDefID in pairs(teamUnits) do
				local metalMake, _, energyMake = spGetUnitResources(unitID)
				if metalMake ~= nil then
					if metalMake > 0 then
						totalMetalReclaim = totalMetalReclaim + (metalMake - reclaimerUnitDefs[unitDefID][1])
					end
					if energyMake > 0 then
						totalEnergyReclaim = totalEnergyReclaim + (energyMake - reclaimerUnitDefs[unitDefID][2])
					end
				end
			end
		end
	end
	return totalEnergyReclaim, totalMetalReclaim
end

local function checkCommanderAlive(teamID)
	for i = 1, #comDefList do
		if spGetTeamUnitDefCount(teamID, comDefList[i]) > 0 then
			local unitList = spGetTeamUnitsByDefs(teamID, comDefList[i])
			for j = 1, #unitList do
				if unitList[j] and not spGetUnitIsDead(unitList[j]) then
					return true
				end
			end
		end
	end
	return false
end

local function setTeamTable(teamID)
	local minc, mrecl, einc, erecl
	local _, leaderID, isDead, isAI, aID = spGetTeamInfo(teamID, false)
	local leaderName, active, spectator = spGetPlayerInfo(leaderID, false)
	leaderName = ((WG.playernames and WG.playernames.getPlayername) and WG.playernames.getPlayername(leaderID))
		or leaderName
	if teamID == gaiaID then
		leaderName = "(Gaia)"
	end

	local tred, tgreen, tblue = spGetTeamColor(teamID)
	local luminance = (tred * 0.299) + (tgreen * 0.587) + (tblue * 0.114)
	if luminance < 0.2 then
		tred = tred + 0.25
		tgreen = tgreen + 0.25
		tblue = tblue + 0.25
	end

	_, _, _, minc = spGetTeamResources(teamID, "metal")
	_, _, _, einc = spGetTeamResources(teamID, "energy")
	erecl, mrecl = getTeamReclaim(teamID)

	if not teamData[teamID] then
		teamData[teamID] = {}
	end

	local tData = teamData[teamID]
	tData.teamID = teamID
	tData.allyID = aID
	tData.red = tred
	tData.green = tgreen
	tData.blue = tblue
	if not tData.startx then
		local x, _, y = spGetTeamStartPosition(teamID)
		tData.startx = x
		tData.starty = y
	end
	tData.isDead = tData.isDead or isDead
	tData.hasCom = checkCommanderAlive(teamID)
	tData.minc = minc
	tData.mrecl = mrecl
	tData.einc = einc
	tData.erecl = erecl
	tData.leaderID = leaderID
	tData.leaderName = leaderName
	tData.active = active
	tData.spectator = spectator
	tData.isAI = isAI
end

local function setAllyData(allyID)
	if not allyID or allyID == gaiaAllyID then
		return
	end

	local index = allyID + 1
	if not allyData[index] then
		allyData[index] = {}
		local teamList = spGetTeamList(allyID)
		allyData[index].teams = teamList
	end

	if not (allyData[index].teams and #allyData[index].teams > 0) then
		return
	end

	local teamList = allyData[index].teams
	local team1 = teamList[1] --leader id
	for _, tID in pairs(teamList) do
		if not teamData[tID] then
			setTeamTable(tID)
		end
	end

	allyIDdata[allyID] = index

	allyData[index].teams = teamList
	local tE, tEr, tM, tMr, sx, sy = getTeamSums(index)
	allyData[index].tE = tE
	allyData[index].tEr = tEr
	allyData[index].tM = tM
	allyData[index].tMr = tMr
	allyData[index].isAlive = isTeamAlive(allyID)
	allyData[index].validPlayers = getNbPlacedPositions(allyID)
	allyData[index].x = sx
	allyData[index].y = sy
	allyData[index].leader = teamData[team1].leaderName or "N/A"
	allyData[index].aID = allyID
	allyData[index].exists = #teamList > 0

	if not allyData[index].isAlive and cfgRemoveDead then
		allyData[index] = nil
		local key = eco.ecoKey[allyID] or ("ecostats_" .. allyID)
		guishaderRects[key] = nil
		if WG.guishader and guishaderRectsDlists[key] then
			WG.guishader.DeleteDlist(key)
			guishaderRectsDlists[key] = nil
		end
	end
end

local function UpdateAllies()
	if not inSpecMode then
		setAllyData(myAllyID)
	else
		for _, data in ipairs(allyData) do
			setAllyData(data.aID)
		end
	end
end

local function Init()
	setDefaults()

	teamData = {}
	allyData = {}
	Button = {}

	right = widgetPosX / vsx > 0.5

	allyData = {}
	local allyTeamList = spGetAllyTeamList()
	local allyTeamListLen = #allyTeamList
	for i = 1, allyTeamListLen do
		local allyID = allyTeamList[i]
		if allyID ~= gaiaAllyID then
			local teamList = spGetTeamList(allyID)
			local allyDataIndex = allyID + 1
			allyData[allyDataIndex] = {}
			allyData[allyDataIndex].teams = teamList
			allyData[allyDataIndex].exists = #teamList > 0
			local teamListLen = #teamList
			for j = 1, teamListLen do
				local teamID = teamList[j]
				setTeamTable(teamID)
				Button[teamID] = {}
			end
			setAllyData(allyID)
		end
	end

	maxPlayers = getMaxPlayers()

	if maxPlayers == 1 then
		HBadge = 18
	elseif maxPlayers == 2 or maxPlayers == 3 then
		HBadge = 16
	else
		HBadge = 14
	end
	HBadge = HBadge * sizeMultiplier
	WBadge = mathFloor(HBadge * playerScale)

	if maxPlayers * WBadge + (20 * sizeMultiplier) > widgetWidth then
		widgetWidth = mathCeil((20 * sizeMultiplier) + maxPlayers * WBadge)
	end

	processScaling()
	updateButtons()
	UpdateAllies()

	-- Build string key caches
	for _, data in ipairs(allyData) do
		local aID = data.aID
		if aID then
			eco.ecoKey[aID] = "ecostats_" .. aID
		end
		for _, tID in pairs(data.teams) do
			eco.ecoTeamKey[tID] = "ecostats_team_" .. tID
		end
	end
	eco.isTeamRealDirty = true
	refreshIsTeamRealCache()

	lastPlayerChange = spGetGameFrame()
end

local function setReclaimerUnits()
	reclaimerUnits = {}
	local teamList = spGetTeamList()
	local teamListLen = #teamList
	for i = 1, teamListLen do
		local tID = teamList[i]
		reclaimerUnits[tID] = {}
		local teamUnits = spGetTeamUnitsByDefs(tID, reclaimerDefIDList)
		if teamUnits then
			for j = 1, #teamUnits do
				local unitID = teamUnits[j]
				reclaimerUnits[tID][unitID] = spGetUnitDefID(unitID)
			end
		end
	end
end

function widget:Initialize()
	widgetHandler:AddAction("ecostatstext", ecostatstextCmd, nil, "t")
	widgetHandler:AddAction("ecostatsreclaim", ecostatsreclaimCmd, nil, "t")

	if not (spGetSpectatingState() or isReplay) then
		inSpecMode = false
	else
		inSpecMode = true
		setReclaimerUnits()
	end
	if spGetGameSeconds() > 0 then
		gamestarted = true
	end

	WG.ecostats = {}
	WG.ecostats.getShowText = function()
		return cfgResText
	end
	WG.ecostats.setShowText = function(value)
		cfgResText = value
	end
	WG.ecostats.getReclaim = function()
		return cfgTrackReclaim
	end
	WG.ecostats.setReclaim = function(value)
		cfgTrackReclaim = value
	end
	WG.ecostats.isvisible = function()
		return myFullview and inSpecMode
	end
	WG.ecostats.getWidgetPosY = function()
		return widgetPosY
	end

	Init()
	widget:ViewResize()
end

local function removeGuiShaderRects()
	local currentMyAllyID = spGetMyAllyTeamID()
	if WG.guishader then
		for _, data in pairs(allyData) do
			local aID = data.aID
			if isTeamReal(aID) and (aID == currentMyAllyID or inSpecMode) and aID ~= gaiaAllyID then
				local key = eco.ecoKey[aID] or ("ecostats_" .. aID)
				WG.guishader.DeleteDlist(key)
				guishaderRectsDlists[key] = nil
				guishaderRects[key] = nil
			end
		end
	end

	if WG.tooltip ~= nil then
		for _, data in pairs(allyData) do
			local aID = data.aID
			if isTeamReal(aID) and (aID == currentMyAllyID or inSpecMode) and (aID ~= gaiaAllyID) then
				local key = eco.ecoKey[aID] or ("ecostats_" .. aID)
				if tooltipAreas[key] ~= nil then
					WG.tooltip.RemoveTooltip(key)
					tooltipAreas[key] = nil
					local teams = Spring.GetTeamList(aID)
					for _, tID in ipairs(teams) do
						local teamKey = eco.ecoTeamKey[tID] or ("ecostats_team_" .. tID)
						WG.tooltip.RemoveTooltip(teamKey)
						teamTooltipAreas[teamKey] = nil
					end
				end
			end
		end
	end
end

function widget:Shutdown()
	widgetHandler:RemoveAction("ecostatstext", "t")
	widgetHandler:RemoveAction("ecostatsreclaim", "t")
	removeGuiShaderRects()
	if uiBgTex then
		glDeleteTexture(uiBgTex)
		uiBgTex = nil
	end
	if uiTex then
		glDeleteTexture(uiTex)
		uiTex = nil
	end
	WG.ecostats = nil
end

local areaRect = {}
local prevAreaRect = {}
local function makeTeamCompositionList()
	if not inSpecMode then
		return
	end
	if uiElementRectsCount == 0 then
		DrawTeamComposition() -- need to run once so uiElementRects gets filled
	end
	areaRect[1], areaRect[2], areaRect[3], areaRect[4] = nil, nil, nil, nil
	for i = 1, uiElementRectsCount do
		local rect = uiElementRects[i]
		if not areaRect[1] then
			areaRect[1], areaRect[2], areaRect[3], areaRect[4] = rect[1], rect[2], rect[3], rect[4]
		else
			if rect[1] < areaRect[1] then
				areaRect[1] = rect[1]
			end
			if rect[2] < areaRect[2] then
				areaRect[2] = rect[2]
			end
			if rect[3] > areaRect[3] then
				areaRect[3] = rect[3]
			end
			if rect[4] > areaRect[4] then
				areaRect[4] = rect[4]
			end
		end
	end
	local rectAreaChange = false
	if
		not prevAreaRect[1]
		or (
			areaRect[1] ~= prevAreaRect[1]
			or areaRect[2] ~= prevAreaRect[2]
			or areaRect[3] ~= prevAreaRect[3]
			or areaRect[4] ~= prevAreaRect[4]
		)
	then
		rectAreaChange = true
	end
	prevAreaRect[1], prevAreaRect[2], prevAreaRect[3], prevAreaRect[4] =
		areaRect[1], areaRect[2], areaRect[3], areaRect[4]

	local texWidth = areaRect[1] and areaRect[3] and mathFloor(areaRect[3] - areaRect[1]) or 0
	local texHeight = areaRect[2] and areaRect[4] and mathFloor(areaRect[4] - areaRect[2]) or 0
	if (not uiBgTex or rectAreaChange) and texWidth > 0 and texHeight > 0 then
		if uiBgTex then
			gl.DeleteTexture(uiBgTex)
		end
		uiBgTex = gl.CreateTexture(texWidth, texHeight, {
			target = GL.TEXTURE_2D,
			format = GL.RGBA8,
			fbo = true,
		})
		if uiTex then
			gl.DeleteTexture(uiTex)
		end
		uiTex = gl.CreateTexture(texWidth, texHeight, {
			target = GL.TEXTURE_2D,
			format = GL.RGBA8,
			fbo = true,
		})
	end
	if uiBgTex and areaRect[4] then
		gl.R2tHelper.RenderInRect(uiBgTex, areaRect[1], areaRect[2], areaRect[3], areaRect[4], function()
			for i = 1, uiElementRectsCount do
				local rect = uiElementRects[i]
				UiElement(
					rect[1],
					rect[2],
					rect[3],
					rect[4],
					(widgetPosY + widgetHeight > rect[4] + 1 and 1 or 0),
					0,
					0,
					1,
					0,
					1,
					1,
					1,
					nil,
					nil,
					nil,
					nil
				)
			end
		end, true)
	end
	if WG.guishader then
		for id, rect in pairs(guishaderRects) do
			if guishaderRectsDlists[id] then
				gl.DeleteList(guishaderRectsDlists[id])
			end
			local r1, r2, r3, r4, r5 = rect[1], rect[2], rect[3], rect[4], rect[5]
			guishaderRectsDlists[id] = gl.CreateList(function()
				RectRound(r1, r2, r3, r4, r5, 1, 0, 0, 1)
			end)
			WG.guishader.InsertDlist(guishaderRectsDlists[id], id, nil, "Ecostats")
		end
	end
end

local function UpdateAllTeams()
	for _, data in ipairs(allyData) do
		for _, teamID in pairs(data.teams) do
			if inSpecMode or teamData[teamID] and teamData[teamID].allyID == myAllyID then
				setTeamTable(teamID)
			end
		end
	end
end

local function Reinit()
	maxPlayers = getMaxPlayers()

	if maxPlayers == 1 then
		HBadge = 18 * sizeMultiplier
	elseif maxPlayers == 2 or maxPlayers == 3 then
		HBadge = 16 * sizeMultiplier
	else
		HBadge = 14 * sizeMultiplier
	end
	WBadge = mathFloor(HBadge * playerScale)

	if maxPlayers * WBadge + (20 * sizeMultiplier) > widgetWidth then
		widgetWidth = (20 * sizeMultiplier) + maxPlayers * WBadge
	end
	if widgetPosX + widgetWidth > vsx then
		widgetPosX = vsx - widgetWidth
	end
	if widgetPosX < 0 then
		widgetPosX = 0
	end

	local allyTeamList = spGetAllyTeamList()
	local allyTeamListLen = #allyTeamList
	for i = 1, allyTeamListLen do
		local allyID = allyTeamList[i]
		if allyID ~= gaiaAllyID then
			local teamList = spGetTeamList(allyID)
			if not allyData[allyID + 1] then
				allyData[allyID + 1] = {}
			end
			allyData[allyID + 1].teams = teamList
			allyData[allyID + 1].exists = #teamList > 0
		end
	end

	uiElementRectsCount = 0
	teamTooltipAreas = {}

	processScaling()
	UpdateAllTeams()
	UpdateAllies()
	updateButtons()
	refreshTeamCompositionList = true
end

function widget:GetConfigData(data)
	return {
		xRelPos = xRelPos,
		yRelPos = yRelPos,
		cfgRemoveDeadOn = cfgRemoveDead,
		cfgResText2 = cfgResText,
		cfgTrackReclaim = cfgTrackReclaim,
		right = right,
	}
end

function widget:SetConfigData(data)
	cfgResText = data.cfgResText2 or cfgResText
	cfgTrackReclaim = data.cfgTrackReclaim or cfgTrackReclaim
	cfgSticktotopbar = data.cfgSticktotopbar or true
	cfgRemoveDead = false
	xRelPos = data.xRelPos or xRelPos
	yRelPos = data.yRelPos or yRelPos
	widgetPosX, widgetPosY = xRelPos * vsx, yRelPos * vsy
end

function ecostatstextCmd(_, line)
	cfgResText = not cfgResText
	spEcho("ecostats: text: " .. (cfgResText and "enabled" or "disabled"))
	return true
end

function ecostatsreclaimCmd(_, line)
	cfgTrackReclaim = not cfgTrackReclaim
	spEcho("ecostats: reclaim: " .. (cfgTrackReclaim and "enabled" or "disabled"))
	return true
end

local function DrawEText(numberE, vOffset)
	local label = stringFormatSI(numberE)
	font:Begin(true)
	font:SetTextColor(1, 1, 0, 1)
	font:Print(
		label or "",
		widgetPosX + widgetWidth - (5 * sizeMultiplier),
		widgetPosY + widgetHeight - vOffset + (tH * 0.22),
		tH / 2.3,
		"rs"
	)
	font:End()
end

local function DrawMText(numberM, vOffset)
	local label = stringFormatSI(numberM)
	font:Begin(true)
	font:SetTextColor(1, 1, 1, 1)
	font:Print(
		label or "",
		widgetPosX + widgetWidth - (5 * sizeMultiplier),
		widgetPosY + widgetHeight - vOffset + (borderPadding * 0.5) + (tH * 0.58),
		tH / 2.3,
		"rs"
	)
	font:End()
end

local function DrawEBar(tE, tEp, vOffset)
	-- where tE = team Energy = [0,1]
	vOffset = mathFloor(vOffset - (borderPadding * 0.5))
	tE = mathMax(tE, 0)
	tEp = mathMax(tEp, 0)

	local dx = mathFloor(15 * sizeMultiplier)
	local dy = mathFloor(tH * 0.43)
	local maxW = widgetWidth - (30 * sizeMultiplier)
	local barheight = 1 + mathFloor(tH * 0.08)
	if cfgResText then
		dx = mathFloor(11 * sizeMultiplier)
		maxW = (widgetWidth / 2.15)
	end

	-- Cache common calculations
	local baseX = widgetPosX + dx
	local baseY = widgetPosY + widgetHeight - vOffset + dy
	local barEndX = baseX + maxW
	local barBottomY = baseY - barheight

	-- background
	glColor(0.8, 0.8, 0, 0.13)
	glTexture(images.barbg)
	glTexRect(baseX, baseY, barEndX, barBottomY)

	if tE * maxW > 0.9 then
		local glowsize = 23 * sizeMultiplier
		local glowTop = baseY + glowsize
		local glowBottom = barBottomY - glowsize
		local glowEdgeSize = glowsize * 1.8

		-- energy total
		local tEWidth = tE * maxW
		local tEEndX = baseX + tEWidth
		glColor(1, 1, 0, 0.032)
		glTexture(images.barglowcenter)
		glTexRect(baseX, glowTop, tEEndX, glowBottom)
		glTexture(images.barglowedge)
		glTexRect(baseX - glowEdgeSize, glowTop, baseX, glowBottom)
		glTexture(images.barglowedge)
		glTexRect(tEEndX + glowEdgeSize, glowTop, tEEndX, glowBottom)

		-- energy production
		local tEpWidth = tEp * maxW
		local tEpEndX = baseX + tEpWidth
		glColor(1, 1, 0, 0.032)
		glTexture(images.barglowcenter)
		glTexRect(baseX, glowTop, tEpEndX, glowBottom)
		glTexture(images.barglowedge)
		glTexRect(baseX - glowEdgeSize, glowTop, baseX, glowBottom)
		glTexture(images.barglowedge)
		glTexRect(tEpEndX + glowEdgeSize, glowTop, tEpEndX, glowBottom)
	end

	-- energy total
	glColor(0.7, 0.7, 0.7, 1)
	glTexture(images.bar)
	glTexRect(baseX, baseY, baseX + tE * maxW, barBottomY)
	-- energy production
	glColor(1, 1, 0, 1)
	glTexture(images.bar)
	glTexRect(baseX, baseY, baseX + tEp * maxW, barBottomY)
	glTexture(false)
	glColor(1, 1, 1, 1)
end

local function DrawMBar(tM, tMp, vOffset)
	-- where tM = team Metal = [0,1]
	vOffset = mathFloor(vOffset - (borderPadding * 0.5))
	tM = mathMax(tM, 0)
	tMp = mathMax(tMp, 0)

	local dx = mathFloor(15 * sizeMultiplier)
	local dy = mathFloor(tH * 0.67)
	local maxW = widgetWidth - (30 * sizeMultiplier)
	local barheight = 1 + mathFloor(tH * 0.08)

	if cfgResText then
		dx = mathFloor(11 * sizeMultiplier)
		maxW = (widgetWidth / 2.15)
	end

	-- Cache common calculations
	local baseX = widgetPosX + dx
	local baseY = widgetPosY + widgetHeight - vOffset + dy
	local barEndX = baseX + maxW
	local barBottomY = baseY - barheight

	-- background
	glColor(0.8, 0.8, 0.8, 0.13)
	glTexture(images.barbg)
	glTexRect(baseX, baseY, barEndX, barBottomY)

	-- metal total
	glColor(0.7, 0.7, 0.7, 1)
	glTexture(images.bar)
	glTexRect(baseX, baseY, baseX + tM * maxW, barBottomY)
	-- metal production
	glColor(1, 1, 1, 1)
	glTexture(images.bar)
	glTexRect(baseX, baseY, baseX + tMp * maxW, barBottomY)
	glTexture(false)
	glColor(1, 1, 1)
end

local cachedTooltipText, cachedTooltipTitle
local bgArea = { 0, 0, 0, 0 }
local function DrawBackground(posY, allyID, teamWidth)
	local y1 = mathCeil((widgetPosY - posY) + widgetHeight)
	local y2 = mathCeil((widgetPosY - posY) + tH + widgetHeight)
	local x1 = widgetPosX + teamWidth
	local x2 = widgetPosX + widgetWidth

	uiElementRectsCount = uiElementRectsCount + 1
	local rect = uiElementRects[uiElementRectsCount]
	if rect == nil then
		rect = { 0, 0, 0, 0, 0 }
		uiElementRects[uiElementRectsCount] = rect
	end
	rect[1], rect[2], rect[3], rect[4], rect[5] = x1, y1, x2, y2, allyID

	local key = eco.ecoKey[allyID]
	local gsRect = guishaderRects[key]
	if gsRect == nil then
		gsRect = { 0, 0, 0, 0, 0 }
		guishaderRects[key] = gsRect
	end
	gsRect[1], gsRect[2], gsRect[3], gsRect[4], gsRect[5] = x1, y1, x2, y2, 4 * widgetScale

	local areaX1 = widgetPosX + (widgetWidth / 12)
	local areaKey = areaX1 * 1000000000 + y1 * 1000000 + x2 * 1000 + y2
	if WG.tooltip ~= nil and (tooltipAreas[key] == nil or tooltipAreas[key] ~= areaKey or refreshCaptions) then
		refreshCaptions = false
		if not cachedTooltipText then
			cachedTooltipText = BAR.I18N("ui.teamEconomy.tooltip")
			cachedTooltipTitle = BAR.I18N("ui.teamEconomy.tooltipTitle")
		end
		bgArea[1], bgArea[2], bgArea[3], bgArea[4] = areaX1, y1, x2, y2
		WG.tooltip.AddTooltip(key, bgArea, cachedTooltipText, nil, cachedTooltipTitle, "ecostats")
		tooltipAreas[key] = areaKey
	end
end

local boxColorBot = { 0, 0, 0, 1 }
local boxColorTop = { 0, 0, 0, 1 }
local function DrawBox(hOffset, vOffset, r, g, b)
	local w = tH * 0.36 * playerScale
	local h = tH * 0.36
	local dx = 0
	local dy = tH - (tH * 0.5)
	boxColorBot[1], boxColorBot[2], boxColorBot[3] = r * 0.75, g * 0.75, b * 0.75
	boxColorTop[1], boxColorTop[2], boxColorTop[3] = r, g, b
	RectRound(
		widgetPosX + hOffset + dx - w,
		widgetPosY + widgetHeight - vOffset + dy,
		widgetPosX + hOffset + dx,
		widgetPosY + widgetHeight - vOffset + dy + h,
		h * 0.055,
		1,
		1,
		1,
		1,
		boxColorBot,
		boxColorTop
	)
	glColor(1, 1, 1, 1)
end

-- Pre-computed team composition geometry (refreshed on resize)
local tctSmall = { w = 0, h = 0, dx = 0, dy = 0 }
local tctBig = { w = 0, h = 0, dx = 0, dy = 0 }
updateTctGeometry = function()
	tctSmall.w = floor((tH * 0.36) + 0.5) * playerScale
	tctSmall.h = floor((tH * 0.36) + 0.5)
	tctSmall.dx = -floor((tH * 0.06) + 0.5)
	tctSmall.dy = floor((tH - (tH * 0.43)) + 0.5)
	tctBig.w = floor((tH * 0.46) + 0.5) * playerScale
	tctBig.h = floor((tH * 0.46) + 0.5)
	tctBig.dx = 0
	tctBig.dy = floor((tH - tctBig.h) + 0.5)
	eco.tctSpecDxOffset = floor(10 * sizeMultiplier)
	eco.tctBorderOffset = floor(borderPadding * 0.5)
end

local tctArea = { 0, 0, 0, 0 }
local tctColorBot = { 0, 0, 0, 1 }
local tctColorTop = { 0, 0, 0, 1 }
local function DrawTeamCompositionTeam(hOffset, vOffset, r, g, b, a, small, mouseOn, t, isDead, tID)
	local geom = small and tctSmall or tctBig
	local w, h, dx, dy = geom.w, geom.h, geom.dx, geom.dy

	if not inSpecMode then
		dx = dx - eco.tctSpecDxOffset
	end

	if mouseOn and not isDead then
		if ctrlDown then
			glColor(1, 1, 1, a)
		else
			local gs = spGetGameSpeed() or 1
			local pulse = 0.2 * sin(10 * t / gs)
			glColor(r - pulse, g - pulse, b, a)
		end
	else
		glColor(r, g, b, a)
	end

	local x1 = floor((widgetPosX + hOffset + dx - w) + 0.5)
	local y1 = floor((widgetPosY + widgetHeight - vOffset + dy) + 0.5)
	local x2 = floor((widgetPosX + hOffset + dx) + 0.5)
	local y2 = floor((widgetPosY + widgetHeight - vOffset + dy + h) + 0.5)
	if enableStartposbuttons then
		local btn = Button[tID]
		btn.x1 = x1
		btn.y1 = y1
		btn.x2 = x2
		btn.y2 = y2
		btn.pID = tID
	end
	if WG.tooltip then
		local tipKey = eco.ecoTeamKey[tID] or ("ecostats_team_" .. tID)
		local areaKey = x1 * 1000000000 + y1 * 1000000 + x2 * 1000 + y2
		if teamTooltipAreas[tipKey] ~= areaKey or refreshCaptions then
			tctArea[1], tctArea[2], tctArea[3], tctArea[4] = x1, y1, x2, y2
			WG.tooltip.AddTooltip(tipKey, tctArea, teamData[tID].leaderName, nil, nil, "ecostats")
			teamTooltipAreas[tipKey] = areaKey
		end
	end

	tctColorBot[1], tctColorBot[2], tctColorBot[3] = r * 0.75, g * 0.75, b * 0.75
	tctColorTop[1], tctColorTop[2], tctColorTop[3] = r, g, b
	RectRound(
		x1,
		y1 + eco.tctBorderOffset,
		x2,
		y2 + eco.tctBorderOffset,
		(x2 - x1) * 0.055,
		1,
		1,
		1,
		1,
		tctColorBot,
		tctColorTop
	)
end

function DrawTeamComposition()
	-- do dynamic stuff without display list
	local t = spGetGameSeconds()
	local tPositive = t > 0
	local rowOffset = 4 * sizeMultiplier
	local iconOffset = floor(tH * 0.125)
	local badge03 = WBadge * 0.3
	local teamWidthAdjust = floor((playerScale - 1) * 14)
	local currentMyAllyID = myAllyID
	uiElementRectsCount = 0
	for _, data in pairs(allyData) do
		local aID = data.aID
		local drawpos = data.drawpos
		if
			data.exists
			and drawpos
			and (aID == currentMyAllyID or inSpecMode)
			and (aID ~= gaiaAllyID)
			and data.isAlive
			and isTeamReal(aID)
		then
			local posy = tH * drawpos + rowOffset
			local teams = data.teams
			local teamsLen = #teams

			local teamWidth = 0
			if teamsLen > 0 then
				if teams[teamsLen] ~= gaiaID then
					teamWidth = -(WBadge * teamsLen) - badge03
				else
					for i = teamsLen - 1, 1, -1 do
						if teams[i] ~= gaiaID then
							teamWidth = -(WBadge * i) - badge03
							break
						end
					end
				end
			end
			teamWidth = teamWidth + teamWidthAdjust

			if data.tE ~= nil and teamsLen > 0 then
				DrawBackground(posy - rowOffset, aID, mathFloor(teamWidth))
			end

			-- team rectangles
			for i = 1, teamsLen do
				local tID = teams[i]
				if tID ~= gaiaID then
					local tData = teamData[tID]
					local r = tData.red or 1
					local g = tData.green or 1
					local b = tData.blue or 1
					local posx = floor(-(WBadge * (i - 1)) + badge03)
					if tPositive then
						local isDead = tData.isDead
						local alpha = isDead and 0.8 or (tData.active and 1 or 0.3)
						DrawTeamCompositionTeam(
							posx,
							posy + iconOffset,
							r,
							g,
							b,
							alpha,
							isDead or not tData.hasCom,
							Button[tID].mouse,
							t,
							isDead,
							tID
						)
					else
						DrawBox(posx, posy, r, g, b)
					end
				end
			end
		end
	end
end

local gameSeconds = 0
local function drawListStandard(now)
	if not gamestarted then
		updateButtons()
	end

	gameSeconds = spGetGameSeconds()
	local updateTextLists = false
	local currentTime = now or osClock()
	if currentTime > lastTextListUpdate + 0.5 then
		updateTextLists = true
		lastTextListUpdate = currentTime
	end

	if now or currentTime > lastBarsUpdate + 0.15 then
		lastBarsUpdate = currentTime
		maxMetal, maxEnergy = 0, 0
		local allyDataLen = #allyData
		for i = 1, allyDataLen do
			local data = allyData[i]
			local aID = data.aID
			if
				data.exists
				and type(data.tE) == "number"
				and isTeamReal(aID)
				and (aID == myAllyID or inSpecMode)
				and (aID ~= gaiaAllyID)
			then
				local avg = avgData[aID]
				if avg == nil then
					avg = {}
					avgData[aID] = avg
					avg.tE = data.tE
					avg.tEr = data.tEr
					avg.tM = data.tM
					avg.tMr = data.tMr
				else
					avg.tE = avg.tE + ((data.tE - avg.tE) / avgFrames)
					avg.tEr = avg.tEr + ((data.tEr - avg.tEr) / avgFrames)
					avg.tM = avg.tM + ((data.tM - avg.tM) / avgFrames)
					avg.tMr = avg.tMr + ((data.tMr - avg.tMr) / avgFrames)
				end
				if avg.tM and avg.tM > maxMetal then
					maxMetal = avg.tM
				end
				if avg.tE and avg.tE > maxEnergy then
					maxEnergy = avg.tE
				end
			end
		end
	end

	local allyDataLen = #allyData
	for i = 1, allyDataLen do
		local data = allyData[i]
		local aID = data.aID
		if aID ~= nil then
			local drawpos = data.drawpos

			if
				data.exists
				and type(data.tE) == "number"
				and drawpos
				and #data.teams > 0
				and (aID == myAllyID or inSpecMode)
				and (aID ~= gaiaAllyID)
			then
				if not data.isAlive then
					data.isAlive = isTeamAlive(aID)
				end
				local posy = tH * drawpos
				local t = gameSeconds
				local avg = avgData[aID]
				if data.isAlive and t > 0 and gamestarted and not gameover and avg then
					if maxEnergy > 0 then
						DrawEBar(avg.tE / maxEnergy, (avg.tE - avg.tEr) / maxEnergy, posy - 1)
					end
					if maxMetal > 0 then
						DrawMBar(avg.tM / maxMetal, (avg.tM - avg.tMr) / maxMetal, posy + 2)
					end
				end
				if updateTextLists then
					if cfgResText and data.isAlive and t > 0 and gamestarted and not gameover and avg then
						DrawEText(avg.tE, posy)
						DrawMText(avg.tM, posy)
					end
				end
			end
		end
	end
end

function widget:UnitCreated(uID, uDefID, uTeam, builderID)
	if inSpecMode and myFullview and reclaimerUnitDefs[uDefID] then
		if not reclaimerUnits[uTeam] then
			reclaimerUnits[uTeam] = {}
		end
		reclaimerUnits[uTeam][uID] = uDefID
	end
end

function widget:UnitDestroyed(uID, uDefID, uTeam)
	if inSpecMode and myFullview and reclaimerUnitDefs[uDefID] and reclaimerUnits[uTeam] then
		reclaimerUnits[uTeam][uID] = nil
	end
end

function widget:UnitGiven(uID, uDefID, uTeamNew, uTeam)
	if inSpecMode and myFullview and reclaimerUnitDefs[uDefID] then
		if reclaimerUnits[uTeam] then
			reclaimerUnits[uTeam][uID] = nil
			if not reclaimerUnits[uTeamNew] then
				reclaimerUnits[uTeamNew] = {}
			end
			reclaimerUnits[uTeamNew][uID] = uDefID
		end
	end
end

function widget:PlayerChanged(playerID)
	local doReinit = false
	local prevFullview = myFullview
	local prevInSpecMode = inSpecMode
	local prevTeamID = myTeamID
	local prevAllyID = myAllyID
	local isSpec, currentFullview = spGetSpectatingState()
	local currentInSpecMode = isSpec or isReplay
	local currentTeamID = spGetMyTeamID()
	local currentAllyID = spGetMyAllyTeamID()
	local fullviewChanged = prevFullview ~= currentFullview
	local specModeChanged = prevInSpecMode ~= currentInSpecMode
	local teamChanged = prevTeamID ~= currentTeamID
	local allyChanged = prevAllyID ~= currentAllyID
	local visibilityScopeChanged = fullviewChanged
		or specModeChanged
		or (not currentInSpecMode and (teamChanged or allyChanged))
	if playerID ~= myPlayerID or visibilityScopeChanged then
		eco.isTeamRealDirty = true
	end

	if fullviewChanged then
		if myFullview then
			doReinit = true
		else
			removeGuiShaderRects()
		end
	end
	if
		myFullview
		and teamChanged
		and not singleTeams
		and WG.playercolorpalette ~= nil
		and WG.playercolorpalette.getSameTeamColors()
	then
		UpdateAllTeams()
		refreshTeamCompositionList = true
	end
	myFullview = currentFullview
	myTeamID = currentTeamID
	myAllyID = currentAllyID

	if myFullview and visibilityScopeChanged then
		lastPlayerChange = spGetGameFrame()
		if not currentInSpecMode then
			inSpecMode = false
			UpdateAllies()
		else
			inSpecMode = true
			if fullviewChanged or specModeChanged then
				setReclaimerUnits()
				doReinit = true
			end
		end
	elseif specModeChanged then
		inSpecMode = currentInSpecMode
	end

	if doReinit then
		Reinit()
	end
end

function widget:GameOver()
	gameover = true
	UpdateAllTeams()
end

function widget:RankingEvent(ranking)
	allyTeamRanking = ranking
	updateDrawPos()
end

function widget:TeamDied(teamID)
	eco.isTeamRealDirty = true
	if teamData[teamID] then
		teamData[teamID].isDead = true
	end

	lastPlayerChange = spGetGameFrame()

	removeGuiShaderRects()

	if not (spGetSpectatingState() or isReplay) then
		inSpecMode = false
		UpdateAllies()
		UpdateAllTeams()
	else
		inSpecMode = true
		UpdateAllTeams()
		Reinit()
	end
end

function widget:MapDrawCmd(playerID, cmdType, px, py, pz, labeltext)
	if not gamestarted then
		UpdateAllies()
	end
end

function widget:KeyPress(key, mods, isRepeat)
	if key == 0x132 and not isRepeat and not mods.shift and not mods.alt then
		ctrlDown = true
	end
	return false
end

function widget:KeyRelease(key)
	if key == 0x132 then
		ctrlDown = false
	end
	return false
end

function widget:MousePress(x, y, button)
	if not inSpecMode or not myFullview then
		return
	end

	if button == 1 then
		for teamID, button in pairs(Button) do
			button.click = false
			if button.x1 and math_isInRect(x, y, button.x1, button.y1, button.x2, button.y2) then
				if ctrlDown and teamData[teamID].hasCom then
					local com
					for i = 1, #comDefList do
						com = spGetTeamUnitsByDefs(teamID, comDefList[i])[1] or com
					end

					if com then
						local cx, cy, cz
						local camState = Spring.GetCameraState()
						cx, cy, cz = Spring.GetUnitPosition(com)
						if camState and cx then
							camState.px = cx
							camState.py = cy
							camState.pz = cz
							camState.height = 800

							Spring.SetCameraState(camState, 0.75)
							if inSpecMode then
								Spring.SelectUnitArray({ com })
							end
						elseif cx then
							Spring.SetCameraTarget(cx, cy, cz, 0.5)
						end
					end
				elseif not ctrlDown then
					local sx = teamData[teamID].startx
					local sz = teamData[teamID].starty
					if sx ~= nil and sz ~= nil then
						local sy = Spring.GetGroundHeight(sx, sz)
						local camState = Spring.GetCameraState()
						if camState and sx and sz and sx > 0 and sz > 0 then
							camState.px = sx
							camState.py = sy
							camState.pz = sz
							camState.height = 5000
							Spring.SetCameraState(camState, 2)
						elseif sx then
							Spring.SetCameraTarget(sx, sy, sz, 0.5)
						end
					end
				end
				return true
			end
		end
	end
	if math_isInRect(x, y, widgetPosX, widgetPosY, widgetPosX + widgetWidth, widgetPosY + widgetHeight) then
		return true
	end
end

function widget:ViewResize()
	vsx, vsy = glGetViewSizes()
	ui_scale = spGetConfigFloat("ui_scale", 1)
	widgetPosX, widgetPosY = xRelPos * vsx, yRelPos * vsy
	widgetScale = ((vsy / 2000) * 0.5) * (0.95 + (ui_scale - 1) / 1.5) -- only used for rounded corners atm

	RectRound = WG.FlowUI.Draw.RectRound
	UiElement = WG.FlowUI.Draw.Element

	font = WG.fonts.getFont()

	Reinit()
end

local sec = 0
local sec1 = 0
local sec2 = 0
local secButtons = 0
function widget:Update(dt)
	if not inSpecMode or not myFullview then
		return
	end

	local gf = spGetGameFrame()
	if not gamestarted and gf > 0 then
		gamestarted = true
	end
	if gf - lastPlayerChange == 40 then
		lastPlayerChange = lastPlayerChange - 1 -- prevent repeat execution cause this is in widget:Update
		-- check for dead teams
		for teamID in pairs(teamData) do
			teamData[teamID].isDead = select(3, spGetTeamInfo(teamID, false))
		end
		eco.isTeamRealDirty = true
		UpdateAllies()
		refreshTeamCompositionList = true
	end

	sec1 = sec1 + dt
	if sec1 > 0.5 then
		sec1 = 0
		UpdateAllTeams()
		eco.isTeamRealDirty = true
	end

	sec2 = sec2 + dt
	if sec2 > 0.3 then
		sec2 = 0
		-- set/update player resources
		for teamID, data in pairs(teamData) do
			data.minc = select(4, spGetTeamResources(teamID, "metal")) or 0
			data.einc = select(4, spGetTeamResources(teamID, "energy")) or 0
			data.erecl, data.mrecl = getTeamReclaim(teamID)
		end
		UpdateAllies()
	end

	secButtons = secButtons + dt
	if secButtons > 1 then
		secButtons = 0
		updateButtons()
	end

	sec = sec + dt
	if sec > 3 then
		sec = 0
		if allyTeamRanking then
			updateDrawPos()
		end
		--refreshTeamCompositionList = true
	end

	local prevTopbarShowButtons = topbarShowButtons
	topbarShowButtons = WG.topbar and WG.topbar.getShowButtons()
	if
		topbarShowButtons ~= prevTopbarShowButtons
		or not prevTopbar and (WG.topbar ~= nil)
		or prevTopbar ~= (WG.topbar ~= nil)
	then
		Reinit()
		lastBarsUpdate = 0
		lastTextListUpdate = 0
	end
	prevTopbar = WG.topbar ~= nil and true or false

	-- detect guishader widget being toggled back on
	local guishaderNow = WG.guishader ~= nil
	if guishaderNow and not guishaderWasActive then
		guishaderRectsDlists = {}
		refreshTeamCompositionList = true
	end
	guishaderWasActive = guishaderNow
end

local r2tDrawFunc = function()
	if not areaRect[1] then
		return
	end
	gl.Translate(-1, -1, 0)
	gl.Scale(2 / (areaRect[3] - areaRect[1]), 2 / (areaRect[4] - areaRect[2]), 0)
	gl.Translate(-areaRect[1], -areaRect[2], 0)
	DrawTeamComposition()
	drawListStandard(eco.drawNow)
end

local r2tScissors = { 0, 0, 0, 0 } -- reusable
local emptyScissors = {}
function widget:DrawScreen()
	gl.Blending(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA)
	if not myFullview or not inSpecMode then
		return
	end

	if aliveAllyTeams > 16 then
		return
	end

	refreshIsTeamRealCache()

	if refreshTeamCompositionList then
		lastBarsUpdate = 0
		lastTextListUpdate = 0
		refreshTeamCompositionList = false
		makeTeamCompositionList()
	end

	if uiTex then
		local now = osClock()
		if now > lastBarsUpdate + 0.15 then
			eco.drawNow = now
			local scissors
			if cfgResText and now <= lastTextListUpdate + 0.5 then
				-- only clean non text area
				r2tScissors[3] = areaRect[3] - areaRect[1] - (48 * sizeMultiplier)
				r2tScissors[4] = widgetHeight
				scissors = r2tScissors
			else
				scissors = emptyScissors
			end
			gl.R2tHelper.RenderToTexture(uiTex, r2tDrawFunc, true, scissors)
		end
	end

	if uiBgTex then
		gl.R2tHelper.BlendTexRect(uiBgTex, areaRect[1], areaRect[2], areaRect[3], areaRect[4], true)
	end
	if uiTex then
		gl.R2tHelper.BlendTexRect(uiTex, areaRect[1], areaRect[2], areaRect[3], areaRect[4], true)
	end

	local mx, my = spGetMouseState()
	if math_isInRect(mx, my, widgetPosX, widgetPosY, widgetPosX + widgetWidth, widgetPosY + widgetHeight) then
		spSetMouseCursor("cursornormal")
	end
end

function widget:LanguageChanged()
	refreshCaptions = true
	cachedTooltipText = nil
	cachedTooltipTitle = nil
	Reinit()
end
