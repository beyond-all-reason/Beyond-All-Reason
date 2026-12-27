if not (BAR.Utilities.Gametype.IsRaptors() or BAR.Utilities.Gametype.IsScavengers()) then
	Spring.Echo("REMOVED PVE BOSS DRONES")
	return false
end

local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "PvE Boss Drones",
		desc = "Spawns and controls drones/minions for PvE enemies",
		author = "Damgam",
		date = "2023",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

if not gadgetHandler:IsSyncedCode() then
	return
end

local pveTeamID = BAR.Utilities.GetScavTeamID() or BAR.Utilities.GetRaptorTeamID()
local raptorQueenCount = Spring.GetModOptions().raptor_queen_count

local positionCheckLibrary = require("luarules/gadgets/include/position_checks")

local unitListNames = {
	-- Brood Raptors
	raptor_land_swarmer_brood_t4_v1 = {
		[1] = {
			name = "raptor_land_swarmer_brood_t3_v1",
			type = "ground",
			spawnRadius = 100,
			fightRadius = 500,
			spawnedPerWave = 1,
			maxAllowed = 1,
			spawnTimer = 120,
		},
		[2] = {
			name = "raptor_land_swarmer_brood_t2_v1",
			type = "ground",
			spawnRadius = 100,
			fightRadius = 500,
			spawnedPerWave = 4,
			maxAllowed = 4,
			spawnTimer = 60,
		},
	},
	raptor_land_swarmer_brood_t3_v1 = {
		[1] = {
			name = "raptor_land_swarmer_brood_t2_v1",
			type = "ground",
			spawnRadius = 100,
			fightRadius = 500,
			spawnedPerWave = 2,
			maxAllowed = 2,
			spawnTimer = 120,
		},
	},

	-- Miniqueens
	raptor_matriarch_basic = {
		[1] = {
			name = "raptor_land_swarmer_basic_t3_v1",
			type = "ground",
			spawnRadius = 100,
			fightRadius = 500,
			spawnedPerWave = 1,
			maxAllowed = 3,
			spawnTimer = 10,
		},
		[2] = {
			name = "raptor_land_swarmer_basic_t3_v2",
			type = "ground",
			spawnRadius = 100,
			fightRadius = 500,
			spawnedPerWave = 1,
			maxAllowed = 3,
			spawnTimer = 10,
		},
		[3] = {
			name = "raptor_land_swarmer_basic_t3_v3",
			type = "ground",
			spawnRadius = 100,
			fightRadius = 500,
			spawnedPerWave = 1,
			maxAllowed = 3,
			spawnTimer = 10,
		},
		[4] = {
			name = "raptor_land_swarmer_basic_t4_v1",
			type = "ground",
			spawnRadius = 100,
			fightRadius = 500,
			spawnedPerWave = 1,
			maxAllowed = 3,
			spawnTimer = 10,
		},
		[5] = {
			name = "raptor_land_swarmer_basic_t4_v2",
			type = "ground",
			spawnRadius = 100,
			fightRadius = 500,
			spawnedPerWave = 1,
			maxAllowed = 3,
			spawnTimer = 10,
		},
	},
	raptor_matriarch_healer = {
		[1] = {
			name = "raptor_land_swarmer_heal_t1_v1",
			type = "ground",
			spawnRadius = 100,
			fightRadius = 500,
			spawnedPerWave = 1,
			maxAllowed = 4,
			spawnTimer = 10,
		},
		[2] = {
			name = "raptor_land_swarmer_heal_t2_v1",
			type = "ground",
			spawnRadius = 100,
			fightRadius = 500,
			spawnedPerWave = 1,
			maxAllowed = 3,
			spawnTimer = 10,
		},
		[3] = {
			name = "raptor_land_swarmer_heal_t3_v1",
			type = "ground",
			spawnRadius = 100,
			fightRadius = 500,
			spawnedPerWave = 1,
			maxAllowed = 2,
			spawnTimer = 10,
		},
		[4] = {
			name = "raptor_land_swarmer_heal_t4_v1",
			type = "ground",
			spawnRadius = 100,
			fightRadius = 500,
			spawnedPerWave = 1,
			maxAllowed = 1,
			spawnTimer = 10,
		},
	},
	raptor_matriarch_acid = {
		[1] = {
			name = "raptor_land_swarmer_acids_t2_v1",
			type = "ground",
			spawnRadius = 100,
			fightRadius = 500,
			spawnedPerWave = 1,
			maxAllowed = 10,
			spawnTimer = 10,
		},
		[2] = {
			name = "raptor_land_assault_acid_t2_v1",
			type = "ground",
			spawnRadius = 100,
			fightRadius = 500,
			spawnedPerWave = 1,
			maxAllowed = 2,
			spawnTimer = 10,
		},
		[3] = {
			name = "raptor_allterrain_arty_acid_t2_v1",
			type = "ground",
			spawnRadius = 100,
			fightRadius = 500,
			spawnedPerWave = 1,
			maxAllowed = 1,
			spawnTimer = 10,
		},
	},
	raptor_matriarch_electric = {
		[1] = {
			name = "raptor_land_swarmer_emp_t2_v1",
			type = "ground",
			spawnRadius = 100,
			fightRadius = 500,
			spawnedPerWave = 1,
			maxAllowed = 10,
			spawnTimer = 10,
		},
		[2] = {
			name = "raptor_land_assault_emp_t2_v1",
			type = "ground",
			spawnRadius = 100,
			fightRadius = 500,
			spawnedPerWave = 1,
			maxAllowed = 2,
			spawnTimer = 10,
		},
		[3] = {
			name = "raptor_allterrain_arty_emp_t2_v1",
			type = "ground",
			spawnRadius = 100,
			fightRadius = 500,
			spawnedPerWave = 1,
			maxAllowed = 1,
			spawnTimer = 10,
		},
	},
	raptor_matriarch_fire = {
		[1] = {
			name = "raptor_land_swarmer_fire_t2_v1",
			type = "ground",
			spawnRadius = 100,
			fightRadius = 500,
			spawnedPerWave = 1,
			maxAllowed = 10,
			spawnTimer = 10,
		},
		[2] = {
			name = "raptor_land_swarmer_fire_t4_v1",
			type = "ground",
			spawnRadius = 100,
			fightRadius = 500,
			spawnedPerWave = 1,
			maxAllowed = 2,
			spawnTimer = 10,
		},
	},
	raptor_matriarch_spectre = {
		[1] = {
			name = "raptor_land_swarmer_spectre_t3_v1",
			type = "ground",
			spawnRadius = 100,
			fightRadius = 500,
			spawnedPerWave = 1,
			maxAllowed = 5,
			spawnTimer = 10,
		},
		[2] = {
			name = "raptor_land_assault_spectre_t2_v1",
			type = "ground",
			spawnRadius = 100,
			fightRadius = 500,
			spawnedPerWave = 1,
			maxAllowed = 2,
			spawnTimer = 10,
		},
		[3] = {
			name = "raptor_land_spiker_spectre_t4_v1",
			type = "ground",
			spawnRadius = 100,
			fightRadius = 500,
			spawnedPerWave = 1,
			maxAllowed = 5,
			spawnTimer = 10,
		},
	},

	-- Queens
	raptor_queen_veryeasy = {
		[1] = {
			name = "raptor_air_fighter_basic_t1_v1",
			type = "air",
			spawnRadius = 500,
			fightRadius = 1000,
			spawnedPerWave = 1,
			maxAllowed = 8,
			spawnTimer = 10 * raptorQueenCount,
		},
		[2] = {
			name = "raptor_air_bomber_basic_t1_v1",
			type = "air",
			spawnRadius = 500,
			fightRadius = 1000,
			spawnedPerWave = 1,
			maxAllowed = 2,
			spawnTimer = 10 * raptorQueenCount,
		},
		[3] = {
			name = "raptor_land_swarmer_brood_t4_v1",
			type = "ground",
			spawnRadius = 500,
			fightRadius = 500,
			spawnedPerWave = 1,
			maxAllowed = 1,
			spawnTimer = 10 * raptorQueenCount,
		},
		[4] = {
			name = "raptor_land_swarmer_heal_t4_v1",
			type = "ground",
			spawnRadius = 500,
			fightRadius = 500,
			spawnedPerWave = 1,
			maxAllowed = 1,
			spawnTimer = 10 * raptorQueenCount,
		},
	},
	raptor_queen_easy = {
		[1] = {
			name = "raptor_air_fighter_basic_t1_v1",
			type = "air",
			spawnRadius = 500,
			fightRadius = 500,
			spawnedPerWave = 1,
			maxAllowed = 12,
			spawnTimer = 10 * raptorQueenCount,
		},
		[2] = {
			name = "raptor_air_bomber_basic_t1_v1",
			type = "air",
			spawnRadius = 500,
			fightRadius = 500,
			spawnedPerWave = 1,
			maxAllowed = 3,
			spawnTimer = 10 * raptorQueenCount,
		},
		[3] = {
			name = "raptor_land_swarmer_brood_t4_v1",
			type = "ground",
			spawnRadius = 500,
			fightRadius = 500,
			spawnedPerWave = 1,
			maxAllowed = 2,
			spawnTimer = 10 * raptorQueenCount,
		},
		[4] = {
			name = "raptor_land_swarmer_heal_t4_v1",
			type = "ground",
			spawnRadius = 500,
			fightRadius = 500,
			spawnedPerWave = 2,
			maxAllowed = 2,
			spawnTimer = 10 * raptorQueenCount,
		},
	},
	raptor_queen_normal = {
		[1] = {
			name = "raptor_air_fighter_basic_t1_v1",
			type = "air",
			spawnRadius = 500,
			fightRadius = 500,
			spawnedPerWave = 1,
			maxAllowed = 16,
			spawnTimer = 10 * raptorQueenCount,
		},
		[2] = {
			name = "raptor_air_bomber_basic_t1_v1",
			type = "air",
			spawnRadius = 500,
			fightRadius = 500,
			spawnedPerWave = 1,
			maxAllowed = 4,
			spawnTimer = 10 * raptorQueenCount,
		},
		[3] = {
			name = "raptor_land_swarmer_brood_t4_v1",
			type = "ground",
			spawnRadius = 500,
			fightRadius = 500,
			spawnedPerWave = 1,
			maxAllowed = 3,
			spawnTimer = 10 * raptorQueenCount,
		},
		[4] = {
			name = "raptor_land_swarmer_heal_t4_v1",
			type = "ground",
			spawnRadius = 500,
			fightRadius = 500,
			spawnedPerWave = 3,
			maxAllowed = 3,
			spawnTimer = 10 * raptorQueenCount,
		},
	},
	raptor_queen_hard = {
		[1] = {
			name = "raptor_air_fighter_basic_t2_v1",
			type = "air",
			spawnRadius = 500,
			fightRadius = 500,
			spawnedPerWave = 1,
			maxAllowed = 20,
			spawnTimer = 10 * raptorQueenCount,
		},
		[2] = {
			name = "raptor_air_bomber_basic_t2_v1",
			type = "air",
			spawnRadius = 500,
			fightRadius = 500,
			spawnedPerWave = 1,
			maxAllowed = 5,
			spawnTimer = 10 * raptorQueenCount,
		},
		[3] = {
			name = "raptor_air_kamikaze_basic_t2_v1",
			type = "air",
			spawnRadius = 500,
			fightRadius = 500,
			spawnedPerWave = 1,
			maxAllowed = 10,
			spawnTimer = 10 * raptorQueenCount,
		},
		[4] = {
			name = "raptor_land_swarmer_brood_t4_v1",
			type = "ground",
			spawnRadius = 500,
			fightRadius = 500,
			spawnedPerWave = 1,
			maxAllowed = 4,
			spawnTimer = 10 * raptorQueenCount,
		},
		[5] = {
			name = "raptor_land_swarmer_heal_t4_v1",
			type = "ground",
			spawnRadius = 500,
			fightRadius = 500,
			spawnedPerWave = 4,
			maxAllowed = 4,
			spawnTimer = 10 * raptorQueenCount,
		},
	},
	raptor_queen_veryhard = {
		[1] = {
			name = "raptor_air_fighter_basic_t2_v1",
			type = "air",
			spawnRadius = 500,
			fightRadius = 500,
			spawnedPerWave = 1,
			maxAllowed = 24,
			spawnTimer = 10 * raptorQueenCount,
		},
		[2] = {
			name = "raptor_air_bomber_basic_t2_v1",
			type = "air",
			spawnRadius = 500,
			fightRadius = 500,
			spawnedPerWave = 1,
			maxAllowed = 6,
			spawnTimer = 10 * raptorQueenCount,
		},
		[3] = {
			name = "raptor_air_kamikaze_basic_t2_v1",
			type = "air",
			spawnRadius = 500,
			fightRadius = 500,
			spawnedPerWave = 1,
			maxAllowed = 12,
			spawnTimer = 10 * raptorQueenCount,
		},
		[4] = {
			name = "raptor_land_swarmer_brood_t4_v1",
			type = "ground",
			spawnRadius = 500,
			fightRadius = 500,
			spawnedPerWave = 1,
			maxAllowed = 5,
			spawnTimer = 10 * raptorQueenCount,
		},
		[5] = {
			name = "raptor_land_swarmer_heal_t4_v1",
			type = "ground",
			spawnRadius = 500,
			fightRadius = 500,
			spawnedPerWave = 5,
			maxAllowed = 5,
			spawnTimer = 10 * raptorQueenCount,
		},
	},
	raptor_queen_epic = {
		[1] = {
			name = "raptor_air_fighter_basic_t4_v1",
			type = "air",
			spawnRadius = 500,
			fightRadius = 500,
			spawnedPerWave = 1,
			maxAllowed = 28,
			spawnTimer = 10 * raptorQueenCount,
		},
		[2] = {
			name = "raptor_air_bomber_basic_t4_v1",
			type = "air",
			spawnRadius = 500,
			fightRadius = 500,
			spawnedPerWave = 1,
			maxAllowed = 7,
			spawnTimer = 10 * raptorQueenCount,
		},
		[3] = {
			name = "raptor_air_kamikaze_basic_t2_v1",
			type = "air",
			spawnRadius = 500,
			fightRadius = 500,
			spawnedPerWave = 1,
			maxAllowed = 14,
			spawnTimer = 10 * raptorQueenCount,
		},
		[4] = {
			name = "raptor_land_swarmer_brood_t4_v1",
			type = "ground",
			spawnRadius = 500,
			fightRadius = 500,
			spawnedPerWave = 1,
			maxAllowed = 6,
			spawnTimer = 10 * raptorQueenCount,
		},
		[5] = {
			name = "raptor_land_swarmer_heal_t4_v1",
			type = "ground",
			spawnRadius = 500,
			fightRadius = 500,
			spawnedPerWave = 6,
			maxAllowed = 6,
			spawnTimer = 10 * raptorQueenCount,
		},
	},
}
-- convert unitname -> unitDefID
local unitList = {}
for name, params in pairs(unitListNames) do
	if UnitDefNames[name] then
		unitList[UnitDefNames[name].id] = params
		for i = 1, #params do
			local droneDef = UnitDefNames[params[i].name]
			params[i].canFly = droneDef and droneDef.canFly
		end
	end
end
unitListNames = nil

if not next(unitList) then
	return false -- no raptor units in this game
end

local FRAMES_PER_VISIT = 30
local TEAM_UNITS_RESERVED = 100 -- unit slots the drones leave free for the spawner

local carriersByFrame = {} -- [unitID % FRAMES_PER_VISIT][unitID] = rows
for i = 0, FRAMES_PER_VISIT - 1 do
	carriersByFrame[i] = {}
end
local visitedCarriers = {}
local aliveDrones = {}

function gadget:UnitCreated(unitID, unitDefID, unitTeam, builderID)
	if unitList[unitDefID] and (unitTeam == pveTeamID) then
		local rows = {}
		for i = 1, #unitList[unitDefID] do
			rows[i] = {
				params = unitList[unitDefID][i],
				aliveDrones = 0,
				pending = 0, -- drones of the current batch still to create
				lastSpawned = Spring.GetGameSeconds(),
			}
		end
		carriersByFrame[unitID % FRAMES_PER_VISIT][unitID] = rows
	end
end

function gadget:Initialize()
	for _, unitID in ipairs(Spring.GetAllUnits()) do
		-- a unit in its death animation is still listed but already had its UnitDestroyed
		if not Spring.GetUnitIsDead(unitID) then
			gadget:UnitCreated(unitID, Spring.GetUnitDefID(unitID), Spring.GetUnitTeam(unitID))
		end
	end
end

function gadget:UnitDestroyed(unitID, unitDefID, unitTeam, attackerID, attackerDefID, attackerTeam, weaponDefID)
	local carriers = carriersByFrame[unitID % FRAMES_PER_VISIT]
	if carriers[unitID] then
		carriers[unitID] = nil
		for _, drone in pairs(aliveDrones) do
			if drone.owner == unitID then
				drone.owner = nil
			end
		end
	end
	local drone = aliveDrones[unitID]
	if drone then
		if drone.owner then
			local row = drone.row
			row.aliveDrones = row.aliveDrones - 1
			if row.aliveDrones <= row.params.maxAllowed - row.params.spawnedPerWave then
				row.pending = 0 -- a late rest would hold up the next full batch
			end
		end
		aliveDrones[unitID] = nil
	end
end

local function canSpawnAt(params, x, y, z)
	if params.type == "air" then
		return params.canFly
	end
	if not positionCheckLibrary.FlatAreaCheck(x, y, z, 64, 30, true) then
		return false
	end
	return params.type == "ground"
		or (params.type == "land" and Spring.GetGroundHeight(x, z) > 0)
		or (params.type == "sea" and Spring.GetGroundHeight(x, z) <= 0)
end

local function orderPatrol(droneID, ownerID, fightRadius, options)
	local x, y, z = Spring.GetUnitPosition(ownerID)
	Spring.GiveOrderToUnit(droneID, CMD.PATROL, {
		x + math.random(-fightRadius, fightRadius),
		y,
		z + math.random(-fightRadius, fightRadius),
	}, options)
end

-- What finds no spot or no free unit slot stays pending for the next visit.
local function spawnPendingDrones(unitID, row)
	local params = row.params
	local spawnRadius = params.spawnRadius
	local teamID = Spring.GetUnitTeam(unitID)
	local maxUnits = Spring.GetTeamMaxUnits(teamID) - TEAM_UNITS_RESERVED
	local x, y, z = Spring.GetUnitPosition(unitID)
	for _ = 1, row.pending do
		if Spring.GetTeamUnitCount(teamID) >= maxUnits then
			return
		end
		local spawnx = x + math.random(-spawnRadius, spawnRadius)
		local spawnz = z + math.random(-spawnRadius, spawnRadius)
		if canSpawnAt(params, spawnx, y, spawnz) then
			local droneID = Spring.CreateUnit(params.name, spawnx, y, spawnz, math.random(0, 3), teamID)
			if droneID then
				aliveDrones[droneID] = {
					owner = unitID,
					row = row,
					fightRadius = params.fightRadius,
				}
				row.aliveDrones = row.aliveDrones + 1
				row.pending = row.pending - 1
				row.lastSpawned = Spring.GetGameSeconds()
				Spring.GiveOrderToUnit(droneID, 37382, { 1 }, 0)
				if GG.PvE then
					GG.PvE.HoldUnit(droneID)
					orderPatrol(droneID, unitID, params.fightRadius, 0) -- the spawner gives none to a held unit
				end
			end
		end
	end
end

function gadget:GameFrame(frame)
	local carriers = carriersByFrame[frame % FRAMES_PER_VISIT]
	-- Spawned drones can be carriers themselves (queen and brood chains).
	-- UnitCreated adds those to carriers, so we iterate over a copy.
	local carrierCount = 0
	for unitID in pairs(carriers) do
		carrierCount = carrierCount + 1
		visitedCarriers[carrierCount] = unitID
	end
	for i = 1, carrierCount do
		local unitID = visitedCarriers[i]
		local rows = carriers[unitID]
		if rows then
			for index = 1, #rows do
				local row = rows[index]
				local params = row.params
				if
					row.aliveDrones <= params.maxAllowed - params.spawnedPerWave
					and Spring.GetGameSeconds() >= row.lastSpawned + params.spawnTimer
				then
					row.pending = params.spawnedPerWave
				end
				if row.pending > 0 then
					spawnPendingDrones(unitID, row)
				end
			end
		end
	end

	if frame % 30 == 14 then
		for droneID, stats in pairs(aliveDrones) do
			if stats.owner then
				if math.random(0, 4) == 0 then
					orderPatrol(droneID, stats.owner, stats.fightRadius, { "shift" })
				elseif math.random(0, 6) == 0 then
					orderPatrol(droneID, stats.owner, stats.fightRadius, {})
				end
			else
				if math.random(0, 10) == 0 then
					Spring.GiveOrderToUnit(
						droneID,
						CMD.PATROL,
						{ math.random(0, Game.mapSizeX), 0, math.random(0, Game.mapSizeZ) },
						{ "shift" }
					)
				end
			end
		end
	end
end
