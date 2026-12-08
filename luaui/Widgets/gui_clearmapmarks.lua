local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Clearmapmarks button",
		desc = "clears mapmarks, located next to advplayerlist",
		author = "Floris",
		date = "24 july 2016",
		license = "GNU GPL, v2 or later",
		layer = -5, -- set to -5 to draw mascotte on top of advplayerlist
		enabled = true,
	}
end

-- Localized Spring API for performance
local spEcho = Spring.Echo
local HudLayout = require("luaui/Include/hud_layout")

local iconTexture = ":n:LuaUI/Images/mapmarksfx/eraser.dds"
local iconSize = 18

local glTranslate = gl.Translate
local glPushMatrix = gl.PushMatrix
local glPopMatrix = gl.PopMatrix
local glCreateList = gl.CreateList
local glDeleteList = gl.DeleteList
local glCallList = gl.CallList

local advplayerlistPos = {}
local drawlist = {}
local xPos = 0
local yPos = 0

local usedImgSize = iconSize
local continuouslyClean = false
local math_isInRect = math.isInRect

local function RectQuad(px, py, sx, sy)
	local o = 0.008 -- texture offset, because else grey line might show at the edges
	gl.TexCoord(o, 1 - o)
	gl.Vertex(px, py, 0)
	gl.TexCoord(1 - o, 1 - o)
	gl.Vertex(sx, py, 0)
	gl.TexCoord(1 - o, o)
	gl.Vertex(sx, sy, 0)
	gl.TexCoord(o, o)
	gl.Vertex(px, sy, 0)
end

local function DrawRect(px, py, sx, sy)
	gl.BeginEnd(GL.QUADS, RectQuad, px, py, sx, sy)
end

local function createList(size)
	if drawlist[1] ~= nil then
		glDeleteList(drawlist[1])
	end
	drawlist[1] = glCreateList(function()
		gl.Texture(iconTexture)
		DrawRect(-usedImgSize, 0, 0, usedImgSize)
		gl.Texture(false)
	end)
	if WG.tooltip ~= nil then
		WG.tooltip.AddTooltip(
			"clearmapmarks",
			{ xPos - usedImgSize, yPos, xPos, yPos + usedImgSize },
			BAR.I18N("ui.clearMapmarks.tooltipctrl"),
			nil,
			BAR.I18N("ui.clearMapmarks.tooltip")
		)
	end
end

local function updatePosition(force)
	if WG.advplayerlist_api ~= nil then
		local vsx, _ = Spring.GetViewGeometry()
		local margin = WG.FlowUI.elementPadding
		local prevXPos, prevYPos, prevImgSize = xPos, yPos, usedImgSize
		xPos = vsx - margin
		local prevPos = advplayerlistPos
		local playerListVisible = not HudLayout.isAlternative()
			or not WG.advplayerlist_api.GetIsVisible
			or WG.advplayerlist_api.GetIsVisible()
		local fallbackPosition
		if not playerListVisible and WG.music and WG.music.GetPosition then
			fallbackPosition = WG.music.GetPosition()
		end
		advplayerlistPos = fallbackPosition or WG.advplayerlist_api.GetPosition() -- {top,left,bottom,right,widgetScale}
		usedImgSize = math.floor(iconSize * advplayerlistPos[5])
		local anchorBottom = advplayerlistPos[3]
		if anchorBottom < 0 then
			anchorBottom = 0
		end
		if HudLayout.isAlternative() then
			local controls = WG.playertv and WG.playertv.isActive() and WG.playertv.GetPosition()
			if controls then
				anchorBottom = controls[3]
			end
			yPos = math.floor(anchorBottom - usedImgSize - margin)
		else
			yPos = anchorBottom + margin
		end
		if
			(
				prevPos[1] == nil
				or prevPos[1] ~= advplayerlistPos[1]
				or prevPos[2] ~= advplayerlistPos[2]
				or prevPos[3] ~= advplayerlistPos[3]
				or prevPos[4] ~= advplayerlistPos[4]
				or prevPos[5] ~= advplayerlistPos[5]
				or prevXPos ~= xPos
				or prevYPos ~= yPos
				or prevImgSize ~= usedImgSize
			) or force
		then
			createList(usedImgSize)
		end
	end
end

function widget:Initialize()
	WG.clearmapmarks = {}
	WG.clearmapmarks.continuous = continuouslyClean
	updatePosition(true)
end

function widget:Shutdown()
	if drawlist[1] ~= nil then
		glDeleteList(drawlist[1])
	end
	WG.clearmapmarks = nil
end

local sec = 0
function widget:Update(dt)
	sec = sec + dt
	if sec > 0.5 then
		sec = 0
		updatePosition()
	end
end

function widget:MapDrawCmd(playerID, cmdType, startx, starty, startz, a, b, c)
	if continuouslyClean then
		return true
	end
end

function widget:DrawScreen()
	if drawlist[1] ~= nil then
		local mx, my = Spring.GetMouseState()
		glPushMatrix()
		glTranslate(xPos, yPos, 0)
		if math_isInRect(mx, my, xPos - usedImgSize, yPos, xPos, yPos + usedImgSize) then
			--Spring.SetMouseCursor('cursornormal')
			gl.Color(1, 1, 1, 1)
		else
			gl.Color(0.88, 0.88, 0.88, 0.9)
		end
		glCallList(drawlist[1])
		glPopMatrix()
	end
end

function widget:MousePress(mx, my, mb)
	if mb == 1 and math_isInRect(mx, my, xPos - usedImgSize, yPos, xPos, yPos + usedImgSize) then
		return true
	end
end

function widget:MouseRelease(mx, my, mb)
	if mb == 1 and math_isInRect(mx, my, xPos - usedImgSize, yPos, xPos, yPos + usedImgSize) then
		Spring.SendCommands({ "clearmapmarks" })
		updatePosition(true)
		if Script.LuaUI("ClearMapMarks") then
			Script.LuaUI.ClearMapMarks()
		end
		local _, ctrl, _, _ = Spring.GetModKeyState()
		if ctrl then
			continuouslyClean = not continuouslyClean
			WG.clearmapmarks.continuous = continuouslyClean
			if continuouslyClean then
				spEcho("clearmapmarks: continuously cleaning all mapmarks enabled (for current game)")
			else
				spEcho("clearmapmarks: continuously cleaning all mapmarks disabled")
			end
		end
	end
end

function widget:LanguageChanged()
	updatePosition(true)
end
