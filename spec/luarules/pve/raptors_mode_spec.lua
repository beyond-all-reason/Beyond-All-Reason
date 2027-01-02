local PveSupport = VFS.Include("spec/luarules/pve/support.lua")
local PveSpawner = VFS.Include("spec/support/pve_spawner.lua")

local PLAYER_TEAM, PVE_TEAM = PveSupport.PLAYER_TEAM, PveSupport.PVE_TEAM
local EGG_HEALTH = 2000

local UNITS = PveSpawner.withUnits(PveSupport.defs(), {
	small_beast = { speed = 50, canmove = true, metalcost = 1499.5 },
	medium_beast = { speed = 50, canmove = true, metalcost = 1501 },
	largest_medium_beast = { speed = 50, canmove = true, metalcost = 7500 },
	large_beast = { speed = 50, canmove = true, metalcost = 7501 },
})

local COLORS = table.toSet({
	"pink",
	"white",
	"red",
	"blue",
	"darkgreen",
	"purple",
	"green",
	"yellow",
	"darkred",
	"acidgreen",
})

describe("pve raptor mode", function()
	local game ---@type PveGame
	local features ---@type table<integer, table> living ones
	local featureCount ---@type integer
	local decays ---@type integer[] featureIDs in the order they lost health
	local refusesFeatures ---@type boolean

	local function addFeature(name, allyTeamID)
		featureCount = featureCount + 1
		features[featureCount] = { name = name, allyTeamID = allyTeamID, health = EGG_HEALTH, frame = game.frame }
		game:callin("FeatureCreated", featureCount, allyTeamID)
		return featureCount
	end

	local function removeFeature(featureID)
		local allyTeamID = features[featureID].allyTeamID
		features[featureID] = nil
		game:callin("FeatureDestroyed", featureID, allyTeamID)
	end

	local engine = {
		CreateFeature = function(name, x, y, z, heading, teamID)
			if refusesFeatures then
				return nil
			end
			local featureID = addFeature(name, teamID)
			local egg = features[featureID]
			egg.x, egg.y, egg.z, egg.heading = x, y, z, heading
			return featureID
		end,
		SetFeatureMoveCtrl = function(featureID, isEnabled, ...)
			features[featureID].moveCtrl = { isEnabled, ... }
		end,
		SetFeatureVelocity = function(featureID, ...)
			features[featureID].velocity = { ... }
		end,
		SetFeatureResources = function(featureID, ...)
			features[featureID].resources = { ... }
		end,
		SetFeatureHealth = function(featureID, health, checkDestruction)
			features[featureID].health = health
			decays[#decays + 1] = featureID
			if health <= 0 and checkDestruction then
				removeFeature(featureID)
			end
		end,
		GetFeatureHealth = function(featureID)
			return features[featureID].health
		end,
		GetFeatureDefID = function(featureID)
			return features[featureID].name
		end,
		GetFeatureAllyTeam = function(featureID)
			return features[featureID].allyTeamID
		end,
		GetAllFeatures = function()
			return table.sortedKeys(features)
		end,
	}

	local function newGame(config)
		features, featureCount, decays, refusesFeatures = {}, 0, {}, false
		game = PveSupport.newGame(
			"raptors",
			{ files = { "modes/raptors" }, defs = UNITS, engine = engine, config = config }
		)
		game.env.FeatureDefs = setmetatable({}, {
			__index = function(_, name)
				return { name = name }
			end,
		})
		game:runTo(1) -- the start units are gone
	end

	local function kill(name, count)
		for _ = 1, count or 1 do
			game:destroyUnit(game:createUnit(name, 1000, 2000, PVE_TEAM))
		end
	end

	before_each(function()
		newGame()
	end)

	it("takes no units from others", function()
		local unitDefID = UNITS.byName.armpw.id
		assert.is_false(game.gadget:AllowUnitTransfer(1, unitDefID, PLAYER_TEAM, PVE_TEAM))
		assert.is_true(game.gadget:AllowUnitTransfer(1, unitDefID, PVE_TEAM, PLAYER_TEAM))
	end)

	it("can only define what context.lua declares for a mode", function()
		assert.has_error(function()
			game.pve.mode.onEggLaid = function() end
		end)
	end)

	it("does not scale the difficulty", function()
		assert.is_nil(game.pve.mode.difficultyScale)
	end)

	describe("eggs", function()
		it("are dropped with the odds, size and value of the unit cost", function()
			local expected = {
				small_beast = { size = "s", chance = 0.33, metal = 1500 },
				medium_beast = { size = "m", chance = 0.66, metal = 991 },
				largest_medium_beast = { size = "m", chance = 0.66, metal = 4950 },
				large_beast = { size = "l", chance = 1, metal = 2476 },
			}
			for name, egg in pairs(expected) do
				newGame()
				kill(name, 3000)
				game:runTo(100)
				assert.near(egg.chance, featureCount / 3000, egg.chance == 1 and 0 or 0.04, name)
				for _, feature in pairs(features) do
					assert.equal(egg.size, feature.name:match("^raptor_egg_(%l)_"))
					local metal = egg.metal
					assert.same({ metal, metal, metal * 10, 1, metal, metal }, feature.resources)
				end
			end
		end)

		it("fall from where the unit died", function()
			kill("large_beast")
			game:runTo(game.frame + 1)
			local egg = features[1]
			assert.same({ 1000, 120, 2000 }, { egg.x, egg.y, egg.z })
			assert.equal(PVE_TEAM, egg.allyTeamID)
		end)

		it("are thrown up, each in its own direction", function()
			kill("large_beast", 500)
			game:runTo(200)
			assert.equal(500, featureCount)
			local values = { {}, {}, {}, {} } ---@type table<integer, any>
			for _, egg in ipairs(features) do
				assert.same({ false, 1, 1, 1, 1, 1, 1, 1, 1, 1 }, egg.moveCtrl)
				for i, value in ipairs({ egg.heading, unpack(egg.velocity) }) do
					table.insert(values[i], value)
				end
			end
			for i, range in ipairs({ { -32768, 32767 }, { -0.3, 0.3 }, { 1.5, 3.5 }, { -0.3, 0.3 } }) do
				local tolerance = (range[2] - range[1]) * 0.05
				table.sort(values[i])
				local lowest, highest = values[i][1], values[i][500]
				assert.is_true(lowest >= range[1] - 0.001 and lowest < range[1] + tolerance, i)
				assert.is_true(highest <= range[2] + 0.001 and highest > range[2] - tolerance, i)
			end
		end)

		it("do without the ones that the engine refuses", function()
			refusesFeatures = true
			kill("large_beast", 4)
			game:runTo(game.frame + 1)
			refusesFeatures = false
			kill("large_beast")
			game:runTo(game.frame + 1)
			assert.equal(1, featureCount)
		end)

		it("have the color of the settings, else a random one", function()
			newGame(function(config)
				config.raptorEggs.large_beast = "yellow"
				config.raptorEggs.medium_beast = ""
			end)
			local function colorsOf(name)
				for featureID in pairs(features) do
					removeFeature(featureID)
				end
				kill(name, 400)
				game:runTo(game.frame + 60)
				local colors = {}
				for _, feature in pairs(features) do
					colors[feature.name:match("_(%l+)$")] = true
				end
				return colors
			end
			assert.same({ yellow = true }, colorsOf("large_beast"))
			assert.same(COLORS, colorsOf("medium_beast"))
			assert.same(COLORS, colorsOf("small_beast"))
		end)

		it("appear a few per frame, all within two seconds", function()
			local function eggsPerFrame(deaths)
				kill("large_beast", deaths)
				local counts = {}
				repeat
					local before = featureCount
					game:runTo(game.frame + 1)
					counts[#counts + 1] = featureCount - before
				until featureCount == before
				counts[#counts] = nil
				return counts
			end
			assert.same({ 4 }, eggsPerFrame(4))
			local counts = eggsPerFrame(100)
			assert.equal(25, #counts)
			assert.equal(4, math.max(unpack(counts)))
			counts = eggsPerFrame(1200)
			assert.equal(60, #counts)
			assert.equal(20, math.max(unpack(counts)))
		end)

		it("are not dropped by player units", function()
			game:destroyUnit(game:createUnit("large_beast", 1000, 2000, PLAYER_TEAM))
			game:runTo(100)
			assert.equal(0, featureCount)
		end)

		it("are also dropped by those that die after the end of the game, a few per frame", function()
			kill("large_beast", 10)
			game:runTo(game.frame + 1)
			assert.equal(4, featureCount)
			game:callin("GameOver")
			kill("large_beast", 10)
			game:destroyUnit(game:createUnit("large_beast", 1000, 2000, PLAYER_TEAM))
			game:transferUnit(game:createUnit("large_beast", 1000, 2000, PVE_TEAM), PLAYER_TEAM)
			game:runTo(game.frame + 1)
			assert.equal(8, featureCount)
			game:runTo(300)
			assert.equal(20, featureCount)
			assert.same({}, decays)
		end)

		it("are dropped by all that die with their team", function()
			for _ = 1, 100 do
				game:createUnit("large_beast", 1000, 2000, PVE_TEAM)
			end
			game.pve.gameOver = game.frame -- as in boss.lua, before the engine kills the units
			for _, unitID in ipairs(game:unitsOf(PVE_TEAM)) do
				game:destroyUnit(unitID)
			end
			game:runTo(game.frame + 60)
			assert.equal(100, featureCount)
		end)

		it("are on the list of queues of the dev command", function()
			kill("large_beast", 10)
			local queues = game.pve.mode.queues --[[@as table]]
			assert.equal(1, #queues)
			assert.equal(10, queues[1].pending)
		end)

		it("can be turned off in the settings", function()
			newGame(function(config)
				config.useEggs = false
			end)
			kill("large_beast", 10)
			game:runTo(100)
			assert.equal(0, featureCount)
			assert.is_nil(game.gadget.FeatureCreated)
			assert.is_false(game.gadget:AllowUnitTransfer(1, UNITS.byName.armpw.id, PLAYER_TEAM, PVE_TEAM))
		end)
	end)

	describe("decay of eggs", function()
		it("takes 40 health per 108 frames on average", function()
			for _ = 1, 500 do
				addFeature("raptor_egg_s_pink", PVE_TEAM)
			end
			game:runTo(1 + 11 * 108) -- a new egg waits for the next period
			local lost = 0
			for _, feature in pairs(features) do
				lost = lost + EGG_HEALTH - feature.health
			end
			assert.near(10 * 40, lost / 500, 25)
			local visited = table.count(table.toSet(decays))
			assert.is_true(visited > 490, visited)
		end)

		it("spreads the eggs over the frames", function()
			for _ = 1, 1080 do
				addFeature("raptor_egg_s_pink", PVE_TEAM)
			end
			for _ = 1, 108 do
				decays = {}
				game:runTo(game.frame + 1)
				assert.is_true(#decays <= 10)
			end
		end)

		it("destroys them, in three minutes on average", function()
			local eggs, frames = 200, 0
			for _ = 1, eggs do
				addFeature("raptor_egg_s_pink", PVE_TEAM)
			end
			local start = game.frame
			while next(features) and game.frame < 12000 do
				local before = table.count(features)
				game:runTo(game.frame + 1)
				frames = frames + (before - table.count(features)) * (game.frame - start)
			end
			assert.is_nil(next(features))
			assert.near(180, frames / eggs / 30, 10)
			decays = {}
			game:runTo(game.frame + 200)
			assert.same({}, decays)
		end)

		it("leaves other features alone", function()
			addFeature("raptor_egg_s_pink", PLAYER_TEAM)
			addFeature("corcom_dead", PVE_TEAM)
			removeFeature(addFeature("raptor_egg_s_pink", PVE_TEAM))
			game:runTo(1000)
			assert.same({}, decays)
		end)

		it("goes on after a reload", function()
			local egg = addFeature("raptor_egg_m_blue", PVE_TEAM)
			addFeature("raptor_egg_s_pink", PLAYER_TEAM)
			addFeature("corcom_dead", PVE_TEAM)
			game:runTo(10)
			game:reload()
			decays = {}
			game:runTo(3000)
			assert.is_true(#decays > 0)
			for _, featureID in ipairs(decays) do
				assert.equal(egg, featureID)
			end
		end)
	end)
end)
