local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local TriggerBuilder = VFS.Include("spec/builders/trigger_builder.lua")
local ConditionContextBuilder = VFS.Include("spec/builders/condition_context_builder.lua")

-- The trigger file reads GG['MissionAPI'].Modules.ParameterTypes at load time.
MissionApiBuilder.new():Install()

local elementClicked = VFS.Include("luarules/mission_api/conditions/element_clicked.lua")
local onElementClicked = elementClicked.callins.ElementClicked
local summarizeSchema = require("mission_api.schema_spec_helper")

describe("mission_api.conditions.element_clicked", function()
	local function condition(parameters)
		return TriggerBuilder.new():WithParameters(parameters):BuildCondition()
	end

	it("declares its type and parameters", function()
		assert.are.same({
			type = "ElementClicked",
			elementID = "String!",
		}, summarizeSchema(elementClicked))
	end)

	it("fires when its element is clicked", function()
		local context = ConditionContextBuilder.new():Build()
		onElementClicked(condition({ elementID = "buildmenu.unit.armmex" }), context, "buildmenu.unit.armmex")
		assert.are.equal(1, context.timesFired())
	end)

	it("ignores a click on another element", function()
		local context = ConditionContextBuilder.new():Build()
		onElementClicked(condition({ elementID = "buildmenu.unit.armmex" }), context, "buildmenu.unit.armsolar")
		assert.are.equal(0, context.timesFired())
	end)
end)
