---
--- The Mission API is the system under test, with the campaign AI gadget it talks to the AI through. campaign-ai
--- and the engine's network are fakes at its boundary: the fake AI reads each message as campaign-ai's squad manager
--- does, assembling a squad and signaling back while it reads, and the fake network delivers a signal's payload to
--- its receiver only between frames, no earlier than the frame after the one it was sent in.
---

local MissionSpecEnv = require("mission_api.spec_helper")
local aiMsg = VFS.Include("luarules/Utilities/campaign_ai_msg.lua")

local AI_TEAM_ID = 1
local OTHER_TEAM_ID = 0
local AI_HOST_PLAYER_ID = 0
local FIRST_SQUAD_ID = 1
local topics, signals = aiMsg.Topic, aiMsg.Signal

local unitTeams ---@type table<integer, integer>
local fakeAI ---@type table
local network ---@type table
local syncActions ---@type table<string, function>
local luaMsgReceivers ---@type table<string, fun(payload: string, playerID: integer)>
local logged ---@type string[]

local triggersGadget, syncedHalf, unsyncedHalf ---@type Gadget, Gadget, Gadget
local squads ---@type table
local setSquadTask ---@type table
local retreatSquad ---@type table
local activated ---@type string[] the squad conditions whose triggers ran, in order
local actions ---@type table<string, fun()> what each mission action does, by action ID

----------------------------------------------------------------
--- Fake campaign AI:
----------------------------------------------------------------

local function signalFromFakeAI(signal)
	syncedHalf:RecvSkirmishAIMessage(AI_TEAM_ID, signals.PREFIX .. signal)
end

---Reads a message as campaign-ai's squad manager does (data/script/dev/misc/squad.as).
local function readAsCampaignAI(message)
	local selectedID ---@type integer?
	for packet in message:gmatch("[^|]+") do
		local command, values = packet:match("^(%d+):(.*)$")
		command = tonumber(command)
		if command == topics.SQUAD_REQUEST_ID or command == topics.SQUAD_ID then
			selectedID = tonumber(values)
		elseif command == topics.SQUAD_REQUEST_ASSEMBLE then
			local sentUnitIDs, keptUnitIDs = {}, {}
			for unitID in values:gmatch("%d+") do
				unitID = tonumber(unitID)
				sentUnitIDs[#sentUnitIDs + 1] = unitID
				if unitTeams[unitID] == AI_TEAM_ID and not fakeAI.refusedUnitIDs[unitID] then
					keptUnitIDs[#keptUnitIDs + 1] = unitID
				end
			end
			table.sort(sentUnitIDs)
			fakeAI.sentUnitIDs[selectedID] = sentUnitIDs
			if #keptUnitIDs > 0 then
				fakeAI.squads[selectedID] = keptUnitIDs
				fakeAI.received[#fakeAI.received + 1] = "assemble " .. selectedID
				signalFromFakeAI(signals.SQUAD_FINISHED .. ":" .. selectedID)
			else
				signalFromFakeAI(signals.SQUAD_DISBANDED .. ":" .. selectedID .. ";0")
			end
		elseif command == topics.SQUAD_TASK and fakeAI.squads[selectedID] then
			fakeAI.received[#fakeAI.received + 1] = "task " .. selectedID
		elseif command == topics.SQUAD_RETREAT and fakeAI.squads[tonumber(values)] then
			fakeAI.received[#fakeAI.received + 1] = "retreat " .. values
		end
	end
end

----------------------------------------------------------------
--- Fake network:
----------------------------------------------------------------

local function sendOverNetwork(message)
	local deliveryFrame = network.frame + 1 + network.delayFrames
	network.inFlight[#network.inFlight + 1] = { message = message, deliveryFrame = deliveryFrame }
end

---Moves to the next frame, delivering the messages that reach every client before it.
local function runFrame()
	network.frame = network.frame + 1
	local arriving = network.inFlight
	network.inFlight = {}
	for _, packet in ipairs(arriving) do
		if packet.deliveryFrame <= network.frame then
			local messageType, payload = packet.message:match("^(%a+):(.*)$")
			luaMsgReceivers[messageType](payload, AI_HOST_PLAYER_ID)
		else
			network.inFlight[#network.inFlight + 1] = packet
		end
	end
end

local function runFrames(count)
	for _ = 1, count do
		runFrame()
	end
end

----------------------------------------------------------------
--- System under test:
----------------------------------------------------------------

local function springStubs()
	return {
		GetGameRulesParam = function(name)
			return name == "inMission"
		end,
		GetGameFrame = function()
			return network.frame, 0
		end,
		GetPlayerInfo = function()
			return "player", true, false
		end,
		GetAIInfo = function()
			return 0, "Enemy", AI_HOST_PLAYER_ID, "CampaignAI"
		end,
		GetUnitTeam = function(unitID)
			return unitTeams[unitID]
		end,
		SendSkirmishAIMessage = function(_, message)
			readAsCampaignAI(message)
		end,
		SendLuaRulesMsg = sendOverNetwork,
		Log = function(_, _, message)
			logged[#logged + 1] = message
		end,
	}
end

---@return Gadget
local function loadCampaignAIHalf(synced)
	local env = MissionSpecEnv.new({
		Spring = springStubs(),
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return synced
			end,
			RemoveGadget = function() end,
			AddSyncAction = function(_, name, action)
				syncActions[name] = action
			end,
			RemoveSyncAction = function(_, name)
				syncActions[name] = nil
			end,
		},
		SendToUnsynced = function(name, ...)
			syncActions[name](name, ...)
		end,
	})
	MissionSpecEnv.include(env, "luarules/gadgets/api_campaign_ai.lua")
	env.gadget:Initialize()
	return env.gadget
end

local function loadMission()
	unitTeams = { [201] = AI_TEAM_ID, [202] = AI_TEAM_ID, [203] = OTHER_TEAM_ID }
	fakeAI = { refusedUnitIDs = {}, sentUnitIDs = {}, squads = {}, received = {} }
	network = { frame = 0, delayFrames = 0, inFlight = {} } -- the server makes frame 0 as the game starts
	syncActions, luaMsgReceivers, logged = {}, {}, {}
	activated, actions = {}, {}

	local env = MissionSpecEnv.new({
		Spring = springStubs(),
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
			RemoveGadget = function() end,
			RemoveCallIn = function() end,
			UpdateCallIn = function() end,
			RegisterLuaMsg = function(_, messageType, onMessage)
				luaMsgReceivers[messageType] = onMessage
			end,
		},
		includes = {
			["luarules/mission_api/action_invoker.lua"] = {
				Invoke = function(actionID)
					actions[actionID]()
				end,
			},
			["luarules/mission_api/statistics.lua"] = {
				Init = function() end,
				Increment = function() end,
				Decrement = function() end,
			},
		},
	})

	GG["MissionAPI"] = {
		Difficulty = 0,
		Objectives = {},
		trackedUnitNames = {},
		trackedUnitIDs = { raiders = { [201] = true, [202] = true, [203] = true } },
	}

	local modules = MissionSpecEnv.registerModules(env)
	modules.AreaTracking = { TrackUnitsInArea = function() end }
	modules.Stages = { GetCurrentStageID = function() end, StageChanged = function() end }
	modules.Tracking = {
		IsUnitNameUntracked = function(unitName)
			return next(GG["MissionAPI"].trackedUnitIDs[unitName] or {}) == nil
		end,
	}
	modules.Camera = MissionSpecEnv.include(env, "luarules/mission_api/camera.lua")
	modules.Cutscenes = { CutsceneChanged = function() end, CutsceneTicked = function() end }
	modules.CameraAreas = MissionSpecEnv.include(env, "luarules/mission_api/camera_areas.lua")
	squads = MissionSpecEnv.include(env, "luarules/mission_api/squads.lua")
	modules.Squads = squads

	syncedHalf = loadCampaignAIHalf(true)
	unsyncedHalf = loadCampaignAIHalf(false)

	local assembleSquad = MissionSpecEnv.include(env, "luarules/mission_api/actions/campaign_ai/assemble_squad.lua")[1]
	setSquadTask = MissionSpecEnv.include(env, "luarules/mission_api/actions/campaign_ai/set_squad_task.lua")[1]
	retreatSquad = MissionSpecEnv.include(env, "luarules/mission_api/actions/campaign_ai/retreat_squad.lua")[1]
	actions.assembleRaiders = function()
		assembleSquad.actionFunction("raiders", AI_TEAM_ID, "raiders")
	end
	actions.runRaiders = function()
		setSquadTask.actionFunction("raiders", "DEFEND", { x = 4150, z = 1500 })
	end
	for _, conditionType in ipairs({ "SquadAssembled", "SquadDisbanded", "SquadRetreated" }) do
		actions[conditionType] = function()
			activated[#activated + 1] = conditionType
		end
	end

	local conditionsLoader = MissionSpecEnv.include(env, "luarules/mission_api/conditions_loader.lua")
	local definitions = conditionsLoader.LoadConditionDefinitions()
	GG["MissionAPI"].ConditionDefinitions = definitions

	local function onRaiders(conditionType)
		return {
			type = definitions.Types[conditionType],
			parameters = { squadName = "raiders" },
			settings = { repeating = true },
			actions = { conditionType },
		}
	end

	GG["MissionAPI"].Triggers = conditionsLoader.ProcessRawTriggers({
		start = { type = definitions.Types.MissionStarted, actions = { "assembleRaiders", "runRaiders" } },
		assembled = onRaiders("SquadAssembled"),
		disbanded = onRaiders("SquadDisbanded"),
		retreated = onRaiders("SquadRetreated"),
		mission = { type = definitions.Types.Event, settings = { repeating = true }, actions = { "mission" } },
	})

	MissionSpecEnv.include(env, "luarules/gadgets/api_missions_triggers.lua")
	triggersGadget = env.gadget ---@as Gadget
	triggersGadget:Initialize()
end

local function startGame(triggersFirst)
	if triggersFirst then
		triggersGadget:GameStart()
		unsyncedHalf:GameStart()
	else
		unsyncedHalf:GameStart()
		triggersGadget:GameStart()
	end
end

---Runs a step as the action of a trigger, so it runs in a round as every mission action does.
local function runMissionAction(step)
	actions.mission = step
	GG["MissionAPI"].ActivateTrigger("mission")
end

local function isAssembled(squadName)
	local _, _, assembled = squads.Get(squadName)
	return assembled
end

describe("mission_api squads assembled from units, against a fake campaign AI and network", function()
	before_each(loadMission)

	after_each(function()
		GG.CampaignAI = nil
	end)

	for _, triggersFirst in ipairs({ true, false }) do
		local order = triggersFirst and "the mission starts before the AI gadget sends its queue"
			or "the AI gadget sends its queue before the mission starts"

		describe("when " .. order, function()
			it("gives the squad its task in the trigger that assembles it, before the AI's signal arrives", function()
				startGame(triggersFirst)

				assert.are.same({ "assemble " .. FIRST_SQUAD_ID, "task " .. FIRST_SQUAD_ID }, fakeAI.received)
				assert.is_true(isAssembled("raiders"))
				assert.are.same({}, activated)
				assert.are.same({}, logged)
			end)

			it("fires SquadAssembled once, before frame 1", function()
				startGame(triggersFirst)
				runFrame()
				assert.are.same({ "SquadAssembled" }, activated)

				runFrames(10)
				assert.are.same({ "SquadAssembled" }, activated)
			end)
		end)
	end

	it("sends the AI only the named units on the squad's team", function()
		startGame(true)
		assert.are.same({ 201, 202 }, fakeAI.sentUnitIDs[FIRST_SQUAD_ID])
	end)

	it("fires SquadAssembled only when the AI's signal arrives, however many frames the network takes", function()
		network.delayFrames = 30
		startGame(true)

		runFrames(30)
		assert.are.same({}, activated)

		runFrame()
		assert.are.same({ "SquadAssembled" }, activated)
	end)

	it("gives the squad a task while the AI's signal is in flight", function()
		network.delayFrames = 30
		startGame(true)
		runFrames(5)

		runMissionAction(function()
			setSquadTask.actionFunction("raiders", "DEFEND", { x = 3000, z = 1500 })
		end)

		assert.are.same(
			{ "assemble " .. FIRST_SQUAD_ID, "task " .. FIRST_SQUAD_ID, "task " .. FIRST_SQUAD_ID },
			fakeAI.received
		)
		assert.are.same({}, logged)
		assert.are.same({}, activated)
	end)

	it("fires SquadDisbanded, and never SquadAssembled, when the AI refuses every unit", function()
		fakeAI.refusedUnitIDs = { [201] = true, [202] = true }
		startGame(true)
		assert.is_true(isAssembled("raiders"))
		assert.are.same({}, fakeAI.received)

		runFrame()
		assert.are.same({ "SquadDisbanded" }, activated)
		assert.is_nil(squads.Get("raiders"))

		runFrames(10)
		assert.are.same({ "SquadDisbanded" }, activated)
	end)

	it("fires SquadAssembled again when the AI reports that the squad has gathered again", function()
		startGame(true)
		runFrame()

		signalFromFakeAI(signals.SQUAD_DISBANDED .. ":" .. FIRST_SQUAD_ID .. ";1")
		runFrame()
		assert.is_false(isAssembled("raiders"))

		signalFromFakeAI(signals.SQUAD_FINISHED .. ":" .. FIRST_SQUAD_ID)
		runFrame()
		assert.are.same({ "SquadAssembled", "SquadDisbanded", "SquadAssembled" }, activated)
		assert.is_true(isAssembled("raiders"))
	end)

	it("fires SquadRetreated when the AI reports that the retreating squad has reached its base", function()
		startGame(true)
		runFrame()

		runMissionAction(function()
			retreatSquad.actionFunction("raiders")
		end)
		runFrames(10)
		assert.are.equal("retreat " .. FIRST_SQUAD_ID, fakeAI.received[#fakeAI.received])
		assert.are.same({ "SquadAssembled" }, activated)

		signalFromFakeAI(signals.SQUAD_RETREATED .. ":" .. FIRST_SQUAD_ID)
		runFrame()
		assert.are.same({ "SquadAssembled", "SquadRetreated" }, activated)
		assert.is_true(isAssembled("raiders"))
		assert.are.same({}, logged)
	end)

	it("fires nothing when a squad that was canceled on its retreat reaches the base", function()
		startGame(true)
		runFrame()

		squads.Cancel("raiders")
		signalFromFakeAI(signals.SQUAD_RETREATED .. ":" .. FIRST_SQUAD_ID)
		runFrame()
		assert.are.same({ "SquadAssembled" }, activated)
	end)
end)
