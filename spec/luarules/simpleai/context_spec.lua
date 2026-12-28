-- luarules/simpleai/context.lua: what it declares, and when the gadget loads the files that share it

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local ALL_FILES = {
	"context.lua",
	"levels.lua",
	"defs.lua",
	"orders.lua",
	"army.lua",
	"commander.lua",
	"builders.lua",
	"economy.lua",
	"adoption.lua",
}

local function read(path)
	local file = assert(io.open(path, "r"), path)
	local source = file:read("*a")
	file:close()
	return source
end

describe("SimpleAI's shared table", function()
	it("rejects names that context.lua does not declare", function()
		local ai = SimpleAISupport.load({ teams = { [0] = "SimpleAI" } }).ai
		assert.has_error(function()
			return ai.slotTeam
		end, "luarules/simpleai/context.lua does not declare ai.slotTeam")
		assert.has_error(function()
			ai.slotTeam = 0
		end, "luarules/simpleai/context.lua does not declare ai.slotTeam")
	end)

	it("takes declared names that have no value yet", function()
		local ai = SimpleAISupport.load({ teams = { [0] = "SimpleAI" } }).ai
		assert.is_nil(ai.slotTeamID)
		ai.slotTeamID = 0
		assert.are.equal(0, ai.slotTeamID)
	end)

	it("rejects reading a function that no file has defined yet", function()
		local ai = SimpleAISupport.load({ teams = { [0] = "SimpleAI" } }).ai
		ai.SimpleBuildOrder = nil
		assert.has_error(function()
			return ai.SimpleBuildOrder
		end, "ai.SimpleBuildOrder is read before the file that defines it has loaded")
	end)

	it("declares every name that a file of SimpleAI uses", function()
		local ai = SimpleAISupport.load({ teams = { [0] = "SimpleAI" } }).ai
		local paths = { SimpleAISupport.GADGET }
		for _, file in ipairs(ALL_FILES) do
			paths[#paths + 1] = SimpleAISupport.FOLDER .. file
		end
		for _, path in ipairs(paths) do
			local uses = 0
			for name in read(path):gsub("%-%-[^\n]*", ""):gmatch("%f[%w_]ai%.([%w_]+)") do
				uses = uses + 1
				assert.has_no_error(function()
					return ai[name]
				end)
			end
			assert.is_true(uses > 0, path)
		end
	end)

	it("has every declared function once all files are loaded", function()
		local ai = SimpleAISupport.load({ teams = { [0] = "SimpleAI" } }).ai
		for name in read(SimpleAISupport.FOLDER .. "context.lua"):gmatch("%-%-%-@field ([%w_]+) fun%(") do
			assert.is_function(ai[name], name)
		end
	end)
end)

describe("SimpleAI's files", function()
	local GAMES = {
		["a SimpleAI team"] = { teams = { [0] = "", [1] = "SimpleAI" } },
		["an AI on a player's machine"] = { teams = { [0] = "", [1] = false } },
		["single player"] = { teams = { [0] = "" }, singlePlayer = true },
	}
	for name, setup in pairs(GAMES) do
		it("load with the gadget and not at the first adoption, in a game with " .. name, function()
			local game = SimpleAISupport.load(setup)
			assert.are.same(ALL_FILES, game.files)

			game.gadget:Initialize()
			game.env.GG.SimpleAI.AdoptTeam(0)
			assert.are.same({ [0] = true }, game.env.GG.SimpleAI.isAdopted)
			assert.are.same(ALL_FILES, game.files)
		end)
	end

	it("do not load without a team that SimpleAI could play, or in the unsynced state", function()
		local humans = SimpleAISupport.load({ teams = { [0] = "", [1] = "" } })
		assert.is_false(humans.gadget:GetInfo().enabled)
		assert.are.same({}, humans.files)

		local unsynced = SimpleAISupport.load({ teams = { [0] = "", [1] = "SimpleAI" }, unsynced = true })
		assert.is_false(unsynced.returned)
		assert.are.same({}, unsynced.files)
	end)
end)
