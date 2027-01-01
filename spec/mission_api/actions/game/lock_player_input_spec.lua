local Builders = VFS.Include("spec/builders/index.lua")
local MissionSpecEnv = require("mission_api.spec_helper")

local env = MissionSpecEnv.new()

Builders.MissionApi.new():Install()

local lockAction = MissionSpecEnv.include(env, "luarules/mission_api/actions/game/lock_player_input.lua")[1]
local unlockAction = MissionSpecEnv.include(env, "luarules/mission_api/actions/game/unlock_player_input.lua")[1]
local summarizeSchema = require("mission_api.schema_spec_helper")

describe("mission_api.actions.lock_player_input", function()
	---@type string[]
	local calls

	before_each(function()
		calls = {}
		Builders.MissionApi
			.new()
			:WithModule("InputLock", {
				Lock = function(source)
					calls[#calls + 1] = "lock " .. source
				end,
				Unlock = function(source)
					calls[#calls + 1] = "unlock " .. source
				end,
			})
			:Install()
	end)

	it("declares both actions without parameters", function()
		assert.are.same({ type = "LockPlayerInput" }, summarizeSchema(lockAction))
		assert.are.same({ type = "UnlockPlayerInput" }, summarizeSchema(unlockAction))
	end)

	it("holds and lets go of the mission's own lock", function()
		lockAction.actionFunction()
		unlockAction.actionFunction()
		assert.are.same({ "lock mission", "unlock mission" }, calls)
	end)
end)
