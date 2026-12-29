-- luarules/simpleai/levels.lua: which level a team plays at, its cheats, and the names and scenarios that rely on both

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local PLAIN_NAMES = { "SimpleAI", "SimpleDefenderAI", "SimpleConstructorAI" }
local LEVEL_NAMES = { SimpleAIEasy = "easy", SimpleAIHard = "hard", SimpleCheaterAI = "hard" }

---@param luaAI string|false of team 1, next to a human team 0; false for an AI on a player's machine
---@param teamKey string?
---@param option string?
---@return SimpleAIContext ai
---@return table gadget
local function loadTeam(luaAI, teamKey, option)
	local game = SimpleAISupport.load({
		teams = { [0] = "", [1] = luaAI },
		teamKeys = { [1] = { simpleai_level = teamKey } },
		modOptions = { simpleai_level = option },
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
		assert.are.same({ easy = true, normal = true, hard = true, classic = true }, names)
	end)

	it("make fewer mistakes and want more constructors the higher they are", function()
		local rows = loadTeam("SimpleAI").LEVELS
		assert.is_true(rows.easy.slip > rows.normal.slip and rows.normal.slip > rows.hard.slip)
		assert.are.equal(0, rows.hard.slip)
		assert.is_true(rows.easy.builders < rows.normal.builders and rows.normal.builders < rows.hard.builders)
	end)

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
			assert.are.equal("classic", levelName(luaAI, "classic", "normal"), luaAI)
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
			teamKeys = { [0] = { simpleai_level = "hard" }, [2] = { simpleai_level = "classic" } },
		}).ai
		local names = {}
		for teamID, level in pairs(ai.levelOf) do
			names[teamID] = level.name
		end
		assert.are.same({ [1] = "normal", [2] = "classic", [3] = "easy" }, names)
	end)

	it("are hard for an adopted team, until it is released", function()
		local ai = loadTeam(false, "easy", "easy")
		ai.AdoptTeam(1)
		assert.are.equal("hard", ai.levelOf[1].name)
		ai.ReleaseTeam(1)
		assert.are.same({}, ai.levelOf)
		assert.are.same({}, ai.cheatsOf)
	end)
end)

describe("SimpleAI's names", function()
	local VARIANTS = { SimpleDefenderAI = "isDefenderAI", SimpleConstructorAI = "isConstructorAI" }

	it("all play, the ones with a level as plain SimpleAI", function()
		local names = { unpack(PLAIN_NAMES) }
		for luaAI in pairs(LEVEL_NAMES) do
			names[#names + 1] = luaAI
		end
		for _, luaAI in ipairs(names) do
			local ai, gadget = loadTeam(luaAI)
			assert.is_true(gadget:GetInfo().enabled, luaAI)
			assert.are.same({ 1 }, ai.SimpleAITeamIDs, luaAI)
			assert.are.equal(VARIANTS[luaAI] == "isDefenderAI", ai.isDefenderAI[1], luaAI)
			assert.are.equal(VARIANTS[luaAI] == "isConstructorAI", ai.isConstructorAI[1], luaAI)
		end
	end)

	it("are Lua AIs of the game, the one of the scenarios too", function()
		local listed = {}
		for _, luaAI in ipairs(VFS.Include("luaai.lua")) do
			listed[luaAI.name] = true
		end
		for _, name in ipairs({ "SimpleAI", "SimpleDefenderAI", "SimpleConstructorAI", "SimpleCheaterAI" }) do
			assert.is_true(listed[name], name)
		end
	end)
end)

describe("SimpleAI's cheats", function()
	local COMMANDER, TANK = 1, 2

	it("are all on for a SimpleAI team of any name", function()
		local all = { gift = true, dgunEnergy = true, seesAll = true }
		for _, luaAI in ipairs(PLAIN_NAMES) do
			assert.are.same(all, loadTeam(luaAI).cheatsOf[1], luaAI)
		end
		for luaAI in pairs(LEVEL_NAMES) do
			assert.are.same(all, loadTeam(luaAI, "classic").cheatsOf[1], luaAI)
		end
	end)

	it("leave an adopted team without free resources", function()
		local ai = loadTeam(false)
		ai.AdoptTeam(1)
		assert.are.same({ gift = false, dgunEnergy = false, seesAll = true }, ai.cheatsOf[1])
	end)

	-- Team 0 is a real SimpleAI team or an adopted one, with a tenth of its storage. Its commander, unit 1, stands next to
	-- the enemies 8 and 9.
	local function loadPoorTeam(isAdopted)
		local world = { given = {}, dgunned = {} }
		local units = { [1] = { COMMANDER, 0, 1000 }, [8] = { TANK, 2, 1100 }, [9] = { TANK, 2, 1150 } }
		local game = SimpleAISupport.load({
			teams = { [0] = isAdopted and "" or "SimpleAI" },
			singlePlayer = true,
			spring = {
				GetTeamResources = function()
					return 100, 1000
				end,
				SetTeamResource = function(_, resource, amount)
					world.given[resource] = amount
				end,
				GetUnitDefID = function(unitID)
					return units[unitID][1]
				end,
				GetUnitTeam = function(unitID)
					return units[unitID][2]
				end,
				GetUnitPosition = function(unitID)
					return units[unitID][3], 0, 1000
				end,
				GetUnitHealth = function()
					return 100, 100
				end,
				GetUnitNearestEnemy = function()
					return 8
				end,
				GetUnitsInCylinder = function()
					return { 1, 8, 9 }
				end,
				GetUnitCurrentCommand = function() end,
				GiveOrderToUnit = function(_, cmdID, target)
					if cmdID == 105 then
						world.dgunned[#world.dgunned + 1] = target
					end
				end,
			},
		})
		local ai = assert(game.ai)
		if isAdopted then
			ai.AdoptTeam(0)
		end
		ai.SimpleManualFireDefs[COMMANDER] = { 250, 1, true, nil, 0, 500 }
		world.ai, world.gadget = ai, game.gadget
		return world
	end

	for _, isAdopted in ipairs({ false, true }) do
		local team = isAdopted and "an adopted team" or "a real team"
		it("decide about free resources, whether it is adopted or not: " .. team, function()
			for _, isGifted in ipairs({ true, false }) do
				local world = loadPoorTeam(isAdopted)
				world.ai.cheatsOf[0] = { gift = isGifted, dgunEnergy = not isGifted, seesAll = false }
				world.gadget:GameFrame(0)
				assert.are.same(isGifted and { m = 250, e = 250 } or {}, world.given)
			end
		end)

		it("decide about free d-gun shots, whether it is adopted or not: " .. team, function()
			for _, isFree in ipairs({ true, false }) do
				local world = loadPoorTeam(isAdopted)
				world.ai.cheatsOf[0] = { gift = not isFree, dgunEnergy = isFree, seesAll = false }
				world.ai.CareForCommander(1, 0)
				assert.are.same(isFree and { e = 900 } or {}, world.given)
				assert.are.same(isFree and { 8, 9 } or {}, world.dgunned)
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

	for number, aiTeams in pairs({ ["008"] = 1, ["015"] = 7, ["017"] = 5 }) do
		it("play every AI team with the cheating one at the classic level, scenario " .. number, function()
			local script = VFS.Include("singleplayer/scenarios/scenario" .. number .. ".lua").startscript
			local teams, isAITeam, count = sections(script, "team"), {}, 0
			for _, luaAI in pairs(sections(script, "ai")) do
				assert.are.equal("SimpleCheaterAI", luaAI.shortname)
				isAITeam[tonumber(luaAI.team)] = true
			end
			for teamID, team in pairs(teams) do
				count = count + (isAITeam[teamID] and 1 or 0)
				assert.are.equal(isAITeam[teamID] and "classic" or nil, team.simpleai_level, "team " .. teamID)
			end
			assert.are.equal(aiTeams, count)
		end)
	end
end)
