-- widget:TeamColorsChanged, from a gadget's Script.LuaUI call or a widget's Spring.SetTeamColor to the widgets.

local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local HANDLER_PATH = "luaui/barwidgets.lua"
local PROBE_PATH = "LuaUI/Widgets/probe.lua"
local PROBE_SOURCE = [[
function widget:GetInfo()
	return { name = "Probe", layer = 0, enabled = true }
end
WG.heard = 0
WG.recolor = Spring.SetTeamColor
function widget:TeamColorsChanged()
	WG.heard = WG.heard + 1
end
]]

local function noop() end

-- Runs the widget handler with the probe as its only widget.
local function loadHandler()
	local colors = { [0] = { 1, 0, 0 } }

	-- The handler copies Spring with pairs, so every function it names has to be a real field.
	local spring = {}
	for name in VFS.LoadFile(HANDLER_PATH):gmatch("Spring%.(%a+)") do
		spring[name] = noop
	end
	spring.GetModOptions = function()
		return { teamcolors_anonymous_mode = "disabled" }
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
	spring.GetTeamColor = function(teamID)
		return unpack(colors[teamID])
	end
	spring.SetTeamColor = function(teamID, r, g, b)
		colors[teamID] = { r, g, b }
	end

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
			DirList = function(folder)
				return folder == "LuaUI/Widgets/" and { PROBE_PATH } or {}
			end,
			LoadFile = function()
				return PROBE_SOURCE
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

	return SpecEnv.include(env, HANDLER_PATH), env
end

describe("widget:TeamColorsChanged", function()
	it("reaches the widgets once, on the Update after the gadget's call", function()
		local handler, env = loadHandler()

		env.TeamColorsChanged()
		env.TeamColorsChanged()
		assert.equal(0, handler.WG.heard)

		handler:Update()
		handler:Update()
		assert.equal(1, handler.WG.heard)
	end)

	it("follows a widget's SetTeamColor that changes the color", function()
		local handler = loadHandler()

		handler.WG.recolor(0, 1, 0, 0)
		handler:Update()
		assert.equal(0, handler.WG.heard)

		handler.WG.recolor(0, 0, 1, 0)
		handler:Update()
		assert.equal(1, handler.WG.heard)
	end)
end)
