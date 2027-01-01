local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local GADGET_PATH = "luarules/gadgets/api_damage_stats.lua"
local HUMAN_TEAM = 0
local OTHER_HUMAN_TEAM = 1
local AI_TEAM = 2
local GAIA_TEAM = 3

local function loadGadget(pveMode, teamList, sentModes)
	local env = SpecEnv.new({
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return false
			end,
		},
		UnitDefs = {},
		BAR = {
			Utilities = {
				Gametype = {
					IsFFA = function()
						return false
					end,
					IsRaptors = function()
						return pveMode == "raptors"
					end,
					IsScavengers = function()
						return pveMode == "scavengers"
					end,
					IsPvE = function()
						return pveMode ~= nil
					end,
				},
			},
		},
		Script = {
			LuaUI = setmetatable({
				SendStats_GameMode = function(mode)
					sentModes[#sentModes + 1] = mode
				end,
			}, {
				__call = function()
					return true
				end,
			}),
		},
		Spring = {
			GetGaiaTeamID = function()
				return GAIA_TEAM
			end,
			GetTeamInfo = function(teamID)
				return teamID, 0, false, teamID == AI_TEAM
			end,
			GetTeamList = function()
				return teamList
			end,
		},
	})
	return SpecEnv.include(env, GADGET_PATH), env.gadget
end

local function gameMode(teamList)
	local sentModes = {}
	local _, gadget = loadGadget(nil, teamList, sentModes)
	assert.is_function(gadget.Initialize, "the gadget did not load in a game without a PvE AI")

	gadget:Initialize()
	gadget:GameOver()

	return sentModes[1]
end

describe("api_damage_stats", function()
	it("does not load in raptor or scavenger games", function()
		for _, pveMode in ipairs({ "raptors", "scavengers" }) do
			local loaded, gadget = loadGadget(pveMode, { HUMAN_TEAM, OTHER_HUMAN_TEAM, AI_TEAM, GAIA_TEAM }, {})

			assert.is_false(loaded, pveMode)
			assert.is_nil(gadget.UnitDamaged, pveMode)
		end
	end)

	it("reports the mode of a game against an AI by its human teams alone", function()
		assert.equal("single player", gameMode({ HUMAN_TEAM, AI_TEAM, GAIA_TEAM }))
		assert.equal("team", gameMode({ HUMAN_TEAM, OTHER_HUMAN_TEAM, AI_TEAM, GAIA_TEAM }))
	end)
end)
