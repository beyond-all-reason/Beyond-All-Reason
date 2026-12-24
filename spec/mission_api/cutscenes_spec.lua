local MissionSpecEnv = require("mission_api.spec_helper")

describe("mission_api.cutscenes", function()
	---@type table, table, table, fun()?, integer, table, boolean?
	local env, cutscenes, calls, onVideoFinished, frame, params, canSkip

	before_each(function()
		-- Included per test: the module counts the videos playing.
		env = MissionSpecEnv.new({
			includes = {
				["luarules/mission_api/actions_dispatcher.lua"] = {
					Invoke = function(actionID)
						calls[#calls + 1] = "Run " .. actionID
						if actionID == "playBriefing" then
							cutscenes.StartCutscene("briefing")
						elseif actionID == "playIntro" then
							cutscenes.StartCutscene("intro", true)
						elseif actionID == "playOutro" then
							cutscenes.StartCutscene("outro")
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
				local finished
				finished = function()
					if onVideoFinished == finished then
						onVideoFinished = nil
					end
					onFinished()
				end
				onVideoFinished = finished
				if replaced then
					replaced()
				end
			end,
			Stop = function()
				calls[#calls + 1] = "Stop video"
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
			Cutscenes = {
				intro = { videoFile = "videos/intro.webm" },
				outro = { videoFile = "videos/outro.webm" },
				landing = { script = { duration = 2 } },
				briefing = { script = { duration = 2, showRadar = true } },
				free = { script = { duration = 2, lockInput = false } },
				handover = {
					script = {
						duration = 2,
						showRadar = true,
						steps = { { at = 0, actions = { "playBriefing", "after" } } },
					},
				},
				cinema = {
					script = { duration = 2, showRadar = true, steps = { { at = 0, actions = { "playIntro" } } } },
				},
				reel = {
					script = {
						duration = 2,
						showRadar = true,
						steps = { { at = 0, actions = { "playIntro", "playOutro" } } },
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
			Modules = {
				Batch = {
					Run = function(call, ...)
						call(...)
					end,
					Defer = function(call, ...)
						call(...)
					end,
				},
			},
		}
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

		it("plays a video started during another one after it ends", function()
			cutscenes.StartCutscene("intro")
			cutscenes.StartCutscene("outro")
			assert.are.same({ "Pause cutscene", "Play videos/intro.webm" }, calls)

			---@cast onVideoFinished -?
			onVideoFinished()
			assert.are.same({
				"Pause cutscene",
				"Play videos/intro.webm",
				"Unpause cutscene",
				"Pause cutscene",
				"Play videos/outro.webm",
			}, calls)
		end)

		it("keeps the game paused until a video that replaced another one ends", function()
			cutscenes.StartCutscene("reel")
			assert.are.equal("Play videos/outro.webm", calls[#calls])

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

		it("leaves input and radar dots alone with lockInput false", function()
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

		it("plays one started meanwhile after it ends", function()
			cutscenes.StartCutscene("landing")
			cutscenes.StartCutscene("briefing")
			assert.are.same({ "playerInputLock 1", "Hide radar" }, calls)

			cutscenes.Update(160)
			assert.are.same(
				{ "playerInputLock 1", "Hide radar", "playerInputLock 0", "Show radar", "playerInputLock 1" },
				calls
			)
		end)

		it("plays the next one when skipped", function()
			cutscenes.StartCutscene("landing", true)
			cutscenes.StartCutscene("briefing")
			cutscenes.SkipCutscene()
			assert.are.same(
				{ "playerInputLock 1", "Hide radar", "playerInputLock 0", "Show radar", "playerInputLock 1" },
				calls
			)
		end)

		it("waits for a video playing, then plays", function()
			cutscenes.StartCutscene("intro")
			cutscenes.StartCutscene("landing")
			assert.are.same({ "Pause cutscene", "Play videos/intro.webm" }, calls)

			---@cast onVideoFinished -?
			onVideoFinished()
			assert.are.same({
				"Pause cutscene",
				"Play videos/intro.webm",
				"Unpause cutscene",
				"playerInputLock 1",
				"Hide radar",
			}, calls)
		end)

		it("lets a video started meanwhile wait for it", function()
			cutscenes.StartCutscene("landing")
			cutscenes.StartCutscene("intro")
			assert.are.same({ "playerInputLock 1", "Hide radar" }, calls)

			cutscenes.Update(160)
			assert.are.same({
				"playerInputLock 1",
				"Hide radar",
				"playerInputLock 0",
				"Show radar",
				"Pause cutscene",
				"Play videos/intro.webm",
			}, calls)
		end)

		it("plays the ones waiting in the order they were started", function()
			local changes = {}
			cutscenes.CutsceneChanged(function(cutsceneID, started)
				changes[#changes + 1] = cutsceneID .. (started and " started" or " ended")
			end)
			cutscenes.StartCutscene("landing")
			cutscenes.StartCutscene("briefing")
			cutscenes.StartCutscene("free")
			cutscenes.Update(160)
			cutscenes.Update(160)
			assert.are.same({
				"landing started",
				"landing ended",
				"briefing started",
				"briefing ended",
				"free started",
			}, changes)
		end)

		it("keeps a lock the mission set before it", function()
			params.playerInputLock = 1
			cutscenes.StartCutscene("landing")
			cutscenes.Update(160)
			assert.are.equal(1, params.playerInputLock)
		end)

		it("lets Esc skip it only if skippable", function()
			cutscenes.StartCutscene("landing", true)
			assert.is_true(canSkip)
		end)

		it("stays skippable after a video its step started ends", function()
			cutscenes.StartCutscene("cinema", true)
			---@cast onVideoFinished -?
			onVideoFinished()
			assert.is_true(canSkip)
		end)

		it("skips a video its step started first", function()
			cutscenes.StartCutscene("cinema", true)
			cutscenes.SkipCutscene()
			assert.are.same({
				"playerInputLock 1",
				"Run playIntro",
				"Pause cutscene",
				"Play videos/intro.webm skippable",
				"Stop video",
			}, calls)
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

		it("hands over at once to a script its own step starts, and stops its steps", function()
			cutscenes.StartCutscene("handover")
			assert.are.same(
				{ "playerInputLock 1", "Run playBriefing", "playerInputLock 0", "playerInputLock 1" },
				calls
			)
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
