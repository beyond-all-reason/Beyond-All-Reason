local SpecEnv = require("spec/support/spec_env")

local GAIA_TEAM = 4

local function noop() end

local function loadGadget(teamList, aiTeams)
	local env = SpecEnv.new({
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
			RegisterLuaMsg = noop,
		},
		SendToUnsynced = noop,
		BAR = {
			Utilities = {
				Gametype = {
					IsFFA = function()
						return false
					end,
				},
				IsPvETeam = function()
					return false
				end,
			},
		},
		UnitDefNames = { armcom = { id = 1 } },
		Game = { startPosType = 2 },
		Spring = {
			GetModOptions = function()
				return {}
			end,
			GetTeamList = function()
				return teamList
			end,
			GetGaiaTeamID = function()
				return GAIA_TEAM
			end,
			GetPlayerList = function()
				return {}
			end,
			GetTeamInfo = function(teamID)
				return teamID, 0, false, aiTeams[teamID] or false, "armada", 0
			end,
			GetSideData = function()
				return "armcom"
			end,
			GetTeamRulesParam = function()
				return 1
			end,
			GetAllyTeamStartBox = function()
				return 0, 0, 4000, 4000
			end,
			GetTeamStartPosition = function()
				return 100, 0, 100
			end,
			GetGroundHeight = function()
				return 0
			end,
			SetLogSectionFilterLevel = noop,
			SetGameRulesParam = noop,
			SetTeamRulesParam = noop,
			SetTeamStartPosition = noop,
			CreateUnit = noop,
		},
		includes = {
			["common/lib_startpoint_guesser.lua"] = {},
			["luarules/gadgets/include/startbox_utilities.lua"] = {},
		},
	})
	SpecEnv.include(env, "luarules/gadgets/game_initial_spawn.lua")
	env.gadget:Initialize()

	return env
end

describe("game_initial_spawn", function()
	it("guesses for the AI teams first, both groups in team list order", function()
		local cases = {
			{ aiTeams = { [0] = true, [2] = true, [3] = true }, expected = { 0, 2, 3, 1, 5 } },
			{ aiTeams = { [1] = true, [3] = true }, expected = { 1, 3, 0, 2, 5 } },
		}
		for _, case in ipairs(cases) do
			local env = loadGadget({ 0, 1, 2, 3, GAIA_TEAM, 5 }, case.aiTeams)
			local guessed = {}
			env.GuessStartSpot = function(teamID)
				guessed[#guessed + 1] = teamID
				return 100, 100
			end

			env.gadget:GameStart()

			assert.are.same(case.expected, guessed)
		end
	end)
end)
