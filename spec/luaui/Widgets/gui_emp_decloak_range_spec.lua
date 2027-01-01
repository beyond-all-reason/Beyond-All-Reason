local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local WIDGET_PATH = "luaui/Widgets/gui_emp_decloak_range.lua"
local SPY, DECOY, TANK = 1, 2, 3

describe("luaui.Widgets.gui_emp_decloak_range", function()
	---@type any, any, any, any, any, any
	local env, widget, circles, cloaked, listening, dead

	local function draw()
		circles = {}
		widget:DrawWorldPreUnit()
		table.sort(circles)
		return circles
	end

	before_each(function()
		circles, cloaked, listening, dead = {}, {}, true, {}
		local noop = function() end
		env = SpecEnv.new({
			UnitDefs = {
				[SPY] = { name = "armspy", canCloak = true, decloakDistance = 75, selfDExplosion = "SPYBOMBX" },
				[DECOY] = { name = "armdecom", canCloak = true, decloakDistance = 50 },
				[TANK] = { name = "corcomtank", canCloak = false, decloakDistance = 0 },
			},
			WeaponDefNames = { spybombx = { id = 1 } },
			WeaponDefs = { [1] = { damageAreaOfEffect = 800 } },
			Spring = {
				GetSelectedUnits = function()
					return {}
				end,
				-- the unitID is ten times the unitDefID
				GetUnitDefID = function(unitID)
					return unitID / 10
				end,
				GetCameraPosition = function()
					return 0, 500, 0
				end,
				GetUnitPosition = function(unitID)
					if not dead[unitID] then
						return 0, 0, 0
					end
				end,
				GetUnitIsCloaked = function(unitID)
					return cloaked[unitID] == true
				end,
				GetGameSeconds = function()
					return 0
				end,
				IsSphereInView = function()
					return true
				end,
				IsGUIHidden = function()
					return false
				end,
			},
			gl = {
				Color = noop,
				LineWidth = noop,
				DepthTest = noop,
				DrawGroundCircle = function(_, _, _, radius)
					circles[#circles + 1] = radius
				end,
			},
			widget = {},
			widgetHandler = {
				UpdateCallIn = function()
					listening = true
				end,
				RemoveCallIn = function()
					listening = false
				end,
			},
		})
		SpecEnv.include(env, WIDGET_PATH)
		widget = env.widget
		widget:Initialize()
	end)

	it("draws only while a unit with a range is selected", function()
		assert.is_false(listening)
		widget:SelectionChanged({ TANK * 10 })
		assert.is_false(listening)
		widget:SelectionChanged({ TANK * 10, DECOY * 10 })
		assert.is_true(listening)
		widget:SelectionChanged({})
		assert.is_false(listening)
	end)

	it("shows the decloak range of a decoy commander while it is cloaked", function()
		widget:SelectionChanged({ DECOY * 10 })
		assert.same({}, draw())
		cloaked[DECOY * 10] = true
		assert.same({ 50 }, draw())
	end)

	it("always shows the EMP range of a spy", function()
		widget:SelectionChanged({ SPY * 10 })
		assert.same({ 800 }, draw())
		cloaked[SPY * 10] = true
		assert.same({ 75, 800 }, draw())
	end)

	it("skips a selected unit that is gone", function()
		widget:SelectionChanged({ SPY * 10 })
		dead[SPY * 10] = true
		assert.same({}, draw())
	end)
end)
