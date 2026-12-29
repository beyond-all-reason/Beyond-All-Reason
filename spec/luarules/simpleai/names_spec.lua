-- luaai.lua and the mod option simpleai_level offer what luarules/simpleai/levels.lua knows

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")
local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local KEY = "simpleai_level"

local function levelOption()
	for _, option in ipairs(SpecEnv.include(SpecEnv.new(), "modoptions.lua")) do
		if option.key == KEY then
			return option
		end
	end
	error("modoptions.lua has no " .. KEY)
end

---@param level string? of the mod option
---@return SimpleAIContext
local function loadPlainTeam(level)
	local ai = assert(SimpleAISupport.load({ teams = { [0] = "SimpleAI" }, modOptions = { [KEY] = level } }).ai)
	return ai
end

describe("The AI names with a level", function()
	it("are Lua AIs of the game", function()
		local listed = {}
		for _, luaAI in ipairs(VFS.Include("luaai.lua")) do
			listed[luaAI.name] = true
		end
		local source = assert(VFS.LoadFile(SimpleAISupport.FOLDER .. "levels.lua"))
		local names = 0
		local mapped = assert(source:match("LEVEL_OF_AI = (%b{})"))
		for name in mapped:gmatch("([%w_]+)%s*=") do
			names = names + 1
			assert.is_true(listed[name], name)
		end
		assert.is_true(names > 0, "found no names")
	end)
end)

describe("The mod option of SimpleAI's level", function()
	it("offers levels that exist, without the one for scenarios", function()
		local offered = {}
		for _, item in ipairs(levelOption().items) do
			offered[#offered + 1] = item.key
			assert.are.equal(item.key, loadPlainTeam(item.key).levelOf[0].name)
		end
		assert.are.same({ "easy", "normal", "hard" }, offered)
	end)

	it("has the level as its default that a team plays without the option", function()
		assert.are.equal(loadPlainTeam().levelOf[0].name, levelOption().def)
	end)

	it("has the same English texts in modoptions.lua and in the translations", function()
		local option = levelOption()
		local texts = { name = option.name, desc = option.desc, items = {} }
		for _, item in ipairs(option.items) do
			texts.items[item.key] = { name = item.name, desc = item.desc }
		end
		assert.are.same(texts, Json.decode(VFS.LoadFile("language/en/interface.json")).modoptions[KEY])
	end)
end)
