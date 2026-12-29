local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local GADGET_PATH = "luarules/gadgets/unit_resurrected.lua"

local TANK_DEF_ID = 1
local RAPTOR_DEF_ID = 2

local TANK = 10
local RAPTOR = 11
local WRECK = 20

describe("unit_resurrected", function()
	local stateReads ---@type integer
	local rulesParams ---@type table<integer, table>
	local gadget ---@type table

	before_each(function()
		stateReads, rulesParams = 0, { [WRECK] = {} }
		local env = SpecEnv.new({
			gadget = {},
			gadgetHandler = {
				IsSyncedCode = function()
					return true
				end,
			},
			CMD = { RESURRECT = 125, WAIT = 5, FIRE_STATE = 45, MOVE_STATE = 50 },
			Game = { gameSpeed = 30 },
			-- The engine gives a def without a corpse an empty string.
			UnitDefs = {
				[TANK_DEF_ID] = { corpse = "armstump_dead", isBuilding = false, isBuilder = false },
				[RAPTOR_DEF_ID] = { corpse = "", isBuilding = false, isBuilder = false },
			},
			Spring = {
				GetGameFrame = function()
					return 0
				end,
				GetUnitExperience = function()
					return 1.5
				end,
				GetUnitStates = function()
					stateReads = stateReads + 1
					return { firestate = 0, movestate = 2 }
				end,
				SetFeatureRulesParam = function(featureID, name, value)
					rulesParams[featureID][name] = value
				end,
			},
		})
		SpecEnv.include(env, GADGET_PATH)
		gadget = env.gadget
	end)

	it("hands the states and experience of a dead unit to its wreck", function()
		gadget:UnitDestroyed(TANK, TANK_DEF_ID, 0)
		gadget:FeatureCreated(WRECK, 0, TANK)

		assert.same({ previous_firestate = 0, previous_movestate = 2, previous_xp = 1.5 }, rulesParams[WRECK])
	end)

	it("reads no states from a unit that leaves no wreck", function()
		gadget:UnitDestroyed(RAPTOR, RAPTOR_DEF_ID, 0)

		assert.equal(0, stateReads)
	end)
end)
