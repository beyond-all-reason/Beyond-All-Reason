-- debug.lua -------------------------------------------------------------------
-- The dev commands /luarules pve <command>, for cheats or the devhelpers permission.
-- A start script can run them: debugcommands = 1:cheat|300:luarules pve skip 10|400:luarules pve wave airWave

local PveFormulas = require("luarules/pve/formulas")

local USAGE = "status | queues | squad <squadID> | squad unit <unitID> | preview <anger> [difficulty] | wave [type] "
	.. "| skip <minutes> | boss | burrow"

---@param pve PveContext
return function(pve)
	local config = pve.config
	local squadsTable = pve.squadsTable
	local formatSI = string.formatSI -- %g prints every digit of a 32-bit float: 0.3 as 0.30000001

	local callerID ---@type PlayerID

	-- to the caller alone: it would tell the players of a live game what comes next
	local function say(text, ...)
		Spring.SendMessageToPlayer(callerID, "[pve] " .. text:format(...))
	end

	local function sayToAll(text, ...)
		Spring.Echo("[pve] " .. text:format(...))
	end

	local function isAuthorized(playerID)
		if Spring.IsCheatingEnabled() then
			return true
		end
		local playerName, _, isSpectator = Spring.GetPlayerInfo(playerID, false)
		local accountID = BAR.Utilities.GetAccountID(playerID)
		if not isSpectator or Spring.GetGameRulesParam("IsPlayerAccount" .. accountID) then
			return false -- it would be cheating
		end
		local devhelpers = _G.permissions and _G.permissions.devhelpers
		return devhelpers and (devhelpers[accountID] or devhelpers[playerName]) or false
	end

	--------------------------------------------------------------------------------
	-- Looking
	--------------------------------------------------------------------------------

	local function status()
		local difficultyName = table.getKeyOf(config.difficulties, pve.difficultyCounter)
		say(
			"second %d (%d of it skipped), grace period until %d, boss time %d%s",
			pve.gameSeconds,
			pve.timeOffset,
			config.gracePeriod,
			pve.bossSecond,
			pve.gameOver and ", GAME OVER" or ""
		)
		say(
			"tech anger %d (%d for waves), boss anger %d, aggression %.1f",
			pve.techAnger,
			pve.waveParameters.waveTechAnger,
			pve.bossAnger,
			pve.playerAggression
		)
		say(
			"difficulty %s, round %d, player teams: %s for waves, %s for limits",
			difficultyName or pve.difficultyCounter,
			pve.endlessLoopCounter,
			formatSI(pve.waveTeamCount),
			formatSI(pve.limitTeamCount)
		)
		say(
			"burrows %d (%d to %d), units %d of %d",
			table.count(pve.burrows),
			pve.minBurrows,
			pve.maxBurrows,
			Spring.GetTeamUnitCount(pve.pveTeamID),
			(Spring.GetTeamMaxUnits(pve.pveTeamID))
		)
		local waveInterval = config.spawnRate * (pve.waveParameters.waveTimeMultiplier or 1)
		local nextWave = math.max(config.gracePeriodInitial + 5, pve.timeOfLastWave + waveInterval) -- as in tryWave
		say(
			"wave size %d (%d to %d), the next wave comes in %d s at the earliest",
			pve.currentMaxWaveSize,
			pve.minWaveSize,
			pve.maxWaveSize,
			math.max(0, math.ceil(nextWave - pve.gameSeconds))
		)
		local bossState = ""
		if next(pve.bossIDs) then
			local staggered = pve.bossStagger.currentlyStaggered and ", staggered" or ""
			bossState = (", health %d%%%s"):format(pve.bossHealthPercentage, staggered)
		end
		say("bosses: %d of %d spawned, %d killed%s", pve.nSpawnedBosses, pve.nTotalBosses, pve.nKilledBosses, bossState)
	end

	local function queues()
		for _, queue in ipairs({ pve.orderQueue, pve.deathQueue, unpack(pve.mode.queues or {}) }) do
			local rate = math.max(queue.perFrame, queue.minItems)
			say("%s: %d waiting, up to %d per frame", queue.name, queue.pending, rate)
		end
		local squadCount = #pve.spawnQueue - pve.spawnQueueIndex + 1
		say("spawnQueue: %d units in %d squads, %d per frame", pve.spawnPending, squadCount, pve.waveSpawnsPerFrame)
		say("searches: %d, %d places per frame", #pve.searches, pve.budgets.positionTests)
		say("%s: %d units per %d frames", pve.idleSweep.name, pve.mobileUnits.count, pve.idleSweep.periodFrames)
		say("%s: %d squads per %d frames", pve.squadSweep.name, #squadsTable, pve.squadSweep.periodFrames)
	end

	local function squad(words)
		local squadID = tonumber(words[2]) --[[@as integer?]]
		if words[2] == "unit" then
			local unitID = tonumber(words[3]) --[[@as integer]]
			squadID = pve.unitSquadTable[unitID]
		end
		local row = squadID and squadsTable[squadID]
		if not row then
			say("no such squad, there are %d", #squadsTable)
			return
		end

		local flags = {}
		for _, flag in ipairs({ "squadExpired", "squadRegroupEnabled", "squadRegrouping", "isFilling" }) do
			flags[#flags + 1] = row[flag] and flag or nil
		end
		say("squad %d: %s, %d waves left %s", squadID, row.squadRole, row.squadLife, table.concat(flags, " "))

		local names = {}
		local idle, waiting, reacting = 0, 0, 0
		for _, unitID in ipairs(row.squadUnits) do
			local name = UnitDefs[Spring.GetUnitDefID(unitID)].name
			names[name] = (names[name] or 0) + 1
			idle = idle + (Spring.GetUnitCommandCount(unitID) == 0 and 1 or 0)
			waiting = waiting + (pve.orderPending[unitID] and 1 or 0)
			reacting = reacting + (pve.unitCowardCooldown[unitID] and 1 or 0)
		end
		for _, name in ipairs(table.sortedKeys(names)) do
			say("  %d %s", names[name], name)
		end
		say("  %d without an order, %d in the order queue, %d reacting to a hit", idle, waiting, reacting)

		local targetID = pve.unitTargetPool[squadID]
		if row.target then
			local what = targetID and "unit " .. targetID or "no unit"
			say("  target: %s, near %d, %d", what, row.target.x, row.target.z)
		end
		if row.goalX then
			say("  order: %s to %d, %d", row.orderRole, row.goalX, row.goalZ)
		end
	end

	local function rangeText(range)
		return type(range) == "table" and formatSI(range[1]) .. "-" .. formatSI(range[2]) or formatSI(range)
	end

	local function previewPool(name, anger, spawnChance)
		local squads, totalWeight = {}, 0
		for _, option in ipairs(config.squadPools[name]) do
			if option.minAnger <= anger and option.maxAnger >= anger then
				squads[#squads + 1] = option
				totalWeight = totalWeight + option.weight
			end
		end
		say("%s: %d squads", name, #squads)
		for _, option in ipairs(squads) do
			local units, average = {}, 0 ---@type string[], number
			for i, entry in ipairs(option.units) do
				units[i] = entry.count .. " " .. entry.unit
				average = average + 1 + (entry.count - 1) * spawnChance -- one always comes, see queueSquad
			end
			local odds = option.weight / totalWeight * 100
			say("  %.1f%% %s (%.1f units on average)", odds, table.concat(units, " + "), average)
		end
	end

	local function previewCommanders(name, anger)
		local options = config.squadSpawnOptionsTable[name]
		if options then
			local names = {}
			for _, unitName in ipairs(table.sortedKeys(options)) do
				if options[unitName].minAnger <= anger and options[unitName].maxAnger >= anger then
					names[#names + 1] = unitName
				end
			end
			say("%s: %d of them, %s", name, #names, table.concat(names, " "))
		end
	end

	local function preview(words)
		local anger = tonumber(words[2])
		local row = config ---@type table<string, any>
		if words[3] then
			row = config.difficultyParameters[config.difficulties[words[3]] or tonumber(words[3])]
		end
		if not anger or not row then
			say("usage: preview <anger> [%s]", table.concat(table.sortedKeys(config.difficulties), " | "))
			return
		end

		local share, teams = row.perPlayerMultiplier, pve.waveTeamCount
		local minWaveSize = PveFormulas.scaleByPlayers(row.minUnits, share, teams) * config.spawnMultiplier
		local maxWaveSize = PveFormulas.scaleByPlayers(row.maxUnits, share, teams) * config.spawnMultiplier
		local size = PveFormulas.waveSize(minWaveSize, maxWaveSize, anger)
		local default = config.waveRules.defaultWave
		say("tech anger %s, %s player teams, spawn chance %s", words[2], formatSI(teams), formatSI(row.spawnChance))
		say("a wave has %d units, times %s", size, rangeText(default.waveSizeMultiplier))
		local earlyWave = config.waveRules.earlyWave
		local isEarly = earlyWave and math.max(1, anger) < earlyWave.belowAnger -- as in chooseWaveType
		if isEarly then
			say("  early wave: times %s at most", formatSI(math.max(1, anger) * earlyWave.multiplierPerAnger))
		end
		for _, waveType in ipairs(config.waveTypes) do
			if not isEarly and (not waveType.minAnger or anger > waveType.minAnger) then
				say(
					"  %s: times %s",
					waveType.name,
					rangeText(waveType.waveSizeMultiplier or default.waveSizeMultiplier)
				)
			end
		end
		for _, name in ipairs(table.sortedKeys(config.squadPools)) do
			previewPool(name, anger, row.spawnChance)
		end
		for _, name in ipairs({ "commanders", "decoyCommanders" }) do
			previewCommanders(name, anger)
		end
	end

	--------------------------------------------------------------------------------
	-- Doing
	--------------------------------------------------------------------------------

	local function wave(words)
		if pve.spawnPending > 0 then
			say("%d units of the last wave are still to come", pve.spawnPending)
			return
		elseif not next(pve.burrows) then
			say("no burrow, no wave")
			return
		end

		local rules, waveParameters = config.waveRules, pve.waveParameters
		local baseCooldown = waveParameters.baseCooldown
		if words[2] then
			local waveType
			for _, row in ipairs(config.waveTypes) do
				waveType = row.name == words[2] and row or waveType
			end
			if not waveType then
				say("no wave type %s", words[2])
				return
			end
			-- For this one wave the type is the default, and no other type can come.
			config.waveRules = table.merge(rules, { defaultWave = table.merge(rules.defaultWave, waveType) })
			config.waveRules.earlyWave = nil
			waveParameters.baseCooldown = 2
		end
		local count = pve.Wave()
		if words[2] then
			config.waveRules = rules
			waveParameters.baseCooldown = baseCooldown
		end
		pve.timeOfLastWave = pve.gameSeconds
		sayToAll("a wave of %d units", count or 0)
	end

	local function skip(words)
		local minutes = tonumber(words[2])
		if not minutes or minutes <= 0 then
			say("usage: skip <minutes>")
			return
		end
		pve.timeOffset = pve.timeOffset + minutes * 60
		pve.gameSeconds = pve.gameSeconds + minutes * 60
		sayToAll("it is second %d now", pve.gameSeconds)
	end

	local function boss()
		if pve.nSpawnedBosses >= pve.nTotalBosses then
			say("all %d bosses have come", pve.nTotalBosses)
			return
		end
		pve.SpawnBoss()
		sayToAll("boss requested")
	end

	local function burrow()
		pve.SpawnBurrow()
		sayToAll("burrow requested, it comes when a place is found")
	end

	--------------------------------------------------------------------------------

	local commands = {
		status = status,
		queues = queues,
		squad = squad,
		preview = preview,
		wave = wave,
		skip = skip,
		boss = boss,
		burrow = burrow,
	}
	local changesGame = { wave = true, skip = true, boss = true, burrow = true }

	function pve.debugCommand(_, _, words, playerID)
		callerID = playerID
		local command = words[1]
		if not isAuthorized(playerID) then
			say("needs /cheat or the devhelpers permission")
		elseif not commands[command] then
			say(USAGE)
		elseif pve.gameOver and changesGame[command] then
			say("the game is over")
		else
			commands[command](words)
		end
		return true
	end
end
