local function loadTargetGadget()
	local currentCommand
	local targets = {}
	local rules = {}
	local events = {}
	local checks = {}
	local deadTargets = {}
	local visibleHealth = {}
	local healthByTeam = {}
	local healthReads = {}
	local attackerTeams = { [1] = 1, [2] = 3 }
	local attackerAllyTeams = { [1] = 1, [2] = 1 }

	local function getUnitHealth(unitID, teamID)
		healthReads[unitID] = (healthReads[unitID] or 0) + 1
		local healthForTeam = healthByTeam[teamID] or visibleHealth
		return healthForTeam[unitID]
	end
	local crashingTargets = {}
	local canTarget = function(_targetID)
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
			UNIT_SET_TARGET_BY_TYPE = 1008,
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
			ValidUnitID = function()
				return true
			end,
			GetUnitDefID = function()
				return 1
			end,
			GetUnitTeam = function(unitID)
				return attackerTeams[unitID] or 2
			end,
			GetUnitAllyTeam = function(unitID)
				return attackerAllyTeams[unitID] or 2
			end,
			AreTeamsAllied = function(a, b)
				return a == b
			end,
			GetUnitHealth = getUnitHealth,
			GetUnitIsDead = function(unitID)
				return deadTargets[unitID] or false
			end,
			GetUnitLosState = function()
				return 3
			end,
			GetUnitMoveTypeData = function()
				error("target selection must not allocate movement data")
			end,
			GetUnitWeaponTryTarget = function(_, _, targetID)
				checks[#checks + 1] = targetID
				return canTarget(targetID)
			end,
			GetUnitWeaponTestTarget = function(_, _, targetID)
				return canTarget(targetID)
			end,
			GetUnitCurrentCommand = function(_, index)
				if currentCommand and (not index or index == 1) then
					return unpack(currentCommand)
				end
			end,
			GetUnitStates = function()
				return 2
			end,
			SetUnitTarget = function(unitID, newTarget)
				targets[unitID] = newTarget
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
		CallAsTeam = function(teamID, fn, ...)
			if fn == getUnitHealth then
				local targetID = ...
				return getUnitHealth(targetID, teamID)
			end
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
		visibleHealth = visibleHealth,
		healthByTeam = healthByTeam,
		healthReads = healthReads,
		attackerAllyTeams = attackerAllyTeams,
		crashingTargets = crashingTargets,
		canTarget = function(fn)
			canTarget = fn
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
		target = function(unitID)
			return targets[unitID or 1]
		end,
		setTypeTargets = function(params, append, unitID)
			unitID = unitID or 1
			env.gadget:AllowCommand(
				unitID,
				1,
				attackerTeams[unitID],
				env.GameCMD.UNIT_SET_TARGET_BY_TYPE,
				params,
				{ shift = append, coded = 0 },
				1,
				1
			)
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

	it("clears the assignment when its last target starts crashing", function()
		local g = loadTargetGadget()
		g.set(10)
		g.crashingTargets[10] = true
		g.update(1)
		assert.is_nil(g.target())
		assert.is_nil(g.env.GG.GetUnitTargetList(1))
	end)
end)

describe("Alt Set Target", function()
	it("can acquire a fallback that surfaces after its only candidate update", function()
		local surfaced = false
		local g = loadTargetGadget()
		g.canTarget(function(targetID)
			return targetID ~= 20 or surfaced
		end)
		g.setTypeTargets({ 0, 10 })
		g.setTypeTargets({ 0, 20 }, true)
		g.deadTargets[10] = true
		g.update(1)
		assert.is_nil(g.target())

		surfaced = true
		g.update(2)
		assert.are.equal(20, g.target())
	end)

	it("applies additions and removals without resetting its active target", function()
		local g = loadTargetGadget()
		g.setTypeTargets({ 0, 10, 20, 30 })
		g.setTypeTargets({ 1, 30, 40 }, true)
		g.update(1)
		assert.are.equal(10, g.target())

		g.deadTargets[10] = true
		g.update(2)
		assert.are.equal(20, g.target())
		g.deadTargets[20] = true
		g.update(3)
		assert.are.equal(40, g.target())
	end)

	it("keeps the replacement when the first target comes back into range", function()
		local g = loadTargetGadget()
		g.setTypeTargets({ 0, 10, 20 })
		g.canTarget(function(id)
			return id ~= 10
		end)
		g.update(1)
		assert.are.equal(20, g.target())
		assert.same({ 10, 20 }, g.checks)

		g.canTarget(function()
			return true
		end)
		g.update(2)
		assert.are.equal(20, g.target())
		assert.same({ 20 }, g.checks)
	end)
end)

describe("Alt Set Target health priority", function()
	it("keeps the active target and chooses the lowest-health attackable replacement when it fails", function()
		local g = loadTargetGadget()
		g.visibleHealth[10] = 100
		g.visibleHealth[20] = 80
		g.visibleHealth[30] = 20
		g.visibleHealth[40] = 1
		g.canTarget(function(id)
			return id ~= 40
		end)
		g.setTypeTargets({ 0, 10, 20, 30, 40 })
		assert.are.equal(10, g.target())
		g.update(1)
		assert.are.equal(10, g.target())
		assert.same({ 10 }, g.checks)

		g.canTarget(function(id)
			return id ~= 10 and id ~= 40
		end)
		g.update(2)
		assert.are.equal(30, g.target())
		assert.same({ 10, 20, 30, 40 }, g.checks)

		g.canTarget(function()
			return true
		end)
		g.update(3)
		assert.are.equal(30, g.target())
	end)

	it("uses a visible health value before an otherwise eligible target of unknown health", function()
		local g = loadTargetGadget()
		g.visibleHealth[30] = 20
		g.setTypeTargets({ 0, 10, 20, 30 })
		g.deadTargets[10] = true
		g.update(1)
		assert.are.equal(30, g.target())
	end)

	it("shares known and unknown health lookups within an ally team for one frame", function()
		local g = loadTargetGadget()
		g.visibleHealth[20] = 80
		g.visibleHealth[30] = 20
		g.visibleHealth[50] = 90
		g.setTypeTargets({ 0, 10, 20, 30, 40, 50 })
		g.setTypeTargets({ 0, 10, 20, 30, 40, 50 }, false, 2)
		g.deadTargets[10] = true
		g.update(1)
		assert.are.equal(30, g.target())
		assert.are.equal(30, g.target(2))
		assert.same({ [20] = 1, [30] = 1, [40] = 1, [50] = 1 }, g.healthReads)

		g.deadTargets[30] = true
		g.visibleHealth[50] = 10
		g.update(2)
		assert.are.equal(50, g.target())
		assert.are.equal(50, g.target(2))
		assert.same({ [20] = 2, [30] = 1, [40] = 2, [50] = 2 }, g.healthReads)
	end)

	it("reads health separately for attackers with different ally-team visibility", function()
		local g = loadTargetGadget()
		g.attackerAllyTeams[2] = 3
		g.healthByTeam[1] = { [20] = 10, [30] = 40 }
		g.healthByTeam[3] = { [30] = 40 }
		g.setTypeTargets({ 0, 10, 20, 30 })
		g.setTypeTargets({ 0, 10, 20, 30 }, false, 2)
		g.deadTargets[10] = true
		g.update(1)
		assert.are.equal(20, g.target())
		assert.are.equal(30, g.target(2))
		assert.same({ [20] = 2, [30] = 2 }, g.healthReads)
	end)

	it("leaves regular Set Target in list order", function()
		local g = loadTargetGadget()
		g.visibleHealth[20] = 80
		g.visibleHealth[30] = 1
		g.setTypeTargets({ 0, 10, 20, 30 })
		g.set(20)
		g.set(30, true)
		g.update(1)
		assert.are.equal(20, g.target())
		assert.is_nil(g.rules.hasUnitTypeTargets)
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
