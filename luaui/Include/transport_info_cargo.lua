---@param cargo TransportCargoRecord[]
---@param claims integer[]?
---@param seats integer
---@param passengerSize fun(passengerID: integer): number?
---@return { unitID: integer, state: integer, first: boolean }[]
local function buildSlots(cargo, claims, seats, passengerSize)
	local slots, seen = {}, {}
	local unknownCargoSize = false

	local function add(passengerID, state)
		if seen[passengerID] then
			return
		end
		seen[passengerID] = true
		local size = passengerSize(passengerID)
		if not size or size <= 0 then
			if state ~= 0 then
				unknownCargoSize = true
			end
			return
		end
		if state == 0 and (unknownCargoSize or #slots + size > seats) then
			return
		end
		for i = 1, size do
			if #slots == seats then
				break
			end
			slots[#slots + 1] = { unitID = passengerID, state = state, first = i == 1 }
		end
	end

	for i = 1, #cargo do
		add(cargo[i].passengerID, cargo[i].state)
	end
	if claims then
		for i = 1, #claims do
			add(claims[i], 0)
		end
	end
	return slots
end

return buildSlots
