-- The LuaUI action handler (luaui/actions.lua): which of a key press's bound actions a handler took.

local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("luaui actions", function()
	local actionHandler ---@type table
	local widget = { whInfo = { layer = 0 } }

	local function bound(...)
		local actions = {}
		for i, line in ipairs({ ... }) do
			local command, extra = line:match("^(%S+)%s*(.*)$")
			actions[i] = { command = command, extra = extra, boundWith = "a" }
		end
		return actions
	end

	before_each(function()
		actionHandler = SpecEnv.include(SpecEnv.new({}), "luaui/actions.lua")
	end)

	it("returns the action whose handler took the key press", function()
		actionHandler:AddAction(widget, "gridmenu_key", function()
			return false
		end, nil, "p")
		actionHandler:AddAction(widget, "selectbox", function()
			return true
		end, nil, "p")
		local actions = bound("gridmenu_key 2 1", "selectbox", "attack")

		local taken, action = actionHandler:KeyAction(true, 97, nil, false, 4, actions)

		assert.is_true(taken)
		assert.are.equal(actions[2], action)
	end)

	it("passes a key press over the handlers of a muted widget, and on to the next action", function()
		local hiddenPanel = { whInfo = { layer = 0 } }
		local ran = {}
		actionHandler:AddAction(hiddenPanel, "gridmenu_key", function()
			ran[#ran + 1] = "gridmenu_key"
			return true
		end, nil, "p")
		actionHandler:AddAction(widget, "selectbox", function()
			ran[#ran + 1] = "selectbox"
			return true
		end, nil, "p")
		local actions = bound("gridmenu_key 2 1", "selectbox")
		actionHandler.mutedWidgets = { [hiddenPanel] = true }

		local taken, action = actionHandler:KeyAction(true, 97, nil, false, 4, actions)

		assert.is_true(taken)
		assert.are.equal(actions[2], action)
		assert.are.same({ "selectbox" }, ran)
	end)

	it("still gives a muted widget its key release and its typed command", function()
		local hiddenPanel = { whInfo = { layer = 0 } }
		local ran = {}
		actionHandler:AddAction(hiddenPanel, "peek", function(_, _, _, _, _, release)
			ran[#ran + 1] = release and "release" or "text"
			return true
		end, nil, "rt")
		actionHandler.mutedWidgets = { [hiddenPanel] = true }

		actionHandler:KeyAction(false, 97, nil, false, 4, bound("peek"))
		actionHandler:TextAction("peek")

		assert.are.same({ "release", "text" }, ran)
	end)

	it("returns no action when no handler took the key press", function()
		actionHandler:AddAction(widget, "gridmenu_key", function()
			return false
		end, nil, "p")

		local taken, action = actionHandler:KeyAction(true, 97, nil, false, 4, bound("gridmenu_key 2 1", "attack"))

		assert.is_false(taken)
		assert.is_nil(action)
	end)

	it("adds an action whose handler ran and left the key to the others", function()
		local ran = {}
		actionHandler:AddAction(widget, "gridmenu_next_page", function()
			ran[#ran + 1] = "gridmenu_next_page"
			return false, true
		end, nil, "p")
		actionHandler:AddAction(widget, "onoff", function()
			ran[#ran + 1] = "onoff"
			return true
		end, nil, "p")
		local actions = bound("gridmenu_next_page", "onoff")
		local shared = {}

		local taken, action = actionHandler:KeyAction(true, 98, nil, false, 5, actions, shared)

		assert.is_true(taken)
		assert.are.equal(actions[2], action)
		assert.are.same({ "gridmenu_next_page", "onoff" }, ran)
		assert.are.same({ actions[1] }, shared)
	end)

	it("adds the press's held actions, the ones with a release handler, and leaves the key to the others", function()
		local ran = {}
		actionHandler:AddAction(widget, "unit_stats", function()
			ran[#ran + 1] = "unit_stats"
		end, nil, "p")
		actionHandler:AddAction(widget, "unit_stats", function() end, nil, "r")
		actionHandler:AddAction(widget, "gridmenu_key", function()
			ran[#ran + 1] = "gridmenu_key"
		end, nil, "p")
		local actions = bound("unit_stats", "gridmenu_key 2 1", "attack")
		local held = {}

		local taken = actionHandler:KeyAction(true, 32, nil, false, 44, actions, held)

		assert.is_false(taken)
		assert.are.same({ "unit_stats", "gridmenu_key" }, ran)
		assert.are.same({ actions[1] }, held)
	end)

	it("adds no held action a handler took the key for", function()
		actionHandler:AddAction(widget, "drawinmap", function()
			return true
		end, nil, "p")
		actionHandler:AddAction(widget, "drawinmap", function() end, nil, "r")
		local held = {}

		local taken = actionHandler:KeyAction(true, 96, nil, false, 53, bound("drawinmap"), held)

		assert.is_true(taken)
		assert.are.same({}, held)
	end)
end)
