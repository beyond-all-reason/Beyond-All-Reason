local PveSpawner = VFS.Include("spec/support/pve_spawner.lua")
local PveSupport = VFS.Include("spec/luarules/pve/support.lua")
local base64 = require("common/luaUtilities/base64")

local PLAYER_TEAM, PVE_TEAM = PveSupport.PLAYER_TEAM, PveSupport.PVE_TEAM
local MIN_X, MIN_Z, MAX_X, MAX_Z = unpack(PveSupport.PVE_BOX)
local MAP_SIZE = 4096
local TESTS_PER_FRAME = 24
local UNITS = PveSupport.defs()
local HIVE = "raptor_hive"
local TURRET = "raptor_turret_basic_t2_v1"
local GRACE = 24 -- seconds, with these options
local POLYGON_BOXES = base64.Encode(
	'{"startboxes":[{"poly":[{"x":0,"y":0},{"x":80,"y":200}]},'
		.. '{"poly":[{"x":100,"y":0},{"x":200,"y":0},{"x":100,"y":200}]}]}'
)
local OPTIONS = { raptor_difficulty = "epic", raptor_graceperiodmult = 0.1, raptor_queentimemult = 0.1 }
local SCAV_OPTIONS = { scav_difficulty = "epic", scav_graceperiodmult = 0.1, scav_bosstimemult = 0.1 }

local function always(value)
	return function()
		return value
	end
end

describe("pve burrows", function()
	local game ---@type PveGame
	local pve ---@type PveContext

	local updateBurrows ---@type fun()

	---Only units.lua and burrows.lua, past the first frame, which removes every unit of the PvE team.
	---Hives come only when a spec asks for them, until pve.updateBurrows = updateBurrows.
	---@param setup PveGameSetup|nil
	---@param modeName "raptors"|"scavengers"|nil raptors when nil
	local function newGame(setup, modeName)
		setup = setup or {}
		setup.files = { "burrows" }
		setup.options = table.merge(modeName == "scavengers" and SCAV_OPTIONS or OPTIONS, setup.options or {})
		game = PveSupport.newGame(modeName or "raptors", setup)
		pve = game.pve
		pve.limitTeamCount = 1 -- as anger.lua counts it
		updateBurrows = pve.updateBurrows
		pve.updateBurrows = function() end
		game:runTo(1)
	end

	local function setScum(isScum)
		game.env.GG.IsPosInRaptorScum = isScum
	end

	-- without the frames until then
	local function goToSecond(second)
		game.frame = second * 30
		game:runTo(game.frame + 1)
	end

	---@return { frame: integer, x: number, z: number, failed: boolean|nil } result filled when the search is over
	local function startSearch(search)
		local result = {}
		search.spread = search.spread or 100
		search.place = function(x, y, z)
			result.frame, result.x, result.z = game.frame, x, z
		end
		search.fail = function()
			result.frame, result.failed = game.frame, true
		end
		pve.startSearch(search)
		return result
	end

	local function hives()
		local found = {} ---@type table<integer, { x: number, z: number, name: string }>
		for i, unitID in ipairs(game:unitsOf(PVE_TEAM, UNITS.byName[HIVE].id)) do
			found[i] = game.created[unitID]
		end
		return found
	end

	-- until no search is left, and the frame after it, when a destroyed unit is gone
	local function finishSearches()
		local start = game.frame
		repeat
			game:runTo(game.frame + 1)
			assert.is_true(game.frame - start < 1000)
		until not pve.searches[1]
	end

	---The places of this many burrows that are tried one after another, each without the ones before.
	local function placeHives(tries)
		local places = {}
		pve.minBurrows = 1000
		for _ = 1, tries do
			updateBurrows()
			finishSearches()
			for _, unitID in ipairs(game:unitsOf(PVE_TEAM)) do
				if pve.burrows[unitID] then
					places[#places + 1] = game.created[unitID]
				end
				game:destroyUnit(unitID)
			end
			game:runTo(game.frame + 2)
		end
		return places
	end

	local function assertIn(place, minX, minZ, maxX, maxZ)
		assert.is_true(place.x >= minX and place.x <= maxX, "x " .. place.x)
		assert.is_true(place.z >= minZ and place.z <= maxZ, "z " .. place.z)
	end

	local function assertInPolygon(places)
		assert.equal(30, #places)
		for _, place in ipairs(places) do
			assert.is_true(place.x >= 2048 and place.x <= 4096 - place.z / 2)
		end
	end

	describe("position search", function()
		before_each(function()
			newGame()
		end)

		it("does 24 tests per frame for all searches together", function()
			local tests = 0
			setScum(function()
				tests = tests + 1
				return false
			end)
			local first = startSearch({ steps = { { area = "scum", tries = 40 }, { area = "scum", tries = 5 } } })
			local second = startSearch({ steps = { { area = "scum", tries = 40 } } })
			local perFrame = {}
			local start = game.frame
			for i = 1, 5 do
				tests = 0
				game:runTo(start + i)
				perFrame[i] = tests
			end
			assert.same({ TESTS_PER_FRAME, TESTS_PER_FRAME, TESTS_PER_FRAME, 85 - 3 * TESTS_PER_FRAME, 0 }, perFrame)
			assert.same({ frame = start + 2, failed = true }, first)
			assert.same({ frame = start + 4, failed = true }, second)
		end)

		it("places one thing per frame, in the order requested", function()
			setScum(always(true))
			local results = {}
			for i = 1, 5 do
				results[i] = startSearch({ steps = { { area = "scum", tries = 10 } } })
			end
			local start = game.frame
			game:runTo(start + 10)
			for i = 1, 5 do
				assert.equal(start + i, results[i].frame)
			end
		end)

		it("keeps the place in line of a search whose step fails", function()
			setScum(always(false))
			local relaxed =
				startSearch({ steps = { { area = "scum", tries = 50 }, { area = "startbox", tries = 10 } } })
			local easy = startSearch({ steps = { { area = "startbox", tries = 10 } } })
			local start = game.frame
			game:runTo(start + 10)
			assert.equal(start + 3, relaxed.frame)
			assert.is_nil(relaxed.failed)
			assert.equal(start + 4, easy.frame)
		end)

		it("goes on with a search that starts from the end of another one", function()
			setScum(always(false))
			local inner
			local steps = { { area = "scum", tries = 3 } }
			pve.startSearch({
				steps = steps,
				spread = 100,
				place = error,
				fail = function()
					inner = startSearch({ steps = steps })
				end,
			})
			game:runTo(game.frame + 1)
			assert.is_true(inner.failed)
			assert.same({}, pve.searches)
		end)

		it("does not look for scum on a map that is too small, or when it has to keep off it", function()
			local tests = 0
			setScum(function()
				tests = tests + 1
				return true
			end)
			local steps = { { area = "scum", tries = 5 } }
			local tooWide = startSearch({ steps = steps, spread = MAP_SIZE / 2 })
			local noScum = startSearch({ steps = steps, avoidScum = true })
			game:runTo(game.frame + 1)
			assert.is_true(tooWide.failed)
			assert.is_true(noScum.failed)
			assert.equal(0, tests)
		end)

		it("uses the distances of the step", function()
			local occupancy ---@type number
			local heightsAt ---@type table<integer, number>
			newGame({
				engine = {
					GetUnitsInRectangle = function(minX, _, maxX)
						occupancy = maxX - minX
						return {}
					end,
					GetGroundHeight = function(x)
						heightsAt[#heightsAt + 1] = x
						return 100
					end,
				},
			})
			heightsAt = {}
			startSearch({ spread = 0, steps = { { area = "spawnbox", tries = 1, flatRadius = 64, freeRadius = 36 } } })
			finishSearches()
			assert.equal(72, occupancy)
			assert.equal(128, math.max(unpack(heightsAt)) - math.min(unpack(heightsAt)))
			for _ = 1, 50 do
				local result = startSearch({
					spread = 0,
					steps = { { area = "spawnbox", tries = 200, edgeRadius = 1600 } },
				})
				finishSearches()
				assertIn(result, 1601, 1601, MAP_SIZE - 1601, MAP_SIZE - 1601)
			end
		end)

		it("looks at the ground and for units last, after the scum and the sight of the PvE team", function()
			local heights, searches = 0, 0
			newGame({
				engine = {
					GetGroundHeight = function()
						heights = heights + 1
						return 100
					end,
					GetUnitsInRectangle = function()
						searches = searches + 1
						return {}
					end,
				},
			})
			setScum(always(false))
			heights, searches = 0, 0
			local result = startSearch({
				steps = { { area = "scum", tries = 50 }, { area = "spawnbox", tries = 50, ownLos = true } },
			})
			finishSearches()
			assert.is_true(result.failed)
			assert.equal(100, heights) -- one for each place
			assert.equal(0, searches)
		end)

		it("takes only flat ground without units on the scum", function()
			newGame({
				engine = {
					GetGroundHeight = function(x)
						return x < 2000 and x or 100
					end,
					GetUnitsInRectangle = function(_, _, _, maxZ)
						return maxZ > 2000 and { 1 } or {}
					end,
				},
			})
			setScum(always(true))
			for _ = 1, 20 do
				local result = startSearch({ steps = { { area = "scum", tries = 200 } } })
				finishSearches()
				assertIn(result, 2000 - 100, 0, MAP_SIZE, 2000 - 100)
			end
		end)

		it("has a spawn box of at least 512 elmos after the grace period", function()
			newGame({
				options = { raptor_raptorstart = "initialbox" },
				engine = {
					GetAllyTeamStartBox = function()
						return 3900, 1000, 4096, 1100 -- counts as x 3782 to 4096 and z 834 to 1266
					end,
				},
			})
			local function range()
				local low, high = MAP_SIZE, 0
				for _ = 1, 200 do
					local result = startSearch({ steps = { { area = "spawnbox", tries = 1 } } })
					finishSearches()
					low, high = math.min(low, result.z), math.max(high, result.z)
				end
				return low, high
			end
			local low, high = range()
			assert.is_true(low >= 934 and high <= 1166)
			pve.config.burrowSpawnType = "initialbox_post"
			pve.updateSpawnBox()
			low, high = range()
			assert.is_true(low >= 894 and low < 934 and high <= 1206 and high > 1166)
		end)
	end)

	it("has a spawn box that grows by a hundredth of the map to each side per point of tech anger", function()
		newGame({
			engine = {
				GetAllyTeamStartBox = function()
					return 2000, 1500, 2600, 2100
				end,
			},
		})
		pve.config.burrowSpawnType = "initialbox_post"
		pve.techAnger = 10
		pve.updateSpawnBox()
		local lowX, highX, lowZ, highZ = MAP_SIZE, 0, MAP_SIZE, 0
		for _ = 1, 400 do
			local result = startSearch({ steps = { { area = "spawnbox", tries = 1 } } })
			finishSearches()
			lowX, highX = math.min(lowX, result.x), math.max(highX, result.x)
			lowZ, highZ = math.min(lowZ, result.z), math.max(highZ, result.z)
		end
		local growth = 0.1 * MAP_SIZE - 100 -- places keep off its edge by the spread
		assert.is_true(lowX >= 2000 - growth - 1 and lowX < 2000 - growth + 50, "low x " .. lowX)
		assert.is_true(highX <= 2600 + growth + 1 and highX > 2600 + growth - 50, "high x " .. highX)
		assert.is_true(lowZ >= 1500 - growth - 1 and lowZ < 1500 - growth + 50, "low z " .. lowZ)
		assert.is_true(highZ <= 2100 + growth + 1 and highZ > 2100 + growth - 50, "high z " .. highZ)
	end)

	describe("hives", function()
		it("come into the start box during the grace period, not on scum", function()
			newGame()
			local places = placeHives(20)
			assert.equal(20, #places)
			for _, place in ipairs(places) do
				assertIn(place, MIN_X, MIN_Z, MAX_X, MAX_Z)
			end
			setScum(function(x)
				return x < 3000
			end)
			local offScum = placeHives(40)
			assert.is_true(#offScum > 0 and #offScum < 40) -- a place on scum ends the search
			for _, place in ipairs(offScum) do
				assert.is_true(place.x >= 3000)
			end
		end)

		it("keep off scum until nine tenths of the grace period", function()
			newGame()
			setScum(always(true))
			goToSecond(GRACE * 0.9 - 0.6)
			assert.equal(0, #placeHives(2))
			goToSecond(GRACE * 0.9 + 0.4)
			assert.equal(2, #placeHives(2))
		end)

		it("come on scum all over the map after it", function()
			newGame()
			setScum(function(x)
				return x < 1000
			end)
			goToSecond(GRACE + 10)
			for _, place in ipairs(placeHives(20)) do
				assert.is_true(place.x < 1000)
			end
			assert.equal(20, #placeHives(20))
		end)

		it("stay in the start box with alwaysbox, whatever they see", function()
			newGame({
				options = { raptor_raptorstart = "alwaysbox" },
				engine = {
					IsPosInLos = function(_, _, _, allyTeamID)
						return allyTeamID == PVE_TEAM
					end,
				},
			})
			pve.techAnger = 100
			setScum(function(x)
				return x < 2000
			end)
			goToSecond(GRACE + 10)
			local places = placeHives(50)
			assert.equal(50, #places)
			for _, place in ipairs(places) do
				assertIn(place, MIN_X, MIN_Z, MAX_X, MAX_Z)
			end
		end)

		describe("that find no place in the start box", function()
			local function newRoughGame(options, sees)
				newGame({
					options = options,
					engine = {
						GetGroundHeight = function(x, z)
							local inBox = x >= MIN_X and x <= MAX_X and z >= MIN_Z and z <= MAX_Z
							return inBox and math.random(1000) or 100
						end,
						IsPosInLos = function(x, _, _, allyTeamID)
							return allyTeamID == PVE_TEAM and sees(x)
						end,
					},
				})
				setScum(always(false))
			end

			it("come into the box that grows with tech anger, where the PvE team sees", function()
				newRoughGame({}, function(x)
					return x > 1200
				end)
				goToSecond(GRACE + 10)
				pve.techAnger = 30 -- the box is 1229 wider on every side
				placeHives(1)
				assert.equal("initialbox_post", pve.config.burrowSpawnType)
				goToSecond(GRACE + 20)
				local places = placeHives(30)
				assert.is_true(#places >= 20)
				for _, place in ipairs(places) do
					assertIn(place, 1200 - 216, 0, MAP_SIZE, MAP_SIZE)
					assert.is_true(place.x < MIN_X or place.x > MAX_X or place.z < MIN_Z or place.z > MAX_Z)
				end
			end)

			it("do not come while the box does not grow", function()
				newRoughGame({}, always(true))
				pve.techAnger = 30
				goToSecond(5)
				assert.equal(0, #placeHives(5))
				newRoughGame({ raptor_raptorstart = "alwaysbox" }, always(true))
				pve.techAnger = 30
				goToSecond(GRACE + 10)
				assert.equal(0, #placeHives(5))
			end)

			it("come anywhere where no player sees them after a minute, and stay there", function()
				for _, start in ipairs({ "initialbox", "alwaysbox" }) do
					newRoughGame({ raptor_raptorstart = start }, always(false))
					pve.updateBurrows = updateBurrows
					pve.config.burrowSpawnRate = 1e9
					pve.minBurrows, pve.maxBurrows = 3, 3
					game:runTo(60 * 30)
					assert.same({}, hives())
					game:runTo(80 * 30)
					assert.equal(3, #hives())
					for _, unitID in ipairs(game:unitsOf(PVE_TEAM)) do
						game:destroyUnit(unitID)
					end
					game:runTo(100 * 30)
					assert.equal(3, #hives())
					for _, place in ipairs(hives()) do
						assert.is_true(place.x < MIN_X or place.x > MAX_X or place.z < MIN_Z or place.z > MAX_Z)
					end
				end
			end)

			it("still wait for a place in it when there was a hive already", function()
				local isRough = false
				newGame({
					engine = {
						GetGroundHeight = function()
							return isRough and math.random(1000) or 100
						end,
					},
				})
				pve.updateBurrows = updateBurrows
				pve.config.burrowSpawnRate = 1e9
				pve.minBurrows, pve.maxBurrows = 1, 1
				game:runTo(60)
				isRough = true
				game:destroyUnit(game:unitsOf(PVE_TEAM)[1])
				game:runTo(150 * 30)
				assert.same({}, hives())
				isRough = false
				game:runTo(160 * 30)
				assertIn(hives()[1], MIN_X, MIN_Z, MAX_X, MAX_Z)
			end)

			it("still wait for a place in it after a reload while hives stand", function()
				for modeName, option in pairs({ raptors = "raptor_raptorstart", scavengers = "scav_scavstart" }) do
					local isRough = false
					newGame({
						options = { [option] = "alwaysbox" },
						engine = {
							GetGroundHeight = function()
								return isRough and math.random(1000) or 100
							end,
							IsPosInLos = always(false),
						},
					}, modeName)
					pve.config.spawnChance = 1
					pve.minBurrows = 2
					for _ = 1, 2 do
						updateBurrows()
						finishSearches()
					end
					game:reload()
					pve = game.pve
					assert.equal(2, table.count(pve.burrows))
					pve.config.burrowSpawnRate, pve.config.spawnChance = 1e9, 1
					pve.minBurrows, pve.maxBurrows = 3, 3
					isRough = true
					game:runTo(150 * 30)
					assert.equal(2, table.count(pve.burrows))
					assert.equal("alwaysbox", pve.config.burrowSpawnType, modeName)
					isRough = false
					game:runTo(160 * 30)
					assert.equal(3, table.count(pve.burrows))
					for unitID in pairs(pve.burrows) do
						assertIn(game.created[unitID], MIN_X, MIN_Z, MAX_X, MAX_Z)
					end
				end
			end)

			it("do not come where nobody of the PvE team sees", function()
				newRoughGame({}, always(false))
				pve.techAnger = 30
				goToSecond(GRACE + 10)
				placeHives(1)
				goToSecond(GRACE + 20)
				assert.equal(0, #placeHives(5))
			end)

			it("need no sight but room without fog of war", function()
				newRoughGame({ disable_fogofwar = true }, always(false))
				goToSecond(GRACE + 10)
				pve.techAnger = 100
				placeHives(1)
				goToSecond(GRACE + 20)
				local places = placeHives(20)
				assert.is_true(#places > 10)
				local commander = game.units[game.commanderID]
				for _, place in ipairs(places) do
					local distance = math.max(math.abs(place.x - commander.x), math.abs(place.z - commander.z))
					assert.is_true(distance > 4 * 216)
				end
			end)
		end)

		it("come into a start box of any width", function()
			local function placeIn(minX, minZ, maxX, maxZ)
				newGame({
					engine = {
						GetAllyTeamStartBox = function()
							return minX, minZ, maxX, maxZ
						end,
					},
				})
				local lowX, highX = MAP_SIZE, 0
				local places = placeHives(20)
				assert.equal(20, #places, maxX - minX)
				for _, place in ipairs(places) do
					assertIn(place, minX, minZ, maxX, maxZ)
					lowX, highX = math.min(lowX, place.x), math.max(highX, place.x)
				end
				return lowX, highX
			end

			local lowX, highX = placeIn(2000, 1000, 2200, 3000)
			assert.is_true(lowX >= 2050 and highX <= 2150 and highX - lowX > 30) -- not all on one line
			placeIn(0, 0, 200, 200)
			lowX, highX = placeIn(2000, 1000, 2432, 3000)
			assert.same({ 2216, 2216 }, { lowX, highX })
			lowX, highX = placeIn(2000, 1000, 4000, 3000)
			assert.is_true(lowX >= 2216 and highX <= 3784 and highX - lowX > 500)
		end)

		it("stay in a polygon start box", function()
			newGame({ options = { mapmetadata_startbox_override = POLYGON_BOXES } })
			assertInPolygon(placeHives(30))
		end)

		describe("with avoid", function()
			local sees ---@type table<string, fun(x: number): boolean> sensor name -> what players see with it

			before_each(function()
				sees = { los = always(false), air = always(false), radar = always(false) }
				local function sensor(name)
					return function(x, _, _, allyTeamID)
						return allyTeamID == PLAYER_TEAM and sees[name](x)
					end
				end
				newGame({
					options = { raptor_raptorstart = "avoid" },
					engine = {
						IsPosInLos = sensor("los"),
						IsPosInAirLos = sensor("air"),
						IsPosInRadar = sensor("radar"),
					},
				})
			end)

			it("come anywhere on the map where no player sees them, but not on scum", function()
				sees.radar = function(x)
					return x < 1000
				end
				setScum(function(x)
					return x > 3500
				end)
				local outsideBox = 0
				for _, place in ipairs(placeHives(40)) do
					assert.is_true(place.x >= 1000 and place.x <= 3500)
					if place.x < MIN_X then
						outsideBox = outsideBox + 1
					end
				end
				assert.is_true(outsideBox > 0)
			end)

			it("give up radar cover first, then cover from the air", function()
				local function framesToPlace()
					local start = game.frame
					pve.SpawnBurrow()
					finishSearches()
					return game.frame - start, #hives()
				end
				local function framesFor(tests)
					return math.ceil(tests / TESTS_PER_FRAME)
				end
				sees.radar = always(true)
				assert.same({ framesFor(101), 1 }, { framesToPlace() })
				sees.air = function(x)
					return x < 3000 or x > 3010 -- the corners of the place too, so everywhere
				end
				local frames, count = framesToPlace()
				assert.is_true(frames >= framesFor(201) and count == 2)
				sees.los = always(true)
				assert.same({ framesFor(300), 2 }, { framesToPlace() })
			end)
		end)

		it("avoid the players on a map without start boxes", function()
			newGame({
				engine = {
					GetAllyTeamStartBox = always(nil),
					IsPosInLos = function(x, _, _, allyTeamID)
						return allyTeamID == PLAYER_TEAM and x > 2000
					end,
				},
			})
			assert.equal("avoid", pve.config.burrowSpawnType)
			local places = placeHives(20)
			assert.equal(20, #places)
			for _, place in ipairs(places) do
				assert.is_true(place.x <= 2000)
			end
		end)

		describe("when players do not choose their places in game", function()
			local function newFixedGame(box, options)
				newGame({
					startPosType = 0, -- so the box counts only while the files load
					options = options,
					engine = {
						GetAllyTeamStartBox = function()
							return unpack(box)
						end,
						IsPosInRadar = function(x, _, _, allyTeamID)
							return allyTeamID == PLAYER_TEAM and x < 1500
						end,
					},
				})
			end

			it("avoid them inside the box of the start script, also after the grace period", function()
				newFixedGame({ 1000, 2000, 2400, 3400 })
				assert.equal("avoid", pve.config.burrowSpawnType)
				for _, second in ipairs({ 1, GRACE + 10 }) do
					goToSecond(second)
					pve.techAnger = 50
					pve.updateSpawnBox()
					local places = placeHives(30)
					assert.equal(30, #places)
					for _, place in ipairs(places) do
						assertIn(place, 1500, 2216, 2400 - 216, 3400 - 216)
					end
				end
			end)

			it("come into a small box too", function()
				newFixedGame({ 2000, 2000, 2200, 3000 }) -- counts as 432 wide
				local places = placeHives(10)
				assert.equal(10, #places)
				for _, place in ipairs(places) do
					assertIn(place, 2100, 2216, 2100, 3000 - 216)
				end
			end)

			it("avoid them on the whole map with avoid, without a box, and after a reload", function()
				local function assertAnywhere()
					assert.equal("avoid", pve.config.burrowSpawnType)
					local places = placeHives(60)
					assert.equal(60, #places)
					local lowX, highX, lowZ, highZ = MAP_SIZE, 0, MAP_SIZE, 0
					for _, place in ipairs(places) do
						lowX, highX = math.min(lowX, place.x), math.max(highX, place.x)
						lowZ, highZ = math.min(lowZ, place.z), math.max(highZ, place.z)
					end
					assert.is_true(lowX >= 1500 and lowX < 2000 and highX > 3400)
					assert.is_true(lowZ < 1000 and highZ > 3000)
				end
				newFixedGame({ 1000, 2000, 2400, 3400 }, { raptor_raptorstart = "avoid" })
				assertAnywhere()
				newFixedGame({ 0, 0, MAP_SIZE, MAP_SIZE })
				assertAnywhere()

				newFixedGame({ 1000, 2000, 2400, 3400 })
				game:reload()
				pve = game.pve
				updateBurrows = pve.updateBurrows
				pve.updateBurrows = function() end
				assertAnywhere()
			end)

			it("stay in a polygon start box", function()
				newFixedGame(PveSupport.PVE_BOX, { mapmetadata_startbox_override = POLYGON_BOXES })
				assert.equal("initialbox", pve.config.burrowSpawnType)
				assertInPolygon(placeHives(30))
			end)
		end)

		it("stand without blocking, and are announced and counted", function()
			local blocking = {}
			newGame({
				engine = {
					SetUnitBlocking = function(unitID, ...)
						blocking[unitID] = { ... }
					end,
				},
			})
			local xp = {}
			pve.setPveXP = function(unitID)
				xp[#xp + 1] = unitID
			end
			local spawned = {}
			pve.mode.onBurrowSpawned = function(...)
				spawned[#spawned + 1] = { ... }
			end
			pve.SpawnBurrow()
			assert.is_nil(next(pve.burrows))
			game:runTo(2)

			local burrowID = next(pve.burrows)
			local hive = game.created[burrowID]
			assert.equal(HIVE, hive.name)
			assert.same({ [burrowID] = { false, false } }, blocking)
			assert.same({ burrowID }, xp)
			assert.same({ { burrowID, hive.x, 100, hive.z } }, spawned)
			assert.same({ { frame = 2, "RaptorEvent", "burrowSpawn" } }, game.events)
			assert.equal(1, game.rulesParams.raptor_hiveCount)
		end)

		it("are not announced when there is no place for them", function()
			newGame({ engine = { GetUnitsInRectangle = always({ 1 }) } })
			for _ = 1, 3 do
				pve.SpawnBurrow()
				finishSearches()
			end
			assert.equal(0, #hives())
			assert.same({}, game.events)
			assert.equal(0, game.rulesParams.raptor_hiveCount)
		end)

		it("may take the last unit slots", function()
			newGame()
			game.maxUnits = 1
			pve.SpawnBurrow()
			finishSearches()
			assert.equal(1, #hives())
		end)

		it("are forgotten without a turret wave when they are given away", function()
			newGame()
			pve.config.spawnChance = 1
			pve.SpawnBurrow()
			finishSearches()
			pve.SpawnBurrow()
			finishSearches()
			local given, killed = unpack(game:unitsOf(PVE_TEAM))
			local spawnQueue = pve.spawnQueue --[[@as { burrow: UnitID|nil }[] ]] -- the rest does not matter here
			spawnQueue[1] = { burrow = killed } -- done already
			spawnQueue[2] = { burrow = given }
			spawnQueue[3] = { burrow = killed }
			pve.spawnQueueIndex = 2

			game:transferUnit(given, PLAYER_TEAM)
			assert.same({ [killed] = true }, pve.burrows)
			assert.equal(1, game.rulesParams.raptor_hiveCount)
			assert.is_false(pve.turretWaveRequested)
			assert.same({ { burrow = killed }, {}, { burrow = killed } }, pve.spawnQueue)

			game:destroyUnit(killed, game.commanderID)
			assert.same({}, pve.burrows)
			assert.equal(0, game.rulesParams.raptor_hiveCount)
			assert.is_true(pve.turretWaveRequested)
			assert.same({ { burrow = killed }, {}, {} }, pve.spawnQueue)
		end)

		it("stay in the count that the interface shows when they die after the end of the game", function()
			newGame()
			for _ = 1, 2 do
				pve.SpawnBurrow()
				finishSearches()
			end
			local first, second = unpack(game:unitsOf(PVE_TEAM))
			game:destroyUnit(first, game.commanderID)
			assert.equal(1, game.rulesParams.raptor_hiveCount)
			game:callin("GameOver")
			game:destroyUnit(second)
			assert.equal(1, game.rulesParams.raptor_hiveCount)
			assert.same({}, pve.burrows)
		end)

		it("ask for turrets as often as spawnChance says", function()
			newGame()
			pve.config.spawnChance = 0.3
			local requests = 0
			for _ = 1, 2000 do
				pve.turretWaveRequested = false
				pve.onBurrowDestroyed()
				requests = requests + (pve.turretWaveRequested and 1 or 0)
			end
			assert.near(600, requests, 100)
		end)

		it("are the units of the list that tech anger allows, each with its chance", function()
			newGame({
				config = function(config)
					config.burrowUnitsList = {
						raptor_hive = { minAnger = 0, maxAnger = 50, chance = 0.5 },
						raptor_turret_basic_t3_v1 = { minAnger = 0, maxAnger = 50 }, -- with spawnChance
						raptor_turret_basic_t4_v1 = { minAnger = 50, maxAnger = 1000, chance = 1 },
					}
				end,
			})
			pve.config.spawnChance = 1
			local counts = {}
			local function spawnMany(techAnger)
				counts = {}
				pve.techAnger = techAnger
				for _ = 1, 200 do
					pve.SpawnBurrow()
					finishSearches()
					local unitID = game:unitsOf(PVE_TEAM)[1]
					if unitID then
						local name = game.created[unitID].name
						counts[name] = (counts[name] or 0) + 1
						assert.is_true(pve.burrows[unitID])
						game:destroyUnit(unitID)
						game:runTo(game.frame + 1)
					end
				end
			end
			spawnMany(0)
			assert.near(100, counts.raptor_hive, 35)
			assert.equal(200 - counts.raptor_hive, counts.raptor_turret_basic_t3_v1)
			spawnMany(50)
			assert.same({}, counts) -- both ends are exclusive
			spawnMany(51)
			assert.same({ raptor_turret_basic_t4_v1 = 200 }, counts)
		end)
	end)

	describe("number of hives", function()
		local tries ---@type integer[] seconds

		-- searches end at once, with or without a hive
		local function standInSearch(findsPlace)
			tries = {}
			pve.startSearch = function(search)
				tries[#tries + 1] = math.floor(game.frame / 30)
				if findsPlace then
					search.place(3000, 100, 3000)
				else
					search.fail()
				end
			end
		end

		before_each(function()
			newGame()
			pve.updateBurrows = updateBurrows
			pve.maxBurrows = 3
			pve.config.burrowSpawnRate = 1e9
		end)

		it("rises at once to the minimum, one per second", function()
			standInSearch(true)
			pve.config.burrowSpawnRate = -1 -- the first is due from the start
			pve.maxBurrows = 0
			pve.minBurrows = 3
			game:runTo(300)
			assert.equal(3, #hives())
			assert.same({ 0, 1, 2 }, tries)
		end)

		it("rises to the limit with one each burrowSpawnRate", function()
			standInSearch(true)
			pve.config.spawnChance = 0 -- no turret searches after the death
			pve.config.burrowSpawnRate = 9.5
			pve.minBurrows = 0
			game:runTo(55 * 30)
			assert.same({ 0, 10, 20 }, tries)

			game:destroyUnit(game:unitsOf(PVE_TEAM)[1]) -- the time ran on while the limit was reached
			game:runTo(85 * 30)
			assert.same({ 0, 10, 20, 60 }, tries)
		end)

		it("counts the bosses that are burrows", function()
			standInSearch(true)
			pve.config.burrowSpawnRate = -1 -- one is always due
			pve.minBurrows, pve.maxBurrows = 1, 1
			local bossID = game:createUnit(HIVE, 3000, 3000, PVE_TEAM)
			pve.burrows[bossID], pve.bossIDs[bossID] = true, true
			game:runTo(300)
			assert.same({}, tries)

			pve.maxBurrows = 2
			game:runTo(600)
			assert.equal(1, #tries)
		end)

		it("has one try at a time", function()
			newGame({
				engine = {
					GetGroundHeight = function()
						return math.random(1000)
					end,
				},
			})
			pve.updateBurrows = updateBurrows
			pve.minBurrows = 5
			pve.startSearch({
				steps = { { area = "startbox", tries = 2000 } },
				spread = 100,
				place = error,
			})
			for _ = 1, 150 do
				game:runTo(game.frame + 1)
				assert.is_true(#pve.searches <= 2)
			end
		end)

		it("sets the time of the first wave with the first hive, also when a boss came before it", function()
			standInSearch(false)
			game:runTo(60)
			pve.timeOfLastWave = 77
			standInSearch(true)
			game:runTo(120)
			assert.equal(GRACE + 10 - pve.config.spawnRate, pve.timeOfLastWave)

			pve.timeOfLastWave = 77
			pve.minBurrows = 2
			game:runTo(180)
			assert.equal(2, #hives())
			assert.equal(77, pve.timeOfLastWave)
		end)

		it("leaves the time of the last wave alone after a reload", function()
			game:runTo(60)
			game:reload()
			pve = game.pve
			pve.maxBurrows, pve.minBurrows = 5, table.count(pve.burrows) + 1
			pve.timeOfLastWave = 77
			standInSearch(true)
			game:runTo(120)
			assert.equal(pve.minBurrows, table.count(pve.burrows))
			assert.equal(77, pve.timeOfLastWave)
		end)

		it("widens the start box after the first try, then the more often the less grace period is left", function()
			local widened = {}
			pve.SetInitialSpawnBox = function()
				widened[#widened + 1] = math.floor(game.frame / 30)
			end
			pve.minBurrows = 2
			standInSearch(true)
			game:runTo(30)
			standInSearch(false)
			game:runTo(6 * 30)
			assert.same({ 0, 2, 4, 5 }, widened)
			standInSearch(true)
			game:runTo(7 * 30)
			standInSearch(false)
			pve.minBurrows = 3
			game:runTo(10 * 30)
			assert.same({ 0, 2, 4, 5 }, widened)
		end)

		it("lets the start box count as larger until there are two hives", function()
			local sees = true
			newGame({
				engine = {
					GetAllyTeamStartBox = function(allyTeamID)
						if allyTeamID == PVE_TEAM then
							return 3000, 3000, 3440, 3440 -- room for one
						end
						return 0, 0, 1000, 1000
					end,
					IsPosInLos = function(_, _, _, allyTeamID)
						return allyTeamID == PVE_TEAM and sees
					end,
				},
			})
			pve.updateBurrows = updateBurrows
			pve.config.burrowSpawnRate = 1e9
			pve.minBurrows = 2
			game:runTo(45)
			assert.equal(1, #hives())
			assertIn(hives()[1], 3000, 3000, 3440, 3440)

			sees = false
			game:runTo(5 * 30)
			assert.equal(1, #hives())
			sees = true
			game:runTo(8 * 30)
			assert.equal(2, #hives())
			local second = hives()[2]
			assertIn(second, 3000 - 1000, 3000 - 1000, MAP_SIZE, MAP_SIZE)
			assert.is_true(math.max(math.abs(second.x - hives()[1].x), math.abs(second.z - hives()[1].z)) > 216)
		end)
	end)

	describe("turret wave", function()
		local function turrets()
			return game:unitsOf(PVE_TEAM, UNITS.byName[TURRET].id)
		end

		local function newTurretGame(engine)
			newGame({
				config = function(config)
					config.raptorTurrets = {
						[TURRET] = { minQueenAnger = 10, spawnedPerWave = 6, maxExisting = 20, maxQueenAnger = 1000 },
					}
				end,
				engine = engine,
			})
			setScum(always(true))
			goToSecond(GRACE + 10)
			pve.config.spawnChance = 1.1 -- every roll passes
			pve.waveParameters.waveTechAnger = 100
		end

		before_each(function()
			newTurretGame()
		end)

		it("creates one turret per frame, all in the end", function()
			pve.spawnCreepStructuresWave()
			local def = UNITS.byName[TURRET]
			assert.equal((def.xsize + def.zsize) * 8 / 2 + 32, pve.searches[1].spread)
			for i = 1, 6 do
				assert.equal(i - 1, #turrets())
				game:runTo(game.frame + 1)
			end
			game:runTo(game.frame + 60)
			assert.equal(6, #turrets())
		end)

		it("gives each turret experience, and lets units walk through it", function()
			local blocking, xp = {}, {}
			newTurretGame({
				SetUnitBlocking = function(unitID, ...)
					blocking[unitID] = { ... }
				end,
			})
			pve.setPveXP = function(unitID)
				xp[unitID] = true
			end
			pve.spawnCreepStructuresWave()
			finishSearches()
			local expectedBlocking, expectedXP = {}, {}
			for _, unitID in ipairs(turrets()) do
				expectedBlocking[unitID], expectedXP[unitID] = { false, false }, true
			end
			assert.equal(6, #turrets())
			assert.same(expectedBlocking, blocking)
			assert.same(expectedXP, xp)
		end)

		it("leaves the last unit slots to hives", function()
			game.maxUnits = pve.budgets.reservedUnits
			pve.spawnCreepStructuresWave()
			finishSearches()
			assert.equal(0, #turrets())
			pve.SpawnBurrow()
			finishSearches()
			assert.equal(1, #hives())
		end)

		it("comes when a hive asked for it and every turretInterval", function()
			local waves = 0
			local wave = pve.spawnCreepStructuresWave
			pve.spawnCreepStructuresWave = function()
				waves = waves + 1
				wave()
			end
			pve.turretInterval = 600
			game:runTo(1100)
			assert.equal(0, waves)
			pve.turretWaveRequested = true
			game:runTo(1101)
			assert.is_false(pve.turretWaveRequested)
			game:runTo(1199)
			assert.equal(1, waves)
			game:runTo(1200)
			assert.equal(2, waves)
		end)

		it("waits until the places of the last one are searched for", function()
			setScum(always(false))
			pve.spawnCreepStructuresWave()
			assert.equal(6, #pve.searches)
			pve.turretWaveRequested = true
			game:runTo(game.frame + 1)
			assert.is_true(pve.turretWaveRequested)
			assert.is_true(#pve.searches <= 6)
			setScum(always(true))
			game:runTo(game.frame + 30)
			assert.is_false(pve.turretWaveRequested)
			assert.equal(12, #turrets())
		end)

		it("needs scum, and tries 55 places for each turret", function()
			local tests = 0
			setScum(function()
				tests = tests + 1
				return false
			end)
			pve.spawnCreepStructuresWave()
			game:runTo(game.frame + 60)
			assert.equal(6 * 55, tests)
			assert.equal(0, #turrets())
		end)

		it("asks for no place at the type limit", function()
			game.env.GG.UnitTypeLimits.IsAtLimit = always(true)
			pve.spawnCreepStructuresWave()
			assert.same({}, pve.searches)
		end)

		it("goes by the anger of the waves", function()
			for anger, count in pairs({ [9] = 0, [10] = 1, [1000] = 6, [1001] = 0 }) do
				pve.waveParameters.waveTechAnger = anger
				pve.spawnCreepStructuresWave()
				finishSearches()
				assert.equal(count, #turrets())
				for _, unitID in ipairs(turrets()) do
					game:destroyUnit(unitID)
				end
				game:runTo(game.frame + 2)
			end
		end)

		it("stops one above the number that is allowed", function()
			pve.waveParameters.waveTechAnger = 55 -- half of the 20, for one team
			for _ = 1, 5 do
				pve.spawnCreepStructuresWave()
				finishSearches()
			end
			assert.equal(11, #turrets())
		end)

		it("is larger against more teams, up to eight", function()
			for teams, count in pairs({ [1] = 6, [5] = 12, [8] = 17, [20] = 17 }) do
				-- the share of a team is a quarter, a half turret is a chance
				pve.limitTeamCount = teams
				pve.spawnCreepStructuresWave()
				local searches = #pve.searches
				assert.is_true(searches >= math.floor(count) - 1 and searches <= count + 1, teams .. ": " .. searches)
				finishSearches()
				for _, unitID in ipairs(turrets()) do
					game:destroyUnit(unitID)
				end
				game:runTo(game.frame + 2)
			end
		end)

		it("is thinned out by spawnChance and during the grace period", function()
			local function mean()
				local count = 0
				for _ = 1, 300 do
					pve.spawnCreepStructuresWave()
					count = count + #pve.searches
					while pve.searches[1] do
						table.remove(pve.searches).fail()
					end
				end
				return count / 300
			end
			pve.config.spawnChance = 0.99
			assert.near(5.94, mean(), 0.2)
			pve.gameSeconds = GRACE / 2
			assert.near(2.97, mean(), 0.4)
		end)

		it("gives only builders an order", function()
			local defs = PveSpawner.withUnits(UNITS, {
				tweaked_nest = { builder = true, workertime = 100, footprintx = 4, footprintz = 4 }, -- a factory has a yardmap too
			})
			newGame({
				defs = defs,
				config = function(config)
					config.raptorTurrets = {
						tweaked_nest = { minQueenAnger = 0, spawnedPerWave = 1, maxExisting = 20 },
						[TURRET] = { minQueenAnger = 0, spawnedPerWave = 1, maxExisting = 20 },
						no_such_turret = { minQueenAnger = 0, spawnedPerWave = 1, maxExisting = 20 },
					}
				end,
			})
			setScum(always(true))
			goToSecond(GRACE + 10)
			pve.config.spawnChance = 1.1
			pve.spawnCreepStructuresWave()
			finishSearches()
			assert.equal(2, #game:unitsOf(PVE_TEAM))
			assert.equal(1, #game.orders)
			local order = game.orders[1] --[[@as { unitID: integer, cmdID: integer, params: table<integer, number> }]]
			local nest = game.created[order.unitID]
			assert.equal("tweaked_nest", nest.name)
			assert.equal(game.env.CMD.PATROL, order.cmdID)
			assert.is_true(math.abs(order.params[1] - nest.x) <= 128 and math.abs(order.params[3] - nest.z) <= 128)
		end)
	end)

	describe("of the scavengers", function()
		local LOW, HIGH = 216, MAP_SIZE - 216 -- places keep off the edge of a box by the spread
		local GRACE_END = 12
		local PLAYERS_SEE = 1500 -- players' radar covers the map up to this x

		local ownSight ---@type fun(x: number, z: number): boolean

		-- Beacons stand already, or each failed search would widen the start box, and every type passes its roll
		local function newScavGame(options, setup)
			ownSight = always(false)
			setup = setup or {}
			setup.options = options
			setup.engine = table.merge({
				IsPosInLos = function(x, _, z, allyTeamID)
					return allyTeamID == PVE_TEAM and ownSight(x, z)
				end,
				IsPosInRadar = function(x, _, _, allyTeamID)
					return allyTeamID == PLAYER_TEAM and x < PLAYERS_SEE
				end,
			}, setup.engine or {})
			newGame(setup, "scavengers")
			pve.config.spawnChance = 1
			pve.burrows[1000001], pve.burrows[1000002] = true, true
		end

		-- The places of the beacons, with the smallest and largest x and z of them
		local function placeBeacons(tries)
			local places = placeHives(tries)
			local range = { minX = MAP_SIZE, maxX = 0, minZ = MAP_SIZE, maxZ = 0 }
			for _, place in ipairs(places) do
				assert.is_truthy(place.name:find("^scavbeacon_"))
				range.minX, range.maxX = math.min(range.minX, place.x), math.max(range.maxX, place.x)
				range.minZ, range.maxZ = math.min(range.minZ, place.z), math.max(range.maxZ, place.z)
			end
			return places, range
		end

		describe("beacons", function()
			it("come where nobody sees them, into a box that is larger than the start box from the start", function()
				newScavGame({ scav_scavstart = "initialbox" })
				ownSight = function(x)
					return x > 3000
				end
				pve.updateSpawnBox()
				local places, range = placeBeacons(150)
				assert.equal(150, #places)
				local growth = 0.15 * MAP_SIZE
				assert.is_true(range.minX >= PLAYERS_SEE + LOW and range.minX < MIN_X - 100) -- the corners of the place too
				assert.is_true(range.maxX <= 3000 - LOW and range.maxX > 2650)
				assert.is_true(range.minZ < MIN_Z + LOW and range.maxZ > MAX_Z - LOW)

				goToSecond(GRACE_END + 10)
				pve.techAnger = 20
				placeBeacons(1)
				assert.equal("initialbox_post", pve.config.burrowSpawnType)
				newScavGame({ scav_scavstart = "initialbox" }, {
					engine = { IsPosInRadar = always(false) },
				})
				pve.techAnger = 20
				for _, spawnType in ipairs({ "initialbox", "initialbox_post" }) do
					pve.config.burrowSpawnType = spawnType
					pve.updateSpawnBox()
					_, range = placeBeacons(300)
					local left = MIN_X - growth - 0.2 * MAP_SIZE + LOW -- a point for each of tech anger
					assert.is_true(range.minX >= left - 1 and range.minX < left + 120, spawnType .. range.minX)
				end
			end)

			it("come into the start box when all of the other is seen, also where players see it", function()
				for _, second in ipairs({ 1, GRACE_END + 10 }) do
					newScavGame({ scav_scavstart = "initialbox" }, {
						engine = { IsPosInRadar = always(true) },
					})
					ownSight = always(true)
					goToSecond(second)
					pve.techAnger = 50
					pve.updateSpawnBox()
					local places = placeBeacons(20)
					assert.equal(20, #places)
					for _, place in ipairs(places) do
						assertIn(place, MIN_X + LOW, MIN_Z + LOW, MAX_X - LOW, MAX_Z - LOW)
					end
				end
			end)

			it("stay in the start box with alwaysbox", function()
				newScavGame({ scav_scavstart = "alwaysbox" })
				goToSecond(GRACE_END + 10)
				pve.techAnger = 50
				pve.updateSpawnBox()
				ownSight = function(x)
					return x < 2700
				end
				local places = placeBeacons(50)
				assert.equal(50, #places)
				for _, place in ipairs(places) do
					assertIn(place, 2700 + LOW, MIN_Z + LOW, MAX_X - LOW, MAX_Z - LOW)
				end
			end)

			it("stay in a polygon start box when they are seen everywhere", function()
				newScavGame({ scav_scavstart = "initialbox", mapmetadata_startbox_override = POLYGON_BOXES })
				ownSight = always(true)
				assertInPolygon(placeBeacons(30))
			end)

			it(
				"come anywhere with avoid, also where scavengers see, but give up radar cover, then air cover",
				function()
					local function isInAirSight(x)
						return x < 1300
					end
					for _, case in ipairs({
						{ hiddenFrom = PLAYERS_SEE },
						{ hiddenFrom = 1300, radar = always(true), air = isInAirSight },
						{ hiddenFrom = 1000, radar = always(true), air = always(true) },
					}) do
						newScavGame({ scav_scavstart = "avoid" }, {
							engine = {
								IsPosInRadar = case.radar,
								IsPosInAirLos = function(x, _, _, allyTeamID)
									return allyTeamID == PLAYER_TEAM and case.air ~= nil and case.air(x)
								end,
								IsPosInLos = function(x, _, _, allyTeamID)
									return allyTeamID == PVE_TEAM or x < 1000
								end,
							},
						})
						local places, range = placeBeacons(100)
						assert.equal(100, #places)
						assert.is_true(range.minX >= case.hiddenFrom + LOW and range.minX < case.hiddenFrom + 500)
						assert.is_true(range.maxX > 3500)
					end
				end
			)

			it("need room to the units of all teams without fog of war", function()
				for _, spawnType in ipairs({ "initialbox", "avoid" }) do
					newScavGame({ scav_scavstart = spawnType, disable_fogofwar = true }, {
						engine = {
							GetUnitsInRectangle = function(_, _, maxX)
								return maxX > 3000 and { 1 } or {}
							end,
						},
					})
					ownSight = always(true)
					pve.updateSpawnBox()
					local places, range = placeBeacons(150)
					assert.equal(150, #places)
					assert.is_true(range.maxX <= 3000 - 4 * LOW and range.maxX > 2000)
				end
			end)

			it("keep off scum during nine tenths of the grace period, with avoid too", function()
				for _, spawnType in ipairs({ "initialbox", "alwaysbox", "avoid" }) do
					newScavGame({ scav_scavstart = spawnType })
					setScum(always(true))
					goToSecond(GRACE_END * 0.9 - 1)
					assert.equal(0, #placeHives(2))
					goToSecond(GRACE_END * 0.9 + 0.5)
					assert.equal(2, #placeHives(2))
				end
			end)

			it("do not come to a shore, or a place that is partly in deadly water", function()
				local SHORE = 3000
				newScavGame({ scav_scavstart = "alwaysbox" }, { seaFrom = SHORE })
				local places = placeBeacons(100)
				assert.is_true(#places > 50)
				local onLand, atSea = 0, 0
				for _, place in ipairs(places) do
					onLand = onLand + (place.x < SHORE - 144 and 1 or 0)
					atSea = atSea + (place.x > SHORE + 144 and 1 or 0)
				end
				assert.is_true(onLand > 0 and atSea > 0)
				assert.equal(#places, onLand + atSea)

				-- flat enough, but the lower part is under the lava. A place there ends the search.
				newScavGame({ scav_scavstart = "alwaysbox" }, {
					engine = {
						GetGroundHeight = function(x)
							return x < SHORE and 100 or 90
						end,
					},
				})
				game.rulesParams.lavaLevel = 95
				places = placeBeacons(300)
				local width = SHORE - MIN_X - LOW -- of the places with their middle above it
				assert.near(300 * (width - 144) / width, #places, 40)
				for _, place in ipairs(places) do
					assert.is_true(place.x <= SHORE - 144)
				end
			end)

			it("are the first type of burrowOrder that anger allows and that passes its roll", function()
				newScavGame({})
				local order, rows = pve.config.burrowOrder, pve.config.burrowUnitsList
				local sorted = table.copy(order)
				table.sort(sorted)
				assert.same(table.sortedKeys(rows), sorted)

				local TRIES = 400
				pve.config.spawnChance = 0.5
				-- by tech anger: half of the tries for the first type that can come, half of the rest for the next one
				for anger, shares in pairs({
					[0] = { t1 = 0.5 },
					[10] = { t1 = 0.5, t2 = 0.25 },
					[20] = { t3 = 0.5, t1 = 0.25, t2 = 0.125 },
					[50] = { t3 = 0.5, t1 = 0.25, t4 = 0.125, t2 = 0.0625 },
					[80] = { t3 = 0.5, t4 = 0.25, t2 = 0.125 },
					[200] = { t3 = 0.5, t4 = 0.25 },
					[500] = { t4 = 0.5 },
				}) do
					pve.techAnger = anger
					local counts = { t1 = 0, t2 = 0, t3 = 0, t4 = 0 }
					for _, place in ipairs(placeBeacons(TRIES)) do
						local kind = place.name:match("t%d")
						counts[kind] = counts[kind] + 1
					end
					for kind, count in pairs(counts) do
						assert.near((shares[kind] or 0) * TRIES, count, shares[kind] and 45 or 0, anger .. kind)
					end
				end
			end)

			it("are counted without the bosses, which are burrows too", function()
				newScavGame({})
				pve.burrows[1000001], pve.burrows[1000002] = nil, nil
				local bossID = game:createUnit("scavengerbossv5_scav", 3000, 3000, PVE_TEAM)
				pve.burrows[bossID], pve.bossIDs[bossID] = true, true
				pve.SpawnBurrow()
				finishSearches()
				assert.equal(1, game.rulesParams.scav_hiveCount)
				pve.SpawnBurrow()
				finishSearches()
				assert.equal(2, game.rulesParams.scav_hiveCount)
				pve.forgetBurrow(bossID) -- before it leaves bossIDs
				assert.equal(2, game.rulesParams.scav_hiveCount)
			end)

			it("are beacons again when the scavengers take them back", function()
				newScavGame({})
				pve.burrows[1000001], pve.burrows[1000002] = nil, nil
				pve.SpawnBurrow()
				finishSearches()
				local beacon = next(pve.burrows) --[[@as UnitID]]
				local bossID = game:createUnit("scavengerbossv5_scav", 3000, 3000, PVE_TEAM)
				pve.burrows[bossID], pve.bossIDs[bossID] = true, true
				for _, unitID in ipairs({ beacon, bossID }) do
					game:transferUnit(unitID, PLAYER_TEAM)
				end
				assert.same({}, pve.burrows)
				assert.equal(0, game.rulesParams.scav_hiveCount)
				for _, unitID in ipairs({ beacon, bossID, game:createUnit("armpw", 2000, 2000, PLAYER_TEAM) }) do
					game:transferUnit(unitID, PVE_TEAM)
				end
				assert.same({ [beacon] = true, [bossID] = true }, pve.burrows)
				assert.equal(1, game.rulesParams.scav_hiveCount)
				assert.is_false(pve.turretWaveRequested)
				game:destroyUnit(beacon, game.commanderID)
				assert.same({ [bossID] = true }, pve.burrows)
				assert.equal(0, game.rulesParams.scav_hiveCount)
				assert.is_true(pve.turretWaveRequested)
			end)
		end)

		describe("turrets", function()
			local LAND, SEA, ANY = "corllt_scav", "armtl_scav", "armrad_scav"
			local shore ---@type number

			local function newTurretGame(setup, turrets)
				setup = setup or {}
				setup.config = function(config)
					config.scavTurrets = {}
					for name, surface in pairs(turrets) do
						config.scavTurrets[name] = {
							minBossAnger = 0,
							maxBossAnger = 1000,
							spawnedPerWave = 1,
							maxExisting = 1000,
							surfaceType = surface,
						}
					end
				end
				newScavGame({}, setup)
				setScum(always(true))
				goToSecond(GRACE_END + 10)
				pve.config.spawnChance = 1.1 -- every roll passes
				pve.waveParameters.waveTechAnger = 100
			end

			-- How many of each kind stand on land and in the sea after so many waves, each without the ones before
			local function placeWaves(waves)
				local counts = {}
				for _ = 1, waves do
					pve.spawnCreepStructuresWave()
					finishSearches()
					for _, unitID in ipairs(game:unitsOf(PVE_TEAM)) do
						local unit = game.created[unitID]
						local kind = unit.name .. (unit.x >= shore and " at sea" or " on land")
						counts[kind] = (counts[kind] or 0) + 1
						game:destroyUnit(unitID)
					end
					game:runTo(game.frame + 1)
				end
				return counts
			end

			it("stand on their own surface, as often as the first free places of 11 tries of five are on it", function()
				local WAVES = 400
				local spread = 80 -- a place this near to the shore is not flat, one this near to the map edge is not tried
				local width = MAP_SIZE - 2 * spread
				for _, seaShare in ipairs({ 0.1, 0.4 }) do
					shore = MAP_SIZE - spread - seaShare * width
					newTurretGame({
						seaFrom = shore,
						engine = { GetUnitsInRectangle = always({}), IsPosInRadar = always(false) },
					}, { [LAND] = "land", [SEA] = "sea", [ANY] = "mixed" })
					local counts = placeWaves(WAVES)
					local sea = (seaShare * width - spread) / (width - 2 * spread)
					assert.is_nil(counts[LAND .. " at sea"])
					assert.is_nil(counts[SEA .. " on land"])
					assert.near(WAVES * (1 - sea ^ 11), counts[LAND .. " on land"], 5)
					assert.near(WAVES * (1 - (1 - sea) ^ 11), counts[SEA .. " at sea"], 45)
					assert.near(WAVES * sea, counts[ANY .. " at sea"], 40)
					assert.equal(WAVES, counts[ANY .. " at sea"] + counts[ANY .. " on land"])
				end
			end)

			it("get 55 tries to find scum", function()
				newTurretGame(nil, { [LAND] = "land" })
				local tries = 0
				setScum(function()
					tries = tries + 1
					return false
				end)
				pve.spawnCreepStructuresWave()
				finishSearches()
				assert.equal(55, tries)
				assert.equal(0, #game:unitsOf(PVE_TEAM))
			end)

			it("keep a distance to other units that goes by the mean of their width and depth", function()
				for footprint, distance in pairs({ [2] = 80, [8] = 224 }) do -- 32 more than half of the mean
					local def = {
						health = 100,
						footprintx = footprint,
						footprintz = 2 * footprint,
						customparams = { isscavenger = true },
					}
					local widths = {}
					newTurretGame({
						defs = PveSpawner.withUnits(UNITS, { [LAND] = def }),
						engine = {
							IsPosInRadar = always(false), -- the first place is good
							GetUnitsInRectangle = function(xMin, _, xMax)
								widths[#widths + 1] = xMax - xMin
								return {}
							end,
						},
					}, { [LAND] = "land" })
					widths = {}
					pve.spawnCreepStructuresWave()
					finishSearches()
					assert.equal(1, #game:unitsOf(PVE_TEAM))
					assert.same({ 2 * distance }, widths)
				end
			end)

			it("that are factories get one order, for what they build", function()
				local LAB = "armlab_scav"
				newTurretGame(nil, { [LAB] = "land", [LAND] = "land" })
				game.orders = {}
				pve.spawnCreepStructuresWave()
				finishSearches()
				game:runTo(game.frame + 200)
				assert.equal(2, #game:unitsOf(PVE_TEAM))
				assert.equal(1, #game.orders)
				local order = game.orders[1] --[[@as { unitID: integer, cmdID: integer, params: table<integer, number> }]]
				local lab = game.created[order.unitID]
				assert.equal(LAB, lab.name)
				assert.equal(game.env.CMD.FIGHT, order.cmdID)
				assert.is_true(math.abs(order.params[1] - lab.x) <= 256 and math.abs(order.params[3] - lab.z) <= 256)
			end)
		end)
	end)

	describe("whole game", function()
		local MINUTES = 8
		-- How many stand in a game in which the players kill a hive each minute: the sum of what is there after each minute,
		-- the mean of 100 games. With avoid it differs more from game to game: 43 +- 6.5 hives, the others 86 +- 2.4
		local EXPECTED = {
			initialbox = { hives = 86, turrets = 34, games = 6 },
			alwaysbox = { hives = 86, turrets = 34, games = 6 },
			avoid = { hives = 43, turrets = 34, games = 24 },
		}
		-- so that the balance can change without this spec
		local SETTINGS = {
			gracePeriod = 120,
			queenTime = 1800,
			spawnChance = 0.6,
			burrowSpawnRate = 20,
			turretSpawnRate = 5,
			maxBurrows = 1000,
			raptorPerPlayerMultiplier = 0.25,
		}
		local TURRETS = {
			[TURRET] = { minQueenAnger = 0, spawnedPerWave = 0.5, maxExisting = 20, maxQueenAnger = 1000 },
			raptor_turret_acid_t2_v1 = {
				minQueenAnger = 5,
				spawnedPerWave = 0.25,
				maxExisting = 10,
				maxQueenAnger = 1000,
			},
		}

		-- the players see their third of the map, raptors see everything
		local ENGINE = {
			IsPosInLos = function(x, _, _, allyTeamID)
				return allyTeamID == PVE_TEAM or x < 1400
			end,
		}

		---@return integer hives
		---@return integer turrets
		local function play(spawnType)
			game = PveSupport.newGame("raptors", {
				files = { "anger", "burrows" },
				options = {
					raptor_difficulty = "epic",
					raptor_graceperiodmult = 0.5,
					raptor_raptorstart = spawnType,
				},
				engine = ENGINE,
				config = function(config)
					table.mergeInPlace(config, SETTINGS)
					table.mergeInPlace(config.difficultyParameters[config.difficulty], SETTINGS)
					config.raptorTurrets = TURRETS
				end,
			})
			-- what the scum gadget would answer when every hive and turret has 700 elmos of it
			setScum(function(x, _, z)
				for _, unitID in ipairs(game:unitsOf(PVE_TEAM)) do
					local unit = game.units[unitID]
					if (unit.x - x) ^ 2 + (unit.z - z) ^ 2 < 490000 then
						return 1
					end
				end
			end)
			local hiveSum, turretSum = 0, 0
			for minute = 1, MINUTES do
				game:runTo(minute * 1800)
				local hiveIDs = game:unitsOf(PVE_TEAM, UNITS.byName[HIVE].id)
				hiveSum = hiveSum + #hiveIDs
				turretSum = turretSum + #game:unitsOf(PVE_TEAM) - #hiveIDs
				if minute > 3 and #hiveIDs > 2 then
					game:destroyUnit(hiveIDs[math.random(#hiveIDs)], game.commanderID)
				end
			end
			return hiveSum, turretSum
		end

		for spawnType, expected in pairs(EXPECTED) do
			it("has so many hives and turrets with " .. spawnType, function()
				local hiveSum, turretSum = 0, 0
				for seed = 1, expected.games do
					math.randomseed(seed)
					local hiveCount, turretCount = play(spawnType)
					hiveSum, turretSum = hiveSum + hiveCount, turretSum + turretCount
				end
				assert.near(expected.hives, hiveSum / expected.games, expected.hives * 0.1)
				assert.near(expected.turrets, turretSum / expected.games, expected.turrets * 0.1)
			end)
		end
	end)
end)
