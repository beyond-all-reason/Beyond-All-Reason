local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Clean Builder Queue", function()
	it("removes the completed build from a builder received from another team", function()
		local builder, wind = 1, 2
		local widget, orders = {}, {}
		local env = SpecEnv.new({
			widget = widget,
			CMD = { REMOVE = 2 },
			UnitDefs = { [builder] = { isBuilder = true, buildDistance = 100 }, [wind] = { isBuilding = true } },
			Spring = {
				GetLocalTeamID = function()
					return 0
				end,
				GetSpectatingState = function()
					return false
				end,
				GetTeamUnits = function()
					return {}
				end,
				GetUnitsInCylinder = function()
					return { 10 }
				end,
				GetUnitPosition = function()
					return 100, 0, 100
				end,
				GetUnitStates = function()
					return 0, 0, false, false
				end,
				GetUnitCommandCount = function()
					return 2
				end,
				GetUnitCommands = function()
					return {
						{ id = -wind, params = { 200, 0, 100 }, tag = 41 },
						{ id = -wind, params = { 100, 0, 100 }, tag = 42 },
					}
				end,
				GiveOrderToUnit = function(id, cmd, params)
					orders[#orders + 1] = { id, cmd, params }
				end,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/unit_clean_builder_queue.lua")
		widget:Initialize()
		if widget.MetaUnitAdded then
			widget:MetaUnitAdded(10, builder, 0)
		end
		widget:UnitFinished(20, wind, 0)
		assert.same({ { 10, env.CMD.REMOVE, { 42 } } }, orders)

		widget:MetaUnitRemoved(10, builder, 0)
		-- A non-builder reuses the transferred unit's ID.
		widget:MetaUnitAdded(10, wind, 0)
		widget:UnitFinished(21, wind, 0)
		assert.equal(1, #orders)
	end)
end)
