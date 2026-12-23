local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Map Blockout", function()
	---@type any, any, any, any, any, any, any
	local widget, env, callins, drawFrame, submits, created, deleted

	-- one draw frame; read: something asks for the depth after the layers are drawn, as the fog does
	local function draw(read)
		drawFrame = drawFrame + 1
		submits = 0
		if callins.DrawWorldPreUnit ~= false then
			widget:DrawWorldPreUnit()
		end
		return read and env.WG.Blockout.getDepthTexture() or nil
	end

	before_each(function()
		local noop = function() end
		callins, drawFrame, submits, created, deleted = {}, 0, 0, 0, 0
		widget = {}
		local featureDef = {
			id = 7,
			name = "ring",
			customParams = { blockout = "1" },
			model = { textures = { tex1 = "a.dds" } },
		}
		local vbo = { ModelsVBO = noop }
		env = SpecEnv.new({
			widget = widget,
			widgetHandler = {
				RemoveWidget = noop,
				RemoveCallIn = function(_, name)
					callins[name] = false
				end,
				UpdateCallIn = function(_, name)
					callins[name] = true
				end,
			},
			WG = {},
			Engine = { FeatureSupport = {} },
			FeatureDefs = { [7] = featureDef },
			FeatureDefNames = { ring = featureDef },
			Game = { mapSizeX = 4096, mapSizeZ = 4096 },
			GL = {},
			gl = setmetatable({
				LuaShader = setmetatable({
					GetEngineUniformBufferDefs = function()
						return ""
					end,
					GetQuaternionDefs = function()
						return ""
					end,
					CreateShaderDefinesString = function()
						return ""
					end,
				}, {
					__call = function()
						return {
							Initialize = function()
								return true
							end,
							Activate = noop,
							Deactivate = noop,
							SetUniformFloat = noop,
						}
					end,
				}),
				InstanceVBOIdTable = {
					makeInstanceVBOTable = function()
						return { usedElements = 0, instanceIDtoIndex = {} }
					end,
					makeVAOandAttach = function()
						return {
							Submit = function()
								submits = submits + 1
							end,
						}
					end,
					pushDefElement = function(t, _, id)
						t.usedElements = t.usedElements + 1
						t.instanceIDtoIndex[id] = t.usedElements
					end,
					popDefElement = function(t, id)
						t.usedElements = t.usedElements - 1
						t.instanceIDtoIndex[id] = nil
					end,
					flushDefElements = noop,
				},
				GetVBO = function()
					return vbo
				end,
				CreateTexture = function(w)
					created = created + 1
					return "tex" .. w
				end,
				DeleteTexture = function()
					deleted = deleted + 1
				end,
				CreateFBO = function()
					return {}
				end,
				IsValidFBO = function()
					return true
				end,
				ActiveFBO = function(_, fn)
					fn()
				end,
			}, {
				__index = function()
					return noop
				end,
			}),
			Spring = {
				GetViewGeometry = function()
					return 1920, 1080, 0, 0
				end,
				GetDrawFrame = function()
					return drawFrame, 0
				end,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/map_blockout_gl4.lua")
		widget:Initialize()
	end)

	it("draws the layers once while nothing reads their depth", function()
		env.WG.Blockout.setLayer(1, { def = "ring" })
		draw()
		draw()
		assert.are.equal(1, submits)
		assert.are.equal(0, created)
	end)

	it("hands over the depth of the same frame to a reader that asks every frame", function()
		env.WG.Blockout.setLayer(1, { def = "ring" })
		assert.is_nil(draw(true))
		for _ = 1, 100 do
			assert.are.equal("tex1920", draw(true))
			assert.are.equal(2, submits)
		end
		assert.are.equal(2, created)
	end)

	it("releases the depth target once the reader is gone", function()
		env.WG.Blockout.setLayer(1, { def = "ring" })
		draw(true)
		draw(true)
		for _ = 1, 31 do
			draw()
		end
		assert.are.equal(1, submits)
		assert.are.equal(2, deleted)
	end)

	it("has no draw call-in while no layer is set", function()
		draw()
		assert.is_false(callins.DrawWorldPreUnit)
		env.WG.Blockout.setState({ layers = { { def = "ring" } } })
		assert.is_true(callins.DrawWorldPreUnit)
		draw(true)
		assert.are.equal("tex1920", draw(true))
		env.WG.Blockout.setLayer(1, { def = false })
		assert.is_nil(draw(true))
		assert.is_false(callins.DrawWorldPreUnit)
		assert.are.equal(2, deleted)
		env.WG.Blockout.setLayer(3, { def = "ring" })
		assert.is_true(callins.DrawWorldPreUnit)
	end)
end)
