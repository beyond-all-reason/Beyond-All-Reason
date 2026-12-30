local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local PARTICLE_STEPS = 14

local function loadSnow(config)
	local state = { lists = 0, listCount = 0, called = {}, clock = 0, actions = {} }
	local env = SpecEnv.new({
		widget = {},
		WG = {},
		GL = {},
		snowMaps = {},
		snowKeywords = { "snow" },
		require = function() end,
		Game = { mapName = "Snow Test" },
		gl = setmetatable({
			GetViewSizes = function()
				return 100, 100
			end,
			CreateShader = function() end,
			CreateList = function()
				state.lists = state.lists + 1
				state.listCount = state.listCount + 1
				return state.lists
			end,
			DeleteList = function(list)
				assert.is_not_nil(list)
				state.listCount = state.listCount - 1
			end,
			LuaShader = function()
				return setmetatable({
					Initialize = function()
						return true
					end,
				}, {
					__index = function()
						return function() end
					end,
				})
			end,
		}, {
			__index = function()
				return function() end
			end,
		}),
		os = {
			clock = function()
				return state.clock
			end,
		},
		Spring = {
			Echo = function() end,
			GetTimer = function()
				return 0
			end,
			DiffTimers = function()
				return 0
			end,
			GetFPS = function()
				return 60
			end,
			GetWind = function()
				return 1, 0, 1, 1
			end,
			GetGameFrame = function()
				return 500
			end,
			GetViewGeometry = function()
				return 100, 100
			end,
		},
		widgetHandler = {
			AddAction = function(_, name)
				state.actions[name] = true
			end,
			RemoveAction = function(_, name)
				state.actions[name] = nil
			end,
			RemoveWidget = function() end,
		},
	})
	SpecEnv.include(env, "luaui/Widgets/gfx_snow.lua")
	if config then
		env.widget:SetConfigData(config)
	end
	env.widget:Initialize()
	return env.widget, state, env
end

describe("Snow", function()
	it("deletes the lists it replaces", function()
		local widget, state = loadSnow()
		local lists = state.listCount
		assert.is_true(lists > 0)
		widget:ViewResize()
		assert.are.equal(lists, state.listCount)
	end)

	it("leaves nothing behind", function()
		local widget, state, env = loadSnow()
		widget:Shutdown()
		assert.are.equal(0, state.listCount)
		assert.is_nil(env.WG.snow)
		assert.is_nil(next(state.actions))
	end)

	it("restores its particle amount", function()
		local config = loadSnow():GetConfigData()
		config.particleStep = 3
		assert.are.equal(3, loadSnow(config):GetConfigData().particleStep)
	end)

	it("starts with all particles when it may not reduce them", function()
		local config = loadSnow():GetConfigData()
		config.autoReduce = false
		assert.are.equal(PARTICLE_STEPS, loadSnow(config):GetConfigData().particleStep)
	end)
end)
