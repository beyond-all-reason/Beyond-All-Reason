local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local STOP, REMOVE = 0, 2
local MOVE, FIGHT, GUARD, REPAIR, RECLAIM, RESURRECT, CAPTURE = 10, 16, 25, 40, 90, 125, 130
local INTERNAL = 8

describe("Command Queue Manager", function()
	---@type any, any, any
	local skip, queue, sent

	before_each(function()
		sent = {}
		local widget = {}
		local env = SpecEnv.new({
			widget = widget,
			WG = {},
			CMD = {
				STOP = STOP,
				REMOVE = REMOVE,
				MOVE = MOVE,
				PATROL = 15,
				FIGHT = FIGHT,
				GUARD = GUARD,
				REPAIR = REPAIR,
				RECLAIM = RECLAIM,
				RESURRECT = RESURRECT,
				CAPTURE = CAPTURE,
				OPT_INTERNAL = INTERNAL,
			},
			math = {
				bit_and = function(a, b)
					return math.floor(a / b) % 2 * b
				end,
			},
			widgetHandler = {
				AddAction = function(_, name, func)
					if name == "command_skip_current" then
						skip = func
					end
				end,
			},
			Spring = {
				GetGameFrame = function()
					return 100
				end,
				GetSelectedUnits = function()
					return { 1 }
				end,
				GetUnitCommandCount = function()
					return #queue
				end,
				GetUnitCommands = function()
					return {}
				end,
				GetUnitCurrentCommand = function(_, index)
					local cmd = queue[index]
					if cmd then
						return cmd[1], cmd.internal and INTERNAL or 0, index, unpack(cmd, 2)
					end
				end,
				GiveOrderToUnit = function(_, id, params)
					sent[#sent + 1] = { id, params }
				end,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/cmd_commandq_manager.lua")
		widget:Initialize()
	end)

	it("skips an area resurrect together with its current target", function()
		queue = { { RESURRECT, 7, 1, 2, 3, 300, internal = true }, { RESURRECT, 1, 2, 3, 300 }, { MOVE, 1, 2, 3 } }
		skip()
		assert.same({ { REMOVE, { 2, 1 } } }, sent)
	end)

	it("skips an area capture together with its current target, and stops when nothing is left", function()
		queue = { { CAPTURE, 7, internal = true }, { CAPTURE, 1, 2, 3, 300 } }
		skip()
		assert.same({ { REMOVE, { 2, 1 } }, { STOP, {} } }, sent)
	end)

	it("still skips a fight with the reclaim it made", function()
		queue = { { RECLAIM, 7, 1, 2, 3, 300, internal = true }, { FIGHT, 1, 2, 3 }, { MOVE, 1, 2, 3 } }
		skip()
		assert.same({ { REMOVE, { 2, 1 } } }, sent)
	end)

	it("leaves the next area order when an area order has no target in front of it", function()
		queue = { { RECLAIM, 1, 2, 3, 300 }, { RECLAIM, 5, 6, 7, 300 } }
		skip()
		assert.same({ { REMOVE, { 1 } } }, sent)
	end)
end)
