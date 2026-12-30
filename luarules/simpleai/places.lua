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

	-- A list of this many units or things takes as long as one more query, one of places with fewer of them, and the test
	-- whether a building fits somewhere as long as three.
	local UNITS_PER_QUERY, PLACES_PER_QUERY, FIT_QUERIES = 50, 10, 3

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
	-- With a home, only places near it count. With a list of units to be near, it tries those first. `at` is for a place
	-- to be near, as that of ai.GunPost, and does nothing yet.
	-- Returns whether it gave an order, whether that is to build, and then its x, z and facing. A search that is not over
	-- goes on at the builder's next visit, where it stopped.
	function ai.SimpleBuildOrder(cUnitID, building, home, near, _at)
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
			GiveOrderAt(cUnitID, CMD.MOVE, x, spGetGroundHeight(x, z), z, nil, 0)
			return true
		end
		return false
	end

	-- Where the next gun turret should stand, and why: nil while no place needs one.
	function ai.GunPost()
		return nil
	end

	ai.Fits = Fits
end
