local upget = gadget or widget ---@type Addon
local globalScope = gadget and GG or WG

-- gadget side must be layered after gadgets/map_metal_spot_placer.lua
-- so that it works with maps with side-configured metal spots
local layer = gadget and -9 or -999999

function upget:GetInfo()
	return {
		name = "API Resource Spot Finder (mex/geo)",
		desc = "Finds metal and geothermal spots for other upgets",
		author = "Niobium, Tarte (added geothermal)",
		version = "2.0",
		date = "November 2010: last update: April 13, 2022",
		license = "GNU GPL, v2 or later",
		layer = layer,
		enabled = true,
		hidden = true, -- other upgets need this one, so it is not the player's to toggle
	}
end

if gadget then
	if not gadgetHandler:IsSyncedCode() then
		return
	end
end

local metalMapSquareSize = Game.metalMapSquareSize -- Resolution of metal map
local squareSize = Game.squareSize -- Resolution of build positions
local precision = Game.footprintScale * Game.squareSize -- (footprint 1 = 16 map distance)

-- Some of these maps have more than 2 metal spots, disable mex denier
local metalMaps = {
	Oort_Cloud_V2 = true,
	["Asteroid_Mines_V2.1"] = true,
	Cloud9_V2 = true,
	Iron_Isle_V1 = true,
	Nine_Metal_Islands_V1 = true,
	["SpeedMetal BAR V2"] = true,
}
local isMetalMap = false

------------------------------------------------------------
-- Speedups
------------------------------------------------------------
local min, max = math.min, math.max
local floor, ceil = math.floor, math.ceil
local sqrt = math.sqrt
local huge = math.huge

local spGetMetalAmount = Spring.GetMetalAmount
local spGetGroundHeight = Spring.GetGroundHeight
local spTestBuildOrder = Spring.TestBuildOrder
local spSetGameRulesParam = Spring.SetGameRulesParam

local extractorRadius = Game.extractorRadius
local extractorRadiusSqr = extractorRadius * extractorRadius

local buildmapSizeX = Game.mapSizeX - squareSize
local buildmapSizeZ = Game.mapSizeZ - squareSize
local buildmapStartX = squareSize
local buildmapStartZ = squareSize

local metalmapSizeX = Game.mapSizeX - 1.5 * metalMapSquareSize
local metalmapSizeZ = Game.mapSizeZ - 1.5 * metalMapSquareSize
local metalmapStartX = 1.5 * metalMapSquareSize
local metalmapStartZ = 1.5 * metalMapSquareSize

local unitXsize, unitZsize = {}, {}
for udefID, def in ipairs(UnitDefs) do
	unitXsize[udefID], unitZsize[udefID] = def.xsize, def.zsize
end

local metalSpots
local geoSpots
-- every spot on the map; metalSpots and geoSpots hold the ones the spot filter lets through
local allMetalSpots, allGeoSpots
local spotFilter ---@type (fun(spot: table): boolean)? true leaves the spot out

local function copySpots(spots)
	if type(spots) ~= "table" then
		return spots
	end
	local copy = {}
	for i = 1, #spots do
		copy[i] = spots[i]
	end
	return copy
end

-- in place: everything that cached the list follows
local function refillSpots(list, all, filter)
	if type(list) ~= "table" or type(all) ~= "table" then
		return
	end
	local count = 0
	for i = 1, #all do
		local spot = all[i]
		if not (filter and filter(spot)) then
			count = count + 1
			list[count] = spot
		end
	end
	for i = #list, count + 1, -1 do
		list[i] = nil
	end
end

------------------------------------------------------------
-- Find geothermal spots
------------------------------------------------------------

local function GetFootprintPos(value) -- not entirely accurate, unsure why
	return (math.round(value / precision) * precision)
end

local function getClosestGeo(x, z)
	return math.getClosestPosition(x, z, geoSpots)
end

local function GetSpotsGeo()
	local geoFeatureDefs = {}
	for defID, def in pairs(FeatureDefs) do
		if def.geoThermal then
			geoFeatureDefs[defID] = true
		end
	end
	local spots = {}
	local seen = {}
	local features = Spring.GetAllFeatures()
	local spotCount = 0
	for i = 1, #features do
		-- a feature the map randomizer retired is only waiting for its removal on the first game frame
		if geoFeatureDefs[Spring.GetFeatureDefID(features[i])] and not Spring.GetFeatureRulesParam(features[i], "maprand_retired") then
			local x, y, z = Spring.GetFeaturePosition(features[i])
			-- some maps place each vent twice (SMF and LuaGaia featureplacer, e.g. Delta Siege Dry)
			local key = GetFootprintPos(x) * 65536 + GetFootprintPos(z)
			if not seen[key] then
				seen[key] = true
				spotCount = spotCount + 1
				spots[spotCount] = {
					isGeo = true,
					ventX = x,
					ventZ = z,
					x = GetFootprintPos(x),
					y = y,
					z = GetFootprintPos(z),
					minX = GetFootprintPos(x) - (precision / 2),
					maxX = GetFootprintPos(x) + (precision / 2),
					minZ = GetFootprintPos(z) - (precision / 2),
					maxZ = GetFootprintPos(z) + (precision / 2),
				}
			end
		end
	end
	return spots
end

------------------------------------------------------------
-- Shared functions
------------------------------------------------------------

local function GetValidStrips(spot)
	local sMinZ, sMaxZ = spot.minZ, spot.maxZ
	local sLeft, sRight = spot.left, spot.right
	local validLeft = {}
	local validRight = {}
	local maxZOffset = squareSize * ceil(extractorRadius / squareSize - 1)
	for mz = max(sMaxZ - maxZOffset, buildmapStartZ), min(sMinZ + maxZOffset, buildmapSizeZ), squareSize do
		local vLeft, vRight = buildmapStartX, buildmapSizeX
		if spot.left and spot.right then
			for sz = sMinZ, sMaxZ, metalMapSquareSize do
				local dz = sz - mz
				local maxXOffset = squareSize * ceil(sqrt(extractorRadiusSqr - dz * dz) / squareSize - 1) -- Test for metal being included is dist < extractorRadius
				local left, right = sRight[sz] - maxXOffset, sLeft[sz] + maxXOffset
				if left > vLeft then
					vLeft = left
				end
				if right < vRight then
					vRight = right
				end
			end
		end
		validLeft[mz] = vLeft
		validRight[mz] = vRight
	end
	spot.validLeft = validLeft
	spot.validRight = validRight
end

local function appendBuildRow(positions, uDefID, facing, testBuild, z, left, right, xoff)
	local firstX = ceil((left - xoff) / metalMapSquareSize) * metalMapSquareSize + xoff
	for x = firstX, right, metalMapSquareSize do
		local y = spGetGroundHeight(x, z)
		if not testBuild or spTestBuildOrder(uDefID, x, y, z, facing) ~= 0 then
			positions[#positions + 1] = { x = x, y = y, z = z }
		end
	end
end

local function GetBuildingPositions(spot, uDefID, facing, testBuild)
	local positions = {}
	local xsize, zsize = unitXsize[uDefID], unitZsize[uDefID]
	if not xsize or not zsize then
		return positions
	end
	if facing == 1 or facing == 3 then
		xsize, zsize = zsize, xsize
	end
	local halfX, halfZ = xsize * squareSize / 2, zsize * squareSize / 2
	local xoff, zoff = halfX % metalMapSquareSize, halfZ % metalMapSquareSize
	if spot.isGeo then
		-- Recoil requires a vent strictly inside the footprint, half a map square in from each edge.
		halfX, halfZ = halfX - squareSize / 2, halfZ - squareSize / 2
		local left = max(buildmapStartX, floor(spot.ventX - halfX) + 1)
		local right = min(buildmapSizeX, ceil(spot.ventX + halfX) - 1)
		local top = max(buildmapStartZ, floor(spot.ventZ - halfZ) + 1)
		local bottom = min(buildmapSizeZ, ceil(spot.ventZ + halfZ) - 1)
		local firstZ = ceil((top - zoff) / metalMapSquareSize) * metalMapSquareSize + zoff
		for z = firstZ, bottom, metalMapSquareSize do
			appendBuildRow(positions, uDefID, facing, testBuild, z, left, right, xoff)
		end
	else
		if not spot.validLeft then
			GetValidStrips(spot)
		end
		for z, left in pairs(spot.validLeft) do
			if z % metalMapSquareSize == zoff then
				appendBuildRow(positions, uDefID, facing, testBuild, z, left, spot.validRight[z], xoff)
			end
		end
	end
	return positions
end

local function IsBuildingPositionValid(spot, x, z)
	-- add an extra mapSquareSize to account for snapping behaviours from api users
	local expandedRadius = extractorRadius + metalMapSquareSize
	if z <= spot.maxZ - expandedRadius or z >= spot.minZ + expandedRadius then -- Test for metal being included is dist < extractorRadius
		return false
	end

	local expandedRadiusSqr = expandedRadius * expandedRadius
	local sLeft, sRight = spot.left, spot.right
	for sz = spot.minZ, spot.maxZ, metalMapSquareSize do
		local dz = sz - z
		local maxXOffset = sqrt(expandedRadiusSqr - dz * dz) -- Test for metal being included is dist < extractorRadius
		if x <= sRight[sz] - maxXOffset or x >= sLeft[sz] + maxXOffset then
			return false
		end
	end

	return true
end

------------------------------------------------------------
-- Find metal spots
------------------------------------------------------------

local function setMexGameRules(spots)
	-- Set gamerules values for mex spots, used by AI
	if spots and #spots > 0 then
		local mexCount = #spots
		spSetGameRulesParam("mex_count", mexCount)

		for i = 1, mexCount do
			local mex = spots[i]
			spSetGameRulesParam("mex_x" .. i, mex.x)
			spSetGameRulesParam("mex_y" .. i, mex.y)
			spSetGameRulesParam("mex_z" .. i, mex.z)
			spSetGameRulesParam("mex_metal" .. i, mex.worth)
		end
	else
		Spring.SetGameRulesParam("mex_count", -1)
	end
end

---Returns the nearest mex spot to the given coordinates. Does not consider if the spot is taken
---@param x number
---@param z number
---@return table? spot nil on a metal map or when no spot is offered
local function getClosestMex(x, z)
	return math.getClosestPosition(x, z, metalSpots)
end

local function GetSpotsMetal()
	-- Main group collection
	local uniqueGroups = {}

	-- Strip info
	local nStrips = 0
	local stripLeft = {}
	local stripRight = {}
	local stripGroup = {}
	local maxStripLength = extractorRadius * 6

	-- Indexes
	local aboveIdx
	local workingIdx

	-- Strip processing function (To avoid some code duplication)
	local function DoStrip(x1, x2, z, worth)
		local assignedTo

		for i = aboveIdx, workingIdx - 1 do
			if stripLeft[i] > x2 + metalMapSquareSize then
				break
			elseif stripRight[i] + metalMapSquareSize >= x1 then
				local matchGroup = stripGroup[i]
				if assignedTo then
					if matchGroup ~= assignedTo then
						for iz = matchGroup.minZ, matchGroup.maxZ, metalMapSquareSize do
							assignedTo.left[iz] = min(assignedTo.left[iz] or huge, matchGroup.left[iz])
							assignedTo.right[iz] = max(assignedTo.right[iz] or -huge, matchGroup.right[iz])
						end
						for j = aboveIdx, nStrips do
							if stripGroup[j] == matchGroup then
								stripGroup[j] = assignedTo
							end
						end
						if matchGroup.minZ < assignedTo.minZ then
							assignedTo.minZ = matchGroup.minZ
						end
						assignedTo.maxZ = z
						assignedTo.worth = assignedTo.worth + matchGroup.worth
						table.removeFirst(uniqueGroups, matchGroup)
					end
				else
					assignedTo = matchGroup
					assignedTo.left[z] = assignedTo.left[z] or x1 -- Only accept the first
					assignedTo.right[z] = x2 -- Repeated overwrite gives us result we want
					assignedTo.maxZ = z -- Repeated overwrite gives us result we want
					assignedTo.worth = assignedTo.worth + worth
				end
			else
				aboveIdx = aboveIdx + 1
			end
		end

		nStrips = nStrips + 1
		stripLeft[nStrips] = x1
		stripRight[nStrips] = x2

		if assignedTo then
			stripGroup[nStrips] = assignedTo
		else
			local newGroup = {
				left = { [z] = x1 },
				right = { [z] = x2 },
				minZ = z,
				maxZ = z,
				worth = worth,
			}
			stripGroup[nStrips] = newGroup
			table.insert(uniqueGroups, newGroup)
		end
	end

	-- Strip finding
	-- The metal map is read by square index; GetGroundInfo would return the same amount among eight other values.
	workingIdx = huge
	for mz = metalmapStartX, metalmapSizeZ, metalMapSquareSize do
		aboveIdx = workingIdx
		workingIdx = nStrips + 1

		local stripStart = nil
		local stripWorth = 0
		local squareZ = floor(mz / metalMapSquareSize)
		local squareX = floor(metalmapStartZ / metalMapSquareSize)

		for mx = metalmapStartZ, metalmapSizeX, metalMapSquareSize do
			local groundMetal = spGetMetalAmount(squareX, squareZ)
			squareX = squareX + 1
			if groundMetal > 0 then
				stripStart = stripStart or mx
				stripWorth = stripWorth + groundMetal
			elseif stripStart then
				DoStrip(stripStart, mx - metalMapSquareSize, mz, stripWorth)
				stripStart = nil
				stripWorth = 0
			end
		end

		if stripStart then
			DoStrip(stripStart, metalmapSizeX, mz, stripWorth)
		end
	end

	-- Final processing
	local spots = {}
	for _, g in ipairs(uniqueGroups) do
		local gMinX, gMaxX = huge, -1
		local gLeft, gRight = g.left, g.right
		for iz = g.minZ, g.maxZ, metalMapSquareSize do
			if gLeft[iz] < gMinX then
				gMinX = gLeft[iz]
			end
			if gRight[iz] > gMaxX then
				gMaxX = gRight[iz]
			end
		end
		g.minX = gMinX
		g.maxX = gMaxX

		g.x = (gMinX + gMaxX) * 0.5
		g.z = (g.minZ + g.maxZ) * 0.5
		g.y = spGetGroundHeight(g.x, g.z)

		g.isMex = true

		spots[#spots + 1] = g

		if gMaxX - gMinX > maxStripLength or g.maxZ - g.minZ > maxStripLength then
			return false, true
		end
	end

	--for i = 1, #spots do
	--	Spring.MarkerAddPoint(spots[i].x,spots[i].y,spots[i].z,"")
	--end

	return spots, false
end

------------------------------------------------------------
-- Callins
------------------------------------------------------------

function upget:Initialize()
	if gadget then
		-- With armmex.extractsMetal=0.001 and armmoho.extractsMetal=0.004
		-- base_extraction=0.001 is meant to say that T1 mex is baseline x1, and T2 is baseline x4
		-- as opposed to T1 being x0.5 and T2 being x2.
		-- Unused now.
		Spring.SetGameRulesParam("base_extraction", 1.0)
	end

	if metalMaps[Game.mapName] then
		metalSpots, isMetalMap = false, true
	else
		metalSpots, isMetalMap = GetSpotsMetal()
	end

	geoSpots = GetSpotsGeo()
	allMetalSpots, allGeoSpots = copySpots(metalSpots), copySpots(geoSpots)
	globalScope.resource_spot_finder = {}
	globalScope.resource_spot_finder.metalSpotsList = metalSpots
	globalScope.resource_spot_finder.geoSpotsList = geoSpots
	-- The two lists above are what the interface offers: ApplyFilter(fn) leaves out the spots fn(spot) is
	-- true for (the shroud hides spots on never seen ground), nil brings all back. These hold every spot.
	globalScope.resource_spot_finder.allMetalSpots = allMetalSpots
	globalScope.resource_spot_finder.allGeoSpots = allGeoSpots
	globalScope.resource_spot_finder.ApplyFilter = function(filter)
		spotFilter = filter
		refillSpots(metalSpots, allMetalSpots, filter)
		refillSpots(geoSpots, allGeoSpots, filter)
	end
	globalScope.resource_spot_finder.isMetalMap = isMetalMap
	globalScope.resource_spot_finder.GetClosestMexSpot = getClosestMex
	globalScope.resource_spot_finder.GetClosestGeoSpot = getClosestGeo
	globalScope.resource_spot_finder.GetBuildingPositions = GetBuildingPositions
	globalScope.resource_spot_finder.IsMexPositionValid = IsBuildingPositionValid

	-- The map editor's metal brush changes the metal map mid-game: Refresh rebuilds the metal spots
	-- from it. The list is refilled IN PLACE, so everything that cached metalSpotsList (extractor
	-- snapping, area mex) sees the new spots without reloading. Only when the map turns into a metal
	-- map or back is the list replaced instead. Nothing in a normal game calls it.
	globalScope.resource_spot_finder.Refresh = function()
		if metalMaps[Game.mapName] then
			return metalSpots
		end
		local spots, metalMap = GetSpotsMetal()
		if type(metalSpots) == "table" and type(spots) == "table" then
			refillSpots(allMetalSpots, spots)
			refillSpots(metalSpots, allMetalSpots, spotFilter)
		else
			metalSpots = spots
			allMetalSpots = copySpots(spots)
			refillSpots(metalSpots, allMetalSpots, spotFilter)
			globalScope.resource_spot_finder.metalSpotsList = metalSpots
			globalScope.resource_spot_finder.allMetalSpots = allMetalSpots
		end
		isMetalMap = metalMap
		globalScope.resource_spot_finder.isMetalMap = isMetalMap
		if gadget then
			setMexGameRules(metalSpots)
		end
		return metalSpots
	end

	if gadget then
		setMexGameRules(metalSpots)
	end
end

if gadget then
	-- LuaGaia and the feature placer create some maps' vents after Initialize
	function upget:GameFrame()
		refillSpots(allGeoSpots, GetSpotsGeo())
		refillSpots(geoSpots, allGeoSpots, spotFilter)
		gadgetHandler:RemoveCallIn("GameFrame")
	end
end
