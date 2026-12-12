GG["MissionAPI"] = GG["MissionAPI"] or {}
GG["MissionAPI"].Modules = GG["MissionAPI"].Modules or {}
GG["MissionAPI"].Modules.ParameterTypes = VFS.Include("luarules/mission_api/parameter_types.lua")

local actions = VFS.Include("luarules/mission_api/actions/resources/set_minimum_income.lua")
local action = actions[1]
local summarizeSchema = require("mission_api.schema_spec_helper")

describe("mission_api.actions.set_minimum_income", function()
	it("declares its type and parameters", function()
		assert.are.same({
			type = "SetMinimumIncome",
			teamName = "TeamName!",
			metal = "Quantity",
			energy = "Quantity",
			requiresOneOf = { "metal", "energy" },
		}, summarizeSchema(action))
	end)
end)
