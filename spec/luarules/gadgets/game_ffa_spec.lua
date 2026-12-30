local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local MINUTE = 60 * 30

---@param sides string[][] the teams of each ally team in order of their IDs: "player", or "BARbarian" for an engine AI.
---Gaia follows by itself. The player of a team has its ID; the AIs belong to a spectator, host.
---@param unannounced boolean? the host never announced its AIs as playing
---@return table world killed: teams, as a set, players: by player ID, host
local function load(sides, unannounced)
	local world = { killed = {}, players = {}, warned = {} }
	local allyTeamOf, isPlayerTeam, allyTeamList, teamList = {}, {}, {}, {}
	for i, side in ipairs(sides) do
		allyTeamList[i] = i - 1
		for _, controller in ipairs(side) do
			local teamID = #teamList
			teamList[#teamList + 1] = teamID
			allyTeamOf[teamID], isPlayerTeam[teamID] = i - 1, controller == "player"
			world.players[teamID] = { team = teamID, spectator = controller ~= "player" }
		end
	end
	local gaiaTeamID, hostID = #teamList, #teamList
	teamList[#teamList + 1], allyTeamOf[gaiaTeamID] = gaiaTeamID, #allyTeamList
	allyTeamList[#allyTeamList + 1] = #allyTeamList
	world.host = { team = 0, spectator = true }
	world.players[hostID] = world.host

	local env
	env = SpecEnv.new({
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
		},
		BAR = {},
		Script = {},
		SendToUnsynced = function(name, teamID)
			if name == "PlayerWarned" then
				world.warned[teamID] = true
			end
		end,
		GG = { wipeoutAllyTeam = function() end },
		string = {
			randomString = function()
				return "ab"
			end,
		},
		Spring = {
			GetModOptions = function()
				return {}
			end,
			GetGameFrame = function()
				return 0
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
					if not allyTeamID or allyTeamOf[teamID] == allyTeamID then
						list[#list + 1] = teamID
					end
				end
				return list
			end,
			GetTeamInfo = function(teamID)
				local isAI = teamID ~= gaiaTeamID and not isPlayerTeam[teamID]
				return teamID, 0, world.killed[teamID] or false, isAI, "", allyTeamOf[teamID]
			end,
			GetTeamLuaAI = function() end,
			GetAIInfo = function(teamID)
				if teamID ~= gaiaTeamID and not isPlayerTeam[teamID] then
					return 0, "AI", hostID
				end
			end,
			GetPlayerList = function(teamID, onlyActive)
				local list = {}
				for playerID = 0, hostID do
					local player = world.players[playerID] ---@as table
					local isListed = not teamID or (player.team == teamID and not player.spectator)
					if isListed and not (onlyActive and player.left) then
						list[#list + 1] = playerID
					end
				end
				return list
			end,
			GetPlayerInfo = function(playerID)
				local player = world.players[playerID] ---@as table
				return "name", not player.left, player.spectator, player.team, allyTeamOf[player.team], 0
			end,
			GetTeamUnits = function()
				return {}
			end,
			KillTeam = function(teamID)
				world.killed[teamID] = true
			end,
		},
	})
	env.BAR.Utilities = SpecEnv.include(env, "common/springUtilities/teamFunctions.lua")

	-- the handler loads every file before it initializes the first gadget
	SpecEnv.include(env, "luarules/gadgets/cmd_idle_players.lua")
	local takeManager = env.gadget
	env.gadget = {}
	SpecEnv.include(env, "luarules/gadgets/game_ffa.lua")
	env.gadget:Initialize()
	for _, teamID in ipairs(unannounced and {} or teamList) do
		takeManager:RecvLuaMsg("abplayingai " .. teamID, hostID)
	end

	local frame = 0
	function world.run(frames)
		for _ = 1, frames do
			frame = frame + 1
			env.gadget:GameFrame(frame)
		end
	end

	return world
end

describe("game_ffa", function()
	it("keeps a side of AIs whose host is gone", function()
		local world = load({ { "BARbarian", "BARbarian" }, { "player" }, { "player" } })
		world.host.left = true
		world.run(5 * MINUTE)

		assert.are.same({}, world.warned)
		assert.are.same({}, world.killed)
	end)

	it("keeps an AI whose host is gone while a player of its side is connected", function()
		local world = load({ { "BARbarian", "player", "player" }, { "player" }, { "player" } })
		world.host.left = true
		world.players[1].left = true
		world.run(5 * MINUTE)

		assert.is_nil(world.warned[0])
		assert.are.same({ [1] = true }, world.killed)
	end)

	it("removes the AIs whose host is gone and never announced them", function()
		local world = load({ { "BARbarian", "BARbarian" }, { "BARbarian", "player" }, { "player" } }, true)
		world.host.left = true
		world.run(5 * MINUTE)

		assert.are.same({ [0] = true, [1] = true, [2] = true }, world.warned)
		assert.are.same({ [0] = true, [1] = true, [2] = true }, world.killed)
	end)

	local lostSides = {
		["left"] = { left = true },
		["resigned"] = { spectator = true },
	}
	for name, change in pairs(lostSides) do
		it("removes an AI whose host is gone when all players of its side " .. name, function()
			local world = load({ { "BARbarian", "player" }, { "player" }, { "player" } })
			world.run(30)
			world.host.left = true
			for key, value in pairs(change) do
				world.players[1][key] = value
			end
			world.run(5 * MINUTE)

			assert.are.same({ [0] = true, [1] = true }, world.killed)
		end)
	end

	it("removes a lone player who left", function()
		local world = load({ { "BARbarian" }, { "player" }, { "player" } })
		world.players[1].left = true
		world.run(5 * MINUTE)

		assert.are.same({ [1] = true }, world.killed)
	end)
end)
