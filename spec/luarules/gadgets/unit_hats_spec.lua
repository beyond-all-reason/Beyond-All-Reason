local SpecEnv = require("spec/support/spec_env")

local WARP_IN_FRAME = 90
local COMMANDER_DEF_ID = 1
local PLAYER_COUNT = 400

-- What each player's commander wears after the warp-in frame, as sets of hat unit names.
local function wornCosmetics(holiday)
	local nameByID = {}
	local worn, players = {}, {}
	for playerID = 1, PLAYER_COUNT do
		players[playerID] = playerID
		worn[playerID] = {}
	end

	local env = SpecEnv.new({
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
			RemoveCallIn = function() end,
		},
		BAR = {
			Utilities = {
				Gametype = {
					GetCurrentHolidays = function()
						return { [holiday] = true }
					end,
				},
			},
		},
		Game = { spawnWarpInFrame = WARP_IN_FRAME },
		UnitDefs = { [COMMANDER_DEF_ID] = { name = "armcom", customParams = {} } },
		UnitDefNames = setmetatable({}, {
			__index = function(defs, name)
				nameByID[#nameByID + 1] = name
				defs[name] = { id = #nameByID }
				return defs[name]
			end,
		}),
		Spring = {
			UnitScript = {},
			GetModOptions = function()
				return { teamcolors_anonymous_mode = "disabled" }
			end,
			GetPlayerList = function()
				return players
			end,
			GetPlayerInfo = function(playerID)
				return "player", true, false, playerID
			end,
			GetTeamUnits = function(teamID)
				return { teamID }
			end,
			GetUnitDefID = function()
				return COMMANDER_DEF_ID
			end,
			GetUnitPosition = function()
				return 0, 0, 0
			end,
			CreateUnit = function(unitDefID, _, _, _, _, teamID)
				worn[teamID][nameByID[unitDefID]] = true
			end,
		},
	})
	SpecEnv.include(env, "luarules/gadgets/unit_hats.lua")
	env.gadget:GameFrame(WARP_IN_FRAME)
	return worn
end

describe("Hats", function()
	it("gives a conflicting hat and necklace the same chance, and never both", function()
		local brooms = 0
		for _, cosmetics in ipairs(wornCosmetics("halloween")) do
			if cosmetics.arm_necklace_halloween_broom then
				brooms = brooms + 1
				assert.is_nil(cosmetics.cor_hat_halloween_pumpkin)
				assert.is_nil(cosmetics.cor_hat_halloween_mask)
				assert.is_nil(cosmetics.leg_hat_halloween_mask)
			end
		end

		-- 5 in 8 when either slot can come first, 1 in 4 when the hat always does
		assert.is_true(brooms > PLAYER_COUNT / 2)
	end)
end)
