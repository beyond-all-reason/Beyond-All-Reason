if not (BAR.Utilities.Gametype.IsRaptors() and not BAR.Utilities.Gametype.IsScavengers()) then
	return false
end

local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Raptor Stats Panel",
		desc = "Shows statistics and progress when fighting vs Raptors",
		author = "quantum",
		date = "May 04, 2008",
		license = "GNU GPL, v2 or later",
		layer = -9,
		enabled = true,
		component = "raptorstats",
	}
end

-- Localized functions for performance
local mathCeil = math.ceil
local mathFloor = math.floor
local mathMax = math.max
local mathMin = math.min

-- Localized Spring API for performance
local spGetViewGeometry = Spring.GetViewGeometry

local config = require("luarules/configs/raptor_spawn_defs")

local customScale = 1
local widgetScale = customScale
local font, font2
local messageArgs, marqueeMessage
local refreshMarqueeMessage = false
local showMarqueeMessage = false

if not BAR.Utilities.Gametype.IsRaptors() then
	return false
end

if not Spring.GetGameRulesParam("raptorDifficulty") then
	return false
end

local GetGameSeconds = Spring.GetGameSeconds

local displayList
local panelTexture = ":n:LuaUI/Images/raptorpanel.tga"

local panelFontSize = 14
local waveFontSize = 36

local vsx, vsy = spGetViewGeometry()

local viewSizeX, viewSizeY = 0, 0
local w = 300
local h = 210
local x1 = 0
local y1 = 0
local cornerX, cornerY -- dragged position: offset from the top right corner at scale 1, nil while never dragged
local panelMarginX = 30
local panelMarginY = 40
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
local hasRaptorEvent = false

local difficultyOption = Spring.GetModOptions().raptor_difficulty
local nBosses = Spring.GetModOptions().raptor_queen_count

local rules = {
	"raptorQueenTime",
	"raptorQueenAnger",
	"raptorQueensKilled",
	"raptorQueenStaggerActive",
	"raptorQueenStaggerPercentage",
	"raptorTechAnger",
	"raptorGracePeriod",
	"raptorQueenHealth",
	"lagging",
	"raptorDifficulty",
	"raptorCount",
	"raptoraCount",
	"raptorsCount",
	"raptorfCount",
	"raptorrCount",
	"raptorwCount",
	"raptorcCount",
	"raptorpCount",
	"raptorhCount",
	"raptor_turretCount",
	"raptor_dodoCount",
	"raptor_hiveCount",
	"raptorKills",
	"raptoraKills",
	"raptorsKills",
	"raptorfKills",
	"raptorrKills",
	"raptorwKills",
	"raptorcKills",
	"raptorpKills",
	"raptorhKills",
	"raptor_turretKills",
	"raptor_dodoKills",
	"raptor_hiveKills",
}

local textColor = "\255\255\255\255"

local raptorTypes = {
	"raptor",
	"raptora",
	"raptorh",
	"raptors",
	"raptorw",
	"raptor_dodo",
	"raptorp",
	"raptorf",
	"raptorc",
	"raptorr",
	"raptor_turret",
}

local function getRaptorCounts(type)
	local total = 0
	local subtotal

	for _, raptorType in ipairs(raptorTypes) do
		subtotal = gameInfo[raptorType .. type]
		total = total + subtotal
	end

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
	font:Begin()
	font:SetTextColor(1, 1, 1, 1)
	font:SetOutlineColor(0, 0, 0, 1)
	local currentTime = GetGameSeconds()
	if currentTime > gameInfo.raptorGracePeriod then
		if gameInfo.raptorQueenAnger < 100 then
			local gain = 0
			if Spring.GetGameRulesParam("RaptorQueenAngerGain_Base") then
				font:Print(
					textColor
						.. BAR.I18N(
							"ui.raptors.queenAngerBase",
							{ value = math.round(Spring.GetGameRulesParam("RaptorQueenAngerGain_Base"), 3) }
						),
					panelMarginX + 5,
					PanelRow(3),
					panelFontSize,
					""
				)
				font:Print(
					textColor
						.. BAR.I18N(
							"ui.raptors.queenAngerAggression",
							{ value = math.round(Spring.GetGameRulesParam("RaptorQueenAngerGain_Aggression"), 3) }
						),
					panelMarginX + 5,
					PanelRow(4),
					panelFontSize,
					""
				)
				--font:Print(textColor .. Spring.I18N('ui.raptors.queenAngerEco', { value = math.round(Spring.GetGameRulesParam("RaptorQueenAngerGain_Eco"), 3) }), panelMarginX+5, PanelRow(5), panelFontSize, "")
				gain = math.round(Spring.GetGameRulesParam("RaptorQueenAngerGain_Base"), 3)
					+ math.round(Spring.GetGameRulesParam("RaptorQueenAngerGain_Aggression"), 3)
					+ math.round(Spring.GetGameRulesParam("RaptorQueenAngerGain_Eco"), 3)
			end
			--font:Print(textColor .. Spring.I18N('ui.raptors.queenAngerWithGain', { anger = gameInfo.raptorQueenAnger, gain = math.round(gain, 3) }), panelMarginX, PanelRow(1), panelFontSize, "")
			font:Print(
				textColor
					.. BAR.I18N(
						"ui.raptors.queenAngerWithTech",
						{ anger = mathFloor(0.5 + gameInfo.raptorQueenAnger), techAnger = gameInfo.raptorTechAnger }
					),
				panelMarginX,
				PanelRow(1),
				panelFontSize,
				""
			)

			local totalSeconds = (100 - gameInfo.raptorQueenAnger) / gain
			time = string.formatTime(totalSeconds)
			if totalSeconds < 1800 or revealedQueenEta then
				if not revealedQueenEta then
					revealedQueenEta = true
				end
				font:Print(
					textColor .. BAR.I18N("ui.raptors.queenETA", { count = nBosses, time = time }),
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
				textColor
					.. BAR.I18N("ui.raptors.queenHealth", { count = nBosses, health = gameInfo.raptorQueenHealth }),
				panelMarginX,
				PanelRow(1),
				panelFontSize,
				""
			)
			if Spring.GetGameRulesParam("raptorQueenStaggerActive") == false then
				font:Print(
					textColor
						.. BAR.I18N(
							"ui.raptors.queenStaggerPercentage",
							{ count = nBosses, value = 100 - Spring.GetGameRulesParam("raptorQueenStaggerPercentage") }
						),
					panelMarginX,
					PanelRow(2),
					panelFontSize,
					""
				)
			else
				font:Print(
					"\255\255\255\0" .. BAR.I18N("ui.raptors.queenStaggerActive", { count = nBosses }),
					panelMarginX,
					PanelRow(2),
					panelFontSize,
					""
				)
				font:Print(
					"\255\255\255\0"
						.. BAR.I18N(
							"ui.raptors.queenStaggerPercentage",
							{ count = nBosses, value = 100 - Spring.GetGameRulesParam("raptorQueenStaggerPercentage") }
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
						.. BAR.I18N(
							"ui.raptors.queensKilled",
							{ nKilled = gameInfo.raptorQueensKilled, nTotal = nBosses }
						),
					panelMarginX,
					PanelRow(4),
					panelFontSize,
					""
				)
			end
			for i = 1, #currentlyResistantToList do
				if i == 1 then
					font:Print(
						textColor .. BAR.I18N("ui.raptors.queenResistantToList", { count = nBosses }),
						panelMarginX,
						PanelRow(11),
						panelFontSize,
						""
					)
				end
				font:Print(
					textColor .. UnitDefs[currentlyResistantToList[i]].translatedHumanName,
					panelMarginX + 20,
					PanelRow(11 + i),
					panelFontSize,
					""
				)
			end
		end
	else
		font:Print(
			textColor
				.. BAR.I18N(
					"ui.raptors.gracePeriod",
					{ time = string.formatTime(mathCeil(((currentTime - gameInfo.raptorGracePeriod) * -1) - 0.5)) }
				),
			panelMarginX,
			PanelRow(1),
			panelFontSize,
			""
		)
	end

	font:Print(
		textColor .. BAR.I18N("ui.raptors.raptorKillCount", { count = gameInfo.raptorKills }),
		panelMarginX,
		PanelRow(6),
		panelFontSize,
		""
	)
	local endless = ""
	if Spring.GetModOptions().raptor_endless then
		endless = " (" .. BAR.I18N("ui.raptors.difficulty.endless") .. ")"
	end
	local difficultyCaption = BAR.I18N("ui.raptors.difficulty." .. difficultyOption)
	font:Print(
		textColor .. BAR.I18N("ui.raptors.mode", { mode = difficultyCaption }) .. endless,
		80,
		h - 170,
		panelFontSize,
		""
	)
	font:End()

	gl.Texture(false)
	gl.PopMatrix()
end

local function getMarqueeMessage(raptorEventArgs)
	local messages = {}
	if raptorEventArgs.type == "firstWave" then
		messages[1] = textColor .. BAR.I18N("ui.raptors.firstWave1")
		messages[2] = textColor .. BAR.I18N("ui.raptors.firstWave2")
	elseif raptorEventArgs.type == "queen" then
		messages[1] = textColor .. BAR.I18N("ui.raptors.queenIsAngry1", { count = nBosses })
		messages[2] = textColor .. BAR.I18N("ui.raptors.queenIsAngry2")
	elseif raptorEventArgs.type == "airWave" then
		messages[1] = textColor .. BAR.I18N("ui.raptors.wave1", { waveNumber = raptorEventArgs.waveCount })
		messages[2] = textColor .. BAR.I18N("ui.raptors.airWave1")
		messages[3] = textColor .. BAR.I18N("ui.raptors.airWave2", { unitCount = raptorEventArgs.number })
	elseif raptorEventArgs.type == "wave" then
		messages[1] = textColor .. BAR.I18N("ui.raptors.wave1", { waveNumber = raptorEventArgs.waveCount })
		messages[2] = textColor .. BAR.I18N("ui.raptors.wave2", { unitCount = raptorEventArgs.number })
	elseif raptorEventArgs.type == "queenResistance" then
		messages[1] = textColor .. BAR.I18N("ui.raptors.resistanceUnits", { count = nBosses })
		for i, unitDefID in ipairs(raptorEventArgs.unitDefIDs) do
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
	messageArgs = { type = "queenResistance", unitDefIDs = resistancesTable }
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
	gameInfo.raptorCounts = getRaptorCounts("Count")
	gameInfo.raptorKills = getRaptorCounts("Kills")

	updatePanel = true
end

local function RaptorEvent(raptorEventArgs)
	if
		raptorEventArgs.type == "firstWave"
		or (raptorEventArgs.type == "queen" and Spring.DiffTimers(Spring.GetTimer(), bossToastTimer) > 10)
	then
		showMarqueeMessage = true
		refreshMarqueeMessage = true
		messageArgs = raptorEventArgs
		waveTime = Spring.GetTimer()
		if raptorEventArgs.type == "queen" then
			bossToastTimer = Spring.GetTimer()
		end
	end

	if raptorEventArgs.type == "queenResistance" then
		if raptorEventArgs.number then
			if not currentlyResistantTo[raptorEventArgs.number] then
				table.insert(resistancesTable, raptorEventArgs.number)
				currentlyResistantTo[raptorEventArgs.number] = true
			end
		end
	end

	if
		(raptorEventArgs.type == "wave" or raptorEventArgs.type == "airWave")
		and config.useWaveMsg
		and gameInfo.raptorQueenAnger <= 99
	then
		waveCount = waveCount + 1
		raptorEventArgs.waveCount = waveCount
		showMarqueeMessage = true
		refreshMarqueeMessage = true
		messageArgs = raptorEventArgs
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

function widget:RaptorEvent(raptorEventArgs)
	RaptorEvent(raptorEventArgs)
end

function widget:Shutdown()
	if hasRaptorEvent then
		Spring.SendCommands({ "luarules HasRaptorEvent 0" })
	end

	if guiPanel then
		gl.DeleteList(guiPanel)
		guiPanel = nil
	end

	gl.DeleteList(displayList)
	gl.DeleteTexture(panelTexture)
end

function widget:GameFrame(n)
	if not hasRaptorEvent and n > 1 then
		Spring.SendCommands({ "luarules HasRaptorEvent 1" })
		hasRaptorEvent = true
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
