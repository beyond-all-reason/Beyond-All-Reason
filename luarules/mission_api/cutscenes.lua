---
--- Cutscenes: a game pause while a video plays, or a scripted control session.
---

local SYNC_ACTION_SKIPPABLE = "MissionCutsceneSkippable"

-- STUB: Scripted control where units act out a script under Lua control is not implemented.
local function startScriptedControl(scriptID)
	Spring.Log(
		"cutscenes.lua",
		LOG.WARNING,
		"[Mission API] Scripted control is not implemented, skipping: " .. scriptID
	)
end

-- A replaced video still calls onVideoFinished, so count the videos and unpause after the last one ends.
local playingVideoCount = 0
local skippablePlayback = false
local playingCutsceneIDs = {} ---@type string[] oldest first
local onCutsceneChanged ---@type fun(cutsceneID: string, started: boolean)?

local function setCanSkip(skippable)
	skippablePlayback = skippable
	SendToUnsynced(SYNC_ACTION_SKIPPABLE, skippable)
end

local function onVideoFinished()
	local cutsceneID = table.remove(playingCutsceneIDs, 1)
	playingVideoCount = playingVideoCount - 1
	if playingVideoCount == 0 then
		setCanSkip(false)
		GG.GamePause.Unpause("cutscene")
	end
	if onCutsceneChanged then
		onCutsceneChanged(cutsceneID, false)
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
		setCanSkip(skippable == true)
		GG.GamePause.Pause("cutscene")
		GG.VideoPlayback.Play(cutscene.videoFile, onVideoFinished, skippable)
		if onCutsceneChanged then
			onCutsceneChanged(cutsceneID, true)
		end
	else
		startScriptedControl(cutscene.script)
	end
end

local function skipCutscene()
	if skippablePlayback and playingVideoCount > 0 then
		GG.VideoPlayback.Stop()
	end
end

local function cutsceneChanged(callback)
	onCutsceneChanged = callback
end

return {
	StartCutscene = startCutscene,
	SkipCutscene = skipCutscene,
	CutsceneChanged = cutsceneChanged,
}
