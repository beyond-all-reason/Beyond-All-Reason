-- targets.lua -----------------------------------------------------------------
-- Where a team's army goes: the best target it knows, and where to look while it knows none.

local StartBoxes = require("luarules/gadgets/include/startbox_utilities")

---@param ai SimpleAIContext
return function(ai)
	-- Ground between the two depths is for neither, as few units stand well there.
	local LAND_MAX_DEPTH, WATER_MIN_DEPTH = 12, 20
	local MIN_DISTANCE = 500 -- elmos, all closer targets count as this far away
	local LONE_UNIT_WORTH = 0.001 -- for each metal of its threat
	local SEEN_LATELY = 9000 -- frames
	local SQUARE = 128 -- elmos, the ground in it counts as the same everywhere, to tell islands apart

	local max, floor, clamp, distance2d = math.max, math.floor, math.clamp, math.distance2d
	local mapSizeX = Game.mapSizeX --[[@as number]]
	local mapSizeZ = Game.mapSizeZ --[[@as number]]

	local spGetGroundHeight = Spring.GetGroundHeight

	local viewOf, armies = ai.viewOf, ai.armies
	local gaiaAllyTeamID = ai.allyTeamOf[Spring.GetGaiaTeamID()]
	local CellAt, CellCentre, AreaThreat = ai.CellAt, ai.CellCentre, ai.AreaThreat

	-- Reads the map file, which takes too long for a frame of the game. Counted from 0.
	local mapStarts = Spring.GetMapStartPositions()

	-- The islands of the map: a number for each square, the same for all between which land units can go.
	-- map_waterlevel.lua moves the ground after this file has loaded, but only at the start of a game.
	local rise = Spring.GetGameFrame() == 0 and Spring.GetModOptions().map_waterlevel or 0 --[[@as number]]
	local COLUMNS, ROWS = math.ceil(mapSizeX / SQUARE) + 1, math.ceil(mapSizeZ / SQUARE) -- the last column is off the map
	local islands = {} ---@type table<integer, integer?>
	for first = 1, COLUMNS * ROWS do
		local squares = { first }
		for _, square in ipairs(squares) do -- the list grows on the way
			local column, row = (square - 1) % COLUMNS, floor((square - 1) / COLUMNS)
			local isOnMap = column < COLUMNS - 1 and row == clamp(row, 0, ROWS - 1)
			local height = spGetGroundHeight((column + 0.5) * SQUARE, (row + 0.5) * SQUARE) - rise
			if isOnMap and height > -WATER_MIN_DEPTH and not islands[square] then
				islands[square] = first
				for _, step in ipairs({ -1, 1, -COLUMNS, COLUMNS }) do
					squares[#squares + 1] = square + step
				end
			end
		end
	end

	-- Radar dots can be outside of the map.
	local function IslandAt(x, z)
		local column, row = floor(clamp(x, 0, mapSizeX - 1) / SQUARE), floor(clamp(z, 0, mapSizeZ - 1) / SQUARE)
		return islands[row * COLUMNS + column + 1]
	end

	-- A place on the shore can lie in a square without a number.
	local function IsReachable(kind, fromX, fromZ, x, z)
		local height, from, to = spGetGroundHeight(x, z), IslandAt(fromX, fromZ), IslandAt(x, z)
		if kind == "land" then
			return height > -LAND_MAX_DEPTH and (not (from and to) or from == to)
		end
		return kind ~= "water" or height < -WATER_MIN_DEPTH
	end

	-- The cell with the highest score, the lower one in a tie. One that holds only units counts for nearly nothing.
	function ai.BestTarget(teamID, kind, x, z, force, odds)
		local view, now, skip = viewOf[teamID], ai.slotFrame, armies[teamID].skip ---@type any, integer, table<integer, integer?>
		local bestScore, bestX, bestZ, bestCell = 0, nil, nil, nil ---@type number, number?, number?, integer?
		for cell = 1, #view.worth do
			local built = view.worth[cell] + view.fixed[cell]
			local value = built + view.mobileWorth[cell] + LONE_UNIT_WORTH * view.mobile[cell]
			local strength = value > 0 and AreaThreat(view, cell) or 0
			if value > 0 and (skip[cell] or 0) <= now and odds * strength <= force then
				local placeX = built > 0 and view.x[cell] or view.mobileX[cell]
				local placeZ = built > 0 and view.z[cell] or view.mobileZ[cell]
				local distance = max(distance2d(x, z, placeX, placeZ), MIN_DISTANCE)
				local score = value / ((strength + force / 2) * distance)
				if score > bestScore and IsReachable(kind, x, z, placeX, placeZ) then
					bestScore, bestX, bestZ, bestCell = score, placeX, placeZ, cell
				end
			end
		end
		return bestX, bestZ, bestCell
	end

	-- Where to look without a target: an enemy start, else a metal spot, else maybe any cell. Of these the one that was not
	-- looked at for the longest time, the nearest one in a tie.
	function ai.NextPlace(teamID, kind, x, z, maxDistance, isScout)
		local view, now, skip = viewOf[teamID], ai.slotFrame, armies[teamID].skip
		local oldest, bestDistance = now - SEEN_LATELY, maxDistance ---@type number, number
		local bestX, bestZ, bestCell ---@type number?, number?, integer?

		local function Consider(placeX, placeZ)
			local cell, distance = CellAt(placeX, placeZ), distance2d(x, z, placeX, placeZ)
			local at = view.lookedAt[cell] --[[@as number]]
			local isBetter = at < oldest or (at == oldest and distance < bestDistance)
			local isLeftOut = distance > maxDistance or (skip[cell] or 0) > now
			if isBetter and not isLeftOut and IsReachable(kind, x, z, placeX, placeZ) then
				oldest, bestDistance, bestX, bestZ, bestCell = at, distance, placeX, placeZ, cell
			end
		end

		-- What a player can tell before contact, so it never reads where the enemy teams really started. The starts of
		-- allies are in sight. Not while the files load: shuffled start boxes are not known yet.
		local hasBoxes = false
		for _, allyTeamID in ipairs(Spring.GetAllyTeamList()) do
			local isEnemy = allyTeamID ~= view.allyTeamID and allyTeamID ~= gaiaAllyTeamID
			if isEnemy and StartBoxes.HasStartbox(allyTeamID) then
				hasBoxes = true
				Consider(StartBoxes.GetCenter(allyTeamID))
			end
		end
		for _, position in pairs(hasBoxes and {} or mapStarts) do
			local startX, startZ = position[1], position[3]
			if startX == clamp(startX, 0, mapSizeX) and startZ == clamp(startZ, 0, mapSizeZ) then -- not so on some maps
				Consider(startX, startZ)
			end
		end
		local spots = GG.resource_spot_finder and GG.resource_spot_finder.metalSpotsList or {}
		for _, spot in ipairs(bestCell and {} or spots) do
			Consider(spot.x, spot.z)
		end
		-- A scout looks on, as a last building can stand far from any spot. An army waits for what it finds, except on a
		-- metal map.
		if not bestCell and (isScout or (#spots == 0 and maxDistance == math.huge)) then
			oldest = math.huge
			for cell = 1, #view.lookedAt do
				Consider(CellCentre(cell))
			end
		end
		return bestX, bestZ, bestCell
	end

	-- Nothing calls it yet.
	function ai.EnemySide()
		return 0, 0, 1
	end

	ai.IsReachable = IsReachable
end
