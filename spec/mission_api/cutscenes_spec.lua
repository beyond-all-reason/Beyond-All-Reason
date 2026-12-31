local MissionSpecEnv = require("mission_api.spec_helper")

describe("mission_api.cutscenes", function()
	---@type table, table, table, fun()?, integer, table, integer?
	local env, cutscenes, calls, onVideoFinished, frame, params, skipID

	before_each(function()
		-- Included per test: the module knows what is playing.
		env = MissionSpecEnv.new()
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
		skipID = nil
		env.SendToUnsynced = function(_, playID)
			skipID = playID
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

		it("plays a video started during another one after it ends, without a gap in the pause", function()
			cutscenes.StartCutscene("intro")
			cutscenes.StartCutscene("outro")
			assert.are.same({ "Pause cutscene", "Play videos/intro.webm" }, calls)

			---@cast onVideoFinished -?
			onVideoFinished()
			assert.are.same({ "Pause cutscene", "Play videos/intro.webm", "Play videos/outro.webm" }, calls)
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
		local function updateAt(newFrame)
			frame = newFrame
			cutscenes.Update(frame)
		end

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
			cutscenes.SkipCutscene(skipID)
			assert.are.same({ "playerInputLock 1", "Hide radar", "playerInputLock 0", "Show radar" }, calls)
		end)

		it("plays on when skipped, if not skippable", function()
			cutscenes.StartCutscene("landing")
			cutscenes.SkipCutscene(1)
			assert.are.same({ "playerInputLock 1", "Hide radar" }, calls)
		end)

		it("plays one started meanwhile after it ends, input locked throughout", function()
			cutscenes.StartCutscene("landing")
			cutscenes.StartCutscene("briefing")
			assert.are.same({ "playerInputLock 1", "Hide radar" }, calls)

			updateAt(160)
			assert.are.same({ "playerInputLock 1", "Hide radar", "Show radar" }, calls)
			updateAt(220)
			assert.are.equal("playerInputLock 0", calls[#calls])
		end)

		it("plays the next one when skipped", function()
			cutscenes.StartCutscene("landing", true)
			cutscenes.StartCutscene("intro")
			cutscenes.SkipCutscene(skipID)
			assert.are.same({
				"playerInputLock 1",
				"Hide radar",
				"Pause cutscene",
				"playerInputLock 0",
				"Show radar",
				"Play videos/intro.webm",
			}, calls)
		end)

		it("keeps a waiting one from a skip meant for the one before it", function()
			cutscenes.StartCutscene("landing", true)
			cutscenes.StartCutscene("briefing", true)
			local firstID = skipID
			cutscenes.SkipCutscene(firstID)
			cutscenes.SkipCutscene(firstID)
			assert.are.same({ "playerInputLock 1", "Hide radar", "Show radar" }, calls)
			cutscenes.SkipCutscene(skipID)
			assert.are.equal("playerInputLock 0", calls[#calls])
		end)

		it("can skip a waiting one only if it was started as skippable", function()
			cutscenes.StartCutscene("landing")
			cutscenes.StartCutscene("intro", true)
			cutscenes.StartCutscene("briefing")
			assert.is_falsy(skipID)
			updateAt(160)
			assert.are.equal("Play videos/intro.webm skippable", calls[#calls])
			assert.is_truthy(skipID)
			cutscenes.SkipCutscene(skipID)
			assert.is_falsy(skipID)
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

		it("plays the ones waiting in the order they were started", function()
			local changes = {}
			cutscenes.CutsceneChanged(function(cutsceneID, started)
				changes[#changes + 1] = cutsceneID .. (started and " started" or " ended")
			end)
			cutscenes.StartCutscene("landing")
			cutscenes.StartCutscene("briefing")
			cutscenes.StartCutscene("free")
			updateAt(160)
			updateAt(220)
			assert.are.same({
				"landing started",
				"landing ended",
				"briefing started",
				"briefing ended",
				"free started",
			}, changes)
		end)

		it("goes on to the next one when one waiting cannot play", function()
			cutscenes.StartCutscene("landing")
			cutscenes.StartCutscene("intro")
			cutscenes.StartCutscene("briefing")
			GG.VideoPlayback = nil
			local logged ---@type string?
			env.Spring.Log = function(_, _, message)
				logged = message
			end
			updateAt(160)
			assert.is_truthy(logged and logged:find("Video playback unavailable", 1, true))
			assert.are.same({ "playerInputLock 1", "Hide radar", "Show radar" }, calls)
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
			assert.is_truthy(skipID)
		end)

		it("stops a skippable video when skipped", function()
			cutscenes.StartCutscene("intro", true)
			cutscenes.SkipCutscene(skipID)
			assert.are.equal("Unpause cutscene", calls[#calls])
			assert.is_falsy(skipID)
		end)

		describe("ticks", function()
			local ticks

			before_each(function()
				ticks = {}
				cutscenes.CutsceneTicked(function(cutsceneID, framesElapsed)
					ticks[#ticks + 1] = cutsceneID .. " " .. framesElapsed
				end)
			end)

			it("from 0 when it starts", function()
				cutscenes.StartCutscene("briefing")
				assert.are.same({ "briefing 0" }, ticks)
			end)

			it("once for the frame it starts on", function()
				cutscenes.StartCutscene("briefing")
				cutscenes.Update(100)
				assert.are.same({ "briefing 0" }, ticks)
			end)

			it("with the frames since its start, up to its last before it ends", function()
				cutscenes.CutsceneChanged(function(cutsceneID, started)
					ticks[#ticks + 1] = cutsceneID .. (started and " started" or " ended")
				end)
				cutscenes.StartCutscene("briefing")
				cutscenes.Update(159)
				cutscenes.Update(160)
				cutscenes.Update(161)
				assert.are.same(
					{ "briefing started", "briefing 0", "briefing 59", "briefing 60", "briefing ended" },
					ticks
				)
			end)

			it("no more once skipped", function()
				cutscenes.StartCutscene("briefing", true)
				cutscenes.SkipCutscene(skipID)
				cutscenes.Update(130)
				assert.are.same({ "briefing 0" }, ticks)
			end)

			it("from 0 again for one that waited, on the frame it takes over", function()
				cutscenes.StartCutscene("landing")
				cutscenes.StartCutscene("briefing")
				updateAt(160)
				updateAt(161)
				assert.are.same({ "landing 0", "landing 60", "briefing 0", "briefing 1" }, ticks)
			end)

			it("not at all for a video", function()
				cutscenes.StartCutscene("intro")
				cutscenes.Update(130)
				assert.are.same({}, ticks)
			end)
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
