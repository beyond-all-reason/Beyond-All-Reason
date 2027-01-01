local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local GADGET_PATH = "luarules/gadgets/game_commander_builder.lua"
local COMMANDER, SCAV_COMMANDER, SOLDIER = 1, 2, 3
local SPAWN_FRAME = 150
local TRIES_PER_FRAME = 500
local MAX_TRIES = 10000

local world ---@type table
local gadget ---@type table

local function flat()
	return 50
end

-- no two points within a square of radius 96 are level
local function rough(x, z)
	return 50 + x + z * 3
end

local function newUnit(unitID, unitDefID, x, z, teamID)
	world.units[unitID] = { defID = unitDefID, x = x, z = z, team = teamID or 0 }
end

local function arrive(unitID, unitDefID, x, z, teamID, builderID)
	newUnit(unitID, unitDefID, x, z, teamID)
	if gadget.UnitCreated then
		gadget:UnitCreated(unitID, unitDefID, teamID or 0, builderID)
	end
end

local function loadGadget()
	local env = SpecEnv.new({
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
			RemoveGadget = function()
				world.gadgetRemoved = true
			end,
			RemoveCallIn = function(_, name)
				gadget[name] = nil
			end,
		},
		BAR = {
			Utilities = {
				Gametype = {
					IsPvE = function()
						return false
					end,
					IsFFA = function()
						return false
					end,
				},
			},
		},
		CMD = { GUARD = 25 },
		Game = { mapSizeX = 8192, mapSizeZ = 8192, gameSpeed = 30, spawnWarpInFrame = 90, waterDamage = 0 },
		GG = {
			resource_spot_finder = { metalSpotsList = world.metalSpots, geoSpotsList = {} },
			ScavengersSpawnEffectUnitID = function(unitID)
				world.effects[#world.effects + 1] = unitID
			end,
		},
		UnitDefs = {
			[COMMANDER] = { customParams = { spawnpad_unit = "pad" } },
			[SCAV_COMMANDER] = { customParams = { spawnpad_unit = "pad", isscavenger = "1" } },
			[SOLDIER] = { customParams = {} },
		},
		UnitDefNames = { pad = { id = 4 } },
		math = {
			random = function(low, high)
				assert.equal(-high, low)
				world.ranges[#world.ranges + 1] = high
				return world.random(low, high)
			end,
		},
		Spring = {
			GetModOptions = function()
				return { commanderbuildersenabled = "enabled" }
			end,
			GetGaiaTeamID = function()
				return 9
			end,
			GetTeamInfo = function()
				return 9, 0, false, false, "", 3
			end,
			GetAllyTeamList = function()
				return {}
			end,
			GetGameRulesParam = function() end,
			GetGroundHeight = function(x, z)
				return world.height(x, z)
			end,
			GetUnitsInRectangle = function(xMin, zMin, xMax, zMax)
				local found = {}
				for unitID, unit in pairs(world.units) do
					if unit.x >= xMin and unit.x <= xMax and unit.z >= zMin and unit.z <= zMax then
						found[#found + 1] = unitID
					end
				end
				return found
			end,
			GetUnitPosition = function(unitID)
				local unit = world.units[unitID]
				return unit.x, 50, unit.z
			end,
			GetUnitDefID = function(unitID)
				return world.units[unitID].defID
			end,
			GetUnitTeam = function(unitID)
				return world.units[unitID].team
			end,
			CreateUnit = function(name, x, y, z, facing, teamID)
				world.createCalls = world.createCalls + 1
				if world.unitLimitReached then
					return nil
				end
				local unitID = 1000 + world.createCalls
				newUnit(unitID, SOLDIER, x, z, teamID)
				world.pads[#world.pads + 1] = { name = name, unitID = unitID, x = x, y = y, z = z, team = teamID }
				return unitID
			end,
			GiveOrderToUnit = function(unitID, cmdID, params)
				world.orders[#world.orders + 1] = { unitID, cmdID, params }
			end,
			SetUnitCosts = function(unitID, costs)
				world.costs[unitID] = costs
			end,
		},
	})
	SpecEnv.include(env, GADGET_PATH)
	gadget = env.gadget
end

local function runFrames(first, last)
	for frame = first, last do
		if world.gadgetRemoved then
			return
		end
		gadget:GameFrame(frame)
	end
end

local function kill(unitID)
	gadget:UnitDestroyed(unitID, world.units[unitID].defID, world.units[unitID].team)
	world.units[unitID] = nil
end

describe("game_commander_builder", function()
	before_each(function()
		world = {
			units = {},
			pads = {},
			orders = {},
			costs = {},
			effects = {},
			ranges = {},
			metalSpots = {},
			createCalls = 0,
			height = flat,
			random = function(_, high)
				return high
			end,
		}
		loadGadget()
	end)

	it("gives each commander one pad for its team that guards it, one commander per frame", function()
		arrive(12, COMMANDER, 1600, 1600, 1)
		arrive(5, COMMANDER, 4800, 4800, 2)
		runFrames(1, SPAWN_FRAME - 1)
		assert.equal(0, #world.pads)

		runFrames(SPAWN_FRAME, SPAWN_FRAME)
		assert.equal(1, #world.pads)
		local pad = world.pads[1] ---@type table
		assert.equal("pad", pad.name)
		assert.equal(1, pad.team)
		-- the first step that leaves the commander outside the square of radius 96
		assert.equal(1712, pad.x)
		assert.equal(1712, pad.z)
		assert.same({ pad.unitID, 25, 12 }, world.orders[1])
		assert.same({ buildTime = 20000, metalCost = 100, energyCost = 1000 }, world.costs[pad.unitID])
		assert.same({ pad.unitID }, world.effects)

		runFrames(SPAWN_FRAME + 1, SPAWN_FRAME + 1)
		assert.equal(2, #world.pads)
		assert.equal(2, world.pads[2].team)
		assert.is_nil(world.gadgetRemoved)

		runFrames(SPAWN_FRAME + 2, SPAWN_FRAME + 10)
		assert.is_true(world.gadgetRemoved)
		assert.equal(2, #world.pads)
	end)

	it("skips scavenger commanders, other units and commanders that were built", function()
		arrive(1, SCAV_COMMANDER, 1600, 1600)
		arrive(2, SOLDIER, 1600, 1600)
		arrive(3, COMMANDER, 1600, 1600, 0, 2)
		runFrames(SPAWN_FRAME, SPAWN_FRAME)
		assert.equal(0, #world.pads)
		assert.is_true(world.gadgetRemoved)
	end)

	it("moves the pad away from a metal spot", function()
		world.metalSpots[1] = { x = 1712, z = 1712 }
		arrive(1, COMMANDER, 1600, 1600)
		runFrames(SPAWN_FRAME, SPAWN_FRAME)
		assert.equal(1792, world.pads[1].x)
		assert.equal(1792, world.pads[1].z)
	end)

	it("never takes a position beyond the map border", function()
		-- the first 100 tries go beyond the corner, try 101 goes 165 towards the middle
		world.random = function(low, high)
			return #world.ranges <= 100 * 2 and low or high
		end
		arrive(1, COMMANDER, 64, 64)
		runFrames(SPAWN_FRAME, SPAWN_FRAME)
		assert.equal(240, world.pads[1].x)
		assert.equal(240, world.pads[1].z)
	end)

	it("offsets every try from the commander itself, by a range that grows with the try", function()
		world.height = function(x, z)
			return x >= 1500 and flat() or rough(x, z)
		end
		arrive(1, COMMANDER, 1200, 1200)
		runFrames(SPAWN_FRAME, SPAWN_FRAME)

		assert.equal(65, world.ranges[1])
		assert.equal(66, world.ranges[3])
		-- 1600 is the first step whose whole square is level; 1200 + 64 + try passes 1584 at try 321
		assert.equal(321 * 2, #world.ranges)
		assert.equal(1600, world.pads[1].x)
		assert.equal(1600, world.pads[1].z)
	end)

	it("goes on in the next frame and gives up after the last try", function()
		world.height = rough
		arrive(1, COMMANDER, 4000, 4000)
		arrive(2, COMMANDER, 1000, 1000)
		runFrames(SPAWN_FRAME, SPAWN_FRAME)
		assert.equal(TRIES_PER_FRAME * 2, #world.ranges)
		assert.equal(TRIES_PER_FRAME + 64, world.ranges[#world.ranges])

		local searchFrames = MAX_TRIES / TRIES_PER_FRAME
		runFrames(SPAWN_FRAME + 1, SPAWN_FRAME + searchFrames - 1)
		assert.equal(MAX_TRIES * 2, #world.ranges)

		world.height = flat
		runFrames(SPAWN_FRAME + searchFrames, SPAWN_FRAME + searchFrames)
		assert.equal(1, #world.pads)
		assert.equal(2, world.orders[1][3])
	end)

	it("searches around the place the commander has walked to, for the team that owns it now", function()
		world.height = rough
		arrive(1, COMMANDER, 1000, 1000)
		runFrames(SPAWN_FRAME, SPAWN_FRAME)
		world.units[1].x, world.units[1].z = 5000, 6000
		world.units[1].team = 3
		world.height = flat
		runFrames(SPAWN_FRAME + 1, SPAWN_FRAME + 1)
		-- try 501 has a range of 565
		assert.equal(5568, world.pads[1].x)
		assert.equal(6576, world.pads[1].z)
		assert.equal(3, world.pads[1].team)
	end)

	it("drops a commander that dies and moves on to the next", function()
		world.height = rough
		arrive(1, COMMANDER, 1000, 1000)
		arrive(2, COMMANDER, 4000, 4000)
		arrive(3, COMMANDER, 6000, 6000)
		runFrames(SPAWN_FRAME, SPAWN_FRAME)
		kill(1)
		kill(3)
		world.height = flat
		runFrames(SPAWN_FRAME + 1, SPAWN_FRAME + 5)
		assert.equal(1, #world.pads)
		assert.equal(2, world.orders[1][3])
		assert.is_true(world.gadgetRemoved)
	end)

	it("tries to create the pad only once at the unit limit", function()
		world.unitLimitReached = true
		arrive(1, COMMANDER, 1000, 1000)
		runFrames(SPAWN_FRAME, SPAWN_FRAME + 5)
		assert.equal(1, world.createCalls)
		assert.equal(0, #world.effects)
		assert.is_true(world.gadgetRemoved)
	end)

	it("gives no pad to commanders that arrive while others are still searching", function()
		world.height = rough
		arrive(1, COMMANDER, 1000, 1000)
		runFrames(SPAWN_FRAME, SPAWN_FRAME)
		arrive(2, COMMANDER, 4000, 4000)
		world.height = flat
		runFrames(SPAWN_FRAME + 1, SPAWN_FRAME + 5)
		assert.equal(1, #world.pads)
		assert.equal(1, world.orders[1][3])
		assert.is_true(world.gadgetRemoved)
	end)
end)
