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
end)

describe("controller completion and neutralized targets", function()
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
	it("uses native orders if only RenderUnitDestroyed is available", function()
		local g = loadController(nil, false)
		assertNativePair(g, 1, { 50, 60 })
	end)
end)
