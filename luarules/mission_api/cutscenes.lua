---
--- Cutscenes: a game pause while a video plays, or a scripted scene the mission plays out live.
--- One plays at a time; one started meanwhile waits its turn, unless the playing scene's own step starts it.
---

local SYNC_ACTION_SKIPPABLE = "MissionCutsceneSkippable"

-- The Player Input Lock widget follows this game rules param on every client.
local INPUT_LOCK_PARAM = "playerInputLock"

-- A replaced video still calls onVideoFinished, so count the videos and unpause after the last one ends.
local playingVideoCount = 0
local videoSkippable = false
local playingCutsceneIDs = {} ---@type string[] oldest first
local onCutsceneChanged ---@type fun(cutsceneID: string, started: boolean)?

---@class PlayingCutsceneScript
---@field cutsceneID string
---@field endFrame integer
---@field skippable boolean
---@field lockInput boolean
---@field hideRadar boolean
---@field lockBefore any
---@field steps { frame: integer, actions: string[] }[]
---@field nextStep integer

local playingScript ---@type PlayingCutsceneScript?
-- The script whose step is running its actions.
local stepScript ---@type PlayingCutsceneScript?
local queue = {} ---@type { cutsceneID: string, skippable: boolean? }[] oldest first
local playNext ---@type fun()

local actionsDispatcher

-- Esc skips what is on screen: a video over a script.
local function sendCanSkip()
	local canSkip
	if playingVideoCount > 0 then
		canSkip = videoSkippable
	else
		canSkip = playingScript ~= nil and playingScript.skippable
	end
	SendToUnsynced(SYNC_ACTION_SKIPPABLE, canSkip)
end

local function onVideoFinished()
	local cutsceneID = table.remove(playingCutsceneIDs, 1)
	playingVideoCount = playingVideoCount - 1
	if playingVideoCount == 0 then
		videoSkippable = false
		GG.GamePause.Unpause("cutscene")
	end
	sendCanSkip()
	if onCutsceneChanged then
		onCutsceneChanged(cutsceneID, false)
	end
	playNext()
end

local function finishScript()
	local script = playingScript
	if not script then
		return
	end
	playingScript = nil
	if script.lockInput then
		Spring.SetGameRulesParam(INPUT_LOCK_PARAM, script.lockBefore)
	end
	if script.hideRadar then
		GG.MissionRadar.Show()
	end
	sendCanSkip()
	if onCutsceneChanged then
		onCutsceneChanged(script.cutsceneID, false)
	end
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

-- A step that starts another script stops the rest.
local function runSteps(script, frame)
	actionsDispatcher = actionsDispatcher or VFS.Include("luarules/mission_api/actions_dispatcher.lua")
	local steps = script.steps
	while playingScript == script and script.nextStep <= #steps and steps[script.nextStep].frame <= frame do
		local step = steps[script.nextStep]
		script.nextStep = script.nextStep + 1
		for _, actionID in ipairs(step.actions) do
			if playingScript ~= script then
				return
			end
			stepScript = script
			local ok, err = pcall(actionsDispatcher.Invoke, actionID)
			stepScript = nil
			if not ok then
				error(err, 0)
			end
		end
	end
end

local function hasStepDue(script, frame)
	local step = script.steps[script.nextStep]
	return step ~= nil and step.frame <= frame
end

-- Runs unpaused; a new script ends the one playing.
local function startScript(cutsceneID, script, skippable)
	finishScript()
	local frame = Spring.GetGameFrame()
	playingScript = {
		cutsceneID = cutsceneID,
		endFrame = frame + math.ceil(script.duration * Game.gameSpeed),
		skippable = skippable == true,
		lockInput = script.lockInput ~= false,
		-- radar dots hide only while input is locked
		hideRadar = script.lockInput ~= false and script.showRadar ~= true,
		-- a lock the mission set before the scene stays after it
		lockBefore = Spring.GetGameRulesParam(INPUT_LOCK_PARAM) or 0,
		steps = framedSteps(script.steps, frame),
		nextStep = 1,
	}
	if playingScript.lockInput then
		Spring.SetGameRulesParam(INPUT_LOCK_PARAM, 1)
	end
	if playingScript.hideRadar then
		GG.MissionRadar.Hide()
	end
	sendCanSkip()
	local started = playingScript
	if onCutsceneChanged then
		onCutsceneChanged(cutsceneID, true)
	end
	-- after the starting trigger's actions, and isolated from them
	GG["MissionAPI"].Modules.Batch.Defer(runSteps, started, frame)
end

local function playCutscene(cutsceneID, skippable)
	local cutscene = GG["MissionAPI"].Cutscenes[cutsceneID]
	if cutscene.videoFile ~= nil then
		if not GG.VideoPlayback then
			error(
				"[Mission API] Video playback unavailable (api_video_playback.lua gadget not loaded), cannot play: "
					.. cutscene.videoFile
			)
		end

		playingVideoCount = playingVideoCount + 1
		playingCutsceneIDs[#playingCutsceneIDs + 1] = cutsceneID
		videoSkippable = skippable == true
		sendCanSkip()
		GG.GamePause.Pause("cutscene")
		GG.VideoPlayback.Play(cutscene.videoFile, onVideoFinished, skippable)
		if onCutsceneChanged then
			onCutsceneChanged(cutsceneID, true)
		end
	else
		startScript(cutsceneID, cutscene.script, skippable)
	end
end

local function isPlaying()
	return playingVideoCount > 0 or playingScript ~= nil
end

playNext = function()
	if isPlaying() or #queue == 0 then
		return
	end
	local entry = table.remove(queue, 1)
	playCutscene(entry.cutsceneID, entry.skippable)
end

local function startCutscene(cutsceneID, skippable)
	if stepScript ~= nil and stepScript == playingScript then
		playCutscene(cutsceneID, skippable)
	else
		queue[#queue + 1] = { cutsceneID = cutsceneID, skippable = skippable }
		playNext()
	end
end

local function skipCutscene()
	if playingVideoCount > 0 then
		if videoSkippable then
			GG.VideoPlayback.Stop()
		end
	elseif playingScript and playingScript.skippable then
		finishScript()
		playNext()
	end
end

local function update(frame)
	local script = playingScript
	if not script then
		return
	end
	if hasStepDue(script, frame) then
		GG["MissionAPI"].Modules.Batch.Run(runSteps, script, frame)
	end
	if playingScript == script and frame >= script.endFrame then
		finishScript()
		playNext()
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
