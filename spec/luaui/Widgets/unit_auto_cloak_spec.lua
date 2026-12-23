local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Auto Cloak Units", function()
	it("keeps the settings of units that are not in this game", function()
		local widget = {}
		local env = SpecEnv.new({
			widget = widget,
			UnitDefs = { { name = "armspy" } },
			UnitDefNames = { armspy = { id = 1 } },
		})
		SpecEnv.include(env, "luaui/Widgets/unit_auto_cloak.lua")
		widget:SetConfigData({ unitdefConfig = { armspy = false, legaspy = false, legdecom = true } })
		assert.same({ armspy = false, legaspy = false, legdecom = true }, widget:GetConfigData().unitdefConfig)
	end)
end)
