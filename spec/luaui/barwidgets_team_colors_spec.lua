-- The widget handler: widget:TeamColorsChanged (from a gadget's Script.LuaUI call or a widget's
-- Spring.SetTeamColor), the config file, and widgets that raise errors.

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

-- An io and os over a table of path -> text. As on Windows, a rename fails while the target exists.
local function fakeDisk(files)
	local disk = { full = false }
	disk.io = {
		open = function(path, mode)
			if mode == "rb" then
				if not files[path] then
					return nil, path .. ": No such file or directory", 2
				end
				return {
					read = function()
						return files[path]
					end,
					close = noop,
				}
			end
			files[path] = ""
			return {
				write = function(_, text)
					files[path] = disk.full and text:sub(1, 20) or text
					return not disk.full or nil
				end,
				close = function()
					return true
				end,
			}
		end,
	}
	disk.os = {
		remove = function(path)
			local existed = files[path] ~= nil
			files[path] = nil
			return existed or nil
		end,
		rename = function(from, to)
			if not files[from] or files[to] then
				return nil
			end
			files[from], files[to] = nil, files[from]
			return true
		end,
	}
	return disk
end

-- Runs the widget handler with the probe as its only widget, or with `sources` (path -> text) over `files`.
local function loadHandler(sources, files)
	sources = sources or { [PROBE_PATH] = PROBE_SOURCE }
	local paths = {}
	for path in pairs(sources) do
		paths[#paths + 1] = path
	end
	local disk = fakeDisk(files or {})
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
				return folder == "LuaUI/Widgets/" and paths or {}
			end,
			LoadFile = function(path)
				return sources[path]
			end,
			SubDirs = function()
				return {}
			end,
		},
		io = disk.io,
		-- LuaUI's own takes the chunk's environment as well.
		loadstring = function(text, name, chunkEnv)
			local chunk, err = loadstring(text, name)
			return chunk and setfenv(chunk, chunkEnv or _G), err
		end,
		os = disk.os,
		tracy = { ZoneBeginN = noop, ZoneEnd = noop },
	})
	SpecEnv.include(env, "luaui/utils.lua")

	return SpecEnv.include(env, HANDLER_PATH), env, disk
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

local CONFIG = "LuaUI/Config/BYAR.lua"
local BACKUP = CONFIG .. ".bak"
local TEMP = CONFIG .. ".tmp"

-- A widget that saves `WG.<name>` and puts what it loads in there.
local function keeper(name, body)
	return ([[
function widget:GetInfo()
	return { name = "%s", layer = 0, enabled = true }
end
local value
function widget:SetConfigData(data)
	value = data.value
end
function widget:GetConfigData()
	return { value = value }
end
function widget:Initialize()
	WG.%s = { value = value, set = function(v) value = v end }
end
]]):format(name, name) .. (body or "")
end

local function saved(text)
	return setfenv(assert(loadstring(text)), {})()
end

describe("the widget config file", function()
	local sources = { ["LuaUI/Widgets/keeper.lua"] = keeper("Keeper") }

	it("loads infinity without any globals, and as older versions wrote it", function()
		local files = {
			[CONFIG] = "return { data = { Keeper = { value = { math.huge, -math.huge, -nan, [inf] = 1 } } } }",
		}
		local handler = loadHandler(sources, files)
		assert.equal(math.huge, handler.WG.Keeper.value[1])

		handler:SaveConfigData()
		local value = saved(files[CONFIG]).data.Keeper.value
		assert.equal(math.huge, value[1])
		assert.equal(-math.huge, value[2])
		assert.is_nil(value[3])
		assert.equal(1, value[math.huge])
	end)

	it("keeps the file that loaded as the backup, and loads that when the config is broken", function()
		local files = { [CONFIG] = "return { data = { Keeper = { value = 1 } } }" }
		local handler = loadHandler(sources, files)
		handler.WG.Keeper.set(2)
		handler:SaveConfigData()
		assert.equal(2, saved(files[CONFIG]).data.Keeper.value)
		assert.equal(1, saved(files[BACKUP]).data.Keeper.value)
		assert.is_nil(files[TEMP])

		for _, broken in ipairs({ "", "return { data = {", "return { data = -missing }" }) do
			files[CONFIG] = broken
			assert.equal(1, loadHandler(sources, files).WG.Keeper.value)
			assert.equal(1, saved(files[CONFIG]).data.Keeper.value)
			assert.equal(1, saved(files[BACKUP]).data.Keeper.value)
		end
	end)

	it("finishes a swap that was cut off, and starts over when the player removed the file", function()
		local files = { [TEMP] = "return { data = { Keeper = { value = 3 } } }", [BACKUP] = "return {}" }
		assert.equal(3, loadHandler(sources, files).WG.Keeper.value)

		files = { [BACKUP] = "return { data = { Keeper = { value = 4 } } }" }
		assert.is_nil(loadHandler(sources, files).WG.Keeper.value)
	end)

	it("survives a full disk", function()
		local files = { [CONFIG] = "return { data = { Keeper = { value = 1 } } }" }
		local handler, _, disk = loadHandler(sources, files)
		disk.full = true
		handler.WG.Keeper.set(2)
		handler:SaveConfigData()
		assert.equal(1, saved(files[CONFIG]).data.Keeper.value)
		assert.is_nil(files[TEMP])
	end)

	it("stays reset after a factory reset", function()
		local files = { [CONFIG] = "return { data = { Keeper = { value = 1 } } }" }
		local handler = loadHandler(sources, files)
		handler.__blankOutConfig = true
		handler:Shutdown()
		assert.is_nil(files[BACKUP])

		files[CONFIG] = "" -- even when the file breaks right after
		assert.is_nil(loadHandler(sources, files).WG.Keeper.value)
	end)
end)

describe("a widget whose config call-ins fail", function()
	it("does not stop the others from loading and saving, and keeps what it had saved", function()
		local files = {
			[CONFIG] = "return { data = { Bad = { value = 1 }, Loop = { value = 1 }, Keeper = { value = 1 } } }",
		}
		local handler = loadHandler({
			["LuaUI/Widgets/keeper.lua"] = keeper("Keeper"),
			["LuaUI/Widgets/loop.lua"] = keeper(
				"Loop",
				"function widget:GetConfigData() local t = {} t.t = t return t end"
			),
			["LuaUI/Widgets/bad.lua"] = keeper(
				"Bad",
				"function widget:SetConfigData() error('set') end function widget:GetConfigData() error('get') end"
			),
		}, files)
		assert.is_truthy(handler:FindWidget("Bad"))

		handler.WG.Keeper.set(2)
		handler:SaveConfigData()
		local data = saved(files[CONFIG]).data
		assert.equal(2, data.Keeper.value)
		assert.equal(1, data.Loop.value)
		assert.equal(1, data.Bad.value)
		assert.equal(2, #handler.errorLog["bad.lua"].entries)

		handler:DisableWidgetRaw("Bad")
		assert.is_nil(handler:FindWidget("Bad"))
		assert.equal(1, handler.configData.Bad.value)
	end)
end)

describe("a call-in assigned after load", function()
	it("is wrapped once per function, and an error removes only its widget", function()
		local handler = loadHandler({
			["LuaUI/Widgets/late.lua"] = [[
function widget:GetInfo()
	return { name = "Late", layer = 0, enabled = true }
end
local function first()
	if WG.fail then
		error("late")
	end
end
local function toggle(func)
	widget.GameFrame = func
	widgetHandler:UpdateCallIn("GameFrame")
end
WG.late = { widget = widget, first = first, toggle = toggle }
]],
			["LuaUI/Widgets/later.lua"] = [[
function widget:GetInfo()
	return { name = "Later", layer = 1, enabled = true }
end
WG.frames = 0
function widget:GameFrame()
	WG.frames = WG.frames + 1
end
]],
		})
		local late = handler.WG.late
		local function toggle(func)
			late.toggle(func)
			handler:PerformReorders()
			return late.widget.GameFrame
		end

		local wrapped = toggle(late.first)
		assert.not_equal(late.first, wrapped)
		assert.is_nil(toggle(nil))
		assert.equal(wrapped, toggle(late.first))
		assert.equal(wrapped, toggle(wrapped))

		handler.WG.fail = true
		handler:GameFrame(1)
		handler:PerformReorders()
		assert.is_nil(handler:FindWidget("Late"))
		assert.equal(1, handler.WG.frames)
	end)
end)
