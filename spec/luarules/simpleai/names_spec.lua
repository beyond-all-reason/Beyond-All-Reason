-- luaai.lua and the mod options of SimpleAI offer what luarules/simpleai/levels.lua knows

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")
local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local KEY = "simpleai_level"

local function modOption(key)
	for _, option in ipairs(SpecEnv.include(SpecEnv.new(), "modoptions.lua")) do
		if option.key == key then
			return option
		end
	end
	error("modoptions.lua has no " .. key)
end

local function englishTexts(key)
	return Json.decode(VFS.LoadFile("language/en/interface.json")).modoptions[key]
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
	it("offers all levels that exist", function()
		local offered = {}
		for _, item in ipairs(modOption(KEY).items) do
			offered[#offered + 1] = item.key
			assert.are.equal(item.key, loadPlainTeam(item.key).levelOf[0].name)
		end
		assert.are.same({ "easy", "normal", "hard" }, offered)
	end)

	it("has the level as its default that a team plays without the option", function()
		assert.are.equal(loadPlainTeam().levelOf[0].name, modOption(KEY).def)
	end)

	it("has the same English texts in modoptions.lua and in the translations", function()
		local option = modOption(KEY)
		local texts = { name = option.name, desc = option.desc, items = {} }
		for _, item in ipairs(option.items) do
			texts.items[item.key] = { name = item.name, desc = item.desc }
		end
		assert.are.same(texts, englishTexts(KEY))
	end)
end)

describe("The mod option of SimpleAI's full sight", function()
	it("is a switch that is off by default, with the same English texts in the translations", function()
		local option = modOption("simpleai_fullsight")
		assert.are.same({ "bool", false }, { option.type, option.def })
		assert.are.same({ name = option.name, desc = option.desc }, englishTexts("simpleai_fullsight"))
	end)
end)
