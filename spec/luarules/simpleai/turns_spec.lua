-- luarules/gadgets/ai_simpleai.lua: in which frame of a turn it cares for a commander and visits a unit.

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local COMMANDER, CONSTRUCTOR = SimpleAISupport.COMMANDER, SimpleAISupport.CONSTRUCTOR
local FACTORY, TANK = SimpleAISupport.FACTORY, SimpleAISupport.TANK
local TURN = 15

---@param unitDefIDs integer[] of unitID 1, 2, ..., from the oldest to the newest
---@param teamOf fun(unitID: integer): integer
---@param luaAI string|false? false for teams that have none of their own
---@return SimpleAISpecGame
---@return any cares commanderID -> frames in which it is cared for
---@return any visits unitID -> frames of its visits
---@return SimpleAIContext
---@return any cloaks commanderID -> frames in which its cloak is looked at
local function newGame(unitDefIDs, teamOf, luaAI)
	local game ---@type SimpleAISpecGame
	local cares, cloaks, visits, teams, units = {}, {}, {}, {}, {}
	for unitID, unitDefID in ipairs(unitDefIDs) do
		local teamID = teamOf(unitID)
		teams[teamID] = luaAI == nil and "SimpleAI" or luaAI
		units[unitID] = { defID = unitDefID, team = teamID, x = 100 * unitID, z = 1000, commands = 1 }
	end
	-- The function of a file only notes down for which unit and when it was called.
	local function noting(name, frames)
		return function(ai)
			ai[name] = function(unitID)
				frames[unitID] = frames[unitID] or {}
				table.insert(frames[unitID], game.frame)
			end
		end
	end
	game = SimpleAISupport.load({
		teams = teams,
		unitDefs = SimpleAISupport.BUILDER_DEFS,
		units = units,
		afterFile = {
			["commander.lua"] = function(ai)
				noting("CareForCommander", cares)(ai)
				noting("CloakCommander", cloaks)(ai)
			end,
			["builders.lua"] = noting("ReleaseStuckBuilder", visits), -- of commanders and constructors
			["economy.lua"] = noting("SimpleFactoryProjectSelection", visits),
			["army.lua"] = noting("VisitArmyUnit", visits),
		},
	})
	game.gadget:Initialize()
	local ai = assert(game.ai)
	return game, cares, visits, ai, cloaks
end

local function manyOf(unitDefID, count)
	local unitDefIDs = {}
	for i = 1, count do
		unitDefIDs[i] = unitDefID
	end
	return unitDefIDs
end

---A team with its commander, its first factory and constructors, and then tanks.
local function bigTeam(count)
	local unitDefIDs = manyOf(TANK, count)
	for i, unitDefID in ipairs({ COMMANDER, FACTORY, CONSTRUCTOR, CONSTRUCTOR, CONSTRUCTOR }) do
		unitDefIDs[i] = i <= count and unitDefID or nil
	end
	return unitDefIDs
end

local function firstTeam()
	return 0
end

---@return table<integer, integer> count of entries in each frame
local function perFrame(framesByUnit)
	local counts = {}
	for _, frames in pairs(framesByUnit) do
		for _, frame in ipairs(frames) do
			counts[frame] = (counts[frame] or 0) + 1
		end
	end
	return counts
end

local function assertEvery15Frames(cares, unitID)
	for i = 2, #cares[unitID] do
		assert.are.equal(cares[unitID][i - 1] + TURN, cares[unitID][i], "commander " .. unitID)
	end
end

describe("SimpleAI's care for commanders", function()
	it("comes to each of 16 teams once in 15 frames, to two in a frame at most, and not in the dear frames", function()
		local game, cares, _, _, cloaks = newGame(manyOf(COMMANDER, 16), function(unitID)
			return unitID < 10 and unitID - 1 or unitID -- 9 is Gaia
		end)
		game.run(0, 4 * TURN - 1)
		assert.are.same(cares, cloaks)
		for unitID = 1, 16 do
			assert.are.equal(4, #cares[unitID])
			assertEvery15Frames(cares, unitID)
		end
		for frame, count in pairs(perFrame(cares)) do
			assert.is_true(count <= 2, "frame " .. frame)
			assert.is_true(frame % TURN >= 1 and frame % TURN <= 13, "frame " .. frame)
		end
	end)

	it("passes over nobody and comes to nobody twice when commanders come, go and change their team", function()
		local game, cares = newGame(manyOf(COMMANDER, 14), function(unitID)
			return unitID % 2
		end)
		game.run(0, 19)
		local lost, moved = 0, 0
		for unitID = 1, 14 do
			local frame = cares[unitID][1]
			lost, moved = frame == 2 and unitID or lost, frame == 4 and unitID or moved
		end
		game.remove(lost, 5)
		game.gadget:MetaUnitRemoved(moved, COMMANDER, moved % 2)
		game.units[moved].team = 1 - moved % 2
		game.gadget:MetaUnitAdded(moved, COMMANDER, 1 - moved % 2) -- after its care in this turn, with frame 2 free again
		game.run(20, 34)
		game.add(20, { defID = COMMANDER, team = 0, x = 3000, z = 1000, commands = 1 })
		for frame = 35, 74 do
			game.run(frame, frame)
			if frame == 40 then
				game.add(21, { defID = COMMANDER, team = 1, x = 3000, z = 1000, commands = 1 })
			end
		end

		assert.are.equal(2, #cares[lost])
		assert.are.same({ 47, 62 }, cares[20]) -- in the place of the lost one
		for unitID = 1, 14 do
			assertEvery15Frames(cares, unitID)
			assert.are.equal(unitID == lost and 2 or 5, #cares[unitID])
		end
		assertEvery15Frames(cares, 21)
		assert.is_true(cares[21][1] <= 40 + TURN)
		for frame, count in pairs(perFrame(cares)) do
			assert.is_true(count <= 2, "frame " .. frame)
		end
	end)

	-- The frame at which the turn began would be one of long ago.
	it("waits for the next turn when the gadget wakes up in the middle of one", function()
		local game, cares, _, ai = newGame(manyOf(COMMANDER, 13), firstTeam, false)
		game.frame = 20
		ai.AdoptTeam(0)
		game.run(21, 59)
		for unitID = 1, 13 do
			assert.are.equal(30 + cares[unitID][1] % TURN, cares[unitID][1])
			assert.are.equal(2, #cares[unitID])
			assertEvery15Frames(cares, unitID)
		end
	end)
end)

describe("SimpleAI's visits", function()
	-- The oldest units, which cost most, are the first of the list.
	for _, count in ipairs({ 31, 44, 100 }) do
		it("come once per turn, evenly and to the oldest units in different frames, with units: " .. count, function()
			local game, _, visits, ai = newGame(bigTeam(count), firstTeam)
			game.run(0, TURN - 1)
			local oldest = {}
			for unitID = 1, count do
				assert.are.equal(1, #visits[unitID])
				if unitID <= TURN then
					oldest[unitID] = visits[unitID]
				end
				assert.are.equal(unitID, ai.slotUnits[unitID])
			end
			local counts, ofOldest = perFrame(visits), perFrame(oldest)
			for frame = 0, TURN - 1 do
				local distance = (counts[frame] or 0) - count / TURN
				assert.is_true(math.abs(distance) < 1, "frame " .. frame)
				assert.is_true((ofOldest[frame] or 0) <= 1, "frame " .. frame)
			end
		end)
	end

	it("leave nobody out and come to nobody twice when units come and go in the middle of a turn", function()
		local game, _, visits = newGame(bigTeam(100), firstTeam)
		game.run(0, TURN + 4)
		local visited, waiting = 0, 0
		for unitID = 6, 100 do
			if #visits[unitID] == 2 then
				visited = unitID
			else
				waiting = unitID
			end
		end
		game.remove(visited, 5)
		game.remove(waiting, 5)
		for unitID = 101, 103 do
			game.add(unitID, { defID = TANK, team = 0, x = 1000, z = 2000, commands = 1 })
		end
		game.run(TURN + 5, 2 * TURN - 1)
		for unitID = 1, 100 do
			assert.are.equal(unitID == waiting and 1 or 2, #visits[unitID], "unit " .. unitID)
		end
		assert.is_nil(visits[101] or visits[102] or visits[103])

		game.run(2 * TURN, 3 * TURN - 1)
		local oldest = {}
		for unitID = 1, 103 do
			local expected = unitID > 100 and 1 or unitID == visited and 2 or unitID == waiting and 1 or 3
			assert.are.equal(expected, #visits[unitID], "unit " .. unitID)
			oldest[unitID] = unitID <= 5 and { visits[unitID][3] } or nil
		end
		for frame, count in pairs(perFrame(oldest)) do
			assert.are.equal(1, count, "frame " .. frame)
		end
	end)

	it("end when their team is given back in the middle of its turn", function()
		local game, _, visits, ai = newGame(manyOf(TANK, 30), firstTeam, false)
		ai.AdoptTeam(0)
		game.run(0, TURN + 4) -- the units get their first orders in the first turn
		ai.ReleaseTeam(0)
		game.run(TURN + 5, 2 * TURN - 1)
		local counts = perFrame(visits)
		for frame = 0, 2 * TURN - 1 do
			assert.are.equal(frame >= TURN and frame < TURN + 5 and 2 or nil, counts[frame])
		end
	end)
end)
