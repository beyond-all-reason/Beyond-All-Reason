-- Start boxes reach the gadget from the engine or from a modoption, and two gadgets change the engine
-- boxes in Initialize, so the real ones run here too, in layer order.

local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local base64 = require("common/luaUtilities/base64")

local FFA_START_SETUP = "luarules/gadgets/game_ffa_start_setup.lua"
local STARTBOX_CONFIG = "luarules/gadgets/game_startbox_config.lua"
local NO_RUSH_MODE = "luarules/gadgets/game_no_rush_mode.lua"

local FIXED, RANDOM, CHOOSE_IN_GAME, CHOOSE_BEFORE_GAME = 0, 1, 2, 3
local MAP_SIZE = 4000
local NO_RUSH_MINUTES = 5
local NO_RUSH_FRAMES = NO_RUSH_MINUTES * 60 * 30

local CMD = {
	MOVE = 10,
	PATROL = 15,
	FIGHT = 16,
	ATTACK = 20,
	AREA_ATTACK = 21,
	GUARD = 25,
	REPAIR = 40,
	LOAD_UNITS = 75,
	LOAD_ONTO = 76,
	UNLOAD_UNITS = 80,
	UNLOAD_UNIT = 81,
	RECLAIM = 90,
	DGUN = 105,
	RESTORE = 110,
	RESURRECT = 125,
	CAPTURE = 130,
	BUILD = "b",
}

local WHOLE_MAP = { 0, 0, MAP_SIZE, MAP_SIZE }
local WEST = { 0, 1000, 1000, 3000 }
local EAST = { 3000, 0, MAP_SIZE, MAP_SIZE }
local CENTER = { 1500, 0, 2500, MAP_SIZE }

local WEST_X, CENTER_X, EAST_X, BETWEEN_X = 500, 2000, 3500, 1250
local Z = 2000

local function rotate(t, firstIndex)
	local first = t[firstIndex or 1]
	for i = firstIndex or 1, #t - 1 do
		t[i] = t[i + 1]
	end
	t[#t] = first
end

-- the corners of a start box modoption polygon, in 200ths of the map
local function polygon(...)
	local points = {}
	for i, point in ipairs({ ... }) do
		points[i] = string.format('{"x":%d,"y":%d}', point[1], point[2])
	end

	return '{"poly":[' .. table.concat(points, ",") .. "]}"
end

local WEST_POLYGON = polygon({ 0, 0 }, { 50, 200 })
local CENTER_POLYGON = polygon({ 75, 0 }, { 125, 200 })
local EAST_POLYGON = polygon({ 150, 0 }, { 200, 200 })
-- the north-west half of the square it spans
local TRIANGLE_POLYGON = polygon({ 0, 0 }, { 100, 0 }, { 0, 100 })

---@param options table  boxes: engine box per ally team, polygons: json per box. Team N plays in ally team N,
---Gaia is the team and the ally team after the last box.
local function startGame(options)
	local engineBoxes = {}
	local allyTeamList, playerAllyTeams = {}, {}
	for i, box in ipairs(options.boxes) do
		engineBoxes[i - 1] = box
		allyTeamList[i] = i - 1
		playerAllyTeams[i] = i - 1
	end
	local gaiaTeamID = #options.boxes
	engineBoxes[gaiaTeamID] = WHOLE_MAP
	allyTeamList[#allyTeamList + 1] = gaiaTeamID

	local modoptions = {
		norushtimer = NO_RUSH_MINUTES,
		norushmiddlefree = options.middleFree or false,
		teamffa_start_boxes_shuffle = options.shuffle or false,
	}
	if options.polygons then
		local json = '{"startboxes":[' .. table.concat(options.polygons, ",") .. "]}"
		local modoption = options.polygonsAreSet and "mapmetadata_startboxes_set" or "mapmetadata_startbox_override"
		if options.polygonsAreSet then
			json = string.format('{"%d":%s}', #options.polygons, json)
		end
		modoptions[modoption] = base64.Encode(VFS.ZlibCompress(json))
	end

	local game = { frame = 0, units = {}, gaiaTeamID = gaiaTeamID, engineBoxes = engineBoxes }
	local rulesParams = {}
	local GG = {}

	local function load(path)
		local env = SpecEnv.new({
			gadget = {},
			gadgetHandler = {
				IsSyncedCode = function()
					return true
				end,
				RegisterAllowCommand = function() end,
				RemoveGadget = function() end,
			},
			GG = GG,
			CMD = CMD,
			Game = {
				mapSizeX = MAP_SIZE,
				mapSizeZ = MAP_SIZE,
				mapName = "no such map",
				maxUnits = 32000,
				startPosType = options.startPosType or CHOOSE_IN_GAME,
			},
			BAR = {
				Utilities = {
					GetAllyTeamList = function()
						return table.copy(playerAllyTeams)
					end,
					Gametype = {
						IsFFA = function()
							return options.ffa or false
						end,
					},
				},
			},
			table = { shuffle = rotate },
			Spring = {
				SetLogSectionFilterLevel = function() end,
				GetModOptions = function()
					return modoptions
				end,
				GetGameFrame = function()
					return game.frame
				end,
				GetTeamList = function()
					return allyTeamList
				end,
				GetTeamLuaAI = function(teamID)
					return options.luaAIs and options.luaAIs[teamID] or ""
				end,
				GetTeamInfo = function(teamID)
					return teamID, 0, false, false, "", teamID
				end,
				GetAllyTeamList = function()
					return allyTeamList
				end,
				GetGaiaTeamID = function()
					return gaiaTeamID
				end,
				GetTeamAllyTeamID = function(teamID)
					return teamID
				end,
				GetUnitAllyTeam = function(unitID)
					return game.units[unitID].team
				end,
				GetUnitDefID = function(unitID)
					return game.units[unitID] and 1
				end,
				GetFeatureDefID = function() end,
				GetUnitPosition = function(unitID)
					local unit = game.units[unitID]
					return unit.x, 0, unit.z
				end,
				GetAllyTeamStartBox = function(allyTeamID)
					return unpack(engineBoxes[allyTeamID])
				end,
				SetAllyTeamStartBox = function(allyTeamID, ...)
					engineBoxes[allyTeamID] = { ... }
				end,
				GetGameRulesParam = function(name)
					return rulesParams[name]
				end,
				SetGameRulesParam = function(name, value)
					rulesParams[name] = value
				end,
			},
		})
		env.BAR.Utilities.IsPvETeam = SpecEnv.include(env, "common/springUtilities/teamFunctions.lua").IsPvETeam
		SpecEnv.include(env, path)

		return env.gadget
	end

	local setup = load(FFA_START_SETUP)
	local config = load(STARTBOX_CONFIG)
	local noRush = load(NO_RUSH_MODE)
	local configLayer = config:GetInfo().layer
	if setup.Initialize then -- only loads in FFA
		assert(setup:GetInfo().layer < configLayer, "the FFA start setup has to run first")
		setup:Initialize()
	end
	assert(configLayer < noRush:GetInfo().layer, "the start box config has to run before no rush mode")
	config:Initialize()
	noRush:Initialize()

	function game.allows(teamID, cmdID, ...)
		return noRush:AllowCommand(1, 1, teamID, cmdID, { ... })
	end

	function game.allowsMove(teamID, x, z)
		return game.allows(teamID, CMD.MOVE, x, 0, z or Z)
	end

	function game.isProtected(teamID, x, z, weaponDefID)
		game.units[1] = { team = teamID, x = x, z = z or Z }

		return noRush:UnitPreDamaged(1, 1, teamID, 100, false, weaponDefID or 1) == 0
	end

	return game
end

describe("game_no_rush_mode", function()
	describe("with choose-in-game boxes", function()
		it("confines each ally team to its own box", function()
			local game = startGame({ boxes = { WEST, EAST } })

			assert.is_true(game.allowsMove(0, WEST_X))
			assert.is_false(game.allowsMove(0, BETWEEN_X))
			assert.is_false(game.allowsMove(0, EAST_X))
			assert.is_true(game.allowsMove(1, EAST_X))
			assert.is_false(game.allowsMove(1, WEST_X))
		end)

		it("counts the edge of the box as inside", function()
			local game = startGame({ boxes = { WEST, EAST } })

			assert.is_true(game.allowsMove(0, 1000, 1000))
			assert.is_false(game.allowsMove(0, 1001, 1000))
			assert.is_false(game.allowsMove(0, 1000, 999))
			assert.is_true(game.allowsMove(0, 1000, 3000))
			assert.is_false(game.allowsMove(0, 1000, 3001))
		end)

		it("only keeps norushmiddlefree players out of enemy boxes", function()
			local game = startGame({ boxes = { WEST, EAST }, middleFree = true })

			assert.is_true(game.allowsMove(0, WEST_X))
			assert.is_true(game.allowsMove(0, BETWEEN_X))
			assert.is_false(game.allowsMove(0, EAST_X))
		end)

		it("checks building, area and unit target commands", function()
			local game = startGame({ boxes = { WEST, EAST } })
			game.units[7] = { team = 1, x = EAST_X, z = Z }
			game.units[8] = { team = 0, x = WEST_X, z = Z }

			assert.is_true(game.allows(0, -5, WEST_X, 0, Z, 0))
			assert.is_false(game.allows(0, -5, EAST_X, 0, Z, 0))
			assert.is_true(game.allows(0, CMD.RECLAIM, WEST_X, 0, Z, 400))
			assert.is_false(game.allows(0, CMD.RECLAIM, WEST_X, 0, Z, 600))
			assert.is_true(game.allows(0, CMD.GUARD, 8))
			assert.is_false(game.allows(0, CMD.ATTACK, 7))
		end)

		it("protects units in their own box from everything but the environment", function()
			for _, middleFree in ipairs({ false, true }) do
				local game = startGame({ boxes = { WEST, EAST }, middleFree = middleFree })

				assert.is_true(game.isProtected(0, WEST_X))
				assert.is_false(game.isProtected(0, BETWEEN_X))
				assert.is_false(game.isProtected(0, EAST_X))
				for _, damageType in ipairs({ "Water", "GroundCollision", "ObjectCollision" }) do
					assert.is_false(game.isProtected(0, WEST_X, nil, Game.envDamageTypes[damageType]))
				end
			end
		end)

		it("ends with the timer", function()
			local game = startGame({ boxes = { WEST, EAST } })

			game.frame = NO_RUSH_FRAMES - 1
			assert.is_false(game.allowsMove(0, EAST_X))
			game.frame = NO_RUSH_FRAMES
			assert.is_true(game.allowsMove(0, EAST_X))
			assert.is_false(game.isProtected(0, WEST_X))
		end)

		it("leaves raptor and scavenger commands alone, and those of no other Lua AI", function()
			local unrestricted = {}
			for _, luaAI in ipairs(VFS.Include("luaai.lua")) do
				local game = startGame({ boxes = { WEST, EAST }, luaAIs = { [1] = luaAI.name } })
				unrestricted[luaAI.name] = game.allowsMove(1, WEST_X)
				assert.is_false(game.allowsMove(0, EAST_X))
			end

			assert.are.same({
				SimpleAI = false,
				SimpleAIEasy = false,
				SimpleAIHard = false,
				SimpleDefenderAI = false,
				SimpleConstructorAI = false,
				SimpleCheaterAI = false,
				ScavengersAI = true,
				RaptorsAI = true,
			}, unrestricted)
		end)
	end)

	describe("an ally team without a box", function()
		it("may go anywhere", function()
			local game = startGame({ boxes = { WEST, WHOLE_MAP } })

			assert.is_true(game.allowsMove(1, WEST_X))
			assert.is_true(game.allowsMove(1, EAST_X))
			assert.is_true(game.isProtected(1, EAST_X))
		end)

		it("keeps nobody out with norushmiddlefree", function()
			local game = startGame({ boxes = { WEST, WHOLE_MAP }, middleFree = true })

			assert.is_true(game.allowsMove(0, WEST_X))
			assert.is_true(game.allowsMove(0, EAST_X))
			assert.is_false(game.allowsMove(1, WEST_X))
			assert.is_true(game.allowsMove(1, EAST_X))
		end)

		it("is the same when a polygon config does not reach it", function()
			local options = { boxes = { WEST, EAST, CENTER }, polygons = { WEST_POLYGON, EAST_POLYGON } }
			options.polygonsAreSet = true

			local confined = startGame(options)
			assert.is_false(confined.allowsMove(0, CENTER_X))
			assert.is_true(confined.allowsMove(2, WEST_X))
			assert.is_true(confined.allows(2, CMD.RECLAIM, 100, 0, Z, 400))

			options.middleFree = true
			local middleFree = startGame(options)
			assert.is_true(middleFree.allowsMove(0, CENTER_X))
			assert.is_false(middleFree.allowsMove(0, EAST_X))
		end)
	end)

	describe("with a polygon config", function()
		-- the engine boxes disagree on purpose, the polygons have to win
		local BOXES = { EAST, WEST }
		local POLYGONS = { WEST_POLYGON, EAST_POLYGON, CENTER_POLYGON }

		it("confines each ally team to its polygon", function()
			local game = startGame({ boxes = BOXES, polygons = POLYGONS })

			assert.is_true(game.allowsMove(0, WEST_X))
			assert.is_false(game.allowsMove(0, EAST_X))
			assert.is_false(game.allowsMove(0, CENTER_X))
			assert.is_true(game.isProtected(1, EAST_X))
		end)

		it("follows the shape and not the rectangle around it", function()
			local game = startGame({ boxes = BOXES, polygons = { TRIANGLE_POLYGON, EAST_POLYGON } })

			assert.is_true(game.allowsMove(0, 500, 500))
			assert.is_false(game.allowsMove(0, 1500, 1500))
		end)

		it("ignores a spare box", function()
			local game = startGame({ boxes = BOXES, polygons = POLYGONS, middleFree = true })

			assert.is_true(game.allowsMove(0, CENTER_X))
			assert.is_false(game.allowsMove(0, EAST_X))
		end)

		it("does not confine Gaia to the spare box at its index", function()
			local game = startGame({ boxes = BOXES, polygons = POLYGONS })

			assert.are.equal(2, game.gaiaTeamID)
			assert.is_true(game.allowsMove(game.gaiaTeamID, EAST_X))
			assert.is_true(game.isProtected(game.gaiaTeamID, WEST_X))
		end)

		it("keeps the polygons with fixed start positions", function()
			local game = startGame({ boxes = BOXES, polygons = POLYGONS, startPosType = FIXED })

			assert.is_true(game.allowsMove(0, WEST_X))
			assert.is_false(game.allowsMove(0, EAST_X))
		end)
	end)

	describe("with fixed start positions", function()
		it("keeps the engine boxes that game_startbox_config widens", function()
			local game = startGame({ boxes = { WEST, EAST }, startPosType = FIXED })

			assert.are.same(WHOLE_MAP, game.engineBoxes[0])
			assert.is_true(game.allowsMove(0, WEST_X))
			assert.is_false(game.allowsMove(0, BETWEEN_X))
			assert.is_true(game.isProtected(1, EAST_X))
			assert.is_false(game.isProtected(1, WEST_X))
		end)
	end)

	describe("in FFA", function()
		local BOXES = { WEST, CENTER, EAST }
		local POLYGONS = { WEST_POLYGON, CENTER_POLYGON, EAST_POLYGON }

		it("follows shuffled engine boxes", function()
			local game = startGame({ boxes = BOXES, ffa = true, shuffle = true })

			assert.are.same(CENTER, game.engineBoxes[0])
			assert.is_true(game.allowsMove(0, CENTER_X))
			assert.is_false(game.allowsMove(0, WEST_X))
			assert.is_true(game.allowsMove(2, WEST_X))
		end)

		it("follows shuffled polygons", function()
			local game = startGame({ boxes = BOXES, polygons = POLYGONS, ffa = true, shuffle = true })

			assert.is_true(game.allowsMove(0, CENTER_X))
			assert.is_false(game.allowsMove(0, WEST_X))
			assert.is_true(game.allowsMove(2, WEST_X))
		end)

		it("keeps norushmiddlefree players out of the shuffled enemy boxes", function()
			for _, polygons in ipairs({ false, POLYGONS }) do
				local game = startGame({
					boxes = BOXES,
					polygons = polygons or nil,
					ffa = true,
					shuffle = true,
					middleFree = true,
				})

				assert.is_true(game.allowsMove(0, CENTER_X))
				assert.is_true(game.allowsMove(0, BETWEEN_X))
				assert.is_false(game.allowsMove(0, WEST_X))
				assert.is_false(game.allowsMove(0, EAST_X))
			end
		end)

		it("restricts nobody when start positions are assigned without boxes", function()
			for _, middleFree in ipairs({ false, true }) do
				local game = startGame({
					boxes = BOXES,
					ffa = true,
					startPosType = CHOOSE_BEFORE_GAME,
					middleFree = middleFree,
				})

				assert.is_true(game.allowsMove(0, WEST_X))
				assert.is_true(game.allowsMove(0, EAST_X))
			end
		end)

		it("restricts nobody when start positions are assigned despite polygons", function()
			for _, startPosType in ipairs({ FIXED, RANDOM, CHOOSE_BEFORE_GAME }) do
				for _, middleFree in ipairs({ false, true }) do
					local game = startGame({
						boxes = BOXES,
						polygons = POLYGONS,
						ffa = true,
						startPosType = startPosType,
						middleFree = middleFree,
					})

					assert.is_true(game.allowsMove(0, WEST_X))
					assert.is_true(game.allowsMove(0, EAST_X))
					assert.is_true(game.allows(0, -5, EAST_X, 0, Z, 0))
					assert.is_true(game.isProtected(0, EAST_X))
				end
			end
		end)
	end)
end)
