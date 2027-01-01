-- What an army of luarules/simpleai/ takes the enemy for: the units that it remembers, the reach of turrets, the margins of
-- its level, the ways around turrets, and how much stays at home. No file is replaced but for the last part.

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local TANK, TURRET, AA_TURRET, PLANE =
	SimpleAISupport.TANK, SimpleAISupport.TURRET, SimpleAISupport.AA_TURRET, SimpleAISupport.PLANE
local TURN = 15
local MEMORY = 7200

-- Cell 86 of 16 x 16, from 2560 to 3072 both ways, and one far away from it.
local CENTRE, OTHER_CENTRE = 2816, 5888

local LONG_TURRET = 20
local UNIT_DEFS = table.shallowCopy(SimpleAISupport.UNIT_DEFS)
UNIT_DEFS[LONG_TURRET] = SimpleAISupport.unitDef("long turret", {
	isBuilding = true,
	metalCost = 80,
	maxWeaponRange = 700,
	weapons = SimpleAISupport.WEAPONS.GUN,
})

local OFF = { memory = 0, marginMobile = 1, marginFixed = 1, scout = math.huge, guard = 0, finish = math.huge }

describe("SimpleAI's army", function()
	local game ---@type any the SimpleAISpecGame
	local ai ---@type any the SimpleAIContext
	local view ---@type any the SimpleAIView

	---@param setup table?
	local function load(dials, units, setup)
		local world = {
			teams = { [0] = "SimpleAIHard", [1] = "" },
			unitDefs = UNIT_DEFS,
			units = units or {},
			metalSpots = {},
			dials = table.merge(table.merge(SimpleAISupport.ROUND_6_OFF, OFF), dials or {}),
		}
		game = SimpleAISupport.load(table.merge(world, setup or {}))
		ai = assert(game.ai)
		view = ai.viewOf[0]
		ai.armies[0] = { base = { x = 1000, z = 1000 }, skip = {}, home = { threat = 0 }, waves = {} }
	end

	local function enemy(defID, x, sight)
		return { defID = defID, team = 1, x = x, z = x, seenBy = { [0] = sight or "los" } }
	end

	-- Plays frames of the scan alone until one of the side has ended.
	local function scan(target)
		target = target or view
		local before = target.scannedAt
		repeat
			game.frame = game.frame + 1
			ai.slotFrame = game.frame
			ai.StepScan(game.frame)
		until target.scannedAt ~= before
	end

	local function watch(...)
		local circles = {}
		for i, x in ipairs({ ... }) do
			circles[i] = { x = x, z = x, radius = 100 }
		end
		game.sight = { [0] = circles }
	end

	local function mobileAt(x)
		return (ai.KnownAround(0, x, x))
	end

	describe("remembers enemy units", function()
		-- A tank of 200 that leaves sight, and an empty cell where it was.
		local function leave(dials, setup)
			load(table.merge({ memory = MEMORY }, dials or {}), { [1] = enemy(TANK, CENTRE) }, setup)
			watch(CENTRE)
			scan()
			assert.are.equal(200, mobileAt(CENTRE))
			game.units[1].seenBy[0] = nil
			scan()
		end

		it("where it saw them last, less and less, while the side knows that they left", function()
			leave()
			local seenAt = 1 -- the start of the first scan
			for _ = 1, 3 do
				local now = view.lookedAt[ai.CellAt(CENTRE, CENTRE)]
				assert.is_true(now > seenAt)
				assert.is_near(200 * (1 - (now - seenAt) / MEMORY), mobileAt(CENTRE), 0.001)
				assert.are.equal(0, (ai.ThreatAt(0, CENTRE, CENTRE)))
				assert.is_true(ai.IsSafe(CENTRE, CENTRE, 0)) -- builders go there again
				game.frame = game.frame + 1000
				scan()
			end
			game.frame = MEMORY + 1
			scan()
			assert.are.equal(0, mobileAt(CENTRE))
			assert.are.same({ {}, {} }, { view.units, view.unitByID })
		end)

		it("not at all without the dial", function()
			load({}, { [1] = enemy(TANK, CENTRE) })
			watch(CENTRE)
			scan()
			assert.are.equal(200, mobileAt(CENTRE))
			game.units[1].seenBy[0] = nil
			scan()
			assert.are.equal(0, mobileAt(CENTRE))
			assert.is_nil(view.units)
		end)

		it("each one only once, at its last place", function()
			leave()
			game.units[1].x, game.units[1].z, game.units[1].seenBy[0] = OTHER_CENTRE, OTHER_CENTRE, "los"
			scan()
			assert.are.same({ 0, 200 }, { mobileAt(CENTRE), mobileAt(OTHER_CENTRE) })
			assert.are.equal(1, #view.units)
		end)

		it("and does not count those twice that are still known there", function()
			local units = { [1] = enemy(TANK, CENTRE), [2] = enemy(PLANE, CENTRE), [3] = enemy(TURRET, CENTRE) }
			load({ memory = MEMORY }, units)
			scan()
			assert.are.same({ 200, 200 }, { ai.KnownAround(0, CENTRE, CENTRE) })
			game.units[1].seenBy[0] = nil
			scan()
			assert.are.same({ 200, 200 }, { ai.KnownAround(0, CENTRE, CENTRE) }) -- nobody saw it leave
			assert.are.equal(1, #view.units)
		end)

		it("until they die in sight", function()
			for sight, isForgotten in pairs({ los = true, dot = false }) do
				load({ memory = MEMORY }, { [1] = enemy(TANK, CENTRE) })
				watch(CENTRE)
				scan()
				game.units[1].seenBy[0] = sight
				game.remove(1, 0)
				scan()
				assert.are.equal(isForgotten, mobileAt(CENTRE) == 0)
				assert.are.equal(isForgotten, next(view.unitByID) == nil)
			end
		end)

		it("also a new one with the number of a dead one", function()
			load({ memory = MEMORY }, { [1] = enemy(TANK, CENTRE) })
			watch(CENTRE)
			scan()
			game.remove(1, 0)
			game.units[1] = enemy(TANK, OTHER_CENTRE)
			scan()
			assert.are.same({ 0, 200 }, { mobileAt(CENTRE), mobileAt(OTHER_CENTRE) })
			assert.are.equal(view.units[1], view.unitByID[1])
		end)

		it("for its own level only, in the view that it shares", function()
			leave({ memory = 0 }, {
				teams = { [0] = "SimpleAI", [1] = "", [2] = "SimpleAIHard" },
				allyTeams = { [0] = 0, [1] = 1, [2] = 0 },
				teamDials = { [2] = { memory = MEMORY } },
			})
			assert.are.equal(0, mobileAt(CENTRE))
			assert.is_true(ai.KnownAround(2, CENTRE, CENTRE) > 190)
		end)

		it("never when it sees all", function()
			load({ memory = MEMORY }, { [1] = enemy(TANK, CENTRE) }, { seesAll = { [0] = true } })
			scan()
			game.units[1] = nil
			scan()
			assert.are.equal(0, mobileAt(CENTRE))
			assert.is_nil(view.units)
		end)

		it("when it chooses a target", function()
			leave({ marginMobile = 1, marginFixed = 1 })
			SimpleAISupport.know(ai, ai.CellAt(CENTRE, CENTRE), { worth = 100, x = CENTRE, z = CENTRE })
			local strength = mobileAt(CENTRE)
			assert.is_nil(ai.BestTarget(0, "land", 1000, 1000, strength - 1, 1))
			assert.are.equal(CENTRE, (ai.BestTarget(0, "land", 1000, 1000, strength + 1, 1)))
		end)

		it("but chooses by what it knows when it sees all, also with the same margin for both", function()
			load({ memory = MEMORY }, { [1] = enemy(TANK, CENTRE) }, { seesAll = { [0] = true } })
			scan()
			assert.are.equal(CENTRE, (ai.BestTarget(0, "land", 1000, 1000, 200, 1)))
			assert.is_nil(ai.BestTarget(0, "land", 1000, 1000, 199, 1))
		end)
	end)

	describe("knows the reach of turrets", function()
		local function reachAt(x)
			local cell = ai.CellAt(x, x)
			return { view.turretRange[cell], view.turretX[cell], view.turretZ[cell] }
		end

		it("of the one with the longest range in each cell, until its place is seen without it", function()
			load({}, { [1] = enemy(TURRET, 2700), [2] = enemy(LONG_TURRET, 2900), [3] = enemy(TURRET, 3000) })
			scan()
			assert.are.same({ 700, 2900, 2900 }, reachAt(CENTRE))
			game.units[2].seenBy[0] = nil
			scan()
			assert.are.same({ 700, 2900, 2900 }, reachAt(CENTRE)) -- out of sight it still stands there
			game.units = {}
			watch(2700)
			scan()
			assert.are.equal(0, view.turretRange[ai.CellAt(CENTRE, CENTRE)])
		end)

		it("only of turrets of a known type that fire at the ground", function()
			load({}, {
				[1] = enemy(TURRET, CENTRE, "dot"),
				[2] = enemy(AA_TURRET, OTHER_CENTRE),
				[3] = enemy(TANK, 700),
				[4] = { defID = TURRET, team = 1, x = 7000, z = 7000 },
			})
			ai.groundRange[AA_TURRET] = 300 -- whatever it reaches, it counts as harmless
			scan()
			for cell = 1, #view.turretRange do
				assert.are.equal(0, view.turretRange[cell])
			end
		end)
	end)

	it("needs its margins against units and against buildings", function()
		for name, case in pairs({
			["1.3 against units"] = { { mobile = 1000 }, 1300 },
			["1.5 against buildings"] = { { fixed = 1000 }, 1500 },
			["both"] = { { mobile = 1000, fixed = 1000 }, 2800 },
			["the same for both"] = { { mobile = 1000, fixed = 1000 }, 1800, 0.9 },
			["any enemy"] = { { mobile = 1000, fixed = 1000 }, 0, 0 },
		}) do
			load({ marginMobile = case[3] or 1.3, marginFixed = case[3] or 1.5 })
			local place = { worth = 100, x = 5000, z = 1000, mobileX = 5000, mobileZ = 1000 }
			SimpleAISupport.know(ai, ai.CellAt(5000, 1000), table.merge(place, case[1]))
			assert.are.equal(5000, (ai.BestTarget(0, "land", 1000, 1000, case[2] + 0.1, 1)), name)
			assert.is_nil(ai.BestTarget(0, "land", 1000, 1000, case[2] - 0.1, 1), name)
			assert.are.equal(5000, (ai.BestTarget(0, "land", 1000, 1000, 0.7 * case[2] + 0.1, 0.7)), name)
			assert.are.equal(5000, (ai.BestTarget(0, "land", 1000, 1000, 1, 0)), name)
		end
	end)

	it("counts those that wait at the forward point when it asks whether its side is far ahead", function()
		for waiting, isAhead in pairs({ [3000] = true, [2999] = false }) do
			load({ finish = 3 })
			local army = ai.armies[0]
			army.home.threat, army.waves, army.frontGroup = 1000, { { threat = 1000 } }, { threat = waiting }
			ai.BestTarget(0, "land", 1000, 1000, 500, 1)
			assert.are.equal(isAhead, army.isFarAhead)
		end
	end)

	it("counts all groups of a team, and those of its allies for the side", function()
		load({}, {}, {
			teams = { [0] = "SimpleAIHard", [1] = "", [2] = "SimpleAIHard" },
			allyTeams = { [0] = 0, [1] = 1, [2] = 0 },
		})
		assert.are.same({ 0, 0 }, { ai.ArmyStrength(0), ai.ArmyStrength(2) })
		local army = ai.armies[0]
		army.home.threat, army.waves, army.frontGroup = 100, { { threat = 20 }, { threat = 3 } }, { threat = 4000 }
		ai.armies[2] = { home = { threat = 50000 }, waves = {} }
		assert.are.same({ 4123, 54123, 54123 }, { ai.ArmyStrength(0), ai.SideStrength(0), ai.SideStrength(2) })
	end)

	it("knows how strong the units are that its side knows, and when it saw any enemy last", function()
		load({ memory = MEMORY })
		assert.are.same({ 0, -math.huge }, { ai.KnownMobile(0) })
		local units = { [1] = enemy(TANK, CENTRE), [2] = enemy(TANK, OTHER_CENTRE), [3] = enemy(TURRET, CENTRE) }
		load({ memory = MEMORY }, units)
		scan()
		local threat, seenAt = ai.KnownMobile(0)
		assert.are.equal(400, threat)
		assert.are.equal(view.mobileAt[ai.CellAt(CENTRE, CENTRE)], seenAt)
		game.units[2].seenBy[0] = nil
		watch(CENTRE, OTHER_CENTRE)
		scan()
		threat = ai.KnownMobile(0)
		assert.is_true(threat > 390 and threat < 400) -- it remembers the second one, a little less
	end)

	describe("finds a way around turrets", function()
		local TURRET_RANGE = 400

		-- From 1000 to 5000 at a z of 4000.
		local function via(turrets, setup, kind)
			load({}, {}, setup)
			for _, turret in ipairs(turrets) do
				local x, z = turret[1], turret[2]
				local facts = { x = x, z = z, turretRange = TURRET_RANGE, turretX = x, turretZ = z }
				facts.fixed = turret.fixed or 100
				if turret.units then
					facts = { mobile = turret.units, mobileX = x, mobileZ = z }
				end
				SimpleAISupport.know(ai, ai.CellAt(x, z), facts)
			end
			local place = ai.WayAround(0, kind or "land", 1000, 4000, 5000, 4000)
			return place and { math.floor(place.x + 0.5), math.floor(place.z + 0.5) }
		end

		it("that reach it, on the first side when both are as good", function()
			assert.is_nil(via({}))
			assert.are.same({ 3000, 5200 }, via({ { 3000, 4000 } }))
			assert.is_nil(via({ { 3000, 4650 } }))
			assert.are.same({ 3000, 2800 }, via({ { 3000, 4649 } })) -- 400 and a margin of 250, away from it
			assert.is_nil(via({ { 3000, 4000, units = 1000 } })) -- the march becomes the attack
		end)

		it("on the side with fewer enemies, and not when both are nearly as bad", function()
			assert.are.same({ 3000, 2800 }, via({ { 3000, 4000 }, { 2100, 4700 } }))
			assert.are.same({ 3000, 2800 }, via({ { 3000, 4000 }, { 3000, 5300, units = 50 } }))
			assert.is_nil(via({ { 3000, 4000 }, { 3000, 5300 }, { 3000, 2700 } }))
		end)

		it("but does not count those that reach one of its ends", function()
			assert.is_nil(via({ { 1650, 4000 } }))
			for x, isCounted in pairs({ [1650] = false, [1651] = true, [4349] = true, [4350] = false }) do
				-- A strong one, of which no way avoids much.
				local place = via({ { 3000, 4000 }, { x, 4000, fixed = 1000 } })
				assert.are.equal(isCounted, place == nil, x)
			end
		end)

		it("over ground on the map on which they can stand, and none for aircraft", function()
			local function water(_, z)
				return z > 5000 and -50 or 50
			end
			assert.are.same({ 3000, 2800 }, via({ { 3000, 4000 } }, { groundHeight = water }))
			assert.are.same({ 3000, 2800 }, via({ { 3000, 4000 } }, { mapSizeZ = 5120 }))
			assert.is_nil(via({ { 3000, 4000 } }, nil, "air"))
		end)
	end)

	describe("of a side that is far ahead", function()
		local units ---@type table<integer, SimpleAISpecWorldUnit>

		-- Five tanks at home at 1000, 4000, with that strength known there and a target at 7000. How many leave.
		local function countOut(guard, isFarAhead, known, distance)
			units = {}
			for unitID = 1, 5 do
				units[unitID] = { defID = TANK, team = 0, x = 1600, z = 4000 }
			end
			local dials = { guard = guard, firstWave = 0, waveSeconds = 0, waveMetal = 500, mend = 0, escorts = 0 }
			dials.contact, dials.leave, dials.route, dials.fallback, dials.flank = 0, 0, 0, 0, 0
			load(dials, units, {
				afterFile = {
					["sight.lua"] = function(context)
						context.StepScan = function() end
					end,
					["targets.lua"] = function(context)
						context.BestTarget = function()
							return 7000, 4000, context.CellAt(7000, 4000)
						end
					end,
				},
				random = function(low, high)
					return math.floor((low + high) / 2)
				end,
			})
			rawset(ai.armies, 0, nil) -- it makes its own
			game.gadget:Initialize()
			ai.commanderHome[0] = { x = 1000, z = 4000 }
			game.run(0, TURN - 1)
			ai.armies[0].isFarAhead = isFarAhead
			SimpleAISupport.know(ai, ai.CellAt(1000 + (distance or 1000), 4000), { fixed = known })
			game.run(TURN, 2 * TURN - 1)
			local wave = ai.armies[0].waves[1]
			return wave and wave.count or 0
		end

		it("keeps as much at home as is known near it, else a fifth", function()
			for name, case in pairs({
				["nobody"] = { 0, out = 5 },
				["199, less than any of them"] = { 199, out = 5 },
				["two of them"] = { 400, out = 3 },
				["more than all"] = { 5000, out = 0 },
				["some that are far away"] = { 400, distance = 3600, out = 5 },
				["a side that is not"] = { 0, isFarAhead = false, out = 4 },
				["without the dial"] = { 0, guard = 0, out = 4 },
			}) do
				local isFarAhead = case.isFarAhead ~= false
				assert.are.equal(case.out, countOut(case.guard or 1, isFarAhead, case[1], case.distance), name)
			end
		end)
	end)
end)
