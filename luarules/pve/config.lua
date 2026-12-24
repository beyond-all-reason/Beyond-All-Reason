-- config.lua ------------------------------------------------------------------
-- What the horde modes read out of their spawn_defs file. No state of its own:
-- it is in the waveParameters and squad pools the functions are given.

local mathFloor = math.floor
local mathMax = math.max
local mathMin = math.min
local mathRandom = math.random

---@alias PveRange number|[number, number] a fixed number, or the lowest and highest one to roll

---@class PveWaveSettings
---@field waveSpecialPercentage PveRange|nil
---@field waveAirPercentage PveRange|nil
---@field waveSizeMultiplier PveRange|nil rolled in tenths
---@field waveTimeMultiplier PveRange|nil rolled in tenths

---@class PveWaveType : PveWaveSettings
---@field name string its key in waveParameters
---@field cooldown PveRange waves until this type can come again
---@field minAnger number|nil exclusive

---@class PveEarlyWave
---@field belowAnger number exclusive
---@field multiplierPerAnger number caps the size and time multipliers
---@field waveSpecialPercentage number
---@field waveAirPercentage number

---@class PveWaveRules
---@field baseCooldown PveRange waves until any wave type can come again
---@field healerChance number|nil chance of each burrow to add healers, on the first pass of a wave; config.spawnChance when nil
---@field defaultWave PveWaveSettings
---@field earlyWave PveEarlyWave|nil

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
		return mathRandom(mathFloor(range[1] * 10 + 0.5), mathFloor(range[2] * 10 + 0.5)) * 0.1
	end
	return range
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
			-- the old spawners roll air before special here, but special before air for the default wave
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

return {
	coolDownWaveTypes = coolDownWaveTypes,
	chooseWaveType = chooseWaveType,
	buildSquadPools = buildSquadPools,
	pickSquad = pickSquad,
}
