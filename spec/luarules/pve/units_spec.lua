local PveSupport = VFS.Include("spec/luarules/pve/support.lua")
local SetListUtilities = require("common/SetList")

local PLAYER_TEAM, PVE_TEAM, GAIA_TEAM = PveSupport.PLAYER_TEAM, PveSupport.PVE_TEAM, PveSupport.GAIA_TEAM
local UNITS = PveSupport.defs()
local RAPTOR = "raptor_land_swarmer_basic_t2_v1"
local TURRET = "raptor_turret_basic_t2_v1"
local HIVE = "raptor_hive"
local QUEEN = "raptor_queen_epic"

local function idOf(name)
	return UNITS.byName[name].id
end

describe("pve units", function()
	local game ---@type PveGame
	local pve ---@type PveContext

	local function newGame(setup, modeName)
		setup = setup or {}
		setup.files = {}
		game = PveSupport.newGame(modeName or "raptors", setup)
		pve = game.pve
	end

	before_each(function()
		newGame()
	end)

	describe("orders", function()
		local given ---@type table[]

		before_each(function()
			given = {}
			newGame({
				engine = {
					GiveOrderToUnit = function(unitID, cmdID, params, options)
						given[#given + 1] = { unitID, cmdID, params, options }
					end,
				},
			})
		end)

		it("stay on the map", function()
			local MOVE = game.env.CMD.MOVE
			pve.giveOrder(7, MOVE, -300, 5, 5000)
			pve.giveOrder(7, MOVE, 4095, 5, 0)
			pve.giveOrder(7, MOVE, 1000, 5, 2000)
			assert.same({
				{ 7, MOVE, { 16, 5, 4080 }, 0 },
				{ 7, MOVE, { 4080, 5, 16 }, 0 },
				{ 7, MOVE, { 1000, 5, 2000 }, 0 },
			}, given)
		end)

		it("have the params of their kind", function()
			local CMD = game.env.CMD
			pve.giveOrder(7, CMD.REPAIR, 100, 5, 200, 900, { "shift" })
			pve.giveOrder(7, CMD.FIGHT, 100, 5, 200)
			pve.giveOrder(7, CMD.FIRE_STATE, 3)
			pve.giveOrder(7, CMD.STOP)
			assert.same({
				{ 7, CMD.REPAIR, { 100, 5, 200, 900 }, { "shift" } },
				{ 7, CMD.FIGHT, { 100, 5, 200 }, 0 },
				{ 7, CMD.FIRE_STATE, { 3 }, 0 },
				{ 7, CMD.STOP, {}, 0 },
			}, given)
		end)

		it("set the states of a new unit where the def asks for it", function()
			local defs = VFS.Include("spec/support/pve_spawner.lua").withUnits(UNITS, {
				tweaked_beast = { speed = 50, canmove = true, firestate = 2 },
				hidden_beast = { speed = 50, canmove = true, firestate = 3, cancloak = true },
			})
			newGame({
				defs = defs,
				engine = {
					GiveOrderToUnit = function(unitID, cmdID, params)
						given[#given + 1] = { unitID, cmdID, params }
					end,
				},
			})
			game:createUnit(RAPTOR, 2000, 2000, PVE_TEAM)
			game:createUnit("tweaked_beast", 2000, 2000, PLAYER_TEAM)
			game:createUnit("hidden_beast", 2000, 2000, PLAYER_TEAM)
			assert.same({}, given)
			local tweaked = game:createUnit("tweaked_beast", 2000, 2000, PVE_TEAM)
			local hidden = game:createUnit("hidden_beast", 2000, 2000, PVE_TEAM)
			assert.same({
				{ tweaked, game.env.CMD.FIRE_STATE, { 3 } },
				{ hidden, game.env.GameCMD.WANT_CLOAK, { 1 } },
			}, given)
		end)
	end)

	describe("creation", function()
		it("leaves 200 slots to the units that may use them", function()
			game:runTo(1) -- the start units are gone
			game.maxUnits = 203
			local made = {}
			for i = 1, 5 do
				made[i] = pve.createUnit(idOf(RAPTOR), 2000, 2000, 2000) ~= nil
			end
			assert.same({ true, true, true, false, false }, made)
			assert.is_number(pve.createUnit(idOf(HIVE), 2000, 2000, 2000, nil, true))

			game.maxUnits = 4 -- read once per second
			assert.is_number(pve.createUnit(idOf(HIVE), 2000, 2000, 2000, nil, true))
			game:runTo(31)
			assert.is_nil(pve.createUnit(idOf(HIVE), 2000, 2000, 2000, nil, true))
		end)

		it("knows how many units have room", function()
			game:runTo(1) -- the start units are gone
			game.maxUnits = 203
			assert.equal(3, pve.getFreeSlots())
			assert.equal(203, pve.getFreeSlots(true))
			for _ = 1, 5 do
				game:createUnit(RAPTOR, 2000, 2000, PVE_TEAM)
			end
			assert.equal(0, pve.getFreeSlots())
		end)

		it("respects the type limits", function()
			game.env.GG.UnitTypeLimits.IsAtLimit = function(teamID, unitDefID)
				return teamID == PVE_TEAM and unitDefID == idOf(TURRET)
			end
			assert.is_nil(pve.createUnit(idOf(TURRET), 2000, 2000, 2000))
			assert.is_number(pve.createUnit(idOf(RAPTOR), 2000, 2000, 2000))
		end)

		it("takes the facing it is given", function()
			local facings = {}
			for _ = 1, 100 do
				facings[game.created[pve.createUnit(idOf(RAPTOR), 2000, 2000, 2000)].facing] = true
			end
			assert.same({ [0] = true, true, true, true }, facings)
			assert.equal(2, game.created[pve.createUnit(idOf(RAPTOR), 2000, 2000, 2000, 2)].facing)
		end)

		it("returns nothing for a unit that died on its creation", function()
			local unitCreated = game.gadget.UnitCreated
			game.gadget.UnitCreated = function(self, unitID, ...)
				unitCreated(self, unitID, ...)
				game:destroyUnit(unitID)
			end
			assert.is_nil(pve.createUnit(idOf(RAPTOR), 2000, 2000, 2000))
			assert.equal(0, pve.mobileUnits.count)
		end)

		it("gives experience by boss anger", function()
			local given = {}
			game.env.Spring.SetUnitExperience = nil
			newGame({
				engine = {
					SetUnitExperience = function(unitID, xp)
						given[#given + 1] = xp
						assert.equal(7, unitID)
					end,
				},
			})
			pve.config.maxXP = 3
			pve.setPveXP(7)
			assert.same({ 0 }, given)
			pve.bossAnger = 50
			local highest = 0
			for i = 2, 300 do
				pve.setPveXP(7)
				highest = math.max(highest, given[i])
			end
			assert.is_true(highest > 1.4 and highest <= 1.5001)
		end)
	end)

	it("kills a unit once", function()
		local unitID = game:createUnit(RAPTOR, 2000, 2000, PVE_TEAM)
		assert.is_true(pve.killUnit(unitID, false, true))
		assert.is_false(pve.killUnit(unitID, false, true))
		game:runTo(2)
		assert.is_false(pve.killUnit(unitID, false, true))
	end)

	it("kills only the queued units that are still in an expired squad", function()
		local member, freed, other = 0, 0, 0
		member = game:createUnit(RAPTOR, 2000, 2000, PVE_TEAM)
		freed = game:createUnit(RAPTOR, 2000, 2000, PVE_TEAM)
		other = game:createUnit(RAPTOR, 2000, 2000, PVE_TEAM)
		pve.squadsTable[1] = { squadUnits = { member }, squadExpired = true }
		pve.squadsTable[2] = { squadUnits = { other } }
		pve.unitSquadTable[member], pve.unitSquadTable[other] = 1, 2
		assert.equal(0, pve.killQueued(freed))
		assert.equal(0, pve.killQueued(other))
		assert.is_nil(pve.killQueued(member))
		assert.is_true(game.units[member].isDead)
		assert.same({ selfDestruct = true, reclaimed = false }, game.kills[member])
		assert.is_nil(game.units[freed].isDead)
		assert.is_nil(game.units[other].isDead)
	end)

	describe("captures", function()
		it("take a unit once, by capture and not as a gift, while there is a slot for it", function()
			local transfers = {}
			newGame({
				engine = {
					TransferUnit = function(unitID, newTeam, given)
						transfers[#transfers + 1] = { unitID, newTeam, given }
						game:transferUnit(unitID, newTeam)
					end,
				},
			}, "scavengers")
			game:runTo(1) -- the start units are gone
			local first = game:createUnit("armpw", 2000, 2000, PLAYER_TEAM)
			local second = game:createUnit("armpw", 2000, 2000, GAIA_TEAM)
			local dead = game:createUnit("armpw", 2000, 2000, PLAYER_TEAM)
			game:destroyUnit(dead)
			assert.is_true(pve.takeUnit(first))
			assert.same({ { first, PVE_TEAM, false } }, transfers)
			assert.is_false(pve.takeUnit(dead))
			game.maxUnits = 1
			game:runTo(31)
			assert.is_false(pve.takeUnit(second))
			assert.equal(1, #transfers)
		end)

		it("say when the unit was refused, or died with the change of its team", function()
			local tank = game:createUnit("armpw", 2000, 2000, PLAYER_TEAM)
			game.gadget.AllowUnitTransfer = function()
				return false
			end
			assert.is_false(pve.takeUnit(tank))
			game.gadget.AllowUnitTransfer = nil
			local unitGiven = game.gadget.UnitGiven
			game.gadget.UnitGiven = function(self, unitID, ...)
				unitGiven(self, unitID, ...)
				game:destroyUnit(unitID)
			end
			assert.is_false(pve.takeUnit(tank))
		end)
	end)

	describe("replacements", function()
		it("stand where the old unit stood", function()
			local old = game:createUnit("armpw", 1234, 2345, PVE_TEAM, 3)
			local new = pve.replaceUnit(old, idOf(RAPTOR)) --[[@as UnitID]]
			assert.is_true(game.units[old].isDead)
			assert.same({ selfDestruct = true, reclaimed = true }, game.kills[old])
			local created = game.created[new]
			assert.same({ RAPTOR, PVE_TEAM, 1234, 2345, 3 }, {
				created.name,
				created.team,
				created.x,
				created.z,
				created.facing,
			})
			assert.same({ new }, pve.mobileUnits.list)
		end)

		it("can be nothing at all", function()
			local old = game:createUnit("armpw", 2000, 2000, PVE_TEAM)
			local created = #game.created
			assert.is_nil(pve.replaceUnit(old))
			assert.is_true(game.units[old].isDead)
			assert.equal(created, #game.created)
		end)

		it("come only for a living unit of the team, and not without a free slot", function()
			local old = game:createUnit("armpw", 2000, 2000, PVE_TEAM)
			local tank = game:createUnit("armpw", 2000, 2000, PLAYER_TEAM)
			game.maxUnits = 1
			assert.is_nil(pve.replaceUnit(old, idOf(RAPTOR)))
			assert.is_nil(game.units[old].isDead)
			game.maxUnits = 1000
			game:runTo(30) -- the cap is read again
			assert.is_nil(pve.replaceUnit(tank, idOf(RAPTOR)))
			assert.is_nil(game.units[tank].isDead)
			game:destroyUnit(old)
			assert.is_nil(pve.replaceUnit(old, idOf(RAPTOR)))
		end)

		it("come also at their type limit", function()
			local old = game:createUnit("armpw", 2000, 2000, PVE_TEAM)
			game.typeLimits[idOf(RAPTOR)] = 0
			local new = pve.replaceUnit(old, idOf(RAPTOR)) --[[@as UnitID]]
			assert.is_true(game.units[old].isDead)
			assert.equal(RAPTOR, game.created[new].name)
		end)
	end)

	it("leave out one that another gadget destroyed on its creation", function()
		local created = game.gadget.UnitCreated
		game.gadget.UnitCreated = function(self, unitID, ...)
			game:destroyUnit(unitID)
			created(self, unitID, ...)
		end
		pve.captureCandidates = SetListUtilities.NewSetList()
		local solar = game:createUnit("armsolar", 600, 600, PLAYER_TEAM)
		game:createUnit("armpw", 2000, 2000, PVE_TEAM)
		assert.same({}, pve.captureCandidates.list)
		assert.same({}, pve.mobileUnits.list)
		for _ = 1, 50 do
			assert.is_not.equal(solar, (select(4, pve.getRandomEnemyPos())))
		end
	end)

	it("knows which units are its own", function()
		local unitID = game:createUnit(RAPTOR, 2000, 2000, PVE_TEAM)
		assert.is_true(pve.isPveUnit(unitID))
		assert.is_false(pve.isPveUnit(game.commanderID))
		assert.is_false(pve.isPveUnit(nil))
		assert.is_false(pve.isPveUnit(999))
		game:destroyUnit(unitID)
		assert.is_false(pve.isPveUnit(unitID))
	end)

	describe("targets", function()
		local function shareOfTargets(tries)
			local picked = {}
			for _ = 1, tries or 300 do
				local x, y, z, target = pve.getRandomEnemyPos()
				assert.is_true(type(x) == "number" and type(y) == "number" and type(z) == "number")
				if target then
					local unit = game.units[target]
					assert.is_true(math.abs(x - unit.x) <= 32 and math.abs(z - unit.z) <= 32)
				end
				picked[target or "none"] = (picked[target or "none"] or 0) + 1
			end
			return picked
		end

		it("are the buildings and commanders of players", function()
			local solar = game:createUnit("armsolar", 600, 600, PLAYER_TEAM)
			game:createUnit("armpw", 700, 600, PLAYER_TEAM)
			game:createUnit("armdrag", 800, 600, PLAYER_TEAM)
			game:createUnit("armfus", 900, 600, GAIA_TEAM)
			game:createUnit(TURRET, 3000, 600, PVE_TEAM)
			local picked = shareOfTargets()
			assert.is_true(picked[solar] > 0 and picked[game.commanderID] > 0)
			assert.equal(300, picked[solar] + picked[game.commanderID])
		end)

		it("follow the team of a unit", function()
			game:destroyUnit(game.commanderID)
			assert.same({ none = 20 }, shareOfTargets(20))
			local ruin = game:createUnit("armfus", 900, 600, GAIA_TEAM)
			assert.same({ none = 20 }, shareOfTargets(20))
			game:transferUnit(ruin, PLAYER_TEAM)
			assert.same({ [ruin] = 20 }, shareOfTargets(20))
			game:transferUnit(ruin, PVE_TEAM)
			assert.same({ none = 20 }, shareOfTargets(20))
			game:transferUnit(ruin, PLAYER_TEAM)
			assert.same({ [ruin] = 20 }, shareOfTargets(20))
			game:transferUnit(ruin, GAIA_TEAM)
			assert.same({ none = 20 }, shareOfTargets(20))
		end)

		it("come by the weights of the config", function()
			local solars, mex = {}, nil
			newGame({
				config = function(config)
					config.targetWeights = { [idOf("armsolar")] = 1, [idOf("armmex")] = 6 }
				end,
			})
			for i = 1, 4 do
				solars[i] = game:createUnit("armsolar", 600 * i, 600, PLAYER_TEAM)
			end
			mex = game:createUnit("armmex", 600, 1600, PLAYER_TEAM)
			local picked = shareOfTargets(3000)
			assert.is_nil(picked[game.commanderID])
			assert.near(0.6, picked[mex] / 3000, 0.05)
			for i = 1, 4 do
				assert.near(0.1, picked[solars[i]] / 3000, 0.03)
			end
		end)

		it("have the economic weights of the raptors", function()
			-- 1 + metal extractor 200; 1 + energy 20; T2 fusion (1 + 750) * 2 * 2 by its def
			local mex = game:createUnit("armmex", 600, 1600, PLAYER_TEAM)
			local fusion = UNITS.byName.armfus
			local fusionID = game:createUnit("armfus", 900, 1600, PLAYER_TEAM)
			local fusionWeight = (1 + fusion.energyMake) * tonumber(fusion.customParams.techlevel) * 2
			game:destroyUnit(game.commanderID)
			local mexWeight = 201 + math.max(0, UNITS.byName.armmex.energyMake)
			local picked = shareOfTargets(3000)
			assert.near(mexWeight / (mexWeight + fusionWeight), (picked[mex] or 0) / 3000, 0.02)
			assert.equal(3000, picked[mex] + picked[fusionID])
		end)

		it(
			"are buildings of any kind for scavengers, one of high value the more often the more of them stand",
			function()
				newGame({}, "scavengers")
				game:createUnit("armdrag", 800, 600, PLAYER_TEAM)
				game:createUnit("armfus", 900, 600, GAIA_TEAM)
				for i = 1, 9 do
					game:createUnit("armsolar", 300 * i, 600, PLAYER_TEAM)
				end
				assert.is_nil(shareOfTargets()[game.commanderID])
				local fusions, shares = {}, { 0.15 + 0.85 * 0.1, 0.3 + 0.7 * 2 / 11 }
				for i = 1, 2 do
					fusions[i] = game:createUnit("armfus", 300 * i, 1600, PLAYER_TEAM)
					local picked, count = shareOfTargets(3000), 0
					for _, unitID in ipairs(fusions) do
						count = count + (picked[unitID] or 0)
					end
					assert.near(shares[i], count / 3000, 0.04)
				end
				for i = 3, 10 do
					fusions[i] = game:createUnit("armfus", 300 * i, 1600, PLAYER_TEAM)
				end
				local picked, count = shareOfTargets(3000), 0
				for _, unitID in ipairs(fusions) do
					count = count + (picked[unitID] or 0)
				end
				assert.near(0.75 + 0.25 * 10 / 19, count / 3000, 0.04)

				for _, unitID in ipairs(fusions) do
					game:destroyUnit(unitID)
				end
				picked = shareOfTargets()
				for _, unitID in ipairs(fusions) do
					assert.is_nil(picked[unitID])
				end
			end
		)

		it("are no longer of high value when they are gone", function()
			newGame({}, "scavengers")
			for i = 1, 9 do
				game:createUnit("armsolar", 300 * i, 600, PLAYER_TEAM)
			end
			local fusions = {}
			for i = 1, 3 do
				fusions[i] = game:createUnit("armfus", 300 * i, 1600, PLAYER_TEAM)
			end
			game:destroyUnit(fusions[1])
			game:transferUnit(fusions[2], PVE_TEAM)
			local picked = shareOfTargets(3000)
			assert.is_nil(picked[fusions[1]])
			assert.is_nil(picked[fusions[2]])
			assert.near(0.15 + 0.85 * 0.1, picked[fusions[3]] / 3000, 0.04)
		end)

		it("are found when nearly everything is neutral", function()
			local neutral = {}
			newGame({
				engine = {
					GetUnitNeutral = function(unitID)
						return neutral[unitID] == true
					end,
				},
			})
			for i = 1, 20 do
				neutral[game:createUnit("armafus", 200 * i, 600, PLAYER_TEAM)] = true
			end
			assert.same({ [game.commanderID] = 50 }, shareOfTargets(50))
			neutral[game.commanderID] = true
			assert.same({ none = 50 }, shareOfTargets(50))
		end)

		it("tell the squads when they are gone", function()
			local gone = {}
			pve.refreshSquadsTargeting = function(unitID)
				gone[#gone + 1] = unitID
			end
			local solar = game:createUnit("armsolar", 600, 600, PLAYER_TEAM)
			local mex = game:createUnit("armmex", 600, 1600, PLAYER_TEAM)
			local tank = game:createUnit("armpw", 600, 1600, PLAYER_TEAM)
			game:destroyUnit(tank)
			game:destroyUnit(solar)
			game:transferUnit(mex, PVE_TEAM)
			assert.same({ solar, mex }, gone)
		end)
	end)

	it("forgets everything about a unit", function()
		local left = {}
		pve.leaveSquad = function(unitID)
			left[#left + 1] = unitID
		end
		local forgotten = {}
		pve.forgetBurrow = function(unitID)
			forgotten[#forgotten + 1] = unitID
			pve.burrows[unitID] = nil
		end
		local tables = {
			pve.heldUnits,
			pve.orderPending,
			pve.unitCowardCooldown,
			pve.unitTeleportCooldown,
			pve.unitReactionsTimeout,
			pve.unitLifetimeResetTimeout,
		}
		local function fill(unitID)
			for _, tbl in ipairs(tables) do
				tbl[unitID] = 1
			end
		end
		local function assertForgotten()
			for _, tbl in ipairs(tables) do
				assert.is_nil(next(tbl))
			end
			assert.equal(0, pve.mobileUnits.count)
		end

		local raptor = game:createUnit(RAPTOR, 2000, 2000, PVE_TEAM)
		assert.same({ raptor }, pve.mobileUnits.list)
		fill(raptor)
		game:destroyUnit(raptor)
		assertForgotten()

		local hive = game:createUnit(HIVE, 2000, 2000, PVE_TEAM)
		pve.burrows[hive], pve.bossIDs[hive] = true, true
		fill(hive)
		game:transferUnit(hive, PLAYER_TEAM)
		assertForgotten()
		assert.same({ raptor, hive }, left)
		assert.same({ hive }, forgotten)
		assert.same({ [hive] = true }, pve.bossIDs) -- it counts until it dies

		fill(game.commanderID) -- player units have reactions too
		game:destroyUnit(game.commanderID)
		assertForgotten()
	end)

	it("lists only units that can move, and no held ones", function()
		game:createUnit(TURRET, 2000, 2000, PVE_TEAM)
		local first = game:createUnit(RAPTOR, 2000, 2000, PVE_TEAM)
		local second = game:createUnit(RAPTOR, 2000, 2000, PVE_TEAM)
		local left = {}
		pve.leaveSquad = function(unitID)
			left[#left + 1] = unitID
		end
		game.env.GG.PvE.HoldUnit(first)
		game.env.GG.PvE.HoldUnit(game.commanderID)
		assert.same({ first }, left)
		assert.same({ second }, pve.mobileUnits.list)
		assert.same({ [first] = true }, pve.heldUnits)
	end)

	it("asks the mode about a unit that joins", function()
		local joined, isReplaced = {}, true
		pve.mode.onUnitJoined = function(unitID, unitDefID, wasCaptured)
			joined[#joined + 1] = { unitID, unitDefID, wasCaptured }
			return isReplaced
		end
		local raptor = game:createUnit(RAPTOR, 2000, 2000, PVE_TEAM)
		local tank = game:createUnit("armpw", 2000, 2000, PLAYER_TEAM)
		assert.equal(0, pve.mobileUnits.count)
		isReplaced = false
		game:transferUnit(tank, PVE_TEAM)
		assert.same({ { raptor, idOf(RAPTOR), false }, { tank, idOf("armpw"), true } }, joined)
		assert.same({ tank }, pve.mobileUnits.list)
	end)

	it("tells the mode about every unit that it forgets", function()
		local forgotten = {}
		pve.mode.forgetUnit = function(unitID)
			forgotten[#forgotten + 1] = unitID
		end
		local first = game:createUnit(RAPTOR, 2000, 2000, PVE_TEAM)
		local second = game:createUnit(RAPTOR, 2000, 2000, PVE_TEAM)
		game:destroyUnit(first)
		game:transferUnit(second, PLAYER_TEAM)
		game:destroyUnit(game.commanderID)
		assert.same({ first, second, game.commanderID }, forgotten)
	end)

	it("keeps the list of a mode that captures", function()
		pve.captureCandidates = VFS.Include("common/SetList.lua").NewSetList()
		local tank = game:createUnit("armpw", 2000, 2000, PLAYER_TEAM)
		local ruin = game:createUnit("armfus", 900, 600, GAIA_TEAM)
		game:createUnit(RAPTOR, 2000, 2000, PVE_TEAM)
		assert.same({ tank, ruin }, pve.captureCandidates.list)
		game:transferUnit(tank, PVE_TEAM)
		assert.same({ ruin }, pve.captureCandidates.list)
		game:transferUnit(tank, PLAYER_TEAM)
		game:destroyUnit(ruin)
		assert.same({ tank }, pve.captureCandidates.list)
	end)

	it("finds its units, burrows, bosses and targets again after a reload", function()
		newGame({ options = { raptor_difficulty = "epic" } })
		game:runTo(100)
		local raptor = game:createUnit(RAPTOR, 2000, 2000, PVE_TEAM)
		local hive = game:createUnit(HIVE, 2000, 2000, PVE_TEAM)
		local queen = game:createUnit(QUEEN, 2000, 2000, PVE_TEAM)
		local solar = game:createUnit("armsolar", 600, 600, PLAYER_TEAM)
		game:createUnit("armfus", 600, 900, GAIA_TEAM)
		for _, name in ipairs({ RAPTOR, HIVE, QUEEN }) do
			game:destroyUnit(game:createUnit(name, 2000, 2000, PVE_TEAM)) -- still dying at the reload
		end
		game:destroyUnit(game.commanderID)
		game.rulesParams.raptorQueensKilled = 2
		game:reload()
		pve = game.pve
		assert.same({ raptor, queen }, pve.mobileUnits.list)
		assert.same({ [hive] = true }, pve.burrows)
		assert.same({ [queen] = true }, pve.bossIDs)
		assert.same({ [tostring(queen)] = {} }, pve.bosses.statuses)
		assert.equal(3, pve.nSpawnedBosses)
		assert.equal(2, pve.nKilledBosses)
		assert.equal(3, pve.nTotalBosses)
		assert.equal(1, game.rulesParams.BossFightStarted)
		assert.near(100 / 30 + 60, pve.noBossBefore, 0.001)
		for _ = 1, 20 do
			local _, _, _, target = pve.getRandomEnemyPos()
			assert.equal(solar, target)
		end
	end)

	it("counts a boss that is a burrow as one after a reload", function()
		newGame({}, "scavengers")
		game:runTo(100)
		local beacon = game:createUnit("scavbeacon_t2_scav", 2000, 2000, PVE_TEAM)
		local boss = game:createUnit("scavengerbossv5_scav", 2000, 2000, PVE_TEAM)
		game:createUnit("scavengerbossv4_scav", 2000, 2000, PVE_TEAM) -- comes as a commander
		game:reload()
		assert.same({ [beacon] = true, [boss] = true }, game.pve.burrows)
		assert.same({ [boss] = true }, game.pve.bossIDs)
	end)
end)
