-- luarules/simpleai/defs.lua: what a unit type is to SimpleAI, how strong it is and what it is worth as a target. Types that
-- cannot move have a spec of their own, fixed_types_spec.lua.

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local WEAPONS, weapon, unitDef = SimpleAISupport.WEAPONS, SimpleAISupport.weapon, SimpleAISupport.unitDef
local GUN, AA_GUN = WEAPONS.GUN, WEAPONS.AA_GUN
local CRAWLING_BOMB = { weapon({ range = 42, type = "Melee", customParams = { bogus = "1" } }) }

---@param unitDefs table<integer, table>
---@param isDry boolean? no water on the map
local function load(unitDefs, isDry)
	local lowest = isDry and 10 or -100
	local function GetGroundExtremes()
		return lowest, 100, lowest, 100
	end
	local setup = { teams = { [0] = "SimpleAI" }, unitDefs = unitDefs }
	setup.spring = { GetGroundExtremes = GetGroundExtremes }
	return (assert(SimpleAISupport.load(setup).ai))
end

describe("SimpleAI's unit types", function()
	---@return SimpleAIContext ai with this type as number 1
	local function loadType(fields, otherTypes)
		return load({ unitDef("unit", fields), unpack(otherTypes or {}) })
	end

	it("have a threat only for what fights on the ground, commanders as many as their cost says", function()
		local DRONES = weapon({ range = 1300, damage = 0, customParams = { carried_unit = "drone" } })
		local CARRIER = { DRONES, WEAPONS.INTERCEPTOR[1] }
		for name, case in pairs({
			["tank"] = { 200, { speed = 60, metalCost = 200, weapons = GUN, maxWeaponRange = 101 } },
			["unarmed bot"] = { 0, { speed = 60, metalCost = 200 } },
			["anti-air tank"] = { 0, { speed = 60, weapons = AA_GUN } },
			["mobile anti-nuke"] = { 0, { speed = 60, metalCost = 1150, weapons = WEAPONS.INTERCEPTOR } },
			["carrier that shoots missiles down"] = { 0, { speed = 60, weapons = CARRIER } },
			["spy"] = { 0, { speed = 60, weapons = GUN, maxWeaponRange = 100 } },
			["commander"] = { 600, { speed = 40, metalCost = 2700, customParams = { iscommander = true } } },
			["evolved commander"] = { 3900, { speed = 40, metalCost = 6000, customParams = { iscommander = true } } },
			["long-range cannon"] = { 0, { isBuilding = true, metalCost = 4500, weapons = GUN, maxWeaponRange = 3001 } },
			["long-range walker"] = { 900, { speed = 40, metalCost = 900, weapons = GUN, maxWeaponRange = 3001 } },
			["anti-air turret"] = { 0, { isBuilding = true, weapons = AA_GUN } },
			["shield"] = { 0, { isBuilding = true, weapons = { weapon({ range = 700, type = "Shield" }) } } },
			["dummy"] = { 0, { speed = 60, weapons = { weapon({ range = 700, customParams = { bogus = "1" } }) } } },
			["missile silo"] = { 0, { isBuilding = true, weapons = { weapon({ range = 2000, manualFire = true }) } } },
			["bomber against radars"] = { 0, { speed = 60, canFly = true, weapons = { weapon({ damage = 1 }) } } },
		}) do
			assert.is_near(case[1], loadType(case[2]).threat[1], 0.001, name)
		end
	end)

	it("move in one of five ways, or not at all", function()
		for kind, fields in pairs({
			land = { speed = 60, moveDef = { depth = 22 } },
			amphibious = { speed = 60, moveDef = { depth = 5000 }, maxWaterDepth = 5000 },
			hover = { speed = 60, modCategories = { hover = true, notsub = true } },
			ship = { speed = 60, minWaterDepth = 10 },
			air = { speed = 60, canFly = true },
			none = { isBuilding = true },
		}) do
			assert.are.equal(kind, loadType(fields).moveKindOf[1] or "none")
		end
	end)

	it("convert as much energy as their type says", function()
		local converter = { energyconv_capacity = "70", energyconv_efficiency = "0.01" }
		local ai = loadType({ isBuilding = true, customParams = converter }, { unitDef("other", {}) })
		assert.are.same({ 70 }, ai.converterUse)
	end)

	describe("have a threat by the root of damage per second and health", function()
		-- The middle one of three army types of T1 factories has a root of 100 for a cost of 100, so roots are threats.
		local MIDDLE, FACTORY, T2_FACTORY, T2_ARMY = { speed = 60, metalCost = 100, health = 100 }, 3, 4, 5
		local TORPEDO = "TorpedoLauncher"
		MIDDLE.weapons = { weapon({ damage = 100 }) }
		local function threatOf(fields, others)
			local defs = {
				unitDef("unit", fields),
				unitDef("middle", MIDDLE),
				[FACTORY] = unitDef("factory", { isFactory = true, isBuilding = true, buildOptions = { 2 } }),
			}
			for unitDefID, other in pairs(others or {}) do
				defs[unitDefID] = unitDef("other", other)
			end
			return load(defs).threat[1]
		end

		it("on the scale of the middle army type of the T1 factories", function()
			local fields = { speed = 60, metalCost = 100, health = 400, weapons = { weapon({ damage = 50 }) } }
			local root = math.floor(math.sqrt(50 * 400) + 0.5)
			assert.are.equal(root, threatOf(fields))
			local weak, strong = table.merge(MIDDLE, { health = 25 }), table.merge(MIDDLE, { health = 900 })
			local better = table.merge(MIDDLE, { health = 400 }) -- a root of 200
			local factory = { isFactory = true, isBuilding = true, buildOptions = { 2, 5, 6 } }
			assert.are.equal(root, threatOf(fields, { [FACTORY] = factory, [5] = weak, [6] = strong }))
			assert.are.equal(71, threatOf(fields, { [FACTORY] = factory, [5] = better, [6] = strong }))
			-- Those of a T2 factory do not count, however many there are.
			local advanced = table.merge(factory, { customParams = { techlevel = "2" } })
			local others = { [T2_FACTORY] = advanced, [T2_ARMY] = strong, [6] = strong }
			advanced.buildOptions = { 5, 6 }
			assert.are.equal(root, threatOf(fields, others))
		end)

		it("but between 0.4 and 2 times the cost", function()
			local GUNS = { weapon({ damage = 100 }) }
			for _, speed in ipairs({ 0, 60 }) do
				for health, expected in pairs({ [1] = 400, [12100] = 1100, [90000] = 2000 }) do
					local fields = { speed = speed, metalCost = 1000, health = health, weapons = GUNS }
					assert.are.equal(expected, threatOf(fields))
				end
			end
		end)

		for name, case in pairs({
			["counts all its guns, salvos and projectiles by their reload time"] = {
				40,
				{ { damage = 10, salvoSize = 4, projectiles = 2, reload = 4 }, { damage = 40, reload = 2 } },
			},
			["counts a beam once, however long its burst is"] = {
				20,
				{ { type = "BeamLaser", damage = 20, salvoSize = 5 } },
			},
			["counts a beam that comes in pulses as often"] = {
				40,
				{ { type = "BeamLaser", damage = 8, salvoSize = 5, beamburst = true } },
			},
			["leaves out what hits only aircraft"] = { 40, { { damage = 40 }, { damage = 500, air = true } } },
			["leaves out what a player fires"] = { 40, { { damage = 40 }, { damage = 9999, manualFire = true } } },
			["leaves out the second gun for high shots"] = {
				40,
				{ { damage = 40 }, { damage = 40, customParams = { smart_backup = "1" } } },
			},
			["leaves out torpedoes beside a gun"] = { 40, { { damage = 40 }, { damage = 500, type = TORPEDO } } },
			["counts torpedoes without a gun"] = { 40, { { damage = 40, type = TORPEDO } } },
			["leaves out what paralyzes"] = { 40, { { damage = 40 }, { damage = 5000, paralyzer = true } } },
			["leaves out dummies"] = { 40, { { damage = 40 }, { damage = 500, customParams = { bogus = "1" } } } },
		}) do
			it("and " .. name, function()
				local weapons = {}
				for i, fields in ipairs(case[2]) do
					local isAir = fields.air
					weapons[i] = weapon(table.merge(fields, {}), isAir and { vtol = true, lightairscout = true } or nil)
				end
				-- The root is 100 at a damage of 40 per second.
				local expected = math.floor(math.sqrt(case[1] * 250) + 0.5)
				assert.are.equal(expected, threatOf({ speed = 60, metalCost = 100, health = 250, weapons = weapons }))
			end)
		end

		it("or by the cost when the damage cannot be read", function()
			for name, fields in pairs({
				["drones"] = { damage = 0, customParams = { carried_unit = "drone" } },
				["a shell that breaks up"] = { customParams = { cluster_def = "pieces" } },
				["burning ground"] = { customParams = { area_onhit_damage = "60" } },
				["a paralyzer"] = { paralyzer = true, damage = 5000 },
			}) do
				local weapons = { weapon(fields) }
				for cost, expected in pairs({ [85] = 170, [300] = 450, [3000] = 1000 }) do
					local turret = { isBuilding = true, metalCost = cost, health = 1, weapons = weapons }
					assert.is_near(expected, threatOf(turret), 0.001, name)
				end
				assert.are.equal(300, threatOf({ speed = 60, metalCost = 300, health = 1, weapons = weapons }), name)
			end
		end)
	end)

	it("have a range against the ground by their strongest gun", function()
		local AIR, SHORT, LONG = { vtol = true }, { range = 300, damage = 100 }, { range = 900, damage = 20 }
		local TORPEDO = { range = 700, damage = 900, type = "TorpedoLauncher" }
		local DRONES = { range = 1300, damage = 0, customParams = { carried_unit = "drone" } }
		local DUMMY = { range = 900, damage = 9999, customParams = { bogus = "1" } }
		for name, case in pairs({
			["long anti-air missile"] = { 300, { weapon(SHORT), weapon({ range = 900, damage = 500 }, AIR) } },
			["weaker long gun"] = { 300, { weapon(LONG), weapon(SHORT) } },
			["weaker short gun"] = { 900, { weapon(LONG), weapon({ range = 300, damage = 10 }) } },
			["two guns as strong"] = { 400, { weapon(SHORT), weapon({ range = 400 }), weapon({ range = 350 }) } },
			["torpedo beside a gun"] = { 300, { weapon(TORPEDO), weapon(SHORT) } },
			["torpedo alone"] = { 700, { weapon(TORPEDO) } },
			["drones beside a gun"] = { 300, { weapon(DRONES), weapon(SHORT) } },
			["drones alone"] = { 1300, { weapon(DRONES) } },
			["d-gun"] = { 300, { weapon(SHORT), weapon({ range = 250, damage = 9999, manualFire = true }) } },
			["dummy"] = { 300, { weapon(SHORT), weapon(DUMMY) } },
			["anti-air alone"] = { 0, { weapon({ range = 900 }, AIR) } },
		}) do
			local ai = loadType({ speed = 60, weapons = case[2], maxWeaponRange = 1000 })
			assert.are.equal(case[1], ai.groundRange[1], name)
			assert.are.equal(1000, ai.maxWeaponRange[1], name)
			-- Elmos behind the goal of its group.
			local range = case[1] > 0 and case[1] or 1000
			assert.are.equal(math.min(math.max(range - 350, 0), 400), ai.standBack[1], name)
		end
	end)

	it("have no range against the ground by torpedoes from the shore", function()
		for minWaterDepth, range in pairs({ [-10] = 0, [10] = 700 }) do
			local torpedo = weapon({ range = 700, type = "TorpedoLauncher" })
			local ai = loadType({ isBuilding = true, minWaterDepth = minWaterDepth, weapons = { torpedo } })
			assert.are.equal(range, ai.groundRange[1])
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
			return unitDef("option", fields)
		end
		local others = {
			option(20, 74, { weapons = GUN }),
			option(30, 90, { isBuilder = true, canResurrect = true }),
			option(31, 90, { weapons = AA_GUN }),
			option(32, 90, { weapons = CRAWLING_BOMB, maxWeaponRange = 42 }),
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

	it("include a scout for a factory for aircraft whose units are too expensive for one or armed", function()
		local AIR_LAB, OTHER_LAB, LAND_LAB = 1, 2, 3
		local function plane(metalCost, fields)
			return unitDef("plane", table.merge({ canFly = true, speed = 200, metalCost = metalCost }, fields or {}))
		end
		local function lab(buildOptions)
			return unitDef("lab", { isFactory = true, isBuilding = true, buildOptions = buildOptions })
		end
		local function loadLabs(options, otherOptions)
			return load({
				lab({ 4, unpack(options) }), -- 1
				lab({ 4, unpack(otherOptions or {}) }),
				lab({ 13, unpack(options) }),
				plane(110, { isBuilder = true, buildOptions = { AIR_LAB, OTHER_LAB } }), -- 4
				plane(40, { weapons = AA_GUN }),
				plane(30, { weapons = AA_GUN, customParams = { modoption_blocked = true } }),
				plane(30, { weapons = GUN }),
				plane(30, { weapons = { weapon({ damage = 1 }) } }),
				plane(35, { weapons = AA_GUN, speed = 74 }),
				plane(180), -- 10
				plane(170, { transportCapacity = 1 }),
				plane(60),
				unitDef("constructor", { speed = 40, isBuilder = true, buildOptions = { LAND_LAB } }),
				plane(39, { weapons = AA_GUN }),
			})
		end

		local ai = loadLabs({ 5, 6, 7, 8, 9, 11 })
		assert.are.same({ [AIR_LAB] = 5 }, ai.scoutOf) -- a fighter
		assert.are.same({ [5] = true, [12] = true }, ai.isScout)
		assert.are.equal("antiAir", ai.unitClass[5])
		assert.are.equal(14, loadLabs({ 5, 14 }).scoutOf[AIR_LAB])
		assert.are.equal(10, loadLabs({ 5, 10, 14 }).scoutOf[AIR_LAB]) -- it sees more
		assert.are.equal(12, loadLabs({ 5, 10, 14, 12 }).scoutOf[AIR_LAB])
		-- The fighter of one factory does not take the place of a scout of another one.
		assert.are.equal(12, loadLabs({ 5 }, { 5, 12 }).scoutOf[OTHER_LAB])
		assert.is_nil(loadLabs({ 7, 8, 9 }).scoutOf[AIR_LAB])
	end)

	it("have a radar of tech level 2 or not", function()
		local fields = { isBuilding = true, radarDistance = 3500 }
		assert.are.same({ true, nil }, { loadType(fields).isRadar[1], loadType(fields).isAdvancedRadar[1] })
		fields.customParams = { techlevel = "2" }
		assert.are.same({ true, true }, { loadType(fields).isRadar[1], loadType(fields).isAdvancedRadar[1] })
	end)
end)

describe("SimpleAI's types of tech level 2", function()
	local COMMANDER, EVOLVED, LAB, CONSTRUCTOR, T2_LAB, T2_CONSTRUCTOR, GANTRY = 1, 2, 3, 4, 5, 6, 7
	local MEX, T2_MEX, RADAR, T2_RADAR, STORAGE, T2_STORAGE, SILO, T2_SILO, TANK = 8, 9, 10, 11, 12, 13, 14, 15, 16
	local function builder(buildOptions, fields)
		return unitDef("builder", table.merge({ isBuilder = true, buildOptions = buildOptions }, fields))
	end
	local function lab(buildOptions)
		return builder(buildOptions, { isBuilding = true, isFactory = true })
	end
	local function building(fields)
		return unitDef("building", table.merge({ isBuilding = true }, fields))
	end

	---@param extraction number of the best extractor of a CONSTRUCTOR
	local function loadLevels(extraction)
		local COM, BOT = { speed = 40, customParams = { iscommander = true } }, { speed = 40 }
		return load({
			[COMMANDER] = builder({ MEX, LAB, RADAR }, COM),
			[EVOLVED] = builder({ T2_MEX, LAB, T2_RADAR }, COM),
			[LAB] = lab({ CONSTRUCTOR, TANK }),
			[CONSTRUCTOR] = builder({ 17, LAB, T2_LAB, RADAR, STORAGE, SILO }, BOT),
			[T2_LAB] = lab({ T2_CONSTRUCTOR, TANK }),
			[T2_CONSTRUCTOR] = builder({ T2_MEX, RADAR, T2_RADAR, STORAGE, T2_STORAGE, T2_SILO, T2_LAB, GANTRY }, BOT),
			[GANTRY] = lab({ TANK }),
			[MEX] = building({ extractsMetal = 0.001 }),
			[T2_MEX] = building({ extractsMetal = 0.004 }),
			[RADAR] = building({ radarDistance = 2000 }),
			[T2_RADAR] = building({ radarDistance = 3000 }),
			[STORAGE] = building({ energyStorage = 6000 }),
			[T2_STORAGE] = building({ energyStorage = 40000 }),
			[SILO] = building({ metalStorage = 3000 }),
			[T2_SILO] = building({ metalStorage = 10000 }),
			[TANK] = unitDef("tank", { speed = 60, weapons = GUN }),
			[17] = building({ extractsMetal = extraction }),
		})
	end

	it("follow from the extractor of a constructor and from what only such ones build, without a label", function()
		for _, extraction in ipairs({ 0.001, 0.0025 }) do -- some mod options add one of twice the output
			local ai = loadLevels(extraction)
			assert.are.same({ [T2_CONSTRUCTOR] = true }, ai.isAdvancedConstructor)
			assert.are.same({ [LAB] = false, [T2_LAB] = true, [GANTRY] = true }, ai.isAdvancedFactory)
			assert.are.same({ [T2_RADAR] = true }, ai.isAdvancedRadar)
			local options = ai.BuildOptions[T2_CONSTRUCTOR]
			assert.are.same({ { STORAGE }, {} }, { options.energyStorages, options.metalStorages })
			assert.are.same({ SILO }, ai.BuildOptions[CONSTRUCTOR].metalStorages)
			assert.are.same({ 40000, 10000 }, { ai.energyStorageOf[T2_STORAGE], ai.metalStorageOf[T2_SILO] })
		end
		assert.is_true(loadLevels(0.004).isAdvancedConstructor[CONSTRUCTOR])
	end)
end)

describe("SimpleAI's report of a faction", function()
	it("names what it cannot use, and what it misses, of all that the start unit leads to", function()
		local COM = { iscommander = true }
		local ai = load({
			unitDef("com", { speed = 40, isBuilder = true, buildOptions = { 2, 5 }, customParams = COM }),
			unitDef("lab", { isFactory = true, isBuilding = true, buildOptions = { 3, 4 } }),
			unitDef("con", { speed = 40, isBuilder = true, buildOptions = { 2, 5, 6 } }),
			unitDef("tank", { speed = 60, weapons = GUN }),
			unitDef("mex", { isBuilding = true, extractsMetal = 0.001 }),
			unitDef("statue", { isBuilding = true }),
			unitDef("stranger", { speed = 60, weapons = GUN }),
		})
		local line, report = ai.DescribeTypes(1)
		assert.are.same({ 1, 2, 3, 4, 5, 6 }, report.reachable)
		assert.are.same({ "commander", "factories", "isConstructor", "army", "extractors" }, report.kindOf)
		assert.are.same({ 6 }, report.unused)
		assert.are.same({ "advanced constructor", "scout", "generators" }, { unpack(report.missing, 1, 3) })
		assert.are.equal(1, report.counts.army)
		assert.is_not_nil(line:find("^com reaches 6 types: extractors 1, .*without a use 1: statue; missing: advanced"))
	end)
end)

describe("SimpleAI's unit classes", function()
	local TASER, INTERCEPTOR = weapon({ paralyzer = true }), WEAPONS.INTERCEPTOR[1]
	local DRONES = weapon({ range = 1200, damage = 1, customParams = { carried_unit = "drone" } })
	local HARMLESS = weapon({ range = 1280, damage = 1 })
	local DUMMY = weapon({ range = 800, customParams = { bogus = "1" } })
	local HARMLESS_AA = weapon({ range = 800, damage = 1 }, { vtol = true, t4air = true, lightairscout = true })
	local TORPEDO = weapon({ range = 400, type = "TorpedoLauncher" }, { underwater = true, canbeuw = true })
	local LAST_BOMB, SHELL = weapon({ metalCost = 101 }), weapon({ metalCost = 100 }) -- of a unit that costs 100
	local AA, SUB, SCOUTING = { unitgroup = "aa" }, { unitgroup = "sub" }, { notsub = true, groundscout = true }

	for name, case in pairs({
		["armed units are army"] = { {}, "army" },
		["units that resurrect"] = { { weapons = {}, canResurrect = true }, "resurrector" },
		["units that resurrect, whatever else they are"] = {
			{ canResurrect = true, isBuilder = true, modCategories = SCOUTING },
			"resurrector",
		},
		["units without weapons are none"] = { { weapons = {} } },
		["units that only shoot missiles down are none"] = { { weapons = { INTERCEPTOR } } },
		["units that only paralyze are none"] = { { weapons = { TASER } } },
		["units that also paralyze are army"] = { { weapons = { TASER, GUN[1] } }, "army" },
		["units that do no damage, such as Juno bombers, are none"] = { { weapons = { HARMLESS } } },
		["units with a harmless second weapon are army"] = { { weapons = { GUN[1], HARMLESS } }, "army" },
		["carriers of armed drones are army"] = { { weapons = { DRONES } }, "army" },
		["carriers that also shoot missiles down are none"] = { { weapons = { INTERCEPTOR, DRONES } } },
		["armed builders such as spies are none"] = { { isBuilder = true } },
		["scouts are none"] = { { modCategories = SCOUTING } },
		["crawling bombs are none"] = { { weapons = { weapon({ range = 42 }) }, maxWeaponRange = 42 } },
		["anti-air units"] = { { weapons = { AA_GUN[1], HARMLESS_AA } }, "antiAir" },
		["anti-air units by the damage that others take"] = { { weapons = { HARMLESS_AA } }, "antiAir" },
		["anti-air units with a dummy that hits all"] = { { weapons = { AA_GUN[1], DUMMY } }, "antiAir" },
		["units with a gun and an anti-air weapon are army"] = { { weapons = { AA_GUN[1], GUN[1] } }, "army" },
		["units are army whatever their label says"] = { { customParams = AA }, "army" },
		["units with nothing but dummies are none"] = { { weapons = { DUMMY } } },
		["scouts against aircraft are none"] = { { weapons = AA_GUN, modCategories = SCOUTING } },
		["bombers for one flight are none"] = { { canFly = true, weapons = { LAST_BOMB } } },
		["units with expensive shells are army"] = { { weapons = { SHELL } }, "army" },
		["submarines are none on a dry map"] = { { weapons = { TORPEDO } }, isDry = true },
		["submarines are army on a map with water"] = { { weapons = { TORPEDO } }, "army" },
		["units with a gun and torpedoes are army"] = { { weapons = { TORPEDO, GUN[1] } }, "army", isDry = true },
		["units with a gun are army on a dry map"] = { { customParams = SUB }, "army", isDry = true },
	}) do
		it("follow from the unit's fields: " .. name, function()
			local def = unitDef("unit", table.merge({ speed = 60, weapons = GUN }, case[1]))
			def.weapons = case[1].weapons or GUN -- merge puts lists together
			assert.are.equal(case[2], load({ def }, case.isDry).unitClass[1])
		end)
	end

	local LAB, PLANT, SHIPYARD, AIR_PLANT, HOVER_PLANT, GANTRY = 1, 2, 3, 4, 5, 6
	local BOT, SHIP, PLANE, HOVER, ENGINEER, TANK, CHEAP_BOT = 7, 8, 9, 10, 11, 12, 13
	local function factory(buildOptions, fields)
		fields = table.merge({ isBuilding = true, isFactory = true, isBuilder = true, maxWaterDepth = 0 }, fields or {})
		fields.buildOptions = buildOptions
		return unitDef("factory", fields)
	end
	local function builder(metalCost, buildOptions, fields)
		fields = table.merge({ speed = 60, isBuilder = true, metalCost = metalCost }, fields or {})
		fields.buildOptions = buildOptions
		return unitDef("builder", fields)
	end

	it("tell gun turrets, turrets against aircraft and those against ships", function()
		local TORPEDO_GUN = weapon({ range = 500, type = "TorpedoLauncher" }, { nothover = true })
		for name, case in pairs({
			["gun turret"] = { "isTurret", GUN },
			["gun turret with an anti-air missile"] = { "isTurret", { GUN[1], AA_GUN[1] } },
			["gun turret with torpedoes"] = { "isTurret", { GUN[1], TORPEDO_GUN } },
			["torpedo launcher on water"] = { "isTurret", { TORPEDO_GUN }, 10 },
			["torpedo launcher on land"] = { nil, { TORPEDO_GUN }, 0 },
			["torpedo launcher on land and water"] = { nil, { TORPEDO_GUN } },
			["anti-air turret"] = { "SimpleAntiAirTurretDefs", AA_GUN },
			["silo"] = { nil, WEAPONS.SILO },
			["anti-nuke"] = { nil, WEAPONS.INTERCEPTOR },
			["long cannon"] = { nil, WEAPONS.LONG_CANNON },
			["wide shield"] = { nil, { weapon({ range = 700, type = "Shield" }) } },
		}) do
			local ai = load({ unitDef("turret", { isBuilding = true, weapons = case[2], minWaterDepth = case[3] }) })
			for _, kind in ipairs({ "isTurret", "SimpleAntiAirTurretDefs" }) do
				assert.are.equal(kind == case[1], ai[kind][1] ~= nil, name)
			end
		end
	end)

	it("count what builds a factory that builds it as constructors, which give factories their kind", function()
		local ai = load({
			[LAB] = factory({ ENGINEER, BOT, CHEAP_BOT, TANK }),
			[PLANT] = factory({ BOT, TANK }),
			[SHIPYARD] = factory({ SHIP }, { minWaterDepth = 30, maxWaterDepth = 10e6 }),
			[AIR_PLANT] = factory({ PLANE }),
			[HOVER_PLANT] = factory({ HOVER }),
			[GANTRY] = factory({ TANK }),
			[BOT] = builder(110, { LAB, PLANT }),
			[CHEAP_BOT] = builder(90, { LAB, PLANT }),
			[SHIP] = builder(110, { SHIPYARD, LAB }),
			[PLANE] = builder(110, { AIR_PLANT, LAB }, { canFly = true }),
			[HOVER] = builder(110, { HOVER_PLANT, LAB }, { modCategories = { notsub = true, hover = true } }),
			[ENGINEER] = builder(60, { GANTRY }),
			[TANK] = unitDef("tank", { speed = 60, weapons = GUN }),
		})
		assert.is_nil(ai.isConstructor[ENGINEER])
		assert.is_true(ai.isConstructor[BOT])
		assert.are.same({ CHEAP_BOT, BOT }, { ai.constructorOf[LAB], ai.constructorOf[PLANT] })
		assert.are.same({
			[LAB] = "land",
			[PLANT] = "land",
			[SHIPYARD] = "water",
			[AIR_PLANT] = "air",
			[HOVER_PLANT] = "hover",
			[GANTRY] = "none",
		}, ai.factoryKind)
	end)

	-- T1 constructors build a turret that reaches 500, T2 ones one that reaches 900, and nobody one that reaches 1500.
	local function loadArmy(army, turrets)
		local T1_BOT, T2_BOT, TURRET, T2_TURRET, OTHER_TURRET, FIRST = 3, 4, 5, 6, 7, 10
		local function turret(range, customParams)
			local fields = { isBuilding = true, weapons = GUN, maxWeaponRange = range }
			fields.customParams = customParams or {}
			return unitDef("turret", fields)
		end
		local defs = {
			[T1_BOT] = builder(110, { LAB, PLANT, TURRET }),
			[T2_BOT] = builder(400, { PLANT, T2_TURRET }),
			[TURRET] = turret(500),
			[T2_TURRET] = turret(900, { techlevel = "2" }),
			[OTHER_TURRET] = turret(1500),
		}
		local options = { T1_BOT }
		for i, fields in ipairs(army) do
			options[#options + 1] = FIRST + i
			defs[FIRST + i] = unitDef("unit", table.merge({ speed = 60, weapons = GUN, maxWeaponRange = 300 }, fields))
		end
		defs[LAB] = factory(options)
		defs[PLANT] = factory({ T2_BOT, FIRST + 1 }, { customParams = { techlevel = "2" } })
		if turrets == "none" then
			defs[T1_BOT].buildOptions = { LAB, PLANT }
		end
		local ai, sieges, fronts = load(defs), {}, {}
		for i in ipairs(army) do
			sieges[i], fronts[i] = ai.isSiege[FIRST + i] == true, ai.isFront[FIRST + i] == true
		end
		return sieges, fronts
	end

	it("besiege with what outranges every turret of T1 constructors", function()
		local ARMY = {
			{ maxWeaponRange = 501 },
			{ maxWeaponRange = 500 },
			{ maxWeaponRange = 1000, canFly = true },
		}
		assert.are.same({ true, false, false }, (loadArmy(ARMY)))
		assert.are.same({ false, false, false }, (loadArmy(ARMY, "none")))
	end)

	it("go in front when they are of the toughest third for their metal, of those with a short range", function()
		local function tough(health, metalCost, fields)
			return table.merge({ health = health, metalCost = metalCost }, fields or {})
		end
		local COPY = { customParams = { isscavenger = true } }
		local _, fronts = loadArmy({
			tough(4000, 400), -- 10 for each metal, in two factories
			tough(900, 100, { maxWeaponRange = 350 }),
			tough(800, 100),
			tough(700, 100),
			tough(600, 100),
			tough(3000, 600), -- 5
			tough(9000, 100, { maxWeaponRange = 351 }),
			tough(9000, 100, { canFly = true }),
			tough(1000, 100, COPY), -- tough enough, but none of the six
			tough(1000, 100, COPY),
			tough(1000, 100, COPY),
		})
		assert.are.same({ true, true, false, false, false, false, false, false, true, true, true }, fronts)
	end)

	it("count constructors of a faction with one factory, but no decoy and none that only builds itself", function()
		local DECOY, CLONE = 3, 4
		local ai = load({
			[LAB] = factory({ BOT }),
			[PLANT] = factory({ BOT }),
			[BOT] = builder(110, { LAB }),
			[DECOY] = builder(500, { LAB, PLANT }),
			[CLONE] = builder(300, { CLONE }),
		})
		assert.are.same({ [BOT] = true }, ai.isConstructor)
	end)

	it("value units by their energy when that is worth more than their metal", function()
		local defs = {
			unitDef("one", { metalCost = 100, energyCost = 2400 }),
			unitDef("two", { metalCost = 100, energyCost = 600 }),
		}
		assert.are.same({ 200, 100 }, load(defs).buildValue)
	end)
end)
