local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local GADGET_PATH = "luarules/gadgets/pve_areahealers.lua"

local PVE_TEAM = 1
local PLAYER_TEAM = 0

local RAPTOR_HEALERS = {
	{ name = "raptor_land_swarmer_heal_t1_v1", repairSpeed = 50, buildDistance = 100 },
	{ name = "raptor_land_swarmer_heal_t2_v1", repairSpeed = 70, buildDistance = 130 },
	{ name = "raptor_land_swarmer_heal_t3_v1", repairSpeed = 110, buildDistance = 170 },
	{ name = "raptor_land_swarmer_heal_t4_v1", repairSpeed = 130, buildDistance = 230 },
	{ name = "raptor_matriarch_healer", repairSpeed = 170, buildDistance = 310 },
}
local HEALER_DEF_ID = 1
local RAPTOR_DEF_ID = 10
local SCAV_BUILDER_DEF_ID = 20
local SCAV_TURRET_DEF_ID = 21

local HEALER = 30
local PATIENT = 41

local function unitDefs()
	local defs = {
		[RAPTOR_DEF_ID] = { customParams = {}, buildTime = 1000 },
		[SCAV_BUILDER_DEF_ID] = {
			customParams = { isscavenger = "1" },
			canRepair = true,
			repairSpeed = 100,
			buildDistance = 200,
			buildTime = 2000,
		},
		[SCAV_TURRET_DEF_ID] = { customParams = { isscavenger = "1" }, canRepair = false, buildTime = 1000 },
	}
	local names = {}
	for i, healer in ipairs(RAPTOR_HEALERS) do
		defs[i] = {
			id = i,
			customParams = {},
			canRepair = true,
			repairSpeed = healer.repairSpeed,
			buildDistance = healer.buildDistance,
			buildTime = 500,
		}
		names[healer.name] = defs[i]
	end

	return defs, names
end

describe("pve_areahealers", function()
	local units ---@type table<integer, table>
	local effects ---@type integer
	local gadget ---@type table

	local function addUnit(unitID, unit)
		unit.maxHealth = unit.maxHealth or 1000
		unit.build = unit.build or 1
		unit.beingBuilt = unit.build < 1
		unit.team = unit.team or PVE_TEAM
		units[unitID] = unit
	end

	local function load(raptors)
		local defs, names = unitDefs()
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
						IsRaptors = function()
							return raptors
						end,
						IsScavengers = function()
							return not raptors
						end,
					},
					GetRaptorTeamID = function()
						return raptors and PVE_TEAM or nil
					end,
					GetScavTeamID = function()
						return not raptors and PVE_TEAM or nil
					end,
				},
			},
			UnitDefs = defs,
			UnitDefNames = names,
			Spring = {
				GetAllUnits = function()
					local unitIDs = {}
					for unitID in pairs(units) do
						unitIDs[#unitIDs + 1] = unitID
					end
					return unitIDs
				end,
				GetUnitDefID = function(unitID)
					return units[unitID].defID
				end,
				-- as the engine: a unit in its death animation is listed and valid, it only reports dead
				GetUnitIsDead = function(unitID)
					return units[unitID] and units[unitID].isDead or false
				end,
				GetUnitTeam = function(unitID)
					return units[unitID].team
				end,
				GetUnitPosition = function(unitID)
					if units[unitID] then
						return units[unitID].x, 0, 0
					end
				end,
				GetUnitsInSphere = function(x, _, _, radius, teamID)
					local unitIDs = {}
					for unitID, unit in pairs(units) do
						if unit.team == teamID and math.abs(unit.x - x) <= radius then
							unitIDs[#unitIDs + 1] = unitID
						end
					end
					return unitIDs
				end,
				GetUnitNearestEnemy = function(unitID, range)
					local distance = units[unitID].enemyDistance
					return distance and distance <= range and 99 or nil
				end,
				GetUnitHealth = function(unitID)
					local unit = units[unitID]
					return unit.health, unit.maxHealth, 0, 0, unit.build
				end,
				-- As the engine: progress is stored as given, only a nanoframe that finishes is set to 1.
				SetUnitHealth = function(unitID, value)
					local unit = units[unitID]
					local health = type(value) == "table" and value.health or value
					unit.health = math.min(unit.maxHealth, health)
					if type(value) == "table" and value.build then
						unit.build = value.build
						if value.build < 1 then
							unit.beingBuilt = true
						elseif unit.beingBuilt then
							unit.beingBuilt = false
							unit.build = 1
						end
					end
				end,
				SpawnCEG = function(name)
					assert.equal("heal", name)
					effects = effects + 1
				end,
			},
		})
		SpecEnv.include(env, GADGET_PATH)
		gadget = env.gadget
	end

	local function runSeconds(seconds)
		for frame = 1, 30 * seconds do
			gadget:GameFrame(frame)
		end
	end

	local function create(unitID, unit)
		addUnit(unitID, unit)
		gadget:UnitCreated(unitID, unit.defID, unit.team)
	end

	before_each(function()
		units, effects = {}, 0
	end)

	describe("in a raptor game", function()
		before_each(function()
			load(true)
		end)

		for defID, healer in ipairs(RAPTOR_HEALERS) do
			it("heals once per second by the repair speed within twice the build distance: " .. healer.name, function()
				local range = 2 * healer.buildDistance
				create(HEALER, { defID = defID, x = 0, health = 1000 })
				-- near the first healer, out of reach of the patient
				create(HEALER + 1, { defID = defID, x = -1, health = 100 })
				create(PATIENT, { defID = RAPTOR_DEF_ID, x = range, health = 100 })
				create(PATIENT + 1, { defID = RAPTOR_DEF_ID, x = range + 1, health = 100 })

				runSeconds(3)

				assert.is_near(100 + 3 * 1000 / 1000 * healer.repairSpeed, units[PATIENT].health, 0.001)
				assert.equal(100, units[PATIENT + 1].health)
				assert.equal(100, units[HEALER + 1].health)
				assert.equal(3, effects)
			end)

			it("does not heal with an enemy within the healing range: " .. healer.name, function()
				local range = 2 * healer.buildDistance
				create(HEALER, { defID = defID, x = 0, health = 1000 })
				create(PATIENT, { defID = RAPTOR_DEF_ID, x = 0, health = 100, enemyDistance = range })
				create(PATIENT + 1, { defID = RAPTOR_DEF_ID, x = 0, health = 100, enemyDistance = range + 1 })

				runSeconds(1)

				assert.equal(100, units[PATIENT].health)
				assert.is_near(100 + healer.repairSpeed, units[PATIENT + 1].health, 0.001)
			end)
		end

		it("adds up the healing of several healers", function()
			create(HEALER, { defID = HEALER_DEF_ID, x = 0, health = 1000 })
			create(HEALER + 1, { defID = HEALER_DEF_ID, x = 0, health = 1000 })
			create(PATIENT, { defID = RAPTOR_DEF_ID, x = 0, health = 100 })

			runSeconds(2)

			assert.is_near(100 + 2 * 2 * 50, units[PATIENT].health, 0.001)
		end)

		it("leaves the build progress of a finished unit at 1", function()
			create(HEALER, { defID = HEALER_DEF_ID, x = 0, health = 1000 })
			create(PATIENT, { defID = RAPTOR_DEF_ID, x = 0, health = 100 })

			runSeconds(5)

			assert.equal(1, units[PATIENT].build)
		end)

		it("builds a nanoframe at twice the healed share and stops at 1", function()
			create(HEALER, { defID = HEALER_DEF_ID, x = 0, health = 1000 })
			create(PATIENT, { defID = RAPTOR_DEF_ID, x = 0, health = 100, build = 0.75 })

			runSeconds(1)
			assert.is_near(0.85, units[PATIENT].build, 0.0001)
			assert.is_near(150, units[PATIENT].health, 0.001)

			runSeconds(4)
			assert.equal(1, units[PATIENT].build)
			assert.is_false(units[PATIENT].beingBuilt)
			assert.is_near(350, units[PATIENT].health, 0.001)
		end)

		it("does not heal healers or a unit at full health", function()
			create(HEALER, { defID = HEALER_DEF_ID, x = 0, health = 500 })
			create(HEALER + 1, { defID = HEALER_DEF_ID, x = 0, health = 500 })
			create(PATIENT, { defID = RAPTOR_DEF_ID, x = 0, health = 1000 })

			runSeconds(2)

			assert.equal(0, effects)
		end)

		it("ignores a healer of another team, given away or dead", function()
			create(HEALER, { defID = HEALER_DEF_ID, x = 0, health = 1000, team = PLAYER_TEAM })
			create(HEALER + 1, { defID = HEALER_DEF_ID, x = 0, health = 1000 })
			create(HEALER + 2, { defID = HEALER_DEF_ID, x = 0, health = 1000 })
			create(PATIENT, { defID = RAPTOR_DEF_ID, x = 0, health = 100 })
			units[HEALER + 1].team = PLAYER_TEAM
			gadget:UnitGiven(HEALER + 1, HEALER_DEF_ID, PLAYER_TEAM, PVE_TEAM)
			gadget:UnitDestroyed(HEALER + 2, HEALER_DEF_ID, PVE_TEAM)
			units[HEALER + 2] = nil

			runSeconds(2)
			assert.equal(0, effects)

			units[HEALER].team = PVE_TEAM
			gadget:UnitGiven(HEALER, HEALER_DEF_ID, PVE_TEAM, PLAYER_TEAM)
			runSeconds(1)
			assert.equal(1, effects)
		end)

		it("picks up the healers that live through a reload", function()
			addUnit(HEALER, { defID = HEALER_DEF_ID, x = 0, health = 1000 })
			addUnit(HEALER + 1, { defID = HEALER_DEF_ID, x = 0, health = 1000, team = PLAYER_TEAM })
			addUnit(PATIENT, { defID = RAPTOR_DEF_ID, x = 0, health = 100 })

			gadget:Initialize()
			runSeconds(2)

			assert.equal(2, effects)
		end)

		it("ignores a healer that is dying at a reload", function()
			addUnit(HEALER, { defID = HEALER_DEF_ID, x = 0, health = 1000, isDead = true })
			addUnit(PATIENT, { defID = RAPTOR_DEF_ID, x = 0, health = 100 })

			gadget:Initialize()
			runSeconds(1)
			units[HEALER] = nil -- the animation has ended
			runSeconds(1)

			assert.equal(0, effects)
		end)
	end)

	it("lets scavenger builders heal each other, but not themselves", function()
		load(false)
		create(HEALER, { defID = SCAV_BUILDER_DEF_ID, x = 0, health = 100 })
		create(HEALER + 1, { defID = SCAV_BUILDER_DEF_ID, x = 300, health = 1000 })
		create(PATIENT, { defID = SCAV_TURRET_DEF_ID, x = 0, health = 100 })
		create(PATIENT + 1, { defID = SCAV_TURRET_DEF_ID, x = -300, health = 100 })
		create(PATIENT + 2, { defID = SCAV_TURRET_DEF_ID, x = -301, health = 100 })

		runSeconds(1)

		assert.is_near(100 + 1000 / 1000 * 40, units[PATIENT + 1].health, 0.001)
		assert.equal(100, units[PATIENT + 2].health)
		assert.is_near(100 + 1000 / 2000 * 40, units[HEALER].health, 0.001)
		assert.is_near(100 + 2 * 1000 / 1000 * 40, units[PATIENT].health, 0.001)
	end)
end)
