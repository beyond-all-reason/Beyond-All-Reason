-- luarules/simpleai/defs.lua with the real unit defs: every faction of the game, Legion too, gives SimpleAI all that it needs.
-- A new faction takes part as soon as gamedata/sidedata.lua has its start unit. No case names a unit.

local RealDefs = VFS.Include("spec/luarules/simpleai/real_defs.lua")
local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

---@param real table
---@param isDry boolean? no water on the map
---@return SimpleAIContext
local function load(real, isDry)
	local lowest = isDry and 10 or -300
	local setup = { teams = { [0] = "SimpleAI" }, spring = {} } ---@type table
	function setup.spring.GetGroundExtremes()
		return lowest, 100, lowest, 100
	end
	return (assert(SimpleAISupport.load(table.merge(setup, real.setup)).ai))
end

local real = RealDefs.load()
local unitDefs, weaponDefs = real.setup.unitDefs, real.setup.weaponDefs

local function weaponsWhere(def, test)
	local count = 0
	for _, weapon in ipairs(def.weapons) do
		local weaponDef = weaponDefs[weapon.weaponDef]
		count = count + (test(weaponDef, weaponDef.customParams) and 1 or 0)
	end
	return count
end

local function hasWeapon(def, test)
	return weaponsWhere(def, test) > 0
end

local function hasOnly(def, test)
	return #def.weapons > 0 and weaponsWhere(def, test) == #def.weapons
end

local REASONS = {} ---@type { [1]: string, [2]: fun(def: table): any }[]

---Why SimpleAI has no use for a type, by its fields. The first one that fits counts.
local function reason(name, fits)
	REASONS[#REASONS + 1] = { name, fits }
end

reason("stands on a vent", function(def)
	return def.needGeo
end)
reason("wall", function(def)
	return def.modCategories.object or def.customParams.objectify
end)
reason("mine", function(def)
	return def.modCategories.mine
end)
reason("clears mines", function(def)
	return def.customParams.minesweeper
end)
reason("transport", function(def)
	return def.transportCapacity > 0
end)
reason("builder that no factory of its own builds", function(def)
	return def.isBuilder and not def.isFactory
end)
reason("shoots missiles down", function(def)
	return hasWeapon(def, function(weaponDef)
		return weaponDef.interceptor > 0
	end)
end)
reason("shield", function(def)
	return hasWeapon(def, function(weaponDef)
		return weaponDef.type == "Shield"
	end)
end)
reason("crawling bomb", function(def)
	return def.canMove and #def.weapons > 0 and def.maxWeaponRange < 100
end)
reason("for one flight", function(def)
	return hasWeapon(def, function(weaponDef)
		return weaponDef.metalCost > def.metalCost
	end)
end)
reason("does no damage", function(def)
	return hasOnly(def, function(weaponDef, params)
		return weaponDef.paralyzer or params.bogus or (weaponDef.damages[0] <= 1 and not params.carried_unit)
	end)
end)
reason("torpedoes on land", function(def)
	local isLauncher = hasOnly(def, function(weaponDef)
		return weaponDef.type == "TorpedoLauncher"
	end)
	return isLauncher and def.isImmobile and def.minWaterDepth <= 0
end)
reason("silo or long-range cannon", function(def)
	local isSilo = hasOnly(def, function(weaponDef, params)
		return weaponDef.manualFire or weaponDef.range > 3000 or params.bogus
	end)
	return isSilo and def.isImmobile
end)
reason("drone tower, a known gap", function(def)
	local hasDrones = hasOnly(def, function(_, params)
		return params.carried_unit
	end)
	return hasDrones and def.isImmobile
end)
reason("building for sight, jamming or targeting", function(def)
	local makesEnergy = def.energyMake > 19 or def.windGenerator > 0 or def.tidalGenerator > 0 or def.customParams.solar
	local isUseful = makesEnergy or def.extractsMetal > 0 or def.radarDistance >= 1000
	isUseful = isUseful or def.customParams.energyconv_capacity
	isUseful = isUseful or def.energyStorage > def.energyCost or def.metalStorage > def.metalCost
	return def.isImmobile and #def.weapons == 0 and not isUseful
end)

local function reasonOf(def)
	for _, entry in ipairs(REASONS) do
		if entry[2](def) then
			return entry[1]
		end
	end
end

for _, startUnit in ipairs(real.startUnits) do
	describe("The faction of " .. startUnit, function()
		local startDefID = real.ids[startUnit]
		local ai = load(real)
		local line, report = ai.DescribeTypes(startDefID)

		local function factoriesWhere(test)
			local found = {}
			for _, unitDefID in ipairs(report.reachable) do
				if ai.SimpleFactoriesDefs[unitDefID] and test(unitDefID) then
					found[#found + 1] = unitDefID
				end
			end
			return found
		end

		it("has types that SimpleAI can use, or a reason why not", function()
			local names, unknown = {}, {}
			for _, unitDefID in ipairs(report.unused) do
				local def = unitDefs[unitDefID]
				local why = reasonOf(def)
				if why then
					names[why] = (names[why] and names[why] .. " " or "") .. def.name
				else
					unknown[#unknown + 1] = def.name
				end
			end
			print("\n" .. line)
			for _, entry in ipairs(REASONS) do
				if names[entry[1]] then
					print("  " .. entry[1] .. ": " .. names[entry[1]])
				end
			end
			assert.are.same({}, unknown)
			assert.are.same({}, report.missing)
		end)

		it("can build at the start what a base needs, on a dry map too", function()
			local needs = { "extractors", "generators", "factories", "radars", "turrets", "antiAirTurrets" }
			for _, world in ipairs({ ai, load(real, true) }) do
				local options = world.BuildOptions[startDefID]
				for _, kind in ipairs(needs) do
					assert.is_true(#options[kind] > 0, kind)
				end
			end
		end)

		it("gets from a land constructor to an advanced one, which makes more of everything", function()
			local function best(builderDefID, kind, valueOf)
				local most = 0
				for _, optionDefID in ipairs(ai.BuildOptions[builderDefID][kind]) do
					most = math.max(most, valueOf(unitDefs[optionDefID], optionDefID))
				end
				return most
			end
			local VALUES = {
				extractors = function(def)
					return def.extractsMetal
				end,
				converters = function(def)
					return tonumber(def.customParams.energyconv_capacity)
				end,
				generators = function(_, unitDefID)
					return ai.energyOutput[unitDefID]
				end,
			}
			local plainFactories = factoriesWhere(function(unitDefID)
				return ai.factoryKind[unitDefID] == "land" and not ai.isAdvancedFactory[unitDefID]
			end)
			local ways = 0
			for _, factoryDefID in ipairs(plainFactories) do
				local constructorDefID = ai.constructorOf[factoryDefID] --[[@as integer]]
				for _, optionDefID in ipairs(ai.BuildOptions[constructorDefID].factories) do
					local advancedDefID = ai.constructorOf[optionDefID] ---@type integer?
					local isAdvanced = ai.isAdvancedFactory[optionDefID] ---@type boolean
					if isAdvanced and ai.factoryKind[optionDefID] == "land" and advancedDefID then
						ways = ways + 1
						assert.is_true(ai.isAdvancedConstructor[advancedDefID])
						for kind, valueOf in pairs(VALUES) do
							local before = best(constructorDefID, kind, valueOf)
							assert.is_true(best(advancedDefID, kind, valueOf) > before, kind)
						end
					end
				end
			end
			assert.is_true(ways > 0)
		end)

		it("has an army in every factory with a constructor, and a scout in every one for aircraft", function()
			local isIn = {}
			local factories = factoriesWhere(function(unitDefID)
				return ai.factoryKind[unitDefID] ~= "none"
			end)
			for _, factoryDefID in ipairs(factories) do
				local name, kind = unitDefs[factoryDefID].name, ai.factoryKind[factoryDefID]
				isIn[kind] = true
				assert.is_true(#ai.BuildOptions[factoryDefID].army > 0, name)
				if kind == "air" then
					local scoutDefID = ai.scoutOf[factoryDefID]
					assert.is_true(ai.isScout[scoutDefID], name)
					assert.is_true(unitDefs[scoutDefID].canFly, name)
				end
			end
			assert.are.same({ air = true, hover = true, land = true, water = true }, isIn)
		end)

		-- The strongest gun of a type never reaches further than its longest weapon, and all that fights has a threat.
		it("has a threat and a range against the ground for its army and its gun turrets", function()
			for _, unitDefID in ipairs(report.reachable) do
				local name, kind = unitDefs[unitDefID].name, report.kindOf[unitDefID]
				local isFighter = kind == "army" or kind == "turrets"
				assert.is_true(ai.groundRange[unitDefID] <= ai.maxWeaponRange[unitDefID], name)
				if isFighter then
					assert.is_true(ai.threat[unitDefID] > 0 and ai.groundRange[unitDefID] >= 100, name)
				elseif kind == "antiAirUnits" or kind == "antiAirTurrets" then
					assert.are.same({ 0, 0 }, { ai.threat[unitDefID], ai.groundRange[unitDefID] }, name)
				end
			end
		end)
	end)
end

describe("SimpleAI's rules for unit types", function()
	-- Every table by unitDefID that a tech level has a part in.
	local function levelsOf(ai)
		local options = {}
		for unitDefID, lists in pairs(ai.BuildOptions) do
			options[unitDefID] = { lists.energyStorages, lists.metalStorages }
		end
		return { ai.isAdvancedConstructor, ai.isAdvancedFactory, ai.isAdvancedRadar, options }
	end

	it("find tech level 2 as its label does, and without that label too", function()
		local ai = load(real)
		for unitDefID in pairs(ai.isConstructor) do
			local isLabelled = tonumber(unitDefs[unitDefID].customParams.techlevel or 1) >= 2
			assert.are.equal(isLabelled, ai.isAdvancedConstructor[unitDefID] == true, unitDefs[unitDefID].name)
		end
		local expected = levelsOf(ai)
		local plainDefs = {}
		for unitDefID, def in ipairs(unitDefs) do
			plainDefs[unitDefID] = table.shallowCopy(def)
			plainDefs[unitDefID].customParams = table.shallowCopy(def.customParams)
			plainDefs[unitDefID].customParams.techlevel = nil
		end
		local setup = table.shallowCopy(real.setup)
		setup.unitDefs = plainDefs
		local found = levelsOf(load({ setup = setup }))
		-- Those of the start units: the others have factories of the third level that nobody builds.
		for _, startUnit in ipairs(real.startUnits) do
			local _, report = ai.DescribeTypes(real.ids[startUnit])
			for _, unitDefID in ipairs(report.reachable) do
				for i, levels in ipairs(expected) do
					assert.are.same(levels[unitDefID], found[i][unitDefID], unitDefs[unitDefID].name)
				end
			end
		end
	end)

	it("find the same constructors of tech level 2 when a mod option adds better extractors", function()
		local more = RealDefs.load({ experimentalextraunits = true })
		local ai, names = load(more), {}
		for _, defs in ipairs({ real.setup.unitDefs, more.setup.unitDefs }) do
			local found = defs == unitDefs and load(real).isAdvancedConstructor or ai.isAdvancedConstructor
			for unitDefID in pairs(found) do
				local name = defs[unitDefID].name
				names[name] = (names[name] or 0) + 1
			end
		end
		for name, count in pairs(names) do
			assert.are.equal(2, count, name)
		end
	end)

	-- For whoever removes the labels, or gives a new unit a wrong one. The rules count.
	it("list the types whose label says something else", function()
		local wet, dry, differences = load(real), load(real, true), {}
		for unitDefID, def in ipairs(unitDefs) do
			local label, class = def.customParams.unitgroup, wet.unitClass[unitDefID]
			local isAntiAir = class == "antiAir" or wet.SimpleAntiAirTurretDefs[unitDefID] ~= nil
			local isMine = def.modCategories.mine or def.isBuilder or def.modCategories.groundscout
			local isBomb = def.canMove and #def.weapons > 0 and def.maxWeaponRange < 100 and not isMine
			for kind, says in pairs({
				aa = isAntiAir,
				explo = isBomb and not def.isImmobile,
				sub = class == "army" and not dry.unitClass[unitDefID],
			}) do
				local isMobileKind = kind == "aa" or not def.isImmobile
				if isMobileKind and (label == kind) ~= says and not def.customParams.drone then
					differences[#differences + 1] = ("%s is %s%s"):format(def.name, says and "" or "not ", kind)
				end
			end
		end
		print("\nunitgroup against the weapons: " .. table.concat(differences, ", "))
		assert.is_true(#differences < 30)
	end)
end)
