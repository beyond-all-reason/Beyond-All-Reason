local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local GADGET_PATH = "luarules/gadgets/unit_evolution.lua"
local GAME_SPEED = 30
local TEAM = 0
local OTHER_TEAM = 1
local GAIA_TEAM = 2

local TARGET_NAME = "legcomlvl2"
local TARGET_DEF_ID = 1
local TIMER_DEF_ID = 2
local POWER_DEF_ID = 3
local HEALTH_DEF_ID = 4
local XP_DEF_ID = 5
local SOLDIER_DEF_ID = 6

local SOLDIER_POWER = 150
local NEW_UNIT = 500

-- The engine hands every customparam over as a string.
local function evolvingDef(condition, params)
	params.evolution_target = TARGET_NAME
	params.evolution_condition = condition
	return { power = 1000, customParams = params }
end

local function loadGadget(world)
	local unitDefs = {
		[TARGET_DEF_ID] = { id = TARGET_DEF_ID, power = 2000, customParams = {} },
		[TIMER_DEF_ID] = evolvingDef("timer", {
			evolution_timer = "60",
			evolution_announcement = "Evolved",
			evolution_announcement_size = "18.5",
		}),
		[POWER_DEF_ID] = evolvingDef("power", {
			evolution_power_threshold = "500",
			evolution_power_multiplier = "2",
		}),
		[HEALTH_DEF_ID] = evolvingDef("health", { evolution_health_threshold = "100" }),
		[XP_DEF_ID] = evolvingDef("xp", { evolution_xp_threshold = "0.8" }),
		[SOLDIER_DEF_ID] = { power = SOLDIER_POWER, customParams = {} },
	}

	local env = SpecEnv.new({
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
		},
		CMD = { GUARD = 25, REPAIR = 40, ATTACK = 20, FIRE_STATE = 45, MOVE_STATE = 50, TRAJECTORY = 120 },
		Game = { gameSpeed = GAME_SPEED },
		math = {
			clamp = function(value, low, high)
				return math.min(math.max(value, low), high)
			end,
		},
		UnitDefs = unitDefs,
		UnitDefNames = { [TARGET_NAME] = unitDefs[TARGET_DEF_ID] },
		SendToUnsynced = function(_, unitID, _, announcement, announcementSize)
			world.evolved[#world.evolved + 1] = unitID
			world.announcement, world.announcementSize = announcement, announcementSize
		end,
		Spring = {
			CreateUnit = function()
				return NEW_UNIT
			end,
			DestroyUnit = function() end,
			GetAllUnits = function()
				return {}
			end,
			GetFacingFromHeading = function()
				return 0
			end,
			GetGameSeconds = function()
				return world.seconds
			end,
			GetTeamList = function()
				return { TEAM, OTHER_TEAM, GAIA_TEAM }
			end,
			GetTeamUnitCount = function()
				return 1
			end,
			GetUnitCommands = function()
				return {}
			end,
			GetUnitDirection = function()
				return 0, 0, 1, 1, 0, 0
			end,
			GetUnitExperience = function()
				return world.experience
			end,
			GetUnitHeading = function()
				return 0
			end,
			GetUnitHealth = function()
				return 1000, 1000
			end,
			GetUnitPosition = function()
				return 100, 0, 100
			end,
			GetUnitStates = function()
				return {}
			end,
			GetUnitStockpile = function() end,
			GetUnitTeam = function()
				return TEAM
			end,
			GetUnitTransporter = function() end,
			GiveOrderToUnit = function() end,
			SetUnitDirection = function() end,
			SetUnitExperience = function() end,
			SetUnitHealth = function() end,
			SetUnitRulesParam = function() end,
			SetUnitStockpile = function() end,
		},
	})
	SpecEnv.include(env, GADGET_PATH)
	return env.gadget
end

describe("unit_evolution", function()
	local world ---@type table
	local gadget ---@type table

	local function evolvedAt(seconds)
		world.seconds = seconds
		world.evolved = {}
		gadget:GameFrame(seconds * GAME_SPEED)
		return world.evolved
	end

	before_each(function()
		world = { seconds = 0, experience = 0, evolved = {} }
		gadget = loadGadget(world)
	end)

	it("runs the timer of each unit from its own creation", function()
		gadget:UnitCreated(1, TIMER_DEF_ID, TEAM)
		world.seconds = 30
		gadget:UnitCreated(2, TIMER_DEF_ID, TEAM)

		assert.same({}, evolvedAt(59))
		assert.same({ 1 }, evolvedAt(60))
		assert.same({}, evolvedAt(89))
		assert.same({ 2 }, evolvedAt(90))
		assert.equal("Evolved", world.announcement)
		assert.equal(18.5, world.announcementSize)
	end)

	it("evolves by health and by experience at the thresholds of the def", function()
		gadget:UnitCreated(1, HEALTH_DEF_ID, TEAM)
		gadget:UnitPreDamaged(1, HEALTH_DEF_ID, TEAM, 899)
		assert.same({}, world.evolved)
		gadget:UnitPreDamaged(1, HEALTH_DEF_ID, TEAM, 900)
		assert.same({ 1 }, world.evolved)

		gadget:UnitCreated(2, XP_DEF_ID, TEAM)
		world.experience = 0.79
		assert.same({}, evolvedAt(1))
		world.experience = 0.8
		assert.same({ 2 }, evolvedAt(2))
	end)

	it("adds up the power of the finished units of a team and takes off that of the dead", function()
		gadget:UnitCreated(1, POWER_DEF_ID, TEAM)

		gadget:UnitFinished(2, SOLDIER_DEF_ID, TEAM)
		gadget:UnitFinished(3, SOLDIER_DEF_ID, TEAM)
		gadget:UnitDestroyed(3, SOLDIER_DEF_ID, TEAM)
		gadget:UnitFinished(4, SOLDIER_DEF_ID, OTHER_TEAM)
		gadget:UnitFinished(5, TARGET_DEF_ID, GAIA_TEAM)
		assert.same({}, evolvedAt(1))

		gadget:UnitFinished(6, SOLDIER_DEF_ID, TEAM)
		assert.same({ 1 }, evolvedAt(2))
	end)
end)
