local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local MAX_FRAMES = 200

describe("dbg_test_runner", function()
	local env, widget, actions, files, frame, logged, heightCalls, answers

	-- The gadget side of SyncedRun: runs the function and answers in the same frame.
	local function runSynced(message)
		if not answers then
			return
		end
		local Proxy = SpecEnv.include(env, "common/testing/synced_proxy.lua")
		local rpc = SpecEnv.include(env, "common/testing/rpc.lua"):new()
		local fn, returnID = rpc:deserializeFunctionRun(message:sub(#Proxy.PREFIX.RUN + 1))
		local isOk, result = fn()
		widget:RecvLuaMsg(Proxy.PREFIX.RETURN .. rpc:serializeFunctionReturn(isOk, result, returnID))
	end

	local function newRunnerEnv(isDevMode)
		widget, actions, files, frame, logged, heightCalls, answers = {}, {}, {}, 1, {}, {}, true
		local widgets = { Prepared = { active = false }, Running = { active = true } }
		local dumpedFunctions = {}

		env = SpecEnv.new({
			widget = widget,
			WG = { record = {} },
			Platform = { isHeadless = true },
			gl = {},
			newfenv = function()
				return {}
			end,
			-- Needed as a standin for bytecode, which engine lua will load only in dev mode.
			-- Tests may pass locally if using offline/detached engine lua or non-engine lua.
			string = {
				dump = function(fn)
					dumpedFunctions[#dumpedFunctions + 1] = fn
					return "dumped function " .. #dumpedFunctions
				end,
			},
			loadstring = function(text, name)
				local dumpedFunction = dumpedFunctions[tonumber(text:match("^dumped function (%d+)$") or 0)]
				if dumpedFunction then
					return setfenv(dumpedFunction, env)
				end
				local chunk, err = loadstring(text, name)
				return chunk and setfenv(chunk, env), err
			end,
			BAR = {
				Utilities = {
					IsDevMode = function()
						return isDevMode
					end,
					Gametype = {
						IsSinglePlayer = function()
							return true
						end,
					},
				},
			},
			LOG = { DEBUG = 20, INFO = 30, NOTICE = 35, WARNING = 40, ERROR = 50 },
			math = {
				round = function(value)
					return math.floor(value + 0.5)
				end,
			},
			widgetHandler = {
				knownWidgets = widgets,
				actionHandler = {
					AddAction = function(_, _, name, fn)
						actions[name] = fn
					end,
				},
				DisableWidget = function() end,
				EnableWidgetRaw = function(_, name)
					widgets[name].active = true
				end,
				DisableWidgetRaw = function(_, name)
					widgets[name].active = false
					if widgets[name].save then
						widgets[name].save()
					end
				end,
				FindWidget = function(_, name)
					return widgets[name].active and widgets[name] or nil
				end,
				UpdateWidgetCallInRaw = function() end,
				RemoveWidgetCallInRaw = function() end,
			},
			VFS = {
				SubDirs = function()
					return {}
				end,
				DirList = function()
					local names = {}
					for index in ipairs(files) do
						names[index] = "LuaUI/Tests/test_" .. index .. ".lua"
					end
					return names
				end,
				LoadFile = function(path)
					return files[tonumber(path:match("test_(%d+)"))]
				end,
			},
			Spring = {
				GetGameFrame = function()
					return frame
				end,
				GetTimer = function()
					return 0
				end,
				DiffTimers = function()
					return 0
				end,
				GetModOptions = function()
					return { deathmode = "neverend" }
				end,
				GetGameRulesParam = function()
					return true
				end,
				IsCheatingEnabled = function()
					return true
				end,
				IsDevLuaEnabled = function()
					return true
				end,
				Log = function(_, _, line)
					logged[#logged + 1] = line:gsub("\255...", "")
				end,
				SendLuaRulesMsg = runSynced,
				LevelHeightMap = function(_, _, _, _, height)
					heightCalls[#heightCalls + 1] = height
				end,
				RevertHeightMap = function()
					heightCalls[#heightCalls + 1] = "reverted"
				end,
				RebuildSmoothMesh = function() end,
			},
		})
		env.VFS.FileExists = function()
			return true
		end
	end

	local function runTests(...)
		SpecEnv.include(env, "luaui/Widgets/dbg_test_runner.lua")
		widget:Initialize()
		actions.testsautoheightmap(nil, nil, { env.WG.autoHeightMap and "on" or "off" })
		files = { ... }
		actions.runtests(nil, "")
		for _ = 1, MAX_FRAMES do
			frame = frame + 1
			widget:GameFrame(frame)
		end

		local results = {}
		for _, line in ipairs(logged) do
			local result, index, rest = line:match("^(%u+): test_(%d+)%.lua(.*)")
			if result then
				results[tonumber(index)] = { result = result, message = rest:match(" | (.*)") }
			end
		end
		return results
	end

	before_each(function()
		newRunnerEnv(true)
	end)

	it("puts prepared widgets back while their mocks are in place", function()
		local saves = 0
		env.widgetHandler.knownWidgets.Prepared.save = function()
			saves = saves + 1
		end

		local results = runTests([[
			return {
				setup = function()
					Test.mock(Test.prepareWidget("Prepared"), "save")
					Test.prepareWidget("Running")
				end,
				test = function() end,
			}
		]])

		assert.are.equal("PASS", results[1].result)
		assert.is_false(env.widgetHandler.knownWidgets.Prepared.active)
		assert.is_true(env.widgetHandler.knownWidgets.Running.active)
		assert.are.equal(0, saves)
	end)

	it("undoes stacked mocks, once", function()
		local function original() end
		env.WG.target = { fn = original }

		runTests(
			[[return { test = function()
				Test.mock(WG.target, "fn")
				Test.mock(WG.target, "fn")
			end }]],
			[[return { test = function()
				WG.record.afterFirst = WG.target.fn
				WG.target.fn = "replaced"
			end }]]
		)

		assert.are.equal(original, env.WG.record.afterFirst)
		assert.are.equal("replaced", env.WG.target.fn)
	end)

	it("reports an error that is not a string and goes on", function()
		local results = runTests(
			[[return { test = function() error({ code = 3 }) end }]],
			[[error(false)]],
			[[return { test = function() end }]]
		)

		assert.are.equal("FAIL", results[1].result)
		assert.is_truthy(results[1].message:find("code", 1, true))
		assert.are.same({ result = "ERROR", message = "false" }, results[2])
		assert.are.equal("PASS", results[3].result)
	end)

	it("lets a test go on after a synced call that failed", function()
		local results = runTests([[return { test = function()
			WG.record.isOk = yieldable_pcall(function()
				SyncedRun(function() error("expected") end)
			end)
			Test.waitFrames(2)
			WG.record.value = SyncedRun(function() return 1 end)
		end }]])

		assert.are.same({ result = "PASS" }, results[1])
		assert.are.same({ isOk = false, value = 1 }, env.WG.record)
	end)

	it("lets a test go on after a synced call that timed out", function()
		answers = false
		local results = runTests([[return { test = function()
			WG.record.isOk = yieldable_pcall(function()
				SyncedRun(function() end)
			end)
			Test.waitFrames(2)
		end }]])

		assert.are.same({ result = "PASS" }, results[1])
		assert.are.same({ isOk = false }, env.WG.record)
	end)

	it("levels the height map to the height given", function()
		runTests([[return { test = function()
			Test.levelHeightMap(10)
			Test.levelHeightMap(50)
		end }]])

		assert.are.same({ 10, 50, "reverted" }, heightCalls)
	end)

	it("reverts the automatic height map when the last test is skipped", function()
		env.WG.autoHeightMap = true
		local results = runTests(
			[[return { test = function() end }]],
			[[return { skip = function() return true end, test = function() end }]]
		)

		assert.are.equal("SKIP", results[2].result)
		assert.are.same({ 10, "reverted" }, heightCalls)
	end)

	it("is not listed outside dev mode, nor are the widgets it works with", function()
		newRunnerEnv(false)

		for _, name in ipairs({ "dbg_test_runner", "dbg_test_runner_watchdog", "dbg_test_headless_overrides" }) do
			assert.is_false(SpecEnv.include(env, "luaui/Widgets/" .. name .. ".lua"))
		end
	end)
end)
