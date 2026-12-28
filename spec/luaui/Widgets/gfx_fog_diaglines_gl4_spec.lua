local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local function loadFogLines(strength)
	local state = {
		callins = { GameFrame = true, DrawGenesis = true, DrawWorldPreUnit = true },
		drawMode = "normal",
		passes = {},
		draws = 0,
	}
	local inTexture = false
	local function newShader()
		local uniforms = {}
		return {
			Activate = function() end,
			Deactivate = function() end,
			Finalize = function() end,
			SetUniformFloat = function(_, name, value)
				uniforms[name] = value
				state.blendAlpha = uniforms.blendAlpha or state.blendAlpha
			end,
		}
	end
	local env = SpecEnv.new({
		widget = {},
		WG = {},
		GL = {},
		gl = setmetatable({
			CreateShader = function() end,
			LuaShader = { CheckShaderUpdates = newShader },
			TextureInfo = function()
				return { xsize = 64, ysize = 64 }
			end,
			CreateTexture = function()
				return "coverage"
			end,
			RenderToTexture = function(_, draw)
				inTexture = true
				draw()
				inTexture = false
			end,
			InstanceVBOTable = {
				MakeTexRectVAO = function() end,
				fillVAOSlots = function()
					return {
						DrawArrays = function()
							if inTexture then
								state.passes[#state.passes + 1] = state.blendAlpha
							else
								state.draws = state.draws + 1
							end
						end,
					}
				end,
			},
		}, {
			__index = function()
				return function() end
			end,
		}),
		Spring = {
			GetMapDrawMode = function()
				return state.drawMode
			end,
		},
		widgetHandler = {
			UpdateCallIn = function(_, name)
				state.callins[name] = true
			end,
			RemoveCallIn = function(_, name)
				state.callins[name] = nil
			end,
			RemoveWidget = function() end,
		},
	})
	SpecEnv.include(env, "luaui/Widgets/gfx_fog_diaglines_gl4.lua")
	local widget = env.widget
	widget:SetConfigData({ strength = strength })
	widget:Initialize()

	-- one drawn frame with a sim frame before it, through the registered callins only
	local simFrame = 0
	local function frame()
		simFrame = simFrame + 2
		if state.callins.GameFrame then
			widget:GameFrame(simFrame)
		end
		if state.callins.DrawGenesis then
			widget:DrawGenesis()
		end
		if state.callins.DrawWorldPreUnit then
			widget:DrawWorldPreUnit()
		end
	end
	return env.WG.fogdiaglines, state, frame
end

describe("Fog Diagonal Lines GL4", function()
	it("updates no coverage outside the LOS view", function()
		local _, state, frame = loadFogLines(0.25)
		frame()
		frame()
		assert.are.same({}, state.passes)
		assert.is_nil(state.callins.GameFrame)
		assert.is_nil(state.callins.DrawGenesis)
	end)

	it("replaces the old coverage before it draws again, then blends", function()
		local _, state, frame = loadFogLines(0.25)
		state.drawMode = "los"
		frame()
		assert.are.equal(0, state.draws)
		frame()
		assert.are.same({ 1 }, state.passes)
		assert.are.equal(1, state.draws)
		frame()
		assert.are.same({ 1, 0.18 }, state.passes)

		state.drawMode = "normal"
		frame()
		local passes = #state.passes
		frame()
		assert.are.equal(passes, #state.passes)

		state.drawMode = "los"
		frame()
		frame()
		assert.are.equal(1, state.passes[#state.passes])
	end)

	it("has no callins at strength 0", function()
		local api, state, frame = loadFogLines(0)
		assert.is_nil(next(state.callins))

		state.drawMode = "los"
		api.setStrength(0.5)
		frame()
		frame()
		assert.are.equal(1, state.draws)

		api.setStrength(0)
		assert.is_nil(next(state.callins))
	end)
end)
