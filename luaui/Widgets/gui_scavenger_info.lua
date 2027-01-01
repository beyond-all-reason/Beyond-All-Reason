local scavengersAIEnabled = BAR.Utilities.Gametype.IsScavengers()

if not scavengersAIEnabled then
	return
end

local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Scavenger Info",
		desc = "",
		author = "Floris",
		date = "Jan 2020",
		license = "GNU GPL, v2 or later",
		layer = -99990,
		enabled = true,
	}
end

-- Localized functions for performance
local mathFloor = math.floor

-- Localized Spring API for performance
local spGetViewGeometry = Spring.GetViewGeometry

local show = Spring.GetGameFrame() == 0 -- not after a reload in a running game, gets disabled when it has been loaded before

local vsx, vsy = spGetViewGeometry()

local textFile = VFS.LoadFile("gamedata/scavengers/infotext.txt")

local numGames = 0

local screenHeightOrg = 520
local screenWidthOrg = 1050
local screenHeight = screenHeightOrg
local screenWidth = screenWidthOrg
local startLine = 1

local customScale = 1
local centerPosX = 0.5
local centerPosY = 0.5
local screenX = (vsx * centerPosX) - (screenWidth / 2)
local screenY = (vsy * centerPosY) + (screenHeight / 2)

local math_isInRect = math.isInRect

local glCreateList = gl.CreateList
local glCallList = gl.CallList
local glDeleteList = gl.DeleteList

local widgetScale = 1

local textLines = {}
local textRows = {} -- textLines as drawn, word-wrapped

local maxLines = 20

local showOnceMore = false -- used because of GUI shader delay

local font, font2, loadedFontSize, titleRect, backgroundGuishader, textList

local RectRound, UiElement, UiScroller, elementCorner

local function removeGuishader()
	if not backgroundGuishader then
		return
	end
	-- the guishader frees a list it knows, one it does not know (it was reloaded) is freed here
	if not (WG.guishader and WG.guishader.DeleteDlist("text")) then
		glDeleteList(backgroundGuishader)
	end
	backgroundGuishader = nil
end

local function scrollTo(line)
	startLine = math.max(1, math.min(line, #textRows - maxLines + 1))
end

-- with the sizes DrawTextarea draws at: a line every 20, its text 16 high
local function layoutText()
	local width = screenWidth - mathFloor(28 * widgetScale)
	local height = screenHeight - mathFloor(28 * widgetScale)
	maxLines = mathFloor(height / (20 * widgetScale))
	local wrapWidth = (width - (50 * widgetScale)) * (loadedFontSize / (16 * widgetScale))
	textRows = {}
	for _, line in ipairs(textLines) do
		if line:find("^[A-Z][A-Z]") then
			textRows[#textRows + 1] = { title = true, text = line }
		else
			for _, text in ipairs(string.lines((font:WrapText(line, wrapWidth)))) do
				textRows[#textRows + 1] = { text = text }
			end
		end
	end
	-- blank lines at the end are nothing to scroll to
	while textRows[1] and not textRows[#textRows].text:find("%S") do
		textRows[#textRows] = nil
	end
	scrollTo(startLine)
end

function widget:ViewResize()
	vsx, vsy = spGetViewGeometry()
	widgetScale = ((vsx + vsy) / 2000) * 0.65 * customScale
	widgetScale = widgetScale * (1 - (0.11 * ((vsx / vsy) - 1.78))) -- make smaller for ultrawide screens

	screenHeight = mathFloor(screenHeightOrg * widgetScale)
	screenWidth = mathFloor(screenWidthOrg * widgetScale)
	screenX = mathFloor((vsx * centerPosX) - (screenWidth / 2))
	screenY = mathFloor((vsy * centerPosY) + (screenHeight / 2))

	font, loadedFontSize = WG.fonts.getFont()
	font2 = WG.fonts.getFont(2)
	elementCorner = WG.FlowUI.elementCorner

	RectRound = WG.FlowUI.Draw.RectRound
	UiElement = WG.FlowUI.Draw.Element
	UiScroller = WG.FlowUI.Draw.Scroller

	layoutText()
	if textList then
		gl.DeleteList(textList)
	end
	textList = gl.CreateList(DrawWindow)
	removeGuishader()
end

function DrawTextarea(x, y, width, height, scrollbar)
	local scrollbarOffsetTop = 0 -- note: won't add the offset to the bottom, only to top
	local scrollbarOffsetBottom = 0 -- note: won't add the offset to the top, only to bottom
	local scrollbarMargin = 10 * widgetScale
	local scrollbarWidth = 8 * widgetScale
	local scrollbarPosWidth = 4 * widgetScale

	local fontSizeTitle = 18 * widgetScale
	local fontSizeLine = 16 * widgetScale
	local lineSeparator = 2 * widgetScale

	local fontColorTitle = { 1, 1, 1, 1 }
	local fontColorLine = { 0.8, 0.77, 0.74, 1 }

	-- textarea scrollbar
	if scrollbar then
		if #textRows > maxLines then -- only show scroll above X lines
			local scrollbarTop = y - scrollbarOffsetTop - scrollbarMargin - (scrollbarWidth - scrollbarPosWidth)
			local scrollbarBottom = y
				- scrollbarOffsetBottom
				- height
				+ scrollbarMargin
				+ (scrollbarWidth - scrollbarPosWidth)

			UiScroller(
				mathFloor(x + width - scrollbarMargin - scrollbarWidth),
				mathFloor(scrollbarBottom - (scrollbarWidth - scrollbarPosWidth)),
				mathFloor(x + width - scrollbarMargin),
				mathFloor(scrollbarTop + (scrollbarWidth - scrollbarPosWidth)),
				#textRows * (lineSeparator + fontSizeTitle),
				(startLine - 1) * (lineSeparator + fontSizeTitle)
			)
		end
	end

	-- draw textarea
	font:Begin()
	for i = 1, maxLines do
		local row = textRows[startLine + i - 1]
		if not row then
			break
		end
		local rowY = y - (lineSeparator + fontSizeTitle) * i
		if row.title then
			font:SetTextColor(fontColorTitle)
			font:Print(row.text, x - (9 * widgetScale), rowY, fontSizeTitle, "n")
		else
			font:SetTextColor(fontColorLine)
			font:Print(row.text, x, rowY, fontSizeLine, "n")
		end
	end
	font:End()
end

function DrawWindow()
	-- background
	UiElement(
		screenX,
		screenY - screenHeight,
		screenX + screenWidth,
		screenY,
		0,
		1,
		1,
		1,
		1,
		1,
		1,
		1,
		WG.FlowUI.clampedOpacity
	)

	-- title background
	local title = BAR.I18N("ui.topbar.button.scavengers")
	local titleFontSize = 18 * widgetScale
	titleRect = {
		screenX,
		screenY,
		mathFloor(screenX + (font2:GetTextWidth(title) * titleFontSize) + (titleFontSize * 1.5)),
		mathFloor(screenY + (titleFontSize * 1.7)),
	}

	gl.Color(0, 0, 0, WG.FlowUI.clampedOpacity)
	RectRound(titleRect[1], titleRect[2], titleRect[3], titleRect[4], elementCorner, 1, 1, 0, 0)

	-- title
	font2:Begin()
	font2:SetTextColor(1, 1, 1, 1)
	font2:SetOutlineColor(0, 0, 0, 0.4)
	font2:Print(title, screenX + (titleFontSize * 0.75), screenY + (8 * widgetScale), titleFontSize, "on")
	font2:End()

	-- textarea
	DrawTextarea(
		screenX + mathFloor(28 * widgetScale),
		screenY - mathFloor(14 * widgetScale),
		screenWidth - mathFloor(28 * widgetScale),
		screenHeight - mathFloor(28 * widgetScale),
		1
	)
end

function widget:DrawScreen()
	-- draw the help
	if not textList then
		textList = gl.CreateList(DrawWindow)
	end

	if show or showOnceMore then
		gl.Texture(false) -- some other widget left it on

		-- draw the text panel
		glCallList(textList)

		if WG.guishader then
			if not backgroundGuishader then
				backgroundGuishader = glCreateList(function()
					-- background
					RectRound(
						screenX,
						screenY - screenHeight,
						screenX + screenWidth,
						screenY,
						elementCorner,
						0,
						1,
						1,
						1
					)
					-- title
					RectRound(titleRect[1], titleRect[2], titleRect[3], titleRect[4], elementCorner, 1, 1, 0, 0)
				end)
			end
			WG.guishader.InsertDlist(backgroundGuishader, "text", nil, "Scavenger Info")
		end
		showOnceMore = false

		local x, y, _ = Spring.GetMouseState()
		if
			math_isInRect(x, y, screenX, screenY - screenHeight, screenX + screenWidth, screenY)
			or math_isInRect(x, y, titleRect[1], titleRect[2], titleRect[3], titleRect[4])
		then
			Spring.SetMouseCursor("cursornormal")
		end
	else
		removeGuishader()
	end
end

function widget:KeyPress(key)
	if key == 27 then -- ESC
		show = false
	end
end

function widget:MouseWheel(up, value)
	if show then
		local addLines = value * -3 -- direction is retarded

		scrollTo(startLine + addLines)

		if textList then
			glDeleteList(textList)
		end

		textList = gl.CreateList(DrawWindow)
		return true
	else
		return false
	end
end

function widget:MousePress(x, y, button)
	return mouseEvent(x, y, button, false)
end

function widget:MouseRelease(x, y, button)
	return mouseEvent(x, y, button, true)
end

function mouseEvent(x, y, button, release)
	if Spring.IsGUIHidden() then
		return
	end

	if show then
		-- A press on a top bar button is the top bar's to handle: it closes the open windows
		-- and opens the one that was clicked. Closing (and consuming) here would swallow it.
		if WG.topbar and WG.topbar.buttonAt and WG.topbar.buttonAt(x, y) then
			return false
		end

		-- on window
		if math_isInRect(x, y, screenX, screenY - screenHeight, screenX + screenWidth, screenY) then
			return true
		elseif titleRect == nil or not math_isInRect(x, y, titleRect[1], titleRect[2], titleRect[3], titleRect[4]) then
			if release then
				showOnceMore = show -- show once more because the guishader lags behind, though this will not fully fix it
				show = false
			end
			return true
		end
	end
end

function widget:Initialize()
	if textFile then
		-- lets the handler hide the rest of the interface while the panel is open
		widgetHandler:RegisterModalWindow(function()
			return show == true
		end)

		WG.scavengerinfo = {}
		WG.scavengerinfo.toggle = function(state)
			if state ~= nil then
				show = state
			else
				show = not show
			end
		end
		WG.scavengerinfo.isvisible = function()
			return show
		end

		-- somehow there are a few characters added at the start that we need to remove
		--textFile = string.sub(textFile, 4)

		-- store text into array
		textLines = string.lines(textFile)
		widget:ViewResize()
	else
		Spring.Echo("Text: couldn't load the text file")
		widgetHandler:RemoveWidget()
	end
end

function widget:Shutdown()
	if textList then
		glDeleteList(textList)
		textList = nil
	end
	removeGuishader()
	WG.scavengerinfo = nil
end

function widget:GetConfigData(data)
	return { numGames = numGames }
end

function widget:SetConfigData(data)
	if data.numGames ~= nil then
		numGames = data.numGames + 1
	end
	if numGames > 1 then
		show = false
	end
end

function widget:LanguageChanged()
	widget:ViewResize()
end
