local utilitiesDirectory = "common/springUtilities/"

local tga = VFS.Include(utilitiesDirectory .. "image_tga.lua")
local team = VFS.Include(utilitiesDirectory .. "teamFunctions.lua")
local player = VFS.Include(utilitiesDirectory .. "playerFunctions.lua")
local syncFunctions = VFS.Include(utilitiesDirectory .. "synced.lua")
local tableFunctions = VFS.Include(utilitiesDirectory .. "tableFunctions.lua")
local colorFunctions = VFS.Include(utilitiesDirectory .. "color.lua")
local safeLuaTableParser = VFS.Include(utilitiesDirectory .. "safeluaparser.lua")
local objectFunctions = VFS.Include(utilitiesDirectory .. "objectFunctions.lua")
local facingFunctions = VFS.Include(utilitiesDirectory .. "facingFunctions.lua")

local accountIDCache = {}

local utilities ---@type table forward-declared to resolve scoping
utilities = {
	LoadTGA = tga.LoadTGA,
	SaveTGA = tga.SaveTGA,
	NewTGA = tga.NewTGA,

	MakeRealTable = syncFunctions.MakeRealTable,

	GetAllyTeamCount = team.GetAllyTeamCount,
	GetAllyTeamList = team.GetAllyTeamList,
	GetPlayerCount = team.GetPlayerCount,
	Gametype = team.Gametype,
	GetScavAllyTeamID = team.GetScavAllyTeamID,
	GetRaptorTeamID = team.GetRaptorTeamID,
	GetScavTeamID = team.GetScavTeamID,
	GetRaptorAllyTeamID = team.GetRaptorAllyTeamID,
	GetTeamRealResources = team.GetTeamRealResources,
	CanTeamReceiveUnits = team.CanTeamReceiveUnits,
	IsSkirmishAITeam = team.IsSkirmishAITeam,

	GetHostCommandPlayerID = player.GetHostCommandPlayerID,
	IsPlayerLagging = player.IsPlayerLagging,

	IsDevMode = function()
		local devMode = Spring.GetGameRulesParam("isDevMode")
		return (devMode and devMode > 0) and true or false
	end,

	ShowDevUI = function()
		local devUI = Spring.GetConfigInt("DevUI", 0)
		return (devUI > 0) and true or false
	end,

	--- Cached variant of IsDevMode, refreshed per call but avoids repeated lookups
	--- within the same frame when multiple widgets query it.
	_devModeCache = false,
	_devModeCacheFrame = -1,
	IsDevModeCached = function()
		local frame = Spring.GetGameFrame()
		if frame ~= utilities._devModeCacheFrame then
			local devMode = Spring.GetGameRulesParam("isDevMode")
			utilities._devModeCache = (devMode and devMode > 0) and true or false
			utilities._devModeCacheFrame = frame
		end
		return utilities._devModeCache
	end,

	CustomKeyToUsefulTable = tableFunctions.CustomKeyToUsefulTable,
	SafeLuaTableParser = safeLuaTableParser.SafeLuaTableParser,

	AngleToHeading = facingFunctions.AngleToHeading,
	DirectionToHeading = facingFunctions.DirectionToHeading,
	FacingToHeading = facingFunctions.FacingToHeading,
	FacingToNumber = facingFunctions.FacingToNumber,
	HeadingToFacing = facingFunctions.HeadingToFacing,
	IsFacingEW = facingFunctions.IsFacingEW,

	FeatureBaseID = objectFunctions and objectFunctions.FeatureBaseID or 0,
	GetObjectPosition = objectFunctions and objectFunctions.GetObjectPosition,
	GetObjectCentroid = objectFunctions and objectFunctions.GetObjectCentroid,

	Color = colorFunctions,
	ConvertColor = colorFunctions and colorFunctions.ConvertColor,

	---@param playerID PlayerID
	GetAccountID = function(playerID)
		local cached = accountIDCache[playerID] ---@as integer?
		if cached then
			return cached
		end
		local accountInfo = select(11, Spring.GetPlayerInfo(playerID))
		local accountID = (accountInfo and accountInfo.accountid) and tonumber(accountInfo.accountid) or -1
		if accountID ~= -1 then
			accountIDCache[playerID] = accountID
		end
		return accountID
	end,
}

local debugUtilities = VFS.Include(utilitiesDirectory .. "debug.lua")

local debugFuncs = {
	ParamsEcho = debugUtilities.ParamsEcho,
	TraceEcho = debugUtilities.TraceEcho,
	TraceFullEcho = debugUtilities.TraceFullEcho,
}

return {
	Utilities = utilities,
	Debug = debugFuncs,
}
