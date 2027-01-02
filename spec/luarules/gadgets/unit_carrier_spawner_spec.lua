local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local CARRIER, DRONE, OTHER = 100, 101, 102
local OWNER, SCOUT, ENEMY = 0, 1, 2
local HIDDEN, RADAR, TYPED_RADAR, VISIBLE = 0, 2, 14, 15

describe("Docked drone LOS", function()
	local gadget ---@type table
	local sight, masks, states, airLOS = {}, {}, {}, {}
	local stockpile = 0

	local function spawnDrone()
		stockpile = stockpile + 1
		gadget:StockpileChanged(CARRIER, 1, OWNER, 1, stockpile - 1, stockpile)
	end

	local function noop() end
	local function position()
		return 100, 10, 100
	end

	before_each(function()
		sight = { [SCOUT] = HIDDEN, [ENEMY] = VISIBLE }
		masks = { [DRONE] = { [OWNER] = 255 }, [OTHER] = { [OWNER] = 255 } }
		states = { [DRONE] = {}, [OTHER] = {} }
		stockpile, airLOS = 0, {}
		local drone = { isAirUnit = true, weapons = {} }
		local env = SpecEnv.new({
			Game = { gameSpeed = 30, Commands = {} },
			CMDTYPE = { ICON_MODE = 5 },
			COB = { ACTIVATION = 1 },
			UnitDefs = { { weapons = { { weaponDef = 0 } } }, drone },
			UnitDefNames = { drone = drone },
			WeaponDefs = {
				[0] = {
					customParams = {
						carried_unit = "drone",
						controlradius = "900",
						spawnrate = "10",
						maxunits = "2",
						dronesusestockpile = "1",
						enabledocking = "1",
						carrierdeaththroe = "release",
						droneairtime = "60",
						dockingpieces = "1 2",
						metalcost = "15",
						energycost = "500",
						stockpilemetal = "15",
						stockpileenergy = "500",
					},
				},
			},
			SendToUnsynced = noop,
			gadget = {},
			gadgetHandler = {
				IsSyncedCode = function()
					return true
				end,
			},
			Spring = {
				GetAllyTeamList = function()
					return { OWNER, SCOUT, ENEMY }
				end,
				MoveCtrl = { Enable = noop, Disable = noop, SetPosition = noop },
				GetUnitPosition = position,
				GetUnitPiecePosition = position,
				GetUnitStates = noop,
				GetGameFrame = function()
					return 0
				end,
				GetUnitStockpile = function()
					return stockpile
				end,
				SetUnitStockpile = noop,
				CreateUnit = function()
					return CARRIER + stockpile
				end,
				GetUnitDefID = function()
					return 2
				end,
				GetUnitHealth = function()
					return 100, 100
				end,
				SetUnitRulesParam = noop,
				GetUnitRulesParam = noop,
				GiveOrderToUnit = noop,
				SetUnitVelocity = noop,
				SetUnitNoSelect = noop,
				CallCOBScript = noop,
				SetUnitCOBValue = noop,
				UnitAttach = function(carrier, id)
					gadget:UnitLoaded(id, 2, OWNER, carrier)
				end,
				SetUnitUseAirLos = function(id, value)
					airLOS[id] = value
				end,
				GetUnitLosState = function(id, ally, raw)
					assert.is_true(raw)
					if id == CARRIER then
						return sight[ally]
					end
					return masks[id][ally] or 0
				end,
				SetUnitLosMask = function(id, ally, mask)
					masks[id][ally] = mask
				end,
				SetUnitLosState = function(id, ally, flags)
					local state = states[id][ally] or {}
					for key, value in pairs(flags) do
						state[key] = value
					end
					states[id][ally] = state
				end,
			},
		})
		SpecEnv.include(env, "luarules/gadgets/unit_carrier_spawner.lua")
		gadget = env.gadget
		gadget:UnitCreated(CARRIER, 1, OWNER)
	end)

	it("uses the carrier's LOS for each ally team even if the drone is in a different cell or in air LOS", function()
		spawnDrone()
		assert.is_false(states[DRONE][SCOUT].los)
		assert.is_false(states[DRONE][SCOUT].radar)
		assert.is_true(states[DRONE][ENEMY].los)
		assert.is_true(masks[DRONE][SCOUT].los)
		assert.is_true(masks[DRONE][SCOUT].radar)
		assert.equal(255, masks[DRONE][OWNER])
		assert.is_nil(states[DRONE][OWNER])
	end)

	it("updates every docked drone and leaves launched drones under engine control", function()
		spawnDrone()
		spawnDrone()
		sight[SCOUT] = VISIBLE
		gadget:UnitEnteredLos(CARRIER, OWNER, SCOUT)
		assert.is_true(states[DRONE][SCOUT].los)
		assert.is_true(states[OTHER][SCOUT].los)
		gadget:UnitUnloaded(DRONE, 2, OWNER, CARRIER)
		assert.equal(0, masks[DRONE][SCOUT])
		assert.is_true(airLOS[DRONE])
		states[DRONE][SCOUT] = nil
		sight[SCOUT] = HIDDEN
		gadget:UnitLeftLos(CARRIER, OWNER, SCOUT)
		assert.is_false(states[OTHER][SCOUT].los)
		assert.is_nil(states[DRONE][SCOUT])
		gadget:UnitLoaded(DRONE, 2, OWNER, CARRIER)
		assert.is_false(states[DRONE][SCOUT].los)
	end)

	it("keeps contact history specific to each drone while the carrier is on radar", function()
		sight[SCOUT] = TYPED_RADAR
		spawnDrone()
		assert.is_nil(states[DRONE][SCOUT].prevLos)
		assert.is_true(states[DRONE][SCOUT].radar)
		sight[SCOUT] = VISIBLE
		gadget:UnitEnteredLos(CARRIER, OWNER, SCOUT)
		sight[SCOUT] = TYPED_RADAR
		gadget:UnitLeftLos(CARRIER, OWNER, SCOUT)
		assert.is_true(states[DRONE][SCOUT].contRadar)
		sight[SCOUT] = HIDDEN
		gadget:UnitLeftRadar(CARRIER, OWNER, SCOUT)
		assert.is_false(states[DRONE][SCOUT].contRadar)
		assert.is_true(states[DRONE][SCOUT].prevLos)
		sight[SCOUT] = RADAR
		gadget:UnitEnteredRadar(CARRIER, OWNER, SCOUT)
		assert.is_true(states[DRONE][SCOUT].radar)
		assert.is_false(states[DRONE][SCOUT].contRadar)
	end)

	it("ignores unrelated transports and preserves pre-existing visibility masks", function()
		gadget:UnitLoaded(DRONE, 1, OWNER, OTHER)
		assert.is_nil(masks[DRONE][SCOUT])
		masks[DRONE][SCOUT] = 32
		spawnDrone()
		gadget:UnitEnteredLos(CARRIER, OWNER, SCOUT)
		gadget:UnitUnloaded(DRONE, 2, OWNER, CARRIER)
		assert.equal(32, masks[DRONE][SCOUT])
		assert.is_nil(states[DRONE][SCOUT])
	end)

	it("reapplies masks after a share and releases them on unload", function()
		spawnDrone()
		masks[DRONE] = { [OWNER] = 255 }
		gadget:UnitGiven(DRONE)
		assert.is_true(masks[DRONE][SCOUT].los)
		gadget:UnitUnloaded(DRONE, 2, OWNER, CARRIER)
		assert.equal(0, masks[DRONE][SCOUT])
		assert.equal(255, masks[DRONE][OWNER])
	end)

	it("forgets destroyed drones before their IDs can be reused", function()
		spawnDrone()
		gadget:UnitDestroyed(DRONE)
		states[DRONE] = {}
		gadget:UnitEnteredLos(CARRIER, OWNER, SCOUT)
		assert.is_nil(states[DRONE][SCOUT])
	end)

	it("restores independent sight when the carrier dies without an unload event", function()
		spawnDrone()
		gadget:UnitDestroyed(CARRIER)
		assert.equal(0, masks[DRONE][SCOUT])
		assert.equal(0, masks[DRONE][ENEMY])
		assert.is_true(airLOS[DRONE])
	end)
end)
