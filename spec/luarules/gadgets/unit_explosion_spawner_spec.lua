local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local GADGET_PATH = "luarules/gadgets/unit_explosion_spawner.lua"

local PLAIN_CANNON = 1
local RANDOM_CANNON = 2
local SEQUENTIAL_CANNON = 3
local LOCKED_CANNON = 4
local EXPIRING_CANNON = 5

local SPAWNER_DEF_ID = 1
local TWIN_LOCKED_DEF_ID = 2
local UNARMED_DEF_ID = 3

local SPAWNER = 10
local OTHER_SPAWNER = 11
local PROJECTILE = 99

local PLAYER_TEAM, AI_TEAM, GAIA_TEAM = 0, 1, 2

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
			UpdateCallIn = function() end,
			RemoveCallIn = function() end,
		},
		BAR = { Utilities = {} },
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
			[EXPIRING_CANNON] = {
				customParams = {
					spawns_name = NAMES[1],
					spawns_expire = "2",
					spawns_surface = "LAND",
					spawns_ground_only = true,
				},
			},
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
		Script = {},
		Spring = {
			AddUnitImpulse = function() end,
			CreateUnit = function(name, _, _, _, _, teamID)
				world.created[#world.created + 1] = name
				world.teamOf[1000 + #world.created] = teamID
				return 1000 + #world.created
			end,
			DestroyUnit = function(unitID)
				world.destroyed[#world.destroyed + 1] = unitID
				world.gadget:UnitDestroyed(unitID)
			end,
			GetAllyTeamList = function()
				return { PLAYER_TEAM, AI_TEAM, GAIA_TEAM }
			end,
			GetGaiaTeamID = function()
				return GAIA_TEAM
			end,
			GetGameFrame = function()
				return 1
			end,
			GetGroundHeight = function()
				return 0
			end,
			GetModOptions = function()
				return {}
			end,
			GetPlayerList = function()
				return {}
			end,
			GetProjectileTeamID = function()
				return world.shooterTeam
			end,
			GetTeamInfo = function(teamID)
				return teamID, 0, false, false, "", teamID
			end,
			GetTeamList = function(allyTeamID)
				return allyTeamID and { allyTeamID } or { PLAYER_TEAM, AI_TEAM, GAIA_TEAM }
			end,
			GetTeamLuaAI = function(teamID)
				return teamID == AI_TEAM and world.luaAI or ""
			end,
			GetUnitPosition = function() end,
			GetUnitTeam = function(unitID)
				return world.teamOf[unitID]
			end,
			GiveOrderToUnit = function() end,
			SetUnitRulesParam = function() end,
		},
	})
	env.BAR.Utilities.GetScavTeamID = SpecEnv.include(env, "common/springUtilities/teamFunctions.lua").GetScavTeamID
	SpecEnv.include(env, GADGET_PATH)
	world.gadget = env.gadget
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

	local function newWorld(luaAI)
		world = { created = {}, destroyed = {}, teamOf = {}, rolls = {}, nextRoll = 1 }
		world.shooterTeam, world.luaAI = PLAYER_TEAM, luaAI
		gadget, env = loadGadget(world)
	end

	before_each(function()
		newWorld()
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

	it("skips midair impacts for ground-only spawns", function()
		gadget:Explosion(EXPIRING_CANNON, 100, 100, 100, SPAWNER, PROJECTILE)
		gadget:GameFrame(1)
		assert.same({}, world.created)
		assert.equal(NAMES[1], spawnedBy(SPAWNER, EXPIRING_CANNON))
	end)

	it("lets the spawned units of every team expire but those of the scavengers", function()
		local expired = {}
		for _, luaAI in ipairs({ "none", "RaptorsAI", "ScavengersAI" }) do
			expired[luaAI] = {}
			for _, teamID in ipairs({ PLAYER_TEAM, AI_TEAM }) do
				newWorld(luaAI ~= "none" and luaAI or nil)
				world.shooterTeam = teamID
				spawnedBy(SPAWNER, EXPIRING_CANNON)
				gadget:GameFrame(60)
				assert.same({}, world.destroyed)
				gadget:GameFrame(90)
				expired[luaAI][teamID] = #world.destroyed == 1
			end
		end

		assert.same({
			none = { [PLAYER_TEAM] = true, [AI_TEAM] = true },
			RaptorsAI = { [PLAYER_TEAM] = true, [AI_TEAM] = true },
			ScavengersAI = { [PLAYER_TEAM] = true, [AI_TEAM] = false },
		}, expired)
	end)

	it("reads no unit def while units are created", function()
		env.UnitDefs = {}

		gadget:UnitCreated(SPAWNER, SPAWNER_DEF_ID, 0)

		assert.same({ #NAMES }, world.rolls)
	end)
end)
