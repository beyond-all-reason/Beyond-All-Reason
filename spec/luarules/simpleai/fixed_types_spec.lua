-- What luarules/simpleai/defs.lua tells of the types that cannot move: their size, the gap around them, which ones stand in
-- blocks, and which ones are energy storages

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

-- Those of the game: damage and radius.
local BLASTS = {
	noweapon = { 0, 4 },
	windboom = { 89, 90 },
	largebuildingexplosiongeneric = { 670, 170 },
	["largebuildingexplosiongeneric-uw"] = { 670, 170 },
	metalmaker = { 660, 105 },
	energystorage = { 980, 210 },
	advenergystorage = { 2650, 240 },
	fusionexplosion = { 2650, 240 },
	customfusionexplo = { 10600, 640 },
	smallbuildingexplosiongeneric = { 89, 90 },
	mediumbuildingexplosiongeneric = { 220, 130 },
	tidal = { 167, 90 },
	nanoboom = { 11, 64 },
	advmetalmaker = { 1220, 160 },
}

local weaponDefNames = {}
for name, blast in pairs(BLASTS) do
	weaponDefNames[name] = { damages = { [0] = blast[1], [1] = 1e6 }, damageAreaOfEffect = blast[2], customParams = {} }
end

---@param types table[] fields of the unit defs, which get the numbers 1, 2 and so on
---@param isDry boolean? the map has no water
---@return SimpleAIContext
local function load(types, isDry)
	local setup = { teams = { [0] = "SimpleAI" }, unitDefs = {}, weaponDefNames = weaponDefNames }
	for i, fields in ipairs(types) do
		setup.unitDefs[i] = SimpleAISupport.unitDef("unit", fields)
	end
	setup.spring = {
		GetGroundExtremes = function()
			return isDry and 0 or -300, 100, isDry and 0 or -300, 100
		end,
	}
	return (assert(SimpleAISupport.load(setup).ai))
end

describe("SimpleAI's gap around a fixed type", function()
	local function gapOf(blast, xsize, zsize)
		return load({ { deathExplosion = blast, xsize = xsize, zsize = zsize } }).gapOf[1]
	end

	it("is where its death blast does no harm any more, nil for the least", function()
		for name, case in pairs({
			["wind generator"] = { nil, "windboom", 6, 6 },
			["converter"] = { 64, "metalmaker", 6, 6 },
			["T1 factory"] = { 96, "largebuildingexplosiongeneric", 12, 12 },
			["T1 factory for aircraft"] = { 96, "largebuildingexplosiongeneric", 18, 12 }, -- from its long side
			["T2 factory"] = { 64, "largebuildingexplosiongeneric", 18, 18 },
			["shipyard for T2"] = { nil, "largebuildingexplosiongeneric", 24, 24 },
			["energy storage"] = { 160, "energystorage", 6, 6 },
			["larger energy storage"] = { 160, "energystorage", 8, 8 },
			["energy storage under water"] = { 112, "largebuildingexplosiongeneric-uw", 8, 8 },
			["fusion"] = { 192, "fusionexplosion", 12, 10 },
			["advanced fusion"] = { 192, "customfusionexplo", 12, 12 },
			["type without a blast"] = { nil, "noweapon", 4, 4 },
		}) do
			assert.are.equal(case[1], gapOf(case[2], case[3], case[4]), name)
			assert.are.equal(case[1], gapOf(case[2], case[4], case[3]), name)
		end
	end)

	it("is not kept for units that move", function()
		assert.is_nil(load({ { speed = 40, deathExplosion = "customfusionexplo" } }).gapOf[1])
	end)
end)

describe("SimpleAI's blocks of a type", function()
	local CONVERTS = { energyconv_capacity = 70, energyconv_efficiency = 0.01 }
	local CONVERTS_MORE = table.merge(CONVERTS, { techlevel = "2" })
	local NANO = { isnanoturret = true }

	-- Health, death blast, cost and size as in the game. Then columns and rows, nil for a type that stands alone, and the gap.
	for name, case in pairs({
		["wind generator"] = { { health = 196, windGenerator = 25, energyCost = 175 }, "windboom", 6, { 3, 2 }, 64 },
		["solar collector"] = {
			{ health = 340, energyUpkeep = -20, metalCost = 155, customParams = { solar = true } },
			"smallbuildingexplosiongeneric",
			10,
			{ 2, 2 },
			64,
		},
		["advanced solar collector"] = {
			{ health = 1200, energyMake = 80, metalCost = 370, energyCost = 4000 },
			"mediumbuildingexplosiongeneric",
			8,
			{ 2, 2 },
			64,
		},
		["tidal generator"] = { { health = 395, tidalGenerator = 1, metalCost = 85 }, "tidal", 6, { 2, 2 }, 64 },
		["turret for construction"] = {
			{ health = 560, isBuilder = true, metalCost = 230, energyCost = 3200, customParams = NANO },
			"nanoboom",
			6,
			{ 2, 2 },
			64,
		},
		["converter"] = { { health = 167, energyCost = 1150, customParams = CONVERTS }, "metalmaker", 6, { 2, 2 }, 96 },
		["converter on water"] = {
			{ health = 167, energyCost = 1150, customParams = CONVERTS },
			"largebuildingexplosiongeneric",
			6,
			{ 2, 2 },
			112, -- where its blast does no harm any more
		},
		["converter of tech level 2"] = {
			{ health = 445, metalCost = 380, energyCost = 21000, customParams = CONVERTS_MORE },
			"advmetalmaker",
			8,
			nil,
			112,
		},
		["turret for construction of tech level 2"] = {
			{ health = 2200, isBuilder = true, metalCost = 840, energyCost = 12800, customParams = NANO },
			"advmetalmaker",
			8,
			nil,
			112,
		},
		["generator that takes its neighbours with it"] = { { health = 170, energyMake = 30 }, "windboom", 6, nil, nil },
		["fusion"] = { { health = 3800, energyMake = 750, metalCost = 3350 }, "fusionexplosion", 12, nil, 192 },
		["energy storage"] = { { health = 1890, energyStorage = 6000 }, "energystorage", 6, nil, 160 },
		["gun turret"] = { { health = 600, weapons = SimpleAISupport.WEAPONS.GUN }, "windboom", 4, nil, nil },
	}) do
		it("are as they should be: " .. name, function()
			local fields = { deathExplosion = case[2], xsize = case[3], zsize = case[3], isBuilding = true }
			local ai = load({ table.merge(case[1], fields) })
			local block = ai.blockOf[1]
			assert.are.same(case[4], block and { block.columns, block.rows })
			assert.are.equal(case[5], ai.gapOf[1])
		end)
	end
end)

describe("SimpleAI's size of a type", function()
	it("is there in elmos for all that cannot move, with a yard map or without", function()
		local ai = load({
			{ isBuilding = true, xsize = 12, zsize = 10 },
			{ isBuilder = true, xsize = 6, zsize = 6, customParams = { isnanoturret = true } },
			{ speed = 40, xsize = 4, zsize = 4 },
			{ isBuilding = true, xsize = 2, zsize = 2, customParams = { objectify = true } },
		})
		assert.are.same({ x = 96, z = 80 }, ai.fixedSize[1])
		assert.are.same({ x = 48, z = 48 }, ai.fixedSize[2])
		assert.is_nil(ai.fixedSize[3])
		assert.are.same({ x = 16, z = 16 }, ai.fixedSize[4])
		assert.is_nil(ai.isBuilding[2]) -- as before

		local unitDefs = SimpleAISupport.BUILDER_DEFS
		ai = assert(SimpleAISupport.load({ teams = { [0] = "SimpleAI" }, unitDefs = unitDefs }).ai)
		for unitDefID, unitDef in pairs(unitDefs) do
			assert.are.equal(unitDef.isImmobile, ai.fixedSize[unitDefID] ~= nil, unitDef.name)
		end
	end)
end)

describe("SimpleAI's energy storages", function()
	local SHIELD = SimpleAISupport.WEAPONS.SHIELD

	-- Costs and storage as in the game. Number 1 can build all of them.
	local TYPES = {
		{ speed = 40, metalCost = 2700, energyStorage = 500, isBuilder = true, customParams = { iscommander = true } },
		{ isBuilding = true, metalCost = 170, energyCost = 1700, energyStorage = 6000, maxWaterDepth = 0 },
		{ isBuilding = true, metalCost = 170, energyCost = 1700, energyStorage = 6000, minWaterDepth = 30 },
		{ isBuilding = true, energyCost = 10000, energyStorage = 40000, customParams = { techlevel = "2" } },
		{ isBuilding = true, energyCost = 21000, energyStorage = 2500, energyMake = 1000 }, -- fusion
		{ isBuilding = true, energyCost = 0, energyStorage = 50, energyUpkeep = -20, customParams = { solar = true } },
		{ isBuilding = true, energyCost = 175, energyStorage = 0.5, windGenerator = 25 },
		{ isBuilding = true, energyCost = 55000, energyStorage = 1000, weapons = SHIELD },
		{ isBuilding = true, energyCost = 600, metalStorage = 3000 },
		{ isBuilding = true, energyCost = 630, radarDistance = 2100 },
	}
	TYPES[1].buildOptions = { 2, 3, 4, 5, 6, 7, 8, 9, 10 }

	it("are the buildings for that alone, with what they add", function()
		assert.are.same({ [2] = 6000, [3] = 6000, [4] = 40000 }, load(TYPES).energyStorageOf)
	end)

	-- An advanced one that a team has still counts as its storage.
	it("are options of commanders and constructors, but not the advanced ones", function()
		local types = table.copy(TYPES) ---@type table[]
		types[11] = { speed = 40, isBuilder = true, buildOptions = { 3, 4, 5 } }
		local BuildOptions = load(types).BuildOptions
		assert.are.same({ 2, 3 }, BuildOptions[1].energyStorages)
		assert.are.same({ 3 }, BuildOptions[11].energyStorages)
	end)

	it("are options only on a map and in a game that allow them", function()
		assert.are.same({ 2 }, load(TYPES, true).BuildOptions[1].energyStorages)
		local types = table.copy(TYPES)
		types[2].maxThisUnit = 0
		assert.are.same({ 3 }, load(types).BuildOptions[1].energyStorages)
	end)
end)
