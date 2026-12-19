local upget = gadget or widget ---@type Addon
local globalScope = gadget and GG or WG
local desc = gadget and "Helpers for the Transport Handler gadget and tractor beam unit scripts"
	or "Helpers for transportation-related widgets"

function upget:GetInfo()
	return {
		name = "Transport Handler API",
		desc = desc,
		author = "DoodVanDaag",
		date = "2026",
		license = "GNU GPL, v2 or later",
		layer = -1, -- must be < 0: before unit_script and transport handler upgets
		enabled = true,
	}
end

if gadget and not gadgetHandler:IsSyncedCode() then
	return false
end

if not Spring.GetModOptions().beta_tractorbeam then
	return false
end

globalScope.TransportAPI = {}
local TransportAPI = globalScope.TransportAPI

-- SPRING API LOCALS
local spGetUnitRulesParam = Spring.GetUnitRulesParam
local spValidUnitID = Spring.ValidUnitID
local spGetUnitDefID = Spring.GetUnitDefID
local spGetUnitHeight = Spring.GetUnitHeight
local spGetUnitCommands = Spring.GetUnitCommands
local spGetUnitIsTransporting = Spring.GetUnitIsTransporting
local spGetUnitTransporter = Spring.GetUnitTransporter
local spGetGameRulesParam = Spring.GetGameRulesParam
local spGetGroundHeight = Spring.GetGroundHeight
local spEcho = Spring.Echo
local spSetUnitBuildParams = Spring.SetUnitBuildParams
local spSetUnitUseWeapons = Spring.SetUnitUseWeapons

-- CONSTANTS
local SEATS_TO_PAD_SIZE = { -- transporterSeats → unload pad size
	[1] = 4,
	[2] = 6,
	[3] = 6,
	[4] = 6,
	[5] = 8,
	[6] = 8,
	[7] = 8,
	[8] = 10,
	[9] = 10,
	[10] = 10,
	[11] = 10,
	[12] = 10,
	[13] = 12,
	[14] = 10,
	[15] = 12,
	[16] = 10,
}

local CMD_LOAD_UNIT = GameCMD.TRANSPORT_LOAD_UNIT

-- VARIABLES
local cachedUnitSizes = {} -- unitDefID -> size, cached for performance

-- MODULE FUNCTIONS
-- function TransportAPI.HasAmphibCargo(...)              -- Return true if any passenger is amphibious or hover
-- function TransportAPI.GetUnloadTargets(...)            -- Return filtered list of passengers valid to unload at goal position
-- function TransportAPI.GetPassengerSize(...)            -- Return seat cost of a unit: customParams.nseats, else by mass
-- function TransportAPI.GetPassengerSizeForDef(...)      -- Same, for a unit def (build menu, stats)
-- function TransportAPI.IsTractorTransport(...)          -- Return true if the unit is a tractor beam transport
-- function TransportAPI.GetExpectedCargo(...)            -- Return carried units plus the single-unit loads still queued
-- function TransportAPI.GetUnloadPadType(...)            -- Return unload pad defID for a given transporter and optional passenger
-- function TransportAPI.CanPassengerFitInTransporter(...)-- Return true if the passenger can fit in the transporter
-- function TransportAPI.IsTransportFull(...)             -- Return true if the transporter has no remaining seat capacity
-- function TransportAPI.GetPendingSeats(...)             -- Return the change in occupied seats after queued orders
-- function TransportAPI.GetPassengerWeight(...)          -- Return passenger weight (seat cost × oversize multiplier)
-- function TransportAPI.IsPassengerCommander(...)        -- Return true if the passenger is a commander unit
-- function TransportAPI.EnablePassenger(...)             -- Restore build range and weapons after transport
-- function TransportAPI.DisablePassenger(...)            -- Remove build range and weapons during transport
-- function TransportAPI.CalculateTransporterSpeed(...)   -- Return speed multiplier based on cargo weight and mode settings

---@param passengerID UnitID
---@return boolean
local function isAmphibPassenger(passengerID)
	local defID = spGetUnitDefID(passengerID)
	if not defID then
		return false
	end
	local categories = UnitDefs[defID].modCategories ---@type table<string, boolean>
	return categories["canbeuw"] == true or categories["hover"] == true
end

---@param passengers UnitID[]|nil
---@return boolean hasAmphibCargo
function TransportAPI.HasAmphibCargo(passengers)
	if not passengers or #passengers == 0 then
		return false
	end
	for _, passengerID in ipairs(passengers) do
		if isAmphibPassenger(passengerID) then
			return true
		end
	end
	return false
end

---@param passengerID UnitID
---@param groundHeight number
---@return boolean
local function canDropAtHeight(passengerID, groundHeight)
	return isAmphibPassenger(passengerID) or (spGetUnitHeight(passengerID) or 0) + groundHeight > 0
end

-- Precompute easing curves for smooth load animations: avoids per-frame curve calculation.
-- Curve uses cubic easing-in for first half, cubic easing-out for second half.
TransportAPI.precomputedProgress = {}
for uDefID, def in pairs(UnitDefs) do
	if def.customParams and def.customParams.loadtime then
		local loadTime = tonumber(def.customParams.loadtime)
		---@cast loadTime -?
		local curve = {}
		for f = 0, loadTime do
			local t = f / loadTime
			if t < 0.5 then
				curve[f] = 4 * t * t * t
			else
				local u = 2 - 2 * t
				curve[f] = 1 - u * u * u * 0.5
			end
		end
		TransportAPI.precomputedProgress[uDefID] = curve
	end
end

---@param transporterID UnitID
---@param passengerID UnitID
---@param goalX number
---@param goalY number
---@param goalZ number
---@return UnitID[] passengerIDs
function TransportAPI.GetUnloadTargets(transporterID, passengerID, goalX, goalY, goalZ)
	local Q = spGetUnitCommands(transporterID, 2)
	local first, second = Q and Q[1], Q and Q[2]
	-- an UNLOAD_UNIT without a unitID: a drop at a point
	local noTargetUnit = first and not (first.params and first.params[4])
	local isAreaUnload = first
		and (
			first.id == CMD.UNLOAD_UNITS
			or (first.id == CMD.UNLOAD_UNIT and ((second and second.id == CMD.UNLOAD_UNITS) or noTargetUnit))
		)
	if isAreaUnload then
		local units = spGetUnitIsTransporting(transporterID)
		local passengerIDs = {}
		local groundHeight = spGetGroundHeight(goalX, goalZ)
		for i = 1, #units do
			if canDropAtHeight(units[i], groundHeight) then
				passengerIDs[#passengerIDs + 1] = units[i]
			end
		end
		return passengerIDs
	end
	-- only one passenger, no filter needed
	return { passengerID }
end

---@param unitID UnitID
---@return number size
function TransportAPI.GetPassengerSize(unitID)
	local udefID = spGetUnitDefID(unitID)
	if not udefID then -- dead unit/invalid, treat as size 0
		return 0
	end
	return TransportAPI.GetPassengerSizeForDef(udefID)
end

---@param udefID UnitDefID
---@return number size seat cost of any unit of this def
function TransportAPI.GetPassengerSizeForDef(udefID)
	if cachedUnitSizes[udefID] then
		return cachedUnitSizes[udefID]
	end
	local def = UnitDefs[udefID] ---@type table<string, any>
	if def.customParams.nseats then
		cachedUnitSizes[udefID] = tonumber(def.customParams.nseats)
		return cachedUnitSizes[udefID]
	end

	-- fall back method to determine size based on mass (vanilla - like)
	local mass = def.mass or 0
	if mass <= 750 then
		cachedUnitSizes[udefID] = 1
	elseif def.cantBeTransported then
		cachedUnitSizes[udefID] = 8
	else
		cachedUnitSizes[udefID] = 4
	end
	return cachedUnitSizes[udefID]
end

---@param unitID UnitID
---@return boolean
function TransportAPI.IsTractorTransport(unitID)
	local seats = spGetUnitRulesParam(unitID, "transporterSeats")
	return seats ~= nil and seats > 0
end

-- live units of the single-unit loads in the transporter's queue
---@param transporterID UnitID
---@return UnitID[]
local function queuedLoads(transporterID)
	local list = {}
	local Q = spGetUnitCommands(transporterID, -1)
	---@cast Q +?
	if Q then
		for i = 1, #Q do
			local cmd = Q[i]
			local passengerID = cmd.id == CMD_LOAD_UNIT and cmd.params and cmd.params[1] ---@as UnitID|false
			if passengerID and spValidUnitID(passengerID) then
				list[#list + 1] = passengerID
			end
		end
	end
	return list
end

---@param transporterID UnitID
---@return UnitID[] passengerIDs carried units plus the single-unit loads still in the queue
function TransportAPI.GetExpectedCargo(transporterID)
	local cargo = queuedLoads(transporterID)
	local carried = spGetUnitIsTransporting(transporterID) or {}
	for i = 1, #carried do
		cargo[#cargo + 1] = carried[i]
	end
	return cargo
end

---@param transporterID UnitID
---@return number change relative to transporterUsedSeats, negative when a queued drop frees seats
function TransportAPI.GetPendingSeats(transporterID)
	local queue = spGetUnitCommands(transporterID, -1) or {}
	local aboardAfterQueue = {} ---@type table<UnitID, boolean> nil if no order affects this passenger
	local emptied = false
	-- Only the shallowest later drop matters. If a passenger cannot unload there, it stays aboard.
	local highestDrop = nil ---@type number?
	for i = #queue, 1, -1 do
		local cmd = queue[i]
		local params = cmd.params
		local unnamed = cmd.id == CMD.UNLOAD_UNITS or (cmd.id == CMD.UNLOAD_UNIT and params and not params[4])
		if unnamed and params and params[1] and params[3] then
			local groundHeight = spGetGroundHeight(params[1], params[3])
			if groundHeight >= 0 then
				emptied = true
				break
			end
			highestDrop = math.max(highestDrop or groundHeight, groundHeight)
		elseif params and (cmd.id == CMD_LOAD_UNIT or cmd.id == CMD.UNLOAD_UNIT) then
			local load = cmd.id == CMD_LOAD_UNIT
			local passengerID = params[load and 1 or 4] ---@as UnitID
			if passengerID and aboardAfterQueue[passengerID] == nil and spValidUnitID(passengerID) then
				aboardAfterQueue[passengerID] = load and not (highestDrop and canDropAtHeight(passengerID, highestDrop))
			end
		end
	end

	local pending = spGetUnitRulesParam(transporterID, "transporterClaimedSeats") or 0
	---@cast pending number
	local unloading = spGetUnitRulesParam(transporterID, "canLoad") == 0
	if emptied then
		pending = -(spGetUnitRulesParam(transporterID, "transporterUsedSeats") or 0)
	elseif unloading then
		-- Passengers detach at the start of the unload animation but occupy seats until it ends.
		pending = pending - (spGetUnitRulesParam(transporterID, "transporterUsedSeats") or 0)
	end

	if not emptied and (unloading or highestDrop) then
		local carried = spGetUnitIsTransporting(transporterID) or {}
		for _, passengerID in ipairs(carried) do
			if unloading then
				pending = pending + TransportAPI.GetPassengerSize(passengerID)
			end
			if highestDrop and aboardAfterQueue[passengerID] == nil and canDropAtHeight(passengerID, highestDrop) then
				aboardAfterQueue[passengerID] = false
			end
		end
	end

	for passengerID, load in pairs(aboardAfterQueue) do
		local counted = not emptied
			and (
				spGetUnitRulesParam(passengerID, "transportClaimedBy") == transporterID
				or spGetUnitRulesParam(passengerID, "inLoadAnim") == transporterID
				or spGetUnitTransporter(passengerID) == transporterID
			)
		if counted ~= load then
			local size = TransportAPI.GetPassengerSize(passengerID)
			pending = pending + (load and size or -size)
		end
	end
	return pending
end

---@param transporterID UnitID
---@param passengerID UnitID|nil
---@param queued boolean|nil the unload goes behind the current queue: count queued loads as cargo (ignored with a passengerID)
---@return number|nil padTypeDefID
function TransportAPI.GetUnloadPadType(transporterID, passengerID, queued)
	local transporterSeats = spGetUnitRulesParam(transporterID, "transporterSeats") -- set by CargoHandler
	if not transporterSeats then
		spEcho(
			"Error, GetUnloadPadType expects a valid transporter ID as 1st arg, transporterID "
				.. transporterID
				.. " does not point to a valid transporter ID"
		)
		return nil
	end
	local passengers = passengerID and { passengerID }
		or (queued and TransportAPI.GetExpectedCargo(transporterID))
		or spGetUnitIsTransporting(transporterID)
	local suffix = TransportAPI.HasAmphibCargo(passengers) and "_amphib" or ""
	local padSize = SEATS_TO_PAD_SIZE[transporterSeats] or 10
	local pad = UnitDefNames["unloadsize" .. padSize .. suffix]
	---@cast pad table
	return pad.id
end

---@param transporterID UnitID
---@param passengerID UnitID
---@param queuedSize number? seats already owed to other passengers
---@return boolean canFit
function TransportAPI.CanPassengerFitInTransporter(transporterID, passengerID, queuedSize)
	if not spValidUnitID(passengerID) then
		return false
	end
	local passengerSize = TransportAPI.GetPassengerSize(passengerID)
	local transporterSeats = spGetUnitRulesParam(transporterID, "transporterSeats") or 0 -- set by CargoHandler
	local transporterUsedSeats = spGetUnitRulesParam(transporterID, "transporterUsedSeats") or 0 -- set by CargoHandler
	queuedSize = queuedSize or 0
	if transporterSeats - transporterUsedSeats - queuedSize < passengerSize then
		return false
	end
	-- free seats are not enough: it needs a slot of this size
	local rulesParamString = "transporterHasSlotOfSize" .. passengerSize -- set by CargoHandler
	local foundSlot = spGetUnitRulesParam(transporterID, rulesParamString) == true
	return foundSlot
end

---@param transporterID UnitID
---@param queuedSize number
---@return boolean isFull
function TransportAPI.IsTransportFull(transporterID, queuedSize)
	local transporterSeats = spGetUnitRulesParam(transporterID, "transporterSeats") or 0 -- set by CargoHandler
	local transporterUsedSeats = spGetUnitRulesParam(transporterID, "transporterUsedSeats") or 0 -- set by CargoHandler
	queuedSize = queuedSize or 0
	return transporterUsedSeats + queuedSize >= transporterSeats
end

---@param passengerID UnitID
---@param cargo table
---@return number weight
function TransportAPI.GetPassengerWeight(passengerID, cargo)
	local weight = TransportAPI.GetPassengerSize(passengerID)
	local oversized = UnitDefs[spGetUnitDefID(passengerID)].customParams.oversized == "1"
	local undersized = UnitDefs[spGetUnitDefID(passengerID)].customParams.oversized == "-1"
	weight = weight * (oversized and 1.5 or undersized and 0.5 or 1)
	return weight
end

---@param passengerID UnitID
---@return boolean isCommander
function TransportAPI.IsPassengerCommander(passengerID)
	local isCommander = UnitDefs[spGetUnitDefID(passengerID)].customParams.iscommander
	return isCommander ~= nil
end

---@param passengerID UnitID
function TransportAPI.EnablePassenger(passengerID)
	local defs = UnitDefs[spGetUnitDefID(passengerID)] ---@type table<string, any>
	if defs.buildSpeed > 0 then
		spSetUnitBuildParams(passengerID, "buildRange", defs.buildDistance)
	end
	if defs.weapons and #defs.weapons > 0 then
		---@diagnostic disable-next-line: param-type-mismatch
		spSetUnitUseWeapons(passengerID, false, true)
	end
end

---@param passengerID UnitID
function TransportAPI.DisablePassenger(passengerID)
	local defs = UnitDefs[spGetUnitDefID(passengerID)] ---@type table<string, any>
	if defs.buildSpeed > 0 then
		spSetUnitBuildParams(passengerID, "buildRange", 0)
	end
	if defs.weapons and #defs.weapons > 0 then
		---@diagnostic disable-next-line: param-type-mismatch
		spSetUnitUseWeapons(passengerID, false, false)
	end
end

-- live setting from Transport Settings; below 0 keeps the transport's own
local function speedSetting(key, own)
	local value = spGetGameRulesParam("tractorbeam_" .. key)
	if value and value >= 0 then
		return value
	end
	return own
end
TransportAPI.LiveSetting = speedSetting

---@param cargo table
---@return number speedMultiplier
function TransportAPI.CalculateTransporterSpeed(cargo)
	local speedNerf = 0 ---@type number
	local transporterSpeedModMode = speedSetting("speedModMode", cargo.transporterSpeedModMode or 0)
	local speedModStrength = speedSetting("speedModStrength", cargo.transporterSpeedModStrength or 0)
	local comSpeedModStrength = speedSetting("comSpeedModStrength", cargo.transporterComSpeedModStrength or 0)
	if transporterSpeedModMode == 1 then
		speedNerf = (cargo.transporterUsedSeats / cargo.transporterSeats) * speedModStrength
	elseif transporterSpeedModMode == 2 then
		local maxWeight = cargo.transporterSeats -- max capacity
		local maxOverWeight = maxWeight * 0.5
		speedNerf = ((cargo.passengersTotalWeight - maxWeight) / maxOverWeight) * speedModStrength
	end
	local comSpeedNerf = cargo.loadedCommandersCount > 0 and comSpeedModStrength or 0
	speedNerf = math.max(speedNerf, comSpeedNerf)
	return math.max(0, 1 - speedNerf) -- final speed multiplier, between 0 and 1
end
