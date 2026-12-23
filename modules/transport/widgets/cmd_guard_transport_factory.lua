local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Transport Factory Guard",
		desc = "Enables transports to transport units to the first rally waypoint when told to guard a factory",
		author = "Flameink",
		date = "April 24, 2025",
		version = "0.2.4",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true, --  loaded by default?
	}
end

-- Specification
-- When a transport is told to guard a factory the behavior should be:
--      When a unit is produced at the factory, the transport picks it up and delivers it to the first move waypoint set.
--      If the first waypoint set from the factory is not a move, do nothing.
--      If there are several queued commands from the factory, deliver only to the destination of the first move command
--      If the transport is holding a unit when it is told to guard the factory, it unloads it on the ground where it is before going to guard.
--      If the user issues any order to the transport, the guard operation aborts and the transport won't pick up more units from the factory
--      Units already en route to the rally point when the transport is told to guard will be ignored. The transport will
--      only pick up newly produced units.
--      If the unit is killed before pickup, the transport will go back to guarding the factory.

-- For transports that can hold multiple units(this isn't implemented yet since there is no multi-unit transports in the game yet):
--     The guarding transport picks up a produced unit. If it's full, it goes to its destination.
--     If a transport picks up a unit and is partially filled, it will wait for more arrivals from the factory.
--     If a partially filled transport sees a unit produced from the factory that it cannot load, it leaves immediately.

-- Technical notes
-- Each transport operates as a state machine. There is a loop in GameFrame that polls each transport for changes in state. The polling rate
-- is adjustable, and transports not actively ferrying a unit don't get polled.
-- The game generates a move command to just in front of the factory when the unit gets created. Once that command is done, the unit is told to wait.
-- If you don't wait until that command is done and pick up right away, then the unit will run back to the factory after getting dropped off
-- and then run to its second waypoint.

-- Polls every 10 frames. Set to a different number to poll more/less often.
local POLLING_RATE = 10
local TRIVIAL_WALK_TIME = 10 -- If the unit is going somewhere close, don't bother. This also covers the case of builders assisting the factory that built them.
local PICKUP_TIME_THRESHOLD = 3 -- If the transport is far away from the unit to pick up, don't bother.
local FACTORY_CLEARANCE_DISTANCE = 50 -- Distance considered "far from factory" for pickup readiness

local TransportUI = VFS.Include("luaui/Include/transport_ui.lua")
local EMPTY_CARGO = {}

-- =================GLOBAL VARIABLES==============
local transport_states = {
	idle = 0,
	approaching = 1,
	picking_up = 2,
	loaded = 3,
	unloaded = 4,
}
local factoryToGuardingTransports = {}
local transportToFactory = {}
local activeTransportToUnit = {}
local transportState = {}
local unitToDestination = {}
local cachedUnitDefs = {}

local pendingGuardTransports = {} -- transportID -> factoryID (queued but not yet active)

local orderedUnitsBlacklist = {}
local blacklistOrderedUnits = false

for id, def in pairs(UnitDefs) do
	cachedUnitDefs[id] = {
		translatedHumanName = def.translatedHumanName,
		isTransport = def.isTransport,
		isFactory = def.isFactory,
		mass = def.mass,
		transportMass = def.transportMass,
		speed = def.speed,
		transportCapacity = def.transportCapacity,
		cantBeTransported = def.cantBeTransported,
		transportSize = def.transportSize,
		xsize = def.xsize,
	}
end

local spGetUnitCommandCount = Spring.GetUnitCommandCount
local spGetUnitCurrentCommand = Spring.GetUnitCurrentCommand
local spGetUnitDefID = Spring.GetUnitDefID
local spGiveOrderToUnit = Spring.GiveOrderToUnit
local CMD_REMOVE = CMD.REMOVE

local isLoadCommand = {
	[CMD.LOAD_UNITS] = true,
	[GameCMD.TRANSPORT_LOAD_UNIT] = true,
}

local function getCachedUnitDef(unitID)
	local unitDefID = spGetUnitDefID(unitID)
	if not unitDefID then
		return nil
	end
	return cachedUnitDefs[unitDefID]
end

local function isFactory(unitID)
	local def = getCachedUnitDef(unitID)
	return def and def.isFactory or false
end

local function isTransport(unitID)
	local def = getCachedUnitDef(unitID)
	return def and def.isTransport or false
end

local function distance(point1, point2)
	if not point1 or not point2 then
		return -1
	end
	local x1, y1, z1 = point1[1], point1[2], point1[3]
	local x2, y2, z2 = point2[1], point2[2], point2[3]
	if not x1 or not y1 or not z1 or not x2 or not y2 or not z2 then
		return -1
	end

	return math.diag(x1 - x2, y1 - y2, z1 - z2)
end

local function timeToTarget(start, endpoint, speed)
	local dist = distance(start, endpoint)
	if dist < 0 then
		return math.huge
	end
	return dist / speed
end

local function getValidRallyCommandDestination(unitID)
	local cmdID, options, tag, targetX, targetY, targetZ = Spring.GetUnitCurrentCommand(unitID, 2)
	if cmdID == nil or (cmdID ~= CMD.MOVE and cmdID >= 0) then
		return nil
	end

	return { targetX, targetY, targetZ }
end

local function isWaiting(unitID)
	local cmdID = Spring.GetUnitCurrentCommand(unitID, 1)
	return cmdID and cmdID == CMD.WAIT
end

local function tryDeactivateWait(unitID)
	if isWaiting(unitID) then
		Spring.GiveOrderToUnit(unitID, CMD.WAIT, {}, CMD.OPT_ALT)
	end
end

local function tryActivateWait(unitID)
	if not isWaiting(unitID) then
		Spring.GiveOrderToUnit(unitID, CMD.WAIT, {}, CMD.OPT_ALT)
	end
end

local function IsUnitAlive(unitID)
	return Spring.ValidUnitID(unitID) and not Spring.GetUnitIsDead(unitID)
end

local function registerTransport(transportID, factoryID)
	if not factoryToGuardingTransports[factoryID] then
		factoryToGuardingTransports[factoryID] = {}
	end
	factoryToGuardingTransports[factoryID][transportID] = true
	transportToFactory[transportID] = factoryID
end

---@param transportID UnitID
---@return TransportCargoRecord[]|UnitID[]|nil
local function getCargo(transportID)
	local api = WG.TransportAPI
	if api and api.IsTractorTransport(transportID) then
		return api.GetUnitIsTransporting(transportID)
	end
	return Spring.GetUnitIsTransporting(transportID) or EMPTY_CARGO
end

---@param passenger TransportCargoRecord|UnitID
---@return UnitID
---@return integer
local function cargoPassenger(passenger)
	if type(passenger) == "table" then
		return passenger.passengerID, passenger.state
	end
	return passenger, 2
end

local function activateTransportGuard(transportID, factoryID)
	local cargo = getCargo(transportID)
	if not cargo then
		pendingGuardTransports[transportID] = factoryID
		return
	end
	registerTransport(transportID, factoryID)

	-- If carrying a unit, unload it at current position before guarding
	local passengerID, state
	for i = 1, #cargo do
		local cargoID, cargoState = cargoPassenger(cargo[i])
		if cargoState ~= 3 then
			passengerID, state = cargoID, cargoState
			break
		end
	end
	if not passengerID and cargo[1] then
		passengerID, state = cargoPassenger(cargo[1])
	end
	if passengerID then
		local x, _, z = Spring.GetUnitPosition(transportID)
		transportState[transportID] = state == 3 and transport_states.loaded or transport_states.picking_up
		activeTransportToUnit[transportID] = passengerID
		unitToDestination[passengerID] = { x, Spring.GetGroundHeight(x, z), z }
	else
		transportState[transportID] = transport_states.idle
	end
end

function widget:Initialize()
	if Spring.GetSpectatingState() or Spring.IsReplay() then
		widgetHandler:RemoveWidget()
		return
	end
	WG.transportFactoryGuard = {}
	WG.transportFactoryGuard.getBlacklistOrderedUnits = function()
		return blacklistOrderedUnits
	end
	WG.transportFactoryGuard.setBlacklistOrderedUnits = function(value)
		blacklistOrderedUnits = value
	end

	for _, unitID in ipairs(Spring.GetTeamUnits(Spring.GetLocalTeamID())) do
		local cmdID, _, _, targetUnitID = Spring.GetUnitCurrentCommand(unitID, 1)
		local isGuarding = cmdID == CMD.GUARD

		if isGuarding and isTransport(unitID) and isFactory(targetUnitID) then
			activateTransportGuard(unitID, targetUnitID)
		end
	end
end

function widget:Shutdown()
	WG.transportFactoryGuard = nil
end

function widget:GetConfigData()
	return { blacklistOrderedUnits = blacklistOrderedUnits }
end

function widget:SetConfigData(data)
	if data.blacklistOrderedUnits ~= nil then
		blacklistOrderedUnits = data.blacklistOrderedUnits
	end
end

---@param transportID UnitID
---@param unitID UnitID
---@return integer? state 0 when absent, nil when the manifest is unavailable
---@return integer? count
local function getPassengerState(transportID, unitID)
	local cargo = getCargo(transportID)
	if not cargo then
		return nil
	end
	for i = 1, #cargo do
		local passengerID, state = cargoPassenger(cargo[i])
		if unitID == passengerID then
			return state, #cargo
		end
	end
	return 0, #cargo
end

local function isCommandQueued(unitID, tag)
	for i = 1, spGetUnitCommandCount(unitID), 1 do
		local _, _, queuedTag = spGetUnitCurrentCommand(unitID, i)
		if queuedTag == tag then
			return true
		end
	end
	return false
end

local function finishFailedPickup(transportID, target)
	transportState[transportID] = transport_states.unloaded
	tryDeactivateWait(target)
	spGiveOrderToUnit(transportID, CMD.GUARD, transportToFactory[transportID], CMD.OPT_SHIFT)
end

local function handleTransport(transportID, target)
	-- Check if transport has loaded unit
	if not IsUnitAlive(target) then
		-- unit has been blown up, reset to idle
		transportState[transportID] = transport_states.idle
		activeTransportToUnit[transportID] = nil
		Spring.GiveOrderToUnit(transportID, CMD.GUARD, transportToFactory[transportID], 0) -- go back to base
		return
	else
		local cargoState, cargoCount = getPassengerState(transportID, target)
		if cargoState == nil then
			return
		end
		-- Order the built unit to stop if it's out of the factory
		if transportState[transportID] == transport_states.picking_up then
			-- Check if we picked up the unit already
			if cargoState == 2 then
				transportState[transportID] = transport_states.loaded
				tryDeactivateWait(target)
				Spring.GiveOrderToUnit(transportID, CMD.UNLOAD_UNIT, unitToDestination[target], CMD.OPT_RIGHT)
				return
			elseif cargoState == 1 then
				return
			elseif cargoState == 3 then
				transportState[transportID] = transport_states.loaded
				return
			end

			local commandID = spGetUnitCurrentCommand(transportID, 1)
			local api = WG.TransportAPI
			if
				not isLoadCommand[commandID]
				and (not api or api.GetUnitTransporter(target) ~= transportID)
				and Spring.GetUnitRulesParam(target, "inLoadAnim") ~= transportID
			then
				finishFailedPickup(transportID, target)
				return
			end

			local factoryLocation = { Spring.GetUnitPosition(transportToFactory[transportID]) }
			local unitLocation = { Spring.GetUnitPosition(target) }
			local isFarFromFactory = distance(factoryLocation, unitLocation) > FACTORY_CLEARANCE_DISTANCE

			if isFarFromFactory then
				tryActivateWait(target)
			end

			return
		end

		-- Become available once unloaded
		if transportState[transportID] == transport_states.unloaded then
			transportState[transportID] = transport_states.idle
			activeTransportToUnit[transportID] = nil
			return
		end

		-- Check if unit has left transport
		-- TODO: In order to support transports with capacity > 1, we need to add logic for the
		-- transport to keep waiting until it sees a unit that it can't pick up.
		if cargoCount == 0 and transportState[transportID] == transport_states.loaded then
			transportState[transportID] = transport_states.unloaded
			Spring.GiveOrderToUnit(transportID, CMD.GUARD, transportToFactory[transportID], CMD.OPT_SHIFT) -- go back to base
			tryDeactivateWait(target)
			return
		end

		-- The transport wants to pick up the unit. If the unit is waiting, go ahead and pick it up.
		if transportState[transportID] == transport_states.approaching then
			if isWaiting(target) then
				transportState[transportID] = transport_states.picking_up
				Spring.GiveOrderToUnit(transportID, CMD.LOAD_UNITS, target, CMD.OPT_RIGHT) --Load Unit
			end

			local factoryLocation = { Spring.GetUnitPosition(transportToFactory[transportID]) }
			local unitLocation = { Spring.GetUnitPosition(target) }
			local isFarFromFactory = distance(factoryLocation, unitLocation) > FACTORY_CLEARANCE_DISTANCE

			if isFarFromFactory then
				tryActivateWait(target)
			end

			return
		end
	end
end

function widget:GameFrame(frame)
	if frame % POLLING_RATE ~= 0 then
		return
	end

	for transportID, target in pairs(activeTransportToUnit) do
		handleTransport(transportID, target)
	end

	-- Check if any pending (shift-queued) factory guards have reached the front of the queue
	for transportID, factoryID in pairs(pendingGuardTransports) do
		if not IsUnitAlive(transportID) or not IsUnitAlive(factoryID) then
			pendingGuardTransports[transportID] = nil
		else
			local cmdID, _, _, cmdTarget = spGetUnitCurrentCommand(transportID, 1)
			if cmdID == CMD.GUARD and isFactory(cmdTarget) then
				-- Guard reached front of queue - activate
				pendingGuardTransports[transportID] = nil
				activateTransportGuard(transportID, cmdTarget)
			elseif cmdID == nil then
				-- Queue is empty, guard was cancelled
				pendingGuardTransports[transportID] = nil
			end
		end
	end
end

local function inactivateTransport(unitID)
	local guardedFactory = transportToFactory[unitID]
	if guardedFactory then
		if factoryToGuardingTransports[guardedFactory] then
			factoryToGuardingTransports[guardedFactory][unitID] = nil
		end
	end

	local unitWaitingForPickup = activeTransportToUnit[unitID]
	if unitWaitingForPickup ~= nil then
		tryDeactivateWait(unitWaitingForPickup)
		transportToFactory[unitWaitingForPickup] = nil
		activeTransportToUnit[unitID] = nil
	end
end

local function canTransport(transportID, unitID)
	local udef = Spring.GetUnitDefID(unitID)
	local tdef = Spring.GetUnitDefID(transportID)

	if not udef or not tdef then
		return false
	end

	local uDefObj = cachedUnitDefs[udef]
	local tDefObj = cachedUnitDefs[tdef]

	-- tractor beam transports go by free seats
	local TransportAPI = WG.TransportAPI
	if TransportUI.isPassengerBusy(TransportAPI, unitID) then
		return false
	end
	if TransportAPI and TransportAPI.IsTractorTransport(transportID) then
		if uDefObj.cantBeTransported then
			return false
		end
		local cargo, projectedSeats = TransportAPI.GetExpectedCargo(transportID)
		if not cargo or not projectedSeats then
			return false
		end
		local usedSeats = Spring.GetUnitRulesParam(transportID, "transporterUsedSeats") or 0
		return TransportAPI.CanPassengerFitInTransporter(transportID, unitID, projectedSeats - usedSeats)
	end

	if uDefObj.xsize > tDefObj.transportSize * Game.footprintScale then
		return false
	end

	local trans = Spring.GetUnitIsTransporting(transportID) -- capacity check
	if tDefObj.transportCapacity <= #trans then
		return false
	end

	if uDefObj.cantBeTransported then
		return false
	end

	local mass = 0 -- mass check
	for _, a in ipairs(trans) do
		local aDefID = Spring.GetUnitDefID(a)
		if aDefID then
			mass = mass + cachedUnitDefs[aDefID].mass
		end
	end
	mass = mass + uDefObj.mass

	if mass > tDefObj.transportMass then
		return false
	end

	return true
end

local function removePreDestinationMoveCommands(unitID, destination)
	local tags = {}
	if not destination then
		return
	end

	for i = 1, spGetUnitCommandCount(unitID), 1 do
		local cmdID, _, tag, targetX, targetY, targetZ = spGetUnitCurrentCommand(unitID, i)
		if cmdID == CMD.MOVE then
			local isSameMoveDestination = targetX == destination[1]
				and targetY == destination[2]
				and targetZ == destination[3]
			if not isSameMoveDestination then
				tags[#tags + 1] = tag
			else
				break
			end
		else
			break
		end
	end

	if tags[1] then
		spGiveOrderToUnit(unitID, CMD_REMOVE, tags)
	end
end

function widget:UnitFromFactory(unitID, unitDefID, unitTeam, factID, factDefID, userOrders)
	local createdUnitID = unitID
	if Spring.AreTeamsAllied(unitTeam, Spring.GetLocalTeamID()) then
		if isTransport(createdUnitID) then
			-- Handle case where transport is rallied to another lab
			local cmdID, _, _, targetUnitID = Spring.GetUnitCurrentCommand(createdUnitID, 1)
			if cmdID == nil or cmdID ~= CMD.GUARD then
				return
			end

			if isFactory(targetUnitID) then
				transportState[createdUnitID] = transport_states.idle
				registerTransport(createdUnitID, targetUnitID)
			end
		elseif factoryToGuardingTransports[factID] and next(factoryToGuardingTransports[factID]) then
			local destination = getValidRallyCommandDestination(createdUnitID)
			if destination == nil then
				return
			end

			if blacklistOrderedUnits and orderedUnitsBlacklist[createdUnitID] then
				return
			end

			local bestTransportID = -1
			local bestTransportTime = math.huge
			local unitDefID_created = Spring.GetUnitDefID(createdUnitID)
			local createdSpeed = unitDefID_created
					and cachedUnitDefs[unitDefID_created]
					and cachedUnitDefs[unitDefID_created].speed
				or 0

			for transportID, _ in pairs(factoryToGuardingTransports[factID]) do
				if
					transportState[transportID] == transport_states.idle and canTransport(transportID, createdUnitID)
				then
					local unitLocation = { Spring.GetUnitPosition(unitID) }
					local transportLocation = { Spring.GetUnitPosition(transportID) }

					local tDefID = Spring.GetUnitDefID(transportID)
					local tSpeed = tDefID and cachedUnitDefs[tDefID] and cachedUnitDefs[tDefID].speed or 0
					local pickupTime = timeToTarget(transportLocation, unitLocation, tSpeed)
					local transportTime = timeToTarget(unitLocation, destination, tSpeed)
					local walkingTime = timeToTarget(unitLocation, destination, createdSpeed)

					-- This also covers the case of builders guarding their factory
					if
						walkingTime > TRIVIAL_WALK_TIME
						and pickupTime < PICKUP_TIME_THRESHOLD
						and pickupTime + transportTime < walkingTime
					then
						if pickupTime + transportTime < bestTransportTime then
							bestTransportID = transportID
							bestTransportTime = pickupTime + transportTime
						end
					end
				end
			end

			if bestTransportID > -1 then
				transportState[bestTransportID] = transport_states.approaching

				local unitWaitDestination = { Spring.GetUnitPosition(createdUnitID) }
				Spring.GiveOrderToUnit(bestTransportID, CMD.MOVE, unitWaitDestination, CMD.OPT_RIGHT)
				Spring.GiveOrderToUnit(bestTransportID, CMD.GUARD, factID, CMD.OPT_SHIFT)

				activeTransportToUnit[bestTransportID] = createdUnitID
				unitToDestination[createdUnitID] = getValidRallyCommandDestination(createdUnitID)
				-- The engine issues an initial move command to every unit to make sure it clears the factory.
				-- We want get rid of that command before picking up. Otherwise, it'll get picked up
				-- and dropped off, and then proceed to walk back to the factory and then to the rally.
				-- In the interest of being future proof, we remove any move commands in the queue before
				-- the destination established above.
				removePreDestinationMoveCommands(createdUnitID, destination)
			end
		end
	end
end

function widget:UnitCommandNotify(unitID, cmdID, cmdParams, cmdOpts)
	-- Callin from formations widget. If we're ordering in formation, it's definitely not a guard order.
	if isTransport(unitID) and not cmdOpts.shift then
		inactivateTransport(unitID)
		pendingGuardTransports[unitID] = nil
	end
end

function widget:UnitCommand(unitID, unitDefID, unitTeam, cmdID, cmdParams, cmdOpts, cmdTag)
	if (cmdID == CMD_REMOVE or cmdID == CMD.STOP) and activeTransportToUnit[unitID] then
		inactivateTransport(unitID)
		pendingGuardTransports[unitID] = nil
	end
end

function widget:UnitCmdDone(unitID, unitDefID, unitTeam, cmdID, cmdParams, cmdOpts, cmdTag)
	local target = activeTransportToUnit[unitID]
	if
		transportState[unitID] ~= transport_states.picking_up
		or not isLoadCommand[cmdID]
		or cmdParams[1] ~= target
		or isCommandQueued(unitID, cmdTag)
		or not IsUnitAlive(target)
	then
		return
	end
	local state = getPassengerState(unitID, target)
	if state == nil or state > 0 then
		return
	end
	local api = WG.TransportAPI
	if api and api.GetUnitTransporter(target) == unitID then
		return
	end
	if Spring.GetUnitRulesParam(target, "inLoadAnim") == unitID then
		return
	end
	finishFailedPickup(unitID, target)
end

function widget:CommandNotify(cmdID, cmdParams, cmdOpts)
	if not cmdOpts or not cmdParams then
		return
	end

	local selectedUnits = Spring.GetSelectedUnits()

	for _, orderedUnit in ipairs(selectedUnits) do
		if isTransport(orderedUnit) then
			if cmdID == CMD.GUARD and isFactory(cmdParams[1]) then
				if cmdOpts.shift then
					pendingGuardTransports[orderedUnit] = cmdParams[1]
				else
					inactivateTransport(orderedUnit)
					pendingGuardTransports[orderedUnit] = nil
					activateTransportGuard(orderedUnit, cmdParams[1])
				end
			else
				if not cmdOpts.shift then
					inactivateTransport(orderedUnit)
					pendingGuardTransports[orderedUnit] = nil
				end
			end
		end
		orderedUnitsBlacklist[orderedUnit] = true
	end
end

local function inactivateFactory(unitID)
	for transportID in pairs(factoryToGuardingTransports[unitID]) do
		inactivateTransport(transportID)
	end

	factoryToGuardingTransports[unitID] = nil
end

function widget:UnitDestroyed(unitID, unitDefID, unitTeam, attackerID, attackerDefID, attackerTeam)
	if transportToFactory[unitID] then
		inactivateTransport(unitID)
	end

	pendingGuardTransports[unitID] = nil

	if factoryToGuardingTransports[unitID] then
		for transportID, factoryID in pairs(pendingGuardTransports) do
			if factoryID == unitID then
				pendingGuardTransports[transportID] = nil
			end
		end
		inactivateFactory(unitID)
	end
	orderedUnitsBlacklist[unitID] = nil
end
