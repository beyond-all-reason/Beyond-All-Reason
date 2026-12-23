local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Share Tracker", function()
	---@type any, any, any, any, any
	local widget, callins, messages, begins, printed

	before_each(function()
		callins, messages, begins, printed = {}, {}, 0, {}
		widget = {}
		local function noop() end
		local env = SpecEnv.new({
			widget = widget,
			WG = {
				fonts = {
					getFont = function()
						return {
							Begin = function()
								begins = begins + 1
							end,
							SetTextColor = noop,
							Print = function(_, text)
								printed[#printed + 1] = text
							end,
							End = noop,
						}
					end,
				},
			},
			GL = {},
			gl = { Color = noop, Rect = noop, LineWidth = noop, Shape = noop, PolygonMode = noop },
			Game = { mapX = 16, mapY = 16 },
			UnitDefs = { { translatedHumanName = "Pawn", radius = 20 } },
			BAR = {
				I18N = function(key, params)
					return key .. ":" .. (params.count or params.unit)
				end,
			},
			require = function()
				return {
					getCurrentMiniMapRotationOption = function()
						return 0
					end,
					ROTATION = { DEG_0 = 0 },
				}
			end,
			widgetHandler = {
				RemoveCallIn = function(_, name)
					callins[name] = nil
				end,
				UpdateCallIn = function(_, name)
					callins[name] = true
				end,
			},
			Spring = {
				GetViewGeometry = function()
					return 1000, 1000
				end,
				GetLocalTeamID = function()
					return 0
				end,
				GetLocalPlayerID = function()
					return 0
				end,
				GetUnitHealth = function()
					return 1, 1, 0, 0, 1
				end,
				GetUnitRulesParam = noop,
				GetUnitPosition = function(unitID)
					return unitID, 0, 0
				end,
				GetTeamColor = function()
					return 1, 1, 1
				end,
				WorldToScreenCoords = function()
					return 2000, 400, 0
				end,
				Echo = function(text)
					messages[#messages + 1] = text
				end,
				PlaySoundFile = noop,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/unit_share_tracker.lua")
		widget:Initialize()
	end)

	local ALL = { Update = true, DrawScreen = true, DrawInMiniMap = true }

	it("runs its callins only while there are marks", function()
		assert.same({}, callins)
		widget:UnitTaken(1, 1, 1, 0)
		assert.same(ALL, callins)
		widget:Update(6)
		assert.same({ "ui.unitShare.received:1" }, messages)
		widget:UnitTaken(2, 1, 1, 0)
		widget:Update(6)
		assert.same(ALL, callins) -- the second mark is still up
		widget:Update(6)
		assert.same({}, callins)

		widget:UnitTaken(3, 1, 1, 0)
		assert.same(ALL, callins)
		widget:Update(1)
		widget:DrawScreen()
		widget:DrawInMiniMap(100, 100)
		assert.same({ "ui.unitShare.unit:Pawn" }, printed)
	end)

	it("prints the off screen labels in one batch", function()
		widget:UnitTaken(1, 1, 1, 0)
		widget:UnitTaken(2, 1, 1, 0)
		widget:DrawScreen()
		assert.equals(1, begins)
		assert.equals(2, #printed)
	end)
end)
