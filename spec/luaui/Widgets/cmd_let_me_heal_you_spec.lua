local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Let me heal you", function()
	local cmd = { INSERT = 1, MOVE = 10, GUARD = 25, REPAIR = 40, RECLAIM = 90, OPT_INTERNAL = 8 }
	local builder, guard = 11, 12
	local widget ---@type table<string, any>
	local teams ---@type table<integer, integer>
	local commands ---@type table<integer, number[]>
	local orders ---@type table[]
	local guardX, speed, spectating, blocked

	before_each(function()
		widget, orders = {}, {}
		teams = { [builder] = 0, [guard] = 0 }
		commands = { [builder] = { cmd.REPAIR, 0, 7, guard }, [guard] = { cmd.GUARD, 0, 42, builder } }
		guardX, speed, spectating, blocked = 190, 1, false, false
		local env = SpecEnv.new({
			widget = widget,
			CMD = cmd,
			Game = { maxUnits = 32000 },
			CMDTYPE = {
				ICON_UNIT = 1,
				ICON_UNIT_OR_AREA = 2,
				ICON_UNIT_FEATURE_OR_AREA = 3,
				ICON_UNIT_OR_MAP = 4,
				ICON_UNIT_OR_RECTANGLE = 5,
			},
			UnitDefs = { [1] = { isMobileBuilder = true }, [2] = {} },
			Spring = {
				GetLocalTeamID = function()
					return 0
				end,
				GetSpectatingState = function()
					return spectating
				end,
				GetUnitTeam = function(id)
					return teams[id]
				end,
				GetUnitCurrentCommand = function(id)
					return unpack(commands[id])
				end,
				FindUnitCmdDesc = function(_, id)
					return id
				end,
				GetUnitCmdDescs = function(_, index)
					local types = { [cmd.REPAIR] = 2, [cmd.RECLAIM] = 3, [101] = 1 }
					return { { type = types[index] or 0 } }
				end,
				GetUnitDefID = function(id)
					return id == builder and 1 or 2
				end,
				GetUnitPosition = function(id)
					return id == builder and 0 or guardX, 0, 10
				end,
				GetUnitVelocity = function(id)
					return id == builder and 1 or speed, 0, 0
				end,
				GetUnitEffectiveBuildRange = function()
					return 145
				end,
				GetUnitBuildeeRadius = function()
					return 15
				end,
				GetGroundHeight = function()
					return 3
				end,
				TestMoveOrder = function()
					return not blocked
				end,
				GiveOrderToUnit = function(...)
					orders[#orders + 1] = { ... }
				end,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/cmd_let_me_heal_you.lua")
	end)

	local function repair()
		widget:UnitCommand(builder, 1, 0, cmd.REPAIR, { guard })
	end

	it("inserts one short move before the existing guard tag when the guard starts moving away", function()
		repair()
		speed = -1
		widget:GameFrame(5)
		assert.same({}, orders)
		speed = 1
		widget:GameFrame(10)
		widget:GameFrame(15)
		assert.same({ { guard, cmd.INSERT, { 42, cmd.MOVE, cmd.OPT_INTERNAL, 144, 3, 10 }, 0 } }, orders)
	end)

	it("helps the builder reclaim the unit guarding it", function()
		commands[builder] = { cmd.RECLAIM, 0, 7, guard }
		widget:UnitCommand(builder, 1, 0, cmd.RECLAIM, { guard })
		widget:GameFrame(5)
		assert.same({ { guard, cmd.INSERT, { 42, cmd.MOVE, cmd.OPT_INTERNAL, 144, 3, 10 }, 0 } }, orders)
	end)

	it("recognizes reclaim inserted ahead of the current order without changing its parameters", function()
		local params = { 0, cmd.RECLAIM, 0, guard }
		widget:UnitCommand(builder, 1, 0, cmd.INSERT, params)
		commands[builder] = { cmd.RECLAIM, 0, 8, guard }
		widget:GameFrame(5)
		assert.same({ 0, cmd.RECLAIM, 0, guard }, params)
		assert.same({ { guard, cmd.INSERT, { 42, cmd.MOVE, cmd.OPT_INTERNAL, 144, 3, 10 }, 0 } }, orders)
	end)

	it("accepts a reclaim target with area context but ignores area coordinates and features", function()
		commands[builder] = { cmd.RECLAIM, 0, 7, guard, 0, 10, 250 }
		widget:UnitCommand(builder, 1, 0, cmd.RECLAIM, { guard, 0, 10, 250 })
		widget:GameFrame(5)
		widget:UnitCommand(builder, 1, 0, cmd.RECLAIM, { 32000 + guard, 100, 0, 10, 250 })
		widget:GameFrame(10)
		assert.same({}, orders)

		commands[builder] = { cmd.RECLAIM, 0, 8, guard, 100, 0, 10, 250 }
		widget:UnitCommand(builder, 1, 0, cmd.RECLAIM, { guard, 100, 0, 10, 250 })
		widget:GameFrame(15)
		assert.same({ { guard, cmd.INSERT, { 42, cmd.MOVE, cmd.OPT_INTERNAL, 144, 3, 10 }, 0 } }, orders)
	end)

	it("uses the unit target type even for a custom command", function()
		commands[builder] = { 101, 0, 7, guard }
		widget:UnitCommand(builder, 1, 0, 101, { guard })
		widget:GameFrame(5)
		assert.same({ { guard, cmd.INSERT, { 42, cmd.MOVE, cmd.OPT_INTERNAL, 144, 3, 10 }, 0 } }, orders)
	end)

	it("does not mistake a numeric setting for a target ID", function()
		commands[builder] = { 102, 0, 7, guard }
		widget:UnitCommand(builder, 1, 0, 102, { guard })
		widget:GameFrame(5)
		assert.same({}, orders)
	end)

	it("leaves a guard already inside repair range alone", function()
		guardX = 160
		repair()
		widget:GameFrame(5)
		assert.same({}, orders)
	end)

	it("forgets a repair that was replaced before the check", function()
		repair()
		commands[builder] = { cmd.MOVE, 0, 8, 200, 0, 0 }
		widget:GameFrame(5)
		commands[builder] = { cmd.REPAIR, 0, 9, guard }
		widget:GameFrame(10)
		assert.same({}, orders)
	end)

	it("does not send the guard to an obstructed position", function()
		blocked = true
		repair()
		widget:GameFrame(5)
		assert.same({}, orders)
	end)

	it("waits until the guard starts matching the builder's movement within guard range", function()
		guardX = 250
		repair()
		widget:GameFrame(5)
		assert.same({}, orders)
		guardX = 180
		widget:GameFrame(10)
		assert.same({ { guard, cmd.INSERT, { 42, cmd.MOVE, cmd.OPT_INTERNAL, 144, 3, 10 }, 0 } }, orders)
	end)

	it("respects a new order on the guard", function()
		repair()
		commands[guard] = { cmd.GUARD, 0, 43, 99 }
		widget:GameFrame(5)
		assert.same({}, orders)
	end)

	it("ignores an area repair whose x coordinate matches a unit ID", function()
		widget:UnitCommand(builder, 1, 0, cmd.REPAIR, { guard, 0, 0, 200 })
		widget:GameFrame(5)
		assert.same({}, orders)
	end)

	it("does not order a guard transferred to another team", function()
		repair()
		teams[guard] = 1
		widget:GameFrame(5)
		assert.same({}, orders)
	end)

	it("stops issuing orders when spectating", function()
		repair()
		spectating = true
		widget:GameFrame(5)
		assert.same({}, orders)
	end)
end)
