-- places.lua ------------------------------------------------------------------
-- Places for buildings other than extractors.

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
		T2_RINGS = 2, -- first, in which a T2 factory may face any way to be near the turrets for construction, 0 = none
		POST_RINGS = 2, -- around the place for a gun
		BLOCK_RADIUS = 1500, -- in which a block needs room, or the building stands alone
		LONE_RING = 16, -- in which a place next to the builder will do, which may be the last thing that its team has
		LONE_SIZE = 24, -- half of what such a builder covers
		MOST_PLACES = 1023, -- per circle
		TAKEN_FRAMES = 900, -- before a place, or a search for a block or a gun, that failed is tried again
		BLOCK_FRAMES = 9000, -- after its last building, in which a block that is not full keeps its ground free
		QUERIES_PER_VISIT = 200,
		VISITS = 10, -- after which it gives up, except for the first factory; math.huge = never
	}

	-- Around the centre of a base with fewer things than this in a circle, any ground of the circle will do, too.
	local OPEN_GROUND = { THINGS = 8, RADIUS = 600, STEP = 128 }

	-- In front of a new factory: so much without any building, and where its constructor must be able to stand.
	local EXIT = { FREE = 320, STAND_AT = { 160, 320 } }

	-- A list of this many units or things takes as long as one more query, one of places with fewer of them, and the test
	-- whether a building fits somewhere as long as three.
	local UNITS_PER_QUERY, PLACES_PER_QUERY, FIT_QUERIES = 50, 10, 3

	-- Where a team wants gun turrets: beside a building near an alarm, in front of the base and beside far extractors. How
	-- many the first two get depends on the dial baseTurrets, math.huge = no limit.
	local POST = {
		ALARM_RADIUS = 600, -- around the place of an alarm
		ALARM_GUNS = 3, -- in it
		SIEGE_RADIUS = 1500, -- around the main factory, in which alarms count and fill the base with
		SIEGE_GUNS = 3, -- more than baseTurrets
		FRONT_DISTANCE = 700, -- from the main factory towards the enemy; guns this close to that place count as well
		BASE_RADIUS = 1000, -- around the main factory, in which guns count for the front, and extractors get none
		POOR_SHARE = 0.4, -- of baseTurrets for a team without income
		INCOME = 75, -- metal per second that adds as many as baseTurrets, but never more than that in all
		GUARDED_RADIUS = 500, -- around an extractor, in which one gun is enough
		OUTPOST_REACH = 1500, -- from the builder to such an extractor
	}

	-- Water deeper than this parts the builders on land from those on water.
	local SHORE_DEPTH = 20

	local max, min, floor, distance2d = math.max, math.min, math.floor, math.distance2d
	local math_abs = math.abs

	local spGetUnitsInCylinder = Spring.GetUnitsInCylinder
	local spGetUnitsInRectangle = Spring.GetUnitsInRectangle
	local spGetGroundHeight = Spring.GetGroundHeight
	local spGetUnitDefID = Spring.GetUnitDefID
	local spGetUnitPosition = Spring.GetUnitPosition
	local spTestBuildOrder = Spring.TestBuildOrder
	local spTestMoveOrder = Spring.TestMoveOrder

	local teams, allyTeamOf, searchRing, buildDistance = ai.teams, ai.allyTeamOf, ai.searchRing, ai.buildDistance
	local isCommander, canFly, fixedSize, gapOf = ai.isCommander, ai.canFly, ai.fixedSize, ai.gapOf
	local sites, laneSites, NewSite, LaneOf, FRONTS = ai.sites, ai.laneSites, ai.NewSite, ai.LaneOf, ai.FRONTS
	local SimpleFactoriesDefs, GiveOrderAt, IsNearHome = ai.SimpleFactoriesDefs, ai.GiveOrderAt, ai.IsNearHome
	local mainFactory, blockOf, isTurret = ai.mainFactory, ai.blockOf, ai.isTurret

	-- The way to a place across the shore can be long or missing. Compares the ground where the builder would stand to build.
	local function IsAcrossShore(builderDefID, x, z, placeX, placeZ)
		local dx, dz = x - placeX, z - placeZ
		local scale = min(buildDistance[builderDefID] / math.sqrt(dx * dx + dz * dz), 1)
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

	-- What the side keeps free for its blocks counts as planned, too. Full ones are there already, and one that nobody has
	-- used for long may belong to a type or a place that its team has given up. Its places are still used later, without the
	-- gap to what was built beside it by then.
	local function CollectBlocks(allyTeamID)
		for _, teamID in ipairs(ai.SimpleAITeamIDs) do
			for _, block in ipairs(allyTeamOf[teamID] == allyTeamID and teams[teamID].blocks or {}) do
				if not block.isFull and ai.slotFrame - block.usedAt < SEARCH.BLOCK_FRAMES then
					Append(planned, block)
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
		-- A block needs more room than the building that the memory is for.
		local gap, taken, now = max(site.gap, search.gap), not search.isBlock and site.taken, ai.slotFrame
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
	-- Returns also whether only a wreck is in the way.
	local function Fits(building, x, z, facing)
		ai.queriesLeft = ai.queriesLeft - FIT_QUERIES
		local status, featureID = spTestBuildOrder(building, x, spGetGroundHeight(x, z), z, facing)
		local isOnWreck = status > 0 and featureID and FeatureDefs[Spring.GetFeatureDefID(featureID)].metal > 0
		return status > 0 and not isOnWreck, isOnWreck
	end

	-- Seen from the builder: towards the enemy, then along the other axis, then the two ways that lead away from there.
	local function FacingsOf(teamID, x, z)
		local first, dirX, dirZ = ai.EnemySide(teamID, x, z)
		local second = first % 2 == 1 and (dirZ < 0 and 2 or 0) or (dirX < 0 and 3 or 1)
		return { first, second, (second + 2) % 4, (first + 2) % 4 }
	end

	-- Searches that found no room: frame until which they are not repeated. For a block by type, of a team or of a builder that
	-- is far from its base, for a gun by the place that it should be near.
	local noBlockUntil = {} ---@type table<integer, table<integer, integer?>?>
	local noPostUntil = {} ---@type table<integer, integer?>

	local function PostKey(place)
		return floor(place.x / 16) * 4096 + floor(place.z / 16)
	end

	-- Places the building in a block of its type, or beside those that stand, in growing circles around the base, or around a
	-- builder far from there. In a circle the place nearest to the builder wins. The first of a block needs room for all of it.
	-- With a home only places near it count, units to be near come first, and a place to be `at` is not left far behind.
	-- Returns whether it gave an order, whether that is to build, and then its x, z and facing. A search that is not over
	-- goes on at the builder's next visit, where it stopped.
	function ai.SimpleBuildOrder(cUnitID, building, home, near, at)
		local teamID = ai.slotTeamID --[[@as integer]]
		local team = teams[teamID]
		local builderDefID = spGetUnitDefID(cUnitID) --[[@as integer]]
		local fromX, _, fromZ = spGetUnitPosition(cUnitID)
		---@cast fromX number
		---@cast fromZ number
		-- A builder on water may have no place for the first factory there.
		local isFirstFactory = SimpleFactoriesDefs[building] and team.factories < 1
		local crossesShore = canFly[builderDefID] or isFirstFactory
		local hasLane = SimpleFactoriesDefs[building] and ai.factoryKind[building] ~= "air" ---@type boolean?

		local factorySite = sites[mainFactory[teamID]]
		local centre = at or factorySite or ai.commanderStart[teamID] ---@type any
		-- A turret for construction is of use only in reach of the factory and a T2 factory only in reach of such turrets, so
		-- for these a builder comes back from anywhere.
		local isNano, isT2 = ai.isNanoTurret[building], SEARCH.T2_RINGS > 0 and ai.isAdvancedFactory[building]
		local isAtBase = at ~= nil
			or factorySite ~= nil and (isNano or isT2) == true
			or centre ~= nil and distance2d(fromX, fromZ, centre.x, centre.z) <= SEARCH.BASE_RADIUS
		centre = isAtBase and centre or { x = fromX, z = fromZ }

		CollectPlans(cUnitID, allyTeamOf[teamID])
		local block, failed = not at and blockOf[building], nil ---@type any, any
		if block then
			local x, z, facing = ai.BlockPlace(cUnitID, building, home, function(slot)
				return IsClearOf(planned, slot)
					and IsClearOf(lanes, slot)
					and (crossesShore or not IsAcrossShore(builderDefID, fromX, fromZ, slot.x, slot.z))
			end)
			if x and z then
				searchRing[cUnitID] = nil
				GiveOrderAt(cUnitID, -building, x, spGetGroundHeight(x, z), z, facing, 0)
				return true, true, x, z, facing
			end
			local searcher = isAtBase and -1 - teamID or cUnitID
			failed = noBlockUntil[searcher] or {}
			noBlockUntil[searcher] = failed
		end
		CollectBlocks(allyTeamOf[teamID])

		-- One circle inside the last success of the team with this building, as a full base stays full. A factory first gets
		-- some steps below 1, for the circles in which it has to face the enemy, and before those a T2 factory its own.
		local search = searchRing[cUnitID]
		if not search or search.building ~= building then
			local isBlock = failed ~= nil and ai.slotFrame >= (failed[building] or 0)
			local isShort = at or isBlock
			local first = hasLane and 1 - SEARCH.STRAIGHT_RINGS - (isT2 and SEARCH.T2_RINGS or 0)
				or near and near[1] and 0
				or max((isAtBase and not isShort and team.lastRing[building] or 1) - 1, 1)
			search =
				{ building = building, first = first, step = first, last = SEARCH.RINGS, turn = 1, key = 0, visits = 0 }
			search.isCommander, search.isBlock = isCommander[builderDefID], isBlock
			search.width = isAtBase and team.factories < 1 and SEARCH.OPENING_WIDTH or SEARCH.RING_WIDTH
			if isShort then
				search.last = at and SEARCH.POST_RINGS or isNano and 1 or floor(SEARCH.BLOCK_RADIUS / search.width)
			end
		end
		searchRing[cUnitID], search.visits = nil, search.visits + 1
		if search.visits > SEARCH.VISITS and not isFirstFactory then
			search.step, search.first, search.last = 1, 0, 0 -- no circle is left
		end
		local nearest = at or isT2 and factorySite or { x = fromX, z = fromZ } -- the best place of a circle is close to this
		search.fromX, search.fromZ, search.gap = nearest.x, nearest.z, gapOf[building] or 48

		local facings, size = FacingsOf(teamID, nearest.x, nearest.z), fixedSize[building] ---@type any, any
		local endsAt = ai.queriesLeft - SEARCH.QUERIES_PER_VISIT
		local lastStep = min(search.step + SEARCH.RINGS_PER_VISIT - 1, search.last)
		for step = search.step, lastStep do
			local isStraight, ring = false, step
			if hasLane and step < 1 then
				isStraight = step > -SEARCH.STRAIGHT_RINGS
				ring = step + SEARCH.STRAIGHT_RINGS + (isStraight and 0 or SEARCH.T2_RINGS)
			end
			local units = ring == 0 and near or spGetUnitsInCylinder(centre.x, centre.z, ring * search.width, teamID)
			ai.queriesLeft = ai.queriesLeft - 1 - #units / UNITS_PER_QUERY
			for turn = search.turn, isStraight and 2 or hasLane and #facings or 1 do
				local facing = facings[turn]
				local isTurned = facing % 2 == 1
				search.halfX, search.halfZ = (isTurned and size.z or size.x) / 2, (isTurned and size.x or size.z) / 2
				local slotX, slotZ = 0, 0 ---@type number, number from the middle of a block to that of its first slot
				if search.isBlock then
					local halfX, halfZ = search.halfX, search.halfZ
					search.halfX = halfX * (isTurned and block.rows or block.columns)
					search.halfZ = halfZ * (isTurned and block.columns or block.rows)
					slotX, slotZ = halfX - search.halfX, halfZ - search.halfZ
				end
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
						x, z = x + slotX, z + slotZ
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
								if search.isBlock then
									ai.StartBlock(teamID, building, search.x, search.z, facing)
								elseif isAtBase and not at and ring > 0 then
									team.lastRing[building] = ring
								end
								return true, true, x, z, facing
							elseif isFree then
								search.acrossX, search.acrossZ = x, z
							end
						end
						-- A factory has other places after a turn, and a single building beside a place without room for a block.
						if isOpen and not (isFree or hasLane or search.isBlock) then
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
		elseif search.isBlock then
			failed[building] = ai.slotFrame + SEARCH.TAKEN_FRAMES
			searchRing[cUnitID] = {} -- the next visit looks for a place for this building alone
		else
			if at and not home then -- also across the shore, or a ship would try to get there for ever
				noPostUntil[PostKey(at)] = ai.slotFrame + SEARCH.TAKEN_FRAMES
			end
			if search.acrossX then
				-- Otherwise a builder on water whose team builds on land would stay idle.
				local x, z = search.acrossX, search.acrossZ
				GiveOrderAt(cUnitID, CMD.MOVE, x, spGetGroundHeight(x, z), z, nil, 0)
				return true
			end
		end
		return false
	end

	local turretDefs = {} ---@type integer[] the order does not matter
	for unitDefID in pairs(isTurret) do
		turretDefs[#turretDefs + 1] = unitDefID
	end
	local guns = { count = 0 } ---@type table<any, any> sites of the team's gun turrets, also of those on their way

	local function CollectGuns(teamID)
		guns.count = 0
		local units = Spring.GetTeamUnitsByDefs(teamID, turretDefs)
		ai.queriesLeft = ai.queriesLeft - 1 - #units / UNITS_PER_QUERY
		for i = 1, #units do
			local site = sites[units[i]] -- none of one that was dying when the team was adopted
			if site then
				Append(guns, site)
			end
		end
		for _, plan in pairs(ai.plans) do -- the order does not matter
			if plan.teamID == teamID and isTurret[plan.defID] then
				Append(guns, plan.site)
			end
		end
	end

	-- Also those near a second place, but each one only once.
	local function GunsNear(place, radius, place2, radius2)
		local count = 0
		for i = 1, guns.count do
			local gun = guns[i]
			local isNear = distance2d(gun.x, gun.z, place.x, place.z) <= radius
				or place2 and distance2d(gun.x, gun.z, place2.x, place2.z) <= radius2
			count = count + (isNear and 1 or 0)
		end
		return count
	end

	local function HasRoom(place)
		return ai.slotFrame >= (noPostUntil[PostKey(place)] or 0)
	end

	-- What the team has in the circle that is nearest to the place, of what passes the test.
	local function NearestSite(teamID, circle, radius, x, z, IsWanted)
		local units = spGetUnitsInCylinder(circle.x, circle.z, radius, teamID)
		ai.queriesLeft = ai.queriesLeft - 1 - #units / UNITS_PER_QUERY
		local best, bestDistance = nil, math.huge ---@type SimpleAISite?, number
		for i = 1, #units do
			local site = sites[units[i]]
			if site and distance2d(site.x, site.z, x, z) < bestDistance and IsWanted(site) then
				best, bestDistance = site, distance2d(site.x, site.z, x, z)
			end
		end
		return best
	end

	-- Round 4, open: the places for one gun turret each.
	function ai.BasePosts(_teamID)
		return {}
	end

	-- Round 4, open: where the builder should build the next radar, nil for nowhere.
	function ai.RadarPost(_teamID, _unitID)
		return nil
	end

	-- Where the next gun turret of the team should stand, and why: nil while no place needs one.
	function ai.GunPost(teamID, unitID)
		local x, _, z = spGetUnitPosition(unitID)
		---@cast x number
		---@cast z number
		local team, most = teams[teamID], ai.levelOf[teamID].baseTurrets
		local base = sites[mainFactory[teamID]] or ai.commanderStart[teamID] ---@type any
		if not base then
			return nil
		end
		CollectGuns(teamID)

		local alarm = ai.GetAlarm(teamID)
		if
			alarm
			and distance2d(alarm.x, alarm.z, base.x, base.z) <= POST.SIEGE_RADIUS
			and GunsNear(alarm, POST.ALARM_RADIUS) < POST.ALARM_GUNS
			and GunsNear(base, POST.SIEGE_RADIUS) < most + POST.SIEGE_GUNS
		then
			local site = NearestSite(teamID, alarm, POST.ALARM_RADIUS, x, z, HasRoom)
			if site then
				return "alarm", site.x, site.z
			end
		end

		local _, dirX, dirZ = ai.EnemySide(teamID, base.x, base.z)
		local front = { x = base.x + dirX * POST.FRONT_DISTANCE, z = base.z + dirZ * POST.FRONT_DISTANCE }
		local wanted = floor(most * min(1, POST.POOR_SHARE + team.metalIncome / POST.INCOME))
		if HasRoom(front) and GunsNear(base, POST.BASE_RADIUS, front, POST.FRONT_DISTANCE) < wanted then
			return "front", front.x, front.z
		end

		local builderDefID = spGetUnitDefID(unitID) --[[@as integer]]
		local extractor = not isCommander[builderDefID] -- too far for one
			and NearestSite(teamID, { x = x, z = z }, POST.OUTPOST_REACH, x, z, function(site)
				return ai.SimpleExtractorDefs[spGetUnitDefID(site.unitID)]
					and distance2d(site.x, site.z, base.x, base.z) > POST.BASE_RADIUS
					and GunsNear(site, POST.GUARDED_RADIUS) == 0
					and HasRoom(site)
					and ai.IsSafe(site.x, site.z, teamID)
			end)
		if extractor then
			return "outpost", extractor.x, extractor.z
		end
		return nil
	end

	ai.Fits = Fits
end
