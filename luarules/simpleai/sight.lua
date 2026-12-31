-- sight.lua -------------------------------------------------------------------
-- What a team may know of its enemies: reads with the rights of a team, and what each side remembers of the map.
--  - The map is a grid of 512-elmo cells, numbered from 1, row by row. A view holds one number per cell and kind of fact.
--  - Teams of one ally team share a view.
--  - A scan renews one view in steps, one step per frame. The last one writes it, so no decision sees half a scan.

---@param ai SimpleAIContext
return function(ai)
	local CELLS = ai.CELLS
	local CELL_COUNT = CELLS.COLUMNS * CELLS.ROWS
	local floor, min, max, clamp = math.floor, math.min, math.max, math.clamp
	local CallAsTeam = CallAsTeam

	local TURN_FRAMES = 15 -- a turn starts in every 15th frame, which has enough to do without a step
	local SCAN_PERIOD = 60 -- frames from the end of a scan to the next one of the same view
	local UNITS_PER_STEP = 60
	local STEP_QUERIES = 10 -- that a step takes from the budget of its frame
	local MOBILE_LIFE = 4500 -- frames
	local UNKNOWN_THREAT = 100 -- of a radar dot without a type

	local spGetUnitDefID = Spring.GetUnitDefID
	local spGetUnitPosition = Spring.GetUnitPosition
	local spGetUnitNeutral = Spring.GetUnitNeutral
	local spGetTeamUnits = Spring.GetTeamUnits
	local spIsPosInLos = Spring.IsPosInLos
	local spGetUnitLosState = Spring.GetUnitLosState

	local viewOf, seesAll, allyTeamOf = ai.viewOf, ai.seesAll, ai.allyTeamOf
	local SimpleAITeamIDs = ai.SimpleAITeamIDs
	local threat, targetWorth, isFixed, canFly = ai.threat, ai.targetWorth, ai.isFixed, ai.canFly

	local allTeams = Spring.GetTeamList() or {} ---@type integer[]
	local gaiaAllyTeamID = allyTeamOf[Spring.GetGaiaTeamID()]

	-- What one side knows. The arrays have a number for every cell; threat and worth are those of defs.lua.
	---@class SimpleAIView
	---@field allyTeamID integer
	---@field seesAll boolean
	---@field scannedAt number frame in which its last scan ended, -math.huge before
	---@field recalls boolean? its first scan reads the buildings that the side saw before the view was made
	---@field mobile number[] threat of the mobile units
	---@field mobileWorth number[] worth of the commanders
	---@field mobileX number[] place of the last of them, while mobile > 0
	---@field mobileZ number[]
	---@field mobileAt number[] frame of the scan that saw them
	---@field fixed number[] threat of the buildings
	---@field worth number[] worth of the buildings
	---@field extractors number[] how many of them are extractors
	---@field turretRange number[] Round 5, open: the longest ai.groundRange of its turrets of a known type, 0 for now
	---@field x number[] place of the building with the most worth, while fixed + worth > 0
	---@field z number[]
	---@field lookedAt number[] start of the last scan that had it in sight, see IsInSight; -math.huge = never
	---@field known integer[] the cells in which something is known, in ascending order
	---@field knownThreat number[] AreaThreat of each cell of that list
	---@field knownStrength number threat of all that is known, together

	---@class SimpleAIScan
	---@field view SimpleAIView
	---@field teamID integer a played team of the side, whose rights it reads with
	---@field startedAt integer frame
	---@field inSight boolean[] by cell, before it read the units
	---@field units integer[] of the other sides
	---@field at integer index of the next one to read
	---@field found table<integer, table<string, number>> cell -> facts named as in the view

	-- Orders inside of fn are an error: other gadgets would check them with the rights of this team. fn may not call Look.
	local readAs = {} ---@type table<integer, CallAsTeamOptions>
	local function Look(teamID, fn, ...)
		if seesAll[teamID] then
			return fn(...)
		end
		readAs[teamID] = readAs[teamID] or { read = teamID }
		return CallAsTeam(readAs[teamID], fn, ...)
	end

	local function ReadUnit(unitID)
		local x, y, z = spGetUnitPosition(unitID)
		return x, y, z, spGetUnitDefID(unitID)
	end

	function ai.Seen(teamID, unitID)
		return Look(teamID, ReadUnit, unitID)
	end

	-- Radar dots and aircraft can be outside of the map.
	local function CellAt(x, z)
		local column = clamp(floor(x / CELLS.SIZE), 0, CELLS.COLUMNS - 1)
		local row = clamp(floor(z / CELLS.SIZE), 0, CELLS.ROWS - 1)
		return row * CELLS.COLUMNS + column + 1
	end

	local function CellCentre(cell)
		local column, row = (cell - 1) % CELLS.COLUMNS, floor((cell - 1) / CELLS.COLUMNS)
		return (column + 0.5) * CELLS.SIZE, (row + 0.5) * CELLS.SIZE
	end

	local function AreaThreat(view, cell)
		local mobile, fixed, columns = view.mobile, view.fixed, CELLS.COLUMNS
		local column = (cell - 1) % columns
		local threat = 0
		for rowStart = cell - columns, cell + columns, columns do
			for other = rowStart - (column > 0 and 1 or 0), rowStart + (column < columns - 1 and 1 or 0) do
				threat = threat + (mobile[other] or 0) + (fixed[other] or 0)
			end
		end
		return threat
	end

	function ai.ThreatAt(teamID, x, z)
		local view, cell = viewOf[teamID], CellAt(x, z)
		return AreaThreat(view, cell), view.mobile[cell] + view.fixed[cell]
	end

	-- Round 5, open: nobody calls it yet.
	function ai.KnownAround(teamID, x, z)
		local view = viewOf[teamID]
		local mobile, fixed, columns = 0, 0, CELLS.COLUMNS ---@type number, number, integer
		local cell = CellAt(x, z)
		local column = (cell - 1) % columns
		for rowStart = cell - columns, cell + columns, columns do
			for other = rowStart - (column > 0 and 1 or 0), rowStart + (column < columns - 1 and 1 or 0) do
				mobile, fixed = mobile + (view.mobile[other] or 0), fixed + (view.fixed[other] or 0)
			end
		end
		return mobile, fixed
	end

	-- Round 5, open: nobody calls it yet.
	function ai.KnownWithin(teamID, x, z, radius)
		local view, threat = viewOf[teamID], 0 ---@type any, number
		for _, cell in ipairs(view.known) do
			local cellX, cellZ = CellCentre(cell)
			if math.distance2d(x, z, cellX, cellZ) <= radius then
				threat = threat + view.mobile[cell] + view.fixed[cell]
			end
		end
		return threat
	end

	-- Call it after every change of what the view knows.
	local function ListKnown(view)
		local mobile, mobileWorth, fixed, worth = view.mobile, view.mobileWorth, view.fixed, view.worth
		local known, knownThreat, count, strength = view.known, view.knownThreat, 0, 0
		for cell = 1, CELL_COUNT do
			if mobile[cell] + mobileWorth[cell] + fixed[cell] + worth[cell] > 0 then
				count = count + 1
				known[count], knownThreat[count] = cell, AreaThreat(view, cell)
				strength = strength + mobile[cell] + fixed[cell]
			end
		end
		view.knownStrength = strength
		for i = #known, count + 1, -1 do
			known[i], knownThreat[i] = nil, nil
		end
	end

	local function PerCell(value)
		local array = {} ---@type number[]
		for cell = 1, CELL_COUNT do
			array[cell] = value
		end
		return array
	end

	-- Call it after SetLevel, which decides about full sight, for all teams alike.
	function ai.JoinView(teamID)
		local allyTeamID = allyTeamOf[teamID]
		for _, view in pairs(viewOf) do
			if view.allyTeamID == allyTeamID then
				viewOf[teamID] = view
				return
			end
		end
		local view = {
			allyTeamID = allyTeamID,
			seesAll = seesAll[teamID],
			scannedAt = -math.huge,
			recalls = Spring.GetGameFrame() > 0,
			mobileAt = PerCell(-math.huge),
			lookedAt = PerCell(-math.huge),
			extractors = PerCell(0),
			turretRange = PerCell(0),
			known = {},
			knownThreat = {},
			knownStrength = 0,
		} ---@type table
		for _, name in ipairs({ "mobile", "mobileWorth", "mobileX", "mobileZ", "fixed", "worth", "x", "z" }) do
			view[name] = PerCell(0)
		end
		viewOf[teamID] = view
	end

	function ai.LeaveView(teamID)
		viewOf[teamID] = nil
		if ai.scan and ai.scan.teamID == teamID then
			ai.scan = nil
		end
	end

	-- Tested at the best building that the side knows there, else at the centre.
	local function IsInSight(view, cell)
		if view.seesAll then
			return true
		end
		local x, z = CellCentre(cell)
		if view.fixed[cell] + view.worth[cell] > 0 then
			x, z = view.x[cell], view.z[cell]
		end
		return spIsPosInLos(x, 0, z, view.allyTeamID)
	end

	-- Of the view that was renewed the longest time ago, if it is due.
	---@return SimpleAIScan?
	local function StartScan(frame)
		local readerID, renewedAt = nil, frame - SCAN_PERIOD + 1 ---@type integer?, number
		for _, teamID in ipairs(SimpleAITeamIDs) do
			if viewOf[teamID].scannedAt < renewedAt then
				readerID, renewedAt = teamID, viewOf[teamID].scannedAt
			end
		end
		if not readerID then
			return
		end
		local view = viewOf[readerID]
		local scan = { view = view, teamID = readerID, startedAt = frame, inSight = {}, units = {}, at = 1, found = {} }
		for cell = 1, CELL_COUNT do
			scan.inSight[cell] = IsInSight(view, cell)
		end
		for _, teamID in ipairs(allTeams) do
			local allyTeamID = allyTeamOf[teamID]
			if allyTeamID ~= view.allyTeamID and allyTeamID ~= gaiaAllyTeamID then
				local units = view.recalls and spGetTeamUnits(teamID) or Look(readerID, spGetTeamUnits, teamID)
				table.append(scan.units, units)
			end
		end
		return scan
	end

	-- Runs inside of Look, except for a recall. Units can be gone since the list was made.
	local function AddUnits(found, units, first, last)
		for i = first, last do
			local x, _, z, unitDefID = ReadUnit(units[i])
			local strength, worth = threat[unitDefID] or UNKNOWN_THREAT, targetWorth[unitDefID] or 0
			if x and strength + worth > 0 and not canFly[unitDefID] and not spGetUnitNeutral(units[i]) then
				local cell = CellAt(x, z)
				local here = found[cell]
					or { mobile = 0, mobileWorth = 0, fixed = 0, worth = 0, extractors = 0, topWorth = -1 }
				found[cell] = here
				if not isFixed[unitDefID] then
					here.mobile, here.mobileWorth = here.mobile + strength, here.mobileWorth + worth
					here.mobileX, here.mobileZ = x, z
				else
					here.fixed, here.worth = here.fixed + strength, here.worth + worth
					here.extractors = here.extractors + ((ai.SimpleExtractorDefs[unitDefID] or 0) > 0 and 1 or 0)
					if worth > here.topWorth then
						here.topWorth, here.x, here.z = worth, x, z
					end
				end
			end
		end
	end

	-- Outside of Look, inside which the engine hides that a unit was seen before. Only buildings are still where they were.
	local function Recall(allyTeamID, found, units, first, last)
		for i = first, last do
			local wasSeen = (spGetUnitLosState(units[i], allyTeamID, true) or 0) % 8 >= 4
			if wasSeen and isFixed[spGetUnitDefID(units[i])] then
				AddUnits(found, units, i, i)
			end
		end
	end

	local NOTHING = { mobile = 0, mobileWorth = 0, fixed = 0, worth = 0, extractors = 0 }
	local function EndScan(scan, frame)
		local view = scan.view
		local mobile, mobileWorth, fixed, worth = view.mobile, view.mobileWorth, view.fixed, view.worth
		local extractors = view.extractors
		for cell = 1, CELL_COUNT do
			-- Tested again: a building can come into sight after the first test, or leave it before it was read.
			local isInSight = scan.inSight[cell] and IsInSight(view, cell)
			if isInSight then
				view.lookedAt[cell] = scan.startedAt
			end
			local found = scan.found[cell] or NOTHING
			if found.mobile > 0 then
				mobile[cell], mobileWorth[cell], view.mobileAt[cell] = found.mobile, found.mobileWorth, frame
				view.mobileX[cell], view.mobileZ[cell] = found.mobileX, found.mobileZ
			elseif isInSight or frame - view.mobileAt[cell] > MOBILE_LIFE then
				mobile[cell], mobileWorth[cell] = 0, 0
			end
			if isInSight then
				fixed[cell], worth[cell], extractors[cell] = 0, 0, 0 -- else a scan only adds
			end
			if found.x and (found.worth > worth[cell] or fixed[cell] + worth[cell] == 0) then
				view.x[cell], view.z[cell] = found.x, found.z
			end
			fixed[cell], worth[cell] = max(fixed[cell], found.fixed), max(worth[cell], found.worth)
			extractors[cell] = max(extractors[cell], found.extractors)
		end
		ListKnown(view)
		view.scannedAt = view.recalls and -math.huge or frame -- it still has to see what is there now
		view.recalls = false
	end

	-- One step of the running scan, or the start of the next one.
	function ai.StepScan(frame)
		local scan = ai.scan
		if frame % TURN_FRAMES == 0 then
			return
		elseif not scan then
			ai.scan = StartScan(frame)
		elseif scan.at <= #scan.units then
			local last = min(scan.at + UNITS_PER_STEP - 1, #scan.units)
			if scan.view.recalls then
				Recall(scan.view.allyTeamID, scan.found, scan.units, scan.at, last)
			else
				Look(scan.teamID, AddUnits, scan.found, scan.units, scan.at, last)
			end
			scan.at = last + 1
		else
			ai.scan = nil
			EndScan(scan, frame)
			ai.RaiseAlarms(scan.view)
		end
		if scan or ai.scan then
			ai.queriesLeft = ai.queriesLeft - STEP_QUERIES
		end
	end

	for _, teamID in ipairs(SimpleAITeamIDs) do
		ai.JoinView(teamID)
	end
	ai.Look = Look
	ai.CellAt = CellAt
	ai.CellCentre = CellCentre
	ai.ListKnown = ListKnown
end
