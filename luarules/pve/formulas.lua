-- formulas.lua ----------------------------------------------------------------
-- The maths of the horde modes: every function depends on its arguments alone.
-- Numbers are 32-bit in the engine, so the order of the operations matters.

local mathCeil = math.ceil
local mathClamp = math.clamp
local mathMax = math.max
local mathMin = math.min

---What a config number of one team becomes with more teams.
---@param base number
---@param share number the part of base that is multiplied by the teams
---@param teams number
---@return number
local function scaleByPlayers(base, share, teams)
	return (base * (1 - share)) + (base * share) * teams
end

---The game second at which tech anger leaves 0. A longer grace period does not hold it back.
---@param gracePeriod number seconds, with gracePeriodMult in it
---@param gracePeriodMult number the mod option
---@param pastFirstBoss boolean only of an endless game
---@return number
local function techAngerStart(gracePeriod, gracePeriodMult, pastFirstBoss)
	if pastFirstBoss or gracePeriodMult <= 1 then
		return gracePeriod
	end
	return gracePeriod / gracePeriodMult
end

---@param seconds number game time
---@param startSecond number see techAngerStart
---@param bossSecond number game time at which it is 100 when economyScale is 1
---@param economyScale number half of it counts
---@return number 0 to 999, whole
local function techAnger(seconds, startSecond, bossSecond, economyScale)
	local anger = (seconds - startSecond) / (bossSecond - startSecond) * 100
	return mathClamp(mathCeil(anger * ((economyScale * 0.5) + 0.5)), 0, 999)
end

---The part of boss anger that comes with time. The caller adds what aggression added, rounds and limits it.
---@param seconds number game time
---@param gracePeriod number seconds
---@param bossSecond number game time at which the boss comes without aggression
---@return number 0 at the end of the grace period, 100 at bossSecond, not limited to that
local function bossAngerByTime(seconds, gracePeriod, bossSecond)
	return (seconds - gracePeriod) / (bossSecond - gracePeriod) * 100
end

---What aggression adds to boss anger each second.
---@param playerAggression number
---@param bossTime number seconds from the end of the grace period to the boss
---@return number
local function aggressionGain(playerAggression, bossTime)
	return (playerAggression * 0.01) / (bossTime / 3600)
end

---@param minWaveSize number at tech anger 0
---@param maxWaveSize number at tech anger 100, larger above it
---@param anger number tech anger
---@param bossFightScale number|nil percent, only while there is a boss fight
---@return number
local function waveSize(minWaveSize, maxWaveSize, anger, bossFightScale)
	local size = minWaveSize + mathCeil((anger * 0.01) * (maxWaveSize - minWaveSize))
	if bossFightScale then
		return mathCeil(size * (bossFightScale * 0.01))
	end
	return size
end

---How many turrets of a type may stand before no more of them are placed.
---@param maxExisting number at anger 100, or at maxAnger when that is lower; above 100 more may stand
---@param minAnger number
---@param maxAnger number
---@param anger number from minAnger to maxAnger
---@return number
local function allowedTurrets(maxExisting, minAnger, maxAnger, anger)
	if anger <= 100 then
		return mathCeil(maxExisting * ((anger - minAnger) / mathMin(100 - minAnger, maxAnger - minAnger)))
	end
	return mathCeil(maxExisting * (anger * 0.01))
end

---@param healthPercent number of all bosses together
---@return number
local function damageToBossMult(healthPercent)
	if healthPercent > 50 then
		return 2
	elseif healthPercent > 25 then
		return 1
	elseif healthPercent > 10 then
		return 0.75
	elseif healthPercent > 5 then
		return 0.5
	end
	return 0.25
end

---@param healthPercent number of all bosses together
---@return number
local function damageByBossMult(healthPercent)
	if healthPercent > 50 then
		return 0.25
	elseif healthPercent > 25 then
		return 0.5
	elseif healthPercent > 10 then
		return 0.75
	elseif healthPercent > 5 then
		return 1
	end
	return 2
end

---What a hit adds to the damage that the bosses remember of a unit type.
---@param damage number
---@param resistanceMult number
---@return number
local function resistanceGain(damage, resistanceMult)
	return damage * 5 * resistanceMult
end

---@param rememberedDamage number see resistanceGain
---@param aliveBossesMaxHealth number
---@return number 0 to 0.95
local function resistancePercent(rememberedDamage, aliveBossesMaxHealth)
	return mathMin(rememberedDamage / aliveBossesMaxHealth, 0.95)
end

---@param damage number
---@param resistPercent number 0 to 0.95
---@param isStaggered boolean the resistance counts half
---@return number
local function resistedDamage(damage, resistPercent, isStaggered)
	if isStaggered then
		return damage - (damage * resistPercent * 0.5)
	end
	return damage - (damage * resistPercent)
end

---What a hit takes off the stagger health of a single boss: a quarter to all of the damage, less than all of it only
---above a resistance of a half. The caller applies the multiplier of the attacker and the number of bosses.
---@param damage number before resistance
---@param resistPercent number 0 to 0.95
---@return number
local function staggerDamage(damage, resistPercent)
	return mathMax(damage * 0.25, mathMin(damage * (1 - resistPercent) * 2, damage))
end

return {
	scaleByPlayers = scaleByPlayers,
	techAngerStart = techAngerStart,
	techAnger = techAnger,
	bossAngerByTime = bossAngerByTime,
	aggressionGain = aggressionGain,
	waveSize = waveSize,
	allowedTurrets = allowedTurrets,
	damageToBossMult = damageToBossMult,
	damageByBossMult = damageByBossMult,
	resistanceGain = resistanceGain,
	resistancePercent = resistancePercent,
	resistedDamage = resistedDamage,
	staggerDamage = staggerDamage,
}
