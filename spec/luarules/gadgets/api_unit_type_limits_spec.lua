---@diagnostic disable: undefined-field

local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local GADGET_PATH = "luarules/gadgets/api_unit_type_limits.lua"
local TOWER, SOLAR, WALL = 50, 51, 52

-- A world of units { id = { team, def, building, dead, x, z, facing } } and the engine calls the gadget reads.
-- opts: frame at load, missionAPI, forcedTeam, maxThisUnit = { [def] = limit } from the unit definitions,
-- restrictions = { [def] = limit } from the start script, and published = { [team] = { [def] = reasons } }, the blocks
-- that build blocking published before a reload.
local function loadGadget(units, opts)
	opts = opts or {}
	local maxThisUnit, restrictions = opts.maxThisUnit or {}, opts.restrictions or {}
	local function unitDef(unitDefID, xsize, zsize)
		return {
			xsize = xsize,
			zsize = zsize,
			maxThisUnit = restrictions[unitDefID] or 32000,
			customParams = { maxthisunit = maxThisUnit[unitDefID] and tostring(maxThisUnit[unitDefID]) },
		}
	end
	local blocked, destroyed, lifted = {}, {}, {}
	local env = SpecEnv.new({
		includes = {
			["common/unitBlocking.lua"] = {
				getBlockedUnitDefs = function(teamID)
					return (opts.published or {})[teamID] or {}
				end,
			},
		},
		math = {
			diag = function(x, z)
				return math.sqrt(x * x + z * z)
			end,
		},
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
		},
		UnitDefs = {
			[TOWER] = unitDef(TOWER, 2, 2),
			[SOLAR] = unitDef(SOLAR, 4, 4),
			[WALL] = unitDef(WALL, 2, 6),
		},
		UnitDefNames = { armllt = { id = TOWER } },
		Game = { maxUnits = 32000 },
		Spring = {
			GetAllUnits = function()
				local ids = {}
				for id in pairs(units) do
					ids[#ids + 1] = id
				end
				return ids
			end,
			GetUnitIsDead = function(id)
				return units[id].dead == true
			end,
			GetGameFrame = function()
				return opts.frame or 0
			end,
			GetUnitsInCylinder = function(x, z, radius)
				local ids = {}
				for id, unit in pairs(units) do
					if ((unit.x or 0) - x) ^ 2 + ((unit.z or 0) - z) ^ 2 <= radius * radius then
						ids[#ids + 1] = id
					end
				end
				return ids
			end,
			GetUnitPosition = function(id)
				return units[id].x or 0, 0, units[id].z or 0
			end,
			GetUnitDefID = function(id)
				return units[id] and units[id].def
			end,
			GetUnitTeam = function(id)
				return units[id] and units[id].team
			end,
			-- Teams 0 and 1 are allies, 2 their enemy.
			AreTeamsAllied = function(a, b)
				return (a == 2) == (b == 2)
			end,
			GetUnitBuildFacing = function(id)
				return units[id].facing or 0
			end,
			GetUnitIsBeingBuilt = function(id)
				return units[id] ~= nil and units[id].building == true
			end,
			GetFeatureResurrect = function(featureID)
				return (featureID == 7 or featureID == 17) and "armllt" or ""
			end,
			GetTeamList = function()
				return { 0, 1 }
			end,
			DestroyUnit = function(id)
				destroyed[#destroyed + 1] = id
			end,
		},
	})
	env.GG.MissionAPI = opts.missionAPI
	env.GG.IsTransferForced = function(teamID)
		return teamID == opts.forcedTeam
	end
	env.GG.BuildBlocking = {
		AddBlockedUnit = function(unitDefID, teamID, reason)
			blocked[teamID .. ":" .. unitDefID .. ":" .. reason] = (
				blocked[teamID .. ":" .. unitDefID .. ":" .. reason] or 0
			) + 1
		end,
		RemoveBlockedUnit = function(unitDefID, teamID, reason)
			lifted[#lifted + 1] = teamID .. ":" .. unitDefID .. ":" .. reason
			blocked[teamID .. ":" .. unitDefID .. ":" .. reason] = nil
		end,
	}
	SpecEnv.include(env, GADGET_PATH)
	env.gadget:Initialize()
	return env.gadget, env.GG.UnitTypeLimits, blocked, destroyed, lifted
end

describe("api_unit_type_limits", function()
	local units ---@type table
	local gadget ---@type table
	local limits ---@type table
	local blocked ---@type table
	local destroyed ---@type table

	before_each(function()
		units = { [1] = { team = 1, def = TOWER } }
		gadget, limits, blocked, destroyed = loadGadget(units)
	end)

	it("starts every team at maxThisUnit, and a type without one unlimited", function()
		local limited, startLimits, startBlocked = loadGadget(units, { maxThisUnit = { [TOWER] = 1, [SOLAR] = 0 } })
		assert.are.same({ 1, 1 }, { startLimits.Get(1, TOWER) })
		assert.are.same({ 1, 0 }, { startLimits.Get(0, TOWER) })
		assert.is_nil(startLimits.Get(1, WALL))
		assert.are.same(
			{ ["1:50:max_this_unit"] = 1, ["0:51:max_this_unit"] = 1, ["1:51:max_this_unit"] = 1 },
			startBlocked
		)
		assert.is_false(limited:AllowUnitCreation(TOWER, 9, 1, 100, 0, 100))
	end)

	it("starts at a start script's restriction when that is lower", function()
		local _, startLimits = loadGadget(
			units,
			{ maxThisUnit = { [TOWER] = 5, [SOLAR] = 2 }, restrictions = { [TOWER] = 3, [SOLAR] = 4 } }
		)
		assert.are.equal(3, (startLimits.Get(1, TOWER)))
		assert.are.equal(2, (startLimits.Get(1, SOLAR)))
	end)

	it("reports no limit for one that the game's unit cap keeps out of reach", function()
		local _, startLimits = loadGadget(units, { maxThisUnit = { [TOWER] = 99999 } })
		assert.is_nil(startLimits.Get(1, TOWER))
		startLimits.Set(1, TOWER, 32000)
		assert.is_nil(startLimits.Get(1, TOWER))
	end)

	it("raises, lowers, and removes a limit that started at maxThisUnit", function()
		local _, startLimits, startBlocked = loadGadget(units, { maxThisUnit = { [TOWER] = 1 } })
		startLimits.Set(1, TOWER, 3)
		assert.is_nil(startBlocked["1:50:max_this_unit"])
		startLimits.Set(1, TOWER, 0)
		assert.are.equal(1, startBlocked["1:50:max_this_unit"])
		startLimits.Set(1, TOWER, nil)
		assert.is_nil(startBlocked["1:50:max_this_unit"])
	end)

	it("limits types counted together to the lowest limit among them", function()
		units[2] = { team = 1, def = SOLAR }
		local sharing, sharedLimits, sharedBlocked = loadGadget(units, { maxThisUnit = { [TOWER] = 5, [SOLAR] = 2 } })
		sharedLimits.CountTogether({ TOWER, SOLAR })
		assert.are.same({ 2, 2 }, { sharedLimits.Get(1, TOWER) })
		assert.are.same({ 2, 2 }, { sharedLimits.Get(1, SOLAR) })
		assert.are.same({ ["1:50:max_this_unit"] = 1, ["1:51:max_this_unit"] = 1 }, sharedBlocked)
		assert.is_false(sharing:AllowUnitCreation(TOWER, 9, 1, 100, 0, 100))
		sharing:UnitDestroyed(2, SOLAR, 1)
		assert.are.same({}, sharedBlocked)
	end)

	it("limits all types counted together when a mission limits one of them", function()
		limits.CountTogether({ TOWER, SOLAR })
		limits.Set(1, SOLAR, 1)
		assert.are.same({ 1, 1 }, { limits.Get(1, TOWER) })
		assert.is_false(gadget:AllowUnitCreation(TOWER, 9, 1, 100, 0, 100))
		assert.is_true(gadget:AllowUnitCreation(WALL, 9, 1, 100, 0, 100))
	end)

	it("keeps the count when a unit at the limit evolves into a type counted with it", function()
		limits.CountTogether({ TOWER, SOLAR })
		limits.Set(1, TOWER, 1)
		units[2] = { team = 1, def = SOLAR }
		gadget:UnitCreated(2, SOLAR, 1)
		gadget:UnitDestroyed(1, TOWER, 1)
		gadget:GameFrame()
		assert.are.same({ 1, 1 }, { limits.Get(1, SOLAR) })
		assert.are.same({}, destroyed)
	end)

	it("counts a unit once when a trigger limits its type while handling its creation", function()
		units[2] = { team = 1, def = SOLAR, building = true }
		limits.Set(1, SOLAR, 1)
		gadget:UnitCreated(2, SOLAR, 1, 9)
		assert.are.same({ 1, 1 }, { limits.Get(1, SOLAR) })
		gadget:GameFrame()
		assert.are.same({}, destroyed)
	end)

	it("doesn't count a unit whose death animation is playing at a reload", function()
		units[2] = { team = 1, def = TOWER, dead = true }
		local _, reloadedLimits = loadGadget(units, { frame = 300 })
		reloadedLimits.Set(1, TOWER, 2)
		assert.are.same({ 2, 1 }, { reloadedLimits.Get(1, TOWER) })
	end)

	it("counts the units there are when a limit is set, and notifies once while it keeps blocking", function()
		limits.Set(1, TOWER, 2)
		assert.is_nil(blocked["1:50:max_this_unit"])
		units[2] = { team = 1, def = TOWER }
		gadget:UnitCreated(2, TOWER, 1)
		assert.are.equal(1, blocked["1:50:max_this_unit"])
		gadget:UnitGiven(9, SOLAR, 1, 0)
		assert.are.equal(1, blocked["1:50:max_this_unit"], "notified once, not on every unit event")
		assert.is_false(gadget:AllowUnitCreation(TOWER, 9, 1, 100, 0, 100), "still blocked")
	end)

	it("refuses a new one at the limit and lets one through below it", function()
		limits.Set(1, TOWER, 1)
		assert.is_false(gadget:AllowUnitCreation(TOWER, 9, 1, 100, 0, 100))
		assert.is_true(gadget:AllowUnitCreation(SOLAR, 9, 1, 100, 0, 100))
		assert.is_true(gadget:AllowUnitCreation(TOWER, 9, 0, 100, 0, 100), "another team has no limit")
		gadget:UnitDestroyed(1, TOWER, 1)
		assert.is_nil(blocked["1:50:max_this_unit"])
		assert.is_true(gadget:AllowUnitCreation(TOWER, 9, 1, 100, 0, 100))
	end)

	it("lets a builder assist a frame already placed at the limit, only on its footprint", function()
		units[1].building, units[1].x, units[1].z = true, 100, 100
		limits.Set(1, TOWER, 1)
		assert.is_true(gadget:AllowUnitCreation(TOWER, 9, 1, 100, 0, 100), "the frame's own spot")
		assert.is_true(gadget:AllowUnitCreation(TOWER, 9, 1, 110, 0, 95), "on its footprint")
		assert.is_false(gadget:AllowUnitCreation(TOWER, 9, 1, 120, 0, 100), "next to it, a new unit")
		assert.is_false(gadget:AllowUnitCreation(TOWER, 9, 1, nil, nil, nil), "a factory has no frame to assist")
		units[1].building = false
		assert.is_false(gadget:AllowUnitCreation(TOWER, 9, 1, 100, 0, 100), "a finished unit is no frame")
	end)

	it("finds a frame overlapping at the corner, past the larger side but inside the diagonal", function()
		units[1].building, units[1].x, units[1].z = true, 100, 100
		limits.Set(1, TOWER, 1)
		assert.is_true(gadget:AllowUnitCreation(TOWER, 9, 1, 114, 0, 114))
	end)

	it("sizes the overlap from the blueprint's facing and the frame's own", function()
		units[2] = { team = 1, def = WALL, building = true, x = 300, z = 300, facing = 1 }
		gadget:UnitCreated(2, WALL, 1, 9)
		limits.Set(1, WALL, 1)
		assert.is_true(gadget:AllowUnitCreation(WALL, 9, 1, 330, 0, 300, 0), "32 wide along x between them")
		assert.is_false(gadget:AllowUnitCreation(WALL, 9, 1, 334, 0, 300, 0))
		assert.is_true(gadget:AllowUnitCreation(WALL, 9, 1, 300, 0, 330, 0), "32 deep along z between them")
		assert.is_true(gadget:AllowUnitCreation(WALL, 9, 1, 340, 0, 300, 1), "48 wide when both face east")
	end)

	it("lets a builder assist an ally's frame at the limit, not an enemy's", function()
		limits.Set(1, TOWER, 1)
		units[2] = { team = 0, def = TOWER, building = true, x = 300, z = 300 }
		units[3] = { team = 2, def = TOWER, building = true, x = 500, z = 500 }
		assert.is_true(gadget:AllowUnitCreation(TOWER, 9, 1, 300, 0, 300), "the ally's frame")
		assert.is_false(gadget:AllowUnitCreation(TOWER, 9, 1, 500, 0, 500), "the enemy's frame")
	end)

	it("removes a frame started past the limit on the next frame", function()
		limits.Set(1, TOWER, 1)
		units[2] = { team = 1, def = TOWER, building = true }
		gadget:UnitCreated(2, TOWER, 1, 9)
		gadget:GameFrame()
		assert.are.same({ 2 }, destroyed)
	end)

	it("lifts nothing at a fresh start", function()
		local published = { [1] = { [TOWER] = { max_this_unit = true } } }
		local fresh, _, _, _, lifted = loadGadget(units, { published = published })
		fresh:GameFrame()
		assert.are.same({}, lifted)
	end)

	it("lifts only the max_this_unit blocks a reload left without a limit", function()
		local published = {
			[0] = { [SOLAR] = { terrain_water = true } },
			[1] = { [TOWER] = { max_this_unit = true }, [SOLAR] = { max_this_unit = true } },
		}
		local reloaded, reloadedLimits, _, _, lifted = loadGadget(units, { frame = 300, published = published })
		reloadedLimits.Set(1, TOWER, 1)
		reloaded:GameFrame()
		assert.are.same({ "1:51:max_this_unit" }, lifted)
		reloaded:GameFrame()
		assert.are.same({ "1:51:max_this_unit" }, lifted, "once")
	end)

	it("follows a unit given to another team", function()
		limits.Set(0, TOWER, 1)
		limits.Set(1, TOWER, 5)
		assert.is_nil(blocked["0:50:max_this_unit"])
		gadget:UnitGiven(1, TOWER, 0, 1)
		assert.are.equal(1, blocked["0:50:max_this_unit"])
	end)

	it("refuses a unit shared to a team at its limit and lets a captured one through", function()
		limits.Set(1, TOWER, 1)
		assert.is_false(gadget:AllowUnitTransfer(5, TOWER, 0, 1, false))
		assert.is_true(gadget:AllowUnitTransfer(5, TOWER, 0, 1, true))
		assert.is_true(gadget:AllowUnitTransfer(5, SOLAR, 0, 1, false), "a type without a limit")
		limits.Set(1, TOWER, 2)
		assert.is_true(gadget:AllowUnitTransfer(5, TOWER, 0, 1, false), "below the limit")
	end)

	it("lets a forced transfer through at the limit", function()
		local forced, forcedLimits = loadGadget(units, { forcedTeam = 1 })
		forcedLimits.Set(0, TOWER, 0)
		forcedLimits.Set(1, TOWER, 1)
		assert.is_true(forced:AllowUnitTransfer(5, TOWER, 0, 1, false))
		assert.is_false(forced:AllowUnitTransfer(1, TOWER, 1, 0, false), "to another team")
	end)

	it("lets the mission's own TransferUnits through at the limit", function()
		local missionAPI = { transferringUnits = true }
		local inMission, missionLimits = loadGadget(units, { missionAPI = missionAPI })
		missionLimits.Set(1, TOWER, 1)
		assert.is_true(inMission:AllowUnitTransfer(5, TOWER, 0, 1, false))
		missionAPI.transferringUnits = nil
		assert.is_false(inMission:AllowUnitTransfer(5, TOWER, 0, 1, false))
	end)

	-- The engine runs builders one after another: the first one's unit exists before the second is asked.
	it("stops the second of two resurrections finishing on the same frame", function()
		limits.Set(1, TOWER, 2)
		assert.is_true(gadget:AllowFeatureBuildStep(9, 1, 7, 3, 0.1))
		units[2] = { team = 1, def = TOWER }
		gadget:UnitCreated(2, TOWER, 1, 9)
		assert.is_false(gadget:AllowFeatureBuildStep(10, 1, 17, 3, 0.1))
	end)

	it("stops a resurrection of a limited type at the limit", function()
		limits.Set(1, TOWER, 1)
		assert.is_false(gadget:AllowFeatureBuildStep(9, 1, 7, 3, 0.1))
		assert.is_true(gadget:AllowFeatureBuildStep(9, 1, 7, 3, -0.1), "reclaim goes on")
		assert.is_true(gadget:AllowFeatureBuildStep(9, 1, 8, 3, 0.1), "another wreck")
	end)

	it("reads the limit and the count back", function()
		limits.Set(1, TOWER, 2)
		assert.are.same({ 2, 1 }, { limits.Get(1, TOWER) })
		assert.is_nil(limits.Get(1, SOLAR))
	end)

	it("takes the limit away with nil", function()
		limits.Set(1, TOWER, 1)
		assert.are.equal(1, blocked["1:50:max_this_unit"])
		limits.Set(1, TOWER, nil)
		assert.is_nil(blocked["1:50:max_this_unit"])
		assert.is_true(gadget:AllowUnitCreation(TOWER, 9, 1, 100, 0, 100))
	end)
end)
