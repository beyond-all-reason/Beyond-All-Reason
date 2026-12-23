local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local GADGET_PATH = "luarules/gadgets/unit_explosion_spawner.lua"

local PLAIN_CANNON = 1
local RANDOM_CANNON = 2
local SEQUENTIAL_CANNON = 3
local LOCKED_CANNON = 4

local SPAWNER_DEF_ID = 1
local TWIN_LOCKED_DEF_ID = 2
local UNARMED_DEF_ID = 3

local SPAWNER = 10
local OTHER_SPAWNER = 11
local PROJECTILE = 99

local NAMES = { "babyleggob", "babyleglob", "babylegshot" }

local function weaponDef(mode)
	return { customParams = { spawns_name = table.concat(NAMES, " "), spawns_mode = mode } }
end

local function slots(...)
	local weapons = {}
	for i, weaponDefID in ipairs({ ... }) do
		weapons[i] = { weaponDef = weaponDefID }
	end
	return weapons
end

local function loadGadget(world)
	local unitDefNames = {}
	for id, name in ipairs(NAMES) do
		unitDefNames[name] = { id = 100 + id }
	end

	local env = SpecEnv.new({
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
		},
		CMD = { WAIT = 5 },
		Game = { gameSpeed = 30, mapSizeX = 4096, mapSizeZ = 4096, armorTypes = {} },
		math = {
			random = function(count)
				world.rolls[#world.rolls + 1] = count
				return world.nextRoll
			end,
		},
		WeaponDefs = {
			[0] = { customParams = {} },
			[PLAIN_CANNON] = { customParams = {} },
			[RANDOM_CANNON] = weaponDef("random"),
			[SEQUENTIAL_CANNON] = weaponDef("sequential"),
			[LOCKED_CANNON] = weaponDef("random_locked"),
		},
		UnitDefs = {
			[SPAWNER_DEF_ID] = {
				name = "legcomlvl10",
				customParams = {},
				weapons = slots(PLAIN_CANNON, RANDOM_CANNON, SEQUENTIAL_CANNON, LOCKED_CANNON),
			},
			[TWIN_LOCKED_DEF_ID] = {
				name = "legcomlvl10_scav",
				customParams = {},
				weapons = slots(LOCKED_CANNON, LOCKED_CANNON),
			},
			[UNARMED_DEF_ID] = { name = "legsolar", customParams = {}, weapons = {} },
		},
		UnitDefNames = unitDefNames,
		Spring = {
			AddUnitImpulse = function() end,
			CreateUnit = function(name)
				world.created[#world.created + 1] = name
				return 1000 + #world.created
			end,
			GetGroundHeight = function()
				return 0
			end,
			GetProjectileTeamID = function()
				return 0
			end,
			GetTeamList = function()
				return { 0 }
			end,
			GetTeamLuaAI = function() end,
			GetUnitPosition = function() end,
			GiveOrderToUnit = function() end,
			SetUnitRulesParam = function() end,
		},
	})
	SpecEnv.include(env, GADGET_PATH)
	return env.gadget, env
end

describe("unit_explosion_spawner", function()
	local world ---@type table
	local gadget ---@type table
	local env ---@type table

	local function spawnedBy(ownerID, weaponDefID)
		gadget:Explosion(weaponDefID, 100, 0, 100, ownerID, PROJECTILE)
		gadget:GameFrame(1)
		return world.created[#world.created]
	end

	before_each(function()
		world = { created = {}, rolls = {}, nextRoll = 1 }
		gadget, env = loadGadget(world)
	end)

	it("picks the unit by the spawn mode of the weapon that fired", function()
		world.nextRoll = 3
		gadget:UnitCreated(SPAWNER, SPAWNER_DEF_ID, 0)

		world.nextRoll = 2
		assert.equal(NAMES[2], spawnedBy(SPAWNER, RANDOM_CANNON))
		assert.equal(NAMES[3], spawnedBy(SPAWNER, LOCKED_CANNON))
		assert.equal(NAMES[1], spawnedBy(SPAWNER, SEQUENTIAL_CANNON))
		assert.equal(NAMES[2], spawnedBy(SPAWNER, SEQUENTIAL_CANNON))
		assert.equal(NAMES[3], spawnedBy(SPAWNER, SEQUENTIAL_CANNON))
		assert.equal(NAMES[1], spawnedBy(SPAWNER, SEQUENTIAL_CANNON))
	end)

	it("keeps the sequence and the locked pick of each unit apart", function()
		world.nextRoll = 2
		gadget:UnitCreated(SPAWNER, SPAWNER_DEF_ID, 0)
		world.nextRoll = 3
		gadget:UnitCreated(OTHER_SPAWNER, SPAWNER_DEF_ID, 0)

		assert.equal(NAMES[1], spawnedBy(SPAWNER, SEQUENTIAL_CANNON))
		assert.equal(NAMES[2], spawnedBy(SPAWNER, SEQUENTIAL_CANNON))
		assert.equal(NAMES[1], spawnedBy(OTHER_SPAWNER, SEQUENTIAL_CANNON))
		assert.equal(NAMES[2], spawnedBy(SPAWNER, LOCKED_CANNON))
		assert.equal(NAMES[3], spawnedBy(OTHER_SPAWNER, LOCKED_CANNON))
	end)

	it("rolls once for every weapon slot with a locked pick, and for nothing else", function()
		gadget:UnitCreated(SPAWNER, SPAWNER_DEF_ID, 0)
		assert.same({ #NAMES }, world.rolls)

		gadget:UnitCreated(OTHER_SPAWNER, TWIN_LOCKED_DEF_ID, 0)
		assert.same({ #NAMES, #NAMES, #NAMES }, world.rolls)

		gadget:UnitCreated(12, UNARMED_DEF_ID, 0)
		assert.same({ #NAMES, #NAMES, #NAMES }, world.rolls)
	end)

	it("reads no unit def while units are created", function()
		env.UnitDefs = {}

		gadget:UnitCreated(SPAWNER, SPAWNER_DEF_ID, 0)

		assert.same({ #NAMES }, world.rolls)
	end)
end)
