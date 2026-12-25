local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Take Proxy", function()
	it("passes the team on", function()
		local widget, take, sent = {}, nil, {}
		local env = SpecEnv.new({
			widget = widget,
			widgetHandler = {
				AddAction = function(_, _, func)
					take = func
				end,
			},
			Spring = {
				SendCommands = function(commands)
					sent[#sent + 1] = commands[1]
				end,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/cmd_take_proxy.lua")
		widget:Initialize()
		take("take2", "5", { "5" })
		take("take2", "", {})
		assert.same({ "luarules take2 5", "luarules take2 " }, sent)
	end)
end)
