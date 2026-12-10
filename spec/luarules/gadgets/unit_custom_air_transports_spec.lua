local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local UNLOAD_UNIT = 81
local UNLOAD_UNITS = 80
local INSERT = 1
local REMOVE = 2
local CUSTOM_UNLOAD_UNIT = 39754
local CUSTOM_UNLOAD_ALL = 39755
local gameCommands = { CUSTOM_UNLOAD_UNIT = CUSTOM_UNLOAD_UNIT, CUSTOM_UNLOAD_ALL = CUSTOM_UNLOAD_ALL }

local function loadGadget(result, padXSize, padZSize, emptyTransport, sight)
	local orders = {}
	local errors = {}
	local search
	local env = SpecEnv.new({
		gadget = {},
		GameCMD = gameCommands,
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
		},
		GG = { TransportAPI = {
			GetUnloadPadType = function()
				return 2
			end,
		} },
		Game = {
			mapSizeX = 1024,
			mapSizeZ = 1024,
			squareSize = 8,
			buildSquareSize = 16,
			Commands = {
				ReissueOrder = function(_, command, params)
					orders[#orders + 1] = { command, { unpack(params) } }
				end,
			},
		},
		UnitDefs = {
			{ canFly = true, isTransport = true, customParams = {} },
			{ name = "unloadsize12", isBuilding = true, xsize = padXSize, zsize = padZSize, customParams = {} },
			{ name = "factory", isBuilding = true, xsize = 10, zsize = 20, customParams = {} },
			{ name = "unloadsize_fake", isBuilding = true, xsize = 100, zsize = 100, customParams = {} },
			{
				name = "vision_grant",
				isBuilding = true,
				xsize = 120,
				zsize = 120,
				customParams = { not_counted = true },
			},
			{ name = "mobile", xsize = 200, zsize = 200, customParams = {} },
		},
		CMD = { LOAD_ONTO = 75, LOAD_UNITS = 76, UNLOAD_UNIT = UNLOAD_UNIT, UNLOAD_UNITS = UNLOAD_UNITS },
		Spring = {
			GetModOptions = function()
				return {}
			end,
			GetUnitSensorRadius = function(_, sensor)
				assert.equal("los", sensor)
				if sight then
					return sight.los
				end
				return 1000
			end,
			MoveCtrl = {},
			GetUnitIsTransporting = function()
				return emptyTransport and {} or { 5 }
			end,
			GiveOrderToUnit = function(...)
				orders[#orders + 1] = { ... }
			end,
			ValidUnitID = function(id)
				return id == 5
			end,
			ClosestBuildPos = function(...)
				search = { ... }
				return unpack(result)
			end,
			TestBuildOrder = function()
				error("command positioning must not call TestBuildOrder")
			end,
			Echo = function(message)
				errors[#errors + 1] = message
			end,
		},
	})
	SpecEnv.include(env, "luarules/gadgets/unit_custom_air_transports.lua")
	return env.gadget, orders, errors, function()
		return search
	end
end

local function loadMonitoringGadget(result, rejectInsert, hiddenBlocker)
	local queue = {
		{ id = UNLOAD_UNIT, tag = 10, options = 32, params = { 100, 10, 100, 5 } },
		{ id = 99, tag = 11, options = 0, params = { 400, 0, 400 } },
	}
	local gadget
	local errors = {}
	local teamChecks = 0
	local teamRead = false
	local spring = {
		GetModOptions = function()
			return {}
		end,
		GetUnitSensorRadius = function()
			return 1000
		end,
		MoveCtrl = {},
		UnitScript = {
			GetScriptEnv = function()
				return nil
			end,
		},
		GetCOBScriptID = function()
			return nil
		end,
		GetUnitHeight = function()
			return 20
		end,
		GetUnitPosition = function()
			return 0, 20, 0
		end,
		GetUnitTeam = function()
			return 3
		end,
		GetUnitCurrentCommand = function()
			local cmd = queue[1]
			if cmd then
				return cmd.id, cmd.options, cmd.tag, unpack(cmd.params)
			end
		end,
		GetUnitCommands = function()
			return queue
		end,
		ClosestBuildPos = function()
			return unpack(result)
		end,
		TestBuildOrder = function(_, x)
			if x == 100 and teamRead and hiddenBlocker then
				return 2
			end
			return x == 100 and 0 or 2
		end,
		CallAsTeam = function(team, fn, ...)
			assert.equal(3, team)
			teamChecks = teamChecks + 1
			teamRead = true
			local result = fn(...)
			teamRead = false
			return result
		end,
		GiveOrderToUnit = function(unitID, cmd, params)
			if cmd == INSERT then
				assert.is_false(gadget:AllowUnitTransportUnload(unitID, 1, 3, 5, 1, 3, 100, 10, 100))
				if rejectInsert then
					return
				end
				table.insert(queue, 2, {
					id = params[2],
					tag = 12,
					options = params[3],
					params = { unpack(params, 4) },
				})
			elseif cmd == REMOVE then
				for i = 1, #queue do
					if queue[i].tag == params[1] then
						table.remove(queue, i)
						break
					end
				end
			end
		end,
		Echo = function(message)
			errors[#errors + 1] = message
		end,
	}
	local env = SpecEnv.new({
		gadget = {},
		GameCMD = gameCommands,
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
		},
		GG = { TransportAPI = {
			GetUnloadPadType = function()
				return 2
			end,
		} },
		Game = {
			mapSizeX = 1024,
			mapSizeZ = 1024,
			squareSize = 8,
			buildSquareSize = 16,
			Commands = { ReissueOrder = function() end },
		},
		UnitDefs = {
			{ canFly = true, isTransport = true, customParams = {} },
			{ xsize = 8, zsize = 8, customParams = {} },
		},
		CMD = {
			UNLOAD_UNIT = UNLOAD_UNIT,
			UNLOAD_UNITS = UNLOAD_UNITS,
			INSERT = INSERT,
			REMOVE = REMOVE,
			OPT_ALT = 128,
		},
		CallAsTeam = spring.CallAsTeam,
		Spring = spring,
	})
	SpecEnv.include(env, "luarules/gadgets/unit_custom_air_transports.lua")
	gadget = env.gadget
	gadget:UnitCreated(7, 1, 3)
	return gadget, queue, errors, function()
		return teamChecks
	end
end

local function loadScriptedGadget()
	local frame, canLoad, canUnload = 0, 1, 1
	local x, y, z = 0, 20, 0
	local blocked, searchX, blockedX, los = false, 128, 100, 1000
	local passengers = { 5, 6 }
	local queue = { { id = CUSTOM_UNLOAD_ALL, tag = 10, params = { 100, 10, 100 }, options = 0 } }
	local orders, unloaded, targetRequests, searches, moveGoals, radii = {}, {}, {}, {}, {}, {}
	local nextTag = 20
	local gadget
	local script = {
		PerformUnload = function(passenger, goalX, goalY, goalZ)
			unloaded[#unloaded + 1] = { passenger, goalX, goalY, goalZ }
			canLoad = 0
		end,
	}
	local env = SpecEnv.new({
		gadget = {},
		GameCMD = gameCommands,
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
		},
		GG = {
			TransportAPI = {
				GetUnloadPadType = function()
					return 2
				end,
				GetUnloadTargets = function(_, passenger, _, _, _, all)
					targetRequests[#targetRequests + 1] = all
					return all and { unpack(passengers) } or { passenger }
				end,
			},
		},
		Game = {
			mapSizeX = 1024,
			mapSizeZ = 1024,
			squareSize = 8,
			buildSquareSize = 16,
			Commands = {
				ReissueOrder = function(_, command, params)
					orders[#orders + 1] = { command, { unpack(params) } }
				end,
			},
		},
		UnitDefs = {
			{ canFly = true, isTransport = true, customParams = {} },
			{ xsize = 8, zsize = 8, customParams = {} },
			{ name = "factory", isBuilding = true, xsize = 20, zsize = 10, customParams = {} },
		},
		CMD = {
			LOAD_ONTO = 75,
			LOAD_UNITS = 76,
			UNLOAD_UNIT = UNLOAD_UNIT,
			UNLOAD_UNITS = UNLOAD_UNITS,
			INSERT = INSERT,
			REMOVE = REMOVE,
			OPT_ALT = 128,
		},
		Spring = {
			GetModOptions = function()
				return {}
			end,
			GetUnitSensorRadius = function()
				return los
			end,
			MoveCtrl = {},
			UnitScript = {
				GetScriptEnv = function()
					return script
				end,
				CallAsUnit = function(_, fn, ...)
					return fn(...)
				end,
			},
			GetCOBScriptID = function()
				return nil
			end,
			GetUnitCurrentCommand = function()
				local cmd = queue[1]
				if cmd then
					return cmd.id, cmd.options, cmd.tag, unpack(cmd.params)
				end
			end,
			GetUnitCommands = function()
				return queue
			end,
			GetUnitTeam = function()
				return 3
			end,
			GiveOrderToUnit = function(unitID, cmd, params)
				if cmd == INSERT then
					local current = queue[1]
					local used, finished =
						gadget:CommandFallback(unitID, 1, 3, current.id, current.params, {}, current.tag)
					assert.is_true(used)
					assert.is_false(finished)
					table.insert(
						queue,
						2,
						{ id = params[2], options = params[3], tag = nextTag, params = { unpack(params, 4) } }
					)
					nextTag = nextTag + 1
				elseif cmd == REMOVE then
					for i = 1, #queue do
						if queue[i].tag == params[1] then
							table.remove(queue, i)
							break
						end
					end
				end
			end,
			GetUnitIsTransporting = function()
				return passengers
			end,
			GetUnitTransporter = function(id)
				for _, passenger in ipairs(passengers) do
					if id == passenger then
						return 7
					end
				end
			end,
			GetUnitRulesParam = function(_, name)
				if name == "canLoad" then
					return canLoad
				end
				if name == "canUnload" then
					return canUnload
				end
			end,
			GetGameFrame = function()
				return frame
			end,
			GetUnitPosition = function()
				return x, y, z
			end,
			SetUnitMoveGoal = function(_, gx, gy, gz)
				moveGoals[#moveGoals + 1] = { gx, gy, gz }
			end,
			TestBuildOrder = function(_, px)
				return blocked and px == blockedX and 0 or 2
			end,
			ClosestBuildPos = function(_, _, px, py, pz, radius)
				searches[#searches + 1] = { px, py, pz }
				radii[#radii + 1] = radius
				if blocked then
					return searchX, py, pz
				end
				return px, py, pz
			end,
			ValidUnitID = function(id)
				return id == 5 or id == 6
			end,
			Echo = function() end,
		},
		CallAsTeam = function(_, fn, ...)
			return fn(...)
		end,
	})
	SpecEnv.include(env, "luarules/gadgets/unit_custom_air_transports.lua")
	gadget = env.gadget
	gadget:UnitCreated(7, 1, 3)
	return gadget,
		queue,
		orders,
		unloaded,
		targetRequests,
		{
			frame = function(value)
				frame = value
			end,
			position = function(a, b, c)
				x, y, z = a, b, c
			end,
			canLoad = function(value)
				canLoad = value
			end,
			canUnload = function(value)
				canUnload = value
			end,
			passengers = function(value)
				passengers = value
			end,
			blocked = function(value)
				blocked = value
			end,
			searchX = function(value)
				searchX = value
			end,
			blockedX = function(value)
				blockedX = value
			end,
			los = function(value)
				los = value
			end,
			searches = searches,
			moveGoals = moveGoals,
			radii = radii,
		}
end

describe("air transport unload commands", function()
	it("caps searches using current LOS and the largest real structure footprint", function()
		local sight = { los = 430 }
		local gadget, _, _, getSearch = loadGadget({ 128, 12, 144 }, 24, 24, false, sight)
		gadget:AllowCommand(7, 1, 3, UNLOAD_UNITS, { 100, 10, 100 }, { coded = 0 }, 42)
		assert.equal(270, getSearch()[6])
		sight.los = 176
		gadget:AllowCommand(7, 1, 3, UNLOAD_UNITS, { 100, 10, 100 }, { coded = 0 }, 43)
		assert.equal(16, getSearch()[6])
	end)

	it("rejects an unload when LOS cannot cover the engine's minimum search radius", function()
		local gadget, orders, errors, getSearch = loadGadget({ 128, 12, 144 }, 8, 8, false, { los = 175 })
		assert.is_false(gadget:AllowCommand(7, 1, 3, UNLOAD_UNITS, { 100, 10, 100 }, { coded = 0 }, 42))
		assert.is_nil(getSearch())
		assert.same({}, orders)
		assert.matches("insufficient LOS", errors[1])
	end)

	it("rejects an unload if its LOS radius is unavailable", function()
		local gadget, orders, errors, getSearch = loadGadget({ 128, 12, 144 }, 8, 8, false, {})
		assert.is_false(gadget:AllowCommand(7, 1, 3, UNLOAD_UNITS, { 100, 10, 100 }, { coded = 0 }, 42))
		assert.is_nil(getSearch())
		assert.same({}, orders)
		assert.matches("unable to determine LOS radius", errors[1])
	end)

	it("searches directly with empty blocking-map scans and reissues the resulting position", function()
		local gadget, orders, _, getSearch = loadGadget({ 128, 12, 144 }, 8, 12)
		local params = { 100, 10, 100, 5 }

		assert.is_false(gadget:AllowCommand(7, 1, 3, UNLOAD_UNIT, params, { coded = 0 }, 42))
		assert.same({ 3, 2, 100, 10, 100, 512, -8, 0 }, getSearch())
		assert.same({ { UNLOAD_UNIT, { 128, 12, 144, 5 } } }, orders)
	end)

	it("converts deprecated unload commands even when the position is unchanged", function()
		local gadget, orders, _, getSearch = loadGadget({ 100, 10, 100 }, 5, 3)

		assert.is_false(gadget:AllowCommand(7, 1, 3, UNLOAD_UNITS, { 100, 10, 100 }, { coded = 0 }, 42))
		assert.same({ 3, 2, 100, 10, 100, 512, -5, 0 }, getSearch())
		assert.same({ { UNLOAD_UNIT, { 100, 10, 100 } } }, orders)
	end)

	it("allows an unchanged unload command without reissuing it", function()
		local gadget, orders = loadGadget({ 100, 10, 100 }, 8, 8)

		assert.is_true(gadget:AllowCommand(7, 1, 3, UNLOAD_UNIT, { 100, 10, 100, 5 }, { coded = 0 }, 42))
		assert.same({}, orders)
	end)

	it("rejects a failed search without issuing an invalid command or wait stance", function()
		local gadget, orders, errors = loadGadget({ -1, 0, 0 }, 8, 8, true)

		assert.is_false(gadget:AllowCommand(7, 1, 3, UNLOAD_UNIT, { 100, 10, 100 }, { coded = 0 }, 42))
		assert.same({}, orders)
		assert.matches("no valid unload position", errors[1])
	end)

	it("replaces a visibly blocked destination while preserving passenger, options and later orders", function()
		local gadget, queue, _, teamChecks = loadMonitoringGadget({ 128, 12, 144 })
		gadget:GameFrame(7)
		assert.same({
			{ id = UNLOAD_UNIT, tag = 12, options = 32, params = { 128, 12, 144, 5 } },
			{ id = 99, tag = 11, options = 0, params = { 400, 0, 400 } },
		}, queue)
		assert.equal(2, teamChecks())
	end)

	it("removes a blocked command if no replacement exists", function()
		local gadget, queue = loadMonitoringGadget({ -1, 0, 0 })
		gadget:GameFrame(7)
		assert.equal(1, #queue)
		assert.equal(11, queue[1].tag)
	end)

	it("defers changes from the unload callback and ignores a replaced current command", function()
		local gadget, queue = loadMonitoringGadget({ 128, 12, 144 })
		assert.is_false(gadget:AllowUnitTransportUnload(7, 1, 3, 5, 1, 3, 100, 10, 100))
		assert.equal(10, queue[1].tag)
		queue[1].tag = 20
		gadget:GameFrame(1)
		assert.equal(20, queue[1].tag)
		assert.equal(11, queue[2].tag)
	end)

	it("replaces a blocked unload on the frame after the unload callback", function()
		local gadget, queue = loadMonitoringGadget({ 128, 12, 144 })
		assert.is_false(gadget:AllowUnitTransportUnload(7, 1, 3, 5, 1, 3, 100, 10, 100))
		assert.equal(10, queue[1].tag)
		gadget:GameFrame(1)
		assert.same({ 128, 12, 144, 5 }, queue[1].params)
		assert.equal(11, queue[2].tag)
	end)

	it("keeps the original order when insertion is rejected", function()
		local gadget, queue, errors = loadMonitoringGadget({ 128, 12, 144 }, true)
		gadget:GameFrame(7)
		assert.equal(10, queue[1].tag)
		assert.equal(11, queue[2].tag)
		assert.matches("unable to insert", errors[1])
	end)

	it("does not react to an unseen blocker until the physical unload check", function()
		local gadget, queue = loadMonitoringGadget({ 128, 12, 144 }, false, true)
		gadget:GameFrame(7)
		assert.equal(10, queue[1].tag)
		assert.is_false(gadget:AllowUnitTransportUnload(7, 1, 3, 5, 1, 3, 100, 10, 100))
		gadget:GameFrame(8)
		assert.same({ 128, 12, 144, 5 }, queue[1].params)
	end)

	it("removes the blocked command after an unsuccessful physical unload search", function()
		local gadget, queue = loadMonitoringGadget({ -1, 0, 0 })
		assert.is_false(gadget:AllowUnitTransportUnload(7, 1, 3, 5, 1, 3, 100, 10, 100))
		gadget:GameFrame(1)
		assert.equal(1, #queue)
		assert.equal(11, queue[1].tag)
	end)

	it("translates position-only and targeted engine orders to custom commands", function()
		local gadget, _, orders = loadScriptedGadget()
		assert.is_false(gadget:AllowCommand(7, 1, 3, UNLOAD_UNIT, { 100, 10, 100 }, { coded = 0 }, 42))
		assert.is_false(gadget:AllowCommand(7, 1, 3, UNLOAD_UNIT, { 100, 10, 100, 5 }, { coded = 0 }, 43))
		assert.same({ { CUSTOM_UNLOAD_ALL, { 100, 10, 100 } }, { CUSTOM_UNLOAD_UNIT, { 100, 10, 100, 5 } } }, orders)
	end)

	it("moves into range, unloads all eligible passengers and waits for animations", function()
		local gadget, queue, _, unloaded, requests, control = loadScriptedGadget()
		local cmd = queue[1]
		local used, finished = gadget:CommandFallback(7, 1, 3, cmd.id, cmd.params, {}, cmd.tag)
		assert.is_true(used)
		assert.is_false(finished)
		control.frame(1)
		gadget:GameFrame(1)
		control.frame(2)
		gadget:GameFrame(2)
		assert.same({}, unloaded)
		control.position(100, 20, 100)
		control.frame(3)
		gadget:GameFrame(3)
		assert.same({ { 5, 100, 10, 100 }, { 6, 100, 10, 100 } }, unloaded)
		assert.same({ true }, requests)
		control.frame(4)
		gadget:GameFrame(4)
		_, finished = gadget:CommandFallback(7, 1, 3, cmd.id, cmd.params, {}, cmd.tag)
		assert.is_false(finished)
		control.canLoad(1)
		control.frame(5)
		gadget:GameFrame(5)
		_, finished = gadget:CommandFallback(7, 1, 3, cmd.id, cmd.params, {}, cmd.tag)
		assert.is_true(finished)
	end)

	it("unloads only the requested passenger and stops when the command is canceled", function()
		local gadget, queue, _, unloaded, requests, control = loadScriptedGadget()
		queue[1] = { id = CUSTOM_UNLOAD_UNIT, tag = 10, params = { 100, 10, 100, 6 }, options = 0 }
		local cmd = queue[1]
		gadget:CommandFallback(7, 1, 3, cmd.id, cmd.params, {}, cmd.tag)
		control.frame(1)
		gadget:GameFrame(1)
		control.position(100, 20, 100)
		control.frame(2)
		gadget:GameFrame(2)
		assert.same({ { 6, 100, 10, 100 } }, unloaded)
		assert.same({ false }, requests)
		queue[1] = { id = 99, tag = 11, params = {}, options = 0 }
		control.frame(3)
		gadget:GameFrame(3)
		assert.equal(1, #unloaded)
	end)

	it("waits for loading before deciding an empty transport has nothing to unload", function()
		local gadget, queue, _, unloaded, _, control = loadScriptedGadget()
		control.passengers({})
		control.canUnload(0)
		control.position(100, 20, 100)
		local cmd = queue[1]
		gadget:CommandFallback(7, 1, 3, cmd.id, cmd.params, {}, cmd.tag)
		control.frame(1)
		gadget:GameFrame(1)
		control.frame(2)
		gadget:GameFrame(2)
		local _, finished = gadget:CommandFallback(7, 1, 3, cmd.id, cmd.params, {}, cmd.tag)
		assert.is_false(finished)
		control.passengers({ 5 })
		control.canUnload(1)
		control.frame(3)
		gadget:GameFrame(3)
		assert.same({ { 5, 100, 10, 100 } }, unloaded)
	end)

	it("does not start another unload while a previous unload animation is active", function()
		local gadget, queue, _, unloaded, _, control = loadScriptedGadget()
		control.position(100, 20, 100)
		control.canLoad(0)
		local cmd = queue[1]
		gadget:CommandFallback(7, 1, 3, cmd.id, cmd.params, {}, cmd.tag)
		control.frame(1)
		gadget:GameFrame(1)
		control.frame(2)
		gadget:GameFrame(2)
		assert.same({}, unloaded)
		control.canLoad(1)
		control.frame(3)
		gadget:GameFrame(3)
		assert.equal(2, #unloaded)
	end)

	it("replaces a blocked custom unload while preserving subsequent commands", function()
		local gadget, queue, _, unloaded, _, control = loadScriptedGadget()
		queue[2] = { id = 99, tag = 11, options = 0, params = { 400, 0, 400 } }
		local cmd = queue[1]
		gadget:CommandFallback(7, 1, 3, cmd.id, cmd.params, {}, cmd.tag)
		control.frame(1)
		gadget:GameFrame(1)
		control.blocked(true)
		control.frame(7)
		gadget:GameFrame(7)
		assert.equal(20, queue[1].tag)
		assert.same({ 128, 10, 100, 100, 10, 100 }, queue[1].params)
		assert.equal(11, queue[2].tag)
		assert.same({}, unloaded)
	end)

	it("keeps the original search center through repeated retargets for both unload commands", function()
		for _, command in ipairs({ CUSTOM_UNLOAD_ALL, CUSTOM_UNLOAD_UNIT }) do
			local gadget, queue, _, _, _, control = loadScriptedGadget()
			local initial = command == CUSTOM_UNLOAD_UNIT and { 100, 10, 100, 5 } or { 100, 10, 100 }
			queue[1] = { id = command, tag = 10, params = initial, options = 0 }
			local cmd = queue[1]
			gadget:CommandFallback(7, 1, 3, cmd.id, cmd.params, {}, cmd.tag)
			control.frame(1)
			gadget:GameFrame(1)
			control.blocked(true)
			control.frame(7)
			gadget:GameFrame(7)
			local first = command == CUSTOM_UNLOAD_UNIT and { 128, 10, 100, 5, 100, 10, 100 }
				or { 128, 10, 100, 100, 10, 100 }
			assert.same(first, queue[1].params)
			cmd = queue[1]
			gadget:CommandFallback(7, 1, 3, cmd.id, cmd.params, {}, cmd.tag)
			control.blockedX(128)
			control.searchX(160)
			control.frame(8)
			gadget:GameFrame(8)
			control.frame(9)
			gadget:GameFrame(9)
			assert.same({ 128, 10, 100 }, control.moveGoals[#control.moveGoals])
			control.frame(37)
			gadget:GameFrame(37)
			local second = command == CUSTOM_UNLOAD_UNIT and { 160, 10, 100, 5, 100, 10, 100 }
				or { 160, 10, 100, 100, 10, 100 }
			assert.same(second, queue[1].params)
			assert.same({ { 100, 10, 100 }, { 100, 10, 100 } }, control.searches)
		end
	end)

	it("uses the original search center when the current destination is physically blocked", function()
		local gadget, queue, _, _, _, control = loadScriptedGadget()
		queue[1].params = { 128, 10, 100, 100, 10, 100 }
		local cmd = queue[1]
		gadget:CommandFallback(7, 1, 3, cmd.id, cmd.params, {}, cmd.tag)
		control.position(128, 20, 100)
		control.blocked(true)
		control.blockedX(128)
		control.searchX(160)
		control.frame(1)
		gadget:GameFrame(1)
		control.frame(2)
		gadget:GameFrame(2)
		assert.same({ { 100, 10, 100 } }, control.searches)
		assert.same({ 160, 10, 100, 100, 10, 100 }, queue[1].params)
	end)

	it("caps both visible and physical retarget searches using current LOS", function()
		for _, physical in ipairs({ false, true }) do
			local gadget, queue, _, _, _, control = loadScriptedGadget()
			local cmd = queue[1]
			gadget:CommandFallback(7, 1, 3, cmd.id, cmd.params, {}, cmd.tag)
			control.blocked(true)
			control.los(300)
			if physical then
				control.position(100, 20, 100)
			end
			control.frame(1)
			gadget:GameFrame(1)
			local frame = physical and 2 or 7
			control.frame(frame)
			gadget:GameFrame(frame)
			assert.same({ 140 }, control.radii)
			assert.same({ 128, 10, 100, 100, 10, 100 }, queue[1].params)
		end
	end)

	it("removes a blocked unload instead of searching beyond insufficient LOS", function()
		local gadget, queue, _, _, _, control = loadScriptedGadget()
		local cmd = queue[1]
		gadget:CommandFallback(7, 1, 3, cmd.id, cmd.params, {}, cmd.tag)
		control.blocked(true)
		control.los(175)
		control.frame(1)
		gadget:GameFrame(1)
		control.frame(7)
		gadget:GameFrame(7)
		assert.same({}, control.radii)
		assert.is_nil(queue[1])
	end)

	describe("transport unload targets", function()
		it("filters land passengers underwater only for explicit unload-all commands", function()
			local env = SpecEnv.new({
				gadget = {},
				gadgetHandler = {
					IsSyncedCode = function()
						return true
					end,
				},
				GG = {},
				UnitDefs = {
					{ customParams = {}, modCategories = {} },
					{ customParams = {}, modCategories = { canbeuw = true } },
				},
				Spring = {
					GetModOptions = function()
						return {}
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

	it("removes a custom unload when no replacement can be found", function()
		local gadget, queue, _, _, _, control = loadScriptedGadget()
		queue[2] = { id = 99, tag = 11, options = 0, params = {} }
		local cmd = queue[1]
		gadget:CommandFallback(7, 1, 3, cmd.id, cmd.params, {}, cmd.tag)
		control.frame(1)
		gadget:GameFrame(1)
		control.blocked(true)
		control.searchX(-1)
		control.frame(7)
		gadget:GameFrame(7)
		assert.equal(11, queue[1].tag)
	end)
end)
