local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local TriggerBuilder = VFS.Include("spec/builders/trigger_builder.lua")
local ConditionContextBuilder = VFS.Include("spec/builders/condition_context_builder.lua")

-- The trigger file reads GG['MissionAPI'].Modules.ParameterTypes at load time.
MissionApiBuilder.new():Install()

local playerUsedHotkey = VFS.Include("luarules/mission_api/conditions/player_used_hotkey.lua")
local onHotkeyUsed = playerUsedHotkey.callins.HotkeyUsed
local summarizeSchema = require("mission_api.schema_spec_helper")

describe("mission_api.conditions.player_used_hotkey", function()
	local function trigger(parameters)
		return TriggerBuilder.new():WithParameters(parameters):Build()
	end

	it("declares its type and parameters", function()
		assert.are.same({
			type = "PlayerUsedHotkey",
			hotkeyAction = "String!",
		}, summarizeSchema(playerUsedHotkey))
	end)

	it("fires when the hotkey of its action is used", function()
		local context = ConditionContextBuilder.new():Build()
		onHotkeyUsed(trigger({ hotkeyAction = "group set 1" }), "t", context, "group set 1")
		assert.are.equal(1, context.timesFired())
	end)

	it("ignores the hotkey of another action", function()
		local context = ConditionContextBuilder.new():Build()
		onHotkeyUsed(trigger({ hotkeyAction = "group set 1" }), "t", context, "group select 1")
		assert.are.equal(0, context.timesFired())
	end)
end)
