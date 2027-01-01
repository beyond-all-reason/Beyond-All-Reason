local SpecEnv = VFS.Include("spec/support/spec_env.lua")
local buildFunctions = VFS.Include("common/springUtilities/buildFunctions.lua")

local SOLAR, MEX, COMMANDER, LONG = 1, 2, 3, 4
local TICK = 1 / 20

describe("Pregame Queue", function()
	---@type table<string, any>
	local queue
	---@type table<string, any>
	local WG
	---@type table<string, function>
	local actions
	local mouseX, mouseZ, leftButton, alt, ctrl, meta, shift, facing
	local disowned, tested, shapes
	---@type table<string, string>
	local teamRules

	before_each(function()
		queue, actions = {}, {}
		mouseX, mouseZ, leftButton = 800, 800, false
		alt, ctrl, meta, shift, facing = false, false, false, false, 0
		disowned, tested, shapes = 0, 0, {}
		teamRules = {}
		WG = {
			DrawUnitShapeGL4 = function(unitDefID, x, _, z)
				shapes[#shapes + 1] = { unitDefID, x, z }
				return #shapes
			end,
			StopDrawUnitShapeGL4 = function() end,
			resource_spot_finder = {
				isMetalMap = false,
				GetClosestMexSpot = function()
					return { x = 800, z = 800 }
				end,
				IsMexPositionValid = function(spot, x, z)
					return math.abs(spot.x - x) < 50 and math.abs(spot.z - z) < 50
				end,
			},
			resource_spot_builder = {
				SpotHasExtractorQueued = function()
					return false
				end,
			},
		}

		local function unitDef(size, extractsMetal)
			return { xsize = size, zsize = size, extractsMetal = extractsMetal, modCategories = {}, buildOptions = {} }
		end
		local unitDefs = { [SOLAR] = unitDef(4, 0), [MEX] = unitDef(4, 0.001), [COMMANDER] = unitDef(4, 0) }
		unitDefs[COMMANDER].buildOptions = { SOLAR, MEX, LONG }
		unitDefs[LONG] = unitDef(4, 0)
		unitDefs[LONG].zsize = 6

		local env = SpecEnv.new({
			widget = queue,
			WG = WG,
			BAR = { Utilities = buildFunctions },
			UnitDefs = unitDefs,
			Game = { spawnWarpInFrame = 90, extractorRadius = 80 },
			GL = {},
			gl = setmetatable({}, {
				__index = function()
					return function() end
				end,
			}),
			widgetHandler = {
				AddAction = function(_, name, func)
					actions[name] = func
				end,
				RegisterGlobal = function() end,
				DisownMouse = function()
					disowned = disowned + 1
				end,
			},
			includes = {
				["luaui/Include/blueprint_substitution/logic.lua"] = {},
				["luaui/Include/mission_options.lua"] = {
					IsStartUnitSpawnDisabled = function()
						return false
					end,
				},
			},
			Spring = {
				GetGameFrame = function()
					return 0
				end,
				GetSpectatingState = function()
					return false
				end,
				GetLocalTeamID = function()
					return 0
				end,
				GetTeamRulesParam = function(_, name)
					if name == "startUnit" then
						return COMMANDER
					end
					return teamRules[name]
				end,
				GetTeamStartPosition = function()
					return -100, -100, -100
				end,
				GetModKeyState = function()
					return alt, ctrl, meta, shift
				end,
				GetMouseState = function()
					return mouseX, mouseZ, leftButton
				end,
				TraceScreenRay = function(x, z)
					return "ground", { x, 0, z }
				end,
				Pos2BuildPos = function(_, x, y, z)
					return x, y, z
				end,
				GetGroundHeight = function()
					return 0
				end,
				GetBuildFacing = function()
					return facing
				end,
				TestBuildOrder = function()
					tested = tested + 1
					return 2
				end,
				GetMapDrawMode = function()
					return "normal"
				end,
				SendCommands = function() end,
				IsGUIHidden = function()
					return false
				end,
				Log = function() end,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/gui_pregame_build.lua")
		queue:Initialize()
	end)

	local function press(x, z)
		mouseX, mouseZ, leftButton = x, z, true
		return queue:MousePress(x, z, 1)
	end

	local function release(x, z)
		mouseX, mouseZ, leftButton = x, z, false
		queue:MouseRelease(x, z, 1)
	end

	local function select(unitDefID)
		WG["pregame-build"].setPreGamestartDefID(unitDefID)
	end

	local function queued()
		return WG["pregame-build"].getBuildQueue()
	end

	it("selects no building that is blocked for the team or the commander", function()
		local pregame = WG["pregame-build"]
		teamRules["unitdef_blocked_" .. SOLAR] = "modoption_blocked"
		teamRules["builder_blocked_" .. COMMANDER .. "_" .. LONG] = "mission"
		pregame.setPreGamestartDefID(SOLAR)
		assert.is_nil(pregame.getPreGameDefID())
		pregame.setPreGamestartDefID(LONG)
		assert.is_nil(pregame.getPreGameDefID())
		pregame.setPreGamestartDefID(MEX)
		assert.are.equal(MEX, pregame.getPreGameDefID())
	end)

	it("queues a shift click that no Update saw", function()
		select(SOLAR)
		shift = true
		press(800, 800)
		release(800, 800)
		queue:Update(TICK)
		assert.equal(1, #queued())
	end)

	it("queues a dragged line once, up to where the mouse was released", function()
		select(SOLAR)
		shift = true
		press(800, 800)
		mouseX = 832
		queue:Update(TICK)
		release(896, 800)
		queue:Update(TICK)
		assert.equal(4, #queued())
	end)

	it("spaces a dragged line by the rotated footprint", function()
		facing = 1
		select(LONG)
		shift = true
		press(800, 800)
		release(896, 800) -- 32 by 48, turned to 48 wide
		assert.equal(3, #queued())
	end)

	it("queues when shift goes up right before the button and the grid menu deselects", function()
		select(SOLAR)
		shift = true
		press(800, 800)
		queue:Update(TICK)
		shift = false
		select(nil)
		release(896, 800)
		queue:Update(TICK)
		assert.equal(4, #queued())
		assert.is_nil(WG["pregame-build"].getPreGameDefID())
	end)

	it("cancels a drag when shift goes up while the button stays down", function()
		select(SOLAR)
		shift = true
		press(800, 800)
		queue:Update(TICK)
		shift = false
		select(nil)
		queue:Update(TICK)
		release(896, 800)
		assert.equal(0, #queued())
	end)

	it("commits from Update when no release arrives", function()
		select(SOLAR)
		shift = true
		press(800, 800)
		leftButton, shift = false, false
		queue:Update(TICK)
		assert.equal(1, #queued())
		assert.is_nil(WG["pregame-build"].getPreGameDefID())
	end)

	it("drops the drag on stop and on deselecting with shift held", function()
		for _, cancel in ipairs({
			function()
				actions.stop()
			end,
			function()
				select(nil)
			end,
		}) do
			select(SOLAR)
			shift = true
			press(800, 800)
			queue:Update(TICK)
			cancel()
			queue:Update(TICK)
			release(896, 800)
			assert.equal(0, #queued())
		end
	end)

	it("queues a mex on its spot without the extractor snap widget", function()
		select(MEX)
		press(800, 800)
		assert.equal(1, #queued())
		select(MEX)
		press(1200, 800)
		assert.equal(800, queued()[1][2])
	end)

	it("draws a selected mex without the extractor snap widget", function()
		select(MEX)
		queue:DrawWorld()
		assert.same({ { MEX, 800, 800 } }, shapes)
	end)

	it("checks a drag preview once until Update moves it", function()
		select(SOLAR)
		shift = true
		press(800, 800)
		mouseX = 896
		queue:Update(TICK)
		queue:DrawWorld()
		queue:DrawWorld()
		assert.equal(4, #shapes)
		assert.equal(4, tested)
		queue:Update(TICK)
		queue:DrawWorld()
		assert.equal(8, tested)
	end)

	it("changes the spacing with mouse buttons 4 and 5", function()
		select(SOLAR)
		assert.is_false(queue:MousePress(800, 800, 4))
		shift = true
		assert.is_true(queue:MousePress(800, 800, 4))
		queue:Update(TICK)
		assert.equal(1, disowned)
		press(800, 800)
		release(896, 800) -- 32 wide buildings, now 48 apart
		assert.equal(3, #queued())
	end)

	it("keeps the drag when the spacing changes during it", function()
		select(SOLAR)
		shift = true
		press(800, 800)
		queue:MousePress(800, 800, 4)
		queue:Update(TICK)
		assert.equal(0, disowned)
		release(896, 800)
		assert.equal(3, #queued())
	end)
end)
