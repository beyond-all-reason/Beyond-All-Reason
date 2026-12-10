local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local function fixture()
	local queue, shapes, padPassengers = {}, {}, {}
	local frame, nextShape, tractor, los = 0, 0, true, 112
	local testedPositions = {}
	local env = SpecEnv.new({
		widget = {},
		widgetHandler = {
			actionHandler = { AddAction = function() end, RemoveAction = function() end },
			RemoveWidget = function() end,
		},
		includes = {
			["luaui/Include/transport_ui.lua"] = {
				commandMode = function()
					return nil
				end,
				settingOn = function()
					return true
				end,
				tractorTransports = function(_, units)
					return units
				end,
			},
		},
		Game = { squareSize = 8, mapSizeX = 1024, mapSizeZ = 1024 },
		GameCMD = {
			TRANSPORT_AREA_LOAD = 39751,
			TRANSPORT_LOAD_UNIT = 39752,
			TRANSPORT_LOAD_WAIT = 39753,
			TRANSPORT_UNLOAD_UNIT = 39754,
			TRANSPORT_UNLOAD_ALL = 39755,
		},
		CMD = { UNLOAD_UNIT = 81, UNLOAD_UNITS = 80, INSERT = 1 },
		UnitDefs = {
			{ speed = 100, radius = 20, xsize = 4, zsize = 4 },
			{ speed = 0, radius = 20, xsize = 8, zsize = 8 },
			{ speed = 30, radius = 10, xsize = 2, zsize = 2 },
			{ speed = 0, radius = 40, xsize = 10, zsize = 10, isBuilding = true, customParams = {}, name = "factory" },
		},
		WG = {
			TransportAPI = {
				IsTractorTransport = function()
					return tractor
				end,
				GetUnloadPadType = function(_, passenger)
					padPassengers[#padPassengers + 1] = passenger or false
					return 2
				end,
			},
			DrawUnitShapeGL4 = function(defID, x, y, z, rot, _, _, _, _, id)
				if not id then
					nextShape = nextShape + 1
					id = nextShape
				end
				shapes[id] = { defID, x, y, z, rot }
				return id
			end,
			StopDrawUnitShapeGL4 = function(id)
				shapes[id] = nil
			end,
		},
		Spring = {
			GetModOptions = function()
				return { beta_tractorbeam = true }
			end,
			GetSelectedUnits = function()
				return { 7 }
			end,
			GetUnitCommands = function()
				return queue
			end,
			GetUnitIsTransporting = function()
				return { 5 }
			end,
			GetUnitDefID = function(id)
				return id == 7 and 1 or 3
			end,
			GetUnitPosition = function()
				return 0, 10, 0
			end,
			GetUnitHeading = function()
				return 0
			end,
			GetUnitSensorRadius = function()
				return los
			end,
			GetGameFrame = function()
				return 0
			end,
			Pos2BuildPos = function(_, x, y, z)
				return x, y, z
			end,
			TestBuildOrder = function(_, x, _, z)
				testedPositions[#testedPositions + 1] = { x, z }
				return 0
			end,
			GetGroundHeight = function()
				return 10
			end,
			GetMyTeamID = function()
				return 3
			end,
			GetMouseState = function()
				return 0, 0, false, false, false
			end,
			GetSpectatingState = function()
				return false
			end,
			GetDrawFrame = function()
				frame = frame + 15
				return frame
			end,
			GetTimer = function()
				return frame
			end,
			DiffTimers = function(a, b)
				return a - b
			end,
		},
	})
	SpecEnv.include(env, "luaui/Widgets/cmd_unload_snap.lua")
	env.widget:Initialize()
	return env.widget,
		queue,
		shapes,
		padPassengers,
		function(value)
			tractor = value
		end,
		testedPositions,
		function(value)
			los = value
		end
end

describe("unload snap queued previews", function()
	it("discovers custom queued orders without an inner UnitCommand event and follows replacements", function()
		local widget, queue, shapes = fixture()
		queue[1] = { id = 39754, params = { 100, 10, 100, 5 } }
		widget:Update()
		assert.same({ 3, 100, 10, 100, math.atan2(100, 100) }, shapes[1])
		queue[1] = { id = 39754, params = { 200, 10, 200, 5, 0, 100, 10, 100 } }
		widget:Update()
		assert.same({ 3, 200, 10, 200, math.atan2(200, 200) }, shapes[1])
		queue[1] = nil
		widget:Update()
		assert.is_nil(shapes[1])
	end)

	it("does not mistake an unload-all search center for a passenger", function()
		local widget, queue, _, passengers = fixture()
		queue[1] = { id = 39755, params = { 128, 10, 100, 100, 10, 100 } }
		widget:Update()
		assert.same({ false }, passengers)
	end)

	it("shows engine unload orders for ordinary transports", function()
		local widget, queue, shapes, _, setTractor = fixture()
		setTractor(false)
		queue[1] = { id = 81, params = { 100, 10, 100, 5 } }
		widget:Update()
		assert.same({ 3, 100, 10, 100, math.atan2(100, 100) }, shapes[1])
		widget:Shutdown()
		assert.is_nil(shapes[1])
	end)

	it("limits preview searches to LOS minus the largest real structure footprint", function()
		local widget, _, _, _, _, positions, setLos = fixture()
		assert.is_false(widget:UnitCommandNotify(7, 80, { 200, 10, 200 }, { coded = 0, shift = false }))
		assert.equal(13, #positions)
		for i = 1, #positions do
			local position = positions[i]
			assert.is_true((position[1] - 200) ^ 2 + (position[2] - 200) ^ 2 <= 32 ^ 2)
		end
		setLos(95)
		assert.is_false(widget:UnitCommandNotify(7, 80, { 300, 10, 300 }, { coded = 0, shift = false }))
		assert.equal(13, #positions)
	end)
end)
