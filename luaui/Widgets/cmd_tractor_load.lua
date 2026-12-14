local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Tractor Beam Load",
		desc = "Right click offers loads for compatible cargo; Ctrl overrides known capacity limits",
		author = "PtaQ",
		version = "v1.0",
		date = "November 2026",
		license = "GNU GPL, v2 or later",
		layer = -2, -- the single unit load goes to one transport before other widgets see it
		enabled = true,
	}
end

if not Spring.GetModOptions().beta_tractorbeam then
	return false
end

local TransportUI = VFS.Include("luaui/Include/transport_ui.lua")

local CMD_LOAD_UNITS = CMD.LOAD_UNITS
local CMD_LOAD_UNIT = GameCMD.TRANSPORT_LOAD_UNIT
local LOAD_COMMANDS = { [CMD_LOAD_UNITS] = true }

local PREVIEW_RADIUS = 1200 -- units around the cursor that get a fit ring
local CLAIM_SCAN_RADIUS = 3000 -- claimed units are looked for this far around each transport
local RING_MARGIN = 8 -- ring just outside the footprint
local REFRESH_FRAMES = 4
local MIN_AREA_RADIUS = 40 -- below this a drag is a click
local LABEL_SIZE = 15
local MOBILITY_DIST = Game.mapSizeX * Game.mapSizeZ -- the gadget's priority offsets
local ALLIED_DIST = 2 * MOBILITY_DIST
local ENEMY_DIST = 2 * ALLIED_DIST

local FITS_COLOR = "\255\220\255\220"
local FULL_COLOR = "\255\255\140\120"
local UNCERTAIN_COLOR = "\255\255\180\80"

local spGetUnitRulesParam = Spring.GetUnitRulesParam
local spGetUnitDefID = Spring.GetUnitDefID
local spGetUnitTeam = Spring.GetUnitTeam
local spGetUnitPosition = Spring.GetUnitPosition
local spGetUnitsInCylinder = Spring.GetUnitsInCylinder
local spGetUnitCommands = Spring.GetUnitCommands
local spGetMouseState = Spring.GetMouseState
local spTraceScreenRay = Spring.TraceScreenRay
local spGetMyTeamID = Spring.GetMyTeamID

local TransportAPI ---@type table

local cantBeTransported, isMobile, footprint = {}, {}, {} ---@type table<integer, boolean>, table<integer, boolean>, table<integer, number>
local noEnemyLoad = {} ---@type table<integer, boolean> never lifted by an enemy transport
for unitDefID, ud in pairs(UnitDefs) do
	cantBeTransported[unitDefID] = ud.cantBeTransported
	noEnemyLoad[unitDefID] = ud.customParams.iscommander ~= nil or ud.transportByEnemy == false
	isMobile[unitDefID] = ud.speed > 0
	footprint[unitDefID] = math.max(ud.xsize, ud.zsize) * Game.squareSize * 0.5
end

local EMPTY = {}

---@class LoadPick
---@field transportID integer
---@field passengerID integer
---@field claimed boolean? the transport has claimed it, not only queued it
---@field uncertain boolean?

local transports = {} ---@type integer[] selected tractor beam transports
local selected = {} ---@type table<number, true> the whole selection
local onlyTransports = false
local projectedSeatDeltas = {} ---@type table<integer, number|false> projected seat delta, or false when uncertain

local rings = {} ---@type { x: number, y: number, z: number, radius: number, fits: boolean, uncertain: boolean }[]
local picks = {} ---@type LoadPick[] predicted for the area being dragged
local claims = {} ---@type LoadPick[] of the selected transports
local seatsUsed, seatsTotal = 0, 0 ---@type number?, number
local seatsHovered ---@type number?
local areaStart ---@type { [1]: number, [2]: number, [3]: number }? a load drag
local lastRefresh = -math.huge
local labelSize = LABEL_SIZE ---@type number

local function refreshSelection()
	selected = {}
	local units = Spring.GetSelectedUnits()
	for i = 1, #units do
		selected[units[i]] = true
	end
	transports = TransportUI.tractorTransports(TransportAPI, units)
	onlyTransports = #transports > 0 and #transports == #units
	lastRefresh = -math.huge
end

-- the selection list lags a death by a frame or so
local function dropDeadTransports()
	for i = #transports, 1, -1 do
		if not Spring.ValidUnitID(transports[i]) then
			table.remove(transports, i)
		end
	end
end

local function getProjectedSeatDeltas()
	local seatDeltas = {}
	for i = 1, #transports do
		local transportID = transports[i]
		local cargo, projectedSeats = TransportAPI.GetExpectedCargo(transportID)
		if cargo then
			seatDeltas[transportID] = projectedSeats
					and projectedSeats - (spGetUnitRulesParam(transportID, "transporterUsedSeats") or 0)
				or false
		end
	end
	return seatDeltas
end

-- a plain order replaces the queue, so only a shift order counts what is already pending
local function seatDeltasForOrder(shift)
	return shift and projectedSeatDeltas or EMPTY
end

---@return boolean compatible
---@return boolean capacityExceeded
---@return boolean knownFit
local function loadEligibility(unitID, owed)
	local size = TransportAPI.GetPassengerSize(unitID)
	local slotKey = "transporterHasSlotOfSize" .. size
	local compatible, capacityExceeded, knownFit = false, true, false
	for i = 1, #transports do
		local transportID = transports[i]
		if spGetUnitRulesParam(transportID, slotKey) == true then
			compatible = true
			local amount = owed == EMPTY and 0 or owed[transportID]
			local used = spGetUnitRulesParam(transportID, "transporterUsedSeats")
			local capacity = spGetUnitRulesParam(transportID, "transporterSeats")
			if amount == nil or amount == false or type(used) ~= "number" or type(capacity) ~= "number" then
				capacityExceeded = false
			elseif used + amount + size <= capacity then
				capacityExceeded = false
				knownFit = true
			end
		end
	end
	return compatible, compatible and capacityExceeded, knownFit
end

-- an enemy an area load picks: the gadget's rule for the live enemy loading mode
local function enemyLoadable(unitID, unitDefID)
	local mode = Spring.GetGameRulesParam("tractorbeam_enemyLoadMode") or 1
	if mode <= 1 or noEnemyLoad[unitDefID] then
		return false
	end
	return mode > 2 or Spring.GetUnitIsStunned(unitID) == true
end

-- a unit the gadget would lift (seats aside): ours or allied standing free, enemies only for an area load
---@param withEnemies boolean?
local function isLoadable(unitID, unitDefID, withEnemies)
	if not unitDefID or cantBeTransported[unitDefID] or selected[unitID] then
		return false
	end
	if Spring.GetUnitTransporter(unitID) or Spring.GetUnitIsBeingBuilt(unitID) then
		return false
	end
	if (spGetUnitRulesParam(unitID, "inLoadAnim") or 0) > 0 or spGetUnitRulesParam(unitID, "inUnloadAnim") == 1 then
		return false
	end
	local teamID = spGetUnitTeam(unitID)
	if teamID == nil then
		return false
	end
	return Spring.AreTeamsAllied(teamID, spGetMyTeamID()) or (withEnemies == true and enemyLoadable(unitID, unitDefID))
end

-- nearest selected transport with a seat that fits the unit
local function bestTransportFor(unitID, seatDeltas)
	local ux, _, uz = spGetUnitPosition(unitID)
	if not ux then
		return nil
	end
	local best, bestDist ---@type integer?, number?
	for i = 1, #transports do
		local transportID = transports[i]
		local tx, _, tz = spGetUnitPosition(transportID)
		local seatDelta = seatDeltas == EMPTY and 0 or seatDeltas[transportID]
		if tx and seatDelta and TransportAPI.CanPassengerFitInTransporter(transportID, unitID, seatDelta) then
			local dist = (tx - ux) * (tx - ux) + (tz - uz) * (tz - uz)
			if not bestDist or dist < bestDist then
				best, bestDist = transportID, dist
			end
		end
	end
	return best
end

-- the gadget's area load: each transport claims the closest units it can seat, mobile and own ones first;
-- transports closer to the area go first (the gadget's order between transports is not fixed)
---@return LoadPick[]
local function predictAreaLoad(cx, cz, radius, shift)
	local candidates = {} ---@type { id: integer, x: number, z: number, size: number, offset: number }[]
	local units = spGetUnitsInCylinder(cx, cz, radius)
	local myTeam = spGetMyTeamID()
	for i = 1, #units do
		local unitID = units[i]
		local unitDefID = spGetUnitDefID(unitID)
		local claimedBy = spGetUnitRulesParam(unitID, "transportClaimedBy") or 0
		-- a plain order frees the claims of the selected transports
		local free = claimedBy == 0 or (not shift and selected[claimedBy])
		local x, _, z = spGetUnitPosition(unitID)
		if unitDefID and x and free and isLoadable(unitID, unitDefID, true) then
			local teamID = spGetUnitTeam(unitID)
			local allegiance = (teamID == myTeam and 0)
				or (teamID and Spring.AreTeamsAllied(teamID, myTeam) and ALLIED_DIST)
				or ENEMY_DIST
			local offset = (isMobile[unitDefID] and 0 or MOBILITY_DIST) + allegiance
			candidates[#candidates + 1] =
				{ id = unitID, x = x, z = z, size = TransportAPI.GetPassengerSize(unitID), offset = offset }
		end
	end
	local order = {} ---@type { id: integer, x: number, z: number, dist: number }[]
	for i = 1, #transports do
		local tx, _, tz = spGetUnitPosition(transports[i])
		if tx then
			order[#order + 1] = { id = transports[i], x = tx, z = tz, dist = (tx - cx) ^ 2 + (tz - cz) ^ 2 }
		end
	end
	table.sort(order, function(a, b)
		return a.dist < b.dist
	end)
	local seatDeltas = seatDeltasForOrder(shift)
	local taken = {}
	local result = {}
	for i = 1, #order do
		local transport = order[i]
		local seatDelta = seatDeltas == EMPTY and 0 or seatDeltas[transport.id]
		while seatDelta ~= nil do
			local best, bestDist
			for j = 1, #candidates do
				local candidate = candidates[j]
				local fits = not taken[candidate.id]
					and TransportUI.canQueuePassenger(TransportAPI, transport.id, candidate.id, seatDelta)
				if fits then
					local dx, dz = candidate.x - transport.x, candidate.z - transport.z
					local dist = dx * dx + dz * dz + candidate.offset
					if not bestDist or dist < bestDist then
						best, bestDist = candidate, dist
					end
				end
			end
			if not best then
				break
			end
			taken[best.id] = true
			if type(seatDelta) == "number" then
				seatDelta = seatDelta + best.size
			end
			result[#result + 1] = { transportID = transport.id, passengerID = best.id, uncertain = seatDelta == false }
		end
	end
	return result
end

-- units a transport has a single unit load queued for
---@return integer[]
local function queuedPassengers(transportID)
	local list = {}
	local queue = spGetUnitCommands(transportID, -1) or EMPTY
	for i = 1, #queue do
		local params = queue[i].params
		if queue[i].id == CMD_LOAD_UNIT and params and params[1] then
			list[#list + 1] = params[1]
		end
	end
	return list
end

---@return LoadPick[]
local function collectClaims()
	local list = {}
	local listed = {}
	local function add(transportID, passengerID, claimed)
		if not listed[passengerID] then
			listed[passengerID] = true
			list[#list + 1] = { transportID = transportID, passengerID = passengerID, claimed = claimed }
		end
	end
	for i = 1, #transports do
		local transportID = transports[i]
		local queued = queuedPassengers(transportID)
		for j = 1, #queued do
			add(transportID, queued[j], spGetUnitRulesParam(queued[j], "transportClaimedBy") == transportID)
		end
	end
	-- area loads claim without a queue entry per unit
	for i = 1, #transports do
		local transportID = transports[i]
		local tx, _, tz = spGetUnitPosition(transportID)
		if tx and (spGetUnitRulesParam(transportID, "transporterClaimedSeats") or 0) > 0 then
			local nearby = spGetUnitsInCylinder(tx, tz, CLAIM_SCAN_RADIUS)
			for j = 1, #nearby do
				if spGetUnitRulesParam(nearby[j], "transportClaimedBy") == transportID then
					add(transportID, nearby[j], true)
				end
			end
		end
	end
	return list
end

-- a selected transport already claims or has queued this unit
local function takenBySelection(unitID)
	if selected[spGetUnitRulesParam(unitID, "transportClaimedBy") or 0] then
		return true
	end
	for i = 1, #transports do
		local queued = queuedPassengers(transports[i])
		for j = 1, #queued do
			if queued[j] == unitID then
				return true
			end
		end
	end
	return false
end

local function loadMode()
	return TransportUI.commandMode(LOAD_COMMANDS)
end

local function resizeLabel(vsy)
	labelSize = LABEL_SIZE * (vsy / 1080) * Spring.GetConfigFloat("ui_scale", 1)
end

function widget:ViewResize(_, vsy)
	resizeLabel(vsy)
end

function widget:Initialize()
	TransportAPI = WG.TransportAPI
	if not TransportAPI then
		widgetHandler:RemoveWidget()
		return
	end
	refreshSelection()
	local _, vsy = Spring.GetViewGeometry()
	resizeLabel(vsy)
	-- test hooks for the smoke harness
	WG.TractorLoad = {
		BestTransportFor = function(unitID)
			return bestTransportFor(unitID, getProjectedSeatDeltas())
		end,
		PredictAreaLoad = function(cx, cz, radius)
			projectedSeatDeltas = getProjectedSeatDeltas()
			return predictAreaLoad(cx, cz, radius, true)
		end,
		GetClaims = collectClaims,
	}
end

function widget:Shutdown()
	WG.TractorLoad = nil
end

function widget:SelectionChanged()
	refreshSelection()
end

function widget:DefaultCommand(targetType, targetID)
	if targetType ~= "unit" or not onlyTransports or not TransportUI.settingOn("rightClickLoad") then
		return
	end
	if not isLoadable(targetID, spGetUnitDefID(targetID)) or spGetUnitTeam(targetID) ~= spGetMyTeamID() then
		return
	end
	if loadEligibility(targetID, EMPTY) then
		return CMD_LOAD_UNITS
	end
end

-- Ctrl leaves the original selection-wide load order untouched.
function widget:CommandNotify(cmdID, params, options)
	if cmdID ~= CMD_LOAD_UNITS or #params ~= 1 or #transports == 0 or options.ctrl then
		return false
	end
	if #transports > 1 and options.shift and takenBySelection(params[1]) then
		return true
	end
	local seatDeltas = options.shift and getProjectedSeatDeltas() or EMPTY
	local transportID = bestTransportFor(params[1], seatDeltas)
	if not transportID and onlyTransports then
		local _, capacityExceeded = loadEligibility(params[1], seatDeltas)
		if capacityExceeded then
			return true
		end
	end
	if #transports < 2 or not transportID then
		return false
	end
	Spring.GiveOrderToUnit(transportID, CMD_LOAD_UNITS, params, options.coded)
	return true
end

function widget:MousePress(mx, my, button)
	if button == 1 and loadMode() == "active" then
		local x, y, z = TransportUI.cursorGround(mx, my)
		areaStart = x and { x, y, z } or nil
	end
	return false
end

local function clearPreview()
	if #rings > 0 then
		rings = {}
	end
	if #picks > 0 then
		picks = {}
	end
end

local function countSeats(seatDeltas)
	seatsUsed, seatsTotal = 0, 0
	for i = 1, #transports do
		local transportID = transports[i]
		local usedSeats = spGetUnitRulesParam(transportID, "transporterUsedSeats")
		seatsTotal = seatsTotal + (spGetUnitRulesParam(transportID, "transporterSeats") or 0)
		local seatDelta = seatDeltas == EMPTY and 0 or seatDeltas[transportID]
		if seatDelta == nil or seatDelta == false or type(usedSeats) ~= "number" then
			seatsUsed = nil
		elseif seatsUsed then
			seatsUsed = seatsUsed + usedSeats + seatDelta
		end
	end
end

local function findRings(cx, cz, seatDeltas, force)
	rings = {}
	local units = spGetUnitsInCylinder(cx, cz, PREVIEW_RADIUS)
	for i = 1, #units do
		local unitID = units[i]
		local unitDefID = spGetUnitDefID(unitID)
		if unitDefID and isLoadable(unitID, unitDefID, true) and not Spring.IsUnitIcon(unitID) then
			local x, y, z = Spring.GetUnitBasePosition(unitID)
			if x and y and z then
				local radius = footprint[unitDefID] + RING_MARGIN
				local compatible, capacityExceeded, knownFit = loadEligibility(unitID, seatDeltas)
				rings[#rings + 1] = {
					x = x,
					y = y,
					z = z,
					radius = radius,
					fits = compatible and (not capacityExceeded or force),
					uncertain = not knownFit,
				}
			end
		end
	end
end

function widget:Update()
	local api = WG.TransportAPI
	if api and api ~= TransportAPI then
		TransportAPI = api
		projectedSeatDeltas, claims, rings, picks = {}, {}, {}, {}
		refreshSelection()
	end
	if #transports == 0 or Spring.GetSpectatingState() then
		clearPreview()
		if #claims > 0 then
			claims = {}
		end
		return
	end
	-- by draw frame: the preview keeps up while paused
	local frame = Spring.GetDrawFrame()
	local sinceRefresh = frame - lastRefresh
	if sinceRefresh >= 0 and sinceRefresh < REFRESH_FRAMES then
		return
	end
	lastRefresh = frame

	dropDeadTransports()
	projectedSeatDeltas = getProjectedSeatDeltas()
	claims = TransportUI.settingOn("claimLines") and collectClaims() or EMPTY

	local mx, my, lmb = spGetMouseState()
	if areaStart and not lmb then
		areaStart = nil
	end
	if not loadMode() then
		clearPreview()
		return
	end

	local shift = TransportUI.shiftHeld()
	local seatDeltas = seatDeltasForOrder(shift)
	countSeats(seatDeltas)

	seatsHovered = nil
	local targetType, targetID = spTraceScreenRay(mx, my)
	if targetType == "unit" and isLoadable(targetID, spGetUnitDefID(targetID), true) then
		local size = TransportAPI.GetPassengerSize(targetID)
		seatsHovered = size > 0 and size or nil
	end

	local cx, _, cz = TransportUI.cursorGround(mx, my)
	rings = {}
	picks = {}
	if not (cx and cz) then
		return
	end
	local alt, ctrl = Spring.GetModKeyState()
	if TransportUI.settingOn("rings") then
		findRings(cx, cz, seatDeltas, ctrl)
	end
	-- with Alt or Ctrl the area filter turns the drag into its own per-unit loads
	if areaStart and not alt and not ctrl then
		local radius = math.sqrt((cx - areaStart[1]) ^ 2 + (cz - areaStart[3]) ^ 2)
		if radius >= MIN_AREA_RADIUS then
			picks = predictAreaLoad(areaStart[1], areaStart[3], radius, shift)
		end
	end
end

local function unitLine(fromID, toID)
	local fx, fy, fz = spGetUnitPosition(fromID)
	local tx, ty, tz = spGetUnitPosition(toID)
	if fx and tx then
		gl.Vertex(fx, fy, fz)
		gl.Vertex(tx, ty, tz)
	end
end

local function pickLines(list, colored)
	for i = 1, #list do
		local pick = list[i]
		if colored then
			gl.Color(0.6, 0.6, 1, pick.claimed and 0.7 or 0.25)
		elseif pick.uncertain then
			gl.Color(1, 0.55, 0.1, 0.6)
		else
			gl.Color(0.35, 1, 0.45, 0.6)
		end
		unitLine(pick.transportID, pick.passengerID)
	end
end

function widget:DrawWorldPreUnit()
	if Spring.IsGUIHidden() or (#rings == 0 and #picks == 0 and #claims == 0) then
		return
	end
	gl.DepthTest(false)

	for i = 1, #rings do
		local ring = rings[i]
		if ring.fits then
			gl.LineWidth(2.5)
			if ring.uncertain then
				gl.Color(1, 0.55, 0.1, 0.75)
			else
				gl.Color(0.35, 1, 0.45, 0.75)
			end
			gl.DrawGroundCircle(ring.x, ring.y, ring.z, ring.radius, 24)
		else
			gl.LineWidth(1.5)
			gl.Color(1, 0.25, 0.2, 0.7)
			gl.DrawGroundCircle(ring.x, ring.y, ring.z, ring.radius, 16)
			gl.BeginEnd(GL.LINES, TransportUI.crossVertices, ring.x, ring.y + 2, ring.z, ring.radius * 0.35)
		end
	end

	-- the area being dragged: who picks whom
	if #picks > 0 then
		gl.LineWidth(2)
		gl.Color(0.35, 1, 0.45, 0.6)
		gl.BeginEnd(GL.LINES, pickLines, picks, false)
	end

	-- given orders: solid once the transport has claimed the unit, faint while it waits in the queue
	if #claims > 0 then
		gl.LineWidth(1.5)
		gl.BeginEnd(GL.LINES, pickLines, claims, true)
	end

	gl.LineWidth(1)
	gl.Color(1, 1, 1, 1)
	gl.DepthTest(true)
end

function widget:DrawScreen()
	if Spring.IsGUIHidden() or seatsTotal == 0 or not loadMode() or not WG.fonts then
		return
	end
	local font = WG.fonts.getFont(2)
	if not font then
		return
	end
	local mx, my = spGetMouseState()
	local after = seatsUsed and seatsHovered and seatsUsed + seatsHovered
	local color = not seatsUsed and UNCERTAIN_COLOR
		or (seatsUsed >= seatsTotal or (after and after > seatsTotal)) and FULL_COLOR
		or FITS_COLOR
	local text = not seatsUsed and "???/" .. seatsTotal
		or seatsUsed .. (after and "->" .. after or "") .. "/" .. seatsTotal
	font:Begin()
	font:SetOutlineColor(0, 0, 0, 1)
	font:Print(color .. text, mx + labelSize * 1.2, my - labelSize * 1.6, labelSize, "o")
	font:End()
end
