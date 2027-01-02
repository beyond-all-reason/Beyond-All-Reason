local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local COMMANDER = 1
local BUILDER = 2

local function loadGadget()
	local params = {}
	local env = SpecEnv.new({
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
		},
		UnitDefs = {
			[COMMANDER] = { customParams = { iscommander = true } },
			[BUILDER] = { customParams = {} },
		},
		Spring = {
			GetTeamList = function()
				return { 0, 1 }
			end,
			GetTeamInfo = function(teamID)
				return teamID, 0, false, false, "", teamID
			end,
			GetTeamUnitDefCount = function()
				return 0
			end,
			GetTeamRulesParam = function(teamID, key)
				return params[teamID] and params[teamID][key] and params[teamID][key].value
			end,
			SetTeamRulesParam = function(teamID, key, value, access)
				params[teamID] = params[teamID] or {}
				params[teamID][key] = { value = value, access = access }
			end,
		},
	})
	SpecEnv.include(env, "luarules/gadgets/game_com_counter.lua")
	return env.gadget, params
end

describe("Com Counter commanderLost", function()
	it("publishes to everyone that a team lost its commander, once it had one", function()
		local gadget, params = loadGadget()
		assert.is_nil(params[0] and params[0].commanderLost)

		gadget:UnitCreated(10, COMMANDER, 0)
		gadget:UnitCreated(11, BUILDER, 0)
		gadget:UnitDestroyed(11, BUILDER, 0)
		assert.is_nil(params[0].commanderLost)

		gadget:UnitDestroyed(10, COMMANDER, 0)
		assert.same({ value = 1, access = { public = true } }, params[0].commanderLost)
		assert.is_nil(params[1] and params[1].commanderLost)
	end)

	it("marks the giver and clears the receiver when a commander changes team", function()
		local gadget, params = loadGadget()
		gadget:UnitCreated(10, COMMANDER, 0)
		gadget:UnitCreated(20, COMMANDER, 1)
		gadget:UnitDestroyed(20, COMMANDER, 1)
		assert.equal(1, params[1].commanderLost.value)

		gadget:UnitTaken(10, COMMANDER, 0, 1)
		assert.equal(1, params[0].commanderLost.value)
		assert.equal(0, params[1].commanderLost.value)
	end)
end)
