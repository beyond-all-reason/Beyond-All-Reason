local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local CMD = { STOP = 0, WAIT = 5, MOVE = 10, FIRE_STATE = 45, STOCKPILE = 100, TRAJECTORY = 120, IDLEMODE = 145 }
local GameCMD = { WANT_CLOAK = 37382, PRIORITY = 34571, AREA_MEX = 30100 }

local env = SpecEnv.new({ CMD = CMD, GameCMD = GameCMD })

local function loadStateCommands()
	return SpecEnv.include(env, "common/stateCommandIDs.lua")
end

describe("common.stateCommandIDs", function()
	it("holds the engine's and the game's state commands and skips the unknown ones", function()
		assert.are.same({
			[CMD.FIRE_STATE] = true,
			[CMD.TRAJECTORY] = true,
			[CMD.IDLEMODE] = true,
			[GameCMD.WANT_CLOAK] = true,
			[GameCMD.PRIORITY] = true,
		}, loadStateCommands())
	end)

	it("gives every include its own table", function()
		assert.are_not.equal(loadStateCommands(), loadStateCommands())
	end)
end)
