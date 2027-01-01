local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local GADGET_PATH = "luarules/gadgets/scav_lootbox_collector.lua"

local SCAV_TEAM = 3
local MAP_SIZE = 8192
local LOOTBOX = 1
local BEACON = 2
local SEND_FRAME = 18012 -- the first frame of the trip check after the 10 minutes for one lootbox

local LOAD_UNITS = 75
local UNLOAD_UNITS = 80
local MOVE = 10

local defIDs = {
	armatlas_scav = 1,
	lootboxbronze_scav = 2,
	scavbeacon_t1_scav = 3,
	scavbeacon_t2_scav = 4,
	scavbeacon_t3_scav = 5,
	scavbeacon_t4_scav = 6,
}

describe("scav_lootbox_collector", function()
	local gadget, transports, orders, scumWidth, scumChecks

	-- The scum covers the map's left part up to scumWidth.
	local function isInScum(x)
		return x < scumWidth
	end

	before_each(function()
		math.randomseed(1)
		transports, orders, scumWidth, scumChecks = {}, {}, MAP_SIZE / 4, {}
		local unitDefNames = {}
		for name, unitDefID in pairs(defIDs) do
			unitDefNames[name] = { id = unitDefID }
		end
		local env = SpecEnv.new({
			gadget = {},
			gadgetHandler = {
				IsSyncedCode = function()
					return true
				end,
			},
			GG = {
				IsPosInRaptorScum = function(x, y, z)
					if #transports > 0 then
						scumChecks[#scumChecks + 1] = { x, y, z, 1024 }
					end
					return isInScum(x)
				end,
			},
			BAR = {
				Utilities = {
					Gametype = {
						IsScavengers = function()
							return true
						end,
						IsRaptors = function()
							return false
						end,
					},
					GetScavTeamID = function()
						return SCAV_TEAM
					end,
					GetScavAllyTeamID = function()
						return 1
					end,
				},
			},
			CMD = { LOAD_UNITS = LOAD_UNITS, UNLOAD_UNITS = UNLOAD_UNITS, MOVE = MOVE },
			Game = { mapSizeX = MAP_SIZE, mapSizeZ = MAP_SIZE },
			UnitDefNames = unitDefNames,
			includes = {
				["luarules/configs/scav_spawn_defs.lua"] = { airStartAnger = 10, spawnChance = 1 },
			},
			Spring = {
				GetModOptions = function()
					return {}
				end,
				GetGameRulesParam = function()
					return 50
				end,
				GetGroundHeight = function(x)
					return x - 1000 -- under water at the left edge
				end,
				GetUnitPosition = function(unitID)
					if unitID == LOOTBOX then
						return MAP_SIZE - 100, 100, 100
					end
					return 500, 100, 4000
				end,
				CreateUnit = function()
					local unitID = 100 + #transports
					transports[#transports + 1] = unitID
					orders[unitID] = {}
					return unitID
				end,
				GiveOrderToUnit = function(unitID, cmdID, params, options)
					local list = orders[unitID]
					list[#list + 1] = { cmdID = cmdID, params = params, options = options }
					return true
				end,
			},
		})
		SpecEnv.include(env, GADGET_PATH)
		gadget = env.gadget
		gadget:UnitCreated(LOOTBOX, defIDs.lootboxbronze_scav, SCAV_TEAM)
		gadget:UnitCreated(BEACON, defIDs.scavbeacon_t1_scav, SCAV_TEAM)
	end)

	-- The trip starts on a few dice rolls, once per second.
	local function sendTransports()
		local frame = SEND_FRAME
		while #transports == 0 and frame < SEND_FRAME + 3000 do
			gadget:GameFrame(frame)
			frame = frame + 30
		end
		assert.is_true(#transports > 0)
	end

	it("loads the box, unloads in scum and flies off, with a few orders", function()
		sendTransports()

		assert.equal(5, #transports)
		for _, unitID in ipairs(transports) do
			local list = orders[unitID]
			assert.equal(6, #list) -- load, 4 unloads and the move
			assert.same({ cmdID = LOAD_UNITS, params = { LOOTBOX }, options = { "shift" } }, list[1])
			assert.equal(MOVE, list[#list].cmdID)
			assert.same({ "shift" }, list[#list].options)
			for i = 2, #list - 1 do
				assert.equal(UNLOAD_UNITS, list[i].cmdID)
				assert.same({ "shift" }, list[i].options)
				assert.is_true(isInScum(list[i].params[1]))
				assert.is_true(list[i].params[2] >= 0)
				assert.equal(1024, list[i].params[4])
			end
		end
	end)

	it("unloads first at the first scum position it finds", function()
		sendTransports()

		local first
		for _, position in ipairs(scumChecks) do
			if isInScum(position[1]) then
				first = position
				break
			end
		end
		assert.same(first, orders[transports[1]][2].params)
	end)

	it("only flies off when there is no scum", function()
		scumWidth = -1
		sendTransports()

		for _, unitID in ipairs(transports) do
			assert.equal(2, #orders[unitID])
			assert.equal(LOAD_UNITS, orders[unitID][1].cmdID)
			assert.equal(MOVE, orders[unitID][2].cmdID)
		end
		assert.equal(5 * 100, #scumChecks) -- as many tries as before
	end)

	it("sends the next transports only after the wait", function()
		sendTransports()
		for frame = SEND_FRAME + 30, SEND_FRAME + 17000, 30 do
			gadget:GameFrame(frame)
		end

		assert.equal(5, #transports)
	end)
end)
