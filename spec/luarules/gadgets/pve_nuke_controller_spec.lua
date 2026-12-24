local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local GADGET_PATH = "luarules/gadgets/pve_nuke_controller.lua"

local PLAYER_TEAM, ENEMY_PLAYER_TEAM, PVE_TEAM, GAIA_TEAM = 0, 1, 2, 3
local SILO_DEF_ID, TURRET_DEF_ID, TANK_DEF_ID = 1, 2, 3
local ATTACK = 20

local SILO = 100
local RELOAD = 400
local FIRST_COOLDOWN = 5
local CELL_LOCK = 180

describe("pve_nuke_controller", function()
	local units ---@type table<integer, table>
	local orders ---@type table[]
	local seconds, picks ---@type integer, integer
	local gadget ---@type table

	local function addUnit(unitID, defID, team, x)
		units[unitID] = { defID = defID, team = team, x = x }
	end

	local function load(mode)
		orders, seconds, picks = {}, 0, 0
		local env = SpecEnv.new({
			gadget = {},
			gadgetHandler = {
				IsSyncedCode = function()
					return true
				end,
			},
			BAR = {
				Utilities = {
					Gametype = {
						IsRaptors = function()
							return mode == "raptors"
						end,
						IsScavengers = function()
							return mode == "scavengers"
						end,
					},
					GetScavTeamID = function()
						return mode == "scavengers" and PVE_TEAM or nil
					end,
					GetRaptorTeamID = function()
						return mode == "raptors" and PVE_TEAM or nil
					end,
				},
			},
			CMD = { ATTACK = ATTACK },
			Game = { mapSizeX = 16000, mapSizeZ = 16000 },
			WeaponDefs = {
				[1] = { targetable = 1, reload = RELOAD, customParams = {} },
				[2] = { targetable = 0, reload = RELOAD, customParams = { pvenukecontroller = "1" } },
				[3] = { targetable = 0, reload = 1, customParams = {} },
			},
			UnitDefs = {
				[SILO_DEF_ID] = { weapons = { { weaponDef = 3 }, { weaponDef = 1 } } },
				[TURRET_DEF_ID] = { weapons = { { weaponDef = 2 } } },
				[TANK_DEF_ID] = { weapons = { { weaponDef = 3 } } },
			},
			math = {
				-- Target rolls walk through the whole list; the shot lands on the target itself.
				random = function(low, high)
					if low == 1 then
						picks = picks + 1
						return (picks - 1) % high + 1
					end
					return low == -1024 and 0 or low
				end,
			},
			Spring = {
				Log = function() end,
				GetModOptions = function()
					return { raptor_difficulty = "normal", scav_difficulty = "normal" }
				end,
				GetGaiaTeamID = function()
					return GAIA_TEAM
				end,
				GetGameSeconds = function()
					return seconds
				end,
				GetAllUnits = function()
					local unitIDs = {}
					for unitID in pairs(units) do
						unitIDs[#unitIDs + 1] = unitID
					end
					table.sort(unitIDs)
					return unitIDs
				end,
				GetUnitDefID = function(unitID)
					return units[unitID].defID
				end,
				GetUnitTeam = function(unitID)
					return units[unitID].team
				end,
				GetUnitPosition = function(unitID)
					return units[unitID].x, 50, 8000
				end,
				GetGroundHeight = function()
					return -30
				end,
				GiveOrderToUnit = function(unitID, cmdID, params, options)
					assert.equal(ATTACK, cmdID)
					assert.equal(0, options)
					assert.same({ params[1], 0, 8000 }, params)
					orders[#orders + 1] = { unitID = unitID, x = params[1], time = seconds }
				end,
			},
		})
		SpecEnv.include(env, GADGET_PATH)
		gadget = env.gadget
		gadget:Initialize()
	end

	local function run(untilSecond)
		while seconds < untilSecond do
			seconds = seconds + 1
			for frame = seconds * 30, seconds * 30 + 29 do
				gadget:GameFrame(frame)
			end
		end
	end

	local function transfer(unitID, newTeam)
		local unit = units[unitID]
		local oldTeam = unit.team
		if gadget.UnitTaken then
			gadget:UnitTaken(unitID, unit.defID, oldTeam, newTeam)
		end
		unit.team = newTeam
		gadget:UnitGiven(unitID, unit.defID, newTeam, oldTeam)
	end

	local function targetedPositions()
		local positions = {}
		for _, order in ipairs(orders) do
			positions[order.x] = true
		end
		return positions
	end

	local function launchTimes(unitID)
		local times = {}
		for _, order in ipairs(orders) do
			if order.unitID == unitID then
				times[#times + 1] = order.time
			end
		end
		return times
	end

	before_each(function()
		units = {}
		addUnit(SILO, SILO_DEF_ID, PVE_TEAM, 400)
	end)

	for _, mode in ipairs({ "raptors", "scavengers" }) do
		it("targets the units of every player team, never Gaia or its own team, with " .. mode, function()
			addUnit(1, TANK_DEF_ID, GAIA_TEAM, 1200)
			addUnit(2, TANK_DEF_ID, PLAYER_TEAM, 3000)
			addUnit(3, TANK_DEF_ID, PVE_TEAM, 5000)
			load(mode)
			addUnit(4, TANK_DEF_ID, ENEMY_PLAYER_TEAM, 7000)
			addUnit(5, TANK_DEF_ID, GAIA_TEAM, 9000)
			addUnit(6, SILO_DEF_ID, GAIA_TEAM, 11000)
			addUnit(7, SILO_DEF_ID, PLAYER_TEAM, 13000)
			for unitID = 4, 7 do
				gadget:UnitCreated(unitID, units[unitID].defID, units[unitID].team)
			end
			run(3000)

			assert.same({ [3000] = true, [7000] = true, [13000] = true }, targetedPositions())
			assert.equal(#orders, #launchTimes(SILO))
		end)
	end

	it("launches nothing while only Gaia has units", function()
		addUnit(1, TANK_DEF_ID, GAIA_TEAM, 1200)
		addUnit(2, TURRET_DEF_ID, GAIA_TEAM, 3000)
		load("raptors")
		run(1000)
		assert.same({}, orders)

		addUnit(3, TANK_DEF_ID, PLAYER_TEAM, 5000)
		gadget:UnitCreated(3, TANK_DEF_ID, PLAYER_TEAM)
		run(1001)
		assert.same({ { unitID = SILO, x = 5000, time = 1001 } }, orders)
	end)

	it("follows units that change hands with Gaia", function()
		addUnit(1, TANK_DEF_ID, GAIA_TEAM, 3000)
		addUnit(2, TANK_DEF_ID, PLAYER_TEAM, 7000)
		load("scavengers")
		transfer(1, PLAYER_TEAM)
		transfer(2, GAIA_TEAM)
		run(2000)

		assert.same({ [3000] = true }, targetedPositions())
	end)

	it("keeps launching after a reload and stops when the launcher is captured or dies", function()
		addUnit(1, TANK_DEF_ID, PLAYER_TEAM, 3000)
		addUnit(2, TANK_DEF_ID, ENEMY_PLAYER_TEAM, 7000)
		addUnit(101, TURRET_DEF_ID, PVE_TEAM, 800)
		load("raptors")
		run(FIRST_COOLDOWN + CELL_LOCK + 1)
		assert.equal(1, #launchTimes(SILO))
		assert.equal(1, #launchTimes(101))

		transfer(SILO, PLAYER_TEAM)
		gadget:UnitDestroyed(101, TURRET_DEF_ID, PVE_TEAM)
		orders = {}
		run(3000)
		assert.same({}, orders)
	end)

	it("never targets a unit that died, wherever it was in the list", function()
		for unitID = 1, 4 do
			addUnit(unitID, TANK_DEF_ID, PLAYER_TEAM, unitID * 2000)
		end
		load("raptors")
		gadget:UnitDestroyed(2, TANK_DEF_ID, PLAYER_TEAM)
		run(3000)
		assert.same({ [2000] = true, [6000] = true, [8000] = true }, targetedPositions())

		-- the last unit of the list took the place of the first dead one
		gadget:UnitDestroyed(4, TANK_DEF_ID, PLAYER_TEAM)
		orders = {}
		run(6000)
		assert.same({ [2000] = true, [6000] = true }, targetedPositions())
	end)

	it("launches again after three quarters of the reload time, with or without Gaia units around", function()
		addUnit(1, TANK_DEF_ID, PLAYER_TEAM, 3000)
		load("raptors")
		run(1000)
		local alone = launchTimes(SILO)

		for unitID = 2, 30 do
			addUnit(unitID, TANK_DEF_ID, GAIA_TEAM, 3000)
		end
		load("raptors")
		run(1000)

		assert.same({ FIRST_COOLDOWN, FIRST_COOLDOWN + 300, FIRST_COOLDOWN + 600, FIRST_COOLDOWN + 900 }, alone)
		assert.same(alone, launchTimes(SILO))
	end)

	it("orders one launch per map cell until the cell is free again", function()
		addUnit(1, TANK_DEF_ID, PLAYER_TEAM, 3000)
		addUnit(101, SILO_DEF_ID, PVE_TEAM, 800)
		load("raptors")
		run(FIRST_COOLDOWN + CELL_LOCK)
		assert.equal(1, #orders)

		run(FIRST_COOLDOWN + CELL_LOCK + 1)
		assert.equal(2, #orders)
		assert.is_not.equal(orders[1].unitID, orders[2].unitID)
	end)
end)
