local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local MissionSpecEnv = require("mission_api.spec_helper")

local env = MissionSpecEnv.new()

MissionApiBuilder.new():Install()

local actions = MissionSpecEnv.include(env, "luarules/mission_api/actions/game/ceasefire.lua")
local startCeasefire, endCeasefire = actions[1], actions[2]
local summarizeSchema = require("mission_api.schema_spec_helper")

local CMD = env.CMD ---@type table

describe("mission_api.actions.ceasefire", function()
	local mission ---@type table
	local alliances ---@type table[]
	local commandsByUnit ---@type table<integer, table[]>
	local ceasefireUpdateCount ---@type integer

	before_each(function()
		mission = MissionApiBuilder.new():Install()
		alliances = {}
		ceasefireUpdateCount = 0
		GG.CampaignAI = {
			UpdateCeasefires = function()
				ceasefireUpdateCount = ceasefireUpdateCount + 1
			end,
		}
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
		env.Spring.GetUnitCommandCount = function(unitID)
			return #commandsByUnit[unitID]
		end
		env.Spring.GetUnitCurrentCommand = function(unitID, index)
			local command = commandsByUnit[unitID][index]
			return command.id, 0, command.tag, unpack(command.params)
		end
	end)

	after_each(function()
		GG.CampaignAI = nil
	end)

	it("declares StartCeasefire's type and parameters", function()
		assert.are.same({
			type = "StartCeasefire",
			allianceName = "AllianceName!",
			otherAllianceName = "AllianceName!",
			mutual = "Boolean",
		}, summarizeSchema(startCeasefire))
	end)

	it("declares EndCeasefire's type and parameters", function()
		assert.are.same({
			type = "EndCeasefire",
			allianceName = "AllianceName!",
			otherAllianceName = "AllianceName!",
			mutual = "Boolean",
		}, summarizeSchema(endCeasefire))
	end)

	describe("StartCeasefire", function()
		it("allies both alliances with each other", function()
			startCeasefire.actionFunction(0, 1)
			assert.are.same({ { 0, 1, true }, { 1, 0, true } }, alliances)
		end)

		it("allies only the first alliance with the second when it is not mutual", function()
			startCeasefire.actionFunction(0, 1, false)
			assert.are.same({ { 0, 1, true } }, alliances)
		end)

		it("removes attack, fight, and manual fire orders on the other alliance's units", function()
			commandsByUnit[1] = {
				{ id = CMD.ATTACK, params = { 11 }, tag = 100 },
				{ id = CMD.FIGHT, params = { 12 }, tag = 101 },
				{ id = CMD.MANUALFIRE, params = { 11 }, tag = 102 },
			}
			startCeasefire.actionFunction(0, 1, false)
			assert.are.same(
				{ { unitOrders = { [1] = { { CMD.REMOVE, { 100, 101, 102 } } } } } },
				mission.calls.giveOrders
			)
		end)

		it("removes the other alliance's attack orders when it is mutual", function()
			commandsByUnit[11] = { { id = CMD.ATTACK, params = { 2 }, tag = 200 } }
			startCeasefire.actionFunction(0, 1)
			assert.are.same({ { unitOrders = { [11] = { { CMD.REMOVE, { 200 } } } } } }, mission.calls.giveOrders)
		end)

		it("keeps attack orders on its own units, ground attacks, and other orders", function()
			commandsByUnit[1] = {
				{ id = CMD.ATTACK, params = { 2 }, tag = 100 },
				{ id = CMD.ATTACK, params = { 50, 0, 50 }, tag = 101 },
				{ id = CMD.MOVE, params = { 50, 0, 50 }, tag = 102 },
				{ id = CMD.GUARD, params = { 11 }, tag = 103 },
			}
			startCeasefire.actionFunction(0, 1, false)
			assert.are.same({}, mission.calls.giveOrders)
		end)

		it("keeps the other alliance's attack orders when it is not mutual", function()
			commandsByUnit[11] = { { id = CMD.ATTACK, params = { 2 }, tag = 200 } }
			startCeasefire.actionFunction(0, 1, false)
			assert.are.same({}, mission.calls.giveOrders)
		end)

		it("has the campaign AIs update their ceasefires once", function()
			startCeasefire.actionFunction(0, 1)
			assert.are.equal(1, ceasefireUpdateCount)
		end)
	end)

	describe("EndCeasefire", function()
		it("unallies both alliances from each other", function()
			endCeasefire.actionFunction(0, 1)
			assert.are.same({ { 0, 1, false }, { 1, 0, false } }, alliances)
		end)

		it("unallies only the first alliance from the second when it is not mutual", function()
			endCeasefire.actionFunction(0, 1, false)
			assert.are.same({ { 0, 1, false } }, alliances)
		end)

		it("gives no orders", function()
			commandsByUnit[1] = { { id = CMD.ATTACK, params = { 11 }, tag = 100 } }
			endCeasefire.actionFunction(0, 1)
			assert.are.same({}, mission.calls.giveOrders)
		end)

		it("has the campaign AIs update their ceasefires once", function()
			endCeasefire.actionFunction(0, 1)
			assert.are.equal(1, ceasefireUpdateCount)
		end)
	end)
end)
