local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local RELOADER_PATH = "luarules/gadgets/dbg_gadget_auto_reloader.lua"
local SCAN_MSG = "gadgetAutoReloader:scan"

local USER = "User"
local USER_PATH = "luarules/gadgets/user.lua"
local BYSTANDER = "Bystander"
local BYSTANDER_PATH = "luarules/gadgets/bystander.lua"
local A_PATH = "luarules/gadgets/include/a.lua"
local B_PATH = "luarules/Configs/B.lua"
local C_PATH = "luarules/Configs/C.lua"

-- rawFiles are copies in the write dir, which every read that is not VFS.ZIP finds first
local function newHarness(files, synced, rawFiles)
	rawFiles = rawFiles or {}
	local harness = { files = files, reads = 0, reloaded = {}, mouseOffscreen = false }
	harness.dependents = {} -- gadgetName -> the dependents its GetInfo names
	harness.failsToLoad = {} -- gadgetName -> true when enabling it ends in a load error
	local frame = 0
	local gadgetHandler = { knownGadgets = {}, gadgets = {} }
	harness.gadgetHandler = gadgetHandler

	local function insertGadget(name)
		table.insert(gadgetHandler.gadgets, {
			ghInfo = { name = name, filename = gadgetHandler.knownGadgets[name].filename },
			GetInfo = function()
				return { dependents = harness.dependents[name] }
			end,
		})
	end

	for name, path in pairs({ [USER] = USER_PATH, [BYSTANDER] = BYSTANDER_PATH }) do
		gadgetHandler.knownGadgets[name] = { active = true, filename = path }
		insertGadget(name)
	end
	function gadgetHandler:IsSyncedCode()
		return synced
	end
	function gadgetHandler:FindGadget(name)
		for index, g in ipairs(self.gadgets) do
			if g.ghInfo.name == name then
				return g, index
			end
		end
	end
	function gadgetHandler:DisableGadget(name)
		local _, index = self:FindGadget(name)
		if index then
			table.remove(self.gadgets, index)
		end
	end
	function gadgetHandler:EnableGadget(name)
		table.insert(harness.reloaded, name)
		if not harness.failsToLoad[name] and not self:FindGadget(name) then
			insertGadget(name)
		end
	end

	local env = SpecEnv.new({
		gadget = {},
		gadgetHandler = gadgetHandler,
		BAR = {
			Utilities = {
				IsDevMode = function()
					return true
				end,
			},
		},
		VFS = {
			ZIP = "Mmeb",
			ZIP_ONLY = "Mmeb",
			RAW_FIRST = "rMmeb",
			LoadFile = function(path, mode)
				harness.reads = harness.reads + 1
				return mode ~= "Mmeb" and rawFiles[path] or harness.files[path]
			end,
		},
		Spring = {
			Echo = function() end,
			GetConfigInt = function(_, default)
				return default
			end,
			IsDevLuaEnabled = function()
				return true
			end,
			GetMouseState = function()
				return 0, 0, false, false, false, harness.mouseOffscreen
			end,
			GetTimer = function()
				return 0
			end,
			DiffTimers = function()
				return 0
			end,
			SendLuaRulesMsg = function() end,
		},
	})
	SpecEnv.include(env, RELOADER_PATH)
	env.gadget:Initialize()

	function harness.runFrames(count)
		for _ = 1, count do
			frame = frame + 1
			if synced then
				env.gadget:GameFrame(frame)
			else
				env.gadget:Update(1)
			end
		end
	end

	function harness.requestScan()
		if synced then
			env.gadget:RecvLuaMsg(SCAN_MSG)
		else
			harness.mouseOffscreen = true
			harness.runFrames(1)
			harness.mouseOffscreen = false
		end
	end

	function harness.scan()
		harness.reloaded = {}
		harness.requestScan()
		harness.runFrames(10)
		return harness.reloaded
	end

	return harness
end

local function filesWith(userSource)
	return {
		[USER_PATH] = userSource,
		[BYSTANDER_PATH] = "local x = 1",
		[A_PATH] = "local b = VFS.Include('luarules/Configs/B.lua', nil)",
		[B_PATH] = "return 1",
	}
end

local INCLUDES_A = 'local a = require("luarules/gadgets/include/a")'

describe("dbg_gadget_auto_reloader", function()
	for _, synced in ipairs({ true, false }) do
		describe(synced and "synced half" or "unsynced half", function()
			it("reloads a gadget once when its own file changed", function()
				local harness = newHarness(filesWith(INCLUDES_A), synced)
				harness.files[USER_PATH] = INCLUDES_A .. "\nlocal y = 2"

				assert.same({ USER }, harness.scan())
				assert.same({}, harness.scan())
			end)

			it("reloads only the including gadget, once, when an include of its include changed", function()
				local harness = newHarness(filesWith(INCLUDES_A), synced)
				harness.files[B_PATH] = "return 2"

				assert.same({ USER }, harness.scan())
				assert.same({}, harness.scan())
			end)
		end)
	end

	it("finishes on an include cycle and still sees a change in it", function()
		local files = filesWith(INCLUDES_A)
		files[B_PATH] = 'local a = require("luarules/gadgets/include/a")'
		local harness = newHarness(files, true)
		harness.files[B_PATH] = files[B_PATH] .. "\nreturn 2"

		assert.same({ USER }, harness.scan())
	end)

	it("ignores paths that are not one string literal, commented calls, folders and files that do not exist", function()
		local rawFiles = { ["luarules/gadgets/include/"] = "a folder" }
		local harness = newHarness(
			filesWith(table.concat({
				'local dir = "luarules/gadgets/include/"',
				"local v = VFS.Include(dir)",
				'local w = require(dir .. "a")',
				'local x = require("luarules/gadgets/include/" .. "a")',
				'-- local y = require("luarules/gadgets/include/a")',
				'local z = prerequire("luarules/gadgets/include/a")',
				'local missing = require("luarules/gadgets/include/missing")',
				'include("luarules/gadgets/include/", "a.lua")',
			}, "\n")),
			true,
			rawFiles
		)
		rawFiles["luarules/gadgets/include/"] = "return 2"
		harness.files[A_PATH] = "return 2"

		assert.same({}, harness.scan())
	end)

	it("follows includes that were added while running, to a gadget or to its include", function()
		local files = filesWith("local x = 1")
		files[C_PATH] = "return 1"
		local harness = newHarness(files, true)
		harness.files[USER_PATH] = INCLUDES_A
		assert.same({ USER }, harness.scan())

		harness.files[A_PATH] = 'local c = require("luarules/Configs/C")'
		assert.same({ USER }, harness.scan())

		harness.files[C_PATH] = "return 2"
		assert.same({ USER }, harness.scan())
	end)

	it("compares the copy that VFS.Include loads, not one in the write dir", function()
		local harness = newHarness(filesWith(INCLUDES_A), true, { [B_PATH] = "return 'write dir'" })
		assert.same({}, harness.scan())

		harness.files[B_PATH] = "return 2"
		assert.same({ USER }, harness.scan())
	end)

	it("compares the copy in the write dir for the gadget-only include(), which loads that one", function()
		local rawFiles = { [C_PATH] = "return 'write dir'" }
		local files = filesWith('local c = include("luarules/Configs/C.lua")')
		files[C_PATH] = "return 1"
		local harness = newHarness(files, true, rawFiles)
		harness.files[C_PATH] = "return 2"
		assert.same({}, harness.scan())

		rawFiles[C_PATH] = "return 'edited'"
		assert.same({ USER }, harness.scan())
	end)

	it("does not follow mission API files", function()
		local files = filesWith('local orders = VFS.Include("luarules/mission_api/orders.lua")')
		files["luarules/mission_api/orders.lua"] = INCLUDES_A
		local harness = newHarness(files, true)
		harness.files["luarules/mission_api/orders.lua"] = INCLUDES_A .. "\nreturn 2"
		harness.files[A_PATH] = "return 2"

		assert.same({}, harness.scan())
	end)

	it("enables a gadget that is no longer active for an edit of its own file, not of an include", function()
		local harness = newHarness(filesWith(INCLUDES_A), true)
		harness.gadgetHandler:DisableGadget(USER)
		harness.files[B_PATH] = "return 2"
		assert.same({}, harness.scan())

		harness.files[B_PATH] = "return 3"
		harness.files[USER_PATH] = INCLUDES_A .. "\nlocal y = 2"
		assert.same({ USER }, harness.scan())
	end)

	it("retries a gadget its last reload unloaded, but not after it is back and removed itself", function()
		local harness = newHarness(filesWith(INCLUDES_A), true)
		harness.failsToLoad[USER] = true
		harness.files[B_PATH] = "return nil + 1"
		assert.same({ USER }, harness.scan())
		assert.is_nil(harness.gadgetHandler:FindGadget(USER))

		harness.failsToLoad[USER] = nil
		harness.files[B_PATH] = "return 2"
		assert.same({ USER }, harness.scan())

		harness.gadgetHandler:DisableGadget(USER)
		harness.files[B_PATH] = "return 3"
		assert.same({}, harness.scan())
	end)

	it("reloads the active dependents of a reloaded gadget after it", function()
		local harness = newHarness(filesWith(INCLUDES_A), true)
		harness.dependents[USER] = { BYSTANDER }
		harness.files[B_PATH] = "return 2"
		assert.same({ USER, BYSTANDER }, harness.scan())

		harness.gadgetHandler:DisableGadget(BYSTANDER)
		harness.files[B_PATH] = "return 3"
		assert.same({ USER }, harness.scan())
	end)

	it("waits with the reload until every changed include compiles", function()
		local harness = newHarness(filesWith(INCLUDES_A), true)
		harness.files[A_PATH] = 'local b = VFS.Include("luarules/Configs/B.lua") +'
		harness.files[B_PATH] = "return 2"
		assert.same({}, harness.scan())

		harness.files[A_PATH] = 'local b = VFS.Include("luarules/Configs/B.lua")'
		assert.same({ USER }, harness.scan())
	end)

	it("does not reload a gadget whose own file is broken because its include changed", function()
		local harness = newHarness(filesWith(INCLUDES_A), true)
		harness.files[USER_PATH] = INCLUDES_A .. " +"
		assert.same({}, harness.scan())

		harness.files[A_PATH] = "return 2"
		assert.same({}, harness.scan())

		harness.files[USER_PATH] = INCLUDES_A
		harness.reloaded = {}
		harness.runFrames(31)
		assert.same({ USER }, harness.reloaded)
	end)

	it("reads files only after a scan was asked for, at most 8 per frame", function()
		local files = filesWith(INCLUDES_A)
		local includes = {}
		for i = 1, 20 do
			files["luarules/configs/c" .. i .. ".lua"] = "return " .. i
			includes[i] = 'local c = require("luarules/configs/c' .. i .. '")'
		end
		files[USER_PATH] = table.concat(includes, "\n")
		local harness = newHarness(files, true)
		harness.reads = 0
		harness.runFrames(100)
		assert.equal(0, harness.reads)

		harness.requestScan()
		harness.runFrames(1)
		assert.equal(8, harness.reads)
		harness.runFrames(100)
		assert.equal(22, harness.reads)
	end)
end)
