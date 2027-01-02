-- luarules/simpleai/front.lua: how far from home the builders of a team go for wrecks

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local HOME, Z = 1000, 4096 -- the base of team 0, whose enemy should have started at 7192
local MIDDLE, BEYOND = 4096, 4200

-- Whether a field at x is open. The case says what is known there and how strong the own waves near it are.
---@param case table front, cover, facts (of a SimpleAIView), marked, alarm, held with the dial for that
---@return boolean isOpen
---@return integer asked how often it asked for the cover
---@return SimpleAIContext ai
local function isOpen(x, z, case)
	local asked = 0
	local game = SimpleAISupport.load({
		teams = { [0] = "SimpleAI", [1] = "", [2] = "" },
		allyTeams = { [2] = case.ally and 0 or 1 },
		startPositions = { [0] = { x = HOME, z = Z }, [2] = case.ally },
		dials = { front = case.front or 0.5, cover = case.held or 0 },
		afterFile = {
			["army.lua"] = function(ai)
				function ai.IsCovered()
					return true
				end
				function ai.CoverAt(teamID, placeX, placeZ)
					assert.are.same({ 0, x, z }, { teamID, placeX, placeZ })
					asked = asked + 1
					return case.cover or 0
				end
			end,
		},
	})
	local ai = assert(game.ai)
	if case.facts then
		SimpleAISupport.know(ai, ai.CellAt(x, z), case.facts)
	end
	if case.marked then
		ai.danger[0][1] = { x = x + 700, z = z, ends = 100 }
	elseif case.alarm then
		local alarm = { x = x + 700, z = z, strength = 1, answerAt = 0, last = 0 }
		ai.armies[0] = { alarm = alarm, base = { x = HOME, z = Z } } --[[@as SimpleAIArmy]]
	end
	ai.queriesLeft = 0
	return ai.IsFieldOpen(0, x, z), asked, ai
end

describe("SimpleAI's front", function()
	local ENEMIES, OUTPOST = { mobile = 60, fixed = 40 }, { worth = 50 }

	for name, case in pairs({
		["opens a field up to the line"] = { MIDDLE, {}, true },
		["closes a field beyond the line"] = { BEYOND, {}, false },
		["opens a field beyond the line where a wave stands"] = { BEYOND, { cover = 1 }, true },
		["is where the dial says"] = { BEYOND, { front = 0.6 }, true },
		["is nowhere with a dial of 1"] = { 7900, { front = 1 }, true },

		["closes a field on the own side beside known enemies"] = { MIDDLE, { facts = ENEMIES }, false },
		["closes it with less than twice their strength"] = { MIDDLE, { facts = ENEMIES, cover = 199 }, false },
		["opens it with twice their strength"] = { MIDDLE, { facts = ENEMIES, cover = 200 }, true },
		["does the same beyond the line, with less"] = { BEYOND, { facts = ENEMIES, cover = 199 }, false },
		["does the same beyond the line, with enough"] = { BEYOND, { facts = ENEMIES, cover = 200 }, true },
		["does the same without a line, with less"] = { BEYOND, { front = 1, facts = ENEMIES, cover = 199 }, false },
		["does the same without a line, with enough"] = { BEYOND, { front = 1, facts = ENEMIES, cover = 200 }, true },

		["closes a field beside an unarmed building"] = { MIDDLE, { facts = OUTPOST }, false },
		["opens that where any wave stands"] = { MIDDLE, { facts = OUTPOST, cover = 1 }, true },

		["closes a field near a lost builder with any cover"] = { MIDDLE, { marked = true, cover = 9999 }, false },
		["closes a field near an alarm with any cover"] = { MIDDLE, { alarm = true, cover = 9999 }, false },
		["closes a marked field without a line"] = { MIDDLE, { front = 1, marked = true, cover = 9999 }, false },

		["opens a marked field that allied units hold"] = { MIDDLE, { marked = true, held = 1.5 }, true },
		["opens one beside enemies that they hold"] = { MIDDLE, { facts = ENEMIES, held = 1.5 }, true },
		["opens one beyond the line that they hold"] = { BEYOND, { held = 1.5 }, true },
	}) do
		it(name, function()
			assert.are.equal(case[3], (isOpen(case[1], Z, case[2])))
		end)
	end

	-- 4,636 from the own base, 2,500 from that of the ally, and 5,373 from the nearest place of the enemy.
	it("counts from the nearest base of the side", function()
		local ally = { x = 1000, z = 8000 }
		assert.is_false((isOpen(3500, 8000, { front = 0.4 })))
		assert.is_true((isOpen(3500, 8000, { front = 0.4, ally = ally })))
		assert.is_false((isOpen(3500, 8000, { front = 0.3, ally = ally })))
	end)

	it("takes a query for each look at all bases, and none without a line", function()
		for front, queries in pairs({ [0.5] = 1, [1] = 0 }) do
			local _, _, ai = isOpen(MIDDLE, Z, { front = front })
			assert.are.equal(-queries, ai.queriesLeft)
		end
	end)

	it("asks for no cover where no answer depends on it", function()
		for _, case in ipairs({ {}, { front = 1 }, { marked = true } }) do
			assert.are.equal(0, (select(2, isOpen(MIDDLE, Z, case))))
		end
	end)
end)
