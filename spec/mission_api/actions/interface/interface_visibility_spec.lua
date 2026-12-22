local MissionSpecEnv = require("mission_api.spec_helper")
local summarizeSchema = require("mission_api.schema_spec_helper")

local env = MissionSpecEnv.new()
MissionSpecEnv.registerModules(env)
local actions = MissionSpecEnv.include(env, "luarules/mission_api/actions/interface/interface_visibility.lua")
local hideUI, hideUIComponents, showUI, showUIComponents = actions[1], actions[2], actions[3], actions[4]

describe("mission_api.actions.interface_visibility", function()
	---@type table, table
	local rulesParams, syncActions

	---@return table?
	local function published()
		return rulesParams.missionInterfaceVisibility and Json.decode(rulesParams.missionInterfaceVisibility)
	end

	before_each(function()
		rulesParams, syncActions = {}, {}
		env.Spring.SetGameRulesParam = function(name, value)
			rulesParams[name] = value
		end
		env.Spring.GetGameRulesParam = function(name)
			return rulesParams[name]
		end
		env.SendToUnsynced = function(action)
			syncActions[#syncActions + 1] = action
		end
	end)

	it("declares its types and parameters", function()
		assert.are.same({ type = "HideUI" }, summarizeSchema(hideUI))
		assert.are.same({ type = "HideUIComponents", elementIDs = "UIElements!" }, summarizeSchema(hideUIComponents))
		assert.are.same({ type = "ShowUI" }, summarizeSchema(showUI))
		assert.are.same({ type = "ShowUIComponents", elementIDs = "UIElements!" }, summarizeSchema(showUIComponents))
	end)

	it("hides every component on HideUI, and tells LuaUI", function()
		hideUI.actionFunction()
		assert.are.same({ all = true }, published())
		assert.are.same({ "MissionInterfaceVisibilityChanged" }, syncActions)
	end)

	it("hides the named components, sorted and once each", function()
		hideUIComponents.actionFunction({ "minimap", "buildmenu", "minimap" })
		assert.are.same({ hidden = { "buildmenu", "minimap" } }, published())
	end)

	it("hides the component an element belongs to", function()
		hideUIComponents.actionFunction({ "buildmenu.unit.armmex" })
		assert.are.same({ hidden = { "buildmenu" } }, published())
	end)

	it("adds to the components hidden before", function()
		hideUIComponents.actionFunction({ "minimap" })
		hideUIComponents.actionFunction({ "topbar" })
		assert.are.same({ hidden = { "minimap", "topbar" } }, published())
	end)

	it("shows a hidden component again and publishes nothing once none is hidden", function()
		hideUIComponents.actionFunction({ "minimap", "topbar" })
		showUIComponents.actionFunction({ "minimap" })
		assert.are.same({ hidden = { "topbar" } }, published())
		showUIComponents.actionFunction({ "topbar" })
		assert.is_nil(published())
	end)

	it("publishes nothing when it shows a component while none is hidden", function()
		showUIComponents.actionFunction({ "minimap" })
		assert.is_nil(published())
	end)

	it("shows single components while the rest stays hidden", function()
		hideUI.actionFunction()
		showUIComponents.actionFunction({ "minimap" })
		showUIComponents.actionFunction({ "buildmenu.unit.armmex" })
		assert.are.same({ all = true, shown = { "buildmenu", "minimap" } }, published())
	end)

	it("hides a shown component again while the rest is hidden", function()
		hideUI.actionFunction()
		showUIComponents.actionFunction({ "minimap", "topbar" })
		hideUIComponents.actionFunction({ "minimap" })
		assert.are.same({ all = true, shown = { "topbar" }, hidden = { "minimap" } }, published())
	end)

	it("keeps components hidden by name through HideUI, and forgets the shown ones", function()
		hideUIComponents.actionFunction({ "intel" })
		hideUI.actionFunction()
		showUIComponents.actionFunction({ "minimap" })
		hideUI.actionFunction()
		assert.are.same({ all = true, hidden = { "intel" } }, published())
	end)

	it("shows everything on ShowUI", function()
		hideUIComponents.actionFunction({ "intel" })
		hideUI.actionFunction()
		showUI.actionFunction()
		assert.is_nil(published())
		assert.are.equal(3, #syncActions)
	end)
end)
