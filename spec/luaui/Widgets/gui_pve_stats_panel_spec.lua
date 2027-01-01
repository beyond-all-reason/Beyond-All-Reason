local PveSpawner = VFS.Include("spec/support/pve_spawner.lua")
local PveSupport = VFS.Include("spec/luarules/pve/support.lua")
local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local PANEL_PATH = "luaui/Widgets/gui_pve_stats_panel.lua"
local MODES = VFS.Include("common/pve_modes.lua")

local PANELS = {
	{
		mode = MODES[1],
		name = "Raptor Stats Panel",
		modOptions = { raptor_difficulty = "easy", raptor_queen_count = 1 },
		left = 30,
		-- what the panel shows, by row
		text = {
			gracePeriod = "ui.raptors.gracePeriod",
			anger = "ui.raptors.queenAngerWithTech",
			eta = "ui.raptors.queenETA",
			base = "ui.raptors.queenAngerBase",
			aggression = "ui.raptors.queenAngerAggression",
			health = "ui.raptors.queenHealth",
			stagger = "ui.raptors.queenStaggerPercentage",
			staggered = "ui.raptors.queenStaggerActive",
			killed = "ui.raptors.queensKilled",
			burrows = "ui.raptors.burrowCount",
			endless = "ui.raptors.mode mode=ui.raptors.difficulty.easy (ui.raptors.difficulty.endless)",
		},
		burrowRow = 5,
		texture = ":n:LuaUI/Images/raptorpanel.tga",
		modeLine = { 80, 40 },
		rightEdge = 271, -- of the inner frame
		modeRightEdge = 271,
		-- by translation key, what does not fit at the normal size
		wideText = {
			["ui.raptors.queenAngerWithTech"] = "Queen Hatch: 100% (Evolution: 100%)",
			["ui.raptors.queenETA"] = "L'œuf de la Reine éclora dans : 29:59",
			["ui.raptors.mode"] = "Modo: Supervivencia (Infinito)",
		},
		shortText = {
			["ui.raptors.queenAngerBase"] = "Base: +0.063%/s",
			["ui.raptors.burrowCount"] = "Burrows: 4",
			["ui.raptors.queenHealth"] = "Queen Health: 100%",
		},
		resistanceRow = 11,
		resistances = { list = "ui.raptors.queenResistantToList", toast = "ui.raptors.resistanceUnits" },
		spawnerOptions = { raptor_difficulty = "epic", raptor_graceperiodmult = 0.1, raptor_queentimemult = 0.1 },
		burrowUnits = { raptor_hive = true },
		footer = { "6 ui.raptors.raptorKillCount count=0", "ui.raptors.mode mode=ui.raptors.difficulty.easy" },
		top = 170, -- y of the first row
	},
	{
		mode = MODES[2],
		name = "Scav Stats Panel",
		modOptions = { scav_difficulty = "easy", scav_boss_count = 1 },
		left = 15,
		text = {
			gracePeriod = "ui.scavs.gracePeriod",
			anger = "ui.scavs.bossAngerWithTech",
			eta = "ui.scavs.bossETA",
			base = "ui.scavs.bossAngerBase",
			aggression = "ui.scavs.bossAngerAggression",
			health = "ui.scavs.bossHealth",
			stagger = "ui.scavs.bossStaggerPercentage",
			staggered = "ui.scavs.bossStaggerActive",
			killed = "ui.scavs.bossesKilled",
			burrows = "ui.scavs.burrowCount",
			endless = "ui.scavs.mode mode=ui.scavs.difficulty.easy (ui.scavs.difficulty.endless)",
		},
		burrowRow = 6,
		texture = ":n:LuaUI/Images/scavpanel.png",
		modeLine = { 15, 15 },
		rightEdge = 275,
		modeRightEdge = 258, -- the emblem stands beside this row
		wideText = {
			["ui.scavs.bossETA"] = "Le Boss prendra les choses en main dans : 29:59",
			["ui.scavs.mode"] = "Mode: a difficulty with a long name (Endless)",
			["ui.scavs.bossHunting"] = "The Boss is hunting for its next meal",
		},
		shortText = {
			["ui.scavs.bossAngerWithTech"] = "Boss Anger: 100% (Tech: 100%)",
			["ui.scavs.burrowCount"] = "Burrows: 4",
			["ui.scavs.bossHealth"] = "Boss Health: 100%",
		},
		resistanceRow = 12,
		resistances = { list = "ui.scavs.bossResistantToList", toast = "ui.scavs.resistanceUnits" },
		spawnerOptions = { scav_difficulty = "epic", scav_graceperiodmult = 0.1, scav_bosstimemult = 0.1 },
		burrowUnits = {
			scavbeacon_t1_scav = true,
			scavbeacon_t2_scav = true,
			scavbeacon_t3_scav = true,
			scavbeacon_t4_scav = true,
		},
		footer = { "ui.scavs.mode mode=ui.scavs.difficulty.easy" },
		top = 185,
	},
}

local ROW_HEIGHT = 19

-- em per character, above what the fonts of the game need for any of the texts
local CHARACTER_WIDTH = 0.55
-- the widest message: a unit on the list of what the boss resists
local WIDEST_NAME = "Advanced Underwater Geothermal Powerplant"

local FONTS_PATH = "LuaUI/Widgets/fonts.lua"
local FONTS_SOURCE = [[
function widget:GetInfo()
	return { name = "Fonts", layer = -1000, enabled = true }
end
local function noop() end
local font = setmetatable({
	Print = function(_, text)
		WG.printed[#WG.printed + 1] = text:sub(5)
	end,
	GetTextWidth = function(_, text)
		return #text / 2
	end,
}, { __index = function() return noop end })
WG.printed = {}
WG.fonts = { getFont = function() return font end }
]]

-- The real widget handler with the panel and a font API as its only widgets, given the globals of a widget.
local function loadHandler(globals)
	local handlerPath = "luaui/barwidgets.lua"
	local noop = function() end
	local zero = function()
		return 0
	end
	-- the handler copies Spring with pairs, so every function it names has to be a real field
	local spring = {}
	for name in VFS.LoadFile(handlerPath):gmatch("Spring%.(%a+)") do
		spring[name] = noop
	end
	spring.GetConfigInt = function(_, default)
		return default
	end
	spring.GetConfigString = spring.GetConfigInt
	spring.GetGameFrame, spring.GetLastUpdateSeconds, spring.DiffTimers = zero, zero, zero
	for name, value in pairs(globals.Spring) do
		spring[name] = value
	end

	local env = SpecEnv.new({
		LUAUI_DIRNAME = "LuaUI/",
		BAR = globals.BAR,
		Game = { gameShortName = "BYAR", CustomCommands = {} },
		ConfigLayoutHandler = noop,
		GL = {},
		gl = globals.gl,
		Platform = {
			check = function()
				return true
			end,
		},
		Script = {
			GetCallInList = function()
				return {}
			end,
			UpdateCallIn = noop,
		},
		Spring = spring,
		VFS = {
			DirList = function(folder)
				return folder == "LuaUI/Widgets/" and { FONTS_PATH, PANEL_PATH } or {}
			end,
			LoadFile = function(path)
				return path == FONTS_PATH and FONTS_SOURCE or VFS.LoadFile(path)
			end,
			SubDirs = function()
				return {}
			end,
		},
		io = { open = noop },
		tracy = { ZoneBeginN = noop, ZoneEnd = noop },
	})
	env.table.save = noop
	SpecEnv.include(env, "luaui/utils.lua")
	return SpecEnv.include(env, handlerPath), env
end

-- What SendToUnsynced of the real spawner calls, with the globals of LuaUI behind Script.LuaUI.
local function loadRelay(panel, luaUI)
	local env = PveSupport.newGame(panel.mode.name, { options = panel.spawnerOptions }).env
	local relays = {}
	env.gadget, env.gl = {}, {}
	env.gadgetHandler = {
		IsSyncedCode = function()
			return false
		end,
		AddSyncAction = function(_, name, relay)
			relays[name] = relay
		end,
	}
	env.Script = {
		LuaUI = setmetatable({}, {
			__call = function(_, name)
				return type(rawget(luaUI, name)) == "function"
			end,
			__index = function(_, name)
				return rawget(luaUI, name)
			end,
		}),
	}
	SpecEnv.include(env, PveSupport.GADGET)
	env.gadget:Initialize()
	return function(name, ...)
		relays[name](name, ...)
	end
end

for _, panel in ipairs(PANELS) do
	describe(PANEL_PATH .. " " .. panel.mode.name, function()
		---@type any, any, any, any, any, any, any
		local viewX, viewY, panelX, panelY, printed, unitDefs, now, params, seconds, hordes
		---@type any, any
		local shapes, texture, scale
		local texts ---@type table<string, string> by translation key, in place of the key
		local isGUIHidden, readParams
		local hiddenHealth ---@type table<integer, boolean> by unitID, what the engine does not tell this player

		local names, events = panel.mode.rulesParams, panel.mode.eventTypes
		local noop = function() end

		-- "key a=1 b=2": the translation key with its values
		local function translation(key, values)
			if texts[key] then
				return texts[key]
			end
			local parts = {}
			for name, value in pairs(values or {}) do
				parts[#parts + 1] = name .. "=" .. tostring(value)
			end
			table.sort(parts)
			table.insert(parts, 1, key)
			return table.concat(parts, " ")
		end

		local function newFont()
			local outline
			return setmetatable({
				SetOutlineColor = function(_, color)
					outline = color
				end,
				GetTextWidth = function(_, text)
					return #text:gsub("\255...", "") * CHARACTER_WIDTH
				end,
				Print = function(_, text, x, y, size, options)
					printed[#printed + 1] = {
						text = text:sub(5),
						color = text:sub(1, 4),
						x = x,
						y = y,
						size = size,
						isMessage = options == "co",
						outline = outline,
					}
				end,
			}, {
				__index = function()
					return noop
				end,
			})
		end

		-- "texture left bottom right top", to a tenth of a pixel
		local function recordShape(left, bottom, right, top)
			local shape = ("%s %.1f %.1f %.1f %.1f"):format(texture or "plain", left, bottom, right, top)
			shapes[#shapes + 1] = shape:gsub("%.0", "")
		end

		local function newWidget(modOptions)
			local widget = {}
			local env = SpecEnv.new({
				widget = widget,
				WG = {
					fonts = {
						getFont = newFont,
					},
				},
				BAR = {
					I18N = translation,
					Utilities = {
						Gametype = {
							IsRaptors = function()
								return hordes[1]
							end,
							IsScavengers = function()
								return hordes[2]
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
					round = function(value, decimals)
						local scale = 10 ^ decimals
						-- the engine rounds to a 32-bit float
						local mantissa, exponent = math.frexp(math.floor(value * scale + 0.5) / scale)
						return math.ldexp(math.floor(mantissa * 2 ^ 24 + 0.5), exponent - 24)
					end,
				},
				includes = {
					["luarules/configs/raptor_spawn_defs.lua"] = error,
					["luarules/configs/scav_spawn_defs.lua"] = error,
				},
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
					Scale = function(x)
						scale = x
					end,
					Texture = function(path)
						texture = path or nil
					end,
					Rect = recordShape,
					TexRect = recordShape,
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
						return modOptions or panel.modOptions
					end,
					GetGameRulesParam = function(name)
						readParams[name] = true
						return params[name]
					end,
					GetUnitHealth = function(unitID)
						if not hiddenHealth[unitID] then
							return 1, 1
						end
					end,
					IsGUIHidden = function()
						return isGUIHidden
					end,
					GetGameSeconds = function()
						return seconds
					end,
					GetTimer = function()
						return now
					end,
					DiffTimers = function(a, b)
						return a - b
					end,
				},
			})
			return widget, SpecEnv.include(env, PANEL_PATH)
		end

		local function load(config, modOptions)
			local widget = newWidget(modOptions)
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

		-- "<row> <text>" of what the panel shows a second after these params, by row
		local function rowsAfter(widget, changes)
			for neutral, value in pairs(changes or {}) do
				params[names[neutral]] = value
			end
			printed, shapes = {}, {}
			widget:GameFrame(60)
			widget:DrawScreen()
			local rows = {}
			for i, print in ipairs(printed) do
				local row = (panel.top - print.y) / ROW_HEIGHT + 1
				local isRow = row % 1 == 0 and print.x >= panel.left and print.x <= panel.left + 20
				rows[i] = (isRow and row .. " " or "") .. print.text
			end
			return rows
		end

		-- the rows of the panel, with the ones every state ends with
		local function rows(...)
			local expected = { ... }
			for _, row in ipairs(panel.footer) do
				expected[#expected + 1] = row
			end
			return expected
		end

		local function allText()
			local texts = {}
			for i, print in ipairs(printed) do
				texts[i] = print.text
			end
			return table.concat(texts, "|")
		end

		local function assertOnScreen()
			assert.is_true(panelX >= 0 and panelY >= 0)
			assert.is_true(panelX + 300 * scale <= viewX and panelY + 210 * scale <= viewY)
		end

		before_each(function()
			viewX, viewY, printed, now = 3840, 2160, {}, 0
			seconds, hordes = 1000, { panel.mode.name == "raptors", panel.mode.name == "scavengers" }
			shapes, texture, texts = {}, nil, {}
			isGUIHidden, readParams, hiddenHealth = false, {}, {}
			unitDefs = { [7] = { translatedHumanName = "Tank" }, [9] = { translatedHumanName = "Spider" } }
			params = {
				[names.difficulty] = 1,
				[names.gracePeriod] = 100,
				[names.bossAnger] = 100,
				[names.techAnger] = 100,
				[names.bossHealth] = 100,
				[names.bossStaggerActive] = false,
				[names.bossStaggerPercentage] = 100,
				[names.bossAngerGainBase] = 0.0625,
				[names.bossAngerGainAggression] = 0.03125,
				[names.bossAngerGainEco] = 0,
			}
		end)

		it("keeps the name its settings are saved under", function()
			assert.are.equal(panel.name, newWidget():GetInfo().name)
		end)

		it("loads for one horde, once its spawner has published", function()
			local _, result = newWidget()
			assert.is_nil(result)
			local one = hordes
			for _, other in ipairs({ { false, false }, { true, true } }) do
				hordes = other
				local widget
				widget, result = newWidget()
				assert.is_false(result)
				assert.is_nil(widget.GetInfo)
			end
			hordes = one
			params[names.difficulty] = nil
			_, result = newWidget()
			assert.is_false(result)
		end)

		it("hears the spawner through the widget handler from its load until it is removed", function()
			local commands = {}
			local handler, luaUI = loadHandler({
				BAR = {
					I18N = translation,
					Utilities = {
						GetAccountID = noop,
						Gametype = {
							IsSinglePlayer = noop,
							IsRaptors = function()
								return hordes[1]
							end,
							IsScavengers = function()
								return hordes[2]
							end,
						},
					},
				},
				gl = setmetatable({
					CreateList = function(draw)
						draw()
						return 1
					end,
				}, {
					__index = function()
						return noop
					end,
				}),
				Spring = {
					GetViewGeometry = function()
						return viewX, viewY, 0, 0
					end,
					GetModOptions = function()
						return setmetatable({ teamcolors_anonymous_mode = "disabled" }, { __index = panel.modOptions })
					end,
					GetGameRulesParam = function(name)
						return params[name]
					end,
					GetGameSeconds = function()
						return seconds
					end,
					GetTimer = function()
						return now
					end,
					SendCommands = function(sent)
						if sent[1]:find("^luarules") then
							commands[#commands + 1] = sent[1]
						end
					end,
				},
			})
			local widget = assert(handler:FindWidget(panel.name))
			local relay = loadRelay(panel, luaUI)

			relay(panel.mode.event, events.firstWave)
			widget:GameFrame(30)
			widget:DrawScreen()
			assert.is_truthy(table.concat(handler.WG.printed, "|"):find("firstWave1|.*firstWave2$"))

			local heard = 0
			widget[panel.mode.event] = function()
				heard = heard + 1
			end
			relay(panel.mode.event, events.firstWave)
			assert.are.equal(1, heard)
			handler:RemoveWidget(widget)
			handler:PerformReorders()
			relay(panel.mode.event, events.firstWave)
			assert.are.equal(1, heard)
			assert.are.same({}, commands)
		end)

		it("draws the picture and the difficulty of the mode in their places", function()
			local widget = load()
			assert.are.same({ panel.texture .. " 0 0 300 210" }, shapes)
			rowsAfter(widget)
			local modeLine = printed[#printed]
			assert.are.equal(panel.footer[#panel.footer], modeLine.text)
			assert.are.same(panel.modeLine, { modeLine.x, modeLine.y })
		end)

		it("draws only the rows wider than the frame smaller, up to its edge", function()
			local expectedSmaller, expectedNormal = {}, {}
			for key, text in pairs(panel.wideText) do
				texts[key], expectedSmaller[text] = text, true
			end
			for key, text in pairs(panel.shortText) do
				texts[key], expectedNormal[text] = text, true
			end

			for _, view in ipairs({ { 1920, 1080 }, { 640, 420 } }) do
				viewX, viewY = view[1], view[2]
				local widget = load()
				local smaller, normal = {}, {}
				for _, state in ipairs({
					{ bossAnger = 99.6, burrowCount = 4 },
					{ bossAnger = 100, bossHunger = 100, bossMeal = -1, bossStaggerPercentage = 0 },
				}) do
					for neutral in pairs(state) do
						state[neutral] = names[neutral] and state[neutral] or nil
					end
					rowsAfter(widget, state)
					for _, row in ipairs(printed) do
						local edge = row.y == panel.modeLine[2] and panel.modeRightEdge or panel.rightEdge
						local rowEnd = row.x + #row.text * CHARACTER_WIDTH * row.size
						if expectedSmaller[row.text] then
							assert.is_true(row.size < 14)
							assert.are.near(edge, rowEnd, 0.001, row.text)
							smaller[row.text] = true
						elseif expectedNormal[row.text] then
							assert.are.equal(14, row.size, row.text)
							normal[row.text] = true
						else
							assert.is_true(row.size <= 14 and rowEnd <= edge + 0.001, row.text)
						end
					end
				end
				assert.are.same(expectedSmaller, smaller)
				assert.are.same(expectedNormal, normal)
			end
		end)

		it("shows the grace period", function()
			seconds = 40
			assert.are.same(
				rows("1 " .. panel.text.gracePeriod .. " time=1:00"),
				rowsAfter(load(), { bossAnger = 0, techAnger = 0 })
			)
		end)

		it("shows what the boss anger is made of, and its arrival from half an hour before", function()
			local text = panel.text
			local base, aggression = "3 " .. text.base .. " value=0.063", "4 " .. text.aggression .. " value=0.031"
			local widget = load()
			params[names.bossAnger], params[names.techAnger] = 0, 0
			params[names.bossAngerGainBase], params[names.bossAngerGainAggression] = 0.055, 0 -- 30:18 to go
			assert.are.same(
				rows(
					"3 " .. text.base .. " value=0.055",
					"4 " .. text.aggression .. " value=0",
					"1 " .. text.anger .. " anger=0 techAnger=0"
				),
				rowsAfter(widget)
			)
			params[names.bossAngerGainBase], params[names.bossAngerGainAggression] = 1.111, 0.0333
			local gains = rowsAfter(widget)
			assert.are.equal("3 " .. text.base .. " value=1.111", gains[1])
			assert.are.equal("4 " .. text.aggression .. " value=0.033", gains[2])
			params[names.bossAngerGainBase], params[names.bossAngerGainAggression] = 0.056, 0
			assert.are.equal("2 " .. text.eta .. " count=1 time=29:45", rowsAfter(widget)[4])

			params[names.bossAngerGainBase], params[names.bossAngerGainAggression] = 0.0625, 0.03125
			params[names.bossAngerGainEco] = 0.056 -- in the time, on no row
			local arriving = rows(
				base,
				aggression,
				"1 " .. text.anger .. " anger=53 techAnger=40",
				"2 " .. text.eta .. " count=1 time=5:13"
			)
			assert.are.same(arriving, rowsAfter(widget, { bossAnger = 53, techAnger = 40 }))
			assert.are.equal(panel.left + 5, printed[1].x)
			-- once shown it stays, also when the anger falls again
			params[names.bossAngerGainBase], params[names.bossAngerGainAggression] = 0.02, 0
			params[names.bossAngerGainEco] = 0
			local later = rowsAfter(widget, { bossAnger = 0 })
			assert.are.equal("2 " .. text.eta .. " count=1 time=1:23:20", later[4])
		end)

		it("shows the boss fight", function()
			local text = panel.text
			local widget = load()
			assert.are.same(
				rows("1 " .. text.health .. " count=1 health=80", "2 " .. text.stagger .. " count=1 value=25"),
				rowsAfter(widget, { bossHealth = 80, bossStaggerPercentage = 75 })
			)
			assert.are.same(
				rows(
					"1 " .. text.health .. " count=1 health=80",
					"2 " .. text.staggered .. " count=1",
					"3 " .. text.stagger .. " count=1 value=90"
				),
				rowsAfter(widget, { bossStaggerActive = true, bossStaggerPercentage = 10 })
			)
			assert.are_not.equal(printed[1].color, printed[2].color)
			assert.are.equal(printed[2].color, printed[3].color)
		end)

		if names.bossHunger then
			it("shows the heat, the heal shield and the hunger of the Devourer", function()
				local widget = load()
				local health = "1 ui.scavs.bossHealth count=1 health=100"
				local overheat = "ui.scavs.bossOverheatPercentage count=1 value=0"
				params[names.bossOverheats] = 1
				assert.are.same(
					rows(health, "2 " .. overheat, "3 ui.scavs.bossHunger"),
					rowsAfter(widget, { bossHunger = 99, bossMeal = -1, bossHealShield = 0 })
				)
				assert.are.same(
					rows(health, "2 ui.scavs.bossOverheatActive count=1", "3 " .. overheat, "4 ui.scavs.bossHunting"),
					rowsAfter(widget, { bossHunger = 100, bossStaggerActive = true })
				)
				assert.are.same({ 0.25, 0.05, 0.4, 1 }, printed[4].outline)
				assert.are.same(
					rows(health, "2 ui.scavs.bossHealShield count=1", "4 ui.scavs.bossFeeding"),
					rowsAfter(widget, { bossMeal = 0, bossHealShield = 1 })
				)
				assert.are.same(
					rows(health, "2 " .. overheat),
					rowsAfter(widget, {
						bossHunger = -1,
						bossStaggerActive = false,
						bossHealShield = 0,
					})
				)
			end)

			it("draws the hunger of the Devourer as a bar, and its meal with the blast mark", function()
				local widget = load()
				rowsAfter(widget, { bossHunger = 50, bossMeal = -1 })
				assert.are.same({
					"plain 135 145 255 159",
					"plain 136 146 195 158",
					"LuaUI/Images/scav-tileable_v002_small.tga 136 146 195 158",
					"icons/skull.png 137 145 151 159",
				}, shapes)
				rowsAfter(widget, { bossHunger = 100, bossMeal = 25 })
				assert.are.same({
					"plain 135 145 255 159",
					"plain 136 146 165.5 158",
					"LuaUI/Images/rapt-tileable_v002_small.tga 136 146 165.5 158",
					"plain 170.4 145 172.4 159",
				}, shapes)
				rowsAfter(widget, { bossStaggerActive = true }) -- a row lower
				assert.are.equal("plain 135 126 255 140", shapes[1])
				rowsAfter(widget, { bossAnger = 99 })
				assert.are.same({}, shapes)
				rowsAfter(widget, { bossAnger = 100, bossHunger = -1, bossMeal = -1 })
				assert.are.same({}, shapes)

				resize(widget, 640, 420) -- the blast mark stays a pixel wide
				rowsAfter(widget, { bossHunger = 100, bossMeal = 25 })
				local left, right = shapes[4]:match("^plain (%S+) %S+ (%S+)")
				assert.are.near(1, (right - left) * scale, 0.05)
			end)

			it("keeps the hunger below the killed bosses, by the number the spawner publishes", function()
				local widget = load() -- the mod option says one
				assert.are.same(
					rows(
						"1 ui.scavs.bossHealth count=5 health=100",
						"2 ui.scavs.bossStaggerPercentage count=5 value=0",
						"4 ui.scavs.bossesKilled nKilled=2 nTotal=5",
						"5 ui.scavs.bossHunger"
					),
					rowsAfter(widget, { bossesTotal = 5, bossesKilled = 2, bossHunger = 50, bossMeal = -1 })
				)
				assert.are.equal("plain 135 107 255 121", shapes[1])
			end)
		end

		it("shows the boss without a stagger until it has spawned", function()
			params[names.bossStaggerActive], params[names.bossStaggerPercentage] = nil, nil
			assert.are.same(
				rows("1 " .. panel.text.health .. " count=1 health=0"),
				rowsAfter(load(), { bossHealth = 0 })
			)
		end)

		it("counts several bosses, and starts over when the last one is dead", function()
			local options = {
				[panel.mode.modOptions.difficulty] = "easy",
				[panel.mode.modOptions.bossCount] = 3,
				[panel.mode.modOptions.endless] = true,
			}
			local text = panel.text
			local widget = load(nil, options)
			local expected = rows(
				"1 " .. text.health .. " count=3 health=66",
				"2 " .. text.stagger .. " count=3 value=0",
				"4 " .. text.killed .. " nKilled=1 nTotal=3"
			)
			expected[#expected] = text.endless
			assert.are.same(expected, rowsAfter(widget, { bossHealth = 66, bossesKilled = 1 }))

			local again = rowsAfter(widget, { bossHealth = 0, bossesKilled = 3, bossAnger = 0, techAnger = 0 })
			assert.are.equal("1 " .. text.anger .. " anger=0 techAnger=0", again[3])
		end)

		it("shows the burrows once there have been any", function()
			local widget = load()
			assert.is_nil(table.concat(rowsAfter(widget), "|"):find("burrow", 1, true))
			params[names.bossAnger] = 50
			local row = panel.burrowRow .. " " .. panel.text.burrows .. " count="
			assert.is_truthy(table.concat(rowsAfter(widget, { burrowCount = 4 }), "|"):find(row .. "4", 1, true))
			assert.is_truthy(table.concat(rowsAfter(widget, { burrowCount = 0 }), "|"):find(row .. "0", 1, true))
			-- on a row of its own in every phase
			for _, state in ipairs({
				{ bossAnger = 0 },
				{ bossAnger = 100, bossStaggerActive = true },
				{ bossHunger = 50, bossMeal = -1 },
			}) do
				local taken = {}
				for name in pairs(state) do
					if not names[name] then
						state[name] = nil
					end
				end
				for _, line in ipairs(rowsAfter(widget, state)) do
					local number = line:match("^(%d+) ")
					if number then
						assert.is_nil(taken[number], line)
						taken[number] = true
					end
				end
			end
		end)

		it("never shows a number of burrows other than the ones that stand", function()
			-- the real spawner, from the start until the last of three bosses is dead
			for _, endless in ipairs({ false, true }) do
				local options = { [panel.mode.modOptions.bossCount] = 3, [panel.mode.modOptions.endless] = endless }
				for name, value in pairs(panel.spawnerOptions) do
					options[name] = value
				end
				local game = PveSupport.newGame(panel.mode.name, { options = options })
				params = game.rulesParams
				game:runTo(0)
				local widget = load(nil, options)

				local shown, hidden = 0, 0
				local function check()
					seconds = game.frame / 30
					local standing = 0
					for _, unitID in ipairs(game:unitsOf(PveSpawner.PVE_TEAM)) do
						local unit = game.units[unitID]
						if panel.burrowUnits[unit.def.name] and not unit.isDead then
							standing = standing + 1
						end
					end
					local text = "|" .. table.concat(rowsAfter(widget), "|")
					local count = text:match("|" .. panel.burrowRow .. " " .. panel.text.burrows .. " count=(%d+)")
					if count then
						assert.are.equal(standing, tonumber(count), "at frame " .. game.frame)
						shown = shown + 1
					elseif standing > 0 then
						hidden = hidden + 1
					end
				end
				local function play(frames)
					local last = game.frame + frames
					while game.frame < last do
						game:runTo(math.min(game.frame + 30, last))
						check()
					end
				end

				local limit = 10 * 60 * 30
				while params[names.bossFightStarted] == 0 and game.frame < limit do
					play(30)
				end
				assert.are.equal(1, params[names.bossFightStarted])
				assert.is_true(shown > 0)
				shown = 0
				play(1800)
				assert.are.equal(60, shown)
				for _, unitID in ipairs(game:unitsOf(PveSpawner.PVE_TEAM)) do
					if panel.burrowUnits[game.units[unitID].def.name] then
						game:destroyUnit(unitID, game.commanderID)
						break
					end
				end
				check()
				assert.are.equal(61, shown)

				local killed = 0
				for unitID, unit in pairs(game.units) do
					if
						unit.team == PveSpawner.PVE_TEAM and params[names.bossInfo]:find('"' .. unitID .. '"', 1, true)
					then
						game:destroyUnit(unitID, game.commanderID)
						killed = killed + 1
						if killed < 3 then
							check()
						end
					end
				end
				assert.are.equal(3, killed)
				assert.are.equal(0, params[names.bossFightStarted])
				assert.are.equal(63, shown)
				assert.are.equal(0, hidden)
				if endless then
					play(300)
					assert.are.equal(73, shown)
				else -- the spawner no longer counts
					check()
					assert.are.equal(63, shown)
				end
			end
		end)

		it("announces the first wave, each wave and the boss", function()
			local widget = load()
			local function announce(eventType, number)
				printed = {}
				widget[panel.mode.event](widget, { type = eventType, number = number })
				widget:DrawScreen()
				return allText()
			end
			assert.is_truthy(announce(events.firstWave):find("firstWave1|.*firstWave2$"))
			assert.is_nil(announce(events.wave, 12):find("wave1", 1, true)) -- not in a boss fight
			rowsAfter(widget, { bossAnger = 99 })
			assert.is_truthy(announce(events.wave, 12):find("wave1 waveNumber=1|.*wave2 unitCount=12$"))
			assert.is_truthy(announce(events.wave, 13):find("wave1 waveNumber=2|.*wave2 unitCount=13$"))
			assert.is_nil(announce(events.burrowSpawn):find("firstWave", 1, true))

			now = 11
			assert.is_truthy(announce(events.boss):find("IsAngry1 count=1|.*IsAngry2$"))
			now = 23 -- the toast has left the screen
			widget:DrawScreen()
			assert.is_truthy(announce(events.boss):find("IsAngry1", 1, true))
			now = 32.9 -- a boss within ten seconds of the last toast does not get one of its own
			announce(events.boss)
			now = 33.1
			printed = {}
			widget:DrawScreen()
			assert.are.equal("", allText())
			now = 33.5
			assert.is_truthy(announce(events.boss):find("IsAngry1", 1, true))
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

		it("loads in a tiny view and in one smaller than the panel", function()
			viewX, viewY = 8, 8 -- what a headless engine reports
			load()
			assertOnScreen()
			viewY = 1080
			load()
			assert.are.same({ 0, 780 }, { panelX, panelY })
		end)

		it("restores the dragged position and saves none while never dragged", function()
			local widget = load()
			assert.is_nil(next(widget:GetConfigData()))
			drag(widget, -500, -400)
			local x, y = panelX, panelY
			load(widget:GetConfigData())
			assert.are.same({ x, y }, { panelX, panelY })
		end)

		-- Moves the panel to the middle of the view, by its picture.
		local function center(widget)
			drag(
				widget,
				math.floor((viewX - 300 * scale) / 2 - panelX + 0.5),
				math.floor((viewY - 210 * scale) / 2 - panelY + 0.5)
			)
		end

		-- The rows of the widest message at every tenth of a second of their way down.
		local function messageRows(widget)
			now = now + 100
			widget:DrawScreen() -- the previous toast has left the screen
			local unitDefID = 1000 + now -- each is announced once
			unitDefs[unitDefID] = { translatedHumanName = WIDEST_NAME }
			widget[panel.mode.event](widget, { type = events.bossResistance, number = unitDefID })
			widget:DrawScreen() -- the toast starts at the next one
			local start, result = now, {}
			for tenth = 0, 99 do
				now = start + tenth / 10
				printed = {}
				widget:DrawScreen()
				for _, print in ipairs(printed) do
					if print.isMessage then
						print.width = #print.text * CHARACTER_WIDTH * print.size
						result[#result + 1] = print
					end
				end
			end
			assert.are.equal(200, #result)
			return result
		end

		local function overlapping(messages)
			local count = 0
			for _, row in ipairs(messages) do
				local isBeside = row.x + row.width / 2 <= panelX or row.x - row.width / 2 >= panelX + 300 * scale
				local isAboveOrBelow = row.y - 0.3 * row.size >= panelY + 210 * scale or row.y + row.size <= panelY
				if not isBeside and not isAboveOrBelow then
					count = count + 1
				end
			end
			return count
		end

		it("keeps its size and place in a view at least 1080 high", function()
			for _, view in ipairs({
				{ 1920, 1080, 0.95736, 1600, 780 },
				{ 2560, 1440, 1.11864, 2239, 1140 },
			}) do
				viewX, viewY = view[1], view[2]
				local widget = load()
				assert.are.near(view[3], scale, 1e-6)
				assert.are.same({ view[4], view[5] }, { panelX, panelY })
				for _, row in ipairs(messageRows(widget)) do
					assert.are.equal(viewX / 2, row.x)
					assert.are.near(36 * view[3], row.size, 1e-4)
				end
			end
		end)

		it("takes the same part of a lower view as of one 1080 high", function()
			for _, view in ipairs({ { 960, 540 }, { 640, 420 }, { 1366, 768 } }) do
				local ratio = view[2] / 1080
				viewX, viewY = view[1] / ratio, 1080
				local message = messageRows(load())[1]
				local fullScale, fullX, fullY = scale, panelX, panelY
				viewX, viewY = view[1], view[2]
				local small = messageRows(load())[1]
				assert.are.near(fullScale * ratio, scale, 1e-6)
				assert.are.near(message.size * ratio, small.size, 1e-4)
				assert.are.near(fullX * ratio, panelX, 1)
				assert.are.near(fullY * ratio, panelY, 1)
				assertOnScreen()
			end
		end)

		it("stays on the screen, in the same place, where the view shrinks", function()
			for _, place in ipairs({ { 0, 0 }, { -900, -400 }, { -9000, -9000 } }) do
				viewX, viewY = 1920, 1080
				local widget = load()
				drag(widget, place[1], place[2])
				local x, y = panelX, panelY
				viewX, viewY = 960, 540
				load(widget:GetConfigData())
				assert.are.near(x / 2, panelX, 1)
				assert.are.near(y / 2, panelY, 1)
				assertOnScreen()
				viewX, viewY = 640, 420
				load(widget:GetConfigData())
				assertOnScreen()
				-- the frame can be taken where it is drawn
				local restored = load(widget:GetConfigData())
				assert.is_true(restored:MousePress(panelX + 300 * scale - 1, panelY + 210 * scale - 1, 1))
				restored:MouseRelease(0, 0, 1)
				assert.is_falsy(restored:MousePress(panelX + 300 * scale + 1, panelY + 1, 1))
			end
		end)

		it("shows its messages beside the panel, in the middle where they can be", function()
			for _, view in ipairs({ { 640, 420 }, { 960, 540 }, { 1280, 1024 }, { 1920, 1080 } }) do
				viewX, viewY = view[1], view[2]
				local widget = load()
				local messages = messageRows(widget)
				assert.are.equal(0, overlapping(messages))
				if viewX > 1.4 * viewY then
					assert.are.equal(viewX / 2, messages[1].x)
				end

				center(widget)
				for _, dx in ipairs({ 0, -20, 40 }) do
					drag(widget, dx, 0)
					messages = messageRows(widget)
					assert.are.equal(0, overlapping(messages))
					for _, row in ipairs(messages) do
						assert.are.equal(messages[1].x, row.x) -- straight down
						assert.is_true(row.x - row.width / 2 >= 0 and row.x + row.width / 2 <= viewX)
						assert.is_true(row.size <= 36 * scale + 1e-4 and row.size > 18 * scale)
					end
				end
				drag(widget, -9000, 0)
				if viewX > 1.4 * viewY then
					assert.are.equal(viewX / 2, messageRows(widget)[1].x)
				end
			end
		end)

		it("lists what the boss resists below the panel until the next round", function()
			local text, row = panel.text, panel.resistanceRow
			local widget = load()
			local function resists(unitDefID)
				widget[panel.mode.event](widget, { type = events.bossResistance, number = unitDefID })
			end
			local health = "1 " .. text.health .. " count=1 health=100"
			local stagger = "2 " .. text.stagger .. " count=1 value=0"
			local listed = rows(
				health,
				stagger,
				row .. " " .. panel.resistances.list .. " count=1",
				(row + 1) .. " Tank",
				(row + 2) .. " Spider"
			)

			resists(7)
			resists(7)
			resists(9)
			widget:DrawScreen()
			printed = {}
			widget:DrawScreen()
			assert.are.equal(panel.resistances.toast .. " count=1|Tank|Spider", allText())
			now = 11
			widget:DrawScreen() -- the toast has left the screen
			assert.are.same(listed, rowsAfter(widget))
			resists(7)
			assert.are.same(listed, rowsAfter(widget))
			assert.are.same(listed, rowsAfter(widget))

			rowsAfter(widget, { bossAnger = 0 })
			assert.are.same(rows(health, stagger), rowsAfter(widget, { bossAnger = 100 }))
			resists(7)
			widget:DrawScreen()
			now = 22
			widget:DrawScreen()
			assert.are.equal((row + 1) .. " Tank", rowsAfter(widget)[4])
		end)

		it("takes only left clicks, and none while the interface is hidden", function()
			local widget = load()
			local x, y = panelX, panelY
			for _, button in ipairs({ 2, 3, 4, 5 }) do
				assert.is_false(widget:MousePress(x + 10, y + 10, button))
			end
			isGUIHidden = true
			assert.is_false(widget:MousePress(x + 10, y + 10, 1))
			widget:MouseMove(0, 0, -50, -50, 1)
			rowsAfter(widget)
			assert.are.same({ x, y }, { panelX, panelY })

			isGUIHidden = false
			assert.is_true(widget:MousePress(x + 10, y + 10, 1))
			widget:MousePress(x + 10, y + 10, 3) -- the handler passes on what is pressed during a drag
			widget:MouseRelease(0, 0, 3)
			widget:MouseMove(0, 0, -50, -50, 1)
			widget:MouseRelease(0, 0, 1)
			widget:MouseMove(0, 0, -50, -50, 1)
			rowsAfter(widget)
			assert.are.same({ x - 50, y - 50 }, { panelX, panelY })
		end)

		-- publishes bosses with these percentages of health, by unitID; 0 is a dead one
		local function publishBosses(healths, resistances)
			local statuses = {}
			for unitID, health in pairs(healths) do
				statuses[tostring(unitID)] = { health = health * 50, maxHealth = 5000, isDead = health == 0 or nil }
			end
			params[names.bossInfo] =
				Json.encode({ statuses = statuses, resistances = resistances or {}, playerDamages = { ["0"] = 5 } })
		end

		-- the percentages on the bars of the bosses, in the order they are drawn
		local function barTexts()
			local result = {}
			for _, print in ipairs(printed) do
				if print.text:find("^%d+%%$") then
					result[#result + 1] = print.text
				end
			end
			return result
		end

		it("draws the health of all bosses as one bar once there is one", function()
			local widget = load()
			publishBosses({})
			rowsAfter(widget, { bossHealth = 0 })
			assert.are.same({}, shapes)
			publishBosses({ [11] = 50 })
			rowsAfter(widget, { bossHealth = 50 })
			assert.are.equal(2, #shapes)
			assert.are.same({}, barTexts())
			local back, fill = {}, {}
			for number in shapes[1]:gmatch("%S+") do
				back[#back + 1] = tonumber(number)
			end
			for number in shapes[2]:gmatch("%S+") do
				fill[#fill + 1] = tonumber(number)
			end
			assert.are.near((back[3] - back[1]) / 2, fill[3] - fill[1], 1.5)
			rowsAfter(widget, { bossAnger = 0 })
			assert.are.same({}, shapes)
		end)

		it("gives each of several bosses a bar on whole pixels, the weakest first", function()
			local options = { [panel.mode.modOptions.difficulty] = "easy", [panel.mode.modOptions.bossCount] = 12 }
			for _, view in ipairs({ { 3840, 2160 }, { 1366, 768 } }) do
				viewX, viewY = view[1], view[2]
				hiddenHealth = {}
				publishBosses(
					{ [11] = 80, [12] = 0, [13] = 20.4, [14] = 100 },
					{ ["7"] = { notify = 1, percent = 0.6 } }
				)
				local widget = load(nil, options)
				local text = table.concat(rowsAfter(widget, { bossAnger = 100 }), "|")
				assert.are.same({ "20%", "80%", "100%" }, barTexts())
				-- the resistances make room for two rows of bars
				local list = (panel.resistanceRow + 2) .. " " .. panel.resistances.list
				assert.is_truthy(text:find(list, 1, true))
				assert.are.equal(8, #shapes)
				for _, shape in ipairs(shapes) do
					for number in shape:gmatch(" (%S+)") do
						local pixel = tonumber(number) * scale
						assert.are.near(math.floor(pixel + 0.5), pixel, 0.06 * scale) -- shapes hold a tenth
					end
				end

				hiddenHealth = { [11] = true, [13] = true, [14] = true }
				rowsAfter(widget)
				assert.are.same({}, barTexts())
				assert.are.equal(2, #shapes)
				hiddenHealth = {}

				local many = {}
				for unitID = 1, 12 do
					many[unitID] = 5 * unitID
				end
				publishBosses(many)
				rowsAfter(widget)
				assert.are.same({ "5%", "10%", "15%", "20%", "25%", "30%", "35%", "40%" }, barTexts())
			end
		end)

		it("reads the boss info only in a boss fight", function()
			publishBosses({ [11] = 50 })
			local widget = load()
			readParams = {}
			rowsAfter(widget, { bossAnger = 99 })
			assert.is_nil(readParams[names.bossInfo])
			rowsAfter(widget, { bossAnger = 100 })
			assert.is_true(readParams[names.bossInfo])
		end)

		it("restores what the boss resists after a reload, without a toast", function()
			publishBosses({ [11] = 50 }, {
				["7"] = { damage = 5, notify = 1, percent = 0.6 },
				["8"] = { damage = 1, notify = 0, percent = 0.1 },
				["9"] = { damage = 9, notify = 1, percent = 0.9 },
			})
			local widget = load()
			local row = panel.resistanceRow
			widget[panel.mode.event](widget, { type = events.bossResistance, number = 7 })
			for _ = 1, 2 do
				local text = table.concat(rowsAfter(widget), "|")
				local list = ("%d %s count=1|%d Spider|%d Tank"):format(row, panel.resistances.list, row + 1, row + 2)
				assert.is_truthy(text:find(list, 1, true))
				assert.is_nil(text:find(panel.resistances.toast, 1, true))
				publishBosses({ [11] = 40 }, { ["7"] = { damage = 5, notify = 1, percent = 0.7 } })
			end
		end)

		it("rebuilds a resistance toast in the new language", function()
			local widget = load()
			widget[panel.mode.event](widget, { type = events.bossResistance, number = 7 })
			widget:DrawScreen()
			widget:DrawScreen()
			assert.is_truthy(allText():find("Tank", 1, true))

			unitDefs[7].translatedHumanName = "Panzer"
			printed = {}
			widget:LanguageChanged()
			widget:DrawScreen()
			local text = allText()
			assert.is_nil(text:find("Tank", 1, true))
			-- in the panel's list and in the toast
			assert.are.equal(2, select(2, text:gsub("Panzer", "")))
		end)
	end)
end
