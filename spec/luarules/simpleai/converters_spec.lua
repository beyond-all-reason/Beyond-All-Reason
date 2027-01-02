-- How many energy converters luarules/simpleai/economy.lua builds: as many as the generators of the team feed with the average
-- wind, and the first three in any case. One takes 70 energy per second, a solar collector gives 20 and a wind generator 10.

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local CONVERTER, SOLAR, WIND = SimpleAISupport.CONVERTER, SimpleAISupport.SOLAR, SimpleAISupport.WIND
local CONSTRUCTOR, FACTORY = SimpleAISupport.CONSTRUCTOR, SimpleAISupport.FACTORY
local BUILDER_ID, TURN = 1, 15

-- A larger one that is the better choice by its cost, for constructors that can build it.
local LARGE_CONVERTER = 90
local LARGE_DEFS = table.shallowCopy(SimpleAISupport.BUILDER_DEFS)
LARGE_DEFS[LARGE_CONVERTER] = SimpleAISupport.unitDef("large_converter", {
	isBuilding = true,
	energyCost = 100,
	metalCost = 1,
	customParams = { energyconv_capacity = "300", energyconv_efficiency = "0.01" },
})
local BUILDER_DEF = table.shallowCopy(LARGE_DEFS[CONSTRUCTOR]) ---@type table<string, any>
BUILDER_DEF.buildOptions = { CONVERTER, LARGE_CONVERTER, SOLAR }
LARGE_DEFS[CONSTRUCTOR] = BUILDER_DEF

---@class SimpleAIConverterCase
---@field converters integer? that stand, 3 by default
---@field unfinished integer? of these
---@field solars integer?
---@field winds integer?
---@field energy table<string, number>? of game.resources
---@field taken number? by the converters, 70 for each by default
---@field defs table?
---@field bonus number?

describe("SimpleAI's converters", function()
	local game ---@type SimpleAISpecGame

	-- A team with much energy in stock that needs nothing else, and one constructor.
	---@param case SimpleAIConverterCase
	local function load(case)
		local units, nextID = { [BUILDER_ID] = { defID = CONSTRUCTOR, team = 0, x = 3000, z = 3200, commands = 1 } }, 2
		local function add(unitDefID, count, unfinished)
			for i = 1, count do
				local isBeingBuilt = i <= (unfinished or 0) or nil
				local x, z = 3000 + nextID % 8 * 100, 3000 + math.floor(nextID / 8) * 100
				units[nextID] = { defID = unitDefID, team = 0, x = x, z = z, isBeingBuilt = isBeingBuilt }
				nextID = nextID + 1
			end
		end
		add(FACTORY, 1)
		add(SimpleAISupport.RADAR, 1)
		add(CONVERTER, case.converters or 3, case.unfinished)
		add(SOLAR, case.solars or 0)
		add(WIND, case.winds or 0)
		game = SimpleAISupport.load({
			teams = { [0] = "SimpleAIHard", [1] = "" },
			unitDefs = case.defs or SimpleAISupport.BUILDER_DEFS,
			incomeMultiplier = { [0] = case.bonus or 1 },
			units = units,
			metalSpots = {},
			dials = { scout = math.huge },
		})
		game.gadget:Initialize()
		local resources = game.resources[0]
		resources.metal.income = 5
		for name, value in pairs(table.merge({ stock = 950, income = 200 }, case.energy or {})) do
			resources.energy[name] = value
		end
		game.rulesParams[0].mmUse = case.taken or 70 * (case.converters or 3)
		resources.energy.expense = (case.energy or {}).expense or game.rulesParams[0].mmUse
	end

	---Runs so many turns. The energy in stock changes by `change` before each of them.
	local function run(turns, change)
		local energy = game.resources[0].energy
		for _ = 1, turns do
			energy.stock = energy.stock + (change or 0)
			game.run(game.frame, game.frame + TURN - 1)
			game.frame = game.frame + 1
		end
	end

	---The converter that the constructor begins when it is idle for two turns.
	---@return integer|false unitDefID
	local function project(change)
		game.units[BUILDER_ID].commands = 0
		local before = #game.orders
		run(2, change)
		for i = before + 1, #game.orders do
			local unitDefID = -game.orders[i].cmdID
			if unitDefID == CONVERTER or unitDefID == LARGE_CONVERTER then
				return unitDefID
			end
		end
		return false
	end

	for name, case in pairs({
		["a fourth one for 312 per second"] = { solars = 16, isBuilt = true },
		["none for less"] = { solars = 15 },
		["none at a peak of the wind"] = { winds = 28, energy = { income = 560 } },
		["one for enough wind on average"] = { winds = 32, isBuilt = true },
		["none when the team uses some of it itself"] = { solars = 16, energy = { expense = 230 } },
		["a fifth one for 389 per second"] = { converters = 4, solars = 20, isBuilt = true },
		["none when another one is under construction"] = { converters = 4, unfinished = 1, solars = 16 },
		["none for a team with half of the income"] = { solars = 30, bonus = 0.5 },
		["one when that is enough"] = { solars = 32, bonus = 0.5, isBuilt = true },
		["the first one in any case"] = { converters = 0, isBuilt = true },
		["the third one in any case"] = { converters = 2, isBuilt = true },
		["no thirtieth for the energy of four"] = { converters = 29, solars = 16 },
		["none while less than 85% is in stock"] = { solars = 40, energy = { stock = 840 } },
	}) do
		it("are " .. name, function()
			load(case)
			run(1)
			assert.are.equal(case.isBuilt and CONVERTER or false, project())
		end)
	end

	it("wait while the energy in stock falls, but not for the first three", function()
		for _, case in ipairs({
			{ change = -1 },
			{ change = 0, isBuilt = true },
			{ change = 1, isBuilt = true },
			{ change = -1, converters = 2, isBuilt = true },
		}) do
			load({ converters = case.converters, solars = 40 })
			run(8, case.change)
			assert.are.equal(case.isBuilt and CONVERTER or false, project(case.change))
		end
	end)

	it("count what the team used in the last minute, not at the moment", function()
		for minutes, expected in pairs({ [0] = CONVERTER, [2] = false }) do
			load({ solars = 17 })
			run(8)
			game.resources[0].energy.expense = 210 + 60
			run(4 + minutes * 120)
			assert.are.equal(expected, project())
		end
	end)

	it("are of the type that is left enough energy for", function()
		load({ converters = 1, defs = LARGE_DEFS })
		assert.are.equal(CONVERTER, project()) -- among the first three
		load({ solars = 16, defs = LARGE_DEFS })
		assert.are.equal(CONVERTER, project())
		load({ solars = 29, defs = LARGE_DEFS })
		assert.are.equal(LARGE_CONVERTER, project())
	end)
end)
