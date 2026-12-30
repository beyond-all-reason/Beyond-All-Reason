-- The unsynced half of game_autocolors: when it tells LuaUI that team colors changed.

local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local MY_PLAYER, GAIA_TEAM = 7, 2

describe("game_autocolors", function()
	local env ---@type table
	local config ---@type table
	local colors ---@type table
	local announced ---@type table
	local spectating ---@type boolean

	-- Two players on opposite sides and gaia, in simple team colors.
	before_each(function()
		config = { SimpleTeamColors = 1, SimpleTeamColorsEnemyB = 100 }
		colors = { [0] = { 0, 0, 0 }, { 0, 0, 0 }, { 0, 0, 0 } }
		announced = {}
		spectating = false

		local function zero()
			return 0
		end
		local function never()
			return false
		end
		local luaUI = {
			TeamColorsChanged = function()
				announced[#announced + 1] = { unpack(colors[1]) }
			end,
		}

		env = SpecEnv.new({
			gadget = {},
			gadgetHandler = { IsSyncedCode = never },
			BAR = {
				Utilities = {
					GetAllyTeamList = function()
						return { 0, 1 }
					end,
					Gametype = { IsPvE = never, IsFFA = never, IsTeams = never },
				},
			},
			Script = {
				LuaUI = setmetatable({}, {
					__call = function(_, name)
						return luaUI[name] ~= nil
					end,
					__index = luaUI,
				}),
			},
			Spring = {
				GetModOptions = function()
					return { teamcolors_anonymous_mode = "disabled", teamcolors_icon_dev_mode = "disabled" }
				end,
				GetGaiaTeamID = function()
					return GAIA_TEAM
				end,
				GetTeamList = function(allyTeamID)
					return allyTeamID and { allyTeamID } or { 0, 1, GAIA_TEAM }
				end,
				GetAllyTeamList = function()
					return { 0, 1, 2 }
				end,
				GetTeamInfo = function(teamID)
					return nil, nil, nil, nil, nil, teamID
				end,
				GetTeamLuaAI = never,
				GetLocalAllyTeamID = zero,
				GetLocalTeamID = zero,
				GetLocalPlayerID = function()
					return MY_PLAYER
				end,
				GetSpectatingState = function()
					return spectating
				end,
				GetConfigInt = function(key, default)
					return config[key] or default
				end,
				SetConfigInt = function(key, value)
					config[key] = value
				end,
				GetTeamColor = function(teamID)
					return unpack(colors[teamID])
				end,
				SetTeamColor = function(teamID, r, g, b)
					colors[teamID] = { r, g, b }
				end,
			},
		})
		SpecEnv.include(env, "luarules/gadgets/game_autocolors.lua")
		announced = {}
	end)

	it("announces the true colors once when the player starts spectating", function()
		local simpleColor = colors[1]

		spectating = true
		env.gadget:PlayerChanged(MY_PLAYER)

		assert.equal(1, #announced)
		assert.same(colors[1], announced[1])
		assert.are_not.same(simpleColor, colors[1])
	end)

	it("announces a requested recolor only when a color differs", function()
		config.UpdateTeamColors = 1
		env.gadget:Update()
		assert.equal(0, config.UpdateTeamColors)
		assert.equal(0, #announced)

		config.UpdateTeamColors = 1
		config.SimpleTeamColorsEnemyB = 200
		env.gadget:Update()
		assert.equal(1, #announced)
	end)
end)
