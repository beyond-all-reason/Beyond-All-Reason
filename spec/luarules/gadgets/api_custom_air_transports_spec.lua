local SpecEnv = require("spec/support/spec_env")

local function load(synced)
	local env = SpecEnv.new({
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return synced
			end,
		},
		Spring = {
			GetModOptions = function()
				return { beta_tractorbeam = false }
			end,
		},
	})
	return SpecEnv.include(env, "luarules/gadgets/api_custom_air_transports.lua")
end

describe("Transport Handler API gadget", function()
	it("does not load without the mod option", function()
		assert.is_false(load(true))
		assert.is_false(load(false))
	end)
end)
