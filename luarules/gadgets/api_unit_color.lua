local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Unit color",
		desc = "Gives a unit its own color from the custom palette, over its team's (GG.UnitColor)",
		date = "2026-11-15",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

local UNIT_PARAM = "unit_color"
local SLOT_PARAM_PREFIX = "palette_color_"
local UNIT_SYNC_ACTION = "UnitColor"
local SLOT_SYNC_ACTION = "PaletteColor"

if gadgetHandler:IsSyncedCode() then
	-- The last custom slot is the no-team one features read; cus_gl4 keeps it black.
	local SLOT_LIMIT = Engine.maxCustomPaletteID
	if not SLOT_LIMIT then
		return false
	end

	local slotOfColor = {} ---@type table<string, integer>
	local slotCount = 0

	local function byte(c)
		return math.floor(math.max(0, math.min(1, c)) * 255 + 0.5)
	end

	-- One custom palette slot per distinct color, shared by every unit that has it.
	---@return integer? slot nil once the palette is full
	local function slotFor(color)
		-- Channels as 0-255 bytes, so the published copy is exact.
		local rgb = { byte(color.r or color[1]), byte(color.g or color[2]), byte(color.b or color[3]) }
		local encoded = Json.encode(rgb)
		local slot = slotOfColor[encoded]
		if slot or slotCount >= SLOT_LIMIT then
			return slot
		end
		slot = slotCount
		slotCount = slotCount + 1
		slotOfColor[encoded] = slot
		Spring.SetGameRulesParam(SLOT_PARAM_PREFIX .. slot, encoded)
		SendToUnsynced(SLOT_SYNC_ACTION, slot, rgb[1] / 255, rgb[2] / 255, rgb[3] / 255)
		return slot
	end

	local function setSlot(unitID, slot)
		Spring.SetUnitRulesParam(unitID, UNIT_PARAM, slot, { inlos = true })
		SendToUnsynced(UNIT_SYNC_ACTION, unitID, slot)
	end

	---Gives the unit its own color over its team's; once the palette is full, the team's.
	---@param color table channels 0 to 1, a list or named r, g, b
	local function set(unitID, color)
		setSlot(unitID, slotFor(color))
	end

	---Gives the unit its team's color back.
	local function clear(unitID)
		setSlot(unitID, nil)
	end

	function gadget:Initialize()
		-- After a reload: the slots in use are numbered from 0 with no gaps.
		local encoded = Spring.GetGameRulesParam(SLOT_PARAM_PREFIX .. slotCount)
		while encoded do
			slotOfColor[encoded] = slotCount
			slotCount = slotCount + 1
			encoded = Spring.GetGameRulesParam(SLOT_PARAM_PREFIX .. slotCount)
		end
		GG.UnitColor = { Set = set, Clear = clear }
	end

	function gadget:Shutdown()
		GG.UnitColor = nil
	end

	return
end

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
	if not spSetUnitPaletteIndex then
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
