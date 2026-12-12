local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local GADGET_PATH = "luarules/gadgets/unit_xmas.lua"
local ARMCOM_DEF_ID = 1
local ARMCOM_WRECK_DEF_ID = 10
local XMAS_WRECK_DEF_ID = 11
local OTHER_WRECK_DEF_ID = 12

local function loadGadget(world)
	local nextFeatureID = 100
	local registered = {}

	local env = SpecEnv.new({
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
		},
		BAR = {
			Utilities = {
				Gametype = {
					GetCurrentHolidays = function()
						return { xmas = true }
					end,
				},
			},
		},
		Game = {
			mapSizeX = 4096,
			mapSizeZ = 4096,
			mapName = "TestMap",
		},
		UnitDefs = {
			[ARMCOM_DEF_ID] = {
				name = "armcom",
				corpse = "armcom_dead",
				mass = 5000,
				radius = 25,
				metalCost = 2700,
				energyCost = 26000,
				modCategories = {},
				customParams = { iscommander = true },
			},
		},
		FeatureDefNames = {
			armcom_dead = { id = ARMCOM_WRECK_DEF_ID },
			xmascomwreck = { id = XMAS_WRECK_DEF_ID },
		},
		GG = {
			Zombies = {
				RegisterFeature = function(featureID, sourceID)
					local feature = world.features[featureID]
					registered[#registered + 1] = {
						featureID = featureID,
						sourceID = sourceID,
						defID = feature and feature.defID,
						resurrect = feature and feature.resurrect,
						facing = feature and feature.facing,
						rulesParams = feature and feature.rulesParams and table.copy(feature.rulesParams) or nil,
					}
				end,
			},
		},
		Spring = {
			GetTeamList = function()
				return {}
			end,
			GetGaiaTeamID = function()
				return 0
			end,
			GetFeatureDefID = function(featureID)
				local feature = world.features[featureID]
				return feature and feature.defID
			end,
			GetFeaturePosition = function(featureID)
				local f = world.features[featureID]
				return f.x, f.y, f.z
			end,
			GetFeatureRotation = function()
				return 0.1, 0.2, 0.3
			end,
			GetFeatureDirection = function()
				return 0, 0, 1, 1, 0, 0
			end,
			GetFeatureHeading = function(featureID)
				return world.features[featureID].heading
			end,
			GetFeatureTeam = function(featureID)
				return world.features[featureID].teamID
			end,
			GetFeatureResurrect = function(featureID)
				local f = world.features[featureID]
				return f.resurrect, f.facing
			end,
			GetFeatureRulesParams = function(featureID)
				return world.features[featureID].rulesParams
			end,
			DestroyFeature = function(featureID)
				world.features[featureID] = nil
			end,
			CreateFeature = function(defID, x, y, z, heading, teamID)
				nextFeatureID = nextFeatureID + 1
				world.features[nextFeatureID] = {
					defID = defID,
					x = x,
					y = y,
					z = z,
					heading = heading,
					teamID = teamID,
					resurrect = "",
					facing = 0,
					rulesParams = {},
				}
				return nextFeatureID
			end,
			SetFeatureRotation = function() end,
			SetFeatureDirection = function() end,
			SetFeatureResurrect = function(featureID, unitName, facing)
				local f = world.features[featureID]
				f.resurrect = unitName
				f.facing = facing
			end,
			SetFeatureRulesParam = function(featureID, name, value)
				world.features[featureID].rulesParams[name] = value
			end,
		},
	})
	env.require = function() end
	env.table.copy = function(t)
		local out = {}
		for k, v in pairs(t) do
			out[k] = v
		end
		return out
	end
	SpecEnv.include(env, GADGET_PATH)
	return env.gadget, registered
end

describe("unit_xmas", function()
	it(
		"swaps commander wreck to xmascomwreck, preserves resurrect/rulesParams, and notifies GG.Zombies after",
		function()
			local world = {
				features = {
					[50] = {
						defID = ARMCOM_WRECK_DEF_ID,
						x = 128,
						y = 10,
						z = 256,
						heading = 4096,
						teamID = 2,
						resurrect = "armcom",
						facing = 2,
						rulesParams = {
							previous_xp = 1.5,
							previous_firestate = 2,
						},
					},
				},
			}

			local gadget, registered = loadGadget(world)
			gadget:FeatureCreated(50, 0, 777)

			assert.is_nil(world.features[50])
			assert.equal(1, #registered)

			local entry = registered[1] ---@type table
			assert.is_not_nil(entry)
			assert.equal(777, entry.sourceID)
			assert.equal(XMAS_WRECK_DEF_ID, entry.defID)
			assert.equal("armcom", entry.resurrect)
			assert.equal(2, entry.facing)
			assert.equal(1.5, entry.rulesParams["previous_xp"])
			assert.equal(2, entry.rulesParams["previous_firestate"])
		end
	)

	it("leaves non-commander wrecks untouched", function()
		local world = {
			features = {
				[51] = {
					defID = OTHER_WRECK_DEF_ID,
					x = 64,
					y = 0,
					z = 64,
					heading = 0,
					teamID = 1,
					resurrect = "armpw",
					facing = 0,
					rulesParams = {},
				},
			},
		}

		local gadget, registered = loadGadget(world)
		gadget:FeatureCreated(51, 0, 888)

		assert.is_not_nil(world.features[51])
		assert.equal(0, #registered)
	end)
end)
