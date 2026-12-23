-----------------------------------------------------------------------------------------------------------------------------------------------------------------------------
-------Locals ---------------------------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------------------------------------

local spGetGroundHeight = Spring.GetGroundHeight
local spGetGameRulesParam = Spring.GetGameRulesParam
local spGetUnitsInRectangle = Spring.GetUnitsInRectangle
local spIsPosInLos = Spring.IsPosInLos
local spIsPosInRadar = Spring.IsPosInRadar
local spIsPosInAirLos = Spring.IsPosInAirLos

local mathMin = math.min
local mathMax = math.max
local distance2dSquared = math.distance2dSquared

-- Fog of War check needed for some functions
local noFogOfWar = false
if Spring.GetModOptions().disable_fogofwar then
	noFogOfWar = true
end

-- GaiaTeamID and GaiaAllyTeamID
local GaiaTeamID = Spring.GetGaiaTeamID()
local GaiaAllyTeamID = select(6, Spring.GetTeamInfo(GaiaTeamID))

-- Map size
local mapSizeX = Game.mapSizeX
local mapSizeZ = Game.mapSizeZ

-- Team Startboxes
local AllyTeamStartboxes = {}
local allyTeams = Spring.GetAllyTeamList()
local startPositionsInitialized = false

local function initializeStartPositionTable()
	startPositionsInitialized = true
	for _, testAllyTeamID in ipairs(allyTeams) do
		local allyTeamHasStartbox = true
		local xMin, zMin, xMax, zMax = Spring.GetAllyTeamStartBox(testAllyTeamID)
		if xMin == 0 and zMin == 0 and xMax == mapSizeX and zMax == mapSizeZ then
			allyTeamHasStartbox = false
		end
		AllyTeamStartboxes[testAllyTeamID + 1] =
			{ -- Lua Tables start at 1, AllyTeamID's start at 0, so we have to add 1 every time
				allyTeamHasStartbox = allyTeamHasStartbox,
				xMin = xMin,
				zMin = zMin,
				xMax = xMax,
				zMax = zMax,
			}
	end
end

-- game_ffa_start_setup can shuffle startboxes after this code runs
if not BAR.Utilities.Gametype.IsFFA() then
	initializeStartPositionTable()
end

-----------------------------------------------------------------------------------------------------------------------------------------------------------------------------
------- Position Check functions --------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------------------------------------

local function isHeightBetween(x, z, minY, maxY)
	local y = spGetGroundHeight(x, z)
	return y >= minY and y <= maxY
end

local function FlatAreaCheck(posx, posy, posz, posradius, heightTollerance, checkWater) -- Returns true if position is flat enough.
	posradius = posradius or 1000
	heightTollerance = heightTollerance or 30

	if posy <= 0 then
		local deathwater = Game.waterDamage
		if deathwater > 0 then
			return false
		end
		if deathwater == 0 and not checkWater then
			return true
		end
	end
	local lavaLevel = spGetGameRulesParam("lavaLevel")
	if lavaLevel and posy <= lavaLevel then
		return false
	end

	local xPlus = posx + posradius
	local xMinus = posx - posradius
	local zPlus = posz + posradius
	local zMinus = posz - posradius
	local minY = posy - heightTollerance
	local maxY = posy + heightTollerance

	return isHeightBetween(xPlus, zPlus, minY, maxY)
		and isHeightBetween(xPlus, zMinus, minY, maxY)
		and isHeightBetween(xMinus, zPlus, minY, maxY)
		and isHeightBetween(xMinus, zMinus, minY, maxY)
		and isHeightBetween(xPlus, posz, minY, maxY)
		and isHeightBetween(posx, zPlus, minY, maxY)
		and isHeightBetween(xMinus, posz, minY, maxY)
		and isHeightBetween(posx, zMinus, minY, maxY)
end

local function LandOrSeaCheck(posx, posy, posz, posradius) -- returns string, "land", "sea", "mixed", "death"
	posradius = posradius or 1000
	local xPlus = posx + posradius
	local xMinus = posx - posradius
	local zPlus = posz + posradius
	local zMinus = posz - posradius

	local testpos1 = spGetGroundHeight(xPlus, zPlus)
	local testpos2 = spGetGroundHeight(xPlus, zMinus)
	local testpos3 = spGetGroundHeight(xMinus, zPlus)
	local testpos4 = spGetGroundHeight(xMinus, zMinus)
	local testpos5 = spGetGroundHeight(xPlus, posz)
	local testpos6 = spGetGroundHeight(posx, zPlus)
	local testpos7 = spGetGroundHeight(xMinus, posz)
	local testpos8 = spGetGroundHeight(posx, zMinus)

	local minimumheight = mathMin(testpos1, testpos2, testpos3, testpos4, testpos5, testpos6, testpos7, testpos8)
	if minimumheight <= 0 and Game.waterDamage > 0 then
		return "death"
	end
	local lavaLevel = spGetGameRulesParam("lavaLevel")
	if lavaLevel and minimumheight <= lavaLevel then
		return "death"
	end
	if minimumheight > 0 then
		return "land"
	end

	local maximumheight = mathMax(testpos1, testpos2, testpos3, testpos4, testpos5, testpos6, testpos7, testpos8)
	return maximumheight > 0 and "mixed" or "sea"
end

local function OccupancyCheck(posx, posy, posz, posradius) -- Returns true if there are no units in the spawn area
	posradius = posradius or 1000
	return #spGetUnitsInRectangle(posx - posradius, posz - posradius, posx + posradius, posz + posradius) == 0
end

local function isAnySpotWithin(spots, posx, posz, posradiusSquared)
	for i = 1, #spots do
		local spot = spots[i]
		if distance2dSquared(spot.x, spot.z, posx, posz) < posradiusSquared then
			return true
		end
	end
	return false
end

local function ResourceCheck(posx, posz, posradius) -- Returns true if there are no resources in the spawn area
	local posradiusSquared = posradius * posradius
	local metalSpots = GG.resource_spot_finder.metalSpotsList -- false on metal maps
	if metalSpots and isAnySpotWithin(metalSpots, posx, posz, posradiusSquared) then
		return false
	end
	local geoSpots = GG.resource_spot_finder.geoSpotsList
	return not (geoSpots and isAnySpotWithin(geoSpots, posx, posz, posradiusSquared))
end

local function isAreaSensed(isPosSensed, posx, posy, posz, posradius, allyTeamID)
	return isPosSensed(posx, posy, posz, allyTeamID)
		or isPosSensed(posx + posradius, posy, posz + posradius, allyTeamID)
		or isPosSensed(posx + posradius, posy, posz - posradius, allyTeamID)
		or isPosSensed(posx - posradius, posy, posz + posradius, allyTeamID)
		or isPosSensed(posx - posradius, posy, posz - posradius, allyTeamID)
end

local function VisibilityCheck(posx, posy, posz, posradius, allyTeamID, checkLoS, checkAirLos, checkRadar) -- Return True when position is not in sensor ranges of specified allyTeam.
	posradius = posradius or 1000
	if noFogOfWar then
		return OccupancyCheck(posx, posy, posz, posradius * 4)
	end
	if checkLoS and isAreaSensed(spIsPosInLos, posx, posy, posz, posradius, allyTeamID) then
		return false
	end
	if checkRadar and isAreaSensed(spIsPosInRadar, posx, posy, posz, posradius, allyTeamID) then
		return false
	end
	if checkAirLos and isAreaSensed(spIsPosInAirLos, posx, posy, posz, posradius, allyTeamID) then
		return false
	end
	return true
end

local function VisibilityCheckEnemy(posx, posy, posz, posradius, allyTeamID, checkLoS, checkAirLos, checkRadar) -- Return True when position is not in sensor ranges of all enemies of specified allyTeam.
	for i = 1, #allyTeams do
		local testAllyTeamID = allyTeams[i]
		if testAllyTeamID ~= allyTeamID and testAllyTeamID ~= GaiaAllyTeamID then
			if not VisibilityCheck(posx, posy, posz, posradius, testAllyTeamID, checkLoS, checkAirLos, checkRadar) then
				return false
			end
			if noFogOfWar then
				return true -- the answer is the same for every ally team
			end
		end
	end
	return true
end

local function StartboxCheck(posx, posy, posz, allyTeamID, returnTrueWhenNoStartbox) -- Return True when position is within startbox.
	if not startPositionsInitialized then
		initializeStartPositionTable()
	end
	if not returnTrueWhenNoStartbox then
		returnTrueWhenNoStartbox = false
	end

	if allyTeamID == GaiaAllyTeamID then
		return not returnTrueWhenNoStartbox
	end

	-- try polygon-aware check first (available when explicit polygon config is loaded)
	if GG.IsInsideStartbox then
		local polygonResult = GG.IsInsideStartbox(posx, posz, allyTeamID)
		if polygonResult ~= nil then
			if polygonResult then
				return not returnTrueWhenNoStartbox
			else
				return returnTrueWhenNoStartbox
			end
		end
	end

	-- fall back to engine AABB
	local startbox = AllyTeamStartboxes[allyTeamID + 1]

	if startbox.allyTeamHasStartbox == false then
		return not returnTrueWhenNoStartbox
	end

	if posx >= startbox.xMin and posz >= startbox.zMin and posx <= startbox.xMax and posz <= startbox.zMax then -- Lua Tables start at 1, AllyTeamID's start at 0, so we have to add 1 every time
		return not returnTrueWhenNoStartbox
	else
		return returnTrueWhenNoStartbox
	end
end

local function MapEdgeCheck(posx, posy, posz, posradius) -- if true then position is far enough from map border
	posradius = posradius or 1000
	return posx - posradius > 0 and posz - posradius > 0 and posx + posradius < mapSizeX and posz + posradius < mapSizeZ
end

local function SurfaceCheck(posx, posy, posz, posradius, sea) -- if true then position is safe for either Land or Sea units.
	posradius = posradius or 1000
	if posy <= 0 and Game.waterDamage > 0 then
		return false
	end
	local lavaLevel = spGetGameRulesParam("lavaLevel")
	if lavaLevel and posy <= lavaLevel then
		return false
	end

	local xPlus = posx + posradius
	local xMinus = posx - posradius
	local zPlus = posz + posradius
	local zMinus = posz - posradius

	if sea then
		return spGetGroundHeight(posx, posz) <= 0
			and spGetGroundHeight(xPlus, zPlus) <= 0
			and spGetGroundHeight(xPlus, zMinus) <= 0
			and spGetGroundHeight(xMinus, zPlus) <= 0
			and spGetGroundHeight(xMinus, zMinus) <= 0
			and spGetGroundHeight(xPlus, posz) <= 0
			and spGetGroundHeight(posx, zPlus) <= 0
			and spGetGroundHeight(xMinus, posz) <= 0
			and spGetGroundHeight(posx, zMinus) <= 0
	end
	return spGetGroundHeight(posx, posz) > 0
		and spGetGroundHeight(xPlus, zPlus) > 0
		and spGetGroundHeight(xPlus, zMinus) > 0
		and spGetGroundHeight(xMinus, zPlus) > 0
		and spGetGroundHeight(xMinus, zMinus) > 0
		and spGetGroundHeight(xPlus, posz) > 0
		and spGetGroundHeight(posx, zPlus) > 0
		and spGetGroundHeight(xMinus, posz) > 0
		and spGetGroundHeight(posx, zMinus) > 0
end

-----------------------------------------------------------------------------------------------------------------------------------------------------------------------------
------- Position search ----------------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------------------------------------

---@class PositionSearch
---@field tries integer tests done so far, starts at 0
---@field maxTries integer
---@field pick fun(try: integer): number?, number? x, z to test; nil ends the search
---@field isGood fun(x: number, y: number, z: number): boolean

---Runs up to maxTests tests of a search that can go on in later frames.
---With no position returned, the search has failed once tries >= maxTries.
---@param search PositionSearch
---@param maxTests integer
---@return number? x
---@return number? y
---@return number? z
local function continueSearch(search, maxTests)
	for _ = 1, mathMin(maxTests, search.maxTries - search.tries) do
		search.tries = search.tries + 1
		local x, z = search.pick(search.tries)
		if not x then
			search.tries = search.maxTries
			return
		end
		local y = spGetGroundHeight(x, z)
		if search.isGood(x, y, z) then
			return x, y, z
		end
	end
end

return {
	FlatAreaCheck = FlatAreaCheck,
	OccupancyCheck = OccupancyCheck,
	VisibilityCheck = VisibilityCheck,
	VisibilityCheckEnemy = VisibilityCheckEnemy,
	StartboxCheck = StartboxCheck,
	MapEdgeCheck = MapEdgeCheck,
	SurfaceCheck = SurfaceCheck,
	LandOrSeaCheck = LandOrSeaCheck,
	ResourceCheck = ResourceCheck,
	continueSearch = continueSearch,
}
