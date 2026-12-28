local SpecEnv = require("spec/support/spec_env")

local function noop() end

local function spawnSecondPlayer(height)
	local x, z
	local env = SpecEnv.new({
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
			RemoveGadget = noop,
		},
		GG = { teamStartPoints = { [0] = { 1000, 0, 1000 } }, playerStartingUnits = {} },
		SendToUnsynced = noop,
		UnitDefNames = { armcom = { id = 1 }, corcom = { id = 2 }, legcom = { id = 3 } },
		math = {
			random = function()
				return 1
			end,
		},
		Spring = {
			GetModOptions = function()
				return { coop = true }
			end,
			GetPlayerList = function()
				return { 0, 1 }
			end,
			GetPlayerInfo = function()
				return "", true, false, 0, 0
			end,
			GetTeamRulesParam = function()
				return 1
			end,
			GetGroundHeight = height,
			CreateUnit = function(_, unitX, _, unitZ)
				x, z = unitX, unitZ
				return 1
			end,
			SetUnitRulesParam = noop,
		},
		includes = {
			["luarules/gadgets/include/startbox_utilities.lua"] = {
				ClosestPos = function(_, posX, posZ)
					return posX, posZ
				end,
			},
		},
	})
	SpecEnv.include(env, "luarules/gadgets/game_coop_II.lua")
	env.gadget:GameFrame(0)

	return x, z
end

describe("game_coop_II", function()
	it("puts an unplaced player on the ring around the team's start", function()
		local x, z = spawnSecondPlayer(function()
			return 0
		end)
		assert.near(1045, x, 0.01)
		assert.near(1000, z, 0.01)
	end)

	it("passes over a ring position with a cliff on its -z side", function()
		local x, z = spawnSecondPlayer(function(_, z)
			return z < 998 and 100 or 0
		end)
		assert.near(1041.57, x, 0.01)
		assert.near(1017.22, z, 0.01)
	end)
end)
