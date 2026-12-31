-- defs.lua --------------------------------------------------------------------
-- What each unit type is to SimpleAI, and what each builder can build of it. Fills the tables of context.lua by
-- unitDefID, in one pass over all unit defs.

local unitRestrictions = require("common/configs/unit_restrictions_config")

---@param ai SimpleAIContext
return function(ai)
	-- Energy per second while moving; units with a more expensive cloak stay visible.
	local MAX_CLOAK_COST = 40

	-- What a team's economy makes of both.
	local ENERGY_PER_METAL = 12

	-- Weapons that make a building a turret. Shields and weapons that blow up their unit have less range. Silos and the
	-- longest cannons have more and do not stop an army.
	local GUN_RANGE = { LEAST = 100, MOST = 3000 }
	local RADAR_RANGE = 1000 -- at least, as silos have a little of it, too
	local MOBILE_RADAR_RANGE = 2000 -- at least, for the one that a team builds

	-- Anti-air units and unarmed ones with a sensor follow an army behind it and flee. false = the first ones fight in it,
	-- and the others stay at home.
	local STAYS_BEHIND = true ---@type boolean

	-- A unit stays behind the goal of its group by its range less FRONT_RANGE, up to MOST.
	local STAND_BACK = { FRONT_RANGE = 350, MOST = 400 }

	-- A commander fights like an army unit of this cost. Evolved ones add what they cost more.
	local COMMANDER_THREAT, COMMANDER_COST = 600, 2700
	-- Light turrets fight like units of twice their cost, up to this threat; the most expensive ones like a third of it.
	local MAX_DOUBLED_THREAT, HEAVY_TURRET_SHARE = 450, 1 / 3
	local AIR_ONLY = { aa = true, antinuke = true } ---@type table<string?, true?> unit groups that do an army no harm
	local AMPHIBIOUS_DEPTH = 100
	local WORTH_FACTOR = 3 -- of factories and commanders

	-- The first cheap and fast type of a factory is its scout. "explo" are crawling bombs, armed aircraft are bombers.
	local SCOUT = { MIN_SPEED = 75, MAX_COST = 150, LEFT_OUT = { aa = true, explo = true } }

	-- Beside a fixed type its death blast may do HARMLESS damage: a converter, the weakest neighbour, has 167 health.
	local GAP = { LEAST = 48, MOST = 192, STEP = 16, HARMLESS = 150 }

	-- Types that stand side by side in blocks: cheap ones whose death blast takes less than half of their own health. And T1
	-- converters, which kill each other, but four of them cost 4 metal. MOST_VALUE = 0 lets every type stand alone.
	local BLOCK = { MOST_VALUE = 1000, GAP = 64, CONVERTER_GAP = 96 }

	local wind = Game.windMax

	-- manually appoint units to avoid making
	-- (note that transports and objects/walls are auto skipped)
	local BadUnitsList = {}
	if Game.gameShortName == "BYAR" then
		BadUnitsList = table.toSet({
			-- some depth charge launchers
			"armdl",
			"cordl",
			"legctl",
		})
	end

	local SimpleManualFireDefs, SimpleCommanderDefs = ai.SimpleManualFireDefs, ai.SimpleCommanderDefs
	local SimpleFactoriesDefs, SimpleConstructorDefs = ai.SimpleFactoriesDefs, ai.SimpleConstructorDefs
	local SimpleExtractorDefs, SimpleAntiAirTurretDefs = ai.SimpleExtractorDefs, ai.SimpleAntiAirTurretDefs
	local SimpleUndefinedUnitDefs, actingDefs, BuildOptions = ai.SimpleUndefinedUnitDefs, ai.actingDefs, ai.BuildOptions
	local isBuilding, isCommander, isNanoTurret = ai.isBuilding, ai.isCommander, ai.isNanoTurret
	local isSupport = ai.isSupport
	local threat, targetWorth, isFixed = ai.threat, ai.targetWorth, ai.isFixed
	local standsOnLand, standsOnWater = ai.standsOnLand, ai.standsOnWater
	local scoutOf, isScout = ai.scoutOf, ai.isScout
	local canFly, canResurrect, cloaksWhenFinished = ai.canFly, ai.canResurrect, ai.cloaksWhenFinished
	local dgunImmune, maxWeaponRange, buildDistance = ai.dgunImmune, ai.maxWeaponRange, ai.buildDistance
	local minGroundHeight, maxGroundHeight = ai.minGroundHeight, ai.maxGroundHeight
	local unitClass, isConstructor, constructorOf = ai.unitClass, ai.isConstructor, ai.constructorOf
	local factoryKind, isAdvancedFactory = ai.factoryKind, ai.isAdvancedFactory
	local metalCost, energyCost, buildValue = ai.metalCost, ai.energyCost, ai.buildValue
	local energyOutput, extractorEnergy = ai.energyOutput, ai.extractorEnergy
	local isTurret, isRadar, energyStorageOf = ai.isTurret, ai.isRadar, ai.energyStorageOf
	local metalStorageOf = ai.metalStorageOf

	-- The advanced ones count, but cost much more and nobody builds them.
	local isPlainStorage, isPlainMetalStorage = {}, {}
	local SimpleGeneratorDefs = {} ---@type table<integer, integer?>
	local SimpleConverterDefs = {} ---@type table<integer, integer?>
	local unitsOfClass = { army = {}, antiAir = {}, resurrector = {} }
	local blocked = {} -- defs that no team can build this game
	local isWaterMap = unitRestrictions.shouldShowWaterUnits()
	local isWindDisabled = unitRestrictions.isWindDisabled()

	-- Nil for what factories should not make: support units, spies, scouts, crawling bombs, units that only paralyze, and
	-- units that do no damage or shoot missiles down. Anti-air ones do next to none to what does not fly.
	local function ClassOf(unitDef, canDamage, isHarmful)
		local group = unitDef.customParams.unitgroup
		if unitDef.canResurrect then
			return "resurrector"
		elseif not canDamage or unitDef.isBuilder or unitDef.modCategories.groundscout or group == "explo" then
			return nil
		elseif group == "aa" then
			return "antiAir"
		end
		return isHarmful and (group ~= "sub" or isWaterMap) and "army" or nil
	end

	-- Per second. A solar collector has a negative upkeep instead of an output.
	local function EnergyOutputOf(unitDef)
		local fromWind = math.min((Game.windMin + Game.windMax) / 2, unitDef.windGenerator)
		local output = unitDef.energyMake - math.min(unitDef.energyUpkeep, 0) + fromWind
		output = output + unitDef.tidalGenerator * Game.tidal
		return output > 0 and output or nil
	end

	-- From edge to edge. The damage falls in a straight line from the centre of the blast to its edge. Nil for the least gap.
	local function GapOf(unitDef)
		local blast = WeaponDefNames[unitDef.deathExplosion] --[[@as table]]
		local radius = blast.damageAreaOfEffect * (1 - GAP.HARMLESS / blast.damages[0])
		local gap = math.ceil((radius - math.min(unitDef.xsize, unitDef.zsize) * 4) / GAP.STEP) * GAP.STEP
		return gap > GAP.LEAST and math.min(gap, GAP.MOST) or nil
	end

	local function TechLevelOf(unitDef)
		return tonumber(unitDef.customParams.techlevel) or 1
	end

	-- What a type counts for in a fight, in metal of army units: ai.threat, for all of SimpleAI.
	-- Round 5, open: from its cost alone.
	local function StrengthOf(unitDef)
		local cost, range, isFixture = unitDef.metalCost, unitDef.maxWeaponRange, unitDef.isImmobile
		if unitDef.customParams.iscommander then
			return COMMANDER_THREAT + math.max(cost - COMMANDER_COST, 0)
		elseif AIR_ONLY[unitDef.customParams.unitgroup] or range <= GUN_RANGE.LEAST then
			return 0
		elseif isFixture and range > GUN_RANGE.MOST then
			return 0
		end
		return isFixture and math.max(math.min(2 * cost, MAX_DOUBLED_THREAT), cost * HEAVY_TURRET_SHARE) or cost
	end

	-- After the type is known. Around a block it leaves room for large vehicles, and more where the blast of a converter ends.
	local function SetBlock(unitDefID, unitDef)
		local isConverter = SimpleConverterDefs[unitDefID] -- those of T2 cost too much
		local isSturdy = (SimpleGeneratorDefs[unitDefID] or isNanoTurret[unitDefID])
			and WeaponDefNames[unitDef.deathExplosion].damages[0] < unitDef.health / 2
		if buildValue[unitDefID] < BLOCK.MOST_VALUE and (isConverter or isSturdy) then
			ai.blockOf[unitDefID] = { columns = ai.isWind[unitDefID] and 3 or 2, rows = 2 }
			local gap = isConverter and BLOCK.CONVERTER_GAP or BLOCK.GAP
			ai.gapOf[unitDefID] = math.max(ai.gapOf[unitDefID] or 0, gap)
		end
	end

	for unitDefID, unitDef in pairs(UnitDefs) do
		energyOutput[unitDefID] = EnergyOutputOf(unitDef)
		ai.isWind[unitDefID] = unitDef.windGenerator > 0 or nil
		metalCost[unitDefID], energyCost[unitDefID] = unitDef.metalCost, unitDef.energyCost
		buildValue[unitDefID] = math.max(unitDef.metalCost, unitDef.energyCost / ENERGY_PER_METAL)
		maxWeaponRange[unitDefID] = unitDef.maxWeaponRange
		ai.groundRange[unitDefID] = unitDef.maxWeaponRange -- Round 5, open: the same for now
		ai.standBack[unitDefID] = math.clamp(unitDef.maxWeaponRange - STAND_BACK.FRONT_RANGE, 0, STAND_BACK.MOST)
		ai.speedOf[unitDefID] = unitDef.speed
		buildDistance[unitDefID] = unitDef.buildDistance
		minGroundHeight[unitDefID] = -unitDef.maxWaterDepth
		maxGroundHeight[unitDefID] = -unitDef.minWaterDepth
		if unitDef.canFly or unitDef.customParams.iscommander or not unitDef.modCategories.notsub then
			dgunImmune[unitDefID] = true
		end
		if unitDef.isBuilding then
			isBuilding[unitDefID] = { unitDef.xsize, unitDef.zsize }
		end
		if unitDef.customParams.iscommander then
			isCommander[unitDefID] = { unitDef.xsize, unitDef.zsize }
		end
		if unitDef.canFly then
			canFly[unitDefID] = true
		end
		if unitDef.canResurrect then
			canResurrect[unitDefID] = true
		end
		if unitDef.customParams.isnanoturret then
			isNanoTurret[unitDefID] = true
		end
		if
			unitDef.canCloak
			and unitDef.canMove
			and not unitDef.customParams.iscommander
			and unitDef.cloakCostMoving <= MAX_CLOAK_COST
		then
			cloaksWhenFinished[unitDefID] = true
		end

		local cost, isFixture = unitDef.metalCost, unitDef.isImmobile
		local unitGroup = unitDef.customParams.unitgroup ---@type string?
		local isWall = unitDef.modCategories.object or unitDef.customParams.objectify
		threat[unitDefID], targetWorth[unitDefID] = StrengthOf(unitDef), isFixture and not isWall and cost or 0
		isFixed[unitDefID] = isFixture or nil
		if isFixture then
			ai.fixedSize[unitDefID] = { x = unitDef.xsize * 8, z = unitDef.zsize * 8 }
			ai.gapOf[unitDefID] = GapOf(unitDef)
		end
		if unitDef.customParams.iscommander then
			targetWorth[unitDefID] = WORTH_FACTOR * cost
		end
		if unitDef.isFactory then
			targetWorth[unitDefID] = WORTH_FACTOR * targetWorth[unitDefID]
		elseif unitDef.extractsMetal > 0 then
			targetWorth[unitDefID] = ai.EXTRACTOR_WORTH + cost
		end
		-- maxWaterDepth is only where a building can stand; how deep a unit can go depends on how it moves.
		local moveDef = unitDef.moveDef
		local isAmphibious = unitDef.modCategories.hover or (moveDef and moveDef.depth or 0) >= AMPHIBIOUS_DEPTH
		standsOnLand[unitDefID] = unitDef.minWaterDepth <= 0 or nil
		standsOnWater[unitDefID] = unitDef.minWaterDepth > 0 or isAmphibious or nil

		if
			unitDef.customParams.modoption_blocked
			or unitDef.maxThisUnit == 0
			or tonumber(unitDef.customParams.maxthisunit) == 0
			or (isWindDisabled and unitRestrictions.isWind[unitDefID])
		then
			blocked[unitDefID] = true
		end

		local skip = BadUnitsList[unitDef.name] or false

		-- minelayers
		if unitDef.customParams.minesweeper then
			skip = true
		end
		-- transports
		if unitDef.transportCapacity > 0 then
			skip = true
		end
		-- drones follow the orders of their carrier
		if unitDef.customParams.drone then
			skip = true
		end
		-- objects/walls
		if unitDef.modCategories.object or unitDef.customParams.objectify then
			skip = true
		end

		-- never placeable: geothermals (buildings only go next to own ones, not on vents) and water buildings on a dry map
		if unitDef.needGeo or (not isWaterMap and unitDef.isImmobile and unitRestrictions.isWaterUnit[unitDefID]) then
			skip = true
		end

		local armed, canDamage, isGun, isHarmful, intercepts = false, false, false, false, false
		if not skip then
			if #unitDef.weapons > 0 then
				for i = 1, #unitDef.weapons do
					local wDef = WeaponDefs[unitDef.weapons[i].weaponDef]

					---@diagnostic disable
					intercepts = intercepts or wDef.interceptor ~= 0
					if wDef.interceptor == 0 then
						armed = true
						canDamage = canDamage or not wDef.paralyzer
						isHarmful = isHarmful or wDef.damages[0] > 1 or wDef.customParams.carried_unit ~= nil
						local inRange = wDef.range >= GUN_RANGE.LEAST and wDef.range <= GUN_RANGE.MOST
						isGun = isGun or (inRange and not wDef.stockpile)
					end
					if wDef.manualFire then
						local blastRadius = wDef.stockpile and wDef.damageAreaOfEffect or 0
						if SimpleManualFireDefs[unitDefID] then
							SimpleManualFireDefs[unitDefID] = {
								math.max(wDef.range, SimpleManualFireDefs[unitDefID][1]),
								math.min(wDef.reload, SimpleManualFireDefs[unitDefID][2]),
								SimpleManualFireDefs[unitDefID][3] or unitDef.canManualFire,
								SimpleManualFireDefs[unitDefID][4] or wDef.stockpile,
								math.max(blastRadius, SimpleManualFireDefs[unitDefID][5]),
								math.max(wDef.energyCost, SimpleManualFireDefs[unitDefID][6]),
							}
						elseif wDef.range and wDef.range > 0 then
							SimpleManualFireDefs[unitDefID] = {
								wDef.range,
								wDef.reload,
								unitDef.canManualFire,
								wDef.stockpile,
								blastRadius,
								wDef.energyCost,
							}
						else
							skip = true
							break
						end
					end
					---@diagnostic enable
				end
			end
		end

		if not skip then
			if unitDef.customParams.iscommander then
				SimpleCommanderDefs[unitDefID] = 1
			elseif unitDef.isFactory and #unitDef.buildOptions > 0 then
				SimpleFactoriesDefs[unitDefID] = 1
			elseif unitDef.canMove and unitDef.isBuilder and #unitDef.buildOptions > 0 then
				SimpleConstructorDefs[unitDefID] = 1
			elseif unitDef.extractsMetal > 0 or unitDef.customParams.metal_extractor then
				SimpleExtractorDefs[unitDefID] = unitDef.extractsMetal
				extractorEnergy[unitDefID] = unitDef.energyUpkeep
			elseif
				unitDef.isImmobile
				and (
					(unitDef.energyMake > 19 and (not unitDef.energyUpkeep or unitDef.energyUpkeep < 10))
					or (unitDef.windGenerator > 0 and wind > 10)
					or unitDef.tidalGenerator > 0
					or unitDef.customParams.solar
				)
			then
				SimpleGeneratorDefs[unitDefID] = 1
			elseif unitDef.customParams.energyconv_capacity and unitDef.customParams.energyconv_efficiency then
				SimpleConverterDefs[unitDefID] = 1
			elseif unitDef.isBuilding and #unitDef.weapons > 0 and unitDef.customParams.unitgroup == "aa" then
				SimpleAntiAirTurretDefs[unitDefID] = 1
			elseif unitDef.isBuilding and isGun then
				isTurret[unitDefID] = true
			elseif unitDef.isImmobile then
				isRadar[unitDefID] = unitDef.radarDistance >= RADAR_RANGE or nil
				-- Others hold much less than they cost.
				local isPlain = TechLevelOf(unitDef) < 2 or nil
				ai.isAdvancedRadar[unitDefID] = not isPlain and isRadar[unitDefID] or nil
				if unitDef.energyStorage > unitDef.energyCost then
					energyStorageOf[unitDefID], isPlainStorage[unitDefID] = unitDef.energyStorage, isPlain
				elseif unitDef.metalStorage > unitDef.metalCost then
					metalStorageOf[unitDefID], isPlainMetalStorage[unitDefID] = unitDef.metalStorage, isPlain
				end
			else
				SimpleUndefinedUnitDefs[unitDefID] = 1
				isSupport[unitDefID] = not armed and not unitDef.canFly
				-- Not those that shoot missiles down, which stay at home.
				local isPlain = #unitDef.weapons == 0 and not unitDef.canFly
				local isSensor = isPlain and (unitDef.radarDistance >= RADAR_RANGE or unitDef.radarDistanceJam > 0)
				local isAntiAir = unitGroup == "aa" and not unitDef.canFly
				ai.staysBehind[unitDefID] = STAYS_BEHIND and (isSensor or isAntiAir) or nil
				ai.isMobileRadar[unitDefID] = isPlain and unitDef.radarDistance >= MOBILE_RADAR_RANGE or nil
				local class = ClassOf(unitDef, canDamage, isHarmful and not intercepts)
				if class then
					unitClass[unitDefID] = class
					unitsOfClass[class][unitDefID] = 1
				end
				if unitDef.speed >= SCOUT.MIN_SPEED and cost <= SCOUT.MAX_COST and not unitDef.isBuilder then
					local isArmedAircraft = unitDef.canFly and threat[unitDefID] > 0
					isScout[unitDefID] = not (isArmedAircraft or SCOUT.LEFT_OUT[unitGroup]) or nil
				end
			end
		end
		SetBlock(unitDefID, unitDef)

		if
			SimpleManualFireDefs[unitDefID]
			or SimpleCommanderDefs[unitDefID]
			or SimpleFactoriesDefs[unitDefID]
			or SimpleConstructorDefs[unitDefID]
			or SimpleUndefinedUnitDefs[unitDefID]
			or isNanoTurret[unitDefID]
		then
			actingDefs[unitDefID] = true
		end
	end

	local function OptionsIn(unitDef, defs)
		local options = {}
		local buildOptions = unitDef.buildOptions
		for i = 1, #buildOptions do
			local optionDefID = buildOptions[i]
			if defs[optionDefID] and not blocked[optionDefID] then
				options[#options + 1] = optionDefID
			end
		end
		return options
	end

	-- Constructors build several kinds of factories. Combat engineers and decoy commanders build one or none.
	for unitDefID in pairs(SimpleConstructorDefs) do
		local factories = 0
		for _, optionDefID in ipairs(UnitDefs[unitDefID].buildOptions) do
			factories = factories + (SimpleFactoriesDefs[optionDefID] or 0)
		end
		isConstructor[unitDefID] = factories > 1 or nil
		ai.isAdvancedConstructor[unitDefID] = (factories > 1 and TechLevelOf(UnitDefs[unitDefID]) >= 2) or nil
	end

	local function KindOf(factoryDef, constructorDef)
		if not constructorDef then
			return "none"
		elseif constructorDef.canFly then
			return "air"
		elseif constructorDef.modCategories.hover then
			return "hover"
		end
		return factoryDef.minWaterDepth > 0 and "water" or "land"
	end

	for unitDefID in pairs(SimpleFactoriesDefs) do
		local unitDef = UnitDefs[unitDefID] ---@type table
		local cheapest ---@type integer?
		for _, optionDefID in ipairs(OptionsIn(unitDef, isConstructor)) do
			if not cheapest or buildValue[optionDefID] < buildValue[cheapest] then
				cheapest = optionDefID
			end
		end
		constructorOf[unitDefID] = cheapest
		factoryKind[unitDefID] = KindOf(unitDef, cheapest and UnitDefs[cheapest])
		isAdvancedFactory[unitDefID] = TechLevelOf(unitDef) >= 2
	end

	for unitDefID, unitDef in pairs(UnitDefs) do
		if SimpleCommanderDefs[unitDefID] or SimpleFactoriesDefs[unitDefID] or SimpleConstructorDefs[unitDefID] then
			BuildOptions[unitDefID] = {
				extractors = OptionsIn(unitDef, SimpleExtractorDefs),
				generators = OptionsIn(unitDef, SimpleGeneratorDefs),
				converters = OptionsIn(unitDef, SimpleConverterDefs),
				turrets = OptionsIn(unitDef, isTurret),
				antiAirTurrets = OptionsIn(unitDef, SimpleAntiAirTurretDefs),
				factories = OptionsIn(unitDef, SimpleFactoriesDefs),
				nanoTurrets = OptionsIn(unitDef, isNanoTurret),
				radars = OptionsIn(unitDef, isRadar),
				energyStorages = OptionsIn(unitDef, isPlainStorage),
				metalStorages = OptionsIn(unitDef, isPlainMetalStorage),
				army = OptionsIn(unitDef, unitsOfClass.army),
				antiAirUnits = OptionsIn(unitDef, unitsOfClass.antiAir),
				resurrectors = OptionsIn(unitDef, unitsOfClass.resurrector),
				mobileRadars = OptionsIn(unitDef, ai.isMobileRadar),
			}
			scoutOf[unitDefID] = OptionsIn(unitDef, isScout)[1]
		end
	end
end
