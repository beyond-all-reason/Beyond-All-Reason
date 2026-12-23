local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local GADGET_PATH = "luarules/gadgets/api_damage_stats.lua"
local HUMAN_TEAM = 0
local OTHER_HUMAN_TEAM = 1
local AI_TEAM = 2
local GAIA_TEAM = 3

local function loadGadget(isRaptors, teamList, sentModes)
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
						return isRaptors
					end,
					IsScavengers = function()
						return not isRaptors
					end,
					IsPvE = function()
						return true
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

local function scavengerGameMode(teamList)
	local sentModes = {}
	local _, gadget = loadGadget(false, teamList, sentModes)
	assert.is_function(gadget.Initialize, "the gadget did not load in a scavenger game")

	gadget:Initialize()
	gadget:GameOver()

	return sentModes[1]
end

describe("api_damage_stats", function()
	it("does not load in raptor games", function()
		local loaded, gadget = loadGadget(true, { HUMAN_TEAM, OTHER_HUMAN_TEAM, AI_TEAM, GAIA_TEAM }, {})

		assert.is_false(loaded)
		assert.is_nil(gadget.UnitDamaged)
	end)

	it("reports the mode of a scavenger game by its human teams alone", function()
		assert.equal("single player", scavengerGameMode({ HUMAN_TEAM, AI_TEAM, GAIA_TEAM }))
		assert.equal("team", scavengerGameMode({ HUMAN_TEAM, OTHER_HUMAN_TEAM, AI_TEAM, GAIA_TEAM }))
	end)
end)
