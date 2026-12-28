-- economy.lua -----------------------------------------------------------------
-- What builders build next, and what factories produce.

---@param ai SimpleAIContext
return function(ai)
	-- An area reclaim or repair order may never end by itself, so it is stopped after this many frames.
	local AREA_WORK_FRAMES = 900

	-- Further metal spots are left to the constructors.
	local COMMANDER_MEX_RANGE = 1500

	local FACTORY_QUEUE_LIMIT = 5

	local random = math.random
	local CMD_RECLAIM = CMD.RECLAIM
	local CMD_REPAIR = CMD.REPAIR
	local OPT_ALT = CMD.OPT_ALT
	local OPT_SHIFT = CMD.OPT_SHIFT
	local OPT_ALT_CTRL = OPT_ALT + CMD.OPT_CTRL
	local OPT_SHIFT_ALT_CTRL = OPT_SHIFT + OPT_ALT_CTRL
	local math_huge = math.huge

	local spGetGroundHeight = Spring.GetGroundHeight
	local spGetUnitPosition = Spring.GetUnitPosition
	local spGetTeamResources = Spring.GetTeamResources
	local spGetFactoryCommandCount = Spring.GetFactoryCommandCount

	local AREA_WORK_RADIUS, ANTI_AIR, BuildOptions = ai.AREA_WORK_RADIUS, ai.ANTI_AIR, ai.BuildOptions
	local SimpleFactoriesCount, SimpleFactories = ai.SimpleFactoriesCount, ai.SimpleFactories
	local SimpleT1Mexes, SimpleFactoryDelay = ai.SimpleT1Mexes, ai.SimpleFactoryDelay
	local antiAirCount, antiAirWanted, antiAirFailed = ai.antiAirCount, ai.antiAirWanted, ai.antiAirFailed
	local isConstructorAI, areaWorkEnds, lastMexSpot = ai.isConstructorAI, ai.areaWorkEnds, ai.lastMexSpot
	local commanderHome, commanderRetreats = ai.commanderHome, ai.commanderRetreats
	local GiveOrderAt, MoveToOwnBuilding = ai.GiveOrderAt, ai.MoveToOwnBuilding
	local IsCareful, IsNearHome, MoveHome = ai.IsCareful, ai.IsNearHome, ai.MoveHome
	local FitsDepth, SimpleBuildOrder = ai.FitsDepth, ai.SimpleBuildOrder
	local SimpleGetClosestMexSpot = ai.SimpleGetClosestMexSpot

	-- Returns nil when the list is empty or the team may not build the pick at the moment.
	local function RandomOption(list, builderDefID)
		if #list == 0 then
			return nil
		end
		local pick = list[random(1, #list)]
		local buildBlocking = GG.BuildBlocking
		if buildBlocking and buildBlocking.IsUnitBlocked(pick, ai.slotTeamID, builderDefID) then
			return nil
		end
		return pick
	end

	-- One of the first turrets in the list that fit the ground height at the builder.
	local function RandomAntiAirTurret(turrets, builderDefID, x, z)
		local groundHeight = spGetGroundHeight(x, z)
		local fitting = {}
		for i = 1, #turrets do
			if #fitting < ANTI_AIR.CHOICES and FitsDepth(turrets[i], groundHeight) then
				fitting[#fitting + 1] = turrets[i]
			end
		end
		return RandomOption(fitting, builderDefID)
	end

	-- A factory type the team does not own yet, among those that have something to produce.
	local function RandomNewFactory(factories, unitTeam, builderDefID)
		local candidates = {}
		for i = 1, #factories do
			local factoryDefID = factories[i]
			local products = BuildOptions[factoryDefID]
			local isOwned = (SimpleFactories[unitTeam][factoryDefID] or 0) > 0
			if not isOwned and #products.constructors + #products.undefinedUnits > 0 then
				candidates[#candidates + 1] = factoryDefID
			end
		end
		return RandomOption(candidates, builderDefID)
	end

	function ai.SimpleConstructionProjectSelection(unitID, unitDefID, unitTeam, type)
		--tracy.ZoneBeginN("SimpleAI:SimpleConstructionProjectSelection")
		local success = false

		local mcurrent, mstorage, _, _, _ = spGetTeamResources(unitTeam, "metal")
		local ecurrent, estorage, _, _, _ = spGetTeamResources(unitTeam, "energy")
		local rich = mcurrent > mstorage * 0.75 and ecurrent > estorage * 0.75
		local unitposx, unitposy, unitposz = spGetUnitPosition(unitID)
		---@cast unitposx number
		---@cast unitposz number

		-- Careful and retreating commanders stay near their team's home.
		local isRetreating = commanderRetreats[unitID]
		local home = type == "Commander" and (isRetreating or IsCareful(unitTeam)) and commanderHome[unitTeam] or nil
		if home and not IsNearHome(home, unitposx, unitposz) then
			MoveHome(unitID, unitTeam, 0)
			return
		end

		local options = BuildOptions[unitDefID]
		local turrets = antiAirCount[unitTeam] < ANTI_AIR.MAX and options.turrets or options.otherTurrets
		local needsMetal = mcurrent < mstorage * 0.30
		local wantsFirstExtractors = type == "Commander" and SimpleT1Mexes[unitTeam] < 3 and not isRetreating
		local extractorDefID, mexspot
		local mexspotpos -- nil until looked up, false when there is none
		local newFactory -- nil until looked up, false when there is none
		local searched = false -- one build position search per visit

		-- After a failed search the next visit is left to the other projects, as there may be no place for a turret.
		local antiAirDefID = antiAirCount[unitTeam] < antiAirWanted[unitTeam]
			and not antiAirFailed[unitID]
			and RandomAntiAirTurret(options.antiAirTurrets, unitDefID, unitposx, unitposz)
		antiAirFailed[unitID] = nil
		if antiAirDefID then
			searched = true
			if SimpleBuildOrder(unitID, antiAirDefID, home) then
				return
			end
			antiAirFailed[unitID] = true
		end

		for b1 = 1, 10 do
			local placement -- project to place next to an own building
			SimpleFactoryDelay[unitTeam] = SimpleFactoryDelay[unitTeam] - 1
			local r = random(0, 20)
			-- Rolls above 10 stay with the other projects, as a missing factory type may have no place on this map.
			local wantsFactory = SimpleFactoriesCount[unitTeam] < 1
				or (SimpleFactoryDelay[unitTeam] <= 0 and ((rich and r <= 10) or r == 6))
			if wantsFactory and newFactory == nil then
				newFactory = RandomNewFactory(options.factories, unitTeam, unitDefID) or false
			end
			if mexspotpos == nil and (wantsFirstExtractors or needsMetal or r == 1) then
				extractorDefID = RandomOption(options.extractors, unitDefID)
				if extractorDefID then
					local maxDistSq = type == "Commander" and COMMANDER_MEX_RANGE * COMMANDER_MEX_RANGE or math_huge
					mexspotpos, mexspot =
						SimpleGetClosestMexSpot(unitposx, unitposz, extractorDefID, maxDistSq, unitID, home)
				end
				if not mexspotpos then
					mexspotpos = false
					lastMexSpot[unitID] = nil
				end
			end
			if wantsFirstExtractors and mexspotpos then
				GiveOrderAt(unitID, -extractorDefID, mexspotpos.x, mexspotpos.y, mexspotpos.z, 0, OPT_SHIFT)
				lastMexSpot[unitID] = mexspot
				success = true
			elseif r == 6 and newFactory then
				-- Before the resources, which take nearly every other roll of a team that spends all it has.
				placement = newFactory
			elseif #options.generators > 0 and (ecurrent < estorage * 0.75 or r == 0) then
				placement = RandomOption(options.generators, unitDefID)
			elseif mexspotpos and type ~= "Commander" and (needsMetal or r == 1) then
				GiveOrderAt(unitID, -extractorDefID, mexspotpos.x, mexspotpos.y, mexspotpos.z, 0, OPT_SHIFT)
				lastMexSpot[unitID] = mexspot
				success = true
				local isUpgrade = mexspot and mexspotpos ~= mexspot
				for xoffset = 100, -100, -200 do
					for zoffset = 100, -100, -200 do
						local turretDefID = not isUpgrade and random(0, 3) == 0 and RandomOption(turrets, unitDefID)
						if turretDefID then
							GiveOrderAt(
								unitID,
								-turretDefID,
								mexspotpos.x + xoffset,
								mexspotpos.y,
								mexspotpos.z + zoffset,
								random(0, 3),
								OPT_SHIFT
							)
						end
					end
				end
			elseif
				not mexspotpos
				and #options.converters > 0
				and ((needsMetal and ecurrent > estorage * 0.85) or r == 1)
			then
				placement = RandomOption(options.converters, unitDefID)
			elseif r == 2 or r == 3 or r == 4 or r == 5 then
				placement = RandomOption(turrets, unitDefID)
			elseif newFactory and wantsFactory then
				placement = newFactory
			elseif r == 11 and not home then
				success = MoveToOwnBuilding(unitID, 10, OPT_SHIFT_ALT_CTRL)
			elseif (r == 12 or r == 13) and type ~= "Commander" and not searched then
				local cmdID = r == 12 and CMD_RECLAIM or CMD_REPAIR
				GiveOrderAt(unitID, cmdID, unitposx, unitposy, unitposz, AREA_WORK_RADIUS, 0)
				areaWorkEnds[unitID] = ai.slotFrame + AREA_WORK_FRAMES
				success = true
			else
				local r2 = random(0, 1)
				placement = RandomOption(r2 == 0 and options.undefinedBuildings or turrets, unitDefID)
			end
			if placement and not searched then
				searched = true
				success = SimpleBuildOrder(unitID, placement, home)
			end
			if success then
				break
			end
		end --tracy.ZoneEnd()
	end

	function ai.SimpleFactoryProjectSelection(unitID, unitDefID, unitTeam)
		if spGetFactoryCommandCount(unitID) >= FACTORY_QUEUE_LIMIT then
			return
		end
		local mcurrent, mstorage = spGetTeamResources(unitTeam, "metal")
		local options = BuildOptions[unitDefID]
		local r = random(0, 5)
		local wantsConstructor = r == 0 or (r <= 2 and mcurrent > mstorage * 0.9) or isConstructorAI[unitTeam]
		local wanted, other = options.undefinedUnits, options.constructors
		if wantsConstructor then
			wanted, other = other, wanted
		end
		local project = RandomOption(wanted, unitDefID) or RandomOption(other, unitDefID)
		if project then
			local x, y, z = spGetUnitPosition(unitID)
			GiveOrderAt(unitID, -project, x, y, z, 0, 0)
		end
	end
end
