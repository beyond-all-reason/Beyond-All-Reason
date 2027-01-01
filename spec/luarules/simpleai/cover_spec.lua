-- luarules/simpleai/sight.lua and army.lua: where the units of a side hold the ground, and whether that is enough there for
-- builders in spite of the enemies known. No file is replaced.

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local TANK, PLANE, TURRET, MEDIC =
	SimpleAISupport.TANK, SimpleAISupport.PLANE, SimpleAISupport.TURRET, SimpleAISupport.MEDIC
local ALLY, HUMAN, ENEMY = 2, 3, 1
-- The middle of a cell, 512 further the next one, and z of all. A TANK is worth 200.
local HERE, Z = 2816, 4352

describe("SimpleAI's cover", function()
	local game ---@type SimpleAISpecGame
	local ai ---@type any the SimpleAIContext
	local units ---@type table<integer, any> SimpleAISpecWorldUnits

	local function add(unitID, defID, team, x)
		units[unitID] = { defID = defID, team = team, x = x or HERE, z = Z }
	end

	-- Plays two scans, and each team has a turn before the last one.
	local function play()
		game.run(game.frame + 1, game.frame + 240)
	end

	local function load(dials)
		dials = table.merge({ cover = 1.5, mend = 0, scout = math.huge }, dials or {})
		game = SimpleAISupport.load({
			teams = { [0] = "SimpleAIHard", [ALLY] = "SimpleAIHard", [HUMAN] = "", [ENEMY] = "SimpleAIHard" },
			allyTeams = { [ALLY] = 0, [HUMAN] = 0 },
			unitDefs = SimpleAISupport.UNIT_DEFS,
			units = units,
			metalSpots = {},
			dials = table.merge(SimpleAISupport.ROUND_6_OFF, dials),
		})
		ai = assert(game.ai)
		game.gadget:Initialize()
		game.frame = -1
		play()
	end

	local function coverAt(x, teamID)
		return ai.viewOf[teamID or 0].cover[ai.CellAt(x or HERE, Z)]
	end

	before_each(function()
		units = {}
	end)

	it("is the strength of the armed units of the whole side on the ground, by the cell in which they stand", function()
		add(1, TANK, 0)
		add(2, TANK, ALLY)
		add(3, TANK, HUMAN, HERE + 200)
		add(4, TANK, HUMAN, HERE + 512)
		add(5, TANK, ENEMY)
		for unitID, defID in pairs({ [10] = PLANE, [11] = TURRET, [12] = MEDIC }) do
			add(unitID, defID, HUMAN)
		end
		add(13, TANK, HUMAN)
		units[13].isBeingBuilt = true
		add(14, PLANE, 0)
		load()
		assert.are.same({ 600, 200 }, { coverAt(), coverAt(HERE + 512) })
		assert.are.equal(200, coverAt(HERE, ENEMY))
		assert.are.same({ 200, 200 }, {
			ai.viewOf[0].humanCover[ai.CellAt(HERE, Z)],
			ai.viewOf[0].humanCover[ai.CellAt(HERE + 512, Z)],
		})
	end)

	it("does not come from a guard, and goes when its units go", function()
		for unitID = 1, 3 do
			add(unitID, TANK, 0)
		end
		load()
		assert.is_true(ai.IsCovered(HERE, Z, 0))
		ai.JoinGroup(1, TANK, ai.armies[0].guards)
		play()
		assert.are.equal(400, coverAt())
		units[2].x = HERE + 2000
		play()
		assert.are.same({ 200, 200 }, { coverAt(), coverAt(HERE + 2000) })
		assert.is_false(ai.IsCovered(HERE, Z, 0))
	end)

	it("opens a place from 300 on, and from its dial times what is known there", function()
		for name, case in pairs({
			["one tank"] = { count = 1 },
			["two tanks"] = { count = 2, isCovered = true },
			["two tanks beside it"] = { count = 2, x = HERE + 512, isCovered = true },
			["two tanks further away"] = { count = 2, x = HERE + 1024 },
			["enemies"] = { count = 2, mobile = 266, isCovered = true },
			["more enemies"] = { count = 2, mobile = 267 },
			["turrets"] = { count = 2, fixed = 267 },
			["without the dial"] = { count = 2, cover = 0 },
		}) do
			units = {}
			for unitID = 1, case.count do
				add(unitID, TANK, HUMAN, case.x)
			end
			load({ cover = case.cover })
			SimpleAISupport.know(ai, ai.CellAt(HERE, Z), { mobile = case.mobile or 0, fixed = case.fixed or 0 })
			assert.are.equal(case.isCovered or false, ai.IsCovered(HERE, Z, 0), name)
		end
	end)

	it("counts the enemies that only the army remembers", function()
		for memory, isCovered in pairs({ [0] = true, [7200] = false }) do
			units = {}
			add(1, TANK, HUMAN)
			add(2, TANK, HUMAN)
			load({ memory = memory })
			if memory > 0 then
				ai.viewOf[0].remembered[ai.CellAt(HERE, Z)] = 1000
			end
			assert.are.equal(isCovered, ai.IsCovered(HERE, Z, 0))
		end
	end)

	it("is not counted for a side without a use for it", function()
		add(1, TANK, 0)
		load({ cover = 0 })
		assert.are.equal(0, coverAt())
		add(2, TANK, 0)
		load({ cover = 0, alarmOdds = 0.7 })
		assert.are.equal(400, coverAt())
		assert.is_false(ai.IsCovered(HERE, Z, 0))
	end)

	it("changes at the end of a scan alone", function()
		add(1, TANK, 0)
		add(2, TANK, HUMAN)
		load()
		units[2].x = HERE + 512
		local seen = {}
		for _ = 1, 100 do
			game.run(game.frame + 1, game.frame + 1)
			seen[coverAt() .. " " .. coverAt(HERE + 512)] = true
		end
		assert.are.same({ ["400 0"] = true, ["200 200"] = true }, seen)
	end)
end)
