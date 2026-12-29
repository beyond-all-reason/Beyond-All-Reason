local MissionSpecEnv = require("mission_api.spec_helper")
local summarizeSchema = require("mission_api.schema_spec_helper")

local env = MissionSpecEnv.new()
MissionSpecEnv.registerModules(env)
local actions = MissionSpecEnv.include(env, "luarules/mission_api/actions/interface/interface_visibility.lua")
local hideUI, showUI = actions[1], actions[2]

describe("mission_api.actions.interface_visibility", function()
	---@type table
	local rulesParams

	---@return table?
	local function published()
		return rulesParams.missionInterfaceVisibility and Json.decode(rulesParams.missionInterfaceVisibility)
	end

	before_each(function()
		rulesParams = {}
		env.Spring.SetGameRulesParam = function(name, value)
			rulesParams[name] = value
		end
		env.Spring.GetGameRulesParam = function(name)
			return rulesParams[name]
		end
	end)

	it("declares its types and parameters", function()
		assert.are.same({ type = "HideUI", components = "UIComponents" }, summarizeSchema(hideUI))
		assert.are.same({ type = "ShowUI", components = "UIComponents" }, summarizeSchema(showUI))
	end)

	it("hides every component without a list", function()
		hideUI.actionFunction()
		assert.are.same({ all = true, shown = {}, hidden = {} }, published())
	end)

	it("hides the named components, sorted and once each", function()
		hideUI.actionFunction({ "minimap", "buildmenu", "minimap" })
		assert.are.same({ all = false, shown = {}, hidden = { "buildmenu", "minimap" } }, published())
	end)

	it("adds to the components hidden before", function()
		hideUI.actionFunction({ "minimap" })
		hideUI.actionFunction({ "topbar" })
		assert.are.same({ all = false, shown = {}, hidden = { "minimap", "topbar" } }, published())
	end)

	it("shows a hidden component again and publishes nothing once none is hidden", function()
		hideUI.actionFunction({ "minimap", "topbar" })
		showUI.actionFunction({ "minimap" })
		assert.are.same({ all = false, shown = {}, hidden = { "topbar" } }, published())
		showUI.actionFunction({ "topbar" })
		assert.is_nil(published())
	end)

	it("publishes nothing when it shows a component while none is hidden", function()
		showUI.actionFunction({ "minimap" })
		assert.is_nil(published())
	end)

	it("shows single components while the rest stays hidden", function()
		hideUI.actionFunction()
		showUI.actionFunction({ "minimap" })
		showUI.actionFunction({ "buildmenu" })
		assert.are.same({ all = true, shown = { "buildmenu", "minimap" }, hidden = {} }, published())
	end)

	it("hides a shown component again while the rest is hidden", function()
		hideUI.actionFunction()
		showUI.actionFunction({ "minimap", "topbar" })
		hideUI.actionFunction({ "minimap" })
		assert.are.same({ all = true, shown = { "topbar" }, hidden = { "minimap" } }, published())
	end)

	it("keeps components hidden by name when it hides all, and forgets the shown ones", function()
		hideUI.actionFunction({ "intel" })
		hideUI.actionFunction()
		showUI.actionFunction({ "minimap" })
		hideUI.actionFunction()
		assert.are.same({ all = true, shown = {}, hidden = { "intel" } }, published())
	end)

	it("shows everything without a list", function()
		hideUI.actionFunction({ "intel" })
		hideUI.actionFunction()
		showUI.actionFunction()
		assert.is_nil(published())
	end)
end)
