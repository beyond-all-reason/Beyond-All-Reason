local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local buildFunctions = SpecEnv.include(SpecEnv.new(), "common/springUtilities/buildFunctions.lua")

describe("common.buildFunctions", function()
	describe("GetFootprintSize", function()
		local unitDef = { xsize = 4, zsize = 6 }

		it("gives the size in elmos facing south, north or nowhere", function()
			assert.are.same({ 32, 48 }, { buildFunctions.GetFootprintSize(unitDef, 0) })
			assert.are.same({ 32, 48 }, { buildFunctions.GetFootprintSize(unitDef, 2) })
			assert.are.same({ 32, 48 }, { buildFunctions.GetFootprintSize(unitDef) })
		end)

		it("swaps the sides facing east or west", function()
			assert.are.same({ 48, 32 }, { buildFunctions.GetFootprintSize(unitDef, 1) })
			assert.are.same({ 48, 32 }, { buildFunctions.GetFootprintSize(unitDef, 3) })
		end)
	end)
end)
