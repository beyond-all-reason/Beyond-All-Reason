local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Mission unit color",
		desc = "Gives a unit its own color from the custom palette, over its team's",
		date = "2026-11-15",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

if gadgetHandler:IsSyncedCode() then
	return false
end

-- Written by luarules/mission_api/unit_color.lua.
local UNIT_PARAM = "mission_unit_color"
local SLOT_PARAM_PREFIX = "mission_palette_"
local UNIT_SYNC_ACTION = "MissionUnitColor"
local SLOT_SYNC_ACTION = "MissionPaletteColor"

local spSetUnitPaletteIndex = Spring.SetUnitPaletteIndex

local colored = {} ---@type table<integer, true?>

---@param slot integer? nil for the team's color
local function colorUnit(unitID, slot)
	if not slot and not colored[unitID] then
		return
	end
	colored[unitID] = slot and true or nil
	spSetUnitPaletteIndex(unitID, slot)
	-- CUS holds the palette index in its own instance buffer until the unit is uploaded again.
	if GG.CUSGL4 and GG.CUSGL4.RefreshUnit then
		GG.CUSGL4.RefreshUnit(unitID)
	end
end

local function onUnitColor(_, unitID, slot)
	colorUnit(unitID, slot)
	return true
end

local function onPaletteColor(_, slot, r, g, b)
	Spring.SetCustomPaletteColor(slot, r, g, b)
	return true
end

function gadget:UnitDestroyed(unitID)
	colored[unitID] = nil
end

function gadget:Initialize()
	if not spSetUnitPaletteIndex or not Spring.GetGameRulesParam("inMission") then
		gadgetHandler:RemoveGadget()
		return
	end
	gadgetHandler:AddSyncAction(UNIT_SYNC_ACTION, onUnitColor)
	gadgetHandler:AddSyncAction(SLOT_SYNC_ACTION, onPaletteColor)

	-- After a reload: the slots in use are numbered from 0 with no gaps.
	local slot = 0
	local encoded = Spring.GetGameRulesParam(SLOT_PARAM_PREFIX .. slot)
	while encoded do
		local rgb = Json.decode(encoded)
		Spring.SetCustomPaletteColor(slot, rgb[1] / 255, rgb[2] / 255, rgb[3] / 255)
		slot = slot + 1
		encoded = Spring.GetGameRulesParam(SLOT_PARAM_PREFIX .. slot)
	end
	for _, unitID in ipairs(Spring.GetAllUnits()) do
		colorUnit(unitID, Spring.GetUnitRulesParam(unitID, UNIT_PARAM))
	end
end

function gadget:Shutdown()
	gadgetHandler:RemoveSyncAction(UNIT_SYNC_ACTION)
	gadgetHandler:RemoveSyncAction(SLOT_SYNC_ACTION)
	for unitID in pairs(colored) do
		spSetUnitPaletteIndex(unitID, nil)
	end
end
