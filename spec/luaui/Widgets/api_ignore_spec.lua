local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Ignore List API", function()
	---@type any, any, any
	local WG, toggle, widget

	local players = {
		[0] = { name = "Me", accountid = "10" },
		[1] = { name = "Bob", accountid = "11" },
		[2] = { name = "LateSpec" },
	}

	before_each(function()
		widget, WG = {}, {}
		local env = SpecEnv.new({
			widget = widget,
			WG = WG,
			widgetHandler = {
				AddAction = function(_, _, func)
					toggle = function(name)
						func(nil, nil, { name })
					end
				end,
			},
			BAR = {
				I18N = function(key)
					return key
				end,
			},
			Spring = {
				Echo = function() end,
				GetPlayerList = function()
					return { 0, 1, 2 }
				end,
				GetPlayerInfo = function(playerID)
					local player = players[playerID]
					return player.name, nil, nil, nil, nil, nil, nil, nil, nil, nil, { accountid = player.accountid }
				end,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/api_ignore.lua")
		widget:SetConfigData({})
		widget:Initialize()
	end)

	it("un-ignores by name a player ignored by account", function()
		toggle("11")
		assert.is_true(WG.ignoreList.isPlayerIgnored(1))
		toggle("Bob")
		assert.is_false(WG.ignoreList.isPlayerIgnored(1))
		widget:PlayerChanged()
		assert.is_false(WG.ignoreList.isPlayerIgnored(1))
	end)

	it("toggles by name across a PlayerChanged", function()
		toggle("Bob")
		widget:PlayerChanged()
		assert.is_true(WG.ignoreList.isPlayerIgnored(1))
		toggle("Bob")
		assert.is_false(WG.ignoreList.isPlayerIgnored(1))
	end)

	it("toggles by name a late spectator without an account", function()
		toggle("LateSpec")
		widget:PlayerChanged()
		assert.is_true(WG.ignoreList.isPlayerIgnored(2))
		assert.is_false(WG.ignoreList.isPlayerIgnored(1))
		toggle("LateSpec")
		assert.is_false(WG.ignoreList.isPlayerIgnored(2))
	end)
end)
