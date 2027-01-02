-- luarules/simpleai/places.lua: the posts for gun turrets around a base, at an alarm and at far extractors, and where a gun
-- may stand near its post

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local COMMANDER, CONSTRUCTOR = SimpleAISupport.COMMANDER, SimpleAISupport.CONSTRUCTOR
local SOLAR, MEX, FACTORY = SimpleAISupport.SOLAR, SimpleAISupport.MEX, SimpleAISupport.FACTORY
local HEAVY_TURRET, NANO_TURRET = SimpleAISupport.HEAVY_TURRET, SimpleAISupport.NANO_TURRET
local TEAM, ALLY, ENEMY = 0, 1, 2
local BUILDER, OTHER_BUILDER = 1, 2
local MOVE = 10
local WEST = 3 -- facing

-- GUN has a range of 300, so it keeps 320 to other guns and 180 to the edge of the map. LONG_GUN keeps 600 to both, and
-- MIDDLE_GUN 450 and 360. SOLAR stands alone here.
local GUN, LONG_GUN, MIDDLE_GUN = SimpleAISupport.TURRET, 50, 51
local DEFS = table.shallowCopy(SimpleAISupport.BUILDER_DEFS)
DEFS[SOLAR] = table.merge(DEFS[SOLAR], { metalCost = 1000 })
for unitDefID, range in pairs({ [LONG_GUN] = 1000, [MIDDLE_GUN] = 600 }) do
	local fields = { isBuilding = true, weapons = SimpleAISupport.WEAPONS.GUN, maxWeaponRange = range }
	DEFS[unitDefID] = SimpleAISupport.unitDef("gun", fields)
end

-- Around a main factory at 4000, 4000, whose enemy is in the south. Without other buildings a post is 450 away.
local DIAGONAL = 450 * math.sqrt(0.5)
local FRONT, BACK = { 4000, 4450 }, { 4000, 3550 }
local WEST_SIDE, EAST_SIDE = { 3550, 4000 }, { 4450, 4000 }

---@class SimpleAIPostGame : SimpleAISpecGame
---@field ai SimpleAIContext

---A constructor of TEAM, whose turn it is, its main factory at 4000, 4000 and other buildings: defID, x, z, team. Their
---unitIDs count from 12.
---@param buildings table[]
---@param setup table?
---@return SimpleAIPostGame game
local function newBase(buildings, setup)
	setup = setup or {}
	local dials = table.merge({ baseTurrets = 8, leastTurrets = 8 }, setup.dials or {})
	local game = SimpleAISupport.load(table.merge({
		teams = { [TEAM] = "SimpleAI", [ALLY] = "SimpleAI", [ENEMY] = "" },
		allyTeams = { [TEAM] = 0, [ALLY] = 0, [ENEMY] = 1 },
		unitDefs = DEFS,
		metalSpots = {},
		units = { [BUILDER] = { defID = CONSTRUCTOR, team = TEAM, x = 4000, z = 4000 } },
	}, table.merge(setup, { dials = dials }))) --[[@as SimpleAIPostGame]]
	game.gadget:Initialize()
	function game.ai.EnemySide()
		return 0, 0, 1
	end
	game.ai.slotTeamID = TEAM
	local all = { { FACTORY, setup.baseX or 4000, 4000 }, unpack(buildings) } ---@type any[]
	for i, building in ipairs(all) do
		local unit = { defID = building[1], x = building[2], z = building[3], team = building[4] or TEAM }
		unit.facing = WEST
		game.add(10 + i, unit)
	end
	return game
end

---@param alarm table?
---@param frontGun integer|false|nil false for a builder without one for the front
---@return any post
local function postOf(game, alarm, frontGun)
	function game.ai.GetAlarm()
		return alarm
	end
	return game.ai.GunPost(TEAM, BUILDER, frontGun == nil and GUN or frontGun or nil, GUN)
end

---@return any post kind, x, z, nil for none
local function post(game, alarm, frontGun)
	local found = postOf(game, alarm, frontGun)
	return found and { found.kind, math.floor(found.x + 0.5), math.floor(found.z + 0.5) }
end

---@return any place of a gun for the post, x, z, nil for none
---@return integer visits
local function place(game, at, gunDefID, home)
	for visit = 1, 40 do
		game.ai.queriesLeft = 100
		local _, isPlaced, x, z = game.ai.SimpleBuildOrder(BUILDER, gunDefID or GUN, home, nil, at)
		if isPlaced then
			return { x, z }, visit
		elseif not game.ai.searchRing[BUILDER] then
			return nil, visit
		end
	end
	error("the search does not end")
end

local function distance(x, z, otherX, otherZ)
	return math.sqrt((x - otherX) ^ 2 + (z - otherZ) ^ 2)
end

describe("SimpleAI's posts around its base", function()
	-- Builds a gun at each open post until there is none.
	local function fill(game)
		local posts = {}
		while #posts < 40 do
			local found = post(game)
			if not found then
				break
			end
			posts[#posts + 1] = found
			game.add(100 + #posts, { defID = GUN, team = TEAM, x = found[2], z = found[3] })
		end
		return posts
	end

	it("are none for a team without a base", function()
		local game = newBase({})
		game.remove(11)
		assert.is_nil(post(game))
	end)

	it("are one towards the enemy, at both sides and behind it, then between these", function()
		local near, far = math.floor(4000 - DIAGONAL + 0.5), math.floor(4000 + DIAGONAL + 0.5)
		assert.are.same({
			{ "front", unpack(FRONT) },
			{ "base", unpack(WEST_SIDE) },
			{ "base", unpack(EAST_SIDE) },
			{ "base", unpack(BACK) },
			{ "base", near, far },
			{ "base", far, far },
			{ "base", near, near },
			{ "base", far, near },
		}, fill(newBase({})))
	end)

	it("follow the direction of the enemy", function()
		local game = newBase({})
		function game.ai.EnemySide()
			return 1, 1, 0
		end
		local posts = fill(game)
		assert.are.same({ { "front", unpack(EAST_SIDE) }, { "base", unpack(FRONT) } }, { posts[1], posts[2] })
	end)

	it("are as many as the income allows, but not less than the level says", function()
		for least, cases in pairs({
			[0] = { [0] = 3, [15] = 4, [30] = 6, [45] = 8, [200] = 8 }, -- 40% of 8, and all of them at 45
			[4] = { [0] = 4, [15] = 4, [30] = 6 },
		}) do
			for income, most in pairs(cases) do
				local game = newBase({}, { dials = { leastTurrets = least } })
				game.ai.teams[TEAM].metalIncome = income
				assert.are.equal(most, #fill(game))
			end
		end
		assert.are.equal(0, #fill(newBase({}, { dials = { baseTurrets = 0 } })))
	end)

	it("are not more for what allies send", function()
		local game = newBase({}, { dials = { leastTurrets = 0 } })
		game.ai.teams[TEAM].metalIncome, game.ai.teams[TEAM].receivedIncome = 45, 30
		assert.are.equal(4, #fill(game)) -- as at 15
	end)

	it("get a second gun once all have one, for a team that may have more", function()
		for most, guns in pairs({ [12] = 12, [math.huge] = 40 }) do
			local posts = fill(newBase({}, { dials = { baseTurrets = most, leastTurrets = most } }))
			assert.are.equal(guns, #posts)
			assert.are.same({ posts[1], posts[2] }, { posts[9], posts[10] })
		end
	end)

	it("are filled by any gun of the team in that eighth of the circle, up to 1300 from the main factory", function()
		for _, case in ipairs({
			{ { GUN, 4000, 5290 }, "base" },
			{ { GUN, 4000, 5310 }, "front" },
			{ { GUN, 4400, 5000 }, "base" }, -- 21.8 degrees beside the way to the enemy
			{ { GUN, 4430, 5000 }, "front" }, -- 23.3
			{ { GUN, 4000, 5000, ALLY }, "front" },
		}) do
			assert.are.equal(case[2], post(newBase({ case[1] }))[1])
		end
	end)

	it("wait for no gun that another builder is on the way to", function()
		local game = newBase({})
		game.add(OTHER_BUILDER, { defID = CONSTRUCTOR, team = TEAM, x = 4000, z = 4200, commands = 1 })
		game.ai.SetPlan(OTHER_BUILDER, TEAM, "turret", 100, GUN, nil, 4000, 4600, 0)
		assert.are.same({ "base", unpack(WEST_SIDE) }, post(game))
	end)

	it("count several guns at one of them as one, so that the others get theirs", function()
		local guns = { { GUN, 4000, 4500 }, { GUN, 4000, 4850 }, { GUN, 4000, 5200 } }
		local game = newBase(guns, { dials = { baseTurrets = 3, leastTurrets = 3 } })
		assert.are.equal(2, #fill(game))
	end)

	it("lie 150 outside of the furthest building of the base there, between 450 and 1000 away", function()
		for _, case in ipairs({
			{ {}, 3550 },
			{ { { SOLAR, 3710, 4000 } }, 3550 },
			{ { { SOLAR, 3300, 4000 }, { SOLAR, 3600, 4000 } }, 3150 },
			{ { { SOLAR, 3050, 4000 } }, 3000 },
			{ { { MEX, 2900, 4000 } }, 3550 }, -- an outpost
			{ { { SOLAR, 3300, 4600 } }, 3550 }, -- in the next eighth
			{ { { SOLAR, 3300, 4000, ALLY } }, 3550 },
		}) do
			assert.are.same({ "base", case[2], 4000 }, post(newBase(case[1]), nil, false))
		end
		-- Guns are left out of that, too. With this one in the west the second round begins.
		local game = newBase({ { GUN, 3300, 4000 } }, { dials = { baseTurrets = 16, leastTurrets = 16 } })
		local west ---@type any
		for _, found in ipairs(fill(game)) do
			west = found[3] == 4000 and found[2] < 4000 and found or west
		end
		assert.are.same({ "base", unpack(WEST_SIDE) }, west)
	end)

	it("are left out by a builder that has no gun for the front, and get the cheapest one elsewhere", function()
		assert.are.same({ "base", unpack(WEST_SIDE) }, post(newBase({}), nil, false))
		assert.are.equal(LONG_GUN, postOf(newBase({}), nil, LONG_GUN).defID)
		assert.are.equal(GUN, postOf(newBase({ { GUN, 4000, 4500 } }), nil, LONG_GUN).defID)
		assert.is_nil(newBase({}).ai.GunPost(TEAM, BUILDER, nil, nil))
	end)

	it("have a first gun at the front or at an alarm, until one stands or is on its way in the base", function()
		local function first(game, alarm)
			function game.ai.GetAlarm()
				return alarm
			end
			local found = game.ai.FirstGunPost(TEAM, BUILDER, GUN)
			return found and { found.kind, found.x, found.z, found.defID }
		end
		assert.are.same({ "front", FRONT[1], FRONT[2], GUN }, first(newBase({})))
		assert.are.equal("alarm", first(newBase({ { SOLAR, 3500, 4000 } }), { x = 3400, z = 4000 })[1])
		for x, isFilled in pairs({ [5290] = true, [5310] = false }) do
			assert.are.equal(isFilled, first(newBase({ { GUN, x, 4000 } })) == nil)
			local game = newBase({})
			game.ai.SetPlan(OTHER_BUILDER, TEAM, "turret", 1, GUN, nil, x, 4000, 0)
			assert.are.equal(isFilled, first(game) == nil)
		end
		local setup = { dials = { baseTurrets = 0, leastTurrets = 0 } }
		local game = newBase({ { MEX, 5100, 4000 } }, setup)
		assert.are.equal("outpost", post(game)[1])
		assert.is_nil(first(game))
		game = newBase({})
		game.remove(11)
		assert.is_nil(first(game))
	end)

	it("are left out where it is not safe", function()
		local game = newBase({})
		game.ai.danger[0][1] = { x = 4000, z = 5200, ends = 100 }
		assert.are.same({ "base", unpack(WEST_SIDE) }, post(game))
		game.ai.slotFrame = 100
		assert.are.equal("front", post(game)[1])
	end)

	it("are left out on another island, without a search there", function()
		local game = newBase({}, {
			groundHeight = function(_, z)
				return z > 4200 and z < 4350 and -100 or 50
			end,
		})
		assert.are.same({ "base", unpack(WEST_SIDE) }, post(game))
	end)

	it("are closed for the other builders, too, for 900 frames after one that did not get there", function()
		local game = newBase({})
		game.ai.ClosePost(postOf(game))
		assert.are.same({ "base", unpack(WEST_SIDE) }, post(game))
		game.ai.slotFrame = 900
		assert.are.equal("front", post(game)[1])
	end)

	it("move away from the edge of the map by 60% of the range, unless that is within 300 of the factory", function()
		for baseX, expected in pairs({ [600] = { 180, 4000 }, [470] = { 920, 4000 } }) do -- west, else east
			local game = newBase({}, { baseX = baseX })
			assert.are.same({ "base", unpack(expected) }, post(game, nil, false))
		end
		local game = newBase({}, { mapSize = 8192, mapSizeZ = 4950 })
		assert.are.same({ "front", 4000, 4350 }, post(game, nil, LONG_GUN))
		assert.are.same({ "front", 4000, 4450 }, post(game, nil, GUN))
	end)

	-- Those between the west and its neighbours move from 318 to 120 beside the factory, 318 before or behind it.
	it("are dropped where the edge moves them into the next eighth of the circle", function()
		local game = newBase({}, { baseX = 300 })
		assert.are.same({
			{ "front", 300, 4450 },
			{ "base", 750, 4000 },
			{ "base", 300, 3550 },
			{ "base", 618, 4318 },
			{ "base", 618, 3682 },
		}, fill(game))
	end)

	it("without room are left out for 900 frames, also when the base grows", function()
		local game = newBase({}, {
			isBlockedAt = function(_, _, z)
				return z > 4050
			end,
		})
		local front = postOf(game)
		assert.are.equal("front", front.kind)
		assert.is_nil(place(game, front))
		assert.are.same({ "base", unpack(WEST_SIDE) }, post(game))
		game.add(90, { defID = SOLAR, team = TEAM, x = 4000, z = 4600 })
		game.ai.slotFrame = 899
		assert.are.same({ "base", unpack(WEST_SIDE) }, post(game))
		game.ai.slotFrame = 900
		assert.are.same({ "front", 4000, 4750 }, post(game))
	end)

	it("without room for a builder that has to stay near its home are there for the others", function()
		local game = newBase({})
		local home = { x = 4000, z = 2000 }
		assert.is_nil(place(game, postOf(game), GUN, home))
		assert.are.equal("front", post(game)[1])
	end)

	it("across the shore are left out after one walk there, as a ship never arrives", function()
		local game = newBase({}, {
			groundHeight = function(_, z)
				return z < 3800 and -100 or 50
			end,
		})
		game.units[BUILDER].z = 2000
		assert.is_nil(place(game, postOf(game)))
		assert.are.equal(MOVE, game.orders[#game.orders].cmdID)
		assert.are.same({ "base", unpack(WEST_SIDE) }, post(game))
	end)

	-- At this income a gun of 100 metal is too small for the front.
	it("are filled by a commander, whose only gun is the cheap one", function()
		local game = newBase({ { MEX, 3900, 4200 } }, {
			units = { [BUILDER] = { defID = COMMANDER, team = TEAM, x = 4000, z = 4100 } },
			income = 30,
			dials = { pause = 0, slip = 0 },
		})
		for _, unitDefID in ipairs({ HEAVY_TURRET, NANO_TURRET }) do
			game.blockedDefs[unitDefID] = true
		end
		local energy, team = game.resources[TEAM].energy, game.ai.teams[TEAM]
		energy.stock, energy.income, team.armyMetalBuilt, team.radars = 600, 900, 1e5, 9
		team.energyStorages = 1
		game.run(0, 29) -- a turn of both teams
		local guns = table.filterArray(game.orders, function(order)
			return order.unitID == BUILDER and order.cmdID == -GUN
		end) ---@type any[]
		assert.are.equal(1, #guns)
		assert.is_true(distance(guns[1].params[1], guns[1].params[3], unpack(WEST_SIDE)) < 130) -- beside the lane
	end)
end)

describe("SimpleAI's posts at an alarm", function()
	it("are beside the building near it that is nearest to the builder, before those around the base", function()
		local game = newBase({ { SOLAR, 4900, 4000 }, { SOLAR, 5200, 4000 } })
		game.units[BUILDER].x = 5300
		assert.are.same({ "alarm", 5200, 4000 }, post(game, { x = 5400, z = 4000 }))
		game.units[BUILDER].x = 4500
		assert.are.same({ "alarm", 4900, 4000 }, post(game, { x = 5400, z = 4000 }))
		assert.are.equal("front", post(game, { x = 5400, z = 4700 })[1]) -- no building there
	end)

	local function gunsAt(count, x, z)
		local guns = {}
		for i = 1, count do
			guns[i] = { GUN, x + 50 * i, z }
		end
		return guns
	end

	it("are for three guns, only near the base and only while it has few in all", function()
		local alarm, solar = { x = 5400, z = 4000 }, { SOLAR, 5200, 4000 }
		for guns, expected in pairs({ [2] = true, [3] = false }) do
			assert.are.equal(expected, post(newBase({ solar, unpack(gunsAt(guns, 5300, 4100)) }), alarm)[1] == "alarm")
		end
		for guns, expected in pairs({ [10] = true, [11] = false }) do -- 8 and 3 more
			assert.are.equal(expected, post(newBase({ solar, unpack(gunsAt(guns, 3000, 3500)) }), alarm)[1] == "alarm")
		end
		for x, expected in pairs({ [5500] = "alarm", [5510] = "front" }) do
			assert.are.equal(expected, post(newBase({ solar }), { x = x, z = 4000 })[1])
		end
	end)

	it("get the cheapest gun", function()
		assert.are.equal(GUN, postOf(newBase({ { SOLAR, 5200, 4000 } }), { x = 5400, z = 4000 }, LONG_GUN).defID)
	end)

	it("without room are left out, and the next building takes their place", function()
		local alarm = { x = 5400, z = 4000 }
		local game = newBase({ { SOLAR, 5200, 4000 }, { SOLAR, 5200, 4500 } }, {
			isBlockedAt = function(_, x)
				return x > 4500
			end,
		})
		game.units[BUILDER].x = 5300
		assert.are.same({ "alarm", 5200, 4000 }, post(game, alarm))
		assert.is_nil(place(game, postOf(game, alarm)))
		assert.are.same({ "alarm", 5200, 4500 }, post(game, alarm))
		assert.is_nil(place(game, postOf(game, alarm)))
		assert.are.equal("front", post(game, alarm)[1])
	end)
end)

describe("SimpleAI's posts at an outer extractor", function()
	-- No post around the base is open.
	local function newOutpost(buildings, setup)
		local game = newBase(buildings, table.merge({ dials = { baseTurrets = 0 } }, setup or {}))
		game.units[BUILDER].x = 5600
		return game
	end

	it("are beside the one nearest to the builder that has no gun within 500", function()
		local far, near = { MEX, 6400, 4000 }, { MEX, 5200, 4000 }
		assert.are.same({ "outpost", 5200, 4000 }, post(newOutpost({ far, near })))
		assert.are.same({ "outpost", 6400, 4000 }, post(newOutpost({ far, near, { GUN, 5200, 4490 } })))
		assert.are.same({ "outpost", 5200, 4000 }, post(newOutpost({ far, near, { GUN, 5200, 4510 } })))
		assert.is_nil(post(newOutpost({ far, near, { GUN, 5200, 4100 }, { GUN, 6400, 4100 } })))
	end)

	it("are only for one more than 1000 from the main factory and within 1500 of the builder", function()
		assert.is_nil(post(newOutpost({ { MEX, 4990, 4000 } })))
		assert.is_nil(post(newOutpost({ { MEX, 7110, 4000 } })))
		assert.is_not_nil(post(newOutpost({ { MEX, 7090, 4000 } })))
		assert.is_nil(post(newOutpost({ { SOLAR, 5200, 4000 } })))
	end)

	it("are not for a commander, and not where it is not safe", function()
		local commander = { [BUILDER] = { defID = COMMANDER, team = TEAM, x = 4000, z = 4000 } }
		assert.is_nil(post(newOutpost({ { MEX, 5200, 4000 } }, { units = commander })))
		local game = newOutpost({ { MEX, 5200, 4000 }, { MEX, 6400, 4000 } })
		game.ai.danger[0][1] = { x = 5200, z = 4100, ends = 100 }
		assert.are.same({ "outpost", 6400, 4000 }, post(game))
	end)

	it("without room within 500 of the extractor are left out", function()
		local game = newOutpost({ { MEX, 5200, 4000 }, { MEX, 6400, 4000 } }, {
			isBlockedAt = function(_, x, z)
				return distance(x, z, 5200, 4000) < 510
			end,
		})
		assert.are.same({ "outpost", 5200, 4000 }, post(game))
		assert.is_nil(place(game, postOf(game)))
		assert.are.same({ "outpost", 6400, 4000 }, post(game))
	end)
end)

describe("A gun turret of SimpleAI", function()
	local AT = { x = 6000, z = 4000 }

	it("stands at its post, or at the free place nearest to that", function()
		assert.are.same({ 6000, 4000 }, place(newBase({}), AT))
		local found = place(newBase({ { SOLAR, 6000, 4000 } }), AT)
		assert.is_true(distance(found[1], found[2], 6000, 4000) <= 128)
	end)

	it("keeps 75% of its range to the other guns of its team, but 320 at least and 600 at most", function()
		for gunDefID, gap in pairs({ [GUN] = 320, [MIDDLE_GUN] = 450, [LONG_GUN] = 600 }) do
			for _, isPlanned in ipairs({ false, true }) do
				local game = newBase(isPlanned and {} or { { GUN, 6000, 4000 } })
				if isPlanned then
					game.add(OTHER_BUILDER, { defID = CONSTRUCTOR, team = TEAM, x = 6000, z = 4000, commands = 1 })
					game.ai.SetPlan(OTHER_BUILDER, TEAM, "turret", 100, GUN, nil, 6000, 4000, 0)
				end
				local found = place(game, { x = 6100, z = 4000 }, gunDefID)
				local apart = distance(found[1], found[2], 6000, 4000)
				assert.is_true(apart > gap and apart < gap + 130, apart)
			end
		end
	end)

	it("measures both by its gun, not by a longer weapon against aircraft", function()
		local TWO_WEAPONS, weapon = 52, SimpleAISupport.weapon
		local weapons = { weapon({ range = 1000, damage = 500 }, { vtol = true }), weapon({ range = 300 }) }
		local fields = { isBuilding = true, weapons = weapons, maxWeaponRange = 1000 }
		local setup = { unitDefs = { [TWO_WEAPONS] = SimpleAISupport.unitDef("gun", fields) } }
		local found = place(newBase({ { GUN, 6000, 4000 } }, setup), { x = 6100, z = 4000 }, TWO_WEAPONS)
		assert.is_true(distance(found[1], found[2], 6000, 4000) < 320 + 130)
		found = place(newBase({}, setup), { x = 50, z = 4000 }, TWO_WEAPONS)
		assert.is_true(found[1] >= 180 and found[1] < 180 + 130)
		-- The post itself, 450 from a base near the edge of the map.
		setup.baseX = 700
		assert.are.equal(250, assert(newBase({}, setup).ai.GunPost(TEAM, BUILDER, nil, TWO_WEAPONS)).x)
	end)

	it("may stand nearer to a gun of an ally", function()
		local found = place(newBase({ { GUN, 6000, 4000, ALLY } }), AT)
		assert.is_true(distance(found[1], found[2], 6000, 4000) < 200)
	end)

	it("keeps 60% of its range to the edge of the map, wherever its post is", function()
		for gunDefID, margin in pairs({ [GUN] = 180, [MIDDLE_GUN] = 360 }) do
			for _, corner in ipairs({ { x = 50, z = 4000 }, { x = 8150, z = 8100 }, { x = 4000, z = 20 } }) do
				local found = place(newBase({}), corner, gunDefID)
				for _, position in ipairs(found) do
					assert.is_true(position >= margin and position <= 8192 - margin, position)
				end
			end
		end
	end)

	it("fills the post around the base that it is for, or finds no place", function()
		-- The way to the enemy is free from 23 degrees beside it on.
		for free, isPlaced in pairs({ [0.35] = true, [0.45] = false }) do
			local game = newBase({}, {
				isBlockedAt = function(_, x, z)
					return math.abs(x - 4000) < free * (z - 4000)
				end,
			})
			local front = postOf(game)
			local found = place(game, front)
			assert.are.equal(isPlaced, found ~= nil)
			if found then
				assert.is_true(math.abs(found[1] - 4000) < 0.42 * (found[2] - 4000))
			end
		end
	end)

	-- With so many buildings around both that a visit does not test all places.
	it("is looked for at the same post until that search is over, and anew at another post", function()
		local crowd = {}
		for column = -3, 3 do
			for row = -3, 3 do
				crowd[#crowd + 1] = { SOLAR, 5200 + 160 * column, 2000 + 160 * row }
				crowd[#crowd + 1] = { SOLAR, 5200 + 160 * column, 6000 + 160 * row }
			end
		end
		local game = newBase(crowd, {
			isBlockedAt = function()
				return true
			end,
		})
		local first, second = { x = 5200, z = 2000 }, { x = 5200, z = 6000 }
		game.ai.queriesLeft = 100
		game.ai.SimpleBuildOrder(BUILDER, GUN, nil, nil, first)
		assert.are.equal(first, game.ai.searchRing[BUILDER].at)
		game.ai.SimpleBuildOrder(BUILDER, GUN, nil, nil, { x = 5200, z = 2000 })
		assert.are.equal(first, game.ai.searchRing[BUILDER].at) -- the same post goes on
		assert.are.equal(2, game.ai.searchRing[BUILDER].visits)
		game.ai.SimpleBuildOrder(BUILDER, GUN, nil, nil, second)
		assert.are.equal(second, game.ai.searchRing[BUILDER].at)
		assert.are.equal(1, game.ai.searchRing[BUILDER].visits)
	end)
end)
