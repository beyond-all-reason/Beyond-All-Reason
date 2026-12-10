local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local UNLOAD_UNIT, UNLOAD_UNITS, INSERT, REMOVE = 81, 80, 1, 2
local TRANSPORT_UNLOAD_UNIT, TRANSPORT_UNLOAD_ALL = 39754, 39755

local function fixture()
	local frame, canUnload, canLoad, los = 0, 1, 1, 300
	local passengers = { 5, 6 }
	local queue, orders, searches, drops, errors = {}, {}, {}, {}, {}
	local teamRead, visibleBlocked, hiddenBlocked, allBlocked = false, false, false, false
	local building, nextX, finalX, blockedX, nextTag, rejectInsert = false, 128, 100, 100, 20, false
	local gadget
	local script = {
		PerformUnload = function(passenger, x, y, z, exact, facing)
			drops[#drops + 1] = { passenger, x, y, z, exact, facing }
			for i = #passengers, 1, -1 do
				if passengers[i] == passenger then
					table.remove(passengers, i)
				end
			end
			canLoad = 0
		end,
	}
	local spring = {
		GetModOptions = function()
			return { beta_tractorbeam = true }
		end,
		GetUnitSensorRadius = function()
			return los
		end,
		GetUnitDefID = function(id)
			return id == 7 and 1 or (id == 5 and building and 4 or 3)
		end,
		GetUnitTeam = function()
			return 3
		end,
		GetUnitAllyTeam = function()
			return 0
		end,
		GetCOBScriptID = function()
			return nil
		end,
		UnitScript = {
			GetScriptEnv = function()
				return script
			end,
			CallAsUnit = function(_, fn, ...)
				return fn(...)
			end,
		},
		MoveCtrl = {},
		GetUnitPosition = function()
			return 100, 20, 100
		end,
		GetUnitHeight = function()
			return 20
		end,
		GetGroundHeight = function()
			return 10
		end,
		GetGameFrame = function()
			return frame
		end,
		GetUnitIsTransporting = function()
			return passengers
		end,
		GetUnitTransporter = function(id)
			for i = 1, #passengers do
				if passengers[i] == id then
					return 7
				end
			end
		end,
		GetUnitRulesParam = function(_, name)
			if name == "canUnload" then
				return canUnload
			end
			if name == "canLoad" then
				return canLoad
			end
		end,
		GetUnitCommands = function()
			return queue
		end,
		GetUnitCurrentCommand = function()
			local command = queue[1]
			if command then
				return command.id, command.options, command.tag, unpack(command.params)
			end
		end,
		SetUnitMoveGoal = function() end,
		ValidUnitID = function(id)
			return id == 5 or id == 6
		end,
		TestBuildOrder = function(_, x, _, z)
			if allBlocked or (x == blockedX and z == 100 and (visibleBlocked or (hiddenBlocked and not teamRead))) then
				return 0
			end
			return 2
		end,
		ClosestBuildPos = function(...)
			searches[#searches + 1] = { ... }
			return teamRead and nextX or finalX, 10, 100
		end,
		GiveOrderToUnit = function(unitID, id, params)
			if id == INSERT then
				local current = queue[1]
				local used, finished = gadget:CommandFallback(unitID, 1, 3, current.id, current.params, {}, current.tag)
				assert.is_true(used)
				assert.is_false(finished)
				if rejectInsert then
					return
				end
				table.insert(
					queue,
					2,
					{ id = params[2], options = params[3], tag = nextTag, params = { unpack(params, 4) } }
				)
				nextTag = nextTag + 1
			elseif id == REMOVE then
				for i = #queue, 1, -1 do
					if queue[i].tag == params[1] then
						table.remove(queue, i)
					end
				end
			end
		end,
		UnitFinishCommand = function()
			table.remove(queue, 1)
		end,
		Echo = function(message)
			errors[#errors + 1] = message
		end,
	}
	local env = SpecEnv.new({
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
		},
		includes = { ["unitbasedefs/tractor_beam_defs.lua"] = {} },
		GameCMD = {
			TRANSPORT_AREA_LOAD = 39751,
			TRANSPORT_LOAD_UNIT = 39752,
			TRANSPORT_LOAD_WAIT = 39753,
			TRANSPORT_UNLOAD_UNIT = TRANSPORT_UNLOAD_UNIT,
			TRANSPORT_UNLOAD_ALL = TRANSPORT_UNLOAD_ALL,
		},
		CMD = {
			LOAD_ONTO = 75,
			LOAD_UNITS = 76,
			UNLOAD_UNIT = UNLOAD_UNIT,
			UNLOAD_UNITS = UNLOAD_UNITS,
			INSERT = INSERT,
			REMOVE = REMOVE,
			OPT_ALT = 128,
			FIRE_STATE = 45,
			MOVE_STATE = 50,
			REPEAT = 115,
			ONOFF = 35667,
			CLOAK = 37382,
			TRAJECTORY = 120,
			IDLEMODE = 145,
		},
		Game = {
			mapSizeX = 1024,
			mapSizeZ = 1024,
			squareSize = 8,
			buildSquareSize = 16,
			Commands = {
				ReissueOrder = function(_, id, params)
					orders[#orders + 1] = { id, params }
				end,
			},
		},
		math = {
			distance2d = function(x, z, a, b)
				return ((x - a) ^ 2 + (z - b) ^ 2) ^ 0.5
			end,
		},
		UnitDefs = {
			{ name = "transport", canFly = true, isTransport = true, speed = 100, customParams = {} },
			{ name = "unloadsize4", isBuilding = true, xsize = 8, zsize = 8, speed = 0, customParams = {} },
			{ name = "mobile", speed = 50, customParams = {} },
			{ name = "building", isBuilding = true, xsize = 20, zsize = 10, speed = 0, customParams = {} },
		},
		GG = {
			TransportAPI = {
				GetUnloadPadType = function()
					return 2
				end,
				GetUnloadTargets = function(_, passenger, _, _, _, all)
					return all and { unpack(passengers) } or { passenger }
				end,
			},
		},
		Spring = spring,
		CallAsTeam = function(_, fn, ...)
			teamRead = true
			local a, b, c = fn(...)
			teamRead = false
			return a, b, c
		end,
	})
	SpecEnv.include(env, "luarules/gadgets/unit_custom_air_transports.lua")
	gadget = env.gadget
	gadget:UnitCreated(7, 1, 3)
	local control = {
		frame = function(value)
			frame = value
		end,
		canUnload = function(value)
			canUnload = value
		end,
		los = function(value)
			los = value
		end,
		building = function(value)
			building = value
		end,
		visibleBlocked = function(value)
			visibleBlocked = value
		end,
		hiddenBlocked = function(value)
			hiddenBlocked = value
		end,
		allBlocked = function(value)
			allBlocked = value
		end,
		nextX = function(value)
			nextX = value
		end,
		finalX = function(value)
			finalX = value
		end,
		blockedX = function(value)
			blockedX = value
		end,
		rejectInsert = function(value)
			rejectInsert = value
		end,
	}
	return gadget, queue, orders, searches, drops, errors, control
end

local function start(gadget, queue)
	local command = queue[1]
	return gadget:CommandFallback(7, 1, 3, command.id, command.params, {}, command.tag)
end

describe("custom air transport unloads", function()
	it("snaps a targeted building using its footprint and facing with the LOS cap", function()
		local gadget, _, orders, searches, _, _, control = fixture()
		control.building(true)
		assert.is_false(gadget:AllowCommand(7, 1, 3, UNLOAD_UNIT, { 100, 10, 100, 5, 3 }, { coded = 0 }, 1))
		assert.same({ 3, 4, 100, 10, 100, 140, -12, 3 }, searches[1])
		assert.same({ TRANSPORT_UNLOAD_UNIT, { 128, 10, 100, 5, 3 } }, orders[1])
	end)

	it("rejects a visibly blocked building click without issuing an order", function()
		local gadget, _, orders, _, _, _, control = fixture()
		control.building(true)
		control.visibleBlocked(true)
		assert.is_false(gadget:AllowCommand(7, 1, 3, UNLOAD_UNIT, { 100, 10, 100, 5, 1 }, { coded = 0 }, 1))
		assert.same({}, orders)
	end)

	it("does not search beyond insufficient LOS", function()
		local gadget, _, orders, searches, _, errors, control = fixture()
		control.los(175)
		assert.is_false(gadget:AllowCommand(7, 1, 3, UNLOAD_UNITS, { 100, 10, 100 }, { coded = 0 }, 1))
		assert.same({}, searches)
		assert.same({}, orders)
		assert.is_true(#errors > 0)
	end)

	it("preserves the first snapped center and facing when replacing a visibly blocked command", function()
		local gadget, queue, _, searches, _, _, control = fixture()
		control.building(true)
		queue[1] = { id = TRANSPORT_UNLOAD_UNIT, tag = 10, options = 32, params = { 100, 10, 100, 5, 3 } }
		queue[2] = { id = 99, tag = 11, options = 0, params = {} }
		start(gadget, queue)
		control.frame(1)
		gadget:GameFrame(1)
		control.visibleBlocked(true)
		control.frame(7)
		gadget:GameFrame(7)
		assert.same({ 128, 10, 100, 5, 3, 100, 10, 100 }, queue[1].params)
		assert.equal(11, queue[2].tag)
		assert.same({ 3, 4, 100, 10, 100, 140, -12, 3 }, searches[1])
		local replacement = queue[1]
		start(gadget, queue)
		control.blockedX(128)
		control.nextX(160)
		control.frame(8)
		gadget:GameFrame(8)
		control.frame(37)
		gadget:GameFrame(37)
		assert.same({ 160, 10, 100, 5, 3, 100, 10, 100 }, queue[1].params)
		assert.same({ 3, 4, 100, 10, 100, 140, -12, 3 }, searches[2])
		assert.is_true(queue[1].tag ~= replacement.tag)
	end)

	it("adjusts a hidden-blocked mobile drop locally without replacing its command", function()
		local gadget, queue, _, searches, drops, _, control = fixture()
		queue[1] = { id = TRANSPORT_UNLOAD_UNIT, tag = 10, options = 0, params = { 100, 10, 100, 5 } }
		queue[2] = { id = 99, tag = 11, options = 0, params = {} }
		control.hiddenBlocked(true)
		control.finalX(116)
		start(gadget, queue)
		control.frame(1)
		gadget:GameFrame(1)
		control.frame(2)
		gadget:GameFrame(2)
		assert.equal(1, #drops)
		assert.equal(116, drops[1][2])
		assert.same({ 3, 2, 100, 10, 100, 64, 0, 0 }, searches[1])
		assert.equal(11, queue[1].tag)
	end)

	it("accepts a final position exactly 64 elmos from the goal", function()
		local gadget, queue, _, _, drops, _, control = fixture()
		control.hiddenBlocked(true)
		control.finalX(164)
		queue[1] = { id = TRANSPORT_UNLOAD_UNIT, tag = 10, options = 0, params = { 100, 10, 100, 5 } }
		start(gadget, queue)
		control.frame(1)
		gadget:GameFrame(1)
		control.frame(2)
		gadget:GameFrame(2)
		assert.equal(164, drops[1][2])
	end)

	it("retargets a visible blocker on arrival without waiting for the periodic check", function()
		local gadget, queue, _, searches, drops, _, control = fixture()
		control.visibleBlocked(true)
		control.finalX(-1)
		queue[1] = { id = TRANSPORT_UNLOAD_ALL, tag = 10, options = 0, params = { 100, 10, 100 } }
		start(gadget, queue)
		control.frame(1)
		gadget:GameFrame(1)
		control.frame(2)
		gadget:GameFrame(2)
		assert.same({ 128, 10, 100, 100, 10, 100 }, queue[1].params)
		assert.same({ 3, 2, 100, 10, 100, 140, -6, 0 }, searches[1])
		assert.same({}, drops)
	end)

	it("keeps the original command if inserting a replacement fails", function()
		local gadget, queue, _, searches, _, errors, control = fixture()
		control.visibleBlocked(true)
		control.rejectInsert(true)
		queue[1] = { id = TRANSPORT_UNLOAD_ALL, tag = 10, options = 0, params = { 100, 10, 100 } }
		start(gadget, queue)
		control.frame(7)
		gadget:GameFrame(7)
		control.frame(37)
		gadget:GameFrame(37)
		assert.equal(10, queue[1].tag)
		assert.equal(1, #searches)
		assert.is_true(#errors > 0)
	end)

	it("does not unload after the active command is canceled", function()
		local gadget, queue, _, _, drops, _, control = fixture()
		queue[1] = { id = TRANSPORT_UNLOAD_ALL, tag = 10, options = 0, params = { 100, 10, 100 } }
		start(gadget, queue)
		queue[1] = nil
		control.frame(7)
		gadget:GameFrame(7)
		control.frame(37)
		gadget:GameFrame(37)
		assert.same({}, drops)
	end)

	it("drops an exact building command rather than moving it around a hidden blocker", function()
		local gadget, queue, _, _, drops, _, control = fixture()
		control.building(true)
		control.hiddenBlocked(true)
		queue[1] = { id = TRANSPORT_UNLOAD_UNIT, tag = 10, options = 0, params = { 100, 10, 100, 5, 2 } }
		start(gadget, queue)
		control.frame(1)
		gadget:GameFrame(1)
		control.frame(2)
		gadget:GameFrame(2)
		local used, finished = start(gadget, queue)
		assert.is_true(used)
		assert.is_true(finished)
		assert.same({}, drops)
	end)

	it("drops a mobile unload if no nearby physical position is available", function()
		local gadget, queue, _, searches, drops, _, control = fixture()
		control.hiddenBlocked(true)
		control.finalX(-1)
		queue[1] = { id = TRANSPORT_UNLOAD_ALL, tag = 10, options = 0, params = { 100, 10, 100 } }
		start(gadget, queue)
		control.frame(1)
		gadget:GameFrame(1)
		control.frame(2)
		gadget:GameFrame(2)
		local _, finished = start(gadget, queue)
		assert.is_true(finished)
		assert.same({}, drops)
		assert.same({ 3, 2, 100, 10, 100, 64, 0, 0 }, searches[1])
	end)

	it("does not unload at a returned position outside the final radius or physically blocked", function()
		for _, x in ipairs({ 165, 100 }) do
			local gadget, queue, _, _, drops, _, control = fixture()
			control.hiddenBlocked(true)
			control.finalX(x)
			queue[1] = { id = TRANSPORT_UNLOAD_ALL, tag = 10, options = 0, params = { 100, 10, 100 } }
			start(gadget, queue)
			control.frame(1)
			gadget:GameFrame(1)
			control.frame(2)
			gadget:GameFrame(2)
			local _, finished = start(gadget, queue)
			assert.is_true(finished)
			assert.same({}, drops)
		end
	end)

	it("starts consecutive unloads while the previous animation is still active", function()
		local gadget, queue, _, _, drops, _, control = fixture()
		queue[1] = { id = TRANSPORT_UNLOAD_UNIT, tag = 10, options = 0, params = { 100, 10, 100, 5 } }
		queue[2] = { id = TRANSPORT_UNLOAD_UNIT, tag = 11, options = 0, params = { 100, 10, 100, 6 } }
		start(gadget, queue)
		for i = 1, 4 do
			control.frame(i)
			gadget:GameFrame(i)
		end
		assert.equal(2, #drops)
		assert.same({}, queue)
	end)

	it("waits for an active load before unloading", function()
		local gadget, queue, _, _, drops, _, control = fixture()
		queue[1] = { id = TRANSPORT_UNLOAD_ALL, tag = 10, options = 0, params = { 100, 10, 100 } }
		control.canUnload(0)
		start(gadget, queue)
		control.frame(1)
		gadget:GameFrame(1)
		control.frame(2)
		gadget:GameFrame(2)
		assert.same({}, drops)
		control.canUnload(1)
		control.frame(3)
		gadget:GameFrame(3)
		assert.equal(2, #drops)
	end)
end)

describe("transport unload targets", function()
	it("filters underwater passengers for explicit unload-all without changing single-unit behavior", function()
		local env = SpecEnv.new({
			gadget = {},
			gadgetHandler = {
				IsSyncedCode = function()
					return true
				end,
			},
			GameCMD = { TRANSPORT_LOAD_UNIT = 39752 },
			GG = {},
			UnitDefs = {
				{ customParams = {}, modCategories = {} },
				{ customParams = {}, modCategories = { canbeuw = true } },
			},
			Spring = {
				GetModOptions = function()
					return { beta_tractorbeam = true }
				end,
				GetUnitIsTransporting = function()
					return { 5, 6 }
				end,
				GetUnitDefID = function(id)
					return id == 5 and 1 or 2
				end,
				GetUnitHeight = function()
					return 8
				end,
				GetGroundHeight = function()
					return -30
				end,
			},
		})
		SpecEnv.include(env, "common/upgets/api_custom_air_transports.lua")
		assert.same({ 6 }, env.GG.TransportAPI.GetUnloadTargets(7, nil, 100, 0, 100, true))
		assert.same({ 5 }, env.GG.TransportAPI.GetUnloadTargets(7, 5, 100, 0, 100, false))
	end)
end)
