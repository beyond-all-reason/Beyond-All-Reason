-- Loads the raptor and scavenger spawner configs, and the spawner gadget of the scavengers, with the real unit defs and
-- mod options. For the shared spawner see spec/luarules/pve/support.lua.
-- The gadgets run in a small flat world: no combat, no movement, no sight, no scum.

local RealUnitDefs = VFS.Include("spec/support/real_unit_defs.lua")
local SpecEnv = VFS.Include("spec/support/spec_env.lua")
local buildFunctions = VFS.Include("common/springUtilities/buildFunctions.lua")

local MAP_SIZE = 4096
local PLAYER_TEAM, PVE_TEAM, GAIA_TEAM = 0, 1, 2 -- each is alone in the ally team of the same number
local PVE_BOX = { 2048, 256, 3840, 3840 }
local PLAYER_BOX = { 256, 256, 1536, 3840 }

local MODES = {
	raptor = {
		luaAI = "RaptorsAI",
		config = "luarules/configs/raptor_spawn_defs.lua",
	},
	scav = {
		luaAI = "ScavengersAI",
		config = "luarules/configs/scav_spawn_defs.lua",
		gadget = "luarules/gadgets/scav_spawner_defense.lua",
	},
}

local PveSpawner = {
	PLAYER_TEAM = PLAYER_TEAM,
	PVE_TEAM = PVE_TEAM,
	PVE_BOX = PVE_BOX,
}

local function noop() end

local function always(value)
	return function()
		return value
	end
end

-- Reading a constant or def field the engine has but this file does not set is an error, not a silent nil.
local function strict(tbl, name)
	return setmetatable(tbl, {
		__index = function(_, key)
			error(("spec/support/pve_spawner.lua does not set %s.%s"):format(name, tostring(key)), 2)
		end,
	})
end

--------------------------------------------------------------------------------
-- Mod options
--------------------------------------------------------------------------------

local optionsByKey = {}
for _, option in ipairs(SpecEnv.include(SpecEnv.new(), "modoptions.lua")) do
	optionsByKey[option.key] = option
end

---The defaults of modoptions.lua with the given values over them, read-only as in the game.
---@param overrides table<string, any>|nil
---@return table<string, any>
function PveSpawner.modOptions(overrides)
	local values = {}
	for key, option in pairs(optionsByKey) do
		values[key] = option.def
	end
	for key, value in pairs(overrides or {}) do
		assert(optionsByKey[key], "no such mod option: " .. key)
		values[key] = value
	end
	return setmetatable({}, {
		__index = values,
		__newindex = function()
			error("attempt to update a read-only Spring.GetModOptions table", 2)
		end,
	})
end

---@param key string  a mod option of type list
---@return string[]
function PveSpawner.choices(key)
	local choices = {}
	for i, item in ipairs(optionsByKey[key].items) do
		choices[i] = item.key
	end
	return choices
end

--------------------------------------------------------------------------------
-- Unit defs
--------------------------------------------------------------------------------

-- The engine hands custom params to Lua as strings, booleans as "1" and "0".
local function engineCustomParams(raw)
	local params = {}
	for key, value in pairs(raw or {}) do
		if type(value) == "boolean" then
			value = value and "1" or "0"
		end
		params[key:lower()] = tostring(value)
	end
	return params
end

local function engineDef(id, name, raw)
	local speed = raw.speed or 0
	local canFly = raw.canfly == true
	local isImmobile = not canFly and speed <= 0 -- the engine ignores the movement class of a unit without speed
	local isBuilding = isImmobile and (raw.yardmap or "") ~= ""
	local isBuilder = raw.builder == true and (raw.workertime or 0) > 0
	local modCategories = {}
	for category in (raw.category or ""):lower():gmatch("%S+") do
		modCategories[category] = true
	end
	return strict({
		id = id,
		name = name,
		health = raw.health or 100,
		metalCost = raw.metalcost or 0,
		energyMake = raw.energymake or 0,
		energyUpkeep = raw.energyupkeep or raw.energyuse or 0,
		windGenerator = raw.windgenerator or 0,
		tidalGenerator = raw.tidalgenerator or 0,
		extractsMetal = raw.extractsmetal or 0,
		xsize = (raw.footprintx or 1) * 2,
		zsize = (raw.footprintz or 1) * 2,
		speed = speed,
		canMove = raw.canmove == true,
		canFly = canFly,
		canCloak = raw.cancloak == true,
		isBuilder = isBuilder,
		isImmobile = isImmobile,
		isStaticBuilder = isImmobile and isBuilder,
		fireState = math.min(raw.firestate or (raw.noautofire and 2 or -1), 3),
		isBuilding = isBuilding,
		isFactory = isBuilding and isBuilder,
		modCategories = modCategories,
		customParams = engineCustomParams(raw.customparams),
	}, "UnitDef")
end

---@class PveSpawnerDefs
---@field byID table[]
---@field byName table<string, table>

---UnitDefs and UnitDefNames as the engine builds them.
---@param raw table<string, table>  defs as gamedata returns them
---@return PveSpawnerDefs
function PveSpawner.defs(raw)
	local defs = { byID = {}, byName = {} }
	for id, name in ipairs(table.sortedKeys(raw)) do
		local def = engineDef(id, name, raw[name])
		defs.byID[id] = def
		defs.byName[name] = def
	end
	return defs
end

---@param modOptions table|nil  what decides which units load; every unit by default
---@return PveSpawnerDefs
function PveSpawner.realDefs(modOptions)
	return PveSpawner.defs(RealUnitDefs.byName(modOptions or { forceallunits = true }))
end

---A copy of the defs with more units, given as gamedata would return them.
---@param defs PveSpawnerDefs
---@param added table<string, table>
---@return PveSpawnerDefs
function PveSpawner.withUnits(defs, added)
	local all = { byID = {}, byName = {} }
	for id, def in ipairs(defs.byID) do
		all.byID[id] = def
		all.byName[def.name] = def
	end
	for name, raw in pairs(added) do
		local def = engineDef(#all.byID + 1, name, raw)
		all.byID[def.id] = def
		all.byName[name] = def
	end
	return all
end

--------------------------------------------------------------------------------
-- Config
--------------------------------------------------------------------------------

---@param mode "raptor"|"scav"
---@param defs PveSpawnerDefs
---@param modOptions table|nil  over the defaults of modoptions.lua
---@param pveAI string|false|nil  the Lua AI of the PvE team, the one of the mode by default, false for none
---@return table
function PveSpawner.loadConfig(mode, defs, modOptions, pveAI)
	if pveAI == nil then
		pveAI = MODES[mode].luaAI
	end
	local env = SpecEnv.new({
		UnitDefs = defs.byID,
		UnitDefNames = defs.byName,
		Spring = {
			GetModOptions = always(PveSpawner.modOptions(modOptions)),
			GetTeamList = always({ PLAYER_TEAM, PVE_TEAM, GAIA_TEAM }),
			GetTeamLuaAI = function(teamID)
				return teamID == PVE_TEAM and pveAI or nil
			end,
		},
	})
	return SpecEnv.include(env, MODES[mode].config)
end

--------------------------------------------------------------------------------
-- Gadget
--------------------------------------------------------------------------------

---@class PveSpawnerGame
---@field env table  the globals of the gadget; once loaded, only GG and what it calls as Spring.X can be replaced
---@field gadget table
---@field frame integer
---@field defs PveSpawnerDefs
---@field units table<number, table>  living and dead ones, until the engine would delete them
---@field dead integer[]  the units killed since the last frame started
---@field deadTeams table<number, boolean>
---@field commanderID integer  the commander of the player
---@field rulesParams table<string, any>
---@field created table<integer, { frame: integer, name: string, team: integer, x: number, z: number, facing: integer }>
---@field events { frame: integer, [integer]: any }[]  the arguments of SendToUnsynced
---@field orders { frame: integer, unitID: integer, cmdID: integer, params: number[] }[]  without orders that only set a state
local SpawnerGame = {}
SpawnerGame.__index = SpawnerGame

function SpawnerGame:callin(name, ...)
	if self.gadget[name] then
		self.gadget[name](self.gadget, ...)
	end
end

function SpawnerGame:createUnit(defNameOrID, x, z, team, facing)
	local def = self.defs.byName[defNameOrID] or self.defs.byID[defNameOrID]
	assert(def, "bad unitDef name: " .. tostring(defNameOrID))
	local unitID = #self.created + 1
	self.units[unitID] =
		{ def = def, team = team, x = x, z = z, health = def.health, commands = 0, facing = facing or 0 }
	self.created[unitID] = { frame = self.frame, name = def.name, team = team, x = x, z = z, facing = facing or 0 }
	self:callin("UnitCreated", unitID, def.id, team)
	if not self.units[unitID].isDead then
		self:callin("UnitFinished", unitID, def.id, team)
	end
	return unitID
end

function SpawnerGame:transferUnit(unitID, newTeam)
	local unit = self.units[unitID]
	if unit and not unit.isDead then
		local oldTeam = unit.team
		unit.team = newTeam
		self:callin("UnitGiven", unitID, unit.def.id, newTeam, oldTeam)
	end
end

-- As in the engine, a dead unit stays valid, positioned and listed until after the GameFrame of the next frame.
function SpawnerGame:destroyUnit(unitID, attackerID)
	local unit = self.units[unitID]
	if unit and not unit.isDead then
		unit.isDead = true
		local attacker = self.units[attackerID] or {}
		local attackerDefID = attacker.def and attacker.def.id
		self:callin("UnitDestroyed", unitID, unit.def.id, unit.team, attackerID, attackerDefID, attacker.team)
		self.dead[#self.dead + 1] = unitID
	end
end

---Runs every frame up to and including the given one, frame 0 first.
function SpawnerGame:runTo(frame)
	while self.frame < frame do
		local dead = self.dead
		self.dead = {}
		self.frame = self.frame + 1
		self:callin("GameFrame", self.frame)
		for _, unitID in ipairs(dead) do
			self.units[unitID] = nil
		end
	end
end

function SpawnerGame:unitsOf(team, defID)
	local found = {}
	for unitID = 1, #self.created do
		local unit = self.units[unitID]
		if unit and unit.team == team and (not defID or unit.def.id == defID) then
			found[#found + 1] = unitID
		end
	end
	return found
end

local function assertCoordinates(x, y, z)
	assert(type(x) == "number" and type(y) == "number" and type(z) == "number", "a coordinate is not a number")
end

local function engineFunctions(game, luaAI, modOptions)
	local units = game.units
	-- The engine takes a unit ID given as a numeric string.
	local function unitAt(unitID)
		return units[tonumber(unitID)]
	end
	local boxes = { [PLAYER_TEAM] = PLAYER_BOX, [PVE_TEAM] = PVE_BOX, [GAIA_TEAM] = { 0, 0, MAP_SIZE, MAP_SIZE } }
	return {
		Echo = noop,
		Log = noop,
		SetLogSectionFilterLevel = noop,
		SpawnCEG = noop,
		PlaySoundFile = noop,
		SetUnitBlocking = noop,
		SetUnitExperience = noop,
		SetUnitAlwaysVisible = noop,
		GetModOptions = always(modOptions),
		GetGameFrame = function()
			return math.max(game.frame, 0)
		end,
		GetGameSeconds = function()
			return math.max(game.frame, 0) / 30
		end,
		SetGameRulesParam = function(name, value)
			local valueType = type(value)
			assert(valueType == "number" or valueType == "string" or valueType == "boolean", name)
			game.rulesParams[name] = value
		end,
		GetGameRulesParam = function(name)
			return game.rulesParams[name]
		end,

		GetGaiaTeamID = always(GAIA_TEAM),
		GetAllyTeamList = always({ PLAYER_TEAM, PVE_TEAM, GAIA_TEAM }),
		GetTeamList = function(allyTeamID)
			return allyTeamID and { allyTeamID } or { PLAYER_TEAM, PVE_TEAM, GAIA_TEAM }
		end,
		GetTeamInfo = function(teamID)
			return teamID, 0, game.deadTeams[teamID] == true, teamID == PVE_TEAM, "", teamID, 1
		end,
		GetTeamAllyTeamID = function(teamID)
			return teamID
		end,
		GetTeamLuaAI = function(teamID)
			return teamID == PVE_TEAM and luaAI or nil
		end,
		KillTeam = function(teamID)
			if not game.deadTeams[teamID] then
				game:callin("TeamDied", teamID)
				game.deadTeams[teamID] = true
			end
		end,
		GetPlayerList = always({ 0 }),
		GetPlayerInfo = function()
			return "player", true, false, PLAYER_TEAM, PLAYER_TEAM
		end,

		GetAllyTeamStartBox = function(allyTeamID)
			return unpack(boxes[allyTeamID])
		end,
		GetGroundHeight = always(100),
		GetGroundBlocked = always(false),
		TestBuildOrder = always(2),
		IsPosInLos = always(false),
		IsPosInRadar = always(false),
		IsPosInAirLos = always(false),
		GetUnitsInRectangle = function(minX, minZ, maxX, maxZ)
			local found = {}
			for unitID, unit in pairs(units) do
				if unit.x >= minX and unit.x <= maxX and unit.z >= minZ and unit.z <= maxZ then
					found[#found + 1] = unitID
				end
			end
			return found
		end,

		CreateUnit = function(defNameOrID, x, y, z, facing, team)
			assertCoordinates(x, y, z)
			return game:createUnit(defNameOrID, x, z, team, facing)
		end,
		TransferUnit = function(unitID, newTeam)
			game:transferUnit(unitID, newTeam)
		end,
		DestroyUnit = function(unitID, _, _, attackerID)
			game:destroyUnit(unitID, attackerID)
		end,
		GiveOrderToUnit = function(unitID, cmdID, params)
			assert(type(cmdID) == "number", "GiveOrderToUnit needs a command ID")
			local unit = assert(unitAt(unitID), "invalid unitID")
			local CMD = game.env.CMD
			if cmdID == CMD.MOVE or cmdID == CMD.FIGHT or cmdID == CMD.PATROL then
				assertCoordinates(params[1], params[2], params[3])
			end
			if cmdID == CMD.STOP then
				unit.commands = 0
			elseif cmdID ~= CMD.FIRE_STATE and cmdID < 1000 then -- the rest are states
				unit.commands = unit.commands + 1
			end
			if cmdID ~= CMD.FIRE_STATE and cmdID < 1000 then
				game.orders[#game.orders + 1] = { frame = game.frame, unitID = unitID, cmdID = cmdID, params = params }
			end
		end,
		ValidUnitID = function(unitID)
			return unitAt(unitID) ~= nil
		end,
		GetUnitIsDead = function(unitID)
			local unit = unitAt(unitID)
			return unit and unit.isDead == true
		end,
		GetUnitNeutral = function(unitID)
			return unitAt(unitID) and false
		end,
		GetUnitPosition = function(unitID)
			local unit = unitAt(unitID)
			if unit then
				return unit.x, 100, unit.z
			end
		end,
		GetUnitDefID = function(unitID)
			local unit = unitAt(unitID)
			return unit and unit.def.id
		end,
		GetUnitBuildFacing = function(unitID)
			local unit = unitAt(unitID)
			return unit and unit.facing
		end,
		GetUnitTeam = function(unitID)
			local unit = unitAt(unitID)
			return unit and unit.team
		end,
		GetUnitHealth = function(unitID)
			local unit = unitAt(unitID)
			if unit then
				return unit.health, unit.def.health, 0, 0, 1
			end
		end,
		SetUnitHealth = function(unitID, health)
			local unit = unitAt(unitID)
			if unit then
				if type(health) == "table" then -- of the table form only the health has an effect here
					health = health.health or unit.health
				end
				unit.health = math.min(health, unit.def.health)
			end
		end,
		GetUnitCommandCount = function(unitID)
			local unit = unitAt(unitID)
			return unit and unit.commands
		end,
		GetTeamUnits = function(team)
			return game:unitsOf(team)
		end,
		GetTeamUnitCount = function(team)
			return #game:unitsOf(team)
		end,
		GetTeamUnitDefCount = function(team, defID)
			return #game:unitsOf(team, defID)
		end,

		CreateFeature = function(_, x, y, z)
			assertCoordinates(x, y, z)
			return 1
		end,
		SetFeatureMoveCtrl = noop,
		SetFeatureVelocity = noop,
		SetFeatureResources = noop,
	}
end

function SpawnerGame:addCommander()
	self.commanderID = self:createUnit("armcom", (PLAYER_BOX[1] + PLAYER_BOX[3]) / 2, MAP_SIZE / 2, PLAYER_TEAM)
end

---A new game of one player team against the PvE team, without units and without a gadget.
---@param mode "raptor"|"scav"
---@param defs PveSpawnerDefs
---@param modOptions table|nil  over the defaults of modoptions.lua
---@param engine table<string, function>|nil  Spring functions over the stubs, there before a gadget loads
---@return PveSpawnerGame
function PveSpawner.newWorld(mode, defs, modOptions, engine)
	local game = setmetatable({
		gadget = {},
		frame = -1,
		defs = defs,
		units = {},
		dead = {},
		deadTeams = {},
		created = {},
		events = {},
		orders = {},
		rulesParams = {},
	}, SpawnerGame)

	local springFunctions = engineFunctions(game, MODES[mode].luaAI, PveSpawner.modOptions(modOptions))
	for name, replacement in pairs(engine or {}) do
		springFunctions[name] = replacement
	end

	local env = SpecEnv.new({
		gadget = {},
		gadgetHandler = { IsSyncedCode = always(true) },
		UnitDefs = defs.byID,
		UnitDefNames = defs.byName,
		-- an engine addition to the math library
		math = {
			clamp = function(value, low, high)
				return math.min(math.max(value, low), high)
			end,
		},
		Spring = springFunctions,
		CMD = {
			STOP = 0,
			MOVE = 10,
			PATROL = 15,
			FIGHT = 16,
			REPAIR = 40,
			FIRE_STATE = 45,
			RESURRECT = 125,
			CAPTURE = 130,
		},
		Game = { mapSizeX = MAP_SIZE, mapSizeZ = MAP_SIZE, maxUnits = 2000, waterDamage = 0, gameSpeed = 30 },
		BAR = {
			Utilities = {
				Gametype = {
					IsRaptors = always(mode == "raptor"),
					IsScavengers = always(mode == "scav"),
					IsFFA = always(false),
				},
				GetRaptorTeamID = always(PVE_TEAM),
				GetRaptorAllyTeamID = always(PVE_TEAM),
				GetScavTeamID = always(PVE_TEAM),
				GetScavAllyTeamID = always(PVE_TEAM),
				GetFootprintSize = buildFunctions.GetFootprintSize,
			},
		},
		GG = {
			IsPosInRaptorScum = noop,
			UnitTypeLimits = { IsAtLimit = always(false) },
			PowerLib = { TeamPeakPower = always(1000), TotalPlayerTeamsPower = always(1000) },
			ScavengersSpawnEffectUnitID = noop,
			ScavengersSpawnEffectUnitDefID = noop,
			ComSpawnDefoliate = noop,
			addUnitToCaptureDecay = noop,
		},
		tracy = { ZoneBeginN = noop, ZoneEnd = noop },
		SendToUnsynced = function(...)
			game.events[#game.events + 1] = { frame = game.frame, ... }
		end,
	})
	strict(env.CMD, "CMD")
	strict(env.Game, "Game")
	-- A gadget keeps many engine functions in locals at load, so only calling a missing one is an error.
	setmetatable(env.Spring, {
		__index = function(_, name)
			return function()
				error(("spec/support/pve_spawner.lua does not stub Spring.%s"):format(tostring(name)), 2)
			end
		end,
	})

	env.BAR.Utilities.IsPvETeam = SpecEnv.include(env, "common/springUtilities/teamFunctions.lua").IsPvETeam

	game.env = env
	return game
end

---A new game with the spawner gadget of the mode loaded, and a commander for the player.
---Nothing has run yet except the load, Initialize, GameStart and the creation of the commander.
---@param mode "scav"
---@param defs PveSpawnerDefs
---@param modOptions table|nil
---@param engine table<string, function>|nil
---@return PveSpawnerGame
function PveSpawner.newGame(mode, defs, modOptions, engine)
	local game = PveSpawner.newWorld(mode, defs, modOptions, engine)
	SpecEnv.include(game.env, MODES[mode].gadget)
	game.gadget = game.env.gadget
	game:callin("Initialize")
	game:addCommander()
	game:callin("GameStart")
	return game
end

return PveSpawner
