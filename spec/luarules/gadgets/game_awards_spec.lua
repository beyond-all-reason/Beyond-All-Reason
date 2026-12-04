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

describe("destruction awards", function()
	it("credits an armed extractor to economy and an armed generator to combat", function()
		local attackerTeam = 1
		local env = SpecEnv.new({
			gadget = {},
			gadgetHandler = { IsSyncedCode = constant(true) },
			UnitDefs = { armedStructure(0.001, 0, 240), armedStructure(0, 100, 500) },
			Spring = {
				GetGaiaTeamID = constant(99),
				GetAllyTeamList = constant({ attackerTeam }),
				GetTeamList = constant({ attackerTeam }),
				GetTeamLuaAI = function() end,
				GetTeamInfo = function() end,
				GetPlayerList = constant({ 0 }),
				GetPlayerInfo = function() end,
				AreTeamsAllied = constant(false),
				GetGameSeconds = constant(30),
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
		env.gadget:UnitDestroyed(10, 1, 2, 20, 3, attackerTeam)
		env.gadget:UnitDestroyed(11, 2, 2, 20, 3, attackerTeam)
		env.gadget:GameOver({ attackerTeam })

		assert.same({ teamID = attackerTeam, score = 60 * 240 }, env.awards.ecoKill[1])
		assert.same({ teamID = attackerTeam, score = 60 * 500 }, env.awards.fightKill[1])
	end)
end)
