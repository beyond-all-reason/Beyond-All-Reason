local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local PRIORITY = 34571
local LAB = 1

describe("Builder Priority widget", function()
	---@type any, any, any, any
	local widget, env, params, orders

	before_each(function()
		params, orders = {}, {}
		widget = {}
		env = SpecEnv.new({
			widget = widget,
			WG = {},
			GameCMD = { PRIORITY = PRIORITY },
			UnitDefs = { { id = LAB, isBuilder = true, isFactory = true, customParams = {} } },
			widgetHandler = {},
			Spring = {
				GetLocalTeamID = function()
					return 0
				end,
				GetSpectatingState = function()
					return false
				end,
				IsReplay = function()
					return false
				end,
				GetGameFrame = function()
					return 100
				end,
				GetTeamUnits = function()
					return { 7, 8 }
				end,
				GetUnitDefID = function()
					return LAB
				end,
				GetUnitRulesParam = function(unitID, name)
					return name == "builderPriority" and params[unitID] or nil
				end,
				GiveOrderToUnit = function(unitID, _, cmdParams)
					orders[#orders + 1] = { unitID, cmdParams[1] }
				end,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/unit_builder_priority.lua")
	end)

	it("applies the default only to units without a priority when it starts", function()
		params[7] = 1
		widget:Initialize()
		assert.same({ { 8, 0 } }, orders)
	end)

	it("applies the default to a new unit once", function()
		widget:MetaUnitAdded(9, LAB, 0)
		if widget.UnitFinished then
			widget:UnitFinished(9, LAB, 0)
		end
		assert.same({ { 9, 0 } }, orders)
	end)

	it("still switches every unit when the option changes", function()
		params[7], params[8] = 1, 0
		widget:Initialize()
		env.WG.builderpriority.setLowPriorityLabs(false)
		table.sort(orders, function(a, b)
			return a[1] < b[1]
		end)
		assert.same({ { 7, 1 }, { 8, 1 } }, orders)
	end)
end)
