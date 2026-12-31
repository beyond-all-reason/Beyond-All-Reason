-- spec/luarules/simpleai/real_defs.lua: the real unit defs have the fields that the engine makes of them

local RealDefs = VFS.Include("spec/luarules/simpleai/real_defs.lua")
local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

describe("The real unit defs for the specs of SimpleAI", function()
	local real = RealDefs.load()
	local ids, unitDefs, weaponDefs = real.ids, real.setup.unitDefs, real.setup.weaponDefs

	it("have the start unit of every side, but not the placeholder of a random one", function()
		assert.are.same({ "armcom", "corcom", "legcom" }, real.startUnits)
		assert.is_true(#unitDefs[ids.dummycom].buildOptions > 0)
	end)

	it("name build options, weapons and explosions that exist", function()
		for _, def in ipairs(unitDefs) do
			for _, optionID in ipairs(def.buildOptions) do
				assert.is_table(unitDefs[optionID], def.name)
			end
			for _, weapon in ipairs(def.weapons) do
				assert.is_table(weaponDefs[weapon.weaponDef], def.name)
				assert.is_not_nil(next(weapon.onlyTargets), def.name)
			end
			assert.is_table(real.setup.weaponDefNames[def.deathExplosion], def.name)
		end
	end)

	-- As an engine showed them in a game.
	for name, expected in pairs({
		armlab = { isBuilding = true, isFactory = true, isImmobile = true, isBuilder = true, canAssist = false },
		armck = { isImmobile = false, isBuilding = false, isFactory = false, isBuilder = true, canMove = true },
		legnanotc = { isBuilding = false, isImmobile = true, isBuilder = true, isFactory = false, canAssist = true },
		armpeep = { canFly = true, isImmobile = false, isHoveringAirUnit = false },
		corca = { canFly = true, isBuilder = true, isHoveringAirUnit = true },
		armgeo = { needGeo = true, isBuilding = true },
		armrectr = { canResurrect = true, isBuilder = true, buildOptions = {} },
		legcom = { canManualFire = true, canCloak = true },
	}) do
		it("derive from the fields of the def files: " .. name, function()
			for field, value in pairs(expected) do
				assert.are.same(value, unitDefs[ids[name]][field], field)
			end
		end)
	end

	it("tell what a weapon hits and costs, and how deep a unit can go", function()
		local function weaponOf(name)
			local weapon = unitDefs[ids[name]].weapons[1]
			return weaponDefs[weapon.weaponDef], weapon.onlyTargets
		end
		local missile, targets = weaponOf("armrl")
		assert.are.same({ vtol = true }, targets)
		assert.are.equal("MissileLauncher", missile.type)
		assert.are.equal("TorpedoLauncher", weaponOf("legctl").type)
		assert.is_true(weaponOf("armamd").interceptor > 0)
		assert.is_true(unitDefs[ids.armcroc].moveDef.depth > 100)
		assert.is_true(unitDefs[ids.armck].moveDef.depth < 100)
		local bomb = unitDefs[ids.legkam].weapons
		assert.is_true(weaponDefs[bomb[#bomb].weaponDef].metalCost > unitDefs[ids.legkam].metalCost)
	end)

	it("are classed by SimpleAI for every side", function()
		local ai = assert(SimpleAISupport.load(table.merge({ teams = { [0] = "SimpleAI" } }, real.setup)).ai)
		for _, name in ipairs(real.startUnits) do
			local options = ai.BuildOptions[ids[name]]
			for _, kind in ipairs({ "extractors", "generators", "factories", "radars", "turrets", "antiAirTurrets" }) do
				assert.is_true(#options[kind] > 0, name .. " " .. kind)
			end
		end
		assert.are.equal("land", ai.factoryKind[ids.leglab])
		assert.are.equal(ids.legck, ai.constructorOf[ids.leglab])
		assert.is_true(ai.isAdvancedConstructor[ids.legack])
	end)
end)
