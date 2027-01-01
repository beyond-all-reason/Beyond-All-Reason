-- anger.lua -------------------------------------------------------------------
-- How dangerous the PvE team is: tech anger (what it can send), boss anger (when the boss comes), and the settings
-- that go by the difficulty and the number of player teams.

local PveFormulas = require("luarules/pve/formulas")

---@param pve PveContext
return function(pve)
	local GetGameRulesParam = Spring.GetGameRulesParam
	local GetUnitTeam = Spring.GetUnitTeam

	local mathCeil = math.ceil
	local mathClamp = math.clamp
	local mathFloor = math.floor
	local mathMax = math.max
	local mathMin = math.min

	local AGGRESSION_DECAY = 0.995 -- per second
	local XP_PER_BURROW_KILL = 1.01 -- maxXP is multiplied by it
	local MAX_TEAMS_FOR_BURROWS = 8

	-- What each round of an endless game after the last difficulty adds to these settings
	local STEP_AFTER_LAST_DIFFICULTY = {
		damageMod = 0.25,
		healthMod = 0.25,
		bossResistanceMult = 0.5,
		spawnMultiplier = 1,
	}

	local config, options, mode = pve.config, pve.options, pve.mode
	local pveTeamID = pve.pveTeamID
	local burrows, waveParameters, bossStagger = pve.burrows, pve.waveParameters, pve.bossStagger

	local isBuilding = {}
	for unitDefID, def in ipairs(UnitDefs) do
		isBuilding[unitDefID] = def.isBuilding or nil
	end

	--------------------------------------------------------------------------------
	-- Player teams
	--------------------------------------------------------------------------------

	local playerTeams = {} -- living ones
	local startTeamCount, deadTeamCount = 0, 0

	local function updateTeamCounts()
		pve.waveTeamCount = startTeamCount - config.teamDeathScaling.waves * deadTeamCount
		pve.limitTeamCount = startTeamCount - config.teamDeathScaling.limits * deadTeamCount
	end

	for _, teamID in ipairs(Spring.GetTeamList() or {}) do
		local _, _, isDead, _, _, allyTeamID = Spring.GetTeamInfo(teamID, false)
		---@cast isDead +boolean
		if
			teamID ~= Spring.GetGaiaTeamID()
			and allyTeamID ~= pve.pveAllyTeamID -- putAlliesInPveTeam removes the other teams of it
			and not BAR.Utilities.IsPvETeam(teamID)
		then
			startTeamCount = startTeamCount + 1
			if isDead then -- before a reload
				deadTeamCount = deadTeamCount + 1
			else
				playerTeams[teamID] = true
			end
		end
	end
	updateTeamCounts()

	--------------------------------------------------------------------------------
	-- Difficulty
	--------------------------------------------------------------------------------

	local function updatePlayerScaling()
		local share, multiplier, teams = config.perPlayerMultiplier, config.spawnMultiplier, pve.waveTeamCount
		local burrowTeams = mathMin(teams, MAX_TEAMS_FOR_BURROWS)
		pve.maxBurrows = PveFormulas.scaleByPlayers(config.maxBurrows, share, burrowTeams) * multiplier
		pve.maxWaveSize = PveFormulas.scaleByPlayers(config.maxUnits, share, teams) * multiplier
		pve.minWaveSize = PveFormulas.scaleByPlayers(config.minUnits, share, teams) * multiplier
	end

	function pve.onTeamDied(teamID)
		if playerTeams[teamID] then
			playerTeams[teamID] = nil
			deadTeamCount = deadTeamCount + 1
			updateTeamCounts()
			updatePlayerScaling()
		end
	end

	local function applyDifficulty(row) -- without a row at load
		if row then
			for key, value in pairs(row) do
				config[key] = value
			end
		end
		pve.bossSecond = config.bossTime + config.gracePeriod
		pve.turretInterval = mathCeil(config.turretSpawnRate) * 30
		updatePlayerScaling()
		pve.currentMaxWaveSize = pve.minWaveSize

		bossStagger.Health = config.bossStagger.health
		bossStagger.CurrentHealth = config.bossStagger.health - 1
		bossStagger.Time = config.bossStagger.time
		bossStagger.CurrentTimer = config.bossStagger.time + 1
		bossStagger.currentlyStaggered = false

		pve.setRulesParam("bossAngerGainBase", 100 / config.bossTime)
	end

	function pve.updateDifficultyForSurvival()
		pve.bossAnger = 0
		pve.techAnger = 0
		waveParameters.waveTechAnger = 0
		pve.playerAggression = 0
		pve.bossAngerAggressionLevel = 0
		pve.pastFirstBoss = true
		pve.setRulesParam("bossAnger", 0)
		pve.setRulesParam("techAnger", 0)

		pve.endlessLoopCounter = pve.endlessLoopCounter + 1
		local nextRow = config.difficultyParameters[pve.difficultyCounter + 1] ---@type table?
		if nextRow then
			pve.difficultyCounter = pve.difficultyCounter + 1
		end
		local row = table.shallowCopy(config.difficultyParameters[pve.difficultyCounter])
		if not nextRow then
			for key, step in pairs(STEP_AFTER_LAST_DIFFICULTY) do
				row[key] = config[key] + step
			end
		end
		row.bossTime = mathCeil(row.bossTime / (pve.endlessLoopCounter / 2))
		row.gracePeriod = pve.gameSeconds - 1
		applyDifficulty(row)
	end

	--------------------------------------------------------------------------------
	-- Anger
	--------------------------------------------------------------------------------

	local function updateTechAnger()
		local techStart =
			PveFormulas.techAngerStart(config.gracePeriodInitial, options.gracePeriodMult, pve.pastFirstBoss)
		local bossSecond = pve.bossSecond / options.bossTimeMult
		pve.techAnger = PveFormulas.techAnger(pve.gameSeconds, techStart, bossSecond, config.economyScale)
	end

	function pve.updateAnger()
		local seconds = pve.gameSeconds
		pve.playerAggression = pve.playerAggression * AGGRESSION_DECAY
		pve.setRulesParam("playerAggressionLevel", mathFloor(pve.playerAggression))

		-- with the tech anger of the last second
		local bossFightScale = pve.nSpawnedBosses > 0 and config.bossFightWaveSizeScale or nil
		pve.currentMaxWaveSize = PveFormulas.waveSize(pve.minWaveSize, pve.maxWaveSize, pve.techAnger, bossFightScale)

		updateTechAnger()
		if not config.waveRules.keepsWaveAnger then
			local scale = 1 ---@type number?
			if mode.difficultyScale then
				scale = mode.difficultyScale()
			end
			if scale then
				waveParameters.waveTechAnger = mathMin(999, pve.techAnger * scale)
			end
		end

		if seconds < config.gracePeriod then
			pve.bossAnger = 0
			local burrowsAtItsEnd = mathMax(4, 2 * mathMin(pve.limitTeamCount, MAX_TEAMS_FOR_BURROWS))
			pve.minBurrows = mathCeil(burrowsAtItsEnd * (seconds / config.gracePeriodInitial))
		else
			if pve.nSpawnedBosses == 0 then
				local angerByTime = PveFormulas.bossAngerByTime(seconds, config.gracePeriod, pve.bossSecond)
				local angerByAggression = pve.bossAngerAggressionLevel
				local bossAnger = config.roundsAggression and mathCeil(angerByTime + angerByAggression)
					or mathCeil(angerByTime) + angerByAggression
				pve.bossAnger = mathClamp(bossAnger, 0, 100)
				pve.minBurrows = 1
			else
				pve.bossAnger = 100
				pve.minBurrows = options.endless and 4 or 1
			end
			local aggressionGain = PveFormulas.aggressionGain(pve.playerAggression, config.bossTime)
			pve.bossAngerAggressionLevel = pve.bossAngerAggressionLevel + aggressionGain
			pve.setRulesParam("bossAngerGainAggression", aggressionGain)
		end
		pve.setRulesParam("bossAnger", mathFloor(pve.bossAnger))
		pve.setRulesParam("techAnger", mathFloor(pve.techAnger))
	end

	--------------------------------------------------------------------------------
	-- Kills
	--------------------------------------------------------------------------------

	local function countKill(name)
		local param = pve.names.rulesParams[name] ---@type string?
		if param then
			pve.setRulesParam(name, (GetGameRulesParam(param) or 0) + 1)
		end
	end

	function pve.onBurrowKilled(attackerID)
		if not pve.gameOver and attackerID and GetUnitTeam(attackerID) ~= pveTeamID then
			pve.playerAggression = pve.playerAggression + config.angerBonus / config.spawnMultiplier
			config.maxXP = config.maxXP * XP_PER_BURROW_KILL
		end
	end

	function pve.onPveUnitDestroyed(unitID, unitDefID, attackerID)
		countKill("unitKills")
		if pve.gameOver then
			return
		end
		if burrows[unitID] then
			countKill("burrowKills")
			if not pve.bossIDs[unitID] then
				pve.onBurrowKilled(attackerID)
			end
		elseif isBuilding[unitDefID] and attackerID and GetUnitTeam(attackerID) ~= pveTeamID then
			local aggression = config.angerBonus / config.spawnMultiplier
			pve.playerAggression = pve.playerAggression + (aggression * config.buildingAngerShare)
		end
	end

	--------------------------------------------------------------------------------

	applyDifficulty()
	updateTechAnger() -- not 0 after a reload, and the size of the next wave goes by it
	pve.setRulesParam("bossTime", pve.bossSecond)
	pve.setRulesParam("bossAnger", 0)
	pve.setRulesParam("techAnger", pve.techAnger)
	pve.setRulesParam("gracePeriod", config.gracePeriod)
	pve.setRulesParam("difficulty", config.difficulty)
	pve.setRulesParam("bossAngerGainAggression", 0)
	pve.setRulesParam("bossAngerGainEco", 0) -- the interface adds it to the others
	pve.setRulesParam("bossFightStarted", 0)
end
