-- The real unit defs of the game with Legion, for specs of luarules/simpleai/defs.lua: what the def files say, turned into
-- the fields that the engine shows as UnitDefs and WeaponDefs. Of these only what SimpleAI reads or may want to read.
--
--   local real = RealDefs.load()
--   local ai = SimpleAISupport.load(table.merge({ teams = { [0] = "SimpleAI" } }, real.setup)).ai
--   real.ids.armcom                                -- its unitDefID; the units are numbered in the order of their names
--   real.startUnits                                -- { "armcom", "corcom", "legcom" }, those of gamedata/sidedata.lua
--   real.setup.unitDefs[real.ids.armcom].weapons   -- each with weaponDef, onlyTargets and badTargets
--
-- As in the engine: customParams are strings, and `damages` has the default damage as number 0. Left out are the damages of
-- the other armour types.

local RealUnitDefs = VFS.Include("spec/support/real_unit_defs.lua")

local RealDefs = {}

local MAX_UNITS = 32000
local NO_WEAPON = "noweapon"

-- The def files write some keys in capitals. When both are there, any of them wins, as they say the same.
local function lowered(def)
	local lower = {}
	for key, value in pairs(def) do
		lower[type(key) == "string" and key:lower() or key] = value
	end
	return lower
end

local function numberOf(value, default)
	return tonumber(value) or default
end

local function isTrue(value, default)
	if value == nil then
		return default or false
	elseif type(value) == "number" or type(value) == "string" then
		return value ~= 0 and value ~= "0" and value ~= "false"
	end
	return value
end

local function stringsOf(params)
	local strings = {}
	for key, value in pairs(params or {}) do
		if type(value) == "boolean" then
			strings[key] = value and "1" or "0"
		elseif type(value) ~= "table" then
			strings[key] = tostring(value)
		end
	end
	return strings
end

---@return table<string, true>
local function categoriesOf(text)
	local categories = {}
	for name in (text or ""):lower():gmatch("%S+") do
		categories[name] = true
	end
	return categories
end

local function weaponDefOf(name, def)
	def = lowered(def)
	local damages = lowered(def.damage or {})
	return {
		name = name,
		type = def.weapontype or "Cannon",
		range = numberOf(def.range, 10),
		reload = numberOf(def.reloadtime, 1),
		salvoSize = numberOf(def.burst, 1),
		projectiles = numberOf(def.projectiles, 1),
		beamtime = numberOf(def.beamtime, 1),
		beamburst = isTrue(def.beamburst),
		interceptor = numberOf(def.interceptor, 0),
		stockpile = isTrue(def.stockpile),
		manualFire = isTrue(def.commandfire),
		paralyzer = isTrue(def.paralyzer),
		waterWeapon = isTrue(def.waterweapon),
		metalCost = numberOf(def.metalpershot, 0),
		energyCost = numberOf(def.energypershot, 0),
		damageAreaOfEffect = numberOf(def.areaofeffect, 8) / 2,
		edgeEffectiveness = numberOf(def.edgeeffectiveness, 0),
		damages = { [0] = numberOf(damages.default, 1) },
		customParams = stringsOf(def.customparams),
	}
end

-- Without its weapons and build options.
local function unitDefOf(name, def, moveDefs)
	def = lowered(def)
	local speed, canFly = numberOf(def.speed, numberOf(def.maxvelocity, 0) * 30), isTrue(def.canfly)
	local canMove, yardMap = isTrue(def.canmove), (def.yardmap or ""):lower()
	local buildSpeed = numberOf(def.workertime, 0)
	local isBuilder = isTrue(def.builder) and buildSpeed > 0
	local isImmobile = not canFly and speed <= 0
	local isBuilding = isImmobile and yardMap ~= ""
	local isTransport = numberOf(def.transportcapacity, 0) > 0
	local cloakCost = numberOf(def.cloakcost, 0)
	local moveDef = canMove and speed > 0 and not canFly and moveDefs[(def.movementclass or ""):lower()] or nil
	return {
		name = name,
		metalCost = numberOf(def.metalcost, 0),
		energyCost = numberOf(def.energycost, 0),
		health = numberOf(def.health, 100),
		speed = speed,
		xsize = math.max(2 * numberOf(def.footprintx, 1), 2),
		zsize = math.max(2 * numberOf(def.footprintz, 1), 2),
		customParams = stringsOf(def.customparams),
		modCategories = categoriesOf(def.category),
		canMove = canMove,
		canFly = canFly,
		canCloak = isTrue(def.cancloak, cloakCost ~= 0),
		cloakCostMoving = numberOf(def.cloakcostmoving, cloakCost),
		canResurrect = isTrue(def.canresurrect) and buildSpeed > 0,
		canAssist = isTrue(def.canassist, isBuilder and not isBuilding),
		canManualFire = isTrue(def.canmanualfire, isTrue(def.candgun)),
		isBuilder = isBuilder,
		isImmobile = isImmobile,
		isBuilding = isBuilding,
		isFactory = isTrue(def.isfactory, true) and isBuilder and isBuilding,
		isHoveringAirUnit = canFly and (isBuilder or isTransport or isTrue(def.hoverattack)),
		needGeo = isBuilding and yardMap:find("[gj]") ~= nil,
		moveDef = moveDef,
		buildSpeed = buildSpeed,
		buildDistance = math.max(numberOf(def.builddistance, 128), 38),
		reclaimSpeed = numberOf(def.reclaimspeed, buildSpeed),
		transportCapacity = numberOf(def.transportcapacity, 0),
		metalStorage = numberOf(def.metalstorage, 0),
		energyStorage = numberOf(def.energystorage, 0),
		extractsMetal = numberOf(def.extractsmetal, 0),
		energyMake = numberOf(def.energymake, 0),
		energyUpkeep = numberOf(def.energyupkeep, 0),
		windGenerator = numberOf(def.windgenerator, 0),
		tidalGenerator = numberOf(def.tidalgenerator, 0),
		radarDistance = numberOf(def.radardistance, 0),
		radarDistanceJam = numberOf(def.radardistancejam, 0),
		minWaterDepth = numberOf(def.minwaterdepth, -10e6),
		maxWaterDepth = numberOf(def.maxwaterdepth, 10e6),
		maxThisUnit = math.min(numberOf(def.maxthisunit, numberOf(def.unitrestricted, MAX_UNITS)), MAX_UNITS),
		maxWeaponRange = 0,
		deathExplosion = (def.explodeas or NO_WEAPON):lower(),
		weapons = {},
		buildOptions = {},
	}
end

local function sortedNames(defs)
	local names = {}
	for name in pairs(defs) do
		names[#names + 1] = name
	end
	table.sort(names)
	return names
end

-- By name in lower case. The depth is that of the ships at least, and of the others at most.
local function moveDefsOf(defs)
	local moveDefs = {}
	for _, def in pairs(defs) do
		def = lowered(def)
		local isShip = def.speedmodclass == 3
		local depth = isShip and numberOf(def.minwaterdepth, 10) or numberOf(def.maxwaterdepth, 1e6)
		moveDefs[def.name:lower()] = { name = def.name:lower(), depth = depth }
	end
	return moveDefs
end

local cached = {} ---@type table<string, table?> loading takes two seconds

---@param modOptions table? besides the one for Legion
---@return { setup: table, ids: table<string, integer>, startUnits: string[] } real the same tables each time without modOptions
function RealDefs.load(modOptions)
	if cached.real and not modOptions then
		return cached.real
	end
	local defs = RealUnitDefs.allDefs(table.merge({ experimentallegionfaction = true }, modOptions or {}))

	local weaponDefs, weaponDefNames, weaponIDs = {}, {}, {}
	defs.weapondefs[NO_WEAPON] = defs.weapondefs[NO_WEAPON] or {}
	for id, name in ipairs(sortedNames(defs.weapondefs)) do
		local weaponDef = weaponDefOf(name:lower(), defs.weapondefs[name])
		weaponDefs[id], weaponDefNames[name:lower()], weaponIDs[name:lower()] = weaponDef, weaponDef, id
	end

	local moveDefs = moveDefsOf(defs.movedefs)
	local unitDefs, ids = {}, {}
	for id, name in ipairs(sortedNames(defs.unitdefs)) do
		unitDefs[id], ids[name] = unitDefOf(name, defs.unitdefs[name], moveDefs), id
	end
	for name, id in pairs(ids) do
		local def, unitDef = lowered(defs.unitdefs[name]), unitDefs[id]
		for i = 1, table.maxn(def.buildoptions or {}) do
			unitDef.buildOptions[#unitDef.buildOptions + 1] = ids[def.buildoptions[i]]
		end
		for i = 1, table.maxn(def.weapons or {}) do
			local weapon = lowered(def.weapons[i] or {})
			local weaponID = weaponIDs[(weapon.name or weapon.def or ""):lower()]
			if weaponID then
				unitDef.maxWeaponRange = math.max(unitDef.maxWeaponRange, weaponDefs[weaponID].range)
				local targets = categoriesOf(weapon.onlytargetcategory)
				unitDef.weapons[#unitDef.weapons + 1] = {
					weaponDef = weaponID,
					onlyTargets = next(targets) and targets or { all = true }, -- in the engine every category there is
					badTargets = categoriesOf(weapon.badtargetcategory),
				}
			end
		end
		unitDef.deathExplosion = weaponIDs[unitDef.deathExplosion] and unitDef.deathExplosion or NO_WEAPON
	end

	-- The start unit of a random side is a placeholder. It has build options too, but is no commander.
	local startUnits = {}
	for _, side in ipairs(VFS.Include("gamedata/sidedata.lua")) do
		local unitDef = unitDefs[ids[side.startunit]]
		startUnits[#startUnits + 1] = unitDef and unitDef.customParams.iscommander and side.startunit or nil
	end
	local setup = { unitDefs = unitDefs, weaponDefs = weaponDefs, weaponDefNames = weaponDefNames }
	local real = { setup = setup, ids = ids, startUnits = startUnits }
	cached.real = not modOptions and real or cached.real
	return real
end

return RealDefs
