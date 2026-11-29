local UNIT_PARAM = "mission_unit_color"
local SLOT_PARAM_PREFIX = "mission_palette_"
local UNIT_SYNC_ACTION = "MissionUnitColor"
local SLOT_SYNC_ACTION = "MissionPaletteColor"
-- The last custom slot is the no-team one features read; cus_gl4 keeps it black.
local SLOT_LIMIT = Engine.maxCustomPaletteID or 0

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
	-- The rules params outlive a /luarules reload, the messages draw the change at once.
	Spring.SetGameRulesParam(SLOT_PARAM_PREFIX .. slot, encoded)
	SendToUnsynced(SLOT_SYNC_ACTION, slot, rgb[1] / 255, rgb[2] / 255, rgb[3] / 255)
	return slot
end

local function setSlot(unitID, slot)
	Spring.SetUnitRulesParam(unitID, UNIT_PARAM, slot, { inlos = true })
	SendToUnsynced(UNIT_SYNC_ACTION, unitID, slot)
end

---@param color table channels 0 to 1, a list or named r, g, b
local function set(unitID, color)
	setSlot(unitID, slotFor(color))
end

--- Gives the unit its team's color back.
local function clear(unitID)
	setSlot(unitID, nil)
end

return {
	Set = set,
	Clear = clear,
}
