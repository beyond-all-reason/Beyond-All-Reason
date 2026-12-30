if
	not (
		Spring.GetModOptions().ruins == "enabled"
		or (Spring.GetModOptions().ruins == "scav_only" and BAR.Utilities.Gametype.IsScavengers())
	)
then
	return
end

local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "ruin spawn",
		desc = "123",
		author = "Damgam",
		date = "2020",
		license = "GNU GPL, v2 or later",
		layer = -100,
		enabled = true,
	}
end

if not gadgetHandler:IsSyncedCode() then
	return false
end

-- these are used in poschecks.lua so aren't localized here
local mapsizeX = Game.mapSizeX
local mapsizeZ = Game.mapSizeZ
local GaiaTeamID = Spring.GetGaiaTeamID()
local GaiaAllyTeamID = select(6, Spring.GetTeamInfo(GaiaTeamID))

local ruinDensity = Spring.GetModOptions().ruins_density
local ruinDensityMultiplier = 1
local ruinMexGeoChance = 0.33
if ruinDensity == "veryrare" then
	ruinDensityMultiplier = 0.25
	ruinMexGeoChance = 0.07
elseif ruinDensity == "rare" then
	ruinDensityMultiplier = 0.5
	ruinMexGeoChance = 0.15
elseif ruinDensity == "normal" then
	ruinDensityMultiplier = 1
	ruinMexGeoChance = 0.33
elseif ruinDensity == "dense" then
	ruinDensityMultiplier = 2
	ruinMexGeoChance = 0.66
elseif ruinDensity == "verydense" then
	ruinDensityMultiplier = 4
	ruinMexGeoChance = 0.8
end

math_random = math.random -- not a local cause the includes below use it

local blueprintController = require("luarules/gadgets/ruins/Blueprints/BYAR/blueprint_controller")
local positionCheckLibrary = require("luarules/gadgets/include/position_checks")
local scavConfig = require("luarules/configs/scav_spawn_defs")

-- spawnAmountBudget scales ruin amounts with map area.
local spawnAmountBudget = (math.ceil(math.ceil(mapsizeX * mapsizeZ) / 1000000)) * 3
local blueprintTicksTotal = math.floor((spawnAmountBudget + 5) / math.ceil(5 / ruinDensityMultiplier))

local lavaLevel = BAR.Lava.isLavaMap and BAR.Lava.level or -math.huge

local unitHalfFootprint = {}
local maxUnitHalfFootprint = 0
for unitDefID, unitDef in pairs(UnitDefs) do
	-- xsize/zsize are footprint sizes in map squares
	local halfFootprint = math.max(unitDef.xsize, unitDef.zsize) * Game.squareSize / 2
	unitHalfFootprint[unitDefID] = halfFootprint

	if halfFootprint > maxUnitHalfFootprint then
		maxUnitHalfFootprint = halfFootprint
	end
end

-- TODO: Add weights to this crap.
local landMexesList = {
	"armmex",
	"armamex",
	"armmoho",
	"armmoho",
	"armmoho",
	"armmoho",
	"armshockwave",
	"cormex",
	"corexp",
	"cormoho",
	"cormoho",
	"cormoho",
	"cormoho",
	"cormexp",
	"cormexp",
	"legmex",
	"legmext15",
	"legmoho",
	"legmoho",
	"legmoho",
	"legmoho",
	"legmohocon",
	"legmohocon",
}

local seaMexesList = {
	"armmex",
	"armuwmme",
	"armuwmme",
	"armuwmme",
	"armuwmme",
	"cormex",
	"coruwmme",
	"coruwmme",
	"coruwmme",
	"coruwmme",
	"legmex",
	"leganavalmex",
	"leganavalmex",
	"leganavalmex",
	"leganavalmex",
}

local landGeosList = {
	"armgeo",
	"armgmm",
	"armageo",
	"armageo",
	"armageo",
	"armageo",
	"corgeo",
	"corageo",
	"corageo",
	"corageo",
	"corageo",
	"corbhmth",
	"corbhmth",
	"leggeo",
	"legageo",
	"legageo",
	"legageo",
	"legageo",
	"legrampart",
}

local seaGeosList = {
	"armuwgeo",
	"armuwageo",
	"coruwgeo",
	"coruwageo",
	"leguwgeo",
	"leganavaladvgeo",
}

local landDefences = {}
local seaDefences = {}
for i = 1, #scavConfig.unprocessedScavTurrets do
	if i ~= 7 then -- we don't want the endgame stuff in these ruins
		for unitName, defs in pairsByKeys(scavConfig.unprocessedScavTurrets[i]) do
			if string.sub(unitName, -5, -1) == "_scav" and UnitDefNames[string.sub(unitName, 1, -6)] then
				unitName = string.sub(unitName, 1, -6)
			end -- convert scav unit into non-scav
			if not UnitDefNames[unitName] then
				Spring.Echo("We got a fucked unit name here: " .. unitName)
			end
			if defs.type ~= "nuke" and UnitDefNames[unitName] and not UnitDefNames[unitName].isFactory then -- we don't want nukes and factories in ruins
				if defs.surface == "land" then
					for _ = 1, defs.maxExisting * ((7 - i) ^ 2) do
						landDefences[#landDefences + 1] = unitName
					end
				elseif defs.surface == "sea" then
					for _ = 1, defs.maxExisting * ((7 - i) ^ 2) do
						seaDefences[#seaDefences + 1] = unitName
					end
				elseif defs.surface == "mixed" then
					for _ = 1, defs.maxExisting * ((7 - i) ^ 2) do
						landDefences[#landDefences + 1] = unitName
						seaDefences[#seaDefences + 1] = unitName
					end
				end
			end
		end
	end
end

local function randomlyRotateBlueprint()
	local randomRotation = math.random(0, 3)
	if randomRotation == 0 then -- normal
		local swapXandY = false
		local flipX = 1
		local flipZ = 1
		local rotation = randomRotation
		return swapXandY, flipX, flipZ, rotation
	end
	if randomRotation == 1 then -- 90 degrees anti-clockwise
		local swapXandY = true
		local flipX = 1
		local flipZ = -1
		local rotation = randomRotation
		return swapXandY, flipX, flipZ, rotation
	end
	if randomRotation == 2 then -- 180 degrees anti-clockwise
		local swapXandY = false
		local flipX = -1
		local flipZ = -1
		local rotation = randomRotation
		return swapXandY, flipX, flipZ, rotation
	end
	if randomRotation == 3 then -- 270 degrees anti-clockwise
		local swapXandY = true
		local flipX = -1
		local flipZ = 1
		local rotation = randomRotation
		return swapXandY, flipX, flipZ, rotation
	end
end

local function randomlyMirrorBlueprint(mirrored, direction, unitFacing)
	if mirrored == true then
		if direction == "h" then
			local mirrorX = -1
			local mirrorZ = 1
			if unitFacing == 1 or unitFacing == 3 then
				local mirrorRotation = 2
				return mirrorX, mirrorZ, mirrorRotation
			else
				local mirrorRotation = 0
				return mirrorX, mirrorZ, mirrorRotation
			end
		elseif direction == "v" then
			local mirrorX = 1
			local mirrorZ = -1
			if unitFacing == 0 or unitFacing == 2 then
				local mirrorRotation = 2
				return mirrorX, mirrorZ, mirrorRotation
			else
				local mirrorRotation = 0
				return mirrorX, mirrorZ, mirrorRotation
			end
		end
	else
		local mirrorX = 1
		local mirrorZ = 1
		local mirrorRotation = 0
		return mirrorX, mirrorZ, mirrorRotation
	end
end

-- Maps with a LuaGaia feature placer create their geovents after LuaRules has loaded, so the
-- resource spot finder's geo list is empty for them. Collect the geovents ourselves in GamePreload.
---@type { x: number, y: number, z: number }[]
local geoSpots = {}
local function findGeoSpots()
	local geoFeatureDefs = {}
	for defID, def in pairs(FeatureDefs) do
		if def.geoThermal then
			geoFeatureDefs[defID] = true
		end
	end
	local spots = {}
	local seen = {}
	local features = Spring.GetAllFeatures()
	for i = 1, #features do
		if geoFeatureDefs[Spring.GetFeatureDefID(features[i])] then
			local x, y, z = Spring.GetFeaturePosition(features[i])
			if x and y and z then
				-- some maps place each vent twice (SMF and LuaGaia featureplacer, e.g. Delta Siege Dry)
				local key = math.floor(x / 16) * 65536 + math.floor(z / 16)
				if not seen[key] then
					seen[key] = true
					spots[#spots + 1] = { x = x, y = y, z = z }
				end
			end
		end
	end
	return spots
end

---@type { x: number, z: number }[]
local metalSpots = {}

local function isNearSpot(spots, x, z, distance)
	local distanceSquared = distance * distance
	for i = 1, #spots do
		if math.distance2dSquared(spots[i].x, spots[i].z, x, z) < distanceSquared then
			return true
		end
	end
	return false
end

-- spotDistance: how far metal and geo spots must be, nil for a ruin that stands on one
local function isClearArea(x, y, z, radius, spotDistance)
	local isBuildable = positionCheckLibrary.MapEdgeCheck(x, y, z, radius)
		and positionCheckLibrary.FlatAreaCheck(x, y, z, radius)
		and positionCheckLibrary.SurfaceCheck(x, y, z, radius, y <= 0)
		and positionCheckLibrary.OccupancyCheck(x, y, z, radius)
	-- last, because it scans every spot of the map
	if isBuildable and spotDistance then
		return not (isNearSpot(metalSpots, x, z, spotDistance) or isNearSpot(geoSpots, x, z, spotDistance))
	end
	return isBuildable
end

local function canPlace(x, y, z, radius, spotDistance)
	return y > lavaLevel and isClearArea(x, y, z, radius, spotDistance)
end

-- CreateUnit does not snap; Pos2BuildPos uses even vs odd grid from footprint parity.
local function createSnappedUnit(defID, x, y, z, facing, teamID)
	if UnitDefs[defID].customParams.modoption_blocked or GG.UnitTypeLimits.IsAtLimit(teamID, defID) then
		return nil
	end
	x, y, z = Spring.Pos2BuildPos(defID, x, y, z, facing)
	local unitID = Spring.CreateUnit(defID, x, y, z, facing, teamID)
	if unitID and UnitDefs[defID].canStockpile then
		-- takes 100 off the queue the stockpile gadget filled at creation
		Spring.GiveOrderToUnit(unitID, CMD.STOCKPILE, {}, { "ctrl", "shift", "right" })
	end
	return unitID
end

local function spawnRuin(ruin, posx, posy, posz, blueprintTierLevel)
	local swapXandY, flipX, flipZ, rotation = randomlyRotateBlueprint()
	local mirrored, mirroredDirection, xOffset, zOffset
	if math.random(0, 1) == 0 then
		if math.random(0, 1) == 0 then
			mirrored = true
			mirroredDirection = "h"
		else
			mirrored = true
			mirroredDirection = "v"
		end
	else
		mirrored = false
		mirroredDirection = "null"
	end
	for _, building in ipairs(ruin.buildings) do
		if building.unitDefID then
			if swapXandY == false then
				xOffset = building.xOffset
				zOffset = building.zOffset
			else
				xOffset = building.zOffset
				zOffset = building.xOffset
			end
			local mirrorX, mirrorZ, mirrorRotation =
				randomlyMirrorBlueprint(mirrored, mirroredDirection, (building.direction + rotation) % 4)

			local name = UnitDefs[building.unitDefID].name
			local nonscavname = string.gsub(name, "_scav", "")
			local bx = posx + (xOffset * flipX * mirrorX)
			local bz = posz + (zOffset * flipZ * mirrorZ)
			local posy = Spring.GetGroundHeight(bx, bz)
			local r = math.random(1, 100)
			if r < 40 and posy > lavaLevel and UnitDefNames[nonscavname] then
				local facing = (building.direction + rotation + mirrorRotation) % 4
				local unit = createSnappedUnit(UnitDefNames[nonscavname].id, bx, posy, bz, facing, GaiaTeamID)
				if unit then
					local radarRange = UnitDefs[building.unitDefID].radarDistance
					local canMove = UnitDefs[building.unitDefID].canMove
					local speed = UnitDefs[building.unitDefID].speed

					Spring.SetUnitNeutral(unit, true)
					Spring.GiveOrderToUnit(unit, CMD.FIRE_STATE, { 1 }, 0)
					Spring.GiveOrderToUnit(unit, CMD.MOVE_STATE, { 0 }, 0)
					--Spring.SetUnitAlwaysVisible(unit, true)

					if building.patrol and canMove and speed > 0 then
						for i = 1, 6 do
							Spring.GiveOrderToUnit(
								unit,
								CMD.PATROL,
								{ posx + (math.random(-200, 200)), posy + 100, posz + (math.random(-200, 200)) },
								{ "shift", "alt", "ctrl" }
							)
						end
					end

					if radarRange and radarRange > 1000 then
						Spring.GiveOrderToUnit(unit, CMD.ONOFF, { 0 }, 0)
					end
				end
				-- elseif r < 90 and FeatureDefNames[name .. "_dead"] then
				-- 	local wreck = Spring.CreateFeature(name .. "_dead", posx + (xOffset*flipX*mirrorX), posy, posz + (zOffset*flipZ*mirrorZ), (building.direction+rotation+mirrorRotation)%4, GaiaTeamID)
				-- 	Spring.SetFeatureAlwaysVisible(wreck, false)
				-- 	Spring.SetFeatureResurrect(wreck, name)
			end
		end
	end
	mirrored = nil
	mirroredDirection = nil
end

local SpawnedMexes = {}
local function SpawnMexes()
	for i = 1, #metalSpots do
		if math_random() <= ruinMexGeoChance then
			local spot = metalSpots[i]
			local posx = math.ceil(spot.x / 16) * 16
			local posz = math.ceil(spot.z / 16) * 16
			local posy = Spring.GetGroundHeight(posx, posz)
			local mexesList
			if posy > 0 then
				mexesList = landMexesList
			else
				mexesList = seaMexesList
			end

			if canPlace(posx, posy, posz, 32) then
				local mex = mexesList[math.random(1, #mexesList)]
				local facing = math.random(0, 3)
				local unit = createSnappedUnit(UnitDefNames[mex].id, posx, posy, posz, facing, GaiaTeamID)
				if unit then
					Spring.SetUnitNeutral(unit, true)
					Spring.GiveOrderToUnit(unit, CMD.FIRE_STATE, { 1 }, 0)
					Spring.GiveOrderToUnit(unit, CMD.MOVE_STATE, { 0 }, 0)
					SpawnedMexes[i] = math.random(1, 2)
				end
			end
		end
	end
end

local SpawnedGeos = {}
local function SpawnGeos()
	for i, spot in ipairs(geoSpots) do
		if math_random() <= ruinMexGeoChance then
			local posx = math.ceil(spot.x / 16) * 16
			local posz = math.ceil(spot.z / 16) * 16
			local posy = Spring.GetGroundHeight(posx, posz)
			local geosList
			if posy > 0 then
				geosList = landGeosList
			else
				geosList = seaGeosList
			end

			local geo = geosList[math.random(1, #geosList)]
			local defID = UnitDefNames[geo].id
			local facing = math.random(0, 3)
			posx, posy, posz = Spring.Pos2BuildPos(defID, posx, posy, posz, facing)

			if canPlace(posx, posy, posz, 32) then
				local unit = createSnappedUnit(defID, posx, posy, posz, facing, GaiaTeamID)
				if unit then
					Spring.SetUnitNeutral(unit, true)
					Spring.GiveOrderToUnit(unit, CMD.FIRE_STATE, { 1 }, 0)
					Spring.GiveOrderToUnit(unit, CMD.MOVE_STATE, { 0 }, 0)
					SpawnedGeos[i] = math.random(2, 3)
				end
			end
		end
	end
end

local function SpawnMexGeoRandomStructures()
	if #metalSpots > 5 then
		for i = 1, #metalSpots do
			if SpawnedMexes[i] then
				local spot = metalSpots[i]
				for j = 1, SpawnedMexes[i] do
					local posx2 = math.ceil((spot.x + math.random(-512, 512)) / 16) * 16
					local posz2 = math.ceil((spot.z + math.random(-512, 512)) / 16) * 16
					local posy2 = Spring.GetGroundHeight(posx2, posz2)
					local defencesList
					if posy2 > 0 then
						defencesList = landDefences
					else
						defencesList = seaDefences
					end

					if canPlace(posx2, posy2, posz2, 128, 128) then
						local defence = defencesList[math.random(1, #defencesList)]
						local facing = math.random(0, 3)
						local unit =
							createSnappedUnit(UnitDefNames[defence].id, posx2, posy2, posz2, facing, GaiaTeamID)
						if unit then
							Spring.SetUnitNeutral(unit, true)
							Spring.GiveOrderToUnit(unit, CMD.FIRE_STATE, { 1 }, 0)
							Spring.GiveOrderToUnit(unit, CMD.MOVE_STATE, { 0 }, 0)
						end
					end
				end
			end
		end
	end

	if #geoSpots >= 1 then
		for i, spot in ipairs(geoSpots) do
			if SpawnedGeos[i] then
				for j = 1, SpawnedGeos[i] do
					local posx2 = math.ceil((spot.x + math.random(-1024, 1024)) / 16) * 16
					local posz2 = math.ceil((spot.z + math.random(-1024, 1024)) / 16) * 16
					local posy2 = Spring.GetGroundHeight(posx2, posz2)
					local defencesList
					if posy2 > 0 then
						defencesList = landDefences
					else
						defencesList = seaDefences
					end

					if canPlace(posx2, posy2, posz2, 128, 128) then
						local defence = defencesList[math.random(1, #defencesList)]
						local facing = math.random(0, 3)
						local unit =
							createSnappedUnit(UnitDefNames[defence].id, posx2, posy2, posz2, facing, GaiaTeamID)
						if unit then
							Spring.SetUnitNeutral(unit, true)
							Spring.GiveOrderToUnit(unit, CMD.FIRE_STATE, { 1 }, 0)
							Spring.GiveOrderToUnit(unit, CMD.MOVE_STATE, { 0 }, 0)
						end
					end
				end
			end
		end
	end
end

local function SpawnRandomStructures()
	for i = 1, math.ceil(spawnAmountBudget / 10) do
		for j = 1, math.ceil(10 * ruinDensityMultiplier) do
			local posx = math.ceil(math.random(196, Game.mapSizeX - 196) / 16) * 16
			local posz = math.ceil(math.random(196, Game.mapSizeZ - 196) / 16) * 16
			local posy = Spring.GetGroundHeight(posx, posz)
			local defencesList
			if posy > 0 then
				defencesList = landDefences
			else
				defencesList = seaDefences
			end

			if canPlace(posx, posy, posz, 128, 128) then
				local defence = defencesList[math.random(1, #defencesList)]
				local facing = math.random(0, 3)
				local unit = createSnappedUnit(UnitDefNames[defence].id, posx, posy, posz, facing, GaiaTeamID)
				if unit then
					Spring.SetUnitNeutral(unit, true)
					Spring.GiveOrderToUnit(unit, CMD.FIRE_STATE, { 1 }, 0)
					Spring.GiveOrderToUnit(unit, CMD.MOVE_STATE, { 0 }, 0)
				end
				break
			end
		end
	end
end

local function SpawnBlueprintRuin()
	for i = 1, 100 do
		local posx = math.random(0, Game.mapSizeX)
		local posz = math.random(0, Game.mapSizeZ)
		local posy = Spring.GetGroundHeight(posx, posz)
		local isSea = posy <= 0

		if not isSea or math.random(1, 2) == 1 then -- sea ruins are half as likely
			local r = math.random(0, 100) -- replace 100 with 200 when we get civilians
			local blueprintTierLevel = 0
			-- if r > 100 and Spring.GetModOptions().ruins_civilian_disable == false then
			-- 	blueprintTierLevel = -1
			if r > 98 and Spring.GetModOptions().ruins_only_t1 == false then -- elseif
				blueprintTierLevel = 4
			elseif r > 95 and Spring.GetModOptions().ruins_only_t1 == false then
				blueprintTierLevel = 3
			elseif r > 85 and Spring.GetModOptions().ruins_only_t1 == false then
				blueprintTierLevel = 2
			elseif r > 65 then
				blueprintTierLevel = 1
			end

			local ruin = isSea and blueprintController.GetRandomSeaBlueprint(blueprintTierLevel)
				or blueprintController.GetRandomLandBlueprint(blueprintTierLevel)
			-- no lava test here: spawnRuin leaves out the buildings in lava, and moving the ruin would crowd the dry land
			if isClearArea(posx, posy, posz, ruin.radius, ruin.radius * 0.5) then
				spawnRuin(ruin, posx, posy, posz, blueprintTierLevel)
				break
			end
		end
	end
end

function gadget:GamePreload()
	if Spring.GetGameRulesParam("loadedGame") == 1 or Spring.GetGameFrame() >= 1 then
		return -- savegames and mid-game reloads already have their ruins
	end

	-- spawn order affects placement success rates near resource spots
	geoSpots = findGeoSpots()
	metalSpots = GG.resource_spot_finder and GG.resource_spot_finder.metalSpotsList or {}
	if #geoSpots >= 1 then
		SpawnGeos()
	end

	local firstHalfTicks = math.floor(blueprintTicksTotal * 0.5)
	for _ = 1, firstHalfTicks do
		SpawnBlueprintRuin()
	end

	if #metalSpots > 5 then
		SpawnMexes()
	end

	for _ = 1, blueprintTicksTotal - firstHalfTicks do
		SpawnBlueprintRuin()
	end

	SpawnMexGeoRandomStructures()
	SpawnRandomStructures()
end

function gadget:GameFramePost(n)
	if n == 0 then
		-- commanders were placed in GameStart: clear each one's build range, the ring shown during start placement
		for _, teamID in ipairs(Spring.GetTeamList()) do
			if teamID ~= GaiaTeamID then
				local teamUnits = Spring.GetTeamUnits(teamID)
				for i = 1, #teamUnits do
					local commanderID = teamUnits[i]
					local commanderDef = UnitDefs[Spring.GetUnitDefID(commanderID)]
					if commanderDef.customParams.iscommander then
						local clearRadius = commanderDef.buildDistance
						local x, _, z = Spring.GetUnitPosition(commanderID)
						local nearbyRuins =
							Spring.GetUnitsInCylinder(x, z, clearRadius + maxUnitHalfFootprint, GaiaTeamID)
						for j = 1, #nearbyRuins do
							local unitID = nearbyRuins[j]
							local ux, _, uz = Spring.GetUnitPosition(unitID)
							if math.distance2d(ux, uz, x, z) < clearRadius + unitHalfFootprint[Spring.GetUnitDefID(unitID)] then
								Spring.DestroyUnit(unitID, false, true)
							end
						end
					end
				end
			end
		end
	end

	gadgetHandler:RemoveGadget(self)
end
