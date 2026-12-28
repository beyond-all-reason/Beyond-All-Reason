local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Autoquit", function()
	---@type any, any, any, any, any, any
	local widget, handler, now, mouse, quit, callins

	before_each(function()
		now, quit, callins, mouse = 0, false, {}, { 5, 5, false, false, false }
		widget = {}
		handler = {
			RemoveWidgetCallIn = function(_, name)
				callins[name] = false
			end,
			UpdateWidgetCallIn = function(_, name)
				callins[name] = true
			end,
		}
		local env = SpecEnv.new({
			widget = widget,
			widgetHandler = handler,
			BAR = {
				I18N = function(key)
					return key
				end,
			},
			Spring = {
				GetMenuName = function()
					return ""
				end,
				GetTimer = function()
					return now
				end,
				DiffTimers = function(a, b)
					return a - b
				end,
				GetMouseState = function()
					return unpack(mouse)
				end,
				Echo = function() end,
				SendCommands = function(command)
					quit = command == "quitforce"
				end,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/cmd_autoquit.lua")
		widget:Initialize()
	end)

	local function quitsAfter(seconds)
		now = now + seconds
		widget:Update(0)
		return quit
	end

	it("only runs after the game has ended", function()
		assert.same({ Update = false, KeyPress = false, MouseWheel = false }, callins)
		widget:GameOver()
		assert.same({ Update = true, KeyPress = true, MouseWheel = true }, callins)
	end)

	it("quits after 12 seconds without input", function()
		widget:GameOver()
		assert.is_false(quitsAfter(11))
		assert.is_true(quitsAfter(2))
	end)

	for name, act in pairs({
		["a held mouse button"] = function()
			mouse[4] = true
			widget:Update(0)
			mouse[4] = false
		end,
		["a key press"] = function()
			widget:KeyPress()
		end,
		["the mouse wheel"] = function()
			widget:MouseWheel()
		end,
	}) do
		it("waits 60 seconds after " .. name, function()
			widget:GameOver()
			act()
			assert.is_false(quitsAfter(59))
			assert.is_true(quitsAfter(2))
		end)
	end

	it("does not quit while a text input is open", function()
		widget:GameOver()
		handler.textOwner = {}
		assert.is_false(quitsAfter(100))
		handler.textOwner = nil
		assert.is_false(quitsAfter(59))
		assert.is_true(quitsAfter(2))
	end)
end)
