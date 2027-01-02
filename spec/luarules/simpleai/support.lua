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

local WEAPON_DEFS = {} ---@type table<string, any>[]

---An entry for the field weapons of a unit def, with a weapon def of its own: SimpleAISupport.weapon({ range = 900 }).
---@param fields table<string, any>? of the weapon def; damage is a short form of damages
---@param onlyTargets table<string, true>? the categories that it hits, all by default
function SimpleAISupport.weapon(fields, onlyTargets)
	local weaponDef = {
		name = "weapon" .. #WEAPON_DEFS + 1,
		type = "LaserCannon",
		range = 300,
		reload = 1,
		salvoSize = 1,
		projectiles = 1,
		interceptor = 0,
		stockpile = false,
		manualFire = false,
		paralyzer = false,
		waterWeapon = false,
		metalCost = 0,
		energyCost = 0,
		damageAreaOfEffect = 0,
		damages = { [0] = 100 },
		customParams = {},
	}
	for key, value in pairs(fields or {}) do
		weaponDef[key] = value
	end
	weaponDef.damages = weaponDef.damage and { [0] = weaponDef.damage } or weaponDef.damages
	WEAPON_DEFS[#WEAPON_DEFS + 1] = weaponDef
	return { weaponDef = #WEAPON_DEFS, onlyTargets = onlyTargets or { all = true } }
end

local GUN = { SimpleAISupport.weapon() }
local gunsByRange = { [300] = GUN } ---@type table<number, table[]>

local function gunOfRange(range)
	gunsByRange[range] = gunsByRange[range] or { SimpleAISupport.weapon({ range = range }) }
	return gunsByRange[range]
end

---A unit def with the fields that defs.lua reads, for unit types of a spec's own. With a maxWeaponRange its GUN has that range.
---An armed type gets a health for which the root of its health and the damage per second of one GUN is 1.58 times its
---strength by cost: twice the cost up to 450, or a third of it, for one that cannot move, else the cost.
---One that moves on the ground gets a moveDef when it has none: of a ship with the least depth that it needs, of all others
---with the most in which they can stand, 20 for those on land.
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
		radarDistanceJam = 0,
		windGenerator = 0,
		tidalGenerator = 0,
		maxWeaponRange = 0,
		buildDistance = 128,
		reclaimSpeed = 0,
		minWaterDepth = -10e6,
		maxWaterDepth = 20,
		metalCost = 100,
		speed = 0,
		health = 1000,
		deathExplosion = "noweapon",
	}
	for key, value in pairs(fields) do
		def[key] = value
	end
	def.canMove = def.speed > 0
	def.isImmobile = def.speed == 0
	if def.canMove and not def.canFly and not def.moveDef then
		local isShip = def.minWaterDepth > 0
		def.moveDef = { depth = isShip and def.minWaterDepth or def.modCategories.hover and 1e6 or 20 }
	end
	def.maxWeaponRange = fields.maxWeaponRange or #def.weapons > 0 and 300 or 0
	if #def.weapons > 0 then
		local cost, isGun = def.metalCost, def.weapons[1].weaponDef == GUN[1].weaponDef
		def.weapons = isGun and #def.weapons == 1 and gunOfRange(def.maxWeaponRange) or def.weapons
		local strength = def.isImmobile and math.max(math.min(2 * cost, 450), cost / 3) or cost
		def.health = fields.health or strength ^ 2 / 40
	end
	return def
end

---Changes what the side of a team knows of a cell, as a scan would.
---@param ai SimpleAIContext
---@param cell integer
---@param facts table<string, number> such as fixed or mobileX, the arrays of a SimpleAIView
---@param teamID integer? 0 by default
function SimpleAISupport.know(ai, cell, facts, teamID)
	local view = ai.viewOf[teamID or 0] ---@type any
	for name, value in pairs(facts) do
		view[name][cell] = value
	end
	ai.ListKnown(view)
end

SimpleAISupport.WEAPONS = { -- lists for the field weapons of a unit def
	GUN = GUN,
	AA_GUN = { SimpleAISupport.weapon({}, { vtol = true }) },
	SILO = { SimpleAISupport.weapon({ range = 2000, stockpile = true }) },
	INTERCEPTOR = { SimpleAISupport.weapon({ range = 2000, interceptor = 1 }) },
	SHIELD = { SimpleAISupport.weapon({ range = 10, type = "Shield" }) },
	LONG_CANNON = { SimpleAISupport.weapon({ range = 4650 }) },
}
local AA_GUN = SimpleAISupport.WEAPONS.AA_GUN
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
	{ "AA_TURRET", { isBuilding = true, metalCost = 80, weapons = AA_GUN, customParams = AA } },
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
---@field progress number? of its construction, 0.5 by default
---@field isParalysed boolean?
---@field dead boolean? in its death animation
---@field health number? 100 by default
---@field maxHealth number? 100 by default
---@field commands integer? orders in its queue; a lower number set by a spec ends the first ones, 0 all of them
---@field orders table[]? the queue, kept here
---@field attacker integer?
---@field queue integer? of a factory
---@field buildQueue integer[]? of a factory, unitDefIDs of what it was told to build
---@field isWorking boolean? builds, repairs or reclaims, on nothing that a spec names
---@field task integer? the command it works on, such as CMD.RECLAIM or -unitDefID
---@field taskTarget integer? unitID, or featureID + Game.maxUnits
---@field repairs integer? unitID of what the engine lets it repair before it goes on with its order
---@field facing integer? of a building, 0 by default
---@field moveState integer? of its last order for it, else 2 = roam
---@field speedLimit number? elmos per second, of its last order for it
---@field rulesParams table<string, any>? "wantcloak" follows the orders for it and is 0 before
---@field cannotBuildUntil integer? frame, of a builder that another team got with the option easytax

-- The order queue of a unit ---------------------------------------------------------------------------------------------
--
-- As in the engine: SHIFT adds an order at the end, INSERT with ALT at a position, any other order replaces the queue, a
-- wait goes in front of it and a second one ends it. States such as the fire state never enter it. Unlike there, giving
-- the same order twice with SHIFT keeps both.

local CMD = {
	STOP = 0,
	INSERT = 1,
	WAIT = 5,
	MOVE = 10,
	FIGHT = 16,
	ATTACK = 20,
	GUARD = 25,
	REPAIR = 40,
	FIRE_STATE = 45,
	MOVE_STATE = 50,
	RECLAIM = 90,
	DGUN = 105,
	MANUALFIRE = 105,
	REPEAT = 115,
	RESURRECT = 125,
	OPT_META = 4,
	OPT_RIGHT = 16,
	OPT_SHIFT = 32,
	OPT_CTRL = 64,
	OPT_ALT = 128,
}
local WANT_CLOAK, WANTED_SPEED = 37382, 38825
local MAX_UNITS = 32000
---@type table<integer, boolean?>
local STATES = { [CMD.FIRE_STATE] = true, [CMD.MOVE_STATE] = true, [CMD.REPEAT] = true }
STATES[WANT_CLOAK], STATES[WANTED_SPEED] = true, true

---@return boolean? isState its orders keep no unit busy
function SimpleAISupport.isState(cmdID)
	return STATES[cmdID]
end

-- The orders whose content is known. unit.commands counts more when a spec or a stub of its own wrote it.
local function queueOf(unit)
	unit.orders = unit.orders or {}
	while #unit.orders > (unit.commands or 0) do
		table.remove(unit.orders, 1)
	end
	return unit.orders
end

local function hasOption(options, name, bit)
	if type(options) == "table" then
		return options[name] or table.contains(options, name)
	end
	return (options or 0) % (2 * bit) >= bit
end

local function hasShift(options)
	return hasOption(options, "shift", CMD.OPT_SHIFT)
end

local function enqueue(unit, order)
	local queue, cmdID = queueOf(unit), order.cmdID
	local position = #queue + 1
	if STATES[cmdID] then
		return
	elseif cmdID == CMD.INSERT then
		local params = order.params
		position = math.min(params[1] + 1, position)
		order = { cmdID = params[2], options = params[3], params = { unpack(params, 4) } }
	elseif cmdID == CMD.WAIT then
		position = hasShift(order.options) and position or 1
		local waiting = hasShift(order.options) and #queue or 1
		if queue[waiting] and queue[waiting].cmdID == CMD.WAIT then
			table.remove(queue, waiting)
			unit.commands = unit.commands - 1
			return
		end
	elseif not hasShift(order.options) then
		unit.orders, unit.commands, position = {}, 0, 1
		unit.task, unit.taskTarget = nil, nil
	end
	if cmdID ~= CMD.STOP then
		table.insert(unit.orders, position, order)
		unit.commands = (unit.commands or 0) + 1
	end
end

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
		elseif allegiance == -3 then -- allies, all units outside of Look as well
			return not game.readTeam or allyTeamOf(unit.team) == allyTeamOf(game.readTeam)
		end
		return not allegiance or allegiance == -1 or unit.team == allegiance
	end

	local function unitsByDefs(teamID, defs)
		defs = type(defs) == "table" and defs or { defs }
		return unitsWhere(function(unit)
			return unit.team == teamID and table.contains(defs, unit.defID)
		end)
	end

	-- The game limits the speed of units of AI teams only, and of no aircraft that cannot hover. A team that SimpleAI took
	-- over has lost its AI. 0 lifts the limit.
	local function setState(unit, order)
		local cmdID, value = order.cmdID, order.params[1]
		if cmdID == CMD.MOVE_STATE then
			unit.moveState = value
		elseif cmdID == WANT_CLOAK then
			unit.rulesParams = unit.rulesParams or {}
			unit.rulesParams.wantcloak = value
		elseif cmdID == WANTED_SPEED then
			local def, luaAI = setup.unitDefs[unit.defID], setup.teams[unit.team]
			local isRefused = not luaAI or luaAI == "" or (def.canFly and not def.isHoveringAirUnit)
			unit.speedLimit = not isRefused and value and value > 0 and value or nil
		end
	end

	local functions = {
		GetGameFrame = function()
			return game.frame
		end,
		GetUnitRulesParam = reader("GetUnitRulesParam", function(unit, _, name)
			local value = unit.rulesParams and unit.rulesParams[name]
			return value or (name == "wantcloak" and 0 or nil)
		end),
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
		GetUnitHealth = reader("GetUnitHealth", function(unit, sight)
			if sight == "los" then
				return unit.health or 100, unit.maxHealth or 100
			end
		end),
		GetUnitIsBeingBuilt = reader("GetUnitIsBeingBuilt", function(unit, sight)
			if sight == "los" then
				return unit.isBeingBuilt or false, unit.isBeingBuilt and (unit.progress or 0.5) or 1
			end
		end),
		GetUnitBuildFacing = reader("GetUnitBuildFacing", function(unit, sight)
			if sight == "los" then
				return unit.facing or 0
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
		-- What a spec lists in the field buildQueue of the factory, unitDefIDs.
		GetFactoryCommands = reader("GetFactoryCommands", function(unit)
			return table.map(unit.buildQueue or {}, function(unitDefID)
				return { id = -unitDefID }, nil
			end)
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
			setState(unit, order)
			enqueue(unit, order)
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
--
-- Teams of one side can send each other resources and units, which game.transfers lists. As in the engine nothing of that
-- asks for the tax of the game or looks at the storage of the receiver: what does not fit is lost, see `wasted`.
--
--   allyTeams = { [0] = 0, [1] = 1, [2] = 0 }, modOptions = { tax_resource_sharing_amount = 0.3 }    -- in the setup
--   game.transfers[1]                              -- { from = 0, to = 2, resource = "metal", amount = 25, frame = 0 }
--   game.transfers[2]                              -- { from = 0, to = 2, unitID = 7, frame = 15 }
--   game.resources[2].metal.wasted                 -- 0
--   game.refusesTransfer = true                    -- or function(unitID, fromTeam, toTeam) return ... end
--   game.units[8] = { ..., team = 2, isBeingBuilt = true, progress = 0.6 }    -- a building of a human ally
--
-- What a team spends and what its converters take:
--
--   game.resources[0].energy.expense = 90                     -- per second, as GetTeamResources tells it, with the converters
--   game.rulesParams[0].mmUse = 70                            -- energy per second of them, 0 by default

local EVERY_BUILDING = {}
SimpleAISupport.BUILDER_DEFS = table.shallowCopy(SimpleAISupport.UNIT_DEFS)
for i, entry in ipairs({
	{ "SECOND_FACTORY", { isFactory = true, metalCost = 700, buildOptions = { 2, 3 } } },
	{ "SOLAR", { metalCost = 155, energyUpkeep = -20, customParams = { solar = true } } },
	{ "ADVANCED_SOLAR", { metalCost = 350, energyCost = 5000, energyMake = 80 } },
	{ "WIND", { metalCost = 40, energyCost = 175, windGenerator = 25 } },
	{ "CONVERTER", { metalCost = 1, energyCost = 1150, customParams = { energyconv_capacity = 70 } } },
	{
		"NANO_TURRET",
		{
			metalCost = 210,
			energyCost = 3200,
			isBuilder = true,
			buildDistance = 400,
			customParams = { isnanoturret = true },
		},
	},
	{ "RADAR", { metalCost = 60, energyCost = 630, radarDistance = 2100 } },
	{ "HEAVY_TURRET", { metalCost = 400, weapons = GUN } },
	{ "SILO", { metalCost = 500, weapons = SimpleAISupport.WEAPONS.SILO } },
	{ "ARMED_MEX", { metalCost = 200, extractsMetal = 0.001, weapons = GUN } },
	{ "ENERGY_STORAGE", { metalCost = 170, energyCost = 1700, energyStorage = 6000 } },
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

-- BUILDER_DEFS and the types of the second level. Its CONSTRUCTOR can also build METAL_STORAGE and ADVANCED_FACTORY, and
-- its FACTORY a RESURRECTOR. BUILDER_DEFS stays without them, as its specs count on what it holds.
local ADVANCED = { techlevel = "2" }
local ADVANCED_TYPES = {
	{ "METAL_STORAGE", { isBuilding = true, metalCost = 340, energyCost = 570, metalStorage = 3000 } },
	{ "ADVANCED_FACTORY", { isBuilding = true, isFactory = true, metalCost = 2600, customParams = ADVANCED } },
	{ "ADVANCED_CONSTRUCTOR", { speed = 40, metalCost = 470, isBuilder = true, customParams = ADVANCED } },
	{ "RESURRECTOR", { speed = 70, metalCost = 130, isBuilder = true, canResurrect = true } },
	{ "ADVANCED_TANK", { speed = 50, metalCost = 900, weapons = GUN, customParams = ADVANCED } },
}
SimpleAISupport.ADVANCED_DEFS = table.shallowCopy(SimpleAISupport.BUILDER_DEFS)
local ADVANCED_DEFS = SimpleAISupport.ADVANCED_DEFS
for i, entry in ipairs(ADVANCED_TYPES) do
	local unitDefID = #SimpleAISupport.BUILDER_DEFS + i
	SimpleAISupport[entry[1]] = unitDefID
	ADVANCED_DEFS[unitDefID] = SimpleAISupport.unitDef(entry[1]:lower(), entry[2])
end
for unitDefID, more in pairs({
	[SimpleAISupport.CONSTRUCTOR] = { SimpleAISupport.METAL_STORAGE, SimpleAISupport.ADVANCED_FACTORY },
	[SimpleAISupport.FACTORY] = { SimpleAISupport.RESURRECTOR },
}) do
	local def = table.shallowCopy(ADVANCED_DEFS[unitDefID])
	def.buildOptions = table.shallowCopy(def.buildOptions)
	table.append(def.buildOptions, more)
	ADVANCED_DEFS[unitDefID] = def
end
ADVANCED_DEFS[SimpleAISupport.ADVANCED_FACTORY].buildOptions =
	{ SimpleAISupport.ADVANCED_CONSTRUCTOR, SimpleAISupport.ADVANCED_TANK }
ADVANCED_DEFS[SimpleAISupport.ADVANCED_CONSTRUCTOR].buildOptions = {
	SimpleAISupport.ADVANCED_FACTORY,
	SimpleAISupport.FACTORY,
	SimpleAISupport.ADVANCED_MEX,
	SimpleAISupport.HEAVY_TURRET,
}

-- ADVANCED_DEFS and what goes with an army: anti-air and unarmed units with a sensor, and units of a longer range than a
-- TANK, which has 300. Its FACTORY can also build an AA_TANK, and its ADVANCED_FACTORY a RADAR_CAR and a JAMMER_CAR.
SimpleAISupport.SQUAD_DEFS = table.shallowCopy(ADVANCED_DEFS)
local SQUAD_DEFS = SimpleAISupport.SQUAD_DEFS
for i, entry in ipairs({
	{ "AA_TANK", { speed = 70, metalCost = 130, weapons = AA_GUN, customParams = AA } },
	{ "RADAR_CAR", { speed = 50, metalCost = 120, radarDistance = 2200 } },
	{ "JAMMER_CAR", { speed = 50, metalCost = 100, radarDistanceJam = 450 } },
	{ "ROCKET_TANK", { speed = 50, metalCost = 150, weapons = GUN, maxWeaponRange = 500 } },
	{ "ARTILLERY", { speed = 40, metalCost = 300, weapons = GUN, maxWeaponRange = 1000 } },
}) do
	local unitDefID = #ADVANCED_DEFS + i
	SimpleAISupport[entry[1]] = unitDefID
	SQUAD_DEFS[unitDefID] = SimpleAISupport.unitDef(entry[1]:lower(), entry[2])
end
for unitDefID, more in pairs({
	[SimpleAISupport.FACTORY] = { SimpleAISupport.AA_TANK },
	[SimpleAISupport.ADVANCED_FACTORY] = { SimpleAISupport.RADAR_CAR, SimpleAISupport.JAMMER_CAR },
}) do
	local def = table.shallowCopy(SQUAD_DEFS[unitDefID])
	def.buildOptions = table.shallowCopy(def.buildOptions)
	table.append(def.buildOptions, more)
	SQUAD_DEFS[unitDefID] = def
end

-- SQUAD_DEFS and what a team builds at sea, with the depths of the real types. Both T1 constructors can begin either T2
-- factory. Only the T2 constructor of the shipyard builds the DEEP_MEX, which needs deeper water than a CONSTRUCTOR can
-- stand in; the plain MEX stands at any depth.
SimpleAISupport.SEA_DEFS = table.shallowCopy(SQUAD_DEFS)
local SEA_DEFS = SimpleAISupport.SEA_DEFS
local DEEP = 10e6
for i, entry in ipairs({
	{ "HOVER_FACTORY", { isBuilding = true, isFactory = true, metalCost = 670, maxWaterDepth = 0 } },
	{ "SHIPYARD", { isBuilding = true, isFactory = true, metalCost = 450, minWaterDepth = 30 } },
	{ "ADVANCED_SHIPYARD", { isBuilding = true, isFactory = true, metalCost = 2600, minWaterDepth = 30 } },
	{
		"HOVER_CONSTRUCTOR",
		{ speed = 60, metalCost = 200, isBuilder = true, maxWaterDepth = 0, modCategories = HOVERS },
	},
	{ "SHIP_CONSTRUCTOR", { speed = 60, metalCost = 200, isBuilder = true, minWaterDepth = 15 } },
	{ "ADVANCED_SHIP_CONSTRUCTOR", { speed = 60, metalCost = 700, isBuilder = true, minWaterDepth = 20 } },
	{ "DEEP_MEX", { isBuilding = true, metalCost = 640, extractsMetal = 0.004, minWaterDepth = 15 } },
	{ "BATTLESHIP", { speed = 50, metalCost = 900, minWaterDepth = 15, weapons = GUN, maxWeaponRange = 600 } },
	{ "TIDAL", { isBuilding = true, metalCost = 90, tidalGenerator = 1, minWaterDepth = 15 } },
}) do
	local unitDefID, fields = #SQUAD_DEFS + i, entry[2] ---@type integer, any
	SimpleAISupport[entry[1]] = unitDefID
	fields.maxWaterDepth = fields.maxWaterDepth or DEEP
	fields.customParams = entry[1]:find("^ADVANCED") and ADVANCED or nil
	SEA_DEFS[unitDefID] = SimpleAISupport.unitDef(entry[1]:lower(), fields)
end
local SEA_BUILDINGS = table.shallowCopy(EVERY_BUILDING)
table.append(SEA_BUILDINGS, { SimpleAISupport.HOVER_FACTORY, SimpleAISupport.SHIPYARD, SimpleAISupport.TIDAL })
local SEA_PROJECTS = table.shallowCopy(SEA_BUILDINGS)
table.append(SEA_PROJECTS, { SimpleAISupport.ADVANCED_FACTORY, SimpleAISupport.ADVANCED_SHIPYARD })
for name, buildOptions in pairs({
	COMMANDER = SEA_BUILDINGS,
	HOVER_CONSTRUCTOR = SEA_PROJECTS,
	SHIP_CONSTRUCTOR = SEA_PROJECTS,
	ADVANCED_SHIP_CONSTRUCTOR = {
		SimpleAISupport.DEEP_MEX,
		SimpleAISupport.ADVANCED_SHIPYARD,
		SimpleAISupport.SHIPYARD,
	},
	HOVER_FACTORY = { SimpleAISupport.HOVER_CONSTRUCTOR, SimpleAISupport.HOVER },
	SHIPYARD = { SimpleAISupport.SHIP_CONSTRUCTOR, SimpleAISupport.SHIP },
	ADVANCED_SHIPYARD = { SimpleAISupport.ADVANCED_SHIP_CONSTRUCTOR, SimpleAISupport.BATTLESHIP },
}) do
	local def = table.shallowCopy(SEA_DEFS[SimpleAISupport[name]])
	def.buildOptions = buildOptions
	SEA_DEFS[SimpleAISupport[name]] = def
end

---A map for them: a round island in the west with a shore, deep water around, 2 metal spots on land, 1 on the shore and 4
---under deep water. The other keys of a setup are added, or replace what is here.
---@param more table?
---@return SimpleAISpecSetup
function SimpleAISupport.seaSetup(more)
	local ISLAND = { x = 2000, z = 4000, land = 700, shore = 900 }
	local setup ---@type SimpleAISpecSetup
	setup = {
		teams = { [0] = "SimpleAI", [1] = "" },
		unitDefs = SEA_DEFS,
		groundExtremes = { -60, 50 },
		startPositions = { [0] = { x = ISLAND.x, z = ISLAND.z } },
		groundHeight = function(x, z)
			local distance = math.sqrt((x - ISLAND.x) ^ 2 + (z - ISLAND.z) ^ 2)
			return distance <= ISLAND.land and 50 or distance <= ISLAND.shore and -10 or -60
		end,
		metalSpots = {
			{ x = 2000, y = 50, z = 3600 },
			{ x = 1600, y = 50, z = 4000 },
			{ x = 2800, y = -10, z = 4000 },
			{ x = 3200, y = -60, z = 4000 },
			{ x = 3400, y = -60, z = 4400 },
			{ x = 3400, y = -60, z = 3600 },
			{ x = 6000, y = -60, z = 4000 },
		},
	}
	return table.merge(setup, more or {}) --[[@as SimpleAISpecSetup]]
end

-- Units that move, for what looks at their way ----------------------------------------------------------------------------
--
--   game.moves[7] = SimpleAISupport.along({ { x = 1000, z = 3000 }, { x = 5000, z = 1000 } }, 60)
--   game.moves[8] = SimpleAISupport.wiggle(3000, 2000, 100, 300)
--
-- game.run moves them before each frame, whatever their orders are. They stand still again with game.moves[7] = nil.

---Along a way of these places, at so many elmos per second, to the last one.
---@param places { x: number, z: number }[]
---@return fun(unit: SimpleAISpecWorldUnit)
function SimpleAISupport.along(places, speed)
	local at = 1
	return function(unit)
		local left = speed / 30
		while places[at] and left > 0 do
			local goal = places[at] --[[@as { x: number, z: number }]]
			local way = math.sqrt((goal.x - unit.x) ^ 2 + (goal.z - unit.z) ^ 2)
			if way <= left then
				unit.x, unit.z, left, at = goal.x, goal.z, left - way, at + 1
			else
				unit.x, unit.z = unit.x + (goal.x - unit.x) * left / way, unit.z + (goal.z - unit.z) * left / way
				left = 0
			end
		end
	end
end

---To and fro along x, up to `reach` from the place, once in so many frames.
---@return fun(unit: SimpleAISpecWorldUnit, frame: integer)
function SimpleAISupport.wiggle(x, z, reach, frames)
	return function(unit, frame)
		local share = frame % frames / frames
		unit.x, unit.z = x + reach * (1 - 4 * math.abs(share - 0.5)), z
	end
end

-- The dials of round 6 without their rules, for cases about older ones: dials = table.merge(SimpleAISupport.ROUND_6_OFF, own).
SimpleAISupport.ROUND_6_OFF = {
	nanoPerFactory = 0,
	nanoFrom = 0,
	firstGun = math.huge,
	expand = 0,
	outposts = 0,
	cover = 0,
	mendInFight = 1,
	fieldMend = 0,
	marchOdds = 0,
	loot = 0,
	fieldWorth = 0,
	hold = 0,
	siege = 0,
	spread = 0,
	lineUp = 0,
	alarmOdds = 0,
	leadT2 = 0,
}

---Adds what the builder specs read and change to the game, and returns more functions of Spring.
local function builderFunctions(setup, game, allyTeamOf)
	game.blockedDefs, game.deadTeams, game.awayTeams, game.transfers = {}, {}, {}, {}
	game.rulesParams = setmetatable({}, {
		__index = function(params, teamID)
			params[teamID] = { mmUse = 0 } -- of game_energy_conversion.lua
			return params[teamID]
		end,
	})
	local function newEntry(income)
		return { stock = 500, storage = 1000, income = income, spent = 0, sent = 0, received = 0, wasted = 0 }
	end
	game.resources = setmetatable({}, {
		__index = function(resources, teamID)
			resources[teamID] = { metal = newEntry(setup.income or 0), energy = newEntry(30) }
			return resources[teamID]
		end,
	})

	-- The engine takes any amount between any teams, but the other side would get it for free.
	local function checkGift(from, to)
		assert(from ~= to and allyTeamOf(from) == allyTeamOf(to), "a gift to an enemy or to itself")
		assert(not (game.deadTeams[from] or game.deadTeams[to]), "a gift of or to a dead team")
	end

	-- What the gadgets of the game say to a transfer, and the engine to one of a unit that is dying.
	local function isRefused(unitID, unit, from, to)
		local options, refuses = game.env.Spring.GetModOptions(), game.refusesTransfer
		if type(refuses) == "function" then
			refuses = refuses(unitID, from, to)
		end
		return refuses
			or options.disable_unit_sharing
			or (options.easytax and unit.isBeingBuilt)
			or unit.dead
			or game.deadTeams[to]
			or game.awayTeams[to]
	end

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

	-- The end of its construction, for a unit of any team.
	function game.finish(unitID)
		local unit = game.units[unitID]
		unit.isBeingBuilt, unit.progress = nil, nil
		game.gadget:UnitFinished(unitID, unit.defID, unit.team)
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
		-- The stock stays as it is, so all that comes in is spent. The last number is the share slider of the team.
		GetTeamResources = function(teamID, resource)
			local entry = game.resources[teamID][resource]
			local slider = resource == "metal" and 0.99 or 0.95
			return entry.stock, entry.storage, 0, entry.income, entry.expense or 0, slider
		end,
		-- used, produced, excess, received, sent
		GetTeamResourceStats = function(teamID, resource)
			local entry = game.resources[teamID][resource]
			local used = entry.spent + entry.income * game.frame / 30
			return used, 0, entry.wasted or 0, entry.received or 0, entry.sent or 0
		end,
		ShareTeamResource = function(from, to, resource, amount)
			checkGift(from, to)
			assert(amount >= 0, "takes from an ally")
			local giver, taker = game.resources[from][resource], game.resources[to][resource]
			amount = math.min(amount, giver.stock)
			giver.stock, giver.sent = giver.stock - amount, (giver.sent or 0) + amount
			local lost = math.max(taker.stock + amount - taker.storage, 0) ---@type number
			taker.stock, taker.received = taker.stock + amount - lost, (taker.received or 0) + amount
			taker.wasted = (taker.wasted or 0) + lost
			local transfer = { from = from, to = to, resource = resource, amount = amount, frame = game.frame }
			table.insert(game.transfers, transfer)
		end,
		-- Nothing when the team has less than that.
		UseTeamResource = function(teamID, resource, amount)
			local entry = game.resources[teamID][resource]
			assert(amount >= 0, "a negative amount")
			if entry.stock < amount then
				return false
			end
			entry.stock, entry.spent = entry.stock - amount, entry.spent + amount
			return true
		end,
		-- The unit keeps its orders, but a team of SimpleAI stops it in UnitGiven.
		TransferUnit = function(unitID, to)
			assert(not game.readTeam, "a transfer inside of Look")
			local unit = assert(game.units[unitID], "a transfer of a unit that is gone")
			local from = unit.team
			assert(from ~= to and allyTeamOf(from) == allyTeamOf(to), "a unit for an enemy or for its own team")
			if isRefused(unitID, unit, from, to) then
				return false
			end
			callFor("MetaUnitRemoved", unitID, unit)
			unit.team = to
			table.insert(game.transfers, { from = from, to = to, unitID = unitID, frame = game.frame })
			if game.env.Spring.GetModOptions().easytax and setup.unitDefs[unit.defID].isBuilder then
				unit.cannotBuildUntil = game.frame + 900
			end
			callFor("MetaUnitAdded", unitID, unit)
			game.gadget:UnitGiven(unitID, unit.defID, to, from)
			return true
		end,
		AreTeamsAllied = function(teamID, otherID)
			return allyTeamOf(teamID) == allyTeamOf(otherID)
		end,
		-- game.awayTeams: nobody plays them at the moment. Nothing for the others, as in single player.
		GetTeamRulesParam = function(teamID, name)
			return name == "numActivePlayers" and game.awayTeams[teamID] and 0 or game.rulesParams[teamID][name]
		end,
		-- setup.incomeMultiplier by teamID, the bonus of the lobby: 1 = none.
		GetTeamInfo = function(teamID, getTeamKeys)
			local isAI = teamID ~= GAIA_TEAM and setup.teams[teamID] ~= ""
			local isDead = game.deadTeams[teamID] or false
			local bonus = setup.incomeMultiplier and setup.incomeMultiplier[teamID] or 1
			if getTeamKeys == false then
				return teamID, 0, isDead, isAI, "", allyTeamOf(teamID), bonus
			end
			local teamKeys = setup.teamKeys and setup.teamKeys[teamID] or {}
			return teamID, 0, isDead, isAI, "", allyTeamOf(teamID), bonus, teamKeys
		end,
		-- setup.aiNames by teamID, those that the start script gives.
		GetAIInfo = function(teamID)
			return 0, setup.aiNames and setup.aiNames[teamID] or "AI", 0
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
		-- The first order of the queue, that at an index or with -1 the last one. When only unit.commands tells that the unit
		-- is busy, the last order it got. Nothing for a unit that is gone, as in the engine.
		GetUnitCurrentCommand = function(unitID, index)
			local unit = game.units[unitID]
			if not unit then
				return
			end
			local queue = queueOf(unit)
			local order = queue[index == -1 and #queue or index or 1]
			if not queue[1] and (unit.commands or 0) > 0 then
				order = lastOrder(unitID)
			end
			if order and unit.repairs and index ~= -1 then
				return CMD.REPAIR, 0, 1, unit.repairs
			elseif order then
				return order.cmdID, order.options, 1, unpack(order.params)
			end
		end,
		GetUnitWorkerTask = function(unitID)
			local unit = game.units[unitID]
			if unit.task then
				return unit.task, unit.taskTarget
			elseif unit.isWorking then
				return CMD.REPAIR, 1
			end
		end,
		GetWind = function()
			return 0, 0, game.wind, game.wind, 0, 0, 1
		end,
		GetUnitIsStunned = function(unitID)
			local unit = game.units[unitID]
			return unit.isBeingBuilt or unit.isParalysed or false
		end,
		GetGroundInfo = function()
			return 0, "metal", 1
		end,
		GetGameRulesParam = function() end,
	}
end

-- End of that world -----------------------------------------------------------------------------------------------------

-- Features, and where buildings and units fit: in both worlds -----------------------------------------------------------
--
--   features = { [1] = { defID = SimpleAISupport.WRECK, x = 3000, z = 3000 } },    -- in the setup
--   game.features[2] = { defID = SimpleAISupport.TREE, x = 3100, z = 3000 }        -- or later, nil once it is gone
--   game.features[1].metal = 40                                                    -- what is left of it
--
-- Every side sees all of them, as in the game.

SimpleAISupport.FEATURE_DEFS = {}
for featureDefID, entry in ipairs({
	{ "WRECK", { metal = 120, customParams = { fromunit = "tank" } } },
	{ "HEAP", { metal = 50, customParams = { fromunit = "tank" } } },
	{ "TREE", { energy = 250 } },
	{ "ROCK", { metal = 30 } },
	{ "VENT", { reclaimable = false, geoThermal = true } },
}) do
	local def = { name = entry[1]:lower(), xsize = 4, zsize = 4, metal = 0, energy = 0, reclaimTime = 100 }
	def.reclaimable, def.customParams = true, {}
	for key, value in pairs(entry[2]) do
		def[key] = value
	end
	SimpleAISupport[entry[1]] = featureDefID
	SimpleAISupport.FEATURE_DEFS[featureDefID] = def
end

---@param testBuildOrder fun(unitDefID: integer, x: number, y: number, z: number, facing: integer): integer without features
local function featureFunctions(setup, game, allyTeamOf, testBuildOrder)
	local featureDefs = setup.featureDefs or SimpleAISupport.FEATURE_DEFS

	local function reader(answer)
		return function(featureID)
			assert(type(featureID) == "number", "asked about no feature")
			game.featureQueries = game.featureQueries + 1
			local feature = game.features[featureID]
			if feature then
				return answer(feature, featureDefs[feature.defID])
			end
		end
	end

	local function featuresWhere(test)
		game.featureQueries = game.featureQueries + 1
		local featureIDs = {}
		for featureID, feature in pairs(game.features) do
			if test(feature) then
				featureIDs[#featureIDs + 1] = featureID
			end
		end
		table.sort(featureIDs)
		return featureIDs
	end

	-- Half of the footprint in elmos.
	local function halfSize(def, facing)
		local x, z = def.xsize * 4, def.zsize * 4
		if (facing or 0) % 2 == 1 then
			return z, x
		end
		return x, z
	end

	local function isCloser(def, x, z, facing, gap, other, otherDef)
		local halfX, halfZ = halfSize(def, facing)
		local otherX, otherZ = halfSize(otherDef, other.facing)
		return math.abs(x - other.x) < halfX + otherX + gap and math.abs(z - other.z) < halfZ + otherZ + gap
	end

	-- The lowest featureID in case of several.
	local function featureNear(def, x, z, facing, gap)
		local nearID ---@type integer?
		for featureID, feature in pairs(game.features) do
			local isNear = isCloser(def, x, z, facing, gap, feature, featureDefs[feature.defID])
			if isNear and featureID < (nearID or math.huge) then
				nearID = featureID
			end
		end
		return nearID
	end

	local function isBuildingNear(def, x, z, facing, gap)
		for _, unit in pairs(game.units) do
			local unitDef = setup.unitDefs[unit.defID]
			if unitDef.isImmobile and isCloser(def, x, z, facing, gap, unit, unitDef) then
				return true
			end
		end
		return false
	end

	local function isFixedNear(def, x, z, facing, gap)
		return isBuildingNear(def, x, z, facing, gap) or featureNear(def, x, z, facing, gap) ~= nil
	end

	local function isInside(area, thing)
		return (thing.x - area[1]) ^ 2 + (thing.z - area[3]) ^ 2 <= area[4] ^ 2
	end

	-- With one number less the order is for a place, with one more for a unit as long as it is near a place.
	local function isAreaOrder(order)
		return #order.params == 4
	end

	-- For all of the side, as in the engine. META leaves out what is under construction, and a builder helps an ally to build
	-- only while its move state is to roam.
	local function mayRepair(unit, other, options)
		if not other or other == unit or allyTeamOf(other.team) ~= allyTeamOf(unit.team) then
			return false
		elseif other.isBeingBuilt then
			local isRoaming = (unit.moveState or 2) == 2
			return not hasOption(options, "meta", CMD.OPT_META) and (other.team == unit.team or isRoaming)
		end
		return (other.health or 100) < (other.maxHealth or 100)
	end

	-- What the order in front lets the unit work on: in an area the feature with the lowest ID, or the nearest unit, as if
	-- none moved. Resurrecting is not played.
	local function targetOf(unit, order)
		local params = order.params
		if not isAreaOrder(order) then
			return params[1]
		elseif order.cmdID == CMD.RECLAIM then
			for featureID = 1, table.maxn(game.features) do
				local feature = game.features[featureID]
				if feature and featureDefs[feature.defID].reclaimable and isInside(params, feature) then
					return featureID + MAX_UNITS
				end
			end
			return
		end
		local nearestID, nearestDistSq = nil, math.huge ---@type integer?, number
		for unitID = 1, table.maxn(game.units) do
			local other = game.units[unitID]
			if mayRepair(unit, other, order.options) and isInside(params, other) then
				local distSq = (other.x - unit.x) ^ 2 + (other.z - unit.z) ^ 2
				if distSq < nearestDistSq then
					nearestID, nearestDistSq = unitID, distSq
				end
			end
		end
		return nearestID
	end

	---Plays the work of a builder on its task, or on the order to reclaim or to repair in front of its queue. All of a
	---feature, of the health of a unit or of its construction takes 100 frames. What is done with ends the task and the
	---order, but an order for an area with ALT never ends.
	function game.work(unitID, frames)
		local unit = game.units[unitID]
		local order = queueOf(unit)[1]
		local isWork = order and (order.cmdID == CMD.RECLAIM or order.cmdID == CMD.REPAIR)
		local isOrdered = isWork and (not unit.task or unit.task == order.cmdID)
		if isWork and not unit.task then
			unit.taskTarget = targetOf(unit, order)
			unit.task = unit.taskTarget and order.cmdID
		end
		local target, isDone = unit.taskTarget or 0, true
		local feature, other = game.features[target - MAX_UNITS], game.units[target]
		if unit.task == CMD.RECLAIM and feature then
			local def = featureDefs[feature.defID]
			feature.metal = math.max((feature.metal or def.metal) - def.metal * frames / 100, 0)
			feature.energy = math.max((feature.energy or def.energy) - def.energy * frames / 100, 0)
			isDone = feature.metal + feature.energy <= 0
			if isDone then
				game.features[target - MAX_UNITS] = nil
			end
		elseif unit.task == CMD.REPAIR and other and other.isBeingBuilt then
			other.progress = (other.progress or 0.5) + frames / 100
			isDone = other.progress >= 1
			if isDone then
				game.finish(target)
			end
		elseif unit.task == CMD.REPAIR and other then
			local full = other.maxHealth or 100
			other.health = math.min((other.health or 100) + full * frames / 100, full)
			isDone = other.health >= full
		end
		if isDone then
			unit.task, unit.taskTarget = nil, nil
			if isOrdered then
				local isLasting = isAreaOrder(order)
					and (hasOption(order.options, "alt", CMD.OPT_ALT) or targetOf(unit, order) ~= nil)
				unit.commands = unit.commands - (isLasting and 0 or 1)
			end
		end
	end

	-- To the build grid of 16 elmos.
	local function snap(place, half)
		return half % 16 == 8 and math.floor(place / 16) * 16 + 8 or math.floor((place + 8) / 16) * 16
	end

	local function isPassable(unitDefID, def, x, z)
		for _, cliff in ipairs(setup.cliffs or {}) do
			if x >= cliff[1] and x <= cliff[3] and z >= cliff[2] and z <= cliff[4] then
				return false
			end
		end
		local depth, limit = -game.env.Spring.GetGroundHeight(x, z), def.moveDef and def.moveDef.depth
		local isShip = def.minWaterDepth > 0
		if limit and (isShip and depth < limit or not isShip and depth > limit) then
			return false
		end
		return not (setup.isImpassableAt and setup.isImpassableAt(unitDefID, x, z))
	end

	local functions ---@type table<string, function>
	functions = {
		GetFeatureDefID = reader(function(feature)
			return feature.defID
		end),
		GetFeaturePosition = reader(function(feature)
			return feature.x, feature.y or 0, feature.z
		end),
		-- What is left and what there was of metal, the same of energy, then the share that is left and the time to reclaim.
		GetFeatureResources = reader(function(feature, def)
			local metal, energy = feature.metal or def.metal, feature.energy or def.energy
			return metal, def.metal, energy, def.energy, 1, def.reclaimTime
		end),
		GetFeaturesInRectangle = function(x1, z1, x2, z2)
			return featuresWhere(function(feature)
				return feature.x >= x1 and feature.x <= x2 and feature.z >= z1 and feature.z <= z2
			end)
		end,
		-- The engine adds the radius of the feature's model.
		GetFeaturesInCylinder = function(x, z, radius)
			return featuresWhere(function(feature)
				return (feature.x - x) ^ 2 + (feature.z - z) ^ 2 < (radius + (feature.radius or 0)) ^ 2
			end)
		end,
		-- Also returns a feature that is in the way, which the engine would let a building replace.
		TestBuildOrder = function(unitDefID, x, y, z, facing)
			local status = testBuildOrder(unitDefID, x, y, z, facing)
			if setup.buildingsBlock and isBuildingNear(setup.unitDefs[unitDefID], x, z, facing, 0) then
				return 0
			end
			local featureID = next(game.features) and featureNear(setup.unitDefs[unitDefID], x, z, facing, 0)
			if status == 0 or not featureID then
				return status
			elseif not featureDefs[game.features[featureID].defID].reclaimable then
				return 0
			end
			return status, featureID
		end,
		-- False for aircraft and for what cannot move, as in the engine. The ground is the depth that the moveDef allows,
		-- setup.cliffs and setup.isImpassableAt(unitDefID, x, z). The engine answers false for all that the reading team does
		-- not see, so a call inside of Look is an error.
		TestMoveOrder = function(unitDefID, x, y, z, _, _, _, testTerrain, testObjects)
			assert(not game.readTeam, "TestMoveOrder sees only what is in sight inside of Look")
			assert(type(x) == "number" and type(y) == "number" and type(z) == "number", "no place")
			local def, map = setup.unitDefs[unitDefID], game.env.Game
			if not def.canMove or def.canFly or x < 0 or z < 0 or x >= map.mapSizeX or z >= map.mapSizeZ then
				return false
			elseif testTerrain ~= false and not isPassable(unitDefID, def, x, z) then
				return false
			end
			return testObjects == false or not isFixedNear(def, x, z, 0, 0)
		end,
		-- The free place nearest to the given one, with minDistance squares of 8 elmos to all that is fixed; -1, 0, 0 for none.
		-- teamID, unitDefID, x, y, z, searchRadius, minDistance, facing: all of them are needed.
		ClosestBuildPos = function(...)
			for i = 1, 8 do
				assert(type((select(i, ...))) == "number", "ClosestBuildPos needs all its arguments")
			end
			local _, unitDefID, x, y, z, searchRadius, minDistance, facing = ...
			local def = setup.unitDefs[unitDefID]
			local halfX, halfZ = halfSize(def, facing)
			local steps = math.min(math.max(math.floor(searchRadius / 16), 1), 128)
			local bestDistSq, bestX, bestZ = math.huge, -1, 0 ---@type number, number, number
			for row = -steps, steps - 1 do
				for column = -steps, steps - 1 do
					local distSq = column ^ 2 + row ^ 2
					if distSq < bestDistSq then
						local placeX, placeZ = snap(x + column * 16, halfX), snap(z + row * 16, halfZ)
						local isFree = functions.TestBuildOrder(unitDefID, placeX, y, placeZ, facing) > 0
						if isFree and not isFixedNear(def, placeX, placeZ, facing, minDistance * 8) then
							bestDistSq, bestX, bestZ = distSq, placeX, placeZ
						end
					end
				end
			end
			return bestX, bestDistSq < math.huge and game.env.Spring.GetGroundHeight(bestX, bestZ) or 0, bestZ
		end,
		-- With the approximation of the engine. 0 = +z, a quarter turn towards +x = 16384.
		GetHeadingFromVector = function(dx, dz)
			local angle = (dx > 0 and 0.5 or -0.5) * math.pi
			if math.abs(dz) > 0.000001 then
				local ratio = dx / dz
				if math.abs(ratio) > 1 then
					angle = (ratio > 0 and 0.5 or -0.5) * math.pi - ratio / (ratio * ratio + 0.28)
				else
					angle = ratio / (1 + 0.28 * ratio * ratio)
				end
				angle = angle + (dz < 0 and (dx > 0 and math.pi or -math.pi) or 0)
			end
			local heading = angle * 32768 / math.pi
			heading = heading < 0 and math.ceil(heading) or math.floor(heading)
			return heading == -32768 and -32767 or math.fmod(heading, 32768)
		end,
		GetFacingFromHeading = function(heading)
			if heading >= -8192 and heading < 8192 then
				return 0
			elseif heading >= 24576 or heading < -24576 then
				return 2
			end
			return heading > 0 and 1 or 3
		end,
	}
	return functions
end

-- End of the features ---------------------------------------------------------------------------------------------------

---@class SimpleAISpecSetup
---@field incomeMultiplier table<integer, number>? by teamID, 1 by default
---@field windMin number? 0 by default
---@field windMax number? 20 by default
---@field isBlockedAt (fun(unitDefID: integer, x: number, z: number): boolean)?
---@field buildingsBlock boolean? nothing can be built where the footprint of a standing building is; without it only isBlockedAt and features tell
---@field allyTeams table<integer, integer>? teamID -> allyTeamID, the teamID by default
---@field seesAll table<integer, boolean>? teamID -> instead of what the mod option says, also at an adoption
---@field dials table<string, number>? instead of those of every team's level, for values that no level has
---@field teamDials table<integer, table<string, number>>? teamID -> the same for one team, after `dials`
---@field afterFile table<string, fun(ai: SimpleAIContext)>? "targets.lua" -> runs when it has loaded, to replace its functions
---@field unitDefs table<integer, table>? SimpleAISupport.UNIT_DEFS or a spec's own
---@field units table<integer, SimpleAISpecWorldUnit>?
---@field sight table<integer, { x: number, z: number, radius: number }[]>? allyTeamID -> circles in which it sees the ground
---@field groundHeight number|fun(x: number, z: number): number? 50 by default
---@field groundExtremes { [1]: number, [2]: number }? the lowest and the highest ground, 0 and 100 by default; with -11 or less the map has water for defs.lua
---@field cliffs { [1]: number, [2]: number, [3]: number, [4]: number }[]? x1, z1, x2, z2 of ground that is too steep for all but aircraft
---@field income number? metal per second of every team
---@field startBoxes table<integer, { x: number, z: number, halfX: number?, halfZ: number? }>? allyTeamID -> centre and half the size, 0 by default; sides without one have no box
---@field startPositions table<integer, { x: number, z: number }>? teamID -> place, readable for the sides of SimpleAI only
---@field mapStartPositions table<integer, { [1]: number, [2]: number, [3]: number }>? x, y, z
---@field metalSpots { x: number, y: number, z: number }[]|false|nil false on a metal map
---@field mapSize number? 8192 by default
---@field mapSizeZ number? of a map that is not a square, mapSize by default
---@field random (fun(low: integer, high: integer): integer)?
---@field teams table<integer, string|false> teamID -> its Lua AI, "" for a human, false for an AI on a player's machine
---@field aiNames table<integer, string>? teamID -> the name of its AI
---@field teamOrder integer[]? these teams in the order in which GetTeamList has them, any by default
---@field singlePlayer boolean?
---@field unsynced boolean?
---@field teamKeys table<integer, table<string, string>>? teamID -> keys of its start script section, unknown to the engine
---@field modOptions table<string, string|boolean|number>? those for sharing have their defaults: no tax, no limits
---@field spring table<string, function>? more functions of Spring, which SimpleAI takes into locals when it loads
---@field features table<integer, SimpleAISpecFeature>?
---@field featureDefs table<integer, table>? SimpleAISupport.FEATURE_DEFS by default
---@field isImpassableAt (fun(unitDefID: integer, x: number, z: number): boolean)? ground on which the unit cannot stand
---@field weaponDefNames table<string, table>? by the name in the deathExplosion of a unit def
---@field weaponDefs table<integer, table>? those of SimpleAISupport.weapon by default; for the real ones see real_defs.lua

---@class SimpleAISpecFeature
---@field defID integer
---@field x number
---@field z number
---@field y number? 0 by default
---@field metal number? that is left, all of it by default
---@field energy number? the same
---@field facing integer? 0 by default
---@field radius number? 0 by default

---@class SimpleAISpecResource of a team
---@field stock number 500 by default
---@field storage number 1000 by default
---@field income number per second, spent at once
---@field expense number? per second, only what GetTeamResources tells of it, 0 by default
---@field spent number besides that, so far
---@field sent number? to allies so far
---@field received number? from allies so far
---@field wasted number? of that, for which it had no storage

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
---@field wind number at the moment, halfway between the least and the most at the start
---@field work fun(unitID: integer, frames: integer) see featureFunctions
---@field readTeam integer? the team whose rights a read has at the moment
---@field calledFor integer? the unit of a running MetaUnitAdded or MetaUnitRemoved
---@field lookCount integer calls of CallAsTeam
---@field sightQueries integer calls of IsPosInLos
---@field run fun(first: integer, last: integer) GameFrame of these frames
---@field moves table<integer, fun(unit: SimpleAISpecWorldUnit, frame: integer)?> by unitID, moves the unit before each of them, see SimpleAISupport.along
---@field rulesParams table<integer, table<string, any>> those of the teams: teamID -> name -> value
---@field resources table<integer, table<string, SimpleAISpecResource>> teamID -> "metal" or "energy"
---@field transfers table[] resources and units that teams gave each other: from, to, frame, and resource, amount or unitID
---@field refusesTransfer (boolean|fun(unitID: integer, from: integer, to: integer): boolean?)? of units
---@field blockedDefs table<integer, true?> unitDefIDs that GG.BuildBlocking refuses
---@field deadTeams table<integer, true?>
---@field awayTeams table<integer, true?> human teams that get no units, as nobody plays them at the moment
---@field add fun(unitID: integer, unit: SimpleAISpecWorldUnit, builderID: integer?)
---@field finish fun(unitID: integer) ends its construction, also of an ally's
---@field remove fun(unitID: integer, attackerTeam: integer?, attackerID: integer?)
---@field features table<integer, SimpleAISpecFeature> those of the setup; specs add, change and remove them
---@field featureQueries integer calls for features, all but those of TestBuildOrder and its like

---Runs the main chunk of the gadget, without Initialize.
---@param setup SimpleAISpecSetup
---@return SimpleAISpecGame
function SimpleAISupport.load(setup)
	local game = { files = {}, units = setup.units or {}, sight = setup.sight or {}, orders = {} }
	game.frame, game.lookCount, game.sightQueries = 0, 0, 0
	game.features, game.featureQueries = setup.features or {}, 0
	game.wind, game.moves = ((setup.windMin or 0) + (setup.windMax or 20)) / 2, {}
	function game.run(first, last)
		for frame = first, last do
			game.frame = frame
			for unitID, move in pairs(game.moves) do -- the order does not matter
				if game.units[unitID] then
					move(game.units[unitID], frame)
				end
			end
			game.gadget:GameFrame(frame)
		end
	end
	local function nothing() end
	local function allyTeamOf(teamID)
		return setup.allyTeams and setup.allyTeams[teamID] or teamID
	end
	local teamOrder = setup.teamOrder or {}
	for teamID in pairs(setup.teamOrder and {} or setup.teams) do
		teamOrder[#teamOrder + 1] = teamID
	end
	local world, callAsTeam = worldFunctions(setup, game, allyTeamOf)
	local economy = builderFunctions(setup, game, allyTeamOf)
	local places = featureFunctions(setup, game, allyTeamOf, economy.TestBuildOrder)
	local noWeapon = { damages = { [0] = 0 }, damageAreaOfEffect = 0, edgeEffectiveness = 0, customParams = {} }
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
				IsPvETeam = function(teamID)
					return table.contains({ "RaptorsAI", "ScavengersAI" }, setup.teams[teamID])
				end,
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
					local sizeX = setup.mapSize or 8192
					return box and box.x or sizeX / 2, box and box.z or (setup.mapSizeZ or sizeX) / 2
				end,
				ClosestPos = function(allyTeamID, x, z)
					local box = assert(setup.startBoxes)[allyTeamID] ---@type any
					local halfX, halfZ = box.halfX or 0, box.halfZ or 0
					return math.max(box.x - halfX, math.min(x, box.x + halfX)),
						math.max(box.z - halfZ, math.min(z, box.z + halfZ))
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
		WeaponDefs = setup.weaponDefs or WEAPON_DEFS,
		WeaponDefNames = table.merge({ noweapon = noWeapon }, setup.weaponDefNames or {}),
		FeatureDefs = setup.featureDefs or SimpleAISupport.FEATURE_DEFS,
		CMD = CMD,
		GameCMD = { WANT_CLOAK = WANT_CLOAK, WANTED_SPEED = WANTED_SPEED },
		Game = {
			maxUnits = MAX_UNITS,
			windMin = setup.windMin or 0,
			windMax = setup.windMax or 20,
			tidal = 10,
			mapSizeX = setup.mapSize or 8192,
			mapSizeZ = setup.mapSizeZ or setup.mapSize or 8192,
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
				for _, teamID in ipairs(teamOrder) do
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
				local defaults = { tax_resource_sharing_amount = 0, easytax = false, disable_unit_sharing = false }
				return table.merge(defaults, setup.modOptions or {})
			end,
			GetGroundExtremes = function()
				local lowest, highest = unpack(setup.groundExtremes or { 0, 100 })
				return lowest, highest, lowest, highest
			end,
		},
	})
	for _, functions in ipairs({ world, economy, places, setup.spring or {} }) do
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
			for _, dials in ipairs({ setup.dials or {}, setup.teamDials and setup.teamDials[teamID] or {} }) do
				if next(dials) then
					ai.levelOf[teamID] = table.merge(ai.levelOf[teamID], dials)
					ai.RenewHarvesting()
				end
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
