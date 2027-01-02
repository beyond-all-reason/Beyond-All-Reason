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

	-- Weapons that make a building a turret. Weapons that blow up their unit have less range. Silos and the longest cannons
	-- have more and do not stop an army.
	local GUN_RANGE = { LEAST = 100, MOST = 3000 }
	local TORPEDO_GUNS_ON_LAND = false ---@type boolean torpedo launchers on land count as gun turrets
	local GROUND_RANGE = true ---@type boolean ai.groundRange without the weapons against aircraft and ships, else the longest
	-- Categories of aircraft, as the targets of weapons. A weapon that has no other ones is an anti-air weapon.
	local AIR_CATEGORIES = { vtol = true, t4air = true, lightairscout = true } ---@type table<string, true?>
	-- Of drones, of the pieces of a shell and of burning ground, which the damage of their weapon does not tell.
	local HIDDEN_DAMAGE = { "carried_unit", "cluster_def", "area_onhit_damage" }
	-- A weapon that costs more than this share of its unit per shot is used once. math.huge: no type is left out for that.
	local SINGLE_USE_SHARE = 1
	local RADAR_RANGE = 1000 -- at least, as silos have a little of it, too
	local MOBILE_RADAR_RANGE = 2000 -- at least, for the one that a team builds

	-- Anti-air units and unarmed ones with a sensor follow an army behind it and flee. false = the first ones fight in it,
	-- and the others stay at home.
	local STAYS_BEHIND = true ---@type boolean

	-- A unit stays behind the goal of its group by its range less FRONT_RANGE, up to MOST.
	local STAND_BACK = { FRONT_RANGE = 350, MOST = 400 }

	-- The tough ones go before the others: this share of the army types up to FRONT_RANGE, by their health for each metal.
	local FRONT_SHARE = 1 / 3

	-- A commander fights like an army unit of this cost. Evolved ones add what they cost more.
	local COMMANDER_THREAT, COMMANDER_COST = 600, 2700
	-- Other types fight by the root of their health and their damage per second, on the scale on which the middle T1 army
	-- type gets its cost, within these shares of the cost. ON = false: by the cost alone.
	local POWER = { ON = true, LEAST = 0.4, MOST = 2, SCALE = 0.6325 } -- SCALE: in a game without such types
	-- By the cost, light turrets fight like units of twice their cost, up to this threat, and the most expensive ones like a
	-- third of it.
	local MAX_DOUBLED_THREAT, HEAVY_TURRET_SHARE = 450, 1 / 3
	local AMPHIBIOUS_DEPTH = 100
	local WORTH_FACTOR = 3 -- of factories and commanders

	-- The first cheap and fast type of a factory is its scout, but no crawling bomb and no armed aircraft. A factory for
	-- aircraft without one takes a fast type that does no harm to the ground, if FOR_EVERY_AIR_LAB.
	local SCOUT = { MIN_SPEED = 75, MAX_COST = 150, FOR_EVERY_AIR_LAB = true }

	-- A constructor is an advanced one when it builds an extractor with more than so many times the output of the best one
	-- of a commander. Commanders that evolved build better ones too, so the least of all commanders counts. The extractors
	-- between both, which mod options add for constructors of the first level, have twice the output.
	local BETTER_EXTRACTOR = 3

	-- Beside a fixed type its death blast may do HARMLESS damage: a converter, the weakest neighbour, has 167 health.
	local GAP = { LEAST = 48, MOST = 192, STEP = 16, HARMLESS = 150 }

	-- Types that stand side by side in blocks: cheap ones whose death blast takes less than half of their own health. And T1
	-- converters, which kill each other, but four of them cost 4 metal. MOST_VALUE = 0 lets every type stand alone.
	local BLOCK = { MOST_VALUE = 1000, GAP = 64, CONVERTER_GAP = 96 }

	local wind = Game.windMax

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
	local gunsOf = {} ---@type table<integer, SimpleAIGuns>
	local blocked = {} -- defs that no team can build this game
	local isWaterMap = unitRestrictions.shouldShowWaterUnits()
	local isWindDisabled = unitRestrictions.isWindDisabled()

	local function HitsGround(weapon)
		for category in pairs(weapon.onlyTargets) do
			if not AIR_CATEGORIES[category] then
				return true
			end
		end
		return false
	end

	---@class SimpleAIGuns what the weapons of a type do, without shields and dummies
	---@field hitsAir boolean?
	---@field hitsGround boolean? or ships
	---@field harms boolean? something there, not only by paralyzing it
	---@field intercepts boolean? shoots missiles down
	---@field isTurret boolean? has a weapon that makes a building a gun turret
	---@field isSingleUse boolean?
	---@field isHidden boolean? the damage is more than that of its weapons
	---@field isTorpedo boolean? has nothing but torpedoes against the ground
	---@field damage number per second against the ground, by torpedoes only if it has nothing else
	---@field range number of the strongest weapon against the ground, 0 without one. Those that a player fires do not count.

	-- What a weapon counts for among those of its unit: a gun by its damage, before drones and paralyzers, before torpedoes.
	-- 0 for one that nothing on the ground has to fear, or that a player fires.
	---@return integer rank
	---@return number damage per second
	local function RankOf(wDef)
		local damage = wDef.damages[0]
		if wDef.manualFire or (damage <= 1 and not wDef.customParams.carried_unit) then
			return 0, 0
		elseif wDef.paralyzer or wDef.customParams.carried_unit then
			return 2, 0
		end
		-- A beam does its damage once per shot, however long it lasts.
		local shots = wDef.type == "BeamLaser" and not wDef.beamburst and 1 or wDef.salvoSize
		return wDef.type == "TorpedoLauncher" and 1 or 3, damage * shots * wDef.projectiles / wDef.reload
	end

	---@return SimpleAIGuns
	local function GunsOf(unitDef)
		local guns, best, most = { damage = 0, range = 0 }, 0, 0 ---@type any, number, number
		for i = 1, #unitDef.weapons do
			local weapon = unitDef.weapons[i]
			local wDef = WeaponDefs[weapon.weaponDef] ---@type any
			local params = wDef.customParams ---@type any
			guns.intercepts = guns.intercepts or wDef.interceptor ~= 0
			local isReal = wDef.interceptor == 0 and wDef.type ~= "Shield" and not params.bogus
			if isReal and HitsGround(weapon) then
				guns.hitsGround = true
				guns.harms = guns.harms or not wDef.paralyzer and (wDef.damages[0] > 1 or params.carried_unit ~= nil)
				guns.isSingleUse = guns.isSingleUse or wDef.metalCost > SINGLE_USE_SHARE * unitDef.metalCost
				local isLauncher = wDef.type == "TorpedoLauncher"
				local isDry = isLauncher and unitDef.minWaterDepth <= 0 and not TORPEDO_GUNS_ON_LAND
				local isInRange = wDef.range >= GUN_RANGE.LEAST and wDef.range <= GUN_RANGE.MOST
				guns.isTurret = guns.isTurret or (isInRange and not wDef.stockpile and not isDry)
				local rank, damage = RankOf(wDef)
				for _, name in ipairs(rank > 0 and HIDDEN_DAMAGE or {}) do
					guns.isHidden = guns.isHidden or params[name] ~= nil
				end
				if rank > best then
					best, most, guns.damage, guns.range = rank, -1, 0, 0
				end
				if rank == best and rank > 0 then
					-- Some cannons have a second one for a high shot, which only fires instead of the first.
					guns.damage = guns.damage + (params.smart_backup and 0 or damage)
					if damage > most or (damage == most and wDef.range > guns.range) then
						most, guns.range = damage, wDef.range
					end
				end
			elseif isReal then
				guns.hitsAir = true
			end
		end
		guns.isTorpedo = best == 1
		return guns
	end

	local function IsAntiAir(guns)
		return guns.hitsAir and not guns.hitsGround
	end

	local function IsCrawlingBomb(unitDef)
		return unitDef.canMove and #unitDef.weapons > 0 and unitDef.maxWeaponRange < GUN_RANGE.LEAST
	end

	-- Nil for what factories should not make: support units, spies, scouts, crawling bombs, bombers for one flight, units that
	-- only paralyze, and units that do no damage or shoot missiles down.
	local function ClassOf(unitDef, guns)
		if unitDef.canResurrect then
			return "resurrector"
		elseif unitDef.isBuilder or unitDef.modCategories.groundscout or IsCrawlingBomb(unitDef) then
			return nil
		elseif IsAntiAir(guns) then
			return "antiAir"
		end
		local isUseful = guns.harms and not (guns.intercepts or guns.isSingleUse)
		return isUseful and (not guns.isTorpedo or isWaterMap) and "army" or nil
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

	---@return SimpleAIMoveKind?
	local function MoveKindOf(unitDef)
		if unitDef.canFly then
			return "air"
		elseif unitDef.isImmobile then
			return nil
		elseif unitDef.modCategories.hover then
			return "hover"
		elseif unitDef.minWaterDepth > 0 then
			return "ship"
		end
		return (unitDef.moveDef and unitDef.moveDef.depth or 0) >= AMPHIBIOUS_DEPTH and "amphibious" or "land"
	end

	local function PowerOf(unitDef, guns)
		return math.sqrt(guns.damage * unitDef.health)
	end

	-- What a type counts for in a fight on the ground, in metal of army units: ai.threat, for all of SimpleAI. By its cost
	-- where its damage cannot be read.
	local function StrengthOf(unitDef, guns, scale)
		local cost, range, isFixture = unitDef.metalCost, guns.range, unitDef.isImmobile
		if unitDef.customParams.iscommander then
			return COMMANDER_THREAT + math.max(cost - COMMANDER_COST, 0)
		elseif range <= GUN_RANGE.LEAST or (isFixture and range > GUN_RANGE.MOST) then
			return 0
		elseif guns.damage == 0 and guns.intercepts then
			return 0
		elseif POWER.ON and guns.damage > 0 and not guns.isHidden then
			local power = math.clamp(PowerOf(unitDef, guns) * scale, POWER.LEAST * cost, POWER.MOST * cost)
			return math.floor(power + 0.5) -- sums of whole numbers are exact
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
		local guns = GunsOf(unitDef)
		gunsOf[unitDefID] = guns
		-- Torpedoes from the land reach no army there.
		local isDry = guns.isTorpedo and unitDef.isImmobile and unitDef.minWaterDepth <= 0
		local groundRange = GROUND_RANGE and (isDry and 0 or guns.range) or unitDef.maxWeaponRange ---@type number
		ai.groundRange[unitDefID] = groundRange
		local standRange = groundRange > 0 and groundRange or unitDef.maxWeaponRange ---@type number
		ai.standBack[unitDefID] = math.clamp(standRange - STAND_BACK.FRONT_RANGE, 0, STAND_BACK.MOST)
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
		local isWall = unitDef.modCategories.object or unitDef.customParams.objectify
		targetWorth[unitDefID] = isFixture and not isWall and cost or 0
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
		ai.moveKindOf[unitDefID] = MoveKindOf(unitDef)

		if
			unitDef.customParams.modoption_blocked
			or unitDef.maxThisUnit == 0
			or tonumber(unitDef.customParams.maxthisunit) == 0
			or (isWindDisabled and unitRestrictions.isWind[unitDefID])
		then
			blocked[unitDefID] = true
		end

		-- minelayers
		local skip = unitDef.customParams.minesweeper ~= nil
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

		local armed = false
		if not skip then
			if #unitDef.weapons > 0 then
				for i = 1, #unitDef.weapons do
					local wDef = WeaponDefs[unitDef.weapons[i].weaponDef]

					---@diagnostic disable
					armed = armed or wDef.interceptor == 0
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
				ai.converterUse[unitDefID] = tonumber(unitDef.customParams.energyconv_capacity)
			elseif unitDef.isBuilding and IsAntiAir(guns) then
				SimpleAntiAirTurretDefs[unitDefID] = 1
			elseif unitDef.isBuilding and guns.isTurret then
				isTurret[unitDefID] = true
			elseif unitDef.isImmobile then
				isRadar[unitDefID] = unitDef.radarDistance >= RADAR_RANGE or nil
				-- Others hold much less than they cost.
				if unitDef.energyStorage > unitDef.energyCost then
					energyStorageOf[unitDefID] = unitDef.energyStorage
				elseif unitDef.metalStorage > unitDef.metalCost then
					metalStorageOf[unitDefID] = unitDef.metalStorage
				end
			else
				SimpleUndefinedUnitDefs[unitDefID] = 1
				isSupport[unitDefID] = not armed and not unitDef.canFly
				-- Not those that shoot missiles down, which stay at home.
				local isPlain = #unitDef.weapons == 0 and not unitDef.canFly
				local isSensor = isPlain and (unitDef.radarDistance >= RADAR_RANGE or unitDef.radarDistanceJam > 0)
				local isAntiAir = IsAntiAir(guns) and not unitDef.canFly
				ai.staysBehind[unitDefID] = STAYS_BEHIND and (isSensor or isAntiAir) or nil
				ai.isMobileRadar[unitDefID] = isPlain and unitDef.radarDistance >= MOBILE_RADAR_RANGE or nil
				local class = ClassOf(unitDef, guns)
				if class then
					unitClass[unitDefID] = class
					unitsOfClass[class][unitDefID] = 1
				end
				if unitDef.speed >= SCOUT.MIN_SPEED and cost <= SCOUT.MAX_COST and not unitDef.isBuilder then
					local isArmedAircraft = unitDef.canFly and guns.hitsGround
					local isLeftOut = isArmedAircraft or IsAntiAir(guns) or IsCrawlingBomb(unitDef)
					isScout[unitDefID] = not isLeftOut or nil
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

	-- A constructor builds a factory that builds it. Combat engineers and decoy commanders do not.
	for unitDefID in pairs(SimpleConstructorDefs) do
		for _, factoryDefID in ipairs(UnitDefs[unitDefID].buildOptions) do
			if SimpleFactoriesDefs[factoryDefID] and table.contains(UnitDefs[factoryDefID].buildOptions, unitDefID) then
				isConstructor[unitDefID] = true
			end
		end
	end

	local function BestExtraction(unitDefID)
		local best = 0 ---@type number
		for _, optionDefID in ipairs(UnitDefs[unitDefID].buildOptions) do
			best = math.max(best, UnitDefs[optionDefID].extractsMetal)
		end
		return best
	end

	-- Of the best extractor at the start of a game.
	local basicExtraction = math.huge ---@type number
	for unitDefID in pairs(SimpleCommanderDefs) do
		local best = BestExtraction(unitDefID)
		basicExtraction = best > 0 and math.min(basicExtraction, best) or basicExtraction
	end
	basicExtraction = basicExtraction < math.huge and basicExtraction or 0

	-- What the constructors of each tech level can build.
	local plainOptions, advancedOptions = {}, {} ---@type table<integer, true?>, table<integer, true?>
	for unitDefID in pairs(isConstructor) do
		local isAdvanced = BestExtraction(unitDefID) > BETTER_EXTRACTOR * basicExtraction or nil
		ai.isAdvancedConstructor[unitDefID] = isAdvanced
		local options = isAdvanced and advancedOptions or plainOptions
		for _, optionDefID in ipairs(UnitDefs[unitDefID].buildOptions) do
			options[optionDefID] = true
		end
	end

	-- By its label, or without one by who can build it. Commanders do not tell, as those that evolved build some of both.
	local function IsAdvanced(unitDefID)
		local label = tonumber(UnitDefs[unitDefID].customParams.techlevel)
		return (label or 1) >= 2 or (advancedOptions[unitDefID] and not plainOptions[unitDefID]) == true
	end

	for unitDefID in pairs(isRadar) do
		ai.isAdvancedRadar[unitDefID] = IsAdvanced(unitDefID) or nil
	end
	for unitDefID in pairs(energyStorageOf) do
		isPlainStorage[unitDefID] = not IsAdvanced(unitDefID) or nil
	end
	for unitDefID in pairs(metalStorageOf) do
		isPlainMetalStorage[unitDefID] = not IsAdvanced(unitDefID) or nil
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
		local isAdvanced = IsAdvanced(unitDefID)
		for _, optionDefID in ipairs(unitDef.buildOptions) do
			isAdvanced = isAdvanced or ai.isAdvancedConstructor[optionDefID] == true
		end
		isAdvancedFactory[unitDefID] = isAdvanced
	end

	-- What brings the power of the middle army type of the T1 factories to its cost, in the game as its options change it.
	---@return number
	local function PowerScale()
		local shares, isListed = {}, {} ---@type number[], table<integer, true?>
		for factoryDefID in pairs(SimpleFactoriesDefs) do -- the order does not matter
			for _, optionDefID in ipairs(isAdvancedFactory[factoryDefID] and {} or UnitDefs[factoryDefID].buildOptions) do
				local unitDef, guns = UnitDefs[optionDefID], gunsOf[optionDefID] ---@type any, any
				local isReadable = guns.damage > 0 and not guns.isHidden and unitDef.metalCost > 0
				if unitClass[optionDefID] == "army" and isReadable and not isListed[optionDefID] then
					isListed[optionDefID] = true
					shares[#shares + 1] = unitDef.metalCost / PowerOf(unitDef, guns)
				end
			end
		end
		table.sort(shares)
		return shares[math.ceil(#shares / 2)] or POWER.SCALE
	end

	local scale = PowerScale()
	for unitDefID, unitDef in pairs(UnitDefs) do
		threat[unitDefID] = StrengthOf(unitDef, gunsOf[unitDefID], scale)
	end

	-- Of the army types on the ground those that outrange every gun turret of T1 constructors, and the toughest of a short range.
	local function SetRoles()
		local longest = 0 ---@type number
		for unitDefID in pairs(isTurret) do
			local isPlain = plainOptions[unitDefID] and not IsAdvanced(unitDefID)
			longest = isPlain and math.max(longest, ai.groundRange[unitDefID]) or longest
		end
		local toughness, healths = {}, {} ---@type table<integer, number>, number[] for each metal
		for factoryDefID in pairs(SimpleFactoriesDefs) do -- the order does not matter
			for _, optionDefID in ipairs(UnitDefs[factoryDefID].buildOptions) do
				local unitDef, range = UnitDefs[optionDefID], ai.groundRange[optionDefID] ---@type any, number
				if unitClass[optionDefID] == "army" and not unitDef.canFly then
					ai.isSiege[optionDefID] = longest > 0 and range > longest or nil
					if range <= STAND_BACK.FRONT_RANGE and not toughness[optionDefID] then
						toughness[optionDefID] = unitDef.health / math.max(unitDef.metalCost, 1)
						-- The copies for scavengers would count twice.
						local isCopy = unitDef.customParams.isscavenger ~= nil
						healths[#healths + 1] = not isCopy and toughness[optionDefID] or nil
					end
				end
			end
		end
		table.sort(healths)
		local least = healths[#healths - math.floor(FRONT_SHARE * #healths) + 1] or math.huge
		for unitDefID, health in pairs(toughness) do
			ai.isFront[unitDefID] = health >= least or nil
		end
	end
	SetRoles()

	-- For a factory for aircraft whose units are no scouts: an unarmed one before a fighter, then the cheapest.
	local function AirScoutOf(factoryDef)
		local best, bestRank ---@type integer?, number?
		for _, optionDefID in ipairs(OptionsIn(factoryDef, SimpleUndefinedUnitDefs)) do
			local unitDef, guns = UnitDefs[optionDefID], gunsOf[optionDefID] ---@type any, any
			local rank = (guns.hitsAir and 1e6 or 0) + unitDef.metalCost ---@type number
			local isFast = unitDef.canFly and unitDef.speed >= SCOUT.MIN_SPEED
			if isFast and not (unitDef.isBuilder or guns.hitsGround) and rank < (bestRank or math.huge) then
				best, bestRank = optionDefID, rank
			end
		end
		return best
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
			local mayTakeAny = SCOUT.FOR_EVERY_AIR_LAB and factoryKind[unitDefID] == "air"
			scoutOf[unitDefID] = OptionsIn(unitDef, isScout)[1] or mayTakeAny and AirScoutOf(unitDef) or nil
		end
	end
	for _, scoutDefID in pairs(scoutOf) do -- after all of them, as another factory may have a better one
		isScout[scoutDefID] = true
	end
end
