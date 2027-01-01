local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local ATTACK, REPAIR, RECLAIM, MOVE = 20, 40, 90, 10

describe("No Duplicate Orders", function()
	---@type any, any, any
	local widget, queues, sent

	before_each(function()
		widget, sent = {}, {}
		local env = SpecEnv.new({
			widget = widget,
			CMD = { ATTACK = ATTACK, REPAIR = REPAIR },
			Spring = {
				GetSelectedUnits = function()
					return { 1, 2 }
				end,
				GetUnitCommands = function(unitID)
					return queues[unitID]
				end,
				GetUnitCurrentCommand = function(unitID)
					local cmd = queues[unitID][1]
					if cmd then
						return cmd.id, 0, cmd.tag, unpack(cmd.params)
					end
				end,
				GiveOrderToUnit = function(unitID, id, params)
					sent[#sent + 1] = { unitID, id, params }
				end,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/cmd_no_duplicate_orders.lua")
	end)

	it("lets an attack through on the unit being reclaimed", function()
		queues = { { { id = RECLAIM, tag = 1, params = { 50 } } }, {} }
		assert.is_false(widget:CommandNotify(ATTACK, { 50 }, { coded = 16 }))
		assert.same({}, sent)
	end)

	it("still blocks the attack a unit already carries out, clearing the rest of its queue", function()
		queues = { { { id = ATTACK, tag = 1, params = { 50 } }, { id = MOVE, tag = 2, params = { 1, 2, 3 } } }, {} }
		assert.is_true(widget:CommandNotify(ATTACK, { 50 }, { coded = 16 }))
		assert.same({ { 1, MOVE, { 1, 2, 3 } }, { 2, ATTACK, { 50 } } }, sent)
	end)
end)
