---@diagnostic disable: undefined-field

local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local MissionSpecEnv = require("mission_api.spec_helper")

local GADGET_PATH = "luarules/gadgets/api_missions_triggers.lua"
local UNITS_OWNED = 7
local OUTPOST = 1
local TURRET = 2

local unitDefs = {
	[OUTPOST] = { id = OUTPOST, name = "outpost", xsize = 2, zsize = 2 },
	[TURRET] = { id = TURRET, name = "turret", metalCost = 500 },
}
local unitDefNames = { outpost = unitDefs[OUTPOST], turret = unitDefs[TURRET] } ---@type table<string, table>
-- Unit types that create another unit in their own UnitCreated, as pve_attachments.lua does.
local attachments = { [OUTPOST] = TURRET } ---@type table<UnitDefID, UnitDefID?>

local gadget ---@type Gadget
local lastUnitID = 0

-- gadgetHandler:UnitCreated, which runs MetaUnitAdded first.
local function createUnit(unitDefName, x, y, z, facing, teamID)
	lastUnitID = lastUnitID + 1
	local unitID = lastUnitID
	local unitDefID = unitDefNames[unitDefName].id
	gadget:MetaUnitAdded(unitID, unitDefID, teamID)
	gadget:UnitCreated(unitID, unitDefID, teamID)
	if attachments[unitDefID] then
		createUnit(unitDefs[attachments[unitDefID]].name, x, y, z, facing, teamID)
	end
	return unitID
end

local env = MissionSpecEnv.new({
	gadget = {},
	gadgetHandler = {
		IsSyncedCode = function()
			return true
		end,
		RemoveCallIn = function() end,
		RemoveGadget = function() end,
	},
	Game = { gameSpeed = 30, squareSize = 8, footprintScale = 2 },
	Spring = {
		GetGameRulesParam = function(name)
			return name == "inMission"
		end,
		GetGameFrame = function()
			return 0
		end,
		GetGroundHeight = function()
			return 0
		end,
		GetHeadingFromFacing = function(facing)
			return ({ [0] = 0, [1] = 16384, [2] = 32767, [3] = -16384 })[facing]
		end,
		GetUnitIsBeingBuilt = function()
			return false
		end,
		CreateUnit = createUnit,
	},
})
env.UnitDefs = unitDefs
env.UnitDefNames = unitDefNames
env.BAR = { Utilities = MissionSpecEnv.include(env, "common/springUtilities/facingFunctions.lua") }

describe("api_missions_triggers loadout names", function()
	local missionApi, loadout ---@type table, table

	local function unitsOwned(unitName, atLeast)
		return {
			type = UNITS_OWNED,
			parameters = { teamName = 0, unitName = unitName },
			atLeast = atLeast,
			settings = { repeating = true },
			actions = {},
		}
	end

	-- The gadget's tryActivate counts each activation on the trigger.
	local function firedTriggerIDs()
		local triggerIDs = {}
		for triggerID, trigger in pairs(missionApi.Triggers) do
			if trigger.repeatCount > 0 then
				triggerIDs[#triggerIDs + 1] = triggerID
			end
		end
		table.sort(triggerIDs)
		return triggerIDs
	end

	before_each(function()
		missionApi = MissionApiBuilder.new()
			:WithConditionDefinitions({
				Types = { UnitsOwned = UNITS_OWNED },
				Kinds = { [UNITS_OWNED] = "metric" },
				Callins = {},
			})
			:WithActionDefinitions({ Functions = {}, Parameters = {} })
			:WithTrigger("oneOutpost", unitsOwned("outpost", 1))
			:WithTrigger("twoOutposts", unitsOwned("outpost", 2))
			:WithModule("SeismicContacts", { UpdateInterval = 15 })
			:WithModule("Camera", { CameraControlChanged = function() end, CameraActionChanged = function() end })
			:WithModule("Cutscenes", { CutsceneChanged = function() end })
			:WithModule("Interface", { PublishAwaitedKinds = function() end })
			:Install(env)

		---@diagnostic disable -- return_overload doesn't work here, emmylua has no idea what our lua builtins are
		local chunk = assert(loadfile(GADGET_PATH))
		setfenv(chunk, env)
		chunk()
		---@diagnostic enable

		gadget = env.gadget ---@as Gadget
		gadget:Initialize()

		loadout = MissionSpecEnv.include(env, "luarules/mission_api/loadout.lua")
	end)

	it("counts a spawned unit under its loadout name, and not a unit created in its call-ins", function()
		loadout.SpawnUnitLoadout({
			{ unitDefName = "outpost", unitName = "outpost", position = { x = 0, z = 0 }, teamName = 0 },
		})

		assert.are.same({ "oneOutpost" }, firedTriggerIDs())
	end)
end)

describe("api_missions_triggers interface events", function()
	local CLICKED, HOTKEY_USED = 8, 9
	local PLAYER_ID, SPECTATOR_ID = 0, 1
	local missionApi, rulesParams, signalsRead ---@type table, table, string[]

	local function waitsFor(conditionType, parameters)
		return {
			type = conditionType,
			parameters = parameters,
			settings = { repeating = true },
			actions = {},
		}
	end

	local function firedTriggerIDs()
		local triggerIDs = {}
		for triggerID, trigger in pairs(missionApi.Triggers) do
			if trigger.repeatCount > 0 then
				triggerIDs[#triggerIDs + 1] = triggerID
			end
		end
		table.sort(triggerIDs)
		return triggerIDs
	end

	local function startMission(triggers)
		-- The condition files read GG['MissionAPI'].Modules at load time.
		MissionApiBuilder.new():Install(env)
		local clicked = MissionSpecEnv.include(env, "luarules/mission_api/conditions/element_clicked.lua")
		local hotkeyUsed = MissionSpecEnv.include(env, "luarules/mission_api/conditions/hotkey_used.lua")

		local builder = MissionApiBuilder.new()
			:WithConditionDefinitions({
				Types = { ElementClicked = CLICKED, HotkeyUsed = HOTKEY_USED },
				Kinds = { [CLICKED] = "event", [HOTKEY_USED] = "event" },
				Callins = {
					ElementClicked = { [CLICKED] = clicked.callins.ElementClicked },
					HotkeyUsed = { [HOTKEY_USED] = hotkeyUsed.callins.HotkeyUsed },
				},
			})
			:WithActionDefinitions({ Functions = {}, Parameters = {} })
			:WithModule("SeismicContacts", { UpdateInterval = 15 })
			:WithModule("Camera", {
				CameraControlChanged = function() end,
				CameraActionChanged = function() end,
				ReadCameraActionEnded = function() end,
			})
			:WithModule("Cutscenes", { CutsceneChanged = function() end })
			:WithModule("Interface", MissionSpecEnv.include(env, "luarules/mission_api/interface.lua"))
			:WithModule("AiSignals", MissionSpecEnv.include(env, "luarules/mission_api/ai_signals.lua"))
		for triggerID, trigger in pairs(triggers) do
			builder:WithTrigger(triggerID, trigger)
		end
		missionApi = builder:Install(env)

		---@diagnostic disable -- as above
		local chunk = assert(loadfile(GADGET_PATH))
		setfenv(chunk, env)
		chunk()
		---@diagnostic enable

		gadget = env.gadget ---@as Gadget
		gadget:Initialize()
	end

	before_each(function()
		rulesParams, signalsRead = {}, {}
		env.Spring.SetGameRulesParam = function(name, value)
			rulesParams[name] = value
		end
		env.Spring.GetPlayerInfo = function(playerID)
			return "player", true, playerID == SPECTATOR_ID
		end
		GG.CampaignAI = {
			ReadSignal = function(message)
				signalsRead[#signalsRead + 1] = message
			end,
		}
	end)

	after_each(function()
		GG.CampaignAI = nil
	end)

	it("names the kinds of interface event its triggers wait for", function()
		startMission({ click = waitsFor(CLICKED, { elementID = "buildmenu.unit.armmex" }) })
		assert.are.equal("click", rulesParams.missionInterfaceEvents)
	end)

	it("names both kinds for a mission that waits for clicks and hotkeys", function()
		startMission({
			click = waitsFor(CLICKED, { elementID = "buildmenu.unit.armmex" }),
			hotkey = waitsFor(HOTKEY_USED, { action = "attack" }),
		})
		local namedKinds = {}
		for kind in rulesParams.missionInterfaceEvents:gmatch("[^,]+") do
			namedKinds[kind] = true
		end
		assert.are.same({ click = true, hotkey = true }, namedKinds)
	end)

	it("names no kind for a mission that waits for no interface event", function()
		startMission({})
		assert.is_nil(rulesParams.missionInterfaceEvents)
	end)

	it("fires the trigger whose element a player clicked", function()
		startMission({
			mex = waitsFor(CLICKED, { elementID = "buildmenu.unit.armmex" }),
			solar = waitsFor(CLICKED, { elementID = "buildmenu.unit.armsolar" }),
		})
		assert.is_true(gadget:RecvLuaMsg("MissionInterfaceEvent:click:buildmenu.unit.armmex", PLAYER_ID))
		assert.are.same({ "mex" }, firedTriggerIDs())
	end)

	it("fires the trigger whose action a player used the hotkey of", function()
		startMission({
			group = waitsFor(HOTKEY_USED, { action = "group set 1" }),
			attack = waitsFor(HOTKEY_USED, { action = "attack" }),
		})
		assert.is_true(gadget:RecvLuaMsg("MissionInterfaceEvent:hotkey:group set 1", PLAYER_ID))
		assert.are.same({ "group" }, firedTriggerIDs())
	end)

	it("keeps a click from firing a hotkey trigger of the same name", function()
		startMission({ attack = waitsFor(HOTKEY_USED, { action = "attack" }) })
		gadget:RecvLuaMsg("MissionInterfaceEvent:click:attack", PLAYER_ID)
		assert.are.same({}, firedTriggerIDs())
	end)

	it("fires nothing for a spectator's event", function()
		startMission({ mex = waitsFor(CLICKED, { elementID = "buildmenu.unit.armmex" }) })
		gadget:RecvLuaMsg("MissionInterfaceEvent:click:buildmenu.unit.armmex", SPECTATOR_ID)
		assert.are.same({}, firedTriggerIDs())
	end)

	it("leaves every other message to the campaign AI's signals", function()
		startMission({ mex = waitsFor(CLICKED, { elementID = "buildmenu.unit.armmex" }) })
		gadget:RecvLuaMsg("CampaignAISignal:1:201:3", PLAYER_ID)
		assert.are.same({ "CampaignAISignal:1:201:3" }, signalsRead)
		assert.are.same({}, firedTriggerIDs())
	end)
end)

describe("api_missions_triggers area tracking", function()
	local UNIT_ENTERED = 14
	local missionApi ---@type table
	local onUnitsEnteredByArea ---@type table<table, fun(unitIDs: integer[], key: table)>

	before_each(function()
		-- The condition files read GG['MissionAPI'].Modules at load time.
		MissionApiBuilder.new():Install(env)
		local unitEntered = MissionSpecEnv.include(env, "luarules/mission_api/conditions/unit_entered_location.lua")

		onUnitsEnteredByArea = {}
		missionApi = MissionApiBuilder.new()
			:WithConditionDefinitions({
				Types = { UnitEnteredLocation = UNIT_ENTERED },
				Kinds = { [UNIT_ENTERED] = "event" },
				Callins = { UnitsEnteredArea = { [UNIT_ENTERED] = unitEntered.callins.UnitsEnteredArea } },
			})
			:WithActionDefinitions({ Functions = {}, Parameters = {} })
			:WithModule("SeismicContacts", { UpdateInterval = 15 })
			:WithModule("Camera", { CameraControlChanged = function() end, CameraActionChanged = function() end })
			:WithModule("Cutscenes", { CutsceneChanged = function() end })
			:WithModule("Interface", { PublishAwaitedKinds = function() end })
			:WithModule("AreaTracking", {
				GetCurrentAreaKey = function()
					return "area"
				end,
				TrackUnitsInArea = function(area, teamName, key, onUnitsEntered)
					onUnitsEnteredByArea[area] = function(unitIDs)
						onUnitsEntered(unitIDs, key)
					end
				end,
			})
			:WithModule("UnitQuery", {
				IsUnitMatch = function()
					return true
				end,
				IsUnitIncluded = function()
					return true
				end,
			})
			:WithTrigger("arrived", {
				type = UNIT_ENTERED,
				parameters = { area = { x = 0, z = 0, radius = 100 }, includeUnit = { teamName = 0 } },
				actions = {},
			})
			:Install(env)

		---@diagnostic disable -- as above
		local chunk = assert(loadfile(GADGET_PATH))
		setfenv(chunk, env)
		chunk()
		---@diagnostic enable

		gadget = env.gadget ---@as Gadget
		gadget:Initialize()
	end)

	it("activates the trigger of the area a unit entered", function()
		local area = missionApi.Triggers.arrived.condition.parameters.area

		onUnitsEnteredByArea[area]({ 100 })

		assert.are.equal(1, missionApi.Triggers.arrived.repeatCount)
	end)
end)

describe("api_missions_triggers campaign AI signals", function()
	local BASE_PLAN_FINISHED_CONDITION = 14
	local BASE_PLAN_FINISHED_SIGNAL, UNKNOWN_SIGNAL = 101, 999
	local AI_HOST_PLAYER_ID, TEAM_ID = 2, 3
	local missionApi, basePlans, logged ---@type table, table, string[]

	local function activatedTriggerIDs()
		local triggerIDs = {}
		for triggerID, trigger in pairs(missionApi.Triggers) do
			if trigger.repeatCount > 0 then
				triggerIDs[#triggerIDs + 1] = triggerID
			end
		end
		table.sort(triggerIDs)
		return triggerIDs
	end

	local function startMission(basePlanNames)
		-- The condition files read GG['MissionAPI'].Modules at load time.
		MissionApiBuilder.new():Install(env)
		local basePlanFinished = MissionSpecEnv.include(env, "luarules/mission_api/conditions/base_plan_finished.lua")
		basePlans = MissionSpecEnv.include(env, "luarules/mission_api/base_plans.lua")

		local builder = MissionApiBuilder.new()
			:WithConditionDefinitions({
				Types = { BasePlanFinished = BASE_PLAN_FINISHED_CONDITION },
				Kinds = { [BASE_PLAN_FINISHED_CONDITION] = "event" },
				Callins = {
					BasePlanFinished = { [BASE_PLAN_FINISHED_CONDITION] = basePlanFinished.callins.BasePlanFinished },
				},
			})
			:WithActionDefinitions({ Functions = {}, Parameters = {} })
			:WithModule("SeismicContacts", { UpdateInterval = 15 })
			:WithModule("Camera", {
				CameraControlChanged = function() end,
				CameraActionChanged = function() end,
				ReadCameraActionEnded = function() end,
			})
			:WithModule("Cutscenes", { CutsceneChanged = function() end })
			:WithModule("Interface", MissionSpecEnv.include(env, "luarules/mission_api/interface.lua"))
			:WithModule("BasePlans", basePlans)
			:WithModule("AiSignals", MissionSpecEnv.include(env, "luarules/mission_api/ai_signals.lua"))
		for _, basePlanName in ipairs(basePlanNames) do
			builder:WithTrigger(basePlanName, {
				type = BASE_PLAN_FINISHED_CONDITION,
				parameters = { basePlanName = basePlanName },
				settings = { repeating = true },
				actions = {},
			})
		end
		missionApi = builder:Install(env)

		---@diagnostic disable -- as above
		local chunk = assert(loadfile(GADGET_PATH))
		setfenv(chunk, env)
		chunk()
		---@diagnostic enable

		gadget = env.gadget ---@as Gadget
		gadget:Initialize()
	end

	local function receiveSignal(signal, id)
		GG.CampaignAI = {
			ReadSignal = function()
				return TEAM_ID, signal, id
			end,
		}
		return gadget:RecvLuaMsg("CampaignAISignal", AI_HOST_PLAYER_ID)
	end

	before_each(function()
		logged = {}
		env.Spring.Log = function(_, _, message)
			logged[#logged + 1] = message
		end
	end)

	after_each(function()
		GG.CampaignAI = nil
	end)

	it("activates the trigger of the base plan that the AI finished", function()
		startMission({ "north", "south" })
		basePlans.GetOrStart("north", TEAM_ID)
		local basePlanID = basePlans.GetOrStart("south", TEAM_ID)
		assert.is_true(receiveSignal(BASE_PLAN_FINISHED_SIGNAL, basePlanID))
		assert.are.same({ "south" }, activatedTriggerIDs())
	end)

	it("drops a canceled base plan's signal without a warning", function()
		startMission({ "north" })
		local basePlanID = basePlans.GetOrStart("north", TEAM_ID)
		basePlans.Cancel("north")
		receiveSignal(BASE_PLAN_FINISHED_SIGNAL, basePlanID)
		assert.are.same({}, activatedTriggerIDs())
		assert.are.same({}, logged)
	end)

	it("warns once about a signal it does not know", function()
		startMission({})
		receiveSignal(UNKNOWN_SIGNAL, 1)
		receiveSignal(UNKNOWN_SIGNAL, 2)
		assert.are.same({ "[Mission API] Unknown campaign AI signal: " .. UNKNOWN_SIGNAL }, logged)
	end)

	it("leaves a message that is not a signal to other gadgets", function()
		startMission({})
		GG.CampaignAI = {
			ReadSignal = function() end,
		}
		assert.is_nil(gadget:RecvLuaMsg("someOtherMessage", AI_HOST_PLAYER_ID))
	end)
end)

describe("api_missions_triggers event system", function()
	-- TEAM_DIED is an event that activates on TeamDied for its teamID; ATTEMPT is the same, and records the outcome.
	-- DIED_TEAM_ID is a metric whose value is the ID of the team that died last.
	local TEAM_DIED, ATTEMPT, VARIABLE_VALUE, DIED_TEAM_ID = 10, 11, 12, 13
	local missionApi, events, outcomes, logged ---@type table, string[], boolean[], string[]

	local function onTeamDied(condition, context, teamID)
		if condition.parameters.teamID == teamID then
			events[#events + 1] = "received " .. teamID
			context.ActivateTrigger(condition)
		end
	end

	local function onAttemptTeamDied(condition, context, teamID)
		if condition.parameters.teamID == teamID then
			events[#events + 1] = "received " .. teamID
			context.ActivateTrigger(condition, function(_, _, activated)
				events[#events + 1] = "tried " .. teamID
				outcomes[#outcomes + 1] = activated
			end)
		end
	end

	local function onDiedTeamID(condition, context, teamID)
		context.EvaluateMetric(condition, teamID)
	end

	local function endFrame()
		gadget:GameFramePost(1)
	end

	local function teamDied(teamID)
		gadget:TeamDied(teamID)
		endFrame()
	end

	local function writeVariable(key, value)
		missionApi.Modules.Variables.Set(key, value)
		endFrame()
	end

	local function activationCount(triggerID)
		return missionApi.Triggers[triggerID].repeatCount
	end

	--- Loads the triggers from their mission form, as api_missions.lua does, and starts the gadget.
	local function startMission(rawTriggers, rawActions, variables, addStages)
		-- The condition files read GG['MissionAPI'].Modules at load time.
		MissionApiBuilder.new():Install(env)
		local variableValue = MissionSpecEnv.include(env, "luarules/mission_api/conditions/variable_value.lua")
		local enableTrigger = MissionSpecEnv.include(env, "luarules/mission_api/actions/misc/enable_trigger.lua")[1]
		-- Loaded into env, so the errors it logs reach env.Spring.Log.
		local scheduler = MissionSpecEnv.include(env, "luarules/mission_api/scheduler.lua")

		local builder = MissionApiBuilder.new()
			:WithConditionDefinitions({
				Types = {
					TeamDied = TEAM_DIED,
					Attempt = ATTEMPT,
					VariableValue = VARIABLE_VALUE,
					DiedTeamID = DIED_TEAM_ID,
				},
				Kinds = {
					[TEAM_DIED] = "event",
					[ATTEMPT] = "event",
					[VARIABLE_VALUE] = "metric",
					[DIED_TEAM_ID] = "metric",
				},
				Parameters = {},
				Callins = {
					TeamDied = {
						[TEAM_DIED] = onTeamDied,
						[ATTEMPT] = onAttemptTeamDied,
						[DIED_TEAM_ID] = onDiedTeamID,
					},
					VariablesInitialized = { [VARIABLE_VALUE] = variableValue.callins.VariablesInitialized },
					VariableWritten = { [VARIABLE_VALUE] = variableValue.callins.VariableWritten },
				},
			})
			:WithActionDefinitions({
				Functions = {
					Log = function(label)
						events[#events + 1] = "ran " .. label
					end,
					KillTeam = function(teamID)
						gadget:TeamDied(teamID)
					end,
					WriteVariable = function(key, value)
						missionApi.Modules.Variables.Set(key, value)
					end,
					ChangeStage = function(stageID)
						missionApi.Modules.Stages.ChangeStage(stageID)
					end,
					SetTriggerActive = function(triggerID, active)
						missionApi.Triggers[triggerID].settings.active = active
					end,
					EnableTrigger = enableTrigger.actionFunction,
					CompleteObjective = function(objectiveID)
						missionApi.Modules.Objectives.CompleteObjective(objectiveID)
					end,
					FailObjective = function(objectiveID)
						missionApi.Modules.Objectives.FailObjective(objectiveID)
					end,
					UpdateObjective = function(objectiveID)
						missionApi.Modules.Objectives.UpdateObjective(objectiveID)
					end,
					Fail = function()
						error("action failed")
					end,
				},
				Parameters = {
					Log = { { name = "label" } },
					KillTeam = { { name = "teamID" } },
					WriteVariable = { { name = "key" }, { name = "value" } },
					ChangeStage = { { name = "stageID" } },
					SetTriggerActive = { { name = "triggerID" }, { name = "active" } },
					EnableTrigger = enableTrigger.parameters,
					CompleteObjective = { { name = "objectiveID" } },
					FailObjective = { { name = "objectiveID" } },
					UpdateObjective = { { name = "objectiveID" } },
					Fail = {},
				},
			})
			:WithModule("Scheduler", scheduler)
			:WithModule("SeismicContacts", { UpdateInterval = 15 })
			:WithModule("Camera", { CameraControlChanged = function() end, CameraActionChanged = function() end })
			:WithModule("Cutscenes", { CutsceneChanged = function() end })
			:WithModule("Interface", { PublishAwaitedKinds = function() end })
		for triggerID, rawTrigger in pairs(rawTriggers) do
			builder:WithTrigger(triggerID, rawTrigger)
		end
		for actionID, action in pairs(rawActions or {}) do
			builder:WithAction(actionID, action)
		end
		if addStages then
			addStages(builder)
		end
		missionApi = builder:Install(env)
		missionApi.Variables = variables or {}

		---@diagnostic disable -- as above
		local chunk = assert(loadfile(GADGET_PATH))
		setfenv(chunk, env)
		chunk()
		---@diagnostic enable

		gadget = env.gadget ---@as Gadget
		gadget:Initialize()
		gadget:GameStart()
	end

	local function log(label)
		return { type = "Log", parameters = { label = label } }
	end

	local function killTeam(teamID)
		return { type = "KillTeam", parameters = { teamID = teamID } }
	end

	local function write(key, value)
		return { type = "WriteVariable", parameters = { key = key, value = value } }
	end

	local function changeStage(stageID)
		return { type = "ChangeStage", parameters = { stageID = stageID } }
	end

	local function whenTeamDies(teamID, settings, actions)
		return { type = TEAM_DIED, parameters = { teamID = teamID }, settings = settings, actions = actions or {} }
	end

	before_each(function()
		events, outcomes, logged = {}, {}, {}
		env.Spring.Log = function(_, _, message)
			logged[#logged + 1] = message
		end
	end)

	describe("dispatch", function()
		it("gives the callin to every condition before any trigger's actions run", function()
			startMission({
				first = { type = TEAM_DIED, parameters = { teamID = 1 }, actions = { "logFirst" } },
				second = { type = TEAM_DIED, parameters = { teamID = 1 }, actions = { "logSecond" } },
			}, { logFirst = log("first"), logSecond = log("second") })

			teamDied(1)

			assert.are.same({ "received 1", "received 1" }, { events[1], events[2] })
			table.sort(events)
			assert.are.same({ "ran first", "ran second", "received 1", "received 1" }, events)
		end)

		it("gives the callin to every condition first when a condition needs its activation's outcome", function()
			startMission({
				first = { type = ATTEMPT, parameters = { teamID = 1 }, actions = { "logFirst" } },
				second = { type = ATTEMPT, parameters = { teamID = 1 }, actions = { "logSecond" } },
			}, { logFirst = log("first"), logSecond = log("second") })

			teamDied(1)

			assert.are.same({ "received 1", "received 1" }, { events[1], events[2] })
			assert.are.same({ true, true }, outcomes)
		end)

		it("activates a trigger that another trigger's actions reach, within the same callin", function()
			startMission({
				first = { type = TEAM_DIED, parameters = { teamID = 1 }, actions = { "killTeam2" } },
				second = { type = TEAM_DIED, parameters = { teamID = 2 }, actions = {} },
			}, { killTeam2 = killTeam(2) })

			teamDied(1)

			assert.are.equal(1, activationCount("second"))
		end)

		it("ends a cycle of triggers that activate each other with an error, and goes on afterward", function()
			startMission({
				ping = {
					type = TEAM_DIED,
					parameters = { teamID = 1 },
					settings = { repeating = true },
					actions = { "killTeam2" },
				},
				pong = {
					type = TEAM_DIED,
					parameters = { teamID = 2 },
					settings = { repeating = true },
					actions = { "killTeam1" },
				},
				later = { type = TEAM_DIED, parameters = { teamID = 3 }, actions = {} },
			}, { killTeam1 = killTeam(1), killTeam2 = killTeam(2) })

			teamDied(1)

			assert.is_true(activationCount("ping") > 1)
			assert.are.equal(1, #logged)
			assert.matches("Triggers activated each other", logged[1])

			teamDied(3)

			assert.are.equal(1, activationCount("later"))
		end)
	end)

	describe("events", function()
		it("activates a trigger that does not repeat once", function()
			startMission({ once = { type = TEAM_DIED, parameters = { teamID = 1 }, actions = {} } })

			teamDied(1)
			teamDied(1)
			teamDied(1)

			assert.are.equal(1, activationCount("once"))
		end)

		it("activates a repeating trigger on every count-th occurrence", function()
			startMission({
				everySecond = {
					type = TEAM_DIED,
					parameters = { teamID = 1 },
					count = 2,
					settings = { repeating = true },
					actions = {},
				},
			})

			for _ = 1, 5 do
				teamDied(1)
			end

			assert.are.equal(2, activationCount("everySecond"))
		end)

		it("tells the condition whether its activation succeeded", function()
			startMission({
				second = { type = ATTEMPT, parameters = { teamID = 1 }, count = 2, actions = {} },
			})

			teamDied(1)
			teamDied(1)
			teamDied(1)

			assert.are.same({ false, true, false }, outcomes)
		end)

		it("does not activate an inactive trigger", function()
			startMission({
				inactive = {
					type = TEAM_DIED,
					parameters = { teamID = 1 },
					settings = { active = false },
					actions = {},
				},
			})

			teamDied(1)

			assert.are.equal(0, activationCount("inactive"))
		end)

		it("does not activate a trigger for an event that occurred in an earlier stage", function()
			startMission({ inSecond = whenTeamDies(1, { stages = { "second" } }) }, {}, {}, function(builder)
				builder
					:WithModule("Stages", MissionSpecEnv.include(env, "luarules/mission_api/stages.lua"))
					:WithStage("first", { objectives = {} })
					:WithStage("second", { objectives = {} })
					:WithCurrentStage("first")
			end)

			teamDied(1)
			missionApi.Modules.Stages.ChangeStage("second")
			endFrame()
			assert.are.equal(0, activationCount("inSecond"))

			teamDied(1)
			assert.are.equal(1, activationCount("inSecond"))
		end)
	end)

	describe("frames", function()
		local function startGatedMission()
			startMission({
				gate = { type = TEAM_DIED, parameters = { teamID = 1 }, actions = {} },
				gated = {
					type = TEAM_DIED,
					parameters = { teamID = 2 },
					settings = { prerequisites = { "gate" } },
					actions = {},
				},
			})
		end

		it("activate triggers when they end, with the prerequisites that their events meet", function()
			startGatedMission()
			gadget:TeamDied(1)
			gadget:TeamDied(2)
			assert.are.equal(0, activationCount("gate"))

			endFrame()
			assert.are.equal(1, activationCount("gate"))
			assert.are.equal(1, activationCount("gated"))
		end)
	end)

	describe("activations", function()
		local NAME_COUNT = 20

		local function setTriggerActive(triggerID, active)
			return { type = "SetTriggerActive", parameters = { triggerID = triggerID, active = active } }
		end

		--- Repeats a test with other trigger names, because the names determine which trigger the callin reaches first.
		local function inBothOrders(startAndCheck)
			local reachedFirst = {}
			for i = 1, NAME_COUNT do
				local acting, affected = "acting" .. i, "affected" .. i
				startAndCheck(acting, affected)
				reachedFirst[next(missionApi.Triggers) == acting] = true
			end
			assert.are.same({ [true] = true, [false] = true }, reachedFirst)
		end

		it("activates a trigger whose stage another trigger leaves in the same round", function()
			inBothOrders(function(acting, affected)
				startMission({
					[acting] = whenTeamDies(1, { stages = { "first" } }, { "leave" }),
					[affected] = whenTeamDies(1, { stages = { "first" } }),
				}, { leave = changeStage("second") }, {}, function(builder)
					builder:WithCurrentStage("first")
				end)

				teamDied(1)

				assert.are.equal("second", missionApi.CurrentStageID)
				assert.are.equal(1, activationCount(affected))
			end)
		end)

		it("activates a trigger on the callin after its prerequisite's, not on the same one", function()
			inBothOrders(function(acting, affected)
				startMission({
					[acting] = whenTeamDies(1),
					[affected] = whenTeamDies(1, { prerequisites = { acting } }),
				})

				teamDied(1)
				assert.are.equal(1, activationCount(acting))
				assert.are.equal(0, activationCount(affected))

				teamDied(1)
				assert.are.equal(1, activationCount(affected))
			end)
		end)

		it("activates a trigger that another trigger disables in the same round", function()
			inBothOrders(function(acting, affected)
				startMission({
					[acting] = whenTeamDies(1, nil, { "disable" }),
					[affected] = whenTeamDies(1),
				}, { disable = setTriggerActive(affected, false) })

				teamDied(1)

				assert.are.equal(1, activationCount(affected))
			end)
		end)

		it("does not activate a trigger that another trigger enables in the same round", function()
			inBothOrders(function(acting, affected)
				startMission({
					[acting] = whenTeamDies(1, nil, { "enable" }),
					[affected] = whenTeamDies(1, { active = false }),
				}, { enable = setTriggerActive(affected, true) })

				teamDied(1)

				assert.are.equal(0, activationCount(affected))
			end)
		end)

		it("counts each activation of a round against the trigger's repeats", function()
			startMission({
				killThrice = whenTeamDies(1, nil, { "killTeam2", "killTeam2", "killTeam2" }),
				once = whenTeamDies(2),
				repeatsOnce = whenTeamDies(2, { repeating = true, maxRepeats = 1 }),
			}, { killTeam2 = killTeam(2) })

			teamDied(1)

			assert.are.equal(1, activationCount("once"))
			assert.are.equal(2, activationCount("repeatsOnce"))
		end)

		it("completes an objective whose stage another trigger leaves, and keeps that trigger's stage", function()
			local stageAfter = {}
			for i = 1, NAME_COUNT do
				startMission(
					{ ["leave" .. i] = whenTeamDies(1, nil, { "leave" }) },
					{ leave = changeStage("second") },
					{},
					function(builder)
						builder
							:WithModule("Stages", MissionSpecEnv.include(env, "luarules/mission_api/stages.lua"))
							:WithModule(
								"Objectives",
								MissionSpecEnv.include(env, "luarules/mission_api/objectives.lua")
							)
							:WithStage("first", { objectives = { "survive" } })
							:WithStage("second", { objectives = {} })
							:WithStage("third", { objectives = {} })
							:WithCurrentStage("first")
							:WithObjective("survive", { active = true, completed = false, nextStage = "third" })
							:WithObjectiveTrigger("survive", {
								type = TEAM_DIED,
								parameters = { teamID = 1 },
								onActivate = function()
									missionApi.Modules.Objectives.CompleteObjective("survive")
								end,
							})
					end
				)

				teamDied(1)

				assert.is_true(missionApi.Objectives.survive.completed)
				stageAfter[missionApi.CurrentStageID] = true
			end
			assert.are.same({ second = true }, stageAfter)
		end)

		it("tells the condition the outcome before the trigger's actions run", function()
			startMission(
				{ attempt = { type = ATTEMPT, parameters = { teamID = 1 }, actions = { "log" } } },
				{ log = log("attempt") }
			)

			teamDied(1)

			assert.are.same({ "received 1", "tried 1", "ran attempt" }, events)
		end)
	end)

	describe("metrics", function()
		local function variableAtLeast(key, atLeast, settings, actions)
			return {
				type = VARIABLE_VALUE,
				parameters = { key = key },
				atLeast = atLeast,
				settings = settings,
				actions = actions or {},
			}
		end

		it("reads only the value a variable has when the actions that write it are done", function()
			startMission({
				writeTwice = { type = TEAM_DIED, parameters = { teamID = 1 }, actions = { "writeInRange", "writeOut" } },
				positive = variableAtLeast("x", 1),
			}, { writeInRange = write("x", 5), writeOut = write("x", 0) }, { x = 0 })

			teamDied(1)

			assert.are.equal(0, activationCount("positive"))
		end)

		it("activates a metric its prerequisite blocked when the prerequisite activates", function()
			startMission({
				gate = { type = TEAM_DIED, parameters = { teamID = 1 }, actions = {} },
				positive = variableAtLeast("x", 1, { prerequisites = { "gate" } }),
			}, {}, { x = 5 })

			assert.are.equal(0, activationCount("positive"))

			teamDied(1)

			assert.are.equal(1, activationCount("positive"))
		end)

		it("activates a blocked metric before its prerequisite's actions move the value out of range", function()
			startMission({
				gate = { type = TEAM_DIED, parameters = { teamID = 1 }, actions = { "writeOut" } },
				positive = variableAtLeast("x", 1, { prerequisites = { "gate" } }),
			}, { writeOut = write("x", 0) }, { x = 5 })

			teamDied(1)

			assert.are.equal(1, activationCount("positive"))
		end)

		it("does not compare a blocked metric again when a trigger repeats", function()
			startMission({
				gate = whenTeamDies(1, { repeating = true }),
				positive = variableAtLeast("x", 1, { prerequisites = { "neverMet" } }),
				neverMet = whenTeamDies(2),
			}, {}, { x = 5 })
			local scheduler = missionApi.Modules.Scheduler
			local deferActivationOncePerRound, comparisonCount = scheduler.DeferActivationOncePerRound, 0
			scheduler.DeferActivationOncePerRound = function(...)
				comparisonCount = comparisonCount + 1
				deferActivationOncePerRound(...)
			end

			teamDied(1)
			teamDied(1)
			teamDied(1)

			assert.are.equal(3, activationCount("gate"))
			assert.are.equal(1, comparisonCount)
		end)

		it("activates a metric in range when a trigger that has already activated enables it", function()
			startMission({
				enabling = whenTeamDies(1, { repeating = true }, { "enable" }),
				positive = variableAtLeast("x", 1, { active = false }),
			}, { enable = { type = "EnableTrigger", parameters = { triggerID = "positive" } } }, { x = 0 })
			teamDied(1)
			missionApi.Triggers.positive.settings.active = false
			writeVariable("x", 5)
			assert.are.equal(0, activationCount("positive"))

			teamDied(1)

			assert.are.equal(1, activationCount("positive"))
		end)

		describe("blocked by their stage", function()
			local LIVING_TEAM_ID = 99

			local function startInFirstStage(mission)
				startMission(mission.triggers, mission.actions, mission.variables, function(builder)
					local loader = MissionSpecEnv.include(env, "luarules/mission_api/objectives_loader.lua")
					local objectiveTriggers = {} ---@type table<string, table>
					loader.ProcessRawObjectives(mission.objectives, objectiveTriggers, {}, mission.stages)
					for objectiveID, objective in pairs(mission.objectives) do
						builder:WithObjective(objectiveID, objective)
						local objectiveTrigger = objectiveTriggers[loader.ObjectiveTriggerPrefix .. objectiveID]
						if objectiveTrigger then
							builder:WithObjectiveTrigger(objectiveID, objectiveTrigger)
						end
					end
					for stageID, stage in pairs(mission.stages) do
						builder:WithStage(stageID, stage)
					end
					builder
						:WithCurrentStage("first")
						:WithModule("Stages", MissionSpecEnv.include(env, "luarules/mission_api/stages.lua"))
						:WithModule("Objectives", MissionSpecEnv.include(env, "luarules/mission_api/objectives.lua"))
				end)
				missionApi.Modules.Stages.ActivateStage("first")
			end

			local function startInFirstStageUntilTeamDies(teamID, triggers, actions, variables)
				startInFirstStage({
					triggers = triggers,
					actions = actions,
					variables = variables,
					objectives = {
						teamDies = { type = TEAM_DIED, parameters = { teamID = teamID }, nextStage = "second" },
					},
					stages = { first = { objectives = { "teamDies" } }, second = { objectives = {} } },
				})
			end

			local stageChangesOnTeam2Death = {
				["a ChangeStage action"] = function()
					return {
						triggers = { changesStage = whenTeamDies(2, nil, { "changeStage" }) },
						objectives = {},
					}
				end,
				["an objective whose event occurred"] = function()
					return {
						triggers = {},
						objectives = {
							goal = { type = TEAM_DIED, parameters = { teamID = 2 }, nextStage = "second" },
						},
					}
				end,
				["an objective whose metric came into range"] = function()
					return {
						triggers = { writesY = whenTeamDies(2, nil, { "writeY" }) },
						objectives = {
							goal = {
								type = VARIABLE_VALUE,
								parameters = { key = "y" },
								atLeast = 1,
								nextStage = "second",
							},
						},
					}
				end,
				["a CompleteObjective action"] = function()
					return {
						triggers = { completes = whenTeamDies(2, nil, { "completeGoal" }) },
						objectives = { goal = { nextStage = "second" } },
					}
				end,
				["a FailObjective action"] = function()
					return {
						triggers = { fails = whenTeamDies(2, nil, { "failGoal" }) },
						objectives = { goal = { nextStage = "second" } },
					}
				end,
				["an UpdateObjective action that reaches the target"] = function()
					return {
						triggers = { updates = whenTeamDies(2, nil, { "updateGoal" }) },
						objectives = { goal = { count = 1, nextStage = "second" } },
					}
				end,
				["an objective whose onCompleted trigger activates"] = function()
					return {
						triggers = { completed = whenTeamDies(LIVING_TEAM_ID) },
						objectives = {
							goal = {
								type = TEAM_DIED,
								parameters = { teamID = 2 },
								onCompleted = "completed",
								nextStage = "second",
							},
						},
					}
				end,
				["the onCompleted trigger's ChangeStage action"] = function()
					return {
						triggers = { completed = whenTeamDies(LIVING_TEAM_ID, nil, { "changeStage" }) },
						objectives = {
							goal = { type = TEAM_DIED, parameters = { teamID = 2 }, onCompleted = "completed" },
						},
					}
				end,
				["the last of two objectives with the same next stage"] = function()
					return {
						triggers = {},
						objectives = {
							goal = { type = TEAM_DIED, parameters = { teamID = 2 }, nextStage = "second" },
							otherGoal = { type = TEAM_DIED, parameters = { teamID = 2 }, nextStage = "second" },
						},
					}
				end,
			}

			local function startBeforeStageChange(createStageChange)
				local mission = createStageChange()
				mission.triggers.inSecond = variableAtLeast("x", 1, { stages = { "second" } })
				mission.triggers.killsTeam2 = whenTeamDies(1, nil, { "killTeam2" })
				mission.actions = {
					killTeam2 = killTeam(2),
					changeStage = changeStage("second"),
					completeGoal = { type = "CompleteObjective", parameters = { objectiveID = "goal" } },
					failGoal = { type = "FailObjective", parameters = { objectiveID = "goal" } },
					updateGoal = { type = "UpdateObjective", parameters = { objectiveID = "goal" } },
					writeY = write("y", 1),
				}
				mission.variables = { x = 5, y = 0 }
				local objectiveIDs = {}
				for objectiveID in pairs(mission.objectives) do
					objectiveIDs[#objectiveIDs + 1] = objectiveID
				end
				mission.stages = { first = { objectives = objectiveIDs }, second = { objectives = {} } }
				startInFirstStage(mission)
			end

			for description, createStageChange in pairs(stageChangesOnTeam2Death) do
				it("activate when " .. description .. " changes the stage", function()
					startBeforeStageChange(createStageChange)
					assert.are.equal(0, activationCount("inSecond"))

					teamDied(2)

					assert.are.equal("second", missionApi.CurrentStageID)
					assert.are.equal(1, activationCount("inSecond"))
					assert.are.same({}, logged)
				end)

				it("activate when " .. description .. " changes the stage after an action kills team 2", function()
					startBeforeStageChange(createStageChange)
					assert.are.equal(0, activationCount("inSecond"))

					teamDied(1)

					assert.are.equal("second", missionApi.CurrentStageID)
					assert.are.equal(1, activationCount("inSecond"))
					assert.are.same({}, logged)
				end)
			end

			it("activate when the stage changes outside an event", function()
				startInFirstStage({
					triggers = { inSecond = variableAtLeast("x", 1, { stages = { "second" } }) },
					actions = {},
					variables = { x = 5 },
					objectives = {},
					stages = { first = { objectives = {} }, second = { objectives = {} } },
				})

				missionApi.Modules.Stages.ChangeStage("second")
				endFrame()

				assert.are.equal(1, activationCount("inSecond"))
			end)

			it("activate when a chain of objectives changes the stage twice in one event", function()
				startInFirstStage({
					triggers = { inThird = variableAtLeast("x", 1, { stages = { "third" } }) },
					actions = {},
					variables = { x = 5 },
					objectives = {
						team2Dies = { type = TEAM_DIED, parameters = { teamID = 2 }, nextStage = "second" },
						xInRange = {
							type = VARIABLE_VALUE,
							parameters = { key = "x" },
							atLeast = 1,
							nextStage = "third",
						},
					},
					stages = {
						first = { objectives = { "team2Dies" } },
						second = { objectives = { "xInRange" } },
						third = { objectives = {} },
					},
				})

				teamDied(2)

				assert.are.equal("third", missionApi.CurrentStageID)
				assert.are.equal(1, activationCount("inThird"))
			end)

			it("all activate when the stage changes", function()
				local BLOCKED_COUNT = 12
				local triggers, variables = {}, {}
				for i = 1, BLOCKED_COUNT do
					triggers["blocked" .. i] = variableAtLeast("x" .. i, 1, { stages = { "second" } })
					variables["x" .. i] = 0
				end
				startInFirstStageUntilTeamDies(2, triggers, {}, variables)
				for i = BLOCKED_COUNT, 1, -1 do
					writeVariable("x" .. i, 5)
				end

				teamDied(2)

				for i = 1, BLOCKED_COUNT do
					assert.are.equal(1, activationCount("blocked" .. i))
				end
			end)

			it("activate once per change into range when they repeat", function()
				startInFirstStageUntilTeamDies(2, {
					inSecond = variableAtLeast("x", 1, { stages = { "second" }, repeating = true }),
				}, {}, { x = 5 })

				teamDied(2)
				assert.are.equal(1, activationCount("inSecond"))

				writeVariable("x", 6)
				assert.are.equal(1, activationCount("inSecond"))

				writeVariable("x", 0)
				writeVariable("x", 5)
				assert.are.equal(2, activationCount("inSecond"))
			end)

			it("do not activate when their value left the range before the stage changed", function()
				startInFirstStageUntilTeamDies(2, {
					writesOut = whenTeamDies(2, nil, { "writeOut" }),
					inSecond = variableAtLeast("x", 1, { stages = { "second" } }),
				}, { writeOut = write("x", 0) }, { x = 5 })

				teamDied(2)
				assert.are.equal("second", missionApi.CurrentStageID)
				assert.are.equal(0, activationCount("inSecond"))

				writeVariable("x", 5)
				assert.are.equal(1, activationCount("inSecond"))
			end)

			it("do not activate until the mission reaches a stage that allows them", function()
				startInFirstStage({
					triggers = { inThird = variableAtLeast("x", 1, { stages = { "third" } }) },
					actions = {},
					variables = { x = 5 },
					objectives = {},
					stages = { first = { objectives = {} }, second = { objectives = {} }, third = { objectives = {} } },
				})

				missionApi.Modules.Stages.ChangeStage("second")
				endFrame()
				assert.are.equal(0, activationCount("inThird"))

				missionApi.Modules.Stages.ChangeStage("third")
				endFrame()
				assert.are.equal(1, activationCount("inThird"))
			end)

			it("do not activate when the stage that allows them ends before their prerequisite activates", function()
				startInFirstStageUntilTeamDies(2, {
					gate = whenTeamDies(3),
					inFirst = variableAtLeast("x", 1, { stages = { "first" }, prerequisites = { "gate" } }),
				}, {}, { x = 5 })

				teamDied(2)
				teamDied(3)

				assert.are.equal(1, activationCount("gate"))
				assert.are.equal(0, activationCount("inFirst"))
			end)

			it("remain blocked by their prerequisite after the stage changes", function()
				startInFirstStageUntilTeamDies(2, {
					gate = whenTeamDies(3),
					inSecond = variableAtLeast("x", 1, { stages = { "second" }, prerequisites = { "gate" } }),
				}, {}, { x = 5 })

				teamDied(2)
				assert.are.equal("second", missionApi.CurrentStageID)
				assert.are.equal(0, activationCount("inSecond"))

				teamDied(3)
				assert.are.equal(1, activationCount("inSecond"))
			end)
		end)

		it("activates every metric that one prerequisite blocks when it activates", function()
			local BLOCKED_COUNT = 12
			local triggers, variables = { gate = { type = TEAM_DIED, parameters = { teamID = 1 }, actions = {} } }, {}
			for i = 1, BLOCKED_COUNT do
				triggers["blocked" .. i] = variableAtLeast("x" .. i, 1, { prerequisites = { "gate" } })
				variables["x" .. i] = 0
			end
			startMission(triggers, {}, variables)
			for i = BLOCKED_COUNT, 1, -1 do
				writeVariable("x" .. i, 5)
			end

			teamDied(1)

			for i = 1, BLOCKED_COUNT do
				assert.are.equal(1, activationCount("blocked" .. i))
			end
		end)

		it("activates the other blocked metrics when one of them fails", function()
			startMission({
				gate = { type = TEAM_DIED, parameters = { teamID = 1 }, actions = {} },
				failing = variableAtLeast("x1", 1, { prerequisites = { "gate" } }, { "fail" }),
				afterFailing = variableAtLeast("x2", 1, { prerequisites = { "gate" } }),
			}, { fail = { type = "Fail", parameters = {} } }, { x1 = 0, x2 = 0 })
			writeVariable("x1", 5)
			writeVariable("x2", 5)

			teamDied(1)
			assert.are.equal(1, #logged)
			assert.are.equal(1, activationCount("afterFailing"))
		end)

		it("re-arms a metric whose own actions move its value out of range", function()
			startMission({
				diedTeamPositive = {
					type = DIED_TEAM_ID,
					atLeast = 1,
					settings = { repeating = true },
					actions = { "killTeam0" },
				},
			}, { killTeam0 = killTeam(0) })

			teamDied(5)
			teamDied(5)

			assert.are.equal(2, activationCount("diedTeamPositive"))
		end)

		it("reports progress once per round, with the variable's last value", function()
			local progress = {}
			startMission({
				writeTwice = { type = TEAM_DIED, parameters = { teamID = 1 }, actions = { "writeThree", "writeFour" } },
				atLeastTen = {
					type = VARIABLE_VALUE,
					parameters = { key = "x" },
					atLeast = 10,
					onProgress = function(value)
						progress[#progress + 1] = value
					end,
					actions = {},
				},
			}, { writeThree = write("x", 3), writeFour = write("x", 4) }, { x = 0 })
			progress = {}

			teamDied(1)

			assert.are.same({ 4 }, progress)
		end)
	end)

	describe("variables", function()
		it("runs an action with the value its parameter's variable has when it runs", function()
			startMission({
				logName = {
					type = TEAM_DIED,
					parameters = { teamID = 1 },
					settings = { repeating = true },
					actions = { "logName" },
				},
			}, { logName = log({ variable = "name" }) }, { name = "first" })
			missionApi.Modules.Variables.ResolveReferences(missionApi.Triggers, missionApi.Actions, {})

			teamDied(1)
			writeVariable("name", "second")
			teamDied(1)

			assert.are.same({ "received 1", "ran first", "received 1", "ran second" }, events)
		end)
	end)
end)

describe("api_missions_triggers camera areas", function()
	local CAMERA_SHOWS_AREA = 10
	local PLAYER_ID, OTHER_PLAYER_ID, SPECTATOR_ID = 0, 1, 2
	local BASE = { x = 1000, z = 1000, radius = 200 }
	local missionApi, rulesParams ---@type table, table
	local currentFrame = 0
	local playerStates ---@type table<integer, { active: boolean, spectator: boolean }>

	local function showsArea(parameters, settings)
		local triggerSettings = { active = true, prerequisites = {}, stages = {}, repeating = false }
		for key, value in pairs(settings or {}) do
			triggerSettings[key] = value
		end
		return {
			type = CAMERA_SHOWS_AREA,
			parameters = parameters,
			settings = triggerSettings,
			actions = {},
			triggered = false,
			repeatCount = 0,
			occurrenceCount = 0,
			metricSatisfied = false,
		}
	end

	local function firedTriggerIDs()
		local triggerIDs = {}
		for triggerID, trigger in pairs(missionApi.Triggers) do
			if trigger.repeatCount > 0 then
				triggerIDs[#triggerIDs + 1] = triggerID
			end
		end
		table.sort(triggerIDs)
		return triggerIDs
	end

	local function startMission(triggers)
		-- Included anew, so no mission sees the views of the one before.
		local cameraAreas = MissionSpecEnv.include(env, "luarules/mission_api/camera_areas.lua")
		-- The condition file reads GG['MissionAPI'].Modules at load time.
		MissionApiBuilder.new():WithModule("CameraAreas", cameraAreas):Install(env)
		local cameraShowsArea = MissionSpecEnv.include(env, "luarules/mission_api/conditions/camera_shows_area.lua")

		local builder = MissionApiBuilder.new()
			:WithConditionDefinitions({
				Types = { CameraShowsArea = CAMERA_SHOWS_AREA },
				Kinds = { [CAMERA_SHOWS_AREA] = "event" },
				Callins = { GameFrame = { [CAMERA_SHOWS_AREA] = cameraShowsArea.callins.GameFrame } },
			})
			:WithActionDefinitions({ Functions = {}, Parameters = {} })
			:WithModule("SeismicContacts", {
				UpdateInterval = 15,
				UpdateContacts = function()
					return 0
				end,
			})
			:WithModule("Countdowns", {
				Decrement = function()
					return {}, {}
				end,
			})
			:WithModule("CameraAreas", cameraAreas)
			:WithModule("Camera", {
				CameraControlChanged = function() end,
				CameraActionChanged = function() end,
				ReadCameraActionEnded = function() end,
			})
			:WithModule("Cutscenes", { CutsceneChanged = function() end })
			:WithModule("Interface", MissionSpecEnv.include(env, "luarules/mission_api/interface.lua"))
		for triggerID, trigger in pairs(triggers) do
			builder:WithTrigger(triggerID, trigger)
		end
		missionApi = builder:Install(env)

		---@diagnostic disable -- as above
		local chunk = assert(loadfile(GADGET_PATH))
		setfenv(chunk, env)
		chunk()
		---@diagnostic enable

		gadget = env.gadget ---@as Gadget
		gadget:Initialize()
	end

	local function runFrames(toFrame)
		for frameNumber = currentFrame + 1, toFrame do
			currentFrame = frameNumber
			gadget:GameFrame(frameNumber)
			gadget:GameFramePost(frameNumber)
		end
	end

	local function sendInView(playerID, inView)
		return gadget:RecvLuaMsg("MissionCameraArea:1:" .. (inView and "1" or "0"), playerID)
	end

	before_each(function()
		rulesParams, currentFrame = {}, 0
		playerStates = {
			[PLAYER_ID] = { active = true, spectator = false },
			[OTHER_PLAYER_ID] = { active = true, spectator = false },
			[SPECTATOR_ID] = { active = true, spectator = true },
		}
		env.Spring.SetGameRulesParam = function(name, value)
			rulesParams[name] = value
		end
		env.Spring.GetPlayerInfo = function(playerID)
			local state = playerStates[playerID]
			return "player", state.active, state.spectator
		end
		env.Spring.GetGameFrame = function()
			return currentFrame
		end
	end)

	after_each(function()
		env.Spring.GetGameFrame = function()
			return 0
		end
	end)

	it("publishes the shapes of the areas its triggers wait for, once per area", function()
		startMission({
			zoomOut = showsArea({ area = "base" }),
			lookAgain = showsArea({ area = "base" }),
		})
		missionApi.Modules.Areas.AddArea("base", BASE)
		runFrames(15)
		assert.are.same({ BASE }, Json.decode(rulesParams.missionCameraAreas))
	end)

	it("publishes no areas for a mission that waits for no camera", function()
		startMission({})
		assert.is_nil(rulesParams.missionCameraAreas)
	end)

	it("publishes a named area's shape once it is added, and false before", function()
		startMission({ zoomOut = showsArea({ area = "base" }) })
		assert.are.same({ false }, Json.decode(rulesParams.missionCameraAreas))
		missionApi.Modules.Areas.AddArea("base", BASE)
		runFrames(15)
		assert.are.same({ BASE }, Json.decode(rulesParams.missionCameraAreas))
	end)

	it("fires when a player's camera has the area in view", function()
		startMission({ zoomOut = showsArea({ area = BASE }) })
		runFrames(15)
		assert.is_true(sendInView(PLAYER_ID, true))
		runFrames(16)
		assert.are.same({ "zoomOut" }, firedTriggerIDs())
	end)

	it("takes a spectator's camera and fires nothing for it", function()
		startMission({ zoomOut = showsArea({ area = BASE }) })
		runFrames(15)
		assert.is_true(sendInView(SPECTATOR_ID, true))
		runFrames(60)
		assert.are.same({}, firedTriggerIDs())
	end)

	it("fires a repeating trigger again only once neither of two players has the area in view", function()
		startMission({ lookAgain = showsArea({ area = BASE }, { repeating = true }) })
		runFrames(15)
		sendInView(PLAYER_ID, true)
		runFrames(16)
		sendInView(OTHER_PLAYER_ID, true)
		sendInView(PLAYER_ID, false)
		runFrames(30)
		assert.are.equal(1, missionApi.Triggers.lookAgain.repeatCount)
		sendInView(OTHER_PLAYER_ID, false)
		runFrames(31)
		sendInView(PLAYER_ID, true)
		runFrames(32)
		assert.are.equal(2, missionApi.Triggers.lookAgain.repeatCount)
	end)

	it("keeps an area in view when one player's camera leaves it in the frame that another's shows it", function()
		for _, isOtherPlayerFirst in ipairs({ true, false }) do
			currentFrame = 0
			startMission({ lookAgain = showsArea({ area = BASE }, { repeating = true }) })
			runFrames(15)
			sendInView(PLAYER_ID, true)
			runFrames(16)
			if isOtherPlayerFirst then
				sendInView(OTHER_PLAYER_ID, true)
			end
			sendInView(PLAYER_ID, false)
			sendInView(OTHER_PLAYER_ID, true)
			runFrames(17)
			assert.are.equal(1, missionApi.Triggers.lookAgain.repeatCount)
		end
	end)

	it("fires an area already in view once the trigger's prerequisite fires", function()
		local intro = showsArea({}, { active = false })
		intro.type = CAMERA_SHOWS_AREA + 1
		startMission({
			intro = intro,
			zoomOut = showsArea({ area = BASE }, { prerequisites = { "intro" } }),
		})
		runFrames(15)
		sendInView(PLAYER_ID, true)
		runFrames(100)
		assert.are.same({}, firedTriggerIDs())
		missionApi.Triggers.intro.triggered = true
		runFrames(101)
		assert.are.same({ "zoomOut" }, firedTriggerIDs())
	end)

	it("keeps the view for later when a quantity meets the prerequisite only during a frame", function()
		local intro = showsArea({})
		intro.type = CAMERA_SHOWS_AREA + 1
		intro.atLeast = 1
		startMission({
			intro = intro,
			zoomOut = showsArea({ area = BASE }, { prerequisites = { "intro" } }),
		})
		runFrames(15)
		sendInView(PLAYER_ID, true)
		local introCondition = missionApi.Triggers.intro.condition
		introCondition.lastValue = 1
		gadget:GameFrame(16)
		introCondition.lastValue = 0
		gadget:GameFramePost(16)
		assert.are.same({}, firedTriggerIDs())

		missionApi.Triggers.intro.triggered = true
		runFrames(17)
		assert.are.same({ "zoomOut" }, firedTriggerIDs())
	end)

	it("stops counting a player's camera once they become a spectator", function()
		startMission({ lookAgain = showsArea({ area = BASE }, { repeating = true }) })
		runFrames(15)
		sendInView(PLAYER_ID, true)
		runFrames(16)
		playerStates[PLAYER_ID].spectator = true
		runFrames(30)
		playerStates[PLAYER_ID].spectator = false
		sendInView(PLAYER_ID, true)
		runFrames(31)
		assert.are.equal(2, missionApi.Triggers.lookAgain.repeatCount, "out of view in between")
	end)

	it("stops counting the camera of a player who left", function()
		startMission({ lookAgain = showsArea({ area = BASE }, { repeating = true }) })
		runFrames(15)
		sendInView(PLAYER_ID, true)
		runFrames(16)
		playerStates[PLAYER_ID].active = false
		runFrames(30)
		sendInView(OTHER_PLAYER_ID, true)
		runFrames(31)
		assert.are.equal(2, missionApi.Triggers.lookAgain.repeatCount, "out of view in between")
	end)

	it("takes a message about an area it does not watch and fires nothing for it", function()
		startMission({ zoomOut = showsArea({ area = BASE }) })
		runFrames(15)
		assert.is_true(gadget:RecvLuaMsg("MissionCameraArea:2:1", PLAYER_ID))
		runFrames(30)
		assert.are.same({}, firedTriggerIDs())
	end)
end)

-- The system under test is the gadget's count of reclaim income, read through the ResourceIncome condition.
-- The doubles are the engine, which asks for a step before it pays, raises FeatureDestroyed after it has, and
-- ends its income period before GameFramePost, and a gadget that enlarges the step, as Reclaim Fix does.
describe("api_missions_triggers reclaim income", function()
	local RESOURCE_INCOME = 15
	local TEAM_ID, OTHER_TEAM_ID = 0, 1
	local FEATURE_ID = 40
	local REQUESTED_STEP = -0.01
	local missionApi, triggerGadget ---@type table, table
	local featureResources ---@type table<string, number>
	local engineIncome ---@type number

	local function readsIncome(teamID, resource, source)
		return {
			type = RESOURCE_INCOME,
			parameters = { teamName = teamID, resource = resource, sources = { [source] = true } },
			atLeast = math.huge,
			settings = { active = true, prerequisites = {}, stages = {}, repeating = true },
			actions = {},
			triggered = false,
			repeatCount = 0,
			occurrenceCount = 0,
			metricSatisfied = false,
		}
	end

	local function reclaimStep(teamID, metalPaid, energyPaid)
		assert.is_true(triggerGadget:AllowFeatureBuildStep(1, teamID, FEATURE_ID, 1, REQUESTED_STEP))
		featureResources.metal = featureResources.metal - metalPaid
		featureResources.energy = featureResources.energy - energyPaid
	end

	local function finishIncomePeriod()
		triggerGadget:GameFramePost(30)
	end

	local function income(triggerID)
		return missionApi.Triggers[triggerID].condition.lastValue
	end

	before_each(function()
		engineIncome = 0
		env.Spring.GetTeamResources = function()
			return 0, 0, 0, engineIncome
		end
		env.Spring.GetTeamUnits = function()
			return {}
		end
		featureResources = { metal = 100, energy = 50 }
		env.Spring.GetFeatureResources = function()
			return featureResources.metal, 100, featureResources.energy, 50, featureResources.metal / 100, 600
		end
		env.Spring.GetFeatureDefID = function()
			return 1
		end
		env.Game.reclaimUnitEfficiency = 1

		-- The condition files read GG['MissionAPI'].Modules at load time.
		MissionApiBuilder.new():Install(env)
		local resourceIncome = MissionSpecEnv.include(env, "luarules/mission_api/conditions/resource_income.lua")
		missionApi = MissionApiBuilder.new()
			:WithConditionDefinitions({
				Types = { ResourceIncome = RESOURCE_INCOME },
				Kinds = { [RESOURCE_INCOME] = "metric" },
				Callins = { GameFramePost = { [RESOURCE_INCOME] = resourceIncome.callins.GameFramePost } },
			})
			:WithActionDefinitions({ Functions = {}, Parameters = {} })
			:WithTrigger("metal", readsIncome(TEAM_ID, "metal", "reclaim"))
			:WithTrigger("energy", readsIncome(TEAM_ID, "energy", "reclaim"))
			:WithTrigger("otherTeamMetal", readsIncome(OTHER_TEAM_ID, "metal", "reclaim"))
			:WithTrigger("producedMetal", readsIncome(TEAM_ID, "metal", "production"))
			:WithModule("SeismicContacts", {
				UpdateInterval = 15,
				UpdateContacts = function()
					return 0
				end,
			})
			:WithModule("Countdowns", {
				Decrement = function()
					return {}, {}
				end,
			})
			:WithModule("Camera", { CameraControlChanged = function() end, CameraActionChanged = function() end })
			:WithModule("Cutscenes", { CutsceneChanged = function() end })
			:WithModule("Interface", { PublishAwaitedKinds = function() end })
			:Install(env)

		---@diagnostic disable -- as above
		local chunk = assert(loadfile(GADGET_PATH))
		setfenv(chunk, env)
		chunk()
		---@diagnostic enable

		triggerGadget = env.gadget
		triggerGadget:Initialize()
	end)

	it("counts what the feature paid, not the step that was requested", function()
		reclaimStep(TEAM_ID, 30, 15)
		triggerGadget:FeatureBuildStepPost(FEATURE_ID)
		finishIncomePeriod()

		assert.are.equal(30, income("metal"))
		assert.are.equal(15, income("energy"))
	end)

	it("counts each team's steps on a feature that two teams reclaim in one frame", function()
		reclaimStep(TEAM_ID, 30, 15)
		reclaimStep(OTHER_TEAM_ID, 20, 10)
		triggerGadget:FeatureBuildStepPost(FEATURE_ID)
		finishIncomePeriod()

		assert.are.equal(30, income("metal"))
		assert.are.equal(20, income("otherTeamMetal"))
	end)

	it("counts the step that finishes a feature", function()
		reclaimStep(TEAM_ID, 100, 50)
		triggerGadget:FeatureDestroyed(FEATURE_ID, 0)
		triggerGadget:FeatureBuildStepPost(FEATURE_ID)
		finishIncomePeriod()

		assert.are.equal(100, income("metal"))
		assert.are.equal(50, income("energy"))
	end)

	it("counts the metal cost that a reclaimed unit has, not its def's", function()
		env.Spring.GetUnitHealth = function()
			return 10, 100, 0, 0, 0.5
		end
		env.Spring.GetUnitCosts = function()
			return 1, 40, 0
		end

		triggerGadget:AllowUnitBuildStep(1, TEAM_ID, 50, TURRET, -0.2)
		finishIncomePeriod()

		assert.are.equal(20, income("metal"))
	end)

	it("keeps production level when the team starts and stops reclaiming", function()
		engineIncome = 10
		triggerGadget:GameFramePost(30)
		assert.are.equal(10, income("producedMetal"))

		reclaimStep(TEAM_ID, 30, 15)
		triggerGadget:FeatureBuildStepPost(FEATURE_ID)
		engineIncome = 40
		triggerGadget:GameFramePost(30)
		assert.are.equal(10, income("producedMetal"))

		engineIncome = 10
		triggerGadget:GameFramePost(60)
		assert.are.equal(10, income("producedMetal"))
	end)
end)
