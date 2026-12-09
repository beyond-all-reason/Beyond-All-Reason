local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local MissionSpecEnv = require("mission_api.spec_helper")

local env = MissionSpecEnv.new()

MissionApiBuilder.new():Install()

local actions = MissionSpecEnv.include(env, "luarules/mission_api/actions/game/ceasefire.lua")
local makeCeasefire, breakCeasefire = actions[1], actions[2]
local summarizeSchema = require("mission_api.schema_spec_helper")

local CMD = env.CMD ---@type table

describe("mission_api.actions.ceasefire", function()
	local mission ---@type table
	local alliances ---@type table[]
	local commandsByUnit ---@type table<integer, table[]>

	before_each(function()
		mission = MissionApiBuilder.new():Install()
		alliances = {}
		commandsByUnit = { [1] = {}, [2] = {}, [11] = {}, [12] = {} }
		env.Spring.SetAlly = function(allyTeamID, otherAllyTeamID, allied)
			alliances[#alliances + 1] = { allyTeamID, otherAllyTeamID, allied }
		end
		env.Spring.GetTeamList = function(allyTeamID)
			return { allyTeamID }
		end
		env.Spring.GetTeamUnits = function(teamID)
			return teamID == 0 and { 1, 2 } or { 11, 12 }
		end
		env.Spring.GetUnitAllyTeam = function(unitID)
			return unitID < 10 and 0 or 1
		end
		env.Spring.GetUnitCommands = function(unitID)
			return commandsByUnit[unitID]
		end
	end)

	it("declares MakeCeasefire's type and parameters", function()
		assert.are.same({
			type = "MakeCeasefire",
			allianceName = "AllianceName!",
			otherAllianceName = "AllianceName!",
			mutual = "Boolean",
		}, summarizeSchema(makeCeasefire))
	end)

	it("declares BreakCeasefire's type and parameters", function()
		assert.are.same({
			type = "BreakCeasefire",
			allianceName = "AllianceName!",
			otherAllianceName = "AllianceName!",
			mutual = "Boolean",
		}, summarizeSchema(breakCeasefire))
	end)

	describe("MakeCeasefire", function()
		it("allies both alliances with each other", function()
			makeCeasefire.actionFunction(0, 1)
			assert.are.same({ { 0, 1, true }, { 1, 0, true } }, alliances)
		end)

		it("allies only the first alliance with the second when it is not mutual", function()
			makeCeasefire.actionFunction(0, 1, false)
			assert.are.same({ { 0, 1, true } }, alliances)
		end)

		it("removes attack, fight, and manual fire orders on the other alliance's units", function()
			commandsByUnit[1] = {
				{ id = CMD.ATTACK, params = { 11 }, tag = 100 },
				{ id = CMD.FIGHT, params = { 12 }, tag = 101 },
				{ id = CMD.MANUALFIRE, params = { 11 }, tag = 102 },
			}
			makeCeasefire.actionFunction(0, 1, false)
			assert.are.same(
				{ { unitOrders = { [1] = { { CMD.REMOVE, { 100, 101, 102 } } } } } },
				mission.calls.giveOrders
			)
		end)

		it("removes the other alliance's attack orders when it is mutual", function()
			commandsByUnit[11] = { { id = CMD.ATTACK, params = { 2 }, tag = 200 } }
			makeCeasefire.actionFunction(0, 1)
			assert.are.same({ { unitOrders = { [11] = { { CMD.REMOVE, { 200 } } } } } }, mission.calls.giveOrders)
		end)

		it("keeps attack orders on its own units, ground attacks, and other orders", function()
			commandsByUnit[1] = {
				{ id = CMD.ATTACK, params = { 2 }, tag = 100 },
				{ id = CMD.ATTACK, params = { 50, 0, 50 }, tag = 101 },
				{ id = CMD.MOVE, params = { 50, 0, 50 }, tag = 102 },
				{ id = CMD.GUARD, params = { 11 }, tag = 103 },
			}
			makeCeasefire.actionFunction(0, 1, false)
			assert.are.same({}, mission.calls.giveOrders)
		end)

		it("keeps the other alliance's attack orders when it is not mutual", function()
			commandsByUnit[11] = { { id = CMD.ATTACK, params = { 2 }, tag = 200 } }
			makeCeasefire.actionFunction(0, 1, false)
			assert.are.same({}, mission.calls.giveOrders)
		end)
	end)

	describe("BreakCeasefire", function()
		it("unallies both alliances from each other", function()
			breakCeasefire.actionFunction(0, 1)
			assert.are.same({ { 0, 1, false }, { 1, 0, false } }, alliances)
		end)

		it("unallies only the first alliance from the second when it is not mutual", function()
			breakCeasefire.actionFunction(0, 1, false)
			assert.are.same({ { 0, 1, false } }, alliances)
		end)

		it("gives no orders", function()
			commandsByUnit[1] = { { id = CMD.ATTACK, params = { 11 }, tag = 100 } }
			breakCeasefire.actionFunction(0, 1)
			assert.are.same({}, mission.calls.giveOrders)
		end)
	end)
end)
