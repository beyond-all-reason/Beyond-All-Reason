local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Minimap",
		desc = "",
		author = "Floris",
		date = "April 2020",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
		component = "minimap",
	}
end

-- Localized functions for performance
local mathFloor = math.floor
local mathMin = math.min

-- Localized Spring API for performance
local spGetViewGeometry = Spring.GetViewGeometry

local minimapToWorld = require("luaui/Include/minimap_utils").minimapToWorld
local getCurrentMiniMapRotationOption = require("luaui/Include/minimap_utils").getCurrentMiniMapRotationOption
local ROTATION = require("luaui/Include/minimap_utils").ROTATION

local maxWidthFraction = 0.25
local maxAllowedWidth = maxWidthFraction
local maxAllowedHeight = Spring.GetConfigFloat("MinimapMaxHeight", 0.32)
local leftClickMove = Spring.GetConfigInt("MinimapLeftClickMove", 1) == 1

local vsx, vsy, _, vpy = spGetViewGeometry()

local minimized = false
local maximized = false

local maxHeight = maxAllowedHeight
local ratio = Game.mapX / Game.mapY
local maxWidth = mathMin(maxHeight * ratio, maxAllowedWidth * (vsx / vsy))
local usedWidth = mathFloor(maxWidth * vsy)
local usedHeight = mathFloor(maxHeight * vsy)
---@type ScreenRect
local backgroundRect = { 0, 0, 0, 0 }

local delayedSetup = false
local sec = 0
local sec2 = 0
local lastRot = -1 --TODO: switch this to use MiniMapRotationChanged Callin when it is added to Engine

local spGetCameraState = Spring.GetCameraState
local spGetActiveCommand = Spring.GetActiveCommand
local math_isInRect = math.isInRect

local wasOverview = false
local leftclicked = false

local RectRound, UiElement, elementCorner, elementPadding, elementMargin
local dlistGuishader, dlistMinimap, oldMinimapGeometry

-- another widget's frame around the minimap (WG.minimap.setExternalFrame): it places the map and
-- draws the background and blur; outerHeight is how far down from the screen's top the frame reaches
---@type { l: number, b: number, r: number, t: number, outerHeight: number }?
local externalFrame = nil

local dualscreenMode = ((Spring.GetConfigInt("DualScreenMode", 0) or 0) == 1)

-- Icon density scaling: reduce icon size when many units are on the map
local iconDensityMaxUnits = 18000
local iconDensityMinScale = 0.5
local baseMinimapIconScale = Spring.GetConfigFloat("MinimapIconScale", 3.5)
local lastAppliedIconScale = nil

local function checkGuishader(force)
	dlistGuishader = WG.FlowUI.guishaderCheckDlist(dlistGuishader, "minimap", function()
		RectRound(backgroundRect[1], backgroundRect[2], backgroundRect[3], backgroundRect[4], elementCorner)
	end, force, "Minimap")
end

-- Hidden as an interface component (widgetHandler:HideComponents) the engine's minimap would still take
-- clicks, the wheel and commands where it was, so it is minimized for that long.
local hiddenByHandler = false

local function restoreFromHidden()
	hiddenByHandler = false
	-- (in the overview camera it stays minimized: DrawScreen brings it back on leaving)
	if Spring.GetConfigInt("MinimapMinimize", 0) == 0 and spGetCameraState().name ~= "ov" then
		Spring.SendCommands("minimap minimize 0")
		minimized = false
	end
end

local function followHidden()
	if not widgetHandler:IsComponentHidden("minimap") then
		if hiddenByHandler then
			restoreFromHidden()
		end
		return
	end
	hiddenByHandler = true
	-- (again whenever something else brings it back: a camera anchor, leaving the overview camera)
	local _, _, _, _, isMinimized = Spring.GetMiniMapGeometry()
	if not isMinimized then
		Spring.SendCommands("minimap minimize 1")
	end
end

local function clear()
	dlistMinimap = gl.DeleteList(dlistMinimap)
	if uiBgTex then
		gl.DeleteTexture(uiBgTex)
		uiBgTex = nil
	end
	WG.FlowUI.guishaderDeleteDlist("minimap")
	dlistGuishader = nil
end

function widget:ViewResize()
	local newDualscreenMode = ((Spring.GetConfigInt("DualScreenMode", 0) or 0) == 1)
	if dualscreenMode ~= newDualscreenMode then
		dualscreenMode = newDualscreenMode
		if dualscreenMode then
			clear()
		else
			widget:Initialize()
		end
		return
	end

	vsx, vsy, _, vpy = spGetViewGeometry()

	elementPadding = WG.FlowUI.elementPadding
	elementCorner = WG.FlowUI.elementCorner
	RectRound = WG.FlowUI.Draw.RectRound
	UiElement = WG.FlowUI.Draw.Element
	elementMargin = WG.FlowUI.elementMargin

	if WG.topbar ~= nil then
		local topbarArea = WG.topbar.GetPosition()
		maxAllowedWidth = mathMin(maxWidthFraction, (topbarArea[1] - (elementMargin * 6)) / vsx)
	end

	maxWidth = mathMin(maxAllowedHeight * ratio, maxAllowedWidth * (vsx / vsy))
	if maxWidth >= maxAllowedWidth * (vsx / vsy) then
		maxHeight = maxWidth / ratio
	else
		maxHeight = maxAllowedHeight
	end

	usedWidth = mathFloor(maxWidth * vsy)
	usedHeight = mathFloor(maxHeight * vsy)

	backgroundRect = { 0, vsy - usedHeight - elementPadding, usedWidth + elementPadding, vsy }
	if externalFrame then
		local f = externalFrame
		usedWidth, usedHeight = mathFloor(f.r - f.l), mathFloor(f.t - f.b)
		backgroundRect = { f.l, f.b, f.r, f.t }
		WG.FlowUI.guishaderDeleteDlist("minimap")
		dlistGuishader = nil
	end

	if not dualscreenMode then
		Spring.SendCommands(
			string.format(
				"minimap geometry %i %i %i %i",
				backgroundRect[1],
				vsy - backgroundRect[4],
				usedWidth,
				usedHeight
			)
		)
		if not externalFrame then
			checkGuishader(true)
		end
	end
	dlistMinimap = gl.DeleteList(dlistMinimap)
	if uiBgTex then
		gl.DeleteTexture(uiBgTex)
		uiBgTex = nil
	end
end

function widget:Initialize()
	oldMinimapGeometry = Spring.GetMiniMapGeometry()
	gl.SlaveMiniMap(true)

	widget:ViewResize()

	if Spring.GetConfigInt("MinimapMinimize", 0) == 1 then
		Spring.SendCommands("minimap minimize 1")
	end
	_, _, _, _, minimized, maximized = Spring.GetMiniMapGeometry()

	WG.minimap = {}
	WG.minimap.getHeight = function()
		if externalFrame then
			return externalFrame.outerHeight
		end
		return usedHeight + elementPadding
	end
	-- l, b, r, t: the map's screen rect; outerHeight: the frame's reach down from the screen's top
	-- (what getHeight reports). No arguments: back to its own place and background. resizing (the
	-- frame's size being dragged) changes nothing here: the engine minimap follows at once.
	WG.minimap.setExternalFrame = function(l, b, r, t, outerHeight, resizing)
		if l then
			externalFrame = { l = l, b = b, r = r, t = t, outerHeight = outerHeight or (vsy - b) }
		elseif not externalFrame then
			return
		else
			externalFrame = nil
		end
		widget:ViewResize(vsx, vsy)
	end
	WG.minimap.getMaxHeight = function()
		return mathFloor(maxAllowedHeight * vsy), maxAllowedHeight
	end
	WG.minimap.setMaxHeight = function(value)
		Spring.SetConfigFloat("MinimapMaxHeight", value)
		maxAllowedHeight = value
		widget:ViewResize()
	end
	WG.minimap.getLeftClickMove = function()
		return leftClickMove
	end
	WG.minimap.setLeftClickMove = function(value)
		leftClickMove = value
		Spring.SetConfigInt("MinimapLeftClickMove", value and 1 or 0)
	end
	WG.minimap.setBaseIconScale = function(value)
		baseMinimapIconScale = value
	end
end

function widget:GameStart()
	widget:ViewResize()
end

function widget:Shutdown()
	if hiddenByHandler then
		restoreFromHidden()
	end
	clear()
	gl.SlaveMiniMap(false)

	-- Restore original icon scale
	Spring.SendCommands("minimap unitsize " .. baseMinimapIconScale)
	Spring.SetConfigFloat("MinimapIconScale", baseMinimapIconScale)

	if not dualscreenMode then
		Spring.SendCommands("minimap geometry " .. oldMinimapGeometry)
	end
end

-- the minimap settings set elsewhere (the options)
function widget:SettingChanged(key)
	if key == "MinimapMaxHeight" then
		local cfgMaxHeight = Spring.GetConfigFloat("MinimapMaxHeight", 0.32)
		if cfgMaxHeight ~= maxAllowedHeight then
			maxAllowedHeight = cfgMaxHeight
			widget:ViewResize()
		end
	elseif key == "MinimapLeftClickMove" then
		leftClickMove = Spring.GetConfigInt("MinimapLeftClickMove", 1) == 1
	end
end

function widget:Update(dt)
	if not dualscreenMode then
		followHidden()
	end

	local currRot = getCurrentMiniMapRotationOption()
	if lastRot ~= currRot then
		if currRot == ROTATION.DEG_90 or currRot == ROTATION.DEG_270 then
			ratio = Game.mapY / Game.mapX
		else
			ratio = Game.mapX / Game.mapY
		end
		lastRot = currRot
		widget:ViewResize()
		return
	end
	if not delayedSetup then
		sec = sec + dt
		if sec > 2 then
			delayedSetup = true
			widget:ViewResize()
		end
	end

	sec2 = sec2 + dt
	if sec2 <= 0.25 then
		return
	end
	sec2 = 0

	if dualscreenMode then
		return
	end

	_, _, _, _, minimized, maximized = Spring.GetMiniMapGeometry()
	if minimized or maximized then
		return
	end

	Spring.SendCommands(
		string.format("minimap geometry %i %i %i %i", backgroundRect[1], vsy - backgroundRect[4], usedWidth, usedHeight)
	)
	if not externalFrame then
		checkGuishader()
	end

	-- Icon density scaling: reduce icon size when many units are on the map
	local allUnits = Spring.GetAllUnits()
	local totalUnits = allUnits and #allUnits or 0
	local unitFraction = math.min(totalUnits / iconDensityMaxUnits, 1.0)
	local densityScale = 1.0 - (1.0 - iconDensityMinScale) * unitFraction
	-- Resolution boost: icons look relatively small on high-res screens
	local resBoost = 1.0 + 0.18 * math.min(math.max((vsy - 1080) / (2880 - 1080), 0), 1)
	local scaledIconSize = baseMinimapIconScale * densityScale * resBoost
	if scaledIconSize ~= lastAppliedIconScale then
		Spring.SendCommands("minimap unitsize " .. scaledIconSize)
		lastAppliedIconScale = scaledIconSize
	end
end

local function drawBackground()
	UiElement(
		backgroundRect[1],
		backgroundRect[2],
		backgroundRect[3],
		backgroundRect[4],
		0,
		0,
		1,
		0,
		nil,
		nil,
		nil,
		nil,
		nil,
		nil,
		nil,
		nil
	)
end

local st = spGetCameraState()
local stframe = 0
function widget:DrawScreen()
	if dualscreenMode and not minimized then
		gl.DrawMiniMap()
		return
	end

	if minimized or maximized then
		clear()
	else
		local x, y = Spring.GetMouseState()
		if
			math_isInRect(
				x,
				y,
				backgroundRect[1],
				backgroundRect[2] - elementPadding,
				backgroundRect[3] + elementPadding,
				backgroundRect[4]
			)
		then
			if
				not math_isInRect(
					x,
					y,
					backgroundRect[1],
					backgroundRect[2] + 1,
					backgroundRect[3] - 1,
					backgroundRect[4]
				)
			then
				Spring.SetMouseCursor("cursornormal")
			end
		end
	end

	stframe = stframe + 1
	if stframe % 10 == 0 then
		st = spGetCameraState()
	end
	if st.name == "ov" then
		-- overview camera
		if dlistGuishader and WG.guishader then
			WG.guishader.RemoveDlist("minimap")
			dlistGuishader = gl.DeleteList(dlistGuishader)
		end
		wasOverview = true
	elseif not (minimized or maximized) or (wasOverview and Spring.GetConfigInt("MinimapMinimize", 0) == 0) then
		if wasOverview and Spring.GetConfigInt("MinimapMinimize", 0) == 0 then
			gl.SlaveMiniMap(true)
			wasOverview = false
			Spring.SendCommands("minimap minimize 0")
		end

		if dlistGuishader and WG.guishader then
			WG.guishader.InsertDlist(dlistGuishader, "minimap", nil, "Minimap")
		end
		if
			not uiBgTex
			and not externalFrame
			and backgroundRect[3] - backgroundRect[1] >= 1
			and backgroundRect[4] - backgroundRect[2] >= 1
		then
			uiBgTex = gl.CreateTexture(
				mathFloor(backgroundRect[3] - backgroundRect[1]),
				mathFloor(backgroundRect[4] - backgroundRect[2]),
				{
					target = GL.TEXTURE_2D,
					format = GL.RGBA8,
					fbo = true,
				}
			)
			gl.R2tHelper.RenderInRect(
				uiBgTex,
				backgroundRect[1],
				backgroundRect[2],
				backgroundRect[3],
				backgroundRect[4],
				drawBackground,
				true
			)
		end
		if uiBgTex and not externalFrame then
			-- background element
			gl.R2tHelper.BlendTexRect(
				uiBgTex,
				backgroundRect[1],
				backgroundRect[2],
				backgroundRect[3],
				backgroundRect[4],
				true
			)
		end
	end

	gl.DrawMiniMap()
end

function widget:GetConfigData()
	return {}
end

function widget:SetConfigData(data)
	-- Migrate old maxHeight config data to ConfigFloat (one-time)
	if data.maxHeight ~= nil and Spring.GetConfigFloat("MinimapMaxHeight", -1) == -1 then
		maxAllowedHeight = data.maxHeight
		Spring.SetConfigFloat("MinimapMaxHeight", data.maxHeight)
	end
	-- leftClickMove now stored as Spring ConfigInt "MinimapLeftClickMove"
	if data.leftClickMove ~= nil and Spring.GetConfigInt("MinimapLeftClickMove", -1) == -1 then
		-- Migrate old config data to new ConfigInt (one-time)
		leftClickMove = data.leftClickMove
		Spring.SetConfigInt("MinimapLeftClickMove", data.leftClickMove and 1 or 0)
	end
end

function widget:MouseMove(x, y)
	if not dualscreenMode then
		if leftclicked and leftClickMove then
			local px, py, pz = minimapToWorld(x, y, vpy)
			if py then
				Spring.SetCameraTarget(px, py, pz, 0.04)
			end
		end
	end
end

function widget:MousePress(x, y, button)
	if Spring.IsGUIHidden() then
		return
	end
	if dualscreenMode then
		return
	end
	if minimized then
		return
	end
	if WG.chat and WG.chat.isMapDrawActive and WG.chat.isMapDrawActive() then
		return false
	end

	leftclicked = false

	if
		math_isInRect(
			x,
			y,
			backgroundRect[1],
			backgroundRect[2] - elementPadding,
			backgroundRect[3] + elementPadding,
			backgroundRect[4]
		)
	then
		local activeCmd = spGetActiveCommand()
		if activeCmd and activeCmd ~= 0 then
			return false
		end

		if
			not math_isInRect(x, y, backgroundRect[1], backgroundRect[2] + 1, backgroundRect[3] - 1, backgroundRect[4])
		then
			return true
		elseif button == 1 and leftClickMove then
			leftclicked = true
			local px, py, pz = minimapToWorld(x, y, vpy)
			if py then
				Spring.SetCameraTarget(px, py, pz, 0.2)
				return true
			end
		end
	end
end

function widget:MouseRelease(x, y, button)
	if dualscreenMode then
		return
	end

	leftclicked = false
end
