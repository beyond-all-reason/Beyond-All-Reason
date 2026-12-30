local MissionSpecEnv = require("mission_api.spec_helper")

local base64 = VFS.Include("common/luaUtilities/base64.lua")

local env = MissionSpecEnv.new()

local function readGameSetup()
	return MissionSpecEnv.include(env, "luarules/mission_api/game_setup.lua")
end

-- The client writes missionoptions as JSON, compressed with zlib, then base64url encoded.
local function encodeMissionOptions(json)
	return base64.Encode(VFS.ZlibCompress(json))
end

local function sortedIDs(byID)
	local ids = table.keys(byID)
	table.sort(ids)
	return ids
end

-- Return shapes follow Spring.GetTeamInfo and Spring.GetAllyTeamInfo in rts/Lua/LuaSyncedRead.cpp.
local function withGameSetup(setup)
	env.Spring.GetModOptions = function()
		return setup.modOptions
	end
	env.Spring.GetTeamList = function()
		return sortedIDs(setup.teams)
	end
	-- Gaia's team and allyteam come after the start script's.
	local gaiaTeamID = #sortedIDs(setup.teams)
	local gaiaAllyTeamID = #sortedIDs(setup.allyTeams)
	env.Spring.GetTeamInfo = function(teamID, getTeamKeys)
		local team = setup.teams[teamID]
		return teamID, 0, false, false, "armada", team.allyTeam, 1, getTeamKeys and team.keys or nil
	end
	env.Spring.GetAllyTeamList = function()
		local allyTeamIDs = sortedIDs(setup.allyTeams)
		allyTeamIDs[#allyTeamIDs + 1] = gaiaAllyTeamID
		return allyTeamIDs
	end
	env.Spring.GetAllyTeamInfo = function(allyTeamID)
		local allyTeam = setup.allyTeams[allyTeamID]
		return allyTeam and allyTeam.keys or {}
	end
	env.Spring.GetTeamAllyTeamID = function(teamID)
		return teamID == gaiaTeamID and gaiaAllyTeamID or setup.teams[teamID].allyTeam
	end
	env.Spring.GetGaiaTeamID = function()
		return gaiaTeamID
	end
end

describe("mission_api.game_setup", function()
	---@type table, table
	local saved, logged

	before_each(function()
		saved = {
			GetModOptions = env.Spring.GetModOptions,
			GetTeamList = env.Spring.GetTeamList,
			GetTeamInfo = env.Spring.GetTeamInfo,
			GetAllyTeamList = env.Spring.GetAllyTeamList,
			GetAllyTeamInfo = env.Spring.GetAllyTeamInfo,
			GetGaiaTeamID = env.Spring.GetGaiaTeamID,
			GetTeamAllyTeamID = env.Spring.GetTeamAllyTeamID,
			Log = env.Spring.Log,
		}
		logged = {}
		env.Spring.Log = function(_, level, message)
			logged[#logged + 1] = { level = level, message = message }
		end
	end)

	after_each(function()
		for name, fn in pairs(saved) do
			env.Spring[name] = fn
		end
	end)

	describe("Read", function()
		it("reads the entry point, options and saved variables from missionoptions", function()
			withGameSetup({
				modOptions = {
					missionoptions = encodeMissionOptions(
						[[{"entryPoint":"missions/landfall/mission.lua","options":{"fogOfWar":true},"variables":{"totalKills":123,"foundPortal":true}}]]
					),
				},
				teams = { [0] = { allyTeam = 0, keys = { name = "player" } } },
				allyTeams = { [0] = { keys = { name = "goodies" } } },
			})

			local gameSetup = readGameSetup()

			assert.are.equal("missions/landfall/mission.lua", gameSetup.entryPoint)
			assert.are.same({ fogOfWar = true }, gameSetup.options)
			assert.are.same({ totalKills = 123, foundPortal = true }, gameSetup.savedVariables)
		end)

		it("reads the difficulty name from missionoptions", function()
			withGameSetup({
				modOptions = {
					missionoptions = encodeMissionOptions([[{"entryPoint":"mission.lua","difficulty":"Hard"}]]),
				},
				teams = { [0] = { allyTeam = 0, keys = { name = "player" } } },
				allyTeams = { [0] = { keys = { name = "goodies" } } },
			})

			assert.are.equal("Hard", readGameSetup().difficulty)
		end)

		it("is in editor mode only when missionoptions says so", function()
			local function editorModeFor(json)
				withGameSetup({
					modOptions = { missionoptions = encodeMissionOptions(json) },
					teams = { [0] = { allyTeam = 0, keys = { name = "player" } } },
					allyTeams = { [0] = { keys = { name = "goodies" } } },
				})
				return readGameSetup().editorMode
			end

			assert.is_true(editorModeFor([[{"entryPoint":"mission.lua","editorMode":true}]]))
			assert.is_false(editorModeFor([[{"entryPoint":"mission.lua"}]]))
		end)

		it("gives empty options and variables when missionoptions has none", function()
			withGameSetup({
				modOptions = { missionoptions = encodeMissionOptions([[{"entryPoint":"mission.lua"}]]) },
				teams = { [0] = { allyTeam = 0, keys = { name = "player" } } },
				allyTeams = { [0] = { keys = { name = "goodies" } } },
			})

			local gameSetup = readGameSetup()

			assert.are.same({}, gameSetup.options)
			assert.are.same({}, gameSetup.savedVariables)
		end)

		it("maps team and alliance names to IDs and back, skipping sections without a name", function()
			withGameSetup({
				modOptions = { missionoptions = encodeMissionOptions([[{"entryPoint":"mission.lua"}]]) },
				teams = {
					[0] = { allyTeam = 0, keys = { name = "player" } },
					[1] = { allyTeam = 0, keys = { name = "ally1" } },
					[2] = { allyTeam = 1, keys = { name = "mainEnemy" } },
					[3] = { allyTeam = 2, keys = {} },
				},
				allyTeams = {
					[0] = { keys = { name = "goodies" } },
					[1] = { keys = { name = "enemies" } },
					[2] = { keys = {} },
				},
			})

			local gameSetup = readGameSetup()

			assert.are.same({
				[0] = "player",
				[1] = "ally1",
				[2] = "mainEnemy",
				[4] = "gaia",
				player = 0,
				ally1 = 1,
				mainEnemy = 2,
				gaia = 4,
			}, gameSetup.teams)
			assert.are.same(
				{ [0] = "goodies", [1] = "enemies", [3] = "gaia", goodies = 0, enemies = 1, gaia = 3 },
				gameSetup.alliances
			)
		end)

		it("records each allyteam's dummy team and leaves it out of the names", function()
			withGameSetup({
				modOptions = { missionoptions = encodeMissionOptions([[{"entryPoint":"mission.lua"}]]) },
				teams = {
					[0] = { allyTeam = 0, keys = { name = "player" } },
					[1] = { allyTeam = 0, keys = { dummy = "1" } },
					[2] = { allyTeam = 1, keys = { name = "mainEnemy" } },
					[3] = { allyTeam = 1, keys = { dummy = "true" } },
				},
				allyTeams = {
					[0] = { keys = { name = "goodies" } },
					[1] = { keys = { name = "enemies" } },
				},
			})

			local gameSetup = readGameSetup()

			assert.are.same({ [0] = 1, [1] = 3 }, gameSetup.dummyTeams)
			assert.are.same(
				{ [0] = "player", [2] = "mainEnemy", [4] = "gaia", player = 0, mainEnemy = 2, gaia = 4 },
				gameSetup.teams
			)
		end)

		it("has no errors for a start script a mission can run under", function()
			withGameSetup({
				modOptions = { missionoptions = encodeMissionOptions([[{"entryPoint":"mission.lua"}]]) },
				teams = { [0] = { allyTeam = 0, keys = { name = "player" } } },
				allyTeams = { [0] = { keys = { name = "goodies" } } },
			})

			assert.are.same({}, readGameSetup().errors)
		end)

		it("gives an error for a team named 'gaia' and keeps the name for Gaia's team", function()
			withGameSetup({
				modOptions = { missionoptions = encodeMissionOptions([[{"entryPoint":"mission.lua"}]]) },
				teams = {
					[0] = { allyTeam = 0, keys = { name = "player" } },
					[1] = { allyTeam = 1, keys = { name = "gaia" } },
				},
				allyTeams = { [0] = { keys = { name = "goodies" } }, [1] = { keys = {} } },
			})

			local gameSetup = readGameSetup()

			assert.are.same({ [0] = "player", [2] = "gaia", player = 0, gaia = 2 }, gameSetup.teams)
			assert.are.same({ "Team 1 is named 'gaia', the name reserved for Gaia" }, gameSetup.errors)
			assert.are.same({}, logged)
		end)

		it("gives an error and no Gaia name when the start script sets luagaia=0", function()
			withGameSetup({
				modOptions = { missionoptions = encodeMissionOptions([[{"entryPoint":"mission.lua"}]]) },
				teams = { [0] = { allyTeam = 0, keys = { name = "player" } } },
				allyTeams = { [0] = { keys = { name = "goodies" } } },
			})
			-- Spring.GetGaiaTeamID returns nothing without Gaia, see rts/Lua/LuaSyncedRead.cpp.
			env.Spring.GetGaiaTeamID = function() end

			local gameSetup = readGameSetup()

			assert.are.same({ [0] = "player", player = 0 }, gameSetup.teams)
			assert.are.same({ "Missions need Gaia's team, but the start script sets luagaia=0" }, gameSetup.errors)
			assert.are.same({ [0] = "goodies", goodies = 0 }, gameSetup.alliances)
		end)

		it("gives an error for an allyteam named 'gaia' and keeps the name for Gaia's allyteam", function()
			withGameSetup({
				modOptions = { missionoptions = encodeMissionOptions([[{"entryPoint":"mission.lua"}]]) },
				teams = {
					[0] = { allyTeam = 0, keys = { name = "player" } },
					[1] = { allyTeam = 1, keys = { name = "enemy" } },
				},
				allyTeams = { [0] = { keys = { name = "goodies" } }, [1] = { keys = { name = "gaia" } } },
			})

			local gameSetup = readGameSetup()

			assert.are.same({ [0] = "goodies", [2] = "gaia", goodies = 0, gaia = 2 }, gameSetup.alliances)
			assert.are.same({ "Allyteam 1 is named 'gaia', the name reserved for Gaia" }, gameSetup.errors)
		end)

		it("returns nil without logging when there is no missionoptions", function()
			withGameSetup({
				modOptions = {},
				teams = { [0] = { allyTeam = 0, keys = {} } },
				allyTeams = { [0] = { keys = {} } },
			})

			assert.is_nil(readGameSetup())
			assert.are.same({}, logged)
		end)

		it("returns nil when missionoptions has no entry point", function()
			withGameSetup({
				modOptions = { missionoptions = encodeMissionOptions([[{"disableFactionPicker":true}]]) },
				teams = { [0] = { allyTeam = 0, keys = {} } },
				allyTeams = { [0] = { keys = {} } },
			})

			assert.is_nil(readGameSetup())
		end)

		it("logs an error and returns nil when missionoptions does not decode", function()
			withGameSetup({
				modOptions = { missionoptions = "not a payload" },
				teams = { [0] = { allyTeam = 0, keys = {} } },
				allyTeams = { [0] = { keys = {} } },
			})

			assert.is_nil(readGameSetup())
			assert.is_true(table.any(logged, function(entry)
				return entry.level == LOG.ERROR and entry.message == "[Mission API] Could not decode missionoptions"
			end))
		end)
	end)
end)
