local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Cache Icons",
		desc = "loads all icons to prevent briefly showing white unit icons in things like the buildmenu, and prevents first time unit pic load times",
		author = "Floris",
		date = "June 2023",
		license = "GNU GPL, v2 or later",
		layer = -9999999,
		enabled = true,
	}
end

-- Localized Spring API for performance
local spGetGameFrame = Spring.GetGameFrame

local iconTypes = require("gamedata/icontypes")
local vsx, _ = Spring.GetViewGeometry()
local delayedCacheUnitIcons
local delayedCacheUnitIconsTimer = 0
local cachedUnitIcons = false

local myTeamID = Spring.GetLocalTeamID()
local startUnits = string.split(
	Spring.GetTeamRulesParam(myTeamID, "validStartUnits") or Spring.GetGameRulesParam("validStartUnits"),
	"|"
)
local startBuildOptions = {}
for i, uDefIDString in ipairs(startUnits) do
	local uDefID = tonumber(uDefIDString)
	if uDefID ~= nil then
		local unitDef = UnitDefs[uDefID]
		if unitDef then
			startBuildOptions[uDefID] = true
			for u, buildoptionDefID in pairs(unitDef.buildOptions) do
				startBuildOptions[buildoptionDefID] = true
			end
		end
	end
end

local cachedBitmaps = {} -- radar icons already loaded, units share them

local function loadToTexture(id)
	gl.Texture("#" .. id)
	--gl.TexRect(-1, -1, 0, 0)
	local icon = iconTypes[UnitDefs[id].iconType]
	local bitmap = icon and icon.bitmap
	if bitmap and not cachedBitmaps[bitmap] then
		cachedBitmaps[bitmap] = true
		gl.Texture(":l:" .. bitmap)
		--gl.TexRect(-1, -1, 0, 0)
	end
end

-- load all icons to prevent briefly showing white unit icons (will happen due to the custom texture filtering options)
-- load time armada+cortex = 0.7 seconds (excluding legion,raptors,scavs) tested with Tracy (pc: RTX4070 + 7800X3D)
-- only loading armada/cortex start units buildoptions = 45ms, loading the rest gets delayed
local delayedCachePos = 0
local cacheIconsPerFrame = 2
local nonStartUnitCacheDelay = 5 -- apply delay or it will load during loadscreen still
local function cacheUnitIcons()
	gl.Translate(-vsx, 0, 0)
	gl.Color(1, 1, 1, 0.001)
	for id, unit in pairs(UnitDefs) do
		if startBuildOptions[id] then
			loadToTexture(id) -- loading starting icons ASAP
		else
			if not delayedCacheUnitIcons then
				delayedCacheUnitIcons = {}
				delayedCacheUnitIconsTimer = os.clock() + nonStartUnitCacheDelay -- apply delay or it will load during loadscreen still
			end
			delayedCacheUnitIcons[#delayedCacheUnitIcons + 1] = id
		end
	end
	gl.Color(1, 1, 1, 1)
	gl.Texture(false)
	gl.Translate(vsx, 0, 0)
end

function widget:Initialize()
	-- Only run this widget at game start (frame 0), disable on reconnect/late join
	if spGetGameFrame() > 0 then
		widgetHandler:RemoveWidget()
		return
	end
end

function widget:DrawScreen()
	-- Cache start units and setup delayed caching (only at game frame 0)
	if not cachedUnitIcons then
		if spGetGameFrame() == 0 then
			cachedUnitIcons = true
			cacheUnitIcons()
		else
			-- Safety: game started without caching, remove widget
			widgetHandler:RemoveWidget()
			return
		end
	end

	-- Safety check: if no delayed cache was created, remove widget
	if not delayedCacheUnitIcons or spGetGameFrame() > 2000 then
		widgetHandler:RemoveWidget()
		return
	end

	-- Process delayed icon caching
	if os.clock() > delayedCacheUnitIconsTimer then
		gl.Translate(-vsx, 0, 0)
		gl.Color(1, 1, 1, 0.001)
		local id
		for i = 1, cacheIconsPerFrame, 1 do
			delayedCachePos = delayedCachePos + 1
			id = delayedCacheUnitIcons[delayedCachePos]
			if not id then
				-- All icons cached, remove widget
				delayedCacheUnitIcons = nil
				widgetHandler:RemoveWidget()
				break
			else
				loadToTexture(id)
			end
		end
		gl.Color(1, 1, 1, 1)
		gl.Texture(false)
		gl.Translate(vsx, 0, 0)
	end
end
