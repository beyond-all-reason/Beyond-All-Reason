-- luarules/simpleai/waves.lua, targets.lua and wrecks.lua: what an army goes for besides its target. Extractors beside its
-- way, rich fields of wrecks that it holds for reclaimers, and the outer metal spots of its team.
-- Units go nowhere by themselves, and no scan runs: the cases write what the last one saw.

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local TANK, BOT, MEX = SimpleAISupport.TANK, SimpleAISupport.RESURRECTOR, SimpleAISupport.MEX
local WRECK, CONSTRUCTOR = SimpleAISupport.WRECK, SimpleAISupport.CONSTRUCTOR
local TURN = 15
-- x of these places, all at a z of 4000. The enemy should have started at 7192.
local BASE, RALLY, TARGET = 1000, 1600, 7000
local Z = 4000

describe("SimpleAI's objectives:", function()
	local game ---@type SimpleAISpecGame
	local ai ---@type any the SimpleAIContext
	local units ---@type table<integer, any> SimpleAISpecWorldUnits
	local frame ---@type integer

	local OFF = table.merge(SimpleAISupport.ROUND_6_OFF, {
		firstWave = 0,
		waveSeconds = 0,
		waveMetal = 500,
		marginMobile = 1,
		marginFixed = 1,
		memory = 0,
		contact = 0,
		leave = 0,
		route = 0,
		fallback = 0,
		guard = 0,
		retreat = 0,
		finish = math.huge,
		scout = math.huge,
		escorts = 0,
		mend = 0,
		gather = 0.6,
		regather = 1800,
		lines = 0,
		pace = 0,
		flank = 0,
		regroup = 0,
		botRange = 0,
		harvest = 0,
		menders = 0,
	})

	local function add(unitID, defID, x, z)
		units[unitID] = { defID = defID, team = 0, x = x, z = z or Z }
	end

	local function turns(count)
		for _ = 1, count or 1 do
			game.run(frame, frame + TURN - 1)
			frame = frame + TURN
		end
	end

	local function know(x, z, facts)
		SimpleAISupport.know(ai, ai.CellAt(x, z), facts)
	end

	-- A building of the enemy that is worth so much, and how strong it is.
	local function build(x, z, worth, strength)
		know(x, z, { worth = worth, fixed = strength or 0, x = x, z = z })
	end

	-- Five tanks at the rally point, and what a case adds to `units` before.
	---@param setup table?
	local function load(dials, setup)
		frame = 0
		for unitID = 1, 5 do
			add(unitID, TANK, RALLY)
		end
		local world = {
			teams = { [0] = "SimpleAIHard", [1] = "" },
			unitDefs = SimpleAISupport.SQUAD_DEFS,
			units = units,
			metalSpots = {},
			startPositions = { [0] = { x = BASE, z = Z } },
			dials = table.merge(OFF, dials),
			random = function(low, high)
				return math.floor((low + high) / 2)
			end,
			afterFile = {
				["sight.lua"] = function(context)
					context.StepScan = function() end
				end,
			},
		}
		for key, value in pairs(setup or {}) do
			world[key] = value
		end
		game = SimpleAISupport.load(world)
		ai = assert(game.ai)
		game.gadget:Initialize()
		ai.commanderHome[0] = { x = BASE, z = Z }
		ai.commanderStart[0] = ai.commanderHome[0]
	end

	---@return any a SimpleAIGroup, nil when so many are not out
	local function wave(i)
		return ai.armies[0].waves[i or 1]
	end

	-- Those of a wave, without the first tank, which stays at home.
	local function put(x, z)
		for unitID = 2, 5 do
			units[unitID].x, units[unitID].z = x, z or Z
		end
	end

	-- The side saw the place empty in the last scan.
	local function clear(x, z)
		know(x, z, { worth = 0, fixed = 0, extractors = 0, mobile = 0, lookedAt = frame })
	end

	before_each(function()
		units = {}
	end)

	describe("an extractor beside the way", function()
		-- On the march to 7000, at 3000.
		local function march(dials, setup)
			load(table.merge({ loot = 1000 }, dials or {}), setup)
			build(TARGET, Z, 100)
			turns(2)
			put(3000)
			turns(2)
			assert.are.same({ "march", TARGET }, { wave().state, wave().target.x })
		end

		local function show(x, z, strength)
			build(x, z, 1550, strength)
			know(x, z, { extractors = 1 })
		end

		local function isTaken(x, z)
			turns()
			return wave().state == "attack" and wave().target.x == x and wave().target.z == z
		end

		it("is taken when it is near enough and they can beat what is there", function()
			for name, case in pairs({
				["near"] = { z = 5000, isTaken = true },
				["further away"] = { z = 5001 },
				["with a turret"] = { z = 4700, strength = 800, isTaken = true },
				["with more than they can beat"] = { z = 4700, strength = 801 },
				["without the dial"] = { z = 4700, loot = 0 },
				["left out for now"] = { z = 4700, isLeftOut = true },
				["in the sea"] = { z = 4700, height = -50 },
			}) do
				units = {}
				march({ loot = case.loot }, {
					groundHeight = function(_, z)
						return z > 4500 and case.height or 50
					end,
				})
				ai.armies[0].skip[ai.CellAt(3000, case.z)] = case.isLeftOut and math.huge or nil
				show(3000, case.z, case.strength)
				assert.are.equal(case.isTaken or false, isTaken(3000, case.z), name)
			end
		end)

		it("is the nearest one, two on one march, and then they go on where they were", function()
			march({ route = 1, pace = 1 })
			local target, goal = wave().target, wave().goal
			wave().nextGoal = { x = 6000, z = 4000 }
			show(3000, 4900)
			show(2400, 4000)
			assert.is_true(isTaken(2400, 4000))
			assert.is_nil(wave().pace)
			clear(2400, 4000)
			turns()
			assert.are.same({ "march", target, goal }, { wave().state, wave().target, wave().goal })
			assert.are.same({ { x = 6000, z = 4000 }, 60 }, { wave().nextGoal, wave().pace })
			assert.is_true(isTaken(3000, 4900))
			turns(1800 / TURN + 1) -- nobody gets there
			assert.are.same({ "march", target }, { wave().state, wave().target })
			show(3000, 3500)
			assert.is_false(isTaken(3000, 3500))
		end)
	end)

	describe("a rich field of wrecks", function()
		local FIELD, FIRST, SECOND = 5000, 11, 12

		-- With an enemy whom they cannot beat, so that the field is all that they can go for.
		local function loadField(case)
			for unitID = FIRST, case.count or SECOND do
				add(unitID, case.defID or BOT, case.x or 3500)
				units[unitID].commands = case.commands
			end
			load({ fieldWorth = case.fieldWorth or 0.5, botRange = 6000, harvest = case.harvest or 0 }, {
				features = {
					[1] = { defID = WRECK, x = FIELD, z = Z, metal = case.metal or 700 },
					[2] = { defID = WRECK, x = FIELD - 500, z = Z, metal = 300 },
					[3] = { defID = WRECK, x = FIELD - 1100, z = Z, metal = case.other or 0 },
				},
			})
			build(7600, Z, 100, 5000)
			if case.strength then
				build(FIELD, Z + 500, 0, case.strength)
			end
			if case.isClosed then
				ai.LogFailure(0, BOT, FIELD, Z, "reach")
			end
			for _ = 1, 257 do -- the whole map, and then what is rich
				ai.StepWrecks()
			end
			turns(3)
		end

		-- The wave is at the field and sees nobody there.
		local function hold(case)
			loadField(case or {})
			put(3800) -- where it gathers
			turns(2)
			assert.are.equal("attack", wave().state)
			put(FIELD - 510)
			know(FIELD, Z, { lookedAt = math.huge })
			turns(2)
			assert.are.equal("attack", wave().state)
			put(FIELD - 490)
			turns(2)
			assert.are.same({ "hold", FIELD }, { wave().state, wave().goal.x })
		end

		it("is a target when enough free reclaimers can be there in time and they can beat what is near", function()
			for name, case in pairs({
				["two bots near"] = { isTarget = true },
				["one bot"] = { count = FIRST },
				["bots too far away"] = { x = 2899 },
				["bots just near enough"] = { x = 2900, isTarget = true },
				["constructors that harvest"] = { x = 3800, defID = CONSTRUCTOR, harvest = 1, isTarget = true },
				["constructors that do not"] = { x = 3800, defID = CONSTRUCTOR },
				["constructors that build"] = { x = 3800, defID = CONSTRUCTOR, harvest = 1, commands = 1 },
				["bots that do not get there"] = { isClosed = true },
				["less metal"] = { metal = 699 },
				["enemies there"] = { strength = 800, isTarget = true },
				["more enemies there"] = { strength = 801 },
				["without the dial"] = { fieldWorth = 0 },
			}) do
				units = {}
				loadField(case)
				assert.are.equal(case.isTarget and FIELD or nil, wave() and wave().target.x, name)
			end
		end)

		it("counts no reclaimer that goes to another field", function()
			loadField({ strength = 801, other = 150 }) -- so that no wave takes it
			local function count()
				ai.slotFrame = ai.slotFrame + 1
				return #ai.FieldObjectives(0)
			end
			ai.ClaimField(SECOND, ai.CellAt(FIELD, Z))
			ai.ClaimField(FIRST, ai.CellAt(FIELD - 500, Z)) -- part of it
			assert.are.equal(1, count())
			ai.ClaimField(FIRST, ai.CellAt(FIELD - 1100, Z))
			assert.are.equal(0, count())
		end)

		it("is none for aircraft, and none while it is left out", function()
			loadField({})
			wave().count = 0 -- as if those that go there were lost
			local function best(kind)
				return (ai.BestTarget(0, kind, RALLY, Z, 1000, 1))
			end
			assert.are.same({ FIELD, nil }, { best("land"), best("air") })
			ai.armies[0].skip[ai.CellAt(FIELD, Z)] = math.huge
			assert.is_nil(best("land"))
		end)

		it("is worth its dial times its metal, as much as an extractor at most", function()
			-- A building that is worth so much is 1400 away, and the field 3400.
			for _, case in ipairs({ { 1400, 560, FIELD }, { 1000, 560, 3000 }, { 9000, 630, 3000 } }) do
				units = {}
				for unitID = FIRST, SECOND do
					add(unitID, BOT, 3500)
				end
				load({ fieldWorth = 1, botRange = 6000 }, {
					features = { [1] = { defID = WRECK, x = FIELD, z = Z, metal = case[1] } },
				})
				build(3000, Z, case[2])
				for _ = 1, 257 do
					ai.StepWrecks()
				end
				turns(3)
				assert.are.equal(case[3], wave().target.x, case[1])
			end
		end)

		it("is held for 90 seconds, though nobody is there and nobody moves, and then left out", function()
			hold()
			local group, since = wave(), frame
			assert.is_true(ai.heldFields[0][ai.CellAt(FIELD, Z)] == group)
			turns(2700 / TURN - 2)
			assert.are.equal("hold", group.state)
			turns(2)
			assert.are.same({ "no_target", true }, { group.endedBy, frame > since })
			assert.are.same({}, ai.heldFields[0])
			assert.is_true(ai.armies[0].skip[ai.CellAt(FIELD, Z)] > frame)
		end)

		it("is left when less than 300 metal are there", function()
			for metal, isOut in pairs({ [300] = true, [299] = false }) do
				units = {}
				hold()
				game.features[1].metal, game.features[2] = metal, nil
				turns(600 / TURN)
				assert.are.equal(isOut, wave() ~= nil)
			end
		end)

		it("is where they come back to when they drove somebody off", function()
			loadField({})
			ai.levelOf[0].contact = 1
			put(3800)
			turns(2)
			put(FIELD - 490)
			know(FIELD, Z, { lookedAt = math.huge })
			turns(2)
			local holdsUntil = assert(wave().holdsUntil)
			ai.viewOf[0].scannedAt = 500
			know(FIELD, Z + 600, { mobile = 200, mobileX = FIELD, mobileZ = Z + 600, mobileAt = 500 })
			turns()
			assert.are.same({ "attack", Z + 600 }, { wave().state, wave().target.z })
			clear(FIELD, Z + 600)
			turns()
			assert.are.same({ "hold", FIELD, Z }, { wave().state, wave().goal.x, wave().goal.z })
			assert.are.equal(holdsUntil, wave().holdsUntil)
		end)

		it("takes two reclaimers in each cell while they hold it, else one", function()
			hold()
			ai.ReleaseField(FIRST)
			ai.ReleaseField(SECOND)
			local function best(unitID)
				return (ai.BestField(0, unitID, BOT, 6000))
			end
			local function claim(unitID)
				local x, _, cell = ai.BestField(0, unitID, BOT, 6000)
				ai.ClaimField(unitID, cell)
				return x
			end
			game.features[2] = nil
			for _ = 1, 256 do
				ai.StepWrecks()
			end
			add(13, BOT, 3500)
			assert.are.same({ FIELD, FIELD }, { claim(FIRST), claim(SECOND) })
			assert.is_nil(best(13))
			ai.ReleaseField(FIRST)
			assert.are.equal(FIELD, best(13))
			wave().state = "attack"
			assert.is_nil(best(13))
		end)

		local function heldBy()
			return ai.heldFields[0][ai.CellAt(FIELD, Z)]
		end

		it("needs reclaimers again once the wave that took it is gone with its team", function()
			loadField({})
			for unitID = FIRST, SECOND do
				units[unitID].x = 1000
			end
			ai.slotFrame = ai.slotFrame + 1
			assert.are.equal(1, #ai.FieldObjectives(0))
			assert.is_true(heldBy() == wave())
			wave().count = 0 -- nobody plans it any more
			ai.slotFrame = ai.slotFrame + 1
			assert.are.same({}, ai.FieldObjectives(0))
			assert.is_nil(heldBy())
		end)

		it("is free again when its wave is called home, and when that joins another one", function()
			loadField({})
			local group = wave()
			ai.armies[0].alarm = { x = BASE, z = Z, strength = 5000, answerAt = 0, last = frame }
			turns()
			assert.are.same({ "alarm", nil }, { group.endedBy, heldBy() })

			units = {}
			loadField({})
			group, ai.armies[0].nextWaveAt = wave(), math.huge
			assert.is_true(heldBy() == group)
			for unitID = 21, 35 do
				add(unitID, TANK, RALLY)
			end
			turns(2)
			-- A larger one beside it, on its way to somewhere else.
			local large = table.merge(group, { count = 0, threat = 0, launched = 0 }) ---@type any
			large.field, large.target, large.cell = nil, { x = 7600, z = Z }, ai.CellAt(7600, Z)
			for unitID = 21, 35 do
				ai.JoinGroup(unitID, TANK, large)
			end
			table.insert(ai.armies[0].waves, large)
			ai.levelOf[0].regroup = 1
			turns()
			assert.is_true(group.joined == large)
			assert.is_nil(heldBy())
		end)

		it("is no target for a second wave", function()
			loadField({})
			local first = wave()
			for unitID = 21, 25 do
				add(unitID, TANK, RALLY)
			end
			turns(3)
			assert.are.same({ first }, ai.armies[0].waves)
		end)
	end)

	describe("an outer metal spot", function()
		local OUTER, ENEMY_Z = 5000, 6600

		-- Nothing is left at the target of the wave, and the enemy beside the spot is too strong for it.
		local function finish(case)
			case = case or {}
			add(21, MEX, OUTER)
			add(22, MEX, 1900)
			load({ hold = case.hold or 1 })
			build(TARGET, Z, 100)
			build(case.enemyX or OUTER, case.enemyZ or ENEMY_Z, 0, 5000)
			turns(2)
			put(5800)
			turns(2)
			assert.are.same({ "attack", TARGET }, { wave().state, wave().target.x })
			local group = wave()
			units[21] = not case.isLost and units[21] or nil
			ai.levelOf[0].waveMetal = case.waveMetal or 500
			clear(TARGET, Z)
			turns()
			return group
		end

		it("is held by a wave without a target, as long as enemies are known near it", function()
			for name, case in pairs({
				["near enemies"] = { isHeld = true },
				["with enemies further away"] = { enemyZ = 7200 },
				["with enemies further away at an angle"] = { enemyX = 6600, enemyZ = 6800 },
				["with too many enemies around it"] = { enemyZ = 4600 },
				["near home alone"] = { isLost = true },
				["without the dial"] = { hold = 0 },
				["by less than half of the smallest wave"] = { waveMetal = 1601 },
				["by half of the smallest wave"] = { waveMetal = 1600, isHeld = true },
			}) do
				units = {}
				local group = finish(case)
				assert.are.equal(case.isHeld and "hold" or "no_target", group.endedBy or group.state, name)
				assert.are.equal(case.isHeld and OUTER or nil, wave() and wave().goal.x, name)
			end
		end)

		it("keeps them longer than a place where they are stuck, and they follow it to a new one", function()
			local group = finish()
			put(OUTER)
			turns(3000 / TURN)
			assert.are.equal("hold", group.state)
			local spot = { x = 5600, z = Z }
			ai.plans[99] = { teamID = 0, need = "extractor", amount = 1, spot = spot }
			ai.claims[0][spot] = 99
			turns()
			assert.are.same({ "hold", OUTER }, { group.state, group.goal.x }) -- until it asks again
			turns(900 / TURN - 1)
			assert.are.same({ "hold", 5600 }, { group.state, group.goal.x })
			know(OUTER, ENEMY_Z, { fixed = 0 })
			build(7600, 7600, 0, 5000) -- more than 3000 away
			turns(900 / TURN + 1)
			assert.are.equal("no_target", group.endedBy)
		end)

		it("is searched from the enemy's side on, at a query for each one that could do", function()
			local group = finish()
			put(OUTER)
			turns(2)
			-- What is left of a frame in which they ask again, against one in which they do not.
			local function cost()
				local left = {}
				for i, lookAt in ipairs({ math.huge, 0 }) do
					group.lookAt = lookAt
					game.run(frame, frame)
					left[i], frame = ai.queriesLeft, frame + TURN
				end
				return left[1] - left[2]
			end
			game.add(23, { defID = MEX, team = 0, x = 3000, z = Z }) -- further back
			assert.are.equal(1, cost())
			game.add(24, { defID = MEX, team = 0, x = 7190, z = 2500 }) -- with nobody near it
			assert.are.equal(2, cost())
			assert.are.same({ "hold", OUTER }, { group.state, group.goal.x })
		end)

		it("does not keep them from going for less when no others are at home", function()
			local group = finish({ waveMetal = 1600 })
			put(OUTER)
			game.gadget:MetaUnitRemoved(1, TANK, 0)
			units[1] = nil
			turns(2)
			assert.are.equal("hold", group.state)
			turns(7200 / TURN)
			assert.are.equal("joined", group.endedBy) -- the next wave
		end)

		it("is where the next wave starts from", function()
			local group = finish()
			put(OUTER)
			turns(3)
			know(OUTER, ENEMY_Z, { fixed = 700, worth = 10 })
			turns()
			local next = wave()
			assert.is_true(next ~= group)
			assert.are.same({ 1, 5, OUTER, true }, { #ai.armies[0].waves, next.count, next.goal.x, next.isAtFront })
			assert.is_true(group.joined == next)
		end)
	end)
end)
