-- Loads luarules/gadgets/ai_simpleai.lua with the files of luarules/simpleai/ into a world without units, and gives
-- the specs its table `ai`.
--
--   local game = SimpleAISupport.load({ teams = { [0] = "SimpleAI" } })
--   game.ai.AnswerAirAttack(0, 1)
--
-- `ai` accepts only the names that luarules/simpleai/context.lua declares, for reading and for writing. Reading a function
-- before its file has loaded is an error too: a local would keep the nil.

local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local GADGET = "luarules/gadgets/ai_simpleai.lua"
local FOLDER = "luarules/simpleai/"
local CONTEXT = FOLDER .. "context.lua"
local GAIA_TEAM = 9

local SimpleAISupport = { GADGET = GADGET, FOLDER = FOLDER } ---@type table<string, any>

---@return table<string, boolean> declared names of the `---@field` lines
---@return table<string, boolean> functions those of them that are functions
local function annotatedNames()
	local names, functions = {}, {}
	for line in io.lines(CONTEXT) do
		local field, fieldType = line:match("^%s*%-%-%-@field ([%w_]+) (%w+)")
		if field then
			names[field] = true
			functions[field] = fieldType == "fun" or nil
		end
	end
	assert(next(functions), CONTEXT)
	return names, functions
end

---The fields that context.lua gives the table are declared; a function needs its `---@field` line as well.
local function onlyDeclared(ai)
	local declared, functions = annotatedNames()
	for name, value in pairs(ai) do
		assert(type(value) ~= "function" or functions[name], name .. " has no @field line in " .. CONTEXT)
		declared[name] = true
	end
	local function check(name)
		if not declared[name] then
			error(("%s does not declare ai.%s"):format(CONTEXT, tostring(name)), 3)
		end
	end
	return setmetatable(ai, {
		__index = function(_, name)
			check(name)
			if functions[name] then
				error(("ai.%s is read before the file that defines it has loaded"):format(name), 2)
			end
		end,
		__newindex = function(_, name, value)
			check(name)
			rawset(ai, name, value)
		end,
	})
end

-- The world of the army specs: units that each side sees, has on radar or does not see at all ---------------------------
--
--   local game = SimpleAISupport.load({
--     teams = { [0] = "SimpleAI", [1] = "" },
--     modOptions = { simpleai_fullsight = true },    -- or seesAll = { [0] = true } for this team alone
--     unitDefs = SimpleAISupport.UNIT_DEFS,
--     units = { [7] = { defID = SimpleAISupport.TURRET, team = 1, x = 3000, z = 3000, seenBy = { [0] = "los" } } },
--   })
--   game.run(0, 14)
--   game.units[7].seenBy[0] = "dot"
--
-- Reads inside CallAsTeam know only what that team sees, as in the engine, and orders there are an error. Outside of it,
-- reading a unit that no team of SimpleAI owns or has in sight is an error, unless one of the teams may see all.

---A unit def with the fields that defs.lua reads, for unit types of a spec's own.
function SimpleAISupport.unitDef(name, fields)
	local def = {
		name = name,
		xsize = 4,
		zsize = 4,
		customParams = {},
		modCategories = { notsub = true },
		weapons = {},
		buildOptions = {},
		transportCapacity = 0,
		metalStorage = 0,
		energyStorage = 0,
		extractsMetal = 0,
		energyMake = 0,
		energyUpkeep = 0,
		energyCost = 0,
		radarDistance = 0,
		windGenerator = 0,
		tidalGenerator = 0,
		maxWeaponRange = 0,
		buildDistance = 128,
		minWaterDepth = -10e6,
		maxWaterDepth = 20,
		metalCost = 100,
		speed = 0,
		health = 1000,
	}
	for key, value in pairs(fields) do
		def[key] = value
	end
	def.canMove = def.speed > 0
	def.isImmobile = def.speed == 0
	def.maxWeaponRange = fields.maxWeaponRange or #def.weapons > 0 and 300 or 0
	return def
end

local GUN = { { weaponDef = 1 } }
local AA = { unitgroup = "aa" }
local HOVERS = { hover = true, notsub = true }
local TYPES = {
	{ "COMMANDER", { speed = 40, metalCost = 2700, isBuilder = true, buildOptions = { 6 }, weapons = GUN } },
	{ "CONSTRUCTOR", { speed = 40, metalCost = 110, isBuilder = true, buildOptions = { 6 } } },
	{ "TANK", { speed = 60, metalCost = 200, weapons = GUN } },
	{ "SCOUT", { speed = 120, metalCost = 30, weapons = GUN } },
	{ "MEDIC", { speed = 60, metalCost = 120 } }, -- unarmed
	{ "FACTORY", { isBuilding = true, isFactory = true, metalCost = 600, buildOptions = { 2, 3, 4 } } },
	{ "MEX", { isBuilding = true, metalCost = 50, extractsMetal = 0.001 } },
	{ "TURRET", { isBuilding = true, metalCost = 100, weapons = GUN } },
	{ "AA_TURRET", { isBuilding = true, metalCost = 80, weapons = GUN, customParams = AA } },
	{ "SHIP", { speed = 60, metalCost = 300, minWaterDepth = 10, maxWaterDepth = 10e6, weapons = GUN } },
	{ "HOVER", { speed = 80, metalCost = 150, maxWaterDepth = 0, modCategories = HOVERS, weapons = GUN } },
	{ "PLANE", { speed = 200, metalCost = 90, canFly = true, weapons = GUN } },
	{ "WALL", { isBuilding = true, metalCost = 10, customParams = { objectify = true } } },
}
TYPES[1][2].customParams = { iscommander = true }
SimpleAISupport.UNIT_DEFS = {}
for unitDefID, entry in ipairs(TYPES) do
	SimpleAISupport[entry[1]] = unitDefID
	SimpleAISupport.UNIT_DEFS[unitDefID] = SimpleAISupport.unitDef(entry[1]:lower(), entry[2])
end
local WEAPON_DEFS = { { range = 300, reload = 1, interceptor = 0, stockpile = false } }

---@class SimpleAISpecWorldUnit
---@field defID integer
---@field team integer
---@field x number
---@field z number
---@field y number? 0 by default
---@field seenBy table<integer, "los"|"radar"|"dot">? allyTeamID -> in sight, on radar, on radar without its type
---@field knownBy table<integer, true?>? allyTeamID -> it was in sight before, bit 4 of the los state
---@field neutral boolean?
---@field isBeingBuilt boolean?
---@field dead boolean? in its death animation
---@field commands integer? orders in its queue; each order given adds one, a stop clears them
---@field attacker integer?
---@field queue integer? of a factory
---@field isWorking boolean? builds, repairs or reclaims
---@field repairs integer? unitID of what the engine lets it repair before it goes on with its order

---Functions of Spring that answer from setup and from game, whose fields the specs change while they run.
local function worldFunctions(setup, game, allyTeamOf)
	local function sees(unit, allyTeamID)
		return allyTeamOf(unit.team) == allyTeamID and "los" or (unit.seenBy and unit.seenBy[allyTeamID])
	end

	-- A side that saw a unit before may ask for its type again, and for all of a building, which it still sees as a ghost.
	-- The commanders of every side are counted, but SimpleAI uses the number of its own.
	local function mayBeKnown(unit, name)
		if name == "GetUnitIsDead" and setup.unitDefs[unit.defID].customParams.iscommander then
			return true
		end
		local isGhost = name == "GetUnitDefID" or setup.unitDefs[unit.defID].isImmobile
		for _, teamID in ipairs(game.ai.SimpleAITeamIDs) do
			local allyTeamID = allyTeamOf(teamID)
			if game.ai.seesAll[teamID] or sees(unit, allyTeamID) == "los" then
				return true
			elseif isGhost and unit.knownBy and unit.knownBy[allyTeamID] then
				return true
			end
		end
		return false
	end

	-- answer gets the unit and how the reading team sees it. It is not asked about a unit that the team does not see.
	local function reader(name, answer)
		return function(unitID, ...)
			assert(type(unitID) == "number", "asked about no unit")
			local unit = game.units[unitID]
			if not unit then
				return nil
			end
			if game.readTeam then
				local sight = sees(unit, allyTeamOf(game.readTeam))
				if sight then
					return answer(unit, sight, ...)
				end
				return nil
			end
			if unitID ~= game.calledFor and not mayBeKnown(unit, name) then
				error(("%s of the unseen enemy %d outside of Look"):format(name, unitID), 2)
			end
			return answer(unit, "los", ...)
		end
	end

	-- Lists are allowed outside of Look, but inside they lack what the team does not see.
	local function unitsWhere(test)
		local unitIDs = {}
		for unitID, unit in pairs(game.units) do
			if test(unit) and (not game.readTeam or sees(unit, allyTeamOf(game.readTeam))) then
				unitIDs[#unitIDs + 1] = unitID
			end
		end
		table.sort(unitIDs)
		return unitIDs
	end

	local function isWanted(unit, allegiance)
		if allegiance == -4 then
			return not game.readTeam or allyTeamOf(unit.team) ~= allyTeamOf(game.readTeam)
		end
		return not allegiance or allegiance == -1 or unit.team == allegiance
	end

	local function unitsByDefs(teamID, defs)
		defs = type(defs) == "table" and defs or { defs }
		return unitsWhere(function(unit)
			return unit.team == teamID and table.contains(defs, unit.defID)
		end)
	end

	local functions = {
		GetGameFrame = function()
			return game.frame
		end,
		GetUnitDefID = reader("GetUnitDefID", function(unit, sight)
			return sight ~= "dot" and unit.defID or nil
		end),
		GetUnitPosition = reader("GetUnitPosition", function(unit)
			return unit.x, unit.y or 0, unit.z
		end),
		GetUnitTeam = reader("GetUnitTeam", function(unit)
			return unit.team
		end),
		GetUnitAllyTeam = reader("GetUnitAllyTeam", function(unit)
			return allyTeamOf(unit.team)
		end),
		GetUnitNeutral = reader("GetUnitNeutral", function(unit)
			return unit.neutral or false
		end),
		GetUnitIsDead = reader("GetUnitIsDead", function(unit)
			return unit.dead or false
		end),
		GetUnitHealth = reader("GetUnitHealth", function(_, sight)
			if sight == "los" then
				return 100, 100
			end
		end),
		GetUnitIsBeingBuilt = reader("GetUnitIsBeingBuilt", function(unit, sight)
			if sight == "los" then
				return unit.isBeingBuilt or false, unit.isBeingBuilt and 0.5 or 1
			end
		end),
		GetUnitCommandCount = reader("GetUnitCommandCount", function(unit)
			return unit.commands or 0
		end),
		-- As in the engine: nothing inside of Look when the attacker is neither in sight nor on radar.
		GetUnitLastAttacker = reader("GetUnitLastAttacker", function(unit)
			local attacker = game.units[unit.attacker]
			if attacker and game.readTeam then
				return sees(attacker, allyTeamOf(game.readTeam)) and unit.attacker
			end
			assert(not attacker or game.ai.seesAll[unit.team], "the last attacker outside of Look")
			return attacker and unit.attacker
		end),
		GetFactoryCommandCount = reader("GetFactoryCommandCount", function(unit)
			return unit.queue or 0
		end),
		IsUnitInLos = function(unitID, allyTeamID)
			local unit = game.units[unitID]
			return unit and sees(unit, allyTeamID) == "los"
		end,
		-- Bits: 1 sight, 2 radar, 4 seen before, 8 contact kept. Inside of Look bit 4 needs bit 8.
		GetUnitLosState = function(unitID, allyTeamID, raw)
			assert(raw, "only the raw state is stubbed")
			local unit = game.units[unitID]
			if not unit then
				return nil
			end
			local sight = sees(unit, allyTeamID)
			local bits = sight == "los" and 15 or sight == "radar" and 14 or sight == "dot" and 2 or 0
			local isKnown = unit.knownBy and unit.knownBy[allyTeamID]
			return bits + (isKnown and bits < 4 and not game.readTeam and 4 or 0)
		end,
		IsPosInLos = function(x, _, z, allyTeamID)
			assert(not game.readTeam, "IsPosInLos belongs outside of Look")
			game.sightQueries = game.sightQueries + 1
			for _, circle in ipairs(game.sight[allyTeamID] or {}) do
				if (circle.x - x) ^ 2 + (circle.z - z) ^ 2 <= circle.radius ^ 2 then
					return true
				end
			end
			return false
		end,
		GetTeamUnits = function(teamID)
			return unitsWhere(function(unit)
				return unit.team == teamID
			end)
		end,
		GetAllUnits = function()
			return unitsWhere(function()
				return true
			end)
		end,
		GetTeamUnitsByDefs = unitsByDefs,
		GetTeamUnitDefCount = function(teamID, unitDefID)
			return #unitsByDefs(teamID, unitDefID)
		end,
		GetUnitsInCylinder = function(x, z, radius, allegiance)
			return unitsWhere(function(unit)
				return isWanted(unit, allegiance) and (unit.x - x) ^ 2 + (unit.z - z) ^ 2 <= radius ^ 2
			end)
		end,
		GetUnitsInRectangle = function(x1, z1, x2, z2, allegiance)
			return unitsWhere(function(unit)
				local isInside = unit.x >= x1 and unit.x <= x2 and unit.z >= z1 and unit.z <= z2
				return isInside and isWanted(unit, allegiance)
			end)
		end,
		GetUnitNearestEnemy = function(unitID, range, useLOS)
			local own = assert(game.units[unitID], "asked about a unit that is gone")
			local allyTeamID = allyTeamOf(own.team)
			assert(useLOS or game.ai.seesAll[own.team], "a team looks for enemies that it does not see")
			local nearest, nearestDistSq = nil, range ^ 2
			for otherID, unit in pairs(game.units) do
				local distSq = (unit.x - own.x) ^ 2 + (unit.z - own.z) ^ 2
				local isEnemy = allyTeamOf(unit.team) ~= allyTeamID and not unit.neutral
				if isEnemy and distSq <= nearestDistSq and (not useLOS or sees(unit, allyTeamID)) then
					nearest, nearestDistSq = otherID, distSq
				end
			end
			return nearest
		end,
		-- setup.groundHeight is a number or a function of x and z.
		GetGroundHeight = function(x, z)
			local height = setup.groundHeight or 50
			return type(height) == "function" and height(x, z) or height
		end,
		GetMapStartPositions = function()
			assert(not game.gadget, "reads the map file, which is only fast enough while the files load")
			return setup.mapStartPositions or {}
		end,
		GetTeamStartPosition = function(teamID)
			local position = setup.startPositions and setup.startPositions[teamID]
			for _, playedID in ipairs(game.ai and game.ai.SimpleAITeamIDs or {}) do
				if allyTeamOf(playedID) == allyTeamOf(teamID) then
					return position and position.x or 100, 0, position and position.z or 100, true
				end
			end
			error("no SimpleAI team may know where the enemy team " .. teamID .. " started", 2)
		end,
		GiveOrderToUnit = function(unitID, cmdID, params, options)
			assert(not game.readTeam, "an order inside of Look")
			local unit = assert(game.units[unitID], "an order for a unit that is gone")
			params = type(params) == "table" and { unpack(params) } or { params }
			local order = { unitID = unitID, cmdID = cmdID, params = params, options = options, frame = game.frame }
			game.orders[#game.orders + 1] = order
			unit.commands = cmdID ~= 0 and (unit.commands or 0) + 1 or 0
		end,
	}

	local function callAsTeam(rights, fn, ...)
		assert(type(rights) == "table" and rights.read and not next(rights, "read"), "only the right to read")
		assert(not game.readTeam, "Look inside of Look")
		game.lookCount = game.lookCount + 1
		game.readTeam = rights.read
		local results = { pcall(fn, ...) }
		game.readTeam = nil
		if not results[1] then
			error(results[2], 0)
		end
		return unpack(results, 2, table.maxn(results))
	end
	return functions, callAsTeam
end

-- End of that world -----------------------------------------------------------------------------------------------------

-- The world of the builder specs: the one above, in which teams also have resources and builders can place buildings ----
--
--   local game = SimpleAISupport.load({
--     teams = { [0] = "SimpleAI", [1] = "" },
--     unitDefs = SimpleAISupport.BUILDER_DEFS,
--     metalSpots = { { x = 1200, y = 50, z = 1000 } },
--     units = { [1] = { defID = SimpleAISupport.CONSTRUCTOR, team = 0, x = 1000, z = 1000 } },
--   })
--   game.gadget:Initialize()
--   game.resources[0].energy.stock = 100
--   game.run(0, 14)                                -- orders of the builder: game.orders
--   game.add(2, { defID = ..., team = 0, x = 1200, z = 1000 }, 1)    -- builder 1 starts it
--   game.units[1].commands = 0                     -- builder 1 is done
--   game.remove(1, 1)                              -- team 1 kills it

SimpleAISupport.WEAPONS = { GUN = GUN } -- lists for the field weapons of a unit def
for name, fields in pairs({
	SILO = { range = 2000, stockpile = true },
	INTERCEPTOR = { range = 2000, interceptor = 1 },
	SHIELD = { range = 10 },
	LONG_CANNON = { range = 4650 },
}) do
	local weaponDef = { reload = 1, interceptor = 0, stockpile = false }
	for key, value in pairs(fields) do
		weaponDef[key] = value
	end
	WEAPON_DEFS[#WEAPON_DEFS + 1] = weaponDef
	SimpleAISupport.WEAPONS[name] = { { weaponDef = #WEAPON_DEFS } }
end
for _, weaponDef in ipairs(WEAPON_DEFS) do
	weaponDef.damages, weaponDef.customParams = { [0] = 100 }, {}
end

local EVERY_BUILDING = {}
SimpleAISupport.BUILDER_DEFS = table.shallowCopy(SimpleAISupport.UNIT_DEFS)
for i, entry in ipairs({
	{ "SECOND_FACTORY", { isFactory = true, metalCost = 700, buildOptions = { 2, 3 } } },
	{ "SOLAR", { metalCost = 155, energyUpkeep = -20, customParams = { solar = true } } },
	{ "ADVANCED_SOLAR", { metalCost = 350, energyCost = 5000, energyMake = 80 } },
	{ "WIND", { metalCost = 40, energyCost = 175, windGenerator = 25 } },
	{ "CONVERTER", { metalCost = 1, energyCost = 1150, customParams = { energyconv_capacity = 70 } } },
	{ "NANO_TURRET", { metalCost = 210, energyCost = 3200, isBuilder = true, customParams = { isnanoturret = true } } },
	{ "RADAR", { metalCost = 60, energyCost = 630, radarDistance = 2100 } },
	{ "HEAVY_TURRET", { metalCost = 400, weapons = GUN } },
	{ "SILO", { metalCost = 500, weapons = SimpleAISupport.WEAPONS.SILO } },
	{ "ARMED_MEX", { metalCost = 200, extractsMetal = 0.001, weapons = GUN } },
	{ "ADVANCED_MEX", { metalCost = 620, extractsMetal = 0.004 } },
}) do
	local unitDefID, name = #TYPES + i, entry[1] --[[@as string]]
	SimpleAISupport[name] = unitDefID
	SimpleAISupport.BUILDER_DEFS[unitDefID] = SimpleAISupport.unitDef(name:lower(), entry[2])
	SimpleAISupport.BUILDER_DEFS[unitDefID].isBuilding = name ~= "NANO_TURRET"
	EVERY_BUILDING[i] = unitDefID
end
SimpleAISupport.BUILDER_DEFS[SimpleAISupport.CONVERTER].customParams.energyconv_efficiency = 0.01
-- ADVANCED_MEX is for constructors of a spec's own.
EVERY_BUILDING[#EVERY_BUILDING] = nil
for _, name in ipairs({ "FACTORY", "MEX", "TURRET", "AA_TURRET" }) do
	EVERY_BUILDING[#EVERY_BUILDING + 1] = SimpleAISupport[name]
end
for _, unitDefID in ipairs({ SimpleAISupport.COMMANDER, SimpleAISupport.CONSTRUCTOR }) do
	local def = table.shallowCopy(SimpleAISupport.BUILDER_DEFS[unitDefID])
	def.buildOptions = EVERY_BUILDING
	SimpleAISupport.BUILDER_DEFS[unitDefID] = def
end

---Adds what the builder specs read and change to the game, and returns more functions of Spring.
local function builderFunctions(setup, game, allyTeamOf)
	game.blockedDefs, game.deadTeams = {}, {}
	game.resources = setmetatable({}, {
		__index = function(resources, teamID)
			resources[teamID] = {
				metal = { stock = 500, storage = 1000, income = setup.income or 0, spent = 0 },
				energy = { stock = 500, storage = 1000, income = 30, spent = 0 },
			}
			return resources[teamID]
		end,
	})

	-- These two tell of units that nobody sees, too, so what is kept about the place of one may be dropped.
	local function callFor(name, unitID, unit)
		game.calledFor = unitID
		game.gadget[name](game.gadget, unitID, unit.defID, unit.team)
		game.calledFor = nil
	end

	function game.add(unitID, unit, builderID)
		game.units[unitID] = unit
		callFor("MetaUnitAdded", unitID, unit)
		game.gadget:UnitCreated(unitID, unit.defID, unit.team, builderID)
	end

	-- By an enemy when attackerTeam is one. The unit can still be read in both callins, as in the engine.
	function game.remove(unitID, attackerTeam, attackerID)
		local unit, attacker = game.units[unitID], game.units[attackerID]
		callFor("MetaUnitRemoved", unitID, unit)
		game.gadget:UnitDestroyed(unitID, unit.defID, unit.team, attackerID, attacker and attacker.defID, attackerTeam)
		game.units[unitID] = nil
	end

	local function lastOrder(unitID)
		for i = #game.orders, 1, -1 do
			if game.orders[i].unitID == unitID then
				return game.orders[i]
			end
		end
	end

	-- A team has nothing but what it earns, so in every spec a gift is an error.
	local function noGift()
		error("free resources for a team", 2)
	end

	return {
		SetTeamResource = noGift,
		AddTeamResource = noGift,
		-- The stock stays as it is, so all that comes in is spent.
		GetTeamResources = function(teamID, resource)
			local entry = game.resources[teamID][resource]
			return entry.stock, entry.storage, 0, entry.income, 0
		end,
		GetTeamResourceStats = function(teamID, resource)
			local entry = game.resources[teamID][resource]
			return entry.spent + entry.income * game.frame / 30, 0, 0, 0, 0
		end,
		-- setup.incomeMultiplier by teamID, the bonus of the lobby: 1 = none.
		GetTeamInfo = function(teamID, getTeamKeys)
			local isAI, isDead = setup.teams[teamID] == false, game.deadTeams[teamID] or false
			local bonus = setup.incomeMultiplier and setup.incomeMultiplier[teamID] or 1
			if getTeamKeys == false then
				return teamID, 0, isDead, isAI, "", allyTeamOf(teamID), bonus
			end
			local teamKeys = setup.teamKeys and setup.teamKeys[teamID] or {}
			return teamID, 0, isDead, isAI, "", allyTeamOf(teamID), bonus, teamKeys
		end,
		-- setup.isBlockedAt(unitDefID, x, z): nothing fits there.
		TestBuildOrder = function(unitDefID, x, _, z)
			if setup.isBlockedAt and setup.isBlockedAt(unitDefID, x, z) then
				return 0
			end
			for _, unit in pairs(game.units) do
				local canMove = setup.unitDefs[unit.defID].canMove
				if canMove and math.abs(unit.x - x) < 32 and math.abs(unit.z - z) < 32 then
					return 1
				end
			end
			return 2
		end,
		GetUnitCurrentCommand = function(unitID, index)
			local unit = game.units[unitID]
			local order = (unit.commands or 0) > 0 and lastOrder(unitID)
			if order and unit.repairs and index ~= -1 then
				return game.env.CMD.REPAIR, 0, 1, unit.repairs
			elseif order then
				return order.cmdID, order.options, 1, unpack(order.params)
			end
		end,
		GetUnitWorkerTask = function(unitID)
			if game.units[unitID].isWorking then
				return game.env.CMD.REPAIR, 1
			end
		end,
		GetUnitIsStunned = function(unitID)
			return game.units[unitID].isBeingBuilt or false
		end,
		GetGroundInfo = function()
			return 0, "metal", 1
		end,
		GetGameRulesParam = function() end,
	}
end

-- End of that world -----------------------------------------------------------------------------------------------------

---@class SimpleAISpecSetup
---@field incomeMultiplier table<integer, number>? by teamID, 1 by default
---@field windMax number? 20 by default; the least wind is 0
---@field isBlockedAt (fun(unitDefID: integer, x: number, z: number): boolean)?
---@field allyTeams table<integer, integer>? teamID -> allyTeamID, the teamID by default
---@field seesAll table<integer, boolean>? teamID -> instead of what the mod option says, also at an adoption
---@field dials table<string, number>? instead of those of every team's level, for values that no level has
---@field afterFile table<string, fun(ai: SimpleAIContext)>? "targets.lua" -> runs when it has loaded, to replace its functions
---@field unitDefs table<integer, table>? SimpleAISupport.UNIT_DEFS or a spec's own
---@field units table<integer, SimpleAISpecWorldUnit>?
---@field sight table<integer, { x: number, z: number, radius: number }[]>? allyTeamID -> circles in which it sees the ground
---@field groundHeight number|fun(x: number, z: number): number? 50 by default
---@field income number? metal per second of every team
---@field startBoxes table<integer, { x: number, z: number }>? allyTeamID -> centre; sides without one have no box
---@field startPositions table<integer, { x: number, z: number }>? teamID -> place, readable for the sides of SimpleAI only
---@field mapStartPositions table<integer, { [1]: number, [2]: number, [3]: number }>? x, y, z
---@field metalSpots { x: number, y: number, z: number }[]|false|nil false on a metal map
---@field mapSize number? 8192 by default
---@field random (fun(low: integer, high: integer): integer)?
---@field teams table<integer, string|false> teamID -> its Lua AI, "" for a human, false for an AI on a player's machine
---@field singlePlayer boolean?
---@field unsynced boolean?
---@field teamKeys table<integer, table<string, string>>? teamID -> keys of its start script section, unknown to the engine
---@field modOptions table<string, string|boolean>?
---@field spring table<string, function>? more functions of Spring, which SimpleAI takes into locals when it loads

---@class SimpleAISpecGame
---@field gadget table
---@field returned any by the gadget file
---@field ai SimpleAIContext? nil when context.lua was not loaded
---@field files string[] those of luarules/simpleai/ in the order they were loaded
---@field env table
---@field units table<integer, SimpleAISpecWorldUnit> those of the setup; specs add, change and remove them
---@field sight table<integer, { x: number, z: number, radius: number }[]>
---@field orders { unitID: integer, cmdID: integer, params: number[], options: any, frame: integer }[]
---@field frame integer
---@field readTeam integer? the team whose rights a read has at the moment
---@field calledFor integer? the unit of a running MetaUnitAdded or MetaUnitRemoved
---@field lookCount integer calls of CallAsTeam
---@field sightQueries integer calls of IsPosInLos
---@field run fun(first: integer, last: integer) GameFrame of these frames
---@field resources table<integer, table<string, { stock: number, storage: number, income: number, spent: number }>> teamID -> "metal" or "energy"
---@field blockedDefs table<integer, true?> unitDefIDs that GG.BuildBlocking refuses
---@field deadTeams table<integer, true?>
---@field add fun(unitID: integer, unit: SimpleAISpecWorldUnit, builderID: integer?)
---@field remove fun(unitID: integer, attackerTeam: integer?, attackerID: integer?)

---Runs the main chunk of the gadget, without Initialize.
---@param setup SimpleAISpecSetup
---@return SimpleAISpecGame
function SimpleAISupport.load(setup)
	local game = { files = {}, units = setup.units or {}, sight = setup.sight or {}, orders = {} }
	game.frame, game.lookCount, game.sightQueries = 0, 0, 0
	function game.run(first, last)
		for frame = first, last do
			game.frame = frame
			game.gadget:GameFrame(frame)
		end
	end
	local function nothing() end
	local function allyTeamOf(teamID)
		return setup.allyTeams and setup.allyTeams[teamID] or teamID
	end
	local world, callAsTeam = worldFunctions(setup, game, allyTeamOf)
	local economy = builderFunctions(setup, game, allyTeamOf)
	local env = SpecEnv.new({
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return not setup.unsynced
			end,
			UpdateCallIn = nothing,
			RemoveCallIn = nothing,
			AddChatAction = nothing,
		},
		BAR = {
			Utilities = {
				Gametype = {
					IsSinglePlayer = function()
						return setup.singlePlayer or false
					end,
				},
			},
		},
		CallAsTeam = callAsTeam,
		includes = {
			["luarules/gadgets/include/startbox_utilities.lua"] = {
				HasStartbox = function(allyTeamID)
					return setup.startBoxes ~= nil and setup.startBoxes[allyTeamID] ~= nil
				end,
				-- Without a box the middle of the map, as in the game.
				GetCenter = function(allyTeamID)
					local box = setup.startBoxes and setup.startBoxes[allyTeamID]
					local middle = (setup.mapSize or 8192) / 2
					return box and box.x or middle, box and box.z or middle
				end,
			},
		},
		GG = {
			BuildBlocking = {
				IsUnitBlocked = function(unitDefID)
					return game.blockedDefs[unitDefID] or false
				end,
			},
			resource_spot_finder = setup.metalSpots ~= nil and { metalSpotsList = setup.metalSpots } or nil,
			teamStartPoints = setmetatable({}, {
				__index = function(_, teamID)
					world.GetTeamStartPosition(teamID) -- an error for an enemy team
				end,
			}),
		},
		UnitDefs = setup.unitDefs or {},
		WeaponDefs = WEAPON_DEFS,
		CMD = {
			STOP = 0,
			MOVE = 10,
			FIGHT = 16,
			ATTACK = 20,
			GUARD = 25,
			REPAIR = 40,
			RECLAIM = 90,
			DGUN = 105,
			OPT_ALT = 128,
			OPT_CTRL = 64,
			OPT_SHIFT = 32,
		},
		Game = {
			windMin = 0,
			windMax = setup.windMax or 20,
			tidal = 10,
			mapSizeX = setup.mapSize or 8192,
			mapSizeZ = setup.mapSize or 8192,
		},
		math = {
			random = setup.random or math.random,
			clamp = function(value, low, high)
				return math.min(math.max(value, low), high)
			end,
			-- The real one needs a function of the engine.
			distance2d = function(x1, z1, x2, z2)
				return math.sqrt((x1 - x2) ^ 2 + (z1 - z2) ^ 2)
			end,
		},
		tracy = { ZoneBeginN = nothing, ZoneEnd = nothing },
		Spring = {
			GetTeamList = function(allyTeamID)
				local teams = (not allyTeamID or allyTeamID == GAIA_TEAM) and { GAIA_TEAM } or {}
				for teamID in pairs(setup.teams) do
					if not allyTeamID or allyTeamOf(teamID) == allyTeamID then
						teams[#teams + 1] = teamID
					end
				end
				return teams
			end,
			GetGaiaTeamID = function()
				return GAIA_TEAM
			end,
			GetTeamLuaAI = function(teamID)
				return setup.teams[teamID] or ""
			end,
			GetAllyTeamList = function()
				local allyTeams = { GAIA_TEAM }
				for teamID in pairs(setup.teams) do
					if not table.contains(allyTeams, allyTeamOf(teamID)) then
						allyTeams[#allyTeams + 1] = allyTeamOf(teamID)
					end
				end
				table.sort(allyTeams)
				return allyTeams
			end,
			GetTeamAllyTeamID = allyTeamOf,
			GetModOptions = function()
				return setup.modOptions or {}
			end,
			GetGroundExtremes = function()
				return 0, 100, 0, 100
			end,
		},
	})
	for _, functions in ipairs({ world, economy, setup.spring or {} }) do
		for name, func in pairs(functions) do
			env.Spring[name] = func
		end
	end
	local afterFile = setup.afterFile or {}
	-- What SetLevel gives is replaced before any other file reads it.
	local function changeLevels(ai)
		local SetLevel = ai.SetLevel
		function ai.SetLevel(teamID)
			SetLevel(teamID)
			if setup.seesAll and setup.seesAll[teamID] ~= nil then
				ai.seesAll[teamID] = setup.seesAll[teamID]
			end
			if setup.dials then
				ai.levelOf[teamID] = table.merge(ai.levelOf[teamID], setup.dials)
			end
		end
		for _, teamID in ipairs(ai.SimpleAITeamIDs) do
			ai.SetLevel(teamID)
		end
	end
	local include = env.VFS.Include
	env.VFS.Include = function(path, ...)
		local value = include(path, ...)
		if path:sub(1, #FOLDER) == FOLDER then
			game.files[#game.files + 1] = path:sub(#FOLDER + 1)
		end
		local file = path:sub(1, #FOLDER) == FOLDER and path:sub(#FOLDER + 1)
		if file and path ~= CONTEXT then
			return function(ai)
				value(ai)
				if file == "levels.lua" then
					changeLevels(ai)
				end
				if afterFile[file] then
					afterFile[file](ai)
				end
			end
		elseif not file then
			return value
		end
		return function(...)
			game.ai = onlyDeclared(value(...))
			return game.ai
		end
	end
	game.env = env
	game.returned = SpecEnv.include(env, GADGET)
	game.gadget = env.gadget
	---@cast game SimpleAISpecGame
	return game
end

return SimpleAISupport
