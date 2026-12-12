local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local MissionSpecEnv = require("mission_api.spec_helper")

---@type table[] every Set* call on a feature, in order
local calls

local function record(name)
	return function(...)
		calls[#calls + 1] = { name, ... }
	end
end

local env = MissionSpecEnv.new({
	Game = { squareSize = 8, footprintScale = 2 },
	Spring = {
		GetGroundHeight = function()
			return 0
		end,
		GetHeadingFromFacing = function()
			return 0
		end,
		GetFacingFromHeading = function()
			return 0
		end,
		CreateFeature = function()
			return 7
		end,
		-- The def's own values: 20 metal, 0 energy, 60 reclaim time, untouched
		GetFeatureResources = function()
			return 20, 20, 0, 0, 1, 60
		end,
		SetFeatureResources = record("SetFeatureResources"),
		SetFeatureResurrect = record("SetFeatureResurrect"),
	},
	Engine = { FeatureSupport = { headingFromVectorBug = true } },
})
env.SendToUnsynced = function() end
env.UnitDefs = { { name = "armwar", corpse = "armwar_dead" } }
env.UnitDefNames = {}
env.FeatureDefNames = { armwar_dead = { id = 1 }, rock = { id = 2 } }
env.BAR = { Utilities = MissionSpecEnv.include(env, "common/springUtilities/facingFunctions.lua") }

MissionApiBuilder.new():Install(env)
env.GG.UseFeatureOwnResources = record("UseFeatureOwnResources")

local loadout = MissionSpecEnv.include(env, "luarules/mission_api/loadout.lua")

local function spawn(fields)
	local feature = { featureDefName = "rock", position = { x = 100, z = 100 } }
	for key, value in pairs(fields) do
		feature[key] = value
	end
	loadout.SpawnFeatureLoadout({ feature })
end

local function callsOf(name)
	local found = {}
	for _, call in ipairs(calls) do
		if call[1] == name then
			found[#found + 1] = call
		end
	end
	return found
end

describe("mission_api.loadout feature stats", function()
	before_each(function()
		calls = {}
	end)

	it("leaves a feature without stats of its own as its def made it", function()
		spawn({})

		assert.are.same({}, calls)
	end)

	it("sets resources, keeping the def's for those left out, as the feature's totals too", function()
		spawn({ metal = 300, reclaimTime = 900 })

		assert.are.same({ { "SetFeatureResources", 7, 300, 0, 900, 1, 300, 0 } }, callsOf("SetFeatureResources"))
		assert.are.same({ { "UseFeatureOwnResources", 7 } }, callsOf("UseFeatureOwnResources"))
	end)

	it("keeps the corpse's unit as the resurrect target", function()
		loadout.SpawnFeatureLoadout({ { featureDefName = "armwar_dead", position = { x = 0, z = 0 }, metal = 5 } })

		assert.are.equal("armwar", callsOf("SetFeatureResurrect")[1][3])
	end)
end)
