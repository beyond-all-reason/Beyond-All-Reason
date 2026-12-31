---
--- Cutscenes: a video the game pauses for, or a scripted scene the mission plays out live.
--- One plays at a time; one started meanwhile waits its turn.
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
---@field playID integer tells a skip meant for this one from one that comes after its end
---@field skippable boolean
---@field holds { pause: boolean?, input: boolean?, radar: boolean? }
---@field startFrame integer? of a script
---@field endFrame integer? of a script; a video ends when its playback does

local playing ---@type PlayingCutscene?
local onCutsceneChanged ---@type fun(cutsceneID: string, started: boolean)?
local onCutsceneTick ---@type fun(cutsceneID: string, framesElapsed: integer)?
local queue = {} ---@type { cutsceneID: string, skippable: boolean }[] oldest first
local playCount = 0
local playCutscene ---@type fun(cutsceneID: string, skippable: boolean)

---@param cutscene PlayingCutscene? nil when nothing plays next
local function setPlaying(cutscene)
	local last = playing
	playing = cutscene
	if cutscene then
		playCount = playCount + 1
		cutscene.playID = playCount
	end
	local held, holds = last and last.holds or {}, cutscene and cutscene.holds or {}
	for _, name in ipairs(HOLD_ORDER) do
		if holds[name] and not held[name] then
			HOLDS[name].take()
		elseif held[name] and not holds[name] then
			HOLDS[name].release()
		end
	end
	SendToUnsynced(SYNC_ACTION_SKIPPABLE, cutscene and cutscene.skippable and cutscene.playID or false)
	if onCutsceneChanged then
		if last then
			onCutsceneChanged(last.cutsceneID, false)
		end
		if cutscene then
			onCutsceneChanged(cutscene.cutsceneID, true)
		end
	end
end

--- The next in the queue takes over directly, so what both hold is never let go between them.
---@param cutscene PlayingCutscene
local function finishCutscene(cutscene)
	if cutscene ~= playing then
		return
	end
	local entry = table.remove(queue, 1)
	if not entry then
		setPlaying(nil)
		return
	end
	GG["MissionAPI"].Modules.Scheduler.HandleEvent(playCutscene, entry.cutsceneID, entry.skippable)
	if cutscene == playing then -- the next one failed to start
		finishCutscene(cutscene)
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

local function tick(cutscene, frame)
	if onCutsceneTick then
		onCutsceneTick(cutscene.cutsceneID, frame - cutscene.startFrame)
	end
end

local function startScript(cutsceneID, script, skippable)
	local frame = Spring.GetGameFrame()
	local cutscene = {
		cutsceneID = cutsceneID,
		skippable = skippable,
		holds = { input = script.lockInput ~= false, radar = script.showRadar ~= true },
		startFrame = frame,
		endFrame = frame + math.ceil(script.duration * Game.gameSpeed),
	}
	setPlaying(cutscene)
	tick(cutscene, frame)
end

playCutscene = function(cutsceneID, skippable)
	local cutscene = GG["MissionAPI"].Cutscenes[cutsceneID]
	if cutscene.videoFile ~= nil then
		startVideo(cutsceneID, cutscene.videoFile, skippable)
	else
		startScript(cutsceneID, cutscene.script, skippable)
	end
end

local function startCutscene(cutsceneID, skippable)
	if playing then
		queue[#queue + 1] = { cutsceneID = cutsceneID, skippable = skippable == true }
	else
		playCutscene(cutsceneID, skippable == true)
	end
end

---@param playID integer?
local function skipCutscene(playID)
	if not (playing and playing.skippable and playing.playID == playID) then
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
	if frame > cutscene.startFrame then
		tick(cutscene, frame)
	end
	if frame >= cutscene.endFrame then
		finishCutscene(cutscene)
	end
end

local function cutsceneChanged(callback)
	onCutsceneChanged = callback
end

---Calls `callback(cutsceneID, framesElapsed)` on each frame of a script, from 0 to its last.
local function cutsceneTicked(callback)
	onCutsceneTick = callback
end

return {
	StartCutscene = startCutscene,
	SkipCutscene = skipCutscene,
	CutsceneChanged = cutsceneChanged,
	CutsceneTicked = cutsceneTicked,
	Update = update,
}
