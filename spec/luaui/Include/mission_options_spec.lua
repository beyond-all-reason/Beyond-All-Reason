local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local base64 = require("common/luaUtilities/base64")

local modOptions = {}

local env = SpecEnv.new({
	Spring = {
		GetModOptions = function()
			return modOptions
		end,
	},
})

local missionOptions = SpecEnv.include(env, "luaui/Include/mission_options.lua")

local function setMissionOptions(json)
	modOptions.missionoptions = json and base64.Encode(VFS.ZlibCompress(json)) or nil
end

describe("mission options", function()
	after_each(function()
		modOptions = {}
	end)

	describe("IsStartUnitSpawnDisabled", function()
		it("retains normal scenario commanders unless a unit loadout replaces them", function()
			modOptions.scenariooptions = base64.Encode('{"scenarioid":"dguntestscenario"}')
			assert.is_false(missionOptions.IsStartUnitSpawnDisabled())
			modOptions.scenariooptions = base64.Encode('{"unitloadout":[{"name":"armcom"}]}')
			assert.is_true(missionOptions.IsStartUnitSpawnDisabled())
		end)

		it("is true when the mission disables the spawn", function()
			setMissionOptions([[{"disableInitialCommanderSpawn":true}]])

			assert.is_true(missionOptions.IsStartUnitSpawnDisabled())
		end)

		it("is true when the mission places units itself", function()
			setMissionOptions([[{"unitloadout":[{"name":"armcom","x":1,"z":1}]}]])

			assert.is_true(missionOptions.IsStartUnitSpawnDisabled())
		end)

		it("is false for an empty loadout", function()
			setMissionOptions([[{"unitloadout":[]}]])

			assert.is_false(missionOptions.IsStartUnitSpawnDisabled())
		end)

		it("is false without the modoption", function()
			assert.is_false(missionOptions.IsStartUnitSpawnDisabled())
			modOptions.missionoptions = ""
			assert.is_false(missionOptions.IsStartUnitSpawnDisabled())
		end)

		it("is false for a payload that does not decode", function()
			modOptions.missionoptions = "not a payload"

			assert.is_false(missionOptions.IsStartUnitSpawnDisabled())
		end)
	end)

	describe("IsFactionPickerDisabled", function()
		it("is true when the mission fixes the faction", function()
			setMissionOptions([[{"disableFactionPicker":true}]])

			assert.is_true(missionOptions.IsFactionPickerDisabled())
		end)

		it("is false for an unrelated payload", function()
			setMissionOptions([[{"disableInitialCommanderSpawn":true}]])

			assert.is_false(missionOptions.IsFactionPickerDisabled())
		end)

		it("is false without the modoption", function()
			assert.is_false(missionOptions.IsFactionPickerDisabled())
		end)
	end)
end)
