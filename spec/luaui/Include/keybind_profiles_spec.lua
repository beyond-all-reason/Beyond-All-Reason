-- Guards the one-time migration of a player's own uikeys.txt, which is the only thing that
-- still resolves a keyload. The bind files it can name are gone from the tree, so what they
-- bound has to come from common/configs; a keyload that resolves to nothing costs the player
-- every binding it held, silently.
--
-- Also guards the binds that switch between profiles, which name their profile and so have
-- to be moved when one is renamed and dropped when one is deleted. Every surface owes that,
-- so it is the module's rule rather than the editor's.
--
-- Nothing here reaches disk: the store and the keymap the migration writes are both discarded.

local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local Json = require("common/luaUtilities/json")

local function readFile(path)
	local file = assert(io.open(path, "r"), "cannot open " .. path)
	local contents = file:read("*a")
	file:close()

	return contents
end

local function loadJson(path)
	return Json.decode(readFile(path))
end

-- The module once it has loaded the store, with `files` standing in for what is on disk and
-- what it writes going to `writes` when given.
local function loaded(files, writes)
	local env = SpecEnv.new({
		VFS = {
			LoadFile = function(path)
				if files[path] ~= nil then
					return files[path]
				end

				local file = io.open(path, "rb")
				if not file then
					return nil
				end

				local contents = file:read("*a")
				file:close()

				return contents
			end,
		},
		Spring = {
			GetConfigString = function(_, default)
				return default
			end,
			SetConfigString = function() end,
			GetKeyCode = function()
				return 1
			end,
		},
		io = {
			open = function(path, mode)
				if mode == "w" then
					return {
						write = function(_, text)
							if writes then
								writes[path] = (writes[path] or "") .. text
							end
						end,
						close = function() end,
					}
				end

				return io.open(path, mode)
			end,
		},
	})

	local profiles = SpecEnv.include(env, "luaui/Include/keybind_profiles.lua")
	profiles.load()

	return profiles
end

-- The profile the migration makes of a bind file the player wrote themselves.
local function migrate(uikeys)
	local profiles = loaded({ ["uikeys.txt"] = uikeys })

	return profiles.get(profiles.list()[1])
end

local function shippedProfile(defaults, name)
	for _, profile in ipairs(defaults.profiles) do
		if profile.name == name then
			return profile
		end
	end

	error("no shipped profile named " .. name)
end

local function boundActions(profile)
	local actions = {}
	for _, bind in ipairs(profile.binds) do
		actions[bind.action:match("^%S+")] = true
	end

	return actions
end

describe("migrating a keyload of a bind file the game no longer ships", function()
	local retired = loadJson("common/configs/keybind_retired_includes.json")
	local defaults = loadJson("common/configs/keybind_defaults.json")

	it("keeps what an include the presets pulled in bound", function()
		local profile = migrate(table.concat({
			"keyload luaui/configs/hotkeys/chat_and_ui_keys.txt",
			"keyload luaui/configs/hotkeys/gridmenu_keys.txt",
			"bind Any+f12 screenshot",
		}, "\n"))

		local expected = #retired["luaui/configs/hotkeys/chat_and_ui_keys.txt"]
			+ #retired["luaui/configs/hotkeys/gridmenu_keys.txt"]
			+ 1
		assert.are.equal(expected, #profile.binds)

		local actions = boundActions(profile)
		assert.is_true(actions.quitmenu)
		assert.is_true(actions.gridmenu_key)
		assert.is_true(actions.screenshot)
	end)

	it("keeps what a preset bound, now that it is a profile", function()
		local profile = migrate(table.concat({
			"keyload luaui/configs/hotkeys/grid_keys.txt",
			"bind Any+f12 screenshot",
		}, "\n"))

		assert.are.equal(#shippedProfile(defaults, "Grid").binds + 1, #profile.binds)
	end)

	it("keeps the player's own bindings when a keyload resolves to nothing", function()
		local profile = migrate(table.concat({
			"keyload luaui/configs/hotkeys/never_shipped_keys.txt",
			"bind Any+f12 screenshot",
		}, "\n"))

		assert.are.equal(1, #profile.binds)
	end)
end)

describe("factory guard binds from before it went to quarters", function()
	local function actionsOf(profile)
		local actions = {}
		for i, bind in ipairs(profile.binds) do
			actions[i] = bind.action
		end

		return actions
	end

	local function storeOf(version, binds)
		return Json.encode({
			version = version,
			active = "Mine",
			profiles = {
				{
					name = "Mine",
					basedOn = "Grid",
					binds = binds or {
						{ keyset = "Ctrl+sc_g", action = "factoryguard 1" },
						{ keyset = "Ctrl+sc_h", action = "FactoryGuard 1" },
						{ keyset = "Ctrl+sc_j", action = "factoryguard 2" },
						{ keyset = "Ctrl+sc_k", action = "factoryguard 3" },
						{ keyset = "Ctrl+sc_l", action = "factoryguard 4" },
					},
				},
			},
		})
	end

	it("go to all builders when a keymap is migrated, other steps staying", function()
		local profile = migrate(table.concat({
			"bind Ctrl+sc_g factoryguard 1",
			"bind Ctrl+sc_j factoryguard 2",
			"bind Ctrl+sc_k factoryguard 3",
			"bind Ctrl+sc_l factoryguard 4",
		}, "\n"))

		assert.are.same({ "factoryguard 4", "factoryguard 2", "factoryguard 3", "factoryguard 4" }, actionsOf(profile))
	end)

	it("go to all builders in a store from before, other steps staying", function()
		local profiles = loaded({ ["LuaUI/Config/keybind_profiles.json"] = storeOf(3), ["uikeys.txt"] = false })

		assert.are.same(
			{ "factoryguard 4", "factoryguard 4", "factoryguard 2", "factoryguard 3", "factoryguard 4" },
			actionsOf(profiles.get("Mine"))
		)
	end)

	it("mark a store from before as done even when it has none to move", function()
		local store = storeOf(3, { { keyset = "Ctrl+sc_k", action = "factoryguard 3" } })
		local writes = {}
		local profiles = loaded({ ["LuaUI/Config/keybind_profiles.json"] = store, ["uikeys.txt"] = false }, writes)

		assert.are.same({ "factoryguard 3" }, actionsOf(profiles.get("Mine")))
		assert.are.equal(4, Json.decode(writes["LuaUI/Config/keybind_profiles.json"]).version)
	end)

	it("stay a quarter in a store made since", function()
		local profiles = loaded({ ["LuaUI/Config/keybind_profiles.json"] = storeOf(4), ["uikeys.txt"] = false })

		assert.are.same(
			{ "factoryguard 1", "FactoryGuard 1", "factoryguard 2", "factoryguard 3", "factoryguard 4" },
			actionsOf(profiles.get("Mine"))
		)
	end)
end)

local function includeProfiles()
	local env = SpecEnv.new({
		VFS = {
			LoadFile = function(path)
				local file = io.open(path, "rb")
				if not file then
					return nil
				end

				local contents = file:read("*a")
				file:close()

				return contents
			end,
		},
		Spring = {
			GetKeyCode = function()
				return 1
			end,
		},
	})

	return SpecEnv.include(env, "luaui/Include/keybind_profiles.lua")
end

describe("the binds that switch between profiles", function()
	it("names the profile the key switches to", function()
		assert.are.equal("keybindprofile Grid", includeProfiles().switchAction("Grid"))
	end)

	it("follows a rename", function()
		local profiles = includeProfiles()
		local out, moved = profiles.retargetSwitchBinds({
			{ keyset = "Ctrl+1", action = profiles.switchAction("Mine") },
			{ keyset = "Ctrl+2", action = "screenshot" },
		}, "Mine", "Yours")

		assert.is_true(moved)
		assert.are.same({
			{ keyset = "Ctrl+1", action = "keybindprofile Yours" },
			{ keyset = "Ctrl+2", action = "screenshot" },
		}, out)
	end)

	it("goes with a delete", function()
		local profiles = includeProfiles()
		local out, moved = profiles.retargetSwitchBinds({
			{ keyset = "Ctrl+1", action = profiles.switchAction("Mine") },
			{ keyset = "Ctrl+2", action = "screenshot" },
		}, "Mine", nil)

		assert.is_true(moved)
		assert.are.same({ { keyset = "Ctrl+2", action = "screenshot" } }, out)
	end)

	it("leaves a keymap that switches to nothing of that name alone", function()
		local profiles = includeProfiles()
		local binds = { { keyset = "Ctrl+2", action = "screenshot" } }
		local out, moved = profiles.retargetSwitchBinds(binds, "Mine", "Yours")

		assert.is_false(moved)
		assert.are.same(binds, out)
	end)
end)

-- What a player wrote in their own uikeys.txt, read the way the engine would have read it.
local function parse(text)
	return includeProfiles().parseBindFile(text) or {}
end

local function keysetsFor(binds, action)
	local out = {}
	for _, b in ipairs(binds) do
		if b.action == action then
			out[#out + 1] = b.keyset
		end
	end

	return out
end

local GRID = "unbindall\nkeyload luaui/configs/hotkeys/grid_keys.txt\n"

describe("unbinding a keyset a player named their own way", function()
	-- CKeySet::Parse promotes a modifier named on its own to Any+, so this is the keyset the
	-- profiles bind movereset and moverotate to. Matched as the text it was written as, it was
	-- neither, and both survived into the profile the migration made.
	it("takes a bare modifier as the Any+ keyset the engine reads it as", function()
		local binds = parse(GRID .. "unbindkeyset alt\n")

		assert.are.same({}, keysetsFor(binds, "moverotate"))
		assert.are.same({}, keysetsFor(binds, "movereset"))
	end)

	it("takes the modifiers in whatever order they were written", function()
		local binds = parse("unbindall\nbind Ctrl+Alt+sc_x attack\nunbindkeyset Alt+Ctrl+sc_x\n")

		assert.are.same({}, keysetsFor(binds, "attack"))
	end)

	it("names one action on the keyset without taking the others with it", function()
		local binds = parse(GRID .. "unbind alt moverotate\n")

		assert.are.same({}, keysetsFor(binds, "moverotate"))
		assert.are.same({ "Any+alt" }, keysetsFor(binds, "movereset"))
	end)

	-- A scancode and a keycode are different keys off qwerty, so they stay different keysets.
	it("leaves a scancode alone when a keycode of the same letter is named", function()
		local binds = parse("unbindall\nbind sc_a attack\nunbindkeyset a\n")

		assert.are.same({ "sc_a" }, keysetsFor(binds, "attack"))
	end)
end)

describe("unbinding an action a file spells in a different case", function()
	-- The engine lowercases a command word as it parses the bind, so the two spellings are one
	-- action to it. The shipped presets moved HideInterface to hideinterface at some point, and
	-- a file written either side of that still means to unbind the same thing.
	it("matches whatever case the action was bound under", function()
		local binds = parse("bind sc_a HideInterface\nunbindaction hideinterface\n")

		assert.are.same({}, keysetsFor(binds, "HideInterface"))
	end)

	it("does the same for the unbind that names a keyset", function()
		local binds = parse("bind sc_a HideInterface\nunbind sc_a hideinterface\n")

		assert.are.same({}, keysetsFor(binds, "HideInterface"))
	end)
end)

describe("unbinding a keychain", function()
	-- The engine stores a chain under its last tap, so that is the keyset an unbind names.
	it("drops a chain named by its last tap", function()
		local binds = parse("bind sc_l,sc_l,sc_l probe_chain\nunbindkeyset sc_l\n")

		assert.are.same({}, keysetsFor(binds, "probe_chain"))
	end)

	it("drops it for the unbind that also names the command", function()
		local binds = parse("bind sc_l,sc_l,sc_l probe_chain\nunbind sc_l probe_chain\n")

		assert.are.same({}, keysetsFor(binds, "probe_chain"))
	end)

	-- CKeySet::Parse rejects the commas, so the directive names no keyset and takes nothing.
	it("drops nothing for a directive naming the whole chain", function()
		local binds = parse("bind sc_l,sc_l,sc_l probe_chain\nunbindkeyset sc_l,sc_l,sc_l\n")

		assert.are.same({ "sc_l,sc_l,sc_l" }, keysetsFor(binds, "probe_chain"))
	end)
end)

-- The order binds land in uikeys.txt, for a chain and the keyset that is just its tail.
local function bindOrder(binds)
	local text = includeProfiles().exportText({ name = "Test", binds = binds })
	local order = {}
	for keyset in text:gmatch("\nbind%s+(%S+)%s") do
		order[#order + 1] = keyset
	end

	return order
end

describe("ordering a chain bind against the keyset that is just its tail", function()
	-- CKeyChain::fit matches a chain's own trailing taps too, so once "g,g" is fully pressed,
	-- a bind on "g" alone fits just as well. The engine tries binds in file order and stops at
	-- the first match, so "g,g" has to be written first or the second "g" is always claimed by
	-- the shorter bind before "g,g" ever gets a look.
	it("writes the chain before the keyset it ends with, however it was added", function()
		local order = bindOrder({
			{ keyset = "g", action = "probe_single" },
			{ keyset = "g,g", action = "probe_chain" },
		})

		assert.are.same({ "g,g", "g" }, order)
	end)

	it("writes the chain first even when it was added second", function()
		local order = bindOrder({
			{ keyset = "g,g", action = "probe_chain" },
			{ keyset = "g", action = "probe_single" },
		})

		assert.are.same({ "g,g", "g" }, order)
	end)

	it("leaves unrelated binds in their original order", function()
		local order = bindOrder({
			{ keyset = "h", action = "probe_h" },
			{ keyset = "g,g", action = "probe_chain" },
			{ keyset = "g", action = "probe_single" },
		})

		assert.are.same({ "h", "g,g", "g" }, order)
	end)

	-- CKeyChain::fit compares only the trailing taps of whatever chain is pressed, so any chain
	-- ending in "g" - not just "g,g" - also satisfies a bare "g" bind once it completes.
	it("still moves a chain ahead of a bind on its own last tap, whatever came before", function()
		local order = bindOrder({
			{ keyset = "g", action = "probe_single" },
			{ keyset = "a,g", action = "probe_chain" },
		})

		assert.are.same({ "a,g", "g" }, order)
	end)

	it("still orders a three-tap chain ahead of both of its own tails", function()
		local order = bindOrder({
			{ keyset = "g", action = "probe_single" },
			{ keyset = "g,g,g", action = "probe_triple" },
			{ keyset = "g,g", action = "probe_chain" },
		})

		assert.are.same({ "g,g,g", "g,g", "g" }, order)
	end)

	-- CGuiHandler::KeyPressed cycles targeted orders: each repeat of the key starts one past the
	-- order the last tap picked, so the nth tap only reaches the nth order with shorter chains first.
	it("writes targeted orders shortest chain first", function()
		local order = bindOrder({
			{ keyset = "sc_a,sc_a,sc_a", action = "manualfire" },
			{ keyset = "sc_a,sc_a", action = "areaattack" },
			{ keyset = "sc_a", action = "attack" },
		})

		assert.are.same({ "sc_a", "sc_a,sc_a", "sc_a,sc_a,sc_a" }, order)
	end)

	it("counts build orders as targeted", function()
		local order = bindOrder({
			{ keyset = "g,g", action = "buildunit_armsolar" },
			{ keyset = "g", action = "buildunit_armmex" },
		})

		assert.are.same({ "g", "g,g" }, order)
	end)

	it("writes a targeted order ahead of any longer chain ending in it", function()
		local order = bindOrder({
			{ keyset = "g,g", action = "wait" },
			{ keyset = "g", action = "attack" },
		})

		assert.are.same({ "g", "g,g" }, order)
	end)

	it("keeps the longest chain first when the shorter one is not a targeted order", function()
		local order = bindOrder({
			{ keyset = "g", action = "wait" },
			{ keyset = "g,g", action = "attack" },
		})

		assert.are.same({ "g,g", "g" }, order)
	end)

	it("settles a chain mixing targeted and untargeted actions by its shortest bind", function()
		local order = bindOrder({
			{ keyset = "g,g", action = "probe_chain" },
			{ keyset = "g,g,g", action = "manualfire" },
			{ keyset = "g", action = "attack" },
		})

		assert.are.same({ "g", "g,g,g", "g,g" }, order)
	end)
end)

describe("inferring which shipped profile a keymap came from", function()
	-- The engine lowercases a command word as it parses a bind, and the shipped data has moved
	-- between spellings, so a profile carrying the older one is still that profile.
	it("is not thrown by the case an action was written in", function()
		local profiles = includeProfiles()
		local grid = assert(profiles.isBuiltin("Grid"))
		local capitalised = {}
		for i, b in ipairs(grid.binds) do
			capitalised[i] = { keyset = b.keyset, action = (b.action:gsub("^%l", string.upper)) }
		end

		assert.are.equal("Grid", profiles.inferBase({ binds = capitalised }))
	end)
end)

describe("importing bind lines into the preset on screen", function()
	-- Pasted lines run against the preset the way the console runs them against a live keymap.
	local function current()
		return {
			{ keyset = "sc_w", action = "resurrect" },
			{ keyset = "sc_y", action = "wait" },
		}
	end

	it("adds its binds after the preset's own", function()
		local binds = includeProfiles().applyBindText(current(), "bind sc_q probe_add\n")

		assert.are.same({
			{ keyset = "sc_w", action = "resurrect" },
			{ keyset = "sc_y", action = "wait" },
			{ keyset = "sc_q", action = "probe_add" },
		}, binds)
	end)

	-- The engine refuses a bind it already holds, so a second copy would be a row doing nothing.
	it("refuses a bind the preset already holds, however the keyset is spelled", function()
		local binds = includeProfiles().applyBindText(current(), "bind SC_Y wait\n")

		assert.are.same(current(), binds)
	end)

	it("takes an unbind from the preset's own binds", function()
		local binds = includeProfiles().applyBindText(current(), "unbindkeyset sc_w\nbind sc_w wait\n")

		assert.are.same({
			{ keyset = "sc_y", action = "wait" },
			{ keyset = "sc_w", action = "wait" },
		}, binds)
	end)

	it("leaves the list it was given alone", function()
		local given = current()
		includeProfiles().applyBindText(given, "unbindall\n")

		assert.are.same(current(), given)
	end)
end)

describe("reading a bind copied from chat", function()
	it("takes the slash it was typed with", function()
		local binds = parse("/bind sc_q probe_slash\n")

		assert.are.same({ "sc_q" }, keysetsFor(binds, "probe_slash"))
	end)

	it("shows the line as a bind in the preview", function()
		local lines, binds, errors = includeProfiles().classifyBindFile("/bind sc_q probe_slash")

		assert.are.equal("bind", lines[1].kind)
		assert.are.equal(1, binds)
		assert.are.equal(0, errors)
	end)

	it("leaves a // comment a comment", function()
		local lines = includeProfiles().classifyBindFile("//bind sc_q probe_slash")

		assert.are.equal("comment", lines[1].kind)
	end)
end)

describe("telling a whole preset from a few binds", function()
	it("reads our own export as a preset", function()
		local profiles = includeProfiles()
		local text = profiles.exportText({ name = "Mine", binds = { { keyset = "sc_q", action = "attack" } } })

		assert.is_true(profiles.isWholeProfile(text))
	end)

	it("reads text that clears the keymap first as a preset", function()
		assert.is_true(includeProfiles().isWholeProfile("unbindall\nbind sc_q attack\n"))
	end)

	it("reads loose bind lines as binds to add", function()
		assert.is_false(includeProfiles().isWholeProfile("bind sc_q attack\n/bind sc_w wait\n"))
	end)
end)
