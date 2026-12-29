local RealUnitDefs = require("spec/support/real_unit_defs")

describe("alldefs_post with tractor beams on", function()
	it("keeps the units other modoptions add to an air factory", function()
		local defs = RealUnitDefs.byName({ beta_tractorbeam = true, experimentalextraunits = true })

		assert.is_true(table.contains(defs.armap.buildoptions, "armfify"))
	end)
end)
