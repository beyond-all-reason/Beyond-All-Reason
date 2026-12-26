local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local GADGET_PATH = "luarules/gadgets/scav_cloud_spawner.lua"
local WRECK_HEIGHT = 7 -- tells the wrecks from the random positions the gadget also tests
local UNIT_NAMES = {
	"scavmist_scav",
	"scavmistxl_scav",
	"scavmistxxl_scav",
	"armpw",
	"armpw_scav",
	"legmohocon",
	"legmohocon_scav",
	"corak",
	"finalboss",
	"finalboss_scav",
}
local OVERRIDES = { legmohocon = "null" }

local function noop() end

local function always(value)
	return function()
		return value
	end
end

local function loadGadget()
	local world = {
		frame = 0,
		wreckOf = "armpw",
		resurrected = 0,
		visits = {},
		visited = 0,
		looked = 0,
		unitsCreated = {},
		featuresDestroyed = {},
	}
	local unitDefs, unitDefNames = {}, {}
	for id, name in ipairs(UNIT_NAMES) do
		local customParams = {
			scav_swap_override_created = OVERRIDES[name],
			ispvefinalboss = name:find("finalboss", 1, true) and "1" or nil,
		}
		unitDefs[id] = { id = id, name = name, customParams = customParams }
		unitDefNames[name] = unitDefs[id]
	end
	local env = SpecEnv.new({
		gadget = {},
		gadgetHandler = { IsSyncedCode = always(true) },
		BAR = { Utilities = { Gametype = { IsScavengers = always(true) }, GetScavTeamID = always(1) } },
		UnitDefs = unitDefs,
		UnitDefNames = unitDefNames,
		Game = { mapSizeX = 1024, mapSizeZ = 1024 },
		SendToUnsynced = noop,
		GG = {
			ScavengersSpawnEffectFeatureID = noop,
			IsPosInRaptorScum = function(x, y)
				if y ~= WRECK_HEIGHT then
					return nil
				end
				world.visits[x] = world.visits[x] or {}
				table.insert(world.visits[x], world.frame)
				world.visited = world.visited + 1
				return 1
			end,
		},
		Spring = {
			GetTeamList = always({ 0, 1, 2 }),
			GetGroundHeight = always(0),
			SpawnCEG = noop,
			PlaySoundFile = noop,
			GetFeaturePosition = function(featureID)
				return featureID, WRECK_HEIGHT, 0
			end,
			GetFeatureResurrect = function()
				return world.wreckOf, 2
			end,
			SetFeatureResurrect = noop,
			GetFeatureHealth = function()
				return 100, 100, world.resurrected
			end,
			CreateUnit = function(name, x, _, _, facing, team)
				table.insert(world.unitsCreated, { name, x, facing, team })
			end,
			DestroyFeature = function(featureID)
				table.insert(world.featuresDestroyed, featureID)
			end,
		},
		pairs = function(tbl)
			return function(_, key)
				local nextKey, value = next(tbl, key)
				world.looked = world.looked + (nextKey and 1 or 0)
				return nextKey, value
			end
		end,
	})
	SpecEnv.include(env, GADGET_PATH)

	function world.runFrames(count)
		for _ = 1, count do
			world.frame = world.frame + 1
			env.gadget:GameFrame(world.frame)
		end
	end
	return world, env.gadget
end

describe("scavenger cloud", function()
	it("reaches every wreck once per second, and looks at no other one", function()
		local world, gadget = loadGadget()
		for featureID = 1, 75 do
			gadget:FeatureCreated(featureID, 0)
		end
		world.looked = 0
		world.runFrames(60)
		for featureID = 1, 75 do
			local frames = world.visits[featureID]
			assert.equal(2, #frames)
			assert.equal(30, frames[2] - frames[1])
		end
		assert.equal(150, world.visited)
		assert.equal(150, world.looked)
	end)

	it("leaves removed wrecks alone", function()
		local world, gadget = loadGadget()
		gadget:FeatureCreated(31, 0)
		gadget:FeatureCreated(61, 0)
		gadget:FeatureDestroyed(31, 0)
		world.runFrames(30)
		assert.is_nil(world.visits[31])
		assert.equal(1, #world.visits[61])
	end)

	it("turns a resurrected wreck into the scavenger version of its unit, once", function()
		local world, gadget = loadGadget()
		gadget:FeatureCreated(5, 0)
		world.runFrames(30)
		assert.same({}, world.unitsCreated)
		world.resurrected = 1
		world.runFrames(60)
		assert.same({ { "armpw_scav", 5, 2, 1 } }, world.unitsCreated)
		assert.same({ 5 }, world.featuresDestroyed)
	end)

	it("revives no boss", function()
		for _, name in ipairs({ "finalboss", "finalboss_scav" }) do
			local world, gadget = loadGadget()
			world.wreckOf, world.resurrected = name, 1
			gadget:FeatureCreated(5, 0)
			world.runFrames(60)
			assert.same({}, world.unitsCreated)
			assert.same({}, world.featuresDestroyed)
			gadget:FeatureDestroyed(5, 0)
		end
	end)

	it("creates the unit itself when it has no scavenger version or its own swap rule", function()
		for _, name in ipairs({ "corak", "legmohocon", "armpw_scav" }) do
			local world, gadget = loadGadget()
			world.wreckOf = name
			gadget:FeatureCreated(5, 0)
			world.resurrected = 1
			world.runFrames(60)
			assert.same({ { name, 5, 2, 1 } }, world.unitsCreated)
		end
	end)
end)
