-- boss.lua --------------------------------------------------------------------
-- The bosses of a mode: when and where they come and with what escort, what they resist and what staggers them,
-- and what happens when the last one dies.

local PveFormulas = require("luarules/pve/formulas")

---@param pve PveContext
return function(pve)
	local AddUnitDamage = Spring.AddUnitDamage
	local GetTeamInfo = Spring.GetTeamInfo
	local GetTeamList = Spring.GetTeamList
	local GetUnitCommandCount = Spring.GetUnitCommandCount
	local GetUnitDefID = Spring.GetUnitDefID
	local GetUnitHealth = Spring.GetUnitHealth
	local GetUnitPosition = Spring.GetUnitPosition
	local KillTeam = Spring.KillTeam
	local SetUnitAlwaysVisible = Spring.SetUnitAlwaysVisible
	local SetUnitBlocking = Spring.SetUnitBlocking
	local SetUnitExperience = Spring.SetUnitExperience
	local SetUnitHealth = Spring.SetUnitHealth
	local SpawnCEG = Spring.SpawnCEG

	local mRandom = math.random
	local mathCeil = math.ceil
	local mathFloor = math.floor
	local mathMax = math.max
	local mathMin = math.min
	local mathSqrt = math.sqrt
	local tableCount = table.count

	local BOSS_SQUAD_LIFE = 999999 -- waves
	local MIN_START_HEALTH = 0.2 -- of its full health, which it has from tech anger 100 on
	local MINION_CHANCE_DIVISOR = 15 -- of config.spawnChance, each second

	local STAGGER_LIGHTNING = "scavradiation"
	local MAX_BOLTS = 256 -- all that can be shown at once
	local STAGGER_TIME_PER_DAMAGE = 0.0001 -- seconds that a hit takes off a stagger
	local STAGGER_TIME_STEP = 5 -- each stagger lasts this much longer than the one before
	local STAGGER_HEALTH_STEP = 1.1 -- and is this much harder to reach
	local PARALYZED = { paralyze = 16000000 }
	local NOT_PARALYZED = { paralyze = 0 }

	local config = pve.config
	local rules = config.bossRules -- a mode without a boss has none, and no config.bossName
	local pveTeamID, pveAllyTeamID = pve.pveTeamID, pve.pveAllyTeamID
	local burrows, bossIDs, bossStagger = pve.burrows, pve.bossIDs, pve.bossStagger
	local bosses = pve.bosses
	local resistances, statuses, playerDamages = bosses.resistances, bosses.statuses, bosses.playerDamages

	local isInfoChanged = true -- what the bossInfo param holds is no longer what `bosses` holds

	local staggerMultiplier = {}
	for unitDefID, def in ipairs(UnitDefs) do
		staggerMultiplier[unitDefID] = tonumber(def.customParams.bossstaggermultiplier) -- the engine lowercases the keys
	end
	local lastBoltFrame = {} ---@type table<UnitID, integer?> when a hit on a staggered boss showed one
	local ownsStagger = {} -- its unit script does it, and another gadget writes the params
	for unitDefID in pairs(pve.isBossDef) do
		ownsStagger[unitDefID] = UnitDefs[unitDefID].customParams.ownstagger ~= nil
	end

	-- Health of all bosses together, of which the dead ones have none left
	local function measureBosses()
		local totalHealth, totalMaxHealth, aliveMaxHealth = 0, 0, 0 ---@type number, number, number
		for bossID, status in pairs(statuses) do
			if status.isDead then
				totalMaxHealth = totalMaxHealth + (status.maxHealth or 0)
			else
				local health, maxHealth = GetUnitHealth(bossID --[[@as UnitID]]) -- a number as text will do
				if health then
					isInfoChanged = isInfoChanged or status.health ~= health or status.maxHealth ~= maxHealth
					status.health, status.maxHealth = health, maxHealth
					totalHealth = totalHealth + health
					totalMaxHealth = totalMaxHealth + maxHealth
					aliveMaxHealth = aliveMaxHealth + maxHealth
				end
			end
		end
		pve.aliveBossesMaxHealth = aliveMaxHealth
		pve.bossHealthPercentage = totalMaxHealth > 0 and mathFloor(0.5 + ((totalHealth / totalMaxHealth) * 100)) or 0
	end

	--------------------------------------------------------------------------------
	-- Spawn
	--------------------------------------------------------------------------------

	local function spawnEscort()
		for burrowID in pairs(burrows) do
			if rules.escorts and mRandom() < config.spawnChance then
				pve.SpawnRandomOffWaveSquad(burrowID, rules.escorts[mRandom(1, #rules.escorts)], 1)
			end
			pve.SpawnRandomOffWaveSquad(burrowID)
		end
	end

	local function createBoss(x, y, z)
		local bossID = pve.createUnit(UnitDefNames[config.bossName].id, x, y, z, nil, true)
		if not bossID then
			return -- updateSpawnBoss tries again in a second
		end
		pve.nSpawnedBosses = pve.nSpawnedBosses + 1
		local isFirst = pve.nSpawnedBosses == 1
		bossIDs[bossID] = true
		statuses[tostring(bossID)] = {}
		isInfoChanged = true

		pve.createSquad({ units = { bossID }, role = "raid", life = BOSS_SQUAD_LIFE })
		if isFirst then -- the next ones must not remove its escort
			pve.clearSpawnQueue()
		end
		pve.sendEvent("boss")
		local _, maxHealth = GetUnitHealth(bossID)
		SetUnitHealth(bossID, mathMax(maxHealth * (pve.techAnger * 0.01), maxHealth * MIN_START_HEALTH))
		SetUnitExperience(bossID, 0)
		measureBosses()
		pve.timeOfLastWave = pve.gameSeconds
		if rules.isBurrow then
			burrows[bossID] = true
			SetUnitBlocking(bossID, false, false)
		end
		if isFirst then
			spawnEscort()
		end
		pve.setRulesParam("bossHealth", pve.bossHealthPercentage) -- the interface shows it from now on
		pve.setRulesParam("bossFightStarted", 1)
		SetUnitAlwaysVisible(bossID, true)
	end

	-- Where a boss comes when there is no burrow: unseen, or not on radar at least, or just where it has room
	local function hiddenFrom(...)
		return {
			area = "startbox",
			tries = 90,
			hideFrom = { ... },
			flatRadius = 128,
			hideRadius = config.burrowSize,
			freeRadius = config.burrowSize * 0.25,
			edgeRadius = 256,
		}
	end
	local placement = {
		hiddenFrom("los", "air", "radar"),
		hiddenFrom("los", "air"),
		{ area = "startbox", tries = 100, flatRadius = 128, freeRadius = 128, edgeRadius = 128 },
	}
	local isSearching = false

	function pve.SpawnBoss()
		if isSearching then
			return
		end
		local bestScore, bestBurrowID = 0, nil ---@type integer, UnitID?
		for burrowID in pairs(burrows) do
			if not bossIDs[burrowID] then
				local score = mRandom(1, 1000)
				if score > bestScore then
					bestScore, bestBurrowID = score, burrowID
				end
			end
		end
		if bestBurrowID then
			createBoss(GetUnitPosition(bestBurrowID))
			return
		end

		isSearching = true
		pve.startSearch({
			steps = placement,
			spread = 0, -- also at the edge of the start box
			place = function(x, y, z)
				isSearching = false
				createBoss(x, y, z)
			end,
			fail = function()
				isSearching = false
			end,
		})
	end

	local function spawnMinionBursts()
		if rules.minionBursts == 0 then
			return
		end
		for bossID in pairs(bossIDs) do
			if mRandom() < config.spawnChance / MINION_CHANCE_DIVISOR then
				local unitDefID = GetUnitDefID(bossID) --[[@as UnitDefID]]
				for _ = 1, rules.minionBursts * config.bossSpawnMult do
					pve.queueMinions(bossID, unitDefID)
				end
			end
		end
	end

	function pve.updateSpawnBoss()
		if not config.bossName then
			return
		end
		local seconds = pve.gameSeconds
		local isEarly = seconds > config.gracePeriod + rules.earlySpawnDelay
			and seconds >= pve.noBossBefore
			and tableCount(burrows) <= 1
		if pve.bossAnger < 100 and not isEarly then
			return
		end
		if pve.nSpawnedBosses < pve.nTotalBosses then
			pve.SpawnBoss()
		elseif not bossStagger.currentlyStaggered then
			spawnMinionBursts()
		end
	end

	--------------------------------------------------------------------------------
	-- Stagger, and what is published each second
	--------------------------------------------------------------------------------

	local function strikeLightning(unitID, bolts, spread)
		local x, y, z = GetUnitPosition(unitID)
		---@cast x number
		for _ = 1, bolts do
			local boltX, boltZ = x + mRandom(-spread, spread), z + mRandom(-spread, spread)
			if GG.SpawnEnvironmentalLightning then
				GG.SpawnEnvironmentalLightning(STAGGER_LIGHTNING, boltX, y + 100, boltZ)
			else
				SpawnCEG(STAGGER_LIGHTNING .. "-lightning", boltX, y + 100, boltZ, 0, 0, 0)
			end
		end
	end

	local function paralyzeBosses(maxBolts, spread)
		local bolts = mathMin(maxBolts, mathCeil(MAX_BOLTS / tableCount(bossIDs)))
		for bossID in pairs(bossIDs) do
			AddUnitDamage(bossID, 0, 1600000)
			SetUnitHealth(bossID, PARALYZED)
			strikeLightning(bossID, bolts, spread)
		end
	end

	-- All bosses share one stagger health. At 0 they are paralyzed for a time, which damage shortens.
	local function updateStagger()
		if not bossStagger.currentlyStaggered then
			if bossStagger.CurrentHealth > 0 then
				for bossID in pairs(bossIDs) do
					SetUnitHealth(bossID, NOT_PARALYZED)
				end
			else
				bossStagger.currentlyStaggered = true
				bossStagger.CurrentTimer = bossStagger.Time
				paralyzeBosses(50, 1000)
			end
		end

		if bossStagger.currentlyStaggered then
			bossStagger.CurrentTimer = bossStagger.CurrentTimer - 1
			if bossStagger.CurrentTimer > 0 then
				paralyzeBosses(10, 500)
			else
				bossStagger.currentlyStaggered = false
				bossStagger.Time = bossStagger.Time + STAGGER_TIME_STEP
				bossStagger.CurrentTimer = bossStagger.Time
				bossStagger.Health = bossStagger.Health * STAGGER_HEALTH_STEP
				bossStagger.CurrentHealth = bossStagger.Health
			end
		end

		local share = bossStagger.currentlyStaggered and 1 - (bossStagger.CurrentTimer / bossStagger.Time)
			or bossStagger.CurrentHealth / bossStagger.Health
		pve.setRulesParam("bossStaggerPercentage", mathCeil(share * 100))
		pve.setRulesParam("bossStaggerActive", bossStagger.currentlyStaggered)
	end

	function pve.updateBossHealth()
		measureBosses()
		if next(bossIDs) then
			if not ownsStagger[UnitDefNames[config.bossName].id] then
				updateStagger()
			end
			for bossID in pairs(bossIDs) do
				if GetUnitCommandCount(bossID) == 0 and pve.isPveUnit(bossID) then
					pve.unitCowardCooldown[bossID] = nil
					pve.queueOrder(bossID)
				end
			end
		end
		pve.setRulesParam("bossHealth", pve.bossHealthPercentage)
		if isInfoChanged then
			isInfoChanged = false
			pve.setRulesParam("bossInfo", Json.encode(bosses))
		end
	end

	--------------------------------------------------------------------------------
	-- Damage
	--------------------------------------------------------------------------------

	function pve.resistDamage(unitID, damage, weaponDefID, attackerDefID)
		if not attackerDefID then
			return 1
		end
		if weaponDefID == -1 and damage > 1 then
			damage = 1
		end
		damage = damage * PveFormulas.damageToBossMult(pve.bossHealthPercentage)

		-- What hit one of the bosses before does less to all of them
		local key = tostring(attackerDefID)
		local resistance = resistances[key]
		if not resistance then
			resistance = { damage = PveFormulas.resistanceGain(damage, config.bossResistanceMult), notify = 0 }
			resistances[key] = resistance
		end
		local resistPercent = PveFormulas.resistancePercent(resistance.damage, pve.aliveBossesMaxHealth)
		if resistPercent > 0.5 and resistance.notify == 0 then
			pve.sendEvent("bossResistance", attackerDefID)
			resistance.notify = 1
		end

		local staggerLoss = PveFormulas.staggerDamage(damage, resistPercent)
		local multiplier = staggerMultiplier[attackerDefID] or 1
		if rules.staggerDivisor == "root" then
			staggerLoss = staggerLoss * multiplier / mathSqrt(pve.nTotalBosses)
		else
			staggerLoss = staggerLoss / pve.nTotalBosses * multiplier
		end
		bossStagger.CurrentHealth = bossStagger.CurrentHealth - staggerLoss

		damage = PveFormulas.resistedDamage(damage, resistPercent, bossStagger.currentlyStaggered)
		if bossStagger.currentlyStaggered then
			bossStagger.CurrentTimer = bossStagger.CurrentTimer - (damage * STAGGER_TIME_PER_DAMAGE)
			if lastBoltFrame[unitID] ~= pve.frame then -- hundreds of hits can come in one frame
				lastBoltFrame[unitID] = pve.frame
				strikeLightning(unitID, 1, 500)
			end
		end

		resistance.damage = resistance.damage + PveFormulas.resistanceGain(damage, config.bossResistanceMult)
		resistance.percent = resistPercent
		isInfoChanged = true
		return damage
	end

	function pve.onBossDamaged(unitID, damage, attackerTeam)
		if attackerTeam and attackerTeam ~= pveTeamID then
			local key = tostring(attackerTeam)
			playerDamages[key] = (playerDamages[key] or 0) + damage
			isInfoChanged = true
		end
	end

	--------------------------------------------------------------------------------
	-- Death
	--------------------------------------------------------------------------------

	local function startNextRound()
		pve.updateDifficultyForSurvival()
		pve.nSpawnedBosses = 0
		pve.nKilledBosses = 0
		pve.nTotalBosses = pve.nTotalBosses + rules.extraPerLoop
		pve.setRulesParam("bossesKilled", 0)
		pve.setRulesParam("bossesTotal", pve.nTotalBosses)
		pve.aliveBossesMaxHealth = 0
		pve.bossHealthPercentage = 0
		for key in pairs(resistances) do
			resistances[key] = nil
		end
		for key in pairs(statuses) do
			statuses[key] = nil
		end
	end

	local function loseGame()
		pve.gameOver = pve.frame -- first: KillTeam destroys the units of the team before it returns
		KillTeam(pveTeamID)
		for _, teamID in ipairs(GetTeamList(pveAllyTeamID) or {}) do
			local _, _, isDead = GetTeamInfo(teamID, false)
			if not isDead then
				KillTeam(teamID)
			end
		end
	end

	function pve.onBossDestroyed(unitID)
		bossIDs[unitID] = nil
		lastBoltFrame[unitID] = nil
		local status = statuses[tostring(unitID)]
		status.isDead, status.health = true, 0
		isInfoChanged = true
		pve.nKilledBosses = pve.nKilledBosses + 1
		pve.setRulesParam("bossesKilled", pve.nKilledBosses)
		if pve.nKilledBosses < pve.nTotalBosses or pve.gameOver then
			return
		end

		-- together with bossesKilled: the interface compares them
		pve.setRulesParam("bossFightStarted", 0)
		pve.setRulesParam("bossAnger", 0)
		pve.setRulesParam("techAnger", 0)
		pve.setRulesParam("bossHealth", 0)
		if pve.options.endless then
			startNextRound()
		else
			loseGame()
		end
	end
end
