local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Unload Snap and Preview",
		desc = "Shows where each selected tractor beam transport will set its cargo down, and sends it exactly there",
		author = "DoodVanDaag, PtaQ",
		version = "v2.0",
		date = "November 2026",
		license = "GNU GPL, v2 or later",
		layer = -1, -- takes the unload before Area Unload and Custom Formations split it their own way
		enabled = true,
		handler = true,
	}
end

if not Spring.GetModOptions().beta_tractorbeam then
	return false
end

local TransportUI = VFS.Include("luaui/Include/transport_ui.lua")
local CMD_UNLOAD_ALL = GameCMD.TRANSPORT_UNLOAD_ALL -- mobile cargo; buildings use named drops
local CMD_UNLOAD_NAMED = GameCMD.TRANSPORT_UNLOAD_UNIT -- a drop of one passenger
local CMD_UNLOAD_BUILDING = GameCMD.TRANSPORT_UNLOAD_BUILDING
-- the engine's own unload commands still count: other transports and other widgets give them
local AREA_UNLOAD_COMMANDS = { [CMD_UNLOAD_ALL] = true, [CMD.UNLOAD_UNITS] = true }
local NAMED_UNLOAD_COMMANDS = { [CMD_UNLOAD_NAMED] = true, [CMD.UNLOAD_UNIT] = true }
local UNLOAD_COMMANDS = {
	[CMD_UNLOAD_ALL] = true,
	[CMD_UNLOAD_NAMED] = true,
	[CMD.UNLOAD_UNITS] = true,
	[CMD.UNLOAD_UNIT] = true,
}
local UNLOAD_MODE_COMMANDS = { [CMD_UNLOAD_BUILDING] = true }
for cmdID in pairs(UNLOAD_COMMANDS) do
	UNLOAD_MODE_COMMANDS[cmdID] = true
end
-- the engine command that does the same for a transport without a tractor beam
local ENGINE_UNLOAD = {
	[CMD_UNLOAD_ALL] = CMD.UNLOAD_UNITS,
	[CMD.UNLOAD_UNITS] = CMD.UNLOAD_UNITS,
	[CMD_UNLOAD_NAMED] = CMD.UNLOAD_UNIT,
	[CMD.UNLOAD_UNIT] = CMD.UNLOAD_UNIT,
}
local SEARCH_RADIUS = 512 -- same radius the gadget snaps with
local BUILD_SQUARE = Game.squareSize * 2
local SEARCH_BUDGET = 6000 -- TestBuildOrder calls per plan, all transports together
local LINE_BUDGET = SEARCH_BUDGET / 4 -- per transport of a drawn line, which plans many at once
local REPLAN_FRAMES = 15 -- cargo and queues change without a cursor move
local RECENT_SECONDS = 2 -- an order shows up in the queue only after a round trip; hold its pad until then
local DISCOVERY_SECONDS = 3
local ARRIVE_TURN_DIST = 64 -- closer than this the transport arrives without turning to face the pad
local CROSS_SIZE = 20
local KEY_ESCAPE = 0x1B
local STANDING_MARGIN = 4 -- kept off a standing unit's radius
local SPREAD_PACKING = 1.77 -- spiral points sit about radius * this / sqrt(count) apart
local GOLDEN_ANGLE = math.pi * (3 - math.sqrt(5))

-- TestBuildOrder: 0 blocked, 1 mobile unit in the way, 2 free; a feature comes back as a 2nd value
local MOBILE, FREE = 1, 2

local spGetSelectedUnits = Spring.GetSelectedUnits
local spGetMyTeamID = Spring.GetMyTeamID
local spGetTeamUnits = Spring.GetTeamUnits
local spGetUnitIsTransporting = Spring.GetUnitIsTransporting
local spGetUnitTransporter = Spring.GetUnitTransporter
local spGetUnitRulesParam = Spring.GetUnitRulesParam
local spGetUnitCommands = Spring.GetUnitCommands
local spGetUnitPosition = Spring.GetUnitPosition
local spGetUnitPiecePosDir = Spring.GetUnitPiecePosDir
local spGetUnitDefID = Spring.GetUnitDefID
local spGetUnitHeading = Spring.GetUnitHeading
local spGetUnitsInCylinder = Spring.GetUnitsInCylinder
local spGetUnitRadius = Spring.GetUnitRadius
local spGiveOrderToUnit = Spring.GiveOrderToUnit
local spSetActiveCommand = Spring.SetActiveCommand
local spPos2BuildPos = Spring.Pos2BuildPos
local spTestBuildOrder = Spring.TestBuildOrder
local spClosestBuildPos = Spring.ClosestBuildPos
local spGetUnitTeam = Spring.GetUnitTeam
local spGetGroundHeight = Spring.GetGroundHeight
local spGetBuildFacing = Spring.GetBuildFacing
local spGetBuildSpacing = Spring.GetBuildSpacing
local spSetBuildSpacing = Spring.SetBuildSpacing
local spGetGameFrame = Spring.GetGameFrame
local spGetTimer = Spring.GetTimer
local spDiffTimers = Spring.DiffTimers
local spWorldToScreenCoords = Spring.WorldToScreenCoords

local mathAbs = math.abs
local mathFloor = math.floor
local mathMax = math.max
local mathMin = math.min
local mathSin = math.sin
local mathCos = math.cos
local mathSqrt = math.sqrt
local HALF_PI = math.pi / 2

-- same look as the other placement previews: blueprint ghost alpha, the unload command's colour
local GHOST_ALPHA = 0.6
local UNLOAD_R, UNLOAD_G, UNLOAD_B = 1.0, 0.8, 0.0
local DASH, DASH_PERIOD = 14, 24
local INSET_PROBE = 16

local mapSizeX, mapSizeZ = Game.mapSizeX, Game.mapSizeZ

local TransportAPI ---@type table

local isImmobile = {} ---@type table<integer, boolean> these land on the build grid, facing a cardinal direction
local amphibiousPadDefs = {} ---@type table<integer, boolean>
local defHalfX, defHalfZ = {}, {} ---@type table<integer, number>, table<integer, number>
local defRadius = {} ---@type table<integer, number>
local maxRadius = 0 ---@type number
for unitDefID, ud in pairs(UnitDefs) do
	isImmobile[unitDefID] = ud.isImmobile == true
	amphibiousPadDefs[unitDefID] = ud.name ~= nil and string.sub(ud.name, -7) == "_amphib"
	defRadius[unitDefID] = ud.radius
	maxRadius = mathMax(maxRadius, ud.radius)
	defHalfX[unitDefID] = ud.xsize * Game.squareSize * 0.5
	defHalfZ[unitDefID] = ud.zsize * Game.squareSize * 0.5
end

-- build squares around the target, nearest first
local searchOffsets = {} ---@type { dx: number, dz: number, dist2: number }[]
do
	local radius = mathFloor(SEARCH_RADIUS / BUILD_SQUARE)
	for dz = -radius, radius do
		for dx = -radius, radius do
			local dist2 = dx * dx + dz * dz
			if dist2 <= radius * radius then
				searchOffsets[#searchOffsets + 1] = { dx = dx * BUILD_SQUARE, dz = dz * BUILD_SQUARE, dist2 = dist2 }
			end
		end
	end
	table.sort(searchOffsets, function(a, b)
		if a.dist2 ~= b.dist2 then
			return a.dist2 < b.dist2
		end
		if a.dz ~= b.dz then
			return a.dz < b.dz
		end
		return a.dx < b.dx
	end)
end

---@class UnloadRect
---@field x number
---@field z number
---@field hx number
---@field hz number

---@class UnloadSpot
---@field defID integer
---@field x number
---@field y number
---@field z number
---@field rot number

---@class QueuedPad
---@field padDefID integer the unload pad, or the building's own def when placed like a build order
---@field x number
---@field y number
---@field z number
---@field facing integer? build facing of a building
---@field building boolean?
---@field hx number? room kept clear around it, when smaller than the pad
---@field hz number?
---@field spots UnloadSpot[]?
---@field transportID integer? the transport whose queue holds it
---@field passengerID integer? a single named drop
---@field includeBuildings boolean?
---@field uncertain boolean?
---@field fallback boolean?

---@class UnloadPad : QueuedPad
---@field transportID integer
---@field passengerID integer? a single named drop
---@field spots UnloadSpot[] where each passenger lands
---@field arrive number? heading the transport gets there with
---@field fits boolean? a building's spot is free

---@class UnloadEntry
---@field unitID integer
---@field padDefID integer
---@field passengerID integer?
---@field includeBuildings boolean?
---@field hasCargo boolean?
---@field uncertain boolean?
---@field amphibiousPad boolean?
---@field terrainSplit boolean?
---@field terrainFollowup boolean?
---@field dist number?
---@field cargo integer[]?
---@field roster integer[]?
---@field x number? the point asked for, when not the plan's
---@field z number?

---@class BuildShape
---@field kind "single"|"line"|"box"|"hollow"
---@field sx number
---@field sz number
---@field ex number
---@field ez number
---@field lock boolean?

---@class BuildingCount
---@field defID integer
---@field count integer
---@field texture string
---@field text string

---@class BuildingPassenger
---@field transportID integer
---@field passengerID integer
---@field defID integer
---@field x number
---@field z number

---@class UnloadPlan
---@field cx number
---@field cz number
---@field squareX integer?
---@field squareZ integer?
---@field shift boolean
---@field ctrl boolean?
---@field frame integer
---@field facing integer? build facing, buildings only
---@field place boolean? nil for cargo on pads; for buildings placed like a build order, whether any fits
---@field shapeKind string?
---@field shapeLock boolean?
---@field buildingCounts BuildingCount[]?
---@field buildingTextWidth number?
---@field spread boolean? every passenger has its own drop
---@field area boolean? made for an area being dragged
---@field pads UnloadPad[]
---@field failed UnloadEntry[] transports that found no spot
---@field chosen UnloadEntry[]?
---@field signature string?
---@field start { x: number, z: number }|false|nil
---@field startPadDefID integer?
---@field landStart { x: number, z: number }|false|nil
---@field landStartPadDefID integer?
---@field landIndex integer?
---@field cursors table<string, integer>

---@class CargoOffset
---@field id integer
---@field defID integer
---@field fwd number
---@field side number
---@field heading number
---@field ox number
---@field oz number
---@field transportID integer

local plan ---@type UnloadPlan?
local ghosts = {} ---@type { id: any, defID: integer, x: number, z: number, rot: number }[]
local queuedPads = {} ---@type QueuedPad[] unloads already queued
local recentPads = {} ---@type { pad: QueuedPad, timer: any, passengerID: integer? }[] pads just ordered, until the queue shows them
local trackedTransports = {} ---@type table<integer, true>
local trackedTeam, wasSpectating, lastDiscovery
local lineNodes ---@type number[][]? a line being drawn with custom formations
local lineDirty = false
local press ---@type { notified: boolean?, formation: boolean?, otherOwner: boolean? }? a right press custom formations may swallow
local drop ---@type { [1]: integer, [2]: integer }? transportID, passengerID picked in the info panel
local dropPlaced = false -- disarm after a single drop
local disarmWhenEmpty = false
local rearmCommand ---@type integer?
local lastArmedCommand ---@type integer?
local issuedSinceUpdate = false
local lineReserve ---@type UnloadRect[]? pads already handed out along the line custom formations is giving
local areaDrag ---@type { cx: number, cz: number, reach: number? }? where an area unload drag started, and how far a click there reaches
local buildDrag ---@type { x: number, z: number }?
local testCache, testCacheFrame = {}, -math.huge ---@type table<number, table<number, table<number, boolean>>>, number
local lastQueueScan = -math.huge
local kindsCache = {} ---@type table<integer, { time: any, units: integer, buildings: integer, known: boolean }>
local forceBuildings = false
local lastBuildingsAboard = false
local spacingDefID ---@type integer?
local spacingValue ---@type number?
local spacingSource
local spacingMouseCapture = false
local spacingReleasedDuringDrag = false
local cursorList = { width = 0, height = 0, iconSize = 32 }

local function selectedTransports()
	return TransportUI.tractorTransports(TransportAPI, spGetSelectedUnits())
end

---@param ctrl boolean?
---@return boolean
local function fallbackPadsAllowed(ctrl)
	if ctrl ~= nil then
		return ctrl
	end
	local _, held = Spring.GetModKeyState()
	return held
end

local function unloadMode()
	return TransportUI.commandMode(UNLOAD_MODE_COMMANDS)
end

local function requestRearm()
	if issuedSinceUpdate or Spring.GetSpectatingState() then
		return
	end
	local _, active = Spring.GetActiveCommand()
	if active and active ~= 0 then
		rearmCommand = UNLOAD_MODE_COMMANDS[active] and active or nil
	else
		-- The engine can clear the clicked command before delivering CommandNotify.
		rearmCommand = lastArmedCommand
	end
end

local function isBuildingUnit(unitID)
	local defID = spGetUnitDefID(unitID)
	return defID ~= nil and isImmobile[defID] == true
end

---@param unitID integer
---@param shift boolean?
---@return integer[]? cargo
---@return number? seats
local function rawCargo(unitID, shift)
	if shift then
		return TransportAPI.GetExpectedCargo(unitID)
	end
	local manifest = TransportAPI.GetUnitIsTransporting(unitID)
	if not manifest then
		return nil
	end
	local cargo = {}
	for i = 1, #manifest do
		if manifest[i].state ~= 3 then
			cargo[#cargo + 1] = manifest[i].passengerID
		end
	end
	return cargo
end

---@param unitID integer
---@param shift boolean?
---@param buildings boolean?
---@param includeUncertainBuildings boolean?
---@return integer[]?
---@return boolean? uncertain
---@return integer[]? roster
local function cargoOf(unitID, shift, buildings, includeUncertainBuildings)
	local cargo, seats = rawCargo(unitID, shift)
	if not cargo then
		return nil
	end
	local uncertain = shift and seats == nil
	local result = {}
	for i = 1, #cargo do
		if (includeUncertainBuildings and uncertain) or isBuildingUnit(cargo[i]) == (buildings == true) then
			result[#result + 1] = cargo[i]
		end
	end
	return result, uncertain, cargo
end

---@return integer units, integer buildings, boolean known
local function cargoKinds(shift)
	local slot = shift and 2 or 1
	local now = spGetTimer()
	local cached = kindsCache[slot]
	if cached and spDiffTimers(now, cached.time) < 0.1 then
		return cached.units, cached.buildings, cached.known
	end
	local units, buildings, known = 0, 0, true
	local transports = selectedTransports()
	for i = 1, #transports do
		local cargo, seats = rawCargo(transports[i], shift)
		if cargo then
			for j = 1, #cargo do
				if isBuildingUnit(cargo[j]) then
					buildings = buildings + 1
				else
					units = units + 1
				end
			end
			if shift and seats == nil then
				units = units + 1 -- unknown area pickups may still contain mobile units
				known = false
			end
		else
			known = false
		end
	end
	kindsCache[slot] = { time = now, units = units, buildings = buildings, known = known }
	return units, buildings, known
end

local function placingBuildings(shift)
	if forceBuildings or buildDrag then
		return true
	end
	if drop then
		return isBuildingUnit(drop[2])
	end
	local _, active = Spring.GetActiveCommand()
	if active == CMD_UNLOAD_BUILDING then
		return true
	end
	local units, buildings = cargoKinds(shift)
	return units == 0 and buildings > 0
end

local function isCarrying(transportID, passengerID)
	local cargo = TransportAPI.GetUnitIsTransporting(transportID)
	if not cargo then
		return false
	end
	for i = 1, #cargo do
		local record = cargo[i]
		if record.passengerID == passengerID then
			return record.state ~= 3
		end
	end
	return false
end

-- footprint half sizes turned to a build facing (1 and 3 swap x and z)
---@param defID integer
---@param facing integer?
---@return number hx, number hz
local function footprintHalf(defID, facing)
	if facing and facing % 2 == 1 then
		return defHalfZ[defID], defHalfX[defID]
	end
	return defHalfX[defID], defHalfZ[defID]
end

---@param pad QueuedPad
---@return UnloadRect
local function padRect(pad)
	local hx, hz = footprintHalf(pad.padDefID, pad.facing)
	return { x = pad.x, z = pad.z, hx = pad.hx or hx, hz = pad.hz or hz }
end

-- room a passenger set down on its own takes
local function passengerHalf(defID)
	local half = mathMax(defHalfX[defID], defHalfZ[defID])
	return half, half
end

-- the transport and its cargo, which never block their own drop
local function ownUnits(transportID)
	local own = { [transportID] = true }
	local carried = spGetUnitIsTransporting(transportID) or {}
	for i = 1, #carried do
		own[carried[i]] = true
	end
	return own
end

-- the engine silently drops a named unload onto a spot inside another unit's radius
local function standingClear(x, y, z, ignore)
	local units = spGetUnitsInCylinder(x, z, maxRadius + STANDING_MARGIN)
	for i = 1, #units do
		local unitID = units[i]
		local ux, uy, uz = spGetUnitPosition(unitID)
		if ux and not ignore[unitID] then
			local room = (spGetUnitRadius(unitID) or 0) + STANDING_MARGIN
			if (ux - x) ^ 2 + (uy - y) ^ 2 + (uz - z) ^ 2 < room * room then
				return false
			end
		end
	end
	return true
end

local function overlaps(x, z, hx, hz, rects)
	for i = 1, #rects do
		local rect = rects[i]
		if mathAbs(x - rect.x) < hx + rect.hx and mathAbs(z - rect.z) < hz + rect.hz then
			return true
		end
	end
	return false
end

---@param shift boolean?
---@param replacing table<integer, boolean>?
---@return UnloadRect[]
local function queuedRects(shift, replacing)
	local rects = {}
	for i = 1, #queuedPads do
		local pad = queuedPads[i]
		if shift or not replacing or not pad.transportID or not replacing[pad.transportID] then
			rects[#rects + 1] = padRect(pad)
		end
	end
	return rects
end

-- a spot the gadget keeps as it is: free or only units in the way, with no feature.
-- Cached for a few frames: hovering re-tests the same squares many times.
local function spotFree(defID, x, y, z, facing)
	local frame = spGetGameFrame()
	if frame - testCacheFrame >= REPLAN_FRAMES then
		testCache, testCacheFrame = {}, frame
	end
	-- one table level per part of the key: a packed number would not fit a float
	local defKey, cellX, cellZ = defID * 4 + facing, mathFloor(x), mathFloor(z)
	local byX = testCache[defKey]
	if not byX then
		byX = {}
		testCache[defKey] = byX
	end
	local byZ = byX[cellX]
	if not byZ then
		byZ = {}
		byX[cellX] = byZ
	end
	local free = byZ[cellZ]
	if free == nil then
		local status, featureID = spTestBuildOrder(defID, x, y, z, facing)
		free = (status == FREE or status == MOBILE) and not featureID
		byZ[cellZ] = free
	end
	return free
end

---@param reserved UnloadRect[]
---@param ignore table<integer, true>? a named drop: keep off standing units, but for these
---@param keepX number? room to keep clear of the reserved spots, the pad's own size when nil
---@param keepZ number?
---@param from integer?
---@return number? x, number? y, number? z, number budget, integer? index
local function findPadSpot(padDefID, cx, cz, reserved, budget, ignore, keepX, keepZ, from)
	local hx, hz = defHalfX[padDefID], defHalfZ[padDefID]
	keepX, keepZ = keepX or hx, keepZ or hz
	for i = from or 1, #searchOffsets do
		if budget <= 0 then
			break
		end
		local wx, wz = cx + searchOffsets[i].dx, cz + searchOffsets[i].dz
		if wx > hx and wz > hz and wx < mapSizeX - hx and wz < mapSizeZ - hz then
			local bx, by, bz = spPos2BuildPos(padDefID, wx, spGetGroundHeight(wx, wz), wz)
			if not overlaps(bx, bz, keepX, keepZ, reserved) then
				budget = budget - 1
				local free = spotFree(padDefID, bx, by, bz, 0)
				if free and (not ignore or standingClear(bx, by, bz, ignore)) then
					return bx, by, bz, budget, i + 1
				end
			end
		end
	end
	return nil, nil, nil, budget, nil
end

local function snapSearchStart(transportID, padDefID, x, z)
	local teamID = spGetUnitTeam(transportID)
	local def = UnitDefs[padDefID]
	if not teamID or not def then
		return nil
	end
	-- Disable ClosestBuildPos's extra, non-LOS-aware blocker scans.
	local minDistance = -math.ceil(mathMax(def.xsize, def.zsize) / 2) - 2
	local sx, _, sz = spClosestBuildPos(teamID, padDefID, x, spGetGroundHeight(x, z), z, SEARCH_RADIUS, minDistance, 0)
	if not sx or sx < 0 or not sz then
		return nil
	end
	return sx, sz
end

---@param p UnloadPlan?
local function findUnloadSpot(transportID, padDefID, x, z, reserved, budget, ignore, keepX, keepZ, p)
	local sx, sz
	if p and p.start ~= nil then
		local start, startPadDefID = p.start, p.startPadDefID
		if p.landStart ~= nil and not amphibiousPadDefs[padDefID] then
			start, startPadDefID = p.landStart, p.landStartPadDefID
		end
		if start then
			sx, sz = start.x, start.z
		elseif startPadDefID and startPadDefID ~= padDefID then
			sx, sz = snapSearchStart(transportID, padDefID, x, z)
		end
	else
		sx, sz = snapSearchStart(transportID, padDefID, x, z)
	end
	if not (sx and sz) then
		return nil, nil, nil, budget
	end
	local cursors = p and p.cursors
	local key, from
	if cursors and not ignore then
		key = padDefID .. ":" .. mathFloor(sx) .. ":" .. mathFloor(sz)
		from = cursors[key]
	end
	local px, py, pz, left, index = findPadSpot(padDefID, sx, sz, reserved, budget, ignore, keepX, keepZ, from)
	if cursors and key and index then
		cursors[key] = index
	end
	return px, py, pz, left
end

---@param pad QueuedPad
---@param transportID integer
---@param replacesQueue boolean? an unshifted order takes the transport's whole queue: its earlier drops are gone
local function rememberIssued(pad, transportID, replacesQueue)
	if replacesQueue and transportID then
		for i = #recentPads, 1, -1 do
			if recentPads[i].pad.transportID == transportID then
				table.remove(recentPads, i)
			end
		end
		for i = #queuedPads, 1, -1 do
			if queuedPads[i].transportID == transportID then
				table.remove(queuedPads, i)
			end
		end
	end
	local queued = {
		padDefID = pad.padDefID,
		x = pad.x,
		y = pad.y,
		z = pad.z,
		facing = pad.facing,
		building = pad.passengerID ~= nil and isBuildingUnit(pad.passengerID),
		hx = pad.hx,
		hz = pad.hz,
		transportID = transportID,
		includeBuildings = pad.includeBuildings,
		spots = pad.spots,
	}
	recentPads[#recentPads + 1] = { pad = queued, timer = spGetTimer(), passengerID = pad.passengerID }
	queuedPads[#queuedPads + 1] = queued
end

local function hasShift(options)
	if type(options) == "table" then
		return options.shift == true or options[1] == "shift"
	end
	return type(options) == "number" and options % 64 >= CMD.OPT_SHIFT
end

---@type fun(transportID: integer, passengers: integer[], padX: number, padZ: number, from: UnloadPad?, exact: boolean?): UnloadSpot[], number
local landingSpots

---@param extraUnit integer?
---@return integer[]
local function queueScanUnits(extraUnit)
	local team = spGetMyTeamID()
	local spectating = Spring.GetSpectatingState()
	if team ~= trackedTeam or spectating ~= wasSpectating then
		trackedTransports, recentPads = {}, {}
		trackedTeam, wasSpectating, lastDiscovery = team, spectating, nil
	end
	local units, seen = {}, {} ---@type integer[], table<integer, true>
	---@param unitID integer
	local function add(unitID)
		if not seen[unitID] then
			seen[unitID] = true
			units[#units + 1] = unitID
		end
	end
	local selected = spGetSelectedUnits()
	for i = 1, #selected do
		add(selected[i])
	end
	if extraUnit then
		add(extraUnit)
	end
	for unitID in pairs(trackedTransports) do
		if not spectating and spGetUnitTeam(unitID) == team then
			add(unitID)
		else
			trackedTransports[unitID] = nil
		end
	end
	local now = spGetTimer()
	local elapsed = lastDiscovery and spDiffTimers(now, lastDiscovery)
	if not spectating and (not elapsed or elapsed < 0 or elapsed >= DISCOVERY_SECONDS) then
		lastDiscovery = now
		local teamUnits = spGetTeamUnits(team)
		for i = 1, #teamUnits do
			local unitID = teamUnits[i]
			if not seen[unitID] and TransportAPI.IsTractorTransport(unitID) then
				add(unitID)
			end
		end
	end
	table.sort(units)
	return units
end

---@param transports integer[]
---@return QueuedPad[]
local function collectQueuedPads(transports)
	local pads = {}
	local team, spectating = spGetMyTeamID(), Spring.GetSpectatingState()
	for i = 1, #transports do
		local unitID = transports[i]
		local ownUnit = not spectating and spGetUnitTeam(unitID) == team
		trackedTransports[unitID] = nil
		local queue = spGetUnitCommands(unitID, -1) or {}
		local tractor = #queue > 0 and TransportAPI.IsTractorTransport(unitID)
		local unloadTrace = {} ---@type table<integer, integer[]>
		local cargoTrace = {} ---@type table<integer, integer[]>
		if tractor then
			TransportAPI.GetExpectedCargo(unitID, unloadTrace, cargoTrace)
		end
		for j = 1, #queue do
			local params = queue[j].params
			local commandID = queue[j].id
			if UNLOAD_COMMANDS[commandID] and params and params[1] and params[2] and params[3] then
				-- a queued building takes its own footprint, everything else the unload pad
				local passengerID = (NAMED_UNLOAD_COMMANDS[commandID] and params[4] or nil) --[[@as UnitID?]]
				local buildingDefID = passengerID and spGetUnitDefID(passengerID)
				local isBuilding = buildingDefID and isImmobile[buildingDefID]
				local cargo
				if tractor then
					cargo = unloadTrace[j] or {}
				elseif passengerID then
					cargo = { passengerID }
				else
					cargo = spGetUnitIsTransporting(unitID) or {}
				end
				local padDefID = isBuilding and buildingDefID
					or (tractor and TransportAPI.GetUnloadPadType(
						unitID,
						passengerID,
						false,
						params[TransportAPI.UNLOAD_ALL_INCLUDE_BUILDINGS_PARAM] ~= 0,
						cargo
					))
					or (cargo[1] and spGetUnitDefID(cargo[1]))
				if padDefID then
					local facing = isBuilding and params[5] or nil
					local pad = {
						padDefID = padDefID,
						x = params[1],
						y = params[2],
						z = params[3],
						facing = facing,
						building = isBuilding == true,
						transportID = unitID,
						spots = {},
					}
					if isBuilding then
						if #cargo > 0 then
							pad.spots[1] = {
								defID = buildingDefID --[[@as integer]],
								x = params[1],
								y = params[2],
								z = params[3],
								rot = -(facing or 0) * HALF_PI,
							}
						end
					else
						pad.spots =
							landingSpots(unitID, cargo, params[1], params[3], nil, passengerID ~= nil, cargoTrace[j])
					end
					if buildingDefID and not isBuilding then
						pad.hx, pad.hz = passengerHalf(buildingDefID)
					end
					pads[#pads + 1] = pad
					if ownUnit then
						trackedTransports[unitID] = true
					end
				end
			end
		end
	end
	local now = spGetTimer()
	-- once the queue shows a transport's unload it draws the pad itself; a recent copy would outlive a cancel
	local inQueue = {} ---@type table<integer, true>
	for i = 1, #pads do
		local padTransportID = pads[i].transportID --[[@as integer]]
		inQueue[padTransportID] = true
	end
	for i = #recentPads, 1, -1 do
		local recent = recentPads[i]
		local transportID = assert(recent.pad.transportID, "Recent unload pad has no transport")
		if
			spDiffTimers(now, recent.timer) > RECENT_SECONDS
			or inQueue[transportID]
			or spGetUnitTeam(transportID) ~= team
		then
			table.remove(recentPads, i)
		else
			pads[#pads + 1] = recent.pad
			if not spectating then
				trackedTransports[transportID] = true
			end
		end
	end
	return pads
end

local function refreshQueuedPads(extraUnit)
	queuedPads = collectQueuedPads(queueScanUnits(extraUnit))
end

---@class UnloadCandidate
---@field unitID integer
---@field cargo integer[]
---@field roster integer[]?
---@field hasCargo boolean
---@field includeBuildings boolean?
---@field uncertain boolean?

---@param entry UnloadCandidate|UnloadEntry
---@return integer
local function cargoPriority(entry)
	return entry.uncertain and 2 or (entry.hasCargo and 1 or 3)
end

---@param transports integer[]
---@param shift boolean?
---@param ctrl boolean?
---@return UnloadCandidate[]
---@return boolean unavailable
local function unloadCandidates(transports, shift, ctrl)
	local counted = {} ---@type UnloadCandidate[]
	local unavailable = false
	local forceEmpty = fallbackPadsAllowed(ctrl)
	for i = 1, #transports do
		local unitID = transports[i]
		local cargo, uncertain, roster = cargoOf(unitID, shift, false, true)
		if cargo then
			local hasCargo = #cargo > 0
			if hasCargo or uncertain or forceEmpty then
				counted[#counted + 1] = {
					unitID = unitID,
					cargo = cargo,
					roster = roster,
					hasCargo = hasCargo,
					includeBuildings = uncertain,
					uncertain = uncertain,
				}
			end
		else
			unavailable = true
		end
	end
	return counted, unavailable
end

---@return UnloadEntry[]?
---@return boolean?
local function chooseTransports(cx, cz, shift, ctrl)
	local transports = selectedTransports()
	if #transports == 0 then
		return nil
	end

	local chosen = {} ---@type UnloadEntry[]
	local candidates, unavailable = unloadCandidates(transports, shift, ctrl)
	local land, amphib ---@type UnloadEntry?, UnloadEntry?
	if #candidates == 0 and unavailable then
		return nil
	end
	for i = 1, #candidates do
		local candidate = candidates[i]
		local unitID = candidate.unitID
		local padDefID = TransportAPI.GetUnloadPadType(unitID, nil, shift, candidate.includeBuildings == true) ---@type integer?
		local ux, _, uz = spGetUnitPosition(unitID)
		if padDefID and ux then
			local dist = (ux - cx) * (ux - cx) + (uz - cz) * (uz - cz)
			---@type UnloadEntry
			local entry = {
				unitID = unitID,
				hasCargo = candidate.hasCargo,
				padDefID = padDefID,
				amphibiousPad = amphibiousPadDefs[padDefID],
				dist = dist,
				cargo = candidate.cargo,
				roster = candidate.roster,
				includeBuildings = candidate.includeBuildings,
				uncertain = candidate.uncertain,
			}
			chosen[#chosen + 1] = entry
			if entry.hasCargo and not entry.uncertain then
				if entry.amphibiousPad then
					amphib = amphib or entry
					local landCargo, amphibCargo = {}, {}
					for j = 1, #candidate.cargo do
						local passengerID = candidate.cargo[j]
						local group = TransportAPI.HasAmphibCargo({ passengerID }) and amphibCargo or landCargo
						group[#group + 1] = passengerID
					end
					if #landCargo > 0 and #amphibCargo > 0 then
						local landPadID = TransportAPI.GetUnloadPadType(unitID, nil, shift, false, landCargo) ---@type integer?
						if landPadID and spGetGroundHeight(cx, cz) < -UnitDefs[landPadID].maxWaterDepth then
							entry.terrainSplit = true
							---@type UnloadEntry
							local followup = {
								unitID = unitID,
								hasCargo = true,
								padDefID = landPadID,
								amphibiousPad = false,
								dist = dist,
								cargo = landCargo,
								roster = landCargo,
								terrainSplit = true,
								terrainFollowup = true,
							}
							chosen[#chosen + 1] = followup
							land = land or followup
						end
					end
				else
					land = land or entry
				end
			end
		end
	end
	local prioritizeAmphib = land and amphib and spGetGroundHeight(cx, cz) < -UnitDefs[land.padDefID].maxWaterDepth
	-- Certain cargo takes the nearest spots, then uncertain cargo, then empty transports.
	table.sort(chosen, function(a, b)
		if prioritizeAmphib and a.amphibiousPad ~= b.amphibiousPad then
			return a.amphibiousPad
		end
		local rankA, rankB = cargoPriority(a), cargoPriority(b)
		if rankA ~= rankB then
			return rankA < rankB
		end
		local sizeA, sizeB = defHalfX[a.padDefID], defHalfX[b.padDefID]
		if sizeA ~= sizeB then
			return sizeA > sizeB
		end
		if a.dist ~= b.dist then
			return a.dist < b.dist
		end
		return a.unitID < b.unitID
	end)
	return chosen, prioritizeAmphib and true or false
end

-- a forward and sideways offset turned to a heading
---@return number, number
local function turned(fwd, side, sinA, cosA)
	return fwd * sinA + side * cosA, fwd * cosA - side * sinA
end

local previewSlotPieces
-- Scope slot helpers to stay below Lua 5.1's 200-local limit.
do
	local loadPadDefs = VFS.Include("scripts/Units/airTransports/loadPadsDefinitions/loadPadDefs.lua")
	local slotPieceMaps = {} ---@type table<integer, table<string, integer>>
	local slotWarnings = {} ---@type table<string, boolean>
	local spGetUnitPieceMap = Spring.GetUnitPieceMap

	---@param slots {name: string, size: number, overlapping: boolean, requires: string[]}[]
	---@param passengers integer[]
	---@param manifest TransportCargoRecord[]?
	---@return table<integer, integer>? assigned passenger IDs to canonical slot indices
	local function packPreviewSlots(slots, passengers, manifest)
		local present, assigned, occupied, pending = {}, {}, {}, {}
		for i = 1, #passengers do
			present[passengers[i]] = true
		end
		if manifest then
			for i = 1, #manifest do
				local record = manifest[i]
				if present[record.passengerID] and record.state ~= 3 and slots[record.slot] then
					assigned[record.passengerID] = record.slot
					occupied[slots[record.slot].name] = true
				end
			end
		end
		for i = 1, #passengers do
			local passengerID = passengers[i]
			if not assigned[passengerID] then
				pending[#pending + 1] = { id = passengerID, size = TransportAPI.GetPassengerSize(passengerID) }
			end
		end
		table.sort(pending, function(a, b)
			if a.size ~= b.size then
				return a.size > b.size
			end
			return a.id < b.id
		end)
		for i = 1, #pending do
			local passenger = pending[i]
			local best
			for j = 1, #slots do
				local slot = slots[j]
				if slot.size == passenger.size and not occupied[slot.name] then
					local blocked = false
					for k = 1, #slot.requires do
						if occupied[slot.requires[k]] then
							blocked = true
							break
						end
					end
					if not blocked and (not best or not slot.overlapping) then
						best = j
						if not slot.overlapping then
							break
						end
					end
				end
			end
			if not best then
				return nil
			end
			assigned[passenger.id] = best
			occupied[slots[best].name] = true
		end
		return assigned
	end

	local function warnPreviewSlot(defID, reason)
		local key = defID .. ":" .. reason
		if not slotWarnings[key] then
			slotWarnings[key] = true
			Spring.Echo("[Unload Snap] Transport " .. defID .. ": " .. reason)
		end
	end

	---@param transportID integer
	---@param passengers integer[]
	---@return table<integer, integer>? pieces passenger IDs to model piece indices
	---@return boolean? repacked
	previewSlotPieces = function(transportID, passengers)
		local defID = spGetUnitDefID(transportID)
		if not defID then
			return nil
		end
		local setup = loadPadDefs["size" .. (UnitDefs[defID].customParams.transporterseats or "0")]
		if not setup then
			warnPreviewSlot(defID, "missing cargo slot definitions")
			return nil
		end
		local pieceMap = slotPieceMaps[defID]
		if not pieceMap then
			pieceMap = spGetUnitPieceMap(transportID)
			if not pieceMap then
				return nil
			end
			slotPieceMaps[defID] = pieceMap
		end
		local manifest = TransportAPI.GetUnitIsTransporting(transportID)
		if not manifest then
			return nil
		end
		local slots = setup.cargo.slots
		local assigned = packPreviewSlots(slots, passengers, manifest)
		local repacked = assigned == nil
		if repacked then
			-- A future pickup can require the transport script to rearrange its existing cargo.
			assigned = packPreviewSlots(slots, passengers)
		end
		if not assigned then
			warnPreviewSlot(defID, "no compatible preview cargo layout")
			return nil
		end
		local pieces = {}
		for passengerID, slotIndex in pairs(assigned) do
			local name = slots[slotIndex].name
			local pieceID = pieceMap[name]
			if pieceID then
				pieces[passengerID] = pieceID
			else
				warnPreviewSlot(defID, "missing cargo slot piece " .. name)
			end
		end
		return pieces, repacked
	end
end

-- each passenger's offset from the transport, forward and sideways of the transport's heading
---@return CargoOffset[]? layout, number heading, number tx, number tz
local function cargoLayout(transportID, passengers, exact, roster)
	local tx, _, tz = spGetUnitPosition(transportID)
	if not tx then
		return nil, 0, 0, 0
	end
	local heading = spGetUnitHeading(transportID, true) or 0
	local sinH, cosH = mathSin(heading), mathCos(heading)
	local tractor = not exact and TransportAPI.IsTractorTransport(transportID)
	local slotPieces, repacked
	if tractor then
		for i = 1, #passengers do
			if spGetUnitTransporter(passengers[i]) ~= transportID then
				slotPieces, repacked = previewSlotPieces(transportID, roster or passengers)
				break
			end
		end
	end
	local layout = {} ---@type CargoOffset[]
	for i = 1, #passengers do
		local passengerID = passengers[i]
		local defID = spGetUnitDefID(passengerID)
		local px, _, pz = spGetUnitPosition(passengerID)
		local aboard = spGetUnitTransporter(passengerID) == transportID
		if tractor and (not aboard or repacked) then
			local pieceID = slotPieces and slotPieces[passengerID]
			if pieceID then
				px, _, pz = spGetUnitPiecePosDir(transportID, pieceID)
			else
				px = nil
			end
		end
		if defID and px then
			local offset = not exact and (aboard or tractor)
			local ox, oz = offset and px - tx or 0, offset and pz - tz or 0
			layout[#layout + 1] = {
				id = passengerID,
				transportID = transportID,
				defID = defID,
				fwd = ox * sinH + oz * cosH,
				side = ox * cosH - oz * sinH,
				heading = spGetUnitHeading(passengerID, true) or 0,
				ox = 0,
				oz = 0,
			}
		end
	end
	return layout, heading, tx, tz
end

-- Whole-cargo unloads keep seat offsets; named passengers land on the commanded point.
---@param from UnloadPad? the transport's drop before this one, where it comes from
---@param exact boolean?
---@param roster integer[]? all cargo aboard at this drop, including passengers staying aboard
---@return UnloadSpot[] spots, number arrive
landingSpots = function(transportID, passengers, padX, padZ, from, exact, roster)
	local layout, heading, tx, tz = cargoLayout(transportID, passengers, exact, roster)
	local spots = {}
	if not layout then
		return spots, heading
	end
	local arrive = heading
	if from then
		tx, tz, arrive = from.x, from.z, from.arrive or heading
	end
	local dx, dz = padX - tx, padZ - tz
	if dx * dx + dz * dz > ARRIVE_TURN_DIST * ARRIVE_TURN_DIST then
		arrive = math.atan2(dx, dz)
	end
	local sinA, cosA = mathSin(arrive), mathCos(arrive)
	for i = 1, #layout do
		local passenger = layout[i]
		local ox, oz = 0, 0 ---@type number, number
		if not exact then
			ox, oz = turned(passenger.fwd, passenger.side, sinA, cosA)
		end
		local x, z = padX + ox, padZ + oz
		local y = mathMax(spGetGroundHeight(x, z), 0)
		local rot = passenger.heading - heading + arrive
		if isImmobile[passenger.defID] then
			x, y, z = spPos2BuildPos(passenger.defID, x, y, z)
			rot = mathFloor(rot / HALF_PI + 0.5) * HALF_PI
		end
		spots[#spots + 1] = { defID = passenger.defID, x = x, y = y, z = z, rot = rot }
	end
	return spots, arrive
end

---@return { id: integer, passengers: integer[] }[]
---@return boolean uncertain
local function buildingsToPlace(shift)
	if drop then
		return isBuildingUnit(drop[2]) and { { id = drop[1], passengers = { drop[2] } } } or {}, false
	end
	local loads, uncertain = {}, false
	local transports = selectedTransports()
	for i = 1, #transports do
		local buildings, unknown = cargoOf(transports[i], shift, true)
		uncertain = uncertain or buildings == nil or unknown == true
		if buildings and #buildings > 0 then
			loads[#loads + 1] = { id = transports[i], passengers = buildings }
		end
	end
	return loads, uncertain
end

local function firstBuildingDefID(shift)
	local loads = buildingsToPlace(shift)
	local firstDefID
	for i = 1, #loads do
		local passengers = loads[i].passengers
		for j = 1, #passengers do
			local defID = spGetUnitDefID(passengers[j])
			if defID and (not firstDefID or defID < firstDefID) then
				firstDefID = defID
			end
		end
	end
	return firstDefID
end

local function buildingSpacing(defID)
	local source = WG.PersistentBuildSpacing
	if defID ~= spacingDefID or source ~= spacingSource then
		spacingDefID, spacingSource = defID, source
		spacingValue = source and source.Get(defID) or spGetBuildSpacing()
	end
	return assert(spacingValue, "Building spacing was not initialized")
end

---@return UnloadPlan
local function newPlan(cx, cz, shift, ctrl)
	return {
		cx = cx,
		cz = cz,
		shift = shift,
		ctrl = fallbackPadsAllowed(ctrl),
		frame = spGetGameFrame(),
		pads = {},
		failed = {},
		cursors = {},
	}
end

---@param shape BuildShape
---@param step number
---@return integer count
---@return fun(index: integer): number, number positionAt
local function shapeSlots(shape, step)
	if shape.kind == "single" then
		return 1, function()
			return shape.ex, shape.ez
		end
	end
	local sx, sz = shape.sx, shape.sz
	local dx, dz = shape.ex - sx, shape.ez - sz
	if shape.kind == "line" then
		if shape.lock then
			if mathAbs(dx) >= mathAbs(dz) then
				dz = 0
			else
				dx = 0
			end
		end
		-- The dominant axis sets spacing so diagonal footprints do not overlap.
		local length = mathMax(mathAbs(dx), mathAbs(dz))
		local ux, uz = 0, 0
		if length > 0 then
			ux, uz = dx / length, dz / length
		end
		return mathFloor(length / step) + 1,
			function(index)
				return sx + ux * index * step, sz + uz * index * step
			end
	end
	local columns, rows = mathFloor(mathAbs(dx) / step) + 1, mathFloor(mathAbs(dz) / step) + 1
	local signX, signZ = dx >= 0 and 1 or -1, dz >= 0 and 1 or -1
	if shape.kind == "box" or columns == 1 or rows == 1 then
		return columns * rows,
			function(index)
				return sx + signX * (index % columns) * step, sz + signZ * mathFloor(index / columns) * step
			end
	end
	return 2 * (columns + rows) - 4,
		function(index)
			local i, j
			if index < columns then
				i, j = index, 0
			else
				index = index - columns
				if index < rows - 1 then
					i, j = columns - 1, index + 1
				else
					index = index - (rows - 1)
					if index < columns - 1 then
						i, j = columns - 2 - index, rows - 1
					else
						i, j = 0, rows - 2 - (index - (columns - 1))
					end
				end
			end
			return sx + signX * i * step, sz + signZ * j * step
		end
end

---@return "single"|"line"|"box"|"hollow", boolean?
local function buildShapeMode(shift)
	if not buildDrag then
		return "single"
	end
	local alt, ctrl = Spring.GetModKeyState()
	local kind = "single"
	if shift then
		kind = alt and (ctrl and "hollow" or "box") or "line"
	end
	return kind, ctrl and not alt
end

---@return BuildShape
local function currentShape(cx, cz, shift)
	local kind, lock = buildShapeMode(shift)
	return {
		kind = kind,
		sx = buildDrag and buildDrag.x or cx,
		sz = buildDrag and buildDrag.z or cz,
		ex = cx,
		ez = cz,
		lock = lock,
	}
end

-- Each gesture places one type; carriers compete by distance within it.
---@param loads { id: integer, passengers: integer[] }[]
---@param shape BuildShape
---@return UnloadPlan?
local function placementPlan(loads, shape, shift, uncertain, preserveQueue)
	local facing = spGetBuildFacing() or 0
	local result = newPlan(shape.ex, shape.ez, shift)
	result.facing, result.place = facing, false
	result.shapeKind, result.shapeLock = shape.kind, shape.lock
	result.buildingCounts = {}
	local cargo = {} ---@type BuildingPassenger[]
	local ignore = {} ---@type table<integer, true>
	for i = 1, #loads do
		local load = loads[i]
		local tx, _, tz = spGetUnitPosition(load.id)
		if tx then
			for unitID in pairs(ownUnits(load.id)) do
				ignore[unitID] = true
			end
			for j = 1, #load.passengers do
				local defID = spGetUnitDefID(load.passengers[j])
				if defID then
					cargo[#cargo + 1] = {
						transportID = load.id,
						passengerID = load.passengers[j],
						defID = defID,
						x = tx,
						z = tz,
					}
				end
			end
		end
	end
	if #cargo == 0 then
		return result
	end
	table.sort(cargo, function(a, b)
		if a.defID ~= b.defID then
			return a.defID < b.defID
		end
		return a.passengerID < b.passengerID
	end)
	for i = 1, #cargo do
		local defID = cargo[i].defID
		local group = result.buildingCounts[#result.buildingCounts]
		if group and group.defID == defID then
			group.count = group.count + 1
		else
			result.buildingCounts[#result.buildingCounts + 1] =
				{ defID = defID, count = 1, texture = "#" .. defID, text = "" }
		end
	end
	for i = 1, #result.buildingCounts do
		local group = result.buildingCounts[i]
		group.text = tostring(group.count) .. (uncertain and "+" or "")
	end
	local firstType = result.buildingCounts[1]
	local hx, hz = footprintHalf(firstType.defID, facing)
	local step = mathMax(2 * hx, 2 * hz) + BUILD_SQUARE * buildingSpacing(firstType.defID)
	local facingAngle = facing * HALF_PI
	local slotCount, positionAt = shapeSlots(shape, step)
	local reservations = {} ---@type table<integer, UnloadRect[]>
	local queued = (shift or preserveQueue) and queuedRects(true)
	local placed = {} ---@type UnloadRect[]
	local nextPassenger = 1
	for i = 0, slotCount - 1 do
		if nextPassenger > firstType.count then
			break
		end
		local wx, wz = positionAt(i)
		local entry = cargo[nextPassenger]
		local chosen = nextPassenger
		local nearest = (entry.x - wx) ^ 2 + (entry.z - wz) ^ 2
		for j = nextPassenger + 1, firstType.count do
			local candidate = cargo[j]
			local dist = (candidate.x - wx) ^ 2 + (candidate.z - wz) ^ 2
			if dist < nearest or (dist == nearest and candidate.passengerID < entry.passengerID) then
				chosen, entry, nearest = j, candidate, dist
			end
		end
		local defID = entry.defID
		local bx, by, bz = spPos2BuildPos(defID, wx, spGetGroundHeight(wx, wz), wz, facing)
		if not overlaps(bx, bz, hx, hz, placed) then
			placed[#placed + 1] = { x = bx, z = bz, hx = hx, hz = hz }
			local reserved = queued or reservations[entry.transportID]
			if not reserved then
				reserved = queuedRects(false, { [entry.transportID] = true })
				reservations[entry.transportID] = reserved
			end
			local fits = spotFree(defID, bx, by, bz, facing)
				and standingClear(bx, by, bz, ignore)
				and not overlaps(bx, bz, hx, hz, reserved)
			result.place = result.place or fits
			result.pads[#result.pads + 1] = {
				transportID = entry.transportID,
				padDefID = defID,
				x = bx,
				y = by,
				z = bz,
				passengerID = entry.passengerID,
				spots = fits and { { defID = defID, x = bx, y = by, z = bz, rot = facingAngle } } or {},
				fits = fits,
				facing = facing,
			}
			if fits then
				cargo[nextPassenger], cargo[chosen] = cargo[chosen], cargo[nextPassenger]
				nextPassenger = nextPassenger + 1
			end
		end
	end
	return result
end

-- one passenger's own drop: the free spot nearest x, z, clear of the spots already handed out
---@param p UnloadPlan
local function addNamedPad(p, transportID, passengerID, x, z, reserved, budget)
	local defID = spGetUnitDefID(passengerID)
	local building = defID and isImmobile[defID]
	local padDefID = building and defID or TransportAPI.GetUnloadPadType(transportID, passengerID) ---@type integer?
	if not (defID and padDefID) then
		return budget
	end
	local px, py, pz
	local hx, hz ---@type number?, number?
	if not building then
		hx, hz = passengerHalf(defID)
	end
	local own = ownUnits(transportID)
	px, py, pz, budget = findUnloadSpot(transportID, padDefID, x, z, reserved, budget, own, hx, hz, p)
	if not (px and py and pz) then
		p.failed[#p.failed + 1] = { unitID = transportID, padDefID = padDefID, passengerID = passengerID, x = x, z = z }
		return budget
	end
	---@type UnloadPad
	local pad = {
		transportID = transportID,
		padDefID = padDefID,
		x = px,
		y = py,
		z = pz,
		passengerID = passengerID,
		hx = hx,
		hz = hz,
		spots = {},
	}
	if building then
		pad.spots = { { defID = defID, x = px, y = py, z = pz, rot = 0 } }
	else
		local from ---@type UnloadPad?
		for i = #p.pads, 1, -1 do
			if p.pads[i].transportID == transportID then
				from = p.pads[i]
				break
			end
		end
		pad.spots, pad.arrive = landingSpots(transportID, { passengerID }, px, pz, from, true)
	end
	p.pads[#p.pads + 1] = pad
	reserved[#reserved + 1] = padRect(pad)
	return budget
end

-- a transport's whole cargo on the free pad nearest x, z
---@param p UnloadPlan
local function addCargoPad(p, transportID, padDefID, x, z, reserved, budget, includeBuildings, entry, remainingCargo)
	local cargo, uncertain, roster
	if entry and entry.terrainSplit then
		cargo, uncertain, roster = remainingCargo or entry.cargo, entry.uncertain, entry.roster
	else
		cargo, uncertain, roster = cargoOf(transportID, p.shift, false, includeBuildings)
	end
	if not cargo then
		return budget
	end
	local fallback = #cargo == 0 and not uncertain
	local px, py, pz, left = findUnloadSpot(transportID, padDefID, x, z, reserved, budget, nil, nil, nil, p)
	if px and py and pz then
		cargo = TransportAPI.GetUnloadablePassengers(cargo, px, py, pz)
		---@type UnloadPad
		local pad = {
			transportID = transportID,
			padDefID = padDefID,
			x = px,
			y = py,
			z = pz,
			spots = landingSpots(transportID, cargo, px, pz, nil, nil, roster),
			includeBuildings = includeBuildings,
			uncertain = uncertain,
			fallback = fallback,
		}
		p.pads[#p.pads + 1] = pad
		reserved[#reserved + 1] = padRect(pad)
	else
		p.failed[#p.failed + 1] = {
			unitID = transportID,
			padDefID = padDefID,
			x = x,
			z = z,
			includeBuildings = includeBuildings,
		}
	end
	return left
end

local function snapStart(chosen, x, z)
	local first = chosen[1]
	local land, amphib ---@type UnloadEntry?, UnloadEntry?
	for i = 1, #chosen do
		local entry = chosen[i]
		if entry.hasCargo and not entry.uncertain then
			if entry.amphibiousPad then
				amphib = amphib or entry
			else
				land = land or entry
			end
		end
	end
	if land and amphib then
		first = spGetGroundHeight(x, z) < -UnitDefs[land.padDefID].maxWaterDepth and amphib or land
	end
	if first then
		local sx, sz = snapSearchStart(first.unitID, first.padDefID, x, z)
		if sx and sz then
			return { x = sx, z = sz }, first.padDefID
		end
		return false, first.padDefID
	end
	return false
end

local function landSnapStart(chosen, x, z, prioritizeAmphib)
	if prioritizeAmphib then
		for i = 1, #chosen do
			local entry = chosen[i]
			if not entry.amphibiousPad then
				local sx, sz = snapSearchStart(entry.unitID, entry.padDefID, x, z)
				return sx and sz and { x = sx, z = sz } or false, entry.padDefID, i
			end
		end
	end
end

local function planSignature(chosen)
	local parts = {}
	for i = 1, #chosen do
		local entry = chosen[i]
		parts[#parts + 1] = table.concat({
			entry.unitID,
			entry.padDefID,
			entry.hasCargo and 1 or 0,
			entry.includeBuildings and 1 or 0,
			table.concat(entry.cargo or {}, ","),
		}, ":")
	end
	for i = 1, #queuedPads do
		local pad = queuedPads[i]
		parts[#parts + 1] = table.concat({
			pad.transportID or 0,
			pad.padDefID,
			pad.x,
			pad.z,
			pad.facing or 0,
			pad.hx or 0,
			pad.hz or 0,
		}, ":")
	end
	return table.concat(parts, ";")
end

local function remainingLandCargo(entry, pads)
	for i = 1, #pads do
		local pad = pads[i]
		if pad.transportID == entry.unitID then
			local cargo = assert(entry.cargo)
			local unloaded = TransportAPI.GetUnloadablePassengers(cargo, pad.x, pad.y, pad.z)
			local unloadedIDs, remaining = {}, {}
			for j = 1, #unloaded do
				unloadedIDs[unloaded[j]] = true
			end
			for j = 1, #cargo do
				local passengerID = cargo[j]
				if not unloadedIDs[passengerID] then
					remaining[#remaining + 1] = passengerID
				end
			end
			return remaining
		end
	end
end

---@param p UnloadPlan
---@param chosen UnloadEntry[]
local function fillCargoPads(p, chosen, first, x, z, reserved, budget)
	for i = first, #chosen do
		if i == p.landIndex then
			budget = SEARCH_BUDGET
		end
		local entry = chosen[i]
		local remainingCargo = entry.terrainFollowup and remainingLandCargo(entry, p.pads)
		if not entry.terrainFollowup or (remainingCargo and #remainingCargo > 0) then
			budget = addCargoPad(
				p,
				entry.unitID,
				entry.padDefID,
				x,
				z,
				reserved,
				budget,
				entry.includeBuildings,
				entry,
				remainingCargo
			)
		end
	end
end

---@return UnloadPlan?
local function makePlan(cx, cz, shift, preserveQueue, ctrl)
	if placingBuildings(shift) then
		local loads, uncertain = buildingsToPlace(shift)
		return placementPlan(loads, currentShape(cx, cz, shift), shift, uncertain, preserveQueue)
	end
	local result = newPlan(cx, cz, shift, ctrl)
	if drop then
		local reserved = queuedRects(shift or preserveQueue, { [drop[1]] = true })
		addNamedPad(result, drop[1], drop[2], cx, cz, reserved, SEARCH_BUDGET)
		return result
	end
	local chosen, prioritizeAmphib = chooseTransports(cx, cz, shift, ctrl)
	if not chosen then
		return nil
	end
	local replacing = {}
	for i = 1, #chosen do
		replacing[chosen[i].unitID] = true
	end
	local reserved = queuedRects(shift, replacing)
	result.chosen = chosen
	result.signature = planSignature(chosen)
	result.start, result.startPadDefID = snapStart(chosen, cx, cz)
	result.landStart, result.landStartPadDefID, result.landIndex = landSnapStart(chosen, cx, cz, prioritizeAmphib)
	fillCargoPads(result, chosen, 1, cx, cz, reserved, SEARCH_BUDGET)
	return result
end

---@param old UnloadPlan
---@return UnloadPlan?
local function refreshPlan(old, cx, cz, shift)
	if not old.chosen or not old.signature then
		return nil
	end
	local chosen, prioritizeAmphib = chooseTransports(cx, cz, shift, old.ctrl)
	if not chosen or planSignature(chosen) ~= old.signature then
		return nil
	end
	local start, startPadDefID = snapStart(chosen, cx, cz)
	local landStart, landStartPadDefID, landIndex = landSnapStart(chosen, cx, cz, prioritizeAmphib)
	if
		not start
		or not old.start
		or start.x ~= old.start.x
		or start.z ~= old.start.z
		or startPadDefID ~= old.startPadDefID
		or landStartPadDefID ~= old.landStartPadDefID
		or (landStart and old.landStart and (landStart.x ~= old.landStart.x or landStart.z ~= old.landStart.z))
		or (not landStart ~= not old.landStart)
	then
		return nil
	end
	local replacing = {}
	for i = 1, #chosen do
		replacing[chosen[i].unitID] = true
	end
	local reserved = queuedRects(shift, replacing)
	local padIndex = 0
	for i = 1, #chosen do
		local entry = chosen[i]
		local remainingCargo = entry.terrainFollowup and remainingLandCargo(entry, old.pads)
		if not entry.terrainFollowup or (remainingCargo and #remainingCargo > 0) then
			padIndex = padIndex + 1
			local pad = old.pads[padIndex]
			local hx, hz = defHalfX[entry.padDefID], defHalfZ[entry.padDefID]
			if
				not pad
				or pad.transportID ~= entry.unitID
				or pad.padDefID ~= entry.padDefID
				or not spotFree(pad.padDefID, pad.x, pad.y, pad.z, 0)
				or overlaps(pad.x, pad.z, hx, hz, reserved)
			then
				local result = newPlan(cx, cz, shift, old.ctrl)
				result.chosen, result.signature, result.start, result.startPadDefID =
					chosen, old.signature, start, startPadDefID
				result.landStart, result.landStartPadDefID, result.landIndex = landStart, landStartPadDefID, landIndex
				reserved = queuedRects(shift, replacing)
				for j = 1, padIndex - 1 do
					result.pads[j] = old.pads[j]
					reserved[#reserved + 1] = padRect(old.pads[j])
				end
				fillCargoPads(result, chosen, i, cx, cz, reserved, SEARCH_BUDGET)
				return result
			end
			local cargo = TransportAPI.GetUnloadablePassengers(remainingCargo or entry.cargo or {}, pad.x, pad.y, pad.z)
			pad.spots = landingSpots(pad.transportID, cargo, pad.x, pad.z, nil, nil, entry.roster)
			reserved[#reserved + 1] = padRect(pad)
		end
	end
	if padIndex ~= #old.pads then
		return nil
	end
	old.frame = spGetGameFrame()
	return old
end

-- how far from its point a plain click's plan reaches. An area unload only spreads once its circle is wider.
---@param p UnloadPlan?
---@param cx number
---@param cz number
local function planReach(p, cx, cz)
	local reach = 0 ---@type number
	local pads = p and p.pads or {} ---@type UnloadPad[]
	for i = 1, #pads do
		local pad = pads[i]
		local hx, hz = footprintHalf(pad.padDefID, pad.facing)
		local half = mathMax(pad.hx or hx, pad.hz or hz)
		reach = mathMax(reach, mathSqrt((pad.x - cx) ^ 2 + (pad.z - cz) ^ 2) + half)
	end
	return reach
end

-- sunflower spiral: an even cover of a circle
---@class SunflowerPoint
---@field x number
---@field z number
---@field taken boolean?

---@return SunflowerPoint[]
local function sunflower(cx, cz, radius, count)
	local points = {} ---@type SunflowerPoint[]
	for i = 1, count do
		local r = count > 1 and radius * mathSqrt((i - 0.5) / count) or 0
		points[i] = { x = cx + r * mathCos(i * GOLDEN_ANGLE), z = cz + r * mathSin(i * GOLDEN_ANGLE) }
	end
	return points
end

-- an area unload: every passenger gets its own spot, spread over the circle
---@return UnloadPlan?
local function spreadPlan(cx, cz, radius, shift, transports, reserved, ctrl)
	local loads, empty, total, passengers = {}, {}, 0, 0
	local candidates, unavailable = unloadCandidates(transports, shift, ctrl)
	if unavailable then
		return nil
	end
	for i = 1, #candidates do
		local candidate = candidates[i]
		if candidate.uncertain then
			return nil
		end
		local unitID, carried = candidate.unitID, candidate.cargo
		local x, _, z = spGetUnitPosition(unitID)
		if x then
			if #carried > 0 then
				loads[#loads + 1] = { unitID = unitID, cargo = carried, x = x, z = z }
				passengers = passengers + #carried
				total = total + #carried
			else
				local padDefID = TransportAPI.GetUnloadPadType(unitID, nil, shift, false)
				if padDefID then
					empty[#empty + 1] = { unitID = unitID, padDefID = padDefID, x = x, z = z }
					total = total + 1
				end
			end
		end
	end
	if total == 0 then
		return nil
	end
	if not reserved then
		local replacing = {}
		for i = 1, #loads do
			replacing[loads[i].unitID] = true
		end
		for i = 1, #empty do
			replacing[empty[i].unitID] = true
		end
		reserved = queuedRects(shift, replacing)
	end
	local points = sunflower(cx, cz, radius, total)
	local result = newPlan(cx, cz, shift, ctrl)
	result.spread = true
	local budget = SEARCH_BUDGET ---@type number
	local function takePoint(x, z)
		local best ---@type SunflowerPoint?
		local bestDist ---@type number?
		for j = 1, total do
			local point = points[j]
			local dist = (point.x - x) ^ 2 + (point.z - z) ^ 2
			if not point.taken and (not bestDist or dist < bestDist) then
				best, bestDist = point, dist
			end
		end
		assert(best, "Unload area has no remaining point")
		best.taken = true
		return best
	end
	-- transports take turns, each picking the free point nearest to its last one
	local left, turn = passengers, 0
	while left > 0 do
		turn = turn + 1
		for i = 1, #loads do
			local load = loads[i]
			local passengerID = load.cargo[turn]
			if passengerID then
				local best = takePoint(load.x, load.z)
				load.x, load.z = best.x, best.z
				budget = addNamedPad(result, load.unitID, passengerID, best.x, best.z, reserved, budget)
				left = left - 1
			end
		end
	end
	for i = 1, #empty do
		local entry = empty[i]
		local point = takePoint(entry.x, entry.z)
		budget = addCargoPad(result, entry.unitID, entry.padDefID, point.x, point.z, reserved, budget, false)
	end
	return result
end

-- cargo for a drawn line, for the transports that count in the selection (see unloadCandidates). Every unload
-- transport selected must be a tractor beam one.
---@param shift boolean? the key held when not given
---@return { unitID: integer, cargo: integer[], along: number, includeBuildings: boolean? }[]? loads, integer points
local function lineCargo(shift, ctrl)
	if shift == nil then
		shift = TransportUI.shiftHeld()
	end
	local selected = spGetSelectedUnits()
	local transports = {} ---@type integer[]
	for i = 1, #selected do
		local unitID = selected[i]
		if Spring.FindUnitCmdDesc(unitID, CMD_UNLOAD_ALL) or Spring.FindUnitCmdDesc(unitID, CMD.UNLOAD_UNITS) then
			if not TransportAPI.IsTractorTransport(unitID) then
				return nil, 0
			end
			transports[#transports + 1] = unitID
		end
	end
	local loads, total = {}, 0
	local candidates = unloadCandidates(transports, shift, ctrl)
	for i = 1, #candidates do
		local candidate = candidates[i]
		loads[#loads + 1] = {
			unitID = candidate.unitID,
			cargo = candidate.cargo,
			along = 0,
			includeBuildings = candidate.includeBuildings,
		}
		total = total + #candidate.cargo
	end
	if #loads == 1 and loads[1].includeBuildings then
		return nil, 0
	end
	-- several transports: a point each for the whole cargo; one transport: a point per passenger
	local points = #loads > 1 and #loads or total
	if points < 2 then
		return nil, 0
	end
	return loads, points
end

-- stops drawing the ghosts past the first keep
local function trimGhosts(keep)
	local stopDraw = WG.StopDrawUnitShapeGL4 -- gone when DrawUnitShape GL4 shuts down first
	for i = #ghosts, keep + 1, -1 do
		if stopDraw and ghosts[i].id then
			stopDraw(ghosts[i].id)
		end
		ghosts[i] = nil
	end
end

-- the cargo as ghosts where it lands; the brackets in DrawWorld carry the preview when DrawUnitShape GL4 is off
local function syncGhosts()
	if not WG.DrawUnitShapeGL4 then
		return
	end
	if not TransportUI.settingOn("ghosts") then
		trimGhosts(0)
		return
	end
	local pads = plan and plan.pads or {} ---@type UnloadPad[]
	local myTeam = spGetMyTeamID()
	local count = 0
	for i = 1, #pads do
		local spots = pads[i].spots
		for j = 1, #spots do
			local spot = spots[j]
			count = count + 1
			local ghost = ghosts[count]
			if ghost and ghost.defID ~= spot.defID then
				if ghost.id then
					WG.StopDrawUnitShapeGL4(ghost.id)
				end
				ghost = nil
			end
			if not ghost or ghost.x ~= spot.x or ghost.z ~= spot.z or ghost.rot ~= spot.rot then
				local updateID = ghost and ghost.id
				local id = WG.DrawUnitShapeGL4(
					spot.defID,
					spot.x,
					spot.y,
					spot.z,
					spot.rot,
					GHOST_ALPHA,
					myTeam,
					0,
					0,
					updateID
				)
				ghosts[count] = { id = id, defID = spot.defID, x = spot.x, z = spot.z, rot = spot.rot }
			end
		end
	end
	for i = 1, #queuedPads do
		local spots = queuedPads[i].spots or {} ---@type UnloadSpot[]
		for j = 1, #spots do
			local spot = spots[j]
			count = count + 1
			local ghost = ghosts[count]
			if ghost and ghost.defID ~= spot.defID then
				if ghost.id then
					WG.StopDrawUnitShapeGL4(ghost.id)
				end
				ghost = nil
			end
			if not ghost or ghost.x ~= spot.x or ghost.z ~= spot.z or ghost.rot ~= spot.rot then
				local id = WG.DrawUnitShapeGL4(
					spot.defID,
					spot.x,
					spot.y,
					spot.z,
					spot.rot,
					GHOST_ALPHA,
					myTeam,
					0,
					0,
					ghost and ghost.id
				)
				ghosts[count] = { id = id, defID = spot.defID, x = spot.x, z = spot.z, rot = spot.rot }
			end
		end
	end
	trimGhosts(count)
end

local function armUnload()
	local index = Spring.GetCmdDescIndex(CMD_UNLOAD_ALL) or Spring.GetCmdDescIndex(CMD.UNLOAD_UNITS)
	return index ~= nil and spSetActiveCommand(index)
end

local function armBuildingUnload()
	local index = Spring.GetCmdDescIndex(CMD_UNLOAD_BUILDING)
	return index ~= nil and spSetActiveCommand(index)
end

local function unloadKey()
	local units, buildings = cargoKinds(TransportUI.shiftHeld())
	local _, active = Spring.GetActiveCommand()
	if units == 0 or buildings == 0 or not UNLOAD_MODE_COMMANDS[active or 0] then
		return
	end
	local armed = active == CMD_UNLOAD_BUILDING and armUnload() or active ~= CMD_UNLOAD_BUILDING and armBuildingUnload()
	if armed then
		drop, plan, buildDrag = nil, nil, nil
		return true
	end
end

local function cycleUnload()
	local units, buildings = cargoKinds(TransportUI.shiftHeld())
	local _, active = Spring.GetActiveCommand()
	local armed
	if active == CMD_UNLOAD_BUILDING then
		armed = units > 0 and armUnload()
	elseif UNLOAD_MODE_COMMANDS[active or 0] then
		armed = buildings > 0 and armBuildingUnload()
	else
		armed = units == 0 and buildings > 0 and armBuildingUnload() or armUnload()
	end
	if armed then
		drop, plan, buildDrag = nil, nil, nil
	end
	return armed or nil
end

local function finishDrop()
	if drop then
		drop = nil
		dropPlaced = true
	end
end

local function unloadAllParams(x, y, z, includeBuildings)
	local params = { x, y, z, x, y, z }
	params[TransportAPI.UNLOAD_ALL_INCLUDE_BUILDINGS_PARAM] = includeBuildings and 1 or 0
	return params
end

local function markQueuedUnload(shift)
	issuedSinceUpdate, rearmCommand = true, nil
	if shift and unloadMode() == "active" then
		disarmWhenEmpty = true
		kindsCache = {}
	end
end

---@param p UnloadPlan
---@param insertAt integer? queue position the drops go in at, the orders behind them kept
---@return boolean issued
local function issuePlan(p, options, insertAt)
	if p.place == false then
		return false
	end
	local issued = false
	-- a transport's later drops queue behind its first
	local given = {} ---@type table<integer, true>
	local function give(transportID, params, includeBuildings)
		issued = true
		local cmdID = params[4] and CMD_UNLOAD_NAMED or CMD_UNLOAD_ALL
		if cmdID == CMD_UNLOAD_ALL then
			params = unloadAllParams(params[1], params[2], params[3], includeBuildings)
		end
		if insertAt then
			local order = { insertAt, cmdID, 0 }
			for i = 1, #params do
				order[#order + 1] = params[i]
			end
			spGiveOrderToUnit(transportID, CMD.INSERT, order, CMD.OPT_ALT)
			insertAt = insertAt + 1
			return
		end
		spGiveOrderToUnit(transportID, cmdID, params, given[transportID] and CMD.OPT_SHIFT or options)
		given[transportID] = true
	end
	for i = 1, #p.pads do
		local pad = p.pads[i]
		if p.place == nil or pad.fits then
			local replacesQueue = not insertAt and not given[pad.transportID] and not hasShift(options)
			give(
				pad.transportID,
				{ pad.x, pad.y, pad.z, pad.passengerID, p.place and p.facing or nil },
				pad.includeBuildings
			)
			rememberIssued(pad, pad.transportID, replacesQueue)
		end
	end
	-- no free spot found here: hand the raw point to the gadget, which searches with everything it knows
	for i = 1, #p.failed do
		local entry = p.failed[i]
		local x, z = entry.x or p.cx, entry.z or p.cz
		give(entry.unitID, { x, spGetGroundHeight(x, z), z, entry.passengerID }, entry.includeBuildings)
	end
	if issued then
		markQueuedUnload(p.shift)
		finishDrop()
	end
	return issued
end

-- the info panel's cargo icons: arm the unload command for one passenger of the selected transport
local function dropUnit(transportID, passengerID)
	local selected = spGetSelectedUnits()
	if #selected ~= 1 or selected[1] ~= transportID or not TransportAPI.IsTractorTransport(transportID) then
		return false
	end
	if not isCarrying(transportID, passengerID) then
		return false
	end
	local arm = isBuildingUnit(passengerID) and armBuildingUnload or armUnload
	if not arm() then
		return false
	end
	drop = { transportID, passengerID }
	plan = nil
	return true
end

-- the info panel's cargo icons, plain click: that passenger goes down where the transport is
local function dropHere(transportID, passengerID)
	local x, _, z = spGetUnitPosition(transportID)
	if not (x and z and TransportAPI.IsTractorTransport(transportID) and isCarrying(transportID, passengerID)) then
		return false
	end
	local queue = spGetUnitCommands(transportID, -1) or {}
	for i = 1, #queue do
		local params = queue[i].params
		if NAMED_UNLOAD_COMMANDS[queue[i].id] and params and params[4] == passengerID then
			return true -- already on its way down
		end
	end
	local now = spGetTimer()
	for i = 1, #recentPads do
		local recent = recentPads[i]
		if recent.passengerID == passengerID and spDiffTimers(now, recent.timer) <= RECENT_SECONDS then
			return true
		end
	end
	-- in front of the transport's other orders, behind the unloads already there: quick clicks go down in order
	local front = 0
	while queue[front + 1] and UNLOAD_COMMANDS[queue[front + 1].id] do
		front = front + 1
	end
	local append = front > 0
	refreshQueuedPads(transportID)
	local armed = drop ~= nil
	drop = { transportID, passengerID }
	local p = makePlan(x, z, append, true)
	drop = nil
	dropPlaced = dropPlaced or armed
	plan = nil
	if not p or p.place == false or (#p.pads == 0 and #p.failed == 0) then
		return false
	end
	issuePlan(p, 0, front)
	return true
end

-- a line drawn with custom formations: transports take it in the order they stand along it, several
-- a node each for their whole cargo, a lone one a node per passenger
---@return UnloadPlan?
local function linePlan(nodes, shift, ctrl)
	local loads, points = lineCargo(shift, ctrl)
	if not loads or points ~= #nodes then
		return nil
	end
	local first, last = nodes[1], nodes[points]
	local dirX, dirZ = last[1] - first[1], last[3] - first[3]
	for i = 1, #loads do
		local x, _, z = spGetUnitPosition(loads[i].unitID)
		loads[i].along = x and (x * dirX + z * dirZ) or 0
	end
	table.sort(loads, function(a, b)
		return a.along < b.along
	end)
	local replacing = {}
	for i = 1, #loads do
		replacing[loads[i].unitID] = true
	end
	local reserved = queuedRects(shift, replacing)
	local result = newPlan(first[1], first[3], shift, ctrl)
	local budget, node = SEARCH_BUDGET, 0 ---@type number, integer
	for i = 1, #loads do
		local load = loads[i]
		if #loads > 1 then
			local padDefID = TransportAPI.GetUnloadPadType(load.unitID, nil, shift, load.includeBuildings == true) ---@type integer?
			if padDefID then
				budget = addCargoPad(
					result,
					load.unitID,
					padDefID,
					nodes[i][1],
					nodes[i][3],
					reserved,
					budget,
					load.includeBuildings
				)
			end
		else
			for j = 1, #load.cargo do
				node = node + 1
				local point = nodes[node]
				budget = addNamedPad(result, load.unitID, load.cargo[j], point[1], point[3], reserved, budget)
			end
		end
	end
	return result
end

local function giveLine(nodes, options)
	local p = linePlan(nodes, options.shift, options.ctrl == true)
	lineNodes = nil
	if not p then
		return false
	end
	if press then
		press.formation = true
	end
	issuePlan(p, options.coded)
	return true
end

-- a circle that fits the cargo side by side
local function hereRadius(cargo)
	local widest = 0
	for i = 1, #cargo do
		local defID = spGetUnitDefID(cargo[i])
		widest = mathMax(widest, defID and passengerHalf(defID) or 0)
	end
	return 2 * widest * mathSqrt(#cargo) / SPREAD_PACKING
end

-- hotkey: every selected transport sets its mobile cargo down where it is
local function unloadAllHere()
	if Spring.GetSpectatingState() then
		return false
	end
	local shift = TransportUI.shiftHeld()
	local candidates = unloadCandidates(selectedTransports(), shift)
	table.sort(candidates, function(a, b)
		local rankA, rankB = cargoPriority(a), cargoPriority(b)
		if rankA ~= rankB then
			return rankA < rankB
		end
		return a.unitID < b.unitID
	end)
	refreshQueuedPads()
	local replacing = {}
	for i = 1, #candidates do
		replacing[candidates[i].unitID] = true
	end
	local reserved = queuedRects(shift, replacing)
	local given = false
	for i = 1, #candidates do
		local entry = candidates[i]
		local x, _, z = spGetUnitPosition(entry.unitID)
		if x and z then
			local p
			if entry.uncertain or not entry.hasCargo then
				local padDefID = TransportAPI.GetUnloadPadType(entry.unitID, nil, shift, entry.includeBuildings == true)
				if padDefID then
					p = newPlan(x, z, shift)
					addCargoPad(p, entry.unitID, padDefID, x, z, reserved, SEARCH_BUDGET, entry.includeBuildings)
				end
			else
				p = spreadPlan(x, z, hereRadius(entry.cargo), shift, { entry.unitID }, reserved)
			end
			if p then
				issuePlan(p, shift and CMD.OPT_SHIFT or 0)
				given = true
			end
		end
	end
	return given
end

local FACING_NAMES = { south = 0, east = 1, north = 2, west = 3 }

local function handleSpacingAction(_, _, args)
	if Spring.GetSpectatingState() or not unloadMode() then
		return
	end
	local shift = TransportUI.shiftHeld()
	if not placingBuildings(shift) then
		return
	end
	local arg = args and args[1]
	local direction = arg == "inc" and 1 or (arg == "dec" and -1 or nil)
	if not direction then
		return
	end
	local defID = firstBuildingDefID(shift)
	if not defID then
		return
	end
	spacingValue = mathMax(0, buildingSpacing(defID) + direction)
	if spacingSource then
		spacingSource.Set(defID, spacingValue)
	else
		spSetBuildSpacing(spacingValue)
	end
	plan = nil
	return true
end

-- the build rotate keys (any binding of the buildfacing action) turn buildings being placed from a transport
local function handleFacingAction(_, _, args)
	if not (plan and plan.place ~= nil and unloadMode()) then
		return
	end
	local arg = args and args[1]
	local facing = spGetBuildFacing() or 0
	local newFacing = FACING_NAMES[arg] ---@type number?
	if arg == "inc" then
		newFacing = (facing + 1) % 4
	elseif arg == "dec" then
		newFacing = (facing - 1) % 4
	end
	if newFacing then
		Spring.SetBuildFacing(newFacing --[[@as FacingInteger]])
		Spring.PlaySoundFile("LuaUI/Sounds/buildbar_hover.wav", 0.75, nil, nil, nil, nil, nil, nil, "ui")
		return true
	end
end

function widget:Initialize()
	TransportAPI = WG.TransportAPI
	if not TransportAPI then
		widgetHandler:RemoveWidget(self)
		return
	end
	trackedTeam, wasSpectating = spGetMyTeamID(), Spring.GetSpectatingState()
	self:ViewResize(Spring.GetViewGeometry())
	widgetHandler.actionHandler:AddAction(self, "buildfacing", handleFacingAction, nil, "p")
	widgetHandler.actionHandler:AddAction(self, "buildspacing", handleSpacingAction, nil, "p")
	widgetHandler.actionHandler:AddAction(self, "transport_unload_all_here", unloadAllHere, nil, "p")
	widgetHandler.actionHandler:AddAction(self, "transport_unload_cycle", cycleUnload, nil, "p")
	widgetHandler.actionHandler:AddAction(self, "unloadunits", unloadKey, nil, "p")
	WG.UnloadSnap = {
		DropUnit = dropUnit,
		DropHere = dropHere,
		UnloadAllHere = unloadAllHere,
		---@return integer? points an unload line gets, nil when custom formations hands out its own
		LineSlots = function()
			local loads, points = lineCargo()
			return loads and points or nil
		end,
		GiveLine = giveLine,
		-- the line while it is being drawn, for the ghosts
		PreviewLine = function(nodes)
			lineNodes, lineDirty = nodes, true
		end,
		GetDrop = function()
			if drop then
				return drop[1], drop[2]
			end
		end,
		---@return UnloadPad[]? the drops shown right now
		GetPads = function()
			return plan and plan.pads
		end,
		-- test hook: the drops an unload at x, z would get
		PreviewAt = function(x, z, shift, radius)
			local p = makePlan(x, z, shift)
			if radius and radius > planReach(p, x, z) then
				p = spreadPlan(x, z, radius, shift, selectedTransports()) or p
			end
			return p and p.pads
		end,
	}
end

function widget:ViewResize(vsx, vsy)
	cursorList.width, cursorList.height = vsx, vsy
	cursorList.iconSize = 32 * (vsy / 1080) * Spring.GetConfigFloat("ui_scale", 1)
end

function widget:Shutdown()
	trimGhosts(0)
	WG.UnloadSnap = nil
	widgetHandler.actionHandler:RemoveAction(self, "buildfacing", "p")
	widgetHandler.actionHandler:RemoveAction(self, "buildspacing", "p")
	widgetHandler.actionHandler:RemoveAction(self, "transport_unload_all_here", "p")
	widgetHandler.actionHandler:RemoveAction(self, "transport_unload_cycle", "p")
	widgetHandler.actionHandler:RemoveAction(self, "unloadunits", "p")
end

function widget:SelectionChanged()
	plan = nil
	spacingDefID = nil
	drop = nil
	rearmCommand, lastArmedCommand = nil, nil
	issuedSinceUpdate = false
	disarmWhenEmpty = false
	buildDrag = nil
	kindsCache = {}
end

function widget:CommandsChanged()
	local _, current = cargoKinds(false)
	local _, queued = cargoKinds(true)
	if current + queued == 0 then
		return
	end
	local commands = widgetHandler.customCommands
	commands[#commands + 1] = {
		id = CMD_UNLOAD_BUILDING,
		type = CMDTYPE.ICON_MAP,
		name = BAR.I18N("commands.transport_unload_buildings"),
		tooltip = BAR.I18N("commands.transport_unload_buildings_tooltip"),
		cursor = "Unload units",
		action = "transport_unload_buildings",
	}
end

-- custom formations swallows a short unload click when several transports are selected: give it here
local function releaseSwallowedClick(rmb)
	if not press then
		return
	end
	local owner = widgetHandler.mouseOwner
	if owner and not (owner.whInfo and owner.whInfo.name == "CustomFormations2") then
		press.otherOwner = true
	end
	if not rmb then
		if plan and not (press.notified or press.formation or press.otherOwner) then
			issuePlan(plan, plan.shift and { "shift" } or {})
		end
		press = nil
	end
end

local function clearPreview()
	plan = nil
	syncGhosts()
end

function widget:Update()
	if WG.TransportAPI and WG.TransportAPI ~= TransportAPI then
		TransportAPI = WG.TransportAPI
		kindsCache = {}
		plan = nil
	end
	local mx, my, lmb, _, rmb = Spring.GetMouseState()
	if spacingMouseCapture then
		spacingMouseCapture = false
		if not buildDrag and widgetHandler.mouseOwner == self then
			widgetHandler.mouseOwner = nil
		end
	end
	lineReserve = nil -- custom formations gives a whole line inside one mouse release
	if not lmb then
		areaDrag = nil
	end
	if not rmb then
		lineNodes = nil
	end
	releaseSwallowedClick(rmb)

	local retry = rearmCommand
	rearmCommand = nil
	issuedSinceUpdate = false
	local _, activeCommand = Spring.GetActiveCommand()
	if retry and not Spring.GetSpectatingState() and (not activeCommand or activeCommand == 0) then
		local index = Spring.GetCmdDescIndex(retry)
		if index then
			spSetActiveCommand(index)
		end
	end
	local mode = not Spring.GetSpectatingState() and unloadMode() or nil
	-- A side-button release can clear the engine's mouse owner while the left button is still held.
	if spacingReleasedDuringDrag and (not buildDrag or mode ~= "active" or not lmb) then
		if widgetHandler.mouseOwner == self then
			widgetHandler.mouseOwner = nil
		end
		if buildDrag and mode == "active" and not lmb then
			self:MouseRelease(mx, my, 1)
		end
		spacingReleasedDuringDrag = false
	end
	if buildDrag and (mode ~= "active" or not lmb) then
		buildDrag, plan = nil, nil
	end
	-- a single drop is one click; a shift click would leave the unload armed for the whole cargo
	if dropPlaced then
		dropPlaced = false
		if mode == "active" then
			spSetActiveCommand(0)
			mode = nil
		end
	end
	if drop and (mode ~= "active" or not isCarrying(drop[1], drop[2])) then
		drop = nil
		plan = nil
	end
	local shift = mode ~= nil and TransportUI.shiftHeld()
	if not mode or not placingBuildings(shift) then
		spacingDefID = nil
	end
	if mode ~= "active" or not shift then
		disarmWhenEmpty = false
	end
	if mode == "active" and not drop and not buildDrag and shift then
		local units, buildings, known = cargoKinds(true)
		local _, active = Spring.GetActiveCommand()
		if disarmWhenEmpty and known and units == 0 and buildings == 0 then
			disarmWhenEmpty = false
			plan = nil
			spSetActiveCommand(0)
			mode = nil
		elseif active == CMD_UNLOAD_BUILDING and buildings == 0 and units > 0 then
			armUnload()
			plan = nil
		elseif active ~= CMD_UNLOAD_BUILDING and units == 0 and buildings > 0 then
			armBuildingUnload()
			plan = nil
		end
	end
	local _, active = Spring.GetActiveCommand()
	lastArmedCommand = not Spring.GetSpectatingState() and UNLOAD_MODE_COMMANDS[active or 0] and active or nil
	local buildingsAboard = select(2, cargoKinds(false)) + select(2, cargoKinds(true)) > 0
	if buildingsAboard ~= lastBuildingsAboard then
		lastBuildingsAboard = buildingsAboard
		Spring.ForceLayoutUpdate()
	end
	-- by draw frame: the preview keeps up while paused
	local drawFrame = Spring.GetDrawFrame()
	local sinceQueueScan = drawFrame - lastQueueScan
	if sinceQueueScan < 0 or sinceQueueScan >= REPLAN_FRAMES then
		lastQueueScan = drawFrame
		refreshQueuedPads()
	end
	if not mode then
		plan = nil
		syncGhosts()
		return
	end

	if lineNodes then
		if lineDirty then
			lineDirty = false
			plan = linePlan(lineNodes, TransportUI.shiftHeld())
		end
		syncGhosts()
		return
	end

	local cx, _, cz = TransportUI.cursorGround(mx, my)
	if not cx or not cz or (press and press.formation) then
		clearPreview()
		return
	end
	local shapeKind, shapeLock = buildShapeMode(shift)
	local squareX, squareZ = mathFloor(cx / BUILD_SQUARE), mathFloor(cz / BUILD_SQUARE)
	local radius = areaDrag and mathSqrt((cx - areaDrag.cx) ^ 2 + (cz - areaDrag.cz) ^ 2) or 0
	local area = areaDrag ~= nil and areaDrag.reach ~= nil and radius > areaDrag.reach
	local cursorMoved = not plan
		or plan.squareX ~= squareX
		or plan.squareZ ~= squareZ
		or plan.shift ~= shift
		or (plan.place == nil and plan.ctrl ~= fallbackPadsAllowed())
		or plan.area ~= area
		or (plan.place ~= nil) ~= placingBuildings(shift)
		or (plan.facing and plan.facing ~= spGetBuildFacing())
		or (plan.place ~= nil and (plan.shapeKind ~= shapeKind or plan.shapeLock ~= shapeLock))
	local stale = plan ~= nil and spGetGameFrame() - plan.frame >= REPLAN_FRAMES
	if cursorMoved or stale then
		local refreshed = plan and not cursorMoved and not areaDrag and refreshPlan(plan, cx, cz, shift)
		if refreshed then
			plan = refreshed
		elseif areaDrag then
			-- a circle no wider than what a click covers is the click; a wider one is shown as it will be filled
			local click = makePlan(areaDrag.cx, areaDrag.cz, shift)
			areaDrag.reach = planReach(click, areaDrag.cx, areaDrag.cz)
			area = radius > areaDrag.reach
			plan = click
			if area then
				plan = spreadPlan(areaDrag.cx, areaDrag.cz, radius, shift, selectedTransports()) or click
			end
		else
			plan = makePlan(cx, cz, shift)
		end
		if plan then
			plan.squareX, plan.squareZ, plan.area = squareX, squareZ, area
		end
	end
	syncGhosts()
end

---@param mx integer
---@param my integer
function widget:MousePress(mx, my, button)
	if button == 3 then
		rearmCommand, lastArmedCommand = nil, nil
	elseif button == 1 then
		local _, active = Spring.GetActiveCommand()
		lastArmedCommand = UNLOAD_MODE_COMMANDS[active or 0] and active or nil
		issuedSinceUpdate = false
	end
	if button == 4 or button == 5 then
		local _, ctrl, meta, shift = Spring.GetModKeyState()
		if shift and not ctrl and not meta and handleSpacingAction(nil, nil, { button == 4 and "inc" or "dec" }) then
			spacingMouseCapture = not buildDrag
			return true
		end
		return false
	end
	if buildDrag then
		if button == 3 then
			buildDrag, drop, plan = nil, nil, nil
			spSetActiveCommand(0)
		end
		return true
	end
	if
		button == 1
		and unloadMode() == "active"
		and not Spring.GetSpectatingState()
		and not widgetHandler:IsAbove(mx, my)
		and not Spring.IsAboveMiniMap(mx, my)
		and placingBuildings(TransportUI.shiftHeld())
	then
		local x, _, z = TransportUI.cursorGround(mx, my)
		if x and z then
			spacingMouseCapture = false
			spacingReleasedDuringDrag = false
			buildDrag, areaDrag, plan = { x = x, z = z }, nil, nil
			return true
		end
	end
	if
		button == 3
		and unloadMode() == "default"
		and not widgetHandler:IsAbove(mx, my)
		and not Spring.IsAboveMiniMap(mx, my)
	then
		press = {}
	end
	if
		button == 1
		and not drop
		and unloadMode() == "active"
		and not placingBuildings(TransportUI.shiftHeld())
		and not widgetHandler:IsAbove(mx, my)
	then
		local x, _, z = TransportUI.cursorGround(mx, my)
		areaDrag = x and z and { cx = x, cz = z } or nil
	end
	if spacingMouseCapture and widgetHandler.mouseOwner == self then
		widgetHandler.mouseOwner = nil
	end
	spacingMouseCapture = false
	return false -- custom formations still gets the drag for line unloads
end

function widget:KeyPress(key)
	if key == KEY_ESCAPE then
		rearmCommand, lastArmedCommand = nil, nil
	end
	return false
end

function widget:MouseRelease(mx, my, button)
	if buildDrag and (button == 4 or button == 5) then
		spacingReleasedDuringDrag = true
	end
	if not buildDrag or button ~= 1 then
		return false
	end
	spacingReleasedDuringDrag = false
	if unloadMode() ~= "active" or Spring.GetSpectatingState() then
		buildDrag, plan = nil, nil
		return true
	end
	local cx, _, cz = TransportUI.cursorGround(mx, my)
	local shift = TransportUI.shiftHeld()
	local p = cx and cz and makePlan(cx, cz, shift)
	buildDrag, plan = nil, nil
	if p and p.place then
		issuePlan(p, shift and CMD.OPT_SHIFT or 0)
		if not shift then
			spSetActiveCommand(0)
		end
	end
	return true
end

-- a drawn line: custom formations hands out one unload per transport; each gets the free pad nearest its point,
-- clear of the pads given to the others on the same line
function widget:UnitCommandNotify(unitID, cmdID, params, options)
	if not UNLOAD_COMMANDS[cmdID] or not params or not params[3] or (NAMED_UNLOAD_COMMANDS[cmdID] and params[4]) then
		return false
	end
	if press then
		press.formation = true
	end
	if not TransportAPI.IsTractorTransport(unitID) then
		return false
	end
	local shift = options.shift
	local cargo, uncertain = cargoOf(unitID, shift)
	if cargo and #cargo == 0 and not uncertain and not options.ctrl then
		requestRearm()
		return true
	end
	local includeBuildings = uncertain or cargo == nil
	lineReserve = lineReserve or queuedRects(shift, { [unitID] = true })
	-- no pad type or no free spot found here: hand the raw point to the gadget, which snaps it with the custom command
	local function rawPoint()
		spGiveOrderToUnit(
			unitID,
			CMD_UNLOAD_ALL,
			unloadAllParams(params[1], params[2], params[3], includeBuildings),
			options.coded
		)
		markQueuedUnload(shift)
		return true
	end
	local padDefID = TransportAPI.GetUnloadPadType(unitID, nil, shift, includeBuildings)
	if not padDefID then
		return rawPoint()
	end
	local x, y, z = findUnloadSpot(unitID, padDefID, params[1], params[3], lineReserve, LINE_BUDGET)
	if not (x and y and z) then
		return rawPoint()
	end
	local pad = { padDefID = padDefID, x = x, y = y, z = z, includeBuildings = includeBuildings }
	lineReserve[#lineReserve + 1] = padRect(pad)
	spGiveOrderToUnit(unitID, CMD_UNLOAD_ALL, unloadAllParams(x, y, z, includeBuildings), options.coded)
	markQueuedUnload(shift)
	rememberIssued(pad, unitID, not shift)
	return true
end

-- other transports in the selection still get the engine's plain order
local function passToOtherTransports(cmdID, params, options)
	if drop or cmdID == CMD_UNLOAD_BUILDING then
		return false
	end
	local issued = false
	local selected = spGetSelectedUnits()
	for i = 1, #selected do
		local unitID = selected[i]
		local carried = spGetUnitIsTransporting(unitID)
		if carried and #carried > 0 and not TransportAPI.IsTractorTransport(unitID) then
			spGiveOrderToUnit(unitID, ENGINE_UNLOAD[cmdID], params, options.coded)
			issued = true
		end
	end
	if issued then
		issuedSinceUpdate, rearmCommand = true, nil
	end
	return issued
end

function widget:CommandNotify(cmdID, params, options)
	if not UNLOAD_MODE_COMMANDS[cmdID] then
		rearmCommand, lastArmedCommand = nil, nil
	end
	if cmdID == CMD_UNLOAD_BUILDING then
		if params[3] then
			forceBuildings = true
			local p = makePlan(params[1], params[3], options.shift)
			forceBuildings = false
			if not (p and issuePlan(p, options.coded)) then
				requestRearm()
			end
		end
		return true
	end
	if not UNLOAD_COMMANDS[cmdID] or (NAMED_UNLOAD_COMMANDS[cmdID] and params[4]) or not params[3] then
		return false -- not a drop at a point (an unload of one named passenger is gui_info's)
	end
	local radius = AREA_UNLOAD_COMMANDS[cmdID] and not drop and not placingBuildings(options.shift) and params[4] or 0
	if radius > 0 then
		local click = makePlan(params[1], params[3], options.shift, nil, options.ctrl == true)
		if radius > planReach(click, params[1], params[3]) then
			local spread =
				spreadPlan(params[1], params[3], radius, options.shift, selectedTransports(), nil, options.ctrl == true)
			if spread then
				if press then
					press.notified = true
				end
				issuePlan(spread, options.coded)
				passToOtherTransports(cmdID, params, options)
				return true
			end
		end
	end
	local p = plan
	if
		not p
		or p.area
		or (p.place ~= nil) ~= placingBuildings(options.shift)
		or p.shift ~= options.shift
		or (p.place == nil and p.ctrl ~= (options.ctrl == true))
		or p.squareX ~= mathFloor(params[1] / BUILD_SQUARE)
		or p.squareZ ~= mathFloor(params[3] / BUILD_SQUARE)
	then
		p = makePlan(params[1], params[3], options.shift, nil, options.ctrl == true)
	end
	if not p or (#p.pads == 0 and #p.failed == 0) then
		if p and not drop then
			if not passToOtherTransports(cmdID, params, options) then
				requestRearm()
			end
			return true
		end
		return false
	end
	if press then
		press.notified = true
	end
	if p.place == false then
		requestRearm()
		return true
	end
	issuePlan(p, options.coded)
	passToOtherTransports(cmdID, params, options)
	return true
end

local function groundY(x, z)
	return mathMax(spGetGroundHeight(x, z), 0) + 2
end

local function insetHalf(x, z, hx, hz, width)
	local screenX, screenY = spWorldToScreenCoords(x, groundY(x, z), z)
	local axisXX, axisXY = spWorldToScreenCoords(x + INSET_PROBE, groundY(x + INSET_PROBE, z), z)
	local axisZX, axisZY = spWorldToScreenCoords(x, groundY(x, z + INSET_PROBE), z + INSET_PROBE)
	axisXX, axisXY = axisXX - screenX, axisXY - screenY
	axisZX, axisZY = axisZX - screenX, axisZY - screenY
	local area = mathAbs(axisXX * axisZY - axisXY * axisZX)
	if area == 0 then
		return hx * 0.75, hz * 0.75
	end
	-- Perpendicular screen distances include the dark stroke and leave a pixel between adjacent outlines.
	local inset = (width + 3) * 0.5 * INSET_PROBE / area
	return hx - mathMin(hx * 0.25, inset * mathSqrt(axisZX * axisZX + axisZY * axisZY)),
		hz - mathMin(hz * 0.25, inset * mathSqrt(axisXX * axisXX + axisXY * axisXY))
end

-- corner brackets of a drop zone, following the ground
local function bracketVertices(x, z, hx, hz)
	local lx, lz = hx * 0.4, hz * 0.4
	for sx = -1, 1, 2 do
		for sz = -1, 1, 2 do
			local cx, cz = x + sx * hx, z + sz * hz
			local cy = groundY(cx, cz)
			gl.Vertex(cx - sx * lx, groundY(cx - sx * lx, cz), cz)
			gl.Vertex(cx, cy, cz)
			gl.Vertex(cx, cy, cz)
			gl.Vertex(cx, groundY(cx, cz - sz * lz), cz - sz * lz)
		end
	end
end

local function dashVertices(x1, y1, z1, x2, y2, z2)
	local dx, dy, dz = x2 - x1, y2 - y1, z2 - z1
	local len = mathSqrt(dx * dx + dy * dy + dz * dz)
	if len < 1 then
		return
	end
	for d = 0, len, DASH_PERIOD do
		local t1, t2 = d / len, mathMin(d + DASH, len) / len
		gl.Vertex(x1 + dx * t1, y1 + dy * t1, z1 + dz * t1)
		gl.Vertex(x1 + dx * t2, y1 + dy * t2, z1 + dz * t2)
	end
end

local function groundLineVertices(ax, az, bx, bz)
	local steps = mathMax(1, mathFloor(mathMax(mathAbs(bx - ax), mathAbs(bz - az)) / 8))
	for step = 0, steps - 1 do
		local t1, t2 = step / steps, (step + 1) / steps
		local x1, z1 = ax + (bx - ax) * t1, az + (bz - az) * t1
		local x2, z2 = ax + (bx - ax) * t2, az + (bz - az) * t2
		gl.Vertex(x1, groundY(x1, z1), z1)
		gl.Vertex(x2, groundY(x2, z2), z2)
	end
end

local function footprintVertices(x, z, hx, hz)
	groundLineVertices(x - hx, z - hz, x + hx, z - hz)
	groundLineVertices(x + hx, z - hz, x + hx, z + hz)
	groundLineVertices(x + hx, z + hz, x - hx, z + hz)
	groundLineVertices(x - hx, z + hz, x - hx, z - hz)
end

-- over a soft dark line that keeps it readable on light ground
local function drawLinesColored(fn, width, r, g, b, a, ...)
	gl.LineWidth(width + 2)
	gl.Color(0, 0, 0, a * 0.3)
	gl.BeginEnd(GL.LINES, fn, ...)
	gl.LineWidth(width)
	gl.Color(r, g, b, a)
	gl.BeginEnd(GL.LINES, fn, ...)
end

-- amber like the unload command's queue lines
local function drawLines(fn, width, alpha, ...)
	drawLinesColored(fn, width, UNLOAD_R, UNLOAD_G, UNLOAD_B, alpha, ...)
end

---@param pad QueuedPad
local function drawBrackets(pad, width, alpha)
	local hx, hz = footprintHalf(pad.padDefID, pad.facing)
	hx, hz = insetHalf(pad.x, pad.z, pad.hx or hx, pad.hz or hz, width)
	if pad.uncertain then
		drawLinesColored(bracketVertices, width, 1, 0.45, 0.05, alpha, pad.x, pad.z, hx, hz)
	elseif pad.fallback then
		drawLinesColored(bracketVertices, width, 1, 0.15, 0, alpha, pad.x, pad.z, hx, hz)
	else
		drawLines(bracketVertices, width, alpha, pad.x, pad.z, hx, hz)
	end
end

-- a building placed like a build order: green where it can go, red where it cannot (blueprint colours)
local function drawFootprint(defID, x, z, placeable, facing)
	local hx, hz = footprintHalf(defID, facing)
	local r, g = placeable and 0 or 1, placeable and 1 or 0
	gl.Color(r, g, 0, 0.12)
	gl.BeginEnd(GL.QUADS, function()
		gl.Vertex(x - hx, groundY(x - hx, z - hz), z - hz)
		gl.Vertex(x + hx, groundY(x + hx, z - hz), z - hz)
		gl.Vertex(x + hx, groundY(x + hx, z + hz), z + hz)
		gl.Vertex(x - hx, groundY(x - hx, z + hz), z + hz)
	end)
	drawLinesColored(footprintVertices, 2, r, g, 0, 0.9, x, z, hx, hz)
end

---@param p UnloadPlan
local function drawPlan(p)
	local cursorY = groundY(p.cx, p.cz)
	local lined = {} ---@type table<integer, true> transports with a line to their first drop
	for i = 1, #p.pads do
		local pad = p.pads[i]
		local tx, ty, tz = spGetUnitPosition(pad.transportID)
		if p.place ~= nil then
			drawFootprint(pad.padDefID, pad.x, pad.z, pad.fits, p.facing)
			if tx and i == 1 then
				drawLines(dashVertices, 1.5, 0.4, tx, ty, tz, p.cx, cursorY, p.cz)
			end
		else
			drawBrackets(pad, 2, 0.85)
			if tx and not lined[pad.transportID] then
				lined[pad.transportID] = true
				drawLines(dashVertices, 1.5, 0.4, tx, ty, tz, pad.x, groundY(pad.x, pad.z), pad.z)
			end
		end
	end

	-- the nearest drop had to move off the cursor: show where to
	local first = p.pads[1]
	if first and p.place == nil and not p.spread then
		local moved = mathAbs(first.x - p.cx) > defHalfX[first.padDefID]
			or mathAbs(first.z - p.cz) > defHalfZ[first.padDefID]
		if moved then
			drawLines(dashVertices, 1.5, 0.6, p.cx, cursorY, p.cz, first.x, groundY(first.x, first.z), first.z)
		end
	end

	for i = 1, #p.failed do
		local x, z = p.failed[i].x or p.cx, p.failed[i].z or p.cz
		drawLinesColored(TransportUI.crossVertices, 2.5, 1, 0.25, 0.2, 0.9, x, groundY(x, z), z, CROSS_SIZE)
	end
end

function widget:DrawWorld()
	if (not plan and #queuedPads == 0) or Spring.IsGUIHidden() then
		return
	end
	gl.DepthTest(false)
	for i = 1, #queuedPads do
		local pad = queuedPads[i]
		if pad.building then
			drawFootprint(pad.padDefID, pad.x, pad.z, true, pad.facing)
		else
			drawBrackets(pad, 1.5, 0.3)
		end
	end
	if plan then
		drawPlan(plan)
	end
	gl.LineWidth(1)
	gl.Color(1, 1, 1, 1)
	gl.DepthTest(true)
end

function widget:DrawScreen()
	local p = plan
	if not p then
		return
	end
	local counts = p.buildingCounts
	if
		not counts
		or #counts == 0
		or Spring.IsGUIHidden()
		or not unloadMode()
		or not placingBuildings(TransportUI.shiftHeld())
		or not WG.fonts
	then
		return
	end
	local mx, my = Spring.GetMouseState()
	if widgetHandler:IsAbove(mx, my) or Spring.IsAboveMiniMap(mx, my) then
		return
	end
	local font = WG.fonts.getFont(2)
	if not font then
		return
	end
	local size = cursorList.iconSize
	if not p.buildingTextWidth then
		local textWidth = 0
		for i = 1, #counts do
			textWidth = mathMax(textWidth, font:GetTextWidth(counts[i].text))
		end
		p.buildingTextWidth = textWidth
	end
	local padding = size * 0.15
	local cellWidth, cellHeight = size + size * 0.45 * p.buildingTextWidth + 2 * padding, size * 1.15
	local columns = mathMin(#counts, mathMax(1, mathFloor((cursorList.width - 2 * padding) / cellWidth)))
	local rows = math.ceil(#counts / columns)
	local width, height = columns * cellWidth + 2 * padding, rows * cellHeight + padding
	local x = mathMax(0, mathMin(mx + size, cursorList.width - width))
	local y = mathMax(0, mathMin(my - size - height, cursorList.height - height))
	gl.Color(0, 0, 0, 0.65)
	gl.Rect(x, y, x + width, y + height)
	gl.Color(1, 1, 1, 1)
	for i = 1, #counts do
		local ix = x + padding + ((i - 1) % columns) * cellWidth
		local iy = y + height - padding - size - mathFloor((i - 1) / columns) * cellHeight
		gl.Texture(counts[i].texture)
		gl.TexRect(ix, iy, ix + size, iy + size, 0, 1, 1, 0)
	end
	gl.Texture(false)
	font:Begin()
	font:SetTextColor(1, 1, 1, 1)
	font:SetOutlineColor(0, 0, 0, 1)
	for i = 1, #counts do
		local ix = x + padding + ((i - 1) % columns) * cellWidth
		local iy = y + height - padding - size - mathFloor((i - 1) / columns) * cellHeight
		font:Print(counts[i].text, ix + size + padding, iy + size * 0.3, size * 0.45, "o")
	end
	font:End()
end
