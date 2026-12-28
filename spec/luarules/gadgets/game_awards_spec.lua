local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local function constant(value)
	return function()
		return value
	end
end

local function armedStructure(extractsMetal, energyMake, metalCost)
	return {
		speed = 0,
		customParams = {},
		extractsMetal = extractsMetal,
		energyMake = energyMake,
		windGenerator = 0,
		tidalGenerator = 0,
		weapons = { {} },
		energyCost = 0,
		metalCost = metalCost,
	}
end

local attackerTeam = 1

local function startGame(teams, clock)
	local env = SpecEnv.new({
		gadget = {},
		gadgetHandler = { IsSyncedCode = constant(true) },
		UnitDefs = { armedStructure(0.001, 0, 240), armedStructure(0, 100, 500) },
		Spring = {
			GetGaiaTeamID = constant(99),
			GetAllyTeamList = constant({ 1 }),
			GetTeamList = constant(teams),
			GetTeamLuaAI = function() end,
			GetTeamInfo = function() end,
			GetPlayerList = constant({ 0 }),
			GetPlayerInfo = function() end,
			AreTeamsAllied = constant(false),
			GetGameSeconds = function()
				return clock.seconds
			end,
			GetTeamStatsHistory = function(_, index)
				if not index then
					return 1
				end
				return {
					{
						energyUsed = 0,
						metalUsed = 0,
						energyProduced = 0,
						metalProduced = 0,
						damageDealt = 0,
						damageReceived = 0,
					},
				}
			end,
		},
		SendToUnsynced = function() end,
	})
	SpecEnv.include(env, "luarules/gadgets/game_awards.lua")
	env.gadget:GameStart()
	return env
end

describe("destruction awards", function()
	it("credits an armed extractor to economy and an armed generator to combat", function()
		local env = startGame({ attackerTeam }, { seconds = 30 })
		env.gadget:UnitDestroyed(10, 1, 2, 20, 3, attackerTeam)
		env.gadget:UnitDestroyed(11, 2, 2, 20, 3, attackerTeam)
		env.gadget:GameOver({ attackerTeam })

		assert.same({ teamID = attackerTeam, score = 60 * 240 }, env.awards.ecoKill[1])
		assert.same({ teamID = attackerTeam, score = 60 * 500 }, env.awards.fightKill[1])
	end)

	it("credits a crashed aircraft to the team that shot it down", function()
		local env = startGame({ attackerTeam }, { seconds = 30 })
		env.GG.CrashingAttackerTeam[10] = attackerTeam
		env.gadget:UnitDestroyed(10, 2, 2)
		env.gadget:UnitDestroyed(11, 2, 2)
		env.gadget:GameOver({ attackerTeam })

		assert.same({ teamID = attackerTeam, score = 60 * 500 }, env.awards.fightKill[1])
	end)
end)

describe("sleep award", function()
	local none = { teamID = -1, score = 0 }

	it("stops counting when a team dies", function()
		local clock = { seconds = 0 }
		local env = startGame({ 1, 2 }, clock)
		clock.seconds = 10 * 60
		env.gadget:TeamDied(2)
		env.gadget:TeamDied(99)
		clock.seconds = 30 * 60
		env.gadget:UnitDestroyed(10, 1, 3, 20, 3, 2)
		clock.seconds = 40 * 60
		env.gadget:GameOver({ 1 })

		assert.same({ { teamID = 1, score = 40 * 60 }, none, none }, env.awards.sleep)
	end)

	it("keeps the time a team slept before it died", function()
		local clock = { seconds = 0 }
		local env = startGame({ 1, 2 }, clock)
		clock.seconds = 20 * 60
		env.gadget:TeamDied(2)
		clock.seconds = 35 * 60
		env.gadget:UnitDestroyed(10, 1, 3, 20, 3, 1)
		clock.seconds = 40 * 60
		env.gadget:GameOver({ 1 })

		assert.same({ { teamID = 1, score = 35 * 60 }, { teamID = 2, score = 20 * 60 }, none }, env.awards.sleep)
	end)

	-- Each team has one player with the same ID as the team.
	local function trackConnections(env)
		local connected = { [1] = true, [2] = true }
		env.Spring.GetPlayerList = function(teamID)
			return { teamID }
		end
		env.Spring.GetPlayerInfo = function(playerID)
			return "player", connected[playerID], false
		end
		return connected
	end

	it("stops counting when the last player of a team disconnects", function()
		local clock = { seconds = 0 }
		local env = startGame({ 1, 2 }, clock)
		local connected = trackConnections(env)
		clock.seconds = 5 * 60
		connected[2] = false
		env.gadget:GameFrame(clock.seconds * 30)
		clock.seconds = 40 * 60
		env.gadget:GameFrame(clock.seconds * 30)
		env.gadget:GameOver({ 1 })

		assert.same({ { teamID = 1, score = 40 * 60 }, none, none }, env.awards.sleep)
	end)

	it("leaves out the time a player was disconnected", function()
		local clock = { seconds = 0 }
		local env = startGame({ 1, 2 }, clock)
		local connected = trackConnections(env)
		clock.seconds = 10 * 60
		connected[2] = false
		env.gadget:GameFrame(clock.seconds * 30)
		clock.seconds = 20 * 60
		connected[2] = true
		env.gadget:GameFrame(clock.seconds * 30)
		clock.seconds = 40 * 60
		env.gadget:GameOver({ 1 })

		assert.same({ { teamID = 1, score = 40 * 60 }, { teamID = 2, score = 30 * 60 }, none }, env.awards.sleep)
	end)
end)
