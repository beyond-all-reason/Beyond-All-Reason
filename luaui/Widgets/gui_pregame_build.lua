local widget = widget ---@type Widget

-- Include the substitution logic directly with a shorter alias
local SubLogic = require("luaui/Include/blueprint_substitution/logic")
local unitBlocking = require("common/unitBlocking")

function widget:GetInfo()
	return {
		name = "Pregame Queue",
		desc = "Drawing and queue handling for pregame building",
		author = "Hobo Joe, based on buildmenu from assorted authors",
		date = "May 2023",
		license = "GNU GPL, v2 or later",
		layer = 1,
		enabled = true,
	}
end

-- Localized functions for performance
local mathAbs = math.abs
local mathCeil = math.ceil
local mathFloor = math.floor
local mathMax = math.max
local tableInsert = table.insert
local tableRemove = table.remove

-- Localized Spring API for performance
local spGetGameFrame = Spring.GetGameFrame
local spGetMyTeamID = Spring.GetLocalTeamID
local spGetMouseState = Spring.GetMouseState
local spTraceScreenRay = Spring.TraceScreenRay
local spGetGroundHeight = Spring.GetGroundHeight
local spEcho = Spring.Echo

local spTestBuildOrder = Spring.TestBuildOrder
local getFootprintSize = BAR.Utilities.GetFootprintSize

local spawnWarpInFrame = Game.spawnWarpInFrame

local buildQueue = {}
local selBuildQueueDefID
---@type fun(mx: integer, my: integer): table?, table?
local getQuickMexBuild
local getQuickMexCursorBuild
-- Metal spot of the right-click being held; the mex is queued on release.
---@type { x: number, y: number, z: number }?
local quickMexPressSpot
local facingMap = { south = 0, east = 1, north = 2, west = 3 }

local buildModeState = {
	startPosition = nil,
	endPosition = nil,
	buildPositions = {},
	mode = nil,
	buildAroundTarget = nil,
	spacing = 0,
	modKeys = nil, -- { alt, ctrl, meta, shift } the drag was last computed with
	unitDefID = nil, -- unit being dragged, outlives a selection that ended by letting go of shift
}

local prevShiftState = false
local sideButtonConsumed = false

local isSpec = Spring.GetSpectatingState()
local myTeamID = spGetMyTeamID()
local preGamestartPlayer = spGetGameFrame() == 0 and not isSpec
local startDefID = Spring.GetTeamRulesParam(myTeamID, "startUnit")
local prevStartDefID = startDefID
local isMetalMap = false

local unitshapes = {}
local unitshapeStates = {} -- id -> { alpha, teamID, drawCount } of the last DrawWorld that drew it
local drawCount = 0
local widgetName = widget:GetInfo().name

local cachedAlphaResults
local cachedStartPosition
local cachedQueueMetrics
local cachedQueueLineVerts
local forceRefreshCache = false
local previewCache = {} -- checked drag preview of one buildPositions table

local BUILD_MODE = {
	SINGLE = 0,
	LINE = 1,
	GRID = 2,
	BOX = 3,
	AROUND = 4,
}

local SQUARE_SIZE = 8
local BUILD_SQUARE_SIZE = SQUARE_SIZE * 2
local BUILDING_COUNT_FUDGE_FACTOR = 1.4
local BUILDING_DETECTION_TOLERANCE = 10
local HALF = 0.5
local MAX_DRAG_BUILD_COUNT = 200

local function buildFacingHandler(command, line, args)
	if not (preGamestartPlayer and selBuildQueueDefID) then
		return
	end

	local facing = Spring.GetBuildFacing()
	local action = args and args[1]
	if action == "inc" then
		facing = (facing + 1) % 4
		Spring.SetBuildFacing(facing)
		return true
	elseif action == "dec" then
		facing = (facing - 1) % 4
		Spring.SetBuildFacing(facing)
		return true
	elseif action and facingMap[action] then
		Spring.SetBuildFacing(facingMap[action])
		return true
	end
end

local function buildSpacingHandler(command, line, args)
	if not (preGamestartPlayer and selBuildQueueDefID) then
		return
	end

	local action = args and args[1]
	if action == "inc" then
		buildModeState.spacing = buildModeState.spacing + 1
		return true
	elseif action == "dec" then
		buildModeState.spacing = mathMax(0, buildModeState.spacing - 1)
		return true
	end
end

------------------------------------------
---          QUEUE HANDLING            ---
------------------------------------------
local function handleBuildMenu(shift)
	local grid = WG.gridmenu
	if not grid or not grid.clearCategory or not grid.getAlwaysReturn or not grid.setCurrentCategory then
		return
	end

	if shift and grid.getAlwaysReturn() then
		grid.setCurrentCategory(nil)
	elseif not shift then
		grid.clearCategory()
	end
end

local insertModifiers = { prepend_between = false, prepend_queue = false }
local prependPosition = 1

local function commandInsertPress(_, _, args)
	if not preGamestartPlayer or not args or insertModifiers[args[1]] == nil then
		return
	end
	insertModifiers[args[1]] = true
	if args[1] == "prepend_queue" then
		prependPosition = 1
	end
end

local function commandInsertRelease(_, _, args)
	if args and insertModifiers[args[1]] ~= nil then
		insertModifiers[args[1]] = false
	end
end

local function queueBuild(buildData, shift, meta)
	local position = #buildQueue + 1
	if insertModifiers.prepend_between or insertModifiers.prepend_queue then
		if not shift then
			position = 1
		elseif insertModifiers.prepend_queue then
			position = math.min(prependPosition, #buildQueue + 1)
			prependPosition = position + 1
		else
			local px, py, pz = Spring.GetTeamStartPosition(myTeamID)
			if px and px >= 0 then
				local cx, cy, cz = buildData[2], buildData[3], buildData[4]
				local function distance(x, y, z, x2, y2, z2)
					return math.sqrt((x - x2) ^ 2 + (y - y2) ^ 2 + (z - z2) ^ 2)
				end
				local shortestDetour = math.huge
				-- Match CommandInsert's shortest extra walk, starting at the commander spawn.
				for i, queued in ipairs(buildQueue) do
					local qx, qy, qz = queued[2], queued[3], queued[4]
					local detour = distance(px, py, pz, cx, cy, cz)
						+ distance(cx, cy, cz, qx, qy, qz)
						- distance(px, py, pz, qx, qy, qz)
					if detour < shortestDetour then
						shortestDetour = detour
						position = i
					end
					px, py, pz = qx, qy, qz
				end
				if distance(px, py, pz, cx, cy, cz) < shortestDetour then
					position = #buildQueue + 1
				end
			end
		end
	elseif meta then
		position = 1
	end
	tableInsert(buildQueue, position, buildData)
	forceRefreshCache = true
end

local function resetPlacement()
	buildModeState.startPosition = nil
	buildModeState.buildPositions = {}
end

local FORCE_SHOW_REASON = "gui_pregame_build"
local function setPreGamestartDefID(uDefID)
	if uDefID then
		buildModeState.unitDefID = uDefID
	elseif select(4, Spring.GetModKeyState()) then
		-- without shift the mouse may have been released along with it: MouseRelease can still commit until the next Update
		resetPlacement()
	end

	selBuildQueueDefID = uDefID

	if preGamestartPlayer then
		WG["pregame-unit-selected"] = uDefID or -1
	end

	if WG.buildinggrid ~= nil and WG.buildinggrid.setForceShow ~= nil then
		WG.buildinggrid.setForceShow(FORCE_SHOW_REASON, uDefID ~= nil, uDefID)
	end

	if WG.easyfacing ~= nil and WG.easyfacing.setForceShow ~= nil then
		WG.easyfacing.setForceShow(FORCE_SHOW_REASON, uDefID ~= nil, uDefID)
	end

	local isMex = UnitDefs[uDefID] and UnitDefs[uDefID].extractsMetal > 0

	if isMex then
		if Spring.GetMapDrawMode() ~= "metal" then
			Spring.SendCommands("ShowMetalMap")
		end
	elseif Spring.GetMapDrawMode() == "metal" then
		Spring.SendCommands("ShowStandard")
	end

	return true
end

local function GetUnitCanCompleteQueue(unitID)
	local unitDefID = Spring.GetUnitDefID(unitID)
	if unitDefID == startDefID then
		return true
	end

	-- What can this unit build ?
	local buildableUnits = table.toSet(UnitDefs[unitDefID].buildOptions)

	-- Can it build everything that was queued ?
	for i = 1, #buildQueue do
		if not buildableUnits[buildQueue[i][1]] then
			return false
		end
	end

	return true
end

local function clearPregameBuildQueue()
	if not preGamestartPlayer then
		return
	end

	setPreGamestartDefID()
	resetPlacement()
	buildQueue = {}

	return true
end

local function buildmenuPregameDeselectHandler()
	if not (preGamestartPlayer and selBuildQueueDefID) then
		return
	end

	setPreGamestartDefID()
	resetPlacement()

	return true
end

local function convertBuildQueueFaction(previousFactionSide, currentFactionSide)
	Spring.Log(
		"gui_pregame_build",
		LOG.DEBUG,
		string.format(
			"Calling SubLogic.processBuildQueueSubstitution (in-place) from %s to %s for %d queue items.",
			previousFactionSide,
			currentFactionSide,
			#buildQueue
		)
	)
	local result = SubLogic.processBuildQueueSubstitution(buildQueue, previousFactionSide, currentFactionSide)

	if result.substitutionFailed then
		spEcho(string.format("[gui_pregame_build] %s", result.summaryMessage))
	end
end

local function handleSelectedBuildingConversion(
	currentSelDefID,
	prevFactionSide,
	currentFactionSide,
	currentSelBuildData
)
	if not currentSelDefID then
		Spring.Log(
			"gui_pregame_build",
			LOG.WARNING,
			"handleSelectedBuildingConversion: Called with nil currentSelDefID."
		)
		return currentSelDefID
	end

	local newSelDefID = SubLogic.getEquivalentUnitDefID(currentSelDefID, currentFactionSide)

	if newSelDefID ~= currentSelDefID then
		setPreGamestartDefID(newSelDefID)
		if currentSelBuildData then
			currentSelBuildData[1] = newSelDefID
		end
		local newUnitDef = UnitDefs[newSelDefID]
		local successMsg = "[Pregame Build] Selected item converted to "
			.. (newUnitDef and (newUnitDef.humanName or newUnitDef.name) or ("UnitDefID " .. tostring(newSelDefID)))
		spEcho(successMsg)
	else
		if prevFactionSide ~= currentFactionSide then
			local originalUnitDef = UnitDefs[currentSelDefID]
			local originalUnitName = originalUnitDef and (originalUnitDef.humanName or originalUnitDef.name)
				or ("UnitDefID " .. tostring(currentSelDefID))
			Spring.Log(
				"gui_pregame_build",
				LOG.INFO,
				string.format(
					"Selected item '%s' remains unchanged for %s faction (or was already target faction).",
					originalUnitName,
					currentFactionSide
				)
			)
		else
			Spring.Log(
				"gui_pregame_build",
				LOG.DEBUG,
				string.format(
					"selBuildQueueDefID %s remained unchanged (sides were the same: %s).",
					tostring(currentSelDefID),
					currentFactionSide
				)
			)
		end
	end
	return newSelDefID
end

------------------------------------------
---               INIT                 ---
------------------------------------------
function widget:Initialize()

	if require("luaui/Include/mission_options").IsStartUnitSpawnDisabled() then
		widgetHandler:RemoveWidget()
		return
	end

	widgetHandler:AddAction("commandinsert", commandInsertPress, nil, "p")
	widgetHandler:AddAction("commandinsert", commandInsertRelease, nil, "r")
	widgetHandler:AddAction("stop", clearPregameBuildQueue, nil, "p")
	widgetHandler:AddAction("buildfacing", buildFacingHandler, nil, "p")
	widgetHandler:AddAction("buildspacing", buildSpacingHandler, nil, "p")
	widgetHandler:AddAction("buildmenu_pregame_deselect", buildmenuPregameDeselectHandler, nil, "p")

	Spring.Log(widget:GetInfo().name, LOG.INFO, "Pregame Queue Initializing. Local SubLogic is assumed available.")

	-- Get our starting unit
	if preGamestartPlayer then
		if not startDefID or startDefID ~= Spring.GetTeamRulesParam(myTeamID, "startUnit") then
			startDefID = Spring.GetTeamRulesParam(myTeamID, "startUnit")
		end
	end

	isMetalMap = WG.resource_spot_finder.isMetalMap

	WG["pregame-build"] = {}
	WG["pregame-build"].getPreGameDefID = function()
		return selBuildQueueDefID
	end
	WG["pregame-build"].getQuickMexBuild = function()
		local mx, my = spGetMouseState()
		return getQuickMexBuild(mx, my)
	end
	WG["pregame-build"].getQuickMexCursorBuild = function()
		local mx, my = spGetMouseState()
		local quickMex = getQuickMexBuild(mx, my)
		return quickMex and getQuickMexCursorBuild(quickMex, mx, my)
	end
	WG["pregame-build"].setPreGamestartDefID = function(value)
		local inBuildOptions = {}
		-- Ensure startDefID is valid before trying to access UnitDefs[startDefID]
		if startDefID and UnitDefs[startDefID] and UnitDefs[startDefID].buildOptions then
			for _, opt in ipairs(UnitDefs[startDefID].buildOptions) do
				inBuildOptions[opt] = true
			end
		else
			Spring.Log(
				widget:GetInfo().name,
				LOG.WARNING,
				"setPreGamestartDefID: startDefID is nil or invalid, cannot determine build options."
			)
		end

		if inBuildOptions[value] and not unitBlocking.isUnitBlocked(myTeamID, value, startDefID) then
			setPreGamestartDefID(value)
		else
			setPreGamestartDefID(nil)
		end
	end

	WG["pregame-build"].setBuildQueue = function(value)
		buildQueue = value
	end
	WG["pregame-build"].getBuildQueue = function()
		return buildQueue
	end
	WG["pregame-build"].getBuildPositions = function()
		return buildModeState.buildPositions
	end
	WG["pregame-build"].forceRefresh = function()
		forceRefreshCache = true
	end
	widgetHandler:RegisterGlobal("GetPreGameDefID", WG["pregame-build"].getPreGameDefID)
	widgetHandler:RegisterGlobal("GetBuildQueue", WG["pregame-build"].getBuildQueue)
end

local function GetBuildingDimensions(unitDefID, facing)
	local buildingDef = UnitDefs[unitDefID]
	if not buildingDef then
		return 0, 0
	end

	return getFootprintSize(buildingDef, facing)
end

local function snapPosition(unitDefID, pos, facing)
	local result = { x = 0, y = pos.y, z = 0 }
	local buildingWidth, buildingHeight = GetBuildingDimensions(unitDefID, facing or 0)

	if mathFloor(buildingWidth / BUILD_SQUARE_SIZE) % 2 > 0 then
		result.x = mathFloor(pos.x / BUILD_SQUARE_SIZE) * BUILD_SQUARE_SIZE + SQUARE_SIZE
	else
		result.x = mathFloor((pos.x + SQUARE_SIZE) / BUILD_SQUARE_SIZE) * BUILD_SQUARE_SIZE
	end

	if mathFloor(buildingHeight / BUILD_SQUARE_SIZE) % 2 > 0 then
		result.z = mathFloor(pos.z / BUILD_SQUARE_SIZE) * BUILD_SQUARE_SIZE + SQUARE_SIZE
	else
		result.z = mathFloor((pos.z + SQUARE_SIZE) / BUILD_SQUARE_SIZE) * BUILD_SQUARE_SIZE
	end

	return result
end

local function fillRow(startX, startZ, stepX, stepZ, count, facing)
	local result = {}
	for _ = 1, count do
		local groundY = spGetGroundHeight(startX, startZ)
		result[#result + 1] = { x = startX, y = groundY, z = startZ, facing = facing }
		startX = startX + stepX
		startZ = startZ + stepZ
	end
	return result
end

local function truncateBuildPositions(result)
	if #result > MAX_DRAG_BUILD_COUNT then
		local truncated = {}
		for i = 1, MAX_DRAG_BUILD_COUNT do
			truncated[i] = result[i]
		end
		return truncated
	end
	return result
end

local function calculateBuildingPlacementSteps(unitDefID, startPos, endPos, spacing, facing)
	local buildingWidth, buildingHeight = GetBuildingDimensions(unitDefID, facing)
	local delta = { x = endPos.x - startPos.x, z = endPos.z - startPos.z }

	local xSize = buildingWidth + SQUARE_SIZE * spacing * 2
	local zSize = buildingHeight + SQUARE_SIZE * spacing * 2

	local xCount = mathFloor((mathAbs(delta.x) + xSize * BUILDING_COUNT_FUDGE_FACTOR) / xSize)
	local zCount = mathFloor((mathAbs(delta.z) + zSize * BUILDING_COUNT_FUDGE_FACTOR) / zSize)

	local xStep = mathFloor((delta.x > 0) and xSize or -xSize)
	local zStep = mathFloor((delta.z > 0) and zSize or -zSize)

	return xStep, zStep, xCount, zCount, delta
end

local function getBuildPositionsSingle(unitDefID, facing, startPos)
	if not startPos then
		return {}
	end

	local snappedPos = snapPosition(unitDefID, startPos, facing)
	local groundY = spGetGroundHeight(snappedPos.x, snappedPos.z)
	return { { x = snappedPos.x, y = groundY, z = snappedPos.z, facing = facing } }
end

local function getBuildPositionsLine(unitDefID, facing, startPos, endPos, spacing)
	if not startPos or not endPos then
		return {}
	end

	local snappedStart = snapPosition(unitDefID, startPos, facing)
	local snappedEnd = snapPosition(unitDefID, endPos, facing)

	local xStep, zStep, xCount, zCount, delta =
		calculateBuildingPlacementSteps(unitDefID, snappedStart, snappedEnd, spacing or 0, facing)

	local xGreaterThanZ = mathAbs(delta.x) > mathAbs(delta.z)

	if xGreaterThanZ then
		zStep = xStep * delta.z / (delta.x ~= 0 and delta.x or 1)
	else
		xStep = zStep * delta.x / (delta.z ~= 0 and delta.z or 1)
	end

	local result = fillRow(snappedStart.x, snappedStart.z, xStep, zStep, xGreaterThanZ and xCount or zCount, facing)
	return truncateBuildPositions(result)
end

local function getBuildPositionsGrid(unitDefID, facing, startPos, endPos, spacing)
	if not startPos or not endPos then
		return {}
	end

	local snappedStart = snapPosition(unitDefID, startPos, facing)
	local snappedEnd = snapPosition(unitDefID, endPos, facing)

	local xStep, zStep, xCount, zCount =
		calculateBuildingPlacementSteps(unitDefID, snappedStart, snappedEnd, spacing or 0, facing)

	local result = {}
	local currentRowZ = snappedStart.z
	for rowIndex = 1, zCount do
		if rowIndex % 2 == 0 then
			table.append(result, fillRow(snappedStart.x + (xCount - 1) * xStep, currentRowZ, -xStep, 0, xCount, facing))
		else
			table.append(result, fillRow(snappedStart.x, currentRowZ, xStep, 0, xCount, facing))
		end
		currentRowZ = currentRowZ + zStep
	end

	return truncateBuildPositions(result)
end

local function getBuildPositionsBox(unitDefID, facing, startPos, endPos, spacing)
	if not startPos or not endPos then
		return {}
	end

	local snappedStart = snapPosition(unitDefID, startPos, facing)
	local snappedEnd = snapPosition(unitDefID, endPos, facing)

	local xStep, zStep, xCount, zCount =
		calculateBuildingPlacementSteps(unitDefID, snappedStart, snappedEnd, spacing or 0, facing)

	local result = {}

	if xCount > 1 and zCount > 1 then
		-- Left side: start from bottom-left + 1 up, go up (positive Z)
		table.append(result, fillRow(snappedStart.x, snappedStart.z + zStep, 0, zStep, zCount - 1, facing))
		-- Top side: start from top-left + 1 right, go right (positive X)
		table.append(
			result,
			fillRow(snappedStart.x + xStep, snappedStart.z + (zCount - 1) * zStep, xStep, 0, xCount - 1, facing)
		)
		-- Right side: start from top-right, go down (negative Z)
		table.append(
			result,
			fillRow(
				snappedStart.x + (xCount - 1) * xStep,
				snappedStart.z + (zCount - 2) * zStep,
				0,
				-zStep,
				zCount - 1,
				facing
			)
		)
		-- Bottom side: start from bottom-right, go left (negative X)
		table.append(
			result,
			fillRow(snappedStart.x + (xCount - 2) * xStep, snappedStart.z, -xStep, 0, xCount - 1, facing)
		)
	elseif xCount == 1 then
		table.append(result, fillRow(snappedStart.x, snappedStart.z, 0, zStep, zCount, facing))
	elseif zCount == 1 then
		table.append(result, fillRow(snappedStart.x, snappedStart.z, xStep, 0, xCount, facing))
	end

	return truncateBuildPositions(result)
end

local function getBuildPositionsAround(unitDefID, facing, target)
	if not target then
		return {}
	end

	local targetBuildingWidth, targetBuildingHeight = GetBuildingDimensions(target.unitDefID, target.facing)
	local currentBuildingWidth, currentBuildingHeight = GetBuildingDimensions(unitDefID, facing)

	local widthBuildingCount = mathCeil((targetBuildingWidth + 2 * currentBuildingWidth) / currentBuildingWidth)
	local heightBuildingCount = mathCeil((targetBuildingHeight + 2 * currentBuildingHeight) / currentBuildingHeight)

	local perimeterWidth = widthBuildingCount * currentBuildingWidth
	local perimeterHeight = heightBuildingCount * currentBuildingHeight

	local startX = target.x - perimeterWidth * HALF + currentBuildingWidth * HALF
	local startZ = target.z - perimeterHeight * HALF + currentBuildingHeight * HALF

	local result = {}

	local sides = {
		-- top (south)
		{
			z = target.z + targetBuildingHeight * HALF + currentBuildingHeight * HALF,
			count = widthBuildingCount,
			step = currentBuildingWidth,
			facing = 0,
			axis = "x",
		},
		-- bottom (north)
		{
			z = target.z - targetBuildingHeight * HALF - currentBuildingHeight * HALF,
			count = widthBuildingCount,
			step = currentBuildingWidth,
			facing = 2,
			axis = "x",
		},
		-- left (west)
		{
			x = target.x - targetBuildingWidth * HALF - currentBuildingWidth * HALF,
			count = heightBuildingCount,
			step = currentBuildingHeight,
			facing = 3,
			axis = "z",
		},
		-- right (east)
		{
			x = target.x + targetBuildingWidth * HALF + currentBuildingWidth * HALF,
			count = heightBuildingCount,
			step = currentBuildingHeight,
			facing = 1,
			axis = "z",
		},
	}

	for _, side in ipairs(sides) do
		for i = 0, side.count - 1 do
			local pos = { x = side.x or startX, y = 0, z = side.z or startZ, facing = side.facing }
			if side.axis == "x" then
				pos.x = startX + i * side.step
			else
				pos.z = startZ + i * side.step
			end
			tableInsert(result, pos)
		end
	end

	return result
end

local function determineBuildMode(modKeys, buildAroundTarget, startPosition)
	local alt, ctrl, meta, shift = unpack(modKeys)

	local isMex = UnitDefs[selBuildQueueDefID] and UnitDefs[selBuildQueueDefID].extractsMetal > 0
	if isMex and not isMetalMap then
		return BUILD_MODE.SINGLE
	end

	if shift and ctrl and buildAroundTarget then
		return BUILD_MODE.AROUND
	elseif shift and startPosition then
		if alt and ctrl then
			return BUILD_MODE.BOX
		elseif alt and not ctrl then
			return BUILD_MODE.GRID
		elseif not alt and not ctrl then
			return BUILD_MODE.LINE
		end
	end

	return BUILD_MODE.SINGLE
end

local BUILD_POSITION_FUNCTIONS = {
	[BUILD_MODE.SINGLE] = getBuildPositionsSingle,
	[BUILD_MODE.LINE] = getBuildPositionsLine,
	[BUILD_MODE.GRID] = getBuildPositionsGrid,
	[BUILD_MODE.BOX] = getBuildPositionsBox,
	[BUILD_MODE.AROUND] = getBuildPositionsAround,
}

local function getGhostBuildingUnderCursor(mouseX, mouseY)
	local _, cursorWorldPositionRaw = spTraceScreenRay(mouseX, mouseY, true, false, false, false)
	if not cursorWorldPositionRaw then
		return nil
	end
	local cursorWorldPosition =
		{ x = cursorWorldPositionRaw[1], y = cursorWorldPositionRaw[2], z = cursorWorldPositionRaw[3] }

	for buildingIndex = #buildQueue, 1, -1 do
		local buildingData = buildQueue[buildingIndex]
		if buildingData[1] > 0 then
			local ghostPosition = {
				x = buildingData[2],
				y = buildingData[3],
				z = buildingData[4],
			}
			local distanceToBuilding =
				math.distance2d(cursorWorldPosition.x, cursorWorldPosition.z, ghostPosition.x, ghostPosition.z)
			local buildingWidth, buildingHeight = GetBuildingDimensions(buildingData[1], buildingData[5] or 0)
			local maximumDetectionDistance = mathMax(buildingWidth * HALF, buildingHeight * HALF)
				+ BUILDING_DETECTION_TOLERANCE

			if distanceToBuilding <= maximumDetectionDistance then
				return {
					unitDefID = buildingData[1],
					x = buildingData[2],
					y = buildingData[3],
					z = buildingData[4],
					facing = buildingData[5] or 0,
				}
			end
		end
	end

	return nil
end

local function DoBuildingsClash(buildingData1, buildingData2)
	local building1Width, building1Height = GetBuildingDimensions(buildingData1[1], buildingData1[5])
	local building2Width, building2Height = GetBuildingDimensions(buildingData2[1], buildingData2[5])

	local halfBuilding1Width, halfBuilding1Height = building1Width * HALF, building1Height * HALF
	local halfBuilding2Width, halfBuilding2Height = building2Width * HALF, building2Height * HALF

	local xDistance = mathAbs(buildingData1[2] - buildingData2[2])
	local zDistance = mathAbs(buildingData1[4] - buildingData2[4])

	return xDistance < halfBuilding1Width + halfBuilding2Width and zDistance < halfBuilding1Height + halfBuilding2Height
end

local function removeUnitShape(id)
	if unitshapes[id] then
		WG.StopDrawUnitShapeGL4(unitshapes[id])
		unitshapes[id] = nil
	end
	unitshapeStates[id] = nil
end

local function addUnitShape(id, unitDefID, px, py, pz, rotationY, teamID, alpha)
	alpha = alpha or 1
	-- ids are unitDef, position and facing, so only alpha and team can change
	local state = unitshapeStates[id]
	if state then
		state[3] = drawCount
		if state[1] == alpha and state[2] == teamID then
			return unitshapes[id]
		end
		state[1], state[2] = alpha, teamID
	else
		unitshapeStates[id] = { alpha, teamID, drawCount }
	end
	unitshapes[id] =
		WG.DrawUnitShapeGL4(unitDefID, px, py, pz, rotationY, alpha, teamID, nil, nil, unitshapes[id], widgetName)
	return unitshapes[id]
end

local function outlineVertices(x1, z1, x2, z2, y)
	gl.Vertex(x1, y, z1)
	gl.Vertex(x2, y, z1)
	gl.Vertex(x2, y, z2)
	gl.Vertex(x1, y, z2)
end

local function DrawBuilding(buildData, borderColor, drawRanges, alpha, drawOutline)
	local bDefID, bx, by, bz, facing = buildData[1], buildData[2], buildData[3], buildData[4], buildData[5]
	local buildingWidth, buildingHeight = GetBuildingDimensions(bDefID, facing)
	local halfBuildingWidth, halfBuildingHeight = buildingWidth * HALF, buildingHeight * HALF

	gl.DepthTest(false)
	if drawOutline ~= false then
		gl.Color(borderColor)
		gl.BeginEnd(
			GL.LINE_LOOP,
			outlineVertices,
			bx - halfBuildingWidth,
			bz - halfBuildingHeight,
			bx + halfBuildingWidth,
			bz + halfBuildingHeight,
			by
		)
	end

	if drawRanges then
		local isMex = UnitDefs[bDefID] and UnitDefs[bDefID].extractsMetal > 0
		if isMex then
			gl.Color(1.0, 0.0, 0.0, 0.5)
			gl.DrawGroundCircle(bx, by, bz, Game.extractorRadius, 50)
		end
	end
	if WG.StopDrawUnitShapeGL4 then
		local id = buildData[1]
			.. "_"
			.. buildData[2]
			.. "_"
			.. buildData[3]
			.. "_"
			.. buildData[4]
			.. "_"
			.. buildData[5]
		addUnitShape(
			id,
			buildData[1],
			buildData[2],
			buildData[3],
			buildData[4],
			buildData[5] * (math.pi / 2),
			myTeamID,
			alpha
		)
	end
end

local function isUnderwater(unitDefID)
	return UnitDefs[unitDefID].modCategories.underwater
end

local function getMouseWorldPosition(unitDefID, x, y)
	local _, pos = spTraceScreenRay(x, y, true, false, false, isUnderwater(unitDefID))
	if pos then
		local buildFacing = Spring.GetBuildFacing()
		local posX = pos.x or pos[1]
		local posY = pos.y or pos[2]
		local posZ = pos.z or pos[3]
		local bx, by, bz = Spring.Pos2BuildPos(unitDefID, posX, posY, posZ, buildFacing)
		return { x = bx, y = by, z = bz }
	end
	return nil
end

local function updateBuildPositions(unitDefID, x, y)
	local buildAroundTarget = getGhostBuildingUnderCursor(x, y)

	local endPosition = getMouseWorldPosition(unitDefID, x, y)
	if not endPosition then
		return
	end

	buildModeState.endPosition = endPosition
	buildModeState.buildAroundTarget = buildAroundTarget

	local buildFacing = Spring.GetBuildFacing()
	local mode = determineBuildMode(buildModeState.modKeys, buildAroundTarget, buildModeState.startPosition)
	buildModeState.mode = mode

	if mode == BUILD_MODE.AROUND then
		buildModeState.buildPositions = BUILD_POSITION_FUNCTIONS[mode](unitDefID, buildFacing, buildAroundTarget)
	elseif mode == BUILD_MODE.SINGLE then
		buildModeState.buildPositions = BUILD_POSITION_FUNCTIONS[mode](unitDefID, buildFacing, endPosition)
	else
		buildModeState.buildPositions = BUILD_POSITION_FUNCTIONS[mode](
			unitDefID,
			buildFacing,
			buildModeState.startPosition,
			endPosition,
			buildModeState.spacing
		)
	end
end

local function commitBuildPositions(unitDefID)
	local newBuildQueue = {}

	for _, buildPos in ipairs(buildModeState.buildPositions) do
		local buildPosX = buildPos.x
		local buildPosY = buildPos.y
		local buildPosZ = buildPos.z
		local buildPosFacing = buildPos.facing
		local posX, posY, posZ =
			Spring.Pos2BuildPos(unitDefID, buildPosX, buildPosY, buildPosZ, buildPosFacing or Spring.GetBuildFacing())
		local buildFacingPos = buildPosFacing or Spring.GetBuildFacing()
		local buildDataPos = { unitDefID, posX, posY, posZ, buildFacingPos }

		local hasConflicts = false

		local cx, cy, cz = Spring.GetTeamStartPosition(myTeamID)
		if cx ~= -100 then
			local cbx, cby, cbz = Spring.Pos2BuildPos(startDefID, cx, cy, cz)
			if DoBuildingsClash(buildDataPos, { startDefID, cbx, cby, cbz, 1 }) then
				hasConflicts = true
			end
		end

		if not hasConflicts then
			for i = #buildQueue, 1, -1 do
				if buildQueue[i][1] > 0 and DoBuildingsClash(buildDataPos, buildQueue[i]) then
					tableRemove(buildQueue, i)
					hasConflicts = true
				end
			end
		end
		if not hasConflicts and Spring.TestBuildOrder(unitDefID, posX, posY, posZ, buildFacingPos) == 0 then
			hasConflicts = true
		end
		if not hasConflicts then
			local isMex = UnitDefs[unitDefID] and UnitDefs[unitDefID].extractsMetal > 0
			if isMex and not isMetalMap then
				local spot = WG.resource_spot_finder.GetClosestMexSpot(posX, posZ)
				local validPos = spot and WG.resource_spot_finder.IsMexPositionValid(spot, posX, posZ) or false
				local spotIsTaken = spot and WG.resource_spot_builder.SpotHasExtractorQueued(spot) or false
				if not validPos or spotIsTaken then
					hasConflicts = true
				end
			end
		end

		if not hasConflicts then
			tableInsert(newBuildQueue, buildDataPos)
		end
	end
	if #newBuildQueue > 0 then
		for _, buildDataPos in ipairs(newBuildQueue) do
			queueBuild(buildDataPos, true)
		end
	end
end

local UPDATE_PERIOD = 1 / 30
local updateTime = 0
function widget:Update(dt)
	if sideButtonConsumed then
		-- the handler may get no MouseRelease for buttons 4/5, so the press would leave us the mouse owner
		sideButtonConsumed = false
		if not buildModeState.startPosition then
			widgetHandler:DisownMouse()
		end
	end

	if not preGamestartPlayer then
		return
	end

	updateTime = updateTime + dt
	if updateTime < UPDATE_PERIOD then
		return
	end
	updateTime = 0

	local x, y, leftButton = spGetMouseState()
	local alt, ctrl, meta, shift = Spring.GetModKeyState()

	-- MouseRelease normally commits, this covers a release that never reached us.
	-- Before the deselect below, which would drop the placement.
	if not leftButton and buildModeState.startPosition then
		commitBuildPositions(buildModeState.unitDefID)
		resetPlacement()
	end

	if prevShiftState and not shift and selBuildQueueDefID then
		setPreGamestartDefID(nil)
	end
	prevShiftState = shift

	if not buildModeState.startPosition then
		return
	end

	if not shift or not selBuildQueueDefID then
		resetPlacement()
		return
	end

	buildModeState.modKeys = { alt, ctrl, meta, shift }
	updateBuildPositions(selBuildQueueDefID, x, y)
end

getQuickMexBuild = function(mx, my)
	if not preGamestartPlayer or spGetGameFrame() > 0 or selBuildQueueDefID or Spring.IsGUIHidden() then
		return nil
	end
	if WG.topbar and WG.topbar.showingQuit() then
		return nil
	end
	-- The ground behind the minimap is not what a click on the minimap targets.
	if Spring.IsAboveMiniMap(mx, my) or (WG.guiPip and WG.guiPip.IsAbove(mx, my)) then
		return nil
	end
	local finder, builder = WG.resource_spot_finder, WG.resource_spot_builder
	if not finder or finder.isMetalMap or not builder then
		return nil
	end
	local _, pos = spTraceScreenRay(mx, my, true, false, false, true)
	if type(pos) ~= "table" then
		return nil
	end
	local px, pz = pos[1], pos[3]
	if not px or not pz then
		return nil
	end
	-- A held right-click keeps its spot, so the cursor can reach the rest of a larger spot.
	local spot = quickMexPressSpot
	if not spot then
		spot = finder.GetClosestMexSpot(px, pz)
		if not spot or (spot.x - px) ^ 2 + (spot.z - pz) ^ 2 >= builder.QuickMexRadiusSquared then
			return nil
		end
	end
	if builder.SpotHasExtractorQueued(spot) then
		return nil
	end

	-- Read the current start unit so a faction change takes effect immediately.
	local startID = Spring.GetTeamRulesParam(myTeamID, "startUnit")
	local startDef = startID and UnitDefs[startID]
	if not startDef then
		return nil
	end
	local buildData
	local bestExtraction = 0
	for _, defID in ipairs(startDef.buildOptions) do
		local def = UnitDefs[defID]
		if
			def.extractsMetal
			and def.extractsMetal > bestExtraction
			and not unitBlocking.isUnitBlocked(myTeamID, defID, startID)
		then
			local candidate = builder.PreviewExtractorCommand(pos, defID, spot, false)
			if candidate and spTestBuildOrder(defID, candidate[2], candidate[3], candidate[4], candidate[5]) ~= 0 then
				buildData = candidate
				bestExtraction = def.extractsMetal
			end
		end
	end
	if not buildData then
		return nil
	end
	local cx, cy, cz = Spring.GetTeamStartPosition(myTeamID)
	if cx and cx >= 0 then
		local bx, by, bz = Spring.Pos2BuildPos(startID, cx, cy, cz)
		if DoBuildingsClash(buildData, { startID, bx, by, bz, 1 }) then
			return nil
		end
	end
	for _, queued in ipairs(buildQueue) do
		if queued[1] > 0 and DoBuildingsClash(buildData, queued) then
			return nil
		end
	end
	return buildData, spot
end

local function releaseQuickMex(mx, my, button)
	if button ~= 3 or not quickMexPressSpot then
		return false
	end
	local buildData = getQuickMexBuild(mx, my)
	quickMexPressSpot = nil
	if buildData then
		local _, _, meta, shift = Spring.GetModKeyState()
		if not (shift or meta or insertModifiers.prepend_between or insertModifiers.prepend_queue) then
			buildQueue = {}
		end
		queueBuild(buildData, shift, meta)
	end
	return true
end

function widget:MousePress(mx, my, button)
	if Spring.IsGUIHidden() then
		return
	end

	if WG.topbar and WG.topbar.showingQuit() then
		return
	end

	if not preGamestartPlayer then
		return
	end
	local alt, ctrl, meta, shift = Spring.GetModKeyState()

	if button == 3 and selBuildQueueDefID then
		setPreGamestartDefID(nil)
		resetPlacement()
		return true
	end

	-- mousebuttons 4 and 5 adjust the spacing, as gui_buildspacing does for the active command
	if button == 4 or button == 5 then
		if not selBuildQueueDefID or not shift or ctrl or meta then
			return false
		end
		buildSpacingHandler(nil, nil, { button == 4 and "inc" or "dec" })
		sideButtonConsumed = true
		return true
	end

	if button == 3 and not quickMexPressSpot then
		local buildData, spot = getQuickMexBuild(mx, my)
		if buildData then
			quickMexPressSpot = spot
			return true
		end
	end

	if button == 3 and shift then
		local x, y, _ = spGetMouseState()
		local _, pos = spTraceScreenRay(x, y, true, false, false, true)
		if pos and pos[1] then
			local buildData = { -CMD.MOVE, pos[1], pos[2], pos[3], nil }

			queueBuild(buildData, shift, meta)
		end
		return true
	end

	if not selBuildQueueDefID then
		return false
	end

	if button == 1 and shift and ctrl then
		local buildAroundTarget = getGhostBuildingUnderCursor(mx, my)
		if buildAroundTarget then
			local buildFacing = Spring.GetBuildFacing()
			local aroundPositions =
				BUILD_POSITION_FUNCTIONS[BUILD_MODE.AROUND](selBuildQueueDefID, buildFacing, buildAroundTarget)

			if #aroundPositions > 0 then
				local newBuildQueue = {}

				local filteredAroundPositions = {}
				for _, buildPos in ipairs(aroundPositions) do
					local buildPosX = buildPos.x
					local buildPosY = buildPos.y
					local buildPosZ = buildPos.z
					local buildPosFacing = buildPos.facing
					local posX, posY, posZ = Spring.Pos2BuildPos(
						selBuildQueueDefID,
						buildPosX,
						buildPosY,
						buildPosZ,
						buildPosFacing or buildFacing
					)
					local buildFacingPos = buildPosFacing or buildFacing
					local buildDataPos = { selBuildQueueDefID, posX, posY, posZ, buildFacingPos }

					local hasOverlap = false
					for i = 1, #buildQueue do
						if buildQueue[i][1] > 0 and DoBuildingsClash(buildDataPos, buildQueue[i]) then
							hasOverlap = true
							break
						end
					end

					if not hasOverlap then
						for _, existingPos in ipairs(filteredAroundPositions) do
							local existingPosX, existingPosY, existingPosZ =
								existingPos[2], existingPos[3], existingPos[4]
							local existingBuildData =
								{ selBuildQueueDefID, existingPosX, existingPosY, existingPosZ, existingPos[5] }
							if DoBuildingsClash(buildDataPos, existingBuildData) then
								hasOverlap = true
								break
							end
						end
					end

					if not hasOverlap then
						tableInsert(filteredAroundPositions, buildDataPos)
					end
				end

				for _, buildDataPos in ipairs(filteredAroundPositions) do
					local posX, posY, posZ, buildFacingPos =
						buildDataPos[2], buildDataPos[3], buildDataPos[4], buildDataPos[5]

					local hasConflicts = false

					local cx, cy, cz = Spring.GetTeamStartPosition(myTeamID)
					if cx ~= -100 then
						local cbx, cby, cbz = Spring.Pos2BuildPos(startDefID, cx, cy, cz)
						if DoBuildingsClash(buildDataPos, { startDefID, cbx, cby, cbz, 1 }) then
							hasConflicts = true
						end
					end

					if
						not hasConflicts
						and Spring.TestBuildOrder(selBuildQueueDefID, posX, posY, posZ, buildFacingPos) == 0
					then
						hasConflicts = true
					end

					local isMex = UnitDefs[selBuildQueueDefID] and UnitDefs[selBuildQueueDefID].extractsMetal > 0
					if not hasConflicts and isMex and not isMetalMap then
						local spot = WG.resource_spot_finder.GetClosestMexSpot(posX, posZ)
						local validPos = spot and WG.resource_spot_finder.IsMexPositionValid(spot, posX, posZ) or false
						local spotIsTaken = spot and WG.resource_spot_builder.SpotHasExtractorQueued(spot) or false
						if not validPos or spotIsTaken then
							hasConflicts = true
						end
					end

					if not hasConflicts then
						tableInsert(newBuildQueue, buildDataPos)
					end
				end

				if #newBuildQueue > 0 then
					for _, buildDataPos in ipairs(newBuildQueue) do
						queueBuild(buildDataPos, true)
					end
				end

				return true
			end
		end
	end

	local _, pos = spTraceScreenRay(mx, my, true, false, false, isUnderwater(selBuildQueueDefID))
	if button == 1 then
		if WG.ExtractorSnap then
			local snapPos = WG.ExtractorSnap.position
			if snapPos then
				pos = { snapPos.x, snapPos.y, snapPos.z }
			end
		end

		if not pos then
			return
		end

		local buildFacing = Spring.GetBuildFacing()
		local posX = pos.x or pos[1]
		local posY = pos.y or pos[2]
		local posZ = pos.z or pos[3]
		local bx, by, bz = Spring.Pos2BuildPos(selBuildQueueDefID, posX, posY, posZ, buildFacing)
		local buildData = { selBuildQueueDefID, bx, by, bz, buildFacing }
		local cx, cy, cz = Spring.GetTeamStartPosition(myTeamID)

		local isMex = UnitDefs[selBuildQueueDefID] and UnitDefs[selBuildQueueDefID].extractsMetal > 0
		if shift and not buildModeState.startPosition and not (isMex and not isMetalMap) then
			buildModeState.startPosition = { x = bx, y = by, z = bz }
			buildModeState.endPosition = { x = bx, y = by, z = bz }
			buildModeState.buildPositions =
				getBuildPositionsSingle(selBuildQueueDefID, buildFacing, buildModeState.startPosition)
			buildModeState.modKeys = { alt, ctrl, meta, shift }
			prevShiftState = true -- no Update may see shift held during a quick click
			return true
		end

		if (meta or not shift) and cx ~= -100 then
			local cbx, cby, cbz = Spring.Pos2BuildPos(startDefID, cx, cy, cz)

			if DoBuildingsClash(buildData, { startDefID, cbx, cby, cbz, 1 }) then
				return true
			end
		end

		if Spring.TestBuildOrder(selBuildQueueDefID, bx, by, bz, buildFacing) ~= 0 then
			local hasConflicts = false

			local cx, cy, cz = Spring.GetTeamStartPosition(myTeamID)
			if cx ~= -100 then
				local cbx, cby, cbz = Spring.Pos2BuildPos(startDefID, cx, cy, cz)
				if DoBuildingsClash(buildData, { startDefID, cbx, cby, cbz, 1 }) then
					hasConflicts = true
				end
			end

			if not hasConflicts then
				for i = #buildQueue, 1, -1 do
					if buildQueue[i][1] > 0 and DoBuildingsClash(buildData, buildQueue[i]) then
						tableRemove(buildQueue, i)
						hasConflicts = true
					end
				end
			end

			if not hasConflicts and isMex and not isMetalMap then
				local spot = WG.resource_spot_finder.GetClosestMexSpot(bx, bz)
				local validPos = spot and WG.resource_spot_finder.IsMexPositionValid(spot, bx, bz) or false
				local spotIsTaken = spot and WG.resource_spot_builder.SpotHasExtractorQueued(spot) or false
				if not validPos or spotIsTaken then
					hasConflicts = true
				end
			end

			if not hasConflicts then
				if meta or insertModifiers.prepend_between or insertModifiers.prepend_queue then
					queueBuild(buildData, shift, meta)
				elseif shift then
					queueBuild(buildData, shift, meta)
					handleBuildMenu(shift)
				else
					buildQueue = { buildData }
					handleBuildMenu(false)
				end

				if not shift then
					setPreGamestartDefID(nil)
				end
			end
		end

		return true
	end

	if button == 1 and #buildQueue > 0 and buildQueue[1][1] > 0 then
		local _, pos = spTraceScreenRay(mx, my, true, false, false, isUnderwater(startDefID))
		if not pos then
			return
		end
		local cbx, cby, cbz = Spring.Pos2BuildPos(startDefID, pos[1], pos[2], pos[3])

		if DoBuildingsClash({ startDefID, cbx, cby, cbz, 1 }, buildQueue[1]) then
			return true
		end
	end

	if button == 3 and #buildQueue > 0 then
		tableRemove(buildQueue, #buildQueue)

		return true
	end
end

function widget:MouseRelease(mx, my, button)
	if releaseQuickMex(mx, my, button) then
		return true
	end
	if button ~= 1 or not buildModeState.startPosition then
		return
	end

	if preGamestartPlayer then
		local unitDefID = buildModeState.unitDefID
		local alt, ctrl, meta, shift = Spring.GetModKeyState()
		-- with shift already up, the drag ends in the mode it was last shown in
		if shift then
			buildModeState.modKeys = { alt, ctrl, meta, shift }
		end
		updateBuildPositions(unitDefID, mx, my)
		commitBuildPositions(unitDefID)
	end
	resetPlacement()
end

local function hasCacheExpired(currentStartPos, currentSelBuildData)
	local startPosChanged = not cachedStartPosition
		or cachedStartPosition.x ~= currentStartPos.x
		or cachedStartPosition.y ~= currentStartPos.y
		or cachedStartPosition.z ~= currentStartPos.z

	local currentMetrics = {
		firstItemCoords = buildQueue[1] and { buildQueue[1][2], buildQueue[1][3], buildQueue[1][4] } or nil,
		queueLength = #buildQueue,
	}

	local queueChanged = not cachedQueueMetrics
		or currentMetrics.queueLength ~= cachedQueueMetrics.queueLength
		or (currentMetrics.firstItemCoords and cachedQueueMetrics.firstItemCoords and (currentMetrics.firstItemCoords[1] ~= cachedQueueMetrics.firstItemCoords[1] or currentMetrics.firstItemCoords[2] ~= cachedQueueMetrics.firstItemCoords[2] or currentMetrics.firstItemCoords[3] ~= cachedQueueMetrics.firstItemCoords[3]))
		or (currentMetrics.firstItemCoords == nil) ~= (cachedQueueMetrics.firstItemCoords == nil)

	if startPosChanged or queueChanged or forceRefreshCache then
		cachedStartPosition = { x = currentStartPos.x, y = currentStartPos.y, z = currentStartPos.z }
		cachedQueueMetrics = {
			firstItemCoords = currentMetrics.firstItemCoords and { unpack(currentMetrics.firstItemCoords) } or nil,
			queueLength = currentMetrics.queueLength,
		}
		forceRefreshCache = false
		return true
	end
	return false
end

-- The quick mex at the cursor itself, when the preview snapped away from it.
getQuickMexCursorBuild = function(quickMex, mx, my)
	local _, pos = spTraceScreenRay(mx, my, true, false, false, true)
	if type(pos) ~= "table" or not pos[1] then
		return nil
	end
	local x, y, z = Spring.Pos2BuildPos(quickMex[1], pos[1], pos[2], pos[3], quickMex[5])
	if not x or (x == quickMex[2] and z == quickMex[4]) then
		return nil
	end
	return { quickMex[1], x, y, z, quickMex[5] }
end

function widget:DrawWorld()
	if not WG.StopDrawUnitShapeGL4 then
		return
	end

	if spGetGameFrame() > 0 or not preGamestartPlayer then
		for id in pairs(unitshapeStates) do
			removeUnitShape(id)
		end
		-- Avoid unnecessary overhead after buildqueue has been setup in early frames
		if spGetGameFrame() > 0 then
			widgetHandler:RemoveCallIn("DrawWorld")
		end
		return
	end
	drawCount = drawCount + 1

	-- draw pregame build queue
	local ALPHA_SPAWNED = 1.0
	local ALPHA_DEFAULT = 0.5

	local BORDER_COLOR_SPAWNED = { 1.0, 0.0, 1.0, 0.7 }
	local BORDER_COLOR_NORMAL = { 0.3, 1.0, 0.3, 0.5 }
	local BORDER_COLOR_CLASH = { 0.7, 0.3, 0.3, 1.0 }
	local BORDER_COLOR_INVALID = { 1.0, 0.0, 0.0, 1.0 }
	local BORDER_COLOR_VALID = { 0.0, 1.0, 0.0, 1.0 }
	local BUILD_DISTANCE_COLOR = { 0.3, 1.0, 0.3, 0.6 }
	local BUILD_LINES_COLOR = { 0.3, 1.0, 0.3, 0.6 }

	gl.LineWidth(1.49)

	-- We need data about currently selected building, for drawing clashes etc
	local selBuildData
	if selBuildQueueDefID then
		local x, y, _ = spGetMouseState()
		local _, pos = spTraceScreenRay(x, y, true, false, false, isUnderwater(selBuildQueueDefID))
		if pos then
			local buildFacing = Spring.GetBuildFacing()
			local bx, by, bz = Spring.Pos2BuildPos(selBuildQueueDefID, pos[1], pos[2], pos[3], buildFacing)
			selBuildData = { selBuildQueueDefID, bx, by, bz, buildFacing }
		end
	end

	if startDefID ~= Spring.GetTeamRulesParam(myTeamID, "startUnit") then
		startDefID = Spring.GetTeamRulesParam(myTeamID, "startUnit")
	end

	local sx, sy, sz = Spring.GetTeamStartPosition(myTeamID) -- Returns 0, 0, 0 when none chosen (was -100, -100, -100 previously)
	--should startposition not match 0,0,0 and no commander is placed, then there is a green circle on the map till one is placed
	--TODO: be based on the map, if position is changed from default(?)
	local startChosen = (sx ~= 0) or (sy ~= 0) or (sz ~= 0)
	if startChosen and startDefID then
		-- Correction for start positions in the air
		sy = spGetGroundHeight(sx, sz)

		-- Draw start units build radius
		gl.Color(BUILD_DISTANCE_COLOR)
		local buildDistance = UnitDefs[startDefID].buildDistance
		if buildDistance then
			gl.DrawGroundCircle(sx, sy, sz, buildDistance, 40)
		end
	end

	-- Check for faction change
	if prevStartDefID ~= startDefID then
		local prevDefName = prevStartDefID and UnitDefs[prevStartDefID] and UnitDefs[prevStartDefID].name
		local currentDefName = startDefID and UnitDefs[startDefID] and UnitDefs[startDefID].name

		local previousFactionSide = prevDefName and SubLogic.getSideFromUnitName(prevDefName)
		local currentFactionSide = currentDefName and SubLogic.getSideFromUnitName(currentDefName)

		if previousFactionSide and currentFactionSide and previousFactionSide ~= currentFactionSide then
			convertBuildQueueFaction(previousFactionSide, currentFactionSide)
			if selBuildQueueDefID then
				selBuildQueueDefID = handleSelectedBuildingConversion(
					selBuildQueueDefID,
					previousFactionSide,
					currentFactionSide,
					selBuildData
				)
			end
		elseif previousFactionSide and currentFactionSide and previousFactionSide == currentFactionSide then
			Spring.Log(
				widget:GetInfo().name,
				LOG.DEBUG,
				string.format("Sides determined but are the same (%s), no conversion needed.", currentFactionSide)
			)
		else
			Spring.Log(
				widget:GetInfo().name,
				LOG.WARNING,
				string.format(
					"Could not determine sides for conversion: prevDefID=%s (name: %s), currentDefID=%s (name: %s). Names might be unhandled by SubLogic.getSideFromUnitName, or SubLogic itself might be incomplete from a non-critical load error.",
					tostring(prevStartDefID),
					tostring(prevDefName),
					tostring(startDefID),
					tostring(currentDefName)
				)
			)
		end
		prevStartDefID = startDefID
	end

	local alphaResults = cachedAlphaResults
	local cacheExpired = hasCacheExpired({ x = sx, y = sy, z = sz }, selBuildData)

	if not alphaResults or cacheExpired then
		alphaResults = { queueAlphas = {}, selectedAlpha = ALPHA_DEFAULT }

		local getBuildQueueSpawnStatus = WG.getBuildQueueSpawnStatus
		if getBuildQueueSpawnStatus then
			local spawnStatus = getBuildQueueSpawnStatus(buildQueue, selBuildData)

			for i = 1, #buildQueue do
				local isSpawned = spawnStatus.queueSpawned[i] or false
				alphaResults.queueAlphas[i] = isSpawned and ALPHA_SPAWNED or ALPHA_DEFAULT
			end

			alphaResults.selectedAlpha = spawnStatus.selectedSpawned and ALPHA_SPAWNED or ALPHA_DEFAULT
		end

		cachedAlphaResults = alphaResults
	end

	if not cachedQueueLineVerts or cacheExpired then
		cachedQueueLineVerts = startChosen and { { v = { sx, sy, sz } } } or {}
		for b = 1, #buildQueue do
			local buildData = buildQueue[b]

			if buildData[1] > 0 then
				local alpha = alphaResults.queueAlphas[b] or ALPHA_DEFAULT

				if alpha < ALPHA_SPAWNED then
					cachedQueueLineVerts[#cachedQueueLineVerts + 1] =
						{ v = { buildData[2], buildData[3], buildData[4] } }
				end
			else
				cachedQueueLineVerts[#cachedQueueLineVerts + 1] = { v = { buildData[2], buildData[3], buildData[4] } }
			end
		end
	end
	local queueLineVerts = cachedQueueLineVerts

	for b = 1, #buildQueue do
		local buildData = buildQueue[b]

		if buildData[1] > 0 then
			local alpha = alphaResults.queueAlphas[b] or ALPHA_DEFAULT
			local isSpawned = alpha >= ALPHA_SPAWNED
			local borderColor = isSpawned and BORDER_COLOR_SPAWNED or BORDER_COLOR_NORMAL

			if selBuildData and DoBuildingsClash(selBuildData, buildData) then
				DrawBuilding(buildData, BORDER_COLOR_CLASH, false, alpha)
			else
				DrawBuilding(buildData, borderColor, false, alpha)
			end
		end
	end

	-- Draw queue lines
	gl.Color(BUILD_LINES_COLOR)
	gl.LineStipple("springdefault")
	gl.Shape(GL.LINE_STRIP, queueLineVerts)
	gl.LineStipple(false)

	local function convertBuildPosToPreviewData(buildPos, buildFacing)
		local posX, posY, posZ =
			Spring.Pos2BuildPos(selBuildQueueDefID, buildPos.x, buildPos.y, buildPos.z, buildPos.facing or buildFacing)
		local buildFacingPos = buildPos.facing or buildFacing
		return { selBuildQueueDefID, posX, posY, posZ, buildFacingPos }
	end

	local function checkCommanderClash(previewBuildData, cx, cy, cz)
		if cx == -100 then
			return false
		end
		local cbx, cby, cbz = Spring.Pos2BuildPos(startDefID, cx, cy, cz)
		return DoBuildingsClash(previewBuildData, { startDefID, cbx, cby, cbz, 1 })
	end

	local function checkMexValidity(posX, posZ, isMex)
		if not isMex or isMetalMap then
			return true
		end
		local spot = WG.resource_spot_finder
			and WG.resource_spot_finder.GetClosestMexSpot
			and WG.resource_spot_finder.GetClosestMexSpot(posX, posZ)
		local validPos = spot
				and WG.resource_spot_finder.IsMexPositionValid
				and WG.resource_spot_finder.IsMexPositionValid(spot, posX, posZ)
			or false
		local spotIsTaken = spot
				and WG.resource_spot_builder
				and WG.resource_spot_builder.SpotHasExtractorQueued
				and WG.resource_spot_builder.SpotHasExtractorQueued(spot)
			or false
		return validPos and not spotIsTaken
	end

	local function isBuildAroundModeActive()
		local alt, ctrl, meta, shift = Spring.GetModKeyState()
		if not (shift and ctrl) then
			return false, nil
		end
		local x, y = spGetMouseState()
		local buildAroundTarget = getGhostBuildingUnderCursor(x, y)
		return buildAroundTarget ~= nil, buildAroundTarget
	end

	local showPreview = false
	local previewPositions = {}
	local isBuildAroundMode = false

	if buildModeState.startPosition and #buildModeState.buildPositions > 0 and selBuildQueueDefID then
		showPreview = true
		previewPositions = buildModeState.buildPositions
	elseif selBuildQueueDefID then
		local buildAroundActive, buildAroundTarget = isBuildAroundModeActive()
		if buildAroundActive then
			local buildFacing = Spring.GetBuildFacing()
			previewPositions =
				BUILD_POSITION_FUNCTIONS[BUILD_MODE.AROUND](selBuildQueueDefID, buildFacing, buildAroundTarget)
			if #previewPositions > 0 then
				showPreview = true
				isBuildAroundMode = true
			end
		end
	end

	if showPreview then
		local buildFacing = Spring.GetBuildFacing()

		-- Update replaces a drag's positions table at most 30 times a second, the checks hold until then
		if
			previewCache.positions ~= previewPositions
			or previewCache.unitDefID ~= selBuildQueueDefID
			or previewCache.facing ~= buildFacing
		then
			local cx, cy, cz = Spring.GetTeamStartPosition(myTeamID)
			local isMex = UnitDefs[selBuildQueueDefID] and UnitDefs[selBuildQueueDefID].extractsMetal > 0

			local filteredPreviewBuildData = {}
			for _, buildPos in ipairs(previewPositions) do
				local previewBuildData = convertBuildPosToPreviewData(buildPos, buildFacing)
				local hasOverlap = false

				if isBuildAroundMode then
					for _, existingBuildData in ipairs(filteredPreviewBuildData) do
						if DoBuildingsClash(previewBuildData, existingBuildData) then
							hasOverlap = true
							break
						end
					end

					if not hasOverlap then
						for i = 1, #buildQueue do
							if buildQueue[i][1] > 0 and DoBuildingsClash(previewBuildData, buildQueue[i]) then
								hasOverlap = true
								break
							end
						end
					end
				end

				if not hasOverlap then
					tableInsert(filteredPreviewBuildData, previewBuildData)
				end
			end

			local borderColors = {}
			local alphas = {}
			local validPreviews = {}
			for i, previewBuildData in ipairs(filteredPreviewBuildData) do
				local posX, posY, posZ, buildFacingPos =
					previewBuildData[2], previewBuildData[3], previewBuildData[4], previewBuildData[5]

				alphas[i] = ALPHA_DEFAULT
				if checkCommanderClash(previewBuildData, cx, cy, cz) then
					borderColors[i] = BORDER_COLOR_CLASH
				elseif
					Spring.TestBuildOrder(selBuildQueueDefID, posX, posY, posZ, buildFacingPos) ~= 0
					and checkMexValidity(posX, posZ, isMex)
				then
					borderColors[i] = BORDER_COLOR_VALID
					validPreviews[#validPreviews + 1] = i
				else
					borderColors[i] = BORDER_COLOR_INVALID
				end
			end

			local getBuildQueueSpawnStatus = WG.getBuildQueueSpawnStatus
			if getBuildQueueSpawnStatus and #validPreviews > 0 then
				local tempQueue = {}
				for _, b in ipairs(buildQueue) do
					tableInsert(tempQueue, b)
				end
				for _, i in ipairs(validPreviews) do
					tableInsert(tempQueue, filteredPreviewBuildData[i])
				end

				local spawnStatus = getBuildQueueSpawnStatus(tempQueue, nil)
				for n, i in ipairs(validPreviews) do
					if spawnStatus.queueSpawned[#buildQueue + n] then
						borderColors[i] = BORDER_COLOR_SPAWNED
						alphas[i] = ALPHA_SPAWNED
					end
				end
			end

			previewCache.positions = previewPositions
			previewCache.unitDefID = selBuildQueueDefID
			previewCache.facing = buildFacing
			previewCache.buildData = filteredPreviewBuildData
			previewCache.borderColors = borderColors
			previewCache.alphas = alphas
		end

		for i, previewBuildData in ipairs(previewCache.buildData) do
			DrawBuilding(previewBuildData, previewCache.borderColors[i], false, previewCache.alphas[i])
		end
	end

	local showSelectedBuilding = true
	if buildModeState.startPosition then
		showSelectedBuilding = false
	else
		local buildAroundActive = isBuildAroundModeActive()
		if buildAroundActive then
			showSelectedBuilding = false
		end
	end

	if selBuildData and showSelectedBuilding then
		local drawSelectedOutline = WG["buildsquare-gl4"] == nil
		local isMex = UnitDefs[selBuildQueueDefID] and UnitDefs[selBuildQueueDefID].extractsMetal > 0
		local testOrder = spTestBuildOrder(
			selBuildQueueDefID,
			selBuildData[2],
			selBuildData[3],
			selBuildData[4],
			selBuildData[5]
		) ~= 0

		local isSelectedSpawned = false
		local selectedAlpha = ALPHA_DEFAULT
		local getBuildQueueSpawnStatus = WG.getBuildQueueSpawnStatus
		if getBuildQueueSpawnStatus and testOrder then
			local spawnStatus = getBuildQueueSpawnStatus(buildQueue, selBuildData)
			isSelectedSpawned = spawnStatus.selectedSpawned or false
			selectedAlpha = isSelectedSpawned and ALPHA_SPAWNED or ALPHA_DEFAULT
		end

		if not isMex then
			local color = testOrder and (isSelectedSpawned and BORDER_COLOR_SPAWNED or BORDER_COLOR_VALID)
				or BORDER_COLOR_INVALID
			DrawBuilding(selBuildData, color, true, selectedAlpha, drawSelectedOutline)
		elseif isMex then
			local snapPos = WG.ExtractorSnap and WG.ExtractorSnap.position
			if snapPos or checkMexValidity(selBuildData[2], selBuildData[4], isMex) then
				local color = testOrder and (isSelectedSpawned and BORDER_COLOR_SPAWNED or BORDER_COLOR_VALID)
					or BORDER_COLOR_INVALID
				DrawBuilding(selBuildData, color, true, selectedAlpha, drawSelectedOutline)
			else
				DrawBuilding(selBuildData, BORDER_COLOR_INVALID, true, selectedAlpha, drawSelectedOutline)
			end
		else
			local color = testOrder and (isSelectedSpawned and BORDER_COLOR_SPAWNED or BORDER_COLOR_VALID)
				or BORDER_COLOR_INVALID
			DrawBuilding(selBuildData, color, true, selectedAlpha, drawSelectedOutline)
		end
	end

	local mx, my = spGetMouseState()
	local quickMex = getQuickMexBuild(mx, my)
	if quickMex then
		DrawBuilding(quickMex, BORDER_COLOR_VALID, false, ALPHA_DEFAULT, true)
		-- as extractor snap does for a selected mex: the mex at the cursor and a line to where it snaps
		local atCursor = getQuickMexCursorBuild(quickMex, mx, my)
		if atCursor then
			DrawBuilding(atCursor, BORDER_COLOR_VALID, false, ALPHA_DEFAULT * HALF, false)
			gl.DepthTest(false)
			gl.LineWidth(2)
			gl.Color(1, 1, 0, 0.45)
			gl.Shape(GL.LINES, {
				{ v = { atCursor[2], atCursor[3], atCursor[4] } },
				{ v = { quickMex[2], quickMex[3], quickMex[4] } },
			})
			gl.LineWidth(1.0)
			gl.DepthTest(true)
		end
	end

	-- drop the ghosts that were not drawn this frame
	for id, state in pairs(unitshapeStates) do
		if state[3] ~= drawCount then
			removeUnitShape(id)
		end
	end

	-- Reset gl
	gl.Color(1, 1, 1, 1)
	gl.LineWidth(1.0)
end

function widget:GameFrame(n)
	-- Avoid unnecessary overhead after buildqueue has been setup in early frames
	if #buildQueue == 0 then
		widgetHandler:RemoveCallIn("GameFrame")
		widgetHandler:RemoveWidget()
		return
	end

	-- handle the pregame build queue
	if n <= 1 or n > spawnWarpInFrame then
		return
	end

	-- inform gadget how long is our queue
	local t = 0
	for i = 1, #buildQueue do
		if buildQueue[i][1] > 0 then
			t = t + UnitDefs[buildQueue[i][1]].buildTime
		end
	end
	if startDefID then
		local buildTime = t / UnitDefs[startDefID].buildSpeed
		Spring.SendCommands("luarules initialQueueTime " .. buildTime)
	end

	local tasker
	-- Search for our starting unit
	local units = Spring.GetTeamUnits(spGetMyTeamID())
	for u = 1, #units do
		local uID = units[u]
		if GetUnitCanCompleteQueue(uID) then
			tasker = uID
			if Spring.GetUnitRulesParam(uID, "startingOwner") == Spring.GetLocalPlayerID() then
				-- we found our com even if cooping, assigning queue to this particular unit
				break
			end
		end
	end
	if tasker then
		for b = 1, #buildQueue do
			local buildData = buildQueue[b]
			Spring.GiveOrderToUnit(
				tasker,
				-buildData[1],
				{ buildData[2], buildData[3], buildData[4], buildData[5] },
				{ "shift" }
			)
		end
		buildQueue = {}
	end
end

function widget:GameStart()
	preGamestartPlayer = false

	-- Ensure startDefID is current for GameStart logic, though DrawWorld might have already updated prevStartDefID
	local currentStartDefID_GS = Spring.GetTeamRulesParam(myTeamID, "startUnit")
	if startDefID ~= currentStartDefID_GS then
		Spring.Log(
			"gui_pregame_build",
			LOG.DEBUG,
			string.format(
				"GameStart: startDefID (%s) differs from current rules param (%s). Updating.",
				tostring(startDefID),
				tostring(currentStartDefID_GS)
			)
		)
		startDefID = currentStartDefID_GS
	end

	if prevStartDefID ~= startDefID then
		local prevDefName = prevStartDefID and UnitDefs[prevStartDefID] and UnitDefs[prevStartDefID].name
		local currentDefName = startDefID and UnitDefs[startDefID] and UnitDefs[startDefID].name

		local previousFactionSide = prevDefName and SubLogic.getSideFromUnitName(prevDefName)
		local currentFactionSide = currentDefName and SubLogic.getSideFromUnitName(currentDefName)

		if previousFactionSide and currentFactionSide and previousFactionSide ~= currentFactionSide then
			convertBuildQueueFaction(previousFactionSide, currentFactionSide)
		elseif previousFactionSide and currentFactionSide and previousFactionSide == currentFactionSide then
			-- Sides are the same, no conversion needed.
		else
			Spring.Log(
				"gui_pregame_build",
				LOG.WARNING,
				string.format(
					"Could not determine sides for conversion in GameStart: prevDefID=%s, currentDefID=%s",
					tostring(prevStartDefID),
					tostring(startDefID)
				)
			)
		end
		prevStartDefID = startDefID
	end

	-- Detach pregame action handlers
	widgetHandler:RemoveAction("commandinsert")
	widgetHandler:RemoveAction("stop")
	widgetHandler:RemoveAction("buildfacing")
	widgetHandler:RemoveAction("buildspacing")
	widgetHandler:RemoveAction("buildmenu_pregame_deselect")
end

function widget:Shutdown()
	-- Stop drawing all ghosts
	if WG.StopDrawUnitShapeGL4 then
		for id in pairs(unitshapeStates) do
			removeUnitShape(id)
		end
	end
	widgetHandler:DeregisterGlobal("GetPreGameDefID")
	widgetHandler:DeregisterGlobal("GetBuildQueue")

	WG["pregame-build"] = nil
	if WG.buildinggrid ~= nil and WG.buildinggrid.setForceShow ~= nil then
		WG.buildinggrid.setForceShow(FORCE_SHOW_REASON, false)
	end

	if WG.easyfacing ~= nil and WG.easyfacing.setForceShow ~= nil then
		WG.easyfacing.setForceShow(FORCE_SHOW_REASON, false)
	end
end

function widget:GetConfigData()
	return {
		buildQueue = buildQueue,
		gameID = Game.gameID and Game.gameID or Spring.GetGameRulesParam("GameID"),
	}
end

function widget:SetConfigData(data)
	if
		data.buildQueue
		and spGetGameFrame() == 0
		and data.gameID
		and data.gameID == (Game.gameID and Game.gameID or Spring.GetGameRulesParam("GameID"))
	then
		buildQueue = data.buildQueue
	end
end
