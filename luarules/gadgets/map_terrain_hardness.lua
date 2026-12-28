local gadget = gadget ---@type table

function gadget:GetInfo()
	return {
		name = "Terrain Hardness",
		desc = "Ground that explosions do not dig into: the map's painted mask, and the Terraform Brush's",
		author = "PtaQ",
		date = "2026-12-25",
		license = "GNU GPL, v2 or later",
		layer = 1, -- after gadgets with terrain types of their own, whose cells it leaves alone
		enabled = true,
	}
end

local SYNC_ACTION = "TerrainHardnessLevels"

if not gadgetHandler:IsSyncedCode() then
	local luaUI = Script.LuaUI ---@type any
	local function forward(_, playerID, runs)
		if playerID == Spring.GetMyPlayerID() and luaUI(SYNC_ACTION) then
			luaUI[SYNC_ACTION](runs)
		end
		return true
	end

	function gadget:Initialize()
		gadgetHandler:AddSyncAction(SYNC_ACTION, forward)
	end

	function gadget:Shutdown()
		gadgetHandler:RemoveSyncAction(SYNC_ACTION)
	end
	return
end

-- The painted mask of a map: { cell = 16, width =, height =, runs = } (cell_runs.lua).
local MAP_FILE = "mapconfig/terrain_hardness.lua"
local HEADER = "$tf_hard$"
local CHEAT_SIG = "$c$"

local CELL = 16
local CELLS_X = math.floor(Game.mapSizeX / CELL)
local CELLS_Z = math.floor(Game.mapSizeZ / CELL)
local CELL_COUNT = CELLS_X * CELLS_Z

-- Craters get shallower from level to level on an S curve, gentle at both ends, so a painted
-- gradient shows no edge. The last level makes them 1000 times shallower.
local LEVELS = 16
local HARDEST = 1000
local NAME_PREFIX = "hard "
-- Other tools take their types from 255 down.
local FIRST_SLOT = 240
local MESH_TYPE_NAME = "terrainmesh"
local RETRY_FRAMES = 30

local CellRuns = VFS.Include("common/luaUtilities/cell_runs.lua")

-- The mapeditor modoption comes from the start script, so a client cannot forge it.
local mapEditor = tostring((Spring.GetModOptions() or {}).mapeditor or "")
local MAP_EDITOR_SESSION = mapEditor == "1" or mapEditor == "true"

local levels = {} ---@type table<integer, integer?> 1 to LEVELS, nil on soft ground
-- Cells that another tool holds: set once it lets go.
local waiting = {} ---@type table<integer, boolean?>
local twins = {} ---@type table<integer, table<integer, integer>> a terrain type's hard twins by level
local softOf = {} ---@type table<integer, integer?> the type a twin was made from
local levelOf = {} ---@type table<integer, integer?> a twin's level
local usedTypes ---@type table<integer, boolean>? the types on the map before the first twin

local function hardnessOf(level)
	local share = level / LEVELS
	local depth = 1 - share * share * (3 - 2 * share)
	return 1 / math.max(depth, 1 / HARDEST)
end

local function typeAt(index)
	---@diagnostic disable-next-line: redundant-parameter
	return (Spring.GetGroundInfo(index % CELLS_X * CELL, math.floor(index / CELLS_X) * CELL))
end

local function freeSlot()
	if not usedTypes then
		usedTypes = {}
		for index = 0, CELL_COUNT - 1 do
			usedTypes[typeAt(index)] = true
		end
	end
	for slot = FIRST_SLOT, 1, -1 do
		local _, name = Spring.GetTerrainTypeData(slot)
		if (name == "Default" or name == "") and not usedTypes[slot] and not softOf[slot] then
			return slot
		end
	end
	return nil
end

local function twinName(soft, level)
	return NAME_PREFIX .. level .. " " .. soft
end

local function writeTwin(slot, soft, level)
	local _, _, hardness, tank, kbot, hover, ship, tracks = Spring.GetTerrainTypeData(soft)
	local name = twinName(soft, level)
	---@diagnostic disable-next-line: redundant-parameter
	Spring.SetTerrainTypeData(slot, tank, kbot, hover, ship, hardness * hardnessOf(level), tracks, name)
end

--- A loaded save has the cells' types but the map's own type data: writes the twins again.
local function restoreTwins()
	for slot, soft in pairs(softOf) do
		local _, name = Spring.GetTerrainTypeData(slot)
		if name ~= twinName(soft, levelOf[slot]) then
			writeTwin(slot, soft, levelOf[slot])
		end
	end
end

--- After /luarules reload the twins and the hard cells are still there: reads them back.
---@return boolean found
local function adoptTwins()
	for slot = 1, 255 do
		local _, name = Spring.GetTerrainTypeData(slot)
		local level, soft = tostring(name):match("^" .. NAME_PREFIX .. "(%d+) (%d+)$")
		level, soft = tonumber(level), tonumber(soft)
		if level and soft then
			twins[soft] = twins[soft] or {}
			twins[soft][level], softOf[slot], levelOf[slot] = slot, soft, level
		end
	end
	if not next(softOf) then
		return false
	end
	for index = 0, CELL_COUNT - 1 do
		levels[index] = levelOf[typeAt(index)]
	end
	return true
end

--- A terrain type's twin at a level: the same in all but its hardness.
local function hardTwin(soft, level)
	local ofSoft = twins[soft]
	if not ofSoft then
		ofSoft = {}
		twins[soft] = ofSoft
	end
	if ofSoft[level] then
		return ofSoft[level]
	end
	local slot = freeSlot()
	if not slot then
		-- Out of types: the nearest level there is.
		for step = 1, LEVELS do
			local near = ofSoft[level + step] or ofSoft[level - step]
			if near then
				return near
			end
		end
		---@diagnostic disable-next-line: redundant-parameter
		Spring.Log("Terrain Hardness", LOG.WARNING, "the map has no free terrain type to harden")
		return nil
	end
	writeTwin(slot, soft, level)
	ofSoft[level], softOf[slot], levelOf[slot] = slot, soft, level
	return slot
end

local function isHeld(typeIndex)
	if typeIndex == Spring.GetGameRulesParam("tf_holes_type") then
		return true
	end
	local _, name = Spring.GetTerrainTypeData(typeIndex)
	return name == MESH_TYPE_NAME
end

local function apply(index)
	local current = typeAt(index)
	if isHeld(current) then
		waiting[index] = true
		return
	end
	waiting[index] = nil
	local soft = softOf[current] or current
	local level = levels[index]
	local wanted = level and hardTwin(soft, level) or soft
	if wanted ~= current then
		Spring.SetMapSquareTerrainType(index % CELLS_X * CELL, math.floor(index / CELLS_X) * CELL, wanted)
	end
end

local function set(index, level)
	local wanted = level > 0 and math.min(level, LEVELS) or nil
	if levels[index] ~= wanted then
		levels[index] = wanted
		apply(index)
	end
end

function gadget:Initialize()
	if adoptTwins() then
		return
	end
	---@diagnostic disable-next-line: redundant-parameter
	local text = VFS.LoadFile(MAP_FILE, VFS.MAP)
	if not text then
		return
	end
	local chunk = loadstring(text)
	if chunk then
		setfenv(chunk, {})
	end
	local mask = chunk and chunk()
	if type(mask) ~= "table" or mask.cell ~= CELL or mask.width ~= CELLS_X or mask.height ~= CELLS_Z then
		---@diagnostic disable-next-line: redundant-parameter
		Spring.Log("Terrain Hardness", LOG.WARNING, MAP_FILE .. " does not fit this map")
		return
	end
	CellRuns.each(tostring(mask.runs), CELL_COUNT, set)
end

function gadget:GameFrame(frame)
	if frame % RETRY_FRAMES ~= 0 then
		return
	end
	restoreTwins()
	if next(waiting) then
		local held = waiting
		waiting = {}
		for index in pairs(held) do
			apply(index)
		end
	end
end

-- "= runs" sets cells to their levels, 0 for soft; "c" softens all; "?" sends them all to
-- the asking player's LuaUI.
function gadget:RecvLuaMsg(message, playerID)
	if message:sub(1, #HEADER) ~= HEADER then
		return
	end
	local rest = message:sub(#HEADER + 1)
	local certified = rest:sub(1, #CHEAT_SIG) == CHEAT_SIG
	if certified then
		rest = rest:sub(#CHEAT_SIG + 1)
	end
	if not (Spring.IsCheatingEnabled() or certified and MAP_EDITOR_SESSION) then
		return
	end
	local op = rest:sub(1, 1)
	if op == "c" then
		for index in pairs(table.copy(levels)) do
			set(index, 0)
		end
	elseif op == "=" then
		CellRuns.each(rest:sub(2), CELL_COUNT, set)
	elseif op == "?" then
		SendToUnsynced(SYNC_ACTION, playerID, CellRuns.encode(levels, CELL_COUNT))
	end
	return true
end
