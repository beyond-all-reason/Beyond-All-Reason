---
--- gadgetHandler:RegisterLuaMsg is the system under test, in the real gadgets.lua with the real
--- lua_messages.lua and Gadget Profiler. The engine, the chat actions, and the other gadgets are fakes.
---

local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local GADGETS_DIR = "luarules/gadgets/"
local PROFILER_PATH = GADGETS_DIR .. "dbg_gadget_profiler.lua"
local PLAYER_ID = 4
local REGISTERED_WHILE_LOADING = "<?> Register message type Jump in gadget:Initialize, not while the file loads"

local function noop() end

describe("gadgetHandler:RegisterLuaMsg", function()
	local env ---@type table
	local handler ---@type table
	local chatActions ---@type table<string, function>
	local errors ---@type string[]
	local logged ---@type string[]
	local timed ---@type string[] the callins that the profiler timed, each after its gadget's name
	local received ---@type table[]

	---@param mains table<string, function> the main chunk of each gadget file, by gadget name
	---@param disabled table<string, true>? the gadgets that start disabled
	local function loadHandler(mains, disabled)
		chatActions, errors, logged, timed, received = {}, {}, {}, {}, {}

		local paths, sources = { PROFILER_PATH }, { [PROFILER_PATH] = VFS.LoadFile(PROFILER_PATH) }
		for name in pairs(mains) do
			local path = GADGETS_DIR .. name .. ".lua"
			paths[#paths + 1] = path
			sources[path] = ("_G.runMain(%q, gadget)"):format(name)
		end

		env = SpecEnv.new({
			includes = {
				["init.lua"] = {},
				["LuaRules/utilities.lua"] = {},
				["LuaGadgets/actions.lua"] = {
					AddChatAction = function(_, name, action)
						chatActions[name] = action
						return true
					end,
					RemoveChatAction = noop,
					RemoveGadgetActions = noop,
					textActions = {},
				},
				["modules/module_handler.lua"] = {
					Register = noop,
					GadgetDirs = function()
						return {}
					end,
				},
			},
			CMD = { ANY = "a", NIL = "n", BUILD = "b", MOVE = 10, REPAIR = 40, OPT_INTERNAL = 8 },
			Game = { anyID = "a", noneID = "none", Commands = {}, CustomCommands = { GameCMD = {} } },
			WeaponDefs = {},
			Script = {
				GetName = function()
					return "LuaRules"
				end,
				GetSynced = function()
					return true
				end,
				UpdateCallIn = noop,
			},
			Spring = {
				IsDevLuaEnabled = function()
					return false
				end,
				IsCheatingEnabled = function()
					return true
				end,
				GetGameRulesParam = function()
					return 1
				end,
				SetGameRulesParam = noop,
				Log = function(_, level, message)
					logged[#logged + 1] = message
					if level == LOG.ERROR then
						errors[#errors + 1] = message
					end
				end,
			},
			VFS = {
				DirList = function(directory)
					return directory:lower() == GADGETS_DIR and paths or {}
				end,
				LoadFile = function(path)
					return sources[path]
				end,
			},
			SendToUnsynced = function(name, gadgetName, callinName)
				if name == "prf_started_from_synced" and callinName:find("^RecvLuaMsg") then
					timed[#timed + 1] = gadgetName:match("(%w+)%s*$") .. " " .. callinName
				end
			end,
			tracy = { ZoneBeginN = noop, ZoneEnd = noop },
			runMain = function(name, gadget)
				function gadget:GetInfo()
					return { name = name, enabled = not (disabled and disabled[name]) }
				end
				mains[name](gadget)
			end,
		})
		env.table.new = function()
			return {}
		end

		SpecEnv.include(env, "luarules/gadgets.lua")
		handler = env.gadgetHandler
	end

	local function registersType(messageType, authToken)
		return function(gadget)
			function gadget:Initialize()
				gadget.gadgetHandler:RegisterLuaMsg(messageType, function(...)
					received[#received + 1] = { gadget.ghInfo.name, ... }
				end, authToken)
			end
		end
	end

	local function registersNoCallback(gadget)
		function gadget:Initialize()
			gadget.gadgetHandler:RegisterLuaMsg("Jump", nil)
		end
	end

	local function registersWhileLoading(gadget)
		gadget.gadgetHandler:RegisterLuaMsg("Jump", noop)
	end

	local function receivesEveryMessage(gadget)
		function gadget:RecvLuaMsg(...)
			received[#received + 1] = { gadget.ghInfo.name, ... }
		end
	end

	local function setGadgetEnabled(name, isEnabled)
		if isEnabled then
			handler:EnableGadget(name)
		else
			handler:DisableGadget(name)
		end
		handler:PerformReorders()
	end

	local function toggleProfiler()
		chatActions.profile(nil, nil, nil, PLAYER_ID)
		handler:PerformReorders()
	end

	it("sends the payload after the first colon to the type's callback", function()
		loadHandler({ jump = registersType("Jump") })

		assert.is_true(env.RecvLuaMsg("Jump:1:2", PLAYER_ID))

		assert.same({ { "jump", "1:2", PLAYER_ID } }, received)
	end)

	it("reads a message without a colon as a type with an empty payload", function()
		loadHandler({ jump = registersType("Jump") })

		env.RecvLuaMsg("Jump", PLAYER_ID)

		assert.same({ { "jump", "", PLAYER_ID } }, received)
	end)

	it("leaves only messages of unregistered types to gadget:RecvLuaMsg", function()
		loadHandler({ jump = registersType("Jump"), listener = receivesEveryMessage })

		env.RecvLuaMsg("Jump:1", PLAYER_ID)
		env.RecvLuaMsg("Jumping:1", PLAYER_ID)

		assert.same({ { "jump", "1", PLAYER_ID }, { "listener", "Jumping:1", PLAYER_ID } }, received)
	end)

	it("refuses a type that another gadget has registered", function()
		loadHandler({ first = registersType("Jump"), second = registersType("Jump") })

		env.RecvLuaMsg("Jump:1", PLAYER_ID)

		assert.same({ { "first", "1", PLAYER_ID } }, received)
		assert.same({ "<second.lua> Message type Jump is already registered by first.lua" }, errors)
	end)

	it("calls the callback only when the message includes the token", function()
		loadHandler({ jump = registersType("Jump", "x7"), listener = receivesEveryMessage })

		env.RecvLuaMsg("Jumpx7:1", PLAYER_ID)
		env.RecvLuaMsg("Jump:2", PLAYER_ID)
		env.RecvLuaMsg("Jumpq2:3", PLAYER_ID)

		assert.same({
			{ "jump", "1", PLAYER_ID },
			{ "listener", "Jump:2", PLAYER_ID },
			{ "listener", "Jumpq2:3", PLAYER_ID },
		}, received)
	end)

	it("never logs the token", function()
		loadHandler({ first = registersType("Jump", "x7"), second = registersType("Jump", "x7") })

		assert.same({ "<second.lua> Message type Jump is already registered by first.lua" }, errors)
		assert.is_nil(table.concat(logged, "\n"):find("x7", 1, true))
	end)

	for _, messageType in ipairs({ "", "Jump:High" }) do
		it(("refuses the type %q, which no message can have"):format(messageType), function()
			loadHandler({ jump = registersType(messageType) })

			assert.same({ "<jump.lua> Invalid message type " .. messageType }, errors)
			assert.is_nil(env.RecvLuaMsg)
		end)
	end

	it("refuses a type without a callback", function()
		loadHandler({ jump = registersNoCallback, listener = receivesEveryMessage })

		env.RecvLuaMsg("Jump:1", PLAYER_ID)

		assert.same({ { "listener", "Jump:1", PLAYER_ID } }, received)
		assert.same({ "<jump.lua> Message type Jump has no callback" }, errors)
	end)

	it("refuses a type while the gadget's file loads, so a gadget that stays disabled does not take it", function()
		loadHandler({ early = registersWhileLoading, jump = registersType("Jump") }, { early = true })

		env.RecvLuaMsg("Jump:1", PLAYER_ID)

		assert.same({ { "jump", "1", PLAYER_ID } }, received)
		assert.same({ REGISTERED_WHILE_LOADING }, errors)
	end)

	it("frees a disabled gadget's type until the gadget is enabled again", function()
		loadHandler({ jump = registersType("Jump"), listener = receivesEveryMessage })

		setGadgetEnabled("jump", false)
		env.RecvLuaMsg("Jump:1", PLAYER_ID)
		setGadgetEnabled("jump", true)
		env.RecvLuaMsg("Jump:2", PLAYER_ID)

		assert.same({ { "listener", "Jump:1", PLAYER_ID }, { "jump", "2", PLAYER_ID } }, received)
		assert.same({}, errors)
	end)

	describe("while the gadget profiler runs", function()
		it("lets the profiler time each callback under its gadget and type", function()
			loadHandler({ jump = registersType("Jump"), duck = registersType("Duck") })
			toggleProfiler()

			env.RecvLuaMsg("Jump:1", PLAYER_ID)
			env.RecvLuaMsg("Duck:2", PLAYER_ID)

			assert.same({ "jump RecvLuaMsg:Jump", "duck RecvLuaMsg:Duck" }, timed)
			assert.same({ { "jump", "1", PLAYER_ID }, { "duck", "2", PLAYER_ID } }, received)
		end)

		it("lets the profiler time callbacks that gadgets register after it starts", function()
			loadHandler({ jump = registersType("Jump") }, { jump = true })
			toggleProfiler()
			setGadgetEnabled("jump", true)

			env.RecvLuaMsg("Jump:1", PLAYER_ID)

			assert.same({ "jump RecvLuaMsg:Jump" }, timed)
			assert.same({ { "jump", "1", PLAYER_ID } }, received)
		end)

		it("never shows the token in the profiler", function()
			loadHandler({ jump = registersType("Jump", "x7"), duck = registersType("Duck", "x7") }, { duck = true })
			toggleProfiler()
			setGadgetEnabled("duck", true)

			env.RecvLuaMsg("Jumpx7:1", PLAYER_ID)
			env.RecvLuaMsg("Duckx7:2", PLAYER_ID)

			assert.same({ "jump RecvLuaMsg:Jump", "duck RecvLuaMsg:Duck" }, timed)
			assert.same({ { "jump", "1", PLAYER_ID }, { "duck", "2", PLAYER_ID } }, received)
		end)

		it("refuses a type without a callback", function()
			loadHandler({ jump = registersNoCallback, listener = receivesEveryMessage }, { jump = true })
			toggleProfiler()
			setGadgetEnabled("jump", true)

			env.RecvLuaMsg("Jump:1", PLAYER_ID)

			assert.same({ { "listener", "Jump:1", PLAYER_ID } }, received)
			assert.same({ "<jump.lua> Message type Jump has no callback" }, errors)
		end)

		it("refuses a type while the gadget's file loads", function()
			loadHandler({ early = registersWhileLoading, listener = receivesEveryMessage }, { early = true })
			toggleProfiler()
			setGadgetEnabled("early", true)

			env.RecvLuaMsg("Jump:1", PLAYER_ID)

			assert.same({ { "listener", "Jump:1", PLAYER_ID } }, received)
			assert.same({ REGISTERED_WHILE_LOADING, REGISTERED_WHILE_LOADING }, errors)
		end)

		it("sends messages to untimed callbacks after the profiler stops", function()
			loadHandler({ jump = registersType("Jump") })
			toggleProfiler()
			toggleProfiler()

			env.RecvLuaMsg("Jump:1", PLAYER_ID)

			assert.same({}, timed)
			assert.same({ { "jump", "1", PLAYER_ID } }, received)
		end)
	end)
end)
