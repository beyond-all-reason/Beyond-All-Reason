local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local function loadRenderer(options)
	options = options or {}
	local state = {
		caches = {},
		draws = {},
		textures = {},
		deleted = {},
		clips = {},
		stencilBinds = {},
		stencilTexture = "stencil:1",
		width = 1919,
		height = 1079,
		framebuffer = "screen",
		nextResource = 0,
		cameraY = 1000,
		cameraDirY = -1,
	}
	local function resource()
		state.nextResource = state.nextResource + 1
		return "resource:" .. state.nextResource
	end
	local function delete(handle)
		if handle then
			assert.is_nil(state.deleted[handle], "Resource deleted twice: " .. handle)
			state.deleted[handle] = true
		end
	end
	local function stencil()
		return state.stencilTexture
	end
	local env
	local luaShader = {
		isDeferredShadingEnabled = true,
		GetAdvShadingActive = function()
			return true
		end,
		CheckShaderUpdates = function(cache)
			state.caches[#state.caches + 1] = cache
			if #state.caches == options.failShaderAt then
				return nil
			end
			local shader = { path = cache.fssrcpath, handle = resource() }
			function shader:Activate()
				state.shader = self
			end
			function shader:Deactivate()
				state.shader = nil
			end
			function shader:ActivateWith(callback, ...)
				self:Activate()
				callback(...)
				self:Deactivate()
			end
			function shader:SetUniform(name, x, y)
				if name == "dir" then
					self.direction = { x, y }
				end
			end
			function shader:SetUniformFloatAlways() end
			function shader:SetUniformFloatArrayAlways() end
			function shader:SetUniformMatrix() end
			function shader:Finalize()
				delete(self.handle)
			end
			return shader
		end,
	}
	local gl = {
		LuaShader = luaShader,
		InstanceVBOTable = {
			MakeTexRectVAO = function()
				local handle = resource()
				return {
					DrawArrays = function()
						state.draws[#state.draws + 1] = {
							path = state.shader.path,
							direction = state.shader.direction,
							framebuffer = state.framebuffer,
						}
						for plane = 0, 2 do
							state.clips[plane] = true
						end
					end,
					Delete = function()
						delete(handle)
					end,
				}
			end,
		},
		CreateTexture = resource,
		CreateFBO = resource,
		IsValidFBO = function()
			return true
		end,
		DeleteTexture = delete,
		DeleteFBO = delete,
		Texture = function(slot, texture)
			assert.is_true(texture ~= nil, "Cannot bind a missing texture")
			state.textures[slot] = texture
			if slot == 7 and texture then
				state.stencilBinds[#state.stencilBinds + 1] = texture
			end
		end,
		RawBindFBO = function(target, _, previous)
			local old = state.framebuffer
			state.framebuffer = target or previous
			return old
		end,
		DepthTest = function(value)
			if type(value) == "boolean" then
				state.depthTest = value
			else
				state.depthFunction = value
			end
		end,
		DepthMask = function(value)
			state.depthWrites = value
		end,
		Blending = function(source, destination)
			state.blending = { source, destination }
		end,
		Clear = function() end,
		ClipDistance = function(plane, enabled)
			state.clips[plane] = enabled
		end,
	}
	env = SpecEnv.new({
		widget = {},
		WG = { unitstencilapi = { GetUnitStencilTexture = stencil } },
		Platform = {
			gpuVendor = options.vendor or "NVIDIA",
			glRenderer = options.renderer or "Test GPU",
			gpuMemorySize = options.memory or 8000000,
			glSupportClipSpaceControl = options.clip,
		},
		GL = { ONE = 1, ONE_MINUS_SRC_ALPHA = 771, LESS = 513 },
		gl = gl,
		Spring = {
			Echo = function() end,
			GetViewGeometry = function()
				return state.width, state.height
			end,
			GetConfigFloat = function(_, default)
				return default
			end,
			GetConfigInt = function(_, default)
				return default
			end,
			GetDrawFrame = function()
				return 1
			end,
			GetCameraPosition = function()
				return 0, state.cameraY, 0
			end,
			GetCameraDirection = function()
				return 0, state.cameraDirY, 0
			end,
			GetCameraFOV = function()
				return 45, 73
			end,
			GetGroundExtremes = function()
				return 0, 100, 0, 200
			end,
		},
		widgetHandler = {
			RemoveWidget = function()
				state.removed = true
				env.widget:Shutdown()
			end,
		},
	})
	if options.noStencil then
		env.WG.unitstencilapi = nil
	end
	SpecEnv.include(env, "luaui/Widgets/gfx_ssao.lua")
	if env.widget.Initialize then
		if options.preset then
			env.widget:SetConfigData({ version = 1, preset = options.preset })
		end
		env.widget:Initialize()
	end
	return env, state
end

describe("SSAO March rendering restoration", function()
	it("restores the original quality settings and defaults when switching presets", function()
		local env = loadRenderer()
		local api = env.WG.ssao
		local expected = {
			{ 24, 2, 2000, 1000, 0.69, 0.25, 2, 1, 0, 1, 0.3 },
			{ 32, 1, 3000, 1500, 0.74, 0.269, 3, 0, 1, 0, 0.2 },
			{ 64, 1, 3600, 2000, 0.71, 0.1, 2.5, 0, 1, 0, 0.2 },
		}
		local occlusionPower = { 3, 3, 2 }
		local names = {
			"SSAO_KERNEL_SIZE",
			"DOWNSAMPLE",
			"SSAO_FADE_DIST_0",
			"SSAO_FADE_DIST_1",
			"SSAO_MIN",
			"BLUR_CLAMP",
			"BLUR_SIGMA",
			"NOFUSE",
			"USE_STENCIL",
			"OFFSET",
			"MINSELFWEIGHT",
		}
		for _, preset in ipairs({ 1, 2, 3, 1, 3, 2 }) do
			api.setPreset(preset)
			local configuration = api.getConfiguration()
			for i, name in ipairs(names) do
				assert.are.equal(expected[preset][i], configuration[name], name)
			end
			assert.are.equal(8, configuration.SSAO_ALPHA_POW)
			assert.are.equal(occlusionPower[preset], configuration.SSAO_OCCLUSION_POWER)
			assert.is_nil(configuration.SSAO_RADIUS_FAR_SCALE)
		end
	end)

	it("draws the separate March fuse, SSAO, blur and texture-blit passes", function()
		for preset = 1, 3 do
			local env, state = loadRenderer({ preset = preset })
			assert.are.equal(4, #state.caches)
			env.widget:DrawWorldPreParticles(true, false, false, false)
			local expected =
				{ "ssao.frag.glsl", "gaussianBlur.frag.glsl", "gaussianBlur.frag.glsl", "texrect_screen.frag.glsl" }
			if preset ~= 1 then
				table.insert(expected, 1, "gbuffFuse.frag.glsl")
			end
			assert.are.equal(#expected, #state.draws)
			for i, path in ipairs(expected) do
				assert.are.equal("LuaUI/Shaders/" .. path, state.draws[i].path)
			end
			assert.are.same({ 1, 0 }, state.draws[#expected - 2].direction)
			assert.are.same({ 0, 1 }, state.draws[#expected - 1].direction)
			assert.are.equal("screen", state.draws[#expected].framebuffer)
			assert.are.equal("screen", state.framebuffer)
			assert.is_false(state.depthWrites)
			assert.is_true(state.depthTest)
			assert.are.equal(env.GL.LESS, state.depthFunction)
			assert.are.same({ env.GL.ONE, env.GL.ONE_MINUS_SRC_ALPHA }, state.blending)
			for plane = 0, 2 do
				assert.is_false(state.clips[plane])
			end
		end
	end)

	it("skips same-size resize rebuilds while applying configurator changes and real resizes", function()
		local env, state = loadRenderer()
		env.widget:ViewResize()
		assert.are.equal(4, #state.caches)
		env.WG.ssao.setParameter("SSAO_RADIUS", 10)
		env.widget:ViewResize()
		env.widget:Update(0)
		assert.are.equal(8, #state.caches)
		assert.are.equal(10, state.caches[6].shaderConfig.SSAO_RADIUS)
		state.width, state.height = 1920, 1080
		env.widget:ViewResize()
		assert.are.equal(12, #state.caches)
		assert.are.equal(1920, state.caches[10].shaderConfig.VSX)
	end)

	it("falls back when the stencil shuts down and uses the replacement API after reload", function()
		local env, state = loadRenderer()
		env.WG.unitstencilapi = nil
		env.widget:DrawWorldPreParticles(true, false, false, false)
		assert.are.equal(8, #state.caches)
		assert.are.equal(0, #state.draws)
		assert.are.equal(0, state.caches[6].shaderConfig.USE_STENCIL)
		assert.are.equal(1, env.WG.ssao.getConfiguration().USE_STENCIL)
		env.widget:DrawWorldPreParticles(true, false, false, false)
		assert.are.equal(5, #state.draws)
		env.WG.unitstencilapi = {
			GetUnitStencilTexture = function()
				return "stencil:replacement"
			end,
		}
		env.widget:DrawWorldPreParticles(true, false, false, false)
		assert.are.equal(12, #state.caches)
		assert.are.equal(5, #state.draws)
		assert.are.equal(1, state.caches[10].shaderConfig.USE_STENCIL)
		env.widget:DrawWorldPreParticles(true, false, false, false)
		assert.are.equal("stencil:replacement", state.stencilBinds[#state.stencilBinds])
	end)

	it("handles a temporarily missing stencil texture before binding it", function()
		local env, state = loadRenderer()
		state.stencilTexture = nil
		env.widget:DrawWorldPreParticles(true, false, false, false)
		assert.are.equal(0, #state.draws)
		assert.are.equal(0, state.caches[6].shaderConfig.USE_STENCIL)
		env.widget:DrawWorldPreParticles(true, false, false, false)
		state.stencilTexture = "stencil:restored"
		env.widget:DrawWorldPreParticles(true, false, false, false)
		assert.are.equal(1, state.caches[10].shaderConfig.USE_STENCIL)
		env.widget:DrawWorldPreParticles(true, false, false, false)
		assert.are.equal("stencil:restored", state.stencilBinds[#state.stencilBinds])
		env.widget:Shutdown()
		env.widget:Shutdown()
	end)

	it("skips every pass while all units are past the fade distance", function()
		-- medium fades out at 3000, above the 200 high ground plus 600 of room for units
		local env, state = loadRenderer({ preset = 2 })
		local function drawsAt(cameraY, cameraDirY)
			state.cameraY, state.cameraDirY = cameraY, cameraDirY
			state.draws = {}
			env.widget:DrawWorldPreParticles(true, false, false, false)
			return #state.draws > 0
		end
		assert.is_true(drawsAt(3790, -1))
		assert.is_false(drawsAt(3810, -1))
		-- tilted, the bottom of the screen comes closer: at 45 degrees up to 1.31 elmo of drop per elmo of depth
		assert.is_true(drawsAt(3810, -0.7071))
		assert.is_true(drawsAt(4700, -0.7071))
		assert.is_false(drawsAt(4750, -0.7071))
		-- a debug view keeps showing
		env.WG.ssao.setParameter("DEBUG_BLUR", 1)
		env.widget:Update(0)
		assert.is_true(drawsAt(9000, -1))
	end)

	it("allows Intel Arc without restoring the stronger April AO parameters", function()
		local env = loadRenderer({ vendor = "Intel", renderer = "Intel(R) Arc(TM) A770 Graphics" })
		assert.are.equal(8, env.WG.ssao.getStrength())
		assert.are.equal(3, env.WG.ssao.getConfiguration().SSAO_OCCLUSION_POWER)
		local unsupported = loadRenderer({ vendor = "Intel", renderer = "Intel HD Graphics" })
		assert.is_nil(unsupported.widget.Initialize)
		local lowMemory = loadRenderer({ vendor = "Intel", renderer = "Intel Arc", memory = 512000 })
		assert.is_nil(lowMemory.widget.Initialize)
	end)

	it("cleans up a partial shader initialization without drawing", function()
		local env, state = loadRenderer({ failShaderAt = 2 })
		assert.is_true(state.removed)
		env.widget:DrawWorldPreParticles(true, false, false, false)
		assert.are.equal(0, #state.draws)
	end)
end)
