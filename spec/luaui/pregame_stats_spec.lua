local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Pregame statistics", function()
	it("preserves count and explicit nil queries, and corrects every sample without hiding later losses", function()
		local offsets = { pregameUnitsProduced = -3, pregameUnitsDied = -3 }
		local env = SpecEnv.new({
			Spring = {
				GetTeamRulesParam = function(_, key)
					return offsets[key]
				end,
				GetTeamStatsHistory = function(team, ...)
					if team < 0 then
						return nil
					end
					if select("#", ...) == 0 then
						return 2
					end
					return {
						{ unitsProduced = 4, unitsDied = 3 },
						{ unitsProduced = 5, unitsDied = 4, metalUsed = 20 },
					}
				end,
			},
		})
		SpecEnv.include(env, "luaui/Include/pregame_stats.lua")
		local history = env.Spring.GetTeamStatsHistory
		assert.equal(2, history(0))
		assert.is_nil(history(-1, 0, 2))
		assert.is_table(history(0, nil))
		assert.same(
			{ { unitsProduced = 1, unitsDied = 0 }, { unitsProduced = 2, unitsDied = 1, metalUsed = 20 } },
			history(0, 0, history(0))
		)
		offsets = {}
		assert.equal(4, history(0, 1)[1].unitsProduced)
	end)
end)
