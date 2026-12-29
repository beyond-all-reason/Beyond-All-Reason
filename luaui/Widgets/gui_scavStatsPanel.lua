if not (BAR.Utilities.Gametype.IsScavengers() and not BAR.Utilities.Gametype.IsRaptors()) then
	return false
end

local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Scav Stats Panel",
		desc = "Shows statistics and progress when fighting vs Scavs",
		author = "quantum",
		date = "May 04, 2008",
		license = "GNU GPL, v2 or later",
		layer = -9,
		enabled = true,
		component = "scavstats",
	}
end

-- Localized functions for performance
local mathCeil = math.ceil
local mathFloor = math.floor
local mathMax = math.max
local mathMin = math.min

-- Localized Spring API for performance
local spGetViewGeometry = Spring.GetViewGeometry

local config = require("luarules/configs/scav_spawn_defs")

local customScale = 1
local widgetScale = customScale
local font, font2
local messageArgs, marqueeMessage
local refreshMarqueeMessage = false
local showMarqueeMessage = false

if not BAR.Utilities.Gametype.IsScavengers() then
	return false
end

if not Spring.GetGameRulesParam("scavDifficulty") then
	return false
end

local GetGameSeconds = Spring.GetGameSeconds

local displayList
local panelTexture = ":n:LuaUI/Images/scavpanel.png"
local hungerBar = {
	skull = "icons/skull.png",
	hungerPattern = "LuaUI/Images/scav-tileable_v002_small.tga",
	feedPattern = "LuaUI/Images/rapt-tileable_v002_small.tga",
	hungerColor = { 0.45, 0.15, 0.75, 0.9 },
	feedColor = { 1, 0.5, 0.1, 0.9 },
	patternColor = { 1, 1, 1, 0.55 },
	huntingOutline = { 0.25, 0.05, 0.4, 1 },
	patternTiles = 2,
	huntingOutlineSize = 0.5,
	huntingOutlineStrength = 3,
	blastMark = 0.3,
}

local panelFontSize = 14
local waveFontSize = 36

local vsx, vsy = spGetViewGeometry()

local viewSizeX, viewSizeY = 0, 0
local w = 300
local h = 210
local x1 = 0
local y1 = 0
local cornerX, cornerY -- dragged position: offset from the top right corner at scale 1, nil while never dragged
local panelMarginX = 15
local panelMarginY = 25
local panelSpacingY = 5
local waveSpacingY = 7
local moving
local capture
local gameInfo
local waveSpeed = 0.1
local waveCount = 0
local waveTime
local bossToastTimer = Spring.GetTimer()
local enabled
local gotScore
local scoreCount = 0
local resistancesTable = {}
local currentlyResistantTo = {}
local currentlyResistantToList = {} -- unitDefIDs, in the order they were announced

local guiPanel --// a displayList
local updatePanel
local hasScavEvent = false

local difficultyOption = Spring.GetModOptions().scav_difficulty
local nBosses = Spring.GetModOptions().scav_boss_count

local rules = {
	"scavBossTime",
	"scavBossAnger",
	"scavBossesKilled",
	"scavBossesTotal",
	"scavTechAnger",
	"scavGracePeriod",
	"scavBossHealth",
	"scavBossHunger",
	"scavBossMeal",
	"scavBossHealShield",
	"lagging",
	"scavDifficulty",
	"scavCount",
}

local textColor = "\255\255\255\255"

local function getScavCounts(type)
	local total = 0

	return total
end

local function updatePos(x, y)
	-- not math.clamp: it raises an error when a tiny view (headless) makes the upper bound negative
	x1 = mathFloor(mathMax(0, mathMin((viewSizeX * 0.94) - (w * widgetScale) / 2, x)) + 0.5)
	y1 = mathFloor(mathMax(0, mathMin((viewSizeY * 0.89) - (h * widgetScale) / 2, y)) + 0.5)
	updatePanel = true
end

local function placePanel()
	if cornerX then
		updatePos(viewSizeX + cornerX * widgetScale, viewSizeY + cornerY * widgetScale)
	else
		updatePos(viewSizeX - 320, viewSizeY - 300)
	end
end

local function PanelRow(n)
	return h - panelMarginY - (n - 1) * (panelFontSize + panelSpacingY)
end

local function WaveRow(n)
	return n * (waveFontSize + waveSpacingY)
end

local function CreatePanelDisplayList()
	gl.PushMatrix()
	gl.Translate(x1, y1, 0)
	gl.Scale(widgetScale, widgetScale, 1)
	gl.CallList(displayList)
	local hunger = gameInfo.scavBossAnger >= 100 and Spring.GetGameRulesParam("scavBossHunger") or -1
	local meal = Spring.GetGameRulesParam("scavBossMeal") or -1
	local hungerRow = Spring.GetGameRulesParam("scavBossStaggerActive") == false and 3 or 4
	if nBosses > 1 then
		hungerRow = 5
	end
	if hunger >= 0 then
		local left, right, bottom = w * 0.45, w - panelMarginX * 3, PanelRow(hungerRow) - 2
		local top, width = bottom + panelFontSize, right - left - 2
		local feeding = meal >= 0
		local fill = (feeding and meal or hunger) / 100
		local fillRight = left + 1 + width * fill
		gl.Texture(false)
		gl.Color(0, 0, 0, 0.6)
		gl.Rect(left, bottom, right, top)
		gl.Color(feeding and hungerBar.feedColor or hungerBar.hungerColor)
		gl.Rect(left + 1, bottom + 1, fillRight, top - 1)
		gl.Texture(feeding and hungerBar.feedPattern or hungerBar.hungerPattern)
		gl.Color(hungerBar.patternColor)
		local strip = hungerBar.patternTiles * (panelFontSize - 2) / width
		gl.TexRect(left + 1, bottom + 1, fillRight, top - 1, 0, 0, hungerBar.patternTiles * fill, strip)
		if feeding then
			local mark = left + 1 + width * hungerBar.blastMark
			gl.Texture(false)
			gl.Color(1, 1, 1, 1)
			gl.Rect(mark - 1, bottom, mark + 1, top)
		else
			gl.Texture(hungerBar.skull)
			gl.Color(1, 1, 1, 1)
			gl.TexRect(left + 2, bottom, left + 2 + panelFontSize, top)
		end
		gl.Texture(false)
		gl.Color(1, 1, 1, 1)
	end
	font:Begin()
	font:SetTextColor(1, 1, 1, 1)
	font:SetOutlineColor(0, 0, 0, 1)
	local currentTime = GetGameSeconds()
	if currentTime > gameInfo.scavGracePeriod then
		if gameInfo.scavBossAnger < 100 then
			local gain = 0
			if Spring.GetGameRulesParam("ScavBossAngerGain_Base") then
				font:Print(
					textColor
						.. BAR.I18N(
							"ui.scavs.bossAngerBase",
							{ value = math.round(Spring.GetGameRulesParam("ScavBossAngerGain_Base"), 3) }
						),
					panelMarginX + 5,
					PanelRow(3),
					panelFontSize,
					""
				)
				font:Print(
					textColor
						.. BAR.I18N(
							"ui.scavs.bossAngerAggression",
							{ value = math.round(Spring.GetGameRulesParam("ScavBossAngerGain_Aggression"), 3) }
						),
					panelMarginX + 5,
					PanelRow(4),
					panelFontSize,
					""
				)
				--font:Print(textColor .. Spring.I18N('ui.scavs.bossAngerEco', { value = math.round(Spring.GetGameRulesParam("ScavBossAngerGain_Eco"), 3) }), panelMarginX+5, PanelRow(5), panelFontSize, "")
				gain = math.round(Spring.GetGameRulesParam("ScavBossAngerGain_Base"), 3)
					+ math.round(Spring.GetGameRulesParam("ScavBossAngerGain_Aggression"), 3)
					+ math.round(Spring.GetGameRulesParam("ScavBossAngerGain_Eco"), 3)
			end
			--font:Print(textColor .. Spring.I18N('ui.scavs.bossAngerWithGain', { anger = gameInfo.scavBossAnger, gain = math.round(gain, 3) }), panelMarginX, PanelRow(1), panelFontSize, "")
			font:Print(
				textColor
					.. BAR.I18N(
						"ui.scavs.bossAngerWithTech",
						{ anger = mathFloor(0.5 + gameInfo.scavBossAnger), techAnger = gameInfo.scavTechAnger }
					),
				panelMarginX,
				PanelRow(1),
				panelFontSize,
				""
			)

			local totalSeconds = ((100 - gameInfo.scavBossAnger) / gain)
			if currentTime <= gameInfo.scavGracePeriod then
				totalSeconds = totalSeconds - mathMin(30, (currentTime - gameInfo.scavGracePeriod + 30))
			end
			time = string.formatTime(totalSeconds)
			if totalSeconds < 1800 or revealedBossEta then
				if not revealedBossEta then
					revealedBossEta = true
				end
				font:Print(
					textColor .. BAR.I18N("ui.scavs.bossETA", { count = nBosses, time = time }),
					panelMarginX + 5,
					PanelRow(2),
					panelFontSize,
					""
				)
			end
			if #currentlyResistantToList > 0 then
				currentlyResistantToList = {}
				currentlyResistantTo = {}
			end
		else
			font:Print(
				textColor .. BAR.I18N("ui.scavs.bossHealth", { count = nBosses, health = gameInfo.scavBossHealth }),
				panelMarginX,
				PanelRow(1),
				panelFontSize,
				""
			)

			local overheats = Spring.GetGameRulesParam("scavBossOverheats") == 1
			local staggerText = overheats and "ui.scavs.bossOverheat" or "ui.scavs.bossStagger"
			if Spring.GetGameRulesParam("scavBossHealShield") == 1 then
				font:Print(
					"\255\255\255\0" .. BAR.I18N("ui.scavs.bossHealShield", { count = nBosses }),
					panelMarginX,
					PanelRow(2),
					panelFontSize,
					""
				)
			elseif Spring.GetGameRulesParam("scavBossStaggerActive") == false then
				font:Print(
					textColor
						.. BAR.I18N(
							staggerText .. "Percentage",
							{ count = nBosses, value = 100 - Spring.GetGameRulesParam("scavBossStaggerPercentage") }
						),
					panelMarginX,
					PanelRow(2),
					panelFontSize,
					""
				)
			else
				font:Print(
					"\255\255\255\0" .. BAR.I18N(staggerText .. "Active", { count = nBosses }),
					panelMarginX,
					PanelRow(2),
					panelFontSize,
					""
				)
				font:Print(
					"\255\255\255\0"
						.. BAR.I18N(
							staggerText .. "Percentage",
							{ count = nBosses, value = 100 - Spring.GetGameRulesParam("scavBossStaggerPercentage") }
						),
					panelMarginX,
					PanelRow(3),
					panelFontSize,
					""
				)
			end
			if nBosses > 1 then
				font:Print(
					textColor
						.. BAR.I18N("ui.scavs.bossesKilled", { nKilled = gameInfo.scavBossesKilled, nTotal = nBosses }),
					panelMarginX,
					PanelRow(4),
					panelFontSize,
					""
				)
			end
			if hunger >= 0 and meal < 0 and hunger >= 100 then
				hungerBar.font:SetOutlineColor(hungerBar.huntingOutline)
				hungerBar.font:Print(
					textColor .. BAR.I18N("ui.scavs.bossHunting"),
					panelMarginX,
					PanelRow(hungerRow),
					panelFontSize,
					"o"
				)
			elseif hunger >= 0 then
				font:Print(
					textColor .. BAR.I18N(meal >= 0 and "ui.scavs.bossFeeding" or "ui.scavs.bossHunger"),
					panelMarginX,
					PanelRow(hungerRow),
					panelFontSize,
					""
				)
			end
			for i = 1, #currentlyResistantToList do
				if i == 1 then
					font:Print(
						textColor .. BAR.I18N("ui.scavs.bossResistantToList", { count = nBosses }),
						panelMarginX,
						PanelRow(12),
						panelFontSize,
						""
					)
				end
				font:Print(
					textColor .. UnitDefs[currentlyResistantToList[i]].translatedHumanName,
					panelMarginX + 20,
					PanelRow(12 + i),
					panelFontSize,
					""
				)
			end
		end
	else
		font:Print(
			textColor
				.. BAR.I18N(
					"ui.scavs.gracePeriod",
					{ time = string.formatTime(mathCeil(((currentTime - gameInfo.scavGracePeriod) * -1) - 0.5)) }
				),
			panelMarginX,
			PanelRow(1),
			panelFontSize,
			""
		)
	end

	-- font:Print(textColor .. Spring.I18N('ui.scavs.scavKillCount', { count = gameInfo.scavKills }), panelMarginX, PanelRow(6), panelFontSize, "")
	local endless = ""
	if Spring.GetModOptions().scav_endless then
		endless = " (" .. BAR.I18N("ui.scavs.difficulty.endless") .. ")"
	end
	local difficultyCaption = BAR.I18N("ui.scavs.difficulty." .. difficultyOption)
	font:Print(
		textColor .. BAR.I18N("ui.scavs.mode", { mode = difficultyCaption }) .. endless,
		panelMarginX,
		h - 195,
		panelFontSize,
		""
	)
	font:End()

	gl.Texture(false)
	gl.PopMatrix()
end

local function getMarqueeMessage(scavEventArgs)
	local messages = {}
	if scavEventArgs.type == "firstWave" then
		messages[1] = textColor .. BAR.I18N("ui.scavs.firstWave1")
		messages[2] = textColor .. BAR.I18N("ui.scavs.firstWave2")
	elseif scavEventArgs.type == "boss" then
		messages[1] = textColor .. BAR.I18N("ui.scavs.bossIsAngry1", { count = nBosses })
		messages[2] = textColor .. BAR.I18N("ui.scavs.bossIsAngry2")
	elseif scavEventArgs.type == "airWave" then
		messages[1] = textColor .. BAR.I18N("ui.scavs.wave1", { waveNumber = scavEventArgs.waveCount })
		messages[2] = textColor .. BAR.I18N("ui.scavs.airWave1")
		messages[3] = textColor .. BAR.I18N("ui.scavs.airWave2", { unitCount = scavEventArgs.number })
	elseif scavEventArgs.type == "wave" then
		messages[1] = textColor .. BAR.I18N("ui.scavs.wave1", { waveNumber = scavEventArgs.waveCount })
		messages[2] = textColor .. BAR.I18N("ui.scavs.wave2", { unitCount = scavEventArgs.number })
	elseif scavEventArgs.type == "bossResistance" then
		messages[1] = textColor .. BAR.I18N("ui.scavs.resistanceUnits", { count = nBosses })
		for i, unitDefID in ipairs(scavEventArgs.unitDefIDs) do
			messages[i + 1] = textColor .. UnitDefs[unitDefID].translatedHumanName
		end
	end

	refreshMarqueeMessage = false

	return messages
end

local function showResistances()
	for _, unitDefID in ipairs(resistancesTable) do
		currentlyResistantToList[#currentlyResistantToList + 1] = unitDefID
	end
	showMarqueeMessage = true
	refreshMarqueeMessage = true
	messageArgs = { type = "bossResistance", unitDefIDs = resistancesTable }
	waveTime = Spring.GetTimer()
	resistancesTable = {}
end

local function Draw()
	if not enabled or not gameInfo then
		return
	end

	if updatePanel then
		if guiPanel then
			gl.DeleteList(guiPanel)
			guiPanel = nil
		end
		guiPanel = gl.CreateList(CreatePanelDisplayList)
		updatePanel = false
	end

	if guiPanel then
		gl.CallList(guiPanel)
	end

	if showMarqueeMessage then
		local t = Spring.GetTimer()

		local waveY = viewSizeY - Spring.DiffTimers(t, waveTime) * waveSpeed * viewSizeY
		if waveY > 0 then
			if refreshMarqueeMessage or not marqueeMessage then
				marqueeMessage = getMarqueeMessage(messageArgs)
			end

			font2:Begin()
			for i, message in ipairs(marqueeMessage) do
				font2:Print(
					message,
					viewSizeX / 2,
					waveY - (WaveRow(i) * widgetScale),
					waveFontSize * widgetScale,
					"co"
				)
			end
			font2:End()
		else
			showMarqueeMessage = false
			messageArgs = nil
			waveY = viewSizeY
		end
	elseif #resistancesTable > 0 then
		showResistances()
	end
end

local function UpdateRules()
	if not gameInfo then
		gameInfo = {}
	end

	for _, rule in ipairs(rules) do
		gameInfo[rule] = Spring.GetGameRulesParam(rule) or 0
	end
	if gameInfo.scavBossesTotal > 0 then
		nBosses = gameInfo.scavBossesTotal
	end
	gameInfo.scavCounts = getScavCounts("Count")
	gameInfo.scavKills = getScavCounts("Kills")

	updatePanel = true
end

local function ScavEvent(scavEventArgs)
	if
		scavEventArgs.type == "firstWave"
		or (scavEventArgs.type == "boss" and Spring.DiffTimers(Spring.GetTimer(), bossToastTimer) > 10)
	then
		showMarqueeMessage = true
		refreshMarqueeMessage = true
		messageArgs = scavEventArgs
		waveTime = Spring.GetTimer()
		if scavEventArgs.type == "boss" then
			bossToastTimer = Spring.GetTimer()
		end
	end

	if scavEventArgs.type == "bossResistance" then
		if scavEventArgs.number then
			if not currentlyResistantTo[scavEventArgs.number] then
				table.insert(resistancesTable, scavEventArgs.number)
				currentlyResistantTo[scavEventArgs.number] = true
			end
		end
	end

	if
		(scavEventArgs.type == "wave" or scavEventArgs.type == "airWave")
		and config.useWaveMsg
		and gameInfo.scavBossAnger <= 99
	then
		waveCount = waveCount + 1
		scavEventArgs.waveCount = waveCount
		showMarqueeMessage = true
		refreshMarqueeMessage = true
		messageArgs = scavEventArgs
		waveTime = Spring.GetTimer()
	end
end

function widget:Initialize()
	widget:ViewResize()

	displayList = gl.CreateList(function()
		gl.Blending(true)
		gl.Color(1, 1, 1, 1)
		gl.Texture(panelTexture)
		gl.TexRect(0, 0, w, h)
	end)

	UpdateRules()
end

function widget:ScavEvent(scavEventArgs)
	ScavEvent(scavEventArgs)
end

function widget:Shutdown()
	if hasScavEvent then
		Spring.SendCommands({ "luarules HasScavEvent 0" })
	end

	if guiPanel then
		gl.DeleteList(guiPanel)
		guiPanel = nil
	end

	gl.DeleteList(displayList)
	gl.DeleteTexture(panelTexture)
end

function widget:GameFrame(n)
	if not hasScavEvent and n > 1 then
		Spring.SendCommands({ "luarules HasScavEvent 1" })
		hasScavEvent = true
	end
	if n % 30 < 1 then
		UpdateRules()
		if not enabled and n > 1 then
			enabled = true
		end
	end
	if gotScore then
		local sDif = gotScore - scoreCount
		if sDif > 0 then
			scoreCount = scoreCount + mathCeil(sDif / 7.654321)
			if scoreCount > gotScore then
				scoreCount = gotScore
			else
				updatePanel = true
			end
		end
	end
end

function widget:DrawScreen()
	Draw()
end

function widget:MouseMove(x, y, dx, dy, button)
	if enabled and moving then
		updatePos(x1 + dx, y1 + dy)
		cornerX = (x1 - viewSizeX) / widgetScale
		cornerY = (y1 - viewSizeY) / widgetScale
	end
end

function widget:MousePress(x, y, button)
	if enabled and x > x1 and x < x1 + (w * widgetScale) and y > y1 and y < y1 + (h * widgetScale) then
		capture = true
		moving = true
	end
	return capture
end

function widget:MouseRelease(x, y, button)
	if not enabled then
		return
	end
	capture = nil
	moving = nil
	return capture
end

function widget:ViewResize()
	vsx, vsy = spGetViewGeometry()

	font = WG.fonts.getFont()
	font2 = WG.fonts.getFont(2)
	hungerBar.font = WG.fonts.getFont(nil, 1, hungerBar.huntingOutlineSize, hungerBar.huntingOutlineStrength)

	viewSizeX, viewSizeY = vsx, vsy
	widgetScale = (0.75 + (viewSizeX * viewSizeY / 10000000)) * customScale
	placePanel()
end

function widget:GetConfigData()
	return { cornerX = cornerX, cornerY = cornerY }
end

function widget:SetConfigData(data)
	if type(data.cornerX) == "number" and type(data.cornerY) == "number" then
		cornerX, cornerY = data.cornerX, data.cornerY
	end
end

function widget:LanguageChanged()
	refreshMarqueeMessage = true
	updatePanel = true
end
