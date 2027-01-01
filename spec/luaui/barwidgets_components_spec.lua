-- widgetHandler:HideComponents and HideAllComponents: which widgets they hide.

local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local HANDLER_PATH = "luaui/barwidgets.lua"
local REASON = "spec"

local function noop() end

local function widgetSource(name, component)
	return ([[
function widget:GetInfo()
	return { name = "%s", layer = 0, enabled = true, component = %s }
end
function widget:DrawScreen() end
]]):format(name, component)
end

local GAME_WIDGETS = {
	["LuaUI/Widgets/minimap.lua"] = widgetSource("Minimap", '"minimap"'),
	["LuaUI/Widgets/topbar.lua"] = widgetSource("Top Bar", '"topbar"'),
	["LuaUI/Widgets/replay.lua"] = widgetSource("Replay buttons", '"replaybuttons"'),
	["LuaUI/Widgets/chat.lua"] = [[
function widget:GetInfo()
	return { name = "Chat", layer = 0, enabled = true, component = "chat", modalExempt = true }
end
function widget:DrawScreen() end
]],
	["LuaUI/Widgets/unnamed.lua"] = widgetSource("Unnamed", "nil"),
}
local USER_WIDGETS = {
	["LuaUI/Widgets/user_panel.lua"] = widgetSource("User Panel", "nil"),
	["LuaUI/Widgets/user_named.lua"] = widgetSource("User Named", '"minimap"'),
	["LuaUI/Widgets/user_number.lua"] = widgetSource("User Number", "5"),
	["LuaUI/Widgets/user_behavior.lua"] = [[
function widget:GetInfo()
	return { name = "User Behavior", layer = 0, enabled = true }
end
]],
}

local function loadHandler()
	-- The handler copies Spring with pairs, so every function it names has to be a real field.
	local spring = {}
	local source = VFS.LoadFile(HANDLER_PATH) ---@as string
	for name in source:gmatch("Spring%.(%a+)") do
		spring[name] = noop
	end
	spring.GetModOptions = function()
		return { allowuserwidgets = true, teamcolors_anonymous_mode = "disabled" }
	end
	spring.GetConfigInt = function(_, default)
		return default
	end
	spring.GetConfigString = spring.GetConfigInt
	spring.GetGameFrame = function()
		return 0
	end
	spring.GetLastUpdateSeconds = spring.GetGameFrame
	spring.GetViewGeometry = function()
		return 1920, 1080, 0, 0
	end

	local vfsRaw = VFS.RAW
	local env = SpecEnv.new({
		LUAUI_DIRNAME = "LuaUI/",
		BAR = { Utilities = { Gametype = { IsSinglePlayer = noop }, GetAccountID = noop } },
		Game = { gameShortName = "BYAR", CustomCommands = {} },
		ConfigLayoutHandler = noop,
		GL = {},
		gl = {},
		Platform = {
			check = function()
				return true
			end,
		},
		Script = {
			GetCallInList = function()
				return {}
			end,
			UpdateCallIn = noop,
		},
		Spring = spring,
		VFS = {
			CalculateHash = function(text)
				return text
			end,
			DirList = function(folder, _, mode)
				if folder ~= "LuaUI/Widgets/" then
					return {}
				end
				return table.sortedKeys(mode == vfsRaw and USER_WIDGETS or GAME_WIDGETS)
			end,
			LoadFile = function(path)
				return GAME_WIDGETS[path] or USER_WIDGETS[path]
			end,
			SubDirs = function()
				return {}
			end,
		},
		io = { open = noop },
		tracy = { ZoneBeginN = noop, ZoneEnd = noop },
	})
	env.table.save = noop
	SpecEnv.include(env, "luaui/utils.lua")

	return SpecEnv.include(env, HANDLER_PATH)
end

describe("widgetHandler components", function()
	local handler ---@type table

	---@return string[] names the widgets that are hidden
	local function hiddenWidgets()
		local names = {}
		for _, widget in ipairs(handler.widgets) do
			if not handler:ModalAllows(widget) then
				names[#names + 1] = widget.whInfo.name
			end
		end
		table.sort(names)
		return names
	end

	before_each(function()
		handler = loadHandler()
	end)

	it("hides only the widgets of the named components", function()
		handler:HideComponents(nil, REASON, { "minimap" })

		assert.are.same({ "Minimap", "User Named" }, hiddenWidgets())
		assert.is_true(handler:IsComponentHidden("minimap"))
		assert.is_false(handler:IsComponentHidden("topbar"))
	end)

	it("hides every component but the kept ones, and the user widgets that draw without one", function()
		handler:HideAllComponents(nil, REASON, { "topbar" })

		assert.are.same({ "Minimap", "User Named", "User Number", "User Panel" }, hiddenWidgets())
	end)

	it("never hides the replay buttons", function()
		handler:HideComponents(nil, REASON, { "replaybuttons" })
		assert.are.same({}, hiddenWidgets())
		assert.is_false(handler:IsComponentHidden("replaybuttons"))
	end)

	it("leaves a modalExempt panel to hide itself", function()
		handler:HideComponents(nil, REASON, { "chat" })
		assert.are.same({}, hiddenWidgets())
		assert.is_true(handler:IsComponentHidden("chat"))
	end)

	it("ends the drag of a panel it hides, and no other", function()
		local minimap = handler:FindWidget("Minimap")
		handler.mouseOwner = minimap
		handler:HideComponents(nil, REASON, { "topbar" })
		assert.are.equal(minimap, handler.mouseOwner)
		handler:HideComponents(nil, REASON, { "minimap" })
		assert.is_nil(handler.mouseOwner)
	end)

	it("shows everything once the reason is released", function()
		handler:HideAllComponents(nil, REASON)
		handler:ShowComponents(REASON)

		assert.are.same({}, hiddenWidgets())
	end)
end)
