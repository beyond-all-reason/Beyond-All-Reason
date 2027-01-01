local widget = widget ---@type Widget
local areaPreview = require("modules/graphics/area_command_preview").New()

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

local spGetActiveCommand = Spring.GetActiveCommand
local spGetUnitDefID = Spring.GetUnitDefID
local spGetUnitPosition = Spring.GetUnitPosition
local spTestBuildOrder = Spring.TestBuildOrder

local mathAbs = math.abs
local mathHuge = math.huge
local mathDistance2dSquared = math.distance2dSquared
local mathPiHalf = math.pi / 2

-- Squared distances from the spot center within which a right-click starts a quick build. They are fixed, so
-- the same click is a build or a move on every map. Holding the button reaches the rest of a larger spot.
local geoPlacementRadius = 5000
local mexPlacementRadius = 2000

---@type table<UnitID, ResourceSpotConstructor?>
local mexConstructors = {}
local geoConstructors
local mexBuildings = {} ---@type table<UnitDefID, number?>
local geoBuildings

local bestGeo
local bestMex

local unitShape = false ---@type false|number[]
local activeShape
-- The extractor at the cursor and the line from it to the preview, as extractor snap shows them.
local cursorShape
---@type { x: number, y: number, z: number }
local cursorPos = { x = 0, y = 0, z = 0 }
local cursorTarget ---@type table? the preview command the line leads to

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
---@class (private) QuickBuildPress
---@field x integer
---@field y integer
---@field extractor UnitDefID
---@field geo boolean
---@field spot? {x: number, y: number, z: number}
---@field thresholdSquared number
---@field upgradeTarget? UnitID
---@field radius? number
---@field removeTags? table<UnitID, integer>

---@type QuickBuildPress?
local buildPress

-- Pre-allocated reusable tables to avoid per-update allocations
---@type { x: number, y: number, z: number }
local reusePos = { x = 0, y = 0, z = 0 }
local reuseCmdPos = { 0, 0, 0 }
local reuseUnitShape = { 0, 0, 0, 0, 0, 0 }

local updateTime = 0.0
local lastMx, lastMy = -1, -1
local lastGx, lastGz ---@type number?, number?
local previewAge = 0
local PREVIEW_MAX_AGE = 5 -- updates, a quarter of a second
local selectionDirty = true

local isCloakableBuilder = {}
for unitDefID, unitDef in pairs(UnitDefs) do
	if unitDef.buildOptions[1] and unitDef.canCloak then
		isCloakableBuilder[unitDefID] = true
	end
end
local spGetUnitStates = Spring.GetUnitStates
local selectedCloakableBuilders = {} ---@type integer[]

-- Starting a build decloaks the builder, so a cloaked builder keeps its normal right-click orders.
local function hasCloakedBuilder()
	for i = 1, #selectedCloakableBuilders do
		if select(5, spGetUnitStates(selectedCloakableBuilders[i], false, true)) then
			return true
		end
	end
	return false
end

---@type table
local spotFinder
---@type table
local spotBuilder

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

	local metalSpots = spotFinder.allMetalSpots
	if not metalSpots or (#metalSpots > 0 and #metalSpots <= 2) then
		metalMap = true
	end
end

-- The ground behind the minimap or a PIP is not what a click there targets.
local function isAboveMap(x, y)
	return Spring.IsAboveMiniMap(x, y) or (WG.guiPip and WG.guiPip.IsAbove(x, y))
end

local function stopShape(shape)
	if shape and WG.StopDrawUnitShapeGL4 then
		WG.StopDrawUnitShapeGL4(shape)
	end
end

local function clearCursorGhost()
	stopShape(cursorShape)
	cursorShape = nil
	cursorTarget = nil
end

-- Shows the extractor where the cursor points whenever the preview snapped away from it.
local function updateCursorGhost(cmd)
	if not WG.DrawUnitShapeGL4 then
		clearCursorGhost()
		return
	end
	local mx, my = spGetMouseState()
	local _, pos = spTraceScreenRay(mx, my, true, false, false, true)
	if not pos or not pos[1] then
		clearCursorGhost()
		return
	end
	local unitDefID = mathAbs(cmd[1]) ---@as UnitDefID
	local x, y, z = Spring.Pos2BuildPos(unitDefID, pos[1], pos[2], pos[3], cmd[5])
	if not x or mathDistance2dSquared(x, z, cmd[2], cmd[4]) < 1 then
		clearCursorGhost()
		return
	end
	local target = cursorTarget
	if
		cursorShape
		and (
			cursorPos.x ~= x
			or cursorPos.y ~= y
			or cursorPos.z ~= z
			or not target
			or target[1] ~= cmd[1]
			or target[5] ~= cmd[5]
		)
	then
		stopShape(cursorShape)
		cursorShape = nil
	end
	cursorPos.x, cursorPos.y, cursorPos.z = x, y, z
	cursorTarget = cmd
	if not cursorShape then
		cursorShape = WG.DrawUnitShapeGL4(unitDefID, x, y, z, cmd[5] * mathPiHalf, 0.4, cmd[6], 0.15, 0.3)
	end
end

local function clearGhostBuild()
	stopShape(activeShape)
	activeShape = nil
	clearCursorGhost()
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
				stopShape(activeShape)
				activeShape = nil
				break
			end
		end
	end
	reuseUnitShape[1] = mathAbs(cmd[1]) ---@as UnitDefID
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
local mexAlternatives = {} ---@type UnitDefID[]

local function updateMexAlternatives()
	mexAlternatives = {}
	local seen = {}
	for i = 1, #selectedUnits do
		local constructor = mexConstructors[selectedUnits[i]]
		if constructor then
			for _, building in ipairs(constructor.building) do
				local mex = -building
				---@cast mex UnitDefID
				if mex ~= bestMex and not seen[mex] then
					seen[mex] = true
					mexAlternatives[#mexAlternatives + 1] = mex
				end
			end
		end
	end
	table.sort(mexAlternatives, function(a, b)
		return mexBuildings[a] > mexBuildings[b] or (mexBuildings[a] == mexBuildings[b] and a < b)
	end)
end

function widget:SelectionChanged(sel)
	buildPress = nil
	selectedUnits = sel
	selectedCloakableBuilders = {}
	for i = 1, #sel do
		if isCloakableBuilder[spGetUnitDefID(sel[i])] then
			selectedCloakableBuilders[#selectedCloakableBuilders + 1] = sel[i]
		end
	end
	bestMex = spotBuilder.GetBestExtractorFromBuilders(selectedUnits, mexConstructors, mexBuildings)
	updateMexAlternatives()
	bestGeo = spotBuilder.GetBestExtractorFromBuilders(selectedUnits, geoConstructors, geoBuildings)
	selectionDirty = true
end

---@param extractor UnitDefID
local function getExtractorTechLevel(extractor)
	return math.floor(tonumber(UnitDefs[extractor].customParams.techlevel) or 1)
end

local function previewCandidate(extractor, unitID, unitDefID)
	if unitID and not spotBuilder.ExtractorCanBeUpgraded(unitID, extractor) then
		return nil
	end
	local currentYield = unitDefID and mexBuildings[unitDefID]
	local candidateYield = mexBuildings[extractor]
	if
		currentYield
		and candidateYield
		and candidateYield <= currentYield
		and getExtractorTechLevel(extractor) <= getExtractorTechLevel(unitDefID)
	then
		return nil
	end
	local cmd = spotBuilder.PreviewExtractorCommand(reuseCmdPos, extractor, selectedSpot, metalMap)
	-- Occupied spots bypass the placement search in PreviewExtractorCommand.
	if cmd and unitID and spTestBuildOrder(cmd[1], cmd[2], cmd[3], cmd[4], cmd[5]) == 0 then
		return nil
	end
	return cmd
end

local function updatePreview(mx, my)
	if not selectedUnits or #selectedUnits == 0 then
		clearGhostBuild()
		return
	end

	if hasCloakedBuilder() then
		clearGhostBuild()
		return
	end

	if isAboveMap(mx, my) then
		clearGhostBuild()
		return
	end

	local _, activeCmd = spGetActiveCommand()
	if activeCmd then
		clearGhostBuild()
		return
	end

	if not bestMex and not bestGeo then
		clearGhostBuild()
		return
	end

	-- The preview is kept while nothing it depends on has changed. The cursor can rest while the camera
	-- moves the ground under it, so the ground position is compared as well. Buildings and queues
	-- change without any input, so the preview is also rebuilt after a few updates.
	local _, hoverPos = spTraceScreenRay(mx, my, true, false, false, true)
	local gx, gz = hoverPos and hoverPos[1], hoverPos and hoverPos[3]
	previewAge = previewAge + 1
	if
		mx == lastMx
		and my == lastMy
		and gx == lastGx
		and gz == lastGz
		and previewAge < PREVIEW_MAX_AGE
		and not selectionDirty
		and not showMexUpgradeCursor
	then
		return
	end
	lastMx, lastMy, lastGx, lastGz = mx, my, gx, gz
	previewAge = 0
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
	local unitUuid = type == "unit" and rayParams or nil
	---@cast unitUuid UnitID?
	local unitDefID = unitUuid and spGetUnitDefID(unitUuid)

	if unitUuid and unitDefID then
		local unitIsMex = mexBuildings[unitDefID]
		local unitIsGeo = geoBuildings[unitDefID]
		if unitIsMex or unitIsGeo then
			local x, y, z = spGetUnitPosition(unitUuid)

			reusePos.x = x
			reusePos.y = y
			reusePos.z = z
			selectedPos = reusePos
			if unitIsMex then
				extractor = bestMex
				selectedMex = bestMex
				selectedSpot = spotFinder.GetClosestMexSpot(x, z)
			elseif bestGeo and getExtractorTechLevel(bestGeo) > getExtractorTechLevel(unitDefID) then
				extractor = bestGeo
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
		local geoDist = mathHuge
		if nearestMex and bestMex then
			mexDist = mathDistance2dSquared(nearestMex.x, nearestMex.z, gpx, gpz)
		end
		if nearestGeo and bestGeo then
			geoDist = mathDistance2dSquared(nearestGeo.x, nearestGeo.z, gpx, gpz)
		end

		-- Figure out if mex or geo is in range
		if mexDist < mathHuge and mexDist < geoDist and mexDist < mexPlacementRadius then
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

		-- An extractor already on the spot is only upgraded by hovering it directly
		if spotBuilder.SpotHasExtractor(selectedSpot) then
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
		local cmd = previewCandidate(extractor, unitUuid, unitDefID)
		if not cmd and selectedMex then
			for _, mex in ipairs(mexAlternatives) do
				cmd = previewCandidate(mex, unitUuid, unitDefID)
				if cmd then
					selectedMex = mex
					break
				end
			end
		end
		if cmd and selectedMex and unitDefID then
			showMexUpgradeCursor = getExtractorTechLevel(unitDefID) == 1 and getExtractorTechLevel(selectedMex) == 2
		end
		drawBuildPreview(cmd)
		return unitUuid
	else
		clearGhostBuild()
	end
end

---@param press QuickBuildPress
---@param x integer
---@param y integer
local function updatePressDrag(press, x, y)
	press.radius = nil
	if isAboveMap(x, y) then
		clearGhostBuild()
		return
	end

	local spot = press.spot
	local _, pos = spTraceScreenRay(x, y, true, false, false, true)
	local areaMex = WG.areamex
	if
		spot
		and not press.geo
		and pos
		and areaMex
		and areaMex.hasOtherBuildableSpot
		and mathDistance2dSquared(x, y, press.x, press.y) > press.thresholdSquared
	then
		local radius = math.sqrt(mathDistance2dSquared(spot.x, spot.z, pos[1], pos[3]))
		local _, _, _, shift = spGetModKeyState()
		if areaMex.hasOtherBuildableSpot(spot, radius, press.extractor, shift) then
			press.radius = radius
			clearGhostBuild()
			return
		end
	end

	if press.upgradeTarget or not spot or (x == press.x and y == press.y) then
		lastMx, lastMy = -1, -1
		local target = updatePreview(press.x, press.y)
		if target ~= press.upgradeTarget or (selectedMex or selectedGeo) ~= press.extractor or selectedSpot ~= spot then
			clearGhostBuild()
		end
	elseif pos and not spotBuilder.SpotHasExtractor(spot) then
		drawBuildPreview(spotBuilder.PreviewExtractorCommand(pos, press.extractor, spot, metalMap))
	else
		clearGhostBuild()
	end
end

function widget:Update(dt)
	if buildPress and not widgetHandler:IsMouseOwner() then
		buildPress = nil
		clearGhostBuild()
	end
	if
		not widgetHandler:ModalAllows(widget)
		or select(2, spGetActiveCommand())
		or (WG.WaypointDragger and WG.WaypointDragger.GetBuildPreview())
	then
		buildPress = nil
		clearGhostBuild()
		return
	end
	if not WG.DrawUnitShapeGL4 then
		activeShape = nil
	end
	updateTime = updateTime + dt
	if updateTime >= 0.05 then
		updateTime = 0
		local mx, my = spGetMouseState()
		if buildPress then
			updatePressDrag(buildPress, mx, my)
		else
			updatePreview(mx, my)
		end
	end

	-- The extractor at the cursor follows the mouse every frame; the preview itself runs on the timer.
	if buildCmd[1] then
		updateCursorGhost(buildCmd[1])
	end

	-- Set the cursor every frame to avoid flicker. The rest of the work runs on the timer.
	if buildPress and buildPress.radius then
		spSetMouseCursor("areamex")
	elseif showMexUpgradeCursor and buildCmd[1] then
		spSetMouseCursor("upgmex")
	end
end

---@param mex UnitDefID
local function insideMexFootprint(mex, dx, dz, facing)
	local def = UnitDefs[mex]
	if not def then
		return false
	end
	local width, depth = def.xsize, def.zsize
	if facing % 2 == 1 then
		width, depth = depth, width
	end
	local halfSquare = Game.squareSize * 0.5
	return mathAbs(dx) < width * halfSquare and mathAbs(dz) < depth * halfSquare
end

-- A drag can place a mex outside the activation radius. Only the queued footprint should claim that click.
---@param mx integer
---@param my integer
---@return table<UnitID, integer>?
local function queuedMexAtCursor(mx, my)
	if not bestMex or metalMap or selectedGeo or hasCloakedBuilder() or select(2, spGetActiveCommand()) then
		return
	end
	local kind, pos = spTraceScreenRay(mx, my)
	if kind ~= "ground" or not pos or not pos[1] or not pos[3] then
		return
	end

	local tags
	for _, unitID in ipairs(selectedUnits) do
		if mexConstructors[unitID] then
			for i = Spring.GetUnitCommandCount(unitID) or 0, 1, -1 do
				local id, _, tag, x, _, z, facing = Spring.GetUnitCurrentCommand(unitID, i)
				if id and id < 0 and tag and x and z then
					local mex = -id
					---@cast mex UnitDefID
					if mexBuildings[mex] and insideMexFootprint(mex, pos[1] - x, pos[3] - z, facing or 0) then
						tags = tags or {}
						tags[unitID] = tag
						break
					end
				end
			end
		end
	end
	return tags
end

---@param x integer
---@param y integer
function widget:MousePress(x, y, button)
	if button ~= 3 or (buildPress and widgetHandler:IsMouseOwner()) or isAboveMap(x, y) then
		return false
	end

	buildPress = nil
	-- A click can arrive before the next throttled hover update.
	lastMx, lastMy = -1, -1
	local upgradeTarget = updatePreview(x, y)
	local removeTags = queuedMexAtCursor(x, y)
	if not buildCmd[1] and not removeTags then
		return false
	end

	local extractor = selectedMex or selectedGeo or (removeTags and bestMex)
	if extractor then
		local threshold = Spring.GetConfigInt("MouseDragCircleCommandThreshold", 4)
		buildPress = {
			x = x,
			y = y,
			spot = selectedSpot,
			extractor = extractor,
			geo = selectedGeo ~= nil,
			thresholdSquared = threshold * threshold,
			upgradeTarget = upgradeTarget,
			removeTags = removeTags,
		}
		return true
	end
	return false
end

---@param x integer
---@param y integer
function widget:MouseMove(x, y, _dx, _dy, button)
	if buildPress and button == 3 then
		updatePressDrag(buildPress, x, y)
	end
end

---@param x integer
---@param y integer
function widget:MouseRelease(x, y, button)
	if button ~= 3 or not buildPress then
		return false
	end
	updatePressDrag(buildPress, x, y)
	local press = buildPress
	buildPress = nil
	local _, _, _, _, _, offscreen = spGetMouseState()
	local _, activeCmd = spGetActiveCommand()
	if offscreen or isAboveMap(x, y) or activeCmd or hasCloakedBuilder() then
		clearGhostBuild()
		return false
	end
	local _, _, _, shift = spGetModKeyState()
	if press.spot and press.radius then
		WG.areamex.buildArea(press.spot.x, press.spot.z, press.radius, press.extractor, shift)
	elseif press.removeTags and mathDistance2dSquared(x, y, press.x, press.y) <= press.thresholdSquared then
		for unitID, tag in pairs(press.removeTags) do
			Spring.GiveOrderToUnit(unitID, CMD.REMOVE, { tag }, 0)
		end
		clearGhostBuild()
	elseif buildCmd[1] then
		spotBuilder.ApplyPreviewCmds(buildCmd, press.geo and geoConstructors or mexConstructors, shift, true)
	end
	lastMx, lastMy = -1, -1
	return true
end

local function makeLine(x1, y1, z1, x2, y2, z2)
	gl.Vertex(x1, y1, z1)
	gl.Vertex(x2, y2, z2)
end

function widget:DrawWorld()
	if buildPress and buildPress.spot and buildPress.radius then
		local spot = buildPress.spot
		areaPreview:DrawWorld(GameCMD.AREA_MEX, spot.x, spot.y, spot.z, buildPress.radius)
	end
	local target = cursorTarget
	if not target then
		return
	end
	gl.DepthTest(false)
	gl.LineWidth(2)
	gl.Color(1, 1, 0, 0.45)
	gl.BeginEnd(GL.LINE_STRIP, makeLine, cursorPos.x, cursorPos.y, cursorPos.z, target[2], target[3], target[4])
	gl.LineWidth(1.0)
	gl.DepthTest(true)
end

function widget:Shutdown()
	areaPreview:Delete()
	WG.QuickBuildExtractor = nil
	clearGhostBuild()
end
