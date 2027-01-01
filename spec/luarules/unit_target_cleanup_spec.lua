local function loadTargetGadget(unitTeams, areaTargets, allied)
	local currentCommand
	local target
	local rules = {}
	local events = {}
	local checks = {}
	local deadTargets = {}
	local crashingTargets = {}
	local losStates = {}
	local canTarget = function(_targetID)
		return true
	end
	local allowTarget = function(_unitID, _targetID)
		return true
	end
	local env = {
		gadget = {},
		GG = { Crashing = crashingTargets },
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
		},
		CMD = {
			STOP = 0,
			ATTACK = 20,
			FIGHT = 16,
			GUARD = 25,
			WAIT = 5,
			MANUALFIRE = 105,
			AREA_ATTACK = 21,
			OPT_INTERNAL = 8,
			FIRESTATE_RETURNFIRE = 1,
		},
		GameCMD = {
			UNIT_SET_TARGET = 1001,
			UNIT_SET_TARGET_NO_GROUND = 1002,
			UNIT_CANCEL_TARGET = 1003,
			UNIT_SET_TARGET_RECTANGLE = 1004,
			UNIT_SET_TARGETS = 1005,
			ATTACK_TARGETS = 1006,
			AREA_ATTACK_GROUND = 1007,
		},
		CMDTYPE = { ICON = 0, ICON_UNIT_OR_AREA = 1 },
		Game = {
			gameSpeed = 30,
			Commands = {
				IsEnqueuedFirst = function()
					return true
				end,
			},
		},
		UnitDefs = {
			{
				canAttack = true,
				maxWeaponRange = 1000,
				speed = 30,
				customParams = {},
				weapons = { { weaponDef = 1, slavedTo = 0 } },
			},
		},
		WeaponDefs = { { type = "Cannon", range = 1000, customParams = {} } },
		Spring = {
			InsertUnitCmdDesc = function() end,
			GetUnitsInCylinder = function()
				return areaTargets or {}
			end,
			ValidUnitID = function()
				return true
			end,
			GetUnitDefID = function()
				return 1
			end,
			GetUnitTeam = function(unitID)
				return unitTeams and unitTeams[unitID] or (unitID == 1 and 1 or 2)
			end,
			GetUnitAllyTeam = function(unitID)
				return unitTeams and unitTeams[unitID] or (unitID == 1 and 1 or 2)
			end,
			AreTeamsAllied = function(a, b)
				return a == b or (allied and allied(a, b))
			end,
			GetUnitIsDead = function(unitID)
				return deadTargets[unitID] or false
			end,
			GetUnitLosState = function(unitID)
				return losStates[unitID] or 3
			end,
			GetUnitMoveTypeData = function()
				error("target selection must not allocate movement data")
			end,
			GetUnitWeaponTryTarget = function(_, _, targetID)
				checks[#checks + 1] = targetID
				return canTarget(targetID)
			end,
			GetGroundHeight = function()
				return 0
			end,
			GetUnitWeaponTestRange = function()
				return true
			end,
			GetUnitWeaponHaveFreeLineOfFire = function()
				return true
			end,
			GetUnitWeaponTestTarget = function(unitID, _, targetID)
				return allowTarget(unitID, targetID)
			end,
			GetUnitCurrentCommand = function(_, index)
				if currentCommand and (not index or index == 1) then
					return unpack(currentCommand)
				end
			end,
			GetUnitStates = function()
				return 2
			end,
			SetUnitTarget = function(_, newTarget)
				target = newTarget
			end,
			SetUnitRulesParam = function(_, key, value)
				rules[key] = value
			end,
		},
		VFS = {
			Include = function(path)
				return dofile(path)
			end,
		},
		SendToUnsynced = function(...)
			events[#events + 1] = { ... }
		end,
		CallAsTeam = function(_, fn, ...)
			return fn(...)
		end,
	}
	env.math = setmetatable({
		bit_and = function(a, b)
			return a % (b * 2) >= b and b or 0
		end,
		clamp = function(value, low, high)
			return math.max(low, math.min(value, high))
		end,
	}, { __index = math })
	env.table = setmetatable({
		ensureTable = function(parent, key)
			parent[key] = parent[key] or {}
			return parent[key]
		end,
		map = function(values, fn)
			local result = {}
			for k, v in pairs(values) do
				local value, key = fn(v, k)
				result[key] = value
			end
			return result
		end,
	}, { __index = table })
	setmetatable(env, { __index = _G })
	local chunk = assert(loadfile("luarules/gadgets/unit_target_on_the_move.lua"))
	setfenv(chunk, env)
	chunk()
	return {
		env = env,
		checks = checks,
		deadTargets = deadTargets,
		crashingTargets = crashingTargets,
		losStates = losStates,
		canTarget = function(fn)
			canTarget = fn
		end,
		allowTarget = function(fn)
			allowTarget = fn
		end,
		update = function(frame)
			for i = #checks, 1, -1 do
				checks[i] = nil
			end
			env.gadget:GameFrame(frame)
		end,
		rules = rules,
		events = events,
		command = function(id, targetID)
			currentCommand = id and { id, 0, 99, targetID }
		end,
		target = function()
			return target
		end,
		set = function(targetID, append)
			env.gadget:AllowCommand(
				1,
				1,
				1,
				env.GameCMD.UNIT_SET_TARGET,
				type(targetID) == "table" and targetID or { targetID },
				{ shift = append, coded = 0 },
				1,
				1
			)
		end,
	}
end

describe("Set Target invalid-target cleanup", function()
	it("retains all individually appended targets", function()
		local g = loadTargetGadget()
		for targetID = 10, 149 do
			g.set(targetID, true)
		end
		local targets = g.env.GG.GetUnitTargetList(1)
		assert.are.equal(140, #targets)
		assert.are.equal(10, targets[1].target)
		assert.are.equal(149, targets[140].target)
	end)

	it("retains all targets from compact Set Target commands", function()
		local g = loadTargetGadget()
		local targets = {}
		for targetID = 10, 149 do
			targets[#targets + 1] = targetID
		end
		g.env.gadget:AllowCommand(1, 1, 1, g.env.GameCMD.UNIT_SET_TARGETS, targets, { coded = 0 }, 1, 1)
		assert.are.equal(140, #g.env.GG.GetUnitTargetList(1))
	end)

	it("retains all targets from shifted area commands", function()
		local areaTargets = {}
		for targetID = 20, 149 do
			areaTargets[#areaTargets + 1] = targetID
		end
		local g = loadTargetGadget(nil, areaTargets)
		g.set(10)
		g.set({ 100, 0, 100, 100 }, true)
		local targets = g.env.GG.GetUnitTargetList(1)
		assert.are.equal(131, #targets)
		assert.are.equal(10, targets[1].target)
		assert.are.equal(149, targets[131].target)
	end)

	it("inherits a builder's entire compact target list", function()
		local g = loadTargetGadget({ [2] = 1 })
		local targets = {}
		for targetID = 10, 149 do
			targets[#targets + 1] = targetID
		end
		g.env.gadget:AllowCommand(1, 1, 1, g.env.GameCMD.UNIT_SET_TARGETS, targets, { coded = 0 }, 1, 1)
		g.env.gadget:UnitCreated(2, 1, 1, 1)
		assert.are.equal(140, #g.env.GG.GetUnitTargetList(2))
	end)

	it("inherits the current builder list and detaches only on the next edit", function()
		local g = loadTargetGadget({ [2] = 1, [3] = 1 })
		local gg = g.env.GG
		g.set(10)
		g.set(20, true)
		g.env.gadget:UnitCreated(2, 1, 1, 1)
		g.set(30, true)
		g.env.gadget:UnitCreated(3, 1, 1, 1)
		assert.equal(2, #gg.GetUnitTargetList(2))
		assert.equal(30, gg.GetUnitTargetList(3)[3].target)
		assert.equal(gg.GetUnitTargetListID(1), gg.GetUnitTargetListID(3))
		assert.is_nil(gg.GetUnitTargetList(1).sharedList)
	end)

	it("preserves unseen expiry when an area command appends several targets", function()
		local g = loadTargetGadget(nil, { 30, 40 })
		g.set(10)
		g.set(20, true)
		g.losStates[10] = 0
		g.canTarget(function(targetID)
			return targetID ~= 10
		end)
		g.update(15)
		g.set({ 100, 0, 100, 100 }, true)
		g.update(30)
		g.update(45)
		assert.are.equal(4, #g.env.GG.GetUnitTargetList(1))
		g.update(60)
		local targets = g.env.GG.GetUnitTargetList(1)
		assert.are.equal(3, #targets)
		assert.are.equal(20, targets[1].target)
	end)

	it("preserves unseen expiry when a single append detaches a shared list", function()
		local g = loadTargetGadget({ [2] = 1 })
		for unitID = 1, 2 do
			g.env.gadget:AllowCommand(unitID, 1, 1, g.env.GameCMD.UNIT_SET_TARGETS, { 10, 20 }, { coded = 0 }, 1, 1)
		end
		assert.are.equal(g.env.GG.GetUnitTargetListID(1), g.env.GG.GetUnitTargetListID(2))
		g.losStates[10] = 0
		g.canTarget(function(targetID)
			return targetID ~= 10
		end)
		g.update(15)
		g.set(30, true)
		g.update(30)
		g.update(45)
		g.update(60)
		assert.are.equal(2, #g.env.GG.GetUnitTargetList(1))
		assert.are.equal(20, g.env.GG.GetUnitTargetList(1)[1].target)
		assert.are.equal(1, #g.env.GG.GetUnitTargetList(2))
		assert.are.equal(20, g.env.GG.GetUnitTargetList(2)[1].target)
	end)

	for _, kind in ipairs({ "dead", "crashing" }) do
		it("skips a " .. kind .. " active target on the next selection update", function()
			local g = loadTargetGadget()
			g.set(10)
			g.set(20, true)
			assert.are.equal(10, g.target())
			g[kind == "dead" and "deadTargets" or "crashingTargets"][10] = true
			-- TryTarget deliberately still succeeds: crashing aircraft can remain targetable.
			g.update(1)
			assert.are.equal(20, g.target())
			assert.same({ 20 }, g.checks)
			assert.are.equal(1, #g.env.GG.GetUnitTargetList(1))
		end)

		it("rejects a new " .. kind .. " target", function()
			local g = loadTargetGadget()
			g[kind == "dead" and "deadTargets" or "crashingTargets"][10] = true
			g.set(10)
			assert.is_nil(g.target())
			assert.is_nil(g.env.GG.GetUnitTargetList(1))
		end)

		it("cleans up a " .. kind .. " target while Set Target is paused", function()
			local g = loadTargetGadget()
			g.set(10)
			g.command(g.env.CMD.WAIT)
			g.update(15)
			assert.are.equal(1, g.rules.hasPriorityTarget)
			g[kind == "dead" and "deadTargets" or "crashingTargets"][10] = true
			g.update(30)
			assert.is_nil(g.rules.hasPriorityTarget)
		end)
	end

	it("keeps an unseen target's expiry when other entries die during selection", function()
		local g = loadTargetGadget()
		g.set(10)
		g.set(20, true)
		g.set(30, true)
		g.set(40, true)
		g.losStates[20] = 0
		g.canTarget(function(targetID)
			return targetID ~= 20
		end)
		g.update(15)
		g.deadTargets[10] = true
		g.update(16)
		g.update(30)
		g.deadTargets[30] = true
		g.update(31)
		g.update(45)
		assert.are.equal(2, #g.env.GG.GetUnitTargetList(1))
		g.update(60)
		assert.are.equal(1, #g.env.GG.GetUnitTargetList(1))
		assert.are.equal(40, g.env.GG.GetUnitTargetList(1)[1].target)
		g.losStates[20] = 3
		g.canTarget(function()
			return true
		end)
		g.update(61)
		assert.are.equal(40, g.target())
	end)

	it("does not shorten grace while both the source and reduced lists remain active", function()
		local g = loadTargetGadget({ [2] = 1 })
		for unitID = 1, 2 do
			g.env.gadget:AllowCommand(unitID, 1, 1, g.env.GameCMD.UNIT_SET_TARGETS, { 10, 20, 30 }, { coded = 0 }, 1, 1)
		end
		g.losStates[20] = 0
		g.canTarget(function(targetID)
			return targetID ~= 20
		end)
		g.update(15)
		g.env.gadget:AllowCommand(1, 1, 1, g.env.GameCMD.UNIT_CANCEL_TARGET, { 10 }, { coded = 0 }, 1, 1)
		g.update(30)
		g.update(45)
		assert.are.equal(2, #g.env.GG.GetUnitTargetList(1))
		assert.are.equal(3, #g.env.GG.GetUnitTargetList(2))
		g.update(60)
		assert.are.equal(1, #g.env.GG.GetUnitTargetList(1))
		assert.are.equal(2, #g.env.GG.GetUnitTargetList(2))
	end)

	it("clears the assignment when its last target starts crashing", function()
		local g = loadTargetGadget()
		g.set(10)
		g.crashingTargets[10] = true
		g.update(1)
		assert.is_nil(g.target())
		assert.is_nil(g.env.GG.GetUnitTargetList(1))
	end)
end)

local function loadTargetDrawing(synced, fullview)
	local actions, icons = {}, {}
	local function noop() end
	local env = setmetatable({
		gadget = {},
		GG = {},
		GameCMD = synced.env.GameCMD,
		CMD = synced.env.CMD,
		GL = { LINE_BITS = 1, LINE_STRIP = 2, LINES = 3 },
		gl = setmetatable({
			BeginEnd = function(_, fn, ...)
				fn(...)
			end,
		}, {
			__index = function()
				return noop
			end,
		}),
		gadgetHandler = {
			IsSyncedCode = function()
				return false
			end,
			AddChatAction = noop,
			AddSyncAction = function(_, name, fn)
				actions[name] = fn
			end,
		},
		Spring = setmetatable({
			GetLocalAllyTeamID = function()
				return 1
			end,
			GetLocalTeamID = function()
				return 1
			end,
			GetSpectatingState = function()
				return fullview, fullview
			end,
			GetUnitAllyTeam = function()
				return 1
			end,
			GetUnitTeam = function()
				return 1
			end,
			IsUnitSelected = function()
				return true
			end,
			ValidUnitID = function()
				return true
			end,
			GetUnitPosition = function(id)
				return id, 0, 0, id, 0, 0
			end,
			GetUnitWeaponTarget = function()
				return 1, true, 10
			end,
			AddWorldIcon = function(_, x)
				icons[x] = true
			end,
		}, {
			__index = function()
				return noop
			end,
		}),
		CallAsTeam = function(_, fn, ...)
			return fn(...)
		end,
	}, { __index = _G })
	local chunk = assert(loadfile("luarules/gadgets/unit_target_on_the_move.lua"))
	setfenv(chunk, env)
	chunk()
	env.gadget:Initialize()
	local nextEvent = 1
	return function()
		for i = nextEvent, #synced.events do
			local event = synced.events[i]
			if actions[event[1]] then
				actions[event[1]](unpack(event))
			end
		end
		nextEvent = #synced.events + 1
		icons = {}
		env.gadget:DrawWorld()
		return icons
	end,
		env.GG
end

describe("Set Target drawing while shared-list removal is pending", function()
	for _, fullview in ipairs({ false, true }) do
		for _, kind in ipairs({ "dead", "crashing" }) do
			it("hides a " .. kind .. " queued target with fullview=" .. tostring(fullview), function()
				local g = loadTargetGadget()
				local draw = loadTargetDrawing(g, fullview)
				g.set(10)
				g.set(20, true)
				g.update(1)
				assert.is_true(draw()[20])
				g[kind == "dead" and "deadTargets" or "crashingTargets"][20] = true
				g.update(2)
				assert.are.equal(1, #g.env.GG.GetUnitTargetList(1))
				local icons = draw()
				assert.is_true(icons[10])
				assert.is_nil(icons[20])
			end)
		end
	end

	it("keeps unseen live targets visible to fullview, then hides them when they crash", function()
		local g = loadTargetGadget()
		local playerDraw, spectatorDraw = loadTargetDrawing(g, false), loadTargetDrawing(g, true)
		g.set(10)
		g.set(20, true)
		g.losStates[20] = 0
		g.update(1)
		assert.is_nil(playerDraw()[20])
		assert.is_true(spectatorDraw()[20])
		g.crashingTargets[20] = true
		g.update(2)
		assert.is_nil(spectatorDraw()[20])
	end)
end)

-- Load the real controller alongside the targeting gadget, sharing only GG.
local function loadCrashController(shared)
	local destroyed = {}
	local controller
	local spring = setmetatable({
		GetUnitHealth = function()
			return 100
		end,
		GetGameFrame = function()
			return 10
		end,
		GetUnitMoveTypeData = function()
			return {}
		end,
		MoveCtrl = {},
		DestroyUnit = function(id)
			destroyed[#destroyed + 1] = id
			controller:UnitDestroyed(id)
		end,
	}, {
		__index = function()
			return function() end
		end,
	})
	shared.UnitAttributes = {
		SetUnitAttribute = function() end,
		SetUnitModifier = function() end,
	}
	local env = setmetatable({
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
		},
		GG = shared,
		Spring = spring,
		COB = { CRASHING = 1 },
		CMD = { STOP = 0 },
		WeaponDefNames = { commanderexplosion = { id = 99 } },
		UnitDefs = { { id = 1, canFly = true, buildSpeed = 0, customParams = {}, weapons = {} } },
		SendToUnsynced = function() end,
	}, { __index = _G })
	local chunk = assert(loadfile("luarules/gadgets/unit_crashing_aircraft.lua"))
	setfenv(chunk, env)
	chunk()
	controller = env.gadget
	return controller, destroyed
end

describe("Shared crashing membership", function()
	it("publishes controller damage to an already loaded target consumer", function()
		local g = loadTargetGadget()
		g.set(10)
		g.set(20, true)
		local shared = g.env.GG.Crashing
		local controller = loadCrashController(g.env.GG)
		assert.is_true(shared == g.env.GG.Crashing)
		controller:UnitPreDamaged(10, 1, 2, 101, false, 1)
		assert.are.equal(460, shared[10])
		g.update(1)
		assert.are.equal(20, g.target())
		controller:UnitDestroyed(10)
		assert.is_nil(shared[10])
		-- Reusing the ID for a live unit must not retain crashing membership.
		g.set(10)
		assert.are.equal(10, g.env.GG.GetUnitTargetList(1)[1].target)
	end)

	it("lets later consumers acquire the same table and preserves deadlines on reload", function()
		local shared = {}
		local controller = loadCrashController(shared)
		controller:UnitPreDamaged(10, 1, 2, 101, false, 1)
		local membership = table.ensureTable(shared, "Crashing")
		assert.are.equal(460, membership[10])
		local reloaded, destroyed = loadCrashController(shared)
		assert.is_true(membership == shared.Crashing)
		reloaded:GameFrame(485)
		assert.same({ 10 }, destroyed)
		assert.is_nil(membership[10])
	end)

	it("does not publish nonlethal, paralyzing or excluded damage", function()
		local shared = {}
		local controller = loadCrashController(shared)
		controller:UnitPreDamaged(10, 1, 2, 50, false, 1)
		controller:UnitPreDamaged(11, 1, 2, 101, true, 1)
		controller:UnitPreDamaged(12, 1, 2, 101, false, 99)
		assert.same({}, shared.Crashing)
	end)
end)

describe("Set Target review regressions", function()
	local function order(g, targets, options, unitID)
		g.env.gadget:AllowCommand(
			unitID or 1,
			1,
			1,
			g.env.GameCMD.UNIT_SET_TARGETS,
			targets,
			options or { coded = 0 },
			1,
			1
		)
	end
	local function ids(first, last)
		local result = {}
		for id = first, last do
			result[#result + 1] = id
		end
		return result
	end
	for _, finishTransfer in ipairs({ false, true }) do
		it(
			"releases unsynced lists after " .. (finishTransfer and "complete" or "partial") .. " transmission",
			function()
				local teams = {}
				for unitID = 1, 17 do
					teams[unitID] = 1
				end
				local g = loadTargetGadget(teams)
				-- Mixed lengths cross the 8192-entry budget inside a list, regardless
				-- of iteration order. Each unit owns a distinct shared list.
				for unitID = 1, 17 do
					local first = 1000 + unitID * 600
					order(g, ids(first, first + (unitID == 17 and 511 or 499)), nil, unitID)
				end
				g.update(1)
				local started, complete = {}, {}
				for _, event in ipairs(g.events) do
					if event[1] == "targetListShared" then
						if event[6] then
							started[event[2]] = true
						else
							complete[event[2]] = true
						end
					end
				end
				local partialID
				for listID in pairs(started) do
					if not complete[listID] then
						assert.is_nil(partialID)
						partialID = listID
					end
				end
				assert.is_not_nil(partialID)
				for _, event in ipairs(g.events) do
					if event[1] == "targetListReference" then
						assert.is_not.equal(partialID, event[3])
					end
				end
				if finishTransfer then
					g.update(2)
				end
				local firstReleaseEvent = #g.events + 1
				for unitID = 1, 17 do
					g.env.gadget:UnitDestroyed(unitID, 1, 1)
				end
				for frame = 3, 7 do
					g.update(frame)
				end
				local released = {}
				for index = firstReleaseEvent, #g.events do
					local event = g.events[index]
					if event[1] == "targetListRelease" then
						assert.is_nil(released[event[2]])
						released[event[2]] = true
					end
					assert.is_not.equal("targetListShared", event[1])
				end
				assert.same(started, released)
			end
		)
	end
	it("caps replacement lists at 512 distinct targets", function()
		local g = loadTargetGadget()
		local targets = ids(10, 609)
		table.insert(targets, 1, 10)
		order(g, targets)
		local list = g.env.GG.GetUnitTargetList(1)
		assert.equal(512, #list)
		assert.equal(10, list[1].target)
		assert.equal(521, list[512].target)
	end)
	it("caps repeated single appends and compact appends consistently", function()
		for _, compact in ipairs({ false, true }) do
			local g = loadTargetGadget()
			order(g, ids(10, 509))
			if compact then
				order(g, ids(500, 609), { shift = true })
			else
				for id = 500, 609 do
					g.set(id, true)
				end
			end
			local list = g.env.GG.GetUnitTargetList(1)
			assert.equal(512, #list)
			assert.equal(521, list[512].target)
		end
	end)
	it("hides the unsynced index while a manual attack takes precedence", function()
		local g = loadTargetGadget()
		local draw, mirror = loadTargetDrawing(g, true)
		order(g, { 10, 20 })
		g.command(g.env.CMD.ATTACK, 30)
		g.update(15)
		draw()
		assert.is_nil(mirror.getUnitTargetIndex(1))
		assert.equal(2, #mirror.getUnitTargetList(1))
		g.command(nil)
		g.update(30)
		draw()
		assert.equal(1, mirror.getUnitTargetIndex(1))
	end)

	for _, count in ipairs({ 129, 255, 256, 257, 512 }) do
		it("retains the engaged target at index " .. count .. " during competing writes", function()
			local g = loadTargetGadget()
			local draw, mirror = loadTargetDrawing(g, true)
			g.canTarget(function(target)
				return target == 900
			end)
			order(g, { 900 })
			g.update(1)
			draw()
			order(g, ids(10, count + 8), { meta = true })
			for frame = 2, 8 do
				g.env.Spring.SetUnitTarget(1, 999)
				g.update(frame)
				assert.equal(900, g.target())
				assert.equal(count, g.env.GG.GetUnitTargetIndex(1))
				assert.is_true(#g.checks <= 128)
			end
			draw()
			local list = mirror.getUnitTargetList(1)
			assert.equal(count, #list)
			for index = 1, count - 1 do
				assert.equal(9 + index, list[index].target)
			end
			assert.equal(count, mirror.getUnitTargetIndex(1))
			assert.equal(900, list[count].target)
		end)
	end

	it("keeps the original expiry of unseen targets behind a prepend", function()
		local g = loadTargetGadget()
		order(g, { 10, 20 })
		g.losStates[20] = 0
		g.update(15)
		order(g, { 30 }, { meta = true })
		g.update(30)
		g.update(60)
		local list = g.env.GG.GetUnitTargetList(1)
		assert.equal(2, #list)
		assert.equal(30, list[1].target)
		assert.equal(10, list[2].target)
	end)

	it("does not reuse a prepend result after its only owner has extended it", function()
		local g = loadTargetGadget({ [2] = 1 })
		for unitID = 1, 2 do
			order(g, { 10, 20 }, nil, unitID)
		end
		order(g, { 30 }, { meta = true })
		g.set(40, true)
		order(g, { 30 }, { meta = true }, 2)
		local gg = g.env.GG
		assert.equal(4, #gg.GetUnitTargetList(1))
		assert.equal(3, #gg.GetUnitTargetList(2))
		assert.equal(2, gg.GetUnitTargetIndex(2))
	end)

	it("retains a ground target when a different owner already has the resulting list", function()
		local g = loadTargetGadget({ [2] = 1 })
		local gg = g.env.GG
		order(g, { 10 })
		order(g, { 10 }, nil, 2)
		g.env.gadget:AllowCommand(2, 1, 1, g.env.GameCMD.UNIT_SET_TARGET, { 100, 0, 100 }, { shift = true }, 1, 1)
		g.update(1)
		g.set({ 100, 0, 100 })
		order(g, { 10 }, { meta = true })
		assert.equal(gg.GetUnitTargetListID(2), gg.GetUnitTargetListID(1))
		assert.equal(2, gg.GetUnitTargetIndex(1))
		assert.same({ 100, 0, 100 }, gg.GetUnitTarget(1))
	end)

	it("shares a prepend without changing the order used by a later replacement", function()
		local g = loadTargetGadget({ [2] = 1, [3] = 1 })
		local gg = g.env.GG
		for unitID = 1, 2 do
			order(g, { 10, 20, 30 }, nil, unitID)
		end
		for unitID = 1, 2 do
			order(g, { 20, 40 }, { meta = true, ctrl = true }, unitID)
		end
		order(g, { 20, 40 }, { ctrl = true }, 3)
		assert.equal(gg.GetUnitTargetListID(1), gg.GetUnitTargetListID(2))
		assert.equal(2, #gg.GetUnitTargetList(3))
		local list = gg.GetUnitTargetList(1)
		assert.equal(4, #list)
		assert.is_true(list[1].ignoreStop)
		assert.equal(10, list[3].target)
		assert.equal(30, list[4].target)
		assert.equal(3, gg.GetUnitTargetIndex(1))
	end)

	it("gives prepended targets priority within the same 512 entry limit", function()
		local g = loadTargetGadget()
		order(g, ids(1000, 1511))
		order(g, ids(10, 29), { meta = true })
		local list = g.env.GG.GetUnitTargetList(1)
		assert.equal(512, #list)
		assert.equal(10, list[1].target)
		assert.equal(29, list[20].target)
		assert.equal(1000, list[21].target)
		assert.equal(1491, list[512].target)
	end)
	it("caps area orders using the same list limit", function()
		local g = loadTargetGadget(nil, ids(10, 609))
		g.set({ 100, 0, 100, 100 })
		assert.equal(512, #g.env.GG.GetUnitTargetList(1))
	end)
	-- Replacing a list keeps the active target until the next update, so the
	-- current index no longer says which entry is being shot at.
	local function targetIDWrites(g)
		local writes = {}
		g.rules.unitTargetID = nil
		setmetatable(g.rules, {
			__newindex = function(_, key, value)
				if key == "unitTargetID" then
					writes[#writes + 1] = value or "none"
				else
					rawset(g.rules, key, value)
				end
			end,
		})
		return writes
	end
	it("releases an active target that dies after its list was replaced", function()
		local g = loadTargetGadget()
		order(g, { 10, 20 })
		assert.are.equal(10, g.target())
		order(g, { 20, 10 })
		assert.are.equal(10, g.target())
		local writes = targetIDWrites(g)
		g.deadTargets[10] = true
		g.update(15)
		assert.same({ "none", 20 }, writes)
		assert.are.equal(20, g.target())
	end)
	it("keeps the active target when another entry of a replaced list dies", function()
		local g = loadTargetGadget()
		order(g, { 10, 20 })
		order(g, { 20, 10 })
		local writes = targetIDWrites(g)
		g.deadTargets[20] = true
		g.update(15)
		assert.same({}, writes)
		assert.are.equal(10, g.target())
		assert.are.equal(1, #g.env.GG.GetUnitTargetList(1))
	end)
	it("shares identical lists produced by individual appends", function()
		local g = loadTargetGadget({ [2] = 1 })
		order(g, { 10 }, nil, 1)
		order(g, { 10 }, nil, 2)
		for unitID = 1, 2 do
			g.env.gadget:AllowCommand(unitID, 1, 1, g.env.GameCMD.UNIT_SET_TARGET, { 11 }, { shift = true }, 1, 1)
		end
		assert.equal(g.env.GG.GetUnitTargetListID(1), g.env.GG.GetUnitTargetListID(2))
	end)
	it("does not resend unchanged active indices or rewrite their rules parameter", function()
		local g = loadTargetGadget()
		g.set(10)
		g.update(1)
		local writes = 0
		g.env.Spring.SetUnitTarget(1, 99)
		-- The gadget caches Spring functions, so observe the rules table writes.
		g.rules.unitTargetID = nil
		setmetatable(g.rules, {
			__newindex = function(t, key, value)
				if key == "unitTargetID" then
					writes = writes + 1
				end
				rawset(t, key, value)
			end,
		})
		local first = #g.events + 1
		for frame = 2, 20 do
			g.update(frame)
		end
		assert.equal(10, g.target())
		assert.equal(0, writes)
		for index = first, #g.events do
			assert.are_not.equal("targetIndex", g.events[index][1])
		end
	end)
	it("retains third-party and ground targets when alliances change", function()
		local allied = false
		local g = loadTargetGadget({ [1] = 1, [2] = 1, [10] = 2, [20] = 3 }, nil, function(a, b)
			return allied and a == 2 and b == 1
		end)
		order(g, { 10, 20 }, nil, 1)
		order(g, { 10, 20 }, nil, 2)
		for unitID = 1, 2 do
			g.env.gadget:AllowCommand(
				unitID,
				1,
				1,
				g.env.GameCMD.UNIT_SET_TARGET,
				{ 100, 0, 100 },
				{ shift = true },
				1,
				1
			)
		end
		allied = true
		g.env.GG.ClearTargetListsForAllianceChange(1, 2)
		for unitID = 1, 2 do
			local list = g.env.GG.GetUnitTargetList(unitID)
			assert.equal(2, #list)
			assert.equal(20, list[1].target)
			assert.same({ 100, 0, 100 }, list[2].target)
		end
		assert.equal(g.env.GG.GetUnitTargetListID(1), g.env.GG.GetUnitTargetListID(2))
		allied = false
		g.env.GG.ClearTargetListsForAllianceChange(1, 2)
		assert.equal(20, g.env.GG.GetUnitTargetList(1)[1].target)
	end)

	it("asks every unit which explicit targets its weapons accept", function()
		-- Units 1 to 3 share a team and a unit type; unit 2 stands in for a submerged one.
		local g = loadTargetGadget({ [2] = 1, [3] = 1 })
		g.allowTarget(function(unitID, targetID)
			return unitID ~= 2 or targetID == 30
		end)
		for unitID = 1, 3 do
			g.env.gadget:AllowCommand(unitID, 1, 1, g.env.GameCMD.UNIT_SET_TARGETS, { 10, 20, 30 }, { coded = 0 }, 1, 1)
		end
		assert.equal(3, #g.env.GG.GetUnitTargetList(1))
		assert.equal(1, #g.env.GG.GetUnitTargetList(2))
		assert.equal(30, g.env.GG.GetUnitTargetList(2)[1].target)
		assert.equal(g.env.GG.GetUnitTargetListID(1), g.env.GG.GetUnitTargetListID(3))
		assert.is_not.equal(g.env.GG.GetUnitTargetListID(1), g.env.GG.GetUnitTargetListID(2))
	end)

	it("asks every unit which area targets its weapons accept", function()
		local g = loadTargetGadget({ [2] = 1 }, { 10, 20, 30 })
		g.allowTarget(function(unitID, targetID)
			return unitID ~= 2 or targetID == 30
		end)
		for unitID = 1, 2 do
			g.env.gadget:AllowCommand(
				unitID,
				1,
				1,
				g.env.GameCMD.UNIT_SET_TARGET,
				{ 100, 0, 100, 100 },
				{ coded = 0 },
				1,
				1
			)
		end
		assert.equal(3, #g.env.GG.GetUnitTargetList(1))
		assert.equal(1, #g.env.GG.GetUnitTargetList(2))
	end)

	it("leaves a unit without a list when it accepts none of the explicit targets", function()
		local g = loadTargetGadget({ [2] = 1 })
		g.allowTarget(function(unitID)
			return unitID ~= 2
		end)
		for unitID = 1, 2 do
			g.env.gadget:AllowCommand(unitID, 1, 1, g.env.GameCMD.UNIT_SET_TARGETS, { 10, 20 }, { coded = 0 }, 1, 1)
		end
		assert.equal(2, #g.env.GG.GetUnitTargetList(1))
		assert.is_nil(g.env.GG.GetUnitTargetList(2))
	end)

	it("extends a list with a single owner instead of replacing it", function()
		local g = loadTargetGadget()
		g.set(10)
		g.update(1)
		local listID = g.env.GG.GetUnitTargetListID(1)
		for i = #g.events, 1, -1 do
			g.events[i] = nil
		end
		for targetID = 11, 40 do
			g.set(targetID, true)
		end
		assert.equal(listID, g.env.GG.GetUnitTargetListID(1))
		assert.equal(31, #g.env.GG.GetUnitTargetList(1))
		g.update(2)
		-- Unsynced learns about the new entries of the list it already knows.
		local sent = {}
		for _, event in ipairs(g.events) do
			if event[1] == "targetListShared" and event[2] == listID and event[6] then
				sent[event[3]] = event[6]
			end
		end
		assert.is_nil(sent[1])
		for index = 2, 31 do
			assert.equal(9 + index, sent[index])
		end
	end)

	it("does not change the list of other owners when one of them appends", function()
		local g = loadTargetGadget({ [2] = 1 })
		for unitID = 1, 2 do
			g.env.gadget:AllowCommand(unitID, 1, 1, g.env.GameCMD.UNIT_SET_TARGETS, { 10, 20 }, { coded = 0 }, 1, 1)
		end
		g.set(30, true)
		assert.equal(3, #g.env.GG.GetUnitTargetList(1))
		assert.equal(2, #g.env.GG.GetUnitTargetList(2))
		-- A later unit given the original targets in the same frame still gets two of them.
		g.env.gadget:AllowCommand(2, 1, 1, g.env.GameCMD.UNIT_SET_TARGETS, { 10, 20 }, { coded = 0 }, 1, 1)
		assert.equal(2, #g.env.GG.GetUnitTargetList(2))
	end)

	it("does not hand out an extended list to later units of the same order", function()
		local g = loadTargetGadget({ [2] = 1 })
		g.env.gadget:AllowCommand(1, 1, 1, g.env.GameCMD.UNIT_SET_TARGETS, { 10, 20 }, { coded = 0 }, 1, 1)
		g.set(30, true)
		g.env.gadget:AllowCommand(2, 1, 1, g.env.GameCMD.UNIT_SET_TARGETS, { 10, 20 }, { coded = 0 }, 1, 1)
		assert.equal(3, #g.env.GG.GetUnitTargetList(1))
		assert.equal(2, #g.env.GG.GetUnitTargetList(2))
	end)
end)
