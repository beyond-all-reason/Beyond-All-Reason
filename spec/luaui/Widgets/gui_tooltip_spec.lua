local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Tooltip blur", function()
	it("clears the hover mask while unit stats are held open", function()
		local unitStatsShowing = false
		local screenRects = {}
		local env = SpecEnv.new({
			widget = {},
			widgetHandler = {
				IsModalActive = function()
					return false
				end,
			},
			Spring = {
				GetViewGeometry = function()
					return 1920, 1080
				end,
				GetMouseState = function()
					return 120, 120
				end,
				GetConfigFloat = function(_, default)
					return default
				end,
			},
			math = {
				isInRect = function()
					return true
				end,
			},
			GL = {},
			gl = { CreateTexture = function() end },
			WG = {
				fonts = {
					getFont = function()
						return {
							GetTextWidth = function()
								return 1
							end,
						}
					end,
				},
				FlowUI = { elementPadding = 6, Draw = {} },
				unitstats = {
					isShowing = function()
						return unitStatsShowing
					end,
				},
				guishader = {
					InsertScreenRect = function(left, bottom, right, top, name)
						screenRects[name] = { left, bottom, right, top }
					end,
					RemoveScreenRect = function(name)
						screenRects[name] = nil
					end,
				},
			},
		})
		SpecEnv.include(env, "luaui/Widgets/gui_tooltip.lua")
		local tooltip = env.widget
		tooltip:Initialize()
		env.WG.tooltip.AddTooltip("wind", { 100, 100, 150, 150 }, nil, 0, "Wind")

		tooltip:DrawScreen()
		tooltip:DrawScreen()
		assert.is_table(screenRects.tooltip_wind)
		assert.is_table(screenRects["2tooltip_wind"])

		unitStatsShowing = true
		tooltip:DrawScreen()
		assert.same({}, screenRects)
		tooltip:DrawScreen()
		assert.same({}, screenRects)

		unitStatsShowing = false
		tooltip:DrawScreen()
		tooltip:DrawScreen()
		assert.is_table(screenRects.tooltip_wind)
		assert.is_table(screenRects["2tooltip_wind"])
	end)
end)
