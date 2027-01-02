local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Transport Factory Guard", function()
	local transport, factory, bot = 10, 20, 30
	local move, guard, remove = 10, 25, 2

	local function setupGuard(owned)
		local widget, orders = {}, {}
		local env = SpecEnv.new({
			widget = widget,
			WG = {},
			CMD = { MOVE = move, GUARD = guard, REMOVE = remove, LOAD_UNITS = 75, OPT_RIGHT = 16, OPT_SHIFT = 32 },
			GameCMD = { TRANSPORT_LOAD_UNIT = 34000 },
			Game = { footprintScale = 2 },
			UnitDefs = {
				[1] = {
					isTransport = true,
					transportMass = 2000,
					transportCapacity = 1,
					transportSize = 4,
					speed = 200,
				},
				[2] = { isFactory = true },
				[3] = { mass = 100, xsize = 2, speed = 30 },
			},
			math = {
				diag = function(x, y, z)
					return math.sqrt(x * x + y * y + z * z)
				end,
			},
			Spring = {
				GetSpectatingState = function()
					return false
				end,
				IsReplay = function()
					return false
				end,
				GetLocalTeamID = function()
					return 0
				end,
				GetTeamUnits = function()
					return owned and { transport, factory } or { factory }
				end,
				GetUnitDefID = function(id)
					return ({ [transport] = 1, [factory] = 2, [bot] = 3 })[id]
				end,
				AreTeamsAllied = function()
					return true
				end,
				GetUnitCurrentCommand = function(id, index)
					if id == transport then
						return guard, 0, 1, factory
					elseif id == bot then
						return move, 0, index, index == 1 and 200 or 1500, 0, 100
					end
				end,
				GetUnitCommandCount = function(id)
					return id == bot and 2 or 1
				end,
				GetUnitPosition = function(id)
					return id == bot and 150 or 100, 0, 100
				end,
				GetUnitIsTransporting = function()
					return {}
				end,
				GiveOrderToUnit = function(id, cmd, params)
					orders[#orders + 1] = { id, cmd, params }
				end,
			},
		})
		SpecEnv.include(env, "modules/transport/widgets/cmd_guard_transport_factory.lua")
		widget:Initialize()
		return widget, orders
	end

	it("dispatches a received transport already guarding the factory", function()
		local widget, orders = setupGuard(false)
		if widget.UnitGiven then
			widget:UnitGiven(transport, 1, 0, 1)
		end
		widget:UnitFromFactory(bot, 3, 0, factory, 2, false)
		assert.same(
			{ { transport, move, { 150, 0, 100 } }, { transport, guard, factory }, { bot, remove, { 1 } } },
			orders
		)
	end)

	it("leaves an allied factory's new transport under its owner's control", function()
		local widget, orders = setupGuard(false)
		widget:UnitFromFactory(transport, 1, 1, 40, 2, false)
		widget:UnitFromFactory(bot, 3, 0, factory, 2, false)
		assert.same({}, orders)
	end)

	it("stops dispatching a guard given to another team", function()
		local widget, orders = setupGuard(true)
		if widget.UnitTaken then
			widget:UnitTaken(transport, 1, 0, 1)
		end
		widget:UnitFromFactory(bot, 3, 0, factory, 2, false)
		assert.same({}, orders)
	end)
end)
