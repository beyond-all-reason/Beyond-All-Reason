local RealUnitDefs = require("spec/support/real_unit_defs")

describe("alldefs_post with tractor beams on", function()
	it("keeps the units other modoptions add to an air factory", function()
		local defs = RealUnitDefs.byName({ beta_tractorbeam = true, experimentalextraunits = true })

		assert.is_true(table.contains(defs.armap.buildoptions, "armfify"))
	end)
end)

describe("alldefs_post ground LOS", function()
	it("uses the full footprint for ground LOS only on buildings at least 6 by 6", function()
		local unitDefs = RealUnitDefs.byName()

		assert.same({ 96, 96 }, unitDefs.corlab.losboxscales)
		assert.same({ 144, 96 }, unitDefs.armap.losboxscales)
		assert.same({ 192, 192 }, unitDefs.corgant.losboxscales)
		assert.is_nil(unitDefs.armfus.losboxscales) -- 6 by 5
		assert.is_nil(unitDefs.corjugg.losboxscales) -- mobile, 7 by 7
	end)
end)
