local mode ---@type PveMode
for _, candidate in ipairs(require("common/pve_modes")) do
	if BAR.Utilities.Gametype[candidate.gametype]() then
		if mode then
			return false -- the spawners do not run with raptors and scavengers in one game
		end
		mode = candidate
	end
end
if not mode or not Spring.GetGameRulesParam(mode.rulesParams.difficulty) then
	return false
end

local panels = {
	raptors = {
		-- the player's saved position and on/off state are kept under the name
		name = "Raptor Stats Panel",
		desc = "Shows statistics and progress when fighting vs Raptors",
		texture = ":n:LuaUI/Images/raptorpanel.tga",
		marginX = 30,
		marginY = 40,
		right = 271, -- inner edge of the frame
		burrowRow = 5,
		resistanceRow = 11, -- and down, below the panel
		difficultyX = 80,
		difficultyY = 40,
		difficultyRight = 271,
		difficulties = "ui.raptors.difficulty.",
		text = {
			angerWithTech = "ui.raptors.queenAngerWithTech",
			angerBase = "ui.raptors.queenAngerBase",
			angerAggression = "ui.raptors.queenAngerAggression",
			bossETA = "ui.raptors.queenETA",
			bossHealth = "ui.raptors.queenHealth",
			bossesKilled = "ui.raptors.queensKilled",
			staggerActive = "ui.raptors.queenStaggerActive",
			staggerPercentage = "ui.raptors.queenStaggerPercentage",
			resistantToList = "ui.raptors.queenResistantToList",
			resistanceUnits = "ui.raptors.resistanceUnits",
			gracePeriod = "ui.raptors.gracePeriod",
			burrowCount = "ui.raptors.burrowCount",
			killCount = "ui.raptors.raptorKillCount",
			mode = "ui.raptors.mode",
			firstWave1 = "ui.raptors.firstWave1",
			firstWave2 = "ui.raptors.firstWave2",
			bossIsAngry1 = "ui.raptors.queenIsAngry1",
			bossIsAngry2 = "ui.raptors.queenIsAngry2",
			wave1 = "ui.raptors.wave1",
			wave2 = "ui.raptors.wave2",
		},
	},
	scavengers = {
		name = "Scav Stats Panel",
		desc = "Shows statistics and progress when fighting vs Scavs",
		texture = ":n:LuaUI/Images/scavpanel.png",
		marginX = 15,
		marginY = 25,
		right = 275,
		burrowRow = 6,
		resistanceRow = 12,
		difficultyX = 15,
		difficultyY = 15,
		difficultyRight = 258, -- the frame is narrower beside the emblem
		difficulties = "ui.scavs.difficulty.",
		text = {
			angerWithTech = "ui.scavs.bossAngerWithTech",
			angerBase = "ui.scavs.bossAngerBase",
			angerAggression = "ui.scavs.bossAngerAggression",
			bossETA = "ui.scavs.bossETA",
			bossHealth = "ui.scavs.bossHealth",
			bossesKilled = "ui.scavs.bossesKilled",
			staggerActive = "ui.scavs.bossStaggerActive",
			staggerPercentage = "ui.scavs.bossStaggerPercentage",
			overheatActive = "ui.scavs.bossOverheatActive",
			overheatPercentage = "ui.scavs.bossOverheatPercentage",
			healShield = "ui.scavs.bossHealShield",
			hunger = "ui.scavs.bossHunger",
			hunting = "ui.scavs.bossHunting",
			feeding = "ui.scavs.bossFeeding",
			resistantToList = "ui.scavs.bossResistantToList",
			resistanceUnits = "ui.scavs.resistanceUnits",
			gracePeriod = "ui.scavs.gracePeriod",
			burrowCount = "ui.scavs.burrowCount",
			mode = "ui.scavs.mode",
			firstWave1 = "ui.scavs.firstWave1",
			firstWave2 = "ui.scavs.firstWave2",
			bossIsAngry1 = "ui.scavs.bossIsAngry1",
			bossIsAngry2 = "ui.scavs.bossIsAngry2",
			wave1 = "ui.scavs.wave1",
			wave2 = "ui.scavs.wave2",
		},
		hungerBar = {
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
		},
	},
}
local panel = panels[mode.name]

local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = panel.name,
		desc = panel.desc,
		author = "quantum",
		date = "May 04, 2008",
		license = "GNU GPL, v2 or later",
		layer = -9,
		enabled = true,
		component = "pvestats",
	}
end

-- Localized functions for performance
local mathCeil = math.ceil
local mathFloor = math.floor
local mathMax = math.max
local mathMin = math.min

-- Localized Spring API for performance
local spGetViewGeometry = Spring.GetViewGeometry
local spGetGameRulesParam = Spring.GetGameRulesParam
local spGetUnitHealth = Spring.GetUnitHealth
local spIsGUIHidden = Spring.IsGUIHidden

local params = mode.rulesParams
local eventTypes = mode.eventTypes
local text = panel.text
local hungerBar = panel.hungerBar

local customScale = 1
local widgetScale = customScale
local heightScale = 1 -- below 1 in a view less than 1080 high
local font, font2, huntingFont
local messageArgs, marqueeMessage, marqueeWidth
local refreshMarqueeMessage = false
local showMarqueeMessage = false

local GetGameSeconds = Spring.GetGameSeconds

local displayList

local panelFontSize = 14
local waveFontSize = 36

local viewSizeX, viewSizeY = 0, 0
local w = 300
local h = 210
local x1 = 0
local y1 = 0
local cornerX, cornerY -- dragged position: offset from the top right corner at scale 1, nil while never dragged
local panelMarginX = panel.marginX
local panelMarginY = panel.marginY
local panelSpacingY = 5
local waveSpacingY = 7
local marqueeGap = 10 -- between the messages and a panel they have to pass
local maxBossBars = 8 -- the weakest bosses
local bossBarColumns = 2
local bossBarGap = 5
local bossBarHeight = 17
local moving
local waveSpeed = 0.1
local waveCount = 0
local waveTime
local bossToastTimer = Spring.GetTimer()
local bossETARevealed = false
local enabled
local resistancesTable = {}
local currentlyResistantTo = {}
local currentlyResistantToList = {} -- unitDefIDs, in the order they were announced
local bossInfo -- the JSON that livingBosses was read from
local livingBosses = {} -- { unitID, health from 0 to 1 }, the weakest first
local areResistancesRestored = false

local guiPanel --// a displayList
local updatePanel

local modOptions = Spring.GetModOptions()
local difficultyOption = modOptions[mode.modOptions.difficulty]
local endlessOption = modOptions[mode.modOptions.endless]
local nBosses = modOptions[mode.modOptions.bossCount]

local gameInfo -- rules params by neutral name, read once a second, 0 while unset
local gameInfoNames = {
	"bossAnger",
	"bossesKilled",
	"bossesTotal",
	"techAnger",
	"gracePeriod",
	"bossHealth",
	"unitKills",
}

local textColor = "\255\255\255\255"
local alertColor = "\255\255\255\0"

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
		updatePos(viewSizeX - 320 * heightScale, viewSizeY - 300 * heightScale)
	end
end

local function PanelRow(n)
	return h - panelMarginY - (n - 1) * (panelFontSize + panelSpacingY)
end

local function WaveRow(n)
	return n * (waveFontSize + waveSpacingY)
end

-- Smaller where the message would run over the right edge of the frame.
local function printFitted(rowFont, message, x, y, right, options)
	local size = mathMin(panelFontSize, (right - x) / rowFont:GetTextWidth(message))
	rowFont:Print(message, x, y, size, options)
end

local function printRow(row, message, indent, color)
	printFitted(font, (color or textColor) .. message, panelMarginX + (indent or 0), PanelRow(row), panel.right, "")
end

local function drawHungerBar(hunger, meal, row)
	local left, right, bottom = w * 0.45, w - panelMarginX * 3, PanelRow(row) - 2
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
		local markSize = mathMax(1, 0.5 / widgetScale) -- narrower than a pixel it would not show
		gl.Texture(false)
		gl.Color(1, 1, 1, 1)
		gl.Rect(mark - markSize, bottom, mark + markSize, top)
	else
		gl.Texture(hungerBar.skull)
		gl.Color(1, 1, 1, 1)
		gl.TexRect(left + 2, bottom, left + 2 + panelFontSize, top)
	end
	gl.Texture(false)
	gl.Color(1, 1, 1, 1)
end

-- The bosses with a bar of their own: with several, those whose health the engine lets this player see.
local function getBossBars()
	local bars = {}
	if nBosses > 1 then
		for _, boss in ipairs(livingBosses) do
			if #bars < maxBossBars and spGetUnitHealth(boss.unitID) then
				bars[#bars + 1] = boss
			end
		end
	end
	return bars
end

-- to a whole pixel, as the panel stands on one
local function snap(length)
	return mathFloor(length * widgetScale + 0.5) / widgetScale
end

local function drawHealthBar(health, left, right, row)
	local bottom = PanelRow(row) - 4
	local top, pixel = snap(bottom + bossBarHeight), 1 / widgetScale
	left, right, bottom = snap(left), snap(right), snap(bottom)
	gl.Color(0, 0, 0, 0.6)
	gl.Rect(left, bottom, right, top)
	gl.Color(0.7 * mathMin(1, 2 - 2 * health), 0.7 * mathMin(1, 2 * health), 0, 0.8)
	gl.Rect(left + pixel, bottom + pixel, snap(left + pixel + (right - left - 2 * pixel) * health), top - pixel)
end

-- left edge, right edge and row of the bar of a boss, below the panel
local function getBossBarPlace(i)
	local column = (i - 1) % bossBarColumns
	local width = (panel.right - panelMarginX + bossBarGap) / bossBarColumns
	local left = panelMarginX + column * width
	return left, left + width - bossBarGap, panel.resistanceRow + mathFloor((i - 1) / bossBarColumns)
end

local function drawBossHealth(bossBars)
	gl.Texture(false)
	drawHealthBar(mathMin(1, gameInfo.bossHealth / 100), panelMarginX - 3, panel.right, 1)
	for i, boss in ipairs(bossBars) do
		drawHealthBar(boss.health, getBossBarPlace(i))
	end
	gl.Color(1, 1, 1, 1)
end

local function printBossBars(bossBars)
	for i, boss in ipairs(bossBars) do
		local left, right, row = getBossBarPlace(i)
		local percentage = mathFloor(boss.health * 100 + 0.5) .. "%"
		font:Print(textColor .. percentage, (left + right) / 2, PanelRow(row), panelFontSize, "c")
	end
end

local function printHunger(hunger, meal, row)
	if meal < 0 and hunger >= 100 then
		huntingFont:SetOutlineColor(hungerBar.huntingOutline)
		printFitted(huntingFont, textColor .. BAR.I18N(text.hunting), panelMarginX, PanelRow(row), panel.right, "o")
	else
		printRow(row, BAR.I18N(meal >= 0 and text.feeding or text.hunger))
	end
end

-- The engine prints every digit of a 32-bit float, with %g too: 1.111 as 1.11100006
local function formatGain(gain)
	return (("%.3f"):format(gain):gsub("%.?0+$", ""))
end

local function printBossProgress()
	local gain = 0
	if spGetGameRulesParam(params.bossAngerGainBase) then
		local base = math.round(spGetGameRulesParam(params.bossAngerGainBase), 3)
		local aggression = math.round(spGetGameRulesParam(params.bossAngerGainAggression), 3)
		printRow(3, BAR.I18N(text.angerBase, { value = formatGain(base) }), 5)
		printRow(4, BAR.I18N(text.angerAggression, { value = formatGain(aggression) }), 5)
		gain = base + aggression + math.round(spGetGameRulesParam(params.bossAngerGainEco), 3)
	end
	printRow(
		1,
		BAR.I18N(text.angerWithTech, { anger = mathFloor(0.5 + gameInfo.bossAnger), techAnger = gameInfo.techAnger })
	)

	local totalSeconds = (100 - gameInfo.bossAnger) / gain
	if totalSeconds < 1800 or bossETARevealed then
		bossETARevealed = true
		printRow(2, BAR.I18N(text.bossETA, { count = nBosses, time = string.formatTime(totalSeconds) }), 5)
	end
	if #currentlyResistantToList > 0 then
		currentlyResistantToList = {}
		currentlyResistantTo = {}
	end
end

local function printStagger()
	local percentage = spGetGameRulesParam(params.bossStaggerPercentage)
	if not percentage then
		return -- the boss is due but found no place to spawn yet
	end
	local activeText, percentageText = text.staggerActive, text.staggerPercentage
	if params.bossOverheats and spGetGameRulesParam(params.bossOverheats) == 1 then
		activeText, percentageText = text.overheatActive, text.overheatPercentage
	end
	percentageText = BAR.I18N(percentageText, { count = nBosses, value = 100 - percentage })
	if spGetGameRulesParam(params.bossStaggerActive) == false then
		printRow(2, percentageText)
	else
		printRow(2, BAR.I18N(activeText, { count = nBosses }), 0, alertColor)
		printRow(3, percentageText, 0, alertColor)
	end
end

local function printBossFight()
	printRow(1, BAR.I18N(text.bossHealth, { count = nBosses, health = gameInfo.bossHealth }))
	if params.bossHealShield and spGetGameRulesParam(params.bossHealShield) == 1 then
		printRow(2, BAR.I18N(text.healShield, { count = nBosses }), 0, alertColor)
	else
		printStagger()
	end
	if nBosses > 1 then
		printRow(4, BAR.I18N(text.bossesKilled, { nKilled = gameInfo.bossesKilled, nTotal = nBosses }))
	end
end

local function printResistances(row)
	if #currentlyResistantToList == 0 then
		return
	end
	printRow(row, BAR.I18N(text.resistantToList, { count = nBosses }))
	for i, unitDefID in ipairs(currentlyResistantToList) do
		printRow(row + i, UnitDefs[unitDefID].translatedHumanName, 20)
	end
end

-- nil while the number of burrows is not known
local function getBurrowCount()
	if gameInfo.bossesKilled >= nBosses then
		return nil -- the spawner no longer counts once the game is won
	end
	return spGetGameRulesParam(params.burrowCount)
end

local function CreatePanelDisplayList()
	gl.PushMatrix()
	gl.Translate(x1, y1, 0)
	gl.Scale(widgetScale, widgetScale, 1)
	gl.CallList(displayList)

	local bossBars
	if gameInfo.bossAnger >= 100 and #livingBosses > 0 then
		bossBars = getBossBars()
		drawBossHealth(bossBars)
	end

	local hunger, meal, hungerRow = -1, -1, nil
	if hungerBar and gameInfo.bossAnger >= 100 then
		hunger = spGetGameRulesParam(params.bossHunger) or -1
		meal = spGetGameRulesParam(params.bossMeal) or -1
		hungerRow = nBosses > 1 and 5 or spGetGameRulesParam(params.bossStaggerActive) == false and 3 or 4
		if hunger >= 0 then
			drawHungerBar(hunger, meal, hungerRow)
		end
	end

	font:Begin()
	font:SetTextColor(1, 1, 1, 1)
	font:SetOutlineColor(0, 0, 0, 1)
	local currentTime = GetGameSeconds()
	if currentTime <= gameInfo.gracePeriod then
		local secondsLeft = mathCeil(((currentTime - gameInfo.gracePeriod) * -1) - 0.5)
		printRow(1, BAR.I18N(text.gracePeriod, { time = string.formatTime(secondsLeft) }))
	elseif gameInfo.bossAnger < 100 then
		printBossProgress()
	else
		printBossFight()
		if hunger >= 0 then
			printHunger(hunger, meal, hungerRow)
		end
		local resistanceRow = panel.resistanceRow
		if bossBars then
			printBossBars(bossBars)
			resistanceRow = resistanceRow + mathCeil(#bossBars / bossBarColumns)
		end
		printResistances(resistanceRow)
	end

	local burrowCount = getBurrowCount()
	if burrowCount then
		printRow(panel.burrowRow, BAR.I18N(text.burrowCount, { count = burrowCount }))
	end
	if text.killCount then
		printRow(6, BAR.I18N(text.killCount, { count = gameInfo.unitKills }))
	end

	local endless = ""
	if endlessOption then
		endless = " (" .. BAR.I18N(panel.difficulties .. "endless") .. ")"
	end
	local difficultyCaption = BAR.I18N(panel.difficulties .. difficultyOption)
	printFitted(
		font,
		textColor .. BAR.I18N(text.mode, { mode = difficultyCaption }) .. endless,
		panel.difficultyX,
		panel.difficultyY,
		panel.difficultyRight,
		""
	)
	font:End()

	gl.Texture(false)
	gl.PopMatrix()
end

local function getMarqueeMessage(eventArgs)
	local messages = {}
	if eventArgs.type == eventTypes.firstWave then
		messages[1] = textColor .. BAR.I18N(text.firstWave1)
		messages[2] = textColor .. BAR.I18N(text.firstWave2)
	elseif eventArgs.type == eventTypes.boss then
		messages[1] = textColor .. BAR.I18N(text.bossIsAngry1, { count = nBosses })
		messages[2] = textColor .. BAR.I18N(text.bossIsAngry2)
	elseif eventArgs.type == eventTypes.wave then
		messages[1] = textColor .. BAR.I18N(text.wave1, { waveNumber = eventArgs.waveCount })
		messages[2] = textColor .. BAR.I18N(text.wave2, { unitCount = eventArgs.number })
	elseif eventArgs.type == eventTypes.bossResistance then
		messages[1] = textColor .. BAR.I18N(text.resistanceUnits, { count = nBosses })
		for i, unitDefID in ipairs(eventArgs.unitDefIDs) do
			messages[i + 1] = textColor .. UnitDefs[unitDefID].translatedHumanName
		end
	end

	marqueeWidth = 0
	for _, message in ipairs(messages) do
		marqueeWidth = mathMax(marqueeWidth, font2:GetTextWidth(message) * waveFontSize)
	end

	refreshMarqueeMessage = false

	return messages
end

-- The center and the scale of the message rows. They move down the whole screen, so they pass
-- a panel that stands in their way on the side with the most room, smaller when that is too narrow.
local function getMarqueePlace()
	local center, halfWidth = viewSizeX / 2, marqueeWidth * widgetScale / 2
	local x2 = x1 + w * widgetScale
	if center + halfWidth <= x1 or center - halfWidth >= x2 then
		return center, widgetScale
	end
	local gap = marqueeGap * widgetScale
	local roomLeft, roomRight = x1 - 2 * gap, viewSizeX - x2 - 2 * gap
	local room = mathMax(roomLeft, roomRight)
	if room <= 0 then
		return center, widgetScale
	end
	local shrink = mathMin(1, room / (2 * halfWidth))
	halfWidth = halfWidth * shrink
	return roomLeft >= roomRight and x1 - gap - halfWidth or x2 + gap + halfWidth, widgetScale * shrink
end

local function startMarquee(eventArgs)
	showMarqueeMessage = true
	refreshMarqueeMessage = true
	messageArgs = eventArgs
	waveTime = Spring.GetTimer()
end

local function showResistances()
	for _, unitDefID in ipairs(resistancesTable) do
		currentlyResistantToList[#currentlyResistantToList + 1] = unitDefID
	end
	startMarquee({ type = eventTypes.bossResistance, unitDefIDs = resistancesTable })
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

			local waveX, waveScale = getMarqueePlace()
			font2:Begin()
			for i, message in ipairs(marqueeMessage) do
				font2:Print(message, waveX, waveY - (WaveRow(i) * waveScale), waveFontSize * waveScale, "co")
			end
			font2:End()
		else
			showMarqueeMessage = false
			messageArgs = nil
		end
	elseif #resistancesTable > 0 then
		showResistances()
	end
end

-- One table of the published JSON. Decoding all of it takes ten times as long: it holds every unit that hit a boss.
local function decodeBossInfo(name)
	local json = bossInfo:match('"' .. name .. '":(%b{})') -- an empty one is written as []
	return json and Json.decode(json) or {}
end

local function restoreResistances()
	areResistancesRestored = true
	local resisted = {}
	for key, resistance in pairs(decodeBossInfo("resistances")) do
		local unitDefID = tonumber(key)
		if resistance.notify == 1 and not currentlyResistantTo[unitDefID] then
			currentlyResistantTo[unitDefID] = true
			resisted[#resisted + 1] = { unitDefID = unitDefID, percent = resistance.percent }
		end
	end
	table.sort(resisted, function(a, b)
		return a.percent > b.percent
	end)
	for _, resistance in ipairs(resisted) do
		currentlyResistantToList[#currentlyResistantToList + 1] = resistance.unitDefID
	end
end

local function updateBossInfo()
	local published = spGetGameRulesParam(params.bossInfo)
	if not published or published == bossInfo then
		return
	end
	bossInfo = published
	livingBosses = {}
	for unitID, status in pairs(decodeBossInfo("statuses")) do
		if status.health and not status.isDead then
			livingBosses[#livingBosses + 1] = {
				unitID = tonumber(unitID),
				health = mathMin(1, status.health / status.maxHealth),
			}
		end
	end
	table.sort(livingBosses, function(a, b)
		return a.health < b.health
	end)
	if not areResistancesRestored then -- after that the events tell
		restoreResistances()
	end
end

local function UpdateRules()
	gameInfo = gameInfo or {}
	for _, name in ipairs(gameInfoNames) do
		local param = params[name]
		gameInfo[name] = param and spGetGameRulesParam(param) or 0
	end
	if gameInfo.bossesTotal > 0 then
		nBosses = gameInfo.bossesTotal
	end
	if gameInfo.bossAnger >= 100 then
		updateBossInfo()
	end

	updatePanel = true
end

widget[mode.event] = function(_, eventArgs)
	local eventType = eventArgs.type
	if eventType == eventTypes.firstWave then
		startMarquee(eventArgs)
	elseif eventType == eventTypes.boss then
		-- one toast for bosses that arrive together
		if Spring.DiffTimers(Spring.GetTimer(), bossToastTimer) > 10 then
			startMarquee(eventArgs)
			bossToastTimer = Spring.GetTimer()
		end
	elseif eventType == eventTypes.bossResistance then
		local unitDefID = eventArgs.number
		if unitDefID and not currentlyResistantTo[unitDefID] then
			resistancesTable[#resistancesTable + 1] = unitDefID
			currentlyResistantTo[unitDefID] = true
		end
	elseif eventType == eventTypes.wave and gameInfo.bossAnger <= 99 then
		waveCount = waveCount + 1
		eventArgs.waveCount = waveCount
		startMarquee(eventArgs)
	end
end

function widget:Initialize()
	widget:ViewResize()

	displayList = gl.CreateList(function()
		gl.Blending(true)
		gl.Color(1, 1, 1, 1)
		gl.Texture(panel.texture)
		gl.TexRect(0, 0, w, h)
	end)

	UpdateRules()
end

function widget:Shutdown()
	if guiPanel then
		gl.DeleteList(guiPanel)
		guiPanel = nil
	end

	gl.DeleteList(displayList)
	gl.DeleteTexture(panel.texture)
end

function widget:GameFrame(n)
	if n % 30 < 1 then
		UpdateRules()
		if not enabled and n > 1 then
			enabled = true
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
	if button ~= 1 or not enabled or spIsGUIHidden() then
		return false
	end
	if x > x1 and x < x1 + (w * widgetScale) and y > y1 and y < y1 + (h * widgetScale) then
		moving = true
		return true
	end
	return false
end

function widget:MouseRelease(x, y, button)
	if button == 1 then
		moving = nil
	end
end

function widget:ViewResize()
	viewSizeX, viewSizeY = spGetViewGeometry()

	font = WG.fonts.getFont()
	font2 = WG.fonts.getFont(2)
	if hungerBar then
		huntingFont = WG.fonts.getFont(nil, 1, hungerBar.huntingOutlineSize, hungerBar.huntingOutlineStrength)
	end

	-- below a height of 1080: the scale of a view that high with the same shape, reduced by the height
	heightScale = mathMin(1, viewSizeY / 1080)
	local viewArea = viewSizeX * viewSizeY / (heightScale * heightScale)
	widgetScale = (0.75 + (viewArea / 10000000)) * customScale * heightScale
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
