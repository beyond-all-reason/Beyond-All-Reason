local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Quick Build (mex/geo)",
		desc = "Adds ability to quickly place or upgrade mex/geothermal by right clicking.",
		author = "Hobo Joe, based on work by Google Frog, NTG, Chojin, Doo, Floris, and Tarte",
		version = "1.0",
		date = "Jan 2024",
		license = "GNU GPL, v2 or later",
		layer = 1000,
		enabled = true,
	}
end

-- Localized Spring API for performance
local spTraceScreenRay = Spring.TraceScreenRay
local spGetMouseState = Spring.GetMouseState
local spSetMouseCursor = Spring.SetMouseCursor
local spGetModKeyState = Spring.GetModKeyState

local CMD_RECLAIM = CMD.RECLAIM

local spGetActiveCommand = Spring.GetActiveCommand
local spGetUnitDefID = Spring.GetUnitDefID
local spGetUnitPosition = Spring.GetUnitPosition

local mathAbs = math.abs
local mathHuge = math.huge
local mathDistance2dSquared = math.distance2dSquared
local mathPiHalf = math.pi / 2

-- Squared activation distances. Keep the familiar minimum; larger mex placement areas extend it per spot.
local geoPlacementRadius = 5000
local mexPlacementRadius = 2000
local mexPlacementPadding = 16 -- one build-grid step beyond the outermost placement
local mexActivationRadii = setmetatable({}, { __mode = "k" })

local mexConstructors
local geoConstructors
local mexBuildings = {} ---@type table<UnitDefID, number?>
local geoBuildings

local bestGeo
local bestMex

local unitShape = false
local activeShape

---@type { x: number, y: number, z: number }?
local selectedSpot
local selectedPos
---@type UnitDefID?
local selectedMex
---@type UnitDefID?
local selectedGeo
local showMexUpgradeCursor = false

local metalMap = false
local buildCmd = {} ---@type table[]
---@class QuickMexPress
---@field x integer
---@field y integer
---@field mex UnitDefID
---@field spot? {x: number, y: number, z: number}
---@field thresholdSquared number
---@field upgrade boolean
---@field radius? number

---@type QuickMexPress?
local mexPress

-- Pre-allocated reusable tables to avoid per-update allocations
---@type { x: number, y: number, z: number }
local reusePos = { x = 0, y = 0, z = 0 }
local reuseCmdPos = { 0, 0, 0 }
local reuseUnitShape = { 0, 0, 0, 0, 0, 0 }

local updateTime = 0.0
local lastMx, lastMy = -1, -1
local selectionDirty = true

local isCloakableBuilder = {}
for unitDefID, unitDef in pairs(UnitDefs) do
	if unitDef.buildOptions[1] and unitDef.canCloak then
		isCloakableBuilder[unitDefID] = true
	end
end
local spGetUnitStates = Spring.GetUnitStates
local function unitIsCloaked(uDefId)
	return isCloakableBuilder[spGetUnitDefID(uDefId)] and select(5, spGetUnitStates(uDefId, false, true))
end

---@type table
local spotFinder
---@type table
local spotBuilder

local function getMexActivationRadiusSquared(spot)
	local radiusSquared = mexActivationRadii[spot]
	if not radiusSquared then
		local radius = math.sqrt(spotFinder.GetMexPlacementRadiusSquared(spot)) + mexPlacementPadding
		radiusSquared = math.max(mexPlacementRadius, radius * radius)
		mexActivationRadii[spot] = radiusSquared
	end
	return radiusSquared
end

function widget:Initialize()
	if not WG.DrawUnitShapeGL4 then
		widgetHandler:RemoveWidget()
		return
	end

	if not WG.resource_spot_builder or not WG.resource_spot_finder then
		Spring.Echo("Quick Build Extractor: the mex/geo resource spot API is missing, disabling")
		widgetHandler:RemoveWidget()
		return
	end

	-- Read-only preview command: {unitDefID, x, y, z, facing, teamID}.
	WG.QuickBuildExtractor = {
		GetPreviewCommand = function()
			return buildCmd[1]
		end,
	}

	spotBuilder = WG.resource_spot_builder
	spotFinder = WG.resource_spot_finder

	mexConstructors = spotBuilder.GetMexConstructors()
	geoConstructors = spotBuilder.GetGeoConstructors()

	mexBuildings = spotBuilder.GetMexBuildings()
	geoBuildings = spotBuilder.GetGeoBuildings()

	local metalSpots = spotFinder.metalSpotsList
	if not metalSpots or (#metalSpots > 0 and #metalSpots <= 2) then
		metalMap = true
	end
end

local function clearGhostBuild()
	if WG.DrawUnitShapeGL4 and activeShape then
		WG.StopDrawUnitShapeGL4(activeShape)
		activeShape = nil
	end
	selectedMex = nil
	selectedGeo = nil
	showMexUpgradeCursor = false
	selectedSpot = nil
	selectedPos = nil
	buildCmd[1] = nil
	lastMx, lastMy = -1, -1
end

local function drawBuildPreview(cmd)
	if not cmd then
		clearGhostBuild()
		return
	end

	buildCmd[1] = cmd
	if activeShape and unitShape then
		for i = 1, 6 do
			if unitShape[i] ~= cmd[i] then
				WG.StopDrawUnitShapeGL4(activeShape)
				activeShape = nil
				break
			end
		end
	end
	reuseUnitShape[1] = mathAbs(cmd[1])
	for i = 2, 6 do
		reuseUnitShape[i] = cmd[i]
	end
	unitShape = reuseUnitShape

	if not activeShape and WG.DrawUnitShapeGL4 then
		activeShape = WG.DrawUnitShapeGL4(
			unitShape[1],
			unitShape[2],
			unitShape[3],
			unitShape[4],
			unitShape[5] * mathPiHalf,
			0.66,
			unitShape[6],
			0.15,
			0.3
		)
	end
end

local selectedUnits = Spring.GetSelectedUnits()
function widget:SelectionChanged(sel)
	mexPress = nil
	selectedUnits = sel
	bestMex = spotBuilder.GetBestExtractorFromBuilders(selectedUnits, mexConstructors, mexBuildings)
	bestGeo = spotBuilder.GetBestExtractorFromBuilders(selectedUnits, geoConstructors, geoBuildings)
	selectionDirty = true
end

local function updatePreview(mx, my)
	if not selectedUnits or #selectedUnits == 0 then
		clearGhostBuild()
		return
	end

	-- Don't do anything with cloaked units
	if #selectedUnits == 1 and unitIsCloaked(selectedUnits[1]) then
		clearGhostBuild()
		return
	end

	local _, activeCmd = spGetActiveCommand()
	if activeCmd and (activeCmd < 0 or activeCmd == CMD_RECLAIM) then
		clearGhostBuild()
		return
	end

	if not bestMex and not bestGeo then
		clearGhostBuild()
		return
	end

	-- Keep checking a hovered upgrade while the target can change under a stationary cursor.
	if mx == lastMx and my == lastMy and not selectionDirty and not showMexUpgradeCursor then
		return
	end
	lastMx, lastMy = mx, my
	selectionDirty = false

	local extractor
	selectedPos = nil
	selectedMex = nil
	selectedGeo = nil
	showMexUpgradeCursor = false
	selectedSpot = nil

	-- First check unit under cursor. If it's an extractor, see if there's valid upgrades
	-- If it's not an extractor, simply exit
	local type, rayParams = spTraceScreenRay(mx, my)
	local unitUuid = type == "unit" and rayParams
	local unitDefID = type == "unit" and spGetUnitDefID(rayParams)

	if unitUuid and unitDefID then
		local unitIsMex = mexBuildings[unitDefID]
		local unitIsGeo = geoBuildings[unitDefID]
		if unitIsMex or unitIsGeo then
			local x, y, z = spGetUnitPosition(unitUuid)

			extractor = unitIsMex and bestMex or bestGeo
			if not extractor then
				clearGhostBuild()
				return
			end
			local canUpgrade = spotBuilder.ExtractorCanBeUpgraded(unitUuid, extractor)
			if not canUpgrade then
				clearGhostBuild()
				return
			end

			reusePos.x = x
			reusePos.y = y
			reusePos.z = z
			selectedPos = reusePos
			if unitIsMex then
				if mexBuildings[extractor] then
					local fromTech = math.floor(tonumber(UnitDefs[unitDefID].customParams.techlevel) or 1)
					local toTech = math.floor(tonumber(UnitDefs[extractor].customParams.techlevel) or 1)
					showMexUpgradeCursor = fromTech == 1 and toTech == 2
				end
				selectedMex = bestMex
				selectedSpot = spotFinder.GetClosestMexSpot(x, z)
			else
				selectedGeo = bestGeo
				selectedSpot = spotFinder.GetClosestGeoSpot(x, z)
			end
		else
			clearGhostBuild()
			return
		end
	elseif not metalMap then
		-- If no valid units, check cursor position against extractor spots
		local _, groundPos = spTraceScreenRay(mx, my, true, false, false, true)
		if not groundPos or not groundPos[1] then
			clearGhostBuild()
			return
		end
		local gpx, gpz = groundPos[1], groundPos[3]
		reusePos.x = gpx
		reusePos.y = groundPos[2]
		reusePos.z = gpz
		selectedPos = reusePos
		local nearestMex = spotFinder.GetClosestMexSpot(gpx, gpz)
		local nearestGeo = spotFinder.GetClosestGeoSpot(gpx, gpz)

		local mexDist = mathHuge
		local mexRadiusSquared = mexPlacementRadius
		local geoDist = mathHuge
		if nearestMex and bestMex then
			mexDist = mathDistance2dSquared(nearestMex.x, nearestMex.z, gpx, gpz)
			mexRadiusSquared = getMexActivationRadiusSquared(nearestMex)
		end
		if nearestGeo and bestGeo then
			geoDist = mathDistance2dSquared(nearestGeo.x, nearestGeo.z, gpx, gpz)
		end

		-- Figure out if mex or geo is in range
		if mexDist < mathHuge and mexDist < geoDist and mexDist <= mexRadiusSquared then
			selectedMex = bestMex
			extractor = bestMex
			selectedSpot = nearestMex
		elseif geoDist < mathHuge and geoDist < mexDist and geoDist < geoPlacementRadius then
			selectedGeo = bestGeo
			extractor = bestGeo
			selectedSpot = nearestGeo
		else
			clearGhostBuild()
			return
		end

		local canBuild = spotBuilder.ExtractorCanBeBuiltOnSpot(selectedSpot, extractor)
		if not canBuild then
			clearGhostBuild()
			return
		end
	end

	-- Set up ghost
	if extractor and (selectedSpot or (selectedPos and metalMap)) then
		-- Use the cursor position to choose the nearest valid placement, just like extractor snap.
		local src = selectedPos or selectedSpot
		reuseCmdPos[1] = src.x
		reuseCmdPos[2] = src.y
		reuseCmdPos[3] = src.z
		local cmd = spotBuilder.PreviewExtractorCommand(reuseCmdPos, extractor, selectedSpot, metalMap)
		drawBuildPreview(cmd)
	else
		clearGhostBuild()
	end
end

---@param press QuickMexPress
---@param x integer
---@param y integer
local function updateMexDrag(press, x, y)
	press.radius = nil
	if Spring.IsAboveMiniMap(x, y) then
		clearGhostBuild()
		return
	end

	local spot = press.spot
	local _, pos = spTraceScreenRay(x, y, true, false, false, true)
	local areaMex = WG.areamex
	if
		spot
		and pos
		and areaMex
		and areaMex.hasOtherBuildableSpot
		and mathDistance2dSquared(x, y, press.x, press.y) > press.thresholdSquared
	then
		local radius = math.sqrt(mathDistance2dSquared(spot.x, spot.z, pos[1], pos[3]))
		local _, _, _, shift = spGetModKeyState()
		if areaMex.hasOtherBuildableSpot(spot, radius, press.mex, shift) then
			press.radius = radius
			clearGhostBuild()
			return
		end
	end

	if press.upgrade or not spot or (x == press.x and y == press.y) then
		lastMx, lastMy = -1, -1
		updatePreview(press.x, press.y)
		if selectedMex ~= press.mex or selectedSpot ~= spot then
			clearGhostBuild()
		end
	elseif pos then
		drawBuildPreview(spotBuilder.PreviewExtractorCommand(pos, press.mex, spot, metalMap))
	else
		clearGhostBuild()
	end
end

function widget:Update(dt)
	updateTime = updateTime + dt
	if updateTime >= 0.05 then
		updateTime = 0
		local mx, my = spGetMouseState()
		if mexPress then
			updateMexDrag(mexPress, mx, my)
		else
			updatePreview(mx, my)
		end
	end

	if mexPress and mexPress.radius then
		spSetMouseCursor("areamex")
	elseif showMexUpgradeCursor and buildCmd[1] then
		spSetMouseCursor("upgmex")
	end
end

---@param x integer
---@param y integer
function widget:MousePress(x, y, button)
	if button ~= 3 or mexPress or Spring.IsAboveMiniMap(x, y) then
		return false
	end

	-- A click can arrive before the next throttled hover update.
	lastMx, lastMy = -1, -1
	updatePreview(x, y)
	if not buildCmd[1] then
		return false
	end

	if selectedMex and not select(2, spGetActiveCommand()) then
		local threshold = Spring.GetConfigInt("MouseDragCircleCommandThreshold", 4)
		mexPress = {
			x = x,
			y = y,
			spot = selectedSpot,
			mex = selectedMex,
			thresholdSquared = threshold * threshold,
			upgrade = showMexUpgradeCursor,
		}
		return true
	elseif selectedGeo then
		local _, _, _, shift = spGetModKeyState()
		spotBuilder.ApplyPreviewCmds(buildCmd, geoConstructors, shift, true)
		return true
	end
	return false
end

---@param x integer
---@param y integer
function widget:MouseMove(x, y, _dx, _dy, button)
	if mexPress and button == 3 then
		updateMexDrag(mexPress, x, y)
	end
end

-- Match Recoil's DrawSelectCircle, including the additive fill and center post.
local function drawAreaCylinder(x, z, radius, bottom, top)
	local segments = 128
	local step = 2 * math.pi / segments
	gl.BeginEnd(GL.QUAD_STRIP, function()
		for i = 0, segments do
			local angle = (i % segments) * step
			local vx, vz = x + radius * math.sin(angle), z + radius * math.cos(angle)
			gl.Vertex(vx, top, vz)
			gl.Vertex(vx, bottom, vz)
		end
	end)
	gl.BeginEnd(GL.TRIANGLE_FAN, function()
		for i = 0, segments - 1 do
			local angle = i * step
			gl.Vertex(x + radius * math.sin(angle), top, z + radius * math.cos(angle))
		end
	end)
	gl.BeginEnd(GL.TRIANGLE_FAN, function()
		for i = segments - 1, 0, -1 do
			local angle = i * step
			gl.Vertex(x + radius * math.sin(angle), bottom, z + radius * math.cos(angle))
		end
	end)
end

local function drawAreaPreview(x, y, z, radius)
	gl.PushAttrib()
	gl.Texture(false)
	gl.Fog(false)
	gl.Color(0.5, 0.5, 0.5, 0.25)

	local _, stencil = gl.GetFixedState("stencil")
	if gl.DepthClamp and stencil.GL_STENCIL_BITS > 0 then
		local _, _, minHeight, maxHeight = Spring.GetGroundExtremes()
		gl.Blending(GL.SRC_ALPHA, GL.ONE)
		gl.DepthMask(false)
		gl.Culling(false)
		gl.DepthTest(true)
		gl.DepthClamp(true)
		gl.ColorMask(false, false, false, false)
		gl.StencilTest(true)
		gl.StencilMask(1)
		gl.StencilFunc(GL.ALWAYS, 0, 1)
		gl.StencilOp(GL.KEEP, GL.INCR, GL.KEEP)
		drawAreaCylinder(x, z, radius, minHeight - 250, maxHeight + 10000)

		gl.DepthTest(false)
		gl.StencilFunc(GL.NOTEQUAL, 0, 1)
		gl.StencilOp(GL.ZERO, GL.ZERO, GL.ZERO)
		gl.ColorMask(true, true, true, true)
		gl.Culling(GL.FRONT)
		drawAreaCylinder(x, z, radius, minHeight - 250, maxHeight + 10000)

		gl.DepthClamp(false)
		gl.StencilTest(false)
		gl.Culling(false)
		gl.DepthTest(true)
		gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
		gl.Color(0.5, 0.5, 0.5, 0.9)
		gl.LineWidth(2)
		local ground = math.max(0, Spring.GetGroundHeight(x, z))
		gl.BeginEnd(GL.LINES, function()
			gl.Vertex(x, ground, z)
			gl.Vertex(x, ground + 128, z)
		end)
	else
		gl.DepthTest(false)
		gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
		gl.BeginEnd(GL.TRIANGLE_FAN, function()
			gl.Vertex(x, y, z)
			for i = 0, 40 do
				local angle = i * math.pi / 20
				local vx, vz = x + radius * math.cos(angle), z + radius * math.sin(angle)
				gl.Vertex(vx, math.max(0, Spring.GetGroundHeight(vx, vz)), vz)
			end
		end)
	end
	gl.PopAttrib()
end

function widget:DrawWorld()
	if mexPress and mexPress.spot and mexPress.radius then
		local spot = mexPress.spot
		drawAreaPreview(spot.x, spot.y, spot.z, mexPress.radius)
	end
end

---@param x integer
---@param y integer
function widget:MouseRelease(x, y, button)
	if button ~= 3 or not mexPress then
		return false
	end
	updateMexDrag(mexPress, x, y)
	local press = mexPress
	mexPress = nil
	local _, _, _, _, _, offscreen = spGetMouseState()
	local _, activeCmd = spGetActiveCommand()
	if
		offscreen
		or Spring.IsAboveMiniMap(x, y)
		or activeCmd
		or (#selectedUnits == 1 and unitIsCloaked(selectedUnits[1]))
	then
		clearGhostBuild()
		return false
	end
	local _, _, _, shift = spGetModKeyState()
	if press.spot and press.radius then
		WG.areamex.buildArea(press.spot.x, press.spot.z, press.radius, press.mex, shift)
	elseif buildCmd[1] then
		spotBuilder.ApplyPreviewCmds(buildCmd, mexConstructors, shift, true)
	end
	lastMx, lastMy = -1, -1
	return true
end

function widget:Shutdown()
	WG.QuickBuildExtractor = nil
	clearGhostBuild()
end
