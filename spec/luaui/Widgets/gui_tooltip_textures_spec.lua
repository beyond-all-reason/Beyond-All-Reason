local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Tooltip textures", function()
	---@type any, any, any, any
	local widget, WG, alive, created

	local noop = function() end

	before_each(function()
		widget, alive, created = {}, 0, 0
		local font = {
			GetTextWidth = function(_, text)
				return #text
			end,
		}
		WG = {
			fonts = {
				getFont = function()
					return font, 16
				end,
			},
			FlowUI = { elementPadding = 6, Draw = {} },
		}
		local env = SpecEnv.new({
			widget = widget,
			widgetHandler = {
				IsModalActive = function()
					return false
				end,
			},
			Spring = {
				GetViewGeometry = function()
					return 1920, 1080
				end,
				GetMouseState = function()
					return 120, 120
				end,
				GetConfigFloat = function(_, default)
					return default
				end,
			},
			GL = {},
			gl = {
				CreateTexture = function()
					alive, created = alive + 1, created + 1
					return {}
				end,
				DeleteTexture = function(texture)
					assert.is_nil(texture.deleted)
					texture.deleted = true
					alive = alive - 1
				end,
				R2tHelper = { RenderToTexture = noop, BlendTexRect = noop },
			},
			WG = WG,
		})
		SpecEnv.include(env, "luaui/Widgets/gui_tooltip.lua")
		widget:Initialize()
	end)

	local function show(length)
		WG.tooltip.ShowTooltip("test", ("x"):rep(length), 200, 200)
		widget:DrawScreen()
	end

	it("keeps few textures however many sizes were shown", function()
		for length = 1, 100 do
			show(length)
		end
		assert.is_true(created >= 200)
		assert.is_true(alive <= 10) -- 8 kept, 2 in use
	end)

	it("reuses a texture of the same size", function()
		show(10)
		show(20)
		assert.equal(4, created)
		show(10)
		assert.equal(4, created)
	end)

	it("frees all of them on a resize and on shutdown", function()
		show(10)
		show(20)
		widget:ViewResize()
		assert.equal(0, alive)
		show(30)
		widget:Shutdown()
		assert.equal(0, alive)
	end)
end)
