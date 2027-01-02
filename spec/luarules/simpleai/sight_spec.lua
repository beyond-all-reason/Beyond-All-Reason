-- luarules/simpleai/sight.lua: what a team may read of its enemies, and what its side remembers of them

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local TANK, FACTORY, TURRET = SimpleAISupport.TANK, SimpleAISupport.FACTORY, SimpleAISupport.TURRET
local PLANE, COMMANDER, WALL = SimpleAISupport.PLANE, SimpleAISupport.COMMANDER, SimpleAISupport.WALL
local MEDIC, MEX = SimpleAISupport.MEDIC, SimpleAISupport.MEX -- unarmed
local TURN_FRAMES = 15

-- Cell 86 of 16 x 16, from 2560 to 3072 both ways, and one far away from it.
local CELL, CENTRE = 86, 2816
local OTHER_CELL, OTHER_CENTRE = 188, 5888

-- Its own values, whatever defs.lua gives the types.
local function setDefs(ai)
	for unitDefID in pairs(SimpleAISupport.UNIT_DEFS) do
		ai.threat[unitDefID], ai.targetWorth[unitDefID], ai.isFixed[unitDefID] = 0, 0, nil
	end
	ai.threat[TANK], ai.threat[TURRET], ai.threat[PLANE], ai.threat[COMMANDER] = 200, 170, 90, 600
	ai.targetWorth[TURRET], ai.targetWorth[FACTORY], ai.targetWorth[COMMANDER] = 100, 1800, 8100
	ai.isFixed[TURRET], ai.isFixed[FACTORY], ai.isFixed[WALL] = true, true, true
end

---@class SightSpecUnit: SimpleAISpecWorldUnit
---@field seenBy table<integer, "los"|"radar"|"dot"?>

---@class SightSpecGame: SimpleAISpecGame
---@field ai SimpleAIContext
---@field units table<integer, SightSpecUnit>
---@field alarms SimpleAIView[] those for which the scan asked for alarms

---Team 0 is an honest SimpleAI against the human team 1, unless setup says otherwise.
---@return SightSpecGame game
---@return SimpleAIView view of team 0
local function load(setup)
	setup.teams = setup.teams or { [0] = "SimpleAI", [1] = "" }
	setup.unitDefs = SimpleAISupport.UNIT_DEFS
	setup.metalSpots = {}
	local alarms = {}
	setup.afterFile = {
		["defs.lua"] = setDefs,
		["army.lua"] = function(ai)
			function ai.RaiseAlarms(view)
				alarms[#alarms + 1] = view
			end
		end,
	}
	local game = SimpleAISupport.load(setup) --[[@as SightSpecGame]]
	game.alarms = alarms
	return game, game.ai.viewOf[0]
end

---Plays frames of the scan alone.
local function play(game, frames)
	for frame = game.frame + 1, game.frame + frames do
		game.frame, game.ai.slotFrame = frame, frame
		game.ai.StepScan(frame)
	end
end

---Plays until a scan of the view has ended.
local function scan(game, view)
	local before = view.scannedAt
	for _ = 1, 1000 do
		play(game, 1)
		if view.scannedAt ~= before then
			assert.are.equal(view, game.alarms[#game.alarms])
			return
		end
	end
	error("no scan has ended")
end

local function unit(defID, x, z, sight, fields)
	local seenBy = { [0] = sight }
	return table.merge({ defID = defID, team = 1, x = x, z = z or x, seenBy = seenBy }, fields or {}) --[[@as SightSpecUnit]]
end

---@return table<integer, { x: number, z: number, radius: number }[]> sight of side 0
local function circle(x, radius)
	return { [0] = { { x = x, z = x, radius = radius or 100 } } }
end

---What the view holds: cell -> { mobile, fixed, worth }, of the cells that are not empty.
local function known(view)
	local cells = {}
	for cell = 1, 256 do
		local mobile, fixed, worth = view.mobile[cell], view.fixed[cell], view.worth[cell]
		if mobile + view.mobileWorth[cell] + fixed + worth > 0 then
			cells[cell] = { mobile, fixed, worth }
		end
	end
	return cells
end

describe("SimpleAI's sight", function()
	it("reads with the rights of an honest team, without type or place where it sees none", function()
		local game = load({
			units = {
				[1] = unit(TANK, 100, 200, "los"),
				[2] = unit(TANK, 300, 400, "radar"),
				[3] = unit(TANK, 500, 600, "dot"),
				[4] = unit(TANK, 700, 800),
			},
		})
		local Seen = game.ai.Seen
		assert.are.same({ 100, 0, 200, TANK }, { Seen(0, 1) })
		assert.are.same({ 300, 0, 400, TANK }, { Seen(0, 2) })
		assert.are.same({ 500, 0, 600 }, { Seen(0, 3) })
		assert.are.same({}, { Seen(0, 4) })
		assert.are.same({}, { Seen(0, 5) })
		assert.are.equal(5, game.lookCount)
		assert.is_nil(game.readTeam)
	end)

	it("reads directly for a team that sees all", function()
		local game = load({ seesAll = { [0] = true }, units = { [4] = unit(TANK, 700, 800) } })
		assert.are.same({ 700, 0, 800, TANK }, { game.ai.Seen(0, 4) })
		assert.are.equal(0, game.lookCount)
	end)

	it("passes an error on and restores the rights", function()
		local game = load({})
		assert.has_error(function()
			game.ai.Look(0, error, "boom", 0)
		end, "boom")
		assert.is_nil(game.readTeam)
	end)

	it("adds up the strength of a cell and its neighbours, not across the edge of the map", function()
		local game, view = load({})
		local ai = game.ai
		for cell = 1, 256 do
			view.mobile[cell], view.fixed[cell] = 1, 10
		end
		assert.are.same({ 99, 11 }, { ai.ThreatAt(0, 600, 600) })
		assert.are.same({ 44, 11 }, { ai.ThreatAt(0, 0, 0) })
		assert.are.same({ 66, 11 }, { ai.ThreatAt(0, 8191, 600) })
		assert.are.same({ 9, 90 }, { ai.KnownAround(0, 600, 600) })
		assert.are.same({ 6, 60 }, { ai.KnownAround(0, 8191, 600) })
	end)

	it("adds up the strength of the cells with their centre in a circle", function()
		local game = load({})
		local ai = game.ai
		SimpleAISupport.know(ai, CELL, { mobile = 100, fixed = 20 })
		SimpleAISupport.know(ai, CELL + 1, { fixed = 3 })
		for radius, expected in pairs({ [511] = 120, [512] = 123 }) do
			assert.are.equal(expected, ai.KnownWithin(0, CENTRE, CENTRE, radius))
		end
		assert.are.equal(0, ai.KnownWithin(0, OTHER_CENTRE, OTHER_CENTRE, 1000))
	end)
end)

describe("SimpleAI's memory", function()
	it("lists the cells in which something is known, in their order, with the strength around each", function()
		local game, view = load({
			sight = circle(CENTRE, 3000),
			units = {
				[1] = unit(FACTORY, OTHER_CENTRE, nil, "los"),
				[2] = unit(TANK, CENTRE, nil, "los"),
				[3] = unit(TURRET, CENTRE + 512, nil, "los"),
			},
		})
		assert.are.same({}, view.known)
		scan(game, view)
		assert.are.same({ CELL, CELL + 17, OTHER_CELL }, view.known)
		assert.are.same({ 370, 370, 0 }, view.knownThreat)
		assert.are.equal(370, view.knownStrength) -- of all together
		game.units[1], game.units[2] = nil, nil
		scan(game, view)
		assert.are.same({ { CELL + 17, OTHER_CELL }, { 170, 0 } }, { view.known, view.knownThreat })
		assert.are.equal(170, view.knownStrength)
	end)

	it("holds the strength and worth of what the side sees, by cell", function()
		local game, view = load({
			units = {
				[1] = unit(TANK, 2600, 2600, "los"),
				[2] = unit(TANK, 3000, 3000, "radar"),
				[3] = unit(TANK, OTHER_CENTRE, nil, "dot"),
				[4] = unit(FACTORY, 2900, 2900, "radar"),
				[5] = unit(TURRET, 2700, 2700, "los"),
				[6] = unit(COMMANDER, 7000, 100, "los"),
				[7] = unit(TANK, 100),
				[8] = unit(TANK, 100, 100, "los", { neutral = true }),
				[9] = unit(PLANE, 100, 100, "los"),
				[10] = unit(WALL, 100, 100, "los"),
				[11] = unit(TANK, 100, 100, "los", { team = 9 }), -- Gaia
				[12] = unit(TANK, 100, 100, "los", { team = 0 }),
				[13] = unit(TANK, 9000, -50, "dot"),
				[14] = unit(MEDIC, 2650, nil, "los"),
				[15] = unit(COMMANDER, 7000, 100, "los"),
			},
		})
		scan(game, view)
		assert.are.same({
			[CELL] = { 400, 170, 1900 },
			[OTHER_CELL] = { 100, 0, 0 },
			[14] = { 1200, 0, 0 },
			[16] = { 100, 0, 0 },
		}, known(view))
		assert.are.same({ 2900, 2900 }, { view.x[CELL], view.z[CELL] })
		assert.are.same({ 3000, 3000 }, { view.mobileX[CELL], view.mobileZ[CELL] })
		assert.are.equal(16200, view.mobileWorth[14])
		assert.are.equal(view.scannedAt, view.mobileAt[CELL])
	end)

	it("knows a building until its own place is seen empty", function()
		local PLACE = 2600
		for _, row in ipairs({
			{ "unseen", { 0, 170, 100 } },
			{ "still there", { 0, 170, 100 }, sight = circle(PLACE), sees = "los" },
			{ "only a dot in its cell", { 100, 170, 100 }, dot = true },
			{ "its place seen empty", nil, sight = circle(PLACE), isGone = true },
			{ "gone unseen", { 0, 170, 100 }, isGone = true },
			{ "gone, only the centre seen", { 0, 170, 100 }, sight = circle(CENTRE), isGone = true, isNotSeen = true },
		}) do
			local game, view = load({ units = { [1] = unit(TURRET, PLACE, nil, "los") } })
			scan(game, view)
			game.units[1].seenBy[0] = row.sees
			game.units[2] = row.dot and unit(TANK, CENTRE, nil, "dot")
			game.sight = row.sight or {}
			if row.isGone then
				game.units[1] = nil
			end
			scan(game, view)
			assert.are.same({ [CELL] = row[2] }, known(view), row[1])
			assert.are.equal(row.sight ~= nil and not row.isNotSeen, view.lookedAt[CELL] > 0, row[1])
		end
	end)

	it("forgets an unarmed building too, and what a commander is worth", function()
		local game, view = load({
			units = { [1] = unit(MEX, 2600, nil, "los"), [2] = unit(COMMANDER, OTHER_CENTRE, nil, "los") },
		})
		game.ai.targetWorth[MEX], game.ai.isFixed[MEX] = 50, true
		scan(game, view)
		assert.are.same({ [CELL] = { 0, 0, 50 }, [OTHER_CELL] = { 600, 0, 0 } }, known(view))
		assert.are.same({ 1, 0 }, { view.extractors[CELL], view.extractors[OTHER_CELL] })
		game.units = {}
		game.sight =
			{ [0] = { { x = 2600, z = 2600, radius = 100 }, { x = OTHER_CENTRE, z = OTHER_CENTRE, radius = 100 } } }
		scan(game, view)
		assert.are.same({}, known(view))
		assert.are.equal(0, view.extractors[CELL])
	end)

	it("knows the place of an armed object that is worth nothing", function()
		local game, view = load({ units = { [1] = unit(TURRET, 2600, nil, "los") } })
		game.ai.targetWorth[TURRET] = 0
		scan(game, view)
		assert.are.same({ 2600, 2600 }, { view.x[CELL], view.z[CELL] })
		game.units, game.sight = {}, circle(2600)
		scan(game, view)
		assert.are.same({}, known(view))
	end)

	it("holds of a cell only what is in sight there, once the place of its best building is", function()
		local game, view = load({
			units = { [1] = unit(TURRET, 2600, nil, "los"), [2] = unit(FACTORY, 3000, nil, "los") },
		})
		scan(game, view)
		game.units[1].seenBy[0] = nil
		game.sight = circle(2600)
		scan(game, view)
		assert.are.same({ [CELL] = { 0, 170, 1900 } }, known(view))
		game.sight = circle(3000)
		scan(game, view)
		assert.are.same({ [CELL] = { 0, 0, 1800 } }, known(view))
		assert.are.same({ 3000, 3000 }, { view.x[CELL], view.z[CELL] })
	end)

	it("moves the place of a cell to a better building", function()
		local game, view = load({ units = { [1] = unit(TURRET, 2600, nil, "los") } })
		scan(game, view)
		game.units[1].seenBy[0] = nil
		game.units[2] = unit(FACTORY, 3000, nil, "los")
		scan(game, view)
		assert.are.same({ [CELL] = { 0, 170, 1800 } }, known(view))
		assert.are.same({ 3000, 3000 }, { view.x[CELL], view.z[CELL] })
		game.units[1].seenBy[0], game.units[2].seenBy[0] = "los", nil
		scan(game, view)
		assert.are.same({ 3000, 3000 }, { view.x[CELL], view.z[CELL] })
	end)

	it("keeps a building that comes into sight or leaves it during a scan", function()
		for _, comes in ipairs({ true, false }) do
			local game, view = load({ units = { [1] = unit(TURRET, CENTRE, nil, "los") } })
			scan(game, view)
			game.units[1].seenBy[0] = nil
			game.sight = comes and {} or circle(CENTRE)
			while not game.ai.scan do
				play(game, 1)
			end
			game.sight = comes and circle(CENTRE) or {}
			scan(game, view)
			assert.are.same({ [CELL] = { 0, 170, 100 } }, known(view), tostring(comes))
		end
	end)

	it("knows a mobile unit for 150 seconds, or until the centre of its cell is seen without it", function()
		local game, view = load({ units = { [1] = unit(TANK, CENTRE, nil, "los") } })
		scan(game, view)
		local seenAt = view.scannedAt
		game.units[1].x, game.units[1].z = OTHER_CENTRE, OTHER_CENTRE
		scan(game, view)
		assert.are.same({ [CELL] = { 200, 0, 0 }, [OTHER_CELL] = { 200, 0, 0 } }, known(view))
		game.sight = circle(CENTRE)
		scan(game, view)
		assert.are.same({ [OTHER_CELL] = { 200, 0, 0 } }, known(view))

		game.units[1].seenBy[0] = nil
		seenAt = view.scannedAt
		repeat
			scan(game, view)
			assert.are.equal(view.scannedAt - seenAt <= 4500 and 200 or 0, view.mobile[OTHER_CELL])
		until view.scannedAt - seenAt > 4500
	end)

	it("sees every cell and every building at each scan of a team that sees all", function()
		local game, view = load({
			seesAll = { [0] = true },
			units = { [1] = unit(TURRET, 2600), [2] = unit(TANK, OTHER_CENTRE) },
		})
		scan(game, view)
		assert.are.same({ [CELL] = { 0, 170, 100 }, [OTHER_CELL] = { 200, 0, 0 } }, known(view))
		assert.is_true(view.lookedAt[1] > 0 and view.lookedAt[256] > 0)
		game.units = {}
		scan(game, view)
		assert.are.same({}, known(view))
		assert.are.same({ 0, 0 }, { game.lookCount, game.sightQueries })
	end)
end)

describe("SimpleAI's scan", function()
	it("reads at most 60 units per frame, and changes the view only in its last one", function()
		local reads = 0
		local units = {}
		for unitID = 1, 600 do
			units[unitID] = unit(TANK, CENTRE, nil, "los")
		end
		local game, view = load({
			units = units,
			spring = {
				GetUnitNeutral = function()
					reads = reads + 1
					return false
				end,
			},
		})
		local frames, total = 0, 0
		while view.scannedAt < 0 do
			assert.are.same({}, known(view))
			assert.are.equal(-math.huge, view.lookedAt[CELL])
			reads = 0
			play(game, 1)
			assert.is_true(reads <= 60)
			frames, total = frames + 1, total + reads
		end
		assert.are.equal(600, total)
		assert.are.equal(200 * 600, view.mobile[CELL])
		assert.are.equal(1 + 10 + 1, frames)
	end)

	it("takes no step in the frames in which a turn starts", function()
		local game = load({})
		for frame = TURN_FRAMES, 900, TURN_FRAMES do
			game.frame = frame - 1
			play(game, 1)
			assert.is_nil(game.ai.scan)
		end
		play(game, 1)
		assert.is_truthy(game.ai.scan)
	end)

	it("renews each view after 60 frames, the oldest one first", function()
		local circles = { { x = CENTRE, z = CENTRE, radius = 100 } }
		local game, view = load({
			sight = { [0] = circles, [1] = circles },
			teams = { [0] = "SimpleAI", [1] = "SimpleAI" },
			dials = { cover = 0, alarmOdds = 0 }, -- each ally takes a step more
		})
		local other = game.ai.viewOf[1]
		scan(game, view)
		assert.are.equal(-math.huge, other.scannedAt)
		local before = view.scannedAt
		scan(game, other)
		assert.are.equal(before, view.scannedAt)
		assert.are.same({ 1, 3 }, { view.lookedAt[CELL], other.lookedAt[CELL] })
		scan(game, view)
		assert.are.equal(61, view.scannedAt - before)
		game.frame, before = game.frame + 100, view.scannedAt -- both are due
		scan(game, other)
		assert.are.equal(before, view.scannedAt)
	end)

	it("leaves out a unit that died since it started", function()
		local tank = unit(TANK, CENTRE, nil, "los")
		local game, view = load({ units = { [1] = tank, [2] = tank } })
		play(game, 1)
		game.units[1] = nil
		scan(game, view)
		assert.are.same({ [CELL] = { 200, 0, 0 } }, known(view))
	end)

	-- Each side sees 50 units, which takes three frames to scan.
	for sides, period in pairs({ [8] = 70, [16] = 80 }) do
		it("renews the views of " .. sides .. " sides with many units each in turn", function()
			local setup, units = { teams = {} }, {}
			for index = 0, sides - 1 do
				local teamID = index + 10 -- not that of Gaia
				setup.teams[teamID] = "SimpleAI"
				for i = 1, 200 do
					local seenBy = { [(index + 1) % sides + 10] = i <= 50 and "los" or nil }
					units[index * 200 + i] = { defID = TANK, team = teamID, x = CENTRE, z = CENTRE, seenBy = seenBy }
				end
			end
			setup.units = units
			local game = load(setup)
			play(game, period)
			for _ = 1, 3 do
				for teamID = 10, sides + 9 do
					local view = game.ai.viewOf[teamID]
					assert.is_true(game.frame - view.scannedAt <= period, teamID)
					assert.are.same({ [CELL] = { 50 * 200, 0, 0 } }, known(view))
				end
				play(game, 97)
			end
		end)
	end

	it("costs nothing without a team", function()
		local game = load({ teams = { [0] = "" }, singlePlayer = true })
		play(game, 100)
		assert.are.same({}, game.ai.viewOf)
		assert.are.same({ 0, 0 }, { game.lookCount, game.sightQueries })
	end)
end)

describe("SimpleAI's views", function()
	it("are shared by the teams of a side, and hold the unseen enemies with the mod option alone", function()
		for isOn, expected in pairs({ [true] = { [CELL] = { 0, 170, 100 } }, [false] = {} }) do
			local game, view = load({
				teams = { [0] = "SimpleAI", [1] = "SimpleAI", [2] = "SimpleAI" },
				allyTeams = { [2] = 0 },
				modOptions = { simpleai_fullsight = isOn },
				units = { [1] = unit(TURRET, CENTRE) },
			})
			local viewOf = game.ai.viewOf
			assert.are.equal(view, viewOf[2])
			assert.are_not.equal(view, viewOf[1])
			scan(game, view)
			assert.are.same(expected, known(view))
		end
	end)

	it("start in the middle of a game with the buildings that the side saw before", function()
		for name, case in pairs({
			["honest"] = { frame = 5000, turret = 170 },
			["at the start of a game"] = { frame = 0, turret = 0 },
			["sees all"] = { seesAll = true, frame = 5000, turret = 170, unseen = 170 },
		}) do
			local knownBy = { [0] = true }
			---@type table<integer, SightSpecUnit>
			local units = {
				[1] = unit(TURRET, CENTRE, nil, nil, { knownBy = knownBy }),
				[2] = unit(TURRET, OTHER_CENTRE),
				[3] = unit(TANK, 700, nil, nil, { knownBy = knownBy }),
				[4] = unit(TANK, 1300, nil, "los"),
				[5] = unit(TURRET, 7000, nil, "dot"), -- never in sight
			}
			for unitID = 6, 100 do -- more than one step reads
				units[unitID] = unit(TANK, OTHER_CENTRE)
			end
			units[101] = unit(TURRET, CENTRE, nil, nil, { knownBy = knownBy, team = 9 }) -- Gaia
			local modOptions = { simpleai_fullsight = case.seesAll }
			local game = load({ teams = { [0] = false, [1] = "" }, units = units, modOptions = modOptions })
			local ai = game.ai
			game.frame = case.frame
			ai.AdoptTeam(0)
			local view = ai.viewOf[0]
			play(game, 12)
			assert.are.equal(case.turret, view.fixed[CELL], name)
			assert.are.equal(case.unseen or 0, view.fixed[OTHER_CELL], name)
			assert.are.equal(case.unseen or 0, view.fixed[ai.CellAt(7000, 7000)], name)
			assert.are.equal(case.unseen and 200 or 0, view.mobile[ai.CellAt(700, 700)], name)
			assert.are.equal(200, view.mobile[ai.CellAt(1300, 1300)], name) -- by the scan right after it
			assert.is_true(view.scannedAt > 0)
		end
	end)

	it("go with their last team, also during a scan", function()
		local game, view = load({
			teams = { [0] = "SimpleAI", [1] = "SimpleAI", [2] = "SimpleAI" },
			allyTeams = { [2] = 0 },
			units = { [1] = unit(TANK, CENTRE, nil, "los") },
		})
		local ai = game.ai
		play(game, 1)
		-- As a release does, which takes the team off the list first.
		local function leave(teamID)
			table.removeFirst(ai.SimpleAITeamIDs, teamID)
			ai.LeaveView(teamID)
			ai.seesAll[teamID] = nil
			assert.is_nil(ai.viewOf[teamID])
		end
		assert.are.equal(view, assert(ai.scan).view)
		leave(0) -- the scan read with its rights
		assert.is_nil(ai.scan)
		scan(game, view) -- with those of the other team
		assert.are.same({ [CELL] = { 200, 0, 0 } }, known(view))

		while not (ai.scan and ai.scan.view == view) do
			play(game, 1)
		end
		local running = ai.scan
		leave(1) -- it is not the view of this scan
		assert.are.equal(running, ai.scan)
		leave(2)
		assert.is_nil(ai.scan)
		play(game, 100)
		assert.is_nil(ai.scan)
	end)
end)

describe("The world of SimpleAI's specs", function()
	it("refuses to read an unseen enemy outside of Look, and orders inside of it", function()
		local game = load({
			units = {
				[1] = unit(TANK, 100),
				[2] = unit(TANK, 100, nil, "dot"),
				[3] = unit(TANK, 100, nil, nil, { knownBy = { [0] = true } }),
				[4] = unit(TANK, 100, nil, nil, { team = 0 }),
			},
		})
		local functions = game.env.Spring
		for _, name in ipairs({ "GetUnitDefID", "GetUnitPosition", "GetUnitNeutral", "GetUnitTeam" }) do
			for unitID = 1, name == "GetUnitDefID" and 2 or 3 do
				assert.has_error(function()
					functions[name](unitID)
				end)
			end
			functions[name](4)
		end
		assert.has_error(function()
			game.ai.Look(0, functions.GiveOrderToUnit, 4, 0, 0, 0)
		end)
	end)
end)
