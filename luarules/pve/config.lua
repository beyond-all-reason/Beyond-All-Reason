-- config.lua ------------------------------------------------------------------
-- What the horde modes read out of their spawn_defs file. No state of its own:
-- the functions write the waveParameters they are given.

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

return {
	coolDownWaveTypes = coolDownWaveTypes,
	chooseWaveType = chooseWaveType,
}
