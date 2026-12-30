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
		LONE_RING = 16, -- from here on also next to the builder, which may be the last thing that its team has
		LONE_FOOTPRINT = { 2, 2 },
		QUERIES_PER_VISIT = 200, -- a visit ends with the ring in which it reaches them
	}

	-- A list of this many units or spots takes as long as one more query, one whose units are looked at one by one with
	-- fewer of them, and the test of a metal spot as long as three.
	local UNITS_PER_QUERY, ENEMIES_PER_QUERY = 50, 10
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

	-- Extractors that every team may have, and those that its share is taken of where metal is everywhere.
	local SPOT_SHARE = { LEAST = 3, ON_METAL_MAP = 40 }

	-- For so many frames after a search that found no spot the team looks for none.
	local NO_SPOT_FRAMES = 300

	-- Builders take no metal spot this close to where one died, for so many frames.
	local DANGER = { RADIUS = 800, FRAMES = 4500, MARKS = 8 }

	local ESCAPE_DISTANCE = 500 -- that a constructor walks away from an enemy at a time
	local NEAR_DRAWS = 12 -- positions next to the units that a building is meant for

	-- The engine ends a builder's FIGHT order within 64 elmos of its goal.
	local NANO_TURRET_GOAL_DISTANCE = 100

	local mapsizeX = Game.mapSizeX --[[@as number]]
	local mapsizeZ = Game.mapSizeZ --[[@as number]]
	local random = math.random
	local max, min = math.max, math.min
	local math_clamp = math.clamp
	local CMD_STOP = CMD.STOP
	local CMD_MOVE = CMD.MOVE
	local CMD_RECLAIM = CMD.RECLAIM
	local CMD_FIGHT = CMD.FIGHT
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
	local spGetTeamInfo = Spring.GetTeamInfo
	local spGetUnitIsDead = Spring.GetUnitIsDead
	local spGetUnitCurrentCommand = Spring.GetUnitCurrentCommand
	local spGetUnitWorkerTask = Spring.GetUnitWorkerTask
	local spGetUnitIsStunned = Spring.GetUnitIsStunned
	local spTestBuildOrder = Spring.TestBuildOrder

	local BUILDER_SIGHT_RANGE, searchRing, buildWaits = ai.BUILDER_SIGHT_RANGE, ai.searchRing, ai.buildWaits
	local unreachableSpots, areaWorkEnds = ai.unreachableSpots, ai.areaWorkEnds
	local SimpleFactoriesDefs, SimpleExtractorDefs = ai.SimpleFactoriesDefs, ai.SimpleExtractorDefs
	local teams, buildValue, allyTeamOf = ai.teams, ai.buildValue, ai.allyTeamOf
	local isBuilding, isCommander, canFly = ai.isBuilding, ai.isCommander, ai.canFly
	local buildDistance, minGroundHeight, maxGroundHeight = ai.buildDistance, ai.minGroundHeight, ai.maxGroundHeight
	local GiveOrderAt, GiveOrderNearUnit, DropPlan = ai.GiveOrderAt, ai.GiveOrderNearUnit, ai.DropPlan
	local NoticeAircraft, IsNearHome, maxWeaponRange = ai.NoticeAircraft, ai.IsNearHome, ai.maxWeaponRange
	local GetAlarm, Look, Seen, viewOf = ai.GetAlarm, ai.Look, ai.Seen, ai.viewOf
	local gaiaTeamID = Spring.GetGaiaTeamID()

	local function FitsDepth(unitDefID, groundHeight)
		return groundHeight >= minGroundHeight[unitDefID] and groundHeight <= maxGroundHeight[unitDefID]
	end

	local function IsAllowed(optionDefID, builderDefID)
		local buildBlocking = GG.BuildBlocking
		return not (buildBlocking and buildBlocking.IsUnitBlocked(optionDefID, ai.slotTeamID, builderDefID))
	end

	-- The extractor on a metal spot, false without one, true for several. Kept until one comes or goes near the spot.
	-- Runs inside of Look.
	local function GetSpotUnit(spot, spotUnit)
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
		-- Nothing tells either when an unseen extractor on a free spot comes into sight.
		if isLasting and occupant then
			spotUnit[spot] = occupant
		end
		return occupant
	end

	-- Extractors of every team come and go here. To ask again tells a team no more than it sees.
	function ai.ForgetSpotsNear(extractorID)
		local metalSpots = GG.resource_spot_finder and GG.resource_spot_finder.metalSpotsList or {}
		local x, _, z = spGetUnitPosition(extractorID)
		---@cast x number
		for i = 1, #metalSpots do
			local spot = metalSpots[i]
			-- Twice the radius, as the engine measures from the middle of the unit's model.
			local isNear = math_abs(spot.x - x) < 2 * METAL_SPOT_RADIUS and math_abs(spot.z - z) < 2 * METAL_SPOT_RADIUS
			for _, spotUnit in pairs(ai.spotUnits) do
				if isNear or spotUnit[spot] == extractorID then -- a script can have moved it away
					spotUnit[spot] = nil
				end
			end
		end
	end

	-- A free spot unless the team has its share, and the one of an own extractor that extracts less.
	local function CanTake(occupant, extractsMetal, teamID, isFull)
		if not occupant then
			return not isFull
		end
		return occupant ~= true
			and spGetUnitTeam(occupant) == teamID -- first, as the type of an enemy's can be out of sight by now
			and SimpleExtractorDefs[spGetUnitDefID(occupant)] < extractsMetal
	end

	-- The one that extracts most of those that fit the depth, and the cheapest of several.
	local function BestExtractor(builderDefID, groundHeight)
		local extractors, best = ai.BuildOptions[builderDefID].extractors, nil ---@type integer[], integer?
		for i = 1, #extractors do
			local defID = extractors[i]
			local gain = best and SimpleExtractorDefs[defID] - SimpleExtractorDefs[best] or 1
			local isBetter = gain > 0 or (gain == 0 and buildValue[defID] < buildValue[best])
			if isBetter and FitsDepth(defID, groundHeight) and IsAllowed(defID, builderDefID) then
				best = defID
			end
		end
		return best
	end

	-- On the ground. A radar dot of unknown type counts as armed.
	local function IsArmed(unitDefID)
		return not unitDefID or (maxWeaponRange[unitDefID] > 0 and not canFly[unitDefID])
	end

	-- An armed enemy on the ground, of a known type, that a builder at the place would meet. Runs inside of Look.
	local function FindThreat(x, z, allyTeamID)
		local units = spGetUnitsInCylinder(x, z, BUILDER_SIGHT_RANGE)
		ai.queriesLeft = ai.queriesLeft - 1 - #units / ENEMIES_PER_QUERY
		for i = 1, #units do
			local unitID = units[i]
			if allyTeamOf[spGetUnitTeam(unitID)] ~= allyTeamID then
				local unitDefID = spGetUnitDefID(unitID)
				if unitDefID and IsArmed(unitDefID) then
					return unitID
				end
			end
		end
	end

	local function IsSafe(x, z, teamID)
		local alarm = GetAlarm(teamID)
		if alarm and math.distance2d(x, z, alarm.x, alarm.z) < DANGER.RADIUS then
			return false
		end
		local marks = ai.danger[allyTeamOf[teamID]]
		for i = 1, #marks do
			local dx, dz = x - marks[i].x, z - marks[i].z
			if ai.slotFrame < marks[i].ends and dx * dx + dz * dz < DANGER.RADIUS * DANGER.RADIUS then
				return false
			end
		end
		-- Next to any known enemy building the other spots are likely taken as well.
		local worth = viewOf[teamID].worth[ai.CellAt(x, z)]
		return worth == 0 and ai.ThreatAt(teamID, x, z) == 0
	end

	local candidates, distances = {}, {} -- the spots of the running search, kept to make no garbage

	-- Runs inside of Look.
	local function NearestSpot(metalSpots, teamID, builderID, builderDefID, home, isFull)
		local x, _, z = spGetUnitPosition(builderID)
		---@cast x number
		local allyTeamID = allyTeamOf[teamID]
		ai.spotUnits[allyTeamID] = ai.spotUnits[allyTeamID] or {}
		local spotUnit, claims = ai.spotUnits[allyTeamID], ai.claims[allyTeamID]
		local unreachable = unreachableSpots[builderID]
		local endsAt = ai.queriesLeft - SEARCH.QUERIES_PER_VISIT
		local count = 0
		for i = 1, #metalSpots do
			local spot = metalSpots[i]
			local occupant = spotUnit[spot]
			if
				not claims[spot]
				and not (unreachable and unreachable[spot])
				and (not home or IsNearHome(home, spot.x, spot.z))
				and (occupant == nil or CanTake(occupant, math_huge, teamID, isFull))
			then
				local dx, dz = x - spot.x, z - spot.z
				count = count + 1
				candidates[count], distances[count] = spot, dx * dx + dz * dz
			end
		end
		-- Asks the engine about the nearest one, then about the next until one is free to build on.
		for _ = 1, count do
			if ai.queriesLeft <= endsAt then
				break
			end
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
			local extractorDefID = BestExtractor(builderDefID, spGetGroundHeight(spot.x, spot.z))
			local occupant = extractorDefID and GetSpotUnit(spot, spotUnit)
			if
				extractorDefID
				and CanTake(occupant, SimpleExtractorDefs[extractorDefID], teamID, isFull)
				and IsSafe(spot.x, spot.z, teamID)
			then
				local place = spot
				if occupant then
					local unitX, unitY, unitZ = spGetUnitPosition(occupant --[[@as integer]])
					place = { x = unitX, y = unitY, z = unitZ }
				end
				ai.queriesLeft = ai.queriesLeft - SPOT_TEST_QUERIES
				if spTestBuildOrder(extractorDefID, place.x, place.y, place.z, 0) ~= 0 then
					return place, spot, extractorDefID
				end
			end
		end
	end

	-- Tries a few places in each tile of the map, from the builder outwards. Runs inside of Look.
	local function PlaceOnMetalMap(teamID, builderID, builderDefID, home)
		local builderX, _, builderZ = spGetUnitPosition(builderID)
		local width = HashPosTable.resolution / 2 - 32 --[[@as integer]]
		if not HashPosTable.sortedPositions[HashPosTable:hashPos(builderX, builderZ)] then
			ai.queriesLeft = ai.queriesLeft - HashPosTable.numPos -- the first search from a tile sorts all of them
		end
		local endsAt = ai.queriesLeft - SEARCH.QUERIES_PER_VISIT
		for tile = 1, HashPosTable.numPos do
			local tileX, tileZ = HashPosTable:GetNthCenter(builderX, builderZ, tile)
			for _ = 1, 5 do
				local x, z = tileX + random(-width, width), tileZ + random(-width, width)
				local y = spGetGroundHeight(x, z)
				local extractorDefID = (not home or IsNearHome(home, x, z)) and BestExtractor(builderDefID, y)
				local metal = extractorDefID and select(3, spGetGroundInfo(x, z)) or 0
				if metal > 0.1 and positionCheckLibrary.FlatAreaCheck(x, y, z, 64, 25, true) then
					ai.queriesLeft = ai.queriesLeft - 2
					if
						positionCheckLibrary.OccupancyCheck(x, y, z, 48)
						and spTestBuildOrder(extractorDefID --[[@as integer]], x, y, z, 0) ~= 0
						and IsSafe(x, z, teamID)
					then
						return { x = x, y = y, z = z }, nil, extractorDefID
					elseif ai.queriesLeft <= endsAt then
						return
					end
				end
			end
		end
	end

	-- How many extractors the team wants, however good its other places are.
	local function ShareOf(teamID, metalSpots)
		local spots = SPOT_SHARE.ON_METAL_MAP ---@type number
		if metalSpots then
			local living = 0
			for otherID in pairs(allyTeamOf) do
				if otherID ~= gaiaTeamID and not select(3, spGetTeamInfo(otherID, false)) then
					living = living + 1
				end
			end
			spots = #metalSpots / living
		end
		return max(SPOT_SHARE.LEAST, ai.levelOf[teamID].extractors * spots)
	end

	-- Where the builder can place an extractor for its team: the place, its metal spot and the type. The spot is nil on a
	-- metal map. The place is another one than the spot when it is that of an own weaker extractor.
	function ai.OpenSpot(teamID, builderID)
		local builderDefID = spGetUnitDefID(builderID) --[[@as integer]]
		local team = teams[teamID]
		local isLimited = isCommander[builderDefID] -- it stays near its home
		if #ai.BuildOptions[builderDefID].extractors == 0 or (isLimited and ai.commanderRetreats[builderID]) then
			return
		end
		local home = isLimited and ai.commanderHome[teamID]
		local metalSpots = GG.resource_spot_finder and GG.resource_spot_finder.metalSpotsList
		local isFull = team.extractors + team.planned.extractor >= ShareOf(teamID, metalSpots)
		local place, spot, extractorDefID
		if metalSpots then
			place, spot, extractorDefID =
				Look(teamID, NearestSpot, metalSpots, teamID, builderID, builderDefID, home, isFull)
		elseif not isFull then
			place, spot, extractorDefID = Look(teamID, PlaceOnMetalMap, teamID, builderID, builderDefID, home)
		end
		if not place and not isLimited then
			team.noSpotUntil = ai.slotFrame + NO_SPOT_FRAMES
		end
		return place, spot, extractorDefID
	end

	-- Builders keep away from where an enemy destroyed one.
	function ai.RememberLoss(unitID, unitDefID, teamID)
		if ai.SimpleConstructorDefs[unitDefID] or isCommander[unitDefID] then
			local x, _, z = spGetUnitPosition(unitID)
			---@cast x number
			local marks = ai.danger[allyTeamOf[teamID]]
			marks[#marks + 1] = { x = x, z = z, ends = ai.slotFrame + DANGER.FRAMES }
			if #marks > DANGER.MARKS then
				table.remove(marks, 1)
			end
		end
	end

	-- The way to a place across the shore can be long or missing. Compares the ground where the builder would stand to build.
	local function IsAcrossShore(builderDefID, x, z, placeX, placeZ)
		local dx, dz = x - placeX, z - placeZ
		local scale = min(buildDistance[builderDefID] / math_sqrt(dx * dx + dz * dz), 1)
		local standHeight = spGetGroundHeight(placeX + dx * scale, placeZ + dz * scale)
		return (standHeight < -SHORE_DEPTH) ~= (spGetGroundHeight(x, z) < -SHORE_DEPTH)
	end

	-- Places the building next to one of the team's own, looking in growing circles around the builder.
	-- With a home, only positions near it count. With a list of units to be near, it tries those first.
	-- Returns whether it gave an order, whether that is to build, and then its x, z and facing.
	function ai.SimpleBuildOrder(cUnitID, building, home, near)
		local slotTeamID = ai.slotTeamID
		local cunitposx, _, cunitposz = spGetUnitPosition(cUnitID)
		local builderDefID = spGetUnitDefID(cUnitID)
		-- A builder on water may have no place for the first factory there.
		local isFirstFactory = SimpleFactoriesDefs[building] and teams[slotTeamID].factories < 1
		local crossesShore = canFly[builderDefID] or isFirstFactory
		local firstRing = searchRing[cUnitID] or (near and near[1] and 0 or 1)
		local lastRing = min(firstRing + SEARCH.RINGS_PER_VISIT - 1, SEARCH.RINGS)
		searchRing[cUnitID] = nil
		local acrossShore ---@type integer? own unit with a free position next to it that is only left out for the shore
		local endsAt = ai.queriesLeft - SEARCH.QUERIES_PER_VISIT

		for ring = firstRing, lastRing do
			if ai.queriesLeft <= endsAt then
				lastRing = ring - 1
				break
			end
			local units = ring == 0 and near
				or spGetUnitsInCylinder(cunitposx, cunitposz, ring * SEARCH.RING_WIDTH, slotTeamID)
			local numUnits = #units
			ai.queriesLeft = ai.queriesLeft - 1 - numUnits / UNITS_PER_QUERY
			for _ = 1, ring == 0 and NEAR_DRAWS or min(numUnits, 5 + ring * 2) do
				local buildnear = units[random(1, numUnits)]
				local refDefID = spGetUnitDefID(buildnear)
				local footprint = refDefID and (isBuilding[refDefID] or isCommander[refDefID])
					or (ring >= SEARCH.LONE_RING and buildnear == cUnitID and SEARCH.LONE_FOOTPRINT)
				if footprint then
					local refx, _, refz = spGetUnitPosition(buildnear)
					local spacing = random(64, 128)
					local facing = random(0, 3) -- also the side to build at: 0 and 2 along z, 1 and 3 along x
					local side = facing < 2 and 1 or -1
					local x = refx + (facing % 2 == 1 and side * (footprint[1] * 8 + spacing) or 0)
					local z = refz + (facing % 2 == 0 and side * (footprint[2] * 8 + spacing) or 0)
					local gap = spacing * 0.75
					ai.queriesLeft = ai.queriesLeft - 1
					local neighbours = (not home or IsNearHome(home, x, z))
						and spGetUnitsInRectangle(x - gap, z - gap, x + gap, z + gap)
					if neighbours and #neighbours == 0 then
						local y = spGetGroundHeight(x, z)
						ai.queriesLeft = ai.queriesLeft - 1
						if spTestBuildOrder(building, x, y, z, facing) == 2 then
							if crossesShore or not IsAcrossShore(builderDefID, cunitposx, cunitposz, x, z) then
								GiveOrderAt(cUnitID, -building, x, y, z, facing, 0)
								return true, true, x, z, facing
							end
							acrossShore = buildnear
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
			return true
		end
		return false
	end

	-- A constructor leaves its work when an enemy comes close: it walks away from an armed one and reclaims others.
	function ai.DefendConstructor(unitID)
		local teamID = ai.slotTeamID --[[@as integer]]
		local enemy = spGetUnitNearestEnemy(unitID, BUILDER_SIGHT_RANGE, true)
		NoticeAircraft(teamID, enemy)
		local enemyDefID = enemy and select(4, Seen(teamID, enemy))
		if not enemy or canFly[enemyDefID] then
			return
		end
		local x, _, z = spGetUnitPosition(unitID)
		---@cast x number
		---@cast z number
		local threat = IsArmed(enemyDefID) and enemy or Look(teamID, FindThreat, x, z, allyTeamOf[teamID])
		local cmdID, _, _, target = spGetUnitCurrentCommand(unitID)
		if threat and cmdID ~= CMD_MOVE then
			DropPlan(unitID)
			areaWorkEnds[unitID] = nil
			local threatX, _, threatZ = Seen(teamID, threat)
			---@cast threatX number
			---@cast threatZ number
			local dx, dz = x - threatX, z - threatZ
			local scale = ESCAPE_DISTANCE / max(math_sqrt(dx * dx + dz * dz), 1)
			local goalX = math_clamp(x + dx * scale, 0, mapsizeX - 1)
			local goalZ = math_clamp(z + dz * scale, 0, mapsizeZ - 1)
			GiveOrderAt(unitID, CMD_MOVE, goalX, spGetGroundHeight(goalX, goalZ), goalZ, nil, 0)
		elseif not threat and (cmdID ~= CMD_RECLAIM or target ~= enemy) then
			DropPlan(unitID)
			areaWorkEnds[unitID] = nil
			spGiveOrderToUnit(unitID, CMD_RECLAIM, enemy, 0)
		end
	end

	-- Repairs, assists and reclaims in reach for good, as an immobile builder never arrives at the goal.
	function ai.StartNanoTurret(unitID)
		local x, y, z = spGetUnitPosition(unitID)
		---@cast x number
		local offset = x < mapcenterX and NANO_TURRET_GOAL_DISTANCE or -NANO_TURRET_GOAL_DISTANCE
		GiveOrderAt(unitID, CMD_FIGHT, x + offset, y, z, nil, 0)
	end

	-- Stops a builder that neither moves nor works for its build order.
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
			buildWaits[unitID] = nil
			spGiveOrderToUnit(unitID, CMD_STOP, 0, 0)
		end
	end

	ai.FitsDepth = FitsDepth
	ai.IsAllowed = IsAllowed
	ai.IsSafe = IsSafe
end
