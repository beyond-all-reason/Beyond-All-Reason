local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local GADGET_PATH = "luarules/gadgets/api_campaign_ai.lua"
local SIGNAL_MESSAGE_TYPE = VFS.Include("luarules/Utilities/campaign_ai_msg.lua").Signal.MESSAGE_TYPE
local TEAM_ID = 3
local AI_HOST_PLAYER_ID = 0
local OTHER_PLAYER_ID = 1

-- One half of the gadget. What the synced half sends reaches the unsynced half's sync actions through world.
local function loadHalf(synced, world)
	local half = synced and "synced" or "unsynced"
	local env = SpecEnv.new({
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return synced
			end,
			RemoveGadget = function()
				world.removed[half] = true
			end,
			AddSyncAction = function(_, name, action)
				world.syncActions[name] = action
			end,
			RemoveSyncAction = function(_, name)
				world.syncActions[name] = nil
			end,
		},
		SendToUnsynced = function(name, ...)
			world.syncActions[name](name, ...)
		end,
		Spring = {
			GetGameRulesParam = function(name)
				return world.rulesParams[name]
			end,
			GetGameFrame = function()
				return world.gameFrame, 0
			end,
			SendSkirmishAIMessage = function(teamID, message)
				world.sent[#world.sent + 1] = { teamID = teamID, message = message }
			end,
			SendLuaRulesMsg = function(message)
				world.luaRulesMessages[#world.luaRulesMessages + 1] = message
			end,
			GetAIInfo = function(teamID)
				return 0, "Enemy", world.aiHostPlayerIDs[teamID], world.aiShortNames[teamID]
			end,
			GetTeamList = function()
				return world.teamIDs
			end,
			Log = function(_, _, message)
				world.logged[#world.logged + 1] = message
			end,
		},
	})
	SpecEnv.include(env, GADGET_PATH)
	env.gadget:Initialize()
	return env.gadget, env
end

-- A message up to its last command's parameters, and those sorted: the builder writes a table of
-- parameters in the order pairs walks it.
local function splitLastParams(message)
	local start, list = message:match("^(.*:)([^:]*)$")
	local params = {}
	for param in list:gmatch("[^;]+") do
		params[#params + 1] = param
	end
	table.sort(params)
	return start, params
end

describe("api_campaign_ai", function()
	local world ---@type table

	before_each(function()
		world = {
			rulesParams = { inMission = true },
			gameFrame = 0,
			syncActions = {},
			sent = {},
			removed = {},
			luaRulesMessages = {},
			aiHostPlayerIDs = { [TEAM_ID] = AI_HOST_PLAYER_ID },
			aiShortNames = { [TEAM_ID] = "CampaignAI" },
			teamIDs = { 0, TEAM_ID },
			logged = {},
		}
	end)

	describe("before the game starts", function()
		local campaignAI ---@type table
		local unsyncedHalf ---@type table

		before_each(function()
			unsyncedHalf = loadHalf(false, world)
			local _, env = loadHalf(true, world)
			campaignAI = env.GG.CampaignAI
		end)

		it("holds a message, because the AI does not exist yet", function()
			campaignAI.SetAiState(1, TEAM_ID)
			assert.same({}, world.sent)
		end)

		it("sends the held messages in their order when the game starts", function()
			campaignAI.SetAiState(1, TEAM_ID)
			campaignAI.SetAiActive(false, TEAM_ID)

			unsyncedHalf:GameStart()

			assert.same({
				{ teamID = TEAM_ID, message = "1|6:1" },
				{ teamID = TEAM_ID, message = "1|1:0" },
			}, world.sent)
		end)
	end)

	it("sends at once when it loads into a running game", function()
		world.gameFrame = 90
		loadHalf(false, world)
		local _, env = loadHalf(true, world)

		env.GG.CampaignAI.SetAiState(1, TEAM_ID)

		assert.same({ { teamID = TEAM_ID, message = "1|6:1" } }, world.sent)
	end)

	describe("once the game has started", function()
		local campaignAI ---@type table

		before_each(function()
			local unsyncedHalf = loadHalf(false, world)
			unsyncedHalf:GameStart()
			local _, env = loadHalf(true, world)
			campaignAI = env.GG.CampaignAI
		end)

		it("sends nothing to a team that another skirmish AI runs", function()
			world.aiShortNames[TEAM_ID] = "BARb"
			campaignAI.SetAiState(1, TEAM_ID)
			assert.same({}, world.sent)
		end)

		it("warns once about a team that another skirmish AI runs", function()
			world.aiShortNames[TEAM_ID] = "BARb"
			campaignAI.SetAiState(1, TEAM_ID)
			campaignAI.SetAiState(2, TEAM_ID)
			assert.same({ "Team 3 is run by BARb, not by the campaign AI" }, world.logged)
		end)

		it("sends nothing, without a warning, for an AI that another player hosts", function()
			world.aiShortNames[TEAM_ID] = "UNKNOWN"
			campaignAI.SetAiState(1, TEAM_ID)
			assert.same({ {}, {} }, { world.sent, world.logged })
		end)

		it("has every campaign AI update its ceasefires, without a warning for other AIs", function()
			world.teamIDs = { 0, TEAM_ID, 4, 5 }
			world.aiShortNames[4] = "BARb"
			world.aiShortNames[5] = "CampaignAI"
			campaignAI.UpdateCeasefires()
			assert.same({
				{ { teamID = TEAM_ID, message = "1|51:" }, { teamID = 5, message = "1|51:" } },
				{},
			}, { world.sent, world.logged })
		end)

		it("enables unit defs for the team's AI", function()
			campaignAI.SetUnitDefsEnabled({ 7, 8 }, true, TEAM_ID)
			assert.same({ { teamID = TEAM_ID, message = "1|2:7;8" } }, world.sent)
		end)

		it("disables unit defs for the team's AI", function()
			campaignAI.SetUnitDefsEnabled({ 7 }, false, TEAM_ID)
			assert.same({ { teamID = TEAM_ID, message = "1|3:7" } }, world.sent)
		end)

		it("gives units back to the AI's control", function()
			campaignAI.SetUnitsCtrlEnabled({ 101, 102 }, true, TEAM_ID)
			assert.same({ { teamID = TEAM_ID, message = "1|4:101;102" } }, world.sent)
		end)

		it("takes units out of the AI's control", function()
			campaignAI.SetUnitsCtrlEnabled({ 101 }, false, TEAM_ID)
			assert.same({ { teamID = TEAM_ID, message = "1|5:101" } }, world.sent)
		end)

		it("activates the AI", function()
			campaignAI.SetAiActive(true, TEAM_ID)
			assert.same({ { teamID = TEAM_ID, message = "1|1:1" } }, world.sent)
		end)

		it("deactivates the AI", function()
			campaignAI.SetAiActive(false, TEAM_ID)
			assert.same({ { teamID = TEAM_ID, message = "1|1:0" } }, world.sent)
		end)

		it("sets the AI's state", function()
			campaignAI.SetAiState(4, TEAM_ID)
			assert.same({ { teamID = TEAM_ID, message = "1|6:4" } }, world.sent)
		end)

		it("caps the AI's share of the map's metal spots", function()
			campaignAI.SetMexCap(0.25, false, TEAM_ID)
			assert.same({ { teamID = TEAM_ID, message = "1|13:0.25;0" } }, world.sent)
		end)

		it("caps the metal spots of the AI and its allies together", function()
			campaignAI.SetMexCap(0.5, true, TEAM_ID)
			assert.same({ { teamID = TEAM_ID, message = "1|13:0.5;1" } }, world.sent)
		end)

		it("enables or disables every military task: scout, raid, attack", function()
			campaignAI.SetMilitaryTasks(false, true, false, TEAM_ID)
			local start, params = splitLastParams(world.sent[1].message)
			assert.are.equal("1|17:", start)
			assert.same({ "1=0", "2=1", "3=0" }, params)
		end)

		it("changes only the military tasks that are given", function()
			campaignAI.SetMilitaryTasks(nil, false, nil, TEAM_ID)
			assert.same({ { teamID = TEAM_ID, message = "1|17:2=0" } }, world.sent)
		end)

		it("sets the health a unit def retreats at", function()
			campaignAI.SetUnitDefRetreat(279, 0.5, TEAM_ID)
			assert.same({ { teamID = TEAM_ID, message = "1|11:279=0.5" } }, world.sent)
		end)

		it("stops the AI's production at factories", function()
			campaignAI.SetProductionEnabled({ 101, 102 }, false, TEAM_ID)
			assert.same({ { teamID = TEAM_ID, message = "1|12:0=101,102" } }, world.sent)
		end)

		it("lets the AI produce at factories again", function()
			campaignAI.SetProductionEnabled({ 101 }, true, TEAM_ID)
			assert.same({ { teamID = TEAM_ID, message = "1|12:1=101" } }, world.sent)
		end)

		it("defines a squad: its ID, where it gathers, then its units", function()
			campaignAI.DefineSquad(5, { [9] = 2, [7] = 3 }, 4300, 1600, 600, 400, TEAM_ID)
			local start, unitCounts = splitLastParams(world.sent[1].message)
			assert.are.equal("1|201:5|204:1=4300,1600;2=600;3=400|202:", start)
			assert.same({ "7=3", "9=2" }, unitCounts)
		end)

		it("leaves a squad's attack range to the AI when none is given", function()
			campaignAI.DefineSquad(5, { [7] = 3 }, 4300, 1600, 600, nil, TEAM_ID)
			assert.same({ { teamID = TEAM_ID, message = "1|201:5|204:1=4300,1600;2=600|202:7=3" } }, world.sent)
		end)

		it("sets a squad's task: its ID, its task, then where it goes", function()
			campaignAI.SetSquadTask(5, 1, 4300, 1600, 400, TEAM_ID)
			assert.same({ { teamID = TEAM_ID, message = "1|211:5|213:1|214:1=4300,1600;3=400" } }, world.sent)
		end)

		it("leaves a squad's attack range as it was defined when its task comes with none", function()
			campaignAI.SetSquadTask(5, 4, 4300, 1600, nil, TEAM_ID)
			assert.same({ { teamID = TEAM_ID, message = "1|211:5|213:4|214:1=4300,1600" } }, world.sent)
		end)

		it("finishes a squad's gathering", function()
			campaignAI.FinishSquad(5, TEAM_ID)
			assert.same({ { teamID = TEAM_ID, message = "1|206:5" } }, world.sent)
		end)

		it("cancels a squad", function()
			campaignAI.CancelSquad(5, TEAM_ID)
			assert.same({ { teamID = TEAM_ID, message = "1|203:5" } }, world.sent)
		end)

		it("disbands a squad", function()
			campaignAI.DisbandSquad(5, TEAM_ID)
			assert.same({ { teamID = TEAM_ID, message = "1|212:5" } }, world.sent)
		end)

		it("orders a squad to retreat", function()
			campaignAI.RetreatSquad(5, TEAM_ID)
			assert.same({ { teamID = TEAM_ID, message = "1|217:5" } }, world.sent)
		end)

		it("has a squad regather", function()
			campaignAI.SetSquadRegather(5, true, TEAM_ID)
			assert.same({ { teamID = TEAM_ID, message = "1|201:5|204:4=1" } }, world.sent)
		end)

		it("has a squad stop regathering", function()
			campaignAI.SetSquadRegather(5, false, TEAM_ID)
			assert.same({ { teamID = TEAM_ID, message = "1|201:5|204:4=0" } }, world.sent)
		end)

		it("sets how long a squad waits to regather, give or take its variance", function()
			campaignAI.SetSquadRegatherDelay(5, 20, 2.5, TEAM_ID)
			assert.same({ { teamID = TEAM_ID, message = "1|201:5|204:7=20,2.5" } }, world.sent)
		end)

		it("sets a gathering squad's retreat threshold in its definition", function()
			campaignAI.SetSquadRetreat(5, 0.25, false, TEAM_ID)
			assert.same({ { teamID = TEAM_ID, message = "1|201:5|204:5=0.25" } }, world.sent)
		end)

		it("sets an assembled squad's retreat threshold in its definition and for its units", function()
			campaignAI.SetSquadRetreat(5, 0, true, TEAM_ID)
			assert.same({ { teamID = TEAM_ID, message = "1|201:5|204:5=0|211:5|214:5=0" } }, world.sent)
		end)

		it("moves where a gathering squad gathers, and the units that have joined it", function()
			campaignAI.SetSquadGatherPoint(5, 4300, 1600, 600, false, TEAM_ID)
			assert.same(
				{ { teamID = TEAM_ID, message = "1|201:5|204:1=4300,1600|204:2=600|211:5|214:1=4300,1600" } },
				world.sent
			)
		end)

		it("moves where an assembled squad gathers, and none of its units", function()
			campaignAI.SetSquadGatherPoint(5, 4300, 1600, 600, true, TEAM_ID)
			assert.same({ { teamID = TEAM_ID, message = "1|201:5|204:1=4300,1600|204:2=600" } }, world.sent)
		end)

		it("leaves a squad's gather range as it was when only a position is given", function()
			campaignAI.SetSquadGatherPoint(5, 4300, 1600, nil, false, TEAM_ID)
			assert.same({ { teamID = TEAM_ID, message = "1|201:5|204:1=4300,1600|211:5|214:1=4300,1600" } }, world.sent)
		end)

		it("leaves where a squad gathers as it was when only a gather range is given", function()
			campaignAI.SetSquadGatherPoint(5, nil, nil, 600, false, TEAM_ID)
			assert.same({ { teamID = TEAM_ID, message = "1|201:5|204:2=600" } }, world.sent)
		end)

		it("sets a squad's target", function()
			campaignAI.SetSquadTarget(5, 201, TEAM_ID)
			assert.same({ { teamID = TEAM_ID, message = "1|211:5|214:6=201" } }, world.sent)
		end)

		it("sets the unit a squad escorts", function()
			campaignAI.SetSquadEscort(5, 201, TEAM_ID)
			assert.same({ { teamID = TEAM_ID, message = "1|211:5|216:201" } }, world.sent)
		end)

		it("defines a region: its ID with its polygon", function()
			campaignAI.DefineAiRegion(5, { 0, 0, 128, 0, 128, 128, 0, 128 }, TEAM_ID)
			assert.same({ { teamID = TEAM_ID, message = "1|321:5=0,0,128,0,128,128,0,128" } }, world.sent)
		end)

		it("clears a region", function()
			campaignAI.ClearAiRegion(5, TEAM_ID)
			assert.same({ { teamID = TEAM_ID, message = "1|322:5" } }, world.sent)
		end)

		it("defines a build area: its ID with its polygon, then structure, facing and builds at once", function()
			campaignAI.DefineBuildArea(5, { 0, 0, 128, 0, 128, 128, 0, 128 }, 279, 2, 3, TEAM_ID)
			assert.same({ { teamID = TEAM_ID, message = "1|301:5=0,0,128,0,128,128,0,128;279;2;3" } }, world.sent)
		end)

		it("adds a structure to a base plan: the plan, then unit def, position and whether it is rebuilt", function()
			campaignAI.AddToBasePlan(5, 279, 4300, 1400, true, TEAM_ID)
			assert.same({ { teamID = TEAM_ID, message = "1|101:5|103:1=279;2=4300,1400;3=1" } }, world.sent)
		end)

		it("cancels a base plan", function()
			campaignAI.CancelBasePlan(5, TEAM_ID)
			assert.same({ { teamID = TEAM_ID, message = "1|102:5" } }, world.sent)
		end)

		it(
			"uses one sync action for messages to a team, one for broadcasts to every campaign AI, and one for signals",
			function()
				local names = table.keys(world.syncActions)
				table.sort(names)
				assert.same({ "Chai", "ChaiBroadcast", "ChaiSignal" }, names)
			end
		)
	end)

	describe("a signal from the AI", function()
		local syncedHalf ---@type table
		local campaignAI ---@type table

		before_each(function()
			loadHalf(false, world)
			local env
			syncedHalf, env = loadHalf(true, world)
			campaignAI = env.GG.CampaignAI
		end)

		it("goes out through the net with its team", function()
			syncedHalf:RecvSkirmishAIMessage(TEAM_ID, "ai_201:5")
			assert.same({ SIGNAL_MESSAGE_TYPE .. ":3:201:5" }, world.luaRulesMessages)
		end)

		it("goes out with its second ID", function()
			syncedHalf:RecvSkirmishAIMessage(TEAM_ID, "ai_301:2;5")
			assert.same({ SIGNAL_MESSAGE_TYPE .. ":3:301:2;5" }, world.luaRulesMessages)
		end)

		it("does not go out in a shape that cannot be read back", function()
			syncedHalf:RecvSkirmishAIMessage(TEAM_ID, "ai_201:5;7;9")
			assert.same({}, world.luaRulesMessages)
		end)

		it("gets no answer, which the AI would take as its own", function()
			assert.is_nil(syncedHalf:RecvSkirmishAIMessage(TEAM_ID, "ai_201:5"))
		end)

		it("is the only kind of AI message that goes out", function()
			syncedHalf:RecvSkirmishAIMessage(TEAM_ID, "ai_super_fire:12/100/200")
			assert.same({}, world.luaRulesMessages)
		end)

		it("is read back as its team, code and ID when the AI's host sent it", function()
			assert.same({ TEAM_ID, 201, 5 }, { campaignAI.ReadSignal("3:201:5", AI_HOST_PLAYER_ID) })
		end)

		it("is read back with its second ID", function()
			assert.same({ TEAM_ID, 301, 2, 5 }, { campaignAI.ReadSignal("3:301:2;5", AI_HOST_PLAYER_ID) })
		end)

		it("is not read when another player sent it", function()
			assert.is_nil(campaignAI.ReadSignal("3:201:5", OTHER_PLAYER_ID))
		end)

		it("is not read from a payload without an ID", function()
			assert.is_nil(campaignAI.ReadSignal("3:201", AI_HOST_PLAYER_ID))
		end)
	end)

	describe("outside a mission", function()
		before_each(function()
			world.rulesParams.inMission = nil
		end)

		it("removes the synced half", function()
			loadHalf(true, world)
			assert.is_true(world.removed.synced)
		end)

		it("removes the unsynced half before it listens for messages", function()
			loadHalf(false, world)
			assert.is_true(world.removed.unsynced)
			assert.same({}, world.syncActions)
		end)
	end)

	describe("on shutdown", function()
		it("takes its API away", function()
			local gadget, env = loadHalf(true, world)
			gadget:Shutdown()
			assert.is_nil(env.GG.CampaignAI)
		end)

		it("stops listening for messages", function()
			local gadget = loadHalf(false, world)
			gadget:Shutdown()
			assert.same({}, world.syncActions)
		end)
	end)
end)
