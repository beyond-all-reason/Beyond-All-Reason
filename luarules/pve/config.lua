-- config.lua ------------------------------------------------------------------
-- What the horde modes read out of their spawn_defs file. No state of its own:
-- it is in the waveParameters and squad pools the functions are given.

local mathCeil = math.ceil
local mathFloor = math.floor
local mathMax = math.max
local mathMin = math.min
local mathRandom = math.random

---@alias PveRange number|[number, number] a fixed number, or the ends of a range that is rolled in whole numbers

---@class PveWaveSettings
---@field waveSpecialPercentage PveRange|nil
---@field waveAirPercentage PveRange|nil
---@field waveSizeMultiplier PveRange|nil rolled in tenths
---@field waveTimeMultiplier PveRange|nil rolled in tenths

---@class PveDefaultWave : PveWaveSettings
---@field waveSpecialPercentage PveRange
---@field waveAirPercentage PveRange
---@field waveSizeMultiplier PveRange
---@field waveTimeMultiplier PveRange

---@class PveWaveType : PveWaveSettings
---@field name string its key in waveParameters
---@field firstCooldown PveRange waves until this type can come for the first time
---@field cooldown PveRange waves until this type can come again
---@field minAnger number|nil exclusive

---@class PveEarlyWave
---@field belowAnger number exclusive
---@field multiplierPerAnger number caps the size and time multipliers
---@field waveSpecialPercentage number
---@field waveAirPercentage number

---@class PveWaveRules
---@field baseCooldown PveRange waves until any wave type can come again
---@field healerChance number|nil of each burrow that sends squads to add healers, once per wave; config.spawnChance when nil
---@field defaultWave PveDefaultWave
---@field earlyWave PveEarlyWave|nil
---@field offWave { air: boolean|nil, healers: boolean|nil }|nil what a squad between the waves can also be or bring
---@field earlyBasicSquads boolean|nil a super squad can also be a basic one; for waves.lua
---@field keepsWaveAnger boolean|nil between the waves, waveTechAnger keeps the value of the last wave; for anger.lua and waves.lua

---@param range PveRange
---@return number
local function roll(range)
	if type(range) == "table" then
		return mathRandom(range[1], range[2])
	end
	return range
end

---@param range PveRange
---@return number
local function rollTenths(range)
	if type(range) == "table" then
		return mathRandom(mathCeil(range[1] * 10), mathFloor(range[2] * 10)) * 0.1
	end
	return range
end

local function isNumber(value)
	return type(value) == "number" and value >= 0
end

local function isString(value)
	return type(value) == "string"
end

local function isBoolean(value)
	return type(value) == "boolean"
end

local function isTable(value)
	return type(value) == "table"
end

local function isEnds(value)
	return isTable(value) and #value == 2 and isNumber(value[1]) and isNumber(value[2])
end

local function isWholeRange(value)
	return isNumber(value) or (isEnds(value) and value[1] <= value[2] and value[1] % 1 == 0 and value[2] % 1 == 0)
end

local function isTenthsRange(value)
	return isNumber(value) or (isEnds(value) and mathCeil(value[1] * 10) <= mathFloor(value[2] * 10))
end

-- What the fields can hold
local WAVE_SETTINGS = {
	waveSpecialPercentage = isWholeRange,
	waveAirPercentage = isWholeRange,
	waveSizeMultiplier = isTenthsRange,
	waveTimeMultiplier = isTenthsRange,
}
local WAVE_TYPE_REQUIRED = { name = isString, firstCooldown = isWholeRange, cooldown = isWholeRange }
local WAVE_TYPE_OPTIONAL = table.merge({ minAnger = isNumber }, WAVE_SETTINGS)
local WAVE_RULES_REQUIRED = { baseCooldown = isWholeRange, defaultWave = isTable }
local WAVE_RULES_OPTIONAL = {
	healerChance = isNumber,
	earlyWave = isTable,
	offWave = isTable,
	earlyBasicSquads = isBoolean,
	keepsWaveAnger = isBoolean,
}
local EARLY_WAVE_REQUIRED = {
	belowAnger = isNumber,
	multiplierPerAnger = isNumber,
	waveSpecialPercentage = isNumber,
	waveAirPercentage = isNumber,
}
local OFF_WAVE_OPTIONAL = { air = isBoolean, healers = isBoolean }

-- What load() needs of a spawn_defs file, by the neutral names. squads.lua looks into the squad roles.
local SECTIONS = {
	difficulties = isTable,
	difficultyParameters = isTable,
	teamDeathScaling = isTable,
	squadSpawnOptionsTable = isTable,
	behaviours = isTable,
	minions = isTable,
	turrets = isTable,
	waveTypes = isTable,
	waveRules = isTable,
	squadRoles = isTable,
	squadRoleOdds = isTable,
	loneRoleOdds = isTable,
	randomTargetSpread = isNumber,
	targetWeights = isTable,
	placement = isTable,
	burrowUnitsList = isTable,
	burrowRules = isTable,
	friendlyFire = isBoolean,
	roundsAggression = isBoolean,
	berserkSpread = isNumber,
	buildingAngerShare = isNumber,
	economyScale = isNumber,
	difficulty = isNumber,
	defaultFirestate = isNumber,
	airStartAnger = isNumber,
	bossFightWaveSizeScale = isNumber,
	spawnMultiplier = isNumber,
	spawnSquare = isNumber,
	spawnSquareIncrement = isNumber,
	burrowSize = isNumber,
	burrowSpawnType = isString,
}
local HIGH_VALUE_SECTIONS = { highValueTargets = isTable, highValueChance = isNumber, highValueChanceMax = isNumber }
local BOSS_RULES_REQUIRED = {
	staggerDivisor = function(value)
		return value == "count" or value == "root"
	end,
	extraPerLoop = isNumber,
	earlySpawnDelay = isNumber,
	minionBursts = isNumber,
}
local BOSS_RULES_OPTIONAL = { isBurrow = isBoolean, escorts = isTable }
local BURROW_RULES_REQUIRED = {
	spawnBoxLead = isTable,
	neverOnScum = isTable,
	avoidsShores = isBoolean,
	wholeMapDelay = isNumber,
}
local BURROW_UNIT_REQUIRED = { minAnger = isNumber, maxAnger = isNumber }
local BURROW_UNIT_OPTIONAL = { chance = isNumber }
local AREAS = { scum = true, startbox = true, spawnbox = true }
local SENSORS = { los = true, air = true, radar = true }
local STEP_REQUIRED = {
	area = function(value)
		return AREAS[value] == true
	end,
	tries = isNumber,
}
local STEP_OPTIONAL = {
	hideFrom = function(value)
		for _, sensor in ipairs(value) do
			if not SENSORS[sensor] then
				return false
			end
		end
		return #value > 0
	end,
	ownLos = isBoolean,
	flatRadius = isNumber,
	freeRadius = isNumber,
	hideRadius = isNumber,
	edgeRadius = isNumber,
}
-- placement needs steps for turrets, and for each start placement: the mod option can ask for the first three
local PLACEMENTS = { "initialbox", "alwaysbox", "avoid", "initialbox_post", "turret" }

---@param where string for the error
---@param row table
---@param required table<string, fun(value: any): boolean>
---@param optional table<string, fun(value: any): boolean>
local function checkFields(where, row, required, optional)
	for field, value in pairs(row) do
		local isValid = required[field] or optional[field]
		if not isValid then
			error(("spawn_defs: %s has an unknown field %s"):format(where, tostring(field)))
		elseif not isValid(value) then
			error(("spawn_defs: %s has a wrong %s"):format(where, field))
		end
	end
	for field in pairs(required) do
		if row[field] == nil then
			error(("spawn_defs: %s has no %s"):format(where, field))
		end
	end
end

---Gives waveParameters the state of every wave type. An error in waveTypes or waveRules stops the load here.
---@param waveParameters table
---@param config { waveTypes: PveWaveType[], waveRules: PveWaveRules }
local function startWaveTypes(waveParameters, config)
	local rules = config.waveRules
	checkFields("waveRules", rules, WAVE_RULES_REQUIRED, WAVE_RULES_OPTIONAL)
	checkFields("defaultWave", rules.defaultWave, WAVE_SETTINGS, {})
	if rules.earlyWave then
		checkFields("earlyWave", rules.earlyWave, EARLY_WAVE_REQUIRED, {})
	end
	if rules.offWave then
		checkFields("offWave", rules.offWave, {}, OFF_WAVE_OPTIONAL)
	end
	for i, waveType in ipairs(config.waveTypes) do
		local name = tostring(waveType.name or "wave type " .. i)
		checkFields(name, waveType, WAVE_TYPE_REQUIRED, WAVE_TYPE_OPTIONAL)
		if waveParameters[name] ~= nil then
			error(("spawn_defs: the wave type name %s is already used"):format(name))
		end
		waveParameters[name] = { cooldown = roll(waveType.firstCooldown) }
	end
end

---Counts one wave down on every cooldown.
---@param waveParameters table
---@param waveTypes PveWaveType[]
local function coolDownWaveTypes(waveParameters, waveTypes)
	waveParameters.baseCooldown = waveParameters.baseCooldown - 1
	for _, waveType in ipairs(waveTypes) do
		local state = waveParameters[waveType.name]
		state.cooldown = state.cooldown - 1
	end
end

---Writes the percentages and multipliers of the next wave, and the cooldowns of the wave type it is.
---@param waveParameters table
---@param config { waveTypes: PveWaveType[], waveRules: PveWaveRules, spawnChance: number }
---@param anger number what minAnger of a wave type is compared with
---@param techAnger number what the early wave goes by
local function chooseWaveType(waveParameters, config, anger, techAnger)
	local rules = config.waveRules
	local defaultWave = rules.defaultWave
	waveParameters.waveSpecialPercentage = roll(defaultWave.waveSpecialPercentage)
	waveParameters.waveAirPercentage = roll(defaultWave.waveAirPercentage)
	waveParameters.waveSizeMultiplier = rollTenths(defaultWave.waveSizeMultiplier)
	waveParameters.waveTimeMultiplier = rollTenths(defaultWave.waveTimeMultiplier)

	local earlyWave = rules.earlyWave
	local earlyAnger = mathMax(1, techAnger)
	if earlyWave and earlyAnger < earlyWave.belowAnger then
		local cap = earlyAnger * earlyWave.multiplierPerAnger
		waveParameters.waveSizeMultiplier = mathMin(waveParameters.waveSizeMultiplier, cap)
		waveParameters.waveTimeMultiplier = mathMin(waveParameters.waveTimeMultiplier, cap)
		waveParameters.waveAirPercentage = earlyWave.waveAirPercentage
		waveParameters.waveSpecialPercentage = earlyWave.waveSpecialPercentage
		return
	end

	if waveParameters.baseCooldown > 0 then
		return
	end
	for _, waveType in ipairs(config.waveTypes) do
		local state = waveParameters[waveType.name]
		if
			(not waveType.minAnger or anger > waveType.minAnger)
			and state.cooldown <= 0
			and mathRandom() <= config.spawnChance
		then
			waveParameters.baseCooldown = roll(rules.baseCooldown)
			state.cooldown = roll(waveType.cooldown)
			if waveType.waveAirPercentage then
				waveParameters.waveAirPercentage = roll(waveType.waveAirPercentage)
			end
			if waveType.waveSpecialPercentage then
				waveParameters.waveSpecialPercentage = roll(waveType.waveSpecialPercentage)
			end
			if waveType.waveSizeMultiplier then
				waveParameters.waveSizeMultiplier = rollTenths(waveType.waveSizeMultiplier)
			end
			if waveType.waveTimeMultiplier then
				waveParameters.waveTimeMultiplier = rollTenths(waveType.waveTimeMultiplier)
			end
			return
		end
	end
end

---@class PveSquadUnits
---@field unit string
---@field count number

---@class PveSquad
---@field units PveSquadUnits[]
---@field weight integer
---@field minAnger number inclusive
---@field maxAnger number inclusive

---@class PveSquadCandidates the squads of a pool that can come at one anger, kept because a whole wave has the same
---@field anger number|nil
---@field count integer squads beyond it are left over from another anger
---@field totalWeight integer
---@field [integer] PveSquad

---@class PveSquadPool
---@field regular PveSquadCandidates
---@field early PveSquadCandidates with the super squads
---@field [integer] PveSquad

-- keyed by unit name and picked by the gadget itself
local COMMANDER_POOLS = { commanders = true, decoyCommanders = true }

local SURFACE_SUFFIX = { land = "Land", sea = "Sea" }

---@param units PveSquadUnits[]
---@param reported table<string, boolean>
---@return PveSquadUnits[] units the same table when every entry is valid
local function withoutInvalidUnits(units, reported)
	local valid = {}
	for _, entry in ipairs(units) do
		local problem
		if not UnitDefNames[entry.unit] then
			problem = "[ERROR] Invalid Squad Unit Name"
		elseif not entry.count or entry.count <= 0 then
			problem = "[ERROR] Invalid Squad Unit Count"
		end
		if not problem then
			valid[#valid + 1] = entry
		elseif not reported[entry.unit] then
			reported[entry.unit] = true
			Spring.Echo(problem, entry.unit)
		end
	end
	return #valid == #units and units or valid
end

---The squads pickSquad picks from, without the units this game does not have.
---@param squadSpawnOptionsTable table<string, table> not changed; has a squad as many times as its weight
---@return table<string, PveSquadPool> pools
local function buildSquadPools(squadSpawnOptionsTable)
	local pools = {}
	local reported = {}
	for name, options in pairs(squadSpawnOptionsTable) do
		if not COMMANDER_POOLS[name] then
			local pool = {
				regular = { count = 0, totalWeight = 0 },
				early = { count = 0, totalWeight = 0 },
			}
			local squadOf = {} -- by units table, which the copies of a squad share
			for _, option in ipairs(options) do
				local squad = squadOf[option.units]
				if squad and squad.minAnger == option.minAnger and squad.maxAnger == option.maxAnger then
					squad.weight = squad.weight + 1
				else
					squad = {
						units = withoutInvalidUnits(option.units, reported),
						weight = 1,
						minAnger = option.minAnger,
						maxAnger = option.maxAnger,
					}
					squadOf[option.units] = squad
					if #squad.units > 0 then
						pool[#pool + 1] = squad
					end
				end
			end
			pools[name] = pool
		end
	end
	return pools
end

---@param squad PveSquad
---@param anger number
---@param allowEarly boolean|nil
---@return boolean|nil
local function canSpawnAt(squad, anger, allowEarly)
	return (squad.minAnger <= anger and squad.maxAnger >= anger)
		or (allowEarly and mathMax(10, squad.minAnger - 30) <= anger and mathMax(40, squad.maxAnger - 30) >= anger)
end

---Picks a squad by weight, with one random call.
---@param pools table<string, PveSquadPool>
---@param kind "basic"|"special"|"healer"
---@param isAir boolean|nil
---@param surface "land"|"sea"|nil of the burrow; no matter for pools that are for both
---@param anger number
---@param allowEarly boolean|nil also super squads, which come up to 30 anger before their time
---@return PveSquad|nil squad nil when none can come at this anger
local function pickSquad(pools, kind, isAir, surface, anger, allowEarly)
	local air = isAir and "Air" or ""
	local pool = surface and pools[kind .. air .. SURFACE_SUFFIX[surface]] or pools[kind .. air]

	local candidates = allowEarly and pool.early or pool.regular
	if candidates.anger ~= anger then
		local count, totalWeight = 0, 0
		for _, squad in ipairs(pool) do
			if canSpawnAt(squad, anger, allowEarly) then
				count = count + 1
				candidates[count] = squad
				totalWeight = totalWeight + squad.weight
			end
		end
		candidates.anger, candidates.count, candidates.totalWeight = anger, count, totalWeight
	end
	if candidates.count == 0 then
		return nil
	end

	local ticket = mathRandom(1, candidates.totalWeight)
	for i = 1, candidates.count do
		local squad = candidates[i]
		ticket = ticket - squad.weight
		if ticket <= 0 then
			return squad
		end
	end
end

---@param settings table
---@param configNames table<string, string>
local function useNeutralNames(settings, configNames)
	for name, neutralName in pairs(configNames) do
		if settings[name] ~= nil then
			settings[neutralName], settings[name] = settings[name], nil
		end
	end
end

---@param squadRoles PveSquadRole[]
---@return table<string, PveSquadRole> roleByName
---@return table<UnitDefID, PveSquadRole> roleOfDef
local function buildRoles(squadRoles)
	local roleByName, roleOfDef = {}, {}
	for _, role in ipairs(squadRoles) do
		roleByName[role.name] = role
		if role.units == "canFly" then
			for unitDefID, def in ipairs(UnitDefs) do
				if def.canFly then
					roleOfDef[unitDefID] = role
				end
			end
		elseif role.units then
			for unitDefID in pairs(role.units) do
				roleOfDef[unitDefID] = role
			end
		end
	end
	return roleByName, roleOfDef
end

---Stops the load with the reason when a setting is missing or wrong, not in the middle of a game.
---@param config PveConfig
local function checkSections(config)
	local function checkSection(name, isValid)
		local value = config[name]
		if not isValid(value) then
			error(("spawn_defs: the setting %s is %s"):format(name, value == nil and "missing" or "wrong"))
		end
	end
	for name, isValid in pairs(SECTIONS) do
		checkSection(name, isValid)
	end
	if config.highValueTargets then
		for name, isValid in pairs(HIGH_VALUE_SECTIONS) do
			checkSection(name, isValid)
		end
	end
	if config.bossName then
		checkSection("bossRules", isTable)
		checkFields("bossRules", config.bossRules, BOSS_RULES_REQUIRED, BOSS_RULES_OPTIONAL)
	end
	checkFields("burrowRules", config.burrowRules, BURROW_RULES_REQUIRED, {})
	for name, row in pairs(config.burrowUnitsList) do
		if not UnitDefNames[name] then
			error(("spawn_defs: burrowUnitsList has an unknown unit %s"):format(name))
		end
		checkFields(name, row, BURROW_UNIT_REQUIRED, BURROW_UNIT_OPTIONAL)
	end
	if config.burrowOrder then
		local order = table.copy(config.burrowOrder)
		table.sort(order)
		if table.concat(order, " ") ~= table.concat(table.sortedKeys(config.burrowUnitsList), " ") then
			error("spawn_defs: burrowOrder does not have the same units as burrowUnitsList")
		end
	end
	for _, name in ipairs(PLACEMENTS) do
		local steps = config.placement[name]
		if not steps or #steps == 0 then
			error(("spawn_defs: placement has no steps for %s"):format(name))
		end
		for i, step in ipairs(steps) do
			checkFields(("step %d of the placement %s"):format(i, name), step, STEP_REQUIRED, STEP_OPTIONAL)
		end
	end
end

---The settings of a mode, with neutral names in the config, its difficulty rows and its turret rows.
---@param modeRow PveMode
---@return PveConfig
local function loadConfig(modeRow)
	local config = require(modeRow.config)
	useNeutralNames(config, modeRow.configNames)
	checkSections(config)
	for _, row in pairs(config.difficultyParameters) do
		useNeutralNames(row, modeRow.configNames)
	end
	for _, turret in pairs(config.turrets) do
		useNeutralNames(turret, modeRow.configNames)
		turret.maxAnger = turret.maxAnger or turret.minAnger + 100
	end
	config.gracePeriodInitial = config.gracePeriod
	config.squadPools = buildSquadPools(config.squadSpawnOptionsTable)
	config.roleByName, config.roleOfDef = buildRoles(config.squadRoles)
	return config
end

return {
	load = loadConfig,
	startWaveTypes = startWaveTypes,
	coolDownWaveTypes = coolDownWaveTypes,
	chooseWaveType = chooseWaveType,
	buildSquadPools = buildSquadPools,
	pickSquad = pickSquad,
}
