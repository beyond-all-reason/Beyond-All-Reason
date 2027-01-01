-- wrecks.lua ------------------------------------------------------------------
-- Where the wrecks lie, which field is worth the walk, and which unit goes to it.
--  - A field is a cell of the map (see sight.lua) with enough metal in its wrecks. The game shows every wreck to every
--    player, so all teams share what is noted here.
--  - One cell is read per frame, so a large map takes half a minute. A cell is read again before a unit is sent there.
--  - A rich field with reclaimers near it is also a target for an army, which holds it while they work, see waves.lua.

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

	-- Resurrection bots. How far they go is the dial botRange, 0 = they only repair.
	local BOT = {
		HALF = 0.5, -- share of the storage: they reclaim below that much metal, and resurrect above it with as much energy
		FULL = 0.8, -- share of the metal storage above which they stop reclaiming
		RADIUS = 400, -- of the work at a field
		WORK_FRAMES = 900, -- at a field, from when the bot should arrive
		WON_RANGE = 700, -- from where its wave won a fight, of the fields that a bot which follows it goes to
	}

	-- What an army takes for its reclaimers: METAL in a cell and those around it, with so many free RECLAIMERS that can be
	-- there within SECONDS. It holds the field until less than LEFT is there.
	local OBJECTIVE = { METAL = 1000, LEFT = 300, RECLAIMERS = 2, SECONDS = 30 }

	local CELLS = ai.CELLS
	local CELL_COUNT = CELLS.COLUMNS * CELLS.ROWS
	local min, max, floor, distance2d = math.min, math.max, math.floor, math.distance2d
	local CMD_RECLAIM, CMD_RESURRECT, CMD_REPAIR = CMD.RECLAIM, CMD.RESURRECT, CMD.REPAIR
	local OPT_CTRL, OPT_SHIFT, OPT_META = CMD.OPT_CTRL, CMD.OPT_SHIFT, CMD.OPT_META

	local spGetFeaturesInRectangle = Spring.GetFeaturesInRectangle
	local spGetFeatureDefID = Spring.GetFeatureDefID
	local spGetFeatureResources = Spring.GetFeatureResources
	local spGetFeaturePosition = Spring.GetFeaturePosition
	local spGetUnitPosition = Spring.GetUnitPosition
	local spGetUnitTeam = Spring.GetUnitTeam
	local spGetUnitCommandCount = Spring.GetUnitCommandCount
	local spGetUnitIsBeingBuilt = Spring.GetUnitIsBeingBuilt
	local spGetUnitCurrentCommand = Spring.GetUnitCurrentCommand
	local spGetUnitWorkerTask = Spring.GetUnitWorkerTask
	local spGetGroundHeight = Spring.GetGroundHeight
	local spGetTeamResources = Spring.GetTeamResources

	local allyTeamOf, mainFactory, isCommander = ai.allyTeamOf, ai.mainFactory, ai.isCommander
	local SimpleAITeamIDs, teams, sites, areaWorkEnds = ai.SimpleAITeamIDs, ai.teams, ai.sites, ai.areaWorkEnds
	local levelOf, GiveOrderAt = ai.levelOf, ai.GiveOrderAt
	local commanderHome, commanderStart, menders = ai.commanderHome, ai.commanderStart, ai.menders
	local CellCentre, IsReachable, IsFieldOpen = ai.CellCentre, ai.IsReachable, ai.IsFieldOpen
	local IsClosed, heldFields = ai.IsClosed, ai.heldFields

	-- Trees and rocks do not come from a unit.
	local isWreck = {} ---@type table<integer, true?> by featureDefID
	for featureDefID, featureDef in pairs(FeatureDefs) do
		local isFromUnit = featureDef.customParams.fromunit and featureDef.reclaimable and featureDef.metal > 0
		isWreck[featureDefID] = isFromUnit or nil
	end

	-- By cell, nil for a cell that is no field: the metal of its wrecks, and the place of the richest one.
	local fieldMetal, fieldX, fieldZ = {}, {}, {} ---@type table<integer, number?>, table<integer, number>, table<integer, number>
	local lastCell = 0 -- that StepWrecks read
	-- By teamID, the metal of the fields that its bots may go to: as of the last reading of the whole map, and so far in
	-- the present one.
	local openMetal, countedMetal = {}, {} ---@type table<integer, number?>, table<integer, number?>

	-- A claim is the number of the cell and of the ally team in one, as only allies leave each other's fields alone.
	local claimant = {} ---@type table<integer, integer?> claim -> unitID
	local helper = {} ---@type table<integer, integer?> the same of a second unit, only where a wave holds the field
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

	-- Only a team with a factory can build bots.
	local function CountField(cell)
		local metal, x, z = fieldMetal[cell], fieldX[cell], fieldZ[cell]
		if not metal then
			return
		end
		for _, teamID in ipairs(SimpleAITeamIDs) do
			local factoryID, range = mainFactory[teamID], levelOf[teamID].botRange
			local site = factoryID and sites[factoryID]
			if site and distance2d(site.x, site.z, x, z) <= range and IsFieldOpen(teamID, x, z) then
				countedMetal[teamID] = (countedMetal[teamID] or 0) + metal
			end
		end
	end

	-- The metal in a cell and those around it, and the richest one of them, the lowest in a tie.
	---@return number
	---@return integer?
	local function MetalAround(cell)
		local column = (cell - 1) % CELLS.COLUMNS
		local metal, most, richest = 0, 0, nil ---@type number, number, integer?
		for rowStart = cell - CELLS.COLUMNS, cell + CELLS.COLUMNS, CELLS.COLUMNS do
			for other = rowStart - (column > 0 and 1 or 0), rowStart + (column < CELLS.COLUMNS - 1 and 1 or 0) do
				local here = fieldMetal[other] or 0
				metal = metal + here
				if here > most then
					most, richest = here, other
				end
			end
		end
		return metal, richest
	end

	local richCells = {} ---@type integer[] the richest one of each rich field, as of the last reading of the whole map
	local function ListRichCells()
		richCells = {}
		local isWanted = false
		for _, teamID in ipairs(SimpleAITeamIDs) do
			isWanted = isWanted or levelOf[teamID].fieldWorth > 0
		end
		for cell = 1, isWanted and CELL_COUNT or 0 do
			if fieldMetal[cell] then
				local metal, richest = MetalAround(cell)
				richCells[#richCells + 1] = metal >= OBJECTIVE.METAL and richest == cell and cell or nil
			end
		end
	end

	function ai.StepWrecks()
		lastCell = lastCell % CELL_COUNT + 1
		if lastCell == 1 then
			openMetal, countedMetal = countedMetal, {}
			ListRichCells()
		end
		ReadCell(lastCell)
		CountField(lastCell)
	end

	-- The teams of a side see the same fields, so each one gets an equal share.
	function ai.FieldMetal(teamID)
		local sharers = 0
		for _, otherID in ipairs(SimpleAITeamIDs) do
			local level = levelOf[otherID]
			local hasBots = level.botRange > 0 and level.bots > 0 and teams[otherID].factories > 0
			sharers = sharers + (hasBots and allyTeamOf[otherID] == allyTeamOf[teamID] and 1 or 0)
		end
		return (openMetal[teamID] or 0) / max(sharers, 1)
	end

	local reclaimerDefIDs = {} ---@type integer[]
	for unitDefID in pairs(UnitDefs) do
		if (ai.canResurrect[unitDefID] or ai.isConstructor[unitDefID]) and not isCommander[unitDefID] then
			reclaimerDefIDs[#reclaimerDefIDs + 1] = unitDefID
		end
	end
	table.sort(reclaimerDefIDs)

	local function AreNear(cell, other)
		local columns = math.abs((cell - 1) % CELLS.COLUMNS - (other - 1) % CELLS.COLUMNS)
		local rows = math.abs(floor((cell - 1) / CELLS.COLUMNS) - floor((other - 1) / CELLS.COLUMNS))
		return columns <= 1 and rows <= 1
	end

	-- Those of the side that go for wrecks and build nothing, and the field that they have.
	---@return { x: number, z: number, defID: integer, cell: integer? }[]
	local function FreeReclaimers(allyTeamID)
		local free = {}
		for _, teamID in ipairs(SimpleAITeamIDs) do
			local units = allyTeamOf[teamID] == allyTeamID and Spring.GetTeamUnitsByDefs(teamID, reclaimerDefIDs) or {}
			ai.queriesLeft = ai.queriesLeft - 1
			for i = 1, #units do
				local unitID = units[i] --[[@as integer]]
				local unitDefID = Spring.GetUnitDefID(unitID) --[[@as integer]]
				local isBot, mayGo = ai.canResurrect[unitDefID], nil ---@type any, any
				if isBot then
					mayGo = levelOf[teamID].botRange > 0 and not menders[unitID]
				else
					mayGo = levelOf[teamID].harvest > 0
				end
				local isFree = areaWorkEnds[unitID] or spGetUnitCommandCount(unitID) == 0
				if mayGo and isFree and not spGetUnitIsBeingBuilt(unitID) then
					local x, _, z = spGetUnitPosition(unitID)
					local cell = claimOf[unitID] and claimOf[unitID] - allyTeamID * CELL_COUNT
					free[#free + 1] = { x = x, z = z, defID = unitDefID, cell = cell }
				end
			end
		end
		return free
	end

	-- Whether enough of them can be at the place in time.
	local function HasReclaimers(free, teamID, cell, x, z)
		local count = 0
		for _, unit in ipairs(free) do
			local isNear = distance2d(unit.x, unit.z, x, z) <= OBJECTIVE.SECONDS * ai.speedOf[unit.defID]
			isNear = isNear and (not unit.cell or AreNear(unit.cell, cell))
			local canGo = isNear and IsReachable(ai.GroundOf(unit.defID), unit.x, unit.z, x, z)
			count = count + (canGo and not IsClosed(teamID, unit.defID, x, z) and 1 or 0)
		end
		return count >= OBJECTIVE.RECLAIMERS
	end

	-- Once in each turn. Also the fields that a wave of the side has taken, as long as enough is left of them.
	local noObjectives = {} ---@type SimpleAIFieldObjective[]
	local objectivesOf = {} ---@type table<integer, { frame: integer, fields: SimpleAIFieldObjective[] }?> by teamID
	function ai.FieldObjectives(teamID)
		local last, held = objectivesOf[teamID], heldFields[allyTeamOf[teamID]]
		if levelOf[teamID].fieldWorth <= 0 then
			return noObjectives
		elseif last and last.frame == ai.slotFrame then
			return last.fields
		end
		local fields, cells = {}, table.shallowCopy(richCells)
		for cell, wave in pairs(held) do -- sorted below
			if wave.count == 0 then -- lost with its team, or released
				held[cell] = nil
			elseif not table.contains(richCells, cell) then
				cells[#cells + 1] = cell
			end
		end
		table.sort(cells)
		local free ---@type { x: number, z: number, defID: integer, cell: integer? }[]?
		for _, cell in ipairs(cells) do
			local metal, x, z = MetalAround(cell), fieldX[cell], fieldZ[cell]
			local isWorthIt = held[cell] and metal >= OBJECTIVE.LEFT ---@type boolean?
			if not held[cell] and metal >= OBJECTIVE.METAL then
				free = free or FreeReclaimers(allyTeamOf[teamID])
				isWorthIt = HasReclaimers(free, teamID, cell, x, z)
			end
			if isWorthIt then
				fields[#fields + 1] = { x = x, z = z, cell = cell, metal = metal }
			end
		end
		objectivesOf[teamID] = { frame = ai.slotFrame, fields = fields }
		return fields
	end

	-- Whether a wave stands at the field or at one beside it.
	local function IsHeld(allyTeamID, cell)
		for heldCell, wave in pairs(heldFields[allyTeamID]) do -- the order does not matter
			if AreNear(heldCell, cell) and wave.state == "hold" and wave.count > 0 then
				return true
			end
		end
		return false
	end

	local function MayClaim(unitID, allyTeamID, cell)
		local claim = allyTeamID * CELL_COUNT + cell ---@type any
		local first, second = claimant[claim], helper[claim]
		return not first or first == unitID or second == unitID or (not second and IsHeld(allyTeamID, cell))
	end

	-- Metal per second out of wrecks: what the engine gives, and what unit_reclaim_fix.lua adds to it in every frame.
	local isReworked = Spring.GetModOptions().proposed_unit_reworks == true
	local function ReclaimRate(unitDef)
		local speed = unitDef.reclaimSpeed
		return (isReworked and 0.8 * speed + 132 or 1.05 * speed + 135) / WORK_PER_METAL
	end

	-- From where the range counts. A commander stays near its home, which is not where the factory is after a retreat.
	local function RangeCentre(teamID, unitDefID)
		local centre = isCommander[unitDefID] and commanderHome[teamID]
			or sites[mainFactory[teamID]]
			or commanderStart[teamID]
			or ai.BaseOf(teamID)
		return centre.x, centre.z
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
	---@return number?, number?, integer?
	local function FieldWithin(teamID, unitID, unitDefID, range, centreX, centreZ)
		local x, _, z = spGetUnitPosition(unitID)
		---@cast x number
		---@cast z number
		local unitDef = UnitDefs[unitDefID] ---@type table
		local speed = unitDef.speed --[[@as number]]
		local reclaimRate, ground = ReclaimRate(unitDef), ai.GroundOf(unitDefID)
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
						and MayClaim(unitID, allyTeamOf[teamID], cell)
						and (avoided[cell] or 0) <= ai.slotFrame
						and IsReachable(ground, x, z, placeX, placeZ)
						and not IsClosed(teamID, unitDefID, placeX, placeZ)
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

	function ai.BestField(teamID, unitID, unitDefID, range)
		return FieldWithin(teamID, unitID, unitDefID, range, RangeCentre(teamID, unitDefID))
	end

	function ai.ReleaseField(unitID)
		local claim, last = claimOf[unitID], lastClaims[unitID]
		if claim and last then
			if claimant[claim] == unitID then
				claimant[claim] = helper[claim]
			end
			helper[claim], claimOf[unitID] = nil, nil
			last.ended = ai.slotFrame
		end
	end

	-- For a cell that BestField just gave this unit.
	function ai.ClaimField(unitID, cell)
		ai.ReleaseField(unitID)
		local teamID = spGetUnitTeam(unitID) --[[@as integer]]
		local claim = allyTeamOf[teamID] * CELL_COUNT + cell --[[@as integer]]
		local claims = claimant[claim] and IsHeld(allyTeamOf[teamID], cell) and helper or claimant
		claims[claim], claimOf[unitID] = unitID, claim
		local x, _, z = spGetUnitPosition(unitID)
		---@cast x number
		---@cast z number
		local distance = distance2d(x, z, fieldX[cell], fieldZ[cell])
		lastClaims[unitID] = { cell = cell, metal = fieldMetal[cell] or 0, distance = distance, ended = math.huge }
	end

	-- For a unit that is stuck on the way to its field or at it, also one without a claim.
	function ai.AvoidField(unitID)
		local avoided, last = avoidedUntil[unitID], lastClaims[unitID]
		if claimOf[unitID] and avoided and last then
			avoided[last.cell] = ai.slotFrame + AVOID_FRAMES
			ai.ReleaseField(unitID)
		end
	end

	local function ShareOf(teamID, resource)
		local stock, storage = spGetTeamResources(teamID, resource)
		---@cast stock number
		---@cast storage number
		return stock / max(storage, 1)
	end

	-- Whether a bot goes on with its orders, or still rests without any. Only a bot at a field has a claim.
	local function IsBusy(unitID, teamID)
		local hasField, isOver = claimOf[unitID] ~= nil, ai.slotFrame >= (areaWorkEnds[unitID] or math.huge)
		if spGetUnitCommandCount(unitID) == 0 then
			return not hasField and areaWorkEnds[unitID] ~= nil and not isOver
		elseif not hasField then
			return not isOver
		elseif isOver then -- but not in the middle of a resurrection, after which it repairs the unit
			local task = spGetUnitWorkerTask(unitID)
			return task == CMD_RESURRECT or task == CMD_REPAIR
		end
		return spGetUnitCurrentCommand(unitID) ~= CMD_RECLAIM or ShareOf(teamID, "metal") <= BOT.FULL
	end

	-- Without ALT the orders below end when nothing is left to do.
	-- CTRL takes the metal before the trees. META leaves out wrecks that somebody began to reclaim: they would first be
	-- filled up again with the metal of the team.
	local function WorkAt(unitID, unitDefID, x, z, cell, isRich)
		ai.ClaimField(unitID, cell)
		local y = spGetGroundHeight(x, z)
		if isRich then
			GiveOrderAt(unitID, CMD_RESURRECT, x, y, z, BOT.RADIUS, OPT_META)
		end
		GiveOrderAt(unitID, CMD_RECLAIM, x, y, z, BOT.RADIUS, isRich and OPT_CTRL + OPT_SHIFT or OPT_CTRL)
		local claim = lastClaims[unitID] --[[@as { distance: number }]]
		local wayFrames = 30 * claim.distance / UnitDefs[unitDefID].speed
		areaWorkEnds[unitID] = ai.slotFrame + floor(wayFrames) + BOT.WORK_FRAMES
	end

	-- Whether a free bot is one of those that only repair. It becomes one while the team has fewer than it wants.
	local function IsMender(unitID, teamID)
		local wanted, others = ai.MendersWanted(teamID), 0
		if wanted > 0 then
			for otherID, ownerID in pairs(menders) do -- the order does not matter
				others = others + (ownerID == teamID and otherID ~= unitID and 1 or 0)
			end
		end
		menders[unitID] = others < wanted and teamID or nil
		return menders[unitID] ~= nil
	end

	-- A resurrection bot looks after itself like a constructor. When it is free it goes to the best field, and without one
	-- it repairs until it looks for one again.
	function ai.VisitResurrector(unitID, unitDefID, teamID)
		if spGetUnitIsBeingBuilt(unitID) then
			return
		end
		ai.ReleaseStuckBuilder(unitID)
		ai.DefendConstructor(unitID)
		if ai.queriesLeft <= 0 or IsBusy(unitID, teamID) then
			return
		end
		ai.ReleaseField(unitID)
		local range, isRich = levelOf[teamID].botRange, ShareOf(teamID, "metal") >= BOT.HALF
		local isMender, army = IsMender(unitID, teamID), ai.armies[teamID]
		local canUse = not isRich or ShareOf(teamID, "energy") >= BOT.HALF
		-- The one that follows a wave also works where that won its last fight.
		local wonAt = isMender and army and army.follower == unitID and army.wonAt
		local x, z, cell ---@type number?, number?, integer?
		if range > 0 and canUse and not isMender then
			x, z, cell = ai.BestField(teamID, unitID, unitDefID, range)
		elseif range > 0 and canUse and wonAt and ai.slotFrame < wonAt.ends then
			x, z, cell = FieldWithin(teamID, unitID, unitDefID, BOT.WON_RANGE, wonAt.x, wonAt.z)
		end
		if x and z and cell then
			WorkAt(unitID, unitDefID, x, z, cell, isRich)
		else
			ai.SendRepairer(unitID, unitDefID, teamID)
		end
	end
end
