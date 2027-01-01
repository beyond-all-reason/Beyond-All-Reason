local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Area Command Preview", function()
	it("uses the configured RGB even when command queue lines are invisible", function()
		local fill
		local function noop() end
		local env = SpecEnv.new({
			widget = {},
			Script = {
				GetCallInList = function()
					return { DrawAreaCommandDrag = true }
				end,
			},
			GL = {},
			gl = {
				PushAttrib = noop,
				PopAttrib = noop,
				Texture = noop,
				Fog = noop,
				DepthTest = noop,
				Blending = noop,
				BeginEnd = noop,
				Color = function(...)
					fill = { ... }
				end,
			},
		})
		env.require = function(path)
			return SpecEnv.include(env, path .. ".lua")
		end
		SpecEnv.include(env, "luaui/Widgets/gui_area_command_preview.lua")

		env.widget:DrawAreaCommandDrag(40, 10, 0, 20, 50, false, 0, 0.3, 0.8, 0)
		assert.same({ 0, 0.3, 0.8, 0.25 }, fill)
	end)
end)
