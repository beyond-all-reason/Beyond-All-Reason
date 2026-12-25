local SpecEnv = VFS.Include("spec/support/spec_env.lua")
local SafeLuaTableParser = VFS.Include("common/springUtilities/safeluaparser.lua").SafeLuaTableParser

describe("Game info model", function()
	---@type any, any, any
	local model, features, ai

	local noop = function() end
	local function nilOr(value)
		return function()
			return value
		end
	end

	local function load(modOptions)
		features = { { 100, 100, 5 }, { 50, 50, 20 } }
		local env = SpecEnv.new({
			WG = {},
			UnitDefs = {},
			UnitDefNames = { armcom = { id = 1 } },
			BAR = {
				I18N = function(key)
					return key
				end,
				GetModOptionsCopy = nilOr(modOptions or {}),
				Utilities = {
					Gametype = { IsRaptors = nilOr(false), IsScavengers = nilOr(false) },
					SafeLuaTableParser = SafeLuaTableParser,
				},
			},
			Game = { mapName = "map", mapX = 8, mapY = 8, windMin = 0, windMax = 0, gameName = "BAR" },
			Spring = {
				GetModOptions = nilOr({}),
				GetTidal = nilOr(10),
				GetGaiaTeamID = nilOr(9),
				GetTeamList = nilOr({ 0, 9 }),
				GetTeamInfo = function()
					return 0, 0, false, true, "", 0, 1
				end,
				GetTeamLuaAI = nilOr("ScavengersAI"),
				GetAIInfo = function()
					return 1, "Bot", 3, ai[1], ai[2]
				end,
				GetPlayerList = nilOr({}),
				GetPlayerInfo = noop,
				GetGroundOrigHeight = nilOr(10),
				GetAllFeatures = nilOr({ 1, 2 }),
				GetFeatureResources = function(id)
					return unpack(features[id])
				end,
				GetFeatureTeam = nilOr(9),
			},
		})
		model = SpecEnv.include(env, "luaui/Include/gameinfo_model.lua")
		model.loadLabels()
	end

	local function valueOf(name)
		model.buildContent()
		for _, block in ipairs(model.blocks) do
			for _, entry in ipairs(block.entries) do
				if entry.name == name then
					return entry.value
				end
			end
		end
	end

	before_each(function()
		ai = { "BARb", "stable" }
		load()
	end)

	it("reads the reclaimable totals afresh each time", function()
		model.readReclaimable()
		model.readReclaimable()
		assert.are.equal("150", tostring(valueOf("ui.gameInfo.reclaimableMetal")))
		assert.are.equal("25", tostring(valueOf("ui.gameInfo.reclaimableEnergy")))
	end)

	it("names an AI by its type and version", function()
		assert.are.equal("BARb stable", valueOf("Bot"))
	end)

	it("falls back to the LuaAI for one another player hosts", function()
		ai = { "UNKNOWN", "UNKNOWN" }
		assert.are.equal("ScavengersAI", valueOf("Bot"))
	end)

	describe("tweakunits block", function()
		local function tweakBlock(source)
			load({ tweakunits = string.base64Encode(source) })
			model.buildContent()
			for _, block in ipairs(model.blocks) do
				if block.optionKey == "tweakunits" then
					return block
				end
			end
		end

		local function textOf(source)
			local text = {}
			for _, line in ipairs(source) do
				for _, part in ipairs(line.parts) do
					text[#text + 1] = part.s
				end
			end
			return table.concat(text)
		end

		it("lists the units of a table", function()
			local block = tweakBlock("{armcom={name=[[why??]]}}")
			assert.is_nil(block.header.failed)
			assert.are.equal(1, block.source[1].unitDefID)
			assert.is_truthy(textOf(block.source):find("why??", 1, true))
		end)

		it("lists the source of a table the parser cannot read", function()
			local block = tweakBlock("{armcom={health=2*3}}")
			assert.is_nil(block.header.failed)
			assert.is_truthy(textOf(block.source):find("health", 1, true))
		end)

		it("marks a table that does not compile as failed", function()
			local block = tweakBlock("{armcom={health=")
			assert.is_true(block.header.failed)
			assert.is_true(block.source[1].failed)
			assert.is_truthy(textOf(block.source):find("health", 1, true))
		end)
	end)
end)
