local voidWater = false
local waterLevel = Spring.GetModOptions().map_waterlevel
local waterIsLava = BAR.Lava.isLavaMap
local minHeight, _, _, _ = Spring.GetGroundExtremes()
local success, mapinfo = pcall(VFS.Include, "mapinfo.lua") -- load mapinfo.lua confs
if success and mapinfo then
	voidWater = mapinfo.voidwater
end

local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Context Build",
		desc = "Toggles buildings between water/ground equivalent buildings automagically",
		author = "Rebuilt by Hobo Joe, original by dizekat and BrainDamage",
		date = "Dec 2023",
		license = "GNU LGPL, v2.1 or later",
		layer = 1,
		enabled = true,
	}
end

-- Localized functions for performance
local tableInsert = table.insert

-- Localized Spring API for performance
local spGetGameFrame = Spring.GetGameFrame
local isSpec = nil

local isPregame = spGetGameFrame() == 0 and not isSpec

local uDefNames = UnitDefNames

local GetActiveCommand = Spring.GetActiveCommand
local SetActiveCommand = Spring.SetActiveCommand
local spGetMouseState = Spring.GetMouseState
local spTraceScreenRay = Spring.TraceScreenRay
local currentTime = os.clock

--- Human friendly list. Automatically converted to unitdef IDs on init
-- this should only ever swap between pairs of (buildable) units
local unitlist = {
	{ "armmakr", "armfmkr" },
	{ "cormakr", "corfmkr" },
	{ "armdrag", "armfdrag" },
	{ "cordrag", "corfdrag" },
	{ "armmstor", "armuwms" },
	{ "armestor", "armuwes" },
	{ "cormstor", "coruwms" },
	{ "corestor", "coruwes" },
	{ "armrl", "armfrt" },
	{ "corrl", "corfrt" },
	{ "armhp", "armfhp" },
	{ "corhp", "corfhp" },
	{ "armrad", "armfrad" },
	{ "corrad", "corfrad" },
	{ "armhlt", "armfhlt" },
	{ "corhlt", "corfhlt" },
	{ "armtarg", "armfatf" },
	{ "cortarg", "corfatf" },
	{ "armmmkr", "armuwmmm" },
	{ "cormmkr", "coruwmmm" },
	{ "armfus", "armuwfus" },
	{ "corfus", "coruwfus" },
	{ "armflak", "armfflak" },
	{ "corflak", "corenaa" },
	{ "armmoho", "armuwmme" },
	{ "cormoho", "coruwmme" },
	{ "armsolar", "armtide" },
	{ "corsolar", "cortide" },
	{ "armlab", "armsy" },
	{ "corlab", "corsy" },
	{ "armllt", "armtl" },
	{ "corllt", "cortl" },
	{ "armmine3", "armfmine3" },
	{ "cormine3", "corfmine3" },
	{ "armnanotc", "armnanotcplat" },
	{ "cornanotc", "cornanotcplat" },
	{ "armvp", "armamsub" },
	{ "corvp", "coramsub" },
	{ "armap", "armplat" },
	{ "corap", "corplat" },
	{ "armgeo", "armuwgeo" },
	{ "armageo", "armuwageo" },
	{ "corgeo", "coruwgeo" },
	{ "corageo", "coruwageo" },
}

local legionUnitlist = {
	{ "legeconv", "legfeconv" },
	{ "legdrag", "legfdrag" },
	{ "legmstor", "leguwmstore" },
	{ "legestor", "leguwestore" },
	{ "legrl", "legfrl" },
	{ "leghp", "legfhp" },
	{ "legrad", "legfrad" },
	--{'legmg','legfmg'},
	{ "legsolar", "legtide" },
	{ "leglab", "legsy" },
	{ "leglht", "legtl" },
	{ "leghive", "legfhive" },
	--{ "legmine3", "legfmine3" }, --uncomment when legfmine3 is added to the game
	{ "legnanotc", "legnanotcplat" },
	{ "legvp", "legamphlab" },
	{ "leggeo", "leguwgeo" },
	--{'cortarg','corfatf'}, --asym pairs cannot overlap with core placeholders
	--{'cormmkr','coruwmmm'},
	--{'corfus','coruwfus'},
	--{'corflak','corenaa'},
	--{'cormoho','coruwmme'},--does this combo actually manifest on anything...?
	--{'corap','corplat'},
	--{'corageo','coruwageo'},
}

local groundBuildings = {}
local waterBuildings = {}

local unitName = {}
for udid, ud in pairs(UnitDefs) do
	unitName[udid] = ud.name
end
local mouseDownPos
local cycleKey, cycleIndex
local modifierKeys = {}
for _, keyName in ipairs({ "shift", "ctrl", "alt", "meta", "rshift", "rctrl", "ralt", "rmeta" }) do
	modifierKeys[Spring.GetKeyCode(keyName)] = true
end

local updateRate = 0.1
local lastUpdateTime = 0

local function maybeRemoveSelf()
	if waterIsLava or voidWater or waterLevel < minHeight then
		widgetHandler:RemoveWidget()
	end
end

function widget:GameStart()
	maybeRemoveSelf()
end

function widget:PlayerChanged(playerID)
	maybeRemoveSelf()
end

local function setPreGamestartDefID(uDefID)
	if WG["pregame-build"] and WG["pregame-build"].setPreGamestartDefID then
		WG["pregame-build"].setPreGamestartDefID(uDefID)
	end
end

-- returns true if the given unitDefID can be built by the pregame start unit
local function canSelectPreGameDef(uDefID)
	local myTeamID = Spring.GetLocalTeamID()
	local startDefID = Spring.GetTeamRulesParam(myTeamID, "startUnit")
	if not startDefID or not UnitDefs[startDefID] or not UnitDefs[startDefID].buildOptions then
		return false
	end
	for _, opt in ipairs(UnitDefs[startDefID].buildOptions) do
		if opt == uDefID then
			return true
		end
	end
	return false
end

-- returns the unitDefID of the selected building, or false if there is no selected building
local function isBuilding()
	local _, cmdID
	if isPregame and WG["pregame-build"] and WG["pregame-build"].getPreGameDefID then
		cmdID = WG["pregame-build"].getPreGameDefID()
		cmdID = cmdID and -cmdID or 0 --invert to get the correct negative value
	else
		_, cmdID = GetActiveCommand()
	end

	if cmdID and cmdID < 0 then
		return -cmdID
	else
		return false
	end
end

local function getCursorWorldPosition()
	local mx, my = spGetMouseState()
	local _, pos = spTraceScreenRay(mx, my, true, false)
	return pos
end

function widget:MousePress(mx, my, button)
	if isBuilding and button == 1 then
		mouseDownPos = getCursorWorldPosition()
	end
end

local function hasBuildAction(actions)
	for _, action in ipairs(actions) do
		if action.command:find("buildunit_", 1, true) == 1 then
			return true
		end
	end
	return false
end

-- Swapping a building resets the engine's cycle through a key's actions, so we cycle through keys ourselves.
function widget:KeyPress(key, _mods, _isRepeat, _label, _unicode, _scanCode, actions)
	if key ~= cycleKey and not modifierKeys[key] then
		cycleKey = nil
	end

	if isPregame or not actions or #actions < 2 or not hasBuildAction(actions) then
		return false
	end

	local start = key == cycleKey and GetActiveCommand() ~= 0 and cycleIndex or 0
	for offset = 1, #actions do
		local index = (start + offset - 1) % #actions + 1
		if SetActiveCommand(actions[index].command) then
			cycleKey, cycleIndex = key, index
			return true
		end
	end
	return false
end

-- Return the first index with the given value (or nil if not found).
local function indexOf(array, value)
	for i, v in ipairs(array) do
		if v == value then
			return i
		end
	end
	return nil
end

-- DrawWorld because update doesn't run pregame
function widget:DrawWorld()
	-- update only x times per second
	if lastUpdateTime > currentTime() + updateRate then
		return
	end

	local unitDefID = isBuilding()
	if not unitDefID then
		return
	end

	local pos = getCursorWorldPosition()
	if not pos then
		return
	end

	local _, _, lmb, _, _ = spGetMouseState()

	if mouseDownPos and lmb then
		-- currently doing a build drag, don't swap buildings
		if math.distance2dSquared(mouseDownPos[1], mouseDownPos[3], pos[1], pos[3]) > 100 then
			return
		end
	end

	-- Check both arrays for a match with the current building cmd
	local isGround = false
	local alt = nil
	local index = indexOf(groundBuildings, unitDefID)
	if index then
		isGround = true
		alt = waterBuildings[index]
	end

	if not index then
		isGround = false
		index = indexOf(waterBuildings, unitDefID)
		alt = groundBuildings[index]
	end

	if not index or not alt then
		return
	end

	local name = unitName[alt]

	-- Water level is always 0, but there's minor inaccuracy in the chain, so fuzz it a bit
	if pos[2] < 0.01 then
		if isGround then
			if isPregame then
				-- Only change the pregame selection if the start unit can build the alternative
				if canSelectPreGameDef(alt) then
					setPreGamestartDefID(alt)
				end
			else
				SetActiveCommand("buildunit_" .. name)
			end
		end
	else
		if not isGround then
			if isPregame then
				-- Only change the pregame selection if the start unit can build the alternative
				if canSelectPreGameDef(alt) then
					setPreGamestartDefID(alt)
				end
			else
				SetActiveCommand("buildunit_" .. unitName[alt])
			end
		end
	end
	lastUpdateTime = currentTime()
end

function widget:GameStart()
	isPregame = false
end

local function addUnitDefPair(firstUnitName, lastUnitName)
	local firstUnitDef = uDefNames[firstUnitName]
	local lastUnitDef = uDefNames[lastUnitName]

	if not (firstUnitDef and lastUnitDef and firstUnitDef.id and lastUnitDef.id) then
		Spring.Echo(string.format("%s: can't add %s/%s pair", "cmd_context_build", firstUnitName, lastUnitName))
		return
	end

	for i, unitDef in ipairs({ firstUnitDef, lastUnitDef }) do
		local unitDefID = unitDef.id
		local isWater = i % 2 == 0

		-- Break the unit list into two matching arrays
		if isWater then
			tableInsert(waterBuildings, unitDefID)
		else
			tableInsert(groundBuildings, unitDefID)
		end
	end
end

function widget:Initialize()
	if Spring.IsReplay() or spGetGameFrame() > 0 then
		maybeRemoveSelf()
	end

	if Spring.GetModOptions().experimentallegionfaction then
		for _, v in ipairs(legionUnitlist) do
			tableInsert(unitlist, v)
		end
	end

	for _, unitNames in ipairs(unitlist) do
		addUnitDefPair(unitNames[1], unitNames[2])
	end
end
