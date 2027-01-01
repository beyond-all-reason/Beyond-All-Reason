local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "AdvPlayersList Game Info",
		desc = "Displays current gametime, fps and gamespeed",
		author = "Floris",
		date = "april 2017",
		license = "GNU GPL, v2 or later",
		layer = -3,
		enabled = true,
		component = "gameinfo",
	}
end

-- Localized functions for performance
local mathFloor = math.floor

-- Localized Spring API for performance
local spGetGameFrame = Spring.GetGameFrame
local spGetViewGeometry = Spring.GetViewGeometry

local timeNotation = 24

local font

local widgetScale = 1
local glCreateList = gl.CreateList
local glDeleteList = gl.DeleteList

local drawlist = {}
local advplayerlistPos = {}
local widgetHeight = 22
local top, left, bottom, right = 0, 0, 0, 0
local blurArea = {} -- left, bottom, right, top and corner size the blur list was made with

local passedTime = 0
local positionCheckTime = 0
local POSITION_CHECK_INTERVAL = 0.05
local textWidthClock = 0
local gameframe = spGetGameFrame()
local gamespeed = 1.0
local gamespeedUpdateTime = 0
local gamespeedFrameStart = gameframe

local vsx, vsy = spGetViewGeometry()

local RectRound, UiElement, elementCorner

local function drawBackground()
	UiElement(left, bottom, right, top, 1, 0, 0, 1, 1, 1, 0, 1, nil, nil, nil, nil)
end

local function drawContent()
	local textsize = 11 * widgetScale * math.clamp(1 + ((1 - (vsy / 1200)) * 0.4), 1, 1.15)
	local textXPadding = 10 * widgetScale

	local fps = Spring.GetFPS()
	local titleColor = "\255\210\210\210"
	local valueColor = "\255\245\245\245"
	local minutes = mathFloor((gameframe / 30 / 60))
	local seconds = mathFloor((gameframe - ((minutes * 60) * 30)) / 30)
	if seconds == 0 then
		seconds = "00"
	elseif seconds < 10 then
		seconds = "0" .. seconds
	end
	local time = minutes .. ":" .. seconds

	font:Begin(true)
	font:SetOutlineColor(0.15, 0.15, 0.15, 0.8)
	font:Print(
		valueColor .. time,
		left + textXPadding,
		bottom + (0.48 * widgetHeight * widgetScale) - (textsize * 0.35),
		textsize,
		"no"
	)
	local extraSpacing = 0
	if minutes > 99 then
		extraSpacing = 1.34
	elseif minutes > 9 then
		extraSpacing = 0.7
	end
	local gamespeedStr = string.format("%.1f", gamespeed) .. "0"
	local text = titleColor .. " x" .. valueColor .. gamespeedStr .. titleColor .. "     fps " .. valueColor .. fps
	font:Print(
		text,
		left + textXPadding + (textsize * (2.8 + extraSpacing)),
		bottom + (0.48 * widgetHeight * widgetScale) - (textsize * 0.35),
		textsize,
		"no"
	)
	local textWidth = font:GetTextWidth(text) * textsize
	local usedTextWidth = 0
	if textWidth > usedTextWidth or textWidthClock + 30 < os.clock() then
		usedTextWidth = textWidth
		textWidthClock = os.clock()
	end
	local clock = ""
	if timeNotation == 24 then
		clock = os.date("%H:%M")
	else
		clock = os.date("%I:%M %p")
	end
	font:Print(
		valueColor .. clock,
		left + textXPadding + (textsize * (2.8 + extraSpacing)) + usedTextWidth + (textsize * 1.3),
		bottom + (0.48 * widgetHeight * widgetScale) - (textsize * 0.35),
		textsize,
		"no"
	)

	font:End()
end

local function refreshUiDrawing()
	-- background blur: its list made again only when the panel moved or changed size
	if WG.guishader then
		local b = blurArea
		local changed = not guishaderList
			or b[1] ~= left
			or b[2] ~= bottom
			or b[3] ~= right
			or b[4] ~= top
			or b[5] ~= elementCorner
		if changed then
			if guishaderList then
				glDeleteList(guishaderList)
			end
			b[1], b[2], b[3], b[4], b[5] = left, bottom, right, top, elementCorner
			guishaderList = glCreateList(function()
				RectRound(left, bottom, right, top, elementCorner, 1, 0, 0, 1)
			end)
		end
		-- forced when changed: the new list can get the id of the one deleted above
		WG.guishader.InsertDlist(guishaderList, "displayinfo", changed, "AdvPlayersList Game Info")
	end

	if right - left >= 1 and top - bottom >= 1 then
		if not uiBgTex then
			uiBgTex = gl.CreateTexture(mathFloor(right - left), mathFloor(top - bottom), {
				target = GL.TEXTURE_2D,
				format = GL.RGBA8,
				fbo = true,
			})
			gl.R2tHelper.RenderInRect(uiBgTex, left, bottom, right, top, drawBackground, true)
		end
		if not uiTex then
			uiTex = gl.CreateTexture(mathFloor(right - left), mathFloor(top - bottom), { --*(vsy<1400 and 2 or 1)
				target = GL.TEXTURE_2D,
				format = GL.RGBA8,
				fbo = true,
			})
		end
		gl.R2tHelper.RenderInRect(uiTex, left, bottom, right, top, drawContent, true)
	end
end

local function updatePosition(force)
	local prevPos = advplayerlistPos
	if WG.unittotals ~= nil then
		advplayerlistPos = WG.unittotals.GetPosition()
	elseif WG.music ~= nil then
		advplayerlistPos = WG.music.GetPosition()
	elseif WG.advplayerlist_api then
		advplayerlistPos = WG.advplayerlist_api.GetPosition()
	else
		local scale = (vsy / 880) * (1 + (Spring.GetConfigFloat("ui_scale", 1) - 1) / 1.25)
		advplayerlistPos = { 0, vsx - (220 * scale), 0, vsx, scale }
	end
	if advplayerlistPos[5] ~= nil then
		left = advplayerlistPos[2]
		bottom = advplayerlistPos[1]
		right = advplayerlistPos[4]
		top = math.ceil(advplayerlistPos[1] + (widgetHeight * advplayerlistPos[5]))
		widgetScale = advplayerlistPos[5]
		if
			(
				prevPos[1] == nil
				or prevPos[1] ~= advplayerlistPos[1]
				or prevPos[2] ~= advplayerlistPos[2]
				or prevPos[5] ~= advplayerlistPos[5]
			) or force
		then
			widget:ViewResize()
		end
	end
end

function widget:Initialize()
	widget:ViewResize()
	updatePosition()
	WG.displayinfo = {}
	---Where the game info panel sits, so a neighbour can stack against it.
	---@return DockedPanelPosition position
	WG.displayinfo.GetPosition = function()
		return { top, left, bottom, right, widgetScale }
	end
	Spring.SendCommands("fps 0")
	Spring.SendCommands("clock 0")
	Spring.SendCommands("speed 0")
end

function widget:Shutdown()
	if WG.guishader then
		WG.guishader.RemoveDlist("displayinfo")
	end
	for i = 1, #drawlist do
		glDeleteList(drawlist[i])
	end
	if guishaderList then
		glDeleteList(guishaderList)
	end
	if uiBgTex then
		gl.DeleteTexture(uiBgTex)
		uiBgTex = nil
	end
	if uiTex then
		gl.DeleteTexture(uiTex)
		uiTex = nil
	end
	WG.displayinfo = nil
end

function widget:Update(dt)
	passedTime = passedTime + dt
	positionCheckTime = positionCheckTime + dt

	-- Throttle position checks to ~4x per second instead of every frame
	if positionCheckTime >= POSITION_CHECK_INTERVAL then
		positionCheckTime = 0
		updatePosition()
	end

	-- Calculate actual gamespeed over a longer interval for stability
	local currentGameframe = spGetGameFrame()
	gamespeedUpdateTime = gamespeedUpdateTime + dt

	-- Update gamespeed calculation every 0.2 seconds for smoother results
	if gamespeedUpdateTime >= 0.2 then
		local frameDelta = currentGameframe - gamespeedFrameStart
		if gamespeedUpdateTime > 0 then
			gamespeed = frameDelta / (gamespeedUpdateTime * 30)
		end
		gamespeedFrameStart = currentGameframe
		gamespeedUpdateTime = 0
	end

	if passedTime > 1 then
		gameframe = currentGameframe
		updateDrawing = true
		passedTime = passedTime - 1
	end
end

function widget:ViewResize(newX, newY)
	vsx, vsy = spGetViewGeometry()

	font = WG.fonts.getFont()

	elementCorner = WG.FlowUI.elementCorner
	RectRound = WG.FlowUI.Draw.RectRound
	UiElement = WG.FlowUI.Draw.Element

	updateDrawing = true
	if uiBgTex then
		gl.DeleteTexture(uiBgTex)
		uiBgTex = nil
	end
	if uiTex then
		gl.DeleteTexture(uiTex)
		uiTex = nil
	end
end

function widget:DrawScreen()
	if updateDrawing then
		updateDrawing = false
		refreshUiDrawing()
	end

	if uiBgTex then
		gl.R2tHelper.BlendTexRect(uiBgTex, left, bottom, right, top, true)
	end
	if uiTex then
		gl.R2tHelper.BlendTexRect(uiTex, left, bottom, right, top, true)
	end
end
