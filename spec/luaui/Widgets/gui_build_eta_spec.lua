local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Build ETA placement", function()
	it("keeps the text below the projected bar stack as the camera and bar height change", function()
		local distance, labelDistance = 300, 1051
		local drop, pitch = 8, 0.0
		local baseline, size = 0.0, 0.0
		local function noop() end
		local font = {
			Begin = noop,
			End = noop,
			Print = function(_, _, _, _, fontSize)
				size = fontSize
			end,
		}
		local env = SpecEnv.new({
			widget = {},
			UnitDefs = { [1] = { height = 20 } },
			FeatureDefs = {},
			BAR = {
				I18N = function(key)
					return key
				end,
			},
			WG = {
				fonts = {
					getFont = function()
						return font
					end,
				},
				healthbars = {
					getLabelDistance = function()
						return labelDistance
					end,
					getBuildBarLayout = function(_, x, y, z)
						return x, y + 50, z, drop, 8
					end,
				},
			},
			Spring = {
				GetGameSeconds = function()
					return 1
				end,
				GetSpectatingState = function()
					return true, true
				end,
				GetLocalAllyTeamID = function()
					return 0
				end,
				GetViewGeometry = function()
					return 1920, 1080
				end,
				GetAllUnits = function()
					return { 12 }
				end,
				GetUnitDefID = function()
					return 1
				end,
				GetUnitIsBeingBuilt = function()
					return true, 0.56
				end,
				GetUnitViewPosition = function()
					return 100, 0, 100
				end,
				IsGUIHidden = function()
					return false
				end,
				GetCameraPosition = function()
					return 100, distance, 100
				end,
				GetCameraRotation = function()
					return pitch, 0, 0
				end,
				GetCameraVectors = function()
					return { up = { 0, math.cos(pitch), -math.sin(pitch) } }
				end,
				WorldToScreenCoords = function(_, y, z)
					return 500, 500 + 5 * (y * math.cos(pitch) - (z - 100) * math.sin(pitch))
				end,
			},
			gl = {
				Color = noop,
				PushMatrix = noop,
				PopMatrix = noop,
				Translate = function(_, y)
					baseline = y
				end,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/gui_build_eta.lua")
		env.widget:Initialize()
		env.widget:DrawScreenEffects()
		assert.are.equal(704, baseline + size)

		pitch = math.pi / 2
		drop = 24
		env.widget:DrawScreenEffects()
		assert.near(374, baseline + size, 0.001)

		-- If there is no room below the stack, use its top edge.
		drop = 96
		env.widget:DrawScreenEffects()
		assert.near(546, baseline, 0.001)

		drop = 24
		distance = 1020
		size = 0
		env.widget:DrawScreenEffects()
		assert.is_true(size > 0)

		distance = 1052
		size = 0
		env.widget:DrawScreenEffects()
		assert.are.equal(0, size)

		labelDistance = 750
		distance = 999
		size = 0
		env.widget:DrawScreenEffects()
		assert.is_true(size > 0)
		local previousSize = size

		env.WG.healthbars = nil
		size = 0
		env.widget:DrawScreenEffects()
		assert.are.equal(previousSize, size)
		assert.near(465, baseline, 0.001)
	end)

	it("keeps the ETA of a unit that is transferred while under construction", function()
		local printed, unitAllyTeam = 0, 0
		local seconds, progress, text = 1, 0.5, ""
		local function noop() end
		local font = {
			Begin = noop,
			End = noop,
			Print = function(_, etaText)
				printed = printed + 1
				text = etaText
			end,
		}
		local env = SpecEnv.new({
			widget = {},
			UnitDefs = { [1] = { height = 20 } },
			FeatureDefs = {},
			BAR = {
				I18N = function(key)
					return key
				end,
			},
			WG = {
				fonts = {
					getFont = function()
						return font
					end,
				},
			},
			Spring = {
				GetGameSeconds = function()
					return seconds
				end,
				GetGameFrame = function()
					return seconds * 30
				end,
				GetSpectatingState = function()
					return false, false
				end,
				GetLocalAllyTeamID = function()
					return 0
				end,
				GetViewGeometry = function()
					return 1920, 1080
				end,
				GetAllUnits = function()
					return {}
				end,
				GetUnitAllyTeam = function()
					return unitAllyTeam
				end,
				GetUnitIsBeingBuilt = function()
					return true, progress
				end,
				GetUnitViewPosition = function()
					return 100, 0, 100
				end,
				IsGUIHidden = function()
					return false
				end,
				GetCameraPosition = function()
					return 100, 300, 100
				end,
				WorldToScreenCoords = function()
					return 500, 500
				end,
			},
			gl = { Color = noop, PushMatrix = noop, PopMatrix = noop, Translate = noop },
		})
		SpecEnv.include(env, "luaui/Widgets/gui_build_eta.lua")
		env.widget:Initialize()

		local function transfer(newAllyTeam)
			printed = 0
			env.widget:MetaUnitRemoved(12, 1, 0)
			unitAllyTeam = newAllyTeam
			env.widget:MetaUnitAdded(12, 1, 1)
			env.widget:DrawScreenEffects()
			return printed
		end
		assert.are.equal(1, transfer(0))
		assert.are.equal(0, transfer(1)) -- captured by an enemy

		-- the first update comes in the game second of the transfer, then the unit is reclaimed
		seconds = 2
		transfer(0)
		env.widget:Update()
		for _ = 1, 2 do
			seconds, progress = seconds + 1, progress - 0.125
			env.widget:Update()
		end
		env.widget:DrawScreenEffects()
		assert.is_truthy(text:find("00:02", 1, true))
	end)
end)
