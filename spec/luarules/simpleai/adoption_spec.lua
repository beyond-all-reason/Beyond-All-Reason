-- luarules/simpleai/adoption.lua: what the units of an adopted team go on with when it is given back

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local CMD_STOP = 0
local BUILDER = 1

---@param isTimed boolean the builder is at work that never ends
---@return integer[] cmdIDs of the orders that the builder of an adopted team gets at the release
local function ordersOfRelease(isTimed)
	local game = SimpleAISupport.load({
		teams = { [0] = false },
		unitDefs = SimpleAISupport.BUILDER_DEFS,
		units = { [BUILDER] = { defID = SimpleAISupport.CONSTRUCTOR, team = 0, x = 4000, z = 4000, commands = 1 } },
	})
	local ai = assert(game.ai)
	game.gadget:Initialize()
	ai.AdoptTeam(0)
	ai.areaWorkEnds[BUILDER] = isTimed and 900 or nil
	ai.ReleaseTeam(0)
	local given = {}
	for i, order in ipairs(game.orders) do
		assert.are.equal(BUILDER, order.unitID)
		given[i] = order.cmdID
	end
	return given
end

describe("A team that SimpleAI adopts", function()
	it("does not count what is in its death animation", function()
		local COMMANDER = SimpleAISupport.COMMANDER
		local game = SimpleAISupport.load({
			teams = { [0] = false },
			unitDefs = SimpleAISupport.BUILDER_DEFS,
			units = {
				[1] = { defID = COMMANDER, team = 0, x = 1000, z = 1000, dead = true },
				[2] = { defID = COMMANDER, team = 0, x = 4000, z = 5000 },
			},
		})
		local ai = assert(game.ai)
		game.gadget:Initialize()
		ai.AdoptTeam(0)
		assert.are.same({ [2] = true }, ai.firstOrders.waiting[0])
		assert.are.same({ x = 4000, z = 5000 }, ai.commanderHome[0])
	end)
end)

describe("A team given back by SimpleAI", function()
	-- The order in front does not tell: the engine puts repairs before a guard, and single targets before an area.
	it("has no builder that works on without an end", function()
		assert.are.same({ CMD_STOP }, ordersOfRelease(true))
	end)

	it("lets its builders finish all other orders", function()
		assert.are.same({}, ordersOfRelease(false))
	end)

	it("has no cloaked commander and no forward point", function()
		local COMMANDER, COMMANDERS = SimpleAISupport.COMMANDER, { 1, 2 }
		local game = SimpleAISupport.load({
			teams = { [0] = false },
			unitDefs = SimpleAISupport.BUILDER_DEFS,
			units = {
				[1] = { defID = COMMANDER, team = 0, x = 1000, z = 1000 },
				[2] = { defID = COMMANDER, team = 0, x = 4000, z = 5000 },
			},
		})
		local ai = assert(game.ai)
		game.gadget:Initialize()
		ai.AdoptTeam(0)
		game.run(0, 0)
		game.units[1].rulesParams = { wantcloak = 1 }
		for _, unitID in ipairs(COMMANDERS) do
			ai.areaWorkEnds[unitID] = nil
		end
		ai.forwardPoints[0] = { teamID = 0, x = 1, z = 1, halfX = 1, halfZ = 1, neededAt = 0, isStaffed = true }
		game.orders = {}
		ai.ReleaseTeam(0)
		assert.are.equal(1, #game.orders) -- none for the one that is visible
		assert.are.equal(0, game.units[1].rulesParams.wantcloak)
		assert.is_nil(ai.forwardPoints[0])
	end)
end)
