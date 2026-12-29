local MissionSpecEnv = require("mission_api.spec_helper")

describe("mission_api.input_lock", function()
	local inputLock ---@type table
	local param ---@type integer?

	before_each(function()
		param = nil
		local env = MissionSpecEnv.new()
		env.Spring.SetGameRulesParam = function(name, value)
			assert.are.equal("playerInputLock", name)
			param = value
		end
		inputLock = MissionSpecEnv.include(env, "luarules/mission_api/input_lock.lua")
	end)

	it("starts unlocked", function()
		assert.are.equal(0, param)
	end)

	it("locks until every source has let go", function()
		inputLock.Lock("mission")
		inputLock.Lock("cutscene")
		inputLock.Unlock("mission")
		assert.are.equal(1, param)
		inputLock.Unlock("cutscene")
		assert.are.equal(0, param)
	end)

	it("locks once for a source that locks twice", function()
		inputLock.Lock("mission")
		inputLock.Lock("mission")
		inputLock.Unlock("mission")
		assert.are.equal(0, param)
	end)

	it("leaves another source's lock alone", function()
		inputLock.Lock("cutscene")
		inputLock.Unlock("mission")
		assert.are.equal(1, param)
	end)
end)
