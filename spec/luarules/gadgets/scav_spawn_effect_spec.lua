local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local GADGET_PATH = "luarules/gadgets/scav_spawn_effect.lua"
local EFFECT_BY_FOOTPRINT = { "tiny", "small", "medium", "large", "huge", "huge" } -- index: side of a square footprint

local function always(value)
	return function()
		return value
	end
end

describe("scavenger spawn effect", function()
	local env, effects

	before_each(function()
		effects = {}
		local defs = {}
		for side in ipairs(EFFECT_BY_FOOTPRINT) do
			defs[side] = { xsize = side * 2, zsize = side * 2 }
		end
		defs[7] = { xsize = 2, zsize = 8 }
		env = SpecEnv.new({
			gadgetHandler = { IsSyncedCode = always(true) },
			gadget = {},
			UnitDefs = defs,
			FeatureDefs = defs,
			Spring = {
				GetUnitPosition = always(1),
				GetFeaturePosition = always(1),
				-- in this spec a unit or feature has the ID of its def
				GetUnitDefID = function(unitID)
					return defs[unitID] and unitID
				end,
				GetFeatureDefID = function(featureID)
					return defs[featureID] and featureID
				end,
				SpawnCEG = function(name)
					effects[#effects + 1] = name
				end,
			},
		})
		SpecEnv.include(env, GADGET_PATH)
	end)

	local function spawnAll(id)
		effects = {}
		env.GG.ScavengersSpawnEffectUnitID(id)
		env.GG.ScavengersSpawnEffectUnitDefID(id, 1, 2, 3)
		env.GG.ScavengersSpawnEffectFeatureID(id)
		env.GG.ScavengersSpawnEffectFeatureDefID(id, 1, 2, 3)
		return effects
	end

	local function four(size)
		local name = "scav-spawnexplo-" .. size
		return { name, name, name, name }
	end

	it("is sized by the footprint, and small without a def", function()
		for side, size in ipairs(EFFECT_BY_FOOTPRINT) do
			assert.same(four(size), spawnAll(side))
		end
		assert.same(four("medium"), spawnAll(7))
		assert.same(four("small"), spawnAll(99))
	end)

	it("reads no defs after the load", function()
		local unread = setmetatable({}, {
			__index = function()
				error("read a def")
			end,
		})
		env.UnitDefs, env.FeatureDefs = unread, unread
		assert.same(four("huge"), spawnAll(5))
	end)
end)
