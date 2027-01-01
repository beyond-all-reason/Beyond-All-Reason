local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Attached Construction Turret",
		desc = "Attaches a builder to another mobile unit, so builder can repair while moving",
		author = "Itanthias",
		version = "v1.1",
		date = "July 2023",
		license = "GNU GPL, v2 or later",
		layer = 12,
		enabled = true,
	}
end

if not gadgetHandler:IsSyncedCode() then
	return false
end

local CMD_REPAIR = CMD.REPAIR
local CMD_RECLAIM = CMD.RECLAIM
local CMD_STOP = CMD.STOP
local SpGetFactoryCommands = Spring.GetFactoryCommands
local SpGetUnitCommands = Spring.GetUnitCommands
local SpGiveOrderToUnit = Spring.GiveOrderToUnit
local SpGetUnitPosition = Spring.GetUnitPosition
local SpGetFeaturePosition = Spring.GetFeaturePosition
local SpGetUnitDefID = Spring.GetUnitDefID
local SpGetUnitsInCylinder = Spring.GetUnitsInCylinder
local SpGetUnitAllyTeam = Spring.GetUnitAllyTeam
local SpGetFeaturesInCylinder = Spring.GetFeaturesInCylinder
local SpGetFeatureDefID = Spring.GetFeatureDefID
local SpGetFeatureResurrect = Spring.GetFeatureResurrect
local SpGetUnitHealth = Spring.GetUnitHealth
local SpGetUnitIsBeingBuilt = Spring.GetUnitIsBeingBuilt
local SpGetUnitDefDimensions = Spring.GetUnitDefDimensions
local SpGetFeatureRadius = Spring.GetFeatureRadius
local SpGetUnitRadius = Spring.GetUnitRadius
local SpGetUnitFeatureSeparation = Spring.GetUnitFeatureSeparation
local SpGetUnitSeparation = Spring.GetUnitSeparation
local SpGetUnitTransporter = Spring.GetUnitTransporter

local SpGetHeadingFromVector = Spring.GetHeadingFromVector
local SpGetUnitHeading = Spring.GetUnitHeading
local SpCallCOBScript = Spring.CallCOBScript
local SendToUnsynced = SendToUnsynced

local resolveAttachPiece = require("luarules/gadgets/include/unit_attachments").ResolveAttachPiece
local SpUnitAttach = Spring.UnitAttach

local maxUnits = Game.maxUnits
local EMPTY_TABLE = {}
local orderParams = { 0 }

-- Cache UnitDefs/FeatureDefs fields once to avoid repeated protected-table lookups in GameFrame.
local unitBuildDistance = {}
local unitIsFactory = {}
local unitRepairable = {}
local unitReclaimable = {}
local unitDefRadius = {}
local featureReclaimable = {}

for udid, ud in pairs(UnitDefs) do
	unitBuildDistance[udid] = ud.buildDistance
	unitIsFactory[udid] = ud.isFactory
	unitRepairable[udid] = ud.repairable
	unitReclaimable[udid] = ud.reclaimable
end

for fdid, fd in pairs(FeatureDefs) do
	featureReclaimable[fdid] = fd.reclaimable
end

--repairs and reclaims start at the edge of the unit radius
--so we need to increase our search radius by the maximum unit radius
local max_unit_radius = 0
local attached_builders = {} ---@type table<integer, integer?>
local attached_turrets = {} ---@type table<integer, integer?>
local cobScriptTurrets = {} ---@type table<integer, true?>

local function auto_repair_routine(nanoID, unitDefID, baseUnitID)
	local transporterID = SpGetUnitTransporter(baseUnitID)
	if transporterID then
		SpGiveOrderToUnit(nanoID, CMD_STOP, EMPTY_TABLE, 0)
		return
	end

	-- first, check command the body is performing
	local baseDefID = SpGetUnitDefID(baseUnitID)
	local getQueue = (baseDefID and unitIsFactory[baseDefID]) and SpGetFactoryCommands or SpGetUnitCommands
	local commandQueue = getQueue(baseUnitID, 1)
	local baseCmd = commandQueue and commandQueue[1]
	if baseCmd ~= nil then
		local cmdID = baseCmd.id
		if cmdID < 0 then
			-- build command
			-- The attached turret must have the same buildlist as the body for this to work correctly
			SpGiveOrderToUnit(nanoID, cmdID, baseCmd.params)
		elseif cmdID == CMD_REPAIR then
			if #baseCmd.params ~= 4 then
				SpGiveOrderToUnit(nanoID, CMD_REPAIR, baseCmd.params)
			end
		elseif cmdID == CMD_RECLAIM then
			if #baseCmd.params ~= 4 then
				SpGiveOrderToUnit(nanoID, CMD_RECLAIM, baseCmd.params)
			end
		end
	end

	-- next, check to see if current command (including command from chassis) is in range
	commandQueue = SpGetUnitCommands(nanoID, 1)
	local ux, _, uz = SpGetUnitPosition(nanoID)
	local radius = unitBuildDistance[unitDefID]
	local currentCmd = commandQueue and commandQueue[1]
	if currentCmd ~= nil then
		local cmdID = currentCmd.id
		local tx, tz
		local objectRadius = 0
		if cmdID < 0 then
			-- out of range build command
			local buildDefID = -cmdID
			objectRadius = unitDefRadius[buildDefID] or SpGetUnitDefDimensions(buildDefID).radius
			tx, tz = currentCmd.params[1], currentCmd.params[3]
		elseif cmdID == CMD_REPAIR or cmdID == CMD_RECLAIM then
			-- out of range repair or reclaim command
			local targetID = currentCmd.params[1]
			if targetID then
				if targetID >= maxUnits then
					local featureID = targetID - maxUnits
					tx, _, tz = SpGetFeaturePosition(featureID)
					objectRadius = SpGetFeatureRadius(featureID) or 0
				else
					tx, _, tz = SpGetUnitPosition(targetID)
					objectRadius = SpGetUnitRadius(targetID) or 0
				end
			end
		end

		if tx ~= nil then
			local dx = ux - tx
			local dz = uz - tz
			local maxDist = radius + objectRadius
			if dx * dx + dz * dz <= maxDist * maxDist then
				-- probably don't even need this for COB, but w/e:
				if cobScriptTurrets[unitDefID] then
					local heading1 = SpGetHeadingFromVector(dx, dz)
					local heading2 = SpGetUnitHeading(nanoID)
					SpCallCOBScript(nanoID, "UpdateHeading", 0, heading1 - heading2 + 32768)
				end
				return
			end
		end
	end

	-- Single pass over nearby units preserves priority:
	-- 1. damaged completed ally, 2. enemy unit, 3. non-resurrectable feature, 4. ally nanoframe.
	local near_units = SpGetUnitsInCylinder(ux, uz, radius + max_unit_radius)
	local nanoAllyTeam = SpGetUnitAllyTeam(nanoID)
	local attachedBase = attached_builders[nanoID]
	local firstEnemyReclaim = nil
	local firstNanoframe = nil

	for i = 1, #near_units do
		local near_unit = near_units[i]
		if SpGetUnitAllyTeam(near_unit) == nanoAllyTeam then
			if (SpGetUnitSeparation(near_unit, nanoID, true) - SpGetUnitRadius(near_unit)) < radius then
				local health, maxHealth, _, _, buildProgress = SpGetUnitHealth(near_unit)
				if buildProgress == 1 then
					if
						health < maxHealth
						and near_unit ~= attachedBase
						and unitRepairable[SpGetUnitDefID(near_unit)]
					then
						orderParams[1] = near_unit
						SpGiveOrderToUnit(nanoID, CMD_REPAIR, orderParams)
						return
					end
				elseif buildProgress and not firstNanoframe and SpGetUnitIsBeingBuilt(near_unit) then
					firstNanoframe = near_unit
				end
			end
		elseif not firstEnemyReclaim then
			if
				(SpGetUnitSeparation(near_unit, nanoID, true) - SpGetUnitRadius(near_unit)) < radius
				and unitReclaimable[SpGetUnitDefID(near_unit)]
			then
				firstEnemyReclaim = near_unit
			end
		end
	end

	if firstEnemyReclaim then
		orderParams[1] = firstEnemyReclaim
		SpGiveOrderToUnit(nanoID, CMD_RECLAIM, orderParams)
		return
	end

	local near_features = SpGetFeaturesInCylinder(ux, uz, radius + max_unit_radius)
	for i = 1, #near_features do
		local near_feature = near_features[i]
		-- check for non resurrectable feature to reclaim
		if (SpGetUnitFeatureSeparation(nanoID, near_feature, true) - SpGetFeatureRadius(near_feature)) < radius then
			local near_defid = SpGetFeatureDefID(near_feature)
			if featureReclaimable[near_defid] and SpGetFeatureResurrect(near_feature) == "" then
				orderParams[1] = near_feature + maxUnits
				SpGiveOrderToUnit(nanoID, CMD_RECLAIM, orderParams)
				return
			end
		end
	end

	if firstNanoframe then
		orderParams[1] = firstNanoframe
		SpGiveOrderToUnit(nanoID, CMD_REPAIR, orderParams)
		return
	end

	-- give stop command to attached con turret if nothing to do
	SpGiveOrderToUnit(nanoID, CMD_STOP)
end

function gadget:UnitDestroyed(unitID, unitDefID, unitTeam, attackerID, attackerDefID, attackerTeam, weaponDefID)
	local hostID = attached_builders[unitID]
	if hostID then
		attached_turrets[hostID] = nil
	end
	attached_builders[unitID] = nil

	local nanoID = attached_turrets[unitID]
	if nanoID then
		attached_turrets[unitID] = nil
		attached_builders[nanoID] = nil
	end
end

function gadget:AllowUnitTransfer(unitID, unitDefID, oldTeam, newTeam, capture)
	local nanoID = attached_turrets[unitID]
	if capture or not nanoID or Spring.GetUnitTeam(nanoID) == newTeam or GG.IsTransferForced(newTeam) then
		return true
	end
	return BAR.Utilities.CanTeamReceiveUnits(newTeam, 2)
		or (GG.CanShareUnitCap and GG.CanShareUnitCap(oldTeam, newTeam, 2))
end

function gadget:UnitGiven(unitID, unitDefID, newTeam, oldTeam)
	local nanoID = attached_turrets[unitID]
	-- Best-effort since the engine can refuse transfer:
	if nanoID and Spring.GetUnitTeam(nanoID) ~= newTeam then
		Spring.TransferUnit(nanoID, newTeam, Spring.AreTeamsAllied(newTeam, oldTeam))
	end
end

-- customparams.attached_con_turret names the turret def to spawn and attach on finish;
-- customparams.attached_con_turret_noselect additionally hides it from selection/groups
--
-- By default, attached units are hidden; they are difficult to select and should not act
-- like a separate unit, rather as a "paired" set with one real and one virtual unit.
-- Scav copies inherit the params, but historically never got a turret, so are excluded.
local attachedTurretDef = {} -- unitDefID -> { con = defname, noSelect = bool }
local turretDefIDs = {}
for udid, ud in pairs(UnitDefs) do
	local con = ud.customParams.attached_con_turret
	if
		con
		and UnitDefNames[con]
		and not ud.customParams.isscavenger
		and not ud.customParams.attached_con_turret_mex
	then
		attachedTurretDef[udid] = {
			con = con,
			select = ud.customParams.attached_con_turret_select and true or false,
		}
		local turretDefID = UnitDefNames[con].id
		turretDefIDs[turretDefID] = true
		local scriptName = UnitDefs[turretDefID].scriptName
		if scriptName and string.lower(scriptName):sub(-4) == ".cob" then
			cobScriptTurrets[turretDefID] = true
		end
	end
end

function gadget:UnitFinished(unitID, unitDefID, unitTeam)
	local data = attachedTurretDef[unitDefID]
	if not data then
		return
	end

	local piece = resolveAttachPiece(unitID)
	if not piece then
		return
	end

	local xx, yy, zz = SpGetUnitPosition(unitID)
	local nanoID = Spring.CreateUnit(data.con, xx, yy, zz, 0, Spring.GetUnitTeam(unitID))
	if not nanoID then
		-- unit limit hit or invalid spawn surface
		return
	end
	if GG.SetTakenUnitOrigin then
		GG.SetTakenUnitOrigin(nanoID, Spring.GetUnitRulesParam(unitID, "takenFromTeam"))
	end
	Spring.UnitAttach(unitID, nanoID, piece, true)
	-- makes the attached con turret as non-interacting as possible
	Spring.SetUnitBlocking(nanoID, false, false, false)
	Spring.SetUnitNoSelect(nanoID, not data.select)
	if not data.select then
		SendToUnsynced("setUnitNoGroup", nanoID, true)
	end
	attached_builders[nanoID] = unitID
	attached_turrets[unitID] = nanoID
end

function gadget:GameFrame(gameFrame)
	if gameFrame % 15 == 0 then
		-- go on a slowupdate cycle
		for nanoID, baseUnitID in pairs(attached_builders) do
			auto_repair_routine(nanoID, SpGetUnitDefID(nanoID), baseUnitID)
		end
	end
end

function gadget:Initialize()
	-- For /luarules reload, get max unit dims and reattach+register turrets.
	for udid in pairs(UnitDefs) do
		local radius = SpGetUnitDefDimensions(udid).radius
		unitDefRadius[udid] = radius
		if radius > max_unit_radius then
			max_unit_radius = radius
		end
	end
	for _, nanoID in pairs(Spring.GetAllUnits()) do
		if turretDefIDs[SpGetUnitDefID(nanoID)] then
			local hostID = SpGetUnitTransporter(nanoID)
			if hostID and attachedTurretDef[SpGetUnitDefID(hostID)] then
				attached_builders[nanoID] = hostID
				attached_turrets[hostID] = nanoID
			end
		end
	end
end
