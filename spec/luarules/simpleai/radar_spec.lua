-- luarules/simpleai/places.lua: where the builders of a team want a radar. needs_spec.lua tells how many it may have.

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local COMMANDER, CONSTRUCTOR = SimpleAISupport.COMMANDER, SimpleAISupport.CONSTRUCTOR
local FACTORY, MEX, RADAR = SimpleAISupport.FACTORY, SimpleAISupport.MEX, SimpleAISupport.RADAR
local SOLAR, GUN = SimpleAISupport.SOLAR, SimpleAISupport.TURRET
local TEAM, ALLY, ENEMY = 0, 1, 2
local BUILDER, OTHER_BUILDER = 1, 2
local Z = 4000

---@class SimpleAIRadarGame : SimpleAISpecGame
---@field ai SimpleAIContext

---A constructor of TEAM, whose turn it is, at x of 4000, and buildings: defID, x, team, z. Their unitIDs count from 11.
---The team counts as one with four extractors and a radar somewhere else.
---@param buildings table[]
---@param setup table?
---@return SimpleAIRadarGame game
local function newGame(buildings, setup)
	setup = setup or {}
	local game = SimpleAISupport.load(table.merge({
		teams = { [TEAM] = "SimpleAI", [ALLY] = "", [ENEMY] = "" },
		allyTeams = { [TEAM] = 0, [ALLY] = 0, [ENEMY] = 1 },
		unitDefs = SimpleAISupport.BUILDER_DEFS,
		metalSpots = {},
		units = { [BUILDER] = { defID = CONSTRUCTOR, team = TEAM, x = 4000, z = Z } },
	}, setup)) --[[@as SimpleAIRadarGame]]
	game.gadget:Initialize()
	game.ai.slotTeamID = TEAM
	for i, building in ipairs(buildings) do
		local unit = { defID = building[1], x = building[2], z = building[4] or Z, team = building[3] or TEAM }
		game.add(10 + i, unit)
	end
	local team = game.ai.teams[TEAM]
	team.extractors, team.radars = 4, team.radars + 1
	return game
end

---@return any place x, z, nil for none
local function radarPost(game, isIdle)
	local x, z = game.ai.RadarPost(TEAM, BUILDER, isIdle)
	return x and { math.floor(x + 0.5), math.floor(z + 0.5) }
end

local function wantsRadar(...)
	return radarPost(...) ~= nil
end

describe("SimpleAI's cover by radars", function()
	it("is for what has no radar within 1250", function()
		for distance, isWanted in pairs({ [1249] = false, [1251] = true }) do
			assert.are.equal(isWanted, wantsRadar(newGame({ { MEX, 4000 }, { RADAR, 4000 + distance } })))
		end
	end)

	it("comes from radars of the whole side, also from those under construction and planned ones", function()
		assert.is_false(wantsRadar(newGame({ { MEX, 4000 }, { RADAR, 5000, ALLY } })))
		assert.is_true(wantsRadar(newGame({ { MEX, 4000 }, { RADAR, 5000, ENEMY } })))
		for team, isWanted in pairs({ [TEAM] = false, [ALLY] = false, [ENEMY] = true }) do
			local game = newGame({ { MEX, 4000 } }, { teams = { "SimpleAI", "SimpleAI", [0] = "SimpleAI" } })
			game.add(OTHER_BUILDER, { defID = CONSTRUCTOR, team = team, x = 5000, z = Z, commands = 1 })
			game.ai.SetPlan(OTHER_BUILDER, team, "radar", 1, RADAR, nil, 5000, Z, 0)
			assert.are.equal(isWanted, wantsRadar(game))
			game.ai.DropPlan(OTHER_BUILDER)
			game.ai.slotFrame = 900 -- the next look
			assert.is_true(wantsRadar(game))
		end
	end)

	it("ends with the radar", function()
		local game = newGame({ { MEX, 4000 }, { RADAR, 5000 } })
		game.remove(12, ENEMY)
		assert.is_true(wantsRadar(game))
	end)

	it("is for factories, extractors and gun turrets outside of the base, and only for those of the team", function()
		for _, case in ipairs({
			{ { FACTORY, 4000 }, true },
			{ { MEX, 4000 }, true },
			{ { GUN, 4000 }, true },
			{ { SOLAR, 4000 }, false },
			{ { MEX, 4000, ALLY }, false },
		}) do
			assert.are.equal(case[2], wantsRadar(newGame({ case[1] })))
		end
		for x, isWanted in pairs({ [3010] = true, [2990] = false }) do -- the factory has cover
			local game = newGame({ { FACTORY, 2000 }, { RADAR, 1200 }, { GUN, x } })
			assert.are.equal(isWanted, wantsRadar(game))
		end
	end)

	it("is looked up every 450 frames, and what got a radar in between is left out", function()
		local game = newGame({ { MEX, 4000 }, { RADAR, 4000 } })
		assert.is_false(wantsRadar(game))
		game.add(20, { defID = MEX, team = TEAM, x = 5900, z = Z })
		game.ai.slotFrame = 449
		assert.is_false(wantsRadar(game))
		game.ai.slotFrame = 450
		assert.is_true(wantsRadar(game))
		game.add(21, { defID = RADAR, team = TEAM, x = 5900, z = Z })
		assert.is_false(wantsRadar(game))
		game.remove(21, ENEMY)
		assert.is_true(wantsRadar(game))
		game.remove(20, ENEMY)
		assert.is_false(wantsRadar(game))
	end)

	-- As newGame, with the forward point of TEAM at x.
	local function withPoint(x, buildings, setup)
		local game = newGame(buildings or {}, setup)
		local point = { teamID = TEAM, x = x, z = Z, isStaffed = false, halfX = 0, halfZ = 0, neededAt = 0 }
		game.ai.forwardPoints[TEAM] = point
		return game
	end

	it("is for the forward point of the team too, up to 3000 from the builder", function()
		for x, isWanted in pairs({ [6990] = true, [7010] = false }) do
			assert.are.equal(isWanted, wantsRadar(withPoint(x)))
		end
		local found = radarPost(withPoint(6500))
		assert.is_true(math.abs(found[1] - 6500) <= 400 and math.abs(found[2] - Z) <= 400)
		for distance, isWanted in pairs({ [1249] = false, [1251] = true }) do
			local covered = withPoint(6500, { { RADAR, 6500 + distance } })
			assert.are.equal(isWanted, wantsRadar(covered))
			assert.are.equal(isWanted and 1 or 0, covered.ai.UncoveredCount(TEAM))
		end
		local game = newGame({})
		game.ai.forwardPoints[ALLY] = withPoint(5000).ai.forwardPoints[TEAM] -- one of the same side
		assert.is_false(wantsRadar(game))
	end)

	it("is for the forward point after buildings that are nearer to the builder", function()
		assert.is_true(radarPost(withPoint(6500, { { MEX, 2500 } }))[1] < 4000)
		assert.is_true(radarPost(withPoint(5000, { { MEX, 2500 } }))[1] > 4000)
		assert.is_true(radarPost(withPoint(6500, { { MEX, 1500 } }))[1] > 4000) -- too far away for its own reach
	end)

	it("is for no forward point that is not safe, that is closed or that has moved to where a radar is", function()
		local game = withPoint(6500)
		game.ai.danger[0][1] = { x = 6500, z = Z, ends = 1000 }
		assert.is_false(wantsRadar(game))
		assert.are.equal(0, game.ai.UncoveredCount(TEAM))

		game = withPoint(6500)
		assert.is_true(wantsRadar(game))
		assert.are.equal(1, game.ai.UncoveredCount(TEAM))
		game.ai.forwardPoints[TEAM] = nil
		assert.is_false(wantsRadar(game))
		game.ai.slotFrame = 450
		assert.is_false(wantsRadar(game))
		assert.are.equal(0, game.ai.UncoveredCount(TEAM))

		game = withPoint(6500, { { RADAR, 5000 } })
		assert.is_true(wantsRadar(game))
		local point = game.ai.forwardPoints[TEAM] --[[@as SimpleAIForwardPoint]]
		point.x = 6000
		assert.is_false(wantsRadar(game))
	end)

	it("is not for a forward point that is far from the home of a commander", function()
		for x, isWanted in pairs({ [5490] = true, [5510] = false }) do
			local units = { [BUILDER] = { defID = COMMANDER, team = TEAM, x = 4000, z = Z } }
			assert.are.equal(isWanted, wantsRadar(withPoint(x, {}, { units = units })))
		end
	end)

	it("is missing for as many as the last look found", function()
		local game = newGame({ { MEX, 4000 }, { MEX, 5000 }, { MEX, 8000 }, { RADAR, 7900 } })
		assert.are.equal(0, game.ai.UncoveredCount(TEAM))
		assert.is_true(wantsRadar(game))
		assert.are.same({ 2, 0 }, { game.ai.UncoveredCount(TEAM), game.ai.UncoveredCount(ALLY) })
	end)
end)

describe("SimpleAI's next radar", function()
	it("is for the building nearest to the builder, up to 2000 away", function()
		assert.is_true(radarPost(newGame({ { MEX, 2500 }, { MEX, 5000 } }))[1] > 4000)
		assert.is_true(radarPost(newGame({ { MEX, 3100 }, { MEX, 5000 } }))[1] < 4000)
		for x, isWanted in pairs({ [5990] = true, [6010] = false }) do
			assert.are.equal(isWanted, wantsRadar(newGame({ { MEX, x } })))
		end
	end)

	it("waits for the first factory and for four extractors, or for a builder with nothing else to do", function()
		for _, case in ipairs({
			{ radars = 0, extractors = 3, isWanted = false },
			{ radars = 0, extractors = 4, isWanted = true },
			{ radars = 0, extractors = 3, planned = "extractor", isWanted = true },
			{ radars = 0, extractors = 3, isIdle = true, isWanted = true },
			{ radars = 1, extractors = 0, isWanted = true },
			{ radars = 0, extractors = 4, isIdle = true, planned = "factory", isWanted = false },
			{ radars = 0, extractors = 4, factories = 1, planned = "factory", isWanted = true },
		}) do
			local game = newGame({ { MEX, 4000 } })
			local team = game.ai.teams[TEAM]
			team.radars, team.extractors, team.factories = case.radars, case.extractors, case.factories or 0
			if case.planned then
				team.planned[case.planned] = 1
			end
			assert.are.equal(case.isWanted, wantsRadar(game, case.isIdle))
		end
	end)

	it("is not where it is not safe", function()
		local game = newGame({ { MEX, 5000 }, { MEX, 2800 } })
		game.ai.danger[0][1] = { x = 5700, z = Z, ends = 100 }
		assert.is_true(radarPost(game)[1] < 4000)
		game.ai.slotFrame = 100
		assert.is_true(radarPost(game)[1] > 4000)

		game = newGame({ { MEX, 4000 } }) -- near which only the ground in the east is in danger
		game.ai.danger[0][1] = { x = 4850, z = Z, ends = 100 }
		assert.is_true(radarPost(game)[1] < 4050)
	end)

	it("is not for a building on another island", function()
		local game = newGame({ { MEX, 4800 }, { MEX, 3000 } }, {
			groundHeight = function(x)
				return x > 4200 and x < 4500 and -100 or 50
			end,
		})
		assert.is_true(radarPost(game)[1] < 4000)
	end)

	it("is near the home of a commander", function()
		for x, isWanted in pairs({ [5490] = true, [5510] = false }) do
			local units = { [BUILDER] = { defID = COMMANDER, team = TEAM, x = 4000, z = Z } }
			assert.are.equal(isWanted, wantsRadar(newGame({ { MEX, x } }, { units = units })))
		end
	end)

	describe("goes to the highest ground around the building", function()
		-- Hills by their place, with the height of their top.
		local function hills(tops)
			return function(x, z)
				for _, top in ipairs(tops) do
					if math.abs(x - top[1]) < 60 and math.abs(z - top[2]) < 60 then
						return top[3]
					end
				end
				return 50
			end
		end

		it("200 or 400 away in one of eight directions", function()
			local tops = { { 4400, 4000, 100 }, { 4000, 3800, 120 }, { 4141, 4141, 110 }, { 3400, 4000, 200 } }
			assert.are.same({ 4000, 3800 }, radarPost(newGame({ { MEX, 4000 } }, { groundHeight = hills(tops) })))
			tops[1][3] = 130
			assert.are.same({ 4400, 4000 }, radarPost(newGame({ { MEX, 4000 } }, { groundHeight = hills(tops) })))
		end)

		it("to which the builder can walk from the building, or fly", function()
			local tops = { { 4400, 4000, 130 }, { 4000, 3800, 120 } }
			local defs = table.shallowCopy(SimpleAISupport.BUILDER_DEFS)
			defs[COMMANDER] = table.merge(defs[COMMANDER], { canFly = true, customParams = { iscommander = false } })
			for builderDefID, expected in pairs({ [CONSTRUCTOR] = { 4000, 3800 }, [COMMANDER] = { 4400, 4000 } }) do
				local game = newGame({ { MEX, 4000 } }, {
					unitDefs = defs,
					units = { [BUILDER] = { defID = builderDefID, team = TEAM, x = 4000, z = Z } },
					groundHeight = hills(tops),
					isImpassableAt = function(_, x) -- a cliff before the hill
						return x > 4320 and x < 4370
					end,
				})
				assert.are.same(expected, radarPost(game))
			end
		end)

		it("and that is on the map, else beside the building", function()
			local game = newGame({ { MEX, 100, nil, 100 } }, { groundHeight = hills({ { 300, 100, 100 } }) })
			game.units[BUILDER].x, game.units[BUILDER].z = 500, 500
			assert.are.same({ 300, 100 }, radarPost(game))

			game = newGame({ { MEX, 4000 } }, {
				isImpassableAt = function()
					return true
				end,
			})
			assert.are.same({ 4000, 4000 }, radarPost(game))
			game.ai.ClosePost({ x = 4000, z = 4000 })
			assert.is_nil(radarPost(game))
		end)

		it("and stands there although the building is near, or where there is room for it next", function()
			local isBlocked = false
			local game = newGame({ { MEX, 4000 } }, {
				groundHeight = hills({ { 4000, 3800, 120 }, { 4400, 4000, 110 } }),
				isBlockedAt = function(_, x, z)
					return isBlocked and math.abs(x - 4000) < 700 and math.abs(z - 3800) < 700
				end,
			})
			local function order(at)
				for _ = 1, 40 do
					game.ai.queriesLeft = 100
					local place = { x = at[1], z = at[2] }
					local _, isPlaced, x, z = game.ai.SimpleBuildOrder(BUILDER, RADAR, nil, nil, place)
					if isPlaced or not game.ai.searchRing[BUILDER] then
						return isPlaced and { x, z } or nil
					end
				end
			end
			assert.are.same({ 4000, 3808 }, order(radarPost(game))) -- on the build grid
			isBlocked = true
			assert.is_nil(order(radarPost(game)))
			assert.are.same({ 4400, 4000 }, radarPost(game))
			game.ai.slotFrame = 900
			assert.are.same({ 4000, 3800 }, radarPost(game))
		end)
	end)
end)
