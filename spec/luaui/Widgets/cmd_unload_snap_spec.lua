local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("unload snapping with mixed terrain cargo", function()
	local env ---@type table<string, any>
	local selected ---@type integer[]
	local manifests ---@type table<integer, { passengerID: integer, state: integer }[]>
	local padTypes ---@type table<integer, integer>
	local snapCalls ---@type integer[]
	local orders ---@type { id: integer, cmd: integer, x: number, options: integer }[]
	local rejectedPad, blockedPad ---@type integer?, integer?
	local testedPads ---@type integer[]
	local attempts ---@type table<integer, integer>
	local futureUncertain ---@type boolean
	local landUnloadable ---@type boolean
	local frame ---@type integer

	before_each(function()
		selected = { 10, 11 }
		manifests = {
			[10] = { { passengerID = 20, state = 2 } },
			[11] = { { passengerID = 21, state = 2 } },
		}
		padTypes = { [10] = 100, [11] = 101 }
		snapCalls, orders, testedPads, rejectedPad, blockedPad = {}, {}, {}, nil, nil
		attempts = {}
		futureUncertain = false
		landUnloadable = false
		frame = 0
		local api = {
			UNLOAD_ALL_INCLUDE_BUILDINGS_PARAM = 7,
			IsTractorTransport = function(id)
				return manifests[id] ~= nil
			end,
			GetUnitIsTransporting = function(id)
				return manifests[id]
			end,
			GetExpectedCargo = function(id)
				local cargo = {}
				for i = 1, #manifests[id] do
					cargo[i] = manifests[id][i].passengerID
				end
				return cargo, not futureUncertain and #cargo or nil
			end,
			GetUnloadPadType = function(id, _, _, _, passengers)
				return passengers and 100 or padTypes[id]
			end,
			HasAmphibCargo = function(passengers)
				for i = 1, #passengers do
					if passengers[i] ~= 20 and passengers[i] ~= 22 then
						return true
					end
				end
				return false
			end,
			GetUnloadablePassengers = function(passengers, x)
				local result = {}
				for i = 1, #passengers do
					if x < 512 or passengers[i] == 21 or (passengers[i] == 20 and landUnloadable) then
						result[#result + 1] = passengers[i]
					end
				end
				return result
			end,
		}
		env = SpecEnv.new({
			gadget = false,
			widget = {},
			WG = { TransportAPI = api },
			Game = { squareSize = 8, mapSizeX = 1024, mapSizeZ = 1024 },
			GameCMD = { TRANSPORT_UNLOAD_ALL = 4, TRANSPORT_UNLOAD_UNIT = 3, TRANSPORT_UNLOAD_BUILDING = 8 },
			CMD = { UNLOAD_UNITS = 6, UNLOAD_UNIT = 5, INSERT = 7, OPT_SHIFT = 32, OPT_ALT = 128 },
			widgetHandler = { actionHandler = { AddAction = function() end } },
			UnitDefs = {
				[1] = { name = "transport", radius = 8, xsize = 2, zsize = 2 },
				[2] = { name = "passenger", radius = 8, xsize = 2, zsize = 2 },
				[100] = { name = "unloadsize4", maxWaterDepth = 12, radius = 16, xsize = 4, zsize = 4 },
				[101] = { name = "unloadsize4_amphib", maxWaterDepth = 10000, radius = 16, xsize = 4, zsize = 4 },
			},
			includes = {
				["scripts/Units/airTransports/loadPadsDefinitions/loadPadDefs.lua"] = {},
			},
			Spring = {
				GetModOptions = function()
					return { beta_tractorbeam = true }
				end,
				GetModKeyState = function()
					return false, false, false, false
				end,
				GetSelectedUnits = function()
					return selected
				end,
				GetMyTeamID = function()
					return 7
				end,
				GetSpectatingState = function()
					return false
				end,
				GetViewGeometry = function()
					return 1920, 1080
				end,
				GetConfigFloat = function(_, default)
					return default
				end,
				GetUnitDefID = function(id)
					return id < 20 and 1 or 2
				end,
				GetUnitPosition = function(id)
					return id == 10 and 200 or 100, 100, 100
				end,
				GetUnitTransporter = function(id)
					for transportID, cargo in pairs(manifests) do
						for i = 1, #cargo do
							if cargo[i].passengerID == id then
								return transportID
							end
						end
					end
				end,
				GetUnitHeading = function()
					return 0
				end,
				GetUnitTeam = function()
					return 7
				end,
				GetTeamUnits = function()
					return {}
				end,
				GetUnitIsTransporting = function(id)
					return { assert(manifests[id][1]).passengerID }
				end,
				GetUnitCommands = function()
					return {}
				end,
				GetGroundHeight = function(x)
					return x >= 512 and -30 or -12
				end,
				GetGameFrame = function()
					return frame
				end,
				GetDrawFrame = function()
					return frame
				end,
				GetTimer = function()
					return 0
				end,
				DiffTimers = function(a, b)
					return a - b
				end,
				ClosestBuildPos = function(_, defID, x, y, z)
					snapCalls[#snapCalls + 1] = defID
					if defID == rejectedPad then
						return -1, 0, 0
					end
					if defID == 100 and x >= 512 then
						return 384, -12, z
					end
					return x, y, z
				end,
				Pos2BuildPos = function(defID, x, y, z)
					attempts[defID] = (attempts[defID] or 0) + 1
					return x, y, z
				end,
				TestBuildOrder = function(defID, x)
					testedPads[#testedPads + 1] = defID
					return (defID == blockedPad or (defID == 100 and x >= 512)) and 0 or 2
				end,
				GetActiveCommand = function()
					return 1, 4
				end,
				GetMouseState = function()
					return 0, 0, false, false, false
				end,
				GetInvertQueueKey = function()
					return false
				end,
				TraceScreenRay = function()
					return "ground", { 640, -30, 128 }
				end,
				ForceLayoutUpdate = function() end,
				GiveOrderToUnit = function(id, cmd, params, options)
					orders[#orders + 1] = { id = id, cmd = cmd, x = params[1], options = options }
				end,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/cmd_unload_snap.lua")
		env.widget:Initialize()
	end)

	it("anchors to the amphibious pad in deep water without splitting unload orders", function()
		padTypes[10], padTypes[11] = 100, 101
		local pads = env.WG.UnloadSnap.PreviewAt(640, 128, false)
		assert.equal(101, snapCalls[1])
		assert.equal(11, pads[1].transportID)
		assert.equal(640, pads[1].x)
		assert.same({ 101, 100 }, snapCalls)
		assert.equal(384, pads[2].x)
		assert.is_true(env.widget:CommandNotify(4, { 640, -30, 128 }, { shift = false, coded = 0 }))
		local first, second = assert(orders[1]), assert(orders[2])
		assert.equal(4, first.cmd)
		assert.equal(4, second.cmd)
		assert.equal(640, first.x)
		assert.equal(384, second.x)
	end)

	it("anchors to a land pad on land or in shallow water", function()
		padTypes[10], padTypes[11] = 101, 100
		env.WG.UnloadSnap.PreviewAt(384, 128, false)
		assert.equal(100, snapCalls[1])
	end)

	it("keeps the existing anchor when only one pad type is present", function()
		padTypes[11] = 100
		env.WG.UnloadSnap.PreviewAt(640, 128, false)
		assert.equal(100, snapCalls[1])
	end)

	it("still searches the other pad type if the preferred anchor is unavailable", function()
		rejectedPad = 101
		local pads = env.WG.UnloadSnap.PreviewAt(640, 128, false)
		assert.same({ 101, 100 }, snapCalls)
		assert.equal(1, #pads)
		assert.equal(10, pads[1].transportID)
	end)

	it("queues a sea unload before a shore unload for a transport with mixed cargo", function()
		selected = { 10 }
		manifests[10] = { { passengerID = 20, state = 2 }, { passengerID = 21, state = 2 } }
		padTypes[10] = 101
		assert.is_true(env.widget:CommandNotify(4, { 640, -30, 128 }, { shift = false, coded = 0 }))
		local first, second = assert(orders[1]), assert(orders[2])
		assert.equal(10, first.id)
		assert.equal(10, second.id)
		assert.equal(4, first.cmd)
		assert.equal(4, second.cmd)
		assert.equal(640, first.x)
		assert.equal(384, second.x)
		assert.equal(0, first.options)
		assert.equal(32, second.options)
	end)

	it("gives land searches a fresh budget after amphibious searches exhaust theirs", function()
		selected = { 10, 11, 12, 13, 14, 15 }
		for id = 12, 15 do
			manifests[id] = { { passengerID = id + 10, state = 2 } }
			padTypes[id] = 101
		end
		blockedPad = 101
		local pads = env.WG.UnloadSnap.PreviewAt(640, 128, false)
		assert.equal(101, testedPads[1])
		assert.equal(6000, attempts[101])
		assert.is_true(attempts[100] > 0)
		assert.equal(1, #pads)
		assert.equal(10, pads[1].transportID)
	end)

	it("does not queue a shore unload when all land cargo can unload at sea", function()
		selected = { 10 }
		manifests[10] = { { passengerID = 20, state = 2 }, { passengerID = 21, state = 2 } }
		padTypes[10], landUnloadable = 101, true
		assert.is_true(env.widget:CommandNotify(4, { 640, -30, 128 }, { shift = false, coded = 0 }))
		assert.equal(1, #orders)
		assert.equal(640, assert(orders[1]).x)
	end)

	it("keeps only remaining land cargo in a refreshed shore preview", function()
		selected = { 10 }
		manifests[10] = {
			{ passengerID = 20, state = 2 },
			{ passengerID = 21, state = 2 },
			{ passengerID = 22, state = 2 },
		}
		padTypes[10], landUnloadable = 101, true
		env.widget:Update()
		local pads = env.WG.UnloadSnap.GetPads()
		assert.equal(2, #pads)
		assert.equal(2, #pads[1].spots)
		assert.equal(1, #pads[2].spots)
		frame = 15
		env.widget:Update()
		local refreshed = env.WG.UnloadSnap.GetPads()
		assert.is_true(pads[2] == refreshed[2])
		assert.equal(1, #refreshed[2].spots)
	end)

	it("does not queue a shore followup before a failed sea unload", function()
		selected = { 10 }
		manifests[10] = { { passengerID = 20, state = 2 }, { passengerID = 21, state = 2 } }
		padTypes[10], rejectedPad = 101, 101
		assert.is_true(env.widget:CommandNotify(4, { 640, -30, 128 }, { shift = false, coded = 0 }))
		assert.equal(1, #orders)
		assert.equal(640, assert(orders[1]).x)
	end)

	it("uses one unload for mixed cargo in shallow water", function()
		selected = { 10 }
		manifests[10] = { { passengerID = 20, state = 2 }, { passengerID = 21, state = 2 } }
		padTypes[10] = 101
		assert.is_true(env.widget:CommandNotify(4, { 384, -12, 128 }, { shift = false, coded = 0 }))
		assert.equal(1, #orders)
	end)

	it("keeps a single whole-cargo order when queued cargo is uncertain", function()
		selected = { 10 }
		manifests[10] = { { passengerID = 20, state = 2 }, { passengerID = 21, state = 2 } }
		padTypes[10], futureUncertain = 101, true
		assert.is_true(env.widget:CommandNotify(4, { 640, -30, 128 }, { shift = true, coded = 32 }))
		assert.equal(1, #orders)
		assert.equal(4, assert(orders[1]).cmd)
	end)
end)
