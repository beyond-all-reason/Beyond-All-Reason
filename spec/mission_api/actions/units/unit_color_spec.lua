local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local MissionSpecEnv = require("mission_api.spec_helper")

local env = MissionSpecEnv.new()

-- Action files read GG['MissionAPI'].Modules.ParameterTypes at load time.
MissionApiBuilder.new():Install()

local actions = MissionSpecEnv.include(env, "luarules/mission_api/actions/units/unit_color.lua")
local setColor, clearColor = actions[1], actions[2]
local summarizeSchema = require("mission_api.schema_spec_helper")

---@class UnitColorCall
---@field call string
---@field unitID integer
---@field color table?

describe("mission_api.actions.unit_color", function()
	local calls ---@type UnitColorCall[]
	local logged ---@type integer
	local unitColorBefore, logBefore

	before_each(function()
		MissionApiBuilder.new():WithTrackedUnit("hero", 7):WithTrackedUnit("bots", 101):Install()
		calls, logged = {}, 0
		unitColorBefore, logBefore = env.GG.UnitColor, env.Spring.Log
		env.GG.UnitColor = {
			Set = function(unitID, color)
				calls[#calls + 1] = { call = "Set", unitID = unitID, color = color }
			end,
			Clear = function(unitID)
				calls[#calls + 1] = { call = "Clear", unitID = unitID }
			end,
		}
		env.Spring.Log = function()
			logged = logged + 1
		end
	end)

	after_each(function()
		env.GG.UnitColor, env.Spring.Log = unitColorBefore, logBefore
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

		assert.are.same({}, calls)
	end)

	it("colors each unit of the name through GG.UnitColor", function()
		local orange = { r = 1, g = 0.5, b = 0 }
		setColor.actionFunction("hero", orange)

		assert.are.same({ { call = "Set", unitID = 7, color = orange } }, calls)
	end)

	it("gives each unit of the name its team's color back", function()
		clearColor.actionFunction("bots")

		assert.are.same({ { call = "Clear", unitID = 101 } }, calls)
	end)

	it("warns and colors nothing without GG.UnitColor", function()
		env.GG.UnitColor = nil
		setColor.actionFunction("hero", { 1, 0, 0 })
		clearColor.actionFunction("hero")

		assert.are.equal(2, logged)
	end)
end)
