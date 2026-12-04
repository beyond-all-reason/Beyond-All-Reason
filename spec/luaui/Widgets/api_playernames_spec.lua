local SpringUnsyncedBuilder = VFS.Include("spec/builders/spring_unsynced_builder.lua")

describe("luaui.Widgets.api_playernames", function()
	local function loadWidget()
		return SpringUnsyncedBuilder.new()
			:WithSpringFn("GetLocalPlayerID", function()
				return 0
			end)
			:WithSpringFn("GetPlayerList", function()
				return { 0, 1 }
			end)
			:WithSpringFn("GetPlayerInfo", function(playerID)
				local name = playerID == 0 and "MyCurrentName" or "TheirCurrentName"
				return name, true, false, 0, 0, 0, 0, "", 0, false, { accountid = tostring(100 + playerID) }
			end)
			:WithSpringFn("GetGameRulesParam", function()
				return "test-game"
			end)
			:LoadWidget("luaui/Widgets/api_playernames.lua")
	end

	it("does not record its own account while tracking other players", function()
		local loaded = loadWidget()
		loaded.env.widget:PlayerAdded(0)
		loaded.env.widget:GameStart()
		assert.is_nil(loaded.WG.playernames.getAccountHistory(100))
		assert.are.equal("MyCurrentName", loaded.WG.playernames.getPlayername(0))
		assert.are.equal("MyCurrentName", loaded.WG.playernames.getPlayername(nil, 100))
		assert.are.same(
			{ "TheirCurrentName", i = 2, d = tonumber(os.date("%y%m%d")) },
			loaded.WG.playernames.getAccountHistory(101)
		)
		local config = loaded.env.widget:GetConfigData()
		assert.is_nil(config.historyPacked:find("100|", 1, true))
		assert.is_nil(config.currentNamesPacked:find("0|", 1, true))
		assert.is_nil(config.currentAccountsPacked:find("100|", 1, true))
	end)

	it("discards its own legacy history and cached alias on reload", function()
		local loaded = loadWidget()
		loaded.env.widget:SetConfigData({
			gameID = "test-game",
			applyFirstEncounteredName = true,
			history = {
				[100] = { "MyOldName", "MyCurrentName", alias = "MyAlias" },
				[101] = { "TheirOldName", "TheirCurrentName" },
			},
			currentNames = { [0] = "MyAlias", [1] = "TheirOldName" },
			currentAccounts = { [100] = "MyAlias", [101] = "TheirOldName" },
		})
		loaded.env.widget:Initialize()
		assert.is_nil(loaded.WG.playernames.getAccountHistory(100, true))
		assert.are.equal("MyCurrentName", loaded.WG.playernames.getPlayername(0))
		assert.are.equal("MyCurrentName", loaded.WG.playernames.getPlayername(nil, 100))
		assert.are.same({ "TheirOldName", "TheirCurrentName" }, loaded.WG.playernames.getAccountHistory(101))
		assert.are.equal("TheirOldName", loaded.WG.playernames.getPlayername(1))
		assert.is_nil(loaded.env.widget:GetConfigData().historyPacked:find("100|", 1, true))
	end)

	it("removes its own packed history before the next save", function()
		local loaded = loadWidget()
		loaded.env.widget:SetConfigData({
			gameID = "test-game",
			historyPackedFormat = 2,
			historyPacked = "100|8|261203|MyAlias|MyOldName,MyCurrentName;101|2|261203||TheirOldName,TheirCurrentName",
			currentNamesPacked = "0|MyAlias;1|TheirCurrentName",
			currentAccountsPacked = "100|MyAlias;101|TheirCurrentName",
		})
		local config = loaded.env.widget:GetConfigData()
		assert.are.equal("101|2|261203||TheirOldName,TheirCurrentName", config.historyPacked)
		assert.are.equal("1|TheirCurrentName", config.currentNamesPacked)
		assert.are.equal("101|TheirCurrentName", config.currentAccountsPacked)
		assert.is_nil(loaded.WG.playernames.getAccountHistory(100))
	end)
end)
