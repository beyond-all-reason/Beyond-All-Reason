-- wrecks.lua ------------------------------------------------------------------
-- Where the wrecks lie, which field is worth the walk, and which unit goes to it.
--  - A field is a cell of the map (see sight.lua) with enough metal in its wrecks. The game shows every wreck to every
--    player, so all teams share what is noted here.
--  - One cell is read per frame, so a large map takes half a minute. A cell is read again before a unit is sent there.

---@param ai SimpleAIContext
return function(ai)
	local LEAST_METAL = 100 -- of a field
	local COUNTED_METAL = 600 -- at most: the rest does not make a longer walk worth it
	local LEAST_GAIN = 3 -- metal per second, from the start of the walk to the end of the work
	local WORK_PER_METAL = 6 -- of a wreck, the reclaim time that the engine gives it
	-- So many features of a list, or cells looked through for the best field, take as long as one more engine query.
	local FEATURES_PER_QUERY, CELLS_PER_QUERY = 10, 200
	local MAX_CHOICES = 4 -- of one search, as wrecks can be gone since their cell was read

	-- A unit that asks again so soon after its claim failed at the field when that lost no metal and it came no closer. It
	-- avoids the field for a while: cliffs can be in the way, which the test of reach does not know. One that came closer
	-- may have been called away, or its way is longer than the straight line.
	local MEMORY_FRAMES, CAME_CLOSER, AVOID_FRAMES = 600, 100, 5400

	local CELLS = ai.CELLS
	local CELL_COUNT = CELLS.COLUMNS * CELLS.ROWS
	local min, distance2d = math.min, math.distance2d
	local RESURRECT_OPTIONS = CMD.OPT_ALT + CMD.OPT_CTRL -- see FightTowards

	local spGetFeaturesInRectangle = Spring.GetFeaturesInRectangle
	local spGetFeatureDefID = Spring.GetFeatureDefID
	local spGetFeatureResources = Spring.GetFeatureResources
	local spGetFeaturePosition = Spring.GetFeaturePosition
	local spGetUnitPosition = Spring.GetUnitPosition
	local spGetUnitTeam = Spring.GetUnitTeam
	local spGetUnitCommandCount = Spring.GetUnitCommandCount
	local spGetUnitIsBeingBuilt = Spring.GetUnitIsBeingBuilt

	local allyTeamOf, mainFactory, isCommander = ai.allyTeamOf, ai.mainFactory, ai.isCommander
	local levelOf, GiveOrderAt = ai.levelOf, ai.GiveOrderAt
	local commanderHome, commanderStart = ai.commanderHome, ai.commanderStart
	local canFly, standsOnLand, standsOnWater = ai.canFly, ai.standsOnLand, ai.standsOnWater
	local CellCentre, IsReachable, IsFieldOpen = ai.CellCentre, ai.IsReachable, ai.IsFieldOpen

	-- Trees and rocks do not come from a unit.
	local isWreck = {} ---@type table<integer, true?> by featureDefID
	for featureDefID, featureDef in pairs(FeatureDefs) do
		local isFromUnit = featureDef.customParams.fromunit and featureDef.reclaimable and featureDef.metal > 0
		isWreck[featureDefID] = isFromUnit or nil
	end

	-- By cell, nil for a cell that is no field: the metal of its wrecks, and the place of the richest one.
	local fieldMetal, fieldX, fieldZ = {}, {}, {} ---@type table<integer, number?>, table<integer, number>, table<integer, number>
	local lastCell = 0 -- that StepWrecks read

	-- A claim is the number of the cell and of the ally team in one, as only allies leave each other's fields alone.
	local claimant = {} ---@type table<integer, integer?> claim -> unitID
	local claimOf = {} ---@type table<integer, integer?> by unitID
	-- By unitID. They stay when a unit is gone, and no longer count when their frames are over. The metal and the distance
	-- are those at the start of the claim.
	local lastClaims = {} ---@type table<integer, { cell: integer, metal: number, distance: number, ended: number }?>
	local avoidedUntil = {} ---@type table<integer, table<integer, integer?>?> unitID -> cell -> frame

	local function ReadCell(cell)
		local x, z = CellCentre(cell)
		local half = CELLS.SIZE / 2
		local features = spGetFeaturesInRectangle(x - half, z - half, x + half, z + half)
		ai.queriesLeft = ai.queriesLeft - 1 - #features / FEATURES_PER_QUERY
		local metal, most, richest = 0, 0, nil ---@type number, number, integer?
		for i = 1, #features do
			local featureID = features[i]
			if isWreck[spGetFeatureDefID(featureID)] then
				local left = spGetFeatureResources(featureID) or 0
				metal = metal + left
				if left > most then
					most, richest = left, featureID
				end
			end
		end
		if richest and metal >= LEAST_METAL then
			local richestX, _, richestZ = spGetFeaturePosition(richest)
			fieldMetal[cell], fieldX[cell], fieldZ[cell] = metal, richestX, richestZ
		else
			fieldMetal[cell] = nil
		end
	end

	function ai.StepWrecks()
		lastCell = lastCell % CELL_COUNT + 1
		ReadCell(lastCell)
	end

	-- Metal per second out of wrecks: what the engine gives, and what unit_reclaim_fix.lua adds to it in every frame.
	local isReworked = Spring.GetModOptions().proposed_unit_reworks == true
	local function ReclaimRate(unitDef)
		local speed = unitDef.reclaimSpeed
		return (isReworked and 0.8 * speed + 132 or 1.05 * speed + 135) / WORK_PER_METAL
	end

	-- The ground on which it can go, for the test of reach.
	---@return SimpleAIGround
	local function GroundOf(unitDefID)
		if canFly[unitDefID] then
			return "air"
		elseif standsOnLand[unitDefID] then
			return standsOnWater[unitDefID] and "both" or "land"
		end
		return "water"
	end

	-- From where the range counts. A commander stays near its home, which is not where the factory is after a retreat.
	local function RangeCentre(teamID, unitDefID)
		local factoryID = mainFactory[teamID]
		if isCommander[unitDefID] and commanderHome[teamID] then
			return commanderHome[teamID].x, commanderHome[teamID].z
		elseif factoryID then
			local x, _, z = spGetUnitPosition(factoryID)
			return x, z
		end
		local start = commanderStart[teamID] or ai.BaseOf(teamID)
		return start.x, start.z
	end

	local function HasFailed(unitID, cell, distance)
		local last, metal = lastClaims[unitID], fieldMetal[cell] or 0
		return last ~= nil
			and last.cell == cell
			and ai.slotFrame - last.ended <= MEMORY_FRAMES
			and metal >= last.metal
			and distance > last.distance - CAME_CLOSER
	end

	-- The field with the most metal per second for this unit: its place and cell, or nothing when none is worth it.
	function ai.BestField(teamID, unitID, unitDefID, range)
		local x, _, z = spGetUnitPosition(unitID)
		---@cast x number
		---@cast z number
		local centreX, centreZ = RangeCentre(teamID, unitDefID)
		local unitDef = UnitDefs[unitDefID] ---@type table
		local speed = unitDef.speed --[[@as number]]
		local reclaimRate, ground = ReclaimRate(unitDef), GroundOf(unitDefID)
		local firstClaim = allyTeamOf[teamID] * CELL_COUNT
		avoidedUntil[unitID] = avoidedUntil[unitID] or {}
		local avoided = avoidedUntil[unitID]
		local chosen ---@type integer? the field that was read last

		for _ = 1, MAX_CHOICES do
			ai.queriesLeft = ai.queriesLeft - CELL_COUNT / CELLS_PER_QUERY
			local best, bestGain = nil, 0 ---@type integer?, number
			for cell = 1, CELL_COUNT do
				local metal = fieldMetal[cell]
				if metal and distance2d(centreX, centreZ, fieldX[cell], fieldZ[cell]) <= range then
					metal = min(metal, COUNTED_METAL)
					local placeX, placeZ = fieldX[cell], fieldZ[cell]
					local seconds = distance2d(x, z, placeX, placeZ) / speed + metal / reclaimRate
					local gain = metal / seconds
					if
						gain >= LEAST_GAIN
						and gain > bestGain
						and (claimant[firstClaim + cell] or unitID) == unitID
						and (avoided[cell] or 0) <= ai.slotFrame
						and IsReachable(ground, x, z, placeX, placeZ)
						and IsFieldOpen(teamID, placeX, placeZ)
					then
						best, bestGain = cell, gain
					end
				end
			end
			if not best then
				return
			elseif best == chosen then
				return fieldX[best], fieldZ[best], best
			end
			chosen = best
			ReadCell(best)
			if HasFailed(unitID, best, distance2d(x, z, fieldX[best], fieldZ[best])) then
				avoided[best] = ai.slotFrame + AVOID_FRAMES
			end
		end
	end

	function ai.ReleaseField(unitID)
		local claim, last = claimOf[unitID], lastClaims[unitID]
		if claim and last then
			claimant[claim], claimOf[unitID] = nil, nil
			last.ended = ai.slotFrame
		end
	end

	-- For a cell that BestField just gave this unit.
	function ai.ClaimField(unitID, cell)
		ai.ReleaseField(unitID)
		local teamID = spGetUnitTeam(unitID) --[[@as integer]]
		local claim = allyTeamOf[teamID] * CELL_COUNT + cell --[[@as integer]]
		claimant[claim], claimOf[unitID] = unitID, claim
		local x, _, z = spGetUnitPosition(unitID)
		---@cast x number
		---@cast z number
		local distance = distance2d(x, z, fieldX[cell], fieldZ[cell])
		lastClaims[unitID] = { cell = cell, metal = fieldMetal[cell] or 0, distance = distance, ended = math.huge }
	end

	-- For a unit that is stuck on the way to its field or at it. Nobody asks for this yet.
	function ai.AvoidField() end

	-- In the fields that resurrection bots of the team may go to, divided among the teams that share them. None yet.
	function ai.FieldMetal()
		return 0
	end

	-- A resurrection bot walks away from armed enemies like a constructor, and goes to the best field when it is idle.
	-- Returns whether it may stand idle now. Otherwise it gets the order of other idle support units.
	function ai.VisitResurrector(unitID, unitDefID, teamID)
		local level = levelOf[teamID]
		if level.harvest <= 0 or spGetUnitIsBeingBuilt(unitID) then
			return false
		end
		ai.DefendConstructor(unitID)
		if spGetUnitCommandCount(unitID) > 0 then
			return false
		end
		ai.ReleaseField(unitID)
		local x, z, cell = ai.BestField(teamID, unitID, unitDefID, level.harvestRange)
		if x and z and cell then
			ai.ClaimField(unitID, cell)
			GiveOrderAt(unitID, CMD.FIGHT, x, Spring.GetGroundHeight(x, z), z, nil, RESURRECT_OPTIONS)
		end
		return false
	end
end
