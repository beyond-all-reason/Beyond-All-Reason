-- How SimpleAI gets to tech level 2 at sea: luarules/simpleai/cooperation.lua chooses the factory by the metal spots around the
-- base, and each team builds its own

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local HOVER_FACTORY, HOVER_CONSTRUCTOR = SimpleAISupport.HOVER_FACTORY, SimpleAISupport.HOVER_CONSTRUCTOR
local SHIPYARD, SHIP_CONSTRUCTOR = SimpleAISupport.SHIPYARD, SimpleAISupport.SHIP_CONSTRUCTOR
local LAB, WATER_LAB = SimpleAISupport.ADVANCED_FACTORY, SimpleAISupport.ADVANCED_SHIPYARD
local FACTORY, CONSTRUCTOR, NANO_TURRET =
	SimpleAISupport.FACTORY, SimpleAISupport.CONSTRUCTOR, SimpleAISupport.NANO_TURRET
local WATER_BUILDER, LAND_BUILDER = SimpleAISupport.ADVANCED_SHIP_CONSTRUCTOR, SimpleAISupport.ADVANCED_CONSTRUCTOR
local MOVE = 10
local X, Z = 2000, 4000 -- the middle of the island
local ON_LAND = { { x = X, y = 50, z = Z + 300 }, { x = X, y = 50, z = Z - 300 } }

---@class SimpleAISeaCase
---@field factory integer? a hover factory by default
---@field constructor integer?
---@field constructors integer? 4 by default
---@field nanoTurrets integer? 1 by default
---@field luaAI string?
---@field spots { x: number, y: number, z: number }[]? of metal
---@field more table? for the setup
---@field stands (fun(unitDefID: integer, x: number, z: number): boolean)? instead of ai.CanStandNear
---@field hasWay boolean? to the enemy on land, which the island does not have

describe("SimpleAI at sea", function()
	local game ---@type SimpleAISpecGame
	local ai ---@type any the SimpleAIContext
	local asked ---@type table<integer, integer> by unitDefID, how often CanStandNear was asked

	-- A team on the island with its factory there, which gets 30 metal per second. All builders are busy.
	---@param case SimpleAISeaCase?
	local function load(case)
		case, asked = case or {}, {}
		local units = { [1] = { defID = case.factory or HOVER_FACTORY, team = 0, x = X, z = Z } }
		for i = 1, case.nanoTurrets or 1 do
			units[1 + i] = { defID = NANO_TURRET, team = 0, x = X + 100 * i, z = Z + 100, commands = 1 }
		end
		for i = 1, case.constructors or 4 do
			local defID = case.constructor or HOVER_CONSTRUCTOR
			units[10 + i] = { defID = defID, team = 0, x = X - 200, z = Z + 30 * i, commands = 1 }
		end
		local setup = table.merge({
			teams = { [0] = case.luaAI or "SimpleAIHard", [1] = "" },
			dials = { scout = math.huge, firstWave = 1e9, fund = 0 },
			units = units,
			buildingsBlock = true,
			afterFile = {
				["failures.lua"] = function(context)
					function context.CanStandNear(unitDefID, x, z)
						asked[unitDefID] = (asked[unitDefID] or 0) + 1
						return not case.stands or case.stands(unitDefID, x, z)
					end
				end,
			},
		}, case.more or {})
		setup = SimpleAISupport.seaSetup(setup)
		setup.metalSpots = case.spots or setup.metalSpots
		game = SimpleAISupport.load(setup)
		ai = assert(game.ai)
		if case.hasWay then
			function ai.EnemyStarts()
				return { { x = X + 100, z = Z } }
			end
		end
		game.gadget:Initialize()
		game.resources[0].metal.income, game.resources[0].energy.income = 30, 900
	end

	local function run(frames)
		game.run(game.frame, game.frame + frames - 1)
		game.frame = game.frame + 1
	end

	---What the team would build, and whether it saves for that by a plan of its own.
	local function choice()
		run(315)
		local labDefID, kind = ai.AdvancedFactoryFor(0)
		return { labDefID, kind, ai.soloPlans[0] ~= nil }
	end

	-- 3 of the spots suit a constructor on land and 4 one at sea.
	it("chooses the factory whose constructor can use the most metal spots, whatever it has now", function()
		load({ hasWay = true })
		assert.are.same({ WATER_LAB, "water", true }, choice())
		load({ hasWay = true, factory = SHIPYARD, constructor = SHIP_CONSTRUCTOR })
		assert.are.same({ WATER_LAB, "water", true }, choice())
		load({ hasWay = true, spots = ON_LAND })
		assert.are.same({ LAB, "land", false }, choice())
		load({ hasWay = true, factory = FACTORY, constructor = CONSTRUCTOR })
		assert.are.same({ LAB, "land", false }, choice())
	end)

	it("chooses the shipyard where its army has no way on land, if one spot is for ships, and saves alone", function()
		local mostOnLand = { { x = 3200, y = -60, z = Z }, ON_LAND[1], ON_LAND[2] }
		load({ hasWay = true, spots = mostOnLand })
		assert.are.same({ LAB, "land", false }, choice())
		load({ spots = mostOnLand })
		assert.are.same({ WATER_LAB, "water", true }, choice())
		load({ spots = ON_LAND })
		assert.are.same({ LAB, "land", true }, choice())
	end)

	it("counts only the spots to which that constructor can get, and that are not too far from the base", function()
		load({
			hasWay = true,
			stands = function(unitDefID)
				return unitDefID ~= WATER_BUILDER
			end,
		})
		assert.are.same({ LAB, "land", false }, choice())
		local spots = { { x = X, y = 50, z = Z + 300 } }
		for i = 1, 5 do
			spots[i + 1] = { x = X + 4001, y = -60, z = Z + i }
		end
		load({ hasWay = true, spots = spots })
		assert.are.same({ LAB, "land", false }, choice())
	end)

	it("asks for each spot once, and not at all when there is nothing to choose", function()
		load()
		run(3000)
		assert.are.same({ [WATER_BUILDER] = 4, [LAND_BUILDER] = 3 }, asked)
		load({ factory = FACTORY, constructor = CONSTRUCTOR })
		run(3000)
		assert.are.same({}, asked)
	end)

	it("asks again after five minutes, and when its base is somewhere else, for a tenth of a query each", function()
		load()
		run(9300)
		assert.are.same({ [WATER_BUILDER] = 8, [LAND_BUILDER] = 6 }, asked)
		local before = ai.queriesLeft
		ai.AdvancedFactoryFor(0)
		assert.are.equal(before, ai.queriesLeft)
		ai.BaseOf(0).x = X + 50
		ai.AdvancedFactoryFor(0)
		assert.are.same({ [WATER_BUILDER] = 12, [LAND_BUILDER] = 9 }, asked)
		assert.is_near(before - 2 * 7 / 10, ai.queriesLeft, 0.001)
	end)

	it("prefers land to water where both have as many metal spots, though that factory costs more", function()
		load({ hasWay = true, spots = {} })
		ai.metalCost[LAB] = ai.metalCost[WATER_LAB] + 1
		assert.are.same({ LAB, "land", false }, choice())
	end)

	it("saves alone for it on every level, as soon as it has four constructors and a construction turret", function()
		for name, case in pairs({
			["easy"] = { luaAI = "SimpleAIEasy", isPlanned = true },
			["hard"] = { isPlanned = true },
			["defender"] = { luaAI = "SimpleDefenderAI", isPlanned = true },
			["with three constructors"] = { constructors = 3 },
			["without a construction turret"] = { nanoTurrets = 0 },
		}) do
			load(case)
			assert.are.equal(case.isPlanned or false, choice()[3], name)
			assert.are.equal(case.isPlanned or false, (ai.SavesForAdvanced(0)), name)
		end
	end)

	it("leaves the plans of its allies alone when it gives up or ends its own", function()
		load({ more = { teams = { [0] = "SimpleAIHard", [1] = "", [2] = "SimpleAIHard" }, allyTeams = { [2] = 0 } } })
		for teamID = 0, 2, 2 do
			ai.soloPlans[teamID] = {
				makers = { teamID },
				makerOf = { [teamID] = teamID },
				kindOf = { [teamID] = "water" },
				hadFactory = {},
				saves = { [teamID] = true },
				unfinished = {},
				given = {},
				since = 0,
			}
		end
		ai.slotFrame, ai.teams[0].noAdvancedUntil = 30, 100
		ai.Cooperate(0)
		assert.are.same({ false, true }, { ai.soloPlans[0] ~= nil, ai.soloPlans[2] ~= nil })
		ai.LeaveCooperation(2)
		assert.is_nil(ai.soloPlans[2])
	end)

	it("takes the other factory when it found no place for the first one", function()
		load()
		assert.are.same({ WATER_LAB, "water", true }, choice())
		ai.teams[0].noAdvancedUntil = game.frame + 3600
		run(30)
		assert.is_nil(ai.soloPlans[0])
		assert.are.same({ LAB, "land" }, { ai.AdvancedFactoryFor(0) })
	end)

	it("takes none for aircraft, also when it found no place for the other one", function()
		load()
		ai.factoryKind[WATER_LAB] = "air"
		assert.are.same({ LAB, "land", true }, choice())
		ai.teams[0].noAdvancedUntil = game.frame + 3600
		run(30)
		assert.is_nil(ai.soloPlans[0])
		assert.are.same({ LAB, "land" }, { ai.AdvancedFactoryFor(0) })
	end)

	-- Where an idle builder begins the T2 shipyard, nil when it does not in so many turns. One that has to cross the shore
	-- first is there at once.
	---@return number[]? params of the order
	local function shipyardPlace()
		local builder = game.units[11] ---@type any
		for _ = 1, 60 do
			builder.commands = 0
			local before = #game.orders
			run(15)
			for i = before + 1, #game.orders do
				local order = game.orders[i]
				if order.unitID == 11 and order.cmdID == MOVE then
					builder.x, builder.z = order.params[1], order.params[3]
				elseif order.unitID == 11 and order.cmdID == -WATER_LAB then
					return order.params
				end
			end
		end
	end

	-- Places are beside what the team has, so beside its extractor there.
	it("builds the shipyard with an idle hovercraft, in deep water", function()
		load()
		game.add(20, { defID = SimpleAISupport.MEX, team = 0, x = 3200, z = Z })
		run(315)
		game.resources[0].metal.stock, game.resources[0].metal.storage = 3000, 4000
		run(75)
		local place = assert(shipyardPlace())
		assert.is_true(game.env.Spring.GetGroundHeight(place[1], place[3]) <= -30)
		assert.are.equal("factory", assert(ai.plans[11]).need)
	end)

	-- Its metal overflows.
	it("needs two types of factories with constructors, of any kind, while it has no plan", function()
		for _, case in ipairs({ { HOVER_FACTORY, true, false }, { SHIPYARD, true, true }, { SHIPYARD, false, false } }) do
			local second, hasConstructor, isEnough = unpack(case)
			load({ nanoTurrets = 8 })
			game.add(20, { defID = second, team = 0, x = X + 1200, z = Z, queue = 5 })
			ai.constructorOf[second] = hasConstructor and ai.constructorOf[second] or nil
			game.resources[0].metal.stock, game.resources[0].energy.stock = 900, 800
			function ai.Cooperate() end
			run(600)
			assert.are.equal(isEnough, shipyardPlace() ~= nil)
		end
	end)
end)
