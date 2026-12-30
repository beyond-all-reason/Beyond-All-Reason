-- builders.lua ----------------------------------------------------------------
-- Places for buildings and extractors, and builders that are stuck or meet an enemy.

local MakeHashedPosTable = require("luarules/gadgets/include/hashpostable")
local positionCheckLibrary = require("luarules/gadgets/include/position_checks")

---@param ai SimpleAIContext
return function(ai)
	-- A builder looks for a place in circles that grow by a ring width, a few of them per visit.
	local SEARCH = {
		RINGS = 20,
		RING_WIDTH = 300,
		OPENING_WIDTH = 600, -- around the start while there is no factory, as the commander comes back from an extractor
		RINGS_PER_VISIT = 5,
		BASE_RADIUS = 1500, -- around the centre of the base, in which builders search from there instead of from themselves
		STRAIGHT_RINGS = 5, -- in which a factory has to face the enemy, before it may turn for a free exit
		LONE_RING = 16, -- in which a place next to the builder will do, which may be the last thing that its team has
		LONE_SIZE = 24, -- half of what such a builder covers
		MOST_PLACES = 1023, -- per circle
		TAKEN_FRAMES = 900, -- in which a place beside a building is not tested again for the same type
		QUERIES_PER_VISIT = 200,
	}

	-- Around the centre of a base with fewer things than this in a circle, any ground of the circle will do, too.
	local OPEN_GROUND = { THINGS = 8, RADIUS = 600, STEP = 128 }

	-- In front of a new factory: so much without any building, and where its constructor must be able to stand.
	local EXIT = { FREE = 320, STAND_AT = { 160, 320 } }

	-- A list of this many units, spots or things takes as long as one more query, one whose units are looked at one by one
	-- and one of places with fewer of them, and the test whether a building fits somewhere as long as three.
	local UNITS_PER_QUERY, ENEMIES_PER_QUERY, PLACES_PER_QUERY = 50, 10, 10
	local FIT_QUERIES = 3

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

	-- The engine ends a builder's FIGHT order within 64 elmos of its goal.
	local NANO_TURRET_GOAL_DISTANCE = 100

	local mapsizeX = Game.mapSizeX --[[@as number]]
	local mapsizeZ = Game.mapSizeZ --[[@as number]]
	local random = math.random
	local max, min, floor, distance2d = math.max, math.min, math.floor, math.distance2d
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
	local spTestMoveOrder = Spring.TestMoveOrder

	local BUILDER_SIGHT_RANGE, searchRing, buildWaits = ai.BUILDER_SIGHT_RANGE, ai.searchRing, ai.buildWaits
	local unreachableSpots, areaWorkEnds = ai.unreachableSpots, ai.areaWorkEnds
	local SimpleFactoriesDefs, SimpleExtractorDefs = ai.SimpleFactoriesDefs, ai.SimpleExtractorDefs
	local teams, buildValue, allyTeamOf = ai.teams, ai.buildValue, ai.allyTeamOf
	local isCommander, canFly, fixedSize, gapOf = ai.isCommander, ai.canFly, ai.fixedSize, ai.gapOf
	local sites, laneSites, NewSite, LaneOf, FRONTS = ai.sites, ai.laneSites, ai.NewSite, ai.LaneOf, ai.FRONTS
	local buildDistance, minGroundHeight, maxGroundHeight = ai.buildDistance, ai.minGroundHeight, ai.maxGroundHeight
	local GiveOrderAt, DropPlan = ai.GiveOrderAt, ai.DropPlan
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
				ai.queriesLeft = ai.queriesLeft - FIT_QUERIES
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

	-- What the running search knows. Lists that are kept to make no garbage, with their lengths.
	local places = { count = 0, x = {}, z = {}, keys = {}, sites = {}, sides = {} } ---@type table<string, any> of one circle
	local lanes, planned = { count = 0 }, { count = 0 } ---@type table<any, any>, table<any, any> of the whole side
	local known, standing = { count = 0 }, { count = 0 } ---@type table<any, any>, table<any, any> sites in the circle, near a place

	-- How far from the edge of a new building a neighbour that wants a gap can have its centre.
	local widestHalf, widestGap = 0, 48 ---@type number, number
	for unitDefID, size in pairs(fixedSize) do
		widestHalf, widestGap = max(widestHalf, size.x / 2, size.z / 2), max(widestGap, gapOf[unitDefID] or 0)
	end

	local function Append(list, item)
		list.count = list.count + 1
		list[list.count] = item
	end

	-- The lanes and the plans of the side, but not what the builder itself planned before.
	local function CollectPlans(builderID, allyTeamID)
		lanes.count, planned.count = 0, 0
		local factories = laneSites[allyTeamID]
		for i = #factories, 1, -1 do
			local site = factories[i]
			local unitID = site.unitID --[[@as integer]]
			if sites[unitID] == site and spGetUnitDefID(unitID) then
				Append(lanes, site.lane)
			else
				table.remove(factories, i) -- gone, or another team has it
			end
		end
		for otherID, plan in pairs(ai.plans) do -- the order does not matter
			if plan.site and otherID ~= builderID and allyTeamOf[plan.teamID] == allyTeamID then
				Append(planned, plan.site)
				if plan.site.lane then
					Append(lanes, plan.site.lane)
				end
			end
		end
	end

	-- Whether none of them is closer to the area than the larger gap of both, or without a gap that none reaches into it.
	local function IsClearOf(list, area, gap)
		local x, z, halfX, halfZ = area.x, area.z, area.halfX, area.halfZ
		for i = 1, list.count do
			local site = list[i]
			local wanted = gap and max(gap, site.gap) or 0
			local isApart = math_abs(site.x - x) >= site.halfX + halfX + wanted
				or math_abs(site.z - z) >= site.halfZ + halfZ + wanted
			if not isApart then
				return false
			end
		end
		return true
	end

	-- The same for all of the side that stands there. An enemy's buildings are for the engine's own test.
	local function IsClear(area, gap)
		local allyTeamID = allyTeamOf[ai.slotTeamID]
		local reachX, reachZ = area.halfX + widestHalf + widestGap, area.halfZ + widestHalf + widestGap
		local units = spGetUnitsInRectangle(area.x - reachX, area.z - reachZ, area.x + reachX, area.z + reachZ)
		standing.count = 0
		for i = 1, #units do
			local site = sites[units[i]]
			if site and site.allyTeamID == allyTeamID then
				Append(standing, site)
			end
		end
		ai.queriesLeft = ai.queriesLeft - 1 - standing.count / UNITS_PER_QUERY
		return IsClearOf(standing, area, gap)
	end

	-- Whether the units of a new factory can leave it. What others plan must not get into its lane later.
	local function HasExit(factoryDefID, x, z, facing)
		local site = NewSite(factoryDefID, x, z, facing)
		local front = LaneOf(site, facing, EXIT.FREE)
		if not (IsClearOf(lanes, front) and IsClearOf(planned, site.lane) and IsClear(front)) then
			return false
		end
		local constructorDefID = ai.constructorOf[factoryDefID] ---@type any
		for _, distance in ipairs(constructorDefID and EXIT.STAND_AT or {}) do
			local at = LaneOf(site, facing, 2 * distance)
			local y = spGetGroundHeight(at.x, at.z)
			ai.queriesLeft = ai.queriesLeft - 1
			-- Without its test for objects, as a wreck can be cleared.
			if not spTestMoveOrder(constructorDefID, at.x, y, at.z, 0, 0, 0, true, false) then
				return false
			end
		end
		return true
	end

	-- On the build grid of 16 elmos. Its key sorts by the distance from the builder, the first one of several as far away,
	-- and those beside no building last. Keys stay below 2^24, up to which the engine's Lua counts exactly.
	-- With the thing that it is beside and which side of that for this type of building.
	local function AddPlace(search, x, z, isLast, site, side)
		if places.count < SEARCH.MOST_PLACES then
			x = floor((x - search.halfX + 8) / 16) * 16 + search.halfX
			z = floor((z - search.halfZ + 8) / 16) * 16 + search.halfZ
			local count = places.count + 1
			local distance = min(floor(distance2d(x, z, search.fromX, search.fromZ)), 8191)
			places.count, places.x[count], places.z[count] = count, x, z
			places.sites[count], places.sides[count] = site or false, side or 0
			places.keys[count] = (distance + (isLast and 8192 or 0)) * 1024 + count
		end
	end

	-- At its four sides, with the wanted gap from edge to edge, but not where a place was found taken lately. In the middle
	-- of a base nearly all are.
	local function AddSides(search, site, isLast)
		local gap, taken, now = max(site.gap, search.gap), site.taken, ai.slotFrame
		local offsetX, offsetZ = site.halfX + gap + search.halfX, site.halfZ + gap + search.halfZ
		for facing = 0, 3 do
			local side = 4 * search.building + facing
			if not taken or (taken[side] or 0) <= now then
				local x, z = site.x + FRONTS[facing][1] * offsetX, site.z + FRONTS[facing][2] * offsetZ
				AddPlace(search, x, z, isLast, site, side)
			end
		end
	end

	local function RememberTaken(index)
		local site = places.sites[index]
		if site then
			site.taken = site.taken or {}
			site.taken[places.sides[index]] = ai.slotFrame + SEARCH.TAKEN_FRAMES
		end
	end

	-- Places beside a commander or the builder itself come after those beside what stands.
	local function AddSidesOfUnit(search, x, z)
		AddSides(search, { x = x, z = z, halfX = SEARCH.LONE_SIZE, halfZ = SEARCH.LONE_SIZE, gap = 0 }, true)
	end

	-- All places of a circle that are worth a test, without those beside things in the circles before. Circle 0 are units
	-- to be near.
	local function CollectPlaces(search, units, ring, centre, isAtBase)
		places.count, known.count = 0, 0
		local inner, outer = (ring - 1) * search.width, ring * search.width
		for i = 1, #units do
			local unitID = units[i]
			local site = sites[unitID]
			if site then
				Append(known, site)
				-- The engine measures from the middle of the model.
				if ring == 0 or distance2d(site.x, site.z, centre.x, centre.z) > inner - 32 then
					AddSides(search, site)
				end
			elseif ring == 0 and isCommander[spGetUnitDefID(unitID)] then
				local x, _, z = spGetUnitPosition(unitID)
				AddSidesOfUnit(search, x, z)
			end
		end
		if ring == SEARCH.LONE_RING or (ring == 1 and not isAtBase and search.isCommander) then
			AddSidesOfUnit(search, search.fromX, search.fromZ)
		end
		if isAtBase and ring > 0 and outer <= OPEN_GROUND.RADIUS and known.count < OPEN_GROUND.THINGS then
			local steps = floor(outer / OPEN_GROUND.STEP)
			for column = -steps, steps do
				for row = -steps, steps do
					local x, z = column * OPEN_GROUND.STEP, row * OPEN_GROUND.STEP
					local distance = distance2d(x, z, 0, 0)
					if distance <= outer and (distance > inner or ring == 1) then
						AddPlace(search, centre.x + x, centre.z + z, true)
					end
				end
			end
		end
		for i = places.count + 1, #places.keys do
			places.keys[i] = nil
		end
		table.sort(places.keys)
		ai.queriesLeft = ai.queriesLeft - places.count / PLACES_PER_QUERY
	end

	-- The engine lets a building replace a wreck, whose metal is then lost. It moves units away and has trees reclaimed.
	local function Fits(building, x, z, facing)
		ai.queriesLeft = ai.queriesLeft - FIT_QUERIES
		local status, featureID = spTestBuildOrder(building, x, spGetGroundHeight(x, z), z, facing)
		return status > 0 and not (featureID and FeatureDefs[Spring.GetFeatureDefID(featureID)].metal > 0)
	end

	-- Seen from the builder: towards the enemy, then along the other axis, then the two ways that lead away from there.
	local function FacingsOf(teamID, x, z)
		local first, dirX, dirZ = ai.EnemySide(teamID, x, z)
		local second = first % 2 == 1 and (dirZ < 0 and 2 or 0) or (dirX < 0 and 3 or 1)
		return { first, second, (second + 2) % 4, (first + 2) % 4 }
	end

	-- Places the building beside those that stand, as close as their gaps allow and never in the lane of a factory. It looks
	-- in growing circles around the centre of the base, or around a builder that is far from there and builds no turret for
	-- construction, and takes the place in a circle that is nearest to the builder.
	-- With a home, only places near it count. With a list of units to be near, it tries those first.
	-- Returns whether it gave an order, whether that is to build, and then its x, z and facing. A search that is not over
	-- goes on at the builder's next visit, where it stopped.
	function ai.SimpleBuildOrder(cUnitID, building, home, near)
		local teamID = ai.slotTeamID --[[@as integer]]
		local team = teams[teamID]
		local builderDefID = spGetUnitDefID(cUnitID) --[[@as integer]]
		local fromX, _, fromZ = spGetUnitPosition(cUnitID)
		---@cast fromX number
		---@cast fromZ number
		-- A builder on water may have no place for the first factory there.
		local isFirstFactory = SimpleFactoriesDefs[building] and team.factories < 1
		local crossesShore = canFly[builderDefID] or isFirstFactory
		local hasLane = SimpleFactoriesDefs[building] and ai.factoryKind[building] ~= "air"

		local factorySite = sites[ai.mainFactory[teamID]]
		local centre = factorySite or ai.commanderStart[teamID] ---@type any
		-- A turret for construction is of use only in reach of the factory, so for that a builder comes back from anywhere.
		local isAtBase = factorySite ~= nil and ai.isNanoTurret[building] == true
			or centre ~= nil and distance2d(fromX, fromZ, centre.x, centre.z) <= SEARCH.BASE_RADIUS
		centre = isAtBase and centre or { x = fromX, z = fromZ }

		-- One circle inside the last success of the team with this building, as a full base stays full. A factory first gets
		-- some steps below 1, for the circles in which it has to face the enemy.
		local search = searchRing[cUnitID]
		if not search or search.building ~= building then
			local first = hasLane and 1 - SEARCH.STRAIGHT_RINGS
				or near and near[1] and 0
				or max((isAtBase and team.lastRing[building] or 1) - 1, 1)
			search = { building = building, first = first, step = first, last = SEARCH.RINGS, turn = 1, key = 0 }
			search.isCommander = isCommander[builderDefID]
			search.width = isAtBase and team.factories < 1 and SEARCH.OPENING_WIDTH or SEARCH.RING_WIDTH
		end
		searchRing[cUnitID] = nil
		search.fromX, search.fromZ, search.gap = fromX, fromZ, gapOf[building] or 48

		CollectPlans(cUnitID, allyTeamOf[teamID])
		local facings, size = FacingsOf(teamID, fromX, fromZ), fixedSize[building] ---@type any, any
		local endsAt = ai.queriesLeft - SEARCH.QUERIES_PER_VISIT
		local lastStep = min(search.step + SEARCH.RINGS_PER_VISIT - 1, search.last)
		for step = search.step, lastStep do
			local isStraight = hasLane and step < 1
			local ring = isStraight and step + SEARCH.STRAIGHT_RINGS or step
			local units = ring == 0 and near or spGetUnitsInCylinder(centre.x, centre.z, ring * search.width, teamID)
			ai.queriesLeft = ai.queriesLeft - 1 - #units / UNITS_PER_QUERY
			for turn = search.turn, isStraight and 2 or hasLane and #facings or 1 do
				local facing = facings[turn]
				local isTurned = facing % 2 == 1
				search.halfX, search.halfZ = (isTurned and size.z or size.x) / 2, (isTurned and size.x or size.z) / 2
				CollectPlaces(search, units, ring, centre, isAtBase)
				for i = 1, places.count do
					local key = places.keys[i]
					if key >= search.key then
						local index = key % 1024
						if ai.queriesLeft <= endsAt then
							search.step, search.turn, search.key = step, turn, key - index -- the first one as far away
							searchRing[cUnitID] = search
							return false
						end
						local x, z = places.x[index], places.z[index]
						search.x, search.z = x, z
						ai.queriesLeft = ai.queriesLeft - (lanes.count + planned.count + known.count) / UNITS_PER_QUERY
						-- The cheap tests first. Where the enemy is at an angle, the nearer axis can differ from place to place.
						local isOpen = (not home or IsNearHome(home, x, z))
							and IsClearOf(planned, search, search.gap)
							and not (isStraight and ai.EnemySide(teamID, x, z) ~= facing)
						local isFree = isOpen
							and IsClearOf(lanes, search)
							and IsClearOf(known, search, search.gap)
							and IsClear(search, search.gap)
						local isAcross = isFree and not crossesShore and IsAcrossShore(builderDefID, fromX, fromZ, x, z)
						if isFree and not (isAcross and search.acrossX) then
							isFree = (not hasLane or HasExit(building, x, z, facing)) and Fits(building, x, z, facing)
							if isFree and not isAcross then
								GiveOrderAt(cUnitID, -building, x, spGetGroundHeight(x, z), z, facing, 0)
								team.lastRing[building] = isAtBase and ring > 0 and ring or team.lastRing[building]
								return true, true, x, z, facing
							elseif isFree then
								search.acrossX, search.acrossZ = x, z
							end
						end
						if isOpen and not isFree and not hasLane then -- a factory has other places after a turn
							RememberTaken(index)
						end
					end
				end
				search.key = 0
			end
			search.turn = 1
		end

		if lastStep < search.last then
			search.step = lastStep + 1
			searchRing[cUnitID] = search
		elseif search.first > 1 then
			-- The circles that it left out at the beginning.
			search.step, search.first, search.last = 1, 1, search.first - 1
			searchRing[cUnitID], team.lastRing[building] = search, nil
		elseif search.acrossX then
			-- Otherwise a builder on water whose team builds on land would stay idle.
			local x, z = search.acrossX, search.acrossZ
			GiveOrderAt(cUnitID, CMD_MOVE, x, spGetGroundHeight(x, z), z, nil, 0)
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
