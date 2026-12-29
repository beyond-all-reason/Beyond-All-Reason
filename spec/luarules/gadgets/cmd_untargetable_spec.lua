local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local CMD_ATTACK, CMD_MANUALFIRE = 20, 105

local function always(value)
	return function()
		return value
	end
end

describe("untargetable units", function()
	local env ---@type table
	local registered ---@type table<integer, boolean?>
	local lists ---@type boolean the handler calls AllowCommand

	before_each(function()
		registered, lists = {}, false
		env = SpecEnv.new({
			gadget = {},
			gadgetHandler = { -- a name that the real one does not have is an error here too
				IsSyncedCode = always(true),
				RegisterAllowCommand = function(_, cmdID)
					registered[cmdID] = true
				end,
				DeregisterAllowCommand = function(_, cmdID)
					registered[cmdID] = nil
				end,
				UpdateCallIn = function()
					lists = true
				end,
				RemoveCallIn = function()
					lists = false
				end,
			},
			CMD = { ATTACK = CMD_ATTACK, MANUALFIRE = CMD_MANUALFIRE, MOVE = 10, REMOVE = 2 },
			SendToUnsynced = function() end,
			Spring = {
				ValidUnitID = always(true),
				GetUnitTeam = always(0),
				GetUnitAllyTeam = always(0),
				GetUnitNeutral = always(false),
				SetUnitNeutral = function() end,
				GetAllyTeamList = always({}),
				GetAllUnits = always({}),
			},
		})
		SpecEnv.include(env, "luarules/gadgets/cmd_untargetable.lua")
		env.gadget:Initialize()
	end)

	it("have their attack orders checked until the last one is gone", function()
		env.GG.SetUnitUntargetable(1, true)
		env.GG.SetUnitUntargetable(2, true)
		assert.same({ [CMD_ATTACK] = true, [CMD_MANUALFIRE] = true }, registered)
		assert.is_true(lists)
		assert.is_false(env.gadget:AllowCommand(5, 1, 0, CMD_ATTACK, { 1 }))

		env.GG.SetUnitUntargetable(1, false)
		assert.is_true(lists)
		env.gadget:UnitDestroyed(2, 1, 0)
		assert.same({}, registered)
		assert.is_false(lists)
		assert.is_nil(env.gadget.AllowCommand)
	end)
end)
