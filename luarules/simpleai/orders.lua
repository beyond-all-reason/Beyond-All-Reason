-- orders.lua ------------------------------------------------------------------
-- Orders that every kind of unit gets: to a place, to a unit, to one of the team's own buildings. And what may be built.

---@param ai SimpleAIContext
return function(ai)
	local mapsizeX = Game.mapSizeX --[[@as number]]
	local mapsizeZ = Game.mapSizeZ --[[@as number]]
	local random = math.random
	local CMD_FIGHT = CMD.FIGHT
	local OPT_ALT = CMD.OPT_ALT
	local OPT_ALT_CTRL = OPT_ALT + CMD.OPT_CTRL
	local math_clamp = math.clamp

	local spGiveOrderToUnit = Spring.GiveOrderToUnit
	local spGetUnitDefID = Spring.GetUnitDefID
	local spGetUnitTeam = Spring.GetUnitTeam
	local spGetUnitPosition = Spring.GetUnitPosition

	local isBuilding, canResurrect = ai.isBuilding, ai.canResurrect
	local minGroundHeight, maxGroundHeight = ai.minGroundHeight, ai.maxGroundHeight

	local orderParams = { 0, 0, 0, 0 }
	local function GiveOrderAt(unitID, cmdID, x, y, z, param4, options)
		orderParams[1], orderParams[2], orderParams[3], orderParams[4] = x, y, z, param4
		spGiveOrderToUnit(unitID, cmdID, orderParams, options)
	end

	local function RandomOwnBuilding(tries)
		local slotUnits, slotTeamID = ai.slotUnits, ai.slotTeamID
		for _ = 1, tries do
			local targetUnit = slotUnits[random(1, #slotUnits)]
			local targetDefID = spGetUnitDefID(targetUnit)
			if targetDefID and isBuilding[targetDefID] and spGetUnitTeam(targetUnit) == slotTeamID then
				return targetUnit
			end
		end
		return nil
	end

	-- Stays on the map, as the engine refuses orders outside of it.
	-- ALT makes builders resurrect wrecks, but other units keep shooting at paralysed targets with it.
	function ai.FightTowards(unitID, unitDefID, targetUnit)
		local x, y, z = spGetUnitPosition(targetUnit)
		x = math_clamp(x + random(-100, 100), 0, mapsizeX - 1)
		z = math_clamp(z + random(-100, 100), 0, mapsizeZ - 1)
		GiveOrderAt(unitID, CMD_FIGHT, x, y, z, nil, canResurrect[unitDefID] and OPT_ALT_CTRL or 0)
	end

	function ai.FitsDepth(unitDefID, groundHeight)
		return groundHeight >= minGroundHeight[unitDefID] and groundHeight <= maxGroundHeight[unitDefID]
	end

	-- For the team whose slot it is.
	function ai.IsAllowed(optionDefID, builderDefID)
		local buildBlocking = GG.BuildBlocking
		return not (buildBlocking and buildBlocking.IsUnitBlocked(optionDefID, ai.slotTeamID, builderDefID))
	end

	ai.GiveOrderAt = GiveOrderAt
	ai.RandomOwnBuilding = RandomOwnBuilding
end
