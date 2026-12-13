local SpecEnv = VFS.Include("spec/support/spec_env.lua")
local GameCMD = VFS.Include("modules/customcommands.lua").GameCMD
local CMD = { UNLOAD_UNIT = 81, UNLOAD_UNITS = 80 }
local transport, first, second = 10, 20, 30
local loadFirst = { id = GameCMD.TRANSPORT_LOAD_UNIT, params = { first } }
local loadSecond = { id = GameCMD.TRANSPORT_LOAD_UNIT, params = { second } }
local unload = { id = CMD.UNLOAD_UNIT, params = { 100, 0, 100 } }

local function preview(queue, aboard, claimed, unloading)
	local seats = {
		transporterSeats = 1,
		transporterUsedSeats = (aboard and 1 or 0) + (unloading and 1 or 0),
		canLoad = unloading and 0 or 1,
		transporterClaimedSeats = claimed and 1 or 0,
		transporterHasSlotOfSize1 = true,
	}
	local env = SpecEnv.new({
		widget = {},
		WG = {},
		GameCMD = GameCMD,
		CMD = CMD,
		UnitDefs = { { customParams = {}, mass = 100 } },
		Spring = {
			GetModOptions = function()
				return { beta_tractorbeam = true }
			end,
			GetUnitCommands = function()
				return queue
			end,
			GetUnitDefID = function()
				return 1
			end,
			ValidUnitID = function(id)
				return id == first or id == second
			end,
			GetUnitIsTransporting = function()
				return { aboard }
			end,
			GetUnitTransporter = function(id)
				return id == aboard and transport or nil
			end,
			GetUnitRulesParam = function(id, key)
				if id == transport then
					return seats[key]
				end
				if id == claimed and key == "transportClaimedBy" then
					return transport
				end
			end,
		},
	})
	SpecEnv.include(env, "common/upgets/api_custom_air_transports.lua")
	local api = env.WG.TransportAPI
	local pending = api.GetPendingSeats(transport)
	return seats.transporterUsedSeats + pending, api.CanPassengerFitInTransporter(transport, second, pending)
end

describe("Tractor beam load preview", function()
	it("reuses the seat on each trip and counts the last pickup", function()
		local used, fits = preview({ loadFirst, unload })
		assert.equal(0, used)
		assert.is_true(fits)
		assert.equal(1, preview({ loadFirst, unload, loadSecond }))
		assert.equal(0, preview({ loadFirst, unload, loadSecond, unload }))
	end)

	it("frees occupied and claimed seats at the queued drop", function()
		assert.equal(0, preview({ unload }, first))
		assert.equal(1, preview({ loadFirst }, nil, first))
		assert.equal(0, preview({ loadFirst, unload }, nil, first))
	end)

	it("counts only passengers still attached during an unload animation", function()
		assert.equal(0, preview({}, nil, nil, true))
		assert.equal(1, preview({}, second, nil, true))
	end)

	it("only frees the named passenger once", function()
		local dropFirst = { id = CMD.UNLOAD_UNIT, params = { 100, 0, 100, first } }
		assert.equal(1, preview({ loadSecond, dropFirst, dropFirst }, first))
		assert.equal(1, preview({ loadSecond, dropFirst }))
		assert.equal(1, preview({ loadFirst, dropFirst, loadFirst }))
	end)
end)
