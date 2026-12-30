-- ai.EnemySide of luarules/simpleai/targets.lua: the way in which the factories of a team open

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local COMMANDER, TANK, FACTORY = SimpleAISupport.COMMANDER, SimpleAISupport.TANK, SimpleAISupport.FACTORY
local SOUTH, EAST, NORTH, WEST = 0, 1, 2, 3 -- +z, +x, -z, -x

describe("SimpleAI's enemy side", function()
	-- Team 0, on a map of 8192 x 8192. The support raises an error for a read of an enemy team's start.
	local function load(setup)
		setup.teams = setup.teams or { [0] = "SimpleAI", [1] = "" }
		setup.unitDefs = SimpleAISupport.BUILDER_DEFS
		local game = SimpleAISupport.load(setup)
		return assert(game.ai), game
	end

	-- Of a team that starts there, at its start.
	local function facingFrom(x, z, setup)
		setup = setup or {}
		setup.startPositions = setup.startPositions or {}
		setup.startPositions[0] = { x = x, z = z }
		return (load(setup).EnemySide(0, x, z))
	end

	it("is where the box of the enemy is, by the longer axis", function()
		for facing, box in pairs({
			[SOUTH] = { x = 6900, z = 7000 },
			[EAST] = { x = 7000, z = 1100 },
			[NORTH] = { x = 1100, z = 1000 },
			[WEST] = { x = 1000, z = 6900 },
		}) do
			local ai = load({ startPositions = { [0] = { x = 4000, z = 4000 } }, startBoxes = { [1] = box } })
			local actual, dirX, dirZ = ai.EnemySide(0, 4000, 4000)
			assert.are.equal(facing, actual)
			local way = math.sqrt((box.x - 4000) ^ 2 + (box.z - 4000) ^ 2)
			assert.is_near((box.x - 4000) / way, dirX, 1e-5)
			assert.is_near((box.z - 4000) / way, dirZ, 1e-5)
		end
	end)

	it("is that of the nearest enemy box, not of the own side or Gaia", function()
		local setup = {
			teams = { [0] = "SimpleAI", [1] = "", [2] = "", [3] = "" },
			allyTeams = { [2] = 0 },
			startBoxes = {
				[0] = { x = 1000, z = 1500 },
				[1] = { x = 1500, z = 7000 },
				[3] = { x = 7000, z = 3000 },
				[9] = { x = 1000, z = 1000 },
			},
		}
		assert.are.equal(SOUTH, facingFrom(1000, 3000, setup))
		setup.startBoxes[1] = nil
		assert.are.equal(EAST, facingFrom(1000, 3000, setup))
	end)

	-- From a place in the north of the middle of a box that is a strip along the east of the map.
	it("is where the starts of the side lie mirrored in the enemy box, not its middle", function()
		local setup = {
			teams = { [0] = "SimpleAI", [1] = "", [2] = "" },
			allyTeams = { [2] = 0 },
			startPositions = { [0] = { x = 1000, z = 7000 }, [2] = { x = 1000, z = 5000 } },
			startBoxes = { [1] = { x = 7372, z = 4096, halfX = 820, halfZ = 4096 } },
		}
		assert.are.equal(NORTH, (load(setup).EnemySide(0, 6000, 6500))) -- the ally's, at 7192, 3192
		setup.startPositions[2] = { x = 1000, z = 7000 }
		assert.are.equal(NORTH, (load(setup).EnemySide(0, 6000, 3000))) -- at 7192, 1192
	end)

	-- The box ends at 6500 in the east. The mirrored start is moved to its edge at 6500, 5600.
	it("is where they lie next to the box, too, and the middle of one with none up to 1000 away", function()
		for x, expected in pairs({ [692] = { 0, 1 }, [691] = { -0.4472, 0.8944 } }) do
			local ai = load({
				startPositions = { [0] = { x = x, z = 8192 - 5600 } },
				startBoxes = { [1] = { x = 6000, z = 6000, halfX = 500, halfZ = 500 } },
			})
			local _, dirX, dirZ = ai.EnemySide(0, 6500, 5000)
			assert.is_near(expected[1], dirX, 1e-3)
			assert.is_near(expected[2], dirZ, 1e-3)
		end
	end)

	it("is the other side of the map without boxes", function()
		assert.are.equal(EAST, facingFrom(1000, 3000))
		assert.are.equal(WEST, facingFrom(7000, 3000))
		assert.are.equal(SOUTH, facingFrom(3000, 1000))
		assert.are.equal(NORTH, facingFrom(3000, 7000))
		-- With a box only that counts, even if it is further away.
		assert.are.equal(EAST, facingFrom(3000, 3800))
		assert.are.equal(SOUTH, facingFrom(3000, 3800, { startBoxes = { [1] = { x = 3500, z = 7900 } } }))
	end)

	-- The enemy that mirrors an ally can start much nearer than the one that mirrors the team.
	it("is that of the nearest mirrored start of its side without boxes", function()
		local function withAlly(x, z)
			local setup = { teams = { [0] = "SimpleAI", [1] = "", [2] = "" }, allyTeams = { [2] = 0 } }
			setup.startPositions = { [2] = { x = x, z = z } }
			return setup
		end
		assert.are.equal(SOUTH, facingFrom(3600, 300))
		assert.are.equal(EAST, facingFrom(3600, 300, withAlly(2400, 6500)))
		-- Here the ally itself starts on the other side, and mirrored it would be the team.
		assert.are.equal(EAST, facingFrom(1000, 3000, withAlly(7200, 5200)))
	end)

	-- The enemy starts at 7192, 5192 from there.
	it("is seen from the place, as an outpost can lie on another side of the enemy", function()
		local ai = load({ startPositions = { [0] = { x = 1000, z = 3000 } } })
		assert.are.equal(EAST, (ai.EnemySide(0, 1000, 3000)))
		assert.are.equal(SOUTH, (ai.EnemySide(0, 6000, 2000)))
		assert.are.equal(WEST, (ai.EnemySide(0, 8000, 5000)))
	end)

	it("is a fixed one from the middle of the map", function()
		local ai = load({ startPositions = { [0] = { x = 4096, z = 4096 } } })
		assert.are.same({ SOUTH, 0, 1 }, { ai.EnemySide(0, 4096, 4096) })
	end)

	it("is known before the first turn, and seen from the start in the middle of the game", function()
		local ai = load({ startPositions = { [0] = { x = 1000, z = 3000 } } })
		assert.is_nil(ai.armies[0])
		assert.is_nil(ai.commanderStart[0])
		assert.are.equal(EAST, (ai.EnemySide(0, 1000, 3000)))

		local adopting, game = load({
			teams = { [0] = false, [1] = "" },
			units = { [1] = { defID = COMMANDER, team = 0, x = 7000, z = 3000 } },
		})
		game.gadget:Initialize()
		game.env.GG.teamStartPoints = { [0] = { 1000, 0, 3000 } }
		adopting.AdoptTeam(0)
		assert.are.equal(EAST, (adopting.EnemySide(0, 1000, 3000)))
	end)

	it("does not depend on the enemies there are, in sight or not", function()
		for _, seenBy in ipairs({ {}, { [0] = "los" } }) do
			local ai, game = load({
				units = {
					[1] = { defID = COMMANDER, team = 0, x = 2000, z = 3500 },
					[50] = { defID = COMMANDER, team = 1, x = 2000, z = 1200, seenBy = seenBy },
					[51] = { defID = FACTORY, team = 1, x = 2000, z = 1000, seenBy = seenBy },
					[52] = { defID = TANK, team = 1, x = 2000, z = 1900, seenBy = seenBy },
				},
			})
			game.gadget:Initialize()
			game.run(0, 60)
			assert.are.equal(EAST, (ai.EnemySide(0, 2000, 3500)))
		end
	end)

	it("stays as it was at first", function()
		local setup = { startPositions = { [0] = { x = 1000, z = 3000 } }, startBoxes = {} }
		local ai = load(setup)
		local before = { ai.EnemySide(0, 1000, 3000) }
		ai.commanderStart[0] = { x = 3000, z = 7000 }
		setup.startBoxes[1] = { x = 1000, z = 100 }
		assert.are.same(before, { ai.EnemySide(0, 1000, 3000) })
	end)
end)
