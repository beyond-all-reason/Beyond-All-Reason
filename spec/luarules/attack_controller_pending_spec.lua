local function loadController(deletionCallin, hasTargetChanged)
	if deletionCallin == nil then
		deletionCallin = { unsynced = false }
	end
	local queue, targets, dead, deleted, crashing = {}, {}, {}, {}, {}
	local nextTag, listID, stunned = 0, 1, false
	local stops = {}
	local env = {
		gadget = {},
		GG = {},
		GameCMD = { ATTACK_TARGETS = 34927 },
		CMD = {
			ATTACK = 20,
			INSERT = 1,
			REMOVE = 2,
			FIGHT = 16,
			GUARD = 25,
			OPT_INTERNAL = 8,
			OPT_SHIFT = 32,
			OPT_ALT = 128,
		},
		CMDTYPE = { ICON = 0 },
		UnitDefs = {
			{ canAttack = true, weapons = {} },
			{ canAttack = true, weapons = { { weaponDef = 1 } } },
		},
		WeaponDefs = { { customParams = { carried_unit = "drone" } } },
		Script = {
			GetCallInList = function()
				return {
					RenderUnitDestroyed = deletionCallin or nil,
					UnitAttackTargetChanged = hasTargetChanged ~= false and {} or nil,
				}
			end,
		},
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
			RegisterCMDID = function() end,
			RegisterAllowCommand = function() end,
			RegisterUnitCommand = function() end,
		},
		Spring = {},
	}
	env.math = setmetatable({
		bit_or = function(a, b)
			assert((a == 0 or a == 32) and b == 32)
			return 32
		end,
	}, { __index = math })
	setmetatable(env, { __index = _G })
	local function insert(id, params, position, options)
		nextTag = nextTag + 1
		table.insert(queue, position or #queue + 1, { id = id, params = params, tag = nextTag, options = options })
	end
	env.Spring.ClearUnitGoal = function(unitID, stop)
		stops[#stops + 1] = { unitID, stop }
	end
	env.Spring.GetUnitCommands = function(_, count)
		local copy = {}
		for index = 1, count == -1 and #queue or math.min(count, #queue) do
			copy[index] = queue[index]
		end
		return copy
	end
	env.Spring.GetUnitCommandCount = function()
		return #queue
	end
	env.Spring.ValidUnitID = function(id)
		return not deleted[id]
	end
	env.Spring.GetUnitIsDead = function(id)
		return dead[id] or false
	end
	env.Spring.GetUnitMoveTypeData = function(id)
		return { aircraftState = crashing[id] and "crashing" or "flying" }
	end
	env.Spring.GetUnitNeutral = function(_targetID)
		return false
	end
	env.Spring.GetUnitIsBeingBuilt = function()
		return false
	end
	env.Spring.GetUnitIsStunned = function()
		return stunned
	end
	env.Spring.RegisterCommand = function() end
	env.Spring.GetUnitTeam = function()
		return 1
	end
	env.Spring.AreTeamsAllied = function()
		return false
	end
	env.Spring.GiveOrderToUnit = function(_, id, params, options)
		if id == env.CMD.INSERT then
			local embedded = {}
			for i = 4, #params do
				embedded[#embedded + 1] = params[i]
			end
			insert(params[2], embedded, params[1] + 1)
		elseif id == env.CMD.REMOVE then
			for i = #queue, 1, -1 do
				if assert(queue[i]).tag == params[1] then
					table.remove(queue, i)
				end
			end
		else
			insert(id, params, nil, options)
		end
	end
	env.GG.SetUnitAttackTargetList = function(_, _, ids)
		targets = {}
		for _, id in ipairs(ids) do
			targets[#targets + 1] = { target = id }
		end
		return listID
	end
	env.GG.AppendUnitAttackTargetList = function(_, _, ids)
		local updated = {}
		for _, entry in ipairs(targets) do
			updated[#updated + 1] = entry
		end
		for _, id in ipairs(ids) do
			updated[#updated + 1] = { target = id }
		end
		targets = updated
		listID = listID + 1
		return listID
	end
	env.GG.GetUnitAttackTargetList = function()
		return targets
	end
	env.GG.ClearUnitAttackTargetList = function() end
	env.VFS = {
		Include = function(path)
			local chunk = assert(loadfile(path))
			setfenv(chunk, env)
			return chunk()
		end,
	}
	local chunk = assert(loadfile("luarules/gadgets/cmd_attack_targets.lua"))
	setfenv(chunk, env)
	chunk()
	env.gadget:Initialize()
	insert(34927, { 10, 20, 30, 40 })
	env.gadget:CommandFallback(1, 1, 0, 34927, queue[1].params, 0, queue[1].tag)
	assert.are.equal(10, queue[1].params[1])
	return {
		env = env,
		stops = stops,
		queue = queue,
		dead = dead,
		crashing = crashing,
		eraseActive = function()
			table.remove(queue, 1)
		end,
		delete = function(id)
			dead[id] = true
			env.gadget:RenderUnitDestroyed(id)
			deleted[id] = true
		end,
		reuse = function(id)
			dead[id], deleted[id] = nil, nil
		end,
		stun = function()
			stunned = true
		end,
		prune = function(id)
			local result = {}
			for _, entry in ipairs(targets) do
				if entry.target ~= id then
					result[#result + 1] = entry
				end
			end
			targets = result
		end,
	}
end

local function assertNativePair(g, unitDefID, targets)
	local before = #g.queue
	assert.is_false(g.env.gadget:AllowCommand(2, unitDefID, 0, 34927, targets, { coded = 0 }))
	assert.are.equal(before + 2, #g.queue)
	local first, second = assert(g.queue[before + 1]), assert(g.queue[before + 2])
	assert.are.same({ 20, { targets[1] }, 0 }, { first.id, first.params, first.options })
	assert.are.same({ 20, { targets[2] }, 32 }, { second.id, second.params, second.options })
end

describe("pending Attack controller targets", function()
	it("exposes only the matching reference and preserves the pending cursor", function()
		local g = loadController()
		assert.are.equal(20, g.env.GG.GetPendingAttackTarget(1, -1))
		assert.is_nil(g.env.GG.GetPendingAttackTarget(1, -2))
		assert.is_nil(g.env.GG.GetPendingAttackTarget(2, -1))
		assert.are.equal(20, g.env.GG.GetPendingAttackTarget(1, -1))
	end)
	it("retains a crashing pending target until its native-equivalent deletion", function()
		local g = loadController()
		g.crashing[20] = true
		assert.are.equal(20, g.env.GG.GetPendingAttackTarget(1, -1))
	end)
	it("issues a queued attack during the frame between target death and deletion", function()
		local g = loadController()
		g.dead[20] = true
		g.env.gadget:UnitDestroyed(20)
		g.eraseActive()
		local reference = g.queue[1]
		g.env.gadget:CommandFallback(1, 1, 0, reference.id, reference.params, 0, reference.tag)
		assert.are.same({ 20, 20 }, { g.queue[1].id, g.queue[1].params[1] })
		assert.are.equal(30, g.env.GG.GetPendingAttackTarget(1, -1))
	end)
	it("advances at RenderUnitDestroyed, not at UnitDestroyed", function()
		local g = loadController()
		g.eraseActive()
		g.dead[20] = true
		g.env.gadget:UnitDestroyed(20)
		assert.are.equal(34927, g.queue[1].id)
		g.delete(20)
		assert.are.equal(20, g.queue[1].id)
		assert.are.equal(30, g.queue[1].params[1])
	end)
	it("notifies RenderUnitDestroyed while the target ID is still valid", function()
		local controller = loadController()
		local onRenderUnitDestroyed = controller.env.gadget.RenderUnitDestroyed
		controller.env.gadget.RenderUnitDestroyed = function(self, targetID)
			assert.is_true(controller.env.Spring.ValidUnitID(targetID))
			onRenderUnitDestroyed(self, targetID)
		end
		controller.delete(20)
		assert.is_false(controller.env.Spring.ValidUnitID(20))
	end)
	it("advances even when the shared list was pruned before deletion", function()
		local g = loadController()
		g.eraseActive()
		g.prune(20)
		g.delete(20)
		assert.are.equal(30, g.queue[1].params[1])
	end)
	it("keeps pruned future targets in the execution snapshot across fallback", function()
		local g = loadController()
		g.prune(30)
		g.eraseActive()
		local front = g.queue[1]
		g.env.gadget:CommandFallback(1, 1, 0, front.id, front.params, 0, front.tag)
		assert.are.equal(20, g.queue[1].params[1])
		assert.are.equal(30, g.env.GG.GetPendingAttackTarget(1, -1))
		g.eraseActive()
		g.delete(30)
		assert.are.equal(40, g.queue[1].params[1])
	end)
	it("keeps pruned pending targets when appending another Attack", function()
		local g = loadController()
		g.prune(30)
		assert.is_false(g.env.gadget:AllowCommand(1, 1, 0, 20, { 50 }, { shift = true, coded = 32 }))
		g.eraseActive()
		local front = g.queue[1]
		g.env.gadget:CommandFallback(1, 1, 0, front.id, front.params, 0, front.tag)
		assert.are.equal(20, g.queue[1].params[1])
		assert.are.equal(30, g.env.GG.GetPendingAttackTarget(1, -1))
		g.eraseActive()
		g.delete(30)
		assert.are.equal(40, g.queue[1].params[1])
		assert.are.equal(50, g.env.GG.GetPendingAttackTarget(1, -1))
	end)
	it("retains the raw suffix when a new Attack is prepended", function()
		local g = loadController()
		g.prune(30)
		local params = { 0, 20, 0, 60 }
		g.env.Spring.GiveOrderToUnit(1, g.env.CMD.INSERT, params)
		g.env.gadget:UnitCommand(1, 1, 0, g.env.CMD.INSERT, params, {})
		g.env.gadget:GameFrame()
		assert.are.equal(60, g.env.GG.GetPendingAttackTarget(1, -1))
		local front = g.queue[1]
		g.env.gadget:CommandFallback(1, 1, 0, front.id, front.params, 0, front.tag)
		assert.are.equal(60, g.queue[1].params[1])
		assert.are.equal(10, g.env.GG.GetPendingAttackTarget(1, -1))
	end)
	it("restores pending orders before a native Shift-Attack toggles a controller target", function()
		local g = loadController()
		local active = g.queue[1]
		g.env.GG.Crashing = { [30] = 100 }
		g.prune(30)
		assert.is_true(g.env.gadget:AllowCommand(1, 1, 0, 20, { 30 }, { shift = true, coded = 32 }))
		assert.are.equal(active, g.queue[1])
		assert.are.equal(4, #g.queue)
		for index, target in ipairs({ 20, 30, 40 }) do
			local order = assert(g.queue[index + 1])
			assert.are.same({ 20, { target }, 32 }, { order.id, order.params, order.options })
		end
		assert.is_nil(g.env.GG.GetPendingAttackTarget(1, -1))
	end)
	it("drops deleted targets behind a Move before the controller reaches the front", function()
		local g = loadController()
		g.env.gadget:UnitGiven(1)
		local move = { id = 10, params = { 100, 0, 100 }, tag = 42 }
		g.queue[1], g.queue[2] = move, nil
		local shift = { shift = true, coded = 32 }
		assert.is_false(g.env.gadget:AllowCommand(1, 1, 0, 34927, { 50 }, shift))
		assert.is_false(g.env.gadget:AllowCommand(1, 1, 0, 34927, { 60 }, shift))
		assert.are.equal(2, #g.queue)
		local ref = assert(g.env.Spring.GetUnitCommands(1, -1)[2]).params[1]
		assert.are.equal(50, g.env.GG.GetPendingAttackTarget(1, ref))
		g.delete(60)
		g.reuse(60)
		g.delete(50)
		assert.are.same({ move }, g.queue)
		assert.are.equal(0, #g.stops)
	end)
	it("restores a queued list before a native Shift-Attack can toggle a pending target", function()
		local g = loadController()
		g.env.gadget:UnitGiven(1)
		local attack = g.queue[1]
		g.queue[2] = nil
		local shift = { shift = true, coded = 32 }
		assert.is_false(g.env.gadget:AllowCommand(1, 1, 0, 34927, { 50, 60 }, shift))
		assert.is_true(g.env.gadget:AllowCommand(1, 1, 0, 20, { 50 }, shift))
		assert.are.equal(attack, g.queue[1])
		assert.are.equal(3, #g.queue)
		for index, target in ipairs({ 50, 60 }) do
			local command = assert(g.queue[index + 1])
			assert.are.same({ 20, target }, { command.id, command.params[1] })
		end
	end)
	it("keeps a crashing target ahead of the next shifted list without replacing its reference", function()
		local g = loadController()
		g.env.gadget:UnitGiven(1)
		g.queue[2] = nil
		g.env.GG.Crashing = { [50] = 100 }
		local shift = { shift = true, coded = 32 }
		assert.is_false(g.env.gadget:AllowCommand(1, 1, 0, 34927, { 50 }, shift))
		assert.is_false(g.env.gadget:AllowCommand(1, 1, 0, 34927, { 60 }, shift))
		local commands = g.env.Spring.GetUnitCommands(1, -1)
		local queued, reference = assert(commands[2]), assert(commands[3])
		assert.are.same({ 20, { 50 }, 32 }, { queued.id, queued.params, queued.options })
		assert.are.equal(60, g.env.GG.GetPendingAttackTarget(1, reference.params[1]))
	end)
	it("keeps a rejected single target native before the next queued reference", function()
		local g = loadController()
		g.env.gadget:UnitGiven(1)
		g.queue[2] = nil
		local assign = g.env.GG.SetUnitAttackTargetList
		g.env.GG.SetUnitAttackTargetList = function() end
		local shift = { shift = true, coded = 32 }
		assert.is_false(g.env.gadget:AllowCommand(1, 1, 0, 34927, { 50 }, shift))
		g.env.GG.SetUnitAttackTargetList = assign
		assert.is_false(g.env.gadget:AllowCommand(1, 1, 0, 34927, { 60 }, shift))
		local commands = g.env.Spring.GetUnitCommands(1, -1)
		assert.are.same({ 20, 50 }, { commands[2].id, commands[2].params[1] })
		assert.are.equal(60, g.env.GG.GetPendingAttackTarget(1, commands[3].params[1]))
	end)
	it("keeps following object orders native when a native attack separates them from the controller", function()
		local g = loadController()
		g.env.Spring.GiveOrderToUnit(1, 20, { 50 }, 32)
		assert.is_false(g.env.gadget:AllowCommand(1, 1, 0, 34927, { 60 }, { shift = true, coded = 32 }))
		assert.are.same({ 20, 60 }, { g.queue[4].id, g.queue[4].params[1] })
		assert.are.equal(20, g.env.GG.GetPendingAttackTarget(1, -1))
	end)
	it("allows the engine to cancel the native prefix of a queued controller", function()
		for _, commandID in ipairs({ 20, 16 }) do
			local g = loadController()
			g.env.gadget:UnitGiven(1)
			g.queue[1] = { id = commandID, params = { 30 }, tag = 7 }
			g.queue[2] = nil
			local shift = { shift = true, coded = 32 }
			assert.is_false(g.env.gadget:AllowCommand(1, 1, 0, 34927, { 10, 20 }, shift))
			assert.is_true(g.env.gadget:AllowCommand(1, 1, 0, 20, { 30 }, shift))
			assert.are.equal(10, g.env.GG.GetPendingAttackTarget(1, -1))
		end
	end)
	it("preserves native cancellation when a shifted list repeats a queued attack or fight target", function()
		for _, commandID in ipairs({ 20, 16 }) do
			local g = loadController()
			local gadget = g.env.gadget
			g.queue[1] = { id = commandID, params = { 30 }, options = { internal = true }, tag = 7 }
			g.queue[2] = nil
			assert.is_false(gadget:AllowCommand(2, 1, 0, 34927, { 10, 20, 30 }, { shift = true, coded = 32 }))
			assert.are.equal(4, #g.queue)
			for index, target in ipairs({ 10, 20, 30 }) do
				local order = assert(g.queue[index + 1])
				assert.are.same({ 20, { target }, 32 }, { order.id, order.params, order.options })
			end
		end
	end)
	it("applies native target restrictions before a list can replace a unit's queue", function()
		for _, rule in ipairs({ "AttackListMatchesTargetCategory", "AttackListMatchesBomberTargets" }) do
			local g = loadController()
			g.env.GG[rule] = function(unitDefID, ids)
				assert.are.equal(1, unitDefID)
				return ids[1] ~= 70
			end
			assert.is_true(g.env.gadget:AllowCommand(2, 1, 0, 34927, { 50, 60 }, { coded = 0 }))
			assertNativePair(g, 1, { 70, 80 })
		end
	end)
	it("lets native command filters check neutral nanoframes when the list is issued", function()
		local g = loadController()
		g.env.Spring.GetUnitNeutral = function(targetID)
			return targetID == 60
		end
		assertNativePair(g, 1, { 50, 60 })
	end)
	it("gives drone carriers each native target in order for their command callbacks", function()
		local g = loadController()
		assertNativePair(g, 2, { 50, 60 })
	end)
	it("uses native queues on engines without deletion notifications", function()
		local g = loadController(false)
		assertNativePair(g, 1, { 50, 60 })
	end)
	it("uses native queues when RenderUnitDestroyed is unsynced-only", function()
		local g = loadController({ unsynced = true })
		assertNativePair(g, 1, { 50, 60 })
	end)
	it("does not revive a deleted future target when the engine reuses its ID", function()
		local g = loadController()
		g.delete(30)
		g.reuse(30)
		g.eraseActive()
		local front = g.queue[1]
		g.env.gadget:CommandFallback(1, 1, 0, front.id, front.params, 0, front.tag)
		assert.are.equal(20, g.queue[1].params[1])
		assert.are.equal(40, g.env.GG.GetPendingAttackTarget(1, -1))
	end)
	it("does not revive a recycled ID through an unrelated append", function()
		local g = loadController()
		g.delete(30)
		g.reuse(30)
		assert.is_false(g.env.gadget:AllowCommand(1, 1, 0, 20, { 50 }, { shift = true, coded = 32 }))
		g.eraseActive()
		local front = g.queue[1]
		g.env.gadget:CommandFallback(1, 1, 0, front.id, front.params, 0, front.tag)
		assert.are.equal(40, g.env.GG.GetPendingAttackTarget(1, -1))
	end)
	it("does not interrupt a still-active native Attack", function()
		local g = loadController()
		g.delete(20)
		assert.are.equal(10, g.queue[1].params[1])
		assert.are.equal(30, g.env.GG.GetPendingAttackTarget(1, -1))
	end)
	it("does not wake a stunned controller", function()
		local g = loadController()
		g.eraseActive()
		g.stun()
		g.delete(20)
		assert.are.equal(34927, g.queue[1].id)
	end)
	it("advances a dying owner's native queue until its own deletion", function()
		local g = loadController()
		g.env.gadget:UnitDestroyed(1)
		g.env.GG.GetUnitAttackTargetList = function()
			return nil
		end
		g.eraseActive()
		local ref = g.queue[1]
		g.env.gadget:CommandFallback(1, 1, 0, ref.id, ref.params, 0, ref.tag)
		assert.are.equal(20, g.queue[1].params[1])
		assert.are.equal(30, g.env.GG.GetPendingAttackTarget(1, -1))
		g.delete(1)
		assert.is_nil(g.env.GG.GetPendingAttackTarget(1, -1))
	end)
end)

local function notifyNeutralized(controller, unitID, targetID)
	local oldTarget = { type = "unit", unitID = targetID }
	return controller.env.gadget:UnitAttackTargetChanged(unitID, 1, 0, oldTarget, { type = "none" }, "neutralized")
end

describe("controller completion and neutralized targets", function()
	it("keeps pending entries when an ordinary target changes or is cleared", function()
		local g = loadController()
		local oldTarget = { type = "unit", unitID = 20 }
		for _, newTarget in ipairs({
			{ type = "unit", unitID = 30 },
			{ type = "ground", x = 1, y = 2, z = 3 },
			{ type = "none" },
		}) do
			assert.is_nil(g.env.gadget:UnitAttackTargetChanged(1, 1, 0, oldTarget, newTarget, "changed"))
			assert.are.equal(20, g.env.GG.GetPendingAttackTarget(1, -1))
		end
		assert.same({}, g.stops)
	end)
	it("stops movement when the last virtual attacks become unattackable", function()
		local g = loadController()
		g.eraseActive()
		g.crashing[20], g.crashing[30], g.crashing[40] = true, true, true
		local c = g.queue[1]
		local handled, remove = g.env.gadget:CommandFallback(1, 1, 0, c.id, c.params, 0, c.tag)
		assert.is_true(handled)
		assert.is_true(remove)
		assert.same({ { 1, false } }, g.stops)
	end)
	it("retains crashing pending orders until execution or deletion", function()
		local g = loadController()
		g.eraseActive()
		g.crashing[20], g.crashing[30] = true, true
		g.delete(40)
		assert.are.equal(34927, g.queue[1].id)
		assert.same({}, g.stops)
		g.delete(20)
		assert.same({}, g.queue)
		assert.same({ { 1, false } }, g.stops)
	end)
	it("keeps the active Attack and its crashing suffix until the native removal phase", function()
		local g = loadController()
		g.crashing[20], g.crashing[30] = true, true
		g.delete(40)
		assert.are.equal(10, g.queue[1].params[1])
		assert.are.equal(2, #g.queue)
		assert.same({}, g.stops)
	end)
	it("removes neutralized pending targets only for the notified unit", function()
		local g = loadController()
		notifyNeutralized(g, 2, 20)
		assert.are.equal(20, g.env.GG.GetPendingAttackTarget(1, -1))
		notifyNeutralized(g, 1, 20)
		assert.are.equal(30, g.env.GG.GetPendingAttackTarget(1, -1))
		assert.are.equal(10, g.queue[1].params[1])
		assert.same({}, g.stops)
		g.eraseActive()
		local c = g.queue[1]
		g.env.gadget:CommandFallback(1, 1, 0, c.id, c.params, 0, c.tag)
		assert.are.equal(30, g.queue[1].params[1])
	end)
	it("does not advance or stop at neutralization of the pending head", function()
		local g = loadController()
		g.eraseActive()
		notifyNeutralized(g, 1, 20)
		assert.are.equal(34927, g.queue[1].id)
		assert.are.equal(30, g.env.GG.GetPendingAttackTarget(1, -1))
		assert.same({}, g.stops)
	end)
	it("can explicitly append a target removed by neutralization", function()
		local g = loadController()
		notifyNeutralized(g, 1, 20)
		g.env.gadget:AllowCommand(1, 1, 0, 20, { 20 }, { shift = true, coded = 32 })
		g.delete(30)
		g.delete(40)
		assert.are.equal(20, g.env.GG.GetPendingAttackTarget(1, -1))
	end)
end)

describe("neutralized controller reference cleanup", function()
	it("returns the exhausted reference tag without finishing or stopping it in Lua", function()
		local g = loadController()
		g.eraseActive()
		local tag = g.queue[1].tag
		notifyNeutralized(g, 1, 20)
		notifyNeutralized(g, 1, 30)
		assert.same({ tag }, notifyNeutralized(g, 1, 40))
		assert.are.equal(tag, g.queue[1].tag)
		assert.same({}, g.stops)
		assert.is_nil(g.env.GG.GetPendingAttackTarget(1, -1))
	end)
	it("removes the reference behind the final retained Attack", function()
		local g = loadController()
		notifyNeutralized(g, 1, 30)
		notifyNeutralized(g, 1, 40)
		g.eraseActive()
		local c = g.queue[1]
		g.env.gadget:CommandFallback(1, 1, 0, c.id, c.params, 0, c.tag)
		assert.are.equal(1, #g.queue)
		assert.are.equal(20, g.queue[1].params[1])
		assert.same({}, g.stops)
	end)
	it("uses native orders if only RenderUnitDestroyed is available", function()
		local g = loadController(nil, false)
		assertNativePair(g, 1, { 50, 60 })
	end)
end)
