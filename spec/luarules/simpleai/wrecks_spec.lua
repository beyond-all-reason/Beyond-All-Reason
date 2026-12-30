-- luarules/simpleai/wrecks.lua: fields of wrecks, and who goes to them

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local BUILDER, CONSTRUCTOR = 1, SimpleAISupport.CONSTRUCTOR

describe("SimpleAI's wrecks", function()
	it("are no field for anyone yet, and nobody reads them", function()
		local game = SimpleAISupport.load({
			teams = { [0] = "SimpleAIHard" },
			unitDefs = SimpleAISupport.BUILDER_DEFS,
			units = { [BUILDER] = { defID = CONSTRUCTOR, team = 0, x = 1000, z = 1000 } },
			features = { [1] = { defID = SimpleAISupport.WRECK, x = 1200, z = 1000, metal = 1000 } },
		})
		local ai = assert(game.ai)
		game.gadget:Initialize()
		assert.is_nil(ai.StepWrecks())
		assert.is_nil(ai.ClaimField(BUILDER, 1))
		assert.is_nil(ai.ReleaseField(BUILDER))
		assert.is_nil((ai.BestField(0, BUILDER, CONSTRUCTOR, 6000)))
		assert.are.equal(0, game.featureQueries)
	end)
end)
