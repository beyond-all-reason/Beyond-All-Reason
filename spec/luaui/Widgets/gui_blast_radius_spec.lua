local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local WIDGET_PATH = "luaui/Widgets/gui_blast_radius.lua"

describe("luaui.Widgets.gui_blast_radius", function()
	---@type any, any, any, any, any, any
	local env, widget, printed, circleColors, language, seconds

	before_each(function()
		printed, circleColors, language, seconds = {}, {}, "en", 0
		local noop = function() end
		local matrices, buffered = { 0 }, {}
		local color
		local font = {
			SetTextColor = noop,
			Begin = noop,
			Print = function(_, text)
				buffered[#buffered + 1] = text
			end,
			-- like the engine: buffered text is placed by the matrix current at End
			End = function()
				for i = 1, #buffered do
					printed[#printed + 1] = { text = buffered[i], x = matrices[#matrices] }
					buffered[i] = nil
				end
			end,
		}
		env = SpecEnv.new({
			BAR = {
				I18N = function(key)
					return language .. ":" .. key:match("[^.]+$")
				end,
			},
			WG = {
				fonts = {
					getFont = function()
						return font
					end,
				},
			},
			UnitDefs = { [1] = { deathExplosion = "small", selfDExplosion = "big" } },
			WeaponDefNames = { small = { id = 1 }, big = { id = 2 } },
			WeaponDefs = {
				[1] = { damageAreaOfEffect = 160, damages = { [0] = 10 } },
				[2] = { damageAreaOfEffect = 300, damages = { [0] = 20 } },
			},
			Spring = {
				GetKeyCode = function()
					return 120
				end,
				GetKeyState = function()
					return true
				end,
				GetModKeyState = function()
					return false, false, true, false
				end,
				GetSelectedUnits = function()
					return { 7 }
				end,
				GetUnitDefID = function()
					return 1
				end,
				GetUnitPosition = function()
					return 1000, 0, 1000
				end,
				GetGameSeconds = function()
					return seconds
				end,
				GetActiveCommand = noop,
				IsSphereInView = function()
					return true
				end,
				GetGroundHeight = function()
					return 0
				end,
			},
			gl = {
				Color = function(_, green)
					color = green
				end,
				DrawGroundCircle = function(_, _, _, radius)
					circleColors[radius] = color
				end,
				PushMatrix = function()
					matrices[#matrices + 1] = matrices[#matrices]
				end,
				PopMatrix = function()
					matrices[#matrices] = nil
				end,
				Translate = function(x)
					matrices[#matrices] = matrices[#matrices] + x
				end,
				Billboard = noop,
				LineWidth = noop,
				DepthTest = noop,
				Texture = noop,
			},
		})
		env.widget = {}
		SpecEnv.include(env, WIDGET_PATH)
		widget = env.widget
		widget:Initialize()
	end)

	it("places both labels beside the unit, in the current language", function()
		widget:DrawWorld()
		assert.are.same({ { text = "en:selfDestruct", x = 800 }, { text = "en:explode", x = 900 } }, printed)

		printed, language = {}, "fr"
		widget:LanguageChanged()
		widget:DrawWorld()
		assert.are.equal("fr:selfDestruct", printed[1].text)
	end)

	it("cycles the death explosion circle all the way to yellow", function()
		local brightest = 0
		for _ = 1, 20 do
			widget:DrawWorld()
			brightest = math.max(brightest, circleColors[160])
			seconds = seconds + 0.1
		end
		assert.are.equal(1, brightest)
	end)
end)
