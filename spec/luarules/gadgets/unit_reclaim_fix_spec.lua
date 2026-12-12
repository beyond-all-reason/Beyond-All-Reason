local SpecEnv = VFS.Include("spec/support/spec_env.lua")

-- Feature 5 is of def 1 (20 metal, reclaim time 100), feature 6 of def 2 (worth nothing).
-- Both live features hold 40 metal and reclaim time 50, unless a spec sets their resources.
local FEATURE_DEF = { [5] = 1, [6] = 2 }

---@param options { reworks: boolean?, frame: integer?, rulesParams: table?, resources: table? }?
local function load(options)
	options = options or {}
	local reclaimed, resourceReads = {}, { count = 0 }
	local rulesParams = options.rulesParams or {}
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
		FeatureDefs = {
			{ metal = 20, energy = 0, reclaimTime = 100 },
			{ metal = 0, energy = 0, reclaimTime = 10 },
		},
		Spring = {
			GetModOptions = function()
				return { proposed_unit_reworks = options.reworks == true }
			end,
			GetGameFrame = function()
				return options.frame or 0
			end,
			GetAllFeatures = function()
				return { 5, 6 }
			end,
			GetUnitDefID = function()
				return 1
			end,
			GetFeatureResources = function(featureID)
				resourceReads.count = resourceReads.count + 1
				local r = (options.resources or {})[featureID] or { metal = 40, time = 50 }
				return r.metal, r.metal, 0, 0, 1, r.time
			end,
			GetFeatureRulesParam = function(featureID, key)
				return (rulesParams[featureID] or {})[key]
			end,
			SetFeatureRulesParam = function(featureID, key, value)
				rulesParams[featureID] = rulesParams[featureID] or {}
				rulesParams[featureID][key] = value
			end,
			SetFeatureReclaim = function(featureID, left)
				reclaimed[featureID] = left
			end,
			GetFeaturePosition = function() end,
		},
	})
	SpecEnv.include(env, "luarules/gadgets/unit_reclaim_fix.lua")
	env.gadget:Initialize()
	local function step(featureID)
		env.gadget:AllowFeatureBuildStep(11, 0, featureID, FEATURE_DEF[featureID], -0.01)
	end
	return env, step, reclaimed, resourceReads, rulesParams
end

describe("Reclaim Fix", function()
	it("reclaims by the def's time when the feature has no resources of its own", function()
		local _, step, reclaimed = load()

		step(5)

		assert.is_near(1 - 4.6 / 100, reclaimed[5], 1e-6)
	end)

	it("reclaims by the feature's own time once it is marked", function()
		local env, step, reclaimed, _, rulesParams = load()

		env.GG.UseFeatureOwnResources(5)
		step(5)

		assert.is_near(1 - 4.6 / 50, reclaimed[5], 1e-6)
		assert.are.equal(1, rulesParams[5].ownResources)
	end)

	it("leaves a def worth nothing alone, reading nothing from the engine", function()
		local _, step, reclaimed, resourceReads = load()

		step(6)

		assert.is_nil(reclaimed[6])
		assert.are.equal(0, resourceReads.count)
	end)

	it("reclaims a def worth nothing by its own resources once marked", function()
		local env, step, reclaimed = load()

		env.GG.UseFeatureOwnResources(6)
		step(6)

		assert.is_near(1 - 4.6 / 50, reclaimed[6], 1e-6)
	end)

	it("leaves a marked feature with no resources of its own alone", function()
		local env, step, reclaimed = load({ resources = { [5] = { metal = 0, time = 50 } } })

		env.GG.UseFeatureOwnResources(5)
		step(5)

		assert.is_nil(reclaimed[5])
	end)

	it("uses the reworked step under proposed_unit_reworks", function()
		local env, step, reclaimed = load({ reworks = true })

		step(5)
		env.GG.UseFeatureOwnResources(6)
		step(6)

		assert.is_near(1 - 4.0 / 100, reclaimed[5], 1e-6)
		assert.is_near(1 - 4.0 / 50, reclaimed[6], 1e-6)
	end)

	it("forgets a destroyed feature, so a new one with its ID uses its def", function()
		local env, step, reclaimed = load()

		env.GG.UseFeatureOwnResources(5)
		env.gadget:FeatureDestroyed(5, 0)
		step(5)

		assert.is_near(1 - 4.6 / 100, reclaimed[5], 1e-6)
	end)

	it("picks the marks up again after a reload mid-game", function()
		local _, step, reclaimed = load({ frame = 300, rulesParams = { [5] = { ownResources = 1 } } })

		step(5)

		assert.is_near(1 - 4.6 / 50, reclaimed[5], 1e-6)
	end)

	it("reads no marks when it starts with the game", function()
		local _, step, reclaimed = load({ rulesParams = { [5] = { ownResources = 1 } } })

		step(5)

		assert.is_near(1 - 4.6 / 100, reclaimed[5], 1e-6)
	end)
end)
