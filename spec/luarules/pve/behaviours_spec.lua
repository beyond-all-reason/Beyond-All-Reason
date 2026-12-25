local PveSupport = VFS.Include("spec/luarules/pve/support.lua")

local PLAYER_TEAM, PVE_TEAM, GAIA_TEAM = PveSupport.PLAYER_TEAM, PveSupport.PVE_TEAM, PveSupport.GAIA_TEAM
local UNITS = PveSupport.defs()
local RAPTOR = "raptor_land_swarmer_basic_t2_v1"
local SPIKER = "raptor_land_spiker_basic_t2_v1"
local TURRET = "raptor_turret_basic_t2_v1"

local function idOf(name)
	return UNITS.byName[name].id
end

describe("pve behaviours", function()
	local game ---@type PveGame
	local pve ---@type PveContext
	local MOVE, STOP
	local isOccupied, isFlat ---@type boolean, boolean
	local teleports ---@type table[]
	local effects ---@type integer[] unit defs

	local function newGame(behaviours, config)
		isOccupied, isFlat, teleports, effects = false, true, {}, {}
		game = PveSupport.newGame("raptors", {
			files = { "behaviours" },
			config = function(settings)
				settings.damageMod, settings.healthMod = 3, 4
				settings.raptorBehaviours = behaviours or { ALLOWFRIENDLYFIRE = { [idOf(SPIKER)] = true } }
				for name, value in pairs(config or {}) do
					settings[name] = value
				end
			end,
			engine = {
				GetUnitSeparation = function(unitID, otherID)
					local unit, other = game.units[unitID], game.units[otherID]
					return other and math.sqrt((unit.x - other.x) ^ 2 + (unit.z - other.z) ^ 2)
				end,
				GetUnitsInRectangle = function()
					return isOccupied and { 1 } or {}
				end,
				GetGroundHeight = function(x)
					return isFlat and 100 or x
				end,
				SetUnitPosition = function(unitID, x, z)
					teleports[#teleports + 1] = { unitID, x, z }
				end,
			},
		})
		game.env.GG.ScavengersSpawnEffectUnitDefID = function(unitDefID)
			effects[#effects + 1] = unitDefID
		end
		pve = game.pve
		MOVE, STOP = game.env.CMD.MOVE, game.env.CMD.STOP
		pve.resistDamage = function(unitID, damage, weaponDefID, attackerDefID)
			return damage + 0.5
		end
		game:runTo(1)
		pve.frame, pve.gameSeconds = 3000, 100
	end

	-- Of a hit through the gadget, as the engine asks for it
	local function preDamaged(unitID, damage, attackerID)
		local unit, attacker = game.units[unitID], game.units[attackerID]
		return game.gadget:UnitPreDamaged(
			unitID,
			unit.def.id,
			unit.team,
			damage,
			false,
			5,
			nil,
			attackerID,
			attacker and attacker.def.id,
			attacker and attacker.team
		)
	end

	-- Returns the order it caused, if any.
	local function damaged(unitID, attackerID)
		local unit, attacker = game.units[unitID], game.units[attackerID]
		local before = #game.orders
		game.gadget:UnitDamaged(
			unitID,
			unit.def.id,
			unit.team,
			100,
			false,
			5,
			nil,
			attackerID,
			attacker and attacker.def.id,
			attacker and attacker.team
		)
		assert.is_true(#game.orders <= before + 1)
		return game.orders[before + 1]
	end

	describe("damage", function()
		before_each(function()
			newGame()
		end)

		it("goes by the difficulty for what the PvE team deals and takes", function()
			local raptor = game:createUnit(RAPTOR, 2000, 2000, PVE_TEAM)
			assert.same({ 300, 1 }, { preDamaged(game.commanderID, 100, raptor) })
			assert.same({ 25, 1 }, { preDamaged(raptor, 100, game.commanderID) })
			assert.same({ 25, 1 }, { preDamaged(raptor, 100, nil) })
		end)

		it("between others is left alone", function()
			local other = game:createUnit("armpw", 2000, 2000, GAIA_TEAM)
			assert.same({ 100, 1 }, { preDamaged(game.commanderID, 100, other) })
			assert.same({ 100, 1 }, { preDamaged(other, 100, game.commanderID) })
		end)

		it("within the PvE team is only done by the units that may, or by all when the mode allows it", function()
			local raptor = game:createUnit(RAPTOR, 2000, 2000, PVE_TEAM)
			local spiker = game:createUnit(SPIKER, 2000, 2000, PVE_TEAM)
			assert.equal(0, (preDamaged(spiker, 100, raptor)))
			assert.equal(75, (preDamaged(raptor, 100, spiker)))
			pve.config.friendlyFire = true
			assert.equal(75, (preDamaged(spiker, 100, raptor)))
		end)

		it("to a boss is resisted, and of a boss goes by the health of all", function()
			local boss = game:createUnit("raptor_queen_epic", 2000, 2000, PVE_TEAM)
			pve.bossIDs[boss] = true
			assert.same({ 25.5 }, { preDamaged(boss, 100, game.commanderID) })
			for health, dealt in pairs({ [80] = 75, [40] = 150, [20] = 225, [8] = 300, [3] = 600 }) do
				pve.bossHealthPercentage = health
				assert.equal(dealt, (preDamaged(game.commanderID, 100, boss)))
			end

			game.units[boss].team = GAIA_TEAM -- given away
			assert.equal(100.5, (preDamaged(boss, 100, game.commanderID)))
			pve.bossHealthPercentage = 80
			assert.equal(25, (preDamaged(game.commanderID, 100, boss)))
		end)
	end)

	describe("reaction", function()
		local raptor, foe ---@type integer, integer
		local reaction ---@type table

		-- Of a raptor at 2000, 2000 and a player unit west of it
		local function newPair(kind, row)
			reaction = row
			newGame({ [kind] = { [idOf(RAPTOR)] = row } })
			raptor = game:createUnit(RAPTOR, 2000, 2000, PVE_TEAM)
			foe = game:createUnit("armpw", 1700, 2000, PLAYER_TEAM)
			game.orders = {}
		end

		local function assertRetreat(order)
			assert.equal(raptor, order.unitID)
			assert.equal(MOVE, order.cmdID)
			local distance = order.params[1] - 2000 -- straight away from the player unit
			assert.is_true(distance >= 300 and distance <= 500)
			assert.near(2000, order.params[3], 0.01)
		end

		local function assertCharge(order)
			assert.equal(raptor, order.unitID)
			assert.equal(MOVE, order.cmdID)
			assert.is_true(math.abs(order.params[1] - 1700) <= 128)
			assert.is_true(math.abs(order.params[3] - 2000) <= 128)
		end

		it("SKIRMISH: retreats from what it has hit, not from what hit it", function()
			newPair("SKIRMISH", { distance = 400, chance = 1 })
			assert.is_nil(damaged(raptor, foe))
			assertRetreat(damaged(foe, raptor))
			assert.equal(3000 + 900, pve.unitCowardCooldown[raptor])
			assert.is_nil(pve.unitCowardCooldown[foe])
		end)

		it("COWARD: retreats from what hit it once it is hurt", function()
			newPair("COWARD", { distance = 400, chance = 1 })
			assert.is_nil(damaged(foe, raptor))
			game.units[raptor].health = game.units[raptor].def.health * 0.81
			assert.is_nil(damaged(raptor, foe))
			assert.is_nil(pve.unitCowardCooldown[raptor])
			assert.equal(100, pve.unitReactionsTimeout[raptor]) -- it had its try
			pve.gameSeconds = 103
			game.units[raptor].health = game.units[raptor].def.health * 0.79
			assertRetreat(damaged(raptor, foe))
			assert.equal(3000 + 900, pve.unitCowardCooldown[raptor])
		end)

		it("BERSERK: goes to what hit it and to what it has hit", function()
			newPair("BERSERK", { chance = 1 })
			assertCharge(damaged(raptor, foe))
			assertCharge(damaged(foe, raptor))
			pve.gameSeconds = 103
			reaction.distance = 300 -- they are that far from each other
			assert.is_nil(damaged(raptor, foe))
			pve.gameSeconds = 106
			reaction.distance = 301
			assertCharge(damaged(raptor, foe))
		end)

		it("BERSERK: goes to any place around the enemy that the spread allows", function()
			newPair("BERSERK", { chance = 1 })
			pve.config.berserkSpread = 256
			local minX, maxX = math.huge, -math.huge
			for i = 1, 200 do
				pve.gameSeconds = 100 + i * 3
				local x = damaged(raptor, foe).params[1]
				minX, maxX = math.min(minX, x), math.max(maxX, x)
			end
			assert.is_true(minX >= 1444 and minX < 1500)
			assert.is_true(maxX <= 1956 and maxX > 1900)
		end)

		it("comes once in two seconds for each unit that is hit", function()
			newPair("BERSERK", { chance = 1 })
			assert.is_not_nil(damaged(raptor, foe))
			pve.gameSeconds = 101
			assert.is_nil(damaged(raptor, foe))
			pve.gameSeconds = 102
			assert.is_nil(damaged(raptor, foe))
			pve.gameSeconds = 102.1
			assert.is_not_nil(damaged(raptor, foe))
			assert.is_nil(pve.unitReactionsTimeout[foe])
			local other = game:createUnit("armpw", 1700, 2000, PLAYER_TEAM)
			assert.is_not_nil(damaged(foe, raptor))
			assert.is_nil(damaged(foe, raptor))
			assert.is_not_nil(damaged(other, raptor))
		end)

		it("comes with its chance, and the other one may come when it does not", function()
			newGame({
				COWARD = { [idOf(RAPTOR)] = { distance = 400, chance = 0.25 } },
				BERSERK = { [idOf(RAPTOR)] = { chance = 0.5 } },
			})
			raptor = game:createUnit(RAPTOR, 2000, 2000, PVE_TEAM)
			foe = game:createUnit("armpw", 1700, 2000, PLAYER_TEAM)
			game.units[raptor].health = 1
			local retreats, charges = 0, 0
			for i = 1, 4000 do
				pve.gameSeconds = 100 + i * 3
				local order = damaged(raptor, foe)
				if order and order.params[1] > 2000 then
					retreats = retreats + 1
				elseif order then
					charges = charges + 1
				end
			end
			assert.near(1000, retreats, 150)
			assert.near(1500, charges, 150)
		end)

		it("comes only from units of the PvE team against others", function()
			for _, kind in ipairs({ "SKIRMISH", "COWARD", "BERSERK" }) do
				newPair(kind, { distance = 400, chance = 1 })
				local friend = game:createUnit(RAPTOR, 1700, 2000, PVE_TEAM)
				local owned = game:createUnit(RAPTOR, 1700, 2000, PLAYER_TEAM)
				game.units[raptor].health, game.units[owned].health, game.units[friend].health = 1, 1, 1
				game.orders = {}
				assert.is_nil(damaged(raptor, friend), kind)
				assert.is_nil(damaged(raptor, nil), kind)
				assert.is_nil(damaged(owned, foe), kind)
				assert.is_nil(damaged(foe, owned), kind)
				pve.bossIDs[owned] = true -- a boss that was given away
				assert.is_nil(damaged(owned, foe), kind)
				assert.is_nil(next(pve.unitReactionsTimeout), kind)
				local order = damaged(owned, raptor)
				assert.equal(kind ~= "COWARD" and raptor or nil, order and order.unitID)
			end
		end)

		it("does not come from held units and from buildings", function()
			newPair("BERSERK", { chance = 1 })
			pve.heldUnits[raptor] = true
			assert.is_nil(damaged(raptor, foe))
			assert.is_nil(damaged(foe, raptor))
			newGame({ BERSERK = { [idOf(TURRET)] = { chance = 1 } } })
			local turret = game:createUnit(TURRET, 2000, 2000, PVE_TEAM)
			foe = game:createUnit("armpw", 1700, 2000, PLAYER_TEAM)
			assert.is_nil(damaged(turret, foe))
			assert.is_nil(damaged(foe, turret))
		end)

		it("does not come where the other unit is gone already", function()
			for _, kind in ipairs({ "COWARD", "BERSERK" }) do
				newPair(kind, { distance = 400, chance = 1 })
				game.units[raptor].health = 1
				local gone = foe
				local def, team = game.units[gone].def, game.units[gone].team
				game.units[gone] = nil
				game.gadget:UnitDamaged(raptor, idOf(RAPTOR), PVE_TEAM, 5, false, 5, nil, gone, def.id, team)
				assert.equal(0, #game.orders)
			end
		end)

		describe("with a teleport", function()
			it("jumps when there is room, and then walks until it can again", function()
				for _, kind in ipairs({ "SKIRMISH", "BERSERK" }) do
					newPair(kind, { distance = 400, chance = 1, teleport = true, teleportcooldown = 2 })
					local order = damaged(foe, raptor)
					assert.equal(STOP, order.cmdID)
					assert.equal(raptor, order.unitID)
					assert.equal(1, #teleports)
					assert.equal(raptor, teleports[1][1])
					assert.is_true(math.abs(teleports[1][2] - (kind == "SKIRMISH" and 2400 or 1700)) <= 128)
					assert.near(2000, teleports[1][3], 128)
					assert.same({ idOf(RAPTOR), idOf(RAPTOR) }, effects)
					assert.equal(3060, pve.unitTeleportCooldown[raptor])
					assert.equal(3900, pve.unitCowardCooldown[raptor])

					pve.frame, pve.gameSeconds = 3060, 103
					assert.equal(MOVE, damaged(foe, raptor).cmdID)
					pve.frame, pve.gameSeconds = 3061, 106
					assert.equal(STOP, damaged(foe, raptor).cmdID)
					assert.equal(2, #teleports)
				end
			end)

			it("walks when units stand there, or the ground is not flat, or the map ends", function()
				newPair("SKIRMISH", { distance = 400, chance = 1, teleport = true, teleportcooldown = 2 })
				isOccupied = true
				assertRetreat(damaged(foe, raptor))
				isOccupied, isFlat, pve.gameSeconds = false, false, 103
				assertRetreat(damaged(foe, raptor))
				isFlat, pve.gameSeconds = true, 106
				game.units[raptor].x, game.units[foe].x = 4000, 3700
				local order = damaged(foe, raptor)
				assert.equal(MOVE, order.cmdID)
				assert.equal(4080, order.params[1])
				assert.equal(0, #teleports)
			end)
		end)
	end)
end)
