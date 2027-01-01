local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local GADGET_PATH = "luarules/gadgets/pve_boss_devour.lua"
local REGISTERED_CALLINS_PATH = "luarules/callins/registered_callins.lua"

local SCAV_TEAM = 1
local PLAYER_TEAM = 0

local BOSS_DEF_ID, FUSION_DEF_ID, TITAN_DEF_ID = 1, 2, 3
local HEALTH = 1000
local BOSS, SECOND_BOSS, FUSION, TITAN = 10, 11, 20, 21

local CMD = { ANY = "a", NIL = "n", BUILD = "b", MOVE = 10, ONOFF = 85, RECLAIM = 90, RESURRECT = 125 }
local RECLAIMED = -10

-- The part of gadgets.lua that adds and removes a callin: both wait for the end of the outermost
-- callin. The lists that AllowCommand is sent through are the real registered_callins.lua.
local function newHandler(env)
	local handler = { AllowCommandList = {}, queue = {} }

	local function remove(gadget)
		for i, g in ipairs(handler.AllowCommandList) do
			if g == gadget then
				table.remove(handler.AllowCommandList, i)
				return
			end
		end
	end
	function handler:UpdateCallIn() end
	function handler:InsertGadgetRaw(gadget)
		table.insert(self.AllowCommandList, gadget)
		self:UpdateCallIn("AllowCommand")
		gadget:Initialize()
		self:UpdateCallIn("AllowCommand")
	end
	function handler:PerformReorders()
		local queue = self.queue
		self.queue = {}
		for _, change in ipairs(queue) do
			remove(change.gadget)
			if change.add then
				table.insert(self.AllowCommandList, change.gadget)
			end
			self:UpdateCallIn("AllowCommand")
		end
	end
	function handler:RaiseGadgetRaw() end
	function handler:LowerGadgetRaw() end

	local registered = SpecEnv.include(env, REGISTERED_CALLINS_PATH)
	registered.install(handler)
	handler.lists = registered.getLists("AllowCommand")

	return handler
end

describe("pve_boss_devour", function()
	local units ---@type table<integer, table>
	local unitParams ---@type table<integer, table>
	local gameParams ---@type table<string, any>
	local warnings ---@type string[]
	local handler ---@type table
	local gadget ---@type table
	local env ---@type table
	local watched ---@type table<string, boolean> callins of the fight the gadget is subscribed to

	local function load()
		watched = { UnitPreDamaged = true, GameFramePost = true }
		env = SpecEnv.new({
			gadget = { ghInfo = { basename = "pve_boss_devour.lua" } },
			BAR = {
				Utilities = {
					GetScavTeamID = function()
						return SCAV_TEAM
					end,
				},
			},
			CMD = CMD,
			Game = {
				anyID = "a",
				noneID = "none",
				gameSpeed = 30,
				mapX = 32,
				mapY = 32,
				envDamageTypes = { Reclaimed = RECLAIMED, SelfD = -11 },
			},
			Script = {
				GetSynced = function()
					return true
				end,
			},
			WeaponDefs = {},
			UnitDefs = {
				[BOSS_DEF_ID] = { name = "boss", weapons = { {} }, customParams = { eaterboss = "1", techlevel = "4" } },
				[FUSION_DEF_ID] = {
					name = "fusion",
					isImmobile = true,
					weapons = {},
					customParams = { techlevel = "2" },
					metalCost = 4000,
				},
				[TITAN_DEF_ID] = { name = "titan", weapons = { {} }, customParams = { techlevel = "3" } },
			},
			UnitDefNames = {},
			Spring = {
				Log = function(_, level, message)
					if level == LOG.WARNING or level == LOG.ERROR then
						warnings[#warnings + 1] = message
					end
				end,
				GetGaiaTeamID = function()
					return 9
				end,
				GetAllUnits = function()
					local unitIDs = {}
					for unitID in pairs(units) do
						unitIDs[#unitIDs + 1] = unitID
					end
					return unitIDs
				end,
				GetUnitDefID = function(unitID)
					return units[unitID].defID
				end,
				GetUnitTeam = function(unitID)
					return units[unitID].team
				end,
				GetUnitIsBeingBuilt = function()
					return false, 1
				end,
				AreTeamsAllied = function(teamA, teamB)
					return teamA == teamB
				end,
				GetUnitHealth = function(unitID)
					return units[unitID].health, units[unitID].maxHealth, 0, 0, 1
				end,
				SetUnitMaxHealth = function(unitID, maxHealth)
					units[unitID].maxHealth = maxHealth
				end,
				SetUnitHealth = function(unitID, health)
					units[unitID].health = health
				end,
				GetUnitRulesParam = function(unitID, name)
					return unitParams[unitID] and unitParams[unitID][name]
				end,
				SetUnitRulesParam = function(unitID, name, value)
					unitParams[unitID] = unitParams[unitID] or {}
					unitParams[unitID][name] = value
				end,
				SetGameRulesParam = function(name, value)
					gameParams[name] = value
				end,
			},
		})
		handler = newHandler(env)
		env.gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
			RegisterAllowCommand = function(_, cmdID)
				handler:RegisterAllowCommand(env.gadget, cmdID)
			end,
			UpdateCallIn = function(_, name)
				if watched[name] ~= nil then
					watched[name] = true
					return
				end
				assert.equal("AllowCommand", name)
				table.insert(handler.queue, { gadget = env.gadget, add = true })
			end,
			RemoveCallIn = function(_, name)
				if watched[name] ~= nil then
					watched[name] = false
					return
				end
				assert.equal("AllowCommand", name)
				table.insert(handler.queue, { gadget = env.gadget, add = false })
			end,
		}
		SpecEnv.include(env, GADGET_PATH)
		gadget = env.gadget
		handler:InsertGadgetRaw(gadget)
		handler:PerformReorders()
	end

	local function create(unitID, defID, team)
		units[unitID] = { defID = defID, team = team, health = HEALTH, maxHealth = HEALTH, experience = 0 }
		gadget:UnitCreated(unitID, defID, team)
		handler:PerformReorders()
	end

	local function destroy(unitID, attackerID, weaponDefID)
		local unit = units[unitID]
		local attacker = attackerID and units[attackerID]
		gadget:UnitDestroyed(
			unitID,
			unit.defID,
			unit.team,
			attackerID,
			attacker and attacker.defID,
			attacker and attacker.team,
			weaponDefID
		)
		units[unitID] = nil
		handler:PerformReorders()
	end

	-- The order of CUnit::DoDamage and CUnit::AddExperience
	local function hit(unitID, attackerID, damage, experience)
		if watched.UnitPreDamaged then
			local attacker = units[attackerID]
			assert.is_nil(
				gadget:UnitPreDamaged(
					unitID,
					units[unitID].defID,
					units[unitID].team,
					damage,
					false,
					5,
					-1,
					attackerID,
					attacker.defID,
					attacker.team
				)
			)
		end
		units[unitID].health = units[unitID].health - damage
		if experience == 0 then
			return
		end
		local attacker = units[attackerID]
		attacker.experience = attacker.experience + experience
		local maxHealth = HEALTH * (1 + 2.5 * attacker.experience / (attacker.experience + 1))
		attacker.health = attacker.health * maxHealth / attacker.maxHealth
		attacker.maxHealth = maxHealth
	end

	local function endFrame()
		if watched.GameFramePost then
			gadget:GameFramePost()
		end
	end

	-- Whether the gadget is called for any command, and the answer of all callins that are.
	local function isSubscribed()
		return #handler.AllowCommandList > 0
	end

	local function isAllowed(unitID, cmdID)
		for _, g in ipairs(handler.lists[cmdID] or handler.lists[CMD.ANY]) do
			if not g:AllowCommand(unitID, units[unitID].defID, units[unitID].team, cmdID, {}, {}) then
				return false
			end
		end
		return true
	end

	before_each(function()
		units, unitParams, gameParams, warnings = {}, {}, {}, {}
	end)

	it("takes no commands without a boss", function()
		load()
		assert.is_false(isSubscribed())
		assert.same({}, handler.lists[CMD.ANY])

		create(TITAN, TITAN_DEF_ID, SCAV_TEAM)
		destroy(TITAN)

		assert.is_false(isSubscribed())
		assert.same({}, warnings)
	end)

	it("holds the orders of an eating boss, except the ones it eats with", function()
		load()
		create(BOSS, BOSS_DEF_ID, SCAV_TEAM)
		create(TITAN, TITAN_DEF_ID, SCAV_TEAM)
		assert.is_true(isSubscribed())
		assert.is_true(isAllowed(BOSS, CMD.MOVE))

		unitParams[BOSS] = { scavboss_eating = 1 }
		unitParams[TITAN] = { scavboss_eating = 1 }
		assert.is_false(isAllowed(BOSS, CMD.MOVE))
		assert.is_false(isAllowed(BOSS, -FUSION_DEF_ID))
		assert.is_true(isAllowed(BOSS, CMD.RECLAIM))
		assert.is_true(isAllowed(BOSS, CMD.ONOFF))
		assert.is_true(isAllowed(BOSS, CMD.RESURRECT))
		assert.is_true(isAllowed(TITAN, CMD.MOVE))

		unitParams[BOSS].scavboss_eating = 0
		assert.is_true(isAllowed(BOSS, CMD.MOVE))
	end)

	it("stops taking commands when the last boss dies and starts again with the next", function()
		load()
		create(BOSS, BOSS_DEF_ID, SCAV_TEAM)
		create(SECOND_BOSS, BOSS_DEF_ID, SCAV_TEAM)
		unitParams[SECOND_BOSS] = { scavboss_eating = 1 }

		destroy(BOSS)
		assert.is_true(isSubscribed())
		assert.is_false(isAllowed(SECOND_BOSS, CMD.MOVE))

		destroy(SECOND_BOSS)
		assert.is_false(isSubscribed())
		assert.same({}, handler.lists[CMD.ANY])

		create(BOSS, BOSS_DEF_ID, SCAV_TEAM)
		unitParams[BOSS] = { scavboss_eating = 1 }
		assert.is_false(isAllowed(BOSS, CMD.MOVE))
	end)

	it("takes commands again when a boss lives through a reload", function()
		units[BOSS] = { defID = BOSS_DEF_ID, team = SCAV_TEAM, health = 5000, maxHealth = 5000 }
		unitParams[BOSS] = { scavboss_eating = 1 }

		load()

		assert.is_true(isSubscribed())
		assert.is_false(isAllowed(BOSS, CMD.MOVE))
		assert.equal(5000, units[BOSS].maxHealth)
		assert.same({}, warnings)
	end)

	describe("health of a boss", function()
		local SCALE = 5 -- the largest map

		it("keeps the map scale and its share when experience raises it", function()
			load()
			create(BOSS, BOSS_DEF_ID, SCAV_TEAM)
			create(TITAN, TITAN_DEF_ID, PLAYER_TEAM)
			assert.equal(SCALE * HEALTH, units[BOSS].maxHealth)
			assert.equal(SCALE * HEALTH, units[BOSS].health)
			units[BOSS].health = 0.4 * SCALE * HEALTH

			for i, experience in ipairs({ 0.001, 0.25, 0, 1.749 }) do
				hit(TITAN, BOSS, 1, experience)
				endFrame()
				local gained = units[BOSS].experience
				assert.near(SCALE * HEALTH * (1 + 2.5 * gained / (gained + 1)), units[BOSS].maxHealth, 0.01)
				assert.near(0.4, units[BOSS].health / units[BOSS].maxHealth, 1e-5)
			end

			local maxHealth = units[BOSS].maxHealth
			endFrame()
			assert.equal(maxHealth, units[BOSS].maxHealth)
			assert.equal(HEALTH, units[TITAN].maxHealth)
			assert.equal(HEALTH - 4, units[TITAN].health)
		end)

		it("is scaled again before a hit in the frame of the gain", function()
			load()
			create(BOSS, BOSS_DEF_ID, SCAV_TEAM)
			create(TITAN, TITAN_DEF_ID, PLAYER_TEAM)

			hit(TITAN, BOSS, 1, 1)
			hit(BOSS, TITAN, 0.5 * SCALE * 2.25 * HEALTH, 1)

			assert.near(0.5, units[BOSS].health / units[BOSS].maxHealth, 1e-5)
			assert.near(SCALE * 2.25 * HEALTH, units[BOSS].maxHealth, 0.01)
			assert.near(2.25 * HEALTH, units[TITAN].maxHealth, 0.01)

			hit(TITAN, BOSS, 1, 1)
			hit(TITAN, BOSS, 1, 1)
			endFrame()
			assert.near(SCALE * (1 + 2.5 * 0.75) * HEALTH, units[BOSS].maxHealth, 0.01)
		end)

		it("stays scaled after a reload", function()
			units[BOSS] = { defID = BOSS_DEF_ID, team = SCAV_TEAM, health = 5000, maxHealth = 5000, experience = 0 }
			load()
			create(TITAN, TITAN_DEF_ID, PLAYER_TEAM)
			hit(TITAN, BOSS, 1, 0)
			endFrame()
			assert.equal(5000, units[BOSS].maxHealth)
			hit(TITAN, BOSS, 1, 1)
			endFrame()
			assert.near(SCALE * 2.25 * HEALTH, units[BOSS].maxHealth, 0.01)
		end)

		it("is scaled for the script of the boss right after a gain", function()
			load()
			create(BOSS, BOSS_DEF_ID, SCAV_TEAM)
			create(TITAN, TITAN_DEF_ID, PLAYER_TEAM)
			units[BOSS].health = 0.4 * SCALE * HEALTH

			hit(TITAN, BOSS, 1, 1)
			assert.near(2.25 * HEALTH, units[BOSS].maxHealth, 0.01)

			local health, maxHealth = env.GG.ScavBossHealth(BOSS)
			assert.near(SCALE * 2.25 * HEALTH, maxHealth, 0.01)
			assert.near(0.4, health / maxHealth, 1e-5)
			assert.equal(HEALTH - 1, (env.GG.ScavBossHealth(TITAN)))
			assert.equal(HEALTH, units[TITAN].maxHealth)
		end)

		it("is kept for every boss, also after one of them died", function()
			load()
			create(BOSS, BOSS_DEF_ID, SCAV_TEAM)
			create(TITAN, TITAN_DEF_ID, PLAYER_TEAM)
			hit(TITAN, BOSS, 1, 1)
			create(SECOND_BOSS, BOSS_DEF_ID, SCAV_TEAM)
			hit(TITAN, SECOND_BOSS, 1, 1)
			endFrame()
			assert.near(SCALE * 2.25 * HEALTH, units[BOSS].maxHealth, 0.01)
			assert.near(SCALE * 2.25 * HEALTH, units[SECOND_BOSS].maxHealth, 0.01)

			destroy(BOSS)
			assert.same({ UnitPreDamaged = true, GameFramePost = true }, watched)
			hit(TITAN, SECOND_BOSS, 1, 1)
			endFrame()
			assert.near(SCALE * (1 + 2.5 * 2 / 3) * HEALTH, units[SECOND_BOSS].maxHealth, 0.01)
		end)

		it("costs nothing without a boss", function()
			local ON, OFF =
				{ UnitPreDamaged = true, GameFramePost = true }, { UnitPreDamaged = false, GameFramePost = false }
			load()
			assert.same(OFF, watched)
			create(BOSS, BOSS_DEF_ID, SCAV_TEAM)
			assert.same(ON, watched)
			destroy(BOSS)
			assert.same(OFF, watched)
		end)
	end)

	it("reports hunger, meal, heat and the lost economy", function()
		load()
		create(FUSION, FUSION_DEF_ID, PLAYER_TEAM)
		create(FUSION + 5, FUSION_DEF_ID, PLAYER_TEAM)
		gadget:GameFrame(30)
		assert.same({ scavBossHunger = -1, scavBossMeal = -1, scavBossHealShield = 0 }, gameParams)

		create(BOSS, BOSS_DEF_ID, SCAV_TEAM)
		assert.equal(5000, units[BOSS].maxHealth)
		unitParams[BOSS] = {
			scavboss_heat = 40,
			scavboss_venting = 1,
			scavboss_healshield = 1,
			scavboss_hunger = 70,
			scavboss_feed_state = 2,
			scavboss_feed_metal = 500,
			scavboss_feed_goal = 2000,
		}
		create(TITAN, TITAN_DEF_ID, PLAYER_TEAM)
		destroy(TITAN, BOSS, 5)
		destroy(FUSION, BOSS, 5)
		gadget:GameFrame(60)

		assert.same({
			scavBossOverheats = 1,
			scavBossHunger = 70,
			scavBossMeal = 25,
			scavBossHealShield = 1,
			scavBossStaggerPercentage = 60,
			scavBossStaggerActive = true,
		}, gameParams)
		assert.equal(1, unitParams[BOSS].scavboss_bigkills)
		assert.equal(0.5, env.GG.ScavBossEconomyLost)
	end)
end)
