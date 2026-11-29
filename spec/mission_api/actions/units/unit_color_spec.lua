local SpringSyncedBuilder = VFS.Include("spec/builders/spring_synced_builder.lua")
local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local MissionSpecEnv = require("mission_api.spec_helper")

local env = MissionSpecEnv.new()

-- Action files read GG['MissionAPI'].Modules.ParameterTypes at load time.
MissionApiBuilder.new():Install()

local actions = MissionSpecEnv.include(env, "luarules/mission_api/actions/units/unit_color.lua")
local setColor, clearColor = actions[1], actions[2]
local summarizeSchema = require("mission_api.schema_spec_helper")

---@type table[]
local sent
---@type table[]
local published
---@type table<string, any>
local gameRules

describe("mission_api.actions.unit_color", function()
	before_each(function()
		local missionApi = MissionApiBuilder.new():WithTrackedUnit("hero", 7):WithTrackedUnit("bots", 101):Install()
		env.Engine = { maxCustomPaletteID = 3 }
		-- Included per test, so each starts with an empty palette.
		missionApi.Modules.UnitColor = MissionSpecEnv.include(env, "luarules/mission_api/unit_color.lua")
		env.Spring = SpringSyncedBuilder.new():Build()
		published = {}
		env.Spring.SetUnitRulesParam = function(unitID, key, value, access)
			published[#published + 1] = { unitID = unitID, key = key, value = value, access = access }
		end
		gameRules = {}
		env.Spring.SetGameRulesParam = function(key, value)
			gameRules[key] = value
		end
		sent = {}
		env.SendToUnsynced = function(...)
			sent[#sent + 1] = { ... }
		end
	end)

	it("declares its types and parameters", function()
		assert.are.same({
			type = "SetUnitColor",
			unitName = "UnitName!",
			color = "Color!",
		}, summarizeSchema(setColor))
		assert.are.same({
			type = "ClearUnitColor",
			unitName = "UnitName!",
		}, summarizeSchema(clearColor))
	end)

	it("is a no-op for an untracked unit name", function()
		setColor.actionFunction("unknownUnit", { 1, 0, 0 })
		clearColor.actionFunction("unknownUnit")

		assert.are.equal(0, #published)
		assert.are.equal(0, #sent)
	end)

	it("gives the named units a palette slot, to whoever sees them", function()
		setColor.actionFunction("hero", { r = 1, g = 0.5, b = 0 })

		assert.are.same({
			{ unitID = 7, key = "mission_unit_color", value = 0, access = { inlos = true } },
		}, published)
		assert.are.same({ { "MissionPaletteColor", 0, 1, 128 / 255, 0 }, { "MissionUnitColor", 7, 0 } }, sent)
		assert.are.same({ 255, 128, 0 }, Json.decode(gameRules.mission_palette_0))
	end)

	it("shares one slot between units of the same color", function()
		setColor.actionFunction("hero", { 0, 0, 0 })
		setColor.actionFunction("bots", { 0, 0, 0 })
		setColor.actionFunction("bots", { 1.4, -1, 0 })

		assert.are.same({ 0, 0, 1 }, { published[1].value, published[2].value, published[3].value })
		assert.are.same({ 0, 0, 0 }, Json.decode(gameRules.mission_palette_0))
		assert.are.same({ 255, 0, 0 }, Json.decode(gameRules.mission_palette_1))
	end)

	it("keeps the last custom slot for features, then gives the team's color", function()
		setColor.actionFunction("hero", { 1, 0, 0 })
		setColor.actionFunction("hero", { 0, 1, 0 })
		setColor.actionFunction("hero", { 0, 0, 1 })
		setColor.actionFunction("hero", { 1, 1, 1 })

		assert.are.same({ 0, 1, 2 }, { published[1].value, published[2].value, published[3].value })
		assert.is_nil(published[4].value)
		assert.is_nil(gameRules.mission_palette_3)
	end)

	it("clears the slot for the team's color", function()
		setColor.actionFunction("hero", { 1, 0, 0 })
		clearColor.actionFunction("hero")

		assert.are.equal(2, #published)
		assert.is_nil(published[2].value)
		assert.are.same({ "MissionUnitColor", 7 }, sent[#sent])
	end)
end)
