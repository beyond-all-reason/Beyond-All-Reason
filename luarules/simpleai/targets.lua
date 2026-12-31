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
	-- A side that is far ahead needs armies of so much metal, and a place looked at within so many frames, to go for the
	-- worth of a target alone.
	local FINISH = { LEAST_ARMY = 5000, LOOKED_LATELY = 3600 }
	local MIN_ENEMY_DISTANCE = 1000 -- elmos between starts: the mirrored one of an ally opposite would be the own start
	local MAX_BOX_DISTANCE = 1000 -- elmos from a start box, of a mirrored start that still tells where in it an enemy starts
	local SQUARE = 128 -- elmos, the ground in it counts as the same everywhere, to tell islands apart

	local max, floor, clamp, distance2d = math.max, math.floor, math.clamp, math.distance2d
	local mapSizeX = Game.mapSizeX --[[@as number]]
	local mapSizeZ = Game.mapSizeZ --[[@as number]]

	local spGetGroundHeight = Spring.GetGroundHeight

	local viewOf, armies, allyTeamOf = ai.viewOf, ai.armies, ai.allyTeamOf
	local gaiaAllyTeamID = allyTeamOf[Spring.GetGaiaTeamID()]
	local enemyStarts = {} ---@type table<integer, { x: number, z: number }[]?> by teamID, for the direction of its factories
	local CellAt, CellCentre = ai.CellAt, ai.CellCentre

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

	function ai.GroundOf(unitDefID)
		if ai.canFly[unitDefID] then
			return "air"
		elseif ai.standsOnLand[unitDefID] then
			return ai.standsOnWater[unitDefID] and "both" or "land"
		end
		return "water"
	end

	-- A place on the shore can lie in a square without a number.
	local function IsReachable(kind, fromX, fromZ, x, z)
		local height, from, to = spGetGroundHeight(x, z), IslandAt(fromX, fromZ), IslandAt(x, z)
		if kind == "land" then
			return height > -LAND_MAX_DEPTH and (not (from and to) or from == to)
		end
		return kind ~= "water" or height < -WATER_MIN_DEPTH
	end

	-- Whether the armies of its side are the level's `finish` times as strong as all enemies that it knows.
	local function IsFarAhead(teamID)
		local finish = ai.levelOf[teamID].finish
		if finish == math.huge then
			return false
		end
		local strength = 0 ---@type number
		for _, otherID in ipairs(ai.SimpleAITeamIDs) do
			local army = allyTeamOf[otherID] == allyTeamOf[teamID] and armies[otherID]
			strength = strength + (army and army.home.threat or 0)
			for _, wave in ipairs(army and army.waves or {}) do
				strength = strength + wave.threat
			end
		end
		return strength >= max(FINISH.LEAST_ARMY, finish * viewOf[teamID].knownStrength)
	end

	-- The cell with the highest score, the lower one in a tie. One that holds only units counts for nearly nothing. A side
	-- that is far ahead goes for the commander and the factories, wherever it knows them for certain, and there an extractor
	-- counts for no more than its cost.
	function ai.BestTarget(teamID, kind, x, z, force, odds)
		local view, now, skip = viewOf[teamID], ai.slotFrame, armies[teamID].skip ---@type any, integer, table<integer, integer?>
		local certainFrom = IsFarAhead(teamID) and now - FINISH.LOOKED_LATELY or math.huge
		local bestScore, bestX, bestZ, bestCell = 0, nil, nil, nil ---@type number, number?, number?, integer?
		for i, cell in ipairs(view.known) do
			local built = view.worth[cell] + view.fixed[cell]
			local value = built + view.mobileWorth[cell] + LONE_UNIT_WORTH * view.mobile[cell]
			local strength = view.knownThreat[i]
			if (skip[cell] or 0) <= now and odds * strength <= force then
				local placeX = built > 0 and view.x[cell] or view.mobileX[cell]
				local placeZ = built > 0 and view.z[cell] or view.mobileZ[cell]
				local distance = max(distance2d(x, z, placeX, placeZ), MIN_DISTANCE)
				local score = value / ((strength + force / 2) * distance)
				if view.lookedAt[cell] >= certainFrom then
					-- Without these it is far below 1.
					score = score + built + view.mobileWorth[cell] - ai.EXTRACTOR_WORTH * view.extractors[cell]
				end
				if score > bestScore and IsReachable(kind, x, z, placeX, placeZ) then
					bestScore, bestX, bestZ, bestCell = score, placeX, placeZ, cell
				end
			end
		end
		return bestX, bestZ, bestCell
	end

	-- The centres of the enemy start boxes. What a player can tell before contact, so it never reads where the enemy teams
	-- really started. Not while the files load: shuffled start boxes are not known yet.
	local function EnemyBoxes(ownAllyTeamID)
		local centres = {} ---@type { x: number, z: number, allyTeamID: integer }[]
		for _, allyTeamID in ipairs(Spring.GetAllyTeamList()) do
			local isEnemy = allyTeamID ~= ownAllyTeamID and allyTeamID ~= gaiaAllyTeamID
			if isEnemy and StartBoxes.HasStartbox(allyTeamID) then
				local x, z = StartBoxes.GetCenter(allyTeamID)
				centres[#centres + 1] = { x = x, z = z, allyTeamID = allyTeamID }
			end
		end
		return centres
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

		local boxes = EnemyBoxes(view.allyTeamID)
		for _, centre in ipairs(boxes) do
			Consider(centre.x, centre.z)
		end
		for _, position in pairs(boxes[1] and {} or mapStarts) do -- the starts of allies are in sight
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

	-- Of an own team or an ally.
	local function StartOf(teamID)
		return ai.commanderStart[teamID] or ai.BaseOf(teamID)
	end

	-- Where the enemy should have started: the starts of the own side mirrored through the middle, as most maps are
	-- symmetrical. With start boxes those that lie in an enemy box or next to it, moved into it, as a box can be a strip along
	-- the whole map, and the middle of a box with none of them. They stay the same for the whole game.
	local function EnemyStarts(teamID)
		if not enemyStarts[teamID] then
			local start, mirrored = StartOf(teamID), {} ---@type any, { x: number, z: number }[]
			local allies = Spring.GetTeamList(allyTeamOf[teamID]) --[[@as integer[] ]]
			for i, allyID in ipairs(allies) do
				local ally = StartOf(allyID)
				mirrored[i] = { x = mapSizeX - ally.x, z = mapSizeZ - ally.z }
			end
			local boxes, places = EnemyBoxes(allyTeamOf[teamID]), {}
			for _, box in ipairs(boxes) do
				local count = #places
				for _, place in ipairs(mirrored) do
					local x, z = StartBoxes.ClosestPos(box.allyTeamID, place.x, place.z)
					if distance2d(x, z, place.x, place.z) <= MAX_BOX_DISTANCE then
						places[#places + 1] = { x = x, z = z }
					end
				end
				places[#places + 1] = #places == count and box or nil
			end
			places = boxes[1] and places or mirrored
			local starts = {}
			for _, place in ipairs(places) do
				if distance2d(start.x, start.z, place.x, place.z) > MIN_ENEMY_DISTANCE then
					starts[#starts + 1] = place
				end
			end
			starts[1] = starts[1] or { x = mapSizeX - start.x, z = mapSizeZ - start.z }
			enemyStarts[teamID] = starts
		end
		return enemyStarts[teamID]
	end

	-- Which way a factory of the team at that place should open: towards the nearest start of the enemy.
	function ai.EnemySide(teamID, x, z)
		local dirX, dirZ, least = 0, 1, math.huge ---@type number, number, number
		for _, place in ipairs(EnemyStarts(teamID)) do
			local distance = distance2d(x, z, place.x, place.z)
			if distance < least and distance > 1 then
				dirX, dirZ, least = (place.x - x) / distance, (place.z - z) / distance, distance
			end
		end
		local isAlongX = math.abs(dirX) >= math.abs(dirZ)
		return isAlongX and (dirX > 0 and 1 or 3) or (dirZ > 0 and 0 or 2), dirX, dirZ
	end

	-- Round 5, open: always straight on, and nobody calls it yet.
	function ai.WayAround()
		return nil
	end

	ai.IsReachable = IsReachable
	ai.EnemyStarts = EnemyStarts
end
