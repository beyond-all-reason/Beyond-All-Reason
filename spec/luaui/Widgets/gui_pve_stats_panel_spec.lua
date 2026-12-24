local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local PANELS = {
	{
		path = "luaui/Widgets/gui_raptorStatsPanel.lua",
		isRaptors = true,
		event = "RaptorEvent",
		resistance = "queenResistance",
		difficulty = "raptorDifficulty",
		modOptions = { raptor_difficulty = "easy", raptor_queen_count = 1 },
	},
	{
		path = "luaui/Widgets/gui_scavStatsPanel.lua",
		isRaptors = false,
		event = "ScavEvent",
		resistance = "bossResistance",
		difficulty = "scavDifficulty",
		modOptions = { scav_difficulty = "easy", scav_boss_count = 1 },
	},
}

for _, panel in ipairs(PANELS) do
	describe(panel.path, function()
		---@type any, any, any, any, any, any, any
		local viewX, viewY, panelX, panelY, printed, unitDefs, now

		local noop = function() end

		local function load(config)
			local widget = {}
			local font = setmetatable({
				Print = function(_, text)
					printed[#printed + 1] = text
				end,
			}, {
				__index = function()
					return noop
				end,
			})
			local env = SpecEnv.new({
				widget = widget,
				WG = {
					fonts = {
						getFont = function()
							return font
						end,
					},
				},
				BAR = {
					I18N = function(key)
						return key
					end,
					Utilities = {
						Gametype = {
							IsRaptors = function()
								return panel.isRaptors
							end,
							IsScavengers = function()
								return not panel.isRaptors
							end,
						},
					},
				},
				UnitDefs = unitDefs,
				math = {
					clamp = function(value, low, high)
						assert(low <= high, "lower bound is greater than upper bound") -- as the engine does
						return math.min(math.max(value, low), high)
					end,
					round = function(value)
						return value
					end,
				},
				string = { formatTime = tostring },
				require = function()
					return {}
				end,
				gl = setmetatable({
					CreateList = function(draw)
						draw()
						return 1
					end,
					GetViewSizes = function()
						return viewX, viewY
					end,
					Translate = function(x, y)
						panelX, panelY = x, y
					end,
				}, {
					__index = function()
						return noop
					end,
				}),
				Spring = {
					GetViewGeometry = function()
						return viewX, viewY
					end,
					GetModOptions = function()
						return panel.modOptions
					end,
					GetGameRulesParam = function(name)
						return name == panel.difficulty and 1 or 100
					end,
					GetGameSeconds = function()
						return 1000
					end,
					GetTimer = function()
						return now
					end,
					DiffTimers = function(a, b)
						return a - b
					end,
					SendCommands = noop,
				},
			})
			SpecEnv.include(env, panel.path)
			if config then
				widget:SetConfigData(config)
			end
			widget:Initialize()
			widget:GameFrame(30)
			widget:DrawScreen()
			return widget
		end

		local function drag(widget, dx, dy)
			widget:MousePress(panelX + 10, panelY + 10, 1)
			widget:MouseMove(0, 0, dx, dy, 1)
			widget:MouseRelease(0, 0, 1)
			widget:DrawScreen()
		end

		local function resize(widget, x, y)
			viewX, viewY = x, y
			widget:ViewResize()
			widget:DrawScreen()
		end

		before_each(function()
			viewX, viewY, printed, now = 3840, 2160, {}, 0
			unitDefs = { [7] = { translatedHumanName = "Tank" } }
		end)

		it("stays where it was dragged through repeated layout refreshes", function()
			local widget = load()
			drag(widget, -500, -400)
			local x, y = panelX, panelY
			for _ = 1, 20 do
				resize(widget, 3840, 2160)
			end
			assert.are.same({ x, y }, { panelX, panelY })

			resize(widget, 1920, 1080)
			assert.is_true(panelX < 1920 and panelY < 1080)
			resize(widget, 3840, 2160)
			assert.are.same({ x, y }, { panelX, panelY })
		end)

		it("never leaves the screen on the left or the bottom", function()
			local widget = load()
			drag(widget, -9000, -9000)
			assert.are.same({ 0, 0 }, { panelX, panelY })
			resize(widget, 800, 600)
			assert.is_true(panelX >= 0 and panelY >= 0)
		end)

		it("loads in a view smaller than the panel", function()
			viewX, viewY = 8, 8 -- what a headless engine reports
			load()
			assert.are.same({ 0, 0 }, { panelX, panelY })
		end)

		it("restores the dragged position and saves none while never dragged", function()
			local widget = load()
			assert.is_nil(next(widget:GetConfigData()))
			drag(widget, -500, -400)
			local x, y = panelX, panelY
			load(widget:GetConfigData())
			assert.are.same({ x, y }, { panelX, panelY })
		end)

		it("rebuilds a resistance toast in the new language", function()
			local widget = load()
			widget[panel.event](widget, { type = panel.resistance, number = 7 })
			widget:DrawScreen()
			widget:DrawScreen()
			assert.is_truthy(table.concat(printed, "|"):find("Tank", 1, true))

			unitDefs[7].translatedHumanName = "Panzer"
			printed = {}
			widget:LanguageChanged()
			widget:DrawScreen()
			local text = table.concat(printed, "|")
			assert.is_nil(text:find("Tank", 1, true))
			-- in the panel's list and in the toast
			assert.are.equal(2, select(2, text:gsub("Panzer", "")))
		end)
	end)
end
