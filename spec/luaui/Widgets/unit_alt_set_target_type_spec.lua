local SpecEnv = VFS.Include("spec/support/spec_env.lua")
local Commands = VFS.Include("modules/customcommands.lua").GameCMD

local function fallbackTargets(firstID)
	local targets = {}
	for offset = 0, 126 do
		targets[#targets + 1] = firstID + offset
	end
	return targets
end

local function setUp()
	local candidates = { fallbackTargets(1001), fallbackTargets(1001), fallbackTargets(1001) }
	local packets, synced = {}, {}
	local env = SpecEnv.new({
		widget = {},
		GameCMD = Commands,
		UnitDefs = { { weapons = { { weaponDef = 1 } } } },
		WeaponDefs = { { range = 430 } },
		Spring = {
			GetSelectedUnits = function()
				return { 1, 2, 3 }
			end,
			GetUnitDefID = function()
				return 1
			end,
			GetUnitPosition = function(unitID)
				return unitID, 0, 0
			end,
			GetUnitsInCylinder = function(x)
				return candidates[x]
			end,
			GetUnitTeam = function(unitID)
				return unitID <= 3 and 0 or 1
			end,
			AreTeamsAllied = function(left, right)
				return left == right
			end,
			GetUnitRulesParam = function(unitID, key)
				if key == "hasUnitTypeTargets" and synced[unitID] then
					return 1
				end
			end,
			GiveOrderToUnit = function(unitID, commandID, params, options)
				assert.are.equal(Commands.UNIT_SET_TARGET_BY_TYPE, commandID)
				synced[unitID] = true
				packets[#packets + 1] = { unitID = unitID, params = params, delta = options and options[1] == "shift" }
				return true
			end,
			GetActiveCommand = function() end,
			GetModKeyState = function() end,
			GetTimer = function()
				return 0
			end,
			DiffTimers = function()
				return 0
			end,
		},
	})
	SpecEnv.include(env, "luaui/Widgets/unit_alt_set_target_type.lua")
	return env.widget, candidates, packets
end

describe("Alt Set Target command budget", function()
	it("sends only membership changes when the search order varies", function()
		local widget, candidates, packets = setUp()
		candidates[1], candidates[2], candidates[3] = { 10, 20 }, {}, {}
		widget:CommandNotify(Commands.UNIT_SET_TARGET, { 1000 }, { alt = true })
		widget:GameFrame(5)
		assert.same({ 0, 10, 20 }, packets[4].params)

		candidates[1] = { 20, 10, 1000 }
		widget:GameFrame(10)
		assert.are.equal(4, #packets)

		candidates[1] = { 30, 20 }
		widget:GameFrame(15)
		assert.are.equal(5, #packets)
		assert.same({ 1, 10, 30 }, packets[5].params)
	end)

	it("sends the clicked target immediately and recomputes a deferred fallback update", function()
		local widget, candidates, packets = setUp()
		assert.is_true(widget:CommandNotify(Commands.UNIT_SET_TARGET, { 1000 }, { alt = true }))
		assert.are.equal(3, #packets)
		for _, packet in ipairs(packets) do
			assert.same({ 0, 1000 }, packet.params)
		end

		widget:GameFrame(5)
		assert.are.equal(5, #packets)
		local deferredUnit = 1 + 2 + 3 - packets[4].unitID - packets[5].unitID
		candidates[deferredUnit] = { 1300 }
		widget:GameFrame(10)
		assert.are.equal(6, #packets)
		assert.are.equal(deferredUnit, packets[6].unitID)
		assert.is_true(packets[6].delta)
		assert.same({ 0, 1300 }, packets[6].params)
	end)

	it("counts removals and additions and lets each large update advance on the next poll", function()
		local widget, candidates, packets = setUp()
		widget:CommandNotify(Commands.UNIT_SET_TARGET, { 1000 }, { alt = true })
		widget:GameFrame(5)
		widget:GameFrame(10)
		assert.are.equal(6, #packets)

		for unitID = 1, 3 do
			candidates[unitID] = fallbackTargets(2001)
		end
		for step = 1, 3 do
			widget:GameFrame(10 + step * 5)
			assert.are.equal(6 + step, #packets)
			assert.are.equal(127, packets[#packets].params[1])
			assert.are.equal(254, #packets[#packets].params - 1)
		end
		assert.are_not.equal(packets[7].unitID, packets[8].unitID)
		assert.are_not.equal(packets[7].unitID, packets[9].unitID)
		assert.are_not.equal(packets[8].unitID, packets[9].unitID)
	end)
end)
