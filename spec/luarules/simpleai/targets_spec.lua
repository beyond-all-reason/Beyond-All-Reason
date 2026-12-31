-- luarules/simpleai/targets.lua and the tables of defs.lua it relies on: what a unit type counts for, which target an
-- army takes and where it looks when it knows none

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local NEVER = -math.huge
local GUN = { { weaponDef = 1 } }

describe("SimpleAI's unit types", function()
	---@return SimpleAIContext ai with this type as number 1
	local function loadType(fields, otherTypes)
		local unitDefs = { SimpleAISupport.unitDef("unit", fields), unpack(otherTypes or {}) }
		return (assert(SimpleAISupport.load({ teams = { [0] = "SimpleAI" }, unitDefs = unitDefs }).ai))
	end

	it("have a threat by their cost and weapons", function()
		for name, case in pairs({
			["tank"] = { 200, { speed = 60, metalCost = 200, maxWeaponRange = 101 } },
			["unarmed bot"] = { 0, { speed = 60, metalCost = 200 } },
			["anti-air tank"] = { 0, { speed = 60, maxWeaponRange = 300, customParams = { unitgroup = "aa" } } },
			["mobile anti-nuke"] = {
				0,
				{ speed = 60, metalCost = 1150, maxWeaponRange = 72000, customParams = { unitgroup = "antinuke" } },
			},
			["spy"] = { 0, { speed = 60, maxWeaponRange = 100 } },
			["commander"] = { 600, { speed = 40, metalCost = 2700, customParams = { iscommander = true } } },
			["evolved commander"] = { 3900, { speed = 40, metalCost = 6000, customParams = { iscommander = true } } },
			["light turret"] = { 170, { isBuilding = true, metalCost = 85, maxWeaponRange = 300 } },
			["better turret"] = { 450, { isBuilding = true, metalCost = 300, maxWeaponRange = 300 } },
			["heavy turret"] = { 450, { isBuilding = true, metalCost = 1100, maxWeaponRange = 3000 } },
			["fortress"] = { 1000, { isBuilding = true, metalCost = 3000, maxWeaponRange = 300 } },
			["long-range cannon"] = { 0, { isBuilding = true, metalCost = 4500, maxWeaponRange = 3001 } },
			["long-range walker"] = { 900, { speed = 40, metalCost = 900, maxWeaponRange = 3001 } },
			["anti-air turret"] = {
				0,
				{ isBuilding = true, maxWeaponRange = 300, customParams = { unitgroup = "aa" } },
			},
		}) do
			assert.is_near(case[1], loadType(case[2]).threat[1], 0.001, name)
		end
	end)

	it("are worth their cost as a target when they are fixed, factories, commanders and extractors more", function()
		for name, case in pairs({
			["extractor"] = { 1550, { isBuilding = true, metalCost = 50, extractsMetal = 0.001 } },
			["construction turret"] = { 230, { isBuilder = true, metalCost = 230 } },
			["factory"] = { 1800, { isBuilding = true, isFactory = true, metalCost = 600 } },
			["commander"] = { 8100, { speed = 40, metalCost = 2700, customParams = { iscommander = true } } },
			["wall"] = { 0, { isBuilding = true, metalCost = 10, customParams = { objectify = true } } },
			["tank"] = { 0, { speed = 60, metalCost = 200 } },
		}) do
			local ai = loadType(case[2])
			assert.are.equal(case[1], ai.targetWorth[1], name)
			assert.are.equal(not case[2].speed or nil, ai.isFixed[1], name)
		end
	end)

	it("stand where their way of moving lets them", function()
		local HOVER = { hover = true, notsub = true }
		for name, case in pairs({
			["tank"] = { true, nil, { speed = 60, maxWaterDepth = 100, moveDef = { depth = 20 } } },
			["amphibious tank"] = { true, true, { speed = 60, maxWaterDepth = 32, moveDef = { depth = 5000 } } },
			["hovercraft"] = {
				true,
				true,
				{ speed = 60, maxWaterDepth = 0, moveDef = { depth = 0 }, modCategories = HOVER },
			},
			["ship"] = { nil, true, { speed = 60, minWaterDepth = 6, moveDef = { depth = 8 } } },
		}) do
			local ai = loadType(case[3])
			assert.are.equal(case[1], ai.standsOnLand[1], name)
			assert.are.equal(case[2], ai.standsOnWater[1], name)
		end
	end)

	it("have the first cheap and fast one of a factory as its scout", function()
		local factory = { isBuilding = true, isFactory = true, buildOptions = { 2, 3, 4, 5, 6, 7, 8, 9 } } ---@type table
		local function option(metalCost, speed, fields)
			fields = fields or {}
			fields.metalCost, fields.speed = metalCost, speed
			return SimpleAISupport.unitDef("option", fields)
		end
		local others = {
			option(20, 74, { weapons = GUN }),
			option(30, 90, { isBuilder = true, canResurrect = true }),
			option(31, 90, { weapons = GUN, customParams = { unitgroup = "aa" } }),
			option(32, 90, { weapons = GUN, customParams = { unitgroup = "explo" } }),
			option(33, 200, { weapons = GUN, canFly = true }),
			option(151, 200, {}),
			option(34, 90, { weapons = GUN, customParams = { modoption_blocked = true } }),
			option(150, 75, { weapons = GUN }),
			option(20, 200, { canFly = true }),
		}
		factory.buildOptions[9] = 10
		local ai = loadType(factory, others)
		assert.are.same({ 9 }, ai.scoutOf)
		assert.are.same({ [8] = true, [9] = true, [10] = true }, ai.isScout)
		others[7].customParams = {}
		assert.are.same({ 8 }, loadType(factory, others).scoutOf)
		assert.are.same({}, loadType({ isBuilding = true, isFactory = true, buildOptions = { 2, 7 } }, others).scoutOf)
	end)
end)

describe("SimpleAI's targets", function()
	-- Team 0 is at home at 1000, 1000, on a map of 16 x 16 cells.
	local function loadTeam(setup)
		setup.teams = setup.teams or { [0] = "SimpleAI", [1] = "" }
		local ai = assert(SimpleAISupport.load(setup).ai)
		ai.armies[0] = { base = { x = 1000, z = 1000 }, skip = {}, home = { threat = 0 }, waves = {} } --[[@as any]]
		ai.slotFrame = 20000
		return ai, ai.viewOf[0]
	end

	-- facts: what the view holds of the cell, such as worth or fixed. The place is that of the buildings, or of the units
	-- when there are none.
	local function know(ai, x, z, facts)
		local cell, isBuilt = ai.CellAt(x, z), facts.worth or facts.fixed
		facts.x, facts.z = isBuilt and x or 0, isBuilt and z or 0
		facts.mobileX, facts.mobileZ = isBuilt and 0 or x, isBuilt and 0 or z
		SimpleAISupport.know(ai, cell, facts)
		return cell
	end

	local function lookEverywhere(view, frame)
		for cell = 1, #view.lookedAt do
			view.lookedAt[cell] = frame
		end
	end

	-- Ground that is water east of the middle.
	local function halfWater(x)
		return x > 4096 and -100 or 50
	end

	it("need ground that is high or deep enough", function()
		local height = 50
		local ai = loadTeam({
			groundHeight = function()
				return height
			end,
		})
		for name, case in pairs({
			["dry"] = { 50, true, false },
			["shallow"] = { -11, true, false },
			["too deep"] = { -12, false, false },
			["not deep enough"] = { -20, false, false },
			["deep"] = { -21, false, true },
		}) do
			height = case[1]
			assert.are.equal(case[2], ai.IsReachable("land", 0, 0, 0, 0), name)
			assert.are.equal(case[3], ai.IsReachable("water", 0, 0, 0, 0), name)
			assert.is_true(ai.IsReachable("air", 0, 0, 0, 0), name)
			assert.is_true(ai.IsReachable("both", 0, 0, 0, 0), name)
		end
	end)

	-- Water of this depth crosses the map from north to south, with a gap at the southern edge.
	it("are on the same island for land units", function()
		for name, case in pairs({
			["a lake with a way around it"] = { depth = -50, gap = 50, land = 6000 },
			["a sea"] = { depth = -50, gap = -50 },
			["a sea with a ford at its edge"] = { depth = -50, gap = -19, land = 6000 },
			["a sea with a ford that is too deep"] = { depth = -50, gap = -20 },
			["a shallow river"] = { depth = -19, gap = -19, land = 6000 },
		}) do
			local ai = loadTeam({
				groundHeight = function(x, z)
					return (x < 3000 or x > 5000) and 50 or z > 8064 and case.gap or case.depth
				end,
				mapStartPositions = { { 6000, 0, 1000 } },
				metalSpots = {},
			})
			know(ai, 6000, 1000, { worth = 100 })
			assert.are.equal(case.land, (ai.BestTarget(0, "land", 1000, 1000, 500, 0.9)), name)
			assert.are.equal(6000, (ai.BestTarget(0, "both", 1000, 1000, 500, 0.9)), name)
			assert.are.equal(case.land, (ai.NextPlace(0, "land", 1000, 1000, 5500)), name)
			assert.are.equal(6000, (ai.NextPlace(0, "both", 1000, 1000, 5500)), name)
		end
		-- Down the eastern side and then west along the southern edge.
		local ai = loadTeam({
			groundHeight = function(x, z)
				return (x > 6000 or z > 7000) and 50 or -50
			end,
		})
		assert.is_true(ai.IsReachable("land", 7000, 1000, 1000, 7500))
	end)

	-- map_waterlevel.lua moves the ground after SimpleAI has loaded, but not when it is loaded again during a game.
	it("are on the islands that the option for the water level leaves", function()
		for name, case in pairs({
			["drained at the start"] = { option = -600, rise = 600, land = 6000 },
			["loaded again later"] = { option = -600, rise = 0, frame = 900 },
			["without the option"] = { rise = 0 },
		}) do
			local rise = 0
			local ai = loadTeam({
				modOptions = { map_waterlevel = case.option },
				spring = {
					GetGameFrame = function()
						return case.frame or 0
					end,
				},
				groundHeight = function(x)
					return (x > 3000 and x < 5000 and -100 or 50) + rise
				end,
			})
			rise = case.rise
			know(ai, 6000, 1000, { worth = 100 })
			assert.are.equal(case.land, (ai.BestTarget(0, "land", 1000, 1000, 500, 0.9)), name)
		end
	end)

	it("can be radar dots outside of the map, on the island at its edge", function()
		local ai = loadTeam({
			groundHeight = function(x)
				return x > 3000 and x < 5000 and -50 or 50
			end,
		})
		for _, place in ipairs({
			{ -20, 3000, true },
			{ 1000, 8200, true },
			{ 8200, 3000 },
			{ 7000, -20 },
			{ 7000, 8200 },
		}) do
			local cell = know(ai, place[1], place[2], { mobile = 100 })
			assert.are.equal(place[3] and place[1], (ai.BestTarget(0, "land", 1000, 1000, 500, 0.9)))
			SimpleAISupport.know(ai, cell, { mobile = 0 })
		end
	end)

	it("in a square without a number count as reachable", function()
		local ai = loadTeam({
			groundHeight = function(x)
				return x > 6016 and x < 6080 and 50 or x > 3000 and -50 or 50
			end,
		})
		know(ai, 6070, 1000, { worth = 100 }) -- the middle of its square, at 6080, is water
		assert.are.equal(6070, (ai.BestTarget(0, "land", 1000, 1000, 500, 0.9)))
	end)

	describe("for a wave", function()
		it("are the best worth for the strength there and the way", function()
			local ai = loadTeam({})
			know(ai, 3000, 1000, { worth = 50 })
			local factoryCell = know(ai, 5000, 1000, { worth = 1800 })
			local x, z, cell = ai.BestTarget(0, "land", 1000, 1000, 500, 0.9)
			assert.are.same({ 5000, 1000, factoryCell }, { x, z, cell })
			assert.are.equal(5000, (ai.BestTarget(0, "land", 2990, 1000, 500, 0.9)))
			-- The turret stands in the next cell.
			know(ai, 5000, 1500, { fixed = 300 })
			know(ai, 1000, 5400, { worth = 1800 })
			assert.are.equal(1000, (ai.BestTarget(0, "land", 1000, 1000, 500, 0.9)))
		end)

		it("are only those that the wave can beat", function()
			local ai = loadTeam({})
			know(ai, 3000, 1000, { worth = 50 })
			know(ai, 5000, 1000, { worth = 1800, mobile = 300 })
			know(ai, 5000, 1500, { fixed = 300 })
			assert.are.equal(3000, (ai.BestTarget(0, "land", 1000, 1000, 539, 0.9)))
			assert.are.equal(5000, (ai.BestTarget(0, "land", 1000, 1000, 541, 0.9)))
			assert.are.equal(5000, (ai.BestTarget(0, "land", 1000, 1000, 500, 0)))
		end)

		it("are commanders and turrets too", function()
			for _, facts in ipairs({ { mobile = 600, mobileWorth = 8100 }, { fixed = 450 } }) do
				local ai = loadTeam({})
				know(ai, 3000, 1000, { worth = 50 })
				know(ai, 5000, 1000, facts)
				assert.are.equal(5000, (ai.BestTarget(0, "land", 1000, 1000, 1000, 0.9)))
			end
		end)

		it("are the nearest one of equal worth, the first one of two just as near", function()
			local ai = loadTeam({})
			know(ai, 5000, 1000, { worth = 100 })
			know(ai, 4000, 3000, { worth = 100 })
			know(ai, 2000, 3000, { worth = 100 })
			assert.are.equal(2000, (ai.BestTarget(0, "land", 3000, 3000, 500, 0.9)))
		end)

		it("are on ground for the wave", function()
			local ai = loadTeam({ groundHeight = halfWater })
			know(ai, 6000, 1000, { worth = 1800 })
			assert.is_nil(ai.BestTarget(0, "land", 1000, 1000, 500, 0.9))
			assert.are.equal(6000, (ai.BestTarget(0, "water", 1000, 1000, 500, 0.9)))
			know(ai, 3000, 1000, { worth = 50 })
			assert.are.equal(3000, (ai.BestTarget(0, "land", 1000, 1000, 500, 0.9)))
			assert.are.equal(6000, (ai.BestTarget(0, "air", 1000, 1000, 500, 0.9)))
		end)

		it("are not those left out for now, or found empty", function()
			local ai = loadTeam({})
			local farCell = know(ai, 5000, 1000, { worth = 1800 })
			know(ai, 3000, 1000, { worth = 50 })
			ai.armies[0].skip[farCell] = 20001
			assert.are.equal(3000, (ai.BestTarget(0, "land", 1000, 1000, 500, 0.9)))
			ai.slotFrame = 20001
			assert.are.equal(5000, (ai.BestTarget(0, "land", 1000, 1000, 500, 0.9)))
			know(ai, 5000, 1000, { worth = 0 })
			assert.are.equal(3000, (ai.BestTarget(0, "land", 1000, 1000, 500, 0.9)))
		end)

		-- The search goes through the list of known cells only.
		it("are the best of all cells of the map, whatever is known", function()
			local ai, view = loadTeam({ groundHeight = halfWater })
			local seed = 1 ---@type number
			local function roll(high)
				seed = seed * 171 % 30269
				return seed % high
			end
			local function bestOfAll(x, z, force, odds)
				local bestScore, best = 0, nil ---@type number, integer?
				for cell = 1, 256 do
					local built = view.worth[cell] + view.fixed[cell]
					local value = built + view.mobileWorth[cell] + 0.001 * view.mobile[cell]
					local centreX, centreZ = ai.CellCentre(cell)
					local strength = ai.ThreatAt(0, centreX, centreZ)
					local placeX = built > 0 and view.x[cell] or view.mobileX[cell]
					local placeZ = built > 0 and view.z[cell] or view.mobileZ[cell]
					local distance = math.max(math.sqrt((x - placeX) ^ 2 + (z - placeZ) ^ 2), 500)
					local score = value / ((strength + force / 2) * distance)
					if value > 0 and odds * strength <= force and placeX <= 4096 and score > bestScore then
						bestScore, best = score, cell
					end
				end
				return best
			end
			local found = 0
			for _ = 1, 40 do
				for _ = 1, 8 do -- cells also become empty again
					local name = ({ "mobile", "mobileWorth", "fixed", "worth" })[roll(4) + 1] --[[@as string]]
					know(ai, roll(8192), roll(8192), { mobile = 0, mobileWorth = 0, [name] = 100 * roll(6) })
				end
				local x, z, force = roll(4096), roll(8192), 100 + roll(900)
				local expected = bestOfAll(x, z, force, 0.9)
				assert.are.equal(expected, (select(3, ai.BestTarget(0, "land", x, z, force, 0.9))))
				found = found + (expected and 1 or 0)
			end
			assert.is_true(found > 30)
		end)

		it("are units while nothing else is known, also just outside of the map", function()
			local ai = loadTeam({})
			assert.is_nil(ai.BestTarget(0, "land", 1000, 1000, 500, 0.9))
			know(ai, 5000, 1000, { mobile = 100 })
			know(ai, -20, 1000, { mobile = 100 })
			assert.are.equal(-20, (ai.BestTarget(0, "land", 1000, 1000, 500, 0.9)))
			know(ai, 7000, 7000, { worth = 50 })
			assert.are.equal(7000, (ai.BestTarget(0, "land", 1000, 1000, 500, 0.9)))
		end)
	end)

	describe("of a side that is far ahead", function()
		-- An extractor nearby at 2000, a factory at 6000, and tanks in the south that are worth 2000 together. The own armies
		-- are worth 6000.
		local function loadAhead(finish, setup)
			setup = setup or {}
			setup.dials = { finish = finish }
			local ai, view = loadTeam(setup)
			know(ai, 2000, 1000, { worth = 1550 })
			local farCell = know(ai, 6000, 1000, { worth = 1800 })
			know(ai, 4000, 7000, { mobile = 2000 })
			ai.armies[0].home.threat, ai.armies[0].waves = 4000, { { threat = 1500 }, { threat = 500 } }
			lookEverywhere(view, 20000)
			return ai, view, farCell
		end

		local function bestOf(ai)
			return (ai.BestTarget(0, "land", 1000, 1000, 600, 0.9))
		end

		it("are the best worth alone, from the share of its level on", function()
			for name, case in pairs({
				["three times as strong"] = { finish = 3, x = 6000 },
				["2.9 times as strong"] = { finish = 3, home = 3800, x = 2000 },
				["a level that never does it"] = { finish = math.huge, x = 2000 },
				["such a level, against nobody"] = { finish = math.huge, known = 0, x = 2000 },
			}) do
				local ai = loadAhead(case.finish)
				know(ai, 4000, 7000, { mobile = case.known or 2000 })
				ai.armies[0].home.threat = case.home or 4000
				assert.are.equal(case.x, bestOf(ai), name)
			end
		end)

		it("only with a large army, together with those of its allies", function()
			for name, case in pairs({
				["large enough"] = { home = 3000, x = 6000 },
				["too small"] = { home = 2999, x = 2000 },
				["with an ally"] = { home = 0, other = 3000, x = 6000 },
				["with an ally that is too small"] = { home = 0, other = 2999, x = 2000 },
				["with an enemy that is a SimpleAI, too"] = { home = 0, other = 3000, isEnemy = true, x = 2000 },
			}) do
				local ai = loadAhead(1, {
					teams = { [0] = "SimpleAI", [1] = "", [2] = "SimpleAI" },
					allyTeams = { [2] = case.isEnemy and 2 or 0 },
				})
				ai.armies[0].home.threat = case.home
				ai.armies[2] = { home = { threat = case.other or 0 }, waves = {} } --[[@as any]]
				assert.are.equal(case.x, bestOf(ai), name)
			end
		end)

		it("only where it looked in the last two minutes", function()
			for frame, x in pairs({ [16400] = 6000, [16399] = 2000 }) do
				local ai, view, farCell = loadAhead(3)
				view.lookedAt[farCell] = frame
				assert.are.equal(x, bestOf(ai))
			end
		end)

		it("only where the wave can win", function()
			for strength, x in pairs({ [666] = 6000, [667] = 2000 }) do
				local ai = loadAhead(1)
				know(ai, 6000, 1000, { worth = 1800, mobile = strength })
				assert.are.equal(x, bestOf(ai))
			end
		end)

		it("first the commander, and the nearest one of equal worth", function()
			local ai = loadAhead(2)
			know(ai, 7000, 3000, { mobile = 600, mobileWorth = 8100 })
			assert.are.equal(7000, bestOf(ai))
			ai = loadAhead(3)
			know(ai, 7000, 100, { worth = 1800 }) -- in the lowest cell
			know(ai, 4000, 1000, { worth = 1800 })
			assert.are.equal(4000, bestOf(ai))
		end)

		it("the cheapest factory before three extractors, which count for their cost alone", function()
			local ai = loadAhead(3)
			know(ai, 2000, 1000, { worth = 4650, extractors = 3 })
			know(ai, 6000, 1000, { worth = 1410 })
			assert.are.equal(6000, bestOf(ai))
		end)
	end)

	describe("while nothing is known", function()
		local STARTS = { [0] = { 7000, 0, 7000 }, { 7000, 0, 1000 } }
		local SPOTS = { { x = 6000, y = 0, z = 1000 }, { x = 4000, y = 0, z = 1000 }, { x = 3000, y = 0, z = 1000 } }

		---@return SimpleAIContext ai with everything seen in this frame
		---@return SimpleAIView view
		local function loadSeen(frame, setup)
			setup = setup or {}
			setup.mapStartPositions = setup.mapStartPositions or STARTS
			setup.metalSpots = setup.metalSpots == nil and SPOTS or setup.metalSpots
			local ai, view = loadTeam(setup)
			lookEverywhere(view, frame)
			return ai, view
		end

		it("are the enemy starts first, unless seen in the last five minutes", function()
			local ai, view = loadSeen(11000)
			local cell = ai.CellAt(7000, 1000)
			view.lookedAt[ai.CellAt(4000, 1000)] = 0
			assert.are.same({ 7000, 1000, cell }, { ai.NextPlace(0, "land", 1000, 1000, math.huge) })
			view.lookedAt[cell] = 11001
			assert.are.equal(7000, (select(2, ai.NextPlace(0, "land", 1000, 1000, math.huge))))
			ai.armies[0].skip[ai.CellAt(7000, 7000)] = 30000
			assert.are.equal(4000, (ai.NextPlace(0, "land", 1000, 1000, math.huge)))
		end)

		it("are the start boxes of the other sides where there are any, not the map's start positions", function()
			local ai, view = loadSeen(NEVER, {
				teams = { [0] = "SimpleAI", [1] = "", [2] = "", [3] = "" },
				allyTeams = { [2] = 0 },
				startBoxes = {
					[0] = { x = 900, z = 900 },
					[1] = { x = 6000, z = 7000 },
					[3] = { x = 1000, z = 7000 },
					[9] = { x = 2000, z = 1000 }, -- Gaia
				},
			})
			local visited = {}
			for i = 1, 3 do
				local x, _, cell = ai.NextPlace(0, "land", 1000, 1000, math.huge)
				visited[i], view.lookedAt[cell or 0] = x, 20000
			end
			assert.are.same({ 1000, 6000, 3000 }, visited) -- then the nearest metal spot
		end)

		it("are only start positions on the map", function()
			for _, position in ipairs({ { 9000, 0, 1000 }, { 3500, 0, -10 }, { -10, 0, 1000 }, { 3500, 0, 8200 } }) do
				local ai = loadSeen(NEVER, { mapStartPositions = { position } })
				assert.are.equal(3000, (ai.NextPlace(0, "land", 1000, 1000, math.huge)))
			end
		end)

		it("are then the metal spots looked at longest ago, the nearest one in a tie", function()
			local ai, view = loadSeen(19000)
			for x, frame in pairs({ [3000] = 11001, [4000] = 10000, [6000] = 10000 }) do
				view.lookedAt[ai.CellAt(x, 1000)] = frame
			end
			assert.are.equal(4000, (ai.NextPlace(0, "land", 1000, 1000, math.huge)))
			assert.are.equal(6000, (ai.NextPlace(0, "land", 6500, 1000, math.huge)))
			assert.is_nil(ai.NextPlace(0, "land", 1000, 1000, 2999))
			assert.are.equal(4000, (ai.NextPlace(0, "land", 1000, 1000, 3000.1)))
			view.lookedAt[ai.CellAt(6000, 1000)] = 9999
			assert.are.equal(6000, (ai.NextPlace(0, "land", 1000, 1000, math.huge)))
			assert.are.equal(4000, (ai.NextPlace(0, "land", 1000, 1000, 4999)))
		end)

		it("are for a scout the cell looked at longest ago when all of these were seen lately", function()
			for _, metalSpots in ipairs({ SPOTS, {}, false }) do -- some maps have no spots, or an empty list
				local ai, view = loadSeen(15000, { metalSpots = metalSpots })
				local cell = ai.CellAt(700, 7700)
				view.lookedAt[cell] = 14999
				local x, z = ai.CellCentre(cell)
				assert.are.same({ x, z, cell }, { ai.NextPlace(0, "land", 1000, 1000, math.huge, true) })
				-- An army goes there only on a map without spots, and not within a limit.
				local isForAll = metalSpots ~= SPOTS
				assert.are.equal(isForAll and x or nil, (ai.NextPlace(0, "land", 1000, 1000, math.huge)))
				assert.is_nil(ai.NextPlace(0, "land", 1000, 1000, 20000))
			end
		end)

		it("are on ground for the group", function()
			local ai, view = loadSeen(20000, { groundHeight = halfWater })
			for _, x in ipairs({ 4000, 6000, 7000 }) do
				view.lookedAt[ai.CellAt(x, 1000)] = NEVER
			end
			assert.are.equal(4000, (ai.NextPlace(0, "land", 1000, 1000, math.huge)))
			assert.are.equal(7000, (ai.NextPlace(0, "water", 1000, 1000, math.huge)))
		end)
	end)
end)
