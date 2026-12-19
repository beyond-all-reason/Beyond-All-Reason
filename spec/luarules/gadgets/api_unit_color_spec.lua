local GADGET_PATH = "luarules/gadgets/api_unit_color.lua"

---@class UnitColorWorld
---@field maxSlot integer?
---@field gameRules table<string, string>
---@field unitParams { unitID: integer, key: string, value: integer?, access: table }[]
---@field sent { action: string, args: any[] }[]

-- Runs the gadget's synced half against the world, which the stubs read from and record into.
---@param world UnitColorWorld
local function loadGadget(world)
	local gadget = {}
	local env = {
		gadget = gadget,
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
		},
		Engine = { maxCustomPaletteID = world.maxSlot },
		GG = {},
		Json = Json,
		Spring = {
			GetGameRulesParam = function(key)
				return world.gameRules[key]
			end,
			SetGameRulesParam = function(key, value)
				world.gameRules[key] = value
			end,
			SetUnitRulesParam = function(unitID, key, value, access)
				world.unitParams[#world.unitParams + 1] = { unitID = unitID, key = key, value = value, access = access }
			end,
		},
		SendToUnsynced = function(action, ...)
			world.sent[#world.sent + 1] = { action = action, args = { ... } }
		end,
	}
	setmetatable(env, { __index = _G })

	local chunk = assert(loadfile(GADGET_PATH))
	setfenv(chunk, env)
	local loaded = chunk()
	if loaded ~= false then
		gadget:Initialize()
	end
	return gadget, env.GG
end

describe("api_unit_color", function()
	local world ---@type UnitColorWorld
	local unitColor ---@type table

	---@return (integer?)[]
	local function slotsGiven()
		local slots = {}
		for index, param in ipairs(world.unitParams) do
			slots[index] = param.value
		end
		return slots
	end

	before_each(function()
		world = { maxSlot = 3, gameRules = {}, unitParams = {}, sent = {} }
		local _, GG = loadGadget(world)
		unitColor = GG.UnitColor
	end)

	it("gives the unit a palette slot, to whoever sees it", function()
		unitColor.Set(7, { r = 1, g = 0.5, b = 0 })

		assert.are.same({ { unitID = 7, key = "unit_color", value = 0, access = { inlos = true } } }, world.unitParams)
		assert.are.same({
			{ action = "PaletteColor", args = { 0, 1, 128 / 255, 0 } },
			{ action = "UnitColor", args = { 7, 0 } },
		}, world.sent)
		assert.are.same({ 255, 128, 0 }, Json.decode(world.gameRules.palette_color_0))
	end)

	it("shares one slot between units of the same color", function()
		unitColor.Set(7, { 0, 0, 0 })
		unitColor.Set(8, { 0, 0, 0 })
		unitColor.Set(8, { 1.4, -1, 0 })

		assert.are.same({ 0, 0, 1 }, slotsGiven())
		assert.are.same({ 0, 0, 0 }, Json.decode(world.gameRules.palette_color_0))
		assert.are.same({ 255, 0, 0 }, Json.decode(world.gameRules.palette_color_1))
	end)

	it("keeps the last custom slot for features, then gives the team's color", function()
		unitColor.Set(7, { 1, 0, 0 })
		unitColor.Set(7, { 0, 1, 0 })
		unitColor.Set(7, { 0, 0, 1 })
		unitColor.Set(7, { 1, 1, 1 })

		assert.are.same({ 0, 1, 2 }, slotsGiven())
		assert.are.equal(4, #world.unitParams)
		assert.is_nil(world.gameRules.palette_color_3)
	end)

	it("clears the slot for the team's color", function()
		unitColor.Set(7, { 1, 0, 0 })
		unitColor.Clear(7)

		assert.are.same({ unitID = 7, key = "unit_color", access = { inlos = true } }, world.unitParams[2])
		assert.are.same({ action = "UnitColor", args = { 7 } }, world.sent[#world.sent])
	end)

	it("picks up the slots in use after a reload", function()
		unitColor.Set(7, { 1, 0, 0 })
		local _, GG = loadGadget(world)
		GG.UnitColor.Set(8, { 1, 0, 0 })
		GG.UnitColor.Set(9, { 0, 1, 0 })

		assert.are.same({ 0, 0, 1 }, slotsGiven())
	end)

	it("gives no GG.UnitColor on an engine without custom palette slots", function()
		world.maxSlot = nil
		local _, GG = loadGadget(world)

		assert.is_nil(GG.UnitColor)
	end)
end)
