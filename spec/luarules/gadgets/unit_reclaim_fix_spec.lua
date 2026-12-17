local SpecEnv = VFS.Include("spec/support/spec_env.lua")

-- One builder with reclaim speed 60, so the extra step is 4.6 / reclaim time (4.0 with the reworks).
-- Each feature's live resources come from `resources`; its def plays no part.
---@param resources table<integer, { metal: number, energy: number?, time: number }>
---@param reworks boolean?
local function load(resources, reworks)
	local reclaimed = {}
	local env = SpecEnv.new({
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
		},
		GG = { AccumulateFeatureBuildStep = function() end },
		Game = { gameSpeed = 30 },
		UnitDefs = { { reclaimSpeed = 60 } },
		Spring = {
			GetModOptions = function()
				return { proposed_unit_reworks = reworks == true }
			end,
			GetUnitDefID = function()
				return 1
			end,
			GetFeatureResources = function(featureID)
				local r = resources[featureID]
				return r.metal, r.metal, r.energy or 0, r.energy or 0, 1, r.time
			end,
			SetFeatureReclaim = function(featureID, left)
				reclaimed[featureID] = left
			end,
			GetFeaturePosition = function() end,
		},
	})
	SpecEnv.include(env, "luarules/gadgets/unit_reclaim_fix.lua")
	local function step(featureID)
		env.gadget:AllowFeatureBuildStep(11, 0, featureID, 1, -0.01)
	end
	return step, reclaimed
end

describe("Reclaim Fix", function()
	it("reclaims by the feature's own reclaim time", function()
		local step, reclaimed = load({ [5] = { metal = 40, time = 50 }, [6] = { metal = 40, time = 100 } })

		step(5)
		step(6)

		assert.is_near(1 - 4.6 / 50, reclaimed[5], 1e-6)
		assert.is_near(1 - 4.6 / 100, reclaimed[6], 1e-6)
	end)

	it("counts energy as a resource too", function()
		local step, reclaimed = load({ [5] = { metal = 0, energy = 30, time = 50 } })

		step(5)

		assert.is_near(1 - 4.6 / 50, reclaimed[5], 1e-6)
	end)

	it("leaves a feature worth nothing, or with no reclaim time, alone", function()
		local step, reclaimed = load({ [5] = { metal = 0, time = 50 }, [6] = { metal = 40, time = 0 } })

		step(5)
		step(6)

		assert.is_nil(reclaimed[5])
		assert.is_nil(reclaimed[6])
	end)

	it("uses the reworked step under proposed_unit_reworks", function()
		local step, reclaimed = load({ [5] = { metal = 40, time = 50 } }, true)

		step(5)

		assert.is_near(1 - 4.0 / 50, reclaimed[5], 1e-6)
	end)
end)
