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
-- function TransportAPI.GetExpectedCargo(...)            -- Return carried units plus the units claimed or still queued to load
-- function TransportAPI.GetClaimedUnits(...)             -- Return the units a transporter has claimed (area load or queued loads)
-- function TransportAPI.GetUnloadPadType(...)            -- Return unload pad defID for a given transporter and optional passenger
-- function TransportAPI.CanPassengerFitInTransporter(...)-- Return true if the passenger can fit in the transporter
-- function TransportAPI.IsTransportFull(...)             -- Return true if the transporter has no remaining seat capacity
-- function TransportAPI.GetPendingSeats(...)             -- Return seats claimed or queued to load, not yet aboard
-- function TransportAPI.GetPassengerWeight(...)          -- Return passenger weight (seat cost × oversize multiplier)
-- function TransportAPI.IsPassengerCommander(...)        -- Return true if the passenger is a commander unit
-- function TransportAPI.EnablePassenger(...)             -- Restore build range and weapons after transport
-- function TransportAPI.DisablePassenger(...)            -- Remove build range and weapons during transport
-- function TransportAPI.CalculateTransporterSpeed(...)   -- Return speed multiplier based on cargo weight and mode settings

---@param passengers UnitID[]|nil
---@return boolean hasAmphibCargo
function TransportAPI.HasAmphibCargo(passengers)
	if not passengers or #passengers == 0 then
		return false
	end
	for _, passengerID in ipairs(passengers) do
		local udefID = spGetUnitDefID(passengerID)
		if udefID then
			local def = UnitDefs[udefID] ---@type table<string, any>
			if def.modCategories["canbeuw"] == true or def.modCategories["hover"] == true then
				return true
			end
		end
	end
	return false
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
---@param passengerID UnitID|nil
---@param goalX number
---@param goalY number
---@param goalZ number
---@param unloadAll boolean|nil
---@return UnitID[] passengerIDs
function TransportAPI.GetUnloadTargets(transporterID, passengerID, goalX, goalY, goalZ, unloadAll)
	local isAreaUnload = unloadAll
	if isAreaUnload == nil then
		local Q = spGetUnitCommands(transporterID, 2)
		local first, second = Q and Q[1], Q and Q[2]
		local noTargetUnit = first and not (first.params and first.params[4])
		isAreaUnload = first
			and (
				first.id == CMD.UNLOAD_UNITS
				or (first.id == CMD.UNLOAD_UNIT and ((second and second.id == CMD.UNLOAD_UNITS) or noTargetUnit))
			)
	end
	if isAreaUnload then
		-- multi passengers, filter per unit
		local units = spGetUnitIsTransporting(transporterID)
		local writeIndex = 1
		local passengerIDs = {}
		local gy = spGetGroundHeight(goalX, goalZ)
		for idx = 1, #units do
			local uID = units[idx]
			if TransportAPI.HasAmphibCargo({ uID }) then
				-- Amphibious units float at water level (y=0); land units need ground contact.
				passengerIDs[writeIndex] = uID
				writeIndex = writeIndex + 1
			else
				-- land units require valid ground position, exclude from unloadees if this is not the case
				local uHeight = spGetUnitHeight(uID)
				---@cast uHeight -?
				if uHeight + gy > 0 then
					passengerIDs[writeIndex] = uID
					writeIndex = writeIndex + 1
				end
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
---@return UnitID[] passengerIDs the units the transporter has claimed, for an area load or a queued single load
function TransportAPI.GetClaimedUnits(transporterID)
	local list = {}
	local text = spGetUnitRulesParam(transporterID, "transporterClaimedUnits")
	if type(text) == "string" then
		for id in text:gmatch("%d+") do
			local passengerID = tonumber(id) --[[@as UnitID]]
			if spValidUnitID(passengerID) then
				list[#list + 1] = passengerID
			end
		end
	end
	return list
end

---@param transporterID UnitID
---@param withoutClaims boolean? leave out the claimed units: an unload that replaces the queue frees them
---@return UnitID[] passengerIDs carried units plus the units queued to load, and the claimed ones
function TransportAPI.GetExpectedCargo(transporterID, withoutClaims)
	local cargo = queuedLoads(transporterID)
	if not withoutClaims then
		local listed = {} ---@type table<UnitID, true>
		for i = 1, #cargo do
			listed[cargo[i]] = true
		end
		local claimed = TransportAPI.GetClaimedUnits(transporterID)
		for i = 1, #claimed do
			if not listed[claimed[i]] then
				cargo[#cargo + 1] = claimed[i]
			end
		end
	end
	local carried = spGetUnitIsTransporting(transporterID) or {}
	for i = 1, #carried do
		cargo[#cargo + 1] = carried[i]
	end
	return cargo
end

---@param transporterID UnitID
---@return number seats the transporter has claimed or still has queued to load, on top of transporterUsedSeats
function TransportAPI.GetPendingSeats(transporterID)
	local pending = spGetUnitRulesParam(transporterID, "transporterClaimedSeats") or 0
	---@cast pending number
	local queued = queuedLoads(transporterID)
	for i = 1, #queued do
		local passengerID = queued[i]
		if
			spGetUnitRulesParam(passengerID, "transportClaimedBy") ~= transporterID
			and spGetUnitRulesParam(passengerID, "inLoadAnim") ~= transporterID
			and spGetUnitTransporter(passengerID) ~= transporterID
		then
			pending = pending + TransportAPI.GetPassengerSize(passengerID)
		end
	end
	return pending
end

---@param transporterID UnitID
---@param passengerID UnitID|nil
---@param queued boolean|nil the unload goes behind the current queue: count queued loads as cargo (ignored with a passengerID)
---@param withoutClaims boolean? with queued, leave out the claimed units
---@return number|nil padTypeDefID the whole cargo's pad, or with a passengerID one sized for that passenger's seats
function TransportAPI.GetUnloadPadType(transporterID, passengerID, queued, withoutClaims)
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
		or (queued and TransportAPI.GetExpectedCargo(transporterID, withoutClaims))
		or spGetUnitIsTransporting(transporterID)
	-- nothing aboard: the amphibious pad, so an empty transport shows where it could set down any cargo
	local noCargo = not passengers or #passengers == 0
	local suffix = (noCargo or TransportAPI.HasAmphibCargo(passengers)) and "_amphib" or ""
	local padSize = passengerID and SEATS_TO_PAD_SIZE[TransportAPI.GetPassengerSize(passengerID)]
		or SEATS_TO_PAD_SIZE[transporterSeats]
		or 10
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
