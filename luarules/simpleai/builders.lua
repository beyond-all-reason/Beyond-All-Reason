-- builders.lua ----------------------------------------------------------------
-- Places for buildings and extractors, and builders that are stuck or meet an enemy.

local MakeHashedPosTable = require("luarules/gadgets/include/hashpostable")
local positionCheckLibrary = require("luarules/gadgets/include/position_checks")

---@param ai SimpleAIContext
return function(ai)
	-- A builder looks for a building position in circles that grow by a ring width, a few rings per visit.
	local SEARCH = {
		RINGS = 20,
		RING_WIDTH = 300,
		RINGS_PER_VISIT = 5,
		QUERIES_PER_VISIT = 200, -- a visit ends with the ring in which it reaches them
	}

	-- A list of this many units or spots takes as long as one more query, and the test of a metal spot as long as three.
	local UNITS_PER_QUERY = 50
	local SPOT_TEST_QUERIES = 3

	-- Water deeper than this parts the builders on land from those on water.
	local SHORE_DEPTH = 20

	-- A builder that stays within the radius for this long without work cannot reach its place. The engine keeps the order.
	local STUCK = {
		FRAMES = 300,
		RADIUS = 64,
	}

	-- An extractor this close to a metal spot occupies it.
	local METAL_SPOT_RADIUS = 128

	-- The engine ends a builder's FIGHT order within 64 elmos of its goal.
	local NANO_TURRET_GOAL_DISTANCE = 100

	local mapsizeX = Game.mapSizeX --[[@as number]]
	local random = math.random
	local min = math.min
	local CMD_STOP = CMD.STOP
	local CMD_MOVE = CMD.MOVE
	local CMD_RECLAIM = CMD.RECLAIM
	local CMD_FIGHT = CMD.FIGHT
	local OPT_SHIFT = CMD.OPT_SHIFT
	local math_abs = math.abs
	local math_huge = math.huge
	local math_sqrt = math.sqrt
	local mapcenterX = mapsizeX / 2
	local HashPosTable = MakeHashedPosTable()

	local spGiveOrderToUnit = Spring.GiveOrderToUnit
	local spGetUnitNearestEnemy = Spring.GetUnitNearestEnemy
	local spGetUnitsInCylinder = Spring.GetUnitsInCylinder
	local spGetUnitsInRectangle = Spring.GetUnitsInRectangle
	local spGetGroundHeight = Spring.GetGroundHeight
	local spGetGroundInfo = Spring.GetGroundInfo
	local spGetUnitDefID = Spring.GetUnitDefID
	local spGetUnitTeam = Spring.GetUnitTeam
	local spGetUnitPosition = Spring.GetUnitPosition
	local spGetUnitHealth = Spring.GetUnitHealth
	local spGetUnitIsDead = Spring.GetUnitIsDead
	local spGetUnitCurrentCommand = Spring.GetUnitCurrentCommand
	local spGetUnitWorkerTask = Spring.GetUnitWorkerTask
	local spGetUnitIsStunned = Spring.GetUnitIsStunned
	local spTestBuildOrder = Spring.TestBuildOrder

	local BUILDER_SIGHT_RANGE, searchRing, buildWaits = ai.BUILDER_SIGHT_RANGE, ai.searchRing, ai.buildWaits
	local lastMexSpot, unreachableSpots = ai.lastMexSpot, ai.unreachableSpots
	local SimpleFactoriesCount, SimpleFactoriesDefs = ai.SimpleFactoriesCount, ai.SimpleFactoriesDefs
	local SimpleExtractorDefs = ai.SimpleExtractorDefs
	local isBuilding, isCommander, canFly = ai.isBuilding, ai.isCommander, ai.canFly
	local buildDistance, minGroundHeight, maxGroundHeight = ai.buildDistance, ai.minGroundHeight, ai.maxGroundHeight
	local GiveOrderAt, GiveOrderNearUnit, MoveToOwnBuilding = ai.GiveOrderAt, ai.GiveOrderNearUnit, ai.MoveToOwnBuilding
	local NoticeAircraft, IsNearHome = ai.NoticeAircraft, ai.IsNearHome

	local function FitsDepth(unitDefID, groundHeight)
		return groundHeight >= minGroundHeight[unitDefID] and groundHeight <= maxGroundHeight[unitDefID]
	end

	-- The extractor on a metal spot, false without one, true for several. Kept until one comes or goes near the spot.
	local function GetSpotUnit(spot)
		local spotUnit = ai.spotUnit
		local occupant = spotUnit[spot]
		if occupant ~= nil then
			return occupant
		end
		ai.queriesLeft = ai.queriesLeft - 1
		local units = spGetUnitsInCylinder(spot.x, spot.z, METAL_SPOT_RADIUS)
		local isLasting = true
		occupant = false
		for i = 1, #units do
			if SimpleExtractorDefs[spGetUnitDefID(units[i])] then
				occupant = occupant and true or units[i]
				-- Nothing tells when a death animation is over.
				isLasting = isLasting and not spGetUnitIsDead(units[i])
			end
		end
		if isLasting then
			spotUnit[spot] = occupant
		end
		return occupant
	end

	-- Extractors of every team come and go here.
	function ai.ForgetSpotsNear(extractorID)
		local metalSpots = GG.resource_spot_finder and GG.resource_spot_finder.metalSpotsList or {}
		local x, _, z = spGetUnitPosition(extractorID)
		---@cast x number
		for i = 1, #metalSpots do
			local spot = metalSpots[i]
			-- Twice the radius, as the engine measures from the middle of the unit's model.
			local isNear = math_abs(spot.x - x) < 2 * METAL_SPOT_RADIUS and math_abs(spot.z - z) < 2 * METAL_SPOT_RADIUS
			if isNear or ai.spotUnit[spot] == extractorID then -- a script can have moved it away
				ai.spotUnit[spot] = nil
			end
		end
	end

	-- By several extractors, or by one that is another team's or not weaker.
	local function IsTakenBy(occupant, extractorDefID)
		return occupant
			and (
				occupant == true
				or SimpleExtractorDefs[spGetUnitDefID(occupant)] >= SimpleExtractorDefs[extractorDefID]
				or spGetUnitTeam(occupant) ~= ai.slotTeamID
			)
	end

	local candidates, distances = {}, {} -- the spots of the running search, kept to make no garbage

	-- Returns the position for the extractor and the metal spot it belongs to, which is nil on a metal map.
	-- With a home, only positions near it count.
	function ai.SimpleGetClosestMexSpot(x, z, extractorDefID, maxDistSq, builderID, home)
		--tracy.ZoneBeginN("SimpleAI:SimpleGetClosestMexSpot")
		local bestPos, bestSpot
		local metalSpots = GG.resource_spot_finder and GG.resource_spot_finder.metalSpotsList or nil
		if metalSpots then
			local lastSpot, unreachable = lastMexSpot[builderID], unreachableSpots[builderID]
			local count = 0
			for i = 1, #metalSpots do
				local spot = metalSpots[i]
				local dx, dz = x - spot.x, z - spot.z
				local dist = dx * dx + dz * dz
				if
					dist < maxDistSq
					and spot ~= lastSpot
					and not (unreachable and unreachable[spot])
					and (not home or IsNearHome(home, spot.x, spot.z))
					and not IsTakenBy(ai.spotUnit[spot], extractorDefID)
				then
					count = count + 1
					candidates[count], distances[count] = spot, dist
				end
			end
			-- Asks the engine about the nearest one, then about the next until one is free to build on.
			for _ = 1, count do
				local nearest = 1
				for i = 2, count do
					if distances[i] < distances[nearest] then
						nearest = i
					end
				end
				distances[nearest] = math_huge
				ai.queriesLeft = ai.queriesLeft - count / UNITS_PER_QUERY
				local spot = candidates[nearest]
				-- spot.y is outdated when map_waterlevel has moved the ground.
				local fits = FitsDepth(extractorDefID, spGetGroundHeight(spot.x, spot.z))
				local occupant = fits and GetSpotUnit(spot)
				if fits and not IsTakenBy(occupant, extractorDefID) then
					local place = spot
					if occupant then
						local unitX, unitY, unitZ = spGetUnitPosition(occupant --[[@as integer]])
						place = { x = unitX, y = unitY, z = unitZ }
					end
					ai.queriesLeft = ai.queriesLeft - SPOT_TEST_QUERIES
					if spTestBuildOrder(extractorDefID, place.x, place.y, place.z, 0) ~= 0 then
						bestPos, bestSpot = place, spot
						break
					end
				end
			end
		else
			-- optimize for metal maps a bit
			local searchwidth = HashPosTable.resolution / 2 - 32
			for hashposindex = 1, HashPosTable.numPos do
				local tilecenterx, tilecenterz = HashPosTable:GetNthCenter(x, z, hashposindex)
				for attempt = 1, 5 do
					local posx = tilecenterx + random(-searchwidth, searchwidth)
					local posz = tilecenterz + random(-searchwidth, searchwidth)
					local dx, dz = x - posx, z - posz
					local posy = spGetGroundHeight(posx, posz)
					if posy and dx * dx + dz * dz < maxDistSq and (not home or IsNearHome(home, posx, posz)) then
						local _, _, hasmetal = spGetGroundInfo(posx, posz)
						if hasmetal and hasmetal > 0.1 then
							local flat = positionCheckLibrary.FlatAreaCheck(posx, posy, posz, 64, 25, true)
							if flat then
								ai.queriesLeft = ai.queriesLeft - 2
								local unoccupied = positionCheckLibrary.OccupancyCheck(posx, posy, posz, 48)
								if unoccupied and spTestBuildOrder(extractorDefID, posx, posy, posz, 0) ~= 0 then
									bestPos = { x = posx, y = posy, z = posz }
									break
								end
							end
						end
					end
				end
				if bestPos then
					break
				end
			end
		end
		--tracy.ZoneEnd()
		return bestPos, bestSpot
	end

	-- The way to a place across the shore can be long or missing. Compares the ground where the builder would stand to build.
	local function IsAcrossShore(builderDefID, x, z, placeX, placeZ)
		local dx, dz = x - placeX, z - placeZ
		local scale = min(buildDistance[builderDefID] / math_sqrt(dx * dx + dz * dz), 1)
		local standHeight = spGetGroundHeight(placeX + dx * scale, placeZ + dz * scale)
		return (standHeight < -SHORE_DEPTH) ~= (spGetGroundHeight(x, z) < -SHORE_DEPTH)
	end

	-- Places the building next to one of the team's own, looking in growing circles around the builder.
	-- With a home, only positions near it count. Returns whether it gave an order, and whether that is to build.
	function ai.SimpleBuildOrder(cUnitID, building, home)
		--tracy.ZoneBeginN("SimpleAI:SimpleBuildOrder")
		local slotTeamID = ai.slotTeamID
		local cunitposx, _, cunitposz = spGetUnitPosition(cUnitID)
		local builderDefID = spGetUnitDefID(cUnitID)
		-- A builder on water may have no place for the first factory there.
		local isFirstFactory = SimpleFactoriesDefs[building] and SimpleFactoriesCount[slotTeamID] < 1
		local crossesShore = canFly[builderDefID] or isFirstFactory
		local firstRing = searchRing[cUnitID] or 1
		local lastRing = min(firstRing + SEARCH.RINGS_PER_VISIT - 1, SEARCH.RINGS)
		searchRing[cUnitID] = nil
		local acrossShore ---@type integer? own unit with a free position next to it that is only left out for the shore
		local endsAt = ai.queriesLeft - SEARCH.QUERIES_PER_VISIT

		for ring = firstRing, lastRing do
			if ai.queriesLeft <= endsAt then
				lastRing = ring - 1
				break
			end
			local units = spGetUnitsInCylinder(cunitposx, cunitposz, ring * SEARCH.RING_WIDTH, slotTeamID)
			local numUnits = #units
			ai.queriesLeft = ai.queriesLeft - 1 - numUnits / UNITS_PER_QUERY
			if numUnits > 0 then
				for _ = 1, min(numUnits, 5 + ring * 2) do
					local buildnear = units[random(1, numUnits)]
					local refDefID = spGetUnitDefID(buildnear)
					local refEntry = refDefID and (isBuilding[refDefID] or isCommander[refDefID])
					if refEntry then
						local refx, _, refz = spGetUnitPosition(buildnear)
						local reffootx = refEntry[1] * 8
						local reffootz = refEntry[2] * 8
						local spacing = random(64, 128)
						local testspacing = spacing * 0.75
						local r = random(0, 3)
						local rx = 0 ---@type number
						local rz = 0 ---@type number
						if r == 0 then
							rz = reffootz + spacing
						elseif r == 1 then
							rx = reffootx + spacing
						elseif r == 2 then
							rz = -reffootz - spacing
						else
							rx = -reffootx - spacing
						end

						local bposx = refx + rx
						local bposz = refz + rz
						ai.queriesLeft = ai.queriesLeft - 1
						local nearbyunits = (not home or IsNearHome(home, bposx, bposz))
							and spGetUnitsInRectangle(
								bposx - testspacing,
								bposz - testspacing,
								bposx + testspacing,
								bposz + testspacing
							)
						if nearbyunits and #nearbyunits == 0 then
							local bposy = spGetGroundHeight(bposx, bposz)
							ai.queriesLeft = ai.queriesLeft - 1
							if spTestBuildOrder(building, bposx, bposy, bposz, r) == 2 then
								if
									crossesShore or not IsAcrossShore(builderDefID, cunitposx, cunitposz, bposx, bposz)
								then
									GiveOrderAt(cUnitID, -building, bposx, bposy, bposz, r, OPT_SHIFT)
									--tracy.ZoneEnd()
									return true, true
								end
								acrossShore = buildnear
							end
						end
					end
				end
			end
		end

		if lastRing < SEARCH.RINGS then
			searchRing[cUnitID] = lastRing + 1
		elseif acrossShore then
			-- Otherwise a builder on water whose team builds on land would stay idle.
			GiveOrderNearUnit(cUnitID, CMD_MOVE, acrossShore, 0)
			--tracy.ZoneEnd()
			return true
		end
		--tracy.ZoneEnd()
		return false
	end

	local function GetHealthPercentage(unitID)
		local health, maxHealth = spGetUnitHealth(unitID)
		return health / maxHealth * 100
	end

	function ai.DefendConstructor(unitID)
		local nearestEnemy = spGetUnitNearestEnemy(unitID, BUILDER_SIGHT_RANGE, true)
		NoticeAircraft(ai.slotTeamID, nearestEnemy)
		if nearestEnemy and not canFly[spGetUnitDefID(nearestEnemy)] then
			local cmdID, _, _, target = spGetUnitCurrentCommand(unitID)
			if GetHealthPercentage(unitID) > 90 then
				if cmdID ~= CMD_RECLAIM or target ~= nearestEnemy then
					spGiveOrderToUnit(unitID, CMD_RECLAIM, nearestEnemy, 0)
				end
			elseif cmdID ~= CMD_MOVE then
				MoveToOwnBuilding(unitID, 100, 0)
			end
		end
	end

	-- Repairs, assists and reclaims in reach for good, as an immobile builder never arrives at the goal.
	function ai.StartNanoTurret(unitID)
		local x, y, z = spGetUnitPosition(unitID)
		---@cast x number
		local offset = x < mapcenterX and NANO_TURRET_GOAL_DISTANCE or -NANO_TURRET_GOAL_DISTANCE
		GiveOrderAt(unitID, CMD_FIGHT, x + offset, y, z, nil, 0)
	end

	-- Stops a builder that neither moves nor works for its build order, and leaves out the metal spot it was sent to.
	function ai.ReleaseStuckBuilder(unitID)
		local cmdID = spGetUnitCurrentCommand(unitID)
		local task = spGetUnitWorkerTask(unitID) ---@type integer?
		-- GetUnitIsStunned is also true for units under construction or transported.
		if not cmdID or cmdID >= 0 or task or spGetUnitIsStunned(unitID) then
			buildWaits[unitID] = nil
			return
		end
		local x, _, z = spGetUnitPosition(unitID)
		---@cast x number
		local wait = buildWaits[unitID]
		if not wait or math_abs(x - wait.x) > STUCK.RADIUS or math_abs(z - wait.z) > STUCK.RADIUS then
			wait = wait or {}
			wait.x, wait.z, wait.frame = x, z, ai.slotFrame
			buildWaits[unitID] = wait
		elseif ai.slotFrame - wait.frame >= STUCK.FRAMES then
			local spot = lastMexSpot[unitID] ---@type table?
			if spot and SimpleExtractorDefs[-cmdID] then
				unreachableSpots[unitID] = unreachableSpots[unitID] or {}
				unreachableSpots[unitID][spot] = true
			end
			buildWaits[unitID] = nil
			spGiveOrderToUnit(unitID, CMD_STOP, 0, 0)
		end
	end

	ai.FitsDepth = FitsDepth
end
