local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Map Edge Extension", function()
	---@type any, any, any, any
	local widget, inView, uploads, instances

	before_each(function()
		local noop = function() end
		inView = {}
		uploads, instances = {}, 0
		widget = {}
		local shader = {
			Initialize = function()
				return true
			end,
			Activate = noop,
			Deactivate = noop,
			SetUniform = noop,
		}
		local env = SpecEnv.new({
			widget = widget,
			widgetHandler = { RemoveWidget = noop },
			WG = {},
			BAR = { Lava = { isLavaMap = false } },
			Platform = {},
			GL = { ARRAY_BUFFER = 1, TRIANGLE_STRIP = 2, BACK = 3, LEQUAL = 4 },
			Game = { mapSizeX = 4096, mapSizeZ = 2048 },
			gl = setmetatable({
				LuaShader = setmetatable({
					GetEngineUniformBufferDefs = function()
						return ""
					end,
				}, {
					__call = function()
						return shader
					end,
				}),
				GetMapRendering = function()
					return false
				end,
				GetVAO = function()
					return {
						AttachInstanceBuffer = noop,
						DrawArrays = function(_, _, _, _, count)
							instances = count
						end,
					}
				end,
				GetVBO = function()
					return {
						Define = noop,
						Upload = function(_, data)
							uploads[#uploads + 1] = data
						end,
					}
				end,
			}, {
				__index = function()
					return noop
				end,
			}),
			Spring = {
				SendCommands = noop,
				GetGroundExtremes = function()
					return 0, 100
				end,
				IsAABBInView = function(x1, _, z1, x2, _, z2)
					-- the side the area lies on
					local x = (x1 + x2) / 2
					local z = (z1 + z2) / 2
					local side = (z < 0 and "T" or z > 2048 and "B" or "M")
						.. (x < 0 and "L" or x > 4096 and "R" or "M")
					return inView[side] or false
				end,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/map_edge_extension2.lua")
		widget:Initialize()
	end)

	it("shows a mirror that comes into view", function()
		inView.ML = true
		widget:DrawWorldPreUnit()
		assert.are.same({ { 1, 0, -1, 0 } }, uploads)
		assert.are.equal(1, instances)

		inView.TL = true
		widget:DrawWorldPreUnit()
		assert.are.same({ 1, 1, -1, -1, 1, 0, -1, 0 }, uploads[2])
		assert.are.equal(2, instances)
	end)

	it("does not upload an unchanged set of mirrors again", function()
		inView.TM, inView.BM, inView.TR, inView.MR, inView.BL = true, true, true, true, true
		widget:DrawWorldPreUnit()
		assert.are.same({ 1, 1, -1, 1, 0, 1, 0, -1, 0, 1, 0, 1, 1, 1, 1, -1, 1, 0, 1, 0 }, uploads[1])
		widget:DrawWorldPreUnit()
		assert.are.equal(1, #uploads)
	end)
end)
