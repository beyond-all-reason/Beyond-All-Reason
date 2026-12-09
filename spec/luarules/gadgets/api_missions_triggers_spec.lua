---@diagnostic disable: undefined-field

local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local MissionSpecEnv = require("mission_api.spec_helper")

local GADGET_PATH = "luarules/gadgets/api_missions_triggers.lua"
local UNITS_OWNED = 7
local OUTPOST = 1
local TURRET = 2

local unitDefs = {
	[OUTPOST] = { id = OUTPOST, name = "outpost", xsize = 2, zsize = 2 },
	[TURRET] = { id = TURRET, name = "turret" },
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
	Game = { squareSize = 8, footprintScale = 2 },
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
			return facing * 16384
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
			settings = { active = true, prerequisites = {}, stages = {}, repeating = true },
			actions = {},
			triggered = false,
			repeatCount = 0,
			occurrences = 0,
			metricSatisfied = false,
		}
	end

	-- The gadget's own activateTrigger counts each firing on the trigger.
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
			settings = { active = true, prerequisites = {}, stages = {}, repeating = true },
			actions = {},
			triggered = false,
			repeatCount = 0,
			occurrences = 0,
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
		assert.are.equal("click,hotkey", rulesParams.missionInterfaceEvents)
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

	it("takes a spectator's event and fires nothing for it", function()
		startMission({ mex = waitsFor(CLICKED, { elementID = "buildmenu.unit.armmex" }) })
		assert.is_true(gadget:RecvLuaMsg("MissionInterfaceEvent:click:buildmenu.unit.armmex", SPECTATOR_ID))
		assert.are.same({}, firedTriggerIDs())
	end)

	it("leaves every other message to the campaign AI's signals", function()
		startMission({ mex = waitsFor(CLICKED, { elementID = "buildmenu.unit.armmex" }) })
		gadget:RecvLuaMsg("CampaignAISignal:1:201:3", PLAYER_ID)
		assert.are.same({ "CampaignAISignal:1:201:3" }, signalsRead)
		assert.are.same({}, firedTriggerIDs())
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
			occurrences = 0,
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
			zoomOut = showsArea({ area = BASE }),
			lookAgain = showsArea({ area = BASE }),
		})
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
