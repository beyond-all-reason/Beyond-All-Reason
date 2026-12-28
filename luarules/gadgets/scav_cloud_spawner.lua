local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Scav Cloud Spawner",
		desc = "Spawns Cloud that represents Scav spawning area",
		author = "Damgam",
		date = "2023",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

if not BAR.Utilities.Gametype.IsScavengers() then
	return
end

if gadgetHandler:IsSyncedCode() then -- Synced
	local teams = Spring.GetTeamList()
	local scavTeamID = BAR.Utilities.GetScavTeamID()
	local mapx = Game.mapSizeX
	local mapz = Game.mapSizeZ
	local cloudMult = math.ceil((math.ceil(((mapx + mapz) * 0.5) / 512) ^ 2) / 18)
	local maxMists = (#teams - 2) * (cloudMult * 0.25)
	local aliveMists = {}
	local aliveWrecks = {} -- [featureID % 30][featureID], one table per frame of a second
	for remainder = 0, 29 do
		aliveWrecks[remainder] = {}
	end
	local mistDefIDs = {
		[UnitDefNames.scavmist_scav.id] = true,
		[UnitDefNames.scavmistxl_scav.id] = true,
		[UnitDefNames.scavmistxxl_scav.id] = true,
	}
	-- [unit name] = what a revived wreck becomes. Without an entry it becomes the unit itself, which
	-- luarules/pve/modes/scavengers.lua may then replace (getSwap there knows the overrides).
	local revivedAs = {}
	local isBoss = {} -- by unit name, the spawner would not count a revived one
	for _, def in pairs(UnitDefs) do
		isBoss[def.name] = def.customParams.ispvefinalboss ~= nil
		if not def.customParams.scav_swap_override_created and UnitDefNames[def.name .. "_scav"] then
			revivedAs[def.name] = def.name .. "_scav"
		end
	end

	require("common/wav")
	local cooldown = 0 -- 1 minute cooldown at the start

	local mRandom = math.random
	local spGetGroundHeight = Spring.GetGroundHeight
	local spSpawnCEG = Spring.SpawnCEG
	local spPlaySoundFile = Spring.PlaySoundFile
	local spGetUnitPosition = Spring.GetUnitPosition
	local spDestroyUnit = Spring.DestroyUnit
	local spGetTeamUnitDefCount = Spring.GetTeamUnitDefCount
	local spGetFeaturePosition = Spring.GetFeaturePosition
	local spGetFeatureResurrect = Spring.GetFeatureResurrect
	local spGetFeatureHealth = Spring.GetFeatureHealth
	local spSetFeatureResurrect = Spring.SetFeatureResurrect
	local spSetFeatureHealth = Spring.SetFeatureHealth
	local spDestroyFeature = Spring.DestroyFeature
	local spCreateUnit = Spring.CreateUnit
	local SendToUnsynced = SendToUnsynced

	function gadget:GameFrame(frame)
		for _ = 1, cloudMult do
			if mRandom(0, 10) == 0 then
				local randomx = mRandom(0, mapx)
				local randomz = mRandom(0, mapz)
				local randomy = spGetGroundHeight(randomx, randomz)
				if GG.IsPosInRaptorScum(randomx, randomy, randomz) then
					spSpawnCEG("scavradiation", randomx, randomy + 100, randomz, 0, 0, 0)
				end

				randomx = mRandom(0, mapx)
				randomz = mRandom(0, mapz)
				randomy = spGetGroundHeight(randomx, randomz)

				if GG.IsPosInRaptorScum(randomx, randomy, randomz) then
					if GG.SpawnEnvironmentalLightning then
						GG.SpawnEnvironmentalLightning("scavradiation", randomx, randomy + 100, randomz)
					else
						spSpawnCEG("scavradiation-lightning", randomx, randomy + 100, randomz, 0, 0, 0)
					end
					spPlaySoundFile("thunder" .. mRandom(1, 5), 1.5, randomx, randomy + 100, randomz)

					--if math.random(0, 10) == 0 then
					--    if Spring.GetGameRulesParam("scavTechAnger") > 10 and Spring.GetGameRulesParam("scavTechAnger") < 50 and Spring.GetTeamUnitDefCount(scavTeamID, UnitDefNames["scavmist_scav"].id) < maxMists then
					--        local mist = Spring.CreateUnit("scavmist_scav", randomx, randomy, randomz, math.random(0,3), scavTeamID)
					--        if mist then
					--            Spring.GiveOrderToUnit(mist, CMD.PATROL, {randomx+math.random(-256,256), randomy, randomz+math.random(-256,256)}, {})
					--            Spring.GiveOrderToUnit(mist, CMD.PATROL, {randomx+math.random(-256,256), randomy, randomz+math.random(-256,256)}, {"shift"})
					--            Spring.GiveOrderToUnit(mist, CMD.PATROL, {randomx+math.random(-256,256), randomy, randomz+math.random(-256,256)}, {"shift"})
					--            Spring.GiveOrderToUnit(mist, CMD.PATROL, {randomx+math.random(-256,256), randomy, randomz+math.random(-256,256)}, {"shift"})
					--            Spring.GiveOrderToUnit(mist, CMD.PATROL, {randomx+math.random(-256,256), randomy, randomz+math.random(-256,256)}, {"shift"})
					--            Spring.GiveOrderToUnit(mist, CMD.PATROL, {randomx+math.random(-256,256), randomy, randomz+math.random(-256,256)}, {"shift"})
					--        end
					--    end
					--elseif math.random(0, 10) == 0 then
					--    if Spring.GetGameRulesParam("scavTechAnger") > 40 and Spring.GetGameRulesParam("scavTechAnger") < 90 and Spring.GetTeamUnitDefCount(scavTeamID, UnitDefNames["scavmistxl_scav"].id) < maxMists then
					--        local mist = Spring.CreateUnit("scavmistxl_scav", randomx, randomy, randomz, math.random(0,3), scavTeamID)
					--        if mist then
					--            Spring.GiveOrderToUnit(mist, CMD.PATROL, {randomx+math.random(-256,256), randomy, randomz+math.random(-256,256)}, {})
					--            Spring.GiveOrderToUnit(mist, CMD.PATROL, {randomx+math.random(-256,256), randomy, randomz+math.random(-256,256)}, {"shift"})
					--            Spring.GiveOrderToUnit(mist, CMD.PATROL, {randomx+math.random(-256,256), randomy, randomz+math.random(-256,256)}, {"shift"})
					--            Spring.GiveOrderToUnit(mist, CMD.PATROL, {randomx+math.random(-256,256), randomy, randomz+math.random(-256,256)}, {"shift"})
					--            Spring.GiveOrderToUnit(mist, CMD.PATROL, {randomx+math.random(-256,256), randomy, randomz+math.random(-256,256)}, {"shift"})
					--            Spring.GiveOrderToUnit(mist, CMD.PATROL, {randomx+math.random(-256,256), randomy, randomz+math.random(-256,256)}, {"shift"})
					--        end
					--    end
					--elseif math.random(0, 10) == 0 then
					--    if Spring.GetGameRulesParam("scavTechAnger") > 80 and Spring.GetTeamUnitDefCount(scavTeamID, UnitDefNames["scavmistxxl_scav"].id) < maxMists then
					--        local mist = Spring.CreateUnit("scavmistxxl_scav", randomx, randomy, randomz, math.random(0,3), scavTeamID)
					--        if mist then
					--            Spring.GiveOrderToUnit(mist, CMD.PATROL, {randomx+math.random(-256,256), randomy, randomz+math.random(-256,256)}, {})
					--            Spring.GiveOrderToUnit(mist, CMD.PATROL, {randomx+math.random(-256,256), randomy, randomz+math.random(-256,256)}, {"shift"})
					--            Spring.GiveOrderToUnit(mist, CMD.PATROL, {randomx+math.random(-256,256), randomy, randomz+math.random(-256,256)}, {"shift"})
					--            Spring.GiveOrderToUnit(mist, CMD.PATROL, {randomx+math.random(-256,256), randomy, randomz+math.random(-256,256)}, {"shift"})
					--            Spring.GiveOrderToUnit(mist, CMD.PATROL, {randomx+math.random(-256,256), randomy, randomz+math.random(-256,256)}, {"shift"})
					--            Spring.GiveOrderToUnit(mist, CMD.PATROL, {randomx+math.random(-256,256), randomy, randomz+math.random(-256,256)}, {"shift"})
					--        end
					--    end
					--end
				end

				for i = 1, 5 do
					randomx = mRandom(0, mapx)
					randomz = mRandom(0, mapz)
					randomy = spGetGroundHeight(randomx, randomz)

					if GG.IsPosInRaptorScum(randomx, randomy, randomz) then
						spSpawnCEG("scavmistxl", randomx, randomy + 100, randomz, 0, 0, 0)
					end
				end
			end
		end

		if frame % 30 == 21 then
			for unitID, unitDefID in pairs(aliveMists) do
				local posx, posy, posz = spGetUnitPosition(unitID)
				if not GG.IsPosInRaptorScum(posx, posy, posz) then
					spDestroyUnit(unitID, true, true)
				elseif
					mRandom(0, 360) == 0
					and spGetTeamUnitDefCount(scavTeamID, unitDefID) > maxMists - math.ceil(maxMists * 0.05)
				then
					spDestroyUnit(unitID, true, true)
				end
			end
		end

		for featureID, data in pairs(aliveWrecks[frame % 30]) do
			--Spring.Echo("featureID", featureID, frame)
			local posx, posy, posz = spGetFeaturePosition(featureID)
			if GG.IsPosInRaptorScum(posx, posy, posz) then
				--Spring.Echo("isInScum", GG.IsPosInRaptorScum(posx, posy, posz))
				data.resurrectable = spGetFeatureResurrect(featureID)
				if data.resurrectable and data.resurrectable ~= "" then
					--Spring.Echo("resurrectable", data.resurrectable)
					if data.lastResurrectionCheck == select(3, spGetFeatureHealth(featureID)) then
						local random = mRandom()
						spSetFeatureResurrect(
							featureID,
							data.resurrectable,
							data.facing,
							data.lastResurrectionCheck + (0.05 * random * data.age)
						)
						GG.ScavengersSpawnEffectFeatureID(featureID)
						--Spring.Echo("resurrecting", data.lastResurrectionCheck)
						SendToUnsynced(
							"featureReclaimFrame",
							featureID,
							data.lastResurrectionCheck + (0.05 * random * data.age)
						)
					end
					if data.lastResurrectionCheck >= 1 then
						local unitName = revivedAs[data.resurrectable] or data.resurrectable
						spCreateUnit(unitName, posx, posy, posz, data.facing, scavTeamID)
						spDestroyFeature(featureID)
					end
					data.lastResurrectionCheck = select(3, spGetFeatureHealth(featureID))
					data.age = data.age + 0.0083
				else
					local featureHealth, featureMaxHealth = spGetFeatureHealth(featureID)
					if featureHealth and featureMaxHealth then
						spSpawnCEG("scaspawn-trail", posx, posy, posz, 0, 0, 0)
						local random = mRandom()
						local updatedHealth = featureHealth - (featureMaxHealth * 0.05 * random)
						spSetFeatureHealth(featureID, updatedHealth, true)
						SendToUnsynced("featureReclaimFrame", featureID, updatedHealth)
						--Spring.Echo("killing", featureHealth)
					end
				end
			end
		end

		cooldown = cooldown - 1
		--Spring.Echo("SoundStreamTime", Spring.GetSoundStreamTime())
		local randomx = mRandom(0, mapx)
		local randomz = mRandom(0, mapz)
		local randomy = spGetGroundHeight(randomx, randomz)
		if GG.IsPosInRaptorScum(randomx, randomy, randomz) then
			if cooldown < 0 then
				local synth = "scavsynth" .. mRandom(1, 12)
				spPlaySoundFile(synth, 4, randomx, randomy, randomz)
				cooldown = mRandom(20, 40) * 30
				--cooldown = ReadWAV("sounds/atmos/scavsynth1").Length*30
			else
				cooldown = cooldown - 2
			end
		end
	end

	function gadget:UnitCreated(unitID, unitDefID)
		if mistDefIDs[unitDefID] then
			aliveMists[unitID] = unitDefID
		end
	end

	function gadget:UnitDestroyed(unitID, unitDefID, unitTeam, attackerID, attackerDefID, attackerTeam, weaponDefID)
		if mistDefIDs[unitDefID] then
			aliveMists[unitID] = nil
		end
	end

	function gadget:FeatureCreated(featureID, featureAllyTeamID)
		local resurrectable, facing = spGetFeatureResurrect(featureID)
		if isBoss[resurrectable] then
			return
		end
		aliveWrecks[featureID % 30][featureID] =
			{ age = 0, resurrectable = resurrectable, facing = facing, lastResurrectionCheck = 0 }
	end

	function gadget:FeatureDestroyed(featureID, featureAllyTeamID)
		aliveWrecks[featureID % 30][featureID] = nil
	end
else -- Unsynced
end
