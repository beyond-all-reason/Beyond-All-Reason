-- sight.lua -------------------------------------------------------------------
-- What a team may know of its enemies: reads with the rights of a team, and what each side remembers of the map.
--  - The map is a grid of 512-elmo cells, numbered from 1, row by row. A view holds one number per cell and kind of fact.
--  - Teams of one ally team share a view.
--  - A scan renews one view in steps, one step per frame. The last one writes it, so no decision sees half a scan.
--  - With the dial `memory` armies also remember each enemy unit where it was seen last, and trust that less and less.
--  - With the dials `cover` or `alarmOdds` a scan also adds up where the units of the own side stand, a team in each step.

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
	local SimpleAITeamIDs, levelOf = ai.SimpleAITeamIDs, ai.levelOf
	local threat, targetWorth, isFixed, canFly = ai.threat, ai.targetWorth, ai.isFixed, ai.canFly
	local groundRange = ai.groundRange
	local armies, groupOf, memberOf = ai.armies, ai.groupOf, ai.memberOf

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
	---@field turretRange number[] the longest ai.groundRange of its armed buildings
	---@field turretX number[] place of that one, while turretRange > 0
	---@field turretZ number[]
	---@field x number[] place of the building with the most worth, while fixed + worth > 0
	---@field z number[]
	---@field lookedAt number[] start of the last scan that had it in sight, see IsInSight; -math.huge = never
	---@field hasCover boolean? a team of it wants the next two lists, which are 0 without that
	---@field cover number[] threat of the armed units of its own side on the ground, without guards and those in repair
	---@field humanCover number[] the part of it from teams that SimpleAI does not play
	---@field known integer[] the cells in which something is known, in ascending order
	---@field knownThreat number[] AreaThreat of each cell of that list
	---@field knownStrength number threat of all that is known, together
	---@field memory number frames until its armies forget a unit, the most of its teams, 0 = they remember none
	---@field remembered number[]? threat of the remembered units by cell, less of those seen long ago; nil without a memory
	---@field units SimpleAIRememberedUnit[]? in the order in which they were first seen
	---@field unitByID table<integer, SimpleAIRememberedUnit?>?
	---@field hasParts boolean? a team of it wants the next two lists
	---@field knownMobile number[] by the list `known`, the two parts of the threat around: units, also remembered ones
	---@field knownFixed number[] and buildings

	---@class SimpleAIRememberedUnit an enemy that can move, not fly
	---@field unitID integer
	---@field x number where it was seen last
	---@field z number
	---@field strength number its threat
	---@field seenAt integer start of the last scan that found it
	---@field isDead boolean? it died in sight

	---@class SimpleAIScan
	---@field view SimpleAIView
	---@field teamID integer a played team of the side, whose rights it reads with
	---@field startedAt integer frame
	---@field inSight boolean[] by cell, before it read the units
	---@field units integer[] of the other sides
	---@field at integer index of the next one to read
	---@field found table<integer, table<string, number>> cell -> facts named as in the view
	---@field allies integer[] teams of the side whose units give cover
	---@field ally integer index of the next one to read
	---@field cover table<integer, number?> by cell
	---@field humanCover table<integer, number?>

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

	-- The parts of AreaThreat. Of a cell that the side saw empty since then the remembered units still count.
	local function PartsAround(view, cell, remembered)
		local mobile, fixed, columns = 0, 0, CELLS.COLUMNS ---@type number, number, integer
		local column = (cell - 1) % columns
		for rowStart = cell - columns, cell + columns, columns do
			for other = rowStart - (column > 0 and 1 or 0), rowStart + (column < columns - 1 and 1 or 0) do
				mobile = mobile + max(view.mobile[other] or 0, remembered and remembered[other] or 0)
				fixed = fixed + (view.fixed[other] or 0)
			end
		end
		return mobile, fixed
	end

	function ai.KnownAround(teamID, x, z)
		local view = viewOf[teamID]
		return PartsAround(view, CellAt(x, z), levelOf[teamID].memory > 0 and view.remembered or nil)
	end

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

	-- Goes through all cells, so not for every turn.
	function ai.KnownMobile(teamID)
		local view, threat, seenAt = viewOf[teamID], 0, -math.huge ---@type any, number, number
		local remembered = levelOf[teamID].memory > 0 and view.remembered
		for cell = 1, CELL_COUNT do
			threat = threat + max(view.mobile[cell], remembered and remembered[cell] or 0)
			local hasBuilding = view.fixed[cell] + view.worth[cell] > 0
			seenAt = max(seenAt, view.mobileAt[cell], hasBuilding and view.lookedAt[cell] or -math.huge)
		end
		return threat, seenAt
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
				if view.hasParts then
					view.knownMobile[count], view.knownFixed[count] = PartsAround(view, cell, view.remembered)
				end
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

	-- What the armies of a team on this level read of the view besides the rest. With all in sight there is nothing to remember.
	local function AddFacts(view, level)
		local memory = not view.seesAll and level.memory or 0
		if memory > 0 and not view.remembered then
			view.remembered, view.units, view.unitByID = PerCell(0), {}, {}
		end
		view.memory = max(view.memory, memory)
		view.hasParts = view.hasParts or memory > 0 or level.marginMobile ~= level.marginFixed
		view.hasCover = view.hasCover or level.cover > 0 or level.alarmOdds > 0
	end

	-- Call it after SetLevel, which decides about full sight, for all teams alike.
	function ai.JoinView(teamID)
		local allyTeamID = allyTeamOf[teamID]
		for _, view in pairs(viewOf) do
			if view.allyTeamID == allyTeamID then
				viewOf[teamID] = view
				AddFacts(view, levelOf[teamID])
				ListKnown(view)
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
			cover = PerCell(0),
			humanCover = PerCell(0),
			turretRange = PerCell(0),
			turretX = PerCell(0),
			turretZ = PerCell(0),
			known = {},
			knownThreat = {},
			knownStrength = 0,
			memory = 0,
			knownMobile = {},
			knownFixed = {},
		} ---@type table
		for _, name in ipairs({ "mobile", "mobileWorth", "mobileX", "mobileZ", "fixed", "worth", "x", "z" }) do
			view[name] = PerCell(0)
		end
		viewOf[teamID] = view
		AddFacts(view, levelOf[teamID])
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
		scan.allies = view.hasCover and Spring.GetTeamList(view.allyTeamID) or {}
		scan.ally, scan.cover, scan.humanCover = 1, {}, {}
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

	-- The view gets them with the end of the scan.
	local function RememberUnit(view, unitID, x, z, strength, seenAt)
		local unit = view.unitByID[unitID]
		if not unit then
			unit = { unitID = unitID }
			view.unitByID[unitID] = unit
			view.units[#view.units + 1] = unit
		end
		unit.x, unit.z, unit.strength, unit.seenAt = x, z, strength, seenAt
	end

	-- Of any unit, while it can still be read. An army forgets only what died in sight.
	function ai.NoticeDeath(unitID)
		for _, teamID in ipairs(SimpleAITeamIDs) do
			local view = viewOf[teamID]
			local unitByID = view and view.unitByID
			local unit = unitByID and unitByID[unitID]
			if unitByID and unit and Spring.IsUnitInLos(unitID, allyTeamOf[teamID]) then
				unit.isDead, unitByID[unitID] = true, nil
			end
		end
	end

	-- At the end of a scan: forgets the dead and those not seen for too long, and adds up the others by cell.
	local function RenewMemory(view, now)
		local remembered, units, count = view.remembered, view.units, 0
		for cell = 1, CELL_COUNT do
			remembered[cell] = 0
		end
		for i = 1, #units do
			local unit = units[i]
			local share = 1 - (now - unit.seenAt) / view.memory
			if share > 0 and not unit.isDead then
				local cell = CellAt(unit.x, unit.z)
				count = count + 1
				units[count], remembered[cell] = unit, remembered[cell] + share * unit.strength
			elseif view.unitByID[unit.unitID] == unit then
				view.unitByID[unit.unitID] = nil
			end
		end
		for i = #units, count + 1, -1 do
			units[i] = nil
		end
	end

	-- What a cell holds, as long as nothing was found in it.
	local NOTHING =
		{ mobile = 0, mobileWorth = 0, fixed = 0, worth = 0, extractors = 0, turretRange = 0, topWorth = -1 }

	-- Runs inside of Look, except for a recall. Units can be gone since the list was made. The view only for one with a memory.
	local function AddUnits(found, units, first, last, view, seenAt)
		for i = first, last do
			local x, _, z, unitDefID = ReadUnit(units[i])
			local strength, worth = threat[unitDefID] or UNKNOWN_THREAT, targetWorth[unitDefID] or 0
			if x and strength + worth > 0 and not canFly[unitDefID] and not spGetUnitNeutral(units[i]) then
				local cell = CellAt(x, z)
				local here = found[cell] or table.shallowCopy(NOTHING)
				found[cell] = here
				if not isFixed[unitDefID] then
					here.mobile, here.mobileWorth = here.mobile + strength, here.mobileWorth + worth
					here.mobileX, here.mobileZ = x, z
					if view then
						RememberUnit(view, units[i], x, z, strength, seenAt)
					end
				else
					here.fixed, here.worth = here.fixed + strength, here.worth + worth
					here.extractors = here.extractors + ((ai.SimpleExtractorDefs[unitDefID] or 0) > 0 and 1 or 0)
					if strength > 0 and groundRange[unitDefID] > here.turretRange then
						here.turretRange, here.turretX, here.turretZ = groundRange[unitDefID], x, z
					end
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

	-- Adds up what the next team of the side gives cover with: an army where its units were at their last visit, without an
	-- engine call for each place, and the units of a human where they are.
	local function AddCover(scan)
		local teamID = scan.allies[scan.ally]
		scan.ally = scan.ally + 1
		local isPlayed, army = ai.teams[teamID] ~= nil, armies[teamID]
		local cover, humanCover = scan.cover, scan.humanCover
		local units = spGetTeamUnits(teamID)
		for i = 1, #units do
			local unitID, member = units[i], memberOf[units[i]]
			local isIn = not isPlayed or (member and member.x and army and groupOf[unitID] ~= army.guards)
			local unitDefID = isIn and spGetUnitDefID(unitID)
			local strength = unitDefID and not (canFly[unitDefID] or isFixed[unitDefID]) and threat[unitDefID] or 0
			if strength > 0 and (isPlayed or not Spring.GetUnitIsBeingBuilt(unitID)) then
				local x, z = member and member.x, member and member.z ---@type number?, number?
				if not isPlayed then
					local unitX, _, unitZ = spGetUnitPosition(unitID)
					x, z = unitX, unitZ
				end
				local cell = CellAt(x, z)
				cover[cell] = (cover[cell] or 0) + strength
				humanCover[cell] = (humanCover[cell] or 0) + (isPlayed and 0 or strength)
			end
		end
	end

	local function EndScan(scan, frame)
		local view = scan.view
		local mobile, mobileWorth, fixed, worth = view.mobile, view.mobileWorth, view.fixed, view.worth
		local extractors, turretRange = view.extractors, view.turretRange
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
				fixed[cell], worth[cell], extractors[cell], turretRange[cell] = 0, 0, 0, 0 -- else a scan only adds
			end
			if found.x and (found.worth > worth[cell] or fixed[cell] + worth[cell] == 0) then
				view.x[cell], view.z[cell] = found.x, found.z
			end
			fixed[cell], worth[cell] = max(fixed[cell], found.fixed), max(worth[cell], found.worth)
			extractors[cell] = max(extractors[cell], found.extractors)
			if found.turretRange > turretRange[cell] then
				turretRange[cell] = found.turretRange
				view.turretX[cell], view.turretZ[cell] = found.turretX, found.turretZ
			end
			if view.hasCover then
				view.cover[cell], view.humanCover[cell] = scan.cover[cell] or 0, scan.humanCover[cell] or 0
			end
		end
		if view.memory > 0 then
			RenewMemory(view, scan.startedAt)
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
		elseif scan.at <= #scan.units or scan.allies[scan.ally] then
			local last = min(scan.at + UNITS_PER_STEP - 1, #scan.units)
			if scan.allies[scan.ally] then
				AddCover(scan)
			end
			if scan.view.recalls then
				Recall(scan.view.allyTeamID, scan.found, scan.units, scan.at, last)
			else
				local view = scan.view.memory > 0 and scan.view or nil
				Look(scan.teamID, AddUnits, scan.found, scan.units, scan.at, last, view, scan.startedAt)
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
