-- Scavengers run here only with this key in the start script, else in scav_spawner_defense.lua
if not BAR.Utilities.Gametype.IsRaptors() and Spring.GetModOptions().pve_rework ~= "1" then
	return false
end

local GADGET_NAME = "PvE Spawner Defense"

local modeRow ---@type PveMode?
for _, row in ipairs(require("common/pve_modes")) do
	if BAR.Utilities.Gametype[row.gametype]() then
		if modeRow then
			Spring.Log(GADGET_NAME, LOG.WARNING, "More than one PvE mode in this game, no spawner runs")
			return false
		end
		modeRow = row
	end
end
if not modeRow then
	return false
end

local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = GADGET_NAME,
		desc = "Spawns and commands the enemies of the PvE modes",
		author = "TheFatController/quantum, Damgam",
		date = "27 February, 2012",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

if gadgetHandler:IsSyncedCode() then
	-- Per frame, delays and periods in frames
	---@type PveBudgets
	local budgets = {
		orders = { perFrame = 100, maxDelay = 30 }, -- GiveOrderToUnit calls
		spawns = { perFrame = 2, maxDelay = 200 }, -- units; a wave also takes at most a third of the time to the next one
		kills = { perFrame = 3, maxDelay = 300 },
		positionTests = 24,
		idleUnitsPeriod = 60,
		squadsPeriod = 150,
		reservedUnits = 200, -- unit slots for bosses, burrows and replacements; pve_boss_drones.lua leaves 100 of them free
	}

	local drain = require("luarules/gadgets/include/work_queue").drain
	local config = require("luarules/pve/config").load(modeRow)
	local pve = require("luarules/pve/context")(modeRow, config, budgets) ---@type PveContext

	local ipairs = ipairs
	local pveTeamID, pveAllyTeamID = pve.pveTeamID, pve.pveAllyTeamID
	local bossIDs, burrows = pve.bossIDs, pve.burrows
	local mode = pve.mode

	--------------------------------------------------------------------------------
	-- Interface
	--------------------------------------------------------------------------------

	function pve.setRulesParam(name, value)
		local param = modeRow.rulesParams[name] ---@type string?
		if param then
			Spring.SetGameRulesParam(param, value)
		end
	end

	function pve.sendEvent(name, number, tech)
		SendToUnsynced(modeRow.event, modeRow.eventTypes[name], number, tech)
	end

	local FILES = {
		"luarules/pve/units",
		"luarules/pve/squads",
		"luarules/pve/anger",
		"luarules/pve/burrows",
		"luarules/pve/waves",
		"luarules/pve/boss",
		"luarules/pve/behaviours",
		modeRow.modeFile,
		"luarules/pve/debug",
	}
	for _, path in ipairs(FILES) do
		require(path)(pve)
	end

	--------------------------------------------------------------------------------
	-- Teams
	--------------------------------------------------------------------------------

	local function removeTeam(teamID)
		for _, unitID in ipairs(Spring.GetTeamUnits(teamID) or {}) do
			pve.killUnit(unitID, false, true)
		end
		Spring.KillTeam(teamID)
	end

	-- Leaves one team in the PvE ally team, the players and AIs of the others lose theirs.
	local function putAlliesInPveTeam()
		for _, playerID in ipairs(Spring.GetPlayerList() or {}) do
			local _, _, isSpectator, teamID, allyTeamID = Spring.GetPlayerInfo(playerID, false)
			if allyTeamID == pveAllyTeamID and not isSpectator then
				Spring.AssignPlayerToTeam(playerID, pveTeamID)
				removeTeam(teamID)
			end
		end

		for _, teamID in ipairs(Spring.GetTeamList(pveAllyTeamID) or {}) do
			local _, _, _, isAI = Spring.GetTeamInfo(teamID, false)
			if teamID ~= pveTeamID and (isAI or Spring.GetTeamLuaAI(teamID)) then
				removeTeam(teamID)
			end
		end
	end

	local function removeStartUnits()
		for _, unitID in ipairs(Spring.GetTeamUnits(pveTeamID) or {}) do
			pve.killUnit(unitID, false, true)
		end
	end

	--------------------------------------------------------------------------------
	-- Call-ins
	--------------------------------------------------------------------------------

	function gadget:Initialize()
		GG.PvE = { HoldUnit = pve.holdUnit }
		gadgetHandler:AddChatAction("pve", pve.debugCommand, "")
		if pve.frame > 0 then -- a reload, no GameStart follows
			pve.rebuild()
			pve.SetInitialSpawnBox()
			if mode.rebuild then
				mode.rebuild()
			end
		end
	end

	function gadget:Shutdown()
		GG.PvE = nil
		gadgetHandler:RemoveChatAction("pve")
	end

	function gadget:GameStart()
		pve.SetInitialSpawnBox()
	end

	function gadget:GameFrame(n)
		pve.frame, pve.gameSeconds = n, n / 30 + pve.timeOffset
		if n == 1 then
			putAlliesInPveTeam()
			removeStartUnits()
		end
		if mode.GameFrame then
			mode.GameFrame(n)
		end
		if pve.gameOver then
			return
		end

		pve.announceFirstWave()
		if n % 30 == 16 then
			tracy.ZoneBeginN("pveEachSecond")
			pve.updateAnger()
			pve.updateSpawnBoss()
			pve.updateBossHealth()
			pve.updateBurrows()
			pve.tryWave()
			pve.updateSpawnBox()
			pve.SpawnMinions()
			tracy.ZoneEnd()
		end
		if pve.turretWaveRequested or (n > 900 and n % pve.turretInterval == 0) then
			pve.spawnCreepStructuresWave()
		end
		pve.manageAllSquads()
		pve.updateIdleUnits()
		tracy.ZoneBeginN("pvePositions")
		pve.searchPositions()
		tracy.ZoneEnd()
		drain(pve.deathQueue, pve.killQueued)
		tracy.ZoneBeginN("pveSpawns")
		pve.SpawnFromQueue()
		tracy.ZoneEnd()
		drain(pve.orderQueue, pve.orderUnit) -- last, so that what was queued in this frame goes out in it
	end

	function gadget:UnitCreated(unitID, unitDefID, unitTeam)
		pve.onUnitCreated(unitID, unitDefID, unitTeam)
	end

	function gadget:UnitGiven(unitID, unitDefID, newTeam, oldTeam)
		pve.onUnitGiven(unitID, unitDefID, newTeam, oldTeam)
	end

	function gadget:UnitDestroyed(unitID, unitDefID, unitTeam, attackerID)
		local isBurrow = burrows[unitID] ~= nil
		if unitTeam == pveTeamID then
			if mode.onUnitDestroyed and not pve.gameOver then
				mode.onUnitDestroyed(unitID, unitDefID)
			end
			pve.onPveUnitDestroyed(unitID, unitDefID, attackerID)
			if isBurrow and not bossIDs[unitID] then
				pve.onBurrowDestroyed()
			end
		end
		pve.forgetUnit(unitID)
		if bossIDs[unitID] then -- also one that was given away
			pve.onBossDestroyed(unitID)
			if isBurrow then
				pve.onBurrowKilled(attackerID) -- after it: the last boss of a round makes the next round angrier
			end
		end
	end

	function gadget:UnitPreDamaged(
		unitID,
		unitDefID,
		unitTeam,
		damage,
		paralyzer,
		weaponDefID,
		projectileID,
		attackerID,
		attackerDefID,
		attackerTeam
	)
		if
			unitTeam ~= pveTeamID
			and attackerTeam ~= pveTeamID
			and not bossIDs[unitID] -- one that was given away
			and not bossIDs[attackerID]
		then
			return damage, 1
		end
		return pve.modifyDamage(
			unitID,
			unitDefID,
			unitTeam,
			damage,
			weaponDefID,
			attackerID,
			attackerDefID,
			attackerTeam
		)
	end

	function gadget:UnitDamaged(
		unitID,
		unitDefID,
		unitTeam,
		damage,
		paralyzer,
		weaponDefID,
		projectileID,
		attackerID,
		attackerDefID,
		attackerTeam
	)
		if unitTeam == pveTeamID or attackerTeam == pveTeamID then
			pve.onUnitDamaged(unitID, unitDefID, unitTeam, attackerID, attackerDefID, attackerTeam)
			pve.onUnitFought(unitID, attackerID)
		end
		if bossIDs[unitID] then
			pve.onBossDamaged(unitID, damage, attackerTeam)
		end
	end

	if mode.refuseTransfers then
		function gadget:AllowUnitTransfer(unitID, unitDefID, oldTeam, newTeam)
			return newTeam ~= pveTeamID
		end
	end

	if mode.onFeatureCreated then
		function gadget:FeatureCreated(featureID, allyTeamID)
			mode.onFeatureCreated(featureID, allyTeamID)
		end
	end

	if mode.onFeatureDestroyed then
		function gadget:FeatureDestroyed(featureID, allyTeamID)
			mode.onFeatureDestroyed(featureID, allyTeamID)
		end
	end

	function gadget:TeamDied(teamID)
		pve.onTeamDied(teamID)
	end

	function gadget:GameOver()
		pve.gameOver = pve.frame
	end
else -- UNSYNCED
	local function relayEvent(_, type, number, tech)
		if Script.LuaUI(modeRow.event) then
			Script.LuaUI[modeRow.event]({ type = type, number = number, tech = tech })
		end
	end

	function gadget:Initialize()
		gadgetHandler:AddSyncAction(modeRow.event, relayEvent)
	end

	function gadget:Shutdown()
		gadgetHandler:RemoveSyncAction(modeRow.event)
	end

	if modeRow.tintedUnits and gl.SetUnitBufferUniforms then
		local mRandom = math.random
		local isTinted = {}
		for unitDefID, unitDef in ipairs(UnitDefs) do
			isTinted[unitDefID] = unitDef.name:find(modeRow.tintedUnits, 1, true) ~= nil
		end
		local colorShift = { 0, 0, 0 } ---@type number[]

		function gadget:UnitCreated(unitID, unitDefID)
			if isTinted[unitDefID] then
				colorShift[1] = mRandom(-100, 100) * 0.0001 -- hue
				colorShift[2] = mRandom(-200, 200) * 0.0001 -- saturation
				colorShift[3] = mRandom(-200, 200) * 0.0001 -- brightness
				gl.SetUnitBufferUniforms(unitID, colorShift, 8)
			end
		end
	end
end
