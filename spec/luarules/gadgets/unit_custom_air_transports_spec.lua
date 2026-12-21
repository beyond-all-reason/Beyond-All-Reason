local SpecEnv = VFS.Include("spec/support/spec_env.lua")
local GameCMD = VFS.Include("modules/customcommands.lua").GameCMD

describe("Tractor beam transport orders", function()
	it("keeps the next pickup queued while the previous passenger is being lowered", function()
		local queue = { { id = GameCMD.TRANSPORT_LOAD_UNIT, params = { 20 } } }
		local rules = { transporterSeats = 1, transporterUsedSeats = 1, canLoad = 0, canUnload = 1 }
		local env = SpecEnv.new({
			gadget = {},
			gadgetHandler = {
				RegisterAllowCommand = function() end,
				IsSyncedCode = function()
					return true
				end,
			},
			Game = { mapSizeX = 512, mapSizeZ = 512, Commands = {} },
			GameCMD = GameCMD,
			CMD = {
				FIRE_STATE = 45,
				MOVE_STATE = 50,
				REPEAT = 115,
				ONOFF = 85,
				CLOAK = 95,
				TRAJECTORY = 120,
				IDLEMODE = 145,
			},
			UnitDefs = { { canFly = true, isTransport = true, customParams = {}, speed = 100 } },
			Spring = {
				MoveCtrl = {},
				GetAllUnits = function()
					return {}
				end,
				GetAllyTeamList = function()
					return { 0 }
				end,
				SetCustomCommandDrawData = function() end,
				SetGameRulesParam = function() end,
				GetGameRulesParam = function() end,
				GetModOptions = function()
					return { beta_tractorbeam = true }
				end,
				GetCOBScriptID = function()
					return 1
				end,
				GetUnitAllyTeam = function()
					return 0
				end,
				GetUnitRulesParam = function(_, key)
					return rules[key]
				end,
				GetUnitCommands = function()
					return queue
				end,
				GetUnitPosition = function()
					return 0, 0, 0
				end,
				UnitFinishCommand = function()
					table.remove(queue, 1)
				end,
			},
		})
		SpecEnv.include(env, "common/upgets/api_custom_air_transports.lua")
		SpecEnv.include(env, "luarules/gadgets/unit_custom_air_transports.lua")
		local gadget = env.gadget
		gadget:Initialize()
		gadget:UnitCreated(10, 1, 0)
		local used, remove = gadget:CommandFallback(10, 1, 0, queue[1].id, queue[1].params, {}, 1)
		assert.is_true(used)
		assert.is_false(remove)
		assert.same({ { id = GameCMD.TRANSPORT_LOAD_UNIT, params = { 20 } } }, queue)
	end)
end)
