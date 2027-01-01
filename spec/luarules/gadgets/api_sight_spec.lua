---@diagnostic disable: undefined-field

local GADGET_PATH = "luarules/gadgets/api_sight.lua"

local GAME_SPEED = 30
local REMOVE_DELAY_FRAMES = 1
local START_FRAME = 100
local BOT_DEF_ID, VISION_DEF_ID = 1, 2
local HIDDEN_MASK = { los = true, radar = true, prevLos = true, contRadar = true }
local HIDDEN_STATE = { los = false, radar = false, prevLos = false, contRadar = false }
local WATCHED_CALLINS = { "GameFrame", "UnitDestroyed", "AllowUnitTransfer" }

-- Teams 0 and 3 are in alliance 0, team 1 in alliance 1, Gaia's team 2 in alliance 2.
local ALLIANCE_OF_TEAM = { [0] = 0, [1] = 1, [2] = 2, [3] = 0 }

-- Runs the gadget file against the world table, which the stubs read from and record into.
local function loadGadget(world)
	local gadget = {}
	local function record(name, result)
		return function(...)
			world.calls[#world.calls + 1] = { name, ... }
			return result
		end
	end

	local env = {
		gadget = gadget,
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
			UpdateCallIn = function(_, callinName)
				world.subscribed[callinName] = true
			end,
			RemoveCallIn = function(_, callinName)
				world.subscribed[callinName] = false
			end,
		},
		GG = {
			UnitAttributes = {
				SetUnitAttribute = function(...)
					world.attributes[#world.attributes + 1] = { ... }
				end,
			},
		},
		Game = { gameSpeed = GAME_SPEED, mapSizeX = 4096, mapSizeZ = 4096 },
		UnitDefNames = world.unitDefNames or { vision_grant = { id = VISION_DEF_ID } },
		Spring = {
			GetGameFrame = function()
				return world.frame
			end,
			GetTeamInfo = function(teamID)
				return teamID, 0, world.deadTeams[teamID] == true, false, "arm", ALLIANCE_OF_TEAM[teamID]
			end,
			GetAllyTeamList = function()
				return { 0, 1, 2 }
			end,
			GetAllUnits = function()
				local unitIDs = {}
				for unitID in pairs(world.units) do
					unitIDs[#unitIDs + 1] = unitID
				end
				table.sort(unitIDs)
				return unitIDs
			end,
			GetUnitDefID = function(unitID)
				return world.units[unitID]
			end,
			CreateUnit = function(...)
				world.calls[#world.calls + 1] = { "CreateUnit", ... }
				if world.atUnitLimit then
					return nil
				end
				world.lastUnitID = world.lastUnitID + 1
				world.units[world.lastUnitID] = VISION_DEF_ID
				return world.lastUnitID
			end,
			-- the engine runs UnitDestroyed inside this call
			DestroyUnit = function(unitID, ...)
				world.calls[#world.calls + 1] = { "DestroyUnit", unitID, ... }
				world.units[unitID] = nil
				if world.subscribed.UnitDestroyed then
					gadget:UnitDestroyed(unitID)
				end
			end,
			SetUnitNeutral = record("SetUnitNeutral"),
			SetUnitNoSelect = record("SetUnitNoSelect"),
			SetUnitNoDraw = record("SetUnitNoDraw"),
			SetUnitNoMinimap = record("SetUnitNoMinimap"),
			SetUnitIconDraw = record("SetUnitIconDraw"),
			SetUnitBlocking = record("SetUnitBlocking"),
			SetUnitArmored = record("SetUnitArmored"),
			SetUnitLosMask = record("SetUnitLosMask"),
			SetUnitLosState = record("SetUnitLosState"),
			SetUnitPosition = record("SetUnitPosition"),
			Log = record("Log"),
		},
	}
	-- math.clamp comes with the engine
	env.math = setmetatable({
		clamp = function(value, low, high)
			return math.max(low, math.min(value, high))
		end,
	}, { __index = math })
	setmetatable(env, { __index = _G })

	local chunk = assert(loadfile(GADGET_PATH))
	setfenv(chunk, env)
	chunk()

	return gadget, env.GG
end

describe("api_sight", function()
	local world ---@type table
	local gadget ---@type table
	local sightApi ---@type table

	-- the gadget handler only calls a call-in the gadget is subscribed to
	local function runTo(frame)
		while world.frame < frame do
			world.frame = world.frame + 1
			if world.subscribed.GameFrame then
				gadget:GameFrame(world.frame)
			end
		end
	end

	local function callsNamed(name)
		local found = {}
		for _, call in ipairs(world.calls) do
			if call[1] == name then
				found[#found + 1] = call
			end
		end
		return found
	end

	local function sightOf(unitID)
		local sight = {}
		for _, call in ipairs(world.attributes) do
			if call[1] == unitID then
				sight[call[2]] = call[3]
			end
		end
		return sight
	end

	local function assertWatching(expected)
		for _, callinName in ipairs(WATCHED_CALLINS) do
			assert.are.equal(expected, world.subscribed[callinName], callinName)
		end
	end

	before_each(function()
		world = {
			frame = START_FRAME,
			units = {},
			deadTeams = {},
			lastUnitID = 0,
			calls = {},
			attributes = {},
			subscribed = { GameFrame = true, UnitDestroyed = true, AllowUnitTransfer = true },
		}
		local GG
		gadget, GG = loadGadget(world)
		gadget:Initialize()
		sightApi = GG.Sight
	end)

	describe("Add", function()
		it("spawns the vision unit on the team", function()
			local grantID = sightApi.Add(3, 1000, 50, 2000, 300)

			assert.is_number(grantID)
			assert.are.same(
				{ { "CreateUnit", "vision_grant", 1000, 50, 2000, 0, 3, false, false } },
				callsNamed("CreateUnit")
			)
		end)

		it("hides the unit from every alliance, its own too", function()
			sightApi.Add(3, 1000, 50, 2000, 300)

			assert.are.same({
				{ "SetUnitLosMask", 1, 0, HIDDEN_MASK },
				{ "SetUnitLosMask", 1, 1, HIDDEN_MASK },
				{ "SetUnitLosMask", 1, 2, HIDDEN_MASK },
			}, callsNamed("SetUnitLosMask"))
			assert.are.same({
				{ "SetUnitLosState", 1, 0, HIDDEN_STATE },
				{ "SetUnitLosState", 1, 1, HIDDEN_STATE },
				{ "SetUnitLosState", 1, 2, HIDDEN_STATE },
			}, callsNamed("SetUnitLosState"))
		end)

		it("makes the unit neutral, unselectable, undrawn and out of the way", function()
			sightApi.Add(3, 1000, 50, 2000, 300)

			assert.are.same({ { "SetUnitNeutral", 1, true } }, callsNamed("SetUnitNeutral"))
			assert.are.same({ { "SetUnitNoSelect", 1, true } }, callsNamed("SetUnitNoSelect"))
			assert.are.same({ { "SetUnitNoDraw", 1, true } }, callsNamed("SetUnitNoDraw"))
			assert.are.same({ { "SetUnitNoMinimap", 1, true } }, callsNamed("SetUnitNoMinimap"))
			assert.are.same({ { "SetUnitIconDraw", 1, false } }, callsNamed("SetUnitIconDraw"))
			assert.are.same(
				{ { "SetUnitBlocking", 1, false, false, false, false, false, false, false } },
				callsNamed("SetUnitBlocking")
			)
		end)

		it("sets the radius as ground and air sight through the unit attributes", function()
			sightApi.Add(3, 1000, 50, 2000, 300)

			assert.are.same({
				{ 1, "losRadius", 300, "sight" },
				{ 1, "airLosRadius", 300, "sight" },
			}, world.attributes)
		end)

		it("gives each grant its own ID", function()
			local first = sightApi.Add(3, 1000, 50, 2000, 300)
			local second = sightApi.Add(3, 1000, 50, 2000, 300)

			assert.are_not.equal(first, second)
		end)

		it("returns nil and hides nothing at the unit limit", function()
			world.atUnitLimit = true

			assert.is_nil(sightApi.Add(3, 1000, 50, 2000, 300))
			assert.are.same({}, callsNamed("SetUnitLosMask"))
		end)

		it("returns nil and spawns nothing on a dead team", function()
			world.deadTeams[3] = true

			assert.is_nil(sightApi.Add(3, 1000, 50, 2000, 300))
			assert.are.same({}, callsNamed("CreateUnit"))
		end)
	end)

	describe("Remove", function()
		it("takes the sight away at once", function()
			local grantID = sightApi.Add(3, 1000, 50, 2000, 300)

			sightApi.Remove(grantID)

			assert.are.same({ losRadius = 0, airLosRadius = 0 }, sightOf(1))
			assert.are.same({}, callsNamed("DestroyUnit"))
		end)

		it("destroys the unit a frame later", function()
			local grantID = sightApi.Add(3, 1000, 50, 2000, 300)

			sightApi.Remove(grantID)
			runTo(START_FRAME + REMOVE_DELAY_FRAMES)

			assert.are.same({ { "DestroyUnit", 1, false, true } }, callsNamed("DestroyUnit"))
		end)

		it("removes only the grant it names", function()
			sightApi.Add(3, 1000, 50, 2000, 300)
			local second = sightApi.Add(3, 1000, 50, 2000, 300)

			sightApi.Remove(second)
			runTo(START_FRAME + REMOVE_DELAY_FRAMES)

			assert.are.same({ { "DestroyUnit", 2, false, true } }, callsNamed("DestroyUnit"))
			assert.are.same({ losRadius = 300, airLosRadius = 300 }, sightOf(1))
		end)

		it("leaves a grant that already ended alone", function()
			local grantID = sightApi.Add(3, 1000, 50, 2000, 300)
			sightApi.Remove(grantID)
			runTo(START_FRAME + REMOVE_DELAY_FRAMES)
			local attributeCount = #world.attributes

			sightApi.Remove(grantID)
			runTo(START_FRAME + 2 * REMOVE_DELAY_FRAMES + 1)

			assert.are.equal(attributeCount, #world.attributes)
			assert.are.equal(1, #callsNamed("DestroyUnit"))
		end)

		it("leaves a grant whose unit was destroyed otherwise alone", function()
			local grantID = sightApi.Add(3, 1000, 50, 2000, 300)
			world.units[1] = nil
			gadget:UnitDestroyed(1)
			local attributeCount = #world.attributes

			sightApi.Remove(grantID)

			assert.are.equal(attributeCount, #world.attributes)
		end)
	end)

	describe("duration", function()
		it("keeps the sight until the duration is over", function()
			sightApi.Add(3, 1000, 50, 2000, 300, 2)

			runTo(START_FRAME + 2 * GAME_SPEED - 1)

			assert.are.same({ losRadius = 300, airLosRadius = 300 }, sightOf(1))
		end)

		it("takes the sight away when the duration is over", function()
			sightApi.Add(3, 1000, 50, 2000, 300, 2)

			runTo(START_FRAME + 2 * GAME_SPEED)

			assert.are.same({ losRadius = 0, airLosRadius = 0 }, sightOf(1))
			assert.are.same({}, callsNamed("DestroyUnit"))
		end)

		it("destroys the unit a frame after the duration", function()
			sightApi.Add(3, 1000, 50, 2000, 300, 2)

			runTo(START_FRAME + 2 * GAME_SPEED + REMOVE_DELAY_FRAMES)

			assert.are.same({ { "DestroyUnit", 1, false, true } }, callsNamed("DestroyUnit"))
		end)

		it("keeps a grant without a duration until removed", function()
			sightApi.Add(3, 1000, 50, 2000, 300)

			runTo(START_FRAME + 100 * GAME_SPEED)

			assert.are.same({ losRadius = 300, airLosRadius = 300 }, sightOf(1))
			assert.are.same({}, callsNamed("DestroyUnit"))
		end)
	end)

	it("starts on the map for a point off it", function()
		sightApi.Add(3, -50, 50, 5000, 300)
		assert.are.same({ { "CreateUnit", "vision_grant", 0, 50, 4095, 0, 3, false, false } }, callsNamed("CreateUnit"))
	end)

	describe("Follow", function()
		it("moves the sight to the point a few times a second", function()
			local grantID = sightApi.Add(3, 1000, 50, 2000, 300)
			local x = 1000
			sightApi.Follow(grantID, function()
				x = x + 10
				return x, 50, 2000
			end)

			runTo(START_FRAME + 10)

			assert.are.same(
				{ { "SetUnitPosition", 1, 1010, 2000, true }, { "SetUnitPosition", 1, 1020, 2000, true } },
				callsNamed("SetUnitPosition")
			)
		end)

		it("leaves the sight where it is while there is no point", function()
			local grantID = sightApi.Add(3, 1000, 50, 2000, 300)
			sightApi.Follow(grantID, function() end)
			runTo(START_FRAME + 10)
			assert.are.same({}, callsNamed("SetUnitPosition"))
		end)

		it("ends with the grant", function()
			local grantID = sightApi.Add(3, 1000, 50, 2000, 300)
			sightApi.Follow(grantID, function()
				return 5, 50, 5
			end)
			sightApi.Remove(grantID)
			runTo(START_FRAME + 20)
			assert.are.same({}, callsNamed("SetUnitPosition"))
			assertWatching(false)
		end)

		it("stays on the map when the point leaves it", function()
			sightApi.Follow(sightApi.Add(3, 1000, 50, 2000, 300), function()
				return -50, 50, 5000
			end)
			runTo(START_FRAME + 5)
			assert.are.same({ { "SetUnitPosition", 1, 0, 4095, true } }, callsNamed("SetUnitPosition"))
		end)

		it("leaves an ended grant alone", function()
			sightApi.Follow(99, function()
				return 5, 50, 5
			end)
			runTo(START_FRAME + 10)
			assert.are.same({}, callsNamed("SetUnitPosition"))
		end)
	end)

	describe("call-ins", function()
		it("are off while there is no grant", function()
			assertWatching(false)
		end)

		it("are on while a grant lives", function()
			sightApi.Add(3, 1000, 50, 2000, 300)

			assertWatching(true)
		end)

		it("go off again once the last unit is gone", function()
			local grantID = sightApi.Add(3, 1000, 50, 2000, 300)

			sightApi.Remove(grantID)
			runTo(START_FRAME + REMOVE_DELAY_FRAMES)

			assertWatching(false)
		end)
	end)

	it("names the def of its units, for callers to leave them out", function()
		assert.are.equal(VISION_DEF_ID, sightApi.UnitDefID)
	end)

	describe("AllowUnitTransfer", function()
		it("keeps a vision unit on its team", function()
			assert.is_false(gadget:AllowUnitTransfer(1, VISION_DEF_ID, 3, 0, false))
		end)

		it("lets every other unit go", function()
			assert.is_true(gadget:AllowUnitTransfer(1, BOT_DEF_ID, 3, 0, false))
		end)
	end)

	describe("without its unit def", function()
		it("gives no GG.Sight and logs nothing", function()
			world.calls, world.unitDefNames = {}, {}
			local bare, GG = loadGadget(world)

			assert.is_nil(GG.Sight)
			assert.is_nil(bare.GameFrame)
			assert.are.same({}, callsNamed("Log"))
		end)
	end)

	describe("Initialize", function()
		it("destroys a vision unit left from before a reload", function()
			world.units = { [7] = BOT_DEF_ID, [8] = VISION_DEF_ID }

			gadget:Initialize()

			assert.are.same({ { "DestroyUnit", 8, false, true } }, callsNamed("DestroyUnit"))
		end)
	end)
end)
