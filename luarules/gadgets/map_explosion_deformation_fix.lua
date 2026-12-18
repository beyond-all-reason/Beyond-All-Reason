local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Explosion Deformation Fix",
		desc = "Settle surviving structures onto their deformed foundations",
		author = "Damgam, GoogleFrog, BAR contributors",
		license = "GNU GPL, v2 or later",
		layer = -100,
		enabled = true,
	}
end

if not gadgetHandler:IsSyncedCode() then
	return
end

-- A crater takes 10 frames to form. Blast damage can kill the building later, so wait for both before leveling.
-- A crater can clip a corner and miss the center, so use the average height across the footprint.
-- This reimplements logic from https://github.com/beyond-all-reason/RecoilEngine/tree/a397adc5ea6a931f861e2b36f6b243df37b5e9be
-- BasicMapDamage.h, GameHelper.cpp, GameHelper.h, BuildInfo.cpp, BasicMapDamage.cpp, Builder.cpp, Builder.h, ScriptMoveType.cpp
local squareSize = Game.squareSize
local FOUNDATION_MOVE_TAG = 0x464E44 -- "FND"
local getGroundHeight = Spring.GetGroundHeight
local pendingFoundations = {}
local trackedBuildings = {}
-- Include 5x5 solars. Smaller foundations still protect neighboring terrain during settlement.
local MIN_FOOTPRINT_SIZE = 5 * Game.footprintScale
local footprintsByUnitDefID = {}
local largestHalfExtent = 0.0
local crateringWeapons = {}

for unitDefID, unitDef in pairs(UnitDefs) do
	if unitDef.isImmobile and unitDef.levelGround and not unitDef.customParams.mobilebuilding then
		-- From Builder.cpp:862-865
		local halfWidth, halfDepth = unitDef.xsize * squareSize / 2, unitDef.zsize * squareSize / 2
		footprintsByUnitDefID[unitDefID] = {
			halfWidth = halfWidth,
			halfDepth = halfDepth,
			maxHalfExtent = math.max(halfWidth, halfDepth),
			floatOnWater = unitDef.floatOnWater,
			shouldTrack = math.max(unitDef.xsize, unitDef.zsize) >= MIN_FOOTPRINT_SIZE,
		}
		largestHalfExtent = math.max(largestHalfExtent, halfWidth, halfDepth)
	end
end

for weaponDefID, weaponDef in pairs(WeaponDefs) do
	if weaponDef.craterAreaOfEffect >= squareSize and weaponDef.damages.craterMult > 0 then
		-- From BasicMapDamage.h:65, GameHelper.cpp:166-172 and GameHelper.h:273
		local damageTravelFrames = weaponDef.explosionSpeed > 0
				and math.ceil(weaponDef.damageAreaOfEffect / weaponDef.explosionSpeed)
			or 128
		crateringWeapons[weaponDefID] = {
			radius = weaponDef.craterAreaOfEffect,
			settleDelayFrames = math.max(10, math.min(128, damageTravelFrames)) + 1,
		}
	end
end

local function getFootprintBounds(unitID, footprint, x, z)
	if not x or Spring.GetUnitIsDead(unitID) or (footprint.floatOnWater and getGroundHeight(x, z) < 0) then
		return
	end
	local halfWidth, halfDepth = footprint.halfWidth, footprint.halfDepth
	-- From BuildInfo.cpp:73-83
	if halfWidth ~= halfDepth and Spring.GetUnitBuildFacing(unitID) % 2 == 1 then
		halfWidth, halfDepth = halfDepth, halfWidth
	end
	return math.max(0, x - halfWidth),
		math.min(Game.mapSizeX, x + halfWidth),
		math.max(0, z - halfDepth),
		math.min(Game.mapSizeZ, z + halfDepth)
end

-- For Recoil’s build-height calculation, see GameHelper.cpp:1206-1243.
local function sampleGroundHeights(foundation)
	local heightSamples, sum = {}, 0.0
	for x = foundation.minX, foundation.maxX, squareSize do
		for z = foundation.minZ, foundation.maxZ, squareSize do
			local height = getGroundHeight(x, z)
			heightSamples[#heightSamples + 1] = height
			sum = sum + height
		end
	end
	return heightSamples, sum / #heightSamples
end

local function allowDeformation(unitID)
	local isBlocking, isSolidObjectCollidable, isProjectileCollidable, isRaySegmentCollidable, isCrushable, blocksEnemyPushing =
		Spring.GetUnitBlocking(unitID)
	Spring.SetUnitBlocking(
		unitID,
		isBlocking,
		isSolidObjectCollidable,
		isProjectileCollidable,
		isRaySegmentCollidable,
		isCrushable,
		blocksEnemyPushing,
		false
	)
end

function gadget.UnitCreated(_, unitID, unitDefID)
	allowDeformation(unitID)
	local footprint = footprintsByUnitDefID[unitDefID]
	if footprint and footprint.shouldTrack then
		trackedBuildings[unitID] = footprint
	end
end

local function checkImpact(unitID, footprint, x, z, radius, settleFrame)
	local foundation = pendingFoundations[unitID]
	local minX, maxX, minZ, maxZ
	if foundation then
		minX, maxX, minZ, maxZ = foundation.minX, foundation.maxX, foundation.minZ, foundation.maxZ
	else
		-- Read the live position so relocated buildings are tested at their current site.
		local buildingX, _, buildingZ = Spring.GetUnitPosition(unitID)
		local searchRadius = radius + footprint.maxHalfExtent
		if not buildingX or math.abs(buildingX - x) > searchRadius or math.abs(buildingZ - z) > searchRadius then
			return
		end
		minX, maxX, minZ, maxZ = getFootprintBounds(unitID, footprint, buildingX, buildingZ)
		if not minX then
			return
		end
	end

	local distanceX = math.max(minX - x, 0.0, x - maxX)
	local distanceZ = math.max(minZ - z, 0.0, z - maxZ)
	if distanceX * distanceX + distanceZ * distanceZ > radius * radius or Spring.GetUnitIsBeingBuilt(unitID) then
		return
	end
	if foundation then
		foundation.settleFrame = math.max(foundation.settleFrame, settleFrame)
	elseif not Spring.MoveCtrl.IsEnabled(unitID) then
		foundation = { minX = minX, maxX = maxX, minZ = minZ, maxZ = maxZ, settleFrame = settleFrame }
		foundation.initialHeights = sampleGroundHeights(foundation)
		pendingFoundations[unitID] = foundation
		Spring.MoveCtrl.Enable(unitID)
		Spring.MoveCtrl.SetTag(unitID, FOUNDATION_MOVE_TAG)
		Spring.MoveCtrl.SetExtrapolate(unitID, false)
		Spring.MoveCtrl.SetTrackGround(unitID, false)
	end
end

function gadget.Explosion(_, weaponDefID, x, y, z)
	local weapon = crateringWeapons[weaponDefID]
	if not weapon then
		return false
	end
	-- From GameHelper.cpp:263-270, 306-316 and BasicMapDamage.cpp:90-104
	local altitude = y - getGroundHeight(x, z)
	local radius = weapon.radius - altitude
	if altitude < -1 or radius < squareSize then
		return false
	end
	local settleFrame = Spring.GetGameFrame() + weapon.settleDelayFrames
	for unitID, footprint in pairs(trackedBuildings) do
		checkImpact(unitID, footprint, x, z, radius, settleFrame)
	end
	return false
end

local function getNeighborFootprints(unitID, foundation)
	local neighborFootprints = {}
	local padding = largestHalfExtent + 3 * squareSize
	for _, neighborID in
		ipairs(
			Spring.GetUnitsInRectangle(
				foundation.minX - padding,
				foundation.minZ - padding,
				foundation.maxX + padding,
				foundation.maxZ + padding
			)
		)
	do
		local footprint = footprintsByUnitDefID[Spring.GetUnitDefID(neighborID)]
		if neighborID ~= unitID and footprint then
			local x, _, z = Spring.GetUnitPosition(neighborID)
			local minX, maxX, minZ, maxZ = getFootprintBounds(neighborID, footprint, x, z)
			if minX then
				neighborFootprints[#neighborFootprints + 1] = { minX = minX, maxX = maxX, minZ = minZ, maxZ = maxZ }
			end
		end
	end
	return neighborFootprints
end

local function isInsideNeighborFootprint(neighborFootprints, x, z)
	for _, neighbor in ipairs(neighborFootprints) do
		if x >= neighbor.minX and x <= neighbor.maxX and z >= neighbor.minZ and z <= neighbor.maxZ then
			return true
		end
	end
	return false
end

-- From Builder.h:65 and Builder.cpp:160-201
local function slopeTerrainEdge(x, z, stepX, stepZ, neighborFootprints)
	local outerX, outerZ = x + 3 * stepX, z + 3 * stepZ
	if outerX < 0 or outerZ < 0 or outerX >= Game.mapSizeX or outerZ >= Game.mapSizeZ then
		return
	end
	local steps = 3
	for step = 1, 2 do
		if isInsideNeighborFootprint(neighborFootprints, x + step * stepX, z + step * stepZ) then
			steps = step
			break
		end
	end
	local edgeHeight, outerHeight = getGroundHeight(x, z), getGroundHeight(x + steps * stepX, z + steps * stepZ)
	for step = 1, steps - 1 do
		Spring.SetHeightMap(x + step * stepX, z + step * stepZ, edgeHeight + (outerHeight - edgeHeight) * step / steps)
	end
end

local function levelFoundation(foundation, targetHeight, neighborFootprints)
	for x = foundation.minX, foundation.maxX, squareSize do
		for z = foundation.minZ, foundation.maxZ, squareSize do
			if not isInsideNeighborFootprint(neighborFootprints, x, z) then
				Spring.SetHeightMap(x, z, targetHeight)
			end
		end
	end
	for z = foundation.minZ, foundation.maxZ, squareSize do
		slopeTerrainEdge(foundation.minX, z, -squareSize, 0, neighborFootprints)
		slopeTerrainEdge(foundation.maxX, z, squareSize, 0, neighborFootprints)
	end
	for x = foundation.minX, foundation.maxX, squareSize do
		slopeTerrainEdge(x, foundation.minZ, 0, -squareSize, neighborFootprints)
		slopeTerrainEdge(x, foundation.maxZ, 0, squareSize, neighborFootprints)
	end
end

local function releaseBuilding(unitID)
	if Spring.MoveCtrl.GetTag(unitID) ~= FOUNDATION_MOVE_TAG then
		return
	end
	local wasBlocking = Spring.GetUnitBlocking(unitID)
	local yardOpen = wasBlocking and Spring.GetUnitCOBValue(unitID, COB.YARD_OPEN)
	-- See ScriptMoveType.cpp:71-77.
	Spring.MoveCtrl.Disable(unitID)
	if wasBlocking then
		Spring.SetUnitBlocking(unitID, true)
		if yardOpen == 1 then
			Spring.SetUnitCOBValue(unitID, COB.YARD_OPEN, 1)
		end
	end
end

local function settleBuilding(unitID, foundation)
	if Spring.MoveCtrl.GetTag(unitID) ~= FOUNDATION_MOVE_TAG then
		return
	end
	local currentHeights, targetHeight = sampleGroundHeights(foundation)
	for sampleIndex, height in ipairs(currentHeights) do
		if math.abs(height - foundation.initialHeights[sampleIndex]) > 0.00001 then
			local x, _, z = Spring.GetUnitPosition(unitID)
			if x and z then
				local neighborFootprints = getNeighborFootprints(unitID, foundation)
				Spring.SetHeightMapFunc(function()
					levelFoundation(foundation, targetHeight, neighborFootprints)
				end)
				Spring.MoveCtrl.SetPosition(unitID, x, getGroundHeight(x, z), z)
			end
			break
		end
	end
	releaseBuilding(unitID)
end

function gadget.GameFrame(_, frame)
	if not next(pendingFoundations) then
		return
	end
	local buildingsToSettle = {}
	for unitID, foundation in pairs(pendingFoundations) do
		if frame >= foundation.settleFrame then
			buildingsToSettle[#buildingsToSettle + 1] = unitID
		end
	end
	table.sort(buildingsToSettle)
	for _, unitID in ipairs(buildingsToSettle) do
		if not Spring.GetUnitIsDead(unitID) then
			settleBuilding(unitID, pendingFoundations[unitID])
		end
		pendingFoundations[unitID] = nil
	end
end

function gadget.UnitDestroyed(_, unitID)
	trackedBuildings[unitID] = nil
	pendingFoundations[unitID] = nil
end

function gadget.UnitReverseBuilt(_, unitID)
	if pendingFoundations[unitID] then
		pendingFoundations[unitID] = nil
		releaseBuilding(unitID)
	end
end

function gadget.Shutdown()
	for unitID in pairs(pendingFoundations) do
		releaseBuilding(unitID)
	end
end

function gadget:Initialize()
	if not Game.mapDamage then
		gadgetHandler:RemoveGadget(self)
		return
	end
	for weaponDefID in pairs(crateringWeapons) do
		gadgetHandler:RegisterExplosion(weaponDefID)
	end
	for _, unitID in ipairs(Spring.GetAllUnits()) do
		self:UnitCreated(unitID, Spring.GetUnitDefID(unitID))
	end
end
