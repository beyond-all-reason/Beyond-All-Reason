local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local TriggerBuilder = VFS.Include("spec/builders/trigger_builder.lua")
local ConditionContextBuilder = VFS.Include("spec/builders/condition_context_builder.lua")

-- The trigger file reads GG['MissionAPI'].Modules.ParameterTypes at load time.
MissionApiBuilder.new():Install()

local playerClickedElement = VFS.Include("luarules/mission_api/conditions/player_clicked_element.lua")
local onElementClicked = playerClickedElement.callins.ElementClicked
local summarizeSchema = require("mission_api.schema_spec_helper")

describe("mission_api.conditions.player_clicked_element", function()
	local function trigger(parameters)
		return TriggerBuilder.new():WithParameters(parameters):Build()
	end

	it("declares its type and parameters", function()
		assert.are.same({
			type = "PlayerClickedElement",
			elementID = "String!",
		}, summarizeSchema(playerClickedElement))
	end)

	it("fires when its element is clicked", function()
		local context = ConditionContextBuilder.new():Build()
		onElementClicked(trigger({ elementID = "buildmenu.unit.armmex" }), "t", context, "buildmenu.unit.armmex")
		assert.are.equal(1, context.timesFired())
	end)

	it("ignores a click on another element", function()
		local context = ConditionContextBuilder.new():Build()
		onElementClicked(trigger({ elementID = "buildmenu.unit.armmex" }), "t", context, "buildmenu.unit.armsolar")
		assert.are.equal(0, context.timesFired())
	end)
end)
