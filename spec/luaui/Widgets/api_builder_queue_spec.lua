local SpringUnsyncedBuilder = VFS.Include("spec/builders/spring_unsynced_builder.lua")

local function zero()
	return 0
end

describe("Builder queue ghosts", function()
	it("drops the completed offset order on the next update and keeps the rest of the row", function()
		local row = { 100, 148 }
		local loaded = SpringUnsyncedBuilder.new()
			:WithUnitDef(1, { name = "armck", isBuilder = true, buildOptions = { 2 } })
			:WithUnit(10, 1)
			:WithSpringFn("GetUnitPosition", function()
				return 100, 0, 100
			end)
			:WithSpringFn("GetAllUnits", function()
				return { 10 }
			end)
			:WithSpringFn("GetLocalPlayerID", zero)
			:WithSpringFn("GetSpectatingState", function()
				return false, false
			end)
			:WithSpringFn("GetUnitTeam", zero)
			:WithSpringFn("GetTimer", zero)
			:WithSpringFn("DiffTimers", zero)
			:WithSpringFn("GetUnitCommandCount", function()
				return #row
			end)
			:WithSpringFn("GetUnitCurrentCommand", function(_, i)
				return -2, 0, i, 116, 0, row[i], 0
			end)
			:LoadWidget("luaui/Widgets/api_builder_queue.lua")
		local widget = loaded.env.widget
		local function ghosts()
			local active = {}
			loaded.WG.BuilderQueueApi.ForEachActiveBuildCommand(function(_, command)
				active[command.positionZ] = true
			end)
			return active
		end
		-- The actual building is at x=100, so UnitCreated cannot clear the ghost at x=116.
		widget:UnitCreated(20, 2)
		assert.same({ [100] = true, [148] = true }, ghosts())
		table.remove(row, 1)
		if widget.UnitCmdDone then
			widget:UnitCmdDone(10, 1, 0, -2, { 116, 0, 100, 0 })
		end
		widget:UnitCommand(10, 1, 0, 2) -- CMD.REMOVE
		widget:Update(1 / 60)
		assert.same({ [148] = true }, ghosts())
		-- a building inserted with space, for a builder without any
		row = {}
		widget:UnitCommand(10, 1, 0, -2, {})
		widget:Update(1)
		assert.same({}, ghosts())
		row = { 200 }
		widget:UnitCommand(10, 1, 0, loaded.env.CMD.INSERT, { 0, 10, 0, 116, 0, 200 })
		widget:Update(1)
		assert.same({}, ghosts())
		widget:UnitCommand(10, 1, 0, loaded.env.CMD.INSERT, { 0, -2, 0, 116, 0, 200, 0 })
		widget:Update(1)
		assert.same({ [200] = true }, ghosts())
	end)
end)
