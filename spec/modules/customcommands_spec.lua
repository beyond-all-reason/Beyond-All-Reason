local SpecEnv = require("spec/support/spec_env")

describe("custom commands", function()
	it("map every id back to its name", function()
		local commands = SpecEnv.include(SpecEnv.new({}), "modules/customcommands.lua")

		local names = 0
		for name, cmdID in pairs(commands.GameCMD) do
			if type(name) == "string" then
				names = names + 1
				assert.are.equal(name, commands.GetCommandCode(cmdID))
			end
		end
		assert.is_true(names > 0)
	end)
end)
