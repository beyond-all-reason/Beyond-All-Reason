local SpecEnv = VFS.Include("spec/support/spec_env.lua")

-- Answers any call with a number, which is what the engine getters used here return.
local engine = {
	__index = function()
		return function()
			return 1
		end
	end,
}

local GAME_WIDGETS = {
	"FlowUI",
	"Language",
	"Infolos API",
	"Mex Snap",
	"Pregame UI",
	"Pregame Queue",
	"Screen Mode/Resolution Switcher",
	"DrawUnitShape GL4",
	"HighlightUnit API GL4",
}

-- Runs initialize with that order list and hands back what it switched on.
local function started(orderList, replacedList, configData)
	local enabled = {}
	local env = SpecEnv.new({
		includes = {
			["luaui/Include/options/hardware.lua"] = { gpuMem = 8000, gpu = {} },
		},
		BAR = {
			I18N = function(key)
				return key
			end,
			Utilities = {
				Gametype = {
					IsSinglePlayer = function()
						return false
					end,
				},
			},
		},
		Game = { mapName = "spec" },
		Spring = {
			GetViewGeometry = function()
				return 1920, 1080
			end,
			GetConfigString = function(_, default)
				return default
			end,
			GetConfigInt = function(_, default)
				return default
			end,
			GetGameFrame = function()
				return 1
			end,
			GetGroundExtremes = function()
				return 0, 100, 0
			end,
			SendCommands = function() end,
			SetConfigInt = function() end,
			SetConfigFloat = function() end,
			SetConfigString = function() end,
			Echo = function() end,
		},
		VFS = {
			LoadFile = function()
				return "[game] {}"
			end,
		},
		WG = {},
		gl = setmetatable({}, engine),
		io = {
			open = function() end,
		},
		math = {
			round = function(x)
				return math.floor(x + 0.5)
			end,
		},
		widgetHandler = {
			orderList = orderList,
			replacedList = replacedList or {},
			actionHandler = { AddAction = function() end },
			IsWidgetKnown = function()
				return false
			end,
			EnableWidget = function(_, name)
				enabled[#enabled + 1] = name
			end,
		},
	})
	setmetatable(env.Spring, engine)

	local upkeep = SpecEnv.include(env, "luaui/Include/options/upkeep.lua")
	upkeep.setConfigData(configData or { version = math.huge, firsttimesetupDone = true })
	upkeep.initialize({})

	return enabled
end

local function orders(value, without)
	local list = {}
	for _, name in ipairs(GAME_WIDGETS) do
		if name ~= without then
			list[name] = value
		end
	end

	return list
end

describe("options upkeep at start", function()
	it("switches the widgets the game needs back on", function()
		assert.are.same(GAME_WIDGETS, started(orders(0)))
	end)

	it("leaves the ones that are on alone", function()
		assert.are.same({}, started(orders(12)))
	end)

	it("starts without the ones that are gone", function()
		assert.are.same({}, started({}))
		assert.are.same({}, started({}, nil, { firsttimesetupDone = true }))

		for _, gone in ipairs(GAME_WIDGETS) do
			assert.are.equal(#GAME_WIDGETS - 1, #started(orders(0, gone)), gone)
		end
	end)

	it("leaves the pregame interface off while another widget takes its place", function()
		local enabled = started(orders(0), { ["Pregame UI"] = "Another" })

		assert.are.equal(#GAME_WIDGETS - 1, #enabled)
		assert.is_false(table.contains(enabled, "Pregame UI"))
	end)

	it("switches the defence ranges on for a config of an older version only", function()
		assert.are.same(
			{ "Defense Range GL4" },
			started({ ["Defense Range GL4"] = 0 }, nil, { version = 1, firsttimesetupDone = true })
		)
		assert.are.same({}, started({ ["Defense Range GL4"] = 0 }))
	end)
end)
