local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local GADGET_PATH = "luarules/gadgets/pve_boss_drones.lua"

local PVE_TEAM = 3
local PLAYER_TEAM = 0
local MAX_UNITS = 2000
local GAME_SPEED = 30
local CLOAK_ORDER = 37382
local PATROL = 15

local HEALER_DRONES = 10 -- maxAllowed of the four rows of a healer matriarch: 4 + 3 + 2 + 1
local HEALER_ROWS = 4
local HEALER_FIGHT_RADIUS = 500

-- Every row of these carriers spawns one drone, except the brood drones of the last one.
local defNames = {
	"raptor_matriarch_healer",
	"raptor_land_swarmer_heal_t1_v1",
	"raptor_land_swarmer_heal_t2_v1",
	"raptor_land_swarmer_heal_t3_v1",
	"raptor_land_swarmer_heal_t4_v1",
	"raptor_land_swarmer_brood_t3_v1", -- 2 brood t2 drones per batch, 120 s
	"raptor_land_swarmer_brood_t2_v1",
	"raptor_queen_veryeasy",
	"raptor_air_fighter_basic_t1_v1",
	"raptor_air_bomber_basic_t1_v1",
	"raptor_land_swarmer_brood_t4_v1",
	"player_tank",
}

describe("pve_boss_drones", function()
	local gadget, GG, units, unitCount, lastUnitID, frame, created, orders, slopeFrom, defIDs, maxUnits

	local function addUnit(name, teamID, x, z)
		lastUnitID = lastUnitID + 1
		units[lastUnitID] = { defID = defIDs[name], teamID = teamID, x = x, z = z }
		unitCount[teamID] = (unitCount[teamID] or 0) + 1
		return lastUnitID
	end

	local function createUnit(name, teamID, x, z)
		local unitID = addUnit(name, teamID, x, z)
		gadget:UnitCreated(unitID, defIDs[name], teamID)
		return unitID
	end

	local function destroyUnit(unitID)
		local unit = units[unitID]
		gadget:UnitDestroyed(unitID, unit.defID, unit.teamID)
		units[unitID] = nil
		unitCount[unit.teamID] = unitCount[unit.teamID] - 1
	end

	local function runTo(lastFrame)
		while frame < lastFrame do
			frame = frame + 1
			gadget:GameFrame(frame)
		end
	end

	local function countAlive(name)
		local alive = 0
		for _, unit in pairs(units) do
			alive = alive + (unit.defID == defIDs[name] and 1 or 0)
		end
		return alive
	end

	-- groundedName: an air drone whose def cannot fly
	local function load(raptorUnits, groundedName)
		units, unitCount, lastUnitID, frame = {}, {}, 0, 0
		created, orders, slopeFrom, maxUnits = {}, {}, math.huge, MAX_UNITS

		local unitDefNames = {}
		defIDs = {}
		for unitDefID, name in ipairs(defNames) do
			if raptorUnits or not name:find("raptor") then
				defIDs[name] = unitDefID
				unitDefNames[name] =
					{ id = unitDefID, name = name, canFly = name:find("_air_") ~= nil and name ~= groundedName }
			end
		end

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
							return raptorUnits
						end,
						IsScavengers = function()
							return not raptorUnits
						end,
						IsFFA = function()
							return false
						end,
					},
					GetScavTeamID = function()
						return not raptorUnits and PVE_TEAM or nil
					end,
					GetRaptorTeamID = function()
						return raptorUnits and PVE_TEAM or nil
					end,
				},
			},
			CMD = { PATROL = PATROL },
			Game = { mapSizeX = 8192, mapSizeZ = 8192, waterDamage = 0 },
			UnitDefNames = unitDefNames,
			Spring = {
				GetModOptions = function()
					return { raptor_queen_count = 1 }
				end,
				GetGaiaTeamID = function()
					return 9
				end,
				GetTeamInfo = function(teamID)
					return teamID, 0, false, false, "", teamID, 1, {}
				end,
				GetAllyTeamList = function()
					return {}
				end,
				GetGameRulesParam = function() end,
				-- flat up to slopeFrom, too steep for the flat area check behind it
				GetGroundHeight = function(x)
					return x > slopeFrom and 100 + (x - slopeFrom) * 2 or 100
				end,
				GetGameSeconds = function()
					return frame / GAME_SPEED
				end,
				GetAllUnits = function()
					local list = {}
					for unitID in pairs(units) do
						list[#list + 1] = unitID
					end
					return list
				end,
				GetUnitDefID = function(unitID)
					return units[unitID] and units[unitID].defID
				end,
				-- as the engine: a unit in its death animation is listed and valid, it only reports dead
				GetUnitIsDead = function(unitID)
					return units[unitID] and units[unitID].isDead or false
				end,
				GetUnitTeam = function(unitID)
					return units[unitID] and units[unitID].teamID
				end,
				GetUnitPosition = function(unitID)
					local unit = units[unitID]
					if unit then
						return unit.x, 100, unit.z
					end
				end,
				GetTeamUnitCount = function(teamID)
					return unitCount[teamID] or 0
				end,
				GetTeamMaxUnits = function(teamID)
					assert(teamID, "[GetTeamMaxUnits] invalid teamID")
					return maxUnits, unitCount[teamID] or 0
				end,
				-- no return value at the unit limit
				CreateUnit = function(name, x, _, z, _, teamID)
					if (unitCount[teamID] or 0) >= maxUnits then
						return
					end
					local unitID = createUnit(name, teamID, x, z)
					created[#created + 1] = { unitID = unitID, name = name, frame = frame, teamID = teamID }
					return unitID
				end,
				GiveOrderToUnit = function(unitID, cmdID, params)
					if not units[unitID] then
						error("[GiveOrderToUnit] invalid unitID")
					end
					orders[#orders + 1] = { unitID = unitID, cmdID = cmdID, params = params }
					return true
				end,
			},
		})
		gadget, GG = env.gadget, env.GG
		return SpecEnv.include(env, GADGET_PATH)
	end

	before_each(function()
		math.randomseed(1)
		load(true)
	end)

	it("spreads the drones of 100 carriers over the frames of a second", function()
		for i = 1, 100 do
			createUnit("raptor_matriarch_healer", PVE_TEAM, 50 * i, 4000)
		end
		runTo(11 * GAME_SPEED)

		local perFrame, busyFrames, most = {}, 0, 0
		for _, drone in ipairs(created) do
			busyFrames = busyFrames + (perFrame[drone.frame] and 0 or 1)
			perFrame[drone.frame] = (perFrame[drone.frame] or 0) + 1
			most = math.max(most, perFrame[drone.frame])
		end

		assert.equal(100 * HEALER_ROWS, #created)
		assert.equal(30, busyFrames)
		assert.equal(4 * HEALER_ROWS, most) -- at most 4 of 100 IDs share a frame
	end)

	it("gives each carrier a drone per row every spawnTimer seconds up to its maximum", function()
		local createdBySecond = {}
		for i = 1, 100 do
			createUnit("raptor_matriarch_healer", PVE_TEAM, 50 * i, 4000)
		end
		runTo(60 * GAME_SPEED)

		assert.equal(100 * HEALER_DRONES, #created)
		for _, drone in ipairs(created) do
			createdBySecond[math.ceil(drone.frame / GAME_SPEED)] = (
				createdBySecond[math.ceil(drone.frame / GAME_SPEED)] or 0
			) + 1
		end
		-- all four rows spawn after 10 s, one row less every 10 s after that
		local wave = 0
		for second = 1, 60 do
			wave = wave + (createdBySecond[second] or 0)
			if second % 10 == 5 then
				local rows = math.max(0, HEALER_ROWS + 1 - math.floor(second / 10))
				assert.equal(second > 10 and 100 * rows or 0, wave)
				wave = 0
			end
		end
	end)

	it("waits spawnTimer between two drones of a row", function()
		local carrierID = createUnit("raptor_matriarch_healer", PVE_TEAM, 4000, 4000)
		runTo(60 * GAME_SPEED)

		local frames = {}
		for _, drone in ipairs(created) do
			if drone.name == "raptor_land_swarmer_heal_t1_v1" then
				frames[#frames + 1] = drone.frame
			end
		end
		assert.equal(4, #frames)
		for i = 1, #frames do
			assert.equal(carrierID % GAME_SPEED, frames[i] % GAME_SPEED)
			-- a second late is possible, the seconds are floats
			assert.is_true(i == 1 or frames[i] - frames[i - 1] >= 300 and frames[i] - frames[i - 1] <= 330)
		end
	end)

	it("replaces a dead drone", function()
		createUnit("raptor_matriarch_healer", PVE_TEAM, 4000, 4000)
		runTo(60 * GAME_SPEED)
		assert.equal(HEALER_DRONES, #created)

		destroyUnit(created[1].unitID)
		runTo(62 * GAME_SPEED)

		assert.equal(HEALER_DRONES + 1, #created)
		assert.equal(created[1].name, created[HEALER_DRONES + 1].name)
	end)

	it("completes a batch that found too few flat spots", function()
		slopeFrom = 4000 -- about half of the tries fail
		for _ = 1, 40 do
			createUnit("raptor_land_swarmer_brood_t3_v1", PVE_TEAM, 4000, 4000)
		end
		runTo(121 * GAME_SPEED)
		local partial = #created
		assert.is_true(partial > 0 and partial < 80)

		slopeFrom = math.huge
		runTo(122 * GAME_SPEED)
		assert.equal(80, #created)

		runTo(300 * GAME_SPEED)
		assert.equal(80, #created) -- never more than maxAllowed
	end)

	it("creates nothing near the unit limit and catches up when there is room", function()
		createUnit("raptor_matriarch_healer", PVE_TEAM, 4000, 4000)
		maxUnits = 100 + unitCount[PVE_TEAM]
		runTo(30 * GAME_SPEED)
		assert.equal(0, #created)

		maxUnits = maxUnits + 2
		runTo(31 * GAME_SPEED)
		assert.equal(2, #created) -- stops in the middle of the rows

		maxUnits = MAX_UNITS
		runTo(32 * GAME_SPEED)
		assert.equal(HEALER_ROWS, #created)
	end)

	it("keeps the rest of a batch the unit limit cut off", function()
		createUnit("raptor_land_swarmer_brood_t3_v1", PVE_TEAM, 4000, 4000)
		maxUnits = 100 + unitCount[PVE_TEAM] + 1
		runTo(125 * GAME_SPEED)
		assert.equal(1, #created)

		maxUnits = MAX_UNITS
		runTo(126 * GAME_SPEED)
		assert.equal(2, #created)
	end)

	it("starts a full batch again when the drones of a cut off batch die", function()
		for _, waitForRoom in ipairs({ true, false }) do
			load(true)
			createUnit("raptor_land_swarmer_brood_t3_v1", PVE_TEAM, 4000, 4000)
			maxUnits = 100 + unitCount[PVE_TEAM] + 1
			runTo(125 * GAME_SPEED)
			assert.equal(1, #created)

			maxUnits = waitForRoom and 100 or MAX_UNITS
			destroyUnit(created[1].unitID)
			runTo(250 * GAME_SPEED)
			assert.equal(waitForRoom and 0 or 2, countAlive("raptor_land_swarmer_brood_t2_v1"))

			maxUnits = MAX_UNITS
			runTo(252 * GAME_SPEED)
			assert.equal(2, countAlive("raptor_land_swarmer_brood_t2_v1"))
		end
	end)

	it("spawns air drones on any ground, if they can fly", function()
		for _, groundedName in ipairs({ "none", "raptor_air_bomber_basic_t1_v1" }) do
			load(true, groundedName)
			slopeFrom = 0
			createUnit("raptor_queen_veryeasy", PVE_TEAM, 4000, 4000)
			runTo(100 * GAME_SPEED)

			assert.equal(8, countAlive("raptor_air_fighter_basic_t1_v1"))
			assert.equal(groundedName == "none" and 2 or 0, countAlive("raptor_air_bomber_basic_t1_v1"))
			assert.equal(0, countAlive("raptor_land_swarmer_brood_t4_v1"))
		end
	end)

	it("lets drones that are carriers spawn their own", function()
		createUnit("raptor_queen_veryeasy", PVE_TEAM, 4000, 4000)
		local function countBroods()
			local broods = 0
			for _, drone in ipairs(created) do
				broods = broods + (drone.name == "raptor_land_swarmer_brood_t2_v1" and 1 or 0)
			end
			return broods
		end

		runTo(135 * GAME_SPEED)
		assert.equal(4, countBroods()) -- from the t4 brood of the queen
		runTo(260 * GAME_SPEED)
		assert.equal(4 + 2, countBroods()) -- and from the t3 brood of that t4 brood
	end)

	it("leaves the drones of a dead carrier alive without an owner", function()
		local carrierID = createUnit("raptor_matriarch_healer", PVE_TEAM, 4000, 4000)
		runTo(12 * GAME_SPEED)
		assert.equal(HEALER_ROWS, #created)

		destroyUnit(carrierID)
		runTo(60 * GAME_SPEED)
		for i = 1, HEALER_ROWS do
			destroyUnit(created[i].unitID)
		end
		runTo(120 * GAME_SPEED) -- an order to a dead drone would be an error

		assert.equal(HEALER_ROWS, #created)
	end)

	it("cloaks each drone and gives patrol orders around the carrier to drones only", function()
		local carrierID = createUnit("raptor_matriarch_healer", PVE_TEAM, 4000, 4000)
		runTo(60 * GAME_SPEED)

		local counts = {}
		local farthest = 0
		for _, order in ipairs(orders) do
			assert.not_equal(carrierID, order.unitID)
			counts[order.cmdID] = (counts[order.cmdID] or 0) + 1
			if order.cmdID == CLOAK_ORDER then
				assert.same({ 1 }, order.params)
			else
				farthest = math.max(farthest, math.abs(order.params[1] - 4000), math.abs(order.params[3] - 4000))
			end
		end
		assert.equal(HEALER_DRONES, counts[CLOAK_ORDER])
		assert.is_true(counts[PATROL] > 0)
		assert.is_true(farthest > HEALER_FIGHT_RADIUS / 2 and farthest <= HEALER_FIGHT_RADIUS)
	end)

	it("gives a new drone its first patrol at once when the spawner leaves the drones to it", function()
		local held = {}
		GG.PvE = {
			HoldUnit = function(unitID)
				held[#held + 1] = unitID
			end,
		}
		createUnit("raptor_matriarch_healer", PVE_TEAM, 4000, 4000)
		while #created == 0 do
			runTo(frame + 1)
		end

		assert.equal(HEALER_ROWS, #created)
		assert.equal(2 * HEALER_ROWS, #orders)
		for i, drone in ipairs(created) do
			local cloak, patrol = orders[2 * i - 1], orders[2 * i]
			assert.equal(drone.unitID, held[i])
			assert.same({ drone.unitID, CLOAK_ORDER }, { cloak.unitID, cloak.cmdID })
			assert.same({ drone.unitID, PATROL }, { patrol.unitID, patrol.cmdID })
			assert.is_true(math.abs(patrol.params[1] - 4000) <= HEALER_FIGHT_RADIUS)
			assert.is_true(math.abs(patrol.params[3] - 4000) <= HEALER_FIGHT_RADIUS)
		end
	end)

	it("leaves the first order of a drone to a spawner that commands every unit", function()
		createUnit("raptor_matriarch_healer", PVE_TEAM, 4000, 4000)
		while #created == 0 do
			runTo(frame + 1)
		end
		for _, order in ipairs(orders) do
			assert.equal(CLOAK_ORDER, order.cmdID)
		end
		assert.equal(HEALER_ROWS, #orders)
	end)

	it("finds the carriers that are alive when it loads", function()
		addUnit("raptor_matriarch_healer", PVE_TEAM, 4000, 4000)
		addUnit("raptor_matriarch_healer", PLAYER_TEAM, 5000, 4000)
		addUnit("player_tank", PLAYER_TEAM, 5000, 4000)
		gadget:Initialize()
		runTo(11 * GAME_SPEED)

		assert.equal(HEALER_ROWS, #created)
		assert.equal(PVE_TEAM, created[1].teamID)
	end)

	it("ignores a carrier that is dying when it loads", function()
		-- the first is gone before its drones are due, the second after
		local first = addUnit("raptor_matriarch_healer", PVE_TEAM, 4000, 4000)
		local second = addUnit("raptor_matriarch_healer", PVE_TEAM, 5000, 4000)
		units[first].isDead, units[second].isDead = true, true
		gadget:Initialize()
		runTo(5 * GAME_SPEED)
		units[first] = nil
		runTo(12 * GAME_SPEED)
		units[second] = nil
		runTo(30 * GAME_SPEED)

		assert.equal(0, #created)
	end)

	it("does not load without raptor units", function()
		assert.is_false(load(false))
	end)
end)
