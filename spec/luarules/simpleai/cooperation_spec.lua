-- luarules/simpleai/cooperation.lua: how the teams of a side get to tech level 2 together

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

-- Round 5, open: the answers of today, as if no team took part.
describe("SimpleAI's cooperation", function()
	it("leaves every team to itself", function()
		local game = SimpleAISupport.load({
			teams = { [0] = "SimpleAIHard", [1] = "", [2] = "SimpleAIHard" },
			allyTeams = { [0] = 0, [1] = 1, [2] = 0 },
			unitDefs = SimpleAISupport.ADVANCED_DEFS,
		})
		game.gadget:Initialize()
		game.run(0, 60)
		local ai = assert(game.ai)
		assert.are.same({}, ai.advancedPlans)
		assert.is_nil(ai.AdvancedTeamOf(0))
		assert.is_nil(ai.NextReceiver(0))
		assert.are.same(
			{ true, false, 0, true, false },
			{ ai.MayOrderArmy(0), ai.IsFunding(0), ai.ReceivedIncome(0), ai.HasAdvanced(2), ai.HandOver(1, 1, 0) }
		)
		assert.are.same({}, game.transfers)
	end)
end)
