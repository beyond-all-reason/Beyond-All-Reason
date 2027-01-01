---
--- Turns camera action parameters into the targets and keyframes WG.cinematicCamera takes.
--- The actions send them through api_mission_camera.lua, unsynced, to LuaUI.
---

local MESSAGE_TYPE = "MissionCameraActionEnded"
local CAMERA_ACTION_ID_PATTERN = "^[1-9]%d*$"

local cameraActionCount = 0
local playingCameraActionID ---@type integer?
local isCameraControlled = false
local onCameraControlChanged ---@type fun(started: boolean)?
local onCameraActionChanged ---@type fun(started: boolean)?

---@param unitName string?
---@param position { x: number, y: number, z: number }?
---@param offset { x: number, y: number, z: number }?
---@param relativeToHeading boolean?
local function buildTarget(unitName, position, offset, relativeToHeading)
	if position then
		return {
			x = position.x,
			y = position.y,
			z = position.z,
			offset = offset,
			relativeToHeading = relativeToHeading,
		}
	end

	-- LuaUI only knows where units in LOS are, so it starts from where synced sees them.
	local unitIDs = GG["MissionAPI"].Modules.UnitQuery.GetMatchingUnits(unitName)
	local x, y, z = Spring.GetUnitArrayCentroid(unitIDs)
	return {
		unitIDs = unitIDs,
		lastX = x,
		lastY = y,
		lastZ = z,
		offset = offset,
		relativeToHeading = relativeToHeading,
	}
end

local function buildKeyframes(keyframes)
	local built = {}
	for i, keyframe in ipairs(keyframes) do
		local offset
		if keyframe.offsetX or keyframe.offsetY or keyframe.offsetZ then
			offset = { x = keyframe.offsetX or 0, y = keyframe.offsetY or 0, z = keyframe.offsetZ or 0 }
		end

		local lookAt
		if keyframe.lookAtPosition or keyframe.lookAtUnitName then
			lookAt = buildTarget(keyframe.lookAtUnitName, keyframe.lookAtPosition)
		end

		built[i] = {
			position = buildTarget(keyframe.unitName, keyframe.position, offset, keyframe.relativeToHeading),
			lookAt = lookAt,
			pitch = keyframe.pitch,
			yaw = keyframe.yaw,
			roll = keyframe.roll,
			fov = keyframe.fov,
			duration = keyframe.duration,
			hold = keyframe.hold,
			easing = keyframe.easing,
			path = keyframe.path,
		}
	end
	return built
end

local function endPlayingCameraAction()
	if playingCameraActionID then
		playingCameraActionID = nil
		if onCameraActionChanged then
			onCameraActionChanged(false)
		end
	end
end

---@return integer cameraActionID
local function startCameraAction()
	endPlayingCameraAction()
	if not isCameraControlled then
		isCameraControlled = true
		if onCameraControlChanged then
			onCameraControlChanged(true)
		end
	end

	cameraActionCount = cameraActionCount + 1
	local cameraActionID = cameraActionCount
	playingCameraActionID = cameraActionID
	if onCameraActionChanged then
		onCameraActionChanged(true)
	end
	return cameraActionID
end

local function endCameraControl()
	endPlayingCameraAction()
	if isCameraControlled then
		isCameraControlled = false
		if onCameraControlChanged then
			onCameraControlChanged(false)
		end
	end
end

---@param cameraActionID integer
local function onCameraActionEnded(cameraActionID)
	if cameraActionID == playingCameraActionID then
		endPlayingCameraAction()
	end
end

local function isCameraActionPlaying()
	return playingCameraActionID ~= nil
end

---@return integer? cameraActionID `nil` unless a player sent the message
local function readCameraActionEnded(payload, playerID)
	local cameraActionIDText = payload:match(CAMERA_ACTION_ID_PATTERN)
	if not cameraActionIDText then
		return
	end

	local spectator = select(3, Spring.GetPlayerInfo(playerID, false))
	if spectator then
		return
	end

	local cameraActionID = tonumber(cameraActionIDText) ---@as integer
	return cameraActionID
end

local function cameraControlChanged(callback)
	onCameraControlChanged = callback
end

local function cameraActionChanged(callback)
	onCameraActionChanged = callback
end

return {
	MessageType = MESSAGE_TYPE,
	BuildTarget = buildTarget,
	BuildKeyframes = buildKeyframes,
	StartCameraAction = startCameraAction,
	EndCameraControl = endCameraControl,
	OnCameraActionEnded = onCameraActionEnded,
	IsCameraActionPlaying = isCameraActionPlaying,
	ReadCameraActionEnded = readCameraActionEnded,
	CameraControlChanged = cameraControlChanged,
	CameraActionChanged = cameraActionChanged,
}
