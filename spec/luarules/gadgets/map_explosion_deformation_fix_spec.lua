local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local GADGET_PATH = "luarules/gadgets/map_explosion_deformation_fix.lua"

local FACTORY_DEF_ID = 1
local UNLEVELLED_DEF_ID = 2
local TANK_DEF_ID = 3

local FLAG_COUNT = 7 -- the last one blocks height changes

local UNIT_DEFS = {
	[FACTORY_DEF_ID] = { isBuilding = true, levelGround = true },
	[UNLEVELLED_DEF_ID] = { isBuilding = true, levelGround = false },
	[TANK_DEF_ID] = { isBuilding = false, levelGround = true },
}

describe("map_explosion_deformation_fix", function()
	local units ---@type table<integer, boolean[]>
	local calls ---@type integer
	local gadget ---@type table

	before_each(function()
		units, calls = {}, 0
		local env = SpecEnv.new({
			gadget = {},
			gadgetHandler = {
				IsSyncedCode = function()
					return true
				end,
			},
			Game = { squareSize = 8, footprintScale = 2 },
			WeaponDefs = {},
			UnitDefs = UNIT_DEFS,
			Spring = {
				-- The engine leaves a flag alone when its argument is nil.
				SetUnitBlocking = function(unitID, ...)
					calls = calls + 1
					for flag = 1, FLAG_COUNT do
						local value = select(flag, ...)
						if value ~= nil then
							units[unitID][flag] = value
						end
					end
				end,
			},
		})
		SpecEnv.include(env, GADGET_PATH)
		gadget = env.gadget
	end)

	it("lets craters form under a factory and changes no other blocking flag", function()
		units[1] = { true, true, false, true, false, true, true }

		gadget:UnitCreated(1, FACTORY_DEF_ID, 0)

		assert.same({ true, true, false, true, false, true, false }, units[1])
	end)

	it("skips the units the engine never sets the flag for", function()
		units[1], units[2] = {}, {}

		gadget:UnitCreated(1, TANK_DEF_ID, 0)
		gadget:UnitCreated(2, UNLEVELLED_DEF_ID, 0)

		assert.equal(0, calls)
	end)
end)

local function loadGadget(initialState)
	local state = initialState or { units = {}, terrain = {}, defaultHeight = 10, frame = 0, writes = 0 }
	local environment = {
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
			RegisterExplosion = function(_, weaponDefID)
				state.watched = weaponDefID
			end,
			RemoveGadget = function()
				state.removed = true
			end,
		},
		Game = {
			footprintScale = 2,
			squareSize = 8,
			mapSizeX = 1024,
			mapSizeZ = 1024,
			mapDamage = state.mapDamage ~= false,
		},
		UnitDefs = {
			{ isBuilding = true, isImmobile = true, levelGround = true, xsize = 4, zsize = 12, customParams = {} },
			{ isImmobile = false, levelGround = false, xsize = 4, zsize = 4, customParams = {} },
			{
				isBuilding = true,
				isImmobile = true,
				levelGround = true,
				floatOnWater = true,
				xsize = 12,
				zsize = 12,
				customParams = {},
			},
			{ isBuilding = true, isImmobile = true, levelGround = true, xsize = 4, zsize = 4, customParams = {} },
			{ isBuilding = true, isImmobile = true, levelGround = true, xsize = 10, zsize = 10, customParams = {} },
			{ isBuilding = true, isImmobile = true, levelGround = true, xsize = 8, zsize = 8, customParams = {} },
		},
		WeaponDefs = {
			{ craterAreaOfEffect = 128, damageAreaOfEffect = 256, explosionSpeed = 4, damages = { craterMult = 1 } },
		},
		COB = { YARD_OPEN = 1 },
	}
	local function getGroundHeight(x, z)
		return state.terrain[x .. "," .. z] or state.defaultHeight
	end
	environment.Spring = {
		GetUnitIsDead = function(unitID)
			return not state.units[unitID] or state.units[unitID].dead
		end,
		GetUnitIsBeingBuilt = function(unitID)
			return state.units[unitID].progress < 1
		end,
		GetUnitPosition = function(unitID)
			local unit = state.units[unitID]
			return unit.x, unit.y, unit.z
		end,
		GetGroundHeight = getGroundHeight,
		GetUnitBuildFacing = function(unitID)
			return state.units[unitID].facing
		end,
		MoveCtrl = {
			IsEnabled = function(unitID)
				return state.units[unitID].controlled
			end,
			Enable = function(unitID)
				state.units[unitID].controlled = true
			end,
			Disable = function(unitID)
				local unit = state.units[unitID]
				unit.controlled, unit.tag, unit.blocking, unit.yard = false, nil, { false }, 0
			end,
			SetTag = function(unitID, tag)
				state.units[unitID].tag = tag
			end,
			GetTag = function(unitID)
				return state.units[unitID].tag
			end,
			SetPosition = function(unitID, x, y, z)
				local unit = state.units[unitID]
				unit.x, unit.y, unit.z = x, y, z
			end,
			SetExtrapolate = function(unitID, enabled)
				state.units[unitID].extrapolate = enabled
			end,
			SetTrackGround = function(unitID, enabled)
				state.units[unitID].trackGround = enabled
			end,
		},
		GetUnitCOBValue = function(unitID)
			return state.units[unitID].yard
		end,
		SetUnitCOBValue = function(unitID, _, value)
			state.units[unitID].yard = value
		end,
		GetUnitBlocking = function(unitID)
			return unpack(state.units[unitID].blocking)
		end,
		SetUnitBlocking = function(unitID, ...)
			for flag = 1, select("#", ...) do
				local value = select(flag, ...)
				if value ~= nil then
					state.units[unitID].blocking[flag] = value
				end
			end
		end,
		GetUnitDefID = function(unitID)
			return state.units[unitID].unitDefID
		end,
		GetGameFrame = function()
			return state.frame
		end,
		GetAllUnits = function()
			local unitIDs = {}
			for unitID in pairs(state.units) do
				unitIDs[#unitIDs + 1] = unitID
			end
			table.sort(unitIDs)
			return unitIDs
		end,
		GetUnitsInRectangle = function(minX, minZ, maxX, maxZ)
			state.rectangleQueries = (state.rectangleQueries or 0) + 1
			local unitIDs = {}
			for unitID, unit in pairs(state.units) do
				if unit.x >= minX and unit.x <= maxX and unit.z >= minZ and unit.z <= maxZ then
					unitIDs[#unitIDs + 1] = unitID
				end
			end
			table.sort(unitIDs)
			return unitIDs
		end,
		SetHeightMapFunc = function(applyHeightChanges, ...)
			applyHeightChanges(...)
		end,
		SetHeightMap = function(x, z, height)
			state.writes = state.writes + 1
			state.terrain[x .. "," .. z] = height
		end,
	}
	setmetatable(environment, { __index = _G })
	local chunk = assert(loadfile("luarules/gadgets/map_explosion_deformation_fix.lua"))
	setfenv(chunk, environment)
	chunk()
	environment.gadget:Initialize()
	return {
		state = state,
		hit = function(x)
			environment.gadget:Explosion(1, x or 128, 10, 128)
		end,
		getGroundHeight = getGroundHeight,
		gadget = environment.gadget,
		create = function(unitID, unitDefID, facing, progress)
			state.units[unitID] = {
				x = 128,
				y = 10,
				z = 128,
				controlled = false,
				yard = 1,
				blocking = { true, false, true, false, true, false, true },
				unitDefID = unitDefID or 1,
				facing = facing or 0,
				progress = progress or 1,
			}
			environment.gadget:UnitCreated(unitID, unitDefID or 1)
			return state.units[unitID]
		end,
		tick = function(frame)
			state.frame = frame
			environment.gadget:GameFrame(frame)
		end,
	}
end

describe("Explosion foundation settlement", function()
	it("holds a finished factory and releases its open yard on the mean footprint height", function()
		local scenario = loadGadget()
		local unit = scenario.create(1, 1, 1)
		assert.equal(1, scenario.state.watched)
		assert.same({ true, false, true, false, true, false, false }, unit.blocking)
		scenario.hit()
		assert.is_true(unit.controlled)
		assert.is_false(unit.extrapolate)
		assert.is_false(unit.trackGround)
		-- Rotated footprint has thirteen by five height samples. Change only an edge.
		scenario.state.terrain["176,144"] = -55
		scenario.tick(64)
		assert.equal(10, unit.y)
		assert.equal(0, scenario.state.writes)
		scenario.tick(65)
		assert.equal(9, unit.y)
		assert.equal(9, scenario.getGroundHeight(176, 144))
		assert.equal(9, scenario.getGroundHeight(80, 112))
		assert.near(9 + 1 / 3, scenario.getGroundHeight(184, 128), 0.00001)
		assert.near(9 + 2 / 3, scenario.getGroundHeight(192, 128), 0.00001)
		assert.equal(10, scenario.getGroundHeight(200, 128))
		assert.is_false(unit.controlled)
		assert.is_true(unit.blocking[1])
		assert.equal(1, unit.yard)
	end)

	it("waits for the last overlapping hit and protects a neighboring footprint", function()
		local scenario = loadGadget()
		local unit = scenario.create(1)
		local neighbor = scenario.create(2, 4)
		neighbor.x = 168 -- near edge is x=152, one height sample past the factory
		scenario.hit()
		scenario.state.terrain["128,128"] = 1
		scenario.tick(40)
		scenario.hit()
		scenario.tick(65)
		assert.is_true(unit.controlled)
		assert.equal(0, scenario.state.writes)
		scenario.tick(105)
		assert.is_false(unit.controlled)
		assert.equal(10, scenario.getGroundHeight(152, 128))
		assert.is_false(neighbor.controlled)
		assert.equal(10, neighbor.y)
	end)

	it("leaves the crater when delayed damage kills the building", function()
		local scenario = loadGadget()
		scenario.create(1)
		scenario.hit()
		scenario.state.terrain["128,128"] = -10
		scenario.gadget:UnitDestroyed(1)
		scenario.state.units[1] = nil
		local replacement = scenario.create(1)
		scenario.tick(100)
		assert.equal(0, scenario.state.writes)
		assert.is_false(replacement.controlled)
		assert.equal(-10, scenario.getGroundHeight(128, 128))
	end)

	it("releases an unchanged footprint and ignores out-of-range impacts", function()
		local scenario = loadGadget()
		local unit = scenario.create(1)
		scenario.hit(900)
		assert.is_false(unit.controlled)
		scenario.hit()
		scenario.tick(65)
		assert.is_false(unit.controlled)
		assert.equal(0, scenario.state.writes)
	end)

	it("skips unfinished units, mobiles, floating buildings over water and other MoveCtrl users", function()
		local scenario = loadGadget()
		scenario.state.defaultHeight = -10
		local unfinished = scenario.create(1, 1, 0, 0.5)
		local mobile = scenario.create(2, 2)
		local floating = scenario.create(3, 3)
		local scripted = scenario.create(4)
		scripted.controlled = true
		scripted.tag = 123
		scenario.hit()
		assert.is_false(unfinished.controlled)
		assert.is_false(mobile.controlled)
		assert.is_false(floating.controlled)
		scenario.tick(65)
		assert.equal(123, scripted.tag)
		assert.equal(0, scenario.state.writes)
	end)

	it("releases pending control on reverse build or shutdown", function()
		local scenario = loadGadget()
		local first = scenario.create(1)
		local second = scenario.create(2)
		scenario.hit()
		scenario.gadget:UnitReverseBuilt(1)
		assert.is_false(first.controlled)
		assert.is_true(second.controlled)
		scenario.gadget:Shutdown()
		assert.is_false(second.controlled)
	end)

	it("includes a 5x5 solar and skips a 4x4 extractor at the same impact", function()
		local scenario = loadGadget()
		local solar = scenario.create(1, 5)
		local extractor = scenario.create(2, 6)
		scenario.hit()
		assert.is_true(solar.controlled)
		assert.is_false(extractor.controlled)
	end)

	it("restores the candidate list on reload and follows relocated buildings", function()
		local scenario = loadGadget()
		local lab = scenario.create(1, 1, 0, 0.5)
		local small = scenario.create(2, 4)
		scenario = loadGadget(scenario.state)
		scenario.hit()
		assert.is_false(lab.controlled)
		lab.progress = 1
		lab.x = 800
		scenario.hit()
		assert.is_false(lab.controlled)
		assert.is_false(small.controlled)
		scenario.hit(800)
		assert.is_true(lab.controlled)
		assert.is_nil(scenario.state.rectangleQueries)
	end)

	it("removes a destroyed candidate before its ID is reused by a small building", function()
		local scenario = loadGadget()
		scenario.create(1)
		scenario.gadget:UnitDestroyed(1)
		local small = scenario.create(1, 4)
		scenario.hit()
		assert.is_false(small.controlled)
		assert.is_nil(scenario.state.rectangleQueries)
	end)

	it("disables itself on maps without deformation", function()
		local scenario = loadGadget({ mapDamage = false, units = {} })
		assert.is_true(scenario.state.removed)
	end)
end)
