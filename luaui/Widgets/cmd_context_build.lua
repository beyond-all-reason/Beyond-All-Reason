local voidWater = BAR.Lava.isVoidWater
local waterLevel = Spring.GetModOptions().map_waterlevel
local waterIsLava = BAR.Lava.isLavaMap
local minHeight, _, _, _ = Spring.GetGroundExtremes()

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

local unitBlocking = require("common/unitBlocking")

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
local spGetCameraPosition = Spring.GetCameraPosition
local spGetCameraDirection = Spring.GetCameraDirection

local cursorWorldPos = VFS.Include("luaui/Include/cursor_world_pos.lua")
local pipWorldPos = VFS.Include("luaui/Include/pip_cursor.lua").worldPos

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
	{ "legageo", "leganavaladvgeo" },
	{ "legtarg", "leganavalpinpointer" },
	{ "legadveconv", "leganavaleconv" },
	{ "legfus", "leganavalfusion" },
	{ "legflak", "leganavalaaturret" },
	{ "legmoho", "leganavalmex" },
	{ "legap", "legsplab" },
}

local waterAlternative = {} -- ground unitDefID -> water unitDefID
local groundAlternative = {} -- water unitDefID -> ground unitDefID

local unitName = {}
for udid, ud in pairs(UnitDefs) do
	unitName[udid] = ud.name
end
local mouseDownX, mouseDownZ
local cycleKey, cycleIndex
local modifierKeys = {}
for _, keyName in ipairs({ "shift", "ctrl", "alt", "meta", "rshift", "rctrl", "ralt", "rmeta" }) do
	modifierKeys[Spring.GetKeyCode(keyName)] = true
end

-- what the last check ran for: the same building, cursor and camera give the same answer
local lastUnitDefID
local lastMouseX, lastMouseY
local lastPipX, lastPipZ -- the position in a PIP, whose camera moves on its own
local lastCamX, lastCamY, lastCamZ, lastDirX, lastDirY, lastDirZ

local function maybeRemoveSelf()
	if waterIsLava or voidWater or waterLevel < minHeight then
		widgetHandler:RemoveWidget()
	end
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
			return not unitBlocking.isUnitBlocked(myTeamID, uDefID, startDefID)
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

function widget:MousePress(mx, my, button)
	if isBuilding and button == 1 then
		local _
		mouseDownX, _, mouseDownZ = cursorWorldPos()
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

-- Another selection may be able to build an alternative that was refused before
function widget:SelectionChanged()
	lastUnitDefID = nil
end

-- DrawWorld because update doesn't run pregame
function widget:DrawWorld()
	local unitDefID = isBuilding()
	if not unitDefID then
		lastUnitDefID = nil
		return
	end

	local isGround = waterAlternative[unitDefID] ~= nil
	local alt = waterAlternative[unitDefID] or groundAlternative[unitDefID]
	if not alt then
		return
	end

	local mx, my, lmb = spGetMouseState()
	local camX, camY, camZ = spGetCameraPosition()
	local dirX, dirY, dirZ = spGetCameraDirection()
	local _, pipX, _, pipZ = pipWorldPos(mx, my)
	if
		unitDefID == lastUnitDefID
		and mx == lastMouseX
		and my == lastMouseY
		and pipX == lastPipX
		and pipZ == lastPipZ
		and camX == lastCamX
		and camY == lastCamY
		and camZ == lastCamZ
		and dirX == lastDirX
		and dirY == lastDirY
		and dirZ == lastDirZ
	then
		return
	end
	lastUnitDefID = nil

	local x, y, z = cursorWorldPos()
	if not x then
		return
	end

	if mouseDownX and lmb then
		-- currently doing a build drag, don't swap buildings
		if math.distance2dSquared(mouseDownX, mouseDownZ, x, z) > 100 then
			return
		end
	end

	-- Water level is always 0, but there's minor inaccuracy in the chain, so fuzz it a bit
	local isOverWater = y < 0.01
	if isOverWater == isGround then
		if isPregame then
			-- Only change the pregame selection if the start unit can build the alternative
			if canSelectPreGameDef(alt) then
				setPreGamestartDefID(alt)
				return
			end
		elseif SetActiveCommand("buildunit_" .. unitName[alt]) then
			return
		end
	end

	lastUnitDefID = unitDefID
	lastMouseX, lastMouseY = mx, my
	lastPipX, lastPipZ = pipX, pipZ
	lastCamX, lastCamY, lastCamZ = camX, camY, camZ
	lastDirX, lastDirY, lastDirZ = dirX, dirY, dirZ
end

function widget:GameStart()
	isPregame = false
	maybeRemoveSelf()
end

local function addUnitDefPair(firstUnitName, lastUnitName)
	local firstUnitDef = uDefNames[firstUnitName]
	local lastUnitDef = uDefNames[lastUnitName]

	if not (firstUnitDef and lastUnitDef and firstUnitDef.id and lastUnitDef.id) then
		Spring.Echo(string.format("%s: can't add %s/%s pair", "cmd_context_build", firstUnitName, lastUnitName))
		return
	end

	waterAlternative[firstUnitDef.id] = lastUnitDef.id
	groundAlternative[lastUnitDef.id] = firstUnitDef.id
end

function widget:Initialize()
	if Spring.IsReplay() or spGetGameFrame() > 0 then
		maybeRemoveSelf()
	end

	-- several modoptions load the Legion units, not only experimentallegionfaction
	for _, v in ipairs(legionUnitlist) do
		if uDefNames[v[1]] and uDefNames[v[2]] then
			tableInsert(unitlist, v)
		end
	end

	for _, unitNames in ipairs(unitlist) do
		addUnitDefPair(unitNames[1], unitNames[2])
	end
end
