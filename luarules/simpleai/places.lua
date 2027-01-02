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
		POST_RINGS = 2, -- around the place for a gun or a radar
		BLOCK_RADIUS = 1500, -- in which a block needs room, or the building stands alone
		LONE_RING = 16, -- in which a place next to the builder will do, which may be the last thing that its team has
		LONE_SIZE = 24, -- half of what such a builder covers
		MOST_PLACES = 1023, -- per circle
		TAKEN_FRAMES = 900, -- before a place, or a search for a block, a gun or a radar, that failed is tried again
		BLOCK_FRAMES = 9000, -- after its last building, in which a block that is not full keeps its ground free
		QUERIES_PER_VISIT = 200,
		VISITS = 10, -- after which it gives up; math.huge = never
		FACTORY_VISITS = 40, -- the same for a factory, but not for the first one of a team
	}

	-- Around the centre of a base with fewer things than this in a circle, any ground of the circle will do, too.
	local OPEN_GROUND = { THINGS = 8, RADIUS = 600, STEP = 128 }

	-- For a factory that needs water any place that is deep enough will do, so far out, as the base stands on land. 0 = only
	-- beside what stands there.
	local OPEN_WATER = { RADIUS = 1800, STEP = 256 }

	-- In front of a new factory: so much without any building, and where its constructor must be able to stand.
	local EXIT = { FREE = 320, STAND_AT = { 160, 320 } }

	-- A list of this many units or things takes as long as one more query, one of places with fewer of them, and the test
	-- whether a building fits somewhere as long as three.
	local UNITS_PER_QUERY, PLACES_PER_QUERY, FIT_QUERIES = 50, 10, 3

	-- Where a team wants gun turrets: beside a building near an alarm, around the base and beside far extractors. How many
	-- the first two get depends on the dial baseTurrets, math.huge = no limit.
	local POST = {
		ALARM_RADIUS = 600, -- around the place of an alarm
		ALARM_GUNS = 3, -- in it
		SIEGE_RADIUS = 1500, -- around the main factory, in which alarms count and fill the base with
		SIEGE_GUNS = 3, -- more than baseTurrets
		BASE_RADIUS = 1000, -- around the main factory, in which buildings belong to the base
		OUTSIDE = 150, -- from the furthest building of the base in a direction to the post there
		LEAST_DISTANCE = 450, -- of a post from the main factory; the most is BASE_RADIUS
		AROUND_RADIUS = 1300, -- around the main factory, in which a gun fills a post
		DROPPED_RADIUS = 300, -- a post that the edge of the map moves this close to the main factory is left out
		POOR_SHARE = 0.4, -- of baseTurrets for a team without income
		INCOME = 75, -- metal per second that adds as many as baseTurrets, but never more than that in all
		GUARDED_RADIUS = 500, -- around an extractor, in which one gun is enough
		OUTPOST_REACH = 1500, -- from the builder to such an extractor
	}

	-- A gun turret before an extractor outside of the base, as many as the dial `outposts` says: before the team has so many
	-- EXTRACTORS only where one was lost, at so much DISTANCE from it towards the enemy, between LEAST and MOST, and so much
	-- of the way AHEAD.
	local OUTPOST = { EXTRACTORS = 16, DISTANCE = 200, LEAST = 140, MOST = 330, AHEAD = 0.4 } ---@type table<string, number>

	-- Turrets for construction reach a factory from SLACK less than their build distance. EACH = false: only the main factory
	-- gets any. IN_REACH = false: one may also stand out of reach of its factory.
	local NANO = { SLACK = 30, EACH = true, IN_REACH = true } ---@type table<string, any>

	-- Shares of the range of a gun: what it keeps to the other guns of its team, within these limits, and to the edge of the
	-- map. SPACING and LEAST_SPACING = 0: they may stand side by side. EDGE = 0: also at the edge.
	local GUN = { SPACING = 0.75, LEAST_SPACING = 320, MOST_SPACING = 600, EDGE = 0.6 }

	-- The posts around a base, the most urgent first: towards the enemy, to both sides, behind it and between these. Each
	-- one by its part towards the enemy and its part to the side.
	local DIAGONAL = math.sqrt(0.5)
	local DIRECTIONS = {
		{ 1, 0 },
		{ 0, 1 },
		{ 0, -1 },
		{ -1, 0 },
		{ DIAGONAL, DIAGONAL },
		{ DIAGONAL, -DIAGONAL },
		{ -DIAGONAL, DIAGONAL },
		{ -DIAGONAL, -DIAGONAL },
	}
	local SECTOR_SLOPE = math.sqrt(2) - 1 -- tangent of half an eighth of a circle

	-- Factories, extractors, guns outside of the base and the forward point want a radar of their side within the RANGE.
	-- RISES are the distances from such a place at which the highest ground is looked for.
	local RADAR = {
		RANGE = 1250,
		REACH = 2000, -- from the builder to the building
		FORWARD_REACH = 3000, -- from the builder to the forward point, 0 = that wants none
		LIST_FRAMES = 450, -- between two looks for what has none
		EXTRACTORS = 4, -- that a team has before its first radar, except by a builder without anything else to do
		RISES = { 200, 400 },
		STEPS = 8, -- on the way there, on each of which the builder must be able to stand
	}

	-- Water deeper than this parts the builders on land from those on water.
	local SHORE_DEPTH = 20

	local METAL_SPOT_RADIUS = 128 -- an extractor this close to a place is the one that was built there

	local max, min, floor, clamp, distance2d = math.max, math.min, math.floor, math.clamp, math.distance2d
	local math_abs = math.abs
	local mapSizeX = Game.mapSizeX --[[@as number]]
	local mapSizeZ = Game.mapSizeZ --[[@as number]]

	local spGetTeamUnitsByDefs = Spring.GetTeamUnitsByDefs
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
	local groundRange, IsReachable, IsSafe, IsClosed = ai.groundRange, ai.IsReachable, ai.IsSafe, ai.IsClosed

	---@return boolean
	local function IsWithin(place, x, z, radius)
		return distance2d(place.x, place.z, x, z) <= radius
	end

	-- The way to a place across the shore can be long or missing. Compares the ground where the builder would stand to build.
	local function IsAcrossShore(builderDefID, x, z, placeX, placeZ)
		local dx, dz = x - placeX, z - placeZ
		local scale = min(buildDistance[builderDefID] / math.sqrt(dx * dx + dz * dz), 1)
		local standHeight = spGetGroundHeight(placeX + dx * scale, placeZ + dz * scale)
		return (standHeight < -SHORE_DEPTH) ~= (spGetGroundHeight(x, z) < -SHORE_DEPTH)
	end

	-- Whether the ground lets the builder come near enough from x, z.
	---@return boolean
	local function CanWorkAt(builderDefID, x, z, placeX, placeZ)
		return ai.CanStandNear(builderDefID, placeX, placeZ, buildDistance[builderDefID], x, z)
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

	local function KeepsItsGround(block)
		return ai.slotFrame - block.usedAt < SEARCH.BLOCK_FRAMES
	end

	-- What the side keeps free for its blocks counts as planned, too. Full ones are there already, and one that nobody has
	-- used for long may belong to a type or a place that its team has given up. Its places are still used later.
	local function CollectBlocks(allyTeamID)
		for _, teamID in ipairs(ai.SimpleAITeamIDs) do
			for _, block in ipairs(allyTeamOf[teamID] == allyTeamID and teams[teamID].blocks or {}) do
				if not block.isFull and KeepsItsGround(block) then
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

	local function IsInBlock(block, site)
		return site.defID == block.defID
			and math_abs(site.x - block.x) < block.halfX
			and math_abs(site.z - block.z) < block.halfZ
	end

	-- The same for all of the side that stands there, but not in the block. An enemy's buildings are for the engine's own
	-- test.
	local function IsClear(area, gap, block)
		local allyTeamID = allyTeamOf[ai.slotTeamID]
		local reachX, reachZ = area.halfX + widestHalf + widestGap, area.halfZ + widestHalf + widestGap
		local units = spGetUnitsInRectangle(area.x - reachX, area.z - reachZ, area.x + reachX, area.z + reachZ)
		standing.count = 0
		for i = 1, #units do
			local site = sites[units[i]]
			if site and site.allyTeamID == allyTeamID and not (block and IsInBlock(block, site)) then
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
		local waterHeight = search.waterHeight ---@type number?
		local isOpenGround = outer <= OPEN_GROUND.RADIUS and known.count < OPEN_GROUND.THINGS
		if isAtBase and ring > 0 and (isOpenGround or (waterHeight and outer <= OPEN_WATER.RADIUS)) then
			local stepSize = isOpenGround and OPEN_GROUND.STEP or OPEN_WATER.STEP
			local steps = floor(outer / stepSize)
			for column = -steps, steps do
				for row = -steps, steps do
					local x, z = column * stepSize, row * stepSize
					local distance = distance2d(x, z, 0, 0)
					local isInRing = distance <= outer and (distance > inner or ring == 1)
					x, z = centre.x + x, centre.z + z
					if isInRing and not (waterHeight and spGetGroundHeight(x, z) > waterHeight) then
						AddPlace(search, x, z, not search.at)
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
	-- is far from its base, for a gun or a radar by its post.
	local noBlockUntil = {} ---@type table<integer, table<integer, integer?>?>
	local noPostUntil = {} ---@type table<integer, integer?>
	local noNanoUntil = {} ---@type table<integer, integer?> the same for a turret for construction, by its factory

	---@class SimpleAIPost: SimpleAIPlace where a gun turret or a radar is wanted
	---@field kind "alarm" | "front" | "base" | "outpost" | nil nil for a radar
	---@field defID integer? the gun turret that the builder can build there
	---@field sector integer? of one around the base, which moves when the base grows
	---@field base SimpleAIBase? with the sector
	---@field extractor SimpleAIPlace? the one that it is before, of OutpostPost

	-- The same number for a post as long as it is the same one: by team and sector, or by the ground.
	local function PostKey(post)
		local place = post.extractor or post
		return post.sector and -(#DIRECTIONS * post.base.teamID + post.sector)
			or floor(place.x / 16) * 4096 + floor(place.z / 16)
	end

	local function HasRoom(post)
		return ai.slotFrame >= (noPostUntil[PostKey(post)] or 0)
	end

	-- For all builders, when no place was found there or when one could not get to it.
	function ai.ClosePost(post)
		noPostUntil[PostKey(post)] = ai.slotFrame + SEARCH.TAKEN_FRAMES
	end

	local turretDefs = {} ---@type integer[] the order does not matter
	for unitDefID in pairs(isTurret) do
		turretDefs[#turretDefs + 1] = unitDefID
	end
	local guns = { count = 0 } ---@type table<any, any> sites of the team's gun turrets, also of those on their way

	local function CollectGuns(teamID)
		guns.count = 0
		local units = spGetTeamUnitsByDefs(teamID, turretDefs)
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

	local function GunsNear(x, z, radius)
		local count = 0
		for i = 1, guns.count do
			count = count + (distance2d(guns[i].x, guns[i].z, x, z) <= radius and 1 or 0)
		end
		return count
	end

	-- The eighth of the circle around the base in which the place lies, as an index of DIRECTIONS.
	local function SectorOf(base, x, z)
		local dx, dz = x - base.x, z - base.z
		local ahead, aside = dx * base.dirX + dz * base.dirZ, dz * base.dirX - dx * base.dirZ
		if math_abs(aside) <= SECTOR_SLOPE * math_abs(ahead) then
			return ahead > 0 and 1 or 4
		elseif math_abs(ahead) <= SECTOR_SLOPE * math_abs(aside) then
			return aside > 0 and 2 or 3
		end
		return (ahead > 0 and 5 or 7) + (aside > 0 and 0 or 1)
	end

	-- On the enemy's side of the extractor, neither beside it nor out of range of it.
	local function IsBefore(extractor, x, z, range)
		local _, dirX, dirZ = ai.EnemySide(ai.slotTeamID --[[@as integer]], extractor.x, extractor.z)
		local distance = distance2d(extractor.x, extractor.z, x, z)
		local ahead = (x - extractor.x) * dirX + (z - extractor.z) * dirZ
		return distance >= OUTPOST.LEAST and distance <= min(OUTPOST.MOST, range) and ahead >= OUTPOST.AHEAD * distance
	end

	-- Whether the gun may stand at a place near its post: apart from the others, not at the edge of the map, and where it
	-- fills the post, or the next one would get the same.
	local function IsGunPlace(post, gunDefID, x, z)
		local range, base = groundRange[gunDefID], post.base ---@type number, SimpleAIBase?
		local margin, spacing = GUN.EDGE * range, clamp(GUN.SPACING * range, GUN.LEAST_SPACING, GUN.MOST_SPACING)
		if post.extractor then
			return IsBefore(post.extractor, x, z, range) and GunsNear(x, z, spacing) == 0
		elseif x ~= clamp(x, margin, mapSizeX - margin) or z ~= clamp(z, margin, mapSizeZ - margin) then
			return false
		elseif base and not (SectorOf(base, x, z) == post.sector and IsWithin(base, x, z, POST.AROUND_RADIUS)) then
			return false
		elseif post.kind == "outpost" and not IsWithin(post, x, z, POST.GUARDED_RADIUS) then
			return false
		end
		return GunsNear(x, z, spacing) == 0
	end

	-- Places the building in a block of its type, or beside those that stand, in growing circles around the base, or around a
	-- builder far from there. In a circle the place nearest to the builder wins. The first of a block needs room for all of it.
	-- With a home only places near it count, units to be near come first, and with a post, `at`, the nearest place to that
	-- wins, on open ground too. Returns whether it gave an order, whether that is to build, and then its x, z and facing. A
	-- search that is not over goes on at the builder's next visit, where it stopped, unless that is for another post.
	function ai.SimpleBuildOrder(cUnitID, building, home, near, at)
		local teamID = ai.slotTeamID --[[@as integer]]
		local team = teams[teamID]
		local builderDefID = spGetUnitDefID(cUnitID) --[[@as integer]]
		local fromX, _, fromZ = spGetUnitPosition(cUnitID)
		---@cast fromX number
		---@cast fromZ number
		-- A builder on water may have no place for the first factory there.
		local isFirstFactory = SimpleFactoriesDefs[building] and team.factories < 1
		local crossesShore = canFly[builderDefID] or isFirstFactory or ai.GroundOf(builderDefID) == "both"
		local hasLane = SimpleFactoriesDefs[building] and ai.factoryKind[building] ~= "air" ---@type boolean?

		local search = searchRing[cUnitID] ---@type any
		local lastPost = search and search.at
		if search and (search.building ~= building or (lastPost and PostKey(lastPost)) ~= (at and PostKey(at))) then
			search = nil
		end
		at = search and lastPost or at -- the base can have grown since the last visit
		local isGun = at and isTurret[building]
		if isGun then
			CollectGuns(teamID)
		end

		-- A turret for construction is of use only in reach of a factory and a T2 factory only in reach of such turrets, so
		-- for these a builder comes back from anywhere.
		local isNano, isT2 = ai.isNanoTurret[building], SEARCH.T2_RINGS > 0 and ai.isAdvancedFactory[building]
		local nanoSite = isNano and sites[search and search.factoryID or near and near[1]] or nil
		local factorySite = nanoSite or sites[mainFactory[teamID]]
		local nanoReach = isNano and NANO.IN_REACH and factorySite and buildDistance[building] - NANO.SLACK ---@type any
		local centre = at or factorySite or ai.commanderStart[teamID] ---@type any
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
					and (not nanoReach or IsWithin(factorySite, slot.x, slot.z, nanoReach))
					and not IsClosed(teamID, builderDefID, slot.x, slot.z)
					and not IsClosed(teamID, building, slot.x, slot.z, "room")
					and (crossesShore or not IsAcrossShore(builderDefID, fromX, fromZ, slot.x, slot.z))
					and CanWorkAt(builderDefID, fromX, fromZ, slot.x, slot.z)
			end, function(slot) -- others can stand beside a block that has given its ground up
				return KeepsItsGround(slot.block) or IsClear(slot, slot.block.gap, slot.block)
			end, isNano and factorySite or nil)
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
		if not search then
			local isBlock = failed ~= nil and ai.slotFrame >= (failed[building] or 0)
			local isShort = at or isBlock
			local first = hasLane and 1 - SEARCH.STRAIGHT_RINGS - (isT2 and SEARCH.T2_RINGS or 0)
				or near and near[1] and 0
				or max((isAtBase and not isShort and team.lastRing[building] or 1) - 1, 1)
			search =
				{ building = building, first = first, step = first, last = SEARCH.RINGS, turn = 1, key = 0, visits = 0 }
			search.isCommander, search.isBlock, search.at = isCommander[builderDefID], isBlock, at
			search.factoryID = nanoSite and nanoSite.unitID
			local highest = hasLane and ai.maxGroundHeight[building] or 0
			search.waterHeight = highest < 0 and highest or nil
			local width = isAtBase and team.factories < 1 and SEARCH.OPENING_WIDTH or SEARCH.RING_WIDTH
			search.width = width
			if isShort then
				search.last = at and SEARCH.POST_RINGS or isNano and 1 or floor(SEARCH.BLOCK_RADIUS / width)
			elseif nanoReach then
				search.last = math.ceil(nanoReach / width)
			end
		end
		searchRing[cUnitID], search.visits = nil, search.visits + 1
		local mostVisits = SimpleFactoriesDefs[building] and SEARCH.FACTORY_VISITS or SEARCH.VISITS
		if search.visits > mostVisits and not isFirstFactory then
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
							and (not isGun or IsGunPlace(at, building, x, z))
							and (not nanoReach or IsWithin(factorySite, x, z, nanoReach))
							and not IsClosed(teamID, builderDefID, x, z)
							and not IsClosed(teamID, building, x, z, "room")
							and IsClearOf(planned, search, search.gap)
							and not (isStraight and ai.EnemySide(teamID, x, z) ~= facing)
						local isFree = isOpen
							and IsClearOf(lanes, search)
							and IsClearOf(known, search, search.gap)
							and IsClear(search, search.gap)
						local isAcross = isFree and not crossesShore and IsAcrossShore(builderDefID, fromX, fromZ, x, z)
						if isFree and not (isAcross and search.acrossX) then
							isFree = (not hasLane or HasExit(building, x, z, facing)) and Fits(building, x, z, facing)
							if isFree and not (isFirstFactory or CanWorkAt(builderDefID, fromX, fromZ, x, z)) then
								isFree, isOpen = false, false -- others may get there, so it does not count as taken
							end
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
				ai.ClosePost(at)
			end
			if nanoSite and not home then
				noNanoUntil[nanoSite.unitID] = ai.slotFrame + SEARCH.TAKEN_FRAMES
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

	---@class SimpleAIBase: SimpleAIPlace
	---@field teamID integer
	---@field frame integer turn in which it was worked out
	---@field dirX number towards the enemy
	---@field dirZ number
	---@field reach table<integer, number> index of DIRECTIONS -> distance of its furthest building there, except guns

	local baseOf = {} ---@type table<integer, SimpleAIBase?> by teamID, of its last turn

	-- Around the main factory or, without one, where the commander started. Nil for a team that has neither.
	---@return SimpleAIBase?
	local function BaseOf(teamID)
		local centre, last = sites[mainFactory[teamID]] or ai.commanderStart[teamID], baseOf[teamID] ---@type any, any
		if not centre or (last and last.frame == ai.slotFrame and last.x == centre.x and last.z == centre.z) then
			return centre and last
		end
		local _, dirX, dirZ = ai.EnemySide(teamID, centre.x, centre.z)
		local reach = {} ---@type table<integer, number>
		local base = { x = centre.x, z = centre.z, teamID = teamID, frame = ai.slotFrame, dirX = dirX, dirZ = dirZ }
		base.reach, baseOf[teamID] = reach, base
		local units = spGetUnitsInCylinder(base.x, base.z, POST.BASE_RADIUS, teamID)
		ai.queriesLeft = ai.queriesLeft - 1 - #units / UNITS_PER_QUERY
		for i = 1, #units do
			local site = sites[units[i]]
			if site and not isTurret[site.defID] then
				local sector = SectorOf(base, site.x, site.z)
				reach[sector] = max(reach[sector] or 0, distance2d(site.x, site.z, base.x, base.z))
			end
		end
		return base
	end

	-- Those around the base that wait for a gun, the emptiest first. Each one gets one, or more when the team may have more
	-- than there are posts. Further ones, as after an alarm, do not count for the others.
	---@return SimpleAIPost[]
	local function OpenBasePosts(base)
		local level, team = ai.levelOf[base.teamID], teams[base.teamID]
		local income = team.metalIncome - team.receivedIncome
		local share = min(1, POST.POOR_SHARE + income / POST.INCOME) ---@type number
		local fromIncome = floor(level.baseTurrets * share) ---@type number
		local wanted = min(level.baseTurrets, max(level.leastTurrets, fromIncome))
		local each, counts, filled = math.ceil(wanted / #DIRECTIONS), {}, 0
		for i = 1, guns.count do
			local gun = guns[i]
			if IsWithin(base, gun.x, gun.z, POST.AROUND_RADIUS) then
				local sector = SectorOf(base, gun.x, gun.z)
				counts[sector] = (counts[sector] or 0) + 1
				filled = filled + (counts[sector] <= each and 1 or 0)
			end
		end
		local posts = {} ---@type SimpleAIPost[]
		for sector, direction in ipairs(filled < wanted and DIRECTIONS or {}) do
			if (counts[sector] or 0) < each then
				local outside = (base.reach[sector] or 0) + POST.OUTSIDE
				local distance = clamp(outside, POST.LEAST_DISTANCE, POST.BASE_RADIUS)
				local ahead, aside = direction[1] * distance, direction[2] * distance
				posts[#posts + 1] = {
					kind = sector == 1 and "front" or "base",
					x = base.x + ahead * base.dirX - aside * base.dirZ,
					z = base.z + ahead * base.dirZ + aside * base.dirX,
					sector = sector,
					base = base,
				}
			end
		end
		table.sort(posts, function(a, b)
			local countA, countB = counts[a.sector] or 0, counts[b.sector] or 0
			return countA < countB or (countA == countB and a.sector < b.sector)
		end)
		return posts
	end

	-- Moves the post of a base away from the edge of the map. False when no gun there would fill it.
	local function FitsMap(post, gunDefID)
		local margin, base = GUN.EDGE * groundRange[gunDefID], post.base
		post.x = clamp(post.x, margin, mapSizeX - margin)
		post.z = clamp(post.z, margin, mapSizeZ - margin)
		return not IsWithin(base, post.x, post.z, POST.DROPPED_RADIUS) and SectorOf(base, post.x, post.z) == post.sector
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

	-- The post for the next gun turret of the team, nil while none needs one that this builder has. The gun is the one that
	-- fits the income for the front and the cheapest one for all else, so that builders with only that can fill the others.
	---@param frontGun integer?
	---@param cheapGun integer?
	---@return SimpleAIPost?
	function ai.GunPost(teamID, unitID, frontGun, cheapGun)
		local base = cheapGun and BaseOf(teamID)
		if not (base and cheapGun) then
			return nil
		end
		local x, _, z = spGetUnitPosition(unitID)
		---@cast x number
		---@cast z number
		local builderDefID = spGetUnitDefID(unitID) --[[@as integer]]
		local ground = ai.GroundOf(builderDefID)
		CollectGuns(teamID)

		local alarm = ai.GetAlarm(teamID)
		if
			alarm
			and IsWithin(base, alarm.x, alarm.z, POST.SIEGE_RADIUS)
			and GunsNear(alarm.x, alarm.z, POST.ALARM_RADIUS) < POST.ALARM_GUNS
			and GunsNear(base.x, base.z, POST.SIEGE_RADIUS) < ai.levelOf[teamID].baseTurrets + POST.SIEGE_GUNS
		then
			local site = NearestSite(teamID, alarm, POST.ALARM_RADIUS, x, z, HasRoom)
			if site then
				return { kind = "alarm", x = site.x, z = site.z, defID = cheapGun }
			end
		end

		for _, post in ipairs(OpenBasePosts(base)) do
			local gunDefID = post.kind == "front" and frontGun or cheapGun
			local isPossible = (post.kind ~= "front" or frontGun) and HasRoom(post) and FitsMap(post, gunDefID)
			isPossible = isPossible and IsSafe(post.x, post.z, teamID)
			isPossible = isPossible and not IsClosed(teamID, builderDefID, post.x, post.z)
			if isPossible and IsReachable(ground, x, z, post.x, post.z) then
				post.defID = gunDefID
				return post
			end
		end

		local extractor = not isCommander[builderDefID] -- too far for one
			and NearestSite(teamID, { x = x, z = z }, POST.OUTPOST_REACH, x, z, function(site)
				return ai.SimpleExtractorDefs[site.defID]
					and not IsWithin(base, site.x, site.z, POST.BASE_RADIUS)
					and GunsNear(site.x, site.z, POST.GUARDED_RADIUS) == 0
					and HasRoom(site)
					and IsSafe(site.x, site.z, teamID)
					and not IsClosed(teamID, builderDefID, site.x, site.z)
			end)
		return extractor and { kind = "outpost", x = extractor.x, z = extractor.z, defID = cheapGun } or nil
	end

	-- The post for that gun turret when the base has none, none of them on its way either.
	---@param gunDefID integer
	---@return SimpleAIPost?
	function ai.FirstGunPost(teamID, unitID, gunDefID)
		local base = BaseOf(teamID)
		CollectGuns(teamID)
		if not base or GunsNear(base.x, base.z, POST.AROUND_RADIUS) > 0 then
			return nil
		end
		local post = ai.GunPost(teamID, unitID, gunDefID, gunDefID)
		return post and post.kind ~= "outpost" and post or nil
	end

	local function ListOf(defs)
		local list = {} ---@type integer[] the order does not matter
		for unitDefID in pairs(defs) do
			list[#list + 1] = unitDefID
		end
		return list
	end
	local extractorDefs, nanoDefs = ListOf(ai.SimpleExtractorDefs), ListOf(ai.isNanoTurret)
	local factoryDefs = ListOf(SimpleFactoriesDefs)

	-- Where the gun before an extractor should stand, nil when the builder cannot build it there or when more is known there
	-- than it can take on. A place that is only marked will do, as that is where a gun is wanted.
	---@return SimpleAIPost?
	local function PostBefore(extractor, teamID, builderDefID, gunDefID, fromX, fromZ)
		local _, dirX, dirZ = ai.EnemySide(teamID, extractor.x, extractor.z)
		local distance = min(OUTPOST.DISTANCE, groundRange[gunDefID]) ---@type number
		local x = clamp(extractor.x + dirX * distance, 0, mapSizeX - 1) ---@type number
		local z = clamp(extractor.z + dirZ * distance, 0, mapSizeZ - 1) ---@type number
		local post = { kind = "outpost", x = x, z = z, defID = gunDefID } ---@type SimpleAIPost
		post.extractor = { x = extractor.x, z = extractor.z }
		local isWeaker = ai.ThreatAt(teamID, x, z) > ai.threat[gunDefID]
		local isPossible = HasRoom(post)
			and ai.FitsDepth(gunDefID, spGetGroundHeight(x, z))
			and not (isWeaker and not (ai.levelOf[teamID].cover > 0 and ai.IsCovered(x, z, teamID)))
			and not IsClosed(teamID, builderDefID, x, z)
			and not IsClosed(teamID, gunDefID, x, z, "room")
			and CanWorkAt(builderDefID, fromX, fromZ, x, z)
		return isPossible and post or nil
	end

	-- The given extractor of the team, or the nearest one to the builder that should have a gun: one that has none near it, of
	-- as many as the dial says once the team has enough of them, and any where the side lost one before.
	---@param extractor SimpleAIPlace?
	---@return SimpleAIPost?
	function ai.OutpostPost(teamID, unitID, gunDefID, extractor)
		local builderDefID = spGetUnitDefID(unitID) --[[@as integer]]
		local share, base = ai.levelOf[teamID].outposts, BaseOf(teamID) ---@type number, SimpleAIBase?
		local mayHave = share > 0 and not isCommander[builderDefID]
		if not (base and mayHave) then
			return nil
		end
		CollectGuns(teamID)
		local units, open, outer = spGetTeamUnitsByDefs(teamID, extractorDefs), {}, 0
		ai.queriesLeft = ai.queriesLeft - 1 - #units / UNITS_PER_QUERY
		for i = 1, #units do
			local site = sites[units[i]]
			if site and not IsWithin(base, site.x, site.z, POST.BASE_RADIUS) then
				outer = outer + 1
				open[#open + 1] = GunsNear(site.x, site.z, POST.GUARDED_RADIUS) == 0 and site or nil
			end
		end
		local isFull = outer - #open >= share * outer or teams[teamID].extractors < OUTPOST.EXTRACTORS
		local x, _, z = spGetUnitPosition(unitID)
		---@cast x number
		---@cast z number
		local from, reach = extractor or { x = x, z = z }, extractor and METAL_SPOT_RADIUS or POST.OUTPOST_REACH
		local best, least = nil, reach ---@type SimpleAIPost?, number
		for _, site in ipairs(open) do
			local distance = distance2d(from.x, from.z, site.x, site.z)
			if distance < least and (not isFull or ai.WasLost(teamID, site.x, site.z)) then
				local post = PostBefore(site, teamID, builderDefID, gunDefID, x, z)
				if post then
					best, least = post, distance
				end
			end
		end
		return best
	end

	-- The one with the fewest turrets for construction, those on their way with them: the main factory, or the lower ID, of
	-- several. Each turret counts for the nearest one in its reach only, as others can stand close to that. Not a factory under
	-- construction, nor one beside which lately no place was found.
	function ai.NanoFactory(teamID, most)
		local mainID = mainFactory[teamID]
		if not NANO.EACH then
			return mainID
		end
		local factories, units = spGetTeamUnitsByDefs(teamID, factoryDefs), spGetTeamUnitsByDefs(teamID, nanoDefs)
		local turrets = { count = 0 } ---@type table<any, any> sites
		ai.queriesLeft = ai.queriesLeft - 2 - #units / UNITS_PER_QUERY
		for i = 1, #units do
			local site = sites[units[i]]
			if site then
				Append(turrets, site)
			end
		end
		for _, plan in pairs(ai.plans) do -- the order does not matter
			if plan.teamID == teamID and plan.need == "nano" and plan.site then
				Append(turrets, plan.site)
			end
		end
		local counts = {} ---@type any numbers by unitID of a finished factory
		for i = 1, #factories do
			local isFinished = sites[factories[i]] and not Spring.GetUnitIsBeingBuilt(factories[i])
			counts[factories[i]] = isFinished and 0 or nil
		end
		for i = 1, turrets.count do
			local turret, nearestID = turrets[i], nil ---@type SimpleAISite, integer?
			local nearest = buildDistance[turret.defID] - NANO.SLACK ---@type number
			for factoryID in pairs(counts) do -- the order does not matter
				local site = sites[factoryID] --[[@as SimpleAISite]]
				local distance = distance2d(turret.x, turret.z, site.x, site.z)
				if distance < nearest or (distance == nearest and factoryID < (nearestID or math.huge)) then
					nearestID, nearest = factoryID, distance
				end
			end
			if nearestID then
				counts[nearestID] = counts[nearestID] + 1
			end
		end
		local bestID, least = nil, most ---@type integer?, integer
		for factoryID, count in pairs(counts) do -- the order does not matter
			local isFirst = factoryID == mainID or (bestID ~= mainID and factoryID < (bestID or math.huge))
			local isBetter = count < least or (count == least and bestID and isFirst)
			if isBetter and ai.slotFrame >= (noNanoUntil[factoryID] or 0) then
				bestID, least = factoryID, count
			end
		end
		return bestID
	end

	local coverDefs = table.copy(turretDefs) ---@type integer[]
	for _, defs in ipairs({ SimpleFactoriesDefs, ai.SimpleExtractorDefs }) do
		for unitDefID in pairs(defs) do -- the order does not matter
			coverDefs[#coverDefs + 1] = unitDefID
		end
	end
	local radars = { count = 0 } ---@type table<any, any> sites and plans of the side
	-- By teamID. A forward point counts like a building; it has no unitID.
	local uncovered = {} ---@type table<integer, { frame: integer, sites: (SimpleAISite|SimpleAIForwardPoint)[] }?>

	-- False when it is gone or another team has it, or when the forward point is closed.
	local function IsStanding(site)
		if not site.unitID then
			return ai.forwardPoints[site.teamID] == site
		end
		return sites[site.unitID] == site and spGetUnitDefID(site.unitID) ~= nil
	end

	-- Also those of allies, under construction or on their way.
	local function CollectRadars(allyTeamID)
		radars.count = 0
		local listed = ai.radarSites[allyTeamID]
		for i = #listed, 1, -1 do
			local site = listed[i]
			if IsStanding(site) then
				Append(radars, site)
			else
				table.remove(listed, i)
			end
		end
		for _, plan in pairs(ai.plans) do -- the order does not matter
			if plan.need == "radar" and plan.x and allyTeamOf[plan.teamID] == allyTeamID then
				Append(radars, plan)
			end
		end
	end

	local function HasRadar(site)
		for i = 1, radars.count do
			if IsWithin(radars[i], site.x, site.z, RADAR.RANGE) then
				return true
			end
		end
		return false
	end

	-- What the team wants to have under a radar and has not, looked up every LIST_FRAMES. After CollectRadars.
	---@return (SimpleAISite|SimpleAIForwardPoint)[]
	local function UncoveredSites(teamID)
		local list = uncovered[teamID]
		if not list or ai.slotFrame - list.frame >= RADAR.LIST_FRAMES then
			list = { frame = ai.slotFrame, sites = {} }
			uncovered[teamID] = list
			local base, units = BaseOf(teamID), spGetTeamUnitsByDefs(teamID, coverDefs)
			ai.queriesLeft = ai.queriesLeft - 1 - #units / UNITS_PER_QUERY
			for i = 1, #units do
				local site = sites[units[i]] ---@type any
				local isGun = site and isTurret[site.defID]
				local isInBase = isGun and base and IsWithin(base, site.x, site.z, POST.BASE_RADIUS)
				if site and not isInBase and not HasRadar(site) then
					list.sites[#list.sites + 1] = site
				end
			end
			local point = RADAR.FORWARD_REACH > 0 and ai.forwardPoints[teamID]
			if point and not HasRadar(point) and IsSafe(point.x, point.z, teamID) then
				list.sites[#list.sites + 1] = point
			end
		end
		return list.sites
	end

	-- As many as the last look found, 0 before the first one.
	function ai.UncoveredCount(teamID)
		local list = uncovered[teamID]
		return list and #list.sites or 0
	end

	-- Whether the ground lets the builder walk straight on from the building to the place, as up no cliff.
	local function IsWalkable(builderDefID, site, x, z)
		if canFly[builderDefID] then
			return true
		end
		ai.queriesLeft = ai.queriesLeft - 1
		for step = 1, RADAR.STEPS do
			local stepX = site.x + (x - site.x) * step / RADAR.STEPS
			local stepZ = site.z + (z - site.z) * step / RADAR.STEPS
			local stepY = spGetGroundHeight(stepX, stepZ)
			if not spTestMoveOrder(builderDefID, stepX, stepY, stepZ, 0, 0, 0, true, false) then
				return false
			end
		end
		return true
	end

	-- Where the builder should build the next radar: on the highest ground that it can reach around the building or forward
	-- point nearest to it that has none. Nil for nowhere. A commander stays near its home. The first radar waits for the
	-- first factory, and for some extractors unless the builder has nothing else to do, as without a free metal spot.
	function ai.RadarPost(teamID, unitID, isIdle)
		local team = teams[teamID]
		local waitsForFactory = team.factories < 1 and team.planned.factory > 0
		local isEarly = team.radars < 1 and team.extractors + team.planned.extractor < RADAR.EXTRACTORS
		if waitsForFactory or (isEarly and not isIdle) then
			return nil
		end
		local x, _, z = spGetUnitPosition(unitID)
		---@cast x number
		---@cast z number
		local builderDefID = spGetUnitDefID(unitID) --[[@as integer]]
		local home, ground = isCommander[builderDefID] and ai.commanderHome[teamID], ai.GroundOf(builderDefID)
		CollectRadars(allyTeamOf[teamID])
		local nearest, least, leastID = nil, math.huge, math.huge ---@type any, number, number
		for _, site in ipairs(UncoveredSites(teamID)) do
			local distance, siteID = distance2d(x, z, site.x, site.z), site.unitID or 0
			if
				distance < (site.unitID and RADAR.REACH or RADAR.FORWARD_REACH)
				and (distance < least or (distance == least and siteID < leastID))
				and IsStanding(site)
				and (not home or IsNearHome(home, site.x, site.z))
				and not HasRadar(site)
				and IsReachable(ground, x, z, site.x, site.z)
				and IsSafe(site.x, site.z, teamID)
				and not IsClosed(teamID, builderDefID, site.x, site.z)
			then
				nearest, least, leastID = site, distance, siteID
			end
		end
		if not nearest then
			return nil
		end

		ai.queriesLeft = ai.queriesLeft - 2
		local best, highest = nil, -math.huge ---@type SimpleAIPlace?, number
		for _, distance in ipairs(RADAR.RISES) do
			for _, direction in ipairs(DIRECTIONS) do
				local placeX, placeZ = nearest.x + direction[1] * distance, nearest.z + direction[2] * distance
				local isOnMap = placeX == clamp(placeX, 0, mapSizeX - 1) and placeZ == clamp(placeZ, 0, mapSizeZ - 1)
				local place = { x = placeX, z = placeZ }
				local height = isOnMap and spGetGroundHeight(placeX, placeZ) or -math.huge
				if
					height > highest
					and HasRoom(place)
					and IsSafe(placeX, placeZ, teamID)
					and IsWalkable(builderDefID, nearest, placeX, placeZ)
				then
					best, highest = place, height
				end
			end
		end
		if not best and not HasRoom(nearest) then
			return nil
		end
		best = best or nearest --[[@as SimpleAIPlace]]
		return best.x, best.z
	end

	ai.Fits = Fits
end
