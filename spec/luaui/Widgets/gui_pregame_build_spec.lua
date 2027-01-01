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

local function fixture()
	local f = { shift = true, position = { 200, 0, 0 }, left = false, start = { 0, 0, 0 }, actions = {} }
	local function noop() end
	local env = setmetatable({
		BAR = { Utilities = VFS.Include("common/springUtilities/buildFunctions.lua") },
		widget = {},
		math = setmetatable({
			distance2d = function(x, z, x2, z2)
				return math.sqrt((x - x2) ^ 2 + (z - z2) ^ 2)
			end,
		}, { __index = math }),
		WG = { resource_spot_finder = { isMetalMap = true } },
		Game = {},
		CMD = { MOVE = 10 },
		LOG = { INFO = 1 },
		UnitDefs = {
			[1] = { buildOptions = { 2, 3 }, xsize = 2, zsize = 2 },
			[2] = { extractsMetal = 0, xsize = 2, zsize = 2, modCategories = {} },
			[3] = { extractsMetal = 1, xsize = 2, zsize = 2, modCategories = {} },
		},
		require = function()
			return {
				isUnitBlocked = function()
					return false
				end,
				IsStartUnitSpawnDisabled = function()
					return false
				end,
			}
		end,
		widgetHandler = {
			AddAction = function(_, name, fn, _, kind)
				f.actions[name .. kind] = fn
			end,
			RegisterGlobal = noop,
		},
		Spring = {
			GetGameFrame = function()
				return f.frame or 0
			end,
			GetLocalTeamID = function()
				return 0
			end,
			GetSpectatingState = function()
				return false
			end,
			GetTeamRulesParam = function()
				return f.startDef or 1
			end,
			GetTeamStartPosition = function()
				return unpack(f.start)
			end,
			GetModKeyState = function()
				return false, false, f.meta, f.shift
			end,
			GetMouseState = function()
				return 0, 0, f.left
			end,
			TraceScreenRay = function()
				return "ground", f.position
			end,
			GetGroundHeight = function()
				return 0
			end,
			GetBuildFacing = function()
				return 0
			end,
			Pos2BuildPos = function(_, x, y, z)
				return x, y, z
			end,
			TestBuildOrder = function()
				return f.blocked and 0 or 1
			end,
			GetMapDrawMode = function()
				return "normal"
			end,
			IsGUIHidden = function()
				return false
			end,
			IsAboveMiniMap = function()
				return f.minimap or false
			end,
			Log = noop,
			SendCommands = noop,
		},
	}, { __index = _G })
	local chunk = assert(loadfile("luaui/Widgets/gui_pregame_build.lua"))
	setfenv(chunk, env)
	chunk()
	f.widget = env.widget
	f.widget:Initialize()
	local mousePress = assert(f.widget.MousePress)
	function f:press(button)
		return mousePress(self.widget, 0, 0, button)
	end
	function f:release(button)
		return self.widget:MouseRelease(0, 0, button)
	end
	function f:rightClick()
		local owned = self:press(3)
		self:release(3)
		return owned
	end
	f.api = env.WG["pregame-build"]
	f.api.setPreGamestartDefID(2)
	f.api.setBuildQueue({ { 2, 100, 0, 0, 0 }, { 2, 300, 0, 0, 0 } })
	function f:modifier(kind, release)
		local fn = self.actions["commandinsert" .. (release and "r" or "p")]
		if fn then
			fn(nil, nil, { kind or "prepend_between" })
		end
	end
	function f:click(x, immediate)
		self.position = { x, 0, 0 }
		if immediate then
			self.api.setPreGamestartDefID(3)
		end
		self.left = true
		self:press(1)
		self.widget:Update(1)
		self.left = false
		self.widget:Update(1)
	end
	function f:expect(xs)
		local queue = self.api.getBuildQueue()
		assert(#queue == #xs, "unexpected queue length")
		for i, x in ipairs(xs) do
			assert(queue[i][2] == x, "unexpected position at queue index " .. i .. ": " .. queue[i][2])
		end
	end
	function f:quickMex()
		self.api.setPreGamestartDefID(nil)
		env.WG.resource_spot_finder.isMetalMap = false
		self.spot = { x = 200, y = 0, z = 0 }
		env.WG.resource_spot_finder.GetClosestMexSpot = function()
			return self.spot
		end
		env.WG.resource_spot_builder = {
			QuickMexRadiusSquared = 2000,
			SpotHasExtractorQueued = function()
				return self.occupied
			end,
			PreviewExtractorCommand = function(params, def, spot)
				if self.noPlacement or self.unbuildable == def then
					return nil
				end
				return { def, params[1], params[2], params[3], 0 }
			end,
		}
		env.UnitDefs[4] = { buildOptions = { 5 }, xsize = 2, zsize = 2 }
		env.UnitDefs[5] = { extractsMetal = 1, xsize = 2, zsize = 2, modCategories = {} }
		self.env = env
	end
	return f
end

describe("pregame command insertion", function()
	it("inserts a Shift build between existing commands", function()
		local f = fixture()
		f:modifier()
		f:click(200)
		f:expect({ 100, 200, 300 })
	end)

	it("inserts a dragged row into the route", function()
		local f = fixture()
		f:modifier()
		f.left = true
		f:press(1)
		f.position = { 232, 0, 0 }
		f.widget:Update(1)
		f.left = false
		f.widget:Update(1)
		f:expect({ 100, 200, 216, 232, 300 })
	end)

	it("handles an empty queue", function()
		local f = fixture()
		f.api.setBuildQueue({})
		f:modifier()
		f:click(200)
		f:expect({ 200 })
	end)

	it("uses the start position and can insert at either end", function()
		local f = fixture()
		f:modifier()
		f:click(56)
		f:click(408)
		f:expect({ 56, 100, 300, 408 })
	end)

	it("appends ordinary Shift builds after the modifier is released", function()
		local f = fixture()
		f:modifier()
		f:modifier(nil, true)
		f:click(200)
		f:expect({ 100, 300, 200 })
	end)

	it("inserts immediate extractor builds", function()
		local f = fixture()
		f:modifier()
		f:click(200, true)
		f:expect({ 100, 200, 300 })
	end)

	it("inserts move waypoints", function()
		local f = fixture()
		f:modifier()
		f.api.setPreGamestartDefID(nil)
		f:press(3)
		f:expect({ 100, 200, 300 })
	end)

	it("prepends without Shift", function()
		local f = fixture()
		f.shift = false
		f:modifier()
		f:click(200)
		f:expect({ 200, 100, 300 })
	end)

	it("preserves ordered prepend mode", function()
		local f = fixture()
		f:modifier("prepend_queue")
		f:click(200)
		f:click(248)
		f:expect({ 200, 248, 100, 300 })
	end)

	it("still cancels overlapping builds", function()
		local f = fixture()
		f:modifier()
		f:click(100)
		f:expect({ 300 })
	end)

	it("rejects blocked placements", function()
		local f = fixture()
		f:modifier()
		f.blocked = true
		f:click(200)
		f:expect({ 100, 300 })
	end)

	it("appends safely before a start position is selected", function()
		local f = fixture()
		f.start = { -100, 0, -100 }
		f:modifier()
		f:click(200)
		f:expect({ 100, 300, 200 })
	end)
end)

describe("pregame right-click mex", function()
	it("builds without selecting a blueprint and replaces the queue without Shift", function()
		local f = fixture()
		f:quickMex()
		f.shift = false
		assert(f:rightClick())
		f:expect({ 200 })
		assert(f.api.getBuildQueue()[1][1] == 3)
		assert(f.api.getPreGameDefID() == nil)
	end)
	it("appends with Shift and supports command insertion", function()
		local f = fixture()
		f:quickMex()
		f:rightClick()
		f:expect({ 100, 300, 200 })
		assert(f.api.getBuildQueue()[3][1] == 3)
		f.api.setBuildQueue({ { 2, 100, 0, 0, 0 }, { 2, 300, 0, 0, 0 } })
		f:modifier()
		f:rightClick()
		f:expect({ 100, 200, 300 })
		assert(f.api.getBuildQueue()[2][1] == 3)
	end)
	it("uses the current faction even before the next draw", function()
		local f = fixture()
		f:quickMex()
		f.startDef = 4
		f:rightClick()
		assert(f.api.getBuildQueue()[3][1] == 5)
	end)
	it("cancels an active blueprint instead of building a mex", function()
		local f = fixture()
		f:quickMex()
		f.api.setPreGamestartDefID(2)
		f:rightClick()
		f:expect({ 100, 300 })
		assert(f.api.getPreGameDefID() == nil)
	end)
	it("keeps Shift-right-click movement away from spots", function()
		local f = fixture()
		f:quickMex()
		f.position = { 500, 0, 0 }
		f:rightClick()
		f:expect({ 100, 300, 500 })
		assert(f.api.getBuildQueue()[3][1] == -10)
	end)
	it("does not replace existing builds at a blocked or already queued spot", function()
		for _, reason in ipairs({ "blocked", "occupied", "noPlacement", "overlap", "spawn" }) do
			local f = fixture()
			f:quickMex()
			f.shift = false
			f[reason] = true
			if reason == "overlap" then
				f.spot.x = 100
				f.position[1] = 100
			end
			if reason == "spawn" then
				f.start = { 200, 0, 0 }
			end
			f:rightClick()
			f:expect({ 100, 300 })
		end
	end)
	it("does not build on metal maps or without a buildable mex", function()
		local f = fixture()
		f:quickMex()
		f.shift = false
		f.env.WG.resource_spot_finder.isMetalMap = true
		f:rightClick()
		f:expect({ 100, 300 })
		f.env.WG.resource_spot_finder.isMetalMap = false
		f.env.UnitDefs[1].buildOptions = { 2 }
		f:rightClick()
		f:expect({ 100, 300 })
	end)
	it("chooses a buildable water mex when the land mex cannot be placed", function()
		local f = fixture()
		f:quickMex()
		f.env.UnitDefs[1].buildOptions = { 3, 5 }
		f.unbuildable = 3
		f:rightClick()
		assert(f.api.getBuildQueue()[3][1] == 5)
	end)
	it("previews and queues the same cursor-positioned mex", function()
		local f = fixture()
		f:quickMex()
		f.position = { 216, 0, 0 }
		local preview = f.api.getQuickMexBuild()
		assert(preview and preview[2] == 216)
		f:rightClick()
		assert(f.api.getBuildQueue()[3][2] == preview[2])
	end)
	it("offers the mex at the cursor only while the preview snaps away from it", function()
		local f = fixture()
		f:quickMex()
		f.position = { 216, 0, 0 }
		assert(not f.api.getQuickMexCursorBuild())
		local env = getfenv(f.api.getQuickMexBuild)
		env.WG.resource_spot_builder.PreviewExtractorCommand = function(_, def, spot)
			return { def, spot.x, spot.y, spot.z, 0 }
		end
		local atCursor = f.api.getQuickMexCursorBuild()
		assert(atCursor and atCursor[2] == 216 and f.api.getQuickMexBuild()[2] == 200)
	end)
	it("starts only within the fixed distance from the spot center", function()
		local f = fixture()
		f:quickMex()
		f.api.setBuildQueue({})
		f.position = { 244, 0, 0 }
		assert(f.api.getQuickMexBuild())
		f.position = { 245, 0, 0 }
		assert(not f.api.getQuickMexBuild())
	end)
	it("queues on release and follows the cursor across the spot while held", function()
		local f = fixture()
		f:quickMex()
		f.api.setBuildQueue({})
		assert(f:press(3))
		f:expect({})
		f.position = { 296, 0, 0 }
		local preview = f.api.getQuickMexBuild()
		assert(preview and preview[2] == 296)
		f:release(3)
		f:expect({ 296 })
		assert(not f.api.getQuickMexBuild())
	end)
	it("queues nothing when the held placement is no longer buildable on release", function()
		local f = fixture()
		f:quickMex()
		f.shift = false
		assert(f:press(3))
		f.blocked = true
		f:release(3)
		f:expect({ 100, 300 })
	end)
	it("ignores right-clicks on the minimap", function()
		local f = fixture()
		f:quickMex()
		f.shift = false
		f.minimap = true
		assert(not f:rightClick())
		f:expect({ 100, 300 })
		f.minimap = false
		assert(f:press(3))
		f.minimap = true
		f:release(3)
		f:expect({ 100, 300 })
	end)
	it("does not quick-build after game start or without a start unit", function()
		local f = fixture()
		f:quickMex()
		f.shift = false
		f.frame = 1
		f:rightClick()
		f:expect({ 100, 300 })
		f.frame = 0
		f.startDef = 999
		f:rightClick()
		f:expect({ 100, 300 })
	end)
	it("prepends a right-click mex with the insert modifier without Shift", function()
		local f = fixture()
		f:quickMex()
		f.shift = false
		f:modifier()
		f:rightClick()
		f:expect({ 200, 100, 300 })
		assert(f.api.getBuildQueue()[1][1] == 3)
	end)
end)
