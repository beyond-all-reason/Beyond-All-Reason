local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local WANT_CLOAK = 37382
local HOLD, AT_WILL = 0, 3
local TEAM, UNIT, DEF = 0, 7, 1

describe("Cloak Fire State", function()
	---@type any, any, any, any, any
	local widget, state, wantCloak, evolvedID, orderedUnits

	local function cloak(value)
		wantCloak = value
		widget:UnitCommand(UNIT, DEF, TEAM, WANT_CLOAK, { value })
	end

	before_each(function()
		widget, state, wantCloak, evolvedID = {}, AT_WILL, 0, nil
		local env = SpecEnv.new({
			widget = widget,
			WG = {
				firestate = {
					setFirestateForUnits = function(newState, unitIDs)
						state, orderedUnits = newState, unitIDs
					end,
				},
			},
			CMD = { FIRESTATE_HOLDFIRE = 0 },
			GameCMD = { WANT_CLOAK = WANT_CLOAK },
			UnitDefs = { { canCloak = true, customParams = { firestateoncloak = "0" } } },
			widgetHandler = { RegisterUnitCommand = function() end },
			require = function(path)
				if path == "modules/custom_firestate_defs" then
					return {
						HOLD_FIRE = HOLD,
						getUnitUserFirestate = function()
							return state
						end,
						fromEngineFirestate = function(engineState)
							return engineState
						end,
					}
				end
			end,
			Spring = {
				GetLocalTeamID = function()
					return TEAM
				end,
				GetSpectatingState = function()
					return false
				end,
				IsReplay = function()
					return false
				end,
				GetAllUnits = function()
					return { UNIT }
				end,
				GetUnitDefID = function()
					return DEF
				end,
				GetUnitTeam = function()
					return TEAM
				end,
				GetUnitRulesParam = function(_, name)
					if name == "unit_evolved" then
						return evolvedID
					end
					return wantCloak
				end,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/unit_cloak_firestate.lua")
		widget:Initialize()
	end)

	it("holds fire while cloaked and restores the state after", function()
		cloak(1)
		assert.equals(HOLD, state)
		cloak(0)
		assert.equals(AT_WILL, state)
	end)

	it("keeps the original state over a repeated cloak order", function()
		cloak(1)
		cloak(1)
		cloak(0)
		assert.equals(AT_WILL, state)
	end)

	it("leaves a decloaked unit alone on a repeated decloak order", function()
		cloak(0)
		cloak(0)
		assert.equals(AT_WILL, state)
	end)

	it("forgets a cloaked unit that was taken, so a reused unitID starts fresh", function()
		cloak(1)
		widget:UnitTaken(UNIT, DEF, TEAM, TEAM + 1)
		state = 1
		cloak(1)
		cloak(0)
		assert.equals(1, state)
	end)

	it("gives the original state to the unit that a cloaked one evolved into", function()
		cloak(1)
		evolvedID = 8
		widget:UnitDestroyed(UNIT, DEF, TEAM)
		assert.equals(AT_WILL, state)
		assert.same({ 8 }, orderedUnits)
	end)
end)
