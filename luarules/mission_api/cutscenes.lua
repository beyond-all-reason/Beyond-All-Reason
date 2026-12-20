---
--- Cutscenes: a game pause while a video plays, or a scripted scene the mission plays out live.
---

local SYNC_ACTION_SKIPPABLE = "MissionCutsceneSkippable"

-- The Player Input Lock widget follows this game rules param on every client.
local INPUT_LOCK_PARAM = "playerInputLock"

-- A replaced video still calls onVideoFinished, so count the videos and unpause after the last one ends.
local playingVideoCount = 0
local videoSkippable = false
local playingCutsceneIDs = {} ---@type string[] oldest first
local onCutsceneChanged ---@type fun(cutsceneID: string, started: boolean)?

---@type { cutsceneID: string, endFrame: integer, skippable: boolean, lockInput: boolean, hideRadar: boolean, lockBefore: any }?
local playingScript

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

-- Runs unpaused; a new script ends the one playing.
local function startScript(cutsceneID, script, skippable)
	finishScript()
	playingScript = {
		cutsceneID = cutsceneID,
		endFrame = Spring.GetGameFrame() + math.ceil(script.duration * Game.gameSpeed),
		skippable = skippable == true,
		lockInput = script.lockInput ~= false,
		-- radar dots hide only while input is locked
		hideRadar = script.lockInput ~= false and script.showRadar ~= true,
		-- a lock the mission set before the scene stays after it
		lockBefore = Spring.GetGameRulesParam(INPUT_LOCK_PARAM) or 0,
	}
	if playingScript.lockInput then
		Spring.SetGameRulesParam(INPUT_LOCK_PARAM, 1)
	end
	if playingScript.hideRadar then
		GG.MissionRadar.Hide()
	end
	sendCanSkip()
	if onCutsceneChanged then
		onCutsceneChanged(cutsceneID, true)
	end
end

local function startCutscene(cutsceneID, skippable)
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

local function skipCutscene()
	if playingVideoCount > 0 then
		if videoSkippable then
			GG.VideoPlayback.Stop()
		end
	elseif playingScript and playingScript.skippable then
		finishScript()
	end
end

local function update(frame)
	if playingScript and frame >= playingScript.endFrame then
		finishScript()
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
