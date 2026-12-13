local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Transport Handler",
		desc = "Main handler for tractor beam transports",
		author = "DoodVanDaag",
		date = "2026",
		license = "GNU GPL, v2 or later",
		layer = 1, -- must be > 0 (unit_script.lua is layer 0) so LUS environments are ready when UnitCreated fires
		enabled = true,
	}
end

if not gadgetHandler:IsSyncedCode() then
	return false
end

if not Spring.GetModOptions().beta_tractorbeam then
	return false
end

local TransportAPI = GG.TransportAPI
if not TransportAPI then
	Spring.Echo("TransportAPI must be loaded before this gadget")
	return false
end

local tractorbeamDefs = VFS.Include("unitbasedefs/tractor_beam_defs.lua")

-- TRANSPORTAPI LOCALS
local GetPassengerSize = TransportAPI.GetPassengerSize
local EnablePassenger = TransportAPI.EnablePassenger
local IsTransportFull = TransportAPI.IsTransportFull
local CanPassengerFitInTransporter = TransportAPI.CanPassengerFitInTransporter
local GetUnloadPadType = TransportAPI.GetUnloadPadType
local GetUnloadTargets = TransportAPI.GetUnloadTargets

-- SPRING API LOCALS
local distance2d = math.distance2d
local spGetUnitPosition = Spring.GetUnitPosition
local spGetUnitHeight = Spring.GetUnitHeight
local spAreTeamsAllied = Spring.AreTeamsAllied
local spGetUnitTeam = Spring.GetUnitTeam
local spGetUnitVelocity = Spring.GetUnitVelocity
local spGetGroundHeight = Spring.GetGroundHeight
local spGetUnitLosState = Spring.GetUnitLosState
local spGetUnitTransporter = Spring.GetUnitTransporter
local spGetUnitDefID = Spring.GetUnitDefID
local spGetUnitIsBeingBuilt = Spring.GetUnitIsBeingBuilt
local spGetUnitIsDead = Spring.GetUnitIsDead
local spGetUnitsInCylinder = Spring.GetUnitsInCylinder
local spSetUnitMoveGoal = Spring.SetUnitMoveGoal
local spGiveOrderToUnit = Spring.GiveOrderToUnit
local spUnitFinishCommand = Spring.UnitFinishCommand
local spValidUnitID = Spring.ValidUnitID
local spGetUnitCommands = Spring.GetUnitCommands
local spGetUnitCurrentCommand = Spring.GetUnitCurrentCommand
local spGetUnitRulesParam = Spring.GetUnitRulesParam
local spSetUnitRulesParam = Spring.SetUnitRulesParam
local spGetUnitAllyTeam = Spring.GetUnitAllyTeam
local spGetAllUnits = Spring.GetAllUnits
local spGetCOBScriptID = Spring.GetCOBScriptID
local spCallCOBScript = Spring.CallCOBScript
local spEcho = Spring.Echo
local spSetCustomCommandDrawData = Spring.SetCustomCommandDrawData
local spGetGameFrame = Spring.GetGameFrame
local spMoveCtrlDisable = Spring.MoveCtrl.Disable
local spGetAllyTeamList = Spring.GetAllyTeamList
local spSetUnitPosition = Spring.SetUnitPosition
local spSetUnitRadiusAndHeight = Spring.SetUnitRadiusAndHeight
local spTestBuildOrder = Spring.TestBuildOrder
local spClosestBuildPos = Spring.ClosestBuildPos
local spGetUnitSensorRadius = Spring.GetUnitSensorRadius
local spCallAsTeam = CallAsTeam
local spGetUnitIsStunned = Spring.GetUnitIsStunned
local spFindUnitCmdDesc = Spring.FindUnitCmdDesc
local spInsertUnitCmdDesc = Spring.InsertUnitCmdDesc
local spRemoveUnitCmdDesc = Spring.RemoveUnitCmdDesc
local spGetUnitCmdDescs = Spring.GetUnitCmdDescs ---@type fun(unitID: integer, first: integer?, last: integer?): table[]
local spGetUnitsInBox = Spring.GetUnitsInBox
local reissueOrder = Game.Commands.ReissueOrder
local spGetUnitIsTransporting = Spring.GetUnitIsTransporting

-- CUSTOM SETTINGS
local LOAD_RADIUS = tractorbeamDefs.LOAD_RADIUS or 128 -- elmos XZ; transporter must be within this range to fire PerformLoad
local UNLOAD_RADIUS = tractorbeamDefs.UNLOAD_RADIUS or 32 -- elmos XZ; transporter must be within this range to fire PerformUnload
local CMD_AREA_LOAD = GameCMD.TRANSPORT_AREA_LOAD
local CMD_LOAD_UNIT = GameCMD.TRANSPORT_LOAD_UNIT
local CMD_LOAD_WAIT = GameCMD.TRANSPORT_LOAD_WAIT
local CMD_UNLOAD_UNIT = GameCMD.TRANSPORT_UNLOAD_UNIT
local CMD_UNLOAD_ALL = GameCMD.TRANSPORT_UNLOAD_ALL
local UNLOAD_POSITION_CHECK_INTERVAL = 30
local MAX_UNLOAD_SEARCH_RADIUS = 512
local CACHED_CYLINDER_UNITS_LIFESPAN = 1 -- frames
local CACHED_CYLINDER_UNITS_ROUNDING = 16 -- rounds position and radius to nearest multiple of this to reduce cache misses
-- enemies: 1 never, 2 stunned only, 3 also unstunned ones barely moving under the transport for
-- MIN_CONSECUTIVE_FRAMES_TO_LOAD_ENEMY frames, 4 as 3 within the enemy load radius, 5 as 4 without chasing them
local ALLOW_ENEMY_LOAD_MODE = tractorbeamDefs.ALLOW_ENEMY_LOAD_MODE or 2
local ENEMY_LOAD_RADIUS_MULTIPLIER = tractorbeamDefs.ENEMY_LOAD_RADIUS_MULTIPLIER or 0.5 -- of LOAD_RADIUS (modes 4-5)
local MIN_CONSECUTIVE_FRAMES_TO_LOAD_ENEMY = tractorbeamDefs.MIN_CONSECUTIVE_FRAMES_TO_LOAD_ENEMY or 60 -- modes 3-5
local UNLOAD_BATCH_THRESHOLD = 4

-- CONSTANTS
local MAP_SIZE_X = Game.mapSizeX
local MAP_SIZE_Z = Game.mapSizeZ
local MOBILITY_DIST = MAP_SIZE_X * MAP_SIZE_Z -- priority offset: mobile < immobile
local ALLIED_DIST = 2 * MOBILITY_DIST -- priority offset: own team < allied < enemy
local ENEMY_DIST = 2 * ALLIED_DIST
local MAX_DIST_SQ = 2 * ENEMY_DIST -- guaranteed > any real sq distance on the map

-- VARS
local customTransportLoad = {} -- transporterDefID → LUS function or COB script function
local customTransportUnload = {} -- transporterDefID → LUS function or COB script function
---@type table<AllyTeamID, table<UnitID, UnitID?>>
local claimedBy = {} -- allyTeam → passengerID → transporterID
---@type table<UnitID, number>
local queuedSeats = {} -- transporterID → number seats
---@type table<UnitID, UnitID[]>
local transporterClaims = {} -- transporterID → { passengerID, passengerID, ... }
---@type table<integer, {co: thread?, transporterID: UnitID}>
local areaLoadCoroutines = {} -- index → { co, transporterID }
---@type table<integer, {co: thread?, transporterID: UnitID}>
local successiveLoadCoroutines = {} -- index → { co, transporterID }
---@type table<string, {frame: number, units: UnitID[]}>
local cylinderCache = {}
local isAirTransport = {} -- transporterDefID → bool;
local offset = 0 -- reusable offset for coroutines cleanup in GameFrame
local areaLoadCoroutinesCount = 0
local successiveLoadCoroutinesCount = 0
local unloadUnitCoroutinesCount = 0
local unloadAllCoroutinesCount = 0
local transporterCoroutines = {} -- transporterID → { type = "area", "successive", "unload_unit" or "unload_all", index = number }
---@type table<UnitID, table<UnitID, number>>
local consecutiveFramesOverEnemyPassenger = {} -- transporterID → { passengerID → number frames }; populated for modes 3-5

---@type table<UnitID, UnitID>
local boardingOrder = {} -- passengerID → transporterID its player sent it to board

---@type table<UnitID, table<UnitID, true>>
local droppedBy = {} -- transporterID → passengers it set down in its current run of unloads
---@type table<integer, {co: thread?, transporterID: UnitID}>
local unloadUnitCoroutines = {} -- index → { co, transporterID }
---@type table<integer, {co: thread?, transporterID: UnitID}>
local unloadAllCoroutines = {} -- index → { co, transporterID }
local replacingUnload = {}
local snappingUnload = {} -- transporterID → true while the gadget reissues an unload at its snapped spot
local maxStructureFootprint = 0

-- customparams loadradius and unloadradius, per transporterDefID
local ownLoadRadius = {} ---@type table<integer, number?>
local ownUnloadRadius = {} ---@type table<integer, number?>
local pickedLive = {} ---@type table<string, boolean> settings changed live this game

for udefID, def in ipairs(UnitDefs) do
	if def.canFly and def.isTransport then
		isAirTransport[udefID] = true
		ownLoadRadius[udefID] = tonumber(def.customParams.loadradius)
		ownUnloadRadius[udefID] = tonumber(def.customParams.unloadradius)
	end
	if
		(def.isBuilding or def.isFactory)
		and not def.customParams.not_counted
		and def.name:sub(1, 10) ~= "unloadsize"
	then
		maxStructureFootprint = math.max(maxStructureFootprint, def.xsize, def.zsize)
	end
end

-- a value picked live wins, then the transport's own tag, then the shared one
---@param transporterDefID integer?
local function loadRadiusOf(transporterDefID)
	return not pickedLive.loadRadius and ownLoadRadius[transporterDefID] or LOAD_RADIUS
end

---@param transporterDefID integer?
local function unloadRadiusOf(transporterDefID)
	return not pickedLive.unloadRadius and ownUnloadRadius[transporterDefID] or UNLOAD_RADIUS
end

local STATE_COMMANDS = {
	[CMD.FIRE_STATE] = true,
	[CMD.MOVE_STATE] = true,
	[CMD.REPEAT] = true,
	[CMD.ONOFF] = true,
	[CMD.CLOAK] = true,
	[CMD.TRAJECTORY] = true,
	[CMD.IDLEMODE] = true,
}

-- INTERNAL FUNCTIONS

---@param unitID UnitID
---@param functionName string
---@return function|false
local function GetScriptFunc(unitID, functionName)
	if spGetCOBScriptID(unitID, functionName) then
		return spCallCOBScript
	end
	local env = Spring.UnitScript.GetScriptEnv(unitID)
	if env and env[functionName] then
		return function(uid, fname, ...)
			local scriptEnv = Spring.UnitScript.GetScriptEnv(uid)
			Spring.UnitScript.CallAsUnit(uid, scriptEnv[fname], ...)
		end
	end
	return false
end

---@param passengerID UnitID
---@param y number
---@return boolean isUnderwater
local function isUnderwater(passengerID, y)
	local height = spGetUnitHeight(passengerID)
	return not height or y + height < 0
end

local isImmobileDef = {}
for defID, ud in pairs(UnitDefs) do
	isImmobileDef[defID] = ud.speed == 0 or nil
end

local function buildingUnloadDefID(passengerID)
	local passengerDefID = passengerID and spValidUnitID(passengerID) and spGetUnitDefID(passengerID)
	return passengerDefID and isImmobileDef[passengerDefID] and passengerDefID or nil
end

-- returns the search radius in which a transporter will attempt to unload if the initial goal is blocked
-- Clamped to MAX_UNLOAD_SEARCH_RADIUS
-- The radius cannot exceed the unit's LOS (minus the max structure footprint) to avoid looping between attempts outside of LOS
---@param unitID UnitID
---@return number|nil searchRadius
local function GetUnloadSearchRadius(unitID)
	local losRadius = spGetUnitSensorRadius(unitID, "los")
	if not losRadius then
		return nil
	end
	local radius = math.min(MAX_UNLOAD_SEARCH_RADIUS, losRadius - maxStructureFootprint * Game.squareSize)
	if radius < Game.buildSquareSize then
		return nil
	end
	return radius
end

-- returns the position where the transporter can unload the unit, or nil if no valid position is found
-- Uses a LOS-safe version of ClosestBuildPos to find a valid unload position as to avoid los hacks
---@param unitID UnitID
---@param unitTeam number
---@param padType UnitDefID
---@param x number
---@param y number
---@param z number
---@param facing number
---@return number|nil newX
---@return number|nil newY
---@return number|nil newZ
local function FindUnloadCommandPosition(unitID, unitTeam, padType, x, y, z, facing)
	local radius = GetUnloadSearchRadius(unitID)
	if not radius or not padType then
		return nil
	end
	local padDef = UnitDefs[padType]
	if not padDef then
		return nil
	end
	local minDistance = -math.ceil(math.max(padDef.xsize, padDef.zsize) / 2) - 2
	local newX, newY, newZ =
		spCallAsTeam(unitTeam, spClosestBuildPos, unitTeam, padType, x, y, z, radius, minDistance, facing)
	if not newX or newX < 0 then
		return nil
	end
	return newX, newY, newZ
end

-- Reapplies (changes) an existing unload command with new coordinates; keeps original coordinates intact as the last 3 cmdParams
-- such that the unit does not stray away from its intended unload location indefinetly
---@param unitID UnitID
---@param tag integer
---@param x number?
---@param y number?
---@param z number?
---@return boolean success
local function ApplyUnloadChange(unitID, tag, x, y, z)
	local queue = spGetUnitCommands(unitID, -1)
	if not queue then
		return false
	end
	local index
	for i = 1, #queue do
		if queue[i].tag == tag then
			index = i
			break
		end
	end
	local cmd = index and queue[index]
	if not index or not cmd or (cmd.id ~= CMD_UNLOAD_UNIT and cmd.id ~= CMD_UNLOAD_ALL) then
		return false
	end
	local cmdID = cmd.id
	if not x then
		spGiveOrderToUnit(unitID, CMD.REMOVE, { tag }, 0)
		return true
	end
	local _, options = spGetUnitCurrentCommand(unitID, index)
	local params = cmd.params
	local previousNextTag = queue[index + 1] and queue[index + 1].tag
	local insert = { index, cmdID, options, x, y, z }
	local originalIndex = cmdID == CMD_UNLOAD_UNIT and 6 or 4
	if cmdID == CMD_UNLOAD_UNIT then
		insert[#insert + 1] = params[4]
		insert[#insert + 1] = params[5] or 0
	end
	for i = 0, 2 do
		insert[#insert + 1] = params[originalIndex + i] or params[1 + i]
	end
	replacingUnload[unitID] = true
	spGiveOrderToUnit(unitID, CMD.INSERT, insert, CMD.OPT_ALT)
	replacingUnload[unitID] = nil
	queue = spGetUnitCommands(unitID, -1)
	local replaced = queue[index + 1]
	if
		queue[index]
		and queue[index].tag == tag
		and replaced
		and replaced.tag ~= previousNextTag
		and replaced.id == cmdID
	then
		spGiveOrderToUnit(unitID, CMD.REMOVE, { tag }, 0)
		return true
	end
	return false
end

-- the front command is finished, any other taken out of the queue
---@param transporterID UnitID
---@param tag integer
local function FinishUnloadCommand(transporterID, tag)
	local _, _, currentTag = spGetUnitCurrentCommand(transporterID)
	if currentTag == tag then
		spUnitFinishCommand(transporterID)
	else
		spGiveOrderToUnit(transporterID, CMD.REMOVE, { tag }, 0)
	end
end

-- the smallest circle around the points (each with x and z)
---@param points { x: number, z: number }[]
---@return number x, number z, number radius
local function smallestCircle(points)
	local first = points[1]
	---@cast first -?
	local originX, originZ = first.x, first.z
	local xs, zs = {}, {} -- relative to the first point, which keeps the numbers small
	for i = 1, #points do
		xs[i], zs[i] = points[i].x - originX, points[i].z - originZ
	end
	local cx, cz, r2 = 0, 0, 0
	local function circleOf2(i, j)
		local mx, mz = (xs[i] + xs[j]) / 2, (zs[i] + zs[j]) / 2
		return mx, mz, (xs[i] - mx) ^ 2 + (zs[i] - mz) ^ 2
	end
	local function circleOf3(i, j, k)
		local bx, bz, ccx, ccz = xs[j] - xs[i], zs[j] - zs[i], xs[k] - xs[i], zs[k] - zs[i]
		local d = 2 * (bx * ccz - bz * ccx)
		if math.abs(d) < 1e-9 then -- in a line: the two farthest apart
			local ij = (xs[i] - xs[j]) ^ 2 + (zs[i] - zs[j]) ^ 2
			local ik = (xs[i] - xs[k]) ^ 2 + (zs[i] - zs[k]) ^ 2
			local jk = (xs[j] - xs[k]) ^ 2 + (zs[j] - zs[k]) ^ 2
			if ij >= ik and ij >= jk then
				return circleOf2(i, j)
			end
			return ik >= jk and circleOf2(i, k) or circleOf2(j, k)
		end
		local b2, c2 = bx * bx + bz * bz, ccx * ccx + ccz * ccz
		local ux, uz = (ccz * b2 - bz * c2) / d, (bx * c2 - ccx * b2) / d
		return xs[i] + ux, zs[i] + uz, ux * ux + uz * uz
	end
	local function outside(i)
		return (xs[i] - cx) ^ 2 + (zs[i] - cz) ^ 2 > r2 * (1 + 1e-6) + 1e-6
	end
	for i = 2, #points do
		if outside(i) then
			cx, cz, r2 = xs[i], zs[i], 0
			for j = 1, i - 1 do
				if outside(j) then
					cx, cz, r2 = circleOf2(i, j)
					for k = 1, j - 1 do
						if outside(k) then
							cx, cz, r2 = circleOf3(i, j, k)
						end
					end
				end
			end
		end
	end
	return originX + cx, originZ + cz, math.sqrt(r2)
end

-- a state toggle is not an order: it leaves a unit on its way
---@param unitID UnitID
---@param cmdID integer
---@return boolean
local function isStateCommand(unitID, cmdID)
	if STATE_COMMANDS[cmdID] then
		return true
	end
	local index = spFindUnitCmdDesc(unitID, cmdID)
	local desc = index and spGetUnitCmdDescs(unitID, index, index)[1]
	return desc ~= nil and desc.type == CMDTYPE.ICON_MODE
end

---@param transporterPosX number
---@param transporterPosY number
---@param transporterPosZ number
---@param goalX number
---@param goalY number
---@param goalZ number
---@param radius number
---@return boolean inTransportRange
local function inTransportRange(transporterPosX, transporterPosY, transporterPosZ, goalX, goalY, goalZ, radius)
	local dY = transporterPosY - goalY
	return distance2d(transporterPosX, transporterPosZ, goalX, goalZ) <= radius and dY >= 0
end

---@param cx number
---@param cz number
---@param radius number
---@param allyTeam integer
---@param withEnemies boolean? every unit in the cylinder, not only the ally team's
---@return UnitID[] units
local function getCachedUnitsInCylinder(cx, cz, radius, allyTeam, withEnemies)
	cz, cx, radius =
		math.floor(cz / CACHED_CYLINDER_UNITS_ROUNDING) * CACHED_CYLINDER_UNITS_ROUNDING,
		math.floor(cx / CACHED_CYLINDER_UNITS_ROUNDING) * CACHED_CYLINDER_UNITS_ROUNDING,
		math.ceil(radius / CACHED_CYLINDER_UNITS_ROUNDING) * CACHED_CYLINDER_UNITS_ROUNDING
	local key = allyTeam .. "," .. cx .. "," .. cz .. "," .. radius .. (withEnemies and ",all" or "")
	local cached = cylinderCache[key]
	local frame = math.floor(spGetGameFrame() / CACHED_CYLINDER_UNITS_LIFESPAN) * CACHED_CYLINDER_UNITS_LIFESPAN
	if cached and cached.frame == frame then
		return cached.units
	end
	local units = withEnemies and spGetUnitsInCylinder(cx, cz, radius) or spGetUnitsInCylinder(cx, cz, radius, allyTeam)
	cylinderCache[key] = { frame = frame, units = units }
	return units
end

-- moves allied units off the pad, except the ones this transport just set down
---@param padDefID UnitDefID
---@param transporterID UnitID
local function BuggerOff(x, y, z, padDefID, transporterID)
	local padSize = UnitDefs[padDefID].xsize * 8
	local transporterAllyTeam = spGetUnitAllyTeam(transporterID)
	local dropped = droppedBy[transporterID]
	local units = spGetUnitsInBox(x - padSize / 2, y - 50, z - padSize / 2, x + padSize / 2, y + 5, z + padSize / 2)
	for i = 1, #units do
		local unitID = units[i]
		local allyTeam = spGetUnitAllyTeam(unitID)
		if allyTeam == transporterAllyTeam and unitID ~= transporterID and not (dropped and dropped[unitID]) then
			local unitX, unitY, unitZ = spGetUnitPosition(unitID)
			---@cast unitX -?
			local dirX, dirY, dirZ = x - unitX, y - unitY, z - unitZ
			local length = math.sqrt(dirX * dirX + dirY * dirY + dirZ * dirZ)
			if length > 0 then
				dirX, dirY, dirZ = dirX / length, dirY / length, dirZ / length
			end
			spSetUnitMoveGoal(unitID, x - dirX * padSize, y, z - dirZ * padSize, 8)
		end
	end
end

-- live settings for balance tests: cheats only, published to everyone as game rules params
local SPEED_OVERRIDES = { speedModMode = true, speedModStrength = true, comSpeedModStrength = true } ---@type table<string, boolean>
local liveSettings = {
	enemyLoadMode = { 1, 5, true },
	loadRadius = { 32, 512 },
	unloadRadius = { 16, 256 },
	enemyRadiusMult = { 0.1, 1 },
	enemyLoadFrames = { 1, 600, true },
	speedModMode = { -1, 2, true }, -- -1: each transport's own setting
	speedModStrength = { -1, 1 },
	comSpeedModStrength = { -1, 1 },
	unloadSpeed = { -1, 300 }, -- -1: each transport's own
	unloadTime = { 0.1, 1 },
}
local liveDefaults = { unloadTime = math.max(0.1, math.min(1, tractorbeamDefs.UNLOAD_TIME or 1)) } ---@type table<string, number>

local function getLiveSetting(key)
	if key == "enemyLoadMode" then
		return ALLOW_ENEMY_LOAD_MODE
	elseif key == "loadRadius" then
		return LOAD_RADIUS
	elseif key == "unloadRadius" then
		return UNLOAD_RADIUS
	elseif key == "enemyRadiusMult" then
		return ENEMY_LOAD_RADIUS_MULTIPLIER
	elseif key == "enemyLoadFrames" then
		return MIN_CONSECUTIVE_FRAMES_TO_LOAD_ENEMY
	end
	return Spring.GetGameRulesParam("tractorbeam_" .. key) or liveDefaults[key] or -1
end

local function setLiveSetting(key, value)
	if key == "enemyLoadMode" then
		ALLOW_ENEMY_LOAD_MODE = value
	elseif key == "loadRadius" then
		LOAD_RADIUS = value
	elseif key == "unloadRadius" then
		UNLOAD_RADIUS = value
	elseif key == "enemyRadiusMult" then
		ENEMY_LOAD_RADIUS_MULTIPLIER = value
	elseif key == "enemyLoadFrames" then
		MIN_CONSECUTIVE_FRAMES_TO_LOAD_ENEMY = value
	end
	Spring.SetGameRulesParam("tractorbeam_" .. key, value)
end

local function refreshTransportSpeeds()
	for transporterID in pairs(transporterClaims) do
		local refresh = spValidUnitID(transporterID) and GetScriptFunc(transporterID, "RefreshSpeed")
		if refresh then
			refresh(transporterID, "RefreshSpeed")
		end
	end
end

-- the engine's unload button, replaced by the custom one: its clicks never reach the engine's own unload checks,
-- which refuse ground passengers over deep water. Same action name, so keybinds and translations stay.
---@param unitID UnitID
local function replaceUnloadButton(unitID)
	local index = spFindUnitCmdDesc(unitID, CMD.UNLOAD_UNITS)
	if not index or spFindUnitCmdDesc(unitID, CMD_UNLOAD_ALL) then
		return
	end
	local engineDesc = spGetUnitCmdDescs(unitID, index, index)[1]
	if not engineDesc then
		return
	end
	local desc = {}
	for key, value in pairs(engineDesc) do
		desc[key] = value
	end
	desc.id = CMD_UNLOAD_ALL
	desc.type = CMDTYPE.ICON_AREA
	desc.action = engineDesc.action or "unloadunits"
	spInsertUnitCmdDesc(unitID, index, desc)
	spRemoveUnitCmdDesc(unitID, index + 1)
end

---@param unitID UnitID
---@param unitDefID UnitDefID
local function registerUnit(unitID, unitDefID)
	if customTransportLoad[unitDefID] == nil or customTransportUnload[unitDefID] == nil then
		customTransportLoad[unitDefID] = GetScriptFunc(unitID, "PerformLoad")
		customTransportUnload[unitDefID] = GetScriptFunc(unitID, "PerformUnload")
	end
	if isAirTransport[unitDefID] then
		consecutiveFramesOverEnemyPassenger[unitID] = {} -- always: the enemy load mode can change live
		transporterClaims[unitID] = {}
		queuedSeats[unitID] = 0
		if customTransportUnload[unitDefID] then
			replaceUnloadButton(unitID)
		end
	end
end

-- Finds a valid unload position for a transport pad, wihtout consideration for LOS (LOS hack method)
-- This ensures a unit is never unloaded on a cloaked structure or an invalid build position
-- returns nil if no valid position is found
---@param unitTeam TeamID
---@param padType UnitDefID
---@param x number
---@param y number
---@param z number
---@param facing number
---@return number? newX
---@return number? newY
---@return number? newZ
local function FindFinalUnloadPosition(unitTeam, padType, x, y, z, facing)
	local radius = Game.buildSquareSize * 4
	local newX, newY, newZ = spClosestBuildPos(unitTeam, padType, x, y, z, radius, 0, facing)
	if
		not newX
		or newX < 0
		or distance2d(x, z, newX, newZ) > radius
		or spTestBuildOrder(padType, newX, newY, newZ, facing --[[@as Facing]]) == 0
	then
		return nil
	end
	return newX, newY, newZ
end

-- the params of a custom unload-unit command: x, y, z, passenger, facing and the point first asked for
---@return number? x, number? y, number? z, UnitID? passengerID, integer? facing, number? originalX, number? originalY, number? originalZ
local function ReadUnloadUnitParams(cmdParams)
	local count = #cmdParams
	if
		not (cmdParams[1] and cmdParams[2] and cmdParams[3] and cmdParams[4])
		or (count ~= 4 and count ~= 5 and count ~= 8)
	then
		return nil
	end
	local x, y, z = cmdParams[1], cmdParams[2], cmdParams[3]
	return x, y, z, cmdParams[4], cmdParams[5] or 0, cmdParams[6] or x, cmdParams[7] or y, cmdParams[8] or z
end

-- the params of a custom unload-all command: x, y, z and the point first asked for
---@return number? x, number? y, number? z, number? originalX, number? originalY, number? originalZ
local function ReadUnloadAllParams(cmdParams)
	local count = #cmdParams
	if not (cmdParams[1] and cmdParams[2] and cmdParams[3]) or (count ~= 3 and count ~= 6) then
		return nil
	end
	local x, y, z = cmdParams[1], cmdParams[2], cmdParams[3]
	return x, y, z, cmdParams[4] or x, cmdParams[5] or y, cmdParams[6] or z
end

-- the engine asks about a queued unload only every half second, and a coroutine ends when the front command is no
-- longer of its kind: the next unload of the other kind is started from here, so it does not wait for the engine
---@param transporterID UnitID
local function tryNextUnload(transporterID)
	local Q = spGetUnitCommands(transporterID, 1)
	local command = Q and Q[1]
	if command and (command.id == CMD_UNLOAD_UNIT or command.id == CMD_UNLOAD_ALL) then
		local params = command.params
		local options = command.options
		local tag = command.tag
		---@cast params -?
		---@cast options -?
		---@cast tag -?
		gadget:CommandFallback(
			transporterID,
			spGetUnitDefID(transporterID) --[[@as UnitDefID]],
			spGetUnitTeam(transporterID) --[[@as TeamID]],
			command.id,
			params,
			options,
			tag
		)
	end
end

-- CORE LOGIC FUNCTIONS

---@param transporterID UnitID
---@return nil
local function RemoveAreaLoadCoroutine(transporterID)
	local index = transporterCoroutines[transporterID] and transporterCoroutines[transporterID].index
	if not index then
		return spEcho("Error in RemoveAreaLoadCoroutine: no coroutine found for transporterID " .. transporterID)
	end
	areaLoadCoroutines[index] = nil
	transporterCoroutines[transporterID] = nil
end

---@param transporterID UnitID
---@return nil
local function RemoveSuccessiveCoroutine(transporterID)
	local index = transporterCoroutines[transporterID] and transporterCoroutines[transporterID].index
	if not index then
		return spEcho("Error in RemoveSuccessiveCoroutine: no coroutine found for transporterID " .. transporterID)
	end
	successiveLoadCoroutines[index] = nil
	transporterCoroutines[transporterID] = nil
end

---@param transporterID UnitID
---@return nil
local function RemoveUnloadUnitCoroutine(transporterID)
	local index = transporterCoroutines[transporterID] and transporterCoroutines[transporterID].index
	if not index then
		return
	end
	unloadUnitCoroutines[index] = nil
	transporterCoroutines[transporterID] = nil
end

---@param transporterID UnitID
---@return nil
local function RemoveUnloadAllCoroutine(transporterID)
	local index = transporterCoroutines[transporterID] and transporterCoroutines[transporterID].index
	if not index then
		return
	end
	unloadAllCoroutines[index] = nil
	transporterCoroutines[transporterID] = nil
end

-- the unload coroutine of the transporter, if it has one
---@param transporterID UnitID
---@return nil
local function RemoveUnloadCoroutine(transporterID)
	local coroutineType = transporterCoroutines[transporterID] and transporterCoroutines[transporterID].type
	if coroutineType == "unload_unit" then
		RemoveUnloadUnitCoroutine(transporterID)
	elseif coroutineType == "unload_all" then
		RemoveUnloadAllCoroutine(transporterID)
	end
end

-- whichever coroutine the transporter has, if any
---@param transporterID UnitID
---@return nil
local function RemoveTransporterCoroutine(transporterID)
	local coroutineType = transporterCoroutines[transporterID] and transporterCoroutines[transporterID].type
	if coroutineType == "area" then
		RemoveAreaLoadCoroutine(transporterID)
	elseif coroutineType == "successive" then
		RemoveSuccessiveCoroutine(transporterID)
	else
		RemoveUnloadCoroutine(transporterID)
	end
end

---@param passengerID UnitID
---@param passengerDefID UnitDefID?
---@param transporterID UnitID
---@return boolean
local function CanBeTransportedStatic(passengerID, passengerDefID, transporterID)
	if not spValidUnitID(passengerID) then
		return false
	end
	if spGetUnitIsDead(passengerID) then
		return false
	end
	if passengerID == transporterID then
		return false
	end
	if UnitDefs[passengerDefID].cantBeTransported then
		return false
	end
	return true
end

---@param passengerID UnitID
---@param passengerDefID UnitDefID?
---@param passengerPosY number?
---@param transporterID UnitID
---@param transporterAllyTeam AllyTeamID
---@param transporterTeamID TeamID
---@param passengerTeamID TeamID?
---@return boolean
local function CanBeTransportedDynamic(
	passengerID,
	passengerDefID,
	passengerPosY,
	transporterID,
	transporterAllyTeam,
	transporterTeamID,
	passengerTeamID
)
	if not spValidUnitID(passengerID) then
		return false
	end
	if spGetUnitIsDead(passengerID) then
		return false
	end
	---@cast passengerPosY -?
	---@cast passengerTeamID -?
	if spGetUnitTransporter(passengerID) ~= nil then
		return false
	end
	if spGetUnitIsBeingBuilt(passengerID) then
		return false
	end
	if isUnderwater(passengerID, passengerPosY) then
		return false
	end
	if spGetUnitRulesParam(passengerID, "inUnloadAnim") == 1 then
		return false
	end
	if (spGetUnitRulesParam(passengerID, "inLoadAnim") or 0) > 0 then
		return false
	end
	local allied = spAreTeamsAllied(passengerTeamID, transporterTeamID)
	if allied then
		return true
	end
	if ALLOW_ENEMY_LOAD_MODE == 1 then
		return false
	end
	local cantLoadAsEnemy = UnitDefs[passengerDefID].customParams.iscommander
		or UnitDefs[passengerDefID].transportByEnemy == false
	if cantLoadAsEnemy then
		return false
	end
	local losState = spGetUnitLosState(passengerID, transporterAllyTeam, false)
	if not losState or not (losState.los or losState.radar) then
		return false
	end
	return true
end

---@param passengerID UnitID
---@param transporterAllyTeam AllyTeamID
---@return boolean
local function CanBeAutoClaimed(passengerID, transporterAllyTeam)
	if not spValidUnitID(passengerID) then
		return false
	end
	if spGetUnitIsDead(passengerID) then
		return false
	end
	return not claimedBy[transporterAllyTeam][passengerID]
end

-- cosmetic: a faint beam while an enemy's load countdown runs
---@param transporterID UnitID
---@param passengerID UnitID
---@param size number
local function SpawnWeakBeam(transporterID, passengerID, size)
	local spawnPosX, spawnPosY, spawnPosZ = spGetUnitPosition(passengerID)
	local height = spGetUnitHeight(passengerID)
	---@cast spawnPosX -?
	---@cast height -?
	spawnPosY = spawnPosY + height
	local dirPosX, dirPosY, dirPosZ = spGetUnitPosition(transporterID)
	---@cast dirPosX -?
	local dirX, dirY, dirZ = dirPosX - spawnPosX, dirPosY - spawnPosY, dirPosZ - spawnPosZ
	Spring.SpawnCEG("tractorbeam_weak", spawnPosX, spawnPosY, spawnPosZ, dirX * size, dirY * size, dirZ * size, 1, 0)
end

-- not in range yet: the unit stays queued
---@param passengerID UnitID
---@param passengerTeamID TeamID?
---@param passengerPosX number?
---@param passengerPosY number?
---@param passengerPosZ number?
---@param transporterID UnitID
---@param transporterTeamID TeamID
---@param transporterPosX number
---@param transporterPosY number
---@param transporterPosZ number
---@return boolean
local function CanBeTransportedNow(
	passengerID,
	passengerTeamID,
	passengerPosX,
	passengerPosY,
	passengerPosZ,
	transporterID,
	transporterTeamID,
	transporterPosX,
	transporterPosY,
	transporterPosZ
)
	---@cast passengerTeamID -?
	---@cast passengerPosX -?
	---@cast passengerPosY -?
	---@cast passengerPosZ -?
	local loadRadius = loadRadiusOf(spGetUnitDefID(transporterID))
	-- a stunned enemy is treated as neutral; the full load radius applies
	if spAreTeamsAllied(passengerTeamID, transporterTeamID) or spGetUnitIsStunned(passengerID) then
		return inTransportRange(
			transporterPosX,
			transporterPosY,
			transporterPosZ,
			passengerPosX,
			passengerPosY,
			passengerPosZ,
			loadRadius
		)
	end

	if ALLOW_ENEMY_LOAD_MODE >= 4 then
		loadRadius = loadRadius * ENEMY_LOAD_RADIUS_MULTIPLIER
	end
	if
		not inTransportRange(
			transporterPosX,
			transporterPosY,
			transporterPosZ,
			passengerPosX,
			passengerPosY,
			passengerPosZ,
			loadRadius
		)
	then
		if ALLOW_ENEMY_LOAD_MODE >= 3 then
			consecutiveFramesOverEnemyPassenger[transporterID][passengerID] = nil
		end
		return false
	end
	if ALLOW_ENEMY_LOAD_MODE >= 3 then
		local _, _, _, vw = spGetUnitVelocity(passengerID)
		if vw < 0.5 then
			consecutiveFramesOverEnemyPassenger[transporterID][passengerID] = (
				consecutiveFramesOverEnemyPassenger[transporterID][passengerID] or 0
			) + 1
			SpawnWeakBeam(
				transporterID,
				passengerID,
				consecutiveFramesOverEnemyPassenger[transporterID][passengerID] / MIN_CONSECUTIVE_FRAMES_TO_LOAD_ENEMY
			)
			if
				consecutiveFramesOverEnemyPassenger[transporterID][passengerID] > MIN_CONSECUTIVE_FRAMES_TO_LOAD_ENEMY
			then
				consecutiveFramesOverEnemyPassenger[transporterID][passengerID] = nil
				return true
			end
		else
			consecutiveFramesOverEnemyPassenger[transporterID][passengerID] = nil
		end
	end
	return false
end

-- only a passenger its player sent to this transporter walks to it, once its own orders are done
---@param passengerID UnitID
---@param transporterID UnitID
---@param posY number ground height under the transporter
---@return boolean
local function CanMoveToTransporter(passengerID, transporterID, posY)
	if boardingOrder[passengerID] ~= transporterID then
		return false
	end
	if posY < 0 then
		local passengerDefID = spGetUnitDefID(passengerID)
		local isHover = UnitDefs[passengerDefID].modCategories["hover"] == true
		if not isHover then
			return false
		end
	end
	return spGetUnitCommands(passengerID, 0) == 0
end

---@param transporterID UnitID
local function clearBoarding(transporterID)
	for passengerID, boardedID in pairs(boardingOrder) do
		if boardedID == transporterID then
			boardingOrder[passengerID] = nil
		end
	end
end

-- an enemy an area load may pick: stunned, or any once hovering over one is enough to lift it
---@param passengerID UnitID
local function EnemyLoadable(passengerID)
	return ALLOW_ENEMY_LOAD_MODE > 2 or spGetUnitIsStunned(passengerID) == true
end

-- claims readable by allies: the load preview draws which transport picks which unit.
-- An enemy passenger gets none: its own team would be the one to read it.
local ALLIED_READ = { allied = true }
local function publishClaim(passengerID, transporterID, transporterAllyTeam)
	if spValidUnitID(passengerID) and spGetUnitAllyTeam(passengerID) == transporterAllyTeam then
		spSetUnitRulesParam(passengerID, "transportClaimedBy", transporterID or 0, ALLIED_READ)
	end
end
local function publishClaimedSeats(transporterID)
	if spValidUnitID(transporterID) then
		spSetUnitRulesParam(transporterID, "transporterClaimedSeats", queuedSeats[transporterID] or 0, ALLIED_READ)
		-- the claimed units themselves, for the unload preview to size its pads by
		local claims = transporterClaims[transporterID]
		local list = claims and #claims > 0 and table.concat(claims, ",") or ""
		spSetUnitRulesParam(transporterID, "transporterClaimedUnits", list, ALLIED_READ)
	end
end

---@param passengerID UnitID
---@param transporterAllyTeam AllyTeamID
---@return nil
local function releasePassenger(passengerID, transporterAllyTeam)
	local transporterID = claimedBy[transporterAllyTeam][passengerID]
	if not transporterID then
		return
	end
	if boardingOrder[passengerID] == transporterID then
		boardingOrder[passengerID] = nil
	end
	if ALLOW_ENEMY_LOAD_MODE >= 3 and consecutiveFramesOverEnemyPassenger[transporterID] then
		consecutiveFramesOverEnemyPassenger[transporterID][passengerID] = nil
	end
	claimedBy[transporterAllyTeam][passengerID] = nil
	if transporterClaims[transporterID] ~= nil then
		local claims = transporterClaims[transporterID]
		for i = #claims, 1, -1 do
			if claims[i] == passengerID then
				table.remove(claims, i)
				break
			end
		end
		local total = 0
		for i = 1, #claims do
			total = total + (GetPassengerSize(claims[i]) or 0)
		end
		queuedSeats[transporterID] = total
	else
		queuedSeats[transporterID] = 0
	end
	publishClaim(passengerID, nil, transporterAllyTeam)
	publishClaimedSeats(transporterID)
end

---@param transporterID UnitID
---@param passengerID UnitID
---@param passengerSize number
---@param manualClaim boolean
---@return boolean claimSuccessful
local function claimPassenger(transporterID, passengerID, passengerSize, manualClaim)
	local transporterAllyTeam = spGetUnitAllyTeam(transporterID)
	---@cast transporterAllyTeam -?
	if not manualClaim and claimedBy[transporterAllyTeam][passengerID] then
		return false
	end
	if claimedBy[transporterAllyTeam][passengerID] then
		releasePassenger(passengerID, transporterAllyTeam)
	end
	claimedBy[transporterAllyTeam][passengerID] = transporterID
	transporterClaims[transporterID][#transporterClaims[transporterID] + 1] = passengerID
	local total = 0
	for i = #transporterClaims[transporterID], 1, -1 do
		total = total + (GetPassengerSize(transporterClaims[transporterID][i]) or 0)
	end
	queuedSeats[transporterID] = total
	publishClaim(passengerID, transporterID, transporterAllyTeam)
	publishClaimedSeats(transporterID)
	return true
end

---@param transporterID UnitID
---@return nil
local function releaseAllClaims(transporterID)
	local claims = transporterClaims[transporterID]
	if not claims then
		return
	end
	local transporterAllyTeam = spGetUnitAllyTeam(transporterID)
	for i = 1, #claims do
		local passengerID = claims[i]
		claimedBy[transporterAllyTeam][passengerID] = nil
		publishClaim(passengerID, nil, transporterAllyTeam)
	end
	if ALLOW_ENEMY_LOAD_MODE >= 3 and consecutiveFramesOverEnemyPassenger[transporterID] then
		consecutiveFramesOverEnemyPassenger[transporterID] = {}
	end
	transporterClaims[transporterID] = {}
	queuedSeats[transporterID] = 0
	publishClaimedSeats(transporterID)
end

-- closest first; mobile before immobile, own before allied before enemy (the *_DIST offsets)
---@param transporterID UnitID
---@param transporterTeamID TeamID
---@param cx number
---@param cz number
---@param radius number
---@return UnitID|nil bestUnit
local function findUnitToTransport(transporterID, transporterTeamID, cx, cz, radius)
	local transporterAllyTeam = spGetUnitAllyTeam(transporterID)
	---@cast transporterAllyTeam -?
	local transporterPosX, _, transporterPosZ = spGetUnitPosition(transporterID)
	---@cast transporterPosX -?
	local units = getCachedUnitsInCylinder(cx, cz, radius, transporterAllyTeam, ALLOW_ENEMY_LOAD_MODE > 1)
	local unitsCount = #units
	local bestUnit = nil
	local bestDist = MAX_DIST_SQ ---@type number
	if IsTransportFull(transporterID, queuedSeats[transporterID]) then
		return nil
	end
	if unitsCount == 0 then
		return nil
	end
	local w = 1
	for r = 1, unitsCount do
		local passengerID = units[r] ---@as UnitID
		repeat
			if not CanBeAutoClaimed(passengerID, transporterAllyTeam) then
				break
			end
			local passengerDefID = spGetUnitDefID(passengerID)
			local passengerTeamID = spGetUnitTeam(passengerID)
			if not CanBeTransportedStatic(passengerID, passengerDefID, transporterID) then
				break
			end
			local passengerPosX, passengerPosY, passengerPosZ = spGetUnitPosition(passengerID)
			if
				not CanBeTransportedDynamic(
					passengerID,
					passengerDefID,
					passengerPosY,
					transporterID,
					transporterAllyTeam,
					transporterTeamID,
					passengerTeamID
				)
			then
				break
			end
			---@cast passengerPosX -?
			---@cast passengerTeamID -?
			local allied = spAreTeamsAllied(passengerTeamID, transporterTeamID)
			if not allied and not EnemyLoadable(passengerID) then
				break
			end
			units[w] = passengerID
			w = w + 1
			if not CanPassengerFitInTransporter(transporterID, passengerID, queuedSeats[transporterID]) then
				break
			end
			local dx, dz = passengerPosX - transporterPosX, passengerPosZ - transporterPosZ
			local rawDistSq = dx * dx + dz * dz
			local mDist = UnitDefs[passengerDefID].speed > 0 and 0 or MOBILITY_DIST
			local aDist = (passengerTeamID == transporterTeamID and 0) or (allied and ALLIED_DIST) or ENEMY_DIST
			local unitDist = rawDistSq + aDist + mDist
			if unitDist >= bestDist then
				break
			end
			bestDist = unitDist
			bestUnit = passengerID
		until true
	end
	for j = w, unitsCount do
		units[j] = nil
	end
	return bestUnit
end

-- EXECUTE FUNCTIONS

---@param transporterID UnitID
---@param transporterDefID UnitDefID
---@param transporterTeamID TeamID
---@param transporterPosX number
---@param transporterPosY number
---@param transporterPosZ number
---@return nil
local function ExecuteLoadUnits(
	transporterID,
	transporterDefID,
	transporterTeamID,
	transporterPosX,
	transporterPosY,
	transporterPosZ
)
	local transporterAllyTeam = spGetUnitAllyTeam(transporterID)
	---@cast transporterAllyTeam -?
	for i = #transporterClaims[transporterID], 1, -1 do
		local passengerID = transporterClaims[transporterID][i]
		local passengerPosX, passengerPosY, passengerPosZ = spGetUnitPosition(passengerID)
		local passengerDefID = spGetUnitDefID(passengerID)
		local passengerTeamID = spGetUnitTeam(passengerID)
		local removalFlag = false
		local moveToTransporterFlag = false
		if claimedBy[transporterAllyTeam][passengerID] ~= transporterID then
			spEcho(
				"Error: claim inconsistency for passenger "
					.. passengerID
					.. " in transporter "
					.. transporterID
					.. "'s claims list"
			)
		end
		if
			not CanBeTransportedDynamic(
				passengerID,
				passengerDefID,
				passengerPosY,
				transporterID,
				transporterAllyTeam,
				transporterTeamID,
				passengerTeamID
			)
		then
			removalFlag = true
		end
		if not CanPassengerFitInTransporter(transporterID, passengerID, 0) then
			removalFlag = true
		end
		-- an enemy the area picked that can no longer be lifted
		if
			not removalFlag
			and not spAreTeamsAllied(passengerTeamID --[[@as TeamID]], transporterTeamID)
			and not EnemyLoadable(passengerID)
		then
			removalFlag = true
		end
		if removalFlag then
			releasePassenger(passengerID, transporterAllyTeam)
		elseif
			CanBeTransportedNow(
				passengerID,
				passengerTeamID,
				passengerPosX,
				passengerPosY,
				passengerPosZ,
				transporterID,
				transporterTeamID,
				transporterPosX,
				transporterPosY,
				transporterPosZ
			)
		then
			customTransportLoad[transporterDefID](transporterID, "PerformLoad", passengerID)
			removalFlag = true
		elseif
			CanMoveToTransporter(passengerID, transporterID, spGetGroundHeight(transporterPosX, transporterPosZ))
		then
			moveToTransporterFlag = true
		end
		if moveToTransporterFlag then
			spSetUnitMoveGoal(
				passengerID,
				transporterPosX,
				spGetGroundHeight(transporterPosX, transporterPosZ),
				transporterPosZ,
				64,
				nil,
				true
			)
		end
		if removalFlag then
			releasePassenger(passengerID, transporterAllyTeam)
		end
	end

	local passenger1 = transporterClaims[transporterID][1]
	if passenger1 and spValidUnitID(passenger1) then
		local skipMoveGoal = ALLOW_ENEMY_LOAD_MODE >= 5
			and not spAreTeamsAllied(spGetUnitTeam(passenger1) --[[@as TeamID]], transporterTeamID)
			and not spGetUnitIsStunned(passenger1)
		if not skipMoveGoal then
			local passenger1x, passenger1y, passenger1z = spGetUnitPosition(passenger1)
			---@cast passenger1x -?
			spSetUnitMoveGoal(transporterID, passenger1x, passenger1y, passenger1z)
		end
	end
end

---@param transporterID UnitID
---@param transporterDefID UnitDefID
---@param transporterTeamID TeamID
---@param cx number
---@param cy number
---@param cz number
---@param radius number
local function ExecuteAreaLoad(transporterID, transporterDefID, transporterTeamID, cx, cy, cz, radius)
	local passengerID = findUnitToTransport(transporterID, transporterTeamID, cx, cz, radius)

	while passengerID do
		claimPassenger(transporterID, passengerID, GetPassengerSize(passengerID), false)
		passengerID = findUnitToTransport(transporterID, transporterTeamID, cx, cz, radius)
	end

	if queuedSeats[transporterID] == 0 then
		-- done once nothing is left to claim, but not while an unload animation runs (canLoad is back up after it)
		if spGetUnitRulesParam(transporterID, "canLoad") == 1 then
			spUnitFinishCommand(transporterID)
		end
		return
	end
	local transporterPosX, transporterPosY, transporterPosZ = spGetUnitPosition(transporterID)
	---@cast transporterPosX -?
	local distToArea = distance2d(transporterPosX, transporterPosZ, cx, cz)
	if distToArea < radius then
		ExecuteLoadUnits(
			transporterID,
			transporterDefID,
			transporterTeamID,
			transporterPosX,
			transporterPosY,
			transporterPosZ
		)
	else
		spSetUnitMoveGoal(transporterID, cx, cy, cz, 64)
	end
end

---@param transporterID UnitID
---@param transporterDefID UnitDefID
---@param transporterTeamID TeamID
---@return nil
local function ExecuteSuccessiveLoadUnits(transporterID, transporterDefID, transporterTeamID)
	local idsToRemove = {} ---@type table<UnitID, true>
	local transporterAllyTeam = spGetUnitAllyTeam(transporterID)
	---@cast transporterAllyTeam -?

	-- 1: Get current queue, remove invalid units, claim valid ones
	local seats = spGetUnitRulesParam(transporterID, "transporterSeats")
	---@cast seats integer
	local queue = spGetUnitCommands(transporterID, seats)
	local i = 1
	local cmd = queue and queue[i]
	if not IsTransportFull(transporterID, queuedSeats[transporterID]) then
		while cmd and cmd.id == CMD_LOAD_UNIT and not IsTransportFull(transporterID, queuedSeats[transporterID]) do
			---@cast cmd.params -?
			local passengerID = cmd.params[1] ---@as UnitID
			local passengerTeamID = spGetUnitTeam(passengerID)
			local passengerDefID = spGetUnitDefID(passengerID)
			local _, passengerPosY = spGetUnitPosition(passengerID)
			if not CanBeTransportedStatic(passengerID, passengerDefID, transporterID) then
				idsToRemove[passengerID] = true
			elseif
				not CanBeTransportedDynamic(
					passengerID,
					passengerDefID,
					passengerPosY,
					transporterID,
					transporterAllyTeam,
					transporterTeamID,
					passengerTeamID
				)
			then
				idsToRemove[passengerID] = true
			elseif transporterID ~= claimedBy[transporterAllyTeam][passengerID] then
				claimPassenger(transporterID, passengerID, GetPassengerSize(passengerID), true)
			end
			i = i + 1
			cmd = queue and queue[i]
		end
	elseif IsTransportFull(transporterID, 0) then
		while cmd and cmd.id == CMD_LOAD_UNIT do
			---@cast cmd.params -?
			local passengerID = cmd.params[1] ---@as UnitID
			idsToRemove[passengerID] = true
			i = i + 1
			cmd = queue and queue[i]
		end
	end

	-- 2: proceed to loading all units in queue
	local transporterPosX, transporterPosY, transporterPosZ = spGetUnitPosition(transporterID)
	---@cast transporterPosX -?
	for i = #transporterClaims[transporterID], 1, -1 do
		local passengerID = transporterClaims[transporterID][i]
		local passengerDefID = spGetUnitDefID(passengerID)
		local passengerPosX, passengerPosY, passengerPosZ = spGetUnitPosition(passengerID)
		---@cast passengerPosX -?
		local removalFlag = false
		local moveToTransporterFlag = false
		if claimedBy[transporterAllyTeam][passengerID] ~= transporterID then
			spEcho(
				"Error: claim inconsistency for passenger "
					.. passengerID
					.. " in transporter "
					.. transporterID
					.. "'s claims list"
			)
		end
		local passengerTeamID = spGetUnitTeam(passengerID)
		if
			not CanBeTransportedDynamic(
				passengerID,
				passengerDefID,
				passengerPosY,
				transporterID,
				transporterAllyTeam,
				transporterTeamID,
				passengerTeamID
			)
		then
			removalFlag = true
		end
		if not CanPassengerFitInTransporter(transporterID, passengerID, 0) then
			removalFlag = true
		end
		if removalFlag then
			idsToRemove[passengerID] = true
		elseif
			CanBeTransportedNow(
				passengerID,
				passengerTeamID,
				passengerPosX,
				passengerPosY,
				passengerPosZ,
				transporterID,
				transporterTeamID,
				transporterPosX,
				transporterPosY,
				transporterPosZ
			)
		then
			customTransportLoad[transporterDefID](transporterID, "PerformLoad", passengerID)
			removalFlag = true
		elseif
			CanMoveToTransporter(passengerID, transporterID, spGetGroundHeight(transporterPosX, transporterPosZ))
		then
			moveToTransporterFlag = true
		end
		if moveToTransporterFlag then
			spSetUnitMoveGoal(
				passengerID,
				transporterPosX,
				spGetGroundHeight(transporterPosX, transporterPosZ),
				transporterPosZ,
				64,
				nil,
				true
			)
		end
		if removalFlag then
			idsToRemove[passengerID] = true
		end
	end

	for passengerID in pairs(idsToRemove) do
		releasePassenger(passengerID, transporterAllyTeam)
		-- a load command is only done once no unload animation is running either (canLoad is back up)
		local unloadingOver = spGetUnitRulesParam(transporterID, "canLoad") == 1
		if (queue[2] and queue[2].id ~= CMD_LOAD_UNIT) or not queue[2] then
			if unloadingOver then
				spUnitFinishCommand(transporterID)
			end
		elseif unloadingOver then
			for i = 1, #queue do
				local queued = queue[i]
				---@cast queued.params -?
				if queued.id == CMD_LOAD_UNIT and queued.params[1] == passengerID then
					spGiveOrderToUnit(transporterID, CMD.REMOVE, { queued.tag }, 0)
					break
				end
			end
		end
	end
	local passenger1 = transporterClaims[transporterID][1]
	if passenger1 and spValidUnitID(passenger1) then --it could have been loaded
		local skipMoveGoal = ALLOW_ENEMY_LOAD_MODE >= 5
			and not spAreTeamsAllied(spGetUnitTeam(passenger1) --[[@as TeamID]], transporterTeamID)
			and not spGetUnitIsStunned(passenger1)
		if not skipMoveGoal then
			local passenger1x, passenger1y, passenger1z = spGetUnitPosition(passenger1)
			---@cast passenger1x -?
			spSetUnitMoveGoal(transporterID, passenger1x, passenger1y, passenger1z)
		end
	end
end

---@class UnloadDrop
---@field tag integer
---@field x number
---@field y number
---@field z number
---@field passengerID UnitID
---@field facing integer
---@field originalX number
---@field originalY number
---@field originalZ number
---@field aboard boolean
---@field buildingDefID UnitDefID?
---@field padType UnitDefID?
---@field dropX number?
---@field dropY number?
---@field dropZ number?

-- The run of unload commands at the front of the queue, taken like successive loads: the first drop, then every
-- later one that a single hover spot can still serve together with those before it. The others wait their turn.
---@param drops UnloadDrop[]
---@param maxRadius number the widest circle a batch may fit in
---@return UnloadDrop[] batch, number hoverX, number hoverZ
local function pickUnloadBatch(drops, maxRadius)
	local first = drops[1]
	---@cast first -?
	local batch = { first }
	local hoverX, hoverZ = first.x, first.z
	for i = 2, #drops do
		local drop = drops[i]
		local near = true
		for j = 1, #batch do
			local member = batch[j]
			if distance2d(member.x, member.z, drop.x, drop.z) > 2 * maxRadius then
				near = false
				break
			end
		end
		if near then
			batch[#batch + 1] = drop
			local x, z, radius = smallestCircle(batch)
			if radius <= maxRadius - UNLOAD_BATCH_THRESHOLD then
				hoverX, hoverZ = x, z
			else
				batch[#batch] = nil
			end
		end
	end
	return batch, hoverX, hoverZ
end

-- What a transporter's successive unloads work from between frames: the run of unload commands at the front, the
-- batch one hover spot serves, and that spot. Only a search builds it; every later frame just checks it still holds.
---@class UnloadState
---@field drops UnloadDrop[] the run of unload commands at the front, in queue order
---@field batch UnloadDrop[]
---@field hoverX number
---@field hoverY number
---@field hoverZ number
---@field canUnload boolean
---@field unloadRadius number

local unloadStates = {} ---@type table<UnitID, UnloadState>

-- Greedy search: formulate the drops from the queue for the first time, pick the first batch and its hover spot, and
-- store them. The commands that can never be done go.
---@param transporterID UnitID
---@param canUnload boolean
---@param unloadRadius number
---@return UnloadState? state nil when no drop is left
local function searchUnloadBatch(transporterID, canUnload, unloadRadius)
	local queue = spGetUnitCommands(transporterID, -1)
	if not queue then
		return nil
	end
	local drops = {} ---@type UnloadDrop[]
	for i = 1, #queue do
		local cmd = queue[i]
		if cmd.id ~= CMD_UNLOAD_UNIT then
			break
		end
		local tag = cmd.tag
		---@cast tag -?
		local x, y, z, passengerID, facing, originalX, originalY, originalZ = ReadUnloadUnitParams(cmd.params)
		local aboard = x ~= nil and spGetUnitTransporter(passengerID --[[@as UnitID]]) == transporterID
		if not x then
			FinishUnloadCommand(transporterID, tag)
		elseif aboard or not canUnload then -- not aboard while still loading: it may yet be
			---@cast y -?
			---@cast z -?
			---@cast passengerID -?
			---@cast facing -?
			---@cast originalX -?
			---@cast originalY -?
			---@cast originalZ -?
			drops[#drops + 1] = {
				tag = tag,
				x = x,
				y = y,
				z = z,
				passengerID = passengerID,
				facing = facing,
				originalX = originalX,
				originalY = originalY,
				originalZ = originalZ,
				aboard = aboard,
				buildingDefID = buildingUnloadDefID(passengerID),
			}
		else
			FinishUnloadCommand(transporterID, tag)
		end
	end
	if #drops == 0 then
		return nil
	end
	local batch, hoverX, hoverZ = pickUnloadBatch(drops, unloadRadius)
	local hoverY = 0 ---@type number
	for i = 1, #batch do
		hoverY = hoverY + batch[i].y / #batch
	end
	return {
		drops = drops,
		batch = batch,
		hoverX = hoverX,
		hoverY = hoverY,
		hoverZ = hoverZ,
		canUnload = canUnload,
		unloadRadius = unloadRadius,
	}
end

-- Small update: the stored drops still are the run at the front of the queue (a replaced or finished command has a
-- new tag, so a moved spot shows too), the same passengers are aboard, and nothing else changed.
---@param transporterID UnitID
---@param state UnloadState
---@param canUnload boolean
---@param unloadRadius number
---@return boolean
local function unloadStateHolds(transporterID, state, canUnload, unloadRadius)
	if state.canUnload ~= canUnload or state.unloadRadius ~= unloadRadius then
		return false
	end
	local drops = state.drops
	for i = 1, #drops do
		local drop = drops[i]
		local cmdID, _, tag = spGetUnitCurrentCommand(transporterID, i)
		if cmdID ~= CMD_UNLOAD_UNIT or tag ~= drop.tag then
			return false
		end
		if (spGetUnitTransporter(drop.passengerID) == transporterID) ~= drop.aboard then
			return false
		end
	end
	return spGetUnitCurrentCommand(transporterID, #drops + 1) ~= CMD_UNLOAD_UNIT -- no unload joined the run
end

-- Successive unloads: the batch is set down all at once, once the transport hovers at its centre and every
-- passenger of it can go. Setting down some earlier would slow the transport on its way to the rest.
-- Two branches: a greedy search when there is nothing stored or something changed, otherwise the small update
-- carries on with the stored batch and hover spot.
---@param transporterID UnitID
---@param transporterDefID UnitDefID
---@param transporterTeamID TeamID
local function ExecuteSuccessiveUnloadUnits(transporterID, transporterDefID, transporterTeamID)
	local canUnload = spGetUnitRulesParam(transporterID, "canUnload") ~= 0
	local unloadRadius = unloadRadiusOf(transporterDefID)

	local state = unloadStates[transporterID]
	if not (state and unloadStateHolds(transporterID, state, canUnload, unloadRadius)) then
		state = searchUnloadBatch(transporterID, canUnload, unloadRadius)
		unloadStates[transporterID] = state
		if not state then
			return
		end
	end
	local batch, hoverX, hoverY, hoverZ = state.batch, state.hoverX, state.hoverY, state.hoverZ

	-- 1: the batch is ready when every passenger of it is aboard and within range
	local tx, ty, tz = spGetUnitPosition(transporterID)
	---@cast tx -?
	---@cast ty -?
	---@cast tz -?
	local everyoneAboard, inRange = canUnload, true
	for i = 1, #batch do
		local drop = batch[i]
		everyoneAboard = everyoneAboard and drop.aboard
		inRange = inRange and inTransportRange(tx, ty, tz, drop.x, drop.y, drop.z, unloadRadius)
	end
	local ready = everyoneAboard and inRange

	-- 2: a blocked spot is replaced by one at the nearest free spot
	local atCheckFrame = spGetGameFrame() % UNLOAD_POSITION_CHECK_INTERVAL
		== transporterID % UNLOAD_POSITION_CHECK_INTERVAL
	for i = 1, #batch do
		local drop = batch[i]
		if drop.aboard then
			local padType = drop.padType or drop.buildingDefID or GetUnloadPadType(transporterID, drop.passengerID)
			drop.padType = padType
			if not padType then
				FinishUnloadCommand(transporterID, drop.tag)
				return
			end
			if
				(ready or atCheckFrame)
				and spCallAsTeam(transporterTeamID, spTestBuildOrder, padType, drop.x, drop.y, drop.z, drop.facing)
					== 0
			then
				local newX, newY, newZ = FindUnloadCommandPosition(
					transporterID,
					transporterTeamID,
					padType,
					drop.originalX,
					drop.originalY,
					drop.originalZ,
					drop.facing
				)
				ApplyUnloadChange(transporterID, drop.tag, newX, newY, newZ)
				return
			end
		end
	end

	spSetUnitMoveGoal(transporterID, hoverX, hoverY, hoverZ) -- also while still loading
	if not ready then
		return
	end

	-- 3: every drop spot is settled before the first passenger goes
	local failed = false
	for i = 1, #batch do
		local drop = batch[i]
		local padType = drop.padType
		---@cast padType -?
		local dropX, dropY, dropZ
		if drop.buildingDefID then
			if spTestBuildOrder(padType, drop.x, drop.y, drop.z, drop.facing) ~= 0 then
				dropX, dropY, dropZ = drop.x, drop.y, drop.z
			end
		else
			dropX, dropY, dropZ =
				FindFinalUnloadPosition(transporterTeamID, padType, drop.x, drop.y, drop.z, drop.facing)
		end
		if not dropX then
			FinishUnloadCommand(transporterID, drop.tag)
			failed = true
		elseif
			isUnderwater(drop.passengerID, dropY --[[@as number]])
		then
			FinishUnloadCommand(transporterID, drop.tag)
			failed = true
		else
			drop.dropX, drop.dropY, drop.dropZ = dropX, dropY, dropZ
		end
	end
	if failed then
		unloadStates[transporterID] = nil
		return
	end

	local dropped = droppedBy[transporterID] or {}
	droppedBy[transporterID] = dropped
	for i = 1, #batch do
		local drop = batch[i]
		local padType = drop.padType
		local dropX, dropY, dropZ = drop.dropX, drop.dropY, drop.dropZ
		---@cast padType -?
		---@cast dropX -?
		---@cast dropY -?
		---@cast dropZ -?
		if spTestBuildOrder(padType, dropX, dropY, dropZ, drop.facing) == 1 then
			BuggerOff(dropX, dropY, dropZ, padType, transporterID)
		end
		local targets = GetUnloadTargets(transporterID, drop.passengerID, dropX, dropY, dropZ, false)
		for j = 1, #targets do
			local targetID = targets[j]
			if not dropped[targetID] and not isUnderwater(targetID, dropY) then
				dropped[targetID] = true
				customTransportUnload[transporterDefID](
					transporterID,
					"PerformUnload",
					targetID,
					dropX,
					dropY,
					dropZ,
					drop.buildingDefID ~= nil,
					drop.buildingDefID and drop.facing
				)
			end
		end
		FinishUnloadCommand(transporterID, drop.tag)
	end
	unloadStates[transporterID] = nil -- the batch is gone from the queue: the next frame searches again
end

---@param transporterID UnitID
---@param transporterDefID UnitDefID
---@param transporterTeamID TeamID
---@param cmdTag integer
---@param x number
---@param y number
---@param z number
---@param originalX number the point first asked for, searched around again when the spot gets blocked
---@param originalY number
---@param originalZ number
local function ExecuteUnloadAll(
	transporterID,
	transporterDefID,
	transporterTeamID,
	cmdTag,
	x,
	y,
	z,
	originalX,
	originalY,
	originalZ
)
	local passengers = spGetUnitIsTransporting(transporterID)
	local canUnload = spGetUnitRulesParam(transporterID, "canUnload") ~= 0
	if #passengers == 0 then
		if canUnload then
			spUnitFinishCommand(transporterID)
			return
		end
		spSetUnitMoveGoal(transporterID, x, y, z) -- still loading: head for the drop meanwhile
		return
	end

	local padType = GetUnloadPadType(transporterID)
	if not padType then
		spUnitFinishCommand(transporterID)
		return
	end
	local tx, ty, tz = spGetUnitPosition(transporterID)
	---@cast tx -?
	---@cast ty -?
	---@cast tz -?
	local readyToUnload = canUnload and inTransportRange(tx, ty, tz, x, y, z, unloadRadiusOf(transporterDefID))
	if
		(
			readyToUnload
			or spGetGameFrame() % UNLOAD_POSITION_CHECK_INTERVAL == transporterID % UNLOAD_POSITION_CHECK_INTERVAL
		) and spCallAsTeam(transporterTeamID, spTestBuildOrder, padType, x, y, z, 0) == 0
	then
		-- the spot got blocked: the command is replaced by one at the nearest free spot
		local newX, newY, newZ =
			FindUnloadCommandPosition(transporterID, transporterTeamID, padType, originalX, originalY, originalZ, 0)
		ApplyUnloadChange(transporterID, cmdTag, newX, newY, newZ)
		return
	end

	spSetUnitMoveGoal(transporterID, x, y, z)
	if not readyToUnload then
		return
	end
	local dropX, dropY, dropZ = FindFinalUnloadPosition(transporterTeamID, padType, x, y, z, 0)
	if not dropX then
		spUnitFinishCommand(transporterID)
		return
	end
	---@cast dropY -?
	---@cast dropZ -?
	if spTestBuildOrder(padType, dropX, dropY, dropZ, 0) == 1 then
		BuggerOff(dropX, dropY, dropZ, padType, transporterID)
	end
	local targets = GetUnloadTargets(transporterID, nil, dropX, dropY, dropZ, true)
	local dropped = droppedBy[transporterID] or {}
	droppedBy[transporterID] = dropped
	for i = 1, #targets do
		local targetID = targets[i]
		if not dropped[targetID] and not isUnderwater(targetID, dropY) then
			dropped[targetID] = true
			customTransportUnload[transporterDefID](
				transporterID,
				"PerformUnload",
				targetID,
				dropX,
				dropY,
				dropZ,
				false,
				nil
			)
		end
	end
	spUnitFinishCommand(transporterID)
end

-- FALLBACK FUNCTIONS

-- One coroutine per transporter and kind of unload, kept while the front command stays of that kind. Unload-unit
-- ones are successive: they follow the whole run of such commands at the front. The Execute functions finish the
-- commands themselves; the fallback always answers "handled, keep". A new coroutine is only started after a first
-- pass of the Execute function, so a command that can be done at once never starts one.

-- the unload-all command at the front, run through its Execute function
local function StepUnloadAll(transporterID, transporterDefID, transporterTeamID)
	local Q = spGetUnitCommands(transporterID, 1)
	local cmd = Q and Q[1]
	if not (cmd and cmd.id == CMD_UNLOAD_ALL) then
		return
	end
	local x, y, z, originalX, originalY, originalZ = ReadUnloadAllParams(cmd.params)
	local tag = cmd.tag
	---@cast tag -?
	if x then
		---@cast y -?
		---@cast z -?
		---@cast originalX -?
		---@cast originalY -?
		---@cast originalZ -?
		ExecuteUnloadAll(
			transporterID,
			transporterDefID,
			transporterTeamID,
			tag,
			x,
			y,
			z,
			originalX,
			originalY,
			originalZ
		)
	end
end

local function UnloadUnitFallback(transporterID, transporterDefID, transporterTeamID, cmdParams)
	if replacingUnload[transporterID] then
		return true, false
	end
	if not customTransportUnload[transporterDefID] or not ReadUnloadUnitParams(cmdParams) then
		spUnitFinishCommand(transporterID)
		return true, false
	end
	if not transporterCoroutines[transporterID] or transporterCoroutines[transporterID].type ~= "unload_unit" then
		-- first pass before coroutine for an early escape
		ExecuteSuccessiveUnloadUnits(transporterID, transporterDefID, transporterTeamID)
		if spGetUnitCurrentCommand(transporterID) == CMD_UNLOAD_UNIT then
			local co = coroutine.create(function()
				while true do
					coroutine.yield()
					if spGetUnitCurrentCommand(transporterID) ~= CMD_UNLOAD_UNIT then
						RemoveUnloadUnitCoroutine(transporterID)
						tryNextUnload(transporterID)
						break
					end
					ExecuteSuccessiveUnloadUnits(transporterID, transporterDefID, transporterTeamID)
				end
			end)
			RemoveTransporterCoroutine(transporterID)
			unloadUnitCoroutinesCount = unloadUnitCoroutinesCount + 1
			unloadUnitCoroutines[unloadUnitCoroutinesCount] = { co = co, transporterID = transporterID }
			transporterCoroutines[transporterID] = { type = "unload_unit", index = unloadUnitCoroutinesCount }
		else
			tryNextUnload(transporterID) -- the first pass finished the run: an unload of the other kind may follow
		end
	end
	return true, false
end

local function UnloadAllFallback(transporterID, transporterDefID, transporterTeamID, cmdParams)
	if replacingUnload[transporterID] then
		return true, false
	end
	if not customTransportUnload[transporterDefID] or not ReadUnloadAllParams(cmdParams) then
		spUnitFinishCommand(transporterID)
		return true, false
	end
	if not transporterCoroutines[transporterID] or transporterCoroutines[transporterID].type ~= "unload_all" then
		-- first pass before coroutine for an early escape
		StepUnloadAll(transporterID, transporterDefID, transporterTeamID)
		if spGetUnitCurrentCommand(transporterID) == CMD_UNLOAD_ALL then
			local co = coroutine.create(function()
				while true do
					coroutine.yield()
					if spGetUnitCurrentCommand(transporterID) ~= CMD_UNLOAD_ALL then
						RemoveUnloadAllCoroutine(transporterID)
						tryNextUnload(transporterID)
						break
					end
					StepUnloadAll(transporterID, transporterDefID, transporterTeamID)
				end
			end)
			RemoveTransporterCoroutine(transporterID)
			unloadAllCoroutinesCount = unloadAllCoroutinesCount + 1
			unloadAllCoroutines[unloadAllCoroutinesCount] = { co = co, transporterID = transporterID }
			transporterCoroutines[transporterID] = { type = "unload_all", index = unloadAllCoroutinesCount }
		else
			tryNextUnload(transporterID) -- the first pass finished the run: an unload of the other kind may follow
		end
	end
	return true, false
end

-- 0 when the unit or the point is gone: no throttling, and the caller's command check then winds its coroutine down
local function distanceToPoint(unitID, x, z)
	local unitX, _, unitZ = spGetUnitPosition(unitID)
	if not unitX or not x then
		return 0
	end
	return distance2d(unitX, unitZ, x, z)
end

local function LoadUnitFallback(transporterID, transporterDefID, transporterTeamID, cmdParams)
	-- first pass before coroutine for an early escape
	ExecuteSuccessiveLoadUnits(transporterID, transporterDefID, transporterTeamID)
	if not transporterCoroutines[transporterID] or transporterCoroutines[transporterID].type ~= "successive" then
		local co = coroutine.create(function()
			while true do
				coroutine.yield()
				local passengerPosX, _, passengerPosZ = spGetUnitPosition(cmdParams[1] --[[@as UnitID]])
				local disttoArea = distanceToPoint(transporterID, passengerPosX, passengerPosZ)
				while (disttoArea > 1024) and (spGetGameFrame() % 15 ~= transporterID % 15) do -- throttle
					coroutine.yield()
					passengerPosX, _, passengerPosZ = spGetUnitPosition(cmdParams[1] --[[@as UnitID]])
					disttoArea = distanceToPoint(transporterID, passengerPosX, passengerPosZ)
				end
				local Q = spGetUnitCommands(transporterID, 1)
				local cmd = Q and Q[1]
				if not (cmd and cmd.id == CMD_LOAD_UNIT) then
					RemoveSuccessiveCoroutine(transporterID)
					releaseAllClaims(transporterID)
					clearBoarding(transporterID)
					break
				end
				ExecuteSuccessiveLoadUnits(transporterID, transporterDefID, transporterTeamID)
			end
		end)
		RemoveTransporterCoroutine(transporterID)
		successiveLoadCoroutinesCount = successiveLoadCoroutinesCount + 1
		successiveLoadCoroutines[successiveLoadCoroutinesCount] = { co = co, transporterID = transporterID }
		transporterCoroutines[transporterID] = { type = "successive", index = successiveLoadCoroutinesCount }
	end
	return true, false
end

local function AreaLoadFallback(transporterID, transporterDefID, transporterTeamID, cmdParams, cmdTag)
	-- first pass before coroutine for an early escape
	ExecuteAreaLoad(
		transporterID,
		transporterDefID,
		transporterTeamID,
		cmdParams[1] --[[@as number]],
		cmdParams[2] --[[@as number]],
		cmdParams[3] --[[@as number]],
		cmdParams[4] --[[@as number]]
	)
	local currentID, _, currentTag = spGetUnitCurrentCommand(transporterID)
	if currentID == CMD_AREA_LOAD and currentTag == cmdTag then
		if not transporterCoroutines[transporterID] or transporterCoroutines[transporterID].type ~= "area" then
			local cx, cy, cz, radius = cmdParams[1], cmdParams[2], cmdParams[3], cmdParams[4]
			local co = coroutine.create(function()
				while true do
					coroutine.yield()
					local disttoArea = distanceToPoint(transporterID, cx, cz)
					while (disttoArea > 2 * radius) and (spGetGameFrame() % 15 ~= transporterID % 15) do -- throttle
						coroutine.yield()
						disttoArea = distanceToPoint(transporterID, cx, cz)
					end
					local Q = spGetUnitCommands(transporterID, 1)
					local cmd = Q and Q[1]
					if not (cmd and cmd.id == CMD_AREA_LOAD) then
						RemoveAreaLoadCoroutine(transporterID)
						releaseAllClaims(transporterID)
						break
					end
					local p = cmd.params
					---@cast p -?
					if p[1] ~= cx or p[2] ~= cy or p[3] ~= cz or p[4] ~= radius then
						-- area changed: drop old claims and track the new area
						releaseAllClaims(transporterID)
						cx, cy, cz, radius = p[1], p[2], p[3], p[4]
					end
					ExecuteAreaLoad(transporterID, transporterDefID, transporterTeamID, cx, cy, cz, radius)
				end
			end)
			RemoveTransporterCoroutine(transporterID)
			areaLoadCoroutinesCount = areaLoadCoroutinesCount + 1
			areaLoadCoroutines[areaLoadCoroutinesCount] = { co = co, transporterID = transporterID }
			transporterCoroutines[transporterID] = { type = "area", index = areaLoadCoroutinesCount }
		end
	end
	return true, false
end

-- GADGET FUNCTIONS

-- UNIT LIFECYCLE

function gadget:RecvLuaMsg(msg, playerID)
	local key, raw = msg:match("^tractorbeam_set (%a+) (%-?[%d%.]+)$")
	local range = key and liveSettings[key]
	if not range then
		return
	end
	local number = tonumber(raw)
	if not number then
		return true
	end
	local playerName = Spring.GetPlayerInfo(playerID, false) or "?"
	if not Spring.IsCheatingEnabled() then
		spEcho("Transport settings: " .. playerName .. " tried to change " .. key .. ", needs /cheat")
		return true
	end
	local value = math.max(range[1], math.min(range[2], number))
	if range[3] then
		value = math.floor(value + 0.5)
	end
	setLiveSetting(key, value)
	pickedLive[key] = true
	if SPEED_OVERRIDES[key] then
		refreshTransportSpeeds()
	end
	spEcho("Transport settings: " .. playerName .. " set " .. key .. " to " .. value)
	return true
end

function gadget:Initialize()
	local AllUnits = spGetAllUnits()
	for i = 1, #AllUnits do
		local unitID = AllUnits[i]
		local unitDefID = spGetUnitDefID(unitID)
		---@cast unitDefID -?
		if spGetUnitRulesParam(unitID, "inUnloadAnim") == 1 then
			spEcho("Repairing unit " .. unitID .. " stuck in unload anim on gadget initialization")
			spMoveCtrlDisable(unitID)
			spSetUnitRulesParam(unitID, "inUnloadAnim", 0, ALLIED_READ)
			EnablePassenger(unitID)
			spSetUnitRadiusAndHeight(unitID, UnitDefs[unitDefID].radius, UnitDefs[unitDefID].height)
			local unitPosX, _, unitPosZ = spGetUnitPosition(unitID)
			---@cast unitPosX -?
			spSetUnitPosition(unitID, unitPosX, spGetGroundHeight(unitPosX, unitPosZ), unitPosZ)
		end
		if (spGetUnitRulesParam(unitID, "inLoadAnim") or 0) > 0 then
			spEcho("Repairing unit " .. unitID .. " stuck in load anim on gadget initialization")
			EnablePassenger(unitID)
			spMoveCtrlDisable(unitID)
			spSetUnitRulesParam(unitID, "inLoadAnim", 0, ALLIED_READ)
			local unitPosX, _, unitPosZ = spGetUnitPosition(unitID)
			---@cast unitPosX -?
			spSetUnitPosition(unitID, unitPosX, spGetGroundHeight(unitPosX, unitPosZ), unitPosZ)
		end
		registerUnit(unitID, unitDefID)
	end
	spSetCustomCommandDrawData(CMD_AREA_LOAD, CMD.LOAD_UNITS, { 0.6, 0.6, 1, 0.5 }, true)
	spSetCustomCommandDrawData(CMD_LOAD_UNIT, CMD.LOAD_UNITS, { 0.6, 0.6, 1, 0.5 }, true)
	-- no area circle: the engine reads param 4 as a radius, and here it is a unit ID or a coordinate
	spSetCustomCommandDrawData(CMD_UNLOAD_UNIT, CMD.UNLOAD_UNITS, { 1, 0.8, 0, 0.5 }, false)
	spSetCustomCommandDrawData(CMD_UNLOAD_ALL, CMD.UNLOAD_UNITS, { 1, 0.8, 0, 0.5 }, false)
	gadgetHandler:RegisterAllowCommand(CMD.LOAD_UNITS)
	gadgetHandler:RegisterAllowCommand(CMD.LOAD_ONTO)
	gadgetHandler:RegisterAllowCommand(CMD.UNLOAD_UNIT)
	gadgetHandler:RegisterAllowCommand(CMD.UNLOAD_UNITS)
	gadgetHandler:RegisterAllowCommand(CMD_UNLOAD_UNIT)
	gadgetHandler:RegisterAllowCommand(CMD_UNLOAD_ALL)
	for key in pairs(liveSettings) do
		Spring.SetGameRulesParam("tractorbeam_" .. key, getLiveSetting(key))
	end
	local allyTeams = spGetAllyTeamList()
	for _, allyTeam in pairs(allyTeams) do
		claimedBy[allyTeam] = {}
	end
end

function gadget:UnitCreated(unitID, unitDefID, unitTeam)
	registerUnit(unitID, unitDefID)
end

function gadget:UnitCommand(
	unitID,
	unitDefID,
	unitTeam,
	cmdID,
	cmdParams,
	cmdOptions,
	cmdTag,
	playerID,
	fromSynced,
	fromLua,
	fromInsert
)
	-- a new plain order takes the unit off its way to a transporter, and starts a transport's next unloads afresh
	if
		(boardingOrder[unitID] or droppedBy[unitID])
		and not cmdOptions.shift
		and not fromInsert
		and not isStateCommand(unitID, cmdID)
	then
		boardingOrder[unitID] = nil
		droppedBy[unitID] = nil
	end
	if transporterClaims[unitID] ~= nil then
		local cmds = spGetUnitCommands(unitID, 1)
		if not (cmds[1] and (cmds[1].id == CMD_AREA_LOAD or cmds[1].id == CMD.LOAD_UNITS)) then
			releaseAllClaims(unitID)
		end
	end
end

function gadget:UnitCmdDone(unitID, unitDefID, unitTeam, cmdID, cmdParams, cmdOptions, cmdTag)
	if transporterClaims[unitID] ~= nil then
		local cmds = spGetUnitCommands(unitID, 1)
		if not (cmds[1] and (cmds[1].id == CMD_AREA_LOAD or cmds[1].id == CMD.LOAD_UNITS)) then
			releaseAllClaims(unitID)
		end
		if
			droppedBy[unitID]
			and not (
				cmds[1]
				and (cmds[1].id == CMD.UNLOAD_UNIT or cmds[1].id == CMD_UNLOAD_UNIT or cmds[1].id == CMD_UNLOAD_ALL)
			)
		then
			droppedBy[unitID] = nil
		end
	end
end

-- everything the gadget holds on a unit that leaves its hands: its claim as a passenger, its own claims and boarding
-- orders, its coroutine. A destroyed unit also loses its per-transporter state.
---@param unitID UnitID
---@param destroyed boolean? false when given to another team
---@return nil
local function cleanupUnit(unitID, destroyed)
	local transporterAllyTeam = spGetUnitAllyTeam(unitID)
	---@cast transporterAllyTeam -?
	releasePassenger(unitID, transporterAllyTeam)
	releaseAllClaims(unitID)
	RemoveTransporterCoroutine(unitID)
	boardingOrder[unitID] = nil
	droppedBy[unitID] = nil
	clearBoarding(unitID)
	if destroyed then
		consecutiveFramesOverEnemyPassenger[unitID] = nil
		transporterClaims[unitID] = nil
		queuedSeats[unitID] = nil
		unloadStates[unitID] = nil
	end
end

function gadget:UnitGiven(unitID, unitDefID, oldTeam, newTeam)
	cleanupUnit(unitID, false)
end

function gadget:UnitDestroyed(unitID, unitDefID, unitTeam, attackerID, attackerDefID, attackerTeam, weaponDefID)
	cleanupUnit(unitID, true)
	local transporterID = spGetUnitTransporter(unitID)
	if not transporterID then
		return
	end
	local transporterDefID = spGetUnitDefID(transporterID)
	if customTransportUnload[transporterDefID] then
		local gx, gy, gz = spGetUnitPosition(transporterID)
		customTransportUnload[transporterDefID](transporterID, "PerformUnload", unitID, gx, gy, gz)
	end
end

-- CMD LIFECYCLE

function gadget:GameFrame(frame)
	-- resumes and compacts in one pass; an entry removed from inside a coroutine may stay until next frame
	offset = 0
	for i = 1, unloadUnitCoroutinesCount do
		local co = unloadUnitCoroutines[i] and unloadUnitCoroutines[i].co or nil
		if co then
			local transporterID = unloadUnitCoroutines[i].transporterID
			local status = coroutine.status(co)
			if status == "suspended" then
				local ok, err = coroutine.resume(co)
				if not ok then
					spEcho("Error in CMD_UNLOAD_UNIT coroutine for transporter " .. transporterID .. ": " .. err)
					RemoveUnloadUnitCoroutine(transporterID)
				end
			else
				RemoveUnloadUnitCoroutine(transporterID)
			end
		end
		while unloadUnitCoroutines[i + offset] == nil and (i + offset) <= unloadUnitCoroutinesCount do
			offset = offset + 1
		end
		unloadUnitCoroutines[i] = unloadUnitCoroutines[i + offset]
		if i + offset <= unloadUnitCoroutinesCount then
			transporterCoroutines[unloadUnitCoroutines[i + offset].transporterID].index = i
		end
	end
	unloadUnitCoroutinesCount = unloadUnitCoroutinesCount - offset
	offset = 0
	for i = 1, unloadAllCoroutinesCount do
		local co = unloadAllCoroutines[i] and unloadAllCoroutines[i].co or nil
		if co then
			local transporterID = unloadAllCoroutines[i].transporterID
			local status = coroutine.status(co)
			if status == "suspended" then
				local ok, err = coroutine.resume(co)
				if not ok then
					spEcho("Error in CMD_UNLOAD_ALL coroutine for transporter " .. transporterID .. ": " .. err)
					RemoveUnloadAllCoroutine(transporterID)
				end
			else
				RemoveUnloadAllCoroutine(transporterID)
			end
		end
		while unloadAllCoroutines[i + offset] == nil and (i + offset) <= unloadAllCoroutinesCount do
			offset = offset + 1
		end
		unloadAllCoroutines[i] = unloadAllCoroutines[i + offset]
		if i + offset <= unloadAllCoroutinesCount then
			transporterCoroutines[unloadAllCoroutines[i + offset].transporterID].index = i
		end
	end
	unloadAllCoroutinesCount = unloadAllCoroutinesCount - offset
	-- resumes and compacts in one pass; an entry removed from inside a coroutine may stay until next frame
	offset = 0
	for i = 1, areaLoadCoroutinesCount do
		local co = areaLoadCoroutines[i] and areaLoadCoroutines[i].co or nil
		if co then
			local transporterID = areaLoadCoroutines[i].transporterID
			local status = coroutine.status(co)
			if status == "suspended" then
				local ok, err = coroutine.resume(co)
				if not ok then
					spEcho("Error in CMD_AREA_LOAD coroutine for transporter " .. transporterID .. ": " .. err)
					RemoveAreaLoadCoroutine(transporterID)
				end
			else
				RemoveAreaLoadCoroutine(transporterID)
			end
		end
		while areaLoadCoroutines[i + offset] == nil and (i + offset) <= areaLoadCoroutinesCount do
			offset = offset + 1
		end
		areaLoadCoroutines[i] = areaLoadCoroutines[i + offset]
		if i + offset <= areaLoadCoroutinesCount then
			transporterCoroutines[areaLoadCoroutines[i + offset].transporterID].index = i
		end
	end
	areaLoadCoroutinesCount = areaLoadCoroutinesCount - offset
	offset = 0
	for i = 1, successiveLoadCoroutinesCount do
		local co = successiveLoadCoroutines[i] and successiveLoadCoroutines[i].co or nil
		if co then
			local transporterID = successiveLoadCoroutines[i].transporterID
			local status = coroutine.status(co)
			if status == "suspended" then
				local ok, err = coroutine.resume(co)
				if not ok then
					spEcho("Error in CMD_LOAD_UNIT coroutine for transporter " .. transporterID .. ": " .. err)
					RemoveSuccessiveCoroutine(transporterID)
				end
			else
				RemoveSuccessiveCoroutine(transporterID)
			end
		end
		while successiveLoadCoroutines[i + offset] == nil and (i + offset) <= successiveLoadCoroutinesCount do
			offset = offset + 1
		end
		successiveLoadCoroutines[i] = successiveLoadCoroutines[i + offset]
		if i + offset <= successiveLoadCoroutinesCount then
			transporterCoroutines[successiveLoadCoroutines[i + offset].transporterID].index = i
		end
	end
	successiveLoadCoroutinesCount = successiveLoadCoroutinesCount - offset
end

---@return boolean used
---@return boolean remove
function gadget:CommandFallback(
	transporterID,
	transporterDefID,
	transporterTeamID,
	cmdID,
	cmdParams,
	cmdOptions,
	cmdTag
)
	if cmdID == CMD_UNLOAD_UNIT then
		return UnloadUnitFallback(transporterID, transporterDefID, transporterTeamID, cmdParams)
	elseif cmdID == CMD_UNLOAD_ALL then
		return UnloadAllFallback(transporterID, transporterDefID, transporterTeamID, cmdParams)
	elseif cmdID == CMD_LOAD_UNIT then
		return LoadUnitFallback(transporterID, transporterDefID, transporterTeamID, cmdParams)
	elseif cmdID == CMD_AREA_LOAD then
		return AreaLoadFallback(transporterID, transporterDefID, transporterTeamID, cmdParams, cmdTag)
	elseif cmdID == CMD_LOAD_WAIT then
		if spGetUnitRulesParam(transporterID, "canUnload") == 1 then
			spUnitFinishCommand(transporterID)
		end
		return true, false
	end
	return false, false
end

-- still required for the default load command
function gadget:AllowUnitTransport(
	transporterID,
	transporterDefID,
	transporterTeamID,
	passengerID,
	passengerDefID,
	passengerTeamID
)
	-- the attach our own load animation starts
	if spGetUnitRulesParam(passengerID, "inLoadAnim") == transporterID then
		return true
	end
	local transporterAllyTeam = spGetUnitAllyTeam(transporterID)
	---@cast transporterAllyTeam -?
	local _, passengerPosY = spGetUnitPosition(passengerID)
	return CanBeTransportedStatic(passengerID, passengerDefID, transporterID)
		and CanBeTransportedDynamic(
			passengerID,
			passengerDefID,
			passengerPosY,
			transporterID,
			transporterAllyTeam,
			transporterTeamID,
			passengerTeamID
		)
		and CanPassengerFitInTransporter(transporterID, passengerID, 0)
end

-- called every frame once the transport is within its loadingRadius of the drop, like a CommandFallback
function gadget:AllowUnitTransportUnload(
	transporterID,
	transporterDefID,
	transporterTeamID,
	passengerID,
	passengerDefID,
	passengerTeamID,
	goalX,
	goalY,
	goalZ
)
	if isUnderwater(passengerID, goalY) then
		return false
	end
	if not isAirTransport[transporterDefID] then
		return true
	end

	local transporterPosX, transporterPosY, transporterPosZ = spGetUnitPosition(transporterID)
	---@cast transporterPosX -?
	local Q = spGetUnitCommands(transporterID, 1)
	local unloadParams = Q and Q[1] and Q[1].id == CMD.UNLOAD_UNIT and Q[1].params
	-- passengerID is set for area unloads too; only a named unload carries the unit as its 4th param
	local buildingDefID = unloadParams and buildingUnloadDefID(unloadParams[4])
	local facing = (buildingDefID and unloadParams and unloadParams[5] or 0) --[[@as FacingInteger]]
	local unloadPadType = buildingDefID or GetUnloadPadType(transporterID)
	local blocked = spTestBuildOrder(unloadPadType, goalX, goalY, goalZ, facing)
	if blocked == 0 then
		goalX, goalY, goalZ = spClosestBuildPos(transporterTeamID, unloadPadType, goalX, goalY, goalZ, 512, 0, facing)
		-- no spot found comes back as -1, 0, 0
		if not goalX or goalX < 0 then
			-- for a building out of sight that blocks the spot once seen
			return false
		end
	end
	-- test for non-blocking mobile units in the way
	blocked = spTestBuildOrder(unloadPadType, goalX, goalY, goalZ, facing)
	if blocked == 1 then
		BuggerOff(goalX, goalY, goalZ, unloadPadType, transporterID)
	end

	local unloadRadius = unloadRadiusOf(transporterDefID)
	if not inTransportRange(transporterPosX, transporterPosY, transporterPosZ, goalX, goalY, goalZ, unloadRadius) then
		spSetUnitMoveGoal(transporterID, goalX, goalY, goalZ)
		return false
	end

	return true -- the engine unloads it: air transports without a tractor beam script
end

function gadget:AllowCommand(
	unitID,
	unitDefID,
	unitTeam,
	cmdID,
	cmdParams,
	cmdOptions,
	cmdTag,
	playerID,
	fromSynced,
	fromLua,
	fromInsert
)
	-- LOAD_ONTO: the transporter gets the load in front of its queue and the passenger walks to it.
	-- The passenger keeps no command of its own; other kinds of transport keep the engine's.
	if cmdID == CMD.LOAD_ONTO then
		local transporterID = cmdParams[1] ---@as UnitID
		if not transporterClaims[transporterID] then
			return true
		end
		local transporterTeam = spGetUnitTeam(transporterID)
		if not transporterTeam or not spAreTeamsAllied(unitTeam, transporterTeam) then
			return false
		end
		if fromInsert then
			return false
		end
		spGiveOrderToUnit(transporterID, CMD.INSERT, { 0, CMD_LOAD_UNIT, 0, unitID }, { "alt" })
		if not cmdOptions.shift then
			spGiveOrderToUnit(unitID, CMD.STOP, {}, 0)
		end
		boardingOrder[unitID] = transporterID
		return false
	end
	-- the rest is for air transports only
	if not isAirTransport[unitDefID] then
		return true
	end

	local isCustomUnload = cmdID == CMD_UNLOAD_UNIT or cmdID == CMD_UNLOAD_ALL
	if
		customTransportUnload[unitDefID] and (isCustomUnload or cmdID == CMD.UNLOAD_UNIT or cmdID == CMD.UNLOAD_UNITS)
	then
		-- our own reissues and replacements, and a drop that already carries its original point (6 or 8 params)
		if isCustomUnload and (snappingUnload[unitID] or replacingUnload[unitID] or #cmdParams >= 6) then
			return true
		end
		if not isCustomUnload then
			-- every tractor beam unload should come as TRANSPORT_UNLOAD_UNIT / TRANSPORT_UNLOAD_ALL: report this
			spEcho(
				("[TRACTOR UNLOAD BUG] engine %s given to tractor transport %d (player %s, fromLua %s, fromSynced %s, fromInsert %s, params %s): a widget or gadget still uses the engine unload command, please report"):format(
					cmdID == CMD.UNLOAD_UNIT and "UNLOAD_UNIT" or "UNLOAD_UNITS",
					unitID,
					tostring(playerID),
					tostring(fromLua),
					tostring(fromSynced),
					tostring(fromInsert),
					table.concat(cmdParams, ",")
				)
			)
		end
		local x, y, z = cmdParams[1], cmdParams[2], cmdParams[3]
		if not x or not y or not z then
			return false
		end
		local passengerID = ((cmdID == CMD.UNLOAD_UNIT or cmdID == CMD_UNLOAD_UNIT) and cmdParams[4] or nil) --[[@as UnitID?]]
		if passengerID and not spValidUnitID(passengerID) then
			passengerID = nil
		end
		local buildingDefID = buildingUnloadDefID(passengerID)
		local facing = buildingDefID and (cmdParams[5] or 0) or 0
		local padType = buildingDefID or GetUnloadPadType(unitID, passengerID, cmdOptions.shift)
		if not padType then
			return false
		end
		if buildingDefID and spCallAsTeam(unitTeam, spTestBuildOrder, padType, x, y, z, facing) == 0 then
			return false
		end
		local newX, newY, newZ = FindUnloadCommandPosition(unitID, unitTeam, padType, x, y, z, facing)
		if not newX then
			return false
		end
		local params = { newX, newY, newZ } ---@type number[]
		if passengerID then
			params[4] = passengerID
			if buildingDefID then
				params[5] = facing
			end
		end
		local newCmdID = passengerID and CMD_UNLOAD_UNIT or CMD_UNLOAD_ALL
		-- a custom drop already on its snapped spot, in its plain form, is taken as it is
		if cmdID == newCmdID and #cmdParams == #params and newX == x and newY == y and newZ == z then
			return true
		end
		snappingUnload[unitID] = true
		reissueOrder(unitID, newCmdID, params, cmdOptions, cmdTag, fromInsert)
		snappingUnload[unitID] = nil
		return false
	end

	-- LOAD_UNITS => reissue an area command or a successive load command depending on the number of params
	if cmdID == CMD.LOAD_UNITS then
		if #cmdParams == 4 then -- inserted area cmd
			reissueOrder(unitID, CMD_AREA_LOAD, cmdParams, cmdOptions, cmdTag, fromInsert)
		elseif #cmdParams == 1 then -- inserted successive cmd
			reissueOrder(unitID, CMD_LOAD_UNIT, cmdParams, cmdOptions, cmdTag, fromInsert)
		end
		return false -- reissued above, or malformed
	end

	-- UNLOAD_UNIT, one unit or all: the spot snaps to a free pad, and an empty transport
	-- still loading gets a wait in front so the unload comes after the load
	if cmdID == CMD.UNLOAD_UNIT then
		local transportedUnits = spGetUnitIsTransporting(unitID)
		local posX, posY, posZ = cmdParams[1], cmdParams[2], cmdParams[3]
		local targetID = cmdParams[4] ---@as UnitID
		if not spValidUnitID(targetID) then
			cmdParams[4] = nil
		end
		local needsShift = false ---@type boolean?
		local needsWaitStance = false ---@type boolean?
		local hasShift = cmdOptions.shift == true
		if #transportedUnits == 0 then
			local Q = spGetUnitCommands(unitID, 2)
			local queueEmpty = not Q or #Q == 0
			local inWaitStance = Q
				and Q[1]
				and (Q[1].id == CMD_AREA_LOAD or Q[1].id == CMD_LOAD_UNIT or Q[1].id == CMD_LOAD_WAIT)
			local hasMoreCommands = #Q > 1
			needsWaitStance = (queueEmpty or not hasShift) and not (inWaitStance and not hasMoreCommands)
			-- if we want to override queue, or have no waitStance/queue; we need to spawn a wait stance first
			needsShift = needsWaitStance or (inWaitStance and not hasMoreCommands)
			-- if we just spawned a wait stance, or are already on a wait stance, we need to keep the wait stance
			if needsWaitStance then
				spGiveOrderToUnit(unitID, CMD_LOAD_WAIT, { posX, posY, posZ }, { "" })
			end
			needsShift = needsShift and not hasShift
			if needsShift then
				cmdOptions.shift = true
				cmdOptions.coded = (cmdOptions.coded + CMD.OPT_SHIFT) --[[@as integer]]
			end
		end

		local buildingDefID = buildingUnloadDefID(cmdParams[4])
		local snapDefID = buildingDefID or GetUnloadPadType(unitID, cmdParams[4], cmdOptions.shift)
		local snapFacing = buildingDefID and cmdParams[5] or 0
		local newPosX, newPosY, newPosZ = spClosestBuildPos(unitTeam, snapDefID, posX, posY, posZ, 512, 0, snapFacing)
		if newPosX and newPosX >= 0 and (newPosX ~= posX or newPosY ~= posY or newPosZ ~= posZ) then
			cmdParams[1], cmdParams[2], cmdParams[3] = newPosX, newPosY, newPosZ
			reissueOrder(unitID, CMD.UNLOAD_UNIT, cmdParams, cmdOptions, cmdTag, fromInsert)
			return false
		end

		if needsShift then
			reissueOrder(unitID, CMD.UNLOAD_UNIT, cmdParams, cmdOptions, cmdTag, fromInsert)
			return false
		end

		return true
	end

	-- UNLOAD_UNITS => deprecated, reissue as UNLOAD_UNIT with undefined passengerID
	-- Special handling for position
	if cmdID == CMD.UNLOAD_UNITS then
		if cmdParams[4] then
			spEcho("Warning: CMD.UNLOAD_UNITS areas deprecated, replacing with single point CMD.UNLOAD_UNIT command")
		end
		local posX, posY, posZ = cmdParams[1], cmdParams[2], cmdParams[3]
		local newPosX, newPosY, newPosZ =
			spClosestBuildPos(unitTeam, GetUnloadPadType(unitID), posX, posY, posZ, 512, 0, 0)
		if newPosX and newPosX >= 0 and (newPosX ~= posX or newPosY ~= posY or newPosZ ~= posZ) then
			cmdParams[1], cmdParams[2], cmdParams[3] = newPosX, newPosY, newPosZ
			cmdParams[4] = nil
			cmdParams[5] = nil
			reissueOrder(unitID, CMD.UNLOAD_UNIT, cmdParams, cmdOptions, cmdTag, fromInsert)
		end
		return false
	end
	return true
end
