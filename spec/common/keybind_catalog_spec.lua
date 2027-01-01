-- Guards the shared keybind data contract (common/configs/keybind_catalog.json and
-- keybind_defaults.json) against drift. Structure is checked against the shipped
-- schemas, so CI enforces the same rules other surfaces read; the rest is referential
-- integrity a schema cannot express - names unique across both profile lists, action
-- commands in the case the engine will match.
--
-- Reads the JSON directly rather than through the Lua adapters, because the adapters
-- use VFS.LoadFile, which the test harness does not mock.

local Json = require("common/luaUtilities/json")
local JsonSchema = require("spec/common/json_schema")

local function loadJson(path)
	local f = assert(io.open(path, "r"), "cannot open " .. path)
	local content = f:read("*a")
	f:close()
	return Json.decode(content)
end

local function conformsTo(schemaPath, documentPath)
	local problems = JsonSchema.validate(loadJson(schemaPath), loadJson(documentPath))
	assert(
		#problems == 0,
		documentPath .. " does not match " .. schemaPath .. ":\n  " .. table.concat(problems, "\n  ")
	)
end

describe("shipped keybind profiles", function()
	local defaults = loadJson("common/configs/keybind_defaults.json")

	it("matches its schema", function()
		conformsTo("common/configs/keybind_defaults.schema.json", "common/configs/keybind_defaults.json")
	end)

	-- The picker lists these by name, and a duplicate would make one unreachable.
	it("names every profile uniquely", function()
		local seen = {}
		for _, profile in ipairs(defaults.profiles) do
			assert(not seen[profile.name], "duplicate profile name: " .. tostring(profile.name))
			seen[profile.name] = true
		end
	end)

	it("identifies every profile uniquely", function()
		local seen = {}
		for _, profile in ipairs(defaults.profiles) do
			assert(not seen[profile.id], "duplicate profile id: " .. tostring(profile.id))
			seen[profile.id] = true
		end
	end)

	it("rejects an id that breaks the schema's pattern", function()
		local schema = { type = "string", pattern = "^[a-z0-9_]+$" }
		assert.equal(0, #JsonSchema.validate(schema, "grid60"))
		assert.equal(1, #JsonSchema.validate(schema, "Grid 60"))
	end)
end)

describe("keybind catalog", function()
	local catalog = loadJson("common/configs/keybind_catalog.json")

	it("matches its schema", function()
		conformsTo("common/configs/keybind_catalog.schema.json", "common/configs/keybind_catalog.json")
	end)

	it("never both hides and lists an action", function()
		local hidden = {}
		for _, group in ipairs(catalog) do
			for _, action in ipairs(group.hidden or {}) do
				hidden[action] = true
			end
		end

		local listed = {}
		for _, group in ipairs(catalog) do
			for _, item in ipairs(group.items or {}) do
				if item.action then
					listed[item.action] = true
				end
			end
		end
		for action in pairs(hidden) do
			assert(not listed[action], "action is both hidden and listed: " .. action)
		end
	end)
	-- The engine lower-cases a command when it parses the bind line, so anything reading the
	-- live keymap sees lower case and a capitalised id in either file matches nothing. Args
	-- are left alone: the selection language is case-sensitive.
	it("writes every action command in lower case", function()
		local function check(id, where)
			local command = id:match("^%S+") or id
			assert(command == command:lower(), where .. " command is not lower case: " .. id)
		end

		for _, group in ipairs(catalog) do
			for _, item in ipairs(group.items or {}) do
				local id = item.action or item.prefix
				if id then
					check(id, "catalog action")
				end
			end
			for _, id in ipairs(group.hidden or {}) do
				check(id, "hidden action")
			end
		end

		local defaults = loadJson("common/configs/keybind_defaults.json")
		for _, profile in ipairs(defaults.profiles) do
			for _, bind in ipairs(profile.binds) do
				check(bind.action, "profile bind")
			end
		end

		local retired = loadJson("common/configs/keybind_retired_includes.json")
		for _, binds in pairs(retired) do
			for _, bind in ipairs(binds) do
				check(bind.action, "retired include bind")
			end
		end
	end)
end)

-- Read only while migrating a player's own bind file that still keyloads one of the
-- fragments the shipped presets used to pull in. It records what those files bound, so it
-- tracks what was deleted rather than what the game ships now.
describe("retired keybind includes", function()
	it("matches its schema", function()
		conformsTo(
			"common/configs/keybind_retired_includes.schema.json",
			"common/configs/keybind_retired_includes.json"
		)
	end)
end)
