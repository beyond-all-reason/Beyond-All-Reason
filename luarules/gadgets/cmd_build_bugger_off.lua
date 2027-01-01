local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Builder buggeroff",
		desc = "Enables busy builders and moving units to buggeroff",
		author = "Flameink",
		date = "March 14, 2025",
		version = "1.0",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

if not gadgetHandler:IsSyncedCode() then
	return
end

local math_abs = math.abs
local math_floor = math.floor
local math_diag = math.diag
local math_max = math.max
local math_min = math.min

local spGetUnitCommandCount = Spring.GetUnitCommandCount
local spGetUnitCurrentCommand = Spring.GetUnitCurrentCommand
local spGetUnitStates = Spring.GetUnitStates
local spGetUnitDefID = Spring.GetUnitDefID
local spGetUnitsInCylinder = Spring.GetUnitsInCylinder
local spGetUnitIsDead = Spring.GetUnitIsDead
local spGetUnitIsBeingBuilt = Spring.GetUnitIsBeingBuilt
local spGetUnitIsBuilding = Spring.GetUnitIsBuilding
local spGetUnitPosition = Spring.GetUnitPosition
local spGetUnitVelocity = Spring.GetUnitVelocity
local spGetUnitTeam = Spring.GetUnitTeam

local spPos2BuildPos = Spring.Pos2BuildPos
local spAreTeamsAllied = Spring.AreTeamsAllied
local spDestroyUnit = Spring.DestroyUnit
local spGiveOrderToUnit = Spring.GiveOrderToUnit
local spTestMoveOrder = Spring.TestMoveOrder

local gameSpeed = Game.gameSpeed
local footprint = Game.squareSize * Game.footprintScale
local squareSize = Game.squareSize ---@as integer

local CMD_MOVE = CMD.MOVE
local CMD_GUARD = CMD.GUARD
local CMD_INSERT = CMD.INSERT
local CMD_REMOVE = CMD.REMOVE
local CMD_OPT_ALT = CMD.OPT_ALT

local insertMoveParams = { 0, CMD_MOVE, CMD.OPT_INTERNAL, 0, 0, 0 }
local removeParams = { 0 }

local isStateCommand = {}
for commandName in pairs(VFS.Include("common/stateCommands.lua")) do
	local commandID = CMD[commandName] or GameCMD[commandName]
	if commandID then
		isStateCommand[commandID] = true
	end
end

local cachedUnitDefs = {} ---@type table<UnitDefID, table>
local unitSpeedMax = 0

for unitDefID, unitDef in pairs(UnitDefs) do
	if unitDef.speed > unitSpeedMax and not unitDef.canFly then
		unitSpeedMax = unitDef.speed
	end

	cachedUnitDefs[unitDefID] = {
		isImmobile = unitDef.isImmobile,
		isBlocking = not unitDef.reclaimable
			and unitDef.customParams.decoration
			and unitDef.customParams.subfolder ~= "other/hats",
		isBuilder = unitDef.isBuilder,
		radius = unitDef.radius,
		xsizeBuild = unitDef.xsize,
		zsizeBuild = unitDef.zsize,
		xsizeMobile = unitDef.moveDef.xsize or unitDef.xsize,
		zsizeMobile = unitDef.moveDef.zsize or unitDef.zsize,
	}
end

local gameFrame = 0
local mostRecentCommandFrame = {}
local areaCommandCooldown = {}
local slowUpdateBuilders = {}
local watchedBuilders = {}
local builderRadiusOffsets = {}
local builderUpdateCounts = {}
local builderBlockerCounts = {}
local builderTargetX = {}
local builderTargetZ = {}
local buggeroffMoveTags = {} ---@type table<UnitID, integer?>
local buggeroffMoveX = {}
local buggeroffMoveZ = {}
local visitedFrames = {}
local leftAloneFrames = {}
local leftAloneRadiusOffsets = {}
local leftAloneSiteX1 = {}
local leftAloneSiteZ1 = {}
local leftAloneSiteX2 = {}
local leftAloneSiteZ2 = {}
local nudgedFrames = {}
local exemptTeamFrames = {}
local cylinderCache = {}
local deferredRemoves = {}
local deferredSlowWatches = {}
local deferredWatches = {}
local needsUpdate = false
local isGivingOrder = false

local siteX1, siteZ1, siteX2, siteZ2 = 0.0, 0.0, 0.0, 0.0
local siteCenterX, siteCenterZ = 0.0, 0.0
local siteRadiusOffset = 0.0
local siteBlockedOffset = 0.0
local siteWasBlocked = false

local FAST_UPDATE_RADIUS = 400
local BUILDER_BUILD_RADIUS = 200 * Spring.GetModOptions().multiplier_builddistance -- ! varies per-unit
-- Assume the units are super-fast and medium-sized.
local SEARCH_RADIUS_OFFSET = unitSpeedMax + 2 * footprint
local FAST_UPDATE_FREQUENCY = gameSpeed * 0.5
local SLOW_UPDATE_FREQUENCY = FAST_UPDATE_FREQUENCY * 3 -- NB: must be a multiple
local BUGGEROFF_RADIUS_OFFSET = 4 * footprint
-- Move away based on predicted position with lookahead:
local BUGGEROFF_LOOKAHEAD = (1 / 6) * gameSpeed
local BLOCKING_LOOKAHEAD = 0.5 * FAST_UPDATE_FREQUENCY
local MAX_BUGGEROFF_TIME = 13
local MAX_BUGGEROFF_UPDATES = MAX_BUGGEROFF_TIME * gameSpeed / FAST_UPDATE_FREQUENCY
-- Don't buggeroff units that were ordered to do something recently
local USER_COMMAND_TIMEOUT = 2 * gameSpeed
-- Cooldown for area commands to prevent mass slowWatchBuilder calls
local AREA_COMMAND_COOLDOWN = 2 * gameSpeed
-- Clear units guarding a traveling builder out of its forward path corridor
local PATH_CLEAR_SEARCH_EXTRA = 3 * footprint
local PATH_CLEAR_FORWARD_EXTRA = 2 * footprint
local PATH_CLEAR_LATERAL_EXTRA = footprint

local TRANSITION_REMOVE = 1
local TRANSITION_SLOW = 2
local TRANSITION_WATCH = 3

---@return number, number
local function getFootprintCorner(x, z, xsize, zsize)
	local x1 = (math_floor(x / squareSize) - math_floor(xsize / 2)) * squareSize
	local z1 = (math_floor(z / squareSize) - math_floor(zsize / 2)) * squareSize
	return x1, z1
end

local function setupSite(buildDefID, buildDefData, x, y, z, facing, radiusOffset, blockerCount)
	local xsize, zsize = buildDefData.xsizeBuild, buildDefData.zsizeBuild ---@type number, number
	if facing and facing % 2 == 1 then
		xsize, zsize = zsize, xsize
	end
	local buildX, _, buildZ = spPos2BuildPos(buildDefID, x, y, z, facing)
	-- Each update loop runs over a single build site, so we set up once:
	siteX1, siteZ1 = getFootprintCorner(buildX, buildZ, xsize, zsize)
	siteX2 = siteX1 + xsize * squareSize
	siteZ2 = siteZ1 + zsize * squareSize
	siteCenterX, siteCenterZ = (siteX1 + siteX2) * 0.5, (siteZ1 + siteZ2) * 0.5
	siteWasBlocked = blockerCount > 0
	siteRadiusOffset = radiusOffset
	siteBlockedOffset = blockerCount > 1 and radiusOffset or 0
end

local function isFootprintInSiteFootprint(x, z, xsize, zsize)
	local x1, z1 = getFootprintCorner(x, z, xsize, zsize)
	return x1 < siteX2 and siteX1 < x1 + xsize * squareSize and z1 < siteZ2 and siteZ1 < z1 + zsize * squareSize
end

local function isFootprintInSiteRadiusOffset(x, z, xsize, zsize)
	local x1, z1 = getFootprintCorner(x, z, xsize, zsize)
	local dx = math_max(siteX1 - (x1 + xsize * squareSize), 0, x1 - siteX2)
	local dz = math_max(siteZ1 - (z1 + zsize * squareSize), 0, z1 - siteZ2)
	return math_diag(dx, dz) < siteRadiusOffset
end

local function isBlockingSite(x, z, vx, vz, xsize, zsize)
	return isFootprintInSiteFootprint(x, z, xsize, zsize)
		or isFootprintInSiteFootprint(x + vx * BLOCKING_LOOKAHEAD, z + vz * BLOCKING_LOOKAHEAD, xsize, zsize)
end

local function isNearSite(x, z, vx, vz, xsize, zsize)
	return isFootprintInSiteRadiusOffset(x, z, xsize, zsize)
		or isFootprintInSiteRadiusOffset(x + vx * BLOCKING_LOOKAHEAD, z + vz * BLOCKING_LOOKAHEAD, xsize, zsize)
end

local function isMovingAwayFromSite(x, z, vx, vz)
	return vx * (x - siteCenterX) + vz * (z - siteCenterZ) > 0
end

local function isMovingTowardSite(x, z, vx, vz)
	return vx * (x - siteCenterX) + vz * (z - siteCenterZ) < 0
end

local function isInTargetArea(unitID, x, z, radius)
	local ux, uy, uz = spGetUnitPosition(unitID)
	if not ux then
		return false
	end
	return math_diag(ux - x, uz - z) <= radius
end

local function getPositionAwayFromSite(x, z, xsize, zsize, radius, radiusOffset)
	-- Units can stop up to a square short of their move goal and need a square past the site:
	local halfX = (siteX2 - siteX1 + xsize * squareSize) * 0.5 + 2 * squareSize + radiusOffset
	local halfZ = (siteZ2 - siteZ1 + zsize * squareSize) * 0.5 + 2 * squareSize + radiusOffset

	local dx, dz = x - siteCenterX, z - siteCenterZ
	local length = math_diag(dx, dz)
	if length == 0 then
		dx, dz, length = 1, 0, 1
	end
	dx, dz = dx / length, dz / length

	local distanceFootprint
	if halfX * math_abs(dz) < halfZ * math_abs(dx) then
		distanceFootprint = halfX / math_abs(dx)
	else
		distanceFootprint = halfZ / math_abs(dz)
	end
	local distance = math_max(radius, distanceFootprint)
	return siteCenterX + dx * distance, siteCenterZ + dz * distance
end

local function isUnitRepeatOn(unitID)
	local states = spGetUnitStates(unitID)
	return states and states["repeat"] == true
end

local function restartBuggeroff(builderID)
	builderRadiusOffsets[builderID] = 0
	builderUpdateCounts[builderID] = 0
	builderBlockerCounts[builderID] = 0
end

local function clearBuilderState(builderID)
	builderRadiusOffsets[builderID] = nil
	builderUpdateCounts[builderID] = nil
	builderBlockerCounts[builderID] = nil
	builderTargetX[builderID] = nil
	builderTargetZ[builderID] = nil
end

local function watchBuilder(builderID)
	slowUpdateBuilders[builderID] = nil
	watchedBuilders[builderID] = true
	restartBuggeroff(builderID)
end

local function removeBuilder(builderID)
	slowUpdateBuilders[builderID] = nil
	watchedBuilders[builderID] = nil
	clearBuilderState(builderID)
end

local function slowWatchBuilder(builderID)
	watchedBuilders[builderID] = nil
	slowUpdateBuilders[builderID] = true
	clearBuilderState(builderID)
	needsUpdate = true -- Initial slow update in case the builder is already close.
end

local function ignoreBuggeroff(unitID, unitDefData)
	return unitDefData.isImmobile
		or spGetUnitIsDead(unitID) ~= false
		or spGetUnitIsBeingBuilt(unitID) ~= false
		or gameFrame - (mostRecentCommandFrame[unitID] or -USER_COMMAND_TIMEOUT) < USER_COMMAND_TIMEOUT
end

local function ignoreBuildSite(unitID)
	return leftAloneFrames[unitID] == gameFrame
		and leftAloneRadiusOffsets[unitID] >= siteRadiusOffset
		and leftAloneSiteX1[unitID] == siteX1
		and leftAloneSiteZ1[unitID] == siteZ1
		and leftAloneSiteX2[unitID] == siteX2
		and leftAloneSiteZ2[unitID] == siteZ2
end

local function giveOrderToUnit(unitID, cmdID, params, options)
	isGivingOrder = true
	spGiveOrderToUnit(unitID, cmdID, params, options)
	isGivingOrder = false
end

local function hasCommandQueued(unitID, tag)
	for index = 1, math_min(spGetUnitCommandCount(unitID) or 0, 10) do
		local _, _, queuedTag = spGetUnitCurrentCommand(unitID, index)
		if queuedTag == tag then
			return true
		end
	end
	return false
end

local function giveBuggeroffMove(unitID, sendX, sendY, sendZ)
	local previousTag = buggeroffMoveTags[unitID]
	if previousTag and hasCommandQueued(unitID, previousTag) then
		local previousDistance = math_diag(buggeroffMoveX[unitID] - siteCenterX, buggeroffMoveZ[unitID] - siteCenterZ)
		if previousDistance >= math_diag(sendX - siteCenterX, sendZ - siteCenterZ) then
			-- We already sent this unit away far enough.
			return
		end
	else
		previousTag = nil
	end

	insertMoveParams[4], insertMoveParams[5], insertMoveParams[6] = sendX, sendY, sendZ
	giveOrderToUnit(unitID, CMD_INSERT, insertMoveParams, CMD_OPT_ALT)

	local cmdID, _, tag, moveX, _, moveZ = spGetUnitCurrentCommand(unitID)
	if cmdID == CMD_MOVE and math_abs(moveX - sendX) <= 0.5 and math_abs(moveZ - sendZ) <= 0.5 then
		buggeroffMoveTags[unitID], buggeroffMoveX[unitID], buggeroffMoveZ[unitID] = tag, sendX, sendZ
	else
		buggeroffMoveTags[unitID] = nil
	end

	if previousTag then
		removeParams[1] = previousTag
		giveOrderToUnit(unitID, CMD_REMOVE, removeParams, 0)
	end
end

local function buggerOffUnit(unitID, unitDefID, unitDefData, siteRadius, sendY)
	local x, _, z = spGetUnitPosition(unitID)
	if not x then
		return false
	end
	local vx, _, vz = spGetUnitVelocity(unitID)
	if not vx then
		return false
	end

	local xsize, zsize = unitDefData.xsizeMobile, unitDefData.zsizeMobile
	local blockingSite = isBlockingSite(x, z, vx, vz, xsize, zsize)
	if
		not blockingSite
		and (
			isMovingAwayFromSite(x, z, vx, vz)
			or not isNearSite(x, z, vx, vz, xsize, zsize)
			or not (siteWasBlocked or isMovingTowardSite(x, z, vx, vz))
		)
	then
		leftAloneFrames[unitID], leftAloneRadiusOffsets[unitID] = gameFrame, siteRadiusOffset
		leftAloneSiteX1[unitID], leftAloneSiteZ1[unitID] = siteX1, siteZ1
		leftAloneSiteX2[unitID], leftAloneSiteZ2[unitID] = siteX2, siteZ2
		return false
	end
	visitedFrames[unitID] = gameFrame

	local radiusOffset = blockingSite and siteBlockedOffset or siteRadiusOffset
	local sendX, sendZ = getPositionAwayFromSite(
		x + vx * BUGGEROFF_LOOKAHEAD,
		z + vz * BUGGEROFF_LOOKAHEAD,
		xsize,
		zsize,
		siteRadius + radiusOffset + unitDefData.radius,
		radiusOffset
	)
	if spTestMoveOrder(unitDefID, sendX, sendY, sendZ) then
		giveBuggeroffMove(unitID, sendX, sendY, sendZ)
	end
	return blockingSite
end

local function buggerOffUnits(builderID, builderTeam, units, siteRadius, sendY)
	local blockerCount = 0

	for i = 1, #units do
		local unitID = units[i]
		local unitDefID = spGetUnitDefID(unitID)
		local unitDefData = unitDefID and cachedUnitDefs[unitDefID]

		if not unitDefData or unitID == builderID or visitedFrames[unitID] == gameFrame or ignoreBuildSite(unitID) then
			-- continue
		elseif unitDefData.isBlocking then
			visitedFrames[unitID] = gameFrame
			spDestroyUnit(unitID, false, true)
		elseif ignoreBuggeroff(unitID, unitDefData) then
			visitedFrames[unitID] = gameFrame
		elseif spAreTeamsAllied(spGetUnitTeam(unitID), builderTeam) then
			if buggerOffUnit(unitID, unitDefID, unitDefData, siteRadius, sendY) then
				blockerCount = blockerCount + 1
			end
		end
	end

	return blockerCount
end

local function isGuardingBuilder(unitID, builderID)
	local cmdID, _, _, guardTargetID = spGetUnitCurrentCommand(unitID, 1)
	return cmdID == CMD_GUARD and guardTargetID == builderID
end

---@return number?, number?
local function getPositionOutOfBuilderPath(ux, uz, unitRadius, bx, bz, dirX, dirZ, builderRadius)
	local toX, toZ = ux - bx, uz - bz
	local forward = toX * dirX + toZ * dirZ

	-- Signed offset along (dirZ, -dirX); positive = one side of the path
	local lateral = toX * dirZ - toZ * dirX
	local blockWidth = builderRadius + unitRadius
	local maxForward = blockWidth + PATH_CLEAR_FORWARD_EXTRA
	local absLateral = math_abs(lateral)

	if forward > 0 and forward < maxForward and absLateral < blockWidth then
		-- Push further out on the same side, never across the centerline.
		local side = lateral >= 0 and 1 or -1
		local clearDist = blockWidth + PATH_CLEAR_LATERAL_EXTRA
		local push = clearDist - absLateral
		return ux + dirZ * side * push, uz - dirX * side * push
	end
end

local function clearGuardsFromBuilderPath(builderID, bx, by, bz, tx, tz, builderDefData, visitFrames)
	local dx, dz = tx - bx, tz - bz
	local dist = math_diag(dx, dz)
	if dist < footprint or dist == 0 then
		return
	end

	local dirX, dirZ = dx / dist, dz / dist
	local builderRadius = builderDefData.radius
	local searchRadius = builderRadius + PATH_CLEAR_SEARCH_EXTRA
	local nearbyUnits = spGetUnitsInCylinder(bx, bz, searchRadius)

	for i = 1, #nearbyUnits do
		local unitID = nearbyUnits[i]
		if unitID ~= builderID and visitFrames[unitID] ~= gameFrame then
			local unitDefID = spGetUnitDefID(unitID)
			local unitDefData = unitDefID and cachedUnitDefs[unitDefID]
			if unitDefData and not ignoreBuggeroff(unitID, unitDefData) and isGuardingBuilder(unitID, builderID) then
				local ux, _, uz = spGetUnitPosition(unitID)
				if ux then
					local sendX, sendZ =
						getPositionOutOfBuilderPath(ux, uz, unitDefData.radius, bx, bz, dirX, dirZ, builderRadius)
					if sendX and spTestMoveOrder(unitDefID, sendX, by, sendZ) then
						insertMoveParams[4], insertMoveParams[5], insertMoveParams[6] = sendX, by, sendZ
						giveOrderToUnit(unitID, CMD_INSERT, insertMoveParams, CMD_OPT_ALT)
						visitFrames[unitID] = gameFrame
					end
				end
			end
		end
	end
end

local function getUnitsNearTarget(targetX, targetZ, searchRadius)
	local cache1 = cylinderCache[targetX]
	if not cache1 then
		cache1 = {}
		cylinderCache[targetX] = cache1
	end
	local cacheKey2 = targetZ * 10000 + searchRadius
	local units = cache1[cacheKey2]
	if not units then
		units = spGetUnitsInCylinder(targetX, targetZ, searchRadius)
		cache1[cacheKey2] = units
	end
	return units
end

local function updateBuildSite(builderID, buildDefID, buildDefData, targetX, targetY, targetZ, targetFacing)
	if targetX ~= builderTargetX[builderID] or targetZ ~= builderTargetZ[builderID] then
		builderTargetX[builderID], builderTargetZ[builderID] = targetX, targetZ
		restartBuggeroff(builderID)
	end

	local buildDefRadius = buildDefData.radius ---@as number
	local radiusOffset = builderRadiusOffsets[builderID] ---@as number
	local blockerCount = builderBlockerCounts[builderID] ---@as integer
	local units = getUnitsNearTarget(targetX, targetZ, SEARCH_RADIUS_OFFSET + buildDefRadius)
	setupSite(buildDefID, buildDefData, targetX, targetY, targetZ, targetFacing, radiusOffset, blockerCount)

	-- Make sure at least one builder per player is never told to move.
	local builderTeam = spGetUnitTeam(builderID)
	if exemptTeamFrames[builderTeam] ~= gameFrame then
		exemptTeamFrames[builderTeam] = gameFrame
		visitedFrames[builderID] = gameFrame
	end

	blockerCount = buggerOffUnits(builderID, builderTeam, units, buildDefRadius, targetY)

	local updateCount = builderUpdateCounts[builderID] + 1
	if updateCount >= MAX_BUGGEROFF_UPDATES or (not buildDefData.isImmobile and isUnitRepeatOn(builderID)) then
		return TRANSITION_REMOVE
	end

	if blockerCount > 0 then
		builderRadiusOffsets[builderID] = BUGGEROFF_RADIUS_OFFSET
	end
	builderUpdateCounts[builderID] = updateCount
	builderBlockerCounts[builderID] = blockerCount
end

local function updateWatchedBuilder(builderID)
	local cmdID, _, _, targetX, targetY, targetZ, targetFacing = spGetUnitCurrentCommand(builderID, 1)
	local x, y, z = spGetUnitPosition(builderID)
	local buildDefData = cmdID and cachedUnitDefs[-cmdID]

	if not x then
		return TRANSITION_REMOVE
	elseif buildDefData == nil then
		return TRANSITION_SLOW
	elseif spGetUnitIsBuilding(builderID) ~= nil then
		restartBuggeroff(builderID) -- Keep updating in case the builder has got another job nearby.
		return
	elseif spGetUnitIsBeingBuilt(builderID) ~= false then
		return
	end

	-- Keep guards from blocking the builder while it travels to the build site.
	local builderDefData = cachedUnitDefs[spGetUnitDefID(builderID)] ---@as table?
	if builderDefData then
		clearGuardsFromBuilderPath(builderID, x, y, z, targetX, targetZ, builderDefData, visitedFrames)
	end

	local targetDistance = math_diag(targetX - x, targetZ - z)
	if targetDistance > FAST_UPDATE_RADIUS then
		return TRANSITION_SLOW
	elseif targetDistance < BUILDER_BUILD_RADIUS + buildDefData.radius then
		return updateBuildSite(builderID, -cmdID, buildDefData, targetX, targetY, targetZ, targetFacing)
	end
end

local function updateSlowBuilder(builderID)
	local hasBuildCommand, buildCommandFirst = false, false
	local targetX, targetZ = 0, 0

	for index = 1, 5 do
		local cmdID, _, _, x, _, z = spGetUnitCurrentCommand(builderID, index)
		if cmdID == nil then
			break
		end
		if cmdID < 0 then
			hasBuildCommand = true
			if index == 1 and x and z then
				buildCommandFirst = true
				targetX, targetZ = x, z
			end
			break
		end
	end

	if not hasBuildCommand then
		return TRANSITION_REMOVE
	elseif buildCommandFirst and not spGetUnitIsBuilding(builderID) then
		-- Long-range travel: still clear guarding units from the builder's path
		local bx, by, bz = spGetUnitPosition(builderID)
		local builderDefData = cachedUnitDefs[spGetUnitDefID(builderID)] ---@as table?
		if bx and builderDefData then
			clearGuardsFromBuilderPath(builderID, bx, by, bz, targetX, targetZ, builderDefData, nudgedFrames)
		end

		if isInTargetArea(builderID, targetX, targetZ, FAST_UPDATE_RADIUS) then
			return TRANSITION_WATCH
		end
	end
end

function gadget:GameFrame(frame)
	gameFrame = frame
	if frame % FAST_UPDATE_FREQUENCY ~= 0 then
		return
	end

	cylinderCache = {}

	-- Collect deferred actions to avoid modifying tables during `pairs` iteration.
	local removeCount, slowCount = 0, 0
	for builderID in pairs(watchedBuilders) do
		local transition = updateWatchedBuilder(builderID)
		if transition == TRANSITION_REMOVE then
			removeCount = removeCount + 1
			deferredRemoves[removeCount] = builderID
		elseif transition == TRANSITION_SLOW then
			slowCount = slowCount + 1
			deferredSlowWatches[slowCount] = builderID
		end
	end
	for i = 1, removeCount do
		removeBuilder(deferredRemoves[i])
	end
	for i = 1, slowCount do
		slowWatchBuilder(deferredSlowWatches[i])
	end

	if not needsUpdate and frame % SLOW_UPDATE_FREQUENCY ~= 0 then
		return
	end
	needsUpdate = false

	local watchCount = 0
	removeCount = 0
	for builderID in pairs(slowUpdateBuilders) do
		local transition = updateSlowBuilder(builderID)
		if transition == TRANSITION_REMOVE then
			removeCount = removeCount + 1
			deferredRemoves[removeCount] = builderID
		elseif transition == TRANSITION_WATCH then
			watchCount = watchCount + 1
			deferredWatches[watchCount] = builderID
		end
	end
	for i = 1, removeCount do
		removeBuilder(deferredRemoves[i])
	end
	for i = 1, watchCount do
		watchBuilder(deferredWatches[i])
	end
end

-- TODO: restore ability to do `/luarules reload`, maybe re-add MetaUnitAdded

function gadget:MetaUnitRemoved(unitID, unitDefID, unitTeam)
	if cachedUnitDefs[unitDefID].isBuilder then
		removeBuilder(unitID)
	end
	mostRecentCommandFrame[unitID] = nil
	areaCommandCooldown[unitID] = nil
	buggeroffMoveTags[unitID] = nil
	buggeroffMoveX[unitID] = nil
	buggeroffMoveZ[unitID] = nil
end

function gadget:UnitCommandBatch(unitID, unitDefID, teamID)
	self:UnitCommand(unitID, unitDefID, teamID, CMD.ATTACK)
end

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
	fromLua
)
	if isGivingOrder or isStateCommand[cmdID] then
		return
	end
	if cachedUnitDefs[unitDefID].isBuilder then
		-- Throttle area command processing to avoid performance spikes with many builders
		if cmdID < 0 then -- Build command
			local lastAreaCommand = areaCommandCooldown[unitID]
			if not lastAreaCommand or gameFrame - lastAreaCommand >= AREA_COMMAND_COOLDOWN then
				slowWatchBuilder(unitID)
				areaCommandCooldown[unitID] = gameFrame
			end
		else
			-- Non-build commands always get tracked
			slowWatchBuilder(unitID)
		end
	end
	-- Ignore Lua-issued orders so they don't immunize units
	if not fromLua then
		mostRecentCommandFrame[unitID] = gameFrame
	end
end

function gadget:Initialize()
	gadgetHandler:RegisterUnitCommand(CMD.ANY)
end
