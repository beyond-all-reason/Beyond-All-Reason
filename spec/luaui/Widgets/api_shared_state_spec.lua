local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Shared State API", function()
	it("runs a per-frame callin only once its field was read", function()
		---@type any, any, any
		local widget, WG, active = {}, {}, { GameFrame = true, Update = true }
		local frame, hidden = 5, false
		local env = SpecEnv.new({
			widget = widget,
			WG = WG,
			widgetHandler = {
				UpdateWidgetCallIn = function(_, name, w)
					assert.are.equal(widget, w)
					active[name] = true
				end,
				RemoveWidgetCallIn = function(_, name, w)
					assert.are.equal(widget, w)
					active[name] = nil
				end,
			},
			Spring = {
				GetLocalTeamID = function()
					return 1
				end,
				GetLocalAllyTeamID = function()
					return 2
				end,
				GetLocalPlayerID = function()
					return 3
				end,
				GetSpectatingState = function()
					return false, false
				end,
				GetGameFrame = function()
					return frame
				end,
				IsGUIHidden = function()
					return hidden
				end,
				GetViewGeometry = function()
					return 1920, 1080
				end,
				IsReplay = function()
					return false
				end,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/api_shared_state.lua")
		widget:Initialize()
		assert.are.same({}, active)

		local state = WG.sharedstate
		assert.are.equal(1, state.myTeamID)
		assert.is_nil(state.noSuchField)
		assert.are.same({}, active)

		frame = 9
		assert.are.equal(9, state.gameFrame)
		assert.are.same({ GameFrame = true }, active)
		widget:GameFrame(10)
		assert.are.equal(10, state.gameFrame)

		assert.is_false(state.isGUIHidden)
		assert.are.same({ GameFrame = true, Update = true }, active)
		hidden = true
		widget:Update(0)
		assert.is_true(state.isGUIHidden)
	end)
end)
