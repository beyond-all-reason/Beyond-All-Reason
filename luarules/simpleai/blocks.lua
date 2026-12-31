-- blocks.lua ------------------------------------------------------------------
-- Buildings of one type side by side: the blocks of a team, team.blocks, and their free places, the slots. defs.lua tells
-- which types have blocks, places.lua finds the room for a new one and keeps other buildings out of those that are not full.

---@param ai SimpleAIContext
return function(ai)
	local REACH = 1000 -- to the middle of a block; a builder further away from all of them begins another one

	local floor, distance2d = math.floor, math.distance2d

	local spGetUnitPosition = Spring.GetUnitPosition
	local spGetUnitsInRectangle = Spring.GetUnitsInRectangle

	local teams, sites, mainFactory = ai.teams, ai.sites, ai.mainFactory
	local blockOf, isNanoTurret, IsNearHome = ai.blockOf, ai.isNanoTurret, ai.IsNearHome

	-- Slots count from 1, row by row.
	local function SlotOf(block, number)
		local halfX, halfZ = block.halfX / block.columns, block.halfZ / block.rows
		local column, row = (number - 1) % block.columns, floor((number - 1) / block.columns)
		local x = block.x - block.halfX + (2 * column + 1) * halfX
		local z = block.z - block.halfZ + (2 * row + 1) * halfZ
		return { block = block, number = number, x = x, z = z, halfX = halfX, halfZ = halfZ }
	end

	-- By number, those in which a building stands or is under construction.
	local function TakenSlots(block)
		local left, top, taken = block.x - block.halfX, block.z - block.halfZ, {}
		local units = spGetUnitsInRectangle(left, top, block.x + block.halfX, block.z + block.halfZ)
		ai.queriesLeft = ai.queriesLeft - 1
		for i = 1, #units do
			local site = sites[units[i]]
			if site and site.allyTeamID == ai.allyTeamOf[ai.slotTeamID] then -- an enemy's may be unseen
				local column = floor((site.x - left) * block.columns / (2 * block.halfX))
				local row = floor((site.z - top) * block.rows / (2 * block.halfZ))
				taken[row * block.columns + column + 1] = true
			end
		end
		return taken
	end

	-- The slot nearest to the builder in which it can place the building, nil when there is none. IsOpen tells whether a slot
	-- is free of plans and lanes and on the builder's side of the shore. HasGap tells whether it still has its gap to what
	-- was built beside the block. All free slots are asked for that at once, as the first use renews the block.
	function ai.BlockPlace(unitID, unitDefID, home, IsOpen, HasGap)
		local teamID = ai.slotTeamID --[[@as integer]]
		local x, _, z = spGetUnitPosition(unitID)
		---@cast x number
		-- A turret for construction is of use only near the factory, wherever its builder is.
		local factorySite = isNanoTurret[unitDefID] and sites[mainFactory[teamID]]
		if factorySite then
			x, z = factorySite.x, factorySite.z
		end
		local slots = {}
		for _, block in ipairs(teams[teamID].blocks) do
			if block.defID == unitDefID and distance2d(x, z, block.x, block.z) <= REACH then
				local taken = TakenSlots(block)
				block.isFull = true
				for number = 1, block.columns * block.rows do
					local slot = not (taken[number] or block.unusable[number]) and SlotOf(block, number)
					if slot and not HasGap(slot) then
						block.unusable[number] = true
					elseif slot then
						block.isFull = false
						if (not home or IsNearHome(home, slot.x, slot.z)) and IsOpen(slot) then
							slot.distance = distance2d(x, z, slot.x, slot.z)
							slots[#slots + 1] = slot
						end
					end
				end
			end
		end
		table.sort(slots, function(a, b) -- the same list always gives the same order, also of two as far away
			return a.distance < b.distance
		end)
		for _, slot in ipairs(slots) do
			local isFree, isOnWreck = ai.Fits(unitDefID, slot.x, slot.z, slot.block.facing)
			if isFree then
				slot.block.usedAt = ai.slotFrame
				return slot.x, slot.z, slot.block.facing
			end
			slot.block.unusable[slot.number] = not isOnWreck or nil -- somebody can reclaim the wreck
		end
	end

	-- Keeps a rectangle, given by its centre, for the team's buildings of the type.
	function ai.StartBlock(teamID, unitDefID, x, z, facing)
		local shape = blockOf[unitDefID] ---@type any
		local block = ai.NewSite(unitDefID, x, z, facing) --[[@as SimpleAIBlock]]
		local isTurned = facing % 2 == 1
		block.columns = isTurned and shape.rows or shape.columns
		block.rows = isTurned and shape.columns or shape.rows
		block.halfX, block.halfZ = block.halfX * block.columns, block.halfZ * block.rows
		block.defID, block.facing, block.unusable, block.usedAt = unitDefID, facing, {}, ai.slotFrame
		table.insert(teams[teamID].blocks, block)
	end
end
