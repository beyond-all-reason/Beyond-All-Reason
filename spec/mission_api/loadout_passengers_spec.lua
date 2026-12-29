local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local MissionSpecEnv = require("mission_api.spec_helper")

local LINK_SCRIPT_PIECE = 4
local LINK_MODEL_PIECE = 7
local PASSENGER_HEIGHT = 30
local COB_UNITS = 65536

describe("mission_api.loadout passengers", function()
	local loadout ---@type table
	local env ---@type table
	local created ---@type table[] each created unit, by unit ID
	local carriedBy ---@type table<integer, integer>
	local scriptCalls ---@type table[]
	local attached ---@type table[]
	local mayLand ---@type table<integer, boolean>
	local gone ---@type table<integer, true>
	local logged ---@type string[]
	local transportY ---@type number

	local function transport(fields)
		local unit = { unitDefName = "armatlas", position = { x = 100, z = 200 }, teamName = 3 }
		for key, value in pairs(fields) do
			unit[key] = value
		end
		return unit
	end

	before_each(function()
		created, carriedBy, scriptCalls, attached, mayLand, gone, logged = {}, {}, {}, {}, {}, {}, {}
		transportY = 80
		env = MissionSpecEnv.new({
			Game = { squareSize = 8, footprintScale = 2 },
			COBSCALE = COB_UNITS,
			UnitDefNames = {
				armatlas = { id = 1, xsize = 6, zsize = 6 },
				armpw = { id = 2, xsize = 4, zsize = 4 },
			},
			Spring = {
				GetGroundHeight = function()
					return 0
				end,
				GetHeadingFromFacing = function()
					return 0
				end,
				CreateUnit = function(unitDefName, x, y, z, _, teamID)
					created[#created + 1] = { unitDefName, x, y, z, teamID }
					return #created
				end,
				GetUnitPosition = function(unitID)
					return created[unitID][2], transportY, created[unitID][4]
				end,
				GetUnitHeight = function()
					return PASSENGER_HEIGHT
				end,
				ValidUnitID = function(unitID)
					return created[unitID] ~= nil and not gone[unitID]
				end,
				GetUnitIsDead = function()
					return false
				end,
				GetUnitTransporter = function(unitID)
					return carriedBy[unitID]
				end,
				GetCOBScriptID = function(_, name)
					return name == "QueryTransport" or name == "BeginTransport"
				end,
				CallCOBScript = function(unitID, name, _, ...)
					scriptCalls[#scriptCalls + 1] = { unitID, name, ... }
					return 1, LINK_SCRIPT_PIECE
				end,
				GetUnitScriptPiece = function(_, scriptPiece)
					return scriptPiece == LINK_SCRIPT_PIECE and LINK_MODEL_PIECE or nil
				end,
				UnitAttach = function(transportID, passengerID, piece, force)
					attached[#attached + 1] = { transportID, passengerID, piece, force }
					carriedBy[passengerID] = transportID
				end,
				MoveCtrl = {
					SetGunshipMoveTypeData = function(unitID, key, value)
						assert.are.equal("dontLand", key)
						mayLand[unitID] = not value
					end,
				},
				UnitScript = {
					GetScriptEnv = function() end,
				},
				Log = function(_, _, message)
					logged[#logged + 1] = message
				end,
			},
		})
		env.BAR = { Utilities = MissionSpecEnv.include(env, "common/springUtilities/facingFunctions.lua") }
		MissionApiBuilder.new():Install(env)
		loadout = MissionSpecEnv.include(env, "luarules/mission_api/loadout.lua")
	end)

	it("creates the passenger where the transport is, on its team, and attaches it to the script's link", function()
		loadout.SpawnUnitLoadout({ transport({ passengers = { { unitDefName = "armpw" } } }) })

		assert.are.same({ "armpw", 100, 80, 200, 3 }, created[2])
		assert.are.same({ { 1, 2, LINK_MODEL_PIECE, true } }, attached)
	end)

	it("creates the passenger of a transport on the seabed at the surface", function()
		transportY = -75
		loadout.SpawnUnitLoadout({ transport({ passengers = { { unitDefName = "armpw" } } }) })

		assert.are.equal(0, created[2][3])
	end)

	it("lowers the link by the passenger's height before it attaches", function()
		loadout.SpawnUnitLoadout({ transport({ passengers = { { unitDefName = "armpw" } } }) })

		assert.are.same({ 1, "BeginTransport", PASSENGER_HEIGHT * COB_UNITS }, scriptCalls[1])
		assert.are.same({ 1, "QueryTransport", 0, PASSENGER_HEIGHT * COB_UNITS }, scriptCalls[2])
	end)

	it("keeps a loaded transport from landing on its passenger", function()
		loadout.SpawnUnitLoadout({ transport({ passengers = { { unitDefName = "armpw" } } }), transport({}) })

		assert.are.same({ [1] = false }, mayLand)
	end)

	it("tracks a passenger by its name", function()
		loadout.SpawnUnitLoadout({ transport({ passengers = { { unitDefName = "armpw", unitName = "guard" } } }) })

		assert.are.same({ [2] = true }, env.GG.MissionAPI.trackedUnitIDs.guard)
	end)

	it("gives each transport of an entry its own passengers", function()
		loadout.SpawnUnitLoadout({ transport({ quantity = 2, passengers = { { unitDefName = "armpw" } } }) })

		assert.are.same({ [2] = 1, [4] = 3 }, carriedBy)
	end)

	it("creates no passenger for a transport that is gone already", function()
		gone[1] = true
		loadout.SpawnUnitLoadout({ transport({ passengers = { { unitDefName = "armpw" } } }) })

		assert.are.equal(1, #created)
	end)

	describe("with tractor beams", function()
		local slots ---@type table<string, boolean>
		local full ---@type boolean
		local loaded ---@type integer[]

		before_each(function()
			slots, full, loaded = { transporterHasSlotOfSize1 = true }, false, {}
			env.GG.TransportAPI = {
				IsTractorTransport = function()
					return true
				end,
				GetPassengerSizeForDef = function()
					return 1
				end,
				IsTransportFull = function()
					return full
				end,
			}
			env.Spring.GetUnitRulesParam = function(_, name)
				return slots[name]
			end
			local scriptEnv = {
				PerformLoadInstant = function(passengerID)
					loaded[#loaded + 1] = passengerID
					carriedBy[passengerID] = 1
				end,
			}
			env.Spring.UnitScript.GetScriptEnv = function()
				return scriptEnv
			end
			env.Spring.UnitScript.CallAsUnit = function(_, fn, ...)
				return fn(...)
			end
		end)

		after_each(function()
			env.GG.TransportAPI = nil
		end)

		it("loads through the transport's own script", function()
			loadout.SpawnUnitLoadout({ transport({ passengers = { { unitDefName = "armpw" } } }) })

			assert.are.same({ 2 }, loaded)
			assert.are.same({}, attached)
		end)

		it("creates no passenger it has no seat for, and says so", function()
			full = true
			loadout.SpawnUnitLoadout({ transport({ unitName = "ship", passengers = { { unitDefName = "armpw" } } }) })

			assert.are.equal(1, #created)
			assert.are.same({ "[Mission API] No room in the transport for armpw: ship" }, logged)
		end)
	end)
end)
