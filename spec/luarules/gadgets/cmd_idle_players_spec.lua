local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local FRAMES_PER_SECOND = 30

---@class IdlePlayersSpecPlayer
---@field team integer
---@field spectator boolean?
---@field left boolean?
---@field ping number? in seconds

---@class IdlePlayersSpecOptions
---@field sides string[][] the teams of each ally team in order of their IDs: "player", "BARbarian" for an engine AI, or
---the name of a Lua AI. Gaia follows by itself.
---@field players IdlePlayersSpecPlayer[] the first one has ID 0
---@field hostID integer? of all AIs, 0 by default
---@field announced integer[]? the teams that the host announces as playing AIs
---@field modOptions table?
---@field noSimpleAI boolean?

---@param options IdlePlayersSpecOptions
---@return table world
local function load(options)
	local teams, allyTeamList = {}, {}
	local rulesParams = {}
	local gaiaTeamID = 0
	for i, side in ipairs(options.sides) do
		allyTeamList[i] = i - 1
		for _, controller in ipairs(side) do
			teams[gaiaTeamID] = {
				allyTeam = i - 1,
				isAI = controller ~= "player",
				luaAI = controller ~= "player" and controller ~= "BARbarian" and controller or nil,
				units = 1,
			}
			gaiaTeamID = gaiaTeamID + 1
		end
	end
	teams[gaiaTeamID] = { allyTeam = #allyTeamList, isAI = false, units = 0 }
	allyTeamList[#allyTeamList + 1] = #allyTeamList

	local world = {
		teams = teams,
		players = options.players,
		played = {}, -- by SimpleAI, as a set
		adoptions = {}, -- each call, in order
		adoptionFrames = {}, -- of these calls
		releaseFrames = {},
		stood = {}, -- the names of each message
		unitCounts = 0,
		frame = 0,
	}
	local callIns, isCommandRegistered = {}, false

	local env
	env = SpecEnv.new({
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
			AddChatAction = function(_, name, action)
				if name == "take2" then
					world.take = action
				end
			end,
			UpdateCallIn = function(_, name)
				callIns[name] = env.gadget[name]
			end,
			RemoveCallIn = function(_, name)
				callIns[name] = nil
			end,
			RegisterAllowCommand = function(_, cmdID)
				isCommandRegistered = isCommandRegistered or cmdID == "any"
			end,
			DeregisterAllowCommand = function(_, cmdID)
				isCommandRegistered = isCommandRegistered and cmdID ~= "any"
			end,
		},
		BAR = {},
		CMD = { ANY = "any" },
		Script = {},
		SendToUnsynced = function(name, names)
			if name == "StandInStarted" then
				table.insert(world.stood, names)
			end
		end,
		GG = {
			ForceUnitTransfer = function(unitID, teamID)
				teams[world.unitTeam(unitID)].units = 0
				teams[teamID].units = teams[teamID].units + 1
			end,
		},
		string = {
			randomString = function()
				return "ab"
			end,
		},
		Spring = {
			GetModOptions = function()
				return options.modOptions or {}
			end,
			GetGaiaTeamID = function()
				return gaiaTeamID
			end,
			GetAllyTeamList = function()
				return allyTeamList
			end,
			GetTeamList = function(allyTeamID)
				local list = {}
				for teamID = 0, gaiaTeamID do
					if not allyTeamID or teams[teamID].allyTeam == allyTeamID then
						list[#list + 1] = teamID
					end
				end
				return list
			end,
			GetTeamInfo = function(teamID)
				local team = teams[teamID] ---@as table
				return teamID, 0, team.dead or false, team.isAI, "", team.allyTeam
			end,
			GetTeamLuaAI = function(teamID)
				return teams[teamID].luaAI
			end,
			GetAIInfo = function(teamID)
				if teams[teamID].isAI then
					return 0, "AI", options.hostID or 0
				end
			end,
			GetGameFrame = function()
				return world.frame
			end,
			GetTeamMaxUnits = function(teamID)
				return teams[teamID].units
			end,
			GetTeamUnitCount = function(teamID)
				world.unitCounts = world.unitCounts + 1
				return teams[teamID].units
			end,
			-- every team has one unit, with the ID of the team
			GetUnitRulesParam = function() end,
			SetUnitRulesParam = function() end,
			GetTeamUnits = function(teamID)
				return teams[teamID].units == 1 and { teamID } or {}
			end,
			GetUnitTeam = function(unitID)
				return world.unitTeam(unitID)
			end,
			GetTeamResources = function()
				return 0, 1000, 0, 0, 0, 0.9
			end,
			ShareTeamResource = function() end,
			KillTeam = function(teamID)
				teams[teamID].dead = true
			end,
			GetPlayerList = function(teamID, onlyActive)
				local list = {}
				for i, player in ipairs(options.players) do
					local isListed = not teamID or (player.team == teamID and not player.spectator)
					if isListed and not (onlyActive and player.left) then
						list[#list + 1] = i - 1
					end
				end
				return list
			end,
			GetPlayerInfo = function(playerID)
				local player = options.players[playerID + 1] ---@as table
				local allyTeamID = teams[player.team].allyTeam
				local isSpectator, ping = player.spectator or false, player.ping or 0
				return "name", not player.left, isSpectator, player.team, allyTeamID, ping
			end,
			SetTeamRulesParam = function(teamID, name, value)
				rulesParams[name .. teamID] = value
			end,
			GetTeamRulesParam = function(teamID, name)
				return rulesParams[name .. teamID]
			end,
			GetGameRulesParam = function(name)
				return name:gsub("ainame_", "AI ")
			end,
		},
	})
	env.BAR.Utilities = SpecEnv.include(env, "common/springUtilities/teamFunctions.lua")
	if not options.noSimpleAI then
		env.GG.SimpleAI = {
			AdoptTeam = function(teamID)
				world.played[teamID] = true
				table.insert(world.adoptions, teamID)
				table.insert(world.adoptionFrames, world.frame)
			end,
			ReleaseTeam = function(teamID)
				world.played[teamID] = nil
				table.insert(world.releaseFrames, world.frame)
			end,
		}
	end
	SpecEnv.include(env, "luarules/gadgets/cmd_idle_players.lua")
	env.gadget:Initialize()
	world.GG = env.GG

	-- only the teams whose unit was not moved are asked for
	function world.unitTeam(unitID)
		return teams[unitID].units == 1 and unitID or world.taker
	end

	function world.run(seconds)
		for _ = 1, seconds * FRAMES_PER_SECOND do
			world.frame = world.frame + 1
			env.gadget:GameFrame(world.frame)
			if callIns.GameFramePost then
				callIns.GameFramePost(env.gadget, world.frame)
			end
		end
	end

	function world.send(playerID, message)
		env.gadget:RecvLuaMsg("ab" .. message, playerID)
	end

	---Between two frames.
	---@return boolean? isAllowed nil when the gadget is not asked
	function world.order(teamID, playerID, fromLua)
		assert.are.equal(callIns.AllowCommand ~= nil, isCommandRegistered)
		assert.are.equal(callIns.GameFramePost ~= nil, isCommandRegistered)
		if isCommandRegistered then
			return callIns.AllowCommand(env.gadget, 1, 1, teamID, 10, {}, {}, 0, playerID, fromLua, fromLua, nil)
		end
	end

	---During the next frame, as the engine does it: with the leader of the team as the player.
	function world.engineOrder(teamID, leaderID)
		world.frame = world.frame + 1
		return world.order(teamID, leaderID, false)
	end

	function world.numActivePlayers(teamID)
		return rulesParams["numActivePlayers" .. teamID]
	end

	for _, teamID in ipairs(options.announced or {}) do
		world.send(options.hostID or 0, "playingai " .. teamID)
	end

	return world
end

local HOST = 3 -- index of the player

---Two players against two engine AIs, whose host is a spectator, which the engine puts on team 0.
---@param changes table? of the options
local function loadHosted(changes)
	local options = {
		sides = { { "BARbarian", "BARbarian" }, { "player", "player" } },
		players = { { team = 2 }, { team = 3 }, { team = 0, spectator = true }, { team = 0, spectator = true } },
		hostID = HOST - 1,
		announced = { 0, 1 },
	}
	for key, value in pairs(changes or {}) do
		options[key] = value
	end
	return load(options)
end

local BOTH_AIS = { [0] = true, [1] = true }

describe("cmd_idle_players", function()
	local cases = {
		["the Lua AIs of a side without players"] = {
			sides = { { "player", "player" }, { "SimpleAI", "ScavengersAI" } },
			players = { { team = 0 }, { team = 1 } },
			expected = { [2] = true, [3] = true },
		},
		["no AI that has a player on its side, connected or not"] = {
			sides = { { "player", "SimpleAI" }, { "BARbarian", "player" }, { "SimpleAI" } },
			players = { { team = 0 }, { team = 3, left = true } },
			announced = { 2 },
			expected = { [4] = true },
		},
		["the AIs of a side that a spectator is assigned to"] = {
			sides = { { "SimpleAI" }, { "player", "player" } },
			players = { { team = 0, spectator = true }, { team = 1 }, { team = 2 } },
			expected = { [0] = true },
		},
		["only the engine AIs that their host announced as playing"] = {
			sides = { { "player", "player" }, { "SimpleAI", "BARbarian", "BARbarian" } },
			players = { { team = 0 }, { team = 1 } },
			announced = { 4 },
			expected = { [2] = true, [4] = true },
		},
		["no engine AI in a single-player game"] = {
			sides = { { "player", "SimpleAI" }, { "SimpleAI", "BARbarian" } },
			players = { { team = 0 } },
			announced = { 3 },
			expected = { [2] = true },
		},
		["no engine AI in a mission"] = {
			sides = { { "player", "player" }, { "SimpleAI", "BARbarian" } },
			players = { { team = 0 }, { team = 1 } },
			modOptions = { missionoptions = "" },
			announced = { 3 },
			expected = { [2] = true },
		},
	}
	for name, case in pairs(cases) do
		it("lists as playing without a host " .. name, function()
			assert.are.same(case.expected, load(case).GG.playsWithoutHost)
		end)
	end

	it("no longer lists an engine AI that its host announced as a dummy", function()
		local world = loadHosted()
		world.send(0, "nullai 0")
		assert.are.same(BOTH_AIS, world.GG.playsWithoutHost)

		world.send(HOST - 1, "nullai 0")

		assert.are.same({ [1] = true }, world.GG.playsWithoutHost)
		assert.are.same({ [1] = true }, world.GG.playingAiTeams)
	end)

	it("keeps an AI announced as a dummy, whatever is announced later", function()
		local world = loadHosted({ announced = { 1 } })
		world.send(HOST - 1, "nullai 0")
		world.send(HOST - 1, "playingai 0")
		world.players[HOST].left = true
		world.run(60)

		assert.are.same({ [1] = true }, world.GG.playingAiTeams)
		assert.are.same({ [1] = true }, world.GG.playsWithoutHost)
		assert.are.same({ 1 }, world.adoptions)
	end)

	it("counts the host of an AI for its team, except for a dummy", function()
		local world = loadHosted({ announced = { 1 } })
		world.send(HOST - 1, "nullai 0")

		assert.are.equal(0, world.numActivePlayers(0))
		assert.are.equal(1, world.numActivePlayers(1))
	end)

	it("lets a team take an emptied dummy off the game, but not another engine AI", function()
		for message, isDead in pairs({ ["nullai 1"] = true, ["playingai 1"] = false }) do
			local world = load({
				sides = { { "player", "BARbarian", "player" }, { "SimpleAI" } },
				players = { { team = 0 }, { team = 2 } },
				hostID = 1,
			})
			world.send(1, message)
			world.send(0, "idleplayers 0")
			world.players[2].left = true
			world.run(1)
			world.taker = 0
			world.take("take2", "1", { "1" }, 0)

			assert.are.equal(2, world.teams[0].units)
			assert.are.equal(isDead, world.teams[1].dead or false)
		end
	end)

	local ignoredAnnouncements = {
		["of a player who does not host the AI"] = { playerID = 0, team = 0 },
		["for the team of a player"] = { team = 2 },
		["for the team of a Lua AI"] = { team = 4 },
		["for a team that does not exist"] = { team = 99 },
		["without a team"] = { team = "" },
	}
	for name, case in pairs(ignoredAnnouncements) do
		it("ignores the announcement " .. name, function()
			local world = loadHosted({
				sides = { { "BARbarian", "BARbarian" }, { "player", "player" }, { "SimpleAI" } },
				announced = {},
			})
			world.send(case.playerID or HOST - 1, "playingai " .. case.team)
			world.players[HOST].left = true
			world.run(60)

			assert.are.same({}, world.GG.playingAiTeams)
			assert.are.same({ [4] = true }, world.GG.playsWithoutHost)
			assert.are.same({}, world.adoptions)
		end)
	end

	describe("without the host of an engine AI", function()
		it("leaves a team alone that was never announced", function()
			local world = loadHosted({ announced = {} })
			world.run(20)
			world.players[HOST].left = true
			world.run(600)

			assert.are.same({}, world.adoptions)
			assert.are.same({}, world.stood)
			assert.are.equal(0, world.unitCounts)
		end)

		it("takes the teams over in the order of their IDs, whatever the order of the announcements", function()
			local world = loadHosted({ announced = { 1, 0 } })
			world.players[HOST].left = true
			world.run(20)

			assert.are.same({ 0, 1 }, world.adoptions)
			assert.are.same({ "AI 0, AI 1" }, world.stood)
		end)

		it("takes over one team at a time, 15 frames apart, and names them all in one message", function()
			local world = loadHosted({
				sides = { { "BARbarian", "BARbarian", "BARbarian" }, { "player", "player" } },
				players = { { team = 3 }, { team = 4 }, { team = 0, spectator = true } },
				announced = { 2, 0, 1 },
			})
			world.players[HOST].left = true
			world.run(10.5) -- the first check of the host is at frame 15
			assert.are.same({ 0 }, world.adoptions)
			assert.are.same({}, world.stood)

			world.run(20)

			assert.are.same({ 0, 1, 2 }, world.adoptions)
			assert.are.same({ 315, 330, 345 }, world.adoptionFrames)
			assert.are.same({ "AI 0, AI 1, AI 2" }, world.stood)
		end)

		it("gives the teams back one at a time, too", function()
			local world = loadHosted()
			world.players[HOST].left = true
			world.run(20)
			world.players[HOST].left = false
			world.run(20)

			assert.are.same({ 915, 930 }, world.releaseFrames)
		end)

		it("names a team at once when only teams to give back are waiting", function()
			local world = loadHosted()
			world.teams[1].isAI = false
			world.run(20)
			world.players[HOST].left = true
			world.run(10)
			world.teams[1].units = 0
			world.run(0.5)

			assert.are.same({ 315, 915 }, world.adoptionFrames)
			assert.are.same({ "AI 1", "AI 0" }, world.stood)
			assert.are.same({}, world.releaseFrames)

			world.run(0.5)

			assert.are.same({ 930 }, world.releaseFrames)
		end)

		it("does not take over a team any more whose host returns while it waits for another one", function()
			local world = loadHosted()
			world.players[HOST].left = true
			world.run(10.5)
			world.players[HOST].left = false
			world.run(5)

			assert.are.same({ 0 }, world.adoptions)
			assert.are.same({ "AI 0" }, world.stood)
		end)

		it("takes over a team that is announced during the game", function()
			local world = loadHosted({ announced = {} })
			world.run(60)
			world.send(HOST - 1, "playingai 1")
			world.run(20)
			world.players[HOST].left = true
			world.run(20)

			assert.are.same({ 1 }, world.adoptions)
		end)

		it("does not change anything when a returning host announces its AIs again", function()
			local world = loadHosted()
			local host = world.players[HOST]
			local function announceAgain()
				host.left = false
				world.send(HOST - 1, "playingai 1")
				world.send(HOST - 1, "playingai 0")
			end
			announceAgain()
			host.left = true
			world.run(20)
			announceAgain()
			world.run(9)
			assert.are.same(BOTH_AIS, world.played)
			assert.are.same(BOTH_AIS, world.GG.playsWithoutHost)

			world.run(2)

			assert.are.same({}, world.played)
			assert.are.same({ 0, 1 }, world.adoptions)
			assert.are.same({ "AI 0, AI 1" }, world.stood)
		end)

		it("lets SimpleAI play after 10 seconds", function()
			local world = loadHosted()
			world.run(20)
			world.players[HOST].left = true
			world.run(9)
			assert.are.same({}, world.played)

			world.run(2)

			assert.are.same(BOTH_AIS, world.played)
			assert.are.equal(0, world.numActivePlayers(0))
		end)

		it("counts the 10 seconds without interruption", function()
			local world = loadHosted()
			for _ = 1, 3 do
				world.players[HOST].left = true
				world.run(8)
				world.players[HOST].left = false
				world.run(1)
			end

			assert.are.same({}, world.played)
		end)

		it("tells everybody once, with the names of all AIs that SimpleAI plays for", function()
			local world = loadHosted()
			world.players[HOST].left = true
			world.run(60)

			assert.are.same({ "AI 0, AI 1" }, world.stood)
		end)

		it("does nothing when SimpleAI is not loaded", function()
			local world = loadHosted({ noSimpleAI = true })
			world.players[HOST].left = true
			world.run(60)

			assert.are.same({}, world.stood)
			assert.is_nil(world.order(0, HOST - 1, false))
		end)

		it("takes over an allied AI too, which can still be taken", function()
			local world = load({
				sides = { { "player", "BARbarian", "player" }, { "SimpleAI" } },
				players = { { team = 0 }, { team = 2 } },
				hostID = 1,
				announced = { 1 },
			})
			world.send(0, "idleplayers 0")
			world.players[2].left = true
			world.run(20)
			assert.are.same({ [1] = true }, world.played)

			world.taker = 0
			world.take("take2", "1", { "1" }, 0)
			world.run(1)

			assert.are.equal(2, world.teams[0].units)
			assert.are.same({}, world.played)
		end)

		local notPlayed = {
			["a team that its host announced as a dummy"] = function(world)
				world.send(HOST - 1, "nullai 0")
			end,
			["a dead team"] = function(world)
				world.teams[0].dead = true
			end,
			["a team without units"] = function(world)
				world.teams[0].units = 0
			end,
		}
		for name, change in pairs(notPlayed) do
			it("does not start SimpleAI for " .. name, function()
				local world = loadHosted()
				change(world)
				world.players[HOST].left = true
				world.run(60)

				assert.are.same({ [1] = true }, world.played)
				assert.are.same({ "AI 1" }, world.stood)
			end)

			it("stops SimpleAI at once for " .. name, function()
				local world = loadHosted()
				world.players[HOST].left = true
				world.run(20)
				change(world)
				world.run(1)

				assert.are.same({ [1] = true }, world.played)
			end)
		end
	end)

	it("lets SimpleAI play when an engine AI is gone while its host is there, for good", function()
		local world = loadHosted()
		world.run(5)
		world.teams[1].isAI = false
		world.run(60)

		assert.are.same({ [1] = true }, world.played)
		assert.is_nil(world.order(1, HOST - 1, false))
	end)

	local attended = {
		["is far behind"] = { ping = 40 },
		["does not catch up fully"] = { ping = 40, laterPing = 10 },
		["is idle"] = {},
	}
	for name, case in pairs(attended) do
		it("leaves an engine AI alone whose host " .. name, function()
			local world = loadHosted()
			world.players[HOST].ping = case.ping
			world.run(20)
			world.players[HOST].ping = case.laterPing or case.ping
			world.run(20)

			assert.are.same({}, world.played)
		end)
	end

	it("leaves the teams of absent players and Lua AIs alone", function()
		local world = load({
			sides = { { "player", "player" }, { "SimpleAI" } },
			players = { { team = 0 }, { team = 1, left = true } },
			hostID = 1,
		})
		world.run(60)

		assert.are.same({}, world.played)
		assert.are.equal(0, world.unitCounts)
	end)

	it("leaves engine AIs alone in a mission", function()
		local world = loadHosted({ modOptions = { missionoptions = "" } })
		world.players[HOST].left = true
		world.run(60)

		assert.are.same({}, world.played)
	end)

	it("gives the team back 10 seconds after its host has caught up", function()
		local world = loadHosted()
		local host = world.players[HOST]
		host.left = true
		world.run(20)
		host.left = false
		world.run(3) -- the ping reads 0 at first
		host.ping = 500
		world.run(30)
		host.ping = 5
		world.run(30)
		host.ping = 0
		world.run(9)
		assert.are.same(BOTH_AIS, world.played)

		world.run(2)

		assert.are.same({}, world.played)
	end)

	it("refuses the orders of a returning host's AI until its team is given back", function()
		local world = loadHosted()
		local host = world.players[HOST]
		assert.is_nil(world.order(0, HOST - 1, false))

		host.left = true
		world.run(20)
		host.left, host.ping = false, 500
		world.run(20)
		assert.is_false(world.order(0, HOST - 1, false))
		assert.is_true(world.order(0, -1, true))
		assert.is_true(world.order(2, HOST - 1, false))
		assert.is_true(world.order(0, 0, false))

		host.ping = 0
		world.run(20)
		assert.is_nil(world.order(0, HOST - 1, false))
	end)

	it("lets the engine give its own orders in the name of the absent host, such as leaving the factory", function()
		local world = loadHosted()
		world.players[HOST].left = true
		world.run(20)

		assert.is_false(world.order(0, HOST - 1, false))
		assert.is_true(world.engineOrder(0, HOST - 1))
	end)

	---The unsynced part, on the client of player 0.
	---@param ais table<integer, { name: string, hostID: integer, luaAI: string? }> by team ID
	---@return table syncActions by name
	---@return string[] echoes
	---@return string[] sent the messages to the synced part
	local function loadUnsynced(ais)
		local syncActions, echoes, sent = {}, {}, {}
		local texts = Json.decode(VFS.LoadFile("language/en/interface.json")).ui.idlePlayers
		local function nothing() end
		local env
		env = SpecEnv.new({
			gadget = {},
			gadgetHandler = {
				IsSyncedCode = function()
					return false
				end,
				AddSyncAction = function(_, name, action)
					syncActions[name] = action
				end,
				AddChatAction = nothing,
			},
			BAR = {
				Utilities = {
					IsPvETeam = function()
						return false
					end,
					Gametype = {
						IsSinglePlayer = function()
							return false
						end,
					},
				},
			},
			SYNCED = { authTokenIdle = "ab" },
			UnitDefs = {},
			Script = {
				LuaUI = setmetatable({
					GadgetMessageProxy = function(key, parameters)
						return (texts[key:match("^ui%.idlePlayers%.(.+)")]:gsub("%%{(%w+)}", parameters))
					end,
				}, {
					__call = function()
						return true
					end,
				}),
			},
			Spring = {
				GetModOptions = function()
					return {}
				end,
				GetMouseState = nothing,
				GetLocalTeamID = nothing,
				GetLocalAllyTeamID = nothing,
				GetGaiaTeamID = nothing,
				GetMyPlayerID = function()
					return 0
				end,
				GetTeamList = function()
					return { 0, 1, 2, 3, 4 }
				end,
				GetTeamInfo = function(teamID)
					return teamID, 0, false, ais[teamID] ~= nil
				end,
				GetTeamLuaAI = function(teamID)
					return ais[teamID].luaAI
				end,
				GetAIInfo = function(teamID)
					local ai = ais[teamID] ---@as table
					return 0, "AI", ai.hostID, ai.name
				end,
				SendLuaRulesMsg = function(message)
					table.insert(sent, message)
				end,
				Echo = function(line)
					table.insert(echoes, line)
				end,
			},
		})
		SpecEnv.include(env, "luarules/gadgets/cmd_idle_players.lua")
		env.gadget:Initialize()

		return syncActions, echoes, sent
	end

	it("announces the engine AIs that the client hosts, and which of them are dummies", function()
		local _, _, sent = loadUnsynced({
			[0] = { name = "BARb", hostID = 0 },
			[1] = { name = "NullAI", hostID = 0 },
			[2] = { name = "SimpleAI", hostID = 0, luaAI = "SimpleAI" },
			[3] = { name = "UNKNOWN", hostID = 1 },
		})

		assert.are.same({ "abidleplayers 0", "abplayingai 0", "abnullai 1" }, sent)
	end)

	it("shows the message with the names", function()
		local syncActions, echoes = loadUnsynced({})

		syncActions.StandInStarted("StandInStarted", "Ann, Bob")

		assert.are.equal(1, #echoes)
		assert.is_truthy(echoes[1]:find("SimpleAI now plays for Ann, Bob", 1, true))
	end)
end)

local function setup(donorCount, donorCap, takerCount, takerCap)
	local caps = { [0] = donorCap, [1] = takerCap, [2] = 500 }
	local units, rules, attempts, notices = {}, {}, {}, {}
	local unitRules = {}
	for id = 1, donorCount do
		units[id] = 0
	end
	for id = donorCount + 1, donorCount + takerCount do
		units[id] = 1
	end
	local take ---@type function
	local limiter ---@type table
	local function teamUnits(team)
		local result = {}
		for id, owner in pairs(units) do
			if owner == team then
				result[#result + 1] = id
			end
		end
		table.sort(result)
		return result
	end
	local env = SpecEnv.new({
		gadget = {},
		BAR = {
			Utilities = {
				IsPvETeam = function()
					return false
				end,
				CanTeamReceiveUnits = function(team, amount)
					return #teamUnits(team) + amount <= caps[team]
				end,
				Gametype = {
					IsSinglePlayer = function()
						return false
					end,
				},
			},
		},
		string = {
			randomString = function()
				return "xx"
			end,
		},
		SendToUnsynced = function(...)
			notices[#notices + 1] = { ... }
		end,
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
			AddChatAction = function(_, name, fn)
				if name == "take2" then
					take = fn
				end
			end,
			RemoveChatAction = function() end,
		},
		Spring = {
			GetModOptions = function()
				return {}
			end,
			GetGaiaTeamID = function()
				return 2
			end,
			GetAllyTeamList = function()
				return { 0, 1 }
			end,
			GetTeamList = function(ally)
				return ally == 0 and { 0, 1 } or { 0, 1, 2 }
			end,
			GetTeamInfo = function(id, _)
				return id, 0, false, false, "", id == 2 and 1 or 0
			end,
			GetTeamLuaAI = function()
				return ""
			end,
			GetPlayerList = function(team)
				return (team == nil or team == 1) and { 0 } or {}
			end,
			GetPlayerInfo = function()
				return "taker", true, false, 1, 0, 0
			end,
			GetUnitRulesParam = function(id, key)
				return unitRules[id] and unitRules[id][key]
			end,
			SetUnitRulesParam = function(id, key, value)
				unitRules[id] = unitRules[id] or {}
				unitRules[id][key] = value
			end,
			GetTeamRulesParam = function(team, key)
				return rules[team] and rules[team][key]
			end,
			SetTeamRulesParam = function(team, key, value)
				rules[team] = rules[team] or {}
				rules[team][key] = value
			end,
			GetTeamUnits = teamUnits,
			GetUnitTeam = function(id)
				return units[id]
			end,
			GetTeamUnitCount = function(team)
				return #teamUnits(team)
			end,
			GetTeamMaxUnits = function(team)
				return caps[team]
			end,
			IsCheatingEnabled = function()
				return false
			end,
			GetTeamResources = function()
				return 0, 1000, 0, 0, 0, 1
			end,
			ShareTeamResource = function() end,
			TransferTeamMaxUnits = function(from, to, amount)
				if amount < 0 or amount > caps[from] or caps[from] - amount < #teamUnits(from) then
					return false
				end
				caps[from], caps[to] = caps[from] - amount, caps[to] + amount
				return true
			end,
		},
	})
	local veto, linked, throw = false, false, false
	local idle ---@type table
	-- Call-ins in layer order: Take Manager, then the share limiter, then the gadgets that
	-- move linked units from UnitGiven.
	env.Spring.TransferUnit = function(id, to, given)
		if throw then
			error("transfer failed")
		end
		local from = units[id]
		attempts[#attempts + 1] = id
		local capture = given == false
		if
			not idle:AllowUnitTransfer(id, 1, from, to, capture)
			or not limiter:AllowUnitTransfer(id, 1, from, to, capture)
			or veto
		then
			return false
		end
		units[id] = to
		idle:UnitGiven(id, 1, to, from)
		limiter:UnitGiven(id, 1, to, from)
		if linked and id == 1 then
			env.Spring.TransferUnit(2, to, true)
		end
		return true
	end
	SpecEnv.include(env, "luarules/gadgets/game_prevent_excessive_share.lua")
	limiter = env.gadget
	limiter:Initialize()
	env.gadget = {}
	SpecEnv.include(env, "luarules/gadgets/cmd_idle_players.lua")
	idle = env.gadget
	idle:Initialize()
	idle:RecvLuaMsg(env.authTokenIdle .. "idleplayers 0", 0)
	idle:GameFrame(15)
	return {
		caps = caps,
		units = units,
		attempts = attempts,
		notices = notices,
		env = env,
		take = function()
			take("take2", "0", { "0" }, 0)
		end,
		veto = function(value)
			veto = value
		end,
		linked = function()
			linked = true
		end,
		throw = function()
			throw = true
		end,
		canShare = function(id)
			return limiter:AllowUnitTransfer(id, 1, units[id], 1, false)
		end,
	}
end

describe("take2 capacity accounting", function()
	it("moves one occupied slot per unit when both teams are full", function()
		local t = setup(2, 2, 2, 2)
		t.take()
		assert.same({ 1, 1, 1, 1 }, t.units)
		assert.same({ [0] = 0, [1] = 4, [2] = 500 }, t.caps)
	end)

	it("takes a unit with zero source capacity without inventing cap", function()
		local t = setup(1, 0, 4, 4)
		t.take()
		assert.equal(1, t.units[1])
		assert.same({ [0] = 0, [1] = 4, [2] = 500 }, t.caps)
	end)

	it("uses available capacity when the taker already exceeds its cap", function()
		local t = setup(1, 2, 3, 2)
		t.take()
		assert.equal(1, t.units[1])
		assert.same({ [0] = 0, [1] = 4, [2] = 500 }, t.caps)
	end)

	it("accounts for linked units moved by UnitGiven without transferring them twice", function()
		local t = setup(2, 2, 2, 2)
		t.linked()
		t.take()
		assert.same({ 1, 1, 1, 1 }, t.units)
		assert.same({ [0] = 0, [1] = 4, [2] = 500 }, t.caps)
		assert.same({ 1, 2 }, t.attempts)
		assert.same({ "TeamTaken", 0, 0, 2, 0, 0 }, t.notices[#t.notices])
	end)

	it("retains capacity for rejected units while transferring unused slots", function()
		local t = setup(1, 2, 3, 2)
		t.veto(true)
		t.take()
		assert.equal(0, t.units[1])
		assert.same({ [0] = 1, [1] = 3, [2] = 500 }, t.caps)
		assert.is_false(t.canShare(1))
	end)

	it("clears the take exception when a transfer raises an error", function()
		local t = setup(1, 2, 2, 2)
		t.throw()
		assert.has_error(t.take)
		assert.is_false(t.canShare(1))
	end)

	it("takes all donor capacity even when the taker has space", function()
		local t = setup(1, 2, 0, 2)
		t.take()
		assert.equal(1, t.units[1])
		assert.same({ [0] = 0, [1] = 4, [2] = 500 }, t.caps)
	end)

	it("takes capacity from an empty absent team without reporting nothing to take", function()
		local t = setup(0, 2, 2, 2)
		t.take()
		assert.same({ [0] = 0, [1] = 4, [2] = 500 }, t.caps)
		assert.equal(1, t.env.Spring.GetTeamRulesParam(0, "unitCapRestorePending"))
		assert.same({ "TeamTaken", 0, 0, 0, 0, 0 }, t.notices[#t.notices])
	end)

	it("recovers both the returned unit's slot and spare restored capacity on another take", function()
		local t = setup(2, 2, 2, 2)
		t.take()
		-- A unit and two slots were returned; another taker unit was lost before the next take.
		t.units[1], t.units[4] = 0, nil
		t.caps[0], t.caps[1] = 2, 2
		t.env.Spring.SetTeamRulesParam(0, "unitCapRestorePending", 0)
		t.take()
		assert.equal(1, t.units[1])
		assert.same({ [0] = 0, [1] = 4, [2] = 500 }, t.caps)
		assert.equal(1, t.env.Spring.GetTeamRulesParam(0, "unitCapRestorePending"))
	end)
end)
