local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local TANK = 1
local START_FRAME = 9000
local MINUTE = 60 * 30

---@class GameEndSpecPlayer
---@field team integer
---@field spectator boolean?
---@field left boolean? disconnected

---@param options { sides: string[][], players: GameEndSpecPlayer[], hostID: integer, unannounced: boolean? }
---sides: the teams of each ally team in order of their IDs: "player", "BARbarian" for an engine AI, or the name of a Lua
---AI. Gaia follows by itself.
---players: the first one has ID 0, hostID hosts all AIs. unannounced: it never announced its AIs as playing.
---@return table world wiped: ally teams, killed: teams, winners: nil until the game is over, leaderless: teams, as a set
local function load(options)
	local world = { wiped = {}, killed = {}, players = options.players, leaderless = {} }
	local teams, teamList, allyTeamList = {}, {}, {}
	for i, side in ipairs(options.sides) do
		allyTeamList[i] = i - 1
		for _, controller in ipairs(side) do
			local teamID = #teamList
			teams[teamID] = {
				allyTeam = i - 1,
				isAI = controller ~= "player",
				luaAI = controller ~= "player" and controller ~= "BARbarian" and controller or nil,
				units = 1,
			}
			teamList[#teamList + 1] = teamID
		end
	end
	local gaiaTeamID, gaiaAllyTeamID = #teamList, #allyTeamList
	teams[gaiaTeamID] = { allyTeam = gaiaAllyTeamID, isAI = false, units = 0 }
	teamList[#teamList + 1] = gaiaTeamID
	allyTeamList[#allyTeamList + 1] = gaiaAllyTeamID

	local frame = START_FRAME
	local env
	env = SpecEnv.new({
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
			RemoveCallIn = function() end,
		},
		BAR = {},
		Script = {},
		UnitDefs = { [TANK] = { customParams = {} } },
		GG = {
			wipeoutAllyTeam = function(allyTeamID)
				table.insert(world.wiped, allyTeamID)
			end,
		},
		string = {
			randomString = function()
				return "ab"
			end,
		},
		Spring = {
			GetModOptions = function()
				return { fixedallies = true }
			end,
			GetGameFrame = function()
				return frame
			end,
			GetGaiaTeamID = function()
				return gaiaTeamID
			end,
			GetAllyTeamList = function()
				return allyTeamList
			end,
			GetTeamList = function(allyTeamID)
				local list = {}
				for _, teamID in ipairs(teamList) do
					if not allyTeamID or teams[teamID].allyTeam == allyTeamID then
						list[#list + 1] = teamID
					end
				end
				return list
			end,
			GetTeamInfo = function(teamID)
				local team = teams[teamID] ---@as table
				local leaderID = world.leaderless[teamID] and -1 or 0
				return teamID, leaderID, team.dead or false, team.isAI, "", team.allyTeam
			end,
			GetTeamLuaAI = function(teamID)
				return teams[teamID].luaAI
			end,
			GetAIInfo = function(teamID)
				if teams[teamID].isAI then
					return 0, "AI", options.hostID
				end
			end,
			GetPlayerList = function(teamID, onlyActive)
				local list = {}
				for i, player in ipairs(world.players) do
					local isListed = not teamID or (player.team == teamID and not player.spectator)
					if isListed and not (onlyActive and player.left) then
						list[#list + 1] = i - 1
					end
				end
				return list
			end,
			GetPlayerInfo = function(playerID)
				local player = world.players[playerID + 1] ---@as table
				local allyTeamID = teams[player.team].allyTeam
				return "name", not player.left, player.spectator or false, player.team, allyTeamID, 0
			end,
			GetTeamUnitCount = function(teamID)
				return teams[teamID].units
			end,
			GetTeamUnits = function()
				return {}
			end,
			GetAllUnits = function()
				return {}
			end,
			SetGlobalLos = function() end,
			KillTeam = function(teamID)
				if not teams[teamID].dead then
					teams[teamID].dead = true
					table.insert(world.killed, teamID)
					env.gadget:TeamDied(teamID)
				end
			end,
			GameOver = function(winners)
				world.winners = winners
			end,
		},
	})
	env.BAR.Utilities = SpecEnv.include(env, "common/springUtilities/teamFunctions.lua")

	-- the handler loads every file before it initializes the first gadget
	env.gadget = {}
	SpecEnv.include(env, "luarules/gadgets/cmd_idle_players.lua")
	local takeManager = env.gadget
	env.gadget = {}
	SpecEnv.include(env, "luarules/gadgets/game_end.lua")
	env.gadget:Initialize()
	world.GG = env.GG
	local host = options.players[options.hostID + 1] ---@as GameEndSpecPlayer
	for _, teamID in ipairs((options.unannounced or host.left) and {} or teamList) do
		takeManager:RecvLuaMsg("abplayingai " .. teamID, options.hostID)
	end

	function world.run(frames)
		for _ = 1, frames do
			frame = frame + 1
			env.gadget:GameFrame(frame)
		end
	end

	function world.destroyUnits(teamID)
		for unitID = 1, teams[teamID].units do
			env.gadget:UnitDestroyed(unitID, TANK, teamID)
		end
		teams[teamID].units = 0
	end

	return world
end

local AI_SIDE, PLAYER_SIDE = { "SimpleAI", "BARbarian" }, { "player", "player" }

---the host is a spectator, which the engine puts on team 0
local function loadAIsAgainstPlayers()
	return load({
		sides = { AI_SIDE, PLAYER_SIDE },
		players = { { team = 2 }, { team = 3 }, { team = 0, spectator = true } },
		hostID = 2,
	})
end

describe("game_end", function()
	it("keeps a side of AIs whose host is gone", function()
		local world = loadAIsAgainstPlayers()
		world.players[3].left = true
		world.run(MINUTE)

		assert.are.same({}, world.wiped)
		assert.are.same({}, world.killed)
	end)

	it("keeps a side of AIs that lost its leaders with its host", function()
		local world = loadAIsAgainstPlayers()
		world.players[3].left = true
		world.leaderless = { [0] = true, [1] = true }
		world.run(MINUTE)

		assert.are.same({}, world.wiped)
		assert.are.same({}, world.killed)
	end)

	for name, side in pairs({
		["alone on its side"] = { "SimpleAI" },
		["next to a player"] = { "SimpleAI", "player" },
		["of the engine next to a player"] = { "BARbarian", "player" },
	}) do
		it("keeps an AI that lost its leader with its host, " .. name, function()
			local players = { { team = 0, spectator = true }, { team = #side } }
			players[3] = side[2] and { team = 1 }
			local world = load({ sides = { side, PLAYER_SIDE }, players = players, hostID = 0 })
			world.players[1].left = true
			world.leaderless = { [0] = true }
			world.run(MINUTE)

			assert.are.same({}, world.wiped)
			assert.are.same({}, world.killed)
		end)
	end

	it("keeps a side of engine AIs whose host is gone", function()
		local world = load({
			sides = { { "BARbarian", "BARbarian" }, PLAYER_SIDE },
			players = { { team = 2 }, { team = 3 }, { team = 0, spectator = true } },
			hostID = 2,
		})
		world.players[3].left = true
		world.run(MINUTE)

		assert.are.same({}, world.wiped)
	end)

	describe("without an announcement of the host", function()
		it("wipes out a side of engine AIs whose host is gone", function()
			local world = load({
				sides = { { "BARbarian", "BARbarian" }, PLAYER_SIDE },
				players = { { team = 2 }, { team = 3 }, { team = 0, spectator = true } },
				hostID = 2,
				unannounced = true,
			})
			world.run(MINUTE)
			assert.are.same({}, world.wiped)

			world.players[3].left = true
			world.run(MINUTE)

			assert.are.same({ 0 }, world.wiped)
		end)

		it("kills an engine AI next to a player that lost its leader with its host", function()
			local world = load({
				sides = { { "BARbarian", "player" }, PLAYER_SIDE },
				players = { { team = 0, spectator = true }, { team = 1 }, { team = 2 }, { team = 3 } },
				hostID = 0,
				unannounced = true,
			})
			world.players[1].left = true
			world.leaderless = { [0] = true }
			world.run(MINUTE)

			assert.are.same({ 0 }, world.killed)
			assert.are.same({}, world.wiped)
		end)

		it("keeps an engine AI that lost its leader while SimpleAI plays it after the dev command", function()
			local world = load({
				sides = { { "BARbarian", "player" }, PLAYER_SIDE },
				players = { { team = 0, spectator = true }, { team = 1 }, { team = 2 }, { team = 3 } },
				hostID = 0,
				unannounced = true,
			})
			world.leaderless = { [0] = true }
			world.run(5 * 30)
			world.GG.SimpleAI = { isAdopted = { [0] = true } }
			world.run(MINUTE)
			assert.are.same({}, world.killed)

			world.GG.SimpleAI.isAdopted[0] = nil
			world.run(MINUTE)

			assert.are.same({ 0 }, world.killed)
		end)
	end)

	it("kills the team of a player that lost its leader", function()
		local world = load({
			sides = { PLAYER_SIDE, PLAYER_SIDE },
			players = { { team = 0 }, { team = 1 }, { team = 2 }, { team = 3 } },
			hostID = 0,
		})
		world.players[1].left = true
		world.leaderless = { [0] = true }
		world.run(MINUTE)

		assert.are.same({ 0 }, world.killed)
		assert.are.same({}, world.wiped)
	end)

	it("keeps a side of AIs without its host when LuaRules reloads", function()
		local world = load({
			sides = { AI_SIDE, PLAYER_SIDE },
			players = { { team = 2 }, { team = 3 }, { team = 0, spectator = true, left = true } },
			hostID = 2,
		})

		assert.are.same({}, world.wiped)
	end)

	local sidesThatHadPlayers = {
		["all its players left"] = { sides = { PLAYER_SIDE, PLAYER_SIDE }, leavers = { 1, 2 } },
		["its only player left with the AI they hosted"] = {
			sides = { { "player", "SimpleAI" }, PLAYER_SIDE },
			leavers = { 1 },
		},
		["its only player left with the engine AI they hosted"] = {
			sides = { { "player", "BARbarian" }, PLAYER_SIDE },
			leavers = { 1 },
		},
		["its only player resigned and quit, and the AI lost its leader, in FFA"] = {
			sides = { { "SimpleAI", "player" }, { "player" }, { "player" } },
			leavers = { 2 },
			resigned = true,
			leaderless = { [0] = true },
		},
	}
	for name, case in pairs(sidesThatHadPlayers) do
		it("wipes out a side when " .. name, function()
			local players = {}
			for _, side in ipairs(case.sides) do
				for _, controller in ipairs(side) do
					players[#players + 1] = controller == "player" and { team = #players }
						or { team = 0, spectator = true }
				end
			end
			local world = load({ sides = case.sides, players = players, hostID = case.leavers[1] - 1 })
			world.leaderless = case.leaderless or {}
			for _, index in ipairs(case.leavers) do
				world.players[index].left = true
				world.players[index].spectator = case.resigned
			end
			world.run(MINUTE)

			assert.are.same({ 0 }, world.wiped)
		end)
	end

	it("ends the game when a side of AIs has lost its last unit", function()
		local world = loadAIsAgainstPlayers()
		world.players[3].left = true
		world.run(60)
		world.destroyUnits(0)
		world.run(60)
		assert.are.same({}, world.wiped)

		world.destroyUnits(1)
		world.run(MINUTE)

		assert.are.same({ 0 }, world.wiped)
		assert.are.same({ 1 }, world.winners)
	end)

	it("lets a side of AIs without its host win when every player resigned", function()
		local world = loadAIsAgainstPlayers()
		world.players[1].spectator = true
		world.players[2].spectator = true
		world.players[3].left = true
		world.run(MINUTE)

		assert.are.same({ 1 }, world.wiped)
		assert.are.same({ 0 }, world.winners)
	end)
end)
