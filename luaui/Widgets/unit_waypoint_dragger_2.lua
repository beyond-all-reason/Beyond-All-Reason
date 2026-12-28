local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Waypoint Dragger",
		desc = "Shift-drag waypoints and queued buildings with the left mouse button",
		author = "Kloot",
		date = "Aug. 8, 2007 [updated Aug. 14, 2009]",
		license = "GNU GPL v2",
		layer = 5,
		enabled = true,
	}
end

local spGetActiveCommand = Spring.GetActiveCommand
local spGetGameSeconds = Spring.GetGameSeconds
local spGetSelectedUnits = Spring.GetSelectedUnits
local spGetUnitCommands = Spring.GetUnitCommands
local spGetMouseState = Spring.GetMouseState
local spGetModKeyState = Spring.GetModKeyState
local spGiveOrderToUnit = Spring.GiveOrderToUnit
local spIsAboveMiniMap = Spring.IsAboveMiniMap

local spWorldToScreenCoords = Spring.WorldToScreenCoords
local spTraceScreenRay = Spring.TraceScreenRay

local floor = math.floor
local getFootprintSize = BAR.Utilities.GetFootprintSize

local glVertex = gl.Vertex
local glBeginEnd = gl.BeginEnd
local glColor = gl.Color
local glDepthTest = gl.DepthTest
local glLineStipple = gl.LineStipple
local glDrawGroundCircle = gl.DrawGroundCircle

local cmdColorsTbl = {
	[CMD.MOVE] = { 0.5, 1.0, 0.5, 0.55 },
	[CMD.PATROL] = { 0.3, 0.3, 1.0, 0.55 },
	[CMD.RECLAIM] = { 1.0, 0.2, 1.0, 0.55 },
	[CMD.REPAIR] = { 0.3, 1.0, 1.0, 0.55 },
	[CMD.ATTACK] = { 1.0, 0.2, 0.2, 0.55 },
	[CMD.AREA_ATTACK] = { 1.0, 0.2, 0.2, 0.55 },
	[CMD.FIGHT] = { 0.5, 0.5, 1.0, 0.55 },
	[CMD.LOAD_UNITS] = { 0.3, 1.0, 1.0, 0.55 },
	[CMD.UNLOAD_UNITS] = { 1.0, 1.0, 0.0, 0.55 },
	[CMD.RESURRECT] = { 0.2, 0.6, 1.0, 0.55 },
	[CMD.RESTORE] = { 0.0, 1.0, 0.0, 0.55 },
}

local wayPtSelDist = 15
local wayPtSelDistSqr = wayPtSelDist * wayPtSelDist
local selWayPtsTbl = {}

local dragStartDistSqr = 4 * 4 -- a press that moves less than this is a click
---@type number, number
local pressX, pressY = 0, 0
local dragged = false

local function GetCommandColor(cmdID)
	if cmdColorsTbl[cmdID] ~= nil then
		return cmdColorsTbl[cmdID][1], cmdColorsTbl[cmdID][2], cmdColorsTbl[cmdID][3], cmdColorsTbl[cmdID][4]
	end

	return 1.0, 1.0, 1.0, 1.0
end

local function GetMouseWorldCoors(mx, my)
	if spIsAboveMiniMap(mx, my) then
		return
	end
	local _, point = spTraceScreenRay(mx, my, true)
	if type(point) == "table" then
		---@cast point xyz
		return point
	end
end

local function GetSqDist2D(x, y, p, q)
	local dx = x - p
	local dy = y - q
	return (dx * dx + dy * dy)
end

local function GetCommandWorldPosition(cmd)
	local cmdID = cmd.id
	local cmdPars = cmd.params
	if
		cmdID == CMD.RECLAIM
		or cmdID == CMD.REPAIR
		or cmdID == CMD.RESURRECT
		or cmdID == CMD.LOAD_UNITS
		or cmdID == CMD.UNLOAD_UNITS
		or cmdID == CMD.AREA_ATTACK
		or cmdID == CMD.RESTORE
	then
		if #cmdPars >= 4 then
			return cmdPars[1], cmdPars[2], cmdPars[3], cmdPars[4]
		end
	elseif cmdID == CMD.ATTACK then
		if #cmdPars >= 3 then
			return cmdPars[1], cmdPars[2], cmdPars[3], 0
		end
	elseif cmdID == CMD.MOVE or cmdID == CMD.FIGHT or cmdID == CMD.PATROL then
		return cmdPars[1], cmdPars[2], cmdPars[3], 0
	end
	return nil, nil, nil, nil
end

-- Keep one blueprint under the cursor, including matching orders on other selected builders.
---@class (private) BuildDrag
---@field defID UnitDefID
---@field facing FacingInteger
---@field x number
---@field z number
---@field grabX number
---@field grabZ number
---@field orders table<UnitID, {tag: integer, options: integer}>
---@field spot? table
---@field cursor? xyz
---@field cursorShape? integer
---@field positions? table[]
---@field target? BuildOrderSpec
---@field valid? boolean
---@field spotValid? boolean
---@field queueConflict? boolean
---@field overlaps? BuildOrderSpec[]
---@field shape? integer

---@type BuildDrag?
local buildDrag

---@param build BuildDrag
local function StartBuildDrag(build)
	local def = UnitDefs[build.defID] ---@type table
	local geo = def.needGeo == true
	if geo or def.extractsMetal > 0 then
		local finder = WG.resource_spot_finder
		if not finder or (not geo and finder.isMetalMap) then
			return false
		end
		local closest = geo and finder.GetClosestGeoSpot or finder.GetClosestMexSpot
		build.spot = closest(build.x, build.z)
		if not build.spot then
			return false
		end
		-- The spot finder accounts for the complete metal patch or the actual vent footprint.
		build.positions = finder.GetBuildingPositions(build.spot, build.defID, build.facing, false)
		local origin = math.getClosestPosition(build.x, build.z, build.positions)
		if not origin or origin.x ~= build.x or origin.z ~= build.z then
			return false
		end
	end
	buildDrag = build
	return true
end

---@param build BuildDrag
local function ValidResourceSpot(build)
	if not build.spot then
		return true
	end
	-- An upgrade must stay on the existing extractor.
	local builder = WG.resource_spot_builder
	return builder ~= nil and not builder.SpotHasExtractor(build.spot)
end

local function GetBuildHalfExtents(defID, facing)
	local width, depth = getFootprintSize(UnitDefs[defID], facing)
	return width / 2, depth / 2
end

---@param queued BuildOrderSpec
---@param target BuildOrderSpec
local function OverlapsTarget(queued, target)
	local facing = queued[5]
	---@cast facing FacingInteger
	local x, _, z = Spring.Pos2BuildPos(queued[1], queued[2], queued[3], queued[4], facing)
	local qx, qz = GetBuildHalfExtents(queued[1], facing)
	local tx, tz = GetBuildHalfExtents(target[1], target[5])
	return math.abs(x - target[2]) < qx + tx and math.abs(z - target[4]) < qz + tz
end

local testOverlap = Spring.TestBuildOrderOverlap or OverlapsTarget

---@param build BuildDrag
---@param target BuildOrderSpec
local function CanReplaceOrders(build, target)
	build.overlaps = nil
	for unitID, original in pairs(build.orders) do
		local found = false
		for index, cmd in ipairs(spGetUnitCommands(unitID, -1) or {}) do
			local p = cmd.params
			if cmd.tag == original.tag then
				found = cmd.id == -build.defID and (index > 1 or not Spring.GetUnitIsBuilding(unitID))
			elseif cmd.id < 0 and p and p[1] and p[2] and p[3] then
				local facing = p[4] or 0
				---@cast facing FacingInteger
				local queued = { -cmd.id, p[1], p[2], p[3], facing } ---@type BuildOrderSpec
				if testOverlap(queued, target) then
					queued[2], queued[3], queued[4] = Spring.Pos2BuildPos(-cmd.id, p[1], p[2], p[3], facing)
					build.overlaps = build.overlaps or {}
					build.overlaps[#build.overlaps + 1] = queued
				end
			end
		end
		if not found then
			return false
		end
	end
	return build.overlaps == nil
end

---@param build BuildDrag
local function DrawBuildShape(build, x, y, z, alpha, handle)
	local drawShape = WG.DrawUnitShapeGL4 ---@type (fun(...): integer?)?
	if drawShape then
		return drawShape(
			build.defID,
			x,
			y,
			z,
			build.facing * math.pi / 2,
			alpha,
			Spring.GetMyTeamID(),
			0.15,
			0.3,
			handle
		)
	end
end

---@param build BuildDrag
local function ClearCursorShape(build)
	if build.cursorShape and WG.StopDrawUnitShapeGL4 then
		WG.StopDrawUnitShapeGL4(build.cursorShape)
	end
	build.cursorShape = nil
	build.cursor = nil
end

local function ClearBuildPreview()
	if buildDrag then
		ClearCursorShape(buildDrag)
		if buildDrag.shape and WG.StopDrawUnitShapeGL4 then
			WG.StopDrawUnitShapeGL4(buildDrag.shape)
		end
		buildDrag.shape = nil
		buildDrag.target = nil
	end
end

function widget:Initialize()
	WG.WaypointDragger = {
		-- BuildSquare GL4 uses the snapped placement and our tag-aware queue check.
		GetBuildPreview = function()
			if buildDrag and buildDrag.target then
				return buildDrag.target, buildDrag.spotValid, buildDrag.queueConflict, buildDrag.overlaps
			end
		end,
	}
end

function widget:Shutdown()
	ClearBuildPreview()
	buildDrag = nil
	WG.WaypointDragger = nil
end

---@param build BuildDrag
local function UpdateBuildDrag(build, mx, my, finalize)
	local point = GetMouseWorldCoors(mx, my)
	if not point then
		ClearBuildPreview()
		return
	end
	local px, pz = point[1] - build.grabX, point[3] - build.grabZ
	local x, y, z = Spring.Pos2BuildPos(build.defID, px, point[2], pz, build.facing)
	-- Update the line even while the preview stays on the same edge tile.
	if build.positions then
		local pos = math.getClosestPosition(px, pz, build.positions)
		if not pos then
			ClearBuildPreview()
			return
		end
		if pos.x ~= x or pos.z ~= z then
			if not finalize and x and y and z then
				local cursor = build.cursor
				if not cursor or cursor[1] ~= x or cursor[2] ~= y or cursor[3] ~= z then
					build.cursor = { x, y, z }
					build.cursorShape = DrawBuildShape(build, x, y, z, 0.4, build.cursorShape)
				end
			end
			x, y, z = Spring.Pos2BuildPos(build.defID, pos.x, point[2], pos.z, build.facing)
		else
			ClearCursorShape(build)
		end
	end
	if not x or not y or not z then
		ClearBuildPreview()
		return
	end
	if not finalize and build.target and build.target[2] == x and build.target[4] == z then
		return
	end
	build.target = { build.defID, x, y, z, build.facing }
	build.spotValid = ValidResourceSpot(build)
	build.queueConflict = not CanReplaceOrders(build, build.target)
	build.valid = build.spotValid
		and not build.queueConflict
		and Spring.TestBuildOrder(build.defID, x, y, z, build.facing) ~= 0
	if not finalize then
		build.shape = DrawBuildShape(build, x, y, z, 0.66, build.shape)
	end
end

---@param build BuildDrag
local function MoveBuildOrders(build)
	local target = build.target
	if not target or not build.valid or (target[2] == build.x and target[4] == build.z) then
		return
	end
	for unitID, cmd in pairs(build.orders) do
		-- Insert before the original tag so queue changes during the drag cannot reorder the build.
		local params = { cmd.tag, -build.defID, cmd.options, target[2], target[3], target[4], build.facing }
		if spGiveOrderToUnit(unitID, CMD.INSERT, params, 0) then
			spGiveOrderToUnit(unitID, CMD.REMOVE, { cmd.tag }, 0)
		end
	end
end

---@param build BuildDrag
local function DrawBuildTarget(build)
	local target = build.target
	if not target then
		return
	end
	local dx, dz = GetBuildHalfExtents(build.defID, build.facing)
	local x, y, z = target[2], target[3] + 2, target[4]
	if build.valid then
		glColor(0.3, 1, 0.4, 1)
	else
		glColor(1, 0.25, 0.2, 1)
	end
	glBeginEnd(GL.LINE_LOOP, function()
		glVertex(x - dx, y, z - dz)
		glVertex(x - dx, y, z + dz)
		glVertex(x + dx, y, z + dz)
		glVertex(x + dx, y, z - dz)
	end)
end

local function GetWayPointsNearCursor(wpTbl, mx, my, includeBuilds)
	local nearest = math.huge
	local build ---@type BuildDrag?
	local selUnitsTbl = spGetSelectedUnits()
	local numSelWayPts = 0

	if selUnitsTbl == nil or #selUnitsTbl == 0 then
		return numSelWayPts
	end

	local point = includeBuilds and GetMouseWorldCoors(mx, my)
	for i = 1, #selUnitsTbl do
		local unitID = selUnitsTbl[i]
		local commands = spGetUnitCommands(unitID, includeBuilds and -1 or 20) or {}
		---@cast commands Command[]
		for cmdNum, curCmd in ipairs(commands) do
			local params = curCmd.params
			if
				point
				and curCmd.id < 0
				and curCmd.tag
				and params
				and params[1]
				and params[3]
				and UnitDefs[-curCmd.id]
			then
				local x, z = params[1], params[3]
				local facing = params[4] or 0
				---@cast facing FacingInteger
				local defID = -curCmd.id
				---@cast defID UnitDefID
				local dx, dz = GetBuildHalfExtents(defID, facing)
				local grabX, grabZ = point[1] - x, point[3] - z
				local distance = grabX * grabX + grabZ * grabZ
				if math.abs(grabX) <= dx and math.abs(grabZ) <= dz and distance < nearest then
					nearest = distance
					build = { defID = defID, facing = facing, x = x, z = z, grabX = grabX, grabZ = grabZ, orders = {} }
				end
				if build and build.x == x and build.z == z and build.defID == defID and build.facing == facing then
					build.orders[unitID] = { tag = curCmd.tag, options = curCmd.options and curCmd.options.coded or 0 }
				end
			elseif cmdNum <= 20 and cmdColorsTbl[curCmd.id] then
				local nxtCmd = commands[cmdNum + 1]
				local x, y, z, fr = GetCommandWorldPosition(curCmd)
				if x and y and z then
					local p, q = spWorldToScreenCoords(x, y, z)
					local distance = GetSqDist2D(mx, my, p, q)
					if distance < wayPtSelDistSqr then
						-- save the tag of the next command
						local wpLink = (nxtCmd and nxtCmd.tag) or nil
						local wpData = { x, y, z, fr, wpLink, curCmd, unitID }
						local wpKey = tostring(unitID) .. "-" .. tostring(curCmd.tag)

						wpTbl[wpKey] = wpData
						numSelWayPts = numSelWayPts + 1
					end
				end
			end
		end
	end

	if build then
		for key in pairs(wpTbl) do
			wpTbl[key] = nil
		end
		return StartBuildDrag(build) and 1 or 0
	end
	return numSelWayPts
end

local function MoveWayPoints(wpTbl, mx, my, finalize)
	local cursorWorldCoors = GetMouseWorldCoors(mx, my)

	if cursorWorldCoors ~= nil then
		local wpTblTmp = {}
		local cx, cy, cz = cursorWorldCoors[1], cursorWorldCoors[2], cursorWorldCoors[3]
		local alt, ctrl, _, _ = spGetModKeyState()

		if ctrl then
			-- merge waypoints that are currently near
			-- the cursor with those that were near it
			-- at the time of the MousePress event
			GetWayPointsNearCursor(wpTblTmp, mx, my)

			for wpKey, wpData in pairs(wpTblTmp) do
				wpTbl[wpKey] = wpData
			end
		end

		for wpKey, wpData in pairs(wpTbl) do
			-- facing for build orders,
			-- radius for area orders
			local cmdFacRad = wpData[4]
			local cmdLink = wpData[5]
			local cmdID = wpData[6].id
			local cmdTag = wpData[6].tag
			local cmdOptions = wpData[6].options.coded
			local cmdUnitID = wpData[7]

			if finalize then
				if cmdLink == nil then
					cmdLink = cmdTag
				end
				if cmdFacRad > 0 then
					spGiveOrderToUnit(cmdUnitID, CMD.INSERT, { cmdLink, cmdID, cmdOptions, cx, cy, cz, cmdFacRad }, 0)
				else
					spGiveOrderToUnit(cmdUnitID, CMD.INSERT, { cmdLink, cmdID, cmdOptions, cx, cy, cz }, 0)
				end
				if not alt then
					spGiveOrderToUnit(cmdUnitID, CMD.REMOVE, { cmdTag }, 0)
				end
			else
				wpData[1] = cx
				wpData[2] = cy
				wpData[3] = cz
			end
		end
	end

	if finalize then
		for wpKey, _ in pairs(wpTbl) do
			selWayPtsTbl[wpKey] = nil
		end
	end
end

local function UpdateWayPoints(wpTbl)
	local _, _, _, shift = spGetModKeyState()
	local badWayPtsTbl = {}

	for wpKey, wpData in pairs(wpTbl) do
		local cmdTag = wpData[6].tag
		local cmdUnitID = wpData[7]
		local cmdValid = false

		local unitCmds = spGetUnitCommands(cmdUnitID, 20)

		-- check if the command has not been completed
		-- since the MousePress() event occurred (tags
		-- don't wrap around within a unit's cmd queue
		-- until 1 << 24 of them have been assigned, so
		-- this should be safe)
		if unitCmds then
			for unitCmdNum = 1, #unitCmds do
				if unitCmds[unitCmdNum].tag == cmdTag then
					cmdValid = true
					break
				end
			end
		end

		-- if shift was released while dragging,
		-- make sure to erase all waypoints here
		if not cmdValid or not shift then
			badWayPtsTbl[wpKey] = true
		end
	end

	for wpKey, _ in pairs(badWayPtsTbl) do
		wpTbl[wpKey] = nil
	end
end

function widget:MousePress(mx, my, mb)
	-- decide whether to steal this press from the engine
	-- so that we get the subsequent MouseMove() call-ins
	--
	-- we do this when the following conditions are true:
	--   1. we have at least one unit selected
	--   2. we have the shift key pressed
	--   3. we pressed the LEFT mouse button (otherwise shift-move orders would break)
	--   4. the cursor is inside a queued footprint or near a waypoint
	--   5. no command is active, its click or drag belongs to that command
	if select(2, spGetActiveCommand()) then
		return false
	end
	local _, _, _, shift = spGetModKeyState()
	local numWayPts = 0
	if not shift then
		return false
	end
	if mb ~= 1 then
		return false
	end
	numWayPts = GetWayPointsNearCursor(selWayPtsTbl, mx, my, true)
	if numWayPts == 0 then
		return false
	end
	pressX, pressY = mx, my
	dragged = false
	return true
end

function widget:MouseMove(mx, my, mdx, mdy, mb)
	dragged = dragged or GetSqDist2D(mx, my, pressX, pressY) >= dragStartDistSqr
	if not dragged then
		return false
	end
	if buildDrag then
		UpdateBuildDrag(buildDrag, mx, my, false)
	else
		MoveWayPoints(selWayPtsTbl, mx, my, false)
	end
	return false
end

function widget:MouseRelease(mx, my, mb)
	-- the last MouseMove can be missing
	dragged = dragged or GetSqDist2D(mx, my, pressX, pressY) >= dragStartDistSqr
	if buildDrag then
		local build = buildDrag
		if dragged and mb == 1 and select(4, spGetModKeyState()) then
			UpdateBuildDrag(build, mx, my, true)
			MoveBuildOrders(build)
		end
		ClearBuildPreview()
		buildDrag = nil
	elseif dragged then
		MoveWayPoints(selWayPtsTbl, mx, my, true)
	end
	if dragged then
		return false
	end
	for wpKey in pairs(selWayPtsTbl) do
		selWayPtsTbl[wpKey] = nil
	end
	-- we kept this click from the engine, which adds the unit under it to the selection
	local targetType, unitID = spTraceScreenRay(mx, my, false, true)
	if targetType == "unit" then
		Spring.SelectUnitArray({ unitID }, true)
	end
	return false
end

function widget:Update(_)
	if buildDrag and (not select(4, spGetModKeyState()) or not widgetHandler:IsMouseOwner()) then
		ClearBuildPreview()
		buildDrag = nil
	end
	-- remove waypoints that units have
	-- "passed" in some sense since the
	-- MousePress event was received
	UpdateWayPoints(selWayPtsTbl)
end

function widget:DrawWorld()
	local mx, my, _, _, _ = spGetMouseState()
	local _, _, _, shift = spGetModKeyState()
	if not shift then
		return
	end
	glDepthTest(false)
	local hasBuildSquare = WG["buildsquare-gl4"] ---@type boolean?
	if buildDrag and buildDrag.cursor and buildDrag.target then
		local cursor, target = buildDrag.cursor, buildDrag.target
		gl.LineWidth(2)
		glColor(1, 1, 0, 0.45)
		glBeginEnd(GL.LINES, function()
			glVertex(cursor[1], cursor[2], cursor[3])
			glVertex(target[2], target[3], target[4])
		end)
		gl.LineWidth(1)
	end
	if buildDrag and not hasBuildSquare then
		DrawBuildTarget(buildDrag)
	end
	for _, wpData in pairs(selWayPtsTbl) do
		local cmd = wpData[6]
		local nx, ny, nz = wpData[1], wpData[2], wpData[3]
		local ox, oy, oz, _ = GetCommandWorldPosition(cmd)
		local p, q = spWorldToScreenCoords(ox, oy, oz)
		local d = GetSqDist2D(mx, my, p, q)
		local r, g, b, a = GetCommandColor(cmd.id)
		glColor(r, g, b, a)

		if d > (wayPtSelDist * wayPtSelDist) then
			glDrawGroundCircle(ox, oy, oz, 13, 64)
		end

		local pattern = (65536 - 775)
		local offset = floor((spGetGameSeconds() * 16) % 16)
		glLineStipple(2, pattern, -offset)
		glBeginEnd(GL.LINES, function()
			glVertex(ox, oy, oz)
			glVertex(nx, ny, nz)
		end)
		glLineStipple(false)
	end
	glColor(1.0, 1.0, 1.0, 1.0)
end
