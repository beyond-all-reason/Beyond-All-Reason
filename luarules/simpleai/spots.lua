-- spots.lua -------------------------------------------------------------------
-- Places for extractors: on the metal spots of the map, or anywhere on a map that has metal everywhere.

local MakeHashedPosTable = require("luarules/gadgets/include/hashpostable")
local positionCheckLibrary = require("luarules/gadgets/include/position_checks")

---@param ai SimpleAIContext
return function(ai)
	local QUERIES_PER_VISIT = 200

	-- A list of this many spots takes as long as one more query, the test whether an extractor fits as long as three.
	local SPOTS_PER_QUERY, FIT_QUERIES = 50, 3

	-- An extractor this close to a metal spot occupies it.
	local METAL_SPOT_RADIUS = 128

	-- Extractors that every team may have, and those that its share is taken of where metal is everywhere.
	local SPOT_SHARE = { LEAST = 3, ON_METAL_MAP = 40 }

	-- For so many frames after a search that found no spot the builder looks for none, or the team when it has its share.
	-- TEAM = true: always the team.
	local NO_SPOT = { FRAMES = 300, TEAM = false } ---@type table<string, any>

	-- The distance that one counts as where an enemy destroyed an extractor of the side, 1 = all of it. So many such places
	-- are remembered for each side, and one again within the radius is the same.
	local RETAKE = { SHARE = 0.6, PLACES = 100, RADIUS = METAL_SPOT_RADIUS }

	-- Each free spot within the RADIUS of a spot, up to MOST, takes so much off the distance that it counts as, 0 = none. Not
	-- for a team without a factory, as the longer way of its commander delays all that follows.
	local CLUSTER = { SHARE = 0.1, MOST = 3, RADIUS = 700 }

	-- How often free spots are counted for each team and type of builder, how many at most, and the queries that takes.
	local COUNT = { FRAMES = 450, MOST = 40, QUERIES = 100 }

	-- On a metal map the ground of so many places may turn out to be out of reach in one search.
	local METAL_MAP_TRIES = 3

	local random = math.random
	local math_abs = math.abs
	local math_huge = math.huge
	local floor, distance2d = math.floor, math.distance2d
	local HashPosTable = MakeHashedPosTable()

	local spGetUnitsInCylinder = Spring.GetUnitsInCylinder
	local spGetGroundHeight = Spring.GetGroundHeight
	local spGetGroundInfo = Spring.GetGroundInfo
	local spGetUnitDefID = Spring.GetUnitDefID
	local spGetUnitTeam = Spring.GetUnitTeam
	local spGetUnitPosition = Spring.GetUnitPosition
	local spGetTeamInfo = Spring.GetTeamInfo
	local spGetUnitIsDead = Spring.GetUnitIsDead
	local spTestBuildOrder = Spring.TestBuildOrder

	local SimpleExtractorDefs, unreachableSpots = ai.SimpleExtractorDefs, ai.unreachableSpots
	local teams, buildValue, allyTeamOf, isCommander = ai.teams, ai.buildValue, ai.allyTeamOf, ai.isCommander
	local FitsDepth, IsAllowed, IsNearHome, MayBuildAt = ai.FitsDepth, ai.IsAllowed, ai.IsNearHome, ai.MayBuildAt
	local Look, IsClosed, CanStandNear, buildDistance = ai.Look, ai.IsClosed, ai.CanStandNear, ai.buildDistance
	local gaiaTeamID = Spring.GetGaiaTeamID()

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

	-- By allyTeamID, where an enemy destroyed an extractor.
	local lostPlaces = {} ---@type table<integer, { x: number, z: number }[]?>
	local lostSpots = {} ---@type table<integer, table<table, true?>?> the metal spots of these places

	function ai.WasLost(teamID, x, z)
		for _, place in ipairs(lostPlaces[allyTeamOf[teamID]] or {}) do
			if distance2d(x, z, place.x, place.z) <= RETAKE.RADIUS then
				return true
			end
		end
		return false
	end

	function ai.RememberLostSpot(extractorID, teamID)
		local x, _, z = spGetUnitPosition(extractorID)
		---@cast x number
		---@cast z number
		if ai.WasLost(teamID, x, z) then
			return
		end
		local allyTeamID = allyTeamOf[teamID]
		local places, spots = lostPlaces[allyTeamID] or {}, lostSpots[allyTeamID] or {}
		lostPlaces[allyTeamID], lostSpots[allyTeamID] = places, spots
		places[#places + 1] = { x = x, z = z }
		if #places > RETAKE.PLACES then
			table.remove(places, 1)
		end
		local metalSpots = GG.resource_spot_finder and GG.resource_spot_finder.metalSpotsList or {}
		for i = 1, #metalSpots do
			local spot = metalSpots[i]
			spots[spot] = spots[spot] or distance2d(x, z, spot.x, spot.z) <= RETAKE.RADIUS or nil
		end
	end

	-- The metal spots around each one. Worked out once for a list, by squares as large as the radius.
	local neighboursOf, sortedSpots = {}, nil ---@type table<table, table[]>, table?
	local function SortNeighbours(metalSpots)
		local squares = {} ---@type table<integer, table[]?>
		neighboursOf, sortedSpots = {}, metalSpots
		for i = 1, #metalSpots do
			local spot = metalSpots[i]
			local square = floor(spot.x / CLUSTER.RADIUS) * 1000 + floor(spot.z / CLUSTER.RADIUS)
			local neighbours = {}
			for column = -1000, 1000, 1000 do
				for row = -1, 1 do
					for _, other in ipairs(squares[square + column + row] or {}) do
						if distance2d(spot.x, spot.z, other.x, other.z) <= CLUSTER.RADIUS then
							neighbours[#neighbours + 1] = other
							table.insert(neighboursOf[other], spot)
						end
					end
				end
			end
			neighboursOf[spot] = neighbours
			squares[square] = squares[square] or {}
			table.insert(squares[square], spot)
		end
	end

	local noSpots = {} ---@type table<table, true?>

	-- The share of its distance that a spot counts as: less where the side lost one, and beside other free spots.
	local function WeightOf(spot, lost, claims, spotUnit, isOpening)
		local free, neighbours = 0, not isOpening and neighboursOf[spot] or noSpots
		for i = 1, #neighbours do
			local other = neighbours[i]
			if not (claims[other] or spotUnit[other]) then
				free = free + 1
				if free >= CLUSTER.MOST then
					break
				end
			end
		end
		return (lost[spot] and RETAKE.SHARE or 1) * (1 - CLUSTER.SHARE * free)
	end

	local candidates, distances = {}, {} ---@type any[], number[] the spots of the running search, kept to make no garbage

	-- Those that the builder may go to, as far as the side knows without a look. Runs inside of Look.
	local function CollectSpots(metalSpots, teamID, builderID, builderDefID, home, isFull, x, z)
		local allyTeamID = allyTeamOf[teamID]
		local claims, spotUnit = ai.claims[allyTeamID], ai.spotUnits[allyTeamID] --[[@as table]]
		local unreachable, lost = unreachableSpots[builderID], lostSpots[allyTeamID] or noSpots
		local count, isOpening = 0, teams[teamID].factories < 1
		for i = 1, #metalSpots do
			local spot = metalSpots[i]
			local occupant = spotUnit[spot]
			if
				not claims[spot]
				and not (unreachable and unreachable[spot])
				and (not home or IsNearHome(home, spot.x, spot.z))
				and not IsClosed(teamID, builderDefID, spot.x, spot.z)
				and (occupant == nil or CanTake(occupant, math_huge, teamID, isFull))
			then
				local dx, dz, weight = x - spot.x, z - spot.z, WeightOf(spot, lost, claims, spotUnit, isOpening)
				count = count + 1
				candidates[count], distances[count] = spot, (dx * dx + dz * dz) * weight * weight
			end
		end
		return count
	end

	-- Where the extractor would stand on the spot, nil when it cannot. Runs inside of Look.
	local function PlaceOnSpot(spot, spotUnit, extractorDefID, teamID, isFull)
		local occupant, place = GetSpotUnit(spot, spotUnit), spot
		if not CanTake(occupant, SimpleExtractorDefs[extractorDefID], teamID, isFull) then
			return nil
		elseif occupant then
			local unitX, unitY, unitZ = spGetUnitPosition(occupant --[[@as integer]])
			place = { x = unitX, y = unitY, z = unitZ }
		end
		ai.queriesLeft = ai.queriesLeft - FIT_QUERIES
		return spTestBuildOrder(extractorDefID, place.x, place.y, place.z, 0) ~= 0 and place or nil
	end

	local function NearestSpot(metalSpots, teamID, builderID, builderDefID, home, isFull)
		local x, _, z = spGetUnitPosition(builderID)
		---@cast x number
		---@cast z number
		if metalSpots ~= sortedSpots then
			SortNeighbours(metalSpots)
		end
		local allyTeamID = allyTeamOf[teamID]
		ai.spotUnits[allyTeamID] = ai.spotUnits[allyTeamID] or {}
		local spotUnit, endsAt = ai.spotUnits[allyTeamID], ai.queriesLeft - QUERIES_PER_VISIT
		local count = Look(teamID, CollectSpots, metalSpots, teamID, builderID, builderDefID, home, isFull, x, z)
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
			ai.queriesLeft = ai.queriesLeft - count / SPOTS_PER_QUERY
			local spot = candidates[nearest]
			-- spot.y is outdated when map_waterlevel has moved the ground.
			local extractorDefID = BestExtractor(builderDefID, spGetGroundHeight(spot.x, spot.z))
			local place = extractorDefID
				and MayBuildAt(spot.x, spot.z, teamID)
				and not IsClosed(teamID, extractorDefID, spot.x, spot.z, "room")
				and CanStandNear(builderDefID, spot.x, spot.z, buildDistance[builderDefID], x, z)
				and Look(teamID, PlaceOnSpot, spot, spotUnit, extractorDefID, teamID, isFull)
			if place then
				return place, spot, extractorDefID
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
		local endsAt = ai.queriesLeft - QUERIES_PER_VISIT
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
						and MayBuildAt(x, z, teamID)
						and not IsClosed(teamID, builderDefID, x, z)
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
		return math.max(SPOT_SHARE.LEAST, ai.levelOf[teamID].extractors * spots)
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
			place, spot, extractorDefID = NearestSpot(metalSpots, teamID, builderID, builderDefID, home, isFull)
		elseif not isFull then
			local x, _, z = spGetUnitPosition(builderID)
			for _ = 1, METAL_MAP_TRIES do
				place, spot, extractorDefID = Look(teamID, PlaceOnMetalMap, teamID, builderID, builderDefID, home)
				if not place or CanStandNear(builderDefID, place.x, place.z, buildDistance[builderDefID], x, z) then
					break
				end
				place, extractorDefID = nil, nil
			end
		end
		if not place and not isLimited then
			if isFull or NO_SPOT.TEAM then
				team.noSpotUntil = ai.slotFrame + NO_SPOT.FRAMES
			else -- another one can stand elsewhere or move in another way
				ai.noSpotUntil[builderID] = ai.slotFrame + NO_SPOT.FRAMES
			end
		end
		return place, spot, extractorDefID
	end

	local counts = {} ---@type table<integer, table<integer, { frame: integer, count: integer }?>?> by teamID and unitDefID

	-- As a builder from the base would find them. Spots that it did not get to count as taken.
	local function CountSpots(teamID, builderDefID, metalSpots)
		local allyTeamID, base = allyTeamOf[teamID], ai.BaseOf(teamID)
		ai.spotUnits[allyTeamID] = ai.spotUnits[allyTeamID] or {}
		local spotUnit, claims = ai.spotUnits[allyTeamID], ai.claims[allyTeamID]
		local count, endsAt = 0, ai.queriesLeft - COUNT.QUERIES
		for i = 1, #metalSpots do
			local spot = metalSpots[i]
			if count >= COUNT.MOST or ai.queriesLeft <= endsAt then
				break
			elseif
				not (claims[spot] or spotUnit[spot])
				and not IsClosed(teamID, builderDefID, spot.x, spot.z)
				and BestExtractor(builderDefID, spGetGroundHeight(spot.x, spot.z))
				and MayBuildAt(spot.x, spot.z, teamID)
				and CanStandNear(builderDefID, spot.x, spot.z, buildDistance[builderDefID], base.x, base.z)
				and not Look(teamID, GetSpotUnit, spot, spotUnit)
			then
				count = count + 1
			end
		end
		return count
	end

	function ai.OpenSpotCount(teamID, builderDefID)
		local metalSpots = GG.resource_spot_finder and GG.resource_spot_finder.metalSpotsList
		if not metalSpots then
			return 0
		end
		counts[teamID] = counts[teamID] or {}
		local last = counts[teamID][builderDefID]
		if not last or ai.slotFrame - last.frame >= COUNT.FRAMES then
			last = { frame = ai.slotFrame, count = CountSpots(teamID, builderDefID, metalSpots) }
			counts[teamID][builderDefID] = last
		end
		return last.count
	end
end
