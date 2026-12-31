local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local MAP_SIZE = 2048
local CENTER = MAP_SIZE / 2
local GEO_FEATURE_DEF = 1
local TURRET = "turret"
local OUTPOST = "outpost"

local function noop() end

local function always(value)
	return function()
		return value
	end
end

-- Every random position is the map centre or the spot itself, and every chance succeeds.
local function midpointRandom(low, high)
	if not low then
		return 0
	end
	return low == 1 and high == 100 and 1 or math.floor((low + high) / 2)
end

local function seededRandom(seed)
	return function(low, high)
		seed = (seed * 75 + 74) % 65537
		local fraction = seed / 65537
		return low and low + math.floor(fraction * (high - low + 1)) or fraction
	end
end

---@param world table  height(x, z), random, and optionally mapSize, lavaLevel, metalSpots (false on a metal map),
---geoSpots, blockers, turrets (names), excludedTurret (one of those names), blueprintRadius (no blueprint fits without
---it), blueprintOffsets, onlyT1, noFogOfWar
---@return table[] created
---@return table picked  the blueprint surfaces and tiers asked for
local function spawnRuins(world)
	local created = {}
	local picked = { surfaces = {}, tiers = {} }
	local mapSize = world.mapSize or MAP_SIZE

	local unitDefs = {}
	local unitDefNames = setmetatable({}, {
		__index = function(self, name)
			local defID = #unitDefs + 1
			unitDefs[defID] = { id = defID, name = name, speed = 0, radarDistance = 0, customParams = {} }
			self[name] = unitDefs[defID]
			return unitDefs[defID]
		end,
	})

	local turrets = {}
	for _, name in ipairs(world.turrets or { TURRET }) do
		turrets[name .. "_scav"] = { type = "normal", surface = "mixed", maxExisting = 1 }
	end
	if world.excludedTurret then
		turrets[world.excludedTurret .. "_scav"].excludeFromRuins = true
	end

	local function blueprintGetter(surface)
		return function(tier)
			picked.surfaces[surface] = true
			picked.tiers[tier] = true
			local buildings = {}
			for i, zOffset in ipairs(world.blueprintOffsets or { 0 }) do
				buildings[i] = { unitDefID = unitDefNames[OUTPOST].id, xOffset = 0, zOffset = zOffset, direction = 0 }
			end
			return { radius = world.blueprintRadius or mapSize, buildings = buildings }
		end
	end

	local env = SpecEnv.new({
		gadget = {},
		gadgetHandler = { IsSyncedCode = always(true) },
		math = { random = world.random },
		CMD = { FIRE_STATE = 1, MOVE_STATE = 2, PATROL = 3, ONOFF = 4 },
		Game = { mapSizeX = mapSize, mapSizeZ = mapSize, squareSize = 8, waterDamage = 0 },
		GG = {
			UnitTypeLimits = { IsAtLimit = always(false) },
			resource_spot_finder = { metalSpotsList = world.metalSpots or false, geoSpotsList = {} },
		},
		BAR = {
			Lava = { isLavaMap = world.lavaLevel ~= nil, level = world.lavaLevel },
			Utilities = { Gametype = { IsFFA = always(false) } },
		},
		UnitDefs = unitDefs,
		UnitDefNames = unitDefNames,
		FeatureDefs = { [GEO_FEATURE_DEF] = { geoThermal = true } },
		Spring = {
			Echo = noop,
			GetModOptions = always({
				ruins = "enabled",
				ruins_density = "normal",
				ruins_only_t1 = world.onlyT1 or false,
				disable_fogofwar = world.noFogOfWar or false,
			}),
			GetGaiaTeamID = always(2),
			GetTeamInfo = noop,
			GetAllyTeamList = always({ 0, 1, 2 }),
			GetAllyTeamStartBox = noop,
			GetGameRulesParam = noop,
			GetGameFrame = always(0),
			GetGroundHeight = world.height,
			-- each vent stands for its own feature ID
			GetAllFeatures = always(world.geoSpots or {}),
			GetFeatureDefID = always(GEO_FEATURE_DEF),
			GetFeaturePosition = function(vent)
				return vent.x, 0, vent.z
			end,
			Pos2BuildPos = function(_, x, _, z)
				return x, world.height(x, z), z
			end,
			GetUnitsInRectangle = function(minX, minZ, maxX, maxZ)
				local found = {}
				for _, units in ipairs({ created, world.blockers or {} }) do
					for _, unit in ipairs(units) do
						if unit.x >= minX and unit.x <= maxX and unit.z >= minZ and unit.z <= maxZ then
							found[#found + 1] = unit
						end
					end
				end
				return found
			end,
			-- nothing has sight before the first game frame
			IsPosInLos = noop,
			IsPosInRadar = noop,
			IsPosInAirLos = noop,
			CreateUnit = function(defID, x, _, z, facing)
				created[#created + 1] = { name = unitDefs[defID].name, x = x, z = z, facing = facing }
				return #created
			end,
			SetUnitNeutral = noop,
			GiveOrderToUnit = noop,
		},
		includes = {
			["luarules/configs/scav_spawn_defs.lua"] = { unprocessedScavTurrets = { turrets } },
			["luarules/gadgets/ruins/Blueprints/BYAR/blueprint_controller.lua"] = {
				GetRandomLandBlueprint = blueprintGetter("land"),
				GetRandomSeaBlueprint = blueprintGetter("sea"),
			},
		},
	})
	SpecEnv.include(env, "luarules/gadgets/ai_ruins.lua")
	env.gadget:GamePreload()
	return created, picked
end

local function countNamed(units, pattern)
	local count = 0
	for _, unit in ipairs(units) do
		if unit.name:find(pattern) then
			count = count + 1
		end
	end
	return count
end

describe("ai_ruins", function()
	describe("placement rules", function()
		local SPOT = { x = 512, z = 512 }

		-- one vent whose ruin is attempted exactly once, with a radius of 32
		local function geoRuins(world)
			world.random = midpointRandom
			world.geoSpots = world.geoSpots or { SPOT }
			return countNamed(spawnRuins(world), "geo")
		end

		it("builds on clear flat land and clear sea", function()
			assert.equal(1, geoRuins({ height = always(100) }))
			assert.equal(1, geoRuins({ height = always(-100) }))
		end)

		it("stays out of lava", function()
			assert.equal(0, geoRuins({ height = always(100), lavaLevel = 100 }))
			assert.equal(1, geoRuins({ height = always(100), lavaLevel = 99 }))
		end)

		it("keeps its radius away from the map edge", function()
			assert.equal(0, geoRuins({ height = always(100), geoSpots = { { x = 32, z = 512 } } }))
		end)

		it("does not mix land and sea", function()
			local function shore(x)
				return x < SPOT.x + 16 and 5 or -5
			end
			assert.equal(0, geoRuins({ height = shore }))
		end)

		it("needs flat land", function()
			local function cliff(_, z)
				return z < SPOT.z + 16 and 100 or 140
			end
			assert.equal(0, geoRuins({ height = cliff }))
		end)

		it("does not overlap a unit", function()
			assert.equal(0, geoRuins({ height = always(100), blockers = { { x = SPOT.x + 30, z = SPOT.z } } }))
		end)

		it("leaves half a blueprint's radius around metal spots free", function()
			local function outposts(distance)
				local world = { height = always(100), random = midpointRandom, blueprintRadius = 200 }
				world.metalSpots = { { x = CENTER, z = CENTER + distance } }
				return countNamed(spawnRuins(world), OUTPOST)
			end
			assert.equal(0, outposts(96))
			assert.equal(1, outposts(100))
		end)
	end)

	it("builds only the dry buildings of a blueprint ruin centred in lava, and does not move it", function()
		-- the four ruins of this map get the x positions 128, 384, 640 and 896; only x below 256 is low ground
		local function outpostPositions(lavaLevel)
			local mapPositions = 0
			local function random(low, high)
				if low == 0 and high == MAP_SIZE then
					mapPositions = mapPositions + 1
					return mapPositions * 128
				end
				return midpointRandom(low, high)
			end
			local function height(x)
				return x < 256 and 50 or 150
			end
			local world = { height = height, random = random, blueprintRadius = 32, lavaLevel = lavaLevel }
			world.blueprintOffsets = { 0, -128 } -- the midpoint rotation puts the second building at x + 128
			local positions = {}
			for _, unit in ipairs((spawnRuins(world))) do
				if unit.name == OUTPOST then
					positions[#positions + 1] = unit.x
				end
			end
			return positions
		end
		assert.are.same({ 128, 256, 384, 512, 640, 768, 896, 1024 }, outpostPositions(nil))
		assert.are.same({ 256, 384, 512, 640, 768, 896, 1024 }, outpostPositions(100))
	end)

	it("spawns defences on a metal map", function()
		local created = spawnRuins({ height = always(100), random = midpointRandom, metalSpots = false })
		assert.equal(1, countNamed(created, TURRET))
	end)

	it("picks blueprints of the surface and of every tier, or only of the two lowest with ruins_only_t1", function()
		local function pickedOn(height, onlyT1)
			local _, picked = spawnRuins({ height = always(height), random = seededRandom(1), onlyT1 = onlyT1 })
			return picked
		end
		local allTiers, lowTiers = { [0] = true, true, true, true, true }, { [0] = true, true }
		assert.are.same({ surfaces = { land = true }, tiers = allTiers }, pickedOn(100, false))
		assert.are.same({ surfaces = { sea = true }, tiers = allTiers }, pickedOn(-100, false))
		assert.are.same({ surfaces = { land = true }, tiers = lowTiers }, pickedOn(100, true))
	end)

	describe("on a map full of metal spots and vents", function()
		local TURRETS, REVERSED = {}, {}
		for i = 1, 12 do
			TURRETS[i] = TURRET .. i
			REVERSED[13 - i] = TURRET .. i
		end

		local function hills(x, z)
			return 60 * math.sin(x / 700) + 60 * math.cos(z / 900)
		end

		local function resourceMap(seed)
			local world = {
				mapSize = 8192,
				height = hills,
				random = seededRandom(seed),
				metalSpots = {},
				geoSpots = {},
				blockers = {},
				turrets = TURRETS,
				blueprintRadius = 150,
			}
			for x = 256, 7936, 512 do
				for z = 256, 7936, 512 do
					world.metalSpots[#world.metalSpots + 1] = { x = x, z = z }
				end
				world.blockers[#world.blockers + 1] = { x = x, z = 2304 }
				world.geoSpots[#world.geoSpots + 1] = { x = x + 256, z = 4096 }
			end
			return world
		end

		local function isAnyWithin(distance, unit, others, count)
			for i = 1, count or #others do
				if math.distance2dSquared(unit.x, unit.z, others[i].x, others[i].z) < distance * distance then
					return true
				end
			end
			return false
		end

		it("keeps defences 128 from spots and other ruins, and everything off occupied spots", function()
			for seed = 1, 4 do
				local world = resourceMap(seed)
				local created = spawnRuins(world)
				local onSpot = 0
				for i, unit in ipairs(created) do
					assert.is_false(isAnyWithin(32, unit, world.blockers))
					if unit.name:find(TURRET) then
						assert.is_false(isAnyWithin(128, unit, world.metalSpots))
						assert.is_false(isAnyWithin(128, unit, world.geoSpots))
						assert.is_false(isAnyWithin(128, unit, created, i - 1))
					elseif isAnyWithin(1, unit, world.metalSpots) then
						onSpot = onSpot + 1
					end
				end
				assert.is_true(onSpot > 0 and countNamed(created, TURRET) > 0)
			end
		end)

		it("builds nothing in lava", function()
			for seed = 1, 4 do
				local world = resourceMap(seed)
				world.lavaLevel = 20
				local created = spawnRuins(world)
				for _, unit in ipairs(created) do
					assert.is_true(hills(unit.x, unit.z) > world.lavaLevel, unit.name)
				end
				for _, name in ipairs({ TURRET, OUTPOST, "geo" }) do
					assert.is_true(countNamed(created, name) > 0, name)
				end
			end
		end)

		it("spawns the same ruins for the same seed, whatever order the turret table was filled in", function()
			local first, reversed = resourceMap(1), resourceMap(1)
			reversed.turrets = REVERSED
			assert.are.same((spawnRuins(first)), (spawnRuins(reversed)))
		end)

		it("spawns the same ruins with and without fog of war", function()
			local withFog, withoutFog = resourceMap(1), resourceMap(1)
			withoutFog.noFogOfWar = true
			assert.are.same((spawnRuins(withFog)), (spawnRuins(withoutFog)))
		end)

		it("puts Legion extractors and geothermals on sea spots", function()
			local world = resourceMap(1)
			world.height = always(-100)
			local created = spawnRuins(world)
			for _, name in ipairs({ "legmex", "leganavalmex", "leguwgeo", "leganavaladvgeo" }) do
				assert.is_true(countNamed(created, name) > 0, name)
			end
		end)

		it("leaves out a turret flagged excludeFromRuins", function()
			local world = resourceMap(1)
			world.excludedTurret = TURRETS[1]
			local created = spawnRuins(world)
			assert.equal(0, countNamed(created, "^" .. TURRETS[1] .. "$"))
			assert.is_true(countNamed(created, TURRET) > 0)
		end)
	end)
end)
