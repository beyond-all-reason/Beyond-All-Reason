local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Unload Snap", function()
	local widget ---@type table<string, any>
	local callIns ---@type table<string, boolean>
	local selection, defaultCommandReads

	before_each(function()
		widget, selection, defaultCommandReads = {}, {}, 0
		callIns = { Update = true, DrawWorld = true, MousePress = true }
		local env = SpecEnv.new({
			widget = widget,
			WG = {
				TransportAPI = {
					IsTractorTransport = function(unitID)
						return unitID == 7
					end,
				},
			},
			CMD = { UNLOAD_UNIT = 81, UNLOAD_UNITS = 80 },
			GameCMD = { TRANSPORT_AREA_LOAD = 1001, TRANSPORT_LOAD_UNIT = 1002, TRANSPORT_LOAD_WAIT = 1003 },
			Game = { squareSize = 8, mapSizeX = 8000, mapSizeZ = 8000 },
			UnitDefs = {},
			widgetHandler = {
				actionHandler = {
					AddAction = function() end,
				},
				UpdateWidgetCallIn = function(_, name)
					callIns[name] = true
				end,
				RemoveWidgetCallIn = function(_, name)
					callIns[name] = nil
				end,
			},
			Spring = {
				GetModOptions = function()
					return { beta_tractorbeam = true }
				end,
				GetSelectedUnits = function()
					return selection
				end,
				GetMouseState = function()
					return 0, 0, false, false, false
				end,
				GetSpectatingState = function()
					return false
				end,
				GetActiveCommand = function() end,
				GetDefaultCommand = function()
					defaultCommandReads = defaultCommandReads + 1
				end,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/cmd_unload_snap.lua")
	end)

	it("has no per frame callins until a tractor beam transport is selected", function()
		widget:Initialize()
		assert.same({}, callIns)
		widget:SelectionChanged({ 1, 7 })
		assert.same({ Update = true, DrawWorld = true, MousePress = true }, callIns)
		widget:Update()
		assert.equal(1, defaultCommandReads)
		widget:SelectionChanged({ 1 })
		assert.same({}, callIns)
	end)

	it("keeps them when it loads with one selected", function()
		selection = { 7 }
		widget:Initialize()
		assert.same({ Update = true, DrawWorld = true, MousePress = true }, callIns)
	end)
end)
