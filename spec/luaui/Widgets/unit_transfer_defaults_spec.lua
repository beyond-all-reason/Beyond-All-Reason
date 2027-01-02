local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Unit defaults on transfer", function()
	local fighter, bot = 1, 2
	local fly, moveState = 145, 50

	local function transferOrders(path)
		local widget, orders = {}, {}
		local env = SpecEnv.new({
			widget = widget,
			CMD = { MOVE_STATE = moveState },
			UnitDefs = {
				[fighter] = { isAirUnit = true, customParams = { fighter = true } },
				[bot] = { customParams = {} },
			},
			Spring = {
				GetLocalTeamID = function()
					return 0
				end,
				GiveOrderToUnit = function(id, cmd, params)
					orders[#orders + 1] = { id, cmd, params[1] }
				end,
			},
		})
		SpecEnv.include(env, path)

		local function dispatch(callin, ...)
			if widget[callin] then
				widget[callin](widget, ...)
			end
		end

		local function transfer(id, defID, from, to)
			dispatch("MetaUnitRemoved", id, defID, from)
			dispatch("UnitTaken", id, defID, from, to)
			dispatch("MetaUnitAdded", id, defID, to)
			dispatch("UnitGiven", id, defID, to, from)
		end

		transfer(10, fighter, 1, 0)
		transfer(11, bot, 1, 0)
		transfer(10, fighter, 0, 1)
		transfer(11, bot, 0, 1)
		return orders
	end

	it("sets fly mode once for the received fighter", function()
		assert.same({ { 10, fly, 0 } }, transferOrders("luaui/Widgets/unit_set_fighters_fly.lua"))
	end)

	it("sets hold position once for the received ground unit", function()
		assert.same({ { 11, moveState, 0 } }, transferOrders("luaui/Widgets/unit_hold_position.lua"))
	end)
end)
