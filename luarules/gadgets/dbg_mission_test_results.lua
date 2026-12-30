local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Mission test results",
		desc = "Writes a test mission's test results in a CI test run",
		date = "2026-12-18",
		license = "GNU GPL, v2 or later",
		layer = 2, -- after api_missions sets up GG.MissionAPI
		enabled = true,
	}
end

local SYNC_ACTION = "MissionTestResults"

local function isMissionTestRun()
	local modOptions = Spring.GetModOptions()
	return modOptions.ci_test_run == true and modOptions.missionoptions ~= nil
end

if gadgetHandler:IsSyncedCode() then
	local MissionTestVerdicts = require("common/testing/mission_test_verdicts")

	-- The triggers gadget takes the only callback for variable writes, so the variables are read on a timer.
	local READ_VERDICTS_FRAMES = Game.gameSpeed

	local results = {}

	local function sendResults()
		SendToUnsynced(SYNC_ACTION, Json.encode(MissionTestVerdicts.GetRecords(results)))
	end

	local function readVerdicts(frame)
		return MissionTestVerdicts.RecordVerdicts(results, GG["MissionAPI"].Variables, frame)
	end

	local function onCallFailed(message)
		local frame = Spring.GetGameFrame()
		readVerdicts(frame)
		MissionTestVerdicts.RecordError(results, message, frame)
		sendResults()
	end

	function gadget:GameFrame(frame)
		if frame % READ_VERDICTS_FRAMES == 0 and readVerdicts(frame) then
			sendResults()
		end
	end

	function gadget:GameOver()
		readVerdicts(Spring.GetGameFrame())
		sendResults()
	end

	function gadget:Initialize()
		if not isMissionTestRun() or GG["MissionAPI"] == nil then
			gadgetHandler:RemoveGadget()
			return
		end
		GG["MissionAPI"].Modules.Scheduler.ReportFailedCalls(onCallFailed)
	end
else
	local MochaJSONReporter = require("common/testing/mocha_json_reporter")
	local ModoptionPayload = VFS.Include("common/luaUtilities/modoption_payload.lua")

	-- The headless test runs mount this directory, as dbg_test_runner.lua expects.
	local RESULTS_DIRECTORY = "testlog/"

	local entryPoint ---@type string

	local function framesToMilliseconds(frames)
		return math.floor(frames * 1000 / Game.gameSpeed)
	end

	local function writeTestResults(_, encodedRecords)
		local reporter = MochaJSONReporter:new()
		reporter:startTests()
		for _, record in ipairs(Json.decode(encodedRecords)) do
			reporter:testResult(
				record.testID,
				entryPoint,
				record.result,
				framesToMilliseconds(record.frame),
				record.message
			)
		end
		reporter:endTests(framesToMilliseconds(Spring.GetGameFrame()))

		local missionName = entryPoint:match("([^/]+)%.lua$") or entryPoint
		reporter:report(RESULTS_DIRECTORY .. "results-" .. missionName .. ".json")
	end

	function gadget:Initialize()
		local missionOptions = isMissionTestRun() and ModoptionPayload.Decode(Spring.GetModOptions().missionoptions)
		if not missionOptions then
			gadgetHandler:RemoveGadget()
			return
		end
		entryPoint = missionOptions.entryPoint
		gadgetHandler:AddSyncAction(SYNC_ACTION, writeTestResults)
	end

	function gadget:Shutdown()
		gadgetHandler:RemoveSyncAction(SYNC_ACTION)
	end
end
