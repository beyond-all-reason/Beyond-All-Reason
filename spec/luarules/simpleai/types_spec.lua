-- luarules/simpleai/defs.lua: what a unit type is to SimpleAI, how strong it is and what it is worth as a target. Types that
-- cannot move have a spec of their own, fixed_types_spec.lua.

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local WEAPONS, weapon, unitDef = SimpleAISupport.WEAPONS, SimpleAISupport.weapon, SimpleAISupport.unitDef
local GUN = WEAPONS.GUN

---@param unitDefs table[]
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
			return unitDef("option", fields)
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

	it("have a radar of tech level 2 or not", function()
		local fields = { isBuilding = true, radarDistance = 3500 }
		assert.are.same({ true, nil }, { loadType(fields).isRadar[1], loadType(fields).isAdvancedRadar[1] })
		fields.customParams = { techlevel = "2" }
		assert.are.same({ true, true }, { loadType(fields).isRadar[1], loadType(fields).isAdvancedRadar[1] })
	end)
end)

describe("SimpleAI's unit classes", function()
	local TASER, INTERCEPTOR = weapon({ paralyzer = true }), WEAPONS.INTERCEPTOR[1]
	local DRONES = weapon({ range = 1200, damage = 1, customParams = { carried_unit = "drone" } })
	local HARMLESS = weapon({ range = 1280, damage = 1 })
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
		["crawling bombs are none"] = { { customParams = { unitgroup = "explo" } } },
		["anti-air units"] = { { customParams = AA }, "antiAir" },
		["anti-air units that do no damage to others"] = { { weapons = { HARMLESS }, customParams = AA }, "antiAir" },
		["scouts against aircraft are none"] = { { customParams = AA, modCategories = SCOUTING } },
		["submarines are none on a dry map"] = { { customParams = SUB }, isDry = true },
		["submarines are army on a map with water"] = { { customParams = SUB }, "army" },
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

	it("count builders of two or more types of factories as constructors, which give factories their kind", function()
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

	it("value units by their energy when that is worth more than their metal", function()
		local defs = {
			unitDef("one", { metalCost = 100, energyCost = 2400 }),
			unitDef("two", { metalCost = 100, energyCost = 600 }),
		}
		assert.are.same({ 200, 100 }, load(defs).buildValue)
	end)
end)
