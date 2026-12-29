local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local PVE_LIMIT, GAIA_LIMIT = 3500, 500

-- Team 0 is a player, team 1 the given Lua AI, team 2 Gaia. Returns the maxunits after the start of the game.
local function maxUnitsWith(luaAI)
	local maxUnits = { [0] = 2000, [1] = 2000, [2] = 28000 }

	local env = SpecEnv.new({
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
		},
		BAR = { Utilities = {} },
		Game = { maxUnits = 32000 },
		Spring = {
			GetModOptions = function()
				return { maxunits = 2000 }
			end,
			GetGameFrame = function()
				return 0
			end,
			GetGaiaTeamID = function()
				return 2
			end,
			GetAllyTeamList = function()
				return { 0, 1, 2 }
			end,
			GetTeamList = function(allyTeamID)
				return allyTeamID and { allyTeamID } or { 0, 1, 2 }
			end,
			GetTeamInfo = function(teamID)
				return teamID, 0, false, false, "", teamID
			end,
			GetTeamLuaAI = function(teamID)
				return teamID == 1 and luaAI or ""
			end,
			GetTeamMaxUnits = function(teamID)
				return maxUnits[teamID]
			end,
			GetTeamUnitCount = function()
				return 0
			end,
			GetTeamRulesParam = function() end,
			TransferTeamMaxUnits = function(fromTeamID, toTeamID, amount)
				maxUnits[fromTeamID] = maxUnits[fromTeamID] - amount
				maxUnits[toTeamID] = maxUnits[toTeamID] + amount
				return true
			end,
		},
	})
	env.BAR.Utilities.IsPvETeam = SpecEnv.include(env, "common/springUtilities/teamFunctions.lua").IsPvETeam
	SpecEnv.include(env, "luarules/gadgets/game_dynamic_maxunits.lua")
	env.gadget:Initialize()

	return maxUnits
end

describe("game_dynamic_maxunits", function()
	it("gives the fixed share to the raptors and the scavengers, and to no other Lua AI", function()
		local fixedShare = {}
		for _, luaAI in ipairs(VFS.Include("luaai.lua")) do
			local maxUnits = maxUnitsWith(luaAI.name)
			fixedShare[luaAI.name] = maxUnits[1] == PVE_LIMIT
			assert.are.equal(2000, maxUnits[0])
			assert.is_true(maxUnits[2] >= GAIA_LIMIT)
		end

		assert.are.same({
			SimpleAI = false,
			SimpleAIEasy = false,
			SimpleAIHard = false,
			SimpleDefenderAI = false,
			SimpleConstructorAI = false,
			SimpleCheaterAI = false,
			ScavengersAI = true,
			RaptorsAI = true,
		}, fixedShare)
	end)
end)
