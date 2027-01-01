--http://springrts.com/phpbb/viewtopic.php?f=23&t=30560
local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Replay buttons",
		desc = "Control replay speed, pause and restart playback",
		author = "knorke",
		version = "1",
		date = "June 2013",
		license = "click button magic",
		layer = -95001, -- handle Escape before the top bar opens the quit dialog
		enabled = true,
	}
end

-- Localized functions for performance
local mathFloor = math.floor

-- Localized Spring API for performance
local spGetGameFrame = Spring.GetGameFrame
local getReplayPath = Spring.GetReplayFilePath ---@type (fun(): string?)?
local restartKey = "BARReplayRestartPath"
local replayPath ---@type string?
local skipPregame = false
local spGetGameState = Spring.GetGameState
local spGetMouseState = Spring.GetMouseState
local spGetViewGeometry = Spring.GetViewGeometry

local vsx, vsy = spGetViewGeometry()

local ui_opacity = Spring.GetConfigFloat("ui_opacity", 0.7)
local ui_scale = Spring.GetConfigFloat("ui_scale", 1)

local buttonWidth = 0.037
local buttonHeight = 0.033
local bWidth = buttonWidth * ui_scale
local bHeight = buttonHeight * ui_scale

local buttons = {}
local speeds = { 0.5, 1, 2, 3, 4, 6, 8, 10, 15, 20 }
local wPos = { x = 0.00, y = 0.145 }
local pauseIndex = #speeds + 1
local confirming = false
local isPaused = false
local isActive = false
local prevIsActive = false
local sceduleUpdate = true
local widgetScale = math.max(0.85, vsy / 1080)

local glBlending = gl.Blending
local GL_SRC_ALPHA = GL.SRC_ALPHA
local GL_ONE_MINUS_SRC_ALPHA = GL.ONE_MINUS_SRC_ALPHA
local GL_ONE = GL.ONE

---@type function, function, number
local RectRound, UiButton, elementCorner

---@type LuaFont, integer?, integer?, number
local font, backgroundGuishader, buttonsList, bgpadding

local function add_button(x, y, text, name)
	local new_button = {}
	new_button.x = x
	new_button.y = y
	new_button.text = text
	new_button.name = name
	table.insert(buttons, new_button)
end

local function point_in_rect(x1, y1, x2, y2, px, py)
	if px > x1 and px < x2 and py > y1 and py < y2 then
		return true
	end
	return false
end

local function clicked_button(b, mx, my)
	local mousex = mx / vsx
	local mousey = my / vsy
	for i = 1, #b, 1 do
		if point_in_rect(b[i].x, b[i].y, b[i].x + bWidth, b[i].y + bHeight, mousex, mousey) then
			return b[i].name, i
		end
	end

	return "NOBUTTONCLICKED"
end

local function setReplaySpeed(speed)
	Spring.SendCommands("setspeed " .. speed)
end

local function printLabel(button)
	local centered = button.name == "restart"
	local x = button.x + (centered and bWidth / 2 or 0)
	font:Print(
		button.text,
		mathFloor(x * vsx + 0.5),
		mathFloor((button.y + bHeight / 2) * vsy + 0.5),
		mathFloor(0.0115 * vsx + 0.5),
		centered and "cvo" or "vo"
	)
end

local function draw_buttons(b)
	font:Begin()
	font:SetTextColor(1, 1, 1, 1)
	font:SetOutlineColor(0, 0, 0, 0.7)
	for i = 1, #b do
		UiButton(
			mathFloor((b[i].x * vsx) + 0.5),
			mathFloor((b[i].y * vsy) + 0.5),
			mathFloor(((b[i].x + bWidth) * vsx) + 0.5),
			mathFloor(((b[i].y + bHeight) * vsy) + 0.5),
			0,
			1,
			1,
			0,
			1,
			1,
			1,
			1,
			nil,
			{ 0, 0, 0, ui_opacity },
			{ 0.2, 0.2, 0.2, ui_opacity },
			bgpadding * 0.5
		)
		printLabel(b[i])
	end
	font:End()
end

local function playPauseLabel()
	if spGetGameFrame() <= 0 then
		return "  skip"
	end
	return isPaused and "  >>" or "  ||"
end

-- Keep pause anchored between the speeds and the optional restart button.
local function layoutButtons()
	for i = 1, #buttons do
		local row = i < pauseIndex and i or pauseIndex - i
		buttons[i].y = wPos.y + row * bHeight
	end
end

local function showPlaybackControls()
	buttons[pauseIndex].text = playPauseLabel()
	if replayPath and #buttons == pauseIndex then
		add_button(wPos.x, wPos.y, "<<", "restart")
	end
	layoutButtons()
	sceduleUpdate = true
end

local function dialogGeometry()
	local scale = math.min(widgetScale * ui_scale, vsx / 420, vsy / 160)
	return vsx / 2, vsy / 2, scale
end

local function drawConfirmation()
	local x, y, scale = dialogGeometry()
	local mx, my = spGetMouseState()
	gl.Color(0, 0, 0, 0.4)
	gl.Rect(0, 0, vsx, vsy)
	gl.Color(1, 1, 1, 1)
	gl.PushMatrix()
	gl.Translate(x, y, 0)
	gl.Scale(scale, scale, 1)
	WG.FlowUI.Draw.Element(-200, -64, 200, 64, 1, 1, 1, 1, 1, 1, 1, 1, 0.96)
	local function choice(left, label, green)
		local hover = point_in_rect(left, -48, left + 176, -6, (mx - x) / scale, (my - y) / scale)
		local shade = hover and 0.35 or 0.19
		local fill = { shade, shade + green, shade, 0.95 }
		UiButton(left, -48, left + 176, -6, 1, 1, 1, 1, 1, 1, 1, 1, nil, fill, fill)
		font:Print(label, left + 88, -27, math.min(18, 156 / font:GetTextWidth(label)), "cvo")
	end
	font:Begin()
	font:SetTextColor(1, 1, 1, 1)
	local question = BAR.I18N("ui.replayButtons.restartQuestion")
	font:Print(question, 0, 29, math.min(20, 368 / font:GetTextWidth(question)), "cvo")
	choice(-184, BAR.I18N("ui.replayButtons.cancel"), 0)
	choice(8, BAR.I18N("ui.replayButtons.restart"), 0.18)
	font:End()
	gl.PopMatrix()
end

local function closeConfirmation()
	confirming = false
	widgetHandler:DeregisterModalWindow()
end

local function restartReplay()
	if not replayPath then
		return
	end
	-- The config overlay survives a reload without writing to disk.
	Spring.SetConfigString(restartKey, replayPath, true)
	local player = Spring.GetConfigString("name", "UnnamedPlayer"):gsub("[;{}%c]", "_")
	Spring.Reload("[GAME]{IsHost=1;MyPlayerName=" .. player .. ";DemoFile=" .. replayPath .. ";}")
end

function widget:ViewResize()
	vsx, vsy = spGetViewGeometry()
	widgetScale = math.max(0.85, vsy / 1080)
	sceduleUpdate = true
	ui_scale = Spring.GetConfigFloat("ui_scale", 1)
	ui_opacity = Spring.GetConfigFloat("ui_opacity", 0.7)

	bHeight = buttonHeight * ui_scale
	bWidth = buttonWidth * ui_scale
	wPos.y = 0.145 * math.max(1, ui_scale) -- above the unit info panel, whose height scales too
	layoutButtons()

	bgpadding = WG.FlowUI.elementPadding
	elementCorner = WG.FlowUI.elementCorner

	RectRound = WG.FlowUI.Draw.RectRound
	UiButton = WG.FlowUI.Draw.Button

	font = WG.fonts.getFont(2, 1.6)
end

function widget:Initialize()
	self:ViewResize(vsx, vsy)
	if not Spring.IsReplay() then
		widgetHandler:RemoveWidget()
		return
	end

	for i = 1, #speeds do
		add_button(wPos.x, wPos.y, "  " .. speeds[i] .. "x", speeds[i])
	end
	-- The demo reader can close at EOF. Keep the path while it is available.
	local path = getReplayPath and getReplayPath()
	if path and path ~= "" and not path:find("[;{}%c]") then
		replayPath = path
		local pending = Spring.GetConfigString(restartKey, "")
		skipPregame = pending == path
		if pending ~= "" then
			Spring.SetConfigString(restartKey, "", true)
		end
	end
	isPaused = select(3, spGetGameState())
	add_button(wPos.x, wPos.y, playPauseLabel(), "playpauseskip")
	if spGetGameFrame() > 0 then
		showPlaybackControls()
	else
		layoutButtons()
	end
end

function widget:Shutdown()
	if WG.guishader then
		WG.guishader.DeleteDlist("replaybuttons")
	end
	if buttonsList then
		gl.DeleteList(buttonsList)
	end
end

function widget:DrawScreen()
	glBlending(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA)
	if confirming then
		drawConfirmation()
		return
	end
	if not isActive then
		if WG.guishader and prevIsActive ~= isActive then
			WG.guishader.RemoveDlist("replaybuttons")
		end
		return
	end

	local rebuilt = sceduleUpdate
	if rebuilt then
		sceduleUpdate = false
		if buttonsList then
			gl.DeleteList(buttonsList)
		end
		buttonsList = gl.CreateList(draw_buttons, buttons)

		local bottom = buttons[#buttons].y
		if backgroundGuishader then
			gl.DeleteList(backgroundGuishader)
		end
		backgroundGuishader = gl.CreateList(function()
			RectRound(
				mathFloor((wPos.x * vsx) + 0.5),
				mathFloor((bottom * vsy) + 0.5),
				mathFloor(((wPos.x + bWidth) * vsx) + 0.5),
				mathFloor(((bottom + #buttons * bHeight) * vsy) + 0.5),
				elementCorner,
				0,
				1,
				1,
				0
			)
		end)
		if WG.guishader then
			-- forced: the new list can get the id of the one deleted above
			WG.guishader.InsertDlist(backgroundGuishader, "replaybuttons", true)
		end
	end

	if WG.guishader and isActive and (prevIsActive ~= isActive or rebuilt) then
		WG.guishader.InsertDlist(backgroundGuishader, "replaybuttons")
	end

	if buttonsList then
		gl.CallList(buttonsList)
	end
	local mousex, mousey, buttonstate = spGetMouseState()
	local b = buttons
	local topbutton = #speeds
	font:Begin()
	font:SetTextColor(1, 1, 1, 1)
	font:SetOutlineColor(0, 0, 0, 0.7)
	if
		point_in_rect(
			b[#buttons].x,
			b[#buttons].y,
			b[topbutton].x + bWidth,
			b[topbutton].y + bHeight,
			mousex / vsx,
			mousey / vsy
		)
	then
		for i = 1, #b do
			if point_in_rect(b[i].x, b[i].y, b[i].x + bWidth, b[i].y + bHeight, mousex / vsx, mousey / vsy) then
				glBlending(GL_SRC_ALPHA, GL_ONE)
				RectRound(
					mathFloor((b[i].x * vsx) + 0.5),
					mathFloor((b[i].y * vsy) + 0.5),
					mathFloor(((b[i].x + bWidth) * vsx) + 0.5),
					mathFloor(((b[i].y + bHeight) * vsy) + 0.5),
					bgpadding * 0.5,
					0,
					1,
					1,
					0,
					{ 0.3, 0.3, 0.3, buttonstate and 0.25 or 0.15 },
					{ 1, 1, 1, buttonstate and 0.25 or 0.15 }
				)
				glBlending(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA)

				printLabel(b[i])
				break
			end
		end
	end
	font:End()
end

function widget:KeyPress(key)
	if confirming and key == 27 then
		closeConfirmation()
		return true
	end
	return false
end

function widget:MousePress(x, y, button)
	if Spring.IsGUIHidden() then
		return
	end
	if confirming then
		local cx, cy, scale = dialogGeometry()
		local dx, dy = (x - cx) / scale, (y - cy) / scale
		if button == 1 and point_in_rect(8, -48, 184, -6, dx, dy) then
			closeConfirmation()
			restartReplay()
		elseif
			button ~= 1
			or point_in_rect(-184, -48, -8, -6, dx, dy)
			or not point_in_rect(-200, -64, 200, 64, dx, dy)
		then
			closeConfirmation()
		end
		return true
	end
	if not isActive or button ~= 1 then
		return false
	end

	local cb, i = clicked_button(buttons, x, y)
	if cb == "restart" then
		confirming = true
		widgetHandler:RegisterModalWindow(function()
			return confirming
		end)
		return true
	elseif cb == "playpauseskip" then
		if spGetGameFrame() > 1 then
			-- a replay's server toggles on every pause command, whatever its argument; Update keeps the label
			Spring.SendCommands("pause")
		else
			Spring.SendCommands("skip 1")
			buttons[i].text = "  ||"
		end
		sceduleUpdate = true
		return true
	elseif cb ~= "NOBUTTONCLICKED" then
		setReplaySpeed(speeds[i])
		sceduleUpdate = true
		return true
	end
	return false
end

-- the build menu and the order menu share the left screen edge unless set to the bottom
local function isCovered()
	local buildmenu, ordermenu = WG.buildmenu, WG.ordermenu
	if buildmenu and buildmenu.getIsShowing() and not buildmenu.getBottomPosition() then
		-- an always shown menu is empty without a selection: hiding for it would remove the buttons for good
		if not buildmenu.getAlwaysShow() or Spring.GetSelectedUnitsCount() > 0 then
			return true
		end
	end
	if ordermenu and ordermenu.getIsShowing() then
		local left, top, _, height = ordermenu.getPosition()
		return left < wPos.x + bWidth and top > wPos.y and top - height < wPos.y + (#speeds + 1) * bHeight
	end
	return false
end

function widget:Update(dt)
	if skipPregame then
		skipPregame = false
		Spring.SendCommands("skip f1")
	end
	prevIsActive = isActive
	isActive = not isCovered()

	-- polled: a replay's pause is never broadcast, so GamePaused does not fire
	local _, _, paused = spGetGameState()
	if paused ~= isPaused then
		isPaused = paused
		buttons[pauseIndex].text = playPauseLabel()
		sceduleUpdate = true
	end
end

function widget:GameStart()
	showPlaybackControls()
end
