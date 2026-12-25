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
	local isOccupied ---@type boolean
	local unitHeight, groundHeight ---@type number, number
	local teleports ---@type table<integer, table>
	local effects ---@type table<integer, table>
	local testedHeights, testedAreas ---@type table<integer, number[]>, table<integer, number[]>

	---@param files string[]|nil besides behaviours
	---@param modeName "raptors"|"scavengers"|nil scavengers have their own behaviours, and no modifiers
	local function newGame(behaviours, config, files, modeName)
		isOccupied, unitHeight, groundHeight, teleports, effects = false, 100, 100, {}, {}
		testedHeights, testedAreas = {}, {}
		game = PveSupport.newGame(modeName or "raptors", {
			files = { "behaviours", unpack(files or {}) },
			config = modeName ~= "scavengers" and function(settings)
				settings.damageMod, settings.healthMod = 3, 4
				settings.raptorBehaviours = behaviours or { ALLOWFRIENDLYFIRE = { [idOf(SPIKER)] = true } }
				for name, value in pairs(config or {}) do
					settings[name] = value
				end
			end or nil,
			engine = {
				GetUnitSeparation = function(unitID, otherID)
					local unit, other = game.units[unitID], game.units[otherID]
					return other and math.sqrt((unit.x - other.x) ^ 2 + (unit.z - other.z) ^ 2)
				end,
				GetUnitPosition = function(unitID)
					local unit = game.units[unitID]
					if unit then
						return unit.x, unitHeight, unit.z
					end
				end,
				GetUnitsInRectangle = function(...)
					testedAreas[#testedAreas + 1] = { ... }
					return isOccupied and { 1 } or {}
				end,
				GetGroundHeight = function(x, z)
					testedHeights[#testedHeights + 1] = { x, z }
					return groundHeight
				end,
				SetUnitPosition = function(unitID, x, z)
					teleports[#teleports + 1] = { unitID, x, z }
				end,
			},
		})
		game.env.GG.ScavengersSpawnEffectUnitDefID = function(...)
			effects[#effects + 1] = { ... }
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
	---@return any order nil without one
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

		it("of a boss goes by its health from the first hit after a reload", function()
			newGame(nil, nil, { "anger", "boss" })
			local boss = game:createUnit("raptor_queen_epic", 2000, 2000, PVE_TEAM)
			game.units[boss].health = game.units[boss].def.health * 0.4
			game:reload()
			pve = game.pve
			assert.equal(game.units[boss].def.health, pve.aliveBossesMaxHealth) -- resistance goes by it
			assert.equal(40, pve.bossHealthPercentage)
			assert.equal(150, (preDamaged(game.commanderID, 100, boss)))
		end)
	end)

	describe("reaction", function()
		local raptor, foe ---@type integer, integer
		local reaction ---@type table

		local FOE_X, FOE_Z = 2000 - 180, 2000 - 240

		-- Of a raptor at 2000, 2000 and a player unit 300 elmos from it
		local function newPair(kind, row)
			reaction = row
			newGame({ [kind] = { [idOf(RAPTOR)] = row } })
			raptor = game:createUnit(RAPTOR, 2000, 2000, PVE_TEAM)
			foe = game:createUnit("armpw", FOE_X, FOE_Z, PLAYER_TEAM)
			game.orders = {}
			testedHeights, testedAreas = {}, {}
		end

		---@return number distance
		local function assertAway(x, z)
			local distance = math.sqrt((x - 2000) ^ 2 + (z - 2000) ^ 2)
			assert.is_true(distance >= 299.99 and distance <= 500.01)
			assert.near(2000 + distance * 0.6, x, 0.01)
			assert.near(2000 + distance * 0.8, z, 0.01)
			return distance
		end

		local function assertAtFoe(x, z)
			assert.is_true(math.abs(x - FOE_X) <= 128 and math.abs(z - FOE_Z) <= 128)
		end

		---@return number distance
		local function assertRetreat(order)
			assert.equal(raptor, order.unitID)
			assert.equal(MOVE, order.cmdID)
			return assertAway(order.params[1], order.params[3])
		end

		local function assertCharge(order)
			assert.equal(raptor, order.unitID)
			assert.equal(MOVE, order.cmdID)
			assertAtFoe(order.params[1], order.params[3])
		end

		it("SKIRMISH: retreats from what it has hit, not from what hit it", function()
			newPair("SKIRMISH", { distance = 400, chance = 1 })
			assert.is_nil(damaged(raptor, foe))
			assertRetreat(damaged(foe, raptor))
			assert.equal(3000 + 900, pve.unitCowardCooldown[raptor])
			assert.is_nil(pve.unitCowardCooldown[foe])
		end)

		it("SKIRMISH: retreats by a quarter more or less than its distance", function()
			newPair("SKIRMISH", { distance = 400, chance = 1 })
			local min, max = math.huge, 0
			for i = 1, 400 do
				pve.gameSeconds = 100 + i * 3
				local distance = assertRetreat(damaged(foe, raptor))
				min, max = math.min(min, distance), math.max(max, distance)
			end
			assert.is_true(min < 310 and max > 490)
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

		it("BERSERK: goes up to 10000 elmos when the row has no distance", function()
			newPair("BERSERK", { chance = 1 })
			game.units[raptor].x, game.units[raptor].z = FOE_X, FOE_Z + 9999
			assertCharge(damaged(raptor, foe))
			game.units[raptor].z = FOE_Z + 10000
			assert.is_nil(damaged(foe, raptor))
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
			assert.is_true(minX >= FOE_X - 256 and minX < FOE_X - 200)
			assert.is_true(maxX <= FOE_X + 256 and maxX > FOE_X + 200)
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

		it("comes from held units too", function()
			for _, kind in ipairs({ "SKIRMISH", "COWARD", "BERSERK" }) do
				newPair(kind, { distance = 400, chance = 1 })
				game.units[raptor].health = 1
				game.env.GG.PvE.HoldUnit(raptor)
				assert.is_true(pve.heldUnits[raptor])
				assert.equal(kind ~= "SKIRMISH", damaged(raptor, foe) ~= nil, kind)
				pve.gameSeconds = 103
				assert.equal(kind ~= "COWARD", damaged(foe, raptor) ~= nil, kind)
			end
		end)

		it("does not come from buildings", function()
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
			local FLAT_RADIUS = { SKIRMISH = 64, COWARD = 64, BERSERK = 128 }

			local function newJumper(kind)
				newPair(kind, { distance = 400, chance = 1, teleport = true, teleportcooldown = 2 })
				game.units[raptor].health = 1
			end

			it("jumps when there is room, and then walks until it can again", function()
				for kind, flatRadius in pairs(FLAT_RADIUS) do
					newJumper(kind)
					local function react()
						if kind == "COWARD" then
							return damaged(raptor, foe)
						end
						return damaged(foe, raptor)
					end

					local order = react()
					assert.equal(STOP, order.cmdID)
					assert.equal(raptor, order.unitID)
					assert.equal(1, #teleports)
					local unitID, x, z = unpack(teleports[1])
					assert.equal(raptor, unitID)
					if kind == "BERSERK" then
						assertAtFoe(x, z)
					else
						assertAway(x, z)
					end
					assert.same({ { idOf(RAPTOR), 2000, 100, 2000 }, { idOf(RAPTOR), x, 100, z } }, effects)
					assert.equal(3060, pve.unitTeleportCooldown[raptor])
					assert.equal(3900, pve.unitCowardCooldown[raptor])

					assert.equal(8, #testedHeights)
					for _, place in ipairs(testedHeights) do
						local distance = math.max(math.abs(place[1] - x), math.abs(place[2] - z))
						assert.near(flatRadius, distance, 0.01, kind)
					end
					assert.equal(1, #testedAreas)
					for i, edge in ipairs({ x - 64, z - 64, x + 64, z + 64 }) do
						assert.near(edge, testedAreas[1][i], 0.01, kind)
					end

					pve.frame, pve.gameSeconds = 3060, 103
					assert.equal(MOVE, react().cmdID)
					pve.frame, pve.gameSeconds = 3061, 106
					assert.equal(STOP, react().cmdID)
					assert.equal(2, #teleports)
				end
			end)

			it("walks when units stand there, or the ground is not flat, or the map ends", function()
				newJumper("SKIRMISH")
				isOccupied = true
				assertRetreat(damaged(foe, raptor))
				isOccupied, groundHeight, pve.gameSeconds = false, 131, 103
				assertRetreat(damaged(foe, raptor))
				groundHeight, pve.gameSeconds = 100, 106
				game.units[raptor].x, game.units[foe].x = 4000, 3700
				local order = damaged(foe, raptor)
				assert.equal(MOVE, order.cmdID)
				assert.equal(4080, order.params[1])
				assert.equal(0, #teleports)
			end)

			it("jumps where the ground is up to 30 elmos higher or lower, and at any depth in water", function()
				for _, heights in ipairs({ { 100, 130 }, { 100, 70 }, { -10, -500 } }) do
					newJumper("SKIRMISH")
					unitHeight, groundHeight = heights[1], heights[2]
					assert.equal(STOP, damaged(foe, raptor).cmdID, groundHeight)
				end
			end)
		end)
	end)

	describe("of scavengers", function()
		local foe ---@type integer

		before_each(function()
			newGame(nil, nil, nil, "scavengers")
			foe = game:createUnit("armpw", 1700, 2000, PLAYER_TEAM)
		end)

		-- Until it reacts, but not for ever: it does with one hit in `odds`
		local function hitOften(unitID, attackerID, odds)
			for _ = 1, odds * 20 do
				local order = damaged(unitID, attackerID)
				if order then
					return order
				end
			end
		end

		it("damage each other too", function()
			local first = game:createUnit("armpw_scav", 2000, 2000, PVE_TEAM)
			local second = game:createUnit("armpw_scav", 2000, 2000, PVE_TEAM)
			assert.equal(100 * pve.config.damageMod / pve.config.healthMod, (preDamaged(first, 100, second)))
		end)

		it("bosses jump away once they are hurt, but not from their meal", function()
			local boss = game:createUnit("scavengerbossv5_scav", 2000, 2000, PVE_TEAM)
			pve.bossIDs[boss] = true
			game.units[boss].health = game.units[boss].def.health * 0.5
			local isEating = true
			pve.mode.isBusy = function(unitID)
				assert.equal(boss, unitID)
				return isEating
			end
			assert.is_nil(hitOften(boss, foe, 1000))
			assert.equal(100, pve.unitReactionsTimeout[boss]) -- it had its try
			assert.is_nil(pve.unitCowardCooldown[boss])

			isEating, pve.gameSeconds = false, 103
			assert.equal(STOP, hitOften(boss, foe, 1000).cmdID)
			assert.equal(1, #teleports)
			local unitID, x, z = unpack(teleports[1])
			assert.equal(boss, unitID)
			assert.is_true(x >= 2000 + 750 * 0.75 - 1 and x <= 2000 + 750 * 1.25 + 1)
			assert.near(2000, z, 1)
			-- 70 seconds, 10 less for each step of the difficulty
			local seconds = 70 - pve.config.difficulty * 10
			assert.equal(3000 + seconds * 30, pve.unitTeleportCooldown[boss])
		end)

		it("decoy commanders keep a distance of 1000 elmos, and jump once a minute", function()
			local decoy = game:createUnit("armdecom_scav", 2000, 2000, PVE_TEAM)
			assert.equal(MOVE, damaged(foe, decoy).cmdID) -- one that it hits
			pve.gameSeconds, game.units[decoy].health = 103, 1
			assert.equal(STOP, damaged(decoy, foe).cmdID)
			assert.is_true(teleports[1][2] >= 2749 and teleports[1][2] <= 3251)
			assert.equal(3000 + 60 * 30, pve.unitTeleportCooldown[decoy])
			pve.gameSeconds = 106
			assert.equal(MOVE, damaged(decoy, foe).cmdID)
		end)

		it("commanders charge from up to 5000 elmos, to a place up to 256 beside the enemy", function()
			local commander = game:createUnit("corcomlvl5_scav", 3700, 2000, PVE_TEAM)
			local farthest = 0
			for i = 1, 60 do
				pve.gameSeconds = 100 + i * 3
				local order = hitOften(commander, foe, 100)
				assert.equal(MOVE, order.cmdID)
				farthest = math.max(farthest, math.abs(order.params[1] - 1700), math.abs(order.params[3] - 2000))
			end
			assert.is_true(farthest > 200 and farthest <= 256)
			game.units[foe].x, pve.gameSeconds = 3700 - 5000, 1000
			assert.is_nil(hitOften(commander, foe, 100))
		end)
	end)
end)
