local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Game info model", function()
	---@type any, any, any
	local model, features, ai

	local noop = function() end
	local function nilOr(value)
		return function()
			return value
		end
	end

	local function load()
		features = { { 100, 100, 5 }, { 50, 50, 20 } }
		local env = SpecEnv.new({
			WG = {},
			UnitDefs = {},
			BAR = {
				I18N = function(key)
					return key
				end,
				GetModOptionsCopy = nilOr({}),
				Utilities = { Gametype = { IsRaptors = nilOr(false), IsScavengers = nilOr(false) } },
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
end)
