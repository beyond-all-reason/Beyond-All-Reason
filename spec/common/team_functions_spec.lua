local SpecEnv = VFS.Include("spec/support/spec_env.lua")

-- Every ally team is a list of teams, each a number of players or the name of the Lua AI that runs it.
-- Team and ally team IDs count up from 0 in that order and gaia comes last.
local function loadTeamFunctions(allyTeams, options)
	options = options or {}

	local teams = {} ---@type table<integer, { allyTeamID: number, controller: number|string }>
	local allyTeamIDs, teamLists = {}, {}
	for index, allyTeam in ipairs(allyTeams) do
		local allyTeamID = index - 1
		allyTeamIDs[index] = allyTeamID
		teamLists[allyTeamID] = {}
		for _, controller in ipairs(allyTeam) do
			local teamID = #teams + 1
			teams[teamID] = { allyTeamID = allyTeamID, controller = controller }
			table.insert(teamLists[allyTeamID], teamID - 1)
		end
	end

	local gaiaTeamID, gaiaAllyTeamID = #teams, #allyTeams
	teams[gaiaTeamID + 1] = { allyTeamID = gaiaAllyTeamID, controller = 0 }
	table.insert(allyTeamIDs, gaiaAllyTeamID)
	teamLists[gaiaAllyTeamID] = { gaiaTeamID }

	local env = SpecEnv.new({
		includes = { ["common/holidays.lua"] = options.holidays or {} },
		Script = options.script or {
			GetName = function()
				return options.luaState or "LuaRules"
			end,
		},
		Spring = {
			GetModOptions = function()
				return options.modOptions or {}
			end,
			GetGameRulesParam = function(name)
				return name == "startPlayerCount" and options.startPlayerCount or nil
			end,
			GetGaiaTeamID = function()
				return gaiaTeamID
			end,
			GetTeamInfo = function(teamID)
				local team = teams[teamID + 1]
				return teamID, 0, false, type(team.controller) == "string", "armada", team.allyTeamID
			end,
			GetAllyTeamList = function()
				return allyTeamIDs
			end,
			GetTeamList = function(allyTeamID)
				return teamLists[allyTeamID]
			end,
			GetTeamLuaAI = function(teamID)
				local controller = teams[teamID + 1].controller
				return type(controller) == "string" and controller or nil
			end,
			GetPlayerList = function(teamID)
				local players = {}
				for playerID = 1, teams[teamID + 1].controller do
					players[playerID] = playerID
				end
				return players
			end,
			GetTeamResources = function(_, resource)
				if resource == "metal" then
					return 1, 2, 3, 4, 5, 6, 7, 8, 9
				end
			end,
			GetTeamRulesParam = function(_, name)
				return name == "hiddenMetalPull" and 10 or nil
			end,
		},
	})
	return SpecEnv.include(env, "common/springUtilities/teamFunctions.lua")
end

local GAME_TYPES = {
	"IsSinglePlayer",
	"Is1v1",
	"IsTeams",
	"IsBigTeams",
	"IsSmallTeams",
	"IsRaptors",
	"IsScavengers",
	"IsPvE",
	"IsCoop",
	"IsFFA",
	"IsSandbox",
}

local function gameTypes(teamFunctions)
	local matching = {}
	for _, name in ipairs(GAME_TYPES) do
		if teamFunctions.Gametype[name]() then
			matching[#matching + 1] = name
		end
	end
	return matching
end

describe("common.teamFunctions", function()
	describe("Gametype", function()
		it("is 1v1 for two single teams", function()
			assert.are.same({ "Is1v1" }, gameTypes(loadTeamFunctions({ { 1 }, { 1 } })))
		end)

		it("is small teams up to four a side", function()
			assert.are.same(
				{ "IsTeams", "IsSmallTeams" },
				gameTypes(loadTeamFunctions({ { 1, 1, 1, 1 }, { 1, 1, 1, 1 } }))
			)
		end)

		it("is big teams when one side has five", function()
			assert.are.same(
				{ "IsTeams", "IsBigTeams" },
				gameTypes(loadTeamFunctions({ { 1, 1, 1, 1 }, { 1, 1, 1, 1, 1 } }))
			)
		end)

		it("is FFA for three ally teams", function()
			assert.are.same({ "IsFFA" }, gameTypes(loadTeamFunctions({ { 1 }, { 1 }, { 1 } })))
		end)

		it("is a sandbox for one player alone", function()
			assert.are.same({ "IsSinglePlayer", "IsSandbox" }, gameTypes(loadTeamFunctions({ { 1 } })))
		end)

		it("is coop for people against AIs", function()
			assert.are.same(
				{ "IsTeams", "IsSmallTeams", "IsCoop" },
				gameTypes(loadTeamFunctions({ { 1, 1 }, { "SimpleAI", "SimpleAI" } }))
			)
		end)

		it("tells which holidays are running", function()
			local teamFunctions = loadTeamFunctions({ { 1 } }, {
				modOptions = { date_day = 24, date_month = 12, date_year = 2026 },
				holidays = {
					xmas = { firstDay = { day = 12, month = 12 }, lastDay = { day = 31, month = 12 } },
					halloween = { firstDay = { day = 17, month = 10 }, lastDay = { day = 31, month = 10 } },
				},
			})

			assert.are.same({ xmas = true, halloween = false }, teamFunctions.Gametype.GetCurrentHolidays())
		end)
	end)

	describe("PvE teams", function()
		it("finds the Raptors and leaves them out of the ally teams", function()
			local teamFunctions = loadTeamFunctions({ { 1, 1 }, { "RaptorsAI" } })

			assert.are.same({ "IsTeams", "IsSmallTeams", "IsRaptors", "IsPvE", "IsCoop" }, gameTypes(teamFunctions))
			assert.are.equal(2, teamFunctions.GetRaptorTeamID())
			assert.are.equal(1, teamFunctions.GetRaptorAllyTeamID())
			assert.are.same({ 0 }, teamFunctions.GetAllyTeamList())
			assert.are.equal(1, teamFunctions.GetAllyTeamCount())
		end)

		it("finds the Scavengers", function()
			local teamFunctions = loadTeamFunctions({ { "ScavengersAI" }, { 1 } })

			assert.are.same({ "IsSinglePlayer", "IsScavengers", "IsPvE" }, gameTypes(teamFunctions))
			assert.are.equal(0, teamFunctions.GetScavTeamID())
			assert.are.equal(0, teamFunctions.GetScavAllyTeamID())
			assert.are.same({ 1 }, teamFunctions.GetAllyTeamList())
		end)

		it("tells for each team whether Raptors or Scavengers run it", function()
			local teamFunctions =
				loadTeamFunctions({ { 1 }, { "SimpleAI" }, { "RaptorsAI" }, { "ScavengersAI", "ScavengersAI" } })

			assert.is_false(teamFunctions.IsPvETeam(0))
			assert.is_false(teamFunctions.IsPvETeam(1))
			assert.is_true(teamFunctions.IsPvETeam(2))
			assert.is_true(teamFunctions.IsPvETeam(3))
			assert.is_true(teamFunctions.IsPvETeam(4))
		end)
	end)

	describe("GetPlayerCount", function()
		it("counts the players on every team", function()
			assert.are.equal(3, loadTeamFunctions({ { 1 }, { 2 } }).GetPlayerCount())
		end)

		it("is 0 in an AI-only game", function()
			local teamFunctions = loadTeamFunctions({ { "SimpleAI" }, { "SimpleAI" } })

			assert.are.equal(0, teamFunctions.GetPlayerCount())
			assert.is_false(teamFunctions.Gametype.IsSinglePlayer())
		end)

		it("keeps counting players who resigned when LuaUI reloads", function()
			local onePlayer = loadTeamFunctions({ { 0 }, { "SimpleAI" } }, { luaState = "LuaUI", startPlayerCount = 1 })
			assert.are.equal(1, onePlayer.GetPlayerCount())
			assert.is_true(onePlayer.Gametype.IsSinglePlayer())

			local lastOfTwo = loadTeamFunctions({ { 1 }, { 0 } }, { luaState = "LuaUI", startPlayerCount = 2 })
			assert.are.equal(2, lastOfTwo.GetPlayerCount())
			assert.is_false(lastOfTwo.Gametype.IsSinglePlayer())
		end)

		it("counts players who joined after the start", function()
			local teamFunctions = loadTeamFunctions({ { 1 }, { 2 } }, { luaState = "LuaUI", startPlayerCount = 2 })

			assert.are.equal(3, teamFunctions.GetPlayerCount())
		end)

		it("counts the players of the moment in LuaUI without a start count", function()
			assert.are.equal(1, loadTeamFunctions({ { 1 } }, { luaState = "LuaUI" }).GetPlayerCount())
		end)

		it("counts the players of the moment in LuaRules", function()
			assert.are.equal(0, loadTeamFunctions({ { 0 } }, { startPlayerCount = 1 }).GetPlayerCount())
		end)

		it("counts the players of the moment in the defs parser, which has no Script.GetName", function()
			assert.are.equal(1, loadTeamFunctions({ { 1 } }, { script = {}, startPlayerCount = 2 }).GetPlayerCount())
		end)
	end)

	it("adds the hidden pull of the resource to the engine's pull", function()
		local teamFunctions = loadTeamFunctions({ { 1 } })

		assert.are.same({ 1, 2, 13, 4, 5, 6, 7, 8, 9 }, { teamFunctions.GetTeamRealResources(0, "metal") })
		assert.is_nil(teamFunctions.GetTeamRealResources(0, "energy"))
	end)
end)
