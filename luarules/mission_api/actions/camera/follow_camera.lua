local ParameterTypes = GG['MissionAPI'].Modules.ParameterTypes.Types

-- Follows a unit (the middle of the group when several share the name) or watches a position.
local function followCamera(unitName, position, distance, pitch, yaw, fov, duration, transitionDuration, easing, smoothing, ending, restoreSlot, restoreDuration, restoreEasing, releaseDuration, releaseEasing, clock)
	local cameraActionID = GG['MissionAPI'].Modules.Camera.StartCameraAction()
	SendToUnsynced('MissionCameraFollow', {
		cameraActionID = cameraActionID,
		target = GG['MissionAPI'].Modules.Camera.BuildTarget(unitName, position),
		distance = distance,
		pitch = pitch,
		yaw = yaw,
		fov = fov,
		duration = duration,
		transitionDuration = transitionDuration,
		easing = easing,
		smoothing = smoothing,
		ending = ending,
		restoreSlot = restoreSlot,
		restoreDuration = restoreDuration,
		restoreEasing = restoreEasing,
		releaseDuration = releaseDuration,
		releaseEasing = releaseEasing,
		clock = clock,
	})
end

return {
	{
		type = 'FollowCamera',
		parameters = {
			{ name = 'unitName',           required = false, type = ParameterTypes.UnitName },
			{ name = 'position',           required = false, type = ParameterTypes.Position },
			{ name = 'distance',           required = false, type = ParameterTypes.Quantity },     -- elmos
			{ name = 'pitch',              required = false, type = ParameterTypes.Number },       -- degrees, 0 = level, 90 = straight down
			{ name = 'yaw',                required = false, type = ParameterTypes.Number },       -- degrees, compass bearing
			{ name = 'fov',                required = false, type = ParameterTypes.Number },       -- degrees, vertical
			{ name = 'duration',           required = false, type = ParameterTypes.Quantity },     -- seconds; none: until the next camera action
			{ name = 'transitionDuration', required = false, type = ParameterTypes.Quantity },     -- seconds to blend in from the current view
			{ name = 'easing',             required = false, type = ParameterTypes.CameraEasing }, -- of that blend
			{ name = 'smoothing',          required = false, type = ParameterTypes.Quantity },     -- seconds for the lag behind the target to halve, 0 = none
			{ name = 'ending',             required = false, type = ParameterTypes.CameraSequenceEnd }, -- after the duration, so with one only
			{ name = 'restoreSlot',        required = false, type = ParameterTypes.String },       -- SaveCamera slot for ending = 'restore'
			{ name = 'restoreDuration',    required = false, type = ParameterTypes.Quantity },     -- seconds
			{ name = 'restoreEasing',      required = false, type = ParameterTypes.CameraEasing },
			{ name = 'releaseDuration',    required = false, type = ParameterTypes.Quantity },     -- seconds to ease back into the player's camera for ending = 'release'
			{ name = 'releaseEasing',      required = false, type = ParameterTypes.CameraEasing },
			{ name = 'clock',              required = false, type = ParameterTypes.CameraClock },  -- 'real' (default): real seconds, also while paused; 'game': game seconds
			requiresOneOf = { 'unitName', 'position' },
		},
		actionFunction = followCamera,
	}
}
