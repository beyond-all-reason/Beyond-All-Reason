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

local unsyncedGadget = gadget and not gadgetHandler:IsSyncedCode()

if not Spring.GetModOptions().beta_tractorbeam then
	return false
end

-- Unit scripts retain this table across gadget reloads.
globalScope.TransportAPI = globalScope.TransportAPI or {}
local TransportAPI = globalScope.TransportAPI

-- SPRING API LOCALS
local spGetUnitRulesParam = Spring.GetUnitRulesParam
local spValidUnitID = Spring.ValidUnitID
local spGetUnitDefID = Spring.GetUnitDefID
local spGetUnitHeight = Spring.GetUnitHeight
local spGetUnitCommands = Spring.GetUnitCommands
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
local CMD_AREA_LOAD = GameCMD.TRANSPORT_AREA_LOAD
local CMD_UNLOAD_UNIT = GameCMD.TRANSPORT_UNLOAD_UNIT
local CMD_UNLOAD_ALL = GameCMD.TRANSPORT_UNLOAD_ALL

-- Unload-all params: destination XYZ, original XYZ, then 0 for mobile-only or 1 for all cargo (default).
TransportAPI.UNLOAD_ALL_INCLUDE_BUILDINGS_PARAM = 7

-- VARIABLES
local cachedUnitSizes = {} -- unitDefID -> size, cached for performance

-- HELPER FUNCTIONS
local function wellFormedUnitID(unitID)
	return type(unitID) == "number" and unitID >= 0 and unitID < math.huge and unitID == math.floor(unitID)
end

local function isAmphibiousPassenger(passengerID)
	local unitDefID = spGetUnitDefID(passengerID)
	if unitDefID then
		local def = UnitDefs[unitDefID] ---@type table<string, any>
		return def.modCategories["canbeuw"] == true or def.modCategories["hover"] == true
	end
	return false
end

-- A negative live setting keeps the transport's own value.
local function speedSetting(key, own)
	local value = spGetGameRulesParam("tractorbeam_" .. key)
	if value and value >= 0 then
		return value
	end
	return own
end

-- MODULE FUNCTIONS
-- function TransportAPI.GetUnitIsTransporting(...)       -- Read slot-ordered cargo records from the transporter
-- function TransportAPI.GetUnitTransporter(...)          -- Read the passenger's transporter
-- function TransportAPI.HasAmphibCargo(...)              -- Return true if any passenger is amphibious or hover
-- function TransportAPI.GetUnloadTargets(...)            -- Return filtered list of passengers valid to unload at goal position
-- function TransportAPI.GetUnloadablePassengers(...)     -- Filter passengers by unload position and terrain
-- function TransportAPI.GetMobilePassengers(...)         -- Exclude buildings from a passenger list
-- function TransportAPI.GetPassengerSize(...)            -- Return seat cost of a unit: customParams.nseats, else by mass
-- function TransportAPI.GetPassengerSizeForDef(...)      -- Same, for a unit def (build menu, stats)
-- function TransportAPI.IsTractorTransport(...)          -- Return true if the unit is a tractor beam transport
-- function TransportAPI.GetExpectedCargo(...)            -- Predict cargo and used seats at the end of the command queue
-- function TransportAPI.GetClaimedUnits(...)             -- Return the units a transporter has claimed (area load or queued loads)
-- function TransportAPI.GetUnloadPadType(...)            -- Return unload pad defID for a given transporter and optional passenger
-- function TransportAPI.CanPassengerFitInTransporter(...)-- Return true if the passenger can fit in the transporter
-- function TransportAPI.IsTransportFull(...)             -- Return true if the transporter has no remaining seat capacity
-- function TransportAPI.GetPassengerWeight(...)          -- Return passenger weight (seat cost × oversize multiplier)
-- function TransportAPI.IsPassengerCommander(...)        -- Return true if the passenger is a commander unit
-- function TransportAPI.EnablePassenger(...)             -- Restore build range and weapons after transport
-- function TransportAPI.DisablePassenger(...)            -- Remove build range and weapons during transport
-- function TransportAPI.CalculateTransporterSpeed(...)   -- Return speed multiplier based on cargo weight and mode settings

if gadget and not unsyncedGadget then
	-- Building-mask tiles span two ground squares; the engine initializes their mask to 1.
	local tileSize = 2 * Game.squareSize
	local tilesX, tilesZ = Game.mapSizeX / tileSize, Game.mapSizeZ / tileSize
	local reservations = {} ---@type table<UnitID, { transporterID: UnitID, tiles: integer[], x: number, z: number, facing: integer }>
	local tileOwners = {} ---@type table<integer, integer>
	local RESERVATION_PARAM = "unloadReservation"
	local PRIVATE_READ = { private = true }

	---@param passengerID UnitID
	---@param transporterID UnitID
	---@param minX integer
	---@param maxX integer
	---@param minZ integer
	---@param maxZ integer
	---@param x number
	---@param z number
	---@param facing integer
	local function reserveTiles(passengerID, transporterID, minX, maxX, minZ, maxZ, x, z, facing)
		local tiles = {}
		reservations[passengerID] = { transporterID = transporterID, tiles = tiles, x = x, z = z, facing = facing }
		for tz = minZ, maxZ do
			for tx = minX, maxX do
				local tile = tz * tilesX + tx
				local owners = tileOwners[tile] or 0
				tiles[#tiles + 1] = tile
				tileOwners[tile] = owners + 1
				if owners == 0 then
					Spring.SetSquareBuildingMask(tx, tz, 0)
				end
			end
		end
	end

	---@param passengerID UnitID
	function TransportAPI.ReleaseUnloadFootprint(passengerID)
		local reservation = reservations[passengerID]
		if not reservation then
			return
		end
		for i = 1, #reservation.tiles do
			local tile = reservation.tiles[i]
			local owners = tileOwners[tile] - 1
			if owners == 0 then
				tileOwners[tile] = nil
				Spring.SetSquareBuildingMask(tile % tilesX, math.floor(tile / tilesX), 1)
			else
				tileOwners[tile] = owners
			end
		end
		reservations[passengerID] = nil
		if spValidUnitID(passengerID) then
			Spring.SetUnitRulesParam(passengerID, RESERVATION_PARAM, nil, PRIVATE_READ)
		end
	end

	---@param passengerID UnitID
	function TransportAPI.RepairUnload(passengerID)
		if spValidUnitID(passengerID) and not Spring.GetUnitIsDead(passengerID) then
			spEcho("Repairing unit " .. passengerID .. " stuck in unload anim")
			Spring.SetUnitRulesParam(passengerID, "inUnloadAnim", 0, { allied = true })
			Spring.MoveCtrl.Disable(passengerID)
			TransportAPI.EnablePassenger(passengerID)
			local def = UnitDefs[spGetUnitDefID(passengerID)]
			Spring.SetUnitRadiusAndHeight(passengerID, def.radius, def.height)
			local x, _, z = Spring.GetUnitPosition(passengerID)
			---@cast x -?
			---@cast z -?
			local reservation = reservations[passengerID]
			local height
			if reservation then
				x, z = reservation.x, reservation.z
				height = math.max(0, spGetGroundHeight(x, z))
				Spring.SetUnitRotation(passengerID, 0, -reservation.facing * math.pi / 2, 0)
			else
				height = spGetGroundHeight(x, z)
			end
			Spring.SetUnitPosition(passengerID, x, height, z)
			Spring.SetUnitBlocking(passengerID, true, nil, true, true)
		end
		TransportAPI.ReleaseUnloadFootprint(passengerID)
	end

	---@param passengerID UnitID
	---@param transporterID UnitID
	---@param x number snapped landing position
	---@param z number
	---@param facing integer
	function TransportAPI.ReserveUnloadFootprint(passengerID, transporterID, x, z, facing)
		TransportAPI.ReleaseUnloadFootprint(passengerID)
		local def = UnitDefs[spGetUnitDefID(passengerID)]
		local halfX, halfZ = def.xsize * Game.squareSize * 0.5, def.zsize * Game.squareSize * 0.5
		if facing % 2 == 1 then
			halfX, halfZ = halfZ, halfX
		end
		local minX = math.max(0, math.floor((x - halfX) / tileSize))
		local maxX = math.min(tilesX - 1, math.ceil((x + halfX) / tileSize) - 1)
		local minZ = math.max(0, math.floor((z - halfZ) / tileSize))
		local maxZ = math.min(tilesZ - 1, math.ceil((z + halfZ) / tileSize) - 1)
		Spring.SetUnitRulesParam(
			passengerID,
			RESERVATION_PARAM,
			string.format("%d:%d:%d:%d", transporterID, x, z, facing),
			PRIVATE_READ
		)
		reserveTiles(passengerID, transporterID, minX, maxX, minZ, maxZ, x, z, facing)
	end

	function upget:Initialize()
		local units = Spring.GetAllUnits()
		for i = 1, #units do
			local passengerID = units[i]
			local encoded = spGetUnitRulesParam(passengerID, RESERVATION_PARAM)
			if encoded ~= nil then
				local message = "Invalid unload reservation for unit " .. passengerID
				assert(type(encoded) == "string", message)
				local carrier, targetX, targetZ, targetFacing = encoded:match("^(%d+):(%d+):(%d+):(%d+)$")
				local transporterID = assert(tonumber(carrier), message)
				local x, z = assert(tonumber(targetX), message), assert(tonumber(targetZ), message)
				local facing = assert(tonumber(targetFacing), message)
				assert(x <= Game.mapSizeX and z <= Game.mapSizeZ and facing <= 3, message)
				TransportAPI.ReserveUnloadFootprint(passengerID, transporterID, x, z, facing)
			end
		end
		for passengerID in pairs(reservations) do
			TransportAPI.RepairUnload(passengerID)
		end
	end

	function upget:UnitDestroyed(unitID)
		TransportAPI.ReleaseUnloadFootprint(unitID)
		for passengerID, reservation in pairs(reservations) do
			if reservation.transporterID == unitID then
				TransportAPI.ReleaseUnloadFootprint(passengerID)
			end
		end
	end

	function upget:Shutdown()
		for passengerID in pairs(reservations) do
			TransportAPI.RepairUnload(passengerID)
		end
	end
end

---@class TransportCargoRecord
---@field slot integer
---@field passengerID UnitID
---@field state integer 1 loading, 2 carried, 3 unloading

---@param transporterID UnitID
---@return TransportCargoRecord[]|nil cargo
function TransportAPI.GetUnitIsTransporting(transporterID)
	if not wellFormedUnitID(transporterID) then
		spEcho("Error: TransportAPI.GetUnitIsTransporting: invalid transporter ID " .. tostring(transporterID))
		return nil
	end
	if not spValidUnitID(transporterID) then
		return nil
	end
	local text = spGetUnitRulesParam(transporterID, "transporterCurrentCargo")
	if text == nil then
		return nil
	end
	if type(text) ~= "string" then
		spEcho("Error: TransportAPI.GetUnitIsTransporting: invalid cargo manifest for transporter " .. transporterID)
		return nil
	end
	local cargo = {} ---@type TransportCargoRecord[]
	if text == "" then
		return cargo
	end
	local slots, passengers = {}, {}
	for entry in (text .. ","):gmatch("(.-),") do
		local slotText, passengerText, stateText = entry:match("^(%d+):(%d+):([123])$")
		if not slotText or not passengerText or not stateText then
			spEcho(
				"Error: TransportAPI.GetUnitIsTransporting: invalid cargo manifest for transporter " .. transporterID
			)
			return nil
		end
		local slot, passengerID, state = tonumber(slotText), tonumber(passengerText), tonumber(stateText)
		if
			not slot
			or slot < 1
			or slot >= math.huge
			or not passengerID
			or passengerID >= math.huge
			or not state
			or slots[slot]
			or passengers[passengerID]
		then
			spEcho(
				"Error: TransportAPI.GetUnitIsTransporting: invalid cargo manifest for transporter " .. transporterID
			)
			return nil
		end
		slots[slot], passengers[passengerID] = true, true
		cargo[#cargo + 1] = { slot = slot, passengerID = passengerID, state = state }
	end
	table.sort(cargo, function(a, b)
		return a.slot < b.slot
	end)
	return cargo
end

---@param passengerID UnitID
---@return UnitID|nil transporterID the transporter if it is visible to the caller
function TransportAPI.GetUnitTransporter(passengerID)
	if not wellFormedUnitID(passengerID) then
		spEcho("Error: TransportAPI.GetUnitTransporter: invalid passenger ID " .. tostring(passengerID))
		return nil
	end
	if not spValidUnitID(passengerID) then
		return nil
	end
	local transporterID = spGetUnitRulesParam(passengerID, "transporterID")
	if transporterID == nil or transporterID == 0 then
		return nil
	end
	if type(transporterID) ~= "number" or transporterID < 0 or transporterID >= math.huge or transporterID % 1 ~= 0 then
		spEcho("Error: TransportAPI.GetUnitTransporter: invalid transporter ID for passenger " .. passengerID)
		return nil
	end
	if not spValidUnitID(transporterID) then
		return nil
	end
	return transporterID
end

if unsyncedGadget then
	return
end

---@param passengers UnitID[]|nil
---@return boolean hasAmphibCargo
function TransportAPI.HasAmphibCargo(passengers)
	if not passengers or #passengers == 0 then
		return false
	end
	for _, passengerID in ipairs(passengers) do
		if isAmphibiousPassenger(passengerID) then
			return true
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

---@param passengers UnitID[]
---@return UnitID[]
function TransportAPI.GetMobilePassengers(passengers)
	local result = {}
	for i = 1, #passengers do
		local passengerID = passengers[i]
		local defID = spGetUnitDefID(passengerID)
		if not (defID and UnitDefs[defID].isImmobile) then
			result[#result + 1] = passengerID
		end
	end
	return result
end

---@param passengers UnitID[]
---@param goalX number
---@param goalY number
---@param goalZ number
---@return UnitID[]
function TransportAPI.GetUnloadablePassengers(passengers, goalX, goalY, goalZ)
	local result = {}
	local ground = spGetGroundHeight(goalX, goalZ)
	for i = 1, #passengers do
		local passengerID = passengers[i]
		local height = spGetUnitHeight(passengerID)
		if height and goalY + height >= 0 and (isAmphibiousPassenger(passengerID) or height + ground > 0) then
			result[#result + 1] = passengerID
		end
	end
	return result
end

---@param transporterID UnitID
---@param passengerID UnitID|nil
---@param goalX number
---@param goalY number
---@param goalZ number
---@param unloadAll boolean|nil
---@param includeBuildings boolean? defaults to true
---@return UnitID[]|nil passengerIDs
function TransportAPI.GetUnloadTargets(transporterID, passengerID, goalX, goalY, goalZ, unloadAll, includeBuildings)
	local isAreaUnload = unloadAll
	if isAreaUnload == nil then
		local queue = spGetUnitCommands(transporterID, 2)
		local first, second = queue and queue[1], queue and queue[2]
		local noTargetUnit = first and not (first.params and first.params[4])
		isAreaUnload = first
			and (
				first.id == CMD.UNLOAD_UNITS
				or (first.id == CMD.UNLOAD_UNIT and ((second and second.id == CMD.UNLOAD_UNITS) or noTargetUnit))
			)
	end
	if isAreaUnload then
		-- multi passengers, filter per unit
		local units = TransportAPI.GetUnitIsTransporting(transporterID)
		if not units then
			return nil
		end
		local passengerIDs = {}
		for index = 1, #units do
			passengerIDs[#passengerIDs + 1] = units[index].passengerID
		end
		if includeBuildings == false then
			passengerIDs = TransportAPI.GetMobilePassengers(passengerIDs)
		end
		return TransportAPI.GetUnloadablePassengers(passengerIDs, goalX, goalY, goalZ)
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

---@param transporterID UnitID
---@return UnitID[]|nil passengerIDs the claimed units, or nil if claims are unavailable
function TransportAPI.GetClaimedUnits(transporterID)
	local text = spGetUnitRulesParam(transporterID, "transporterClaimedUnits")
	if text == nil then
		return nil
	end
	if type(text) ~= "string" then
		spEcho("Error: TransportAPI.GetClaimedUnits: invalid claims for transporter " .. tostring(transporterID))
		return nil
	end
	local list = {}
	for id in text:gmatch("%d+") do
		local passengerID = tonumber(id) --[[@as UnitID]]
		if spValidUnitID(passengerID) then
			list[#list + 1] = passengerID
		end
	end
	return list
end

---@param transporterID UnitID
---@param unloadTrace table<integer, UnitID[]>|nil cleared and filled with known unloaded passengers by queue index
---@param cargoTrace table<integer, UnitID[]>|nil cleared and filled with known cargo before each queued unload
---@return UnitID[]|nil passengerIDs projected passengers, or nil if the projection is unavailable
---@return number|nil seats nil if the projected passengers or capacity are uncertain
function TransportAPI.GetExpectedCargo(transporterID, unloadTrace, cargoTrace)
	if unloadTrace then
		for index in pairs(unloadTrace) do
			unloadTrace[index] = nil
		end
	end
	if cargoTrace then
		for index in pairs(cargoTrace) do
			cargoTrace[index] = nil
		end
	end
	local manifest = TransportAPI.GetUnitIsTransporting(transporterID)
	local queue = spGetUnitCommands(transporterID, -1)
	local capacity = spGetUnitRulesParam(transporterID, "transporterSeats")
	if not manifest or not queue or type(capacity) ~= "number" then
		return nil, nil
	end
	local cargo, aboard = {}, {}
	local seats = 0
	local uncertain = false
	local function addPassenger(passengerID)
		if not passengerID or aboard[passengerID] or not spValidUnitID(passengerID) then
			return
		end
		local size = TransportAPI.GetPassengerSize(passengerID)
		if size == 0 then
			cargo[#cargo + 1] = passengerID
			aboard[passengerID] = true
			uncertain = true
			return
		end
		if seats + size <= capacity and spGetUnitRulesParam(transporterID, "transporterHasSlotOfSize" .. size) then
			cargo[#cargo + 1] = passengerID
			aboard[passengerID] = true
			seats = seats + size
		end
	end
	local function removePassenger(passengerID)
		if aboard[passengerID] then
			aboard[passengerID] = nil
			seats = seats - TransportAPI.GetPassengerSize(passengerID)
			for i = 1, #cargo do
				if cargo[i] == passengerID then
					table.remove(cargo, i)
					break
				end
			end
		end
	end
	for i = 1, #manifest do
		local record = manifest[i]
		if record.state ~= 3 then
			cargo[#cargo + 1] = record.passengerID
			aboard[record.passengerID] = true
			local size = TransportAPI.GetPassengerSize(record.passengerID)
			if size == 0 then
				uncertain = true
			else
				seats = seats + size
			end
		end
	end
	for i = 1, #queue do
		local command = queue[i]
		local params = command.params or {}
		if
			cargoTrace
			and (
				command.id == CMD_UNLOAD_ALL
				or command.id == CMD.UNLOAD_UNITS
				or command.id == CMD_UNLOAD_UNIT
				or command.id == CMD.UNLOAD_UNIT
			)
		then
			local snapshot = {}
			for j = 1, #cargo do
				snapshot[j] = cargo[j]
			end
			cargoTrace[i] = snapshot
		end
		if command.id == CMD_LOAD_UNIT then
			addPassenger(params[1])
		elseif command.id == CMD_AREA_LOAD then
			if i == 1 then
				local claimed = TransportAPI.GetClaimedUnits(transporterID)
				if claimed then
					for j = 1, #claimed do
						addPassenger(claimed[j])
					end
				else
					uncertain = true
				end
			else
				uncertain = true
			end
		elseif
			command.id == CMD_UNLOAD_ALL
			or command.id == CMD.UNLOAD_UNITS
			or ((command.id == CMD_UNLOAD_UNIT or command.id == CMD.UNLOAD_UNIT) and not params[4])
		then
			local x, y, z = params[1], params[2], params[3]
			if x and y and z then
				local includeBuildings = command.id ~= CMD_UNLOAD_ALL
					or params[TransportAPI.UNLOAD_ALL_INCLUDE_BUILDINGS_PARAM] ~= 0
				local passengers = includeBuildings and cargo or TransportAPI.GetMobilePassengers(cargo)
				for j = 1, #passengers do
					if not spGetUnitHeight(passengers[j]) then
						uncertain = true
					end
				end
				local dropped = TransportAPI.GetUnloadablePassengers(passengers, x, y, z)
				if unloadTrace then
					unloadTrace[i] = dropped
				end
				for j = 1, #dropped do
					removePassenger(dropped[j])
				end
				if includeBuildings and #cargo == 0 and spGetGroundHeight(x, z) >= 0 and y >= 0 then
					uncertain = false
				end
			else
				uncertain = true
			end
		elseif command.id == CMD_UNLOAD_UNIT or command.id == CMD.UNLOAD_UNIT then
			local passengerID, y = params[4], params[2]
			local height = passengerID and spGetUnitHeight(passengerID)
			if height and y and height + y >= 0 then
				if unloadTrace then
					unloadTrace[i] = aboard[passengerID] and { passengerID } or {}
				end
				removePassenger(passengerID)
			elseif passengerID and aboard[passengerID] and not height then
				uncertain = true
			elseif height and y and unloadTrace then
				unloadTrace[i] = {}
			end
		end
	end
	return cargo, not uncertain and seats or nil
end

---@param transporterID UnitID
---@param passengerID UnitID|nil
---@param queued boolean|nil use end-of-queue cargo (ignored with a passengerID)
---@param includeBuildings boolean? defaults to true
---@param passengers UnitID[]? overrides current/end-of-queue cargo with a snapshot
---@return number|nil padTypeDefID a shared unload pad, or a named building's own definition
function TransportAPI.GetUnloadPadType(transporterID, passengerID, queued, includeBuildings, passengers)
	local transporterSeats = spGetUnitRulesParam(transporterID, "transporterSeats") -- set by CargoHandler
	if not transporterSeats then
		spEcho(
			"Error, GetUnloadPadType expects a valid transporter ID as 1st arg, transporterID "
				.. transporterID
				.. " does not point to a valid transporter ID"
		)
		return nil
	end
	local padSize = SEATS_TO_PAD_SIZE[transporterSeats] or 10
	if passengerID then
		local defID = spGetUnitDefID(passengerID)
		local def = defID and UnitDefs[defID]
		if not def then
			return nil
		end
		if def.isImmobile then
			return defID
		end
		-- Runtime map-square counts are twice the footprint dimensions used in pad names.
		padSize = math.max(def.xsize, def.zsize) * 0.5
		passengers = { passengerID }
	elseif not passengers then
		if queued then
			passengers = TransportAPI.GetExpectedCargo(transporterID)
			if not passengers then
				return nil
			end
		else
			local cargo = TransportAPI.GetUnitIsTransporting(transporterID)
			if not cargo then
				return nil
			end
			passengers = {}
			for i = 1, #cargo do
				local record = cargo[i]
				if record.state ~= 3 then
					passengers[#passengers + 1] = record.passengerID
				end
			end
		end
	end
	if not passengerID and includeBuildings == false then
		passengers = TransportAPI.GetMobilePassengers(passengers)
	end
	-- No eligible cargo: use the amphibious pad for an empty unload preview.
	local noCargo = #passengers == 0
	local suffix = (noCargo or TransportAPI.HasAmphibCargo(passengers)) and "_amphib" or ""
	local name = "unloadsize" .. padSize .. suffix
	local pad = UnitDefNames[name]
	if not pad then
		spEcho("Error: TransportAPI.GetUnloadPadType: missing unload pad " .. name)
		return nil
	end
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
---@return number weight
function TransportAPI.GetPassengerWeight(passengerID)
	local weight = TransportAPI.GetPassengerSize(passengerID)
	local sizeModifier = UnitDefs[spGetUnitDefID(passengerID)].customParams.oversized
	local oversized = sizeModifier == "1"
	local undersized = sizeModifier == "-1"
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
