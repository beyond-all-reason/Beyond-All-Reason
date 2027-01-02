-- spec/luarules/simpleai/support.lua: its features, free places, orders and builders answer like the engine

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local TANK, PLANE, SOLAR = SimpleAISupport.TANK, SimpleAISupport.PLANE, SimpleAISupport.SOLAR
local WRECK, TREE, VENT = SimpleAISupport.WRECK, SimpleAISupport.TREE, SimpleAISupport.VENT
local LONG = 50 -- a building of 32 by 96 elmos

---@param setup table?
---@return table Spring
---@return SimpleAISpecGame
local function newGame(setup)
	setup = setup or {}
	setup.teams = { [0] = "SimpleAI", [1] = "" }
	setup.unitDefs = table.shallowCopy(SimpleAISupport.BUILDER_DEFS)
	setup.unitDefs[LONG] = SimpleAISupport.unitDef("long", { isBuilding = true, xsize = 4, zsize = 12 })
	local game = SimpleAISupport.load(setup)
	return game.env.Spring, game
end

describe("The features of SimpleAI's spec world", function()
	it("tell what they are, where they are and what is left of them", function()
		local Spring, game = newGame({ features = { [3] = { defID = WRECK, x = 1000, z = 2000, metal = 40 } } })
		assert.are.equal(WRECK, Spring.GetFeatureDefID(3))
		assert.are.equal("tank", game.env.FeatureDefs[WRECK].customParams.fromunit)
		assert.are.same({ 1000, 0, 2000 }, { Spring.GetFeaturePosition(3) })
		assert.are.same({ 40, 120, 0, 0, 1, 100 }, { Spring.GetFeatureResources(3) })
		assert.are.equal(3, game.featureQueries)
		game.features[3] = nil
		assert.are.equal(0, select("#", Spring.GetFeatureResources(3)))
	end)

	it("are listed by their place, in a circle also by their size", function()
		local Spring, game = newGame()
		game.features[7] = { defID = TREE, x = 1100, z = 1000 }
		game.features[2] = { defID = WRECK, x = 1000, z = 1000, radius = 30 }
		assert.are.same({ 2, 7 }, Spring.GetFeaturesInRectangle(1000, 1000, 1100, 1100))
		assert.are.same({}, Spring.GetFeaturesInRectangle(1001, 1000, 1099, 1100))
		assert.are.same({ 2 }, Spring.GetFeaturesInCylinder(1040, 1000, 20))
		assert.are.same({}, Spring.GetFeaturesInCylinder(1060, 1000, 30))
	end)

	it("are named by TestBuildOrder when they are in the way, but one that nobody can reclaim blocks", function()
		local Spring, game = newGame()
		assert.are.same({ 2 }, { Spring.TestBuildOrder(LONG, 1000, 50, 1000, 0) })
		game.features[5] = { defID = WRECK, x = 1000, z = 1050 }
		assert.are.same({ 2, 5 }, { Spring.TestBuildOrder(LONG, 1000, 50, 1000, 0) })
		assert.are.same({ 2 }, { Spring.TestBuildOrder(LONG, 1000, 50, 1000, 1) }) -- turned away from it
		game.features[5].defID = VENT
		assert.are.same({ 0 }, { Spring.TestBuildOrder(LONG, 1000, 50, 1000, 0) })
	end)
end)

describe("The free places of SimpleAI's spec world", function()
	it("tell where a unit can stand, with and without what is in its way", function()
		local Spring, game = newGame({
			isImpassableAt = function(_, x)
				return x > 3000
			end,
		})
		game.features[1] = { defID = WRECK, x = 1000, z = 1000 }
		game.units[1] = { defID = SOLAR, team = 0, x = 2000, z = 1000 }
		for x, expected in pairs({ [500] = true, [1000] = false, [2000] = false, [4000] = false }) do
			assert.are.equal(expected, Spring.TestMoveOrder(TANK, x, 50, 1000), x)
		end
		assert.is_true(Spring.TestMoveOrder(TANK, 1000, 50, 1000, 0, 0, 0, true, false))
		assert.is_true(Spring.TestMoveOrder(TANK, 4000, 50, 1000, 0, 0, 0, false))
		assert.is_false(Spring.TestMoveOrder(PLANE, 500, 50, 1000))
		assert.is_false(Spring.TestMoveOrder(SOLAR, 500, 50, 1000))
		assert.is_false(Spring.TestMoveOrder(TANK, -1, 50, 1000))
	end)

	it("end at the edge of a map of any size, on ground of any shape", function()
		local Spring, game = newGame({
			mapSize = 2048,
			mapSizeZ = 4096,
			groundHeight = function(x, z)
				return x / 10 + z / 100
			end,
		})
		assert.are.same({ 2048, 4096 }, { game.env.Game.mapSizeX, game.env.Game.mapSizeZ })
		assert.are.equal(130, Spring.GetGroundHeight(1000, 3000))
		assert.is_true(Spring.TestMoveOrder(TANK, 1000, 130, 4000))
		assert.is_false(Spring.TestMoveOrder(TANK, 2048, 0, 1000))
		assert.is_false(Spring.TestMoveOrder(TANK, 1000, 0, 4096))
	end)

	it("stop each kind of movement at its depth, and all but aircraft at a cliff", function()
		-- 50 above the sea, then 10, 25 and 60 below it, each 1000 wide
		local heights = { [0] = 50, -10, -25, -60 }
		local Spring = SimpleAISupport.load({
			teams = { [0] = "SimpleAI", [1] = "" },
			unitDefs = SimpleAISupport.SEA_DEFS,
			cliffs = { { 0, 2000, 8192, 2100 } },
			groundHeight = function(x)
				return heights[math.min(math.floor(x / 1000), 3)]
			end,
		}).env.Spring
		for unitDefID, expected in pairs({
			[TANK] = { true, true, false, false },
			[SimpleAISupport.HOVER_CONSTRUCTOR] = { true, true, true, true },
			[SimpleAISupport.SHIP_CONSTRUCTOR] = { false, false, true, true },
		}) do
			local stands = {}
			for i = 1, 4 do
				stands[i] = Spring.TestMoveOrder(unitDefID, i * 1000 - 500, 0, 1000, 0, 0, 0, true, false)
				assert.is_false(Spring.TestMoveOrder(unitDefID, i * 1000 - 500, 0, 2050, 0, 0, 0, true, false))
			end
			assert.are.same(expected, stands, unitDefID)
		end
	end)

	it("are not asked for inside of Look, where the engine knows only what is in sight", function()
		local Spring = newGame()
		assert.has_error(function()
			Spring.CallAsTeam(0, Spring.TestMoveOrder, TANK, 500, 50, 1000)
		end)
	end)

	it("tell the facing of a building in sight only", function()
		local Spring, game = newGame({
			units = {
				[1] = { defID = SOLAR, team = 0, x = 1000, z = 1000, facing = 3 },
				[2] = { defID = SOLAR, team = 1, x = 2000, z = 1000, facing = 2, seenBy = { [0] = "radar" } },
			},
		})
		assert.are.equal(3, Spring.GetUnitBuildFacing(1))
		game.readTeam = 0
		assert.are.equal(3, Spring.GetUnitBuildFacing(1))
		assert.is_nil(Spring.GetUnitBuildFacing(2))
	end)

	it("keep the asked distance to all that is fixed, on the build grid", function()
		local Spring, game = newGame()
		assert.are.same({ 1008, 50, 992 }, { Spring.ClosestBuildPos(0, SOLAR, 1003, 0, 990, 64, 6, 0) })
		game.units[1] = { defID = SOLAR, team = 0, x = 1008, z = 992 }
		local x, _, z = Spring.ClosestBuildPos(0, SOLAR, 1003, 0, 990, 320, 6, 0)
		assert.are.equal(32 + 48, math.max(math.abs(x - 1008), math.abs(z - 992)))
		assert.are.same({ -1, 0, 0 }, { Spring.ClosestBuildPos(0, SOLAR, 1003, 0, 990, 32, 6, 0) })
		game.units[1].defID = TANK
		game.units[1].x = 3000
		assert.are.equal(1008, (Spring.ClosestBuildPos(0, SOLAR, 1003, 0, 990, 32, 6, 0)))
	end)

	it("turn directions into headings and facings", function()
		local Spring = newGame()
		for facing, direction in pairs({ [0] = { 0.1, 1 }, [1] = { 1, 0.1 }, [2] = { 0.1, -1 }, [3] = { -1, 0.1 } }) do
			local heading = Spring.GetHeadingFromVector(direction[1], direction[2])
			assert.are.equal(facing, Spring.GetFacingFromHeading(heading))
		end
		assert.are.equal(16384, Spring.GetHeadingFromVector(1, 0))
		assert.are.equal(2, Spring.GetFacingFromHeading(Spring.GetHeadingFromVector(0, -1)))
	end)

	it("are taken by standing buildings only when the setup asks for it", function()
		for buildingsBlock, expected in pairs({ [false] = { 2, 2, 2 }, [true] = { 0, 2, 2 } }) do
			local Spring = newGame({
				buildingsBlock = buildingsBlock,
				units = { [1] = { defID = SOLAR, team = 1, x = 1000, z = 1000 } },
			})
			for i, place in ipairs({ { 1031, 1000 }, { 1032, 1000 }, { 1000, 1064 } }) do
				assert.are.equal(expected[i], (Spring.TestBuildOrder(LONG, place[1], 50, place[2], 0)))
			end
		end
	end)
end)

describe("The units of SimpleAI's spec world", function()
	local BUILDER = 1
	local CMD ---@type table
	local Spring, game ---@type table, SimpleAISpecGame
	local unit ---@type SimpleAISpecWorldUnit

	before_each(function()
		unit = { defID = SimpleAISupport.CONSTRUCTOR, team = 0, x = 1000, z = 1000 }
		Spring, game = newGame({ units = { [BUILDER] = unit }, windMin = 4, windMax = 10 })
		CMD = game.env.CMD
	end)

	---@return integer[] cmdIDs in the queue
	local function queued()
		local cmdIDs = {}
		for i = 1, Spring.GetUnitCommandCount(BUILDER) do
			cmdIDs[i] = Spring.GetUnitCurrentCommand(BUILDER, i)
		end
		return cmdIDs
	end

	local function order(cmdID, params, options)
		Spring.GiveOrderToUnit(BUILDER, cmdID, params or { 0, 0, 0 }, options or 0)
	end

	it("have the health that they are given", function()
		assert.are.same({ 100, 100 }, { Spring.GetUnitHealth(BUILDER) })
		unit.health, unit.maxHealth = 30, 400
		assert.are.same({ 30, 400 }, { Spring.GetUnitHealth(BUILDER) })
	end)

	it("tell what they work on", function()
		assert.is_nil(Spring.GetUnitWorkerTask(BUILDER))
		unit.isWorking = true
		assert.are.same({ CMD.REPAIR, 1 }, { Spring.GetUnitWorkerTask(BUILDER) })
		unit.task, unit.taskTarget = CMD.RECLAIM, game.env.Game.maxUnits + 7
		assert.are.same({ CMD.RECLAIM, 32007 }, { Spring.GetUnitWorkerTask(BUILDER) })
	end)

	it("queue orders with SHIFT, and only with it", function()
		order(CMD.MOVE, { 1, 2, 3 })
		order(CMD.GUARD, 7, CMD.OPT_SHIFT)
		order(CMD.FIGHT, nil, { "shift" })
		assert.are.same({ CMD.MOVE, CMD.GUARD, CMD.FIGHT }, queued())
		assert.are.same({ CMD.MOVE, 0, 1, 1, 2, 3 }, { Spring.GetUnitCurrentCommand(BUILDER) })
		assert.are.equal(CMD.FIGHT, (Spring.GetUnitCurrentCommand(BUILDER, -1)))
		order(CMD.INSERT, { 1, CMD.REPAIR, 0, 5 }, CMD.OPT_ALT)
		assert.are.same({ CMD.REPAIR, 0, 1, 5 }, { Spring.GetUnitCurrentCommand(BUILDER, 2) })
		unit.commands = 2 -- two are done
		assert.are.same({ CMD.GUARD, CMD.FIGHT }, queued())
		order(CMD.MOVE)
		assert.are.same({ CMD.MOVE }, queued())
		order(CMD.STOP)
		assert.are.same({}, queued())
		assert.are.equal(6, #game.orders)
	end)

	it("wait in front of their orders until the next wait", function()
		order(CMD.MOVE)
		order(CMD.WAIT)
		assert.are.same({ CMD.WAIT, CMD.MOVE }, queued())
		order(CMD.WAIT)
		assert.are.same({ CMD.MOVE }, queued())
	end)

	it("are not kept busy by states", function()
		for _, cmdID in ipairs({ CMD.FIRE_STATE, CMD.MOVE_STATE, CMD.REPEAT, game.env.GameCMD.WANT_CLOAK }) do
			order(cmdID, 1)
		end
		assert.are.same({}, queued())
		assert.are.equal(4, #game.orders)
	end)

	it("reclaim a feature in 100 frames, then the next one in the area of the order", function()
		game.features[3] = { defID = WRECK, x = 1100, z = 1000 }
		game.features[5] = { defID = WRECK, x = 1000, z = 1100, metal = 60 }
		game.features[6] = { defID = VENT, x = 1000, z = 1000 }
		order(CMD.RECLAIM, { 1000, 50, 1000, 200 })
		game.work(BUILDER, 25)
		assert.are.equal(90, (Spring.GetFeatureResources(3)))
		assert.are.same({ CMD.RECLAIM, 32003 }, { Spring.GetUnitWorkerTask(BUILDER) })
		game.work(BUILDER, 75)
		assert.is_nil(game.features[3])
		assert.are.same({ CMD.RECLAIM }, queued())
		game.work(BUILDER, 50)
		assert.is_nil(game.features[5])
		assert.is_nil(Spring.GetUnitWorkerTask(BUILDER))
		assert.are.same({}, queued())
	end)

	it("repair a unit by one percent of its health per frame", function()
		game.units[2] = { defID = TANK, team = 0, x = 1050, z = 1000, health = 100, maxHealth = 400 }
		order(CMD.REPAIR, 2)
		order(CMD.MOVE, nil, CMD.OPT_SHIFT)
		game.work(BUILDER, 50)
		assert.are.equal(300, (Spring.GetUnitHealth(2)))
		game.work(BUILDER, 50)
		assert.are.equal(400, (Spring.GetUnitHealth(2)))
		assert.are.same({ CMD.MOVE }, queued())
	end)

	-- An area order at 1000, 1000 with unfinished buildings of the own team, 2, and of an ally, 3, and a damaged tank of
	-- that ally, 4, in order of their distance.
	for name, case in pairs({
		["builds, then repairs for allies too"] = { targets = { 2, 3, 4 } },
		["builds nothing for an ally unless it roams"] = { moveState = 1, targets = { 2, 4 } },
		["builds nothing with META"] = { options = 4, targets = { 4 } },
		["goes on for ever with ALT"] = { options = 128, targets = { 2, 3, 4 }, isLasting = true },
	}) do
		it("in an area to repair: " .. name, function()
			game = SimpleAISupport.load({
				teams = { [0] = "SimpleAI", [1] = "", [2] = "" },
				allyTeams = { [0] = 0, [1] = 1, [2] = 0 },
				unitDefs = SimpleAISupport.BUILDER_DEFS,
				units = {
					[BUILDER] = unit,
					[2] = { defID = SOLAR, team = 0, x = 1050, z = 1000, isBeingBuilt = true },
					[3] = { defID = SOLAR, team = 2, x = 1100, z = 1000, isBeingBuilt = true, progress = 0.2 },
					[4] = { defID = TANK, team = 2, x = 1150, z = 1000, health = 50 },
					[5] = { defID = TANK, team = 1, x = 1020, z = 1000, health = 50, seenBy = { [0] = "los" } },
					[6] = { defID = TANK, team = 2, x = 1300, z = 1000, health = 50 },
				},
			})
			Spring = game.env.Spring
			order(CMD.MOVE_STATE, case.moveState or 2)
			order(CMD.REPAIR, { 1000, 50, 1000, 200 }, case.options)
			local targets = {}
			for _ = 1, 4 do
				game.work(BUILDER, 10)
				targets[#targets + 1] = unit.taskTarget
				game.work(BUILDER, 100)
			end
			assert.are.same(case.targets, targets)
			assert.are.equal(targets[1] ~= 2, Spring.GetUnitIsBeingBuilt(2))
			assert.are.equal(100, (Spring.GetUnitHealth(4)))
			assert.are.same(case.isLasting and { CMD.REPAIR } or {}, queued())
		end)
	end

	it("repair one unit also while the order names a place, and finish what is under construction", function()
		game.units[2] = { defID = SOLAR, team = 0, x = 1050, z = 1000, isBeingBuilt = true, progress = 0.9 }
		order(CMD.REPAIR, { 2, 1000, 50, 1000, 200 })
		game.work(BUILDER, 20)
		assert.are.same({ false, 1 }, { Spring.GetUnitIsBeingBuilt(2) })
		assert.are.same({}, queued())
	end)

	it("have the speed limit and the cloak of their last order, a team without its AI no limit", function()
		local WANT_CLOAK, WANTED_SPEED = game.env.GameCMD.WANT_CLOAK, game.env.GameCMD.WANTED_SPEED
		assert.are.equal(0, Spring.GetUnitRulesParam(BUILDER, "wantcloak"))
		order(CMD.MOVE)
		order(WANT_CLOAK, 1)
		order(WANTED_SPEED, 45)
		assert.are.same({ 1, 45 }, { Spring.GetUnitRulesParam(BUILDER, "wantcloak"), unit.speedLimit })
		assert.are.same({ CMD.MOVE }, queued())
		order(WANTED_SPEED, 0)
		assert.is_nil(unit.speedLimit)
		game.units[2] = { defID = TANK, team = 1, x = 1000, z = 1000 }
		game.units[3] = { defID = PLANE, team = 0, x = 1000, z = 1000 }
		for unitID = 2, 3 do
			Spring.GiveOrderToUnit(unitID, WANTED_SPEED, 45, 0)
			assert.is_nil(game.units[unitID].speedLimit)
		end
	end)

	it("are listed by allegiance as their side sees them", function()
		game.units[2] = { defID = TANK, team = 1, x = 1000, z = 1000, seenBy = { [0] = "los" } }
		local ai = assert(game.ai)
		local function listed(allegiance)
			return ai.Look(0, Spring.GetUnitsInCylinder, 1000, 1000, 100, allegiance)
		end
		assert.are.same({ { 1 }, { 2 }, { 1, 2 } }, { listed(-3), listed(-4), listed() })
	end)

	it("have wind for their generators", function()
		assert.are.equal(7, (select(4, Spring.GetWind())))
		game.wind = 5
		assert.are.equal(5, (select(4, Spring.GetWind())))
		assert.are.same({ 4, 10 }, { game.env.Game.windMin, game.env.Game.windMax })
	end)

	it("move by themselves when the spec says how, also away from their goal at first", function()
		local unit = { defID = TANK, team = 0, x = 1000, z = 1000 }
		game.units[40] = unit
		game.moves[40] = SimpleAISupport.along({ { x = 1000, z = 2000 }, { x = 3000, z = 2000 } }, 300)
		local function runTo(last, x, z)
			game.run(game.frame + 1, last)
			assert.is_near(x, unit.x, 0.01)
			assert.is_near(z, unit.z, 0.01)
		end
		game.run(0, 0)
		unit.x, unit.z = 1000, 1000
		runTo(50, 1000, 1500)
		runTo(200, 2000, 2000)
		runTo(400, 3000, 2000)

		game.moves[40] = SimpleAISupport.wiggle(3000, 2000, 100, 60)
		local least, most = unit.x, unit.x
		for frame = 401, 600 do
			game.run(frame, frame)
			least, most = math.min(least, unit.x), math.max(most, unit.x)
		end
		assert.is_near(2900, least, 0.01)
		assert.is_near(3100, most, 0.01)
		assert.are.equal(2000, unit.z)
		game.moves[40] = nil
		local x = unit.x
		game.run(601, 610)
		assert.are.equal(x, unit.x)
		game.units[40] = nil
	end)

	it("spend what the spec says, with the converters of their team", function()
		assert.are.equal(0, (select(5, Spring.GetTeamResources(0, "energy"))))
		assert.are.equal(0, Spring.GetTeamRulesParam(0, "mmUse"))
		game.resources[0].energy.expense, game.rulesParams[0].mmUse = 90, 70
		assert.are.equal(90, (select(5, Spring.GetTeamResources(0, "energy"))))
		assert.are.equal(70, Spring.GetTeamRulesParam(0, "mmUse"))
		assert.are.equal(0, Spring.GetTeamRulesParam(1, "mmUse"))
	end)

	it("go to sea with SEA_DEFS, on the map of seaSetup", function()
		local setup = SimpleAISupport.seaSetup({ windMax = 10 })
		local sea = SimpleAISupport.load(setup)
		local ai, map = assert(sea.ai), sea.env.Spring
		local kinds = {}
		for _, name in ipairs({ "CONSTRUCTOR", "HOVER_CONSTRUCTOR", "SHIP_CONSTRUCTOR", "PLANE", "SHIPYARD" }) do
			kinds[#kinds + 1] = ai.moveKindOf[SimpleAISupport[name]] or "none"
		end
		assert.are.same({ "land", "hover", "ship", "air", "none" }, kinds)
		assert.is_true(ai.isAdvancedFactory[SimpleAISupport.ADVANCED_SHIPYARD])
		local advanced = SimpleAISupport.ADVANCED_SHIP_CONSTRUCTOR
		assert.are.equal(advanced, ai.constructorOf[SimpleAISupport.ADVANCED_SHIPYARD])
		for _, name in ipairs({ "HOVER_CONSTRUCTOR", "SHIP_CONSTRUCTOR" }) do
			local factories = ai.BuildOptions[SimpleAISupport[name]].factories
			assert.is_true(table.contains(factories, SimpleAISupport.ADVANCED_SHIPYARD), name)
		end
		assert.are.equal(10, sea.env.Game.windMax)
		-- The land constructor reaches three of the spots, the ship of the second level the other four.
		local byLand, byShip = 0, 0
		for _, spot in ipairs(setup.metalSpots) do
			local land = map.TestMoveOrder(SimpleAISupport.CONSTRUCTOR, spot.x, 0, spot.z, 0, 0, 0, true, false)
			local ship = map.TestMoveOrder(advanced, spot.x, 0, spot.z, 0, 0, 0, true, false)
			byLand, byShip = byLand + (land and 1 or 0), byShip + (ship and 1 or 0)
		end
		assert.are.same({ 3, 4 }, { byLand, byShip })
	end)

	it("reach the second level with ADVANCED_DEFS", function()
		local ai = assert(SimpleAISupport.load({
			teams = { [0] = "SimpleAI", [1] = "" },
			unitDefs = SimpleAISupport.ADVANCED_DEFS,
		}).ai)
		local options = ai.BuildOptions[SimpleAISupport.CONSTRUCTOR]
		assert.are.same({ SimpleAISupport.METAL_STORAGE }, options.metalStorages)
		assert.is_true(table.contains(options.factories, SimpleAISupport.ADVANCED_FACTORY))
		assert.is_true(ai.isAdvancedFactory[SimpleAISupport.ADVANCED_FACTORY])
		assert.is_true(ai.isAdvancedConstructor[SimpleAISupport.ADVANCED_CONSTRUCTOR])
		assert.is_nil(ai.isAdvancedConstructor[SimpleAISupport.CONSTRUCTOR])
		assert.are.same({ SimpleAISupport.RESURRECTOR }, ai.BuildOptions[SimpleAISupport.FACTORY].resurrectors)
		assert.are.equal(SimpleAISupport.ADVANCED_CONSTRUCTOR, ai.constructorOf[SimpleAISupport.ADVANCED_FACTORY])
	end)

	-- What defs.lua makes of them: stays behind an army, elmos behind its goal.
	it("have an army with support in SQUAD_DEFS", function()
		local ai = assert(SimpleAISupport.load({
			teams = { [0] = "SimpleAI", [1] = "" },
			unitDefs = SimpleAISupport.SQUAD_DEFS,
		}).ai)
		for name, expected in pairs({
			AA_TANK = { true, 0 },
			RADAR_CAR = { true, 0 },
			JAMMER_CAR = { true, 0 },
			TANK = { nil, 0 },
			MEDIC = { nil, 0 },
			PLANE = { nil, 0 },
			AA_TURRET = { nil, 0 },
			RADAR = { nil, 0 },
			ROCKET_TANK = { nil, 150 },
			ARTILLERY = { nil, 400 },
		}) do
			local unitDefID = SimpleAISupport[name]
			assert.are.same(expected, { ai.staysBehind[unitDefID], ai.standBack[unitDefID] }, name)
			assert.are.equal(name == "RADAR_CAR" or nil, ai.isMobileRadar[unitDefID], name)
		end
		assert.are.equal(60, ai.speedOf[TANK])
		assert.are.same({ SimpleAISupport.AA_TANK }, ai.BuildOptions[SimpleAISupport.FACTORY].antiAirUnits)
		assert.are.same({ SimpleAISupport.RADAR_CAR }, ai.BuildOptions[SimpleAISupport.ADVANCED_FACTORY].mobileRadars)
	end)

	it("have weapons of their own range and targets", function()
		local function weaponOf(def)
			return game.env.WeaponDefs[def.weapons[1].weaponDef], def.weapons[1].onlyTargets
		end
		local rocket, targets = weaponOf(SimpleAISupport.SQUAD_DEFS[SimpleAISupport.ROCKET_TANK])
		assert.are.same({ 500, { all = true } }, { rocket.range, targets })
		assert.are.same({ vtol = true }, select(2, weaponOf(SimpleAISupport.SQUAD_DEFS[SimpleAISupport.AA_TANK])))
		local list = { SimpleAISupport.weapon({ type = "TorpedoLauncher", damage = 40 }, { ship = true }) }
		local torpedo, ships = weaponOf(SimpleAISupport.unitDef("launcher", { weapons = list }))
		assert.are.same({ "TorpedoLauncher", 40, 300 }, { torpedo.type, torpedo.damages[0], torpedo.range })
		assert.are.same({ ship = true }, ships)
	end)

	-- So that a strength from damage and health leaves the numbers of the specs as they are.
	it("have a health that goes with their threat by cost", function()
		local ai = assert(game.ai)
		local compared = 0
		for unitDefID, def in ipairs(SimpleAISupport.BUILDER_DEFS) do
			local value = ai.threat[unitDefID]
			if value > 0 and not def.customParams.iscommander then
				local weaponDef = game.env.WeaponDefs[def.weapons[1].weaponDef]
				local power = math.sqrt(weaponDef.damages[0] / weaponDef.reload * def.health)
				assert.is_near(value * math.sqrt(2.5), power, 0.001, def.name)
				compared = compared + 1
			end
		end
		assert.is_true(compared > 5)
	end)
end)

describe("The allies of SimpleAI's spec world", function()
	local TEAM, ENEMY, ALLY, HUMAN = 0, 1, 2, 3
	local CONSTRUCTOR_ID, FACTORY_ID = 1, 2
	local Spring, game ---@type table, SimpleAISpecGame

	-- A constructor of the first team, and a factory of a human that is not finished.
	local function load(modOptions)
		game = SimpleAISupport.load({
			teams = { [TEAM] = "SimpleAI", [ENEMY] = "", [ALLY] = "SimpleAI", [HUMAN] = "" },
			allyTeams = { [TEAM] = 0, [ENEMY] = 1, [ALLY] = 0, [HUMAN] = 0 },
			teamDials = { [ALLY] = { slip = 0.5 } },
			modOptions = modOptions,
			unitDefs = SimpleAISupport.ADVANCED_DEFS,
			units = {
				[CONSTRUCTOR_ID] = { defID = SimpleAISupport.CONSTRUCTOR, team = TEAM, x = 1000, z = 1000 },
				[FACTORY_ID] = {
					defID = SimpleAISupport.ADVANCED_FACTORY,
					team = HUMAN,
					x = 2000,
					z = 1000,
					isBeingBuilt = true,
					progress = 0.4,
				},
			},
		})
		game.gadget:Initialize()
		game.run(0, 0) -- it counts the units
		Spring = game.env.Spring
	end

	before_each(function()
		load()
	end)

	it("send each other metal, as far as they have it", function()
		game.resources[TEAM].metal.stock = 40
		Spring.ShareTeamResource(TEAM, ALLY, "metal", 25)
		Spring.ShareTeamResource(TEAM, ALLY, "metal", 25)
		local giver, taker = game.resources[TEAM].metal, game.resources[ALLY].metal
		assert.are.same({ 0, 40, 540, 40, 0 }, { giver.stock, giver.sent, taker.stock, taker.received, taker.wasted })
		assert.are.same({ from = TEAM, to = ALLY, resource = "metal", amount = 25, frame = 0 }, game.transfers[1])
		assert.are.equal(15, assert(game.transfers[2]).amount)
		assert.are.same({ 0, 0, 0, 0, 40 }, { Spring.GetTeamResourceStats(TEAM, "metal") })
		assert.are.equal(40, (select(4, Spring.GetTeamResourceStats(ALLY, "metal"))))
	end)

	it("lose what the other one has no storage for", function()
		game.resources[HUMAN].energy.stock = 900
		Spring.ShareTeamResource(TEAM, HUMAN, "energy", 250)
		local taker = game.resources[HUMAN].energy
		assert.are.same({ 1000, 250, 150 }, { taker.stock, taker.received, taker.wasted })
	end)

	it("give nothing to an enemy, to themselves or to the dead", function()
		game.deadTeams[ALLY] = true
		for _, receiver in ipairs({ TEAM, ENEMY, ALLY }) do
			assert.has_error(function()
				Spring.ShareTeamResource(TEAM, receiver, "metal", 1)
			end)
		end
		assert.are.same({}, game.transfers)
	end)

	it("pay with what they have only", function()
		assert.is_false(Spring.UseTeamResource(TEAM, "metal", 501))
		assert.is_true(Spring.UseTeamResource(TEAM, "metal", 100))
		assert.are.same({ 400, 100 }, { game.resources[TEAM].metal.stock, game.resources[TEAM].metal.spent })
	end)

	it("give each other units, which SimpleAI then counts and stops", function()
		local ai = assert(game.ai)
		assert.are.same({ 1, 0 }, { ai.teams[TEAM].constructors, ai.teams[ALLY].constructors })
		assert.is_true(Spring.TransferUnit(CONSTRUCTOR_ID, ALLY))
		assert.are.equal(ALLY, Spring.GetUnitTeam(CONSTRUCTOR_ID))
		assert.are.same({ 0, 1 }, { ai.teams[TEAM].constructors, ai.teams[ALLY].constructors })
		assert.are.same({ { from = TEAM, to = ALLY, unitID = CONSTRUCTOR_ID, frame = 0 } }, game.transfers)
		assert.are.equal(0, Spring.GetUnitCommandCount(CONSTRUCTOR_ID))
		assert.is_true(Spring.TransferUnit(CONSTRUCTOR_ID, HUMAN))
		assert.are.equal(0, ai.teams[ALLY].constructors)
		assert.has_error(function()
			Spring.TransferUnit(CONSTRUCTOR_ID, ENEMY)
		end)
	end)

	it("keep a unit when the game refuses that", function()
		game.refusesTransfer = function(unitID, from, to)
			return unitID == CONSTRUCTOR_ID and from == TEAM and to == HUMAN
		end
		assert.is_false(Spring.TransferUnit(CONSTRUCTOR_ID, HUMAN))
		assert.are.equal(TEAM, Spring.GetUnitTeam(CONSTRUCTOR_ID))
		assert.is_true(Spring.TransferUnit(CONSTRUCTOR_ID, ALLY))
		load()
		assert.is_nil(Spring.GetTeamRulesParam(HUMAN, "numActivePlayers"))
		game.awayTeams[HUMAN] = true
		assert.are.equal(0, Spring.GetTeamRulesParam(HUMAN, "numActivePlayers"))
		assert.is_false(Spring.TransferUnit(CONSTRUCTOR_ID, HUMAN))
		load({ disable_unit_sharing = true })
		assert.is_false(Spring.TransferUnit(CONSTRUCTOR_ID, ALLY))
		assert.are.same({}, game.transfers)
	end)

	it("cannot build with a builder that they got under the easy tax", function()
		load({ easytax = true })
		assert.is_true(Spring.TransferUnit(CONSTRUCTOR_ID, ALLY))
		assert.are.equal(900, game.units[CONSTRUCTOR_ID].cannotBuildUntil)
		assert.is_false(Spring.TransferUnit(FACTORY_ID, ALLY)) -- not finished
	end)

	it("have the options of the game for sharing, without a tax by default", function()
		local options = Spring.GetModOptions()
		local values = { options.tax_resource_sharing_amount, options.easytax, options.disable_unit_sharing }
		assert.are.same({ 0, false, false }, values)
		load({ tax_resource_sharing_amount = 0.3 })
		assert.are.equal(0.3, Spring.GetModOptions().tax_resource_sharing_amount)
	end)

	it("show how far the buildings of a human are", function()
		assert.are.same({ FACTORY_ID }, Spring.GetTeamUnits(HUMAN))
		assert.are.same({ true, 0.4 }, { Spring.GetUnitIsBeingBuilt(FACTORY_ID) })
		game.units[FACTORY_ID].progress = 0.6
		assert.are.equal(0.6, (select(2, Spring.GetUnitIsBeingBuilt(FACTORY_ID))))
		game.finish(FACTORY_ID)
		assert.are.same({ false, 1 }, { Spring.GetUnitIsBeingBuilt(FACTORY_ID) })
	end)

	-- For what the army of an ally holds: read outside of Look, where only units of teams that SimpleAI plays and their
	-- allies may be read without being in sight.
	it("show the army of a human, as far as it is not hidden from their side", function()
		game.units[20] = { defID = TANK, team = HUMAN, x = 3000, z = 1500 }
		game.units[21] = { defID = TANK, team = ENEMY, x = 3100, z = 1500 }
		assert.are.same({ FACTORY_ID, 20 }, Spring.GetTeamUnits(HUMAN))
		assert.are.equal(TANK, Spring.GetUnitDefID(20))
		assert.are.equal(3000, (Spring.GetUnitPosition(20)))
		assert.has_error(function()
			Spring.GetUnitPosition(21)
		end)
	end)

	it("have dials of their own and come in the order of the setup", function()
		local ai = assert(game.ai)
		assert.are.same({ 0.1, 0.5 }, { ai.levelOf[TEAM].slip, ai.levelOf[ALLY].slip })
		local teams = { [0] = "SimpleAI", [1] = "SimpleAI", [2] = "SimpleAI" }
		local listed = SimpleAISupport.load({ teams = teams, teamOrder = { 2, 0, 1 } })
		assert.are.same({ 2, 0, 1 }, assert(listed.ai).SimpleAITeamIDs)
	end)
end)
