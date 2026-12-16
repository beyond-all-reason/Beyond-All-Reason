local MissionSpecEnv = require("mission_api.spec_helper")

describe("mission_api.cutscenes", function()
	---@type table, table, table, fun()?, integer, table, boolean?
	local env, cutscenes, calls, onVideoFinished, frame, params, canSkip

	before_each(function()
		-- Included per test: the module knows what is playing.
		env = MissionSpecEnv.new({
			includes = {
				["luarules/mission_api/action_invoker.lua"] = {
					Invoke = function(actionID)
						calls[#calls + 1] = "Run " .. actionID
						if actionID == "playBriefing" then
							cutscenes.StartCutscene("briefing")
						end
					end,
				},
			},
		})
		cutscenes = MissionSpecEnv.include(env, "luarules/mission_api/cutscenes.lua")
		calls = {}
		onVideoFinished = nil
		GG.GamePause = {
			Pause = function(source)
				calls[#calls + 1] = "Pause " .. source
			end,
			Unpause = function(source)
				calls[#calls + 1] = "Unpause " .. source
			end,
		}
		GG.VideoPlayback = {
			-- Replacing a video finishes the replaced one, as api_video_playback.lua does.
			Play = function(videoFile, onFinished, skippable)
				local replaced = onVideoFinished --[[@as fun()?]]
				calls[#calls + 1] = "Play " .. videoFile .. (skippable and " skippable" or "")
				onVideoFinished = onFinished
				if replaced then
					replaced()
				end
			end,
			-- Stopping a video finishes it.
			Stop = function()
				local finished = onVideoFinished --[[@as fun()?]]
				calls[#calls + 1] = "Stop video"
				onVideoFinished = nil
				if finished then
					finished()
				end
			end,
		}
		canSkip = nil
		env.SendToUnsynced = function(_, skippable)
			canSkip = skippable
		end
		frame = 100
		params = {}
		env.Spring.GetGameRulesParam = function(name)
			return params[name]
		end
		env.Spring.GetGameFrame = function()
			return frame
		end
		env.Spring.SetGameRulesParam = function(name, value)
			params[name] = value
			calls[#calls + 1] = name .. " " .. value
		end
		GG.MissionRadar = {
			Hide = function()
				calls[#calls + 1] = "Hide radar"
			end,
			Show = function()
				calls[#calls + 1] = "Show radar"
			end,
		}
		GG["MissionAPI"] = {
			Modules = {
				InputLock = MissionSpecEnv.include(env, "luarules/mission_api/input_lock.lua"),
				Scheduler = MissionSpecEnv.include(env, "luarules/mission_api/scheduler.lua"),
			},
			Cutscenes = {
				intro = { videoFile = "videos/intro.webm" },
				outro = { videoFile = "videos/outro.webm" },
				landing = { script = { duration = 2 } },
				briefing = { script = { duration = 2, showRadar = true } },
				free = { script = { duration = 2, lockInput = false, showRadar = true } },
				watched = { script = { duration = 2, lockInput = false } },
				handover = {
					script = {
						duration = 2,
						showRadar = true,
						steps = { { at = 0, actions = { "playBriefing", "after" } } },
					},
				},
				edge = { script = { duration = 2, showRadar = true, steps = { { at = 2, actions = { "last" } } } } },
				staged = {
					script = {
						duration = 2,
						showRadar = true,
						steps = {
							{ at = 1, actions = { "late" } },
							{ at = 0, actions = { "first", "second" } },
							{ at = 1, actions = { "later" } },
						},
					},
				},
			},
		}
		calls = {} -- without the input lock's reset on load
	end)

	after_each(function()
		GG.GamePause = nil
		GG.VideoPlayback = nil
		GG.MissionRadar = nil
		GG["MissionAPI"] = nil
	end)

	describe("StartCutscene", function()
		it("pauses the game, then plays a cutscene video", function()
			cutscenes.StartCutscene("intro")
			assert.are.same({ "Pause cutscene", "Play videos/intro.webm" }, calls)
		end)

		it("unpauses the game when the video ends", function()
			cutscenes.StartCutscene("intro")
			---@cast onVideoFinished -?
			onVideoFinished()
			assert.are.same({ "Pause cutscene", "Play videos/intro.webm", "Unpause cutscene" }, calls)
		end)

		it("keeps the game paused until a video that replaced another one ends", function()
			cutscenes.StartCutscene("intro")
			cutscenes.StartCutscene("outro")
			assert.are.same({ "Pause cutscene", "Play videos/intro.webm", "Play videos/outro.webm" }, calls)

			---@cast onVideoFinished -?
			onVideoFinished()
			assert.are.equal("Unpause cutscene", calls[#calls])
		end)

		it("plays a skippable cutscene's video as skippable", function()
			cutscenes.StartCutscene("intro", true)
			assert.are.same({ "Pause cutscene", "Play videos/intro.webm skippable" }, calls)
		end)

		it("raises before pausing when video playback is unavailable", function()
			GG.VideoPlayback = nil

			local ok, err = pcall(cutscenes.StartCutscene, "intro")

			assert.is_false(ok)
			assert.is_truthy(tostring(err):find("Video playback unavailable", 1, true))
			assert.are.same({}, calls)
		end)
	end)

	describe("a scripted cutscene", function()
		it("locks input and hides radar dots, without a pause", function()
			cutscenes.StartCutscene("landing")
			assert.are.same({ "playerInputLock 1", "Hide radar" }, calls)
		end)

		it("leaves input alone with lockInput false", function()
			cutscenes.StartCutscene("watched")
			assert.are.same({ "Hide radar" }, calls)
		end)

		it("holds nothing with lockInput false and showRadar", function()
			cutscenes.StartCutscene("free")
			cutscenes.Update(160)
			assert.are.same({}, calls)
		end)

		it("leaves radar dots on with showRadar", function()
			cutscenes.StartCutscene("briefing")
			assert.are.same({ "playerInputLock 1" }, calls)
		end)

		it("plays until its duration is up", function()
			cutscenes.StartCutscene("landing")
			cutscenes.Update(159)
			assert.are.same({ "playerInputLock 1", "Hide radar" }, calls)
		end)

		it("hands input and radar dots back when its duration is up", function()
			cutscenes.StartCutscene("landing")
			cutscenes.Update(160)
			assert.are.same({ "playerInputLock 1", "Hide radar", "playerInputLock 0", "Show radar" }, calls)
		end)

		it("ends early when skipped, if skippable", function()
			cutscenes.StartCutscene("landing", true)
			cutscenes.SkipCutscene()
			assert.are.same({ "playerInputLock 1", "Hide radar", "playerInputLock 0", "Show radar" }, calls)
		end)

		it("plays on when skipped, if not skippable", function()
			cutscenes.StartCutscene("landing")
			cutscenes.SkipCutscene()
			assert.are.same({ "playerInputLock 1", "Hide radar" }, calls)
		end)

		it("finishes the one playing when another starts", function()
			cutscenes.StartCutscene("landing")
			cutscenes.StartCutscene("briefing")
			assert.are.same({ "playerInputLock 1", "Hide radar", "Show radar" }, calls)
			cutscenes.Update(160)
			assert.are.equal("playerInputLock 0", calls[#calls])
		end)

		it("leaves the mission's own lock as the mission set it, before or during the scene", function()
			local inputLock = GG["MissionAPI"].Modules.InputLock
			inputLock.Lock("mission")
			cutscenes.StartCutscene("landing")
			cutscenes.Update(160)
			assert.are.equal(1, params.playerInputLock)

			frame = 200
			cutscenes.StartCutscene("landing")
			inputLock.Unlock("mission")
			assert.are.equal(1, params.playerInputLock)
			cutscenes.Update(260)
			assert.are.equal(0, params.playerInputLock)
		end)

		it("lets Esc skip it only if skippable", function()
			cutscenes.StartCutscene("landing", true)
			assert.is_true(canSkip)
		end)

		it("ends when a video starts, and a video when it starts", function()
			local changes = {}
			cutscenes.CutsceneChanged(function(cutsceneID, started)
				changes[#changes + 1] = cutsceneID .. (started and " started" or " ended")
			end)
			cutscenes.StartCutscene("landing")
			cutscenes.StartCutscene("intro", true)
			assert.is_true(canSkip)
			cutscenes.StartCutscene("free")
			assert.are.same({
				"playerInputLock 1",
				"Hide radar",
				"Pause cutscene",
				"playerInputLock 0",
				"Show radar",
				"Play videos/intro.webm skippable",
				"Stop video",
				"Unpause cutscene",
			}, calls)
			assert.are.same({
				"landing started",
				"landing ended",
				"intro started",
				"intro ended",
				"free started",
			}, changes)
		end)

		it("stops a skippable video when skipped", function()
			cutscenes.StartCutscene("intro", true)
			cutscenes.SkipCutscene()
			assert.are.equal("Unpause cutscene", calls[#calls])
			assert.is_false(canSkip)
		end)

		it("runs its steps at 0 s when it starts", function()
			cutscenes.StartCutscene("staged")
			assert.are.same({ "playerInputLock 1", "Run first", "Run second" }, calls)
		end)

		it("waits for a later step's time", function()
			cutscenes.StartCutscene("staged")
			cutscenes.Update(129)
			assert.are.same({ "playerInputLock 1", "Run first", "Run second" }, calls)
		end)

		it("runs a later step once its time comes, in list order", function()
			cutscenes.StartCutscene("staged")
			cutscenes.Update(130)
			assert.are.same({ "playerInputLock 1", "Run first", "Run second", "Run late", "Run later" }, calls)
		end)

		it("runs a step at its duration before it ends", function()
			cutscenes.StartCutscene("edge")
			cutscenes.Update(160)
			assert.are.same({ "playerInputLock 1", "Run last", "playerInputLock 0" }, calls)
		end)

		it("drops the steps left when skipped", function()
			cutscenes.StartCutscene("staged", true)
			cutscenes.SkipCutscene()
			cutscenes.Update(130)
			assert.are.same({ "playerInputLock 1", "Run first", "Run second", "playerInputLock 0" }, calls)
		end)

		it("stops its steps when one starts another script", function()
			cutscenes.StartCutscene("handover")
			assert.are.same({ "playerInputLock 1", "Run playBriefing" }, calls)
		end)

		it("reports its start and its end", function()
			local changes = {}
			cutscenes.CutsceneChanged(function(cutsceneID, started)
				changes[#changes + 1] = cutsceneID .. (started and " started" or " ended")
			end)
			cutscenes.StartCutscene("landing")
			cutscenes.Update(160)
			assert.are.same({ "landing started", "landing ended" }, changes)
		end)
	end)
end)
