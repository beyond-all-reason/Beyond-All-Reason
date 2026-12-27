local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Take Manager opening queue", function()
	local function start(buildTime)
		local actions, messages = {}, {}
		local elapsed = 0
		local function returns(...)
			local values = { ... }
			return function()
				return unpack(values)
			end
		end
		local env = SpecEnv.new({
			gadget = {},
			SYNCED = { validationIdle = "ok" },
			BAR = { Utilities = { Gametype = { IsSinglePlayer = returns(false) } } },
			gadgetHandler = {
				IsSyncedCode = returns(false),
				AddSyncAction = function(_, name, callback)
					actions[name] = callback
				end,
			},
			UnitDefs = {
				[1] = { isBuilder = true, buildSpeed = 100, buildTime = 5000 },
				[2] = { buildSpeed = 0, buildTime = buildTime },
			},
			Spring = {
				GetModOptions = returns({}),
				GetMouseState = returns(1, 1),
				GetLastUpdateSeconds = function()
					return elapsed
				end,
				GetGameSeconds = returns(0),
				GetLocalTeamID = returns(0),
				GetLocalAllyTeamID = returns(0),
				GetGaiaTeamID = returns(3),
				GetMyPlayerID = returns(4),
				GetTeamList = returns({}),
				GetSpectatingState = returns(false),
				GetTeamRulesParam = function(team, key)
					assert.equal(0, team)
					assert.equal("pregameQueueTarget_4", key)
					return 42
				end,
				GetUnitDefID = function(id)
					assert.equal(42, id)
					return 1
				end,
				GetUnitCommands = returns({ { id = 5 }, { id = -2 }, { id = 10 }, { id = -2 } }),
				SendLuaRulesMsg = function(msg)
					messages[#messages + 1] = msg
				end,
			},
		})
		SpecEnv.include(env, "luarules/gadgets/cmd_idle_players.lua")
		env.gadget:Initialize()
		local function advance(seconds)
			elapsed = seconds
			env.gadget:Update()
			return messages[#messages]
		end

		advance(70)
		assert.equal("okidleplayers 1", advance(20))
		actions.OnGameStart()
		assert.equal("okidleplayers 0", messages[#messages])
		return advance
	end

	it("resets pregame idle time and grants both builds at the spawned commander's speed", function()
		local advance = start(2000)
		assert.equal("okidleplayers 0", advance(106))
		assert.equal("okidleplayers 0", advance(13))
		assert.equal("okidleplayers 1", advance(2))
	end)

	it("caps opening queue slack at 150 seconds", function()
		local advance = start(15000)
		assert.equal("okidleplayers 0", advance(216))
		assert.equal("okidleplayers 1", advance(15))
	end)
end)
