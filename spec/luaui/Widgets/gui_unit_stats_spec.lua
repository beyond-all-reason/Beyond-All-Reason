local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Unit Stats", function()
	---@type any, any, any, any, any, any, any, any, any, any, any
	local widget, WG, weaponDefs, weaponState, experience, maxHealth, armoredMultiple, team, language, frame, printed

	local UNIT = 7
	local noop = function() end

	local function weaponDef(id, name, fields)
		local def = {
			id = id,
			name = name,
			description = name,
			type = "Cannon",
			range = 500,
			reload = 2,
			accuracy = 0.1,
			targetMoveError = 0.2,
			salvoSize = 1,
			salvoDelay = 0.1,
			projectiles = 1,
			interceptor = 0,
			coverageRange = 0,
			damageAreaOfEffect = 8,
			edgeEffectiveness = 0,
			metalCost = 0,
			energyCost = 0,
			customParams = { weapons_group = "0" },
			damages = { [0] = 100, 100, paralyzeDamageTime = 0, impulseFactor = 0, craterBoost = 0 },
		}
		for key, value in pairs(fields or {}) do
			def[key] = value
		end
		return def
	end

	before_each(function()
		widget, printed = {}, {}
		weaponState = { range = 500, reloadTimeXP = 2, accuracy = 0.1, targetMoveError = 0.2 }
		experience, maxHealth, armoredMultiple, team, language, frame = 0, 1000, 1, 1, "en", 100

		local font = setmetatable({
			GetTextWidth = function(_, text)
				return #text
			end,
			Print = function(_, text)
				printed[#printed + 1] = text
			end,
		}, {
			__index = function()
				return noop
			end,
		})
		WG = {
			fonts = {
				getFont = function()
					return font, 16
				end,
			},
			FlowUI = {
				elementPadding = 6,
				elementCorner = 6,
				clampedOpacity = 1,
				Draw = { RectRound = noop, Element = noop, Unit = noop },
			},
			buildmenu = {},
		}

		weaponDefs = {
			[0] = weaponDef(0, "none", { customParams = {} }),
			-- the munition has numbers of its own
			weaponDef(1, "rocket", {
				customParams = { weapons_group = "0", speceffect = "split", speceffect_def = "munition" },
			}),
			weaponDef(2, "munition", { range = 100, accuracy = 0.7, targetMoveError = 0.9 }),
			weaponDef(3, "boom", { customParams = {} }),
		}
		local unitDef = setmetatable({
			name = "veteran",
			translatedHumanName = "Veteran",
			health = 1000,
			armorType = 0,
			armoredMultiple = 1,
			buildSpeed = 0,
			cantBeTransported = true,
			customParams = {},
			weapons = { { weaponDef = 1 } },
			selfDExplosion = "boom",
			deathExplosion = "boom",
			isBuilding = true,
		}, {
			__index = function(_, key)
				return (key:find("Distance") or key:find("Cost") or key == "buildTime") and 0 or nil
			end,
		})

		local env = SpecEnv.new({
			widget = widget,
			widgetHandler = { AddAction = noop },
			WG = WG,
			UnitDefs = { unitDef },
			WeaponDefs = weaponDefs,
			WeaponDefNames = { rocket = weaponDefs[1], munition = weaponDefs[2], boom = weaponDefs[3] },
			Game = { gameSpeed = 30, gameName = "bar", armorTypes = { [0] = "default", "vtol", default = 0, vtol = 1 } },
			GL = {},
			gl = {
				GetViewSizes = function()
					return 1920, 1080
				end,
				CreateList = function(draw)
					draw()
					return 1
				end,
				CreateTexture = function()
					return {}
				end,
				DeleteList = noop,
				DeleteTexture = noop,
				CallList = noop,
				PushMatrix = noop,
				PopMatrix = noop,
				Translate = noop,
				Color = noop,
				R2tHelper = {
					RenderInRect = function(_, _, _, _, _, draw)
						draw()
					end,
					BlendTexRect = noop,
				},
			},
			BAR = {
				-- a language's table holds only what is translated, a single key falls back to English
				I18N = function(key)
					if key == "ui.unitstats" then
						return { exp = language .. "exp" }
					end
					return language .. key:match("[^.]+$")
				end,
				Utilities = {
					ConvertColor = function()
						return ""
					end,
				},
			},
			table = {
				new = function()
					return {}
				end,
				sortStable = table.sort,
			},
			math = {
				bit_and = function()
					return 0
				end,
			},
			Spring = {
				GetSelectedUnits = function()
					return { UNIT }
				end,
				GetSelectedUnitsCount = function()
					return 1
				end,
				GetSpectatingState = function()
					return true
				end,
				GetModOptions = function()
					return { experimentalshields = "", teamcolors_anonymous_mode = "disabled" }
				end,
				GetConfigFloat = function(_, default)
					return default
				end,
				GetViewGeometry = function()
					return 1920, 1080
				end,
				GetLocalTeamID = function()
					return 0
				end,
				GetTeamInfo = function(teamID)
					return teamID, teamID
				end,
				GetPlayerInfo = function(playerID)
					return "player" .. playerID
				end,
				GetTeamColor = function()
					return 1, 1, 1
				end,
				GetGameRulesParam = noop,
				IsUserWriting = noop,
				GetModKeyState = function()
					return false, false, false, false
				end,
				GetMouseState = function()
					return 500, 500
				end,
				TraceScreenRay = noop,
				GetActiveCommand = noop,
				ValidUnitID = function()
					return true
				end,
				GetUnitDefID = function()
					return 1
				end,
				GetUnitTeam = function()
					return team
				end,
				GetUnitExperience = function()
					return experience
				end,
				GetUnitSensorRadius = function()
					return 0
				end,
				GetUnitWeaponState = function(_, _, key)
					return weaponState[key]
				end,
				GetUnitWeaponDamages = noop,
				GetUnitRulesParam = noop,
				GetUnitIsBeingBuilt = function()
					return false, 1
				end,
				GetUnitHealth = function()
					return maxHealth, maxHealth
				end,
				GetUnitArmored = function()
					return false, armoredMultiple
				end,
				GetGameFrame = function()
					return frame
				end,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/gui_unit_stats.lua")
		widget:Initialize()
	end)

	local function show()
		printed = {}
		frame = frame + 10
		WG.unitstats.showUnit(UNIT)
		widget:DrawScreen()
		return table.concat(printed, "\n")
	end

	it("shows what experience did to the weapon the unit has, not to its munition", function()
		experience = 1
		maxHealth = 1500
		weaponState = { range = 750, reloadTimeXP = 1, accuracy = 0.05, targetMoveError = 0.15 }
		local text = show()
		assert.truthy(text:find("+50% enhealth", 1, true))
		assert.truthy(text:find("+50% enaccuracy, +25% enaim, +100% enfirerate, +50% enrange", 1, true))
		assert.truthy(text:find("750 enrange", 1, true))
	end)

	it("adds the munitions of a cluster weapon to its damage", function()
		weaponDefs[1].customParams = { weapons_group = "0", cluster_def = "munition", cluster_number = "5" }
		local text = show()
		assert.truthy(text:find("600", 1, true)) -- 100 + 5 * 100
		assert.truthy(text:find("default = %D*100%%")) -- of the shell alone
	end)

	it("handles an error that experience took away completely", function()
		experience = 1
		weaponState.accuracy, weaponState.targetMoveError = 0, 0
		assert.truthy(show():find("+100% enaccuracy, +100% enaim, +0% enfirerate, +0% enrange", 1, true))
	end)

	it("shows no experience line for an enemy, but the health bonus that is known", function()
		experience, weaponState = nil, {}
		assert.is_nil(show():find("enexp", 1, true))

		maxHealth = 1100
		widget:PlayerChanged()
		local text = show()
		assert.truthy(text:find("+10% enhealth", 1, true))
		assert.is_nil(text:find("enaccuracy", 1, true))
	end)

	it("shows the armored health, but not of a unit that takes no damage while armored", function()
		armoredMultiple = 0.25
		assert.truthy(show():find("enmaxhp: 4000 (+300%)", 1, true))

		armoredMultiple = 0
		widget:PlayerChanged()
		local text = show()
		assert.truthy(text:find("enmaxhp: 1000", 1, true))
		assert.is_nil(text:find("enclosed", 1, true))
	end)

	it("keeps the armor class apart from its label", function()
		assert.truthy(show():find("enclass default", 1, true))
	end)

	it("follows a change of owner", function()
		assert.truthy(show():find("player1", 1, true))
		assert.equal("", show()) -- cached
		team = 2
		assert.truthy(show():find("player2", 1, true))
	end)

	it("follows a change of language", function()
		assert.truthy(show():find("enarmor:", 1, true))
		language = "de"
		widget:LanguageChanged()
		local text = show()
		assert.truthy(text:find("dearmor:", 1, true))
		assert.is_nil(text:find("enarmor:", 1, true))
	end)
end)
