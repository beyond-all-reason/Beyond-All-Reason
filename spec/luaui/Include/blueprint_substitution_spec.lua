local SpecEnv = VFS.Include("spec/support/spec_env.lua")
local RealUnitDefs = require("spec/support/real_unit_defs")

local DEFINITIONS_PATH = "luaui/Include/blueprint_substitution/definitions.lua"
local LOGIC_PATH = "luaui/Include/blueprint_substitution/logic.lua"

describe("Blueprint substitution", function()
	---@type table<string, any>
	local rawDefs

	setup(function()
		rawDefs = RealUnitDefs.byName({ experimentallegionfaction = true })
	end)

	---@param isLoaded (fun(name: string): boolean)? which units are in the game, all by default
	local function loadLogic(isLoaded)
		local unitDefs, ids = {}, {}
		for name in pairs(rawDefs) do
			if not isLoaded or isLoaded(name) then
				unitDefs[#unitDefs + 1] = { name = name }
				ids[name] = #unitDefs
			end
		end
		local logic = SpecEnv.include(SpecEnv.new({ UnitDefs = unitDefs }), LOGIC_PATH)
		return logic, ids, unitDefs
	end

	it("names only units that exist", function()
		local definitions = SpecEnv.include(SpecEnv.new(), DEFINITIONS_PATH)
		local missing = {}
		for category, units in pairs(definitions.categoryUnits) do
			for _, name in pairs(units) do
				if not rawDefs[name] then
					missing[#missing + 1] = category .. ": " .. name
				end
			end
		end
		table.sort(missing)
		assert.are.same({}, missing)
	end)

	it("lists every unit under the side its name has", function()
		local logic = loadLogic()
		for category, units in pairs(logic.categoryUnits) do
			for side, name in pairs(units) do
				-- the naval mine is the one Legion shares with Cortex
				if name ~= "corfmine3" then
					assert.are.equal(side, logic.getSideFromUnitName(name), category .. ": " .. name)
				end
			end
		end
	end)

	-- a unit may be listed in more categories, as long as its own one decides what it becomes
	it("takes a unit's equivalents from its own category", function()
		local logic = loadLogic()
		for name, category in pairs(logic.unitCategories) do
			for side, equivalent in pairs(logic.equivalentUnits[name] or {}) do
				assert.are.equal(logic.categoryUnits[category][side], equivalent, name .. " to " .. side)
			end
		end
	end)

	it("keeps the tier of geothermal plants, extractors and factories", function()
		local logic, ids, unitDefs = loadLogic()
		local function substituted(name, side)
			return unitDefs[logic.getEquivalentUnitDefID(ids[name], side)].name
		end
		assert.are.equal("corgeo", substituted("armgeo", "cor"))
		assert.are.equal("armgeo", substituted("leggeo", "arm"))
		assert.are.equal("legageo", substituted("corageo", "leg"))
		assert.are.equal("coruwgeo", substituted("armuwgeo", "cor"))
		assert.are.equal("armageo", substituted("corbhmth", "arm"))
		assert.are.equal("cormoho", substituted("armmoho", "cor"))
		assert.are.equal("legmoho", substituted("armmoho", "leg"))
		assert.are.equal("armmoho", substituted("cormexp", "arm"))
		assert.are.equal("legmohocon", substituted("cormexp", "leg"))
		assert.are.equal("coralab", substituted("armalab", "cor"))
		assert.are.equal("armavp", substituted("legavp", "arm"))
		assert.are.equal("corfmine3", substituted("armfmine3", "leg"))
	end)

	it("finds a unit of a loaded side for one that is not in the game", function()
		local logic, ids = loadLogic(function(name)
			return name:sub(1, 3) ~= "leg"
		end)
		assert.are.equal(ids.corsolar, logic.getAvailableEquivalentDefID("legsolar"))
		assert.are.equal(ids.cormexp, logic.getAvailableEquivalentDefID("legmohocon"))
		assert.is_nil(logic.getAvailableEquivalentDefID("INVALID"))
	end)
end)
