local SpecEnv = VFS.Include("spec/support/spec_env.lua")
local GameCMD = VFS.Include("modules/customcommands.lua").GameCMD
local CMD = { UNLOAD_UNIT = 81, UNLOAD_UNITS = 80 }
local transport, first, second = 10, 20, 30
local amphib, heavy = 40, 50
local loadFirst = { id = GameCMD.TRANSPORT_LOAD_UNIT, params = { first } }
local loadSecond = { id = GameCMD.TRANSPORT_LOAD_UNIT, params = { second } }
local unload = { id = CMD.UNLOAD_UNIT, params = { 100, 0, 100 } }
local deep = { id = CMD.UNLOAD_UNIT, params = { 200, 0, 100 } }
local shallow = { id = CMD.UNLOAD_UNIT, params = { 300, 0, 100 } }

local function preview(queue, state)
	state = state or {}
	local aboard = state.aboard or {}
	local seats = {
		transporterSeats = state.capacity or 1,
		transporterUsedSeats = #aboard + (state.unloading and 1 or 0),
		canLoad = state.unloading and 0 or 1,
		transporterClaimedSeats = state.claimed and 1 or 0,
		transporterHasSlotOfSize1 = true,
		transporterHasSlotOfSize4 = true,
	}
	local env = SpecEnv.new({
		widget = {},
		WG = {},
		GameCMD = GameCMD,
		CMD = CMD,
		UnitDefs = {
			{ customParams = {}, mass = 100, modCategories = {} },
			{ customParams = {}, mass = 100, modCategories = { canbeuw = true } },
			{ customParams = {}, mass = 900, modCategories = {} },
		},
		Spring = {
			GetModOptions = function()
				return { beta_tractorbeam = true }
			end,
			GetUnitCommands = function()
				return queue
			end,
			GetGroundHeight = function(x)
				return x == 200 and -12 or x == 300 and -5 or 10
			end,
			GetUnitHeight = function()
				return 12
			end,
			GetUnitDefID = function(id)
				return id == amphib and 2 or id == heavy and 3 or 1
			end,
			ValidUnitID = function(id)
				return id == first or id == second or id == amphib or id == heavy
			end,
			GetUnitIsTransporting = function()
				return aboard
			end,
			GetUnitTransporter = function(id)
				for _, passenger in ipairs(aboard) do
					if id == passenger then
						return transport
					end
				end
			end,
			GetUnitRulesParam = function(id, key)
				if id == transport then
					return seats[key]
				end
				if id == state.claimed and key == "transportClaimedBy" then
					return transport
				end
			end,
		},
	})
	SpecEnv.include(env, "common/upgets/api_custom_air_transports.lua")
	local api = env.WG.TransportAPI
	local pending = api.GetPendingSeats(transport)
	return seats.transporterUsedSeats + pending,
		api.CanPassengerFitInTransporter(transport, state.candidate or second, pending)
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
		assert.equal(0, preview({ unload }, { aboard = { first } }))
		assert.equal(1, preview({ loadFirst }, { claimed = first }))
		assert.equal(0, preview({ loadFirst, unload }, { claimed = first }))
	end)

	it("counts only passengers still attached during an unload animation", function()
		assert.equal(0, preview({}, { unloading = true }))
		assert.equal(1, preview({}, { aboard = { second }, unloading = true }))
	end)

	it("keeps land passengers aboard after a deep drop until a land drop", function()
		local state = { aboard = { first, amphib }, capacity = 4, candidate = heavy }
		local used, fits = preview({ deep }, state)
		assert.equal(1, used)
		assert.is_false(fits)
		assert.equal(0, preview({ deep, unload }, state))
		assert.equal(1, preview({ deep }, { capacity = 4, aboard = { first, amphib }, unloading = true }))
	end)

	it("filters queued pickups at each drop and leaves later pickups alone", function()
		local loadAmphib = { id = GameCMD.TRANSPORT_LOAD_UNIT, params = { amphib } }
		assert.equal(1, preview({ loadFirst, loadAmphib, deep }, { capacity = 4, claimed = first }))
		assert.equal(1, preview({ loadFirst, shallow, loadSecond, deep }))
		assert.equal(0, preview({ loadFirst, deep, shallow }))
		assert.equal(1, preview({ deep, loadAmphib }, { aboard = { amphib } }))
	end)

	it("only frees the named passenger once", function()
		local dropFirst = { id = CMD.UNLOAD_UNIT, params = { 100, 0, 100, first } }
		assert.equal(1, preview({ loadSecond, dropFirst, dropFirst }, { aboard = { first } }))
		assert.equal(1, preview({ loadSecond, dropFirst }))
		assert.equal(1, preview({ loadFirst, dropFirst, loadFirst }))
	end)
end)
