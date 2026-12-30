---
--- Covers the triggers gadget running real actions on real mission state. The triggers that activate in
--- one round run in the order of their names, whatever order they activate in, and each trigger's actions
--- run from top to bottom. The callins of one frame also give the same result in every order.
---
--- The doubles are:
--- - The engine's units, in a table. CreateUnit and DestroyUnit raise their callins before they return.
--- - Spring.GameOver, which stores the winners it receives.
--- - GG.GamePause and Spring.SetGameRulesParam, which store the last value they receive.
--- - Spring.GetUnitsInCylinder, which returns the units that a test puts in the area.
--- - Spring.GetUnitLosState, which returns vision for the alliances that a test gives it, for every unit.
--- - Spring.GetUnitIsBuilding, which returns the buildee that a test gives the builder.
--- - Spring.GetUnitStockpile, which returns the progress that a test sets for every unit.
--- - The gamePaused rules param, which is 1 while a test pauses the game.
--- - conditions_loader.IndexConditionsByType, which calls the real one and then sorts its triggers into
---   the order under test.
--- - The Camera, Cutscenes, Interface, and UnitMarkers modules, whose functions do nothing.
--- - The GameFramePost of api_missions.lua, whose area updates endFrame makes before the triggers gadget's.
--- - Start, a condition that activates its trigger `times` times when team 1 dies.
--- - Record, an action that stores the value it receives.
---

local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local MissionSpecEnv = require("mission_api.spec_helper")
local conditionsLoader = VFS.Include("luarules/mission_api/conditions_loader.lua")

local GADGET_PATH = "luarules/gadgets/api_missions_triggers.lua"
local TEAM_ID = 0
local OWNER_ALLY_TEAM_ID, GAIA_ALLY_TEAM_ID = 0, 2
local UNIT_DEF = { id = 1, name = "outpost", xsize = 2, zsize = 2, weapons = { { weaponDef = 1 } } }

local ACTION_PATHS = {
	"areas/add_area.lua",
	"areas/remove_area.lua",
	"countdowns/add_countdown.lua",
	"countdowns/add_time.lua",
	"countdowns/cancel_countdown.lua",
	"countdowns/pause_countdown.lua",
	"countdowns/remove_time.lua",
	"countdowns/set_time.lua",
	"game/lock_player_input.lua",
	"game/pause.lua",
	"game/unlock_player_input.lua",
	"game/unpause.lua",
	"game/victory.lua",
	"misc/add_to_variable.lua",
	"misc/disable_trigger.lua",
	"misc/enable_trigger.lua",
	"misc/write_variable.lua",
	"objectives/activate_objective.lua",
	"objectives/cancel_objective.lua",
	"objectives/change_stage.lua",
	"objectives/complete_objective.lua",
	"objectives/fail_objective.lua",
	"objectives/hide_objective.lua",
	"objectives/show_objective.lua",
	"objectives/update_objective.lua",
	"units/destroy_units.lua",
	"units/name_units.lua",
	"units/spawn_units.lua",
	"units/unname_units.lua",
}

local gadget ---@type Gadget
local missionApi ---@type table
local activationOrder ---@type string[]
local units ---@type table<UnitID, { teamID: TeamID, allyTeamID: AllyTeamID?, dead: boolean }>
local unitsInArea ---@type UnitID[]
local hasVision ---@type table<AllyTeamID, boolean?>
local buildees ---@type table<UnitID, UnitID> by builder
local stockpileProgress ---@type number
local recorded, warnings ---@type string[], string[]
local gameOverWinners ---@type AllyTeamID[][]
local gameControls ---@type { pausedByMission: boolean?, playerInputLock: integer? }
local gamePaused ---@type boolean

local function createUnit(_, _, _, _, _, teamID)
	local unitID = #units + 1
	units[unitID] = { teamID = teamID, dead = false }
	gadget:MetaUnitAdded(unitID, UNIT_DEF.id, teamID)
	gadget:UnitCreated(unitID, UNIT_DEF.id, teamID)
	return unitID
end

local function destroyUnit(unitID)
	units[unitID].dead = true
	gadget:MetaUnitRemoved(unitID, UNIT_DEF.id, units[unitID].teamID)
	gadget:UnitDestroyed(unitID, UNIT_DEF.id, units[unitID].teamID)
end

local function getTeamUnits(teamID)
	local unitIDs = {}
	for unitID, unit in ipairs(units) do
		if unit.teamID == teamID and not unit.dead then
			unitIDs[#unitIDs + 1] = unitID
		end
	end
	return unitIDs
end

local function indexInActivationOrder(triggers)
	local rank = {}
	for index, triggerID in ipairs(activationOrder) do
		rank[triggers[triggerID]] = index
	end
	local conditionsByType = conditionsLoader.IndexConditionsByType(triggers)
	for _, conditions in pairs(conditionsByType) do
		table.sort(conditions, function(a, b)
			return rank[a.trigger] < rank[b.trigger]
		end)
	end
	return conditionsByType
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
	Game = { squareSize = 8, footprintScale = 2, gameSpeed = 30 },
	Spring = {
		CreateUnit = createUnit,
		DestroyUnit = destroyUnit,
		Echo = function() end,
		GameOver = function(winningAllyTeamIDs)
			gameOverWinners[#gameOverWinners + 1] = winningAllyTeamIDs
		end,
		GetAllyTeamList = function()
			return { OWNER_ALLY_TEAM_ID, 1, GAIA_ALLY_TEAM_ID, 3 }
		end,
		GetGaiaTeamID = function()
			return GAIA_ALLY_TEAM_ID
		end,
		GetGameFrame = function()
			return 0
		end,
		GetGameRulesParam = function(name)
			if name == "gamePaused" then
				return gamePaused and 1 or 0
			end
			return name == "inMission"
		end,
		GetGroundHeight = function()
			return 0
		end,
		GetHeadingFromFacing = function()
			return 0
		end,
		GetTeamList = function()
			return { TEAM_ID }
		end,
		GetTeamUnitDefCount = function()
			return 0
		end,
		GetTeamUnits = getTeamUnits,
		GetUnitAllyTeam = function(unitID)
			return units[unitID].allyTeamID or OWNER_ALLY_TEAM_ID
		end,
		GetUnitDefID = function()
			return UNIT_DEF.id
		end,
		GetUnitIsBeingBuilt = function(unitID)
			return table.contains(buildees, unitID)
		end,
		GetUnitIsBuilding = function(unitID)
			return buildees[unitID]
		end,
		GetUnitIsDead = function(unitID)
			return units[unitID].dead
		end,
		GetUnitLosState = function(_, allyTeamID)
			return hasVision[allyTeamID] and 1 or 0
		end,
		GetUnitStockpile = function()
			return 0, 0, stockpileProgress
		end,
		GetUnitTeam = function(unitID)
			return units[unitID].teamID
		end,
		GetUnitsInCylinder = function()
			return table.copy(unitsInArea)
		end,
		Log = function(_, _, message)
			warnings[#warnings + 1] = message
		end,
		SetGameRulesParam = function(name, value)
			gameControls[name] = value
		end,
	},
	includes = {
		["luarules/mission_api/conditions_loader.lua"] = { IndexConditionsByType = indexInActivationOrder },
	},
})
env.UnitDefs = { [UNIT_DEF.id] = UNIT_DEF }
env.UnitDefNames = { [UNIT_DEF.name] = UNIT_DEF }
env.WeaponDefs = { [1] = { stockpile = true } }
env.FeatureDefNames = {}
env.BAR = { Utilities = MissionSpecEnv.include(env, "common/springUtilities/facingFunctions.lua") }

local function onTeamDied(condition, context)
	for _ = 1, condition.parameters.times do
		context.ActivateTrigger(condition)
	end
end

local function record(label, value)
	recorded[#recorded + 1] = label .. " " .. tostring(value)
end

local function loadConditionDefinitions()
	local definitions = {
		Types = { Start = "Start" },
		Kinds = { Start = "event" },
		Parameters = { Start = {} },
		Callins = { TeamDied = { Start = onTeamDied } },
	}
	for _, name in ipairs({
		"construction_finished",
		"construction_started",
		"event",
		"stockpile_progress",
		"unit_detected",
		"unit_dwell_location",
		"unit_entered_location",
		"unit_killed",
		"unit_left_location",
		"unit_undetected",
		"variable_value",
	}) do
		local definition = MissionSpecEnv.include(env, "luarules/mission_api/conditions/" .. name .. ".lua")
		definitions.Types[definition.type] = definition.type
		definitions.Kinds[definition.type] = definition.kind
		definitions.Parameters[definition.type] = definition.parameters
		for callinName, handler in pairs(definition.callins or {}) do
			table.ensureTable(definitions.Callins, callinName)[definition.type] = handler
		end
	end
	return definitions
end

local function loadActionDefinitions()
	local definitions = {
		Functions = { Record = record },
		Parameters = { Record = { { name = "label" }, { name = "value" } } },
	}
	for _, path in ipairs(ACTION_PATHS) do
		for _, definition in ipairs(MissionSpecEnv.include(env, "luarules/mission_api/actions/" .. path)) do
			definitions.Functions[definition.type] = definition.actionFunction
			definitions.Parameters[definition.type] = definition.parameters
		end
	end
	return definitions
end

local function includeModule(name)
	return MissionSpecEnv.include(env, "luarules/mission_api/" .. name .. ".lua")
end

local function startMission(mission)
	units, unitsInArea, recorded, warnings, gameOverWinners, gamePaused = {}, {}, {}, {}, {}, false
	hasVision, buildees, gameControls, stockpileProgress = {}, {}, {}, 0
	-- The action, condition, and module files read GG['MissionAPI'] at load time.
	local seismicContacts = includeModule("seismic_contacts")
	MissionApiBuilder.new():WithModule("SeismicContacts", seismicContacts):Install(env)
	local detectionLevels = includeModule("detection_levels")
	MissionApiBuilder.new():WithModule("DetectionLevels", detectionLevels):Install(env)

	local builder = MissionApiBuilder.new()
		:WithConditionDefinitions(loadConditionDefinitions())
		:WithActionDefinitions(loadActionDefinitions())
		:WithCurrentStage(mission.stage)
		:WithModule("Scheduler", includeModule("scheduler"))
		:WithModule("Variables", includeModule("variables"))
		:WithModule("Loadout", includeModule("loadout"))
		:WithModule("Stages", includeModule("stages"))
		:WithModule("Objectives", includeModule("objectives"))
		:WithModule("Countdowns", includeModule("countdowns"))
		:WithModule("InputLock", includeModule("input_lock"))
		:WithModule("SeismicContacts", seismicContacts)
		:WithModule("DetectionLevels", detectionLevels)
		:WithModule("Camera", { CameraControlChanged = function() end, CameraActionChanged = function() end })
		:WithModule("Cutscenes", { CutsceneChanged = function() end })
		:WithModule("Interface", { PublishAwaitedKinds = function() end })
		:WithModule("UnitMarkers", { RemoveUnitMarkers = function() end })
	for triggerID, trigger in pairs(mission.triggers) do
		builder:WithTrigger(triggerID, table.copy(trigger))
	end
	for actionID, action in pairs(mission.actions) do
		builder:WithAction(actionID, table.copy(action))
	end
	for stageID, objectiveIDs in pairs(mission.stages or {}) do
		builder:WithStage(stageID, { objectives = objectiveIDs })
	end
	for objectiveID, objective in pairs(mission.objectives or {}) do
		builder:WithObjective(objectiveID, table.copy(objective))
	end
	for countdownID, seconds in pairs(mission.countdowns or {}) do
		builder:WithCountdown(
			countdownID,
			{ id = countdownID, timeRemaining = seconds, paused = false, displayed = true }
		)
	end
	missionApi = builder:Install(env)
	-- Keeps the Scheduler module that is installed when it loads.
	missionApi.Modules.AreaTracking = includeModule("area_tracking")
	missionApi.ObjectiveTriggers = table.copy(mission.objectiveTriggers or {})
	missionApi.Variables = table.copy(mission.variables or {})
	missionApi.Modules.Variables.ResolveReferences(
		missionApi.Triggers,
		missionApi.Actions,
		missionApi.Objectives,
		function(_, value)
			return value
		end
	)

	MissionSpecEnv.include(env, GADGET_PATH)
	gadget = env.gadget ---@as Gadget
	gadget:Initialize()
	for areaName, area in pairs(mission.areas or {}) do
		missionApi.Modules.Areas.AddArea(areaName, area)
	end
	for _, unitName in ipairs(mission.units or {}) do
		missionApi.Modules.Tracking.TrackUnit(unitName, createUnit(nil, 0, 0, 0, 0, TEAM_ID))
	end
	gadget:GameStart()
end

local function getObjectiveState(objective)
	return (objective.failed and "failed")
		or (objective.completed and "completed")
		or (objective.canceled and "canceled")
		or (objective.active and "active")
		or "inactive"
end

local function endFrame()
	missionApi.Modules.Areas.UpdateReshapes(1)
	missionApi.Modules.AreaTracking.UpdateTrackedAreas()
	gadget:GameFramePost(1)
end

--- Ends the frame, and returns the mission state and everything the mission did, without unit IDs, which depend on
--- the order units are created in.
local function getResult()
	endFrame()
	local result = {
		variables = missionApi.Variables,
		stage = missionApi.CurrentStageID,
		recorded = recorded,
		warnings = warnings,
		gameOverWinners = gameOverWinners,
		gameControls = gameControls,
		livingUnits = #getTeamUnits(TEAM_ID),
		names = {},
		activations = {},
		inactiveTriggers = {},
		objectives = {},
		progress = {},
		countdowns = {},
		pausedCountdowns = {},
		areas = {},
	}
	table.sort(recorded)
	for unitName, unitIDs in pairs(missionApi.trackedUnitIDs) do
		result.names[unitName] = table.count(unitIDs)
	end
	for triggerID, trigger in pairs(missionApi.Triggers) do
		result.activations[triggerID] = trigger.repeatCount
		result.inactiveTriggers[triggerID] = not trigger.settings.active or nil
	end
	for objectiveID, objective in pairs(missionApi.Objectives) do
		result.objectives[objectiveID] = getObjectiveState(objective)
		result.progress[objectiveID] = objective.progress
	end
	for countdownID, countdown in pairs(missionApi.Countdowns) do
		result.countdowns[countdownID] = countdown.timeRemaining
		result.pausedCountdowns[countdownID] = countdown.paused or nil
	end
	for areaName, area in pairs(missionApi.areaNames) do
		result.areas[areaName] = area.radius
	end
	return result
end

local function getPermutations(values)
	if #values <= 1 then
		return { values }
	end
	local permutations = {}
	for index, first in ipairs(values) do
		local others = {}
		for otherIndex, other in ipairs(values) do
			if otherIndex ~= index then
				others[#others + 1] = other
			end
		end
		for _, permutation in ipairs(getPermutations(others)) do
			table.insert(permutation, 1, first)
			permutations[#permutations + 1] = permutation
		end
	end
	return permutations
end

--- Starts the mission and activates its Start triggers once for every order of its triggers.
--- Checks the expected parts of each result, and that the rest of the result is the same in every order.
local function assertResultInEveryOrder(mission, expected)
	local triggerIDs = table.keys(mission.triggers)
	table.sort(triggerIDs)
	local firstResult
	for _, order in ipairs(getPermutations(triggerIDs)) do
		activationOrder = order
		startMission(mission)
		gadget:TeamDied(1)

		local result = table.copy(getResult())
		local orderLabel = "order: " .. table.concat(order, ", ")
		assert.are.same({}, warnings, orderLabel)
		for part, value in pairs(expected) do
			assert.are.same({ [part] = value }, { [part] = result[part] }, orderLabel)
		end
		firstResult = firstResult or result
		assert.are.same(firstResult, result, orderLabel)
	end
end

local function onStart(actions, times)
	return { type = "Start", parameters = { times = times or 1 }, settings = { repeating = true }, actions = actions }
end

local function onEvent(actions)
	return { type = "Event", parameters = {}, settings = { repeating = true }, actions = actions }
end

local function onVariable(key, atLeast, atMost)
	return {
		type = "VariableValue",
		parameters = { key = key },
		atLeast = atLeast,
		atMost = atMost,
		settings = { repeating = true },
		actions = {},
	}
end

local function onUnitKilled(unitName)
	return {
		type = "UnitKilled",
		parameters = { includeUnit = { unitName = unitName } },
		settings = { repeating = true },
		actions = {},
	}
end

local function action(actionType, parameters)
	return { type = actionType, parameters = parameters }
end

local function spawn(unitName)
	return action("SpawnUnits", {
		unitLoadout = {
			{ unitDefName = UNIT_DEF.name, unitName = unitName, position = { x = 0, z = 0 }, teamName = TEAM_ID },
		},
	})
end

local function objective(fields)
	return table.merge({ active = true, completed = false, progress = 0, target = 1 }, fields or {})
end

describe("mission_api triggers in one round", function()
	describe("variables", function()
		it("use the value that another trigger writes only when that trigger is first by name", function()
			for writerID, used in pairs({ first = "used 1", third = "used 0" }) do
				assertResultInEveryOrder({
					variables = { x = 0 },
					triggers = { [writerID] = onStart({ "setX" }), second = onStart({ "useX" }) },
					actions = {
						setX = action("WriteVariable", { key = "x", value = 1 }),
						useX = action("Record", { label = "used", value = { variable = "x" } }),
					},
				}, { variables = { x = 1 }, recorded = { used } })
			end
		end)

		it("use the value that an earlier action of the same trigger wrote", function()
			assertResultInEveryOrder({
				variables = { x = 0 },
				triggers = { writer = onStart({ "setX", "useX" }), other = onStart({ "useX" }) },
				actions = {
					setX = action("WriteVariable", { key = "x", value = 3 }),
					useX = action("Record", { label = "used", value = { variable = "x" } }),
				},
			}, { variables = { x = 3 }, recorded = { "used 0", "used 3" } })
		end)

		it("sum what each trigger adds", function()
			assertResultInEveryOrder({
				variables = { x = 0 },
				triggers = { first = onStart({ "addOne" }), second = onStart({ "addOne" }) },
				actions = { addOne = action("AddToVariable", { key = "x", amount = 1 }) },
			}, { variables = { x = 2 } })
		end)

		it("add to the value that another trigger writes only when that trigger is first by name", function()
			for writerID, x in pairs({ first = 1, third = 0 }) do
				assertResultInEveryOrder({
					variables = { x = 5 },
					triggers = { [writerID] = onStart({ "clearX" }), second = onStart({ "addOne" }) },
					actions = {
						clearX = action("WriteVariable", { key = "x", value = 0 }),
						addOne = action("AddToVariable", { key = "x", amount = 1 }),
					},
				}, { variables = { x = x } })
			end
		end)

		it("drop what was added before a trigger writes the variable, and keep what it adds afterward", function()
			assertResultInEveryOrder({
				variables = { x = 5 },
				triggers = { writer = onStart({ "addOne", "clearX", "addOne" }), adder = onStart({ "addOne" }) },
				actions = {
					clearX = action("WriteVariable", { key = "x", value = 0 }),
					addOne = action("AddToVariable", { key = "x", amount = 1 }),
				},
			}, { variables = { x = 1 } })
		end)

		it("have one value when two triggers copy them into each other", function()
			assertResultInEveryOrder({
				variables = { x = 1, y = 2 },
				triggers = { first = onStart({ "copyYtoX" }), second = onStart({ "copyXtoY" }) },
				actions = {
					copyYtoX = action("WriteVariable", { key = "x", value = { variable = "y" } }),
					copyXtoY = action("WriteVariable", { key = "y", value = { variable = "x" } }),
				},
			}, { variables = { x = 2, y = 2 } })
		end)

		it("keep the changes of each activation when a trigger activates twice", function()
			assertResultInEveryOrder({
				variables = { x = 0 },
				triggers = { counter = onStart({ "addOne", "useX" }, 2), other = onStart({ "addOne" }) },
				actions = {
					addOne = action("AddToVariable", { key = "x", amount = 1 }),
					useX = action("Record", { label = "used", value = { variable = "x" } }),
				},
			}, { variables = { x = 3 }, recorded = { "used 1", "used 2" } })
		end)

		it("activate conditions with the value after the round, and never with one trigger's part of it", function()
			assertResultInEveryOrder({
				variables = { x = 0 },
				triggers = {
					first = onStart({ "addOne" }),
					second = onStart({ "addOne" }),
					atOne = onVariable("x", 1, 1),
					atTwo = onVariable("x", 2, 2),
				},
				actions = { addOne = action("AddToVariable", { key = "x", amount = 1 }) },
			}, { activations = { first = 1, second = 1, atOne = 0, atTwo = 1 } })
		end)
	end)

	describe("unit names", function()
		it("destroy a unit that another trigger spawns only when that trigger is first by name", function()
			for spawnerID, livingUnits in pairs({ first = 0, third = 1 }) do
				assertResultInEveryOrder({
					units = { "boss" },
					triggers = { [spawnerID] = onStart({ "spawnBoss" }), second = onStart({ "destroyBoss" }) },
					actions = {
						destroyBoss = action("DestroyUnits", { unitName = "boss" }),
						spawnBoss = spawn("boss"),
					},
				}, { livingUnits = livingUnits })
			end
		end)

		it("test a killed unit against a name from another trigger only when that trigger is first by name", function()
			for namerID, activationCount in pairs({ first = 1, third = 0 }) do
				assertResultInEveryOrder({
					units = { "guard" },
					triggers = {
						[namerID] = onStart({ "nameBoss" }),
						second = onStart({ "destroyGuard" }),
						bossKilled = onUnitKilled("boss"),
					},
					actions = {
						nameBoss = action("NameUnits", { unitName = "boss", teamName = TEAM_ID }),
						destroyGuard = action("DestroyUnits", { unitName = "guard" }),
					},
				}, {
					livingUnits = 0,
					names = {},
					activations = { [namerID] = 1, second = 1, bossKilled = activationCount },
				})
			end
		end)

		it("test a killed unit against a name that the same trigger gave it", function()
			assertResultInEveryOrder({
				units = { "guard" },
				triggers = { destroyer = onStart({ "nameBoss", "destroyBoss" }), bossKilled = onUnitKilled("boss") },
				actions = {
					nameBoss = action("NameUnits", { unitName = "boss", teamName = TEAM_ID }),
					destroyBoss = action("DestroyUnits", { unitName = "boss" }),
				},
			}, { livingUnits = 0, names = {}, activations = { destroyer = 1, bossKilled = 1 } })
		end)

		it("remove a name from a unit that another trigger spawns only when that trigger is first by name", function()
			for spawnerID, names in pairs({ first = {}, third = { boss = 1 } }) do
				assertResultInEveryOrder({
					units = { "boss" },
					triggers = { [spawnerID] = onStart({ "spawnBoss" }), second = onStart({ "unnameBoss" }) },
					actions = {
						unnameBoss = action("UnnameUnits", { unitName = "boss" }),
						spawnBoss = spawn("boss"),
					},
				}, { livingUnits = 2, names = names })
			end
		end)

		it("test a unit that two triggers destroy against its names when the first by name destroys it", function()
			assertResultInEveryOrder({
				variables = { x = 0 },
				units = { "guard" },
				triggers = {
					starter = onStart({ "writeX" }),
					destroyer = table.merge(onVariable("x", 1), { actions = { "destroyGuard" } }),
					namer = table.merge(onVariable("x", 1), { actions = { "nameBoss", "destroyBoss" } }),
					bossKilled = onUnitKilled("boss"),
				},
				actions = {
					writeX = action("WriteVariable", { key = "x", value = 1 }),
					destroyGuard = action("DestroyUnits", { unitName = "guard" }),
					nameBoss = action("NameUnits", { unitName = "boss", teamName = TEAM_ID }),
					destroyBoss = action("DestroyUnits", { unitName = "boss" }),
				},
			}, { livingUnits = 0, activations = { starter = 1, destroyer = 1, namer = 1, bossKilled = 0 } })
		end)

		it("name a unit of the team that another trigger spawns only when that trigger is first by name", function()
			for spawnerID, names in pairs({ first = { guard = 1, boss = 1 }, third = { guard = 1 } }) do
				assertResultInEveryOrder({
					triggers = { [spawnerID] = onStart({ "spawnGuard" }), second = onStart({ "nameBoss" }) },
					actions = {
						spawnGuard = spawn("guard"),
						nameBoss = action("NameUnits", { unitName = "boss", teamName = TEAM_ID }),
					},
				}, { livingUnits = 1, names = names })
			end
		end)
	end)

	describe("objectives and stages", function()
		it("complete an objective that needs an update from each trigger", function()
			assertResultInEveryOrder({
				objectives = { build = objective({ count = 2, onProgress = "progress", onCompleted = "completed" }) },
				triggers = {
					first = onStart({ "update" }),
					second = onStart({ "update" }),
					progress = onEvent({}),
					completed = onEvent({}),
				},
				actions = { update = action("UpdateObjective", { objectiveID = "build" }) },
			}, {
				objectives = { build = "completed" },
				activations = { first = 1, second = 1, progress = 1, completed = 1 },
			})
		end)

		it("advance the stage when two triggers complete its last two objectives", function()
			assertResultInEveryOrder({
				stage = "start",
				stages = { start = { "build", "defend" }, finish = {} },
				objectives = {
					build = objective({ nextStage = "finish" }),
					defend = objective({ nextStage = "finish" }),
				},
				triggers = { first = onStart({ "completeBuild" }), second = onStart({ "completeDefend" }) },
				actions = {
					completeBuild = action("CompleteObjective", { objectiveID = "build" }),
					completeDefend = action("CompleteObjective", { objectiveID = "defend" }),
				},
			}, { stage = "finish", objectives = { build = "completed", defend = "completed" } })
		end)

		it("go to a completed objective's next stage unless a later trigger by name changes the stage", function()
			for leaverID, expected in pairs({
				first = { stage = "finish", canceledCount = 1 },
				third = { stage = "retreat", canceledCount = 0 },
			}) do
				assertResultInEveryOrder({
					stage = "start",
					stages = { start = { "build" }, finish = {}, retreat = {} },
					objectives = {
						build = objective({ nextStage = "finish", onCompleted = "completed", onCanceled = "canceled" }),
					},
					triggers = {
						[leaverID] = onStart({ "leave" }),
						second = onStart({ "completeBuild" }),
						completed = onEvent({}),
						canceled = onEvent({}),
					},
					actions = {
						completeBuild = action("CompleteObjective", { objectiveID = "build" }),
						leave = action("ChangeStage", { stageID = "retreat" }),
					},
				}, {
					stage = expected.stage,
					objectives = { build = "completed" },
					activations = { [leaverID] = 1, second = 1, completed = 1, canceled = expected.canceledCount },
				})
			end
		end)

		it("keep the stage that an objective's event trigger changes to, and not its next stage", function()
			assertResultInEveryOrder({
				stage = "start",
				stages = { start = { "build" }, finish = {}, retreat = {} },
				objectives = { build = objective({ nextStage = "finish", onCompleted = "completed" }) },
				triggers = { completer = onStart({ "completeBuild" }), completed = onEvent({ "leave" }) },
				actions = {
					completeBuild = action("CompleteObjective", { objectiveID = "build" }),
					leave = action("ChangeStage", { stageID = "retreat" }),
				},
			}, { stage = "retreat", objectives = { build = "completed" } })
		end)

		it("activate the objectives of the stage that a trigger enters, for its later actions", function()
			assertResultInEveryOrder({
				stage = "start",
				stages = { start = {}, finish = { "defend" } },
				objectives = { defend = objective({ active = false, onActivated = "activated" }) },
				triggers = {
					advancer = onStart({ "enterFinish", "updateDefend" }),
					updater = onStart({ "updateDefend" }),
					activated = onEvent({}),
				},
				actions = {
					enterFinish = action("ChangeStage", { stageID = "finish" }),
					updateDefend = action("UpdateObjective", { objectiveID = "defend" }),
				},
			}, {
				stage = "finish",
				objectives = { defend = "completed" },
				activations = { advancer = 1, updater = 1, activated = 1 },
			})
		end)

		it("run the onCompleted triggers of two objectives in the order that one trigger completes them", function()
			for lastCompleted, actionIDs in pairs({
				build = { "completeDefend", "completeBuild" },
				defend = { "completeBuild", "completeDefend" },
			}) do
				assertResultInEveryOrder({
					variables = { lastCompleted = "" },
					objectives = {
						build = objective({ onCompleted = "buildCompleted" }),
						defend = objective({ onCompleted = "defendCompleted" }),
					},
					triggers = {
						completer = onStart(actionIDs),
						buildCompleted = onEvent({ "writeBuild" }),
						defendCompleted = onEvent({ "writeDefend" }),
					},
					actions = {
						completeBuild = action("CompleteObjective", { objectiveID = "build" }),
						completeDefend = action("CompleteObjective", { objectiveID = "defend" }),
						writeBuild = action("WriteVariable", { key = "lastCompleted", value = "build" }),
						writeDefend = action("WriteVariable", { key = "lastCompleted", value = "defend" }),
					},
				}, { variables = { lastCompleted = lastCompleted } })
			end
		end)

		it("report an objective's activation when the same trigger ends the objective", function()
			for _, outcome in ipairs({ "Complete", "Fail" }) do
				assertResultInEveryOrder({
					objectives = {
						build = objective({
							active = false,
							onActivated = "activated",
							onCompleted = "ended",
							onFailed = "ended",
						}),
					},
					triggers = {
						builder = onStart({ "activateBuild", "endBuild" }),
						other = onStart({}),
						activated = onEvent({}),
						ended = onEvent({}),
					},
					actions = {
						activateBuild = action("ActivateObjective", { objectiveID = "build" }),
						endBuild = action(outcome .. "Objective", { objectiveID = "build" }),
					},
				}, { activations = { builder = 1, other = 1, activated = 1, ended = 1 } })
			end
		end)

		it("report the activation of an objective that the updates of two triggers complete together", function()
			for _, activatingAction in ipairs({
				action("ActivateObjective", { objectiveID = "build" }),
				action("ChangeStage", { stageID = "building" }),
			}) do
				assertResultInEveryOrder({
					stage = "start",
					stages = { start = {}, building = { "build" } },
					objectives = {
						build = objective({
							active = false,
							count = 2,
							onActivated = "activated",
							onCompleted = "completed",
						}),
					},
					triggers = {
						builder = onStart({ "enterBuilding", "activateBuild", "updateBuild" }),
						otherBuilder = onStart({ "enterBuilding", "activateBuild", "updateBuild" }),
						activated = onEvent({}),
						completed = onEvent({}),
					},
					actions = {
						enterBuilding = action("ChangeStage", { stageID = "building" }),
						activateBuild = activatingAction,
						updateBuild = action("UpdateObjective", { objectiveID = "build" }),
					},
				}, { activations = { builder = 1, otherBuilder = 1, activated = 1, completed = 1 } })
			end
		end)

		it("report the activation of an objective in a stage that another trigger enters or leaves", function()
			for besiegerID, stage in pairs({ first = "retreat", third = "siege" }) do
				assertResultInEveryOrder({
					stage = "start",
					stages = { start = {}, siege = { "defend" }, retreat = {} },
					objectives = {
						defend = objective({ active = false, onActivated = "activated", onCompleted = "completed" }),
					},
					triggers = {
						[besiegerID] = onStart({ "enterSiege", "completeDefend" }),
						second = onStart({ "enterRetreat" }),
						activated = onEvent({}),
						completed = onEvent({}),
					},
					actions = {
						enterSiege = action("ChangeStage", { stageID = "siege" }),
						enterRetreat = action("ChangeStage", { stageID = "retreat" }),
						completeDefend = action("CompleteObjective", { objectiveID = "defend" }),
					},
				}, {
					stage = stage,
					objectives = { defend = "completed" },
					activations = { [besiegerID] = 1, second = 1, activated = 1, completed = 1 },
				})
			end
		end)

		it("report the activation of an objective that a trigger ends in a stage it enters and leaves", function()
			assertResultInEveryOrder({
				stage = "start",
				stages = { start = {}, siege = { "defend" }, retreat = {} },
				objectives = { defend = objective({ active = false, onActivated = "activated" }) },
				triggers = {
					advancer = onStart({ "enterSiege", "completeDefend", "enterRetreat" }),
					other = onStart({}),
					activated = onEvent({}),
				},
				actions = {
					enterSiege = action("ChangeStage", { stageID = "siege" }),
					completeDefend = action("CompleteObjective", { objectiveID = "defend" }),
					enterRetreat = action("ChangeStage", { stageID = "retreat" }),
				},
			}, {
				stage = "retreat",
				objectives = { defend = "completed" },
				activations = { advancer = 1, other = 1, activated = 1 },
			})
		end)

		it("never activate an objective again after a trigger ends it, leaves its stage, and returns", function()
			assertResultInEveryOrder({
				stage = "start",
				stages = { start = { "build" }, retreat = {} },
				objectives = { build = objective({ onActivated = "activated" }) },
				triggers = {
					restarter = onStart({ "completeBuild", "enterRetreat", "enterStart" }),
					other = onStart({}),
					activated = onEvent({}),
				},
				actions = {
					completeBuild = action("CompleteObjective", { objectiveID = "build" }),
					enterRetreat = action("ChangeStage", { stageID = "retreat" }),
					enterStart = action("ChangeStage", { stageID = "start" }),
				},
			}, { stage = "start", activations = { restarter = 1, other = 1, activated = 0 } })
		end)

		it("report one outcome of an objective that a trigger completes and then fails", function()
			assertResultInEveryOrder({
				objectives = { build = objective({ onCompleted = "completed", onFailed = "failed" }) },
				triggers = {
					builder = onStart({ "completeBuild", "failBuild" }),
					other = onStart({}),
					completed = onEvent({}),
					failed = onEvent({}),
				},
				actions = {
					completeBuild = action("CompleteObjective", { objectiveID = "build" }),
					failBuild = action("FailObjective", { objectiveID = "build" }),
				},
			}, {
				objectives = { build = "completed" },
				activations = { builder = 1, other = 1, completed = 1, failed = 0 },
			})
		end)

		it("never report the activation of an objective that ends after it was updated and canceled", function()
			assertResultInEveryOrder({
				objectives = {
					build = objective({
						count = 2,
						onActivated = "activated",
						onProgress = "progressed",
						onCanceled = "canceled",
					}),
				},
				triggers = {
					builder = onStart({ "updateBuild" }),
					activated = onEvent({}),
					progressed = onEvent({ "cancelBuild" }),
					canceled = onEvent({ "completeBuild" }),
				},
				actions = {
					updateBuild = action("UpdateObjective", { objectiveID = "build" }),
					cancelBuild = action("CancelObjective", { objectiveID = "build" }),
					completeBuild = action("CompleteObjective", { objectiveID = "build" }),
				},
			}, {
				objectives = { build = "completed" },
				activations = { builder = 1, activated = 0, progressed = 1, canceled = 1 },
			})
		end)

		it("never report the activation of an objective that a trigger only ends", function()
			for _, active in ipairs({ true, false }) do
				assertResultInEveryOrder({
					objectives = {
						build = objective({ active = active, onActivated = "activated", onCompleted = "completed" }),
					},
					triggers = {
						builder = onStart({ "completeBuild" }),
						activated = onEvent({}),
						completed = onEvent({}),
					},
					actions = { completeBuild = action("CompleteObjective", { objectiveID = "build" }) },
				}, { activations = { builder = 1, activated = 0, completed = 1 } })
			end
		end)

		it("report every change that a trigger makes to one objective", function()
			local function assertReports(startTriggers, state, reports)
				local build = objective({ count = 2 })
				local triggers, activations = {}, {}
				for triggerID, actionIDs in pairs(startTriggers) do
					triggers[triggerID], activations[triggerID] = onStart(actionIDs), 1
				end
				for eventField, reportCount in pairs(reports) do
					build[eventField] = eventField
					triggers[eventField], activations[eventField] = onEvent({}), reportCount
				end
				assertResultInEveryOrder({
					stage = "start",
					stages = { start = { "build" }, retreat = {} },
					objectives = { build = build },
					triggers = triggers,
					actions = {
						activate = action("ActivateObjective", { objectiveID = "build" }),
						cancel = action("CancelObjective", { objectiveID = "build" }),
						complete = action("CompleteObjective", { objectiveID = "build" }),
						fail = action("FailObjective", { objectiveID = "build" }),
						update = action("UpdateObjective", { objectiveID = "build" }),
						hide = action("HideObjective", { objectiveID = "build" }),
						show = action("ShowObjective", { objectiveID = "build" }),
						enterRetreat = action("ChangeStage", { stageID = "retreat" }),
						enterStart = action("ChangeStage", { stageID = "start" }),
					},
				}, { objectives = { build = state }, activations = activations })
			end

			assertReports({ a = { "cancel", "complete" } }, "completed", { onCanceled = 1, onCompleted = 1 })
			assertReports({ a = { "enterRetreat", "fail" } }, "failed", { onCanceled = 1, onFailed = 1 })
			assertReports({ a = { "cancel", "activate" } }, "active", { onCanceled = 1, onActivated = 1 })
			assertReports(
				{ a = { "enterRetreat", "enterStart", "complete" } },
				"completed",
				{ onCanceled = 1, onActivated = 1, onCompleted = 1 }
			)
			assertReports(
				{ a = { "cancel", "enterRetreat", "enterStart" } },
				"active",
				{ onCanceled = 1, onActivated = 1 }
			)
			assertReports(
				{ a = { "enterStart", "cancel", "enterRetreat", "enterStart" } },
				"active",
				{ onCanceled = 1, onActivated = 1 }
			)
			assertReports({ a = { "update", "update" } }, "completed", { onProgress = 1, onCompleted = 1 })
			assertReports({ a = { "update", "fail" } }, "failed", { onProgress = 1, onFailed = 1 })
			assertReports({ a = { "update", "update" }, b = { "fail" } }, "completed", { onProgress = 1, onFailed = 0 })
			assertReports({ a = { "update" }, b = { "update", "fail" } }, "completed", { onProgress = 1, onFailed = 0 })
			assertReports({ a = { "update" }, b = { "fail", "update" } }, "failed", { onProgress = 1, onCompleted = 0 })
			assertReports({ a = { "hide", "show" } }, "active", { onHidden = 1, onShown = 1 })
			assertReports(
				{ a = { "cancel", "enterStart", "activate" }, b = { "cancel", "activate", "complete" } },
				"completed",
				{ onCanceled = 2, onActivated = 2, onCompleted = 1 }
			)
		end)

		it("activate an objective in the stage that another trigger enters", function()
			assertResultInEveryOrder({
				stage = "start",
				stages = { start = {}, siege = { "defend" } },
				objectives = { defend = objective({ active = false }) },
				triggers = {
					advancer = onStart({ "enterSiege" }),
					restarter = onStart({ "cancelDefend", "activateDefend" }),
				},
				actions = {
					enterSiege = action("ChangeStage", { stageID = "siege" }),
					cancelDefend = action("CancelObjective", { objectiveID = "defend" }),
					activateDefend = action("ActivateObjective", { objectiveID = "defend" }),
				},
			}, { stage = "siege", objectives = { defend = "active" } })
		end)

		it("complete an objective in the stage that a trigger enters again after another trigger leaves it", function()
			assertResultInEveryOrder({
				stage = "start",
				stages = { start = { "build" }, retreat = {} },
				objectives = { build = objective({ onCanceled = "canceled", onCompleted = "completed" }) },
				triggers = {
					a = onStart({ "enterRetreat" }),
					b = onStart({ "enterStart", "completeBuild" }),
					canceled = onEvent({}),
					completed = onEvent({}),
				},
				actions = {
					enterRetreat = action("ChangeStage", { stageID = "retreat" }),
					enterStart = action("ChangeStage", { stageID = "start" }),
					completeBuild = action("CompleteObjective", { objectiveID = "build" }),
				},
			}, {
				stage = "start",
				objectives = { build = "completed" },
				activations = { a = 1, b = 1, canceled = 1, completed = 1 },
			})
		end)

		it("stay in an objective's stage when a later trigger by name enters it after the objective ends", function()
			for otherID, stage in pairs({ first = "finish", third = "siege" }) do
				assertResultInEveryOrder({
					stage = "start",
					stages = { start = {}, siege = { "defend" }, finish = {} },
					objectives = { defend = objective({ active = false, nextStage = "finish" }) },
					triggers = {
						[otherID] = onStart({ "enterSiege" }),
						second = onStart({ "enterSiege", "completeDefend" }),
					},
					actions = {
						enterSiege = action("ChangeStage", { stageID = "siege" }),
						completeDefend = action("CompleteObjective", { objectiveID = "defend" }),
					},
				}, { stage = stage, objectives = { defend = "completed" } })
			end
		end)

		it("stay in the stage that a trigger names after it completes an objective", function()
			assertResultInEveryOrder({
				stage = "start",
				stages = { start = { "build" }, finish = {} },
				objectives = { build = objective({ nextStage = "finish" }) },
				triggers = { builder = onStart({ "completeBuild", "enterStart" }), other = onStart({}) },
				actions = {
					completeBuild = action("CompleteObjective", { objectiveID = "build" }),
					enterStart = action("ChangeStage", { stageID = "start" }),
				},
			}, { stage = "start", objectives = { build = "completed" } })
		end)

		it("end an objective in the same way when a trigger also hides it", function()
			for _, updateActions in ipairs({ { "update" }, { "update", "hide" }, { "hide", "update" } }) do
				assertResultInEveryOrder({
					objectives = { build = objective({ onFailed = "failed", onCompleted = "completed" }) },
					triggers = {
						builder = onStart(updateActions),
						saboteur = onStart({ "fail" }),
						failed = onEvent({}),
						completed = onEvent({}),
					},
					actions = {
						update = action("UpdateObjective", { objectiveID = "build" }),
						hide = action("HideObjective", { objectiveID = "build" }),
						fail = action("FailObjective", { objectiveID = "build" }),
					},
				}, {
					objectives = { build = "completed" },
					activations = { builder = 1, saboteur = 1, failed = 0, completed = 1 },
				})
			end
		end)

		it("end an objective as the first trigger by name does, before and after they change the stage", function()
			for saboteurID, state in pairs({ first = "failed", third = "completed" }) do
				for _, actionLists in ipairs({
					{ { "update" }, { "fail" } },
					{ { "enterFinish", "update" }, { "enterFinish", "fail" } },
				}) do
					assertResultInEveryOrder({
						stage = "start",
						stages = { start = { "build" }, finish = { "build" } },
						objectives = { build = objective({}) },
						triggers = {
							[saboteurID] = onStart(actionLists[2]),
							second = onStart(actionLists[1]),
						},
						actions = {
							enterFinish = action("ChangeStage", { stageID = "finish" }),
							update = action("UpdateObjective", { objectiveID = "build" }),
							fail = action("FailObjective", { objectiveID = "build" }),
						},
					}, { objectives = { build = state } })
				end
			end
		end)

		it("activate an objective again when a trigger leaves its stage and returns", function()
			assertResultInEveryOrder({
				stage = "start",
				stages = { start = { "build" }, retreat = {} },
				objectives = { build = objective({ active = false, canceled = true, onActivated = "activated" }) },
				triggers = {
					restarter = onStart({ "enterRetreat", "enterStart" }),
					other = onStart({}),
					activated = onEvent({}),
				},
				actions = {
					enterRetreat = action("ChangeStage", { stageID = "retreat" }),
					enterStart = action("ChangeStage", { stageID = "start" }),
				},
			}, {
				stage = "start",
				objectives = { build = "active" },
				activations = { restarter = 1, other = 1, activated = 1 },
			})
		end)

		it("test events from an objective's event trigger in the objective's next stage", function()
			local bossKilledInFinish = onUnitKilled("boss")
			bossKilledInFinish.settings.stages = { "finish" }
			assertResultInEveryOrder({
				units = { "boss" },
				stage = "start",
				stages = { start = { "build" }, finish = {} },
				objectives = { build = objective({ nextStage = "finish", onCompleted = "completed" }) },
				triggers = {
					completer = onStart({ "completeBuild" }),
					completed = onEvent({ "destroyBoss" }),
					bossKilled = bossKilledInFinish,
				},
				actions = {
					completeBuild = action("CompleteObjective", { objectiveID = "build" }),
					destroyBoss = action("DestroyUnits", { unitName = "boss" }),
				},
			}, { stage = "finish", activations = { completer = 1, completed = 1, bossKilled = 1 } })
		end)

		it("test an objective's variable with its value after the round that activates the objective", function()
			local onX, onY = onVariable("x", 5), onVariable("y", 5)
			onX.settings.active, onY.settings.active = false, false
			assertResultInEveryOrder({
				variables = { x = 0, y = 5 },
				objectives = {
					reachX = objective({ active = false, atLeast = 5 }),
					reachY = objective({ active = false, atLeast = 5 }),
				},
				objectiveTriggers = { reachX = "onX", reachY = "onY" },
				triggers = {
					writer = onStart({ "setX", "clearY" }),
					activator = onStart({ "activateX", "activateY" }),
					onX = onX,
					onY = onY,
				},
				actions = {
					setX = action("WriteVariable", { key = "x", value = 5 }),
					clearY = action("WriteVariable", { key = "y", value = 0 }),
					activateX = action("ActivateObjective", { objectiveID = "reachX" }),
					activateY = action("ActivateObjective", { objectiveID = "reachY" }),
				},
			}, { activations = { writer = 1, activator = 1, onX = 1, onY = 0 } })
		end)
	end)

	describe("countdowns", function()
		it("never go below zero before the next trigger by name adds time", function()
			for removerID, seconds in pairs({ first = 3, third = 0 }) do
				assertResultInEveryOrder({
					countdowns = { wave = 5 },
					triggers = { [removerID] = onStart({ "remove10" }), second = onStart({ "add3" }) },
					actions = {
						remove10 = action("RemoveTime", { countdownID = "wave", seconds = 10 }),
						add3 = action("AddTime", { countdownID = "wave", seconds = 3 }),
					},
				}, { countdowns = { wave = seconds } })
			end
		end)

		it("keep the time that one trigger's actions leave, when no other trigger changes it", function()
			assertResultInEveryOrder({
				countdowns = { wave = 5 },
				triggers = { both = onStart({ "remove10", "add3" }), other = onStart({}) },
				actions = {
					remove10 = action("RemoveTime", { countdownID = "wave", seconds = 10 }),
					add3 = action("AddTime", { countdownID = "wave", seconds = 3 }),
				},
			}, { countdowns = { wave = 3 } })
		end)

		it("add time to a countdown that another trigger starts only when that trigger is first by name", function()
			for starterID, seconds in pairs({ first = 8, third = 5 }) do
				assertResultInEveryOrder({
					triggers = { [starterID] = onStart({ "start" }), second = onStart({ "add3" }) },
					actions = {
						start = action("AddCountdown", { countdownID = "wave", seconds = 5 }),
						add3 = action("AddTime", { countdownID = "wave", seconds = 3 }),
					},
				}, { countdowns = { wave = seconds } })
			end
		end)

		it("ignore time added to a countdown that another trigger cancels", function()
			assertResultInEveryOrder({
				countdowns = { wave = 5 },
				triggers = { canceler = onStart({ "cancel" }), adder = onStart({ "add3" }) },
				actions = {
					cancel = action("CancelCountdown", { countdownID = "wave" }),
					add3 = action("AddTime", { countdownID = "wave", seconds = 3 }),
				},
			}, { countdowns = {} })
		end)

		it("pause a countdown whose time another trigger sets", function()
			assertResultInEveryOrder({
				countdowns = { wave = 5 },
				triggers = { pauser = onStart({ "pause" }), setter = onStart({ "set20" }) },
				actions = {
					pause = action("PauseCountdown", { countdownID = "wave" }),
					set20 = action("SetTime", { countdownID = "wave", seconds = 20 }),
				},
			}, { countdowns = { wave = 20 }, pausedCountdowns = { wave = true } })
		end)
	end)

	describe("triggers", function()
		it("stay enabled for the round in which another trigger disables them", function()
			assertResultInEveryOrder({
				variables = { x = 0 },
				triggers = { disabler = onStart({ "disable" }), other = onStart({ "addOne" }) },
				actions = {
					disable = action("DisableTrigger", { triggerID = "other" }),
					addOne = action("AddToVariable", { key = "x", amount = 1 }),
				},
			}, { variables = { x = 1 }, inactiveTriggers = { other = true } })
		end)
	end)

	describe("areas", function()
		it("copy an area that another trigger removes only when that trigger is last by name", function()
			for removerID, areas in pairs({ first = {}, third = { copy = 100 } }) do
				assertResultInEveryOrder({
					areas = { base = { x = 0, z = 0, radius = 100 } },
					triggers = { [removerID] = onStart({ "removeBase" }), second = onStart({ "copyBase" }) },
					actions = {
						copyBase = action("AddArea", { areaName = "copy", area = "base" }),
						removeBase = action("RemoveArea", { areaName = "base" }),
					},
				}, { areas = areas })
			end
		end)
	end)

	describe("the end of the game", function()
		it("comes from each trigger that ends it, in the order of their names", function()
			assertResultInEveryOrder({
				triggers = { a = onStart({ "win0" }), b = onStart({ "win1" }) },
				actions = {
					win0 = action("Victory", { allianceNames = { 0 } }),
					win1 = action("Victory", { allianceNames = { 1 } }),
				},
			}, { gameOverWinners = { { 0 }, { 1 } } })
		end)
	end)

	describe("that change the same value", function()
		before_each(function()
			GG.GamePause = {
				Pause = function()
					gameControls.pausedByMission = true
				end,
				Unpause = function()
					gameControls.pausedByMission = false
				end,
			}
		end)

		after_each(function()
			GG.GamePause = nil
		end)

		it("give a variable the value of the last by name that writes it, and what is added after that", function()
			assertResultInEveryOrder({
				variables = { x = 0 },
				triggers = { a = onStart({ "set1" }), b = onStart({ "set2", "addFive" }), c = onStart({ "addOne" }) },
				actions = {
					set1 = action("WriteVariable", { key = "x", value = 1 }),
					set2 = action("WriteVariable", { key = "x", value = 2 }),
					addOne = action("AddToVariable", { key = "x", amount = 1 }),
					addFive = action("AddToVariable", { key = "x", amount = 5 }),
				},
			}, { variables = { x = 8 } })
		end)

		it("enable a trigger when the last by name enables it", function()
			assertResultInEveryOrder({
				triggers = { a = onStart({ "disable" }), b = onStart({ "enable" }), other = onEvent({}) },
				actions = {
					disable = action("DisableTrigger", { triggerID = "other" }),
					enable = action("EnableTrigger", { triggerID = "other" }),
				},
			}, { inactiveTriggers = {} })
		end)

		it("enter the stage of the last by name, and cancel the objectives of the stages before it", function()
			assertResultInEveryOrder({
				stage = "opening",
				stages = { opening = { "guard" }, left = { "goLeft" }, right = { "goRight" } },
				objectives = {
					guard = objective(),
					goLeft = objective({ active = false }),
					goRight = objective({ active = false }),
				},
				triggers = { a = onStart({ "enterLeft" }), b = onStart({ "enterRight" }) },
				actions = {
					enterLeft = action("ChangeStage", { stageID = "left" }),
					enterRight = action("ChangeStage", { stageID = "right" }),
				},
			}, {
				stage = "right",
				objectives = { guard = "canceled", goLeft = "canceled", goRight = "active" },
			})
		end)

		it("pause the game and lock the player input as the last by name does", function()
			assertResultInEveryOrder({
				triggers = { a = onStart({ "unpause", "unlock" }), b = onStart({ "pause", "lock" }) },
				actions = {
					pause = action("Pause", {}),
					lock = action("LockPlayerInput", {}),
					unpause = action("Unpause", {}),
					unlock = action("UnlockPlayerInput", {}),
				},
			}, { gameControls = { pausedByMission = true, playerInputLock = 1 } })
		end)
	end)
end)

describe("mission_api triggers in one frame", function()
	--- Kills the mission's units in one frame, in every order, and checks the parts of each result.
	local function assertResultInEveryKillOrder(mission, expected)
		activationOrder = table.keys(mission.triggers)
		for _, unitIDs in ipairs(getPermutations(table.keys(mission.units))) do
			startMission(mission)
			for _, unitID in ipairs(unitIDs) do
				destroyUnit(unitID)
			end

			local result = getResult()
			local orderLabel = "order: " .. table.concat(unitIDs, ", ")
			for part, value in pairs(expected) do
				assert.are.same({ [part] = value }, { [part] = result[part] }, orderLabel)
			end
		end
	end

	local function onKill(unitName, actions, settings)
		local trigger = table.merge(onUnitKilled(unitName), { actions = actions })
		table.mergeInPlace(trigger.settings, settings or {})
		return trigger
	end

	it("activate in the stage from before the frame, and run in the order of their names", function()
		assertResultInEveryKillOrder({
			variables = { x = 0 },
			stage = "opening",
			stages = { opening = {}, finale = {} },
			units = { "guard", "boss" },
			triggers = {
				first = onKill("guard", { "setX", "leave" }),
				second = onKill("boss", { "useX" }, { stages = { "opening" } }),
			},
			actions = {
				setX = action("WriteVariable", { key = "x", value = 1 }),
				leave = action("ChangeStage", { stageID = "finale" }),
				useX = action("Record", { label = "used", value = { variable = "x" } }),
			},
		}, { variables = { x = 1 }, stage = "finale", recorded = { "used 1" } })
	end)

	it("meet a prerequisite with another event of the frame, in every order", function()
		assertResultInEveryKillOrder({
			units = { "guard", "boss" },
			triggers = {
				guardKilled = onKill("guard", {}),
				bossKilled = onKill("boss", {}, { prerequisites = { "guardKilled" } }),
			},
			actions = {},
		}, { activations = { guardKilled = 1, bossKilled = 1 } })
	end)

	it("never meet a prerequisite with the event that needs it", function()
		assertResultInEveryKillOrder({
			units = { "boss" },
			triggers = {
				firstKill = onKill("boss", {}),
				secondKill = onKill("boss", {}, { prerequisites = { "firstKill" } }),
			},
			actions = {},
		}, { activations = { firstKill = 1, secondKill = 0 } })
	end)

	it("meet a chain of prerequisites with one event for each trigger", function()
		local function assertThirdKillActivations(units, activationCount)
			assertResultInEveryKillOrder({
				units = units,
				triggers = {
					firstKill = onKill("boss", {}, { repeating = false }),
					secondKill = onKill("boss", {}, { repeating = false, prerequisites = { "firstKill" } }),
					thirdKill = onKill("boss", {}, { repeating = false, prerequisites = { "secondKill" } }),
				},
				actions = {},
			}, { activations = { firstKill = 1, secondKill = 1, thirdKill = activationCount } })
		end
		assertThirdKillActivations({ "boss", "boss" }, 0)
		assertThirdKillActivations({ "boss", "boss", "boss" }, 1)
	end)

	it("meet a prerequisite with a count only with that many other events", function()
		local function assertNextKillActivations(units, activationCount)
			local twoKills = onKill("boss", {}, { repeating = false })
			twoKills.count = 2
			assertResultInEveryKillOrder({
				units = units,
				triggers = {
					twoKills = twoKills,
					nextKill = onKill("boss", {}, { repeating = false, prerequisites = { "twoKills" } }),
				},
				actions = {},
			}, { activations = { twoKills = 1, nextKill = activationCount } })
		end
		assertNextKillActivations({ "boss", "boss" }, 0)
		assertNextKillActivations({ "boss", "boss", "boss" }, 1)
	end)

	it("activate a repeating trigger without the event that meets its prerequisite", function()
		assertResultInEveryKillOrder({
			units = { "boss", "boss", "boss" },
			triggers = {
				firstKill = onKill("boss", {}, { repeating = false }),
				laterKill = onKill("boss", {}, { prerequisites = { "firstKill" } }),
			},
			actions = {},
		}, { activations = { firstKill = 1, laterKill = 2 } })
	end)

	it("activate a repeating trigger with the events that meet the fewest of its prerequisites", function()
		local function onKillExcept(unitName, settings)
			local trigger = onKill(nil, {}, settings)
			trigger.parameters.excludeUnit = { { unitName = unitName } }
			return trigger
		end
		assertResultInEveryKillOrder({
			units = { "guard", "scout", "boss" },
			triggers = {
				notBossKilled = onKillExcept("boss", { repeating = false }),
				notScoutKilled = onKillExcept("scout", { repeating = false }),
				anyKilled = onKill(nil, {}, { prerequisites = { "notBossKilled", "notScoutKilled" } }),
			},
			actions = {},
		}, { activations = { notBossKilled = 1, notScoutKilled = 1, anyKilled = 2 } })
	end)

	it("activate a repeating trigger as often as possible, whatever order its prerequisites are listed in", function()
		local unitNames = { { "a", "b" }, { "c", "d" }, { "a", "c" }, { "a", "d" } }
		for _, prerequisites in ipairs({ { "a", "b", "c", "d" }, { "d", "c", "b", "a" } }) do
			activationOrder = { "a", "b", "c", "d", "killed" }
			local killed = onKill(nil, {}, { prerequisites = prerequisites })
			killed.parameters.includeUnit = { teamName = TEAM_ID }
			startMission({
				units = { "first", "second", "third", "fourth" },
				triggers = { a = onKill("a"), b = onKill("b"), c = onKill("c"), d = onKill("d"), killed = killed },
				actions = {},
			})
			for unitID, names in ipairs(unitNames) do
				for _, unitName in ipairs(names) do
					missionApi.Modules.Tracking.TrackUnit(unitName, unitID)
				end
			end
			for unitID = 1, #unitNames do
				destroyUnit(unitID)
			end
			assert.are.equal(2, getResult().activations.killed)
		end
	end)

	it("activate a repeating trigger as often as possible, however many prerequisites it has", function()
		local UNIT_COUNT = 13
		local squads =
			{ { 6, 10 }, { 2, 4, 9 }, { 1, 4 }, { 4, 7, 13 }, { 5, 7, 9 }, { 3, 7, 11 }, { 5, 8, 13 }, { 1, 2, 3 } }
		local unitNames, triggers, prerequisites = {}, {}, {}
		for unitID = 1, UNIT_COUNT do
			unitNames[unitID] = "unit" .. unitID
		end
		for squadIndex in ipairs(squads) do
			prerequisites[squadIndex] = "killed" .. squadIndex
			triggers[prerequisites[squadIndex]] = onKill("squad" .. squadIndex, {})
		end
		triggers.anyKilled = onKill(nil, {}, { prerequisites = prerequisites })
		activationOrder = table.keys(triggers)
		startMission({ units = unitNames, triggers = triggers, actions = {} })
		for squadIndex, unitIDs in ipairs(squads) do
			for _, unitID in ipairs(unitIDs) do
				missionApi.Modules.Tracking.TrackUnit("squad" .. squadIndex, unitID)
			end
		end
		for unitID = 1, UNIT_COUNT do
			destroyUnit(unitID)
		end
		-- Units 3, 4, 5, and 6 are the fewest that include a unit of every squad.
		assert.are.equal(UNIT_COUNT - 4, getResult().activations.anyKilled)
	end)

	it("reach a count with the event that meets the prerequisite, whichever comes first", function()
		local twoKills = onKill(nil, {}, { prerequisites = { "guardKilled" } })
		twoKills.count = 2
		assertResultInEveryKillOrder({
			units = { "guard", "boss" },
			triggers = { guardKilled = onKill("guard", {}), twoKills = twoKills },
			actions = {},
		}, { activations = { guardKilled = 1, twoKills = 1 } })
	end)

	it("meet a prerequisite with a quantity that waits for a prerequisite of the same frame", function()
		local quantity = onVariable("x", 1)
		quantity.settings = { prerequisites = { "guardKilled" } }
		assertResultInEveryKillOrder({
			variables = { x = 1 },
			units = { "guard", "boss" },
			triggers = {
				guardKilled = onKill("guard", {}),
				quantity = quantity,
				bossKilled = onKill("boss", {}, { prerequisites = { "quantity" } }),
			},
			actions = {},
		}, { activations = { guardKilled = 1, quantity = 1, bossKilled = 1 } })
	end)

	it("activate a quantity that meets a prerequisite, even when an action in the same frame changes it", function()
		local quantity = onVariable("x", 1)
		quantity.settings = { prerequisites = { "guardKilled" } }
		assertResultInEveryKillOrder({
			variables = { x = 1 },
			units = { "guard", "boss" },
			triggers = {
				guardKilled = onKill("guard", { "clearX" }),
				quantity = quantity,
				bossKilled = onKill("boss", {}, { prerequisites = { "quantity" } }),
			},
			actions = { clearX = action("WriteVariable", { key = "x", value = 0 }) },
		}, { variables = { x = 0 }, activations = { guardKilled = 1, quantity = 1, bossKilled = 1 } })
	end)

	local function onConstruction(builderName, settings, count)
		return {
			type = "ConstructionStarted",
			parameters = { includeUnit = {}, builderName = builderName },
			settings = settings,
			count = count,
			actions = {},
		}
	end

	local function assistConstruction(builderID, unitID)
		buildees[builderID] = unitID
		gadget:AllowUnitCreation(UNIT_DEF.id, builderID, TEAM_ID, 0, 0, 0, 0)
	end

	it("count a buildee once, however many builders and frames start it", function()
		activationOrder = { "started" }
		local progress
		local started = onConstruction(nil, { repeating = true }, 2)
		started.onProgress = function(occurrences)
			progress = occurrences
		end
		startMission({
			units = { "first", "second", "frame", "otherFrame" },
			triggers = { started = started },
			actions = {},
		})
		assistConstruction(1, 3)
		assistConstruction(2, 3)
		assert.are.equal(0, getResult().activations.started)
		assert.are.equal(1, progress)
		assistConstruction(1, 3)
		assert.are.equal(0, getResult().activations.started)
		assistConstruction(2, 4)
		assert.are.equal(1, getResult().activations.started)
	end)

	it("never activate in a later frame for a buildee that met a prerequisite, whichever comes first", function()
		activationOrder = { "first", "next" }
		for _, builderIDs in ipairs(getPermutations({ 1, 2 })) do
			local first = onConstruction()
			first.parameters.includeUnit = { unitName = "frame" }
			startMission({
				units = { "builder", "otherBuilder", "frame", "otherFrame" },
				triggers = {
					first = first,
					next = onConstruction(nil, { repeating = true, prerequisites = { "first" } }),
				},
				actions = {},
			})
			for _, builderID in ipairs(builderIDs) do
				assistConstruction(builderID, builderID + 2)
			end
			assert.are.same({ first = 1, next = 1 }, getResult().activations)
			assistConstruction(1, 4)
			assistConstruction(2, 3)
			assert.are.same({ first = 1, next = 1 }, getResult().activations)
		end
	end)

	it("activate for each buildee that does not meet the prerequisite, however many builders start them", function()
		activationOrder = { "prerequisite", "started" }
		local function assertStartedActivations(prerequisite, activationCount)
			for _, builderIDs in ipairs(getPermutations({ 1, 2, 3 })) do
				startMission({
					units = { "builder", "builder", "builder", "frame", "otherFrame" },
					triggers = {
						prerequisite = prerequisite,
						started = onConstruction(nil, { repeating = true, prerequisites = { "prerequisite" } }),
					},
					actions = {},
				})
				local buildeeOf = { 4, 4, 5 }
				for _, builderID in ipairs(builderIDs) do
					assistConstruction(builderID, buildeeOf[builderID])
				end
				assert.are.same({ prerequisite = 1, started = activationCount }, getResult().activations)
			end
		end
		local otherFrameStarted = onConstruction()
		otherFrameStarted.parameters.includeUnit = { unitName = "otherFrame" }
		assertStartedActivations(otherFrameStarted, 1)
		assertStartedActivations(onConstruction(nil, nil, 2), 1)
	end)

	it("activate for a finished unit that dies in the same frame, whichever callin comes first", function()
		for _, steps in ipairs(getPermutations({ "finish", "kill" })) do
			activationOrder = { "finished" }
			startMission({
				units = { "frame" },
				triggers = {
					finished = {
						type = "ConstructionFinished",
						parameters = { includeUnit = { unitName = "frame" } },
						actions = {},
					},
				},
				actions = {},
			})
			buildees = { [2] = 1 }
			gadget:UnitCreated(1, UNIT_DEF.id, TEAM_ID)
			for _, step in ipairs(steps) do
				if step == "finish" then
					gadget:UnitFinished(1, UNIT_DEF.id, TEAM_ID)
				else
					destroyUnit(1)
				end
			end
			assert.are.same({ finished = 1 }, getResult().activations)
		end
	end)

	local function onDwell(unitName, settings)
		return {
			type = "UnitDwellLocation",
			parameters = {
				area = { x = 0, z = 0, radius = 1 },
				duration = 1,
				includeUnit = { unitName = unitName, teamName = TEAM_ID },
			},
			settings = settings,
			actions = {},
		}
	end

	it("refuse a unit that dies in the frame its dwell time ends, whichever comes first", function()
		for _, steps in ipairs(getPermutations({ "frame", "kill" })) do
			activationOrder = { "dwelled" }
			startMission({ units = { "scout" }, triggers = { dwelled = onDwell("scout") }, actions = {} })
			unitsInArea = { 1 }
			missionApi.Modules.AreaTracking.UpdateTrackedAreas()
			for _, step in ipairs(steps) do
				if step == "frame" then
					gadget:GameFrame(1)
				else
					destroyUnit(1)
				end
			end
			assert.are.same({ dwelled = 0 }, getResult().activations)
		end
	end)

	it("activate once for two units whose dwell time ends together, when one of them meets the prerequisite", function()
		activationOrder = { "leaderDwelled", "dwelled" }
		for _, unitNames in ipairs(getPermutations({ "leader", "scout" })) do
			startMission({
				units = unitNames,
				triggers = {
					leaderDwelled = onDwell("leader"),
					dwelled = onDwell(nil, { repeating = true, prerequisites = { "leaderDwelled" } }),
				},
				actions = {},
			})
			unitsInArea = { 1, 2 }
			missionApi.Modules.AreaTracking.UpdateTrackedAreas()
			assert.are.same({ leaderDwelled = 1, dwelled = 1 }, getResult().activations)

			unitsInArea = { 1 }
			assert.are.same({ leaderDwelled = 1, dwelled = 1 }, getResult().activations)
		end
	end)

	it("activate for each unit whose dwell time ends, except the one that meets the prerequisite", function()
		for _, order in ipairs(getPermutations({ "firstDwelled", "dwelled" })) do
			activationOrder = order
			startMission({
				units = { "scout", "scout", "scout" },
				triggers = {
					firstDwelled = onDwell("scout"),
					dwelled = onDwell("scout", { repeating = true, prerequisites = { "firstDwelled" } }),
				},
				actions = {},
			})
			unitsInArea = { 1, 2, 3 }
			missionApi.Modules.AreaTracking.UpdateTrackedAreas()
			assert.are.same({ firstDwelled = 1, dwelled = 2 }, getResult().activations)
		end
	end)

	it("count each stay in an area once, also when the trigger becomes active later", function()
		activationOrder = { "dwelled" }
		local dwelled = onDwell(nil, { repeating = true, active = false })
		dwelled.count = 2
		startMission({ units = { "scout", "scout" }, triggers = { dwelled = dwelled }, actions = {} })
		unitsInArea = { 1 }
		missionApi.Modules.AreaTracking.UpdateTrackedAreas()
		endFrame()
		endFrame()
		unitsInArea = { 1, 2 }
		missionApi.Modules.AreaTracking.UpdateTrackedAreas()
		assert.are.same({ dwelled = 0 }, getResult().activations)

		missionApi.Triggers.dwelled.settings.active = true
		assert.are.same({ dwelled = 1 }, getResult().activations)
		assert.are.same({ dwelled = 1 }, getResult().activations)
	end)

	it("activate for a stay that was refused before, when a new stay reaches the prerequisite's count", function()
		local function assertBothActivate(firstUnitID)
			local bothDwelled = onDwell()
			bothDwelled.count = 2
			startMission({
				units = { "scout", "scout" },
				triggers = { bothDwelled = bothDwelled, dwelled = onDwell(nil, { prerequisites = { "bothDwelled" } }) },
				actions = {},
			})
			unitsInArea = { firstUnitID }
			missionApi.Modules.AreaTracking.UpdateTrackedAreas()
			endFrame()
			unitsInArea = { 1, 2 }
			missionApi.Modules.AreaTracking.UpdateTrackedAreas()
			assert.are.same({ bothDwelled = 1, dwelled = 1 }, getResult().activations)
		end
		for _, order in ipairs(getPermutations({ "bothDwelled", "dwelled" })) do
			activationOrder = order
			assertBothActivate(1)
			assertBothActivate(2)
		end
	end)

	it("activate for a unit that enters an area in the frame whose actions change the stage", function()
		activationOrder = { "arrived", "bossKilled" }
		startMission({
			stage = "opening",
			stages = { opening = {}, finale = {} },
			units = { "scout", "boss" },
			triggers = {
				arrived = {
					type = "UnitEnteredLocation",
					parameters = { area = { x = 0, z = 0, radius = 1 }, includeUnit = { unitName = "scout" } },
					settings = { stages = { "opening" } },
					actions = {},
				},
				bossKilled = onKill("boss", { "leave" }),
			},
			actions = { leave = action("ChangeStage", { stageID = "finale" }) },
		})
		unitsInArea = { 1 }
		destroyUnit(2)
		assert.are.same({ arrived = 1, bossKilled = 1 }, getResult().activations)
	end)

	it("meet a prerequisite with any builder of the same buildee", function()
		activationOrder = { "byFirst", "byAny" }
		for _, builders in ipairs(getPermutations({ "first", "second" })) do
			startMission({
				units = { builders[1], builders[2], "frame" },
				triggers = {
					byFirst = onConstruction("first"),
					byAny = onConstruction(nil, { repeating = true, prerequisites = { "byFirst" } }),
				},
				actions = {},
			})
			assistConstruction(1, 3)
			assistConstruction(2, 3)
			assert.are.same({ byFirst = 1, byAny = 1 }, getResult().activations)
		end
	end)

	it("activate once for each buildee, when one of several builders can meet the prerequisite", function()
		activationOrder = { "prerequisite", "started", "startedAfter" }
		startMission({
			units = { "builder", "builder", "builder", "builder", "frame", "frame" },
			triggers = {
				prerequisite = onConstruction(),
				started = onConstruction(nil, { repeating = true }),
				startedAfter = onConstruction(nil, { repeating = true, prerequisites = { "prerequisite" } }),
			},
			actions = {},
		})
		for builderID, unitID in ipairs({ 5, 5, 6, 6 }) do
			assistConstruction(builderID, unitID)
		end
		assert.are.same({ prerequisite = 1, started = 2, startedAfter = 2 }, getResult().activations)
	end)

	it("activate as often in every order of many buildees that each have two builders", function()
		local GROUP_COUNT = 5
		local buildeeCount = 3 * GROUP_COUNT
		local unitNames, sharedBuildeeIDs, unsharedBuildeeIDs = {}, {}, {}
		for index = 1, buildeeCount do
			unitNames[index] = "buildee" .. index
			unitNames[buildeeCount + index] = "maker"
			unitNames[2 * buildeeCount + index] = "helper"
			table.insert(index <= GROUP_COUNT and sharedBuildeeIDs or unsharedBuildeeIDs, index)
		end

		local triggers = { anyStarted = onConstruction() }
		local prerequisites = { "anyStarted" }
		for index, unsharedBuildeeID in ipairs(unsharedBuildeeIDs) do
			local sharedBuildeeID = (index - 1) % GROUP_COUNT + 1
			local pairStarted = onConstruction("maker")
			pairStarted.parameters.excludeUnit = {}
			for unitID = 1, buildeeCount do
				if unitID ~= unsharedBuildeeID and unitID ~= sharedBuildeeID then
					table.insert(pairStarted.parameters.excludeUnit, { unitName = unitNames[unitID] })
				end
			end
			triggers["pairStarted" .. unsharedBuildeeID] = pairStarted
			prerequisites[#prerequisites + 1] = "pairStarted" .. unsharedBuildeeID
		end
		triggers.started = onConstruction("maker", { repeating = true, prerequisites = prerequisites })
		activationOrder = table.keys(triggers)

		local activationCounts = {}
		for _, order in ipairs({ { sharedBuildeeIDs, unsharedBuildeeIDs }, { unsharedBuildeeIDs, sharedBuildeeIDs } }) do
			startMission({ units = unitNames, triggers = triggers, actions = {} })
			for unitID = 1, buildeeCount do
				buildees[2 * buildeeCount + unitID] = unitID
			end
			for _, unitIDs in ipairs(order) do
				for _, unitID in ipairs(unitIDs) do
					gadget:UnitCreated(unitID, UNIT_DEF.id, TEAM_ID, buildeeCount + unitID)
				end
			end
			for unitID = 1, buildeeCount do
				assistConstruction(2 * buildeeCount + unitID, unitID)
			end
			activationCounts[#activationCounts + 1] = getResult().activations.started
		end
		assert.is_true(activationCounts[1] > 0)
		assert.are.equal(activationCounts[1], activationCounts[2])
	end)

	it("refuse a callin whose stage begins with an action in the same frame", function()
		assertResultInEveryKillOrder({
			stage = "opening",
			stages = { opening = {}, finale = {} },
			units = { "guard", "boss" },
			triggers = {
				guardKilled = onKill("guard", { "leave" }),
				bossKilled = onKill("boss", {}, { stages = { "finale" } }),
			},
			actions = { leave = action("ChangeStage", { stageID = "finale" }) },
		}, { stage = "finale", activations = { guardKilled = 1, bossKilled = 0 } })
	end)

	it("refuse a trigger whose prerequisite is inactive, in another stage, or below its count", function()
		local function assertBossKilledRefused(settings, count)
			local guardKilled = onKill("guard", {}, settings)
			guardKilled.count = count
			assertResultInEveryKillOrder({
				stage = "opening",
				stages = { opening = {}, finale = {} },
				units = { "guard", "boss" },
				triggers = {
					guardKilled = guardKilled,
					bossKilled = onKill("boss", {}, { prerequisites = { "guardKilled" } }),
				},
				actions = {},
			}, { activations = { guardKilled = 0, bossKilled = 0 } })
		end
		assertBossKilledRefused({ active = false })
		assertBossKilledRefused({ stages = { "finale" } })
		assertBossKilledRefused(nil, 2)
	end)

	it("refuse two triggers that are prerequisites of each other", function()
		assertResultInEveryKillOrder({
			units = { "guard", "boss" },
			triggers = {
				guardKilled = onKill("guard", {}, { prerequisites = { "bossKilled" } }),
				bossKilled = onKill("boss", {}, { prerequisites = { "guardKilled" } }),
			},
			actions = {},
		}, { activations = { guardKilled = 0, bossKilled = 0 } })
	end)

	it("meet a prerequisite with another unit that enters the area, and never with the same one", function()
		local function onArrival(teamID, settings)
			return {
				type = "UnitEnteredLocation",
				parameters = {
					area = { x = 0, z = 0, radius = 1 },
					includeUnit = { unitName = "scout", teamName = teamID },
				},
				settings = settings,
				actions = {},
			}
		end
		local function assertNextArrivalActivations(unitIDs, teamID, activationCount)
			for _, order in ipairs(getPermutations({ "firstArrival", "nextArrival" })) do
				activationOrder = order
				startMission({
					units = { "scout", "scout" },
					triggers = {
						firstArrival = onArrival(teamID),
						nextArrival = onArrival(nil, { prerequisites = { "firstArrival" } }),
					},
					actions = {},
				})
				unitsInArea = unitIDs
				missionApi.Modules.AreaTracking.UpdateTrackedAreas()
				assert.are.same({ firstArrival = 1, nextArrival = activationCount }, getResult().activations)
			end
		end
		assertNextArrivalActivations({ 1 }, nil, 0)
		assertNextArrivalActivations({ 1 }, TEAM_ID, 0)
		assertNextArrivalActivations({ 1, 2 }, nil, 1)
		assertNextArrivalActivations({ 1, 2 }, TEAM_ID, 1)
	end)

	it("meet a prerequisite with the same unit in another area, and never in the same one", function()
		local function assertLaterActivations(conditionType, laterArea, activationCount)
			local function onUnitInArea(area, settings)
				return {
					type = conditionType,
					parameters = {
						area = area,
						duration = 1,
						includeUnit = { unitName = "scout" },
					},
					settings = settings,
					actions = {},
				}
			end
			for _, order in ipairs(getPermutations({ "earlier", "later" })) do
				activationOrder = order
				startMission({
					units = { "scout" },
					areas = { base = { x = 0, z = 0, radius = 1 } },
					triggers = {
						earlier = onUnitInArea({ x = 0, z = 0, radius = 1 }),
						later = onUnitInArea(laterArea, { prerequisites = { "earlier" } }),
					},
					actions = {},
				})
				unitsInArea = { 1 }
				missionApi.Modules.AreaTracking.UpdateTrackedAreas()
				if conditionType == "UnitLeftLocation" then
					unitsInArea = {}
					missionApi.Modules.AreaTracking.UpdateTrackedAreas()
				end
				assert.are.same({ earlier = 1, later = activationCount }, getResult().activations)
			end
		end
		for _, conditionType in ipairs({ "UnitEnteredLocation", "UnitLeftLocation", "UnitDwellLocation" }) do
			assertLaterActivations(conditionType, { x = 0, z = 0, radius = 1 }, 0)
			assertLaterActivations(conditionType, "base", 0)
			assertLaterActivations(conditionType, { x = 0, z = 0, radius = 2 }, 1)
		end
	end)

	it("meet a prerequisite with another alliance that detects the same unit, and never with the same one", function()
		local function onDetected(allyTeamID, settings)
			return {
				type = "UnitDetected",
				parameters = { sensorAllianceName = allyTeamID, includeUnit = { unitName = "scout" } },
				settings = settings,
				actions = {},
			}
		end
		local function assertLaterActivations(earlierAllyTeam, laterAllyTeam, allyTeamIDs, activationCount)
			for _, order in ipairs(getPermutations({ "earlier", "later" })) do
				activationOrder = order
				startMission({
					units = { "scout" },
					triggers = {
						earlier = onDetected(earlierAllyTeam),
						later = onDetected(laterAllyTeam, { prerequisites = { "earlier" } }),
					},
					actions = {},
				})
				for _, allyTeamID in ipairs(allyTeamIDs) do
					hasVision[allyTeamID] = true
					gadget:UnitEnteredLos(1, TEAM_ID, allyTeamID, UNIT_DEF.id)
				end
				assert.are.same({ earlier = 1, later = activationCount }, getResult().activations)
			end
		end
		assertLaterActivations(1, 1, { 1, 3 }, 0)
		assertLaterActivations(1, 3, { 1, 3 }, 1)
		assertLaterActivations(nil, nil, { 1, 3 }, 0)
		assertLaterActivations(nil, 3, { 3 }, 0)
		assertLaterActivations(nil, 3, { 1, 3 }, 1)
		assertLaterActivations(nil, 3, { 3, 1 }, 1)
		assertLaterActivations(nil, 3, { OWNER_ALLY_TEAM_ID, 3 }, 0)
	end)

	it("meet a prerequisite with the alliance that each detection callin names", function()
		local SENSOR_ALLY_TEAM_ID = 3
		local function start(conditionType)
			local function onDetectionChanged(allyTeamID, settings)
				return {
					type = conditionType,
					parameters = { sensorAllianceName = allyTeamID, includeUnit = { unitName = "scout" } },
					settings = settings,
					actions = {},
				}
			end
			activationOrder = { "earlier", "later" }
			startMission({
				units = { "scout" },
				triggers = {
					earlier = onDetectionChanged(SENSOR_ALLY_TEAM_ID),
					later = onDetectionChanged(nil, { prerequisites = { "earlier" } }),
				},
				actions = {},
			})
		end
		local function assertOneCallin()
			assert.are.same({ earlier = 1, later = 0 }, getResult().activations)
		end

		for _, callinName in ipairs({ "UnitEnteredLos", "UnitEnteredRadar" }) do
			start("UnitDetected")
			hasVision[SENSOR_ALLY_TEAM_ID] = true
			gadget[callinName](gadget, 1, TEAM_ID, SENSOR_ALLY_TEAM_ID, UNIT_DEF.id)
			assertOneCallin()
		end

		for _, callinName in ipairs({ "UnitLeftLos", "UnitLeftRadar" }) do
			start("UnitUndetected")
			hasVision[SENSOR_ALLY_TEAM_ID] = true
			gadget:UnitEnteredLos(1, TEAM_ID, SENSOR_ALLY_TEAM_ID, UNIT_DEF.id)
			endFrame()
			hasVision[SENSOR_ALLY_TEAM_ID] = nil
			gadget[callinName](gadget, 1, TEAM_ID, SENSOR_ALLY_TEAM_ID, UNIT_DEF.id)
			assertOneCallin()
		end

		start("UnitDetected")
		gadget:UnitSeismicPing(0, 0, 0, 1, SENSOR_ALLY_TEAM_ID, 1, UNIT_DEF.id)
		assertOneCallin()

		start("UnitUndetected")
		gadget:UnitSeismicPing(0, 0, 0, 1, SENSOR_ALLY_TEAM_ID, 1, UNIT_DEF.id)
		endFrame()
		for _ = 1, 100 do
			gadget:GameFrame(missionApi.Modules.SeismicContacts.UpdateInterval)
			endFrame()
		end
		assertOneCallin()
	end)

	it("name the alliance that detects a new unit with a dead unit's ID", function()
		local SEISMIC_ALLY_TEAM_ID, VISION_ALLY_TEAM_ID = 1, 3
		local function onSeen(allyTeamID, settings)
			return {
				type = "UnitDetected",
				parameters = {
					sensorAllianceName = allyTeamID,
					sensorTypes = { vision = true },
					includeUnit = { unitName = "scout" },
				},
				settings = settings,
				actions = {},
			}
		end
		activationOrder = { "earlier", "later" }
		startMission({
			units = { "guard" },
			triggers = {
				earlier = onSeen(VISION_ALLY_TEAM_ID),
				later = onSeen(nil, { prerequisites = { "earlier" } }),
			},
			actions = {},
		})
		hasVision[VISION_ALLY_TEAM_ID] = true
		gadget:UnitEnteredLos(1, TEAM_ID, VISION_ALLY_TEAM_ID, UNIT_DEF.id)
		endFrame()
		destroyUnit(1)
		endFrame()

		units = {}
		missionApi.Modules.Tracking.TrackUnit("scout", createUnit(nil, 0, 0, 0, 0, TEAM_ID))
		gadget:UnitSeismicPing(0, 0, 0, 1, SEISMIC_ALLY_TEAM_ID, 1, UNIT_DEF.id)
		gadget:UnitEnteredLos(1, TEAM_ID, VISION_ALLY_TEAM_ID, UNIT_DEF.id)
		assert.are.same({ earlier = 1, later = 0 }, getResult().activations)
	end)

	it("lose the detection of a unit that is given to the only alliance that detected it", function()
		local SENSOR_ALLY_TEAM_ID = 3
		activationOrder = { "undetected" }
		startMission({
			units = { "scout" },
			triggers = {
				undetected = {
					type = "UnitUndetected",
					parameters = { includeUnit = { unitName = "scout" } },
					actions = {},
				},
			},
			actions = {},
		})
		hasVision[SENSOR_ALLY_TEAM_ID] = true
		gadget:UnitEnteredLos(1, TEAM_ID, SENSOR_ALLY_TEAM_ID, UNIT_DEF.id)
		endFrame()
		units[1].allyTeamID = SENSOR_ALLY_TEAM_ID
		gadget:UnitEnteredRadar(1, TEAM_ID, SENSOR_ALLY_TEAM_ID, UNIT_DEF.id)
		assert.are.same({ undetected = 1 }, getResult().activations)
	end)

	it("detect a unit that dies later in the frame, and ignore sensor changes after its death", function()
		local ALLY_TEAM_ID = 3
		local function onDetectionChanged(conditionType)
			return {
				type = conditionType,
				parameters = { includeUnit = { unitName = "scout" } },
				settings = { repeating = true },
				actions = {},
			}
		end
		local function start()
			activationOrder = { "detected", "killed", "undetected" }
			startMission({
				units = { "scout", "guard" },
				triggers = {
					detected = onDetectionChanged("UnitDetected"),
					undetected = onDetectionChanged("UnitUndetected"),
					killed = onKill("scout", {}),
				},
				actions = {},
			})
		end
		local function setVision(hasUnits)
			hasVision[ALLY_TEAM_ID] = hasUnits or nil
			for unitID in ipairs(units) do
				local callinName = hasUnits and "UnitEnteredLos" or "UnitLeftLos"
				gadget[callinName](gadget, unitID, TEAM_ID, ALLY_TEAM_ID, UNIT_DEF.id)
			end
		end

		start()
		setVision(true)
		destroyUnit(1)
		assert.are.same({ detected = 1, killed = 1, undetected = 0 }, getResult().activations)

		start()
		setVision(true)
		destroyUnit(1)
		setVision(false)
		assert.are.same({ detected = 1, killed = 1, undetected = 0 }, getResult().activations)

		start()
		setVision(true)
		endFrame()
		setVision(false)
		destroyUnit(1)
		assert.are.same({ detected = 1, killed = 1, undetected = 1 }, getResult().activations)

		start()
		destroyUnit(1)
		setVision(true)
		assert.are.same({ detected = 0, killed = 1, undetected = 0 }, getResult().activations)
	end)

	it("detect a unit on the team that it leaves later in the frame", function()
		local ALLY_TEAM_ID, NEW_TEAM_ID = 3, 1
		activationOrder = { "detected" }
		startMission({
			units = { "scout" },
			triggers = {
				detected = {
					type = "UnitDetected",
					parameters = { includeUnit = { teamName = TEAM_ID } },
					actions = {},
				},
			},
			actions = {},
		})
		hasVision[ALLY_TEAM_ID] = true
		gadget:UnitEnteredLos(1, TEAM_ID, ALLY_TEAM_ID, UNIT_DEF.id)
		gadget:UnitTaken(1, UNIT_DEF.id, TEAM_ID, NEW_TEAM_ID)
		units[1].teamID = NEW_TEAM_ID
		gadget:UnitGiven(1, UNIT_DEF.id, NEW_TEAM_ID, TEAM_ID)
		assert.are.same({ detected = 1 }, getResult().activations)
	end)

	it("meet a prerequisite with another stay or progress of the same unit, found at the same time", function()
		local function assertLaterActivations(earlier, later, activationCount, finishedCount)
			later.settings = { prerequisites = { "earlier" } }
			for _, order in ipairs(getPermutations({ "earlier", "later" })) do
				activationOrder = order
				startMission({ units = { "silo" }, triggers = { earlier = earlier, later = later }, actions = {} })
				unitsInArea = { 1 }
				missionApi.Modules.AreaTracking.UpdateTrackedAreas()
				gadget:StockpileChanged(1, UNIT_DEF.id, TEAM_ID, 1, 0, finishedCount or 0)
				stockpileProgress = 0.9
				gadget:GameFramePost(15)
				assert.are.equal(1, missionApi.Triggers.earlier.repeatCount)
				assert.are.equal(activationCount, missionApi.Triggers.later.repeatCount)
			end
		end
		local longDwell = onDwell("silo")
		longDwell.parameters.duration = 2
		assertLaterActivations(onDwell("silo"), onDwell("silo"), 0)
		assertLaterActivations(onDwell("silo"), longDwell, 1)

		local function onProgress(progress)
			return {
				type = "StockpileProgress",
				parameters = { progress = progress, includeUnit = { unitName = "silo" } },
				actions = {},
			}
		end
		assertLaterActivations(onProgress(0.5), onProgress(0.5), 0)
		assertLaterActivations(onProgress(0.5), onProgress(0.75), 1)
		assertLaterActivations(onProgress(0.5), onProgress(0.5), 1, 1)
	end)

	it("activate conditions with a variable's value after the frame", function()
		assertResultInEveryKillOrder({
			variables = { x = 0 },
			units = { "guard", "boss" },
			triggers = {
				first = onKill("guard", { "addOne" }),
				second = onKill("boss", { "addOne" }),
				atOne = onVariable("x", 1, 1),
				atTwo = onVariable("x", 2, 2),
			},
			actions = { addOne = action("AddToVariable", { key = "x", amount = 1 }) },
		}, { activations = { first = 1, second = 1, atOne = 0, atTwo = 1 } })
	end)

	it("wait for the end of the frame when their callins arrive before the gadget's GameFrame", function()
		activationOrder = { "writer", "reader" }
		startMission({
			variables = { x = 0 },
			units = { "guard", "boss" },
			triggers = { writer = onKill("guard", { "setX" }), reader = onKill("boss", { "useX" }) },
			actions = {
				setX = action("WriteVariable", { key = "x", value = 1 }),
				useX = action("Record", { label = "used", value = { variable = "x" } }),
			},
		})
		gadget:GameFrame(1)
		gadget:GameFramePost(1)

		destroyUnit(1)
		gadget:GameFrame(2)
		destroyUnit(2)
		assert.are.same({ "used 0" }, getResult().recorded)
	end)

	it("wait for the end of the frame that a player's message comes before", function()
		for _, steps in ipairs(getPermutations({ "click", "kill" })) do
			activationOrder = { "writer", "reader" }
			startMission({
				variables = { x = 0 },
				units = { "boss" },
				triggers = { writer = onStart({ "setX" }), reader = onKill("boss", { "useX" }) },
				actions = {
					setX = action("WriteVariable", { key = "x", value = 1 }),
					useX = action("Record", { label = "used", value = { variable = "x" } }),
				},
			})
			missionApi.Modules.Interface.ReadEvent = function()
				return "TeamDied", 1
			end
			for _, step in ipairs(steps) do
				if step == "click" then
					gadget:RecvLuaMsg("clicked", 0)
				else
					destroyUnit(1)
				end
			end
			local result = getResult()
			assert.are.same({ { "used 0" }, { x = 1 } }, { result.recorded, result.variables })
		end
	end)

	it("wait for the end of a frame that still runs after the mission pauses the game", function()
		activationOrder = { "writer", "reader" }
		startMission({
			variables = { x = 0 },
			units = { "guard", "boss" },
			triggers = { writer = onKill("guard", { "setX" }), reader = onKill("boss", { "useX" }) },
			actions = {
				setX = action("WriteVariable", { key = "x", value = 1 }),
				useX = action("Record", { label = "used", value = { variable = "x" } }),
			},
		})
		gadget:GameFrame(1)
		gamePaused = true
		gadget:GameFramePost(1)

		gadget:GameFrame(2)
		destroyUnit(1)
		destroyUnit(2)
		assert.are.same({ "used 0" }, getResult().recorded)
	end)

	it("activate an enabled quantity in the frame that enables it", function()
		local quantity = onVariable("x", 1)
		quantity.settings = { active = false }
		assertResultInEveryKillOrder({
			variables = { x = 1 },
			units = { "boss" },
			triggers = { killed = onKill("boss", { "enable" }), quantity = quantity },
			actions = { enable = action("EnableTrigger", { triggerID = "quantity" }) },
		}, { activations = { killed = 1, quantity = 1 } })
	end)

	it("activate immediately while the mission pauses the game", function()
		activationOrder = { "killed" }
		startMission({
			variables = { x = 0 },
			units = { "boss" },
			triggers = { killed = onKill("boss", { "addOne" }) },
			actions = { addOne = action("AddToVariable", { key = "x", amount = 1 }) },
		})
		gadget:GameFrame(1)
		gamePaused = true
		gadget:GameFramePost(1)

		destroyUnit(1)
		assert.are.equal(1, missionApi.Variables.x)
	end)

	it("activate in the next frame when another gadget's error skips the end of theirs", function()
		activationOrder = { "killed" }
		startMission({
			variables = { x = 0 },
			units = { "boss" },
			triggers = { killed = onKill("boss", { "addOne" }) },
			actions = { addOne = action("AddToVariable", { key = "x", amount = 1 }) },
		})
		gadget:GameFrame(1)
		destroyUnit(1)
		assert.are.equal(0, missionApi.Variables.x)

		gadget:GameFrame(2)
		assert.are.equal(1, missionApi.Variables.x)
	end)

	it("give a variable the value of the last by name that writes it, whichever callin comes first", function()
		assertResultInEveryKillOrder({
			variables = { x = 0 },
			units = { "guard", "boss" },
			triggers = { a = onKill("guard", { "set1" }), b = onKill("boss", { "set2" }) },
			actions = {
				set1 = action("WriteVariable", { key = "x", value = 1 }),
				set2 = action("WriteVariable", { key = "x", value = 2 }),
			},
		}, { variables = { x = 2 } })
	end)
end)
