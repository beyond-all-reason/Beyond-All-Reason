local PveSupport = VFS.Include("spec/luarules/pve/support.lua")

local PLAYER_TEAM, PVE_TEAM = PveSupport.PLAYER_TEAM, PveSupport.PVE_TEAM
local UNITS = PveSupport.defs()
local MAP_SIZE = 4096
local RAPTOR = "raptor_land_swarmer_basic_t2_v1"
local HEALER = "raptor_land_swarmer_heal_t1_v1"
local KAMIKAZE = "raptor_land_kamikaze_basic_t2_v1"
local AIRCRAFT = "raptor_air_kamikaze_basic_t2_v1"
local ARTILLERY = "raptor_allterrain_arty_basic_t2_v1"
local TURRET = "raptor_turret_basic_t2_v1"

local function idOf(name)
	return UNITS.byName[name].id
end

describe("pve squads", function()
	local game ---@type PveGame
	local pve ---@type PveContext
	local MOVE, FIGHT, STOP

	---@param setup PveGameSetup|nil
	---@param modeName "raptors"|"scavengers"|nil
	local function newGame(setup, modeName)
		setup = setup or {}
		setup.files = { "squads" }
		game = PveSupport.newGame(modeName or "raptors", setup)
		pve = game.pve
		MOVE, FIGHT, STOP = game.env.CMD.MOVE, game.env.CMD.FIGHT, game.env.CMD.STOP
		game:runTo(1) -- the start units are gone
	end

	before_each(function()
		newGame()
	end)

	---@return PveSquadRow
	local function squadRow(squadID)
		return pve.squadsTable[squadID] --[[@as PveSquadRow]]
	end

	local function createUnits(count, name, x, z)
		local unitIDs = {} ---@type table<integer, UnitID>
		for i = 1, count do
			unitIDs[i] = game:createUnit(name or RAPTOR, x or 2000, z or 2000, PVE_TEAM)
		end
		return unitIDs
	end

	---@return integer squadID
	---@return table<integer, UnitID> unitIDs
	local function createSquad(count, role, name)
		local unitIDs = createUnits(count, name)
		local squadID = pve.createSquad({ units = { unpack(unitIDs) }, role = role })
		squadRow(squadID).squadRegroupEnabled = pve.config.roleByName[role].regroup ~= nil -- not only four in five
		return squadID, unitIDs
	end

	-- The orders of the coming frames; nothing that was given before is left
	local function ordersOf(frames)
		game.orders = {}
		game:runTo(game.frame + frames)
		return game.orders
	end

	local function orderedUnits(orders)
		local unitIDs = {}
		for i, order in ipairs(orders) do
			unitIDs[i] = order.unitID
		end
		table.sort(unitIDs)
		return unitIDs
	end

	local function finishOrders(unitIDs)
		for _, unitID in ipairs(unitIDs) do
			game.units[unitID].commands = 0
		end
	end

	-- What the engine does in the call that gives a STOP: these units have an enemy in range and attack it.
	local function attackAfterStop(unitIDs)
		local hasEnemy = table.toSet(unitIDs)
		local giveOrder = pve.giveOrder
		pve.giveOrder = function(unitID, cmdID, ...)
			local result = giveOrder(unitID, cmdID, ...)
			if cmdID == STOP and hasEnemy[unitID] then
				game.units[unitID].commands = 1
			end
			return result
		end
	end

	local function moveTo(unitID, x, z)
		game.units[unitID].x, game.units[unitID].z = x, z
	end

	local function assertAround(x, z, spread, order)
		assert.is_true(math.abs(order.params[1] - x) <= spread and math.abs(order.params[3] - z) <= spread)
	end

	describe("roles", function()
		it("are those of the raptor behaviours", function()
			local ROLES = {
				[HEALER] = "healer",
				raptorh1b = "healer",
				[ARTILLERY] = "artillery",
				raptor_turret_meteor_t4_v1 = "artillery",
				[KAMIKAZE] = "kamikaze",
				[AIRCRAFT] = "aircraft", -- named as a kamikaze too, the later row wins
				raptor_air_bomber_basic_t2_v1 = "aircraft",
				[RAPTOR] = "none",
				raptor_land_assault_basic_t2_v1 = "none",
				raptor_queen_epic = "none",
			}
			local found = {}
			for name in pairs(ROLES) do
				local role = pve.config.roleOfDef[idOf(name)]
				found[name] = role and role.name or "none"
			end
			assert.same(ROLES, found)
		end)

		it("decide the order and where it goes", function()
			local ORDERS = {
				raid = { MOVE, "squad" },
				assault = { FIGHT, "squad" },
				healer = { FIGHT, "squad" },
				artillery = { FIGHT, "squad" },
				kamikaze = { MOVE, "random" },
				aircraft = { FIGHT, "random" },
			}
			local commander = game.units[game.commanderID]
			for role, expected in pairs(ORDERS) do
				local _, unitIDs = createSquad(20, role)
				local isSpread = false
				for _, order in ipairs(ordersOf(1)) do
					assert.equal(expected[1], order.cmdID)
					-- a random place of its own is where getRandomEnemyPos says, up to 32 elmos from the unit
					assertAround(commander.x, commander.z, expected[2] == "squad" and 256 + 32 or 32, order)
					isSpread = isSpread or math.abs(order.params[1] - commander.x) > 64
				end
				assert.equal(expected[2] == "squad", isSpread)
				for _, unitID in ipairs(unitIDs) do
					game:destroyUnit(unitID)
				end
			end
		end)

		it("send the units of a squad up to 256 elmos beside its goal", function()
			local squadID = createSquad(400, "raid")
			pve.squadCommanderGiveOrders(squadID, 2000, 100, 2000)
			local xs, zs = {}, {}
			for i, order in ipairs(ordersOf(4)) do
				assertAround(2000, 2000, 256, order)
				xs[i], zs[i] = order.params[1], order.params[3]
			end
			assert.equal(400, #xs)
			assert.is_true(math.min(unpack(xs)) < 1760 and math.max(unpack(xs)) > 2240)
			assert.is_true(math.min(unpack(zs)) < 1760 and math.max(unpack(zs)) > 2240)
		end)

		it("send the units of a squad with random targets to different ones", function()
			for i = 1, 20 do
				game:createUnit("armsolar", 200 * i, 3900, PLAYER_TEAM)
			end
			createSquad(30, "aircraft")
			local places = {}
			for _, order in ipairs(ordersOf(1)) do
				places[math.floor((order.params[1] + 100) / 200) .. " " .. math.floor(order.params[3] / 500)] = true
			end
			assert.is_true(table.count(places) > 5)
		end)

		it("are rolled by their odds when the squad has none", function()
			local rolled = { raid = 0, assault = 0 }
			for _ = 1, 2000 do
				local squadID = pve.createSquad({ units = {} })
				local role = squadRow(squadID).squadRole
				rolled[role] = rolled[role] + 1
			end
			assert.near(0.6, rolled.raid / 2000, 0.05)
			assert.equal(2000, rolled.raid + rolled.assault)
		end)

		it("must be right when the game loads", function()
			local mistakes = {
				["raid has a wrong order: FLY"] = function(config)
					config.squadRoles[1].order = "FLY"
				end,
				["raid has a wrong target: sqaud"] = function(config)
					config.squadRoles[1].target = "sqaud"
				end,
				["assault has a wrong target: nil"] = function(config)
					config.squadRoles[2].target = nil
				end,
				["assault has a wrong life: nil"] = function(config)
					config.squadRoles[2].life = nil
				end,
				["raid has a wrong regroup: true"] = function(config)
					config.squadRoles[1].regroup = true
				end,
				["unknown role raider"] = function(config)
					config.squadRoleOdds.raider = 5
				end,
				["squadRoles has no raid"] = function(config)
					table.remove(config.squadRoles, 1)
					config.squadRoleOdds.raid = nil
				end,
			}
			for expected, change in pairs(mistakes) do
				local isLoaded, message = pcall(newGame, { config = change })
				assert.is_false(isLoaded, expected)
				assert.matches(expected, message, 1, true)
			end
		end)
	end)

	describe("rows", function()
		it("start with the life and the regrouping of their role", function()
			local function newSquad(role, life)
				local squad = squadRow(pve.createSquad({ units = createUnits(1), role = role, life = life }))
				return { squad.squadRole, squad.squadLife, squad.squadRegrouping }
			end
			local lives = { raid = 10, assault = 10, healer = 100, artillery = 100, kamikaze = 100, aircraft = 100 }
			assert.equal(table.count(lives), #pve.config.squadRoles)
			for role, life in pairs(lives) do
				assert.same({ role, life, false }, newSquad(role))
			end
			assert.same({ "raid", 999999, false }, newSquad("raid", 999999))

			local regrouping = 0
			for _ = 1, 1000 do
				local squad = squadRow(pve.createSquad({ units = {}, role = "assault" }))
				regrouping = regrouping + (squad.squadRegroupEnabled and 1 or 0)
			end
			assert.near(0.8, regrouping / 1000, 0.06)
			assert.is_false(squadRow(pve.createSquad({ units = {}, role = "aircraft" })).squadRegroupEnabled)
		end)

		it("follow the spawn time option", function()
			newGame({ options = { raptor_spawntimemult = 1.25 } })
			assert.equal(13, pve.config.roleByName.assault.life)
			assert.equal(125, pve.config.roleByName.artillery.life)
		end)

		it("are used again without units, but not while more come", function()
			local first, units = createSquad(2, "raid")
			local filling = pve.createSquad({ units = {}, role = "raid", isFilling = true })
			local third = createSquad(1, "raid")
			assert.same({ 1, 2, 3 }, { first, filling, third })
			assert.equal(4, (createSquad(1, "raid")))

			pve.leaveSquad(units[1])
			assert.equal(5, (createSquad(1, "raid")))
			game:destroyUnit(units[2])
			assert.is_nil(pve.unitTargetPool[first])
			assert.equal(1, (createSquad(1, "raid")))

			pve.finishSquad(filling)
			assert.is_nil(pve.unitTargetPool[filling])
			assert.equal(2, (createSquad(1, "raid")))
		end)

		it("know their units", function()
			local squadID, unitIDs = createSquad(3, "raid")
			local added = createUnits(1)[1]
			pve.addToSquad(squadID, added)
			game:destroyUnit(unitIDs[2])
			game:transferUnit(unitIDs[3], PLAYER_TEAM)
			assert.same({ unitIDs[1], added }, squadRow(squadID).squadUnits)
			assert.same({ [unitIDs[1]] = squadID, [added] = squadID }, pve.unitSquadTable)
			game.env.GG.PvE.HoldUnit(added)
			assert.same({ unitIDs[1] }, squadRow(squadID).squadUnits)
			pve.leaveSquad(added) -- twice, or without a squad
			assert.same({ unitIDs[1] }, squadRow(squadID).squadUnits)
		end)
	end)

	describe("the order queue", function()
		it("orders a squad in the frame it is made in", function()
			local gameFrame = game.gadget.GameFrame
			local unitIDs
			game.gadget.GameFrame = function(...)
				if not unitIDs then
					unitIDs = select(2, createSquad(45, "assault"))
				end
				gameFrame(...)
			end
			local orders = ordersOf(1)
			assert.equal(45, #orders)
			assert.same(unitIDs, orderedUnits(orders))
			assert.same({}, ordersOf(1))
		end)

		it("spreads 160 units over two frames", function()
			local _, unitIDs = createSquad(160, "aircraft")
			assert.equal(100, #ordersOf(1))
			game:runTo(game.frame + 1)
			assert.same(unitIDs, orderedUnits(game.orders))
		end)

		it("orders 100 healers within 30 frames, whatever an order costs", function()
			pve.orderQueue.perFrame = 1
			local _, unitIDs = createSquad(100, "healer", HEALER)
			assert.same(unitIDs, orderedUnits(ordersOf(30)))
		end)

		it("has a unit once", function()
			local _, unitIDs = createSquad(3, "raid")
			pve.queueOrder(unitIDs[2])
			pve.refreshSquad(1)
			assert.equal(3, pve.orderQueue.pending)
			assert.same(unitIDs, orderedUnits(ordersOf(1)))
			pve.queueOrder(unitIDs[2])
			assert.same({ unitIDs[2] }, orderedUnits(ordersOf(1)))
		end)

		it("gives the order that counts when the unit has its turn", function()
			local squadID, unitIDs = createSquad(1, "raid")
			pve.squadCommanderGiveOrders(squadID, 1000, 0, 3000)
			pve.squadCommanderGiveOrders(squadID, 3000, 0, 1000)
			local orders = ordersOf(1)
			assert.equal(1, #orders)
			assertAround(3000, 1000, 256, orders[1])
			assert.equal(unitIDs[1], orders[1].unitID)
		end)

		it("skips who must not get an order, at no cost", function()
			local neutral = {}
			newGame({
				engine = {
					GetUnitNeutral = function(unitID)
						return neutral[unitID] == true
					end,
				},
			})
			local _, unitIDs = createSquad(7, "raid")
			local turret = createUnits(1, TURRET)[1]
			pve.addToSquad(1, turret)
			game.env.GG.PvE.HoldUnit(unitIDs[1])
			neutral[unitIDs[2]] = true
			game:destroyUnit(unitIDs[3])
			game:transferUnit(unitIDs[4], PLAYER_TEAM)
			pve.unitCowardCooldown[unitIDs[5]] = 900
			pve.queueOrder(unitIDs[4]) -- as for a boss that was given away
			pve.orderQueue.perFrame = 2
			assert.same({ unitIDs[6], unitIDs[7] }, orderedUnits(ordersOf(1)))
			assert.same({}, ordersOf(1))
			assert.same({}, pve.orderPending)
		end)

		it("does not mix up a dead unit with a new one of the same ID", function()
			local _, unitIDs = createSquad(1, "raid")
			game:destroyUnit(unitIDs[1])
			game.units[unitIDs[1]].isDead = nil
			game:callin("UnitCreated", unitIDs[1], idOf(RAPTOR), PVE_TEAM)
			game.units[unitIDs[1]].commands = 1
			pve.queueOrder(unitIDs[1])
			game.dead = {}
			assert.equal(1, #ordersOf(1))
		end)

		it("keeps orders on the map", function()
			local squadID = createSquad(40, "assault")
			pve.squadCommanderGiveOrders(squadID, 50, 0, MAP_SIZE - 50)
			local orders = ordersOf(1)
			assert.equal(40, #orders)
			for _, order in ipairs(orders) do
				local x, z = order.params[1], order.params[3]
				assert.is_true(x >= 16 and x <= 50 + 256 and z <= MAP_SIZE - 16 and z >= MAP_SIZE - 50 - 256)
			end
		end)

		it("orders a unit as it joins a squad that is not complete", function()
			local squadID = pve.createSquad({ units = createUnits(1), role = "raid", isFilling = true })
			ordersOf(1)
			local added = createUnits(1)[1]
			pve.addToSquad(squadID, added)
			assert.same({ added }, orderedUnits(ordersOf(1)))
		end)
	end)

	describe("an idle unit", function()
		it("is ordered without its squad", function()
			local _, unitIDs = createSquad(20, "assault")
			ordersOf(1)
			finishOrders({ unitIDs[7] })
			local orders = ordersOf(120) -- two periods: a unit that comes during one is looked at in the next
			assert.same({ unitIDs[7] }, orderedUnits(orders))
			assert.equal(FIGHT, orders[1].cmdID)
			local squad = squadRow(1)
			assertAround(squad.target.x, squad.target.z, 256, orders[1])
		end)

		it("is ordered again when it refused", function()
			local _, unitIDs = createSquad(1, "assault")
			for _ = 1, 3 do
				finishOrders(unitIDs)
				assert.equal(1, #ordersOf(120))
			end
		end)

		it("without a squad has the order of its role", function()
			createUnits(1, RAPTOR)
			createUnits(1, KAMIKAZE)
			createUnits(1, AIRCRAFT)
			createUnits(1, TURRET)
			local held = createUnits(1)[1]
			game.env.GG.PvE.HoldUnit(held)
			local found = {}
			for _, order in ipairs(ordersOf(120)) do
				found[#found + 1] = game.units[order.unitID].def.name .. " " .. order.cmdID
			end
			table.sort(found)
			assert.same({ AIRCRAFT .. " " .. FIGHT, KAMIKAZE .. " " .. MOVE, RAPTOR .. " " .. FIGHT }, found)
		end)

		it("is ordered within a period after a reload, whatever it was before", function()
			local _, unitIDs = createSquad(250, "raid")
			for role, name in pairs({ healer = HEALER, kamikaze = KAMIKAZE, aircraft = AIRCRAFT, artillery = ARTILLERY }) do
				table.append(unitIDs, (select(2, createSquad(5, role, name))))
			end
			table.append(unitIDs, createUnits(5)) -- without a squad
			pve.unitCowardCooldown[unitIDs[1]] = 900
			game.env.GG.PvE.HoldUnit(unitIDs[2]) -- its gadget forgets it in a reload too
			pve.squadCommanderGiveOrders(1, 1000, 0, 1000) -- lost with the queue
			local busy = table.remove(unitIDs)
			finishOrders(unitIDs)
			game.units[busy].commands = 1

			game:reload()
			pve = game.pve
			table.sort(unitIDs)
			assert.same(unitIDs, orderedUnits(ordersOf(60)))
		end)

		it("ends its retreat when it is there or after the cooldown", function()
			local _, unitIDs = createSquad(3, "raid")
			ordersOf(1)
			local cooldown = pve.unitCowardCooldown
			cooldown[unitIDs[1]], cooldown[unitIDs[2]], cooldown[unitIDs[3]] = 900, 900, game.frame + 70
			finishOrders({ unitIDs[1] })
			assert.same({ unitIDs[1] }, orderedUnits(ordersOf(60)))
			assert.same({ [unitIDs[2]] = 900, [unitIDs[3]] = cooldown[unitIDs[3]] }, cooldown)
			assert.is_number(cooldown[unitIDs[3]])
			local orders = ordersOf(120)
			assert.same({ unitIDs[3], unitIDs[3] }, orderedUnits(orders))
			assert.same({ STOP, MOVE }, { orders[1].cmdID, orders[2].cmdID })
			assert.equal(orders[1].frame, orders[2].frame)
			assert.same({ [unitIDs[2]] = 900 }, cooldown)
		end)

		it("goes on fighting when the cooldown ends next to an enemy", function()
			local _, unitIDs = createSquad(2, "raid")
			table.append(unitIDs, createUnits(1)) -- without a squad
			ordersOf(60)
			attackAfterStop(unitIDs)
			for _, unitID in ipairs(unitIDs) do
				pve.unitCowardCooldown[unitID] = game.frame + 10
			end
			local orders = ordersOf(200)
			assert.same(unitIDs, orderedUnits(orders)) -- one order each
			for _, order in ipairs(orders) do
				assert.equal(STOP, order.cmdID)
			end
			assert.same({}, pve.unitCowardCooldown)

			finishOrders(unitIDs) -- the enemy is dead
			orders = ordersOf(120)
			assert.same(unitIDs, orderedUnits(orders))
			for _, order in ipairs(orders) do
				assert.is_true(order.cmdID == MOVE or order.cmdID == FIGHT)
			end
		end)
	end)

	describe("regrouping", function()
		it("starts over 512 elmos from the middle and ends below", function()
			local _, unitIDs = createSquad(4, "assault")
			ordersOf(1)
			for i, unitID in ipairs(unitIDs) do
				moveTo(unitID, i <= 2 and 1500 or 2500, 2000) -- 500 from the middle
			end
			assert.same({}, ordersOf(150))

			moveTo(unitIDs[1], 1300, 2000)
			moveTo(unitIDs[2], 1300, 2000) -- 600 from the middle
			local orders = ordersOf(150)
			assert.same(unitIDs, orderedUnits(orders))
			for _, order in ipairs(orders) do
				assert.equal(MOVE, order.cmdID)
				assertAround(1900, 2000, 256, order)
			end
			assert.is_true(squadRow(1).squadRegrouping)

			moveTo(unitIDs[1], 1800, 2000)
			moveTo(unitIDs[2], 1800, 2000)
			orders = ordersOf(150)
			local target = squadRow(1).target
			assert.same(unitIDs, orderedUnits(orders))
			for _, order in ipairs(orders) do
				assert.equal(FIGHT, order.cmdID)
				assertAround(target.x, target.z, 256, order)
			end
			assert.is_false(squadRow(1).squadRegrouping)
		end)

		it("starts for one unit that is away in any direction", function()
			local _, unitIDs = createSquad(4, "raid")
			for _, away in ipairs({ { 700, 0 }, { -700, 0 }, { 0, 700 }, { 0, -700 } }) do
				moveTo(unitIDs[1], 2000 + away[1], 2000 + away[2]) -- 525 from the middle, the others 175
				pve.refreshSquad(1)
				assert.is_true(squadRow(1).squadRegrouping)
				assert.equal(2000 + away[1] / 4, squadRow(1).goalX)
				assert.equal(2000 + away[2] / 4, squadRow(1).goalZ)
			end
			moveTo(unitIDs[1], 2000 + 600, 2000 + 600) -- 450 on each axis
			pve.refreshSquad(1)
			assert.is_false(squadRow(1).squadRegrouping)
		end)

		it("is not for every squad", function()
			local _, unitIDs = createSquad(2, "raid")
			local _, healers = createSquad(2, "healer", HEALER)
			squadRow(1).squadRegroupEnabled = false
			ordersOf(1)
			moveTo(unitIDs[1], 100, 2000)
			moveTo(healers[1], 100, 2000)
			assert.same({}, ordersOf(150))
		end)

		it("ends when the squad has not long to live", function()
			local _, unitIDs = createSquad(2, "raid")
			moveTo(unitIDs[1], 100, 2000)
			pve.refreshSquad(1)
			assert.is_true(squadRow(1).squadRegrouping)
			ordersOf(1)
			squadRow(1).squadLife = 4
			pve.squadManagerKillerLoop()
			assert.same({}, ordersOf(150))
			pve.squadManagerKillerLoop()
			assert.equal(2, #ordersOf(150))
			assert.is_false(squadRow(1).squadRegrouping)
		end)

		it("goes on to the new middle when a unit has arrived", function()
			local _, unitIDs = createSquad(4, "raid")
			moveTo(unitIDs[1], 600, 2000)
			pve.refreshSquad(1)
			ordersOf(1)
			assert.equal(1650, squadRow(1).goalX)
			moveTo(unitIDs[1], 1000, 2000)
			finishOrders({ unitIDs[2], unitIDs[3] })
			pve.squadSweep.framesLeft, pve.squadSweep.position = 1000, 0 -- only the idle units matter here
			assert.same(unitIDs, orderedUnits(ordersOf(60)))
			assert.equal(1750, squadRow(1).goalX)
		end)

		it("goes on to the new middle when a cooldown ends, unless the unit fights on", function()
			local _, unitIDs = createSquad(4, "raid")
			moveTo(unitIDs[1], 600, 2000)
			pve.refreshSquad(1)
			ordersOf(1)
			moveTo(unitIDs[1], 1000, 2000)
			attackAfterStop({ unitIDs[2] })
			pve.squadSweep.framesLeft, pve.squadSweep.position = 1000, 0 -- only the idle units matter here

			pve.unitCowardCooldown[unitIDs[2]] = game.frame
			assert.same({ unitIDs[2] }, orderedUnits(ordersOf(60)))
			assert.equal(1650, squadRow(1).goalX)

			pve.unitCowardCooldown[unitIDs[3]] = game.frame
			local orders = ordersOf(60)
			assert.equal(STOP, table.remove(orders, 1).cmdID)
			assert.same(unitIDs, orderedUnits(orders))
			assert.equal(1750, squadRow(1).goalX)
		end)
	end)

	describe("targets", function()
		it("are replaced when they are gone", function()
			game:destroyUnit(game.commanderID)
			local solar = game:createUnit("armsolar", 600, 600, PLAYER_TEAM)
			local _, unitIDs = createSquad(5, "raid")
			assert.equal(solar, pve.unitTargetPool[1])
			local oldTarget = squadRow(1).target
			ordersOf(1)
			local mex = game:createUnit("armmex", 3600, 3600, PLAYER_TEAM)
			createSquad(1, "raid")
			pve.unitTargetPool[2] = mex
			local secondTarget = squadRow(2).target
			ordersOf(1)

			game:destroyUnit(solar)
			assert.equal(mex, pve.unitTargetPool[1])
			assert.are_not.equal(oldTarget, squadRow(1).target)
			assert.equal(secondTarget, squadRow(2).target)
			local orders = ordersOf(1)
			assert.same(unitIDs, orderedUnits(orders))
			assertAround(3600, 3600, 256 + 32, orders[1])
		end)

		it("are replaced behind a squad that has none", function()
			game:destroyUnit(game.commanderID)
			createSquad(3, "raid")
			local solar = game:createUnit("armsolar", 600, 600, PLAYER_TEAM)
			local _, unitIDs = createSquad(5, "raid")
			pve.squadSweep.framesLeft, pve.squadSweep.position = 1000, 0 -- it would find one for the first squad
			ordersOf(1)
			assert.same({ [2] = solar }, pve.unitTargetPool)

			local mex = game:createUnit("armmex", 3600, 3600, PLAYER_TEAM)
			game:destroyUnit(solar)
			assert.same({ [2] = mex }, pve.unitTargetPool)
			local orders = ordersOf(1)
			assert.same(unitIDs, orderedUnits(orders))
			for _, order in ipairs(orders) do
				assertAround(3600, 3600, 256 + 32, order)
			end
		end)

		it("are looked for by squads that found none", function()
			game:destroyUnit(game.commanderID)
			createSquad(2, "raid")
			assert.is_nil(pve.unitTargetPool[1])
			assert.is_number(squadRow(1).goalX)
			ordersOf(1)
			local solar = game:createUnit("armsolar", 600, 600, PLAYER_TEAM)
			assert.equal(2, #ordersOf(150))
			assert.equal(solar, pve.unitTargetPool[1])
			assert.same({}, ordersOf(150))
		end)

		it("are weighed by the economy", function()
			local weights = pve.config.targetWeights
			assert.is_nil(weights[idOf("armpw")])
			assert.is_nil(weights[idOf("armdrag")]) -- a wall
			assert.is_number(weights[idOf("armcom")])
			assert.equal(1000, weights[idOf("armsilo")])
			assert.equal(1000, weights[idOf("corfmd")])
			assert.is_true(weights[idOf("armmex")] > 200)
			assert.is_true(weights[idOf("armfus")] > 4 * weights[idOf("armmex")])
			assert.is_true(weights[idOf("armdf")] > 4000) -- the decoy of a fusion, T2
		end)
	end)

	describe("life", function()
		before_each(function()
			pve.burrows[1001], pve.burrows[1002], pve.burrows[1003] = true, true, true
		end)

		it("ends after its waves", function()
			local _, unitIDs = createSquad(8, "raid")
			local filling = pve.createSquad({ units = createUnits(1), role = "raid", life = 1, isFilling = true })
			for _ = 1, 9 do
				pve.squadManagerKillerLoop()
			end
			assert.equal(0, pve.deathQueue.pending)
			pve.squadManagerKillerLoop()
			assert.equal(8, pve.deathQueue.pending)
			pve.squadManagerKillerLoop()
			assert.equal(8, pve.deathQueue.pending)
			assert.is_nil(squadRow(filling).squadExpired)
			game:runTo(game.frame + 1)
			assert.equal(5, #squadRow(1).squadUnits) -- 3 per frame
			game:runTo(game.frame + 2)
			assert.same({}, squadRow(1).squadUnits)
			assert.is_nil(game.units[unitIDs[1]])
			assert.equal(1, #squadRow(filling).squadUnits)
		end)

		it("ends for a few units per frame, but for all within 300 frames", function()
			local function living()
				local count = 0
				for _, squad in ipairs(pve.squadsTable) do
					count = count + #squad.squadUnits
				end
				return count
			end
			for _, case in ipairs({
				{ squads = 8, perFrame = 3, frames = 107 },
				{ squads = 30, perFrame = 4, frames = 300 },
			}) do
				for _ = 1, case.squads do
					createSquad(40, "raid")
				end
				for i = 1, case.squads do
					squadRow(i).squadLife = 1
				end
				pve.squadManagerKillerLoop()
				local left = living()
				assert.equal(case.squads * 40, left)
				for _ = 1, case.frames do
					game:runTo(game.frame + 1)
					local now = living()
					assert.is_true(left - now <= case.perFrame)
					left = now
				end
				assert.equal(0, left)
			end
		end)

		it("does not end with two burrows", function()
			pve.burrows[1003] = nil
			createSquad(2, "raid")
			squadRow(1).squadLife = 1
			pve.squadManagerKillerLoop()
			pve.squadManagerKillerLoop()
			assert.equal(0, pve.deathQueue.pending)
			pve.burrows[1003] = true
			pve.squadManagerKillerLoop()
			assert.equal(2, pve.deathQueue.pending)
		end)

		it("goes on while the squad fights, once a minute for each unit that is hit", function()
			local _, first = createSquad(2, "raid")
			local _, second = createSquad(1, "raid")
			local function setLives(life)
				squadRow(1).squadLife, squadRow(2).squadLife = life, life
			end
			local function lives()
				return { squadRow(1).squadLife, squadRow(2).squadLife }
			end

			game:runTo(3000)
			setLives(2)
			pve.onUnitFought(first[1], second[1])
			assert.same({ 2, 2 }, lives())
			setLives(1)
			pve.onUnitFought(first[1], second[1])
			assert.same({ 1, 1 }, lives())
			pve.onUnitFought(first[2], nil)
			assert.same({ 10, 1 }, lives())
			pve.onUnitFought(game.commanderID, second[1]) -- the squad attacks
			assert.same({ 10, 10 }, lives())

			setLives(-3)
			game:runTo(3000 + 61 * 30)
			pve.onUnitFought(first[1], game.commanderID)
			assert.same({ 10, -3 }, lives())
		end)
	end)

	describe("of scavengers", function()
		local RESURRECT, CAPTURE, REPAIR, STOP
		local CORNERS = { { 200, 200 }, { 3900, 200 }, { 200, 3900 }, { 3900, 3900 } }
		local given ---@type table[] arguments of pve.giveOrder

		local function newScavGame(setup)
			newGame(setup, "scavengers")
			local CMD = game.env.CMD
			RESURRECT, CAPTURE, REPAIR, STOP = CMD.RESURRECT, CMD.CAPTURE, CMD.REPAIR, CMD.STOP
			game:destroyUnit(game.commanderID)
			for _, corner in ipairs(CORNERS) do
				game:createUnit("armsolar", corner[1], corner[2], PLAYER_TEAM)
			end
			given = {}
			local giveOrder = pve.giveOrder
			pve.giveOrder = function(...)
				given[#given + 1] = { ... }
				return giveOrder(...)
			end
		end

		before_each(function()
			newScavGame()
		end)

		it("have a role by their unit, the last one that names it", function()
			local ROLES = {
				armpw_scav = "none",
				armbanth_scav = "none",
				scavengerbossv5_scav = "none",
				armaak_scav = "artillery", -- also a skirmisher and a coward
				squadarmpwt4_scav = "artillery",
				armblade_scav = "aircraft",
				armvadert4_scav = "kamikaze",
				scavmist_scav = "kamikaze",
				armrectr_scav = "healer",
				corcom_scav = "healer",
				legdecomlvl10_scav = "healer",
				armaca_scav = "healer", -- flies, and was an aircraft
				cormandot4_scav = "roamer",
			}
			local found = {}
			for name in pairs(ROLES) do
				local role = pve.config.roleOfDef[idOf(name)]
				found[name] = role and role.name or "none"
			end
			assert.same(ROLES, found)
		end)

		it("live as long as their role says, and gather every time", function()
			for _, case in ipairs({ { 1, 10, 100, 20 }, { 1.25, 13, 125, 25 } }) do
				newScavGame({ options = { scav_spawntimemult = case[1] } })
				local _, short, long, healer = unpack(case)
				local lives = { raid = short, assault = short, artillery = short, roamer = short }
				lives.kamikaze, lives.aircraft, lives.healer = long, long, healer
				local found = {}
				for _, role in ipairs(pve.config.squadRoles) do
					local canRegroup = role.name == "raid" or role.name == "assault"
					for _ = 1, 50 do
						local squad = squadRow(pve.createSquad({ units = {}, role = role.name }))
						found[role.name] = squad.squadLife
						assert.equal(canRegroup, squad.squadRegroupEnabled)
					end
				end
				assert.same(lives, found)
			end
		end)

		it("go up to 256 elmos beside the target of their squad, or of a random one", function()
			local ORDERS = {
				raid = { MOVE, 1 },
				assault = { FIGHT, 1 },
				artillery = { FIGHT, 1 },
				kamikaze = { MOVE, 1 },
				aircraft = { FIGHT, 4 },
				roamer = { MOVE, 4 },
			}
			for role, expected in pairs(ORDERS) do
				local _, unitIDs = createSquad(60, role, "armpw_scav")
				local corners, isSpread = {}, false
				for _, order in ipairs(ordersOf(1)) do
					assert.equal(expected[1], order.cmdID)
					local x, z = order.params[1], order.params[3]
					local cornerX, cornerZ = x < 2048 and 200 or 3900, z < 2048 and 200 or 3900
					assertAround(cornerX, cornerZ, 256 + 32, order)
					isSpread = isSpread or math.abs(x - cornerX) > 64
					corners[cornerX .. " " .. cornerZ] = true
				end
				assert.equal(expected[2], table.count(corners), role)
				assert.is_true(isSpread, role)
				for _, unitID in ipairs(unitIDs) do
					game:destroyUnit(unitID)
				end
			end
		end)

		it("heal: some of three jobs, all wrecks, and then a fight", function()
			local _, unitIDs = createSquad(400, "healer", "armrectr_scav")
			pve.orderQueue.perFrame = 10000
			given = {} -- without the state orders
			ordersOf(1)

			local byUnit = {}
			for _, order in ipairs(given) do
				byUnit[order[1]] = byUnit[order[1]] or {}
				table.insert(byUnit[order[1]], order)
			end
			local jobs = { [RESURRECT] = 0, [CAPTURE] = 0, [REPAIR] = 0 }
			local ranks = { [RESURRECT] = 1, [CAPTURE] = 2, [REPAIR] = 3 }
			for _, unitID in ipairs(unitIDs) do
				local orders = byUnit[unitID]
				assert.same({ unitID, STOP }, orders[1])
				for i = 2, #orders do
					local _, cmdID, x, y, z, radius, options = unpack(orders[i], 1, 7)
					assert.is_true(x ~= nil and y ~= nil and z ~= nil)
					assert.equal(i < #orders and 20000 or nil, radius)
					assert.same({ "shift" }, options)
					if i < #orders - 1 then
						jobs[cmdID] = jobs[cmdID] + 1
						local lastRank = i > 2 and ranks[orders[i - 1][2]] or 0
						assert.is_true(ranks[cmdID] > lastRank)
					end
				end
				assert.equal(RESURRECT, orders[#orders - 1][2])
				assert.equal(FIGHT, orders[#orders][2])
			end
			for _, count in pairs(jobs) do
				assert.near(300, count, 50)
			end
		end)

		it("heal without orders that the engine takes back, at the edges of the map too", function()
			local SAME_PLACE = 17 -- elmos: COMMAND_CANCEL_DIST of CommandAI.cpp
			for _, corner in ipairs({ { 16, 16 }, { MAP_SIZE - 16, 16 }, { 16, MAP_SIZE - 16 } }) do
				game:createUnit("armsolar", corner[1], corner[2], PLAYER_TEAM)
			end
			createSquad(400, "healer", "armrectr_scav")
			pve.orderQueue.perFrame = 10000
			local queues, resurrects = {}, 0
			for _, order in ipairs(ordersOf(1)) do
				if order.cmdID == STOP then
					queues[order.unitID] = {}
				end
				local queue = queues[order.unitID]
				for _, queued in ipairs(queue or {}) do
					if queued.cmdID == order.cmdID then
						local dx = queued.params[1] - order.params[1]
						local dz = queued.params[3] - order.params[3]
						assert.is_true(math.sqrt(dx * dx + dz * dz) >= SAME_PLACE)
					end
				end
				if queue then
					queue[#queue + 1] = order
					resurrects = resurrects + (order.cmdID == RESURRECT and 1 or 0)
				end
			end
			assert.near(700, resurrects, 50)
		end)

		it("heal at the cost of all their orders", function()
			createSquad(200, "healer", "armrectr_scav")
			local frames = 0
			while pve.orderQueue.pending > 0 do
				given = {}
				ordersOf(1)
				assert.is_true(#given < 100 + 6)
				frames = frames + 1
			end
			assert.is_true(frames >= 10 and frames <= 12) -- 5.25 orders for each
		end)

		it("are not needed for the order of a role", function()
			local EXPECTED = {
				armpw_scav = { MOVE },
				armaak_scav = { FIGHT },
				armblade_scav = { FIGHT },
				armvadert4_scav = { MOVE },
				cormandot4_scav = { MOVE },
				armaca_scav = { STOP, "either" },
				corcom_scav = { STOP, "either" },
			}
			local healerEnds = { [MOVE] = 0, [FIGHT] = 0 }
			for name in pairs(EXPECTED) do
				createUnits(20, name)
			end
			ordersOf(120)
			local first, last = {}, {}
			for _, order in ipairs(given) do
				if order[2] ~= game.env.CMD.FIRE_STATE and order[2] < 1000 then
					first[order[1]] = first[order[1]] or order[2]
					last[order[1]] = order[2]
				end
			end
			assert.equal(20 * table.count(EXPECTED), table.count(first))
			for unitID, cmdID in pairs(first) do
				local name = game.units[unitID].def.name
				local expected, lastID = EXPECTED[name], last[unitID]
				if expected[2] then
					healerEnds[lastID] = healerEnds[lastID] + 1
					lastID = "either"
				end
				assert.same({ expected[1], expected[#expected] }, { cmdID, lastID }, name)
			end
			assert.is_true(healerEnds[MOVE] >= 5 and healerEnds[FIGHT] >= 5)
		end)

		it("have a new target when theirs is captured", function()
			local squadID, unitIDs = createSquad(5, "raid", "armpw_scav")
			ordersOf(1)
			for _ = 1, #CORNERS - 1 do
				local target = pve.unitTargetPool[squadID]
				game:transferUnit(target, PVE_TEAM)
				assert.are_not.equal(target, pve.unitTargetPool[squadID])
				assert.equal(PLAYER_TEAM, game.units[pve.unitTargetPool[squadID]].team)
				assert.same(unitIDs, orderedUnits(ordersOf(1)))
			end
		end)

		it("finish their orders before they go for a new target, when their role says so", function()
			local FINISHING = { artillery = true, aircraft = true, kamikaze = true, healer = true }
			for _, role in ipairs(pve.config.squadRoles) do
				local squadID, unitIDs = createSquad(5, role.name, "armrectr_scav")
				ordersOf(1)
				local target = pve.unitTargetPool[squadID]
				game:destroyUnit(target)
				game:createUnit("armsolar", 2000, 200, PLAYER_TEAM)
				if FINISHING[role.name] then
					assert.same({}, ordersOf(130), role.name)
					finishOrders({ unitIDs[3] })
				end
				local ordered = {}
				for _, order in ipairs(ordersOf(FINISHING[role.name] and 61 or 1)) do
					ordered[order.unitID] = true
				end
				assert.same(unitIDs, table.sortedKeys(ordered), role.name)
				-- the next idle one has no reason to disturb the others
				if FINISHING[role.name] then
					finishOrders({ unitIDs[2] })
					ordered = {}
					for _, order in ipairs(ordersOf(61)) do
						ordered[order.unitID] = true
					end
					assert.same({ unitIDs[2] }, table.sortedKeys(ordered), role.name)
				end
				for _, unitID in ipairs(unitIDs) do
					game:destroyUnit(unitID)
				end
			end
		end)

		it("go for every building but walls, all with the same odds", function()
			local weights, highValueTargets = pve.config.targetWeights, pve.config.highValueTargets
			for name, weight in pairs({ armsolar = 1, armfus = 1, armllt = 1, armmine1 = 1 }) do
				assert.equal(weight, weights[idOf(name)], name)
			end
			-- factories have canMove, and were no targets before
			for _, name in ipairs({ "armdrag", "corfort", "armpw", "armcom", "armca", "armlab" }) do
				assert.is_nil(weights[idOf(name)], name)
			end
			assert.is_not_nil(highValueTargets[idOf("armfus")])
			for unitDefID in pairs(highValueTargets) do
				assert.equal(1, weights[unitDefID], UNITS.byID[unitDefID].name)
			end
			assert.equal(0.15, pve.config.highValueChance)
			assert.equal(0.75, pve.config.highValueChanceMax)
		end)
	end)
end)
