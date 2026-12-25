-- Loads luarules/gadgets/pve_spawner_defense.lua with the real files and unit defs into the small world of
-- spec/support/pve_spawner.lua, and gives the specs its table `pve`.
--
--   local game = PveSupport.newGame("raptors", { files = { "squads" }, options = { raptor_difficulty = "epic" } })
--   game.pve.Wave = function() return 0 end -- a stand-in for a file that is left out
--   game:runTo(100)
--
-- A game of "scavengers" has the key pve_rework = 1. Its world also has what they need: scum (game.isScum), land and sea
-- (seaFrom in the setup), capture progress (units[unitID].capture), team power (game.power), and game.effects, where
-- the calls of the GG functions that they use are recorded.
--
-- `pve` accepts only the names that luarules/pve/context.lua declares, for reading and for writing. So does
-- `pve.mode`, and `pve.config` rejects the names that common/pve_modes.lua replaces.

local PveSpawner = VFS.Include("spec/support/pve_spawner.lua")
local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local GADGET = "luarules/gadgets/pve_spawner_defense.lua"
local CONTEXT = "luarules/pve/context.lua"
local WORLD_MODES = { raptors = "raptor", scavengers = "scav" } -- how spec/support/pve_spawner.lua calls them
local ALWAYS_LOADED = { context = true, config = true, formulas = true, units = true }

local modeRows = {}
for _, row in ipairs(VFS.Include("common/pve_modes.lua")) do
	modeRows[row.name] = row
end

local realDefs -- shared: building them takes a second

---@param className string a class of luarules/pve/context.lua
---@return table<string, boolean>
local function declaredFields(className)
	local file = assert(io.open(CONTEXT, "r"))
	local source = file:read("*a")
	file:close()
	local fields, isInside = {}, false
	for line in source:gmatch("[^\r\n]+") do
		local class = line:match("^%-%-%-@class (%S+)")
		if class then
			isInside = class == className
		elseif not line:match("^%-%-%-") then
			isInside = false
		end
		local field = isInside and line:match("^%-%-%-@field ([%w_]+)")
		if field then
			assert(not fields[field], "declared twice: " .. field)
			fields[field] = true
		end
	end
	assert(next(fields), className)
	return fields
end

---@param file string such as "squads"
---@return string[] names of the functions that context.lua declares for luarules/pve/<file>.lua
local function declaredFunctions(file)
	local names, section = {}, nil
	for line in io.lines(CONTEXT) do
		line = line:gsub("\r$", "")
		if line:match("^%-%-%- FUNCTIONS") then
			section = ""
		elseif section then
			section = line:match("^%-%-%- ([%w_]+)%.lua") or section
			local field = line:match("^%-%-%-@field ([%w_]+) fun%(")
			if field and section == file then
				names[#names + 1] = field
			end
		end
	end
	assert(#names > 0, file)
	return names
end

---@param file string
---@return fun(pve: PveContext) gives pve the functions of a file that is left out: they do nothing
local function addStandIns(file)
	return function(pve)
		if not file:find("^modes/") then
			for _, name in ipairs(declaredFunctions(file)) do
				pve[name] = function() end
			end
		end
	end
end

local function onlyDeclared(tbl, className)
	local fields = declaredFields(className)
	for name in pairs(tbl) do
		assert(fields[name], ("%s has no field %s"):format(className, name))
	end
	return setmetatable(tbl, {
		__index = function(_, name)
			if not fields[name] then
				error(("%s has no field %s"):format(className, tostring(name)), 2)
			end
		end,
		__newindex = function(_, name, value)
			if not fields[name] then
				error(("%s has no field %s"):format(className, tostring(name)), 2)
			end
			rawset(tbl, name, value)
		end,
	})
end

local function onlyNeutralNames(config, configNames)
	return setmetatable(config, {
		__index = function(_, name)
			if configNames[name] then
				error(("config.%s is called config.%s here"):format(name, configNames[name]), 2)
			end
		end,
	})
end

local PveSupport = {
	GADGET = GADGET,
	PLAYER_TEAM = PveSpawner.PLAYER_TEAM,
	PVE_TEAM = PveSpawner.PVE_TEAM,
	GAIA_TEAM = 2,
	PVE_BOX = PveSpawner.PVE_BOX,
	declaredFunctions = declaredFunctions,
}

---Every unit def of the game.
---@return PveSpawnerDefs
function PveSupport.defs()
	realDefs = realDefs or PveSpawner.realDefs()
	return realDefs
end

---@class PveGameSetup
---@field files string[]|nil files of luarules/pve to load besides units, such as "squads" or "modes/raptors"; all when nil. The functions of the others do nothing
---@field options table<string, any>|nil mod options over their defaults
---@field devKey boolean|nil the start script has pve_rework = 1; true for scavengers when nil
---@field engine table<string, function>|nil Spring functions over the stubs, there before the gadget loads
---@field config fun(config: table)|nil changes the settings before they are used, with the names of the spawn_defs file
---@field defs PveSpawnerDefs|nil
---@field seaFrom number|nil the map is sea from this x on, 50 deep; all is land 100 high when nil
---@field gametypes table<string, boolean>|nil over the ones of the mode, such as { IsScavengers = true }
---@field startPosType integer|nil Game.startPosType, 2 when nil. With another one the start boxes are as in the start script while the gadget loads, and the whole map from Initialize on: game_startbox_config.lua widens them

---@class PveGame : PveSpawnerGame
---@field pve PveContext
---@field maxUnits integer unit cap of every team
---@field chatActions table<string, function> what the gadget has registered for /luarules
---@field kills table<UnitID, { selfDestruct: boolean, reclaimed: boolean }> by DestroyUnit
---@field isScum fun(x: number, y: number, z: number): boolean what GG.IsPosInRaptorScum answers, false everywhere until a spec replaces it
---@field typeLimits table<UnitDefID, integer> for GG.UnitTypeLimits.IsAtLimit
---@field power { pve: number, players: number } peak power of the PvE team and total of the players, 1000 each
---@field effects { frame: integer, [integer]: any }[] scavengers only: name and arguments of the calls of GG.X in EFFECTS, and of SpawnCEG and PlaySoundFile
---@field load fun(self: PveGame): any what the gadget file returns
---@field reload fun(self: PveGame) as /luarules reload

-- functions of GG, all called for how things look but the last two
local EFFECTS = {
	"ScavengersSpawnEffectUnitID",
	"ScavengersSpawnEffectUnitDefID",
	"SpawnEnvironmentalLightning",
	"ComSpawnDefoliate",
	"SetWantedCloaked",
	"addUnitToCaptureDecay",
}

local function recordEffects(game, engine)
	game.effects = {}
	local function record(name)
		return function(...)
			game.effects[#game.effects + 1] = { frame = game.frame, name, ... }
		end
	end
	for _, name in ipairs(EFFECTS) do
		game.env.GG[name] = record(name)
	end
	for _, name in ipairs({ "SpawnCEG", "PlaySoundFile" }) do
		game.env.Spring[name] = rawget(engine, name) or record(name)
	end
end

---A new game with a commander for the player, and no gadget yet.
---@param modeName "raptors"|"scavengers"
---@param setup PveGameSetup|nil
---@return PveGame
function PveSupport.newWorld(modeName, setup)
	setup = setup or {}
	local engine = table.copy(setup.engine or {})
	local devKey = setup.devKey
	if devKey == nil then
		devKey = modeName == "scavengers"
	end
	if devKey then
		local options = setmetatable({ pve_rework = "1" }, { __index = PveSpawner.modOptions(setup.options) })
		engine.GetModOptions = function()
			return options
		end
	end

	local game = PveSpawner.newWorld(WORLD_MODES[modeName], setup.defs or PveSupport.defs(), setup.options, engine)
	---@cast game PveGame
	game:addCommander()
	game.maxUnits = 3500

	local env = game.env
	for name, value in pairs(setup.gametypes or {}) do
		env.BAR.Utilities.Gametype[name] = function()
			return value
		end
	end

	env.GameCMD = VFS.Include("modules/customcommands.lua").GameCMD
	game.chatActions = {}
	env.gadgetHandler.AddChatAction = function(_, name, action)
		game.chatActions[name] = action
	end
	env.gadgetHandler.RemoveChatAction = function(_, name)
		game.chatActions[name] = nil
	end

	local springFunctions = env.Spring
	game.kills = {}
	local destroyUnit = springFunctions.DestroyUnit
	springFunctions.DestroyUnit = function(unitID, selfDestruct, reclaimed, attackerID)
		game.kills[unitID] = { selfDestruct = selfDestruct, reclaimed = reclaimed }
		destroyUnit(unitID, selfDestruct, reclaimed, attackerID)
	end
	local giveOrder = springFunctions.GiveOrderToUnit
	springFunctions.GiveOrderToUnit = function(unitID, cmdID, params, cmdOptions)
		-- the gadget uses its tables of params again, the world keeps them
		giveOrder(unitID, cmdID, type(params) == "table" and { unpack(params) } or params, cmdOptions)
		return true
	end
	springFunctions.GetTeamUnitsByDefs = rawget(engine, "GetTeamUnitsByDefs")
		or function(teamID, unitDefID)
			return game:unitsOf(teamID, unitDefID)
		end
	springFunctions.GetAllFeatures = rawget(engine, "GetAllFeatures") or function()
		return {}
	end
	springFunctions.AddUnitDamage = rawget(engine, "AddUnitDamage") or function() end
	springFunctions.SetUnitPosition = rawget(engine, "SetUnitPosition")
		or function(unitID, x, z)
			local unit = game.units[unitID]
			unit.x, unit.z = x, z
		end
	springFunctions.GetUnitSeparation = rawget(engine, "GetUnitSeparation")
		or function(unitID, otherID)
			local unit, other = game.units[unitID], game.units[otherID]
			return math.sqrt((unit.x - other.x) ^ 2 + (unit.z - other.z) ^ 2)
		end
	springFunctions.GetTeamMaxUnits = rawget(engine, "GetTeamMaxUnits")
		or function(teamID)
			return game.maxUnits, #game:unitsOf(teamID)
		end
	springFunctions.GetUnitRulesParam = rawget(engine, "GetUnitRulesParam")
		or function(unitID, name)
			return (game.units[unitID].rulesParams or {})[name]
		end
	springFunctions.GetGroundHeight = rawget(engine, "GetGroundHeight")
		or function(x)
			return setup.seaFrom and x >= setup.seaFrom and -50 or 100
		end
	springFunctions.GetUnitPosition = rawget(engine, "GetUnitPosition")
		or function(unitID)
			local unit = game.units[tonumber(unitID)]
			if unit then
				return unit.x, setup.seaFrom and springFunctions.GetGroundHeight(unit.x, unit.z) or 100, unit.z
			end
		end
	springFunctions.GetUnitHealth = rawget(engine, "GetUnitHealth")
		or function(unitID) -- a number as text will do
			local unit = game.units[tonumber(unitID)]
			if unit then
				return unit.health, unit.def.health, 0, unit.capture or 0, 1
			end
		end
	local setUnitHealth = springFunctions.SetUnitHealth
	springFunctions.SetUnitHealth = function(unitID, health)
		local unit = game.units[tonumber(unitID)]
		if unit and type(health) == "table" and health.capture then
			unit.capture = health.capture
		end
		setUnitHealth(unitID, health)
	end

	local GG = env.GG
	game.isScum = function()
		return false
	end
	GG.IsPosInRaptorScum = function(x, y, z)
		assert(x and y and z, "IsPosInRaptorScum needs a position")
		return game.isScum(x, y, z)
	end
	game.typeLimits = {}
	GG.UnitTypeLimits.IsAtLimit = function(teamID, unitDefID)
		local limit = game.typeLimits[unitDefID]
		return limit ~= nil and #game:unitsOf(teamID, unitDefID) >= limit
	end
	game.power = { pve = 1000, players = 1000 }
	GG.PowerLib.TeamPeakPower = function(teamID)
		return teamID == PveSpawner.PVE_TEAM and game.power.pve or game.power.players
	end
	GG.PowerLib.TotalPlayerTeamsPower = function()
		return game.power.players
	end
	if modeName == "scavengers" then
		recordEffects(game, engine)
	end

	local transferUnit = game.transferUnit
	function game:transferUnit(unitID, newTeam) -- the engine asks the gadget first
		local unit = self.units[unitID]
		if unit and not unit.isDead and self.gadget.AllowUnitTransfer then
			if not self.gadget:AllowUnitTransfer(unitID, unit.def.id, unit.team, newTeam, false) then
				return
			end
		end
		transferUnit(self, unitID, newTeam)
	end
	env.Game.startPosType = setup.startPosType or 2
	if env.Game.startPosType ~= 2 then
		local getStartBox, callin = springFunctions.GetAllyTeamStartBox, game.callin
		local isWidened = false
		springFunctions.GetAllyTeamStartBox = function(allyTeamID)
			if isWidened then
				return 0, 0, env.Game.mapSizeX, env.Game.mapSizeZ
			end
			return getStartBox(allyTeamID)
		end
		function game:callin(name, ...)
			isWidened = isWidened or name == "Initialize"
			callin(self, name, ...)
		end
	end
	springFunctions.GetAllUnits = function()
		local unitIDs = {}
		for unitID = 1, #game.created do
			if game.units[unitID] then
				unitIDs[#unitIDs + 1] = unitID
			end
		end
		return unitIDs
	end

	local row = modeRows[modeName]
	local wanted = setup.files and table.toSet(setup.files)
	local include = env.VFS.Include
	env.VFS.Include = function(path, ...)
		local name = path:match("^luarules/pve/(.+)%.lua$")
		if wanted and name and not wanted[name] and not ALWAYS_LOADED[name] then
			return addStandIns(name)
		end
		local result = include(path, ...)
		if path == CONTEXT then
			return function(...)
				game.pve = onlyDeclared(result(...), "PveContext")
				onlyDeclared(game.pve.mode, "PveModeFunctions")
				onlyNeutralNames(game.pve.config, row.configNames)
				return game.pve
			end
		elseif path == row.config .. ".lua" and setup.config then
			setup.config(result)
		end
		return result
	end

	function game:load()
		env.gadget = {}
		local result = SpecEnv.include(env, GADGET)
		self.gadget = env.gadget
		return result
	end

	function game:reload()
		self:callin("Shutdown")
		assert(self:load() ~= false, "the gadget does not load")
		self:callin("Initialize")
	end

	return game
end

---A new game with the gadget loaded: one player team with a commander against the PvE team.
---Nothing has run yet except the load, Initialize, the creation of the commander and GameStart.
---@param modeName "raptors"|"scavengers"
---@param setup PveGameSetup|nil
---@return PveGame
function PveSupport.newGame(modeName, setup)
	local game = PveSupport.newWorld(modeName, setup)
	assert(game:load() ~= false, "the gadget does not load")
	game:callin("Initialize")
	local commander = game.units[game.commanderID]
	game:callin("UnitCreated", game.commanderID, commander.def.id, commander.team)
	game:callin("UnitFinished", game.commanderID, commander.def.id, commander.team)
	game:callin("GameStart")
	return game
end

return PveSupport
