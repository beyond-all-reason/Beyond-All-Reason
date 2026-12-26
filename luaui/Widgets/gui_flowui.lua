local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "FlowUI",
		desc = "GUI Framework",
		author = "Floris",
		date = "January 2021",
		license = "GNU GPL, v2 or later",
		layer = 1000000,
		enabled = true,
	}
end

-- Localized functions for performance
local mathFloor = math.floor
local mathMax = math.max
local mathMin = math.min
local mathPi = math.pi

-- Localized Spring API for performance
local spGetViewGeometry = Spring.GetViewGeometry

local CompileUnitDisplayListCache = function() end
local ResetUnitDisplayListCache = function() end
local DeleteUnitDisplayListCache = function() end
local CompileButtonDisplayListCache = function() end
local ResetButtonDisplayListCache = function() end
local DeleteButtonDisplayListCache = function() end

WG.FlowUI = WG.FlowUI or {}
WG.FlowUI.version = 1
WG.FlowUI.initialized = false

---The interface settings, read again in every ViewResize: the widget handler runs one after any of them
---changes (widgetHandler.interfaceSettings).
---@return boolean changed
local function readSettings()
	local flowUI = WG.FlowUI
	local opacity = Spring.GetConfigFloat("ui_opacity", 0.7)
	local scale = Spring.GetConfigFloat("ui_scale", 1)
	local tileOpacity = Spring.GetConfigFloat("ui_tileopacity", 0.014)
	local tileScale = Spring.GetConfigFloat("ui_tilescale", 7)
	-- ui_supersample (options: sharpness): 0 auto, 1 off, 2 always (the default). Widgets that render to
	-- texture make their content textures WG.FlowUI.supersample times the screen's pixels: pictures are
	-- drawn from their sharper mips and averaged down when shown
	local supersampleMode = Spring.GetConfigInt("ui_supersample", 2)
	if
		opacity == flowUI.opacity
		and scale == flowUI.scale
		and tileOpacity == flowUI.tileOpacity
		and tileScale == flowUI.tileScale
		and supersampleMode == flowUI.supersampleMode
	then
		return false
	end
	flowUI.opacity = opacity
	flowUI.clampedOpacity = mathMax(0.75, opacity)
	flowUI.scale = scale
	flowUI.tileOpacity = tileOpacity
	flowUI.tileScale = tileScale
	flowUI.supersampleMode = supersampleMode
	return true
end
readSettings()
WG.FlowUI.tileSize = WG.FlowUI.tileScale

-- Guishader display list lifecycle helpers

---Creates the guishader display list for a UI element if it does not exist yet,
---and registers it for background blurring. Deletes it when the guishader widget
---is not loaded.
---@param currentDlist integer? The list this element already owns, if any
---@param name string Key the list is registered under
---@param drawFn fun() Draws the element's blur area
---@param force boolean? Rebuild the list even if one already exists
---@param owner string? The element's widget name: the blur then hides with that widget
---@return integer? dlist The list to keep, or `nil` when blurring is unavailable.
WG.FlowUI.guishaderCheckDlist = function(currentDlist, name, drawFn, force, owner)
	if WG.guishader then
		if force and currentDlist then
			currentDlist = gl.DeleteList(currentDlist)
		end
		if not currentDlist then
			currentDlist = gl.CreateList(drawFn)
			-- forced: the engine hands the new list the number of the one just deleted
			WG.guishader.InsertDlist(currentDlist, name, true, owner)
		end
		return currentDlist
	elseif currentDlist then
		return gl.DeleteList(currentDlist)
	end
	return nil
end

---Unregisters a guishader display list and deletes it.
---@param currentDlist integer?
---@param name string
WG.FlowUI.guishaderRemoveDlist = function(currentDlist, name)
	if WG.guishader then
		WG.guishader.RemoveDlist(name)
	end
	if currentDlist then
		gl.DeleteList(currentDlist)
	end
	return nil
end

---Unregisters a guishader display list by name and asks the guishader widget to
---delete it.
---@param name string
WG.FlowUI.guishaderDeleteDlist = function(name)
	if WG.guishader then
		WG.guishader.DeleteDlist(name)
	end
end

local function ViewResize(vsx, vsy)
	if not vsy then
		vsx, vsy = spGetViewGeometry()
	end
	local settingsChanged = readSettings()
	if not settingsChanged and WG.FlowUI.vsx == vsx and WG.FlowUI.vsy == vsy then
		return
	end
	ResetUnitDisplayListCache()
	ResetButtonDisplayListCache()
	WG.FlowUI.vsx = vsx
	WG.FlowUI.vsy = vsy
	-- elementMargin: number of px between each separated ui element
	WG.FlowUI.elementMargin = mathFloor(0.0045 * vsy * WG.FlowUI.scale)
	-- elementCorner: element cutoff corner size
	WG.FlowUI.elementCorner = WG.FlowUI.elementMargin * 0.9
	-- elementPadding: element inner (background) border/outline size
	WG.FlowUI.elementPadding = mathFloor(0.003 * vsy * WG.FlowUI.scale)
	-- buttonPadding: button inner (background) border/outline size
	WG.FlowUI.buttonPadding = mathFloor(0.002 * vsy * WG.FlowUI.scale)

	WG.FlowUI.tileSize = WG.FlowUI.tileScale * 0.003 * vsy * WG.FlowUI.scale

	-- auto: twice where a screen pixel is big (under 1.5 of them per 1080p pixel)
	local mode = WG.FlowUI.supersampleMode
	WG.FlowUI.supersample = (mode == 1 or mode == 2) and mode or ((vsy / 1080) * WG.FlowUI.scale < 1.5 and 2 or 1)
end

-- called at the bottom of this file
local function Initialize()
	ViewResize(spGetViewGeometry())
	WG.FlowUI.initialized = true
	WG.FlowUI.shutdown = false
end

---------------------------------------------------------------------------------------
-- Widget callins  (layer = math.huge)
---------------------------------------------------------------------------------------

-- handling this in WG.FlowUI.Callin.ViewResize1 instead, so it gets executed before all other widgets
--function widget:ViewResize(vsx, vsy)
--end

function widget:Shutdown()
	DeleteUnitDisplayListCache()
	DeleteButtonDisplayListCache()
	WG.FlowUI.shutdown = true
	--WG.FlowUI = nil	-- commented out so it keeps at least working somewhat after an error
end

function widget:DrawScreenEffects()
	CompileUnitDisplayListCache()
	CompileButtonDisplayListCache()
	if Spring.IsGUIHidden() then
		return
	end
end

---------------------------------------------------------------------------------------
-- Custom widgethandler callins   (layer = -math.huge)
---------------------------------------------------------------------------------------

WG.FlowUI.Callin = {}

---Recomputes the shared FlowUI metrics for a new viewport size.
---@param vsx integer
---@param vsy integer
WG.FlowUI.Callin.ViewResize1 = function(vsx, vsy)
	ViewResize(vsx, vsy)
end

---------------------------------------------------------------------------------------
-- Draw functions
---------------------------------------------------------------------------------------

WG.FlowUI.Draw = {}

---Draws a rectangle with chopped off corners.
---@param px number Left
---@param py number Bottom
---@param sx number Right
---@param sy number Top
---@param cs number? Corner size
---@param tl number? Enable the top-left chamfered corner. Defaults to `1`
---@param tr number? Enable the top-right chamfered corner. Defaults to `1`
---@param br number? Enable the bottom-right chamfered corner. Defaults to `1`
---@param bl number? Enable the bottom-left chamfered corner. Defaults to `1`
---@param c1 rgba? Top color
---@param c2 rgba? Bottom color
WG.FlowUI.Draw.RectRound = function(px, py, sx, sy, cs, tl, tr, br, bl, c1, c2)
	if sx <= px or sy <= py or px ~= px or py ~= py or sx ~= sx or sy ~= sy or cs ~= cs then
		return
	end
	-- RectRound(px,py,sx,sy,cs, tl,tr,br,bl, c1,c2): Draw a rectangular shape with cut off edges
	--  optional: tl,tr,br,bl  0 = no corner (1 = always)
	--  optional: c1,c2 for top-down color gradients
	local function DrawRectRound(px, py, sx, sy, cs, tl, tr, br, bl, c1, c2)
		cs = mathMax(cs, 1)

		-- Pre-calculate gradient colors if needed (avoids redundant calculations)
		local hasGradient = c2 ~= nil
		local edgeColor, midColor
		if hasGradient then
			local csyMult = 1 / mathMax(((sy - py) / cs), 1)
			-- Bottom edge color (blend from c1 towards c2)
			edgeColor = {
				c1[1] * (1 - csyMult) + (c2[1] * csyMult),
				c1[2] * (1 - csyMult) + (c2[2] * csyMult),
				c1[3] * (1 - csyMult) + (c2[3] * csyMult),
				c1[4] * (1 - csyMult) + (c2[4] * csyMult),
			}
			-- Top edge color (blend from c2 towards c1)
			midColor = {
				c2[1] * (1 - csyMult) + (c1[1] * csyMult),
				c2[2] * (1 - csyMult) + (c1[2] * csyMult),
				c2[3] * (1 - csyMult) + (c1[3] * csyMult),
				c2[4] * (1 - csyMult) + (c1[4] * csyMult),
			}
		end

		-- Mid section
		if c1 then
			gl.Color(c1[1], c1[2], c1[3], c1[4])
		end
		gl.Vertex(px + cs, py, 0)
		gl.Vertex(sx - cs, py, 0)
		if hasGradient then
			gl.Color(c2[1], c2[2], c2[3], c2[4])
		end
		gl.Vertex(sx - cs, sy, 0)
		gl.Vertex(px + cs, sy, 0)

		-- Left side
		if hasGradient then
			gl.Color(edgeColor[1], edgeColor[2], edgeColor[3], edgeColor[4])
		end
		gl.Vertex(px, py + cs, 0)
		gl.Vertex(px + cs, py + cs, 0)
		if hasGradient then
			gl.Color(midColor[1], midColor[2], midColor[3], midColor[4])
		end
		gl.Vertex(px + cs, sy - cs, 0)
		gl.Vertex(px, sy - cs, 0)

		-- Right side
		if hasGradient then
			gl.Color(edgeColor[1], edgeColor[2], edgeColor[3], edgeColor[4])
		end
		gl.Vertex(sx, py + cs, 0)
		gl.Vertex(sx - cs, py + cs, 0)
		if hasGradient then
			gl.Color(midColor[1], midColor[2], midColor[3], midColor[4])
		end
		gl.Vertex(sx - cs, sy - cs, 0)
		gl.Vertex(sx, sy - cs, 0)

		-- Bottom left corner
		if hasGradient then
			gl.Color(c1[1], c1[2], c1[3], c1[4])
		end
		if bl ~= nil and bl == 0 then
			gl.Vertex(px, py, 0)
		else
			gl.Vertex(px + cs, py, 0)
		end
		gl.Vertex(px + cs, py, 0)
		if hasGradient then
			gl.Color(edgeColor[1], edgeColor[2], edgeColor[3], edgeColor[4])
		end
		gl.Vertex(px + cs, py + cs, 0)
		gl.Vertex(px, py + cs, 0)

		-- Bottom right corner
		if hasGradient then
			gl.Color(c1[1], c1[2], c1[3], c1[4])
		end
		if br ~= nil and br == 0 then
			gl.Vertex(sx, py, 0)
		else
			gl.Vertex(sx - cs, py, 0)
		end
		gl.Vertex(sx - cs, py, 0)
		if hasGradient then
			gl.Color(edgeColor[1], edgeColor[2], edgeColor[3], edgeColor[4])
		end
		gl.Vertex(sx - cs, py + cs, 0)
		gl.Vertex(sx, py + cs, 0)

		-- Top left corner
		if hasGradient then
			gl.Color(c2[1], c2[2], c2[3], c2[4])
		end
		if tl ~= nil and tl == 0 then
			gl.Vertex(px, sy, 0)
		else
			gl.Vertex(px + cs, sy, 0)
		end
		gl.Vertex(px + cs, sy, 0)
		if hasGradient then
			gl.Color(midColor[1], midColor[2], midColor[3], midColor[4])
		end
		gl.Vertex(px + cs, sy - cs, 0)
		gl.Vertex(px, sy - cs, 0)

		-- Top right corner
		if hasGradient then
			gl.Color(c2[1], c2[2], c2[3], c2[4])
		end
		if tr ~= nil and tr == 0 then
			gl.Vertex(sx, sy, 0)
		else
			gl.Vertex(sx - cs, sy, 0)
		end
		gl.Vertex(sx - cs, sy, 0)
		if hasGradient then
			gl.Color(midColor[1], midColor[2], midColor[3], midColor[4])
		end
		gl.Vertex(sx - cs, sy - cs, 0)
		gl.Vertex(sx, sy - cs, 0)
	end
	gl.BeginEnd(GL.QUADS, DrawRectRound, px, py, sx, sy, cs, tl, tr, br, bl, c1, c2)
end

---Per-corner pixel offsets from the base rectangle.
---Positive x shifts right, positive y shifts up.
---Examples:
--- `{tlx = -20}` makes the top-left 20px wider to the left.
--- `{tlx = -20, blx = -20}` slants the whole left side outward by 20px;
---All default to `0`
---@class SkewParams
---@field tlx number? Top Left X
---@field tly number? Top Left Y
---@field trx number? Top Right X
---@field try number? Top Right Y
---@field brx number? Bottom Right X
---@field bry number? Bottom Right Y
---@field blx number? Bottom Left X
---@field bly number? Bottom Left Y

---Draws a possibly trapezoidal quadrilateral with chamfered corners, generalizing
---`RectRound` with per-corner offsets.
---@param px number Left
---@param py number Bottom
---@param sx number Right
---@param sy number Top
---@param cs number? Corner chamfer size
---@param tl number? Enable the top-left chamfered corner. Defaults to `1`
---@param tr number? Enable the top-right chamfered corner. Defaults to `1`
---@param br number? Enable the bottom-right chamfered corner. Defaults to `1`
---@param bl number? Enable the bottom-left chamfered corner. Defaults to `1`
---@param c1 rgba? Bottom color
---@param c2 rgba? Top color
---@param skew SkewParams
WG.FlowUI.Draw.RectRoundQuad = function(px, py, sx, sy, cs, tl, tr, br, bl, c1, c2, skew)
	local function DrawRectRoundQuad(px, py, sx, sy, cs, tl, tr, br, bl, c1, c2, skew)
		cs = mathMax(cs, 1)

		-- Per-corner offsets from base rectangle corners (default 0)
		local tlx = skew.tlx or 0
		local tly = skew.tly or 0
		local trx = skew.trx or 0
		local try = skew.try or 0
		local brx = skew.brx or 0
		local bry = skew.bry or 0
		local blx = skew.blx or 0
		local bly = skew.bly or 0

		-- Actual 4 corner positions
		local BLx, BLy = px + blx, py + bly
		local BRx, BRy = sx + brx, py + bry
		local TRx, TRy = sx + trx, sy + try
		local TLx, TLy = px + tlx, sy + tly

		-- Normalize 2D vector
		local function n2(x, y)
			local len = math.sqrt(x * x + y * y)
			if len < 0.001 then
				return 0, 1
			end
			return x / len, y / len
		end

		-- Edge unit directions, CCW: BL -> BR -> TR -> TL -> BL
		local bdx, bdy = n2(BRx - BLx, BRy - BLy) -- bottom (BL->BR)
		local rdx, rdy = n2(TRx - BRx, TRy - BRy) -- right  (BR->TR)
		local tdx, tdy = n2(TLx - TRx, TLy - TRy) -- top    (TR->TL)
		local ldx, ldy = n2(BLx - TLx, BLy - TLy) -- left   (TL->BL)

		-- 8 chamfer cut points at distance cs from each corner along both adjacent edges
		-- BL: along bottom edge and towards TL (= -(TL->BL) direction)
		local blb_x, blb_y = BLx + cs * bdx, BLy + cs * bdy
		local bll_x, bll_y = BLx - cs * ldx, BLy - cs * ldy
		-- BR: back along bottom and along right edge
		local brb_x, brb_y = BRx - cs * bdx, BRy - cs * bdy
		local brr_x, brr_y = BRx + cs * rdx, BRy + cs * rdy
		-- TR: back along right and along top edge
		local trr_x, trr_y = TRx - cs * rdx, TRy - cs * rdy
		local trt_x, trt_y = TRx + cs * tdx, TRy + cs * tdy
		-- TL: back along top and towards BL along left edge
		local tlt_x, tlt_y = TLx - cs * tdx, TLy - cs * tdy
		local tll_x, tll_y = TLx + cs * ldx, TLy + cs * ldy

		-- 4 inner corners: cs inward from each actual corner along both adjacent edges
		local iblx = BLx + cs * (bdx - ldx)
		local ibly = BLy + cs * (bdy - ldy)
		local ibrx = BRx + cs * (-bdx + rdx)
		local ibry = BRy + cs * (-bdy + rdy)
		local itrx = TRx + cs * (-rdx + tdx)
		local itry = TRy + cs * (-rdy + tdy)
		local itlx = TLx + cs * (-tdx + ldx)
		local itly = TLy + cs * (-tdy + ldy)

		-- Per-vertex color: linear gradient from c1 (bottom) to c2 (top)
		local hasGradient = c1 ~= nil and c2 ~= nil
		local spanY = mathMax(TLy - BLy, 1)
		local function setColorY(y)
			if not c1 then
				return
			end
			if hasGradient then
				local t = mathMax(0, mathMin(1, (y - BLy) / spanY))
				gl.Color(
					c1[1] + (c2[1] - c1[1]) * t,
					c1[2] + (c2[2] - c1[2]) * t,
					c1[3] + (c2[3] - c1[3]) * t,
					c1[4] + (c2[4] - c1[4]) * t
				)
			else
				gl.Color(c1[1], c1[2], c1[3], c1[4])
			end
		end

		-- 9-quad tessellation covering the full shape without gaps or overlaps
		-- 1. Center (inner quadrilateral)
		setColorY(ibly)
		gl.Vertex(iblx, ibly, 0)
		setColorY(ibry)
		gl.Vertex(ibrx, ibry, 0)
		setColorY(itry)
		gl.Vertex(itrx, itry, 0)
		setColorY(itly)
		gl.Vertex(itlx, itly, 0)

		-- 2. Bottom strip
		setColorY(blb_y)
		gl.Vertex(blb_x, blb_y, 0)
		setColorY(brb_y)
		gl.Vertex(brb_x, brb_y, 0)
		setColorY(ibry)
		gl.Vertex(ibrx, ibry, 0)
		setColorY(ibly)
		gl.Vertex(iblx, ibly, 0)

		-- 3. Left strip
		setColorY(bll_y)
		gl.Vertex(bll_x, bll_y, 0)
		setColorY(ibly)
		gl.Vertex(iblx, ibly, 0)
		setColorY(itly)
		gl.Vertex(itlx, itly, 0)
		setColorY(tll_y)
		gl.Vertex(tll_x, tll_y, 0)

		-- 4. Right strip
		setColorY(ibry)
		gl.Vertex(ibrx, ibry, 0)
		setColorY(brr_y)
		gl.Vertex(brr_x, brr_y, 0)
		setColorY(trr_y)
		gl.Vertex(trr_x, trr_y, 0)
		setColorY(itry)
		gl.Vertex(itrx, itry, 0)

		-- 5. Top strip
		setColorY(itly)
		gl.Vertex(itlx, itly, 0)
		setColorY(itry)
		gl.Vertex(itrx, itry, 0)
		setColorY(trt_y)
		gl.Vertex(trt_x, trt_y, 0)
		setColorY(tlt_y)
		gl.Vertex(tlt_x, tlt_y, 0)

		-- 6. BL corner (square when bl=0, degenerate triangle when bl=1)
		setColorY(BLy)
		if bl ~= nil and bl == 0 then
			gl.Vertex(BLx, BLy, 0)
		else
			gl.Vertex(blb_x, blb_y, 0)
		end
		gl.Vertex(blb_x, blb_y, 0)
		setColorY(ibly)
		gl.Vertex(iblx, ibly, 0)
		setColorY(bll_y)
		gl.Vertex(bll_x, bll_y, 0)

		-- 7. BR corner
		setColorY(brb_y)
		gl.Vertex(brb_x, brb_y, 0)
		setColorY(BRy)
		if br ~= nil and br == 0 then
			gl.Vertex(BRx, BRy, 0)
		else
			gl.Vertex(brb_x, brb_y, 0)
		end
		setColorY(brr_y)
		gl.Vertex(brr_x, brr_y, 0)
		setColorY(ibry)
		gl.Vertex(ibrx, ibry, 0)

		-- 8. TL corner
		setColorY(tll_y)
		gl.Vertex(tll_x, tll_y, 0)
		setColorY(itly)
		gl.Vertex(itlx, itly, 0)
		setColorY(tlt_y)
		gl.Vertex(tlt_x, tlt_y, 0)
		setColorY(TLy)
		if tl ~= nil and tl == 0 then
			gl.Vertex(TLx, TLy, 0)
		else
			gl.Vertex(tlt_x, tlt_y, 0)
		end

		-- 9. TR corner
		setColorY(itry)
		gl.Vertex(itrx, itry, 0)
		setColorY(trr_y)
		gl.Vertex(trr_x, trr_y, 0)
		setColorY(TRy)
		if tr ~= nil and tr == 0 then
			gl.Vertex(TRx, TRy, 0)
		else
			gl.Vertex(trt_x, trt_y, 0)
		end
		setColorY(trt_y)
		gl.Vertex(trt_x, trt_y, 0)
	end
	gl.BeginEnd(GL.QUADS, DrawRectRoundQuad, px, py, sx, sy, cs, tl, tr, br, bl, c1, c2, skew)
end

---Draws a rectangular progress pie. TODO: corners are not chopped off yet.
---@param left number
---@param bottom number
---@param right number
---@param top number
---@param cs number? Corner size
---@param progress number `0`-`1`
---@param color rgba?
WG.FlowUI.Draw.RectRoundProgress = function(left, bottom, right, top, cs, progress, color)
	gl.PushMatrix()
	gl.Translate(left, bottom, 0)

	-- Pre-calculate dimensions (avoids redundant subtractions)
	local width = right - left
	local height = top - bottom
	right, top = width, height
	left, bottom = 0, 0

	local xcen = width * 0.5
	local ycen = height * 0.5
	local alpha = 360 * progress
	local alpha_rad = math.rad(alpha)
	local beta_rad = mathPi / 2 - alpha_rad

	-- Pre-calculate frequently used values
	local topMinusYcen = height - ycen -- (top - ycen)
	local rightMinusXcen = width - xcen -- (right - xcen)

	local list = {}
	list[1] = { v = { xcen, ycen } }
	list[2] = { v = { xcen, height } }

	local x, y
	x = topMinusYcen * math.tan(alpha_rad) + xcen
	if alpha < 90 and x < width then
		-- < 25%
		list[3] = { v = { x, height } }
	else
		list[3] = { v = { width, height } }
		y = rightMinusXcen * math.tan(beta_rad) + ycen
		if alpha < 180 and y > 0 then
			-- < 50%
			list[4] = { v = { width, y } }
		else
			list[4] = { v = { width, 0 } }
			x = topMinusYcen * math.tan(-alpha_rad) + xcen
			if alpha < 270 and x > 0 then
				-- < 75%
				list[5] = { v = { x, 0 } }
			else
				list[5] = { v = { 0, 0 } }
				y = rightMinusXcen * math.tan(-beta_rad) + ycen
				if alpha < 350 and y < height then
					-- < 97%
					list[6] = { v = { 0, y } }
				else
					list[6] = { v = { 0, height } }
					x = topMinusYcen * math.tan(alpha_rad) + xcen
					list[7] = { v = { x, height } }
				end
			end
		end
	end

	gl.Color(color[1], color[2], color[3], color[4])
	gl.Translate(xcen, ycen, 0)
	gl.Scale(-1, 1, 1) -- flip direction horizontally
	gl.Translate(-xcen, -ycen, 0)
	gl.Shape(GL.TRIANGLE_FAN, list)
	gl.Color(1, 1, 1, 1)
	gl.PopMatrix()
end

---Draws a rectangle with chopped off corners and a tiled texture background.
---@param px number Left
---@param py number Bottom
---@param sx number Right
---@param sy number Top
---@param cs number? Corner size
---@param tl number? Enable the top-left chamfered corner. Defaults to `1`
---@param tr number? Enable the top-right chamfered corner. Defaults to `1`
---@param br number? Enable the bottom-right chamfered corner. Defaults to `1`
---@param bl number? Enable the bottom-left chamfered corner. Defaults to `1`
---@param size number? Texture tile size
---@param offset number? Texture offset
---@param offsetY number? Vertical texture offset. Defaults to `offset`
---@param texture string? Texture file location
WG.FlowUI.Draw.TexturedRectRound = function(px, py, sx, sy, cs, tl, tr, br, bl, size, offset, offsetY, texture)
	if
		sx <= px
		or sy <= py
		or px ~= px
		or py ~= py
		or sx ~= sx
		or sy ~= sy
		or cs ~= cs
		or (size and size ~= size)
		or (offset and offset ~= offset)
		or (offsetY and offsetY ~= offsetY)
	then
		return
	end
	local function DrawTexturedRectRound(px, py, sx, sy, cs, tl, tr, br, bl, size, offset, offsetY)
		-- Pre-calculate invariant values (avoids redundant per-vertex calculations)
		local width = sx - px
		local height = sy - py
		if width <= 0 or height <= 0 then
			return
		end
		local invWidth = 1 / width
		local invHeight = 1 / height

		local scale = size and (size / width) or 1
		if scale == 0 then
			scale = 0.001
		end
		local invScale = 1 / scale

		local offset = offset or 0
		local offsetY = offsetY or offset
		local ycMult = height / width

		local function drawTexCoordVertex(x, y)
			local xNorm = (x - px) * invWidth
			local yNorm = (y - py) * invHeight
			local yc = 1 - yNorm
			gl.TexCoord((xNorm * invScale) + offset, ((yc * ycMult) * invScale) + offsetY)
			gl.Vertex(x, y, 0)
		end

		-- mid section
		drawTexCoordVertex(px + cs, py)
		drawTexCoordVertex(sx - cs, py)
		drawTexCoordVertex(sx - cs, sy)
		drawTexCoordVertex(px + cs, sy)

		-- left side
		drawTexCoordVertex(px, py + cs)
		drawTexCoordVertex(px + cs, py + cs)
		drawTexCoordVertex(px + cs, sy - cs)
		drawTexCoordVertex(px, sy - cs)

		-- right side
		drawTexCoordVertex(sx, py + cs)
		drawTexCoordVertex(sx - cs, py + cs)
		drawTexCoordVertex(sx - cs, sy - cs)
		drawTexCoordVertex(sx, sy - cs)

		-- bottom left
		if bl ~= nil and bl == 0 then
			drawTexCoordVertex(px, py)
		else
			drawTexCoordVertex(px + cs, py)
		end
		drawTexCoordVertex(px + cs, py)
		drawTexCoordVertex(px + cs, py + cs)
		drawTexCoordVertex(px, py + cs)
		-- bottom right
		if br ~= nil and br == 0 then
			drawTexCoordVertex(sx, py)
		else
			drawTexCoordVertex(sx - cs, py)
		end
		drawTexCoordVertex(sx - cs, py)
		drawTexCoordVertex(sx - cs, py + cs)
		drawTexCoordVertex(sx, py + cs)
		-- top left
		if tl ~= nil and tl == 0 then
			drawTexCoordVertex(px, sy)
		else
			drawTexCoordVertex(px + cs, sy)
		end
		drawTexCoordVertex(px + cs, sy)
		drawTexCoordVertex(px + cs, sy - cs)
		drawTexCoordVertex(px, sy - cs)
		-- top right
		if tr ~= nil and tr == 0 then
			drawTexCoordVertex(sx, sy)
		else
			drawTexCoordVertex(sx - cs, sy)
		end
		drawTexCoordVertex(sx - cs, sy)
		drawTexCoordVertex(sx - cs, sy - cs)
		drawTexCoordVertex(sx, sy - cs)
	end

	if texture then
		gl.Texture(texture)
	end
	gl.BeginEnd(GL.QUADS, DrawTexturedRectRound, px, py, sx, sy, cs, tl, tr, br, bl, size, offset, offsetY)
	if texture then
		gl.Texture(false)
	end
end

---As `TexturedRectRound`, but supports a skew table for trapezoidal shapes.
---@param px number Left
---@param py number Bottom
---@param sx number Right
---@param sy number Top
---@param cs number? Corner size
---@param tl number? Enable the top-left chamfered corner. Defaults to `1`
---@param tr number? Enable the top-right chamfered corner. Defaults to `1`
---@param br number? Enable the bottom-right chamfered corner. Defaults to `1`
---@param bl number? Enable the bottom-left chamfered corner. Defaults to `1`
---@param size number? Texture tile size
---@param offset number? Texture offset
---@param offsetY number? Vertical texture offset. Defaults to `offset`
---@param texture string? Texture file location
---@param skew SkewParams
WG.FlowUI.Draw.TexturedRectRoundQuad = function(
	px,
	py,
	sx,
	sy,
	cs,
	tl,
	tr,
	br,
	bl,
	size,
	offset,
	offsetY,
	texture,
	skew
)
	local function DrawTexturedRectRoundQuad(px, py, sx, sy, cs, tl, tr, br, bl, size, offset, offsetY, skew)
		cs = mathMax(cs, 1)

		-- UV parameters (based on original bounding box)
		local width = sx - px
		local height = sy - py
		local invWidth = 1 / width
		local invHeight = 1 / height
		local scale = size and (size / width) or 1
		if scale == 0 then
			scale = 0.001
		end
		local invScale = 1 / scale
		local offset = offset or 0
		local offsetY = offsetY or offset
		local ycMult = height / width

		local function drawTexCoordVertex(x, y)
			local xNorm = (x - px) * invWidth
			local yNorm = (y - py) * invHeight
			local yc = 1 - yNorm
			gl.TexCoord((xNorm * invScale) + offset, ((yc * ycMult) * invScale) + offsetY)
			gl.Vertex(x, y, 0)
		end

		-- Per-corner skew offsets
		local tlx = skew.tlx or 0
		local tly = skew.tly or 0
		local trx = skew.trx or 0
		local try = skew.try or 0
		local brx = skew.brx or 0
		local bry = skew.bry or 0
		local blx = skew.blx or 0
		local bly = skew.bly or 0

		-- Actual 4 corner positions
		local BLx, BLy = px + blx, py + bly
		local BRx, BRy = sx + brx, py + bry
		local TRx, TRy = sx + trx, sy + try
		local TLx, TLy = px + tlx, sy + tly

		-- Normalize 2D vector
		local function n2(x, y)
			local len = math.sqrt(x * x + y * y)
			if len < 0.001 then
				return 0, 1
			end
			return x / len, y / len
		end

		-- Edge unit directions CCW: BL->BR->TR->TL->BL
		local bdx, bdy = n2(BRx - BLx, BRy - BLy) -- bottom
		local rdx, rdy = n2(TRx - BRx, TRy - BRy) -- right
		local tdx, tdy = n2(TLx - TRx, TLy - TRy) -- top
		local ldx, ldy = n2(BLx - TLx, BLy - TLy) -- left

		-- Chamfer cut points at cs from each corner along adjacent edges
		local blb_x, blb_y = BLx + cs * bdx, BLy + cs * bdy
		local bll_x, bll_y = BLx - cs * ldx, BLy - cs * ldy
		local brb_x, brb_y = BRx - cs * bdx, BRy - cs * bdy
		local brr_x, brr_y = BRx + cs * rdx, BRy + cs * rdy
		local trr_x, trr_y = TRx - cs * rdx, TRy - cs * rdy
		local trt_x, trt_y = TRx + cs * tdx, TRy + cs * tdy
		local tlt_x, tlt_y = TLx - cs * tdx, TLy - cs * tdy
		local tll_x, tll_y = TLx + cs * ldx, TLy + cs * ldy

		-- Inner corners: cs inward from each actual corner along both adjacent edges
		local iblx = BLx + cs * (bdx - ldx)
		local ibly = BLy + cs * (bdy - ldy)
		local ibrx = BRx + cs * (-bdx + rdx)
		local ibry = BRy + cs * (-bdy + rdy)
		local itrx = TRx + cs * (-rdx + tdx)
		local itry = TRy + cs * (-rdy + tdy)
		local itlx = TLx + cs * (-tdx + ldx)
		local itly = TLy + cs * (-tdy + ldy)

		-- 9-quad tessellation
		-- 1. Center
		drawTexCoordVertex(iblx, ibly)
		drawTexCoordVertex(ibrx, ibry)
		drawTexCoordVertex(itrx, itry)
		drawTexCoordVertex(itlx, itly)

		-- 2. Bottom strip
		drawTexCoordVertex(blb_x, blb_y)
		drawTexCoordVertex(brb_x, brb_y)
		drawTexCoordVertex(ibrx, ibry)
		drawTexCoordVertex(iblx, ibly)

		-- 3. Left strip
		drawTexCoordVertex(bll_x, bll_y)
		drawTexCoordVertex(iblx, ibly)
		drawTexCoordVertex(itlx, itly)
		drawTexCoordVertex(tll_x, tll_y)

		-- 4. Right strip
		drawTexCoordVertex(ibrx, ibry)
		drawTexCoordVertex(brr_x, brr_y)
		drawTexCoordVertex(trr_x, trr_y)
		drawTexCoordVertex(itrx, itry)

		-- 5. Top strip
		drawTexCoordVertex(itlx, itly)
		drawTexCoordVertex(itrx, itry)
		drawTexCoordVertex(trt_x, trt_y)
		drawTexCoordVertex(tlt_x, tlt_y)

		-- 6. BL corner
		if bl ~= nil and bl == 0 then
			drawTexCoordVertex(BLx, BLy)
		else
			drawTexCoordVertex(blb_x, blb_y)
		end
		drawTexCoordVertex(blb_x, blb_y)
		drawTexCoordVertex(iblx, ibly)
		drawTexCoordVertex(bll_x, bll_y)

		-- 7. BR corner
		drawTexCoordVertex(brb_x, brb_y)
		if br ~= nil and br == 0 then
			drawTexCoordVertex(BRx, BRy)
		else
			drawTexCoordVertex(brb_x, brb_y)
		end
		drawTexCoordVertex(brr_x, brr_y)
		drawTexCoordVertex(ibrx, ibry)

		-- 8. TL corner
		drawTexCoordVertex(tll_x, tll_y)
		drawTexCoordVertex(itlx, itly)
		drawTexCoordVertex(tlt_x, tlt_y)
		if tl ~= nil and tl == 0 then
			drawTexCoordVertex(TLx, TLy)
		else
			drawTexCoordVertex(tlt_x, tlt_y)
		end

		-- 9. TR corner
		drawTexCoordVertex(itrx, itry)
		drawTexCoordVertex(trr_x, trr_y)
		if tr ~= nil and tr == 0 then
			drawTexCoordVertex(TRx, TRy)
		else
			drawTexCoordVertex(trt_x, trt_y)
		end
		drawTexCoordVertex(trt_x, trt_y)
	end
	if texture then
		gl.Texture(texture)
	end
	gl.BeginEnd(GL.QUADS, DrawTexturedRectRoundQuad, px, py, sx, sy, cs, tl, tr, br, bl, size, offset, offsetY, skew)
	if texture then
		gl.Texture(false)
	end
end

---Draws a square with a rounded border edge that fades outward.
---@param x number
---@param y number
---@param radius number
---@param cs number? Corner size
---@param centerOffset number? Shifts the fade's center
---@param color1 rgba? Center color
---@param color2 rgba? Edge color
WG.FlowUI.Draw.RectRoundCircle = function(x, y, radius, cs, centerOffset, color1, color2)
	local function DrawRectRoundCircle(x, y, radius, cs, centerOffset, color1, color2)
		if not color2 then
			color2 = color1
		end

		-- Pre-calculate corner size ratio for inner octagon
		local cs2 = cs * (centerOffset / radius)

		-- Pre-calculate all 8 outer vertices (octagon corners)
		local coords = {
			{ x - radius + cs, y + radius }, -- top left
			{ x + radius - cs, y + radius }, -- top right
			{ x + radius, y + radius - cs }, -- right top
			{ x + radius, y - radius + cs }, -- right bottom
			{ x + radius - cs, y - radius }, -- bottom right
			{ x - radius + cs, y - radius }, -- bottom left
			{ x - radius, y - radius + cs }, -- left bottom
			{ x - radius, y + radius - cs }, -- left top
		}

		-- Pre-calculate all 8 inner vertices (octagon corners)
		local coords2 = {
			{ x - centerOffset + cs2, y + centerOffset }, -- top left
			{ x + centerOffset - cs2, y + centerOffset }, -- top right
			{ x + centerOffset, y + centerOffset - cs2 }, -- right top
			{ x + centerOffset, y - centerOffset + cs2 }, -- right bottom
			{ x + centerOffset - cs2, y - centerOffset }, -- bottom right
			{ x - centerOffset + cs2, y - centerOffset }, -- bottom left
			{ x - centerOffset, y - centerOffset + cs2 }, -- left bottom
			{ x - centerOffset, y + centerOffset - cs2 }, -- left top
		}

		-- Draw 8 quads connecting outer to inner octagon
		for i = 1, 8 do
			local i2 = (i >= 8 and 1 or i + 1)
			local outer1, outer2 = coords[i], coords[i2]
			local inner1, inner2 = coords2[i], coords2[i2]

			gl.Color(color2)
			gl.Vertex(outer1[1], outer1[2], 0)
			gl.Vertex(outer2[1], outer2[2], 0)
			gl.Color(color1)
			gl.Vertex(inner2[1], inner2[2], 0)
			gl.Vertex(inner1[1], inner1[2], 0)
		end
	end
	gl.BeginEnd(GL.QUADS, DrawRectRoundCircle, x, y, radius, cs, centerOffset, color1, color2)
end

---Draws a filled circle.
---@param x number
---@param z number
---@param radius number
---@param sides integer Number of outside vertices
---@param color1 rgba Center color
---@param color2 rgba? Edge color
WG.FlowUI.Draw.Circle = function(x, z, radius, sides, color1, color2)
	local function DrawCircle(x, z, radius, sides, color1, color2)
		if not color2 then
			color2 = color1
		end

		-- Pre-calculate the angle increment between vertices
		local sideAngle = (mathPi * 2) / sides

		gl.Color(color1)
		gl.Vertex(x, z, 0)
		if color2 then
			gl.Color(color2)
		end

		-- Pre-calculate all vertex positions to avoid redundant trig in loop
		for i = 1, sides + 1 do
			local angle = i * sideAngle
			local cx = x + (radius * math.cos(angle))
			local cz = z + (radius * math.sin(angle))
			gl.Vertex(cx, cz, 0)
		end
	end
	gl.BeginEnd(GL.TRIANGLE_FAN, DrawCircle, x, 0, z, radius, sides, color1, color2)
end

---Draws a complete standardized UI element: border, tiled background, and gloss on
---the top and bottom.
---@param px number Left
---@param py number Bottom
---@param sx number Right
---@param sy number Top
---@param tl number? Enable the top-left chamfered corner. Defaults to `1`
---@param tr number? Enable the top-right chamfered corner. Defaults to `1`
---@param br number? Enable the bottom-right chamfered corner. Defaults to `1`
---@param bl number? Enable the bottom-left chamfered corner. Defaults to `1`
---@param ptl number? Inner padding multiplier for the top-left corner. Defaults to `1`;
---set to `0` when attaching this element to another so only one of the two pads.
---@param ptr number? Inner padding multiplier for the top-right corner
---@param pbr number? Inner padding multiplier for the bottom-right corner
---@param pbl number? Inner padding multiplier for the bottom-left corner
---@param opacity number? Defaults to the `ui_opacity` setting
---@param color1 rgba? Alpha overrides `opacity`
---@param color2 rgba?
---@param bgpadding number? Custom border size
---@param opaque boolean? Draw without transparency
---@param skew SkewParams? Omit for a plain rectangle; supplied, the element is drawn trapezoidal
WG.FlowUI.Draw.Element = function(
	px,
	py,
	sx,
	sy,
	tl,
	tr,
	br,
	bl,
	ptl,
	ptr,
	pbr,
	pbl,
	opacity,
	color1,
	color2,
	bgpadding,
	opaque,
	skew
)
	local opacity = mathMin(1, opacity or WG.FlowUI.opacity)
	local color1 = color1 or { 0.04, 0.04, 0.04, opacity }
	local color2 = color2 or { 1, 1, 1, opacity * 0.1 }
	if opaque then
		color2 = { 0.12, 0.12, 0.12, 1 }
	end
	local ui_scale = WG.FlowUI.scale
	local bgpadding = bgpadding or WG.FlowUI.elementPadding
	local cs = WG.FlowUI.elementCorner * (bgpadding / WG.FlowUI.elementPadding)
	local glossMult = 2.3
	local tileopacity = WG.FlowUI.tileOpacity
	local bgtexSize = WG.FlowUI.tileSize

	local tl = tl or 1
	local tr = tr or 1
	local br = br or 1
	local bl = bl or 1

	local pxPad = bgpadding * (px > 0 and 1 or 0) * (pbl or 1)
	local pyPad = bgpadding * (py > 0 and 1 or 0) * (pbr or 1)
	local sxPad = bgpadding * (sx < WG.FlowUI.vsx and 1 or 0) * (ptr or 1)
	local syPad = bgpadding * (sy < WG.FlowUI.vsy and 1 or 0) * (ptl or 1)

	local glossHeight = mathFloor(0.02 * WG.FlowUI.vsy * ui_scale)
	local doBottomFx = (sy - py - syPad - syPad) > (glossHeight * 2.3)

	-- Use RectRoundQuad (supports trapezoidal skew) when skew is provided, else RectRound.
	-- Each sub-layer follows the outer trapezoid's edge slope by computing corner offsets
	-- from the sub-layer's absolute y-position within the outer element:
	--   tlx = (sy - lsy) * slopeL   (horizontal shift at sub-layer top)
	--   blx = (sy - lpy) * slopeL   (horizontal shift at sub-layer bottom)
	-- This keeps every sub-layer's sides parallel to and inset from the outer trapezoid.
	local drawR, paddingSkew
	if skew then
		local H = sy - py
		local slopeL = ((skew.blx or 0) - (skew.tlx or 0)) / H
		local slopeR = ((skew.brx or 0) - (skew.trx or 0)) / H
		-- Pre-compute skew for the padded inner sub-rect used by layers 9-11:
		--   inner rect top y = sy - syPad  →  tlx = syPad * slopeL
		--   inner rect bottom y = py + pyPad  →  blx = (H - pyPad) * slopeL
		paddingSkew = {
			tlx = syPad * slopeL,
			blx = (H - pyPad) * slopeL,
			trx = syPad * slopeR,
			brx = (H - pyPad) * slopeR,
		}
		drawR = function(lpx, lpy, lsx, lsy, cSize, ctL, ctR, cbR, cbL, col1, col2)
			WG.FlowUI.Draw.RectRoundQuad(lpx, lpy, lsx, lsy, cSize, ctL, ctR, cbR, cbL, col1, col2, {
				tlx = (sy - lsy) * slopeL,
				blx = (sy - lpy) * slopeL,
				trx = (sy - lsy) * slopeR,
				brx = (sy - lpy) * slopeR,
			})
		end
	else
		drawR = WG.FlowUI.Draw.RectRound
	end

	gl.Texture(false)

	-- Layer 1: Outer border (background)
	drawR(
		px,
		py,
		sx,
		sy,
		cs,
		tl,
		tr,
		br,
		bl,
		{ color1[1], color1[2], color1[3], opaque and 1 or color1[4] },
		{ color1[1], color1[2], color1[3], opaque and 1 or color1[4] }
	)

	-- Layer 2: Main element with gradient (replaces the old "element" layer)
	cs = cs * 0.6
	local elemAlpha = opaque and opacity or color2[4] * 1.25
	drawR(
		px + pxPad,
		py + pyPad,
		sx - sxPad,
		sy - syPad,
		cs,
		tl,
		tr,
		br,
		bl,
		{ color2[1] * 0.33, color2[2] * 0.33, color2[3] * 0.33, elemAlpha },
		{ color2[1], color2[2], color2[3], elemAlpha }
	)

	-- Layer 3: Single combined inner layer (merges the two overlapping "inner darkening" layers)
	-- This creates the subtle inner border effect more efficiently
	local innerPad = 1.5 -- averaged from the old pad2 values
	local innerAlpha = opaque and 1 or color1[4] * 0.13
	local innerBrightness = opaque and 0.10 or 0
	drawR(
		px + pxPad + innerPad,
		py + pyPad + innerPad,
		sx - sxPad - innerPad,
		sy - syPad - innerPad,
		cs * 0.5,
		tl,
		tr,
		br,
		bl,
		{
			color1[1] + (innerBrightness * 0.7),
			color1[2] + (innerBrightness * 0.7),
			color1[3] + (innerBrightness * 0.7),
			innerAlpha,
		},
		{ color1[1] + innerBrightness, color1[2] + innerBrightness, color1[3] + innerBrightness, innerAlpha }
	)

	-- Layer 4: Bottom darkening gradient (only if element is tall enough)
	if doBottomFx then
		local c = opaque and 0.06 or 0
		local c2 = opaque and 0.12 or 0
		drawR(
			px + pxPad + 2,
			py + 2,
			sx - sxPad - 2,
			py + ((sy - py) * 0.75),
			cs * 1.66,
			0,
			0,
			br,
			bl,
			{ c, c, c, opaque and 1 or 0.05 * glossMult },
			{ c2, c2, c2, opaque and 1 or 0 }
		)
	end

	-- Layer 5: Top gloss highlight
	local glossTopAlpha = opaque and 1 or 0.07 * glossMult
	local glossTopC = opaque and 0.12 * glossMult or 1
	drawR(
		px + pxPad + 1,
		sy - syPad - 1 - glossHeight,
		sx - sxPad - 1,
		sy - syPad - 1,
		cs * 0.5,
		tl,
		tr,
		0,
		0,
		{ 0.12, 0.12, 0.12, opaque and 1 or 0 },
		{ glossTopC, glossTopC, glossTopC, glossTopAlpha }
	)

	-- Layer 6: Bottom gloss highlight (only if element is tall enough)
	if doBottomFx then
		local glossBotAlpha = opaque and 1 or 0.03 * glossMult
		local glossBotC = opaque and 0.05 * glossMult or 1
		drawR(
			px + pxPad + 1,
			py + pyPad + 1,
			sx - sxPad - 1,
			py + pyPad + glossHeight,
			cs,
			0,
			0,
			br,
			bl,
			{ glossBotC, glossBotC, glossBotC, glossBotAlpha },
			{ 0.06, 0.06, 0.06, opaque and 1 or 0 }
		)
	end

	-- Layer 7: Top edge highlight (only if there's padding)
	if syPad > 0 then
		local edgeTopAlpha = opaque and 1 or 0.04 * glossMult
		local edgeTopC = opaque and 0.33 or 1
		drawR(
			px + pxPad + 1,
			sy - syPad - (cs * 2.5),
			sx - sxPad - 1,
			sy - syPad - 1,
			cs,
			tl,
			tr,
			0,
			0,
			{ 0.24, 0.24, 0.24, opaque and 1 or 0 },
			{ edgeTopC, edgeTopC, edgeTopC, edgeTopAlpha }
		)
	end

	-- Layer 8: Bottom edge highlight (only if there's padding)
	if pyPad > 0 then
		local edgeBotAlpha = opaque and 1 or 0.02 * glossMult
		local edgeBotC = opaque and 0.15 or 1
		drawR(
			px + pxPad + 1,
			py + pyPad + 1,
			sx - sxPad - 1,
			py + pyPad + (cs * 2),
			cs,
			0,
			0,
			br,
			bl,
			{ edgeBotC, edgeBotC, edgeBotC, edgeBotAlpha },
			{ 0.13, 0.13, 0.13, opaque and 1 or 0 }
		)
	end

	-- Layer 9: Background tile texture
	if tileopacity > 0 then
		gl.Color(1, 1, 1, tileopacity * (opaque and 1.33 or 1))
		if skew then
			WG.FlowUI.Draw.TexturedRectRoundQuad(
				px + pxPad,
				py + pyPad,
				sx - sxPad,
				sy - syPad,
				cs,
				tl,
				tr,
				br,
				bl,
				bgtexSize,
				(px + pxPad) / WG.FlowUI.vsx / bgtexSize,
				(py + pyPad) / WG.FlowUI.vsy / bgtexSize,
				"luaui/images/backgroundtile.png",
				paddingSkew
			)
		else
			WG.FlowUI.Draw.TexturedRectRound(
				px + pxPad,
				py + pyPad,
				sx - sxPad,
				sy - syPad,
				cs,
				tl,
				tr,
				br,
				bl,
				bgtexSize,
				(px + pxPad) / WG.FlowUI.vsx / bgtexSize,
				(py + pyPad) / WG.FlowUI.vsy / bgtexSize,
				"luaui/images/backgroundtile.png"
			)
		end
	end

	-- Layers 10 & 11: White feathered inner outline
	-- Layer 10: White feathered inner outline
	local outlineWidth10 = 2
	local outlineAlpha10 = opaque and 0.2 or 0.11
	if skew then
		WG.FlowUI.Draw.RectRoundOutlineQuad(
			px + pxPad,
			py + pyPad,
			sx - sxPad,
			sy - syPad,
			cs,
			outlineWidth10,
			tl,
			tr,
			br,
			bl,
			{ 1, 1, 1, outlineAlpha10 },
			{ 1, 1, 1, 0 },
			paddingSkew
		)
	else
		WG.FlowUI.Draw.RectRoundOutline(
			px + pxPad,
			py + pyPad,
			sx - sxPad,
			sy - syPad,
			cs,
			outlineWidth10,
			tl,
			tr,
			br,
			bl,
			{ 1, 1, 1, outlineAlpha10 },
			{ 1, 1, 1, 0 }
		)
	end

	-- Layer 11: White feathered inner outline glow
	local outlineWidth11 = 16
	local outlineAlpha11 = opaque and 0.08 or 0.04
	if skew then
		WG.FlowUI.Draw.RectRoundOutlineQuad(
			px + pxPad,
			py + pyPad,
			sx - sxPad,
			sy - syPad,
			cs,
			outlineWidth11,
			tl,
			tr,
			br,
			bl,
			{ 1, 1, 1, outlineAlpha11 },
			{ 1, 1, 1, 0 },
			paddingSkew
		)
	else
		WG.FlowUI.Draw.RectRoundOutline(
			px + pxPad,
			py + pyPad,
			sx - sxPad,
			sy - syPad,
			cs,
			outlineWidth11,
			tl,
			tr,
			br,
			bl,
			{ 1, 1, 1, outlineAlpha11 },
			{ 1, 1, 1, 0 }
		)
	end
end

--[[
	Button
		draw a complete standardized ui element having: border, tiled background, gloss on top and bottom
	params
		px, py, sx, sy = left, bottom, right, top
	optional
		tl, tr, br, bl = enable/disable corners for TopLeft, TopRight, BottomRight, BottomLeft (default: 1)
		ptl, ptr, pbr, pbl = inner padding multiplier (default: 1) (set to 0 when you want to attach this ui element to another element so there is only padding done by one of the 2 elements)
		opacity = (default: ui_opacity springsetting)
		color1, color2 = (color1[4] alpha value overrides opacity define above)
		bgpadding = custom border size
]]
local function DrawButtonResolved(px, py, sx, sy, data)
	local glossHeight = mathFloor((sy - py) * 0.4)
	local cs = data.bgpadding * 1.6

	-- Layer 1: Background with gradient
	WG.FlowUI.Draw.RectRound(
		px,
		py,
		sx,
		sy,
		cs,
		data.tl,
		data.tr,
		data.br,
		data.bl,
		{ data.c1r, data.c1g, data.c1b, data.c1a },
		{ data.c2r, data.c2g, data.c2b, data.c2a }
	)

	-- Layer 2: Combined top gloss (merges the old top edge highlight + top half gloss + top extended gloss)
	-- Alpha values tuned to match original brightness from overlapping layers
	local topGlossAlpha = 0.18 * data.glossMult
	WG.FlowUI.Draw.RectRound(
		px + data.pxPad,
		sy - data.syPad - glossHeight,
		sx - data.sxPad,
		sy - data.syPad,
		data.bgpadding,
		data.tl,
		data.tr,
		0,
		0,
		{ 1, 1, 1, 0 },
		{ 1, 1, 1, topGlossAlpha }
	)

	-- -- Layer 3: Enhanced top edge highlight (thin bright edge at the very top)
	-- WG.FlowUI.Draw.RectRound(px + pxPad, sy - syPad - (bgpadding*2.5), sx - sxPad, sy - syPad, bgpadding, tl, tr, 0, 0,
	-- 	{ 1, 1, 1, 0 },
	-- 	{ 1, 1, 1, 0.08 * glossMult })

	-- Layer 4: Combined bottom gloss (merges the three overlapping bottom gloss layers)
	-- Alpha values tuned to match original brightness from overlapping layers
	local bottomGlossAlpha = 0.075 * data.glossMult
	WG.FlowUI.Draw.RectRound(
		px + data.pxPad,
		py + data.pyPad,
		sx - data.sxPad,
		py + data.pyPad + glossHeight,
		data.bgpadding,
		0,
		0,
		data.br,
		data.bl,
		{ 1, 1, 1, bottomGlossAlpha },
		{ 1, 1, 1, 0 }
	)

	-- -- Layer 5: Bottom edge highlight (thin edge at the very bottom)
	-- WG.FlowUI.Draw.RectRound(px + pxPad, py + pyPad, sx - sxPad, py + pyPad + (bgpadding*2), bgpadding, 0, 0, br, bl,
	-- 	{ 1, 1, 1, 0.04 * glossMult },
	-- 	{ 1, 1, 1, 0 })

	-- Layer 6: White feathered inner outline glow
	local outlineWidth = 7
	-- Button shares Element's body chunk but never had Element's `opaque`
	-- parameter (upstream bug): the global read was always nil/falsy. Pin it.
	local opaque = false
	local outlineAlpha = opaque and 0.12 or 0.06
	WG.FlowUI.Draw.RectRoundOutline(
		px + data.pxPad,
		py + data.pyPad,
		sx - data.sxPad,
		sy - data.syPad,
		cs,
		outlineWidth,
		data.tl,
		data.tr,
		data.br,
		data.bl,
		{ 1, 1, 1, outlineAlpha },
		{ 1, 1, 1, 0 }
	)
end

local BUTTON_CACHE_MAX_LISTS = 256
local BUTTON_CACHE_MAX_CANDIDATES = 256
local BUTTON_CACHE_ADMISSION_USES = 3
local BUTTON_CACHE_COMPILE_BUDGET = 16
---@type table
local buttonDisplayListCache = {
	records = {},
	candidates = {},
	pending = {},
	pendingHead = 1,
	pendingTail = 0,
	recordCount = 0,
	lists = {},
}
local buttonCacheCandidateCount = 0
local buttonDrawScratch = {}

local function ButtonRecordsEqual(a, b)
	return a.width == b.width
		and a.height == b.height
		and a.cornerMask == b.cornerMask
		and a.pxPad == b.pxPad
		and a.pyPad == b.pyPad
		and a.sxPad == b.sxPad
		and a.syPad == b.syPad
		and a.bgpadding == b.bgpadding
		and a.glossMult == b.glossMult
		and a.c1r == b.c1r
		and a.c1g == b.c1g
		and a.c1b == b.c1b
		and a.c1a == b.c1a
		and a.c2r == b.c2r
		and a.c2g == b.c2g
		and a.c2b == b.c2b
		and a.c2a == b.c2a
end

local function GetButtonStyleHash(data)
	local value = data.cornerMask * 3 + data.pxPad * 5 + data.pyPad * 7 + data.sxPad * 11 + data.syPad * 13
	value = value + data.bgpadding * 17 + data.glossMult * 19
	value = value + data.c1r * 23 + data.c1g * 29 + data.c1b * 31 + data.c1a * 37
	value = value + data.c2r * 41 + data.c2g * 43 + data.c2b * 47 + data.c2a * 53
	return mathFloor(math.abs(value * 1000)) % 1021
end

local function CopyButtonRecord(data)
	return {
		width = data.width,
		height = data.height,
		cornerMask = data.cornerMask,
		tl = data.tl,
		tr = data.tr,
		br = data.br,
		bl = data.bl,
		pxPad = data.pxPad,
		pyPad = data.pyPad,
		sxPad = data.sxPad,
		syPad = data.syPad,
		bgpadding = data.bgpadding,
		glossMult = data.glossMult,
		c1r = data.c1r,
		c1g = data.c1g,
		c1b = data.c1b,
		c1a = data.c1a,
		c2r = data.c2r,
		c2g = data.c2g,
		c2b = data.c2b,
		c2a = data.c2a,
	}
end

local function GetButtonCacheBucket(records, data, styleHash, create)
	local widthCache = records[data.width]
	local heightCache = widthCache and widthCache[data.height]
	local bucket = heightCache and heightCache[styleHash]
	if bucket or not create then
		return bucket
	end
	if not widthCache then
		widthCache = {}
		records[data.width] = widthCache
	end
	if not heightCache then
		heightCache = {}
		widthCache[data.height] = heightCache
	end
	bucket = {}
	heightCache[styleHash] = bucket
	return bucket
end

local function FindButtonCacheRecord(records, data, styleHash)
	local bucket = GetButtonCacheBucket(records, data, styleHash, false)
	if bucket then
		for i = 1, #bucket do
			if ButtonRecordsEqual(bucket[i], data) then
				return bucket[i], bucket, i
			end
		end
	end
	return nil
end

local function GetButtonCacheRecord(data)
	local cache = buttonDisplayListCache
	local styleHash = GetButtonStyleHash(data)
	local record = FindButtonCacheRecord(cache.records, data, styleHash)
	if record then
		return record
	end
	if cache.recordCount >= BUTTON_CACHE_MAX_LISTS then
		return nil
	end

	local candidate, candidateBucket, candidateIndex = FindButtonCacheRecord(cache.candidates, data, styleHash)
	if not candidate then
		if buttonCacheCandidateCount >= BUTTON_CACHE_MAX_CANDIDATES then
			cache.candidates = {}
			buttonCacheCandidateCount = 0
		end
		candidate = CopyButtonRecord(data)
		candidate.uses = 1
		candidateBucket = GetButtonCacheBucket(cache.candidates, data, styleHash, true)
		candidateBucket[#candidateBucket + 1] = candidate
		buttonCacheCandidateCount = buttonCacheCandidateCount + 1
		return nil
	end
	if not candidateBucket or not candidateIndex then
		return nil
	end
	candidate.uses = candidate.uses + 1
	if candidate.uses < BUTTON_CACHE_ADMISSION_USES then
		return nil
	end

	candidateBucket[candidateIndex] = candidateBucket[#candidateBucket]
	candidateBucket[#candidateBucket] = nil
	buttonCacheCandidateCount = buttonCacheCandidateCount - 1
	record = candidate
	local bucket = GetButtonCacheBucket(cache.records, data, styleHash, true)
	bucket[#bucket + 1] = record
	cache.recordCount = cache.recordCount + 1
	cache.pendingTail = cache.pendingTail + 1
	cache.pending[cache.pendingTail] = record
	return record
end

local buttonCacheCompileRecord
local function RecordButtonDisplayList()
	local record = buttonCacheCompileRecord
	if not record then
		return
	end
	DrawButtonResolved(0, 0, record.width, record.height, record)
end

CompileButtonDisplayListCache = function()
	local cache = buttonDisplayListCache
	local compiled = 0
	while cache.pendingHead <= cache.pendingTail and compiled < BUTTON_CACHE_COMPILE_BUDGET do
		local record = cache.pending[cache.pendingHead]
		cache.pending[cache.pendingHead] = nil
		cache.pendingHead = cache.pendingHead + 1
		buttonCacheCompileRecord = record
		local list = gl.CreateList(RecordButtonDisplayList)
		buttonCacheCompileRecord = nil
		if list then
			record.list = list
			cache.lists[#cache.lists + 1] = list
		end
		compiled = compiled + 1
	end

	if cache.pendingHead > cache.pendingTail then
		cache.pending = {}
		cache.pendingHead = 1
		cache.pendingTail = 0
	end
end

ResetButtonDisplayListCache = function()
	local cache = buttonDisplayListCache
	cache.records = {}
	cache.candidates = {}
	cache.pending = {}
	cache.pendingHead = 1
	cache.pendingTail = 0
	cache.recordCount = 0
	buttonCacheCandidateCount = 0
	buttonCacheCompileRecord = nil
	buttonDrawScratch = {}
end

DeleteButtonDisplayListCache = function()
	local cache = buttonDisplayListCache
	for i = 1, #cache.lists do
		gl.DeleteList(cache.lists[i])
	end
	ResetButtonDisplayListCache()
	cache.lists = {}
end

---Draws a standardized button: border, tiled background, and gloss on the top and
---bottom. Repeated identical draws are served from a display list cache.
---@param px number Left
---@param py number Bottom
---@param sx number Right
---@param sy number Top
---@param tl number? Enable the top-left chamfered corner. Defaults to `1`
---@param tr number? Enable the top-right chamfered corner. Defaults to `1`
---@param br number? Enable the bottom-right chamfered corner. Defaults to `1`
---@param bl number? Enable the bottom-left chamfered corner. Defaults to `1`
---@param ptl number? Inner padding multiplier for the top-left corner. Defaults to `1`;
---set to `0` when attaching this button to another element so only one of the two pads.
---@param ptr number? Inner padding multiplier for the top-right corner
---@param pbr number? Inner padding multiplier for the bottom-right corner
---@param pbl number? Inner padding multiplier for the bottom-left corner
---@param opacity number? Defaults to `1`
---@param color1 rgba? Alpha overrides `opacity`
---@param color2 rgba?
---@param bgpadding number? Custom border size
---@param glossMult number? Scales the gloss brightness. Defaults to `1`
WG.FlowUI.Draw.Button = function(
	px,
	py,
	sx,
	sy,
	tl,
	tr,
	br,
	bl,
	ptl,
	ptr,
	pbr,
	pbl,
	opacity,
	color1,
	color2,
	bgpadding,
	glossMult
)
	local width = sx - px
	local height = sy - py
	local resolvedOpacity = opacity or 1
	local resolvedBgpadding = mathFloor(bgpadding or WG.FlowUI.buttonPadding * 0.5)
	local resolvedGlossMult = (1 + (2 - (resolvedOpacity * 1.5))) * (glossMult or 1)
	local resolvedTl = tl == 0 and 0 or 1
	local resolvedTr = tr == 0 and 0 or 1
	local resolvedBr = br == 0 and 0 or 1
	local resolvedBl = bl == 0 and 0 or 1
	local data = buttonDrawScratch
	data.width = width
	data.height = height
	data.cornerMask = resolvedTl * 8 + resolvedTr * 4 + resolvedBr * 2 + resolvedBl
	data.tl = resolvedTl
	data.tr = resolvedTr
	data.br = resolvedBr
	data.bl = resolvedBl
	data.pxPad = resolvedBgpadding * (px > 0 and 1 or 0) * (pbl or 1)
	data.pyPad = resolvedBgpadding * (py > 0 and 1 or 0) * (pbr or 1)
	data.sxPad = resolvedBgpadding * (sx < WG.FlowUI.vsx and 1 or 0) * (ptr or 1)
	data.syPad = resolvedBgpadding * (sy < WG.FlowUI.vsy and 1 or 0) * (ptl or 1)
	data.bgpadding = resolvedBgpadding
	data.glossMult = resolvedGlossMult
	data.c1r = color1 and color1[1] or 0
	data.c1g = color1 and color1[2] or 0
	data.c1b = color1 and color1[3] or 0
	data.c1a = color1 and color1[4] or resolvedOpacity
	data.c2r = color2 and color2[1] or 1
	data.c2g = color2 and color2[2] or 1
	data.c2b = color2 and color2[3] or 1
	data.c2a = color2 and color2[4] or resolvedOpacity * 0.1

	local valid = width > 0
		and height > 0
		and width == width
		and height == height
		and data.pxPad == data.pxPad
		and data.pyPad == data.pyPad
		and data.sxPad == data.sxPad
		and data.syPad == data.syPad
		and resolvedBgpadding == resolvedBgpadding
		and resolvedGlossMult == resolvedGlossMult
		and data.c1r == data.c1r
		and data.c1g == data.c1g
		and data.c1b == data.c1b
		and data.c1a == data.c1a
		and data.c2r == data.c2r
		and data.c2g == data.c2g
		and data.c2b == data.c2b
		and data.c2a == data.c2a
	if not valid then
		DrawButtonResolved(px, py, sx, sy, data)
		return
	end

	local record = GetButtonCacheRecord(data)
	if record and record.list then
		gl.PushMatrix()
		gl.Translate(px, py, 0)
		gl.CallList(record.list)
		gl.PopMatrix()
	else
		DrawButtonResolved(px, py, sx, sy, data)
	end
end

---Draws a textured rectangle with chopped off corners, using the currently bound
---texture. Broken out of `Unit` so the same icon style can be drawn elsewhere.
---@param px number Left
---@param py number Bottom
---@param sx number Right
---@param sy number Top
---@param cs number? Corner size
---@param tl number? Enable the top-left chamfered corner. Defaults to `1`
---@param tr number? Enable the top-right chamfered corner. Defaults to `1`
---@param br number? Enable the bottom-right chamfered corner. Defaults to `1`
---@param bl number? Enable the bottom-left chamfered corner. Defaults to `1`
---@param offset number? Texture inset, to zoom the image inside the rectangle
WG.FlowUI.Draw.TexRectRound = function(px, py, sx, sy, cs, tl, tr, br, bl, offset)
	if sx <= px or sy <= py or px ~= px or py ~= py or sx ~= sx or sy ~= sy or cs ~= cs or offset ~= offset then
		return
	end

	-- Pre-calculate invariant values (avoids redundant per-vertex calculations)
	local height = sy - py
	local width = sx - px
	local invHeight = 1 / height
	local invWidth = 1 / width
	local offsetHalf = offset * 0.5
	local offsetScale = 1 - offset

	local function drawTexCoordVertex(x, y)
		local xNorm = (x - px) * invWidth -- Normalized x position [0,1]
		local yNorm = (y - py) * invHeight -- Normalized y position [0,1]
		local xc = offsetHalf + xNorm * offsetScale
		local yc = 1 - offsetHalf - yNorm * offsetScale
		gl.TexCoord(xc, yc)
		gl.Vertex(x, y, 0)
	end

	-- mid section
	drawTexCoordVertex(px + cs, py)
	drawTexCoordVertex(sx - cs, py)
	drawTexCoordVertex(sx - cs, sy)
	drawTexCoordVertex(px + cs, sy)

	-- left side
	drawTexCoordVertex(px, py + cs)
	drawTexCoordVertex(px + cs, py + cs)
	drawTexCoordVertex(px + cs, sy - cs)
	drawTexCoordVertex(px, sy - cs)

	-- right side
	drawTexCoordVertex(sx, py + cs)
	drawTexCoordVertex(sx - cs, py + cs)
	drawTexCoordVertex(sx - cs, sy - cs)
	drawTexCoordVertex(sx, sy - cs)

	-- bottom left
	if bl ~= nil and bl == 0 then
		drawTexCoordVertex(px, py)
	else
		drawTexCoordVertex(px + cs, py)
	end
	drawTexCoordVertex(px + cs, py)
	drawTexCoordVertex(px + cs, py + cs)
	drawTexCoordVertex(px, py + cs)
	-- bottom right
	if br ~= nil and br == 0 then
		drawTexCoordVertex(sx, py)
	else
		drawTexCoordVertex(sx - cs, py)
	end
	drawTexCoordVertex(sx - cs, py)
	drawTexCoordVertex(sx - cs, py + cs)
	drawTexCoordVertex(sx, py + cs)
	-- top left
	if tl ~= nil and tl == 0 then
		drawTexCoordVertex(px, sy)
	else
		drawTexCoordVertex(px + cs, sy)
	end
	drawTexCoordVertex(px + cs, sy)
	drawTexCoordVertex(px + cs, sy - cs)
	drawTexCoordVertex(px, sy - cs)
	-- top right
	if tr ~= nil and tr == 0 then
		drawTexCoordVertex(sx, sy)
	else
		drawTexCoordVertex(sx - cs, sy)
	end
	drawTexCoordVertex(sx - cs, sy)
	drawTexCoordVertex(sx - cs, sy - cs)
	drawTexCoordVertex(sx, sy - cs)
end

---Draws a rectangular outline with feathered edges and chopped off corners.
---@param px number Left
---@param py number Bottom
---@param sx number Right
---@param sy number Top
---@param cs number Corner size
---@param outlineWidth number Width of the outline and its feather
---@param tl number? Enable the top-left chamfered corner. Defaults to `1`
---@param tr number? Enable the top-right chamfered corner. Defaults to `1`
---@param br number? Enable the bottom-right chamfered corner. Defaults to `1`
---@param bl number? Enable the bottom-left chamfered corner. Defaults to `1`
---@param outerColor rgba Color at the outside edge
---@param innerColor rgba Color at the inside edge
WG.FlowUI.Draw.RectRoundOutline = function(px, py, sx, sy, cs, outlineWidth, tl, tr, br, bl, outerColor, innerColor)
	local function DrawRectRoundOutline(px, py, sx, sy, cs, outlineWidth, tl, tr, br, bl, outerColor, innerColor)
		local tl = tl or 1
		local tr = tr or 1
		local br = br or 1
		local bl = bl or 1

		-- Outer rectangle coordinates
		local ox1, oy1, ox2, oy2 = px, py, sx, sy
		-- Inner rectangle coordinates
		local ix1, iy1, ix2, iy2 = px + outlineWidth, py + outlineWidth, sx - outlineWidth, sy - outlineWidth

		-- Ensure inner rectangle is valid
		if ix1 >= ix2 or iy1 >= iy2 then
			-- If outline is too wide, just draw a solid rectangle
			WG.FlowUI.Draw.RectRound(px, py, sx, sy, cs, tl, tr, br, bl, outerColor)
			return
		end

		-- Offsetting a 45-degree chamfer edge inward by outlineWidth shifts it by outlineWidth * sqrt(2)
		-- along each axis, so the inner chamfer only shrinks by outlineWidth * (2 - sqrt(2)).
		-- This keeps the diagonal part of the outline as thick as the straight sides.
		local innerCs = mathMax(0, cs - outlineWidth * 0.5857864376) -- 2 - sqrt(2)
		innerCs = mathMin(innerCs, (ix2 - ix1) * 0.5, (iy2 - iy1) * 0.5)

		-- Draw the outline by drawing quads between outer and inner rectangles

		-- Mid section (top and bottom strips)
		-- Top strip
		gl.Color(outerColor)
		gl.Vertex(ox1 + cs, oy2, 0)
		gl.Vertex(ox2 - cs, oy2, 0)
		gl.Color(innerColor)
		gl.Vertex(ix2 - innerCs, iy2, 0)
		gl.Vertex(ix1 + innerCs, iy2, 0)

		-- Bottom strip
		gl.Color(innerColor)
		gl.Vertex(ix1 + innerCs, iy1, 0)
		gl.Vertex(ix2 - innerCs, iy1, 0)
		gl.Color(outerColor)
		gl.Vertex(ox2 - cs, oy1, 0)
		gl.Vertex(ox1 + cs, oy1, 0)

		-- Left and right strips
		-- Left strip
		gl.Color(outerColor)
		gl.Vertex(ox1, oy1 + cs, 0)
		gl.Vertex(ox1, oy2 - cs, 0)
		gl.Color(innerColor)
		gl.Vertex(ix1, iy2 - innerCs, 0)
		gl.Vertex(ix1, iy1 + innerCs, 0)

		-- Right strip
		gl.Color(innerColor)
		gl.Vertex(ix2, iy1 + innerCs, 0)
		gl.Vertex(ix2, iy2 - innerCs, 0)
		gl.Color(outerColor)
		gl.Vertex(ox2, oy2 - cs, 0)
		gl.Vertex(ox2, oy1 + cs, 0)

		-- Corner pieces
		-- Bottom left corner
		if bl == 1 then
			gl.Color(outerColor)
			gl.Vertex(ox1 + cs, oy1, 0)
			gl.Vertex(ox1, oy1 + cs, 0)
			gl.Color(innerColor)
			gl.Vertex(ix1, iy1 + innerCs, 0)
			gl.Vertex(ix1 + innerCs, iy1, 0)
		else
			gl.Color(outerColor)
			gl.Vertex(ox1, oy1, 0)
			gl.Vertex(ox1, oy1 + cs, 0)
			gl.Color(innerColor)
			gl.Vertex(ix1, iy1 + innerCs, 0)
			gl.Vertex(ix1, iy1, 0)
		end

		-- Bottom right corner
		if br == 1 then
			gl.Color(innerColor)
			gl.Vertex(ix2 - innerCs, iy1, 0)
			gl.Vertex(ix2, iy1 + innerCs, 0)
			gl.Color(outerColor)
			gl.Vertex(ox2, oy1 + cs, 0)
			gl.Vertex(ox2 - cs, oy1, 0)
		else
			gl.Color(innerColor)
			gl.Vertex(ix2, iy1, 0)
			gl.Vertex(ix2, iy1 + innerCs, 0)
			gl.Color(outerColor)
			gl.Vertex(ox2, oy1 + cs, 0)
			gl.Vertex(ox2, oy1, 0)
		end

		-- Top left corner
		if tl == 1 then
			gl.Color(innerColor)
			gl.Vertex(ix1, iy2 - innerCs, 0)
			gl.Vertex(ix1 + innerCs, iy2, 0)
			gl.Color(outerColor)
			gl.Vertex(ox1 + cs, oy2, 0)
			gl.Vertex(ox1, oy2 - cs, 0)
		else
			gl.Color(innerColor)
			gl.Vertex(ix1, iy2, 0)
			gl.Vertex(ix1, iy2 - innerCs, 0)
			gl.Color(outerColor)
			gl.Vertex(ox1, oy2 - cs, 0)
			gl.Vertex(ox1, oy2, 0)
		end

		-- Top right corner
		if tr == 1 then
			gl.Color(outerColor)
			gl.Vertex(ox2 - cs, oy2, 0)
			gl.Vertex(ox2, oy2 - cs, 0)
			gl.Color(innerColor)
			gl.Vertex(ix2, iy2 - innerCs, 0)
			gl.Vertex(ix2 - innerCs, iy2, 0)
		else
			gl.Color(outerColor)
			gl.Vertex(ox2, oy2, 0)
			gl.Vertex(ox2, oy2 - cs, 0)
			gl.Color(innerColor)
			gl.Vertex(ix2, iy2 - innerCs, 0)
			gl.Vertex(ix2, iy2, 0)
		end
	end
	gl.BeginEnd(
		GL.QUADS,
		DrawRectRoundOutline,
		px,
		py,
		sx,
		sy,
		cs,
		outlineWidth,
		tl,
		tr,
		br,
		bl,
		outerColor,
		innerColor
	)
end

---As `RectRoundOutline`, but supports a skew table for trapezoidal shapes.
---@param px number Left
---@param py number Bottom
---@param sx number Right
---@param sy number Top
---@param cs number Corner size
---@param outlineWidth number Width of the outline and its feather
---@param tl number? Enable the top-left chamfered corner. Defaults to `1`
---@param tr number? Enable the top-right chamfered corner. Defaults to `1`
---@param br number? Enable the bottom-right chamfered corner. Defaults to `1`
---@param bl number? Enable the bottom-left chamfered corner. Defaults to `1`
---@param outerColor rgba Color at the outside edge
---@param innerColor rgba Color at the inside edge
---@param skew SkewParams
WG.FlowUI.Draw.RectRoundOutlineQuad = function(
	px,
	py,
	sx,
	sy,
	cs,
	outlineWidth,
	tl,
	tr,
	br,
	bl,
	outerColor,
	innerColor,
	skew
)
	local function DrawRectRoundOutlineQuad(
		px,
		py,
		sx,
		sy,
		cs,
		outlineWidth,
		tl,
		tr,
		br,
		bl,
		outerColor,
		innerColor,
		skew
	)
		local tl = tl or 1
		local tr = tr or 1
		local br = br or 1
		local bl = bl or 1

		-- Per-corner skew offsets
		local tlx = skew.tlx or 0
		local tly = skew.tly or 0
		local trx = skew.trx or 0
		local try = skew.try or 0
		local brx = skew.brx or 0
		local bry = skew.bry or 0
		local blx = skew.blx or 0
		local bly = skew.bly or 0

		-- Outer quadrilateral corners
		local oBLx, oBLy = px + blx, py + bly
		local oBRx, oBRy = sx + brx, py + bry
		local oTRx, oTRy = sx + trx, sy + try
		local oTLx, oTLy = px + tlx, sy + tly

		-- Normalize 2D vector
		local function n2(x, y)
			local len = math.sqrt(x * x + y * y)
			if len < 0.001 then
				return 0, 1
			end
			return x / len, y / len
		end

		-- Outer edge unit directions CCW: BL->BR->TR->TL->BL
		local bdx, bdy = n2(oBRx - oBLx, oBRy - oBLy) -- bottom
		local rdx, rdy = n2(oTRx - oBRx, oTRy - oBRy) -- right
		local tdx, tdy = n2(oTLx - oTRx, oTLy - oTRy) -- top
		local ldx, ldy = n2(oBLx - oTLx, oBLy - oTLy) -- left

		-- Inward normals for each edge (rotate edge dir 90° inward, into the shape)
		-- For CCW winding with y-up, inward normal = rotate edge dir 90° CCW (left perp) = (-dy, dx)
		local binx, biny = -bdy, bdx -- bottom inward normal
		local rinx, riny = -rdy, rdx -- right inward normal
		local tinx, tiny = -tdy, tdx -- top inward normal
		local linx, liny = -ldy, ldx -- left inward normal

		-- Inner quadrilateral corners: each outer corner offset inward by outlineWidth
		-- along the sum of the two adjacent edge inward normals
		local iBLx = oBLx + outlineWidth * (binx + linx)
		local iBLy = oBLy + outlineWidth * (biny + liny)
		local iBRx = oBRx + outlineWidth * (binx + rinx)
		local iBRy = oBRy + outlineWidth * (biny + riny)
		local iTRx = oTRx + outlineWidth * (tinx + rinx)
		local iTRy = oTRy + outlineWidth * (tiny + riny)
		local iTLx = oTLx + outlineWidth * (tinx + linx)
		local iTLy = oTLy + outlineWidth * (tiny + liny)

		-- Inner edge directions (recompute for inner quad)
		local ibdx, ibdy = n2(iBRx - iBLx, iBRy - iBLy)
		local irdx, irdy = n2(iTRx - iBRx, iTRy - iBRy)
		local itdx, itdy = n2(iTLx - iTRx, iTLy - iTRy)
		local ildx, ildy = n2(iBLx - iTLx, iBLy - iTLy)

		-- Offsetting a 45-degree chamfer edge inward by outlineWidth shifts it by outlineWidth * sqrt(2)
		-- along each axis, so the inner chamfer only shrinks by outlineWidth * (2 - sqrt(2)).
		-- This keeps the diagonal part of the outline as thick as the straight sides.
		local innerCs = mathMax(0, cs - outlineWidth * 0.5857864376) -- 2 - sqrt(2)

		-- Outer chamfer cut points at distance cs from each outer corner along adjacent edges
		local oblb_x, oblb_y = oBLx + cs * bdx, oBLy + cs * bdy
		local obll_x, obll_y = oBLx - cs * ldx, oBLy - cs * ldy
		local obrb_x, obrb_y = oBRx - cs * bdx, oBRy - cs * bdy
		local obrr_x, obrr_y = oBRx + cs * rdx, oBRy + cs * rdy
		local otrr_x, otrr_y = oTRx - cs * rdx, oTRy - cs * rdy
		local otrt_x, otrt_y = oTRx + cs * tdx, oTRy + cs * tdy
		local otlt_x, otlt_y = oTLx - cs * tdx, oTLy - cs * tdy
		local otll_x, otll_y = oTLx + cs * ldx, oTLy + cs * ldy

		-- Inner chamfer cut points at distance innerCs from each inner corner along adjacent inner edges
		local iblb_x, iblb_y = iBLx + innerCs * ibdx, iBLy + innerCs * ibdy
		local ibll_x, ibll_y = iBLx - innerCs * ildx, iBLy - innerCs * ildy
		local ibrb_x, ibrb_y = iBRx - innerCs * ibdx, iBRy - innerCs * ibdy
		local ibrr_x, ibrr_y = iBRx + innerCs * irdx, iBRy + innerCs * irdy
		local itrr_x, itrr_y = iTRx - innerCs * irdx, iTRy - innerCs * irdy
		local itrt_x, itrt_y = iTRx + innerCs * itdx, iTRy + innerCs * itdy
		local itlt_x, itlt_y = iTLx - innerCs * itdx, iTLy - innerCs * itdy
		local itll_x, itll_y = iTLx + innerCs * ildx, iTLy + innerCs * ildy

		-- Draw 12 quads: 4 edge strips + 4 corners + 4 degenerate/square corner fills
		-- Top strip (otlt = TL top-edge chamfer, otrt = TR top-edge chamfer)
		gl.Color(outerColor)
		gl.Vertex(otlt_x, otlt_y, 0)
		gl.Vertex(otrt_x, otrt_y, 0)
		gl.Color(innerColor)
		gl.Vertex(itrt_x, itrt_y, 0)
		gl.Vertex(itlt_x, itlt_y, 0)

		-- Bottom strip
		gl.Color(innerColor)
		gl.Vertex(iblb_x, iblb_y, 0)
		gl.Vertex(ibrb_x, ibrb_y, 0)
		gl.Color(outerColor)
		gl.Vertex(obrb_x, obrb_y, 0)
		gl.Vertex(oblb_x, oblb_y, 0)

		-- Left strip
		gl.Color(outerColor)
		gl.Vertex(obll_x, obll_y, 0)
		gl.Vertex(otll_x, otll_y, 0)
		gl.Color(innerColor)
		gl.Vertex(itll_x, itll_y, 0)
		gl.Vertex(ibll_x, ibll_y, 0)

		-- Right strip
		gl.Color(innerColor)
		gl.Vertex(ibrr_x, ibrr_y, 0)
		gl.Vertex(itrr_x, itrr_y, 0)
		gl.Color(outerColor)
		gl.Vertex(otrr_x, otrr_y, 0)
		gl.Vertex(obrr_x, obrr_y, 0)

		-- BL corner
		if bl == 1 then
			gl.Color(outerColor)
			gl.Vertex(oblb_x, oblb_y, 0)
			gl.Vertex(obll_x, obll_y, 0)
			gl.Color(innerColor)
			gl.Vertex(ibll_x, ibll_y, 0)
			gl.Vertex(iblb_x, iblb_y, 0)
		else
			-- Bottom-edge gap: from bottom strip end (oblb) to actual BL corner
			gl.Color(outerColor)
			gl.Vertex(oblb_x, oblb_y, 0)
			gl.Vertex(oBLx, oBLy, 0)
			gl.Color(innerColor)
			gl.Vertex(iBLx, iBLy, 0)
			gl.Vertex(iblb_x, iblb_y, 0)
			-- Left-edge gap: from BL corner up to left strip start (obll)
			gl.Color(outerColor)
			gl.Vertex(oBLx, oBLy, 0)
			gl.Vertex(obll_x, obll_y, 0)
			gl.Color(innerColor)
			gl.Vertex(ibll_x, ibll_y, 0)
			gl.Vertex(iBLx, iBLy, 0)
		end

		-- BR corner
		if br == 1 then
			gl.Color(innerColor)
			gl.Vertex(ibrb_x, ibrb_y, 0)
			gl.Vertex(ibrr_x, ibrr_y, 0)
			gl.Color(outerColor)
			gl.Vertex(obrr_x, obrr_y, 0)
			gl.Vertex(obrb_x, obrb_y, 0)
		else
			-- Bottom-edge gap: from bottom strip end (obrb) to actual BR corner
			gl.Color(innerColor)
			gl.Vertex(ibrb_x, ibrb_y, 0)
			gl.Vertex(iBRx, iBRy, 0)
			gl.Color(outerColor)
			gl.Vertex(oBRx, oBRy, 0)
			gl.Vertex(obrb_x, obrb_y, 0)
			-- Right-edge gap: from BR corner up to right strip start (obrr)
			gl.Color(innerColor)
			gl.Vertex(iBRx, iBRy, 0)
			gl.Vertex(ibrr_x, ibrr_y, 0)
			gl.Color(outerColor)
			gl.Vertex(obrr_x, obrr_y, 0)
			gl.Vertex(oBRx, oBRy, 0)
		end

		-- TL corner
		if tl == 1 then
			gl.Color(innerColor)
			gl.Vertex(itll_x, itll_y, 0)
			gl.Vertex(itlt_x, itlt_y, 0)
			gl.Color(outerColor)
			gl.Vertex(otlt_x, otlt_y, 0)
			gl.Vertex(otll_x, otll_y, 0)
		else
			-- Left-edge gap: from left strip end (otll) up to actual TL corner
			gl.Color(outerColor)
			gl.Vertex(otll_x, otll_y, 0)
			gl.Vertex(oTLx, oTLy, 0)
			gl.Color(innerColor)
			gl.Vertex(iTLx, iTLy, 0)
			gl.Vertex(itll_x, itll_y, 0)
			-- Top-edge gap: from TL corner to top strip start (otlt)
			gl.Color(innerColor)
			gl.Vertex(iTLx, iTLy, 0)
			gl.Vertex(itlt_x, itlt_y, 0)
			gl.Color(outerColor)
			gl.Vertex(otlt_x, otlt_y, 0)
			gl.Vertex(oTLx, oTLy, 0)
		end

		-- TR corner
		if tr == 1 then
			gl.Color(outerColor)
			gl.Vertex(otrt_x, otrt_y, 0)
			gl.Vertex(otrr_x, otrr_y, 0)
			gl.Color(innerColor)
			gl.Vertex(itrr_x, itrr_y, 0)
			gl.Vertex(itrt_x, itrt_y, 0)
		else
			-- Top-edge gap: from top strip end (otrt) to actual TR corner
			gl.Color(outerColor)
			gl.Vertex(otrt_x, otrt_y, 0)
			gl.Vertex(oTRx, oTRy, 0)
			gl.Color(innerColor)
			gl.Vertex(iTRx, iTRy, 0)
			gl.Vertex(itrt_x, itrt_y, 0)
			-- Right-edge gap: from TR corner down to right strip start (otrr)
			gl.Color(outerColor)
			gl.Vertex(oTRx, oTRy, 0)
			gl.Vertex(otrr_x, otrr_y, 0)
			gl.Color(innerColor)
			gl.Vertex(itrr_x, itrr_y, 0)
			gl.Vertex(iTRx, iTRy, 0)
		end
	end
	gl.BeginEnd(
		GL.QUADS,
		DrawRectRoundOutlineQuad,
		px,
		py,
		sx,
		sy,
		cs,
		outlineWidth,
		tl,
		tr,
		br,
		bl,
		outerColor,
		innerColor,
		skew
	)
end

--[[
	Unit
		draw a unit buildpic
	params
		px, py, sx, sy = left, bottom, right, top
	optional
		cs = corner size
		tl, tr, br, bl = enable/disable corners for TopLeft, TopRight, BottomRight, BottomLeft (default: 1)
		zoom = how much to enlarge/zoom into the buildpic (default:  0)
		borderSize, borderOpacity,
		texture, radarTexture, groupTexture,
		price = {metal, energy}
		queueCount
]]
local function DrawUnitUncached(
	px,
	py,
	sx,
	sy,
	cs,
	tl,
	tr,
	br,
	bl,
	zoom,
	borderSize,
	borderOpacity,
	texture,
	radarTexture,
	groupTexture
)
	-- Layer 1: Draw unit texture
	if texture then
		gl.Texture(texture)
	end
	gl.BeginEnd(GL.QUADS, WG.FlowUI.Draw.TexRectRound, px, py, sx, sy, cs, tl, tr, br, bl, zoom + 0.02)
	if texture then
		gl.Texture(false)
	end

	-- Layer 1.1: background base outline (feathered)
	local baseOutlineWidth = mathMax(1, mathFloor(((sx - px) + (sy - py)) * 0.022))
	WG.FlowUI.Draw.RectRoundOutline(
		px - baseOutlineWidth,
		py - baseOutlineWidth,
		sx + baseOutlineWidth,
		sy + baseOutlineWidth,
		cs * 2,
		baseOutlineWidth,
		tl,
		tr,
		br,
		bl,
		{ 0, 0, 0, 0 },
		{ 0, 0, 0, 0.22 }
	)

	-- Layer 2: Darken bottom gradient (creates depth)
	WG.FlowUI.Draw.RectRound(px, py, sx, sy, cs, 0, 0, 1, 1, { 0, 0, 0, 0.2 }, { 0, 0, 0, 0 })

	-- Layers 3-4: Combined shine and edge effects (using additive blending)
	gl.Blending(GL.SRC_ALPHA, GL.ONE)

	-- Top shine gradient
	WG.FlowUI.Draw.RectRound(px, sy - ((sy - py) * 0.4), sx, sy, cs, 1, 1, 0, 0, { 1, 1, 1, 0 }, { 1, 1, 1, 0.06 })

	-- Feathered edge highlight using rectangular outline
	if borderSize > 0 then
		-- Combined feather edge and border into single call
		WG.FlowUI.Draw.RectRoundOutline(
			px,
			py,
			sx,
			sy,
			cs,
			borderSize,
			tl,
			tr,
			br,
			bl,
			{ 1, 1, 1, borderOpacity + 0.04 },
			{ 1, 1, 1, borderOpacity }
		)
	else
		-- Just the feather edge when no border
		local featherWidth = mathMax(1, mathFloor(((sx - px) + (sy - py)) * 0.015))
		WG.FlowUI.Draw.RectRoundOutline(
			px,
			py,
			sx,
			sy,
			cs,
			featherWidth,
			tl,
			tr,
			br,
			bl,
			{ 1, 1, 1, 0.04 },
			{ 1, 1, 1, 0 }
		)
	end

	gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)

	-- Layer 5: Group texture icon (if present)
	if groupTexture then
		local iconSize = mathFloor((sx - px) * 0.3)
		gl.Color(1, 1, 1, 1)
		gl.Texture(groupTexture)
		gl.BeginEnd(GL.QUADS, WG.FlowUI.Draw.TexRectRound, px, sy - iconSize, px + iconSize, sy, 0, 0, 0, 0, 0, 0.05)
		gl.Texture(false)
	end

	-- Layer 6: Radar texture icon (if present)
	if radarTexture then
		local iconSize = mathFloor((sx - px) * 0.25)
		local iconPadding = mathFloor((sx - px) * 0.03)
		gl.Color(0.88, 0.88, 0.88, 1)
		gl.Texture(radarTexture)
		gl.BeginEnd(
			GL.QUADS,
			WG.FlowUI.Draw.TexRectRound,
			px + iconPadding,
			py + iconPadding,
			px + iconPadding + iconSize,
			py + iconPadding + iconSize,
			0,
			0,
			0,
			0,
			0,
			0.05
		)
		gl.Texture(false)
	end
end

local function DrawUnitFrame(px, py, sx, sy, cs, tl, tr, br, bl, borderSize, borderOpacity, groupTexture)
	-- Layer 1.1: background base outline (feathered)
	local baseOutlineWidth = mathMax(1, mathFloor(((sx - px) + (sy - py)) * 0.022))
	WG.FlowUI.Draw.RectRoundOutline(
		px - baseOutlineWidth,
		py - baseOutlineWidth,
		sx + baseOutlineWidth,
		sy + baseOutlineWidth,
		cs * 2,
		baseOutlineWidth,
		tl,
		tr,
		br,
		bl,
		{ 0, 0, 0, 0 },
		{ 0, 0, 0, 0.22 }
	)

	-- Layer 2: Darken bottom gradient (creates depth)
	WG.FlowUI.Draw.RectRound(px, py, sx, sy, cs, 0, 0, 1, 1, { 0, 0, 0, 0.2 }, { 0, 0, 0, 0 })

	-- Layers 3-4: Combined shine and edge effects (using additive blending)
	gl.Blending(GL.SRC_ALPHA, GL.ONE)

	-- Top shine gradient
	WG.FlowUI.Draw.RectRound(px, sy - ((sy - py) * 0.4), sx, sy, cs, 1, 1, 0, 0, { 1, 1, 1, 0 }, { 1, 1, 1, 0.06 })

	-- Feathered edge highlight using rectangular outline
	if borderSize > 0 then
		-- Combined feather edge and border into single call
		WG.FlowUI.Draw.RectRoundOutline(
			px,
			py,
			sx,
			sy,
			cs,
			borderSize,
			tl,
			tr,
			br,
			bl,
			{ 1, 1, 1, borderOpacity + 0.04 },
			{ 1, 1, 1, borderOpacity }
		)
	else
		-- Just the feather edge when no border
		local featherWidth = mathMax(1, mathFloor(((sx - px) + (sy - py)) * 0.015))
		WG.FlowUI.Draw.RectRoundOutline(
			px,
			py,
			sx,
			sy,
			cs,
			featherWidth,
			tl,
			tr,
			br,
			bl,
			{ 1, 1, 1, 0.04 },
			{ 1, 1, 1, 0 }
		)
	end

	gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)

	-- Layer 5: Group texture icon (if present)
	if groupTexture then
		local iconSize = mathFloor((sx - px) * 0.3)
		gl.Color(1, 1, 1, 1)
		gl.Texture(groupTexture)
		gl.BeginEnd(GL.QUADS, WG.FlowUI.Draw.TexRectRound, px, sy - iconSize, px + iconSize, sy, 0, 0, 0, 0, 0, 0.05)
		gl.Texture(false)
	end
end

local function DrawUnitRadar(px, py, sx, radarTexture)
	-- Layer 6: Radar texture icon (if present)
	if radarTexture then
		local iconSize = mathFloor((sx - px) * 0.25)
		local iconPadding = mathFloor((sx - px) * 0.03)
		gl.Color(0.88, 0.88, 0.88, 1)
		gl.Texture(radarTexture)
		gl.BeginEnd(
			GL.QUADS,
			WG.FlowUI.Draw.TexRectRound,
			px + iconPadding,
			py + iconPadding,
			px + iconPadding + iconSize,
			py + iconPadding + iconSize,
			0,
			0,
			0,
			0,
			0,
			0.05
		)
		gl.Texture(false)
	end
end

local UNIT_CACHE_MAX_LISTS = 512
local UNIT_CACHE_COMPILE_BUDGET = 16
---@type table
local unitDisplayListCache = {
	texRects = {},
	frames = {},
	pending = {},
	pendingHead = 1,
	pendingTail = 0,
	recordCount = 0,
	lists = {},
}

local function QueueUnitCacheRecord(record)
	local cache = unitDisplayListCache
	if cache.recordCount >= UNIT_CACHE_MAX_LISTS then
		return nil
	end
	cache.recordCount = cache.recordCount + 1
	cache.pendingTail = cache.pendingTail + 1
	cache.pending[cache.pendingTail] = record
	return record
end

local function GetUnitTexRectRecord(width, height, cs, tl, tr, br, bl, offset)
	local cornerMask = (tl == 0 and 0 or 8) + (tr == 0 and 0 or 4) + (br == 0 and 0 or 2) + (bl == 0 and 0 or 1)
	local widthCache = unitDisplayListCache.texRects[width]
	local heightCache = widthCache and widthCache[height]
	local cornerSizeCache = heightCache and heightCache[cs]
	local cornerCache = cornerSizeCache and cornerSizeCache[cornerMask]
	local record = cornerCache and cornerCache[offset]
	if record then
		return record
	end
	if unitDisplayListCache.recordCount >= UNIT_CACHE_MAX_LISTS then
		return nil
	end

	if not widthCache then
		widthCache = {}
		unitDisplayListCache.texRects[width] = widthCache
	end
	if not heightCache then
		heightCache = {}
		widthCache[height] = heightCache
	end
	if not cornerSizeCache then
		cornerSizeCache = {}
		heightCache[cs] = cornerSizeCache
	end
	if not cornerCache then
		cornerCache = {}
		cornerSizeCache[cornerMask] = cornerCache
	end

	record = QueueUnitCacheRecord({
		kind = 1,
		width = width,
		height = height,
		cs = cs,
		tl = tl == 0 and 0 or 1,
		tr = tr == 0 and 0 or 1,
		br = br == 0 and 0 or 1,
		bl = bl == 0 and 0 or 1,
		offset = offset,
	})
	cornerCache[offset] = record
	return record
end

local function GetUnitFrameRecord(width, height, cs, tl, tr, br, bl, borderSize, borderOpacity, groupTexture)
	local cornerMask = (tl == 0 and 0 or 8) + (tr == 0 and 0 or 4) + (br == 0 and 0 or 2) + (bl == 0 and 0 or 1)
	local groupKey = groupTexture or false
	local widthCache = unitDisplayListCache.frames[width]
	local heightCache = widthCache and widthCache[height]
	local cornerSizeCache = heightCache and heightCache[cs]
	local cornerCache = cornerSizeCache and cornerSizeCache[cornerMask]
	local borderSizeCache = cornerCache and cornerCache[borderSize]
	local borderOpacityCache = borderSizeCache and borderSizeCache[borderOpacity]
	local record = borderOpacityCache and borderOpacityCache[groupKey]
	if record then
		return record
	end
	if unitDisplayListCache.recordCount >= UNIT_CACHE_MAX_LISTS then
		return nil
	end

	if not widthCache then
		widthCache = {}
		unitDisplayListCache.frames[width] = widthCache
	end
	if not heightCache then
		heightCache = {}
		widthCache[height] = heightCache
	end
	if not cornerSizeCache then
		cornerSizeCache = {}
		heightCache[cs] = cornerSizeCache
	end
	if not cornerCache then
		cornerCache = {}
		cornerSizeCache[cornerMask] = cornerCache
	end
	if not borderSizeCache then
		borderSizeCache = {}
		cornerCache[borderSize] = borderSizeCache
	end
	if not borderOpacityCache then
		borderOpacityCache = {}
		borderSizeCache[borderOpacity] = borderOpacityCache
	end

	record = QueueUnitCacheRecord({
		kind = 2,
		width = width,
		height = height,
		cs = cs,
		tl = tl == 0 and 0 or 1,
		tr = tr == 0 and 0 or 1,
		br = br == 0 and 0 or 1,
		bl = bl == 0 and 0 or 1,
		borderSize = borderSize,
		borderOpacity = borderOpacity,
		groupTexture = groupTexture,
	})
	borderOpacityCache[groupKey] = record
	return record
end

local unitCacheCompileRecord
local function RecordUnitDisplayList()
	local record = unitCacheCompileRecord
	if record.kind == 1 then
		gl.BeginEnd(
			GL.QUADS,
			WG.FlowUI.Draw.TexRectRound,
			0,
			0,
			record.width,
			record.height,
			record.cs,
			record.tl,
			record.tr,
			record.br,
			record.bl,
			record.offset
		)
	else
		DrawUnitFrame(
			0,
			0,
			record.width,
			record.height,
			record.cs,
			record.tl,
			record.tr,
			record.br,
			record.bl,
			record.borderSize,
			record.borderOpacity,
			record.groupTexture
		)
	end
end

CompileUnitDisplayListCache = function()
	local cache = unitDisplayListCache
	local compiled = 0
	while cache.pendingHead <= cache.pendingTail and compiled < UNIT_CACHE_COMPILE_BUDGET do
		local record = cache.pending[cache.pendingHead]
		cache.pending[cache.pendingHead] = nil
		cache.pendingHead = cache.pendingHead + 1
		unitCacheCompileRecord = record
		local list = gl.CreateList(RecordUnitDisplayList)
		unitCacheCompileRecord = nil
		if list then
			record.list = list
			cache.lists[#cache.lists + 1] = list
		end
		compiled = compiled + 1
	end

	if cache.pendingHead > cache.pendingTail then
		cache.pending = {}
		cache.pendingHead = 1
		cache.pendingTail = 0
	end
end

ResetUnitDisplayListCache = function()
	local cache = unitDisplayListCache
	cache.texRects = {}
	cache.frames = {}
	cache.pending = {}
	cache.pendingHead = 1
	cache.pendingTail = 0
	cache.recordCount = 0
	unitCacheCompileRecord = nil
end

DeleteUnitDisplayListCache = function()
	local cache = unitDisplayListCache
	for i = 1, #cache.lists do
		gl.DeleteList(cache.lists[i])
	end
	ResetUnitDisplayListCache()
	cache.lists = {}
end

---Draws a unit icon tile, optionally overlaid with its radar icon, group icon,
---price and queued count.
---@param px number Left
---@param py number Bottom
---@param sx number Right
---@param sy number Top
---@param cs number? Corner size
---@param tl number? Enable the top-left chamfered corner. Defaults to `1`
---@param tr number? Enable the top-right chamfered corner. Defaults to `1`
---@param br number? Enable the bottom-right chamfered corner. Defaults to `1`
---@param bl number? Enable the bottom-left chamfered corner. Defaults to `1`
---@param zoom number? Zooms the unit picture inside the tile
---@param borderSize number? Defaults to a size derived from the tile width
---@param borderOpacity number?
---@param texture string? Unit picture
---@param radarTexture string? Radar icon drawn in a corner
---@param groupTexture string? Group icon drawn in a corner
---@param price number|string|nil Cost label
---@param queueCount number|string|nil Queued count label
WG.FlowUI.Draw.Unit = function(
	px,
	py,
	sx,
	sy,
	cs,
	tl,
	tr,
	br,
	bl,
	zoom,
	borderSize,
	borderOpacity,
	texture,
	radarTexture,
	groupTexture,
	price,
	queueCount
)
	local width = sx - px
	local height = sy - py
	local borderSize = borderSize ~= nil and borderSize
		or mathMin(mathMax(1, mathFloor(width * 0.024)), mathFloor((WG.FlowUI.vsy * 0.0015) + 0.5)) -- set default with upper limit
	local cs = cs ~= nil and cs or mathMax(1, mathFloor(width * 0.024))
	borderOpacity = borderOpacity or 0.1

	local offset = zoom + 0.02
	if
		width <= 0
		or height <= 0
		or width ~= width
		or height ~= height
		or cs ~= cs
		or offset ~= offset
		or borderSize ~= borderSize
		or borderOpacity ~= borderOpacity
	then
		DrawUnitUncached(
			px,
			py,
			sx,
			sy,
			cs,
			tl,
			tr,
			br,
			bl,
			zoom,
			borderSize,
			borderOpacity,
			texture,
			radarTexture,
			groupTexture
		)
		return
	end

	local texRectRecord = GetUnitTexRectRecord(width, height, cs, tl, tr, br, bl, offset)
	local frameRecord = GetUnitFrameRecord(width, height, cs, tl, tr, br, bl, borderSize, borderOpacity, groupTexture)

	gl.PushMatrix()
	gl.Translate(px, py, 0)
	if texture then
		gl.Texture(texture)
	end
	if texRectRecord and texRectRecord.list then
		gl.CallList(texRectRecord.list)
	else
		gl.BeginEnd(GL.QUADS, WG.FlowUI.Draw.TexRectRound, 0, 0, width, height, cs, tl, tr, br, bl, offset)
	end
	if texture then
		gl.Texture(false)
	end
	if frameRecord and frameRecord.list then
		gl.CallList(frameRecord.list)
	else
		DrawUnitFrame(0, 0, width, height, cs, tl, tr, br, bl, borderSize, borderOpacity, groupTexture)
	end
	DrawUnitRadar(0, 0, width, radarTexture)
	gl.PopMatrix()
end

---Draws the frame of a unit tile on its own: the outline, depth gradient, top shine and
---feathered border that `Unit` lays over a unit picture, with no picture under it. For a
---tile that should read as a unit slot without naming a unit, such as an empty build slot
---or a preview of the grid menu. Draw the tile's own background first; this only frames
---it. Repeated identical draws are served from the same display list cache `Unit` uses.
---@param px number Left
---@param py number Bottom
---@param sx number Right
---@param sy number Top
---@param cs number? Corner size. Defaults to a size derived from the tile width
---@param tl number? Enable the top-left chamfered corner. Defaults to `1`
---@param tr number? Enable the top-right chamfered corner. Defaults to `1`
---@param br number? Enable the bottom-right chamfered corner. Defaults to `1`
---@param bl number? Enable the bottom-left chamfered corner. Defaults to `1`
---@param borderSize number? Defaults to a size derived from the tile width
---@param borderOpacity number? Defaults to `0.1`
---@param groupTexture string? Group icon drawn in a corner
WG.FlowUI.Draw.UnitFrame = function(px, py, sx, sy, cs, tl, tr, br, bl, borderSize, borderOpacity, groupTexture)
	local width = sx - px
	local height = sy - py
	-- Same defaults Unit derives, so a frame drawn on its own matches one drawn over a
	-- picture at the same size.
	local resolvedBorderSize = borderSize ~= nil and borderSize
		or mathMin(mathMax(1, mathFloor(width * 0.024)), mathFloor((WG.FlowUI.vsy * 0.0015) + 0.5))
	local resolvedCs = cs ~= nil and cs or mathMax(1, mathFloor(width * 0.024))
	local resolvedBorderOpacity = borderOpacity or 0.1

	if
		width <= 0
		or height <= 0
		or width ~= width
		or height ~= height
		or resolvedCs ~= resolvedCs
		or resolvedBorderSize ~= resolvedBorderSize
		or resolvedBorderOpacity ~= resolvedBorderOpacity
	then
		return
	end

	local record = GetUnitFrameRecord(
		width,
		height,
		resolvedCs,
		tl,
		tr,
		br,
		bl,
		resolvedBorderSize,
		resolvedBorderOpacity,
		groupTexture
	)
	if record and record.list then
		gl.PushMatrix()
		gl.Translate(px, py, 0)
		gl.CallList(record.list)
		gl.PopMatrix()
	else
		DrawUnitFrame(
			px,
			py,
			sx,
			sy,
			resolvedCs,
			tl,
			tr,
			br,
			bl,
			resolvedBorderSize,
			resolvedBorderOpacity,
			groupTexture
		)
	end
end

---Where a scrollbar's thumb sits, for a bar drawn with these bounds and this content.
---
---Shared with `Scroller` so a panel hit-testing the thumb can never disagree with what was
---drawn: grabbing the thumb has to move the view by how far the thumb is dragged, while a
---press on the track either side of it is the one that jumps.
---@param px number Left
---@param py number Bottom
---@param sx number Right
---@param sy number Top
---@param contentHeight number Height of the scrolled content, in pixels
---@param position number? Current scroll position. Defaults to `0`
---@return number? top Top edge of the thumb, or nil when the content fits and none is drawn
---@return number? height Height of the thumb
---@return number? trackTop Where the thumb's top sits at position `0`
---@return number? travel How far down from `trackTop` the thumb's top can move
WG.FlowUI.Draw.ScrollerGeometry = function(px, py, sx, sy, contentHeight, position)
	local width = sx - px
	local padding = mathFloor((width * 0.25) + 0.5)
	local trackHeight = (sy - py) - padding - padding

	if not contentHeight or contentHeight <= 0 or trackHeight <= 0 then
		return nil
	end

	local fraction = trackHeight / contentHeight
	if fraction >= 1 then
		return nil
	end

	local thumbHeight = mathFloor((fraction * trackHeight) + 0.5)
	local trackTop = sy - padding
	local travel = trackHeight - thumbHeight
	local top = trackTop - mathFloor((trackHeight * ((position or 0) / contentHeight)) + 0.5)
	-- Held inside the track whatever the position says: a list scrolled to its end shows
	-- whole rows only, so its position can run a little past what the track height allows,
	-- and a thumb drawn past the track's end lands on whatever sits under it.
	if top > trackTop then
		top = trackTop
	elseif top < trackTop - travel then
		top = trackTop - travel
	end

	return top, thumbHeight, trackTop, travel
end

---Draws a vertical scrollbar.
---@param px number Left
---@param py number Bottom
---@param sx number Right
---@param sy number Top
---@param contentHeight number Height of the scrolled content, in pixels
---@param position number? Current scroll position. Defaults to `0`
---@param hovered boolean? Cursor is over the thumb
---@param active boolean? The thumb is being dragged
WG.FlowUI.Draw.Scroller = function(px, py, sx, sy, contentHeight, position, hovered, active)
	local top, thumbHeight = WG.FlowUI.Draw.ScrollerGeometry(px, py, sx, sy, contentHeight, position)
	if not top then
		return
	end

	local width = sx - px
	local padding = mathFloor((width * 0.25) + 0.5)

	-- background
	WG.FlowUI.Draw.RectRound(px, py, sx, sy, width * 0.2, 1, 1, 1, 1, { 0, 0, 0, 0.2 })

	-- slider, lit while the cursor is on it and lit further while it is being dragged, so
	-- it reads as something to take hold of rather than a mark of where you are
	local cs = (width - padding - padding) * 0.2
	if cs > thumbHeight * 0.5 then
		cs = thumbHeight * 0.5
	end
	local alpha = 0.16
	if active then
		alpha = 0.38
	elseif hovered then
		alpha = 0.26
	end
	WG.FlowUI.Draw.RectRound(px + padding, top - thumbHeight, sx - padding, top, cs, 1, 1, 1, 1, { 1, 1, 1, alpha })
end

---A scrollbar for a list that scrolls in whole steps. Its owner lays it out with `setRect`, hands it
---presses and the button state while one is held, scrolls to the steps it hands back, and draws it.
---The wheel stays the owner's: how far a notch goes depends on what is listed.
---@class FlowUIScroller
---@field measure fun(): number, number, integer Content height and position in pixels, then the furthest step
---@field px number Left; the bar has no size, and so no thumb, until setRect
---@field py number Bottom
---@field sx number Right
---@field sy number Top
---@field grab number? While the thumb is held, how far the cursor sits from its top
local Scrollbar = {}
Scrollbar.__index = Scrollbar

WG.FlowUI.Scroller = {}

---The width every scrollbar is drawn at, so lists side by side scroll on the same control.
---@param scale number? Defaults to `1`
---@return integer
WG.FlowUI.Scroller.width = function(scale)
	return mathFloor(11 * (scale or 1))
end

---Makes a scrollbar.
---@param measure fun(): number, number, integer Asked each time the bar is used, so it never draws or
---drags against a list that has since changed
---@return FlowUIScroller scroller
WG.FlowUI.Scroller.new = function(measure)
	return setmetatable({ measure = measure, px = 0, py = 0, sx = 0, sy = 0 }, Scrollbar)
end

---@param px number Left
---@param py number Bottom
---@param sx number Right
---@param sy number Top
function Scrollbar:setRect(px, py, sx, sy)
	self.px, self.py, self.sx, self.sy = px, py, sx, sy
end

---@return number? top
---@return number? height
---@return number? trackTop
---@return number? travel
function Scrollbar:thumb()
	local contentHeight, position = self.measure()

	return WG.FlowUI.Draw.ScrollerGeometry(self.px, self.py, self.sx, self.sy, contentHeight, position)
end

---@param x number
---@param y number
---@return boolean
function Scrollbar:isOverThumb(x, y)
	local top, height = self:thumb()
	if not (top and height) then
		return false
	end

	return x >= self.px and x <= self.sx and y <= top and y >= top - height
end

---@return boolean
function Scrollbar:isDragging()
	return self.grab ~= nil
end

---Takes hold of the bar at height `y`. On the thumb the list stays put; on the track either side
---the thumb jumps to the cursor and is then held by its middle.
---@param y number
---@return integer? step Where a press on the track jumped to
function Scrollbar:press(y)
	local top, height = self:thumb()
	if not (top and height) then
		return nil
	end

	if y <= top and y >= top - height then
		self.grab = y - top
		return nil
	end
	self.grab = -mathFloor(height * 0.5)

	return self:drag(y, true)
end

---Follows the cursor while the button is `held`, and lets go once it is not.
---@param y number
---@param held boolean?
---@return integer? step Where the drag has moved the list to
function Scrollbar:drag(y, held)
	if not self.grab then
		return nil
	end
	if not held then
		self.grab = nil
		return nil
	end

	local _, _, trackTop, travel = self:thumb()
	if not (trackTop and travel) or travel <= 0 then
		return nil
	end
	local fraction = (trackTop - (y - self.grab)) / travel
	if fraction < 0 then
		fraction = 0
	elseif fraction > 1 then
		fraction = 1
	end
	local _, _, most = self.measure()

	return mathFloor(fraction * most + 0.5)
end

---Draws the bar where setRect put it; nothing while the content fits.
---@param hovered boolean? Cursor is over the thumb
function Scrollbar:draw(hovered)
	local contentHeight, position = self.measure()
	WG.FlowUI.Draw.Scroller(self.px, self.py, self.sx, self.sy, contentHeight, position, hovered, self.grab ~= nil)
end

---Draws a toggle switch.
---@param px number Left
---@param py number Bottom
---@param sx number Right
---@param sy number Top
---@param state number? `0`, `0.5` or `1`. Defaults to `0`
---@param hovered boolean? Cursor is over the switch, which lights it
WG.FlowUI.Draw.Toggle = function(px, py, sx, sy, state, hovered)
	local height = sy - py
	local width = sx - px
	local cs = height * 0.1
	local edgeWidth = mathMax(1, mathFloor(height * 0.1))
	-- A hover plate laid over the whole row reads as the row lighting up rather than the
	-- switch: the switch has a plate of its own, and at those opacities it barely moves.
	-- So the switch brightens itself, and the light its knob gives off with it.
	local lit = hovered and 2.4 or 1

	-- faint dark outline edge
	WG.FlowUI.Draw.RectRound(
		px - edgeWidth,
		py - edgeWidth,
		sx + edgeWidth,
		sy + edgeWidth,
		cs * 1.5,
		1,
		1,
		1,
		1,
		{ 0, 0, 0, 0.05 }
	)
	-- top
	WG.FlowUI.Draw.RectRound(px, py, sx, sy, cs, 1, 1, 1, 1, { 0.5, 0.5, 0.5, 0.12 * lit }, { 1, 1, 1, 0.12 * lit })

	-- highlight
	gl.Blending(GL.SRC_ALPHA, GL.ONE)
	-- top
	WG.FlowUI.Draw.RectRound(
		px,
		sy - (edgeWidth * 3),
		sx,
		sy,
		edgeWidth,
		1,
		1,
		1,
		1,
		{ 1, 1, 1, 0 },
		{ 1, 1, 1, 0.035 * lit }
	)
	-- bottom
	WG.FlowUI.Draw.RectRound(
		px,
		py,
		sx,
		py + (edgeWidth * 3),
		edgeWidth,
		1,
		1,
		1,
		1,
		{ 1, 1, 1, 0.025 * lit },
		{ 1, 1, 1, 0 }
	)
	gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)

	-- draw state
	local padding = mathFloor(height * 0.2)
	local radius = mathFloor(height * 0.5) - padding
	local y = mathFloor(py + (height * 0.5))
	local x, color, glowMult
	if state == true or state == 1 then -- on
		x = sx - padding - radius
		color = { 0.8, 1, 0.8, 1 }
		glowMult = 1
	elseif not state or state == 0 then -- off
		x = px + padding + radius
		color = { 0.95, 0.66, 0.66, 1 }
		glowMult = 0.3
	else -- in between
		x = mathFloor(px + (width * 0.42))
		color = { 1, 0.9, 0.7, 1 }
		glowMult = 0.6
	end
	WG.FlowUI.Draw.SliderKnob(x, y, radius, color)

	if hovered then
		glowMult = glowMult * 1.8
	end
	if glowMult > 0 then
		local boolGlow = radius * 1.75
		gl.Blending(GL.SRC_ALPHA, GL.ONE)
		gl.Color(color[1], color[2], color[3], 0.33 * glowMult)
		gl.Texture("LuaUI/Images/glow.dds")
		gl.TexRect(x - boolGlow, y - boolGlow, x + boolGlow, y + boolGlow)
		boolGlow = boolGlow * 2.2
		gl.Color(0.55, 1, 0.55, 0.1 * glowMult)
		gl.TexRect(x - boolGlow, y - boolGlow, x + boolGlow, y + boolGlow)
		gl.Texture(false)
		gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
	end
end

---Draws a slider knob.
---@param x number
---@param y number
---@param radius number
---@param color rgba?
WG.FlowUI.Draw.SliderKnob = function(x, y, radius, color)
	local color = color or { 0.95, 0.95, 0.95, 1 }
	local color1 = { color[1] * 0.55, color[2] * 0.55, color[3] * 0.55, color[4] }
	local cs = mathMax(1.1, radius * 0.15)

	-- faint dark outline edge
	local edgeWidth = mathMax(1, mathFloor(radius * 0.05))
	WG.FlowUI.Draw.RectRound(
		x - radius - edgeWidth,
		y - radius - edgeWidth,
		x + radius + edgeWidth,
		y + radius + edgeWidth,
		cs,
		1,
		1,
		1,
		1,
		{ 0, 0, 0, 0.12 }
	)
	local edgeWidth = mathMax(2, mathFloor(radius * 0.3))
	WG.FlowUI.Draw.RectRoundOutline(
		x - radius - edgeWidth,
		y - radius - edgeWidth,
		x + radius + edgeWidth,
		y + radius + edgeWidth,
		cs,
		edgeWidth,
		1,
		1,
		1,
		1,
		{ 0, 0, 0, 0 },
		{ 0, 0, 0, 0.17 }
	)
	-- knob
	WG.FlowUI.Draw.RectRound(x - radius, y - radius, x + radius, y + radius, cs, 1, 1, 1, 1, color1, color)

	-- lighten knob inside edges
	gl.Blending(GL.SRC_ALPHA, GL.ONE)
	local innerOutlineWidth = radius * 0.17
	WG.FlowUI.Draw.RectRoundOutline(
		x - radius,
		y - radius,
		x + radius,
		y + radius,
		cs,
		innerOutlineWidth,
		1,
		1,
		1,
		1,
		{ 1, 1, 1, 0.22 },
		{ 1, 1, 1, 0 }
	)
	gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
end

---Draws a slider track, with tick marks when steps are given.
---@param px number Left
---@param py number Bottom
---@param sx number Right
---@param sy number Top
---@param steps number|number[]? Either the smallest step size, or a table of values
---@param min number? Lowest value, when `steps` is a number
---@param max number? Highest value, when `steps` is a number
WG.FlowUI.Draw.Slider = function(px, py, sx, sy, steps, min, max)
	local height = sy - py
	local width = sx - px
	local cs = height * 0.25
	local edgeWidth = mathMax(1, mathFloor(height * 0.1))

	-- faint dark outline edge
	WG.FlowUI.Draw.RectRound(
		px - edgeWidth,
		py - edgeWidth,
		sx + edgeWidth,
		sy + edgeWidth,
		cs * 1.5,
		1,
		1,
		1,
		1,
		{ 0, 0, 0, 0.05 }
	)
	-- top
	WG.FlowUI.Draw.RectRound(px, py, sx, sy, cs, 1, 1, 1, 1, { 0.1, 0.1, 0.1, 0.22 }, { 0.9, 0.9, 0.9, 0.22 })
	-- bottom
	WG.FlowUI.Draw.RectRound(px, py, sx, sy, cs, 1, 1, 1, 1, { 1, 1, 1, 0.1 }, { 1, 1, 1, 0 })

	-- steps
	if steps then
		local numSteps = 0
		local processedSteps = {}
		if type(steps) == "table" then
			min = steps[1]
			max = steps[#steps]
			numSteps = #steps
			for _, value in pairs(steps) do
				processedSteps[#processedSteps + 1] = mathFloor((px + (width * ((value - min) / (max - min)))) + 0.5)
			end
			-- remove first step at the bar start
			processedSteps[1] = nil
		elseif min and max then
			numSteps = (max - min) / steps
			for i = 1, numSteps do
				processedSteps[#processedSteps + 1] = mathFloor((px + (width / numSteps) * (#processedSteps + 1)) + 0.5)
				i = i + 1
			end
		end
		-- remove last step at the bar end
		processedSteps[#processedSteps] = nil

		-- dont bother when steps too small
		if numSteps and numSteps < (width / 7) then
			local stepSizeLeft = mathMax(1, mathFloor(width * 0.01))
			local stepSizeRight = mathFloor(width * 0.005)
			for _, posX in pairs(processedSteps) do
				WG.FlowUI.Draw.RectRound(
					posX - stepSizeLeft,
					py + 1,
					posX + stepSizeRight,
					sy - 1,
					stepSizeLeft,
					1,
					1,
					1,
					1,
					{ 0.12, 0.12, 0.12, 0.22 },
					{ 0, 0, 0, 0.22 }
				)
			end
		end
	end

	-- add highlight
	local edgeWidth2 = edgeWidth * 2
	-- top
	WG.FlowUI.Draw.RectRound(px, sy - edgeWidth2, sx, sy, edgeWidth, 1, 1, 1, 1, { 1, 1, 1, 0 }, { 1, 1, 1, 0.07 })
	-- bottom
	WG.FlowUI.Draw.RectRound(px, py, sx, py + edgeWidth2, edgeWidth, 1, 1, 1, 1, { 1, 1, 1, 0 }, { 1, 1, 1, 0.045 })
end

---Draws a selector, as used for drop-down menus.
---@param px number Left
---@param py number Bottom
---@param sx number Right
---@param sy number Top
WG.FlowUI.Draw.Selector = function(px, py, sx, sy)
	local height = sy - py
	local cs = height * 0.1
	local edgeWidth = mathMax(1, mathFloor(height * 0.1))

	-- faint dark outline edge
	WG.FlowUI.Draw.RectRound(
		px - edgeWidth,
		py - edgeWidth,
		sx + edgeWidth,
		sy + edgeWidth,
		cs * 1.5,
		1,
		1,
		1,
		1,
		{ 0, 0, 0, 0.05 }
	)
	-- body
	WG.FlowUI.Draw.RectRound(px, py, sx, sy, cs, 1, 1, 1, 1, { 0.5, 0.5, 0.5, 0.12 }, { 1, 1, 1, 0.12 })

	-- highlight
	gl.Blending(GL.SRC_ALPHA, GL.ONE)
	-- top
	WG.FlowUI.Draw.RectRound(
		px,
		sy - (edgeWidth * 3),
		sx,
		sy,
		edgeWidth,
		1,
		1,
		1,
		1,
		{ 1, 1, 1, 0 },
		{ 1, 1, 1, 0.035 }
	)
	-- bottom
	WG.FlowUI.Draw.RectRound(
		px,
		py,
		sx,
		py + (edgeWidth * 3),
		edgeWidth,
		1,
		1,
		1,
		1,
		{ 1, 1, 1, 0.025 },
		{ 1, 1, 1, 0 }
	)
	gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)

	-- button
	WG.FlowUI.Draw.RectRound(sx - height, py, sx, sy, cs, 1, 1, 1, 1, { 1, 1, 1, 0.06 }, { 1, 1, 1, 0.14 })
	--WG.FlowUI.Draw.Button(sx-(sy-py), py, sx, sy, 1, 1, 1, 1, 1,1,1,1, nil, { 1, 1, 1, 0.1 }, nil, cs)
end

local keyCapColor = { 0.22, 0.22, 0.22, 1 }
local mathCos = math.cos
local mathSin = math.sin

-- A rectangle with round corners, as a fan of triangles about its centre. Round rather than
-- chamfered, since a keycap is; each corner is an arc of `segments` steps. The colour runs
-- from `c1` to `c2` up the rectangle, or from its bottom-right to its top-left corner when
-- `diagonal` is set - a keycap's face is lit from one corner. Per-vertex colours interpolate
-- exactly for a gradient that is linear over the plane, which both are.
local function DrawKeyRoundRect(x1, y1, x2, y2, radius, segments, c1, c2, diagonal)
	local w, h = x2 - x1, y2 - y1
	local cx, cy = (x1 + x2) * 0.5, (y1 + y2) * 0.5
	local dr, dg, db, da = c2[1] - c1[1], c2[2] - c1[2], c2[3] - c1[3], (c2[4] or 1) - (c1[4] or 1)
	local flat = dr == 0 and dg == 0 and db == 0 and da == 0

	local function colorAt(x, y)
		if flat then
			return
		end
		local t
		if diagonal then
			t = ((y - y1) / h) * 0.5 + ((x2 - x) / w) * 0.5
		else
			t = (y - y1) / h
		end
		gl.Color(c1[1] + dr * t, c1[2] + dg * t, c1[3] + db * t, (c1[4] or 1) + da * t)
	end

	gl.Color(c1[1], c1[2], c1[3], c1[4] or 1)
	colorAt(cx, cy)
	gl.Vertex(cx, cy, 0)

	-- Corner centres and the angle each arc starts at, going round anticlockwise from the
	-- bottom left.
	local step = (mathPi * 0.5) / segments
	for corner = 0, 3 do
		local ccx, ccy, a0
		if corner == 0 then
			ccx, ccy, a0 = x1 + radius, y1 + radius, mathPi
		elseif corner == 1 then
			ccx, ccy, a0 = x2 - radius, y1 + radius, mathPi * 1.5
		elseif corner == 2 then
			ccx, ccy, a0 = x2 - radius, y2 - radius, 0
		else
			ccx, ccy, a0 = x1 + radius, y2 - radius, mathPi * 0.5
		end
		for i = 0, segments do
			local angle = a0 + i * step
			local vx, vy = ccx + radius * mathCos(angle), ccy + radius * mathSin(angle)
			colorAt(vx, vy)
			gl.Vertex(vx, vy, 0)
		end
	end
	-- Closed on the first rim vertex.
	colorAt(x1, y1 + radius)
	gl.Vertex(x1, y1 + radius, 0)
end

local function KeyRoundRect(x1, y1, x2, y2, radius, c1, c2, diagonal)
	if x2 <= x1 or y2 <= y1 then
		return
	end
	radius = mathMax(0, mathMin(radius, (x2 - x1) * 0.5, (y2 - y1) * 0.5))
	local segments = mathMax(3, mathMin(12, mathFloor(radius * 0.6)))
	gl.BeginEnd(GL.TRIANGLE_FAN, DrawKeyRoundRect, x1, y1, x2, y2, radius, segments, c1, c2 or c1, diagonal)
end

---Draws a keyboard key, the way a keycap looks from above: a flat dark body with round
---corners, a lighter face set into it with a thin rim catching the light, and the body's
---bottom edge lit where the cap curves away. Every edge is a hard one: no shadow, feather or
---gloss, so the shape stays crisp at any size. Pressed, the whole key sinks an eighth of its
---height into a socket that shows above it; hovered, it lights. The face is returned so a
---caller can put its caption on the cap rather than the footprint - text and pictures are
---the caller's to draw. Immediate rather than cached: a keyboard of these is baked into one
---display list by whoever draws it.
---@param px number Left
---@param py number Bottom
---@param sx number Right
---@param sy number Top
---@param cs number? Corner radius of the body. Defaults to 9% of the shorter side
---@param color rgb|rgba? The face's colour, which the body, rim and lip are shades of.
---Defaults to keycap grey; a light colour gets a dark rim
---@param pressed boolean? Sunk, the way a toggled modifier or a held key sits
---@param hovered boolean? Lit under the cursor
---@param opacity number? Defaults to `1`. Multiplies every alpha
---@return number left, number bottom, number right, number top The face of the cap
WG.FlowUI.Draw.Key = function(px, py, sx, sy, cs, color, pressed, hovered, opacity)
	local width = sx - px
	local height = sy - py
	if width <= 0 or height <= 0 or px ~= px or py ~= py or sx ~= sx or sy ~= sy then
		return px, py, sx, sy
	end
	local short = mathMin(width, height)
	local radius = cs or mathMax(2, mathFloor(short * 0.09))
	color = color or keyCapColor
	local r, g, b = color[1], color[2], color[3]
	local a = (color[4] or 1) * (opacity or 1)
	-- A light cap reads the other way round: its rim and lip darker than its face.
	local light = (r * 0.3 + g * 0.59 + b * 0.11) > 0.5

	local function shade(k)
		return { mathMin(1, r * k), mathMin(1, g * k), mathMin(1, b * k), a }
	end

	-- Pressed, the whole key sinks: its top comes down by an eighth of the key into a socket,
	-- which shows above it darker than anything on the key. The footprint given stays the
	-- key's place - the socket fills it - so a row of keys keeps its line.
	local drop = pressed and mathMax(1, mathFloor(short * 0.12)) or 0
	local top = sy - drop
	if pressed then
		KeyRoundRect(px, py, sx, sy, radius, shade(0.45))
	end

	-- The rim's width, the body's lit bottom edge, and how far the face sits in from the body.
	-- A pressed key shows less of the body below its face, having gone down into it.
	local edge = mathMax(1, mathFloor(short * 0.014))
	local insetX = mathMax(edge + 1, mathFloor(short * 0.07))
	local insetTop = mathMax(edge + 1, mathFloor(short * 0.08))
	local insetBottom = mathMax(edge + 1, mathFloor(short * (pressed and 0.11 or 0.14)))
	local fx1, fy1, fx2, fy2 = px + insetX, py + insetBottom, sx - insetX, top - insetTop
	local faceRadius = mathMax(1, mathFloor(radius * 0.7))

	-- The body: its lit bottom edge first, then the body itself a step higher, so the edge
	-- shows along the bottom and round the two lower corners.
	KeyRoundRect(px, py, sx, top, radius, shade(light and 0.5 or 1.5))
	KeyRoundRect(px, py + edge, sx, top, radius, shade(light and 0.72 or 0.75))

	-- The rim, and the face inside it, lit from the top left; a pressed face lies in shadow.
	KeyRoundRect(fx1 - edge, fy1 - edge, fx2 + edge, fy2 + edge, faceRadius + edge, shade(light and 0.6 or 1.85))
	local lo, hi = 0.86, 1.14
	if pressed then
		lo, hi = 0.84, 1.0
	end
	KeyRoundRect(fx1, fy1, fx2, fy2, faceRadius, shade(lo), shade(hi), true)

	if hovered then
		KeyRoundRect(fx1, fy1, fx2, fy2, faceRadius, { 1, 1, 1, 0.07 * a })
	end

	return fx1, fy1, fx2, fy2
end

---Draws a highlighted area inside a selector. Also usable to highlight any other
---generic area.
---@param px number Left
---@param py number Bottom
---@param sx number Right
---@param sy number Top
---@param cs number Corner size
---@param opacity number?
---@param color rgb?
WG.FlowUI.Draw.SelectHighlight = function(px, py, sx, sy, cs, opacity, color)
	local height = sy - py
	cs = cs or (height * 0.08)
	local edgeWidth = mathMax(1, mathFloor((WG.FlowUI.vsy * 0.001)))
	local opacity = opacity or 0.35
	local color = color or { 1, 1, 1 }

	-- faint dark outline edge
	WG.FlowUI.Draw.RectRound(
		px - edgeWidth,
		py - edgeWidth,
		sx + edgeWidth,
		sy + edgeWidth,
		cs * 1.5,
		1,
		1,
		1,
		1,
		{ 0, 0, 0, 0.05 }
	)
	-- body
	WG.FlowUI.Draw.RectRound(
		px,
		py,
		sx,
		sy,
		cs,
		1,
		1,
		1,
		1,
		{ color[1] * 0.5, color[2] * 0.5, color[3] * 0.5, opacity },
		{ color[1], color[2], color[3], opacity }
	)

	-- highlight
	gl.Blending(GL.SRC_ALPHA, GL.ONE)
	-- Held inside the body's corners: a strip with corners of its own sticks out past a
	-- large chamfer and, drawn additively, lights it up.
	local stripInset = mathMax(0, cs - edgeWidth)
	-- top
	WG.FlowUI.Draw.RectRound(
		px + stripInset,
		sy - (edgeWidth * 3),
		sx - stripInset,
		sy,
		edgeWidth,
		1,
		1,
		1,
		1,
		{ 1, 1, 1, 0 },
		{ 1, 1, 1, 0.03 + (0.18 * opacity) }
	)
	-- bottom
	WG.FlowUI.Draw.RectRound(
		px + stripInset,
		py,
		sx - stripInset,
		py + (edgeWidth * 3),
		edgeWidth,
		1,
		1,
		1,
		1,
		{ 1, 1, 1, 0.015 + (0.06 * opacity) },
		{ 1, 1, 1, 0 }
	)
	gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
end

---------------------------------------------------------------------------------------
-- Colors
---------------------------------------------------------------------------------------

local function clamp01(x)
	return mathMax(0, mathMin(1, x))
end

-- Hue and saturation from 0 to 1, and value as high as the brightest channel, which may be past 1.
-- Grey has no hue and black no saturation either: nil for those, so a picker keeps what it had.
local function rgbToHsv(r, g, b)
	local max = mathMax(r, g, b)
	local delta = max - mathMin(r, g, b)
	if max <= 0 then
		return nil, nil, 0
	elseif delta <= 0 then
		return nil, 0, max
	end
	local h
	if max == r then
		h = ((g - b) / delta) % 6
	elseif max == g then
		h = (b - r) / delta + 2
	else
		h = (r - g) / delta + 4
	end
	return h / 6, delta / max, max
end

local function hsvToRgb(h, s, v)
	local sector = h * 6
	local i = mathFloor(sector)
	local f = sector - i
	local p, q, t = v * (1 - s), v * (1 - s * f), v * (1 - s * (1 - f))
	i = i % 6
	if i == 0 then
		return v, t, p
	elseif i == 1 then
		return q, v, p
	elseif i == 2 then
		return p, v, t
	elseif i == 3 then
		return p, q, v
	elseif i == 4 then
		return t, p, v
	end
	return v, p, q
end

-- A quad with a color at each corner, going round from the bottom left. A gradient that only runs
-- across or only runs up is linear over the quad, so its two triangles show it exactly.
local function DrawGradientQuad(x1, y1, x2, y2, c1, c2, c3, c4)
	gl.Color(c1[1], c1[2], c1[3], c1[4])
	gl.Vertex(x1, y1, 0)
	gl.Color(c2[1], c2[2], c2[3], c2[4])
	gl.Vertex(x2, y1, 0)
	gl.Color(c3[1], c3[2], c3[3], c3[4])
	gl.Vertex(x2, y2, 0)
	gl.Color(c4[1], c4[2], c4[3], c4[4])
	gl.Vertex(x1, y2, 0)
end

-- red, yellow, green, cyan, blue, magenta and red again: the hue strip from its bottom up
---@type table<integer, table<integer, number>>
local hueStops = { { 1, 0, 0 }, { 1, 1, 0 }, { 0, 1, 0 }, { 0, 1, 1 }, { 0, 0, 1 }, { 1, 0, 1 }, { 1, 0, 0 } }

local function DrawHueStrip(x1, y1, x2, y2)
	local step = (y2 - y1) / 6
	for i = 1, 6 do
		local below, above = hueStops[i], hueStops[i + 1]
		local yb, ya = y1 + step * (i - 1), y1 + step * i
		gl.Color(below[1], below[2], below[3], 1)
		gl.Vertex(x1, yb, 0)
		gl.Vertex(x2, yb, 0)
		gl.Color(above[1], above[2], above[3], 1)
		gl.Vertex(x2, ya, 0)
		gl.Vertex(x1, ya, 0)
	end
end

-- a dark band `width` wide around r = { x1, y1, x2, y2 }
local function DrawRim(r, width)
	local w = width
	WG.FlowUI.Draw.RectRound(r[1] - w, r[2] - w, r[3] + w, r[4] + w, w, 1, 1, 1, 1, { 0, 0, 0, 0.5 })
end

-- a ring round x, y: white between two dark edges, so it shows on any color
local function DrawRing(x, y, radius, width)
	local cs = mathMax(1, mathFloor(radius * 0.4))
	local dark, white = { 0, 0, 0, 0.6 }, { 1, 1, 1, 1 }
	local r = radius + 1
	WG.FlowUI.Draw.RectRoundOutline(x - r, y - r, x + r, y + r, cs + 1, width + 2, 1, 1, 1, 1, dark, dark)
	WG.FlowUI.Draw.RectRoundOutline(x - radius, y - radius, x + radius, y + radius, cs, width, 1, 1, 1, 1, white, white)
end

-- whether x, y lies in r = { x1, y1, x2, y2 }, grown by margin
local function within(r, x, y, margin)
	margin = margin or 0
	return x >= r[1] - margin and x <= r[3] + margin and y >= r[2] - margin and y <= r[4] + margin
end

---Draws a swatch of a color: the color flat, as it is, in a dark rim with a faint light edge inside,
---so black and white both stand out wherever it sits.
---@param px number Left
---@param py number Bottom
---@param sx number Right
---@param sy number Top
---@param color rgb|rgba Channels past 1 show as 1; alpha is left out
---@param hovered boolean? Lights the edge
WG.FlowUI.Draw.ColorSwatch = function(px, py, sx, sy, color, hovered)
	local height = sy - py
	local cs = mathMax(1, mathFloor(height * 0.12))
	local edgeWidth = mathMax(1, mathFloor(height * 0.07))
	WG.FlowUI.Draw.RectRound(
		px - edgeWidth,
		py - edgeWidth,
		sx + edgeWidth,
		sy + edgeWidth,
		cs * 1.5,
		1,
		1,
		1,
		1,
		{ 0, 0, 0, 0.45 }
	)
	local fill = { clamp01(color[1]), clamp01(color[2]), clamp01(color[3]), 1 }
	WG.FlowUI.Draw.RectRound(px, py, sx, sy, cs, 1, 1, 1, 1, fill)
	WG.FlowUI.Draw.RectRoundOutline(
		px,
		py,
		sx,
		sy,
		cs,
		edgeWidth * 2,
		1,
		1,
		1,
		1,
		{ 1, 1, 1, hovered and 0.45 or 0.22 },
		{ 1, 1, 1, 0 }
	)
end

local channelLetters = { "R", "G", "B" } ---@type table<integer, string>

---One of a color picker's bars: left, bottom, right and top, and where its row and text go.
---@class FlowUIColorPickerChannel
---@field [1] number
---@field [2] number
---@field [3] number
---@field [4] number
---@field top number Of the row
---@field bottom number Of the row
---@field y number The row's middle, for its text
---@field letter string "R", "G" or "B"
---@field labelX number Where the letter starts
---@field valueX number Where the value ends

---Where setRect laid a color picker out; each area is left, bottom, right and top.
---@class FlowUIColorPickerParts
---@field rect table<integer, number>
---@field pad number
---@field field table<integer, number>
---@field hue table<integer, number>
---@field new table<integer, number>
---@field previous table<integer, number>
---@field knob number
---@field fontSize number
---@field channels table<integer, FlowUIColorPickerChannel>

---@class FlowUIColorPicker
---@field range number
---@field h number
---@field s number
---@field v number
---@field color table<integer, number> Red, green and blue, from 0 to the range
---@field previous table<integer, number> The color it started from
---@field parts FlowUIColorPickerParts? Until setRect, nil
---@field dragging string|integer|nil The part being dragged
local ColorPicker = {}
ColorPicker.__index = ColorPicker

WG.FlowUI.ColorPicker = {}

---Makes a color picker: a field of saturation (across) and value (up) in the hue picked on the strip
---beside it, a bar for each of red, green and blue under them, and the color picked shown over the
---one it started from, which a press on puts back. Its owner lays it out with `setRect`, hands it
---presses, drags and releases, reads `color` (the picker's own table: copy it to keep it) and draws
---it, along with the text: see `draw`.
---@param color number[] Red, green and blue, each from 0 to `range`
---@param range number? How far the channels go, where 1 is as bright as the screen shows. Past 1 the
---bars run on at full and a mark shows where full is. Defaults to `1`
---@return FlowUIColorPicker picker
WG.FlowUI.ColorPicker.new = function(color, range)
	local picker = setmetatable({}, ColorPicker) --[[@as FlowUIColorPicker]]
	picker.range = range or 1
	picker.h, picker.s, picker.v = 0, 0, 0
	picker.color = { 0, 0, 0 }
	picker:setColor(color)
	picker.previous = { picker.color[1], picker.color[2], picker.color[3] }
	return picker
end

---Sets the color, each channel held between 0 and the range. Hue and saturation stay where they
---were for a grey or black, which have none.
---@param color number[] Red, green and blue
function ColorPicker:setColor(color)
	local c = self.color
	for i = 1, 3 do
		c[i] = mathMax(0, mathMin(self.range, color[i] or 0))
	end
	local h, s, v = rgbToHsv(c[1], c[2], c[3])
	self.h, self.s, self.v = h or self.h, s or self.s, v
end

---Lays the picker out in a panel: a square field as tall as the three bars under it leave room for,
---the hue strip beside it, and the two colors in what is left on the right, so a panel a little
---wider than it is tall suits it.
---@param px number Left
---@param py number Bottom
---@param sx number Right
---@param sy number Top
function ColorPicker:setRect(px, py, sx, sy)
	local rect = self.parts and self.parts.rect
	if rect and rect[1] == px and rect[2] == py and rect[3] == sx and rect[4] == sy then
		return
	end
	local width, height = sx - px, sy - py
	local pad = mathMax(3, mathFloor(height * 0.045))
	local rowH = mathFloor(height * 0.1)
	local size = height - pad * 3 - rowH * 3
	local top = sy - pad
	local hueX = px + pad * 2 + size
	local hue = { hueX, top - size, hueX + mathMax(4, mathFloor(size * 0.11)), top }
	local mid = top - mathFloor(size * 0.5)
	local barH = mathMax(2, mathFloor(rowH * 0.36))
	local labelW = mathFloor(rowH * 0.9)
	local valueW = mathFloor(width * 0.19)
	local channels = {} ---@type table<integer, FlowUIColorPickerChannel>
	for i = 1, 3 do
		local rowTop = top - size - pad - rowH * (i - 1)
		local y = rowTop - mathFloor(rowH * 0.5)
		local y1 = y - mathFloor(barH * 0.5)
		channels[i] = {
			px + pad + labelW,
			y1,
			sx - pad - valueW,
			y1 + barH,
			top = rowTop,
			bottom = rowTop - rowH,
			y = y,
			letter = channelLetters[i],
			labelX = px + pad,
			valueX = sx - pad,
		}
	end
	self.parts = {
		rect = { px, py, sx, sy },
		pad = pad,
		field = { px + pad, top - size, px + pad + size, top },
		hue = hue,
		new = { hue[3] + pad, mid, sx - pad, top },
		previous = { hue[3] + pad, top - size, sx - pad, mid },
		knob = mathMax(2, mathFloor(rowH * 0.3)),
		fontSize = mathFloor(rowH * 0.55),
		channels = channels,
	}
end

---The part of the picker at mx, my: "field", "hue", "previous", a channel's number, "panel"
---elsewhere on it, or nil off it.
---@param mx number
---@param my number
---@return string|integer|nil
function ColorPicker:partAt(mx, my)
	local parts = self.parts
	if not (parts and within(parts.rect, mx, my)) then
		return nil
	end
	-- a little past an edge still picks it, as the field and the strip hold their ends
	local margin = mathFloor(parts.pad * 0.5)
	if within(parts.field, mx, my, margin) then
		return "field"
	elseif within(parts.hue, mx, my, margin) then
		return "hue"
	elseif within(parts.previous, mx, my) then
		return "previous"
	end
	for i, bar in ipairs(parts.channels) do
		if mx >= bar[1] - parts.knob and mx <= bar[3] + parts.knob and my >= bar.bottom and my <= bar.top then
			return i
		end
	end
	return "panel"
end

---A press on the picker. On the field, the hue strip or a bar it starts a drag, which moves the color
---there straight away; on the color it started from it puts that back.
---@param mx number
---@param my number
---@return boolean changed
---@return string|integer|nil part What was pressed, as partAt has it
function ColorPicker:press(mx, my)
	local part = self:partAt(mx, my)
	if part == "previous" then
		local c = self.color
		local r, g, b = c[1], c[2], c[3]
		self:setColor(self.previous)
		return r ~= c[1] or g ~= c[2] or b ~= c[3], part
	elseif part and part ~= "panel" then
		self.dragging = part
		return self:drag(mx, my), part
	end
	return false, part
end

---Moves what is being dragged to mx, my, held at its ends.
---@param mx number
---@param my number
---@return boolean changed
function ColorPicker:drag(mx, my)
	local part, parts, c = self.dragging, self.parts, self.color
	if not (part and parts) then
		return false
	end
	local r, g, b = c[1], c[2], c[3]
	local bar = type(part) == "number" and parts.channels[part]
	if part == "field" then
		local f = parts.field
		self.s = clamp01((mx - f[1]) / (f[3] - f[1]))
		self.v = clamp01((my - f[2]) / (f[4] - f[2]))
		c[1], c[2], c[3] = hsvToRgb(self.h, self.s, self.v)
	elseif part == "hue" then
		-- keeps the value, so a color brighter than full stays as bright
		local hue = parts.hue
		self.h = clamp01((my - hue[2]) / (hue[4] - hue[2]))
		c[1], c[2], c[3] = hsvToRgb(self.h, self.s, self.v)
	elseif bar then
		c[part] = clamp01((mx - bar[1]) / (bar[3] - bar[1])) * self.range
		local h, s, v = rgbToHsv(c[1], c[2], c[3])
		self.h, self.s, self.v = h or self.h, s or self.s, v
	end
	return r ~= c[1] or g ~= c[2] or b ~= c[3]
end

---Ends a drag.
function ColorPicker:release()
	self.dragging = nil
end

---Draws the picker where setRect laid it out. The text is the caller's to print: each of
---`parts.channels` has a `letter` to put at `labelX` and room for its value right-aligned at
---`valueX`, both centred on its `y`, at about `parts.fontSize`.
---@param hovered string|integer|nil The part under the cursor, as partAt has it; the color it started
---from lights up, as a press on it puts that back
---@param opacity number? Of the background. Defaults to `0.9`
function ColorPicker:draw(hovered, opacity)
	local parts, c, range = self.parts, self.color, self.range
	if not parts then
		return
	end
	local rect = parts.rect
	local RectRound = WG.FlowUI.Draw.RectRound
	opacity = opacity or 0.9
	local pad = parts.pad
	local border = mathMax(1, mathFloor(pad * 0.12))
	local cs = mathMax(2, mathFloor(pad * 0.6))
	gl.Texture(false)

	RectRound(rect[1] - border, rect[2] - border, rect[3] + border, rect[4] + border, cs, 1, 1, 1, 1, { 0, 0, 0, 0.3 })
	RectRound(
		rect[1],
		rect[2],
		rect[3],
		rect[4],
		cs,
		1,
		1,
		1,
		1,
		{ 0.24, 0.24, 0.24, opacity },
		{ 0.3, 0.3, 0.3, opacity }
	)

	-- the field: from white across to the hue at full, and from black up
	local f = parts.field
	DrawRim(f, border)
	local hr, hg, hb = hsvToRgb(self.h, 1, 1)
	local white, full = { 1, 1, 1, 1 }, { hr, hg, hb, 1 }
	gl.BeginEnd(GL.QUADS, DrawGradientQuad, f[1], f[2], f[3], f[4], white, full, full, white)
	local black, clear = { 0, 0, 0, 1 }, { 0, 0, 0, 0 }
	gl.BeginEnd(GL.QUADS, DrawGradientQuad, f[1], f[2], f[3], f[4], black, black, clear, clear)
	local ring = mathMax(3, mathFloor(pad * 0.55))
	DrawRing(
		mathFloor(f[1] + (f[3] - f[1]) * self.s + 0.5),
		mathFloor(f[2] + (f[4] - f[2]) * mathMin(1, self.v) + 0.5),
		ring,
		mathMax(1, mathFloor(ring * 0.35))
	)

	-- the hue strip, red at both ends, marked at the hue
	local hue = parts.hue
	DrawRim(hue, border)
	gl.BeginEnd(GL.QUADS, DrawHueStrip, hue[1], hue[2], hue[3], hue[4])
	local y = mathFloor(hue[2] + (hue[4] - hue[2]) * self.h + 0.5)
	local mark = mathMax(1, mathFloor(pad * 0.2))
	RectRound(hue[1] - mark * 2, y - mark * 2, hue[3] + mark * 2, y + mark * 2, mark, 1, 1, 1, 1, { 0, 0, 0, 0.6 })
	RectRound(hue[1] - mark, y - mark, hue[3] + mark, y + mark, 1, 1, 1, 1, 1, white)

	-- Each bar runs its channel from none to full with the other two as they are. In a picker whose
	-- channels go past full, the rest of the bar stays at full, with a mark where full is.
	local shown = { clamp01(c[1]), clamp01(c[2]), clamp01(c[3]) }
	for i, bar in ipairs(parts.channels) do
		DrawRim(bar, border)
		local from = { shown[1], shown[2], shown[3], 1 } ---@type table<integer, number>
		local to = { shown[1], shown[2], shown[3], 1 } ---@type table<integer, number>
		from[i], to[i] = 0, mathMin(1, range)
		local knee = bar[3]
		if range > 1 then
			knee = mathFloor(bar[1] + (bar[3] - bar[1]) / range + 0.5)
			gl.BeginEnd(GL.QUADS, DrawGradientQuad, knee, bar[2], bar[3], bar[4], to, to, to, to)
		end
		gl.BeginEnd(GL.QUADS, DrawGradientQuad, bar[1], bar[2], knee, bar[4], from, to, to, from)
		if range > 1 then
			RectRound(knee, bar[2] - border * 2, knee + border, bar[4] + border * 2, 1, 0, 0, 0, 0, { 1, 1, 1, 0.5 })
		end
		WG.FlowUI.Draw.SliderKnob(mathFloor(bar[1] + (bar[3] - bar[1]) * c[i] / range + 0.5), bar.y, parts.knob)
	end

	-- the color picked, over the one it started from
	local new, previous, p = parts.new, parts.previous, self.previous
	DrawRim({ new[1], previous[2], new[3], new[4] }, border)
	RectRound(new[1], new[2], new[3], new[4], 1, 0, 0, 0, 0, { shown[1], shown[2], shown[3], 1 })
	RectRound(
		previous[1],
		previous[2],
		previous[3],
		previous[4],
		1,
		0,
		0,
		0,
		0,
		{ clamp01(p[1]), clamp01(p[2]), clamp01(p[3]), 1 }
	)
	if hovered == "previous" then
		WG.FlowUI.Draw.RectRoundOutline(
			previous[1],
			previous[2],
			previous[3],
			previous[4],
			1,
			mathMax(2, mark * 2),
			0,
			0,
			0,
			0,
			{ 1, 1, 1, 0.7 },
			{ 1, 1, 1, 0 }
		)
	end
	gl.Color(1, 1, 1, 1)
end

Initialize()
