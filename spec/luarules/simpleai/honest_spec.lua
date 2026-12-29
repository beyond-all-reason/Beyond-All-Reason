-- A team knows nothing of an enemy that its side does not see, unless the mod option gives it full sight: the whole gadget
-- plays the same world with and without such enemies. The stubs of support.lua raise an error for a read of one outside of
-- Look, and for an order inside of it.

local SUPPORT = "spec/luarules/simpleai/support.lua"
local SimpleAISupport = VFS.Include(SUPPORT)

local COMMANDER, CONSTRUCTOR, TANK = SimpleAISupport.COMMANDER, SimpleAISupport.CONSTRUCTOR, SimpleAISupport.TANK
local FACTORY, MEX, TURRET = SimpleAISupport.FACTORY, SimpleAISupport.MEX, SimpleAISupport.TURRET
local PLANE = SimpleAISupport.PLANE
local DGUN = 105
local TEAM, ENEMY = 0, 1

describe("An honest SimpleAI team", function()
	-- The base is around 2000, 2000. Unit 50 is an enemy that comes into sight for a while, 51 one on radar, and 52 a turret in
	-- sight.
	local function ownUnits()
		local units = {
			[1] = { defID = COMMANDER, team = TEAM, x = 2000, z = 2000 },
			[2] = { defID = CONSTRUCTOR, team = TEAM, x = 2300, z = 2000 },
			[3] = { defID = CONSTRUCTOR, team = TEAM, x = 2000, z = 2400 },
			[4] = { defID = FACTORY, team = TEAM, x = 1800, z = 1800 },
			[5] = { defID = MEX, team = TEAM, x = 1500, z = 2000 },
			[50] = { defID = TANK, team = ENEMY, x = 2150, z = 2000 },
			[51] = { defID = TANK, team = ENEMY, x = 3600, z = 3600, seenBy = { [TEAM] = "dot" } },
			[52] = { defID = TURRET, team = ENEMY, x = 6000, z = 6000, seenBy = { [TEAM] = "los" } },
		}
		for unitID = 10, 17 do
			units[unitID] = { defID = TANK, team = TEAM, x = 2400, z = 2400 }
		end
		return units
	end

	-- Each one stands where a rule would answer it: beside the commander, a constructor, the rally point and the metal
	-- spots, over the base, on the way of a wave, and at its target.
	local HIDDEN = {
		{ defID = TANK, x = 2000, z = 2100 },
		{ defID = TANK, x = 2350, z = 2100 },
		{ defID = PLANE, x = 1900, z = 1900 },
		{ defID = MEX, x = 3000, z = 2000 },
		{ defID = TURRET, x = 2000, z = 3300 },
		{ defID = TANK, x = 2500, z = 2500 },
		{ defID = TURRET, x = 4500, z = 4500 },
		{ defID = COMMANDER, x = 3000, z = 3000 },
		{ defID = TANK, x = 6000, z = 6100 },
	}

	---@param case { luaAI: string, hidden: string|false, fullSight: boolean?, last: integer }
	---@return string[] orders of the team
	---@return string[] draws
	---@return SimpleAISpecGame game
	local function play(case)
		local units, draws, seed = ownUnits(), {}, 1
		if case.hidden then
			for i, unit in ipairs(HIDDEN) do
				local seenBy = { [TEAM] = case.hidden ~= "unseen" and case.hidden or nil }
				units[100 + i] = { defID = unit.defID, team = ENEMY, x = unit.x, z = unit.z, seenBy = seenBy }
			end
		end
		local spots = {}
		for i, place in ipairs({ { 1500, 2000 }, { 3000, 2000 }, { 2000, 3000 }, { 3400, 3400 }, { 5000, 2000 } }) do
			spots[i] = { x = place[1], y = 50, z = place[2] }
		end
		local game = SimpleAISupport.load({
			teams = { [TEAM] = case.luaAI, [ENEMY] = "" },
			modOptions = { simpleai_fullsight = case.fullSight },
			unitDefs = SimpleAISupport.BUILDER_DEFS,
			metalSpots = spots,
			units = units,
			income = 20,
			random = function(low, high)
				draws[#draws + 1] = low .. " to " .. high
				seed = (seed * 137 + 41) % 65536
				return low + seed % (high - low + 1)
			end,
			spring = {
				GetUnitHealth = function(unitID)
					return units[unitID].health or 100, 100
				end,
				-- Every place is free. This is the one thing that may differ: none is where an unseen unit stands.
				GetUnitsInRectangle = function()
					return {}
				end,
				TestBuildOrder = function()
					return 2
				end,
			},
		})
		game.sight[TEAM] = { { x = 2000, z = 2000, radius = 1500 } }
		game.gadget:Initialize()
		game.resources[TEAM].energy.stock = 900
		for frame = 0, case.last, 15 do
			local sight = frame % 900 >= 300 and frame % 900 < 600 and "los" or nil
			units[50].seenBy = { [TEAM] = sight }
			units[1].health = 100 - (frame % 1200) / 20 -- a hit in every pass, by whoever is hidden
			units[1].attacker = 101
			if frame % 450 == 0 then -- all are done with their work
				for unitID, unit in pairs(units) do
					if unit.team == TEAM and unitID ~= 1 then
						unit.commands = 0
					end
				end
				units[1].commands = 0
			elseif frame == 1005 or frame == 1215 then
				if units[104] and frame == 1005 then -- an extractor nobody sees goes, and later comes back
					game.remove(104, TEAM)
				elseif case.hidden then
					game.add(104, { defID = MEX, team = ENEMY, x = 3000, z = 2000, seenBy = units[101].seenBy })
				end
			elseif frame == 1515 then
				game.remove(17, ENEMY, 103)
				game.remove(5, ENEMY, 103)
			end
			game.run(frame, frame + 14)
		end
		local orders = {}
		for _, order in ipairs(game.orders) do
			local unit = units[order.unitID]
			if not unit or unit.team == TEAM then
				local params = table.concat(order.params, " ")
				orders[#orders + 1] = ("frame %d: unit %d, order %s to %s, options %s"):format(
					order.frame,
					order.unitID,
					order.cmdID or "to cloak",
					params,
					tostring(order.options)
				)
			end
		end
		return orders, draws, game
	end

	---@return integer? index of the first difference; as a whole the lists would make an endless message
	local function firstDifference(expected, actual)
		for i = 1, math.max(#expected, #actual) do
			if expected[i] ~= actual[i] then
				return i
			end
		end
	end

	local function assertSame(expected, actual)
		local i = firstDifference(expected, actual)
		assert.are.equal(i and expected[i], i and actual[i])
	end

	local function has(orders, pattern)
		for _, order in ipairs(orders) do
			if order:find(pattern) then
				return true
			end
		end
		return false
	end

	for name, case in pairs({
		["on the easy level"] = { luaAI = "SimpleAIEasy", last = 3000 },
		["on the normal level"] = { luaAI = "SimpleAI", last = 9000 },
		["on the hard level"] = { luaAI = "SimpleAIHard", last = 3000 },
		["as a Defender"] = { luaAI = "SimpleDefenderAI", last = 3000 },
		["as a Constructor"] = { luaAI = "SimpleConstructorAI", last = 3000 },
	}) do
		it("orders and draws the same with enemies that its side does not see as without them, " .. name, function()
			case.hidden = false
			local orders, draws = play(case)
			case.hidden = "unseen"
			local ordersWithHidden, drawsWithHidden, game = play(case)
			assertSame(orders, ordersWithHidden)
			assertSame(draws, drawsWithHidden)
			assert.is_true(game.lookCount > 100)

			-- The same enemies in sight do change what it does, and without them it did a bit of everything.
			case.hidden = "los"
			assert.is_truthy(firstDifference(orders, (play(case))))
			assert.is_true(has(orders, "unit 1, order " .. DGUN))
			assert.is_true(has(orders, "unit [23], order %-"))
			assert.is_true(has(orders, "unit 1[0-7], order 16"))
		end)
	end

	-- The mod option is all that changes: its orders follow the enemies that its side does not see.
	for luaAI, last in pairs({ SimpleAI = 900, SimpleDefenderAI = 900, SimpleConstructorAI = 1800 }) do
		it("differs in that from one with full sight: " .. luaAI, function()
			local orders, _, honest = play({ luaAI = luaAI, hidden = "unseen", last = last })
			assertSame(orders, (play({ luaAI = luaAI, hidden = false, last = last })))
			local ordersWithSight, _, game = play({ luaAI = luaAI, hidden = "unseen", fullSight = true, last = last })
			assert.is_truthy(firstDifference(orders, ordersWithSight))
			local withoutHidden = play({ luaAI = luaAI, hidden = false, fullSight = true, last = last })
			assert.is_truthy(firstDifference(withoutHidden, ordersWithSight))
			local ai = assert(game.ai)
			local cell = ai.CellAt(4500, 4500) -- with a hidden turret
			assert.is_true(ai.viewOf[TEAM].fixed[cell] > 0)
			assert.are.equal(0, honest.ai.viewOf[TEAM].fixed[cell])
		end)
	end
end)

-- Every case of the commander and of the army once more, in worlds with enemies that the honest teams do not see. Their
-- places are those that the cases use most.
describe("With an enemy that nobody sees:", function()
	local HIDDEN = {
		{ defID = TANK, team = ENEMY, x = 4100, z = 4000 },
		{ defID = TURRET, team = ENEMY, x = 4600, z = 4100 },
		{ defID = PLANE, team = ENEMY, x = 4000, z = 4100 },
		{ defID = COMMANDER, team = ENEMY, x = 5000, z = 4000 },
	}

	local function mayHide(setup)
		for teamID, luaAI in pairs(setup.teams) do
			if luaAI ~= "" and setup.seesAll and setup.seesAll[teamID] then
				return false
			end
		end
		return setup.units ~= nil and not (setup.modOptions and setup.modOptions.simpleai_fullsight)
	end

	local worlds = 0
	local function include(path, ...)
		local value = VFS.Include(path, ...)
		if path == SUPPORT then
			local load = value.load
			value.load = function(setup)
				if mayHide(setup) then
					worlds = worlds + 1
					for i, unit in ipairs(HIDDEN) do
						setup.units[900 + i] = table.shallowCopy(unit)
					end
				end
				return load(setup)
			end
		end
		return value
	end

	local env = setmetatable({ VFS = setmetatable({ Include = include }, { __index = VFS }) }, { __index = getfenv(1) })
	for _, name in ipairs({ "commander", "army" }) do
		include("spec/luarules/simpleai/" .. name .. "_spec.lua", env)
	end

	it("was in most of the worlds", function()
		assert.is_true(worlds > 150, worlds)
	end)
end)
