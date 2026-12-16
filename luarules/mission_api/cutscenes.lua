---
--- Cutscenes: a video the game pauses for, or a scripted scene the mission plays out live.
--- One plays at a time; starting another ends it.
---

local SYNC_ACTION_SKIPPABLE = "MissionCutsceneSkippable"
local SOURCE = "cutscene"

--- What a cutscene holds while it plays, handed over to the next one if that holds it too.
local HOLD_ORDER = { "pause", "input", "radar" }
local HOLDS = {
	pause = {
		take = function()
			GG.GamePause.Pause(SOURCE)
		end,
		release = function()
			GG.GamePause.Unpause(SOURCE)
		end,
	},
	input = {
		take = function()
			GG["MissionAPI"].Modules.InputLock.Lock(SOURCE)
		end,
		release = function()
			GG["MissionAPI"].Modules.InputLock.Unlock(SOURCE)
		end,
	},
	radar = {
		take = function()
			GG.MissionRadar.Hide()
		end,
		release = function()
			GG.MissionRadar.Show()
		end,
	},
}

---@class PlayingCutscene
---@field cutsceneID string
---@field skippable boolean
---@field holds { pause: boolean?, input: boolean?, radar: boolean? }
---@field endFrame integer? of a script; a video ends when its playback does
---@field steps { frame: integer, actions: string[] }[]? of a script
---@field nextStep integer?

local playing ---@type PlayingCutscene?
local onCutsceneChanged ---@type fun(cutsceneID: string, started: boolean)?
local actionInvoker

---@param cutscene PlayingCutscene? nil when nothing plays next
local function setPlaying(cutscene)
	local last = playing
	playing = cutscene
	local held, holds = last and last.holds or {}, cutscene and cutscene.holds or {}
	for _, name in ipairs(HOLD_ORDER) do
		if holds[name] and not held[name] then
			HOLDS[name].take()
		elseif held[name] and not holds[name] then
			HOLDS[name].release()
		end
	end
	SendToUnsynced(SYNC_ACTION_SKIPPABLE, cutscene ~= nil and cutscene.skippable)
	if onCutsceneChanged then
		if last then
			onCutsceneChanged(last.cutsceneID, false)
		end
		if cutscene then
			onCutsceneChanged(cutscene.cutsceneID, true)
		end
	end
end

--- Does nothing for a cutscene another one has replaced.
---@param cutscene PlayingCutscene
local function finishCutscene(cutscene)
	if cutscene == playing then
		setPlaying(nil)
	end
end

local function startVideo(cutsceneID, videoFile, skippable)
	if not GG.VideoPlayback then
		error(
			"[Mission API] Video playback unavailable (api_video_playback.lua gadget not loaded), cannot play: "
				.. videoFile
		)
	end

	local cutscene = { cutsceneID = cutsceneID, skippable = skippable, holds = { pause = true } }
	setPlaying(cutscene)
	GG.VideoPlayback.Play(videoFile, function()
		finishCutscene(cutscene)
	end, skippable)
end

local function framedSteps(steps, startFrame)
	local framed = {}
	for index, step in ipairs(steps or {}) do
		framed[index] = { frame = startFrame + math.ceil(step.at * Game.gameSpeed), actions = step.actions }
	end
	table.sortStable(framed, function(a, b)
		if a.frame ~= b.frame then
			return a.frame < b.frame
		end
	end)
	return framed
end

-- A step that starts another cutscene stops the rest.
local function runSteps(cutscene, frame)
	actionInvoker = actionInvoker or VFS.Include("luarules/mission_api/action_invoker.lua")
	local steps = cutscene.steps
	while playing == cutscene and cutscene.nextStep <= #steps and steps[cutscene.nextStep].frame <= frame do
		local step = steps[cutscene.nextStep]
		cutscene.nextStep = cutscene.nextStep + 1
		for _, actionID in ipairs(step.actions) do
			if playing ~= cutscene then
				return
			end
			actionInvoker.Invoke(actionID)
		end
	end
end

local function hasStepDue(cutscene, frame)
	local step = cutscene.steps[cutscene.nextStep]
	return step ~= nil and step.frame <= frame
end

local function startScript(cutsceneID, script, skippable)
	if playing and not playing.endFrame then
		GG.VideoPlayback.Stop()
	end
	local frame = Spring.GetGameFrame()
	local cutscene = {
		cutsceneID = cutsceneID,
		skippable = skippable,
		holds = { input = script.lockInput ~= false, radar = script.showRadar ~= true },
		endFrame = frame + math.ceil(script.duration * Game.gameSpeed),
		steps = framedSteps(script.steps, frame),
		nextStep = 1,
	}
	setPlaying(cutscene)
	-- after the starting trigger's actions, and isolated from them
	GG["MissionAPI"].Modules.Scheduler.Defer(runSteps, cutscene, frame)
end

local function startCutscene(cutsceneID, skippable)
	local cutscene = GG["MissionAPI"].Cutscenes[cutsceneID]
	if cutscene.videoFile ~= nil then
		startVideo(cutsceneID, cutscene.videoFile, skippable == true)
	else
		startScript(cutsceneID, cutscene.script, skippable == true)
	end
end

local function skipCutscene()
	if not (playing and playing.skippable) then
		return
	end
	if playing.endFrame then
		finishCutscene(playing)
	else
		GG.VideoPlayback.Stop()
	end
end

local function update(frame)
	local cutscene = playing
	if not (cutscene and cutscene.endFrame) then
		return
	end
	if hasStepDue(cutscene, frame) then
		GG["MissionAPI"].Modules.Scheduler.HandleEvent(runSteps, cutscene, frame)
	end
	if frame >= cutscene.endFrame then
		finishCutscene(cutscene)
	end
end

local function cutsceneChanged(callback)
	onCutsceneChanged = callback
end

return {
	StartCutscene = startCutscene,
	SkipCutscene = skipCutscene,
	CutsceneChanged = cutsceneChanged,
	Update = update,
}
