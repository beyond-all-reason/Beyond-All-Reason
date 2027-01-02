-- luarules/gadgets/ai_simpleai.lua: what SimpleAI may do in one frame. places_spec.lua and spots_budget_spec.lua test what
-- the searches of a builder cost.

local BudgetWorld = VFS.Include("spec/luarules/simpleai/budget_world.lua")

local newGame, addUnits, runFrames = BudgetWorld.newGame, BudgetWorld.addUnits, BudgetWorld.runFrames
local SLOT_FRAMES, HUMAN_TEAM = BudgetWorld.SLOT_FRAMES, BudgetWorld.HUMAN_TEAM
local CONSTRUCTOR, SOLAR, TANK = BudgetWorld.CONSTRUCTOR, BudgetWorld.SOLAR, BudgetWorld.TANK

---A list of one builder per frame, as a turn goes through units 1 to count: each frame visits every 15th one, the first
---frame from the last one on.
---@param first integer? of the list
---@param last integer?
local function oneByOne(count, first, last)
	local byFrame = {}
	for newest = count, math.max(count - SLOT_FRAMES + 1, 1), -1 do
		for unitID = newest, 1, -SLOT_FRAMES do
			byFrame[#byFrame + 1] = { unitID }
		end
	end
	return { unpack(byFrame, first or 1, last or #byFrame) }
end

describe("SimpleAI's budget for a frame", function()
	it("lets the idle builders of a big team start one after the other, each once", function()
		local world, game = newGame({ [0] = "SimpleAI" })
		addUnits(world, 1, 20, CONSTRUCTOR, 0)
		addUnits(world, 101, 150, SOLAR, 0)
		game.gadget:Initialize()

		for i, builders in ipairs(oneByOne(20)) do
			world.queries = 0
			assert.are.same({ builders }, runFrames(world, game, i - 1, i - 1))
			assert.are.equal(31, world.queries) -- one list, and two questions about each place
		end
		assert.are.same({ {}, {}, {} }, runFrames(world, game, 20, 22))

		for unitID = 1, 20 do
			game.ai.StartPlan(unitID, SOLAR)
			world.units[unitID].commands = 0
		end
		assert.are.same(oneByOne(20), runFrames(world, game, 30, 49))
	end)

	it("lets a builder start in its own visit while no other one waits", function()
		local world, game = newGame({ [0] = "SimpleAI" })
		addUnits(world, 1, 15, CONSTRUCTOR, 0)
		addUnits(world, 101, 150, SOLAR, 0)
		game.gadget:Initialize()
		for i, builders in ipairs(oneByOne(15)) do
			assert.are.same({ builders }, runFrames(world, game, i - 1, i - 1))
			assert.are.same({}, game.ai.waitingBuilders)
		end
	end)

	it("counts projects that ask nothing, and each step of a scan as much as one of them", function()
		local world, game = newGame({ [0] = "SimpleAI" })
		addUnits(world, 1, 300, CONSTRUCTOR, 0)
		game.ai.BuildOptions[CONSTRUCTOR].generators = {}
		game.gadget:Initialize()
		world.projects = 0
		runFrames(world, game, 0, 0)
		assert.are.equal(5, world.projects) -- half of the others
		for frame = 1, 5 do
			world.projects = 0
			runFrames(world, game, frame, frame)
			-- Without an enemy the scan has three steps, one for the own team, and the next one comes 60 frames later.
			assert.are.equal(frame <= 3 and 9 or 10, world.projects)
		end
	end)

	for name, change in pairs({
		["has died"] = function(world, game)
			game.gadget:MetaUnitRemoved(4, CONSTRUCTOR, 0)
			world.units[4] = nil
		end,
		["has left the team"] = function(world, game)
			game.gadget:MetaUnitRemoved(4, CONSTRUCTOR, 0)
			world.units[4].team = HUMAN_TEAM
			game.gadget:MetaUnitAdded(4, CONSTRUCTOR, HUMAN_TEAM)
		end,
		["has got an order"] = function(world)
			world.units[4].commands = 1
		end,
	}) do
		it("passes over a waiting builder that " .. name, function()
			local world, game = newGame({ [0] = "SimpleAI", [HUMAN_TEAM] = "" })
			addUnits(world, 1, 20, CONSTRUCTOR, 0)
			addUnits(world, 101, 150, SOLAR, 0)
			game.gadget:Initialize()
			assert.are.same({ { 20 }, { 5 } }, runFrames(world, game, 0, 1))
			assert.are.equal(0, game.ai.waitingBuilders[4])
			change(world, game)
			assert.are.same({ { 19 } }, runFrames(world, game, 2, 2))
			assert.are.same(oneByOne(20, 5), runFrames(world, game, 3, 18)) -- all after 20, 5, 19 and 4
			assert.are.same({ {}, {}, {} }, runFrames(world, game, 19, 21))
		end)
	end

	-- Its unitID can be another unit's by the time that the queue comes to it.
	it("lets no builder wait that is in its death animation", function()
		local world, game = newGame({ [0] = "SimpleAI" })
		addUnits(world, 1, 20, CONSTRUCTOR, 0)
		addUnits(world, 101, 150, SOLAR, 0)
		game.gadget:Initialize()
		game.gadget:MetaUnitRemoved(19, CONSTRUCTOR, 0)
		world.units[19].dead = true
		runFrames(world, game, 0, 1) -- visits 20 and 5, then 19 and 4
		assert.are.equal(0, game.ai.waitingBuilders[4])
		assert.is_nil(game.ai.waitingBuilders[19])
	end)

	it("forgets the waiting builders of a team that is given back", function()
		-- It also searches the open ground around its start, where places cost less.
		local world, game = newGame({ [0] = false, [1] = "SimpleAI" }, 25)
		addUnits(world, 1, 20, CONSTRUCTOR, 0)
		addUnits(world, 101, 150, SOLAR, 0)
		game.gadget:Initialize()
		game.env.GG.SimpleAI.AdoptTeam(0)
		runFrames(world, game, 0, 46) -- first orders in the first turn of the team, projects from frame 45 on
		assert.is_truthy(next(game.ai.waitingBuilders))
		game.env.GG.SimpleAI.ReleaseTeam(0)
		for _, builders in ipairs(runFrames(world, game, 47, 100)) do
			assert.are.same({}, builders)
		end
	end)

	it("lets a builder build for its own team in the turn of another one", function()
		local world, game = newGame({ [0] = "SimpleAI", [1] = "SimpleAI" })
		addUnits(world, 1, 20, CONSTRUCTOR, 0, 1000)
		addUnits(world, 101, 150, SOLAR, 0, 1000)
		addUnits(world, 201, 202, CONSTRUCTOR, 1, 9000)
		addUnits(world, 301, 350, SOLAR, 1, 9000)
		game.gadget:Initialize()
		assert.are.same(oneByOne(20, 1, 15), runFrames(world, game, 0, SLOT_FRAMES - 1))
		assert.are.same(oneByOne(20, 16, 18), runFrames(world, game, SLOT_FRAMES, SLOT_FRAMES + 2))
		assert.are.equal(1, game.ai.slotTeamID)
		local rest = { { 7 }, { 6 }, { 202 }, { 201 } }
		assert.are.same(rest, runFrames(world, game, SLOT_FRAMES + 3, SLOT_FRAMES + 6))
		for _, order in ipairs(world.orders) do
			assert.are.equal(order.team, order.slotTeam)
			assert.is_true(math.abs(order.x - (order.team == 0 and 1000 or 9000)) <= 200, order.x)
		end
	end)

	it("starts no project in a frame with the first orders of an adopted team", function()
		local world, game = newGame({ [0] = "SimpleAI", [1] = false })
		addUnits(world, 1, 20, CONSTRUCTOR, 0)
		addUnits(world, 101, 150, SOLAR, 0)
		addUnits(world, 201, 290, TANK, 1)
		game.gadget:Initialize()
		game.env.GG.SimpleAI.AdoptTeam(1)
		runFrames(world, game, 0, SLOT_FRAMES - 1)
		for _, builders in ipairs(runFrames(world, game, SLOT_FRAMES, 2 * SLOT_FRAMES - 1)) do
			assert.are.same({}, builders)
		end
		assert.are.same(oneByOne(20, 16), runFrames(world, game, 2 * SLOT_FRAMES, 2 * SLOT_FRAMES + 4))
	end)

	it("sends eight army units, and in the next turns the rest of 300 idle ones", function()
		local world, game = newGame({ [0] = "SimpleAI" })
		addUnits(world, 1, 300, TANK, 0)
		game.gadget:Initialize()
		local sent, timesSent = {}, {}
		for frame = 0, 4 * SLOT_FRAMES - 1 do
			world.sent = {}
			runFrames(world, game, frame, frame)
			assert.is_true(#world.sent <= 8)
			local turn = math.floor(frame / SLOT_FRAMES) + 1
			sent[turn] = (sent[turn] or 0) + #world.sent
			for _, unitID in ipairs(world.sent) do
				timesSent[unitID] = (timesSent[unitID] or 0) + 1
			end
		end
		assert.are.same({ 120, 120, 60, 0 }, sent)
		for unitID = 1, 300 do
			assert.are.equal(1, timesSent[unitID])
		end
	end)
end)
