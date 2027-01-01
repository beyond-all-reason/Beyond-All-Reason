-- luarules/simpleai/levels.lua: which level a team plays at, whether it sees all, and the names and scenarios of SimpleAI

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local PLAIN_NAMES = { "SimpleAI", "SimpleDefenderAI" }
local LEVEL_NAMES = { SimpleAIEasy = "easy", SimpleAIHard = "hard" }

---@param luaAI string|false of team 1, next to a human team 0; false for an AI on a player's machine
---@param teamKey string?
---@param option string?
---@param fullSight boolean? the other mod option
---@return SimpleAIContext ai
---@return table gadget
local function loadTeam(luaAI, teamKey, option, fullSight)
	local game = SimpleAISupport.load({
		teams = { [0] = "", [1] = luaAI },
		teamKeys = { [1] = { simpleai_level = teamKey } },
		modOptions = { simpleai_level = option, simpleai_fullsight = fullSight },
	})
	return assert(game.ai), game.gadget
end

local function levelName(...)
	return loadTeam(...).levelOf[1].name
end

describe("SimpleAI's levels", function()
	it("have the same fields in every row", function()
		local rows = loadTeam("SimpleAI").LEVELS
		local fields = {}
		for field, value in pairs(rows.normal) do
			fields[field] = type(value)
		end
		local names = {}
		for name, row in pairs(rows) do
			names[name] = true
			assert.are.equal(name, row.name)
			local rowFields = {}
			for field, value in pairs(row) do
				rowFields[field] = type(value)
			end
			assert.are.same(fields, rowFields, name)
		end
		assert.are.same({ easy = true, normal = true, hard = true }, names)
	end)

	-- Played values: a change of one asks for new games.
	local HUGE = math.huge
	for dial, values in pairs({
		slip = { 0.25, 0.1, 0 },
		builders = { 2, 6, 6 },
		builderIncome = { 5, 8, 5 },
		overflowBuilders = { 0, 2, 2 },
		overflow = { 0.8, 0.3, 0.3 },
		factoryIncome = { 25, 12, 8 },
		pause = { 300, 120, 0 },
		extractors = { 0.25, 1, HUGE },
		nano = { 20, 12, 12 },
		nanoPerFactory = { 0, 1, 1 },
		nanoFrom = { 20, 20, 20 },
		expand = { 0, 1, 3 },
		defence = { 0.6, 0.35, 0.25 },
		harvest = { 0, 0, 3 },
		harvestRange = { 0, 1500, 6000 },
		storeIncome = { 600, 400, 250 },
		baseTurrets = { 5, 6, 8 },
		leastTurrets = { 0, 4, 4 },
		firstGun = { 4, 4, 4 },
		outposts = { 0.25, 0.5, 0.5 },
		stockSeconds = { HUGE, HUGE, 60 },
		bots = { 0, 0, 5 },
		botRange = { 0, 0, 6000 },
		defenderBots = { 2, 3, 5 },
		front = { 0.4, 0.5, 0.6 },
		cover = { 0, 1.5, 1.5 },
		escorts = { 1, 1, 2 },
		mend = { 0.2, 0.3, 0.7 },
		mendInFight = { 1, 1, 1 },
		fieldMend = { 0, 0, 0.8 },
		finish = { HUGE, 4, 3 },
		radars = { 2, 5, 8 },
		mobileRadars = { 0, 0, 1 },
		menders = { 0, 0, 2 },
		gather = { 0.6, 0.6, 0.8 },
		regather = { HUGE, 1800, 1800 },
		lines = { 0, 0, 1 },
		pace = { 0, 0, 1 },
		moveState = { 2, 2, 1 },
		flank = { 0, 0, 0.3 },
		regroup = { 0, 1, 1 },
		contact = { 0, 0, 1 },
		marchOdds = { 0, 0, 1 },
		loot = { 0, 0, 1000 },
		fieldWorth = { 0, 0, 0.5 },
		hold = { 0, 0, 1 },
		siege = { 0, 0, 1 },
		spread = { 0, 0, 1 },
		lineUp = { 0, 0, 1 },
		leave = { 0, 0, 0.7 },
		route = { 0, 0, 1 },
		fallback = { 0, 0, 1 },
		memory = { 0, 0, 7200 },
		marginMobile = { 0, 0.9, 1.3 },
		marginFixed = { 0, 0.9, 1.5 },
		guard = { 0, 0, 1 },
		alarmOdds = { 0, 0, 0.7 },
		fund = { 0, 0.25, 0.25 },
		techRole = { 0, 0, 0 },
		gift = { 1, 1, 1 },
		leadT2 = { 0, 0, 0 },
	}) do
		it("give the dial " .. dial .. " its value for easy, normal and hard", function()
			local rows = loadTeam("SimpleAI").LEVELS
			assert.are.same(values, { rows.easy[dial], rows.normal[dial], rows.hard[dial] })
		end)
	end

	it("are normal without a choice, for the names without a level", function()
		for _, luaAI in ipairs(PLAIN_NAMES) do
			assert.are.equal("normal", levelName(luaAI), luaAI)
		end
	end)

	it("follow the mod option, for the names without a level", function()
		for _, luaAI in ipairs(PLAIN_NAMES) do
			for _, level in ipairs({ "easy", "normal", "hard" }) do
				assert.are.equal(level, levelName(luaAI, nil, level), luaAI)
			end
		end
	end)

	it("follow the AI's name before the mod option", function()
		for luaAI, level in pairs(LEVEL_NAMES) do
			assert.are.equal(level, levelName(luaAI), luaAI)
			assert.are.equal(level, levelName(luaAI, nil, "normal"), luaAI)
		end
	end)

	it("follow the key of the team before all else", function()
		for luaAI in pairs(LEVEL_NAMES) do
			assert.are.equal("normal", levelName(luaAI, "normal", "easy"), luaAI)
		end
		for _, luaAI in ipairs(PLAIN_NAMES) do
			assert.are.equal("easy", levelName(luaAI, "easy", "hard"), luaAI)
		end
	end)

	it("are normal for an unknown choice, which hides the ones after it", function()
		assert.are.equal("normal", levelName("SimpleAIHard", "brutal", "easy"))
		assert.are.equal("normal", levelName("SimpleAI", "", "easy"))
		assert.are.equal("normal", levelName("SimpleAI", nil, "brutal"))
	end)

	it("belong to one team each, and to no team of others", function()
		local ai = SimpleAISupport.load({
			teams = { [0] = "", [1] = "SimpleAI", [2] = "SimpleAI", [3] = "SimpleAIEasy", [4] = "RaptorsAI" },
			teamKeys = { [0] = { simpleai_level = "hard" }, [2] = { simpleai_level = "hard" } },
		}).ai
		local names = {}
		for teamID, level in pairs(ai.levelOf) do
			names[teamID] = level.name
		end
		assert.are.same({ [1] = "normal", [2] = "hard", [3] = "easy" }, names)
	end)

	it("are hard for an adopted team, until it is released", function()
		local ai = loadTeam(false, "easy", "easy")
		ai.AdoptTeam(1)
		assert.are.equal("hard", ai.levelOf[1].name)
		ai.ReleaseTeam(1)
		assert.are.same({}, ai.levelOf)
		assert.are.same({}, ai.seesAll)
	end)

	it("give a SimpleDefenderAI more turrets, its own number of bots, no wrecks and nobody that only sees", function()
		for name, harvest in pairs({ easy = 0, normal = 0, hard = 3 }) do
			local ai = loadTeam("SimpleDefenderAI", name)
			local mend = name == "hard" and 0.7 or 0.35
			local own = { harvest = 0, botRange = 0, baseTurrets = 12, mend = mend, menders = 0, mobileRadars = 0 }
			own.fund, own.gift, own.bots = 0, 0, ai.LEVELS[name].defenderBots
			assert.are.same(table.merge(ai.LEVELS[name], own), ai.levelOf[1])
			assert.are.equal(harvest, ai.LEVELS[name].harvest) -- the other teams of its level keep theirs
			assert.is_false(ai.harvesting)
		end
	end)

	it("leave Defenders and adopted teams out of the way to T2 that the others go together", function()
		for luaAI, part in pairs({ SimpleAI = 0.25, SimpleDefenderAI = 0, [false] = 0 }) do
			local ai = loadTeam(luaAI, "hard")
			if not luaAI then
				ai.AdoptTeam(1)
			end
			assert.are.same({ part, part > 0 and 1 or 0 }, { ai.levelOf[1].fund, ai.levelOf[1].gift })
			assert.are.same({ 0.25, 1 }, { ai.LEVELS.hard.fund, ai.LEVELS.hard.gift })
		end
	end)

	it("tell whether any team harvests, also after an adoption and a release", function()
		local ai = assert(SimpleAISupport.load({ teams = { [0] = "SimpleDefenderAI", [1] = false } }).ai)
		assert.is_false(ai.harvesting)
		ai.AdoptTeam(1)
		assert.is_true(ai.harvesting)
		ai.SetLevel(0) -- the team that does not harvest does not hide the other
		assert.is_true(ai.harvesting)
		ai.ReleaseTeam(1)
		assert.is_false(ai.harvesting)
	end)
end)

describe("SimpleAI's names", function()
	it("all play, the ones with a level as plain SimpleAI", function()
		local names = { unpack(PLAIN_NAMES) }
		for luaAI in pairs(LEVEL_NAMES) do
			names[#names + 1] = luaAI
		end
		for _, luaAI in ipairs(names) do
			local ai, gadget = loadTeam(luaAI)
			assert.is_true(gadget:GetInfo().enabled, luaAI)
			assert.are.same({ 1 }, ai.SimpleAITeamIDs, luaAI)
			assert.are.equal(luaAI == "SimpleDefenderAI", ai.isDefenderAI[1], luaAI)
		end
	end)

	-- The engine knows no such AI any more, so to the game it is one on a player's machine that never came.
	it("play like SimpleAI for a team that a start script gives to the former SimpleConstructorAI", function()
		local game = SimpleAISupport.load({
			teams = { [0] = "SimpleAI", [1] = false, [2] = false },
			aiNames = { [1] = "SimpleConstructorAI(1)", [2] = "BARbarian(2)" },
			teamOrder = { 0, 1, 2 },
			modOptions = { simpleai_level = "hard" },
		})
		local ai = assert(game.ai)
		assert.are.same({ 0, 1 }, ai.SimpleAITeamIDs)
		assert.are.equal(false, ai.isDefenderAI[1])
		assert.are.same(ai.levelOf[0], ai.levelOf[1])
		assert.are.same({ [1] = true }, ai.isAdopted) -- without this game_end.lua ends the team
		assert.is_true(loadTeam(false).isAdopted[1] == nil)
	end)

	it("are Lua AIs of the game, and no other Lua AI is one of them", function()
		local names = { unpack(PLAIN_NAMES) }
		for luaAI in pairs(LEVEL_NAMES) do
			names[#names + 1] = luaAI
		end
		local listed = {}
		for _, luaAI in ipairs(VFS.Include("luaai.lua")) do
			listed[#listed + 1] = luaAI.name:find("^Simple") and luaAI.name or nil
		end
		table.sort(names)
		table.sort(listed)
		assert.are.same(names, listed)
	end)
end)

describe("SimpleAI's full sight", function()
	it("comes from the mod option alone, for every name and at every level", function()
		for _, isOn in ipairs({ true, false }) do
			for _, choice in ipairs({ {}, { "easy" }, { "hard" }, { nil, "hard" } }) do
				for _, luaAI in ipairs({ "SimpleAIEasy", "SimpleAIHard", unpack(PLAIN_NAMES) }) do
					assert.are.equal(isOn, loadTeam(luaAI, choice[1], choice[2], isOn).seesAll[1], luaAI)
				end
			end
		end
		assert.is_false(loadTeam("SimpleAI").seesAll[1]) -- also without the option in the start script
	end)

	it("comes to an adopted team as well, which keeps its level", function()
		for _, isOn in ipairs({ true, false }) do
			local ai = loadTeam(false, nil, nil, isOn)
			ai.AdoptTeam(1)
			assert.are.same({ isOn, "hard" }, { ai.seesAll[1], ai.levelOf[1].name })
		end
	end)
end)

-- support.lua raises an error for each resource that a team is given.
describe("SimpleAI without free resources", function()
	local COMMANDER, SOLAR = SimpleAISupport.COMMANDER, SimpleAISupport.SOLAR
	local TEAM, ENEMY, DGUN = 0, 1, 105

	-- The commander stands next to two unarmed enemies, which are no reason to walk away.
	---@return integer shots ordered in the first ten seconds
	local function shotsWith(energy, luaAI, fullSight)
		local seenBy = { [TEAM] = "los" }
		local game = SimpleAISupport.load({
			teams = { [TEAM] = luaAI, [ENEMY] = "" },
			teamKeys = { [TEAM] = { simpleai_gift = "2" } }, -- of an earlier version
			modOptions = { simpleai_fullsight = fullSight },
			unitDefs = SimpleAISupport.BUILDER_DEFS,
			metalSpots = {},
			units = {
				[1] = { defID = COMMANDER, team = TEAM, x = 2000, z = 2000, commands = 1 },
				[50] = { defID = SOLAR, team = ENEMY, x = 2100, z = 2000, seenBy = seenBy },
				[51] = { defID = SOLAR, team = ENEMY, x = 2150, z = 2000, seenBy = seenBy },
			},
		})
		local ai = assert(game.ai)
		game.gadget:Initialize()
		if not luaAI then
			ai.AdoptTeam(TEAM)
		end
		ai.SimpleManualFireDefs[COMMANDER] = { 250, 1, true, nil, 0, 500 }
		local resources = game.resources[TEAM]
		resources.energy.stock, resources.metal.stock = energy, 0
		game.run(0, 299)
		assert.are.same({ energy, 0 }, { resources.energy.stock, resources.metal.stock })
		return #table.filterArray(game.orders, function(order)
			return order.cmdID == DGUN
		end)
	end

	for name, luaAI in pairs({ ["a real team"] = "SimpleAIHard", ["an adopted team"] = false }) do
		it("gives a commander no shot that it cannot pay for: " .. name, function()
			for _, fullSight in ipairs({ true, false }) do
				assert.are.equal(0, shotsWith(499, luaAI, fullSight))
				assert.is_true(shotsWith(500, luaAI, fullSight) > 0)
			end
		end)
	end
end)

describe("Scenarios with SimpleAI", function()
	-- The sections of the start script for one kind, such as "team", by number and with keys in lower case like in the engine.
	local function sections(script, kind)
		local found = {}
		for name, number, body in script:gmatch("%[(%a+)(%d+)%]%s*(%b{})") do
			if name:lower() == kind then
				local section = {}
				for key, value in body:gmatch("([%w_]+)%s*=%s*([^;]-)%s*;") do
					section[key:lower()] = value
				end
				found[tonumber(number)] = section
			end
		end
		return found
	end

	for number, count in pairs({ ["008"] = 1, ["015"] = 7, ["017"] = 5 }) do
		it("play every AI team with a SimpleAI that the game has, on teams of the script: " .. number, function()
			local listed = {}
			for _, luaAI in ipairs(VFS.Include("luaai.lua")) do
				listed[luaAI.name] = true
			end
			local script = VFS.Include("singleplayer/scenarios/scenario" .. number .. ".lua").startscript
			local teams, isAITeam = sections(script, "team"), {}
			for _, luaAI in pairs(sections(script, "ai")) do
				assert.is_true(listed[luaAI.shortname] and luaAI.shortname:find("^SimpleAI") ~= nil)
				isAITeam[tonumber(luaAI.team)] = teams[tonumber(luaAI.team)] ~= nil
			end
			assert.are.equal(count, table.count(isAITeam))
		end)
	end
end)
