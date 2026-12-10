local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local function loadWidget()
	local queue = {}
	local shapes = {}
	local orders = {}
	local padPassengers = {}
	local activeCommand
	local mouseDown = true
	local nextShape = 0
	local env = SpecEnv.new({
		widget = {},
		include = function() end,
		GameCMD = { CUSTOM_UNLOAD_UNIT = 39754, CUSTOM_UNLOAD_ALL = 39755 },
		CMD = { UNLOAD_UNIT = 81, UNLOAD_UNITS = 80, INSERT = 1 },
		math = {
			distance3dSquared = function()
				return 0
			end,
		},
		WG = {
			TransportAPI = {
				GetUnloadPadType = function(_, passenger)
					padPassengers[#padPassengers + 1] = passenger or false
					return 2
				end,
				GetBiggestUnloadPadType = function()
					return 2
				end,
			},
			DrawUnitShapeGL4 = function(defID, x, y, z)
				nextShape = nextShape + 1
				shapes[nextShape] = { x, y, z }
				return nextShape
			end,
			StopDrawUnitShapeGL4 = function(id)
				shapes[id] = nil
			end,
		},
		Spring = {
			GetActiveCommand = function()
				return nil, activeCommand
			end,
			GetUnitCommands = function()
				return queue
			end,
			GetMouseState = function()
				return 10, 10, mouseDown
			end,
			GetModKeyState = function()
				return false, false, false, false
			end,
			GetInvertQueueKey = function()
				return false
			end,
			TraceScreenRay = function()
				return "ground", { 100, 10, 100 }
			end,
			Pos2BuildPos = function(_, x, y, z)
				return x, y, z
			end,
			TestBuildOrder = function()
				return 2
			end,
			GetMyTeamID = function()
				return 3
			end,
			GetUnitTeam = function()
				return 3
			end,
			GetSelectedUnits = function()
				return { 7 }
			end,
			GiveOrderToUnitArray = function(units, cmdID, params)
				orders[#orders + 1] = { units = units, id = cmdID, params = params }
			end,
		},
	})
	SpecEnv.include(env, "luaui/Widgets/cmd_unload_snap.lua")
	return env.widget,
		shapes,
		queue,
		env.GameCMD,
		env.CMD,
		orders,
		function(cmd)
			activeCommand = cmd
		end,
		function(down)
			mouseDown = down
		end,
		padPassengers
end

describe("unload snap queued previews", function()
	it("shows queued custom commands and removes their previews when they leave the queue", function()
		local widget, shapes, queue, commands = loadWidget()
		for index, command in ipairs({ commands.CUSTOM_UNLOAD_UNIT, commands.CUSTOM_UNLOAD_ALL }) do
			queue[1] = { id = command, params = { 100, 10, 100 } }
			widget:UnitCommand(7, 1, 3, command, queue[1].params, {})
			widget:Update(0.1)
			assert.same({ 100, 10, 100 }, shapes[index])
			queue[1] = nil
			widget:Update(0.1)
			assert.is_nil(shapes[index])
		end
	end)

	it("finds the converted order after a button-issued unload without an inner command event", function()
		local widget, shapes, queue, commands, engineCommands, orders, setActiveCommand, setMouseDown = loadWidget()
		widget:Update(0.1)
		setActiveCommand(engineCommands.UNLOAD_UNITS)
		widget:Update(0.1)
		widget:MousePress(10, 10, 1)
		setMouseDown(false)
		widget:Update(0.1)
		setActiveCommand(nil)
		assert.same({ 7 }, orders[1].units)
		assert.equal(engineCommands.UNLOAD_UNIT, orders[1].id)
		widget:Update(0.1)
		queue[1] = { id = commands.CUSTOM_UNLOAD_ALL, params = { 112, 10, 96 } }
		widget:Update(0.1)
		assert.same({ 112, 10, 96 }, shapes[2])
	end)

	it("updates the ghost for an inserted replacement and cleans up on shutdown", function()
		local widget, shapes, queue, commands, engineCommands = loadWidget()
		queue[1] = { id = commands.CUSTOM_UNLOAD_ALL, params = { 100, 10, 100 } }
		widget:UnitCommand(7, 1, 3, commands.CUSTOM_UNLOAD_ALL, queue[1].params, {})
		widget:Update(0.1)
		queue[1] = { id = commands.CUSTOM_UNLOAD_ALL, params = { 200, 10, 200 } }
		widget:UnitCommand(7, 1, 3, engineCommands.INSERT, { 1, commands.CUSTOM_UNLOAD_ALL, 0, 200, 10, 200 }, {})
		widget:Update(0.1)
		assert.is_nil(shapes[1])
		assert.same({ 200, 10, 200 }, shapes[2])
		widget:Shutdown()
		assert.is_nil(shapes[2])
	end)

	it("treats the original position as a passenger only for single-unit unloads", function()
		local widget, _, queue, commands, _, _, _, _, passengers = loadWidget()
		queue[1] = { id = commands.CUSTOM_UNLOAD_ALL, params = { 128, 10, 100, 100, 10, 100 } }
		widget:UnitCommand(7, 1, 3, queue[1].id, queue[1].params, {})
		widget:Update(0.1)
		queue[1] = { id = commands.CUSTOM_UNLOAD_UNIT, params = { 128, 10, 100, 5, 100, 10, 100 } }
		widget:Update(0.1)
		assert.same({ false, 5 }, passengers)
	end)

	it("does not track engine unload commands", function()
		local widget, shapes, queue, _, commands = loadWidget()
		queue[1] = { id = commands.UNLOAD_UNIT, params = { 100, 10, 100 } }
		widget:UnitCommand(7, 1, 3, commands.UNLOAD_UNIT, queue[1].params, {})
		widget:Update(0.1)
		assert.is_nil(shapes[1])
	end)
end)
