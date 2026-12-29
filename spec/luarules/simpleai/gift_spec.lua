-- luarules/gadgets/ai_simpleai.lua: the free metal and energy of a cheating team

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local SLOT_FRAMES = 15
local STORAGE = 1000 -- of every team
local PER_MINUTE = 0.006 * STORAGE * 60
local PARAMS = { metal = "simpleaiGiftMetal", energy = "simpleaiGiftEnergy" }

---@class SimpleAIGiftGame : SimpleAISpecGame
---@field ai SimpleAIContext

---@param setup table more fields of SimpleAISpecSetup
---@param stock number of every team
---@return SimpleAIGiftGame
local function newGame(setup, stock)
	setup.teams = setup.teams or { [0] = "SimpleAI" }
	local game = SimpleAISupport.load(setup) --[[@as SimpleAIGiftGame]]
	game.gadget:Initialize()
	for teamID in pairs(setup.teams) do
		game.resources[teamID] = {
			metal = { stock = stock, storage = STORAGE, income = 0, spent = 0 },
			energy = { stock = stock, storage = STORAGE, income = 0, spent = 0 },
		}
	end
	return game
end

-- All that the teams have is spent before each turn.
local function playPoor(game, first, last)
	for frame = first, last do
		if frame % SLOT_FRAMES == 0 then
			for _, resources in pairs(game.resources) do
				for _, entry in pairs(resources) do
					entry.spent, entry.stock = entry.spent + entry.stock, 0
				end
			end
		end
		game.run(frame, frame)
	end
end

---@return number sum of all that the team was given
local function received(game, teamID, resource)
	local sum = 0
	for _, gift in ipairs(game.gifts) do
		if gift.teamID == teamID and gift.resource == resource then
			sum = sum + gift.amount
		end
	end
	return sum
end

---@return number[] amount of each payment of metal
local function payments(game)
	local amounts = {}
	for _, gift in ipairs(game.gifts) do
		if gift.resource == "metal" then
			amounts[#amounts + 1] = gift.amount
		end
	end
	return amounts
end

describe("SimpleAI's free resources", function()
	for _, count in ipairs({ 1, 2, 16 }) do
		it("come at the same rate for every team, with AIs: " .. count, function()
			local teams = {}
			for i = 1, count do
				teams[10 + i] = "SimpleAI" -- not 9, which is Gaia
			end
			local game = newGame({ teams = teams }, 0)
			playPoor(game, 0, 4 * 1800 - 1) -- 30 turns of each of 16 teams
			for teamID in pairs(teams) do
				assert.near(4 * PER_MINUTE, received(game, teamID, "metal"), 0.1)
				assert.near(4 * PER_MINUTE, received(game, teamID, "energy"), 0.1)
			end
		end)
	end

	it("are the same at every level", function()
		for _, level in ipairs({ "easy", "normal", "hard", "classic" }) do
			local game = newGame({ teamKeys = { [0] = { simpleai_level = level } } }, 0)
			playPoor(game, 0, 1799)
			assert.near(PER_MINUTE, received(game, 0, "metal"), 0.1)
		end
	end)

	it("fill up to a quarter of the storage and no further", function()
		local game = newGame({}, 249)
		game.run(0, 1799)
		assert.are.same({ 1 }, payments(game))
		assert.are.equal(250, game.resources[0].metal.stock)
		assert.are.equal(250, game.resources[0].energy.stock)
	end)

	it("are saved up for a minute while the team needs none, but not before the game", function()
		local game = newGame({}, 0)
		playPoor(game, 0, SLOT_FRAMES - 1)
		assert.near(PER_MINUTE / 120, assert(payments(game)[1]), 1e-3)
		game.gifts, game.resources[0].metal.stock = {}, 300
		game.run(SLOT_FRAMES, 10 * 1800 - 1)
		assert.are.same({}, payments(game))
		playPoor(game, 10 * 1800, 10 * 1800 + 3 * SLOT_FRAMES - 1)
		local first, second, third = unpack(payments(game))
		---@cast second number
		---@cast third number
		assert.are.equal(250, first)
		assert.near(PER_MINUTE - 250 + PER_MINUTE / 120, second, 1e-3)
		assert.near(PER_MINUTE / 120, third, 1e-3)
	end)

	it("hold more metal for a team with a handicap, and not less for one with a bonus", function()
		for incomeMultiplier, factor in pairs({ [0] = 10, [0.5] = 2, [1] = 1, [2] = 1 }) do
			local game = newGame({ incomeMultiplier = { [0] = incomeMultiplier } }, 0)
			playPoor(game, 0, 1799)
			assert.near(factor * PER_MINUTE, received(game, 0, "metal"), 1)
			assert.near(PER_MINUTE, received(game, 0, "energy"), 0.1)
		end
	end)

	it("end with the team", function()
		local game = newGame({}, 0)
		game.deadTeams[0] = true
		playPoor(game, 0, 1799)
		assert.are.same({}, game.gifts)
	end)

	it("stay none for a team with a handicap when the key says so", function()
		local game = newGame({ teamKeys = { [0] = { simpleai_gift = "0" } }, incomeMultiplier = { [0] = 0 } }, 0)
		playPoor(game, 0, 1799)
		assert.are.same({}, game.gifts)
	end)

	it("follow the key simpleai_gift of the team, which can hold anything", function()
		for key, factor in pairs({ ["0"] = 0, ["0.5"] = 0.5, ["2"] = 2, ["-1"] = 0, [""] = 1, ["much"] = 1 }) do
			local game = newGame({
				teams = { [0] = "SimpleAI", [1] = "SimpleAI" },
				teamKeys = { [0] = { simpleai_gift = key } },
			}, 0)
			playPoor(game, 0, 1799)
			assert.near(factor * PER_MINUTE, received(game, 0, "metal"), 0.1, key)
			assert.near(factor * PER_MINUTE, received(game, 0, "energy"), 0.1, key)
			assert.near(PER_MINUTE, received(game, 1, "metal"), 0.1, key)
			assert.are.equal(factor > 0, game.rulesParams[0] ~= nil, key)
		end
	end)

	it("are added up in two rules params of the team", function()
		local game = newGame({ teams = { [0] = "SimpleAI", [1] = "SimpleAI" } }, 300)
		game.run(0, 299)
		assert.are.same({}, game.rulesParams)
		game.resources[0].metal.stock = 0 -- all other resources stay above a quarter
		local last = 0 ---@type number
		for turn = 10, 20 do
			game.run(turn * 30, turn * 30 + 29)
			local total = received(game, 0, "metal")
			assert.are.same({ [PARAMS.metal] = total }, game.rulesParams[0])
			assert.is_true(total > last)
			last = total
		end
		game.resources[0].energy.stock = 0
		game.run(630, 659)
		local energy = received(game, 0, "energy")
		assert.is_true(energy > 0)
		assert.are.same({ [PARAMS.metal] = received(game, 0, "metal"), [PARAMS.energy] = energy }, game.rulesParams[0])
		assert.is_nil(game.rulesParams[1])
	end)

	it("count once as income, when they come and not when they are spent", function()
		local game = newGame({
			unitDefs = SimpleAISupport.UNIT_DEFS,
			units = { [1] = { defID = SimpleAISupport.FACTORY, team = 0, x = 1000, z = 1000 } },
		}, 0)
		for _, earned in ipairs({ 0, 10 }) do
			game.resources[0].metal.income = earned
			playPoor(game, earned * 1800, earned * 1800 + 3599)
			assert.near(earned + PER_MINUTE / 60, game.ai.teams[0].metalIncome, 0.2)
		end
	end)

	it("are not for an adopted team, nor for a real one without that cheat", function()
		local game = newGame({
			teams = { [0] = false, [1] = "SimpleAI", [2] = "SimpleAI" },
			teamKeys = { [0] = { simpleai_gift = "2" } },
			cheats = { [2] = SimpleAISupport.HONEST },
		}, 0)
		game.ai.AdoptTeam(0)
		playPoor(game, 0, 1799)
		assert.near(PER_MINUTE, received(game, 1, "metal"), 0.1)
		for _, teamID in ipairs({ 0, 2 }) do
			assert.are.equal(0, received(game, teamID, "metal") + received(game, teamID, "energy"))
			assert.is_nil(game.rulesParams[teamID])
		end
		game.ai.ReleaseTeam(0)
		assert.is_nil(game.ai.giftScale[0])
	end)
end)
