local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Raptor Area Healers",
		desc = "Area Heal raptors around raptor healers - healers don't heal each other.",
		author = "Damgam",
		date = "2023",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true, -- we don't need it for now, but might need it later.
	}
end

if not gadgetHandler:IsSyncedCode() then
	return
end

if BAR.Utilities.Gametype.IsRaptors() then
	Spring.Log(gadget:GetInfo().name, LOG.INFO, "Raptor Defense Spawner Activated!")
elseif BAR.Utilities.Gametype.IsScavengers() then
	Spring.Log(gadget:GetInfo().name, LOG.INFO, "Scav Defense Spawner Activated!")
else
	Spring.Log(gadget:GetInfo().name, LOG.INFO, "Defense Spawner Deactivated!")
	return false
end

local spGetUnitHealth = Spring.GetUnitHealth
local spGetUnitPosition = Spring.GetUnitPosition
local spGetUnitsInSphere = Spring.GetUnitsInSphere
local spGetUnitNearestEnemy = Spring.GetUnitNearestEnemy
local spGetUnitDefID = Spring.GetUnitDefID
local spSetUnitHealth = Spring.SetUnitHealth
local spSpawnCEG = Spring.SpawnCEG
local mathCeil = math.ceil

local pveTeamID = BAR.Utilities.GetRaptorTeamID() or BAR.Utilities.GetScavTeamID()

local nanoframeHealth = { health = 0, build = 0 }
local aliveHealers = {} -- unitID -> its row of healersTable
local healersTable = {}
if BAR.Utilities.Gametype.IsRaptors() then
	healersTable[UnitDefNames.raptor_land_swarmer_heal_t1_v1.id] = {
		healingpower = UnitDefNames.raptor_land_swarmer_heal_t1_v1.repairSpeed,
		healingrange = UnitDefNames.raptor_land_swarmer_heal_t1_v1.buildDistance * 2,
		canbehealed = false,
	}
	healersTable[UnitDefNames.raptor_land_swarmer_heal_t2_v1.id] = {
		healingpower = UnitDefNames.raptor_land_swarmer_heal_t2_v1.repairSpeed,
		healingrange = UnitDefNames.raptor_land_swarmer_heal_t2_v1.buildDistance * 2,
		canbehealed = false,
	}
	healersTable[UnitDefNames.raptor_land_swarmer_heal_t3_v1.id] = {
		healingpower = UnitDefNames.raptor_land_swarmer_heal_t3_v1.repairSpeed,
		healingrange = UnitDefNames.raptor_land_swarmer_heal_t3_v1.buildDistance * 2,
		canbehealed = false,
	}
	healersTable[UnitDefNames.raptor_land_swarmer_heal_t4_v1.id] = {
		healingpower = UnitDefNames.raptor_land_swarmer_heal_t4_v1.repairSpeed,
		healingrange = UnitDefNames.raptor_land_swarmer_heal_t4_v1.buildDistance * 2,
		canbehealed = false,
	}
	healersTable[UnitDefNames.raptor_matriarch_healer.id] = {
		healingpower = UnitDefNames.raptor_matriarch_healer.repairSpeed,
		healingrange = UnitDefNames.raptor_matriarch_healer.buildDistance * 2,
		canbehealed = false,
	}
end

local unitBuildtime = {}
for unitDefID, unitDef in pairs(UnitDefs) do
	if unitDef.customParams.isscavenger and unitDef.canRepair and unitDef.repairSpeed and unitDef.buildDistance then
		healersTable[unitDefID] = {
			healingpower = unitDef.repairSpeed * 0.4,
			healingrange = unitDef.buildDistance * 1.5,
			canbehealed = true,
		}
	end
	unitBuildtime[unitDefID] = unitDef.buildTime
end

local function trackUnit(unitID, unitDefID, unitTeam)
	aliveHealers[unitID] = unitTeam == pveTeamID and healersTable[unitDefID] or nil
end

function gadget:Initialize()
	local allUnits = Spring.GetAllUnits()
	for i = 1, #allUnits do
		local unitID = allUnits[i]
		-- a unit in its death animation is still listed but already had its UnitDestroyed
		if not Spring.GetUnitIsDead(unitID) then
			trackUnit(unitID, spGetUnitDefID(unitID), Spring.GetUnitTeam(unitID))
		end
	end
end

function gadget:UnitCreated(unitID, unitDefID, unitTeam)
	trackUnit(unitID, unitDefID, unitTeam)
end

function gadget:UnitGiven(unitID, unitDefID, newTeam, oldTeam)
	trackUnit(unitID, unitDefID, newTeam)
end

function gadget:UnitDestroyed(unitID, unitDefID, unitTeam, attackerID)
	aliveHealers[unitID] = nil
end

function gadget:GameFrame(frame)
	local x, y, z, surroundingUnits, surroundingUnitID
	for unitID, statsTable in pairs(aliveHealers) do
		if unitID % 30 == frame % 30 then
			x, y, z = spGetUnitPosition(unitID)
			surroundingUnits = spGetUnitsInSphere(x, y, z, statsTable.healingrange, pveTeamID)
			for i = 1, #surroundingUnits do
				surroundingUnitID = surroundingUnits[i]
				if
					not aliveHealers[surroundingUnitID]
					or (aliveHealers[surroundingUnitID].canbehealed and unitID ~= surroundingUnitID)
				then
					local oldHP, maxHP, _, _, oldBuild = spGetUnitHealth(surroundingUnitID)
					if oldHP < maxHP then
						if not spGetUnitNearestEnemy(surroundingUnitID, mathCeil(statsTable.healingrange)) then
							local x2, y2, z2 = spGetUnitPosition(surroundingUnitID)
							local healedUnitBuildTime = unitBuildtime[spGetUnitDefID(surroundingUnitID)]
							local healValue = (maxHP / healedUnitBuildTime) * statsTable.healingpower
							if oldBuild < 1 then
								local buildValue = (statsTable.healingpower / healedUnitBuildTime) * 2
								nanoframeHealth.health = oldHP + healValue
								nanoframeHealth.build = oldBuild + buildValue
								spSetUnitHealth(surroundingUnitID, nanoframeHealth)
							else
								-- the engine keeps progress above 1, which would raise the reclaim refund
								spSetUnitHealth(surroundingUnitID, oldHP + healValue)
							end
							spSpawnCEG("heal", x2, y2 + 10, z2, 0, 1, 0)
						end
					end
				end
			end
		end
	end
end
