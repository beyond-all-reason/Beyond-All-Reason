-- Distributes load targets between tractor beam transports (beta_tractorbeam modoption).
local TransportUI = VFS.Include("luaui/Include/transport_ui.lua")

local tableInsert = table.insert
local tableSort = table.sort

local spGetUnitRulesParam = Spring.GetUnitRulesParam
local spGetUnitTransporter = Spring.GetUnitTransporter

-- slot size → transport IDs with a slot of that size
local function createEmptyValidTransportsTable()
	local tab = {}
	for i = 0, 5 do
		tab[2 ^ i] = {}
	end
	return tab
end

--- @return table<number, number[]> Map of transportId -> array of passengerIds
local function distributeTargetsToTransports(TransportAPI, transports, targets, shifted)
	local validTransports = createEmptyValidTransportsTable()

	-- seats each transport already owes: a shift order goes behind its claims and queued loads, a plain one replaces them
	local queuedSizePerTransport = {}
	for _, transportUnitId in ipairs(transports) do
		queuedSizePerTransport[transportUnitId] = shifted and TransportAPI.GetPendingSeats(transportUnitId) or 0
	end

	-- 1: exclude already full transports
	-- 2: sort transports into seat sizes categories
	for _, transportUnitId in ipairs(transports) do
		if not TransportAPI.IsTransportFull(transportUnitId, queuedSizePerTransport[transportUnitId]) then
			for i = 0, 5 do
				local slotSize = 2 ^ i
				if spGetUnitRulesParam(transportUnitId, "transporterHasSlotOfSize" .. slotSize) then
					tableInsert(validTransports[slotSize], transportUnitId)
				end
			end
		end
	end
	-- 3. Match passengers to transport types
	local passengersData = {} ---@type {id: number, size: number, matchingTransports: number[]}[]
	for _, targetId in ipairs(targets) do
		local passengerSize = TransportAPI.GetPassengerSize(targetId)
		local data = {
			id = targetId,
			size = passengerSize,
			matchingTransports = validTransports[passengerSize] or {},
		}
		tableInsert(passengersData, data)
	end
	tableSort(passengersData, function(a, b)
		return a.size > b.size
	end)

	-- 4. Distribute passengers between transports, starting with the biggest ones
	local passengerAssignments = {}
	for i = 1, #passengersData do
		local passengerData = passengersData[i]
		local passengerID = passengerData.id
		for _, transportID in ipairs(passengerData.matchingTransports) do
			local queuedSize = queuedSizePerTransport[transportID] or 0
			if TransportAPI.CanPassengerFitInTransporter(transportID, passengerID, queuedSize) then
				passengerAssignments[transportID] = passengerAssignments[transportID] or {}
				tableInsert(passengerAssignments[transportID], passengerID)
				queuedSizePerTransport[transportID] = queuedSize + passengerData.size
				break
			end
		end
	end

	return passengerAssignments
end

---@param selectedUnits integer[]
---@param targets integer[]
---@param shifted boolean? the loads go behind the current queue
---@return table<number, number[]> passengerAssignments Map of transportId -> array of passengerIds
return function(selectedUnits, targets, shifted)
	local TransportAPI = WG.TransportAPI
	local transports = TransportAPI and TransportUI.tractorTransports(TransportAPI, selectedUnits) or {}
	if #transports == 0 then
		return {}
	end
	-- skip units already aboard, being lifted, claimed, or queued by these transports;
	-- a plain order frees the selected transports' own claims
	local isSelectedTransport, queuedLoad = {}, {}
	for _, transportId in ipairs(transports) do
		isSelectedTransport[transportId] = true
		if shifted then
			for _, passengerId in ipairs(TransportAPI.GetExpectedCargo(transportId)) do
				queuedLoad[passengerId] = true
			end
		end
	end
	local freeTargets = {}
	for _, targetId in ipairs(targets) do
		local owner = spGetUnitRulesParam(targetId, "transportClaimedBy") or 0
		local aboard = spGetUnitTransporter(targetId) ~= nil
		local lifting = (spGetUnitRulesParam(targetId, "inLoadAnim") or 0) > 0
		local claimedElsewhere = owner ~= 0 and (shifted or not isSelectedTransport[owner])
		if not (aboard or lifting or claimedElsewhere or queuedLoad[targetId]) then
			freeTargets[#freeTargets + 1] = targetId
		end
	end
	return distributeTargetsToTransports(TransportAPI, transports, freeTargets, shifted)
end
