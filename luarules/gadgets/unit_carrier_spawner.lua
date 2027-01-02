if not gadgetHandler:IsSyncedCode() then
	return false
end

local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Unit Carrier Spawner",
		desc = "Spawns and controls units",
		author = "Xehrath, Inspiration taken from zeroK carrier authors: TheFatConroller, KingRaptor",
		date = "2023-03-15",
		license = "None",
		layer = 55,
		enabled = true,
	}
end

local spCreateUnit = Spring.CreateUnit
local spDestroyUnit = Spring.DestroyUnit
local spGiveOrderToUnit = Spring.GiveOrderToUnit
local spSetUnitRulesParam = Spring.SetUnitRulesParam
local spGetUnitPosition = Spring.GetUnitPosition
local spGetUnitVelocity = Spring.GetUnitVelocity
local SetUnitNoSelect = Spring.SetUnitNoSelect
local SendToUnsynced = SendToUnsynced
local spGetUnitRulesParam = Spring.GetUnitRulesParam
local spUseTeamResource = Spring.UseTeamResource
local spGetTeamResources = Spring.GetTeamResources
local spSetUnitArmored = Spring.SetUnitArmored
local spGetUnitStates = Spring.GetUnitStates
local spGetUnitDefID = Spring.GetUnitDefID
local spSetUnitVelocity = Spring.SetUnitVelocity
local spUnitAttach = Spring.UnitAttach
local spUnitDetach = Spring.UnitDetach
local spSetUnitHealth = Spring.SetUnitHealth
local spSetUnitUseAirLos = Spring.SetUnitUseAirLos
local spGetGroundHeight = Spring.GetGroundHeight
local spGetUnitNearestEnemy = Spring.GetUnitNearestEnemy
local spTransferUnit = Spring.TransferUnit
local spGetUnitTeam = Spring.GetUnitTeam
local spAreTeamsAllied = Spring.AreTeamsAllied
local spGetUnitHealth = Spring.GetUnitHealth
local spGetUnitCurrentCommand = Spring.GetUnitCurrentCommand
local spGetUnitWeaponTarget = Spring.GetUnitWeaponTarget
local EditUnitCmdDesc = Spring.EditUnitCmdDesc

local function setDroneNoSelect(unitID, noSelect)
	SetUnitNoSelect(unitID, noSelect)
	SendToUnsynced("setUnitNoGroup", unitID, noSelect)
end

local FindUnitCmdDesc = Spring.FindUnitCmdDesc
local InsertUnitCmdDesc = Spring.InsertUnitCmdDesc
local spGetGameSeconds = Spring.GetGameSeconds
local spGetUnitIsBeingBuilt = Spring.GetUnitIsBeingBuilt
local spGetUnitsInCylinder = Spring.GetUnitsInCylinder
local spGetUnitStockpile = Spring.GetUnitStockpile
local spSetUnitStockpile = Spring.SetUnitStockpile
local spCallCOBScript = Spring.CallCOBScript
local spSetUnitCOBValue = Spring.SetUnitCOBValue
local spGetUnitPiecePosDir = Spring.GetUnitPiecePosDir
local spGetUnitPiecePosition = Spring.GetUnitPiecePosition
local spGetGameFrame = Spring.GetGameFrame
local spGetUnitTransporter = Spring.GetUnitTransporter
local spGetUnitMoveTypeData = Spring.GetUnitMoveTypeData

local mcEnable = Spring.MoveCtrl.Enable
local mcDisable = Spring.MoveCtrl.Disable
local mcSetPosition = Spring.MoveCtrl.SetPosition
local mcSetGunshipMoveTypeData = Spring.MoveCtrl.SetGunshipMoveTypeData

local mapsizeX = Game.mapSizeX
local mapsizeZ = Game.mapSizeZ

local random = math.random
local mathMin = math.min
local floor = math.floor
local sin = math.sin
local cos = math.cos
local diag = math.diag
local stringFind = string.find
local strSplit = string.split
local tonumber = tonumber
local pairsNext = next
local PI = math.pi
local GAME_SPEED = Game.gameSpeed
local CARRIER_STOPPED_SPEED = 1 / GAME_SPEED -- cutoff used in engine Guard commands
local PRIVATE = { private = true }
local CMD_CARRIER_SPAWN_ONOFF = GameCMD.CARRIER_SPAWN_ONOFF
local CMD_ATTACK = CMD.ATTACK
local CMD_MOVE = CMD.MOVE
local CMD_STOP = CMD.STOP
local CMD_REPAIR = CMD.REPAIR
local CMD_FIRE_STATE = CMD.FIRE_STATE
local CMD_MOVE_STATE = CMD.MOVE_STATE
local CMD_STOCKPILE = CMD.STOCKPILE
local isEnqueuedFirst = Game.Commands.IsEnqueuedFirst

local spawnDefs = {}
local hasAmmoDrones = false -- some drone type has limited ammo (needs the ProjectileCreated callin)
local hasBomberDrones = false -- some drone type is a bomber (needs the UnitCmdDone callin)
local shieldCollide = {}
local wantedList = {}

local spawnCmd = {
	id = CMD_CARRIER_SPAWN_ONOFF,
	name = "csspawning",
	action = "csspawning",
	type = CMDTYPE.ICON_MODE,
	tooltip = "Enable/Disable drone spawning",
	params = { "1", "Spawning Disabled", "Spawning Enabled" },
}

local carrierDockingList = {}
local carrierQueuedDockingCount = 0
local previousHealFrame = 0

local carrierAvailableDockingCount = 1000 -- Limits the amount of drones that can dock simultaneously. Lowering this will increase overall game performance, but some drones might not be able to dock in time. Increasing this above 1500 could cause memory issues in large battles.
local dockingQueueOffset = 0

local carrierMetaList = {}
local droneMetaList = {}
local droneCarrierIdList = {} ---@type table<UnitID, UnitID?>

local carrierUpdateList = {} -- scratch list of the carriers whose turn it is this frame
local deferredDroneReleases = {}
local givenDrones = {}
local stunnedDroneHeights = {} -- wanted height from before the stun
local inUnitDestroyed = false

local gaiaTeam

local coroutine = coroutine
local Sleep = coroutine.yield
local assert = assert

local coroutines = {}
local coroutineCount = 0

--TEMPORARY for debugging
local totalDroneCount = 0

-- For ZECRUS:

-- These control the frequency, in gameframes, of different actions. Increasing these will improve overall game performance at the cost of this gadgets responsiveness.
local DEFAULT_UPDATE_ORDER_FREQUENCY = 60 -- Idle movement orders for drones. How frequently the drones change direction when idling around the carrier.
local CARRIER_UPDATE_PERIOD = GAME_SPEED -- Frames between two updates (spawn check, dronestates and orders) of the same carrier. Carriers are spread over this period by unitID, so each frame handles a fraction of them instead of all of them at once.
local CMD_QUEUE_SCAN_DEPTH = 4 -- How many queued commands of a drone are inspected to see whether it is busy fighting or repairing.
local DOCK_ORDER_REFRESH_DISTANCE = 32 -- A drone flying back to dock gets a fresh move order once its docking piece moved this far from where it was sent.
local DOCK_APPROACH_MAX_SKIP_FRAMES = 10 -- Longest a docking drone that is still far from its dock waits between checks.
local STUNNED_HOVER_DESCEND_SPEED = 0.5 -- elmos per frame, maybe: could be a %

-- These values can be tuned in the unitdef file. Add the section below to a weaponDef list in the unitdef file.
--customparams = {
--	-- Required:
-- carried_unit = "unitname"     Name of the unit spawned by this carrier unit. For multiple different drones: "unitname1 unitname2 unitname3..."

--	-- Optional:
-- controlradius = 200,			The spawned units are recalled when exceeding this range. Radius = 0 to disable control range limit.
-- engagementrange = 100, 		The spawned units will adopt any active combat commands within this range. Best paired with a weapon of equal range.
-- spawns_surface = "LAND",     "LAND" or "SEA". If not enabled, any surface will be accepted.
-- buildcostenergy = 0,			Custom spawn cost. If not set, it will inherit the cost from the carried_unit unitDef. "0 0 0..."
-- buildcostmetal = 0,			Custom spawn cost. If not set, it will inherit the cost from the carried_unit unitDef. "0 0 0..."
-- enabledocking = true,		If enabled, docking behavior is used.
-- dockingarmor = 0.4, 			Multiplier for damage taken while docked. Does not work against napalm (this might be fixed now?).

--	-- Has a default value, as indicated, if not chosen:
-- spawnrate = 1, 				Spawnrate roughly in seconds. Different spawn rates for multiple drones is not yet implemented.
-- maxunits = 3,				Will spawn units until this amount has been reached. "3 3 2..."
-- dockingpieces = "1 2 3",		Model pieces to be used for docking. "1 2 3,5 7 8,11 12..."
-- dockingradius = 100,			The range at which the units are helped onto the carrier unit when docking.
-- dockingHelperSpeed = 10,		The speed used when helping the unit onto the carrier. Set this to 0 to disable the helper and just snap to the carrier unit when within the docking range.
-- dockinghealrate = 0,			Healing per second while docked.
-- docktohealthreshold = 30,	If health percentage drops below the threshold the unit will attempt to dock for healing.
-- attackformationspread = 0,	Used to spread out the drones when attacking from a docked state. Distance between each drone when spreading out.
-- attackformationoffset = 0,	Used to spread out the drones when attacking from a docked state. Distance from the carrier when they start moving directly to the target. Given as a percentage of the distance to the target.
-- decayrate = 0,				health loss per second while not docked.
-- deathdecayrate = 0,			health loss per second while not docked, and no carrier to land on.
-- carrierdeaththroe = "death",	Behavior for the drones when the carrier dies. "death": destroy the drones. "control": gain manual control of the drones. "capture": same as "control", but if an enemy is within control range, they get control of the drones instead. "parasite": each drone takes the nearest unit in control range as its new carrier.
-- parasite = "all",			Which units a parasite drone can take as its new carrier. "all", "ally", or "enemy".
-- holdfireradius = 0,			Defines the wandering distance of drones from the carrier when "holdfire" command is issued. If it isn't defined, 0 default will dock drones on holdfire by default.
-- droneminimumidleradius = 0,	Defines the wandering distance of drones from the carrier when it otherwise would have docked the drones, but docking is not enabled.

-- -- Experimental. Please ping Xehrath in the BAR discord if you encounter any issues while using any of these options, or would like some changes to any of them. These are all subject to change or removal depending on interest, and are not considered finished features.
-- dronetype = "default" 		Experimental types: nano, bomber, fighter, turret
-- dockingsections = strSplit(dockingpieces, ","),
-- dronebombingruns = 2,		Defines the number of bombing runs a bomber drone initiates before returning to the carrier..
-- dronebombingoffset,			Used to make bomber drones go off to the side before heading directly towards the target. Multiple bomber drones will alternate which side to move to. Given as a percentage of the distance to the target.
-- dronebomberinterval,			Used to stagger the launch of multiple bomber drones.
-- dronebomberminengagementrange = 200, Bomber drones will not launch to attack targets within this radius.
-- manualdrones					Allows manual control of drones within the control radius
-- stockpilelimit = 1			Used for stockpile weapons, but for carriers it also enables stockpile for dronespawning.
-- stockpilemetal = 10			Set it to the same as the drone cost when using stockpile for drones
-- stockpileenergy = 10			Set it to the same as the drone cost when using stockpile for drones
-- droneairtime = 30
-- dronedocktime = 2			Set the minimum docking time for drones
-- droneammo = 10

-- },

-- Notes:
--todo:
-- clean up bomberStage and fighterStage
-- multiple different drones on one carrier. Partially implemented, but the current implementation is merely a proof of concept. End goal is to have each drone type tied to separate weapons for targeting.
-- Performance updates
-- clarity updates. Removing clutter, removing deprecated code bits, restructuring, adding comments

--Known bugs:
-- Land carriers struggling with the attack formations
-- Drones occasionally stuck hovering near the carrier instead of following the active command

for weaponDefID = 0, #WeaponDefs do
	local wdcp = WeaponDefs[weaponDefID].customParams
	if wdcp.carried_unit then
		local dronetype = wdcp.dronetype or "default"
		local dockingpieces = wdcp.dockingpieces or "1"
		local maxunits = wdcp.maxunits or "1"
		local startingDroneCount = wdcp.startingdronecount or "0"
		local metalCost = wdcp.buildcostmetal or wdcp.metalcost or ""
		local energyCost = wdcp.buildcostenergy or wdcp.energycost or ""
		local droneAirTime = wdcp.droneairtime or ""
		local droneDockTime = wdcp.dronedocktime or ""
		local droneAmmo = wdcp.droneammo or "0"
		spawnDefs[weaponDefID] = {
			name = strSplit(wdcp.carried_unit),
			dronetype = strSplit(dronetype),
			feature = wdcp.spawns_feature,
			surface = wdcp.spawns_surface,
			spawnRate = wdcp.spawnrate,
			maxunits = strSplit(maxunits),
			startingDroneCount = strSplit(startingDroneCount),
			metalPerUnit = strSplit(metalCost),
			energyPerUnit = strSplit(energyCost),
			radius = wdcp.controlradius,
			minRadius = wdcp.engagementrange,
			docking = wdcp.enabledocking,
			dockingsections = strSplit(dockingpieces, ","),
			dockingRadius = wdcp.dockingradius,
			dockingHelperSpeed = wdcp.dockinghelperspeed,
			dockingArmor = wdcp.dockingarmor,
			dockingHealrate = wdcp.dockinghealrate,
			attackFormationSpread = wdcp.attackformationspread,
			attackFormationOffset = wdcp.attackformationoffset,
			decayRate = wdcp.decayrate,
			deathdecayRate = wdcp.deathdecayrate,
			dockToHealThreshold = wdcp.docktohealthreshold,
			carrierdeaththroe = wdcp.carrierdeaththroe,
			parasite = wdcp.parasite,
			holdfireRadius = wdcp.holdfireradius,
			droneminimumidleradius = wdcp.droneminimumidleradius,
			dronebombingruns = wdcp.dronebombingruns,
			dronebombingoffset = wdcp.dronebombingoffset,
			dronebomberinterval = wdcp.dronebomberinterval,
			dronebomberminengagementrange = wdcp.dronebomberminengagementrange,
			manualDrones = wdcp.manualdrones,
			stockpilelimit = wdcp.stockpilelimit,
			usestockpile = wdcp.dronesusestockpile,
			metalperstockpile = wdcp.stockpilemetal,
			energyperstockpile = wdcp.stockpileenergy,
			cobdockparam = wdcp.cobdockparam,
			cobundockparam = wdcp.cobundockparam,
			droneundocksequence = wdcp.droneundocksequence,
			droneAirTime = strSplit(droneAirTime),
			droneDockTime = strSplit(droneDockTime),
			droneAmmo = strSplit(droneAmmo),
		}

		if wdcp.spawn_blocked_by_shield then
			shieldCollide[weaponDefID] = WeaponDefs[weaponDefID].damages[Game.armorTypes.shield]
		end
		wantedList[#wantedList + 1] = weaponDefID

		for _, ammo in pairsNext, spawnDefs[weaponDefID].droneAmmo do
			if (tonumber(ammo) or 0) > 0 then
				hasAmmoDrones = true
			end
		end
		for _, dronetypeName in pairsNext, spawnDefs[weaponDefID].dronetype do
			if dronetypeName == "bomber" then
				hasBomberDrones = true
			end
		end
	end
end

local droneWeaponDefs = {}
for _, spawnDef in pairs(spawnDefs) do
	for index, droneName in ipairs(spawnDef.name) do
		local droneDef = UnitDefNames[droneName]
		local hasAmmo = (tonumber(spawnDef.droneAmmo[index]) or 0) > 0
		if droneDef and (hasAmmo or spawnDef.dronetype[index] == "bomber") then
			for _, weapon in ipairs(droneDef.weapons) do
				droneWeaponDefs[weapon.weaponDef] = true
			end
		end
	end
end

-- unitDefID -> spawner weapon of unit defs that carry drones, so UnitCreated is a single lookup for every other unit
local carrierDefs = {}
for unitDefID, unitDef in pairs(UnitDefs) do
	local weaponList = unitDef.weapons
	for i = 1, #weaponList do
		local weaponDefID = weaponList[i].weaponDef
		local spawnDef = weaponDefID and spawnDefs[weaponDefID]
		if spawnDef and spawnDef.radius then
			carrierDefs[unitDefID] = { weaponIndex = i, weaponDefID = weaponDefID }
			break
		end
	end
end

local hoveringDroneAltitudeRate = {}
for _, spawnDef in pairsNext, spawnDefs do
	for _, name in pairsNext, spawnDef.name do
		local unitDef = UnitDefNames[name]
		if unitDef and unitDef.isHoveringAirUnit then
			hoveringDroneAltitudeRate[unitDef.id] = math.max(unitDef.verticalSpeed, 0.01)
		end
	end
end

-- Do not remove and insert a key on the iter table in the same step with pairs/next.
-- We create a copy of just the top level of the iter table to get around this error.
local function safe(tbl)
	local copy = {}
	for k, v in pairsNext, tbl do
		copy[k] = v
	end
	return copy
end

local function findFreeBearing(carrierData, dronetypeIndex, count)
	local taken = {}
	for _, droneData in pairsNext, carrierData.subUnitsList do
		if droneData.dronetypeIndex == dronetypeIndex and droneData.bearing then
			taken[droneData.bearing] = true
		end
	end
	local spacing = 2 * PI / count
	local bearing = 0
	for i = 1, count - 1 do
		if not taken[bearing] then
			break
		end
		bearing = i * spacing
	end
	return bearing, spacing * 0.25
end

local function getBearingPoint(droneData, offset)
	local startpointoffset = 0
	if offset then
		startpointoffset = offset
	end
	if startpointoffset > 100 then
		startpointoffset = 100
	elseif startpointoffset < 0 then
		startpointoffset = 0
	end
	local angle
	if droneData.bearing then
		angle = droneData.bearing + (random() * 2 - 1) * droneData.bearingJitter
	else
		angle = random() * 2 * PI
	end
	--local distance = power(random((startpointoffset/100), 1), 0.5)
	local distance = (random(startpointoffset, 100) / 100) ^ 0.5
	return cos(angle) * distance, sin(angle) * distance
end

local function startScript(fn)
	coroutineCount = coroutineCount + 1
	coroutines[coroutineCount] = coroutine.create(fn)
end

local function updateCoroutines()
	if coroutineCount == 0 then
		return
	end
	-- compact the list in place instead of rebuilding it every frame
	local liveCount = 0
	for i = 1, coroutineCount do
		local co = coroutines[i]
		if coroutine.status(co) ~= "dead" then
			liveCount = liveCount + 1
			coroutines[liveCount] = co
		end
	end
	for i = liveCount + 1, coroutineCount do
		coroutines[i] = nil
	end
	coroutineCount = liveCount
	for i = 1, liveCount do
		assert(coroutine.resume(coroutines[i]))
	end
end

local function healUnit(unitID, healrate, resourceFrames, currentHealth, maxHealth)
	if (resourceFrames <= 0) or not currentHealth then
		return true
	end
	local newHealth = mathMin(currentHealth + healrate * resourceFrames, maxHealth)
	if newHealth <= 0 then
		spDestroyUnit(unitID, true)
		return false
	end
	if newHealth ~= currentHealth then -- skip the engine call when nothing changes (e.g. decayrate 0)
		spSetUnitHealth(unitID, newHealth)
	end
	return true
end

-- Scans the first CMD_QUEUE_SCAN_DEPTH commands of a unit for an attack (when attackCounts) or
-- repair (when repairCounts) command. Uses the indexed current-command read, so no command tables
-- are built; Spring.GetUnitCommands allocates several tables per command, which adds up when this
-- runs for hundreds of drones every second.
-- Returns the command id and its params, or nil when no such command is queued.
local function findCombatCommand(unitID, attackCounts, repairCounts)
	for index = 1, CMD_QUEUE_SCAN_DEPTH do
		local cmdID, _, _, p1, p2, p3, p4 = spGetUnitCurrentCommand(unitID, index)
		if not cmdID then
			return nil
		end
		if (attackCounts and cmdID == CMD_ATTACK) or (repairCounts and cmdID == CMD_REPAIR) then
			return cmdID, p1, p2, p3, p4
		end
	end
	return nil
end

local function packParams(p1, p2, p3, p4)
	if p2 == nil then
		return { p1 }
	elseif p4 == nil then
		return { p1, p2, p3 }
	end
	return { p1, p2, p3, p4 }
end

-- True when the unit is already executing an attack order on exactly this target (a unitID or a
-- params table), so re-issuing it would only restart the same command.
local function hasAttackOrder(unitID, target)
	local cmdID, _, _, p1, p2, p3, p4 = spGetUnitCurrentCommand(unitID)
	if cmdID ~= CMD_ATTACK then
		return false
	end
	if type(target) == "table" then
		return p1 == target[1] and p2 == target[2] and p3 == target[3] and p4 == target[4]
	end
	return p1 == target and p2 == nil
end

-- Only sends a fire state order when the unit is not in that state already; orders are expensive
-- (AllowCommand/UnitCommand callins of every gadget plus the command queue), the state read is not.
local function setDroneFireState(unitID, fireState)
	if spGetUnitStates(unitID, false) ~= fireState then
		spGiveOrderToUnit(unitID, CMD_FIRE_STATE, fireState, 0)
	end
end

-- Elmos per frame a docking drone can cover at most (with margin); paces the approach checks.
local function droneApproachSpeed(unitDef)
	local approachSpeed = 2 * ((unitDef and unitDef.speed) or 0) / GAME_SPEED
	if approachSpeed < 1 then
		approachSpeed = 1
	end
	return approachSpeed
end

local function validCarrierAndDrone(unitID, subUnitID)
	if not carrierMetaList[unitID] then
		return false
	elseif not carrierMetaList[unitID].subUnitsList[subUnitID] then
		return false
	else
		return true
	end
end

local function dockUnitQueue(unitID, subUnitID)
	local validDrone = validCarrierAndDrone(unitID, subUnitID)
	if not validDrone then
		return
	elseif
		carrierMetaList[unitID].subUnitsList[subUnitID].activeDocking
		or not carrierMetaList[unitID].subUnitsList[subUnitID].dockingPiece
	then
		return
	end
	carrierQueuedDockingCount = carrierQueuedDockingCount + 1
	local dockData = carrierDockingList[carrierQueuedDockingCount] or {}
	dockData.ownerID = unitID
	dockData.subunitID = subUnitID
	carrierDockingList[carrierQueuedDockingCount] = dockData
	carrierMetaList[unitID].subUnitsList[subUnitID].activeDocking = true
end

local allyTeams = Spring.GetAllyTeamList()
-- Natural LOS also sets the radar and history bits, even when only the LOS bit is masked.
local VISIBLE = { los = true, radar = true, prevLos = true, contRadar = true }
local RADAR = { los = false, radar = true }
local HIDDEN = { los = false, radar = false, contRadar = false }
local FIRST_MASK_BIT = 16

-- Only read current LOS and radar. A drone may have spawned after the carrier left LOS.
local function carrierSight(carrierID, allyTeamID)
	local contact = (Spring.GetUnitLosState(carrierID, allyTeamID, true) or 0) % 4
	if contact % 2 == 1 then
		return VISIBLE
	end
	return contact == 2 and RADAR or HIDDEN
end

local function shareCarrierSight(carrierID, droneID, droneData)
	local masked = {}
	droneData.losMasks = masked
	for _, allyTeamID in ipairs(allyTeams) do
		local state = Spring.GetUnitLosState(droneID, allyTeamID, true)
		-- Leave allied units and existing overrides alone.
		if state and state < FIRST_MASK_BIT then
			masked[allyTeamID] = true
			Spring.SetUnitLosMask(droneID, allyTeamID, VISIBLE)
			Spring.SetUnitLosState(droneID, allyTeamID, carrierSight(carrierID, allyTeamID))
		end
	end
end

local function getCarrierDrone(carrierID, droneID)
	local carrier = carrierMetaList[carrierID]
	return carrier and carrier.subUnitsList[droneID]
end

-- Both newly spawned and returning drones attach here. Detachment can be deferred until GameFramePost.
function gadget:UnitLoaded(unitID, _unitDefID, _unitTeam, transportID)
	local drone = getCarrierDrone(transportID, unitID)
	if drone then
		shareCarrierSight(transportID, unitID, drone)
	end
end

local function restoreDroneSight(unitID, drone)
	if not drone.losMasks then
		return
	end
	-- Removing the mask immediately recalculates the drone's own LOS.
	spSetUnitUseAirLos(unitID, drone.isAirUnit)
	for allyTeamID in pairsNext, drone.losMasks do
		Spring.SetUnitLosMask(unitID, allyTeamID, 0)
	end
	drone.losMasks = nil
end

function gadget:UnitUnloaded(unitID, _unitDefID, _unitTeam, transportID)
	local drone = getCarrierDrone(transportID, unitID)
	if drone then
		restoreDroneSight(unitID, drone)
	end
end

local function updateDroneSight(_self, carrierID, _unitTeam, allyTeamID)
	local carrier = carrierMetaList[carrierID]
	if not carrier then
		return
	end
	local sight = carrierSight(carrierID, allyTeamID)
	for droneID, drone in pairsNext, carrier.subUnitsList do
		if drone.losMasks and drone.losMasks[allyTeamID] then
			Spring.SetUnitLosState(droneID, allyTeamID, sight)
		end
	end
end

gadget.UnitEnteredLos = updateDroneSight
gadget.UnitLeftLos = updateDroneSight
gadget.UnitEnteredRadar = updateDroneSight
gadget.UnitLeftRadar = updateDroneSight

local RemoveDrone ---@type function

local function releaseDrone(carrierID, subUnitID)
	spUnitDetach(subUnitID)
	mcDisable(subUnitID)
	local vx, vy, vz = spGetUnitVelocity(carrierID) ---@as number?
	if vx then
		spSetUnitVelocity(subUnitID, vx, vy, vz)
	end
	local carrierData = carrierMetaList[carrierID]
	local droneData = carrierData and carrierData.subUnitsList[subUnitID]
	if droneData then
		-- detaching resets noSelect
		if not carrierData.manualDrones then
			setDroneNoSelect(subUnitID, true)
		end
		spCallCOBScript(subUnitID, "Undocked", 0, carrierData.cobundockparam, droneData.dockingPiece)
	end
end

local function undockUnit(unitID, subUnitID)
	local validDrone = validCarrierAndDrone(unitID, subUnitID)
	if not validDrone then
		return
	else
		local droneMetaData = carrierMetaList[unitID].subUnitsList[subUnitID]
		local dronetype = droneMetaData.dronetype
		if
			droneMetaData.docked == true
			and not droneMetaData.stayDocked
			and not droneMetaData.activeSpawnSequence
			and dronetype ~= "infantry"
		then
			spSetUnitCOBValue(subUnitID, COB.ACTIVATION, 1)
			-- defer until the carrier moves this frame
			if inUnitDestroyed then
				releaseDrone(unitID, subUnitID)
			else
				deferredDroneReleases[subUnitID] = unitID
			end
			droneMetaData.docked = false
			carrierMetaList[unitID].activeDocking = false
			droneMetaData.activeDocking = false
			droneMetaData.activeUndockSequence = false
			local frame = spGetGameFrame()
			droneMetaData.lastLiftOff = frame

			if carrierMetaList[unitID].dockArmor then
				spSetUnitArmored(subUnitID, false, 1)
			end

			if dronetype == "printer" then
				restoreDroneSight(subUnitID, droneMetaData)
				setDroneNoSelect(subUnitID, false)
				spSetUnitRulesParam(subUnitID, "carrier_host_unit_id", nil, PRIVATE)
				RemoveDrone(unitID, subUnitID)
			end
		end
	end
end

local function undockSequence(unitID, subUnitID)
	local validDrone = validCarrierAndDrone(unitID, subUnitID)
	if not validDrone then
		return
	else
		local droneMetaData = carrierMetaList[unitID].subUnitsList[subUnitID]
		if droneMetaData.docked == true and not droneMetaData.stayDocked then
			if droneMetaData.activeUndockSequence == true then
				return
			elseif carrierMetaList[unitID].droneundocksequence then
				spCallCOBScript(unitID, "CarrierDroneUndockSequence", 0, subUnitID, droneMetaData.dockingPiece)
				spCallCOBScript(
					subUnitID,
					"DroneUndockSequence",
					0,
					carrierMetaList[unitID].cobundockparam,
					droneMetaData.dockingPiece
				)
				droneMetaData.activeUndockSequence = true
			else
				undockUnit(unitID, subUnitID)
			end
		end
	end
end

local function CobUndockSequenceFinished(unitID, unitDefID, team, subUnitID)
	local validDrone = validCarrierAndDrone(unitID, subUnitID)
	if not validDrone then
		return
	else
		undockUnit(unitID, subUnitID)
		return
	end
end

local function droneSpawnSequence(unitID, subUnitID)
	local validDrone = validCarrierAndDrone(unitID, subUnitID)
	if not validDrone then
		return
	else
		local droneMetaData = carrierMetaList[unitID].subUnitsList[subUnitID]
		if droneMetaData.docked == true and not droneMetaData.stayDocked then
			if droneMetaData.activeUndockSequence == true then
				return
			elseif carrierMetaList[unitID].droneundocksequence then
				spCallCOBScript(unitID, "CarrierDroneSpawnSequence", 0, subUnitID, droneMetaData.dockingPiece)
				spCallCOBScript(
					subUnitID,
					"droneSpawnSequence",
					0,
					carrierMetaList[unitID].cobundockparam,
					droneMetaData.dockingPiece
				)
				droneMetaData.activeUndockSequence = true
			else
				undockUnit(unitID, subUnitID)
			end
		end
	end
end

local function CobDroneSpawnSequenceFinished(unitID, unitDefID, team, subUnitID)
	local validDrone = validCarrierAndDrone(unitID, subUnitID)
	if not validDrone then
		return
	else
		local dockingPiece = carrierMetaList[unitID].subUnitsList[subUnitID].dockingPiece
		local pieceAngle = nil
		local _, pieceAngleResult = spCallCOBScript(unitID, "DroneDocked", 5, pieceAngle, dockingPiece)
		spCallCOBScript(subUnitID, "Docked", 0, carrierMetaList[unitID].cobdockparam, dockingPiece, pieceAngleResult)
		return
	end
end

local function addDroneToCarrier(ownerID, carrierData, dronetypeIndex, subUnitID)
	local dockingpiece
	spSetUnitRulesParam(subUnitID, "carrier_host_unit_id", ownerID, PRIVATE)
	local subUnitCount = carrierData.subUnitCount[dronetypeIndex]
	local subunitDefID = spGetUnitDefID(subUnitID)
	local subUnitDef = UnitDefs[subunitDefID]
	subUnitCount = subUnitCount + 1
	carrierData.subUnitCount[dronetypeIndex] = subUnitCount
	local dockingpieceindex
	for pieceIndex, piece in pairsNext, carrierData.availableSections[dronetypeIndex].availablePieces do
		if piece.dockingPieceAvailable then
			dockingpiece = piece.dockingPiece
			dockingpieceindex = pieceIndex
			carrierData.availableSections[dronetypeIndex].availablePieces[pieceIndex].dockingPieceAvailable = false
			break
		end
	end
	local _, droneMaxHealth = spGetUnitHealth(subUnitID)
	local droneData = {
		dronetype = carrierData.dronetypes[dronetypeIndex],
		dronetypeIndex = dronetypeIndex,
		active = true,
		docked = false,
		stayDocked = false,
		activeDocking = false,
		activeUndockSequence = false,
		activeSpawnSequence = false,
		inFormation = false,
		engaged = false,
		bomberStage = 0,
		lastBombing = 0,
		originalmaxrudder = subUnitDef.maxRudder,
		fighterStage = 0,
		dockingPiece = dockingpiece,
		dockingPieceIndex = dockingpieceindex,
		isAirUnit = subUnitDef.isAirUnit,
		originalMaxHealth = droneMaxHealth,
		droneAirTime = carrierData.droneAirTime[dronetypeIndex],
		lastLiftOff = 0,
		droneDockTime = carrierData.droneDockTime[dronetypeIndex],
		lastLanding = 0,
		remainingAmmo = 0,
		maxAmmo = carrierData.droneAmmo[dronetypeIndex],
		approachSpeed = droneApproachSpeed(subUnitDef),
	}
	droneData.bearing, droneData.bearingJitter =
		findFreeBearing(carrierData, dronetypeIndex, carrierData.maxunits[dronetypeIndex])
	carrierData.subUnitsList[subUnitID] = droneData
	if not droneCarrierIdList[subUnitID] then
		totalDroneCount = totalDroneCount + 1
	end
	droneCarrierIdList[subUnitID] = ownerID
	return dockingpiece
end

local function spawnUnit(spawnData)
	if spawnData then
		local validSurface = false
		if not spawnData.surface then
			validSurface = true
		elseif spawnData.x > 0 and spawnData.x < mapsizeX and spawnData.z > 0 and spawnData.z < mapsizeZ then
			local y = spGetGroundHeight(spawnData.x, spawnData.z)
			if stringFind(spawnData.surface, "LAND", 1, true) and y > 0 then
				validSurface = true
			elseif stringFind(spawnData.surface, "SEA", 1, true) and y <= 0 then
				validSurface = true
			end
		end

		local subUnitID = nil
		local ownerID = spawnData.ownerID
		local carrierData = carrierMetaList[spawnData.ownerID]
		if validSurface == true and ownerID then
			local stockpilecount = spGetUnitStockpile(spawnData.ownerID) or 0
			local stockpilechange = stockpilecount - carrierMetaList[spawnData.ownerID].stockpilecount
			local stockpiledMetal = 0
			local stockpiledEnergy = 0
			local startingDronesLeft = false

			if stockpilechange > 0 then
				stockpiledMetal = carrierData.metalperstockpile * stockpilechange --TODO: Make this the actual set stockpile values
				stockpiledEnergy = carrierData.energyperstockpile * stockpilechange -- TODO: Make this the actual set stockpile values
			end

			for dronetypeIndex, dronename in pairsNext, carrierData.dronenames do
				local carriedDroneType = carrierData.dronetypes[dronetypeIndex]
				local startingDroneCount = carrierData.startingDroneCount[dronetypeIndex]

				if
					not carrierData.usestockpile
					or carrierData.subUnitCount[dronetypeIndex] < stockpilecount
					or carrierData.startingWithDrones
				then
					if carrierData.printerUnitDefID and carriedDroneType == "printer" then
						dronename = carrierData.printerUnitDefID
					end

					if dronename == "none" then
					elseif carrierData.subUnitCount[dronetypeIndex] < carrierData.maxunits[dronetypeIndex] then
						local metalCost
						local energyCost
						if carrierData.metalCost[dronetypeIndex] and carrierData.energyCost[dronetypeIndex] then
							metalCost = carrierData.metalCost[dronetypeIndex]
							energyCost = carrierData.energyCost[dronetypeIndex]
						else
							local subUnitDef = UnitDefNames[dronename]
							if subUnitDef then
								metalCost = subUnitDef.metalCost
								energyCost = subUnitDef.energyCost
							else
								metalCost = 0
								energyCost = 0
							end
						end
						---

						if carrierData.startingWithDrones then
							if startingDroneCount > 0 then
								subUnitID =
									spCreateUnit(dronename, spawnData.x, spawnData.y, spawnData.z, 0, spawnData.teamID)
								if subUnitID then
									startingDroneCount = startingDroneCount - 1
									if carrierData.usestockpile then
										local stockpile, _, stockpilepercentage = spGetUnitStockpile(ownerID)
										stockpile = stockpile + 1
										spSetUnitStockpile(ownerID, stockpile, stockpilepercentage)
										spGiveOrderToUnit(ownerID, CMD.STOCKPILE, {}, { "right" })
										carrierMetaList[ownerID].stockpilecount = carrierMetaList[ownerID].stockpilecount
											+ 1
									end
									if startingDroneCount > 0 then
										startingDronesLeft = true
									end
									carrierData.startingDroneCount[dronetypeIndex] = startingDroneCount
								end
							end
						elseif carrierData.usestockpile and stockpilecount > 0 then
							if stockpiledMetal >= metalCost and stockpiledEnergy >= energyCost then
								subUnitID =
									spCreateUnit(dronename, spawnData.x, spawnData.y, spawnData.z, 0, spawnData.teamID)
								stockpiledMetal = stockpiledMetal - metalCost
								stockpiledEnergy = stockpiledEnergy - energyCost
								if subUnitID then
									carrierData.stockpilecount = carrierData.stockpilecount + 1
								else
									local teamID = spawnData.teamID
									spSetUnitStockpile(ownerID, stockpilecount - 1)
									spGiveOrderToUnit(ownerID, CMD_STOCKPILE, {}, 0)
									-- AddTeamResource would scale the refund by the team's income multiplier.
									local metal = spGetTeamResources(teamID, "metal") ---@as number
									local energy = spGetTeamResources(teamID, "energy") ---@as number
									Spring.SetTeamResource(teamID, "metal", metal + carrierData.metalperstockpile)
									Spring.SetTeamResource(teamID, "energy", energy + carrierData.energyperstockpile)
								end
							end
						else
							local availableMetal = spGetTeamResources(spawnData.teamID, "metal")
							local availableEnergy = spGetTeamResources(spawnData.teamID, "energy")
							if availableMetal > metalCost and availableEnergy > energyCost then
								subUnitID =
									spCreateUnit(dronename, spawnData.x, spawnData.y, spawnData.z, 0, spawnData.teamID)
								if subUnitID then
									spUseTeamResource(spawnData.teamID, "metal", metalCost)
									spUseTeamResource(spawnData.teamID, "energy", energyCost)
								end
							end
						end

						------

						if not subUnitID then
							-- unit limit hit or invalid spawn surface
							return
						end

						local dockingpiece = addDroneToCarrier(ownerID, carrierData, dronetypeIndex, subUnitID)

						mcEnable(subUnitID)
						if not dockingpiece then
							mcSetPosition(subUnitID, spawnData.x, spawnData.y, spawnData.z)
						else
							--try to spawn in free dock point (offset relative to unit)
							local dockPointx
							local dockPointy
							local dockPointz

							local carrierx
							local carriery
							local carrierz
							dockPointx, dockPointy, dockPointz = spGetUnitPiecePosition(ownerID, dockingpiece) --Spring.GetUnitPieceInfo (ownerID, dockingpieceindex)
							carrierx, carriery, carrierz = spGetUnitPosition(ownerID)
							mcSetPosition(
								subUnitID,
								carrierx + dockPointx,
								carriery + dockPointy,
								carrierz + dockPointz
							)
						end
						mcDisable(subUnitID)

						local droneMetaData = carrierData.subUnitsList[subUnitID]
						if carrierData.docking and droneMetaData.dockingPiece then
							spUnitAttach(ownerID, subUnitID, droneMetaData.dockingPiece)
							spGiveOrderToUnit(subUnitID, CMD.STOP, {}, 0)
							spGiveOrderToUnit(subUnitID, CMD.FIRE_STATE, 0, 0)
							mcDisable(subUnitID)
							spSetUnitVelocity(subUnitID, 0, 0, 0)
							if not carrierData.manualDrones then
								setDroneNoSelect(subUnitID, true)
							end

							droneMetaData.docked = true
							droneMetaData.activeDocking = false
							if carrierData.dockArmor then
								spSetUnitArmored(subUnitID, true, carrierMetaList[ownerID].dockArmor)
							end
							Spring.SetUnitCOBValue(subUnitID, COB.ACTIVATION, 0)
							if carrierData.activeSpawnSequence then
								droneSpawnSequence(ownerID, subUnitID)
								droneMetaData.activeSpawnSequence = true
							else
								local pieceAngle = nil
								local _, pieceAngleResult =
									spCallCOBScript(ownerID, "DroneDocked", 5, pieceAngle, droneMetaData.dockingPiece)
								spCallCOBScript(
									subUnitID,
									"Docked",
									0,
									carrierData.cobdockparam,
									droneMetaData.dockingPiece,
									pieceAngleResult
								)
							end
						else
							spGiveOrderToUnit(subUnitID, CMD.MOVE, { spawnData.x, spawnData.y, spawnData.z }, 0)
							spSetUnitUseAirLos(subUnitID, droneMetaData.isAirUnit)
						end

						if not carrierData.manualDrones then
							setDroneNoSelect(subUnitID, true)
						end
					elseif carriedDroneType == "printer" and carrierData.docking then
						for subUnitID, value in pairsNext, carrierData.subUnitsList do
							if
								carrierData.subUnitsList[subUnitID]
								and carrierData.subUnitsList[subUnitID].dronetype == "printer"
							then
								undockSequence(ownerID, subUnitID)
							end
						end
					end
				end
			end
			carrierData.startingWithDrones = startingDronesLeft
		end
	end
end

local function attachToNewCarrier(newCarrier, subUnitID, dronetypeIndex)
	local newCarrierData = carrierMetaList[newCarrier]
	if newCarrierData then
		addDroneToCarrier(newCarrier, newCarrierData, dronetypeIndex, subUnitID)
		if newCarrierData.usestockpile then
			-- the evolved unit inherits the stockpile itself
			newCarrierData.stockpilecount = newCarrierData.stockpilecount + 1
		end
	else
		local oldCarrierID = Spring.GetUnitRulesParam(subUnitID, "carrier_host_unit_id")
		if oldCarrierID and carrierMetaList[oldCarrierID] then
			carrierMetaList[newCarrier] = carrierMetaList[oldCarrierID]
			carrierMetaList[newCarrier].docking = nil
			carrierMetaList[newCarrier].subInitialSpawnData.ownerID = newCarrier
		end
	end
end

---@return UnitID?
local function findParasiteHost(carrierData, subUnitID)
	local droneTeam = spGetUnitTeam(subUnitID) ---@as TeamID
	local droneX, _, droneZ = spGetUnitPosition(subUnitID) ---@as number, number, number
	local hostID, hostDistance
	for _, candidateID in pairsNext, spGetUnitsInCylinder(droneX, droneZ, carrierData.controlRadius) do
		if
			candidateID ~= subUnitID
			and candidateID ~= carrierData.subInitialSpawnData.ownerID
			and not carrierMetaList[candidateID]
			and not droneCarrierIdList[candidateID]
			and not droneMetaList[candidateID]
			and not spGetUnitIsBeingBuilt(candidateID)
		then
			local allied = spAreTeamsAllied(droneTeam, spGetUnitTeam(candidateID) --[[@as TeamID]])
			if carrierData.parasite == "all" or (carrierData.parasite == "ally") == allied then
				local candidateX, _, candidateZ = spGetUnitPosition(candidateID) ---@as number, number, number
				local distance = diag(candidateX - droneX, candidateZ - droneZ)
				if not hostDistance or distance < hostDistance then
					hostID, hostDistance = candidateID, distance
				end
			end
		end
	end
	return hostID
end

local function attachDroneToParasiteHost(hostID, carrierData, subUnitID, droneMetaData)
	local hostTeam = spGetUnitTeam(hostID)
	local hostX, hostY, hostZ = spGetUnitPosition(hostID)
	local hostData = {}
	for key, value in pairsNext, carrierData do
		hostData[key] = value
	end
	hostData.subInitialSpawnData = { ownerID = hostID, teamID = hostTeam, x = hostX, y = hostY, z = hostZ }
	hostData.subUnitsList = { [subUnitID] = droneMetaData }
	hostData.subUnitCount = {}
	for dronetypeIndex in pairsNext, carrierData.dronenames do
		hostData.subUnitCount[dronetypeIndex] = 0
	end
	hostData.subUnitCount[droneMetaData.dronetypeIndex] = 1
	hostData.spawnRateFrames = 0
	hostData.startingWithDrones = false
	hostData.usestockpile = nil
	hostData.docking = nil
	hostData.activeDocking = false
	hostData.activeRecall = false
	carrierMetaList[hostID] = hostData

	droneMetaData.docked = false
	droneMetaData.stayDocked = false
	droneMetaData.activeDocking = false
	droneMetaData.dockingPiece = nil
	droneMetaData.dockingPieceIndex = nil
	droneCarrierIdList[subUnitID] = hostID
	spSetUnitRulesParam(subUnitID, "carrier_host_unit_id", hostID, PRIVATE)
end

local function removeEmptyParasiteHost(carrierID)
	local carrierData = carrierMetaList[carrierID]
	if carrierData and pairsNext(carrierData.subUnitsList) == nil and not carrierDefs[spGetUnitDefID(carrierID)] then
		carrierMetaList[carrierID] = nil
	end
end

local function applyCarrierDeaththroe(carrierData, subUnitID, droneMetaData)
	local standalone = false
	local wild = false
	if carrierData.carrierDeaththroe == "death" then
		spDestroyUnit(subUnitID, true)
	elseif carrierData.carrierDeaththroe == "capture" then
		standalone = true
		local spawnData = carrierData.subInitialSpawnData
		local isCaptured = not spAreTeamsAllied(spGetUnitTeam(subUnitID) --[[@as TeamID]], spawnData.teamID)
		local enemyunitID =
			spGetUnitNearestEnemy(isCaptured and spawnData.ownerID or subUnitID, carrierData.controlRadius)
		if enemyunitID and spGetUnitTeam(enemyunitID) ~= spGetUnitTeam(subUnitID) then
			spTransferUnit(subUnitID, spGetUnitTeam(enemyunitID), false)
		end
	elseif carrierData.carrierDeaththroe == "control" then
		standalone = true
	elseif carrierData.carrierDeaththroe == "release" then
		standalone = true
		wild = true
	elseif carrierData.carrierDeaththroe == "parasite" then
		local hostID = findParasiteHost(carrierData, subUnitID)
		if hostID then
			attachDroneToParasiteHost(hostID, carrierData, subUnitID, droneMetaData)
		else
			standalone = true
		end
	end

	if standalone then
		if not wild then
			setDroneNoSelect(subUnitID, false)
		end
		spSetUnitRulesParam(subUnitID, "carrier_host_unit_id", nil, PRIVATE)
		droneCarrierIdList[subUnitID] = nil
		local droneData = {
			active = true,
			docked = false,
			stayDocked = false,
			inFormation = false,
			activeDocking = false,
			engaged = false,
			wild = wild,
			decayRate = carrierData.deathdecayRate,
			idleRadius = carrierData.radius,
			originalMaxHealth = droneMetaData.originalMaxHealth,
			lastOrderUpdate = 0,
			droneAirTime = droneMetaData.droneAirTime * 0.5,
			lastLiftOff = droneMetaData.lastLiftOff,
			remainingAmmo = droneMetaData.remainingAmmo,
			maxAmmo = droneMetaData.maxAmmo,
		}
		droneMetaList[subUnitID] = droneData
	end
end

---@return UnitID?, integer?
local function findAlliedCarrier(subUnitID)
	local droneTeam = spGetUnitTeam(subUnitID) ---@as TeamID
	local droneName = UnitDefs[spGetUnitDefID(subUnitID)].name
	local droneX, _, droneZ = spGetUnitPosition(subUnitID) ---@as number, number, number
	local nearestCarrierID, nearestDronetypeIndex, nearestDistance
	for carrierID, carrierData in pairsNext, carrierMetaList do
		if
			carrierData.wasBuilt
			and carrierDefs[spGetUnitDefID(carrierID)]
			and spAreTeamsAllied(droneTeam, spGetUnitTeam(carrierID) --[[@as TeamID]])
		then
			for dronetypeIndex, dronename in pairsNext, carrierData.dronenames do
				if
					dronename == droneName
					and carrierData.subUnitCount[dronetypeIndex] < carrierData.maxunits[dronetypeIndex]
				then
					local carrierX, _, carrierZ = spGetUnitPosition(carrierID) ---@as number, number, number
					local distance = diag(carrierX - droneX, carrierZ - droneZ)
					if
						distance <= carrierData.controlRadius and (not nearestDistance or distance < nearestDistance)
					then
						nearestCarrierID, nearestDronetypeIndex, nearestDistance = carrierID, dronetypeIndex, distance
					end
				end
			end
		end
	end
	return nearestCarrierID, nearestDronetypeIndex
end

local function attachDroneToAlliedCarrier(carrierID, dronetypeIndex, subUnitID)
	local carrierData = carrierMetaList[carrierID]
	addDroneToCarrier(carrierID, carrierData, dronetypeIndex, subUnitID)
	if carrierData.usestockpile then
		local stockpile, _, stockpilepercentage = spGetUnitStockpile(carrierID) ---@as integer, integer, number
		spSetUnitStockpile(carrierID, stockpile + 1, stockpilepercentage)
		spGiveOrderToUnit(carrierID, CMD.STOCKPILE, {}, { "right" })
		carrierData.stockpilecount = carrierData.stockpilecount + 1
	end
	if not carrierData.manualDrones then
		setDroneNoSelect(subUnitID, true)
	end
end

local function releaseCapturedDrone(carrierID, subUnitID)
	local carrierData = carrierMetaList[carrierID] ---@as table
	local allied =
		spAreTeamsAllied(spGetUnitTeam(subUnitID) --[[@as TeamID]], spGetUnitTeam(carrierID) --[[@as TeamID]])
	if carrierDefs[spGetUnitDefID(carrierID)] then
		if allied then
			return
		end
	elseif carrierData.parasite == "all" or (carrierData.parasite == "ally") == allied then
		return
	end
	local droneMetaData = carrierData.subUnitsList[subUnitID]
	deferredDroneReleases[subUnitID] = nil
	if spGetUnitTransporter(subUnitID) == carrierID then
		releaseDrone(carrierID, subUnitID)
		spSetUnitCOBValue(subUnitID, COB.ACTIVATION, 1)
		droneMetaData.lastLiftOff = spGetGameFrame()
		if carrierData.dockArmor then
			spSetUnitArmored(subUnitID, false, 1)
		end
	end
	RemoveDrone(carrierID, subUnitID)

	local alliedCarrierID, dronetypeIndex = findAlliedCarrier(subUnitID)
	if alliedCarrierID then
		attachDroneToAlliedCarrier(alliedCarrierID, dronetypeIndex, subUnitID)
	else
		applyCarrierDeaththroe(carrierData, subUnitID, droneMetaData)
		if droneMetaList[subUnitID] or droneCarrierIdList[subUnitID] then
			totalDroneCount = totalDroneCount + 1
		end
	end
end

function gadget:UnitCreated(unitID, unitDefID, unitTeam)
	local carrierDef = carrierDefs[unitDefID]
	if not carrierDef or carrierMetaList[unitID] then
		return
	end
	local i = carrierDef.weaponIndex
	local spawnDef = spawnDefs[carrierDef.weaponDefID]

	local spawnData = {}
	local x, y, z = spGetUnitPosition(unitID)
	spawnData.x = x
	spawnData.y = y
	spawnData.z = z
	spawnData.ownerID = unitID
	spawnData.teamID = unitTeam
	spawnData.surface = spawnDef.surface

	local dronenames = spawnDef.name
	local dronetypes = spawnDef.dronetype
	local dockingsections = spawnDef.dockingsections
	local maxunits = spawnDef.maxunits
	local startingDroneCount = spawnDef.startingDroneCount
	local metalCost = spawnDef.metalPerUnit
	local energyCost = spawnDef.energyPerUnit
	local droneAirTime = spawnDef.droneAirTime
	local droneDockTime = spawnDef.droneDockTime
	local droneAmmo = spawnDef.droneAmmo

	local availableSections = {}

	local f = spGetGameFrame()

	for sectionIndex, dockingpieces in pairs(dockingsections) do
		local availableSectionsData = {
			availablePieces = {},
		}
		local availablePieces = {}
		local piecenumbers = strSplit(dockingpieces)
		for pieceindex, piecenumber in pairs(piecenumbers) do
			availablePieces[pieceindex] = {
				dockingPieceAvailable = true,
				dockingPieceIndex = pieceindex,
				dockingPiece = tonumber(piecenumber),
			}
		end
		availableSectionsData.availablePieces = availablePieces
		availableSections[sectionIndex] = availableSectionsData
	end

	local carrierData = {
		dronenames = dronenames,
		dronetypes = dronetypes,
		radius = tonumber(spawnDef.minRadius) or 65535,
		controlRadius = tonumber(spawnDef.radius) or 65535,
		subUnitsList = {}, -- list of subUnitIDs owned by this unit.
		subUnitCount = {},
		subInitialSpawnData = spawnData,
		spawnRateFrames = tonumber(spawnDef.spawnRate) * 30 or 30,
		lastSpawn = f,
		lastOrderUpdate = 0,
		lastUpdateFrame = f,
		maxunits = {},
		startingDroneCount = {},
		startingWithDrones = false,
		wasBuilt = false,
		metalCost = {},
		energyCost = {},
		docking = tonumber(spawnDef.docking),
		dockRadius = tonumber(spawnDef.dockingRadius) or 100,
		dockHelperSpeed = tonumber(spawnDef.dockingHelperSpeed) or 10,
		dockArmor = tonumber(spawnDef.dockingArmor),
		dockedHealRate = tonumber(spawnDef.dockingHealrate) or 0,
		dockToHealThreshold = tonumber(spawnDef.dockToHealThreshold) or 30,
		attackFormationSpread = tonumber(spawnDef.attackFormationSpread) or 0,
		attackFormationOffset = tonumber(spawnDef.attackFormationOffset) or 0,
		decayRate = tonumber(spawnDef.decayRate) or 0,
		deathdecayRate = tonumber(spawnDef.deathdecayRate) or tonumber(spawnDef.decayRate) or 0,
		activeDocking = false, --currently not in use
		activeRecall = false,
		dirty = false, -- a command arrived since the last drone update
		activeSpawning = 1,
		availableSections = availableSections,
		carrierDeaththroe = spawnDef.carrierdeaththroe or "death",
		parasite = spawnDef.parasite or "all",
		holdfireRadius = spawnDef.holdfireRadius or 0,
		droneminimumidleradius = spawnDef.droneminimumidleradius or 0,
		dronebombingruns = tonumber(spawnDef.dronebombingruns) or 1,
		dronebombingoffset = tonumber(spawnDef.dronebombingoffset) or 0.5,
		dronebombingside = 1,
		dronebomberinterval = tonumber(spawnDef.dronebomberinterval) or 2,
		dronebombertimer = 0,
		dronebomberminengagementrange = tonumber(spawnDef.dronebomberminengagementrange) or 200,
		manualDrones = tonumber(spawnDef.manualDrones),
		weaponNr = i,
		stockpilelimit = tonumber(spawnDef.stockpilelimit) or 0,
		usestockpile = tonumber(spawnDef.usestockpile),
		stockpilecount = 0,
		metalperstockpile = tonumber(spawnDef.metalperstockpile) or 0,
		energyperstockpile = tonumber(spawnDef.energyperstockpile) or 0,
		cobdockparam = tonumber(spawnDef.cobdockparam) or 0,
		cobundockparam = tonumber(spawnDef.cobundockparam) or 0,
		droneundocksequence = tonumber(spawnDef.droneundocksequence),
		printerUnitDefID = nil,
		droneAirTime = {},
		droneDockTime = {},
		droneAmmo = {},
	}
	for dronetypeIndex, _ in pairs(carrierData.dronenames) do
		carrierData.subUnitCount[dronetypeIndex] = 0
		carrierData.maxunits[dronetypeIndex] = tonumber(maxunits[dronetypeIndex]) or 1
		carrierData.startingDroneCount[dronetypeIndex] = tonumber(startingDroneCount[dronetypeIndex]) or 0
		carrierData.metalCost[dronetypeIndex] = tonumber(metalCost[dronetypeIndex])
		carrierData.energyCost[dronetypeIndex] = tonumber(energyCost[dronetypeIndex])
		carrierData.droneAirTime[dronetypeIndex] = droneAirTime[dronetypeIndex]
			and tonumber(droneAirTime[dronetypeIndex]) * 30
		carrierData.droneDockTime[dronetypeIndex] = droneDockTime[dronetypeIndex]
			and tonumber(droneDockTime[dronetypeIndex]) * 30
		carrierData.droneAmmo[dronetypeIndex] = tonumber(droneAmmo[dronetypeIndex])

		if carrierData.startingDroneCount[dronetypeIndex] > 0 then
			carrierData.startingWithDrones = true
		end
	end
	carrierMetaList[unitID] = carrierData
	local states = spGetUnitStates(unitID)
	if states then
		carrierData.cachedFireState = states.firestate
		carrierData.cachedMoveState = states.movestate
	end
	--spSetUnitRulesParam(unitID, "is_carrier_unit", "enabled", PRIVATE)
	if not carrierData.usestockpile then
		InsertUnitCmdDesc(unitID, 500, spawnCmd) --temporary
	end
end

function gadget:AllowUnitTransfer(unitID, unitDefID, oldTeam, newTeam, capture)
	local carrierData = carrierMetaList[unitID]
	if capture or not carrierData or GG.IsTransferForced(newTeam) then
		return true
	end
	local unitCount = 1
	for subUnitID in pairsNext, carrierData.subUnitsList do
		local subUnitTeam = spGetUnitTeam(subUnitID) ---@as TeamID
		if subUnitTeam ~= newTeam and spAreTeamsAllied(subUnitTeam, oldTeam) then
			unitCount = unitCount + 1
		end
	end
	return BAR.Utilities.CanTeamReceiveUnits(newTeam, unitCount)
end

function gadget:UnitGiven(unitID, unitDefID, unitTeam, oldTeam)
	if carrierMetaList[unitID] then
		carrierMetaList[unitID].subInitialSpawnData.teamID = unitTeam
		local given = spAreTeamsAllied(unitTeam, oldTeam)
		for subUnitID, value in pairsNext, carrierMetaList[unitID].subUnitsList do
			local subUnitTeam = spGetUnitTeam(subUnitID) ---@as TeamID
			if subUnitTeam ~= unitTeam and spAreTeamsAllied(subUnitTeam, oldTeam) then
				spTransferUnit(subUnitID, unitTeam, given)
			end
		end
	end
	local carrierID = droneCarrierIdList[unitID]
	if carrierID then
		-- Recoil resets the drone's LOS masks even on an allied share.
		local drone = getCarrierDrone(carrierID, unitID)
		if drone and drone.losMasks then
			shareCarrierSight(carrierID, unitID, drone)
		end
		givenDrones[unitID] = true
	end
end

if hasBomberDrones then
	function gadget:UnitCmdDone(unitID, unitDefID, unitTeam, cmdID, cmdParams, cmdOpts, cmdTag)
		local carrierUnitID = droneCarrierIdList[unitID]
		local carrierMetaData = carrierUnitID and carrierMetaList[carrierUnitID]
		local droneMetaData = carrierMetaData and carrierMetaData.subUnitsList[unitID]
		if not droneMetaData or droneMetaData.dronetype ~= "bomber" then
			return
		end
		local bomberStage = droneMetaData.bomberStage
		if (cmdID == CMD_MOVE or cmdID == CMD_ATTACK) and bomberStage > 0 then
			if not carrierMetaData.docking and bomberStage >= 4 + carrierMetaData.dronebombingruns then
				bomberStage = 0
			elseif bomberStage < 3 then
				bomberStage = bomberStage + 1
			end
			droneMetaData.bomberStage = bomberStage
		end
	end
end

if hasAmmoDrones or hasBomberDrones then
	local mcSetAirMoveTypeData = Spring.MoveCtrl.SetAirMoveTypeData

	function gadget:ProjectileCreated(proID, proOwnerID, proWeaponDefID)
		if not proOwnerID then
			return
		end
		local carrierUnitID = droneCarrierIdList[proOwnerID]
		local droneMetaData
		if carrierUnitID then
			local carrierMetaData = carrierMetaList[carrierUnitID]
			droneMetaData = carrierMetaData and carrierMetaData.subUnitsList[proOwnerID]
		end
		if not droneMetaData then
			droneMetaData = droneMetaList[proOwnerID]
			if not droneMetaData then
				return
			end
		end
		if droneMetaData.maxAmmo > 0 then
			local ammo = droneMetaData.remainingAmmo - 1
			if ammo <= 0 then
				spGiveOrderToUnit(proOwnerID, CMD_FIRE_STATE, 0, 0)
				spGiveOrderToUnit(proOwnerID, CMD_STOP, {}, 0)
				if carrierUnitID then
					dockUnitQueue(carrierUnitID, proOwnerID)
				end
			end
			droneMetaData.remainingAmmo = ammo
		end

		if carrierUnitID and droneMetaData.dronetype == "bomber" then
			local bomberStage = droneMetaData.bomberStage
			local lastBombing = droneMetaData.lastBombing
			if bomberStage > 0 then
				local currentTime = spGetGameSeconds()
				if (currentTime - lastBombing) >= 4 then
					mcSetAirMoveTypeData(proOwnerID, "maxRudder", droneMetaData.originalmaxrudder)
					bomberStage = bomberStage + 1
					lastBombing = spGetGameSeconds()
				end
				droneMetaData.bomberStage = bomberStage
				droneMetaData.lastBombing = lastBombing
			end
		end
	end
end

function gadget:AllowCommand(
	unitID,
	unitDefID,
	teamID,
	cmdID,
	cmdParams,
	cmdOptions,
	cmdTag,
	playerID,
	fromSynced,
	fromLua
)
	-- accepts: CMD_CARRIER_SPAWN_ONOFF
	if carrierMetaList[unitID] then
		if not carrierMetaList[unitID].usestockpile then
			local cmdDescID = FindUnitCmdDesc(unitID, CMD_CARRIER_SPAWN_ONOFF)
			spawnCmd.params[1] = cmdParams[1]
			EditUnitCmdDesc(unitID, cmdDescID, spawnCmd)
			carrierMetaList[unitID].activeSpawning = cmdParams[1]
			spawnCmd.params[1] = 1
			return false
		end
	end
	return true
end

function RemoveDrone(carrierUnitID, unitID)
	if carrierMetaList[carrierUnitID].subUnitsList[unitID] then
		local droneMetaData = carrierMetaList[carrierUnitID].subUnitsList[unitID] ---@as table
		local dronetypeIndex = droneMetaData.dronetypeIndex ---@as integer?
		local dockingPieceIndex = droneMetaData.dockingPieceIndex ---@as integer?
		if dronetypeIndex then
			if dockingPieceIndex then
				carrierMetaList[carrierUnitID].availableSections[dronetypeIndex].availablePieces[dockingPieceIndex].dockingPieceAvailable =
					true
			end
			carrierMetaList[carrierUnitID].subUnitCount[dronetypeIndex] = carrierMetaList[carrierUnitID].subUnitCount[dronetypeIndex]
				- 1
			if carrierMetaList[carrierUnitID].usestockpile and carrierMetaList[carrierUnitID].stockpilecount > 0 then
				local stockpile, _, stockpilepercentage = spGetUnitStockpile(carrierUnitID)
				if stockpile > 0 then
					stockpile = stockpile - 1
					spSetUnitStockpile(carrierUnitID, stockpile, stockpilepercentage)
					spGiveOrderToUnit(carrierUnitID, CMD.STOCKPILE, {}, 0)
				end
				carrierMetaList[carrierUnitID].stockpilecount = carrierMetaList[carrierUnitID].stockpilecount - 1
			end
		end
		if
			carrierMetaList[carrierUnitID]
			and carrierMetaList[carrierUnitID].subUnitsList
			and carrierMetaList[carrierUnitID].subUnitsList[unitID]
		then
			carrierMetaList[carrierUnitID].subUnitsList[unitID] = nil
			totalDroneCount = totalDroneCount - 1
			if droneCarrierIdList[unitID] then
				droneCarrierIdList[unitID] = nil
			end
			removeEmptyParasiteHost(carrierUnitID)
		end
	end
end

function gadget:UnitStunned(unitID, unitDefID, unitTeam, stunned)
	local altitudeRate = hoveringDroneAltitudeRate[unitDefID]
	if not altitudeRate then
		return
	end

	-- Gunships specifically hover at level unless we drop them after an EMP.
	-- TODO: Probably should be a more general fix. Appropriate for drones though.
	local wantedHeight = stunnedDroneHeights[unitID]
	if stunned then
		if not wantedHeight and not spGetUnitTransporter(unitID) then
			stunnedDroneHeights[unitID] = (spGetUnitMoveTypeData(unitID)--[[@as table]]).wantedHeight
			mcSetGunshipMoveTypeData(unitID, { wantedHeight = 0, altitudeRate = STUNNED_HOVER_DESCEND_SPEED }) -- maybe check waterlevel?
		end
	elseif wantedHeight then
		stunnedDroneHeights[unitID] = nil
		mcSetGunshipMoveTypeData(unitID, { wantedHeight = wantedHeight, altitudeRate = altitudeRate })
	end
end

function gadget:UnitDestroyed(unitID, unitDefID, unitTeam, attackerID, attackerDefID, attackerTeam, weaponDefID)
	inUnitDestroyed = true
	local carrierUnitID = droneCarrierIdList[unitID]

	if carrierUnitID and carrierMetaList[carrierUnitID] then
		RemoveDrone(carrierUnitID, unitID)
	end

	if droneMetaList[unitID] then
		droneMetaList[unitID] = nil
		totalDroneCount = totalDroneCount - 1
	end

	deferredDroneReleases[unitID] = nil
	givenDrones[unitID] = nil
	stunnedDroneHeights[unitID] = nil
	if carrierMetaList[unitID] then
		for subUnitID, carrierID in pairsNext, deferredDroneReleases do
			if carrierID == unitID then
				deferredDroneReleases[subUnitID] = nil
				releaseDrone(unitID, subUnitID)
			end
		end

		local evolvedCarrierID = spGetUnitRulesParam(unitID, "unit_evolved")

		if carrierMetaList[unitID].subUnitsList then
			for subUnitID, droneMetaData in pairsNext, safe(carrierMetaList[unitID].subUnitsList) do
				if carrierMetaList[unitID].subUnitsList[subUnitID] then
					-- Carrier death can detach a drone without UnitUnloaded.
					restoreDroneSight(subUnitID, droneMetaData)
					if evolvedCarrierID then
						undockSequence(unitID, subUnitID)
						attachToNewCarrier(evolvedCarrierID, subUnitID, droneMetaData.dronetypeIndex)
					else
						applyCarrierDeaththroe(carrierMetaList[unitID], subUnitID, droneMetaData)
					end
				end
			end
		end
		carrierMetaList[unitID] = nil
	end

	inUnitDestroyed = false
end

local function updateStandaloneDrones(frame)
	local resourceFrames = (frame - previousHealFrame) / 30
	for unitID, droneData in pairsNext, safe(droneMetaList) do
		if droneData.wild then
			-- move around unless in combat
			local dronex, droney, dronez = spGetUnitPosition(unitID)
			if not dronez then -- this can happen so make sure its dealt with
				gadget:UnitDestroyed(unitID)
			elseif
				(droneData.maxAmmo > 0 and droneData.remainingAmmo <= 0)
				or (droneData.droneAirTime and ((droneData.droneAirTime + droneData.lastLiftOff) < frame))
			then
				spDestroyUnit(unitID, false)
			else
				-- if currently fighting
				local engaged = findCombatCommand(unitID, true, false) ~= nil

				droneData.engaged = engaged
				if not engaged and ((DEFAULT_UPDATE_ORDER_FREQUENCY + droneData.lastOrderUpdate) < frame) then
					local idleRadius = droneData.idleRadius * 0.2
					droneData.lastOrderUpdate = frame
					local rx, rz = getBearingPoint(droneData, 5)
					spGiveOrderToUnit(
						unitID,
						CMD.MOVE,
						{ dronex + rx * idleRadius, droney, dronez + rz * idleRadius },
						0
					)
				end
			end
		end

		if droneData.decayRate > 0 then
			local droneCurrentHealth, _ = spGetUnitHealth(unitID)
			healUnit(unitID, -droneData.decayRate, resourceFrames, droneCurrentHealth, droneData.originalMaxHealth)
		end
	end
end

local function updateCarrier(carrierID, carrierMetaData, frame)
	local carrierx, carriery, carrierz = spGetUnitPosition(carrierID)
	local _, _, _, carrierSpeed = spGetUnitVelocity(carrierID)
	local carrierMoving = carrierSpeed and carrierSpeed >= CARRIER_STOPPED_SPEED
	if not carrierx then
		if not inUnitDestroyed then
			gadget:UnitDestroyed(carrierID)
		end
		return
	end
	local cmdID, _, _, cmdParam_1, cmdParam_2, cmdParam_3 = spGetUnitCurrentCommand(carrierID)
	local droneSendDistance = nil
	local targetx, targety, targetz
	local target
	local idleTarget
	local recallDrones = carrierMetaData.activeRecall
	local attackOrder = false
	local fightOrder = false
	local setTargetOrder = false
	local aggressiveDrones = false
	local cachedFireState = carrierMetaData.cachedFireState or 2
	local cachedMoveState = carrierMetaData.cachedMoveState or 1

	local idleRadius = carrierMetaData.radius
	if cachedFireState == 0 then
		idleRadius = carrierMetaData.holdfireRadius
	elseif cachedFireState == 2 then
		aggressiveDrones = true
	end
	if cachedMoveState == 0 then
		idleRadius = 0
	elseif cachedMoveState == 1 and idleRadius > 0 then
		idleRadius = 200
	end

	if carrierMetaData.docking then
	elseif idleRadius == 0 then
		idleRadius = carrierMetaData.droneminimumidleradius
	end

	local weapontargettype, _, weapontarget = spGetUnitWeaponTarget(carrierID, carrierMetaData.weaponNr)

	--Handles an attack order given to the carrier.
	if not recallDrones and cmdID == CMD.ATTACK or weapontarget then
		if cmdID == CMD.ATTACK then
			if cmdParam_1 and not cmdParam_2 then
				target = cmdParam_1
				targetx, targety, targetz = spGetUnitPosition(cmdParam_1)
			else
				target = { cmdParam_1, cmdParam_2, cmdParam_3 }
				targetx, targety, targetz = cmdParam_1, cmdParam_2, cmdParam_3
				fightOrder = true
			end
		elseif weapontargettype == 1 then
			target = weapontarget
			targetx, targety, targetz = spGetUnitPosition(weapontarget)
		end
		if targetx and carrierx then
			droneSendDistance = diag((carrierx - targetx), (carrierz - targetz))
			attackOrder = true --attack order overrides set target
		end
	end

	--Handles a fight order given to the carrier.
	if not recallDrones and cmdID == CMD.FIGHT then
		targetx, targety, targetz = cmdParam_1, cmdParam_2, cmdParam_3
		target = { cmdParam_1, cmdParam_2, cmdParam_3 }
		if targetx and carrierx then
			droneSendDistance = diag((carrierx - targetx), (carrierz - targetz))
		end
		fightOrder = true
	end

	--Handles a setTarget order given to the carrier.
	if not recallDrones and not attackOrder then
		local targetType, _, setTarget = spGetUnitWeaponTarget(carrierID, 1)
		if targetType and targetType > 0 then
			if targetType == 2 then --targeting ground
				targetx = setTarget[1]
				targety = setTarget[2]
				targetz = setTarget[3]
				target = setTarget
				fightOrder = true
			end
			if targetType == 1 then --targeting units
				local target_id = setTarget
				target = target_id
				targetx, targety, targetz = spGetUnitPosition(target_id)
			end
			if targetx and carrierx then
				droneSendDistance = diag((carrierx - targetx), (carrierz - targetz))
			end
			setTargetOrder = true
		end
	end

	local rx, rz
	local resourceFrames = (frame - (carrierMetaData.lastUpdateFrame or frame)) / GAME_SPEED
	carrierMetaData.lastUpdateFrame = frame
	local attackFormationPosition = 0
	local attackFormationSide = 0

	local magnitude
	local targetvectorx, targetvectorz
	local perpendicularvectorx, perpendicularvectorz
	if targetx and carrierx then
		magnitude = diag((carrierx - targetx), (carrierz - targetz))
		if magnitude == 0 then
			magnitude = 0.0001
		end
		targetvectorx, targetvectorz = targetx - carrierx, targetz - carrierz
		targetvectorx, targetvectorz =
			carrierMetaData.attackFormationOffset * targetvectorx / 100,
			carrierMetaData.attackFormationOffset * targetvectorz / 100
		perpendicularvectorx, perpendicularvectorz = -targetvectorz, targetvectorx
	end
	local orderUpdate = false
	for subUnitID, droneData in pairsNext, safe(carrierMetaData.subUnitsList) do
		local sx, sy, sz = spGetUnitPosition(subUnitID)
		if not sy then
			droneData = nil
		else
			local droneType = droneData.dronetype
			local droneDocked = droneData.docked
			local droneInFormation = droneData.inFormation
			local droneDistance = diag((carrierx - sx), (carrierz - sz))

			local droneCurrentHealth, _ = spGetUnitHealth(subUnitID)
			local droneAlive = true

			if droneDocked and droneData.maxAmmo > 0 and droneData.remainingAmmo ~= droneData.maxAmmo then
				droneData.remainingAmmo = droneData.maxAmmo
			end

			if droneCurrentHealth then
				if carrierMetaData.dockedHealRate > 0 and droneDocked then
					if
						droneCurrentHealth >= droneData.originalMaxHealth and not droneData.droneDockTime
						or (
							droneCurrentHealth >= droneData.originalMaxHealth
							and ((droneData.droneDockTime + droneData.lastLanding) < frame)
						)
					then
						-- fully healed
						droneData.stayDocked = false
					else
						-- still needs healing
						droneData.stayDocked = true
						droneAlive = healUnit(
							subUnitID,
							carrierMetaData.dockedHealRate,
							resourceFrames,
							droneCurrentHealth,
							droneData.originalMaxHealth
						)
					end
				elseif droneData.activeDocking == false then
					droneAlive = healUnit(
						subUnitID,
						-carrierMetaData.decayRate,
						resourceFrames,
						droneCurrentHealth,
						droneData.originalMaxHealth
					)
				end
				if
					droneAlive
						and carrierMetaData.docking
						and 100 * droneCurrentHealth / droneData.originalMaxHealth < carrierMetaData.dockToHealThreshold
					or (droneData.droneAirTime and ((droneData.droneAirTime + droneData.lastLiftOff) < frame))
				then
					dockUnitQueue(carrierID, subUnitID)
				end
			end
			if droneAlive and carrierMetaList[carrierID] then
				if droneType == "printer" or droneType == "passenger" then
				elseif droneData.activeDocking and not droneDocked and droneType ~= "bomber" then
					-- flying back to dock: the landing coroutine owns this drone's orders until it is attached,
					-- any order given here would only be overridden by it and delay the docking
				elseif droneData and droneType == "turret" then
					setDroneFireState(subUnitID, cachedFireState)
				elseif droneData and droneDistance then
					if (attackOrder or setTargetOrder or fightOrder) and not droneInFormation then
						-- drones fire at will if carrier has an attack/target order
						-- a drone bomber probably should not do this
						if droneType ~= "bomber" and not droneData.activeDocking then
							setDroneFireState(subUnitID, 2)
						end
					end
					if
						recallDrones
						or (droneDistance > carrierMetaData.controlRadius) and not (droneType == "bomber")
					then
						-- move drones to carrier when out of range
						rx, rz = getBearingPoint(droneData, 5)
						--if carrierMetaData.docking and idleRadius == 0 then
						--	dockUnitQueue(carrierID, subUnitID)
						--else
						spGiveOrderToUnit(
							subUnitID,
							CMD.MOVE,
							{ carrierx + rx * idleRadius, carriery, carrierz + rz * idleRadius },
							0
						)
						if carrierMoving then
							spGiveOrderToUnit(subUnitID, CMD.GUARD, carrierID, CMD.OPT_SHIFT)
						end
						--end
					elseif carrierMetaData.manualDrones or (droneData.maxAmmo > 0 and droneData.remainingAmmo <= 0) then
						return
					elseif
						droneSendDistance and droneSendDistance <= carrierMetaData.radius or droneType == "bomber"
					then
						-- attacking
						if target and not (droneType == "nano") then
							if droneType == "bomber" then
								local currenttime = spGetGameSeconds()
								local bomberStage = droneData.bomberStage
								if
									bomberStage == 0
									and (currenttime - carrierMetaData.dronebombertimer) > carrierMetaData.dronebomberinterval
									and droneSendDistance > carrierMetaData.dronebomberminengagementrange
								then
									undockSequence(carrierID, subUnitID)

									local p2tvx, p2tvz =
										carrierMetaData.dronebombingside
											* carrierMetaData.dronebombingoffset
											* droneSendDistance
											* carrierMetaData.attackFormationSpread
											* perpendicularvectorx
											/ magnitude,
										carrierMetaData.dronebombingside
											* carrierMetaData.dronebombingoffset
											* droneSendDistance
											* carrierMetaData.attackFormationSpread
											* perpendicularvectorz
											/ magnitude

									local formationx, formationz =
										carrierx + targetvectorx + p2tvx, carrierz + targetvectorz + p2tvz

									spGiveOrderToUnit(subUnitID, CMD.MOVE, { formationx, targety, formationz }, 0)
									if not droneDocked then
										if carrierMetaData.dronebombingside == -1 then
											carrierMetaData.dronebombingside = 1
										elseif carrierMetaData.dronebombingside == 1 then
											carrierMetaData.dronebombingside = -1
										end
										Spring.MoveCtrl.SetAirMoveTypeData(subUnitID, "maxRudder", 0.05)
										carrierMetaData.dronebombertimer = spGetGameSeconds()
										bomberStage = 1
									end
								elseif bomberStage == 2 then
									spGiveOrderToUnit(subUnitID, CMD.ATTACK, target, 0)
									bomberStage = 3
								elseif bomberStage == 3 + carrierMetaData.dronebombingruns then
									spGiveOrderToUnit(subUnitID, CMD.MOVE, { carrierx, carriery, carrierz }, 0)
									if carrierMetaData.docking then
										dockUnitQueue(carrierID, subUnitID)
									end
								elseif bomberStage == 4 + carrierMetaData.dronebombingruns then
									rx, rz = getBearingPoint(droneData, 5)
									spGiveOrderToUnit(
										subUnitID,
										CMD.MOVE,
										{ carrierx + rx * idleRadius * 0.2, carriery, carrierz + rz * idleRadius * 0.2 },
										0
									)
								end
								droneData.bomberStage = bomberStage
							else
								if droneDocked and magnitude then
									undockSequence(carrierID, subUnitID)
									droneInFormation = true

									local p2tvx, p2tvz =
										attackFormationPosition * attackFormationSide * perpendicularvectorx / magnitude,
										attackFormationPosition * attackFormationSide * perpendicularvectorz / magnitude

									local formationx, formationz =
										carrierx + targetvectorx + p2tvx, carrierz + targetvectorz + p2tvz

									spGiveOrderToUnit(subUnitID, CMD.MOVE, { formationx, targety, formationz }, 0)

									if fightOrder then
										local figthRadius = carrierMetaData.radius * 0.2
										rx, rz = getBearingPoint(droneData, 5)
										spGiveOrderToUnit(
											subUnitID,
											CMD.FIGHT,
											{ targetx + rx * figthRadius, targety, targetz + rz * figthRadius },
											CMD.OPT_SHIFT
										)
									else
										if droneType == "abductor" then
											spGiveOrderToUnit(subUnitID, CMD.LOAD_UNITS, target, CMD.OPT_SHIFT)
										else
											spGiveOrderToUnit(subUnitID, CMD.ATTACK, target, CMD.OPT_SHIFT)
										end
									end

									if attackFormationSide == -1 then
										attackFormationSide = 1
										attackFormationPosition = attackFormationPosition
											+ carrierMetaData.attackFormationSpread
									elseif attackFormationSide == 1 then
										attackFormationSide = -1
									else
										attackFormationSide = 1
									end
								end

								if droneInFormation then
									if droneDistance > (magnitude * carrierMetaData.attackFormationOffset / 100) then
										droneInFormation = false
									end
								else
									if fightOrder then
										if cachedFireState > 0 then
											local attackCmd, p1, p2, p3, p4 = findCombatCommand(subUnitID, true, false)
											if attackCmd then
												idleTarget = packParams(p1, p2, p3, p4)
											end
										end

										if idleTarget then
											if not hasAttackOrder(subUnitID, idleTarget) then
												spGiveOrderToUnit(subUnitID, CMD_ATTACK, idleTarget, 0)
											end
										else
											local figthRadius = carrierMetaData.radius * 0.2
											rx, rz = getBearingPoint(droneData, 5)
											spGiveOrderToUnit(
												subUnitID,
												CMD.FIGHT,
												{ targetx + rx * figthRadius, targety, targetz + rz * figthRadius },
												0
											)
										end
									else
										if droneType == "abductor" then
											local transportedUnit = Spring.GetUnitIsTransporting(subUnitID)
											if transportedUnit[1] then
												dockUnitQueue(carrierID, subUnitID)
											else
												local targetMoveTypeData = Spring.GetUnitMoveTypeData(target)
												if
													targetMoveTypeData
													and targetMoveTypeData.maxSpeed
													and targetMoveTypeData.maxSpeed > 0
												then
													spGiveOrderToUnit(subUnitID, CMD.LOAD_UNITS, target)
												end
											end
										elseif not hasAttackOrder(subUnitID, target) then
											spGiveOrderToUnit(subUnitID, CMD_ATTACK, target, 0)
										end
									end
								end
								droneData.inFormation = droneInFormation
							end
						elseif (DEFAULT_UPDATE_ORDER_FREQUENCY + carrierMetaData.lastOrderUpdate) < frame then
							orderUpdate = true
							if carrierMetaData.docking and (idleRadius == 0 or droneType == "bomber") then
								dockUnitQueue(carrierID, subUnitID)
							else
								undockSequence(carrierID, subUnitID)
								rx, rz = getBearingPoint(droneData, 5)
								if droneType == "bomber" then
									spGiveOrderToUnit(
										subUnitID,
										CMD.MOVE,
										{ carrierx + rx * idleRadius * 0.2, carriery, carrierz + rz * idleRadius * 0.2 },
										0
									)
								elseif droneType == "nano" then
									spGiveOrderToUnit(
										subUnitID,
										CMD.REPAIR,
										{ carrierx, carriery, carrierz, carrierMetaData.radius },
										0
									)
								elseif droneType == "fighter" then
									if droneData.fighterStage == 0 then
										spGiveOrderToUnit(
											subUnitID,
											CMD.FIGHT,
											{ carrierx + rx * idleRadius, carriery, carrierz + rz * idleRadius },
											0
										)
									end
								else
									spGiveOrderToUnit(
										subUnitID,
										CMD.MOVE,
										{ carrierx + rx * idleRadius, carriery, carrierz + rz * idleRadius },
										0
									)
								end
							end
						end
					elseif
						not droneData.stayDocked
						and not (droneType == "bomber")
						and not (droneType == "abductor")
					then
						-- return to carrier unless in combat (fighting only counts when not on hold fire)
						local combatCmd, p1, p2, p3, p4 = findCombatCommand(subUnitID, cachedFireState > 0, true)
						local engaged = combatCmd ~= nil
						if combatCmd == CMD_ATTACK and aggressiveDrones then
							idleTarget = packParams(p1, p2, p3, p4)
						end
						droneData.engaged = engaged
						-- if not engaged and ((frame % DEFAULT_UPDATE_ORDER_FREQUENCY) == 0) then
						if
							not engaged
							and ((DEFAULT_UPDATE_ORDER_FREQUENCY + carrierMetaData.lastOrderUpdate) < frame)
						then
							orderUpdate = true
							if carrierMetaData.docking and idleRadius == 0 then
								dockUnitQueue(carrierID, subUnitID)
							else
								rx, rz = getBearingPoint(droneData, 5)
								undockSequence(carrierID, subUnitID)
								if droneType == "nano" then
									spGiveOrderToUnit(
										subUnitID,
										CMD.REPAIR,
										{ carrierx, carriery, carrierz, carrierMetaData.radius },
										0
									)
									if not findCombatCommand(subUnitID, false, true) then
										spGiveOrderToUnit(
											subUnitID,
											CMD.MOVE,
											{ carrierx + rx * idleRadius, carriery, carrierz + rz * idleRadius },
											0
										)
									end
								else
									if idleTarget then
										if not hasAttackOrder(subUnitID, idleTarget) then
											spGiveOrderToUnit(subUnitID, CMD_ATTACK, idleTarget, 0)
										end
									else
										if droneType == "fighter" then
											spGiveOrderToUnit(
												subUnitID,
												CMD.FIGHT,
												{ carrierx + rx * idleRadius, carriery, carrierz + rz * idleRadius },
												0
											)
										else
											spGiveOrderToUnit(
												subUnitID,
												CMD.MOVE,
												{ carrierx + rx * idleRadius, carriery, carrierz + rz * idleRadius },
												0
											)
											if carrierMoving then
												spGiveOrderToUnit(subUnitID, CMD.GUARD, carrierID, CMD.OPT_SHIFT)
											end
										end
									end
								end
							end
						end
					end
				end
			end
		end
	end
	if orderUpdate then
		carrierMetaData.lastOrderUpdate = frame
	end
end

local inUnitCommand = false

function gadget:UnitCommand(
	unitID,
	unitDefID,
	unitTeamID,
	cmdID,
	cmdParams,
	cmdOptions,
	cmdTag,
	playerID,
	fromSynced,
	fromLua,
	fromInsert
)
	if inUnitCommand then
		return
	end
	local carrierMetaData = carrierMetaList[unitID]
	if not carrierMetaData then
		return
	end
	inUnitCommand = true
	local immediate = not fromInsert or isEnqueuedFirst(unitID, cmdID, cmdTag, cmdOptions, fromInsert)
	if immediate then
		if cmdID == CMD_FIRE_STATE then
			carrierMetaData.cachedFireState = cmdParams[1]
		elseif cmdID == CMD_MOVE_STATE then
			carrierMetaData.cachedMoveState = cmdParams[1]
		end
	end
	if cmdID == CMD_STOP and immediate then
		local px, py, pz = spGetUnitPosition(unitID)
		for subUnitID in pairsNext, carrierMetaData.subUnitsList do
			if unitID == droneCarrierIdList[subUnitID] then
				spGiveOrderToUnit(subUnitID, cmdID, cmdParams, cmdOptions)
				spGiveOrderToUnit(subUnitID, CMD_MOVE, { px, py, pz }, 0)
			end
		end
	elseif cmdID ~= CMD_MOVE and cmdID ~= CMD_FIRE_STATE and cmdID ~= CMD_STOCKPILE then
		carrierMetaData.activeRecall = false
		carrierMetaData.dirty = true -- the command is not in the queue yet, GameFrame reacts to it
	end
	inUnitCommand = false
end

-- Coroutine body that brings one drone back onto its docking piece and attaches it.
-- Resumed once per frame (see updateCoroutines) until the drone is docked or either unit is gone.
local function landLoop(unitID, subUnitID, droneMetaData)
	local carrierMetaData = carrierMetaList[unitID]
	if not carrierMetaData then
		return
	end
	local pieceNumber = droneMetaData.dockingPiece
	local dronetype = droneMetaData.dronetype
	local droneDocked = droneMetaData.docked
	local approachSpeed = droneMetaData.approachSpeed or 1
	local orderedX, orderedZ -- dock position the drone was last sent to, nil until the first approach order
	local dockingSnapRange

	while not droneDocked do
		if carrierMetaList[unitID] ~= carrierMetaData or carrierMetaData.subUnitsList[subUnitID] ~= droneMetaData then
			return
		end
		local px, py, pz = spGetUnitPiecePosDir(unitID, pieceNumber)
		local subx, suby, subz = spGetUnitPosition(subUnitID)
		local distance = diag((px - subx), (pz - subz))
		local heightDifference = diag(py - suby)
		local skipFrames = 0

		if not distance then
			return
		end
		if distance < 25 and droneMetaData.isAirUnit then
			local landingspeed = carrierMetaData.dockHelperSpeed
			if 0.2 * heightDifference > landingspeed then
				landingspeed = 0.2 * heightDifference
			end
			local magnitude = diag((subx - px), (suby - py), (subz - pz))
			if magnitude == 0 then
				magnitude = 0.0001
			end
			local vx, vy, vz = px - subx, py - suby, pz - subz
			vx, vy, vz = landingspeed * vx / magnitude, landingspeed * vy / magnitude, landingspeed * vz / magnitude
			spSetUnitVelocity(subUnitID, vx, vy, vz)
		elseif distance < carrierMetaData.dockRadius then
			local landingspeed = carrierMetaData.dockHelperSpeed
			local magnitude = diag((subx - px), (suby - py), (subz - pz))
			if magnitude == 0 then
				magnitude = 0.0001
			end
			local vx, vy, vz = px - subx, py - suby, pz - subz
			vx, vy, vz = landingspeed * vx / magnitude, landingspeed * vy / magnitude, landingspeed * vz / magnitude
			mcEnable(subUnitID)
			mcSetPosition(subUnitID, subx + vx, suby, subz + vz)
			mcDisable(subUnitID)
			spSetUnitVelocity(subUnitID, vx, 0, vz)
			heightDifference = 0
		else
			-- Still far away: send the drone to the dock and only refresh that order when something
			-- else took over its queue or the carrier moved. Re-issuing STOP+MOVE every frame for
			-- every approaching drone used to dominate this gadget's frame time.
			local cmdID, _, _, cx, _, cz = spGetUnitCurrentCommand(subUnitID)
			local onApproach = cmdID == CMD_MOVE
				and orderedX ~= nil
				and cz ~= nil
				and (cx - orderedX) * (cx - orderedX) + (cz - orderedZ) * (cz - orderedZ) < 1
			if
				not onApproach
				or (px - orderedX) * (px - orderedX) + (pz - orderedZ) * (pz - orderedZ)
					> DOCK_ORDER_REFRESH_DISTANCE * DOCK_ORDER_REFRESH_DISTANCE
			then
				if dronetype ~= "bomber" then
					spGiveOrderToUnit(subUnitID, CMD_STOP, {}, 0)
				end
				spGiveOrderToUnit(subUnitID, CMD_MOVE, { px, py, pz }, 0)
				orderedX, orderedZ = px, pz
			end
			-- no point in checking again before the drone can possibly reach the docking radius
			skipFrames = floor((distance - carrierMetaData.dockRadius) / approachSpeed)
			if skipFrames > DOCK_APPROACH_MAX_SKIP_FRAMES then
				skipFrames = DOCK_APPROACH_MAX_SKIP_FRAMES
			end
		end

		carrierMetaData.activeDocking = true
		if carrierMetaData.dockHelperSpeed == 0 then
			dockingSnapRange = carrierMetaData.dockRadius
		else
			dockingSnapRange = carrierMetaData.dockHelperSpeed
		end

		if distance < dockingSnapRange and heightDifference < dockingSnapRange and droneDocked ~= true then
			spUnitAttach(unitID, subUnitID, pieceNumber)
			spGiveOrderToUnit(subUnitID, CMD_STOP, {}, 0)
			spGiveOrderToUnit(subUnitID, CMD_FIRE_STATE, 0, 0)
			mcDisable(subUnitID)
			spSetUnitVelocity(subUnitID, 0, 0, 0)
			if not carrierMetaData.manualDrones then
				setDroneNoSelect(subUnitID, true)
			end
			droneDocked = true
			droneMetaData.docked = true
			local frame = spGetGameFrame()
			if frame - droneMetaData.lastLiftOff > 1 then -- a drone pulled back right as it launched never flew
				droneMetaData.lastLanding = frame
			end
			droneMetaData.activeDocking = false
			droneMetaData.bomberStage = 0
			if carrierMetaData.dockArmor then
				spSetUnitArmored(subUnitID, true, carrierMetaData.dockArmor)
			end
			local pieceAngle = nil
			local _, pieceAngleResult = spCallCOBScript(unitID, "DroneDocked", 5, pieceAngle, pieceNumber)
			spCallCOBScript(subUnitID, "Docked", 0, carrierMetaData.cobdockparam, pieceNumber, pieceAngleResult)

			if dronetype == "abductor" then
				local transportedUnit = Spring.GetUnitIsTransporting(subUnitID)
				if transportedUnit[1] then
					local transportedUnitDefID = Spring.GetUnitDefID(transportedUnit[1])
					if transportedUnitDefID then
						for dronetypeIndex, dronename in pairs(carrierMetaData.dronenames) do
							if carrierMetaData.dronetypes[dronetypeIndex] == "printer" then
								carrierMetaData.printerUnitDefID = transportedUnitDefID
								spDestroyUnit(transportedUnit[1])
							end
						end
					end
				end
			end
			if dronetype ~= "turret" then
				spSetUnitCOBValue(subUnitID, COB.ACTIVATION, 0)
			end
		end

		repeat
			Sleep()
			local droneCurrentHealth = spGetUnitHealth(subUnitID)
			if not droneCurrentHealth or droneCurrentHealth <= 0 then
				return
			end
			skipFrames = skipFrames - 1
		until skipFrames < 0
	end
end

local function dockUnits(dockingqueue, queuestart, queueend)
	for i = queuestart, queueend do
		local unitID = dockingqueue[i].ownerID
		local subUnitID = dockingqueue[i].subunitID
		local carrierMetaData = unitID and carrierMetaList[unitID]
		local droneMetaData = carrierMetaData and subUnitID and carrierMetaData.subUnitsList[subUnitID]
		if droneMetaData and droneMetaData.dockingPiece then
			startScript(function()
				landLoop(unitID, subUnitID, droneMetaData)
				if not droneMetaData.docked then
					droneMetaData.activeDocking = false -- landing aborted, the drone may be queued again later
				end
			end)
		end
	end
end

function gadget:StockpileChanged(unitID, unitDefID, unitTeam, weaponNum, oldCount, newCount)
	if carrierMetaList[unitID] then
		if carrierMetaList[unitID].startingWithDrones then
			return
		elseif carrierMetaList[unitID].usestockpile and newCount > oldCount then
			local spawnData = carrierMetaList[unitID].subInitialSpawnData
			local x, y, z = spGetUnitPosition(unitID)
			spawnData.x = x
			spawnData.y = y
			spawnData.z = z
			if x then
				spawnUnit(spawnData)
			end
		end
	end
end

local function checkCarrierSpawn(unitID, carrierMetaData, f)
	local isDoneBuilding = not spGetUnitIsBeingBuilt(unitID)
	if isDoneBuilding then
		carrierMetaData.wasBuilt = true
	end
	local hasPaidDrone = carrierMetaData.usestockpile
		and (spGetUnitStockpile(unitID) or 0) > carrierMetaData.stockpilecount
	if (carrierMetaData.startingWithDrones or hasPaidDrone) and carrierMetaData.wasBuilt and isDoneBuilding then
		local spawnData = carrierMetaData.subInitialSpawnData
		local x, y, z = spGetUnitPosition(unitID)
		spawnData.x = x
		spawnData.y = y
		spawnData.z = z
		if x then
			spawnUnit(spawnData)
		end
	elseif carrierMetaData.spawnRateFrames == 0 then
	elseif
		(carrierMetaData.spawnRateFrames + carrierMetaData.lastSpawn) < f
		and carrierMetaData.activeSpawning == 1
		and isDoneBuilding
		and not carrierMetaData.usestockpile
	then
		local spawnData = carrierMetaData.subInitialSpawnData
		local x, y, z = spGetUnitPosition(unitID)
		spawnData.x = x
		spawnData.y = y
		spawnData.z = z
		if x then
			spawnUnit(spawnData)
			carrierMetaData.lastSpawn = f
		end
	end
end

function gadget:GameFrame(f)
	updateCoroutines()

	-- Each carrier gets its spawn check and drone update once per CARRIER_UPDATE_PERIOD frames, on
	-- the frame matching its unitID, so the work is spread over the period instead of all carriers
	-- (and all their drone orders) landing in the same frame. A new command makes the drone update due at once.
	local phase = f % CARRIER_UPDATE_PERIOD
	local count = 0
	for unitID, carrierMetaData in pairsNext, carrierMetaList do
		if carrierMetaData.dirty or unitID % CARRIER_UPDATE_PERIOD == phase then
			count = count + 1
			carrierUpdateList[count] = unitID
		end
	end
	for i = 1, count do
		local unitID = carrierUpdateList[i]
		local carrierMetaData = carrierMetaList[unitID]
		if carrierMetaData then
			if unitID % CARRIER_UPDATE_PERIOD == phase then
				checkCarrierSpawn(unitID, carrierMetaData, f)
				carrierMetaData = carrierMetaList[unitID]
			end
			if carrierMetaData then -- updates can chain-kill carriers
				carrierMetaData.dirty = false
				updateCarrier(unitID, carrierMetaData, f)
			end
		end
	end

	if f % GAME_SPEED == 0 then
		updateStandaloneDrones(f)
		previousHealFrame = f
	end

	if carrierQueuedDockingCount > 0 then
		-- Start the landing coroutines for the queued drones, at most carrierAvailableDockingCount at a time.
		local availableDockingCount = carrierAvailableDockingCount - coroutineCount
		if availableDockingCount < 0 then
			availableDockingCount = 0
		end
		if (carrierQueuedDockingCount - dockingQueueOffset) > availableDockingCount then
			dockUnits(carrierDockingList, dockingQueueOffset + 1, dockingQueueOffset + availableDockingCount)
			dockingQueueOffset = dockingQueueOffset + availableDockingCount
		else
			local queueEnd = carrierQueuedDockingCount
			carrierQueuedDockingCount = 0
			dockUnits(carrierDockingList, dockingQueueOffset + 1, queueEnd)
			dockingQueueOffset = 0
		end
	end
end

function gadget:GameFramePost(f)
	local givenDroneID = pairsNext(givenDrones)
	while givenDroneID do
		givenDrones[givenDroneID] = nil
		local carrierID = droneCarrierIdList[givenDroneID]
		if carrierMetaList[carrierID] then
			releaseCapturedDrone(carrierID, givenDroneID)
		end
		givenDroneID = pairsNext(givenDrones)
	end

	for subUnitID, carrierID in pairsNext, deferredDroneReleases do
		deferredDroneReleases[subUnitID] = nil
		local carrierData = carrierMetaList[carrierID]
		local droneData = carrierData and carrierData.subUnitsList[subUnitID]
		if not (droneData and droneData.docked) then
			releaseDrone(carrierID, subUnitID)
		end
	end
end

function gadget:Initialize()
	gadgetHandler:RegisterAllowCommand(CMD_CARRIER_SPAWN_ONOFF)
	gadgetHandler:RegisterUnitCommand(CMD.ANY)
	if hasAmmoDrones or hasBomberDrones then
		for weaponDefID in pairs(droneWeaponDefs) do
			gadgetHandler:RegisterProjectile(weaponDefID)
		end
	end
	local allUnits = Spring.GetAllUnits()
	local unitCount = #allUnits
	for i = 1, unitCount do
		local unitID = allUnits[i]
		gadget:UnitCreated(unitID, spGetUnitDefID(unitID), spGetUnitTeam(unitID))
	end
	gaiaTeam = Spring.GetGaiaTeamID()
	gadgetHandler:RegisterGlobal("CobUndockSequenceFinished", CobUndockSequenceFinished)
	gadgetHandler:RegisterGlobal("CobDroneSpawnSequenceFinished", CobDroneSpawnSequenceFinished)
end

function gadget:Shutdown()
	for unitID, _ in pairsNext, safe(carrierMetaList) do
		local carrierMetaData = carrierMetaList[unitID]
		if carrierMetaData then
			for subUnitID, value in pairsNext, safe(carrierMetaData.subUnitsList) do
				spDestroyUnit(subUnitID, true, true)
			end
		end
	end
end
