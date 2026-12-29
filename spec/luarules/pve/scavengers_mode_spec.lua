local PveSupport = VFS.Include("spec/luarules/pve/support.lua")
local PveSpawner = VFS.Include("spec/support/pve_spawner.lua")

local PLAYER, SCAVS, GAIA = PveSupport.PLAYER_TEAM, PveSupport.PVE_TEAM, PveSupport.GAIA_TEAM
local SWEEP = 28 -- frames in which each unit is looked at once
local MAX_SWAP_DELAY = 27
local SWAPS_PER_FRAME = 3
local NEARLY_CAPTURED = 0.9895 -- the next look captures it

local UNITS = PveSpawner.withUnits(PveSupport.defs(), {
	kept = { customparams = { scav_swap_override_created = "null" } },
	kept_scav = { customparams = { isscavenger = true } },
	-- as the _scav version of a unit that has them
	overridden_scav = {
		customparams = {
			isscavenger = true,
			scav_swap_override_created = "delete",
			scav_swap_override_captured = "armpw_scav",
		},
	},
	removed = { customparams = { scav_swap_override_created = "delete" } },
	other = { customparams = { scav_swap_override_created = "armpw_scav" } },
	unknown = { customparams = { scav_swap_override_created = "no_such_unit" } },
	without_twin = {},
	mex = {
		customparams = { scav_swap_override_created = "delete", scav_swap_override_captured = "armmex_scav" },
	},
	mobile_mex = { customparams = { scav_swap_override_captured = "null" } },
	mobile_mex_scav = { customparams = { isscavenger = true } },
})

local function inScum(x)
	return x < 1000
end

describe("pve scavenger mode", function()
	local game ---@type PveGame
	local mode ---@type table<string, any>

	local function newGame(engine)
		game = PveSupport.newGame("scavengers", { files = { "modes/scavengers" }, defs = UNITS, engine = engine })
		mode = game.pve.mode
		game.isScum = inScum
		game.units[game.commanderID].x = 3500
		game:runTo(1) -- the start units are gone
	end

	local function run(frames)
		game:runTo(game.frame + frames)
	end

	local function createdSince(count)
		local created = {} ---@type table[]
		for i = count + 1, #game.created do
			created[#created + 1] = game.created[i]
		end
		return created
	end

	local function isMobile(unitID)
		return table.contains(game.pve.mobileUnits.list, unitID)
	end

	local function isGone(unitID)
		return game.units[unitID] == nil or game.units[unitID].isDead == true
	end

	---@return string[] the effects since the given number of them, without their frame
	local function effectsSince(count)
		local effects = {}
		for i = count + 1, #game.effects do
			local words = {}
			for j, word in ipairs(game.effects[i]) do
				words[j] = tostring(word)
			end
			effects[#effects + 1] = table.concat(words, " ")
		end
		return effects
	end

	before_each(function()
		newGame()
	end)

	it("can only define what context.lua declares for a mode", function()
		assert.has_error(function()
			mode.onUnitCaptured = function() end
		end)
	end)

	it("takes units from others", function()
		assert.is_nil(game.gadget.AllowUnitTransfer)
	end)

	describe("capture", function()
		-- Progress for each of the first sweeps, and the sweep that captures the unit (nil: none of the first 60). It is
		-- a twentieth at most.
		for _, case in ipairs({
			{ anger = 0, unit = "armsolar", health = 1, step = 0.00100002 },
			{ anger = 5, unit = "armsolar", health = 1, step = 0.00100002 },
			{ anger = 0, unit = "armsolar", health = 0.9, step = 0.00137177 },
			{ anger = 0, unit = "armsolar", health = 0.5, step = 0.00800016 },
			{ anger = 0, unit = "armsolar", health = 0.2, step = 0.05, captured = 20 },
			{ anger = 0, unit = "corkorg", health = 1, step = 0.000250005 },
			{ anger = 0, unit = "corkorg", health = 0.2, step = 0.0312506, captured = 32 },
			{ anger = 60, unit = "armpw", health = 1, step = 0.00600012 },
			{ anger = 60, unit = "armpw", health = 0.5, step = 0.048001, captured = 21 },
			{ anger = 60, unit = "armfus", health = 1, step = 0.00375008 },
			{ anger = 60, unit = "armfus", health = 0.5, step = 0.0300006, captured = 33 },
			{ anger = 300, unit = "armsolar", health = 1, step = 0.0300006, captured = 33 },
			{ anger = 300, unit = "armsolar", health = 0.9, step = 0.0411531, captured = 25 },
			{ anger = 300, unit = "armfus", health = 1, step = 0.0187504, captured = 53 },
			{ anger = 300, unit = "corkorg", health = 1, step = 0.00750015 },
		}) do
			it(
				("of %s with %d%% health at %d anger is as fast as ever"):format(
					case.unit,
					case.health * 100,
					case.anger
				),
				function()
					game.pve.techAnger = case.anger
					local unitID = game:createUnit(case.unit, 600, 600, PLAYER)
					local unit = game.units[unitID]
					unit.health = unit.health * case.health
					local captured
					for sweep = 1, 60 do
						run(SWEEP)
						if unit.team == SCAVS then
							captured = sweep
							break
						end
						assert.near(case.step * sweep, unit.capture, 1e-5 * sweep)
					end
					assert.equal(case.captured, captured)
				end
			)
		end

		it("is shown, and decays when it stops", function()
			local effects, events = #game.effects, #game.events
			local unitID = game:createUnit("armsolar", 600, 700, PLAYER)
			run(SWEEP)
			local shown = {
				"SpawnCEG scaspawn-trail 600 100 700 0 0 0",
				"ScavengersSpawnEffectUnitID " .. unitID,
				"addUnitToCaptureDecay " .. unitID,
			}
			local withoutMist = table.filterArray(effectsSince(effects), function(effect)
				return not effect:find("scavmist", 1, true)
			end)
			assert.same(shown, withoutMist)
			assert.equal(events + 1, #game.events)
			assert.same({ "unitCaptureFrame", unitID, game.units[unitID].capture }, { unpack(game.events[events + 1]) })
		end)

		it("puts mist over one unit in ten", function()
			for i = 1, 100 do
				game:createUnit("armsolar", i * 9, 600, PLAYER)
			end
			run(SWEEP * 20)
			local mists = 0
			for _, effect in ipairs(game.effects) do
				mists = mists + (effect[2] == "scavmist" and 1 or 0)
			end
			assert.is_true(mists > 150 and mists < 250, tostring(mists))
		end)

		it("is only for units in scum, of players and of Gaia", function()
			local inside = game:createUnit("armsolar", 600, 600, PLAYER)
			local ruin = game:createUnit("armllt", 700, 600, GAIA)
			local outside = game:createUnit("armsolar", 1400, 600, PLAYER)
			local own = game:createUnit("armsolar_scav", 800, 600, SCAVS)
			run(SWEEP * 2)
			assert.is_true(game.units[inside].capture > 0)
			assert.is_true(game.units[ruin].capture > 0)
			assert.is_nil(game.units[outside].capture)
			assert.is_nil(game.units[own].capture)
		end)

		it("reads nothing but the place of a unit outside the scum", function()
			local reads = 0
			newGame({
				GetUnitDefID = function(unitID)
					reads = reads + 1
					return game.units[unitID].def.id
				end,
			})
			game:createUnit("armsolar", 1400, 600, PLAYER)
			run(SWEEP * 2)
			assert.equal(0, reads)
			game:createUnit("armsolar", 600, 600, PLAYER)
			run(SWEEP * 2)
			assert.is_true(reads > 0)
		end)

		it("looks at every unit once in 28 frames, and not at neighbours in the same frame", function()
			for i = 1, 100 do
				game:createUnit("armsolar", i * 9, 600, PLAYER)
			end
			local visits, last = {}, { frame = 0, x = 0 } ---@type table<number, integer>, table<string, number>
			game.isScum = function(x)
				visits[x] = (visits[x] or 0) + 1
				assert.is_true(game.frame > last.frame or math.abs(x - last.x) > 100)
				last.frame, last.x = game.frame, x
				return false
			end
			run(SWEEP * 3)
			local count = 0
			for x, times in pairs(visits) do
				count = count + (x <= 900 and 1 or 0)
				assert.equal(3, times)
			end
			assert.equal(100, count)
		end)

		it("ends with a unit of the scavengers, at full health, that is replaced", function()
			local unitID = game:createUnit("armsolar", 600, 700, PLAYER)
			local unit = game.units[unitID]
			unit.capture, unit.health = 0.98, 20
			local effects, events, created = #game.effects, #game.events, #game.created
			while unit.team == PLAYER do
				run(1)
			end
			assert.is_true(game.frame <= 1 + SWEEP)
			assert.same({
				"SpawnCEG scavmist 600 200 700 0 0 0",
				"SpawnCEG scavradiation 600 200 700 0 0 0",
				"SpawnEnvironmentalLightning scavradiation 600 200 700",
				"ScavengersSpawnEffectUnitID " .. unitID,
				"addUnitToCaptureDecay " .. unitID,
			}, effectsSince(effects))
			assert.same({ "unitCaptureFrame", unitID, 0.95 }, { unpack(game.events[events + 1]) })
			assert.same({ 0.95, unit.def.health }, { unit.capture, unit.health })
			assert.equal(created, #game.created)

			run(1)
			local new = createdSince(created)
			assert.equal(1, #new)
			assert.same({ "armsolar_scav", SCAVS, 600, 700 }, { new[1].name, new[1].team, new[1].x, new[1].z })
			assert.is_true(isGone(unitID))
		end)

		it("is spread over frames when many units are ready", function()
			for i = 1, 200 do
				game.units[game:createUnit("armsolar", i * 4, 600, PLAYER)].capture = NEARLY_CAPTURED
			end
			local queue = mode.queues[1]
			local created, start, peak = #game.created, game.frame, 0
			local taken, replaced = 0, 0
			while replaced < 200 do
				assert.is_true(game.frame - start <= 2 * SWEEP + 2 * MAX_SWAP_DELAY)
				peak = math.max(peak, queue.pending + math.ceil(200 / SWEEP))
				run(1)
				local nowReplaced = #game.created - created
				local nowTaken = #game:unitsOf(SCAVS, UNITS.byName.armsolar.id) + nowReplaced
				for unitID in pairs(game.units) do -- the dead ones are listed for a frame more
					if game.units[unitID].isDead then
						nowTaken = nowTaken - 1
					end
				end
				local done = nowTaken - taken + nowReplaced - replaced
				assert.is_true(done <= math.max(SWAPS_PER_FRAME, math.ceil(peak / MAX_SWAP_DELAY)), tostring(done))
				taken, replaced = nowTaken, nowReplaced
			end
			assert.equal(200, #game:unitsOf(SCAVS, UNITS.byName.armsolar_scav.id))
		end)

		it("waits for a free unit slot", function()
			local unitID = game:createUnit("armsolar", 600, 600, PLAYER)
			local unit = game.units[unitID]
			unit.capture = NEARLY_CAPTURED
			game:createUnit("armpw_scav", 3000, 3000, SCAVS)
			game.maxUnits = 1
			local effects = #game.effects
			run(SWEEP * 3)
			assert.equal(PLAYER, unit.team)
			assert.is_nil(unit.isDead)
			assert.same({}, effectsSince(effects))

			game.maxUnits = 2 -- enough to take it, but not for the other one next to it
			run(30 + SWEEP + MAX_SWAP_DELAY)
			assert.equal(SCAVS, unit.team)
			assert.is_nil(unit.isDead)
			assert.equal(0, #game:unitsOf(SCAVS, UNITS.byName.armsolar_scav.id))

			game.maxUnits = 3
			run(30 + MAX_SWAP_DELAY)
			assert.is_true(isGone(unitID))
			assert.equal(1, #game:unitsOf(SCAVS, UNITS.byName.armsolar_scav.id))
		end)

		it("ends with the _scav unit also at its type limit", function()
			local unitID = game:createUnit("armsolar", 600, 600, PLAYER)
			game.units[unitID].capture = NEARLY_CAPTURED
			game.typeLimits[UNITS.byName.armsolar_scav.id] = 0
			run(SWEEP + MAX_SWAP_DELAY)
			assert.is_true(isGone(unitID))
			assert.equal(1, #game:unitsOf(SCAVS, UNITS.byName.armsolar_scav.id))
		end)

		it("ends with the life of a unit", function()
			local unitID = game:createUnit("armsolar", 600, 600, PLAYER)
			run(SWEEP)
			game:destroyUnit(unitID)
			local isAsked = false
			game.isScum = function(x)
				isAsked = isAsked or x == 600
				return false
			end
			run(SWEEP)
			assert.is_false(isAsked)
		end)

		it("stops when the game is over", function()
			local unitID = game:createUnit("armsolar", 600, 600, PLAYER)
			local own = game:createUnit("armpw", 3000, 3000, SCAVS)
			game:callin("GameOver")
			local created = #game.created
			run(SWEEP)
			assert.is_nil(game.units[unitID].capture)
			assert.is_nil(game.units[own].isDead)
			assert.equal(created, #game.created)
		end)
	end)

	describe("units that join", function()
		it("are at full health when they are created, with an effect for _scav units", function()
			local healed = {}
			newGame({
				SetUnitHealth = function(unitID, health)
					healed[unitID] = health
				end,
			})
			local unitID = game:createUnit("armpw_scav", 3000, 3000, SCAVS)
			local plain = game:createUnit("armpw", 3000, 3100, SCAVS)
			local others = game:createUnit("armpw", 3000, 3200, PLAYER)
			assert.equal(UNITS.byName.armpw_scav.health, healed[unitID])
			assert.equal(UNITS.byName.armpw.health, healed[plain])
			assert.is_nil(healed[others])
			assert.same({ "ScavengersSpawnEffectUnitID " .. unitID }, effectsSince(0))
		end)

		it("keep their health when they are given", function()
			local unitID = game:createUnit("armpw_scav", 3000, 3000, PLAYER)
			game.units[unitID].health = 10
			local effects, created = #game.effects, #game.created
			game:transferUnit(unitID, SCAVS)
			run(MAX_SWAP_DELAY)
			assert.equal(10, game.units[unitID].health)
			assert.same({ "ScavengersSpawnEffectUnitID " .. unitID }, effectsSince(effects))
			assert.equal(created, #game.created)
			assert.is_true(isMobile(unitID))
		end)

		it("are replaced after every gadget has seen them appear on the team", function()
			local before, behind = {}, {} -- what a gadget in front of this one sees, and one behind it
			local callin = game.callin
			function game:callin(name, unitID, ...)
				if name:find("^Unit") then
					before[#before + 1] = name .. " " .. unitID
				end
				callin(self, name, unitID, ...)
				if name:find("^Unit") then
					behind[#behind + 1] = name .. " " .. unitID
				end
			end
			local own = game:createUnit("armpw", 3000, 3100, SCAVS, 2)
			local given = game:createUnit("corak", 3200, 3300, PLAYER, 1)
			game:transferUnit(given, SCAVS)
			game.units[given].health = 10
			assert.is_nil(game.units[own].isDead)
			assert.is_nil(game.units[given].isDead)
			assert.is_false(isMobile(own))
			local orders = #game.orders
			run(1)

			local new = createdSince(given)
			assert.equal(2, #new)
			for i, expected in ipairs({ { "armpw_scav", 3000, 3100, 2 }, { "corak_scav", 3200, 3300, 1 } }) do
				local unit = new[i]
				---@cast unit -?
				assert.same(expected, { unit.name, unit.x, unit.z, unit.facing })
				assert.equal(SCAVS, unit.team)
				assert.equal(UNITS.byName[unit.name].health, game.units[given + i].health)
			end
			assert.equal(orders, #game.orders)
			for _, seen in ipairs({ before, behind }) do
				local at = {}
				for i, event in ipairs(seen) do
					at[event] = i
				end
				assert.is_true(at["UnitCreated " .. own] < at["UnitDestroyed " .. own])
				assert.is_true(at["UnitCreated " .. given] < at["UnitGiven " .. given])
				assert.is_true(at["UnitGiven " .. given] < at["UnitDestroyed " .. given])
			end
			assert.same({ selfDestruct = true, reclaimed = true }, game.kills[own])
		end)

		it("are replaced a few per frame, but within 27 frames", function()
			for _, case in ipairs({
				{ units = 30, perFrame = SWAPS_PER_FRAME, frames = 10 },
				{ units = 200, perFrame = 8, frames = MAX_SWAP_DELAY },
			}) do
				for i = 1, case.units do
					game:createUnit("armpw", 1200 + i * 4, 3000, SCAVS)
				end
				local created, start = #game.created, game.frame
				run(30)
				local perFrame = {}
				for _, unit in ipairs(createdSince(created)) do
					perFrame[unit.frame] = (perFrame[unit.frame] or 0) + 1
					assert.is_true(perFrame[unit.frame] <= case.perFrame)
					assert.is_true(unit.frame - start <= case.frames)
				end
				assert.equal(case.units, #createdSince(created))
			end
		end)

		it("follow the override of their def when they are created", function()
			local staying = {}
			for i, name in ipairs({ "kept", "without_twin" }) do
				staying[i] = game:createUnit(name, 3000, 3000, SCAVS)
			end
			local gone = {}
			for i, name in ipairs({ "removed", "other", "unknown", "mex", "mobile_mex" }) do
				gone[i] = game:createUnit(name, 3000 + i * 64, 3000, SCAVS)
			end
			local created = #game.created
			run(MAX_SWAP_DELAY)
			for _, unitID in ipairs(staying) do
				assert.is_nil(game.units[unitID].isDead)
			end
			for _, unitID in ipairs(gone) do
				assert.is_true(isGone(unitID))
			end
			local names = {}
			for i, unit in ipairs(createdSince(created)) do
				names[i] = unit.name
			end
			assert.same({ "armpw_scav", "mobile_mex_scav" }, names)
		end)

		it("are removed at the unit cap too when nothing replaces them", function()
			local removed = game:createUnit("removed", 3000, 3000, SCAVS)
			local other = game:createUnit("other", 3100, 3000, SCAVS)
			game.maxUnits = 1
			run(30 + MAX_SWAP_DELAY) -- the cap is read once per second
			assert.is_true(isGone(removed))
			assert.is_false(isGone(other))
		end)

		it("follow another override when they are captured", function()
			local mex = game:createUnit("mex", 600, 600, PLAYER)
			local mobileMex = game:createUnit("mobile_mex", 700, 600, PLAYER)
			local kept = game:createUnit("kept", 800, 600, PLAYER)
			for _, unitID in ipairs({ mex, mobileMex, kept }) do
				game.units[unitID].capture = NEARLY_CAPTURED
			end
			local created = #game.created
			run(SWEEP * 3)
			assert.is_true(isGone(mex))
			assert.is_nil(game.units[mobileMex].isDead)
			assert.equal(SCAVS, game.units[mobileMex].team)
			assert.is_true(isGone(kept))
			local names = {}
			for i, unit in ipairs(createdSince(created)) do
				names[i] = unit.name
			end
			table.sort(names)
			assert.same({ "armmex_scav", "kept_scav" }, names)
		end)

		it("are not replaced when they are gone before their turn", function()
			game:destroyUnit(game:createUnit("armpw", 3000, 3000, SCAVS))
			local given = game:createUnit("corak", 3200, 3200, SCAVS)
			game:transferUnit(given, PLAYER)
			local created = #game.created
			run(MAX_SWAP_DELAY)
			assert.equal(created, #game.created)
			assert.is_nil(game.units[given].isDead)
			assert.equal(PLAYER, game.units[given].team)
		end)

		it("cost those behind them in the queue no time when they are gone", function()
			for i = 1, 20 do
				game:destroyUnit(game:createUnit("armpw", 1200 + i * 32, 3000, SCAVS))
			end
			game:createUnit("corak", 3200, 3200, SCAVS)
			local created = #game.created
			run(1)
			assert.equal(1, #createdSince(created))
		end)

		it("do not pass their place in the queue on to the next unit with their ID", function()
			local unitID = game:createUnit("armpw", 600, 600, SCAVS)
			game.pve.forgetUnit(unitID)
			game.units[unitID].team = PLAYER -- the new one
			local created = #game.created
			run(1)
			assert.equal(PLAYER, game.units[unitID].team)
			assert.equal(created, #game.created)
		end)

		it("stay when somebody gives them before their capture is over", function()
			local unitID = game:createUnit("armpw_scav", 600, 600, PLAYER)
			game.units[unitID].capture = NEARLY_CAPTURED
			local queue = mode.queues[1]
			local isScum = game.isScum
			game.isScum = function(x, y, z)
				if x == 600 and game.units[unitID].team == PLAYER and isScum(x, y, z) then
					game.env.Spring.TransferUnit(unitID, SCAVS)
				end
				return isScum(x, y, z)
			end
			local created = #game.created
			run(SWEEP * 2)
			assert.equal(SCAVS, game.units[unitID].team)
			assert.equal(0, queue.pending)
			assert.is_nil(game.units[unitID].isDead)
			assert.equal(created, #game.created)
		end)

		it("are found again after a reload", function()
			local unitID = game:createUnit("armpw", 3000, 3000, SCAVS)
			local kept = game:createUnit("kept", 3100, 3000, SCAVS)
			local scavenger = game:createUnit("overridden_scav", 3200, 3000, SCAVS)
			local target = game:createUnit("armsolar", 600, 600, PLAYER)
			game:reload()
			local created = #game.created
			run(SWEEP)
			local new = createdSince(created)
			assert.equal(1, #new)
			assert.equal("armpw_scav", new[1].name)
			assert.is_true(isGone(unitID))
			assert.is_nil(game.units[kept].isDead)
			assert.is_nil(game.units[scavenger].isDead)
			assert.is_true(game.units[target].capture > 0)
		end)
	end)

	describe("difficulty scale", function()
		it("goes by the power of the scavengers against that of all players", function()
			for _, case in ipairs({
				{ 100, 1000, 1.05 },
				{ 1000 / 6, 1000, 1.05 },
				{ 200, 1000, 1.03 },
				{ 250, 1000, 1 },
				{ 333, 1000, 0.9502 },
				{ 450, 1000, 0.88 },
				{ 500, 1000, 0.85 },
				{ 2000, 1000, 0.85 },
			}) do
				game.power = { pve = case[1], players = case[2] }
				assert.near(case[3], mode.difficultyScale(), 1e-6)
			end
		end)

		it("is nil while one of them has no power", function()
			for _, power in ipairs({ { 0, 1000 }, { 1000, 0 }, { nil, 1000 }, { 1000, nil } }) do
				game.env.GG.PowerLib.TeamPeakPower = function()
					return power[1]
				end
				game.env.GG.PowerLib.TotalPlayerTeamsPower = function()
					return power[2]
				end
				assert.is_nil(mode.difficultyScale())
			end
		end)

		it("is logged when it changes", function()
			local messages = {}
			newGame({
				Log = function(section, level, message)
					if section == "Dynamic Difficulty" then
						assert.equal(LOG.INFO, level)
						messages[#messages + 1] = message
					end
				end,
			})
			for _, power in ipairs({ 250, 250, 251, 100, 90 }) do
				game.power = { pve = power, players = 1000 }
				mode.difficultyScale()
			end
			assert.same({
				"Scavengers dynamicDifficultyClamped:  1",
				("Scavengers dynamicDifficultyClamped:  %s"):format(1.05),
			}, messages)
		end)
	end)

	it("shows and sounds the arrival of a beacon", function()
		local effects = #game.effects
		mode.onBurrowSpawned(7, 100, 200, 300)
		assert.same({
			"SpawnCEG commander-spawn-alwaysvisible 100 200 300 0 0 0",
			"SpawnEnvironmentalLightning commanderspawn 100 200 300",
			("PlaySoundFile commanderspawn-mono %s 100 200 300 0 0 0 sfx"):format(0.15),
			"ComSpawnDefoliate 100 200 300",
		}, effectsSince(effects))
	end)

	it("leaves a boss alone while it eats, burns out or overheats, and from the announcement of the meal on", function()
		local isBusy = mode.isBusy
		local unitID = game:createUnit("armpw_scav", 3000, 3000, SCAVS)
		assert.is_false(isBusy(unitID))
		for _, case in ipairs({
			{ { scavboss_eating = 1 }, true },
			{ { scavboss_eating = 0, scavboss_feed_state = 0 }, false },
			{ { scavboss_feed_state = 2 }, true },
			{ { scavboss_venting = 1 }, true },
			{ { scavboss_venting = 0, scavboss_burnout = 1 }, true },
			{ { scavboss_venting = 0, scavboss_burnout = 0 }, false },
		}) do
			game.units[unitID].rulesParams = case[1]
			assert.equal(case[2], isBusy(unitID))
		end
	end)
end)
