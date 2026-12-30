local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Deny Invalid Mex Orders",
		desc = "Denies mex build orders where there's no 100% yield and double building mexes",
		author = "badosu",
		version = "v1.0",
		date = "December 2023",
		license = "GNU GPL, v2 or later",
		layer = 1,
		enabled = true,
	}
end

if not gadgetHandler:IsSyncedCode() then
	return
end

local spGetUnitDefID = Spring.GetUnitDefID
local spGetUnitAllyTeam = Spring.GetUnitAllyTeam
local spGetUnitCurrentCommand = Spring.GetUnitCurrentCommand
local spGiveOrderToUnit = Spring.GiveOrderToUnit
local spGetTeamAllyTeamID = Spring.GetTeamAllyTeamID
local spGetUnitPosition = Spring.GetUnitPosition
local spGetUnitsInCylinder = Spring.GetUnitsInCylinder

local gExtractorRadius = Game.extractorRadius
---@cast gExtractorRadius number

local mexTier = {}
for uDefID, uDef in pairs(UnitDefs) do
	if uDef.extractsMetal > 0 then
		mexTier[uDefID] = tonumber(uDef.customParams.techlevel) or 1
	end
end

local spotFinder ---@type table
local buildersBySpot = {}
local newMexes = {}
local blockedRez = {}

function gadget:Initialize()
	gadgetHandler:RegisterAllowCommand(CMD.BUILD)
	gadgetHandler:RegisterAllowCommand(CMD.RESURRECT)
	spotFinder = GG.resource_spot_finder
	if spotFinder.isMetalMap then
		Spring.Log(gadget:GetInfo().name, LOG.INFO, "Metal map detected, removing self")
		gadgetHandler:RemoveGadget(self)
	end
end

local function mexExists(spot, allyTeamID, cmdX, cmdZ)
	local units = spGetUnitsInCylinder(spot.x, spot.z, gExtractorRadius)
	for _, unit in ipairs(units) do
		if mexTier[spGetUnitDefID(unit)] then
			local ux, _, uz = spGetUnitPosition(unit)
			if
				not (ux == cmdX and uz == cmdZ)
				and spGetUnitAllyTeam(unit) == allyTeamID
				and not Spring.GetUnitIsDead(unit)
			then
				return true
			end
		end
	end
	return false
end

-- Resurrection bypasses AllowUnitCreation. Check the actual resurrect target,
-- including wrecks whose target was changed after the feature was created.
local function occupiedMexWreck(featureID, allyTeamID)
	local name = Spring.GetFeatureResurrect(featureID)
	local def = name and UnitDefNames[name]
	if not def or not mexTier[def.id] then
		return false
	end
	local x, _, z = Spring.GetFeaturePosition(featureID)
	local spot = x and z and math.getClosestPosition(x, z, spotFinder.metalSpotsList)
	return spot and mexExists(spot, allyTeamID)
end

function gadget:AllowCommand(unitID, _, unitTeam, cmdID, cmdParams)
	if cmdID == CMD.RESURRECT then
		return #cmdParams ~= 1
			or cmdParams[1] < Game.maxUnits
			or not occupiedMexWreck(cmdParams[1] - Game.maxUnits, spGetTeamAllyTeamID(unitTeam))
	end
	if not mexTier[-cmdID] then
		return true
	end
	if spotFinder.isMetalMap then
		return true
	end

	local bx, bz = cmdParams[1], cmdParams[3]

	-- We find the closest metal spot to the assigned command position
	local closestSpot = math.getClosestPosition(bx, bz, spotFinder.metalSpotsList)

	-- We check if current order is to build mex in closest spot
	if not (closestSpot and GG.resource_spot_finder.IsMexPositionValid(closestSpot, bx, bz)) then
		return false
	end

	if mexExists(closestSpot, spGetTeamAllyTeamID(unitTeam), bx, bz) then
		return false
	end

	-- A hint only. Orders can be cancelled or replaced before anyone builds.
	local builders = buildersBySpot[closestSpot] or {}
	builders[unitID] = true
	buildersBySpot[closestSpot] = builders
	return true
end

function gadget:AllowUnitCreation(unitDefID, _, teamID, x, _, z)
	if not mexTier[unitDefID] then
		return true, true
	end
	if spotFinder.isMetalMap then
		return true, true
	end

	local closestSpot = math.getClosestPosition(x, z, spotFinder.metalSpotsList)
	if not closestSpot then
		return false, true
	end

	return not mexExists(closestSpot, spGetTeamAllyTeamID(teamID), x, z), true
end

function gadget:UnitCreated(unitID, unitDefID)
	if mexTier[unitDefID] then
		newMexes[unitID] = unitDefID
	end
end

local function redirectOrders(builderID, spot, unitDefID, unfinished, x, y, z)
	-- Insert before the original tag, then remove only that tag. Preserve
	-- queue order, modifiers and facing, including for a build already en route.
	for index = Spring.GetUnitCommandCount(builderID), 1, -1 do
		local id, options, tag, bx, _, bz, facing = spGetUnitCurrentCommand(builderID, index)
		local wanted = id and -id
		local tier = wanted and mexTier[wanted]
		-- An identical blueprint assists the frame and skips it if already finished.
		if tier and ((wanted == unitDefID and unfinished) or tier > mexTier[unitDefID]) then
			if
				bx
				and bz
				and (x ~= bx or z ~= bz)
				and math.distance2dSquared(bx, bz, spot.x, spot.z) <= gExtractorRadius * gExtractorRadius
				and math.getClosestPosition(bx, bz, spotFinder.metalSpotsList) == spot
			then
				-- GetUnitCurrentCommand returns a tag and options for every valid command.
				---@cast tag integer
				---@cast options integer
				---@cast id integer
				spGiveOrderToUnit(builderID, CMD.INSERT, { tag, id, options, x, y, z, facing or 0 }, 0)
				spGiveOrderToUnit(builderID, CMD.REMOVE, { tag }, 0)
			end
		end
	end
end

local function redirectBuilders(unitID, unitDefID)
	local x, y, z = spGetUnitPosition(unitID)
	if not (x and y and z) then
		return
	end
	local spot = math.getClosestPosition(x, z, spotFinder.metalSpotsList)
	local builders = buildersBySpot[spot]
	if not builders then
		return
	end
	local allyTeamID = spGetUnitAllyTeam(unitID)
	local unfinished = Spring.GetUnitIsBeingBuilt(unitID)
	for builderID in pairs(builders) do
		local ally = spGetUnitAllyTeam(builderID)
		if ally == allyTeamID then
			redirectOrders(builderID, spot, unitDefID, unfinished, x, y, z)
		end
		if not ally or ally == allyTeamID then
			builders[builderID] = nil
		end
	end
end

-- A spot can become occupied after the order, even during resurrection.
function gadget:AllowFeatureBuildStep(builderID, builderTeam, featureID, _, part)
	if part > 0 and occupiedMexWreck(featureID, spGetTeamAllyTeamID(builderTeam)) then
		blockedRez[builderID] = featureID
		return false
	end
	return true
end

local function skipBlockedRez(builderID, featureID)
	local id, _, tag, target, areaX, _, areaZ, radius = spGetUnitCurrentCommand(builderID)
	if id ~= CMD.RESURRECT or target ~= Game.maxUnits + featureID then
		return
	end
	if radius then
		local parent, options, parentTag, px, _, pz, pr = spGetUnitCurrentCommand(builderID, 2)
		if parent == CMD.RESURRECT and px == areaX and pz == areaZ and pr == radius then
			-- An area order would keep picking the same closest wreck. Preserve
			-- the other visible targets without disabling the feature for enemies.
			local team = Spring.GetUnitTeam(builderID)
			local ally = spGetUnitAllyTeam(builderID)
			local features = CallAsTeam(team, Spring.GetFeaturesInCylinder, areaX, areaZ, radius)
			---@cast features FeatureID[]
			local freshOnly = math.bit_and(options, CMD.OPT_META) ~= 0
			for _, otherID in ipairs(features) do
				local name = Spring.GetFeatureResurrect(otherID)
				if
					name
					and name ~= ""
					and not occupiedMexWreck(otherID, ally)
					and (not freshOnly or select(5, Spring.GetFeatureResources(otherID)) == 1)
				then
					spGiveOrderToUnit(
						builderID,
						CMD.INSERT,
						{ parentTag, CMD.RESURRECT, options, Game.maxUnits + otherID },
						0
					)
				end
			end
			spGiveOrderToUnit(builderID, CMD.REMOVE, { parentTag }, 0)
		end
	end
	spGiveOrderToUnit(builderID, CMD.REMOVE, { tag }, 0)
end

-- Never edit a builder's queue inside its build/resurrection step.
function gadget:GameFrame()
	-- Issuing orders can trigger callbacks that enqueue more work during iteration.
	if next(newMexes) then
		local pendingMexes = newMexes
		newMexes = {}
		for unitID, defID in pairs(pendingMexes) do
			if spGetUnitDefID(unitID) == defID and not Spring.GetUnitIsDead(unitID) then
				redirectBuilders(unitID, defID)
			end
		end
	end
	if next(blockedRez) then
		local pendingRez = blockedRez
		blockedRez = {}
		for builderID, featureID in pairs(pendingRez) do
			skipBlockedRez(builderID, featureID)
		end
	end
end
