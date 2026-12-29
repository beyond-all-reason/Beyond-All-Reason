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

	-- Weapons that make a building a turret. Shields have less range, silos and the longest cannons more.
	local GUN_RANGE = { LEAST = 100, MOST = 3000 }
	local RADAR_RANGE = 1000 -- at least, as silos have a little of it, too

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
	local isSupport, isArmyBuilder = ai.isSupport, ai.isArmyBuilder
	local canFly, canResurrect, cloaksWhenFinished = ai.canFly, ai.canResurrect, ai.cloaksWhenFinished
	local dgunImmune, maxWeaponRange, buildDistance = ai.dgunImmune, ai.maxWeaponRange, ai.buildDistance
	local minGroundHeight, maxGroundHeight = ai.minGroundHeight, ai.maxGroundHeight
	local unitClass, isConstructor, constructorOf = ai.unitClass, ai.isConstructor, ai.constructorOf
	local factoryKind, isAdvancedFactory = ai.factoryKind, ai.isAdvancedFactory
	local metalCost, energyCost, buildValue = ai.metalCost, ai.energyCost, ai.buildValue
	local energyOutput, isTurret, isRadar = ai.energyOutput, ai.isTurret, ai.isRadar

	local SimpleGeneratorDefs = {}
	local SimpleConverterDefs = {}
	local unitsOfClass = { army = {}, antiAir = {}, resurrector = {} }
	local blocked = {} -- defs that no team can build this game
	local isWaterMap = unitRestrictions.shouldShowWaterUnits()
	local isWindDisabled = unitRestrictions.isWindDisabled()

	-- Nil for what factories should not make: support units, spies, scouts, crawling bombs, units that only paralyze.
	local function ClassOf(unitDef, canDamage)
		local group = unitDef.customParams.unitgroup
		if unitDef.canResurrect then
			return "resurrector"
		elseif not canDamage or unitDef.isBuilder or unitDef.modCategories.groundscout or group == "explo" then
			return nil
		elseif group == "aa" then
			return "antiAir"
		end
		return (group ~= "sub" or isWaterMap) and "army" or nil
	end

	-- Per second. A solar collector has a negative upkeep instead of an output.
	local function EnergyOutputOf(unitDef)
		local fromWind = math.min((Game.windMin + Game.windMax) / 2, unitDef.windGenerator)
		local output = unitDef.energyMake - math.min(unitDef.energyUpkeep, 0) + fromWind
		output = output + unitDef.tidalGenerator * Game.tidal
		return output > 0 and output or nil
	end

	for unitDefID, unitDef in pairs(UnitDefs) do
		energyOutput[unitDefID] = EnergyOutputOf(unitDef)
		metalCost[unitDefID], energyCost[unitDefID] = unitDef.metalCost, unitDef.energyCost
		buildValue[unitDefID] = math.max(unitDef.metalCost, unitDef.energyCost / ENERGY_PER_METAL)
		maxWeaponRange[unitDefID] = unitDef.maxWeaponRange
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

		local armed, canDamage, isGun = false, false, false
		if not skip then
			if #unitDef.weapons > 0 then
				for i = 1, #unitDef.weapons do
					local wDef = WeaponDefs[unitDef.weapons[i].weaponDef]

					---@diagnostic disable
					if wDef.interceptor == 0 then
						armed = true
						canDamage = canDamage or not wDef.paralyzer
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
			else
				SimpleUndefinedUnitDefs[unitDefID] = 1
				isSupport[unitDefID] = not armed and not unitDef.canFly
				isArmyBuilder[unitDefID] = unitDef.isBuilder
				local class = ClassOf(unitDef, canDamage)
				if class then
					unitClass[unitDefID] = class
					unitsOfClass[class][unitDefID] = 1
				end
			end
		end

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
		isAdvancedFactory[unitDefID] = (tonumber(unitDef.customParams.techlevel) or 1) >= 2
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
				army = OptionsIn(unitDef, unitsOfClass.army),
				antiAirUnits = OptionsIn(unitDef, unitsOfClass.antiAir),
				resurrectors = OptionsIn(unitDef, unitsOfClass.resurrector),
			}
		end
	end
end
