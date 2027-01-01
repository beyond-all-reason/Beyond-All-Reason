-- luarules/simpleai/builders.lua: what a constructor does about enemies where allied units hold the place, and the job that one
-- that fled keeps for later. army.lua tells which places are held, economy.lua takes the job up again.

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local CONSTRUCTOR, SOLAR, TURRET = SimpleAISupport.CONSTRUCTOR, SimpleAISupport.SOLAR, SimpleAISupport.TURRET
local MEX, TANK = SimpleAISupport.MEX, SimpleAISupport.TANK
local TEAM, ENEMY = 0, 1
local BUILDER, THREAT = 1, 11
local MOVE, RECLAIM = 10, 90
local SPOT = { x = 5000, y = 50, z = 4000 }

---@class SimpleAIResumeGame : SimpleAISpecGame
---@field ai SimpleAIContext
---@field isHeld boolean what army.lua answers for the place of the builder
---@field asked integer how often it was asked

---A constructor at 4000, 4000 with an enemy near it, a tank by default. ai.slotFrame is 30.
---@param dials table?
---@param enemyDefID integer?
---@return SimpleAIResumeGame
local function load(dials, enemyDefID)
	local game ---@type any
	game = SimpleAISupport.load({
		teams = { [TEAM] = "SimpleAI", [ENEMY] = "" },
		unitDefs = SimpleAISupport.BUILDER_DEFS,
		metalSpots = { SPOT },
		units = {
			[BUILDER] = { defID = CONSTRUCTOR, team = TEAM, x = 4000, z = 4000, commands = 1 },
			[THREAT] = { defID = enemyDefID or TANK, team = ENEMY, x = 4300, z = 4000, seenBy = { [0] = "los" } },
		},
		startPositions = { [TEAM] = { x = 4000, z = 4000 } },
		dials = table.merge({ cover = 1.5 }, dials or {}),
		afterFile = {
			["army.lua"] = function(ai)
				function ai.IsCovered()
					game.asked = game.asked + 1
					return game.isHeld
				end
			end,
		},
	})
	game.isHeld, game.asked = false, 0
	game.gadget:Initialize()
	game.ai.slotTeamID, game.ai.slotUnits, game.ai.queriesLeft, game.ai.slotFrame = TEAM, { BUILDER }, 100, 30
	return game
end

---The constructor is on its way to build that, and the enemy is near.
local function plan(game, need, unitDefID, x, z, spot)
	game.ai.GiveOrderAt(BUILDER, -unitDefID, x, 50, z, 2, 0)
	game.ai.SetPlan(BUILDER, TEAM, need, 1, unitDefID, spot, x, z, 2)
end

---@return table? job that it keeps
local function flee(game)
	game.orders = {}
	game.ai.DefendConstructor(BUILDER)
	assert.are.equal(MOVE, assert(game.orders[1]).cmdID)
	assert.is_nil(game.ai.plans[BUILDER])
	local jobs = game.ai.storedJobs[BUILDER]
	return jobs and jobs.resumed
end

describe("SimpleAI's constructor beside an armed enemy", function()
	it("goes on with its work where allied units hold the place, and flees at once when they are gone", function()
		local game = load()
		plan(game, "energy", SOLAR, 4200, 4000)
		game.isHeld, game.orders = true, {}
		game.ai.DefendConstructor(BUILDER)
		assert.are.same({}, game.orders)
		assert.is_not_nil(game.ai.plans[BUILDER])
		game.isHeld = false
		assert.is_not_nil(flee(game))
	end)

	it("does not ask for that with a dial of 0", function()
		local game = load({ cover = 0 })
		game.isHeld = true
		plan(game, "energy", SOLAR, 4200, 4000)
		assert.is_nil(flee(game)) -- and keeps nothing
		assert.is_false(game.ai.MayBuildAt(4200, 4000, TEAM) and game.ai.IsMarked(4200, 4000, TEAM))
		assert.are.equal(0, game.asked)
	end)
end)

describe("A place for a building of SimpleAI", function()
	it("is open when it is safe or held by allied units, with the dial for that", function()
		for cover, isOpen in pairs({ [0] = false, [1.5] = true }) do
			local game = load({ cover = cover })
			assert.is_true(game.ai.MayBuildAt(5000, 4000, TEAM))
			game.ai.danger[0][1] = { x = 5000, z = 4500, ends = 100 }
			assert.is_false(game.ai.MayBuildAt(5000, 4000, TEAM))
			game.isHeld = true
			assert.are.equal(isOpen, game.ai.MayBuildAt(5000, 4000, TEAM))
			assert.is_false(game.ai.IsSafe(5000, 4000, TEAM)) -- forward points and radars keep away
			assert.are.equal(isOpen, select(2, game.ai.OpenSpot(TEAM, BUILDER)) == SPOT)
		end
	end)
end)

describe("The job of a constructor of SimpleAI that fled", function()
	it("is what it was on the way to build, for 60 seconds", function()
		local game = load()
		plan(game, "extractor", MEX, SPOT.x, SPOT.z, SPOT)
		local job = { need = "extractor", defID = MEX, x = 5000, z = 4000, facing = 2, spot = SPOT, ends = 1830 }
		assert.are.same(job, flee(game))
		assert.is_nil(game.ai.claims[TEAM][SPOT]) -- others may take it

		game = load()
		plan(game, "outpost", TURRET, 4200, 4000)
		local post = { x = 4200, z = 4000 }
		assert(game.ai.plans[BUILDER]).post = post
		assert.are.equal(post, assert(flee(game)).post)
	end)

	it("does not take the place of its follow-up", function()
		local game = load()
		local followUp = { need = "outpost", defID = TURRET, x = 4000, z = 4000, ends = 900 }
		game.ai.storedJobs[BUILDER] = { followUp = followUp }
		plan(game, "energy", SOLAR, 4200, 4000)
		assert.are.equal(SOLAR, assert(flee(game)).defID)
		assert.are.equal(followUp, game.ai.storedJobs[BUILDER].followUp)
	end)

	it("is none for one that it took up again already", function()
		local game = load()
		local mark = { need = "energy", defID = SOLAR, x = 4200, z = 4000, ends = 0, isRetry = true } -- of economy.lua
		game.ai.storedJobs[BUILDER] = { resumed = mark }
		plan(game, "energy", SOLAR, 4200, 4000)
		assert.are.equal(mark, flee(game))
	end)

	it("is none for work without a building, or for one that is begun", function()
		local game = load()
		game.ai.SetPlan(BUILDER, TEAM, "wreck", 1)
		game.ai.GiveOrderAt(BUILDER, RECLAIM, 4000, 50, 4000, 400, 0)
		assert.is_nil(flee(game))

		game = load()
		plan(game, "energy", SOLAR, 4200, 4000)
		game.ai.StartPlan(BUILDER, SOLAR)
		assert.is_nil(flee(game))
	end)

	it("is none for one that turns to an unarmed building", function()
		local game = load(nil, SOLAR)
		plan(game, "energy", SOLAR, 4200, 4000)
		game.orders = {}
		game.ai.DefendConstructor(BUILDER)
		assert.are.equal(RECLAIM, assert(game.orders[1]).cmdID)
		assert.is_nil(game.ai.storedJobs[BUILDER])
	end)
end)
