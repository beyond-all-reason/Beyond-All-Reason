local devUI = BAR.Utilities.ShowDevUI()
local isSinglePlayer = BAR.Utilities.Gametype.IsSinglePlayer()
local isSpectator = Spring.GetSpectatingState()

local GetAliveTeammates -- forward-decl: called at ~2435, defined later
local hideEnergyOnlyFeatures = false -- forward-decl: read below

pipNumber = pipNumber or 1

-- Special mode flags
local isMinimapMode = (pipNumber == 0) -- When pipNumber == 0, act as minimap replacement
local minimapModeMinZoom = nil -- Calculated zoom to fit entire map (only used in minimap mode)
local pipModeMinZoom = nil -- Dynamic min zoom calculated from PIP/map dimensions (normal PIP mode)

-- Minimap mode API state (updated each frame, avoids per-frame closure allocations)
local minimapApi = { left = 0, right = 1, bottom = 1, top = 0, zoom = 1 }
minimapApi.getNormalizedVisibleArea = function()
	return minimapApi.left, minimapApi.right, minimapApi.bottom, minimapApi.top
end
minimapApi.getZoomLevel = function()
	return minimapApi.zoom
end

-- Forward-declare config so zoom helpers can reference it (config table defined below)
local config
local ui ---@type table what the interface shows (luaui/Include/pip_interface.lua)
local pipView ---@type table the look drawing it (luaui/Include/pip_view.lua, swapped by setView)

-- Helper function to get effective zoom minimum (accounts for minimap mode)

local function GetEffectiveZoomMin()
	if isMinimapMode and minimapModeMinZoom then
		return minimapModeMinZoom
	end
	return pipModeMinZoom or 0.04
end

-- Helper function to get effective zoom maximum (accounts for minimap mode)
local function GetEffectiveZoomMax()
	-- In minimap mode, still allow zooming IN (higher zoom values)
	return config and config.zoomMax or 2
end

-- Helper function to check if at minimum zoom (fully zoomed out) in minimap mode
local function IsAtMinimumZoom(zoom)
	if isMinimapMode and minimapModeMinZoom then
		return zoom <= minimapModeMinZoom * 1.02 -- 2% tolerance for floating point and smooth zooming
	end
	return false
end

-- Forward declaration (defined after config and cameraState)
-- (intentionally not local to reduce chunk local count)

-- Forward declarations for all-units cache helpers (defined later)
-- (intentionally not local to reduce chunk local count)

-- Forward declaration for GL function alias table (defined later)
-- (intentionally not local to reduce chunk local count)

function widget:GetInfo()
	return {
		name = "Picture-in-Picture",
		desc = "",
		author = "Floris", -- (original by Niobium created in 2010)
		version = "2.0",
		date = "October 2025",
		license = "GNU GPL, v2 or later",
		layer = -(99020 - pipNumber),
		enabled = false,
		handler = true,
		component = isMinimapMode and "minimap" or "pip",
		dependents = { -- for widget auto reloader to reload these as well
			"Picture-in-Picture Minimap",
			"Picture-in-Picture 2",
		},
	}
end
----------------------------------------------------------------------------------------------------
-- Keyboard config for hotkey display
----------------------------------------------------------------------------------------------------
local keyConfig = require("luaui/configs/keyboard_layouts")
keyConfig._pipHotkeyCache = keyConfig._pipHotkeyCache or {}

----------------------------------------------------------------------------------------------------
-- GL4 instanced rendering support (for efficient icon drawing with many units)
-- Uses raw VBO + direct array writes for zero per-frame allocations.
----------------------------------------------------------------------------------------------------
-- Helper function to get a formatted hotkey string for an action
local function getActionHotkey(action)
	local currentKeyboardLayout = Spring.GetConfigString("KeyboardLayout", "qwerty")
	local cacheKey = currentKeyboardLayout .. "\255" .. action
	local cachedHotkey = keyConfig._pipHotkeyCache[cacheKey]
	if cachedHotkey ~= nil then
		return cachedHotkey
	end
	local hotkeys = Spring.GetActionHotKeys(action)
	if not hotkeys or #hotkeys == 0 then
		keyConfig._pipHotkeyCache[cacheKey] = ""
		return ""
	end
	-- Find shortest hotkey
	local key = hotkeys[1]
	for i = 2, #hotkeys do
		if hotkeys[i]:len() < key:len() then
			key = hotkeys[i]
		end
	end
	local hotkey = keyConfig.sanitizeKey(key, currentKeyboardLayout):gsub("%+", " + ")
	keyConfig._pipHotkeyCache[cacheKey] = hotkey
	return hotkey
end

----------------------------------------------------------------------------------------------------
-- Config
----------------------------------------------------------------------------------------------------
config = {
	-- UI colors and sizing
	panelBorderColorLight = { 0.75, 0.75, 0.75, 1 },
	panelBorderColorDark = { 0.2, 0.2, 0.2, 1 },
	minPanelSize = 400,
	maxPanelSizeVsy = 0.4, -- Maximum size as fraction of vertical screen resolution
	buttonSize = 50,

	-- Zoom settings
	zoomWheel = 1.22,
	zoomRate = 15,
	zoomSmoothness = 10,
	centerSmoothness = 15,
	trackingSmoothness = 8,
	playerTrackingSpeed = 4.0, -- Following a player's camera (a move takes about 3 / speed seconds, easing in and out)
	playerTrackingEdgeKnee = 0.35, -- Start adjusting to a map edge when it is this fraction of the view away
	playerTrackingEdgeGlide = 0.6, -- Softness of map edges when following or zooming out (above 0.6: slower out than in)
	mapEdgeGlideTime = 0.6, -- Same for TV mode: edges slow down over this time (seconds)
	minimizeOnGameOver = true, -- Minimize when the game is decided (not the minimap, nor while rewinding)
	gameOverZoomSpeed = 3, -- Zooming out to the whole map when the game ends (takes about 3 / speed seconds)
	switchSmoothness = 30,
	zoomMin = 0.04,
	zoomMax = 2,
	zoomFeatures = 0.2,
	zoomFeaturesFadeRange = 0.06, -- Zoom range over which features fade in/out
	drawExplosions = true, -- Separate from projectiles
	drawPlasmaTrails = true, -- Show fading trails behind plasma/artillery projectiles
	trailSkipThreshold = 100, -- Skip missile/plasma trails when drawn projectile count exceeds this (0 = never skip)
	projectileScanBudget = 600, -- Max projectile IDs inspected per PIP refresh under projectile spam
	iconCosmeticSkipThreshold = 800, -- Skip health/stun cosmetic API calls above this visible icon count
	iconPosRefreshThreshold = 4000, -- Cache mobile unit positions above this count (refresh 1/3 per frame)
	iconSortSkipThreshold = 1500, -- Skip mobile icon z-sort above this visible icon count
	iconGhostSkipThreshold = 6000, -- Skip ghost building pass above this count
	iconMobileBlockThreshold = 5000, -- Cache mobile VBO data above this count (rebuild every 2nd frame)
	explosionOverlay = true, -- Re-render explosions on top of unit icons (additive glow)
	explosionOverlayAlpha = 0.85, -- Strength of the above-icons explosion overlay (0-1)
	unfinishedDarken = 0.65, -- How much the unbuilt part of an icon is darkened while the unit is under construction (0 = off)
	healthDarkenMax = 0.2, -- Maximum darkening for damaged units on GL4 icons (0-1, 0.18 = 18%)
	activityFocusIgnoreSpectators = true, -- Don't trigger camera focus for spectator map markers
	activityFocusHideForSpectators = true, -- Hide the activity focus button when spectating (default: disabled for spectators)
	activityFocusDuration = 0.25, -- Seconds to hold focus on a marker before restoring camera
	activityFocusZoomInTime = 1.75, -- Seconds for the zoom-in transition (smoothstep ease-in-out)
	activityFocusZoomOutTime = 1.3, -- Seconds for the zoom-out transition (smoothstep ease-in-out)
	activityFocusZoom = 0.15, -- Zoom level when focusing on a marker (higher = more zoomed in)
	activityFocusShowMinimap = true, -- Temporarily show pip-minimap overlay while focused on a map marker
	activityFocusCooldown = 3, -- Minimum seconds between focus triggers from the same player
	activityFocusThrottleWindow = 10, -- Time window (seconds) to count markers from a player
	activityFocusThrottleCount = 3, -- After this many markers in the window, ignore that player temporarily
	activityFocusThrottleDuration = 15, -- Seconds to ignore a throttled player
	activityFocusMuteCount = 6, -- After this many markers in the window, mute that player entirely
	activityFocusMuteDuration = 60, -- Seconds to mute a heavily spamming player
	-- TV mode settings (spectator auto-camera)
	tvModeSpectatorsOnly = true, -- Only allow TV mode for spectators
	tvModeButton = false, -- Show TV mode's button; when false it only shows while TV mode is on, to turn it off
	tvMaxZoom = 0.63, -- Maximum zoom level for TV mode (never close enough for unitpics)
	tvOverviewZoom = 0.07, -- Zoom level for periodic overview shots (wider view of the map)
	tvCloseupZoom = 0.45, -- Zoom level for close-up action shots
	tvFocusDuration = 6.0, -- Base seconds to hold focus on a hotspot before considering switch
	tvOverviewDuration = 2.5, -- Seconds to hold an overview shot
	tvOverviewInterval = 18, -- Seconds between periodic overview shots
	tvSwitchCooldown = 3.5, -- Minimum seconds between camera switches
	tvEventDecayTime = 12, -- Seconds for events to fully decay
	tvHotspotRadius = 800, -- World units: events within this distance merge into one hotspot
	tvMaxEvents = 200, -- Max tracked events (ring buffer)
	tvVarietyBonus = 0.3, -- Weight bonus for unvisited areas (0-1)
	tvPanSpeed = 2.5, -- Camera pan speed (a move takes about 3 / speed seconds, easing in and out)
	tvZoomSpeed = 2.0, -- Camera zoom speed (same scale)
	tvZoomOutSpeedFactor = 0.2, -- How much slower a zoom-out gets going than a zoom-in
	tvUnitFinishedCostThreshold = 800, -- Minimum unit cost to trigger a "big unit finished" event

	iconDensityScaling = true, -- Reduce icon sizes when unit count is high (prevents overlap at zoomed-out levels)
	iconDensityMaxUnits = 18000, -- Unit count at which maximum reduction is reached
	iconDensityMinScale = 0.5, -- Minimum icon scale at max unit count (0.5 = 50% size)
	iconDensityZoomFadeStart = 0.3, -- Zoom level above which density scaling starts fading out (1.0 = fully zoomed in)
	iconDensityZoomFadeEnd = 0.8, -- Zoom level above which density scaling is completely off

	drawDecals = true, -- Show ground decals (explosion scars, footprints) from the decals GL4 widget
	drawCommandFX = true, -- Show brief fading command lines when orders are given (like Commands FX widget)
	drawNanoStreams = true, -- Show lightweight animated streams for active builder tasks
	nanoStreamReflectUsage = true, -- Scale stream width/opacity by current build-power usage
	nanoStreamDrawLimit = 512, -- Hard cap for the single instanced nano-stream draw
	nanoStreamMinZoom = 0.18, -- Hide nanostreams when zoomed out below this level
	commandLineWidth = 1.85, -- Width of order lines, grows with the screen (1.85 = 1 pixel at 1080p, 2 at 4K, 3 at 6K), never below 1 pixel
	commandFXIgnoreNewUnits = true, -- Ignore commands given to newly finished units (rally point orders)
	commandFXOpacity = 0.2, -- Initial opacity of command FX lines
	commandFXDuration = 0.66, -- Seconds for command FX lines to fully fade out
	commandQueueRefreshBatchSize = 12, -- Units whose command queues are refreshed in turns per PIP content render, at least
	queuedBuildDrawLimit = 100, -- Max queued building icons drawn per PIP refresh
	queuedBuildDenseDrawLimit = 24, -- Max queued building icons drawn in dense visible-unit views
	queuedBuildMinZoom = 0.18, -- Hide queued build icons when zoomed out below this

	-- Feature and overlay settings
	hideEnergyOnlyFeatures = false,
	hideUnreclaimableFeatures = true,
	showLosOverlay = true,
	showLosRadar = true,
	losOverlayOpacity = 0.6,
	allowCommandsWhenSpectating = false, -- Allow giving commands as spectator when god mode is enabled

	-- Rendering settings
	iconRadius = 40,
	showUnitpics = true, -- Show unitpics instead of icons when zoomed in
	unitpicZoomThreshold = 0.75, -- Zoom level at which to switch to unitpics (higher = more zoomed in)
	unitpicTexInset = 0.1, -- Crop a fixed percentage from each unitpic texture edge
	unitpicDarken = 0.15, -- How much unselected unitpics are darkened at most: fully for a black team colour, not at all for white
	unitpicSelectedOutline = 0.2, -- Width of the white outline around selected unitpics, as a share of the base icon size (at least 2 px)
	unitpicMaxUnits = 300, -- Maximum visible units when entering unitpic mode; active unitpics stay until zoomed out
	unitpicWarmupRange = 0.12, -- Start warming buildpic textures shortly before the unitpic threshold
	unitpicWarmupPerFrame = 6, -- Hard cap in addition to the time budget below
	unitpicWarmupTimeBudget = 0.004, -- Best-effort budget; one synchronous texture bind can overrun it
	drawComNametags = true, -- Draw player names above commander icons
	comNametagZoomThreshold = 0.18, -- Minimum zoom to show nametags (below this they'd overlap)
	drawComHealthBars = true, -- Draw health bars below commander icons when health < 99%
	leftButtonPansCamera = isMinimapMode and (Spring.GetConfigInt("MinimapLeftClickMove", 1) == 1) or false,
	maximizeSizemult = 1.25,
	screenMargin = 0.00,
	drawProjectiles = true,
	zoomToCursor = true,
	altKeyRequiredForZoom = Spring.GetConfigInt("PipAltKeyRequiredForZoom", 1) == 1, -- When true, scrolling over the PIP only zooms if ALT is held (otherwise passes through to the game)
	mapEdgeMargin = 0.035, -- Maximum fraction of the visible span allowed past each map edge
	showButtonsOnHoverOnly = true,
	switchInheritsTracking = false,
	switchTransitionTime = 0.15,
	showMapRuler = false,
	cancelPlayerTrackingOnPan = true, -- Cancel player camera tracking when trying to pan or ALT+drag
	showTrackedPlayerCursor = true, -- Show tracked player's ally cursor overlay while tracking player camera
	trackedNameDuration = 4, -- Seconds the name of a newly tracked player shows, in place of the resources (0 = on hover only)
	playerCursorScale = 1.0, -- Scale multiplier for tracked player cursor size
	trackedPlayerCursorGroundGlow = true, -- Draw tracked cursor as a simple radial ground glow under units
	showTrackedPlayerAllyTeamCursors = false, -- Also draw ally cursors in the tracked player's allyteam
	pipMinimapCorner = 3, -- Corner for pip minimap: 1=bottom-left, 2=bottom-right, 3=top-left, 4=top-right
	minimapHeightPercent = 0.13, -- Minimap height as percent of PIP height (maintains aspect ratio)
	minimapHoverHeightPercent = 0.15, -- Minimap height when hovering over PIP
	minimapOutsideDarken = 0.12, -- How much darker the pip minimap is outside the area in view (0 = off)
	minimapShowUnits = Spring.GetConfigInt("PipMinimapUnits", 1) == 1, -- Unit icons on the pip minimap, drawn by the engine (setting)
	minimapUnitIconScale = 0.55, -- Their size, 1 = as the PIP draws icons at that scale
	minimapUnitsUpdateRate = 8, -- Their redraws per second
	minimapUnitsHeightPercent = 0.22, -- The pip minimap's height while it shows units
	minimapUnitsHoverHeightPercent = 0.25, -- Same, hovering over the PIP

	-- Performance settings
	showPipFps = false,
	showPipTimers = false, -- Echo per-section timing breakdown to Spring.Echo (debug)
	contentResolutionScale = 2, -- Render texture at this multiple of PIP size (1 = 1:1, 2 = 2x resolution for (marginally) sharper content)
	smoothCameraMargin = 0.05, -- Oversized texture margin for expensive layers (units, features, projectiles)
	smoothCameraMarginCheap = 0.15, -- Oversized texture margin for cheap layers (ground, water, LOS) — larger since rendering is cheap
	pipFloorUpdateRate = 10, -- Minimum update rate for PIP content when performance is poor (will be smoothly applied based on measured frame times)
	pipMinUpdateRate = 30, -- Minimum update rate for PIP content when zoomed out
	minimapModeMinUpdateRate = 15, -- Same for the minimap replacement, as the engine minimap refreshed small minimaps
	pipMaxUpdateRate = 60, -- Maximum update rate for PIP content when zoomed in
	groundMaxUpdateRate = 30, -- Maximum update rate of the ground layer: water and lava move once per game frame
	pausedUpdateInterval = 0.25, -- Seconds between updates while the game is paused and nothing is done (0 = keep the normal rate)
	pipZoomThresholdMin = 0.15,
	pipZoomThresholdMax = 0.4,
	pipTargetDrawTime = 0.0025,
	pipPerformanceAdjustSpeed = 0.1, -- Exponential smoothing factor (0-1) for the performance rate-limiter. Each frame, contentPerformanceFactor lerps toward its target by this fraction: higher = faster reaction to GPU load spikes, lower = smoother but slower adaptation.
	pipFrameTimeHistorySize = 10, -- Number of frames to average

	-- Middle-click teleport settings (click without drag moves world camera to clicked position)
	middleClickTeleport = true, -- Enable middle-click to teleport world camera
	middleClickZoomMin = 0.2, -- Maximum zoom in for teleport (lower = more zoomed in)
	middleClickZoomMax = 0.95, -- Maximum zoom out for teleport (higher = more zoomed out)
	middleClickZoomOffset = -0.18, -- Teleport slightly more zoomed out than PIP (0 = same as PIP)
	minimapMiddleClickZoomMin = 0.2, -- auto zoom in to this zoom level
	minimapMiddleClickZoomMax = 0.95, -- auto zoom out to this zoom level
	middleDragMovesCamera = true, -- Middle-drag moves the world camera while the minimap is fully zoomed out (zoomed in it always pans the view)

	-- Minimap mode settings (when pipNumber == 0)
	minimapModeMaxHeight = Spring.GetConfigFloat("MinimapMaxHeight", 0.32), -- Shared with gui_minimap.lua via ConfigFloat
	minimapModeMaxWidth = 0.25, -- Max width as fraction of screen width
	minimapModeScreenMargin = 0, -- No margin in minimap mode (edge-to-edge)
	minimapModeShowButtons = false, -- Hide buttons in minimap mode
	minimapModeShowMinimizeButton = false, -- Show the minimize/maximize button on the pip-as-minimap (default off)
	minimapModeHideMoveResize = true, -- Hide move and resize buttons in minimap mode
	autoMaximizeOnGameStart = false, -- Automatically maximize PIP when the game starts (players only, not spectators)
	hideAICommands = true, -- Hide command queues from AI players (default: enabled)
	showSpectatorPings = true, -- Show map pings from spectators on PIPs
	mapMarker = { -- The map ping marker: corner brackets that burst in, dip, bounce until they settle, turn upright, then beat until they fade out
		lifetime = 6.5, -- Seconds a marker lives
		fadeTime = 1.5, -- Its last seconds, fading out
		shrinkTime = 1.5, -- Its last seconds, shrinking to endSize
		replacedFadeTime = 0.4, -- Seconds to fade once the same player marks nearby again
		-- half sizes in px at 1080p, each on its own
		startSize = 600, -- Where it bursts in from
		dipSize = 36, -- Bottom of the dip that follows the burst, where the bounces start (the same as size = no dip, no bounces)
		size = 64, -- At rest
		endSize = 52, -- What it shrinks to by the end (the same as size = no shrink)
		startFit = 0.6, -- When startSize reaches past what the PIP shows: how much of that excess is taken off (0 = none, 1 = starts at its edge)
		sizeAtMinZoom = 0.45, -- Size multiplier fully zoomed out...
		sizePerZoom = 0.66, -- ...plus this per unit of zoom
		thickness = 4, -- Line thickness in px at 1080p
		backing = 1.3, -- Dark backing around the lines, in px
		armLength = 0.34, -- Share of a side each bracket arm covers (0.5 closes the square)
		burstTime = 0.56, -- Seconds from startSize down to size
		bounceRate = 10, -- Radians per second of the bounces out of the dip (11: out and back in 0.57 s; 0 = no overshoot)
		bounceSettle = 2.5, -- How fast the bounces die down (1.1: they halve every 0.63 s)
		bounceLight = 0.66, -- How far the colour goes toward white at the widest of the first bounce (0 = none)
		beatTime = 1, -- Seconds per beat once the bounces are over: it swells, lights up and sends out a fading wave (0 = none)
		beatSwell = 0.05, -- How much it grows at a beat, as a share of its size
		beatLight = 0.6, -- How far the colour goes toward white at a beat
		beatReach = 0.3, -- How far the wave runs out, as a share of the size
		beatAlpha = 0.75, -- Opacity the wave starts with
		beatTrail = 1, -- Opacity of the glow between the marker and the wave, fading outward, as a share of the wave's (0 = none)
		turn = 180, -- Degrees it turns in total (a multiple of 90 ends upright)
		turnSettle = 3, -- How soon the turn comes to rest (higher = sooner)
		brighten = 1.15, -- Team colour multiplier
		flashTime = 0.3, -- Seconds it goes from white to the team colour (0 = no flash)
		coreWidth = 0.5, -- Light stripe along the arms, as a share of the thickness (0 = none)
		coreLight = 0.6, -- How far that stripe goes from the team colour to white
		echoes = 15, -- Fainter copies trailing the motion (0 = none; drawn in the shader, so cheap)
		echoLag = 0.014, -- Seconds each copy trails the one before it
		echoAlpha = 0.4, -- Opacity of the first copy (the n-th has 1/n of it)
		arrowSize = 40, -- Length of the arrow at the PIP's edge towards a marker outside its view (0 = none)
	},
	showMapDrawings = true, -- Show non-spectator map drawing lines on PIPs
	mapDrawingDuration = 15, -- Seconds before map drawing lines disappear
	iconScaleUIShare = 0.25, -- How much of the UI icon scale (UnitIconScaleUI) PIP icons follow: 0.25 = slider 2 gives 1.25x
	showViewRectangleOnMinimap = false, -- Show the PIP view rectangle on the engine minimap
	showViewRectangleInWorld = false, -- Show the PIP view rectangle as an outline in the 3D world
	engineMinimapFallback = true, -- Use engine minimap when fully zoomed out (performance fallback)
	engineMinimapFallbackThreshold = 4000, -- Unit count threshold before engine minimap fallback activates
	engineMinimapExplosionOverlay = true, -- Draw explosion overlay on top of engine minimap
	engineMinimapDecalStrength = 0.77, -- Decal overlay strength on engine minimap (0-1, lower = subtler scorch marks) decals do overlap with the engine minimap (unit icons), so this can be used to reduce their prominence if desired

	-- history settings
	historyEnabled = true, -- Record unit positions and events so the PIP can be rewound
	historyMaxMB = 64, -- Hot detailed history before spilling
	historyTickFrames = nil, -- Sample cadence in game frames (nil = the include default)
	historyTolerance = nil, -- Elmos of drift before a unit is re-logged (nil = the include default)
	historyAutoDetail = true, -- Loosen tolerance and caps as the unit count grows
	historySpillMB = 16, -- Over historyMaxMB the oldest keyframe segments go to files in chunks of about this size
	historyBasicLevel = 2, -- Merge rounds for the resident coarse copy of a spilled segment (2 = 4x coarser ticks)
	historyLoadedSegments = 2, -- Detailed segments kept in memory at once (the viewed one plus preload)
	historyLoadChunkKB = 2048, -- File bytes read per frame while a segment loads (bigger = faster, longer frames)
	historySpillTicksPerFrame = 8, -- Ticks written per frame while spilling
	historyMergeStepsPerFrame = 4, -- Coarse-copy merges per frame while spilling
	historyPreload = true, -- Also load the segment after the viewed one
	historyKeyframeTicks = nil, -- Full snapshot every N ticks (nil = the include default)
	historyReplaySeconds = 10, -- Instant replay (action pip_replay) starts this many seconds back
	historyReplaySpeed = 1, -- Playback speed an instant or death replay starts with (0 = keep the current)
	historyStepSeconds = 5, -- Seconds the pip_history_back / pip_history_forward actions move
	historyDeathReplayLead = 6, -- Death replay (action pip_replay_death) starts this many seconds before the loss
	historyDeathReplayMinCost = 150, -- Only losses of at least this metal-equivalent cost count as a death to replay
	historyDeathReplayZoom = 1.2, -- Zoom the death replay centres with (0 = leave the camera alone)
	historyPlaybackRate = 60, -- Max layer re-renders per second while rewinding (live's max is pipMaxUpdateRate)
	historyLosFrames = 15, -- Rewind LOS view: frames between rebuilds of the sight circles (also rebuilt when an ally appears or dies)
	historyLosTerrain = true, -- Rewind LOS view: sight and radar rays are blocked by terrain
	historyLosTerrainStep = 48, -- Elmos between terrain samples along a sight ray
	historyScanSpread = 4, -- The recorder's unit scan runs over at least this many frames per tick (more with many units)
	historyExplosions = true, -- Log explosions into the rewind history
	historyProjectiles = true, -- Log long-flight projectiles (nukes, artillery, bombs)
	historyCommands = true, -- Log position-targeted orders
	historySelections = true, -- Log every player's selection (the tracked player's shows in the rewind)
	historySelectionCap = 200, -- Units kept per selection record
	historyCursors = true, -- Log player cursors (the tracked player's shows in the rewind)
	historyResources = true, -- Log team resources (the tracked player's resource bars show them in the rewind)
}

-- State variables
local state = {
	losViewEnabled = false,
	losViewAllyTeam = nil,
}

----------------------------------------------------------------------------------------------------
-- Globals
----------------------------------------------------------------------------------------------------

-- Consolidated rendering state
local render = {
	uiScale = tonumber(Spring.GetConfigFloat("ui_scale", 1) or 1),
	vsx = nil,
	vsy = nil,
	widgetScale = nil,
	usedButtonSize = nil,
	elementPadding = nil,
	elementCorner = nil,
	RectRound = nil,
	UiElement = nil,
	RectRoundOutline = nil,
	dim = {}, -- Panel dimensions: left, right, bottom, top
	world = { l = 0, r = 0, b = 0, t = 0 }, -- World coordinate boundaries
	ground = { view = { l = 0, r = 0, b = 0, t = 0 }, coord = { l = 0, r = 1, b = 1, t = 0 } }, -- Ground texture view and texture coordinates
	minModeDlist = nil, -- Display list for minimized mode button
	mapRulerMarkDlists = {}, -- Reusable mark pattern display lists
	mapRulerLastMarkSize = nil, -- Track mark size changes
	minimapRotation = 0, -- Current minimap rotation in radians
	guishaderDlist = nil, -- Display list for guishader blur with rounded corners
}

-- Initialize render dimensions
render.vsx, render.vsy = Spring.GetViewGeometry()
render.widgetScale = (render.vsy / 2000) * render.uiScale
render.usedButtonSize = math.floor(config.buttonSize * render.widgetScale * render.uiScale)
render.dim.l = math.floor(render.vsx * 0.7)
render.dim.r = math.floor((render.vsx * 0.7) + (config.minPanelSize * render.widgetScale * 1.4))
render.dim.b = math.floor(render.vsy * 0.7)
render.dim.t = math.floor((render.vsy * 0.7) + (config.minPanelSize * render.widgetScale * 1.2))

-- Consolidated camera state
local cameraState = {
	zoom = 0.55, -- Current zoom level
	targetZoom = 0.55,
	wcx = 1000,
	wcz = 1000,
	targetWcx = 1000,
	targetWcz = 1000,
	mySpecState = Spring.GetSpectatingState(),
	lastTrackedCameraState = nil,
	trackedZoom = nil, -- Zoom matching the tracked player's view, before fitting it to the map
	easeX = {}, -- Easing stages per axis, see EaseCameraTo
	easeZ = {},
	easeZoom = {}, -- In log(zoom)
	easedX = nil, -- View as EaseCameraTo last set it, nil = start from rest
	easedZ = nil,
	easedZoom = nil,
	easeRate = 1, -- Current speed fraction, lowered while braking for a map edge
	zoomOutSpeed = nil, -- Set while a zoom-out without player tracking eases to its target
	zoomToCursorActive = false,
	zoomToCursorWorldX = 0,
	zoomToCursorWorldZ = 0,
	zoomToCursorScreenX = 0,
	zoomToCursorScreenY = 0,
}

-- Consolidated UI state
local uiState = {
	inMinMode = false,
	minModeL = nil,
	minModeB = nil,
	savedDimensions = {},
	isAnimating = false,
	animationProgress = 0,
	animationDuration = 0.18,
	animStartDim = {},
	animEndDim = {},
	drawingGround = true,
	areResizing = false,
}

-- Render-to-texture state (consolidated to reduce local variable count)
local pipR2T = {
	contentTex = nil,
	contentInvalidInfoStreak = 0, -- Consecutive invalid TextureInfo reads for contentTex
	contentNeedsUpdate = true,
	contentLastUpdateTime = 0,
	contentNextUpdateTime = 0,
	contentCurrentUpdateRate = config.pipMinUpdateRate,
	contentLastWidth = 0,
	contentLastHeight = 0,
	contentTexWidth = 0, -- Actual oversized texture width in pixels
	contentTexHeight = 0, -- Actual oversized texture height in pixels
	contentWcx = 0, -- Camera X when contentTex was rendered
	contentWcz = 0, -- Camera Z when contentTex was rendered
	contentZoom = 0, -- Zoom when contentTex was rendered
	contentRotation = 0, -- Rotation when contentTex was rendered
	contentLastDrawTime = 0, -- Last measured draw time for performance monitoring
	contentDrawTimeHistory = {}, -- Ring buffer of last 6 frame times
	contentDrawTimeHistoryIndex = 0, -- Current index in ring buffer
	contentDrawTimeAverage = 0, -- Average of last 6 frame times
	contentPerformanceFactor = 1.0, -- Multiplier applied to update rate based on performance (1.0 = no adjustment)
	contentStaggerDeferred = false, -- Timer-driven cheap-layers render pushed to next frame (units rendered this frame)
	texInfoNextValidateTime = 0, -- Next os.clock() time to run the throttled TextureInfo validation
	-- Features layer texture state (static content: only re-renders when the feature
	-- set changes or the view outgrows what the composite blit can compensate)
	featuresTex = nil,
	featuresTexWidth = 0,
	featuresTexHeight = 0,
	featuresLastWidth = 0,
	featuresLastHeight = 0,
	featuresWcx = 0, -- Camera X when featuresTex was rendered
	featuresWcz = 0, -- Camera Z when featuresTex was rendered
	featuresZoom = 0, -- Zoom when featuresTex was rendered
	featuresRotation = nil, -- Rotation baked into featuresTex
	featuresFingerprint = nil, -- Feature-set fingerprint at last render
	featuresListFingerprint = nil, -- The same of the current miscState.pipFeatures
	featuresListSeed = nil, -- What featuresListFingerprint was summed on top of
	featuresLastUpdateTime = 0,
	featuresStaggerDeferred = false, -- Non-urgent features render pushed to next frame (units rendered this frame)
	frameBackgroundTex = nil,
	frameButtonsTex = nil,
	frameNeedsUpdate = true,
	frameLastWidth = 0,
	frameLastHeight = 0,
	-- Content mask for rounded corners
	contentMaskDlist = nil,
	contentMaskLastWidth = 0,
	contentMaskLastHeight = 0,
	contentMaskLastL = 0,
	contentMaskLastB = 0,
	contentMaskLastFramed = false, -- inside another widget's frame: a plain rect
	-- LOS texture state
	losTex = nil,
	losNeedsUpdate = true,
	losLastUpdateTime = 0,
	losUpdateRate = 0.4, -- Update every 0.4 seconds (manual LOS generation)
	losEngineUpdateRate = 0.1, -- Update every 0.1 seconds when using the engine LOS texture
	losTexScale = 96, -- 96:1 ratio of map size to LOS texture size
	losLastMode = nil, -- Track whether last update used engine or manual LOS
	losEngineDelayFrames = 0, -- Delay frames before switching to engine LOS to let it update
	-- Map ruler texture state
	rulerTex = nil,
	rulerNeedsUpdate = true,
	rulerCacheKey = nil, -- Cache key to detect significant changes
	-- Tracked player overlay cache
	resbarTextDlist = nil,
	resbarTextLastUpdate = 0,
	resbarTextUpdateRate = 0.5, -- Update resource text at 2 FPS
	resbarTextLastPlayerID = nil,
	resbarTextLastMode = nil, -- rewinding when the text was made
	resbarTextLastFrame = nil, -- viewed rewind frame when the text was made
	playerNameDlist = nil,
	playerNameLastPlayerID = nil,
	playerNameLastName = nil,
	-- Smooth camera: oversized units texture for camera-transition interpolation
	unitsTex = nil, -- Oversized FBO for expensive content (units, features, projectiles, etc.)
	unitsInvalidInfoStreak = 0, -- Consecutive invalid TextureInfo reads for unitsTex
	unitsTexWidth = 0, -- Actual texture width in pixels
	unitsTexHeight = 0, -- Actual texture height in pixels
	unitsLastWidth = 0, -- Last PIP width used to create unitsTex
	unitsLastHeight = 0, -- Last PIP height used to create unitsTex
	unitsWorld = { l = 0, r = 0, b = 0, t = 0 }, -- World coordinates when unitsTex was rendered
	unitsZoom = 0, -- Camera zoom when unitsTex was rendered
	unitsRotation = 0, -- Minimap rotation when unitsTex was rendered
	unitsWcx = 0, -- Camera X position when unitsTex was rendered
	unitsWcz = 0, -- Camera Z position when unitsTex was rendered
	unitsNeedsUpdate = true, -- Flag to force unitsTex re-render
	unitsLastUpdateTime = 0, -- Last time unitsTex was rendered
	unitsNextUpdateTime = 0, -- Rolling deadline prevents refreshes aliasing onto one render-only frame
	-- Decal overlay texture state (render-to-texture)
	decalTex = nil,
	decalNextTime = 0, -- os.clock() from which the next redraw may run
	decalMinInterval = 0.2, -- seconds between redraws while decals keep coming (walking units leave footprints all the time)
	decalLastFrame = -1000, -- game frame of the last redraw
	decalFadeInterval = 150, -- game frames between redraws when there is nothing new: the decals fade
	decalVersion = nil, -- the decals widget's version at the last redraw: goes up with every decal added or removed
	decalTexScale = 16, -- X:1 ratio of map size to decal texture size
	-- Grace period: after ViewResize or GL state disruption, force re-render for several
	-- frames so cached textures aren't stale (engine textures like $minimap may need a
	-- frame or two to become valid again after graphics preset changes).
	forceRefreshFrames = 0,
	-- Engine map overlay (height / traversability / resources) mirrored onto the ground
	infoOverlayActive = false,
	infoOverlayMode = "normal", -- Last seen Spring.GetMapDrawMode()
	infoOverlayRefreshFrames = 0, -- Extra content re-renders after a draw-mode change
}
render.minModeDlist = nil -- Display list for minimized mode button

-- Consolidated interaction state
local interactionState = {
	areDragging = false,
	arePanning = false,
	panStartX = 0,
	panStartY = 0,
	panToggleMode = false,
	middleMousePressed = false,
	middleMouseMoved = false,
	middleMousePressX = 0,
	middleMousePressY = 0,
	leftMousePressed = false,
	rightMousePressed = false,
	areCentering = false,
	areDecreasingZoom = false, -- Pulling back (decreasing zoom value)
	areIncreasingZoom = false, -- Getting closer (increasing zoom value)
	areTracking = nil,
	trackingPlayerID = nil,
	lastTrackedTeammate = nil, -- Track last cycled teammate for proper cycling order
	areBoxSelecting = false,
	areBoxDeselecting = false,
	boxSelectStartX = 0,
	boxSelectStartY = 0,
	boxSelectEndX = 0,
	boxSelectEndY = 0,
	lastBoxSelectUpdate = 0,
	lastModifierState = { false, false, false, false },
	selectionBeforeBox = nil, -- Store selection before box selection starts
	areFormationDragging = false,
	formationDragStartX = 0,
	formationDragStartY = 0,
	formationDragShouldQueue = false,
	formationDragged = false, -- The mouse has left the click distance since the press
	formationPathDrawn = false, -- A single unit may have orders from the drag already
	formationStartWX = 0, -- Where the press was in the world (the view may move meanwhile)
	formationStartWZ = 0,
	formationActiveCmd = nil, -- The command that was active at the press
	formationDefaultCmd = nil, -- Without one: what a click there orders, and its target
	formationDefaultTarget = nil,
	areBuildDragging = false,
	buildDragStartX = 0,
	buildDragStartY = 0,
	buildDragPositions = {},
	areAreaDragging = false,
	areaCommandStartX = 0,
	areaCommandStartY = 0,
	areaDefaultTarget = nil, -- The unit a right click found to load
	areaCommandIsTemporary = false, -- Load units is only active for a right button drag
	clickHandledInPanMode = false,
	isMouseOverPip = false,
	lastHoverCheckTime = 0,
	lastHoverCheckX = 0,
	lastHoverCheckY = 0,
	minimizeButtonDragging = false, -- Whether we're dragging via minimize button to move PIP window
	minimizeButtonClickStartX = 0, -- Screen X when we started clicking minimize button
	minimizeButtonClickStartY = 0, -- Screen Y when we started clicking minimize button
	pipMinimapBounds = nil, -- {l, r, b, t} bounds of pip-minimap when visible, nil otherwise
	pipMinimapDragging = false, -- Whether we're dragging the pip-minimap to move camera
	worldCameraDragging = false, -- Whether a left (leftButtonPansCamera mode) or middle drag moves the world camera
	worldCameraEaseEnd = 0, -- os.clock() until which a middle drag eases the world camera towards the cursor
	lastHoverCursorCheckTime = 0, -- Throttle timer for GetUnitAtPoint hover checks
	hoverDefaultCmd = nil, -- What a right click under the cursor would order (for its cursor icon)
	commandIssuedWithShift = false, -- Tracks if a command was issued with shift held (cleared on shift release)
}

-- Helper: leftButtonPansCamera only active when at minimum zoom (fully zoomed out) and not tracking a player
IsLeftClickPanActive = function()
	return config.leftButtonPansCamera and IsAtMinimumZoom(cameraState.zoom) and not interactionState.trackingPlayerID
end

-- Consolidated misc state
local miscState = {
	inMiniMapZoneNames = setmetatable({}, { __mode = "k" }), -- per-widget tracy zone names of the DrawInMiniMap overlays
	startX = nil,
	startZ = nil,
	backupTracking = nil,
	isSwitchingViews = false,
	hadSavedConfig = false,
	savedGameID = nil, -- GameID from saved config for new game detection
	hasOpenedPIPThisGame = false, -- Whether PIP has been opened/maximized at least once this game
	cameraPointed = false, -- Whether the camera spot comes from this game (its config, the API, a first open)
	defTables = nil, -- The per-def tables Initialize filled, for a PIP that starts later
	pipUnits = {},
	pipFeatures = {},
	pipViewAllyTeamID = nil, -- Allyteam whose LOS is represented by the current PIP render
	mapMarkers = {}, -- Table to store active map markers
	shownMarkers = {}, -- Those, or the ones of the moment shown while rewinding
	mapLines = {}, -- Non-spectator map drawing segments
	mapLinePool = {},
	mapLineOverwriteIndex = 1,
	mapLinesDirty = true,
	mapLinesNextUpdateTime = 0,
	mapLinesLastFilterKey = -2,
	mapDrawPlayerInfo = {},
	minimapWidgetDisabled = false, -- Whether we've disabled the old minimap widget (for minimap mode)
	minimapCameraRestored = false, -- Whether minimap camera state was restored from config (for luaui reload)
	minimapRestoreAtMinZoom = false, -- Whether the restored minimap camera was at minimum zoom (snap to recalculated min)
	minimapInitialRotationSyncPending = false, -- One-shot rotation/layout resync after startup or reload
	minimapMinimized = false, -- Whether the minimap is hidden via MinimapMinimize config (minimap mode only)
	minimapMinimizeWanted = Spring.GetConfigInt("MinimapMinimize", 0) == 1, -- the config (SettingChanged keeps it)
	minimapMinimizeAnimating = false, -- Whether a minimap minimize animation is in progress
	engineMinimapActive = false, -- Whether engine minimap fallback is currently rendering (tracks transitions)
	-- minimap mode inside another widget's frame (WG.minimap.setExternalFrame): the screen rect it gives
	-- and how far down the frame reaches; the frame draws the background, blur and buttons
	---@type { active: boolean, l: number, b: number, r: number, t: number, outerHeight: number }
	externalFrame = { active = false, l = 0, b = 0, r = 0, t = 0, outerHeight = 0 },
	frameButtons = {}, -- WG.minimap.getFrameButtons' list (reused)
	baseMinimapIconScale = nil, -- Saved MinimapIconScale before engine fallback density scaling modifies it
	crashingUnits = {}, -- Units that are crashing (no icon should be drawn)
	gameOverZoomingOut = false, -- True while GameOver zoom-out animation is in progress
	minimizePending = false, -- Minimize as soon as no mouse button is down
	gameEndMinimized = false, -- Has been minimized for the end of the game: opened again, it stays open
	isGameOver = false, -- True after GameOver callin fires (disables takeable blink etc.)
	-- Activity focus: briefly pan camera to map markers then restore
	activityFocusEnabled = false, -- Toggle state for the button (default off)
	activityFocusSavedWcx = nil, -- Saved camera X before focus
	activityFocusSavedWcz = nil, -- Saved camera Z before focus
	activityFocusSavedZoom = nil, -- Saved zoom before focus
	activityFocusTime = 0, -- os.clock() when we started focusing on a marker
	activityFocusActive = false, -- True while camera is focused on a marker (waiting to restore)
	activityFocusTargetX = nil, -- World X of the marker being focused on
	activityFocusTargetZ = nil, -- World Z of the marker being focused on
	activityFocusPlayerHistory = {}, -- Per-player spam tracking: [playerID] = { timestamps={}, mutedUntil=0, throttledUntil=0 }
	lastFullview = nil, -- Previous fullview state, used to detect fullview ON→OFF transitions
	specGhostScanTime = 0, -- Last turn of the ghost scan (0 = scan every team at once)
	pausedIdle = false, -- The last draw was idle, see miscState.PausedIdle
	pausedChange = false, -- The selection or the orders shown changed since the last look
	pausedHover = nil, -- Hovered unit at the last look
	pausedShowAllOrders = false, -- All orders shown at the last look
	tvEnabled = false, -- TV mode toggle state
	unfinishedUnits = {}, -- [unitID] = unitDefID of the units under construction we know of
	unfinishedView = nil, -- whose view unfinishedUnits was collected for
	transportedUnits = {}, -- Units currently inside a transport (pseudo-buildings become mobile while transported)
	featureRectLastL = nil, -- Last queried feature-rect left (world)
	featureRectLastT = nil, -- Last queried feature-rect top (world)
	featureRectLastR = nil, -- Last queried feature-rect right (world)
	featureRectLastB = nil, -- Last queried feature-rect bottom (world)
	featureRectLastUpdate = 0, -- os.clock() of last feature-rect query
	featureRectNeedsUpdate = true,
	apiTransitionEndTime = 0, -- os.clock() when externally requested camera transition ends
	apiTransitionCenterSmoothness = nil,
	apiTransitionZoomSmoothness = nil,
	apiDebugSequence = nil, -- Active timed debug sequence (if any)
	apiInteractionLocked = false,
	handlerHidden = false, -- hidden as an interface component
}

-- Rewind: playback state, timeline layout and the materialised effects for the viewed frame
---@class PipHistState
---@field mode boolean
---@field viewFrame number
---@field playing boolean
---@field speed number
---@field dragging boolean
---@field ready boolean
---@field jumped boolean
---@field renderedMode boolean
---@field layout table<string, any>
---@field explosions table[]
---@field store PipHistoryStore?
---@field view PipHistoryView?
---@field [string] any
---@type PipHistState
miscState.hist = {
	mode = false,
	viewFrame = 0,
	playing = false,
	speed = 4,
	speeds = { 1, 4, 8, 16, 24, 40, 80 },
	dragging = false,
	ready = false,
	jumped = false,
	renderedMode = false,
	layout = {},
	explosions = {},
	markList = {},
	lineList = {},
	featureEntries = {},
	shown = false, -- the timeline strip below the map content
}

-- Registered Script.LuaUI globals for this PIP instance (cleaned up on shutdown)
miscState.registeredPipGlobals = {}

-- Get PIP dimensions for world coordinate calculations, accounting for rotation
-- When rotated 90°/270°, width and height are swapped for world calculations
local function GetEffectivePipDimensions()
	local pipWidth = render.dim.r - render.dim.l
	local pipHeight = render.dim.t - render.dim.b
	if render.minimapRotation then
		local rotDeg = math.abs(render.minimapRotation * 180 / math.pi) % 180
		if rotDeg > 45 and rotDeg < 135 then
			return pipHeight, pipWidth -- Swapped
		end
	end
	return pipWidth, pipHeight
end

-- Clamp a camera position along one axis, centering when view exceeds the map
-- marginFraction: fraction of visibleSize allowed past map edge (e.g. 0.15)
local function ClampCameraAxis(pos, visibleSize, mapSize, marginFraction)
	local margin = visibleSize * marginFraction
	local minPos = visibleSize / 2 - margin
	local maxPos = mapSize - (visibleSize / 2 - margin)
	if minPos >= maxPos then
		return mapSize / 2
	end
	return math.min(math.max(pos, minPos), maxPos)
end

-- The smaller of two values, rounded off where they are within knee of each other (never above either)
local function SoftMin(a, b, knee)
	local overlap = knee - math.abs(a - b)
	if overlap <= 0 then
		return math.min(a, b)
	end
	return math.min(a, b) - overlap * overlap / (4 * knee)
end

-- The part of one axis of a view that lies on the map (plus the edge margin): its center and size
-- Gives way gradually as the view nears an edge, and never reaches further than the view does
function ClipViewAxis(pos, visibleSize, mapSize, marginFraction)
	local half = visibleSize / 2
	pos = math.min(math.max(pos, -0.2 * half), mapSize + 0.2 * half) -- Keep a usable part on the map
	local low, high = pos - half, pos + half

	-- Map edges plus the margin the clipped size allows
	local margin = marginFraction / (1 - marginFraction)
	local minLow = -math.min(high, mapSize) * margin
	local maxHigh = mapSize + math.min(mapSize - low, mapSize) * margin

	-- No knee without room to move, so a view of the whole map stays whole
	local knee = math.min(visibleSize * config.playerTrackingEdgeKnee, math.max(mapSize - visibleSize, 0))
	low = -SoftMin(-low, -minLow, knee)
	high = SoftMin(high, maxHigh, knee)
	return (low + high) / 2, high - low
end

-- Advance one axis toward its goal through three low-pass stages in a row
-- Speed builds up and fades out gradually, and a goal changing mid-move bends the motion without a jolt
local function EaseAxis(stages, goal, firstFactor, factor)
	stages[1] = stages[1] + (goal - stages[1]) * firstFactor
	stages[2] = stages[2] + (stages[1] - stages[2]) * factor
	stages[3] = stages[3] + (stages[2] - stages[3]) * factor
	return stages[3]
end

-- The fraction of its speed an eased move can keep while the two map edges of one axis come closer
-- Brakes for the map edge itself, not for the goal: the next goal can be nearer to the edge, which is too late to
-- start braking then. Distances are in view sizes from the view's center, so 0.5 is the border of the view
-- moveSpeed: center, in view sizes per second. zoomSpeed: log(zoom) per second
local function MapEdgeBrake(pos, size, mapSize, moveSpeed, zoomSpeed, glideTime)
	local rate = 1
	for side = 1, 2 do
		local distance = pos / size
		local closing = -moveSpeed - distance * zoomSpeed
		if closing > 0 then
			local room = math.max(distance - 0.5 + config.mapEdgeMargin, 0) + 0.02
			-- Even braking from far away, rolling out gradually over the last 0.3 view sizes
			local allowed = 0.3 / glideTime * (math.sqrt(1 + 2 * room / 0.3) - 1)
			rate = math.min(rate, allowed / closing)
		end
		pos, moveSpeed = mapSize - pos, -moveSpeed
	end
	return rate
end

-- Ease the view toward a goal (TV mode, player tracking), returns whether it moved
-- Speeds: a move takes about 3 / speed seconds. zoomOutFactor: how much slower a zoom-out gets going
-- byBorder: ease the borders of the view, all at panSpeed. Takes a goal that lies on the map
function EaseCameraTo(goalX, goalZ, goalZoom, dt, panSpeed, zoomSpeed, zoomOutFactor, byBorder)
	local glideTime = byBorder and config.playerTrackingEdgeGlide / panSpeed or config.mapEdgeGlideTime
	local cs = cameraState
	local easeX, easeZ, easeZoom = cs.easeX, cs.easeZ, cs.easeZoom
	local oldX, oldZ, oldZoom = cs.wcx, cs.wcz, cs.zoom

	-- Start from rest where the view is now when something else moved it
	if cs.easedX ~= oldX or cs.easedZ ~= oldZ then
		for i = 1, 3 do
			easeX[i], easeZ[i] = oldX, oldZ
		end
	end
	if cs.easedZoom ~= oldZoom then
		local logZoom = math.log(oldZoom)
		for i = 1, 3 do
			easeZoom[i] = logZoom
		end
	end

	local pipWidth, pipHeight = GetEffectivePipDimensions()
	local mapSizeX, mapSizeZ, margin = Game.mapSizeX, Game.mapSizeZ, config.mapEdgeMargin
	local zoomMin = GetEffectiveZoomMin()
	goalZoom = math.max(goalZoom, zoomMin)

	-- Aim only where the view can end up, so it eases to a stop at a map edge too
	if IsAtMinimumZoom(goalZoom) then
		goalX, goalZ = mapSizeX / 2, mapSizeZ / 2
	else
		goalX = ClampCameraAxis(goalX, pipWidth / goalZoom, mapSizeX, margin)
		goalZ = ClampCameraAxis(goalZ, pipHeight / goalZoom, mapSizeZ, margin)
	end

	-- 2.1: three stages then arrive in the same time as a single one at the given speed
	panSpeed, zoomSpeed = panSpeed * 2.1, zoomSpeed * 2.1

	-- Let map edges glide into view, however fast the goal got there. Pan and zoom slow down together, which
	-- keeps the view on the same path
	local sizeX, sizeZ = pipWidth / oldZoom, pipHeight / oldZoom
	local speedX, speedZ = panSpeed * (easeX[2] - easeX[3]) / sizeX, panSpeed * (easeZ[2] - easeZ[3]) / sizeZ
	local speedZoom = zoomSpeed * (easeZoom[2] - easeZoom[3])
	if byBorder then
		speedZoom = zoomSpeed * (1 - math.exp(easeZoom[3] - easeZoom[2]))
	end
	local rate = math.min(
		MapEdgeBrake(oldX, sizeX, mapSizeX, speedX, speedZoom, glideTime),
		MapEdgeBrake(oldZ, sizeZ, mapSizeZ, speedZ, speedZoom, glideTime)
	)
	cs.easeRate = cs.easeRate + (math.max(rate, 0.1) - cs.easeRate) * (1 - math.exp(-dt * 20))
	dt = dt * cs.easeRate

	local panFactor = 1 - math.exp(-dt * panSpeed)
	local wcx = EaseAxis(easeX, goalX, panFactor, panFactor)
	local wcz = EaseAxis(easeZ, goalZ, panFactor, panFactor)

	local zoomFactor = 1 - math.exp(-dt * zoomSpeed)
	local zoom
	if byBorder then
		-- The view's size (1 / zoom) eases along with its center, which takes each border straight to its goal: one
		-- that is at a map edge stays there, and the rest of the view doesn't wait for it
		for i = 1, 3 do
			easeZoom[i] = math.exp(-easeZoom[i])
		end
		zoom = 1 / EaseAxis(easeZoom, 1 / goalZoom, zoomFactor, zoomFactor)
		for i = 1, 3 do
			easeZoom[i] = -math.log(easeZoom[i])
		end
	else
		-- Zoom eases in log space: linear zoom rushes the start of a zoom-in
		-- Only the first stage slows down for zooming out, so changing direction stays smooth
		local goalLogZoom = math.log(goalZoom)
		local firstZoomFactor = zoomFactor
		if zoomOutFactor and goalLogZoom < easeZoom[1] then
			firstZoomFactor = 1 - math.exp(-dt * zoomSpeed * zoomOutFactor)
		end
		zoom = math.exp(EaseAxis(easeZoom, goalLogZoom, firstZoomFactor, zoomFactor))
	end
	zoom = math.max(zoom, zoomMin)

	-- Never show void outside the map on the way there
	wcx = ClampCameraAxis(wcx, pipWidth / zoom, mapSizeX, margin)
	wcz = ClampCameraAxis(wcz, pipHeight / zoom, mapSizeZ, margin)

	cs.wcx, cs.wcz, cs.zoom = wcx, wcz, zoom
	cs.easedX, cs.easedZ, cs.easedZoom = wcx, wcz, zoom
	return wcx ~= oldX or wcz ~= oldZ or zoom ~= oldZoom
end

----------------------------------------------------------------------------------------------------
-- TV Mode: Automatic spectator camera that tracks areas of interest
-- Architecture: Event Tracker → Hotspot Clustering → Director (selects target) → Camera Controller
----------------------------------------------------------------------------------------------------
local pipTV = {
	-- Event ring buffer: { x, z, weight, time, type }
	events = {},
	eventHead = 0, -- Next write index (wraps at config.tvMaxEvents)
	eventCount = 0, -- Total events currently stored

	-- Hotspot clustering: rebuilt each director tick from recent events
	hotspots = {}, -- { x, z, weight, eventCount, lastEventTime }
	hotspotCount = 0,

	-- Director state: decides WHAT to look at
	director = {
		currentHotspotX = nil, -- World X of current focus
		currentHotspotZ = nil, -- World Z of current focus
		currentWeight = 0, -- Weight of current focus
		focusStartTime = 0, -- When we started focusing on current target
		lastSwitchTime = 0, -- When we last switched targets
		lastOverviewTime = 0, -- When we last did an overview shot
		isOverviewShot = false, -- Currently doing a wide overview
		visitedAreas = {}, -- Recently visited positions for variety [{x,z,time}]
		visitedCount = 0,
		idle = true, -- No interesting events yet
		peakActivity = 0, -- Highest hotspot weight seen so far (tracks game intensity)
		lastAnticipationScan = 0, -- os.clock() of last anticipation scan
		lastAliveCheck = 0, -- os.clock() of last alive-allyteam check
		effectiveGameOver = false, -- True when only one non-gaia allyteam is alive (game is decided)
	},

	-- Reused by ScanAnticipation, which counts its entries anew each scan
	scanLists = { airAttackers = {}, lowHPCommanders = {}, lowHPEcoBuildings = {}, highValueBuildings = {} },

	-- Camera controller: manages HOW to move the camera (smooth interpolation)
	camera = {
		targetX = nil, -- World X target (set by director)
		targetZ = nil, -- World Z target
		targetZoom = 0.2, -- Zoom target
		active = false, -- Whether TV camera is currently controlling the PIP camera
		savedWcx = nil, -- Saved camera before TV mode
		savedWcz = nil,
		savedZoom = nil,
		directorTimer = 0, -- Throttle director ticks (runs at ~7 Hz, not every frame)
		lastPublishX = 0, -- Last published camera X for WG.pipTVFocus (reduce writes)
		lastPublishZ = 0, -- Last published camera Z
	},
}

-- TV Mode: Add an event to the ring buffer
-- type: 'combat', 'explosion', 'death', 'finished', 'marker'
function pipTV.AddEvent(x, z, weight, eventType)
	if not miscState.tvEnabled then
		return
	end
	if not x or not z then
		return
	end
	local maxEv = config.tvMaxEvents
	pipTV.eventHead = (pipTV.eventHead % maxEv) + 1
	local idx = pipTV.eventHead
	local ev = pipTV.events[idx]
	if not ev then
		ev = {}
		pipTV.events[idx] = ev
	end
	ev.x = x
	ev.z = z
	ev.weight = weight or 1
	ev.time = os.clock()
	ev.type = eventType or "combat"
	if pipTV.eventCount < maxEv then
		pipTV.eventCount = pipTV.eventCount + 1
	end
end

-- TV Mode: Rebuild hotspot clusters from recent events
-- @param now: cached os.clock() from caller to avoid redundant system call
function pipTV.BuildHotspots(now)
	local decayTime = config.tvEventDecayTime
	local radius = config.tvHotspotRadius
	local radiusSq = radius * radius
	local hs = pipTV.hotspots
	local hsCount = 0

	-- When LOS view is enabled, only consider events visible to the tracked allyteam
	local losFilter = state.losViewEnabled and state.losViewAllyTeam

	-- Clear old hotspots
	for i = 1, #hs do
		hs[i] = nil
	end

	-- Process each event, merge into nearby hotspot or create new one
	local events = pipTV.events
	for i = 1, pipTV.eventCount do
		local ev = events[i]
		if ev then
			local age = now - ev.time
			if age < decayTime and (not losFilter or Spring.IsPosInLos(ev.x, 0, ev.z, losFilter)) then
				-- Time-based decay: linear falloff
				local decayFactor = 1 - (age / decayTime)
				local w = ev.weight * decayFactor

				-- Try to merge into existing hotspot
				local merged = false
				for j = 1, hsCount do
					local h = hs[j]
					local dx = h.x - ev.x
					local dz = h.z - ev.z
					if dx * dx + dz * dz < radiusSq then
						-- Weighted average position
						local totalW = h.weight + w
						h.x = (h.x * h.weight + ev.x * w) / totalW
						h.z = (h.z * h.weight + ev.z * w) / totalW
						h.weight = totalW
						h.eventCount = h.eventCount + 1
						if ev.time > h.lastEventTime then
							h.lastEventTime = ev.time
						end
						merged = true
						break
					end
				end

				if not merged then
					hsCount = hsCount + 1
					local h = hs[hsCount]
					if not h then
						h = {}
						hs[hsCount] = h
					end
					h.x = ev.x
					h.z = ev.z
					h.weight = w
					h.eventCount = 1
					h.lastEventTime = ev.time
				end
			end
		end
	end
	pipTV.hotspotCount = hsCount
end

-- TV Mode: Calculate variety bonus (areas not recently visited get a boost)
-- Optimized: pre-compute squared threshold, sqrt only for entries that pass
-- @param now: cached os.clock() from caller
function pipTV.GetVarietyBonus(x, z, now)
	local visited = pipTV.director.visitedAreas
	local maxPenalty = 0
	local varietyRadius = config.tvHotspotRadius * 2
	local varietyRadiusSq = varietyRadius * varietyRadius
	for i = 1, pipTV.director.visitedCount do
		local v = visited[i]
		if v then
			local age = now - v.time
			if age < 30 then -- 30s memory for visited areas
				local dx = v.x - x
				local dz = v.z - z
				local distSq = dx * dx + dz * dz
				if distSq < varietyRadiusSq then
					-- Closer and more recent = more penalty (sqrt only on hit)
					local dist = math.sqrt(distSq)
					local distFactor = 1 - (dist / varietyRadius)
					local timeFactor = 1 - (age / 30)
					local penalty = distFactor * timeFactor
					if penalty > maxPenalty then
						maxPenalty = penalty
					end
				end
			end
		end
	end
	return config.tvVarietyBonus * (1 - maxPenalty)
end

-- TV Mode: Record that we visited an area
function pipTV.RecordVisit(x, z)
	local dir = pipTV.director
	local idx = (dir.visitedCount % 20) + 1 -- Keep last 20 visits
	local v = dir.visitedAreas[idx]
	if not v then
		v = {}
		dir.visitedAreas[idx] = v
	end
	v.x = x
	v.z = z
	v.time = os.clock()
	if dir.visitedCount < 20 then
		dir.visitedCount = dir.visitedCount + 1
	end
end

-- TV Mode: Whether a non-air unit or building of another allyteam is within radius of a point
function pipTV.HasEnemyGroundUnitNear(x, z, allyTeam, radius)
	local units = Spring.GetUnitsInCylinder(x, z, radius)
	for i = 1, #units do
		local defID = Spring.GetUnitDefID(units[i])
		if defID and not pipTV.cache.canFly[defID] then
			local teamID = Spring.GetUnitTeam(units[i])
			local unitAllyTeam = teamID and Spring.GetTeamAllyTeamID(teamID)
			if unitAllyTeam and unitAllyTeam ~= allyTeam then
				return true
			end
		end
	end
	return false
end

-- TV Mode: Periodic anticipation scan — generates events for dramatic situations
-- Scans for: air attackers near enemies, low-HP commanders near enemies, low-HP eco buildings
-- Runs ~once per second from DirectorTick (throttled). Lightweight: iterates known units
-- and uses squared-distance checks to avoid expensive engine API calls per pair.
function pipTV.ScanAnticipation(now)
	local cache = pipTV.cache
	if not cache then
		return
	end -- cache not yet initialized
	tracy.ZoneBeginN("W:PIP:TV:ScanAnticipation")
	-- Proximity threshold: air attackers within this radius of enemies are "on approach"
	local raidRadiusSq = 1200 * 1200 -- 1200 world units
	-- Danger radius for low-HP units near enemies
	local dangerRadius = 900

	-- Gather all visible units with their positions. Use Spring.GetAllUnits (spectator-safe).
	-- We batch-collect positions to avoid N*M GetUnitPosition calls.
	tracy.ZoneBeginN("W:PIP:TV:GetAllUnits")
	local allUnits = Spring.GetAllUnits()
	tracy.ZoneEnd()
	if not allUnits or #allUnits == 0 then
		tracy.ZoneEnd()
		return
	end

	-- Collect interesting units and positions in one pass (the lists and their entries are reused each scan)
	local lists = pipTV.scanLists
	local airAttackers = lists.airAttackers -- { {x, z, ally} }
	local airAttackerCount = 0
	local lowHPCommanders = lists.lowHPCommanders -- { {x, z, ally, hpFrac} }
	local lowHPCommanderCount = 0
	local lowHPEcoBuildings = lists.lowHPEcoBuildings -- { {x, z, ally, hpFrac, cost} }
	local lowHPEcoCount = 0
	local highValueBuildings = lists.highValueBuildings -- { {x, z, ally, cost} } — buildings/eco/factories for air raid target checks
	local hvbCount = 0

	tracy.ZoneBeginN("W:PIP:TV:ClassifyUnits")
	for i = 1, #allUnits do
		local uID = allUnits[i]
		local defID = Spring.GetUnitDefID(uID)
		local unitCost = defID and cache.unitCost[defID] or 0
		local isHighValue = defID and (cache.isCommander[defID] or (cache.isBuilding[defID] and unitCost >= 200))
		-- Expensive eco is high value too, so everything below is one of these
		if isHighValue or (defID and cache.isAirAttacker[defID]) then
			local teamID = Spring.GetUnitTeam(uID)
			local allyTeam = teamID and Spring.GetTeamAllyTeamID(teamID)
			local x, _, z = Spring.GetUnitBasePosition(uID)
			if x and allyTeam then
				-- Collect high-value buildings: eco buildings, factories, commanders
				-- These are what air raids target — check air attackers against these
				if isHighValue then
					hvbCount = hvbCount + 1
					local hv = highValueBuildings[hvbCount]
					if not hv then
						hv = {}
						highValueBuildings[hvbCount] = hv
					end
					hv.x = x
					hv.z = z
					hv.ally = allyTeam
					hv.cost = unitCost
				end

				-- Air attackers
				if cache.isAirAttacker[defID] then
					airAttackerCount = airAttackerCount + 1
					local aa = airAttackers[airAttackerCount]
					if not aa then
						aa = {}
						airAttackers[airAttackerCount] = aa
					end
					aa.x = x
					aa.z = z
					aa.ally = allyTeam
				end

				-- Low-HP commanders (health < 50%)
				if cache.isCommander[defID] then
					local hp, maxHP = Spring.GetUnitHealth(uID)
					if hp and maxHP and maxHP > 0 then
						local hpFrac = hp / maxHP
						if hpFrac < 0.5 then
							lowHPCommanderCount = lowHPCommanderCount + 1
							local lc = lowHPCommanders[lowHPCommanderCount]
							if not lc then
								lc = {}
								lowHPCommanders[lowHPCommanderCount] = lc
							end
							lc.x = x
							lc.z = z
							lc.ally = allyTeam
							lc.hpFrac = hpFrac
						end
					end
				end

				-- Low-HP expensive eco buildings (health < 40%)
				if cache.isExpensiveEco[defID] then
					local hp, maxHP = Spring.GetUnitHealth(uID)
					if hp and maxHP and maxHP > 0 then
						local hpFrac = hp / maxHP
						if hpFrac < 0.4 then
							lowHPEcoCount = lowHPEcoCount + 1
							local le = lowHPEcoBuildings[lowHPEcoCount]
							if not le then
								le = {}
								lowHPEcoBuildings[lowHPEcoCount] = le
							end
							le.x = x
							le.z = z
							le.ally = allyTeam
							le.hpFrac = hpFrac
							le.cost = cache.unitCost[defID] or 1000
						end
					end
				end
			end
		end
	end
	tracy.ZoneEnd()

	-- Check air attackers near enemy high-value buildings (raid approach detection)
	-- Weight scales with target cost: T1 buildings (200-500) → 1.5, T2 eco/factories (1000+) → 3.0+
	tracy.ZoneBeginN("W:PIP:TV:AirRaidPairs")
	for i = 1, airAttackerCount do
		local aa = airAttackers[i]
		local bestWeight = 0
		local bestX, bestZ
		for j = 1, hvbCount do
			local hv = highValueBuildings[j]
			if hv.ally ~= aa.ally then -- Different alliance = enemy
				local dx = aa.x - hv.x
				local dz = aa.z - hv.z
				if dx * dx + dz * dz < raidRadiusSq then
					-- Air attacker near enemy building — weight by target value
					local w = 1.5 + math.min(2.0, hv.cost / 1000) -- 1.5→3.5 by cost
					if w > bestWeight then
						bestWeight = w
						bestX = hv.x
						bestZ = hv.z
					end
				end
			end
		end
		if bestWeight > 0 then
			-- Event at the target building (where the drama will happen), not at the attacker
			pipTV.AddEvent(bestX, bestZ, bestWeight, "combat")
		end
	end
	tracy.ZoneEnd()

	-- Check low-HP commanders near enemy ground units
	tracy.ZoneBeginN("W:PIP:TV:CommanderDanger")
	for i = 1, lowHPCommanderCount do
		local lc = lowHPCommanders[i]
		if pipTV.HasEnemyGroundUnitNear(lc.x, lc.z, lc.ally, dangerRadius) then
			-- Low-HP commander near enemies — high drama, scale by how injured
			local weight = 3 + (1 - lc.hpFrac) * 4 -- 3→7 as HP goes 50%→0%
			pipTV.AddEvent(lc.x, lc.z, weight, "combat")
		end
	end
	tracy.ZoneEnd()

	-- Check low-HP expensive eco buildings near enemy ground units
	tracy.ZoneBeginN("W:PIP:TV:EcoDanger")
	for i = 1, lowHPEcoCount do
		local le = lowHPEcoBuildings[i]
		if pipTV.HasEnemyGroundUnitNear(le.x, le.z, le.ally, dangerRadius) then
			-- Low-HP eco building near enemies — scale by cost and injury
			local costFactor = math.min(2.5, le.cost / 1500)
			local weight = 2 + (1 - le.hpFrac) * costFactor -- 2→4.5 for expensive
			pipTV.AddEvent(le.x, le.z, weight, "combat")
		end
	end
	tracy.ZoneEnd()
	tracy.ZoneEnd()
end

-- TV Mode: Director tick — selects the best hotspot to focus on
-- Called from Update(), returns targetX, targetZ, targetZoom or nil if nothing interesting
function pipTV.DirectorTick(dt)
	local now = os.clock()
	local dir = pipTV.director

	-- Check if only one non-gaia allyteam is alive (~every 2s, after game starts)
	-- When detected, signal effective game-over so Update() can trigger zoom-out
	if not dir.effectiveGameOver and now - dir.lastAliveCheck >= 2.0 then
		dir.lastAliveCheck = now
		local gf = Spring.GetGameFrame()
		if gf > 30 * 30 then -- Only check after first 30 seconds (avoid false positive at spawn)
			local gaiaAT = select(6, Spring.GetTeamInfo(Spring.GetGaiaTeamID()))
			local aliveCount = 0
			local allyTeams = Spring.GetAllyTeamList()
			for a = 1, #allyTeams do
				local atID = allyTeams[a]
				if atID ~= gaiaAT then
					-- Check if any team in this allyteam is still alive
					local teams = Spring.GetTeamList(atID)
					for t = 1, #teams do
						local _, _, isDead = Spring.GetTeamInfo(teams[t], false)
						if not isDead then
							aliveCount = aliveCount + 1
							break -- This allyteam is alive, move to next
						end
					end
				end
			end
			if aliveCount <= 1 then
				dir.effectiveGameOver = true -- Signal to Update() to trigger zoom-out
			end
		end
	end

	-- If game is effectively over, return overview (Update will handle the zoom-out transition)
	if dir.effectiveGameOver then
		return Game.mapSizeX / 2, Game.mapSizeZ / 2, config.tvOverviewZoom
	end

	-- Anticipation scan: detect dramatic situations before they happen (~1 Hz)
	if now - dir.lastAnticipationScan >= 1.0 then
		dir.lastAnticipationScan = now
		pipTV.ScanAnticipation(now)
	end

	-- Rebuild hotspots from recent events (pass cached clock to avoid redundant syscall)
	pipTV.BuildHotspots(now)

	local gameFrame = Spring.GetGameFrame()

	-- Before game start, stay on overview — pre-game map markers shouldn't move the camera
	-- Note: can't use gameHasStarted (declared later in file), so check gameFrame directly
	if gameFrame == 0 then
		local offsetX = (pipNumber or 0) * Game.mapSizeX * 0.15
		local overviewX = math.min(Game.mapSizeX * 0.85, Game.mapSizeX / 2 + offsetX)
		return overviewX, Game.mapSizeZ / 2, config.tvOverviewZoom
	end

	-- Early game ramp: blend of time and activity level
	-- Time factor: 0→1 over first 2 minutes (baseline)
	-- Activity factor: 0→1 as peak hotspot weight reaches combat levels (~10+)
	-- Use whichever is higher — so early fights on small maps instantly ramp up
	local timeFactor = math.min(1, gameFrame / (30 * 60 * 2)) -- 0→1 over 2 minutes

	-- Track peak activity across all current hotspots
	for i = 1, pipTV.hotspotCount do
		local hw = pipTV.hotspots[i].weight
		if hw > dir.peakActivity then
			dir.peakActivity = hw
		end
	end
	-- Activity ramp: light skirmishes (weight ~5) → 0.5, real combat (weight ~10+) → 1.0
	local activityFactor = math.min(1, dir.peakActivity / 10)
	local gameMinutes = math.max(timeFactor, activityFactor)

	-- Helper: check if a position is too close to another PIP's TV focus or planned target
	-- Returns a multiplier 0..1 (0 = fully overlapping, 1 = no overlap)
	-- Checks both current focus AND planned next target of other PIPs
	-- Higher-numbered PIPs use a larger exclusion radius to stay further away
	local pipRole = pipNumber or 0 -- pip0 (minimap) = main camera, pip1+ = B-roll cameras
	local coordRadiusMult = 4 + pipRole * 2 -- pip0: 4x, pip1: 6x, pip2: 8x, pip3: 10x
	-- Pre-compute squared radii to avoid sqrt in distance comparisons
	local hotspotRadiusSq = config.tvHotspotRadius * config.tvHotspotRadius
	local coordRadius = config.tvHotspotRadius * coordRadiusMult
	local coordRadiusSq = coordRadius * coordRadius
	local nearbyDriftRadiusSq = (config.tvHotspotRadius * 1.5) * (config.tvHotspotRadius * 1.5)
	local function getCoordinationFactor(x, z)
		local tvFoci = WG.pipTVFocus
		if not tvFoci then
			return 1
		end
		local worstFactor = 1
		for otherPip, focus in pairs(tvFoci) do
			if otherPip ~= pipNumber then
				-- Higher-numbered PIPs yield harder to lower-numbered ones
				local yieldBonus = (otherPip < (pipNumber or 1)) and 1.0 or 0.7

				-- PRIMARY CHECK: Is this hotspot inside what the other PIP is actually showing?
				-- Uses the real camera position + zoom-derived view radius
				if focus.camX and focus.viewRadius then
					local cdx = x - focus.camX
					local cdz = z - focus.camZ
					local cdistSq = cdx * cdx + cdz * cdz
					local vr = focus.viewRadius * (1 + pipRole * 0.3)
					if cdistSq < vr * vr then
						-- Inside the other PIP's view — sqrt only needed for overlap ratio
						local overlap = 1 - (math.sqrt(cdistSq) / vr)
						local penalty = overlap * overlap * yieldBonus
						local penalized = 1 - penalty * 0.98
						if penalized < worstFactor then
							worstFactor = penalized
						end
					end
				end

				-- SECONDARY CHECK: Director target focus (squared distance, sqrt only on hit)
				local fdx = x - focus.x
				local fdz = z - focus.z
				local fdistSq = fdx * fdx + fdz * fdz
				if fdistSq < coordRadiusSq then
					local overlap = 1 - (math.sqrt(fdistSq) / coordRadius)
					local factor = overlap * overlap * yieldBonus
					local penalized = 1 - factor * 0.97
					if penalized < worstFactor then
						worstFactor = penalized
					end
				end
				-- Also check planned target (squared distance, sqrt only on hit)
				if focus.plannedX then
					local pdx = x - focus.plannedX
					local pdz = z - focus.plannedZ
					local pdistSq = pdx * pdx + pdz * pdz
					if pdistSq < coordRadiusSq then
						local overlap = 1 - (math.sqrt(pdistSq) / coordRadius)
						local factor = overlap * overlap * yieldBonus
						local penalized = 1 - factor * 0.85
						if penalized < worstFactor then
							worstFactor = penalized
						end
					end
				end
			end
		end
		return worstFactor
	end

	-- No hotspots at all — idle mode, do a slow overview
	if pipTV.hotspotCount == 0 then
		if dir.idle then
			return nil
		end
		dir.idle = true
		-- Stagger overview position per PIP to avoid identical views
		local offsetX = (pipNumber or 0) * Game.mapSizeX * 0.15
		local overviewX = math.min(Game.mapSizeX * 0.85, Game.mapSizeX / 2 + offsetX)
		return overviewX, Game.mapSizeZ / 2, config.tvOverviewZoom
	end

	dir.idle = false

	-- Check if it's time for a periodic overview shot
	-- Stagger overview timing per PIP so they don't all overview simultaneously
	-- Early game: overview every ~6s instead of every ~18s, scaling up as game progresses
	local overviewInterval = (config.tvOverviewInterval * (0.3 + 0.7 * gameMinutes)) + (pipNumber or 0) * 3
	local timeSinceOverview = now - dir.lastOverviewTime
	if timeSinceOverview >= overviewInterval and not dir.isOverviewShot then
		dir.isOverviewShot = true
		dir.focusStartTime = now
		dir.lastSwitchTime = now
		dir.lastOverviewTime = now
		local offsetX = (pipNumber or 0) * Game.mapSizeX * 0.15
		local overviewX = math.min(Game.mapSizeX * 0.85, Game.mapSizeX / 2 + offsetX)
		return overviewX, Game.mapSizeZ / 2, config.tvOverviewZoom
	end

	-- If in overview, check if duration expired
	if dir.isOverviewShot then
		if (now - dir.focusStartTime) >= config.tvOverviewDuration then
			dir.isOverviewShot = false
			-- Fall through to pick a hotspot
		else
			return nil -- Keep current overview
		end
	end

	-- Time since last switch
	local timeSinceSwitch = now - dir.lastSwitchTime
	local focusTime = now - dir.focusStartTime

	-- Don't switch too fast
	if timeSinceSwitch < config.tvSwitchCooldown then
		-- Keep re-asserting current target if we have one (in case hotspot moved)
		if dir.currentHotspotX then
			-- If another PIP is now watching our area, skip cooldown and force re-evaluation
			local coordFactor = getCoordinationFactor(dir.currentHotspotX, dir.currentHotspotZ)
			if coordFactor < 0.3 then
				-- Another PIP is very close — break cooldown and fall through to scoring
				dir.lastSwitchTime = 0 -- Allow immediate switch
			else
				-- Find the closest hotspot to our current focus to track drift
				local bestDist = math.huge
				local bestH = nil
				for i = 1, pipTV.hotspotCount do
					local h = pipTV.hotspots[i]
					local dx = h.x - dir.currentHotspotX
					local dz = h.z - dir.currentHotspotZ
					local d = dx * dx + dz * dz
					if d < bestDist then
						bestDist = d
						bestH = h
					end
				end
				if bestH and bestDist < config.tvHotspotRadius * config.tvHotspotRadius then
					dir.currentHotspotX = bestH.x
					dir.currentHotspotZ = bestH.z
					dir.currentWeight = bestH.weight
				end
				-- Calculate zoom based on weight: heavier events = closer
				-- Early game: stay more zoomed out
				local cooldownWeightForZoom = dir.currentWeight / (15 + (1 - gameMinutes) * 25)
				local zoom = config.tvOverviewZoom
					+ (config.tvCloseupZoom - config.tvOverviewZoom) * math.min(1, cooldownWeightForZoom)
				zoom = math.min(zoom, config.tvMaxZoom)
				return dir.currentHotspotX, dir.currentHotspotZ, zoom
			end
		end
		if dir.currentHotspotX then
			return nil
		end -- Still in cooldown, no coord conflict
		return nil
	end

	-- Score each hotspot
	-- Higher-numbered PIPs act as "B-roll cameras": they prefer secondary/minor action
	-- pipRole 0 (pip1) = main camera, scores normally
	-- pipRole 1+ = B-roll, dampens high weights and boosts low weights (seeks secondary action)
	local bestScore = -math.huge
	local bestH = nil
	local secondBestScore = -math.huge
	local secondBestH = nil
	for i = 1, pipTV.hotspotCount do
		local h = pipTV.hotspots[i]
		local score = h.weight

		-- B-roll scoring: higher PIPs prefer less dominant hotspots
		-- Compress weight range: score = weight^(1/(1+pipRole))
		-- pip1: score = weight^1 (unchanged), pip2: score = weight^0.5 (sqrt), pip3: weight^0.33
		if pipRole > 0 then
			score = math.pow(math.max(score, 0.01), 1 / (1 + pipRole))
		end

		-- Recency boost: hotspots with very recent events get a big boost
		local recency = now - h.lastEventTime
		if recency < 2 then
			score = score * (2 - recency) -- Up to 2x for events < 2s ago
		end

		-- Variety bonus: areas we haven't visited recently score higher
		-- Higher PIPs get stronger variety bonus to roam more
		score = score + pipTV.GetVarietyBonus(h.x, h.z, now) * (1 + pipRole * 0.5)

		-- Cross-PIP coordination: heavily penalize hotspots watched by another PIP
		score = score * getCoordinationFactor(h.x, h.z)

		-- Penalty for being too close to current focus (encourage switching)
		-- Uses squared distance to avoid sqrt
		if dir.currentHotspotX and focusTime > config.tvFocusDuration then
			local dx = h.x - dir.currentHotspotX
			local dz = h.z - dir.currentHotspotZ
			if dx * dx + dz * dz < hotspotRadiusSq then
				score = score * 0.5 -- Penalize staying on same spot too long
			end
		end

		if score > bestScore then
			secondBestScore = bestScore
			secondBestH = bestH
			bestScore = score
			bestH = h
		elseif score > secondBestScore then
			secondBestScore = score
			secondBestH = h
		end
	end

	if not bestH then
		return nil
	end

	-- Publish our planned next target so other PIPs can avoid it
	if WG.pipTVFocus and WG.pipTVFocus[pipNumber] then
		WG.pipTVFocus[pipNumber].plannedX = bestH.x
		WG.pipTVFocus[pipNumber].plannedZ = bestH.z
		-- Also publish 2nd-best as fallback info
		if secondBestH then
			WG.pipTVFocus[pipNumber].altX = secondBestH.x
			WG.pipTVFocus[pipNumber].altZ = secondBestH.z
		end
	end

	-- Decide whether to switch from current target
	-- Higher-numbered PIPs stay longer on their (secondary) targets
	local effectiveFocusDuration = config.tvFocusDuration * (1 + pipRole * 0.5) -- pip2: 1.5x, pip3: 2x
	local shouldSwitch = false
	if not dir.currentHotspotX then
		shouldSwitch = true
	elseif focusTime >= effectiveFocusDuration then
		-- Time to consider switching
		-- Switch if new target is significantly more interesting OR we've been here too long
		if bestScore > dir.currentWeight * 1.3 or focusTime > effectiveFocusDuration * 2 then
			shouldSwitch = true
		end
	elseif bestScore > dir.currentWeight * 3.5 then
		-- Emergency switch: something much more interesting happened elsewhere
		shouldSwitch = true
	end

	if shouldSwitch then
		-- Proximity check: if the new target is close to current, just drift there
		-- without resetting focus timer (avoids unnecessary "switch" churn)
		-- Uses pre-computed nearbyDriftRadiusSq to avoid sqrt
		local isNearbyDrift = false
		if dir.currentHotspotX then
			local sdx = bestH.x - dir.currentHotspotX
			local sdz = bestH.z - dir.currentHotspotZ
			if sdx * sdx + sdz * sdz < nearbyDriftRadiusSq then
				isNearbyDrift = true
			end
		end

		dir.currentHotspotX = bestH.x
		dir.currentHotspotZ = bestH.z
		dir.currentWeight = bestH.weight
		-- Always reset lastSwitchTime to enforce cooldown even for nearby drifts.
		-- Without this, two close hotspots trading "best" score ping-pong every
		-- director tick (~0.15s) because the cooldown check never triggers.
		dir.lastSwitchTime = now
		if not isNearbyDrift then
			-- Full switch: also reset focus timer and record visit
			dir.focusStartTime = now
			pipTV.RecordVisit(bestH.x, bestH.z)
		end
		-- Update shared focus for cross-PIP coordination
		if WG.pipTVFocus and WG.pipTVFocus[pipNumber] then
			WG.pipTVFocus[pipNumber].x = bestH.x
			WG.pipTVFocus[pipNumber].z = bestH.z
		end
	else
		-- Not switching: keep currentWeight up to date with the hotspot's live weight
		-- so the switch threshold stays calibrated (prevents stale-weight easy switches)
		if dir.currentHotspotX then
			for i = 1, pipTV.hotspotCount do
				local h = pipTV.hotspots[i]
				local dx = h.x - dir.currentHotspotX
				local dz = h.z - dir.currentHotspotZ
				if dx * dx + dz * dz < config.tvHotspotRadius * config.tvHotspotRadius then
					dir.currentWeight = math.max(dir.currentWeight, h.weight)
					break
				end
			end
		end
	end

	-- Calculate zoom based on weight: heavier hotspot = zoom in closer
	-- Early game: stay more zoomed out (need more weight to zoom in)
	local weightForZoom = dir.currentWeight / (15 + (1 - gameMinutes) * 25) -- early: need ~40 weight for max zoom
	local zoom = config.tvOverviewZoom + (config.tvCloseupZoom - config.tvOverviewZoom) * math.min(1, weightForZoom)
	zoom = math.min(zoom, config.tvMaxZoom)

	return dir.currentHotspotX, dir.currentHotspotZ, zoom
end

-- TV Mode: Camera controller tick — smoothly moves PIP camera toward director target
-- This is separate from the director; it only handles interpolation
function pipTV.CameraUpdate(dt)
	if not pipTV.camera.active then
		return
	end

	-- Throttle director: run heavy decision-making (hotspot clustering + scoring) at ~7 Hz
	-- Camera interpolation still runs every frame for smooth movement
	local cam = pipTV.camera
	cam.directorTimer = cam.directorTimer + dt
	if cam.directorTimer >= 0.15 then
		cam.directorTimer = 0
		local tx, tz, tzoom = pipTV.DirectorTick(dt)
		if tx then
			cam.targetX = tx
			cam.targetZ = tz
			local newZoom = math.max(tzoom, GetEffectiveZoomMin())
			-- Low-pass filter on zoom target: blend 60% toward the new value per director tick.
			-- This prevents momentary weight spikes (big explosion → decay) from causing
			-- abrupt zoom target jumps that the camera then has to chase and reverse.
			-- Takes ~3 director ticks (~0.45s) to converge on a sustained change.
			if cam.targetZoom then
				cam.targetZoom = cam.targetZoom + (newZoom - cam.targetZoom) * 0.6
			else
				cam.targetZoom = newZoom
			end
		end
	end

	if cam.targetX then
		EaseCameraTo(
			cam.targetX,
			cam.targetZ,
			cam.targetZoom,
			dt,
			config.tvPanSpeed,
			config.tvZoomSpeed,
			config.tvZoomOutSpeedFactor
		)
		-- Keep the targets on the view, so the main loop's smoothing has nothing left to do
		cameraState.targetWcx, cameraState.targetWcz = cameraState.wcx, cameraState.wcz
		cameraState.targetZoom = cameraState.zoom
	end

	-- Publish actual camera position + view radius for cross-PIP coordination
	-- Only update when position changed significantly (>50 world units) to reduce table writes
	if WG.pipTVFocus and WG.pipTVFocus[pipNumber] then
		local pubDx = cameraState.targetWcx - cam.lastPublishX
		local pubDz = cameraState.targetWcz - cam.lastPublishZ
		if pubDx * pubDx + pubDz * pubDz > 2500 then -- 50^2
			cam.lastPublishX = cameraState.targetWcx
			cam.lastPublishZ = cameraState.targetWcz
			WG.pipTVFocus[pipNumber].camX = cameraState.targetWcx
			WG.pipTVFocus[pipNumber].camZ = cameraState.targetWcz
			local zoom = cameraState.targetZoom or 0.15
			WG.pipTVFocus[pipNumber].viewRadius = 1200 / math.max(zoom, 0.05)
		end
	end
end

-- Ghost building cache: enemy buildings seen but no longer in direct LOS
-- Position is static (buildings don't move), drawn from cache when out of LOS
-- Mirrors engine minimap ghost building behavior at last known position
-- key = unitID, value = { defID = unitDefID, x = worldX, z = worldZ, teamID = teamID }
local ghostBuildings = {}

-- Building position caches: buildings never move, avoiding per-frame GetUnitBasePosition
local ownBuildingPosX = {} -- [unitID] = worldX
local ownBuildingPosZ = {} -- [unitID] = worldZ

local drawData = {
	hoveredUnitID = nil,
	lastSelectionboxEnabled = nil,
	unitOutlineList = nil,
	radarDotList = nil,
}

-- Reusable table pools to reduce GC pressure
-- These tables are reused across frames instead of being allocated/deallocated repeatedly
-- This significantly reduces garbage collection overhead in performance-critical draw paths
local pools = {
	selectableUnits = {}, -- Reused for GetUnitsInBox results
	unitsToShow = {}, -- Reused for DrawCommandQueuesOverlay unit list
	stillAlive = {}, -- Reused for UpdateTracking alive units
	cmdOpts = { alt = false, ctrl = false, meta = false, shift = false, right = false }, -- Reused for GetCmdOpts
	buildPositions = {}, -- Reused for CalculateBuildDragPositions
	buildsByTexture = {}, -- Reused for DrawQueuedBuilds texture grouping
	buildCountByTexture = {}, -- Reused for DrawQueuedBuilds counts
	savedDim = { l = 0, r = 0, b = 0, t = 0 }, -- Reused for R2T dimension backup
	projectileColor = { 1, 0.5, 0, 1 }, -- Reused for DrawProjectile default color
	yellowColor = { 1, 1, 0, 1 }, -- Reused for non-blaster weapon projectile color
	greyColor = { 0.7, 0.7, 0.7, 1 }, -- Reused for debris projectile color
	trackingMerge = {}, -- Reused for tracking unit merge operations
	trackingTempSet = {}, -- Reused for tracking unit deduplication
	activeTrails = {}, -- Reused for tracking active missile trails
	visibleButtons = {}, -- Reused for button visibility computation
	aliveTeammates = {}, -- Reused for GetAliveTeammates in per-frame UI paths
	trackingOutlineColor = { 1, 1, 1, 0.22 }, -- Reused for the tracking border's default outline color
	trackingTeamColor = { 1, 1, 1, 0.5 }, -- Reused for the tracking border's team color
	emptySelectionSet = {}, -- Reused empty selected-set sentinel for tracking mode
	comHealthBars = {}, -- Reused commander health bar entries
	cursorArcRanges = {
		{ math.pi / 2 - math.pi / 8, math.pi / 2 + math.pi / 8 },
		{ 0 - math.pi / 8, 0 + math.pi / 8 },
		{ 3 * math.pi / 2 - math.pi / 8, 3 * math.pi / 2 + math.pi / 8 },
		{ math.pi - math.pi / 8, math.pi + math.pi / 8 },
	}, -- Reused ally cursor arc definitions
	liveSet = {}, -- Reused unit-membership set for ghost visibility checks
	scratchQuad = { x1 = 0, y1 = 0, x2 = 0, y2 = 0 }, -- Reused vertices for DrawScratchQuad
	scratchArc = { cx = 0, cy = 0, radius = 0, start = 0, finish = 0, segments = 0 }, -- Reused params for DrawScratchArc
	scratchTexQuad = { l = 0, b = 0, r = 0, t = 0 }, -- Reused bounds for textured quad callback
	lineClamp = { x1 = 0, y1 = 0, x2 = 0, y2 = 0 }, -- Reused line endpoints for BeginEnd line callback
	minimapViewRect = { halfWidth = 0, halfHeight = 0, cx = 0, cy = 0 }, -- Reused DrawInMiniMap chamfer params
	cameraViewVerts = {}, -- Reused flat vertex buffer for DrawCameraViewBounds edge quads
	cameraViewVertexCount = 0,
	cameraViewCache = { valid = false, points = {} }, -- Cached chamfer points and inputs for DrawCameraViewBounds
	unitsR2T = { uW = 0, uH = 0, resScale = 1, currentRotation = 0, pregameIdleInterval = 0.12 }, -- Reused UpdateR2TUnits render context
}

-- Per-frame selected-units cache: avoids 5+ redundant Spring.GetSelectedUnits() calls per frame,
-- each of which allocates a new Lua table with N entries (N = selected unit count).
local frameSel = nil -- Cached array from Spring.GetSelectedUnits() (lazy, set on first use)
local frameSelCount = 0 -- Cached count from Spring.GetSelectedUnitsCount() (set at start of DrawScreen)

-- Tracked-player selected-unit cache for PIP.
-- Filled incrementally by selectedUnits call-ins; seeded once from WG allyselectedunits
-- snapshot so toggling/reloading PIP does not miss already-selected units.
local trackedPlayerSelections = {}
local trackedPlayerSelectionSeeded = {}

local function GetPlayerSelectedUnitsFromWG()
	local wgApi = WG.allyselectedunits
	return wgApi and wgApi.getPlayerSelectedUnits
end

local function CanSkipUntrackedSelectionUpdate(playerID)
	return not trackedPlayerSelections[playerID]
		and interactionState.trackingPlayerID ~= playerID
		and GetPlayerSelectedUnitsFromWG() ~= nil
end

local function SeedTrackedPlayerSelectionsFromWG(playerID)
	if not playerID or trackedPlayerSelectionSeeded[playerID] then
		return
	end

	trackedPlayerSelectionSeeded[playerID] = true
	local getPlayerSelectedUnits = GetPlayerSelectedUnitsFromWG()
	if not getPlayerSelectedUnits then
		return
	end

	local snapshot = getPlayerSelectedUnits(playerID)
	if not snapshot then
		return
	end

	local selectedByPlayer = {}
	for unitID in pairs(snapshot) do
		selectedByPlayer[unitID] = true
	end
	trackedPlayerSelections[playerID] = selectedByPlayer
end

local function GetTrackedPlayerSelections(playerID)
	if not playerID then
		return pools.emptySelectionSet
	end

	local selectedByPlayer = trackedPlayerSelections[playerID]
	if not selectedByPlayer then
		SeedTrackedPlayerSelectionsFromWG(playerID)
		selectedByPlayer = trackedPlayerSelections[playerID]
		if not selectedByPlayer then
			selectedByPlayer = {}
			trackedPlayerSelections[playerID] = selectedByPlayer
		end
	end
	return selectedByPlayer
end

-- Routes of the units whose orders are shown. A route is read again when its unit comes into view or
-- gets an order, and in turns otherwise: a unit working through its queue gives no event.
local cmdQueueCache = {
	waypoints = {}, -- [unitID] = { n, stale, seen, [1..n] = { x, z, cmdID } }
	counter = 0, -- redraws of the overlay
	turn = 0, -- position of the last unit refreshed in turns
	pending = false, -- routes are waiting for a refresh
	REFRESH_LIMIT = 300, -- routes read per redraw at most, besides the turns
	TURN_REDRAWS = 15, -- every route has had its turn within this many redraws
}

-- Segment deduplication for command-queue rendering: avoids drawing the same
-- waypoint→waypoint segment multiple times when many units share overlapping
-- build queues. Uses a generation counter so the table never needs clearing.
local cmdSegDedup = {} -- [startCell][endCell] = generation
local cmdSegDedupGen = 0

-- Reused scratch vars/callbacks for hot BeginEnd paths (avoids per-iteration closure allocs)
local function DrawScratchQuad()
	local sq = pools.scratchQuad
	glFunc.Vertex(sq.x1, sq.y1)
	glFunc.Vertex(sq.x2, sq.y1)
	glFunc.Vertex(sq.x2, sq.y2)
	glFunc.Vertex(sq.x1, sq.y2)
end

local function DrawScratchArc()
	local sa = pools.scratchArc
	for i = 0, sa.segments do
		local t = i / sa.segments
		local angle = sa.start + (sa.finish - sa.start) * t
		local x = sa.cx + math.cos(angle) * sa.radius
		local y = sa.cy + math.sin(angle) * sa.radius
		glFunc.Vertex(x, y)
	end
end

pools.DrawLineClamp = function()
	local l = pools.lineClamp
	glFunc.Vertex(l.x1, l.y1)
	glFunc.Vertex(l.x2, l.y2)
end

pools.DrawMinimapViewRectLoop = function()
	local s = pools.minimapViewRect
	glFunc.Vertex(-s.halfWidth + s.cx, -s.halfHeight)
	glFunc.Vertex(s.halfWidth - s.cx, -s.halfHeight)
	glFunc.Vertex(s.halfWidth, -s.halfHeight + s.cy)
	glFunc.Vertex(s.halfWidth, s.halfHeight - s.cy)
	glFunc.Vertex(s.halfWidth - s.cx, s.halfHeight)
	glFunc.Vertex(-s.halfWidth + s.cx, s.halfHeight)
	glFunc.Vertex(-s.halfWidth, s.halfHeight - s.cy)
	glFunc.Vertex(-s.halfWidth, -s.halfHeight + s.cy)
end

pools.CameraViewChamferPoints = function(x1, y1, x2, y2, cornerX, cornerY, chamfer)
	local dx1, dy1 = x1 - cornerX, y1 - cornerY
	local dx2, dy2 = x2 - cornerX, y2 - cornerY
	local len1 = math.sqrt(dx1 * dx1 + dy1 * dy1)
	local len2 = math.sqrt(dx2 * dx2 + dy2 * dy2)

	if len1 < 0.001 or len2 < 0.001 then
		return cornerX, cornerY, cornerX, cornerY
	end

	local c1x = math.floor(cornerX + (dx1 / len1) * chamfer) + 0.5
	local c1y = math.floor(cornerY + (dy1 / len1) * chamfer) + 0.5
	local c2x = math.floor(cornerX + (dx2 / len2) * chamfer) + 0.5
	local c2y = math.floor(cornerY + (dy2 / len2) * chamfer) + 0.5

	return c1x, c1y, c2x, c2y
end

pools.CameraViewAppendEdgeQuad = function(data, idx, x1, y1, x2, y2, halfW)
	local dx, dy = x2 - x1, y2 - y1
	local len = math.sqrt(dx * dx + dy * dy)
	if len < 0.001 then
		return idx
	end

	local nx, ny = (-dy / len) * halfW, (dx / len) * halfW
	data[idx] = x1 - nx
	data[idx + 1] = y1 - ny
	data[idx + 2] = x1 + nx
	data[idx + 3] = y1 + ny
	data[idx + 4] = x2 + nx
	data[idx + 5] = y2 + ny
	data[idx + 6] = x2 - nx
	data[idx + 7] = y2 - ny
	return idx + 8
end

pools.DrawCameraViewEdgeQuads = function()
	local data = pools.cameraViewVerts
	local n = pools.cameraViewVertexCount
	for i = 1, n, 2 do
		glFunc.Vertex(data[i], data[i + 1])
	end
end

-- Maximum number of units whose full waypoint chains are drawn.
-- When 50 constructors share the same build targets, drawing more than ~6
-- full chains is pure visual overlap with zero benefit.
local CMD_MAX_CHAIN_UNITS = 6

----------------------------------------------------------------------------------------------------
-- GL4 Instanced Icon Rendering State
----------------------------------------------------------------------------------------------------
-- GPU-driven icon rendering: replaces the CPU-heavy DrawUnit+DrawIcons pipeline with a single
-- instanced draw call via a texture atlas + VBO + geometry shader.
-- Benefits: eliminates per-icon texture switches, per-icon draw calls, and most per-unit API calls.
-- Prefer GS when available, but each shader path still compile-probes and falls back.
local pipUseGeometryShader = (gl.LuaShader and gl.LuaShader.isGeometryShaderSupported) or false

local gl4Icons = {
	INSTANCE_STEP = 12, -- floats per icon instance (3 x vec4)
	MAX_INSTANCES = 16384, -- pre-allocated capacity (covers 16k units without resize)
	LAYER_GROUND = 10, -- first mobile icontype drawOrder (lower ones are structures); also the fallback
	enabled = false, -- Set true after successful init
	atlas = nil, -- Engine '$icons' texture string
	atlasUVs = {}, -- [unitDefID] = {u0, v0, u1, v1} (UV rect in atlas, Y-flipped)
	defaultUV = nil, -- UV for PipBlip fallback icon
	vbo = nil, -- Raw GL VBO (no InstanceVBOTable overhead)
	vao = nil, -- VAO with VBO attached
	shader = nil, -- Compiled GLSL shader program
	shaderUsesGS = true, -- true when shader expects point->GS expansion
	uniformLocs = {}, -- Cached uniform locations
	unitDefCache = {}, -- [unitID] = unitDefID (lazy-populated, cleared on unit death/give)
	unitTeamCache = {}, -- [unitID] = teamID (lazy-populated, cleared on unit give)
	unitDefLayer = {}, -- [unitDefID] = icontype drawOrder (see gamedata/icontypes.lua) — built once at init
	maxLayer = 10, -- highest drawOrder in use, at least LAYER_GROUND
	instanceData = nil, -- Pre-allocated flat float array (MAX_INSTANCES * INSTANCE_STEP)
	sortKeys = {}, -- [unitID] = sortKey (layer*1e5 + z) for stable position-based draw order
	cachedPosX = {}, -- [unitID] = worldX (cached from sort pass, reused in processUnit)
	cachedPosZ = {}, -- [unitID] = worldZ (cached from sort pass, reused in processUnit)
	_buildingBuf = {}, -- Reused buffer: immobile building IDs for current frame
	_mobileBuf = {}, -- Reused buffer: fast mobile unit IDs (aircraft, commanders)
	_slowMobileBuf = {}, -- Reused buffer: slow mobile unit IDs (ground units)
	isFastMobile = {}, -- [unitID] = true (fast) / false (slow) — cached speed tier for mobile units
	_bldgSortedCache = {}, -- Cached sorted building IDs (re-sorted only when set changes)
	_lastBldgHash = 0, -- Additive hash of building ID set for change detection
	_lastBldgCount = 0, -- Count of buildings for change detection
	_prevBuildingLen = 0, -- Previous frame building buffer length (for stale-clear)
	_prevMobileLen = 0, -- Previous frame fast mobile buffer length (for stale-clear)
	_prevSlowMobileLen = 0, -- Previous frame slow mobile buffer length (for stale-clear)
	-- Dual VBO: separate building VBO for independent update frequency
	bldgVbo = nil, -- Building+ghost VBO (uploaded only when building state changes)
	bldgVao = nil, -- VAO for building VBO
	bldgInstanceData = nil, -- Pre-allocated flat array for building+ghost icon data
	_bldgVboValid = false, -- Building VBO has current data (skip upload)
	_bldgVboUsedElements = 0, -- Elements in building VBO
	_bldgVboHadOverlay = false, -- Previous upload had selection/flash/tracking/selfD overlays
	_bldgVboGhostHash = 0, -- Ghost ID hash for change detection
	_bldgVboGhostCount = 0, -- Ghost element count for change detection
	-- Slow mobile VBO: separate buffer for ground mobile icons (uploaded less frequently)
	slowVbo = nil, -- Slow mobile VBO (ground units; rebuilt less often than fast mobile)
	slowVao = nil, -- VAO for slow mobile VBO
	slowInstanceData = nil, -- Pre-allocated flat array for slow mobile icon data
	_slowVboValid = false, -- Slow mobile VBO has current data (skip upload)
	_slowVboUsedElements = 0, -- Elements in slow mobile VBO
	_slowVboHadOverlay = false, -- Previous upload had overlays
	quadVBO = nil, -- Shared per-vertex quad template for NoGS instanced path
	unitpicWarm = { warmed = {}, queued = {}, queuedSet = {}, count = 0, ready = false }, -- Incremental buildpic texture warm-up
	unitpicsActive = false, -- Latched after warm-up; cleared only below the zoom threshold or when disabled
	unitpicGeometry = {}, -- Reused rounded geometry by unitDefID
	unitpicGeometryGeneration = 0,
}

-- Persistent sort comparator for icon draw order (avoids per-frame closure allocation)
-- Two-level: primary key (layer + Z depth), tiebreaker is unitID (always unique → deterministic)
local function gl4IconSortCmp(a, b)
	local ka, kb = gl4Icons.sortKeys[a], gl4Icons.sortKeys[b]
	if ka ~= kb then
		return ka < kb
	end
	return a < b
end

function gl4Icons.ResetUnitpicWarmQueue()
	local warm = gl4Icons.unitpicWarm
	for defID in pairs(warm.queuedSet) do
		warm.queuedSet[defID] = nil
	end
	for i = 1, warm.count do
		warm.queued[i] = nil
	end
	warm.count = 0
end

function gl4Icons.QueueUnitpicWarm(defID)
	local warm = gl4Icons.unitpicWarm
	if defID and not warm.warmed[defID] and not warm.queuedSet[defID] then
		warm.count = warm.count + 1
		warm.queued[warm.count] = defID
		warm.queuedSet[defID] = true
	end
end

-- Icon scale on top of MinimapIconScale: part of the in-world icon scale (UnitIconScaleUI, the
-- "Icon scale" setting; config.iconScaleUIShare of its distance from 1). Config reads cached
-- (TTL 1s): several per-render paths need them and Spring.GetConfigFloat is an engine call.
-- Lua writes reset the expiry (SettingChanged); the TTL catches console and engine writes.
function gl4Icons.GetIconScale()
	local nowClock = os.clock()
	if nowClock >= (gl4Icons.iconScaleExpiry or 0) then
		gl4Icons.iconScaleUICached = Spring.GetConfigFloat("UnitIconScaleUI", 1)
		gl4Icons.minimapIconScaleCached = Spring.GetConfigFloat("MinimapIconScale", 3.5)
		config.minimapShowUnits = Spring.GetConfigInt("PipMinimapUnits", 1) == 1
		gl4Icons.iconScaleExpiry = nowClock + 1.0
	end
	return 1 + (gl4Icons.iconScaleUICached - 1) * config.iconScaleUIShare
end

function gl4Icons.GetIconBaseSize()
	return gl4Icons.GetIconScale() * gl4Icons.minimapIconScaleCached
end

function gl4Icons.DeactivateUnitpics()
	if not gl4Icons.unitpicsActive then
		return
	end
	gl4Icons.unitpicsActive = false

	-- Dense icon mode can otherwise reuse VBO blocks and positions from before
	-- unitpics became active, producing one stale icon frame during zoom-out.
	gl4Icons._vboValid = false
	gl4Icons._vboUsedElements = 0
	gl4Icons._mobileBlock = nil
	gl4Icons._mobileBlockAge = nil
	gl4Icons._slowVboValid = false
	gl4Icons._slowVboUsedElements = 0
	gl4Icons._slowMobileBlock = nil
	gl4Icons._slowMobileBlockAge = nil
	for unitID in pairs(gl4Icons.cachedPosX) do
		gl4Icons.cachedPosX[unitID] = nil
	end
	for unitID in pairs(gl4Icons.cachedPosZ) do
		gl4Icons.cachedPosZ[unitID] = nil
	end
end

function gl4Icons.FlushUnitpicWarmQueue(cacheUnitPic)
	local warm = gl4Icons.unitpicWarm
	local count = warm.count
	if count <= 0 then
		return true, 0
	end

	tracy.ZoneBeginN("W:PIP:Icons:UnitpicWarmup")
	local limit = math.min(count, config.unitpicWarmupPerFrame)
	local startTime = Spring.GetTimer()
	local processed = 0
	local allWarmed = true
	for i = 1, limit do
		local defID = warm.queued[i]
		if warm.warmed[defID] then
			processed = processed + 1
		else
			-- Always attempt one texture so an expensive bind cannot stall the queue forever.
			if processed > 0 and Spring.DiffTimers(Spring.GetTimer(), startTime) >= config.unitpicWarmupTimeBudget then
				break
			end
			local tex = cacheUnitPic[defID]
			if tex then
				local textureBound = glFunc.Texture(tex)
				if textureBound then
					warm.warmed[defID] = true
				else
					allWarmed = false
				end
			else
				allWarmed = false
			end
			processed = processed + 1
		end
	end
	glFunc.Texture(false)
	for i = 1, count do
		local defID = warm.queued[i]
		if defID then
			warm.queuedSet[defID] = nil
		end
		warm.queued[i] = nil
	end
	warm.count = 0
	tracy.ZoneEnd()

	return allWarmed and processed == count, count
end

-- Cached factors for WorldToPipCoords (performance optimization)
-- Declared here (before GL4 primitive code) so GL4 helper functions can close over them.
local wtp = { scaleX = 1, scaleZ = 1, offsetX = 0, offsetZ = 0 }

-- GL4 Primitive Rendering (explosions, projectiles, beams, command lines)
local gl4Prim = {
	LINE_STEP = 6, -- floats per vertex: worldX, worldZ, r, g, b, a
	LINE_MAX = 16384, -- max vertices (8192 line segments)
	MAP_LINE_MAX = 4096, -- max persistent map drawing segments
	MAP_LINE_CLEANUP_INTERVAL = 0.25,
	CIRCLE_STEP = 12, -- floats per instance: 3 x vec4
	CIRCLE_MAX = 2048, -- max circle instances
	QUAD_STEP = 16, -- floats per instance: position, color, angle, atlas UV rect
	QUAD_MAX = 4096, -- max quad instances
	quadAtlasTexture = "LuaUI/Images/pip/pip_projectile_atlas.png",
	quadAtlasSprites = {
		-- 512x64 atlas, eight 64x64 cells; half-pixel inset prevents neighbor bleeding.
		solid = { 1.5 / 512, 1.5 / 64, 62.5 / 512, 62.5 / 64 },
		missile = { 65 / 512, 0.5 / 64, 127 / 512, 63.5 / 64 },
		blaster = { 128 / 512, 0.5 / 64, 191 / 512, 63.5 / 64 },
		bomb = { 192 / 512, 0.5 / 64, 255 / 512, 63.5 / 64 },
		shell = { 256 / 512, 0.5 / 64, 319 / 512, 63.5 / 64 },
		debris = { 320 / 512, 0.5 / 64, 383 / 512, 63.5 / 64 },
		plasma = { 384 / 512, 0.5 / 64, 447 / 512, 63.5 / 64 },
		flame = { 448 / 512, 0.5 / 64, 511 / 512, 63.5 / 64 },
	},
	enabled = false,
	useGeometryShader = true,
	quadVBO = nil,
	-- Circles (explosions, plasma, flame, lightning impacts)
	circles = {
		vbo = nil,
		vao = nil,
		shader = nil,
		data = nil,
		count = 0,
		uniformLocs = {},
	},
	-- Quads (missiles, blasters)
	quads = {
		vbo = nil,
		vao = nil,
		shader = nil,
		data = nil,
		count = 0,
		uniformLocs = {},
	},
	-- Lines by width category (each has own VBO/VAO, shared shader)
	glowLines = { vbo = nil, vao = nil, data = nil, count = 0 }, -- thick (beam/lightning glow)
	coreLines = { vbo = nil, vao = nil, data = nil, count = 0 }, -- medium (beam/lightning core)
	normLines = { vbo = nil, vao = nil, data = nil, count = 0 }, -- thin (order lines)
	mapLines = { vbo = nil, vao = nil, data = nil, count = 0 }, -- persistent map drawing lines
	lineShader = nil,
	lineUniformLocs = {},
}

-- Line segments with a per-instance pixel width (laser beams, missile and plasma trails),
-- drawn in one call where the immediate-mode lines used to be drawn.
---@class PipSegmentBatch
---@field STEP integer floats per instance: x1, z1, x2, z2, r, g, b, a1, a2, width, 0, 0
---@field MAX integer
---@field enabled boolean
---@field data number[]
---@field count integer
---@field vbo VBO?
---@field vao VAO?
---@field shader integer?
---@field uniformLocs table<string, integer>?
gl4Prim.segments = {
	STEP = 12,
	MAX = 16384,
	enabled = false,
	data = {},
	count = 0,
}

-- One explosion instance ring (fields described in gl4Prim.explosions.NewRing)
---@class PipExplosionRing
---@field vbo VBO
---@field vao VAO
---@field data number[]
---@field owner table<integer, table>
---@field expiry table<integer, integer>
---@field used number
---@field head number
---@field tail number
---@field liveCount number
---@field dirtyFirst number
---@field dirtyCount number
---@field wheel table<integer, number[]> radii of the explosions that expire at frame % WHEEL
---@field wheelLightning table<integer, integer>
---@field counts table<number, integer>
---@field radii number[]
---@field radiiDirty boolean
---@field alive number
---@field lightning number
---@field lastFrame number?
---@field losKey integer|false
---@field stamp integer?

-- Explosions: each one is written once into an instance ring when it happens; the shader
-- animates every layer from the game frame, so the per-refresh cost does not grow with the
-- number of explosions. `live` holds game explosions, `hist` the ones replayed while rewinding.
---@class PipExplosionBatches
---@field STEP integer floats per instance: 4 x vec4
---@field CAPACITY integer
---@field WHEEL integer expiry wheel slots (game frames); explosions live at most 63 frames
---@field MAIN_FIRST integer mesh vertex ranges, 6 vertices per quad: 6 layered circles,
---@field MAIN_COUNT integer
---@field SPARK_FIRST integer 9 lightning sparks,
---@field SPARK_COUNT integer
---@field OVERLAY_FIRST integer 2 above-icons glow circles
---@field OVERLAY_COUNT integer
---@field enabled boolean
---@field baseInstance boolean
---@field shader integer?
---@field uniformLocs table<string, integer>?
---@field meshVBO VBO?
---@field live PipExplosionRing?
---@field hist PipExplosionRing?
---@field pendingRing PipExplosionRing? ring to draw in this refresh's GL4FlushEffects
---@field pendingFrame number
---@field pendingMinRadius number
---@field pendingSparks boolean
---@field histAlive integer
---@field histOverlay integer
---@field histLightning integer
---@field histCounts table<number, integer>
---@field histRadii number[]
---@field [string] any
gl4Prim.explosions = {
	STEP = 16,
	CAPACITY = 4096,
	WHEEL = 128,
	MAIN_FIRST = 0,
	MAIN_COUNT = 36,
	SPARK_FIRST = 36,
	SPARK_COUNT = 54,
	OVERLAY_FIRST = 90,
	OVERLAY_COUNT = 12,
	enabled = false,
	baseInstance = false,
	pendingFrame = 0,
	pendingMinRadius = 0,
	pendingSparks = false,
	histAlive = 0,
	histOverlay = 0,
	histLightning = 0,
	histCounts = {},
	histRadii = {},
}

-- One preallocated instance per active builder and one draw call for the layer.
-- Worker tasks are sampled at sim cadence; UV motion stays smooth between scans.
gl4Prim.nanoStreams = {
	INSTANCE_STEP = 8,
	SCAN_FRAMES = 2,
	TEXTURE = "bitmaps/projectiletextures/nanopart.tga",
	enabled = false,
	vbo = nil,
	vao = nil,
	shader = nil,
	data = nil,
	count = 0,
	lastScanFrame = -1000,
	lastViewAllyTeamID = false,
	uniformLocs = {},
}

gl4Prim.nanoStreams.shaderCode = {
	vertex = [[
		#version 330
		layout(location = 0) in vec2 quadPos;
		layout(location = 1) in vec4 endpoints;
		layout(location = 2) in vec4 colorUsage;

		uniform vec2 wtp_scale;
		uniform vec2 wtp_offset;
		uniform vec2 ndcScale;
		uniform vec2 rotSC;
		uniform vec2 rotCenter;
		uniform float gameTime;
		uniform float uiScale;
		uniform float cameraZoom;

		out vec4 f_color;
		out vec2 f_texCoord;

		void main() {
			vec2 startPos = wtp_offset + endpoints.xy * wtp_scale;
			vec2 endPos = wtp_offset + endpoints.zw * wtp_scale;
			vec2 startDelta = startPos - rotCenter;
			vec2 endDelta = endPos - rotCenter;
			startPos = rotCenter + vec2(startDelta.x * rotSC.y - startDelta.y * rotSC.x, startDelta.x * rotSC.x + startDelta.y * rotSC.y);
			endPos = rotCenter + vec2(endDelta.x * rotSC.y - endDelta.y * rotSC.x, endDelta.x * rotSC.x + endDelta.y * rotSC.y);

			vec2 delta = endPos - startPos;
			float lineLength = max(length(delta), 1.0);
			vec2 perpendicular = vec2(-delta.y, delta.x) / lineLength;
			float along = quadPos.y * 0.5 + 0.5;
			float packedUsage = colorUsage.a;
			float flowDirection = 1.0;
			float usage = packedUsage;
			if (packedUsage >= 1.5) {
				usage = packedUsage - 2.0;
				flowDirection = -1.0;
			} else if (packedUsage <= -1.5) {
				usage = -1.0;
				flowDirection = -1.0;
			}
			float strength = usage < 0.0 ? 0.65 : sqrt(clamp(usage, 0.0, 1.0));
			float widthZoom = clamp(sqrt(max(cameraZoom, 0.01) / 0.25), 0.75, 2.0);
			float halfWidth = (0.65 + strength * 0.7) * widthZoom * uiScale * 2.0;
			vec2 pipPos = mix(startPos, endPos, along) + perpendicular * quadPos.x * halfWidth;

			gl_Position = vec4(pipPos * ndcScale - 1.0, 0.0, 1.0);
			f_color = vec4(colorUsage.rgb, usage < 0.0 ? 0.48 : 0.12 + strength * 0.5);
			float repeatZoomCompensation = 0.55 / max(cameraZoom, 0.01);
			float repeats = max(lineLength * repeatZoomCompensation / (14.0 * uiScale), 2.0);
			f_texCoord = vec2(along * repeats - gameTime * 2.4 * flowDirection, quadPos.x * 0.5 + 0.5);
		}
	]],
	fragment = [[
		#version 330
		uniform sampler2D nanoTex;

		in vec4 f_color;
		in vec2 f_texCoord;
		out vec4 fragColor;

		void main() {
			vec4 texel = texture(nanoTex, vec2(fract(f_texCoord.x), f_texCoord.y));
			fragColor = vec4(f_color.rgb * texel.rgb, f_color.a * texel.a);
		}
	]],
	uniformInt = { nanoTex = 0 },
}

-- Consolidated cache tables
local cache = {
	noModelFeatures = {},
	unreclaimableFeatures = {},
	featureTexName = {}, -- Memoized "%-<defID>:0" texture names (avoids per-feature string concat)
	xsizes = {},
	zsizes = {},
	unitIcon = {},
	unitPic = {}, -- Unit picture paths for detailed view
	isFactory = {},
	radiusSqs = {},
	featureRadiusSqs = {},
	projectileSizes = {},
	laserBeams = {},
	laserBeamIndices = {},
	seismicPings = {},
	-- Transport-related properties
	isTransport = {},
	transportCapacity = {},
	transportSize = {},
	transportMass = {},
	minTransportSize = {},
	cantBeTransported = {},
	unitMass = {},
	-- Movement properties
	canMove = {},
	canFly = {},
	isBuilding = {},
	isPseudoBuilding = {}, -- speed==0 units that aren't isBuilding (nano turrets, transportable turrets)
	isHidden = {}, -- blank-icon, decoration and critter units: neither icon nor unitpic
	isCommander = {},
	isDecoyCommander = {}, -- Commanders with customParams.decoyfor (show 'Decoy' instead of player name)
	isScavCommander = {}, -- Scavenger commanders (show scav-specific name for decoys)
	unitCost = {},
	unitMaxHealth = {}, -- [unitDefID] = max health (hit strength without UnitDefs proxy reads)
	-- Combat properties
	canAttack = {},
	empOnlyAttacker = {},
	unEmpableUnit = {},
	isAirAttacker = {}, -- Air units with ground/sea attack weapons (bombers, gunships)
	isExpensiveEco = {}, -- Non-commander buildings with cost >= 1000 (T2 mexes, fusions, etc.)
	isBuilder = {}, -- Units capable of an active worker task
	-- What the default command depends on
	canReclaim = {},
	canResurrect = {},
	canAssist = {},
	canRepair = {},
	canGuard = {},
	unreclaimableUnits = {},
	unrepairableUnits = {},
	isWall = {}, -- customParams.objectify: dragon's teeth, fortification walls
	weaponIsLaser = {},
	weaponIsBlaster = {},
	weaponIsPlasma = {},
	weaponIsMissile = {},
	weaponIsStarburst = {},
	weaponIsLightning = {},
	weaponIsFlame = {},
	flameLifetime = {}, -- [wDefID] = seconds, estimated particle lifetime for flame weapons
	flameBirthTime = {}, -- [pID] = gameTime, when we first saw this flame particle
	flameSeeds = {}, -- [pID] = {offX, offZ, baseSize, v1, v2, v3} — stable per-particle variation
	weaponIsBomb = {},
	weaponIsParalyze = {},
	weaponIsAA = {},
	weaponIsJuno = {},
	weaponIsTorpedo = {},
	missileTrails = {}, -- Stores trail positions for missiles {[pID] = {positions = {{x,z,time},...}, lastUpdate = time}}
	missileColors = {}, -- [wDefID] = {bodyR,bodyG,bodyB, noseR,noseG,noseB, finR,finG,finB, exhR,exhG,exhB}
	plasmaTrails = {}, -- Stores trail positions for plasma/artillery projectiles (simpler, shorter trails)
	weaponPlasmaTrailColor = {}, -- {r, g, b} per wDefID, based on cegTag
	weaponSize = {},
	weaponRange = {},
	weaponThickness = {},
	weaponColor = {},
	weaponExplosionRadius = {},
	weaponSkipExplosion = {},
	weaponExplosionDim = {}, -- [wDefID] = 0..1 dimming multiplier for rapid-fire/flame weapon explosions
	weaponHistoryLog = {}, -- [wDefID] = true for projectiles worth sampling into the rewind log
	weaponHistoryBeam = {}, -- [wDefID] = true for beam lasers logged into the rewind log
}
pipTV.cache = cache -- Expose cache to early-defined pipTV functions (ScanAnticipation)

local gameTime = 0 -- Accumulated game time (pauses when game is paused)
local wallClockTime = 0 -- Wall-clock time (always advances, even when paused)

-- Pre-defined descending sort comparator (avoids per-call closure allocation)
local function sortDescending(a, b)
	return a > b
end

-- Cached takeable teams: miscState.cachedTakeableTeams (nil = needs rebuild, invalidated by PlayerChanged)

-- Performance timers: per-section timing for the expensive render pass
-- Smoothed with exponential moving average for stable debug readout
local perfTimers = {
	units = 0,
	features = 0,
	projectiles = 0,
	explosions = 0,
	icons = 0,
	commands = 0,
	total = 0,
	lastEchoTime = 0,
	itemCount = 0, -- total items rendered this frame (units+projectiles+explosions+decals)
	-- Icon sub-timers (breakdown of the icons phase)
	icGhost = 0, -- ghost building pass
	icKeysort = 0, -- sort key computation + building/mobile split
	icSort = 0, -- table.sort calls
	icProcess = 0, -- processUnit loop
	icProcBldg = 0, -- processUnit: buildings sub-loop
	icProcMobile = 0, -- processUnit: fast mobile units sub-loop
	icProcSlowMobile = 0, -- processUnit: slow mobile units sub-loop
	icProcBldgN = 0, -- count of buildings processed
	icProcMobileN = 0, -- count of fast mobile units processed
	icProcSlowMobileN = 0, -- count of slow mobile units processed
	icUpload = 0, -- VBO upload to GPU
	icDraw = 0, -- shader setup + draw calls
	icUploadDraw = 0, -- VBO upload + shader setup + draw calls (combined)
	icUnitpics = 0, -- unitpic overlay rendering
	icVboReuse = 0, -- VBO reuse rate (0 = never, 1 = always)
	trailEmaUp = 0.35, -- Fast rise: respond quickly when projectile count spikes
	trailEmaDown = 0.12, -- Slow fall: don't flicker trails back on immediately
}
local PERF_SMOOTH = 0.1 -- EMA smoothing factor

-- Per-frame trail skip flag: set before the projectile draw loop, checked inside DrawProjectile.
-- When true, missile smoke trails and plasma trails are skipped to save GL calls.
local skipProjectileTrails = false
-- EMA-smoothed count of visible projectiles (with trails) in the PIP viewport.
-- Updated each frame after drawing; used NEXT frame to decide skipProjectileTrails.
local visibleProjEMA = 0

-- Dynamic detail caps: reduce max explosions/projectiles when workload is high
-- Returns adjusted cap based on last frame's item count
local function GetDetailCap(baseCap)
	local items = perfTimers.itemCount
	if items < 400 then
		return baseCap
	end
	if items < 800 then
		return math.floor(baseCap * 0.7)
	end
	if items < 1200 then
		return math.floor(baseCap * 0.5)
	end
	return math.floor(baseCap * 0.3)
end

-- Damage flash effect: units briefly flash red when taking damage
-- damageFlash[unitID] = {time = gameTime, intensity = clamp(damage/maxHP)}
-- Fade duration in seconds, intensity proportional to damage relative to max health
local damageFlash = {}
local DAMAGE_FLASH_DURATION = 0.4 -- seconds to fade from full red to normal

-- Self-destruct tracking: event-driven set of units with active self-destruct countdown
-- Maintained via UnitCommand callin + periodic refresh (every ~30 frames)
-- selfDUnits[unitID] = true when unit has an active self-destruct countdown
local selfDUnits = {}

-- Command FX: brief fading command lines when orders are given (like Commands FX widget)
-- Each entry: {unitID, targetX, targetZ, cmdID, time, unitX, unitZ}
local commandFX = {
	list = {}, -- array of active command FX entries
	count = 0,
	lastTarget = {}, -- [unitID] = {x, z, time} — last command FX target per unit for chaining
	newUnits = {}, -- [unitID] = wallClockTime — tracks recently finished units to suppress rally commands
	MAX = 300, -- max simultaneous FX entries
}

seismicPingAtlasTexture = "LuaRules/Images/seismic_ping/seismic_atlas.png"
seismicPingAtlasSprites = {
	outerRing = { 0 / 7, 0, 1 / 7, 1 },
	outerOutline = { 1 / 7, 0, 2 / 7, 1 },
	middleRing = { 2 / 7, 0, 3 / 7, 1 },
	middleOutline = { 3 / 7, 0, 4 / 7, 1 },
	innerRing = { 4 / 7, 0, 5 / 7, 1 },
	innerOutline = { 5 / 7, 0, 6 / 7, 1 },
	centerDot = { 6 / 7, 0, 7 / 7, 1 },
}
seismicOuterQuadScale = 1.17
seismicMiddleQuadScale = 1.18
seismicInnerQuadScale = 1.24
seismicCenterQuadScale = 2.2

function DrawSeismicTexturedQuad(sprite, scale, rotation)
	local s1, t1, s2, t2 = sprite[1], sprite[2], sprite[3], sprite[4]
	glFunc.PushMatrix()
	if rotation then
		glFunc.Rotate(rotation, 0, 0, 1)
	end
	glFunc.Scale(scale, scale, 1)
	glFunc.TexRect(-1, -1, 1, 1, s1, t1, s2, t2)
	glFunc.PopMatrix()
end
local gameHasStarted
local gaiaTeamID = Spring.GetGaiaTeamID()
cache.gaiaAllyTeamID = select(6, Spring.GetTeamInfo(gaiaTeamID))

-- Build AI team lookup tables at load time
-- aiTeams: all AI-controlled teams (for optional hiding)
-- scavRaptorTeams: scavenger/raptor AI teams (always hidden regardless of setting)
local aiTeams = {}
local scavRaptorTeams = {}

-- Commander nametag cache: teamID → {name, outlineR, outlineG, outlineB}
-- Rebuilt periodically (every ~3s) and on player changes
local comNametagCache = { dirty = true, lastRefresh = 0 }

do
	local teamList = Spring.GetTeamList()
	for i = 1, #teamList do
		local teamID = teamList[i]
		local _, _, _, isAI = Spring.GetTeamInfo(teamID, false)
		if isAI then
			aiTeams[teamID] = true
			if BAR.Utilities.IsPvETeam(teamID) then
				scavRaptorTeams[teamID] = true
			end
		end
	end
end

-- Command colors
local cmdColors = {
	unknown = { 1.0, 1.0, 1.0, 0.7 },
	[CMD.STOP] = { 0.0, 0.0, 0.0, 0.7 },
	[CMD.WAIT] = { 0.5, 0.5, 0.5, 0.7 },
	-- [CMD.BUILD]		= {0.0, 1.0, 0.0, 0.3}, -- BUILD handled by specific build commands
	[CMD.MOVE] = { 0.5, 1.0, 0.5, 0.3 },
	[CMD.ATTACK] = { 1.0, 0.2, 0.2, 0.3 },
	[CMD.FIGHT] = { 1.0, 0.2, 1.0, 0.3 },
	[CMD.GUARD] = { 0.6, 1.0, 1.0, 0.3 },
	[CMD.PATROL] = { 0.2, 0.5, 1.0, 0.3 },
	[CMD.CAPTURE] = { 1.0, 1.0, 0.3, 0.6 },
	[CMD.REPAIR] = { 1.0, 0.9, 0.2, 0.6 },
	[CMD.RECLAIM] = { 0.5, 1.0, 0.4, 0.3 },
	[CMD.RESTORE] = { 0.0, 1.0, 0.0, 0.3 },
	[CMD.RESURRECT] = { 0.9, 0.5, 1.0, 0.5 },
	[CMD.LOAD_UNITS] = { 0.4, 0.9, 0.9, 0.7 },
	[CMD.UNLOAD_UNIT] = { 1.0, 0.8, 0.0, 0.7 },
	[CMD.UNLOAD_UNITS] = { 1.0, 0.8, 0.0, 0.7 },
	[GameCMD.UNIT_SET_TARGET] = { 1.0, 0.75, 0.0, 0.3 },
	[GameCMD.UNIT_SET_TARGET_NO_GROUND] = { 1.0, 0.75, 0.0, 0.3 },
}

-- Command ID to cursor name mapping
local cmdCursors = {
	[CMD.MOVE] = "Move",
	[CMD.ATTACK] = "Attack",
	[CMD.GUARD] = "Guard",
	[CMD.REPAIR] = "Repair",
	[CMD.RECLAIM] = "Reclaim",
	[CMD.CAPTURE] = "Capture",
	[CMD.RESURRECT] = "Resurrect",
	[CMD.RESTORE] = "Restore",
	[CMD.PATROL] = "Patrol",
	[CMD.FIGHT] = "Fight",
	[CMD.LOAD_UNITS] = "Load units",
	[CMD.LOAD_ONTO] = "Load units",
	[CMD.UNLOAD_UNIT] = "Unload units",
	[CMD.UNLOAD_UNITS] = "Unload units",
	[CMD.DGUN] = "Attack", -- DGun cursor doesn't work, use Attack instead
	[GameCMD.UNIT_SET_TARGET] = "settarget",
	[GameCMD.UNIT_SET_TARGET_NO_GROUND] = "settarget",
}

-- What commands are issued at a position or unit/feature ID (Only used by GetUnitPosition)
local positionCmds = {
	[CMD.MOVE] = true,
	[CMD.ATTACK] = true,
	[CMD.RECLAIM] = true,
	[CMD.RESTORE] = true,
	[CMD.RESURRECT] = true,
	[CMD.PATROL] = true,
	[CMD.CAPTURE] = true,
	[CMD.FIGHT] = true,
	[CMD.DGUN] = true,
	[38521] = true, -- jump
	[CMD.UNLOAD_UNIT] = true,
	[CMD.UNLOAD_UNITS] = true,
	[CMD.LOAD_UNITS] = true,
	[CMD.GUARD] = true,
}

----------------------------------------------------------------------------------------------------
-- Speedups
----------------------------------------------------------------------------------------------------

-- GL constants
local glConst = {
	LINE_STRIP = GL.LINE_STRIP,
	LINES = GL.LINES,
	TRIANGLES = GL.TRIANGLES,
	TRIANGLE_FAN = GL.TRIANGLE_FAN,
	QUADS = GL.QUADS,
	LINE_LOOP = GL.LINE_LOOP,
}

-- GL function speedups
glFunc = {
	Color = gl.Color,
	TexCoord = gl.TexCoord,
	Texture = gl.Texture,
	TexRect = gl.TexRect,
	Vertex = gl.Vertex,
	BeginEnd = gl.BeginEnd,
	PushMatrix = gl.PushMatrix,
	PopMatrix = gl.PopMatrix,
	Translate = gl.Translate,
	Rotate = gl.Rotate,
	Scale = gl.Scale,
	CallList = gl.CallList,
	LineWidth = gl.LineWidth,
}

-- Spring function speedups
local spFunc = {
	GetGroundHeight = Spring.GetGroundHeight,
	GetUnitsInRectangle = Spring.GetUnitsInRectangle,
	GetUnitPosition = Spring.GetUnitPosition,
	GetUnitBasePosition = Spring.GetUnitBasePosition,
	GetUnitTeam = Spring.GetUnitTeam,
	GetUnitDefID = Spring.GetUnitDefID,
	GetTeamInfo = Spring.GetTeamInfo,
	IsPosInLos = Spring.IsPosInLos,
	IsPosInRadar = Spring.IsPosInRadar,
	GetUnitLosState = Spring.GetUnitLosState,
	GetFeatureDefID = Spring.GetFeatureDefID,
	GetFeatureDirection = Spring.GetFeatureDirection,
	GetFeaturePosition = Spring.GetFeaturePosition,
	ValidFeatureID = Spring.ValidFeatureID,
	GetFeatureTeam = Spring.GetFeatureTeam,
	GetFeaturesInRectangle = Spring.GetFeaturesInRectangle,
	IsUnitSelected = Spring.IsUnitSelected,
	GetUnitHealth = Spring.GetUnitHealth,
	GetMouseState = Spring.GetMouseState,
	GetProjectilesInRectangle = Spring.GetProjectilesInRectangle,
	GetProjectilePosition = Spring.GetProjectilePosition,
	GetProjectileDefID = Spring.GetProjectileDefID,
	GetProjectileTarget = Spring.GetProjectileTarget,
	GetProjectileOwnerID = Spring.GetProjectileOwnerID,
	GetProjectileVelocity = Spring.GetProjectileVelocity,
	GetUnitCurrentCommand = Spring.GetUnitCurrentCommand,
	GetPlayerInfo = Spring.GetPlayerInfo,
	GetUnitIsStunned = Spring.GetUnitIsStunned,
	GetTeamAllyTeamID = Spring.GetTeamAllyTeamID,
	GetUnitSelfDTime = Spring.GetUnitSelfDTime,
	GetUnitWorkerTask = Spring.GetUnitWorkerTask,
	GetUnitCurrentBuildPower = Spring.GetUnitCurrentBuildPower,
	ValidUnitID = Spring.ValidUnitID,
	GetSelectedUnitsCount = Spring.GetSelectedUnitsCount,
}

-- Map/game constants
local mapInfo
do
	local voidWater = BAR.Lava.isVoidWater
	mapInfo = {
		rad2deg = 180 / math.pi,
		atan2 = math.atan2,
		mapSizeX = Game.mapSizeX,
		mapSizeZ = Game.mapSizeZ,
		minGroundHeight = nil,
		maxGroundHeight = nil,
		hasWater = false,
		isLava = false,
		voidWater = voidWater,
	}
	mapInfo.minGroundHeight, mapInfo.maxGroundHeight = Spring.GetGroundExtremes()
	-- Void takes precedence over the waterislava modoption (matches modules/lava.lua,
	-- which never enables lava on voidwater maps): void must stay void, not become lava.
	local waterIsLava = Spring.GetModOptions().map_waterislava
	mapInfo.isLava = BAR.Lava.isLavaMap or (not voidWater and waterIsLava and waterIsLava ~= 0 and waterIsLava ~= "0")
end
mapInfo.hasWater = mapInfo.minGroundHeight < 0 or mapInfo.isLava
mapInfo.dynamicWaterLevel = nil -- current water/lava level (nil = static sea level = 0)
mapInfo.lastCheckedWaterLevel = nil -- for change detection

-- Parse lava config from Spring.Lava for minimap overlay shader
mapInfo.lavaCoastWidth = 25.0 -- default
mapInfo.lavaCoastColor = { 2.0, 0.5, 0.0 } -- default: bright orange (HDR)
mapInfo.lavaDiffuseEmitTex = nil
mapInfo.lavaUvScale = 2.0
mapInfo.lavaSwirlFreq = 0.025
mapInfo.lavaSwirlAmp = 0.003
mapInfo.mapRatio = Game.mapSizeZ / Game.mapSizeX -- Y/X aspect ratio for square-texel tiling
mapInfo.lavaColorCorrection = { 1.0, 1.0, 1.0 } -- default: no color correction
if mapInfo.isLava then
	mapInfo.lavaCoastWidth = BAR.Lava.coastWidth or 25.0
	mapInfo.lavaUvScale = BAR.Lava.uvScale or 2.0
	mapInfo.lavaSwirlFreq = BAR.Lava.swirlFreq or 0.025
	mapInfo.lavaSwirlAmp = BAR.Lava.swirlAmp or 0.003
	mapInfo.lavaDiffuseEmitTex = BAR.Lava.diffuseEmitTex -- e.g. "LuaUI/images/lava/lava2_diffuseemit.dds"
	mapInfo.lavaDistortionTex = "LuaUI/images/lavadistortion.png" -- big flowing distortion texture
	mapInfo.lavaTideAmplitude = BAR.Lava.tideAmplitude or 2
	mapInfo.lavaTidePeriod = BAR.Lava.tidePeriod or 200
	local cc = BAR.Lava.coastColor
	if cc and type(cc) == "string" then
		local cr, cg, cb = cc:match("vec3%s*%((.-),%s*(.-),%s*(.-)%)")
		if cr then
			mapInfo.lavaCoastColor = { tonumber(cr) or 2.0, tonumber(cg) or 0.5, tonumber(cb) or 0.0 }
		end
	end
	-- Parse colorCorrection: a final color multiplier applied to ALL lava output.
	-- Acid/green lava maps use e.g. vec3(0.15, 1.0, 0.45) while red lava uses (1,1,1).
	mapInfo.lavaColorCorrection = { 1.0, 1.0, 1.0 }
	local ccStr = BAR.Lava.colorCorrection
	if ccStr and type(ccStr) == "string" then
		local cr2, cg2, cb2 = ccStr:match("vec3%s*%((.-),%s*(.-),%s*(.-)%)")
		if cr2 then
			mapInfo.lavaColorCorrection = { tonumber(cr2) or 1.0, tonumber(cg2) or 1.0, tonumber(cb2) or 1.0 }
		end
	end
end

-- Read BumpWater rendering properties for animated water overlay (non-lava water maps)
if mapInfo.hasWater and not mapInfo.isLava then
	local sr, sg, sb = gl.GetWaterRendering("surfaceColor")
	mapInfo.waterSurfaceColor = { sr or 0.75, sg or 0.8, sb or 0.85 }
	mapInfo.waterSurfaceAlpha = gl.GetWaterRendering("surfaceAlpha") or 0.55
	local ar, ag, ab = gl.GetWaterRendering("absorb")
	mapInfo.waterAbsorbColor = { ar or 0, ag or 0, ab or 0 }
	local br, bg, bb = gl.GetWaterRendering("baseColor")
	mapInfo.waterBaseColorRGB = { br or 0.6, bg or 0.6, bb or 0.75 }
	local mr, mg, mb = gl.GetWaterRendering("minColor")
	mapInfo.waterMinColor = { mr or 0, mg or 0, mb or 0 }
	mapInfo.waterCausticsStrength = gl.GetWaterRendering("causticsStrength") or 0.08
	mapInfo.waterPerlinStartFreq = gl.GetWaterRendering("perlinStartFreq") or 8
	mapInfo.waterPerlinLacunarity = gl.GetWaterRendering("perlinLacunarity") or 3
	mapInfo.waterPerlinAmplitude = gl.GetWaterRendering("perlinAmplitude") or 0.9
	mapInfo.waterFresnelMin = gl.GetWaterRendering("fresnelMin") or 0.2
	mapInfo.waterDiffuseFactor = gl.GetWaterRendering("diffuseFactor") or 1.0
end

-- Lava render state for this widget instance.
if mapInfo.isLava then
	mapInfo.lavaRenderState = {
		level = nil,
		heatDistortX = 0,
		heatDistortZ = 0,
		gadgetPushed = false, -- true once gadget pushes data
	}
end

function widget:LavaRenderState(tideLevel, heatDistortX, heatDistortZ)
	local lrs = mapInfo.lavaRenderState
	if lrs then
		lrs.level = tideLevel
		lrs.heatDistortX = heatDistortX or 0
		lrs.heatDistortZ = heatDistortZ or 0
		lrs.gadgetPushed = true
	end
end

-- Eagerly read lava level if available (avoids wrong first R2T render on lava maps)
if mapInfo.isLava or mapInfo.hasWater then
	local initLavaLevel = Spring.GetGameRulesParam("lavaLevel")
	if initLavaLevel and initLavaLevel ~= -99999 then
		mapInfo.dynamicWaterLevel = initLavaLevel
	end
end

----------------------------------------------------------------------------------------------------

-- Buttons (Must be declared after variables)
local buttons = {
	{
		texture = "LuaUI/Images/pip/PipCopy.png",
		tooltipKey = "ui.pip.copy",
		command = "pip_copy",
		OnPress = function()
			local sizex, sizez = Spring.GetWindowGeometry()
			local _, pos = Spring.TraceScreenRay(sizex / 2, sizez / 2, true)
			if pos and pos[2] > -10000 then
				-- Set PIP camera to main camera position with rounding to match switch behavior
				local copiedX = math.floor(pos[1] + 0.5)
				local copiedZ = math.floor(pos[3] + 0.5)
				-- Set target for smooth transition (don't set cameraState.wcx/cameraState.wcz directly)
				cameraState.targetWcx, cameraState.targetWcz = copiedX, copiedZ
				miscState.isSwitchingViews = true -- Enable fast transition for pip_copy
				RecalculateWorldCoordinates()
				RecalculateGroundTextureCoordinates()
				-- Disable tracking when copying camera
				interactionState.areTracking = nil
				interactionState.trackingPlayerID = nil
				-- Store the copied position in backup so switching maintains same position
				miscState.backupTracking = {
					tracking = nil,
					trackingPlayerID = nil,
					camX = copiedX,
					camZ = copiedZ,
				}
			end
		end,
	},
	{
		texture = "LuaUI/Images/pip/PipSwitch.png",
		tooltipKey = "ui.pip.switch",
		command = "pip_switch",
		OnPress = function()
			local sizex, sizez = Spring.GetWindowGeometry()
			local _, pos = Spring.TraceScreenRay(sizex / 2, sizez / 2, true)
			if pos and pos[2] > -10000 then
				-- Always read the current main camera position
				local mainCamX = math.floor(pos[1] + 0.5)
				local mainCamZ = math.floor(pos[3] + 0.5)

				-- Calculate the actual center of tracked units (if tracking) for main view camera
				local pipCameraTargetX, pipCameraTargetZ =
					math.floor(cameraState.wcx + 0.5), math.floor(cameraState.wcz + 0.5)
				if
					config.switchInheritsTracking
					and interactionState.areTracking
					and #interactionState.areTracking > 0
				then
					-- Calculate average position of tracked units (not margin-corrected camera)
					local uCount = 0
					local ax, az = 0, 0
					for i = 1, #interactionState.areTracking do
						local uID = interactionState.areTracking[i]
						local ux, uy, uz = spFunc.GetUnitBasePosition(uID)
						if ux then
							ax = ax + ux
							az = az + uz
							uCount = uCount + 1
						end
					end
					if uCount > 0 then
						pipCameraTargetX = math.floor((ax / uCount) + 0.5)
						pipCameraTargetZ = math.floor((az / uCount) + 0.5)
					end

					-- First untrack anything in main view
					Spring.SendCommands("track")
					-- Then track the PIP units in main view
					for i = 1, #interactionState.areTracking do
						Spring.SendCommands("track " .. interactionState.areTracking[i])
					end
				else
					-- If not tracking in PIP or feature disabled, untrack in main view
					Spring.SendCommands("track")
				end

				-- Swap tracking state: current PIP tracking <-> backup
				-- This ensures toggling switch restores previous tracking states
				local currentPipTracking = interactionState.areTracking
				local currentPipTrackingPlayerID = interactionState.trackingPlayerID
				local currentPipCamX = pipCameraTargetX
				local currentPipCamZ = pipCameraTargetZ

				-- Restore tracking from backup to PIP view (or set to nil if no backup)
				if miscState.backupTracking then
					interactionState.areTracking = miscState.backupTracking.tracking
					interactionState.trackingPlayerID = miscState.backupTracking.trackingPlayerID
				else
					interactionState.areTracking = nil
					interactionState.trackingPlayerID = nil
				end

				-- Save current PIP state to backup for next switch
				miscState.backupTracking = {
					tracking = currentPipTracking,
					trackingPlayerID = currentPipTrackingPlayerID,
					camX = currentPipCamX,
					camZ = currentPipCamZ,
				} -- Switch camera positions - use rounded coordinates
				Spring.SetCameraTarget(pipCameraTargetX, 0, pipCameraTargetZ, config.switchTransitionTime)
				-- Set PIP camera target for smooth transition (don't set cameraState.wcx/cameraState.wcz directly)
				cameraState.targetWcx, cameraState.targetWcz = mainCamX, mainCamZ
				miscState.isSwitchingViews = true -- Enable fast transition for pip_switch
				RecalculateWorldCoordinates()
				RecalculateGroundTextureCoordinates()

				-- If feature is disabled, ensure main camera is not tracking
				if not config.switchInheritsTracking then
					Spring.SendCommands("track")
				end
			end
		end,
	},
	{
		texture = "LuaUI/Images/pip/PipT.png",
		tooltipKey = "ui.pip.track",
		tooltipActiveKey = "ui.pip.untrack",
		command = "pip_track",
		OnPress = function()
			local selectedUnits = Spring.GetSelectedUnits()
			if #selectedUnits > 0 then
				-- Add selected units to tracking (or start tracking if not already)
				if interactionState.areTracking then
					-- Merge with existing tracked units using pooled tables
					-- Clear temp set pool
					for k in pairs(pools.trackingTempSet) do
						pools.trackingTempSet[k] = nil
					end
					for _, unitID in ipairs(interactionState.areTracking) do
						pools.trackingTempSet[unitID] = true
					end
					-- Add new units
					for _, unitID in ipairs(selectedUnits) do
						pools.trackingTempSet[unitID] = true
					end
					-- Convert back to array using pooled array
					for i = #pools.trackingMerge, 1, -1 do
						pools.trackingMerge[i] = nil
					end
					for unitID in pairs(pools.trackingTempSet) do
						pools.trackingMerge[#pools.trackingMerge + 1] = unitID
					end
					interactionState.areTracking = pools.trackingMerge
					-- Create new pool for next merge
					pools.trackingMerge = {}
				else
					-- Create a copy of selectedUnits to avoid reference issues
					interactionState.areTracking = table.shallowCopy(selectedUnits)
				end
				-- Disable zoom-to-cursor when tracking is enabled
				cameraState.zoomToCursorActive = false
			else
				-- No selection: clear tracking
				interactionState.areTracking = nil
			end
		end,
	},
	{
		texture = "LuaUI/Images/pip/PipView.png",
		tooltipKey = "ui.pip.view",
		tooltipActiveKey = "ui.pip.unview",
		command = "pip_view",
		OnPress = function()
			state.losViewEnabled = not state.losViewEnabled
			if state.losViewEnabled then
				-- Store the current allyteam when enabling LOS view
				state.losViewAllyTeam = Spring.GetLocalAllyTeamID()
				-- Immediately scan enemy buildings the viewed allyteam knows about
				-- Only include buildings the allyteam has seen (LOS_INLOS or LOS_PREVLOS)
				if cameraState.mySpecState then
					for k in pairs(ghostBuildings) do
						ghostBuildings[k] = nil
					end
					local scanAllyTeam = state.losViewAllyTeam
					local allUnits = Spring.GetAllUnits()
					for _, uID in ipairs(allUnits) do
						local defID = Spring.GetUnitDefID(uID)
						if defID and cache.isBuilding[defID] then
							local uTeam = Spring.GetUnitTeam(uID)
							local uAllyTeam = Spring.GetTeamAllyTeamID(uTeam)
							if uAllyTeam ~= scanAllyTeam then
								-- Only ghost buildings the viewed allyteam has ever seen
								local losBits = Spring.GetUnitLosState(uID, scanAllyTeam, true)
								if losBits and (losBits % 2 >= 1 or losBits % 8 >= 4) then
									local x, _, z = Spring.GetUnitBasePosition(uID)
									if x then
										ghostBuildings[uID] = { defID = defID, x = x, z = z, teamID = uTeam }
									end
								end
							end
						end
					end
				end
			else
				state.losViewAllyTeam = nil
				-- Clear ghost buildings when disabling LOS view as spectator
				-- (spectators with full view see everything, ghosts are meaningless)
				if cameraState.mySpecState then
					for k in pairs(ghostBuildings) do
						ghostBuildings[k] = nil
					end
				end
			end
			pipR2T.losNeedsUpdate = true
			pipR2T.frameNeedsUpdate = true
			pipR2T.unitsNeedsUpdate = true
			pipR2T.contentNeedsUpdate = true
		end,
	},
	{
		texture = "LuaUI/Images/pip/PipCam.png",
		tooltipKey = "ui.pip.camera",
		tooltipActiveKey = "ui.pip.uncamera",
		command = "pip_trackplayer",
		OnPress = function()
			if interactionState.trackingPlayerID then
				-- Stop tracking player
				interactionState.trackingPlayerID = nil
				pipR2T.frameNeedsUpdate = true
				ZoomOutToFullMapView()
			else
				local _, _, isSpec = spFunc.GetPlayerInfo(Spring.GetLocalPlayerID(), false)

				if isSpec then
					-- Spectator: Track team leader (keep existing behavior)
					local myTeamID = Spring.GetLocalTeamID()
					local targetPlayerID = nil

					-- Get the team leader's player ID from team info
					local _, leaderPlayerID = spFunc.GetTeamInfo(myTeamID, false)

					-- Verify this player is active and not self
					if leaderPlayerID then
						local myPlayerID = Spring.GetLocalPlayerID()
						if leaderPlayerID ~= myPlayerID then
							local name, active = spFunc.GetPlayerInfo(leaderPlayerID, false)
							if name and active then
								targetPlayerID = leaderPlayerID
							end
						end
					end

					if targetPlayerID then
						interactionState.trackingPlayerID = targetPlayerID
						-- Clear unit tracking when starting player tracking
						interactionState.areTracking = nil
						pipR2T.frameNeedsUpdate = true
						pipR2T.contentNeedsUpdate = true
					end
				else
					-- Non-spectator: Cycle through alive teammates and allies
					local teammates = pools.SortTeammates(GetAliveTeammates())
					if #teammates > 0 then
						-- Find current index or start at beginning
						local currentIndex = 0
						for i, playerID in ipairs(teammates) do
							if playerID == interactionState.lastTrackedTeammate then
								currentIndex = i
								break
							end
						end

						-- Cycle to next teammate
						currentIndex = (currentIndex % #teammates) + 1
						local targetPlayerID = teammates[currentIndex]

						-- Double-check we're not tracking ourselves
						if targetPlayerID ~= Spring.GetLocalPlayerID() then
							interactionState.trackingPlayerID = targetPlayerID
							interactionState.lastTrackedTeammate = targetPlayerID
							-- Clear unit tracking when starting player tracking
							interactionState.areTracking = nil
							pipR2T.frameNeedsUpdate = true
							pipR2T.contentNeedsUpdate = true
						end
					end
				end
			end
		end,
	},
	{
		texture = "LuaUI/Images/pip/PipTV.png",
		tooltipKey = "ui.pip.tv",
		tooltipActiveKey = "ui.pip.untv",
		command = "pip_tv",
		OnPress = function()
			miscState.tvEnabled = not miscState.tvEnabled
			if miscState.tvEnabled then
				-- Save current camera and activate TV camera
				pipTV.camera.savedWcx = cameraState.targetWcx
				pipTV.camera.savedWcz = cameraState.targetWcz
				pipTV.camera.savedZoom = cameraState.targetZoom
				cameraState.easedX, cameraState.easedZoom = nil, nil
				pipTV.camera.active = true
				pipTV.director.idle = true
				pipTV.director.lastOverviewTime = os.clock()
				-- Register in shared focus table for cross-PIP coordination
				if not WG.pipTVFocus then
					WG.pipTVFocus = {}
				end
				WG.pipTVFocus[pipNumber] = { x = cameraState.targetWcx, z = cameraState.targetWcz }
				-- Disable activity focus and player tracking when TV mode is on
				if miscState.activityFocusActive then
					miscState.activityFocusActive = false
				end
				interactionState.trackingPlayerID = nil
				interactionState.areTracking = nil
			else
				-- Restore camera
				if pipTV.camera.savedWcx then
					cameraState.targetWcx = pipTV.camera.savedWcx
					cameraState.targetWcz = pipTV.camera.savedWcz
					cameraState.targetZoom = pipTV.camera.savedZoom
				end
				pipTV.camera.active = false
				-- Unregister from shared focus table
				if WG.pipTVFocus then
					WG.pipTVFocus[pipNumber] = nil
					if not next(WG.pipTVFocus) then
						WG.pipTVFocus = nil
					end
				end
			end
			pipR2T.frameNeedsUpdate = true
		end,
	},
	{
		texture = "LuaUI/Images/pip/PipActivity.png",
		tooltipKey = "ui.pip.activity",
		tooltipActiveKey = "ui.pip.unactivity",
		command = "pip_activity",
		OnPress = function()
			miscState.activityFocusEnabled = not miscState.activityFocusEnabled
			if not miscState.activityFocusEnabled and miscState.activityFocusActive then
				-- Immediately restore camera when disabling
				if miscState.activityFocusSavedWcx then
					cameraState.targetWcx = miscState.activityFocusSavedWcx
					cameraState.targetWcz = miscState.activityFocusSavedWcz
					cameraState.targetZoom = miscState.activityFocusSavedZoom
				end
				miscState.activityFocusActive = false
			end
			pipR2T.frameNeedsUpdate = true
		end,
	},
	{
		texture = "LuaUI/Images/pip/PipHistory.png",
		tooltipKey = "ui.pip.history",
		tooltipActiveKey = "ui.pip.history_off",
		command = "pip_history",
		OnPress = function()
			miscState.hist.ToggleStrip()
		end,
	},
	{
		texture = "LuaUI/Images/pip/PipHelp.png",
		tooltipKey = "ui.pip.controls.title",
		command = "pip_help",
		OnPress = function()
			-- No action: the help button only shows its tooltip on hover
		end,
	},
	{
		texture = "LuaUI/Images/pip/PipMove.png",
		tooltipKey = "ui.pip.move", -- No command, no shortcut
		command = nil,
		OnPress = function()
			interactionState.areDragging = true
		end,
	},
}

-- The minimap's button for the floating window
if isMinimapMode then
	buttons[#buttons + 1] = {
		texture = "LuaUI/Images/pip/PipPlus.png",
		activeTexture = "LuaUI/Images/pip/PipMinus.png",
		tooltipKey = "ui.pip.tooltip",
		command = "pip_toggle",
		OnPress = function()
			widgetHandler:ToggleWidget("Picture-in-Picture")
			pipR2T.frameNeedsUpdate = true
		end,
	}
end

-- Compute per-pip action names
for i = 1, #buttons do
	local btn = buttons[i]
	if btn.command then
		-- Unique action name per pip instance (e.g. pip_copy → pip1_copy)
		btn.actionName = "pip" .. pipNumber .. "_" .. btn.command:sub(5)
	end
end

-- Consolidated shader table (LOS overlay, minimap shading, water overlay)
local shaders = {
	-- LOS overlay: outputs darkening amount for reverse-subtract compositing
	-- Matches engine's additive-bias method: result = ground - darkening
	los = nil,
	losCode = {
		vertex = [[
			varying vec2 texCoord;
			void main() {
				texCoord = gl_MultiTexCoord0.st;
				gl_Position = gl_Vertex;
			}
		]],
		fragment = [[
			uniform sampler2D losTex;
			uniform sampler2D radarTex;
			uniform float losScale;
			uniform float showRadar;
			varying vec2 texCoord;
			void main() {
				// Red channel of LOS texture: LOS (0.2-1.0 = in LOS, <0.2 = not in LOS)
				float losValue = texture2D(losTex, texCoord).r;
				// Red channel of radar texture: Radar coverage
				float radarValue = texture2D(radarTex, texCoord).r;

				// Engine-like additive-bias: output darkening amount
				// (0 = no change, positive = darken by that amount)
				// Composited via GL_FUNC_REVERSE_SUBTRACT: result = ground - darken
				float darken = (1.0 - losValue) * losScale * 0.28;

				// Extra darkening for areas with neither LOS nor radar
				if (showRadar > 0.5 && losValue < 0.2 && radarValue < 0.2) {
					darken = darken + losScale * 0.1;
				}

				gl_FragColor = vec4(darken, darken, darken, 1.0);
			}
		]],
		uniformFloat = {
			losScale = config.losOverlayOpacity, -- Controls darkening intensity
			showRadar = config.showLosRadar and 1.0 or 0.0,
		},
		uniformInt = {
			losTex = 0,
			radarTex = 1,
		},
	},
	-- Shroud: ground never seen, from Height Fog GL4's fog of war mask (G = ever seen).
	-- Reads the mask as the world pass does: cells rounded off at a mip, same edge softness.
	shroud = nil,
	shroudCode = {
		vertex = [[
			#version 150 compatibility
			out vec2 maskUV;
			void main() {
				maskUV = gl_MultiTexCoord0.st;
				gl_Position = gl_ModelViewProjectionMatrix * gl_Vertex;
			}
		]],
		fragment = [[
			#version 150 compatibility
			uniform sampler2D maskTex;
			uniform sampler2D cloudTex; // the fog texture: B wisps
			uniform vec4 shroud; // rgb colour, a amount
			uniform vec4 edge; // x mip the 64 elmo cells are rounded at, y softness, w erosion (0 = plain edge)
			uniform vec4 cloud; // x uv per elmo, y detail tiling, z turbulence, w stretch along the wind
			uniform vec4 flow; // xy wind direction, z side drift
			uniform vec4 drift; // xy elmos drifted, zw map size
			in vec2 maskUV;
			// four taps of a coarse mip half a texel apart (fow_bake.frag.glsl)
			vec2 Rounded(vec2 uv, float lod) {
				vec2 texel = exp2(lod) / vec2(textureSize(maskTex, 0)) * 0.5;
				return 0.25 * (textureLod(maskTex, uv + texel * vec2(1.0, 0.4), lod).rg
					+ textureLod(maskTex, uv + texel * vec2(-0.4, 1.0), lod).rg
					+ textureLod(maskTex, uv + texel * vec2(-1.0, -0.4), lod).rg
					+ textureLod(maskTex, uv + texel * vec2(0.4, -1.0), lod).rg);
			}
			// FowTap of height_fog.frag.glsl
			vec4 CloudTap(vec2 xz, float tiling, float speed, float sideDrift) {
				vec2 moved = xz - drift.xy * speed;
				vec2 p = vec2(dot(moved, flow.xy), dot(moved, vec2(-flow.y, flow.x)));
				p.x /= cloud.w;
				p.y += flow.z * sideDrift;
				return texture(cloudTex, p * cloud.x * tiling);
			}
			void main() {
				if (any(lessThan(maskUV, vec2(0.0))) || any(greaterThan(maskUV, vec2(1.0)))) {
					discard;
				}
				vec2 mask = edge.x > 0.0 ? Rounded(maskUV, edge.x) : textureLod(maskTex, maskUV, 0.0).rg;
				float middle = 0.5;
				float width = edge.y;
				if (edge.w > 0.0) {
					// zoomed in, the fog texture's wisps break the edge up. They move it both ways inside
					// the rounded edge's own width, so the covered area holds at every zoom
					// (the world pass pulls its edge back over the wide band instead)
					vec2 xz = maskUV * drift.zw;
					vec2 warp = (CloudTap(xz + 311.0, 0.43, 0.35, 0.11).rb - 0.5) * cloud.z;
					float wisps = mix(CloudTap(xz + warp, 1.0, 1.0, 0.0).b,
						CloudTap(xz + warp * 0.5 + 517.0, cloud.y, 1.6, 0.07).b, 0.35);
					middle += (wisps - 0.5) * 0.5 * edge.w;
					width = mix(width, 0.12, edge.w);
				}
				// in sight counts as seen
				float never = 1.0 - smoothstep(middle - width, middle + width, max(mask.g, mask.r));
				float amount = never * shroud.a;
				gl_FragColor = vec4(shroud.rgb * amount, amount); // premultiplied
			}
		]],
		uniformInt = {
			maskTex = 0,
			cloudTex = 1,
		},
	},
	-- Decal blit: mixes decal texture towards white (multiply identity) to reduce intensity
	decalBlit = nil,
	decalBlitCode = {
		vertex = [[
			varying vec2 texCoord;
			void main() {
				texCoord = gl_MultiTexCoord0.st;
				gl_Position = gl_ModelViewProjectionMatrix * gl_Vertex;
			}
		]],
		fragment = [[
			uniform sampler2D decalTex;
			uniform float strength;
			varying vec2 texCoord;
			void main() {
				vec4 tex = texture2D(decalTex, texCoord);
				gl_FragColor = vec4(mix(vec3(1.0), tex.rgb, strength), 1.0);
			}
		]],
		uniformFloat = {
			strength = 1.0,
		},
		uniformInt = {
			decalTex = 0,
		},
	},
	-- Minimap shading: composites minimap + shading in a single pass (matches engine MiniMapFragProg.glsl)
	minimapShading = nil,
	minimapShadingCode = {
		vertex = [[
			varying vec2 texCoord;
			void main() {
				texCoord = gl_MultiTexCoord0.st;
				gl_Position = gl_ModelViewProjectionMatrix * gl_Vertex;
			}
		]],
		fragment = [[
			uniform sampler2D minimapTex;
			uniform sampler2D shadingTex;
			uniform sampler2D infoTex;   // engine $info (active height/path/metal overlay)
			uniform vec2 infoUvMult;     // map size / pwr2 info texture size
			uniform float infoTexMul;    // 1.0 while an engine map overlay mode is active
			varying vec2 texCoord;
			void main() {
				vec4 minimapColor = texture2D(minimapTex, texCoord, -2.0);
				vec4 shadingColor = texture2D(shadingTex, texCoord);
				// Engine minimap: info texture is stored with a +0.5 bias and added on top
				vec3 infoColor = texture2D(infoTex, texCoord * infoUvMult, -2.0).rgb - vec3(0.5);
				gl_FragColor = vec4(minimapColor.rgb * shadingColor.rgb + infoColor * infoTexMul, 1.0);
			}
		]],
		uniformInt = {
			minimapTex = 0,
			shadingTex = 1,
			infoTex = 2,
		},
		uniformFloat = {
			infoUvMult = { 1.0, 1.0 },
			infoTexMul = 0.0,
		},
	},
	-- GL4 decal overlay, drawn from the Decals GL4 widget's instance VBOs (see decalGL4): GPU computes alpha
	-- fade, fragment converts atlas alpha to a darkening value matching the world shader appearance.
	-- Used with GL_MIN blending to avoid overlap edge artifacts.
	-- decalCode: points + geometry shader (attributes from 0); decalCodeNoGS: instanced quads (from 1)
	decal = nil,
	decalGS = nil,
	decalCode = {
		vertex = [[
#version 330
// Decals widget instance data (one point = one decal)
layout(location = 0) in vec4 lengthwidthrotation; // length, width, rotation (rad), maxalpha
layout(location = 1) in vec4 uv_atlaspos;         // p, q, s, t (atlas UV rect)
layout(location = 2) in vec4 alphaParams;         // alphastart, alphadecay, heatstart, heatdecay
layout(location = 3) in vec4 worldPos;            // x, y, z, spawnframe

uniform float gameFrame;
uniform vec2 invMapSize;  // 2/mapSizeX, 2/mapSizeZ (factor of 2 because NDC spans -1..1)

out float v_alpha;
out vec4 v_uv;        // p, q, s, t
out vec2 v_halfWorld; // half-size in WORLD units (rotation must happen before NDC conversion)
out float v_cosR;
out float v_sinR;

void main() {
	// Compute current alpha on GPU (same formula as decals widget)
	float lifetonow = gameFrame - worldPos.w;
	float currentAlpha = alphaParams.x - lifetonow * alphaParams.y;
	currentAlpha = clamp(currentAlpha, 0.0, lengthwidthrotation.w);

	// Skip expired/invisible decals
	if (currentAlpha < 0.01) {
		v_alpha = 0.0;
		gl_Position = vec4(2.0, 2.0, 0.0, 1.0);  // off-screen
		return;
	}

	v_alpha = currentAlpha;
	v_uv = uv_atlaspos;

	// World position to NDC (-1..1)
	vec2 ndc = worldPos.xz * invMapSize - 1.0;
	gl_Position = vec4(ndc, 0.0, 1.0);

	// Pass world-space half-sizes; geometry shader rotates THEN converts to NDC
	v_halfWorld = lengthwidthrotation.xy * 0.5;

	v_cosR = cos(lengthwidthrotation.z);
	v_sinR = sin(lengthwidthrotation.z);
}
		]],
		geometry = [[
#version 330
layout(points) in;
layout(triangle_strip, max_vertices = 4) out;

uniform vec2 invMapSize;

in float v_alpha[];
in vec4 v_uv[];
in vec2 v_halfWorld[];
in float v_cosR[];
in float v_sinR[];

out vec2 f_texCoord;
out float f_alpha;

void main() {
	float alpha = v_alpha[0];
	if (alpha < 0.01) return;  // culled in vertex shader

	vec4 c = gl_in[0].gl_Position;
	vec2 hs = v_halfWorld[0];  // world-space half-sizes
	vec4 uv = v_uv[0];  // p, q, s, t
	float ca = v_cosR[0];
	float sa = v_sinR[0];
	f_alpha = alpha;

	// Rotate in world space (equal X/Z scale), THEN convert to NDC per-component.
	// Component-wise multiply (*invMapSize) applies correct scale to each axis,
	// preventing elliptical distortion on non-square maps.
	vec2 dx = vec2(ca, sa) * hs.x * invMapSize;
	vec2 dy = vec2(-sa, ca) * hs.y * invMapSize;

	// BL: UV(p, s)
	gl_Position = vec4(c.xy - dx - dy, 0.0, 1.0);
	f_texCoord = vec2(uv.x, uv.z);
	EmitVertex();
	// BR: UV(q, s)
	gl_Position = vec4(c.xy + dx - dy, 0.0, 1.0);
	f_texCoord = vec2(uv.y, uv.z);
	EmitVertex();
	// TL: UV(p, t)
	gl_Position = vec4(c.xy - dx + dy, 0.0, 1.0);
	f_texCoord = vec2(uv.x, uv.w);
	EmitVertex();
	// TR: UV(q, t)
	gl_Position = vec4(c.xy + dx + dy, 0.0, 1.0);
	f_texCoord = vec2(uv.y, uv.w);
	EmitVertex();

	EndPrimitive();
}
		]],
		fragment = [[
#version 330
uniform sampler2D atlasTex;
in vec2 f_texCoord;
in float f_alpha;
out vec4 fragColor;

void main() {
	vec4 tex = texture(atlasTex, f_texCoord);
	// Square alpha to match world decal shader (soft edge falloff)
	float a = tex.a * tex.a * 0.999 * f_alpha;
	// Brighten scar color toward mid-gray (world does tex * minimap * 2 + lighting)
	vec3 scarColor = mix(tex.rgb, vec3(0.5), 0.35);
	// Lerp from white toward scar color
	vec3 result = mix(vec3(1.0), scarColor, a);
	fragColor = vec4(result, 1.0);
}
		]],
		uniformInt = {
			atlasTex = 0,
		},
	},
	decalCodeNoGS = {
		vertex = [[
#version 330
layout(location = 0) in vec2 quadPos;
layout(location = 1) in vec4 lengthwidthrotation; // length, width, rotation (rad), maxalpha
layout(location = 2) in vec4 uv_atlaspos;         // p, q, s, t
layout(location = 3) in vec4 alphaParams;         // alphastart, alphadecay, heatstart, heatdecay
layout(location = 4) in vec4 worldPos;            // x, y, z, spawnframe

uniform float gameFrame;
uniform vec2 invMapSize;

out vec2 f_texCoord;
out float f_alpha;

void main() {
	float lifetonow = gameFrame - worldPos.w;
	float currentAlpha = alphaParams.x - lifetonow * alphaParams.y;
	currentAlpha = clamp(currentAlpha, 0.0, lengthwidthrotation.w);
	if (currentAlpha < 0.01) {
		f_alpha = 0.0;
		gl_Position = vec4(2.0, 2.0, 0.0, 1.0);
		return;
	}

	f_alpha = currentAlpha;
	vec2 centerNDC = worldPos.xz * invMapSize - 1.0;

	float ca = cos(lengthwidthrotation.z);
	float sa = sin(lengthwidthrotation.z);
	vec2 local = quadPos * (lengthwidthrotation.xy * 0.5);
	vec2 rotatedWorld = vec2(local.x * ca - local.y * sa, local.x * sa + local.y * ca);
	vec2 ndcOff = rotatedWorld * invMapSize;
	gl_Position = vec4(centerNDC + ndcOff, 0.0, 1.0);

	vec2 t = quadPos * 0.5 + 0.5;
	f_texCoord = vec2(mix(uv_atlaspos.x, uv_atlaspos.y, t.x), mix(uv_atlaspos.z, uv_atlaspos.w, t.y));
}
		]],
		fragment = [[
#version 330
uniform sampler2D atlasTex;
in vec2 f_texCoord;
in float f_alpha;
out vec4 fragColor;

void main() {
	vec4 tex = texture(atlasTex, f_texCoord);
	float a = tex.a * tex.a * 0.999 * f_alpha;
	vec3 scarColor = mix(tex.rgb, vec3(0.5), 0.35);
	vec3 result = mix(vec3(1.0), scarColor, a);
	fragColor = vec4(result, 1.0);
}
		]],
		uniformInt = {
			atlasTex = 0,
		},
	},
	-- Water overlay: renders water/lava tinting based on heightmap
	water = nil,
	waterCode = {
		vertex = [[
			varying vec2 texCoord;
			void main() {
				texCoord = gl_MultiTexCoord0.st;
				gl_Position = gl_ModelViewProjectionMatrix * gl_Vertex;
			}
		]],
		fragment = [[
			uniform sampler2D heightTex;
			uniform sampler2D lavaDiffuseTex;
			uniform sampler2D lavaDistortTex;
			uniform vec4 waterColor;
			uniform float waterLevel;
			uniform float isLava;
			uniform float hasLavaTex;
			uniform float hasDistortTex;
			uniform float gameFrames;    // exact Spring.GetGameFrame()
			uniform vec3 lavaCoastColor;
			uniform vec3 lavaHighlightColor; // bright glow added in noise hot spots
			uniform vec3 colorCorrection;    // final color multiplier from map lava config (e.g. green for acid)
			uniform float lavaCoastWidth;
			uniform float lavaUvScale;    // WORLDUVSCALE
			uniform float lavaSwirlFreq;  // SWIRLFREQUENCY
			uniform float lavaSwirlAmp;   // SWIRLAMPLITUDE
			uniform float mapRatio;       // mapSizeZ / mapSizeX
			uniform float sunDirY;        // sun direction Y for flat-surface lighting
			uniform float heatDistortX;   // camera-based distortion drift (from gadget)
			uniform float heatDistortZ;   // camera-based distortion drift (from gadget)
			// BumpWater properties for non-lava water rendering
			uniform vec3 wSurfColor;      // surfaceColor from map water config
			uniform float wSurfAlpha;     // surfaceAlpha
			uniform vec3 wAbsorbColor;    // absorb color (light absorption per depth)
			uniform vec3 wBaseColor;      // baseColor (shallow water color)
			uniform vec3 wMinColor;       // minColor (deepest water floor)
			uniform float wCausticsStr;   // causticsStrength
			uniform float wPerlinStart;   // perlinStartFreq
			uniform float wPerlinLacun;   // perlinLacunarity
			uniform float wPerlinAmp;     // perlinAmplitude
			uniform float wFresnelMin;    // fresnelMin (top-down reflectivity)
			uniform float wDiffuseFactor; // diffuseFactor (surface brightness)
			varying vec2 texCoord;

			float rand(vec2 co) {
				return fract(sin(dot(co, vec2(12.9898, 78.233))) * 43758.5453);
			}
			float vnoise(vec2 p) {
				vec2 i = floor(p);
				vec2 f = fract(p);
				f = f * f * (3.0 - 2.0 * f);
				return mix(
					mix(rand(i), rand(i + vec2(1.0, 0.0)), f.x),
					mix(rand(i + vec2(0.0, 1.0)), rand(i + vec2(1.0, 1.0)), f.x),
					f.y);
			}

			void main() {
				float height = texture2D(heightTex, texCoord).r;
				float depth = waterLevel - height;

				if (isLava > 0.5) {
					float lavaAlpha = clamp(depth / 5.0, 0.0, 1.0);

					// Coast factor (HEIGHTOFFSET=2.0)
					float coastfactor = clamp((height - waterLevel + lavaCoastWidth + 2.0) / lavaCoastWidth, 0.0, 1.0);
					if (coastfactor > 0.90) {
						coastfactor = 9.0 * (1.0 - coastfactor);
					} else {
						coastfactor = pow(coastfactor / 0.9, 3.0);
					}

					// worldUV: texCoord 0-1 across map, Y *= mapRatio for square tiling
					vec2 worldUV = texCoord;
					worldUV.y *= mapRatio;

					// Global rotate: GLOBALROTATEFREQUENCY=0.0001, AMPLITUDE=0.05
					// Real shader: worldRotTime = timeInfo.x + timeInfo.w  (frame + subframe)
					worldUV += vec2(sin(gameFrames * 0.0001), cos(gameFrames * 0.0001)) * 0.05;

					// Camshift: camera-based distortion drift (same as real shader)
					vec2 camshift = vec2(heatDistortX, heatDistortZ) * 0.001;

					// Pre-sample emissive for distortion modulation (matches real shader:
					// texture(lavaDiffuseEmit, worldUV.xy * WORLDUVSCALE) — no camshift)
					vec4 nodiffuseEmit = vec4(0.5);
					if (hasLavaTex > 0.5) {
						nodiffuseEmit = texture2D(lavaDiffuseTex, worldUV * lavaUvScale);
					}

					// Flowing displacement: replaces real shader's per-vertex mesh swirl.
					// Uses layered value noise with time-varying offsets to create smooth,
					// organic flowing lava motion without cell-grid seams.
					// Two octaves at different scales + speeds for natural layered flow.
					float flowTime = gameFrames * 0.001;
					vec2 flowUV = worldUV * 3.0;

					// Octave 1: large-scale slow flow
					float flow1x = vnoise(flowUV + vec2(flowTime * 0.7, flowTime * 0.3)) - 0.5;
					float flow1y = vnoise(flowUV + vec2(-flowTime * 0.5, flowTime * 0.6) + vec2(7.3, 3.1)) - 0.5;

					// Octave 2: mid-scale faster flow for detail
					float flow2x = vnoise(flowUV * 2.5 + vec2(flowTime * 1.1, -flowTime * 0.8) + vec2(13.7, 5.9)) - 0.5;
					float flow2y = vnoise(flowUV * 2.5 + vec2(-flowTime * 0.9, flowTime * 1.3) + vec2(2.1, 11.4)) - 0.5;

					vec2 swirl = vec2(flow1x + flow2x * 0.5, flow1y + flow2y * 0.5) * 0.06;

					// Distortion texture — adapted for minimap scale:
					// Real shader uses 45.2x UV tiling, but at minimap zoom each pixel
					// covers too much of the texture, so mipmapping averages out the
					// variation.  Lower tiling + higher magnitude creates visible warping.
					vec2 distortion;
					if (hasDistortTex > 0.5) {
						vec4 distTex = texture2D(lavaDistortTex, (worldUV + camshift) * 8.0);
						distortion = distTex.xy * 0.2 * 0.15;
					} else {
						float dn1 = vnoise((worldUV + camshift) * 8.0);
						float dn2 = vnoise((worldUV + camshift) * 8.0 * 1.7 + vec2(3.7, 1.2));
						distortion = vec2(dn1, dn2) * 0.03;
					}
					distortion *= clamp(nodiffuseEmit.a * 0.5 + coastfactor, 0.2, 2.0);

					// Final UV: worldUV * UVSCALE + distortion + swirl
					// camshift is NOT in the main UV — it only shifts the distortion
					// texture lookup above, so the PIP stays in sync with the gadget.
					vec2 finalUV = worldUV * lavaUvScale + distortion + swirl;

					vec3 baseColor;
					float emissive;
					if (hasLavaTex > 0.5) {
						vec4 lavaSample = texture2D(lavaDiffuseTex, finalUV);
						baseColor = lavaSample.rgb;
						emissive = lavaSample.a;
					} else {
						float n1 = vnoise(finalUV * 12.0);
						float n2 = vnoise(finalUV * 28.0);
						float nv = n1 * 0.65 + n2 * 0.35;
						baseColor = mix(waterColor.rgb, waterColor.rgb * 2.5 + lavaHighlightColor, nv * 0.4);
						emissive = nv;
					}

					// Apply softened sun lighting (flat surface, normal ≈ (0,1,0))
					// Real shader has normal mapping + specular that brighten it back;
					// we only apply partial darkening to compensate
					float lightamount = mix(1.0, clamp(sunDirY, 0.2, 1.0), 0.5);
					baseColor *= lightamount;

					// Coast glow (applied after lighting, matching real shader order)
					baseColor += lavaCoastColor * coastfactor;

					// Emissive glow (applied after coast, matching real shader order)
					// distortion magnitude is boosted for minimap visibility, so
					// constant is reduced to keep glow intensity proportional
					baseColor += baseColor * (emissive * distortion.y * 140.0);

					// Apply map's colorCorrection (e.g. green tint for acid lava)
					baseColor *= colorCorrection;

					float alpha = max(lavaAlpha, coastfactor * 0.85);
					gl_FragColor = vec4(baseColor, alpha);
				} else {
					// S-curve alpha: very shallow water stays nearly transparent
					// so sand/ground shows through, then ramps up smoothly with depth.
					// Caps at 0.75 so underwater terrain detail remains visible.
					float waterAmount = smoothstep(0.0, 35.0, depth) * 0.58;

					if (waterColor.a > 0.95) {
						// Void water: solid color overlay (no animation)
						gl_FragColor = vec4(waterColor.rgb, waterAmount);
					} else {
						// BumpWater-style animated water rendering for minimap
						vec2 worldUV = texCoord;
						worldUV.y *= mapRatio;

						// Depth-based absorption coloring (from BumpWater):
						// deeper water absorbs more light, trending toward minColor
						float depthFactor = min(depth * 0.04, 1.0);
						vec3 depthColor = wBaseColor - wAbsorbColor * depthFactor;
						depthColor = max(depthColor, wMinColor);
						// Enforce blue tint: ensure blue channel dominates over green
						// to prevent maps with green-tinted water settings from looking swampy
						float blueShift = max(depthColor.g - depthColor.b, 0.0) * 0.8;
						depthColor.g -= blueShift;
						depthColor.b += blueShift * 0.5;
						// Per-map brightness: fresnelMin controls top-down reflectivity
						// (how bright the surface looks from above). diffuseFactor adds
						// extra surface lighting intensity. Together they differentiate
						// reflective bright maps from dark moody ones.
						// Reflectivity boost: fresnelMin=0.2 -> 1.0x, fresnelMin=0.8 -> 1.6x
						float reflectBright = 1.0 + (wFresnelMin - 0.2) * 1.0;
						// Diffuse boost: diffuseFactor=1 -> 1.0x, diffuseFactor=3 -> 1.3x
						float diffuseBright = 1.0 + (wDiffuseFactor - 1.0) * 0.15;
						float mapBrightness = clamp(reflectBright * diffuseBright, 0.6, 2.0);

						// Overall darkening modulated by per-map brightness
						depthColor *= 0.45 * mapBrightness;
						// Additional darkening for very deep water
						float deepDarken = mix(1.0, 0.6, smoothstep(10.0, 80.0, depth));
						depthColor *= deepDarken;

						// Surface color modulated by per-map brightness
						vec3 surfColor = wSurfColor * 0.25 * mapBrightness;
						// Apply same blue-shift to surface color
						float surfBlueShift = max(surfColor.g - surfColor.b, 0.0) * 0.8;
						surfColor.g -= surfBlueShift;
						surfColor.b += surfBlueShift * 0.5;

						// Animated Perlin-like noise: 3 octaves scrolling at different speeds
						float waveTime = gameFrames * 0.0005;
						float freq1 = wPerlinStart;
						float freq2 = freq1 * wPerlinLacun;
						float freq3 = freq2 * wPerlinLacun;
						float wave1 = vnoise(worldUV * freq1 + vec2(waveTime * 0.3, waveTime * 0.2));
						float wave2 = vnoise(worldUV * freq2 + vec2(-waveTime * 0.4, waveTime * 0.35) + vec2(3.7, 1.2));
						float wave3 = vnoise(worldUV * freq3 + vec2(waveTime * 0.5, -waveTime * 0.45) + vec2(7.3, 5.9));
						float ampTotal = 1.0 + wPerlinAmp + wPerlinAmp * wPerlinAmp;
						float waveNoise = (wave1 + wave2 * wPerlinAmp + wave3 * wPerlinAmp * wPerlinAmp) / ampTotal;

						// Surface variation: subtle brightness modulation from wave bumps
						float surfaceVar = mix(0.92, 1.08, waveNoise);

						// Caustics: animated bright patterns at medium depth (5-30 elmo)
						float causticsDepthScale = smoothstep(0.0, 5.0, depth) * smoothstep(40.0, 15.0, depth);
						float c1 = vnoise(worldUV * 20.0 + vec2(waveTime * 0.6, -waveTime * 0.3));
						float c2 = vnoise(worldUV * 35.0 + vec2(-waveTime * 0.4, waveTime * 0.7) + vec2(5.3, 8.7));
						float caustics = pow(c1 * 0.5 + c2 * 0.5, 2.0) * wCausticsStr * 6.0 * causticsDepthScale;

						// Shore foam: white froth at very shallow depths
						float shoreFactor = smoothstep(3.0, 0.0, depth) * smoothstep(-0.5, 0.5, depth);
						float foamNoise = vnoise(worldUV * 40.0 + vec2(waveTime * 2.0, -waveTime * 1.5));
						float foam = shoreFactor * foamNoise * 0.4;

						// Combine: depth color blended with surface tint, then add effects
						// Use reduced surface blend (0.3) so depth/ground darkness dominates
						vec3 waterResult = mix(depthColor, surfColor, wSurfAlpha * 0.3) * surfaceVar;
						waterResult += vec3(caustics);
						waterResult += vec3(foam);

						// Sun lighting (partial darkening, same as lava branch)
						float lightamount = mix(1.0, clamp(sunDirY, 0.2, 1.0), 0.5);
						waterResult *= lightamount;

						gl_FragColor = vec4(waterResult, waterAmount);
					}
				}
			}
		]],
		uniformInt = {
			heightTex = 0,
			lavaDiffuseTex = 1,
			lavaDistortTex = 2,
		},
		uniformFloat = {
			waterColor = { 0, 0.04, 0.25, 0.5 },
			waterLevel = 0,
			isLava = 0,
			hasLavaTex = 0,
			hasDistortTex = 0,
			gameFrames = 0,
			lavaCoastColor = { 2.0, 0.5, 0.0 },
			lavaHighlightColor = { 0.3, 0.08, 0.0 },
			colorCorrection = { 1.0, 1.0, 1.0 },
			lavaCoastWidth = 25.0,
			lavaUvScale = 2.0,
			lavaSwirlFreq = 0.025,
			lavaSwirlAmp = 0.003,
			mapRatio = 1.0,
			sunDirY = 0.5,
			heatDistortX = 0,
			heatDistortZ = 0,
			-- BumpWater defaults (overridden at draw time from map config)
			wSurfColor = { 0.3, 0.32, 0.34 },
			wSurfAlpha = 0.55,
			wAbsorbColor = { 0, 0, 0 },
			wBaseColor = { 0.6, 0.6, 0.75 },
			wMinColor = { 0, 0, 0 },
			wCausticsStr = 0.08,
			wPerlinStart = 8.0,
			wPerlinLacun = 3.0,
			wPerlinAmp = 0.9,
			wFresnelMin = 0.2,
			wDiffuseFactor = 1.0,
		},
	},
}

local teamColors = {}
local teamAllyTeamCache = {} -- teamID -> allyTeamID mapping (avoids per-unit GetTeamInfo calls)
local teamList = Spring.GetTeamList()
for i = 1, #teamList do
	local tID = teamList[i]
	teamColors[tID] = { Spring.GetTeamColor(tID) }
	teamAllyTeamCache[tID] = select(6, Spring.GetTeamInfo(tID, false))
end

----------------------------------------------------------------------------------------------------
-- GL4 Icon Shader + Initialization
----------------------------------------------------------------------------------------------------
-- GLSL shader for instanced icon rendering: points → quads via geometry shader
gl4Icons.shaderCode = {
	vertex = [[
#version 330
layout(location = 0) in vec4 worldPos_size;  // worldX, worldZ, iconSizeScale, flags (bitfield)
layout(location = 1) in vec4 atlasUV;         // u0, v0, u1, v1
layout(location = 2) in vec4 colorFlags;      // r, g, b, wobblePhase + flashFactor*100*7

uniform vec2 wtp_scale;      // worldToPipScaleX, worldToPipScaleZ
uniform vec2 wtp_offset;     // worldToPipOffsetX, worldToPipOffsetZ
uniform vec2 ndcScale;       // 2/fboW, 2/fboH
uniform vec2 rotSC;          // sin(mapRotation), cos(mapRotation)
uniform vec2 rotCenter;      // rotation center in PIP pixels
uniform float iconBaseSize;  // iconRadiusZoomDistMult (PIP pixels)
uniform float gameTime;      // for radar wobble (pauses with game)
uniform float wallClockTime;  // for blink/pulse animations (always advances)
uniform float outlinePass;   // 0 = normal icon draw, 1 = tracked unit outline pass
uniform float healthDarkenMax;  // max darkening fraction for damaged units

out vec4 v_atlasUV;
out vec4 v_color;
out vec2 v_halfSizeNDC;
flat out float v_flash;

void main() {
// Decode bitfield flags: bits 0-4 = status flags, bits 5+ = health percentage (0-100)
// Packed as: healthPct * 32 + bitFlags
float flags = worldPos_size.w;
float bitFlags = mod(flags, 32.0);
float healthPct = floor(flags / 32.0);  // 0-100
float healthFrac = clamp(healthPct / 100.0, 0.0, 1.0);  // 0.0-1.0
float isRadar    = mod(floor(bitFlags      ), 2.0);  // bit 0
float isTakeable = mod(floor(bitFlags / 2.0 ), 2.0);  // bit 1
float isStunned  = mod(floor(bitFlags / 4.0 ), 2.0);  // bit 2
float isTracked  = mod(floor(bitFlags / 8.0 ), 2.0);  // bit 3
float isSelfD    = mod(floor(bitFlags / 16.0), 2.0);  // bit 4

// Decode wobble phase and damage flash from packed value
// wobblePhase in [0, 2pi), packed as: phase + floor(flash*100) * 7.0
float packedW = colorFlags.w;
float flashFactor = floor(packedW / 7.0) / 100.0;
float phase = mod(packedW, 7.0);

// World to PIP pixel coordinates
vec2 pipPos;
pipPos.x = wtp_offset.x + worldPos_size.x * wtp_scale.x;
pipPos.y = wtp_offset.y + worldPos_size.y * wtp_scale.y;

// Radar wobble (only for radar-only icons) — world-space absolute.
// iconBaseSize ~ K*sqrt(zoom), wtp_scale.x ~ zoom, so multiplying by sqrt(wtp_scale.x)
// makes wobbleAmp ~ K*zoom, giving a constant world-space amplitude of K*0.3 regardless of zoom.
float wobbleAmp = iconBaseSize * sqrt(abs(wtp_scale.x)) * 0.03 * isRadar;
pipPos.x += sin(gameTime * 3.0 + phase) * wobbleAmp;
pipPos.y += cos(gameTime * 2.7 + phase * 1.3) * wobbleAmp;

// Map rotation around center
vec2 d = pipPos - rotCenter;
pipPos = rotCenter + vec2(
d.x * rotSC.y - d.y * rotSC.x,
d.x * rotSC.x + d.y * rotSC.y
);

// PIP pixels to NDC
gl_Position = vec4(pipPos * ndcScale - 1.0, 0.0, 1.0);

v_atlasUV = atlasUV;

// Start with base color and alpha
vec3 col = colorFlags.rgb;
float alpha = 1.0 - 0.25 * isRadar;  // radar icons at 75% alpha

// Takeable blink: on/dim cycle at ~1.5Hz (never fully invisible)
float takeableBlink = step(0.0, sin(wallClockTime * 9.42));  // square wave ~1.5Hz
alpha *= mix(1.0, mix(0.3, 1.0, takeableBlink), isTakeable);

// Health indication: darken damaged units (darkening only, no color shift)
float damage = 1.0 - healthFrac;  // 0=full health, 1=dead
col = max(col - vec3(damage * healthDarkenMax), vec3(0.0));  // flat darken

// Stunned: subtle white-blue tint pulse (~2Hz, gentle)
float stunnedPulse = 0.5 + 0.5 * sin(wallClockTime * 12.57);  // ~2Hz sine
col = mix(col, vec3(0.82, 0.85, 1.0), 0.45 * stunnedPulse * isStunned);

// Self-destruct: red-orange pulsing tint (~3Hz, urgent)
float selfDPulse = 0.55 + 0.45 * sin(wallClockTime * 18.85);  // ~3Hz sine
col = mix(col, vec3(1.0, 0.25, 0.0), 0.7 * selfDPulse * isSelfD);

// Outline pass: tracked icons get white outline, selfD icons get red-orange pulsing outline
if (outlinePass > 0.5) {
  float hasOutline = max(isTracked, isSelfD);
  if (hasOutline < 0.5) {
    alpha = 0.0;  // cull icons without outlines
  } else if (isSelfD > 0.5) {
    // Self-destruct: red-orange pulsing outline
    float selfDOutlinePulse = 0.5 + 0.5 * sin(wallClockTime * 18.85);
    col = vec3(1.0, 0.3, 0.0);
    alpha = 0.4 + 0.4 * selfDOutlinePulse;
  } else {
    col = vec3(1.0, 1.0, 1.0);
    alpha = 1.0;
    flashFactor = 1.0;  // turns the icon's black border white too
  }
}

v_color = vec4(col, alpha);
v_flash = flashFactor;
// Expand icon size slightly for outline pass (tracked or selfD units)
float hasOutline = max(isTracked, isSelfD);
float sizeExpand = 1.0 + mix(0.25, 0.12, isSelfD) * outlinePass * hasOutline;
v_halfSizeNDC = vec2(iconBaseSize * worldPos_size.z * sizeExpand) * ndcScale;
}
	]],
	geometry = [[
		#version 330
		layout(points) in;
		layout(triangle_strip, max_vertices = 4) out;

		in vec4 v_atlasUV[];
		in vec4 v_color[];
		in vec2 v_halfSizeNDC[];
		flat in float v_flash[];

		out vec2 f_texCoord;
		out vec4 f_color;
		flat out float f_flash;

		void main() {
			vec4 c = gl_in[0].gl_Position;
			vec4 uv = v_atlasUV[0];
			vec2 hs = v_halfSizeNDC[0];
			f_color = v_color[0];
			f_flash = v_flash[0];

			// Bottom-left
			gl_Position = vec4(c.x - hs.x, c.y - hs.y, c.z, 1.0);
			f_texCoord = vec2(uv.x, uv.y);
			EmitVertex();
			// Bottom-right
			gl_Position = vec4(c.x + hs.x, c.y - hs.y, c.z, 1.0);
			f_texCoord = vec2(uv.z, uv.y);
			EmitVertex();
			// Top-left
			gl_Position = vec4(c.x - hs.x, c.y + hs.y, c.z, 1.0);
			f_texCoord = vec2(uv.x, uv.w);
			EmitVertex();
			// Top-right
			gl_Position = vec4(c.x + hs.x, c.y + hs.y, c.z, 1.0);
			f_texCoord = vec2(uv.z, uv.w);
			EmitVertex();

			EndPrimitive();
		}
	]],
	fragment = [[
		#version 330
		uniform sampler2D iconAtlas;
		in vec2 f_texCoord;
		in vec4 f_color;
		flat in float f_flash;
		out vec4 fragColor;

		void main() {
			vec4 texColor = texture(iconAtlas, f_texCoord);
			vec4 result = texColor * f_color;
			// Brighten dark (black) parts of the icon texture during damage flash
			result.rgb += f_color.rgb * f_flash * (1.0 - texColor.rgb);
			if (result.a < 0.01) discard;  // cull non-tracked icons during outline pass
			fragColor = result;
		}
	]],
	uniformInt = {
		iconAtlas = 0,
	},
}

-- NoGS icon shader: does point->quad expansion in VS using an instanced quad template.
gl4Icons.shaderCodeNoGS = {
	vertex = [[
#version 330
layout(location = 0) in vec2 quadPos;         // template quad corner: (-1,-1) .. (1,1)
layout(location = 1) in vec4 worldPos_size;   // worldX, worldZ, iconSizeScale, flags (bitfield)
layout(location = 2) in vec4 atlasUV;         // u0, v0, u1, v1
layout(location = 3) in vec4 colorFlags;      // r, g, b, wobblePhase + flashFactor*100*7

uniform vec2 wtp_scale;
uniform vec2 wtp_offset;
uniform vec2 ndcScale;
uniform vec2 rotSC;
uniform vec2 rotCenter;
uniform float iconBaseSize;
uniform float gameTime;
uniform float wallClockTime;
uniform float outlinePass;
uniform float healthDarkenMax;

out vec2 f_texCoord;
out vec4 f_color;
flat out float f_flash;

void main() {
	float flags = worldPos_size.w;
	float bitFlags = mod(flags, 32.0);
	float healthPct = floor(flags / 32.0);
	float healthFrac = clamp(healthPct / 100.0, 0.0, 1.0);
	float isRadar    = mod(floor(bitFlags      ), 2.0);
	float isTakeable = mod(floor(bitFlags / 2.0 ), 2.0);
	float isStunned  = mod(floor(bitFlags / 4.0 ), 2.0);
	float isTracked  = mod(floor(bitFlags / 8.0 ), 2.0);
	float isSelfD    = mod(floor(bitFlags / 16.0), 2.0);

	float packedW = colorFlags.w;
	float flashFactor = floor(packedW / 7.0) / 100.0;
	float phase = mod(packedW, 7.0);

	vec2 pipPos;
	pipPos.x = wtp_offset.x + worldPos_size.x * wtp_scale.x;
	pipPos.y = wtp_offset.y + worldPos_size.y * wtp_scale.y;

	float wobbleAmp = iconBaseSize * sqrt(abs(wtp_scale.x)) * 0.03 * isRadar;
	pipPos.x += sin(gameTime * 3.0 + phase) * wobbleAmp;
	pipPos.y += cos(gameTime * 2.7 + phase * 1.3) * wobbleAmp;

	vec2 d = pipPos - rotCenter;
	pipPos = rotCenter + vec2(
		d.x * rotSC.y - d.y * rotSC.x,
		d.x * rotSC.x + d.y * rotSC.y
	);

	vec2 centerNDC = pipPos * ndcScale - 1.0;

	vec3 col = colorFlags.rgb;
	float alpha = 1.0 - 0.25 * isRadar;

	float takeableBlink = step(0.0, sin(wallClockTime * 9.42));
	alpha *= mix(1.0, mix(0.3, 1.0, takeableBlink), isTakeable);

	float damage = 1.0 - healthFrac;
	col = max(col - vec3(damage * healthDarkenMax), vec3(0.0));

	float stunnedPulse = 0.5 + 0.5 * sin(wallClockTime * 12.57);
	col = mix(col, vec3(0.82, 0.85, 1.0), 0.45 * stunnedPulse * isStunned);

	float selfDPulse = 0.55 + 0.45 * sin(wallClockTime * 18.85);
	col = mix(col, vec3(1.0, 0.25, 0.0), 0.7 * selfDPulse * isSelfD);

	if (outlinePass > 0.5) {
		float hasOutline = max(isTracked, isSelfD);
		if (hasOutline < 0.5) {
			alpha = 0.0;
		} else if (isSelfD > 0.5) {
			float selfDOutlinePulse = 0.5 + 0.5 * sin(wallClockTime * 18.85);
			col = vec3(1.0, 0.3, 0.0);
			alpha = 0.4 + 0.4 * selfDOutlinePulse;
		} else {
			col = vec3(1.0, 1.0, 1.0);
			alpha = 1.0;
			flashFactor = 1.0;
		}
	}

	float hasOutline = max(isTracked, isSelfD);
	float sizeExpand = 1.0 + mix(0.25, 0.12, isSelfD) * outlinePass * hasOutline;
	vec2 halfSizeNDC = vec2(iconBaseSize * worldPos_size.z * sizeExpand) * ndcScale;

	gl_Position = vec4(centerNDC + quadPos * halfSizeNDC, 0.0, 1.0);
	vec2 t = quadPos * 0.5 + 0.5;
	f_texCoord = vec2(mix(atlasUV.x, atlasUV.z, t.x), mix(atlasUV.y, atlasUV.w, t.y));
	f_color = vec4(col, alpha);
	f_flash = flashFactor;
}
	]],
	fragment = [[
		#version 330
		uniform sampler2D iconAtlas;
		in vec2 f_texCoord;
		in vec4 f_color;
		flat in float f_flash;
		out vec4 fragColor;

		void main() {
			vec4 texColor = texture(iconAtlas, f_texCoord);
			vec4 result = texColor * f_color;
			result.rgb += f_color.rgb * f_flash * (1.0 - texColor.rgb);
			if (result.a < 0.01) discard;
			fragColor = result;
		}
	]],
	uniformInt = {
		iconAtlas = 0,
	},
}

----------------------------------------------------------------------------------------------------
-- GL4 Primitive Shaders (circles, quads, lines)
----------------------------------------------------------------------------------------------------

-- Circle shader: point → screen-space quad → pixel-perfect gradient circle in fragment shader
gl4Prim.circleShaderCode = {
	vertex = [[
		#version 330
		layout(location = 0) in vec4 posRadius;    // worldX, worldZ, radius, alpha
		layout(location = 1) in vec4 coreColor;    // coreR, coreG, coreB, edgeAlpha
		layout(location = 2) in vec4 edgeColor;    // edgeR, edgeG, edgeB, blendMode (0=normal, 1=additive)

		uniform vec2 wtp_scale;
		uniform vec2 wtp_offset;
		uniform vec2 ndcScale;
		uniform vec2 rotSC;
		uniform vec2 rotCenter;

		out vec4 v_coreColor;
		out vec4 v_edgeColor;
		out vec2 v_halfSizeNDC;
		out float v_blendMode;

		void main() {
			vec2 pipPos = wtp_offset + posRadius.xy * wtp_scale;
			vec2 d = pipPos - rotCenter;
			pipPos = rotCenter + vec2(d.x*rotSC.y - d.y*rotSC.x, d.x*rotSC.x + d.y*rotSC.y);
			gl_Position = vec4(pipPos * ndcScale - 1.0, 0.0, 1.0);

			float radiusPIP = posRadius.z * abs(wtp_scale.x);
			v_halfSizeNDC = vec2(radiusPIP) * ndcScale;
			v_coreColor = vec4(coreColor.rgb, posRadius.w);
			v_edgeColor = vec4(edgeColor.rgb, coreColor.w);
			v_blendMode = edgeColor.w;
		}
	]],
	geometry = [[
		#version 330
		layout(points) in;
		layout(triangle_strip, max_vertices = 4) out;

		in vec4 v_coreColor[];
		in vec4 v_edgeColor[];
		in vec2 v_halfSizeNDC[];
		in float v_blendMode[];

		out vec2 f_localCoord;
		out vec4 f_coreColor;
		out vec4 f_edgeColor;
		flat out float f_blendMode;

		void main() {
			vec4 c = gl_in[0].gl_Position;
			vec2 hs = v_halfSizeNDC[0];
			f_coreColor = v_coreColor[0];
			f_edgeColor = v_edgeColor[0];
			f_blendMode = v_blendMode[0];

			gl_Position = vec4(c.x - hs.x, c.y - hs.y, 0, 1);
			f_localCoord = vec2(-1.0, -1.0);
			EmitVertex();
			gl_Position = vec4(c.x + hs.x, c.y - hs.y, 0, 1);
			f_localCoord = vec2(1.0, -1.0);
			EmitVertex();
			gl_Position = vec4(c.x - hs.x, c.y + hs.y, 0, 1);
			f_localCoord = vec2(-1.0, 1.0);
			EmitVertex();
			gl_Position = vec4(c.x + hs.x, c.y + hs.y, 0, 1);
			f_localCoord = vec2(1.0, 1.0);
			EmitVertex();
			EndPrimitive();
		}
	]],
	fragment = [[
		#version 330
		in vec2 f_localCoord;
		in vec4 f_coreColor;
		in vec4 f_edgeColor;
		flat in float f_blendMode;
		out vec4 fragColor;

		void main() {
			float dist = length(f_localCoord);
			if (dist > 1.0) discard;
			float t = smoothstep(0.0, 1.0, dist);
			fragColor = mix(f_coreColor, f_edgeColor, t);
		}
	]],
}

gl4Prim.circleShaderCodeNoGS = {
	vertex = [[
		#version 330
		layout(location = 0) in vec2 quadPos;
		layout(location = 1) in vec4 posRadius;
		layout(location = 2) in vec4 coreColor;
		layout(location = 3) in vec4 edgeColor;

		uniform vec2 wtp_scale;
		uniform vec2 wtp_offset;
		uniform vec2 ndcScale;
		uniform vec2 rotSC;
		uniform vec2 rotCenter;

		out vec2 f_localCoord;
		out vec4 f_coreColor;
		out vec4 f_edgeColor;
		flat out float f_blendMode;

		void main() {
			vec2 pipPos = wtp_offset + posRadius.xy * wtp_scale;
			vec2 d = pipPos - rotCenter;
			pipPos = rotCenter + vec2(d.x*rotSC.y - d.y*rotSC.x, d.x*rotSC.x + d.y*rotSC.y);
			vec2 centerNDC = pipPos * ndcScale - 1.0;

			float radiusPIP = posRadius.z * abs(wtp_scale.x);
			vec2 halfSizeNDC = vec2(radiusPIP) * ndcScale;

			gl_Position = vec4(centerNDC + quadPos * halfSizeNDC, 0.0, 1.0);
			f_localCoord = quadPos;
			f_coreColor = vec4(coreColor.rgb, posRadius.w);
			f_edgeColor = vec4(edgeColor.rgb, coreColor.w);
			f_blendMode = edgeColor.w;
		}
	]],
	fragment = gl4Prim.circleShaderCode.fragment,
}

-- Quad shader: point → rotated quad
gl4Prim.quadShaderCode = {
	vertex = [[
		#version 330
		layout(location = 0) in vec4 posSizeIn;     // worldX, worldZ, halfWidth, halfHeight
		layout(location = 1) in vec4 colorIn;        // r, g, b, a
		layout(location = 2) in vec4 angleFlags;     // angleDeg, 0, 0, 0
		layout(location = 3) in vec4 uvRectIn;       // u0, v0, u1, v1

		uniform vec2 wtp_scale;
		uniform vec2 wtp_offset;
		uniform vec2 ndcScale;
		uniform vec2 rotSC;
		uniform vec2 rotCenter;

		out vec4 v_color;
		out vec2 v_halfSizePx;
		out float v_angle;
		out vec2 v_ndcScale;
		out vec2 v_rotSC;
		out vec4 v_uvRect;

		void main() {
			vec2 pipPos = wtp_offset + posSizeIn.xy * wtp_scale;
			vec2 d = pipPos - rotCenter;
			pipPos = rotCenter + vec2(d.x*rotSC.y - d.y*rotSC.x, d.x*rotSC.x + d.y*rotSC.y);
			gl_Position = vec4(pipPos * ndcScale - 1.0, 0.0, 1.0);

			float scalePIP = abs(wtp_scale.x);
			v_halfSizePx = vec2(posSizeIn.z * scalePIP, posSizeIn.w * scalePIP);
			v_ndcScale = ndcScale;
			v_rotSC = rotSC;
			v_color = colorIn;
			v_angle = radians(angleFlags.x);
			v_uvRect = uvRectIn;
		}
	]],
	geometry = [[
		#version 330
		layout(points) in;
		layout(triangle_strip, max_vertices = 4) out;

		in vec4 v_color[];
		in vec2 v_halfSizePx[];
		in float v_angle[];
		in vec2 v_ndcScale[];
		in vec2 v_rotSC[];
		in vec4 v_uvRect[];

		out vec4 f_color;
		out vec2 f_texCoord;

		void main() {
			vec4 c = gl_in[0].gl_Position;
			vec2 hs = v_halfSizePx[0];
			vec2 ndc = v_ndcScale[0];
			vec2 rsc = v_rotSC[0];
			vec4 uv = v_uvRect[0];
			f_color = v_color[0];
			float a = v_angle[0];
			float sa = sin(a), ca = cos(a);

			// Combine quad rotation with map rotation to get total rotation
			// sin(a+m) = sa*cos(m) + ca*sin(m), cos(a+m) = ca*cos(m) - sa*sin(m)
			float sT = sa * rsc.y + ca * rsc.x;
			float cT = ca * rsc.y - sa * rsc.x;

			// Rotate in pixel space (uniform coordinates) to avoid aspect-ratio distortion
			vec2 dx = vec2(cT, sT) * hs.x;
			vec2 dy = vec2(-sT, cT) * hs.y;

			// Convert pixel offsets to NDC
			gl_Position = vec4(c.xy + (-dx - dy) * ndc, 0, 1); f_texCoord = uv.xy; EmitVertex();
			gl_Position = vec4(c.xy + ( dx - dy) * ndc, 0, 1); f_texCoord = vec2(uv.z, uv.y); EmitVertex();
			gl_Position = vec4(c.xy + (-dx + dy) * ndc, 0, 1); f_texCoord = vec2(uv.x, uv.w); EmitVertex();
			gl_Position = vec4(c.xy + ( dx + dy) * ndc, 0, 1); f_texCoord = uv.zw; EmitVertex();
			EndPrimitive();
		}
	]],
	fragment = [[
		#version 330
		uniform sampler2D atlasTex;
		in vec2 f_texCoord;
		in vec4 f_color;
		out vec4 fragColor;
		void main() {
			vec4 texel = texture(atlasTex, f_texCoord);
			fragColor = texel * f_color;
		}
	]],
	uniformInt = {
		atlasTex = 0,
	},
}

gl4Prim.quadShaderCodeNoGS = {
	vertex = [[
		#version 330
		layout(location = 0) in vec2 quadPos;
		layout(location = 1) in vec4 posSizeIn;
		layout(location = 2) in vec4 colorIn;
		layout(location = 3) in vec4 angleFlags;
		layout(location = 4) in vec4 uvRectIn;

		uniform vec2 wtp_scale;
		uniform vec2 wtp_offset;
		uniform vec2 ndcScale;
		uniform vec2 rotSC;
		uniform vec2 rotCenter;

		out vec4 f_color;
		out vec2 f_texCoord;

		void main() {
			vec2 pipPos = wtp_offset + posSizeIn.xy * wtp_scale;
			vec2 d = pipPos - rotCenter;
			pipPos = rotCenter + vec2(d.x*rotSC.y - d.y*rotSC.x, d.x*rotSC.x + d.y*rotSC.y);
			vec2 centerNDC = pipPos * ndcScale - 1.0;

			float scalePIP = abs(wtp_scale.x);
			vec2 hs = vec2(posSizeIn.z * scalePIP, posSizeIn.w * scalePIP);
			float a = radians(angleFlags.x);
			float sa = sin(a), ca = cos(a);

			float sT = sa * rotSC.y + ca * rotSC.x;
			float cT = ca * rotSC.y - sa * rotSC.x;

			vec2 localPx = quadPos * hs;
			vec2 rotatedPx = vec2(
				localPx.x * cT - localPx.y * sT,
				localPx.x * sT + localPx.y * cT
			);
			gl_Position = vec4(centerNDC + rotatedPx * ndcScale, 0.0, 1.0);
			f_color = colorIn;
			vec2 uvMix = quadPos * 0.5 + 0.5;
			f_texCoord = mix(uvRectIn.xy, uvRectIn.zw, uvMix);
		}
	]],
	fragment = gl4Prim.quadShaderCode.fragment,
	uniformInt = gl4Prim.quadShaderCode.uniformInt,
}

-- Line shader: simple world-space → NDC vertex transform with per-vertex color
gl4Prim.lineShaderCode = {
	vertex = [[
		#version 330
		layout(location = 0) in vec2 worldPos;
		layout(location = 1) in vec4 vertColor;

		uniform vec2 wtp_scale;
		uniform vec2 wtp_offset;
		uniform vec2 ndcScale;
		uniform vec2 rotSC;
		uniform vec2 rotCenter;
		uniform vec4 colorMul;
		uniform vec3 mapLineFade; // enabled, currentTime, duration

		out vec4 f_color;

		void main() {
			vec2 pipPos = wtp_offset + worldPos * wtp_scale;
			vec2 d = pipPos - rotCenter;
			pipPos = rotCenter + vec2(d.x*rotSC.y - d.y*rotSC.x, d.x*rotSC.x + d.y*rotSC.y);
			gl_Position = vec4(pipPos * ndcScale - 1.0, 0.0, 1.0);
			float alpha = vertColor.a;
			if (mapLineFade.x > 0.5) {
				float fadeDuration = min(1.0, mapLineFade.z);
				float remaining = mapLineFade.z - (mapLineFade.y - vertColor.a);
				alpha = 0.85 * clamp(remaining / fadeDuration, 0.0, 1.0);
			}
			f_color = vec4(vertColor.rgb, alpha) * colorMul;
		}
	]],
	fragment = [[
		#version 330
		in vec4 f_color;
		out vec4 fragColor;
		void main() {
			fragColor = f_color;
		}
	]],
}

-- Segment shader: one instance per line segment with its own pixel width (beams, trails).
-- Expanded along the minor axis to the rounded width, like a GL wide line, so it covers the
-- same pixels.
gl4Prim.segmentShaderCode = {
	vertex = [[
		#version 330
		layout(location = 0) in vec2 quadPos;
		layout(location = 1) in vec4 segPos;   // x1, z1, x2, z2 (world)
		layout(location = 2) in vec4 segColor; // r, g, b, alpha at the first end
		layout(location = 3) in vec4 segExtra; // alpha at the second end, width (px), 0, 0

		uniform vec2 wtp_scale;
		uniform vec2 wtp_offset;
		uniform vec2 ndcScale;
		uniform vec2 rotSC;
		uniform vec2 rotCenter;

		out vec4 f_color;

		vec2 toPip(vec2 w) {
			vec2 p = wtp_offset + w * wtp_scale;
			vec2 d = p - rotCenter;
			return rotCenter + vec2(d.x*rotSC.y - d.y*rotSC.x, d.x*rotSC.x + d.y*rotSC.y);
		}

		void main() {
			vec2 p1 = toPip(segPos.xy);
			vec2 p2 = toPip(segPos.zw);
			vec2 d = p2 - p1;
			float hw = max(1.0, floor(segExtra.y + 0.5)) * 0.5;
			vec2 off = abs(d.x) >= abs(d.y) ? vec2(0.0, hw) : vec2(hw, 0.0);
			float along = quadPos.x * 0.5 + 0.5;
			vec2 p = mix(p1, p2, along) + off * quadPos.y;
			gl_Position = vec4(p * ndcScale - 1.0, 0.0, 1.0);
			f_color = vec4(segColor.rgb, mix(segColor.a, segExtra.x, along));
		}
	]],
	fragment = gl4Prim.lineShaderCode.fragment,
}

-- Explosion shader: each explosion is uploaded once and animated here from the game frame.
-- Mesh vertex (corner.xy, kind, index): kind 0 = the layered circles of the normal pass,
-- 1 = lightning sparks, 2 = the additive above-icons overlay. Unused layers collapse off-screen.
gl4Prim.explosionShaderCode = {
	vertex = [[
		#version 330
		layout(location = 0) in vec4 meshV;
		layout(location = 1) in vec4 expA; // x, z, startFrame, lifetime (s)
		layout(location = 2) in vec4 expB; // radius, effective radius, dim factor, flags
		layout(location = 3) in vec4 expC; // r, g, b, core r (lightning: spark seed in x)
		layout(location = 4) in vec4 expD; // core g, core b, overlay g, 0

		uniform vec2 wtp_scale;
		uniform vec2 wtp_offset;
		uniform vec2 ndcScale;
		uniform vec2 rotSC;
		uniform vec2 rotCenter;
		uniform vec4 expParams; // frame, min radius, overlay alpha, spark width (px)

		out vec2 f_localCoord;
		out vec4 f_coreColor;
		out vec4 f_edgeColor;

		// Old sparks moved v/30 per units-texture refresh, which runs at 60 Hz when zoomed in
		const float SPARK_TRAVEL = 2.0;

		vec2 toPip(vec2 w) {
			vec2 p = wtp_offset + w * wtp_scale;
			vec2 d = p - rotCenter;
			return rotCenter + vec2(d.x*rotSC.y - d.y*rotSC.x, d.x*rotSC.x + d.y*rotSC.y);
		}

		uint hashU(uint x) {
			x = x * 747796405u + 2891336453u;
			x = ((x >> ((x >> 28u) + 4u)) ^ x) * 277803737u;
			return (x >> 22u) ^ x;
		}

		float rand01(uint x) {
			return float(hashU(x) & 0xFFFFFFu) / 16777216.0;
		}

		void main() {
			f_localCoord = vec2(0.0);
			f_coreColor = vec4(0.0);
			f_edgeColor = vec4(0.0);
			gl_Position = vec4(-2.0, -2.0, 0.0, 1.0);

			float lifetime = expA.w;
			float age = (expParams.x - expA.z) / 30.0;
			if (age < 0.0 || age > lifetime) return;
			float ap = age / lifetime;
			float progress = 0.3 + ap * 0.7;
			int flags = int(expB.w + 0.5);
			bool isLightning = (flags & 1) != 0;
			bool isJuno = (flags & 2) != 0;
			bool isParalyze = (flags & 4) != 0;
			bool isBigFlash = (flags & 8) != 0;
			float radius = expB.x;
			float effR = expB.y;
			int ki = int(meshV.z + 0.5);
			int li = int(meshV.w + 0.5);

			float R;
			vec4 core;
			vec4 edge;
			if (ki == 1) {
				if (!isLightning || radius < expParams.y) return;
				uint sbase = uint(expC.x * 1000.0) * 64u;
				float count = 6.0 + floor(rand01(sbase) * 4.0);
				float fi = float(li);
				if (fi >= count) return;
				uint s = sbase + uint(li) * 4u + 1u;
				float angle = (fi / count) * 6.2831853 + (rand01(s) - 0.5) * 0.8;
				float speed = 15.0 + rand01(s + 1u) * 20.0;
				float pp = age / (0.3 + rand01(s + 2u) * 0.2);
				if (pp >= 1.0) return;
				vec2 v = vec2(cos(angle), sin(angle)) * speed;
				vec2 m = v * age * SPARK_TRAVEL;
				vec2 dir = v * 0.3;
				vec2 p1 = toPip(expA.xy + vec2(m.x - dir.x, dir.y - m.y));
				vec2 p2 = toPip(expA.xy + vec2(m.x + dir.x, -dir.y - m.y));
				vec2 d = p2 - p1;
				float hw = max(1.0, floor(expParams.w + 0.5)) * 0.5;
				vec2 off = abs(d.x) >= abs(d.y) ? vec2(0.0, hw) : vec2(hw, 0.0);
				vec2 p = mix(p1, p2, meshV.x * 0.5 + 0.5) + off * meshV.y;
				gl_Position = vec4(p * ndcScale - 1.0, 0.0, 1.0);
				f_coreColor = vec4(0.9, 0.95, 1.0, (1.0 - pp) * 0.9);
				f_edgeColor = f_coreColor;
				return;
			} else if (ki == 2) {
				if (isLightning) return;
				float baseR = effR * (0.27 + progress * 1.8);
				float oA = (1.0 - ap) * expParams.z;
				vec3 oc = isJuno ? vec3(0.15, 0.8, 0.25) : (isParalyze ? vec3(0.25, 0.35, 0.9) : vec3(0.95, expD.z, 0.05));
				if (li == 0) {
					R = baseR;
					core = vec4(oc, oA);
					edge = vec4(oc * vec3(0.55, 0.4, 0.2), oA * 0.5);
				} else {
					if (!isBigFlash || ap >= 0.75) return;
					float ft = ap / 0.75;
					float inv = 1.0 - ft;
					float fa = min(1.0, inv * inv * inv * 1.2 + inv * 0.12) * expParams.z * 0.6;
					R = effR * (1.8 + ft * 1.5);
					core = vec4(1.0, 1.0, 1.0, fa);
					edge = vec4(0.95, 0.93, 0.88, fa * 0.2);
				}
			} else if (isLightning) {
				if (radius < expParams.y) return;
				float baseR = 16.2 * (0.5 + progress * 2.0);
				float a = (1.0 - progress) * (1.0 - progress);
				if (li == 0) {
					R = baseR * 1.8;
					core = vec4(0.63, 0.665, 0.8, a * 0.5);
					edge = vec4(0.36, 0.38, 0.5, 0.0);
				} else if (li == 1) {
					R = baseR * 0.4;
					core = vec4(1.0, 1.0, 1.0, a * 0.95);
					edge = vec4(0.72, 0.76, 1.0, a * 0.5);
				} else {
					return;
				}
			} else {
				if (radius < expParams.y) return;
				vec3 col = expC.rgb;
				float baseR = effR * (0.27 + progress * 1.8);
				float a = (1.0 - progress) * expB.z;
				float coreA = a;
				float edgeA = a * 0.7;
				if (radius > 150.0) {
					coreA = min(1.0, a * 1.2);
					edgeA = min(1.0, a * 0.95);
				} else if (radius > 80.0) {
					coreA = min(1.0, a * 1.1);
					edgeA = min(1.0, a * 0.85);
				}
				if (li == 0) {
					R = baseR;
					core = vec4(col, coreA);
					edge = vec4(col * vec3(0.4, 0.25, 0.15), edgeA * 0.5);
				} else if (li == 1) {
					R = baseR * 0.5;
					core = vec4(expC.a, expD.x, expD.y, min(1.0, coreA * 1.15));
					edge = vec4(col, coreA * 0.8);
				} else if (li == 2) {
					if (ap >= 0.2) return;
					float ft = ap / 0.2;
					float fa = (1.0 - ft * ft) * 0.95;
					R = baseR * (0.8 + ft * 0.9);
					if (isJuno) {
						core = vec4(0.7, 1.0, 0.75, fa);
						edge = vec4(0.4, 0.85, 0.5, fa * 0.4);
					} else if (isParalyze) {
						core = vec4(0.85, 0.9, 1.0, fa);
						edge = vec4(0.65, 0.75, 1.0, fa * 0.4);
					} else {
						core = vec4(1.0, 1.0, 1.0, fa);
						edge = vec4(1.0, 0.95, 0.7, fa * 0.35);
					}
				} else if (li == 3) {
					if (radius <= 150.0 || ap >= 0.5) return;
					float fa = (1.0 - ap / 0.5) * a * 0.6;
					R = baseR * 0.85;
					core = vec4(1.0, 1.0, 1.0, fa);
					edge = vec4(1.0, 0.95, 0.8, fa * 0.4);
				} else {
					if (!isBigFlash || ap >= 0.75) return;
					float ft = ap / 0.75;
					if (li == 4) {
						float inv = 1.0 - ft;
						float fa = min(1.0, inv * inv * inv * 1.2 + inv * 0.12);
						R = effR * (1.8 + ft * 1.5);
						core = vec4(1.0, 1.0, 1.0, fa * 0.85);
						edge = vec4(1.0, 0.97, 0.92, fa * 0.25);
					} else {
						if (ft >= 0.45) return;
						float cft = ft / 0.45;
						float cfa = (1.0 - cft * cft) * 0.95;
						R = effR * (0.4 + cft * 0.6);
						core = vec4(1.0, 1.0, 1.0, cfa);
						edge = vec4(1.0, 1.0, 0.97, cfa * 0.5);
					}
				}
			}

			vec2 center = toPip(expA.xy) * ndcScale - 1.0;
			vec2 halfSizeNDC = vec2(R * abs(wtp_scale.x)) * ndcScale;
			gl_Position = vec4(center + meshV.xy * halfSizeNDC, 0.0, 1.0);
			f_localCoord = meshV.xy;
			f_coreColor = core;
			f_edgeColor = edge;
		}
	]],
	fragment = [[
		#version 330
		in vec2 f_localCoord;
		in vec4 f_coreColor;
		in vec4 f_edgeColor;
		out vec4 fragColor;

		void main() {
			float dist = length(f_localCoord);
			if (dist > 1.0) discard;
			fragColor = mix(f_coreColor, f_edgeColor, smoothstep(0.0, 1.0, dist));
		}
	]],
}

-- Initialize GL4 icon rendering: use engine $icons atlas, create VBO, shader
-- atlasUVs is keyed by unitDefID for uniform lookup.
local function InitGL4Icons()
	-- Already initialized — skip to avoid leaking GPU resources
	if gl4Icons.enabled then
		return
	end

	if not gl.GetVAO or not gl.GetVBO then
		Spring.Echo("[PIP] GL4 icons: VAO/VBO not available, falling back to legacy")
		return
	end

	if not Spring.GetIconData then
		Spring.Echo("[PIP] GL4 icons: Spring.GetIconData not available, falling back to legacy")
		return
	end

	local defaultIconData = Spring.GetIconData("default")
	if not defaultIconData or not defaultIconData.atlasTexCoords then
		Spring.Echo("[PIP] GL4 icons: Engine icon atlas data not available, falling back to legacy")
		return
	end

	local iconsTexInfo = gl.TextureInfo("$icons")
	if not iconsTexInfo or iconsTexInfo.xsize <= 0 then
		Spring.Echo("[PIP] GL4 icons: $icons texture not available, falling back to legacy")
		return
	end

	local dtc = defaultIconData.atlasTexCoords
	gl4Icons.defaultUV = { dtc.x0, dtc.y1, dtc.x1, dtc.y0 }

	for uDefID, uDef in pairs(UnitDefs) do
		local iconName = uDef.iconType or "default"
		local iconInfo = Spring.GetIconData(iconName)
		if iconInfo and iconInfo.atlasTexCoords then
			local atc = iconInfo.atlasTexCoords
			gl4Icons.atlasUVs[uDefID] = { atc.x0, atc.y1, atc.x1, atc.y0 }
		else
			gl4Icons.atlasUVs[uDefID] = gl4Icons.defaultUV
		end
	end

	gl4Icons.atlas = "$icons"
	--Spring.Echo("[PIP] GL4 icons: Using engine icon atlas ($icons, " .. iconsTexInfo.xsize .. "x" .. iconsTexInfo.ysize .. ")")

	-- Create raw VBO directly (no InstanceVBOTable — avoids per-frame table allocations)
	-- Layout: 12 floats per instance (3 vec4 attributes)
	local useGS = pipUseGeometryShader
	local shader = nil
	if useGS then
		shader = gl.CreateShader(gl4Icons.shaderCode)
		if not shader then
			useGS = false
		end
	end
	if not shader then
		shader = gl.CreateShader(gl4Icons.shaderCodeNoGS)
		useGS = false
	end
	if not shader then
		Spring.Echo("[PIP] GL4 icons: Shader compilation failed: " .. tostring(gl.GetShaderLog()))
		gl4Icons.atlas = nil
		return
	end
	local vboLayout
	if useGS then
		vboLayout = {
			{ id = 0, name = "worldPos_size", size = 4 }, -- worldX, worldZ, sizeScale, isRadar
			{ id = 1, name = "atlasUV", size = 4 }, -- u0, v0, u1, v1
			{ id = 2, name = "colorFlags", size = 4 }, -- r, g, b, wobblePhase
		}
	else
		vboLayout = {
			{ id = 1, name = "worldPos_size", size = 4 },
			{ id = 2, name = "atlasUV", size = 4 },
			{ id = 3, name = "colorFlags", size = 4 },
		}
	end
	local vbo = gl.GetVBO(GL.ARRAY_BUFFER, true)
	if not vbo then
		Spring.Echo("[PIP] GL4 icons: Failed to create VBO")
		gl.DeleteShader(shader)
		gl4Icons.atlas = nil
		return
	end
	vbo:Define(gl4Icons.MAX_INSTANCES, vboLayout)

	-- Pre-allocate instance data array (avoids per-frame GC)
	local instanceData = {}
	for i = 1, gl4Icons.MAX_INSTANCES * gl4Icons.INSTANCE_STEP do
		instanceData[i] = 0
	end
	gl4Icons.instanceData = instanceData
	gl4Icons.vbo = vbo

	-- Create VAO(s)
	if not useGS then
		local quadVBO = gl.GetVBO(GL.ARRAY_BUFFER, false)
		if not quadVBO then
			Spring.Echo("[PIP] GL4 icons: Failed to create NoGS quad VBO")
			gl.DeleteShader(shader)
			vbo:Delete()
			gl4Icons.atlas = nil
			gl4Icons.vbo = nil
			return
		end
		quadVBO:Define(4, { { id = 0, name = "quadPos", size = 2 } })
		quadVBO:Upload({
			-1.0,
			-1.0,
			1.0,
			-1.0,
			-1.0,
			1.0,
			1.0,
			1.0,
		})
		gl4Icons.quadVBO = quadVBO
	end

	local vao = gl.GetVAO()
	if not vao then
		Spring.Echo("[PIP] GL4 icons: Failed to create VAO")
		gl.DeleteShader(shader)
		vbo:Delete()
		if gl4Icons.quadVBO then
			gl4Icons.quadVBO:Delete()
			gl4Icons.quadVBO = nil
		end
		gl4Icons.atlas = nil
		gl4Icons.vbo = nil
		return
	end
	if useGS then
		vao:AttachVertexBuffer(vbo)
	else
		vao:AttachVertexBuffer(gl4Icons.quadVBO)
		vao:AttachInstanceBuffer(vbo)
	end
	gl4Icons.vao = vao

	-- Building VBO/VAO: separate buffer for building+ghost icons.
	-- Buildings rarely change, so this VBO is uploaded much less frequently than the mobile VBO.
	local bldgVbo = gl.GetVBO(GL.ARRAY_BUFFER, true)
	if not bldgVbo then
		Spring.Echo("[PIP] GL4 icons: Failed to create building VBO")
		gl.DeleteShader(shader)
		vao:Delete()
		vbo:Delete()
		gl4Icons.atlas = nil
		gl4Icons.vbo = nil
		gl4Icons.vao = nil
		return
	end
	bldgVbo:Define(gl4Icons.MAX_INSTANCES, vboLayout)
	local bldgVao = gl.GetVAO()
	if not bldgVao then
		Spring.Echo("[PIP] GL4 icons: Failed to create building VAO")
		gl.DeleteShader(shader)
		bldgVbo:Delete()
		vao:Delete()
		vbo:Delete()
		if gl4Icons.quadVBO then
			gl4Icons.quadVBO:Delete()
			gl4Icons.quadVBO = nil
		end
		gl4Icons.atlas = nil
		gl4Icons.vbo = nil
		gl4Icons.vao = nil
		return
	end
	if useGS then
		bldgVao:AttachVertexBuffer(bldgVbo)
	else
		bldgVao:AttachVertexBuffer(gl4Icons.quadVBO)
		bldgVao:AttachInstanceBuffer(bldgVbo)
	end
	gl4Icons.bldgVbo = bldgVbo
	gl4Icons.bldgVao = bldgVao

	-- Pre-allocate building instance data array
	local bldgInstanceData = {}
	for i = 1, gl4Icons.MAX_INSTANCES * gl4Icons.INSTANCE_STEP do
		bldgInstanceData[i] = 0
	end
	gl4Icons.bldgInstanceData = bldgInstanceData

	-- Slow mobile VBO/VAO: separate buffer for ground mobile icons.
	-- Ground units move slowly, so this VBO is updated less frequently than the fast mobile VBO.
	local slowVbo = gl.GetVBO(GL.ARRAY_BUFFER, true)
	if not slowVbo then
		Spring.Echo("[PIP] GL4 icons: Failed to create slow mobile VBO")
		gl.DeleteShader(shader)
		bldgVao:Delete()
		bldgVbo:Delete()
		vao:Delete()
		vbo:Delete()
		gl4Icons.atlas = nil
		gl4Icons.vbo = nil
		gl4Icons.vao = nil
		gl4Icons.bldgVbo = nil
		gl4Icons.bldgVao = nil
		return
	end
	slowVbo:Define(gl4Icons.MAX_INSTANCES, vboLayout)
	local slowVao = gl.GetVAO()
	if not slowVao then
		Spring.Echo("[PIP] GL4 icons: Failed to create slow mobile VAO")
		gl.DeleteShader(shader)
		slowVbo:Delete()
		bldgVao:Delete()
		bldgVbo:Delete()
		vao:Delete()
		vbo:Delete()
		if gl4Icons.quadVBO then
			gl4Icons.quadVBO:Delete()
			gl4Icons.quadVBO = nil
		end
		gl4Icons.atlas = nil
		gl4Icons.vbo = nil
		gl4Icons.vao = nil
		gl4Icons.bldgVbo = nil
		gl4Icons.bldgVao = nil
		return
	end
	if useGS then
		slowVao:AttachVertexBuffer(slowVbo)
	else
		slowVao:AttachVertexBuffer(gl4Icons.quadVBO)
		slowVao:AttachInstanceBuffer(slowVbo)
	end
	gl4Icons.slowVbo = slowVbo
	gl4Icons.slowVao = slowVao

	-- Pre-allocate slow mobile instance data array
	local slowInstanceData = {}
	for i = 1, gl4Icons.MAX_INSTANCES * gl4Icons.INSTANCE_STEP do
		slowInstanceData[i] = 0
	end
	gl4Icons.slowInstanceData = slowInstanceData

	-- Shader was already compiled before layout creation to avoid false-negative probe logic.
	gl4Icons.shader = shader
	gl4Icons.shaderUsesGS = useGS

	-- Cache uniform locations for per-frame updates
	gl4Icons.uniformLocs = {
		wtp_scale = gl.GetUniformLocation(shader, "wtp_scale"),
		wtp_offset = gl.GetUniformLocation(shader, "wtp_offset"),
		ndcScale = gl.GetUniformLocation(shader, "ndcScale"),
		rotSC = gl.GetUniformLocation(shader, "rotSC"),
		rotCenter = gl.GetUniformLocation(shader, "rotCenter"),
		iconBaseSize = gl.GetUniformLocation(shader, "iconBaseSize"),
		gameTime = gl.GetUniformLocation(shader, "gameTime"),
		wallClockTime = gl.GetUniformLocation(shader, "wallClockTime"),
		outlinePass = gl.GetUniformLocation(shader, "outlinePass"),
		healthDarkenMax = gl.GetUniformLocation(shader, "healthDarkenMax"),
	}

	gl4Icons.enabled = true
	--Spring.Echo("[PIP] GL4 instanced icon rendering enabled (" .. atlasSize .. "x" .. atlasSize .. " atlas)")
end

-- Cleanup GL4 icon resources
local function DestroyGL4Icons()
	if gl4Icons.shader then
		gl.DeleteShader(gl4Icons.shader)
		gl4Icons.shader = nil
	end
	-- Delete per-def unitpic display lists (borders + textured pic)
	for uDefID, geometry in pairs(gl4Icons.unitpicGeometry) do
		if geometry[8] then
			gl.DeleteList(geometry[8])
		end
		if geometry[9] then
			gl.DeleteList(geometry[9])
		end
		if geometry[10] then
			gl.DeleteList(geometry[10])
		end
		if geometry[11] then
			gl.DeleteList(geometry[11])
		end
		gl4Icons.unitpicGeometry[uDefID] = nil
	end
	if gl4Icons.bldgVao then
		gl4Icons.bldgVao:Delete()
		gl4Icons.bldgVao = nil
	end
	if gl4Icons.bldgVbo then
		gl4Icons.bldgVbo:Delete()
		gl4Icons.bldgVbo = nil
	end
	if gl4Icons.slowVao then
		gl4Icons.slowVao:Delete()
		gl4Icons.slowVao = nil
	end
	if gl4Icons.slowVbo then
		gl4Icons.slowVbo:Delete()
		gl4Icons.slowVbo = nil
	end
	if gl4Icons.quadVBO then
		gl4Icons.quadVBO:Delete()
		gl4Icons.quadVBO = nil
	end
	if gl4Icons.vao then
		gl4Icons.vao:Delete()
		gl4Icons.vao = nil
	end
	if gl4Icons.vbo then
		gl4Icons.vbo:Delete()
		gl4Icons.vbo = nil
	end
	if gl4Icons.atlas then
		gl4Icons.atlas = nil
	end
	gl4Icons.enabled = false
	gl4Icons._vboValid = false
	gl4Icons._vboUsedElements = 0
	gl4Icons._bldgVboValid = false
	gl4Icons._bldgVboUsedElements = 0
	gl4Icons._slowVboValid = false
	gl4Icons._slowVboUsedElements = 0
end

----------------------------------------------------------------------------------------------------
-- GL4 Primitive Init / Destroy / Helpers
----------------------------------------------------------------------------------------------------

local function CreateLineVBOSet(maxVertices)
	local vboLayout = {
		{ id = 0, name = "worldPos", size = 2 }, -- worldX, worldZ
		{ id = 1, name = "vertColor", size = 4 }, -- r, g, b, a
	}
	local vbo = gl.GetVBO(GL.ARRAY_BUFFER, true)
	if not vbo then
		return nil, nil, nil
	end
	vbo:Define(maxVertices, vboLayout)
	local vao = gl.GetVAO()
	if not vao then
		vbo:Delete()
		return nil, nil, nil
	end
	vao:AttachVertexBuffer(vbo)
	local data = {}
	for i = 1, maxVertices * gl4Prim.LINE_STEP do
		data[i] = 0
	end
	return vbo, vao, data
end

local function InitGL4Primitives()
	if not gl.GetVAO or not gl.GetVBO then
		return
	end
	local useGS = pipUseGeometryShader
	local cShader, qShader
	if useGS then
		cShader = gl.CreateShader(gl4Prim.circleShaderCode)
		qShader = gl.CreateShader(gl4Prim.quadShaderCode)
		if not cShader or not qShader then
			if cShader then
				gl.DeleteShader(cShader)
			end
			if qShader then
				gl.DeleteShader(qShader)
			end
			cShader, qShader = nil, nil
			useGS = false
		end
	end
	if not cShader or not qShader then
		cShader = gl.CreateShader(gl4Prim.circleShaderCodeNoGS)
		qShader = gl.CreateShader(gl4Prim.quadShaderCodeNoGS)
		if not cShader or not qShader then
			if cShader then
				gl.DeleteShader(cShader)
			end
			if qShader then
				gl.DeleteShader(qShader)
			end
			Spring.Echo("[PIP] GL4 primitive shader fallback failed: " .. tostring(gl.GetShaderLog()))
			return
		end
		useGS = false
	end

	if not useGS then
		local quadVBO = gl.GetVBO(GL.ARRAY_BUFFER, false)
		if not quadVBO then
			gl.DeleteShader(qShader)
			gl.DeleteShader(cShader)
			return
		end
		quadVBO:Define(4, { { id = 0, name = "quadPos", size = 2 } })
		quadVBO:Upload({
			-1.0,
			-1.0,
			1.0,
			-1.0,
			-1.0,
			1.0,
			1.0,
			1.0,
		})
		gl4Prim.quadVBO = quadVBO
	end

	-- Circle VBO/VAO
	local circleLayout
	if useGS then
		circleLayout = {
			{ id = 0, name = "posRadius", size = 4 },
			{ id = 1, name = "coreColor", size = 4 },
			{ id = 2, name = "edgeColor", size = 4 },
		}
	else
		circleLayout = {
			{ id = 1, name = "posRadius", size = 4 },
			{ id = 2, name = "coreColor", size = 4 },
			{ id = 3, name = "edgeColor", size = 4 },
		}
	end
	local cVbo = gl.GetVBO(GL.ARRAY_BUFFER, true)
	if not cVbo then
		gl.DeleteShader(qShader)
		gl.DeleteShader(cShader)
		return
	end
	cVbo:Define(gl4Prim.CIRCLE_MAX, circleLayout)
	local cVao = gl.GetVAO()
	if not cVao then
		cVbo:Delete()
		gl.DeleteShader(qShader)
		gl.DeleteShader(cShader)
		return
	end
	if useGS then
		cVao:AttachVertexBuffer(cVbo)
	else
		cVao:AttachVertexBuffer(gl4Prim.quadVBO)
		cVao:AttachInstanceBuffer(cVbo)
	end
	local cData = {}
	for i = 1, gl4Prim.CIRCLE_MAX * gl4Prim.CIRCLE_STEP do
		cData[i] = 0
	end
	gl4Prim.circles.vbo = cVbo
	gl4Prim.circles.vao = cVao
	gl4Prim.circles.data = cData

	-- Quad VBO/VAO
	local quadLayout
	if useGS then
		quadLayout = {
			{ id = 0, name = "posSizeIn", size = 4 },
			{ id = 1, name = "colorIn", size = 4 },
			{ id = 2, name = "angleFlags", size = 4 },
			{ id = 3, name = "uvRectIn", size = 4 },
		}
	else
		quadLayout = {
			{ id = 1, name = "posSizeIn", size = 4 },
			{ id = 2, name = "colorIn", size = 4 },
			{ id = 3, name = "angleFlags", size = 4 },
			{ id = 4, name = "uvRectIn", size = 4 },
		}
	end
	local qVbo = gl.GetVBO(GL.ARRAY_BUFFER, true)
	if not qVbo then
		cVao:Delete()
		cVbo:Delete()
		gl.DeleteShader(qShader)
		gl.DeleteShader(cShader)
		return
	end
	qVbo:Define(gl4Prim.QUAD_MAX, quadLayout)
	local qVao = gl.GetVAO()
	if not qVao then
		qVbo:Delete()
		cVao:Delete()
		cVbo:Delete()
		gl.DeleteShader(qShader)
		gl.DeleteShader(cShader)
		return
	end
	if useGS then
		qVao:AttachVertexBuffer(qVbo)
	else
		qVao:AttachVertexBuffer(gl4Prim.quadVBO)
		qVao:AttachInstanceBuffer(qVbo)
	end
	local qData = {}
	for i = 1, gl4Prim.QUAD_MAX * gl4Prim.QUAD_STEP do
		qData[i] = 0
	end
	gl4Prim.quads.vbo = qVbo
	gl4Prim.quads.vao = qVao
	gl4Prim.quads.data = qData

	-- Line VBOs (3 categories share same shader)
	local glVbo, glVao, glData = CreateLineVBOSet(gl4Prim.LINE_MAX)
	if not glVbo then
		qVao:Delete()
		qVbo:Delete()
		cVao:Delete()
		cVbo:Delete()
		gl.DeleteShader(qShader)
		gl.DeleteShader(cShader)
		return
	end
	gl4Prim.glowLines.vbo, gl4Prim.glowLines.vao, gl4Prim.glowLines.data = glVbo, glVao, glData

	local clVbo, clVao, clData = CreateLineVBOSet(gl4Prim.LINE_MAX)
	if not clVbo then
		glVao:Delete()
		glVbo:Delete()
		qVao:Delete()
		qVbo:Delete()
		cVao:Delete()
		cVbo:Delete()
		gl.DeleteShader(qShader)
		gl.DeleteShader(cShader)
		return
	end
	gl4Prim.coreLines.vbo, gl4Prim.coreLines.vao, gl4Prim.coreLines.data = clVbo, clVao, clData

	local nlVbo, nlVao, nlData = CreateLineVBOSet(gl4Prim.LINE_MAX)
	if not nlVbo then
		clVao:Delete()
		clVbo:Delete()
		glVao:Delete()
		glVbo:Delete()
		qVao:Delete()
		qVbo:Delete()
		cVao:Delete()
		cVbo:Delete()
		gl.DeleteShader(qShader)
		gl.DeleteShader(cShader)
		return
	end
	gl4Prim.normLines.vbo, gl4Prim.normLines.vao, gl4Prim.normLines.data = nlVbo, nlVao, nlData

	-- Persistent map drawing VBO. Failure only disables the optimized map-line path.
	local mlVbo, mlVao, mlData = CreateLineVBOSet(gl4Prim.MAP_LINE_MAX * 2)
	if mlVbo then
		gl4Prim.mapLines.vbo, gl4Prim.mapLines.vao, gl4Prim.mapLines.data = mlVbo, mlVao, mlData
	end

	-- Shader variants were compiled up-front via real GS-attempt/fallback logic.
	gl4Prim.circles.shader = cShader

	gl4Prim.quads.shader = qShader

	local lShader = gl.CreateShader(gl4Prim.lineShaderCode)
	if not lShader then
		Spring.Echo("[PIP] GL4 line shader failed: " .. tostring(gl.GetShaderLog()))
		gl.DeleteShader(qShader)
		gl.DeleteShader(cShader)
		if mlVao then
			mlVao:Delete()
			mlVbo:Delete()
			gl4Prim.mapLines.vao, gl4Prim.mapLines.vbo, gl4Prim.mapLines.data = nil, nil, nil
		end
		nlVao:Delete()
		nlVbo:Delete()
		clVao:Delete()
		clVbo:Delete()
		glVao:Delete()
		glVbo:Delete()
		qVao:Delete()
		qVbo:Delete()
		cVao:Delete()
		cVbo:Delete()
		return
	end
	gl4Prim.lineShader = lShader

	-- Cache uniform locations
	local function cacheUniforms(shader)
		return {
			wtp_scale = gl.GetUniformLocation(shader, "wtp_scale"),
			wtp_offset = gl.GetUniformLocation(shader, "wtp_offset"),
			ndcScale = gl.GetUniformLocation(shader, "ndcScale"),
			rotSC = gl.GetUniformLocation(shader, "rotSC"),
			rotCenter = gl.GetUniformLocation(shader, "rotCenter"),
		}
	end
	gl4Prim.circles.uniformLocs = cacheUniforms(cShader)
	gl4Prim.quads.uniformLocs = cacheUniforms(qShader)
	gl4Prim.lineUniformLocs = cacheUniforms(lShader)
	gl4Prim.lineUniformLocs.colorMul = gl.GetUniformLocation(lShader, "colorMul")
	gl4Prim.lineUniformLocs.mapLineFade = gl.GetUniformLocation(lShader, "mapLineFade")
	gl4Prim.useGeometryShader = useGS

	local nano = gl4Prim.nanoStreams
	local nanoShader = gl.CreateShader(nano.shaderCode)
	if nanoShader then
		local nanoQuadVbo = gl4Prim.quadVBO
		if not nanoQuadVbo then
			nanoQuadVbo = gl.GetVBO(GL.ARRAY_BUFFER, false)
			if nanoQuadVbo then
				nanoQuadVbo:Define(4, { { id = 0, name = "quadPos", size = 2 } })
				nanoQuadVbo:Upload({ -1, -1, 1, -1, -1, 1, 1, 1 })
				gl4Prim.quadVBO = nanoQuadVbo
			end
		end
		local nanoVbo = nanoQuadVbo and gl.GetVBO(GL.ARRAY_BUFFER, true)
		local nanoVao = nanoVbo and gl.GetVAO()
		if nanoVao then
			nanoVbo:Define(config.nanoStreamDrawLimit, {
				{ id = 1, name = "endpoints", size = 4 },
				{ id = 2, name = "colorUsage", size = 4 },
			})
			nanoVao:AttachVertexBuffer(nanoQuadVbo)
			nanoVao:AttachInstanceBuffer(nanoVbo)
			local nanoData = {}
			for i = 1, config.nanoStreamDrawLimit * nano.INSTANCE_STEP do
				nanoData[i] = 0
			end
			nano.shader = nanoShader
			nano.vbo = nanoVbo
			nano.vao = nanoVao
			nano.data = nanoData
			nano.uniformLocs = {
				wtp_scale = gl.GetUniformLocation(nanoShader, "wtp_scale"),
				wtp_offset = gl.GetUniformLocation(nanoShader, "wtp_offset"),
				ndcScale = gl.GetUniformLocation(nanoShader, "ndcScale"),
				rotSC = gl.GetUniformLocation(nanoShader, "rotSC"),
				rotCenter = gl.GetUniformLocation(nanoShader, "rotCenter"),
				gameTime = gl.GetUniformLocation(nanoShader, "gameTime"),
				uiScale = gl.GetUniformLocation(nanoShader, "uiScale"),
				cameraZoom = gl.GetUniformLocation(nanoShader, "cameraZoom"),
			}
			nano.enabled = true
		else
			if nanoVao then
				nanoVao:Delete()
			end
			if nanoVbo then
				nanoVbo:Delete()
			end
			gl.DeleteShader(nanoShader)
		end
	end

	gl4Prim.InitEffectBatches()

	gl4Prim.enabled = true
	--Spring.Echo("[PIP] GL4 primitive rendering enabled (circles, quads, lines)")
end

local function DestroyGL4Primitives()
	gl4Prim.DestroyEffectBatches()
	local nano = gl4Prim.nanoStreams
	if nano.shader then
		gl.DeleteShader(nano.shader)
		nano.shader = nil
	end
	if nano.vao then
		nano.vao:Delete()
		nano.vao = nil
	end
	if nano.vbo then
		nano.vbo:Delete()
		nano.vbo = nil
	end
	nano.enabled = false
	if gl4Prim.circles.shader then
		gl.DeleteShader(gl4Prim.circles.shader)
		gl4Prim.circles.shader = nil
	end
	if gl4Prim.quads.shader then
		gl.DeleteShader(gl4Prim.quads.shader)
		gl4Prim.quads.shader = nil
	end
	if gl4Prim.lineShader then
		gl.DeleteShader(gl4Prim.lineShader)
		gl4Prim.lineShader = nil
	end
	if gl4Prim.quadVBO then
		gl4Prim.quadVBO:Delete()
		gl4Prim.quadVBO = nil
	end

	for _, sub in ipairs({
		gl4Prim.circles,
		gl4Prim.quads,
		gl4Prim.glowLines,
		gl4Prim.coreLines,
		gl4Prim.normLines,
		gl4Prim.mapLines,
	}) do
		if sub.vao then
			sub.vao:Delete()
			sub.vao = nil
		end
		if sub.vbo then
			sub.vbo:Delete()
			sub.vbo = nil
		end
	end
	gl4Prim.enabled = false
end

-- Reset per-frame counters
local function GL4ResetPrimCounts()
	gl4Prim.circles.count = 0
	gl4Prim.quads.count = 0
	gl4Prim.glowLines.count = 0
	gl4Prim.coreLines.count = 0
	gl4Prim.normLines.count = 0
	gl4Prim.segments.count = 0
end

-- Helper: add a gradient circle (explosion, plasma, etc.)
local function GL4AddCircle(
	worldX,
	worldZ,
	radius,
	alpha,
	coreR,
	coreG,
	coreB,
	edgeR,
	edgeG,
	edgeB,
	edgeAlpha,
	blendMode
)
	local c = gl4Prim.circles
	if c.count >= gl4Prim.CIRCLE_MAX then
		return
	end
	local off = c.count * gl4Prim.CIRCLE_STEP
	local d = c.data
	d[off + 1] = worldX
	d[off + 2] = worldZ
	d[off + 3] = radius
	d[off + 4] = alpha or 1
	d[off + 5] = coreR
	d[off + 6] = coreG
	d[off + 7] = coreB
	d[off + 8] = edgeAlpha or 0
	d[off + 9] = edgeR
	d[off + 10] = edgeG
	d[off + 11] = edgeB
	d[off + 12] = blendMode or 0
	c.count = c.count + 1
end

-- Helper: add an oriented, atlas-textured quad (missile, blaster, and solid-color effects)
local function GL4AddQuad(worldX, worldZ, halfW, halfH, angleDeg, r, g, b, a, sprite)
	local q = gl4Prim.quads
	if q.count >= gl4Prim.QUAD_MAX then
		return
	end
	local off = q.count * gl4Prim.QUAD_STEP
	local d = q.data
	local uv = sprite or gl4Prim.quadAtlasSprites.solid
	d[off + 1] = worldX
	d[off + 2] = worldZ
	d[off + 3] = halfW
	d[off + 4] = halfH
	d[off + 5] = r
	d[off + 6] = g
	d[off + 7] = b
	d[off + 8] = a or 1
	d[off + 9] = angleDeg or 0
	d[off + 10] = 0
	d[off + 11] = 0
	d[off + 12] = 0
	d[off + 13] = uv[1]
	d[off + 14] = uv[2]
	d[off + 15] = uv[3]
	d[off + 16] = uv[4]
	q.count = q.count + 1
end

-- Helper: add a line vertex pair to a specific line category
local function GL4AddLineToCategory(cat, x1, z1, x2, z2, r, g, b, a, r2, g2, b2, a2)
	if cat.count + 2 > gl4Prim.LINE_MAX then
		return
	end
	local off = cat.count * gl4Prim.LINE_STEP
	local d = cat.data
	-- First vertex
	d[off + 1] = x1
	d[off + 2] = z1
	d[off + 3] = r
	d[off + 4] = g
	d[off + 5] = b
	d[off + 6] = a or 1
	-- Second vertex
	d[off + 7] = x2
	d[off + 8] = z2
	d[off + 9] = r2 or r
	d[off + 10] = g2 or g
	d[off + 11] = b2 or b
	d[off + 12] = a2 or a or 1
	cat.count = cat.count + 2
end

local function GL4AddGlowLine(x1, z1, x2, z2, r, g, b, a, r2, g2, b2, a2)
	GL4AddLineToCategory(gl4Prim.glowLines, x1, z1, x2, z2, r, g, b, a, r2, g2, b2, a2)
end
local function GL4AddCoreLine(x1, z1, x2, z2, r, g, b, a, r2, g2, b2, a2)
	GL4AddLineToCategory(gl4Prim.coreLines, x1, z1, x2, z2, r, g, b, a, r2, g2, b2, a2)
end
-- Order lines, up to a few thousand per redraw: one color, and no call in between
local function GL4AddNormLine(x1, z1, x2, z2, r, g, b, a)
	local lines = gl4Prim.normLines
	local n = lines.count
	if n + 2 > gl4Prim.LINE_MAX then
		return
	end
	local off = n * gl4Prim.LINE_STEP
	local d = lines.data
	d[off + 1], d[off + 2], d[off + 3], d[off + 4], d[off + 5], d[off + 6] = x1, z1, r, g, b, a
	d[off + 7], d[off + 8], d[off + 9], d[off + 10], d[off + 11], d[off + 12] = x2, z2, r, g, b, a
	lines.count = n + 2
end

function gl4Prim.CommandLineWidth()
	return math.max(1, config.commandLineWidth * render.widgetScale) * (render.contentScale or 1)
end

-- Width of a thin overlay line: as given at 1080p, growing slower than the resolution
function gl4Prim.OverlayLineWidth(width)
	return width * math.max(1, math.sqrt(render.widgetScale / 0.54))
end

-- Helper: add a line segment with its own pixel width (beams, trails); drawn by FlushSegments
local function GL4AddSegment(x1, z1, x2, z2, r, g, b, a1, a2, width)
	local s = gl4Prim.segments ---@type PipSegmentBatch
	local n = s.count
	if n >= s.MAX then
		return
	end
	local off = n * 12
	local d = s.data
	d[off + 1] = x1
	d[off + 2] = z1
	d[off + 3] = x2
	d[off + 4] = z2
	d[off + 5] = r
	d[off + 6] = g
	d[off + 7] = b
	d[off + 8] = a1
	d[off + 9] = a2
	d[off + 10] = width
	d[off + 11] = 0
	d[off + 12] = 0
	s.count = n + 1
end

-- Set shared uniforms on a shader
local function GL4SetPrimUniforms(shader, ulocs)
	gl.UseShader(shader)
	gl.UniformFloat(ulocs.wtp_scale, wtp.scaleX, wtp.scaleZ)
	gl.UniformFloat(ulocs.wtp_offset, wtp.offsetX, wtp.offsetZ)
	local fboW = render.dim.r - render.dim.l
	local fboH = render.dim.t - render.dim.b
	gl.UniformFloat(ulocs.ndcScale, 2.0 / fboW, 2.0 / fboH)
	local rot = render.minimapRotation or 0
	gl.UniformFloat(ulocs.rotSC, math.sin(rot), math.cos(rot))
	gl.UniformFloat(ulocs.rotCenter, fboW * 0.5, fboH * 0.5)
	if ulocs.colorMul and ulocs.colorMul >= 0 then
		gl.UniformFloat(ulocs.colorMul, 1, 1, 1, 1)
	end
	if ulocs.mapLineFade and ulocs.mapLineFade >= 0 then
		gl.UniformFloat(ulocs.mapLineFade, 0, 0, 0)
	end
end

-- Draw all collected circles, quads, and effect lines (called after PopMatrix in DrawUnitsAndFeatures)
local function GL4FlushEffects()
	if not gl4Prim.enabled then
		return
	end

	gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)

	-- Circles
	if gl4Prim.circles.count > 0 then
		local c = gl4Prim.circles
		c.vbo:Upload(c.data, nil, 0, 1, c.count * gl4Prim.CIRCLE_STEP)
		GL4SetPrimUniforms(c.shader, c.uniformLocs)
		if gl4Prim.useGeometryShader then
			c.vao:DrawArrays(GL.POINTS, c.count)
		else
			c.vao:DrawArrays(GL.TRIANGLE_STRIP, 4, 0, c.count)
		end
		gl.UseShader(0)
	end

	-- Explosions (same place in the order as their circles used to be)
	local ex = gl4Prim.explosions ---@type PipExplosionBatches
	local exRing = ex.pendingRing
	if exRing then
		ex.Draw(exRing, ex.MAIN_FIRST, ex.MAIN_COUNT, ex.pendingFrame, ex.pendingMinRadius, 0)
	end

	-- Quads
	if gl4Prim.quads.count > 0 then
		local q = gl4Prim.quads
		q.vbo:Upload(q.data, nil, 0, 1, q.count * gl4Prim.QUAD_STEP)
		glFunc.Texture(0, gl4Prim.quadAtlasTexture)
		GL4SetPrimUniforms(q.shader, q.uniformLocs)
		if gl4Prim.useGeometryShader then
			q.vao:DrawArrays(GL.POINTS, q.count)
		else
			q.vao:DrawArrays(GL.TRIANGLE_STRIP, 4, 0, q.count)
		end
		gl.UseShader(0)
		glFunc.Texture(0, false)
	end

	-- Lines (3 width categories, same shader)
	local resScale = render.contentScale or 1
	local zoomScale = math.max(0.5, cameraState.zoom / 70)
	local glowWidth = math.max(2, 5 * zoomScale) * resScale
	local coreWidth = math.max(1, 2 * zoomScale) * resScale
	local normWidth = gl4Prim.CommandLineWidth()

	local anyLines = gl4Prim.glowLines.count > 0 or gl4Prim.coreLines.count > 0 or gl4Prim.normLines.count > 0
	if anyLines then
		GL4SetPrimUniforms(gl4Prim.lineShader, gl4Prim.lineUniformLocs)

		if gl4Prim.glowLines.count > 0 then
			local ln = gl4Prim.glowLines
			ln.vbo:Upload(ln.data, nil, 0, 1, ln.count * gl4Prim.LINE_STEP)
			glFunc.LineWidth(glowWidth)
			ln.vao:DrawArrays(GL.LINES, ln.count)
		end
		if gl4Prim.coreLines.count > 0 then
			local ln = gl4Prim.coreLines
			ln.vbo:Upload(ln.data, nil, 0, 1, ln.count * gl4Prim.LINE_STEP)
			glFunc.LineWidth(coreWidth)
			ln.vao:DrawArrays(GL.LINES, ln.count)
		end
		if gl4Prim.normLines.count > 0 then
			local ln = gl4Prim.normLines
			ln.vbo:Upload(ln.data, nil, 0, 1, ln.count * gl4Prim.LINE_STEP)
			glFunc.LineWidth(normWidth)
			ln.vao:DrawArrays(GL.LINES, ln.count)
		end

		glFunc.LineWidth(1 * resScale)
		gl.UseShader(0)
	end

	-- Lightning sparks (thin lines, drawn last like the line pass they replace)
	if exRing then
		if ex.pendingSparks then
			ex.Draw(exRing, ex.SPARK_FIRST, ex.SPARK_COUNT, ex.pendingFrame, ex.pendingMinRadius, 0)
		end
		ex.pendingRing = nil
	end
end

-- Draw the collected segments at the point where the immediate-mode lines used to be drawn,
-- keeping the blend state the caller has set
function gl4Prim.FlushSegments()
	local s = gl4Prim.segments ---@type PipSegmentBatch
	if s.count == 0 then
		return
	end
	local vbo, vao = s.vbo, s.vao
	if s.enabled and vbo and vao then
		vbo:Upload(s.data, nil, 0, 1, s.count * s.STEP)
		GL4SetPrimUniforms(s.shader, s.uniformLocs)
		vao:DrawArrays(GL.TRIANGLE_STRIP, 4, 0, s.count)
		gl.UseShader(0)
	end
	s.count = 0
end

-- Explosions ---------------------------------------------------------------------------------------

-- Write one explosion's 16 floats at data[off + 1 .. off + 16] (everything that does not
-- change with age; the shader derives the rest). Returns its lifetime in seconds.
function gl4Prim.explosions.Pack(e, d, off)
	local radius = e.radius
	local isLightning = e.isLightning
	local lifetime = 0.4 + radius / 200
	if isLightning then
		lifetime = 0.25
	elseif radius > 150 then
		lifetime = math.min(1.5, lifetime * 2) -- nukes linger
	elseif radius > 80 then
		lifetime = math.min(1.0, lifetime * 1.5)
	else
		lifetime = math.min(0.8, lifetime)
	end
	-- big explosions are drawn 25% smaller; unit deaths are 33% larger and last 40% longer
	local effRadius = radius > 80 and radius * 0.75 or radius
	if e.isUnitExplosion then
		lifetime = lifetime * 1.4
		effRadius = effRadius * 1.33
	end

	local flags = 0
	local r, g, b, cr, cg, cb, overlayG
	local seed = e.randomSeed
	if isLightning then
		flags = 1
		-- colours are fixed in the shader; r carries the spark pattern
		r, g, b, cr, cg, cb, overlayG = seed, 0, 0, 0, 0, 0, 0.4
	else
		-- per-explosion tint variation (computed here: float sin of these large arguments is imprecise)
		local s1 = math.sin(seed * 12.9898)
		overlayG = 0.4 + s1 * 0.08
		if e.isJuno then
			flags = 2
			r, g, b = 0.3, 0.75, 0.35
			cr, cg, cb = 0.6, 1, 0.65
		elseif e.isParalyze then
			flags = 4
			r, g, b = 0.5, 0.6, 0.85
			cr, cg, cb = 0.8, 0.9, 1
		else
			local rVar = s1 * 0.06
			local gVar = math.sin(seed * 78.233) * 0.08
			local bVar = math.sin(seed * 43.758) * 0.03
			if radius > 150 then
				r, g, b = 0.9 + rVar, 0.55 + gVar, 0.15 + bVar
				cr, cg, cb = 1, 0.95, 0.7
			elseif radius > 80 then
				r, g, b = 0.92 + rVar, 0.5 + gVar, 0.1 + bVar
				cr, cg, cb = 1, 0.88 + gVar * 0.5, 0.4 + bVar
			else
				local sizeRatio = radius / 200
				r, g, b = 0.92 + rVar, 0.55 - sizeRatio * 0.15 + gVar, 0.05 + bVar
				cr, cg, cb = 1, 0.92 - sizeRatio * 0.25 + gVar * 0.5, 0.2 + bVar
			end
		end
		if e.isBigFlash then
			flags = flags + 8
		end
	end

	d[off + 1] = e.x
	d[off + 2] = e.z
	d[off + 3] = e.startFrame
	d[off + 4] = lifetime
	d[off + 5] = radius
	d[off + 6] = effRadius
	d[off + 7] = e.dimFactor or 1
	d[off + 8] = flags
	d[off + 9] = r
	d[off + 10] = g
	d[off + 11] = b
	d[off + 12] = cr
	d[off + 13] = cg
	d[off + 14] = cb
	d[off + 15] = overlayG
	d[off + 16] = 0
	e.gpuLifetime = lifetime
	return lifetime
end

---@param vbo VBO
---@param vao VAO
---@return PipExplosionRing
function gl4Prim.explosions.NewRing(vbo, vao)
	local wheel, wheelLightning = {}, {}
	for b = 0, gl4Prim.explosions.WHEEL - 1 do
		wheel[b], wheelLightning[b] = {}, 0
	end
	return {
		vbo = vbo,
		vao = vao,
		data = {}, -- CPU copy of the instance data, 16 floats per slot
		owner = {}, -- hist ring: [slot] = the replayed explosion entry in it
		expiry = {}, -- live ring: [slot] = first game frame its explosion is gone
		used = 0, -- slots ever written (the draw range without base instances)
		head = 0, -- next slot to write
		tail = 0, -- oldest slot that may still be drawn
		liveCount = 0, -- slots from tail up to head
		dirtyFirst = 0,
		dirtyCount = 0,
		-- live ring: alive counts per radius for the size cap, expired through a frame wheel
		wheel = wheel,
		wheelLightning = wheelLightning,
		counts = {},
		radii = {},
		radiiDirty = false,
		alive = 0,
		lightning = 0,
		lastFrame = nil,
		losKey = false,
	}
end

-- Take the next slot (overwriting the oldest one when the ring is full) and mark it dirty
---@param ring PipExplosionRing
---@return number
function gl4Prim.explosions.TakeSlot(ring)
	local cap = gl4Prim.explosions.CAPACITY
	local slot = ring.head
	ring.head = (slot + 1) % cap
	if ring.used < cap then
		ring.used = ring.used + 1
	end
	if ring.liveCount == cap then
		ring.tail = ring.head
	else
		ring.liveCount = ring.liveCount + 1
	end
	if ring.dirtyCount == 0 then
		ring.dirtyFirst = slot
	end
	ring.dirtyCount = ring.dirtyCount + 1
	return slot
end

-- A live explosion (VisibleExplosion): written once, then animated by the shader
function gl4Prim.explosions.AddLive(e)
	local ex = gl4Prim.explosions ---@type PipExplosionBatches
	local ring = ex.live
	if not ring then
		return
	end
	local slot = ex.TakeSlot(ring)
	local lifetime = ex.Pack(e, ring.data, slot * ex.STEP)
	local expireFrame = e.startFrame + math.floor(lifetime * 30) + 1
	ring.expiry[slot] = expireFrame

	local b = expireFrame % ex.WHEEL
	local bucket = ring.wheel[b]
	local radius = e.radius
	bucket[#bucket + 1] = radius
	local counts = ring.counts
	local c = counts[radius]
	if not c then
		c = 0
		ring.radiiDirty = true
	end
	counts[radius] = c + 1
	ring.alive = ring.alive + 1
	if e.isLightning then
		ring.lightning = ring.lightning + 1
		ring.wheelLightning[b] = ring.wheelLightning[b] + 1
	end
end

-- Expire live explosions up to `frame`: alive counts and the old end of the draw range
---@param ring PipExplosionRing
---@param frame number
function gl4Prim.explosions.Advance(ring, frame)
	local ex = gl4Prim.explosions ---@type PipExplosionBatches
	local last = ring.lastFrame
	ring.lastFrame = frame
	if not last or frame <= last then
		return
	end
	local counts, wheel, wheelLightning = ring.counts, ring.wheel, ring.wheelLightning
	if frame - last >= ex.WHEEL then
		-- longer than any lifetime: everything logged so far is gone
		for _, bucket in pairs(wheel) do
			for i = #bucket, 1, -1 do
				bucket[i] = nil
			end
		end
		for k in pairs(wheelLightning) do
			wheelLightning[k] = 0
		end
		for r in pairs(counts) do
			counts[r] = 0
		end
		ring.alive, ring.lightning = 0, 0
	else
		local wheelSize = ex.WHEEL
		for f = last + 1, frame do
			local b = f % wheelSize
			local bucket = wheel[b]
			local n = #bucket
			for i = n, 1, -1 do
				local r = bucket[i]
				counts[r] = counts[r] - 1
				bucket[i] = nil
			end
			ring.alive = ring.alive - n
			ring.lightning = ring.lightning - wheelLightning[b]
			wheelLightning[b] = 0
		end
	end
	local cap, expiry = ex.CAPACITY, ring.expiry
	local tail, count = ring.tail, ring.liveCount
	while count > 0 and expiry[tail] <= frame do
		tail = (tail + 1) % cap
		count = count - 1
	end
	ring.tail, ring.liveCount = tail, count
end

-- Hide every explosion in the ring (their data is marked dead, as the fallback draw covers all slots)
---@param ring PipExplosionRing
function gl4Prim.explosions.Clear(ring)
	local step, d = gl4Prim.explosions.STEP, ring.data
	for slot = 0, ring.used - 1 do
		d[slot * step + 4] = -1 -- lifetime: never alive
	end
	ring.tail, ring.liveCount = ring.head, 0
	ring.dirtyFirst, ring.dirtyCount = 0, ring.used
end

-- The LOS view filter is applied when an explosion happens; when it becomes stricter, drop
-- the ones logged before it
---@param ring PipExplosionRing
function gl4Prim.explosions.CheckLosView(ring)
	local key = state.losViewEnabled and state.losViewAllyTeam or false
	if key ~= ring.losKey then
		ring.losKey = key
		if key then
			gl4Prim.explosions.Clear(ring)
		end
	end
end

-- Size cap: the radius of the maxCount-th largest alive explosion (0 = draw all)
---@param counts table<number, integer> alive explosions per radius
---@param radii number[] the radii in counts, largest first
---@param alive integer
---@param maxCount integer
---@return number
function gl4Prim.explosions.Threshold(counts, radii, alive, maxCount)
	if alive <= maxCount then
		return 0
	end
	local acc = 0
	for i = 1, #radii do
		local r = radii[i]
		acc = acc + counts[r]
		if acc >= maxCount then
			return r
		end
	end
	return 0
end

-- Replayed explosions (rewind): each listed entry keeps its slot while it stays listed. An
-- entry that leaves the list while it could still show (visibility filter) is hidden; a jump
-- back in time restarts the ring. Also counts the alive entries for the size cap.
---@param list table[] the replayed explosion entries (miscState.hist.explosions)
---@param frame number the viewed frame
function gl4Prim.explosions.SyncHist(list, frame)
	local ex = gl4Prim.explosions ---@type PipExplosionBatches
	local ring = ex.hist
	if not ring then
		return
	end
	local step, cap = ex.STEP, ex.CAPACITY
	local owner, d = ring.owner, ring.data
	if not ring.lastFrame or frame < ring.lastFrame then
		for slot, e in pairs(owner) do
			e.gpuSlot = nil
			owner[slot] = nil
		end
		ring.used, ring.head, ring.tail, ring.liveCount, ring.dirtyCount = 0, 0, 0, 0, 0
	end
	ring.lastFrame = frame
	local stamp = (ring.stamp or 0) + 1
	ring.stamp = stamp
	local counts, radii = ex.histCounts, ex.histRadii
	for r in pairs(counts) do
		counts[r] = nil
	end
	local nRadii, alive, overlay, lightning = 0, 0, 0, 0
	for i, e in ipairs(list) do
		if i > cap then
			break
		end
		local slot = e.gpuSlot
		if not slot or owner[slot] ~= e then
			slot = ex.TakeSlot(ring)
			local previous = owner[slot]
			if previous then
				previous.gpuSlot = nil
			end
			owner[slot] = e
			e.gpuSlot = slot
			ex.Pack(e, d, slot * step)
		end
		e.gpuStamp = stamp
		local age = frame - e.startFrame
		if age >= 0 and age <= e.gpuLifetime * 30 then
			alive = alive + 1
			local r = e.radius
			local c = counts[r]
			if not c then
				c = 0
				nRadii = nRadii + 1
				radii[nRadii] = r
			end
			counts[r] = c + 1
			if e.isLightning then
				lightning = lightning + 1
			else
				overlay = overlay + 1
			end
		end
	end
	for i = nRadii + 1, #radii do
		radii[i] = nil
	end
	if nRadii > 1 then
		table.sort(radii, sortDescending)
	end
	for slot, e in pairs(owner) do
		if e.gpuStamp ~= stamp then
			owner[slot] = nil
			e.gpuSlot = nil
			if frame - e.startFrame <= e.gpuLifetime * 30 then
				local off = slot * step
				d[off + 4] = -1
				ring.vbo:Upload(d, nil, slot, off + 1, off + step)
			end
		end
	end
	-- draw range: from the oldest listed slot up to head
	local head = ring.head
	local oldest = -1 ---@type number
	for _, e in ipairs(list) do
		local slot = e.gpuSlot
		if slot then
			local dist = (head - 1 - slot) % cap
			if dist > oldest then
				oldest = dist
			end
		end
	end
	ring.liveCount = oldest + 1
	ring.tail = (head - ring.liveCount) % cap
	ex.histAlive, ex.histOverlay, ex.histLightning = alive, overlay, lightning
end

-- Upload the slots written since the last draw
---@param ring PipExplosionRing
function gl4Prim.explosions.Upload(ring)
	local n = ring.dirtyCount
	if n == 0 then
		return
	end
	ring.dirtyCount = 0
	local ex = gl4Prim.explosions ---@type PipExplosionBatches
	local cap, step, d, vbo = ex.CAPACITY, ex.STEP, ring.data, ring.vbo
	if n >= ring.used then
		vbo:Upload(d, nil, 0, 1, ring.used * step)
		return
	end
	local first = ring.dirtyFirst
	local run = math.min(n, cap - first)
	vbo:Upload(d, nil, first, first * step + 1, (first + run) * step)
	if run < n then
		vbo:Upload(d, nil, 0, 1, (n - run) * step)
	end
end

-- Draw one mesh range (main layers, sparks or overlay) for the ring's explosions
---@param ring PipExplosionRing
---@param vertFirst integer
---@param vertCount integer
---@param frame number
---@param minRadius number
---@param overlayAlpha number
function gl4Prim.explosions.Draw(ring, vertFirst, vertCount, frame, minRadius, overlayAlpha)
	local ex = gl4Prim.explosions ---@type PipExplosionBatches
	ex.Upload(ring)
	local n = ring.liveCount
	local ulocs = ex.uniformLocs
	if n == 0 or not ulocs then
		return
	end
	GL4SetPrimUniforms(ex.shader, ulocs)
	gl.UniformFloat(ulocs.expParams, frame, minRadius, overlayAlpha, render.contentScale or 1)
	local vao = ring.vao
	if ex.baseInstance then
		local tail = ring.tail
		local run = math.min(n, ex.CAPACITY - tail)
		vao:DrawArrays(GL.TRIANGLES, vertCount, vertFirst, run, tail)
		if run < n then
			vao:DrawArrays(GL.TRIANGLES, vertCount, vertFirst, n - run, 0)
		end
	else
		vao:DrawArrays(GL.TRIANGLES, vertCount, vertFirst, ring.used, 0)
	end
	gl.UseShader(0)
end

-- Per units-texture refresh: expire, pick the ring and size cap for GL4FlushEffects
---@param histMode any truthy while rewinding
function gl4Prim.explosions.Prepare(histMode)
	local ex = gl4Prim.explosions ---@type PipExplosionBatches
	ex.pendingRing = nil
	local live, histRing = ex.live, ex.hist
	if not (ex.enabled and live and histRing) then
		return
	end
	local gameFrame = Spring.GetGameFrame()
	ex.Advance(live, gameFrame)
	ex.CheckLosView(live)
	local maxCount = GetDetailCap(150)
	local ring, frame = live, gameFrame ---@type PipExplosionRing, number
	local minRadius, sparks
	if histMode then
		local hist = miscState.hist
		if not hist.ready then
			return
		end
		ring, frame = histRing, hist.viewFrame
		ex.SyncHist(hist.explosions, frame)
		minRadius = ex.Threshold(ex.histCounts, ex.histRadii, ex.histAlive, maxCount)
		sparks = ex.histLightning > 0
	else
		if live.radiiDirty then
			live.radiiDirty = false
			local radii = live.radii
			for i = #radii, 1, -1 do
				radii[i] = nil
			end
			for r in pairs(live.counts) do
				radii[#radii + 1] = r
			end
			table.sort(radii, sortDescending)
		end
		minRadius = ex.Threshold(live.counts, live.radii, live.alive, maxCount)
		sparks = live.lightning > 0
	end
	if ring.liveCount == 0 then
		return
	end
	ex.pendingRing, ex.pendingFrame, ex.pendingMinRadius, ex.pendingSparks = ring, frame, minRadius, sparks
end

-- Ring for the above-icons overlay, or nil when it has nothing to draw. The hist ring is synced
-- by Prepare earlier in the same refresh.
---@param histMode any truthy while rewinding
---@return PipExplosionRing?
function gl4Prim.explosions.OverlayTarget(histMode)
	local ex = gl4Prim.explosions ---@type PipExplosionBatches
	local live, histRing = ex.live, ex.hist
	if not (ex.enabled and live and histRing) then
		return nil
	end
	local ring, frame, count = live, Spring.GetGameFrame(), 0 ---@type PipExplosionRing, number, number
	if histMode then
		if not miscState.hist.ready then
			return nil
		end
		ring, frame, count = histRing, miscState.hist.viewFrame, ex.histOverlay
	else
		ex.Advance(live, frame)
		ex.CheckLosView(live)
		count = live.alive - live.lightning
	end
	if count <= 0 or ring.liveCount == 0 then
		return nil
	end
	return ring
end

-- Additive glow above the icons; `normalBasePass` first draws it with normal blending (the
-- engine-minimap fallback)
---@param ring PipExplosionRing from OverlayTarget
---@param histMode any truthy while rewinding
---@param alpha number
---@param normalBasePass boolean?
function gl4Prim.explosions.DrawOverlay(ring, histMode, alpha, normalBasePass)
	local ex = gl4Prim.explosions ---@type PipExplosionBatches
	local frame = histMode and miscState.hist.viewFrame or Spring.GetGameFrame()
	gl.DepthTest(false)
	if normalBasePass then
		gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
		ex.Draw(ring, ex.OVERLAY_FIRST, ex.OVERLAY_COUNT, frame, 0, alpha)
	end
	gl.Blending(GL.SRC_ALPHA, GL.ONE)
	ex.Draw(ring, ex.OVERLAY_FIRST, ex.OVERLAY_COUNT, frame, 0, alpha)
	gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
end

-- Explosions alive in the game (for the workload counters)
function gl4Prim.explosions.AliveCount()
	local live = gl4Prim.explosions.live ---@type PipExplosionRing?
	return live and live.alive or 0
end

-- Create the segment and explosion resources (part of InitGL4Primitives). A failure only
-- disables that effect.
function gl4Prim.InitEffectBatches()
	local quadVBO = gl4Prim.quadVBO
	if not quadVBO then
		quadVBO = gl.GetVBO(GL.ARRAY_BUFFER, false)
		if not quadVBO then
			return
		end
		quadVBO:Define(4, { { id = 0, name = "quadPos", size = 2 } })
		quadVBO:Upload({ -1, -1, 1, -1, -1, 1, 1, 1 })
		gl4Prim.quadVBO = quadVBO
	end
	local function primUniforms(shader)
		return {
			wtp_scale = gl.GetUniformLocation(shader, "wtp_scale"),
			wtp_offset = gl.GetUniformLocation(shader, "wtp_offset"),
			ndcScale = gl.GetUniformLocation(shader, "ndcScale"),
			rotSC = gl.GetUniformLocation(shader, "rotSC"),
			rotCenter = gl.GetUniformLocation(shader, "rotCenter"),
		}
	end

	local seg = gl4Prim.segments ---@type PipSegmentBatch
	local segShader = gl.CreateShader(gl4Prim.segmentShaderCode)
	if segShader then
		local vbo = gl.GetVBO(GL.ARRAY_BUFFER, true)
		local vao = vbo and gl.GetVAO()
		if vbo and vao then
			vbo:Define(seg.MAX, {
				{ id = 1, name = "segPos", size = 4 },
				{ id = 2, name = "segColor", size = 4 },
				{ id = 3, name = "segExtra", size = 4 },
			})
			vao:AttachVertexBuffer(quadVBO)
			vao:AttachInstanceBuffer(vbo)
			seg.vbo, seg.vao, seg.shader = vbo, vao, segShader
			seg.uniformLocs = primUniforms(segShader)
			seg.enabled = true
		else
			if vbo then
				vbo:Delete()
			end
			gl.DeleteShader(segShader)
		end
	else
		Spring.Echo("[PIP] GL4 segment shader failed: " .. tostring(gl.GetShaderLog()))
	end

	local ex = gl4Prim.explosions ---@type PipExplosionBatches
	local exShader = gl.CreateShader(gl4Prim.explosionShaderCode)
	if not exShader then
		Spring.Echo("[PIP] GL4 explosion shader failed: " .. tostring(gl.GetShaderLog()))
		return
	end
	local meshVBO = gl.GetVBO(GL.ARRAY_BUFFER, false)
	if not meshVBO then
		gl.DeleteShader(exShader)
		return
	end
	-- 6 main layers, 9 sparks, 2 overlay layers; two triangles per quad
	local corners = { -1, -1, 1, -1, -1, 1, -1, 1, 1, -1, 1, 1 }
	local mesh = {}
	for _, part in ipairs({ { 0, 6 }, { 1, 9 }, { 2, 2 } }) do
		for index = 0, part[2] - 1 do
			for c = 1, 12, 2 do
				mesh[#mesh + 1] = corners[c]
				mesh[#mesh + 1] = corners[c + 1]
				mesh[#mesh + 1] = part[1]
				mesh[#mesh + 1] = index
			end
		end
	end
	meshVBO:Define(#mesh / 4, { { id = 0, name = "meshV", size = 4 } })
	meshVBO:Upload(mesh)
	local layout = {
		{ id = 1, name = "expA", size = 4 },
		{ id = 2, name = "expB", size = 4 },
		{ id = 3, name = "expC", size = 4 },
		{ id = 4, name = "expD", size = 4 },
	}
	local rings = {}
	for i = 1, 2 do
		local vbo = gl.GetVBO(GL.ARRAY_BUFFER, true)
		local vao = vbo and gl.GetVAO()
		if not (vbo and vao) then
			if vbo then
				vbo:Delete()
			end
			for _, ring in ipairs(rings) do
				ring.vao:Delete()
				ring.vbo:Delete()
			end
			meshVBO:Delete()
			gl.DeleteShader(exShader)
			return
		end
		vbo:Define(ex.CAPACITY, layout)
		vao:AttachVertexBuffer(meshVBO)
		vao:AttachInstanceBuffer(vbo)
		rings[i] = ex.NewRing(vbo, vao)
	end
	ex.live, ex.hist = rings[1], rings[2]
	ex.meshVBO, ex.shader = meshVBO, exShader
	local ulocs = primUniforms(exShader)
	ulocs.expParams = gl.GetUniformLocation(exShader, "expParams")
	ex.uniformLocs = ulocs
	ex.baseInstance = gl.HasExtension and gl.HasExtension("GL_ARB_base_instance") or false
	ex.enabled = true
end

function gl4Prim.DestroyEffectBatches()
	local seg = gl4Prim.segments ---@type PipSegmentBatch
	if seg.vao then
		seg.vao:Delete()
		seg.vao = nil
	end
	if seg.vbo then
		seg.vbo:Delete()
		seg.vbo = nil
	end
	if seg.shader then
		gl.DeleteShader(seg.shader)
		seg.shader = nil
	end
	seg.enabled, seg.count = false, 0

	local ex = gl4Prim.explosions ---@type PipExplosionBatches
	for _, key in ipairs({ "live", "hist" }) do
		local ring = ex[key]
		if ring then
			ring.vao:Delete()
			ring.vbo:Delete()
			ex[key] = nil
		end
	end
	if ex.meshVBO then
		ex.meshVBO:Delete()
		ex.meshVBO = nil
	end
	if ex.shader then
		gl.DeleteShader(ex.shader)
		ex.shader = nil
	end
	ex.enabled, ex.pendingRing = false, nil
end

----------------------------------------------------------------------------------------------------
-- Local functions
----------------------------------------------------------------------------------------------------
-- Utility

-- (worldToPipScale/Offset are declared earlier, before GL4 primitive code)

-- Minimum zoom for normal PIP mode: zoom-out stops as soon as the FIRST axis reaches
-- map size plus the allowed edge margin of void on each side (span*(1-2m) = mapSize).
-- Computed per axis so no edge can ever show more than mapEdgeMargin of void, even when
-- the pip and map aspect ratios differ (the old min-dim/max-dim fit guaranteed the whole
-- map fits, which let the mismatched axis show far more void than the margin allows).
-- Rotation-aware: at 90°/270° the pip's width spans the map's Z axis.
local function CalculatePipModeMinZoom(width, height)
	local marginFraction = math.min(math.max(config.mapEdgeMargin or 0, 0), 0.49)
	if render.minimapRotation then
		local rotDeg = math.abs(render.minimapRotation * 180 / math.pi) % 180
		if rotDeg > 45 and rotDeg < 135 then
			width, height = height, width
		end
	end
	local minZoomX = width * (1 - 2 * marginFraction) / mapInfo.mapSizeX
	local minZoomZ = height * (1 - 2 * marginFraction) / mapInfo.mapSizeZ
	return math.max(minZoomX, minZoomZ)
end

function RecalculateWorldCoordinates()
	-- Guard against uninitialized render dimensions
	if not render.dim.l or not render.dim.r or not render.dim.b or not render.dim.t then
		return
	end

	-- Use contentScale to calculate world bounds correctly when rendering to higher-res texture
	-- (render.dim is scaled for scissoring, but world bounds should use logical dimensions)
	local scale = render.contentScale or 1
	local hw, hh =
		0.5 * (render.dim.r - render.dim.l) / (cameraState.zoom * scale),
		0.5 * (render.dim.t - render.dim.b) / (cameraState.zoom * scale)

	-- At 90/270 degrees, the content is rotated inside the rectangular PIP window
	-- So we need to swap what the world considers width/height
	local isRotated90 = false
	if render.minimapRotation then
		local rotDeg = math.abs(render.minimapRotation * 180 / math.pi) % 180
		if rotDeg > 45 and rotDeg < 135 then
			hw, hh = hh, hw
			isRotated90 = true
		end
	end

	render.world.l, render.world.r, render.world.b, render.world.t =
		cameraState.wcx - hw, cameraState.wcx + hw, cameraState.wcz + hh, cameraState.wcz - hh

	-- Precalculate factors for WorldToPipCoords (performance)
	-- At 90/270 degrees, use swapped dimensions to match ground texture
	local worldWidth = render.world.r - render.world.l
	local worldHeight = render.world.t - render.world.b
	if worldWidth ~= 0 and worldHeight ~= 0 then
		if isRotated90 then
			-- Use swapped dimensions around center
			local centerX = (render.dim.l + render.dim.r) / 2
			local centerY = (render.dim.b + render.dim.t) / 2
			local halfWidth = (render.dim.r - render.dim.l) / 2
			local halfHeight = (render.dim.t - render.dim.b) / 2
			local dimL = centerX - halfHeight
			local dimR = centerX + halfHeight
			local dimB = centerY - halfWidth
			local dimT = centerY + halfWidth
			wtp.scaleX = (dimR - dimL) / worldWidth
			wtp.scaleZ = (dimT - dimB) / worldHeight
			wtp.offsetX = dimL - render.world.l * wtp.scaleX
			wtp.offsetZ = dimB - render.world.b * wtp.scaleZ
		else
			wtp.scaleX = (render.dim.r - render.dim.l) / worldWidth
			wtp.scaleZ = (render.dim.t - render.dim.b) / worldHeight
			wtp.offsetX = render.dim.l - render.world.l * wtp.scaleX
			wtp.offsetZ = render.dim.b - render.world.b * wtp.scaleZ
		end
	end
end

function RecalculateGroundTextureCoordinates()
	-- At 90/270 degrees with rectangular PIP, we need to use swapped dimensions
	-- so that after rotation the content fills the window correctly
	local dimL, dimR, dimB, dimT = render.dim.l, render.dim.r, render.dim.b, render.dim.t

	if render.minimapRotation then
		local rotDeg = math.abs(render.minimapRotation * 180 / math.pi) % 180
		if rotDeg > 45 and rotDeg < 135 then
			-- Swap dimensions around center for ground texture calculation
			local centerX = (render.dim.l + render.dim.r) / 2
			local centerY = (render.dim.b + render.dim.t) / 2
			local halfWidth = (render.dim.r - render.dim.l) / 2
			local halfHeight = (render.dim.t - render.dim.b) / 2
			-- Swap: use height as width and width as height
			dimL = centerX - halfHeight
			dimR = centerX + halfHeight
			dimB = centerY - halfWidth
			dimT = centerY + halfWidth
		end
	end

	if render.world.l < 0 then
		render.ground.view.l = dimL + (dimR - dimL) * (-render.world.l / (render.world.r - render.world.l))
		render.ground.coord.l = 0
	else
		render.ground.view.l = dimL
		render.ground.coord.l = render.world.l / mapInfo.mapSizeX
	end
	if render.world.r > mapInfo.mapSizeX then
		render.ground.view.r = dimR
			- (dimR - dimL) * ((render.world.r - mapInfo.mapSizeX) / (render.world.r - render.world.l))
		render.ground.coord.r = 1
	else
		render.ground.view.r = dimR
		render.ground.coord.r = math.ceil(render.world.r) / mapInfo.mapSizeX -- Use ceil for right edge
	end
	if render.world.t < 0 then
		render.ground.view.t = dimT - (dimT - dimB) * (-render.world.t / (render.world.b - render.world.t))
		render.ground.coord.t = 0
	else
		render.ground.view.t = dimT
		render.ground.coord.t = render.world.t / mapInfo.mapSizeZ
	end
	if render.world.b > mapInfo.mapSizeZ then
		render.ground.view.b = dimB
			+ (dimT - dimB) * ((render.world.b - mapInfo.mapSizeZ) / (render.world.b - render.world.t))
		render.ground.coord.b = 1
	else
		render.ground.view.b = dimB
		render.ground.coord.b = math.ceil(render.world.b) / mapInfo.mapSizeZ -- Use ceil for bottom edge (which is top in Z)
	end
end

local function CorrectScreenPosition()
	-- Guard against uninitialized render dimensions
	if not render.dim.l or not render.dim.r or not render.dim.b or not render.dim.t then
		return
	end

	-- In minimap mode, use different margin and allow edge-to-edge positioning
	local screenMarginPx
	if isMinimapMode then
		screenMarginPx = math.floor(config.minimapModeScreenMargin * render.vsy)
	else
		screenMarginPx = math.floor(config.screenMargin * render.vsy)
	end
	local minSize = math.floor(config.minPanelSize * render.widgetScale)

	-- Calculate current window dimensions
	local windowWidth = render.dim.r - render.dim.l
	local windowHeight = render.dim.t - render.dim.b

	-- Enforce minimum panel size (skip in minimap mode - sizing is determined differently)
	if not isMinimapMode then
		if windowWidth < minSize then
			windowWidth = minSize
			render.dim.r = render.dim.l + windowWidth
		end
		if windowHeight < minSize then
			windowHeight = minSize
			render.dim.t = render.dim.b + windowHeight
		end
	end

	-- Check and correct left boundary
	if render.dim.l < screenMarginPx then
		render.dim.l = screenMarginPx
		render.dim.r = render.dim.l + windowWidth
	end

	-- Check and correct right boundary
	if render.dim.r > render.vsx - screenMarginPx then
		render.dim.r = render.vsx - screenMarginPx
		render.dim.l = render.dim.r - windowWidth
	end

	-- Check and correct bottom boundary
	if render.dim.b < screenMarginPx then
		render.dim.b = screenMarginPx
		render.dim.t = render.dim.b + windowHeight
	end

	-- Check and correct top boundary
	if render.dim.t > render.vsy - screenMarginPx then
		render.dim.t = render.vsy - screenMarginPx
		render.dim.b = render.dim.t - windowHeight
	end
end

-- Clamp an arbitrary {l, r, b, t} dimensions table to screen bounds with margins.
-- Unlike CorrectScreenPosition (which operates on render.dim), this works on any dims table.
local function ClampDimensionsToScreen(dims)
	if not dims or not dims.l or not dims.r or not dims.b or not dims.t then
		return
	end

	local screenMarginPx
	if isMinimapMode then
		screenMarginPx = math.floor(config.minimapModeScreenMargin * render.vsy)
	else
		screenMarginPx = math.floor(config.screenMargin * render.vsy)
	end

	local windowWidth = dims.r - dims.l
	local windowHeight = dims.t - dims.b

	if dims.l < screenMarginPx then
		dims.l = screenMarginPx
		dims.r = dims.l + windowWidth
	end
	if dims.r > render.vsx - screenMarginPx then
		dims.r = render.vsx - screenMarginPx
		dims.l = dims.r - windowWidth
	end
	if dims.b < screenMarginPx then
		dims.b = screenMarginPx
		dims.t = dims.b + windowHeight
	end
	if dims.t > render.vsy - screenMarginPx then
		dims.t = render.vsy - screenMarginPx
		dims.b = dims.t - windowHeight
	end
end

local function IsFiniteNumber(value)
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function AreDimensionsValid(dim, minWidth, minHeight)
	if type(dim) ~= "table" then
		return false
	end

	local l, r, b, t = dim.l, dim.r, dim.b, dim.t
	if not (IsFiniteNumber(l) and IsFiniteNumber(r) and IsFiniteNumber(b) and IsFiniteNumber(t)) then
		return false
	end

	minWidth = minWidth or 1
	minHeight = minHeight or 1
	return (r - l) >= minWidth and (t - b) >= minHeight
end

local function AreExpandedDimensionsValid(dim)
	local minSize = math.floor(config.minPanelSize * render.widgetScale)
	return AreDimensionsValid(dim, minSize, minSize) and dim.r > minSize and dim.t > minSize
end

local function BuildDefaultExpandedDimensions()
	local defaultL = math.floor(render.vsx * 0.7)
	local defaultB = math.floor(render.vsy * 0.7)
	local defaultW = math.floor(config.minPanelSize * render.widgetScale * 1.4)
	local defaultH = math.floor(config.minPanelSize * render.widgetScale * 1.2)

	return {
		l = defaultL,
		r = defaultL + defaultW,
		b = defaultB,
		t = defaultB + defaultH,
	}
end

local function EnsureSavedExpandedDimensions()
	if AreExpandedDimensionsValid(uiState.savedDimensions) then
		return uiState.savedDimensions
	end

	local recoveredDimensions
	if not uiState.inMinMode and AreExpandedDimensionsValid(render.dim) then
		recoveredDimensions = {
			l = render.dim.l,
			r = render.dim.r,
			b = render.dim.b,
			t = render.dim.t,
		}
	else
		recoveredDimensions = BuildDefaultExpandedDimensions()
	end

	uiState.savedDimensions = recoveredDimensions
	return uiState.savedDimensions
end

local UpdateTracking -- forward declaration (called in StartMaximizeAnimation, defined later)
local InitGL4Decals -- forward declaration (called in Initialize, defined after decalGL4 table)
local DestroyGL4Decals -- forward declaration (called in Shutdown, defined after decalGL4 table)
local decalGL4 -- forward declaration (referenced in DrawDecalsOverlay, defined later)
local UpdateGuishaderBlur -- forward declaration (called in StartMaximizeAnimation, defined later)

local function StartMaximizeAnimation()
	local buttonSize = math.floor(render.usedButtonSize * config.maximizeSizemult)
	local screenMarginPx = math.floor(config.screenMargin * render.vsy)

	if not IsFiniteNumber(uiState.minModeL) or not IsFiniteNumber(uiState.minModeB) then
		uiState.minModeL = render.vsx - buttonSize - screenMarginPx
		uiState.minModeB = render.vsy - buttonSize - screenMarginPx
	end

	local expandedDimensions = EnsureSavedExpandedDimensions()
	render.dim.l = expandedDimensions.l
	render.dim.r = expandedDimensions.r
	render.dim.b = expandedDimensions.b
	render.dim.t = expandedDimensions.t
	CorrectScreenPosition()

	-- Keep the clamped dimensions as the persisted expanded target.
	uiState.savedDimensions = {
		l = render.dim.l,
		r = render.dim.r,
		b = render.dim.b,
		t = render.dim.t,
	}

	if not miscState.cameraPointed and not isMinimapMode then
		FocusCameraOnOwnUnits()
		miscState.cameraPointed = true
	end
	if interactionState.areTracking then
		UpdateTracking()
	end
	RecalculateWorldCoordinates()
	RecalculateGroundTextureCoordinates()

	uiState.animStartDim = {
		l = uiState.minModeL,
		r = uiState.minModeL + buttonSize,
		b = uiState.minModeB,
		t = uiState.minModeB + buttonSize,
	}
	uiState.animEndDim = {
		l = render.dim.l,
		r = render.dim.r,
		b = render.dim.b,
		t = render.dim.t,
	}
	uiState.animationProgress = 0
	uiState.isAnimating = true
	uiState.inMinMode = false
	miscState.hasOpenedPIPThisGame = true
end

-- Shrinks the window into its button
function StartMinimizeAnimation()
	miscState.minimizePending = false
	pools.CancelFormationDrag()
	local sw, sh = Spring.GetWindowGeometry()

	-- Save current dimensions before minimizing
	uiState.savedDimensions = {
		l = render.dim.l,
		r = render.dim.r,
		b = render.dim.b,
		t = render.dim.t,
	}

	-- Calculate where the minimize button will end up
	local targetL, targetB
	if render.dim.l < sw * 0.5 then
		targetL = render.dim.l
	else
		targetL = render.dim.r - math.floor(render.usedButtonSize * config.maximizeSizemult)
	end
	if render.dim.b < sh * 0.25 then
		targetB = render.dim.b
	else
		targetB = render.dim.t - math.floor(render.usedButtonSize * config.maximizeSizemult)
	end

	-- Store the target position
	uiState.minModeL = targetL
	uiState.minModeB = targetB

	-- Start minimize animation
	local buttonSize = math.floor(render.usedButtonSize * config.maximizeSizemult)
	uiState.animStartDim = {
		l = render.dim.l,
		r = render.dim.r,
		b = render.dim.b,
		t = render.dim.t,
	}
	uiState.animEndDim = {
		l = targetL,
		r = targetL + buttonSize,
		b = targetB,
		t = targetB + buttonSize,
	}
	uiState.animationProgress = 0
	uiState.isAnimating = true
	uiState.inMinMode = true

	-- Clean up R2T textures when minimizing to prevent them from being drawn
	if pipR2T.contentTex then
		gl.DeleteTexture(pipR2T.contentTex)
		pipR2T.contentTex = nil
	end
	if pipR2T.unitsTex then
		gl.DeleteTexture(pipR2T.unitsTex)
		pipR2T.unitsTex = nil
	end
	pipView.ReleaseFrame()
end

local function RecoverInvalidAnimationState()
	uiState.isAnimating = false

	if uiState.inMinMode then
		local buttonSize = math.floor(render.usedButtonSize * config.maximizeSizemult)
		local screenMarginPx = math.floor(config.screenMargin * render.vsy)

		if not IsFiniteNumber(uiState.minModeL) or not IsFiniteNumber(uiState.minModeB) then
			uiState.minModeL = render.vsx - buttonSize - screenMarginPx
			uiState.minModeB = render.vsy - buttonSize - screenMarginPx
		end

		render.dim.l = uiState.minModeL
		render.dim.r = uiState.minModeL + buttonSize
		render.dim.b = uiState.minModeB
		render.dim.t = uiState.minModeB + buttonSize
	else
		local expandedDimensions = EnsureSavedExpandedDimensions()
		render.dim.l = expandedDimensions.l
		render.dim.r = expandedDimensions.r
		render.dim.b = expandedDimensions.b
		render.dim.t = expandedDimensions.t
		CorrectScreenPosition()

		uiState.savedDimensions = {
			l = render.dim.l,
			r = render.dim.r,
			b = render.dim.b,
			t = render.dim.t,
		}
	end

	RecalculateWorldCoordinates()
	RecalculateGroundTextureCoordinates()
	pipR2T.contentNeedsUpdate = true
	pipR2T.frameNeedsUpdate = true
	UpdateGuishaderBlur()
end

function UpdateGuishaderBlur()
	if miscState.handlerHidden then
		pipView.RemoveBlur()
		return
	end
	pipView.UpdateBlur()
end

local function UpdateCentering(mx, my)
	-- In minimap mode at minimum zoom, don't allow centering - keep centered on map
	if IsAtMinimumZoom(cameraState.zoom) then
		cameraState.wcx = mapInfo.mapSizeX / 2
		cameraState.wcz = mapInfo.mapSizeZ / 2
		cameraState.targetWcx = cameraState.wcx
		cameraState.targetWcz = cameraState.wcz
		return
	end

	local _, pos = Spring.TraceScreenRay(mx, my, true)
	if pos and pos[2] > -10000 then
		cameraState.wcx, cameraState.wcz = pos[1], pos[3]
		cameraState.targetWcx, cameraState.targetWcz = cameraState.wcx, cameraState.wcz -- Set targets instantly for centering
		RecalculateWorldCoordinates()
		RecalculateGroundTextureCoordinates()
	end
end

UpdateTracking = function()
	local uCount = 0
	local ax, az = 0, 0
	local stillAlive = {}

	for t = 1, #interactionState.areTracking do
		local uID = interactionState.areTracking[t]
		local ux, uy, uz = spFunc.GetUnitBasePosition(uID)
		if ux then
			ax = ax + ux
			az = az + uz
			uCount = uCount + 1
			stillAlive[uCount] = uID
		end
	end

	if uCount > 0 then
		-- Calculate target camera position (average of tracked units)
		local newTargetWcx = ax / uCount
		local newTargetWcz = az / uCount

		-- Apply map edge margin constraints
		-- Use TARGET zoom level so panning and zooming are in sync when tracking near edges
		local pipWidth, pipHeight = GetEffectivePipDimensions()
		local visibleWorldWidth = pipWidth / cameraState.targetZoom
		local visibleWorldHeight = pipHeight / cameraState.targetZoom

		-- Set only the target positions for smooth camera transition, clamped to margins
		cameraState.targetWcx = ClampCameraAxis(newTargetWcx, visibleWorldWidth, mapInfo.mapSizeX, config.mapEdgeMargin)
		cameraState.targetWcz =
			ClampCameraAxis(newTargetWcz, visibleWorldHeight, mapInfo.mapSizeZ, config.mapEdgeMargin)

		-- Don't update cameraState.wcx/cameraState.wcz immediately - let the smooth interpolation system handle it
		-- RecalculateWorldCoordinates() and RecalculateGroundTextureCoordinates() will be called in Update()

		interactionState.areTracking = stillAlive
	else
		interactionState.areTracking = nil
	end
end

-- Helper function to get player skill/rating
local function GetPlayerSkill(playerID)
	local customtable = select(11, spFunc.GetPlayerInfo(playerID))
	if type(customtable) == "table" and customtable.skill then
		local tsMu = customtable.skill
		local skill = tsMu and tonumber(tsMu:match("-?%d+%.?%d*"))
		return skill or 0
	end
	return 0
end

-- The players sharing your team first, then the allies, each with the highest skill first
function pools.SortTeammates(list)
	local myTeamID = Spring.GetLocalTeamID()
	local rank = {}
	for _, playerID in ipairs(list) do
		local sharesTeam = select(4, spFunc.GetPlayerInfo(playerID, false)) == myTeamID
		rank[playerID] = GetPlayerSkill(playerID) + (sharesTeam and 10000 or 0)
	end
	table.sort(list, function(a, b)
		if rank[a] ~= rank[b] then
			return rank[a] > rank[b]
		end
		return a < b
	end)
	return list
end

-- Helper function to get the alive players of your allyteam (excluding self and AI)
function GetAliveTeammates(out)
	out = out or {}
	for i = #out, 1, -1 do
		out[i] = nil
	end

	local myPlayerID = Spring.GetLocalPlayerID()
	local myAllyTeamID = Spring.GetLocalAllyTeamID()
	local playerList = Spring.GetPlayerList()

	for _, playerID in ipairs(playerList) do
		if playerID ~= myPlayerID then
			local _, active, isSpec, playerTeamID, allyTeamID = spFunc.GetPlayerInfo(playerID, false)
			if active and not isSpec and playerTeamID and allyTeamID == myAllyTeamID then
				-- Check if this team is controlled by AI
				local _, _, isDead, isAI = spFunc.GetTeamInfo(playerTeamID, false)
				if not isAI and not isDead then
					out[#out + 1] = playerID
				end
			end
		end
	end

	return out
end

-- Helper function to find the next best player on the same team
local function FindNextBestTeamPlayer(excludePlayerID)
	-- Get the team and allyteam of the excluded player
	local _, _, _, excludeTeamID = spFunc.GetPlayerInfo(excludePlayerID, false)
	if not excludeTeamID then
		return nil
	end

	local _, _, _, _, _, excludeAllyTeamID = spFunc.GetTeamInfo(excludeTeamID, false)
	if not excludeAllyTeamID then
		return nil
	end

	-- Find all active players on the same allyteam
	local playerList = Spring.GetPlayerList()
	local candidatePlayers = {}
	local myPlayerID = Spring.GetLocalPlayerID()

	for _, playerID in ipairs(playerList) do
		if playerID ~= excludePlayerID and playerID ~= myPlayerID then
			local _, active, isSpec, playerTeamID = spFunc.GetPlayerInfo(playerID, false)
			if active and not isSpec and playerTeamID then
				local _, _, isDead, _, _, playerAllyTeamID = spFunc.GetTeamInfo(playerTeamID, false)
				if playerAllyTeamID == excludeAllyTeamID and not isDead then
					-- This player is on the same allyteam
					local skill = GetPlayerSkill(playerID)
					table.insert(candidatePlayers, { playerID = playerID, skill = skill })
				end
			end
		end
	end

	-- Sort by skill (highest first)
	if #candidatePlayers > 0 then
		table.sort(candidatePlayers, function(a, b)
			return a.skill > b.skill
		end)
		return candidatePlayers[1].playerID
	end

	return nil
end

-- Tilt away from straight down and heading of a player's camera, in radians
function GetCameraTiltAndHeading(state)
	if state.dy and state.dy < 0 then
		local tilt = math.atan2(math.sqrt(state.dx * state.dx + state.dz * state.dz), -state.dy)
		return tilt, math.atan2(state.dx, -state.dz)
	elseif state.rx and state.rx > math.pi / 2 then
		return math.pi - state.rx, state.ry or 0
	end
	return 0, 0
end

-- The largest PIP view that fits in what a player's camera shows of the ground: its center and zoom
-- Follows from the camera's distance, angles and field of view, so it is the same at any screen resolution
function FitViewToPlayerCamera(state, x, y, z)
	local tilt, heading = GetCameraTiltAndHeading(state)
	local forwardX, forwardZ = math.sin(heading), -math.cos(heading)

	local dist = state.dist or state.height
	if not dist then
		-- The position is the camera itself instead of the point it looks at
		local height = y - math.max(Spring.GetGroundHeight(x, z), 0)
		local ahead = height * math.tan(math.min(tilt, math.rad(70)))
		x, z = x + forwardX * ahead, z + forwardZ * ahead
		dist = height / math.cos(math.min(tilt, math.rad(70)))
	end
	dist = math.min(math.max(dist, 100), 20000)

	-- The ground between the bottom and the top of the player's screen, as distances ahead of the camera
	-- The angles are limited: the far distance a flat camera sees is too small on screen to count
	tilt = math.min(tilt, math.rad(40))
	local halfFov = math.rad(state.fov or 45) / 2
	local height = dist * math.cos(tilt)
	local bottom = height * math.tan(tilt - halfFov)
	local top = height * math.tan(math.min(tilt + halfFov, math.rad(65)))
	local middle = (bottom + top) / 2
	local depth = top - bottom
	-- The width halfway. The player's aspect ratio is unknown, ours is what their view has when we lock to it
	local aspect = render.vsx / render.vsy
	local width = 2 * math.tan(halfFov) * aspect * (middle * math.sin(tilt) + height * math.cos(tilt))

	local shift = middle - height * math.tan(tilt)
	local pipWidth, pipHeight = GetEffectivePipDimensions()
	local cosH, sinH = math.abs(forwardZ), math.abs(forwardX)
	local zoom = math.max((pipWidth * cosH + pipHeight * sinH) / width, (pipWidth * sinH + pipHeight * cosH) / depth)
	return x + forwardX * shift, z + forwardZ * shift, zoom
end

local function UpdatePlayerTracking()
	if not interactionState.trackingPlayerID then
		return
	end

	-- Follow the next best player on the same team once the tracked one died, left or lost connection
	-- (a disconnected player keeps a name, but is not active)
	local playerName, active, isSpec = spFunc.GetPlayerInfo(interactionState.trackingPlayerID, false)
	if not playerName or not active or isSpec then
		local nextPlayerID = FindNextBestTeamPlayer(interactionState.trackingPlayerID)
		interactionState.trackingPlayerID = nextPlayerID
		pipR2T.frameNeedsUpdate = true
		if not nextPlayerID then
			ZoomOutToFullMapView()
			return
		end
		-- Continue tracking the new player
	end

	-- Get player camera state from lockcamera widget's stored broadcasts
	if WG.lockcamera and WG.lockcamera.GetPlayerCameraState then
		-- Get the stored camera state for this player
		local playerCamState
		if miscState.hist.mode then
			playerCamState = miscState.hist.TrackedCamera(interactionState.trackingPlayerID)
		else
			playerCamState = WG.lockcamera.GetPlayerCameraState(interactionState.trackingPlayerID)
		end

		if not playerCamState then
			-- Player stopped broadcasting - this can happen when:
			-- 1. Player actually stopped broadcasting (we should keep tracking)
			-- 2. Spectator disabled fullview (broadcasts filtered by gadget, keep tracking)
			-- Keep tracking and use last known position - tracking will resume when broadcasts return
			return
		end

		if playerCamState then
			-- Store camera state for tracking (but don't force immediate updates - let frame rate limiting handle it)
			cameraState.lastTrackedCameraState = playerCamState

			-- Extract position from camera state (different camera modes have different field names)
			-- Camera state can have: px, py, pz (spring/ta camera), x, y, z (free camera), etc.
			local camX, camY, camZ

			-- Try different camera mode field names
			if playerCamState.px then
				camX, camY, camZ = playerCamState.px, playerCamState.py, playerCamState.pz
			elseif playerCamState.x then
				camX, camY, camZ = playerCamState.x, playerCamState.y, playerCamState.z
			end

			-- A camera at the map border can be rounded onto or past it by the broadcast
			if camX and camZ then
				camX = math.min(math.max(camX, 0), mapInfo.mapSizeX)
				camZ = math.min(math.max(camZ, 0), mapInfo.mapSizeZ)

				local lookAtX, lookAtZ, zoomValue = FitViewToPlayerCamera(playerCamState, camX, camY or 0, camZ)

				-- Apply the zoom only if the change is significant
				-- This prevents jitter from small floating-point variations
				local zoomChangeThreshold = 0.05 -- Only update if zoom changes by more than 5%
				local zoom = cameraState.trackedZoom or zoomValue
				if math.abs(zoomValue - zoom) > zoom * zoomChangeThreshold then
					zoom = zoomValue
				end
				zoom = math.min(zoom, GetEffectiveZoomMax())
				cameraState.trackedZoom = zoom

				-- Show only the part of the player's view that is on the map: zoom in at a map edge instead of
				-- sliding inward, which would reveal more on the opposite side than the player sees
				local viewWidth, viewHeight = GetEffectivePipDimensions()
				local margin = config.mapEdgeMargin
				local centerX, sizeX = ClipViewAxis(lookAtX, viewWidth / zoom, mapInfo.mapSizeX, margin)
				local centerZ, sizeZ = ClipViewAxis(lookAtZ, viewHeight / zoom, mapInfo.mapSizeZ, margin)
				cameraState.targetWcx, cameraState.targetWcz = centerX, centerZ
				zoom = math.max(viewWidth / sizeX, viewHeight / sizeZ)
				cameraState.targetZoom = math.max(GetEffectiveZoomMin(), math.min(GetEffectiveZoomMax(), zoom))
			end
		end
	end
end

local function PipToWorldCoords(mx, my)
	-- Get current minimap rotation (must fetch fresh, not use cached render.minimapRotation)
	local minimapRotation = Spring.GetMiniMapRotation and Spring.GetMiniMapRotation() or 0

	-- Convert screen coordinates to normalized PIP coordinates (0-1)
	local normX = (mx - render.dim.l) / (render.dim.r - render.dim.l)
	local normY = (my - render.dim.b) / (render.dim.t - render.dim.b)

	-- Apply inverse rotation if minimap is rotated
	if minimapRotation ~= 0 then
		-- Translate to center (0.5, 0.5)
		local dx = normX - 0.5
		local dy = normY - 0.5

		-- Rotate back (inverse rotation = negative angle)
		local cosR = math.cos(-minimapRotation)
		local sinR = math.sin(-minimapRotation)
		local rotatedX = dx * cosR - dy * sinR
		local rotatedY = dx * sinR + dy * cosR

		-- Translate back
		normX = rotatedX + 0.5
		normY = rotatedY + 0.5
	end

	-- Convert normalized coordinates to world coordinates
	return render.world.l + (render.world.r - render.world.l) * normX,
		render.world.b + (render.world.t - render.world.b) * normY
end

-- Moves the world camera to the map position under the cursor, keeping its zoom
pools.DragWorldCamera = function(mx, my)
	local wx, wz = PipToWorldCoords(mx, my)
	wx = math.max(0, math.min(mapInfo.mapSizeX, wx))
	wz = math.max(0, math.min(mapInfo.mapSizeZ, wz))
	local groundHeight = spFunc.GetGroundHeight(wx, wz) or 0
	Spring.SetCameraTarget(wx, groundHeight, wz, math.max(0.04, interactionState.worldCameraEaseEnd - os.clock()))
end

IsInsidePipMap = function(mx, my)
	return not uiState.inMinMode
		and mx >= render.dim.l
		and mx <= render.dim.r
		and my >= render.dim.b
		and my <= render.dim.t
end

local function WorldToPipCoords(wx, wz)
	-- Use precalculated factors for performance (avoids repeated division)
	-- Rotation is now handled by matrix transformation in RenderPipContents
	return wtp.offsetX + wx * wtp.scaleX, wtp.offsetZ + wz * wtp.scaleZ
end

-- Drawing
local function GroundTextureVertices()
	glFunc.TexCoord(render.ground.coord.l, render.ground.coord.b)
	glFunc.Vertex(render.ground.view.l, render.ground.view.b)
	glFunc.TexCoord(render.ground.coord.r, render.ground.coord.b)
	glFunc.Vertex(render.ground.view.r, render.ground.view.b)
	glFunc.TexCoord(render.ground.coord.r, render.ground.coord.t)
	glFunc.Vertex(render.ground.view.r, render.ground.view.t)
	glFunc.TexCoord(render.ground.coord.l, render.ground.coord.t)
	glFunc.Vertex(render.ground.view.l, render.ground.view.t)
end

ui = require("luaui/Include/pip_interface").new({
	render = render,
	config = config,
	state = state,
	uiState = uiState,
	pipR2T = pipR2T,
	interactionState = interactionState,
	miscState = miscState,
	cameraState = cameraState,
	pools = pools,
	buttons = buttons,
	glFunc = glFunc,
	glConst = glConst,
	spFunc = spFunc,
	getActionHotkey = getActionHotkey,
	getAliveTeammates = GetAliveTeammates,
	pipNumber = pipNumber,
	isMinimapMode = isMinimapMode,
	isSinglePlayer = isSinglePlayer,
})
ui.NewRegularView = require("luaui/Include/pip_view").new
pipView = ui.NewRegularView(ui)

local function DrawGroundLine(x1, z1, x2, z2)
	local dx, dz = x2 - x1, z2 - z1
	for s = 0, 1, 0.0625 do
		local tx, tz = x1 + dx * s, z1 + dz * s
		glFunc.Vertex(tx, spFunc.GetGroundHeight(tx, tz) + 5.0, tz)
	end
end

local function DrawGroundBox(l, r, b, t, cornerSize)
	-- Draw octagon with corners cut off by 16 world units

	-- Handle coordinate system (b and t might be swapped depending on view)
	local minZ = math.min(b, t)
	local maxZ = math.max(b, t)

	-- Clamp corner size if rectangle is too small
	local width = r - l
	local height = maxZ - minZ
	local maxCorner = math.min(width, height) / 2
	local c = math.min(cornerSize, maxCorner)

	-- Draw 8 edges (going clockwise from top-left)
	-- Top edge (at maxZ)
	DrawGroundLine(l + c, maxZ, r - c, maxZ)
	-- Top-right corner cut
	DrawGroundLine(r - c, maxZ, r, maxZ - c)
	-- Right edge
	DrawGroundLine(r, maxZ - c, r, minZ + c)
	-- Bottom-right corner cut
	DrawGroundLine(r, minZ + c, r - c, minZ)
	-- Bottom edge (at minZ)
	DrawGroundLine(r - c, minZ, l + c, minZ)
	-- Bottom-left corner cut
	DrawGroundLine(l + c, minZ, l, minZ + c)
	-- Left edge
	DrawGroundLine(l, minZ + c, l, maxZ - c)
	-- Top-left corner cut
	DrawGroundLine(l, maxZ - c, l + c, maxZ)
end

-- a recorded feature (rewind): same look as DrawFeature, from the ledger entry
local function DrawFeatureEntry(e, noTextures)
	local fDefID = e.defID
	if cache.noModelFeatures[fDefID] then
		return
	end
	if config.hideUnreclaimableFeatures and cache.unreclaimableFeatures[fDefID] then
		return
	end
	if hideEnergyOnlyFeatures then
		local fDef = FeatureDefs[fDefID]
		if fDef and (not fDef.metal or fDef.metal <= 0) and fDef.energy and fDef.energy > 0 then
			return
		end
	end
	glFunc.PushMatrix()
	glFunc.Translate(e.x - cameraState.wcx, cameraState.wcz - e.z, 0)
	glFunc.Rotate(90, 1, 0, 0)
	glFunc.Rotate(e.heading * (180 / 32768), 0, 1, 0)
	if not noTextures then
		local texName = cache.featureTexName[fDefID]
		if not texName then
			texName = "%-" .. fDefID .. ":0"
			cache.featureTexName[fDefID] = texName
		end
		glFunc.Texture(0, texName)
	end
	gl.FeatureShape(fDefID, gaiaTeamID)
	glFunc.PopMatrix()
end

local function DrawFeature(fID, noTextures)
	local fDefID = spFunc.GetFeatureDefID(fID)
	if not fDefID or cache.noModelFeatures[fDefID] then
		return
	end

	-- Skip unreclaimable features (decorative objects with no resources)
	if config.hideUnreclaimableFeatures and cache.unreclaimableFeatures[fDefID] then
		return
	end

	-- Skip energy-only features if option is enabled
	if hideEnergyOnlyFeatures then
		local fDef = FeatureDefs[fDefID]
		if fDef and (not fDef.metal or fDef.metal <= 0) and fDef.energy and fDef.energy > 0 then
			return
		end
	end

	local fx, fy, fz = spFunc.GetFeaturePosition(fID)
	if not fx then
		return
	end -- Early exit if position is invalid

	local dirx, _, dirz = spFunc.GetFeatureDirection(fID)
	local uHeading = dirx and mapInfo.atan2(dirx, dirz) * mapInfo.rad2deg or 0

	glFunc.PushMatrix()
	glFunc.Translate(fx - cameraState.wcx, cameraState.wcz - fz, 0)
	glFunc.Rotate(90, 1, 0, 0)
	glFunc.Rotate(uHeading, 0, 1, 0)
	if not noTextures then
		local texName = cache.featureTexName[fDefID]
		if not texName then
			texName = "%-" .. fDefID .. ":0"
			cache.featureTexName[fDefID] = texName
		end
		glFunc.Texture(0, texName)
	end
	gl.FeatureShape(fDefID, spFunc.GetFeatureTeam(fID))
	glFunc.PopMatrix()
end

-- rewind passes recorded velocities instead of engine ones
local function ProjVelocity(pID, hx, hvx, hvz)
	if hx then
		return hvx, 0, hvz
	end
	return spFunc.GetProjectileVelocity(pID)
end

-- hx/hy/hz, hvx/hvz and halpha are the recorded state when drawing from the rewind log
local function DrawProjectile(pID, pDefID, hx, hy, hz, hvx, hvz, halpha)
	local mSin, mCos, mAtan2, mMin, mMax, mLog = math.sin, math.cos, math.atan2, math.min, math.max, math.log
	local px, py, pz
	if hx then
		px, py, pz = hx, hy, hz
	else
		px, py, pz = spFunc.GetProjectilePosition(pID)
	end
	if not px then
		return
	end

	local resScale = render.contentScale or 1
	local atlasSprites = gl4Prim.quadAtlasSprites

	-- Get projectile size from cache or calculate it
	local size = 4 -- Default size
	-- Reuse color table (reset to default orange)
	pools.projectileColor[1], pools.projectileColor[2], pools.projectileColor[3], pools.projectileColor[4] =
		1, 0.5, 0, halpha or 1
	local color = pools.projectileColor
	local width, height, isMissile, angle -- Initialize these early for blaster and missile handling

	if pDefID then
		-- This is a weapon projectile

		-- Check if this is a laser weapon (instant beam like BeamLaser - using cached data)
		if cache.weaponIsLaser[pDefID] then
			-- Get origin (owner unit position) and target
			local ownerID = spFunc.GetProjectileOwnerID(pID)
			local targetType, targetID = spFunc.GetProjectileTarget(pID)

			if ownerID then
				-- Use unit center as origin for lasers
				local ox, oy, oz = spFunc.GetUnitPosition(ownerID)

				if ox then
					local tx, ty, tz
					local hasValidTarget = false

					-- Try to get actual target position
					if targetType and targetID then
						if targetType == string.byte("u") then -- unit target
							local targetX, targetY, targetZ = spFunc.GetUnitPosition(targetID)
							if targetX then
								tx, ty, tz = targetX, targetY, targetZ
								hasValidTarget = true
							end
						elseif targetType == string.byte("f") then -- feature target
							local targetX, targetY, targetZ = spFunc.GetFeaturePosition(targetID)
							if targetX then
								tx, ty, tz = targetX, targetY, targetZ
								hasValidTarget = true
							end
						elseif targetType == string.byte("p") then -- projectile target
							local targetX, targetY, targetZ = spFunc.GetProjectilePosition(targetID)
							if targetX then
								tx, ty, tz = targetX, targetY, targetZ
								hasValidTarget = true
							end
						elseif targetType == string.byte("g") then -- ground target
							-- For ground targets, targetID is actually a table {x, y, z}
							if type(targetID) == "table" and #targetID >= 3 then
								tx, ty, tz = targetID[1], targetID[2], targetID[3]
								hasValidTarget = true
							end
						end
					end

					-- If no valid target, extend beam from origin through projectile to max range
					if not hasValidTarget then
						-- Calculate direction from unit origin to projectile
						local dx, dy, dz = px - ox, py - oy, pz - oz
						local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
						if dist > 0.1 then
							-- Normalize direction and extend to weapon range (using cached data)
							local range = cache.weaponRange[pDefID]
							local scale = range / dist
							tx = ox + dx * scale
							ty = oy + dy * scale
							tz = oz + dz * scale
						else
							-- Fallback if projectile is at origin
							local range = cache.weaponRange[pDefID]
							tx = ox + range
							ty = oy
							tz = oz
						end
					end

					-- Get weapon color and thickness from cached data
					local colorData = cache.weaponColor[pDefID]
					local thickness = cache.weaponThickness[pDefID]

					-- Refresh one cache entry per projectile so paused beams cannot accumulate duplicates.
					local beamIndex = cache.laserBeamIndices[pID]
					local beam = beamIndex and cache.laserBeams[beamIndex]
					if not beam then
						beam = { projectileID = pID }
						beamIndex = #cache.laserBeams + 1
						cache.laserBeams[beamIndex] = beam
						cache.laserBeamIndices[pID] = beamIndex
					end
					beam.ox = ox
					beam.oz = oz
					beam.tx = tx
					beam.tz = tz
					beam.r = colorData[1]
					beam.g = colorData[2]
					beam.b = colorData[3]
					beam.thickness = thickness
					beam.startTime = gameTime

					return -- Don't draw as a projectile
				end
			end
		end

		-- Check if this is a lightning weapon (LightningCannon - instant electric bolt)
		if cache.weaponIsLightning[pDefID] then
			-- Get origin (owner unit position) and target
			local ownerID = spFunc.GetProjectileOwnerID(pID)
			local targetType, targetID = spFunc.GetProjectileTarget(pID)

			if ownerID then
				-- Use unit center as origin for lightning
				local ox, oy, oz = spFunc.GetUnitPosition(ownerID)

				if ox then
					local tx, ty, tz
					local hasValidTarget = false

					-- Try to get actual target position
					if targetType and targetID then
						if targetType == string.byte("u") then -- unit target
							local targetX, targetY, targetZ = spFunc.GetUnitPosition(targetID)
							if targetX then
								tx, ty, tz = targetX, targetY, targetZ
								hasValidTarget = true
							end
						elseif targetType == string.byte("f") then -- feature target
							local targetX, targetY, targetZ = spFunc.GetFeaturePosition(targetID)
							if targetX then
								tx, ty, tz = targetX, targetY, targetZ
								hasValidTarget = true
							end
						elseif targetType == string.byte("g") then -- ground target
							-- For ground targets, targetID is actually a table {x, y, z}
							if type(targetID) == "table" and #targetID >= 3 then
								tx, ty, tz = targetID[1], targetID[2], targetID[3]
								hasValidTarget = true
							end
						end
					end

					-- If no valid target, use projectile position as target
					if not hasValidTarget then
						tx, ty, tz = px, py, pz
					end

					-- Get weapon color and thickness from cached data
					local colorData = cache.weaponColor[pDefID]
					local thickness = cache.weaponThickness[pDefID]

					-- Draw lightning bolt directly (no caching)
					-- Generate lightning bolt path with jagged segments
					local segmentSeed = pID * 12345.6789
					local numSegments = 10
					local dx = (tx - ox) / numSegments
					local dz = (tz - oz) / numSegments
					local dist2D = math.sqrt(dx * dx + dz * dz)
					local boltJitter = dist2D * 0.25

					-- Precompute zoom-dependent scaling
					local zoomScale = math.max(0.5, cameraState.zoom / 70)
					local baseInnerWidth = thickness * 2.2 * zoomScale * resScale

					-- Draw segments
					local prevX = ox
					local prevZ = oz
					local prevBrightness = 0.7 + math.sin(segmentSeed) * 0.3

					for i = 1, numSegments do
						local segX, segZ, brightness

						if i == numSegments then
							segX, segZ = tx, tz
							brightness = 1.2
						else
							local baseX = ox + dx * i
							local baseZ = oz + dz * i
							local perpX = -dz / dist2D
							local perpZ = dx / dist2D
							local jitter = math.sin((segmentSeed + i) * 43758.5453) * boltJitter
							brightness = 0.5 + math.abs(math.sin((segmentSeed + i * 7.1234) * 12.9898)) * 1.0

							segX = baseX + perpX * jitter
							segZ = baseZ + perpZ * jitter
						end

						local avgBrightness = (prevBrightness + brightness) * 0.5

						if gl4Prim.enabled then
							local coreR = 0.9 + colorData[1] * 0.1
							local coreG = 0.9 + colorData[2] * 0.1
							local coreB = 0.95 + colorData[3] * 0.05
							GL4AddGlowLine(
								prevX,
								prevZ,
								segX,
								segZ,
								colorData[1],
								colorData[2],
								colorData[3],
								0.4 * avgBrightness
							)
							GL4AddCoreLine(prevX, prevZ, segX, segZ, coreR, coreG, coreB, 0.98 * avgBrightness)
						end

						-- Move to next segment
						prevX, prevZ = segX, segZ
						prevBrightness = brightness
					end

					glFunc.LineWidth(1 * resScale)

					-- Draw small explosion effect at target point immediately
					local explosionRadius = 8
					local baseRadius = explosionRadius * 1.0
					local alpha = 1.0
					local r, g, b = 0.9, 0.95, 1

					if gl4Prim.enabled then
						local glowRadius = baseRadius * 5.8
						GL4AddCircle(
							tx,
							tz,
							glowRadius,
							alpha * 0.5,
							r * 0.7,
							g * 0.7,
							b * 0.8,
							r * 0.4,
							g * 0.4,
							b * 0.5,
							0,
							0
						)
						local coreRadius = baseRadius * 0.4
						GL4AddCircle(tx, tz, coreRadius, alpha * 0.95, 1, 1, 1, r * 0.8, g * 0.8, b, alpha * 0.5, 0)
					end

					return -- Don't draw as a projectile
				end
			end
		end

		-- Check if this is a flame weapon (Flame - particle stream effect)
		if cache.weaponIsFlame[pDefID] then
			-- Get or create cached per-particle seeds (computed once at birth, not every frame)
			local seeds = cache.flameSeeds[pID]
			if not seeds then
				local ps = pID * 789.012
				seeds = {
					(mSin(ps * 12.9898) * 2 - 1) * 4, -- offX
					(mSin(ps * 78.233) * 2 - 1) * 4, -- offZ
					10 + (mSin(ps * 43.758) % 1) * 4, -- baseSize (abs via modulo)
					(mSin(ps * 91.321) % 1), -- v1 (0-1)
					(mSin(ps * 37.819) % 1), -- v2 (0-1)
					mSin(ps * 63.241), -- v3 (-1 to 1)
				}
				cache.flameSeeds[pID] = seeds
				cache.flameBirthTime[pID] = gameTime
			end
			local offsetX, offsetZ, particleSize = seeds[1], seeds[2], seeds[3]
			local v1, v2, v3 = seeds[4], seeds[5], seeds[6]

			-- Compute age from cached birth time
			local lifetime = cache.flameLifetime[pDefID] or 1.0
			local elapsed = gameTime - cache.flameBirthTime[pID]
			local age = elapsed < lifetime and elapsed / lifetime or 1

			local r, g, b, alpha

			if age < 0.35 then
				-- FRONT: white-hot to bright yellow — the active flame, longest phase
				local t = age / 0.35
				r = 1.0
				g = 0.95 - t * (0.15 + v2 * 0.05)
				b = 0.65 - t * (0.55 + v1 * 0.08)
				alpha = 1.0
			elseif age < 0.65 then
				-- MID: yellow → orange → red, with variation
				local t = (age - 0.35) / 0.3
				r = 1.0 - t * 0.08 * v2
				g = (0.75 - t * 0.5) * (0.7 + v1 * 0.3)
				b = 0.1 * (1 - t) * v2
				-- Occasionally inject brighter yellow patches
				if v3 > 0.4 then
					g = g + 0.12
				end
				alpha = 0.95 - t * 0.1
			else
				-- TAIL: dark red with heavy variation (age 0.65 → 1.0)
				local t = (age - 0.65) / 0.35
				local darkening = 0.25 + t * 0.5
				-- Base: dark smoky red
				r = (0.8 - darkening) * (0.6 + v1 * 0.4)
				g = (0.15 - t * 0.1) * (0.3 + v2 * 0.7)
				b = 0.02 * (1 - t)
				-- Random flame bursts: some particles stay red-yellow
				if v3 > 0.45 then
					r = mMin(1, r + 0.35)
					g = g + 0.15 * (1 - t)
				end
				-- Random near-black: some particles go very dark
				if v3 < -0.3 then
					r = r * 0.35
					g = g * 0.25
				end
				alpha = 0.8 - t * 0.35
			end

			-- Grow particles as they age
			particleSize = particleSize * (1 + age * 0.6)

			if gl4Prim.enabled then
				GL4AddQuad(
					px + offsetX,
					pz - offsetZ,
					particleSize,
					particleSize,
					v3 * 18,
					mMin(1, r * 1.2),
					mMin(1, g * 1.2),
					mMin(1, b * 1.2),
					alpha,
					atlasSprites.flame
				)
			end
			return -- Don't draw as regular projectile
		end

		-- Check if this is a blaster weapon (LaserCannon - traveling projectile)
		if cache.weaponIsBlaster[pDefID] then
			-- Get weapon color from cached data
			local colorData = cache.weaponColor[pDefID]
			color[1], color[2], color[3], color[4] = colorData[1], colorData[2], colorData[3], 1

			-- Bolt dimensions based on weapon size + damage (explosion radius as proxy)
			local wSize = cache.weaponSize[pDefID] or 1
			local explosionR = cache.weaponExplosionRadius[pDefID] or 10
			-- Damage factor: small lasers (AOE<20) ~0.7, medium ~1.0, heavy (AOE>80) ~1.4
			local damageFactor = 0.6 + math.min(0.8, explosionR * 0.01)

			-- Gentle zoom boost: keeps bolts visible when zoomed out without ballooning
			-- zoom 0.02: ~2.2x, zoom 0.05: ~1.8x, zoom 0.1: ~1.5x, zoom 0.3: ~1.2x
			local blasterZoom = 1.6 + 0.6 / (cameraState.zoom + 0.1)

			-- Bolt width: narrow but visible, proportional to damage
			width = wSize * 0.5 * damageFactor * blasterZoom
			-- Bolt length: elongated, proportional to damage
			height = wSize * 2.5 * damageFactor * blasterZoom

			-- Calculate angle from velocity direction
			local vx, vy, vz = ProjVelocity(pID, hx, hvx, hvz)
			if vx and (vx ~= 0 or vz ~= 0) then
				angle = mAtan2(vx, vz) * mapInfo.rad2deg
			end
		-- Non-laser, non-blaster weapon projectiles - use cached size data
		elseif not cache.projectileSizes[pDefID] then
			-- Get size from cached weapon data
			local wSize = cache.weaponSize[pDefID]
			if wSize then
				-- Scale smaller projectiles up more; diminishing returns for large ones
				if wSize < 2 then
					cache.projectileSizes[pDefID] = wSize * 1.2 -- Small projectiles: scale by 1.2
				elseif wSize < 4 then
					cache.projectileSizes[pDefID] = wSize * 1.5 -- Medium-small: scale by 1.5
				elseif wSize < 6 then
					cache.projectileSizes[pDefID] = wSize * 1.8 -- Medium: scale by 1.8
				else
					-- Large projectiles: logarithmic scaling to prevent oversized missiles
					-- wSize 6 → 10.8, wSize 10 → 14.5, wSize 20 → 19.3
					cache.projectileSizes[pDefID] = 6 * 1.8 * (1 + mLog(wSize / 6) * 0.55)
				end
			else
				cache.projectileSizes[pDefID] = 4
			end
			size = cache.projectileSizes[pDefID]
		else
			size = cache.projectileSizes[pDefID]
		end

		-- Only set color for non-blaster weapons
		if not cache.weaponIsBlaster[pDefID] then
			color = pools.yellowColor
		end
	else
		-- This is debris or other non-weapon projectile
		size = 2
		color = pools.greyColor
	end

	-- Draw projectile as a quad (rectangular for missiles, square for others)
	-- Initialize dimensions if not already set (by blaster code)
	if not width then
		width = size
		height = size
	end
	if not isMissile then
		isMissile = false
	end
	if not angle then
		angle = 0
	end

	-- Scale projectiles to be visible at all zoom levels (smooth, no hard thresholds)
	-- Low zoom (zoomed out): inversely scale so projectiles stay visible
	-- High zoom (zoomed in): scale up proportionally
	-- zoom 0.02: ~3.5x, zoom 0.05: ~2.7x, zoom 0.1: ~2.1x, zoom 0.2: ~1.7x, zoom 0.5: ~1.4x, zoom 0.8: ~2.6x
	local zoomScale = 1 + (cameraState.zoom * 2) + 0.15 / (cameraState.zoom + 0.05)
	-- Blasters handle their own sizing (fixed world-scale bolts); skip general zoom scaling
	if not (pDefID and cache.weaponIsBlaster[pDefID]) then
		width = width * zoomScale
		height = height * zoomScale
	end

	-- Make missiles longer rectangles and calculate orientation (using cached data)
	if pDefID and cache.weaponIsMissile[pDefID] then
		isMissile = true

		-- Check if this is a nuke missile (large explosion radius)
		local isNuke = cache.weaponExplosionRadius[pDefID] and cache.weaponExplosionRadius[pDefID] > 150

		if isNuke then
			-- Nuke missiles are smaller - they're already visually impressive (15% smaller)
			height = size * 2 * 1.7 * 1.4 * 1.33 * 0.6 * 0.85
			width = size * 0.6 * 1.33 * 0.6 * 0.85
		else
			-- Normal missiles (15% smaller)
			height = size * 2 * 1.7 * 1.4 * 1.33 * 0.85
			width = size * 0.6 * 1.33 * 0.85
		end

		-- Calculate orientation based on actual velocity direction (not target)
		-- This ensures missiles face where they're actually going, even if they miss
		local vx, vy, vz = ProjVelocity(pID, hx, hvx, hvz)
		if vx and (vx ~= 0 or vz ~= 0) then
			-- Calculate angle based on velocity direction
			angle = mAtan2(vx, vz) * mapInfo.rad2deg
		elseif cache.weaponIsStarburst[pDefID] then
			-- Starburst missiles launching straight up (only vy) should point upward
			angle = 180
		end

		-- Add smoke trail for missiles (including starburst)
		-- Skip trails for small missiles when zoomed out (they're just tiny dots)
		-- Also skip all trails when projectile count is high (too many GL calls)
		-- Only process trails for projectiles actually inside the PIP viewport
		local missileSize = cache.weaponSize[pDefID] or 1
		local inViewport = px >= render.world.l
			and px <= render.world.r
			and pz >= render.world.t
			and pz <= render.world.b
		local showTrail = inViewport
			and not skipProjectileTrails
			and (missileSize >= 3 or cameraState.zoom >= 0.15 or isNuke)
		if showTrail then
			do
				-- Get or create trail data for this projectile
				local trail = cache.missileTrails[pID]
				local isStarburst = cache.weaponIsStarburst[pDefID]
				local isAA = cache.weaponIsAA[pDefID]
				local isTorpedo = cache.weaponIsTorpedo[pDefID]
				local isParalyze = cache.weaponIsParalyze[pDefID]
				local isJuno = cache.weaponIsJuno[pDefID]
				if not trail then
					-- Pre-allocate position slots to avoid repeated table creation
					-- Use ring buffer pattern: positions stored at indices, head points to newest
					local missileSize = cache.weaponSize[pDefID] or 1

					-- Trail lifetime determines visual length; ring buffer must hold enough
					-- positions to fill it.
					local trailLen
					local trailLife
					local trailInterval
					if isStarburst then
						trailLife = 3.0
						trailInterval = 0.12
					else
						trailLife = 1.0
						trailInterval = 0.04
					end
					-- Enough ring buffer slots to cover the full lifetime + small margin
					trailLen = math.ceil(trailLife / trailInterval) + 2

					trail = {
						positions = {},
						head = 0,
						count = 0,
						maxLen = trailLen,
						lastUpdate = 0,
						isStarburst = isStarburst,
						isAA = isAA,
						isTorpedo = isTorpedo,
						isParalyze = isParalyze,
						isJuno = isJuno,
						size = missileSize,
						trailLife = trailLife,
					}
					cache.missileTrails[pID] = trail
				end

				local maxTrailLength = trail.maxLen
				local now = pools.projClock or os.clock()

				-- Add current position to trail using ring buffer (O(1) instead of O(n))
				-- Starburst missiles use 3x longer update interval for longer trails without more positions
				local trailUpdateInterval = isStarburst and 0.12 or 0.04
				if now - trail.lastUpdate >= trailUpdateInterval then
					trail.head = trail.head + 1
					if trail.head > maxTrailLength then
						trail.head = 1
					end

					-- Reuse existing position table or create new one
					local pos = trail.positions[trail.head]
					if pos then
						pos.x, pos.z, pos.time = px, pz, now
					else
						trail.positions[trail.head] = { x = px, z = pz, time = now }
					end

					trail.lastUpdate = now
					if trail.count < maxTrailLength then
						trail.count = trail.count + 1
					end
				end

				-- Draw smoke trail (dark semi-transparent lines fading away)
				local trailCount = trail.count
				if trailCount >= 2 then
					-- Trail lifetime stored per-trail at creation
					local trailLifetime, invTrailLifetime, trailColorR, trailColorG, trailColorB
					trailLifetime = trail.trailLife
					invTrailLifetime = 1 / trailLifetime
					if trail.isStarburst then
						trailColorR, trailColorG, trailColorB = 0.12, 0.12, 0.12 -- Darker smoke
					elseif trail.isJuno then
						trailColorR, trailColorG, trailColorB = 0.2, 0.45, 0.2 -- Green Juno trail
					elseif trail.isAA then
						trailColorR, trailColorG, trailColorB = 0.85, 0.45, 0.55 -- Rose pink
					elseif trail.isParalyze then
						trailColorR, trailColorG, trailColorB = 0.4, 0.35, 0.75 -- Blue-violet paralyzer trail
					elseif trail.isTorpedo then
						trailColorR, trailColorG, trailColorB = 0.25, 0.3, 0.42 -- Grey-blue bubble trail
					else
						trailColorR, trailColorG, trailColorB = 0.22, 0.22, 0.22
					end
					local positions = trail.positions
					local head = trail.head
					local trailNow = pools.projClock or os.clock()

					-- Line width proportional to missile body size
					-- Missile bodies bypass zoomScale (fixed world-unit size), so trails should too
					-- Gentle zoom factor: thin when zoomed out (matching tiny missile dots),
					-- slightly wider when zoomed in
					local resScale = render.contentScale or 1
					local trailZoom = 0.8 + cameraState.zoom * 2 -- 0.85 at zoom 0.024, 1.0 at 0.1, 1.8 at 0.5
					local trailWidth = math.max(1.0 * resScale, trail.size * 0.5 * trailZoom * resScale)

					for i = 0, trailCount - 2 do
						-- Ring buffer indexing: head is newest, go backwards
						local idx1 = head - i
						if idx1 < 1 then
							idx1 = idx1 + maxTrailLength
						end
						local idx2 = head - i - 1
						if idx2 < 1 then
							idx2 = idx2 + maxTrailLength
						end

						local p1 = positions[idx1]
						local p2 = positions[idx2]
						if p1 and p2 then
							-- Calculate fade based on wall-clock time
							local fade1 = 1 - (trailNow - p1.time) * invTrailLifetime
							local fade2 = 1 - (trailNow - p2.time) * invTrailLifetime
							if fade1 < 0 then
								fade1 = 0
							end
							if fade2 < 0 then
								fade2 = 0
							end

							if fade1 > 0 or fade2 > 0 then
								GL4AddSegment(
									p1.x,
									p1.z,
									p2.x,
									p2.z,
									trailColorR,
									trailColorG,
									trailColorB,
									0.7 * fade1,
									0.7 * fade2,
									trailWidth
								)
							end
						end
					end
				end
			end
		end -- showTrail
	end

	-- GL4 path: add projectile shapes directly in world coords
	if pDefID and cache.weaponIsBlaster[pDefID] then
		-- The atlas combines the former outer glow and hot core in one instance.
		GL4AddQuad(
			px,
			pz,
			width * 1.6,
			height * 1.1,
			angle,
			color[1],
			color[2],
			color[3],
			color[4],
			atlasSprites.blaster
		)
	elseif pDefID and cache.weaponIsMissile[pDefID] then
		-- The atlas combines body, nose, fins, and exhaust in one instance.
		local rad = angle * 0.01745329 -- pi/180
		local sinA = mSin(rad)
		local cosA = mCos(rad)

		local mc = cache.missileColors[pDefID]
		if not mc then
			mc = cache.missileColors[0]
		end -- fallback default
		local bodyR, bodyG, bodyB = mc[1], mc[2], mc[3]
		local spriteCenterFwd = height * 0.27
		-- The visible silhouette occupies 38x58 pixels within the 64x64 atlas cell.
		-- Compensate for that transparent padding to retain the former body-plus-fin footprint.
		GL4AddQuad(
			px + sinA * spriteCenterFwd,
			pz + cosA * spriteCenterFwd,
			width * 3.37,
			height * 0.83,
			angle,
			bodyR,
			bodyG,
			bodyB,
			color[4],
			atlasSprites.missile
		)
	elseif pDefID and cache.weaponIsBomb[pDefID] then
		-- Aircraft bomb: one atlas silhouette, oriented along its horizontal velocity.
		local vx, vy, vz = ProjVelocity(pID, hx, hvx, hvz)
		local bombAngle = 0
		if vx and (vx ~= 0 or vz ~= 0) then
			bombAngle = mAtan2(vx, vz) * mapInfo.rad2deg
		end

		-- Scale bomb size with explosion radius as damage proxy (bigger AOE = bigger bomb)
		local explosionR = cache.weaponExplosionRadius[pDefID] or 10
		local damageFactor = 0.6 + mMin(0.6, explosionR * 0.004) -- 0.64 (small) to 1.2 (big AOE)
		local bombSize = (cache.weaponSize[pDefID] or 2) * 0.7 * damageFactor
		local bombW = bombSize * 1.3 * zoomScale
		local bombH = bombSize * 1.8 * zoomScale

		local rad = bombAngle * 0.01745329
		local sinA = mSin(rad)
		local cosA = mCos(rad)
		local spriteCenterFwd = bombH * 0.165
		GL4AddQuad(
			px + sinA * spriteCenterFwd,
			pz + cosA * spriteCenterFwd,
			bombW,
			bombH * 0.615,
			bombAngle,
			0.73,
			0.73,
			0.71,
			1.0,
			atlasSprites.bomb
		)
	elseif pDefID and cache.weaponIsPlasma[pDefID] then
		-- Plasma atlas glow (reduce size when zoomed in to stay proportional to world scale)
		local plasmaZoomReduction = mMax(0.35, mMin(1, 0.55 + 0.45 * (1 - cameraState.zoom)))
		local baseRadius = mMax(width, height) * plasmaZoomReduction
		-- Use a soft visibility floor so tiny plasma shots stay readable without flattening
		-- every weapon to the same apparent size.
		local radius = mMax(baseRadius, 1.0 * resScale + baseRadius * 0.45) * 3.0
		local plasmaR, plasmaG, plasmaB
		if cache.weaponIsAA[pDefID] then
			plasmaR, plasmaG, plasmaB = 1.0, 0.65, 0.75
		else
			local whiteness = 0.35
			plasmaR = color[1] * (1 - whiteness) + whiteness
			plasmaG = color[2] * (1 - whiteness) + whiteness
			plasmaB = color[3] * (1 - whiteness) + whiteness
		end
		GL4AddQuad(px, pz, radius * 1.35, radius * 1.35, 0, plasmaR, plasmaG, plasmaB, color[4], atlasSprites.plasma)

		-- Plasma trail: short fading trail for artillery/cannon projectiles with CEG trails
		-- Uses game frames instead of os.clock() so trails don't elongate during catchup
		-- Skip trails entirely when projectile count is high (per-segment GL calls are expensive)
		-- Only process trails for projectiles actually inside the PIP viewport
		local inPlasmaViewport = px >= render.world.l
			and px <= render.world.r
			and pz >= render.world.t
			and pz <= render.world.b
		local trailColor = inPlasmaViewport
			and not skipProjectileTrails
			and config.drawPlasmaTrails
			and cache.weaponPlasmaTrailColor[pDefID]
		if trailColor then
			local trail = cache.plasmaTrails[pID]
			local gameFrame = pools.projFrame or Spring.GetGameFrame()
			if not trail then
				-- Short ring buffer: 6 slots for max ~4 visible line segments
				local trailLifeFrames = 8 -- in game frames, 30fps
				local trailUpdateInterval = 2 -- Record position every 2 game frames
				trail = {
					positions = {},
					head = 0,
					count = 0,
					maxLen = 6,
					lastUpdate = 0,
					trailLifeFrames = trailLifeFrames,
					updateInterval = trailUpdateInterval,
					size = cache.weaponSize[pDefID] or 1,
				}
				cache.plasmaTrails[pID] = trail
			end

			-- Update position ring buffer (game frame based)
			if gameFrame - trail.lastUpdate >= trail.updateInterval then
				trail.head = trail.head + 1
				if trail.head > trail.maxLen then
					trail.head = 1
				end
				local pos = trail.positions[trail.head]
				if pos then
					pos.x, pos.z, pos.frame = px, pz, gameFrame
				else
					trail.positions[trail.head] = { x = px, z = pz, frame = gameFrame }
				end
				trail.lastUpdate = gameFrame
				if trail.count < trail.maxLen then
					trail.count = trail.count + 1
				end
			end

			-- Draw trail lines — each segment gets its own width (diminishing 15% per step)
			local trailCount = trail.count
			if trailCount >= 2 then
				local invLife = 1 / trail.trailLifeFrames
				local tR, tG, tB = trailColor[1], trailColor[2], trailColor[3]
				local positions = trail.positions
				local head = trail.head
				local maxLen = trail.maxLen
				local resScale = render.contentScale or 1
				-- Trail width = plasma ball's on-screen pixel diameter (via world-to-pixel scale)
				-- wtp.scaleX converts world units to screen pixels; naturally shrinks when zoomed out
				local baseWidth = mMin(radius * wtp.scaleX * 2.8, 18 * resScale)
				if baseWidth < 2.0 * resScale then
					baseWidth = 2.0 * resScale
				end
				local minSegW = 1.35 * resScale
				local segDecay = 1.0

				for j = 0, trailCount - 2 do
					local idx1 = head - j
					if idx1 < 1 then
						idx1 = idx1 + maxLen
					end
					local idx2 = head - j - 1
					if idx2 < 1 then
						idx2 = idx2 + maxLen
					end
					local p1 = positions[idx1]
					local p2 = positions[idx2]
					if p1 and p2 then
						local fade1 = 1 - (gameFrame - p1.frame) * invLife
						local fade2 = 1 - (gameFrame - p2.frame) * invLife
						if fade1 < 0 then
							fade1 = 0
						end
						if fade2 < 0 then
							fade2 = 0
						end
						if fade1 > 0 or fade2 > 0 then
							local segWidth = baseWidth * segDecay
							if segWidth < minSegW then
								segWidth = minSegW
							end
							GL4AddSegment(p1.x, p1.z, p2.x, p2.z, tR, tG, tB, 0.75 * fade1, 0.75 * fade2, segWidth)
						end
					end
					segDecay = segDecay * 0.85
				end
			end
		end
	else
		GL4AddQuad(px, pz, width, height, angle, color[1], color[2], color[3], color[4], atlasSprites.shell)
	end
	return px, pz
end

local function DrawLaserBeams()
	if #cache.laserBeams == 0 then
		return
	end
	local mMax, mMin = math.max, math.min

	local n = #cache.laserBeams
	local i = 1

	-- Precompute zoom-dependent scaling once
	local resScale = render.contentScale or 1
	-- Zoom-dependent beam width: scale down when zoomed out so beams don't dominate the view
	-- At zoom 0.024 (full map): ~0.55, at zoom 0.1: ~0.85, at zoom 0.3+: ~1.0
	local zoomScale = mMin(1.0, 0.4 + cameraState.zoom * 4)

	-- Cache world boundaries for culling
	local worldLeft = render.world.l
	local worldRight = render.world.r
	local worldTop = render.world.t
	local worldBottom = render.world.b

	-- When LOS view is active, hide beams whose origin is outside the viewed allyteam's LOS
	local beamLosAlly = state.losViewEnabled and state.losViewAllyTeam or nil

	while i <= n do
		local beam = cache.laserBeams[i] ---@type table
		local age = gameTime - beam.startTime

		-- Remove beams older than 0.15 seconds (swap-to-end compaction)
		if age > 0.15 then
			local lastBeam = cache.laserBeams[n]
			cache.laserBeamIndices[beam.projectileID] = nil
			cache.laserBeams[i] = lastBeam
			cache.laserBeams[n] = nil
			if i < n then
				cache.laserBeamIndices[lastBeam.projectileID] = i
			end
			n = n - 1
		-- LOS view filter: skip beams whose origin is outside the viewed allyteam's LOS
		elseif beamLosAlly and not spFunc.IsPosInLos(beam.ox, 0, beam.oz, beamLosAlly) then
			i = i + 1
		else
			-- Skip if beam is completely outside visible area
			-- Check that at least one endpoint (origin OR target) overlaps the visible area
			-- (with small margin for beam thickness)
			local ox, oz, tx, tz = beam.ox, beam.oz, beam.tx, beam.tz
			local beamMargin = 200
			if
				(ox > tx and ox or tx) < worldLeft - beamMargin
				or (ox < tx and ox or tx) > worldRight + beamMargin
				or (oz > tz and oz or tz) < worldTop - beamMargin
				or (oz < tz and oz or tz) > worldBottom + beamMargin
			then
				i = i + 1
			else
				-- Laser beam as a line with a glow: one batched segment per layer
				local alpha = 1 - (age / 0.15) -- Fade out over lifetime
				local thickness = beam.thickness or 2
				-- Scale thickness: thin beams stay thin, thick beams get moderate presence
				local scaledThickness = (0.4 + thickness * 0.3) * zoomScale
				local r, g, b = beam.r, beam.g, beam.b

				-- Glow layer (outer, colored, additive-like via alpha)
				local glowAlpha = alpha * 0.35
				local glowWidth = mMax(1, mMin(8 * resScale, scaledThickness * 2.8 * resScale))
				GL4AddSegment(ox, oz, tx, tz, r, g, b, glowAlpha, glowAlpha, glowWidth)

				-- Core layer (inner, whitened, bright) — use higher proportion for big lasers
				local whiteness = 0.4 + (thickness / 10) * 0.4
				local coreAlpha = alpha * 0.98
				local coreWidth = mMax(1, mMin(3 * resScale, scaledThickness * 1.2 * resScale))
				GL4AddSegment(
					ox,
					oz,
					tx,
					tz,
					r * (1 - whiteness) + whiteness,
					g * (1 - whiteness) + whiteness,
					b * (1 - whiteness) + whiteness,
					coreAlpha,
					coreAlpha,
					coreWidth
				)

				i = i + 1
			end
		end
	end
end

-- Shared state for fragment quad drawing (avoids per-fragment closure allocation)
local _frag = {}
local function drawRotatedFragQuad()
	local x, y = _frag.x, _frag.y
	local c, s = _frag.cosRot, _frag.sinRot
	local hs = _frag.hs
	local x1, y1 = -hs, -hs
	local x2, y2 = hs, -hs
	local x3, y3 = hs, hs
	local x4, y4 = -hs, hs

	glFunc.TexCoord(_frag.uvx1, _frag.uvy1)
	glFunc.Vertex(x + x1 * c - y1 * s, y + x1 * s + y1 * c, 0)
	glFunc.TexCoord(_frag.uvx2, _frag.uvy1)
	glFunc.Vertex(x + x2 * c - y2 * s, y + x2 * s + y2 * c, 0)
	glFunc.TexCoord(_frag.uvx2, _frag.uvy2)
	glFunc.Vertex(x + x3 * c - y3 * s, y + x3 * s + y3 * c, 0)
	glFunc.TexCoord(_frag.uvx1, _frag.uvy2)
	glFunc.Vertex(x + x4 * c - y4 * s, y + x4 * s + y4 * c, 0)
end

-- Octagon vertex helper (untextured, for borders) — module-level to avoid per-frame re-definition
local function drawOctagonVertices(cx, cy, s, c)
	glFunc.Vertex(cx, cy, 0)
	glFunc.Vertex(cx - s + c, cy - s, 0)
	glFunc.Vertex(cx + s - c, cy - s, 0)
	glFunc.Vertex(cx + s, cy - s + c, 0)
	glFunc.Vertex(cx + s, cy + s - c, 0)
	glFunc.Vertex(cx + s - c, cy + s, 0)
	glFunc.Vertex(cx - s + c, cy + s, 0)
	glFunc.Vertex(cx - s, cy + s - c, 0)
	glFunc.Vertex(cx - s, cy - s + c, 0)
	glFunc.Vertex(cx - s + c, cy - s, 0)
end

-- Textured octagon vertex helper (for unitpic texture, Y-flipped) — module-level
local function drawTexturedOctagonVertices(cx, cy, s, c, texInset)
	local texMin, texMax = texInset, 1 - texInset
	local texChamferMin = texInset + (1 - 2 * texInset) * c / (2 * s)
	local texChamferMax = 1 - texChamferMin
	glFunc.TexCoord(0.5, 0.5)
	glFunc.Vertex(cx, cy, 0)
	glFunc.TexCoord(texChamferMin, texMax)
	glFunc.Vertex(cx - s + c, cy - s, 0)
	glFunc.TexCoord(texChamferMax, texMax)
	glFunc.Vertex(cx + s - c, cy - s, 0)
	glFunc.TexCoord(texMax, texChamferMax)
	glFunc.Vertex(cx + s, cy - s + c, 0)
	glFunc.TexCoord(texMax, texChamferMin)
	glFunc.Vertex(cx + s, cy + s - c, 0)
	glFunc.TexCoord(texChamferMax, texMin)
	glFunc.Vertex(cx + s - c, cy + s, 0)
	glFunc.TexCoord(texChamferMin, texMin)
	glFunc.Vertex(cx - s + c, cy + s, 0)
	glFunc.TexCoord(texMin, texChamferMin)
	glFunc.Vertex(cx - s, cy + s - c, 0)
	glFunc.TexCoord(texMin, texChamferMax)
	glFunc.Vertex(cx - s, cy - s + c, 0)
	glFunc.TexCoord(texChamferMin, texMax)
	glFunc.Vertex(cx - s + c, cy - s, 0)
end

local function DrawUnitpicHealthBar(cx, barY, barW, barH, outlineSize, healthFrac)
	local quad = pools.scratchQuad
	glFunc.Texture(false)

	glFunc.Color(0, 0, 0, 0.9)
	quad.x1, quad.y1 = cx - barW - outlineSize, barY - outlineSize
	quad.x2, quad.y2 = cx + barW + outlineSize, barY + barH + outlineSize
	glFunc.BeginEnd(glConst.QUADS, DrawScratchQuad)

	glFunc.Color(0.15, 0.15, 0.15, 0.8)
	quad.x1, quad.y1 = cx - barW, barY
	quad.x2, quad.y2 = cx + barW, barY + barH
	glFunc.BeginEnd(glConst.QUADS, DrawScratchQuad)

	local healthRed = healthFrac < 0.5 and 1.0 or (1.0 - (healthFrac - 0.5) * 2)
	local healthGreen = healthFrac > 0.5 and 1.0 or (healthFrac * 2)
	glFunc.Color(healthRed, healthGreen, 0, 0.9)
	quad.x1, quad.y1 = cx - barW, barY
	quad.x2, quad.y2 = cx + barW * (2 * healthFrac - 1), barY + barH
	glFunc.BeginEnd(glConst.QUADS, DrawScratchQuad)
end

-- Effective on-screen icon radius in logical pip pixels, before the per-def icon
-- size multiplier: mirrors what GL4DrawIcons actually renders (resolution boost,
-- unit-count density scaling, the shader's zoom-0.95 size cap — or the unitpic
-- size when unitpics are the visible representation).
function gl4Icons.GetEffectiveIconRadius()
	local zoom = cameraState.zoom
	local baseMult = gl4Icons.GetIconBaseSize() * (mapInfo.mapSizeX * mapInfo.mapSizeZ / 40000) ^ 0.25
	local radius = baseMult * math.sqrt(zoom)
	radius = radius * (1.0 + 0.18 * math.min(math.max((render.vsy - 1080) / (2880 - 1080), 0), 1))
	if config.iconDensityScaling then
		local unitFraction = math.min(#miscState.pipUnits / config.iconDensityMaxUnits, 1.0)
		local densityScale = 1.0 - (1.0 - config.iconDensityMinScale) * unitFraction
		local zoomFade = 1.0
			- math.min(
				math.max(
					(zoom - config.iconDensityZoomFadeStart)
						/ (config.iconDensityZoomFadeEnd - config.iconDensityZoomFadeStart),
					0
				),
				1
			)
		radius = radius * (1.0 - (1.0 - densityScale) * zoomFade)
	end
	if gl4Icons.unitpicsActive and config.showUnitpics and cameraState.targetZoom >= config.unitpicZoomThreshold then
		-- Unitpics keep growing with zoom (uncapped) at unitpicSizeMult of the icon radius
		local zoomFrac = math.max(0, (zoom - config.unitpicZoomThreshold) / (1 - config.unitpicZoomThreshold))
		radius = radius * (0.88 + 0.05 * zoomFrac)
	else
		radius = math.min(radius, baseMult * math.sqrt(0.95))
	end
	return radius
end

-- Draw seismic pings as animated rotating arcs (matching the gadget draw style)
local function DrawSeismicPings()
	if #cache.seismicPings == 0 then
		return
	end

	local i = 1
	local wcx_cached = cameraState.wcx
	local wcz_cached = cameraState.wcz

	-- Cache world boundaries for culling
	local worldLeft = render.world.l
	local worldRight = render.world.r
	local worldTop = render.world.t
	local worldBottom = render.world.b

	-- Get tracked player's allyteam if tracking
	local trackedAllyTeam = nil
	if interactionState.trackingPlayerID then
		local _, _, _, _, trackedPlayerAllyTeam = spFunc.GetPlayerInfo(interactionState.trackingPlayerID, false)
		trackedAllyTeam = trackedPlayerAllyTeam
	end

	local pingLifetime = 0.95
	local baseRadius = 16
	local maxRadius = 22

	local n = #cache.seismicPings

	while i <= n do
		local ping = cache.seismicPings[i]
		local age = gameTime - ping.startTime

		if age > pingLifetime then
			cache.seismicPings[i] = cache.seismicPings[n]
			cache.seismicPings[n] = nil
			n = n - 1
		else
			-- Filter by allyteam if tracking a player
			if trackedAllyTeam and ping.allyTeam and ping.allyTeam ~= trackedAllyTeam then
				i = i + 1
			-- LOS view filter: only show pings from the viewed allyteam
			elseif
				state.losViewEnabled
				and state.losViewAllyTeam
				and ping.allyTeam
				and ping.allyTeam ~= state.losViewAllyTeam
			then
				i = i + 1
			-- Check if ping is within visible world bounds
			elseif
				ping.x + ping.maxRadius < worldLeft
				or ping.x - ping.maxRadius > worldRight
				or ping.z + ping.maxRadius < worldTop
				or ping.z - ping.maxRadius > worldBottom
			then
				i = i + 1
			else
				local progress = age / pingLifetime

				-- Convert world to screen coordinates (matrix already has zoom applied)
				local screenX = ping.x - wcx_cached
				local screenY = wcz_cached - ping.z

				local radius = (baseRadius + (maxRadius - baseRadius) * progress)

				glFunc.PushMatrix()
				glFunc.Translate(screenX, screenY, 0)

				-- Calculate rotation and alpha values for each ring
				local rotation1 = gameTime * 70
				local outerProgress = math.min(1, progress * 1.3)
				local outerAlpha = math.max(0, (1 - outerProgress) * 0.7)
				local outerRadius = radius * 1.15 - (radius * progress * 0.25)

				local rotation2 = -gameTime * 150
				local middleProgress = math.max(0, math.min(1, (progress - 0.1) / 0.9))
				local middleAlpha = math.max(0, (1 - middleProgress) * 0.85)
				local middleRadius = radius + (radius * progress * 0.4)

				local rotation3 = gameTime * 90
				local innerProgress = math.max(0, math.min(1, (progress - 0.15) / 0.85))
				local innerAlpha = math.max(0, (1 - innerProgress))
				local innerRadius = radius - (radius * progress * 0.45)

				glFunc.Scale(2.3, 2.3, 1) -- scale up so it is visible in pip
				glFunc.Texture(seismicPingAtlasTexture)

				-- PASS 1: Draw all dark outlines with normal blending
				if cameraState.zoom > 0.5 then
					gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)

					-- Outer outlines
					if outerAlpha > 0.001 then
						glFunc.Color(0.09, 0, 0, outerAlpha * 0.25)
						DrawSeismicTexturedQuad(
							seismicPingAtlasSprites.outerOutline,
							outerRadius * seismicOuterQuadScale,
							rotation1
						)
					end

					-- Middle outlines
					if middleAlpha > 0.001 then
						glFunc.Color(0.09, 0, 0, middleAlpha * 0.25)
						DrawSeismicTexturedQuad(
							seismicPingAtlasSprites.middleOutline,
							middleRadius * seismicMiddleQuadScale,
							rotation2
						)
					end

					-- Inner outlines
					if innerAlpha > 0.001 then
						glFunc.Color(0.07, 0, 0, innerAlpha * 0.25)
						DrawSeismicTexturedQuad(
							seismicPingAtlasSprites.innerOutline,
							innerRadius * seismicInnerQuadScale,
							rotation3
						)
					end
				end

				-- PASS 2: Draw all bright arcs with additive blending
				gl.Blending(GL.SRC_ALPHA, GL.ONE)

				-- Outer ring - 4 arcs rotating clockwise
				if outerAlpha > 0.001 then
					glFunc.Color(1, 0.1, 0.09, outerAlpha)
					DrawSeismicTexturedQuad(
						seismicPingAtlasSprites.outerRing,
						outerRadius * seismicOuterQuadScale,
						rotation1
					)
				end

				-- Middle ring - 3 arcs rotating counter-clockwise
				if middleAlpha > 0.001 then
					glFunc.Color(1, 0.22, 0.2, middleAlpha)
					DrawSeismicTexturedQuad(
						seismicPingAtlasSprites.middleRing,
						middleRadius * seismicMiddleQuadScale,
						rotation2
					)
				end

				-- Inner ring - 2 arcs rotating clockwise
				if innerAlpha > 0.001 then
					glFunc.Color(1, 0.37, 0.33, innerAlpha)
					DrawSeismicTexturedQuad(
						seismicPingAtlasSprites.innerRing,
						innerRadius * seismicInnerQuadScale,
						rotation3
					)
				end

				-- Center dot (shrinks from large to small with fade in/out)
				local centerProgress = math.min(1, progress * 1.8)
				local centerScale = baseRadius * 0.82 * (1 - centerProgress)
				if centerScale > 0.1 then
					local centerAlphaMultiplier
					if centerProgress < 0.2 then
						centerAlphaMultiplier = centerProgress / 0.2
					else
						centerAlphaMultiplier = (1 - centerProgress) / 0.8
					end
					local centerAlpha = math.max(0, centerAlphaMultiplier * 0.6)
					glFunc.Color(1, 0.25, 0.23, centerAlpha)
					DrawSeismicTexturedQuad(seismicPingAtlasSprites.centerDot, centerScale * seismicCenterQuadScale)
				end

				glFunc.Texture(false)
				gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
				glFunc.PopMatrix()
				i = i + 1
			end
		end
	end

	glFunc.Color(1, 1, 1, 1)
end

local function GetUnitAtPoint(wx, wz)
	-- The drawn icon's radius in elmos, a little less for its transparent corners
	local clickRadius = 0.85 * gl4Icons.GetEffectiveIconRadius() / cameraState.zoom

	local bestUnitID, bestScore

	-- Spatial pre-filter: only consider units whose largest possible click radius can
	-- reach the cursor. Scanning the whole pipUnits list here (10k+ units at two engine
	-- calls each, every hover check) made hovering the PIP cost several ms per check.
	local cylRadius = math.max(clickRadius * (cache.maxIconSize or 4), cache.maxUnitRadius or 200)
	local candidates = Spring.GetUnitsInCylinder(wx, wz, cylRadius)

	for i = 1, #candidates do
		local uID = candidates[i]
		local ux, uy, uz = spFunc.GetUnitPosition(uID)
		local uDefID = ux and spFunc.GetUnitDefID(uID)
		if ux and not cache.isHidden[uDefID] then
			local dx, dz = ux - wx, uz - wz

			-- Use the calculated click radius or unit radius, whichever is larger
			local unitClickRadius = clickRadius
			if cache.unitIcon[uDefID] then
				-- If unit has a custom icon, scale the click radius by its size
				unitClickRadius = clickRadius * cache.unitIcon[uDefID].size
			end

			-- Also consider the actual unit radius, use whichever is larger for easier clicking
			local unitRadiusSq = cache.radiusSqs[uDefID] or (config.iconRadius * config.iconRadius)
			local clickRadiusSq = math.max(unitClickRadius * unitClickRadius, unitRadiusSq)

			local distSq = dx * dx + dz * dz
			if distSq < clickRadiusSq then
				-- The closest one wins; a factory yields to the units standing in it
				local score = math.sqrt(distSq) + (cache.isFactory[uDefID] and math.sqrt(unitRadiusSq) or 0)
				if not bestUnitID or score < bestScore then
					bestUnitID = uID
					bestScore = score
				end
			end
		end
	end

	return bestUnitID
end

-- The closest feature the PIP shows here (none when zoomed out too far to draw them)
local function GetFeatureAtPoint(wx, wz)
	if cameraState.zoom < config.zoomFeatures then
		return
	end
	local features = Spring.GetFeaturesInCylinder(wx, wz, cache.maxFeatureRadius or 200)
	local shroud = WG.shroud
	local bestID, bestDistSq
	for i = 1, #features do
		local fID = features[i]
		local fx, fy, fz = spFunc.GetFeaturePosition(fID)
		local fDefID = fx and spFunc.GetFeatureDefID(fID)
		if fDefID and not (config.hideUnreclaimableFeatures and cache.unreclaimableFeatures[fDefID]) then
			local dx, dz = fx - wx, fz - wz
			local distSq = dx * dx + dz * dz
			if
				distSq < cache.featureRadiusSqs[fDefID]
				and (not bestID or distSq < bestDistSq)
				and not (shroud and shroud.active and shroud.isFeatureHidden(fID))
			then
				bestID = fID
				bestDistSq = distSq
			end
		end
	end
	return bestID
end

local function GetIDAtPoint(wx, wz)
	local uID = GetUnitAtPoint(wx, wz)
	if uID then
		return uID
	end
	local fID = GetFeatureAtPoint(wx, wz)
	if fID then
		return fID + Game.maxUnits
	end
end

local function GetUnitsInBox(x1, y1, x2, y2)
	-- Convert screen coordinates to world coordinates
	local wx1, wz1 = PipToWorldCoords(x1, y1)
	local wx2, wz2 = PipToWorldCoords(x2, y2)

	-- Ensure proper ordering (min, max)
	local minWx = math.min(wx1, wx2)
	local maxWx = math.max(wx1, wx2)
	local minWz = math.min(wz1, wz2)
	local maxWz = math.max(wz1, wz2)

	-- Get all units in the world rectangle
	local unitsInRect = spFunc.GetUnitsInRectangle(minWx, minWz, maxWx, maxWz)

	-- Reuse pool table to avoid allocations
	local selectableUnits = pools.selectableUnits
	local count = 0

	for i = 1, #unitsInRect do
		local uID = unitsInRect[i]
		local ux, uy, uz = spFunc.GetUnitPosition(uID)
		if ux then
			-- Check if unit is within the actual world bounds visible in PIP
			if ux >= render.world.l and ux <= render.world.r and uz >= render.world.t and uz <= render.world.b then
				count = count + 1
				selectableUnits[count] = uID
			end
		end
	end

	-- Clear any leftover entries from previous calls
	for i = count + 1, #selectableUnits do
		selectableUnits[i] = nil
	end

	return selectableUnits
end

local function GetCmdOpts(alt, ctrl, meta, shift, right)
	-- Reuse opts table
	pools.cmdOpts.alt = alt
	pools.cmdOpts.ctrl = ctrl
	pools.cmdOpts.meta = meta
	pools.cmdOpts.shift = shift
	pools.cmdOpts.right = right
	local coded = 0

	if alt then
		coded = coded + CMD.OPT_ALT
	end
	if ctrl then
		coded = coded + CMD.OPT_CTRL
	end
	if meta then
		coded = coded + CMD.OPT_META
	end
	if shift then
		coded = coded + CMD.OPT_SHIFT
	end
	if right then
		coded = coded + CMD.OPT_RIGHT
	end

	pools.cmdOpts.coded = coded
	return pools.cmdOpts
end

local function GiveNotifyingOrder(cmdID, cmdParams, cmdOpts)
	if widgetHandler:CommandNotify(cmdID, cmdParams, cmdOpts) then
		return
	end

	Spring.GiveOrder(cmdID, cmdParams, cmdOpts.coded)
end

local function GetBuildingDimensions(uDefID, facing)
	local bDef = UnitDefs[uDefID]
	if not bDef then
		return 32, 32
	end
	if facing % 2 == 1 then
		return 4 * bDef.zsize, 4 * bDef.xsize
	else
		return 4 * bDef.xsize, 4 * bDef.zsize
	end
end

local function FindMyCommander()
	-- Find the player's starting commander unit
	local myTeamID = Spring.GetLocalTeamID()
	if not myTeamID then
		return nil
	end

	local teamUnits = Spring.GetTeamUnits(myTeamID)
	if not teamUnits then
		return nil
	end

	-- Look for commander units (they have customParams.iscommander or are named *com)
	for i = 1, #teamUnits do
		local unitID = teamUnits[i]
		local unitDefID = spFunc.GetUnitDefID(unitID)
		if unitDefID then
			local unitDef = UnitDefs[unitDefID]
			if unitDef then
				-- Check if it's a commander by name pattern or custom params
				if unitDef.name and (string.find(unitDef.name, "com") or unitDef.customParams.iscommander) then
					return unitID
				end
			end
		end
	end

	return nil
end

-- Where the engine puts a building placed at this point (odd footprints sit half a step off the 16 elmo grid)
pools.SnapBuildPos = function(buildDefID, wx, wz)
	local x, _, z = Spring.Pos2BuildPos(buildDefID, wx, spFunc.GetGroundHeight(wx, wz), wz, Spring.GetBuildFacing())
	return x, z
end

local function CalculateBuildDragPositions(startWX, startWZ, endWX, endWZ, buildDefID, alt, ctrl, shift)
	-- Clear and reuse positions table
	local positions = pools.buildPositions
	for i = #positions, 1, -1 do
		positions[i] = nil
	end
	local buildFacing = Spring.GetBuildFacing()
	local buildWidth, buildHeight = GetBuildingDimensions(buildDefID, buildFacing)
	-- The player's build spacing, in elmos (one step is 16, as in the engine's own drags)
	local extraSpacing = (Spring.GetBuildSpacing() or 0) * 16

	-- Snap ONLY the start position - this becomes our anchor
	local sx, sz = pools.SnapBuildPos(buildDefID, startWX, startWZ)

	-- For end position, snap it too to know the intended area
	local ex, ez = pools.SnapBuildPos(buildDefID, endWX, endWZ)

	-- Calculate direction and distance
	local dx = ex - sx
	local dz = ez - sz
	local distance = math.sqrt(dx * dx + dz * dz)

	if distance < 1 then
		-- Too short, just return start position
		positions[1] = { wx = sx, wz = sz }
		return positions
	end

	-- Shift+Ctrl: Only horizontal or vertical line (lock to strongest axis)
	if shift and ctrl and not alt then
		if math.abs(dx) > math.abs(dz) then
			ez = sz -- Lock to horizontal
			dz = 0
		else
			ex = sx -- Lock to vertical
			dx = 0
		end
		distance = math.sqrt(dx * dx + dz * dz)
	end

	-- Shift alone or Shift+Ctrl: Line of buildings
	if shift and not alt then
		local dirX = distance > 0 and dx / distance or 0
		local dirZ = distance > 0 and dz / distance or 0

		-- Always add the first position (already snapped)
		positions[#positions + 1] = { wx = sx, wz = sz }

		-- Calculate spacing based on building size
		local baseSpacing = math.max(buildWidth, buildHeight) * 2

		-- Detect how diagonal the line is
		local absDX = math.abs(dx)
		local absDZ = math.abs(dz)
		local minAxis = math.min(absDX, absDZ)
		local maxAxis = math.max(absDX, absDZ)
		local diagonalRatio = maxAxis > 0 and (minAxis / maxAxis) or 0

		-- Scale thresholds smoothly based on diagonal ratio
		-- diagonalRatio: 0.0 = straight line, 1.0 = perfect 45° diagonal
		-- For straight lines (ratio ~0): tight spacing (0.95x), no extra overlap check (1.0x)
		-- For diagonal lines (ratio ~1): looser spacing (1.2x), stricter overlap check (1.8x)
		local minSpacingMultiplier = 0.95 + (diagonalRatio * 0.25) -- 0.95 to 1.2
		local overlapCheckMultiplier = 1.0 + (diagonalRatio * 0.8) -- 1.0 to 1.8

		-- For diagonal lines, we need to find snap points that stay near the line
		-- Search along the line with small steps and snap each point
		local searchStep = buildWidth * 0.5 -- Small search increment

		for searchDist = searchStep, distance, searchStep do
			local testX = sx + dirX * searchDist
			local testZ = sz + dirZ * searchDist

			-- Snap this test position
			local snappedX, snappedZ = pools.SnapBuildPos(buildDefID, testX, testZ)

			-- Check distance from last placed building
			local lastPos = positions[#positions]
			local distFromLast = math.sqrt((snappedX - lastPos.wx) ^ 2 + (snappedZ - lastPos.wz) ^ 2)

			-- Only place if we're far enough from the last building
			if distFromLast >= baseSpacing * minSpacingMultiplier + extraSpacing then
				-- Check if too close to any other position
				local tooClose = false
				for j = 1, #positions do
					local dist = math.sqrt((snappedX - positions[j].wx) ^ 2 + (snappedZ - positions[j].wz) ^ 2)
					if dist < buildWidth * overlapCheckMultiplier then
						tooClose = true
						break
					end
				end

				if not tooClose then
					positions[#positions + 1] = { wx = snappedX, wz = snappedZ }
				end
			end
		end

	-- Shift+Alt: Filled grid
	elseif shift and alt and not ctrl then
		-- Use snapped positions as bounds
		local minX = math.min(sx, ex)
		local maxX = math.max(sx, ex)
		local minZ = math.min(sz, ez)
		local maxZ = math.max(sz, ez)

		-- Calculate number of buildings in each direction
		-- Engine appears to require about 2x building dimension spacing
		local spacingX = buildWidth * 2 + extraSpacing
		local spacingZ = buildHeight * 2 + extraSpacing
		-- First building at minX, then each subsequent building is spacingX away
		local numX = math.floor((maxX - minX) / spacingX) + 1
		local numZ = math.floor((maxZ - minZ) / spacingZ) + 1

		for row = 0, numZ - 1 do
			for col = 0, numX - 1 do
				-- Calculate ideal position
				local wx = minX + col * spacingX
				local wz = minZ + row * spacingZ

				-- Snap each position to engine's build grid
				local snappedX, snappedZ = pools.SnapBuildPos(buildDefID, wx, wz)

				-- Check if this snapped position is too close to a previous one (engine would reject it)
				local tooClose = false
				for i = 1, #positions do
					local dist = math.sqrt((snappedX - positions[i].wx) ^ 2 + (snappedZ - positions[i].wz) ^ 2)
					if dist < buildWidth then -- Stricter: full width apart
						tooClose = true
						break
					end
				end

				if not tooClose then
					positions[#positions + 1] = { wx = snappedX, wz = snappedZ }
				end
			end
		end

	-- Shift+Alt+Ctrl: Hollow rectangle (only perimeter)
	elseif shift and alt and ctrl then
		local minX = math.min(sx, ex)
		local maxX = math.max(sx, ex)
		local minZ = math.min(sz, ez)
		local maxZ = math.max(sz, ez)

		-- Buildings need about 2x spacing
		local spacingX = buildWidth * 2 + extraSpacing
		local spacingZ = buildHeight * 2 + extraSpacing
		local numX = math.floor((maxX - minX) / spacingX) + 1
		local numZ = math.floor((maxZ - minZ) / spacingZ) + 1

		for row = 0, numZ - 1 do
			for col = 0, numX - 1 do
				-- Only place on perimeter
				if row == 0 or row == numZ - 1 or col == 0 or col == numX - 1 then
					local wx = minX + col * spacingX
					local wz = minZ + row * spacingZ

					-- Snap each position to engine's build grid
					local snappedX, snappedZ = pools.SnapBuildPos(buildDefID, wx, wz)

					-- Check if too close to previous
					local tooClose = false
					for i = 1, #positions do
						local dist = math.sqrt((snappedX - positions[i].wx) ^ 2 + (snappedZ - positions[i].wz) ^ 2)
						if dist < buildWidth then -- Stricter check
							tooClose = true
							break
						end
					end

					if not tooClose then
						positions[#positions + 1] = { wx = snappedX, wz = snappedZ }
					end
				end
			end
		end
	else
		-- No valid modifier combination, return end position (cursor location)
		positions[#positions + 1] = { wx = ex, wz = ez }
	end

	return positions
end

-- Helper function to check if a transport can load a target unit (both by unitDefID)
local function CanTransportLoadUnit(transportDefID, targetDefID)
	-- Check if transport can carry units (using cache)
	if not cache.isTransport[transportDefID] or (cache.transportCapacity[transportDefID] or 0) <= 0 then
		return false
	end

	-- Check if target can be transported (using cache)
	if cache.cantBeTransported[targetDefID] then
		return false
	end

	-- Check transport size compatibility (using cache)
	local transportSize = cache.transportSize[transportDefID]
	local targetTransportSize = (cache.xsizes[targetDefID] or 0) / 8 -- its footprint, which the engine compares
	if transportSize and targetTransportSize then
		if targetTransportSize > transportSize then
			return false
		end
	end

	-- Check transport mass compatibility (using cache)
	local transportMass = cache.transportMass[transportDefID]
	local targetMass = cache.unitMass[targetDefID]
	if transportMass and targetMass then
		if targetMass > transportMass then
			return false
		end
	end

	-- Check if transport can carry this type (minTransportSize) (using cache)
	local minTransportSize = cache.minTransportSize[transportDefID]
	if minTransportSize and targetTransportSize then
		if targetTransportSize < minTransportSize then
			return false
		end
	end

	return true
end

-- selected: Spring.GetSelectedUnitsCounts(). targetDefID: nil for an unidentified radar blip, which can be attacked
local function CanSelectedUnitsAttackTarget(selected, targetDefID)
	local targetIsEmpImmune = cache.unEmpableUnit[targetDefID]
	for unitDefID in pairs(selected) do
		if cache.canAttack[unitDefID] then
			if not targetIsEmpImmune or not cache.empOnlyAttacker[unitDefID] then
				return true
			end
		end
	end

	return false
end

-- Whether any selected unit's def is in one of the cache's sets
pools.SelectionHas = function(selected, defSet)
	for unitDefID in pairs(selected) do
		if defSet[unitDefID] then
			return true
		end
	end
	return false
end

pools.TransportHasRoom = function(unitID, unitDefID)
	return #(Spring.GetUnitIsTransporting(unitID) or {}) < (cache.transportCapacity[unitDefID] or 0)
end

pools.SelectedTransportHasRoom = function(transportDefID)
	for _, unitID in ipairs(Spring.GetSelectedUnitsSorted()[transportDefID] or {}) do
		if pools.TransportHasRoom(unitID, transportDefID) then
			return true
		end
	end
	return false
end

pools.DefaultUnitCommand = function(selected, unitID)
	local unitDefID = spFunc.GetUnitDefID(unitID)
	local canReclaim = not cache.unreclaimableUnits[unitDefID] and pools.SelectionHas(selected, cache.canReclaim)

	if not Spring.IsUnitAllied(unitID) then
		if Spring.GetUnitAllyTeam(unitID) == cache.gaiaAllyTeamID then
			return CMD.MOVE
		end
		if CanSelectedUnitsAttackTarget(selected, unitDefID) then
			return CMD.ATTACK
		end
		return canReclaim and CMD.RECLAIM or CMD.MOVE
	end

	local isSelected = spFunc.IsUnitSelected(unitID)
	if isSelected and spFunc.GetSelectedUnitsCount() == 1 then
		return CMD.MOVE
	end

	if Spring.GetUnitIsBeingBuilt(unitID) then
		if pools.SelectionHas(selected, cache.canAssist) then
			return CMD.REPAIR
		end
	else
		local health, maxHealth = spFunc.GetUnitHealth(unitID)
		if
			health
			and health < maxHealth
			and not cache.unrepairableUnits[unitDefID]
			and pools.SelectionHas(selected, cache.canRepair)
		then
			return CMD.REPAIR
		end
	end

	if cache.isWall[unitDefID] then
		return canReclaim and CMD.RECLAIM or CMD.MOVE
	end

	if not Spring.GetUnitIsBeingBuilt(unitID) then
		for selectedDefID in pairs(selected) do
			if CanTransportLoadUnit(selectedDefID, unitDefID) and pools.SelectedTransportHasRoom(selectedDefID) then
				return CMD.LOAD_UNITS
			end
		end
	end
	if cache.isTransport[unitDefID] and pools.TransportHasRoom(unitID, unitDefID) then
		for selectedDefID in pairs(selected) do
			if CanTransportLoadUnit(unitDefID, selectedDefID) then
				return CMD.LOAD_ONTO
			end
		end
	end

	if not isSelected and pools.SelectionHas(selected, cache.canGuard) then
		return CMD.GUARD
	end
	return CMD.MOVE
end

pools.DefaultFeatureCommand = function(selected, featureID)
	local resurrectsTo = Spring.GetFeatureResurrect(featureID)
	if resurrectsTo and resurrectsTo ~= "" and pools.SelectionHas(selected, cache.canResurrect) then
		return CMD.RESURRECT
	end
	if
		not cache.unreclaimableFeatures[spFunc.GetFeatureDefID(featureID)]
		and pools.SelectionHas(selected, cache.canReclaim)
	then
		return CMD.RECLAIM
	end
	return CMD.MOVE
end

-- What a right click here orders, like the engine's default command in the world, which knows nothing of the PIP.
-- Returns the command (nil when nothing is selected) and its target (a unitID, a featureID + Game.maxUnits, or nil
-- for the ground).
-- unitID: the unit at the point when the caller has looked already, false when there is none
pools.ResolveDefaultCommand = function(wx, wz, unitID)
	local selected = Spring.GetSelectedUnitsCounts()
	if not selected or not next(selected) then
		return
	end

	if unitID == nil then
		unitID = GetUnitAtPoint(wx, wz)
	end
	local cmdID, kind, id, targetID = CMD.MOVE, nil, nil, nil
	if unitID then
		kind, id, targetID = "unit", unitID, unitID
		cmdID = pools.DefaultUnitCommand(selected, unitID)
	else
		local featureID = GetFeatureAtPoint(wx, wz)
		if featureID then
			kind, id, targetID = "feature", featureID, featureID + Game.maxUnits
			cmdID = pools.DefaultFeatureCommand(selected, featureID)
		end
	end

	-- other widgets change default commands in the world, so here too
	cmdID = widgetHandler:DefaultCommand(kind, id, cmdID) or cmdID

	if cmdID ~= CMD.MOVE and not Spring.GetCmdDescIndex(cmdID) then
		cmdID = CMD.MOVE
	end
	return cmdID, cmdID ~= CMD.MOVE and targetID or nil
end

-- What a command aims at when it is given at a point; those not listed go to the ground there
pools.commandTargets = {
	[CMD.ATTACK] = "unit",
	[CMD.MANUALFIRE] = "unit",
	[CMD.GUARD] = "unit",
	[CMD.REPAIR] = "unit",
	[CMD.CAPTURE] = "unit",
	[CMD.LOAD_UNITS] = "unit",
	[CMD.LOAD_ONTO] = "unit",
	[CMD.RECLAIM] = "any",
	[CMD.RESURRECT] = "feature",
	[GameCMD.UNIT_SET_TARGET] = "unit",
	[GameCMD.UNIT_SET_TARGET_NO_GROUND] = "unit",
	[GameCMD.MANUAL_LAUNCH] = "unit",
	[GameCMD.SHARE_UNIT] = "unit",
}

-- The commands of those that cannot be given to a point on the ground
pools.needsTarget = {
	[CMD.GUARD] = true,
	[CMD.REPAIR] = true,
	[CMD.CAPTURE] = true,
	[CMD.LOAD_UNITS] = true,
	[CMD.LOAD_ONTO] = true,
	[CMD.RECLAIM] = true,
	[CMD.RESURRECT] = true,
	[GameCMD.UNIT_SET_TARGET_NO_GROUND] = true,
}

-- targetID: a unitID or featureID + Game.maxUnits, false for the ground, nil to look for one at the point
local function IssueCommandAtPoint(cmdID, wx, wz, usingRMB, forceQueue, radius, targetID)
	local alt, ctrl, meta, shift = Spring.GetModKeyState()
	-- Respect InvertQueueKey setting (same as customformations widget)
	if Spring.GetInvertQueueKey() then
		shift = not shift
	end
	-- Force queue commands when explicitly requested (e.g., during formation drags)
	if forceQueue then
		shift = true
	end
	local cmdOpts = GetCmdOpts(alt, ctrl, meta, shift, usingRMB)

	-- An area command has no single target, and a build command goes to the position whatever stands there
	local isArea = radius and radius > 0
	local targetKind = not isArea and pools.commandTargets[cmdID]
	local id = nil
	if targetKind and targetID ~= nil then
		id = targetID or nil
	elseif targetKind == "unit" then
		id = GetUnitAtPoint(wx, wz)
	elseif targetKind == "any" then
		id = GetIDAtPoint(wx, wz)
	elseif targetKind == "feature" then
		local fID = GetFeatureAtPoint(wx, wz)
		id = fID and fID + Game.maxUnits
	end

	-- Allied units are no target for these: use the ground instead
	if
		id
		and (cmdID == CMD.ATTACK or cmdID == CMD.MANUALFIRE or cmdID == GameCMD.UNIT_SET_TARGET or cmdID == GameCMD.UNIT_SET_TARGET_NO_GROUND)
		and Spring.IsUnitAllied(id)
	then
		id = nil
	end

	if not id and not isArea and pools.needsTarget[cmdID] then
		return
	end

	if id then
		-- For LOAD_UNITS command, give order only to transport units
		if cmdID == CMD.LOAD_UNITS then
			local selectedUnits = Spring.GetSelectedUnits()
			local transports = {}

			-- Collect all transport units (using cache)
			for i = 1, #selectedUnits do
				local unitDefID = spFunc.GetUnitDefID(selectedUnits[i])
				if unitDefID and cache.isTransport[unitDefID] and (cache.transportCapacity[unitDefID] or 0) > 0 then
					transports[#transports + 1] = selectedUnits[i]
				end
			end
			if #transports > 0 then
				-- If multiple transports, convert to area command so they load different units
				if #transports > 1 then
					local ux, uy, uz = spFunc.GetUnitPosition(id)
					if ux then
						-- Use a small radius area command so transports will find different nearby units
						local smallRadius = 150
						for i = 1, #transports do
							Spring.GiveOrderToUnit(transports[i], cmdID, { ux, uy, uz, smallRadius }, cmdOpts.coded)
						end
					end
				else
					-- Single transport, give direct unit target
					Spring.GiveOrderToUnit(transports[1], cmdID, { id }, cmdOpts.coded)
				end
			end
		else
			GiveNotifyingOrder(cmdID, { id }, cmdOpts)
		end
	else
		if cmdID > 0 then
			-- Add radius for area commands if provided
			if isArea then
				-- For area LOAD_UNITS command, give order only to transport units individually
				if cmdID == CMD.LOAD_UNITS then
					local selectedUnits = Spring.GetSelectedUnits()

					-- Give order to each transport unit individually (using cache)
					-- This allows the engine to distribute targets naturally across multiple transports
					for i = 1, #selectedUnits do
						local unitDefID = spFunc.GetUnitDefID(selectedUnits[i])
						if
							unitDefID
							and cache.isTransport[unitDefID]
							and (cache.transportCapacity[unitDefID] or 0) > 0
						then
							Spring.GiveOrderToUnit(
								selectedUnits[i],
								cmdID,
								{ wx, spFunc.GetGroundHeight(wx, wz), wz, radius },
								cmdOpts.coded
							)
						end
					end
				else
					GiveNotifyingOrder(cmdID, { wx, spFunc.GetGroundHeight(wx, wz), wz, radius }, cmdOpts)
				end
			else
				GiveNotifyingOrder(cmdID, { wx, spFunc.GetGroundHeight(wx, wz), wz }, cmdOpts)
			end
		else
			-- Build command - check if it's an extractor/geo that needs spot snapping
			local buildDefID = -cmdID
			local resourceSpotFinder = WG.resource_spot_finder
			local resourceSpotBuilder = WG.resource_spot_builder

			if resourceSpotFinder and resourceSpotBuilder then
				local mexBuildings = resourceSpotBuilder.GetMexBuildings()
				local geoBuildings = resourceSpotBuilder.GetGeoBuildings()
				local isMex = mexBuildings and mexBuildings[buildDefID]
				local isGeo = geoBuildings and geoBuildings[buildDefID]
				local metalMap = resourceSpotFinder.isMetalMap

				-- Handle extractor snapping (skip on metal maps for mexes)
				if (isMex and not metalMap) or isGeo then
					local spot
					if isMex then
						-- Find nearest unoccupied metal spot
						local metalSpots = resourceSpotFinder.metalSpotsList
						spot = resourceSpotBuilder.FindNearestValidSpotForExtractor(wx, wz, metalSpots, buildDefID)
					else
						-- Find nearest unoccupied geo spot
						local geoSpots = resourceSpotFinder.geoSpotsList
						spot = resourceSpotBuilder.FindNearestValidSpotForExtractor(wx, wz, geoSpots, buildDefID)
					end

					if spot then
						-- Use PreviewExtractorCommand to get proper build position
						local pos = { wx, spFunc.GetGroundHeight(wx, wz), wz }
						local cmd = resourceSpotBuilder.PreviewExtractorCommand(pos, buildDefID, spot)

						if cmd and #cmd > 0 then
							-- Apply the command using ApplyPreviewCmds
							local constructors = isMex and resourceSpotBuilder.GetMexConstructors()
								or resourceSpotBuilder.GetGeoConstructors()
							resourceSpotBuilder.ApplyPreviewCmds({ cmd }, constructors, shift)
							return
						end
					end
					-- If no valid spot found, don't build anything
					return
				end
			end

			-- Regular building - just pass the position as-is (no additional snapping)
			-- The position should already be snapped from CalculateBuildDragPositions
			GiveNotifyingOrder(cmdID, { wx, spFunc.GetGroundHeight(wx, wz), wz, Spring.GetBuildFacing() }, cmdOpts)
		end
	end
end

-- Whether a unitID or featureID + Game.maxUnits is still there
pools.TargetExists = function(id)
	if id >= Game.maxUnits then
		return spFunc.ValidFeatureID(id - Game.maxUnits)
	end
	return spFunc.ValidUnitID(id)
end

-- Lets go of a right button drag that loads units, and of the command it made active
pools.CancelLoadDrag = function()
	if not interactionState.areaCommandIsTemporary then
		return
	end
	interactionState.areaCommandIsTemporary = false
	interactionState.areAreaDragging = false
	local _, cmdID = Spring.GetActiveCommand()
	if cmdID == CMD.LOAD_UNITS then
		Spring.SetActiveCommand(0)
	end
end

-- Lets go of a right button drag without giving an order
pools.CancelFormationDrag = function()
	pools.CancelLoadDrag()
	if not interactionState.areFormationDragging then
		return
	end
	interactionState.areFormationDragging = false
	interactionState.formationDragged = false
	interactionState.formationPathDrawn = false
	interactionState.formationDragShouldQueue = false
	WG.pipForceShift = nil
	if WG.customformations and WG.customformations.CancelFormation then
		WG.customformations.CancelFormation()
	end
end

-- A short right click: the default command at the point pressed. With a command active it only lets go of that
-- command, except that Attack attacks an enemy there (all as in the world).
pools.IssueRightClick = function()
	local wx, wz = interactionState.formationStartWX, interactionState.formationStartWZ
	local activeCmd = interactionState.formationActiveCmd
	if activeCmd then
		local unitID = activeCmd == CMD.ATTACK and GetUnitAtPoint(wx, wz)
		if unitID and not Spring.IsUnitAllied(unitID) then
			IssueCommandAtPoint(activeCmd, wx, wz, true, false, nil, unitID)
			local _, _, _, shift = Spring.GetModKeyState()
			if shift then
				interactionState.commandIssuedWithShift = true
				return
			end
		end
		Spring.SetActiveCommand(0)
		return
	end

	local cmdID, targetID = interactionState.formationDefaultCmd, interactionState.formationDefaultTarget
	if targetID and not pools.TargetExists(targetID) then
		cmdID, targetID = pools.ResolveDefaultCommand(wx, wz)
	end
	if cmdID then
		IssueCommandAtPoint(cmdID, wx, wz, true, false, nil, targetID or false)
	end
end

----------------------------------------------------------------------------------------------------
-- Callins
----------------------------------------------------------------------------------------------------

-- Register (or re-register) WG['minimap'] API for full compatibility with widgets
-- expecting the original minimap API. Called from Initialize and again from DrawScreen
-- when the standard Minimap widget is found active and needs to be disabled (its Initialize
-- may have overwritten our WG['minimap'] registration due to widget layer ordering).
local function RegisterMinimapWGAPI()
	if not isMinimapMode then
		return
	end
	WG.minimap = {}
	WG.minimap.getHeight = function()
		if miscState.minimapMinimized then
			return 0
		end
		if miscState.externalFrame.active then
			return miscState.externalFrame.outerHeight
		end
		local padding = WG.FlowUI and WG.FlowUI.elementPadding or 5
		return (render.dim.t - render.dim.b) + miscState.hist.StripH() + padding
	end
	WG.minimap.getMaxHeight = function()
		return math.floor(config.minimapModeMaxHeight * render.vsy), config.minimapModeMaxHeight
	end
	WG.minimap.setMaxHeight = function(value)
		Spring.SetConfigFloat("MinimapMaxHeight", value)
		config.minimapModeMaxHeight = value
		widget:ViewResize()
	end
	WG.minimap.getLeftClickMove = function()
		return config.leftButtonPansCamera
	end
	WG.minimap.setLeftClickMove = function(value)
		config.leftButtonPansCamera = value
		Spring.SetConfigInt("MinimapLeftClickMove", value and 1 or 0)
	end
	WG.minimap.isPipMinimapActive = function()
		return true
	end
	WG.minimap.isDrawingInPip = false
	WG.minimap.getScreenBounds = function()
		return render.dim.l, render.dim.b - miscState.hist.StripH(), render.dim.r, render.dim.t
	end
	WG.minimap.getVisibleWorldArea = function()
		return render.world.l, render.world.r, render.world.b, render.world.t
	end
	WG.minimap.getRotation = function()
		return render.minimapRotation or 0
	end
	WG.minimap.getNormalizedVisibleArea = function()
		local normVisLeft = render.world.l / mapInfo.mapSizeX
		local normVisRight = render.world.r / mapInfo.mapSizeX
		local normVisBottom = render.world.b / mapInfo.mapSizeZ
		local normVisTop = render.world.t / mapInfo.mapSizeZ
		return normVisLeft, normVisRight, normVisBottom, normVisTop
	end
	WG.minimap.getZoomLevel = function()
		return mapInfo.mapSizeX / (render.world.r - render.world.l)
	end
	WG.minimap.getShowSpectatorPings = function()
		return config.showSpectatorPings
	end
	WG.minimap.setShowSpectatorPings = function(value)
		config.showSpectatorPings = value
	end
	WG.minimap.getEngineMinimapFallback = function()
		return config.engineMinimapFallback
	end
	WG.minimap.setEngineMinimapFallback = function(value)
		config.engineMinimapFallback = value
		if not value and miscState.engineMinimapActive then
			-- Turning off fallback while engine minimap is showing: restore icon scale and re-minimize
			if miscState.baseMinimapIconScale then
				Spring.SendCommands("minimap unitsize " .. miscState.baseMinimapIconScale)
				Spring.SetConfigFloat("MinimapIconScale", miscState.baseMinimapIconScale)
				gl4Icons.iconScaleExpiry = 0 -- invalidate cached read
				miscState.baseMinimapIconScale = nil
			end
			Spring.SendCommands("minimap minimize 1")
			miscState.engineMinimapActive = false
			pipR2T.contentNeedsUpdate = true
			pipR2T.unitsNeedsUpdate = true
		end
	end
	WG.minimap.getEngineMinimapFallbackThreshold = function()
		return config.engineMinimapFallbackThreshold
	end
	WG.minimap.setEngineMinimapFallbackThreshold = function(value)
		config.engineMinimapFallbackThreshold = value
	end
	WG.minimap.getEngineMinimapExplosionOverlay = function()
		return config.engineMinimapExplosionOverlay
	end
	WG.minimap.setEngineMinimapExplosionOverlay = function(value)
		config.engineMinimapExplosionOverlay = value
	end
	WG.minimap.setBaseIconScale = function(value)
		if miscState.engineMinimapActive then
			miscState.baseMinimapIconScale = value
		end
	end

	-- Inside another widget's frame (gui_minimap_flowui2): l, b, r, t the screen rect of the map and
	-- the timeline strip under it, outerHeight how far down from the screen's top the frame reaches
	-- (what getHeight reports). The frame draws the background, blur and buttons. No arguments: back
	-- to its own frame. resizing: the frame's size is being dragged, so only the rect and the zoom
	-- follow and the map's picture is redrawn when a call without it ends the drag (as when its own
	-- corner is dragged).
	WG.minimap.setExternalFrame = function(l, b, r, t, outerHeight, resizing)
		local ext = miscState.externalFrame
		if not l and not ext.active then
			return
		end
		ext.active = l ~= nil
		if l then
			ext.l, ext.b, ext.r, ext.t = l, b, r, t
			ext.outerHeight = outerHeight or (render.vsy - b)
		end
		if resizing and l then
			uiState.areResizing = true
			local oldWidth = render.dim.r - render.dim.l
			local w = math.floor(r - l)
			local h = math.floor(t - b - miscState.hist.StripH())
			render.dim.l, render.dim.r = math.floor(l), math.floor(l) + w
			render.dim.b, render.dim.t = math.floor(t) - h, math.floor(t)
			-- the same world area stays in view: the zoom scales with the width, never below the fit
			local rotDeg = math.abs((render.minimapRotation or 0) * 180 / math.pi) % 180
			local sideways = rotDeg > 45 and rotDeg < 135
			local fitX = (sideways and h or w) / mapInfo.mapSizeX
			local fitZ = (sideways and w or h) / mapInfo.mapSizeZ
			minimapModeMinZoom = math.min(fitX, fitZ)
			if oldWidth > 0 and w ~= oldWidth then
				cameraState.zoom = cameraState.zoom * w / oldWidth
				cameraState.targetZoom = cameraState.targetZoom * w / oldWidth
			end
			if cameraState.zoom < minimapModeMinZoom then
				cameraState.zoom, cameraState.targetZoom = minimapModeMinZoom, minimapModeMinZoom
			end
			local pipWidth, pipHeight = GetEffectivePipDimensions()
			local visibleW, visibleH = pipWidth / cameraState.zoom, pipHeight / cameraState.zoom
			cameraState.wcx = ClampCameraAxis(cameraState.wcx, visibleW, mapInfo.mapSizeX, config.mapEdgeMargin)
			cameraState.wcz = ClampCameraAxis(cameraState.wcz, visibleH, mapInfo.mapSizeZ, config.mapEdgeMargin)
			cameraState.targetWcx, cameraState.targetWcz = cameraState.wcx, cameraState.wcz
			RecalculateWorldCoordinates()
			RecalculateGroundTextureCoordinates()
			return
		end
		uiState.areResizing = false
		widget:ViewResize(render.vsx, render.vsy)
		pipR2T.frameNeedsUpdate = true
		UpdateGuishaderBlur()
	end
	-- the timeline strip's height under the map (0 while hidden): the frame's rect includes it
	WG.minimap.getStripHeight = function()
		return miscState.hist.StripH()
	end
	WG.minimap.isMinimized = function()
		return miscState.minimapMinimized
	end
	-- the buttons it shows on hover, for a frame to draw: { command, texture, active, tooltip }
	-- (a reused list, rebuilt with its own list of them, at most 4 times a second)
	WG.minimap.getFrameButtons = function()
		return ui.FrameButtons()
	end
	WG.minimap.pressFrameButton = function(command)
		for _, btn in ipairs(buttons) do
			if btn.command == command and btn.OnPress then
				btn.OnPress()
				return true
			end
		end
		return false
	end
end

function ResolveApiTransitionTime(transitionTime)
	if type(transitionTime) == "number" and transitionTime >= 0 then
		return transitionTime
	end
	return config.switchTransitionTime or 0
end

function StartApiTransition(transitionTime)
	local duration = ResolveApiTransitionTime(transitionTime)
	if duration <= 0 then
		miscState.apiTransitionEndTime = 0
		miscState.apiTransitionCenterSmoothness = nil
		miscState.apiTransitionZoomSmoothness = nil
		return 0
	end

	-- Set smoothness so we reach ~95% of the target within the requested duration.
	local smoothness = 2.995732273553991 / duration
	miscState.apiTransitionEndTime = os.clock() + duration + 0.05
	miscState.apiTransitionCenterSmoothness = smoothness
	miscState.apiTransitionZoomSmoothness = smoothness
	return duration
end

function DisableAutoCameraModes()
	if miscState.tvEnabled then
		miscState.tvEnabled = false
	end
	pipTV.camera.active = false
	miscState.activityFocusActive = false
	if WG.pipTVFocus then
		WG.pipTVFocus[pipNumber] = nil
		if not next(WG.pipTVFocus) then
			WG.pipTVFocus = nil
		end
	end
end

-- Points a PIP that was not pointed anywhere this game at the player's base: the own structure
-- nearest the cost-weighted middle of them (any own unit without structures), else the start position.
function FocusCameraOnOwnUnits()
	if
		Spring.GetSpectatingState()
		or interactionState.areTracking
		or interactionState.trackingPlayerID
		or miscState.tvEnabled
	then
		return
	end
	local units = Spring.GetTeamUnits(Spring.GetLocalTeamID()) or {}
	local xs, zs, costs, count, structures = {}, {}, {}, 0, false
	for i = 1, #units do
		local unitDefID = Spring.GetUnitDefID(units[i])
		local isStructure = cache.isBuilding[unitDefID] == true
		if isStructure and not structures then
			structures, count = true, 0 -- a base: only its structures count from here on
		end
		if isStructure == structures then
			local x, _, z = Spring.GetUnitPosition(units[i])
			if x then
				count = count + 1
				xs[count], zs[count], costs[count] = x, z, math.max(cache.unitCost[unitDefID] or 1, 1)
			end
		end
	end

	local focusX, focusZ = miscState.startX, miscState.startZ
	if count > 0 then
		local midX, midZ, total = 0, 0, 0
		for i = 1, count do
			midX, midZ, total = midX + xs[i] * costs[i], midZ + zs[i] * costs[i], total + costs[i]
		end
		midX, midZ = midX / total, midZ / total
		local nearest = math.huge
		for i = 1, count do
			local distSq = (xs[i] - midX) ^ 2 + (zs[i] - midZ) ^ 2
			if distSq < nearest then
				nearest, focusX, focusZ = distSq, xs[i], zs[i]
			end
		end
		miscState.cameraPointed = true
	elseif not focusX or focusX < 0 then
		return
	end

	local pipWidth, pipHeight = GetEffectivePipDimensions()
	local zoom = cameraState.targetZoom
	cameraState.wcx = ClampCameraAxis(focusX, pipWidth / zoom, mapInfo.mapSizeX, config.mapEdgeMargin)
	cameraState.wcz = ClampCameraAxis(focusZ, pipHeight / zoom, mapInfo.mapSizeZ, config.mapEdgeMargin)
	cameraState.targetWcx, cameraState.targetWcz = cameraState.wcx, cameraState.wcz
end

function ApplyApiCameraTarget(targetWcx, targetWcz, targetZoom, transitionTime, clearTracking)
	local hasPos = (type(targetWcx) == "number") or (type(targetWcz) == "number")
	local hasZoom = (type(targetZoom) == "number")
	if not hasPos and not hasZoom then
		return false
	end

	if clearTracking then
		interactionState.areTracking = nil
		interactionState.trackingPlayerID = nil
	end

	DisableAutoCameraModes()

	if hasZoom then
		cameraState.targetZoom = math.max(GetEffectiveZoomMin(), math.min(GetEffectiveZoomMax(), targetZoom))
	end

	if hasPos then
		miscState.cameraPointed = true
		local desiredWcx = (type(targetWcx) == "number") and targetWcx or cameraState.targetWcx
		local desiredWcz = (type(targetWcz) == "number") and targetWcz or cameraState.targetWcz
		local pipWidth, pipHeight = GetEffectivePipDimensions()
		local visibleWorldWidth = pipWidth / cameraState.targetZoom
		local visibleWorldHeight = pipHeight / cameraState.targetZoom

		if IsAtMinimumZoom(cameraState.targetZoom) then
			cameraState.targetWcx = mapInfo.mapSizeX / 2
			cameraState.targetWcz = mapInfo.mapSizeZ / 2
		else
			cameraState.targetWcx =
				ClampCameraAxis(desiredWcx, visibleWorldWidth, mapInfo.mapSizeX, config.mapEdgeMargin)
			cameraState.targetWcz =
				ClampCameraAxis(desiredWcz, visibleWorldHeight, mapInfo.mapSizeZ, config.mapEdgeMargin)
		end
	end

	local duration = StartApiTransition(transitionTime)
	if duration <= 0 then
		cameraState.wcx = cameraState.targetWcx
		cameraState.wcz = cameraState.targetWcz
		cameraState.zoom = cameraState.targetZoom
		RecalculateWorldCoordinates()
		RecalculateGroundTextureCoordinates()
	end

	pipR2T.frameNeedsUpdate = true
	pipR2T.contentNeedsUpdate = true
	pipR2T.unitsNeedsUpdate = true
	return true
end

function BuildTrackUnitArray(unitsOrUnitID)
	local trackingUnits = {}
	if type(unitsOrUnitID) == "number" then
		trackingUnits[1] = unitsOrUnitID
	elseif type(unitsOrUnitID) == "table" then
		for _, unitID in pairs(unitsOrUnitID) do
			if type(unitID) == "number" then
				trackingUnits[#trackingUnits + 1] = unitID
			end
		end
	end

	if #trackingUnits == 0 then
		return nil
	end

	return trackingUnits
end

function TrackUnitsApi(unitsOrUnitID, transitionTime)
	local trackingUnits = BuildTrackUnitArray(unitsOrUnitID)
	if not trackingUnits then
		return false
	end

	DisableAutoCameraModes()
	interactionState.trackingPlayerID = nil
	interactionState.areTracking = trackingUnits
	cameraState.zoomToCursorActive = false
	UpdateTracking()

	local duration = StartApiTransition(transitionTime)
	if duration <= 0 then
		cameraState.wcx = cameraState.targetWcx
		cameraState.wcz = cameraState.targetWcz
		RecalculateWorldCoordinates()
		RecalculateGroundTextureCoordinates()
	end

	pipR2T.frameNeedsUpdate = true
	pipR2T.contentNeedsUpdate = true
	pipR2T.unitsNeedsUpdate = true
	pipR2T.losNeedsUpdate = true
	return true
end

function TrackPlayerApi(playerID, transitionTime)
	if type(playerID) ~= "number" then
		return false
	end

	local myPlayerID = Spring.GetLocalPlayerID()
	if playerID == myPlayerID then
		return false
	end

	local name, active, isSpec, _, allyTeamID = spFunc.GetPlayerInfo(playerID, false)
	if not name or not active or isSpec then
		return false
	end
	-- Enemies don't share their camera with a player
	if not Spring.GetSpectatingState() and allyTeamID ~= Spring.GetLocalAllyTeamID() then
		return false
	end

	DisableAutoCameraModes()
	interactionState.trackingPlayerID = playerID
	interactionState.areTracking = nil
	cameraState.zoomToCursorActive = false
	StartApiTransition(transitionTime or 0) -- No time given: ease over at the tracking speed

	pipR2T.frameNeedsUpdate = true
	pipR2T.contentNeedsUpdate = true
	pipR2T.unitsNeedsUpdate = true
	pipR2T.losNeedsUpdate = true
	return true
end

function ClearTrackingApi()
	local hadPlayerTracking = interactionState.trackingPlayerID ~= nil
	local hadTracking = interactionState.trackingPlayerID or interactionState.areTracking
	interactionState.trackingPlayerID = nil
	interactionState.areTracking = nil
	cameraState.zoomToCursorActive = false
	pipR2T.frameNeedsUpdate = true
	pipR2T.losNeedsUpdate = true
	if hadPlayerTracking then
		ZoomOutToFullMapView()
	end
	return hadTracking and true or false
end

local function cancelInteraction()
	interactionState.areDragging = false
	interactionState.arePanning = false
	interactionState.areCentering = false
	interactionState.areIncreasingZoom = false
	interactionState.areDecreasingZoom = false
	interactionState.areBoxSelecting = false
	interactionState.areBoxDeselecting = false
	pools.CancelFormationDrag()
	interactionState.areBuildDragging = false
	interactionState.areAreaDragging = false
	interactionState.leftMousePressed = false
	interactionState.rightMousePressed = false
	interactionState.middleMousePressed = false
	interactionState.middleMouseMoved = false
	interactionState.pipMinimapDragging = false
	interactionState.worldCameraDragging = false
	interactionState.minimizeButtonDragging = false
	interactionState.minimizeButtonClickStartX = 0
	interactionState.minimizeButtonClickStartY = 0
	interactionState.isMouseOverPip = false
end

function SetInteractionLockedApi(locked)
	miscState.apiInteractionLocked = (locked and true) or false

	if miscState.apiInteractionLocked then
		-- Cancel current input state to avoid sticky drag/pan modes while locked.
		cancelInteraction()
	end

	pipR2T.frameNeedsUpdate = true
	return miscState.apiInteractionLocked
end

-- The handler does not filter DrawWorld, DrawInMiniMap, or the API.
function FollowHandlerHidden()
	local hidden = widgetHandler:IsComponentHidden(isMinimapMode and "minimap" or "pip")
	if hidden and isMinimapMode then
		-- a camera anchor or the Minimap widget shutting down can bring the engine's minimap back
		gl.SlaveMiniMap(true)
		local _, _, _, _, engineMinimized = Spring.GetMiniMapGeometry()
		if not engineMinimized then
			Spring.SendCommands("minimap minimize 1")
		end
	end
	if hidden == miscState.handlerHidden then
		return
	end
	miscState.handlerHidden = hidden
	if hidden then
		cancelInteraction()
		if WG.info and WG.info.clearCustomHover then
			WG.info.clearCustomHover()
		end
	end
	UpdateGuishaderBlur()
	pipR2T.frameNeedsUpdate = true
end

function SetStateApi(stateData, transitionTime)
	if type(stateData) ~= "table" then
		return false
	end

	local stateTrackingPlayerID = stateData.trackingPlayerID
	local stateTrackedUnits = stateData.trackedUnits
	local stateWcx = stateData.targetWcx or stateData.wcx
	local stateWcz = stateData.targetWcz or stateData.wcz
	local stateZoom = stateData.targetZoom or stateData.zoom

	if type(stateTrackingPlayerID) == "number" then
		local ok = TrackPlayerApi(stateTrackingPlayerID, transitionTime)
		if not ok then
			return false
		end
		if type(stateWcx) == "number" or type(stateWcz) == "number" or type(stateZoom) == "number" then
			ApplyApiCameraTarget(stateWcx, stateWcz, stateZoom, transitionTime, false)
		end
		return true
	end

	if type(stateTrackedUnits) == "table" and next(stateTrackedUnits) ~= nil then
		local ok = TrackUnitsApi(stateTrackedUnits, transitionTime)
		if not ok then
			return false
		end
		if type(stateZoom) == "number" then
			ApplyApiCameraTarget(nil, nil, stateZoom, transitionTime, false)
		end
		return true
	end

	return ApplyApiCameraTarget(stateWcx, stateWcz, stateZoom, transitionTime, true)
end

function ZoomOutFullApi(transitionTime)
	-- Match minimap-style overview: center camera and use effective minimum zoom.
	local zoomMin = GetEffectiveZoomMin()
	local centerX = mapInfo.mapSizeX / 2
	local centerZ = mapInfo.mapSizeZ / 2
	return ApplyApiCameraTarget(centerX, centerZ, zoomMin, transitionTime, true)
end

-- Minimap mode: return to the full-map overview after exiting player camera tracking,
-- so the pip always goes back to showing the whole map. Sets camera targets and lets
-- the regular smoothing animate the pull-back. Returns true when applied; false in
-- normal PIP mode (camera is left where tracking ended).
function ZoomOutToFullMapView()
	if not (isMinimapMode and minimapModeMinZoom) then
		return false
	end
	cameraState.targetZoom = GetEffectiveZoomMin()
	cameraState.targetWcx = mapInfo.mapSizeX / 2
	cameraState.targetWcz = mapInfo.mapSizeZ / 2
	cameraState.zoomOutSpeed = config.playerTrackingSpeed
	cameraState.zoomToCursorActive = false
	pipR2T.frameNeedsUpdate = true
	pipR2T.contentNeedsUpdate = true
	return true
end

function StartDebugCameraSequenceApi()
	SetInteractionLockedApi(true)
	miscState.apiDebugSequence = {
		startFrame = Spring.GetGameFrame(),
		startTime = os.clock(),
		stage = 0,
		stageTime = os.clock(),
	}
	return miscState.apiDebugSequence.startFrame
end

function UpdateDebugCameraSequenceApi(now)
	local seq = miscState.apiDebugSequence
	if not seq then
		return
	end

	if seq.stage == 0 then
		if now - seq.startTime >= 2 then
			local commanderID = FindMyCommander and FindMyCommander() or nil
			if commanderID then
				TrackUnitsApi(commanderID, 0.35)
				ApplyApiCameraTarget(nil, nil, 0.35, 0.35, false)
			else
				ApplyApiCameraTarget(mapInfo.mapSizeX / 2, mapInfo.mapSizeZ / 2, 0.35, 2.0, true)
			end
			seq.stage = 1
			seq.stageTime = now
		end
	elseif seq.stage == 1 then
		if now - seq.stageTime >= 4 then
			ClearTrackingApi()
			ApplyApiCameraTarget(mapInfo.mapSizeX / 2, mapInfo.mapSizeZ / 2, nil, 2.0, true)
			seq.stage = 2
			seq.stageTime = now
		end
	elseif seq.stage == 2 then
		if now - seq.stageTime >= 2 then
			ZoomOutFullApi(0.35)
			seq.stage = 3
			seq.stageTime = now
		end
	else
		if now - seq.stageTime >= 0.5 then
			SetInteractionLockedApi(false)
			miscState.apiDebugSequence = nil
		end
	end
end

function RegisterPipGlobal(name, func)
	-- (handler = true: this is the handler itself, which takes the owner first. Without it the function
	-- became a key the handler kept, and with it every PIP ever switched off)
	widgetHandler:RegisterGlobal(widget, name, func)
	local globals = miscState.registeredPipGlobals
	globals[#globals + 1] = name
end

function RegisterPipGlobalApis(pipApi)
	RegisterPipGlobal("PIPSetCamera" .. pipNumber, pipApi.SetCamera)
	RegisterPipGlobal("PIPSetState" .. pipNumber, pipApi.SetState)
	RegisterPipGlobal("PIPZoomOutFull" .. pipNumber, pipApi.ZoomOutFull)
	RegisterPipGlobal("PIPSetInteractionLocked" .. pipNumber, pipApi.SetInteractionLocked)
	RegisterPipGlobal("PIPDebugCameraSequence" .. pipNumber, pipApi.DebugCameraSequence)
	RegisterPipGlobal("PIPSetPosition" .. pipNumber, pipApi.SetPosition)
	RegisterPipGlobal("PIPSetZoom" .. pipNumber, pipApi.SetZoom)
	RegisterPipGlobal("PIPTrackUnits" .. pipNumber, pipApi.TrackUnits)
	RegisterPipGlobal("PIPTrackPlayer" .. pipNumber, pipApi.TrackPlayer)
	RegisterPipGlobal("PIPClearTracking" .. pipNumber, pipApi.ClearTracking)
	RegisterPipGlobal("PIPGetState" .. pipNumber, pipApi.GetState)
end

function widget:Initialize()
	if not gl.CreateShader then -- no shader support, so just remove the widget itself, especially for headless
		widgetHandler:RemoveWidget(self)
		return
	end

	-- switched on by hand (not loaded with the interface): open, whatever state it was last left in
	if not isMinimapMode and not widgetHandler.startingUp then
		uiState.inMinMode = false
	end

	-- Avoid lazy texture loads stalling the first button-strip draw on hover, and the first projectile
	-- draw (the atlas load took ~15 ms).
	drawData.buttonTexturePreloadList = gl.CreateList(function()
		for i = 1, #buttons do
			glFunc.Texture(buttons[i].texture)
			if buttons[i].activeTexture then
				glFunc.Texture(buttons[i].activeTexture)
			end
		end
		glFunc.Texture(gl4Prim.quadAtlasTexture)
		glFunc.Texture(false)
	end)

	drawData.unitOutlineList = gl.CreateList(function()
		glFunc.BeginEnd(GL.LINE_LOOP, function()
			glFunc.Vertex(1, 0, 1)
			glFunc.Vertex(1, 0, -1)
			glFunc.Vertex(-1, 0, -1)
			glFunc.Vertex(-1, 0, 1)
		end)
	end)

	drawData.radarDotList = gl.CreateList(function()
		glFunc.Texture("LuaUI/Images/pip/PipBlip.png")
		glFunc.BeginEnd(glConst.QUADS, function()
			glFunc.Vertex(config.iconRadius, config.iconRadius)
			glFunc.Vertex(config.iconRadius, -config.iconRadius)
			glFunc.Vertex(-config.iconRadius, -config.iconRadius)
			glFunc.Vertex(-config.iconRadius, config.iconRadius)
		end)
		glFunc.Texture(false)
	end)

	-- The per-def tables are the same in every PIP: one that already runs hands over its own, which
	-- leaves the def loops below nothing to read.
	local shared
	for n = 0, 4 do
		local sibling = n ~= pipNumber and WG["pip" .. n]
		shared = sibling and sibling.GetDefTables and sibling.GetDefTables()
		if shared then
			break
		end
	end
	if shared then
		for name, source in pairs(shared.cache) do
			local target = cache[name]
			if target then
				for defID, value in pairs(source) do
					target[defID] = value
				end
			end
		end
		for defID, layer in pairs(shared.unitDefLayer) do
			gl4Icons.unitDefLayer[defID] = layer
		end
		gl4Icons.maxLayer = shared.maxLayer
		cache.maxUnitRadius, cache.maxIconSize = shared.maxUnitRadius, shared.maxIconSize
		cache.maxFeatureRadius = shared.maxFeatureRadius
	end

	local iconTypes = shared and {} or require("gamedata/icontypes")
	-- customParams, weapons, visuals and damages are new tables on every read: read each once per def
	for uDefID, uDef in pairs(shared and {} or UnitDefs) do
		local customParams, weapons, modCategories = uDef.customParams, uDef.weapons, uDef.modCategories
		cache.xsizes[uDefID] = uDef.xsize * 4
		cache.zsizes[uDefID] = uDef.zsize * 4
		cache.radiusSqs[uDefID] = uDef.radius * uDef.radius
		if uDef.isFactory then
			cache.isFactory[uDefID] = true
		end
		if (uDef.buildSpeed or 0) > 0 or uDef.isBuilder or uDef.isFactory then
			cache.isBuilder[uDefID] = true
		end
		-- Factories have these flags from being builders, but can only guard
		if not uDef.isFactory then
			cache.canReclaim[uDefID] = uDef.canReclaim or nil
			cache.canResurrect[uDefID] = uDef.canResurrect or nil
			cache.canAssist[uDefID] = uDef.canAssist or nil
			cache.canRepair[uDefID] = uDef.canRepair or nil
		end
		cache.canGuard[uDefID] = uDef.canGuard or nil
		cache.unreclaimableUnits[uDefID] = not uDef.reclaimable or nil
		cache.unrepairableUnits[uDefID] = not uDef.repairable or nil
		cache.isWall[uDefID] = customParams.objectify and true or nil
		if uDef.iconType and iconTypes[uDef.iconType] and iconTypes[uDef.iconType].bitmap then
			cache.unitIcon[uDefID] = iconTypes[uDef.iconType]
			cache.maxIconSize = math.max(cache.maxIconSize or 1, iconTypes[uDef.iconType].size or 1)
		end
		-- Cache unitpic path using engine's #unitDefID syntax (handles all buildpic variations automatically)
		cache.unitPic[uDefID] = "#" .. uDefID

		-- Cache transport properties
		if uDef.isTransport then
			cache.isTransport[uDefID] = true
			cache.transportCapacity[uDefID] = uDef.transportCapacity or 0
			cache.transportSize[uDefID] = uDef.transportSize
			cache.transportMass[uDefID] = uDef.transportMass
			cache.minTransportSize[uDefID] = uDef.minTransportSize
		end
		if uDef.cantBeTransported then
			cache.cantBeTransported[uDefID] = true
		end
		cache.unitMass[uDefID] = uDef.mass

		-- Cache movement properties
		if uDef.canMove then
			cache.canMove[uDefID] = true
		end
		if uDef.canFly then
			cache.canFly[uDefID] = true
		end
		if uDef.isBuilding then
			cache.isBuilding[uDefID] = true
		elseif uDef.speed == 0 and not uDef.canFly then
			cache.isPseudoBuilding[uDefID] = true
		end
		-- not shown on the map, so no unitpic either when zoomed in
		local icon = cache.unitIcon[uDefID]
		if
			(icon and icon.bitmap == "icons/blank.png")
			or customParams.decoration
			or customParams.not_drawn
			or string.sub(uDef.name, 1, 7) == "critter"
		then
			cache.isHidden[uDefID] = true
		else
			-- bounds the search in GetUnitAtPoint (an invisible helper unit's empty model has a radius of 17,000)
			cache.maxUnitRadius = math.max(cache.maxUnitRadius or 0, uDef.radius or 0)
		end
		if
			customParams.iscommander
			or customParams.isdecoycommander
			or customParams.isscavcommander
			or customParams.isscavdecoycommander
		then
			cache.isCommander[uDefID] = true
			if customParams.decoyfor then
				cache.isDecoyCommander[uDefID] = true
			end
			if customParams.isscavcommander or customParams.isscavdecoycommander then
				cache.isScavCommander[uDefID] = true
			end
		end
		cache.unitCost[uDefID] = uDef.metalCost + uDef.energyCost / 60
		cache.unitMaxHealth[uDefID] = uDef.health or 1

		-- icon draw layer (render order) comes from the icontype's drawOrder, like the engine's sorting
		local iconType = uDef.iconType and iconTypes[uDef.iconType]
		local order = iconType and iconType.drawOrder or iconTypes.default.drawOrder or gl4Icons.LAYER_GROUND
		gl4Icons.unitDefLayer[uDefID] = order
		if order > gl4Icons.maxLayer then
			gl4Icons.maxLayer = order
		end

		-- Cache combat properties
		local hasGroundAttack = false
		local isEmpOnlyAttacker = false
		if weapons and #weapons > 0 then
			isEmpOnlyAttacker = true
			for _, weapon in ipairs(weapons) do
				local weaponDef = WeaponDefs[weapon.weaponDef]
				if not (weaponDef and weaponDef.paralyzer) then
					isEmpOnlyAttacker = false
					break
				end
			end
		end
		if isEmpOnlyAttacker then
			cache.empOnlyAttacker[uDefID] = true
		end
		if not (modCategories and modCategories.empable) then
			cache.unEmpableUnit[uDefID] = true
		end
		if weapons and #weapons > 0 then
			-- Check if unit has any non-shield weapons
			for _, weapon in ipairs(weapons) do
				local weaponDef = WeaponDefs[weapon.weaponDef]
				if weaponDef and not weaponDef.isShield then
					cache.canAttack[uDefID] = true
					-- Check if this weapon can hit ground/sea targets (for air attacker detection)
					if not weaponDef.onlyTargets then
						hasGroundAttack = true
					elseif weaponDef.onlyTargets and not weaponDef.onlyTargets.vtol then
						hasGroundAttack = true
					end
					break
				end
			end
		end
		-- Air attacker: flying unit that can hit ground units (bombers, gunships, strike fighters)
		if uDef.canFly and hasGroundAttack then
			cache.isAirAttacker[uDefID] = true
		end
		-- Expensive eco building: non-commander building with high cost (T2+ mex, fusion, etc.)
		local unitCost = cache.unitCost[uDefID] or 0
		if uDef.isBuilding and unitCost >= 1000 and not customParams.iscommander then
			cache.isExpensiveEco[uDefID] = true
		end
	end

	for fDefID, fDef in pairs(shared and {} or FeatureDefs) do
		if fDef.modelname == "" then
			cache.noModelFeatures[fDefID] = true
		end
		if fDef.reclaimable ~= nil and not fDef.reclaimable then
			cache.unreclaimableFeatures[fDefID] = true
		end
		-- half the footprint, corner included
		local fx, fz = 4 * fDef.xsize, 4 * fDef.zsize
		cache.featureRadiusSqs[fDefID] = fx * fx + fz * fz
		cache.maxFeatureRadius = math.max(cache.maxFeatureRadius or 0, math.sqrt(fx * fx + fz * fz))
	end

	-- Initialize LOS texture (a fraction of map size)
	local losTexWidth = math.max(1, math.floor(mapInfo.mapSizeX / pipR2T.losTexScale))
	local losTexHeight = math.max(1, math.floor(mapInfo.mapSizeZ / pipR2T.losTexScale))
	pipR2T.losTex = gl.CreateTexture(losTexWidth, losTexHeight, {
		target = GL.TEXTURE_2D,
		format = GL.RGBA8, -- RGBA for proper greyscale rendering
		fbo = true,
		min_filter = GL.LINEAR, -- Use linear filtering for smooth/blurred appearance
		mag_filter = GL.LINEAR,
		wrap_s = GL.CLAMP_TO_EDGE,
		wrap_t = GL.CLAMP_TO_EDGE,
	})

	-- Initialize decal overlay texture (covers full map at reduced resolution)
	-- White clear = multiply identity (no darkening); circles darken where decals exist
	local decalTexWidth = math.max(1, math.floor(mapInfo.mapSizeX / pipR2T.decalTexScale))
	local decalTexHeight = math.max(1, math.floor(mapInfo.mapSizeZ / pipR2T.decalTexScale))
	pipR2T.decalTex = gl.CreateTexture(decalTexWidth, decalTexHeight, {
		target = GL.TEXTURE_2D,
		format = GL.RGBA8,
		fbo = true,
		min_filter = GL.LINEAR,
		mag_filter = GL.LINEAR,
		wrap_s = GL.CLAMP_TO_EDGE,
		wrap_t = GL.CLAMP_TO_EDGE,
	})

	-- Initialize LOS shader for red-to-greyscale conversion
	shaders.los = gl.CreateShader(shaders.losCode)
	if not shaders.los then
		Spring.Echo("PIP: Failed to compile LOS shader, LOS overlay will be disabled")
		Spring.Echo("PIP: Shader log: " .. (gl.GetShaderLog() or "no log"))
		if pipR2T.losTex then
			gl.DeleteTexture(pipR2T.losTex)
			pipR2T.losTex = nil
		end
	else
		shaders.losShowRadarLoc = gl.GetUniformLocation(shaders.los, "showRadar")
	end

	-- only with the fog of war widget around; without it the pass never draws
	shaders.shroud = gl.CreateShader(shaders.shroudCode)
	if shaders.shroud then
		shaders.shroudLoc = gl.GetUniformLocation(shaders.shroud, "shroud")
		shaders.shroudEdgeLoc = gl.GetUniformLocation(shaders.shroud, "edge")
		shaders.shroudCloudLoc = gl.GetUniformLocation(shaders.shroud, "cloud")
		shaders.shroudFlowLoc = gl.GetUniformLocation(shaders.shroud, "flow")
		shaders.shroudDriftLoc = gl.GetUniformLocation(shaders.shroud, "drift")
	else
		Spring.Echo("PIP: Failed to compile shroud shader: " .. (gl.GetShaderLog() or "no log"))
	end

	shaders.CreateMapMarker()

	-- Initialize decal overlay shaders + GL4 quad VBO
	if pipUseGeometryShader then
		shaders.decalGS = gl.CreateShader(shaders.decalCode)
		if not shaders.decalGS then
			Spring.Echo("PIP: Failed to compile decal geometry shader")
			Spring.Echo("PIP: Shader log: " .. (gl.GetShaderLog() or "no log"))
		end
	end
	shaders.decal = gl.CreateShader(shaders.decalCodeNoGS)
	if not shaders.decal then
		Spring.Echo("PIP: Failed to compile decal shader")
		Spring.Echo("PIP: Shader log: " .. (gl.GetShaderLog() or "no log"))
	else
		InitGL4Decals()
	end

	-- Initialize decal blit shader (for reduced-strength overlay on engine minimap)
	shaders.decalBlit = gl.CreateShader(shaders.decalBlitCode)
	if shaders.decalBlit then
		shaders.decalBlitLocs = {
			strength = gl.GetUniformLocation(shaders.decalBlit, "strength"),
		}
	else
		Spring.Echo("PIP: Failed to compile decal blit shader")
		Spring.Echo("PIP: Shader log: " .. (gl.GetShaderLog() or "no log"))
	end

	-- Initialize minimap+shading compositing shader
	shaders.minimapShading = gl.CreateShader(shaders.minimapShadingCode)
	if shaders.minimapShading then
		shaders.minimapShadingLocs = {
			infoUvMult = gl.GetUniformLocation(shaders.minimapShading, "infoUvMult"),
			infoTexMul = gl.GetUniformLocation(shaders.minimapShading, "infoTexMul"),
		}
	else
		Spring.Echo("PIP: Failed to compile minimap shading shader")
		Spring.Echo("PIP: Shader log: " .. (gl.GetShaderLog() or "no log"))
	end

	-- Initialize water shader if map has water
	if mapInfo.hasWater then
		-- Bake all map-static uniforms into the program at link time; per-render code
		-- (shaders.SetWaterDynamicUniforms) then only updates the few dynamic uniforms
		-- through cached locations instead of ~30 GetUniformLocation lookups per render
		local wr, wg, wb, wa
		if mapInfo.voidWater then
			wr, wg, wb, wa = 0, 0, 0, 1
		elseif mapInfo.isLava then
			wr, wg, wb, wa = 0.22, 0, 0, 1
		else
			wr, wg, wb, wa = 0.08, 0.11, 0.22, 0.5
		end
		local staticFloats = {
			waterColor = { wr, wg, wb, wa },
			isLava = mapInfo.isLava and 1.0 or 0.0,
			hasLavaTex = mapInfo.lavaDiffuseEmitTex and 1.0 or 0.0,
			hasDistortTex = mapInfo.lavaDistortionTex and 1.0 or 0.0,
			lavaCoastColor = { mapInfo.lavaCoastColor[1], mapInfo.lavaCoastColor[2], mapInfo.lavaCoastColor[3] },
			colorCorrection = {
				mapInfo.lavaColorCorrection[1],
				mapInfo.lavaColorCorrection[2],
				mapInfo.lavaColorCorrection[3],
			},
			lavaCoastWidth = mapInfo.lavaCoastWidth,
			lavaUvScale = mapInfo.lavaUvScale,
			lavaSwirlFreq = mapInfo.lavaSwirlFreq,
			lavaSwirlAmp = mapInfo.lavaSwirlAmp,
			mapRatio = mapInfo.mapRatio,
		}
		-- BumpWater properties for animated water overlay (non-lava maps)
		if mapInfo.waterSurfaceColor then
			staticFloats.wSurfColor = {
				mapInfo.waterSurfaceColor[1],
				mapInfo.waterSurfaceColor[2],
				mapInfo.waterSurfaceColor[3],
			}
			staticFloats.wSurfAlpha = mapInfo.waterSurfaceAlpha
			staticFloats.wAbsorbColor = {
				mapInfo.waterAbsorbColor[1],
				mapInfo.waterAbsorbColor[2],
				mapInfo.waterAbsorbColor[3],
			}
			staticFloats.wBaseColor = {
				mapInfo.waterBaseColorRGB[1],
				mapInfo.waterBaseColorRGB[2],
				mapInfo.waterBaseColorRGB[3],
			}
			staticFloats.wMinColor = {
				mapInfo.waterMinColor[1],
				mapInfo.waterMinColor[2],
				mapInfo.waterMinColor[3],
			}
			staticFloats.wCausticsStr = mapInfo.waterCausticsStrength
			staticFloats.wPerlinStart = mapInfo.waterPerlinStartFreq
			staticFloats.wPerlinLacun = mapInfo.waterPerlinLacunarity
			staticFloats.wPerlinAmp = mapInfo.waterPerlinAmplitude
			staticFloats.wFresnelMin = mapInfo.waterFresnelMin
			staticFloats.wDiffuseFactor = mapInfo.waterDiffuseFactor
		end
		shaders.waterCode.uniformFloat = staticFloats
		shaders.waterCode.uniformInt = { heightTex = 0, lavaDiffuseTex = 1, lavaDistortTex = 2 }
		shaders.water = gl.CreateShader(shaders.waterCode)
		if not shaders.water then
			Spring.Echo("PIP: Failed to compile water shader")
			Spring.Echo("PIP: Shader log: " .. (gl.GetShaderLog() or "no log"))
		else
			shaders.waterLocs = {
				waterLevel = gl.GetUniformLocation(shaders.water, "waterLevel"),
				gameFrames = gl.GetUniformLocation(shaders.water, "gameFrames"),
				sunDirY = gl.GetUniformLocation(shaders.water, "sunDirY"),
				heatDistortX = gl.GetUniformLocation(shaders.water, "heatDistortX"),
				heatDistortZ = gl.GetUniformLocation(shaders.water, "heatDistortZ"),
			}
		end
	end

	-- Localize weapon data for performance
	-- Default missile colors fallback (wDefID 0)
	cache.missileColors[0] = { 0.88, 0.88, 0.84, 0.92, 0.92, 0.88, 0.82, 0.82, 0.78, 1.0, 0.7, 0.3 }
	for wDefID, wDef in pairs(shared and {} or WeaponDefs) do
		local visuals, damages = wDef.visuals, wDef.damages
		-- Check weapon type
		if wDef.type == "BeamLaser" then
			cache.weaponIsLaser[wDefID] = true
		elseif wDef.type == "LaserCannon" then
			cache.weaponIsBlaster[wDefID] = true -- LaserCannon = traveling blaster bolt
		elseif wDef.type == "Cannon" then
			cache.weaponIsPlasma[wDefID] = true -- Cannon/PlasmaCannon = traveling ball projectile
		elseif wDef.type == "MissileLauncher" or wDef.type == "StarburstLauncher" or wDef.type == "TorpedoLauncher" then
			cache.weaponIsMissile[wDefID] = true
			if wDef.type == "StarburstLauncher" then
				cache.weaponIsStarburst[wDefID] = true
			end
			if wDef.type == "TorpedoLauncher" then
				cache.weaponIsTorpedo[wDefID] = true
			end
		elseif wDef.type == "LightningCannon" then
			cache.weaponIsLightning[wDefID] = true
		elseif wDef.type == "Flame" then
			cache.weaponIsFlame[wDefID] = true
			-- Actual flame particle flight time: range / speed in game frames, / 30 for seconds
			local pSpeed = wDef.projectilespeed or 3
			local range = wDef.range or 300
			cache.flameLifetime[wDefID] = (range / pSpeed) / 30
		elseif wDef.type == "AircraftBomb" then
			cache.weaponIsBomb[wDefID] = true
		end

		-- Cache weapon properties
		cache.weaponSize[wDefID] = wDef.size or 1
		cache.weaponRange[wDefID] = wDef.range or 500
		-- Rewind log: projectiles that fly long enough (>= 20 frames) to be worth sampling
		-- every 5 frames, and the heavier beam lasers
		local wType = wDef.type
		local flightFrames = (wDef.range or 0) / math.max(wDef.projectilespeed or 1, 0.1)
		if
			wType == "StarburstLauncher"
			or wType == "AircraftBomb"
			or ((wType == "MissileLauncher" or wType == "Cannon" or wType == "TorpedoLauncher") and flightFrames >= 20)
		then
			cache.weaponHistoryLog[wDefID] = true
		elseif wType == "BeamLaser" then
			local thick = (visuals and visuals.thickness) or 0
			local dmg = (damages and damages[0]) or 0
			if thick >= 2.5 or dmg >= 150 then
				cache.weaponHistoryBeam[wDefID] = true
			end
		end

		-- Get weapon thickness
		if visuals and visuals.thickness then
			cache.weaponThickness[wDefID] = math.max(1, math.min(8, visuals.thickness))
		else
			cache.weaponThickness[wDefID] = math.max(1, math.min(8, (wDef.size or 1) * 0.5))
		end

		-- Get weapon color
		if visuals and visuals.colorR then
			cache.weaponColor[wDefID] = {
				visuals.colorR,
				visuals.colorG or 0,
				visuals.colorB or 0,
			}
		elseif wDef.rgbColor then
			-- Parse rgbColor table {r, g, b}
			cache.weaponColor[wDefID] = {
				wDef.rgbColor[1] or 1,
				wDef.rgbColor[2] or 1,
				wDef.rgbColor[3] or 1,
			}
		else
			cache.weaponColor[wDefID] = { 1, 0.2, 0.2 } -- Default red
		end

		-- Get explosion radius (allow much larger explosions for nukes, etc.)
		cache.weaponExplosionRadius[wDefID] = math.max(5, math.min(400, wDef.damageAreaOfEffect or wDef.size or 10))

		-- Check if weapon should skip explosion rendering (e.g., footstep effects)
		if wDef.name and string.find(string.lower(wDef.name), "footstep") then
			cache.weaponSkipExplosion[wDefID] = true
		end

		-- Dim factor for rapid-fire and flame weapons (reduces stacking whiteout)
		-- Flame weapons always get dimmed; other weapons dimmed by effective fire rate
		if cache.weaponIsFlame[wDefID] then
			cache.weaponExplosionDim[wDefID] = 0.3
		else
			local reload = wDef.reload or 1
			local salvoSize = wDef.salvoSize or 1
			local burst = wDef.projectiles or 1
			local effectiveRate = salvoSize * burst / reload -- shots per second
			if effectiveRate > 5 then
				-- Scale dim from 0.7 at 5/s down to 0.3 at 20+/s
				cache.weaponExplosionDim[wDefID] = math.max(0.3, 0.7 - (effectiveRate - 5) * 0.027)
			end
		end

		-- Check if weapon is paralyze damage
		if damages and damages.paralyzeDamageTime and damages.paralyzeDamageTime > 0 then
			cache.weaponIsParalyze[wDefID] = true
		end

		-- Check if weapon is anti-air via cegTag
		if wDef.cegTag and string.find(wDef.cegTag, "aa") then
			cache.weaponIsAA[wDefID] = true
		end

		-- Check if weapon is Juno via cegTag
		if wDef.cegTag and string.find(wDef.cegTag, "juno") then
			cache.weaponIsJuno[wDefID] = true
		end

		-- Cache missile body/nose/fin/exhaust colors per-wDefID (avoids per-frame branching)
		if cache.weaponIsMissile[wDefID] then
			if cache.weaponIsJuno[wDefID] then
				cache.missileColors[wDefID] = { 0.3, 0.8, 0.3, 0.4, 0.9, 0.4, 0.25, 0.7, 0.25, 0.3, 1.0, 0.3 }
			elseif cache.weaponIsParalyze[wDefID] then
				cache.missileColors[wDefID] = { 0.45, 0.5, 0.95, 0.6, 0.65, 1.0, 0.35, 0.4, 0.85, 0.6, 0.5, 1.0 }
			elseif cache.weaponIsTorpedo[wDefID] then
				cache.missileColors[wDefID] = { 0.7, 0.78, 0.9, 0.75, 0.82, 0.95, 0.6, 0.7, 0.85, 0.5, 0.7, 1.0 }
			else
				cache.missileColors[wDefID] = { 0.8, 0.8, 0.76, 0.84, 0.84, 0.8, 0.74, 0.74, 0.7, 1.0, 0.7, 0.3 }
			end
		end

		-- Classify plasma trail color by cegTag (for plasma/cannon weapons with visible trails)
		if wDef.type == "Cannon" and wDef.cegTag and wDef.cegTag ~= "" then
			local tag = wDef.cegTag
			if string.find(tag, "flak") or string.find(tag, "aa") then
			-- AA flak: no trail (too small/fast)
			elseif string.find(tag, "botrail") then
				cache.weaponPlasmaTrailColor[wDefID] = { 0.44, 0.48, 0.9 } -- Blue bot trail
			elseif string.find(tag, "railgun") then
				cache.weaponPlasmaTrailColor[wDefID] = { 0.55, 0.42, 0.88 } -- Purple railgun
			elseif string.find(tag, "starfire") or string.find(tag, "ministarfire") then
				cache.weaponPlasmaTrailColor[wDefID] = { 0.5, 0.55, 0.85 } -- Blue-white starfire
			elseif string.find(tag, "impulse") then
				cache.weaponPlasmaTrailColor[wDefID] = { 0.8, 0.6, 0.25 } -- Warm yellow impulse
			elseif string.find(tag, "Heavy") then
				cache.weaponPlasmaTrailColor[wDefID] = { 0.85, 0.5, 0.18 } -- Orange heavy plasma
			elseif string.find(tag, "arty") or string.find(tag, "cannon") then
				cache.weaponPlasmaTrailColor[wDefID] = { 0.82, 0.52, 0.2 } -- Warm orange artillery
			else
				-- Generic cannon with a cegTag: subtle warm trail
				cache.weaponPlasmaTrailColor[wDefID] = { 0.7, 0.5, 0.25 }
			end
		end
	end

	-- every table the def loops filled: nothing else in the cache holds anything this early
	miscState.defTables = {
		cache = {},
		unitDefLayer = gl4Icons.unitDefLayer,
		maxLayer = gl4Icons.maxLayer,
		maxUnitRadius = cache.maxUnitRadius,
		maxIconSize = cache.maxIconSize,
		maxFeatureRadius = cache.maxFeatureRadius,
	}
	for name, value in pairs(cache) do
		if type(value) == "table" and next(value) ~= nil then
			miscState.defTables.cache[name] = value
		end
	end

	gameHasStarted = (Spring.GetGameFrame() > 0)
	miscState.startX, _, miscState.startZ = Spring.GetTeamStartPosition(Spring.GetLocalTeamID())

	-- Initialize GL4 instanced icon rendering (after cache is built so unitIcon data is available)
	InitGL4Icons()
	InitGL4Primitives()
	miscState.hist.Init()
	if miscState.hist.shown then
		miscState.hist.Relayout(miscState.hist.StripH())
	end

	-- Ghost building sharing: merge data from any already-running sibling PIP
	-- This ensures all PIP instances share the same ghost history even on partial reload
	-- Validate each imported ghost against the engine to avoid carrying over stale
	-- entries whose unitID has been reused (see periodic cleanup for details).
	for n = 0, 4 do
		if n ~= pipNumber and WG["pip" .. n] and WG["pip" .. n].GetGhostBuildings then
			local siblingGhosts = WG["pip" .. n].GetGhostBuildings()
			if siblingGhosts then
				for gID, ghost in pairs(siblingGhosts) do
					if not ghostBuildings[gID] then
						local curDefID = Spring.GetUnitDefID(gID)
						local accept = true
						if curDefID then
							if curDefID ~= ghost.defID then
								accept = false
							else
								local curTeam = Spring.GetUnitTeam(gID)
								if curTeam and ghost.teamID and curTeam ~= ghost.teamID then
									accept = false
								end
							end
						end
						if accept then
							ghostBuildings[gID] =
								{ defID = ghost.defID, x = ghost.x, z = ghost.z, teamID = ghost.teamID }
						end
					end
				end
				break -- All PIPs share the same LOS perspective, one source is sufficient
			end
		end
	end

	-- Scan currently-visible enemy buildings for ghost tracking (handles luaui reload mid-game)
	-- UnitEnteredLos won't fire for units already in LOS at widget init, so we pre-populate here
	-- For spectators with LOS view, also pre-scan to populate ghosts on reload
	do
		local initScanAllyTeam = nil
		local initScanIsSpec, initScanFullview = Spring.GetSpectatingState()
		if not initScanIsSpec then
			initScanAllyTeam = Spring.GetLocalAllyTeamID()
		elseif state.losViewEnabled and state.losViewAllyTeam then
			initScanAllyTeam = state.losViewAllyTeam
		elseif initScanIsSpec and not initScanFullview then
			-- Spectator without fullview: scan ghosts from their allyteam's perspective
			initScanAllyTeam = Spring.GetLocalAllyTeamID()
		end
		if initScanAllyTeam then
			local allUnits = Spring.GetAllUnits()
			for _, uID in ipairs(allUnits) do
				local defID = Spring.GetUnitDefID(uID)
				if defID and cache.isBuilding[defID] then
					local uTeam = Spring.GetUnitTeam(uID)
					local uAllyTeam = Spring.GetTeamAllyTeamID(uTeam)
					if uAllyTeam ~= initScanAllyTeam then
						if initScanIsSpec then
							-- As spectator, only ghost buildings the viewed allyteam has ever seen
							local losBits = Spring.GetUnitLosState(uID, initScanAllyTeam, true)
							if losBits and (losBits % 2 >= 1 or losBits % 8 >= 4) then
								local x, _, z = Spring.GetUnitBasePosition(uID)
								if x then
									ghostBuildings[uID] = { defID = defID, x = x, z = z, teamID = uTeam }
								end
							end
						else
							-- As player, we can see all units returned (only own-LOS units are returned)
							local x, _, z = Spring.GetUnitBasePosition(uID)
							if x then
								ghostBuildings[uID] = { defID = defID, x = x, z = z, teamID = uTeam }
							end
						end
					end
				end
			end
		end
	end -- do block for initScan locals

	-- For spectators, center on map and zoom out more (always on new game, even if has saved config)
	do
		local currentGameID = Game.gameID and Game.gameID or Spring.GetGameRulesParam("GameID")
		local isNewGame = not miscState.savedGameID or miscState.savedGameID ~= currentGameID
		if isSpectator and isNewGame then
			-- Center on map
			cameraState.wcx = mapInfo.mapSizeX / 2
			cameraState.wcz = mapInfo.mapSizeZ / 2
			cameraState.targetWcx = cameraState.wcx
			cameraState.targetWcz = cameraState.wcz
			-- Zoom out to cover most of the map
			cameraState.zoom = 0.1
			cameraState.targetZoom = 0.1
		elseif not miscState.cameraPointed and not isMinimapMode then
			FocusCameraOnOwnUnits()
		end
	end

	-- Minimap mode: hide the engine minimap since we're replacing it
	if isMinimapMode then
		-- Store original minimap geometry and minimize state for restoration on shutdown
		miscState.oldMinimapGeometry = Spring.GetMiniMapGeometry()
		miscState.oldMinimapMinimized = Spring.GetConfigInt("MinimapMinimize", 0)
		miscState.oldMinimapDrawPings = Spring.GetConfigInt("MiniMapDrawPings", 1)
		-- SlaveMiniMap(true) clears the engine's minimized flag, so minimize it afterwards.
		gl.SlaveMiniMap(true)
		Spring.SendCommands("minimap minimize 1")
		-- Disable engine minimap pings (the PIP draws its own)
		Spring.SetConfigInt("MiniMapDrawPings", 0)
		-- Disable the gui_minimap widget if it's running (we're replacing it)
		-- Use FindWidget which works reliably during luaui reload
		if widgetHandler:FindWidget("Minimap") then
			widgetHandler:DisableWidget("Minimap")
		end

		-- In minimap mode, don't start minimized and center on map
		uiState.inMinMode = false
		-- Honour MinimapMinimize: start hidden if user had the minimap minimized
		miscState.minimapMinimized = (miscState.oldMinimapMinimized == 1)
		miscState.minimapMinimizeWanted = miscState.minimapMinimized
		miscState.minimapInitialRotationSyncPending = true
		-- Only reset camera if not restored from config (luaui reload)
		if not miscState.minimapCameraRestored then
			cameraState.wcx = mapInfo.mapSizeX / 2
			cameraState.wcz = mapInfo.mapSizeZ / 2
			cameraState.targetWcx = cameraState.wcx
			cameraState.targetWcz = cameraState.wcz
			-- Start zoomed out to see full map (will be adjusted based on aspect ratio in ViewResize)
			cameraState.zoom = 0.1
			cameraState.targetZoom = 0.1
		end
	else
		-- Always minimize PIP when first starting (only on fresh start, not on reload)
		if not uiState.inMinMode and not miscState.hadSavedConfig then
			uiState.savedDimensions = {
				l = render.dim.l,
				r = render.dim.r,
				b = render.dim.b,
				t = render.dim.t,
			}
		end
	end

	widget:ViewResize()

	-- Create API for other widgets
	WG["pip" .. pipNumber] = {}
	local pipApi = WG["pip" .. pipNumber]
	-- gives the interface another look: factory(ui) makes the view (pip_view.lua lists its functions), nil for the regular one
	pipApi.setView = function(factory)
		pipView.Release()
		pipView = (factory or ui.NewRegularView)(ui)
		pipR2T.frameNeedsUpdate = true
		pipR2T.contentMaskLastWidth = -1
		UpdateGuishaderBlur()
	end
	-- a look registered for every PIP is this one's from its first frame
	if WG.pipViewFactory then
		pipApi.setView(WG.pipViewFactory)
	end
	pipApi.IsAbove = function(mx, my)
		return widget:IsAbove(mx, my)
	end
	-- Shared by the PIPs: whether any of them covers a point (the info panel looks at nothing behind it then)
	WG.guiPip = WG.guiPip
		or {
			IsAbove = function(mx, my)
				for n = 0, 4 do
					local pip = WG["pip" .. n]
					if pip and pip.IsAbove and pip.IsAbove(mx, my) then
						return true
					end
				end
				return false
			end,
		}
	pipApi.ForceUpdate = function()
		pipR2T.contentNeedsUpdate = true
	end
	pipApi.SetUpdateRate = function(fps)
		pipUpdateRate = fps
		pipUpdateInterval = pipUpdateRate > 0 and (1 / pipUpdateRate) or 0
	end
	pipApi.GetUpdateRate = function()
		return pipUpdateRate
	end
	pipApi.SetMapRuler = function(enabled)
		config.showMapRuler = enabled
	end
	pipApi.GetMapRuler = function()
		return config.showMapRuler
	end
	pipApi.GetDefaultTransitionTime = function()
		return config.switchTransitionTime
	end
	pipApi.SetCamera = function(wcx, wcz, zoom, transitionTime)
		return ApplyApiCameraTarget(wcx, wcz, zoom, transitionTime, true)
	end
	pipApi.SetState = function(stateData, transitionTime)
		return SetStateApi(stateData, transitionTime)
	end
	pipApi.ZoomOutFull = function(transitionTime)
		return ZoomOutFullApi(transitionTime)
	end
	pipApi.SetInteractionLocked = function(locked)
		return SetInteractionLockedApi(locked)
	end
	pipApi.GetInteractionLocked = function()
		return miscState.apiInteractionLocked
	end
	pipApi.DebugCameraSequence = function()
		return StartDebugCameraSequenceApi()
	end
	pipApi.SetPosition = function(wcx, wcz, transitionTime)
		return ApplyApiCameraTarget(wcx, wcz, nil, transitionTime, true)
	end
	pipApi.SetZoom = function(zoom, transitionTime)
		return ApplyApiCameraTarget(nil, nil, zoom, transitionTime, false)
	end
	pipApi.TrackUnits = function(unitsOrUnitID, transitionTime)
		return TrackUnitsApi(unitsOrUnitID, transitionTime)
	end
	pipApi.TrackPlayer = function(playerID, transitionTime)
		return TrackPlayerApi(playerID, transitionTime)
	end
	pipApi.ClearTracking = function()
		return ClearTrackingApi()
	end
	pipApi.UntrackPlayer = function()
		if interactionState.trackingPlayerID then
			interactionState.trackingPlayerID = nil
			pipR2T.frameNeedsUpdate = true
			pipR2T.losNeedsUpdate = true
			ZoomOutToFullMapView()
			return true
		end
		return false
	end
	pipApi.GetTrackedPlayer = function()
		return interactionState.trackingPlayerID
	end
	pipApi.GetTrackedUnits = function()
		return interactionState.areTracking
	end
	pipApi.GetState = function()
		return {
			wcx = cameraState.wcx,
			wcz = cameraState.wcz,
			targetWcx = cameraState.targetWcx,
			targetWcz = cameraState.targetWcz,
			zoom = cameraState.zoom,
			targetZoom = cameraState.targetZoom,
			trackingPlayerID = interactionState.trackingPlayerID,
			trackedUnits = interactionState.areTracking,
		}
	end
	-- API for minimap mode: get visible world area
	pipApi.IsMinimapMode = function()
		return isMinimapMode
	end
	pipApi.GetVisibleWorldArea = function()
		-- Returns the visible world coordinates: left, right, bottom, top
		return render.world.l, render.world.r, render.world.b, render.world.t
	end
	pipApi.GetScreenBounds = function()
		-- Returns the screen coordinates of the PIP
		return render.dim.l, render.dim.r, render.dim.b, render.dim.t
	end
	pipApi.ScreenToWorld = function(mx, my)
		if
			miscState.apiInteractionLocked
			or miscState.handlerHidden
			or (isMinimapMode and miscState.minimapMinimized)
			or not IsInsidePipMap(mx, my)
		then
			return
		end
		return PipToWorldCoords(mx, my)
	end
	pipApi.IsMinimized = function()
		return uiState.inMinMode or miscState.handlerHidden or (isMinimapMode and miscState.minimapMinimized)
	end
	pipApi.GetZoom = function()
		return cameraState.zoom
	end
	pipApi.GetCameraCenter = function()
		return cameraState.wcx, cameraState.wcz
	end
	-- Expose ghost building cache so sibling PIPs can share data on reload
	pipApi.GetGhostBuildings = function()
		return ghostBuildings
	end
	pipApi.GetDefTables = function()
		return miscState.defTables
	end
	pipApi.ResolveDefaultCommand = pools.ResolveDefaultCommand
	for name, fn in pairs(miscState.hist.api) do
		pipApi[name] = fn
	end
	pipApi.getAltKeyRequiredForZoom = function()
		return config.altKeyRequiredForZoom
	end
	pipApi.setAltKeyRequiredForZoom = function(value)
		config.altKeyRequiredForZoom = value
	end

	RegisterPipGlobalApis(pipApi)

	-- In minimap mode, also register as WG.pip_minimap for compatibility
	if isMinimapMode then
		WG.pip_minimap = pipApi
		-- Also expose getHeight like the original minimap widget for topbar compatibility
		WG.pip_minimap.getHeight = function()
			if miscState.minimapMinimized then
				return 0
			end
			if miscState.externalFrame.active then
				return miscState.externalFrame.outerHeight
			end
			local padding = WG.FlowUI and WG.FlowUI.elementPadding or 5
			return (render.dim.t - render.dim.b) + padding
		end

		-- Register as WG['minimap'] for full compatibility with widgets expecting the original minimap API
		RegisterMinimapWGAPI()
	end

	for i = 1, #buttons do
		local button = buttons[i]
		if button.command then
			-- Register with pip-specific action name so each pip instance has unique commands
			widgetHandler.actionHandler:AddAction(self, button.actionName, function(...)
				if not miscState.handlerHidden then
					return button.OnPress(...)
				end
			end, nil, "p")
		end
	end
	miscState.hist.RegisterActions(self)

	-- Register guishader blur for PIP background
	UpdateGuishaderBlur()
end

-- the settings the options and other widgets change: every PIP follows its own (pipApi's setters), the
-- minimap one the minimap's as well
function widget:SettingChanged(key, value)
	local pipApi = WG["pip" .. pipNumber]
	if pipApi and key == "PipAltKeyRequiredForZoom" then
		pipApi.setAltKeyRequiredForZoom(value == 1)
	end
	if key == "MinimapIconScale" or key == "UnitIconScaleUI" then
		gl4Icons.iconScaleExpiry = 0 -- re-read now instead of within the cache's second
		pipR2T.contentNeedsUpdate = true
		pipR2T.unitsNeedsUpdate = true
	end
	if key == "PipMinimapUnits" then
		config.minimapShowUnits = value == 1
	end
	if not isMinimapMode then
		return
	end
	if key == "MinimapMaxHeight" then
		local maxHeight = Spring.GetConfigFloat("MinimapMaxHeight", 0.32)
		if math.abs(maxHeight - config.minimapModeMaxHeight) > 0.0001 then
			config.minimapModeMaxHeight = maxHeight
			widget:ViewResize()
		end
	elseif key == "MinimapLeftClickMove" then
		config.leftButtonPansCamera = Spring.GetConfigInt("MinimapLeftClickMove", 1) == 1
	elseif key == "MinimapMinimize" then
		miscState.minimapMinimizeWanted = Spring.GetConfigInt("MinimapMinimize", 0) == 1
	end
end

function widget:ViewResize()
	font = WG.fonts.getFont(2)
	ui.font = font
	-- the commander names: the heavy outline of the Commander Name Tags widget's font
	miscState.nameFont = WG.fonts.getFont(2, 1, 0.17, 10)
	render.uiScale = Spring.GetConfigFloat("ui_scale", 1)

	local oldVsx, oldVsy = render.vsx, render.vsy
	local oldWidgetScale = render.widgetScale
	render.vsx, render.vsy = Spring.GetViewGeometry()

	-- Update the UI scale before any dimension validation below: helpers like
	-- AreExpandedDimensionsValid/BuildDefaultExpandedDimensions derive the minimum
	-- panel size from it, and they are applied to dimensions already rescaled to the
	-- new resolution. Keeping the old scale here made a shrink falsely reject valid
	-- saved dimensions (and build oversized defaults).
	render.widgetScale = (render.vsy / 2000) * render.uiScale
	render.usedButtonSize = math.floor(config.buttonSize * render.widgetScale * render.uiScale)

	-- In minimap mode, calculate position and size like the minimap widget does
	if isMinimapMode then
		-- Use mapEdgeMargin = 0 in minimap mode
		config.mapEdgeMargin = 0

		-- Capture old minimap PIP width before recalculating layout
		local oldMinimapWidth = (render.dim.r and render.dim.l) and (render.dim.r - render.dim.l) or nil

		-- Get current rotation to determine if dimensions should be swapped
		-- When rotation is 90° or 270°, the map appears rotated so width/height swap visually
		local minimapRotation = Spring.GetMiniMapRotation and Spring.GetMiniMapRotation() or 0
		render.minimapRotation = minimapRotation
		render.lastMinimapRotation = minimapRotation

		-- Check if rotation is near 90° or 270° (within a small tolerance)
		local rotDeg = math.abs(minimapRotation * 180 / math.pi) % 360
		local is90or270 = (rotDeg > 80 and rotDeg < 100) or (rotDeg > 260 and rotDeg < 280)

		-- Calculate map aspect ratio, swapping if rotated 90° or 270°
		local mapRatio
		if is90or270 then
			mapRatio = Game.mapY / Game.mapX -- Inverted for rotated view
		else
			mapRatio = Game.mapX / Game.mapY
		end

		local maxHeight = config.minimapModeMaxHeight
		-- Dynamically determine max width from topbar position (like gui_minimap does)
		local effectiveMaxWidth = config.minimapModeMaxWidth
		if WG.topbar and WG.topbar.GetPosition then
			local topbarArea = WG.topbar.GetPosition()
			if topbarArea and topbarArea[1] then
				local margin = WG.FlowUI and (WG.FlowUI.elementMargin * 6) or 10
				effectiveMaxWidth = math.min(effectiveMaxWidth, (topbarArea[1] - margin) / render.vsx)
			end
		end
		local maxWidth = math.min(maxHeight * mapRatio, effectiveMaxWidth * (render.vsx / render.vsy))
		if maxWidth >= effectiveMaxWidth * (render.vsx / render.vsy) then
			maxHeight = maxWidth / mapRatio
		end

		local usedWidth = math.floor(maxWidth * render.vsy)
		local usedHeight = math.floor(maxHeight * render.vsy)
		-- the timeline strip hangs below the map; the map only shrinks when both exceed the max height
		local stripH = miscState.hist.StripH()
		local maxPanelH = math.floor(config.minimapModeMaxHeight * render.vsy)
		if stripH > 0 and usedHeight + stripH > maxPanelH then
			usedHeight = maxPanelH - stripH
			usedWidth = math.min(usedWidth, math.floor(usedHeight * mapRatio))
			usedHeight = math.floor(usedWidth / mapRatio)
		end

		local ext = miscState.externalFrame
		if ext.active then
			-- another widget's frame places it: the map fills its rect above the timeline strip
			usedWidth, usedHeight = math.floor(ext.r - ext.l), math.floor(ext.t - ext.b - stripH)
			render.dim.l, render.dim.r = math.floor(ext.l), math.floor(ext.l) + usedWidth
			render.dim.b, render.dim.t = math.floor(ext.t) - usedHeight, math.floor(ext.t)
		else
			-- Position at top-left corner touching the screen edges (no padding offset)
			render.dim.l = 0
			render.dim.r = usedWidth
			render.dim.b = render.vsy - usedHeight
			render.dim.t = render.vsy
		end

		-- Keep savedDimensions in sync so maximize always expands to the correct
		-- aspect ratio for the current map (not stale dims from a previous game).
		uiState.savedDimensions = {
			l = render.dim.l,
			r = render.dim.r,
			b = render.dim.b,
			t = render.dim.t,
		}

		-- Calculate zoom so the map texture fully fits the PIP
		-- Use full dimensions since we're edge-to-edge
		local contentWidth = usedWidth
		local contentHeight = usedHeight

		-- Calculate zoom based on which dimension is the limiting factor
		-- For rotated maps, the visible dimensions are swapped
		local fitZoomX, fitZoomZ
		if is90or270 then
			-- When rotated 90/270, width constraint applies to Z, height to X
			fitZoomX = contentHeight / mapInfo.mapSizeX
			fitZoomZ = contentWidth / mapInfo.mapSizeZ
		else
			fitZoomX = contentWidth / mapInfo.mapSizeX
			fitZoomZ = contentHeight / mapInfo.mapSizeZ
		end
		local fitZoom = math.min(fitZoomX, fitZoomZ) -- Use min to ensure full map is visible at max zoom-out

		-- Set min zoom for current orientation (recalculated on rotation change via ViewResize)
		minimapModeMinZoom = fitZoom

		-- Only set camera defaults if not restored from config (i.e., not a luaui reload)
		if miscState.minimapCameraRestored then
			if miscState.minimapRestoreAtMinZoom then
				-- Was at minimum zoom when saved — snap to current fitZoom regardless
				-- of layout changes (topbar position may differ on re-enable)
				cameraState.zoom = fitZoom
				cameraState.targetZoom = fitZoom
			else
				-- Restored from config — scale zoom proportionally to PIP size change
				-- so the same world area stays visible after window resize
				if oldMinimapWidth and oldMinimapWidth > 0 and usedWidth ~= oldMinimapWidth then
					local zoomScale = usedWidth / oldMinimapWidth
					cameraState.zoom = cameraState.zoom * zoomScale
					cameraState.targetZoom = cameraState.targetZoom * zoomScale
				end
				-- Ensure zoom isn't below minimum
				if cameraState.zoom < fitZoom then
					cameraState.zoom = fitZoom
					cameraState.targetZoom = fitZoom
				end
			end
		else
			-- Not restored - set to fit full map
			cameraState.zoom = fitZoom
			cameraState.targetZoom = fitZoom
			cameraState.wcx = mapInfo.mapSizeX / 2
			cameraState.wcz = mapInfo.mapSizeZ / 2
			cameraState.targetWcx = cameraState.wcx
			cameraState.targetWcz = cameraState.wcz
		end

		-- Force recalculation of world coordinates immediately for minimap mode
		-- This ensures the first frame renders with correct bounds
		RecalculateWorldCoordinates()
		RecalculateGroundTextureCoordinates()

		Spring.SendCommands(
			string.format(
				"minimap geometry %d %d %d %d",
				math.floor(render.dim.l),
				math.floor(render.vsy - render.dim.t),
				math.floor(render.dim.r - render.dim.l),
				math.floor(render.dim.t - render.dim.b)
			)
		)
	else
		-- Normal PIP mode: scale dimensions with screen size
		-- When in minMode, render.dim is the tiny button — use savedDimensions as the real dimensions
		-- render.dim is still in old-resolution pixels here, so validate it against the
		-- minimum size of the *old* scale.
		local minSize = math.floor(config.minPanelSize * (oldWidgetScale or render.widgetScale))

		-- Capture old PIP width before rescaling so we can adjust zoom proportionally
		local oldPipWidth
		if not uiState.inMinMode and render.dim.r and render.dim.l then
			oldPipWidth = render.dim.r - render.dim.l
		elseif uiState.savedDimensions.r and uiState.savedDimensions.l then
			oldPipWidth = uiState.savedDimensions.r - uiState.savedDimensions.l
		end

		-- Rescale savedDimensions to match new resolution (they're in old pixel coords)
		if
			uiState.savedDimensions.l
			and uiState.savedDimensions.r
			and uiState.savedDimensions.b
			and uiState.savedDimensions.t
			and oldVsx > 0
			and oldVsy > 0
		then
			uiState.savedDimensions.l = math.floor(uiState.savedDimensions.l / oldVsx * render.vsx)
			uiState.savedDimensions.r = math.floor(uiState.savedDimensions.r / oldVsx * render.vsx)
			uiState.savedDimensions.b = math.floor(uiState.savedDimensions.b / oldVsy * render.vsy)
			uiState.savedDimensions.t = math.floor(uiState.savedDimensions.t / oldVsy * render.vsy)
			-- Clamp rescaled savedDimensions to screen bounds with margins
			ClampDimensionsToScreen(uiState.savedDimensions)
		end

		if uiState.inMinMode then
			-- In min mode, render.dim is the tiny button — don't validate it as expanded dims.
			-- savedDimensions was just rescaled into the new resolution; repair it in place
			-- (grow to the new minimum size, keep the user's position) the same way
			-- CorrectScreenPosition repairs render.dim when not minimized. Only genuinely
			-- corrupt dimensions fall back to defaults, so a resize never teleports the PIP.
			if AreDimensionsValid(uiState.savedDimensions, 1, 1) then
				local newMinSize = math.floor(config.minPanelSize * render.widgetScale)
				if uiState.savedDimensions.r - uiState.savedDimensions.l < newMinSize then
					uiState.savedDimensions.r = uiState.savedDimensions.l + newMinSize
				end
				if uiState.savedDimensions.t - uiState.savedDimensions.b < newMinSize then
					uiState.savedDimensions.t = uiState.savedDimensions.b + newMinSize
				end
				ClampDimensionsToScreen(uiState.savedDimensions)
			else
				uiState.savedDimensions = BuildDefaultExpandedDimensions()
			end
			-- render.dim will be overwritten to the button position below
		else
			-- Validate that dimensions are reasonable (not at origin/bottom-left which indicates corruption)
			local dimsValid = render.dim.l
				and render.dim.r
				and render.dim.b
				and render.dim.t
				and oldVsx > 0
				and oldVsy > 0
				and (render.dim.r - render.dim.l) >= minSize
				and (render.dim.t - render.dim.b) >= minSize
				and render.dim.r > minSize -- Not stuck at bottom-left
				and render.dim.t > minSize

			if dimsValid then
				render.dim.l, render.dim.r, render.dim.b, render.dim.t =
					render.dim.l / oldVsx, render.dim.r / oldVsx, render.dim.b / oldVsy, render.dim.t / oldVsy
			else
				-- Initialize with default values positioned in upper-right area of screen
				Spring.Echo("PIP: Detected invalid dimensions, resetting to default position")
				render.dim.l = 0.7
				render.dim.r = 0.7 + (config.minPanelSize * render.widgetScale * 1.4) / render.vsx
				render.dim.b = 0.7
				render.dim.t = 0.7 + (config.minPanelSize * render.widgetScale * 1.2) / render.vsy
				-- Also clear saved dimensions since they may be corrupted too
				uiState.savedDimensions = {}
			end
			render.dim.l, render.dim.r, render.dim.b, render.dim.t =
				math.floor(render.dim.l * render.vsx),
				math.floor(render.dim.r * render.vsx),
				math.floor(render.dim.b * render.vsy),
				math.floor(render.dim.t * render.vsy)

			-- Clamp oversized dimensions to max constraints (auto-correct errors from previous sessions)
			local maxSize = math.floor(render.vsy * config.maxPanelSizeVsy)
			if render.dim.r - render.dim.l > maxSize then
				render.dim.r = render.dim.l + maxSize
			end
			if render.dim.t - render.dim.b > maxSize then
				render.dim.b = render.dim.t - maxSize
			end
		end

		-- Scale zoom to compensate for PIP size change so the same world area stays visible.
		-- Zoom is pixels/elmo, so if the PIP shrinks, we must lower zoom proportionally.
		if oldPipWidth and oldPipWidth > 0 then
			local newPipWidth
			if not uiState.inMinMode then
				newPipWidth = render.dim.r - render.dim.l
			elseif uiState.savedDimensions.r and uiState.savedDimensions.l then
				newPipWidth = uiState.savedDimensions.r - uiState.savedDimensions.l
			end
			if newPipWidth and newPipWidth > 0 and newPipWidth ~= oldPipWidth then
				local zoomScale = newPipWidth / oldPipWidth
				cameraState.zoom = cameraState.zoom * zoomScale
				cameraState.targetZoom = cameraState.targetZoom * zoomScale
			end
		end
	end

	-- (render.widgetScale / render.usedButtonSize are updated at the top of ViewResize)

	render.elementPadding = WG.FlowUI.elementPadding
	render.elementCorner = WG.FlowUI.elementCorner
	render.RectRound = WG.FlowUI.Draw.RectRound
	render.UiElement = WG.FlowUI.Draw.Element
	render.RectRoundOutline = WG.FlowUI.Draw.RectRoundOutline
	elementMargin = WG.FlowUI.elementMargin

	-- Invalidate the frame's textures and lists on resize
	pipView.ReleaseFrame()
	pipR2T.frameNeedsUpdate = true

	-- Update minimize button position with screen margin
	-- Position the minimize button based on the saved window position (not screen edge)
	local screenMarginPx = math.floor(config.screenMargin * render.vsy)
	local buttonSizeScaled = math.floor(render.usedButtonSize * config.maximizeSizemult)

	-- If we have saved dimensions, position the minimize button at the window's position
	-- This ensures consistency between auto-minimize on load and manual minimize
	-- Validate that saved dimensions are reasonable (not corrupted to bottom-left)
	local minSize = math.floor(config.minPanelSize * render.widgetScale)
	local savedDimsValid = uiState.savedDimensions.l
		and uiState.savedDimensions.r
		and uiState.savedDimensions.b
		and uiState.savedDimensions.t
		and (uiState.savedDimensions.r - uiState.savedDimensions.l) >= minSize
		and (uiState.savedDimensions.t - uiState.savedDimensions.b) >= minSize
		and uiState.savedDimensions.r > minSize
		and uiState.savedDimensions.t > minSize

	if savedDimsValid then
		-- Position based on where the window was (same logic as manual minimize)
		local sw, sh = Spring.GetWindowGeometry()
		if uiState.savedDimensions.l < sw * 0.5 then
			uiState.minModeL = uiState.savedDimensions.l
		else
			uiState.minModeL = uiState.savedDimensions.r - buttonSizeScaled
		end
		if uiState.savedDimensions.b < sh * 0.25 then
			uiState.minModeB = uiState.savedDimensions.b
		else
			uiState.minModeB = uiState.savedDimensions.t - buttonSizeScaled
		end
	else
		-- Fallback to top-right corner if no valid saved dimensions
		uiState.minModeL = render.vsx - buttonSizeScaled - screenMarginPx
		uiState.minModeB = render.vsy - buttonSizeScaled - screenMarginPx
	end

	-- Clamp minMode button position to screen bounds
	if uiState.minModeL < screenMarginPx then
		uiState.minModeL = screenMarginPx
	end
	if uiState.minModeL + buttonSizeScaled > render.vsx - screenMarginPx then
		uiState.minModeL = render.vsx - buttonSizeScaled - screenMarginPx
	end
	if uiState.minModeB < screenMarginPx then
		uiState.minModeB = screenMarginPx
	end
	if uiState.minModeB + buttonSizeScaled > render.vsy - screenMarginPx then
		uiState.minModeB = render.vsy - buttonSizeScaled - screenMarginPx
	end

	-- If we're in min mode, ensure window is positioned at the minimize button location
	if uiState.inMinMode then
		render.dim.l = uiState.minModeL
		render.dim.r = uiState.minModeL + buttonSizeScaled
		render.dim.b = uiState.minModeB
		render.dim.t = uiState.minModeB + buttonSizeScaled
	else
		-- Only correct screen position when not in min mode
		CorrectScreenPosition()
	end

	-- Clamp camera position to respect margin after view resize
	local pipWidth = render.dim.r - render.dim.l
	local pipHeight = render.dim.t - render.dim.b

	-- Swap dimensions when rotated 90°/270°
	if render.minimapRotation then
		local rotDeg = math.abs(render.minimapRotation * 180 / math.pi) % 180
		if rotDeg > 45 and rotDeg < 135 then
			pipWidth, pipHeight = pipHeight, pipWidth
		end
	end

	-- Calculate dynamic min zoom so full map is visible at max zoom-out
	-- Raw dimensions; CalculatePipModeMinZoom pairs pip axes with world axes (rotation-aware)
	if not isMinimapMode then
		-- When minimized, use saved expanded dimensions (not the tiny button size)
		local rawW, rawH
		if uiState.inMinMode and uiState.savedDimensions.l and uiState.savedDimensions.r then
			rawW = uiState.savedDimensions.r - uiState.savedDimensions.l
			rawH = uiState.savedDimensions.t - uiState.savedDimensions.b
		else
			rawW = render.dim.r - render.dim.l
			rawH = render.dim.t - render.dim.b
		end
		pipModeMinZoom = CalculatePipModeMinZoom(rawW, rawH)
		if cameraState.zoom < pipModeMinZoom then
			cameraState.zoom = pipModeMinZoom
			cameraState.targetZoom = pipModeMinZoom
		end
	end

	local visibleWorldWidth = pipWidth / cameraState.zoom
	local visibleWorldHeight = pipHeight / cameraState.zoom

	cameraState.wcx = ClampCameraAxis(cameraState.wcx, visibleWorldWidth, mapInfo.mapSizeX, config.mapEdgeMargin)
	cameraState.wcz = ClampCameraAxis(cameraState.wcz, visibleWorldHeight, mapInfo.mapSizeZ, config.mapEdgeMargin)
	cameraState.targetWcx = cameraState.wcx
	cameraState.targetWcz = cameraState.wcz

	RecalculateWorldCoordinates()
	RecalculateGroundTextureCoordinates()

	-- Delete and recreate textures on size change
	if pipR2T.contentTex then
		gl.DeleteTexture(pipR2T.contentTex)
		pipR2T.contentTex = nil
	end
	if pipR2T.unitsTex then
		gl.DeleteTexture(pipR2T.unitsTex)
		pipR2T.unitsTex = nil
	end
	-- Invalidate content mask cache to force regeneration with correct dimensions
	pipR2T.contentMaskLastWidth = 0
	pipR2T.contentMaskLastHeight = 0
	pipR2T.contentMaskLastL = -1
	pipR2T.contentMaskLastB = -1
	pipR2T.contentNeedsUpdate = true
	pipR2T.unitsNeedsUpdate = true

	-- Update engine minimap geometry if fallback is currently active
	if miscState.engineMinimapActive then
		local w = render.dim.r - render.dim.l
		local h = render.dim.t - render.dim.b
		Spring.SendCommands(
			string.format(
				"minimap geometry %d %d %d %d",
				math.floor(render.dim.l),
				math.floor(render.vsy - render.dim.t),
				math.floor(w),
				math.floor(h)
			)
		)
	end

	-- Force several frames of re-rendering so engine textures ($minimap, $shading)
	-- have time to become valid again after graphics preset / shadow changes
	pipR2T.forceRefreshFrames = 5

	-- Update guishader blur dimensions
	UpdateGuishaderBlur()
end

function widget:KeyBindingsChanged()
	for cacheKey in pairs(keyConfig._pipHotkeyCache) do
		keyConfig._pipHotkeyCache[cacheKey] = nil
	end
end

function widget:PlayerChanged(playerID)
	-- Update LOS texture when player state changes (e.g., entering/exiting spec mode)
	pipR2T.losNeedsUpdate = true

	-- Invalidate cached takeable teams (leadership may have changed)
	miscState.cachedTakeableTeams = nil

	-- Update spec state
	cameraState.mySpecState = Spring.GetSpectatingState()

	-- Don't clear ghost buildings here: PlayerChanged fires frequently (on any player's
	-- state change, team switches, etc.) and clearing ghosts causes them to vanish.
	-- The periodic ghost scan uses mark-and-sweep to keep ghosts fresh.

	-- Invalidate commander nametag cache (player names/teams may have changed)
	comNametagCache.dirty = true

	for pID in pairs(miscState.mapDrawPlayerInfo) do
		miscState.mapDrawPlayerInfo[pID] = nil
	end
	miscState.mapLinesDirty = true

	-- Prune tracked-player selection cache for players that no longer exist.
	local activePlayers = table.toSet(Spring.GetPlayerList())
	for pID in pairs(trackedPlayerSelections) do
		if not activePlayers[pID] then
			trackedPlayerSelections[pID] = nil
			trackedPlayerSelectionSeeded[pID] = nil
		end
	end

	-- Keep tracking even if fullview is disabled - tracking will resume when fullview is re-enabled
end

function widget:SelectionChanged()
	miscState.pausedChange = true
end

function widget:SelectedUnitsClear(playerID)
	local selDirty = miscState.hist.selDirty
	if selDirty then
		selDirty[playerID] = true
	end
	if CanSkipUntrackedSelectionUpdate(playerID) then
		return
	end

	trackedPlayerSelections[playerID] = {}
	trackedPlayerSelectionSeeded[playerID] = true
end

function widget:SelectedUnitsSet(playerID, units, unitCount)
	local selDirty = miscState.hist.selDirty
	if selDirty then
		selDirty[playerID] = true
	end
	if CanSkipUntrackedSelectionUpdate(playerID) then
		return
	end

	local selectedByPlayer = {}
	for i = 1, unitCount do
		local unitID = units[i]
		if unitID then
			selectedByPlayer[unitID] = true
		end
	end
	trackedPlayerSelections[playerID] = selectedByPlayer
	trackedPlayerSelectionSeeded[playerID] = true
end

function widget:SelectedUnitsAdd(playerID, unitID)
	local selDirty = miscState.hist.selDirty
	if selDirty then
		selDirty[playerID] = true
	end
	if CanSkipUntrackedSelectionUpdate(playerID) then
		return
	end

	local selectedByPlayer = GetTrackedPlayerSelections(playerID)
	selectedByPlayer[unitID] = true
	trackedPlayerSelectionSeeded[playerID] = true
end

function widget:SelectedUnitsRemove(playerID, unitID)
	local selDirty = miscState.hist.selDirty
	if selDirty then
		selDirty[playerID] = true
	end
	if CanSkipUntrackedSelectionUpdate(playerID) then
		return
	end

	local selectedByPlayer = trackedPlayerSelections[playerID]
	if selectedByPlayer then
		selectedByPlayer[unitID] = nil
	end
	trackedPlayerSelectionSeeded[playerID] = true
end

function widget:SelectedUnitsBatchUpdate(playerID, addUnits, addCount, remUnits, remCount)
	local selDirty = miscState.hist.selDirty
	if selDirty then
		selDirty[playerID] = true
	end
	if CanSkipUntrackedSelectionUpdate(playerID) then
		return
	end

	local selectedByPlayer = GetTrackedPlayerSelections(playerID)

	if remCount and remCount > 0 and remUnits then
		for i = 1, remCount do
			local unitID = remUnits[i]
			if unitID then
				selectedByPlayer[unitID] = nil
			end
		end
	end

	if addCount and addCount > 0 and addUnits then
		for i = 1, addCount do
			local unitID = addUnits[i]
			if unitID then
				selectedByPlayer[unitID] = true
			end
		end
	end

	trackedPlayerSelectionSeeded[playerID] = true
end

-- The minimap shows the whole map too, so a separate window only takes up space once the game is decided
function miscState.MinimizeForGameEnd()
	if not config.minimizeOnGameOver or isMinimapMode or miscState.gameEndMinimized then
		return
	end
	if uiState.inMinMode then
		miscState.gameEndMinimized = true
	else
		miscState.minimizePending = true
	end
end

-- The last opponents are gone: their units blow up for a while before GameOver comes
function widget:TeamDied(teamID)
	local modOptions = Spring.GetModOptions()
	if modOptions.deathmode == "neverend" or tostring(modOptions.editor_sandbox or "") == "1" then
		return
	end
	local diedAllyTeam = Spring.GetTeamAllyTeamID(teamID)
	local gaiaAllyTeam = Spring.GetTeamAllyTeamID(Spring.GetGaiaTeamID())
	if diedAllyTeam == gaiaAllyTeam then
		return
	end
	local alive = 0
	for _, allyTeamID in ipairs(Spring.GetAllyTeamList()) do
		if allyTeamID ~= gaiaAllyTeam then
			for _, otherID in ipairs(Spring.GetTeamList(allyTeamID)) do
				-- the engine marks teamID dead only after this callin
				if otherID ~= teamID and not select(3, Spring.GetTeamInfo(otherID, false)) then
					if allyTeamID == diedAllyTeam then
						return
					end
					alive = alive + 1
					break
				end
			end
		end
	end
	if alive <= 1 then
		miscState.MinimizeForGameEnd()
	end
end

function widget:GameOver()
	-- Disable LOS view on game over (spectators get full view, LOS filtering is no longer useful)
	if state.losViewEnabled then
		state.losViewEnabled = false
		state.losViewAllyTeam = nil
		for k in pairs(ghostBuildings) do
			ghostBuildings[k] = nil
		end
		pipR2T.losNeedsUpdate = true
	end

	-- Cancel unit tracking
	interactionState.areTracking = nil
	interactionState.trackingPlayerID = nil

	-- Start smooth zoom-out to full map view and center
	-- Only set targetZoom (not zoom) so the Update loop animates the zoom-out smoothly
	local zoomMin = GetEffectiveZoomMin()
	cameraState.targetZoom = zoomMin
	cameraState.targetWcx = mapInfo.mapSizeX / 2
	cameraState.targetWcz = mapInfo.mapSizeZ / 2

	-- Deactivate TV camera so it stops overriding camera targets
	if pipTV.camera.active then
		pipTV.camera.active = false
	end

	-- Flag to protect the zoom-out animation from being overridden
	miscState.gameOverZoomingOut = true
	miscState.isGameOver = true

	miscState.MinimizeForGameEnd()

	-- Clear takeable teams cache so icons stop blinking (no one can take units after game over)
	miscState.cachedTakeableTeams = {}

	pipR2T.frameNeedsUpdate = true
	pipR2T.unitsNeedsUpdate = true
	pipR2T.contentNeedsUpdate = true
end

function widget:Shutdown()
	pools.CancelFormationDrag()
	local histStore = miscState.hist.store
	if histStore and histStore.feeder == pipNumber then
		histStore.feeder = nil
	end
	-- Another running PIP keeps what they share: the rewind store and WG.guiPip.
	-- All GL objects are this instance's own ($icons is the engine's).
	local anotherPipActive = false
	for n = 0, 4 do
		if n ~= pipNumber and WG["pip" .. n] then
			anotherPipActive = true
			break
		end
	end

	miscState.hist.Save()
	if not anotherPipActive then
		WG.pipHistoryStore = nil
	end
	DestroyGL4Icons()
	DestroyGL4Primitives()
	DestroyGL4Decals()

	gl.DeleteList(drawData.unitOutlineList)
	gl.DeleteList(drawData.radarDotList)
	if drawData.buttonTexturePreloadList then
		gl.DeleteList(drawData.buttonTexturePreloadList)
	end
	if shaders.los then
		gl.DeleteShader(shaders.los)
		shaders.los = nil
		shaders.losShowRadarLoc = nil
	end
	if shaders.shroud then
		gl.DeleteShader(shaders.shroud)
		shaders.shroud = nil
	end
	if shaders.mapMarker then
		gl.DeleteShader(shaders.mapMarker)
		shaders.mapMarker = nil
	end

	if shaders.minimapShading then
		gl.DeleteShader(shaders.minimapShading)
		shaders.minimapShading = nil
	end

	if shaders.water then
		gl.DeleteShader(shaders.water)
		shaders.water = nil
		shaders.waterLocs = nil
	end

	if shaders.decal then
		gl.DeleteShader(shaders.decal)
		shaders.decal = nil
	end
	if shaders.decalGS then
		gl.DeleteShader(shaders.decalGS)
		shaders.decalGS = nil
	end

	if shaders.decalBlit then
		gl.DeleteShader(shaders.decalBlit)
		shaders.decalBlit = nil
	end

	if pipR2T.contentTex then
		gl.DeleteTexture(pipR2T.contentTex)
		pipR2T.contentTex = nil
	end
	if pipR2T.unitsTex then
		gl.DeleteTexture(pipR2T.unitsTex)
		pipR2T.unitsTex = nil
	end
	if pipR2T.featuresTex then
		gl.DeleteTexture(pipR2T.featuresTex)
		pipR2T.featuresTex = nil
	end
	if pipR2T.rulerTex then
		gl.DeleteTexture(pipR2T.rulerTex)
		pipR2T.rulerTex = nil
	end
	for _, dlists in pairs(render.mapRulerMarkDlists) do
		for _, dlist in pairs(dlists) do
			gl.DeleteList(dlist)
		end
	end
	render.mapRulerMarkDlists = {}

	-- Clean up content mask dlist
	if pipR2T.contentMaskDlist then
		gl.DeleteList(pipR2T.contentMaskDlist)
		pipR2T.contentMaskDlist = nil
	end

	-- Clean up LOS texture
	if pipR2T.losTex then
		gl.DeleteTexture(pipR2T.losTex)
		pipR2T.losTex = nil
	end
	if pools.cornerUnitsTex then
		gl.DeleteTexture(pools.cornerUnitsTex)
		pools.cornerUnitsTex = nil
	end

	-- Clean up decal overlay texture
	if pipR2T.decalTex then
		gl.DeleteTexture(pipR2T.decalTex)
		pipR2T.decalTex = nil
	end

	-- Clean up the interface's GL objects and blur
	pipView.Release()

	-- Restore the minimap, if Initialize got as far as replacing it: the Minimap widget needs slave mode
	if isMinimapMode and miscState.oldMinimapGeometry then
		-- Release the engine minimap from slave mode
		gl.SlaveMiniMap(false)
		-- Restore original icon scale if engine fallback was active
		if miscState.baseMinimapIconScale then
			Spring.SendCommands("minimap unitsize " .. miscState.baseMinimapIconScale)
			Spring.SetConfigFloat("MinimapIconScale", miscState.baseMinimapIconScale)
			gl4Icons.iconScaleExpiry = 0 -- invalidate cached read
			miscState.baseMinimapIconScale = nil
		end
		-- Restore original minimize state
		if miscState.oldMinimapMinimized == 0 then
			Spring.SendCommands("minimap minimize 0")
		end
		Spring.SendCommands("minimap geometry " .. miscState.oldMinimapGeometry)
		-- Restore original MiniMapDrawPings
		if miscState.oldMinimapDrawPings then
			Spring.SetConfigInt("MiniMapDrawPings", miscState.oldMinimapDrawPings)
		end
		-- Re-enable the gui_minimap widget if it exists
		if widgetHandler.knownWidgets and widgetHandler.knownWidgets.Minimap then
			widgetHandler:EnableWidget("Minimap")
		end
	end

	-- Clean up per-widget lava render state
	if not anotherPipActive and mapInfo.lavaRenderState then
		mapInfo.lavaRenderState = nil
	end

	-- Clean up TV focus coordination
	if WG.pipTVFocus then
		WG.pipTVFocus[pipNumber] = nil
		if not next(WG.pipTVFocus) then
			WG.pipTVFocus = nil
		end
	end

	-- Clean up API (must happen AFTER the anotherPipActive check above)
	local globals = miscState.registeredPipGlobals
	for i = 1, #globals do
		widgetHandler:DeregisterGlobal(widget, globals[i])
		globals[i] = nil
	end
	WG["pip" .. pipNumber] = nil
	pools.ClearInfoHover()
	if not anotherPipActive then
		WG.guiPip = nil
	end
	if isMinimapMode then
		WG.pip_minimap = nil
		WG.minimap = nil
	end

	for i = 1, #buttons do
		local button = buttons[i]
		if button.command then
			widgetHandler.actionHandler:RemoveAction(self, button.actionName)
		end
	end
	miscState.hist.RemoveActions(self)
end

function widget:GetConfigData()
	CorrectScreenPosition()

	-- Guard against uninitialized render dimensions
	if not render.dim.l or not render.dim.r or not render.dim.b or not render.dim.t then
		return {}
	end

	-- When in min mode, save the expanded dimensions from uiState.savedDimensions
	local saveL, saveR, saveB, saveT
	if uiState.inMinMode and uiState.savedDimensions.l then
		saveL = uiState.savedDimensions.l / render.vsx
		saveR = uiState.savedDimensions.r / render.vsx
		saveB = uiState.savedDimensions.b / render.vsy
		saveT = uiState.savedDimensions.t / render.vsy
	else
		saveL = render.dim.l / render.vsx
		saveR = render.dim.r / render.vsx
		saveB = render.dim.b / render.vsy
		saveT = render.dim.t / render.vsy
	end

	return {
		pl = saveL,
		pr = saveR,
		pb = saveB,
		pt = saveT,
		zoom = cameraState.zoom,
		wcx = cameraState.wcx,
		wcz = cameraState.wcz,
		inMinMode = uiState.inMinMode,
		minModeL = uiState.minModeL,
		minModeB = uiState.minModeB,
		areTracking = interactionState.areTracking,
		trackingPlayerID = interactionState.trackingPlayerID,
		losViewEnabled = state.losViewEnabled,
		losViewAllyTeam = state.losViewAllyTeam,
		showUnitpics = config.showUnitpics,
		unitpicZoomThreshold = config.unitpicZoomThreshold,
		explosionOverlay = config.explosionOverlay,
		explosionOverlayAlpha = config.explosionOverlayAlpha,
		healthDarkenMax = config.healthDarkenMax,
		drawComHealthBars = config.drawComHealthBars,
		activityFocusEnabled = miscState.activityFocusEnabled,
		activityFocusIgnoreSpectators = config.activityFocusIgnoreSpectators,
		--showTrackedPlayerCursor=config.showTrackedPlayerCursor,
		tvEnabled = miscState.tvEnabled,
		hideAICommands = config.hideAICommands,
		historyEnabled = config.historyEnabled,
		historySpeed = miscState.hist.speed,
		historyStripShown = miscState.hist.shown,
		gameID = Game.gameID or Spring.GetGameRulesParam("GameID"),
		-- minimapModeMaxHeight now stored as ConfigFloat "MinimapMaxHeight"
		-- leftButtonPansCamera now stored as Spring ConfigInt "MinimapLeftClickMove"
		-- Minimap mode camera state (for luaui reload restoration)
		minimapModeWcx = isMinimapMode and cameraState.wcx or nil,
		minimapModeWcz = isMinimapMode and cameraState.wcz or nil,
		minimapModeZoom = isMinimapMode and cameraState.zoom or nil,
		minimapModeAtMinZoom = isMinimapMode and IsAtMinimumZoom(cameraState.zoom) or nil,
		engineMinimapFallback = config.engineMinimapFallback,
		engineMinimapFallbackThreshold = config.engineMinimapFallbackThreshold,
		engineMinimapExplosionOverlay = config.engineMinimapExplosionOverlay,
		-- Ghost building positions persist across luaui reload (same game only)
		ghostBuildings = ghostBuildings,
	}
end

function widget:SetConfigData(data)
	if not data or not data.gameID then
		return
	end -- prevent loading empty/corrupted data

	miscState.hadSavedConfig = (data and next(data) ~= nil) -- Mark that we have saved config data
	miscState.savedGameID = data and data.gameID -- Store saved gameID for new game detection in Initialize

	-- Validate and sanitize position data to prevent corruption
	local function isValidNumber(val, min, max)
		return val and type(val) == "number" and val == val and val >= min and val <= max
	end

	-- Don't restore uiState.minModeL/uiState.minModeB - always recalculate position in top-right corner
	-- uiState.minModeL and uiState.minModeB will be set by ViewResize

	-- First restore the expanded dimensions if available and valid
	if data.pl and data.pr and data.pb and data.pt then
		-- Validate that the position values are reasonable (between 0 and 1 as normalized coords)
		if
			isValidNumber(data.pl, 0, 1)
			and isValidNumber(data.pr, 0, 1)
			and isValidNumber(data.pb, 0, 1)
			and isValidNumber(data.pt, 0, 1)
			and data.pl < data.pr
			and data.pb < data.pt
		then -- Ensure left < right and bottom < top
			local tempL = math.floor(data.pl * render.vsx)
			local tempR = math.floor(data.pr * render.vsx)
			local tempB = math.floor(data.pb * render.vsy)
			local tempT = math.floor(data.pt * render.vsy)

			-- Additional sanity check: ensure dimensions are within screen bounds
			local minSize = math.floor(config.minPanelSize * render.widgetScale)
			local maxSize = math.floor(render.vsy * config.maxPanelSizeVsy)
			local windowWidth = tempR - tempL
			local windowHeight = tempT - tempB

			-- Clamp oversized dimensions to max constraints
			if windowWidth > maxSize then
				tempR = tempL + maxSize
				windowWidth = maxSize
			end
			if windowHeight > maxSize then
				tempB = tempT - maxSize
				windowHeight = maxSize
			end

			if
				windowWidth >= minSize
				and windowHeight >= minSize
				and tempL >= 0
				and tempR <= render.vsx
				and tempB >= 0
				and tempT <= render.vsy
			then
				uiState.savedDimensions = {
					l = tempL,
					r = tempR,
					b = tempB,
					t = tempT,
				}
				-- Set dim to expanded size initially
				render.dim.l = uiState.savedDimensions.l
				render.dim.r = uiState.savedDimensions.r
				render.dim.b = uiState.savedDimensions.b
				render.dim.t = uiState.savedDimensions.t
				CorrectScreenPosition()
				-- Sync corrected position back to savedDimensions
				uiState.savedDimensions.l = render.dim.l
				uiState.savedDimensions.r = render.dim.r
				uiState.savedDimensions.b = render.dim.b
				uiState.savedDimensions.t = render.dim.t
			else
				-- Invalid dimensions - use default center position
				Spring.Echo("PIP: Invalid saved dimensions detected, resetting to default position")
			end
		else
			-- Invalid position data - don't restore
			Spring.Echo("PIP: Corrupted position data detected, resetting to default position")
		end
	end

	-- Always force minimize if in pregame AND it's a new game (different gameID)
	local gameFrame = Spring.GetGameFrame()
	local currentGameID = Game.gameID and Game.gameID or Spring.GetGameRulesParam("GameID")
	local isSameGame = (data.gameID and currentGameID and data.gameID == currentGameID)

	if gameFrame == 0 and not isSameGame then
		-- Force minimize in pregame for a new game
		uiState.inMinMode = true
	elseif data.inMinMode ~= nil then
		-- Restore saved state if same game or if in active game
		uiState.inMinMode = data.inMinMode
		-- If restoring to maximized state, mark as opened this game
		if not data.inMinMode then
			miscState.hasOpenedPIPThisGame = true
		end
	else
		-- Default to minimized if no saved state
		uiState.inMinMode = true
	end

	-- If no valid saved data, keep existing dim values (initialized at top of file)

	-- Validate camera coordinates (must be within map bounds)
	local maxX = mapInfo.mapSizeX
	local maxZ = mapInfo.mapSizeZ

	if isMinimapMode then
		-- In minimap mode, only restore camera state on luaui reload (same game)
		-- At game launch, camera should start centered at minimum zoom
		if isSameGame then
			if data.minimapModeWcx and isValidNumber(data.minimapModeWcx, 0, maxX) then
				cameraState.wcx = data.minimapModeWcx
			end
			if data.minimapModeWcz and isValidNumber(data.minimapModeWcz, 0, maxZ) then
				cameraState.wcz = data.minimapModeWcz
			end
			cameraState.targetWcx, cameraState.targetWcz = cameraState.wcx, cameraState.wcz

			if data.minimapModeZoom and isValidNumber(data.minimapModeZoom, 0, GetEffectiveZoomMax()) then
				cameraState.zoom = data.minimapModeZoom
				cameraState.targetZoom = cameraState.zoom
				miscState.minimapCameraRestored = true -- Flag that we restored camera state
				miscState.minimapRestoreAtMinZoom = data.minimapModeAtMinZoom or false
			end
		end
		-- If not same game, leave camera at defaults (centered, min zoom) set in Initialize
	else
		-- Regular PIP mode - restore camera position
		if data.wcx and isValidNumber(data.wcx, 0, maxX) then
			cameraState.wcx = data.wcx
		end
		if data.wcz and isValidNumber(data.wcz, 0, maxZ) then
			cameraState.wcz = data.wcz
		end
		cameraState.targetWcx, cameraState.targetWcz = cameraState.wcx, cameraState.wcz -- Initialize targets from config
		-- a spot saved in another game says nothing about this one: Initialize picks a new one
		miscState.cameraPointed = isSameGame == true

		-- Validate zoom level (must be between 0 and zoomMax)
		if data.zoom and isValidNumber(data.zoom, 0, GetEffectiveZoomMax()) then
			cameraState.zoom = data.zoom
		end
	end

	if data.showUnitpics ~= nil then
		config.showUnitpics = data.showUnitpics
	end
	if data.explosionOverlay ~= nil then
		config.explosionOverlay = data.explosionOverlay
	end
	if data.explosionOverlayAlpha then
		config.explosionOverlayAlpha = data.explosionOverlayAlpha
	end
	if data.hideAICommands ~= nil then
		config.hideAICommands = data.hideAICommands
	end
	if data.historyEnabled ~= nil then
		config.historyEnabled = data.historyEnabled
	end
	if type(data.historySpeed) == "number" and data.historySpeed >= 1 and data.historySpeed <= 24 then
		miscState.hist.speed = data.historySpeed
	end
	-- the open timeline only survives a /luaui reload of the same game
	miscState.hist.shown = data.historyStripShown == true and isSameGame
	if data.healthDarkenMax ~= nil then
		config.healthDarkenMax = data.healthDarkenMax
	end
	if data.drawComHealthBars ~= nil then
		config.drawComHealthBars = data.drawComHealthBars
	end
	if data.activityFocusEnabled ~= nil then
		miscState.activityFocusEnabled = data.activityFocusEnabled
	end
	if data.activityFocusIgnoreSpectators ~= nil then
		config.activityFocusIgnoreSpectators = data.activityFocusIgnoreSpectators
	end
	--if data.showTrackedPlayerCursor ~= nil then config.showTrackedPlayerCursor = data.showTrackedPlayerCursor end
	if data.engineMinimapFallback ~= nil then
		config.engineMinimapFallback = data.engineMinimapFallback
	end
	if data.engineMinimapExplosionOverlay ~= nil then
		config.engineMinimapExplosionOverlay = data.engineMinimapExplosionOverlay
	end
	if data.engineMinimapFallbackThreshold ~= nil then
		config.engineMinimapFallbackThreshold = data.engineMinimapFallbackThreshold
	end
	-- TV mode only survives a /luaui reload of the same game (frame 0: the same replay watched again)
	miscState.tvEnabled = data.tvEnabled == true
		and isSameGame == true
		and gameFrame > 0
		and (not config.tvModeSpectatorsOnly or Spring.GetSpectatingState())
	if miscState.tvEnabled then
		pipTV.camera.active = true
		pipTV.director.idle = true
		pipTV.director.lastOverviewTime = os.clock()
	end
	--if data.unitpicZoomThreshold then config.unitpicZoomThreshold = data.unitpicZoomThreshold end

	-- Migrate old minimapModeMaxHeight config data to ConfigFloat (one-time)
	if
		data.minimapModeMaxHeight
		and type(data.minimapModeMaxHeight) == "number"
		and data.minimapModeMaxHeight > 0
		and data.minimapModeMaxHeight <= 1
	then
		if Spring.GetConfigFloat("MinimapMaxHeight", -1) == -1 then
			Spring.SetConfigFloat("MinimapMaxHeight", data.minimapModeMaxHeight)
		end
		config.minimapModeMaxHeight = Spring.GetConfigFloat("MinimapMaxHeight", 0.32)
	end
	-- leftButtonPansCamera now read from Spring ConfigInt "MinimapLeftClickMove"
	if data.leftButtonPansCamera ~= nil and Spring.GetConfigInt("MinimapLeftClickMove", -1) == -1 then
		-- Migrate old config data to new ConfigInt (one-time)
		config.leftButtonPansCamera = data.leftButtonPansCamera
		Spring.SetConfigInt("MinimapLeftClickMove", data.leftButtonPansCamera and 1 or 0)
	end

	local currentGameID = Game.gameID and Game.gameID or Spring.GetGameRulesParam("GameID")
	local isSameGame = (data.gameID and currentGameID and data.gameID == currentGameID)

	-- Restore ghost buildings from saved config (same game only — positions are game-specific)
	if isSameGame and data.ghostBuildings then
		ghostBuildings = data.ghostBuildings
	end

	-- Tracking and LOS view only hold in the game they were saved in (unit and player IDs are reused)
	if isSameGame then
		interactionState.areTracking = data.areTracking

		-- Restore player tracking if the player still exists
		if data.trackingPlayerID then
			local playerName = spFunc.GetPlayerInfo(data.trackingPlayerID, false)
			if playerName then
				-- Restore the tracking - validation happens in UpdatePlayerTracking
				interactionState.trackingPlayerID = data.trackingPlayerID
				-- Force frame update to show button
				pipR2T.frameNeedsUpdate = true
			end
		end

		if data.losViewEnabled ~= nil then
			state.losViewEnabled = data.losViewEnabled
		end
		if data.losViewAllyTeam ~= nil then
			state.losViewAllyTeam = data.losViewAllyTeam
		end
		if state.losViewEnabled then
			pipR2T.losNeedsUpdate = true
			pipR2T.frameNeedsUpdate = true
		end
	end
	cameraState.targetZoom = cameraState.zoom
end

-- Helper function to draw formation dots overlay
local function DrawFormationDotsOverlay()
	if not (interactionState.areFormationDragging and WG.customformations) then
		return
	end

	local formationNodes = WG.customformations.GetFormationNodes and WG.customformations.GetFormationNodes()
	local lineLength = WG.customformations.GetFormationLineLength and WG.customformations.GetFormationLineLength()
	local selectedUnitsCount = WG.customformations.GetSelectedUnitsCount and WG.customformations.GetSelectedUnitsCount()
	local formationCmd = WG.customformations.GetFormationCommand and WG.customformations.GetFormationCommand()

	if
		not (
			formationNodes
			and #formationNodes > 1
			and lineLength
			and selectedUnitsCount
			and selectedUnitsCount > 1
			and lineLength > 0
		)
	then
		return
	end

	-- Set color based on command type
	local r, g, b = 0.5, 0.5, 1.0
	if formationCmd == CMD.MOVE then
		r, g, b = 0.5, 1.0, 0.5
	elseif formationCmd == CMD.ATTACK then
		r, g, b = 1.0, 0.2, 0.2
	elseif formationCmd == CMD.FIGHT then
		r, g, b = 0.5, 0.5, 1.0
	end

	local lengthPerUnit = lineLength / (selectedUnitsCount - 1)
	local dotSize = math.floor(render.vsy * 0.0085)

	local function DrawScreenDot(sx, sy)
		glFunc.Color(r, g, b, 1)
		glFunc.Texture("LuaUI/Images/formationDot.dds")
		glFunc.TexRect(sx - dotSize, sy - dotSize, sx + dotSize, sy + dotSize)
	end

	-- Prevent displaying formation dots outside of the minimap
	gl.Scissor(render.dim.l, render.dim.b, render.dim.r - render.dim.l, render.dim.t - render.dim.b)

	-- Handle minimap rotation when displaying formation dots
	if render.minimapRotation ~= 0 then
		local centerX = render.dim.l + (render.dim.r - render.dim.l) / 2
		local centerY = render.dim.b + (render.dim.t - render.dim.b) / 2
		glFunc.PushMatrix()
		glFunc.Translate(centerX, centerY, 0)
		glFunc.Rotate(render.minimapRotation * 180 / math.pi, 0, 0, 1)
		glFunc.Translate(-centerX, -centerY, 0)
	end

	-- Draw first dot
	local sx, sy = WorldToPipCoords(formationNodes[1][1], formationNodes[1][3])
	DrawScreenDot(sx, sy)

	-- Draw dots along the line
	if #formationNodes > 2 then
		local currentLength = 0
		local lengthUnitNext = lengthPerUnit

		for i = 1, #formationNodes - 1 do
			local node1 = formationNodes[i]
			local node2 = formationNodes[i + 1]
			local dx = node1[1] - node2[1]
			local dz = node1[3] - node2[3]
			local length = math.sqrt(dx * dx + dz * dz)

			while currentLength + length >= lengthUnitNext do
				local factor = (lengthUnitNext - currentLength) / length
				local wx = node1[1] + (node2[1] - node1[1]) * factor
				local wz = node1[3] + (node2[3] - node1[3]) * factor

				sx, sy = WorldToPipCoords(wx, wz)
				DrawScreenDot(sx, sy)

				lengthUnitNext = lengthUnitNext + lengthPerUnit
			end
			currentLength = currentLength + length
		end
	end

	-- Draw last dot
	sx, sy = WorldToPipCoords(formationNodes[#formationNodes][1], formationNodes[#formationNodes][3])
	DrawScreenDot(sx, sy)

	if render.minimapRotation ~= 0 then
		glFunc.PopMatrix()
	end

	gl.Scissor(false)
	glFunc.Texture(false)
end

-- Pre-created blit function for decal overlay (avoids per-frame closure allocation).
-- References render.ground tables via upvalue; values update in-place so function stays valid.
local function decalBlitQuad()
	glFunc.TexCoord(render.ground.coord.l, render.ground.coord.b)
	glFunc.Vertex(render.ground.view.l, render.ground.view.b)
	glFunc.TexCoord(render.ground.coord.r, render.ground.coord.b)
	glFunc.Vertex(render.ground.view.r, render.ground.view.b)
	glFunc.TexCoord(render.ground.coord.r, render.ground.coord.t)
	glFunc.Vertex(render.ground.view.r, render.ground.view.t)
	glFunc.TexCoord(render.ground.coord.l, render.ground.coord.t)
	glFunc.Vertex(render.ground.view.l, render.ground.view.t)
end

-- Draw ground decals (explosion scars) from the cached decal R2T texture.
-- The decal texture covers the full map and is updated periodically by UpdateDecalTexture().
-- Uses multiply blending to darken ground where decals exist; white = no change.
-- Optional strength parameter (0-1): mixes decal texture towards white before multiply,
-- reducing darkening intensity. Used for subtler decals on engine minimap.
local function DrawDecalsOverlay(strength)
	if not config.drawDecals or miscState.hist.mode then
		return
	end
	if not pipR2T.decalTex then
		return
	end
	if decalGL4.instanceCount == 0 then
		return
	end -- no decals to draw

	-- Blit decal texture with multiply blending: result = ground_color * decal_tex_color
	-- Alpha: preserve destination alpha (prevents 3D world showing through PIP)
	gl.Scissor(render.dim.l, render.dim.b, render.dim.r - render.dim.l, render.dim.t - render.dim.b)
	gl.DepthTest(false)
	gl.BlendFuncSeparate(GL.DST_COLOR, GL.ZERO, GL.ZERO, GL.ONE)
	glFunc.Color(1, 1, 1, 1)
	glFunc.Texture(pipR2T.decalTex)

	-- If strength < 1, use decalBlit shader to mix texture towards white (multiply identity)
	-- This makes result = dst * mix(1, tex, strength), softening the darkening effect
	local useShader = strength and strength < 1 and shaders.decalBlit
	if useShader then
		gl.UseShader(shaders.decalBlit)
		gl.UniformFloat(shaders.decalBlitLocs.strength, strength)
	end

	-- Map visible world portion to screen using pre-created function (no closure allocation)
	glFunc.BeginEnd(GL.QUADS, decalBlitQuad)

	if useShader then
		gl.UseShader(0)
	end

	glFunc.Texture(false)
	gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
	gl.Scissor(false)
end

-- Helper function to draw command queues overlay
-- Draw command FX: fading lines from unit to command target
local function DrawCommandFXOverlay()
	if not config.drawCommandFX then
		return
	end
	if commandFX.count == 0 then
		return
	end

	local useGL4 = gl4Prim.enabled
	local now = wallClockTime -- Use wall-clock time so FX fades even when paused

	local baseDuration = config.commandFXDuration
	local fxDuration = baseDuration
	local fxAlpha = config.commandFXOpacity

	-- Compact: remove expired entries and draw active ones
	local writeIdx = 0

	-- Use command-type colors when tracking a player camera or viewing own
	-- commands as a player; otherwise use team colors so you can tell whose
	-- orders are whose.
	local useCommandColors = false
	if interactionState.trackingPlayerID then
		useCommandColors = true
	elseif not cameraState.mySpecState then
		useCommandColors = true -- player viewing own ally commands
	end
	local myTeamID = not useCommandColors and Spring.GetLocalTeamID() or nil

	if useGL4 then
		gl4Prim.normLines.count = 0

		for i = 1, commandFX.count do
			local fx = commandFX.list[i]
			local age = now - fx.time
			if age < fxDuration then
				writeIdx = writeIdx + 1
				if writeIdx ~= i then
					commandFX.list[writeIdx] = fx
				end
				local progress = age / fxDuration
				local alpha = fxAlpha * (1 - progress)
				local r, g, b
				if useCommandColors then
					local color = fx.color
					r, g, b = color[1], color[2], color[3]
				else
					local tc = teamColors[fx.unitTeam]
					if tc then
						r, g, b = tc[1], tc[2], tc[3]
					else
						r, g, b = 1, 1, 1
					end
				end

				GL4AddNormLine(fx.unitX, fx.unitZ, fx.targetX, fx.targetZ, r, g, b, alpha)
			end
		end

		-- Clean up trailing entries
		for i = writeIdx + 1, commandFX.count do
			commandFX.list[i] = nil
		end
		commandFX.count = writeIdx

		-- Flush via GL4 shaders
		if gl4Prim.normLines.count > 0 then
			gl.Scissor(render.dim.l, render.dim.b, render.dim.r - render.dim.l, render.dim.t - render.dim.b)
			gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
			gl.DepthTest(false)

			GL4SetPrimUniforms(gl4Prim.lineShader, gl4Prim.lineUniformLocs)
			local ln = gl4Prim.normLines
			ln.vbo:Upload(ln.data, nil, 0, 1, ln.count * gl4Prim.LINE_STEP)
			glFunc.LineWidth(gl4Prim.CommandLineWidth())
			ln.vao:DrawArrays(GL.LINES, ln.count)
			glFunc.LineWidth(1.0)
			gl.UseShader(0)

			gl.Scissor(false)
		end
	end
end

-- Reads where a unit's orders lead (one call per order, GetUnitCommands would make a table for each)
function cmdQueueCache.Refresh(unitID, route, maxOrders)
	route.stale = false
	local n = 0
	local unitTeam = spFunc.GetUnitTeam(unitID)
	-- Skip gaia units, and AI units (always for scav/raptor, optionally for other AI)
	if
		unitTeam ~= gaiaTeamID
		and not scavRaptorTeams[unitTeam]
		and not (config.hideAICommands and aiTeams[unitTeam])
	then
		local maxUnits = Game.maxUnits or 32000 -- features are encoded as featureID + maxUnits
		for i = 1, maxOrders do
			local cmdID, _, _, p1, p2, p3, p4, p5, p6 = spFunc.GetUnitCurrentCommand(unitID, i)
			if not cmdID then
				break
			end
			local x, z, _
			if cmdID == CMD.MOVE or (p3 and not p5) then -- a position, with or without a radius
				x, z = p1, p3
			elseif p5 and not p6 then -- a target, then the area it was picked from
				if p1 > 0 and p1 < 1000000 then
					x, _, z = spFunc.GetUnitPosition(p1)
				else
					x, z = p2, p4
				end
			elseif p1 and not p2 then -- a target
				if p1 >= maxUnits then
					x, _, z = spFunc.GetFeaturePosition(p1 - maxUnits)
				else
					x, _, z = spFunc.GetUnitPosition(p1)
				end
			end
			if x and z then
				n = n + 1
				local point = route[n]
				if not point then
					point = {}
					route[n] = point
				end
				point[1], point[2], point[3] = x, z, cmdID
			end
		end
	end
	route.n = n
end

local function DrawCommandQueuesOverlay(cachedSelectedUnits)
	tracy.ZoneBeginN("W:PIP:CommandQueues")
	cmdQueueCache.counter = cmdQueueCache.counter + 1 -- also without units: a route not shown last time is read again
	cmdQueueCache.pending = false
	-- Check if Shift+Space (meta) is held to show all visible units
	local alt, ctrl, meta, shift = Spring.GetModKeyState()
	local showAllUnits = shift and meta

	-- Reuse pool table instead of allocating new one
	local unitsToShow = pools.unitsToShow
	local unitCount = 0

	if showAllUnits then
		-- Show command queues for all visible units in PIP window
		if miscState.pipUnits then
			local pUnitCount = #miscState.pipUnits
			for i = 1, pUnitCount do
				local uID = miscState.pipUnits[i]
				-- Filter out AI units: always skip scavenger/raptor, optionally skip other AI
				local uTeam = spFunc.GetUnitTeam(uID)
				if not scavRaptorTeams[uTeam] and not (config.hideAICommands and aiTeams[uTeam]) then
					unitCount = unitCount + 1
					unitsToShow[unitCount] = uID
				end
			end
		end
	else
		-- Show only selected units (or tracked player's selected units)
		if interactionState.trackingPlayerID then
			local playerSelections = GetTrackedPlayerSelections(interactionState.trackingPlayerID)
			for unitID in pairs(playerSelections) do
				unitCount = unitCount + 1
				unitsToShow[unitCount] = unitID
			end
		else
			-- Use cached selected units to avoid redundant API call
			local selectedUnits = cachedSelectedUnits
			if not selectedUnits then
				tracy.ZoneEnd()
				return
			end
			local selectedCount = #selectedUnits
			if selectedCount == 0 then
				tracy.ZoneEnd()
				return
			end
			for i = 1, selectedCount do
				unitsToShow[i] = selectedUnits[i]
			end
			unitCount = selectedCount
		end
	end

	if unitCount == 0 then
		tracy.ZoneEnd()
		return
	end

	local useGL4Commands = gl4Prim.enabled

	local counter = cmdQueueCache.counter
	local routes = cmdQueueCache.waypoints

	-- Periodically prune routes of dead units (~every 5 seconds at 60fps)
	if counter % 300 == 0 then
		for uID in pairs(routes) do
			if not spFunc.GetUnitPosition(uID) then
				routes[uID] = nil
			end
		end
	end

	do
		tracy.ZoneBeginN("W:PIP:CommandQueues:Refresh")
		-- Fetch fewer orders per unit when many units are shown
		local maxOrders = unitCount > 20 and 15 or 30
		local budget = cmdQueueCache.REFRESH_LIMIT
		for i = 1, unitCount do
			local uID = unitsToShow[i]
			local route = routes[uID]
			if not route then
				route = { n = 0 }
				routes[uID] = route
			end
			if route.seen ~= counter - 1 then
				route.stale = true
			end
			route.seen = counter
			if route.stale then
				if budget > 0 then
					budget = budget - 1
					cmdQueueCache.Refresh(uID, route, maxOrders)
				else
					cmdQueueCache.pending = true
				end
			end
		end
		local turns = math.max(config.commandQueueRefreshBatchSize, math.ceil(unitCount / cmdQueueCache.TURN_REDRAWS))
		for _ = 1, math.min(turns, unitCount) do
			cmdQueueCache.turn = cmdQueueCache.turn % unitCount + 1
			local uID = unitsToShow[cmdQueueCache.turn]
			cmdQueueCache.Refresh(uID, routes[uID], maxOrders)
		end
		tracy.ZoneEnd()
	end

	-- ========================================================================
	-- GL4 rendering path
	-- ========================================================================
	if useGL4Commands then
		tracy.ZoneBeginN("W:PIP:CommandQueues:Draw")
		gl4Prim.normLines.count = 0
		gl4Prim.circles.count = 0

		-- Increment generation to invalidate previous frame's dedup entries (no clearing needed)
		cmdSegDedupGen = cmdSegDedupGen + 1
		local segDedup = cmdSegDedup
		local segGen = cmdSegDedupGen
		local mFloor = math.floor

		-- Periodically prune stale dedup entries (~every 5 seconds)
		if segGen % 50 == 0 then
			for startKey, ends in pairs(segDedup) do
				local live = false
				for endKey, gen in pairs(ends) do
					if gen < segGen - 2 then
						ends[endKey] = nil
					else
						live = true
					end
				end
				if not live then
					segDedup[startKey] = nil
				end
			end
		end

		local wpCache = cmdQueueCache.waypoints
		local chainBudget = CMD_MAX_CHAIN_UNITS -- only N units get full chain drawing

		for i = 1, unitCount do
			local uID = unitsToShow[i]
			local cached = wpCache[uID]
			if cached and cached.n > 0 then
				local ux, _, uz = spFunc.GetUnitPosition(uID)
				if ux then
					local firstWP = cached[1]

					-- Always draw unit → first waypoint (unique per unit position)
					local firstColor = cmdColors[firstWP[3]] or cmdColors.unknown
					GL4AddNormLine(ux, uz, firstWP[1], firstWP[2], firstColor[1], firstColor[2], firstColor[3], 0.8)

					-- Full chain: only for first N units (rest is visual overlap).
					-- Per-segment dedup ensures shared segments draw only once.
					if cached.n > 1 and chainBudget > 0 then
						chainBudget = chainBudget - 1
						local prevWX, prevWZ = firstWP[1], firstWP[2]
						for j = 2, cached.n do
							local wp = cached[j]
							local cmdX, cmdZ = wp[1], wp[2]
							-- Dedup keys: start and end cell on an 8-unit grid (sub-icon precision), x * 4096 + z,
							-- exact below 2^24 (Lua numbers are float32: one packed key kept only the start)
							local startKey = mFloor(prevWX * 0.125) * 4096 + mFloor(prevWZ * 0.125)
							local endKey = mFloor(cmdX * 0.125) * 4096 + mFloor(cmdZ * 0.125)
							local ends = segDedup[startKey]
							if not ends then
								ends = {}
								segDedup[startKey] = ends
							end
							if ends[endKey] ~= segGen then
								ends[endKey] = segGen
								local cmdID = wp[3]
								local color = cmdColors[cmdID] or cmdColors.unknown
								local r, g, b = color[1], color[2], color[3]
								GL4AddNormLine(prevWX, prevWZ, cmdX, cmdZ, r, g, b, 0.8)
							end
							prevWX, prevWZ = cmdX, cmdZ
						end
					end
				end
			end
		end

		-- Clear leftover entries in pools
		for i = unitCount + 1, #unitsToShow do
			unitsToShow[i] = nil
		end

		-- Flush via GL4 shaders
		if gl4Prim.normLines.count > 0 or gl4Prim.circles.count > 0 then
			gl.Scissor(render.dim.l, render.dim.b, render.dim.r - render.dim.l, render.dim.t - render.dim.b)
			gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
			gl.DepthTest(false)

			if gl4Prim.circles.count > 0 then
				local c = gl4Prim.circles
				c.vbo:Upload(c.data, nil, 0, 1, c.count * gl4Prim.CIRCLE_STEP)
				GL4SetPrimUniforms(c.shader, c.uniformLocs)
				c.vao:DrawArrays(GL.POINTS, c.count)
				gl.UseShader(0)
			end

			if gl4Prim.normLines.count > 0 then
				GL4SetPrimUniforms(gl4Prim.lineShader, gl4Prim.lineUniformLocs)
				local ln = gl4Prim.normLines
				ln.vbo:Upload(ln.data, nil, 0, 1, ln.count * gl4Prim.LINE_STEP)
				glFunc.LineWidth(gl4Prim.CommandLineWidth())
				ln.vao:DrawArrays(GL.LINES, ln.count)
				glFunc.LineWidth(1.0)
				gl.UseShader(0)
			end

			gl.Scissor(false)
		end

		-- Clear leftover entries in pools
		for i = unitCount + 1, #unitsToShow do
			unitsToShow[i] = nil
		end
		tracy.ZoneEnd()
	end
	tracy.ZoneEnd()
end

-- Helper function to draw build drag preview ghosts
local function DrawBuildDragPreview(iconRadiusZoomDistMult)
	if not interactionState.areBuildDragging or #interactionState.buildDragPositions == 0 then
		return
	end

	local _, cmdID = Spring.GetActiveCommand()
	if not cmdID or cmdID >= 0 then
		return
	end

	local buildDefID = -cmdID
	local buildIcon = cache.unitIcon[buildDefID]
	if not buildIcon then
		return
	end

	local buildFacing = Spring.GetBuildFacing()
	local buildWidth = GetBuildingDimensions(buildDefID, buildFacing)
	local centerX = WorldToPipCoords(0, 0)
	local edgeX = WorldToPipCoords(buildWidth, 0)
	local iconSize = math.abs(edgeX - centerX)

	glFunc.Texture(buildIcon.bitmap)

	for i = 1, #interactionState.buildDragPositions do
		local pos = interactionState.buildDragPositions[i]
		local cx, cy = WorldToPipCoords(pos.wx, pos.wz)
		local canBuild =
			Spring.TestBuildOrder(buildDefID, pos.wx, spFunc.GetGroundHeight(pos.wx, pos.wz), pos.wz, buildFacing)
		local alpha = math.max(0.3, 0.6 - (i - 1) * 0.05)

		if canBuild == 2 then
			glFunc.Color(1, 1, 1, alpha)
		elseif canBuild == 1 then
			local blockedByMobile = false
			local nearbyUnits = Spring.GetUnitsInCylinder(pos.wx, pos.wz, 64)
			if nearbyUnits then
				for _, unitID in ipairs(nearbyUnits) do
					local unitDefID = spFunc.GetUnitDefID(unitID)
					if unitDefID and cache.canMove[unitDefID] and not cache.isBuilding[unitDefID] then
						blockedByMobile = true
						break
					end
				end
			end

			if blockedByMobile then
				glFunc.Color(1, 1, 1, alpha)
			else
				glFunc.Color(1, 1, 0, alpha)
			end
		else
			glFunc.Color(1, 0, 0, alpha)
		end

		-- Counter-rotate by minimap rotation to stay upright like GL4 icons
		local mapRotDeg = render.minimapRotation ~= 0 and (-render.minimapRotation * 180 / math.pi) or 0
		if mapRotDeg ~= 0 then
			glFunc.PushMatrix()
			glFunc.Translate(cx, cy, 0)
			glFunc.Rotate(mapRotDeg, 0, 0, 1)
			glFunc.TexRect(-iconSize, -iconSize, iconSize, iconSize)
			glFunc.PopMatrix()
		else
			glFunc.TexRect(cx - iconSize, cy - iconSize, cx + iconSize, cy + iconSize)
		end
	end

	glFunc.Texture(false)
end

-- Helper function to draw queued building ghosts
-- Caches the deduplicated build list across frames and only refreshes when unit-list hash changes.
-- Position dedup: when 50 constructors share the same 100-building queue, only 100 entries are
-- drawn (not 5000). Only a rolling batch of units is read each frame.
local queuedBuildCache = {
	builds = {}, -- array of {bitmapIdx, cx, cy, iconSize} — deduplicated
	buildCount = 0,
	positionSeen = {}, -- [quantizedKey] = true — for within-refresh dedup
	lastHash = 0, -- combined hash of unit list + counter for staleness
	bitmaps = {}, -- [idx] = bitmap string — compact bitmap lookup
	bitmapIdx = {}, -- [bitmap] = idx — reverse lookup
	bitmapCount = 0,
	refreshCounter = 0, -- rolling counter for batch refresh
	ordered = false, -- a shown unit got an order since the last rebuild
	trackedUnits = {}, -- reused list of a tracked player's selected units
}

local function DrawQueuedBuilds(iconRadiusZoomDistMult, cachedSelectedUnits)
	tracy.ZoneBeginN("W:PIP:QueuedBuilds")
	if cameraState.zoom < config.queuedBuildMinZoom then
		tracy.ZoneEnd()
		return
	end
	-- When tracking another player, use their selected units instead of the local player's
	local selectedUnits
	local selectedCount = 0
	if interactionState.trackingPlayerID then
		local playerSelections = GetTrackedPlayerSelections(interactionState.trackingPlayerID)
		selectedUnits = queuedBuildCache.trackedUnits
		for unitID in pairs(playerSelections) do
			selectedCount = selectedCount + 1
			selectedUnits[selectedCount] = unitID
		end
	else
		selectedUnits = cachedSelectedUnits
		selectedCount = selectedUnits and #selectedUnits or 0
	end
	if selectedCount == 0 then
		tracy.ZoneEnd()
		return
	end

	-- Cap unit count to avoid reading too many orders with large selections
	if selectedCount > 200 then
		selectedCount = 200
	end

	-- ====================================================================
	-- Build queue caching with position dedup: when 50 constructors share
	-- the same 100-building queue, we only store and draw 100 entries (not
	-- 5000). A rolling batch of 3 units is read per frame.
	-- ====================================================================
	local qbc = queuedBuildCache
	qbc.refreshCounter = qbc.refreshCounter + 1

	-- Hash to detect selection changes
	local selHash = selectedCount
	if selectedCount > 0 then
		selHash = selHash + selectedUnits[1]
	end
	if selectedCount > 1 then
		selHash = selHash + selectedUnits[selectedCount]
	end
	if selectedCount > 2 then
		selHash = selHash + selectedUnits[math.floor(selectedCount / 2)]
	end

	local selChanged = (selHash ~= qbc.lastHash)
	qbc.lastHash = selHash

	-- Force a full rebuild on new orders, and every ~20 frames without any,
	-- so completed/cancelled buildings get cleared from the cache promptly.
	local fullRebuild = selChanged or qbc.ordered or qbc.refreshCounter % 20 == 0
	qbc.ordered = false

	-- Determine refresh batch
	local batchSize = fullRebuild and selectedCount or math.min(3, selectedCount)
	local bStart = fullRebuild and 1 or ((qbc.refreshCounter * batchSize) % selectedCount) + 1
	local bEnd = math.min(bStart + batchSize - 1, selectedCount)

	-- On full rebuild, reset
	if fullRebuild then
		qbc.buildCount = 0
		qbc.bitmapCount = 0
		for k in pairs(qbc.bitmapIdx) do
			qbc.bitmapIdx[k] = nil
		end
		for k in pairs(qbc.positionSeen) do
			qbc.positionSeen[k] = nil
		end
	end

	local posSeen = qbc.positionSeen
	local mFloor = math.floor
	local builds = qbc.builds
	local bCount = qbc.buildCount
	local bitmaps = qbc.bitmaps
	local bitmapIdx = qbc.bitmapIdx
	local bitmapCount = qbc.bitmapCount

	tracy.ZoneBeginN("W:PIP:QueuedBuilds:Refresh")
	for i = bStart, bEnd do
		local unitID = selectedUnits[i]
		for j = 1, 50 do -- cap at 50 (enough for build grid visibility)
			local cmdID, _, _, bwx, _, bwz = spFunc.GetUnitCurrentCommand(unitID, j)
			if not cmdID then
				break
			end
			local buildIcon = cmdID < 0 and bwz and cache.unitIcon[-cmdID]
			if buildIcon then
				-- Position dedup: one per 16 elmo build square, no two buildings fit in one
				-- (Lua numbers are floats, exact up to 2^24: a finer grid overflows the key)
				local posKey = mFloor(bwx / 16) * 4096 + mFloor(bwz / 16)
				if not posSeen[posKey] then
					posSeen[posKey] = true
					if
						bwx >= render.world.l
						and bwx <= render.world.r
						and bwz >= render.world.t
						and bwz <= render.world.b
					then
						local bitmap = buildIcon.bitmap
						local bIdx = bitmapIdx[bitmap]
						if not bIdx then
							bitmapCount = bitmapCount + 1
							bIdx = bitmapCount
							bitmapIdx[bitmap] = bIdx
							bitmaps[bIdx] = bitmap
						end
						bCount = bCount + 1
						local entry = builds[bCount]
						if not entry then
							entry = {}
							builds[bCount] = entry
						end
						entry[1] = bIdx -- bitmap index
						entry[2] = bwx -- world X (convert to screen at draw time)
						entry[3] = bwz -- world Z
						entry[4] = buildIcon.size -- icon base size
					end
				end
			end
		end
	end
	tracy.ZoneEnd()
	qbc.buildCount = bCount
	qbc.bitmapCount = bitmapCount

	if bCount == 0 then
		tracy.ZoneEnd()
		return
	end

	-- Counter-rotate by minimap rotation so build queue icons stay upright,
	-- matching the GL4 shader icons which handle rotation in the vertex shader
	local mapRotDeg = render.minimapRotation ~= 0 and (-render.minimapRotation * 180 / math.pi) or 0
	local isRotated = mapRotDeg ~= 0
	local rotSin, rotCos
	if isRotated then
		local rotRad = mapRotDeg * math.pi / 180
		rotSin = math.sin(rotRad)
		rotCos = math.cos(rotRad)
	end
	local drawLimit = (#miscState.pipUnits > 1500) and config.queuedBuildDenseDrawLimit or config.queuedBuildDrawLimit
	local drawStep = bCount > drawLimit and math.ceil(bCount / drawLimit) or 1

	-- Group by bitmap and draw
	-- The lists hold indices into builds and are kept: only their counts start over
	local buildsByTexture, buildCountByTexture = pools.buildsByTexture, pools.buildCountByTexture
	for bmpKey = 1, bitmapCount do
		buildCountByTexture[bmpKey] = 0
	end

	for i = 1, bCount, drawStep do
		local bmpKey = builds[i][1]
		local texBuilds = buildsByTexture[bmpKey]
		if not texBuilds then
			texBuilds = {}
			buildsByTexture[bmpKey] = texBuilds
		end
		local texCount = buildCountByTexture[bmpKey] + 1
		buildCountByTexture[bmpKey] = texCount
		texBuilds[texCount] = i
	end

	glFunc.Color(0.5, 1, 0.5, 0.4)
	tracy.ZoneBeginN("W:PIP:QueuedBuilds:Draw")
	for bmpKey = 1, bitmapCount do
		local texBuilds = buildsByTexture[bmpKey]
		local texCount = buildCountByTexture[bmpKey]
		if texCount > 0 then
			glFunc.Texture(bitmaps[bmpKey])
		end
		for i = 1, texCount do
			local entry = builds[texBuilds[i]]
			local cx, cy = WorldToPipCoords(entry[2], entry[3])
			local iconSize = iconRadiusZoomDistMult * entry[4]
			if isRotated then
				_frag.x = cx
				_frag.y = cy
				_frag.hs = iconSize
				_frag.sinRot = rotSin
				_frag.cosRot = rotCos
				_frag.uvx1 = 0
				_frag.uvy1 = 1
				_frag.uvx2 = 1
				_frag.uvy2 = 0
				glFunc.BeginEnd(glConst.QUADS, drawRotatedFragQuad)
			else
				glFunc.TexRect(cx - iconSize, cy - iconSize, cx + iconSize, cy + iconSize)
			end
		end
	end
	glFunc.Texture(false)
	tracy.ZoneEnd()
	tracy.ZoneEnd()
end

----------------------------------------------------------------------------------------------------
-- GL4 Instanced Icon Drawing
----------------------------------------------------------------------------------------------------
-- Replaces the DrawUnit loop + DrawIcons function with a single GPU instanced draw call.
-- Instead of per-unit Lua→C API calls and per-icon texture switches, all icons are packed
-- into a VBO and drawn with a single DrawArrays call through a texture atlas.
-- Team colors flattened for per-unit lookups (the GL4 icon path refreshes these each render)
function gl4Icons.EnsureTeamColorArrays()
	local teamColorR = gl4Icons._teamColorR
	if not teamColorR then
		teamColorR = {}
		gl4Icons._teamColorR = teamColorR
		gl4Icons._teamColorG = {}
		gl4Icons._teamColorB = {}
	end
	if not gl4Icons._teamColorBrightness then
		gl4Icons._teamColorBrightness = {}
	end
	local teamColorG, teamColorB, teamColorBrightness =
		gl4Icons._teamColorG, gl4Icons._teamColorB, gl4Icons._teamColorBrightness
	for tID, c in pairs(teamColors) do
		teamColorR[tID] = c[1]
		teamColorG[tID] = c[2]
		teamColorB[tID] = c[3]
		teamColorBrightness[tID] = 1 - config.unitpicDarken * (1 - (c[1] + c[2] + c[3]) / 3)
	end
end

-- Takeable teams (leaderless, alive, non-AI): cached, invalidated on PlayerChanged
-- After GameOver, takeable is always empty (no point blinking — game is done)
function gl4Icons.GetTakeableTeams()
	local takeableTeams = miscState.cachedTakeableTeams
	if not takeableTeams then
		takeableTeams = {}
		miscState.cachedTakeableTeams = takeableTeams
		if not miscState.isGameOver then
			for _, tID in ipairs(Spring.GetTeamList()) do
				local _, leader, isDead, hasAI = Spring.GetTeamInfo(tID, false)
				if leader == -1 and not isDead and not hasAI then
					takeableTeams[tID] = true
				end
			end
		end
	end
	return takeableTeams
end

-- Unitpic overlay for gl4Icons.unitpicEntries (shared by the live GL4 path and rewind playback)
function gl4Icons.DrawUnitpicEntries(unitpicCount, iconRadiusZoomDistMult)
	local resScale = render.contentScale or 1
	local unitpicEntries = gl4Icons.unitpicEntries
	local cacheUnitIcon = cache.unitIcon
	local mathFloor = math.floor
	gl4Icons.EnsureTeamColorArrays()
	local teamColorR, teamColorG, teamColorB = gl4Icons._teamColorR, gl4Icons._teamColorG, gl4Icons._teamColorB
	local teamColorBrightness = gl4Icons._teamColorBrightness
	tracy.ZoneBeginN("W:PIP:Icons:Unitpics")
	gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
	-- Scale unitpics up progressively with zoom to better match real-world unit sizes
	local zoomFrac = math.max(0, (cameraState.zoom - config.unitpicZoomThreshold) / (1 - config.unitpicZoomThreshold))
	local unitpicSizeMult = 0.88 + 0.05 * zoomFrac
	local picTexInset = config.unitpicTexInset
	local distMult = math.min(math.max(1, 2.2 - (cameraState.zoom * 3.3)), 3)
	local teamBorderSize = 3 * cameraState.zoom * distMult * resScale
	local blackBorderSize = 4 * cameraState.zoom * distMult * resScale
	local cornerCutRatio = 0.18
	local unitpicBaseSize = iconRadiusZoomDistMult * unitpicSizeMult
	local teamBorderPixels = mathFloor(teamBorderSize + 0.5)
	local blackBorderPixels = mathFloor(blackBorderSize + 0.5)
	local teamCornerAdjustment = teamBorderPixels * 0.5858
	local blackCornerAdjustment = blackBorderPixels * 0.5858
	local outlinePixels = math.max(2 * resScale, mathFloor(unitpicBaseSize * config.unitpicSelectedOutline + 0.5))
	local isRotated = render.minimapRotation ~= 0
	local hoveredID = drawData.hoveredUnitID
	local cacheUnitPic = cache.unitPic
	local warmedUnitpics = gl4Icons.unitpicWarm.warmed
	local geometryCache = gl4Icons.unitpicGeometry
	local geometryGeneration = gl4Icons.unitpicGeometryGeneration + 1
	gl4Icons.unitpicGeometryGeneration = geometryGeneration
	-- Cap list re-bakes per render: all defs bake at the same time, so a zoom
	-- sweep would otherwise re-bake every def in the same frame (a >1ms wave).
	-- Out-of-window defs keep drawing scaled until their turn.
	local rebakeBudget = 6

	-- Draw each unitpic (already in correct layer order from 4-pass processing).
	-- Per-def octagon geometry is baked into small display lists (black border plain and
	-- with the selected outline, team border, textured pic with its bind); per unit only matrix +
	-- colors + three CallLists are issued instead of ~35 immediate-mode calls. Lists
	-- rebuild only when the zoom-derived integer sizes actually change.
	for j = 1, unitpicCount do
		local up = unitpicEntries[j]
		local uDefID, uTeam = up[3], up[4]
		local isSelected, buildProgress, uID = up[5], up[6], up[7]

		local px = mathFloor(up[1] + 0.5)
		local py = mathFloor(up[2] + 0.5)
		local geometry = geometryCache[uDefID]
		if not geometry then
			geometry = {}
			geometryCache[uDefID] = geometry
		end
		local iconSize
		if geometry[1] == geometryGeneration then
			iconSize = geometry[2]
		else
			-- Zoom is absorbed by a per-pic matrix scale against the baked geometry;
			-- lists only re-bake when the accumulated drift leaves the window. The
			-- window is jittered per def so defs re-bake at different zoom points
			-- instead of all in the same frame, and the per-render budget bounds
			-- the worst frame even when many fall due together.
			geometry[1] = geometryGeneration
			local baked = geometry[12]
			local sf = baked and (unitpicBaseSize / baked) or 0
			local driftLimit = 0.10 + (uDefID % 8) * 0.015
			if geometry[8] and ((sf > 1 - driftLimit and sf < 1 + driftLimit) or rebakeBudget <= 0) then
				geometry[13] = sf
				iconSize = geometry[2]
			else
				rebakeBudget = rebakeBudget - 1
				local iconData = cacheUnitIcon[uDefID]
				iconSize = mathFloor(unitpicBaseSize * (iconData and iconData.size or 0.5) + 0.5)
				if not (iconSize >= 1) then
					iconSize = 1 -- a sub-pixel or NaN size would divide by zero in the texture chamfer
				end
				local teamBdrSize = iconSize + teamBorderPixels
				local bdrSize = teamBdrSize + blackBorderPixels
				local crnrCut = mathFloor(bdrSize * cornerCutRatio + 0.5)
				local crnrCutOuter = mathFloor(bdrSize * cornerCutRatio * 1.2 + 0.5)
				-- Reduce inner corner cuts so diagonal borders match straight border thickness.
				local crnrCutInner = math.max(0, mathFloor(crnrCut - teamCornerAdjustment + 0.5))
				local crnrCutTeam = math.max(0, mathFloor(crnrCutOuter - blackCornerAdjustment + 0.5))
				tracy.ZoneBeginN("W:PIP:Unitpics:BuildLists")
				geometry[2], geometry[3], geometry[4] = iconSize, teamBdrSize, bdrSize
				geometry[5], geometry[6], geometry[7] = crnrCutOuter, crnrCutInner, crnrCutTeam
				geometry[12] = unitpicBaseSize
				geometry[13] = 1
				if geometry[8] then
					gl.DeleteList(geometry[8])
				end
				if geometry[9] then
					gl.DeleteList(geometry[9])
				end
				if geometry[10] then
					gl.DeleteList(geometry[10])
					geometry[10] = nil
				end
				if geometry[11] then
					gl.DeleteList(geometry[11])
				end
				-- Selected units: a white outline between the team border and a wider black border
				local outlineCorner = outlinePixels * 0.5858
				geometry[11] = gl.CreateList(function()
					glFunc.Texture(false)
					glFunc.Color(0, 0, 0, 0.9)
					glFunc.BeginEnd(
						glConst.TRIANGLE_FAN,
						drawOctagonVertices,
						0,
						0,
						bdrSize + outlinePixels,
						crnrCutOuter + outlineCorner
					)
					glFunc.Color(1, 1, 1, 1)
					glFunc.BeginEnd(
						glConst.TRIANGLE_FAN,
						drawOctagonVertices,
						0,
						0,
						teamBdrSize + outlinePixels,
						crnrCutTeam + outlineCorner
					)
				end)
				-- Black border octagon (clears texture state left bound by the previous
				-- pic's textured list; the constant black color is baked in too)
				geometry[8] = gl.CreateList(function()
					glFunc.Texture(false)
					glFunc.Color(0, 0, 0, 0.9)
					glFunc.BeginEnd(glConst.TRIANGLE_FAN, drawOctagonVertices, 0, 0, bdrSize, crnrCutOuter)
				end)
				-- Team color border octagon
				geometry[9] = gl.CreateList(function()
					glFunc.BeginEnd(glConst.TRIANGLE_FAN, drawOctagonVertices, 0, 0, teamBdrSize, crnrCutTeam)
				end)
				-- Textured pic octagon with its bind baked in. If the texture isn't
				-- loaded yet (warm-up pending), leave nil — the lazy path below
				-- bakes it on the first successful bind.
				local unitpic = cacheUnitPic[uDefID]
				if unitpic then
					local bindOk = false
					local list = gl.CreateList(function()
						bindOk = glFunc.Texture(unitpic)
						if bindOk then
							glFunc.BeginEnd(
								glConst.TRIANGLE_FAN,
								drawTexturedOctagonVertices,
								0,
								0,
								iconSize,
								crnrCutInner,
								picTexInset
							)
						end
					end)
					if bindOk then
						geometry[10] = list
						warmedUnitpics[uDefID] = true
					else
						gl.DeleteList(list)
					end
				end
				tracy.ZoneEnd()
			end
		end

		local opacity = buildProgress >= 1 and 1.0 or (0.2 + (buildProgress * 0.5))
		local isHovered = hoveredID and uID == hoveredID

		glFunc.PushMatrix()
		glFunc.Translate(px, py, 0)
		if isRotated then
			glFunc.Rotate(-render.minimapRotation * 180 / math.pi, 0, 0, 1)
		end
		-- Zoom drift since the lists were baked is absorbed by a uniform scale
		local picScale = geometry[13] or 1
		if picScale ~= 1 then
			glFunc.Scale(picScale, picScale, 1)
		end

		-- Black border, with the white outline when selected (colors baked into the lists)
		gl.CallList(geometry[isSelected and 11 or 8])

		-- Team color border
		glFunc.Color(teamColorR[uTeam] or 1, teamColorG[uTeam] or 1, teamColorB[uTeam] or 1, 1)
		gl.CallList(geometry[9])

		-- Unitpic texture
		local picList = geometry[10]
		if not picList then
			-- Texture wasn't loaded when the lists were built; retry and bake the
			-- list on the first successful bind (warm-up loads pics over time)
			local unitpic = cacheUnitPic[uDefID]
			if unitpic and glFunc.Texture(unitpic) then
				warmedUnitpics[uDefID] = true
				local iSize, cInner = geometry[2], geometry[6]
				picList = gl.CreateList(function()
					glFunc.Texture(unitpic)
					glFunc.BeginEnd(glConst.TRIANGLE_FAN, drawTexturedOctagonVertices, 0, 0, iSize, cInner, picTexInset)
				end)
				geometry[10] = picList
			end
		end
		if picList then
			local brightness = isSelected and 1 or teamColorBrightness[uTeam] or 1
			glFunc.Color(brightness, brightness, brightness, opacity)
			gl.CallList(picList)
			if isHovered then -- lit up
				gl.Blending(GL.SRC_ALPHA, GL.ONE)
				glFunc.Color(1, 1, 1, 0.18)
				gl.CallList(picList)
				gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
			end
		end

		-- Health bar (only for damaged units, inside the icon area)
		local healthFrac = up[8] or 1
		if healthFrac < 0.99 then
			local barW = iconSize * 0.82
			local barH, outl
			if isRotated then
				barH = math.max(1, iconSize * 0.1508)
				outl = math.max(1, barH * 0.2)
			else
				barH = math.max(1, iconSize * 0.185)
				outl = math.max(1, barH * 0.4)
			end
			local barY = iconSize - barH * 1.5
			DrawUnitpicHealthBar(0, barY, barW, barH, outl, healthFrac)
		end

		glFunc.PopMatrix()
	end

	glFunc.Texture(false)
	tracy.ZoneEnd()
end

local function GL4DrawIcons(checkAllyTeamID, selectedSet, trackingSet)
	tracy.ZoneBeginN("W:PIP:GL4Icons")
	-- Engine-matching icon size (MiniMap.cpp lines 518-526):
	-- Engine dpr = unitBaseSize * (ppe^2 * mapX * mapZ / 40000)^0.25 where ppe = pixels/elmo = zoom.
	-- Simplifies to: unitBaseSize * (mapX*mapZ/40000)^0.25 * sqrt(zoom).
	-- Independent of PIP pixel dimensions (aspect ratio doesn't affect icon size).
	local resScale = render.contentScale or 1
	local unitBaseSize = gl4Icons.GetIconBaseSize()
	local iconRadiusZoomDistMult = unitBaseSize
		* (mapInfo.mapSizeX * mapInfo.mapSizeZ / 40000) ^ 0.25
		* math.sqrt(cameraState.zoom)
		* resScale

	-- Resolution boost: icons look relatively small on high-res screens, so scale them up
	-- slightly. Linear from 1080p (1.0x) to 5K (1.18x), capped at 1.18x.
	local resBoost = 1.0 + 0.18 * math.min(math.max((render.vsy - 1080) / (2880 - 1080), 0), 1)
	iconRadiusZoomDistMult = iconRadiusZoomDistMult * resBoost

	-- Unit-count density scaling: shrink icons when there are many units, fading out at higher zoom
	local unitCount = #miscState.pipUnits
	if config.iconDensityScaling then
		local totalUnits = unitCount
		local unitFraction = math.min(totalUnits / config.iconDensityMaxUnits, 1.0)
		local densityScale = 1.0 - (1.0 - config.iconDensityMinScale) * unitFraction
		-- Fade out the reduction at higher zoom levels (zoomed in) so close-up icons stay full size
		local zoomFade = 1.0
			- math.min(
				math.max(
					(cameraState.zoom - config.iconDensityZoomFadeStart)
						/ (config.iconDensityZoomFadeEnd - config.iconDensityZoomFadeStart),
					0
				),
				1
			)
		iconRadiusZoomDistMult = iconRadiusZoomDistMult * (1.0 - (1.0 - densityScale) * zoomFade)
	end

	-- Check if unitpics should be shown at this zoom level
	-- Use targetZoom (instant scroll response) instead of smooth zoom so the transition from
	-- unitpics to icons happens immediately when the user scrolls out, not after the smooth
	-- zoom animation catches up (which would leave a visible gap with no icons/unitpics).
	local aboveUnitpicThreshold = config.showUnitpics and cameraState.targetZoom >= config.unitpicZoomThreshold
	if not aboveUnitpicThreshold then
		gl4Icons.DeactivateUnitpics()
	end
	local unitpicWarmCandidate = config.showUnitpics
		and (gl4Icons.unitpicsActive or unitCount <= config.unitpicMaxUnits)
		and cameraState.targetZoom >= (config.unitpicZoomThreshold - config.unitpicWarmupRange)
	gl4Icons.ResetUnitpicWarmQueue()
	local unitpicEntries = gl4Icons.unitpicEntries
	if not unitpicEntries then
		unitpicEntries = {}
		gl4Icons.unitpicEntries = unitpicEntries
	end
	local unitpicCount = 0

	-- Write ghost+building data into building-specific array, mobile into main array.
	-- Building VBO is uploaded independently (only when building state changes).
	local bldgData = gl4Icons.bldgInstanceData
	local data = bldgData -- Start writing to building array (ghosts + buildings first)
	local unitDefCacheTbl = gl4Icons.unitDefCache
	local unitTeamCacheTbl = gl4Icons.unitTeamCache
	local unitDefLayerTbl = gl4Icons.unitDefLayer
	local atlasUVs = gl4Icons.atlasUVs
	local defaultUV = gl4Icons.defaultUV
	if not defaultUV then
		-- Atlas wasn't ready during Initialize() (race condition at game start).
		-- Retry once — by now the engine should have finalized the $icons atlas.
		InitGL4Icons()
		defaultUV = gl4Icons.defaultUV
		atlasUVs = gl4Icons.atlasUVs
		bldgData = gl4Icons.bldgInstanceData
		data = bldgData
		if not defaultUV then
			tracy.ZoneEnd()
			return 1
		end -- Still not available, skip icon drawing
	end
	local cacheUnitIcon = cache.unitIcon
	local cacheIsBuilding = cache.isBuilding
	local localCantBeTransported = cache.cantBeTransported
	local crashingUnits = miscState.crashingUnits
	local localTeamAllyTeamCache = teamAllyTeamCache
	local localTeamColors = teamColors
	local localBuildPosX = ownBuildingPosX
	local localBuildPosZ = ownBuildingPosZ
	local usedElements = 0
	local maxInst = gl4Icons.MAX_INSTANCES
	local instStep = gl4Icons.INSTANCE_STEP
	local pipUnits = miscState.pipUnits
	if unitpicWarmCandidate then
		-- Before initial entry, keep all units on icons until every buildpic is ready.
		-- Once active, newly encountered buildpics warm without changing representation.
		for i = 1, unitCount do
			local uID = pipUnits[i]
			local uDefID = unitDefCacheTbl[uID]
			if not uDefID then
				uDefID = spFunc.GetUnitDefID(uID)
				if uDefID then
					unitDefCacheTbl[uID] = uDefID
				end
			end
			if uDefID and not cache.isHidden[uDefID] then
				gl4Icons.QueueUnitpicWarm(uDefID)
			end
		end
		gl4Icons.unitpicWarm.ready = gl4Icons.unitpicWarm.count == 0
	else
		gl4Icons.unitpicWarm.ready = false
	end
	if
		not gl4Icons.unitpicsActive
		and aboveUnitpicThreshold
		and unitCount <= config.unitpicMaxUnits
		and gl4Icons.unitpicWarm.ready
	then
		gl4Icons.unitpicsActive = true
	end
	local useUnitpics = gl4Icons.unitpicsActive and aboveUnitpicThreshold

	-- Position cache tables (populated during sort key pass, consumed by processUnit)
	local localCachePosX = gl4Icons.cachedPosX
	local localCachePosZ = gl4Icons.cachedPosZ

	-- Pre-build combined UV+size lookup (one array instead of two hash lookups per unit)
	local uvSizeLookup = gl4Icons._uvSizeLookup
	if not uvSizeLookup then
		uvSizeLookup = {}
		for uDefID, uvs in pairs(atlasUVs) do
			local icon = cacheUnitIcon[uDefID]
			local sz = icon and icon.size or 0.5
			uvSizeLookup[uDefID] = { uvs[1], uvs[2], uvs[3], uvs[4], sz }
		end
		gl4Icons._uvSizeLookup = uvSizeLookup
	end
	local defaultUVSize = gl4Icons._defaultUVSize
	if not defaultUVSize then
		defaultUVSize = { defaultUV[1], defaultUV[2], defaultUV[3], defaultUV[4], 0.5 }
		gl4Icons._defaultUVSize = defaultUVSize
	end

	-- Pre-flatten team colors into separate R/G/B arrays (avoids nested table access per unit)
	gl4Icons.EnsureTeamColorArrays()
	local teamColorR = gl4Icons._teamColorR
	local teamColorG = gl4Icons._teamColorG
	local teamColorB = gl4Icons._teamColorB

	-- At high unit counts, skip cosmetic-only features (stun tint, damage flash)
	-- to reduce per-unit API calls. These are barely visible at the zoom levels
	-- where thousands of units are on screen.
	local skipCosmetics = unitCount > config.iconCosmeticSkipThreshold

	-- At very high unit counts, skip position refresh for most mobile units to reduce
	-- GetUnitBasePosition() API calls. Fast mobile refreshes every 3rd frame (round-robin).
	-- Slow mobile refreshes every 6th frame (they barely move between frames).
	local skipMobilePosRefresh = unitCount > config.iconPosRefreshThreshold
	local posRefreshSlot
	local slowPosRefreshSlot
	if skipMobilePosRefresh then
		gl4Icons._posRefreshCounter = ((gl4Icons._posRefreshCounter or 0) + 1) % 3
		posRefreshSlot = gl4Icons._posRefreshCounter
		gl4Icons._slowPosRefreshCounter = ((gl4Icons._slowPosRefreshCounter or 0) + 1) % 6
		slowPosRefreshSlot = gl4Icons._slowPosRefreshCounter
	end

	-- At extreme unit counts, ghost buildings add little visual value but cost ~1ms+.
	local skipGhosts = unitCount > config.iconGhostSkipThreshold

	-- Mobile VBO block cache: like buildings, cache the VBO output for mobile units.
	-- Fast mobile (aircraft, commanders): rebuild every 2nd frame.
	-- Slow mobile (ground units): rebuild every 4th frame — they move slowly.
	local useMobileBlockCache = unitCount > config.iconMobileBlockThreshold and not useUnitpics
	local mobileBlockRebuild = true
	local slowMobileBlockRebuild = true
	if useMobileBlockCache then
		gl4Icons._mobileBlockAge = (gl4Icons._mobileBlockAge or 0) + 1
		if
			gl4Icons._mobileBlock
			and gl4Icons._mobileBlockAge < 2
			and checkAllyTeamID == gl4Icons._mobileBlockCheckAlly
		then
			mobileBlockRebuild = false
		else
			gl4Icons._mobileBlockAge = 0
		end
		gl4Icons._slowMobileBlockAge = (gl4Icons._slowMobileBlockAge or 0) + 1
		if
			gl4Icons._slowMobileBlock
			and gl4Icons._slowMobileBlockAge < 4
			and checkAllyTeamID == gl4Icons._slowMobileBlockCheckAlly
		then
			slowMobileBlockRebuild = false
		else
			gl4Icons._slowMobileBlockAge = 0
		end
	end
	local mathFloor = math.floor

	-- LOS bitmask constants (raw mode avoids table allocation per GetUnitLosState call)
	local LOS_INLOS = 1
	local LOS_INRADAR = 2
	local LOS_PREVLOS = 4
	local LOS_CONTRADAR = 8

	local takeableTeams = gl4Icons.GetTakeableTeams()

	-- Build tracked set for O(1) lookup in processUnit (must be before processUnit definition)
	local trackedSet = trackingSet
	local trustBuildingVisibility = unitCount > config.iconCosmeticSkipThreshold
		and checkAllyTeamID
		and not state.losViewEnabled
		and not (interactionState.trackingPlayerID and cameraState.mySpecState)

	local _, ghostFullview = Spring.GetSpectatingState()

	-- Process one unit: resolve LOS, look up icon, write to VBO array.
	-- Returns updated usedElements, and true when it wrote a remembered building (no overlays on those).
	-- Defined once to avoid closure per-layer.
	-- (inlined via local function for LuaJIT trace compilation)
	local function processUnit(uID, usedEl)
		if usedEl >= maxInst then
			return usedEl
		end

		-- unitDefID and unitTeam are guaranteed cached by the keysort pass
		local uDefID = unitDefCacheTbl[uID]
		local uTeam = unitTeamCacheTbl[uID]

		-- Get world position from sort-pass cache (avoids redundant GetUnitBasePosition call)
		local ux = localCachePosX[uID]
		local uz = localCachePosZ[uID]
		if not ux then
			-- Fallback: unit wasn't in sort pass (shouldn't happen, but be safe)
			local x, _, z = spFunc.GetUnitBasePosition(uID)
			if not x then
				return usedEl
			end
			ux, uz = x, z
		end

		-- LOS filtering for enemy units
		local isRadar = false
		local visibleDefID = uDefID
		if checkAllyTeamID and uTeam then
			local unitAllyTeam = localTeamAllyTeamCache[uTeam]
			if not unitAllyTeam then
				unitAllyTeam = spFunc.GetTeamAllyTeamID(uTeam)
				localTeamAllyTeamCache[uTeam] = unitAllyTeam
			end
			if unitAllyTeam ~= checkAllyTeamID then
				local isBuildingLike = cacheIsBuilding[uDefID] or cache.isPseudoBuilding[uDefID]
				if trustBuildingVisibility and isBuildingLike then
					local g = ghostBuildings[uID]
					if g then
						g.defID = uDefID
						g.x = ux
						g.z = uz
						g.teamID = uTeam
					else
						ghostBuildings[uID] = { defID = uDefID, x = ux, z = uz, teamID = uTeam }
					end
				else
					local losBits = spFunc.GetUnitLosState(uID, checkAllyTeamID, true)
					if not losBits or losBits == 0 then
						return usedEl
					elseif losBits % (LOS_INLOS * 2) >= LOS_INLOS then
						-- full LOS: draw normally, and record building ghost for when it leaves LOS
						if isBuildingLike then
							local g = ghostBuildings[uID]
							if g then
								g.defID = uDefID
								g.x = ux
								g.z = uz
								g.teamID = uTeam
							else
								ghostBuildings[uID] = { defID = uDefID, x = ux, z = uz, teamID = uTeam }
							end
						end
					elseif losBits % (LOS_INRADAR * 2) >= LOS_INRADAR then
						-- Buildings in radar: don't wobble (they're stationary, position is known)
						if not isBuildingLike then
							isRadar = true
						end
						-- the engine's rule: seen before and radar contact kept since (both bits)
						local typed = (losBits % (LOS_PREVLOS * 2) >= LOS_PREVLOS)
							and (losBits % (LOS_CONTRADAR * 2) >= LOS_CONTRADAR)
						if not (typed and uDefID) then
							visibleDefID = nil
						end
					else
						-- Not in LOS or radar, but has some bits (e.g. PREVLOS).
						-- Record ghost for previously-seen buildings so they appear as ghosts.
						if isBuildingLike and losBits % (LOS_PREVLOS * 2) >= LOS_PREVLOS then
							local g = ghostBuildings[uID]
							if g then
								g.defID = uDefID
								g.x = ux
								g.z = uz
								g.teamID = uTeam
							else
								ghostBuildings[uID] = { defID = uDefID, x = ux, z = uz, teamID = uTeam }
							end
							-- With full view it is in pipUnits, where the ghost pass can't tell it from a visible one
							if ghostFullview then
								local uvs = uvSizeLookup[uDefID] or defaultUVSize
								local dim = 0.6 -- as the ghost pass
								local off = usedEl * instStep
								data[off + 1] = ux
								data[off + 2] = uz
								data[off + 3] = uvs[5]
								data[off + 4] = 100 * 32
								data[off + 5] = uvs[1]
								data[off + 6] = uvs[2]
								data[off + 7] = uvs[3]
								data[off + 8] = uvs[4]
								data[off + 9] = (teamColorR[uTeam] or 1) * dim
								data[off + 10] = (teamColorG[uTeam] or 1) * dim
								data[off + 11] = (teamColorB[uTeam] or 1) * dim
								data[off + 12] = (uID * 0.37) % 6.2832
								return usedEl + 1, true
							end
						end
						return usedEl
					end
				end
			end
		end

		if not visibleDefID and not isRadar then
			return usedEl
		end

		-- Look up atlas UV and size scale (combined single-table lookup)
		local uvs = uvSizeLookup[visibleDefID] or defaultUVSize

		-- Team color (white if selected, flattened lookup)
		local r, g, b
		if selectedSet and selectedSet[uID] then
			r, g, b = 1, 1, 1
		else
			r = teamColorR[uTeam] or 1
			g = teamColorG[uTeam] or 1
			b = teamColorB[uTeam] or 1
		end

		-- Damage flash: briefly flash toward white when unit takes damage
		-- Cost: one table lookup per unit (no API calls — fed by widget:UnitDamaged)
		local flashFactor = 0
		local flash = damageFlash[uID]
		if flash then
			local elapsed = gameTime - flash.time
			if elapsed < DAMAGE_FLASH_DURATION then
				local f = flash.intensity * (1 - elapsed / DAMAGE_FLASH_DURATION)
				flashFactor = f
				r = r + (1 - r) * f
				g = g + (1 - g) * f
				b = b + (1 - b) * f
			else
				damageFlash[uID] = nil -- expired, clean up
			end
		end

		-- Stun detection (EMP/paralyze, not build-in-progress)
		-- Skipped at high unit counts (cosmetic gray tint, saves API call per unit)
		local isStunned = false
		local healthPct = 100 -- default full health
		if not skipCosmetics and not isRadar then
			local stun, _, buildStun = spFunc.GetUnitIsStunned(uID)
			if stun and not buildStun then
				isStunned = true
			end
		end

		-- Self-destruct: use event-driven cache (no per-unit API call)
		local isSelfD = not isRadar and selfDUnits[uID] or false
		-- Collect unitpic data when zoomed in (only for fully visible, non-radar units)
		-- Also fetch health for damage indication (icon tint + unitpic health bar)
		if useUnitpics and not isRadar and visibleDefID then
			local hp, maxHP, _, _, bp = spFunc.GetUnitHealth(uID)
			if hp and maxHP and maxHP > 0 then
				healthPct = math.max(0, math.min(100, mathFloor(hp / maxHP * 100)))
			end
			unitpicCount = unitpicCount + 1
			local up = unitpicEntries[unitpicCount]
			if not up then
				up = {}
				unitpicEntries[unitpicCount] = up
			end
			up[1] = wtp.offsetX + ux * wtp.scaleX -- pipX
			up[2] = wtp.offsetZ + uz * wtp.scaleZ -- pipY
			up[3] = visibleDefID
			up[4] = uTeam
			up[5] = (selectedSet and selectedSet[uID]) and true or false
			up[6] = bp or 1 -- buildProgress
			up[7] = uID
			up[8] = healthPct / 100 -- health fraction for health bar
			return usedEl -- Skip GL4 icon — unitpic will be drawn on top instead
		elseif not skipCosmetics and not isRadar then
			-- Non-unitpic zoom: still fetch health for icon damage tint
			local hp, maxHP = spFunc.GetUnitHealth(uID)
			if hp and maxHP and maxHP > 0 then
				healthPct = math.max(0, math.min(100, mathFloor(hp / maxHP * 100)))
			end
		end

		-- Write 12 floats directly into pre-allocated array
		local off = usedEl * instStep
		-- Takeable blink only for teams on the viewer's own allyteam (can't take enemy units)
		local isTakeable = takeableTeams[uTeam] and checkAllyTeamID and localTeamAllyTeamCache[uTeam] == checkAllyTeamID
		data[off + 1] = ux
		data[off + 2] = uz
		data[off + 3] = uvs[5]
		data[off + 4] = healthPct * 32
			+ (isRadar and 1 or 0)
			+ (isTakeable and 2 or 0)
			+ (isStunned and 4 or 0)
			+ (trackedSet and trackedSet[uID] and 8 or 0)
			+ (isSelfD and 16 or 0)
		data[off + 5] = uvs[1]
		data[off + 6] = uvs[2]
		data[off + 7] = uvs[3]
		data[off + 8] = uvs[4]
		data[off + 9] = r
		data[off + 10] = g
		data[off + 11] = b
		data[off + 12] = (uID * 0.37) % 6.2832 + mathFloor(flashFactor * 100) * 7.0
		return usedEl + 1
	end

	local icT0 = os.clock()

	-- Ghost building pass: enemy buildings previously seen but no longer in LOS
	tracy.ZoneBeginN("W:PIP:Icons:Ghost")
	-- Rendered first (lowest VBO indices) so live icons overdraw them correctly.
	--
	-- Two visibility strategies depending on mode:
	-- 1) LOS view: use GetUnitLosState to query the viewed allyteam's actual LOS.
	-- 2) Otherwise: use pipUnits membership (from GetUnitsInRectangle). Engine LOS APIs
	--    are unreliable for spectators who toggled fullview OFF, but GetUnitsInRectangle
	--    correctly filters to visible units only.
	-- (With fullview ON every building in view is in pipUnits: processUnit draws the remembered ones.)
	local ghostHash = 0 -- Track ghost changes for building VBO dirty detection
	-- Determine which visibility check to use
	local isLosViewMode = state.losViewEnabled and state.losViewAllyTeam
	if checkAllyTeamID and not skipGhosts and not ghostFullview then
		-- For non-LOS-view mode: build O(1) lookup of units returned by GetUnitsInRectangle
		local liveSet
		if not isLosViewMode then
			liveSet = pools.liveSet
			for unitID in pairs(liveSet) do
				liveSet[unitID] = nil
			end
			local localPipUnits = miscState.pipUnits
			for i = 1, #localPipUnits do
				liveSet[localPipUnits[i]] = true
			end
		end

		local viewL = render.world.l - 220
		local viewR = render.world.r + 220
		local viewT = render.world.t - 220
		local viewB = render.world.b + 220

		for gID, ghost in pairs(ghostBuildings) do
			if usedElements >= maxInst then
				break
			end
			if ghost.x >= viewL and ghost.x <= viewR and ghost.z >= viewT and ghost.z <= viewB then
				-- Determine if this ghost is currently visible to the viewer
				local isVisible
				if isLosViewMode then
					-- LOS view: check if the building is in LOS or radar for the viewed allyteam
					local lb = spFunc.GetUnitLosState(gID, checkAllyTeamID, true)
					isVisible = lb and (lb % 2 >= 1 or lb % 4 >= 2) -- INLOS or INRADAR
				else
					-- Fullview OFF: check if the building is in pipUnits (engine-enforced visibility)
					isVisible = liveSet[gID]
				end
				if not isVisible then
					-- Building is in fog-of-war for the viewer. Draw a dimmed ghost icon.
					local uvs, sizeScale
					if cacheUnitIcon[ghost.defID] then
						uvs = atlasUVs[ghost.defID] or defaultUV
						sizeScale = cacheUnitIcon[ghost.defID].size
					else
						uvs = defaultUV
						sizeScale = 0.5
					end
					local color = localTeamColors[ghost.teamID]
					-- Dim ghost icons to simulate being under FoW overlay (engine draws them below LOS layer)
					local dim = 0.6
					local r, g, b =
						(color and color[1] or 1) * dim,
						(color and color[2] or 1) * dim,
						(color and color[3] or 1) * dim
					local off = usedElements * gl4Icons.INSTANCE_STEP
					-- Ghost buildings are always from a different allyteam (enemy) — never takeable
					-- Health=100 (full) so shader doesn't apply damage darkening on top of ghost dim
					data[off + 1] = ghost.x
					data[off + 2] = ghost.z
					data[off + 3] = sizeScale
					data[off + 4] = 100 * 32
					data[off + 5] = uvs[1]
					data[off + 6] = uvs[2]
					data[off + 7] = uvs[3]
					data[off + 8] = uvs[4]
					data[off + 9] = r
					data[off + 10] = g
					data[off + 11] = b
					data[off + 12] = (gID * 0.37) % 6.2832
					usedElements = usedElements + 1
					ghostHash = ghostHash + gID
				end
			end
			-- If liveSet[gID] is true, processUnit will draw the live icon (which overdraws
			-- the ghost at its VBO index). Ghost data stays in the table for when the building
			-- leaves LOS/radar again. Dead-building cleanup is handled by UnitDestroyed callback
			-- (fires for units visible to the viewed allyteam) and by the periodic fullview scan
			-- (dead units are absent from GetAllUnits, so stale ghosts are cleared on next rescan).
		end
	end
	local ghostElementCount = usedElements -- Ghost elements in building VBO
	tracy.ZoneEnd()

	local icT1 = os.clock()

	-- Sort units by (layer, Z depth) with unitID tiebreaker for deterministic draw order.
	-- Layer is primary (structures→ground→air→commanders). Z depth gives correct
	-- front-to-back ordering (larger Z = further south = drawn on top).
	-- UnitID tiebreaker in comparator prevents z-fighting from equal-Z units.
	-- Position is cached here so processUnit can reuse it without a second API call.
	--
	-- Buildings are separated from mobile units so we can cache their sort order.
	-- Immobile buildings never change position, so their relative sort order is stable.
	-- We only re-sort buildings when the visible set changes (detected via count + hash).
	-- Mobile units are split into fast (aircraft, commanders) and slow (ground) for
	-- independent block caching: slow ground units update less frequently.
	local buildingIDs = gl4Icons._buildingBuf
	local mobileIDs = gl4Icons._mobileBuf
	local slowMobileIDs = gl4Icons._slowMobileBuf
	local isFastMobileTbl = gl4Icons.isFastMobile
	local bCount, mCount, smCount = 0, 0, 0
	local bldgHash = 0
	local defaultLayer = gl4Icons.LAYER_GROUND
	local isHidden = cache.isHidden
	tracy.ZoneBeginN("W:PIP:Icons:Classify")
	-- Predict whether building block cache will be valid this frame.
	-- If valid, we skip writing localCachePosX/Z for buildings (saves ~3600 table writes).
	-- Prediction uses previous frame's bCount/hash — if buildings didn't change last frame,
	-- they almost certainly won't this frame either. Worst case: one extra rebuild.
	-- At low zoom / dense views, extend forced rebuild interval (LOS changes less visible,
	-- and rebuilding thousands of static building icons is expensive).
	local bldgBlockGameFrameLimit = (cameraState.zoom < 0.15 or unitCount > 3000) and 120 or 30
	local bldgBlockWillRebuild = useUnitpics
		or not gl4Icons._bldgBlock
		or (Spring.GetGameFrame() - (gl4Icons._bldgBlockFrame or 0)) >= bldgBlockGameFrameLimit
	local currentGameFrameKeysort = Spring.GetGameFrame()
	for i = 1, unitCount do
		local uID = pipUnits[i]
		-- Skip crashing/recently-died units.
		-- crashingUnits values: true = actively crashing, number = death frame stamp.
		-- Clear stale death stamps (older than 1 frame) so recycled IDs aren't blocked.
		local crashVal = crashingUnits[uID]
		if crashVal == true then
			-- skip: actively crashing
		elseif crashVal then
			if currentGameFrameKeysort <= crashVal then
				-- skip: died this frame, may still be in pipUnits
			else
				-- Stale death stamp from a previous frame — this is a new unit with a recycled ID.
				crashingUnits[uID] = nil
			end
		else
			-- Fast path for known immobile buildings: skip all classification lookups
			local cachedBldgX = localBuildPosX[uID]
			if cachedBldgX then
				-- On block-cache frames, skip position cache writes (processUnit won't run for buildings)
				if not bldgBlockWillRebuild then
				-- no-op: position not needed this frame
				else
					localCachePosX[uID] = cachedBldgX
					localCachePosZ[uID] = localBuildPosZ[uID]
				end
				-- Sort key is stable (position never changes), already in gl4IconSortKeys
				bCount = bCount + 1
				buildingIDs[bCount] = uID
				bldgHash = bldgHash + uID
			else
				-- At high counts, known mobile units reuse cached position on non-refresh frames.
				-- Fast mobile (aircraft, commanders) refreshes every 3rd frame (round-robin by unitID).
				-- Slow mobile (ground units) refreshes every 6th frame (they barely move).
				-- New units (no cached position) always get a fresh position.
				-- defID/team are already persistent in cache from the unit's first full pass.
				local fastPathHandled = false
				if skipMobilePosRefresh and localCachePosX[uID] then
					local isFast = isFastMobileTbl[uID]
					if isFast == true and uID % 3 ~= posRefreshSlot then
						mCount = mCount + 1
						mobileIDs[mCount] = uID
						fastPathHandled = true
					elseif isFast == false and uID % 6 ~= slowPosRefreshSlot then
						smCount = smCount + 1
						slowMobileIDs[smCount] = uID
						fastPathHandled = true
					end
				end
				if not fastPathHandled then
					local uDefID = unitDefCacheTbl[uID]
					if not uDefID then
						uDefID = spFunc.GetUnitDefID(uID)
						unitDefCacheTbl[uID] = uDefID
					end
					-- Pre-cache team so processUnit never calls GetUnitTeam
					local uTeam = unitTeamCacheTbl[uID]
					if not uTeam then
						uTeam = spFunc.GetUnitTeam(uID)
						unitTeamCacheTbl[uID] = uTeam
					end
					if not isHidden[uDefID] then
						local layer = unitDefLayerTbl[uDefID] or defaultLayer
						local x, _, z = spFunc.GetUnitBasePosition(uID)
						local xPos = x or 0
						local zPos = z or 0
						localCachePosX[uID] = xPos
						localCachePosZ[uID] = zPos
						local sortKey = layer * 100000 + mathFloor(zPos)
						gl4Icons.sortKeys[uID] = sortKey
						-- Separate immobile buildings from mobile units for split sorting
						-- Pseudo-buildings (speed==0, like nano turrets) go to building VBO unless currently transported
						local isImmobile = (cacheIsBuilding[uDefID] and localCantBeTransported[uDefID])
							or (cache.isPseudoBuilding[uDefID] and not miscState.transportedUnits[uID])
						if isImmobile then
							-- Cache building positions (they never move)
							localBuildPosX[uID] = xPos
							localBuildPosZ[uID] = zPos
							bCount = bCount + 1
							buildingIDs[bCount] = uID
							bldgHash = bldgHash + uID -- order-independent hash for set change detection
						else
							-- Classify mobile speed tier: aircraft and commanders are fast, ground is slow
							local isFast = cache.canFly[uDefID] or cache.isCommander[uDefID] or false
							isFastMobileTbl[uID] = isFast
							if isFast then
								mCount = mCount + 1
								mobileIDs[mCount] = uID
							else
								smCount = smCount + 1
								slowMobileIDs[smCount] = uID
							end
						end -- isImmobile
					end -- not hidden
				end -- not fastPathHandled
			end -- not cachedBldgX
		end -- not crashing
	end
	-- Clear stale entries from previous frame
	local prevBLen = gl4Icons._prevBuildingLen
	for i = bCount + 1, prevBLen do
		buildingIDs[i] = nil
	end
	gl4Icons._prevBuildingLen = bCount
	local prevMLen = gl4Icons._prevMobileLen
	for i = mCount + 1, prevMLen do
		mobileIDs[i] = nil
	end
	gl4Icons._prevMobileLen = mCount
	local prevSMLen = gl4Icons._prevSlowMobileLen
	for i = smCount + 1, prevSMLen do
		slowMobileIDs[i] = nil
	end
	gl4Icons._prevSlowMobileLen = smCount
	tracy.ZoneEnd()

	local icT2 = os.clock()

	tracy.ZoneBeginN("W:PIP:Icons:Sort")
	-- Mobile units: sort only when processing (skip on cache-hit frames where result isn't consumed).
	-- Skip sort at high counts — z-ordering is cosmetic and invisible at this density.
	if (not useMobileBlockCache or mobileBlockRebuild) and unitCount <= config.iconSortSkipThreshold then
		table.sort(mobileIDs, gl4IconSortCmp)
	end
	if (not useMobileBlockCache or slowMobileBlockRebuild) and unitCount <= config.iconSortSkipThreshold then
		table.sort(slowMobileIDs, gl4IconSortCmp)
	end

	-- Building sort deferred to the processing slow path (only needed when block cache
	-- is rebuilt). Avoids wasting ~1.9ms on sort during fast-path cache-hit frames.
	local bldgSortedCache = gl4Icons._bldgSortedCache
	tracy.ZoneEnd()

	local icT3 = os.clock()

	-- Intermediate timer variables (set in both paths)
	local icT3b = icT3 -- default: no building processing
	local icT3c = icT3 -- default: no slow mobile processing
	local bldgProcessed = 0
	local mobileProcessed = 0
	local slowMobileProcessed = 0
	local currentGameFrame = Spring.GetGameFrame()
	local bldgUsedElements = 0 -- Total building+ghost elements for building VBO

	-- ========================================================================
	-- Building VBO processing (ghosts + buildings → bldgData)
	-- Building VBO is separate from mobile VBO and uploaded independently.
	-- On frames where building state hasn't changed, skip all building work.
	-- ========================================================================
	tracy.ZoneBeginN("W:PIP:Icons:Buildings")

	-- Building block validation (same logic as before)
	local bldgBlock = gl4Icons._bldgBlock
	local bldgBlockValid = bldgBlock
		and bCount == gl4Icons._bldgBlockBCount
		and bldgHash == gl4Icons._bldgBlockHash
		and checkAllyTeamID == gl4Icons._bldgBlockCheckAlly
		and (currentGameFrame - (gl4Icons._bldgBlockFrame or 0)) < bldgBlockGameFrameLimit
		and not useUnitpics
		and not gl4Icons._bldgBlockBuiltDuringUnitpics

	gl4Icons._bldgRenderFrame = (gl4Icons._bldgRenderFrame or 0) + 1
	if
		not bldgBlockValid
		and bldgBlock
		and bCount > 800
		and checkAllyTeamID == gl4Icons._bldgBlockCheckAlly
		and bCount == gl4Icons._bldgBlockBCount
		and bldgHash == gl4Icons._bldgBlockHash
		and not useUnitpics
		and not gl4Icons._bldgBlockBuiltDuringUnitpics
	then
		bldgBlockValid = true
	end

	-- Check if building VBO can be reused from a previous frame.
	-- Requires: ghost data unchanged + building block still valid + no active/recent overlays.
	local ghostUnchanged = (ghostElementCount == gl4Icons._bldgVboGhostCount)
		and (ghostHash == gl4Icons._bldgVboGhostHash)
	local bldgVboReuse = false
	local bldgOverlayKnown = nil -- overlay result from reuse check (avoids recomputing after processing)
	tracy.ZoneBeginN("W:PIP:Icons:Buildings:OverlayCheck")
	if gl4Icons._bldgVboValid and bldgBlockValid and ghostUnchanged then
		-- Quick check: any building has an active overlay? If so, VBO might be stale.
		local bldgHasOverlay = false
		local bldgIdx = gl4Icons._bldgBlockIdx
		if bldgIdx then
			if selectedSet and not bldgHasOverlay then
				for uID in pairs(bldgIdx) do
					if selectedSet[uID] then
						bldgHasOverlay = true
						break
					end
				end
			end
			if trackedSet and not bldgHasOverlay then
				for uID in pairs(trackedSet) do
					if bldgIdx[uID] then
						bldgHasOverlay = true
						break
					end
				end
			end
			if not bldgHasOverlay then
				for uID in pairs(selfDUnits) do
					if bldgIdx[uID] then
						bldgHasOverlay = true
						break
					end
				end
			end
			if not bldgHasOverlay then
				for uID, flash in pairs(damageFlash) do
					if bldgIdx[uID] and gameTime - flash.time < DAMAGE_FLASH_DURATION then
						bldgHasOverlay = true
						break
					end
				end
			end
		end
		bldgOverlayKnown = bldgHasOverlay -- save for reuse after processing
		if not bldgHasOverlay and not gl4Icons._bldgVboHadOverlay then
			bldgVboReuse = true
			bldgUsedElements = gl4Icons._bldgVboUsedElements
		end
	end
	tracy.ZoneEnd()

	local preProcessEl = usedElements -- = ghostElementCount (building data starts after ghosts)

	if not bldgVboReuse then
		if bldgBlockValid then
			local blockFloats = gl4Icons._bldgBlockN -- total float count
			usedElements = usedElements + gl4Icons._bldgBlockCount

			-- Dynamic overlays on top of cached data
			local bldgIdx = gl4Icons._bldgBlockIdx
			local needOverlay = bldgOverlayKnown -- already computed during reuse check

			if needOverlay then
				-- Overlays active: copy block into bldgData so we can modify colors/flags in-place
				local blockOffset = preProcessEl * instStep
				local j = 1
				while j + 11 <= blockFloats do
					data[blockOffset + j] = bldgBlock[j]
					data[blockOffset + j + 1] = bldgBlock[j + 1]
					data[blockOffset + j + 2] = bldgBlock[j + 2]
					data[blockOffset + j + 3] = bldgBlock[j + 3]
					data[blockOffset + j + 4] = bldgBlock[j + 4]
					data[blockOffset + j + 5] = bldgBlock[j + 5]
					data[blockOffset + j + 6] = bldgBlock[j + 6]
					data[blockOffset + j + 7] = bldgBlock[j + 7]
					data[blockOffset + j + 8] = bldgBlock[j + 8]
					data[blockOffset + j + 9] = bldgBlock[j + 9]
					data[blockOffset + j + 10] = bldgBlock[j + 10]
					data[blockOffset + j + 11] = bldgBlock[j + 11]
					j = j + 12
				end
				while j <= blockFloats do
					data[blockOffset + j] = bldgBlock[j]
					j = j + 1
				end

				-- Selection overlay: selected buildings rendered white
				if selectedSet then
					for uID, idx in pairs(bldgIdx) do
						if selectedSet[uID] then
							local off = (preProcessEl + idx - 1) * instStep
							data[off + 9] = 1
							data[off + 10] = 1
							data[off + 11] = 1
							data[off + 12] = (uID * 0.37) % 6.2832
						end
					end
				end

				-- Damage flash overlay
				for uID, flash in pairs(damageFlash) do
					local idx = bldgIdx[uID]
					if idx then
						local elapsed = gameTime - flash.time
						if elapsed < DAMAGE_FLASH_DURATION then
							local f = flash.intensity * (1 - elapsed / DAMAGE_FLASH_DURATION)
							local off = (preProcessEl + idx - 1) * instStep
							data[off + 9] = data[off + 9] + (1 - data[off + 9]) * f
							data[off + 10] = data[off + 10] + (1 - data[off + 10]) * f
							data[off + 11] = data[off + 11] + (1 - data[off + 11]) * f
							data[off + 12] = (uID * 0.37) % 6.2832 + mathFloor(f * 100) * 7.0
						else
							damageFlash[uID] = nil
						end
					end
				end

				-- Tracking overlay
				if trackedSet then
					for uID, _ in pairs(trackedSet) do
						local idx = bldgIdx[uID]
						if idx then
							local off = (preProcessEl + idx - 1) * instStep
							data[off + 4] = data[off + 4] + 8
						end
					end
				end

				-- SelfD overlay
				for uID in pairs(selfDUnits) do
					local idx = bldgIdx[uID]
					if idx then
						local off = (preProcessEl + idx - 1) * instStep
						data[off + 4] = data[off + 4] + 16
					end
				end
			end -- needOverlay
		else
			-- Slow path: process each building individually, build block cache
			tracy.ZoneBeginN("W:PIP:Icons:Buildings:RebuildBlock")

			-- Deferred building sort: only sort when actually rebuilding the block.
			-- Buildings rarely change so this sort runs infrequently.
			local bldgSetChanged = bCount ~= gl4Icons._lastBldgCount or bldgHash ~= gl4Icons._lastBldgHash
			if bldgSetChanged then
				if unitCount <= config.iconSortSkipThreshold then
					table.sort(buildingIDs, gl4IconSortCmp)
				end
				for i = 1, bCount do
					bldgSortedCache[i] = buildingIDs[i]
				end
				bldgSortedCache[bCount + 1] = nil
				gl4Icons._lastBldgCount = bCount
				gl4Icons._lastBldgHash = bldgHash
			end

			local bldgIdx = gl4Icons._bldgBlockIdx
			if not bldgIdx then
				bldgIdx = {}
				gl4Icons._bldgBlockIdx = bldgIdx
			end
			for k in pairs(bldgIdx) do
				bldgIdx[k] = nil
			end

			local writeCount = 0
			for i = 1, bCount do
				local uID = bldgSortedCache[i]
				if usedElements >= maxInst then
					break
				end
				local prevEl = usedElements
				local remembered
				usedElements, remembered = processUnit(uID, usedElements)
				if usedElements > prevEl then
					writeCount = writeCount + 1
					if not remembered then
						bldgIdx[uID] = writeCount -- 1-based index within block
					end
				end
			end

			-- Cache the building block for future frames
			if not bldgBlock then
				bldgBlock = {}
				gl4Icons._bldgBlock = bldgBlock
			end
			local blockStart = preProcessEl * instStep
			local blockFloats = (usedElements - preProcessEl) * instStep
			for j = 1, blockFloats do
				bldgBlock[j] = data[blockStart + j]
			end
			-- Strip tracked + selfD bits from cached flags, preserving health and bits 0-2
			-- Flags format: healthPct*32 + bitFlags. Clear bits 3-4 (tracked=8, selfD=16)
			for i = 0, writeCount - 1 do
				local j = i * instStep + 4 -- flags position within block (1-based: inst 0 → idx 4)
				local f = bldgBlock[j]
				bldgBlock[j] = f - f % 32 + f % 8 -- keep health*32 + bits 0-2, clear bits 3-4
			end
			-- Strip selection colors from cache: restore team colors for any selected buildings
			-- so the cached block is selection-neutral (selection overlay is applied dynamically)
			if selectedSet then
				for uID, idx in pairs(bldgIdx) do
					if selectedSet[uID] then
						local j = (idx - 1) * instStep
						local uTeam = spFunc.GetUnitTeam(uID)
						if uTeam then
							bldgBlock[j + 9] = teamColorR[uTeam] or 1
							bldgBlock[j + 10] = teamColorG[uTeam] or 1
							bldgBlock[j + 11] = teamColorB[uTeam] or 1
						end
					end
				end
			end
			-- Clear stale entries beyond current block
			local prevBlockN = gl4Icons._bldgBlockN or 0
			for j = blockFloats + 1, prevBlockN do
				bldgBlock[j] = nil
			end

			gl4Icons._bldgBlockN = blockFloats
			gl4Icons._bldgBlockCount = usedElements - preProcessEl
			gl4Icons._bldgBlockBCount = bCount
			gl4Icons._bldgBlockHash = bldgHash
			gl4Icons._bldgBlockCheckAlly = checkAllyTeamID
			gl4Icons._bldgBlockFrame = currentGameFrame
			gl4Icons._bldgBlockRebuildRenderFrame = gl4Icons._bldgRenderFrame
			gl4Icons._bldgBlockBuiltDuringUnitpics = useUnitpics -- block has 0 icons when unitpics active
			tracy.ZoneEnd()
		end -- bldgBlockValid fast/slow path
		icT3b = os.clock()
		bldgProcessed = usedElements - preProcessEl
		bldgUsedElements = usedElements

		-- Track overlay state for next frame's reuse check
		-- Reuse result from reuse-decision check when block wasn't rebuilt (same bldgIdx)
		local bldgHasOverlay
		if bldgOverlayKnown ~= nil then
			bldgHasOverlay = bldgOverlayKnown
		else
			bldgHasOverlay = false
			local bldgIdx = gl4Icons._bldgBlockIdx
			if bldgIdx then
				if selectedSet then
					for uID in pairs(bldgIdx) do
						if selectedSet[uID] then
							bldgHasOverlay = true
							break
						end
					end
				end
				if trackedSet and not bldgHasOverlay then
					for uID in pairs(trackedSet) do
						if bldgIdx[uID] then
							bldgHasOverlay = true
							break
						end
					end
				end
				if not bldgHasOverlay then
					for uID in pairs(selfDUnits) do
						if bldgIdx[uID] then
							bldgHasOverlay = true
							break
						end
					end
				end
				if not bldgHasOverlay then
					for uID, flash in pairs(damageFlash) do
						if bldgIdx[uID] and gameTime - flash.time < DAMAGE_FLASH_DURATION then
							bldgHasOverlay = true
							break
						end
					end
				end
			end
		end
		gl4Icons._bldgVboHadOverlay = bldgHasOverlay

		-- Upload building VBO
		-- When no overlays and block was valid, upload ghost+block segments directly
		-- (skip the block→bldgData copy; bldgBlock goes straight to GPU)
		tracy.ZoneBeginN("W:PIP:Icons:Buildings:Upload")
		if bldgUsedElements > 0 then
			if bldgBlockValid and not bldgHasOverlay then
				-- Two-segment upload: ghosts from bldgData, buildings from bldgBlock
				if ghostElementCount > 0 then
					gl4Icons.bldgVbo:Upload(bldgData, nil, 0, 1, ghostElementCount * instStep)
				end
				local blockFloats = gl4Icons._bldgBlockN or 0
				if blockFloats > 0 then
					gl4Icons.bldgVbo:Upload(bldgBlock, nil, ghostElementCount, 1, blockFloats)
				end
			else
				gl4Icons.bldgVbo:Upload(bldgData, nil, 0, 1, bldgUsedElements * instStep)
			end
		end
		tracy.ZoneEnd()
		gl4Icons._bldgVboValid = true
		gl4Icons._bldgVboUsedElements = bldgUsedElements
		gl4Icons._bldgVboGhostHash = ghostHash
		gl4Icons._bldgVboGhostCount = ghostElementCount
	end -- if not bldgVboReuse
	tracy.ZoneEnd()

	-- ========================================================================
	-- Slow mobile VBO processing (ground units → slowInstanceData)
	-- Ground units move slowly, so this VBO is uploaded less frequently.
	-- Block cache rebuilds every 4th frame vs every 2nd for fast mobile.
	-- ========================================================================
	tracy.ZoneBeginN("W:PIP:Icons:SlowMobile")
	data = gl4Icons.slowInstanceData
	usedElements = 0
	local preSlowMobileEl = 0

	-- Slow mobile VBO reuse: when block cache hit and VBO still valid, skip processing
	local slowMobileVboReuse = false
	if
		useMobileBlockCache
		and not slowMobileBlockRebuild
		and gl4Icons._slowVboValid
		and (gl4Icons._slowMobileBlockCount or 0) == gl4Icons._slowVboUsedElements
	then
		slowMobileVboReuse = true
		usedElements = gl4Icons._slowVboUsedElements
	end

	if not slowMobileVboReuse then
		if useMobileBlockCache and not slowMobileBlockRebuild then
			-- Fast path: copy entire cached slow mobile block
			local slowBlock = gl4Icons._slowMobileBlock
			local blockFloats = gl4Icons._slowMobileBlockN or 0
			local blockOffset = usedElements * instStep
			local j = 1
			while j + 11 <= blockFloats do
				data[blockOffset + j] = slowBlock[j]
				data[blockOffset + j + 1] = slowBlock[j + 1]
				data[blockOffset + j + 2] = slowBlock[j + 2]
				data[blockOffset + j + 3] = slowBlock[j + 3]
				data[blockOffset + j + 4] = slowBlock[j + 4]
				data[blockOffset + j + 5] = slowBlock[j + 5]
				data[blockOffset + j + 6] = slowBlock[j + 6]
				data[blockOffset + j + 7] = slowBlock[j + 7]
				data[blockOffset + j + 8] = slowBlock[j + 8]
				data[blockOffset + j + 9] = slowBlock[j + 9]
				data[blockOffset + j + 10] = slowBlock[j + 10]
				data[blockOffset + j + 11] = slowBlock[j + 11]
				j = j + 12
			end
			while j <= blockFloats do
				data[blockOffset + j] = slowBlock[j]
				j = j + 1
			end
			usedElements = usedElements + (gl4Icons._slowMobileBlockCount or 0)

			-- Dynamic overlays on top of cached slow mobile data
			local slowIdx = gl4Icons._slowMobileBlockIdx
			if slowIdx then
				if selectedSet then
					for uID, idx in pairs(slowIdx) do
						if selectedSet[uID] then
							local off = (preSlowMobileEl + idx - 1) * instStep
							data[off + 9] = 1
							data[off + 10] = 1
							data[off + 11] = 1
							data[off + 12] = (uID * 0.37) % 6.2832
						end
					end
				end
				for uID, flash in pairs(damageFlash) do
					local idx = slowIdx[uID]
					if idx then
						local elapsed = gameTime - flash.time
						if elapsed < DAMAGE_FLASH_DURATION then
							local f = flash.intensity * (1 - elapsed / DAMAGE_FLASH_DURATION)
							local off = (preSlowMobileEl + idx - 1) * instStep
							data[off + 9] = data[off + 9] + (1 - data[off + 9]) * f
							data[off + 10] = data[off + 10] + (1 - data[off + 10]) * f
							data[off + 11] = data[off + 11] + (1 - data[off + 11]) * f
							data[off + 12] = (uID * 0.37) % 6.2832 + mathFloor(f * 100) * 7.0
						else
							damageFlash[uID] = nil
						end
					end
				end
				if trackedSet then
					for uID, _ in pairs(trackedSet) do
						local idx = slowIdx[uID]
						if idx then
							local off = (preSlowMobileEl + idx - 1) * instStep
							data[off + 4] = data[off + 4] + 8
						end
					end
				end
				for uID in pairs(selfDUnits) do
					local idx = slowIdx[uID]
					if idx then
						local off = (preSlowMobileEl + idx - 1) * instStep
						data[off + 4] = data[off + 4] + 16
					end
				end
			end
		else
			-- Full path: process each slow mobile unit individually
			local slowIdx
			if useMobileBlockCache then
				slowIdx = gl4Icons._slowMobileBlockIdx
				if not slowIdx then
					slowIdx = {}
					gl4Icons._slowMobileBlockIdx = slowIdx
				end
				for k in pairs(slowIdx) do
					slowIdx[k] = nil
				end
			end

			local writeCount = 0
			for i = 1, smCount do
				local uID = slowMobileIDs[i]
				if usedElements >= maxInst then
					break
				end
				local prevEl = usedElements
				usedElements = processUnit(uID, usedElements)
				if useMobileBlockCache and usedElements > prevEl then
					writeCount = writeCount + 1
					slowIdx[uID] = writeCount
				end
			end

			-- Cache the slow mobile block for future frames
			if useMobileBlockCache then
				local slowBlock = gl4Icons._slowMobileBlock
				if not slowBlock then
					slowBlock = {}
					gl4Icons._slowMobileBlock = slowBlock
				end
				local blockStart = preSlowMobileEl * instStep
				local blockFloats = (usedElements - preSlowMobileEl) * instStep
				for j = 1, blockFloats do
					slowBlock[j] = data[blockStart + j]
				end
				for i = 0, writeCount - 1 do
					local j = i * instStep + 4
					local f = slowBlock[j]
					slowBlock[j] = f - f % 32 + f % 8
				end
				if selectedSet then
					for uID, idx in pairs(slowIdx) do
						if selectedSet[uID] then
							local j = (idx - 1) * instStep
							local uTeam = spFunc.GetUnitTeam(uID)
							if uTeam then
								slowBlock[j + 9] = teamColorR[uTeam] or 1
								slowBlock[j + 10] = teamColorG[uTeam] or 1
								slowBlock[j + 11] = teamColorB[uTeam] or 1
							end
						end
					end
				end
				local prevBlockN = gl4Icons._slowMobileBlockN or 0
				for j = blockFloats + 1, prevBlockN do
					slowBlock[j] = nil
				end
				gl4Icons._slowMobileBlockN = blockFloats
				gl4Icons._slowMobileBlockCount = usedElements - preSlowMobileEl
				gl4Icons._slowMobileBlockCheckAlly = checkAllyTeamID
			end
		end

		slowMobileProcessed = usedElements - preSlowMobileEl

		-- Upload slow mobile VBO
		if not slowMobileVboReuse and usedElements > 0 then
			gl4Icons.slowVbo:Upload(data, nil, 0, 1, usedElements * instStep)
			gl4Icons._slowVboValid = true
			gl4Icons._slowVboUsedElements = usedElements
		end
	end -- if not slowMobileVboReuse

	local slowMobileUsedElements = usedElements
	icT3c = os.clock()
	tracy.ZoneEnd()

	-- ========================================================================
	-- Fast mobile VBO processing (aircraft/commander units → instanceData)
	-- ========================================================================
	tracy.ZoneBeginN("W:PIP:Icons:FastMobile")
	-- Switch data target to mobile instance array (offset 0)
	data = gl4Icons.instanceData
	usedElements = 0
	local preMobileEl = 0

	-- Mobile VBO reuse: when mobile block cache hit and VBO still valid, skip processing
	local mobileVboReuse = false
	if
		useMobileBlockCache
		and not mobileBlockRebuild
		and gl4Icons._vboValid
		and (gl4Icons._mobileBlockCount or 0) == gl4Icons._vboUsedElements
	then
		mobileVboReuse = true
		usedElements = gl4Icons._vboUsedElements
	end

	if not mobileVboReuse then
		if useMobileBlockCache and not mobileBlockRebuild then
			-- Fast path: copy entire cached mobile block (saves all processUnit calls)
			local mobileBlock = gl4Icons._mobileBlock
			local blockFloats = gl4Icons._mobileBlockN or 0
			local blockOffset = usedElements * instStep
			-- Unrolled copy: 12 floats per mobile instance
			local j = 1
			while j + 11 <= blockFloats do
				data[blockOffset + j] = mobileBlock[j]
				data[blockOffset + j + 1] = mobileBlock[j + 1]
				data[blockOffset + j + 2] = mobileBlock[j + 2]
				data[blockOffset + j + 3] = mobileBlock[j + 3]
				data[blockOffset + j + 4] = mobileBlock[j + 4]
				data[blockOffset + j + 5] = mobileBlock[j + 5]
				data[blockOffset + j + 6] = mobileBlock[j + 6]
				data[blockOffset + j + 7] = mobileBlock[j + 7]
				data[blockOffset + j + 8] = mobileBlock[j + 8]
				data[blockOffset + j + 9] = mobileBlock[j + 9]
				data[blockOffset + j + 10] = mobileBlock[j + 10]
				data[blockOffset + j + 11] = mobileBlock[j + 11]
				j = j + 12
			end
			while j <= blockFloats do
				data[blockOffset + j] = mobileBlock[j]
				j = j + 1
			end
			usedElements = usedElements + (gl4Icons._mobileBlockCount or 0)

			-- Dynamic overlays on top of cached mobile data
			local mobileIdx = gl4Icons._mobileBlockIdx
			if mobileIdx then
				-- Selection overlay: selected mobile units rendered white
				-- Iterate mobileIdx (visible units) instead of selectedSet (all selected units)
				if selectedSet then
					for uID, idx in pairs(mobileIdx) do
						if selectedSet[uID] then
							local off = (preMobileEl + idx - 1) * instStep
							data[off + 9] = 1
							data[off + 10] = 1
							data[off + 11] = 1
							data[off + 12] = (uID * 0.37) % 6.2832
						end
					end
				end
				-- Damage flash overlay
				for uID, flash in pairs(damageFlash) do
					local idx = mobileIdx[uID]
					if idx then
						local elapsed = gameTime - flash.time
						if elapsed < DAMAGE_FLASH_DURATION then
							local f = flash.intensity * (1 - elapsed / DAMAGE_FLASH_DURATION)
							local off = (preMobileEl + idx - 1) * instStep
							data[off + 9] = data[off + 9] + (1 - data[off + 9]) * f
							data[off + 10] = data[off + 10] + (1 - data[off + 10]) * f
							data[off + 11] = data[off + 11] + (1 - data[off + 11]) * f
							data[off + 12] = (uID * 0.37) % 6.2832 + mathFloor(f * 100) * 7.0
						else
							damageFlash[uID] = nil
						end
					end
				end
				-- Tracking overlay
				if trackedSet then
					for uID, _ in pairs(trackedSet) do
						local idx = mobileIdx[uID]
						if idx then
							local off = (preMobileEl + idx - 1) * instStep
							data[off + 4] = data[off + 4] + 8
						end
					end
				end
				-- SelfD overlay
				for uID in pairs(selfDUnits) do
					local idx = mobileIdx[uID]
					if idx then
						local off = (preMobileEl + idx - 1) * instStep
						data[off + 4] = data[off + 4] + 16
					end
				end
			end
		else
			-- Full path: process each mobile unit individually
			local mobileIdx
			if useMobileBlockCache then
				mobileIdx = gl4Icons._mobileBlockIdx
				if not mobileIdx then
					mobileIdx = {}
					gl4Icons._mobileBlockIdx = mobileIdx
				end
				for k in pairs(mobileIdx) do
					mobileIdx[k] = nil
				end
			end

			local writeCount = 0
			for i = 1, mCount do
				local uID = mobileIDs[i]
				if usedElements >= maxInst then
					break
				end
				local prevEl = usedElements
				usedElements = processUnit(uID, usedElements)
				if useMobileBlockCache and usedElements > prevEl then
					writeCount = writeCount + 1
					mobileIdx[uID] = writeCount
				end
			end

			-- Cache the mobile block for future frames
			if useMobileBlockCache then
				local mobileBlock = gl4Icons._mobileBlock
				if not mobileBlock then
					mobileBlock = {}
					gl4Icons._mobileBlock = mobileBlock
				end
				local blockStart = preMobileEl * instStep
				local blockFloats = (usedElements - preMobileEl) * instStep
				for j = 1, blockFloats do
					mobileBlock[j] = data[blockStart + j]
				end
				-- Strip tracked + selfD bits from cached flags (same as building block)
				for i = 0, writeCount - 1 do
					local j = i * instStep + 4
					local f = mobileBlock[j]
					mobileBlock[j] = f - f % 32 + f % 8
				end
				-- Strip selection colors from cache (same as building block)
				if selectedSet then
					for uID, idx in pairs(mobileIdx) do
						if selectedSet[uID] then
							local j = (idx - 1) * instStep
							local uTeam = spFunc.GetUnitTeam(uID)
							if uTeam then
								mobileBlock[j + 9] = teamColorR[uTeam] or 1
								mobileBlock[j + 10] = teamColorG[uTeam] or 1
								mobileBlock[j + 11] = teamColorB[uTeam] or 1
							end
						end
					end
				end
				-- Clear stale entries
				local prevBlockN = gl4Icons._mobileBlockN or 0
				for j = blockFloats + 1, prevBlockN do
					mobileBlock[j] = nil
				end
				gl4Icons._mobileBlockN = blockFloats
				gl4Icons._mobileBlockCount = usedElements - preMobileEl
				gl4Icons._mobileBlockCheckAlly = checkAllyTeamID
			end
		end

		mobileProcessed = usedElements - preMobileEl

		-- Upload mobile VBO
		if not mobileVboReuse and usedElements > 0 then
			gl4Icons.vbo:Upload(data, nil, 0, 1, usedElements * instStep)
			gl4Icons._vboValid = true
			gl4Icons._vboUsedElements = usedElements
		end
	end -- if not mobileVboReuse

	local mobileUsedElements = usedElements

	local icT4 = os.clock()
	tracy.ZoneEnd()

	-- Skip draw if no icons and no unitpics
	if bldgUsedElements == 0 and mobileUsedElements == 0 and slowMobileUsedElements == 0 and unitpicCount == 0 then
		perfTimers.icGhost = perfTimers.icGhost + PERF_SMOOTH * ((icT1 - icT0) - perfTimers.icGhost)
		perfTimers.icKeysort = perfTimers.icKeysort + PERF_SMOOTH * ((icT2 - icT1) - perfTimers.icKeysort)
		perfTimers.icSort = perfTimers.icSort + PERF_SMOOTH * ((icT3 - icT2) - perfTimers.icSort)
		perfTimers.icProcess = perfTimers.icProcess + PERF_SMOOTH * ((icT4 - icT3) - perfTimers.icProcess)
		perfTimers.icProcBldg = perfTimers.icProcBldg + PERF_SMOOTH * ((icT3b - icT3) - perfTimers.icProcBldg)
		perfTimers.icProcSlowMobile = perfTimers.icProcSlowMobile
			+ PERF_SMOOTH * ((icT3c - icT3b) - perfTimers.icProcSlowMobile)
		perfTimers.icProcMobile = perfTimers.icProcMobile + PERF_SMOOTH * ((icT4 - icT3c) - perfTimers.icProcMobile)
		perfTimers.icProcBldgN = bldgProcessed
		perfTimers.icProcMobileN = mobileProcessed
		perfTimers.icProcSlowMobileN = slowMobileProcessed
		tracy.ZoneEnd()
		return iconRadiusZoomDistMult
	end

	-- Draw GL4 icons: buildings → slow mobile → fast mobile (layers bottom to top)
	if bldgUsedElements > 0 or slowMobileUsedElements > 0 or mobileUsedElements > 0 then
		tracy.ZoneBeginN("W:PIP:Icons:UploadDraw")
		local icT4b = os.clock()

		-- Set up GL state for icon drawing
		gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)

		-- Activate shader and set uniforms
		gl.UseShader(gl4Icons.shader)
		local ul = gl4Icons.uniformLocs
		gl.UniformFloat(ul.wtp_scale, wtp.scaleX, wtp.scaleZ)
		gl.UniformFloat(ul.wtp_offset, wtp.offsetX, wtp.offsetZ)

		-- FBO dimensions for NDC conversion
		local fboW = render.dim.r - render.dim.l
		local fboH = render.dim.t - render.dim.b
		gl.UniformFloat(ul.ndcScale, 2.0 / fboW, 2.0 / fboH)

		-- Map rotation
		local rot = render.minimapRotation or 0
		gl.UniformFloat(ul.rotSC, math.sin(rot), math.cos(rot))
		gl.UniformFloat(ul.rotCenter, fboW * 0.5, fboH * 0.5)

		-- Icon size and time
		local iconSizeCap = unitBaseSize
			* (mapInfo.mapSizeX * mapInfo.mapSizeZ / 40000) ^ 0.25
			* math.sqrt(0.95)
			* resScale
		gl.UniformFloat(ul.iconBaseSize, math.min(iconRadiusZoomDistMult, iconSizeCap))
		gl.UniformFloat(ul.gameTime, gameTime)
		gl.UniformFloat(ul.wallClockTime, wallClockTime)
		gl.UniformFloat(ul.healthDarkenMax, config.healthDarkenMax)

		-- Bind atlas texture
		glFunc.Texture(0, gl4Icons.atlas)

		-- Draw buildings first (outline + normal), then slow mobile, then fast mobile on top.
		-- Grouping per-VBO ensures mobile outlines are never hidden by building normals.
		local hasSelfD = next(selfDUnits) ~= nil
		local hasOutlines = trackedSet or hasSelfD

		-- Buildings (bottom layer)
		if bldgUsedElements > 0 then
			if hasOutlines then
				gl.UniformFloat(ul.outlinePass, 1.0)
				if gl4Icons.shaderUsesGS then
					gl4Icons.bldgVao:DrawArrays(GL.POINTS, bldgUsedElements)
				else
					gl4Icons.bldgVao:DrawArrays(GL.TRIANGLE_STRIP, 4, 0, bldgUsedElements)
				end
			end
			gl.UniformFloat(ul.outlinePass, 0.0)
			if gl4Icons.shaderUsesGS then
				gl4Icons.bldgVao:DrawArrays(GL.POINTS, bldgUsedElements)
			else
				gl4Icons.bldgVao:DrawArrays(GL.TRIANGLE_STRIP, 4, 0, bldgUsedElements)
			end
		end

		-- Slow mobile (ground units, above buildings)
		if slowMobileUsedElements > 0 then
			if hasOutlines then
				gl.UniformFloat(ul.outlinePass, 1.0)
				if gl4Icons.shaderUsesGS then
					gl4Icons.slowVao:DrawArrays(GL.POINTS, slowMobileUsedElements)
				else
					gl4Icons.slowVao:DrawArrays(GL.TRIANGLE_STRIP, 4, 0, slowMobileUsedElements)
				end
			end
			gl.UniformFloat(ul.outlinePass, 0.0)
			if gl4Icons.shaderUsesGS then
				gl4Icons.slowVao:DrawArrays(GL.POINTS, slowMobileUsedElements)
			else
				gl4Icons.slowVao:DrawArrays(GL.TRIANGLE_STRIP, 4, 0, slowMobileUsedElements)
			end
		end

		-- Fast mobile (aircraft, commanders — always on top)
		if mobileUsedElements > 0 then
			if hasOutlines then
				gl.UniformFloat(ul.outlinePass, 1.0)
				if gl4Icons.shaderUsesGS then
					gl4Icons.vao:DrawArrays(GL.POINTS, mobileUsedElements)
				else
					gl4Icons.vao:DrawArrays(GL.TRIANGLE_STRIP, 4, 0, mobileUsedElements)
				end
			end
			gl.UniformFloat(ul.outlinePass, 0.0)
			if gl4Icons.shaderUsesGS then
				gl4Icons.vao:DrawArrays(GL.POINTS, mobileUsedElements)
			else
				gl4Icons.vao:DrawArrays(GL.TRIANGLE_STRIP, 4, 0, mobileUsedElements)
			end
		end

		glFunc.Texture(0, false)

		gl.UseShader(0)
		if not useUnitpics then
			gl4Icons.DrawUnfinished(math.min(iconRadiusZoomDistMult, iconSizeCap), checkAllyTeamID)
		end

		perfTimers.icUpload = perfTimers.icUpload + PERF_SMOOTH * ((icT4b - icT4) - perfTimers.icUpload)
		perfTimers.icDraw = perfTimers.icDraw + PERF_SMOOTH * ((os.clock() - icT4b) - perfTimers.icDraw)
		tracy.ZoneEnd()
	end

	local icT5 = os.clock()

	-- Draw unitpics overlay when zoomed in close (rendered on top of GL4 icons)
	if useUnitpics and unitpicCount > 0 then
		gl4Icons.DrawUnitpicEntries(unitpicCount, iconRadiusZoomDistMult)
	end
	if unitpicWarmCandidate then
		local _, warmMissing = gl4Icons.FlushUnitpicWarmQueue(cache.unitPic)
		if warmMissing > 0 then
			pipR2T.unitsNeedsUpdate = true
		end
	end

	-- Draw start unit icon before game starts (when commander is not yet placed)
	if not gameHasStarted and not isMinimapMode and miscState.startX and miscState.startX >= 0 then
		local myTeamID = Spring.GetLocalTeamID()
		local startDefID = Spring.GetTeamRulesParam(myTeamID, "startUnit")
		if startDefID and cacheUnitIcon[startDefID] then
			local iconData = cacheUnitIcon[startDefID]
			local iconSize = iconRadiusZoomDistMult * iconData.size
			local cx, cy = WorldToPipCoords(miscState.startX, miscState.startZ)
			local teamColor = localTeamColors[myTeamID] or { 1, 1, 1 }
			local texInset = 0.07

			gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
			glFunc.Texture(iconData.bitmap)
			glFunc.BeginEnd(glConst.QUADS, function()
				glFunc.Color(teamColor[1], teamColor[2], teamColor[3], 1)
				glFunc.TexCoord(texInset, 1 - texInset)
				glFunc.Vertex(cx - iconSize, cy - iconSize)
				glFunc.TexCoord(1 - texInset, 1 - texInset)
				glFunc.Vertex(cx + iconSize, cy - iconSize)
				glFunc.TexCoord(1 - texInset, texInset)
				glFunc.Vertex(cx + iconSize, cy + iconSize)
				glFunc.TexCoord(texInset, texInset)
				glFunc.Vertex(cx - iconSize, cy + iconSize)
			end)
			glFunc.Texture(false)
		end
	end

	local icT6 = os.clock()
	perfTimers.icGhost = perfTimers.icGhost + PERF_SMOOTH * ((icT1 - icT0) - perfTimers.icGhost)
	perfTimers.icKeysort = perfTimers.icKeysort + PERF_SMOOTH * ((icT2 - icT1) - perfTimers.icKeysort)
	perfTimers.icSort = perfTimers.icSort + PERF_SMOOTH * ((icT3 - icT2) - perfTimers.icSort)
	perfTimers.icProcess = perfTimers.icProcess + PERF_SMOOTH * ((icT4 - icT3) - perfTimers.icProcess)
	perfTimers.icProcBldg = perfTimers.icProcBldg + PERF_SMOOTH * ((icT3b - icT3) - perfTimers.icProcBldg)
	perfTimers.icProcSlowMobile = perfTimers.icProcSlowMobile
		+ PERF_SMOOTH * ((icT3c - icT3b) - perfTimers.icProcSlowMobile)
	perfTimers.icProcMobile = perfTimers.icProcMobile + PERF_SMOOTH * ((icT4 - icT3c) - perfTimers.icProcMobile)
	perfTimers.icProcBldgN = bldgProcessed
	perfTimers.icProcMobileN = mobileProcessed
	perfTimers.icProcSlowMobileN = slowMobileProcessed
	perfTimers.icUploadDraw = perfTimers.icUploadDraw + PERF_SMOOTH * ((icT5 - icT4) - perfTimers.icUploadDraw)
	perfTimers.icUnitpics = perfTimers.icUnitpics + PERF_SMOOTH * ((icT6 - icT5) - perfTimers.icUnitpics)
	perfTimers.icVboReuse = perfTimers.icVboReuse
		+ PERF_SMOOTH * ((mobileVboReuse and slowMobileVboReuse and 1 or 0) - perfTimers.icVboReuse)

	tracy.ZoneEnd()
	return iconRadiusZoomDistMult
end

-- Icon shapes on top of the icons already drawn. Like those they stay upright on a rotated minimap:
-- between BeginShapes and EndShapes the surrounding rotation is undone and the positions turn instead.
gl4Icons.shapes = {}
function gl4Icons.BeginShapes(radius)
	local shapes = gl4Icons.shapes
	local rotation = render.minimapRotation or 0
	shapes.radius = radius
	shapes.rotated = rotation ~= 0
	if shapes.rotated then
		local cx = render.dim.l + (render.dim.r - render.dim.l) / 2
		local cy = render.dim.b + (render.dim.t - render.dim.b) / 2
		shapes.cx, shapes.cy = cx, cy
		shapes.sin, shapes.cos = math.sin(rotation), math.cos(rotation)
		glFunc.PushMatrix()
		glFunc.Translate(cx, cy, 0)
		glFunc.Rotate(-rotation * 180 / math.pi, 0, 0, 1)
		glFunc.Translate(-cx, -cy, 0)
	end
	glFunc.Texture("$icons")
end

-- `from`: leaves out this share of the icon, from the bottom up
function gl4Icons.DrawShape(x, z, unitDefID, from)
	local shapes = gl4Icons.shapes
	local px, py = WorldToPipCoords(x, z)
	if shapes.rotated then
		local dx, dy = px - shapes.cx, py - shapes.cy
		px = shapes.cx + dx * shapes.cos - dy * shapes.sin
		py = shapes.cy + dx * shapes.sin + dy * shapes.cos
	end
	local uv = gl4Icons.atlasUVs[unitDefID] or gl4Icons.defaultUV
	local icon = cache.unitIcon[unitDefID]
	local half = shapes.radius * (icon and icon.size or 1)
	glFunc.TexRect(
		px - half,
		py - half + 2 * half * from,
		px + half,
		py + half,
		uv[1],
		uv[2] + (uv[4] - uv[2]) * from,
		uv[3],
		uv[4]
	)
end

function gl4Icons.EndShapes()
	glFunc.Texture(false)
	if gl4Icons.shapes.rotated then
		glFunc.PopMatrix()
	end
end

-- Units under construction: the part that isn't built yet is darkened, so the icon fills up with colour.
-- `radius` as the icons were drawn with, `viewAllyTeam` as the icons were filtered by.
function gl4Icons.DrawUnfinished(radius, viewAllyTeam)
	if config.unfinishedDarken <= 0 or not gl4Icons.defaultUV then
		return
	end
	local unfinished = miscState.unfinishedUnits
	-- unit events only tell about what this view can see: another view starts over
	local _, fullview = Spring.GetSpectatingState()
	local view = fullview and -1 or Spring.GetLocalAllyTeamID()
	if miscState.unfinishedView ~= view then
		miscState.unfinishedView = view
		for _, unitID in ipairs(Spring.GetAllUnits()) do
			if Spring.GetUnitIsBeingBuilt(unitID) then
				unfinished[unitID] = spFunc.GetUnitDefID(unitID)
			end
		end
	end
	if not next(unfinished) then
		return
	end

	gl.BlendFuncSeparate(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA, GL.ONE, GL.ONE_MINUS_SRC_ALPHA)
	glFunc.Color(0, 0, 0, config.unfinishedDarken)
	gl4Icons.BeginShapes(radius)
	local world = render.world
	for unitID, unitDefID in pairs(unfinished) do
		local beingBuilt, progress = Spring.GetUnitIsBeingBuilt(unitID)
		if not beingBuilt then
			unfinished[unitID] = nil -- finished, gone, or out of sight (UnitEnteredLos brings that one back)
		elseif not cache.isHidden[unitDefID] then
			local x, _, z = Spring.GetUnitViewPosition(unitID, true)
			if x and x >= world.l and x <= world.r and z >= world.t and z <= world.b then
				local losBits = viewAllyTeam and spFunc.GetUnitLosState(unitID, viewAllyTeam, true) or 1
				if losBits % 2 >= 1 then -- in sight of the team we look through
					gl4Icons.DrawShape(x, z, unitDefID, progress)
				end
			end
		end
	end
	gl4Icons.EndShapes()
	glFunc.Color(1, 1, 1, 1)
	gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
end

-- A unit's shape, between BeginShapes and EndShapes, when it is in the view and `viewAllyTeam` sees it.
-- `onRadar`: also when that has it on radar only. Returns whether it was drawn.
function gl4Icons.DrawUnitShape(unitID, viewAllyTeam, onRadar)
	local x, _, z = Spring.GetUnitViewPosition(unitID, true)
	local world = render.world
	if not x or x < world.l or x > world.r or z < world.t or z > world.b then
		return false
	end
	if viewAllyTeam then
		-- bit 1: in sight, bit 2: on radar
		local losBits = spFunc.GetUnitLosState(unitID, viewAllyTeam, true) or 0
		if losBits % (onRadar and 4 or 2) < 1 then
			return false
		end
	end
	local unitDefID = spFunc.GetUnitDefID(unitID)
	if cache.isHidden[unitDefID] then
		return false
	end
	gl4Icons.DrawShape(x, z, unitDefID, 0)
	return true
end

-- Outlines of the tracked and the self-destructing units: larger shapes the icons are then drawn over.
-- `onRadar`: the positions Lua gets for radar contacts are where the engine draws them.
function gl4Icons.DrawStatusOutlines(radius, viewAllyTeam, trackingSet, onRadar)
	local hasSelfD = next(selfDUnits) ~= nil
	if not (trackingSet or hasSelfD) or not gl4Icons.defaultUV then
		return
	end
	if trackingSet then
		glFunc.Color(1, 1, 1, 1)
		gl4Icons.BeginShapes(radius * 1.25)
		-- the icons have a black border, which multiplying with white leaves black: add the white instead
		gl.TexEnv(GL.TEXTURE_ENV, GL.TEXTURE_ENV_MODE, 0x0104) -- GL_ADD, not in the GL table
		for unitID in pairs(trackingSet) do
			if not selfDUnits[unitID] then
				gl4Icons.DrawUnitShape(unitID, viewAllyTeam, onRadar)
			end
		end
		gl.TexEnv(GL.TEXTURE_ENV, GL.TEXTURE_ENV_MODE, GL.MODULATE)
		gl4Icons.EndShapes()
	end
	if hasSelfD then
		glFunc.Color(1, 0.3, 0, 0.6 + 0.2 * math.sin(wallClockTime * 18.85))
		gl4Icons.BeginShapes(radius * 1.12)
		for unitID in pairs(selfDUnits) do
			gl4Icons.DrawUnitShape(unitID, viewAllyTeam)
		end
		gl4Icons.EndShapes()
	end
	glFunc.Color(1, 1, 1, 1)
end

-- On top of the icons: self-destructing units pulse red, units of a leaderless ally (to be taken) blink darker.
function gl4Icons.DrawStatusTints(radius, viewAllyTeam)
	if not gl4Icons.defaultUV then
		return
	end
	if next(selfDUnits) then
		glFunc.Color(1, 0.25, 0, 0.7 * (0.55 + 0.45 * math.sin(wallClockTime * 18.85)))
		gl4Icons.BeginShapes(radius)
		for unitID in pairs(selfDUnits) do
			if gl4Icons.DrawUnitShape(unitID, viewAllyTeam) then
				gl4Icons.statusBlinks = true
			end
		end
		gl4Icons.EndShapes()
		glFunc.Color(1, 1, 1, 1)
	end
	if not viewAllyTeam then
		return
	end
	local takeableTeams = gl4Icons.GetTakeableTeams()
	local hasTakeable = false
	for teamID in pairs(takeableTeams) do
		if teamAllyTeamCache[teamID] == viewAllyTeam and (Spring.GetTeamUnitCount(teamID) or 0) > 0 then
			hasTakeable = true
			break
		end
	end
	if not hasTakeable then
		return
	end
	local dark = math.sin(wallClockTime * 9.42) < 0
	local begun = false
	local pipUnits = miscState.pipUnits
	local unitTeams = gl4Icons.unitTeamCache
	for i = 1, #pipUnits do
		local unitID = pipUnits[i]
		local teamID = unitTeams[unitID]
		if not teamID then
			teamID = spFunc.GetUnitTeam(unitID)
			unitTeams[unitID] = teamID
		end
		if teamID and takeableTeams[teamID] and teamAllyTeamCache[teamID] == viewAllyTeam then
			gl4Icons.statusBlinks = true
			if not dark then
				break
			end
			if not begun then
				begun = true
				glFunc.Color(0, 0, 0, 0.7)
				gl4Icons.BeginShapes(radius)
			end
			gl4Icons.DrawUnitShape(unitID)
		end
	end
	if begun then
		gl4Icons.EndShapes()
		glFunc.Color(1, 1, 1, 1)
	end
end

-- Hits flash the icons toward white, as the GL4 path does per instance (the engine draws no flash).
-- `radius` and `viewAllyTeam` as the icons were drawn with.
function gl4Icons.DrawDamageFlash(radius, viewAllyTeam)
	if not next(damageFlash) or not gl4Icons.defaultUV then
		return
	end
	local world = render.world
	local begun = false
	for unitID, flash in pairs(damageFlash) do
		local f = flash.intensity * (1 - (gameTime - flash.time) / DAMAGE_FLASH_DURATION)
		if f <= 0 then
			damageFlash[unitID] = nil
		else
			local x, _, z = Spring.GetUnitViewPosition(unitID, true)
			local unitDefID = x and (gl4Icons.unitDefCache[unitID] or spFunc.GetUnitDefID(unitID))
			if
				unitDefID
				and not cache.isHidden[unitDefID]
				and x >= world.l
				and x <= world.r
				and z >= world.t
				and z <= world.b
				and (not viewAllyTeam or spFunc.GetUnitLosState(unitID, viewAllyTeam, true) % 2 >= 1)
			then
				if not begun then
					begun = true
					gl.BlendFuncSeparate(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA, GL.ONE, GL.ONE_MINUS_SRC_ALPHA)
					gl4Icons.BeginShapes(radius)
				end
				glFunc.Color(1, 1, 1, f)
				gl4Icons.DrawShape(x, z, unitDefID, 0)
			end
		end
	end
	if begun then
		gl4Icons.EndShapes()
		glFunc.Color(1, 1, 1, 1)
	end
end

-- Engine-side icon rendering (gl.DrawMiniMapIcons, Recoil 2026.08+): one engine call
-- draws the same icon set as the engine minimap (team colors, radar dots, LOS rules,
-- ghost dimming, radar wobble, drawOrder sorting) for the current world rect, replacing
-- the whole GL4 gather/sort/upload pipeline. Unit iteration and LOS filtering happen
-- engine-side, so the cost no longer scales with per-unit Lua work.
-- (fields on gl4Icons, not file locals: the main chunk is at Lua's 200-local limit)
gl4Icons.engineIconsAvailable = (gl.DrawMiniMapIcons ~= nil)

function gl4Icons.DrawEngineIcons(checkAllyTeamID, isFullview, myAllyTeam, trackedSelectedSet, trackingSet)
	tracy.ZoneBeginN("W:PIP:EngineIcons")

	-- unitpics only run through the GL4 path; make sure the mode is off
	gl4Icons.DeactivateUnitpics()

	-- identical sizing to GL4DrawIcons (in pip pixels), converted to elmos at the end
	local resScale = render.contentScale or 1
	local unitBaseSize = gl4Icons.GetIconBaseSize()
	local iconRadiusZoomDistMult = unitBaseSize
		* (mapInfo.mapSizeX * mapInfo.mapSizeZ / 40000) ^ 0.25
		* math.sqrt(cameraState.zoom)
		* resScale
	local resBoost = 1.0 + 0.18 * math.min(math.max((render.vsy - 1080) / (2880 - 1080), 0), 1)
	iconRadiusZoomDistMult = iconRadiusZoomDistMult * resBoost
	if config.iconDensityScaling then
		local unitFraction = math.min(#miscState.pipUnits / config.iconDensityMaxUnits, 1.0)
		local densityScale = 1.0 - (1.0 - config.iconDensityMinScale) * unitFraction
		local zoomFade = 1.0
			- math.min(
				math.max(
					(cameraState.zoom - config.iconDensityZoomFadeStart)
						/ (config.iconDensityZoomFadeEnd - config.iconDensityZoomFadeStart),
					0
				),
				1
			)
		iconRadiusZoomDistMult = iconRadiusZoomDistMult * (1.0 - (1.0 - densityScale) * zoomFade)
	end

	-- pip pixels per elmo inside the R2T = zoom * contentScale, so this keeps icons the
	-- same on-screen size as the GL4 path at every zoom level
	local iconSizeElmos = iconRadiusZoomDistMult / (cameraState.zoom * resScale)

	gl.DepthTest(false)
	-- color blends normally, alpha accumulates for the premultiplied composite blit
	gl.BlendFuncSeparate(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA, GL.ONE, GL.ONE_MINUS_SRC_ALPHA)

	gl4Icons.DrawStatusOutlines(iconRadiusZoomDistMult, checkAllyTeamID, trackingSet, not isFullview)

	-- map the engine's rect->[0,1] output onto pip coords through the same world-to-pip
	-- transform every other layer uses (wtp covers the 90/270 rotation dimension swaps)
	local worldL, worldT, worldR, worldB = render.world.l, render.world.t, render.world.r, render.world.b
	glFunc.PushMatrix()
	glFunc.Translate(worldL * wtp.scaleX + wtp.offsetX, worldT * wtp.scaleZ + wtp.offsetZ, 0)
	glFunc.Scale((worldR - worldL) * wtp.scaleX, (worldB - worldT) * wtp.scaleZ, 1)

	-- the engine only knows the LOCAL player's selection; when showing another player's
	-- perspective suppress its selection whitening and overlay theirs below instead
	local tracking = interactionState.trackingPlayerID ~= nil
	local highlightSelected = not tracking

	-- the minimap rotation is applied by the surrounding matrix; passing it lets the engine
	-- turn each icon back so it stays upright (engines before that argument ignore it)
	local rotation = render.minimapRotation or 0

	-- other perspectives (tracked player / LOS view) are only permitted with a full-read
	-- handle (fullview spectating); otherwise render our own view
	if checkAllyTeamID and (isFullview or checkAllyTeamID == myAllyTeam) then
		gl.DrawMiniMapIcons(
			worldL,
			worldT,
			worldR,
			worldB,
			iconSizeElmos,
			checkAllyTeamID,
			false,
			highlightSelected,
			rotation
		)
	else
		gl.DrawMiniMapIcons(worldL, worldT, worldR, worldB, iconSizeElmos, nil, nil, highlightSelected, rotation)
	end

	glFunc.PopMatrix()

	-- overlay: tracked player's selected units as white icons on top
	if tracking and trackedSelectedSet and gl4Icons.defaultUV then
		glFunc.Color(1, 1, 1, 1)
		gl4Icons.BeginShapes(iconRadiusZoomDistMult)
		for uID in pairs(trackedSelectedSet) do
			local ux, _, uz = Spring.GetUnitViewPosition(uID, true) -- where the engine draws the icon
			if ux and ux >= worldL and ux <= worldR and uz >= worldT and uz <= worldB then
				gl4Icons.DrawShape(ux, uz, gl4Icons.unitDefCache[uID] or spFunc.GetUnitDefID(uID), 0)
			end
		end
		gl4Icons.EndShapes()
	end
	gl4Icons.DrawStatusTints(iconRadiusZoomDistMult, checkAllyTeamID)
	gl4Icons.DrawDamageFlash(iconRadiusZoomDistMult, checkAllyTeamID)
	gl4Icons.DrawUnfinished(iconRadiusZoomDistMult, checkAllyTeamID)
	gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)

	tracy.ZoneEnd()
	return iconRadiusZoomDistMult
end

----------------------------------------------------------------------------------------------------
-- History (rewind): recorder hooks, playback rendering and the bottom timeline.
-- The log itself lives in luaui/Include/pip_history.lua; one store is shared by all PIP instances
-- through WG.pipHistoryStore. (fields on miscState.hist, not file locals: the main chunk is at
-- Lua's 200-local limit)
----------------------------------------------------------------------------------------------------

-- Lehmer generator: playback effects re-roll identically when a frame is scrubbed again
function miscState.hist.Rand(seed)
	seed = (math.floor(seed) % 65536) + 1
	return function()
		seed = (seed * 75) % 65537
		return seed / 65537
	end
end

function miscState.hist.StoreOptions()
	local hist = miscState.hist
	return {
		tickFrames = config.historyTickFrames,
		tolerance = config.historyTolerance,
		autoDetail = config.historyAutoDetail,
		maxBytes = math.max(0.01, config.historyMaxMB) * 1024 * 1024,
		logExplosions = config.historyExplosions,
		logProjectiles = config.historyProjectiles,
		logCommands = config.historyCommands,
		isBuilding = cache.isBuilding,
		canFly = cache.canFly,
		projectileWeapon = cache.weaponHistoryLog,
		beamWeapon = cache.weaponHistoryBeam,
		weaponRadius = cache.weaponExplosionRadius,
		playerCameras = miscState.hist.PlayerCameras,
		logSelections = config.historySelections,
		selectionCap = math.max(1, math.floor(config.historySelectionCap)),
		playerSelections = miscState.hist.PlayerSelections,
		logCursors = config.historyCursors,
		playerCursors = miscState.hist.PlayerCursors,
		logResources = config.historyResources,
		scanSpread = math.max(1, math.floor(config.historyScanSpread)),
		spillBytes = math.max(0.01, config.historySpillMB) * 1024 * 1024,
		basicLevel = math.max(0, math.floor(config.historyBasicLevel)),
		loadedSegments = math.max(1, math.floor(config.historyLoadedSegments)),
		loadChunkBytes = math.max(64, config.historyLoadChunkKB) * 1024,
		spillTicksPerFrame = math.max(1, math.floor(config.historySpillTicksPerFrame)),
		mergeStepsPerFrame = math.max(1, math.floor(config.historyMergeStepsPerFrame)),
		preloadNext = config.historyPreload,
		filePrefix = miscState.hist.SegmentPrefix(),
		keyframeTicks = config.historyKeyframeTicks,
		mapSizeX = mapInfo.mapSizeX,
		mapSizeZ = mapInfo.mapSizeZ,
	}
end

-- Height of the timeline strip under the map content (0 while hidden)
function miscState.hist.StripH()
	local hist = miscState.hist
	if
		not hist.shown
		or not config.historyEnabled
		or not hist.store
		or uiState.inMinMode
		or (isMinimapMode and miscState.minimapMinimized)
	then
		return 0
	end
	return render.usedButtonSize + math.floor((render.elementPadding or 4) * 0.75)
end

-- The strip changed height: the panel grows down (the minimap re-fits past its max height)
function miscState.hist.Relayout(delta)
	if delta == 0 then
		return
	end
	if isMinimapMode then
		widget:ViewResize(render.vsx, render.vsy)
	else
		local pad = render.elementPadding or 0
		local bottom = render.dim.b - miscState.hist.StripH() - pad
		if bottom < 0 then
			local shift = math.floor(bottom)
			render.dim.b = render.dim.b - shift
			render.dim.t = render.dim.t - shift
		end
	end
	pipR2T.frameLastHeight = -1
	pipR2T.frameNeedsUpdate = true
	pipR2T.contentNeedsUpdate = true
	UpdateGuishaderBlur()
end

function miscState.hist.ToggleStrip(show)
	local hist = miscState.hist
	if show == nil then
		show = not hist.shown
	end
	if show == hist.shown then
		return
	end
	local before = hist.StripH()
	hist.shown = show
	if not show and hist.mode then
		hist.Exit()
	end
	hist.Relayout(hist.StripH() - before)
end

-- Instant replay: back historyReplaySeconds from live (or from the viewed frame) and play;
-- playback returns to live by itself when it catches up
function miscState.hist.InstantReplay()
	local hist = miscState.hist
	if not hist.store or uiState.inMinMode or not config.historyEnabled then
		return
	end
	local from = (hist.mode and hist.viewFrame or hist.LiveFrame()) - config.historyReplaySeconds * 30
	if config.historyReplaySpeed > 0 then
		hist.speed = config.historyReplaySpeed
	end
	hist.Seek(from)
end

-- Death replay: the last loss of one of the player's units worth at least
-- historyDeathReplayMinCost, from historyDeathReplayLead seconds before it, centred on the spot
function miscState.hist.DeathReplay()
	local hist = miscState.hist
	local d = hist.lastDeath
	if not d or not hist.store or uiState.inMinMode or not config.historyEnabled then
		return
	end
	if config.historyReplaySpeed > 0 then
		hist.speed = config.historyReplaySpeed
	end
	hist.Seek(d.frame - config.historyDeathReplayLead * 30)
	if config.historyDeathReplayZoom > 0 and not interactionState.trackingPlayerID then
		SetStateApi({ targetWcx = d.x, targetWcz = d.z, targetZoom = config.historyDeathReplayZoom }, 0.3)
	end
end

function miscState.hist.Step(seconds)
	local hist = miscState.hist
	if hist.mode then
		hist.Seek(hist.viewFrame + seconds * 30)
	elseif seconds < 0 then
		hist.Seek(hist.LiveFrame() + seconds * 30)
	end
end

-- Shared action names: every PIP instance answers them (a minimized one ignores them)
miscState.hist.actions = {
	pip_replay = function()
		miscState.hist.InstantReplay()
	end,
	pip_replay_death = function()
		miscState.hist.DeathReplay()
	end,
	pip_history_toggle = function()
		if not uiState.inMinMode then
			miscState.hist.ToggleStrip()
		end
	end,
	pip_history_playpause = function()
		miscState.hist.TogglePlay()
	end,
	pip_history_live = function()
		miscState.hist.Exit()
	end,
	pip_history_back = function()
		miscState.hist.Step(-config.historyStepSeconds)
	end,
	pip_history_forward = function()
		miscState.hist.Step(config.historyStepSeconds)
	end,
	pip_history_faster = function()
		miscState.hist.CycleSpeed(1)
	end,
	pip_history_reverse = function()
		miscState.hist.Reverse()
	end,
	pip_history_stats = function()
		local store = miscState.hist.store
		if not store then
			Spring.Echo("[PIP] history: no store")
			return
		end
		local s = store:GetStats()
		Spring.Echo(
			string.format(
				"[PIP] history: %.1f MB hot / %.1f MB total, %d ticks, %d segments (%d loaded), tracked %d units; tick scan %.2f ms, projectile scan %.2f ms over %d projectiles, lua %.0f MB",
				(s.hotBytes or 0) / 1048576,
				(s.bytes or 0) / 1048576,
				s.ticks or 0,
				s.segments or 0,
				s.loadedSegments or 0,
				s.tracked or 0,
				s.scanMs or 0,
				s.projMs or 0,
				s.projSeen or 0,
				(Spring.GetLuaMemUsage() or 0) / 1024
			)
		)
	end,
	pip_history_play = function()
		miscState.hist.PlayForward()
	end,
	pip_history_slower = function()
		miscState.hist.CycleSpeed(-1)
	end,
}

function miscState.hist.RegisterActions(self)
	for name, fn in pairs(miscState.hist.actions) do
		widgetHandler.actionHandler:AddAction(self, name, fn, nil, "tp")
	end
end

function miscState.hist.RemoveActions(self)
	for name in pairs(miscState.hist.actions) do
		widgetHandler.actionHandler:RemoveAction(self, name)
	end
end

-- the store is shared by every PIP instance: exactly one of them feeds it callin events
function miscState.hist.Feeds()
	local store = miscState.hist.store
	if not store or not config.historyEnabled then
		return nil
	end
	if store.feeder == nil then
		store.feeder = pipNumber
	end
	return store.feeder == pipNumber and store or nil
end

-- broadcast cameras for the recorder: {playerID, x, z, distance-or-height, tilt, heading, isHeight}
function miscState.hist.PlayerCameras()
	local lc = WG.lockcamera
	if not (lc and lc.GetPlayerCameraState) then
		return nil
	end
	local hist = miscState.hist
	local list = hist.camList
	if not list then
		list = {}
		hist.camList = list
	end
	local n = 0
	local players = Spring.GetPlayerList()
	for i = 1, #players do
		local pid = players[i]
		local st = lc.GetPlayerCameraState(pid)
		if st then
			local x, y, z = st.px or st.x, st.py or st.y, st.pz or st.z
			if x and z then
				n = n + 1
				local c = list[n]
				if not c then
					c = {}
					list[n] = c
				end
				local dist = st.dist
				local tilt, heading = GetCameraTiltAndHeading(st)
				c[1], c[2], c[3], c[4], c[5], c[6], c[7] =
					pid, x, z, dist or st.height or y or 0, math.pi - tilt, heading, not dist
			end
		end
	end
	for i = n + 1, #list do
		list[i] = nil
	end
	return list
end

-- selections for the recorder: playerID -> set of unit ids, only the players whose selection
-- changed since the last call (all of them when `all`); spectators are skipped, the own
-- selection comes from the engine
function miscState.hist.PlayerSelections(all)
	local api = WG.allyselectedunits
	local get = api and api.getPlayerSelectedUnits
	if not get then
		return nil
	end
	local hist = miscState.hist
	local out, dirty = hist.selOut, hist.selDirty
	if not out then
		out, dirty = {}, {}
		hist.selOut, hist.selDirty, hist.selEmpty, hist.selOwn = out, dirty, {}, {}
	end
	for pid in pairs(out) do
		out[pid] = nil
	end
	local myPlayerID = Spring.GetMyPlayerID()
	local players = Spring.GetPlayerList()
	for i = 1, #players do
		local pid = players[i]
		local _, _, isSpec = Spring.GetPlayerInfo(pid, false)
		if isSpec then
			dirty[pid] = nil
		elseif pid == myPlayerID then
			-- the ally widget does not carry the local selection
			local own = hist.selOwn
			for k in pairs(own) do
				own[k] = nil
			end
			local sel = Spring.GetSelectedUnits()
			for k = 1, #sel do
				own[sel[k]] = true
			end
			out[pid] = own
		elseif all or dirty[pid] then
			out[pid] = get(pid) or hist.selEmpty
		end
	end
	for pid in pairs(dirty) do
		dirty[pid] = nil
	end
	return out
end

-- cursors for the recorder: {playerID, x, z} per non-spectator that moved recently
function miscState.hist.PlayerCursors()
	local ac = WG.allycursors
	if not (ac and ac.getCursors) then
		return nil
	end
	local cursors, notIdle = ac.getCursors()
	if not (cursors and notIdle) then
		return nil
	end
	local hist = miscState.hist
	local list = hist.curList
	if not list then
		list = {}
		hist.curList = list
	end
	local n = 0
	local myPlayerID = Spring.GetMyPlayerID()
	for pid, cursor in pairs(cursors) do
		local _, _, isSpec = Spring.GetPlayerInfo(pid, false)
		if notIdle[pid] and cursor[1] and cursor[3] and pid ~= myPlayerID and not isSpec then
			n = n + 1
			local c = list[n]
			if not c then
				c = {}
				list[n] = c
			end
			c[1], c[2], c[3] = pid, cursor[1], cursor[3]
		end
	end
	-- the local cursor is not in the broadcast: trace it once per tick
	local mx, my = Spring.GetMouseState()
	local kind, pos = Spring.TraceScreenRay(mx, my, true)
	if kind == "ground" and pos and not cameraState.mySpecState then
		n = n + 1
		local c = list[n]
		if not c then
			c = {}
			list[n] = c
		end
		c[1], c[2], c[3] = myPlayerID, pos[1], pos[3]
	end
	for i = n + 1, #list do
		list[i] = nil
	end
	return list
end

-- recorded cursors in the live ally-cursor API's shape, for the viewed frame
function miscState.hist.CursorApi()
	local hist = miscState.hist
	local api = hist.cursorApi
	if api then
		return api
	end
	local tbls, notIdle, cursors = {}, {}, {}
	---@return table?
	local function cursorOf(pid)
		local view = hist.view
		if not (view and hist.ready and config.historyCursors) then
			return nil
		end
		local x, z = view:CursorAt(pid, hist.viewFrame)
		if not x then
			return nil
		end
		local t = tbls[pid]
		if not t then
			t = { 0, 0, 0, nil, nil, nil, 1 }
			tbls[pid] = t
		end
		t[1], t[3] = x, z
		return t
	end
	api = {
		getCursor = function(pid)
			local t = cursorOf(pid)
			return t, t ~= nil
		end,
		getCursors = function()
			for pid in pairs(cursors) do
				cursors[pid], notIdle[pid] = nil, nil
			end
			local players = Spring.GetPlayerList()
			for i = 1, #players do
				local pid = players[i]
				local t = cursorOf(pid)
				if t then
					cursors[pid], notIdle[pid] = t, true
				end
			end
			return cursors, notIdle
		end,
	}
	hist.cursorApi = api
	return api
end

-- the tracked player's recorded camera in the live tracker's table shape
function miscState.hist.TrackedCamera(playerID)
	local hist = miscState.hist
	local view = hist.view
	if not view or not hist.ready then
		return nil
	end
	local x, z, h, rx, ry, isHeight = view:CameraAt(playerID, hist.viewFrame)
	if not x then
		return nil
	end
	local st = hist.camState
	if not st then
		st = {}
		hist.camState = st
	end
	st.px, st.py, st.pz, st.rx, st.ry = x, h, z, rx, ry
	if isHeight then
		st.dist, st.height = nil, h
	else
		st.dist, st.height = h, nil
	end
	return st
end

-- the team's recorded resources at the viewed frame (see View:ResourcesAt), nil when the log has none
function miscState.hist.TeamResources(teamID)
	local hist = miscState.hist
	if not hist.view then
		return nil
	end
	hist.resOut = hist.resOut or {}
	return hist.view:ResourcesAt(teamID, hist.viewFrame, hist.resOut)
end

-- hits arrive by the thousand in a big fight: no engine calls, no UnitDefs proxy reads here
function miscState.hist.LogDamage(unitID, unitDefID, damage, paralyzer)
	local hist = miscState.hist
	local store = damage > 0 and hist.Feeds() or nil
	if not store then
		return
	end
	if paralyzer then
		damage = damage * 0.1
	end
	local strength = damage / (cache.unitMaxHealth[unitDefID] or 1) * 3
	if strength > 1 then
		strength = 1
	end
	store:OnUnitDamaged(unitID, strength, hist.frame or Spring.GetGameFrame())
end

function miscState.hist.LogMapDraw(playerID, cmdType, mx, mz, a, c)
	local store = miscState.hist.Feeds()
	if not store then
		return
	end
	local _, _, isSpec, teamID = Spring.GetPlayerInfo(playerID, false)
	local frame = Spring.GetGameFrame()
	if cmdType == "point" then
		store:OnMapMark(playerID, teamID or 0, isSpec or false, mx, mz, frame)
	elseif cmdType == "line" and not isSpec and a and c then
		store:OnMapLine(teamID or 0, mx, mz, a, c, frame)
	elseif cmdType == "erase" and not isSpec then
		store:OnMapErase(mx, mz, tonumber(a) or 100, frame)
	end
end

function miscState.hist.LogFeature(created, featureID)
	local store = miscState.hist.Feeds()
	if not store then
		return
	end
	local fDefID = Spring.GetFeatureDefID(featureID)
	if not fDefID or cache.noModelFeatures[fDefID] then
		return
	end
	local x, _, z = Spring.GetFeaturePosition(featureID)
	if not x then
		return
	end
	local heading = Spring.GetFeatureHeading(featureID) or 0
	if created then
		store:OnFeatureCreated(featureID, fDefID, x, z, heading, Spring.GetGameFrame())
	else
		store:OnFeatureDestroyed(featureID, fDefID, x, z, heading, Spring.GetGameFrame())
	end
end

-- Rewind feature layer: live features whose id the log covers are dropped from `list` (the
-- ledger draws those); returns a key that changes whenever the recorded set changes.
function miscState.hist.FilterFeatures(list)
	local hist = miscState.hist
	local view = hist.view
	if not view or not hist.ready then
		hist.featureEntries = view and view.features or hist.featureEntries
		return 0
	end
	local known = view:CollectFeatures(hist.viewFrame)
	local w = 0
	for i = 1, #list do
		local fid = list[i]
		if not known[fid] then
			w = w + 1
			list[w] = fid
		end
	end
	for i = #list, w + 1, -1 do
		list[i] = nil
	end
	hist.featureEntries = view.features
	hist.featureEntryCount = view.featureCount
	return view.featureKey
end

function miscState.hist.Init()
	local hist = miscState.hist
	hist.lib = require("luaui/Include/pip_history")
	local store = WG.pipHistoryStore
	if not store then
		-- a /luaui reload wipes WG: pick the log back up from the file Shutdown wrote
		if config.historyEnabled then
			store = hist.lib.loadStore(hist.SavePath(), hist.StoreOptions(), hist.GameID(), Spring.GetGameFrame())
		end
		store = store or hist.lib.newStore(hist.StoreOptions())
		WG.pipHistoryStore = store
	else
		store:Configure(hist.StoreOptions())
	end
	hist.store = store
	hist.view = hist.lib.newView(store)
	if config.historyEnabled then
		hist.RemoveStaleSegmentFiles()
	end
	-- logged order kinds (1-6 keep their meaning in older logs; 5 = build, 6 = unknown)
	local kinds = {
		CMD.MOVE,
		CMD.FIGHT,
		CMD.ATTACK,
		CMD.PATROL,
		false,
		false,
		CMD.GUARD,
		CMD.CAPTURE,
		CMD.REPAIR,
		CMD.RECLAIM,
		CMD.RESTORE,
		CMD.RESURRECT,
		CMD.LOAD_UNITS,
		CMD.UNLOAD_UNIT,
		CMD.UNLOAD_UNITS,
		GameCMD.UNIT_SET_TARGET_NO_GROUND,
	}
	hist.cmdKind, hist.cmdColor = {}, {}
	for kind = 1, #kinds do
		local cmdID = kinds[kind]
		if cmdID then
			hist.cmdKind[cmdID] = kind
		end
		hist.cmdColor[kind] = cmdID and cmdColors[cmdID] or cmdColors.unknown
	end
	hist.outIndex = {}
	hist.explosionByKey = {}
end

function miscState.hist.SavePath()
	return "LuaUI/Config/pip_history.bin"
end

-- segment files carry a tag of the game id; files of other games are removed at init
function miscState.hist.SegmentPrefix()
	local tag = tostring(miscState.hist.GameID() or "game"):gsub("[^%w]", ""):sub(1, 12)
	return "LuaUI/Config/pip_history_seg_" .. tag .. "_"
end

function miscState.hist.RemoveStaleSegmentFiles()
	local prefix = miscState.hist.SegmentPrefix()
	local files = VFS.DirList("LuaUI/Config/", "pip_history_seg_*.bin", VFS.RAW) or {}
	for i = 1, #files do
		local f = files[i]:gsub("\\", "/")
		if not f:find(prefix, 1, true) then
			pcall(os.remove, f)
		end
	end
end

function miscState.hist.GameID()
	return Game.gameID or Spring.GetGameRulesParam("GameID") or ""
end

function miscState.hist.Save()
	local store = miscState.hist.store
	if store and not store.savedToFile and config.historyEnabled then
		store:SaveToFile(miscState.hist.SavePath(), miscState.hist.GameID())
	end
end

function miscState.hist.ApplyConfig()
	pipR2T.frameNeedsUpdate = true -- the rewind button follows historyEnabled
	local hist = miscState.hist
	if hist.store then
		hist.store:Configure(hist.StoreOptions())
	end
end

-- Recorder hooks ----------------------------------------------------------------------------------

function miscState.hist.LogExplosion(px, pz, weaponID, ownerID)
	local store = miscState.hist.Feeds()
	if not store or not config.historyExplosions then
		return
	end
	if weaponID and (cache.weaponSkipExplosion[weaponID] or cache.weaponIsAA[weaponID]) then
		return
	end
	local radius = weaponID and cache.weaponExplosionRadius[weaponID] or 10
	local isUnitExplosion = ownerID and miscState.crashingUnits[ownerID] and true or false
	local flags = isUnitExplosion and 1 or 0
	if radius >= 100 then
		flags = flags + 2
	elseif isUnitExplosion then
		local ownerDefID = spFunc.GetUnitDefID(ownerID)
		if ownerDefID and cache.isCommander[ownerDefID] then
			flags = flags + 2
		end
	end
	store:OnExplosion(px, pz, weaponID or 0, flags, Spring.GetGameFrame())
end

function miscState.hist.LogCommand(unitID, unitTeam, cmdID, cmdParams, cmdOpts)
	local store = miscState.hist.Feeds()
	if not store or not config.historyCommands or unitTeam == gaiaTeamID then
		return
	end
	-- same exclusions as the live command FX: rally orders to freshly finished units
	local finishTime = commandFX.newUnits[unitID]
	if config.commandFXIgnoreNewUnits and finishTime and (wallClockTime - finishTime) < 0.3 then
		return
	end
	-- every order the live FX draws
	local kind = miscState.hist.cmdKind[cmdID] or (cmdID < 0 and 5)
	if not kind then
		return
	end
	local n = cmdParams and #cmdParams or 0
	local x, z, target, _
	if n >= 3 then
		x, z = cmdParams[1], cmdParams[3]
	elseif n == 1 then
		-- playback follows a unit target; its position here is the fallback
		local id, maxUnits = cmdParams[1], Game.maxUnits or 32000
		if id >= maxUnits then
			x, _, z = spFunc.GetFeaturePosition((id - maxUnits) --[[@as integer]])
		else
			x, _, z = spFunc.GetUnitPosition(id)
			target = id
		end
	end
	if not x then
		return
	end
	store:OnCommand(
		unitID,
		kind,
		x,
		z,
		target,
		cmdOpts and cmdOpts.shift,
		miscState.hist.frame or Spring.GetGameFrame()
	)
end

-- Effect builders shared by the live callins and playback ----------------------------------------

-- The explosion record handed to the GPU explosion rings (gl4Prim.explosions.Pack); lightning
-- sparks are generated in the shader from randomSeed
function miscState.hist.BuildExplosion(px, py, pz, weaponID, radius, isUnitExplosion, isBigFlash, startFrame, rand)
	return {
		x = px,
		y = py,
		z = pz,
		radius = radius,
		startFrame = startFrame, -- game-frame based: freezes when paused
		randomSeed = rand() * 1000,
		isLightning = weaponID and cache.weaponIsLightning[weaponID],
		isParalyze = weaponID and cache.weaponIsParalyze[weaponID],
		isJuno = weaponID and cache.weaponIsJuno[weaponID],
		isUnitExplosion = isUnitExplosion,
		isBigFlash = isBigFlash,
		dimFactor = weaponID and cache.weaponExplosionDim[weaponID] or 1,
	}
end

-- Playback ------------------------------------------------------------------------------------------

function miscState.hist.LiveFrame()
	return Spring.GetGameFrame()
end

-- Spectator LOS view: the log holds every unit, so playback re-derives what the viewed
-- allyteam could see from its units' sight and radar radii on a coarse grid. The circles are
-- rebuilt every historyLosFrames and whenever the ally set changes (a scout that died or flew
-- on must not keep revealing); the mask follows every materialised frame by unit id, since
-- the view's output slots shift as units appear and die between ticks.
-- hist.visMask[i]: nil = not filtering, 0 hidden, 1 radar, 2 seen.
---@class PipVisGrid
---@field cell number
---@field cols integer
---@field los table<integer, table<integer, integer>> -- cell -> sight circle entries
---@field losN table<integer, integer>
---@field radar table<integer, table<integer, integer>>
---@field radarN table<integer, integer>
---@field jam table<integer, table<integer, integer>> -- enemy jammers: radar contacts inside are dropped
---@field jamN table<integer, integer>
---@field used table<integer, integer>
---@field usedN integer
---@field ex table<integer, number> -- circle centres and squared radii by entry
---@field ez table<integer, number>
---@field er2 table<integer, number>
---@field ea2 table<integer, number> -- squared radius against flying units
---@field eh table<integer, number> -- emitter altitude for the terrain ray
function miscState.hist.BuildViewFilter()
	local hist = miscState.hist
	local view = hist.view
	local viewAlly = miscState.pipViewAllyTeamID
	local _, fullview = Spring.GetSpectatingState()
	local store = hist.store
	if not view or not store or not viewAlly or not (cameraState.mySpecState and fullview) then
		hist.visMask = nil
		hist.visTick = nil
		hist.visSerial = nil
		hist.visById = nil
		hist.visSeenOnce = nil
		return
	end
	if hist.visSerial == hist.builtSerial and hist.visAlly == viewAlly and hist.visGen == store.generation then
		return
	end
	local tBuild = os.clock()
	local frame = hist.builtFrame
	if hist.visAlly ~= viewAlly then
		hist.visSeenOnce = nil -- what one perspective had seen does not type another's contacts
	end
	local rebuildGrid = hist.visAlly ~= viewAlly
		or hist.visGen ~= store.generation
		or not hist.visById
		or math.abs(frame - (hist.visFrame or 0)) >= config.historyLosFrames
	hist.visSerial, hist.visTick, hist.visAlly, hist.visGen =
		hist.builtSerial, view.appliedTick, viewAlly, store.generation
	local sightOf, radarOf, jamOf = hist.sightOf, hist.radarOf, hist.jamOf
	if not jamOf then
		sightOf, radarOf, jamOf = {}, {}, {}
		local airOf, eyeOf, radarHOf = {}, {}, {}
		for defID, ud in pairs(UnitDefs) do
			sightOf[defID] = ud.sightDistance or 0
			airOf[defID] = ud.airSightDistance or 0
			radarOf[defID] = ud.radarDistance or 0
			jamOf[defID] = ud.radarDistanceJam or 0
			eyeOf[defID] = ud.losHeight or 20
			radarHOf[defID] = ud.radarEmitHeight or 8
		end
		hist.sightOf, hist.radarOf, hist.jamOf = sightOf, radarOf, jamOf
		hist.airOf, hist.eyeOf, hist.radarHOf = airOf, eyeOf, radarHOf
	end
	local airOf, eyeOf, radarHOf = hist.airOf, hist.eyeOf, hist.radarHOf
	local terrain = config.historyLosTerrain
	local GroundAt = hist.GroundAt
	local grid = hist.visGrid --[[@as PipVisGrid?]]
	if not grid then
		grid = {
			cell = 512,
			cols = math.ceil(mapInfo.mapSizeX / 512) + 1,
			los = {},
			losN = {},
			radar = {},
			radarN = {},
			jam = {},
			jamN = {},
			used = {},
			usedN = 0,
			ex = {},
			ez = {},
			er2 = {},
			ea2 = {},
			eh = {},
		}
		hist.visGrid = grid
	end
	local outX, outZ, outDef, outTeam, outId = view.outX, view.outZ, view.outDef, view.outTeam, view.outId
	local count = view.outCount
	local mask = hist.visMask
	if not mask then
		mask = {}
		hist.visMask = mask
	end
	-- allies first: they are always seen, and their count and id sum tell when the set changed
	local allyN, allyIds = 0, 0
	for i = 1, count do
		local team = outTeam[i]
		local ally = teamAllyTeamCache[team]
		if ally == nil then
			ally = Spring.GetTeamAllyTeamID(team)
			teamAllyTeamCache[team] = ally
		end
		if ally == viewAlly then
			mask[i] = 2
			allyN = allyN + 1
			allyIds = allyIds + outId[i]
		else
			mask[i] = 0
		end
	end
	if allyN ~= hist.visAllyN or allyIds ~= hist.visAllyIds then
		rebuildGrid = true
	end
	if rebuildGrid then
		hist.visFrame, hist.visAllyN, hist.visAllyIds = frame, allyN, allyIds
		local byId = hist.visById
		if byId then
			for k in pairs(byId) do
				byId[k] = nil
			end
		else
			byId = {}
			hist.visById = byId
		end
		local cell, cols = grid.cell, grid.cols
		local losCells, losN, radarCells, radarN, used = grid.los, grid.losN, grid.radar, grid.radarN, grid.used
		local jamCells, jamN = grid.jam, grid.jamN
		local ex, ez, er2, ea2, eh = grid.ex, grid.ez, grid.er2, grid.ea2, grid.eh
		for i = 1, grid.usedN do
			local c = used[i]
			losN[c] = 0
			radarN[c] = 0
			jamN[c] = 0
		end
		local usedN, en = 0, 0
		-- circles are copied out of the view: its slots are renumbered on every materialise
		local function insert(cells, counts, x, z, r, rAir, h)
			en = en + 1
			ex[en], ez[en], er2[en], ea2[en], eh[en] = x, z, r * r, rAir * rAir, h
			r = math.max(r, rAir)
			local c0, c1 = math.floor((x - r) / cell), math.floor((x + r) / cell)
			local r0, r1 = math.floor((z - r) / cell), math.floor((z + r) / cell)
			for cz = r0, r1 do
				for cx = c0, c1 do
					local c = cz * cols + cx
					local list = cells[c]
					if not list then
						list = {}
						cells[c] = list
					end
					local cnt = counts[c] or 0
					if cnt == 0 and (radarN[c] or 0) == 0 and (losN[c] or 0) == 0 and (jamN[c] or 0) == 0 then
						usedN = usedN + 1
						used[usedN] = c
					end
					cnt = cnt + 1
					list[cnt] = en
					counts[c] = cnt
				end
			end
		end
		for i = 1, count do
			if mask[i] == 2 then
				local def = outDef[i]
				local x, z = outX[i], outZ[i]
				local sight, air = sightOf[def] or 0, airOf[def] or 0
				if sight > 0 or air > 0 then
					insert(losCells, losN, x, z, sight, air, terrain and GroundAt(x, z) + eyeOf[def] or 0)
				end
				local radar = radarOf[def] or 0
				if radar > 0 then
					insert(radarCells, radarN, x, z, radar, radar, terrain and GroundAt(x, z) + radarHOf[def] or 0)
				end
			else
				local jam = jamOf[outDef[i]] or 0
				if jam > 0 then
					insert(jamCells, jamN, outX[i], outZ[i], jam, jam, 0)
				end
			end
		end
		grid.usedN = usedN
	end
	-- other units keep their visibility by id until the circles are rebuilt; units once in
	-- sight stay typed on radar afterwards (the engine's PREVLOS), the rest draw as blips
	local byId = hist.visById --[[@as table<number, integer>]]
	local seenOnce = hist.visSeenOnce
	if not seenOnce then
		seenOnce = {}
		hist.visSeenOnce = seenOnce
	end
	local PosVisibility = hist.PosVisibility
	local flyer = cache.canFly
	local hidden = 0
	for i = 1, count do
		if mask[i] == 0 then
			local uid = outId[i]
			local v = byId[uid]
			if v == nil then
				v = PosVisibility(outX[i], outZ[i], flyer[outDef[i]])
				byId[uid] = v
				if v == 2 then
					seenOnce[uid] = true
				end
			end
			mask[i] = v
			if v == 0 then
				hidden = hidden + 1
			end
		end
	end
	for i = count + 1, #mask do
		mask[i] = nil
	end
	hist.visHidden = hidden
	hist.visMs = (os.clock() - tBuild) * 1000
end

-- ground height on a 32-elmo grid, read from the engine once per cell
function miscState.hist.GroundAt(x, z)
	local hist = miscState.hist
	local hg = hist.hgrid
	if not hg then
		hg = {}
		hist.hgrid = hg
		hist.hcols = math.ceil(mapInfo.mapSizeX / 32) + 2
	end
	local cx, cz = math.floor(x / 32), math.floor(z / 32)
	local idx = cz * hist.hcols + cx
	local h = hg[idx]
	if h == nil then
		h = Spring.GetGroundHeight(cx * 32 + 16, cz * 32 + 16)
		hg[idx] = h
	end
	return h
end

-- true when no terrain sample along the ray rises above the line from the emitter altitude
-- h0 to the target's ground h1 (the engine's LOS is a terrain-cell test too)
function miscState.hist.LosClear(x0, z0, h0, x1, z1, h1)
	local dx, dz = x1 - x0, z1 - z0
	local n = math.floor(math.sqrt(dx * dx + dz * dz) / config.historyLosTerrainStep)
	if n < 2 then
		return true
	end
	local GroundAt = miscState.hist.GroundAt
	for k = 1, n - 1 do
		local t = k / n
		if GroundAt(x0 + dx * t, z0 + dz * t) > h0 + (h1 - h0) * t then
			return false
		end
	end
	return true
end

-- 2 in sight, 1 on radar, 0 unseen for the viewed allyteam (after BuildViewFilter); a flying
-- target uses the air sight radii and is never hidden by terrain
function miscState.hist.PosVisibility(x, z, air)
	local hist = miscState.hist
	local grid = hist.visGrid --[[@as PipVisGrid?]]
	local view = hist.view
	if not grid or not hist.visMask or not view then
		return 2
	end
	local c = math.floor(z / grid.cell) * grid.cols + math.floor(x / grid.cell)
	local ex, ez, er2, ea2, eh = grid.ex, grid.ez, grid.er2, grid.ea2, grid.eh
	local terrain = config.historyLosTerrain and not air
	local gz = terrain and hist.GroundAt(x, z) or 0
	local LosClear = hist.LosClear
	local list = grid.los[c]
	if list then
		for k = 1, grid.losN[c] or 0 do
			local e = list[k]
			local dx, dz = ex[e] - x, ez[e] - z
			if
				dx * dx + dz * dz <= (air and ea2[e] or er2[e])
				and (not terrain or LosClear(ex[e], ez[e], eh[e], x, z, gz))
			then
				return 2
			end
		end
	end
	list = grid.radar[c]
	if list then
		for k = 1, grid.radarN[c] or 0 do
			local e = list[k]
			local dx, dz = ex[e] - x, ez[e] - z
			if dx * dx + dz * dz <= er2[e] and (not terrain or LosClear(ex[e], ez[e], eh[e], x, z, gz)) then
				local jam = grid.jam[c]
				if jam then
					for j = 1, grid.jamN[c] or 0 do
						local je = jam[j]
						local jx, jz = ex[je] - x, ez[je] - z
						if jx * jx + jz * jz <= er2[je] then
							return 0
						end
					end
				end
				return 1
			end
		end
	end
	return 0
end

-- Materialise the viewed frame once per change: unit state, effects and projectiles
function miscState.hist.SyncFrame()
	local hist = miscState.hist
	local store, view = hist.store, hist.view
	hist.ready = false
	if not store or not view then
		return
	end
	local first = store:GetRange()
	if not first then
		return
	end
	local frame = hist.viewFrame
	if frame < first then
		frame = first
		hist.viewFrame = frame
	end
	local viewAlly = miscState.pipViewAllyTeamID
	local tracked = interactionState.trackingPlayerID
	if
		hist.builtFrame == frame
		and hist.builtGen == store.generation
		and hist.builtAlly == viewAlly
		and hist.builtTrack == tracked
	then
		hist.ready = hist.builtReady
		return
	end
	hist.builtFrame = frame
	hist.builtGen = store.generation
	hist.builtAlly = viewAlly
	hist.builtTrack = tracked
	-- bumped on every rebuild: the icon fill reuses its buffers while this stays the same
	hist.builtSerial = (hist.builtSerial or 0) + 1
	store:Want(frame)
	hist.builtReady = view:Materialize(frame)
	hist.ready = hist.builtReady
	hist.selSet = nil
	if hist.ready and config.historySelections and interactionState.trackingPlayerID then
		hist.selSet = view:SelectionAt(interactionState.trackingPlayerID, frame)
	end
	hist.BuildViewFilter()
	local filtering = hist.visMask ~= nil

	local outIndex = hist.outIndex
	for k in pairs(outIndex) do
		outIndex[k] = nil
	end
	local outId = view.outId
	for i = 1, view.outCount do
		outIndex[outId[i]] = i
	end

	-- explosions live at most ~2.1 s (see gl4Prim.explosions.Pack)
	-- a hit flashes for 0.4 s of real time whatever the playback speed
	local flashSpan = math.ceil(store.opts.flashFrames * (hist.speed or 1))
	-- order lines fade over the live FX duration of real time too (up to 15 s of game time);
	-- 5 more frames so an order chained from one just older still finds it
	local fxSpan = math.max(1, math.min(450, config.commandFXDuration * 30 * (hist.speed or 1)))
	hist.commandFXSpan = fxSpan
	local window = math.max(120, math.ceil(fxSpan) + 5, math.ceil(config.mapDrawingDuration * 30), flashSpan)
	view:CollectEvents(frame, window, flashSpan, fxSpan + 5)

	local byKey = hist.explosionByKey
	local list = hist.explosions
	for i = #list, 1, -1 do
		list[i] = nil
	end
	local keep = hist.keepScratch or {}
	hist.keepScratch = keep
	for k in pairs(keep) do
		keep[k] = nil
	end
	local radii = cache.weaponExplosionRadius
	for i = 1, view.explosionCount do
		local e = view.explosions[i]
		-- frame, x, z and weapon together are far past the 2^24 a float key is exact to
		keep[e.frame] = true
		local inFrame = byKey[e.frame]
		if not inFrame then
			inFrame = {}
			byKey[e.frame] = inFrame
		end
		local posKey = e.x * 256 + math.floor(e.z / 256)
		local atPos = inFrame[posKey]
		if not atPos then
			atPos = {}
			inFrame[posKey] = atPos
		end
		local key = (e.z % 256) * 4096 + e.weaponDefID
		local entry = atPos[key]
		if filtering and hist.PosVisibility(e.x, e.z) < 2 then
			entry = false
		elseif not entry then
			local weaponID = e.weaponDefID ~= 0 and e.weaponDefID or nil
			local radius = weaponID and radii[weaponID] or 10
			entry = hist.BuildExplosion(
				e.x,
				0,
				e.z,
				weaponID,
				radius,
				e.flags % 2 == 1,
				e.flags >= 2,
				e.frame,
				hist.Rand((e.frame % 1024) * 31 + e.x * 7 + e.z + e.weaponDefID)
			)
			atPos[key] = entry
		end
		if entry then
			list[#list + 1] = entry
		end
	end
	for explosionFrame in pairs(byKey) do
		if not keep[explosionFrame] then
			byKey[explosionFrame] = nil
		end
	end

	if config.historyProjectiles then
		view:CollectProjectiles(frame)
	else
		view.projectileCount = 0
	end
end

-- Icons from the recorded state through the GL4 icon shader (buildings VBO, then mobile VBO)
function miscState.hist.DrawIcons()
	local hist = miscState.hist
	local view = hist.view
	if not view or not hist.ready or not gl4Icons.enabled or not gl4Icons.defaultUV then
		gl4Icons.DeactivateUnitpics()
		return 1
	end
	local bdata = gl4Icons.bldgInstanceData --[[@as table<number, number>]]
	local data = gl4Icons.instanceData --[[@as table<number, number>]]
	local vbo, bldgVbo, vao, bldgVao = gl4Icons.vbo, gl4Icons.bldgVbo, gl4Icons.vao, gl4Icons.bldgVao
	if not (bdata and data and vbo and bldgVbo and vao and bldgVao) then
		return 1
	end
	local resScale = render.contentScale or 1
	local unitBaseSize = gl4Icons.GetIconBaseSize()
	local iconRadiusZoomDistMult = unitBaseSize
		* (mapInfo.mapSizeX * mapInfo.mapSizeZ / 40000) ^ 0.25
		* math.sqrt(cameraState.zoom)
		* resScale
	local resBoost = 1.0 + 0.18 * math.min(math.max((render.vsy - 1080) / (2880 - 1080), 0), 1)
	iconRadiusZoomDistMult = iconRadiusZoomDistMult * resBoost
	local n = view.outCount
	if config.iconDensityScaling then
		local unitFraction = math.min(n / config.iconDensityMaxUnits, 1.0)
		local densityScale = 1.0 - (1.0 - config.iconDensityMinScale) * unitFraction
		local zoomFade = 1.0
			- math.min(
				math.max(
					(cameraState.zoom - config.iconDensityZoomFadeStart)
						/ (config.iconDensityZoomFadeEnd - config.iconDensityZoomFadeStart),
					0
				),
				1
			)
		iconRadiusZoomDistMult = iconRadiusZoomDistMult * (1.0 - (1.0 - densityScale) * zoomFade)
	end
	local outX, outZ, outDef, outTeam, outFlags, outId, outHealth =
		view.outX, view.outZ, view.outDef, view.outTeam, view.outFlags, view.outId, view.outHealth
	local outBuild, flashes = view.outBuild, view.flashes
	local visMask, selSet = hist.visMask, hist.selSet
	local seenOnce, isBuilding = hist.visSeenOnce, cache.isBuilding
	local layerTbl = gl4Icons.unitDefLayer
	local serial = hist.builtSerial

	-- commanders: feed the live nametag/health-bar pass from the recorded state (their
	-- output slots are looked up once per rebuilt frame)
	local comIdx = hist.comIdx
	if not comIdx then
		comIdx = {}
		hist.comIdx = comIdx
	end
	if hist.comSerial ~= serial then
		hist.comSerial = serial
		local isCommander = cache.isCommander
		local c = 0
		for i = 1, n do
			if isCommander[outDef[i]] and (not visMask or visMask[i] > 0) then
				c = c + 1
				comIdx[c] = i
			end
		end
		for i = #comIdx, c + 1, -1 do
			comIdx[i] = nil
		end
	end
	local fed = hist.fedCommanders
	if not fed then
		fed = {}
		hist.fedCommanders = fed
	end
	hist.ClearFedCommanders()
	local coms = pools.pipCommanders
	if not coms then
		coms = {}
		pools.pipCommanders = coms
	end
	for k = 1, #comIdx do
		local i = comIdx[k]
		local uid = outId[i]
		coms[#coms + 1] = uid
		fed[#fed + 1] = uid
		gl4Icons.unitDefCache[uid] = outDef[i]
		gl4Icons.unitTeamCache[uid] = outTeam[i]
		gl4Icons.cachedPosX[uid] = outX[i]
		gl4Icons.cachedPosZ[uid] = outZ[i]
	end
	miscState.pipCommandersDirty = false

	-- unitpics when zoomed in close, with the live warm-up rules (counted inside the view,
	-- the log holds the whole map)
	local aboveUnitpicThreshold = config.showUnitpics and cameraState.targetZoom >= config.unitpicZoomThreshold
	local useUnitpics = false
	local inView = hist.inViewIdx
	if not inView then
		inView = {}
		hist.inViewIdx = inView
	end
	local inViewCount = 0
	local viewL, viewR = render.world.l - 220, render.world.r + 220
	local viewT, viewB = render.world.t - 220, render.world.b + 220
	if aboveUnitpicThreshold then
		local isHidden = cache.isHidden
		for i = 1, n do
			local x, z = outX[i], outZ[i]
			if x >= viewL and x <= viewR and z >= viewT and z <= viewB and not isHidden[outDef[i]] then
				inViewCount = inViewCount + 1
				inView[inViewCount] = i
			end
		end
	end
	if aboveUnitpicThreshold and inViewCount <= config.unitpicMaxUnits then
		gl4Icons.ResetUnitpicWarmQueue()
		for k = 1, inViewCount do
			gl4Icons.QueueUnitpicWarm(outDef[inView[k]])
		end
		gl4Icons.unitpicWarm.ready = gl4Icons.unitpicWarm.count == 0
		if gl4Icons.unitpicWarm.ready then
			gl4Icons.unitpicsActive = true
		end
		useUnitpics = gl4Icons.unitpicsActive
		local _, warmMissing = gl4Icons.FlushUnitpicWarmQueue(cache.unitPic)
		if warmMissing > 0 then
			pipR2T.unitsNeedsUpdate = true
		end
	else
		gl4Icons.DeactivateUnitpics()
	end
	if useUnitpics then
		local entries = gl4Icons.unitpicEntries
		if not entries then
			entries = {}
			gl4Icons.unitpicEntries = entries
		end
		-- in drawOrder: count per layer, then write each unit into its layer's slot range
		local maxLayer = gl4Icons.maxLayer
		local defaultLayer = gl4Icons.LAYER_GROUND
		local picNext = hist.picLayerNext or {}
		hist.picLayerNext = picNext
		for layer = 0, maxLayer do
			picNext[layer] = 0
		end
		for k = 1, inViewCount do
			local i = inView[k]
			if not visMask or visMask[i] > 0 then
				local layer = layerTbl[outDef[i]] or defaultLayer
				picNext[layer] = picNext[layer] + 1
			end
		end
		local count = 0
		for layer = 0, maxLayer do
			local layerUnits = picNext[layer]
			picNext[layer] = count
			count = count + layerUnits
		end
		for k = 1, inViewCount do
			local i = inView[k]
			if not visMask or visMask[i] > 0 then
				local def = outDef[i]
				local layer = layerTbl[def] or defaultLayer
				local slot = picNext[layer] + 1
				picNext[layer] = slot
				local up = entries[slot]
				if not up then
					up = {}
					entries[slot] = up
				end
				up[1] = wtp.offsetX + outX[i] * wtp.scaleX
				up[2] = wtp.offsetZ + outZ[i] * wtp.scaleZ
				up[3] = def
				up[4] = outTeam[i]
				up[5] = selSet ~= nil and selSet[outId[i]] == true
				up[6] = outBuild[i] or 1
				up[7] = outId[i]
				up[8] = (outHealth[i] or 100) / 100
			end
		end
		if count > 0 then
			gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
			gl4Icons.DrawUnitpicEntries(count, iconRadiusZoomDistMult)
		end
		return iconRadiusZoomDistMult
	end
	if n == 0 then
		return iconRadiusZoomDistMult
	end

	local uvSizeLookup = gl4Icons._uvSizeLookup
	if not uvSizeLookup then
		uvSizeLookup = {}
		for uDefID, uvs in pairs(gl4Icons.atlasUVs) do
			local icon = cache.unitIcon[uDefID]
			uvSizeLookup[uDefID] = { uvs[1], uvs[2], uvs[3], uvs[4], icon and icon.size or 0.5 }
		end
		gl4Icons._uvSizeLookup = uvSizeLookup
	end
	local defaultUVSize = gl4Icons._defaultUVSize
	if not defaultUVSize then
		local d = gl4Icons.defaultUV
		defaultUVSize = { d[1], d[2], d[3], d[4], 0.5 }
		gl4Icons._defaultUVSize = defaultUVSize
	end

	-- The instance data holds world positions only (the camera is in the uniforms), so the
	-- buffers are refilled only when the frame was rebuilt, and the structures only when a
	-- recorded tick changed them. The live path marks its own uploads valid: those mean our
	-- buffer contents are gone.
	local bldgKept = hist.iconBldgVbo == bldgVbo and not gl4Icons._bldgVboValid
	-- only units in view are filled, so a camera move while paused refills too
	local fresh = bldgKept
		and hist.iconSerial == serial
		and hist.iconVbo == vbo
		and not gl4Icons._vboValid
		and hist.iconViewL == viewL
		and hist.iconViewR == viewR
		and hist.iconViewT == viewT
		and hist.iconViewB == viewB
	if not fresh then
		hist.iconSerial, hist.iconVbo, hist.iconBldgVbo = serial, vbo, bldgVbo
		hist.iconViewL, hist.iconViewR, hist.iconViewT, hist.iconViewB = viewL, viewR, viewT, viewB
		local instStep = gl4Icons.INSTANCE_STEP
		local maxInst = gl4Icons.MAX_INSTANCES
		local F_RADAR, F_GHOST = hist.lib.F_RADAR, hist.lib.F_GHOST
		-- structure layers on their own VBO, the mobile layers on the other, both in drawOrder:
		-- count per layer first and write each unit straight into its layer's slot range
		local maxLayer = gl4Icons.maxLayer
		local groundLayer = gl4Icons.LAYER_GROUND
		local layerOf = hist.layerOf or {}
		hist.layerOf = layerOf
		local layerCount = hist.layerCount or {}
		hist.layerCount = layerCount
		for layer = 0, maxLayer do
			layerCount[layer] = 0
		end
		-- structure key: which ones show where, and whether any of them flashes
		local bIdSum, bPosSum, bFlash = 0, 0, false
		local unfinished, unfinishedCount = hist.unfinished or {}, 0
		hist.unfinished = unfinished
		for i = 1, n do
			local vis = visMask and visMask[i] or 2
			local layer = -1
			local x, z = outX[i], outZ[i]
			if vis > 0 and x >= viewL and x <= viewR and z >= viewT and z <= viewB then
				layer = layerTbl[outDef[i]] or groundLayer
				layerCount[layer] = layerCount[layer] + 1
				if (outBuild[i] or 1) < 1 and vis == 2 and outFlags[i] % (F_RADAR * 2) < F_RADAR then
					unfinishedCount = unfinishedCount + 1
					unfinished[unfinishedCount] = i
				end
				if layer < groundLayer then
					local uid = outId[i]
					bIdSum = bIdSum + uid
					bPosSum = bPosSum + outX[i] + outZ[i]
					if (flashes[uid] or 0) > 0 then
						bFlash = true
					end
				end
			end
			layerOf[i] = layer
		end
		hist.unfinishedCount = unfinishedCount
		local layerNext = hist.layerNext or {}
		hist.layerNext = layerNext
		local bTotal = 0
		for layer = 0, groundLayer - 1 do
			layerNext[layer] = bTotal
			bTotal = bTotal + layerCount[layer]
		end
		-- flags, health and build progress only change when a tick is applied
		local bldgSame = bldgKept
			and not bFlash
			and not hist.bldgFlash
			and hist.bldgN == bTotal
			and hist.bldgIdSum == bIdSum
			and hist.bldgPosSum == bPosSum
			and hist.bldgTick == view.appliedTick
			and hist.bldgGen == hist.builtGen
			and hist.bldgAlly == hist.builtAlly
			and hist.bldgFiltered == (visMask ~= nil)
		hist.bldgN, hist.bldgIdSum, hist.bldgPosSum, hist.bldgFlash = bTotal, bIdSum, bPosSum, bFlash
		hist.bldgTick, hist.bldgGen, hist.bldgAlly = view.appliedTick, hist.builtGen, hist.builtAlly
		hist.bldgFiltered = visMask ~= nil
		local base = 0
		for layer = groundLayer, maxLayer do
			layerNext[layer] = base
			base = base + layerCount[layer]
		end
		local bCount = math.min(bTotal, maxInst)
		local mCount = math.min(base, maxInst)
		for i = 1, n do
			local layer = layerOf[i]
			local d ---@type table<number, number>?
			local off = 0
			if layer >= groundLayer or (layer >= 0 and not bldgSame) then
				local slot = layerNext[layer]
				if slot < maxInst then
					layerNext[layer] = slot + 1
					d = layer < groundLayer and bdata or data
					off = slot * instStep
				end
			end
			if d then
				local def = outDef[i]
				local vis = visMask and visMask[i] or 2
				local flags = outFlags[i]
				local onRadar = vis == 1 or flags % (F_RADAR * 2) >= F_RADAR
				local uvs
				if onRadar and not (seenOnce and seenOnce[outId[i]]) then
					uvs = defaultUVSize
				else
					uvs = uvSizeLookup[def] or defaultUVSize
				end
				local isRadar = onRadar and not isBuilding[def]
				local dim = (flags % (F_GHOST * 2) >= F_GHOST) and 0.6 or 1
				local color = teamColors[outTeam[i]]
				local r, g, b =
					(color and color[1] or 1) * dim, (color and color[2] or 1) * dim, (color and color[3] or 1) * dim
				local flash = flashes[outId[i]] or 0
				if flash > 0 then
					r, g, b = r + (1 - r) * flash, g + (1 - g) * flash, b + (1 - b) * flash
				end
				if selSet and selSet[outId[i]] then
					r, g, b = 1, 1, 1
				end
				d[off + 1] = outX[i]
				d[off + 2] = outZ[i]
				d[off + 3] = uvs[5]
				d[off + 4] = math.floor(outHealth[i] or 100) * 32 + (isRadar and 1 or 0)
				d[off + 5] = uvs[1]
				d[off + 6] = uvs[2]
				d[off + 7] = uvs[3]
				d[off + 8] = uvs[4]
				d[off + 9] = r
				d[off + 10] = g
				d[off + 11] = b
				d[off + 12] = (outId[i] * 0.37) % 6.2832 + math.floor(flash * 100) * 7.0
			end
		end

		if not bldgSame then
			hist.iconBCount = bCount
			if bCount > 0 then
				bldgVbo:Upload(bdata, nil, 0, 1, bCount * instStep)
			end
		end
		hist.iconMCount = mCount
		if mCount > 0 then
			vbo:Upload(data, nil, 0, 1, mCount * instStep)
		end
		-- the live path caches VBO contents; everything above overwrote them
		gl4Icons._bldgVboValid = false
		gl4Icons._bldgBlockFrame = 0
		gl4Icons._vboValid = false
		gl4Icons._slowVboValid = false
		gl4Icons._mobileBlock = nil
		gl4Icons._mobileBlockAge = nil
		gl4Icons._slowMobileBlock = nil
		gl4Icons._slowMobileBlockAge = nil
	end
	local bCount, mCount = hist.iconBCount or 0, hist.iconMCount or 0

	gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
	gl.UseShader(gl4Icons.shader)
	local ul = gl4Icons.uniformLocs
	gl.UniformFloat(ul.wtp_scale, wtp.scaleX, wtp.scaleZ)
	gl.UniformFloat(ul.wtp_offset, wtp.offsetX, wtp.offsetZ)
	local fboW = render.dim.r - render.dim.l
	local fboH = render.dim.t - render.dim.b
	gl.UniformFloat(ul.ndcScale, 2.0 / fboW, 2.0 / fboH)
	local rot = render.minimapRotation or 0
	gl.UniformFloat(ul.rotSC, math.sin(rot), math.cos(rot))
	gl.UniformFloat(ul.rotCenter, fboW * 0.5, fboH * 0.5)
	local iconSizeCap = unitBaseSize * (mapInfo.mapSizeX * mapInfo.mapSizeZ / 40000) ^ 0.25 * math.sqrt(0.95) * resScale
	gl.UniformFloat(ul.iconBaseSize, math.min(iconRadiusZoomDistMult, iconSizeCap))
	gl.UniformFloat(ul.gameTime, gameTime)
	gl.UniformFloat(ul.wallClockTime, wallClockTime)
	gl.UniformFloat(ul.healthDarkenMax, config.healthDarkenMax)
	gl.UniformFloat(ul.outlinePass, 0.0)
	glFunc.Texture(0, gl4Icons.atlas)
	if bCount > 0 then
		if gl4Icons.shaderUsesGS then
			bldgVao:DrawArrays(GL.POINTS, bCount)
		else
			bldgVao:DrawArrays(GL.TRIANGLE_STRIP, 4, 0, bCount)
		end
	end
	if mCount > 0 then
		if gl4Icons.shaderUsesGS then
			vao:DrawArrays(GL.POINTS, mCount)
		else
			vao:DrawArrays(GL.TRIANGLE_STRIP, 4, 0, mCount)
		end
	end
	glFunc.Texture(0, false)
	gl.UseShader(0)
	if (hist.unfinishedCount or 0) > 0 and config.unfinishedDarken > 0 then
		gl.BlendFuncSeparate(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA, GL.ONE, GL.ONE_MINUS_SRC_ALPHA)
		glFunc.Color(0, 0, 0, config.unfinishedDarken)
		gl4Icons.BeginShapes(math.min(iconRadiusZoomDistMult, iconSizeCap))
		for k = 1, hist.unfinishedCount do
			local i = hist.unfinished[k]
			gl4Icons.DrawShape(outX[i], outZ[i], outDef[i], outBuild[i])
		end
		gl4Icons.EndShapes()
		glFunc.Color(1, 1, 1, 1)
		gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
	end
	return iconRadiusZoomDistMult
end

-- Projectiles, beams and order lines from the log (batched into the GL4 primitive lists)
function miscState.hist.DrawEffects()
	local hist = miscState.hist
	local view = hist.view
	if not view or not hist.ready or not gl4Prim.enabled then
		return
	end
	local visMask = hist.visMask
	local worldL, worldR = render.world.l - 200, render.world.r + 200
	local worldT, worldB = render.world.t - 200, render.world.b + 200
	-- shells go through the live drawer (same sprites and trails); trails of shells no longer
	-- replayed are dropped here, since the live pass that prunes them is skipped in rewind
	local seen = hist.trailSeen
	if not seen then
		seen = {}
		hist.trailSeen = seen
	end
	for k in pairs(seen) do
		seen[k] = nil
	end
	-- trails age in view time, whatever the playback speed; a jump back starts them afresh
	local vf = hist.viewFrame
	if vf < (hist.trailFrame or vf) then
		hist.ClearTrails()
	end
	hist.trailFrame = vf
	pools.projClock, pools.projFrame = vf / 30, vf
	for i = 1, view.projectileCount do
		local p = view.projectiles[i]
		local x, z = p.x, p.z
		local inView = x >= worldL and x <= worldR and z >= worldT and z <= worldB
		if inView and (not visMask or hist.PosVisibility(x, z) == 2) then
			seen[p.id] = true
			DrawProjectile(p.id, p.weaponDefID, x, 0, z, p.dirX, p.dirZ, p.alpha)
		end
	end
	pools.projClock, pools.projFrame = nil, nil
	for pid in pairs(cache.missileTrails) do
		if not seen[pid] then
			cache.missileTrails[pid] = nil
		end
	end
	for pid in pairs(cache.plasmaTrails) do
		if not seen[pid] then
			cache.plasmaTrails[pid] = nil
		end
	end
	-- heavy beams live 0.15 s, like the live laser pass
	for i = 1, view.beamCount do
		local b = view.beams[i]
		local age = hist.viewFrame - b.frame
		if age <= 4.5 and (not visMask or hist.PosVisibility(b.ox, b.oz) == 2) then
			local wd = b.weaponDefID
			local c = cache.weaponColor[wd]
			local r, g, b2 = 1, 0.2, 0.2
			if c then
				r, g, b2 = c[1], c[2], c[3]
			end
			local alpha = 1 - age / 4.5
			local thickness = cache.weaponThickness[wd] or 2
			local whiteness = 0.4 + (thickness / 10) * 0.4
			GL4AddGlowLine(b.ox, b.oz, b.tx, b.tz, r, g, b2, alpha * 0.35, r, g, b2, alpha * 0.35)
			local cr, cg, cb =
				r * (1 - whiteness) + whiteness, g * (1 - whiteness) + whiteness, b2 * (1 - whiteness) + whiteness
			GL4AddCoreLine(b.ox, b.oz, b.tx, b.tz, cr, cg, cb, alpha * 0.98, cr, cg, cb, alpha * 0.98)
		end
	end

	local frame = hist.viewFrame
	local outIndex, outX, outZ, outTeam = hist.outIndex, view.outX, view.outZ, view.outTeam
	local colors = hist.cmdColor
	-- like the live FX: order colours when tracking a player or playing, team colours otherwise
	local byTeam = cameraState.mySpecState and not interactionState.trackingPlayerID
	local fxFrames = hist.commandFXSpan or math.max(1, config.commandFXDuration * 30)
	-- like the live FX, an order that follows another for the same unit within 0.15 s chains
	-- from the previous target instead of the unit
	local chainF, chainX, chainZ = hist.chainF, hist.chainX, hist.chainZ
	if not chainF then
		chainF, chainX, chainZ = {}, {}, {}
		hist.chainF, hist.chainX, hist.chainZ = chainF, chainX, chainZ
	end
	for k in pairs(chainF) do
		chainF[k] = nil
	end
	for i = 1, view.commandCount do
		local c = view.commands[i]
		local src = outIndex[c.unitID]
		if src and (not visMask or visMask[src] == 2) then
			local tx, tz = c.x, c.z
			if c.targetID ~= 0 then
				local ti = outIndex[c.targetID]
				if ti then
					tx, tz = outX[ti], outZ[ti]
				elseif tx == 0 and tz == 0 then
					tx = nil -- older logs kept no target position
				end
			end
			if tx then
				local uid = c.unitID
				local sx, sz = outX[src], outZ[src]
				local prevFrame = chainF[uid]
				if prevFrame and c.frame - prevFrame <= 5 then
					sx, sz = chainX[uid], chainZ[uid]
				end
				chainF[uid], chainX[uid], chainZ[uid] = c.frame, tx, tz
				-- same fade as the live command FX
				local age = frame - c.frame
				local alpha = config.commandFXOpacity * (1 - age / fxFrames)
				if alpha > 0 and (math.abs(sx - tx) >= 1 or math.abs(sz - tz) >= 1) then
					local col = (byTeam and teamColors[outTeam[src]]) or colors[c.kind] or colors[6]
					local r, g, b = col[1], col[2], col[3]
					GL4AddNormLine(sx, sz, tx, tz, r, g, b, alpha)
				end
			end
		end
	end
end

-- Exported through WG["pip<n>"] (copied into pipApi at Initialize)
miscState.hist.api = {
	getHistoryEnabled = function()
		return config.historyEnabled
	end,
	setHistoryEnabled = function(value)
		local hist = miscState.hist
		local before = hist.StripH()
		config.historyEnabled = value
		if not value then
			hist.Exit()
		end
		hist.Relayout(hist.StripH() - before)
		pipR2T.frameNeedsUpdate = true -- the rewind button, also with the timeline closed
	end,
	getHistoryStats = function()
		return miscState.hist.store and miscState.hist.store:GetStats() or nil
	end,
	historySeek = function(frame)
		miscState.hist.Seek(frame)
	end,
	historyPlay = function(playing)
		miscState.hist.playing = (playing and miscState.hist.mode) or false
	end,
	historyExit = function()
		miscState.hist.Exit()
	end,
	historyGetState = function()
		local hist = miscState.hist
		return hist.mode, hist.viewFrame, hist.playing, hist.visMask and hist.visHidden or nil, hist.visMs
	end,
	historyGetLayout = function()
		return miscState.hist.layout
	end,
	historyGetView = function()
		return miscState.hist.view
	end,
	historyShowStrip = function(show)
		miscState.hist.ToggleStrip(show)
	end,
	historyReplay = function()
		miscState.hist.InstantReplay()
	end,
	historyReplayDeath = function()
		miscState.hist.DeathReplay()
	end,
	historyTune = function(values)
		for k, v in pairs(values) do
			config[k] = v
		end
		miscState.hist.ApplyConfig()
	end,
	getIconLayer = function(unitDefID)
		return gl4Icons.unitDefLayer[unitDefID]
	end,
	getHistorySpeed = function()
		return miscState.hist.speed
	end,
	setHistorySpeed = function(value)
		if type(value) == "number" and value >= 1 and value <= 24 then
			miscState.hist.speed = value
		end
	end,
}

-- 2 seen, 1 radar, 0 unseen/absent for a unit id in the viewed frame
function miscState.hist.UnitVisibility(unitID)
	local hist = miscState.hist
	local idx = hist.outIndex[unitID]
	if not idx then
		return 0
	end
	local mask = hist.visMask
	return mask and mask[idx] or 2
end

-- recorded health percent (commanders only; others read 100)
function miscState.hist.UnitHealth(unitID)
	local hist = miscState.hist
	local idx = hist.outIndex[unitID]
	if not idx or not hist.view then
		return 100
	end
	return hist.view.outHealth[idx] or 100
end

-- Mode control ------------------------------------------------------------------------------------

function miscState.hist.Enter(frame)
	local hist = miscState.hist
	if not hist.store then
		return
	end
	hist.ToggleStrip(true)
	hist.ClearTrails()
	hist.mode = true
	hist.playing = true
	hist.viewFrame = frame
	pools.CancelFormationDrag()
	interactionState.areBoxSelecting = false
	interactionState.areBuildDragging = false
	interactionState.areAreaDragging = false
end

function miscState.hist.ClearTrails()
	for k in pairs(cache.missileTrails) do
		cache.missileTrails[k] = nil
	end
	for k in pairs(cache.plasmaTrails) do
		cache.plasmaTrails[k] = nil
	end
end

function miscState.hist.Exit()
	local hist = miscState.hist
	hist.ClearTrails()
	hist.mode = false
	hist.direction = 1
	hist.playing = false
	hist.dragging = false
	hist.ClearFedCommanders()
end

-- commander ids pushed into the live nametag caches during playback are cleared again
function miscState.hist.ClearFedCommanders()
	local fed = miscState.hist.fedCommanders
	if not fed then
		return
	end
	for i = 1, #fed do
		local uid = fed[i]
		gl4Icons.cachedPosX[uid] = nil
		gl4Icons.cachedPosZ[uid] = nil
		gl4Icons.unitDefCache[uid] = nil
		gl4Icons.unitTeamCache[uid] = nil
		fed[i] = nil
	end
	local coms = pools.pipCommanders
	if coms then
		for i = #coms, 1, -1 do
			coms[i] = nil
		end
	end
	miscState.pipCommandersDirty = true
end

function miscState.hist.Seek(frame)
	local hist = miscState.hist
	local store = hist.store
	if not store then
		return
	end
	local first = store:GetRange()
	if not first then
		return
	end
	local live = hist.LiveFrame()
	if frame >= live - 1 then
		-- a drag that reaches live keeps dragging: moving back re-enters the history
		local dragging = hist.dragging
		hist.Exit()
		hist.dragging = dragging
		return
	end
	frame = math.max(first, frame)
	if hist.mode then
		hist.viewFrame = frame
	else
		hist.Enter(frame)
	end
	if not hist.dragging then
		hist.jumped = true
	end
end

function miscState.hist.TogglePlay()
	local hist = miscState.hist
	if hist.mode then
		hist.playing = not hist.playing
	end
end

function miscState.hist.Advance(dt)
	local hist = miscState.hist
	if uiState.inMinMode then
		if hist.mode then
			hist.Exit()
		end
		return
	end
	if hist.mode and hist.playing and not hist.dragging then
		local frame = hist.viewFrame + dt * 30 * (hist.speed or 1) * (hist.direction or 1)
		if frame >= hist.LiveFrame() - 1 then
			hist.Exit()
		elseif (hist.direction or 1) < 0 then
			-- playing backwards stops at the start of the log
			local first = hist.store and hist.store:GetRange() or frame
			if frame <= first then
				frame = first
				hist.playing = false
			end
			hist.viewFrame = frame
		else
			hist.viewFrame = frame
		end
	end
end

-- play backwards from live (or from the viewed frame) until forward play is asked for again
function miscState.hist.Reverse()
	local hist = miscState.hist
	if not hist.store or uiState.inMinMode or not config.historyEnabled then
		return
	end
	if not hist.mode then
		hist.Enter(hist.LiveFrame() - 2)
	end
	hist.direction = -1
	hist.playing = true
end

function miscState.hist.PlayForward()
	local hist = miscState.hist
	if hist.mode then
		hist.direction = 1
		hist.playing = true
	end
end

-- Timeline -------------------------------------------------------------------------------------------

function miscState.hist.FormatFrame(frame)
	local s = math.floor(math.max(frame, 0) / 30)
	return string.format("%d:%02d", math.floor(s / 60), s % 60)
end

-- Bottom band to the right of the buttons: play/pause, LIVE, and the scrub track
function miscState.hist.ComputeLayout(mx, my)
	local hist = miscState.hist
	local lay = hist.layout
	lay.visible = false
	local store = hist.store
	if not store or not config.historyEnabled then
		return lay
	end
	local bandH = hist.StripH()
	if bandH == 0 or uiState.isAnimating then
		return lay
	end
	local first = store:GetRange()
	local live = hist.LiveFrame()
	local bs = render.usedButtonSize
	local pad = math.floor(render.elementPadding or 4)
	local l, r = render.dim.l, render.dim.r
	-- the strip sits under the map content, inside the panel
	local b = render.dim.b - bandH
	local t = render.dim.b
	lay.empty = not first or live - first < 30 or r - l < bs * 5
	if lay.empty then
		first, live = 0, 30
	end
	local ib = math.floor(bs * 0.7)
	local cy = b + math.floor(bandH * 0.5)
	lay.visible = true
	lay.l, lay.r, lay.b, lay.t = l, r, b, t
	lay.cy = cy
	lay.ib = ib
	-- play / pause and skip-to-live keep their slots at live (blank), so nothing shifts
	lay.playL = l + pad * 2
	lay.playR = lay.playL + ib
	lay.liveL = lay.playR + pad
	lay.liveR = lay.liveL + ib
	lay.fontSize = math.floor(math.max(11, ib * 0.72) * 1.12)
	lay.speedL = lay.liveR + pad
	lay.speedR = lay.speedL + math.floor(lay.fontSize * 2.2)
	-- time slots sit inside the bar: the viewed time left of the track, the live time right of it
	lay.slotW = math.floor(lay.fontSize * 3.6)
	lay.trackL = lay.speedR + pad + lay.slotW + pad
	lay.trackR = r - pad - lay.slotW - pad
	lay.timeX = math.floor(lay.trackL - pad - lay.slotW * 0.5)
	lay.liveX = math.floor(lay.trackR + pad + lay.slotW * 0.5)
	lay.trackH = math.max(4, math.floor(ib * 0.16) * 2)
	lay.first, lay.live = first, live
	return lay
end

function miscState.hist.FrameAt(mx)
	local lay = miscState.hist.layout
	local t = (mx - lay.trackL) / math.max(1, lay.trackR - lay.trackL)
	t = math.max(0, math.min(1, t))
	return lay.first + t * (lay.live - lay.first), t
end

function miscState.hist.CycleSpeed(dir)
	local hist = miscState.hist
	local speeds = hist.speeds
	local idx = 1
	for i = 1, #speeds do
		if speeds[i] == hist.speed then
			idx = i
		end
	end
	hist.speed = speeds[math.max(1, math.min(#speeds, idx + dir))]
end

-- returns true when the press was on the timeline (and consumed)
function miscState.hist.HandlePress(mx, my, mButton)
	local hist = miscState.hist
	local lay = hist.layout
	if not lay.visible or my < lay.b or my > lay.t or mx < lay.l or mx > lay.r then
		return false
	end
	if lay.empty then
		return true
	end
	if mx >= lay.speedL and mx <= lay.speedR then
		hist.CycleSpeed(mButton == 3 and -1 or 1)
		return true
	end
	if hist.mode and mx >= lay.playL and mx <= lay.playR then
		-- left: play / pause forward, right: play backwards
		if mButton == 3 then
			hist.Reverse()
		elseif hist.playing and (hist.direction or 1) < 0 then
			hist.PlayForward()
		else
			hist.direction = 1
			hist.TogglePlay()
		end
		return true
	end
	if mButton ~= 1 then
		return true
	end
	if hist.mode and mx >= lay.liveL and mx <= lay.liveR then
		hist.Exit()
	elseif mx >= lay.trackL and mx <= lay.trackR then
		hist.Seek(hist.FrameAt(mx))
		hist.dragging = hist.mode
	end
	return true
end

function miscState.hist.HandleMove(mx)
	local hist = miscState.hist
	if not hist.dragging then
		return false
	end
	local lay = hist.ComputeLayout(mx, nil)
	if lay.visible then
		hist.Seek(hist.FrameAt(mx))
	end
	return true
end

function miscState.hist.HandleRelease()
	miscState.hist.dragging = false
	return true
end

-- Rewind: LOS overlay rebuilt from recorded positions and unit sight radii. Terrain
-- occlusion is not recorded, so hills do not block sight here.
function miscState.hist.RenderLOS(losAllyTeam, currentTime)
	local hist = miscState.hist
	local view = hist.view
	if not view or not hist.ready or not pipR2T.losTex or not losAllyTeam then
		return
	end
	local sameFrame = hist.losFrame == hist.viewFrame and hist.losAlly == losAllyTeam
	if sameFrame and hist.losOpacity == config.losOverlayOpacity and hist.losRadar == config.showLosRadar then
		return
	end
	if hist.losTime and hist.losAlly == losAllyTeam and (currentTime - hist.losTime) < 0.15 then
		return
	end
	hist.losFrame, hist.losAlly, hist.losTime = hist.viewFrame, losAllyTeam, currentTime
	hist.losOpacity, hist.losRadar = config.losOverlayOpacity, config.showLosRadar

	local sightOf, radarOf = hist.sightOf, hist.radarOf
	if not sightOf then
		sightOf, radarOf = {}, {}
		for defID, ud in pairs(UnitDefs) do
			sightOf[defID] = ud.sightDistance or 0
			radarOf[defID] = ud.radarDistance or 0
		end
		hist.sightOf, hist.radarOf = sightOf, radarOf
	end
	local segs = 16
	local cosT, sinT = hist.losCos, hist.losSin
	if not cosT then
		cosT, sinT = {}, {}
		for i = 0, segs do
			cosT[i] = math.cos(i / segs * 2 * math.pi)
			sinT[i] = math.sin(i / segs * 2 * math.pi)
		end
		hist.losCos, hist.losSin = cosT, sinT
	end

	local outX, outZ, outDef, outTeam = view.outX, view.outZ, view.outDef, view.outTeam
	local count = view.outCount
	local sx, sz = 2 / mapInfo.mapSizeX, 2 / mapInfo.mapSizeZ
	-- a LOS texel is losTexScale elmos wide: equal circles within a quarter texel of each other
	-- (a blob of one unit type) are drawn once, and small circles get half the segments
	local cellSize = pipR2T.losTexScale * 0.25
	local seen = hist.losSeen or {} -- [radius][cell]
	hist.losSeen = seen
	local function drawCircles(radiusOf)
		for _, cells in pairs(seen) do
			for key in pairs(cells) do
				cells[key] = nil
			end
		end
		for i = 1, count do
			local team = outTeam[i]
			local ally = teamAllyTeamCache[team]
			if ally == nil then
				ally = Spring.GetTeamAllyTeamID(team)
				teamAllyTeamCache[team] = ally
			end
			if ally == losAllyTeam then
				local r = radiusOf[outDef[i]]
				if r and r > 0 then
					local x, z = outX[i], outZ[i]
					local cells = seen[r]
					if not cells then
						cells = {}
						seen[r] = cells
					end
					local key = math.floor(x / cellSize) * 4096 + math.floor(z / cellSize)
					if not cells[key] then
						cells[key] = true
						local cx, cz = x * sx - 1, z * sz - 1
						local rx, rz = r * sx, r * sz
						local step = r < 500 and 2 or 1
						for k = 0, segs - 1, step do
							glFunc.Vertex(cx, cz)
							glFunc.Vertex(cx + cosT[k] * rx, cz + sinT[k] * rz)
							glFunc.Vertex(cx + cosT[k + step] * rx, cz + sinT[k + step] * rz)
						end
					end
				end
			end
		end
	end

	-- same encoding as the manual path: darkening amounts, 0 = in LOS
	local fogDarken = config.losOverlayOpacity * 0.28
	local noRadarDarken = fogDarken + config.losOverlayOpacity * 0.1
	local showRadar = config.showLosRadar
	gl.R2tHelper.RenderToTexture(pipR2T.losTex, function()
		local base = showRadar and noRadarDarken or fogDarken
		gl.Clear(GL.COLOR_BUFFER_BIT, base, base, base, 1)
		gl.Blending(false)
		if showRadar then
			glFunc.Color(fogDarken, fogDarken, fogDarken, 1)
			glFunc.BeginEnd(GL.TRIANGLES, drawCircles, radarOf)
		end
		glFunc.Color(0, 0, 0, 1)
		glFunc.BeginEnd(GL.TRIANGLES, drawCircles, sightOf)
		gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
	end, true)
	pipR2T.losLastUpdateTime = currentTime
	pipR2T.losNeedsUpdate = false
end

-- The tracked player's cursor as a glow on the ground, to draw before the units
function pools.DrawCursorGlow(allyCursors, resScale)
	if
		config.showTrackedPlayerCursor
		and config.trackedPlayerCursorGroundGlow
		and interactionState.trackingPlayerID
		and allyCursors
	then
		local trackedPlayerID = interactionState.trackingPlayerID
		local trackedName, _, trackedSpec, trackedTeamID = spFunc.GetPlayerInfo(trackedPlayerID, false)
		if trackedName and not trackedSpec and trackedTeamID then
			local trackedAllyTeamID = spFunc.GetTeamAllyTeamID(trackedTeamID)
			local glowHalfSize = render.vsy * 0.022 * resScale * config.playerCursorScale
			local allyGlowHalfSize = glowHalfSize * 0.6
			local glowTex = "LuaUI/Images/formationDot.dds"

			glFunc.Texture(glowTex)
			gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)

			if config.showTrackedPlayerAllyTeamCursors and allyCursors.getCursors then
				local cursors, notIdle = allyCursors.getCursors()
				if cursors and notIdle then
					for playerID, cursor in pairs(cursors) do
						if notIdle[playerID] and cursor then
							local pName, _, pSpec, pTeamID = spFunc.GetPlayerInfo(playerID, false)
							if
								pName
								and not pSpec
								and pTeamID
								and spFunc.GetTeamAllyTeamID(pTeamID) == trackedAllyTeamID
							then
								local wx, wz = cursor[1], cursor[3]
								if wx and wz then
									local cx, cy = WorldToPipCoords(wx, wz)
									local r, g, b = Spring.GetTeamColor(pTeamID)
									local cursorHalfSize = (playerID == trackedPlayerID) and glowHalfSize
										or allyGlowHalfSize
									local opacity = (cursor[7] or 1) * 0.44
									glFunc.Color(r, g, b, opacity)
									glFunc.TexRect(
										cx - cursorHalfSize,
										cy - cursorHalfSize,
										cx + cursorHalfSize,
										cy + cursorHalfSize
									)
									if playerID == trackedPlayerID then
										glFunc.Color(r, g, b, (cursor[7] or 1) * 0.7)
										glFunc.TexRect(
											cx - glowHalfSize,
											cy - glowHalfSize,
											cx + glowHalfSize,
											cy + glowHalfSize
										)
									end
								end
							end
						end
					end
				end
			elseif allyCursors.getCursor then
				local cursor, isNotIdle = allyCursors.getCursor(trackedPlayerID)
				if cursor and isNotIdle then
					local wx, wz = cursor[1], cursor[3]
					if wx and wz then
						local cx, cy = WorldToPipCoords(wx, wz)
						local r, g, b = Spring.GetTeamColor(trackedTeamID)
						glFunc.Color(r, g, b, (cursor[7] or 1) * 0.75)
						glFunc.TexRect(cx - glowHalfSize, cy - glowHalfSize, cx + glowHalfSize, cy + glowHalfSize)
					end
				end
			end

			glFunc.Color(1, 1, 1, 1)
			glFunc.Texture(false)
		end
	end
end

function pools.DrawLiveCursorGlow()
	local rotated = render.minimapRotation ~= 0
	if rotated then
		local centerX, centerY = (render.dim.l + render.dim.r) / 2, (render.dim.b + render.dim.t) / 2
		glFunc.PushMatrix()
		glFunc.Translate(centerX, centerY, 0)
		glFunc.Rotate(render.minimapRotation * 180 / math.pi, 0, 0, 1)
		glFunc.Translate(-centerX, -centerY, 0)
	end
	pools.DrawCursorGlow(WG.allycursors, 1)
	if rotated then
		glFunc.PopMatrix()
	end
end

-- Helper function to draw units and features in PIP
local function DrawUnitsAndFeatures(cachedSelectedUnits)
	tracy.ZoneBeginN("W:PIP:DrawUnitsAndFeatures")

	-- Use larger margin for units and features to account for their radius
	-- Features especially can be quite large (up to ~200 units radius for big wrecks)
	local margin = 220

	-- The engine icon path renders without this list, so its remaining consumers
	-- (nametags, nano streams, command queues, density counts, click hit-testing)
	-- tolerate stale membership; requery only when the rect moved or the cache aged,
	-- same pattern as the feature query. The GL4 icon path always queries fresh.
	local nearUnitpicZoom = config.showUnitpics
		and cameraState.targetZoom >= (config.unitpicZoomThreshold - config.unitpicWarmupRange)
	local engineIconsActive = gl4Icons.engineIconsAvailable and not nearUnitpicZoom
	local histMode = miscState.hist.mode
	if histMode then
		miscState.hist.SyncFrame()
	end
	local queryL, queryT = render.world.l - margin, render.world.t - margin
	local queryR, queryB = render.world.r + margin, render.world.b + margin

	local unitQueryNeedsUpdate = true
	if engineIconsActive and miscState.unitRectLastUpdate then
		local movedEnough = math.abs(queryL - miscState.unitRectLastL) > 64
			or math.abs(queryT - miscState.unitRectLastT) > 64
			or math.abs(queryR - miscState.unitRectLastR) > 64
			or math.abs(queryB - miscState.unitRectLastB) > 64
		unitQueryNeedsUpdate = movedEnough or (os.clock() - miscState.unitRectLastUpdate) >= 0.20
	end

	if unitQueryNeedsUpdate then
		-- Every unit with full view, what our allyteam sees otherwise. The icons then narrow it down to what a
		-- tracked player's team sees.
		tracy.ZoneBeginN("W:PIP:Units:Query")
		miscState.pipUnits = spFunc.GetUnitsInRectangle(queryL, queryT, queryR, queryB)
		miscState.unitRectLastL, miscState.unitRectLastT = queryL, queryT
		miscState.unitRectLastR, miscState.unitRectLastB = queryR, queryB
		miscState.unitRectLastUpdate = os.clock()
		-- Commander and builder membership derive from pipUnits; rebuild them
		-- (lazily, at their consumers) after each requery
		miscState.pipCommandersDirty = true
		miscState.pipBuildersDirty = true
		tracy.ZoneEnd()
	end

	-- Cache counts to avoid repeated length calculations
	local unitCount = #miscState.pipUnits

	-- Pre-compute per-frame visibility context (avoids redundant API calls per unit)
	local checkAllyTeamID = nil
	local _, fullview = Spring.GetSpectatingState()
	local myAllyTeam = Spring.GetLocalAllyTeamID()
	if interactionState.trackingPlayerID and cameraState.mySpecState then
		local _, _, _, playerTeamID = spFunc.GetPlayerInfo(interactionState.trackingPlayerID, false)
		if playerTeamID then
			local playerAllyTeamID = teamAllyTeamCache[playerTeamID] or Spring.GetTeamAllyTeamID(playerTeamID)
			if not fullview and playerAllyTeamID ~= myAllyTeam then
				checkAllyTeamID = myAllyTeam
			else
				checkAllyTeamID = playerAllyTeamID
			end
		end
	elseif state.losViewEnabled and state.losViewAllyTeam then
		checkAllyTeamID = state.losViewAllyTeam
	elseif not cameraState.mySpecState then
		local myTeamID = Spring.GetLocalTeamID()
		checkAllyTeamID = teamAllyTeamCache[myTeamID] or Spring.GetTeamAllyTeamID(myTeamID)
	elseif cameraState.mySpecState then
		if not fullview then
			checkAllyTeamID = myAllyTeam
		end
	end
	miscState.pipViewAllyTeamID = checkAllyTeamID

	-- Pre-fetch player selections once (avoids per-unit WG lookup)
	local playerSelections = nil
	if interactionState.trackingPlayerID then
		playerSelections = GetTrackedPlayerSelections(interactionState.trackingPlayerID)
	end

	-- Build tracking set for O(1) lookup (avoids O(N*M) linear scan per unit)
	local trackingSet = nil
	if interactionState.areTracking then
		trackingSet = pools.trackingSet
		if not trackingSet then
			trackingSet = {}
			pools.trackingSet = trackingSet
		end
		for k in pairs(trackingSet) do
			trackingSet[k] = nil
		end
		for _, trackedID in ipairs(interactionState.areTracking) do
			trackingSet[trackedID] = true
		end
	end

	-- Note: cameraRotY is now set in DrawScreen before this function is called

	gl.DepthTest(true)
	gl.DepthMask(true)
	gl.Blending(false)
	gl.AlphaTest(false)

	gl.Scissor(render.dim.l, render.dim.b, render.dim.r - render.dim.l, render.dim.t - render.dim.b)
	glFunc.LineWidth(2.0)

	-- Precompute center translation values (used by all drawing)
	local centerX = 0.5 * (render.dim.l + render.dim.r)
	local centerY = 0.5 * (render.dim.b + render.dim.t)

	-- Get resolution scale for R2T rendering (affects coordinate mapping, not icon sizes)
	local resScale = render.contentScale or 1

	-- Calculate content scale during minimize animation
	local contentScale = 1.0
	if uiState.isAnimating then
		-- During animation, scale content to fit within the shrinking window
		-- Only scale down during minimize (uiState.inMinMode = true), not during maximize
		if uiState.inMinMode then
			local currentWidth = render.dim.r - render.dim.l
			local currentHeight = render.dim.t - render.dim.b
			local startWidth = uiState.animStartDim.r - uiState.animStartDim.l
			local startHeight = uiState.animStartDim.t - uiState.animStartDim.b

			-- Use the smaller of width/height ratio to maintain aspect ratio
			local widthScale = currentWidth / startWidth
			local heightScale = currentHeight / startHeight
			contentScale = math.min(widthScale, heightScale)
		end
		-- When maximizing (uiState.inMinMode = false), keep contentScale = 1.0 to avoid oversized units
	end

	-- Apply contentScale for animation, and resScale for high-res R2T rendering
	-- resScale is multiplied to match the enlarged coordinate space
	local drawScale = cameraState.zoom * contentScale * resScale
	glFunc.PushMatrix()
	glFunc.Translate(centerX, centerY, 0)
	glFunc.Scale(drawScale, drawScale, drawScale)

	-- Features are rendered into their own cached texture (UpdateR2TFeatures) and
	-- composited between the ground and units textures in DrawScreen. They no longer
	-- cost per-units-render work here.
	local t0 = os.clock()
	tracy.ZoneBeginN("W:PIP:DrawFeatures")

	-- Reset GL4 primitive counters for this frame
	if gl4Prim.enabled then
		GL4ResetPrimCounts()
	end

	local t1 = os.clock()
	perfTimers.features = perfTimers.features + PERF_SMOOTH * ((t1 - t0) - perfTimers.features)
	tracy.ZoneEnd()

	-- Draw projectiles if enabled
	tracy.ZoneBeginN("W:PIP:DrawProjectiles")
	if config.drawProjectiles and gameHasStarted and not histMode then
		glFunc.Texture(false) -- Disable textures for colored projectiles
		gl.Blending(true)
		gl.DepthTest(false)

		do
			-- Get projectiles in the PIP window's world rectangle
			-- Use larger margin (1200) to catch beam/lightning projectiles whose impact point
			-- is far from the visible area but whose origin (shooting unit) is in view
			local projMargin = 1200
			tracy.ZoneBeginN("W:PIP:Projectiles:Query")
			local projectiles = spFunc.GetProjectilesInRectangle(
				render.world.l - projMargin,
				render.world.t - projMargin,
				render.world.r + projMargin,
				render.world.b + projMargin
			)
			tracy.ZoneEnd()

			-- Reuse pool table for active trails tracking (avoid per-frame allocations)
			local activeTrails = pools.activeTrails
			-- Clear previous frame's data
			for k in pairs(activeTrails) do
				activeTrails[k] = nil
			end

			if projectiles then
				local projectileCount = #projectiles
				local MAX_PROJECTILES = GetDetailCap(150)
				local projectileScanBudget = config.projectileScanBudget
				local overloadedProjectiles = projectileCount > projectileScanBudget
				local projectileStep = overloadedProjectiles and math.ceil(projectileCount / projectileScanBudget) or 1

				-- Trail skip decision: use smoothed visible count from previous frames.
				-- Hysteresis: skip at threshold, re-enable at 75% of threshold to avoid flickering.
				local trailThreshold = config.trailSkipThreshold
				if trailThreshold > 0 then
					if skipProjectileTrails then
						-- Currently skipping: only re-enable when smoothed count drops well below threshold
						if visibleProjEMA < trailThreshold * 0.75 then
							skipProjectileTrails = false
							-- Clear stale trail data so we don't get long trails from old positions
							for k in pairs(cache.missileTrails) do
								cache.missileTrails[k] = nil
							end
							for k in pairs(cache.plasmaTrails) do
								cache.plasmaTrails[k] = nil
							end
						end
					else
						-- Currently drawing: skip when smoothed count exceeds threshold
						if visibleProjEMA > trailThreshold then
							skipProjectileTrails = true
						end
					end
				else
					skipProjectileTrails = false
				end

				-- Track visible-in-viewport projectiles this frame for next frame's EMA
				local visibleThisFrame = 0
				local worldL, worldR = render.world.l, render.world.r
				local worldT, worldB = render.world.t, render.world.b

				-- When too many projectiles, compute a minimum explosion radius threshold
				-- so only the ~150 biggest-damage ones are drawn
				local minRadius = 0
				local defIDs -- weapon def per projectile, fetched by the radius pass
				if overloadedProjectiles then
					skipProjectileTrails = true
				elseif projectileCount > MAX_PROJECTILES then
					-- Count projectiles per explosion radius (few distinct values) and walk the
					-- radii from the largest down to the MAX_PROJECTILES-th projectile
					tracy.ZoneBeginN("W:PIP:Projectiles:RadiusBudget")
					defIDs = pools.projectileDefIDs
					local counts = pools.projectileRadiusCounts
					local radii = pools.projectileRadii
					if not defIDs then
						defIDs, counts, radii = {}, {}, {}
						pools.projectileDefIDs, pools.projectileRadiusCounts, pools.projectileRadii =
							defIDs, counts, radii
					end
					for r in pairs(counts) do
						counts[r] = nil
					end
					local nRadii = 0
					local getDefID = spFunc.GetProjectileDefID
					local explosionRadius = cache.weaponExplosionRadius
					for i, pID in ipairs(projectiles) do
						local pDefID = getDefID(pID)
						defIDs[i] = pDefID or false
						local r = pDefID and explosionRadius[pDefID] or 10
						local c = counts[r]
						if c then
							counts[r] = c + 1
						else
							counts[r] = 1
							nRadii = nRadii + 1
							radii[nRadii] = r
						end
					end
					for i = nRadii + 1, #radii do
						radii[i] = nil
					end
					table.sort(radii, sortDescending)
					local acc = 0
					for i = 1, nRadii do
						acc = acc + counts[radii[i]]
						if acc >= MAX_PROJECTILES then
							minRadius = radii[i]
							break
						end
					end
					tracy.ZoneEnd()
				end

				-- When LOS view is active, only show projectiles at positions in LOS
				local projLosAlly = state.losViewEnabled and state.losViewAllyTeam or nil

				tracy.ZoneBeginN("W:PIP:Projectiles:Loop")
				for i = 1, projectileCount, projectileStep do
					local pID = projectiles[i] ---@type ProjectileID
					local pDefID
					if defIDs then
						pDefID = defIDs[i] or nil
					else
						pDefID = spFunc.GetProjectileDefID(pID)
					end
					-- Filter small projectiles when over budget
					-- Always draw lasers/lightning/blasters (they're visually important beams)
					local shouldDraw = pDefID ~= nil
					if shouldDraw and minRadius > 0 then
						if
							not (
								cache.weaponIsLaser[pDefID]
								or cache.weaponIsLightning[pDefID]
								or cache.weaponIsBlaster[pDefID]
							)
						then
							local r = cache.weaponExplosionRadius[pDefID] or 10
							if r < minRadius then
								shouldDraw = false
							end
						end
					end
					-- LOS view filter: skip projectiles outside the viewed allyteam's LOS
					if shouldDraw and projLosAlly then
						local ppx, _, ppz = spFunc.GetProjectilePosition(pID)
						if ppx and not spFunc.IsPosInLos(ppx, 0, ppz, projLosAlly) then
							shouldDraw = false
						end
					end
					local ppx, ppz
					if shouldDraw then
						ppx, ppz = DrawProjectile(pID, pDefID)
					end
					-- Count projectiles with trails inside the actual PIP viewport for EMA
					if trailThreshold > 0 then
						if pDefID and (cache.weaponIsMissile[pDefID] or cache.weaponIsPlasma[pDefID]) then
							if not ppx then
								local x, _, z = spFunc.GetProjectilePosition(pID)
								ppx, ppz = x, z
							end
							if ppx and ppx >= worldL and ppx <= worldR and ppz >= worldT and ppz <= worldB then
								visibleThisFrame = visibleThisFrame + 1
							end
						end
					end
					-- Mark this trail as active if it exists (for stale cleanup)
					if cache.missileTrails[pID] or cache.plasmaTrails[pID] or cache.flameBirthTime[pID] then
						activeTrails[pID] = true
					end
				end
				tracy.ZoneEnd()
				if overloadedProjectiles and trailThreshold > 0 then
					visibleThisFrame = math.max(visibleThisFrame, trailThreshold + 1)
				end

				-- Update EMA of visible trail-bearing projectiles for next frame's skip decision
				-- Asymmetric smoothing: fast rise (quick to skip), slow fall (stable re-enable)
				local emaFactor = visibleThisFrame > visibleProjEMA and perfTimers.trailEmaUp or perfTimers.trailEmaDown
				visibleProjEMA = visibleProjEMA + emaFactor * (visibleThisFrame - visibleProjEMA)
			end

			-- Clean up stale missile trails (projectiles that no longer exist)
			tracy.ZoneBeginN("W:PIP:Projectiles:TrailCleanup")
			for pID in pairs(cache.missileTrails) do
				if not activeTrails[pID] then
					cache.missileTrails[pID] = nil
				end
			end
			for pID in pairs(cache.plasmaTrails) do
				if not activeTrails[pID] then
					cache.plasmaTrails[pID] = nil
				end
			end
			for pID in pairs(cache.flameBirthTime) do
				if not activeTrails[pID] then
					cache.flameBirthTime[pID] = nil
					cache.flameSeeds[pID] = nil
				end
			end
			tracy.ZoneEnd()

			-- Draw laser beams, then every batched trail and beam segment
			tracy.ZoneBeginN("W:PIP:Projectiles:LaserBeams")
			DrawLaserBeams()
			gl4Prim.FlushSegments()
			tracy.ZoneEnd()
		end

		-- Draw seismic pings (always visible at any zoom level)
		tracy.ZoneBeginN("W:PIP:Projectiles:SeismicPings")
		DrawSeismicPings()
		tracy.ZoneEnd()

		gl.DepthTest(true)
		gl.Blending(false)
	end

	if histMode then
		glFunc.Texture(false)
		gl.Blending(true)
		gl.DepthTest(false)
		miscState.hist.DrawEffects()
		gl4Prim.FlushSegments()
		gl.DepthTest(true)
		gl.Blending(false)
	end

	local t2 = os.clock()
	perfTimers.projectiles = perfTimers.projectiles + PERF_SMOOTH * ((t2 - t1) - perfTimers.projectiles)
	tracy.ZoneEnd()

	-- Explosions are drawn by the GPU in GL4FlushEffects; here only expiry and the size cap
	tracy.ZoneBeginN("W:PIP:DrawExplosions")
	if config.drawExplosions then
		gl4Prim.explosions.Prepare(histMode)
	end

	glFunc.PopMatrix()

	-- Flush GL4 primitives (circles, quads, lines from projectiles/explosions/beams)
	-- Must happen after PopMatrix since GL4 shaders bypass the matrix stack
	if gl4Prim.enabled then
		gl.Blending(true)
		gl.DepthTest(false)
		glFunc.Texture(false)
		GL4FlushEffects()
		gl.DepthTest(true)
		gl.Blending(false)
	end

	glFunc.Texture(0, false)
	gl.Blending(true)
	gl.DepthMask(false)
	gl.DepthTest(false)

	local t3 = os.clock()
	perfTimers.explosions = perfTimers.explosions + PERF_SMOOTH * ((t3 - t2) - perfTimers.explosions)
	tracy.ZoneEnd()

	-- Command queue drawing is handled by DrawCommandQueuesOverlay (called after this function)
	-- which uses cached waypoints and batched rendering (GL4 or single BeginEnd calls).

	-- A rewound cursor moves with this layer, the live one is drawn every frame
	if histMode then
		pools.DrawCursorGlow(miscState.hist.CursorApi(), config.contentResolutionScale or 1)
	end

	-- Draw icons (GL4 instanced path)
	tracy.ZoneBeginN("W:PIP:DrawIcons")
	local iconRadiusZoomDistMult
	-- Engine icon path: below unitpic zoom levels the engine draws the entire icon layer
	-- in one call; the GL4 pipeline remains for unitpic mode and older engines.
	-- (engineIconsActive is computed at the top of this function, before the unit query)
	gl4Icons.statusBlinks = false -- only DrawStatusTints sets it
	if histMode then
		iconRadiusZoomDistMult = miscState.hist.DrawIcons()
	elseif engineIconsActive then
		-- The engine highlights the local player's selection itself, it only needs a tracked player's
		local trackedPlayerID = interactionState.trackingPlayerID
		local trackedSelectedSet = trackedPlayerID and GetTrackedPlayerSelections(trackedPlayerID)
		iconRadiusZoomDistMult =
			gl4Icons.DrawEngineIcons(checkAllyTeamID, fullview, myAllyTeam, trackedSelectedSet, trackingSet)
	else
		-- Build selection set for GL4 icon rendering (reuse pool table to avoid per-frame allocation)
		local selectedSet
		if interactionState.trackingPlayerID then
			selectedSet = GetTrackedPlayerSelections(interactionState.trackingPlayerID)
		else
			local selUnits2 = cachedSelectedUnits or Spring.GetSelectedUnits()
			local set = pools.selectedSet
			if not set then
				set = {}
				pools.selectedSet = set
			end
			for k in pairs(set) do
				set[k] = nil
			end
			local selCount = #selUnits2
			if selCount > 0 then
				for si = 1, selCount do
					set[selUnits2[si]] = true
				end
				selectedSet = set
			end
		end
		iconRadiusZoomDistMult = GL4DrawIcons(checkAllyTeamID, selectedSet, trackingSet)
	end

	-- Draw commander nametags above icons.
	-- Refresh commander membership first: when no commanders are in view, all the
	-- nametag machinery below (name cache refresh, matrix pops, font passes) skips.
	if
		config.drawComNametags
		and cameraState.zoom >= config.comNametagZoomThreshold
		and miscState.pipCommandersDirty
	then
		miscState.pipCommandersDirty = false
		local pipCommanders = pools.pipCommanders
		if not pipCommanders then
			pipCommanders = {}
			pools.pipCommanders = pipCommanders
		end
		local pipUnits = miscState.pipUnits
		local comDefCache = gl4Icons.unitDefCache
		local comTeamCache = gl4Icons.unitTeamCache
		local localIsCommander = cache.isCommander
		for i = #pipCommanders, 1, -1 do
			pipCommanders[i] = nil
		end
		for i = 1, unitCount do
			local uID = pipUnits[i]
			local dID = comDefCache[uID]
			if dID == nil then
				dID = spFunc.GetUnitDefID(uID)
				if dID then
					comDefCache[uID] = dID
				end
			end
			if dID and localIsCommander[dID] then
				if not comTeamCache[uID] then
					comTeamCache[uID] = spFunc.GetUnitTeam(uID)
				end
				pipCommanders[#pipCommanders + 1] = uID
			end
		end
	end
	if
		config.drawComNametags
		and cameraState.zoom >= config.comNametagZoomThreshold
		and pools.pipCommanders
		and #pools.pipCommanders > 0
	then
		-- Periodic refresh every 5 seconds (catches team color changes, player swaps)
		local nowClock = os.clock()
		if nowClock - comNametagCache.lastRefresh >= 5.0 then
			comNametagCache.dirty = true
			comNametagCache.lastRefresh = nowClock
		end
		-- Rebuild name cache if dirty (player changed, periodic refresh)
		if comNametagCache.dirty then
			comNametagCache.dirty = false
			local tList = Spring.GetTeamList()
			for ti = 1, #tList do
				local tID = tList[ti]
				if tID ~= gaiaTeamID and not scavRaptorTeams[tID] then
					local name
					local luaAI = Spring.GetTeamLuaAI(tID) or ""
					if luaAI ~= "" then
						-- Lua AI team (e.g. Scavengers): use AI display name from game rules
						local aiDisplayName = Spring.GetGameRulesParam("ainame_" .. tID)
						name = BAR.I18N("ui.playersList.aiName", { name = aiDisplayName or luaAI })
					elseif Spring.GetGameRulesParam("ainame_" .. tID) then
						-- Native/C++ AI team (e.g. BARb): no LuaAI, but has ainame_ game rule
						name = BAR.I18N("ui.playersList.aiName", { name = Spring.GetGameRulesParam("ainame_" .. tID) })
					else
						-- Human player: find the best player on this team
						-- Prefer active non-spec, fall back to any non-spec (disconnected), then any player
						local players = Spring.GetPlayerList(tID)
						if players then
							local fallbackName
							for pi = 1, #players do
								local pID = players[pi]
								local pname, active, isspec = Spring.GetPlayerInfo(pID, false)
								if not isspec then
									local resolvedName = (
										WG.playernames
										and WG.playernames.getPlayername
										and WG.playernames.getPlayername(pID)
									) or pname
									if active then
										name = resolvedName
										break
									elseif not fallbackName then
										fallbackName = resolvedName
									end
								end
							end
							if not name then
								name = fallbackName
							end
						end
					end
					if name then
						local tc = teamColors[tID]
						local r, g, b = tc and tc[1] or 1, tc and tc[2] or 1, tc and tc[3] or 1
						-- Same outline rule as the nametags widget
						local isDark = BAR.Utilities.Color.ColorIsDark(r, g, b)
						local oR, oG, oB = 0, 0, 0
						if isDark then
							oR, oG, oB = 1, 1, 1
						end
						comNametagCache[tID] = { name = name, r = r, g = g, b = b, oR = oR, oG = oG, oB = oB }
					else
						comNametagCache[tID] = nil
					end
				end
			end
		end

		-- Draw nametags for visible commanders
		-- Pop the rotation matrix so font text stays upright, then manually rotate positions
		-- to match where the shader placed the icons
		local rot = render.minimapRotation
		local isRotated = (rot ~= 0)
		local rotCos, rotSin, rotCX, rotCY
		if isRotated then
			glFunc.PopMatrix()
			rotCos = math.cos(rot)
			rotSin = math.sin(rot)
			rotCX = (render.dim.l + render.dim.r) * 0.5
			rotCY = (render.dim.b + render.dim.t) * 0.5
		end

		local posX = gl4Icons.cachedPosX
		local posZ = gl4Icons.cachedPosZ
		local engineIconsDrawn = engineIconsActive and not histMode
		local defCache = gl4Icons.unitDefCache
		local teamCache = gl4Icons.unitTeamCache
		local localIsCommander = cache.isCommander
		local localCacheUnitIcon = cache.unitIcon
		local resScale = render.contentScale or 1
		-- Cap icon size for nametag/health bar positioning to match the capped shader icons
		local cappedIconRadius = math.min(
			iconRadiusZoomDistMult,
			gl4Icons.GetIconBaseSize()
				* (mapInfo.mapSizeX * mapInfo.mapSizeZ / 40000) ^ 0.25
				* math.sqrt(0.95)
				* resScale
		)
		local radarWobbleAmp = cappedIconRadius * math.sqrt(math.abs(wtp.scaleX)) * 0.03
		-- When unitpics are shown, icons are rendered larger (unitpicSizeMult + borders).
		-- Precompute the per-icon multiplier and total border size to position nametags correctly.
		local unitpicsActive = gl4Icons.unitpicsActive
			and config.showUnitpics
			and cameraState.targetZoom >= config.unitpicZoomThreshold
		local unitpicBaseMult, unitpicBorderTotal
		if unitpicsActive then
			local zoomFrac =
				math.max(0, (cameraState.zoom - config.unitpicZoomThreshold) / (1 - config.unitpicZoomThreshold))
			unitpicBaseMult = 0.88 + 0.05 * zoomFrac
			local distMult = math.min(math.max(1, 2.2 - (cameraState.zoom * 3.3)), 3)
			unitpicBorderTotal = (3 + 4) * cameraState.zoom * distMult * resScale
		end
		-- Font size scales with zoom: grows when zoomed in, floors at readable minimum
		local zoomFactor = math.sqrt(cameraState.zoom / 0.12) -- 1.0 at threshold, grows with zoom
		local nametagFontSize = math.max(8, math.floor(11 * resScale * zoomFactor))
		-- Fade in over a narrow zoom range so nametags don't pop in
		local fadeStart = config.comNametagZoomThreshold
		local nametagAlpha = math.min(1.0, (cameraState.zoom - fadeStart) / 0.04)

		local nameFont = miscState.nameFont or font
		nameFont:Begin()
		-- Commander membership (pools.pipCommanders) is refreshed above.
		local pipCommanders = pools.pipCommanders
		-- Collect commander positions, draw nametags, and gather health bar data
		-- (health bars only when unitpics are NOT shown, since unitpics have their own)
		local comHealthBars = nil
		if config.drawComHealthBars and not unitpicsActive then
			comHealthBars = pools.comHealthBars
		end
		local comHealthCount = 0
		for i = 1, #pipCommanders do
			local uID = pipCommanders[i]
			local dID = defCache[uID]
			if dID and localIsCommander[dID] then
				local tID = teamCache[uID]
				-- LOS check: determine visibility state (skip units not in LOS or radar)
				local inLos = true
				local inRadar = false
				if histMode then
					local vis = miscState.hist.UnitVisibility(uID)
					inLos = vis == 2
					inRadar = vis == 1
				elseif checkAllyTeamID and tID then
					local unitAllyTeam = teamAllyTeamCache[tID] or spFunc.GetTeamAllyTeamID(tID)
					if unitAllyTeam ~= checkAllyTeamID then
						local losBits = spFunc.GetUnitLosState(uID, checkAllyTeamID, true)
						if not losBits or losBits % 4 < 1 then -- neither LOS (bit 0) nor radar (bit 1)
							inLos = false
							-- skip entirely: no icon drawn, so no nametag/health bar
						else
							inLos = losBits % 2 >= 1 -- bit 0 = LOS_INLOS
							inRadar = not inLos -- in radar but not LOS
						end
					end
				end
				if inLos or inRadar then
					-- GL4 path caches drawn-icon positions; the engine icon path leaves old ones
					-- there, so query the live position then (commanders are few)
					local wx, wz
					if not engineIconsDrawn then
						wx, wz = posX[uID], posZ[uID]
					end
					if not wx then
						local bx, _, bz = spFunc.GetUnitBasePosition(uID)
						wx, wz = bx, bz
					end
					if wx then
						local cx, cy = WorldToPipCoords(wx, wz)
						local iconInfo = localCacheUnitIcon[dID]
						-- When unitpics are active, use the actual rendered outer edge (icon*sizeMult + borders)
						-- instead of the base icon radius, so nametags clear the unitpic frame
						local iconHalf
						if unitpicsActive then
							iconHalf = iconRadiusZoomDistMult * (iconInfo and iconInfo.size or 0.5) * unitpicBaseMult
								+ unitpicBorderTotal
						else
							iconHalf = cappedIconRadius * (iconInfo and iconInfo.size or 0.5)
						end
						-- Rotate the icon center to match where the shader placed it
						-- Radar wobble must be applied BEFORE rotation to match shader order
						if inRadar then
							local phase = (uID * 0.37) % 6.2832
							cx = cx + math.sin(gameTime * 3.0 + phase) * radarWobbleAmp
							cy = cy + math.cos(gameTime * 2.7 + phase * 1.3) * radarWobbleAmp
						end
						if isRotated then
							local dx, dy = cx - rotCX, cy - rotCY
							cx = rotCX + dx * rotCos - dy * rotSin
							cy = rotCY + dx * rotSin + dy * rotCos
						end
						-- Draw nametag above icon (always, including radar blips)
						local entry = tID and comNametagCache[tID]
						-- For scav/raptor commanders: no cache entry, but still show a name
						local displayName
						if cache.isDecoyCommander[dID] then
							if cache.isScavCommander[dID] then
								displayName = BAR.I18N("units.scavDecoyCommanderNameTag")
							else
								displayName = BAR.I18N("units.decoyCommanderNameTag")
							end
						elseif cache.isScavCommander[dID] then
							displayName = BAR.I18N("units.scavCommanderNameTag")
						elseif entry then
							displayName = entry.name
						end
						if displayName then
							local nameY = cy + iconHalf + nametagFontSize * 0.35
							if entry then
								nameFont:SetTextColor(entry.r, entry.g, entry.b, nametagAlpha)
								nameFont:SetOutlineColor(entry.oR, entry.oG, entry.oB, nametagAlpha)
							else
								-- Fallback color for scav/raptor teams without cache entry
								local tc = teamColors[tID]
								local r, g, b = tc and tc[1] or 1, tc and tc[2] or 1, tc and tc[3] or 1
								local isDark = BAR.Utilities.Color.ColorIsDark(r, g, b)
								nameFont:SetTextColor(r, g, b, nametagAlpha)
								nameFont:SetOutlineColor(
									isDark and 1 or 0,
									isDark and 1 or 0,
									isDark and 1 or 0,
									nametagAlpha
								)
							end
							nameFont:Print(displayName, cx, nameY, nametagFontSize, "con")
						end
						-- Collect health bar data (only when in actual LOS, not radar)
						if comHealthBars and inLos then
							local hp, maxHP
							if histMode then
								hp, maxHP = miscState.hist.UnitHealth(uID), 100
							else
								hp, maxHP = spFunc.GetUnitHealth(uID)
							end
							if hp and maxHP and maxHP > 0 then
								local hpFrac = hp / maxHP
								if hpFrac < 0.99 then
									comHealthCount = comHealthCount + 1
									local hb = comHealthBars[comHealthCount]
									if not hb then
										hb = {}
										comHealthBars[comHealthCount] = hb
									end
									hb.cx = cx
									hb.cy = cy
									hb.half = iconHalf
									hb.frac = hpFrac
								end
							end
						end
					end
				end -- inLos or inRadar
			end
		end
		nameFont:End()

		-- Draw commander health bars below icons (matches unitpic health bar style)
		if comHealthCount > 0 then
			glFunc.Texture(false)
			for hi = 1, comHealthCount do
				local hb = comHealthBars[hi]
				local barW = hb.half * 0.78
				local barH = math.max(1, hb.half * 0.18)
				local barY = hb.cy - hb.half + (hb.half * 2) - barH * 1.5
				local outl = math.max(1, barH * 0.45)
				-- Outline (black border)
				glFunc.Color(0, 0, 0, 0.9 * nametagAlpha)
				pools.scratchQuad.x1 = hb.cx - barW - outl
				pools.scratchQuad.y1 = barY - outl
				pools.scratchQuad.x2 = hb.cx + barW + outl
				pools.scratchQuad.y2 = barY + barH + outl
				glFunc.BeginEnd(GL.QUADS, DrawScratchQuad)
				-- Background (dark gray, blinks red when health <= 30%)
				local bgR, bgG, bgB = 0.25, 0.25, 0.25
				if hb.frac <= 0.30 then
					-- Intensity scales from 0.15 at 30% to 0.30 at 0%, blinks via sin wave
					local urgency = 0.3 + (1 - hb.frac / 0.30) * 0.3
					local blink = (math.sin(gameTime * 11.0) * 0.5 + 0.5) -- 0..1 pulsing
					bgR = 0.11 + urgency * blink
				end
				glFunc.Color(bgR, bgG, bgB, 0.8 * nametagAlpha)
				pools.scratchQuad.x1 = hb.cx - barW
				pools.scratchQuad.y1 = barY
				pools.scratchQuad.x2 = hb.cx + barW
				pools.scratchQuad.y2 = barY + barH
				glFunc.BeginEnd(GL.QUADS, DrawScratchQuad)
				-- Fill: green→yellow→red gradient
				local hr = hb.frac < 0.5 and 1.0 or (1.0 - (hb.frac - 0.5) * 2)
				local hg = hb.frac > 0.5 and 1.0 or (hb.frac * 2)
				local fillW = barW * 2 * hb.frac - barW
				glFunc.Color(hr, hg, 0, 0.9 * nametagAlpha)
				pools.scratchQuad.x1 = hb.cx - barW
				pools.scratchQuad.y1 = barY
				pools.scratchQuad.x2 = hb.cx + fillW
				pools.scratchQuad.y2 = barY + barH
				glFunc.BeginEnd(GL.QUADS, DrawScratchQuad)
			end
			glFunc.Color(1, 1, 1, 1)
		end
		if comHealthBars then
			for i = comHealthCount + 1, #comHealthBars do
				comHealthBars[i] = nil
			end
		end

		-- Re-push rotation matrix for subsequent drawing
		if isRotated then
			glFunc.PushMatrix()
			glFunc.Translate(rotCX, rotCY, 0)
			glFunc.Rotate(rot * 180 / math.pi, 0, 0, 1)
			glFunc.Translate(-rotCX, -rotCY, 0)
		end
	end

	local t4 = os.clock()
	perfTimers.icons = perfTimers.icons + PERF_SMOOTH * ((t4 - t3) - perfTimers.icons)
	tracy.ZoneEnd()

	-- Explosion overlay: re-render explosions on top of icons with additive blend
	-- This creates a "units engulfed in fire" effect using a single soft glow per explosion
	-- Skip under high workload to save GPU time
	if config.explosionOverlay and config.drawExplosions and perfTimers.itemCount < 800 then
		local exRing = gl4Prim.explosions.OverlayTarget(histMode)
		if exRing then
			gl4Prim.explosions.DrawOverlay(exRing, histMode, config.explosionOverlayAlpha)
		end
	end

	-- Draw ally cursors (legacy ring style, above units/icons)
	if
		config.showTrackedPlayerCursor
		and not config.trackedPlayerCursorGroundGlow
		and WG.allycursors
		and WG.allycursors.getCursor
		and interactionState.trackingPlayerID
	then
		local cursorApi = histMode and miscState.hist.CursorApi() or WG.allycursors
		local cursor, isNotIdle = cursorApi.getCursor(interactionState.trackingPlayerID)
		if cursor and isNotIdle then
			local wx, wz = cursor[1], cursor[3]
			local cx, cy = WorldToPipCoords(wx, wz)
			local opacity = cursor[7] or 1

			-- Get player's team color
			local _, _, _, teamID = spFunc.GetPlayerInfo(interactionState.trackingPlayerID, false)
			if teamID then
				local r, g, b = Spring.GetTeamColor(teamID)
				-- Scale cursor size: larger at low zoom, stays reasonable at high zoom
				local resScale = config.contentResolutionScale or 1
				local cursorSize = render.vsy * 0.0065 * resScale * config.playerCursorScale
				-- Draw crosshair lines to PIP boundaries (stop at cursor edge)
				--glFunc.Color(r*1.5+0.5, g*1.5+0.5, b*1.5+0.5, 0.08)
				--glFunc.LineWidth(render.vsy / 600)
				-- glFunc.BeginEnd(glConst.LINES, function()
				-- 	-- Horizontal line (left to cursor)
				-- 	glFunc.Vertex(0, cy)
				-- 	glFunc.Vertex(cx - cursorSize, cy)
				-- 	-- Horizontal line (cursor to right)
				-- 	glFunc.Vertex(cx + cursorSize, cy)
				-- 	glFunc.Vertex(render.dim.r - render.dim.l, cy)
				-- 	-- Vertical line (bottom to cursor)
				-- 	glFunc.Vertex(cx, 0)
				-- 	glFunc.Vertex(cx, cy - cursorSize)
				-- 	-- Vertical line (cursor to top)
				-- 	glFunc.Vertex(cx, cy + cursorSize)
				-- 	glFunc.Vertex(cx, render.dim.t - render.dim.b)
				-- end)

				-- Draw cursor as broken circle (4 arcs with 4 gaps)
				-- Each arc is 1/8 of circle, each gap is 1/8 of circle
				-- Arcs centered at top (90°), right (0°), bottom (270°), left (180°)
				local segments = 24
				local arcs = pools.cursorArcRanges

				-- Draw black outline first (thicker)
				glFunc.Color(0, 0, 0, 0.66)
				glFunc.LineWidth((render.vsy / 500 + 2) * resScale)
				for _, arc in ipairs(arcs) do
					pools.scratchArc.start = arc[1]
					pools.scratchArc.finish = arc[2]
					pools.scratchArc.segments = math.floor(segments / 8)
					pools.scratchArc.cx = cx
					pools.scratchArc.cy = cy
					pools.scratchArc.radius = cursorSize
					glFunc.BeginEnd(GL.LINE_STRIP, DrawScratchArc)
				end

				-- Draw colored arcs on top
				glFunc.Color((r * 1.3) + 0.66, (g * 1.3) + 0.66, (b * 1.3) + 0.66, 1)
				glFunc.LineWidth((render.vsy / 500) * resScale)
				for _, arc in ipairs(arcs) do
					pools.scratchArc.start = arc[1]
					pools.scratchArc.finish = arc[2]
					pools.scratchArc.segments = math.floor(segments / 8)
					pools.scratchArc.cx = cx
					pools.scratchArc.cy = cy
					pools.scratchArc.radius = cursorSize
					glFunc.BeginEnd(GL.LINE_STRIP, DrawScratchArc)
				end
				glFunc.LineWidth(1.0)
			end
		end
	end

	-- Draw build previews
	-- NOTE: build preview is not drawn here because render.dim is overridden
	-- in the R2T context (0,0,uW,uH), causing the mouse bounds check and
	-- PipToWorldCoords to produce wrong results. Build preview is drawn
	-- at full frame rate in DrawScreen via DrawBuildCursorWithRotation instead.
	local mx, my = spFunc.GetMouseState()
	-- live build plans have no place in a rewound frame
	if not histMode then
		DrawBuildDragPreview(iconRadiusZoomDistMult)
		DrawQueuedBuilds(iconRadiusZoomDistMult, cachedSelectedUnits)
	end

	glFunc.LineWidth(1.0)
	gl.Scissor(false)

	-- Update total timer and item count
	local tEnd = os.clock()
	perfTimers.total = perfTimers.total + PERF_SMOOTH * ((tEnd - t0) - perfTimers.total)
	perfTimers.itemCount = unitCount
		+ gl4Prim.explosions.AliveCount()
		+ (miscState.pipFeatures and #miscState.pipFeatures or 0)

	-- Debug echo every 2 seconds
	if config.showPipTimers and tEnd - perfTimers.lastEchoTime > 2.0 then
		perfTimers.lastEchoTime = tEnd
		Spring.Echo(
			string.format(
				"[PIP%d] total=%.1fms  feat=%.2fms  proj=%.2fms  expl=%.2fms  icons=%.2fms  items=%d",
				pipNumber,
				perfTimers.total * 1000,
				perfTimers.features * 1000,
				perfTimers.projectiles * 1000,
				perfTimers.explosions * 1000,
				perfTimers.icons * 1000,
				perfTimers.itemCount
			)
		)
		Spring.Echo(
			string.format(
				"  icons: ghost=%.2fms  keysort=%.2fms  sort=%.2fms  process=%.2fms  upload=%.2fms  draw=%.2fms  unitpics=%.2fms  vboReuse=%.0f%%",
				perfTimers.icGhost * 1000,
				perfTimers.icKeysort * 1000,
				perfTimers.icSort * 1000,
				perfTimers.icProcess * 1000,
				perfTimers.icUpload * 1000,
				perfTimers.icDraw * 1000,
				perfTimers.icUnitpics * 1000,
				perfTimers.icVboReuse * 100
			)
		)
		Spring.Echo(
			string.format(
				"    process: bldg=%.2fms(%d)  slowMob=%.2fms(%d)  fastMob=%.2fms(%d)",
				perfTimers.icProcBldg * 1000,
				perfTimers.icProcBldgN,
				perfTimers.icProcSlowMobile * 1000,
				perfTimers.icProcSlowMobileN,
				perfTimers.icProcMobile * 1000,
				perfTimers.icProcMobileN
			)
		)
	end
	tracy.ZoneEnd()
end

-- Helper function to render PIP contents (units, features, ground, command queues)
-- Helper function to determine if LOS overlay should be shown and which allyteam to use
local function ShouldShowLOS()
	local myAllyTeam = Spring.GetLocalAllyTeamID()
	local mySpec, fullview = Spring.GetSpectatingState()

	-- If tracking a player's camera, use their allyteam (priority over LOS view)
	if interactionState.trackingPlayerID then
		local _, _, isSpec, teamID = spFunc.GetPlayerInfo(interactionState.trackingPlayerID, false)
		if teamID then
			local allyTeamID = Spring.GetTeamAllyTeamID(teamID)
			-- Always return the tracked player's allyteam for LOS generation
			-- Even without fullview, we can manually generate their LOS at this location
			return true, allyTeamID
		end
	end

	-- If LOS view is manually enabled via button, use the locked allyteam (after checking player tracking)
	if state.losViewEnabled and state.losViewAllyTeam then
		-- Verify we can actually view this ally team's LOS
		-- Spectators with fullview can see any ally team, otherwise only current ally team
		if fullview or state.losViewAllyTeam == myAllyTeam then
			return true, state.losViewAllyTeam
		else
			-- Can't view this ally team anymore, disable LOS view
			state.losViewEnabled = false
			state.losViewAllyTeam = nil
		end
	end

	-- If not a spectator, show LOS for our own allyteam
	if not mySpec then
		return true, myAllyTeam
	end

	-- Spectators without fullview should see LOS for their current view
	if mySpec and not fullview then
		return true, myAllyTeam
	end

	-- Spectators with fullview don't need LOS overlay
	return false, nil
end

-- the rewind shows the overlay of the perspective the data was recorded from when the live
-- view has none (a fullview spectator looking at what was recorded as a player)
function miscState.hist.LosView()
	local show, ally = ShouldShowLOS()
	local hist = miscState.hist
	if not show and hist.mode and hist.ready and hist.view then
		local rec = hist.view.recAlly
		if rec and rec >= 0 then
			return true, rec
		end
	end
	return show, ally
end

-- Helper function to get the normalized water/lava threshold for the heightmap shader
-- Returns the water/lava surface level in elmos for the heightmap shader
-- On lava maps, does a lazy read from the game rule if not yet known
local function GetWaterLevel()
	-- Prefer tide-adjusted level from shared WG (whether from gadget push or local computation)
	local lrs = mapInfo.lavaRenderState
	if lrs and lrs.level then
		return lrs.level
	end
	if mapInfo.dynamicWaterLevel then
		return mapInfo.dynamicWaterLevel
	end
	-- Lazy fallback: try reading game rule on first use (covers the gap between
	-- widget init and the first Update() poll, avoiding wrong waterLevel=0 on lava maps)
	if mapInfo.isLava then
		local level = Spring.GetGameRulesParam("lavaLevel")
		if level and level ~= -99999 then
			mapInfo.dynamicWaterLevel = level
			return level
		end
	end
	return 0
end

-- Get heat distortion values from shared WG state
local function GetLavaHeatDistort()
	local lrs = mapInfo.lavaRenderState
	if lrs then
		return lrs.heatDistortX, lrs.heatDistortZ
	end
	return 0, 0
end

-- Update lava render state locally (called per render of the lava, replicates gadget's computations)
-- This ensures animation works even without the gadget modification.
-- If the gadget IS modified and pushing data, those values take priority (gadgetPushed flag).
local function UpdateLavaRenderState()
	local lrs = mapInfo.lavaRenderState
	if not lrs or lrs.gadgetPushed then
		return
	end -- gadget is handling it

	-- Compute tide-adjusted level (same formula as gadget's GameFrame)
	local baseLavaLevel = Spring.GetGameRulesParam("lavaLevel")
	if baseLavaLevel and baseLavaLevel ~= -99999 then
		local gameFrame = Spring.GetGameFrame()
		local tidePeriod = mapInfo.lavaTidePeriod or 200
		local tideAmplitude = mapInfo.lavaTideAmplitude or 2
		lrs.level = math.sin(gameFrame / tidePeriod) * tideAmplitude + baseLavaLevel
	end

	-- Compute heat distortion (as gadget's DrawWorldPreUnit, by the time passed instead of per draw frame)
	local now = os.clock()
	local passed = math.min(now - (lrs.lastTime or now), 0.25)
	lrs.lastTime = now
	local _, _, isPaused = Spring.GetGameSpeed()
	if not isPaused then
		local camX, camY, camZ = Spring.GetCameraDirection()
		local camvlength = math.sqrt(camX * camX + camZ * camZ + 0.01)
		lrs.heatDistortX = lrs.heatDistortX - camX / camvlength * passed
		lrs.heatDistortZ = lrs.heatDistortZ - camZ / camvlength * passed
	end
end

-- Set the per-render water shader uniforms and bind its textures. Map-static uniforms
-- (colors, lava/bumpwater parameters, sampler indices) are baked into the program once
-- at creation — this used to be ~30 GetUniformLocation string lookups per render.
-- Caller must have the shader active (gl.UseShader(shaders.water)).
-- (field on shaders, not a file local: the main chunk is at Lua's 200-local limit)
shaders.SetWaterDynamicUniforms = function()
	local locs = shaders.waterLocs
	gl.UniformFloat(locs.waterLevel, GetWaterLevel())
	gl.UniformFloat(locs.gameFrames, Spring.GetGameFrame())
	gl.UniformFloat(locs.sunDirY, select(2, gl.GetSun("pos")))
	local lavaHdx, lavaHdz = GetLavaHeatDistort()
	gl.UniformFloat(locs.heatDistortX, lavaHdx)
	gl.UniformFloat(locs.heatDistortZ, lavaHdz)
	glFunc.Texture(0, "$heightmap")
	if mapInfo.lavaDiffuseEmitTex then
		glFunc.Texture(1, mapInfo.lavaDiffuseEmitTex)
	end
	if mapInfo.lavaDistortionTex then
		glFunc.Texture(2, mapInfo.lavaDistortionTex)
	end
end

-- Helper function to draw water and LOS overlays
local function DrawWaterAndLOSOverlays()
	-- Update lava animation state (tide level + heat distortion) locally
	if mapInfo.isLava then
		UpdateLavaRenderState()
	end

	-- Draw water overlay using shader
	if mapInfo.hasWater and shaders.water then
		gl.UseShader(shaders.water)
		shaders.SetWaterDynamicUniforms()

		-- Draw water overlay
		glFunc.Color(1, 1, 1, 1)
		glFunc.BeginEnd(glConst.QUADS, GroundTextureVertices)

		glFunc.Texture(0, false)
		if mapInfo.lavaDiffuseEmitTex then
			glFunc.Texture(1, false)
		end
		if mapInfo.lavaDistortionTex then
			glFunc.Texture(2, false)
		end
		gl.UseShader(0)
	end

	-- Restore separate blend for alpha (maintains correct alpha accumulation in R2T FBOs)
	gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
	gl.BlendFuncSeparate(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA, GL.ONE, GL.ONE_MINUS_SRC_ALPHA)

	-- Draw LOS darkening overlay
	local shouldShowLOS = miscState.hist.LosView()
	if config.showLosOverlay and shouldShowLOS and pipR2T.losTex and gameHasStarted then
		-- Only use scissor test if not rotated (scissor doesn't work with rotation)
		if render.minimapRotation == 0 then
			-- Calculate scissor coordinates to only show the visible map portion
			local scissorL = math.floor(math.max(render.ground.view.l, render.dim.l))
			local scissorR = math.ceil(math.min(render.ground.view.r, render.dim.r))
			local scissorB = math.floor(math.max(render.ground.view.b, render.dim.b))
			local scissorT = math.ceil(math.min(render.ground.view.t, render.dim.t))

			if scissorR > scissorL and scissorT > scissorB then
				-- Enable scissor test to clip to visible map area
				gl.Scissor(scissorL, scissorB, scissorR - scissorL, scissorT - scissorB)
			end
		end

		-- Draw LOS texture using engine-like reverse-subtract blending
		-- result_rgb = dst_rgb - src_rgb (subtractive darkening, like engine's additive-bias)
		-- result_alpha = dst_alpha (preserve FBO alpha)
		gl.BlendEquationSeparate(GL.FUNC_REVERSE_SUBTRACT, GL.FUNC_ADD)
		gl.BlendFuncSeparate(GL.ONE, GL.ONE, GL.ZERO, GL.ONE)
		glFunc.Color(1, 1, 1, 0)
		glFunc.Texture(pipR2T.losTex)

		-- Draw full-screen quad with map texture coordinates
		glFunc.BeginEnd(GL.QUADS, function()
			glFunc.TexCoord(render.ground.coord.l, render.ground.coord.b)
			glFunc.Vertex(render.ground.view.l, render.ground.view.b)
			glFunc.TexCoord(render.ground.coord.r, render.ground.coord.b)
			glFunc.Vertex(render.ground.view.r, render.ground.view.b)
			glFunc.TexCoord(render.ground.coord.r, render.ground.coord.t)
			glFunc.Vertex(render.ground.view.r, render.ground.view.t)
			glFunc.TexCoord(render.ground.coord.l, render.ground.coord.t)
			glFunc.Vertex(render.ground.view.l, render.ground.view.t)
		end)

		glFunc.Texture(false)
		-- Restore normal blend equation and separate alpha blend for R2T FBOs
		gl.BlendEquation(GL.FUNC_ADD)
		gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
		gl.BlendFuncSeparate(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA, GL.ONE, GL.ONE_MINUS_SRC_ALPHA)

		if render.minimapRotation == 0 then
			gl.Scissor(false) -- Disable scissor test
		end
	end
end

-- Draw callbacks for map drawing segments (state is prepared by DrawMapLines).
pools.DrawMapLineSegments = function()
	local lines = miscState.mapLines
	local shadowPass = pools.mapLineShadowPass
	for i = 1, #lines do
		local line = lines[i]
		if line.shouldDraw then
			if shadowPass then
				glFunc.Color(0, 0, 0, line.alpha * 0.55)
			else
				glFunc.Color(line.r, line.g, line.b, line.alpha)
			end
			glFunc.Vertex(line.sx1, line.sy1)
			glFunc.Vertex(line.sx2, line.sy2)
		end
	end
end

pools.ReleaseMapLine = function(line)
	local pool = miscState.mapLinePool
	pool[#pool + 1] = line
end

pools.DrawMapLines = function()
	local lines = miscState.mapLines
	if not config.showMapDrawings or #lines == 0 then
		return
	end

	local shouldShowLOS, losAllyTeam = ShouldShowLOS()
	local filterByAllyTeam = shouldShowLOS and losAllyTeam ~= nil
	local currentTime = os.clock()
	local duration = config.mapDrawingDuration
	local fadeDuration = math.min(1, duration)
	local useGL4 = gl4Prim.enabled and gl4Prim.mapLines.vbo and gl4Prim.lineShader
	local resScale = render.contentScale or 1
	local lineWidth = math.max(1, 2 * render.widgetScale * resScale)
	if useGL4 then
		local filterKey = filterByAllyTeam and losAllyTeam or -1
		local needsRebuild = miscState.mapLinesDirty
			or miscState.mapLinesLastFilterKey ~= filterKey
			or currentTime >= miscState.mapLinesNextUpdateTime
		local lineBatch = gl4Prim.mapLines

		if needsRebuild then
			local lineData = lineBatch.data
			local vertexCount = 0
			local nextUpdateTime = math.huge
			local i = 1
			local n = #lines

			while i <= n do
				local line = lines[i]
				local expireTime = line.time + duration
				if currentTime >= expireTime then
					lines[i] = lines[n]
					lines[n] = nil
					n = n - 1
					pools.ReleaseMapLine(line)
				else
					if expireTime < nextUpdateTime then
						nextUpdateTime = expireTime
					end

					if not filterByAllyTeam or teamAllyTeamCache[line.teamID] == losAllyTeam then
						local teamColor = teamColors[line.teamID]
						local r, g, b
						if teamColor then
							r, g, b = teamColor[1], teamColor[2], teamColor[3]
						else
							r, g, b = Spring.GetTeamColor(line.teamID)
						end
						local off = vertexCount * gl4Prim.LINE_STEP
						lineData[off + 1] = line.x1
						lineData[off + 2] = line.z1
						lineData[off + 3] = r
						lineData[off + 4] = g
						lineData[off + 5] = b
						lineData[off + 6] = line.time
						lineData[off + 7] = line.x2
						lineData[off + 8] = line.z2
						lineData[off + 9] = r
						lineData[off + 10] = g
						lineData[off + 11] = b
						lineData[off + 12] = line.time
						vertexCount = vertexCount + 2
					end
					i = i + 1
				end
			end

			lineBatch.count = vertexCount
			if vertexCount > 0 then
				lineBatch.vbo:Upload(lineData, nil, 0, 1, vertexCount * gl4Prim.LINE_STEP)
			end
			miscState.mapLinesDirty = false
			miscState.mapLinesLastFilterKey = filterKey
			if nextUpdateTime < currentTime + gl4Prim.MAP_LINE_CLEANUP_INTERVAL then
				nextUpdateTime = currentTime + gl4Prim.MAP_LINE_CLEANUP_INTERVAL
			end
			miscState.mapLinesNextUpdateTime = nextUpdateTime
		end

		local vertexCount = lineBatch.count
		if vertexCount == 0 then
			return
		end

		local pipWidth = render.dim.r - render.dim.l
		local pipHeight = render.dim.t - render.dim.b
		local savedOffX, savedOffZ = wtp.offsetX, wtp.offsetZ
		wtp.offsetX = savedOffX - render.dim.l
		wtp.offsetZ = savedOffZ - render.dim.b
		gl.Viewport(render.dim.l, render.dim.b, pipWidth, pipHeight)
		gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
		GL4SetPrimUniforms(gl4Prim.lineShader, gl4Prim.lineUniformLocs)
		gl.UniformFloat(gl4Prim.lineUniformLocs.mapLineFade, 1, currentTime, duration)

		gl.UniformFloat(gl4Prim.lineUniformLocs.colorMul, 0, 0, 0, 0.55)
		glFunc.LineWidth(lineWidth + 2)
		lineBatch.vao:DrawArrays(GL.LINES, vertexCount)
		gl.UniformFloat(gl4Prim.lineUniformLocs.colorMul, 1, 1, 1, 1)
		glFunc.LineWidth(lineWidth)
		lineBatch.vao:DrawArrays(GL.LINES, vertexCount)

		gl.UseShader(0)
		wtp.offsetX, wtp.offsetZ = savedOffX, savedOffZ
		gl.Viewport(0, 0, render.vsx, render.vsy)
		glFunc.LineWidth(1)
		return
	end

	local anyVisible = false
	local i = 1
	local n = #lines
	while i <= n do
		local line = lines[i]
		local age = currentTime - line.time
		if age >= duration then
			lines[i] = lines[n]
			lines[n] = nil
			n = n - 1
			pools.ReleaseMapLine(line)
		else
			line.shouldDraw = not filterByAllyTeam or teamAllyTeamCache[line.teamID] == losAllyTeam
			if line.shouldDraw then
				line.sx1 = wtp.offsetX + line.x1 * wtp.scaleX
				line.sy1 = wtp.offsetZ + line.z1 * wtp.scaleZ
				line.sx2 = wtp.offsetX + line.x2 * wtp.scaleX
				line.sy2 = wtp.offsetZ + line.z2 * wtp.scaleZ
				local minX = line.sx1 < line.sx2 and line.sx1 or line.sx2
				local maxX = line.sx1 > line.sx2 and line.sx1 or line.sx2
				local minY = line.sy1 < line.sy2 and line.sy1 or line.sy2
				local maxY = line.sy1 > line.sy2 and line.sy1 or line.sy2
				line.shouldDraw = maxX >= render.dim.l
					and minX <= render.dim.r
					and maxY >= render.dim.b
					and minY <= render.dim.t
				if line.shouldDraw then
					local teamColor = teamColors[line.teamID]
					if teamColor then
						line.r, line.g, line.b = teamColor[1], teamColor[2], teamColor[3]
					else
						line.r, line.g, line.b = Spring.GetTeamColor(line.teamID)
					end
					line.alpha = age > duration - fadeDuration and 0.85 * (duration - age) / fadeDuration or 0.85
					anyVisible = true
				end
			end
			i = i + 1
		end
	end

	if not anyVisible then
		return
	end

	glFunc.Texture(false)
	pools.mapLineShadowPass = true
	glFunc.LineWidth(lineWidth + 2)
	glFunc.BeginEnd(GL.LINES, pools.DrawMapLineSegments)
	pools.mapLineShadowPass = false
	glFunc.LineWidth(lineWidth)
	glFunc.BeginEnd(GL.LINES, pools.DrawMapLineSegments)
	glFunc.LineWidth(1)
	glFunc.Color(1, 1, 1, 1)
end

-- The map marker's shader: one quad per marker, with the brackets, their backing, core and echoes worked
-- out per pixel, so the echo count costs the CPU nothing. config.mapMarker is baked in as constants.
function shaders.CreateMapMarker()
	local cfg = config.mapMarker
	local rest = math.max(1, cfg.size)
	local start = cfg.startSize / rest
	local burstTime = math.max(0.01, cfg.burstTime)
	local dipDepth = math.max(0, 1 - cfg.dipSize / rest)
	-- the dip goes on down at the speed the burst ends with (0.4638: that curve's slope there)
	local dipTime = math.max(0.0001, dipDepth / math.max(0.01, 0.4638 * math.abs(start - 1) / burstTime))
	local shrinkTime = math.max(0.01, cfg.shrinkTime)
	local echoes = math.max(0, math.min(64, math.floor(cfg.echoes)))
	local bounceRate = math.max(0, cfg.bounceRate)
	local bounceSettle = math.max(0.01, cfg.bounceSettle)
	-- the beats start once the bounces are down to 5% of the size
	local beatStart = burstTime + dipTime + (dipDepth > 0.05 and math.log(dipDepth / 0.05) / bounceSettle or 0)
	if cfg.beatTime <= 0 then
		beatStart = math.huge
	end
	local constants = {
		REST_SIZE = rest,
		END_SIZE = cfg.endSize / rest,
		BURST_TIME = burstTime,
		DIP_DEPTH = dipDepth,
		DIP_TIME = dipTime,
		BOUNCE_RATE = bounceRate,
		BOUNCE_SETTLE = bounceSettle,
		BOUNCE_LIGHT = dipDepth > 0 and math.max(0, cfg.bounceLight) / dipDepth or 0,
		BEAT_START = math.min(beatStart, 1000000),
		BEAT_TIME = math.max(0.1, cfg.beatTime),
		BEAT_SWELL = cfg.beatSwell,
		BEAT_LIGHT = cfg.beatLight,
		BEAT_REACH = cfg.beatReach,
		BEAT_ALPHA = cfg.beatAlpha,
		BEAT_TRAIL = cfg.beatTrail,
		SHRINK_START = cfg.lifetime - shrinkTime,
		SHRINK_TIME = shrinkTime,
		TURN = math.rad(cfg.turn),
		TURN_SETTLE = cfg.turnSettle,
		LINE_HALF = cfg.thickness * 0.5,
		BACKING = cfg.backing,
		ARM_END = 1 - 2 * cfg.armLength,
		CORE_WIDTH = cfg.coreWidth,
		CORE_ON = cfg.coreWidth > 0 and 1 or 0,
		CORE_LIGHT = cfg.coreLight,
		ECHO_LAG = cfg.echoLag,
		ECHO_ALPHA = cfg.echoAlpha,
	}
	local defines = { string.format("#define ECHOES %d\n", echoes) }
	for name, value in pairs(constants) do
		defines[#defines + 1] = string.format("#define %s (%.6f)\n", name, value)
	end

	shaders.mapMarker = gl.CreateShader({
		vertex = [[
			varying vec4 markerColor;
			varying vec4 markerData;
			void main() {
				markerColor = gl_Color;
				markerData = gl_MultiTexCoord0;
				gl_Position = gl_ModelViewProjectionMatrix * gl_Vertex;
			}
		]],
		fragment = table.concat(defines) .. [[
			uniform vec3 scales; // x: sizes, y: line widths, z: the size it starts at (1 = at rest)
			varying vec4 markerColor;
			varying vec4 markerData; // xy: px from the marker's middle, z: age, w: echoes on

			// the bounces out of the dip: in and out past the size at rest, dying down
			float bounceAt(float age) {
				float t = max(0.0, age - BURST_TIME - DIP_TIME);
				return -DIP_DEPTH * exp(-BOUNCE_SETTLE * t) * cos(BOUNCE_RATE * t);
			}

			// how far into the current beat, 0 to 1 (0 before the first)
			float beatProgress(float age) {
				return fract(max(0.0, age - BEAT_START) / BEAT_TIME);
			}

			// strength of a beat: up in a moment, slower down
			float beatAt(float age) {
				float p = beatProgress(age);
				return min(p / 0.08, 1.0) * exp(-6.0 * max(0.0, p - 0.08));
			}

			// size at an age, relative to the size at rest: burst, dip, bounces, shrink
			float sizeAt(float age) {
				if (age < BURST_TIME) {
					float p = age / BURST_TIME;
					return 1.0 + (scales.z - 1.0) * exp(-1.4 * p) * (3.0 * cos(0.8411 * p) - 2.0);
				}
				if (age < BURST_TIME + DIP_TIME) {
					return 1.0 - DIP_DEPTH * (age - BURST_TIME) / DIP_TIME;
				}
				float u = clamp((age - SHRINK_START) / SHRINK_TIME, 0.0, 1.0);
				return 1.0 + bounceAt(age) - (1.0 - END_SIZE) * u * u;
			}

			// the marker as it was at an age: xy = the pixel in its turned frame, folded into one corner,
			// z = its half size
			vec3 placed(vec2 p, float age) {
				float angle = TURN * (1.0 - exp(-TURN_SETTLE * age));
				float c = cos(angle);
				float s = sin(angle);
				return vec3(abs(vec2(c * p.x + s * p.y, c * p.y - s * p.x)), REST_SIZE * scales.x * sizeAt(age));
			}

			// how much of the pixel the brackets cover, for lines of this half width; tip moves the arms' ends
			float covered(vec3 at, float width, float tip) {
				float outer = at.z + width;
				float inner = max(0.0, at.z - width);
				float armEnd = min(at.z * ARM_END + tip, inner);
				float reach = max(at.x, at.y);
				float dist = max(max(reach - outer, inner - reach), armEnd - min(at.x, at.y));
				return clamp(0.5 - dist, 0.0, 1.0);
			}

			void main() {
				float age = markerData.z;
				float beat = beatAt(age);
				vec2 p = markerData.xy / (1.0 + BEAT_SWELL * beat);
				float lineHalf = LINE_HALF * scales.y;
				vec3 rgb = vec3(0.0); // premultiplied
				float alpha = 0.0;

				// fainter copies trail the motion, as the engine's minimap pings do
				if (markerData.w > 0.5) {
					for (int k = ECHOES; k >= 1; k--) {
						float echoAge = age - float(k) * ECHO_LAG;
						if (echoAge > 0.0) {
							float echo = covered(placed(p, echoAge), lineHalf, lineHalf) * markerColor.a * ECHO_ALPHA / float(k);
							rgb = rgb * (1.0 - echo) + markerColor.rgb * echo;
							alpha = alpha * (1.0 - echo) + echo;
						}
					}
				}

				vec3 at = placed(p, age);

				// the wave a beat sends out: thins and fades on its way, with a glow back to the marker
				float run = beatProgress(age);
				if (run > 0.0) {
					float left = 1.0 - run;
					float copyHalf = lineHalf * (0.4 + 0.6 * left);
					vec3 copyAt = vec3(at.xy, at.z * (1.0 + BEAT_REACH * (1.0 - left * left)));
					float reach = max(at.x, at.y);
					float beside = max(max(at.z - reach, reach - copyAt.z), reach * ARM_END + copyHalf - min(at.x, at.y));
					float way = clamp((reach - at.z) / max(copyAt.z - at.z, 1.0), 0.0, 1.0);
					float trail = clamp(0.5 - beside, 0.0, 1.0) * BEAT_TRAIL * (1.0 - 0.7 * way);
					float copy = max(covered(copyAt, copyHalf, copyHalf), trail) * markerColor.a * BEAT_ALPHA * left;
					rgb = rgb * (1.0 - copy) + mix(markerColor.rgb, vec3(1.0), BEAT_LIGHT * left) * copy;
					alpha = alpha * (1.0 - copy) + copy;
				}

				float backing = covered(at, lineHalf + BACKING, lineHalf - BACKING) * markerColor.a * 0.5;
				rgb = rgb * (1.0 - backing);
				alpha = alpha * (1.0 - backing) + backing;

				// lighter while a bounce takes it past the size at rest, and at each beat
				float light = BOUNCE_LIGHT * max(0.0, bounceAt(age)) + BEAT_LIGHT * beat;
				vec3 color = mix(markerColor.rgb, vec3(1.0), min(light, 1.0));
				float body = covered(at, lineHalf, lineHalf) * markerColor.a;
				rgb = rgb * (1.0 - body) + color * body;
				alpha = alpha * (1.0 - body) + body;

				// a light core along the arms: a plain team colour is easily lost on the map
				float core = covered(at, lineHalf * CORE_WIDTH, lineHalf * (2.0 - CORE_WIDTH)) * markerColor.a * CORE_ON;
				rgb = rgb * (1.0 - core) + mix(color, vec3(1.0), CORE_LIGHT) * core;
				alpha = alpha * (1.0 - core) + core;

				gl_FragColor = vec4(rgb / max(alpha, 0.0001), alpha);
			}
		]],
	})
	if not shaders.mapMarker then
		Spring.Echo("PIP: Failed to compile map marker shader: " .. (gl.GetShaderLog() or "no log"))
		return
	end
	-- the first bounce's widest, past the size at rest
	local overshoot = 0
	if bounceRate > 0 then
		local phase = math.atan(bounceSettle / bounceRate)
		overshoot = dipDepth * math.exp(-bounceSettle * (math.pi - phase) / bounceRate) * math.cos(phase)
	end
	-- what the quads need of it on the CPU
	shaders.mapMarkerInfo = {
		scales = gl.GetUniformLocation(shaders.mapMarker, "scales"),
		start = start,
		burstTime = burstTime,
		echoSpan = echoes * cfg.echoLag,
		-- past this age the echoes lie under the marker
		echoesEnd = echoes > 0 and burstTime + dipTime + 4 / bounceSettle + cfg.echoLag or 0,
		-- the largest size after the burst, relative to the size at rest
		largest = math.max(1 + overshoot, cfg.endSize / rest),
		beatStart = beatStart,
		beatLargest = 1.05 * (1 + math.max(0, cfg.beatSwell)) * (1 + math.max(0, cfg.beatReach)),
	}
end

-- A map marker's colour and opacity: its player's, white for spectators and in the first moment
function pools.MapMarkerColor(marker, currentTime)
	local cfg = config.mapMarker
	local age = currentTime - marker.time
	local alpha
	if marker.fadeStart then
		alpha = math.max(0, 1 - (currentTime - marker.fadeStart) / cfg.replacedFadeTime)
	else
		alpha = math.max(0, math.min(1, (cfg.lifetime - age) / cfg.fadeTime))
	end

	local r, g, b = 1, 1, 0 -- Default yellow
	if marker.isSpectator then
		r, g, b = 1, 1, 1
	elseif marker.teamID then
		r, g, b = Spring.GetTeamColor(marker.teamID)
	end
	local bright = cfg.brighten
	r, g, b = math.min(1, r * bright), math.min(1, g * bright), math.min(1, b * bright)
	if age < cfg.flashTime then
		local flash = 1 - age / cfg.flashTime
		r, g, b = r + (1 - r) * flash, g + (1 - g) * flash, b + (1 - b) * flash
	end
	return r, g, b, alpha
end

-- Helper function to draw map markers: four corner brackets that burst in, turn, settle upright and beat
-- (config.mapMarker holds their timing, sizes and highlights)
local function DrawMapMarkers()
	local markers = miscState.mapMarkers
	local n = #markers
	if n == 0 then
		return
	end

	local cfg = config.mapMarker
	local currentTime = os.clock()

	-- Remove expired markers
	local i = 1
	while i <= n do
		local marker = markers[i]
		if
			currentTime - marker.time > cfg.lifetime
			or (marker.fadeStart and (currentTime - marker.fadeStart) > cfg.replacedFadeTime)
		then
			markers[i] = markers[n]
			markers[n] = nil
			n = n - 1
		else
			i = i + 1
		end
	end
	if n == 0 then
		return
	end

	-- With a limited view, only those of the allyteam whose view it is (the arrows and the corner minimap too)
	local shouldShowLOS, losAllyTeam = ShouldShowLOS()
	local filterByAllyTeam = shouldShowLOS and losAllyTeam ~= nil
	for j = 1, n do
		local teamID = markers[j].teamID
		markers[j].hidden = filterByAllyTeam and teamID and Spring.GetTeamAllyTeamID(teamID) ~= losAllyTeam
	end

	local info = shaders.mapMarkerInfo
	if not shaders.mapMarker or not info then
		return
	end

	local scale = render.widgetScale * (render.contentScale or 1)
	-- more zoomed out = slightly smaller markers
	local sizeScale = scale * (cfg.sizeAtMinZoom + cameraState.zoom * cfg.sizePerZoom)
	local baseSize = cfg.size * sizeScale
	local pad = cfg.thickness * 0.5 * scale + cfg.backing + 1.5
	-- Expand bounds check to include margin outside the PIP for edge markers
	local edgeMargin = (baseSize * 1.25) * render.widgetScale
	-- zoomed in, the burst would start beyond what the PIP shows and be seen late: most of that excess is taken off
	local start = info.start
	local visible = math.min(render.dim.r - render.dim.l, render.dim.t - render.dim.b) * 0.5
	if start > 1 and baseSize * start > visible then
		start = math.max(1, (visible + (baseSize * start - visible) * (1 - cfg.startFit)) / baseSize)
	end

	local function quads()
		for j = 1, n do
			local marker = markers[j]
			local sx, sy = WorldToPipCoords(marker.x, marker.z)
			if
				sx >= render.dim.l - edgeMargin
				and sx <= render.dim.r + edgeMargin
				and sy >= render.dim.b - edgeMargin
				and sy <= render.dim.t + edgeMargin
				and not marker.hidden
			then
				local age = currentTime - marker.time
				local r, g, b, alpha = pools.MapMarkerColor(marker, currentTime)

				-- the quad holds the largest copy drawn: during the burst that is the oldest echo
				local largest = age > info.beatStart and math.max(info.largest, info.beatLargest) or info.largest
				local oldest = math.max(0, age - info.echoSpan)
				if oldest < info.burstTime then
					local p = oldest / info.burstTime
					largest = math.max(largest, 1 + (start - 1) * math.exp(-1.4 * p) * (3 * math.cos(0.8411 * p) - 2))
				end
				local e = baseSize * largest * 1.4143 + pad -- (turned: its corners reach further)
				local echoes = age - cfg.echoLag < info.echoesEnd and 1 or 0

				glFunc.Color(r, g, b, alpha)
				glFunc.TexCoord(-e, -e, age, echoes)
				glFunc.Vertex(sx - e, sy - e)
				glFunc.TexCoord(e, -e, age, echoes)
				glFunc.Vertex(sx + e, sy - e)
				glFunc.TexCoord(e, e, age, echoes)
				glFunc.Vertex(sx + e, sy + e)
				glFunc.TexCoord(-e, e, age, echoes)
				glFunc.Vertex(sx - e, sy + e)
			end
		end
	end

	glFunc.Texture(false)
	gl.UseShader(shaders.mapMarker)
	gl.UniformFloat(info.scales, sizeScale, scale, start)
	gl.BeginEnd(GL.QUADS, quads)
	gl.UseShader(0)
	glFunc.Color(1, 1, 1, 1)
end

-- Draw build cursor and preview as overlay (runs in DrawScreen with correct render.dim)
-- Rewind: markers and drawn lines from the log, through the live routines (their lists are
-- swapped in with `time` set from the recorded age)
function miscState.hist.DrawMapMarks()
	local hist = miscState.hist
	local view = hist.view
	if not view or not hist.ready then
		return
	end
	local now = os.clock()
	local vf = hist.viewFrame
	local list = hist.markList
	for i = #list, 1, -1 do
		list[i] = nil
	end
	for i = 1, view.markCount do
		local m = view.marks[i]
		local age = (vf - m.frame) / 30
		if age >= 0 and age <= config.mapMarker.lifetime and (not m.isSpectator or config.showSpectatorPings) then
			local e = {
				x = m.x,
				z = m.z,
				time = now - age,
				teamID = m.teamID,
				playerID = m.playerID,
				isSpectator = m.isSpectator,
			}
			for j = 1, #list do
				local o = list[j]
				local dx, dz = o.x - m.x, o.z - m.z
				if o.playerID == m.playerID and dx * dx + dz * dz < 250000 then
					if o.time < e.time then
						o.fadeStart = e.time
					else
						e.fadeStart = o.time
					end
				end
			end
			list[#list + 1] = e
		end
	end
	if #list > 0 then
		local saved = miscState.mapMarkers
		miscState.mapMarkers = list
		DrawMapMarkers()
		miscState.mapMarkers = saved
	end
	if config.showMapDrawings and view.lineCount > 0 then
		local lines = hist.lineList
		for i = #lines, 1, -1 do
			lines[i] = nil
		end
		for i = 1, view.lineCount do
			local l = view.lines[i]
			local age = (vf - l.frame) / 30
			if age >= 0 then
				lines[#lines + 1] = { x1 = l.x1, z1 = l.z1, x2 = l.x2, z2 = l.z2, teamID = l.teamID, time = now - age }
			end
		end
		local saved = miscState.mapLines
		miscState.mapLines = lines
		miscState.mapLinesDirty = true
		pools.DrawMapLines()
		miscState.mapLines = saved
		miscState.mapLinesDirty = true
	end
end

-- The area mex being dragged, in the PIP or in the world: its circle, and a mex on each spot that will get one
-- (not local: the main chunk is near Lua's 200-local limit)
function DrawAreaMexPreview(mx, my, leftButton, mouseOverPip)
	local finder, builder = WG.resource_spot_finder, WG.resource_spot_builder
	if not finder or not builder or finder.isMetalMap or not finder.metalSpotsList then
		return
	end

	local startX, startY = interactionState.areaCommandStartX, interactionState.areaCommandStartY
	local centerX, centerZ, edgeX, edgeZ
	if interactionState.areAreaDragging then
		-- Like the order itself: only when let go inside the PIP, and after a drag of more than 5 pixels
		if not mouseOverPip or math.max(math.abs(mx - startX), math.abs(my - startY)) <= 5 then
			return
		end
		centerX, centerZ = PipToWorldCoords(startX, startY)
		edgeX, edgeZ = PipToWorldCoords(mx, my)
	elseif leftButton and not mouseOverPip then
		startX, startY = Spring.GetMouseStartPosition(1)
		local _, center = Spring.TraceScreenRay(startX, startY, true)
		local _, edge = Spring.TraceScreenRay(mx, my, true)
		if not center or not edge then
			return
		end
		centerX, centerZ, edgeX, edgeZ = center[1], center[3], edge[1], edge[3]
	else
		return
	end
	local radius = math.sqrt((edgeX - centerX) ^ 2 + (edgeZ - centerZ) ^ 2)

	-- The spots the order picks, see cmd_area_mex.lua
	frameSel = frameSel or Spring.GetSelectedUnits()
	local mexBuildings = builder.GetMexBuildings()
	local mexDefID = builder.GetBestExtractorFromBuilders(frameSel, builder.GetMexConstructors(), mexBuildings)
	local icon = mexDefID and cache.unitIcon[mexDefID]
	if not icon then
		return
	end
	local spots = {}
	for _, spot in ipairs(finder.metalSpotsList) do
		if (spot.x - centerX) ^ 2 + (spot.z - centerZ) ^ 2 < radius * radius then
			spots[#spots + 1] = spot
		end
	end
	if WG.skip_allied_upgrade then
		spots = WG.skip_allied_upgrade.filterOutAlliedSpots(spots, mexBuildings)
	end

	local pipWidth, pipHeight = render.dim.r - render.dim.l, render.dim.t - render.dim.b
	local rotation = render.minimapRotation * 180 / math.pi
	gl.Scissor(render.dim.l, render.dim.b, pipWidth, pipHeight)
	glFunc.PushMatrix()
	glFunc.Translate(render.dim.l + pipWidth / 2, render.dim.b + pipHeight / 2, 0)
	glFunc.Rotate(rotation, 0, 0, 1)
	glFunc.Translate(-render.dim.l - pipWidth / 2, -render.dim.b - pipHeight / 2, 0)

	glFunc.Color(1, 1, 0, 0.6)
	glFunc.LineWidth(gl4Prim.OverlayLineWidth(2))
	glFunc.BeginEnd(glConst.LINE_LOOP, function()
		for i = 1, 48 do
			local angle = i / 48 * 2 * math.pi
			glFunc.Vertex(WorldToPipCoords(centerX + radius * math.cos(angle), centerZ + radius * math.sin(angle)))
		end
	end)
	glFunc.LineWidth(1)

	local iconSize = gl4Icons.GetEffectiveIconRadius() * icon.size
	local _, _, _, shift = Spring.GetModKeyState()
	glFunc.Color(1, 1, 1, 0.7)
	glFunc.Texture(icon.bitmap)
	for _, spot in ipairs(spots) do
		if
			builder.ExtractorCanBeBuiltOnSpot(spot, mexDefID) and not (shift and builder.SpotHasExtractorQueued(spot))
		then
			local x, y = WorldToPipCoords(spot.x, spot.z)
			glFunc.PushMatrix()
			glFunc.Translate(x, y, 0)
			glFunc.Rotate(-rotation, 0, 0, 1)
			glFunc.TexRect(-iconSize, -iconSize, iconSize, iconSize)
			glFunc.PopMatrix()
		end
	end
	glFunc.Texture(false)
	glFunc.Color(1, 1, 1, 1)
	glFunc.PopMatrix()
	gl.Scissor(false)
end

-- The blast radius being aimed, in a floating PIP: the minimap one draws other widgets' minimap overlays
-- (not local: the main chunk is near Lua's 200-local limit)
function DrawAimRing()
	if isMinimapMode or not WG.attackAoe or miscState.hist.mode then
		return
	end
	local x, z, radius, color = WG.attackAoe.GetAimRing()
	if not x then
		return
	end
	radius = math.max(radius, 3.5 / cameraState.zoom) -- a small blast still shows where it is aimed

	local pipWidth, pipHeight = render.dim.r - render.dim.l, render.dim.t - render.dim.b
	gl.Scissor(render.dim.l, render.dim.b, pipWidth, pipHeight)
	glFunc.PushMatrix()
	glFunc.Translate(render.dim.l + pipWidth / 2, render.dim.b + pipHeight / 2, 0)
	glFunc.Rotate(render.minimapRotation * 180 / math.pi, 0, 0, 1)
	glFunc.Translate(-render.dim.l - pipWidth / 2, -render.dim.b - pipHeight / 2, 0)
	glFunc.Color(color[1], color[2], color[3], 0.9)
	glFunc.LineWidth(gl4Prim.OverlayLineWidth(1.5))
	glFunc.BeginEnd(glConst.LINE_LOOP, function()
		for i = 1, 48 do
			local angle = i / 48 * 2 * math.pi
			glFunc.Vertex(WorldToPipCoords(x + radius * math.cos(angle), z + radius * math.sin(angle)))
		end
	end)
	glFunc.LineWidth(1)
	glFunc.Color(1, 1, 1, 1)
	glFunc.PopMatrix()
	gl.Scissor(false)
end

local function DrawBuildCursorWithRotation()
	local mx, my, leftButton = spFunc.GetMouseState()

	-- Get active command
	local _, cmdID = Spring.GetActiveCommand()
	if not cmdID then
		return
	end

	-- Determine if mouse is over PIP or outside (cursor in world space)
	local mouseOverPip = mx >= render.dim.l and mx <= render.dim.r and my >= render.dim.b and my <= render.dim.t

	if cmdID == GameCMD.AREA_MEX then
		DrawAreaMexPreview(mx, my, leftButton, mouseOverPip)
		return
	end

	-- When cursor is outside PIP, trace into world view to find where the player is aiming,
	-- then show the preview if that world position falls within the PIP's visible area
	local worldTraceX, worldTraceZ
	if not mouseOverPip then
		local _, pos = Spring.TraceScreenRay(mx, my, true)
		if pos then
			worldTraceX, worldTraceZ = pos[1], pos[3]
			-- Check if the traced world position is visible in the PIP
			-- render.world: l=west, r=east, t=north (low Z), b=south (high Z)
			if
				worldTraceX < render.world.l
				or worldTraceX > render.world.r
				or worldTraceZ > render.world.b
				or worldTraceZ < render.world.t
			then
				return -- World position is outside PIP viewport
			end
		else
			return -- Trace didn't hit ground
		end
	end

	-- Only handle build commands from here
	if cmdID >= 0 then
		return
	end

	-- Check if it's a build command
	local buildDefID = -cmdID
	local uDef = UnitDefs[buildDefID]
	if not uDef then
		return
	end

	-- Skip during build dragging (DrawBuildDragPreview handles that)
	if interactionState.areBuildDragging then
		return
	end

	-- Apply rotation transform manually
	if render.minimapRotation ~= 0 then
		local centerX = render.dim.l + (render.dim.r - render.dim.l) / 2
		local centerY = render.dim.b + (render.dim.t - render.dim.b) / 2
		glFunc.PushMatrix()
		glFunc.Translate(centerX, centerY, 0)
		glFunc.Rotate(render.minimapRotation * 180 / math.pi, 0, 0, 1)
		glFunc.Translate(-centerX, -centerY, 0)
	end

	-- Get world position under cursor
	local wx, wz
	if mouseOverPip then
		wx, wz = PipToWorldCoords(mx, my)
	else
		wx, wz = worldTraceX, worldTraceZ
	end
	local wy = spFunc.GetGroundHeight(wx, wz)

	-- Snap mex/geo to nearest resource spot, otherwise snap to build grid
	local mexBuildings = WG.resource_spot_builder and WG.resource_spot_builder.GetMexBuildings()
	local geoBuildings = WG.resource_spot_builder and WG.resource_spot_builder.GetGeoBuildings()
	local isMex = mexBuildings and mexBuildings[buildDefID]
	local isGeo = geoBuildings and geoBuildings[buildDefID]
	local metalMap = WG.resource_spot_finder and WG.resource_spot_finder.isMetalMap

	if isMex and not metalMap and WG.resource_spot_finder and WG.resource_spot_builder then
		local metalSpots = WG.resource_spot_finder.metalSpotsList
		local nearestSpot = WG.resource_spot_builder.FindNearestValidSpotForExtractor(wx, wz, metalSpots, buildDefID)
		if nearestSpot then
			wx, wz = nearestSpot.x, nearestSpot.z
			wy = nearestSpot.y
		end
	elseif isGeo and WG.resource_spot_finder and WG.resource_spot_builder then
		local geoSpots = WG.resource_spot_finder.geoSpotsList
		local nearestSpot = WG.resource_spot_builder.FindNearestValidSpotForExtractor(wx, wz, geoSpots, buildDefID)
		if nearestSpot then
			wx, wz = nearestSpot.x, nearestSpot.z
			wy = nearestSpot.y
		end
	else
		-- Regular building - snap to build grid
		wx, wz = pools.SnapBuildPos(buildDefID, wx, wz)
		wy = spFunc.GetGroundHeight(wx, wz)
	end

	local buildFacing = Spring.GetBuildFacing()
	local buildTest = Spring.TestBuildOrder(buildDefID, wx, wy, wz, buildFacing)

	-- Draw unit icon with buildability coloring
	if cache.unitIcon[buildDefID] then
		local iconData = cache.unitIcon[buildDefID]
		local texture = iconData.bitmap
		-- Effective rendered icon size (zoom cap etc.), so the placement ghost
		-- matches the icons around it instead of outgrowing them when zoomed in
		local iconSize = gl4Icons.GetEffectiveIconRadius() * iconData.size
		local sx, sy = WorldToPipCoords(wx, wz)

		-- Color based on buildability
		if buildTest == 2 then
			glFunc.Color(1, 1, 1, 0.7)
		elseif buildTest == 1 then
			local blockedByMobile = false
			local nearbyUnits = Spring.GetUnitsInCylinder(wx, wz, 64)
			if nearbyUnits then
				for _, unitID in ipairs(nearbyUnits) do
					local unitDefID = spFunc.GetUnitDefID(unitID)
					if unitDefID and cache.canMove[unitDefID] and not cache.isBuilding[unitDefID] then
						blockedByMobile = true
						break
					end
				end
			end
			if blockedByMobile then
				glFunc.Color(1, 1, 1, 0.7)
			else
				glFunc.Color(1, 1, 0, 0.7)
			end
		else
			glFunc.Color(1, 0, 0, 0.7)
		end

		-- Counter-rotate icon to keep it upright
		glFunc.PushMatrix()
		glFunc.Translate(sx, sy, 0)
		if render.minimapRotation ~= 0 then
			glFunc.Rotate(-render.minimapRotation * 180 / math.pi, 0, 0, 1)
		end
		glFunc.Texture(texture)
		glFunc.TexRect(-iconSize, -iconSize, iconSize, iconSize)
		glFunc.Texture(false)
		glFunc.PopMatrix()
	end

	-- Draw placement grid
	local canBuild = (buildTest and buildTest > 0)
	local xsize = uDef.xsize * 4
	local zsize = uDef.zsize * 4
	if buildFacing == 1 or buildFacing == 3 then
		xsize, zsize = zsize, xsize
	end

	local halfX, halfZ = xsize, zsize
	local gridLeft, gridRight = wx - halfX, wx + halfX
	local gridTop, gridBottom = wz - halfZ, wz + halfZ
	local cellSize = 16

	glFunc.Texture(false)
	local gridR, gridG, gridB, gridA
	if canBuild then
		gridR, gridG, gridB, gridA = 0.3, 1.0, 0.3, 0.3
	else
		gridR, gridG, gridB, gridA = 1.0, 0.3, 0.3, 0.3
	end
	glFunc.Color(gridR, gridG, gridB, gridA)

	-- Draw filled grid cells
	for gx = gridLeft, gridRight - cellSize, cellSize do
		for gz = gridTop, gridBottom - cellSize, cellSize do
			local x1, y1 = WorldToPipCoords(gx, gz)
			local x2, y2 = WorldToPipCoords(gx + cellSize, gz + cellSize)
			if x2 >= render.dim.l and x1 <= render.dim.r and y2 >= render.dim.b and y1 <= render.dim.t then
				pools.scratchQuad.x1 = x1
				pools.scratchQuad.y1 = y1
				pools.scratchQuad.x2 = x2
				pools.scratchQuad.y2 = y2
				glFunc.BeginEnd(glConst.QUADS, DrawScratchQuad)
			end
		end
	end

	-- Draw grid lines
	local lineR, lineG, lineB, lineA
	if canBuild then
		lineR, lineG, lineB, lineA = 0.5, 1.0, 0.5, 0.9
	else
		lineR, lineG, lineB, lineA = 1.0, 0.5, 0.5, 0.9
	end
	glFunc.Color(lineR, lineG, lineB, lineA)
	glFunc.LineWidth(gl4Prim.OverlayLineWidth(1.5))

	for gx = gridLeft, gridRight, cellSize do
		local x1, y1 = WorldToPipCoords(gx, gridTop)
		local x2, y2 = WorldToPipCoords(gx, gridBottom)
		if x1 >= render.dim.l and x1 <= render.dim.r then
			pools.lineClamp.x1 = x1
			pools.lineClamp.y1 = y1
			pools.lineClamp.x2 = x2
			pools.lineClamp.y2 = y2
			glFunc.BeginEnd(GL.LINES, pools.DrawLineClamp)
		end
	end

	for gz = gridTop, gridBottom, cellSize do
		local x1, y1 = WorldToPipCoords(gridLeft, gz)
		local x2, y2 = WorldToPipCoords(gridRight, gz)
		if y1 >= render.dim.b and y1 <= render.dim.t then
			pools.lineClamp.x1 = x1
			pools.lineClamp.y1 = y1
			pools.lineClamp.x2 = x2
			pools.lineClamp.y2 = y2
			glFunc.BeginEnd(GL.LINES, pools.DrawLineClamp)
		end
	end

	glFunc.LineWidth(1.0)
	glFunc.Color(1, 1, 1, 1)

	-- Pop rotation matrix
	if render.minimapRotation ~= 0 then
		glFunc.PopMatrix()
	end
end

-- Draw the main camera's view boundaries on the PIP (for minimap mode)
local function DrawCameraViewBounds()
	-- Only draw in minimap mode when not tracking a player camera and not in TV mode
	-- TV mode has its own auto-camera, so showing the main camera viewport is misleading
	if not isMinimapMode or interactionState.trackingPlayerID or miscState.tvEnabled then
		return
	end

	local vsx, vsy = render.vsx, render.vsy
	local rotation = render.minimapRotation or 0
	local cache = pools.cameraViewCache
	local points = cache.points
	local wcx, wcz, zoom = cameraState.wcx, cameraState.wcz, cameraState.zoom
	local camX, camY, camZ = Spring.GetCameraPosition()
	local dirX, dirY, dirZ = Spring.GetCameraDirection()

	local needRebuild = not cache.valid
		or math.abs(wcx - (cache.wcx or wcx)) > 1
		or math.abs(wcz - (cache.wcz or wcz)) > 1
		or math.abs(zoom - (cache.zoom or zoom)) > 0.0005
		or math.abs(camX - (cache.camX or camX)) > 0.5
		or math.abs(camY - (cache.camY or camY)) > 0.5
		or math.abs(camZ - (cache.camZ or camZ)) > 0.5
		or math.abs(rotation - (cache.rotation or rotation)) > 0.0005
		or math.abs(dirX - (cache.dirX or dirX)) > 0.0005
		or math.abs(dirY - (cache.dirY or dirY)) > 0.0005
		or math.abs(dirZ - (cache.dirZ or dirZ)) > 0.0005
		or math.abs(render.world.l - (cache.worldL or render.world.l)) > 0.5
		or math.abs(render.world.r - (cache.worldR or render.world.r)) > 0.5
		or math.abs(render.world.b - (cache.worldB or render.world.b)) > 0.5
		or math.abs(render.world.t - (cache.worldT or render.world.t)) > 0.5
		or cache.vsx ~= vsx
		or cache.vsy ~= vsy
		or cache.l ~= render.dim.l
		or cache.r ~= render.dim.r
		or cache.b ~= render.dim.b
		or cache.t ~= render.dim.t

	local bl_c1x, bl_c1y, bl_c2x, bl_c2y
	local br_c1x, br_c1y, br_c2x, br_c2y
	local tr_c1x, tr_c1y, tr_c2x, tr_c2y
	local tl_c1x, tl_c1y, tl_c2x, tl_c2y

	if needRebuild then
		-- Trace screen center to terrain, ignoring water like the engine minimap frustum indicator.
		local groundY
		local _, centerPos = Spring.TraceScreenRay(math.floor(vsx / 2), math.floor(vsy / 2), true, false, false, true)
		if centerPos then
			groundY = centerPos[2]
		else
			-- Fallback: average ground height (matches engine's readMap->GetCurrAvgHeight())
			groundY = (mapInfo.minGroundHeight + mapInfo.maxGroundHeight) / 2
		end

		-- Intersect screen corner rays with horizontal plane at groundY
		-- Matches engine's MiniMap::DrawCameraFrustumAndMouseSelection() algorithm:
		-- t = (groundY - camY) / dirY; if t < 0: t = 1 - t (behind-camera reflection)
		local farDist = 50000 -- reference distance for behind-camera projection scaling
		local negCount = 0
		local function screenToGround(sx, sy)
			local pxDirX, pxDirY, pxDirZ = Spring.GetPixelDir(sx, sy)

			-- Compute intersection parameter with groundY plane
			-- Use farDist-scaled direction so t=1 means the far reference point (like engine's frustum vert)
			local scaledDirY = pxDirY * farDist
			local t
			if math.abs(scaledDirY) < 0.001 then
				-- Near-horizontal ray: project to far distance
				negCount = negCount + 1
				return camX + pxDirX * farDist, camZ + pxDirZ * farDist
			end

			t = (groundY - camY) / scaledDirY
			if t < 0 then
				negCount = negCount + 1
				t = 1 - t -- engine's behind-camera reflection: project past far reference point
			end

			return camX + pxDirX * farDist * t, camZ + pxDirZ * farDist * t
		end

		-- Use inset from edges to avoid issues at exact corners
		local inset = 1

		-- Get world coordinates for all 4 screen corners
		local bottomLeftX, bottomLeftZ = screenToGround(inset, inset)
		local bottomRightX, bottomRightZ = screenToGround(vsx - inset, inset)
		local topRightX, topRightZ = screenToGround(vsx - inset, vsy - inset)
		local topLeftX, topLeftZ = screenToGround(inset, vsy - inset)

		-- All 4 corners behind camera: draw small box around camera XZ (matches engine fallback)
		if negCount >= 4 then
			local bias = 16 -- 16 elmos, matches engine's small box
			bottomLeftX, bottomLeftZ = camX - bias, camZ - bias
			bottomRightX, bottomRightZ = camX + bias, camZ - bias
			topRightX, topRightZ = camX + bias, camZ + bias
			topLeftX, topLeftZ = camX - bias, camZ + bias
		end

		-- Don't clamp to map bounds - let the view representation extend off the map
		-- This fixes the "sticking to edges" issue

		-- Convert to pip coordinates (no clamping, preserve true perspective shape)
		-- Note: World Z maps to pip Y inversely (high Z = low Y in pip view)
		local bl_x, bl_y = WorldToPipCoords(bottomLeftX, bottomLeftZ)
		local br_x, br_y = WorldToPipCoords(bottomRightX, bottomRightZ)
		local tr_x, tr_y = WorldToPipCoords(topRightX, topRightZ)
		local tl_x, tl_y = WorldToPipCoords(topLeftX, topLeftZ)

		-- Apply minimap rotation manually (this function is drawn outside the GL rotation matrix)
		if rotation ~= 0 then
			local centerX = (render.dim.l + render.dim.r) / 2
			local centerY = (render.dim.b + render.dim.t) / 2
			local cosA = math.cos(rotation)
			local sinA = math.sin(rotation)
			local dx, dy
			dx, dy = bl_x - centerX, bl_y - centerY
			bl_x, bl_y = centerX + dx * cosA - dy * sinA, centerY + dx * sinA + dy * cosA
			dx, dy = br_x - centerX, br_y - centerY
			br_x, br_y = centerX + dx * cosA - dy * sinA, centerY + dx * sinA + dy * cosA
			dx, dy = tr_x - centerX, tr_y - centerY
			tr_x, tr_y = centerX + dx * cosA - dy * sinA, centerY + dx * sinA + dy * cosA
			dx, dy = tl_x - centerX, tl_y - centerY
			tl_x, tl_y = centerX + dx * cosA - dy * sinA, centerY + dx * sinA + dy * cosA
		end

		-- Round to pixel centers after rotation for crisp screen-space alignment
		-- OpenGL lines render crisply at half-pixel positions (0.5, 1.5, 2.5, ...)
		bl_x = math.floor(bl_x) + 0.5
		bl_y = math.floor(bl_y) + 0.5
		br_x = math.floor(br_x) + 0.5
		br_y = math.floor(br_y) + 0.5
		tr_x = math.floor(tr_x) + 0.5
		tr_y = math.floor(tr_y) + 0.5
		tl_x = math.floor(tl_x) + 0.5
		tl_y = math.floor(tl_y) + 0.5

		-- Calculate chamfer size (4 pixels at 1080p, scaled by resolution)
		local resScale = render.contentScale or 1
		local chamfer = 2 * (render.vsy / 1080) * resScale

		-- Clamp chamfer so it never exceeds 5% of any edge length
		local edgeBL_BR = math.sqrt((br_x - bl_x) ^ 2 + (br_y - bl_y) ^ 2)
		local edgeBR_TR = math.sqrt((tr_x - br_x) ^ 2 + (tr_y - br_y) ^ 2)
		local edgeTR_TL = math.sqrt((tl_x - tr_x) ^ 2 + (tl_y - tr_y) ^ 2)
		local edgeTL_BL = math.sqrt((bl_x - tl_x) ^ 2 + (bl_y - tl_y) ^ 2)
		local minEdge = math.min(edgeBL_BR, edgeBR_TR, edgeTR_TL, edgeTL_BL)
		chamfer = math.min(chamfer, minEdge * 0.05)

		-- Get chamfered vertices for each corner (going clockwise from bottom-left)
		bl_c1x, bl_c1y, bl_c2x, bl_c2y = pools.CameraViewChamferPoints(tl_x, tl_y, br_x, br_y, bl_x, bl_y, chamfer)
		br_c1x, br_c1y, br_c2x, br_c2y = pools.CameraViewChamferPoints(bl_x, bl_y, tr_x, tr_y, br_x, br_y, chamfer)
		tr_c1x, tr_c1y, tr_c2x, tr_c2y = pools.CameraViewChamferPoints(br_x, br_y, tl_x, tl_y, tr_x, tr_y, chamfer)
		tl_c1x, tl_c1y, tl_c2x, tl_c2y = pools.CameraViewChamferPoints(tr_x, tr_y, bl_x, bl_y, tl_x, tl_y, chamfer)

		points[1], points[2], points[3], points[4] = bl_c1x, bl_c1y, bl_c2x, bl_c2y
		points[5], points[6], points[7], points[8] = br_c1x, br_c1y, br_c2x, br_c2y
		points[9], points[10], points[11], points[12] = tr_c1x, tr_c1y, tr_c2x, tr_c2y
		points[13], points[14], points[15], points[16] = tl_c1x, tl_c1y, tl_c2x, tl_c2y

		cache.valid = true
		cache.wcx, cache.wcz, cache.zoom = wcx, wcz, zoom
		cache.camX, cache.camY, cache.camZ = camX, camY, camZ
		cache.worldL, cache.worldR, cache.worldB, cache.worldT =
			render.world.l, render.world.r, render.world.b, render.world.t
		cache.rotation = rotation
		cache.dirX, cache.dirY, cache.dirZ = dirX, dirY, dirZ
		cache.vsx, cache.vsy = vsx, vsy
		cache.l, cache.r, cache.b, cache.t = render.dim.l, render.dim.r, render.dim.b, render.dim.t
	else
		bl_c1x, bl_c1y, bl_c2x, bl_c2y = points[1], points[2], points[3], points[4]
		br_c1x, br_c1y, br_c2x, br_c2y = points[5], points[6], points[7], points[8]
		tr_c1x, tr_c1y, tr_c2x, tr_c2y = points[9], points[10], points[11], points[12]
		tl_c1x, tl_c1y, tl_c2x, tl_c2y = points[13], points[14], points[15], points[16]
	end

	local cvVerts = pools.cameraViewVerts
	local idx
	local resScale = render.contentScale or 1

	-- Draw the view trapezoid with chamfered corners using quad-based outlines
	-- This gives uniform visual thickness on all edges regardless of angle.
	glFunc.Texture(false)

	-- Draw dark shadow outline first (thicker, behind the white line)
	local shadowHalfW = math.max(0.5, 1.5 * ((vsx + 1000) / 3000) * resScale)
	idx = 1
	idx = pools.CameraViewAppendEdgeQuad(cvVerts, idx, bl_c1x, bl_c1y, bl_c2x, bl_c2y, shadowHalfW)
	idx = pools.CameraViewAppendEdgeQuad(cvVerts, idx, bl_c2x, bl_c2y, br_c1x, br_c1y, shadowHalfW)
	idx = pools.CameraViewAppendEdgeQuad(cvVerts, idx, br_c1x, br_c1y, br_c2x, br_c2y, shadowHalfW)
	idx = pools.CameraViewAppendEdgeQuad(cvVerts, idx, br_c2x, br_c2y, tr_c1x, tr_c1y, shadowHalfW)
	idx = pools.CameraViewAppendEdgeQuad(cvVerts, idx, tr_c1x, tr_c1y, tr_c2x, tr_c2y, shadowHalfW)
	idx = pools.CameraViewAppendEdgeQuad(cvVerts, idx, tr_c2x, tr_c2y, tl_c1x, tl_c1y, shadowHalfW)
	idx = pools.CameraViewAppendEdgeQuad(cvVerts, idx, tl_c1x, tl_c1y, tl_c2x, tl_c2y, shadowHalfW)
	idx = pools.CameraViewAppendEdgeQuad(cvVerts, idx, tl_c2x, tl_c2y, bl_c1x, bl_c1y, shadowHalfW)
	pools.cameraViewVertexCount = idx - 1
	glFunc.Color(0, 0, 0, 0.35)
	glFunc.BeginEnd(GL.QUADS, pools.DrawCameraViewEdgeQuads)

	-- Draw white line on top
	local whiteHalfW = math.max(0.5, 0.65 * ((vsx + 1000) / 3000) * resScale)
	idx = 1
	idx = pools.CameraViewAppendEdgeQuad(cvVerts, idx, bl_c1x, bl_c1y, bl_c2x, bl_c2y, whiteHalfW)
	idx = pools.CameraViewAppendEdgeQuad(cvVerts, idx, bl_c2x, bl_c2y, br_c1x, br_c1y, whiteHalfW)
	idx = pools.CameraViewAppendEdgeQuad(cvVerts, idx, br_c1x, br_c1y, br_c2x, br_c2y, whiteHalfW)
	idx = pools.CameraViewAppendEdgeQuad(cvVerts, idx, br_c2x, br_c2y, tr_c1x, tr_c1y, whiteHalfW)
	idx = pools.CameraViewAppendEdgeQuad(cvVerts, idx, tr_c1x, tr_c1y, tr_c2x, tr_c2y, whiteHalfW)
	idx = pools.CameraViewAppendEdgeQuad(cvVerts, idx, tr_c2x, tr_c2y, tl_c1x, tl_c1y, whiteHalfW)
	idx = pools.CameraViewAppendEdgeQuad(cvVerts, idx, tl_c1x, tl_c1y, tl_c2x, tl_c2y, whiteHalfW)
	idx = pools.CameraViewAppendEdgeQuad(cvVerts, idx, tl_c2x, tl_c2y, bl_c1x, bl_c1y, whiteHalfW)
	pools.cameraViewVertexCount = idx - 1
	glFunc.Color(1, 1, 1, 0.8)
	glFunc.BeginEnd(GL.QUADS, pools.DrawCameraViewEdgeQuads)
end

-- Update map ruler texture (must be called OUTSIDE of R2T context)
local function UpdateMapRulerTexture()
	if not gl.R2tHelper then
		return
	end

	-- Calculate ruler mark size
	local markSize = math.ceil(3 * (render.vsy / 2000))

	-- Generate cache key with rounding to avoid tiny changes triggering regeneration
	-- Round world coordinates to nearest 10 units and screen dimensions to nearest 5 pixels
	local cacheKey = string.format(
		"%d_%d_%d_%d_%d_%d_%d_%d_%d",
		math.floor(render.world.l / 3) * 3,
		math.floor(render.world.r / 3) * 3,
		math.floor(render.world.t / 3) * 3,
		math.floor(render.world.b / 3) * 3,
		math.floor(render.dim.l / 3) * 3,
		math.floor(render.dim.r / 3) * 3,
		math.floor(render.dim.b / 3) * 3,
		math.floor(render.dim.t / 3) * 3,
		markSize
	)

	-- Check if texture needs regeneration
	if pipR2T.rulerCacheKey ~= cacheKey then
		pipR2T.rulerNeedsUpdate = true
		pipR2T.rulerCacheKey = cacheKey
	end

	-- Create/update texture if needed
	if not pipR2T.rulerNeedsUpdate then
		return
	end

	local pipWidth = render.dim.r - render.dim.l
	local pipHeight = render.dim.t - render.dim.b

	if
		not pipR2T.rulerTex
		or math.floor(pipWidth) ~= pipR2T.rulerLastWidth
		or math.floor(pipHeight) ~= pipR2T.rulerLastHeight
	then
		if pipR2T.rulerTex then
			gl.DeleteTexture(pipR2T.rulerTex)
		end
		pipR2T.rulerTex = gl.CreateTexture(math.floor(pipWidth), math.floor(pipHeight), {
			target = GL.TEXTURE_2D,
			format = GL.RGBA8,
			fbo = true,
		})
		pipR2T.rulerLastWidth = math.floor(pipWidth)
		pipR2T.rulerLastHeight = math.floor(pipHeight)
	end

	if pipR2T.rulerTex then
		gl.R2tHelper.RenderToTexture(pipR2T.rulerTex, function()
			glFunc.Translate(-1, -1, 0)
			glFunc.Scale(2 / pipWidth, 2 / pipHeight, 0)

			-- Create reusable mark pattern display lists if not exist or size changed
			if not render.mapRulerMarkDlists.horizontal or render.mapRulerLastMarkSize ~= markSize then
				-- Clean up old display lists
				if render.mapRulerMarkDlists.horizontal then
					for _, dlist in pairs(render.mapRulerMarkDlists.horizontal) do
						gl.DeleteList(dlist)
					end
					for _, dlist in pairs(render.mapRulerMarkDlists.vertical) do
						gl.DeleteList(dlist)
					end
				end

				render.mapRulerMarkDlists.horizontal = {}
				render.mapRulerMarkDlists.vertical = {}

				-- Create horizontal marks (top/bottom edges) - centered at origin
				for i, mult in ipairs({ 1, 2, 3 }) do
					local length = markSize * mult
					-- Top mark (extends downward from 0)
					render.mapRulerMarkDlists.horizontal["top" .. i] = gl.CreateList(function()
						glFunc.BeginEnd(glConst.QUADS, function()
							glFunc.Vertex(-markSize / 2, -length)
							glFunc.Vertex(markSize / 2, -length)
							glFunc.Vertex(markSize / 2, 0)
							glFunc.Vertex(-markSize / 2, 0)
						end)
					end)
					-- Bottom mark (extends upward from 0)
					render.mapRulerMarkDlists.horizontal["bottom" .. i] = gl.CreateList(function()
						glFunc.BeginEnd(glConst.QUADS, function()
							glFunc.Vertex(-markSize / 2, 0)
							glFunc.Vertex(markSize / 2, 0)
							glFunc.Vertex(markSize / 2, length)
							glFunc.Vertex(-markSize / 2, length)
						end)
					end)
				end

				-- Create vertical marks (left/right edges) - centered at origin
				for i, mult in ipairs({ 1, 2, 3 }) do
					local length = markSize * mult
					-- Left mark (extends rightward from 0)
					render.mapRulerMarkDlists.vertical["left" .. i] = gl.CreateList(function()
						glFunc.BeginEnd(glConst.QUADS, function()
							glFunc.Vertex(0, -markSize / 2)
							glFunc.Vertex(length, -markSize / 2)
							glFunc.Vertex(length, markSize / 2)
							glFunc.Vertex(0, markSize / 2)
						end)
					end)
					-- Right mark (extends leftward from 0)
					render.mapRulerMarkDlists.vertical["right" .. i] = gl.CreateList(function()
						glFunc.BeginEnd(glConst.QUADS, function()
							glFunc.Vertex(-length, -markSize / 2)
							glFunc.Vertex(0, -markSize / 2)
							glFunc.Vertex(0, markSize / 2)
							glFunc.Vertex(-length, markSize / 2)
						end)
					end)
				end

				render.mapRulerLastMarkSize = markSize
			end

			-- Use fixed ruler spacing
			local smallestSpacing = 64
			local mediumSpacing = smallestSpacing * 4 -- 256
			local largestSpacing = smallestSpacing * 16 -- 1024

			-- Get rotation in degrees (0-360)
			local rotDeg = 0
			if render.minimapRotation then
				rotDeg = (render.minimapRotation * 180 / math.pi) % 360
			end

			-- Determine which world axis maps to screen horizontal/vertical and in which direction
			-- Screen Y increases upward, world Z increases downward (south)
			-- Screen X increases rightward, world X increases rightward (east)
			local horizWorldL, horizWorldR -- World coords at screen left and right
			local vertWorldB, vertWorldT -- World coords at screen bottom and top

			if rotDeg >= 315 or rotDeg < 45 then
				-- ~0 degrees: X horizontal (normal), Z vertical (flipped)
				horizWorldL, horizWorldR = render.world.l, render.world.r
				vertWorldB, vertWorldT = render.world.b, render.world.t
			elseif rotDeg >= 45 and rotDeg < 135 then
				-- ~90 degrees: Z horizontal, X vertical (normal)
				horizWorldL, horizWorldR = render.world.t, render.world.b
				vertWorldB, vertWorldT = render.world.l, render.world.r
			elseif rotDeg >= 135 and rotDeg < 225 then
				-- ~180 degrees: X horizontal (flipped), Z vertical (normal)
				horizWorldL, horizWorldR = render.world.r, render.world.l
				vertWorldB, vertWorldT = render.world.t, render.world.b
			else
				-- ~270 degrees: Z horizontal, X vertical (flipped)
				horizWorldL, horizWorldR = render.world.b, render.world.t
				vertWorldB, vertWorldT = render.world.r, render.world.l
			end

			local horizWorldRange = horizWorldR - horizWorldL
			local vertWorldRange = vertWorldT - vertWorldB

			-- Calculate how many pixels each spacing level would take on screen (per axis)
			local hSmallestScreenSpacing = pipWidth * (smallestSpacing / math.abs(horizWorldRange))
			local hMediumScreenSpacing = pipWidth * (mediumSpacing / math.abs(horizWorldRange))
			local hLargestScreenSpacing = pipWidth * (largestSpacing / math.abs(horizWorldRange))
			local vSmallestScreenSpacing = pipHeight * (smallestSpacing / math.abs(vertWorldRange))
			local vMediumScreenSpacing = pipHeight * (mediumSpacing / math.abs(vertWorldRange))
			local vLargestScreenSpacing = pipHeight * (largestSpacing / math.abs(vertWorldRange))

			-- Show different levels based on screen spacing (per axis)
			local hShowSmallest = hSmallestScreenSpacing >= 8
			local hShowMedium = hMediumScreenSpacing >= 8
			local hShowLargest = hLargestScreenSpacing >= 8
			local vShowSmallest = vSmallestScreenSpacing >= 8
			local vShowMedium = vMediumScreenSpacing >= 8
			local vShowLargest = vLargestScreenSpacing >= 8

			glFunc.Texture(false)
			glFunc.Color(1, 1, 1, 0.12)

			-- Draw horizontal edge marks (top/bottom of screen)
			local startH = math.ceil(math.min(horizWorldL, horizWorldR) / smallestSpacing) * smallestSpacing
			local endH = math.max(horizWorldL, horizWorldR)
			local h = startH
			while h <= endH do
				local lsx = (h - horizWorldL) / horizWorldRange * pipWidth
				if lsx >= 0 and lsx <= pipWidth then
					local is16x = (h % largestSpacing == 0)
					local is4x = (h % mediumSpacing == 0)

					local markType
					if is16x and hShowLargest then
						markType = 3
					elseif is4x and hShowMedium then
						markType = 2
					elseif hShowSmallest then
						markType = 1
					end

					if markType then
						glFunc.PushMatrix()
						glFunc.Translate(lsx, pipHeight, 0)
						glFunc.CallList(render.mapRulerMarkDlists.horizontal["top" .. markType])
						glFunc.PopMatrix()

						glFunc.PushMatrix()
						glFunc.Translate(lsx, 0, 0)
						glFunc.CallList(render.mapRulerMarkDlists.horizontal["bottom" .. markType])
						glFunc.PopMatrix()
					end
				end
				h = h + smallestSpacing
			end

			-- Draw vertical edge marks (left/right of screen)
			local startV = math.ceil(math.min(vertWorldB, vertWorldT) / smallestSpacing) * smallestSpacing
			local endV = math.max(vertWorldB, vertWorldT)
			local v = startV
			while v <= endV do
				local lsy = (v - vertWorldB) / vertWorldRange * pipHeight
				if lsy >= 0 and lsy <= pipHeight then
					local is16x = (v % largestSpacing == 0)
					local is4x = (v % mediumSpacing == 0)

					local markType
					if is16x and vShowLargest then
						markType = 3
					elseif is4x and vShowMedium then
						markType = 2
					elseif vShowSmallest then
						markType = 1
					end

					if markType then
						glFunc.PushMatrix()
						glFunc.Translate(0, lsy, 0)
						glFunc.CallList(render.mapRulerMarkDlists.vertical["left" .. markType])
						glFunc.PopMatrix()

						glFunc.PushMatrix()
						glFunc.Translate(pipWidth, lsy, 0)
						glFunc.CallList(render.mapRulerMarkDlists.vertical["right" .. markType])
						glFunc.PopMatrix()
					end
				end
				v = v + smallestSpacing
			end

			glFunc.Color(1, 1, 1, 1)
		end, true)

		pipR2T.rulerNeedsUpdate = false
	end
end

-- Blit the cached map ruler texture (called inside RenderPipContents)
local function BlitMapRuler()
	if pipR2T.rulerTex and gl.R2tHelper then
		gl.R2tHelper.BlendTexRect(pipR2T.rulerTex, render.dim.l, render.dim.b, render.dim.r, render.dim.t, true)
	end
end

-- Helper for drawing a textured quad — passed as callback to gl.BeginEnd to avoid closure allocation
DrawTexturedQuad = function(qL, qB, qR, qT)
	if qL == nil then
		local tq = pools.scratchTexQuad
		qL, qB, qR, qT = tq.l, tq.b, tq.r, tq.t
		-- Scratch-path quads (tracked minimap overlays) use top-origin mapping.
		glFunc.TexCoord(0, 0)
		glFunc.Vertex(qL, qT)
		glFunc.TexCoord(1, 0)
		glFunc.Vertex(qR, qT)
		glFunc.TexCoord(1, 1)
		glFunc.Vertex(qR, qB)
		glFunc.TexCoord(0, 1)
		glFunc.Vertex(qL, qB)
		return
	end
	-- Explicit-arg path (BlitShiftedTexture) keeps original bottom-origin mapping.
	glFunc.TexCoord(0, 0)
	glFunc.Vertex(qL, qB)
	glFunc.TexCoord(1, 0)
	glFunc.Vertex(qR, qB)
	glFunc.TexCoord(1, 1)
	glFunc.Vertex(qR, qT)
	glFunc.TexCoord(0, 1)
	glFunc.Vertex(qL, qT)
end

-- Blit an oversized R2T texture to screen with smooth camera UV-shift and zoom scaling.
-- The texture was rendered centered at (storedWcx, storedWcz) with storedZoom and storedRotation.
-- The blit positions the oversized quad so the current camera view aligns correctly through the stencil mask.
-- Stencil must already be set up to clip to PIP bounds.
local function BlitShiftedTexture(tex, texWidth, texHeight, storedWcx, storedWcz, storedZoom, storedRotation)
	if not tex then
		return
	end

	local resScale = config.contentResolutionScale

	-- Camera offset since texture was rendered
	local dx = cameraState.wcx - storedWcx
	local dz = cameraState.wcz - storedWcz

	-- Screen-space shift (pre-rotation):
	--   Camera right (dx>0) → content shifts left → negative X
	--   Camera south (dz>0) → content shifts up   → positive Y  (world Z+ = screen Y-)
	local preShiftX = -dx * cameraState.zoom
	local preShiftY = dz * cameraState.zoom

	-- Rotate shift to match the rotation baked into the texture
	local cosA = math.cos(storedRotation)
	local sinA = math.sin(storedRotation)
	local shiftX = preShiftX * cosA - preShiftY * sinA
	local shiftY = preShiftX * sinA + preShiftY * cosA

	-- Zoom scaling: texture was rendered at storedZoom, display at current zoom
	local zoomRatio = storedZoom ~= 0 and (cameraState.zoom / storedZoom) or 1

	-- PIP center in screen coordinates
	local cx = (render.dim.l + render.dim.r) * 0.5
	local cy = (render.dim.b + render.dim.t) * 0.5

	-- Quad size: oversized texture mapped to screen pixels, scaled by zoom ratio
	local halfW = texWidth * zoomRatio / (2 * resScale)
	local halfH = texHeight * zoomRatio / (2 * resScale)

	-- Quad position (centered on PIP + camera shift)
	local qL = cx - halfW + shiftX
	local qB = cy - halfH + shiftY
	local qR = cx + halfW + shiftX
	local qT = cy + halfH + shiftY

	-- Draw textured quad (stencil clips to PIP bounds)
	glFunc.Texture(tex)
	glFunc.BeginEnd(glConst.QUADS, DrawTexturedQuad, qL, qB, qR, qT)
	glFunc.Texture(false)
end

-- Render only the cheap/lightweight layers (ground texture, water, LOS overlay)
-- Called inside R2T context with rotation matrix already set up
-- Engine map overlay (Height / Traversability / Resources) on the pip ground.
-- Mirrors the engine minimap: the active "$info" combiner texture is sampled with
-- the pwr2 UV scale and added with its 0.5 bias removed (MiniMapFragProg.glsl).
-- "los" is excluded because the pip draws its own LOS overlay; in "normal" mode
-- the engine leaves "$info" holding stale data, so the mode gate is required.
shaders.UpdateMinimapInfoOverlay = function()
	local mode = Spring.GetMapDrawMode()
	local active = (mode ~= "normal" and mode ~= "los")
	if mode ~= pipR2T.infoOverlayMode then
		pipR2T.infoOverlayMode = mode
		-- The engine combiner fades a new overlay in at 0.3 alpha per frame; keep
		-- re-rendering the cached ground for a few frames so the pip converges
		pipR2T.infoOverlayRefreshFrames = 12
		pipR2T.contentNeedsUpdate = true
	end
	if active and not pipR2T.infoOverlayUvMultX then
		local info = gl.TextureInfo("$info")
		if info and info.xsize and info.xsize > 0 and info.ysize and info.ysize > 0 then
			pipR2T.infoOverlayUvMultX = (Game.mapSizeX / Game.squareSize) / info.xsize
			pipR2T.infoOverlayUvMultY = (Game.mapSizeZ / Game.squareSize) / info.ysize
		else
			active = false
		end
	end
	if pipR2T.infoOverlayRefreshFrames > 0 then
		pipR2T.infoOverlayRefreshFrames = pipR2T.infoOverlayRefreshFrames - 1
		pipR2T.contentNeedsUpdate = true
	end
	pipR2T.infoOverlayActive = active and shaders.minimapShadingLocs ~= nil
end

-- Bind the minimap+shading(+info overlay) ground shader and its textures
shaders.BindMinimapGround = function()
	gl.UseShader(shaders.minimapShading)
	glFunc.Texture(0, "$minimap")
	glFunc.Texture(1, "$shading")
	local locs = shaders.minimapShadingLocs
	if pipR2T.infoOverlayActive then
		glFunc.Texture(2, "$info")
		gl.Uniform(locs.infoUvMult, pipR2T.infoOverlayUvMultX, pipR2T.infoOverlayUvMultY)
		gl.Uniform(locs.infoTexMul, 1.0)
	elseif locs then
		gl.Uniform(locs.infoTexMul, 0.0)
	end
end

shaders.UnbindMinimapGround = function()
	glFunc.Texture(0, false)
	glFunc.Texture(1, false)
	if pipR2T.infoOverlayActive then
		glFunc.Texture(2, false)
	end
	gl.UseShader(0)
end

local function RenderCheapLayers()
	-- Apply rotation to content if minimap is rotated
	if render.minimapRotation ~= 0 then
		local centerX = render.dim.l + (render.dim.r - render.dim.l) / 2
		local centerY = render.dim.b + (render.dim.t - render.dim.b) / 2
		glFunc.PushMatrix()
		glFunc.Translate(centerX, centerY, 0)
		glFunc.Rotate(render.minimapRotation * 180 / math.pi, 0, 0, 1)
		glFunc.Translate(-centerX, -centerY, 0)
	end

	if uiState.drawingGround then
		-- Validate engine textures are available (may be regenerating after preset change)
		local minimapTexInfo = gl.TextureInfo("$minimap")
		if not minimapTexInfo or minimapTexInfo.xsize <= 0 then
			pipR2T.contentNeedsUpdate = true
			if render.minimapRotation ~= 0 then
				glFunc.PopMatrix()
			end
			return
		end

		-- Draw ground minimap with shading in single pass (matches engine compositing)
		glFunc.Color(1, 1, 1, 1)
		if shaders.minimapShading then
			shaders.BindMinimapGround()
			glFunc.BeginEnd(glConst.QUADS, GroundTextureVertices)
			shaders.UnbindMinimapGround()
		else
			glFunc.Texture("$minimap")
			glFunc.BeginEnd(glConst.QUADS, GroundTextureVertices)
			glFunc.Texture(false)
		end

		-- Draw water and LOS overlays
		DrawWaterAndLOSOverlays()
	end

	-- Draw ground decals on top of ground/water/LOS (multiply-blends against ground color)
	DrawDecalsOverlay()

	-- Pop rotation matrix if it was applied
	if render.minimapRotation ~= 0 then
		glFunc.PopMatrix()
	end
end

function gl4Prim.IsNanoStreamUnitVisible(unitID, viewAllyTeamID)
	if not viewAllyTeamID then
		return true
	end
	local teamID = gl4Icons.unitTeamCache[unitID]
	if not teamID then
		teamID = spFunc.GetUnitTeam(unitID)
		gl4Icons.unitTeamCache[unitID] = teamID
	end
	if not teamID then
		return false
	end
	local allyTeamID = teamAllyTeamCache[teamID]
	if allyTeamID == nil then
		allyTeamID = spFunc.GetTeamAllyTeamID(teamID)
		teamAllyTeamCache[teamID] = allyTeamID
	end
	if allyTeamID == viewAllyTeamID then
		return true
	end
	local losBits = spFunc.GetUnitLosState(unitID, viewAllyTeamID, true)
	return losBits and losBits % 2 == 1 or false
end

function gl4Prim.UpdateNanoStreams()
	local nano = gl4Prim.nanoStreams
	local frame = Spring.GetGameFrame()
	local viewAllyTeamID = miscState.pipViewAllyTeamID
	-- Adaptive cadence: when the previous scan found no active streams, back off to
	-- 3x the interval — idle scans still pay one engine call per builder in view,
	-- and a stream starting shows up at most ~0.2s late
	local scanInterval = nano.count == 0 and nano.SCAN_FRAMES * 3 or nano.SCAN_FRAMES
	if frame < nano.lastScanFrame + scanInterval and viewAllyTeamID == nano.lastViewAllyTeamID then
		return
	end

	nano.lastScanFrame = frame
	nano.lastViewAllyTeamID = viewAllyTeamID

	-- Builder membership: rebuilt only when the unit-rect query refreshes (≤5x/s),
	-- so the per-scan loop touches builders instead of every unit in view
	local builders = pools.pipBuilders
	if not builders then
		builders = {}
		pools.pipBuilders = builders
	end
	if miscState.pipBuildersDirty then
		miscState.pipBuildersDirty = false
		tracy.ZoneBeginN("W:PIP:NanoStreams:BuilderList")
		local units = miscState.pipUnits
		local defCache = gl4Icons.unitDefCache
		local isBuilder = cache.isBuilder
		for i = #builders, 1, -1 do
			builders[i] = nil
		end
		for i = 1, #units do
			local uID = units[i]
			local unitDefID = defCache[uID]
			if not unitDefID then
				unitDefID = spFunc.GetUnitDefID(uID)
				defCache[uID] = unitDefID
			end
			if unitDefID and isBuilder[unitDefID] then
				builders[#builders + 1] = uID
			end
		end
		tracy.ZoneEnd()
	end

	local count = 0
	local data = nano.data
	local maxUnits = Game.maxUnits or 32000
	tracy.ZoneBeginN("W:PIP:NanoStreams:Scan")
	for i = 1, #builders do
		if count >= config.nanoStreamDrawLimit then
			break
		end
		local builderID = builders[i]
		-- Stale entries (unit died since the last requery) fall through harmlessly:
		-- visibility and worker-task queries return nil/false for invalid ids
		if gl4Prim.IsNanoStreamUnitVisible(builderID, viewAllyTeamID) then
			local cmdID, targetID = spFunc.GetUnitWorkerTask(builderID)
			if targetID then
				local targetIsFeature = false
				local resolvedTargetID = targetID
				if targetID >= maxUnits then
					resolvedTargetID = targetID - maxUnits
					targetIsFeature = spFunc.ValidFeatureID(resolvedTargetID)
				elseif not spFunc.ValidUnitID(targetID) then
					targetIsFeature = spFunc.ValidFeatureID(targetID)
				end

				local targetVisible = targetIsFeature or spFunc.ValidUnitID(resolvedTargetID)
				if targetVisible and not targetIsFeature then
					targetVisible = gl4Prim.IsNanoStreamUnitVisible(resolvedTargetID, viewAllyTeamID)
				end
				local targetX, targetY, targetZ
				if targetVisible then
					if targetIsFeature then
						targetX, targetY, targetZ = spFunc.GetFeaturePosition(resolvedTargetID)
						targetVisible = targetX
							and (not viewAllyTeamID or spFunc.IsPosInLos(targetX, targetY, targetZ, viewAllyTeamID))
					else
						targetX, targetY, targetZ = spFunc.GetUnitBasePosition(resolvedTargetID)
					end
				end

				if targetVisible and targetX then
					local originX, _, originZ = spFunc.GetUnitBasePosition(builderID)
					local deltaX, deltaZ = targetX - (originX or targetX), targetZ - (originZ or targetZ)
					if originX and deltaX * deltaX + deltaZ * deltaZ > 4 then
						local teamID = gl4Icons.unitTeamCache[builderID]
						local color = teamColors[teamID]
						local usage = -1
						if config.nanoStreamReflectUsage then
							usage = math.max(0, math.min(1, spFunc.GetUnitCurrentBuildPower(builderID) or 0))
						end
						if cmdID == CMD.RECLAIM then
							usage = usage < 0 and -2 or 2 + usage
						end
						local off = count * nano.INSTANCE_STEP
						data[off + 1] = originX
						data[off + 2] = originZ
						data[off + 3] = targetX
						data[off + 4] = targetZ
						data[off + 5] = 0.3 + (color and color[1] or 1) * 0.7
						data[off + 6] = 0.3 + (color and color[2] or 1) * 0.7
						data[off + 7] = 0.3 + (color and color[3] or 1) * 0.7
						data[off + 8] = usage
						count = count + 1
					end
				end
			end
		end
	end
	tracy.ZoneEnd()
	nano.count = count
	if count > 0 then
		tracy.ZoneBeginN("W:PIP:NanoStreams:Upload")
		nano.vbo:Upload(data, nil, 0, 1, count * nano.INSTANCE_STEP)
		tracy.ZoneEnd()
	end
end

function gl4Prim.DrawNanoStreams()
	local nano = gl4Prim.nanoStreams
	if not config.drawNanoStreams or not nano.enabled or cameraState.zoom < config.nanoStreamMinZoom then
		return
	end
	tracy.ZoneBeginN("W:PIP:NanoStreams")
	gl4Prim.UpdateNanoStreams()
	if nano.count == 0 then
		tracy.ZoneEnd()
		return
	end

	tracy.ZoneBeginN("W:PIP:NanoStreams:Draw")
	local locs = nano.uniformLocs
	local fboW = render.dim.r - render.dim.l
	local fboH = render.dim.t - render.dim.b
	local rotation = render.minimapRotation or 0
	gl.DepthTest(false)
	gl.DepthMask(false)
	gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
	glFunc.Texture(0, nano.TEXTURE)
	gl.UseShader(nano.shader)
	gl.UniformFloat(locs.wtp_scale, wtp.scaleX, wtp.scaleZ)
	gl.UniformFloat(locs.wtp_offset, wtp.offsetX, wtp.offsetZ)
	gl.UniformFloat(locs.ndcScale, 2 / fboW, 2 / fboH)
	gl.UniformFloat(locs.rotSC, math.sin(rotation), math.cos(rotation))
	gl.UniformFloat(locs.rotCenter, fboW * 0.5, fboH * 0.5)
	gl.UniformFloat(locs.gameTime, gameTime)
	gl.UniformFloat(locs.uiScale, render.contentScale or 1)
	gl.UniformFloat(locs.cameraZoom, cameraState.zoom)
	nano.vao:DrawArrays(GL.TRIANGLE_STRIP, 4, 0, nano.count)
	gl.UseShader(0)
	glFunc.Texture(0, false)
	gl.DepthMask(true)
	gl.DepthTest(true)
	tracy.ZoneEnd()
	tracy.ZoneEnd()
end

-- Render the expensive layers (units, features, projectiles, commands, markers, camera bounds)
-- Called inside R2T context for the oversized unitsTex
local function RenderExpensiveLayers()
	if not frameSel then
		frameSel = Spring.GetSelectedUnits()
	end
	local cachedSelectedUnits = frameSel

	-- Apply rotation to all content if minimap is rotated
	if render.minimapRotation ~= 0 then
		local centerX = render.dim.l + (render.dim.r - render.dim.l) / 2
		local centerY = render.dim.b + (render.dim.t - render.dim.b) / 2
		glFunc.PushMatrix()
		glFunc.Translate(centerX, centerY, 0)
		glFunc.Rotate(render.minimapRotation * 180 / math.pi, 0, 0, 1)
		glFunc.Translate(-centerX, -centerY, 0)
	end

	-- Measure draw time for performance monitoring
	local drawStartTime = os.clock()
	DrawUnitsAndFeatures(cachedSelectedUnits)
	local histMode = miscState.hist.mode
	if not histMode then
		gl4Prim.DrawNanoStreams()
	end
	pipR2T.contentLastDrawTime = os.clock() - drawStartTime

	if not histMode then
		DrawCommandQueuesOverlay(cachedSelectedUnits)
		DrawCommandFXOverlay()
	end

	-- Pop rotation matrix if it was applied
	if render.minimapRotation ~= 0 then
		glFunc.PopMatrix()
	end
end

-- Pre-created R2T draw function for units texture (avoids per-update closure allocation)
local function unitsR2TDraw()
	local u = pools.unitsR2T
	local uW, uH = u.uW, u.uH

	-- Use the rotation captured by UpdateR2TUnits
	render.minimapRotation = u.currentRotation

	glFunc.Translate(-1, -1, 0)
	glFunc.Scale(2 / uW, 2 / uH, 0)

	-- Use separate blend for alpha: color blends normally, alpha accumulates
	-- correctly for later premultiplied compositing (avoids alpha^2 darkening)
	gl.BlendFuncSeparate(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA, GL.ONE, GL.ONE_MINUS_SRC_ALPHA)

	-- Save current dimensions
	pools.savedDim.l, pools.savedDim.r, pools.savedDim.b, pools.savedDim.t =
		render.dim.l, render.dim.r, render.dim.b, render.dim.t

	-- Set oversized dimensions; contentScale = resScale so RecalcWorldCoords
	-- keeps the margin expansion in world-space bounds.
	render.dim.l, render.dim.b, render.dim.r, render.dim.t = 0, 0, uW, uH
	render.contentScale = u.resScale
	RecalculateWorldCoordinates()

	-- Store world bounds and camera state for the compositing blit
	pipR2T.unitsWorld.l = render.world.l
	pipR2T.unitsWorld.r = render.world.r
	pipR2T.unitsWorld.b = render.world.b
	pipR2T.unitsWorld.t = render.world.t
	pipR2T.unitsZoom = cameraState.zoom
	pipR2T.unitsRotation = render.minimapRotation
	pipR2T.unitsWcx = cameraState.wcx
	pipR2T.unitsWcz = cameraState.wcz

	-- Use pcall so restore always runs even if rendering errors
	local ok, err = pcall(RenderExpensiveLayers)
	if not ok then
		Spring.Echo("[PIP] Units render error: " .. tostring(err))
		-- Emergency GL state cleanup: RenderExpensiveLayers may have left dirty state
		gl.UseShader(0)
		glFunc.Texture(0, false)
		glFunc.Texture(1, false)
		glFunc.Texture(false)
		gl.Scissor(false)
		gl.BlendEquation(GL.FUNC_ADD)
	end

	-- Restore blending and original values
	gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
	render.contentScale = 1
	render.dim.l, render.dim.r, render.dim.b, render.dim.t =
		pools.savedDim.l, pools.savedDim.r, pools.savedDim.b, pools.savedDim.t
	RecalculateWorldCoordinates()
	RecalculateGroundTextureCoordinates()
end

-- Full render for fallback when unitsTex is not available
local function RenderPipContents()
	-- Use frame-cached selected units to avoid redundant API call
	if not frameSel then
		frameSel = Spring.GetSelectedUnits()
	end
	local cachedSelectedUnits = frameSel

	-- Apply rotation to all content if minimap is rotated
	if render.minimapRotation ~= 0 then
		local centerX = render.dim.l + (render.dim.r - render.dim.l) / 2
		local centerY = render.dim.b + (render.dim.t - render.dim.b) / 2
		glFunc.PushMatrix()
		glFunc.Translate(centerX, centerY, 0)
		glFunc.Rotate(render.minimapRotation * 180 / math.pi, 0, 0, 1)
		glFunc.Translate(-centerX, -centerY, 0)
	end

	if uiState.drawingGround then
		-- Validate engine textures are available (may be regenerating after preset change)
		local minimapTexInfo = gl.TextureInfo("$minimap")
		if not minimapTexInfo or minimapTexInfo.xsize <= 0 then
			pipR2T.contentNeedsUpdate = true
			if render.minimapRotation ~= 0 then
				glFunc.PopMatrix()
			end
			return
		end

		-- Draw ground minimap with shading in single pass (matches engine compositing)
		glFunc.Color(1, 1, 1, 1)
		if shaders.minimapShading then
			shaders.BindMinimapGround()
			glFunc.BeginEnd(glConst.QUADS, GroundTextureVertices)
			shaders.UnbindMinimapGround()
		else
			glFunc.Texture("$minimap")
			glFunc.BeginEnd(glConst.QUADS, GroundTextureVertices)
			glFunc.Texture(false)
		end

		-- Draw water and LOS overlays
		DrawWaterAndLOSOverlays()
	end

	-- Draw ground decals (before units so they appear below)
	DrawDecalsOverlay()
	if not miscState.hist.mode then
		pools.DrawCursorGlow(WG.allycursors, 1)
	end

	-- Measure draw time for performance monitoring
	local drawStartTime = os.clock()
	DrawUnitsAndFeatures(cachedSelectedUnits)
	pipR2T.contentLastDrawTime = os.clock() - drawStartTime

	if not miscState.hist.mode then
		DrawCommandQueuesOverlay(cachedSelectedUnits)
		DrawCommandFXOverlay()
	end

	-- Pop rotation matrix if it was applied
	if render.minimapRotation ~= 0 then
		glFunc.PopMatrix()
	end

	-- Blit map ruler AFTER rotation pop so marks stay at screen edges
	-- The ruler texture already maps world coordinates for the current rotation angle
	if uiState.drawingGround and config.showMapRuler then
		local _, _, spec = spFunc.GetPlayerInfo(Spring.GetLocalPlayerID(), false)
		if not spec then
			BlitMapRuler()
		end
	end

	-- NOTE: DrawInMiniMap overlays are now rendered in DrawScreen after the R2T is blitted,
	-- because matrix manipulation doesn't work correctly inside the R2T context.
end

-- Helper function to draw box selection rectangle
local function DrawBoxSelection()
	if not interactionState.areBoxSelecting then
		return
	end

	-- Don't draw box selection when tracking a player's camera
	if interactionState.trackingPlayerID then
		return
	end

	-- Don't draw box selection when tracking a player's camera
	if interactionState.trackingPlayerID then
		return
	end

	local minX = math.max(math.min(interactionState.boxSelectStartX, interactionState.boxSelectEndX), render.dim.l)
	local maxX = math.min(math.max(interactionState.boxSelectStartX, interactionState.boxSelectEndX), render.dim.r)
	local minY = math.max(math.min(interactionState.boxSelectStartY, interactionState.boxSelectEndY), render.dim.b)
	local maxY = math.min(math.max(interactionState.boxSelectStartY, interactionState.boxSelectEndY), render.dim.t)

	-- Check if selectionbox widget is enabled
	local selectionboxEnabled = widgetHandler:IsWidgetKnown("Selectionbox")
		and (widgetHandler.orderList.Selectionbox and widgetHandler.knownWidgets.Selectionbox.active)

	-- Get modifier key states (ignoring alt as requested)
	local alt, ctrl, meta, shift = Spring.GetModKeyState()

	-- Determine background color based on modifier keys (only if selectionbox widget is enabled)
	local bgAlpha = 0.03
	if selectionboxEnabled and ctrl then
		-- Red background when ctrl is held
		glFunc.Color(1, 0.25, 0.25, bgAlpha)
	elseif selectionboxEnabled and shift then
		-- Green background when shift is held
		glFunc.Color(0.45, 1, 0.45, bgAlpha)
	else
		-- White background for normal selection
		glFunc.Color(1, 1, 1, bgAlpha * 0.8)
	end

	glFunc.Texture(false)
	glFunc.BeginEnd(glConst.QUADS, function()
		glFunc.Vertex(minX, minY)
		glFunc.Vertex(maxX, minY)
		glFunc.Vertex(maxX, maxY)
		glFunc.Vertex(minX, maxY)
	end)

	gl.PolygonMode(GL.FRONT_AND_BACK, GL.LINE)
	glFunc.LineWidth(2.0 + 2.5)
	glFunc.Color(0, 0, 0, 0.12)
	glFunc.BeginEnd(glConst.QUADS, function()
		glFunc.Vertex(minX, minY)
		glFunc.Vertex(maxX, minY)
		glFunc.Vertex(maxX, maxY)
		glFunc.Vertex(minX, maxY)
	end)

	-- Use stipple line only if selectionbox widget is enabled, otherwise use normal line
	if selectionboxEnabled then
		gl.LineStipple(true)
	end
	glFunc.LineWidth(2.0)

	-- Determine line color based on modifier keys (only if selectionbox widget is enabled)
	if selectionboxEnabled and ctrl then
		-- Bright red when ctrl is held
		glFunc.Color(1, 0.82, 0.82, 1)
	elseif selectionboxEnabled and shift then
		-- Bright green when shift is held
		glFunc.Color(0.92, 1, 0.92, 1)
	else
		-- White for normal selection
		glFunc.Color(1, 1, 1, 1)
	end

	glFunc.BeginEnd(glConst.QUADS, function()
		glFunc.Vertex(minX, minY)
		glFunc.Vertex(maxX, minY)
		glFunc.Vertex(maxX, maxY)
		glFunc.Vertex(minX, maxY)
	end)
	gl.PolygonMode(GL.FRONT_AND_BACK, GL.FILL)
	if selectionboxEnabled then
		gl.LineStipple(false)
	end
	glFunc.LineWidth(1.0)
end

local function DrawAreaCommand()
	if not interactionState.areAreaDragging then
		return
	end

	local mx, my = spFunc.GetMouseState()
	local _, cmdID = Spring.GetActiveCommand()
	if not cmdID or cmdID <= 0 then
		return
	end

	-- Calculate center and current mouse position in screen coordinates
	local centerX = interactionState.areaCommandStartX
	local centerY = interactionState.areaCommandStartY

	-- Calculate radius in screen space (pixels)
	local dx = mx - centerX
	local dy = my - centerY
	local radius = math.sqrt(dx * dx + dy * dy)

	-- Only draw if dragged more than 5 pixels
	if radius < 5 then
		return
	end

	-- Get command color
	local color = cmdColors[cmdID] or cmdColors.unknown

	-- Draw filled circle with command color using additive blending
	glFunc.Texture(false)
	gl.Blending(GL.SRC_ALPHA, GL.ONE)

	-- Enable scissor test to clamp drawing to PIP bounds
	gl.Scissor(render.dim.l, render.dim.b, render.dim.r - render.dim.l, render.dim.t - render.dim.b)

	-- Draw filled circle with vibrant colors
	glFunc.Color(color[1], color[2], color[3], 0.25)
	local segments = math.max(16, math.min(64, math.floor(radius / 3)))
	glFunc.BeginEnd(GL.TRIANGLE_FAN, function()
		glFunc.Vertex(centerX, centerY)
		for i = 0, segments do
			local angle = (i / segments) * 2 * math.pi
			local x = centerX + math.cos(angle) * radius
			local y = centerY + math.sin(angle) * radius
			glFunc.Vertex(x, y)
		end
	end)

	-- Disable scissor test

	-- Reset
	gl.Scissor(false)
	gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
	glFunc.Color(1, 1, 1, 1)
end

-- The area l, b, r, t without the part inL, inB, inR, inT
function pools.DrawQuadsAround(l, b, r, t, inL, inB, inR, inT)
	local vertex = glFunc.Vertex
	vertex(l, b) -- below
	vertex(r, b)
	vertex(r, inB)
	vertex(l, inB)
	vertex(l, inT) -- above
	vertex(r, inT)
	vertex(r, t)
	vertex(l, t)
	vertex(l, inB) -- left
	vertex(inL, inB)
	vertex(inL, inT)
	vertex(l, inT)
	vertex(inR, inB) -- right
	vertex(r, inB)
	vertex(r, inT)
	vertex(inR, inT)
end

-- How far along the line from 0, 0 to x, y (1 = its end) it enters the box l, b, r, t; huge when it doesn't
function pools.LineEntersBox(x, y, l, b, r, t)
	local x1, x2, y1, y2 = l / x, r / x, b / y, t / y
	local enter = math.max(math.min(x1, x2), math.min(y1, y2))
	local leave = math.min(math.max(x1, x2), math.max(y1, y2))
	return enter > 0 and enter < leave and enter or math.huge
end

-- Arrows at the PIP's edge towards the map markers outside its view, in their player's colour
pools.markerArrows = {}
function pools.DrawMarkerArrows()
	local markers = miscState.shownMarkers
	local cfg = config.mapMarker
	if #markers == 0 or cfg.arrowSize <= 0 then
		return
	end
	local size = cfg.arrowSize * render.widgetScale
	local gap = size * 0.25
	local halfW, halfH = (render.dim.r - render.dim.l) / 2, (render.dim.t - render.dim.b) / 2
	local centerX, centerY = render.dim.l + halfW, render.dim.b + halfH
	local cosR, sinR = math.cos(render.minimapRotation), math.sin(render.minimapRotation)
	local corner = interactionState.pipMinimapBounds
	local now = os.clock()
	local arrows, n = pools.markerArrows, 0
	for i = 1, #markers do
		local marker = markers[i]
		local px, py = WorldToPipCoords(marker.x, marker.z)
		px, py = px - centerX, py - centerY
		local x, y = px * cosR - py * sinR, px * sinR + py * cosR
		local outside = math.max(math.abs(x) - halfW, math.abs(y) - halfH)
		if outside > 0 and not marker.hidden then
			local r, g, b, alpha = pools.MapMarkerColor(marker, now)
			alpha = alpha * math.min(1, outside / size)
			if alpha > 0 then
				-- its tip stops short of the PIP's edge and of the corner minimap
				local reach = math.min((halfW - gap) / math.abs(x), (halfH - gap) / math.abs(y))
				if corner then
					local l, b2 = corner.l - gap - centerX, corner.b - gap - centerY
					local r2, t = corner.r + gap - centerX, corner.t + gap - centerY
					reach = math.min(reach, pools.LineEntersBox(x, y, l, b2, r2, t))
				end
				local age = now - marker.time
				local dist = math.sqrt(x * x + y * y)
				local pull = 0 -- it draws back and pokes once per beat
				if cfg.beatTime > 0 then
					pull = 0.2 * size * math.sin(math.pi * math.min(1, (age / cfg.beatTime % 1) * 2))
				end
				local start = math.max(0, 1 - age / 0.4)
				n = n + 1
				local a = arrows[n] or {}
				arrows[n] = a
				a.dx, a.dy = x / dist, y / dist
				a.x, a.y = centerX + x * reach - a.dx * pull, centerY + y * reach - a.dy * pull
				a.size = size * (1 + 0.8 * start * start)
				a.r, a.g, a.b, a.alpha = r, g, b, alpha
			end
		end
	end
	if n > 0 then
		glFunc.Texture(false)
		glFunc.BeginEnd(GL.TRIANGLES, pools.MarkerArrowVertices, arrows, n)
		glFunc.Color(1, 1, 1, 1)
	end
end

-- The arrow's outlines for a length of 1: how far ahead of its tip the front is, the back corners' and the
-- notch's distance behind it and the half width
pools.markerArrowLayers = {
	{ 0.199, 1.177, 0.605, 0.86 }, -- dark backing
	{ 0, 1, 0.44, 0.77 }, -- light rim
	{ -0.137, 0.879, 0.326, 0.708 }, -- the colour
}
function pools.MarkerArrowVertices(arrows, n)
	local vertex, color = glFunc.Vertex, glFunc.Color
	for i = 1, n do
		local a = arrows[i]
		local x, y, size = a.x, a.y, a.size
		local dx, dy = a.dx * size, a.dy * size
		for layer = 1, 3 do
			local shape = pools.markerArrowLayers[layer]
			local front, back, side, notch = shape[1], shape[2], shape[3], shape[4]
			if layer == 1 then
				color(0, 0, 0, a.alpha * 0.65)
			elseif layer == 2 then
				color(a.r + (1 - a.r) * 0.6, a.g + (1 - a.g) * 0.6, a.b + (1 - a.b) * 0.6, a.alpha)
			else
				color(a.r, a.g, a.b, a.alpha)
			end
			vertex(x + dx * front, y + dy * front)
			vertex(x - dx * back - dy * side, y - dy * back + dx * side)
			vertex(x - dx * notch, y - dy * notch)
			vertex(x + dx * front, y + dy * front)
			vertex(x - dx * notch, y - dy * notch)
			vertex(x - dx * back + dy * side, y - dy * back - dx * side)
		end
	end
end

-- The map markers on the corner minimap: diamonds in their player's colour, large in the first moment
function pools.CornerMarkerVertices(left, bottom, width, height)
	local vertex = glFunc.Vertex
	local markers = miscState.shownMarkers
	local now = os.clock()
	for i = 1, #markers do
		local marker = markers[i]
		local r, g, b, alpha = pools.MapMarkerColor(marker, now)
		if alpha > 0 and not marker.hidden then
			local start = math.max(0, 1 - (now - marker.time) / 0.4)
			local size = math.max(3, math.min(width, height) * 0.045) * (1 + 1.5 * start * start)
			local x = left + math.max(size, math.min(width - size, marker.x / mapInfo.mapSizeX * width))
			local y = bottom + math.max(size, math.min(height - size, (1 - marker.z / mapInfo.mapSizeZ) * height))
			for layer = 1, 2 do
				local half = layer == 1 and size * 1.5 or size
				if layer == 1 then
					glFunc.Color(0, 0, 0, alpha * 0.7)
				else
					glFunc.Color(r, g, b, alpha)
				end
				vertex(x - half, y)
				vertex(x, y - half)
				vertex(x + half, y)
				vertex(x, y + half)
			end
		end
	end
end

-- Helper function to draw a minimap overlay in PIP corner when tracking a player camera
-- Shows map with LOS overlay and a rectangle indicating the current PIP view
-- Also shown for players (not just spectators tracking others) and when hovering
-- Setting PipMinimapUnits: the engine draws every unit icon onto the pip minimap, from the same view as the PIP.
-- They render into a small texture a few times a second: a whole-map icon pass every frame costs about what the
-- engine minimap does. `left`, `bottom`, `width`, `height`: the unrotated map inside the rotation matrix.
pools.cornerUnits = {}
function pools.DrawCornerUnits(left, bottom, width, height)
	if not config.minimapShowUnits or not gl4Icons.engineIconsAvailable or not gl.R2tHelper then
		if pools.cornerUnitsTex then
			gl.DeleteTexture(pools.cornerUnitsTex)
			pools.cornerUnitsTex = nil
		end
		return
	end
	if miscState.hist.mode then
		return -- live units on a rewound picture
	end
	local state = pools.cornerUnits
	local w, h = math.floor(width + 0.5), math.floor(height + 0.5)
	if w < 8 or h < 8 then
		return
	end
	if pools.cornerUnitsTex and (state.w ~= w or state.h ~= h) then
		gl.DeleteTexture(pools.cornerUnitsTex)
		pools.cornerUnitsTex = nil
	end
	if not pools.cornerUnitsTex then
		pools.cornerUnitsTex = gl.CreateTexture(w, h, {
			target = GL.TEXTURE_2D,
			format = GL.RGBA8,
			fbo = true,
			min_filter = GL.LINEAR,
			mag_filter = GL.LINEAR,
			wrap_s = GL.CLAMP_TO_EDGE,
			wrap_t = GL.CLAMP_TO_EDGE,
		})
		if not pools.cornerUnitsTex then
			return
		end
		state.w, state.h, state.nextTime = w, h, 0
	end

	-- the perspective the PIP's own engine icons use (DrawEngineIcons)
	local _, fullview = Spring.GetSpectatingState()
	local viewAllyTeam = miscState.pipViewAllyTeamID
	if viewAllyTeam and not fullview and viewAllyTeam ~= Spring.GetLocalAllyTeamID() then
		viewAllyTeam = nil
	end
	local highlight = interactionState.trackingPlayerID == nil
	local rotation = render.minimapRotation or 0
	local now = os.clock()
	if
		now >= state.nextTime
		or state.view ~= viewAllyTeam
		or state.fullview ~= fullview
		or state.rotation ~= rotation
		or state.highlight ~= highlight
	then
		local _, _, paused = Spring.GetGameSpeed()
		local interval = 1 / config.minimapUnitsUpdateRate
		state.nextTime = now + (paused and math.max(interval, config.pausedUpdateInterval) or interval)
		state.view, state.fullview, state.rotation, state.highlight = viewAllyTeam, fullview, rotation, highlight

		-- sized like the PIP's icons at this scale (pixels grow with the root of the zoom), at least 1.5 px
		local zoom = w / mapInfo.mapSizeX
		local resBoost = 1.0 + 0.18 * math.min(math.max((render.vsy - 1080) / (2880 - 1080), 0), 1)
		local iconSize = gl4Icons.GetIconBaseSize()
			* (mapInfo.mapSizeX * mapInfo.mapSizeZ / 40000) ^ 0.25
			* resBoost
			* config.minimapUnitIconScale
			/ math.sqrt(zoom)
		state.iconSize = math.max(iconSize, 1.5 / zoom)
		gl.R2tHelper.RenderToTexture(pools.cornerUnitsTex, pools.CornerUnitsR2TDraw, true)
	end
	gl.R2tHelper.BlendTexRect(pools.cornerUnitsTex, left, bottom, left + width, bottom + height, true)
end

function pools.CornerUnitsR2TDraw()
	local state = pools.cornerUnits
	-- (left, top) of the map to the top left
	glFunc.Translate(-1, 1, 0)
	glFunc.Scale(2, -2, 1)
	gl.BlendFuncSeparate(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA, GL.ONE, GL.ONE_MINUS_SRC_ALPHA)
	local sizeX, sizeZ = mapInfo.mapSizeX, mapInfo.mapSizeZ
	if state.view then
		gl.DrawMiniMapIcons(0, 0, sizeX, sizeZ, state.iconSize, state.view, false, state.highlight, state.rotation)
	else
		gl.DrawMiniMapIcons(0, 0, sizeX, sizeZ, state.iconSize, nil, nil, state.highlight, state.rotation)
	end
end

local function DrawTrackedPlayerMinimap()
	-- In minimap mode, don't show the pip-minimap overlay (we ARE the minimap)
	-- Exception: when tracking a player camera or TV mode, the minimap is zoomed in so we need the overview
	if isMinimapMode and not interactionState.trackingPlayerID and not miscState.tvEnabled then
		interactionState.pipMinimapBounds = nil
		return
	end

	-- Show for players OR when tracking a player camera OR when hovering OR during activity focus
	local showForPlayer = not cameraState.mySpecState -- Show for players
	local showForTracking = interactionState.trackingPlayerID ~= nil -- Show when tracking
	local showForHover = interactionState.isMouseOverPip -- Show when hovering
	local showForActivityFocus = config.activityFocusShowMinimap and miscState.activityFocusActive -- Show during map marker focus
	local showForTV = miscState.tvEnabled -- Show during TV mode

	-- Hide pip-minimap when the game is over and TV is zooming out to overview (already showing the whole map)
	if showForTV and (miscState.isGameOver or pipTV.director.effectiveGameOver) then
		showForTV = false
	end

	if
		not showForPlayer
		and not showForTracking
		and not showForHover
		and not showForActivityFocus
		and not showForTV
	then
		interactionState.pipMinimapBounds = nil
		return
	end

	-- Get team for LOS overlay
	local teamID
	if interactionState.trackingPlayerID then
		local playerName, active, isSpec
		playerName, active, isSpec, teamID = spFunc.GetPlayerInfo(interactionState.trackingPlayerID, false)
	else
		-- Use local player's team
		teamID = Spring.GetLocalTeamID()
	end
	if not teamID then
		interactionState.pipMinimapBounds = nil
		return
	end

	-- Calculate minimap dimensions - use hover size if hovering or TV/activity active, otherwise normal size
	local pipWidth = render.dim.r - render.dim.l
	local pipHeight = render.dim.t - render.dim.b
	-- (following a player's camera it can't be clicked, so hovering doesn't enlarge it)
	local useEnlargedSize = (showForHover and not showForTracking) or showForTV or showForActivityFocus
	local heightPercent
	if config.minimapShowUnits and gl4Icons.engineIconsAvailable then
		heightPercent = useEnlargedSize and config.minimapUnitsHoverHeightPercent or config.minimapUnitsHeightPercent
	else
		heightPercent = useEnlargedSize and config.minimapHoverHeightPercent or config.minimapHeightPercent
	end
	local minimapHeight = math.floor(pipHeight * heightPercent)

	-- Check if map is rotated 90°/270° — swap aspect ratio so minimap container matches rotated content
	local isRotated90 = false
	if render.minimapRotation then
		local rotDeg = math.abs(render.minimapRotation * 180 / math.pi) % 180
		if rotDeg > 45 and rotDeg < 135 then
			isRotated90 = true
		end
	end
	local naturalAspect = mapInfo.mapSizeX / mapInfo.mapSizeZ -- true (unrotated) map aspect
	local mapAspect = isRotated90 and (mapInfo.mapSizeZ / mapInfo.mapSizeX) or naturalAspect
	local minimapWidth
	if isRotated90 and naturalAspect > 1 then
		-- Wide map rotated: keep the longest dimension the same as unrotated
		-- Unrotated width would be minimapHeight * naturalAspect (the longest dim)
		-- Use that as the new height, derive width from rotated aspect
		local unrotatedWidth = math.floor(minimapHeight * naturalAspect)
		minimapHeight = unrotatedWidth
		minimapWidth = math.floor(minimapHeight * mapAspect)
	elseif isRotated90 and naturalAspect <= 1 then
		-- Tall map rotated: it becomes wide, keep height as-is
		minimapWidth = math.floor(minimapHeight * mapAspect)
	else
		minimapWidth = math.floor(minimapHeight * naturalAspect)
	end

	-- Clamp to reasonable size
	minimapWidth = math.min(minimapWidth, math.floor(pipWidth * 0.35))
	minimapHeight = math.floor(minimapWidth / mapAspect)

	-- Position based on config corner setting
	-- 1=bottom-left, 2=bottom-right, 3=top-left, 4=top-right
	-- When tracking units, add cornerSize offset; otherwise stick to PIP edge
	local isTrackingUnits = interactionState.areTracking and #interactionState.areTracking > 0
	local cornerSize = isTrackingUnits and math.floor(render.elementCorner * 0.6) or 0
	local borderOffset = isTrackingUnits and 1 or 0 -- Touch the team color border, or snap to edge
	local mmLeft, mmBottom, mmRight, mmTop
	local corner = config.pipMinimapCorner or 1

	if corner == 1 then -- bottom-left
		mmLeft = render.dim.l + cornerSize + borderOffset
		mmBottom = render.dim.b + cornerSize + borderOffset
		mmRight = mmLeft + minimapWidth
		mmTop = mmBottom + minimapHeight
	elseif corner == 2 then -- bottom-right
		mmRight = render.dim.r - cornerSize - borderOffset
		mmBottom = render.dim.b + cornerSize + borderOffset
		mmLeft = mmRight - minimapWidth
		mmTop = mmBottom + minimapHeight
	elseif corner == 3 then -- top-left
		mmLeft = render.dim.l + cornerSize + borderOffset
		mmTop = render.dim.t - cornerSize - borderOffset
		mmRight = mmLeft + minimapWidth
		mmBottom = mmTop - minimapHeight
	else -- top-right (4)
		mmRight = render.dim.r - cornerSize - borderOffset
		mmTop = render.dim.t - cornerSize - borderOffset
		mmLeft = mmRight - minimapWidth
		mmBottom = mmTop - minimapHeight
	end

	-- Store minimap bounds for click handling (include the border)
	interactionState.pipMinimapBounds = {
		l = corner == 2 and (mmLeft - 3) or mmLeft,
		r = corner == 1 and (mmRight + 3) or mmRight,
		b = corner >= 3 and (mmBottom - 3) or mmBottom,
		t = corner <= 2 and (mmTop + 3) or mmTop,
		-- Store actual drawing bounds (without border) for coordinate conversion
		drawL = mmLeft,
		drawR = mmRight,
		drawB = mmBottom,
		drawT = mmTop,
	}

	-- Determine which corner faces PIP center for chamfer and border
	-- bottom-left: chamfer top-right, border top+right
	-- bottom-right: chamfer top-left, border top+left
	-- top-left: chamfer bottom-right, border bottom+right
	-- top-right: chamfer bottom-left, border bottom+left
	local chamferSize = math.floor(minimapHeight * 0.06)

	glFunc.Color(0, 0, 0, 0.85)
	if corner == 1 then -- bottom-left: chamfer top-right
		glFunc.BeginEnd(GL.POLYGON, function()
			glFunc.Vertex(mmLeft, mmBottom)
			glFunc.Vertex(mmRight + 3, mmBottom)
			glFunc.Vertex(mmRight + 3, mmTop + 3 - chamferSize)
			glFunc.Vertex(mmRight + 3 - chamferSize, mmTop + 3)
			glFunc.Vertex(mmLeft, mmTop + 3)
		end)
	elseif corner == 2 then -- bottom-right: chamfer top-left
		glFunc.BeginEnd(GL.POLYGON, function()
			glFunc.Vertex(mmRight, mmBottom)
			glFunc.Vertex(mmRight, mmTop + 3)
			glFunc.Vertex(mmLeft - 3 + chamferSize, mmTop + 3)
			glFunc.Vertex(mmLeft - 3, mmTop + 3 - chamferSize)
			glFunc.Vertex(mmLeft - 3, mmBottom)
		end)
	elseif corner == 3 then -- top-left: chamfer bottom-right
		glFunc.BeginEnd(GL.POLYGON, function()
			glFunc.Vertex(mmLeft, mmTop)
			glFunc.Vertex(mmLeft, mmBottom - 3)
			glFunc.Vertex(mmRight + 3 - chamferSize, mmBottom - 3)
			glFunc.Vertex(mmRight + 3, mmBottom - 3 + chamferSize)
			glFunc.Vertex(mmRight + 3, mmTop)
		end)
	else -- top-right: chamfer bottom-left
		glFunc.BeginEnd(GL.POLYGON, function()
			glFunc.Vertex(mmRight, mmTop)
			glFunc.Vertex(mmLeft - 3, mmTop)
			glFunc.Vertex(mmLeft - 3, mmBottom - 3 + chamferSize)
			glFunc.Vertex(mmLeft - 3 + chamferSize, mmBottom - 3)
			glFunc.Vertex(mmRight, mmBottom - 3)
		end)
	end

	-- Draw border on sides facing PIP center
	glFunc.Color(0.5, 0.5, 0.5, 0.6)
	glFunc.LineWidth(1)
	if corner == 1 then -- bottom-left: border top+right
		glFunc.BeginEnd(GL.LINE_STRIP, function()
			glFunc.Vertex(mmLeft, mmTop + 3)
			glFunc.Vertex(mmRight + 3 - chamferSize, mmTop + 3)
			glFunc.Vertex(mmRight + 3, mmTop + 3 - chamferSize)
			glFunc.Vertex(mmRight + 3, mmBottom)
		end)
	elseif corner == 2 then -- bottom-right: border top+left
		glFunc.BeginEnd(GL.LINE_STRIP, function()
			glFunc.Vertex(mmRight, mmTop + 3)
			glFunc.Vertex(mmLeft - 3 + chamferSize, mmTop + 3)
			glFunc.Vertex(mmLeft - 3, mmTop + 3 - chamferSize)
			glFunc.Vertex(mmLeft - 3, mmBottom)
		end)
	elseif corner == 3 then -- top-left: border bottom+right
		glFunc.BeginEnd(GL.LINE_STRIP, function()
			glFunc.Vertex(mmLeft, mmBottom - 3)
			glFunc.Vertex(mmRight + 3 - chamferSize, mmBottom - 3)
			glFunc.Vertex(mmRight + 3, mmBottom - 3 + chamferSize)
			glFunc.Vertex(mmRight + 3, mmTop)
		end)
	else -- top-right: border bottom+left
		glFunc.BeginEnd(GL.LINE_STRIP, function()
			glFunc.Vertex(mmRight, mmBottom - 3)
			glFunc.Vertex(mmLeft - 3 + chamferSize, mmBottom - 3)
			glFunc.Vertex(mmLeft - 3, mmBottom - 3 + chamferSize)
			glFunc.Vertex(mmLeft - 3, mmTop)
		end)
	end

	-- Apply rotation for minimap content
	local mmCenterX = (mmLeft + mmRight) / 2
	local mmCenterY = (mmBottom + mmTop) / 2

	-- When rotated 90°/270°, content inside the rotation matrix must use swapped width/height
	-- so that after rotation it visually fills the container (which has the rotated aspect ratio)
	local cLeft, cRight, cBottom, cTop, cWidth, cHeight
	if isRotated90 then
		cWidth = minimapHeight -- container height becomes content width (will rotate to visual height)
		cHeight = minimapWidth -- container width becomes content height (will rotate to visual width)
		cLeft = mmCenterX - cWidth / 2
		cRight = mmCenterX + cWidth / 2
		cBottom = mmCenterY - cHeight / 2
		cTop = mmCenterY + cHeight / 2
	else
		cLeft, cRight, cBottom, cTop = mmLeft, mmRight, mmBottom, mmTop
		cWidth = minimapWidth
		cHeight = minimapHeight
	end

	if render.minimapRotation ~= 0 then
		glFunc.PushMatrix()
		glFunc.Translate(mmCenterX, mmCenterY, 0)
		glFunc.Rotate(render.minimapRotation * 180 / math.pi, 0, 0, 1)
		glFunc.Translate(-mmCenterX, -mmCenterY, 0)
	end

	-- Draw minimap ground texture with shading in single pass (matches engine compositing)
	glFunc.Color(1, 1, 1, 1)
	if shaders.minimapShading then
		shaders.BindMinimapGround()
		pools.scratchTexQuad.l = cLeft
		pools.scratchTexQuad.b = cBottom
		pools.scratchTexQuad.r = cRight
		pools.scratchTexQuad.t = cTop
		glFunc.BeginEnd(GL.QUADS, DrawTexturedQuad)
		shaders.UnbindMinimapGround()
	else
		glFunc.Texture("$minimap")
		pools.scratchTexQuad.l = cLeft
		pools.scratchTexQuad.b = cBottom
		pools.scratchTexQuad.r = cRight
		pools.scratchTexQuad.t = cTop
		glFunc.BeginEnd(GL.QUADS, DrawTexturedQuad)
		glFunc.Texture(false)
	end

	-- Draw water/lava/void overlay
	if mapInfo.isLava then
		UpdateLavaRenderState()
	end
	if mapInfo.hasWater and shaders.water then
		gl.UseShader(shaders.water)
		shaders.SetWaterDynamicUniforms()
		glFunc.Color(1, 1, 1, 1)
		pools.scratchTexQuad.l = cLeft
		pools.scratchTexQuad.b = cBottom
		pools.scratchTexQuad.r = cRight
		pools.scratchTexQuad.t = cTop
		glFunc.BeginEnd(GL.QUADS, DrawTexturedQuad)
		glFunc.Texture(0, false)
		if mapInfo.lavaDiffuseEmitTex then
			glFunc.Texture(1, false)
		end
		if mapInfo.lavaDistortionTex then
			glFunc.Texture(2, false)
		end
		gl.UseShader(0)
	end

	-- Draw LOS overlay on minimap (only after game has started and when LOS should be shown)
	local shouldShowLOS = miscState.hist.LosView()
	if config.showLosOverlay and shouldShowLOS and pipR2T.losTex and gameHasStarted then
		-- Engine-like reverse-subtract: result_rgb = dst - src (subtractive darkening)
		gl.BlendEquationSeparate(GL.FUNC_REVERSE_SUBTRACT, GL.FUNC_ADD)
		gl.BlendFuncSeparate(GL.ONE, GL.ONE, GL.ZERO, GL.ONE)
		glFunc.Color(1, 1, 1, 0)
		glFunc.Texture(pipR2T.losTex)
		pools.scratchTexQuad.l = cLeft
		pools.scratchTexQuad.b = cBottom
		pools.scratchTexQuad.r = cRight
		pools.scratchTexQuad.t = cTop
		glFunc.BeginEnd(GL.QUADS, DrawTexturedQuad)
		glFunc.Texture(false)
		gl.BlendEquation(GL.FUNC_ADD)
		gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
	end

	-- Shroud over ground never seen (premultiplied)
	gl.Blending(GL.ONE, GL.ONE_MINUS_SRC_ALPHA)
	pools.DrawShroud(cLeft, cBottom, cRight, cTop)
	gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)

	pools.DrawCornerUnits(cLeft, cBottom, cWidth, cHeight)

	-- Draw view rectangle (dynamic, updates every frame)
	local worldL = math.max(0, math.min(mapInfo.mapSizeX, render.world.l))
	local worldR = math.max(0, math.min(mapInfo.mapSizeX, render.world.r))
	local worldT = math.max(0, math.min(mapInfo.mapSizeZ, render.world.t))
	local worldB = math.max(0, math.min(mapInfo.mapSizeZ, render.world.b))

	local viewL = cLeft + (worldL / mapInfo.mapSizeX) * cWidth
	local viewR = cLeft + (worldR / mapInfo.mapSizeX) * cWidth
	local viewT = cTop - (worldT / mapInfo.mapSizeZ) * cHeight
	local viewB = cTop - (worldB / mapInfo.mapSizeZ) * cHeight

	-- Darken what is outside the view
	if config.minimapOutsideDarken > 0 then
		glFunc.Color(0, 0, 0, config.minimapOutsideDarken)
		glFunc.BeginEnd(GL.QUADS, pools.DrawQuadsAround, cLeft, cBottom, cRight, cTop, viewL, viewB, viewR, viewT)
	end

	-- Draw dark shadow outline behind view rectangle
	glFunc.Color(0, 0, 0, 0.33)
	glFunc.LineWidth(gl4Prim.OverlayLineWidth(3))
	pools.scratchQuad.x1 = viewL
	pools.scratchQuad.y1 = viewB
	pools.scratchQuad.x2 = viewR
	pools.scratchQuad.y2 = viewT
	glFunc.BeginEnd(GL.LINE_LOOP, DrawScratchQuad)

	-- Draw white view rectangle on top
	glFunc.Color(1, 1, 1, 0.9)
	glFunc.LineWidth(gl4Prim.OverlayLineWidth(1.5))
	pools.scratchQuad.x1 = viewL
	pools.scratchQuad.y1 = viewB
	pools.scratchQuad.x2 = viewR
	pools.scratchQuad.y2 = viewT
	glFunc.BeginEnd(GL.LINE_LOOP, DrawScratchQuad)

	glFunc.Color(1, 1, 1, 0.15)
	pools.scratchQuad.x1 = viewL
	pools.scratchQuad.y1 = viewB
	pools.scratchQuad.x2 = viewR
	pools.scratchQuad.y2 = viewT
	glFunc.BeginEnd(GL.QUADS, DrawScratchQuad)

	if #miscState.shownMarkers > 0 then
		glFunc.BeginEnd(GL.QUADS, pools.CornerMarkerVertices, cLeft, cBottom, cWidth, cHeight)
	end

	if render.minimapRotation ~= 0 then
		glFunc.PopMatrix()
	end

	glFunc.LineWidth(1)
	glFunc.Color(1, 1, 1, 1)
end

-- Helper function to update R2T frame textures
-- Helper function to calculate dynamic update rate
local function CalculateDynamicUpdateRate()
	-- Base rate from zoom level
	local minUpdateRate = isMinimapMode and config.minimapModeMinUpdateRate or config.pipMinUpdateRate ---@type number
	local dynamicUpdateRate = minUpdateRate
	if cameraState.zoom >= config.pipZoomThresholdMax then
		dynamicUpdateRate = config.pipMaxUpdateRate
	elseif cameraState.zoom > config.pipZoomThresholdMin then
		dynamicUpdateRate = minUpdateRate
			+ (config.pipMaxUpdateRate - minUpdateRate)
				* ((cameraState.zoom - config.pipZoomThresholdMin) / (config.pipZoomThresholdMax - config.pipZoomThresholdMin))
	end

	-- Apply performance-based adjustment using averaged frame times
	local avgDrawTime = pipR2T.contentDrawTimeAverage
	if avgDrawTime > 0 then
		-- Calculate target rate based on how draw time compares to pipTargetDrawTime
		-- If draw time exceeds target, scale the rate down proportionally
		local targetDrawTime = config.pipTargetDrawTime
		if avgDrawTime > targetDrawTime and targetDrawTime > 0 then
			-- Scale rate so that (rate * avgDrawTime) approaches (rate * targetDrawTime)
			-- e.g. if draw time is 2x target, halve the rate
			local targetRate = dynamicUpdateRate * (targetDrawTime / avgDrawTime)
			-- Clamp to floor rate
			targetRate = math.max(config.pipFloorUpdateRate, targetRate)
			-- Smooth transition towards target
			local targetFactor = targetRate / dynamicUpdateRate
			pipR2T.contentPerformanceFactor = pipR2T.contentPerformanceFactor
				+ (targetFactor - pipR2T.contentPerformanceFactor) * config.pipPerformanceAdjustSpeed
		else
			-- Below target, gradually recover towards 1.0
			pipR2T.contentPerformanceFactor = pipR2T.contentPerformanceFactor
				+ (1.0 - pipR2T.contentPerformanceFactor) * config.pipPerformanceAdjustSpeed * 0.5
		end
		-- Apply performance factor, ensuring we don't go below floor rate
		dynamicUpdateRate = math.max(config.pipFloorUpdateRate, dynamicUpdateRate * pipR2T.contentPerformanceFactor)
	end

	pipR2T.contentCurrentUpdateRate = dynamicUpdateRate
	return dynamicUpdateRate
end

-- Whether the PIP can idle: while the game is paused only the player changes the picture. Camera moves,
-- selecting, orders, hovering and the key that shows all orders redraw at once. (The camera outline, pings
-- and other widgets' minimap drawings are not part of the cached layers and keep drawing every frame.)
function miscState.PausedIdle()
	local _, _, paused = Spring.GetGameSpeed()
	if not paused or config.pausedUpdateInterval <= 0 or Spring.GetGameFrame() <= 0 or miscState.hist.mode then
		return false
	end
	local _, _, meta, shift = Spring.GetModKeyState()
	local showAllOrders = meta and shift
	if
		miscState.pausedChange
		or miscState.pausedHover ~= drawData.hoveredUnitID
		or miscState.pausedShowAllOrders ~= showAllOrders
	then
		miscState.pausedChange = false
		miscState.pausedHover = drawData.hoveredUnitID
		miscState.pausedShowAllOrders = showAllOrders
		pipR2T.unitsNeedsUpdate = true
	end
	-- these move or blink in real time: a tracked player's cursor, fading orders, self-destructing and takeable
	-- units, and the icon effects of the GL4 path (which takes over from the engine just before the zoom shows
	-- unitpics)
	if
		interactionState.trackingPlayerID
		or gl4Icons.statusBlinks
		or commandFX.count > 0
		or cmdQueueCache.pending
		or interactionState.areBuildDragging
		or not gl4Icons.engineIconsAvailable
		or (
			config.showUnitpics
			and not gl4Icons.unitpicsActive
			and cameraState.targetZoom >= config.unitpicZoomThreshold - config.unitpicWarmupRange
		)
	then
		return false
	end
	-- the camera rests where both layers were drawn (within half a pixel)
	local zoom = cameraState.zoom
	local tolerance = 0.5 / zoom
	return math.abs(cameraState.wcx - pipR2T.unitsWcx) < tolerance
		and math.abs(cameraState.wcz - pipR2T.unitsWcz) < tolerance
		and math.abs(cameraState.wcx - pipR2T.contentWcx) < tolerance
		and math.abs(cameraState.wcz - pipR2T.contentWcz) < tolerance
		and math.abs(zoom / pipR2T.unitsZoom - 1) < 0.001
		and math.abs(zoom / pipR2T.contentZoom - 1) < 0.001
end

-- Helper function to update the oversized units texture at throttled rate
-- Renders expensive layers (units, features, projectiles, commands, markers, camera bounds)
local function UpdateR2TUnits(currentTime, pipUpdateInterval, pipWidth, pipHeight)
	if not gl.R2tHelper then
		return
	end

	-- In minimap mode, skip rendering until ViewResize has initialized the zoom level
	if isMinimapMode and not minimapModeMinZoom then
		return
	end

	-- Get current rotation early (before shouldUpdate check) so rotation changes are detected
	local currentRotation = Spring.GetMiniMapRotation and Spring.GetMiniMapRotation() or 0

	local resScale = config.contentResolutionScale
	local margin = config.smoothCameraMargin
	local uW = math.floor(pipWidth * (1 + 2 * margin) * resScale)
	local uH = math.floor(pipHeight * (1 + 2 * margin) * resScale)

	-- Check if size changed
	local sizeChanged = math.floor(pipWidth) ~= pipR2T.unitsLastWidth or math.floor(pipHeight) ~= pipR2T.unitsLastHeight

	-- Check if rotation changed (requires re-render as rotation is baked into unitsTex)
	local rotChanged = pipR2T.unitsRotation ~= currentRotation

	-- Check if camera has drifted far enough to consume most of the margin
	local driftForced = false
	if pipR2T.unitsZoom ~= 0 and margin > 0 then
		local dx = cameraState.wcx - pipR2T.unitsWcx
		local dz = cameraState.wcz - pipR2T.unitsWcz
		local marginWorldX = margin * pipWidth / cameraState.zoom
		local marginWorldZ = margin * pipHeight / cameraState.zoom
		if marginWorldX > 0 and marginWorldZ > 0 then
			local driftFracX = math.abs(dx) / marginWorldX
			local driftFracZ = math.abs(dz) / marginWorldZ
			local zoomRatio = cameraState.zoom / pipR2T.unitsZoom
			if driftFracX * zoomRatio > 0.7 or driftFracZ * zoomRatio > 0.7 then
				driftForced = true
			end
		end
		-- Zoom-out detection: force re-render when viewport outgrows the oversized texture
		if not driftForced then
			local zoomRatio = cameraState.zoom / pipR2T.unitsZoom
			local safeRatio = 1 / (1 + 2 * margin)
			if zoomRatio < safeRatio * 1.1 then
				driftForced = true
			end
		end
	end

	-- Check if should update based on time
	-- Zoom changes are handled by scaling the blit quad, so they don't force a re-render
	-- During resize, sizeChanged defers to throttle instead of forcing immediate update —
	-- this avoids texture alloc/dealloc/render on every frame of the drag
	local effectiveUpdateInterval = pipUpdateInterval
	-- In pregame, expensive-layer content is usually static. Keep updates responsive while
	-- moving/zooming, but avoid high-frequency refreshes when view state is effectively idle.
	if
		Spring.GetGameFrame
		and Spring.GetGameFrame() <= 0
		and pipR2T.unitsTex
		and not pipR2T.unitsNeedsUpdate
		and not rotChanged
		and not sizeChanged
		and not driftForced
	then
		local desiredZoom = cameraState.targetZoom or cameraState.zoom
		local storedZoom = pipR2T.unitsZoom or desiredZoom
		local baseZoom = (storedZoom ~= 0 and storedZoom) or desiredZoom
		local zoomDelta = math.abs(desiredZoom - storedZoom) / math.max(baseZoom, 0.0001)
		local cameraIdle = not interactionState.areIncreasingZoom
			and not interactionState.areDecreasingZoom
			and not interactionState.arePanning
			and not interactionState.areCentering
		local wideZoom = desiredZoom <= config.pipZoomThresholdMin
		if cameraIdle and wideZoom and zoomDelta < 0.01 then
			local idleInterval = pools.unitsR2T.pregameIdleInterval
			if effectiveUpdateInterval == 0 or effectiveUpdateInterval < idleInterval then
				effectiveUpdateInterval = idleInterval
			end
		end
	end

	local timerDue = effectiveUpdateInterval == 0
		or pipR2T.unitsNextUpdateTime <= 0
		or (effectiveUpdateInterval > 0 and currentTime >= pipR2T.unitsNextUpdateTime)
	local shouldUpdate = pipR2T.unitsNeedsUpdate
		or rotChanged
		or driftForced
		or (sizeChanged and not uiState.areResizing)
		or timerDue

	-- Force update during refresh grace period (graphics preset change, ViewResize)
	if pipR2T.forceRefreshFrames > 0 then
		shouldUpdate = true
	end

	-- If size changed but we're throttled, defer the update
	if sizeChanged and not shouldUpdate then
		pipR2T.unitsNeedsUpdate = true
	end

	if not shouldUpdate then
		return
	end
	tracy.ZoneBeginN("W:PIP:R2T:Units")

	-- During force-refresh, always delete and recreate textures (old FBOs may be stale)
	if pipR2T.forceRefreshFrames > 0 and pipR2T.unitsTex then
		tracy.ZoneBeginN("W:PIP:R2T:Units:DeleteTexture")
		gl.DeleteTexture(pipR2T.unitsTex)
		pipR2T.unitsTex = nil
		tracy.ZoneEnd()
	end

	-- Delete old texture if size changed
	if sizeChanged then
		if pipR2T.unitsTex then
			tracy.ZoneBeginN("W:PIP:R2T:Units:DeleteTexture")
			gl.DeleteTexture(pipR2T.unitsTex)
			pipR2T.unitsTex = nil
			tracy.ZoneEnd()
		end
		pipR2T.unitsLastWidth = math.floor(pipWidth)
		pipR2T.unitsLastHeight = math.floor(pipHeight)
	end

	-- Create texture if needed
	if not pipR2T.unitsTex and uW >= 1 and uH >= 1 then
		tracy.ZoneBeginN("W:PIP:R2T:Units:CreateTexture")
		pipR2T.unitsTex = gl.CreateTexture(uW, uH, {
			target = GL.TEXTURE_2D,
			format = GL.RGBA8,
			fbo = true,
		})
		pipR2T.unitsTexWidth = uW
		pipR2T.unitsTexHeight = uH
		tracy.ZoneEnd()
	end

	if pipR2T.unitsTex then
		tracy.ZoneBeginN("W:PIP:R2T:Units:Render")
		local uctx = pools.unitsR2T
		uctx.uW = uW
		uctx.uH = uH
		uctx.resScale = resScale
		uctx.currentRotation = currentRotation

		gl.R2tHelper.RenderToTexture(pipR2T.unitsTex, unitsR2TDraw, true)
		pipR2T.unitsLastUpdateTime = currentTime
		if effectiveUpdateInterval > 0 then
			if timerDue and pipR2T.unitsNextUpdateTime > 0 then
				pipR2T.unitsNextUpdateTime = math.max(pipR2T.unitsNextUpdateTime + effectiveUpdateInterval, currentTime)
			else
				pipR2T.unitsNextUpdateTime = currentTime + effectiveUpdateInterval
			end
		else
			pipR2T.unitsNextUpdateTime = currentTime
		end
		pipR2T.unitsNeedsUpdate = false
		tracy.ZoneEnd()
	end
	tracy.ZoneEnd()
end

-- Zoom fade for the features layer (shared by the texture update and the composite
-- blit; field on pools — the main chunk is at Lua's 200-local limit)
pools.ComputeFeatureFade = function()
	local fade = 0
	if cameraState.zoom >= config.zoomFeatures then
		fade = math.min(1, (cameraState.zoom - config.zoomFeatures) / config.zoomFeaturesFadeRange)
	end
	-- Skip features entirely under extreme workload
	if perfTimers.itemCount > 1200 then
		fade = 0
	end
	return fade
end

-- Shroud over ground never seen, between the features and the units of the composite: it hides
-- ground, water, decals and features; units and radar dots stay on top. Height Fog GL4 owns the
-- mask (doc/AtmosphereFog.md): our own allyteam only. Asked every frame, two masks swap.
-- With a rect (the corner minimap): the whole map on it, inside the caller's rotation.
pools.shroudState = {}
pools.DrawShroud = function(mapL, mapB, mapR, mapT)
	local fog = WG.heightfog
	local mask = fog and shaders.shroud and fog.getFowMask()
	if not mask then
		return
	end
	-- kept while rewinding: ground never seen now was not seen then either
	local show, allyTeam = miscState.hist.LosView()
	if not show or allyTeam ~= Spring.GetLocalAllyTeamID() then
		return
	end
	local look = pools.shroudState
	local revision = fog.getRevision()
	if look.revision ~= revision then
		local params = fog.getParams()
		look.revision = revision
		look.amount, look.round, look.soft = params.fowShroud, params.fowRound, params.fowEdge
		look.r, look.g, look.b = params.fowShroudColor[1], params.fowShroudColor[2], params.fowShroudColor[3]
		-- wisps: only the weather layer erodes the never seen edge
		look.erosion = (params.fowLayer and params.fowErodeSeen) and params.fowErosion or 0
		look.zoomNear = math.log(math.max(params.fowZoomNear, 1))
		look.zoomFar = math.log(math.max(params.fowZoomFar, params.fowZoomNear + 1))
		look.texture = params.fowTexture
		look.tile, look.detail = 1 / params.fowScale, params.fowDetailTiling
		look.turbulence, look.stretch = params.fowTurbulence, math.max(params.fowStretch, 0.05)
		local angle = math.rad(params.fowFlowAngle)
		look.windX, look.windZ = math.cos(angle), math.sin(angle)
		look.flowSpeed = params.fowFlowSpeed * params.fowMotion
	end
	-- scripted fade of the whole fog of war
	local amount = look.amount * (fog.getFowStrength and fog.getFowStrength() or 1)
	if amount <= 0 then
		return
	end
	-- the look by zoom, as the world's by camera distance: the distance that shows the ground at this scale
	local erosion = 0
	if look.erosion > 0 then
		local _, vsy = Spring.GetViewGeometry()
		local zoom = mapL and (mapR - mapL) / mapInfo.mapSizeX or cameraState.zoom
		local distance = vsy / (0.8284 * zoom) -- 2 tan(fov / 2) at 45 degrees
		local far = (math.log(distance) - look.zoomNear) / (look.zoomFar - look.zoomNear)
		far = math.min(math.max(far, 0), 1)
		erosion = look.erosion * (1 - far * far * (3 - 2 * far))
	end

	-- a square around the window centre that covers it at any rotation, in map uv
	local cx = (render.dim.l + render.dim.r) * 0.5
	local cy = (render.dim.b + render.dim.t) * 0.5
	local half = 0.5 * math.diag(render.dim.r - render.dim.l, render.dim.t - render.dim.b)
	local reach = half / cameraState.zoom
	local rotated = not mapL and render.minimapRotation ~= 0
	if rotated then
		glFunc.PushMatrix()
		glFunc.Translate(cx, cy, 0)
		glFunc.Rotate(render.minimapRotation * 180 / math.pi, 0, 0, 1)
		glFunc.Translate(-cx, -cy, 0)
	end
	gl.UseShader(shaders.shroud)
	gl.Uniform(shaders.shroudLoc, look.r, look.g, look.b, amount)
	gl.Uniform(shaders.shroudEdgeLoc, look.round, look.soft, 0, erosion)
	if erosion > 0 then
		local driftX, driftZ = fog.getDrift()
		gl.Uniform(shaders.shroudCloudLoc, look.tile, look.detail, look.turbulence, look.stretch)
		gl.Uniform(
			shaders.shroudFlowLoc,
			look.windX,
			look.windZ,
			(Spring.GetGameFrame() + Spring.GetFrameTimeOffset()) / 30 * look.flowSpeed,
			0
		)
		gl.Uniform(shaders.shroudDriftLoc, driftX, driftZ, mapInfo.mapSizeX, mapInfo.mapSizeZ)
		glFunc.Texture(1, look.texture)
	end
	glFunc.Texture(0, mask)
	-- world z grows down the screen
	if mapL then
		gl.TexRect(mapL, mapB, mapR, mapT, 0, 1, 1, 0)
	else
		gl.TexRect(
			cx - half,
			cy - half,
			cx + half,
			cy + half,
			(cameraState.wcx - reach) / mapInfo.mapSizeX,
			(cameraState.wcz + reach) / mapInfo.mapSizeZ,
			(cameraState.wcx + reach) / mapInfo.mapSizeX,
			(cameraState.wcz - reach) / mapInfo.mapSizeZ
		)
	end
	glFunc.Texture(0, false)
	if erosion > 0 then
		glFunc.Texture(1, false)
	end
	gl.UseShader(0)
	if rotated then
		glFunc.PopMatrix()
	end
end

-- Draw the feature models (two-pass premultiplied trick) into the bound features FBO.
-- Runs inside featuresR2TDraw's oversized coordinate space. Rendered at FULL opacity:
-- the zoom fade multiplies at composite time, so fading needs no re-render.
pools.DrawFeaturesIntoTexture = function()
	-- Bake rotation into the texture, like the units layer
	if render.minimapRotation ~= 0 then
		local rcx = render.dim.l + (render.dim.r - render.dim.l) / 2
		local rcy = render.dim.b + (render.dim.t - render.dim.b) / 2
		glFunc.PushMatrix()
		glFunc.Translate(rcx, rcy, 0)
		glFunc.Rotate(render.minimapRotation * 180 / math.pi, 0, 0, 1)
		glFunc.Translate(-rcx, -rcy, 0)
	end

	gl.DepthTest(true)
	gl.DepthMask(true)
	gl.Blending(false)
	gl.AlphaTest(false)

	local centerX = 0.5 * (render.dim.l + render.dim.r)
	local centerY = 0.5 * (render.dim.b + render.dim.t)
	local drawScale = cameraState.zoom * (render.contentScale or 1)
	glFunc.PushMatrix()
	glFunc.Translate(centerX, centerY, 0)
	glFunc.Scale(drawScale, drawScale, drawScale)

	local pipFeatures = miscState.pipFeatures
	local featureCount = #pipFeatures
	-- Pass 1: RGB only. Mask alpha writes because feature tex0.alpha is used as a
	-- team-color/transparency mask and would cause semi-transparency when the FBO
	-- is composited with premultiplied alpha.
	gl.ColorMask(true, true, true, false)
	glFunc.Color(1, 1, 1, 1)
	glFunc.Texture(0, "$units")
	local histEntries = miscState.hist.mode and miscState.hist.featureEntries or nil
	local histCount = histEntries and (miscState.hist.featureEntryCount or 0) or 0
	for i = 1, featureCount do
		DrawFeature(pipFeatures[i])
	end
	for i = 1, histCount do
		DrawFeatureEntry(histEntries[i])
	end
	-- Pass 2: alpha only. Re-render geometry untextured so the fixed-function
	-- pipeline outputs glColor alpha. DepthTest must be LEQUAL (not default LESS)
	-- so fragments at the same depth as pass 1 are accepted.
	gl.ColorMask(false, false, false, true)
	gl.DepthTest(GL.LEQUAL)
	gl.DepthMask(false)
	glFunc.Texture(0, false)
	for i = 1, featureCount do
		DrawFeature(pipFeatures[i], true) -- noTextures: skip texture bind
	end
	for i = 1, histCount do
		DrawFeatureEntry(histEntries[i], true)
	end
	-- Restore
	gl.ColorMask(true, true, true, true)
	gl.DepthTest(false)
	gl.DepthMask(false)
	glFunc.Color(1, 1, 1, 1)
	glFunc.PopMatrix()

	if render.minimapRotation ~= 0 then
		glFunc.PopMatrix()
	end
end

-- R2T draw callback for the oversized features texture; mirrors unitsR2TDraw's
-- coordinate setup (dims swap, contentScale, world recalculation)
pools.featuresR2TDraw = function()
	local fctx = pools.featuresR2T
	local uW, uH = fctx.uW, fctx.uH

	render.minimapRotation = fctx.currentRotation

	glFunc.Translate(-1, -1, 0)
	glFunc.Scale(2 / uW, 2 / uH, 0)

	-- Transparent background: premultiplied compositing expects (0,0,0,0)
	gl.Blending(false)
	glFunc.Color(0, 0, 0, 0)
	glFunc.Texture(false)
	glFunc.BeginEnd(glConst.QUADS, DrawTexturedQuad, 0, 0, uW, uH)
	glFunc.Color(1, 1, 1, 1)

	-- Save current dimensions and swap in the oversized ones
	pools.savedDim.l, pools.savedDim.r, pools.savedDim.b, pools.savedDim.t =
		render.dim.l, render.dim.r, render.dim.b, render.dim.t
	render.dim.l, render.dim.b, render.dim.r, render.dim.t = 0, 0, uW, uH
	render.contentScale = fctx.resScale
	RecalculateWorldCoordinates()

	-- Store camera state for the composite blit
	pipR2T.featuresWcx = cameraState.wcx
	pipR2T.featuresWcz = cameraState.wcz
	pipR2T.featuresZoom = cameraState.zoom
	pipR2T.featuresRotation = render.minimapRotation

	-- pcall so restore always runs even if rendering errors
	local ok, err = pcall(pools.DrawFeaturesIntoTexture)
	if not ok then
		Spring.Echo("[PIP] Features render error: " .. tostring(err))
		gl.UseShader(0)
		glFunc.Texture(0, false)
		glFunc.Texture(false)
		gl.Scissor(false)
		gl.ColorMask(true, true, true, true)
		gl.DepthTest(false)
		gl.DepthMask(false)
	end

	-- Restore
	gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
	render.contentScale = 1
	render.dim.l, render.dim.r, render.dim.b, render.dim.t =
		pools.savedDim.l, pools.savedDim.r, pools.savedDim.b, pools.savedDim.t
	RecalculateWorldCoordinates()
	RecalculateGroundTextureCoordinates()
end

-- Count, id sum and filter config of miscState.pipFeatures. `queried`: the list is new since the last call.
-- A rewind filters the list in place each time, so it always sums again.
pools.FeaturesFingerprint = function(queried)
	local pipFeatures = miscState.pipFeatures
	local histMode = miscState.hist.mode
	local histKey = histMode and miscState.hist.FilterFeatures(pipFeatures) or 0
	local featureCount = #pipFeatures
	local seed = featureCount * 4
		+ (config.hideUnreclaimableFeatures and 1 or 0)
		+ (hideEnergyOnlyFeatures and 2 or 0)
		+ histKey
	if queried or histMode or seed ~= pipR2T.featuresListSeed then
		local sum = seed
		for i = 1, featureCount do
			sum = sum + pipFeatures[i]
		end
		pipR2T.featuresListSeed = seed
		pipR2T.featuresListFingerprint = sum
	end
	return pipR2T.featuresListFingerprint
end

-- Update the cached features texture. Features are static world content, so this
-- re-renders only when the visible feature set changes, the camera drifts/zooms
-- beyond what the composite blit compensates, rotation changes, or the pip
-- resizes — NOT on every units render. (widget-env function, not a file local:
-- the main chunk is at Lua's 200-local limit)
function UpdateR2TFeatures(currentTime, pipWidth, pipHeight, unitsJustRendered)
	if not gl.R2tHelper then
		return
	end
	if isMinimapMode and not minimapModeMinZoom then
		return
	end
	-- Not visible at this zoom: keep any stale texture (the blit is fade-gated too)
	if pools.ComputeFeatureFade() <= 0 then
		return
	end

	tracy.ZoneBeginN("W:PIP:R2T:Features")

	local resScale = config.contentResolutionScale
	local margin = config.smoothCameraMargin
	local uW = math.floor(pipWidth * (1 + 2 * margin) * resScale)
	local uH = math.floor(pipHeight * (1 + 2 * margin) * resScale)

	local sizeChanged = math.floor(pipWidth) ~= pipR2T.featuresLastWidth
		or math.floor(pipHeight) ~= pipR2T.featuresLastHeight
	local currentRotation = Spring.GetMiniMapRotation and Spring.GetMiniMapRotation() or 0
	local rotChanged = pipR2T.featuresRotation ~= currentRotation

	-- Drift: force a re-render when the camera approaches the edge of the rendered
	-- texture's actual world coverage (the zoom anchor below gives it surplus
	-- coverage well beyond the nominal margin)
	local driftForced = false
	if pipR2T.featuresZoom ~= 0 and pipR2T.featuresTexWidth > 0 then
		local coverX = pipR2T.featuresTexWidth / (pipR2T.featuresZoom * resScale)
		local coverZ = pipR2T.featuresTexHeight / (pipR2T.featuresZoom * resScale)
		local slackX = (coverX - pipWidth / cameraState.zoom) * 0.5
		local slackZ = (coverZ - pipHeight / cameraState.zoom) * 0.5
		if slackX <= 0 or slackZ <= 0 then
			driftForced = true
		elseif
			math.abs(cameraState.wcx - pipR2T.featuresWcx) > slackX * 0.7
			or math.abs(cameraState.wcz - pipR2T.featuresWcz) > slackZ * 0.7
		then
			driftForced = true
		end
	end

	-- Zoom re-render policy: the texture renders at an ANCHOR zoom below the current
	-- one, giving surplus world coverage. Continuous zooming then only re-renders on
	-- leaving the valid window: coverage runs out below the anchor (zooming out),
	-- sharpness runs out above ~0.9 display px per texture px (zooming in — the
	-- resScale supersampling provides that headroom). This replaces re-rendering
	-- every few percent of zoom change.
	local zoomChanged = false
	if pipR2T.featuresZoom ~= 0 then
		local zoomRatio = cameraState.zoom / pipR2T.featuresZoom
		zoomChanged = zoomRatio < 1.0 or zoomRatio > math.max(1.3, 0.9 * resScale)
	end

	-- Between renders, requery on the RENDERED texture's rect (not the current view):
	-- the fingerprint stays comparable — mid-zoom camera changes cause no spurious
	-- set-change re-renders — and hit-testing state matches what is displayed.
	-- Before the first render, fall back to the prospective anchor rect.
	local qWcx, qWcz, qZoom = pipR2T.featuresWcx, pipR2T.featuresWcz, pipR2T.featuresZoom
	if qZoom == 0 or not pipR2T.featuresTex then
		qWcx, qWcz, qZoom = cameraState.wcx, cameraState.wcz, cameraState.zoom / 1.35
	end
	local halfMax = math.max(uW, uH) / (2 * qZoom * resScale) + 220
	local featureL = qWcx - halfMax
	local featureR = qWcx + halfMax
	local featureT = qWcz - halfMax
	local featureB = qWcz + halfMax
	local featureQueryNeedsUpdate = miscState.featureRectNeedsUpdate
	if not featureQueryNeedsUpdate then
		local movedEnough = not miscState.featureRectLastL
			or math.abs(featureL - miscState.featureRectLastL) > 64
			or math.abs(featureT - miscState.featureRectLastT) > 64
			or math.abs(featureR - miscState.featureRectLastR) > 64
			or math.abs(featureB - miscState.featureRectLastB) > 64
		featureQueryNeedsUpdate = movedEnough or (currentTime - miscState.featureRectLastUpdate) >= 0.20
	end
	if featureQueryNeedsUpdate then
		miscState.pipFeatures = spFunc.GetFeaturesInRectangle(featureL, featureT, featureR, featureB)
		miscState.featureRectLastL = featureL
		miscState.featureRectLastT = featureT
		miscState.featureRectLastR = featureR
		miscState.featureRectLastB = featureB
		miscState.featureRectLastUpdate = currentTime
		miscState.featureRectNeedsUpdate = false
	end

	-- Fingerprint the set: re-render only on change
	local fingerprint = pools.FeaturesFingerprint(featureQueryNeedsUpdate)

	local shouldUpdate = fingerprint ~= pipR2T.featuresFingerprint
		or rotChanged
		or driftForced
		or zoomChanged
		or (sizeChanged and not uiState.areResizing)
		or not pipR2T.featuresTex
		or pipR2T.forceRefreshFrames > 0

	if not shouldUpdate then
		tracy.ZoneEnd()
		return
	end

	-- Stagger: defer a non-urgent re-render (set change / zoom-in sharpness) by one
	-- frame when the units texture also rendered this frame, so the two passes don't
	-- stack. Coverage-critical triggers (zoom-out below anchor, drift, rotation,
	-- resize, missing texture, refresh grace) never defer.
	local urgent = driftForced
		or rotChanged
		or sizeChanged
		or not pipR2T.featuresTex
		or pipR2T.forceRefreshFrames > 0
		or (pipR2T.featuresZoom ~= 0 and cameraState.zoom < pipR2T.featuresZoom)
	if unitsJustRendered and not urgent and not pipR2T.featuresStaggerDeferred then
		pipR2T.featuresStaggerDeferred = true
		tracy.ZoneEnd()
		return
	end
	pipR2T.featuresStaggerDeferred = false

	-- (Re)create the texture when stale or resized
	if (pipR2T.forceRefreshFrames > 0 or sizeChanged) and pipR2T.featuresTex then
		gl.DeleteTexture(pipR2T.featuresTex)
		pipR2T.featuresTex = nil
	end
	if not pipR2T.featuresTex and uW >= 1 and uH >= 1 then
		pipR2T.featuresTex = gl.CreateTexture(uW, uH, {
			target = GL.TEXTURE_2D,
			format = GL.RGBA8,
			fbo = true,
		})
		pipR2T.featuresTexWidth = uW
		pipR2T.featuresTexHeight = uH
		pipR2T.featuresLastWidth = math.floor(pipWidth)
		pipR2T.featuresLastHeight = math.floor(pipHeight)
	end

	if pipR2T.featuresTex then
		tracy.ZoneBeginN("W:PIP:R2T:Features:Render")
		-- Re-anchor: render below the current zoom for zoom headroom, centered on
		-- the current camera, and requery so the texture gets its full new coverage
		local renderZoom = cameraState.zoom / 1.35
		local renderHalf = math.max(uW, uH) / (2 * renderZoom * resScale) + 220
		miscState.pipFeatures = spFunc.GetFeaturesInRectangle(
			cameraState.wcx - renderHalf,
			cameraState.wcz - renderHalf,
			cameraState.wcx + renderHalf,
			cameraState.wcz + renderHalf
		)
		miscState.featureRectLastL = cameraState.wcx - renderHalf
		miscState.featureRectLastT = cameraState.wcz - renderHalf
		miscState.featureRectLastR = cameraState.wcx + renderHalf
		miscState.featureRectLastB = cameraState.wcz + renderHalf
		miscState.featureRectLastUpdate = currentTime
		miscState.featureRectNeedsUpdate = false
		-- Recompute the fingerprint from the final rendered set so the next
		-- stored-rect requery compares against exactly what was rendered
		fingerprint = pools.FeaturesFingerprint(true)

		local fctx = pools.featuresR2T
		if not fctx then
			fctx = {}
			pools.featuresR2T = fctx
		end
		fctx.uW = uW
		fctx.uH = uH
		fctx.resScale = resScale
		fctx.currentRotation = currentRotation

		-- Render at the anchor zoom; restore and recompute world state afterwards
		local savedZoom = cameraState.zoom
		cameraState.zoom = renderZoom
		gl.R2tHelper.RenderToTexture(pipR2T.featuresTex, pools.featuresR2TDraw, true)
		cameraState.zoom = savedZoom
		RecalculateWorldCoordinates()
		RecalculateGroundTextureCoordinates()

		pipR2T.featuresFingerprint = fingerprint
		pipR2T.featuresLastUpdateTime = currentTime
		tracy.ZoneEnd()
	end
	tracy.ZoneEnd()
end

-- Update oversized content texture (cheap layers: ground, water, LOS) at throttled rate
-- The oversized texture provides margin for smooth camera panning via UV-shift in DrawScreen
local function UpdateR2TCheapLayers(currentTime, pipUpdateInterval, pipWidth, pipHeight, unitsJustRendered)
	if not gl.R2tHelper then
		return
	end

	-- In minimap mode, skip rendering until ViewResize has initialized the zoom level
	if isMinimapMode and not minimapModeMinZoom then
		return
	end

	local resScale = config.contentResolutionScale
	local margin = config.smoothCameraMarginCheap
	local cW = math.floor(pipWidth * (1 + 2 * margin) * resScale)
	local cH = math.floor(pipHeight * (1 + 2 * margin) * resScale)

	-- Check if size changed
	local sizeChanged = math.floor(pipWidth) ~= pipR2T.contentLastWidth
		or math.floor(pipHeight) ~= pipR2T.contentLastHeight

	-- Check if rotation changed (rotation is baked into the texture)
	local currentRotation = Spring.GetMiniMapRotation and Spring.GetMiniMapRotation() or 0
	local rotChanged = pipR2T.contentRotation ~= currentRotation

	-- Check if camera has drifted far enough to consume most of the margin
	-- If so, force an immediate re-render to avoid showing the edge of the oversized texture
	local driftForced = false
	if pipR2T.contentZoom ~= 0 and margin > 0 then
		local dx = cameraState.wcx - pipR2T.contentWcx
		local dz = cameraState.wcz - pipR2T.contentWcz
		-- Convert world drift to fraction of the margin's world-space coverage
		-- Margin covers (margin * pipWidth / zoom) in world units per side
		local marginWorldX = margin * pipWidth / cameraState.zoom
		local marginWorldZ = margin * pipHeight / cameraState.zoom
		if marginWorldX > 0 and marginWorldZ > 0 then
			local driftFracX = math.abs(dx) / marginWorldX
			local driftFracZ = math.abs(dz) / marginWorldZ
			-- Also account for zoom drift: if zoomed in relative to stored, margin shrinks
			local zoomRatio = cameraState.zoom / pipR2T.contentZoom
			local effectiveDriftX = driftFracX * zoomRatio
			local effectiveDriftZ = driftFracZ * zoomRatio
			if effectiveDriftX > 0.7 or effectiveDriftZ > 0.7 then
				driftForced = true
			end
		end
		-- Zoom-out detection: if current zoom shrank enough that the oversized texture
		-- no longer covers the viewport, force a re-render.
		-- The texture covers (1+2*margin) × the viewport at the stored zoom,
		-- so it can handle a zoom ratio down to ~1/(1+2*margin) before edges appear.
		if not driftForced then
			local zoomRatio = cameraState.zoom / pipR2T.contentZoom
			local safeRatio = 1 / (1 + 2 * margin)
			if zoomRatio < safeRatio * 1.1 then -- 10% safety margin
				driftForced = true
			end
		end
	end

	-- Check if should update based on time
	-- During resize, sizeChanged defers to throttle instead of forcing immediate update
	local timerDue = pipUpdateInterval == 0
		or pipR2T.contentNextUpdateTime <= 0
		or (pipUpdateInterval > 0 and currentTime >= pipR2T.contentNextUpdateTime)
	local shouldUpdate = pipR2T.contentNeedsUpdate
		or rotChanged
		or driftForced
		or (sizeChanged and not uiState.areResizing)
		or timerDue

	-- Force update during refresh grace period (graphics preset change, ViewResize)
	if pipR2T.forceRefreshFrames > 0 then
		shouldUpdate = true
	end

	if sizeChanged and not shouldUpdate then
		pipR2T.contentNeedsUpdate = true
	end

	if not shouldUpdate then
		return
	end

	-- Stagger: when the units texture also re-rendered this frame, defer a purely
	-- timer-driven cheap-layers render to the next draw frame so the two R2T passes
	-- don't stack their cost in a single frame. Forced updates (content dirty,
	-- rotation, drift, resize, refresh grace) never defer, and a deferred render
	-- always runs on the following frame (starvation guard for low FPS, where the
	-- units texture renders every frame).
	if
		unitsJustRendered
		and not pipR2T.contentStaggerDeferred
		and not (pipR2T.contentNeedsUpdate or rotChanged or driftForced or sizeChanged or pipR2T.forceRefreshFrames > 0)
	then
		pipR2T.contentStaggerDeferred = true
		-- Re-phase: land the next content tick halfway between units ticks instead of
		-- leaving it due immediately — the two timers run at the same rate, so without
		-- this they stay in phase and collide again on every following cycle.
		if pipUpdateInterval > 0 then
			pipR2T.contentNextUpdateTime = currentTime + pipUpdateInterval * 0.5
		end
		return
	end
	pipR2T.contentStaggerDeferred = false
	tracy.ZoneBeginN("W:PIP:R2T:CheapLayers")

	-- During force-refresh, always delete and recreate textures (old FBOs may be stale)
	if pipR2T.forceRefreshFrames > 0 and pipR2T.contentTex then
		tracy.ZoneBeginN("W:PIP:R2T:CheapLayers:DeleteTexture")
		gl.DeleteTexture(pipR2T.contentTex)
		pipR2T.contentTex = nil
		tracy.ZoneEnd()
	end

	-- Delete old texture if size changed
	if sizeChanged then
		if pipR2T.contentTex then
			tracy.ZoneBeginN("W:PIP:R2T:CheapLayers:DeleteTexture")
			gl.DeleteTexture(pipR2T.contentTex)
			pipR2T.contentTex = nil
			tracy.ZoneEnd()
		end
		pipR2T.contentLastWidth = math.floor(pipWidth)
		pipR2T.contentLastHeight = math.floor(pipHeight)
	end

	-- Create oversized texture if needed
	if not pipR2T.contentTex and cW >= 1 and cH >= 1 then
		tracy.ZoneBeginN("W:PIP:R2T:CheapLayers:CreateTexture")
		pipR2T.contentTex = gl.CreateTexture(cW, cH, {
			target = GL.TEXTURE_2D,
			format = GL.RGBA8,
			fbo = true,
		})
		pipR2T.contentTexWidth = cW
		pipR2T.contentTexHeight = cH
		pipR2T.contentLastWidth = math.floor(pipWidth)
		pipR2T.contentLastHeight = math.floor(pipHeight)
		tracy.ZoneEnd()
	end

	if pipR2T.contentTex then
		-- Refresh the LOS texture now that its consumer (the cheap-layers render below)
		-- actually runs. Refreshing it every DrawScreen was wasted work: between content
		-- renders the updated texture was never sampled. (Must run before RenderToTexture —
		-- it renders into its own FBO and cannot nest inside the content render.)
		UpdateLOSTexture(currentTime)

		tracy.ZoneBeginN("W:PIP:R2T:CheapLayers:Render")
		render.minimapRotation = currentRotation

		gl.R2tHelper.RenderToTexture(pipR2T.contentTex, function()
			glFunc.Translate(-1, -1, 0)
			glFunc.Scale(2 / cW, 2 / cH, 0)

			-- Fill entire texture with transparent background
			-- (rotation leaves corners uncovered by the ground texture)
			-- Use (0,0,0,0) for all cases: in premultiplied alpha compositing,
			-- non-zero RGB with alpha=0 would be added (tinting) to the background
			gl.Blending(false)
			glFunc.Color(0, 0, 0, 0)
			glFunc.Texture(false)
			glFunc.BeginEnd(glConst.QUADS, DrawTexturedQuad, 0, 0, cW, cH)
			glFunc.Color(1, 1, 1, 1)

			-- Use separate blend for alpha: color blends normally, alpha accumulates
			-- correctly for later premultiplied compositing (avoids water/overlay
			-- reducing alpha and causing semi-transparency)
			gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
			gl.BlendFuncSeparate(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA, GL.ONE, GL.ONE_MINUS_SRC_ALPHA)

			-- Save current dimensions
			pools.savedDim.l, pools.savedDim.r, pools.savedDim.b, pools.savedDim.t =
				render.dim.l, render.dim.r, render.dim.b, render.dim.t

			-- Set oversized dims — contentScale = resScale so world bounds expand by (1+2*margin)
			render.dim.l, render.dim.b, render.dim.r, render.dim.t = 0, 0, cW, cH
			render.contentScale = resScale
			RecalculateWorldCoordinates()
			RecalculateGroundTextureCoordinates()

			-- Render cheap layers (ground, water, LOS)
			local ok, err = pcall(RenderCheapLayers)
			if not ok then
				Spring.Echo("[PIP] Cheap layers render error: " .. tostring(err))
				-- Emergency GL state cleanup: RenderCheapLayers may have left dirty state
				-- (active shader, wrong blend equation, pushed matrix, bound textures, scissor)
				gl.UseShader(0)
				glFunc.Texture(0, false)
				glFunc.Texture(1, false)
				glFunc.Texture(false)
				gl.Scissor(false)
				gl.BlendEquation(GL.FUNC_ADD)
				gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
				gl.BlendFuncSeparate(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA, GL.ONE, GL.ONE_MINUS_SRC_ALPHA)
			end

			-- Restore
			render.contentScale = 1
			render.dim.l, render.dim.r, render.dim.b, render.dim.t =
				pools.savedDim.l, pools.savedDim.r, pools.savedDim.b, pools.savedDim.t
			RecalculateWorldCoordinates()
			RecalculateGroundTextureCoordinates()
		end, true)

		-- Store camera state for UV-shift in DrawScreen
		pipR2T.contentWcx = cameraState.wcx
		pipR2T.contentWcz = cameraState.wcz
		pipR2T.contentZoom = cameraState.zoom
		pipR2T.contentRotation = currentRotation
		pipR2T.contentLastUpdateTime = currentTime
		if pipUpdateInterval > 0 then
			if timerDue and pipR2T.contentNextUpdateTime > 0 then
				pipR2T.contentNextUpdateTime = math.max(pipR2T.contentNextUpdateTime + pipUpdateInterval, currentTime)
			else
				pipR2T.contentNextUpdateTime = currentTime + pipUpdateInterval
			end
		else
			pipR2T.contentNextUpdateTime = currentTime
		end
		pipR2T.contentNeedsUpdate = false
		tracy.ZoneEnd()
	end
	tracy.ZoneEnd()
end

-- GL4 decal rendering: draws the Decals GL4 widget's own instance VBOs through VAOs of ours, so
-- nothing is copied or uploaded. Its small-decal VBO starts at attribute 0 when that widget uses
-- a geometry shader (drawn as points here too); its other VBOs start at 1 (instanced quads).
---@class PipDecalSource
---@field vbo VBO the decals widget's instance VBO this entry follows
---@field vao VAO?
---@field points boolean
---@field shader integer?
---@field count integer

---@class PipDecalGL4
---@field sources table<integer, PipDecalSource> one per decals widget VBO table
---@field locs table<integer, table<string, integer>> uniform locations per shader
---@field [string] any
---@type PipDecalGL4
decalGL4 = {
	atlasPath = "luaui/images/decals_gl4/decalsgl4_atlas_diffuse.dds",
	sources = {},
	instanceCount = 0, -- decals drawn by the last render
	renderFrame = 0, -- game frame for GPU alpha computation (set before R2T draw)
	quadVBO = nil,
	locs = {},
}

-- Initialize GL4 decal resources (called during R2T setup)
InitGL4Decals = function()
	if not gl.GetVAO or not gl.GetVBO then
		return
	end
	if not shaders.decal then
		return
	end
	local quadVBO = gl.GetVBO(GL.ARRAY_BUFFER, false)
	if not quadVBO then
		Spring.Echo("[PIP] GL4 decals: Failed to create quad VBO")
		return
	end
	quadVBO:Define(4, { { id = 0, name = "quadPos", size = 2 } })
	quadVBO:Upload({
		-1.0,
		-1.0,
		1.0,
		-1.0,
		-1.0,
		1.0,
		1.0,
		1.0,
	})
	decalGL4.quadVBO = quadVBO
	for _, shader in pairs({ shaders.decal, shaders.decalGS }) do
		decalGL4.locs[shader] = {
			gameFrame = gl.GetUniformLocation(shader, "gameFrame"),
			invMapSize = gl.GetUniformLocation(shader, "invMapSize"),
		}
	end

	Spring.Echo("[PIP] GL4 instanced decal rendering enabled")
end

-- Releases our VAOs (the VBOs belong to the decals widget)
function decalGL4.ReleaseSources()
	local sources = decalGL4.sources
	for i = #sources, 1, -1 do
		if sources[i].vao then
			sources[i].vao:Delete()
		end
		sources[i] = nil
	end
	decalGL4.instanceCount = 0
end

-- Points one VAO per decals widget VBO table at the table's current instance VBO. That widget
-- replaces a VBO (deleting the old one) whenever it grows, and drawing a VAO that holds a deleted
-- VBO crashes the engine, so this runs right before every render.
function decalGL4.SyncSources(vboTables)
	local sources = decalGL4.sources
	local total = 0
	for i = 1, #vboTables do
		local t = vboTables[i]
		local src = sources[i]
		if not src then
			src = { count = 0 }
			sources[i] = src
		end
		if not rawequal(src.vbo, t.instanceVBO) then
			if src.vao then
				src.vao:Delete()
				src.vao = nil
			end
			src.vbo = t.instanceVBO
			local base = t.layout[1].id
			src.points = base == 0
			src.shader = src.points and shaders.decalGS or (base == 1 and shaders.decal or nil)
			local vao = src.shader and gl.GetVAO()
			if vao then
				if src.points then
					vao:AttachVertexBuffer(src.vbo)
				else
					vao:AttachVertexBuffer(decalGL4.quadVBO)
					vao:AttachInstanceBuffer(src.vbo)
				end
				src.vao = vao
			end
		end
		src.count = src.vao and t.usedElements or 0
		total = total + src.count
	end
	decalGL4.instanceCount = total
end

-- Destroy GL4 decal resources
DestroyGL4Decals = function()
	decalGL4.ReleaseSources()
	if decalGL4.quadVBO then
		decalGL4.quadVBO:Delete()
		decalGL4.quadVBO = nil
	end
	decalGL4.locs = {}
end

-- Pre-created closure for R2T clear quad (no per-call allocation)
local function decalClearQuad()
	glFunc.Vertex(-1, -1)
	glFunc.Vertex(1, -1)
	glFunc.Vertex(1, 1)
	glFunc.Vertex(-1, 1)
end

-- Pre-created R2T draw function for GL4 decals (no per-call closure allocation)
local function decalR2TDraw()
	-- Clear to white (multiply identity)
	glFunc.Texture(false)
	gl.Blending(false)
	glFunc.Color(1, 1, 1, 1)
	glFunc.BeginEnd(GL.QUADS, decalClearQuad)

	if decalGL4.instanceCount > 0 then
		-- GL_MIN blending: darkest wins, no overlap fringing, alpha stays 1.0
		gl.Blending(GL.ONE, GL.ONE)
		gl.BlendEquation(0x8007) -- GL_MIN

		local atlasOK = glFunc.Texture(decalGL4.atlasPath)
		if atlasOK then
			local sources = decalGL4.sources
			for i = 1, #sources do
				local src = sources[i]
				if src.count > 0 then
					local locs = decalGL4.locs[src.shader]
					gl.UseShader(src.shader)
					gl.UniformFloat(locs.gameFrame, decalGL4.renderFrame)
					gl.UniformFloat(locs.invMapSize, 2.0 / mapInfo.mapSizeX, 2.0 / mapInfo.mapSizeZ)
					if src.points then
						src.vao:DrawArrays(GL.POINTS, src.count)
					else
						src.vao:DrawArrays(GL.TRIANGLE_STRIP, 4, 0, src.count)
					end
				end
			end
			gl.UseShader(0)
			glFunc.Texture(false)
		end

		gl.BlendEquation(GL.FUNC_ADD)
	end

	gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
end

local function UpdateDecalTexture()
	if not config.drawDecals or miscState.hist.mode then
		return
	end
	if not pipR2T.decalTex then
		return
	end
	if not decalGL4.quadVBO then
		return
	end

	local now = os.clock()
	if now < pipR2T.decalNextTime then
		return
	end
	local decalsAPI = WG.decalsgl4
	local version = decalsAPI and decalsAPI.GetVersion and decalsAPI.GetVersion()
	local frame = Spring.GetGameFrame()
	if version == pipR2T.decalVersion and frame - pipR2T.decalLastFrame < pipR2T.decalFadeInterval then
		return
	end
	pipR2T.decalNextTime = now + pipR2T.decalMinInterval
	pipR2T.decalLastFrame = frame
	pipR2T.decalVersion = version

	local vboTables = decalsAPI and decalsAPI.GetVBOData and decalsAPI.GetVBOData()
	if not vboTables then
		decalGL4.ReleaseSources()
		return
	end

	tracy.ZoneBeginN("W:PIP:Decals:UpdateTexture")
	decalGL4.SyncSources(vboTables)

	if decalGL4.instanceCount == 0 then
		tracy.ZoneEnd()
		return
	end

	-- Render into R2T texture: one draw call per decals widget VBO, GPU computes alpha fade
	decalGL4.renderFrame = frame
	tracy.ZoneBeginN("W:PIP:Decals:RenderTexture")
	gl.R2tHelper.RenderToTexture(pipR2T.decalTex, decalR2TDraw)
	tracy.ZoneEnd()
	tracy.ZoneEnd()
end

-- Update LOS texture with current Line-of-Sight information
-- (widget-env function, not a file local: the main chunk is at Lua's 200-local limit.
-- Called from UpdateR2TCheapLayers, which is defined above it.)
function UpdateLOSTexture(currentTime)
	-- In minimap mode, skip until ViewResize has initialized
	if isMinimapMode and not minimapModeMinZoom then
		return
	end

	-- Check if we should update LOS texture
	local shouldShowLOS, losAllyTeam = miscState.hist.LosView()
	if not shouldShowLOS or not pipR2T.losTex then
		return
	end
	if miscState.hist.mode then
		miscState.hist.RenderLOS(losAllyTeam, currentTime)
		return
	end

	local myAllyTeam = Spring.GetLocalAllyTeamID()
	-- Engine LOS texture selection: our own allyteam can always use "$info:los";
	-- other allyteams work when the engine supports per-allyteam info textures
	-- ("$info:los:N", spectators/full-read only). gl.TextureInfo returns nil on
	-- engines without support (or when access is denied) -> manual generation.
	local useEngineLOS = (losAllyTeam == myAllyTeam)
	local engineLosTex, engineRadarTex = "$info:los", "$info:radar"
	if not useEngineLOS then
		local texInfo = gl.TextureInfo("$info:los:" .. losAllyTeam)
		if texInfo and texInfo.xsize and texInfo.xsize > 0 then
			useEngineLOS = true
			engineLosTex = "$info:los:" .. losAllyTeam
			engineRadarTex = "$info:radar:" .. losAllyTeam
		end
	end

	-- Handle delay when switching to engine LOS
	local actualUseEngineLOS = useEngineLOS
	if useEngineLOS then
		-- Check if we're in the delay period after mode change
		local modeChanged = (pipR2T.losLastMode ~= nil and pipR2T.losLastMode ~= useEngineLOS)
		if modeChanged then
			pipR2T.losEngineDelayFrames = 2
		end

		if pipR2T.losEngineDelayFrames > 0 then
			pipR2T.losEngineDelayFrames = pipR2T.losEngineDelayFrames - 1
			-- Continue using manual LOS during delay to avoid visual gap
			actualUseEngineLOS = false
		end
	end
	pipR2T.losLastMode = useEngineLOS

	-- Check if update is needed based on update rate
	local shouldUpdate
	if actualUseEngineLOS then
		-- Engine LOS is a cheap shader blit but still a full FBO pass (~15 µs CPU);
		-- the overlay is slow-moving fog, so ~10 Hz is visually indistinguishable
		-- from refreshing on every content render
		shouldUpdate = pipR2T.losNeedsUpdate or (currentTime - pipR2T.losLastUpdateTime) >= pipR2T.losEngineUpdateRate
	else
		-- Only apply rate limiting when manually generating LOS (expensive)
		shouldUpdate = pipR2T.losNeedsUpdate or (currentTime - pipR2T.losLastUpdateTime) >= pipR2T.losUpdateRate
	end

	if not shouldUpdate then
		return
	end

	-- Validate losAllyTeam before proceeding
	if not losAllyTeam or losAllyTeam < 0 then
		return
	end

	-- Manual generation can only query enemy LOS with fullview
	-- (the engine per-allyteam textures carry their own access check)
	if not actualUseEngineLOS and losAllyTeam ~= myAllyTeam then
		local _, fullview = Spring.GetSpectatingState()
		if not fullview then
			-- Can't query enemy LOS without fullview - skip update
			return
		end
	end

	-- Calculate LOS texture dimensions
	local losTexWidth = math.max(1, math.floor(mapInfo.mapSizeX / pipR2T.losTexScale))
	local losTexHeight = math.max(1, math.floor(mapInfo.mapSizeZ / pipR2T.losTexScale))

	-- Render the LOS texture
	tracy.ZoneBeginN("W:PIP:LOS:UpdateTexture")
	gl.R2tHelper.RenderToTexture(pipR2T.losTex, function()
		if actualUseEngineLOS then
			tracy.ZoneBeginN("W:PIP:LOS:Engine")
			-- Use engine's LOS texture (fast, real-time)
			-- Requires shader to convert red channel to greyscale
			if not shaders.los then
				tracy.ZoneEnd()
				return
			end
			glFunc.Texture(0, engineLosTex)
			glFunc.Texture(1, engineRadarTex)

			-- Activate shader to convert red channel to greyscale
			gl.UseShader(shaders.los)

			-- Update shader uniforms (in case config changed); location cached at creation
			gl.UniformFloat(shaders.losShowRadarLoc, config.showLosRadar and 1.0 or 0.0)

			-- Draw full-screen quad in normalized coordinates (-1 to 1)
			glFunc.BeginEnd(glConst.QUADS, function()
				glFunc.TexCoord(0, 0)
				glFunc.Vertex(-1, -1)
				glFunc.TexCoord(1, 0)
				glFunc.Vertex(1, -1)
				glFunc.TexCoord(1, 1)
				glFunc.Vertex(1, 1)
				glFunc.TexCoord(0, 1)
				glFunc.Vertex(-1, 1)
			end)

			gl.UseShader(0)
			glFunc.Texture(1, false)
			glFunc.Texture(0, false)
			tracy.ZoneEnd()
		else
			tracy.ZoneBeginN("W:PIP:LOS:Manual")
			-- Manually generate LOS texture using Spring.IsPosInLos (expensive)
			-- Output darkening amounts (matching engine-like additive-bias method)
			-- 0 = no darkening (in LOS), positive = darken by that amount
			local fogDarken = config.losOverlayOpacity * 0.28 -- Fog darkening amount
			local noRadarDarken = fogDarken + config.losOverlayOpacity * 0.1 -- Extra for no-radar areas
			local showRadar = config.showLosRadar

			if showRadar then
				-- Start with maximum darkening (no LOS, no radar)
				gl.Clear(GL.COLOR_BUFFER_BIT, noRadarDarken, noRadarDarken, noRadarDarken, 1)
			else
				-- No radar display, start with fog darkening
				gl.Clear(GL.COLOR_BUFFER_BIT, fogDarken, fogDarken, fogDarken, 1)
			end

			local cellSizeX = mapInfo.mapSizeX / losTexWidth
			local cellSizeZ = mapInfo.mapSizeZ / losTexHeight

			-- First pass: draw radar areas (moderate darkening) if showRadar enabled
			if showRadar then
				glFunc.Color(fogDarken, fogDarken, fogDarken, 1)
				glFunc.BeginEnd(glConst.QUADS, function()
					for y = 0, losTexHeight - 1 do
						for x = 0, losTexWidth - 1 do
							local worldX = (x + 0.5) * cellSizeX
							local worldZ = (y + 0.5) * cellSizeZ
							local worldY = spFunc.GetGroundHeight(worldX, worldZ)

							if spFunc.IsPosInRadar(worldX, worldY, worldZ, losAllyTeam) then
								local nx1 = (x / losTexWidth) * 2 - 1
								local nx2 = ((x + 1) / losTexWidth) * 2 - 1
								local ny1 = (y / losTexHeight) * 2 - 1
								local ny2 = ((y + 1) / losTexHeight) * 2 - 1

								glFunc.Vertex(nx1, ny1)
								glFunc.Vertex(nx2, ny1)
								glFunc.Vertex(nx2, ny2)
								glFunc.Vertex(nx1, ny2)
							end
						end
					end
				end)
			end

			-- Second pass: draw LOS areas (no darkening)
			glFunc.Color(0, 0, 0, 1)
			glFunc.BeginEnd(glConst.QUADS, function()
				for y = 0, losTexHeight - 1 do
					for x = 0, losTexWidth - 1 do
						local worldX = (x + 0.5) * cellSizeX
						local worldZ = (y + 0.5) * cellSizeZ
						local worldY = spFunc.GetGroundHeight(worldX, worldZ)

						if spFunc.IsPosInLos(worldX, worldY, worldZ, losAllyTeam) then
							local nx1 = (x / losTexWidth) * 2 - 1
							local nx2 = ((x + 1) / losTexWidth) * 2 - 1
							local ny1 = (y / losTexHeight) * 2 - 1
							local ny2 = ((y + 1) / losTexHeight) * 2 - 1

							glFunc.Vertex(nx1, ny1)
							glFunc.Vertex(nx2, ny1)
							glFunc.Vertex(nx2, ny2)
							glFunc.Vertex(nx1, ny2)
						end
					end
				end
			end)

			gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
			tracy.ZoneEnd()
		end
	end, true)

	pipR2T.losLastUpdateTime = currentTime
	pipR2T.losNeedsUpdate = false
	tracy.ZoneEnd()
end

-- What this PIP shows in the info panel. WG.guiPip.hoverOwner keeps it from clearing another PIP's hover
pools.SetInfoHover = function(hoverType, id)
	WG.info.setCustomHover(hoverType, id)
	WG.guiPip.hoverOwner = pipNumber
end

pools.ClearInfoHover = function()
	if WG.guiPip and WG.guiPip.hoverOwner == pipNumber then
		WG.guiPip.hoverOwner = nil
		if WG.info and WG.info.clearCustomHover then
			WG.info.clearCustomHover()
		end
	end
end

-- Helper function to handle hover and cursor updates
local function HandleHoverAndCursor(mx, my)
	if interactionState.arePanning then
		return
	end

	-- In rewind the picture is not of the units that are there now
	if
		miscState.hist.mode
		or not (
			interactionState.areBoxSelecting
			or (mx >= render.dim.l and mx <= render.dim.r and my >= render.dim.b and my <= render.dim.t)
		)
	then
		pools.ClearInfoHover()
		interactionState.hoverDefaultCmd = nil
		return
	end

	-- Throttle expensive GetUnitAtPoint calls for performance (but not during active zoom)
	local currentTime = os.clock()
	local shouldCheckUnit = (currentTime - interactionState.lastHoverCursorCheckTime) >= 0.1
	local isZooming = interactionState.areIncreasingZoom or interactionState.areDecreasingZoom

	if shouldCheckUnit and not isZooming then
		interactionState.lastHoverCursorCheckTime = currentTime

		local hasInfo = WG.info and WG.info.setCustomHover
		local wantsDefaultCmd = frameSelCount > 0
		local wx, wz, uID
		if hasInfo or wantsDefaultCmd then
			wx, wz = PipToWorldCoords(mx, my)
			uID = GetUnitAtPoint(wx, wz)
		end

		-- Update info widget with custom hover
		if hasInfo then
			if uID then
				pools.SetInfoHover("unit", uID)
			else
				local fID = GetFeatureAtPoint(wx, wz)
				if fID then
					pools.SetInfoHover("feature", fID)
				else
					pools.ClearInfoHover()
				end
			end
		end

		local defaultCmd = wantsDefaultCmd and pools.ResolveDefaultCommand(wx, wz, uID or false) or nil
		if defaultCmd == CMD.MOVE and not Spring.GetCmdDescIndex(CMD.MOVE) then
			defaultCmd = nil -- nothing selected can move
		end
		interactionState.hoverDefaultCmd = defaultCmd
	end

	-- Handle cursor - this runs every frame for smooth cursor updates
	-- Don't change cursor for spectators (unless config allows it)
	local isSpec = Spring.GetSpectatingState()
	local canGiveCommands = not isSpec or config.allowCommandsWhenSpectating
	if canGiveCommands then
		local _, activeCmdID = Spring.GetActiveCommand()
		local cursorName = cmdCursors[activeCmdID or (frameSelCount > 0 and interactionState.hoverDefaultCmd)]
		if cursorName then
			Spring.SetMouseCursor(cursorName)
		end
	end
end

-- The buildings of a team that another allyteam has seen become its ghosts, the team's other ghosts go
pools.ScanTeamGhosts = function(teamID, scanAllyTeam)
	tracy.ZoneBeginN("W:PIP:Maintenance:SpecGhostScan")
	local stale = pools.liveSet
	for gID in pairs(stale) do
		stale[gID] = nil
	end
	for gID, ghost in pairs(ghostBuildings) do
		if ghost.teamID == teamID then
			stale[gID] = true
		end
	end
	if Spring.GetTeamAllyTeamID(teamID) ~= scanAllyTeam then
		local units = Spring.GetTeamUnits(teamID)
		for i = 1, #units do
			local uID = units[i]
			local defID = spFunc.GetUnitDefID(uID)
			if defID and cache.isBuilding[defID] then
				local losBits = spFunc.GetUnitLosState(uID, scanAllyTeam, true)
				if losBits and (losBits % 2 >= 1 or losBits % 8 >= 4) then
					stale[uID] = nil
					local x, _, z = spFunc.GetUnitBasePosition(uID)
					if x then
						local g = ghostBuildings[uID]
						if g then
							g.defID, g.x, g.z, g.teamID = defID, x, z, teamID
						else
							ghostBuildings[uID] = { defID = defID, x = x, z = z, teamID = teamID }
						end
					end
				end
			end
		end
	end
	for gID in pairs(stale) do
		ghostBuildings[gID] = nil
		stale[gID] = nil
	end
	tracy.ZoneEnd()
end

pools.RunDeferredPipMaintenance = function(dt)
	tracy.ZoneBeginN("W:PIP:DeferredMaintenance")
	-- Periodic ghost building cleanup. Two failure modes are handled here:
	--   a) Building destroyed in LOS: UnitDestroyed already cleared it. If it slipped
	--      through, the LOS-on-position + nil-defID branch below catches it.
	--   b) Spring engine recycles unitIDs after units die. When the unit cap is hit
	--      there is heavy churn and a ghost's unitID can be reassigned to a new
	--      (often allied) unit. In that case GetUnitDefID(gID) returns a NON-nil
	--      defID that differs from ghost.defID.
	local cleanupAllyTeam
	if not cameraState.mySpecState then
		cleanupAllyTeam = Spring.GetLocalAllyTeamID()
	elseif state.losViewEnabled and state.losViewAllyTeam then
		cleanupAllyTeam = state.losViewAllyTeam
	end
	if cleanupAllyTeam then
		cache.ghostCleanupTimer = cache.ghostCleanupTimer + dt
		if cache.ghostCleanupTimer >= 1.0 then
			cache.ghostCleanupTimer = 0
			for gID, ghost in pairs(ghostBuildings) do
				local curDefID = spFunc.GetUnitDefID(gID)
				local stale = false
				if curDefID then
					if curDefID ~= ghost.defID then
						stale = true
					else
						local curTeam = Spring.GetUnitTeam(gID)
						if curTeam and ghost.teamID and curTeam ~= ghost.teamID then
							stale = true
						else
							local ux, _, uz = spFunc.GetUnitBasePosition(gID)
							if ux and uz then
								local dx = ux - ghost.x
								local dz = uz - ghost.z
								if dx * dx + dz * dz > 80 * 80 then
									stale = true
								end
							end
						end
					end
				else
					local gy = spFunc.GetGroundHeight(ghost.x, ghost.z)
					if spFunc.IsPosInLos(ghost.x, gy, ghost.z, cleanupAllyTeam) then
						stale = true
					end
				end
				if stale then
					ghostBuildings[gID] = nil
				end
			end
		end
	end

	cache.ghostCapTimer = (cache.ghostCapTimer or 0) + dt
	if cache.ghostCapTimer >= 2.0 then
		cache.ghostCapTimer = 0
		local maxGhosts = 4000
		local n = 0
		for _ in pairs(ghostBuildings) do
			n = n + 1
		end
		if n > maxGhosts then
			local toDrop = n - maxGhosts
			for gID in pairs(ghostBuildings) do
				if toDrop <= 0 then
					break
				end
				ghostBuildings[gID] = nil
				toDrop = toDrop - 1
			end
		end
	end

	miscState.selfDRefreshCounter = (miscState.selfDRefreshCounter or 0) + 1
	if miscState.selfDRefreshCounter >= 30 then
		miscState.selfDRefreshCounter = 0
		for uID in pairs(selfDUnits) do
			local selfDTime = spFunc.GetUnitSelfDTime(uID)
			if not selfDTime or selfDTime <= 0 then
				selfDUnits[uID] = nil
			end
		end
	end

	local specState, fullviewState = Spring.GetSpectatingState()
	if specState and fullviewState then
		-- One team per turn, all of them within two seconds. All at once after a pause or a change of view.
		local now = os.clock()
		local teams = pools.ghostScanTeams
		if not teams then
			teams = Spring.GetTeamList()
			pools.ghostScanTeams = teams
		end
		local scanAllyTeam = (state.losViewEnabled and state.losViewAllyTeam) or Spring.GetLocalAllyTeamID()
		if now - miscState.specGhostScanTime >= 2.0 or miscState.specGhostScanAlly ~= scanAllyTeam then
			miscState.specGhostScanTime, miscState.specGhostScanAlly = now, scanAllyTeam
			for i = 1, #teams do
				pools.ScanTeamGhosts(teams[i], scanAllyTeam)
			end
		elseif now - miscState.specGhostScanTime >= 2.0 / #teams then
			miscState.specGhostScanTime = now
			miscState.specGhostScanTurn = (miscState.specGhostScanTurn or 0) % #teams + 1
			pools.ScanTeamGhosts(teams[miscState.specGhostScanTurn], scanAllyTeam)
		end
	end
	tracy.ZoneEnd()
end

function widget:DrawScreen()
	tracy.ZoneBeginN("W:PIP:DrawScreen:Total")
	miscState.pipDrawFrame = (miscState.pipDrawFrame or 0) + 1
	local drawTime = os.clock()
	local drawGameFrame = Spring.GetGameFrame()
	local sameGameFrameAsLastDraw = (drawGameFrame == miscState.pipLastDrawGameFrame)
	local hadRenderOnlyDraw = miscState.pipSawRenderOnlyDraw
	if sameGameFrameAsLastDraw then
		miscState.pipRenderOnlyDraw = (miscState.pipRenderOnlyDraw or 0) + 1
	else
		if miscState.pipLastDrawGameFrame ~= nil then
			local observedRenderOnlyDraws = miscState.pipRenderOnlyDraw or 0
			local availableRenderOnlyDraws = miscState.pipAvailableRenderOnlyDraws or 1
			if observedRenderOnlyDraws < availableRenderOnlyDraws then
				miscState.pipAvailableRenderOnlyDraws = observedRenderOnlyDraws
				miscState.pipHigherRenderOnlyDrawStreak = 0
			elseif observedRenderOnlyDraws > availableRenderOnlyDraws then
				local higherDrawStreak = (miscState.pipHigherRenderOnlyDrawStreak or 0) + 1
				if higherDrawStreak >= 3 then
					miscState.pipAvailableRenderOnlyDraws = availableRenderOnlyDraws + 1
					higherDrawStreak = 0
				end
				miscState.pipHigherRenderOnlyDrawStreak = higherDrawStreak
			else
				miscState.pipHigherRenderOnlyDrawStreak = 0
			end

			local gameFrameDelta = drawGameFrame - miscState.pipLastDrawGameFrame
			if gameFrameDelta > 0 and miscState.pipLastGameFrameDrawTime then
				local measuredInterval = (drawTime - miscState.pipLastGameFrameDrawTime) / gameFrameDelta
				if measuredInterval > 0 and measuredInterval < 0.25 then
					local previousInterval = miscState.pipGameFrameInterval or (1 / 30)
					miscState.pipGameFrameInterval = previousInterval + (measuredInterval - previousInterval) * 0.15
				end
			end
		end
		miscState.pipRenderOnlyDraw = 0
		miscState.pipLastGameFrameDrawTime = drawTime
	end
	miscState.pipLastDrawGameFrame = drawGameFrame
	miscState.pipSawRenderOnlyDraw = sameGameFrameAsLastDraw

	-- Track engine map overlay mode (Height / Traversability / Resources) so the
	-- ground draw mirrors it and the cached content re-renders on a mode change
	shaders.UpdateMinimapInfoOverlay()

	local mx, my, mbl = spFunc.GetMouseState()

	-- During animation, disable mouse interaction
	if uiState.isAnimating then
		mx, my = -1, -1 -- Force mouse out of bounds during animation
	end

	-- In minimap mode, skip all rendering until ViewResize has completed initialization
	if isMinimapMode and not minimapModeMinZoom then
		tracy.ZoneEnd()
		return
	end

	-- Safety: re-assert engine minimap is hidden at the start of every frame.
	-- Guards against other widgets (e.g. Minimap widget briefly enabled during reload)
	-- or engine commands resetting the minimize/slave state between frames.
	if isMinimapMode and not miscState.engineMinimapActive then
		gl.SlaveMiniMap(true)
		-- the command is a no-op while minimized but costs a command parse every frame
		local _, _, _, _, engineMinimapMinimized = Spring.GetMiniMapGeometry()
		if not engineMinimapMinimized then
			Spring.SendCommands("minimap minimize 1")
		end
	end

	-- In minimap mode, honour MinimapMinimize to hide the PIP minimap
	-- Draw a small maximize button so the user can unfold it again
	if isMinimapMode and miscState.minimapMinimized then
		pools.ClearInfoHover()
		pipView.DrawMinimized(mx, my)
		tracy.ZoneEnd()
		return
	end

	-- In minimap mode, never show minimized state (skip this whole section)
	if uiState.inMinMode and not uiState.isAnimating and not isMinimapMode then
		pools.ClearInfoHover()
		-- Use display list for minimized mode (static graphics with relative coordinates)
		pipView.DrawMinimized(mx, my)
		tracy.ZoneEnd()
		return
	end

	if
		miscState.pendingPipMaintenance
		and miscState.pipDrawFrame > (miscState.pendingPipMaintenanceDrawFrame or 0) + 1
	then
		local maintenanceDt = miscState.pendingPipMaintenanceDt or 0
		miscState.pendingPipMaintenance = false
		miscState.pendingPipMaintenanceDt = 0
		pools.RunDeferredPipMaintenance(maintenanceDt)
	end

	-- Cache selected units count once per frame (avoids 5+ redundant GetSelectedUnits calls)
	frameSelCount = spFunc.GetSelectedUnitsCount()
	ui.selCount = frameSelCount
	frameSel = nil -- Lazy: full array fetched only when needed

	HandleHoverAndCursor(mx, my)

	----------------------------------------------------------------------------------------------------
	-- Updates
	----------------------------------------------------------------------------------------------------
	if interactionState.areCentering then
		UpdateCentering(spFunc.GetMouseState())
	end

	if interactionState.areTracking then
		UpdateTracking()
	end

	----------------------------------------------------------------------------------------------------
	-- Panel and buttons (using render-to-texture for static/semi-static parts)
	----------------------------------------------------------------------------------------------------
	local pipWidth = render.dim.r - render.dim.l
	local pipHeight = render.dim.t - render.dim.b

	pipView.DrawFrame(pipWidth, pipHeight)

	----------------------------------------------------------------------------------------------------
	-- Engine minimap fallback: when enabled and fully zoomed out with many units, draw engine minimap instead of PIP
	----------------------------------------------------------------------------------------------------
	-- Hysteresis: activate at threshold, deactivate at 95% of threshold to avoid flickering
	local fallbackUnitThreshold = miscState.engineMinimapActive and (config.engineMinimapFallbackThreshold * 0.95)
		or config.engineMinimapFallbackThreshold
	-- With engine-side icon rendering (gl.DrawMiniMapIcons) the PIP scales to any unit
	-- count at any zoom, so the whole-minimap takeover is only needed on older engines.
	local rawUseEngineMinimapFallback = isMinimapMode
		and config.engineMinimapFallback
		and not miscState.hist.mode
		and not gl4Icons.engineIconsAvailable
		and #miscState.pipUnits > fallbackUnitThreshold
		and IsAtMinimumZoom(cameraState.zoom)
		and IsAtMinimumZoom(cameraState.targetZoom)
		and not interactionState.trackingPlayerID
		and not miscState.tvEnabled

	local useEngineMinimapFallback

	-- Time-based debounce on top of threshold hysteresis.
	-- Prevents rapid frame-to-frame toggling between engine minimap and PIP when
	-- unit count / zoom hovers around the fallback boundary.
	do
		local now = os.clock()
		if miscState.engineFallbackRawWanted ~= rawUseEngineMinimapFallback then
			miscState.engineFallbackRawWanted = rawUseEngineMinimapFallback
			miscState.engineFallbackRawWantedSince = now
		end

		-- Exit fallback immediately when zooming in so PIP R2T content appears without lag.
		-- Keep off-debounce for non-zoom transitions (e.g. unit count hovering near threshold).
		local leavingBecauseZoom = not (IsAtMinimumZoom(cameraState.zoom) and IsAtMinimumZoom(cameraState.targetZoom))
		local leavingNow = leavingBecauseZoom or miscState.hist.mode
		local holdTime = rawUseEngineMinimapFallback and 0.35 or (leavingNow and 0 or 0.75)
		if miscState.engineFallbackRawWantedSince and (now - miscState.engineFallbackRawWantedSince) < holdTime then
			useEngineMinimapFallback = miscState.engineMinimapActive
		else
			useEngineMinimapFallback = rawUseEngineMinimapFallback
		end
	end

	if useEngineMinimapFallback then
		tracy.ZoneBeginN("W:PIP:EngineMinimapFallback")
		-- Transition: PIP → engine minimap
		if not miscState.engineMinimapActive then
			miscState.baseMinimapIconScale = Spring.GetConfigFloat("MinimapIconScale", 3.5)
			miscState.engineMinimapActive = true
		end
		-- Always update geometry (handles animation, resize, position changes)
		Spring.SendCommands(
			string.format(
				"minimap geometry %d %d %d %d",
				math.floor(render.dim.l),
				math.floor(render.vsy - render.dim.t),
				math.floor(pipWidth),
				math.floor(pipHeight)
			)
		)
		-- Apply the icon scale (and density scaling) to the engine minimap's icon size
		if miscState.baseMinimapIconScale then
			local unitSize = miscState.baseMinimapIconScale * gl4Icons.GetIconScale()
			if config.iconDensityScaling then
				local totalUnits = #miscState.pipUnits
				local unitFraction = math.min(totalUnits / config.iconDensityMaxUnits, 1.0)
				local densityScale = 1.0 - (1.0 - config.iconDensityMinScale) * unitFraction
				local resBoost = 1.0 + 0.18 * math.min(math.max((render.vsy - 1080) / (2880 - 1080), 0), 1)
				unitSize = unitSize * densityScale * resBoost
			end
			Spring.SendCommands("minimap unitsize " .. unitSize)
		end
		-- Keep minimap unminimized so the engine updates its internal FBO each frame.
		-- SlaveMiniMap(true) prevents the engine from drawing it visually — we control
		-- when it appears via gl.DrawMiniMap(). Without this, the minimap FBO is stale
		-- because the engine skips updating minimized minimaps.
		Spring.SendCommands("minimap minimize 0")
		gl.SlaveMiniMap(true)
		gl.DrawMiniMap()

		-- Decal overlay on engine minimap (scorch marks, build plates)
		-- Uses multiply blend so decals darken terrain; reduced strength to match PIP appearance.
		UpdateDecalTexture()
		DrawDecalsOverlay(config.engineMinimapDecalStrength)

		-- Explosion overlay on engine minimap (stronger than normal PIP overlay)
		local exRing
		if config.engineMinimapExplosionOverlay and config.drawExplosions then
			exRing = gl4Prim.explosions.OverlayTarget(false)
		end
		if exRing then
			-- Set viewport to PIP rect so NDC [-1,1] maps to our area;
			-- adjust wtp offsets to 0-based coords for the shader
			gl.Viewport(render.dim.l, render.dim.b, pipWidth, pipHeight)
			gl.Scissor(render.dim.l, render.dim.b, pipWidth, pipHeight)
			local savedOffX, savedOffZ = wtp.offsetX, wtp.offsetZ
			wtp.offsetX = wtp.offsetX - render.dim.l
			wtp.offsetZ = wtp.offsetZ - render.dim.b
			-- A normal-blend base (visible against bright backgrounds), then the additive glow
			gl4Prim.explosions.DrawOverlay(exRing, false, 1.0, true)
			-- Restore
			wtp.offsetX, wtp.offsetZ = savedOffX, savedOffZ
			gl.Viewport(0, 0, render.vsx, render.vsy)
			gl.Scissor(false)
		end
		tracy.ZoneEnd()
	else
		-- Transition: engine minimap → PIP
		if miscState.engineMinimapActive then
			-- Restore original icon scale
			if miscState.baseMinimapIconScale then
				Spring.SendCommands("minimap unitsize " .. miscState.baseMinimapIconScale)
				Spring.SetConfigFloat("MinimapIconScale", miscState.baseMinimapIconScale)
				gl4Icons.iconScaleExpiry = 0 -- invalidate cached read
				miscState.baseMinimapIconScale = nil
			end
			Spring.SendCommands("minimap minimize 1")
			miscState.engineMinimapActive = false
			pipR2T.contentNeedsUpdate = true
			pipR2T.unitsNeedsUpdate = true
			pipR2T.contentLastUpdateTime = 0
			pipR2T.unitsLastUpdateTime = 0
			pipR2T.forceRefreshFrames = math.max(pipR2T.forceRefreshFrames or 0, 6)
			-- Invalidate GL4 icon caches — positions, VBO data, and mobile block
			-- are stale after potentially many frames without PIP rendering.
			gl4Icons._vboValid = false
			gl4Icons._mobileBlock = nil
			gl4Icons._mobileBlockAge = nil
			gl4Icons._slowVboValid = false
			gl4Icons._slowMobileBlock = nil
			gl4Icons._slowMobileBlockAge = nil
			for unitID in pairs(gl4Icons.cachedPosX) do
				gl4Icons.cachedPosX[unitID] = nil
			end
			for unitID in pairs(gl4Icons.cachedPosZ) do
				gl4Icons.cachedPosZ[unitID] = nil
			end
		end
	end

	----------------------------------------------------------------------------------------------------
	-- Units, features, and queues (using render-to-texture for performance)
	----------------------------------------------------------------------------------------------------
	-- Rewind: entering or leaving swaps every layer at once and a seek re-renders on the next
	-- update; playback and scrubbing ride the regular (performance-adaptive) update timers
	do
		local hist = miscState.hist
		if hist.mode ~= hist.renderedMode then
			hist.renderedMode = hist.mode
			pipR2T.contentNeedsUpdate = true
			pipR2T.unitsNeedsUpdate = true
			pipR2T.losNeedsUpdate = true
			pipR2T.forceRefreshFrames = math.max(pipR2T.forceRefreshFrames or 0, 2)
		end
		if hist.jumped then
			hist.jumped = false
			if hist.mode then
				pipR2T.unitsNeedsUpdate = true
				pipR2T.contentNeedsUpdate = true
				pipR2T.losNeedsUpdate = true
			end
		end
		-- playback advances the view every draw: re-render the layers when the frame moved, at
		-- most historyPlaybackRate times a second
		hist.due = false
		if hist.mode and hist.viewFrame ~= hist.renderedFrame then
			local now = os.clock()
			if now - (hist.renderedAt or 0) >= 1 / math.max(1, config.historyPlaybackRate) then
				hist.renderedFrame, hist.renderedAt, hist.due = hist.viewFrame, now, true
				pipR2T.unitsNeedsUpdate = true
				pipR2T.contentNeedsUpdate = true
			end
		end
	end

	if gl.R2tHelper and not useEngineMinimapFallback then
		tracy.ZoneBeginN("W:PIP:DrawScreen:R2T")
		local currentTime = os.clock()
		local dynamicUpdateRate = CalculateDynamicUpdateRate()
		local pipUpdateInterval = dynamicUpdateRate > 0 and (1 / dynamicUpdateRate) or 0
		local pausedIdle = miscState.PausedIdle()
		if pausedIdle then
			pipUpdateInterval = math.max(pipUpdateInterval, config.pausedUpdateInterval)
		elseif miscState.pausedIdle then
			pipR2T.unitsNextUpdateTime, pipR2T.contentNextUpdateTime = 0, 0 -- don't wait out the long interval
		end
		miscState.pausedIdle = pausedIdle
		local runR2TUpdates = true
		-- live content only changes per sim frame, so updates are spread over the render-only
		-- draws; a rewind advances its view every draw and needs every one of them
		local urgentR2TUpdate = pipR2T.forceRefreshFrames > 0
			or not pipR2T.contentTex
			or not pipR2T.unitsTex
			or miscState.hist.due
		if not urgentR2TUpdate then
			if miscState.pendingPipR2TUpdate then
				if sameGameFrameAsLastDraw then
					miscState.pendingPipR2TUpdate = false
				else
					-- No render-only draw arrived before the next simframe. Catch up now;
					-- this is the low-FPS case where deferring is not achievable.
					miscState.pendingPipR2TUpdate = false
				end
			elseif (not sameGameFrameAsLastDraw) and hadRenderOnlyDraw then
				miscState.pendingPipR2TUpdate = true
				runR2TUpdates = false
			end

			if runR2TUpdates and sameGameFrameAsLastDraw then
				local availableRenderOnlyDraws = miscState.pipAvailableRenderOnlyDraws or 1
				if availableRenderOnlyDraws > 1 then
					local gameFrameInterval = miscState.pipGameFrameInterval or (1 / 30)
					local updateSlotsNeeded = math.ceil(dynamicUpdateRate * gameFrameInterval)
					updateSlotsNeeded = math.max(1, math.min(updateSlotsNeeded, availableRenderOnlyDraws))
					local firstUpdateSlot = availableRenderOnlyDraws - updateSlotsNeeded + 1
					if miscState.pipRenderOnlyDraw < firstUpdateSlot then
						runR2TUpdates = false
					end
				end
			end
		end

		-- Decrement the force-refresh counter (grace period after ViewResize / preset change)
		if pipR2T.forceRefreshFrames > 0 then
			pipR2T.forceRefreshFrames = pipR2T.forceRefreshFrames - 1
		end

		-- Force immediate units re-render when fullview state changes.
		-- The main transition detection code (below) runs AFTER UpdateR2TUnits,
		-- so detect the change here to ensure the ghost pass runs on the same frame.
		do
			local _, fv = Spring.GetSpectatingState()
			if miscState.lastFullview ~= nil and miscState.lastFullview ~= fv then
				pipR2T.unitsNeedsUpdate = true
			end
		end

		-- Force immediate units re-render when unitpic display state changes
		-- (zooming out from unitpics to icons or vice versa)
		-- Uses targetZoom (same as GL4DrawIcons) so the transition is detected on the
		-- same frame the user scrolls, not after the smooth zoom animation catches up.
		do
			local aboveUnitpicThreshold = config.showUnitpics and cameraState.targetZoom >= config.unitpicZoomThreshold
			if not aboveUnitpicThreshold then
				gl4Icons.DeactivateUnitpics()
			end
			local nowUseUnitpics = aboveUnitpicThreshold
				and (gl4Icons.unitpicsActive or #miscState.pipUnits <= config.unitpicMaxUnits)
			if miscState._lastUseUnitpics ~= nil and miscState._lastUseUnitpics ~= nowUseUnitpics then
				pipR2T.unitsNeedsUpdate = true
			end
			miscState._lastUseUnitpics = nowUseUnitpics
		end

		if runR2TUpdates then
			tracy.ZoneBeginN("W:PIP:DrawScreen:R2TUpdates")
			-- (LOS texture updates happen inside UpdateR2TCheapLayers: the texture is only
			-- sampled when the cheap-layers content re-renders, so refreshing it every
			-- frame here was wasted work)

			-- Update decal overlay texture (when decals were added or removed, or have faded)
			UpdateDecalTexture()

			-- Update oversized units texture at throttled rate (expensive layers)
			local drawStartTime = os.clock()
			local prevUnitsTime = pipR2T.unitsLastUpdateTime
			UpdateR2TUnits(currentTime, pipUpdateInterval, pipWidth, pipHeight)
			local unitsJustRendered = pipR2T.unitsLastUpdateTime ~= prevUnitsTime

			-- Update the cached features layer (re-renders only when the feature set
			-- changes or the view outgrows what the composite blit compensates; the
			-- stagger hint keeps non-urgent renders off units-render frames)
			UpdateR2TFeatures(currentTime, pipWidth, pipHeight, unitsJustRendered)

			-- Update oversized cheap layers texture at throttled rate. Pass whether the
			-- units texture just rendered so a timer-driven cheap-layers render can be
			-- staggered onto the next frame instead of stacking both passes in one frame.
			local prevContentTime = pipR2T.contentLastUpdateTime
			local groundUpdateInterval = math.max(pipUpdateInterval, 1 / config.groundMaxUpdateRate)
			UpdateR2TCheapLayers(currentTime, groundUpdateInterval, pipWidth, pipHeight, unitsJustRendered)

			-- Only record draw time when actual rendering occurred (not throttled no-ops)
			local didRender = pipR2T.unitsLastUpdateTime ~= prevUnitsTime
				or pipR2T.contentLastUpdateTime ~= prevContentTime
			if didRender then
				local drawTime = os.clock() - drawStartTime
				pipR2T.contentLastDrawTime = drawTime

				-- Add to frame time history (ring buffer of last N frames)
				pipR2T.contentDrawTimeHistoryIndex = (
					pipR2T.contentDrawTimeHistoryIndex % config.pipFrameTimeHistorySize
				) + 1
				pipR2T.contentDrawTimeHistory[pipR2T.contentDrawTimeHistoryIndex] = drawTime

				-- Calculate average of frame times
				local sum = 0
				local count = 0
				for i = 1, config.pipFrameTimeHistorySize do
					if pipR2T.contentDrawTimeHistory[i] then
						sum = sum + pipR2T.contentDrawTimeHistory[i]
						count = count + 1
					end
				end
				pipR2T.contentDrawTimeAverage = count > 0 and (sum / count) or 0
			end
			tracy.ZoneEnd()
		end

		-- Update content mask display list if dimensions or position changed
		local maskStripH = miscState.hist.StripH()
		local maskNeedsUpdate = (
			math.floor(pipWidth) ~= pipR2T.contentMaskLastWidth
			or math.floor(pipHeight) ~= pipR2T.contentMaskLastHeight
			or math.floor(render.dim.l) ~= pipR2T.contentMaskLastL
			or math.floor(render.dim.b) ~= pipR2T.contentMaskLastB
			or maskStripH ~= pipR2T.contentMaskLastStripH
			or miscState.externalFrame.active ~= pipR2T.contentMaskLastFramed
		)
		if maskNeedsUpdate then
			if pipR2T.contentMaskDlist then
				gl.DeleteList(pipR2T.contentMaskDlist)
			end
			pipR2T.contentMaskDlist = gl.CreateList(function()
				pipView.DrawMapMask(maskStripH)
			end)
			-- Also invalidate text display lists when position changes
			pipView.ReleaseText()
			pipR2T.contentMaskLastWidth = math.floor(pipWidth)
			pipR2T.contentMaskLastHeight = math.floor(pipHeight)
			pipR2T.contentMaskLastL = math.floor(render.dim.l)
			pipR2T.contentMaskLastB = math.floor(render.dim.b)
			pipR2T.contentMaskLastStripH = maskStripH
			pipR2T.contentMaskLastFramed = miscState.externalFrame.active
		end

		-- Validate the R2T textures are still usable (may have been invalidated by engine
		-- GL changes). Throttled: TextureInfo is a driver query and the known invalidation
		-- events (preset change, ViewResize) all set forceRefreshFrames anyway.
		if currentTime >= (pipR2T.texInfoNextValidateTime or 0) or pipR2T.forceRefreshFrames > 0 then
			pipR2T.texInfoNextValidateTime = currentTime + 0.25
			if pipR2T.contentTex then
				local texInfo = gl.TextureInfo(pipR2T.contentTex)
				if not texInfo or texInfo.xsize <= 0 then
					pipR2T.contentInvalidInfoStreak = (pipR2T.contentInvalidInfoStreak or 0) + 1
					if pipR2T.contentInvalidInfoStreak >= 2 then
						gl.DeleteTexture(pipR2T.contentTex)
						pipR2T.contentTex = nil
						pipR2T.contentNeedsUpdate = true
						pipR2T.contentInvalidInfoStreak = 0
					end
				else
					pipR2T.contentInvalidInfoStreak = 0
				end
			end
			if pipR2T.unitsTex then
				local texInfo = gl.TextureInfo(pipR2T.unitsTex)
				if not texInfo or texInfo.xsize <= 0 then
					pipR2T.unitsInvalidInfoStreak = (pipR2T.unitsInvalidInfoStreak or 0) + 1
					if pipR2T.unitsInvalidInfoStreak >= 2 then
						gl.DeleteTexture(pipR2T.unitsTex)
						pipR2T.unitsTex = nil
						pipR2T.unitsNeedsUpdate = true
						pipR2T.unitsInvalidInfoStreak = 0
					end
				else
					pipR2T.unitsInvalidInfoStreak = 0
				end
			end
		end
		if pipR2T.contentTex then
			tracy.ZoneBeginN("W:PIP:DrawScreen:Composite")
			-- Scissor the whole composite to the PIP rect (slightly padded): bounds the
			-- otherwise fullscreen stencil clear to the region actually used, and clips the
			-- oversized blit quads the same way the stencil already does at the window edge
			gl.Scissor(
				math.floor(render.dim.l) - 2,
				math.floor(render.dim.b) - 2,
				math.ceil(render.dim.r - render.dim.l) + 4,
				math.ceil(render.dim.t - render.dim.b) + 4
			)
			-- Set up stencil buffer to clip to rounded corners
			gl.Clear(GL.STENCIL_BUFFER_BIT)
			gl.StencilTest(true)
			gl.StencilFunc(GL.ALWAYS, 1, 0xFF) -- Always pass, write 1 to stencil buffer
			gl.StencilOp(GL.KEEP, GL.KEEP, GL.REPLACE) -- Replace stencil value where we draw
			gl.ColorMask(false, false, false, false) -- Don't draw to color buffer

			-- Draw the rounded mask shape into stencil buffer
			if pipR2T.contentMaskDlist then
				gl.CallList(pipR2T.contentMaskDlist)
			end

			-- Now draw content only where stencil == 1
			gl.ColorMask(true, true, true, true) -- Enable color writes
			gl.StencilFunc(GL.EQUAL, 1, 0xFF) -- Only draw where stencil == 1
			gl.StencilOp(GL.KEEP, GL.KEEP, GL.KEEP) -- Don't modify stencil buffer

			-- Reset GL state — mask drawing dirties color/blending state
			glFunc.Color(1, 1, 1, 1)
			gl.Blending(GL.ONE, GL.ONE_MINUS_SRC_ALPHA) -- Premultiplied alpha: opaque map shows fully, transparent off-map areas pass through

			-- Blit oversized content texture (cheap layers: ground, water, LOS) with camera shift
			BlitShiftedTexture(
				pipR2T.contentTex,
				pipR2T.contentTexWidth,
				pipR2T.contentTexHeight,
				pipR2T.contentWcx,
				pipR2T.contentWcz,
				pipR2T.contentZoom,
				pipR2T.contentRotation
			)

			-- Blit cached features layer between ground and units (premultiplied; the
			-- zoom fade multiplies here so it animates every frame without re-renders)
			if pipR2T.featuresTex then
				local featureFade = pools.ComputeFeatureFade()
				if featureFade > 0 then
					glFunc.Color(featureFade, featureFade, featureFade, featureFade)
					BlitShiftedTexture(
						pipR2T.featuresTex,
						pipR2T.featuresTexWidth,
						pipR2T.featuresTexHeight,
						pipR2T.featuresWcx,
						pipR2T.featuresWcz,
						pipR2T.featuresZoom,
						pipR2T.featuresRotation
					)
					glFunc.Color(1, 1, 1, 1)
				end
			end

			pools.DrawShroud()

			-- Not part of the units texture, which is redrawn less often than a cursor needs
			if interactionState.trackingPlayerID and not miscState.hist.mode then
				pools.DrawLiveCursorGlow()
			end

			-- Blit oversized units texture (expensive layers: units, features, projectiles)
			-- Uses premultiplied alpha: FBO was rendered with BlendFuncSeparate for correct alpha
			if pipR2T.unitsTex then
				gl.Blending(GL.ONE, GL.ONE_MINUS_SRC_ALPHA)
				BlitShiftedTexture(
					pipR2T.unitsTex,
					pipR2T.unitsTexWidth,
					pipR2T.unitsTexHeight,
					pipR2T.unitsWcx,
					pipR2T.unitsWcz,
					pipR2T.unitsZoom,
					pipR2T.unitsRotation
				)
			end
			gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA) -- Explicitly restore blend func

			-- Blit map ruler directly to screen (not in oversized texture — rulers are edge-fixed)
			if uiState.drawingGround and config.showMapRuler then
				local _, _, spec = spFunc.GetPlayerInfo(Spring.GetLocalPlayerID(), false)
				if not spec then
					UpdateMapRulerTexture()
					if pipR2T.rulerTex then
						gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
						gl.R2tHelper.BlendTexRect(
							pipR2T.rulerTex,
							render.dim.l,
							render.dim.b,
							render.dim.r,
							render.dim.t,
							true
						)
						gl.Blending(true)
					end
				end
			end

			-- Disable stencil test and composite scissor
			gl.StencilTest(false)
			gl.Scissor(false)

			-- Draw minimap overlays from other widgets (only in minimap mode)
			-- This is done here in DrawScreen (not in R2T) because matrix manipulation works correctly here
			-- (skipped while rewinding: other widgets would draw live state over the past)
			if
				isMinimapMode
				and WG.minimap
				and widgetHandler
				and widgetHandler.DrawInMiniMapList
				and not miscState.hist.mode
			then
				tracy.ZoneBeginN("W:PIP:DrawInMiniMapWidgets")
				local minimapWidth = render.dim.r - render.dim.l
				local minimapHeight = render.dim.t - render.dim.b

				-- Get the world coordinates visible in the PIP
				local worldL, worldR, worldB, worldT = render.world.l, render.world.r, render.world.b, render.world.t

				-- Use scissor to clip to PIP area
				gl.Scissor(render.dim.l, render.dim.b, minimapWidth, minimapHeight)

				-- Set a flag that widgets can check during their DrawInMiniMap
				WG.minimap.isDrawingInPip = true

				-- Update module-level upvalues for the minimap API functions (avoids per-frame closures)
				-- For shaders: pass in world-normalized coords (NOT Y-flipped), shaders do their own flip
				minimapApi.left = worldL / mapInfo.mapSizeX
				minimapApi.right = worldR / mapInfo.mapSizeX
				minimapApi.bottom = worldB / mapInfo.mapSizeZ -- world Z coords, shader will flip
				minimapApi.top = worldT / mapInfo.mapSizeZ
				minimapApi.zoom = mapInfo.mapSizeX / (worldR - worldL)

				-- Expose pre-created functions (no per-frame allocation)
				WG.minimap.getNormalizedVisibleArea = minimapApi.getNormalizedVisibleArea
				WG.minimap.getZoomLevel = minimapApi.getZoomLevel

				-- Compute the visible rectangle in full-minimap pixel coordinates.
				-- Widgets handle rotation themselves via getCurrentMiniMapRotationOption(),
				-- so we do not apply another GL rotation here.
				--
				-- Widget pixel coordinate conventions per rotation:
				--   DEG_0:   pixelX = worldX/mapX * sx,            pixelY = sz - worldZ/mapZ * sz
				--   DEG_90:  pixelX = worldZ/mapZ * sx,            pixelY = worldX/mapX * sz
				--   DEG_180: pixelX = sx - worldX/mapX * sx,       pixelY = worldZ/mapZ * sz
				--   DEG_270: pixelX = sx - worldZ/mapZ * sx,       pixelY = sz - worldX/mapX * sz
				--
				local rotCategory = 0
				if render.minimapRotation then
					rotCategory = math.floor((render.minimapRotation / math.pi * 2 + 0.5) % 4)
				end

				local visPixelLeft, visPixelRight, visPixelTop, visPixelBottom
				if rotCategory == 1 then -- 90°
					visPixelLeft = worldT / mapInfo.mapSizeZ * minimapWidth
					visPixelRight = worldB / mapInfo.mapSizeZ * minimapWidth
					visPixelBottom = worldL / mapInfo.mapSizeX * minimapHeight
					visPixelTop = worldR / mapInfo.mapSizeX * minimapHeight
				elseif rotCategory == 2 then -- 180°
					visPixelLeft = (1 - worldR / mapInfo.mapSizeX) * minimapWidth
					visPixelRight = (1 - worldL / mapInfo.mapSizeX) * minimapWidth
					visPixelTop = worldB / mapInfo.mapSizeZ * minimapHeight
					visPixelBottom = worldT / mapInfo.mapSizeZ * minimapHeight
				elseif rotCategory == 3 then -- 270°
					visPixelLeft = (1 - worldB / mapInfo.mapSizeZ) * minimapWidth
					visPixelRight = (1 - worldT / mapInfo.mapSizeZ) * minimapWidth
					visPixelBottom = (1 - worldR / mapInfo.mapSizeX) * minimapHeight
					visPixelTop = (1 - worldL / mapInfo.mapSizeX) * minimapHeight
				else -- 0° (default)
					visPixelLeft = worldL / mapInfo.mapSizeX * minimapWidth
					visPixelRight = worldR / mapInfo.mapSizeX * minimapWidth
					visPixelTop = (1 - worldT / mapInfo.mapSizeZ) * minimapHeight
					visPixelBottom = (1 - worldB / mapInfo.mapSizeZ) * minimapHeight
				end

				-- Remap the full minimap viewport so its visible pixel rectangle fills the PIP.
				-- This transform happens after vertex shading, so it also covers GL4 widgets
				-- that write minimap NDC directly and therefore ignore the fixed-function matrix.
				local visiblePixelWidth = visPixelRight - visPixelLeft
				local visiblePixelHeight = visPixelTop - visPixelBottom
				local overlayViewportWidth = minimapWidth * minimapWidth / visiblePixelWidth
				local overlayViewportHeight = minimapHeight * minimapHeight / visiblePixelHeight
				local overlayViewportX = render.dim.l - visPixelLeft * minimapWidth / visiblePixelWidth
				local overlayViewportY = render.dim.b - visPixelBottom * minimapHeight / visiblePixelHeight

				local zoneNames = miscState.inMiniMapZoneNames
				for _, w in ipairs(widgetHandler.DrawInMiniMapList) do
					if w ~= widget then -- Don't recursively call ourselves
						local zoneName = zoneNames[w] ---@type string?
						if not zoneName then
							zoneName = "W:PIP:InMiniMap:" .. (w.whInfo and w.whInfo.name or "?")
							zoneNames[w] = zoneName
						end
						tracy.ZoneBeginN(zoneName)
						-- Save current matrices
						gl.MatrixMode(GL.PROJECTION)
						glFunc.PushMatrix()
						gl.LoadIdentity()

						-- Keep fixed-function widgets in the engine's full-minimap pixel space.
						gl.Ortho(0, minimapWidth, 0, minimapHeight, -1, 1)

						gl.MatrixMode(GL.MODELVIEW)
						glFunc.PushMatrix()
						gl.LoadIdentity()

						-- Offset and scale the full minimap so the visible area fills the PIP.
						gl.Viewport(overlayViewportX, overlayViewportY, overlayViewportWidth, overlayViewportHeight)

						-- Direct call instead of pcall closure to avoid per-widget per-frame allocations
						-- Isolate external widget failures so matrix/scissor cleanup still runs.
						local drawFunc = w.DrawInMiniMap
						if drawFunc then
							pcall(drawFunc, w, minimapWidth, minimapHeight)
						end

						-- Restore viewport to full screen
						gl.Viewport(0, 0, render.vsx, render.vsy)

						-- Restore matrices
						gl.MatrixMode(GL.MODELVIEW)
						glFunc.PopMatrix()
						gl.MatrixMode(GL.PROJECTION)
						glFunc.PopMatrix()
						gl.MatrixMode(GL.MODELVIEW)
						tracy.ZoneEnd()
					end
				end

				-- Clear the flag and disable scissor
				WG.minimap.isDrawingInPip = false
				gl.Scissor(false)

				-- Reset GL state that widgets may have left dirty
				glFunc.Texture(false)
				glFunc.Color(1, 1, 1, 1)
				gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
				gl.DepthTest(false)
				gl.DepthMask(false)
				gl.Culling(false)
				gl.PolygonMode(GL.FRONT_AND_BACK, GL.FILL)
				gl.LineWidth(1.0)
				-- Reset stencil state (attack range widget uses stencil)
				gl.StencilTest(false)
				gl.StencilMask(255)
				gl.StencilOp(GL.KEEP, GL.KEEP, GL.KEEP)
				gl.ColorMask(true, true, true, true)
				tracy.ZoneEnd()
			end
			tracy.ZoneEnd()
		end
		tracy.ZoneEnd()
	end

	-- Draw map markers and camera view bounds at full frame rate (not throttled with unitsTex)
	-- Drawn after DrawInMiniMap overlays so they appear on top of everything
	tracy.ZoneBeginN("W:PIP:DrawScreen:MinimapOverlays")
	local histMarks = miscState.hist.mode
	miscState.shownMarkers = histMarks and miscState.hist.markList or miscState.mapMarkers
	if
		histMarks
		or isMinimapMode
		or #miscState.mapMarkers > 0
		or (config.showMapDrawings and #miscState.mapLines > 0)
	then
		local minimapWidth = render.dim.r - render.dim.l
		local minimapHeight = render.dim.t - render.dim.b
		gl.Scissor(render.dim.l, render.dim.b, minimapWidth, minimapHeight)

		if render.minimapRotation ~= 0 then
			local centerX = render.dim.l + minimapWidth / 2
			local centerY = render.dim.b + minimapHeight / 2
			glFunc.PushMatrix()
			glFunc.Translate(centerX, centerY, 0)
			glFunc.Rotate(render.minimapRotation * 180 / math.pi, 0, 0, 1)
			glFunc.Translate(-centerX, -centerY, 0)
		end

		if histMarks then
			miscState.hist.DrawMapMarks()
		else
			pools.DrawMapLines()
			DrawMapMarkers()
		end

		if render.minimapRotation ~= 0 then
			glFunc.PopMatrix()
		end

		-- Draw camera view bounds OUTSIDE the rotation matrix so it can pixel-align after rotation
		if isMinimapMode then
			DrawCameraViewBounds()
		end

		gl.Scissor(false)
	end

	-- Draw tracking indicators
	pipView.DrawTrackingBorder()
	tracy.ZoneEnd()

	----------------------------------------------------------------------------------------------------
	-- Buttons and hover effects
	----------------------------------------------------------------------------------------------------
	tracy.ZoneBeginN("W:PIP:DrawScreen:UI")
	if gl.R2tHelper then
		-- Update mouse hover state
		interactionState.isMouseOverPip = (
			mx >= render.dim.l
			and mx <= render.dim.r
			and my >= render.dim.b - miscState.hist.StripH()
			and my <= render.dim.t
		)

		ui.RefreshVisibleButtons()
		pipView.DrawControls(mx, my, mbl)
		local timelineLayout = miscState.hist.ComputeLayout(mx, my)
		if timelineLayout.visible then
			pipView.DrawTimeline(timelineLayout, mx, my)
		end
	end
	tracy.ZoneEnd()

	tracy.ZoneBeginN("W:PIP:DrawScreen:DynamicOverlays")
	if not uiState.isAnimating then
		-- Display tracked player name at top-center of PIP (when hovering or just after switching player)
		pipView.DrawTrackedName()

		-- Display resource bars when tracking a player camera (hidden when PIP is hovered)
		pipView.DrawTrackedResources()

		-- Display minimap overlay when tracking a player camera (hidden when PIP is hovered)
		DrawTrackedPlayerMinimap()

		pools.DrawMarkerArrows()

		-- Draw box selection rectangle
		DrawBoxSelection()

		-- Draw area command circle
		DrawAreaCommand()

		-- Draw build cursor with rotation applied
		DrawBuildCursorWithRotation()

		DrawAimRing()

		-- Draw formation dots overlay (command queues are now in R2T)
		DrawFormationDotsOverlay()

		-- Display current max update rate (top-left corner)
		if config.showPipFps then
			local fontSize = 12
			local padding = 12
			font:Begin()
			font:SetTextColor(0.85, 0.85, 0.85, 1)
			font:SetOutlineColor(0, 0, 0, 0.5)
			local fpsText = string.format("%.0f FPS", pipR2T.contentCurrentUpdateRate)
				.. "\n"
				.. pipR2T.contentDrawTimeAverage
			if config.showPipTimers then
				fpsText = fpsText
					.. string.format(
						"\ntotal %.1fms  items %d\nfeat %.2f  proj %.2f\nexpl %.2f  icons %.2f",
						perfTimers.total * 1000,
						perfTimers.itemCount,
						perfTimers.features * 1000,
						perfTimers.projectiles * 1000,
						perfTimers.explosions * 1000,
						perfTimers.icons * 1000
					)
			end
			font:Print(fpsText, render.dim.l + padding, render.dim.t - (fontSize * 1.6) - padding, fontSize * 2, "no")
			font:End()
		end
	end

	tracy.ZoneEnd()

	-- Note: In minimap mode, we don't call gl.DrawMiniMap() because it would render the engine
	-- minimap terrain on top of our PIP. The engine minimap is minimized instead.
	-- DrawInMiniMap overlays from other widgets are handled in RenderPipContents() during R2T.
	-- Widgets can check WG['minimap'].isPipMinimapActive() or WG['minimap'].isDrawingInPip to adapt.

	-- a look with something to draw over all of it (optional)
	if pipView.EndDraw then
		pipView.EndDraw()
	end

	glFunc.Color(1, 1, 1, 1)
	tracy.ZoneEnd()
end

function widget:DrawWorld()
	-- Skip if fully minimized (no world view to show)
	if (uiState.inMinMode and not uiState.isAnimating) or miscState.handlerHidden then
		return
	end

	-- In minimap mode, don't draw pip view rectangle in world
	if isMinimapMode then
		return
	end

	-- Draw rectangle outline in world view marking PIP boundaries
	if config.showViewRectangleInWorld and not interactionState.trackingPlayerID then
		local r, g, b = 1, 1, 1

		local innerLineDist = 8
		local cornerSize = 11
		local lineWidthMult = 0.66 + (render.vsy / 4000)
		gl.DepthTest(false)
		glFunc.LineWidth(7 * lineWidthMult)
		glFunc.Color(0, 0, 0, 0.05)
		glFunc.BeginEnd(
			glConst.LINE_STRIP,
			DrawGroundBox,
			render.world.l,
			render.world.r,
			render.world.b,
			render.world.t,
			cornerSize
		)
		glFunc.Color(0, 0, 0, 0.015)
		glFunc.BeginEnd(
			glConst.LINE_STRIP,
			DrawGroundBox,
			render.world.l + innerLineDist,
			render.world.r - innerLineDist,
			render.world.b + innerLineDist,
			render.world.t - innerLineDist,
			cornerSize * 0.65
		)
		glFunc.LineWidth(2.5 * lineWidthMult)
		glFunc.Color(r, g, b, 0.25)
		glFunc.BeginEnd(
			glConst.LINE_STRIP,
			DrawGroundBox,
			render.world.l,
			render.world.r,
			render.world.b,
			render.world.t,
			cornerSize
		)
		glFunc.Color(r, g, b, 0.045)
		glFunc.BeginEnd(
			glConst.LINE_STRIP,
			DrawGroundBox,
			render.world.l + innerLineDist,
			render.world.r - innerLineDist,
			render.world.b - innerLineDist,
			render.world.t + innerLineDist,
			cornerSize * 0.65
		)
	end

	-- Note: Formation lines are not drawn in world view (customformations widget handles this)

	-- Draw build drag line if actively dragging
	local dragCount = #interactionState.buildDragPositions
	if interactionState.areBuildDragging and dragCount > 1 then
		glFunc.Color(1, 1, 0, 0.6)
		glFunc.LineWidth(2.0)
		gl.LineStipple(true)
		gl.DepthTest(true)
		glFunc.BeginEnd(GL.LINE_STRIP, function()
			for i = 1, dragCount do
				local pos = interactionState.buildDragPositions[i]
				local wy = spFunc.GetGroundHeight(pos.wx, pos.wz)
				glFunc.Vertex(pos.wx, wy + 5, pos.wz)
			end
		end)
		gl.LineStipple(false)
		gl.DepthTest(false)
		glFunc.LineWidth(1.0)
	end

	-- Draw area command radius circle if actively dragging
	if interactionState.areAreaDragging then
		local mx, my = spFunc.GetMouseState()
		local wx, wz = PipToWorldCoords(mx, my)
		local startWX, startWZ =
			PipToWorldCoords(interactionState.areaCommandStartX, interactionState.areaCommandStartY)
		local dx = wx - startWX
		local dz = wz - startWZ
		local radius = math.sqrt(dx * dx + dz * dz)

		if radius > 5 then -- Only draw if dragged more than 5 elmos
			local _, cmdID = Spring.GetActiveCommand()
			if cmdID and cmdID > 0 then
				local color = cmdColors[cmdID] or cmdColors.unknown
				local wy = spFunc.GetGroundHeight(startWX, startWZ)

				gl.DepthTest(true)
				gl.Blending(GL.SRC_ALPHA, GL.ONE)

				-- Draw filled circle with additive blending
				glFunc.Color(color[1], color[2], color[3], 0.25)
				gl.DrawGroundCircle(startWX, wy, startWZ, radius, 32)

				gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
				gl.DepthTest(false)
			end
		end
	end

	glFunc.Color(1, 1, 1, 1)
end

function widget:DrawInMiniMap(minimapWidth, minimapHeight)
	-- In minimap mode, don't draw PIP viewport rectangle on the minimap (we ARE the minimap)
	if isMinimapMode then
		return
	end
	if uiState.inMinMode or miscState.handlerHidden then
		return
	end
	if not config.showViewRectangleOnMinimap then
		return
	end

	-- Calculate the viewport in world space
	local wcx, wcz = cameraState.wcx, cameraState.wcz
	local pipWidth = render.dim.r - render.dim.l
	local pipHeight = render.dim.t - render.dim.b
	local hw = 0.5 * pipWidth / cameraState.zoom
	local hh = 0.5 * pipHeight / cameraState.zoom

	-- At 90/270 degrees, the world dimensions are swapped relative to screen
	-- We need to swap the rectangle dimensions to match what's actually visible
	local rotDeg = 0
	if render.minimapRotation then
		rotDeg = math.abs(render.minimapRotation * 180 / math.pi) % 360
	end
	local isRotated90 = (rotDeg > 45 and rotDeg < 135) or (rotDeg > 225 and rotDeg < 315)
	if isRotated90 then
		hw, hh = hh, hw
	end

	-- The minimap itself is rotated, so we need to transform the world position
	-- to account for the minimap's rotation
	local worldX, worldZ = wcx, wcz
	if render.minimapRotation and render.minimapRotation ~= 0 then
		-- Rotate the center point by the inverse of minimap rotation
		-- around the map center
		local mapCenterX = mapInfo.mapSizeX / 2
		local mapCenterZ = mapInfo.mapSizeZ / 2
		local dx = worldX - mapCenterX
		local dz = worldZ - mapCenterZ
		local cos_a = math.cos(-render.minimapRotation)
		local sin_a = math.sin(-render.minimapRotation)
		worldX = mapCenterX + (dx * cos_a - dz * sin_a)
		worldZ = mapCenterZ + (dx * sin_a + dz * cos_a)
	end

	-- Convert to minimap coordinates
	local centerX = (worldX / mapInfo.mapSizeX) * minimapWidth
	local centerY = (1 - (worldZ / mapInfo.mapSizeZ)) * minimapHeight

	-- Convert half-dimensions to minimap pixel size
	local halfWidth = (hw / mapInfo.mapSizeX) * minimapWidth
	local halfHeight = (hh / mapInfo.mapSizeZ) * minimapHeight

	-- Draw rectangle showing PIP view area (team-colored if tracking player)
	-- Use same resolution-scaled line widths as the PIP border shape
	local linewidth = 1.5 * ((render.vsx + 1000) / 3000)
	local outlinewidth = 3 * ((render.vsx + 1000) / 3000)
	glFunc.Texture(false)
	gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
	glFunc.PushMatrix()

	-- Translate to center and rotate
	glFunc.Translate(centerX, centerY, 0)
	if render.minimapRotation and render.minimapRotation ~= 0 then
		glFunc.Rotate(render.minimapRotation * 180 / math.pi, 0, 0, 1)
	end

	-- Draw dark background rectangle (centered at origin after transform)
	-- Use same fixed screen-pixel chamfer as PIP border (2.5 pixels at 1080p)
	-- Stays constant regardless of zoom level
	local chamfer = 2.5 * (render.vsy / 1080)
	local cx = chamfer
	local cy = chamfer
	pools.minimapViewRect.halfWidth = halfWidth
	pools.minimapViewRect.halfHeight = halfHeight
	pools.minimapViewRect.cx = cx
	pools.minimapViewRect.cy = cy

	-- draw dark outline
	glFunc.Color(0, 0, 0, 0.4)
	glFunc.LineWidth(outlinewidth)
	glFunc.BeginEnd(GL.LINE_LOOP, pools.DrawMinimapViewRectLoop)

	-- Use team color if tracking a player, otherwise white
	local r, g, b = 0.85, 0.85, 0.85
	if interactionState.trackingPlayerID then
		local _, _, _, teamID = spFunc.GetPlayerInfo(interactionState.trackingPlayerID, false)
		if teamID then
			r, g, b = Spring.GetTeamColor(teamID)
		end
	end

	-- draw bright line
	glFunc.Color(r, g, b, 0.8)
	glFunc.LineWidth(linewidth)
	glFunc.BeginEnd(GL.LINE_LOOP, pools.DrawMinimapViewRectLoop)

	glFunc.LineWidth(1.0)
	glFunc.Color(1, 1, 1, 1)
	glFunc.PopMatrix()
end

-- Timer for periodic ghost building cleanup (checks ghosts outside PIP viewport)
-- ghostCleanupTimer stored in cache table to avoid a top-level local
cache.ghostCleanupTimer = 0
cache.guishaderWasActive = WG.guishader ~= nil
cache.guishaderCheckTimer = 0

function widget:Update(dt)
	FollowHandlerHidden()
	miscState.hist.Advance(dt)
	local histStore = miscState.hist.Feeds()
	if histStore then
		histStore:Update()
	end
	-- if WG['pip'..pipNumber] and WG['pip'..pipNumber].DebugCameraSequence and not onlyonce then
	-- 	WG['pip'..pipNumber].DebugCameraSequence()
	-- 	onlyonce = true
	-- end

	-- Detect guishader toggle: force refresh when it comes back on
	-- (must run even when minimized so the minimize-button blur is restored)
	cache.guishaderCheckTimer = cache.guishaderCheckTimer + dt
	if cache.guishaderCheckTimer >= 0.5 then
		cache.guishaderCheckTimer = 0
		local guishaderActive = WG.guishader ~= nil
		if guishaderActive and not cache.guishaderWasActive then
			UpdateGuishaderBlur()
		end
		cache.guishaderWasActive = guishaderActive
		-- Detect team color changes (e.g. anonymous mode toggle, player swaps)
		local colorsChanged = false
		for tID, cached in pairs(teamColors) do
			local r, g, b, a = Spring.GetTeamColor(tID)
			if r ~= cached[1] or g ~= cached[2] or b ~= cached[3] then
				cached[1], cached[2], cached[3], cached[4] = r, g, b, a
				colorsChanged = true
			end
		end
		if colorsChanged then
			pipR2T.unitsNeedsUpdate = true
			pipR2T.frameNeedsUpdate = true
			miscState.mapLinesDirty = true
		end
	end

	if isMinimapMode and miscState.minimapInitialRotationSyncPending and gameHasStarted then
		miscState.minimapInitialRotationSyncPending = false
		local currentRotation = Spring.GetMiniMapRotation and Spring.GetMiniMapRotation() or 0
		render.minimapRotation = currentRotation
		render.lastMinimapRotation = currentRotation
		widget:ViewResize()
		pipR2T.contentNeedsUpdate = true
		pipR2T.unitsNeedsUpdate = true
		pipR2T.frameNeedsUpdate = true
		pipR2T.forceRefreshFrames = 5
	end

	-- Run optional API debug sequence regardless of minimization state.
	UpdateDebugCameraSequenceApi(os.clock())

	-- Update wall-clock time (always advances, even when paused — used for blink/pulse animations)
	-- Both clocks run while minimized too: a minimized instance can be the history recorder
	wallClockTime = wallClockTime + dt

	-- Update game time (only when game is not paused)
	local _, _, isPaused = Spring.GetGameSpeed()
	if not isPaused then
		gameTime = gameTime + dt
	end

	-- Skip ALL heavy processing when minimized and not animating.
	-- DrawScreen/DrawWorld already return early when minimized, so ghost cleanup,
	-- TV camera, zoom interpolation, hover detection, etc. are pure waste.
	if uiState.inMinMode and not uiState.isAnimating then
		return
	end

	miscState.pendingPipMaintenanceDt = (miscState.pendingPipMaintenanceDt or 0) + dt
	if not miscState.pendingPipMaintenance then
		miscState.pendingPipMaintenance = true
		miscState.pendingPipMaintenanceDrawFrame = miscState.pipDrawFrame or 0
	end

	-- Auto-disable LOS view when the watched allyteam is fully dead
	if state.losViewEnabled and state.losViewAllyTeam then
		local allDead = true
		local teams = Spring.GetTeamList(state.losViewAllyTeam)
		if teams then
			for t = 1, #teams do
				local _, _, isDead = Spring.GetTeamInfo(teams[t], false)
				if not isDead then
					allDead = false
					break
				end
			end
		else
			allDead = true
		end
		if allDead then
			state.losViewEnabled = false
			state.losViewAllyTeam = nil
			if cameraState.mySpecState then
				for k in pairs(ghostBuildings) do
					ghostBuildings[k] = nil
				end
			end
			pipR2T.losNeedsUpdate = true
			pipR2T.frameNeedsUpdate = true
			pipR2T.unitsNeedsUpdate = true
			pipR2T.contentNeedsUpdate = true
		end
	end

	-- In minimap mode, check if rotation changed and recalculate dimensions if needed
	if isMinimapMode then
		local currentRotation = Spring.GetMiniMapRotation and Spring.GetMiniMapRotation() or 0

		-- Only care about rotation category changes (0°/180° vs 90°/270°)
		local function getRotationCategory(rot)
			local rotDeg = math.abs(rot * 180 / math.pi) % 360
			if (rotDeg > 80 and rotDeg < 100) or (rotDeg > 260 and rotDeg < 280) then
				return 1 -- 90° or 270°
			else
				return 0 -- 0° or 180°
			end
		end

		local currentCategory = getRotationCategory(currentRotation)
		local lastCategory = getRotationCategory(render.lastMinimapRotation or 0)

		if currentCategory ~= lastCategory then
			-- Rotation category changed, recalculate dimensions preserving relative zoom
			render.lastMinimapRotation = currentRotation
			local oldMin = minimapModeMinZoom or cameraState.zoom
			-- Calculate zoom ratio relative to old fitZoom (1.0 = fully zoomed out)
			local zoomRatio = cameraState.zoom / oldMin
			local targetZoomRatio = cameraState.targetZoom / oldMin
			miscState.minimapCameraRestored = true
			widget:ViewResize() -- Recalculates dimensions and minimapModeMinZoom
			-- Apply same ratio to new fitZoom so relative zoom is preserved
			local newMin = minimapModeMinZoom or oldMin
			cameraState.zoom = math.max(newMin * zoomRatio, newMin)
			cameraState.targetZoom = math.max(newMin * targetZoomRatio, newMin)
			cameraState.wcx = cameraState.targetWcx
			cameraState.wcz = cameraState.targetWcz
		else
			-- Just update the stored rotation for rendering
			render.minimapRotation = currentRotation
		end
	else
		-- Non-minimap mode: detect rotation category changes and re-clamp camera
		local currentRotation = Spring.GetMiniMapRotation and Spring.GetMiniMapRotation() or 0
		local function getRotCat(rot)
			local rotDeg = math.abs(rot * 180 / math.pi) % 180
			return (rotDeg > 45 and rotDeg < 135) and 1 or 0
		end
		local curCat = getRotCat(currentRotation)
		local lastCat = getRotCat(render.lastMinimapRotation or 0)
		render.minimapRotation = currentRotation
		if curCat ~= lastCat then
			render.lastMinimapRotation = currentRotation
			-- Recalculate dynamic min zoom (rotation-aware: axis pairing swaps at 90°/270°)
			local pipWidth, pipHeight = GetEffectivePipDimensions()
			local rawW = render.dim.r - render.dim.l
			local rawH = render.dim.t - render.dim.b
			local newMinZoom = CalculatePipModeMinZoom(rawW, rawH)
			pipModeMinZoom = newMinZoom
			-- Clamp zoom to new min if needed
			if cameraState.zoom < pipModeMinZoom then
				cameraState.zoom = pipModeMinZoom
				cameraState.targetZoom = pipModeMinZoom
			end
			if cameraState.targetZoom < pipModeMinZoom then
				cameraState.targetZoom = pipModeMinZoom
			end
			-- Re-clamp camera position with new effective dimensions
			local visibleWorldWidth = pipWidth / cameraState.zoom
			local visibleWorldHeight = pipHeight / cameraState.zoom
			cameraState.wcx =
				ClampCameraAxis(cameraState.wcx, visibleWorldWidth, mapInfo.mapSizeX, config.mapEdgeMargin)
			cameraState.wcz =
				ClampCameraAxis(cameraState.wcz, visibleWorldHeight, mapInfo.mapSizeZ, config.mapEdgeMargin)
			cameraState.targetWcx = cameraState.wcx
			cameraState.targetWcz = cameraState.wcz
			RecalculateWorldCoordinates()
			RecalculateGroundTextureCoordinates()
		end
	end

	-- Sync lava/water level for R2T redraw triggers
	-- (the ground layer's own update rate animates the water and lava)
	if mapInfo.isLava then
		-- Sync dynamic water level from computed tide level
		local lrs = mapInfo.lavaRenderState
		if lrs and lrs.level then
			mapInfo.dynamicWaterLevel = lrs.level
		end
	elseif mapInfo.hasWater then
		-- Non-lava water: poll base water level from game rules
		local lavaLevel = Spring.GetGameRulesParam("lavaLevel")
		if lavaLevel and lavaLevel ~= -99999 then
			if mapInfo.dynamicWaterLevel ~= lavaLevel then
				local oldLevel = mapInfo.dynamicWaterLevel
				mapInfo.dynamicWaterLevel = lavaLevel
				if not oldLevel or math.abs(lavaLevel - oldLevel) > 0.5 then
					pipR2T.contentNeedsUpdate = true
				end
			end
		end
	end

	-- In minimap mode, ensure the old minimap widget stays disabled
	-- (it may load after us due to widget layer ordering)
	if isMinimapMode and not miscState.minimapWidgetDisabled then
		local minimapWidget = widgetHandler:FindWidget("Minimap")
		if minimapWidget then
			widgetHandler:DisableWidget("Minimap")
		end
		-- Also ensure the engine minimap stays minimized
		gl.SlaveMiniMap(true)
		Spring.SendCommands("minimap minimize 1")
		-- Re-register WG['minimap'] API: the standard Minimap widget's Initialize
		-- may have overwritten our registration (it has a higher layer number so
		-- it initializes after us during luaui reload)
		RegisterMinimapWGAPI()
		miscState.minimapWidgetDisabled = true
	end

	-- In minimap mode, honour the user's minimize setting (MinimapMinimize)
	-- Skip while animation is in progress (animation completion handles the state change)
	if isMinimapMode and not miscState.minimapMinimizeAnimating and not uiState.isAnimating then
		local wantMinimized = miscState.minimapMinimizeWanted
		if wantMinimized ~= miscState.minimapMinimized then
			miscState.minimapMinimized = wantMinimized
			-- Deactivate engine minimap fallback if active (transition code re-fires on next DrawScreen)
			if miscState.engineMinimapActive then
				if miscState.baseMinimapIconScale then
					Spring.SendCommands("minimap unitsize " .. miscState.baseMinimapIconScale)
					Spring.SetConfigFloat("MinimapIconScale", miscState.baseMinimapIconScale)
					gl4Icons.iconScaleExpiry = 0 -- invalidate cached read
					miscState.baseMinimapIconScale = nil
				end
				miscState.engineMinimapActive = false
			end
			-- Ensure engine minimap stays minimized and slaved (PIP controls rendering)
			gl.SlaveMiniMap(true)
			Spring.SendCommands("minimap minimize 1")
			-- Update guishader blur: remove when hidden, re-add when shown
			if wantMinimized then
				pools.CancelFormationDrag()
				pipView.RemoveBlur()
			else
				-- Delete stale R2T textures and force full recreation
				if pipR2T.contentTex then
					gl.DeleteTexture(pipR2T.contentTex)
					pipR2T.contentTex = nil
				end
				if pipR2T.unitsTex then
					gl.DeleteTexture(pipR2T.unitsTex)
					pipR2T.unitsTex = nil
				end
				pipView.ReleaseFrame()
				pipR2T.contentNeedsUpdate = true
				pipR2T.unitsNeedsUpdate = true
				pipR2T.frameNeedsUpdate = true
				pipR2T.forceRefreshFrames = 5
				UpdateGuishaderBlur()
			end
		end
	end

	-- Update spectating state and check if it changed
	local oldSpecState = cameraState.mySpecState
	local specState, fullviewState = Spring.GetSpectatingState()
	cameraState.mySpecState = specState

	-- If spec state changed, update LOS texture
	if oldSpecState ~= cameraState.mySpecState then
		pipR2T.losNeedsUpdate = true

		-- Deactivate TV mode when transitioning from spectator to player
		if not cameraState.mySpecState and config.tvModeSpectatorsOnly and miscState.tvEnabled then
			miscState.tvEnabled = false
			if pipTV.camera.savedWcx then
				cameraState.targetWcx = pipTV.camera.savedWcx
				cameraState.targetWcz = pipTV.camera.savedWcz
				cameraState.targetZoom = pipTV.camera.savedZoom
			end
			pipTV.camera.active = false
			if WG.pipTVFocus then
				WG.pipTVFocus[pipNumber] = nil
				if not next(WG.pipTVFocus) then
					WG.pipTVFocus = nil
				end
			end
			pipR2T.frameNeedsUpdate = true
		end
	end

	-- Detect fullview transitions BEFORE the periodic scan, so timer resets
	-- take effect on the same frame (avoids 1-frame delay).
	if miscState.lastFullview ~= nil and miscState.lastFullview and not fullviewState and specState then
		pipR2T.losNeedsUpdate = true
		pipR2T.contentNeedsUpdate = true
		pipR2T.unitsNeedsUpdate = true
	elseif miscState.lastFullview ~= nil and not miscState.lastFullview and fullviewState and specState then
		-- Fullview OFF→ON: do NOT clear ghosts (fullview state can oscillate across frames).
		-- Force immediate rescan so ghosts are populated before a possible quick OFF toggle.
		miscState.specGhostScanTime = 0
		pipR2T.losNeedsUpdate = true
		pipR2T.contentNeedsUpdate = true
		pipR2T.unitsNeedsUpdate = true
	end
	miscState.lastFullview = fullviewState

	-- Update mouse hover state
	local mx, my = spFunc.GetMouseState()
	local wasMouseOver = interactionState.isMouseOverPip
	-- Add nil safety for render.dim values
	if not miscState.handlerHidden and render.dim.l and render.dim.r and render.dim.b and render.dim.t then
		interactionState.isMouseOverPip = (
			mx >= render.dim.l
			and mx <= render.dim.r
			and my >= render.dim.b - miscState.hist.StripH()
			and my <= render.dim.t
			and not uiState.inMinMode
		)
	else
		interactionState.isMouseOverPip = false
	end

	-- Update hovered unit for icon highlighting (throttled for performance with many units)
	-- Only check every 0.1 seconds or when mouse moves significantly
	-- Skip entirely during active zoom for better performance
	local currentTime = os.clock()
	local mouseMoveThreshold = 10 -- pixels
	local hoverCheckInterval = 0.1 -- seconds
	local mouseMovedSignificantly = math.abs(mx - interactionState.lastHoverCheckX) > mouseMoveThreshold
		or math.abs(my - interactionState.lastHoverCheckY) > mouseMoveThreshold
	local shouldCheckHover = (currentTime - interactionState.lastHoverCheckTime) > hoverCheckInterval
		or mouseMovedSignificantly
	local isZooming = interactionState.areIncreasingZoom or interactionState.areDecreasingZoom

	if miscState.hist.mode then
		-- The units there now are not those of the picture
		drawData.hoveredUnitID = nil
	elseif interactionState.isMouseOverPip and shouldCheckHover and not isZooming then
		interactionState.lastHoverCheckTime = currentTime
		interactionState.lastHoverCheckX = mx
		interactionState.lastHoverCheckY = my

		local _, cmdID = Spring.GetActiveCommand()
		-- With no command to give, no unit is highlighted
		local wx, wz, unitID
		if cmdID or spFunc.GetSelectedUnitsCount() > 0 then
			wx, wz = PipToWorldCoords(mx, my)
			unitID = GetUnitAtPoint(wx, wz)
		end

		-- Only highlight units when there's an active command that can target units
		if cmdID and cmdID > 0 then -- Positive cmdID means it's a command (not a build command)
			-- Don't highlight units for PATROL and FIGHT (they target ground)
			if cmdID == CMD.PATROL or cmdID == CMD.FIGHT then
				drawData.hoveredUnitID = nil
			-- Validate if this unit is a valid target for the command
			elseif unitID then
				local isValidTarget = true
				local isAlly = Spring.IsUnitAllied(unitID)

				-- Commands that can only target enemy units
				if
					cmdID == CMD.ATTACK
					or cmdID == CMD.MANUALFIRE
					or cmdID == GameCMD.UNIT_SET_TARGET
					or cmdID == GameCMD.UNIT_SET_TARGET_NO_GROUND
					or cmdID == CMD.CAPTURE
				then
					isValidTarget = not isAlly
				-- Commands that can only target allied units
				elseif cmdID == CMD.GUARD or cmdID == CMD.REPAIR or cmdID == CMD.LOAD_UNITS then
					isValidTarget = isAlly
					-- Commands that work on both allies and enemies are fine (RECLAIM, RESURRECT, RESTORE, etc.)
				end

				drawData.hoveredUnitID = isValidTarget and unitID or nil
			else
				drawData.hoveredUnitID = nil
			end
		-- No active command - check if we should highlight for transport loading or attack
		elseif unitID then
			local defaultCmd = pools.ResolveDefaultCommand(wx, wz, unitID)
			local shouldHighlight = defaultCmd == CMD.LOAD_UNITS or defaultCmd == CMD.LOAD_ONTO

			if defaultCmd == CMD.ATTACK or defaultCmd == GameCMD.UNIT_SET_TARGET then
				-- Check if unit is visible (LOS or radar)
				local checkAllyTeamID = cameraState.myAllyTeamID
				if interactionState.trackingPlayerID and cameraState.mySpecState then
					local _, _, _, teamID = spFunc.GetPlayerInfo(interactionState.trackingPlayerID, false)
					checkAllyTeamID = select(6, spFunc.GetTeamInfo(teamID, false))
				end
				local losState = spFunc.GetUnitLosState(unitID, checkAllyTeamID)
				shouldHighlight = losState and (losState.los or losState.radar)
			end

			drawData.hoveredUnitID = shouldHighlight and unitID or nil
		else
			drawData.hoveredUnitID = nil
		end
	elseif isZooming then
		-- Clear hover during zoom to avoid stale highlights
		drawData.hoveredUnitID = nil
	elseif not interactionState.isMouseOverPip then
		-- Only clear if mouse left the PIP
		drawData.hoveredUnitID = nil
	end
	-- Otherwise keep the last cached hover value to prevent flickering

	-- If hover state changed, update frame buttons
	if wasMouseOver ~= interactionState.isMouseOverPip and config.showButtonsOnHoverOnly then
		pipR2T.frameNeedsUpdate = true
	end

	-- Track selection and tracking state changes for frame updates
	local currentSelectionCount = frameSelCount
	local currentTrackingState = interactionState.areTracking ~= nil
	local currentPlayerTrackingState = interactionState.trackingPlayerID ~= nil
	if not lastSelectionCount then
		lastSelectionCount = 0
	end
	if not lastTrackingState then
		lastTrackingState = false
	end
	if not lastPlayerTrackingState then
		lastPlayerTrackingState = false
	end

	if
		currentSelectionCount ~= lastSelectionCount
		or currentTrackingState ~= lastTrackingState
		or currentPlayerTrackingState ~= lastPlayerTrackingState
	then
		pipR2T.frameNeedsUpdate = true
		lastSelectionCount = currentSelectionCount
		lastTrackingState = currentTrackingState
		lastPlayerTrackingState = currentPlayerTrackingState
	end

	-- Check if selectionbox widget state has changed and update command colors accordingly
	local selectionboxEnabled = widgetHandler:IsWidgetKnown("Selectionbox")
		and (widgetHandler.orderList.Selectionbox and widgetHandler.knownWidgets.Selectionbox.active)
	if selectionboxEnabled ~= drawData.lastSelectionboxEnabled then
		drawData.lastSelectionboxEnabled = selectionboxEnabled
		if selectionboxEnabled then
			-- Selectionbox widget is now enabled, disable engine's default selection box
			Spring.LoadCmdColorsConfig("mouseBoxLineWidth 0")
		else
			-- Selectionbox widget is now disabled, restore engine's default selection box
			Spring.LoadCmdColorsConfig("mouseBoxLineWidth 1.5")
		end
	end

	-- Verify actual mouse button states to prevent stuck button tracking
	-- This handles cases where MouseRelease events don't fire (e.g., button released outside widget)
	local mouseX, mouseY, leftButton, middleButton, rightButton = spFunc.GetMouseState()
	if not leftButton and interactionState.leftMousePressed then
		interactionState.leftMousePressed = false
	end
	if not leftButton and interactionState.pipMinimapDragging then
		interactionState.pipMinimapDragging = false
	end
	if not rightButton and interactionState.rightMousePressed then
		interactionState.rightMousePressed = false
	end
	if not middleButton and interactionState.middleMousePressed then
		interactionState.middleMousePressed = false
	end
	if not leftButton and not middleButton and interactionState.worldCameraDragging then
		interactionState.worldCameraDragging = false
	end

	-- If no buttons are actually pressed but we think we're panning with left+right, stop panning
	if
		interactionState.arePanning
		and not interactionState.panToggleMode
		and not leftButton
		and not rightButton
		and not middleButton
	then
		interactionState.arePanning = false
	end

	if
		miscState.minimizePending
		and not uiState.isAnimating
		and not (leftButton or rightButton or middleButton) -- let a drag finish first
	then
		miscState.minimizePending = false
		if not miscState.hist.mode and not uiState.inMinMode then
			interactionState.arePanning, interactionState.panToggleMode = false, false
			miscState.gameEndMinimized = true
			StartMinimizeAnimation()
		end
	end

	-- Handle minimize/maximize animation
	if uiState.isAnimating then
		-- Guard: ensure animStartDim and animEndDim are properly initialized
		if not AreDimensionsValid(uiState.animStartDim) or not AreDimensionsValid(uiState.animEndDim) then
			RecoverInvalidAnimationState()
		else
			uiState.animationProgress = uiState.animationProgress + (dt / uiState.animationDuration)
			pipR2T.contentNeedsUpdate = true -- Update during animation
			pipR2T.frameNeedsUpdate = true -- Frame also needs update during animation

			-- Safety: if animationProgress becomes NaN (e.g. dt or animationDuration is 0/NaN),
			-- recover immediately so we don't get stuck forever.
			if uiState.animationProgress ~= uiState.animationProgress then -- NaN check
				RecoverInvalidAnimationState()
			elseif uiState.animationProgress >= 1 then
				-- Animation complete
				uiState.animationProgress = 1
				uiState.isAnimating = false
				-- If this was a minimap minimize animation, finalize the minimized state
				if miscState.minimapMinimizeAnimating then
					miscState.minimapMinimizeAnimating = false
					miscState.minimapMinimized = true
					-- Deactivate engine minimap fallback if it was active
					-- (so transition code re-fires correctly on next unminimize)
					if miscState.engineMinimapActive then
						if miscState.baseMinimapIconScale then
							Spring.SendCommands("minimap unitsize " .. miscState.baseMinimapIconScale)
							Spring.SetConfigFloat("MinimapIconScale", miscState.baseMinimapIconScale)
							gl4Icons.iconScaleExpiry = 0 -- invalidate cached read
							miscState.baseMinimapIconScale = nil
						end
						Spring.SendCommands("minimap minimize 1")
						miscState.engineMinimapActive = false
					end
					-- Restore full dimensions so maximize animation can use them
					if uiState.savedDimensions then
						render.dim.l = uiState.savedDimensions.l
						render.dim.r = uiState.savedDimensions.r
						render.dim.b = uiState.savedDimensions.b
						render.dim.t = uiState.savedDimensions.t
					end
					RecalculateWorldCoordinates()
					RecalculateGroundTextureCoordinates()
					UpdateGuishaderBlur()
				else
					render.dim.l = uiState.animEndDim.l
					render.dim.r = uiState.animEndDim.r
					render.dim.b = uiState.animEndDim.b
					render.dim.t = uiState.animEndDim.t
					-- Recalculate min zoom from final dimensions (fixes zoom limit after expanding from minimized)
					if not isMinimapMode then
						local rawW = render.dim.r - render.dim.l
						local rawH = render.dim.t - render.dim.b
						pipModeMinZoom = CalculatePipModeMinZoom(rawW, rawH)
						if cameraState.zoom < pipModeMinZoom then
							cameraState.zoom = pipModeMinZoom
							cameraState.targetZoom = pipModeMinZoom
						end
						if cameraState.targetZoom < pipModeMinZoom then
							cameraState.targetZoom = pipModeMinZoom
						end
					end
					-- Recalculate world coordinates for final dimensions
					RecalculateWorldCoordinates()
					RecalculateGroundTextureCoordinates()
					pipR2T.frameNeedsUpdate = true -- Final update after animation
					-- Update guishader blur after animation completes
					UpdateGuishaderBlur()
				end
			else
				-- Interpolate dimensions with easing (ease-in-out)
				local t = uiState.animationProgress
				local ease = t < 0.5 and 2 * t * t or 1 - math.pow(-2 * t + 2, 2) / 2

				render.dim.l = uiState.animStartDim.l + (uiState.animEndDim.l - uiState.animStartDim.l) * ease
				render.dim.r = uiState.animStartDim.r + (uiState.animEndDim.r - uiState.animStartDim.r) * ease
				render.dim.b = uiState.animStartDim.b + (uiState.animEndDim.b - uiState.animStartDim.b) * ease
				render.dim.t = uiState.animStartDim.t + (uiState.animEndDim.t - uiState.animStartDim.t) * ease

				RecalculateWorldCoordinates()
				RecalculateGroundTextureCoordinates()
				-- Update guishader blur continuously during animation
				UpdateGuishaderBlur()
			end
		end
	end

	-- Activity focus: duration check moved to the re-assertion block below
	-- (unified 3-phase bell curve: zoom-in, hold, zoom-out)

	-- TV mode: detect effective game-over (only one allyteam alive) and trigger zoom-out
	if miscState.tvEnabled and pipTV.director.effectiveGameOver and not miscState.isGameOver then
		-- Trigger the same zoom-out as GameOver but don't wait for the engine callin
		local zoomMin = GetEffectiveZoomMin()
		cameraState.targetZoom = zoomMin
		cameraState.targetWcx = mapInfo.mapSizeX / 2
		cameraState.targetWcz = mapInfo.mapSizeZ / 2
		pipTV.camera.active = false
		miscState.gameOverZoomingOut = true
		miscState.isGameOver = true
		pipR2T.contentNeedsUpdate = true
	end

	-- TV mode: auto-camera controller (drives camera targets each frame)
	-- Pause TV camera when user is manually interacting or hovering, with a resume delay
	-- Stop entirely at game over so the zoom-out animation plays uninterrupted
	-- Skip before game start so pre-game markers don't move the camera
	-- Safety: don't run TV mode for non-spectators when tvModeSpectatorsOnly is set
	if miscState.tvEnabled and config.tvModeSpectatorsOnly and not cameraState.mySpecState then
		miscState.tvEnabled = false
		pipTV.camera.active = false
	end
	if miscState.tvEnabled and pipTV.camera.active and not miscState.isGameOver and gameHasStarted then
		local userInteracting = interactionState.arePanning
			or interactionState.areIncreasingZoom
			or interactionState.areDecreasingZoom
			or interactionState.isMouseOverPip
		if userInteracting then
			-- Record when user last interacted, don't update TV camera
			pipTV.camera.lastUserInteraction = os.clock()
		elseif pipTV.camera.lastUserInteraction and (os.clock() - pipTV.camera.lastUserInteraction) < 0.6 then
			-- Resume delay: wait 0.6s after user stops interacting
		else
			if pipTV.camera.lastUserInteraction then
				pipTV.camera.lastUserInteraction = nil
				cameraState.easedX, cameraState.easedZoom = nil, nil -- The view stood still, ease in again
			end
			pipTV.CameraUpdate(dt)
			-- NOTE: We intentionally do NOT set pipR2T.contentNeedsUpdate = true here.
			-- The oversized texture + UV-drift system handles camera movement smoothly,
			-- re-rendering only when camera drift exceeds the texture margin (~70% consumed).
			-- Forcing contentNeedsUpdate every frame would bypass this optimization and
			-- cause expensive full R2T re-renders at 60fps instead of ~3-5fps.
		end
	end

	-- Keep the targets reachable (the zoom floor can go stale after a PIP resize or rotation change)
	cameraState.targetZoom = math.max(cameraState.targetZoom, GetEffectiveZoomMin())
	if IsAtMinimumZoom(cameraState.targetZoom) then
		cameraState.targetWcx, cameraState.targetWcz = mapInfo.mapSizeX / 2, mapInfo.mapSizeZ / 2
	end

	-- Smooth zoom and camera center interpolation, until less than about a tenth of a pixel is left
	local zoomNeedsUpdate = math.abs(cameraState.zoom / cameraState.targetZoom - 1) > 0.0005
	local centerNeedsUpdate = math.abs(cameraState.wcx - cameraState.targetWcx) * cameraState.zoom > 0.1
		or math.abs(cameraState.wcz - cameraState.targetWcz) * cameraState.zoom > 0.1
	local apiTransitionActive = miscState.apiTransitionEndTime and miscState.apiTransitionEndTime > os.clock()
	if not apiTransitionActive then
		miscState.apiTransitionEndTime = 0
		miscState.apiTransitionCenterSmoothness = nil
		miscState.apiTransitionZoomSmoothness = nil
	end

	-- GameOver zoom-out animation: keep updating content until complete
	if miscState.gameOverZoomingOut then
		if zoomNeedsUpdate or centerNeedsUpdate then
			pipR2T.contentNeedsUpdate = true
		else
			-- Zoom-out animation complete
			miscState.gameOverZoomingOut = false
		end
	end

	-- Two kinds of moves take the gentler easing: a tracked player's camera, which arrives in coarse steps a few
	-- times a second, and zooming out, which brings map edges into view
	local easeSpeed
	if miscState.gameOverZoomingOut then
		easeSpeed = config.gameOverZoomSpeed
	elseif miscState.isSwitchingViews then
		cameraState.zoomOutSpeed = nil
	elseif interactionState.trackingPlayerID then
		easeSpeed = miscState.apiTransitionCenterSmoothness or config.playerTrackingSpeed
		cameraState.zoomOutSpeed = nil
	elseif zoomNeedsUpdate and cameraState.targetZoom > cameraState.zoom then
		cameraState.zoomOutSpeed = nil
	elseif zoomNeedsUpdate or centerNeedsUpdate then
		if zoomNeedsUpdate and not cameraState.zoomOutSpeed then
			cameraState.zoomOutSpeed = miscState.apiTransitionZoomSmoothness or config.zoomSmoothness
		end
		easeSpeed = cameraState.zoomOutSpeed
	else
		cameraState.zoomOutSpeed = nil
	end
	if easeSpeed then
		cameraState.zoomToCursorActive = false
	end

	-- If zoom-to-cursor is active, continuously recalculate target center to keep world position under cursor
	-- Disable this when tracking units - we want to keep the camera centered on tracked units
	if cameraState.zoomToCursorActive and zoomNeedsUpdate and not interactionState.areTracking then
		local screenOffsetX = cameraState.zoomToCursorScreenX - (render.dim.l + render.dim.r) * 0.5
		local screenOffsetY = cameraState.zoomToCursorScreenY - (render.dim.b + render.dim.t) * 0.5

		-- Apply inverse rotation to screen offsets if minimap is rotated
		if render.minimapRotation ~= 0 then
			local cosR = math.cos(-render.minimapRotation)
			local sinR = math.sin(-render.minimapRotation)
			local rotatedX = screenOffsetX * cosR - screenOffsetY * sinR
			local rotatedY = screenOffsetX * sinR + screenOffsetY * cosR
			screenOffsetX = rotatedX
			screenOffsetY = rotatedY
		end

		-- Calculate what center should be to keep the stored world position under the cursor with current target zoom
		cameraState.targetWcx = cameraState.zoomToCursorWorldX - screenOffsetX / cameraState.targetZoom
		cameraState.targetWcz = cameraState.zoomToCursorWorldZ + screenOffsetY / cameraState.targetZoom

		-- Apply same margin-based clamping as panning
		local pipWidth, pipHeight = GetEffectivePipDimensions()
		local visibleWorldWidth = pipWidth / cameraState.targetZoom
		local visibleWorldHeight = pipHeight / cameraState.targetZoom

		-- Clamp with per-axis margins (centers on axis when view exceeds map)
		-- In minimap mode at minimum zoom, force center on map
		if IsAtMinimumZoom(cameraState.targetZoom) then
			cameraState.targetWcx = mapInfo.mapSizeX / 2
			cameraState.targetWcz = mapInfo.mapSizeZ / 2
		else
			cameraState.targetWcx =
				ClampCameraAxis(cameraState.targetWcx, visibleWorldWidth, mapInfo.mapSizeX, config.mapEdgeMargin)
			cameraState.targetWcz =
				ClampCameraAxis(cameraState.targetWcz, visibleWorldHeight, mapInfo.mapSizeZ, config.mapEdgeMargin)
		end

		centerNeedsUpdate = true -- Force center update
	end

	if easeSpeed then
		local goalX, goalZ, goalZoom = cameraState.targetWcx, cameraState.targetWcz, cameraState.targetZoom
		if EaseCameraTo(goalX, goalZ, goalZoom, dt, easeSpeed, easeSpeed, nil, true) then
			RecalculateWorldCoordinates()
			RecalculateGroundTextureCoordinates()
		end
	elseif zoomNeedsUpdate or centerNeedsUpdate then
		if zoomNeedsUpdate then
			local zoomSmooth = miscState.apiTransitionZoomSmoothness or config.zoomSmoothness
			cameraState.zoom = cameraState.zoom
				+ (cameraState.targetZoom - cameraState.zoom) * math.min(dt * zoomSmooth, 1)
			-- Snap to target when close enough to end asymptotic interpolation.
			if math.abs(cameraState.zoom / cameraState.targetZoom - 1) < 0.001 then
				cameraState.zoom = cameraState.targetZoom
			end
			cameraState.zoom = math.max(cameraState.zoom, GetEffectiveZoomMin())
		end

		-- Calculate bounds for CURRENT zoom level
		-- When rotated 90°/270°, swap pip dimensions for world coordinate calculations
		local pipWidth = render.dim.r - render.dim.l
		local pipHeight = render.dim.t - render.dim.b

		-- Check if we're rotated 90° or 270°
		local isRotated90 = false
		if render.minimapRotation then
			local rotDeg = math.abs(render.minimapRotation * 180 / math.pi) % 180
			if rotDeg > 45 and rotDeg < 135 then
				isRotated90 = true
				-- Swap dimensions for world calculations when rotated
				pipWidth, pipHeight = pipHeight, pipWidth
			end
		end

		local currentVisibleWorldWidth = pipWidth / cameraState.zoom
		local currentVisibleWorldHeight = pipHeight / cameraState.zoom
		local currentMarginX = currentVisibleWorldWidth * config.mapEdgeMargin
		local currentMarginZ = currentVisibleWorldHeight * config.mapEdgeMargin

		local currentMinWcx = currentVisibleWorldWidth / 2 - currentMarginX
		local currentMaxWcx = mapInfo.mapSizeX - (currentVisibleWorldWidth / 2 - currentMarginX)
		local currentMinWcz = currentVisibleWorldHeight / 2 - currentMarginZ
		local currentMaxWcz = mapInfo.mapSizeZ - (currentVisibleWorldHeight / 2 - currentMarginZ)

		-- When view exceeds map in an axis, force center (min >= max means view > map + 2*margin)
		local currentForceCenterX = currentMinWcx >= currentMaxWcx
		local currentForceCenterZ = currentMinWcz >= currentMaxWcz
		if currentForceCenterX then
			currentMinWcx = mapInfo.mapSizeX / 2
			currentMaxWcx = mapInfo.mapSizeX / 2
		end
		if currentForceCenterZ then
			currentMinWcz = mapInfo.mapSizeZ / 2
			currentMaxWcz = mapInfo.mapSizeZ / 2
		end

		-- Also calculate bounds for TARGET zoom level to detect if we WILL hit an edge
		local targetVisibleWorldWidth = pipWidth / cameraState.targetZoom
		local targetVisibleWorldHeight = pipHeight / cameraState.targetZoom
		local targetMarginX = targetVisibleWorldWidth * config.mapEdgeMargin
		local targetMarginZ = targetVisibleWorldHeight * config.mapEdgeMargin

		local targetMinWcx = targetVisibleWorldWidth / 2 - targetMarginX
		local targetMaxWcx = mapInfo.mapSizeX - (targetVisibleWorldWidth / 2 - targetMarginX)
		local targetMinWcz = targetVisibleWorldHeight / 2 - targetMarginZ
		local targetMaxWcz = mapInfo.mapSizeZ - (targetVisibleWorldHeight / 2 - targetMarginZ)

		if targetMinWcx >= targetMaxWcx then
			targetMinWcx = mapInfo.mapSizeX / 2
			targetMaxWcx = mapInfo.mapSizeX / 2
		end
		if targetMinWcz >= targetMaxWcz then
			targetMinWcz = mapInfo.mapSizeZ / 2
			targetMaxWcz = mapInfo.mapSizeZ / 2
		end

		-- Detect if at edge: either currently at edge, OR would be pushed by target zoom bounds
		-- This handles both zooming from outside map AND zooming near edges inside map
		local atLeftEdge = currentForceCenterX
			or cameraState.wcx <= currentMinWcx + 1
			or cameraState.wcx <= targetMinWcx + 1
		local atRightEdge = currentForceCenterX
			or cameraState.wcx >= currentMaxWcx - 1
			or cameraState.wcx >= targetMaxWcx - 1
		local atTopEdge = currentForceCenterZ
			or cameraState.wcz <= currentMinWcz + 1
			or cameraState.wcz <= targetMinWcz + 1
		local atBottomEdge = currentForceCenterZ
			or cameraState.wcz >= currentMaxWcz - 1
			or cameraState.wcz >= targetMaxWcz - 1

		if centerNeedsUpdate then
			-- Use different smoothness values depending on context
			local smoothnessToUse = config.centerSmoothness -- Default for zoom-to-cursor and panning
			if apiTransitionActive and miscState.apiTransitionCenterSmoothness then
				smoothnessToUse = miscState.apiTransitionCenterSmoothness
			else
				if miscState.isSwitchingViews then
					smoothnessToUse = config.switchSmoothness -- Fast transition for view switching
				elseif interactionState.areTracking then
					-- When tracking units and also zooming, use zoom smoothness for the center animation
					-- so that both animations stay in sync (otherwise panning lags behind zooming near edges)
					if zoomNeedsUpdate then
						smoothnessToUse = config.zoomSmoothness
					else
						smoothnessToUse = config.trackingSmoothness -- Smoother animation for unit tracking mode
					end
				end
			end

			local centerFactor = math.min(dt * smoothnessToUse, 1)

			-- When zooming near edges, we need to handle two cases:
			-- 1. Already AT the edge (position at current boundary) -> directly track the edge (snap)
			-- 2. Approaching the edge (detected via target bounds) -> smoothly transition toward edge
			-- The edge position itself changes smoothly with zoom, so snapping when AT edge gives smooth motion
			if zoomNeedsUpdate then
				-- Check if we're actually AT the current edge (within 2 world units)
				local atCurrentLeftEdge = cameraState.wcx <= currentMinWcx + 2
				local atCurrentRightEdge = cameraState.wcx >= currentMaxWcx - 2
				local atCurrentTopEdge = cameraState.wcz <= currentMinWcz + 2
				local atCurrentBottomEdge = cameraState.wcz >= currentMaxWcz - 2

				if atLeftEdge then
					if atCurrentLeftEdge then
						-- Already at edge - directly track it (edge position changes with zoom)
						cameraState.wcx = currentMinWcx
					else
						-- Approaching edge - smoothly transition toward it
						local edgeSmooth = config.zoomSmoothness
						local edgeFactor = math.min(dt * edgeSmooth * 0.5, 1)
						cameraState.wcx = cameraState.wcx + (currentMinWcx - cameraState.wcx) * edgeFactor
					end
					cameraState.targetWcx = currentMinWcx
				elseif atRightEdge then
					if atCurrentRightEdge then
						cameraState.wcx = currentMaxWcx
					else
						local edgeSmooth = config.zoomSmoothness
						local edgeFactor = math.min(dt * edgeSmooth * 0.5, 1)
						cameraState.wcx = cameraState.wcx + (currentMaxWcx - cameraState.wcx) * edgeFactor
					end
					cameraState.targetWcx = currentMaxWcx
				else
					cameraState.wcx = cameraState.wcx + (cameraState.targetWcx - cameraState.wcx) * centerFactor
				end

				if atTopEdge then
					if atCurrentTopEdge then
						cameraState.wcz = currentMinWcz
					else
						local edgeSmooth = config.zoomSmoothness
						local edgeFactor = math.min(dt * edgeSmooth * 0.5, 1)
						cameraState.wcz = cameraState.wcz + (currentMinWcz - cameraState.wcz) * edgeFactor
					end
					cameraState.targetWcz = currentMinWcz
				elseif atBottomEdge then
					if atCurrentBottomEdge then
						cameraState.wcz = currentMaxWcz
					else
						local edgeSmooth = config.zoomSmoothness
						local edgeFactor = math.min(dt * edgeSmooth * 0.5, 1)
						cameraState.wcz = cameraState.wcz + (currentMaxWcz - cameraState.wcz) * edgeFactor
					end
					cameraState.targetWcz = currentMaxWcz
				else
					cameraState.wcz = cameraState.wcz + (cameraState.targetWcz - cameraState.wcz) * centerFactor
				end
			else
				-- Not zooming, normal interpolation
				cameraState.wcx = cameraState.wcx + (cameraState.targetWcx - cameraState.wcx) * centerFactor
				cameraState.wcz = cameraState.wcz + (cameraState.targetWcz - cameraState.wcz) * centerFactor
			end
		end

		-- Final clamp based on current zoom
		cameraState.wcx = math.min(math.max(cameraState.wcx, currentMinWcx), currentMaxWcx)
		cameraState.wcz = math.min(math.max(cameraState.wcz, currentMinWcz), currentMaxWcz)

		-- In minimap mode at minimum zoom, force exact center to prevent any drift
		if IsAtMinimumZoom(cameraState.zoom) then
			cameraState.wcx = mapInfo.mapSizeX / 2
			cameraState.wcz = mapInfo.mapSizeZ / 2
			cameraState.targetWcx = cameraState.wcx
			cameraState.targetWcz = cameraState.wcz
		end

		RecalculateWorldCoordinates()
		RecalculateGroundTextureCoordinates()
	else
		-- Zoom and center have reached their targets, disable zoom-to-cursor and switch transition
		cameraState.zoomToCursorActive = false
		miscState.isSwitchingViews = false
	end

	-- Activity focus: bell-curve zoom animation (smoothstep ease-in-out)
	-- 3 phases: zoom-in → hold → zoom-out, driven by elapsed time
	-- Directly drives wcx/wcz/zoom (actual camera values) instead of just targets,
	-- bypassing normal camera smoothing and edge clamping which would double-smooth
	-- or cause axes to desync when one hits a map edge before the other.
	if miscState.activityFocusActive and miscState.activityFocusTargetX then
		if interactionState.arePanning or interactionState.areIncreasingZoom or interactionState.areDecreasingZoom then
			-- User is interacting — cancel focus and don't restore saved camera
			miscState.activityFocusActive = false
		else
			local elapsed = os.clock() - miscState.activityFocusTime
			local zoomInTime = config.activityFocusZoomInTime
			local zoomOutTime = config.activityFocusZoomOutTime
			local holdTime = config.activityFocusDuration
			local totalTime = zoomInTime + holdTime + zoomOutTime
			local focusZoom = math.max(config.activityFocusZoom, GetEffectiveZoomMin())
			local savedZoom = miscState.activityFocusSavedZoom or cameraState.zoom
			local savedWcx = miscState.activityFocusSavedWcx or cameraState.wcx
			local savedWcz = miscState.activityFocusSavedWcz or cameraState.wcz

			local newWcx, newWcz, newZoom
			if elapsed >= totalTime then
				-- Animation complete — restore saved camera and deactivate
				newWcx = savedWcx
				newWcz = savedWcz
				newZoom = savedZoom
				miscState.activityFocusActive = false
			elseif elapsed < zoomInTime then
				-- Phase 1: Zoom in (double smootherstep: very pronounced ease-in-out)
				local t = elapsed / zoomInTime
				local s = t * t * t * (t * (t * 6 - 15) + 10)
				local ease = s * s * s * (s * (s * 6 - 15) + 10)
				newWcx = savedWcx + (miscState.activityFocusTargetX - savedWcx) * ease
				newWcz = savedWcz + (miscState.activityFocusTargetZ - savedWcz) * ease
				newZoom = savedZoom + (focusZoom - savedZoom) * ease
			elseif elapsed < zoomInTime + holdTime then
				-- Phase 2: Hold at focus position and zoom
				newWcx = miscState.activityFocusTargetX
				newWcz = miscState.activityFocusTargetZ
				newZoom = focusZoom
			else
				-- Phase 3: Zoom out (double smootherstep: very pronounced ease-in-out)
				local t = (elapsed - zoomInTime - holdTime) / zoomOutTime
				local s = t * t * t * (t * (t * 6 - 15) + 10)
				local ease = s * s * s * (s * (s * 6 - 15) + 10)
				newWcx = miscState.activityFocusTargetX + (savedWcx - miscState.activityFocusTargetX) * ease
				newWcz = miscState.activityFocusTargetZ + (savedWcz - miscState.activityFocusTargetZ) * ease
				newZoom = focusZoom + (savedZoom - focusZoom) * ease
			end

			if newZoom then
				-- Enforce zoom floor
				local zoomMin = GetEffectiveZoomMin()
				if newZoom < zoomMin then
					newZoom = zoomMin
				end

				-- Gentle position clamp at the interpolated zoom level to prevent showing void.
				-- Use the interpolated zoom (not current) so both axes hit bounds simultaneously.
				local pipW, pipH = GetEffectivePipDimensions()
				local visW = pipW / newZoom
				local visH = pipH / newZoom
				local halfW = visW / 2
				local halfH = visH / 2
				local minX = halfW
				local maxX = mapInfo.mapSizeX - halfW
				local minZ = halfH
				local maxZ = mapInfo.mapSizeZ - halfH
				if minX >= maxX then
					newWcx = mapInfo.mapSizeX / 2
				else
					if newWcx < minX then
						newWcx = minX
					end
					if newWcx > maxX then
						newWcx = maxX
					end
				end
				if minZ >= maxZ then
					newWcz = mapInfo.mapSizeZ / 2
				else
					if newWcz < minZ then
						newWcz = minZ
					end
					if newWcz > maxZ then
						newWcz = maxZ
					end
				end

				-- Directly drive actual camera values (bypass normal smoothing)
				cameraState.wcx = newWcx
				cameraState.wcz = newWcz
				cameraState.zoom = newZoom
				-- Sync targets to prevent the normal camera update from fighting next frame
				cameraState.targetWcx = newWcx
				cameraState.targetWcz = newWcz
				cameraState.targetZoom = newZoom

				RecalculateWorldCoordinates()
				RecalculateGroundTextureCoordinates()
			end
		end
	end

	if interactionState.areIncreasingZoom then
		cameraState.targetZoom = math.min(cameraState.targetZoom * config.zoomRate ^ dt, GetEffectiveZoomMax())

		-- Clamp BOTH current and target camera positions to respect margin
		-- Use current zoom for current position, target zoom for target position
		local pipWidth = render.dim.r - render.dim.l
		local pipHeight = render.dim.t - render.dim.b

		-- Swap dimensions when rotated 90°/270°
		if render.minimapRotation then
			local rotDeg = math.abs(render.minimapRotation * 180 / math.pi) % 180
			if rotDeg > 45 and rotDeg < 135 then
				pipWidth, pipHeight = pipHeight, pipWidth
			end
		end

		-- Clamp current animated position
		local currentVisibleWorldWidth = pipWidth / cameraState.zoom
		local currentVisibleWorldHeight = pipHeight / cameraState.zoom

		cameraState.wcx =
			ClampCameraAxis(cameraState.wcx, currentVisibleWorldWidth, mapInfo.mapSizeX, config.mapEdgeMargin)
		cameraState.wcz =
			ClampCameraAxis(cameraState.wcz, currentVisibleWorldHeight, mapInfo.mapSizeZ, config.mapEdgeMargin)

		-- Clamp target position
		local targetVisibleWorldWidth = pipWidth / cameraState.targetZoom
		local targetVisibleWorldHeight = pipHeight / cameraState.targetZoom

		cameraState.targetWcx =
			ClampCameraAxis(cameraState.targetWcx, targetVisibleWorldWidth, mapInfo.mapSizeX, config.mapEdgeMargin)
		cameraState.targetWcz =
			ClampCameraAxis(cameraState.targetWcz, targetVisibleWorldHeight, mapInfo.mapSizeZ, config.mapEdgeMargin)

		-- Don't recalculate here - will be done below in the main zoom/center update block
	elseif interactionState.areDecreasingZoom then
		cameraState.targetZoom = math.max(cameraState.targetZoom / config.zoomRate ^ dt, GetEffectiveZoomMin())

		-- Clamp BOTH current and target camera positions to respect margin
		-- Use current zoom for current position, target zoom for target position
		local pipWidth = render.dim.r - render.dim.l
		local pipHeight = render.dim.t - render.dim.b

		-- Swap dimensions when rotated 90°/270°
		if render.minimapRotation then
			local rotDeg = math.abs(render.minimapRotation * 180 / math.pi) % 180
			if rotDeg > 45 and rotDeg < 135 then
				pipWidth, pipHeight = pipHeight, pipWidth
			end
		end

		-- Clamp current animated position
		local currentVisibleWorldWidth = pipWidth / cameraState.zoom
		local currentVisibleWorldHeight = pipHeight / cameraState.zoom

		cameraState.wcx =
			ClampCameraAxis(cameraState.wcx, currentVisibleWorldWidth, mapInfo.mapSizeX, config.mapEdgeMargin)
		cameraState.wcz =
			ClampCameraAxis(cameraState.wcz, currentVisibleWorldHeight, mapInfo.mapSizeZ, config.mapEdgeMargin)

		-- Clamp target position
		local targetVisibleWorldWidth = pipWidth / cameraState.targetZoom
		local targetVisibleWorldHeight = pipHeight / cameraState.targetZoom

		cameraState.targetWcx =
			ClampCameraAxis(cameraState.targetWcx, targetVisibleWorldWidth, mapInfo.mapSizeX, config.mapEdgeMargin)
		cameraState.targetWcz =
			ClampCameraAxis(cameraState.targetWcz, targetVisibleWorldHeight, mapInfo.mapSizeZ, config.mapEdgeMargin)

		-- Don't recalculate here - will be done below in the main zoom/center update block
	end

	if not gameHasStarted and not isMinimapMode then
		-- Only auto-focus on start position if not spectating or not tracking another player
		-- Don't do this in minimap mode - the minimap should show the full map
		local isSpec = Spring.GetSpectatingState()
		if not isSpec and not interactionState.trackingPlayerID then
			local newX, _, newZ = Spring.GetTeamStartPosition(Spring.GetLocalTeamID())
			if newX ~= miscState.startX then
				miscState.startX, miscState.startZ = newX, newZ
				-- Apply map margin limits to start position
				local pipWidth, pipHeight = GetEffectivePipDimensions()
				local visibleWorldWidth = pipWidth / cameraState.zoom
				local visibleWorldHeight = pipHeight / cameraState.zoom
				cameraState.wcx = ClampCameraAxis(newX, visibleWorldWidth, mapInfo.mapSizeX, config.mapEdgeMargin)
				cameraState.wcz = ClampCameraAxis(newZ, visibleWorldHeight, mapInfo.mapSizeZ, config.mapEdgeMargin)
				cameraState.targetWcx, cameraState.targetWcz = cameraState.wcx, cameraState.wcz -- Set targets instantly for start position
				RecalculateWorldCoordinates()
				RecalculateGroundTextureCoordinates()
			end
		end
	end

	-- Update player camera tracking (but not during view switching)
	if interactionState.trackingPlayerID and not miscState.isSwitchingViews then
		UpdatePlayerTracking()
	end

	-- Check for modifier key changes during box selection
	if interactionState.areBoxSelecting then
		local alt, ctrl, meta, shift = Spring.GetModKeyState()
		local modifiersChanged = alt ~= interactionState.lastModifierState[1]
			or ctrl ~= interactionState.lastModifierState[2]
			or meta ~= interactionState.lastModifierState[3]
			or shift ~= interactionState.lastModifierState[4]

		-- Also check for units moving in/out of selection box (throttled to ~15fps for continuous updates)
		local currentTime = os.clock()
		local shouldUpdate = modifiersChanged or (currentTime - interactionState.lastBoxSelectUpdate) > 0.067

		if shouldUpdate then
			if modifiersChanged then
				interactionState.lastModifierState = { alt, ctrl, meta, shift }
				-- Update deselection mode based on Ctrl state
				interactionState.areBoxDeselecting = ctrl
			end

			-- Update selection (bypass throttle if modifiers changed, otherwise use throttle)
			interactionState.lastBoxSelectUpdate = currentTime
			local unitsInBox = GetUnitsInBox(
				interactionState.boxSelectStartX,
				interactionState.boxSelectStartY,
				interactionState.boxSelectEndX,
				interactionState.boxSelectEndY
			)

			-- Always use SmartSelect_SelectUnits if available - it handles all modifier logic
			if WG.SmartSelect_SelectUnits then
				WG.SmartSelect_SelectUnits(unitsInBox)
			else
				-- Fallback to engine default if smart select is disabled
				Spring.SelectUnitArray(unitsInBox, shift) -- shift = append mode
			end
		end
	end
end

function widget:GameFrame(n)
	miscState.hist.frame = n
	local store = miscState.hist.Feeds()
	if store then
		store:GameFrame(n)
	end
end

function widget:GameStart()
	gameHasStarted = true

	-- Automatically maximize for players (only for the first PIP instance)
	if pipNumber == 1 and config.autoMaximizeOnGameStart and not cameraState.mySpecState and uiState.inMinMode then
		StartMaximizeAnimation()
	end

	-- Automatically track the commander at game start (not for spectators or minimap mode)
	local spec = Spring.GetSpectatingState()
	if not spec and not isMinimapMode then
		local commanderID = FindMyCommander()
		if commanderID then
			interactionState.areTracking = { commanderID } -- Store as table/array
		end
	end

	-- On lava/water maps, read the lava level now that the gadget has initialized
	-- (may not have been available during widget module-level init)
	if mapInfo.isLava or mapInfo.hasWater then
		local lavaLevel = Spring.GetGameRulesParam("lavaLevel")
		if lavaLevel and lavaLevel ~= -99999 then
			if mapInfo.dynamicWaterLevel ~= lavaLevel then
				mapInfo.dynamicWaterLevel = lavaLevel
				pipR2T.contentNeedsUpdate = true
			end
		end
	end
end

function widget:UnitSeismicPing(x, y, z, strength, allyTeam, unitID, unitDefID)
	if uiState.inMinMode then
		return
	end

	local myAllyTeam = Spring.GetLocalAllyTeamID()
	local spec, fullview = Spring.GetSpectatingState()
	local unitAllyTeam = unitID and Spring.GetUnitAllyTeam(unitID)

	if (spec or allyTeam == myAllyTeam) and ((not unitAllyTeam) or unitAllyTeam ~= allyTeam) then
		if spec and not fullview then
			if allyTeam ~= myAllyTeam then
				return
			end
		end

		-- Calculate ping radius based on strength (strength is typically 1-10)
		-- Use larger base radius for visibility
		local maxRadius = 100 + math.min(strength, 20) * 15

		-- Add to seismic pings cache
		table.insert(cache.seismicPings, {
			x = x,
			z = z,
			strength = strength,
			maxRadius = maxRadius,
			startTime = gameTime,
			allyTeam = allyTeam,
		})

		-- Limit max seismic pings to prevent memory issues (drop oldest)
		local pingCount = #cache.seismicPings
		if pingCount > 50 then
			cache.seismicPings[1] = cache.seismicPings[pingCount]
			cache.seismicPings[pingCount] = nil
		end
	end
end

-- Called by unit_crashing_aircraft gadget when an aircraft starts crashing
function widget:CrashingAircraft(unitID, unitDefID, teamID)
	miscState.crashingUnits[unitID] = true
	selfDUnits[unitID] = nil
end

function widget:UnitDestroyed(unitID, unitDefID, unitTeam)
	local histStore = miscState.hist.Feeds()
	if histStore then
		local hx, _, hz = spFunc.GetUnitBasePosition(unitID)
		histStore:OnUnitDestroyed(unitID, unitDefID, unitTeam, hx, hz, Spring.GetGameFrame())
	end
	if unitTeam == Spring.GetMyTeamID() and (cache.unitCost[unitDefID] or 0) >= config.historyDeathReplayMinCost then
		local dx, _, dz = spFunc.GetUnitBasePosition(unitID)
		if dx then
			miscState.hist.lastDeath = { frame = Spring.GetGameFrame(), x = dx, z = dz }
		end
	end

	-- Note: We intentionally do NOT clear crashingUnits here because DrawScreen may run
	-- after this callback in the same frame, and we need the entry to still exist so
	-- the crashing unit icon doesn't flash for one frame when it dies.
	-- The entry will remain in crashingUnits but this is harmless - it's just a boolean.

	-- TV mode: unit death event — weight based on unit cost
	if miscState.tvEnabled and unitDefID then
		local cost = cache.unitCost[unitDefID] or 100
		local weight = math.min(5, cost / 200)
		if weight > 0.2 then
			local x, _, z = spFunc.GetUnitBasePosition(unitID)
			if x then
				pipTV.AddEvent(x, z, weight, "death")
			end
		end
	end

	-- Stamp with the death frame instead of clearing immediately.
	-- The unit may still appear in GetUnitsInRectangle during the same frame's DrawScreen,
	-- so we keep it suppressed. The keysort will clear entries older than 1 frame,
	-- freeing the ID for reuse by newly created units.
	miscState.crashingUnits[unitID] = Spring.GetGameFrame()

	-- Clear GL4 caches for this unit
	gl4Icons.unitDefCache[unitID] = nil
	gl4Icons.unitTeamCache[unitID] = nil
	gl4Icons.isFastMobile[unitID] = nil

	-- Clear damage flash and self-destruct tracking
	damageFlash[unitID] = nil
	selfDUnits[unitID] = nil
	commandFX.newUnits[unitID] = nil
	commandFX.lastTarget[unitID] = nil

	-- Clear ghost building: only remove if we have LOS on the position (or no LOS filtering active)
	-- For spectators with LOS view, the ghost should persist if the position is in FoW
	-- (the viewed allyteam doesn't know the building was destroyed yet)
	if ghostBuildings[unitID] then
		local ghost = ghostBuildings[unitID]
		if state.losViewEnabled and state.losViewAllyTeam then
			local gy = Spring.GetGroundHeight(ghost.x, ghost.z)
			if Spring.IsPosInLos(ghost.x, gy, ghost.z, state.losViewAllyTeam) then
				ghostBuildings[unitID] = nil -- destroyed in LOS, remove ghost
			end
			-- else: destroyed in FoW, ghost persists until LOS reaches the position
		else
			ghostBuildings[unitID] = nil
		end
	end
	ownBuildingPosX[unitID] = nil
	ownBuildingPosZ[unitID] = nil
	miscState.transportedUnits[unitID] = nil
end

function widget:UnitGiven(unitID, unitDefID, newTeamID, oldTeamID)
	local histStore = miscState.hist.Feeds()
	if histStore then
		histStore:OnUnitTeamChanged(unitID, newTeamID)
	end

	-- Clear GL4 cache so it picks up the new team color
	gl4Icons.unitTeamCache[unitID] = nil
	-- Invalidate VBO block caches — they bake team color into instance data,
	-- so a team transfer requires a full rebuild to show the correct color.
	gl4Icons._bldgBlockFrame = 0
	gl4Icons._bldgVboValid = false
	gl4Icons._slowVboValid = false
	gl4Icons._mobileBlock = nil
	-- Force re-classification in keysort (new team may change colors/LOS)
	ownBuildingPosX[unitID] = nil
	ownBuildingPosZ[unitID] = nil
	-- Update ghost building team color if this building was ghosted
	if ghostBuildings[unitID] then
		ghostBuildings[unitID].teamID = newTeamID
	end
end

function widget:UnitTaken(unitID, unitDefID, oldTeamID, newTeamID)
	local histStore = miscState.hist.Feeds()
	if histStore then
		histStore:OnUnitTeamChanged(unitID, newTeamID)
	end

	-- Same cache invalidation as UnitGiven (covers the old-team side of the transfer)
	gl4Icons.unitTeamCache[unitID] = nil
	gl4Icons._bldgBlockFrame = 0
	gl4Icons._bldgVboValid = false
	gl4Icons._slowVboValid = false
	gl4Icons._mobileBlock = nil
	ownBuildingPosX[unitID] = nil
	ownBuildingPosZ[unitID] = nil
	if ghostBuildings[unitID] then
		ghostBuildings[unitID].teamID = newTeamID
	end
end

function widget:UnitCreated(unitID, unitDefID, unitTeam)
	if Spring.GetUnitIsBeingBuilt(unitID) then
		miscState.unfinishedUnits[unitID] = unitDefID
	end
end

-- Handle buildings being picked up by transports — invalidate cached position
function widget:UnitLoaded(unitID, unitDefID, unitTeam, transportID, transportTeam)
	ownBuildingPosX[unitID] = nil
	ownBuildingPosZ[unitID] = nil
	-- Pseudo-buildings (nano turrets etc.) become mobile while transported
	if cache.isPseudoBuilding[unitDefID] then
		miscState.transportedUnits[unitID] = true
	end
end

-- Handle buildings being dropped by transports — update cached position and ghost
function widget:UnitUnloaded(unitID, unitDefID, unitTeam, transportID, transportTeam)
	-- Pseudo-buildings revert to building VBO when dropped
	if cache.isPseudoBuilding[unitDefID] then
		miscState.transportedUnits[unitID] = nil
	end
	local x, _, z = spFunc.GetUnitBasePosition(unitID)
	if x and (cache.isBuilding[unitDefID] or cache.isPseudoBuilding[unitDefID]) then
		if cache.cantBeTransported[unitDefID] then
			ownBuildingPosX[unitID] = x
			ownBuildingPosZ[unitID] = z
		end
		-- Update ghost position if this was a tracked enemy building
		if ghostBuildings[unitID] then
			ghostBuildings[unitID].x = x
			ghostBuildings[unitID].z = z
		end
	end
end

-- Track enemy building positions for ghost rendering on PIP
-- Self-destruct tracking + Command FX
function widget:UnitCommand(unitID, unitDefID, unitTeam, cmdID, cmdParams, cmdOpts, cmdTag)
	miscState.hist.LogCommand(unitID, unitTeam, cmdID, cmdParams, cmdOpts)
	local route = cmdQueueCache.waypoints[unitID]
	if route then
		route.stale = true
		queuedBuildCache.ordered = true
		miscState.pausedChange = true
	end
	-- Self-destruct tracking (event-driven, avoids per-frame GetUnitSelfDTime calls)
	if cmdID == CMD.SELFD then
		-- SELFD toggles: if already counting down, this cancels it; otherwise starts it
		local selfDTime = spFunc.GetUnitSelfDTime(unitID)
		if selfDTime and selfDTime > 0 then
			selfDUnits[unitID] = nil -- was counting down, this command cancels it
		else
			selfDUnits[unitID] = true -- start countdown
		end
	elseif cmdID == CMD.STOP then
		-- Stop cancels self-destruct
		selfDUnits[unitID] = nil

		-- Nowhere to go: hide the route even if its refresh has to wait
		if route then
			route.n = 0
		end

		-- Stop also invalidates this unit's pending command-path effects.
		commandFX.lastTarget[unitID] = nil
		local writeIdx = 0
		for i = 1, commandFX.count do
			local fx = commandFX.list[i]
			if fx.unitID ~= unitID then
				writeIdx = writeIdx + 1
				if writeIdx ~= i then
					commandFX.list[writeIdx] = fx
				end
			end
		end
		for i = writeIdx + 1, commandFX.count do
			commandFX.list[i] = nil
		end
		commandFX.count = writeIdx
	end

	if not config.drawCommandFX then
		return
	end
	if uiState.inMinMode then
		return
	end

	-- Only show commands for the ally team we're "viewing as"
	local unitAllyTeam = teamAllyTeamCache[unitTeam]
	if not unitAllyTeam then
		unitAllyTeam = spFunc.GetTeamAllyTeamID(unitTeam)
		teamAllyTeamCache[unitTeam] = unitAllyTeam
	end
	if cameraState.mySpecState then
		-- Spectator: determine which ally team is relevant
		local viewAllyTeam = nil -- nil = show all (fullview spectator, no tracking)
		if interactionState.trackingPlayerID then
			local _, _, _, playerTeamID = spFunc.GetPlayerInfo(interactionState.trackingPlayerID, false)
			if playerTeamID then
				viewAllyTeam = teamAllyTeamCache[playerTeamID] or Spring.GetTeamAllyTeamID(playerTeamID)
			end
		elseif state.losViewEnabled and state.losViewAllyTeam then
			viewAllyTeam = state.losViewAllyTeam
		else
			local _, fullview = Spring.GetSpectatingState()
			if not fullview then
				viewAllyTeam = Spring.GetLocalAllyTeamID()
			end
		end
		if viewAllyTeam and unitAllyTeam ~= viewAllyTeam then
			return
		end
	else
		local myAllyTeam = Spring.GetLocalAllyTeamID()
		if unitAllyTeam ~= myAllyTeam then
			return
		end
	end

	-- Skip gaia / critter units
	if unitTeam == gaiaTeamID then
		return
	end

	-- Skip commands to newly finished units (rally point / initial orders)
	if config.commandFXIgnoreNewUnits then
		local finishTime = commandFX.newUnits[unitID]
		if finishTime then
			if (wallClockTime - finishTime) < 0.3 then
				return
			else
				commandFX.newUnits[unitID] = nil
			end
		end
	end

	-- Get command color (skip unknown commands)
	local color = cmdColors[cmdID]
	if not color and cmdID < 0 then
		color = cmdColors.unknown -- build commands
	end
	if not color then
		return
	end

	-- Resolve target position from command params
	local targetX, targetZ
	local nParams = cmdParams and #cmdParams or 0
	if nParams >= 3 then
		-- Position-based command: params = {x, y, z, ...}
		targetX, targetZ = cmdParams[1], cmdParams[3]
	elseif nParams == 1 then
		-- Unit or feature target
		local targetID = cmdParams[1]
		if targetID >= (Game.maxUnits or 32000) then
			local fx, _, fz = spFunc.GetFeaturePosition(targetID - (Game.maxUnits or 32000))
			if fx then
				targetX, targetZ = fx, fz
			end
		else
			local ux, _, uz = spFunc.GetUnitPosition(targetID)
			if ux then
				targetX, targetZ = ux, uz
			end
		end
	end
	if not targetX then
		return
	end

	-- Get start position: chain from previous command target if recent, else use unit position
	local startX, startZ
	local lastTarget = commandFX.lastTarget[unitID]
	if lastTarget and (wallClockTime - lastTarget.time) < 0.15 then
		-- Recent command in queue — chain from its target
		startX, startZ = lastTarget.x, lastTarget.z
	else
		-- First command or stale — start from unit position
		local ux, _, uz = spFunc.GetUnitPosition(unitID)
		if not ux then
			return
		end
		startX, startZ = ux, uz
	end

	-- Update last target for this unit (for chaining subsequent commands)
	if lastTarget then
		lastTarget.x, lastTarget.z, lastTarget.time = targetX, targetZ, wallClockTime
	else
		commandFX.lastTarget[unitID] = { x = targetX, z = targetZ, time = wallClockTime }
	end

	-- Don't add if start and target are at same spot
	if math.abs(startX - targetX) < 1 and math.abs(startZ - targetZ) < 1 then
		return
	end

	-- Add to FX list (cap at max entries)
	if commandFX.count < commandFX.MAX then
		commandFX.count = commandFX.count + 1
		commandFX.list[commandFX.count] = {
			unitID = unitID,
			unitX = startX,
			unitZ = startZ,
			targetX = targetX,
			targetZ = targetZ,
			cmdID = cmdID,
			time = wallClockTime,
			color = color,
			unitTeam = unitTeam,
		}
	end
end

-- Track newly finished units to suppress their initial rally point command FX
function widget:FeatureCreated(featureID, allyTeam)
	miscState.hist.LogFeature(true, featureID)
end

function widget:FeatureDestroyed(featureID, allyTeam)
	miscState.hist.LogFeature(false, featureID)
end

function widget:UnitFinished(unitID, unitDefID, unitTeam)
	if config.drawCommandFX and config.commandFXIgnoreNewUnits then
		commandFX.newUnits[unitID] = wallClockTime
	end

	-- Record newly completed enemy buildings as ghosts for spectators
	-- Catches buildings built outside the PIP viewport while fullview is ON
	-- Only ghost buildings the viewed allyteam has actually seen (PREVLOS or INLOS)
	if cameraState.mySpecState and cache.isBuilding[unitDefID] then
		local myAllyTeam = Spring.GetLocalAllyTeamID()
		local uAllyTeam = Spring.GetTeamAllyTeamID(unitTeam)
		if uAllyTeam ~= myAllyTeam then
			local losBits = Spring.GetUnitLosState(unitID, myAllyTeam, true)
			if losBits and (losBits % 2 >= 1 or losBits % 8 >= 4) then
				local x, _, z = Spring.GetUnitBasePosition(unitID)
				if x then
					ghostBuildings[unitID] = { defID = unitDefID, x = x, z = z, teamID = unitTeam }
				end
			end
		end
	end

	-- TV mode: big unit finished event
	if miscState.tvEnabled and unitDefID then
		local cost = cache.unitCost[unitDefID] or 0
		if cost >= config.tvUnitFinishedCostThreshold then
			local weight = math.min(4, cost / 500)
			local x, _, z = spFunc.GetUnitBasePosition(unitID)
			if x then
				pipTV.AddEvent(x, z, weight, "finished")
			end
		end
	end
end

-- UnitEnteredLos is only called for non-allied units entering the local player's LOS
-- We record the building's position so we can draw its icon when it leaves LOS
function widget:UnitDamaged(unitID, unitDefID, unitTeam, damage, paralyzer)
	miscState.hist.LogDamage(unitID, unitDefID, damage, paralyzer)
	if uiState.inMinMode then
		return
	end -- Skip damage flash + TV events when not visible
	if damage <= 0 then
		return
	end
	if paralyzer then
		damage = damage * 0.1
	end -- paralyzer visually counts for 1/10th
	local maxHP = cache.unitMaxHealth[unitDefID] or 1
	local intensity = math.min(1.0, damage / maxHP * 3) -- scale up so small hits are visible too
	local existing = damageFlash[unitID]
	if existing and (gameTime - existing.time) < DAMAGE_FLASH_DURATION then
		-- Accumulate: boost intensity if already flashing
		existing.intensity = math.min(1.0, existing.intensity + intensity * 0.5)
		existing.time = gameTime
	else
		damageFlash[unitID] = { time = gameTime, intensity = intensity }
	end

	-- TV mode: combat event — weight based on damage/cost ratio
	if miscState.tvEnabled then
		local cost = cache.unitCost[unitDefID] or 100
		local weight = math.min(3, (damage / math.max(cost, 50)) * 2)

		-- Commander in danger bonus: low-health commander being hit with enemies nearby
		if cache.isCommander[unitDefID] then
			local hp, maxHP = spFunc.GetUnitHealth(unitID)
			if hp and maxHP and maxHP > 0 then
				local healthFrac = hp / maxHP
				if healthFrac < 0.5 then
					-- Bonus scales from +3 at 50% HP to +12 at 0% HP
					local dangerBonus = (1 - healthFrac * 2) * 12
					-- Verify enemy is actually nearby (within 600 elmos)
					local nearestEnemy = Spring.GetUnitNearestEnemy(unitID, 600, true)
					if nearestEnemy then
						weight = weight + dangerBonus
					end
				end
			end
		end

		if weight > 0.1 then
			local x, _, z = spFunc.GetUnitBasePosition(unitID)
			if x then
				pipTV.AddEvent(x, z, weight, "combat")
			end
		end
	end
end

function widget:UnitEnteredLos(unitID, unitTeam)
	if Spring.GetUnitIsBeingBuilt(unitID) then
		miscState.unfinishedUnits[unitID] = spFunc.GetUnitDefID(unitID)
	end
	-- Skip for fullview spectators (they see everything, ghosts are recorded in processUnit)
	if cameraState.mySpecState then
		local _, fullview = Spring.GetSpectatingState()
		if fullview then
			return
		end
	end
	local unitDefID = spFunc.GetUnitDefID(unitID)
	if not unitDefID then
		return
	end
	if not cache.isBuilding[unitDefID] then
		return
	end
	local x, _, z = spFunc.GetUnitBasePosition(unitID)
	if not x then
		return
	end
	ghostBuildings[unitID] = { defID = unitDefID, x = x, z = z, teamID = unitTeam }
end

-- Handle explosions from weapons (called when a visible explosion occurs)
function widget:VisibleExplosion(px, py, pz, weaponID, ownerID)
	miscState.hist.LogExplosion(px, pz, weaponID, ownerID)
	if uiState.inMinMode then
		return
	end
	if not config.drawExplosions then
		return
	end

	-- When LOS view is active, skip explosions outside the viewed allyteam's LOS
	if state.losViewEnabled and state.losViewAllyTeam then
		if not spFunc.IsPosInLos(px, 0, pz, state.losViewAllyTeam) then
			return
		end
	end

	-- Skip specific weapons using cached data (e.g., footstep effects)
	if weaponID and cache.weaponSkipExplosion[weaponID] then
		return
	end

	-- Get explosion radius for visibility check
	local radius = 10
	if weaponID and cache.weaponExplosionRadius[weaponID] then
		radius = cache.weaponExplosionRadius[weaponID]
	end
	-- Skip very small explosions (higher threshold during engine minimap: only overlay circles shown)
	if radius < (miscState.engineMinimapActive and 25 or 8) then
		return
	end

	-- No zoom-based rejection: count-based filtering happens in DrawExplosions

	-- Check if this is a lightning weapon
	local isLightning = weaponID and cache.weaponIsLightning[weaponID]

	-- Check if this is a paralyze weapon
	local isParalyze = weaponID and cache.weaponIsParalyze[weaponID]

	-- Check if this is a Juno weapon
	local isJuno = weaponID and cache.weaponIsJuno[weaponID]

	-- Check if this is an anti-air weapon (skip AA explosions for now)
	local isAA = weaponID and cache.weaponIsAA[weaponID]
	if isAA then
		return
	end

	-- Detect unit death explosions (ownerID is the dying unit, already in crashingUnits)
	local isUnitExplosion = ownerID and miscState.crashingUnits[ownerID] or false

	-- Big flash explosions: nukes, commanders, large unit death explosions get an extra
	-- white flash layer that fades fast then lingers
	local isBigFlash = false
	if not isLightning and not isParalyze and not isJuno then
		if radius >= 100 then
			isBigFlash = true
		elseif isUnitExplosion and ownerID then
			local ownerDefID = Spring.GetUnitDefID(ownerID)
			if ownerDefID and cache.isCommander[ownerDefID] then
				isBigFlash = true
			end
		end
	end

	local explosion = miscState.hist.BuildExplosion(
		px,
		py,
		pz,
		weaponID,
		radius,
		isUnitExplosion,
		isBigFlash,
		Spring.GetGameFrame(), -- game-frame based: freezes when paused
		math.random
	)
	gl4Prim.explosions.AddLive(explosion)

	-- TV mode: explosion event — weight based on radius
	if miscState.tvEnabled and radius >= 20 then
		local weight = math.min(4, radius / 60)
		pipTV.AddEvent(px, pz, weight, "explosion")
	end
end

pools.GetMapDrawPlayerInfo = function(playerID)
	local playerInfo = miscState.mapDrawPlayerInfo[playerID]
	if playerInfo then
		return playerInfo
	end

	local _, _, isSpec, teamID = Spring.GetPlayerInfo(playerID, false)
	if teamID == nil then
		return nil
	end
	playerInfo = { isSpec = isSpec, teamID = teamID }
	miscState.mapDrawPlayerInfo[playerID] = playerInfo
	return playerInfo
end

pools.EraseMapLinesAt = function(x, z, radius)
	local lines = miscState.mapLines
	local pool = miscState.mapLinePool
	local radiusSq = radius * radius
	local erased = false
	for i = #lines, 1, -1 do
		local line = lines[i]
		if
			x >= line.minX - radius
			and x <= line.maxX + radius
			and z >= line.minZ - radius
			and z <= line.maxZ + radius
		then
			local closestX, closestZ
			if line.invLengthSq > 0 then
				local t = ((x - line.x1) * line.dx + (z - line.z1) * line.dz) * line.invLengthSq
				if t < 0 then
					t = 0
				elseif t > 1 then
					t = 1
				end
				closestX = line.x1 + t * line.dx
				closestZ = line.z1 + t * line.dz
			else
				closestX, closestZ = line.x1, line.z1
			end

			local eraseDx = x - closestX
			local eraseDz = z - closestZ
			if eraseDx * eraseDx + eraseDz * eraseDz <= radiusSq then
				local last = #lines
				lines[i] = lines[last]
				lines[last] = nil
				pool[#pool + 1] = line
				erased = true
			end
		end
	end
	if erased then
		miscState.mapLinesDirty = true
		miscState.mapLinesNextUpdateTime = 0
	end
end

function widget:MapDrawCmd(playerID, cmdType, mx, my, mz, a, b, c)
	-- same filter as the map: hidden marks and those of ignored players are dropped, erases still apply
	if
		cmdType ~= "erase"
		and (
			WG.continuouslyClearMapmarks
			or (WG.clearmapmarks and WG.clearmapmarks.continuous)
			or (WG.ignoreList and WG.ignoreList.isPlayerIgnored(playerID))
		)
	then
		return
	end
	miscState.hist.LogMapDraw(playerID, cmdType, mx, mz, a, c)
	if uiState.inMinMode then
		return
	end

	-- Store point markers for rendering (from any player, but not spectators)
	if cmdType == "point" then
		-- Get player's team and spec status
		local _, _, isSpec, teamID = Spring.GetPlayerInfo(playerID, false)

		-- Add marker if player is not a spectator, or if spectator pings are enabled
		local showMarker = not isSpec or config.showSpectatorPings
		if showMarker then
			-- Shorten lifetime of older nearby markers from the same player
			local now = os.clock()
			local proximityDist = 500 -- World units — "same general area"
			for j = #miscState.mapMarkers, 1, -1 do
				local old = miscState.mapMarkers[j]
				if old.playerID == playerID then
					local dx = old.x - mx
					local dz = old.z - mz
					if dx * dx + dz * dz < proximityDist * proximityDist then
						-- Mark for early fade-out (0.5s from now)
						if not old.fadeStart then
							old.fadeStart = now
						end
					end
				end
			end

			-- Add marker to list
			table.insert(miscState.mapMarkers, {
				x = mx,
				z = mz,
				time = now,
				teamID = teamID,
				playerID = playerID,
				isSpectator = isSpec,
			})

			-- Force PIP content update to show marker immediately
			pipR2T.contentNeedsUpdate = true

			-- TV mode: map marker event (moderate weight)
			if miscState.tvEnabled then
				pipTV.AddEvent(mx, mz, 2.5, "marker")
			end

			-- Activity focus: briefly move camera to this marker
			local triggerFocus = miscState.activityFocusEnabled and not miscState.tvEnabled
			if triggerFocus and config.activityFocusHideForSpectators and cameraState.mySpecState then
				triggerFocus = false
			end
			if triggerFocus and playerID == Spring.GetLocalPlayerID() then
				triggerFocus = false
			end
			if triggerFocus and isSpec and config.activityFocusIgnoreSpectators then
				triggerFocus = false
			end
			if triggerFocus and interactionState.trackingPlayerID then
				triggerFocus = false
			end
			if triggerFocus and interactionState.isMouseOverPip then
				triggerFocus = false
			end
			if triggerFocus and not gameHasStarted then
				triggerFocus = false
			end
			-- Per-player spam protection: cooldown, throttle, and mute
			if triggerFocus then
				local now = os.clock()
				local hist = miscState.activityFocusPlayerHistory[playerID]
				if not hist then
					hist = { timestamps = {}, mutedUntil = 0, throttledUntil = 0 }
					miscState.activityFocusPlayerHistory[playerID] = hist
				end
				-- Check if player is muted
				if now < hist.mutedUntil then
					triggerFocus = false
				-- Check if player is throttled
				elseif now < hist.throttledUntil then
					triggerFocus = false
				else
					-- Prune old timestamps outside the window
					local window = config.activityFocusThrottleWindow
					local pruned = {}
					for i = 1, #hist.timestamps do
						if now - hist.timestamps[i] < window then
							pruned[#pruned + 1] = hist.timestamps[i]
						end
					end
					hist.timestamps = pruned
					local count = #pruned
					-- Check mute threshold (most severe)
					if count >= config.activityFocusMuteCount then
						hist.mutedUntil = now + config.activityFocusMuteDuration
						hist.timestamps = {}
						triggerFocus = false
					-- Check throttle threshold
					elseif count >= config.activityFocusThrottleCount then
						hist.throttledUntil = now + config.activityFocusThrottleDuration
						triggerFocus = false
					-- Check per-marker cooldown (time since last marker from this player)
					elseif count > 0 and (now - pruned[count]) < config.activityFocusCooldown then
						triggerFocus = false
					end
					-- Record this marker timestamp (even if suppressed by cooldown)
					hist.timestamps[#hist.timestamps + 1] = now
				end
			end
			if triggerFocus and not miscState.activityFocusActive then
				-- Save current camera state (actual values, not targets, since targets may be mid-transition)
				miscState.activityFocusSavedWcx = cameraState.wcx
				miscState.activityFocusSavedWcz = cameraState.wcz
				miscState.activityFocusSavedZoom = cameraState.zoom
				-- Store marker position
				miscState.activityFocusTargetX = mx
				miscState.activityFocusTargetZ = mz
				-- Don't immediately set camera targets — the bell curve in Update
				-- drives wcx/wcz/zoom directly for smooth, jerk-free motion.
				miscState.activityFocusTime = os.clock()
				miscState.activityFocusActive = true
			elseif triggerFocus and miscState.activityFocusActive then
				-- Already focusing: redirect to new marker, restart bell curve from current position
				miscState.activityFocusSavedWcx = cameraState.wcx
				miscState.activityFocusSavedWcz = cameraState.wcz
				miscState.activityFocusSavedZoom = cameraState.zoom
				miscState.activityFocusTargetX = mx
				miscState.activityFocusTargetZ = mz
				miscState.activityFocusTime = os.clock()
			end
		end
	elseif cmdType == "line" then
		if not config.showMapDrawings or a == nil or c == nil then
			return false
		end
		local playerInfo = pools.GetMapDrawPlayerInfo(playerID)
		if not playerInfo or playerInfo.isSpec then
			return false
		end

		local lines = miscState.mapLines
		local lineIndex = #lines + 1
		local line
		if #lines >= gl4Prim.MAP_LINE_MAX then
			lineIndex = miscState.mapLineOverwriteIndex
			miscState.mapLineOverwriteIndex = lineIndex < gl4Prim.MAP_LINE_MAX and lineIndex + 1 or 1
			line = lines[lineIndex]
		else
			local pool = miscState.mapLinePool
			local poolCount = #pool
			if poolCount > 0 then
				line = pool[poolCount]
				pool[poolCount] = nil
			else
				line = {}
			end
		end

		local dx = a - mx
		local dz = c - mz
		local lengthSq = dx * dx + dz * dz
		line.x1, line.z1 = mx, mz
		line.x2, line.z2 = a, c
		line.dx, line.dz = dx, dz
		line.invLengthSq = lengthSq > 0 and 1 / lengthSq or 0
		line.minX, line.maxX = mx < a and mx or a, mx > a and mx or a
		line.minZ, line.maxZ = mz < c and mz or c, mz > c and mz or c
		line.time = os.clock()
		line.teamID = playerInfo.teamID
		lines[lineIndex] = line
		miscState.mapLinesDirty = true
		miscState.mapLinesNextUpdateTime = 0
	elseif cmdType == "erase" then
		if not config.showMapDrawings then
			return false
		end
		local playerInfo = pools.GetMapDrawPlayerInfo(playerID)
		if not playerInfo or playerInfo.isSpec then
			return false
		end
		local eraseRadius = tonumber(a) or 100
		if eraseRadius > 0 then
			pools.EraseMapLinesAt(mx, mz, eraseRadius)
		end
	end

	return false
end

-- on a resize grab the look has past the map
local function IsOnOuterResizeGrab(mx, my)
	if
		uiState.inMinMode
		or uiState.isAnimating
		or (isMinimapMode and (config.minimapModeHideMoveResize or miscState.minimapMinimized))
	then
		return false
	end
	return pipView.HitResizeOutside(mx, my)
end

function widget:IsAbove(mx, my)
	if miscState.apiInteractionLocked then
		return false
	end
	-- Don't claim mouse when GUI is hidden
	if Spring.IsGUIHidden() then
		return false
	end
	-- Ignore warped hidden-cursor coordinates while panning the main world camera.
	if select(7, spFunc.GetMouseState()) then
		return false
	end
	-- Guard against uninitialized render dimensions
	if not render.dim.l or not render.dim.r or not render.dim.b or not render.dim.t then
		return false
	end

	if IsOnOuterResizeGrab(mx, my) then
		return true
	end

	-- Rewind timeline strip below the map content
	local histLay = miscState.hist.layout
	if histLay.visible and mx >= histLay.l and mx <= histLay.r and my >= histLay.b and my <= histLay.t then
		return true
	end

	-- When minimap is hidden via MinimapMinimize, only capture mouse over the maximize button
	if isMinimapMode and miscState.minimapMinimized then
		local buttonSize = math.floor(render.usedButtonSize * config.maximizeSizemult)
		local btnL = render.dim.l
		local btnB = render.dim.t - buttonSize
		local btnR = btnL + buttonSize
		local btnT = render.dim.t
		return mx >= btnL and mx <= btnR and my >= btnB and my <= btnT
	end

	-- Claim mouse interaction when cursor is over the PIP window
	if uiState.isAnimating then
		-- During animation, check both start and end positions to ensure we capture the animated area
		if uiState.inMinMode then
			-- Animating to minimized - check the shrinking area
			return mx >= math.min(render.dim.l, uiState.minModeL)
				and mx <= math.max(
					render.dim.r,
					uiState.minModeL + math.floor(render.usedButtonSize * config.maximizeSizemult)
				)
				and my >= math.min(render.dim.b, uiState.minModeB)
				and my
					<= math.max(
						render.dim.t,
						uiState.minModeB + math.floor(render.usedButtonSize * config.maximizeSizemult)
					)
		else
			-- Animating to maximized - check the expanding area
			return mx >= math.min(render.dim.l, uiState.minModeL)
				and mx <= math.max(
					render.dim.r,
					uiState.minModeL + math.floor(render.usedButtonSize * config.maximizeSizemult)
				)
				and my >= math.min(render.dim.b, uiState.minModeB)
				and my
					<= math.max(
						render.dim.t,
						uiState.minModeB + math.floor(render.usedButtonSize * config.maximizeSizemult)
					)
		end
	elseif uiState.inMinMode then
		-- In minimized mode, check if over the minimize button area only
		local buttonSize = math.floor(render.usedButtonSize * config.maximizeSizemult)
		return mx >= uiState.minModeL
			and mx <= uiState.minModeL + buttonSize
			and my >= uiState.minModeB
			and my <= uiState.minModeB + buttonSize
	else
		-- In normal mode, check if over the PIP panel
		if not AreExpandedDimensionsValid(render.dim) then
			return false
		end
		return mx >= render.dim.l and mx <= render.dim.r and my >= render.dim.b and my <= render.dim.t
	end
end

function widget:MouseWheel(up, value)
	if miscState.apiInteractionLocked then
		return
	end
	if Spring.IsGUIHidden() then
		return
	end
	if isMinimapMode and miscState.minimapMinimized then
		return
	end
	if not uiState.inMinMode then
		local mx, my, _, middleButton, _, _, cameraPanMode = spFunc.GetMouseState()
		if cameraPanMode then
			return false
		end
		if mx >= render.dim.l and mx <= render.dim.r and my >= render.dim.b and my <= render.dim.t then
			-- When altKeyRequiredForZoom is enabled, pass scroll through unless ALT or middle mouse is held
			if config.altKeyRequiredForZoom then
				local alt = Spring.GetModKeyState()
				if not alt and not middleButton then
					return
				end
			end
			-- During activity focus, pass scroll through so the game camera zooms instead
			if miscState.activityFocusActive then
				return
			end
			-- Don't allow zooming when tracking a player's camera
			if interactionState.trackingPlayerID then
				return true
			end

			local oldZoom = cameraState.targetZoom

			-- Use |value| to scale the zoom step — at low FPS the engine coalesces
			-- multiple scroll ticks into a single MouseWheel call with a larger value.
			-- Ignoring it makes zooming feel sluggish when frames are slow.
			local absValue = math.abs(value)
			if absValue < 1 then
				absValue = 1
			end
			local zoomFactor = config.zoomWheel ^ absValue

			if Spring.GetConfigInt("ScrollWheelSpeed", 1) > 0 then
				if up then
					cameraState.targetZoom = math.max(cameraState.targetZoom / zoomFactor, GetEffectiveZoomMin())
				else
					cameraState.targetZoom = math.min(cameraState.targetZoom * zoomFactor, GetEffectiveZoomMax())
				end
			else
				if not up then
					cameraState.targetZoom = math.max(cameraState.targetZoom / zoomFactor, GetEffectiveZoomMin())
				else
					cameraState.targetZoom = math.min(cameraState.targetZoom * zoomFactor, GetEffectiveZoomMax())
				end
			end

			-- If zoom-to-cursor is enabled and we're INCREASING zoom (getting closer), store the cursor world position
			-- Disable zoom-to-cursor when tracking units (always zoom to center)
			if config.zoomToCursor and cameraState.targetZoom > oldZoom and not interactionState.areTracking then
				-- Store screen position
				cameraState.zoomToCursorScreenX = mx
				cameraState.zoomToCursorScreenY = my

				-- Calculate and store the world position under cursor using CURRENT animated values
				-- This is critical - we need to use where we ARE now, not where we're going
				local screenOffsetX = mx - (render.dim.l + render.dim.r) * 0.5
				local screenOffsetY = my - (render.dim.b + render.dim.t) * 0.5

				-- Apply inverse rotation to screen offsets if minimap is rotated
				if render.minimapRotation ~= 0 then
					local cosR = math.cos(-render.minimapRotation)
					local sinR = math.sin(-render.minimapRotation)
					local rotatedX = screenOffsetX * cosR - screenOffsetY * sinR
					local rotatedY = screenOffsetX * sinR + screenOffsetY * cosR
					screenOffsetX = rotatedX
					screenOffsetY = rotatedY
				end

				-- Use current animated zoom and center, not targets
				cameraState.zoomToCursorWorldX = cameraState.wcx + screenOffsetX / cameraState.zoom
				cameraState.zoomToCursorWorldZ = cameraState.wcz - screenOffsetY / cameraState.zoom

				-- Enable continuous recalculation in Update
				cameraState.zoomToCursorActive = true
			else
				-- Decreasing zoom (pulling back) or feature disabled - disable zoom-to-cursor
				cameraState.zoomToCursorActive = false

				-- Clamp BOTH current and target camera positions to respect margin
				local pipWidth, pipHeight = GetEffectivePipDimensions()

				-- Clamp current animated position
				local currentVisibleWorldWidth = pipWidth / cameraState.zoom
				local currentVisibleWorldHeight = pipHeight / cameraState.zoom

				cameraState.wcx =
					ClampCameraAxis(cameraState.wcx, currentVisibleWorldWidth, mapInfo.mapSizeX, config.mapEdgeMargin)
				cameraState.wcz =
					ClampCameraAxis(cameraState.wcz, currentVisibleWorldHeight, mapInfo.mapSizeZ, config.mapEdgeMargin)

				-- Clamp target position
				local targetVisibleWorldWidth = pipWidth / cameraState.targetZoom
				local targetVisibleWorldHeight = pipHeight / cameraState.targetZoom

				cameraState.targetWcx = ClampCameraAxis(
					cameraState.targetWcx,
					targetVisibleWorldWidth,
					mapInfo.mapSizeX,
					config.mapEdgeMargin
				)
				cameraState.targetWcz = ClampCameraAxis(
					cameraState.targetWcz,
					targetVisibleWorldHeight,
					mapInfo.mapSizeZ,
					config.mapEdgeMargin
				)

				RecalculateWorldCoordinates()
				RecalculateGroundTextureCoordinates()
			end

			return true
		end
	end
end

function widget:MousePress(mx, my, mButton)
	if miscState.apiInteractionLocked then
		return
	end
	-- Don't process input when GUI is hidden
	if Spring.IsGUIHidden() then
		return
	end
	if select(7, spFunc.GetMouseState()) then
		return false
	end
	-- Guard against uninitialized render dimensions
	if not render.dim.l or not render.dim.r or not render.dim.b or not render.dim.t then
		return
	end
	if WG.chat and WG.chat.isMapDrawActive and WG.chat.isMapDrawActive() then
		return false
	end

	-- When minimap is hidden via MinimapMinimize, only handle click on maximize button
	if isMinimapMode and miscState.minimapMinimized then
		if mButton == 1 then
			local buttonSize = math.floor(render.usedButtonSize * config.maximizeSizemult)
			local btnL = render.dim.l
			local btnB = render.dim.t - buttonSize
			local btnR = btnL + buttonSize
			local btnT = render.dim.t
			if mx >= btnL and mx <= btnR and my >= btnB and my <= btnT then
				-- Clear minimized state and start expand animation
				Spring.SetConfigInt("MinimapMinimize", 0)
				miscState.minimapMinimizeWanted = false
				miscState.minimapMinimized = false
				-- Re-establish engine minimap slave and reset fallback so transition code re-fires
				gl.SlaveMiniMap(true)
				Spring.SendCommands("minimap minimize 1")
				miscState.engineMinimapActive = false
				-- Delete stale R2T textures and force full recreation
				if pipR2T.contentTex then
					gl.DeleteTexture(pipR2T.contentTex)
					pipR2T.contentTex = nil
				end
				if pipR2T.unitsTex then
					gl.DeleteTexture(pipR2T.unitsTex)
					pipR2T.unitsTex = nil
				end
				pipView.ReleaseFrame()
				pipR2T.contentNeedsUpdate = true
				pipR2T.unitsNeedsUpdate = true
				pipR2T.frameNeedsUpdate = true
				pipR2T.forceRefreshFrames = 5
				-- Set up animation from button to full size
				uiState.minModeL = btnL
				uiState.minModeB = btnB
				StartMaximizeAnimation()
				UpdateGuishaderBlur()
				return true
			end
		end
		return
	end

	-- Block all mouse interaction during minimize/maximize animation to prevent
	-- double-click from triggering an accidental minimize (which corrupts savedDimensions)
	if uiState.isAnimating then
		return
	end

	-- (before the timeline: the grab can lie on it)
	if mButton == 1 and IsOnOuterResizeGrab(mx, my) then
		uiState.areResizing = true
		return true
	end

	-- Rewind timeline strip below the map content
	if (mButton == 1 or mButton == 3) and miscState.hist.HandlePress(mx, my, mButton) then
		return true
	end

	-- Handle click/drag on pip-minimap (if visible)
	local mmBounds = interactionState.pipMinimapBounds
	if mmBounds and not uiState.inMinMode and not interactionState.panToggleMode then
		if mx >= mmBounds.l and mx <= mmBounds.r and my >= mmBounds.b and my <= mmBounds.t then
			-- Only left click does something here, other clicks must not reach the map behind it
			if mButton ~= 1 or interactionState.trackingPlayerID then
				return true
			end

			-- Convert screen position to world position and move camera there
			local mmWidth = mmBounds.drawR - mmBounds.drawL
			local mmHeight = mmBounds.drawT - mmBounds.drawB
			local relX = (mx - mmBounds.drawL) / mmWidth
			local relY = 1 - ((my - mmBounds.drawB) / mmHeight) -- Flip Y (screen Y is bottom-up, map Z is top-down)

			-- Apply rotation to account for minimap rotation
			local minimapRotation = Spring.GetMiniMapRotation()
			if minimapRotation ~= 0 then
				-- Convert to center-based coordinates (0.5, 0.5 is center)
				local centeredX = relX - 0.5
				local centeredY = relY - 0.5

				-- Apply rotation (positive direction - Spring's rotation is CCW)
				local cosR = math.cos(minimapRotation)
				local sinR = math.sin(minimapRotation)
				local rotatedX = centeredX * cosR - centeredY * sinR
				local rotatedY = centeredX * sinR + centeredY * cosR

				-- Convert back to 0-1 range
				relX = rotatedX + 0.5
				relY = rotatedY + 0.5
			end

			local worldX = relX * mapInfo.mapSizeX
			local worldZ = relY * mapInfo.mapSizeZ

			-- Set camera target
			cameraState.targetWcx = math.max(0, math.min(mapInfo.mapSizeX, worldX))
			cameraState.targetWcz = math.max(0, math.min(mapInfo.mapSizeZ, worldZ))
			RecalculateWorldCoordinates()
			RecalculateGroundTextureCoordinates()

			-- Clear unit tracking when clicking minimap
			interactionState.areTracking = nil

			-- Start minimap dragging for continued movement
			interactionState.pipMinimapDragging = true
			interactionState.leftMousePressed = true

			return true -- Consume the click
		end
	end

	-- Track mouse button states for left+right panning
	local wasLeftPressed = interactionState.leftMousePressed
	local wasRightPressed = interactionState.rightMousePressed

	if mButton == 1 then
		interactionState.leftMousePressed = true
	elseif mButton == 3 then
		interactionState.rightMousePressed = true
	end

	-- Check for left+right mouse button combination for panning (laptop friendly)
	-- Only start panning if we just pressed the SECOND button (the other was already down)
	-- Skip when minimized — panning makes no sense for the tiny button and would steal maximize clicks
	if
		not uiState.inMinMode
		and interactionState.leftMousePressed
		and interactionState.rightMousePressed
		and mx >= render.dim.l
		and mx <= render.dim.r
		and my >= render.dim.b
		and my <= render.dim.t
	then
		-- Check if this button press completes the combo (other button was already pressed)
		local isSecondButton = (mButton == 1 and wasRightPressed) or (mButton == 3 and wasLeftPressed)

		if isSecondButton then
			-- Cancel any ongoing operations
			if interactionState.areBuildDragging then
				interactionState.areBuildDragging = false
				interactionState.buildDragPositions = {}
			end
			if interactionState.areAreaDragging then
				interactionState.areAreaDragging = false
			end
			if interactionState.areBoxSelecting then
				interactionState.areBoxSelecting = false
				interactionState.areBoxDeselecting = false
				if WG.SmartSelect_ClearReference then
					WG.SmartSelect_ClearReference()
				end
			end
			pools.CancelFormationDrag()

			-- Start panning (but not when tracking player camera or at minimum zoom)
			if not interactionState.trackingPlayerID and not IsAtMinimumZoom(cameraState.zoom) then
				interactionState.arePanning = true
				interactionState.panStartX = (render.dim.l + render.dim.r) / 2
				interactionState.panStartY = (render.dim.b + render.dim.t) / 2
				interactionState.areTracking = nil
				-- Cancel any ongoing smooth animation by setting target to current position
				cameraState.targetWcx = cameraState.wcx
				cameraState.targetWcz = cameraState.wcz
				cameraState.zoomToCursorActive = false
			end
			return true
		end
	end

	-- Check if we are centering the view, takes priority
	if mButton == 1 then
		if interactionState.areCentering then
			UpdateCentering(mx, my)
			interactionState.areCentering = false
			return true
		end
	end

	-- Check if we are in min mode
	if uiState.inMinMode then
		-- Handle middle mouse button even in min mode
		if mButton == 2 then
			if interactionState.panToggleMode then
				interactionState.panToggleMode = false
				interactionState.arePanning = false
				return true
			end
		end

		-- Was maximize clicked? (or ALT+drag/middle drag to move window)
		if
			(mButton == 1 or mButton == 2)
			and mx >= uiState.minModeL
			and mx <= uiState.minModeL + math.floor(render.usedButtonSize * config.maximizeSizemult)
			and my >= uiState.minModeB
			and my <= uiState.minModeB + math.floor(render.usedButtonSize * config.maximizeSizemult)
		then
			local altKey = Spring.GetModKeyState()

			-- If ALT is held or middle mouse, start tracking for drag (to move window)
			if altKey or mButton == 2 then
				interactionState.minimizeButtonClickStartX = mx
				interactionState.minimizeButtonClickStartY = my
				return true
			end

			-- Normal maximize (no ALT, left click only)
			if mButton == 1 then
				StartMaximizeAnimation()
				-- Update hover state after maximizing to check if mouse is over the restored PIP
				interactionState.isMouseOverPip = (
					mx >= render.dim.l
					and mx <= render.dim.r
					and my >= render.dim.b - miscState.hist.StripH()
					and my <= render.dim.t
				)
				return true
			end
		end
		-- Nothing else to click while in minMode
		return
	end

	-- Handle middle mouse button - start tracking for toggle vs hold-drag detection
	if mButton == 2 then
		-- If already in toggle mode, turn it off (regardless of where we click)
		if interactionState.panToggleMode then
			interactionState.panToggleMode = false
			interactionState.arePanning = false
			return true
		end

		-- Check if middle mouse is on the minimize button (to move window instead of pan)
		if mx >= render.dim.l and mx <= render.dim.r and my >= render.dim.b and my <= render.dim.t then
			if pipView.HitMinimize(mx, my) then
				interactionState.minimizeButtonClickStartX = mx
				interactionState.minimizeButtonClickStartY = my
				return true
			end
		end

		-- Start tracking middle mouse for toggle vs hold-drag
		if mx >= render.dim.l and mx <= render.dim.r and my >= render.dim.b and my <= render.dim.t then
			-- Cancel any ongoing order drag when middle mouse is pressed
			if interactionState.areBuildDragging then
				interactionState.areBuildDragging = false
				interactionState.buildDragPositions = {}
			end
			if interactionState.areAreaDragging then
				interactionState.areAreaDragging = false
			end
			pools.CancelFormationDrag()

			interactionState.middleMousePressed = true
			interactionState.middleMouseMoved = false
			interactionState.middleMousePressX = mx
			interactionState.middleMousePressY = my
			interactionState.panStartX = (render.dim.l + render.dim.r) / 2
			interactionState.panStartY = (render.dim.b + render.dim.t) / 2
			return true
		end
	end

	-- Did we click within the pip window ?
	if mx >= render.dim.l and mx <= render.dim.r and my >= render.dim.b and my <= render.dim.t then
		-- Was it a left click? -> check buttons
		if mButton == 1 then
			-- Resize thing (check first - highest priority) - disabled in minimap mode
			if not (isMinimapMode and config.minimapModeHideMoveResize) then
				if pipView.HitResize(mx, my) then
					uiState.areResizing = true
					return true
				end
			end

			-- Minimizing? (or ALT+drag/middle drag to move window)
			-- In minimap mode, clicking the minimize button triggers MinimapMinimize (with animation)
			if isMinimapMode and config.minimapModeShowMinimizeButton and pipView.HitMinimize(mx, my) then
				Spring.SetConfigInt("MinimapMinimize", 1)
				miscState.minimapMinimizeWanted = true
				Spring.SendCommands("minimap minimize 1")
				-- Animate shrink to the maximize button position (top-left corner)
				local buttonSize = math.floor(render.usedButtonSize * config.maximizeSizemult)
				uiState.savedDimensions = {
					l = render.dim.l,
					r = render.dim.r,
					b = render.dim.b,
					t = render.dim.t,
				}
				uiState.animStartDim = {
					l = render.dim.l,
					r = render.dim.r,
					b = render.dim.b,
					t = render.dim.t,
				}
				uiState.animEndDim = {
					l = render.dim.l,
					r = render.dim.l + buttonSize,
					b = render.dim.t - buttonSize,
					t = render.dim.t,
				}
				uiState.animationProgress = 0
				uiState.isAnimating = true
				miscState.minimapMinimizeAnimating = true
				return true
			end
			if not isMinimapMode and pipView.HitMinimize(mx, my) then
				local altKey = Spring.GetModKeyState()

				-- If ALT is held or middle mouse, start tracking for drag (to move window)
				if altKey or mButton == 2 then
					interactionState.minimizeButtonClickStartX = mx
					interactionState.minimizeButtonClickStartY = my
					return true
				end

				-- Normal minimize (no ALT, left click only)
				StartMinimizeAnimation()

				return true
			end

			-- Button row (inside another widget's frame the frame has them)
			local buttonIndex = not miscState.externalFrame.active and pipView.ButtonIndexAt(mx, my)
			if buttonIndex then
				ui.selCount = spFunc.GetSelectedUnitsCount()
				local pressedButton = ui.ComputeVisibleButtons({})[buttonIndex]
				if pressedButton then
					pressedButton.OnPress()
					return true
				end
			end

			if miscState.hist.mode then
				return true -- rewind view: no selection or orders on past positions
			end

			-- Missed buttons with left click, so what did we click on?
			local wx, wz = PipToWorldCoords(mx, my)

			-- In minimap mode with leftButtonPansCamera enabled, left-click moves the world camera
			-- Skip when ALT is held (ALT+left-click is used for panning)
			local alt = Spring.GetModKeyState()
			if isMinimapMode and IsLeftClickPanActive() and not alt then
				local _, cmdID = Spring.GetActiveCommand()
				-- Only move world camera if there's no active command
				if not cmdID or cmdID == 0 then
					local groundHeight = spFunc.GetGroundHeight(wx, wz) or 0
					Spring.SetCameraTarget(wx, groundHeight, wz, 0.2)
					interactionState.worldCameraDragging = true
					return true
				end
			end

			local _, cmdID = Spring.GetActiveCommand()
			if cmdID then
				-- Check if this is a build command with shift modifier for drag-to-build
				local alt, ctrl, meta, shift = Spring.GetModKeyState()

				-- Don't issue commands if alt is held without shift (user wants to pan instead)
				-- But if both alt+shift are held with a build command, allow build dragging
				local isBuildCommand = (cmdID < 0)
				local allowBuildDrag = (isBuildCommand and alt and shift)

				if alt and not allowBuildDrag then
					-- Alt held without build drag conditions, so user wants to pan
					-- Fall through to allow panning
				elseif allowBuildDrag then
					-- Alt+Shift+BuildCommand - start build dragging
					wx, wz = pools.SnapBuildPos(-cmdID, wx, wz)

					interactionState.areBuildDragging = true
					interactionState.buildDragStartX = mx
					interactionState.buildDragStartY = my
					interactionState.buildDragPositions = { { wx = wx, wz = wz } }
					return true
				elseif not alt then
					if cmdID < 0 and shift then
						-- Start drag-to-build for buildings with shift modifier
						wx, wz = pools.SnapBuildPos(-cmdID, wx, wz)

						interactionState.areBuildDragging = true
						interactionState.buildDragStartX = mx
						interactionState.buildDragStartY = my
						interactionState.buildDragPositions = { { wx = wx, wz = wz } }
						return true
					elseif cmdID > 0 then
						-- Check if command supports area mode
						local supportsArea = (
							cmdID == CMD.ATTACK
							or cmdID == CMD.RECLAIM
							or cmdID == CMD.REPAIR
							or cmdID == CMD.RESURRECT
							or cmdID == CMD.CAPTURE
							or cmdID == CMD.RESTORE
							or cmdID == CMD.LOAD_UNITS
							or cmdID == GameCMD.AREA_MEX
							or cmdID == GameCMD.UNIT_SET_TARGET
							or cmdID == GameCMD.UNIT_SET_TARGET_NO_GROUND
						)
						if supportsArea then
							-- Don't allow area commands as spectator (unless config allows it)
							local isSpec = Spring.GetSpectatingState()
							local canGiveCommands = not isSpec or config.allowCommandsWhenSpectating
							if canGiveCommands then
								-- Start area command drag
								interactionState.areAreaDragging = true
								interactionState.areaCommandStartX = mx
								interactionState.areaCommandStartY = my
								interactionState.areaDefaultTarget = nil
								return true
							end
						else
							-- Single command (no area support)
							IssueCommandAtPoint(cmdID, wx, wz, false, false)

							if not shift then
								Spring.SetActiveCommand(0)
							else
								interactionState.commandIssuedWithShift = true
							end

							return true
						end
					else
						-- Build command without shift (single build)
						wx, wz = pools.SnapBuildPos(-cmdID, wx, wz)

						IssueCommandAtPoint(cmdID, wx, wz, false, false)

						if not shift then
							Spring.SetActiveCommand(0)
						else
							interactionState.commandIssuedWithShift = true
						end

						return true
					end
				end
				-- If alt is held, fall through to allow panning to be initiated in MouseMove
			end

			-- No active command - start box selection or panning
			-- Don't start single left-click actions if we're already panning with left+right
			if not interactionState.arePanning then
				-- Check if alt is held - if so, don't start box selection (panning will be handled in MouseMove)
				-- Also don't allow box selection when tracking a player's camera
				local alt = Spring.GetModKeyState()
				if not alt and not interactionState.trackingPlayerID then
					if IsLeftClickPanActive() and not interactionState.trackingPlayerID then
						interactionState.arePanning = true
						interactionState.panStartX = mx
						interactionState.panStartY = my
						interactionState.areTracking = nil
						-- Track initial click position for deselection on release (even if we're panning)
						interactionState.boxSelectStartX = mx
						interactionState.boxSelectStartY = my
						interactionState.boxSelectEndX = mx
						interactionState.boxSelectEndY = my
					else
						-- Start box selection instead
						-- Save current selection before starting box selection
						interactionState.selectionBeforeBox = Spring.GetSelectedUnits()

						interactionState.areBoxSelecting = true
						interactionState.boxSelectStartX = mx
						interactionState.boxSelectStartY = my
						interactionState.boxSelectEndX = mx
						interactionState.boxSelectEndY = my
						-- Initialize modifier state
						local alt, ctrl, meta, shift = Spring.GetModKeyState()
						interactionState.lastModifierState = { alt, ctrl, meta, shift }
						-- Check if we're starting a deselection (Ctrl held)
						interactionState.areBoxDeselecting = ctrl
						-- Set reference selection for smart select
						if WG.SmartSelect_SetReference then
							WG.SmartSelect_SetReference()
						end
					end
				end
				-- If alt is held, fall through without starting box selection (panning will be handled in MouseMove)
			end

			return true
		elseif mButton == 3 then
			-- Don't start right-click actions if we're already panning with left+right
			if interactionState.arePanning then
				return true
			end
			if miscState.hist.mode then
				return true
			end

			-- Check if there's an active command (FIGHT, ATTACK, PATROL can be formation commands)
			local _, activeCmd = Spring.GetActiveCommand()

			-- If it's a non-formation command, just clear it
			if activeCmd and activeCmd ~= CMD.FIGHT and activeCmd ~= CMD.ATTACK and activeCmd ~= CMD.PATROL then
				Spring.SetActiveCommand(0)
				return true
			end

			-- No orders as spectator (unless config allows it)
			if Spring.GetSpectatingState() and not config.allowCommandsWhenSpectating then
				return true
			end

			local wx, wz = PipToWorldCoords(mx, my)
			local defaultCmd, defaultTarget
			if not activeCmd then
				defaultCmd, defaultTarget = pools.ResolveDefaultCommand(wx, wz)
				if not defaultCmd then
					return true
				end
				if defaultCmd == CMD.LOAD_UNITS then
					-- Start area LOAD_UNITS drag instead of formation
					interactionState.areAreaDragging = true
					interactionState.areaCommandStartX = mx
					interactionState.areaCommandStartY = my
					interactionState.areaDefaultTarget = defaultTarget
					interactionState.areaCommandIsTemporary = true
					-- Temporarily set LOAD_UNITS as active command for area drag
					Spring.SetActiveCommand(Spring.GetCmdDescIndex(CMD.LOAD_UNITS))
					return true
				end
			end

			-- Whether this is a click or a drag shows later: a click gives the default command, a drag draws a
			-- formation, with the active command or a move
			interactionState.areFormationDragging = true
			interactionState.formationDragged = false
			interactionState.formationPathDrawn = false
			interactionState.formationDragStartX = mx
			interactionState.formationDragStartY = my
			interactionState.formationStartWX = wx
			interactionState.formationStartWZ = wz
			interactionState.formationActiveCmd = activeCmd
			interactionState.formationDefaultCmd = defaultCmd
			interactionState.formationDefaultTarget = defaultTarget
			-- A single unit queues the points it is dragged over. pipForceShift is only set after the first node is
			-- added (in MouseMove): the first command should replace, not queue
			interactionState.formationDragShouldQueue = spFunc.GetSelectedUnitsCount() == 1
			if WG.customformations and WG.customformations.StartFormation then
				WG.customformations.StartFormation(
					{ wx, spFunc.GetGroundHeight(wx, wz), wz },
					activeCmd or CMD.MOVE,
					false -- fromMinimap
				)
			end

			return true
		end

		-- Claim all mouse presses within PIP bounds
		return true
	end
end

function widget:MouseMove(mx, my, dx, dy, mButton)
	if miscState.apiInteractionLocked then
		return
	end
	if Spring.IsGUIHidden() then
		return
	end
	if select(7, spFunc.GetMouseState()) then
		return false
	end
	-- Get modifier key states
	local alt, ctrl, meta, shift = Spring.GetModKeyState()
	if miscState.hist.dragging then
		return miscState.hist.HandleMove(mx)
	end

	-- Handle world camera dragging (left or middle button, minimap mode fully zoomed out)
	if interactionState.worldCameraDragging then
		pools.DragWorldCamera(mx, my)
		return true
	end

	-- Handle pip-minimap dragging (moves PIP camera)
	if interactionState.pipMinimapDragging then
		local mmBounds = interactionState.pipMinimapBounds
		if mmBounds then
			-- Convert screen position to world position and move camera there
			local mmWidth = mmBounds.drawR - mmBounds.drawL
			local mmHeight = mmBounds.drawT - mmBounds.drawB
			local relX = (mx - mmBounds.drawL) / mmWidth
			local relY = 1 - ((my - mmBounds.drawB) / mmHeight) -- Flip Y (screen Y is bottom-up, map Z is top-down)

			-- Apply inverse rotation to account for minimap rotation
			local minimapRotation = Spring.GetMiniMapRotation()
			if minimapRotation ~= 0 then
				-- Convert to center-based coordinates (0.5, 0.5 is center)
				local centeredX = relX - 0.5
				local centeredY = relY - 0.5

				-- Apply rotation (positive direction - Spring's rotation is CCW)
				local cosR = math.cos(minimapRotation)
				local sinR = math.sin(minimapRotation)
				local rotatedX = centeredX * cosR - centeredY * sinR
				local rotatedY = centeredX * sinR + centeredY * cosR
				-- Convert back to 0-1 range
				relX = rotatedX + 0.5
				relY = rotatedY + 0.5
			end

			local worldX = relX * mapInfo.mapSizeX
			local worldZ = relY * mapInfo.mapSizeZ

			-- Apply map edge margin constraints (same as UpdateTracking)
			local pipWidth, pipHeight = GetEffectivePipDimensions()
			local visibleWorldWidth = pipWidth / cameraState.zoom
			local visibleWorldHeight = pipHeight / cameraState.zoom

			-- Set camera target clamped to per-axis margins (centers on axis when view exceeds map)
			-- In minimap mode at minimum zoom, force center on map
			if IsAtMinimumZoom(cameraState.zoom) then
				cameraState.targetWcx = mapInfo.mapSizeX / 2
				cameraState.targetWcz = mapInfo.mapSizeZ / 2
			else
				cameraState.targetWcx =
					ClampCameraAxis(worldX, visibleWorldWidth, mapInfo.mapSizeX, config.mapEdgeMargin)
				cameraState.targetWcz =
					ClampCameraAxis(worldZ, visibleWorldHeight, mapInfo.mapSizeZ, config.mapEdgeMargin)
			end
			-- Also set current position for immediate response during drag
			cameraState.wcx = cameraState.targetWcx
			cameraState.wcz = cameraState.targetWcz
			RecalculateWorldCoordinates()
			RecalculateGroundTextureCoordinates()
		end
		return true
	end

	-- Handle minimize button drag (ALT+drag to move PIP window on screen)
	if interactionState.minimizeButtonClickStartX ~= 0 and not uiState.isAnimating then
		local dragThreshold = 8 -- Pixels before considering it a drag
		local dragDistX = math.abs(mx - interactionState.minimizeButtonClickStartX)
		local dragDistY = math.abs(my - interactionState.minimizeButtonClickStartY)

		if dragDistX > dragThreshold or dragDistY > dragThreshold or interactionState.minimizeButtonDragging then
			interactionState.minimizeButtonDragging = true

			if uiState.inMinMode then
				-- Move the minimized button position
				uiState.minModeL = uiState.minModeL + dx
				uiState.minModeB = uiState.minModeB + dy

				-- Clamp to screen bounds
				local buttonSize = math.floor(render.usedButtonSize * config.maximizeSizemult)
				local screenMarginPx = math.floor(config.screenMargin * render.vsy)
				uiState.minModeL =
					math.max(screenMarginPx, math.min(render.vsx - screenMarginPx - buttonSize, uiState.minModeL))
				uiState.minModeB =
					math.max(screenMarginPx, math.min(render.vsy - screenMarginPx - buttonSize, uiState.minModeB))

				-- Also update saved dimensions so they stay relative to the button position
				if AreExpandedDimensionsValid(uiState.savedDimensions) then
					uiState.savedDimensions.l = uiState.savedDimensions.l + dx
					uiState.savedDimensions.r = uiState.savedDimensions.r + dx
					uiState.savedDimensions.b = uiState.savedDimensions.b + dy
					uiState.savedDimensions.t = uiState.savedDimensions.t + dy
				end

				-- Update guishader blur dimensions
				UpdateGuishaderBlur()
			else
				-- Move PIP window on screen (like the move button does)
				render.dim.l = render.dim.l + dx
				render.dim.r = render.dim.r + dx
				render.dim.b = render.dim.b + dy
				render.dim.t = render.dim.t + dy
				CorrectScreenPosition()
				RecalculateWorldCoordinates()
				RecalculateGroundTextureCoordinates()

				-- Update guishader blur dimensions
				UpdateGuishaderBlur()
			end

			return true
		end
	end

	-- Check for left+right mouse button combination for panning (if not already panning)
	-- Skip when minimized — panning makes no sense for the tiny button
	if
		not uiState.inMinMode
		and interactionState.leftMousePressed
		and interactionState.rightMousePressed
		and not interactionState.arePanning
		and mx >= render.dim.l
		and mx <= render.dim.r
		and my >= render.dim.b
		and my <= render.dim.t
	then
		-- Check if there's actual movement (not just mouse jitter)
		-- Threshold scales with resolution (~2px at 1080p, ~5px at 5K)
		local dragThreshold = math.max(2, math.floor(render.vsx / 500))
		if math.abs(dx) > dragThreshold or math.abs(dy) > dragThreshold then
			-- Cancel any ongoing operations
			if interactionState.areBuildDragging then
				interactionState.areBuildDragging = false
				interactionState.buildDragPositions = {}
			end
			if interactionState.areBoxSelecting then
				interactionState.areBoxSelecting = false
				interactionState.areBoxDeselecting = false
				if WG.SmartSelect_ClearReference then
					WG.SmartSelect_ClearReference()
				end
			end
			pools.CancelFormationDrag()

			-- Start panning (cancel player tracking if config allows, otherwise block)
			if interactionState.trackingPlayerID then
				if config.cancelPlayerTrackingOnPan then
					interactionState.trackingPlayerID = nil
					if ZoomOutToFullMapView() then
						return -- Minimap mode: return to full-map overview instead of panning
					end
				else
					return -- Don't pan when tracking player camera
				end
			end
			-- Don't pan when at minimum zoom in minimap mode
			if not IsAtMinimumZoom(cameraState.zoom) then
				interactionState.arePanning = true
				interactionState.areTracking = nil
				-- Cancel any ongoing smooth animation by setting target to current position
				cameraState.targetWcx = cameraState.wcx
				cameraState.targetWcz = cameraState.wcz
				cameraState.zoomToCursorActive = false
			end
		end
	end

	-- If middle mouse is pressed but not yet committed to a mode, check if moved
	if interactionState.middleMousePressed and not interactionState.arePanning then
		-- Check total distance from initial press point (not per-frame delta)
		-- Threshold scales with resolution (~5px at 1080p, ~13px at 5K)
		local dragThreshold = math.max(5, math.floor(render.vsx / 384))
		local totalDx = mx - interactionState.middleMousePressX
		local totalDy = my - interactionState.middleMousePressY
		if math.abs(totalDx) > dragThreshold or math.abs(totalDy) > dragThreshold then
			interactionState.middleMouseMoved = true
			-- Start the hold-drag (cancel player tracking if config allows, otherwise block)
			if interactionState.trackingPlayerID then
				if config.cancelPlayerTrackingOnPan then
					interactionState.trackingPlayerID = nil
					if ZoomOutToFullMapView() then
						return -- Minimap mode: return to full-map overview instead of panning
					end
				else
					return -- Don't pan when tracking player camera
				end
			end
			-- Fully zoomed out the drag moves the world camera, zoomed in it pans the view
			-- While the view is still zooming out (player tracking just ended) the drag waits for the full map
			local atMinimumZoom = IsAtMinimumZoom(cameraState.zoom)
			local toMinimumZoom = IsAtMinimumZoom(cameraState.targetZoom)
			if config.middleDragMovesCamera and atMinimumZoom and toMinimumZoom then
				Spring.SendCommands("track off") -- the engine's unit tracking would pull the camera back
				interactionState.worldCameraDragging = true
				interactionState.worldCameraEaseEnd = os.clock() + 0.2
				pools.DragWorldCamera(mx, my)
				return true
			elseif not atMinimumZoom and not toMinimumZoom then
				interactionState.arePanning = true
				interactionState.areTracking = nil
				-- Cancel any ongoing smooth animation by setting target to current position
				cameraState.targetWcx = cameraState.wcx
				cameraState.targetWcz = cameraState.wcz
				cameraState.zoomToCursorActive = false
			end
		end
	end

	-- Alt+Left drag for panning (but not when queuing buildings with shift)
	-- Skip if we're already doing minimize button drag
	if
		interactionState.leftMousePressed
		and alt
		and not interactionState.arePanning
		and not interactionState.minimizeButtonDragging
		and interactionState.minimizeButtonClickStartX == 0
		and mx >= render.dim.l
		and mx <= render.dim.r
		and my >= render.dim.b
		and my <= render.dim.t
	then
		-- Check if we're holding a build command with shift (queuing buildings)
		local _, cmdID = Spring.GetActiveCommand()
		local isBuildCommand = (cmdID and cmdID < 0)
		local isQueueingBuilds = (isBuildCommand and shift)

		-- Don't start panning if queuing buildings
		if not isQueueingBuilds then
			-- Check if there's actual movement (not just mouse jitter)
			if math.abs(dx) > 2 or math.abs(dy) > 2 then
				-- Cancel any ongoing operations
				if interactionState.areBuildDragging then
					interactionState.areBuildDragging = false
					interactionState.buildDragPositions = {}
				end
				if interactionState.areBoxSelecting then
					interactionState.areBoxSelecting = false
					interactionState.areBoxDeselecting = false
					-- Restore selection to what it was before box selection started
					if interactionState.selectionBeforeBox then
						Spring.SelectUnitArray(interactionState.selectionBeforeBox)
						interactionState.selectionBeforeBox = nil
					end
					if WG.SmartSelect_ClearReference then
						WG.SmartSelect_ClearReference()
					end
				end
				pools.CancelFormationDrag()
			end

			-- Start panning (cancel player tracking if config allows, otherwise block)
			if interactionState.trackingPlayerID then
				if config.cancelPlayerTrackingOnPan then
					interactionState.trackingPlayerID = nil
					if ZoomOutToFullMapView() then
						return -- Minimap mode: return to full-map overview instead of panning
					end
				else
					return -- Don't pan when tracking player camera
				end
			end
			-- Don't pan when at minimum zoom in minimap mode
			if not IsAtMinimumZoom(cameraState.zoom) then
				interactionState.arePanning = true
				interactionState.areTracking = nil
				-- Cancel any ongoing smooth animation by setting target to current position
				cameraState.targetWcx = cameraState.wcx
				cameraState.targetWcz = cameraState.wcz
				cameraState.zoomToCursorActive = false
			end
		end
	end

	if uiState.areResizing then
		local minSize = math.floor(config.minPanelSize * render.widgetScale)
		local maxSize = math.floor(render.vsy * config.maxPanelSizeVsy)

		-- Apply width constraint
		local currentWidth = render.dim.r - render.dim.l
		local newWidth = render.dim.r + dx - render.dim.l
		if newWidth >= minSize then
			-- Allow resize if within max, OR if shrinking toward max (window was oversized)
			if newWidth <= maxSize or newWidth < currentWidth then
				render.dim.r = render.dim.r + dx
				-- Clamp to maxSize if still above it after shrink
				if render.dim.r - render.dim.l > maxSize then
					render.dim.r = render.dim.l + maxSize
				end
			end
		end

		-- Apply height constraint
		local currentHeight = render.dim.t - render.dim.b
		local newHeight = render.dim.t - dy - render.dim.b
		if newHeight >= minSize then
			-- Allow resize if within max, OR if shrinking toward max (window was oversized)
			if newHeight <= maxSize or newHeight < currentHeight then
				render.dim.b = render.dim.b + dy
				-- Clamp to maxSize if still above it after shrink
				if render.dim.t - render.dim.b > maxSize then
					render.dim.b = render.dim.t - maxSize
				end
			end
		end

		CorrectScreenPosition()

		-- Update guishader blur dimensions
		UpdateGuishaderBlur()

		-- Clamp camera position to respect margin after resize
		local pipWidth, pipHeight = GetEffectivePipDimensions()

		-- Update dynamic min zoom so full map is visible at max zoom-out
		if isMinimapMode then
			-- Recalculate minimapModeMinZoom for the new PIP dimensions
			local rawW = render.dim.r - render.dim.l
			local rawH = render.dim.t - render.dim.b
			local is90 = false
			if render.minimapRotation then
				local rotDeg = math.abs(render.minimapRotation * 180 / math.pi) % 180
				if rotDeg > 45 and rotDeg < 135 then
					is90 = true
				end
			end
			local fzx = is90 and (rawH / mapInfo.mapSizeX) or (rawW / mapInfo.mapSizeX)
			local fzz = is90 and (rawW / mapInfo.mapSizeZ) or (rawH / mapInfo.mapSizeZ)
			minimapModeMinZoom = math.min(fzx, fzz)
			if cameraState.zoom < minimapModeMinZoom then
				cameraState.zoom = minimapModeMinZoom
				cameraState.targetZoom = minimapModeMinZoom
			end
		else
			-- Raw dimensions; CalculatePipModeMinZoom pairs pip axes with world axes (rotation-aware)
			local rawW = render.dim.r - render.dim.l
			local rawH = render.dim.t - render.dim.b
			pipModeMinZoom = CalculatePipModeMinZoom(rawW, rawH)
			if cameraState.zoom < pipModeMinZoom then
				cameraState.zoom = pipModeMinZoom
				cameraState.targetZoom = pipModeMinZoom
			end
		end

		local visibleWorldWidth = pipWidth / cameraState.zoom
		local visibleWorldHeight = pipHeight / cameraState.zoom

		cameraState.wcx = ClampCameraAxis(cameraState.wcx, visibleWorldWidth, mapInfo.mapSizeX, config.mapEdgeMargin)
		cameraState.wcz = ClampCameraAxis(cameraState.wcz, visibleWorldHeight, mapInfo.mapSizeZ, config.mapEdgeMargin)
		cameraState.targetWcx = cameraState.wcx
		cameraState.targetWcz = cameraState.wcz
		RecalculateWorldCoordinates()
		RecalculateGroundTextureCoordinates()
	elseif interactionState.areDragging then
		render.dim.l = render.dim.l + dx
		render.dim.r = render.dim.r + dx
		render.dim.b = render.dim.b + dy
		render.dim.t = render.dim.t + dy
		CorrectScreenPosition()
		RecalculateWorldCoordinates()
		RecalculateGroundTextureCoordinates()

		-- Update guishader blur dimensions
		UpdateGuishaderBlur()
	elseif interactionState.arePanning then
		-- In minimap mode at minimum zoom, don't allow panning - keep centered on map
		if IsAtMinimumZoom(cameraState.zoom) then
			cameraState.wcx = mapInfo.mapSizeX / 2
			cameraState.wcz = mapInfo.mapSizeZ / 2
			cameraState.targetWcx = cameraState.wcx
			cameraState.targetWcz = cameraState.wcz
			return
		end

		-- Pan the camera based on mouse movement (only if there's movement)
		if dx ~= 0 or dy ~= 0 then
			-- Get current minimap rotation (must fetch fresh)
			local minimapRotation = Spring.GetMiniMapRotation and Spring.GetMiniMapRotation() or 0

			-- Apply inverse rotation to mouse deltas if minimap is rotated
			local panDx, panDy = dx, dy
			if minimapRotation ~= 0 then
				local cosR = math.cos(-minimapRotation)
				local sinR = math.sin(-minimapRotation)
				panDx = dx * cosR - dy * sinR
				panDy = dx * sinR + dy * cosR
			end

			-- Calculate the visible world area at current zoom
			-- At 90/270 degrees, swap dimensions for correct panning limits
			local pipWidth = render.dim.r - render.dim.l
			local pipHeight = render.dim.t - render.dim.b
			local visibleWorldWidth = pipWidth / cameraState.zoom
			local visibleWorldHeight = pipHeight / cameraState.zoom

			if minimapRotation ~= 0 then
				local rotDeg = math.abs(minimapRotation * 180 / math.pi) % 180
				if rotDeg > 45 and rotDeg < 135 then
					visibleWorldWidth, visibleWorldHeight = visibleWorldHeight, visibleWorldWidth
				end
			end

			-- Apply panning with per-axis margin limits (using rotated deltas, centers on axis when view exceeds map)
			cameraState.wcx = ClampCameraAxis(
				cameraState.wcx - panDx / cameraState.zoom,
				visibleWorldWidth,
				mapInfo.mapSizeX,
				config.mapEdgeMargin
			)
			cameraState.wcz = ClampCameraAxis(
				cameraState.wcz + panDy / cameraState.zoom,
				visibleWorldHeight,
				mapInfo.mapSizeZ,
				config.mapEdgeMargin
			)
			cameraState.targetWcx, cameraState.targetWcz = cameraState.wcx, cameraState.wcz -- Panning updates instantly, not smoothly

			RecalculateWorldCoordinates()
			RecalculateGroundTextureCoordinates()

			-- Warp mouse back to center after processing movement
			local centerX = math.floor((render.dim.l + render.dim.r) / 2)
			local centerY = math.floor((render.dim.b + render.dim.t) / 2)
			Spring.WarpMouse(centerX, centerY)
			-- Reapply the current cursor to prevent it from disappearing after warp
			Spring.SetMouseCursor(Spring.GetMouseCursor())
		end
	elseif interactionState.areBoxSelecting then
		-- Update the end position of the box selection
		interactionState.boxSelectEndX = mx
		interactionState.boxSelectEndY = my

		-- Send live selection/deselection updates (throttled to ~30fps)
		local currentTime = os.clock()
		if (currentTime - interactionState.lastBoxSelectUpdate) > 0.033 then
			interactionState.lastBoxSelectUpdate = currentTime
			local unitsInBox = GetUnitsInBox(
				interactionState.boxSelectStartX,
				interactionState.boxSelectStartY,
				interactionState.boxSelectEndX,
				interactionState.boxSelectEndY
			)

			-- Always use SmartSelect_SelectUnits if available - it handles all modifier logic
			if WG.SmartSelect_SelectUnits then
				WG.SmartSelect_SelectUnits(unitsInBox)
			else
				-- Fallback to engine default if smart select is disabled
				local _, ctrl, _, shift = Spring.GetModKeyState()
				if ctrl then
					-- Deselect mode
					local currentSelection = Spring.GetSelectedUnits()
					local newSelection = {}
					local unitsToDeselect = {}
					local boxCount = #unitsInBox
					for i = 1, boxCount do
						unitsToDeselect[unitsInBox[i]] = true
					end
					local selectionCount = #currentSelection
					for i = 1, selectionCount do
						local unitID = currentSelection[i]
						if not unitsToDeselect[unitID] then
							newSelection[#newSelection + 1] = unitID
						end
					end
					Spring.SelectUnitArray(newSelection)
				else
					Spring.SelectUnitArray(unitsInBox, shift) -- shift = append mode
				end
			end
		end
	elseif interactionState.areFormationDragging then
		-- Still a click until the mouse has moved a few pixels: zoomed out, those are enough elmos to give orders
		if
			math.abs(mx - interactionState.formationDragStartX) > 5
			or math.abs(my - interactionState.formationDragStartY) > 5
		then
			interactionState.formationDragged = true
		end
		-- Add formation nodes as we drag
		if interactionState.formationDragged and WG.customformations and WG.customformations.AddFormationNode then
			if mx >= render.dim.l and mx <= render.dim.r and my >= render.dim.b and my <= render.dim.t then
				local wx, wz = PipToWorldCoords(mx, my)
				local wy = spFunc.GetGroundHeight(wx, wz)
				WG.customformations.AddFormationNode({ wx, wy, wz })

				-- After the first node is added, enable queuing for subsequent nodes
				-- (if shouldQueue is true - only for single unit selection)
				if interactionState.formationDragShouldQueue then
					WG.pipForceShift = true
					-- Path orders come at points 50 elmos apart: none yet while all are within 25 of the press
					local dx = wx - interactionState.formationStartWX
					local dz = wz - interactionState.formationStartWZ
					if dx * dx + dz * dz >= 25 * 25 then
						interactionState.formationPathDrawn = true
					end
				end
			end
		end
	elseif interactionState.areBuildDragging and not interactionState.arePanning then
		-- Update build drag positions (but not if we're panning)
		if mx >= render.dim.l and mx <= render.dim.r and my >= render.dim.b and my <= render.dim.t then
			local startWX, startWZ =
				PipToWorldCoords(interactionState.buildDragStartX, interactionState.buildDragStartY)
			local endWX, endWZ = PipToWorldCoords(mx, my)

			local _, cmdID = Spring.GetActiveCommand()
			if cmdID and cmdID < 0 then
				local buildDefID = -cmdID
				local alt, ctrl, meta, shift = Spring.GetModKeyState()

				interactionState.buildDragPositions =
					CalculateBuildDragPositions(startWX, startWZ, endWX, endWZ, buildDefID, alt, ctrl, shift)
			end
		end
	end
end

function widget:KeyRelease(key, mods, label, unicode, scanCode, actions)
	if miscState.apiInteractionLocked then
		return
	end
	-- When shift is released after issuing a command with shift held,
	-- clear the active command (matches engine behavior in the world view)
	if (key == 304 or key == 303) and interactionState.commandIssuedWithShift then
		interactionState.commandIssuedWithShift = false
		local _, cmdID = Spring.GetActiveCommand()
		if cmdID and cmdID ~= 0 then
			Spring.SetActiveCommand(0)
		end
	end

	-- When modifier keys change during build dragging, recalculate positions
	if interactionState.areBuildDragging then
		local mx, my = spFunc.GetMouseState()
		if mx >= render.dim.l and mx <= render.dim.r and my >= render.dim.b and my <= render.dim.t then
			local startWX, startWZ =
				PipToWorldCoords(interactionState.buildDragStartX, interactionState.buildDragStartY)
			local endWX, endWZ = PipToWorldCoords(mx, my)

			local _, cmdID = Spring.GetActiveCommand()
			if cmdID and cmdID < 0 then
				local buildDefID = -cmdID
				local alt, ctrl, meta, shift = Spring.GetModKeyState()

				interactionState.buildDragPositions =
					CalculateBuildDragPositions(startWX, startWZ, endWX, endWZ, buildDefID, alt, ctrl, shift)
			end
		end
	end
end

function widget:MouseRelease(mx, my, mButton)
	if miscState.apiInteractionLocked then
		return
	end
	if Spring.IsGUIHidden() then
		pools.CancelFormationDrag()
		return
	end
	if mButton == 1 and miscState.hist.dragging then
		return miscState.hist.HandleRelease()
	end
	-- Handle world camera drag release (leftButtonPansCamera mode)
	if mButton == 1 and interactionState.worldCameraDragging then
		interactionState.worldCameraDragging = false
		return true
	end

	-- Handle pip-minimap drag release
	if mButton == 1 and interactionState.pipMinimapDragging then
		interactionState.pipMinimapDragging = false
		return true
	end

	-- Handle minimize button click/drag release (ALT+click to minimize, ALT/middle drag to move)
	if (mButton == 1 or mButton == 2) and interactionState.minimizeButtonClickStartX ~= 0 then
		local dragThreshold = 8 -- Pixels before considering it a drag
		local dragDistX = math.abs(mx - interactionState.minimizeButtonClickStartX)
		local dragDistY = math.abs(my - interactionState.minimizeButtonClickStartY)
		local wasClick = dragDistX <= dragThreshold and dragDistY <= dragThreshold

		-- Reset drag state
		interactionState.minimizeButtonClickStartX = 0
		interactionState.minimizeButtonClickStartY = 0
		interactionState.minimizeButtonDragging = false

		-- If it was a click (not a drag) with left mouse, trigger minimize or maximize
		-- Middle mouse click does nothing (just drag to move)
		if wasClick and mButton == 1 and not uiState.isAnimating then
			if uiState.inMinMode then
				-- Maximize (we were in minimized mode)
				StartMaximizeAnimation()
				interactionState.isMouseOverPip = false
			else
				-- Minimize (we were in maximized mode)
				StartMinimizeAnimation()
			end
		end
		return -- Don't process further
	end

	-- Store panning state BEFORE we modify it
	local wasPanning = interactionState.arePanning

	-- Stop panning if either left or right button is released (check BEFORE updating states)
	if
		interactionState.arePanning
		and not interactionState.panToggleMode
		and not interactionState.middleMousePressed
		and (mButton == 1 or mButton == 3)
	then
		-- Only stop if we were panning with left+right buttons (not middle mouse)
		-- After releasing one button, the other should still be pressed for continued panning
		local otherButtonStillPressed = false
		if mButton == 1 and interactionState.rightMousePressed then
			otherButtonStillPressed = true
		elseif mButton == 3 and interactionState.leftMousePressed then
			otherButtonStillPressed = true
		end

		if not otherButtonStillPressed then
			interactionState.arePanning = false
		end
	end

	-- Handle single left-click on empty space when using left-button panning mode
	-- Must do this AFTER panning stops but BEFORE we clear button states
	-- In panning mode, no box selection is started, so we need to handle deselection here
	if
		mButton == 1
		and mx >= render.dim.l
		and mx <= render.dim.r
		and my >= render.dim.b
		and my <= render.dim.t
		and not uiState.inMinMode
		and IsLeftClickPanActive()
	then
		-- Check if this was a very short click (indicating panning was not actually used to pan)
		local minDragDistance = 5
		local dragDistX = math.abs(mx - interactionState.panStartX)
		local dragDistY = math.abs(my - interactionState.panStartY)
		local wasShortClick = dragDistX <= minDragDistance and dragDistY <= minDragDistance

		-- Check if we WERE in panning mode (we stored this before it was cleared)
		-- This handles clicks that started panning but didn't actually pan
		if wasShortClick and wasPanning then
			-- This was just a single click that started panning but didn't actually pan
			-- Check if we clicked on a unit
			local wx, wz = PipToWorldCoords(mx, my)
			local uID = GetUnitAtPoint(wx, wz)

			if uID then
				-- Clicked on a unit - select it
				local alt, ctrl, meta, shift = Spring.GetModKeyState()
				if ctrl then
					-- Ctrl+click: toggle selection
					if spFunc.IsUnitSelected(uID) then
						local currentSelection = Spring.GetSelectedUnits()
						local newSelection = {}
						for i = 1, #currentSelection do
							if currentSelection[i] ~= uID then
								newSelection[#newSelection + 1] = currentSelection[i]
							end
						end
						Spring.SelectUnitArray(newSelection)
					else
						Spring.SelectUnitArray({ uID }, true)
					end
				elseif shift then
					-- Shift+click: add to selection
					Spring.SelectUnitArray({ uID }, true)
				else
					-- Normal click: select only this unit
					Spring.SelectUnitArray({ uID }, false)
				end
			else
				-- Clicked empty space - deselect unless shift is held
				local _, _, _, shift = Spring.GetModKeyState()
				if not shift then
					Spring.SelectUnitArray({})
				end
			end

			-- Mark that we handled the click so box selection doesn't process it again
			interactionState.clickHandledInPanMode = true
		end
	end

	-- Track mouse button states for left+right panning (update AFTER checking panning state)
	if mButton == 1 then
		interactionState.leftMousePressed = false
	elseif mButton == 3 then
		interactionState.rightMousePressed = false
	end

	-- Skip box selection if we already handled this click in panning mode
	if interactionState.clickHandledInPanMode then
		interactionState.clickHandledInPanMode = false
		return
	end

	if interactionState.areBoxSelecting then
		-- Complete the box selection
		local minDragDistance = 5 -- Minimum pixels to consider it a drag vs a click
		local dragDistX = math.abs(interactionState.boxSelectEndX - interactionState.boxSelectStartX)
		local dragDistY = math.abs(interactionState.boxSelectEndY - interactionState.boxSelectStartY)

		if dragDistX > minDragDistance or dragDistY > minDragDistance then
			-- It's a drag - get units in the box
			local unitsInBox = GetUnitsInBox(
				interactionState.boxSelectStartX,
				interactionState.boxSelectStartY,
				interactionState.boxSelectEndX,
				interactionState.boxSelectEndY
			)

			if interactionState.areBoxDeselecting then
				-- Final deselection - remove units in box from current selection
				local currentSelection = Spring.GetSelectedUnits()
				local newSelection = {}
				-- Create a set for fast lookup of units to deselect
				local unitsToDeselect = {}
				for i = 1, #unitsInBox do
					unitsToDeselect[unitsInBox[i]] = true
				end
				-- Keep only units not in the deselection box
				for i = 1, #currentSelection do
					local unitID = currentSelection[i]
					if not unitsToDeselect[unitID] then
						newSelection[#newSelection + 1] = unitID
					end
				end
				Spring.SelectUnitArray(newSelection)
			else
				-- Regular selection
				if WG.SmartSelect_SelectUnits then
					WG.SmartSelect_SelectUnits(unitsInBox)
				else
					-- Fallback if smart select is not available
					local _, _, _, shift = Spring.GetModKeyState()
					if #unitsInBox > 0 then
						Spring.SelectUnitArray(unitsInBox, shift)
					else
						-- No units in box - clear selection unless shift is held
						if not shift then
							Spring.SelectUnitArray({})
						end
					end
				end
			end
		else
			-- It's a click - check if we clicked on a unit
			local wx, wz = PipToWorldCoords(mx, my)
			local uID = GetUnitAtPoint(wx, wz)
			if uID then
				local alt, ctrl, meta, shift = Spring.GetModKeyState()
				if ctrl then
					-- Ctrl+click: toggle selection (add if not selected, remove if selected)
					if spFunc.IsUnitSelected(uID) then
						-- Deselect it
						local currentSelection = Spring.GetSelectedUnits()
						local newSelection = {}
						for i = 1, #currentSelection do
							if currentSelection[i] ~= uID then
								newSelection[#newSelection + 1] = currentSelection[i]
							end
						end
						Spring.SelectUnitArray(newSelection)
					else
						-- Add to selection
						Spring.SelectUnitArray({ uID }, true)
					end
				elseif shift then
					-- Shift+click: add to selection
					Spring.SelectUnitArray({ uID }, true)
				else
					-- Normal click without modifier: select only this unit (replace selection)
					Spring.SelectUnitArray({ uID }, false)
				end
			else
				-- Clicked empty space - deselect unless shift is held
				local _, _, _, shift = Spring.GetModKeyState()
				if not shift then
					Spring.SelectUnitArray({})
				end
			end
		end

		interactionState.areBoxSelecting = false
		interactionState.areBoxDeselecting = false
		-- Clear saved selection since box selection completed normally
		interactionState.selectionBeforeBox = nil
		-- Clear reference selection for smart select
		if WG.SmartSelect_ClearReference then
			WG.SmartSelect_ClearReference()
		end
	elseif interactionState.areAreaDragging then
		-- Complete area command drag
		local minDragDistance = 5 -- Minimum pixels to consider it a drag
		local dragDistX = math.abs(mx - interactionState.areaCommandStartX)
		local dragDistY = math.abs(my - interactionState.areaCommandStartY)

		if mx >= render.dim.l and mx <= render.dim.r and my >= render.dim.b and my <= render.dim.t then
			local wx, wz = PipToWorldCoords(mx, my)
			local startWX, startWZ =
				PipToWorldCoords(interactionState.areaCommandStartX, interactionState.areaCommandStartY)
			local _, cmdID = Spring.GetActiveCommand()

			if cmdID and cmdID > 0 then
				-- Calculate radius in world coordinates
				local dx = wx - startWX
				local dz = wz - startWZ
				local radius = math.sqrt(dx * dx + dz * dz)

				if dragDistX > minDragDistance or dragDistY > minDragDistance then
					-- It's a drag - issue area command with radius
					IssueCommandAtPoint(cmdID, startWX, startWZ, false, false, radius)
				else
					-- It's a click - issue single command without radius
					local targetID = interactionState.areaDefaultTarget
					if targetID and not pools.TargetExists(targetID) then
						targetID = nil
					end
					IssueCommandAtPoint(cmdID, startWX, startWZ, false, false, nil, targetID)
				end

				interactionState.areaCommandIsTemporary = false
				local _, _, _, shift = Spring.GetModKeyState()
				if not shift then
					Spring.SetActiveCommand(0)
				else
					interactionState.commandIssuedWithShift = true
				end
			end
		end

		pools.CancelLoadDrag() -- released outside the PIP
		interactionState.areAreaDragging = false
	elseif interactionState.areFormationDragging then
		-- End formation drag
		-- Check if it was a short click vs an actual drag (the last MouseMove before this can be missing)
		local isClick = not interactionState.formationDragged
			and math.abs(mx - interactionState.formationDragStartX) <= 5
			and math.abs(my - interactionState.formationDragStartY) <= 5

		local finalPos = nil
		if mx >= render.dim.l and mx <= render.dim.r and my >= render.dim.b and my <= render.dim.t then
			local wx, wz = PipToWorldCoords(mx, my)
			finalPos = { wx, spFunc.GetGroundHeight(wx, wz), wz }
		end

		-- Back on the unit or wreck it started from, a drag is no formation either, unless a single unit may have
		-- its path orders by now
		local targetID = interactionState.formationDefaultTarget
		local isOnTarget = targetID
			and finalPos
			and not interactionState.formationPathDrawn
			and GetIDAtPoint(finalPos[1], finalPos[3]) == targetID

		local hasFormations = WG.customformations and WG.customformations.EndFormation
		if isClick or isOnTarget or not hasFormations then
			pools.CancelFormationDrag()
			pools.IssueRightClick()
		else
			-- Add final position if still within PIP bounds
			local formationHandled = WG.customformations.EndFormation(finalPos)
			local _, _, _, shift = Spring.GetModKeyState()
			if not shift then
				Spring.SetActiveCommand(0)
			elseif formationHandled then
				interactionState.commandIssuedWithShift = true
			end
			pools.CancelFormationDrag()
		end
	elseif interactionState.areBuildDragging then
		-- End build drag - issue all build commands
		local minDragDistance = 5
		local dragDistX = math.abs(mx - interactionState.buildDragStartX)
		local dragDistY = math.abs(my - interactionState.buildDragStartY)
		local isDrag = dragDistX > minDragDistance or dragDistY > minDragDistance

		local _, cmdID = Spring.GetActiveCommand()
		if cmdID and cmdID < 0 then
			local alt, ctrl, meta, shift = Spring.GetModKeyState()

			if isDrag and #interactionState.buildDragPositions > 0 then
				-- Issue build commands for all positions (force queue for multiple commands)
				for i = 1, #interactionState.buildDragPositions do
					local pos = interactionState.buildDragPositions[i]
					IssueCommandAtPoint(cmdID, pos.wx, pos.wz, false, true)
				end
			else
				-- Just a click, issue single command (no forced queue)
				local wx, wz = PipToWorldCoords(mx, my)
				IssueCommandAtPoint(cmdID, wx, wz, false, false)
			end

			if not shift then
				Spring.SetActiveCommand(0)
			else
				interactionState.commandIssuedWithShift = true
			end
		end

		interactionState.areBuildDragging = false
		interactionState.buildDragPositions = {}
	end

	uiState.areResizing = false
	interactionState.areDragging = false

	-- Handle middle mouse release
	if mButton == 2 then
		if interactionState.middleMousePressed then
			-- Middle mouse was pressed in our window
			-- Check if it was a click (not a drag) - if so, teleport world camera
			local wasClick = not interactionState.middleMouseMoved

			if wasClick and config.middleClickTeleport then
				-- Convert click position to world coordinates
				local wx, wz = PipToWorldCoords(interactionState.middleMousePressX, interactionState.middleMousePressY)
				local groundHeight = spFunc.GetGroundHeight(wx, wz) or 0

				-- Get current camera state
				local curCamState = Spring.GetCameraState()
				if curCamState then
					-- Set position
					curCamState.px = wx
					curCamState.pz = wz

					-- Calculate zoom level for teleport
					local targetZoom
					local adjustZoom = true

					if isMinimapMode then
						-- In minimap mode, preserve current camera zoom but apply offset and limits
						-- Get current world camera zoom equivalent from height/dist
						local referenceHeight = 1200 -- At zoom 1.0
						local currentHeight = curCamState.height or curCamState.dist or 2000
						local currentZoom = referenceHeight / currentHeight

						-- Clamp to min/max bounds
						targetZoom = math.max(
							config.minimapMiddleClickZoomMin,
							math.min(config.minimapMiddleClickZoomMax, currentZoom)
						)

						-- Only adjust if actually changed
						if math.abs(targetZoom - currentZoom) < 0.01 then
							adjustZoom = false
						end
					else
						-- Calculate world camera zoom based on PIP zoom
						-- PIP zoom is in range [zoomMin, zoomMax], higher = more zoomed in
						-- World camera height: higher height = more zoomed out
						local pipZoom = cameraState.zoom
						-- Apply zoom offset (slightly more zoomed out than PIP)
						targetZoom = pipZoom - config.middleClickZoomOffset

						-- Clamp to configured bounds
						targetZoom =
							math.max(config.middleClickZoomMin, math.min(config.middleClickZoomMax, targetZoom))
					end

					-- Only adjust height/dist if needed
					if adjustZoom then
						-- Convert zoom to camera height/dist: height = referenceHeight / zoom
						-- Reference: at zoom 0.5, height is ~2400 elmos (typical gameplay view)
						local referenceHeight = 1200 -- At zoom 1.0
						local targetHeight = referenceHeight / targetZoom

						-- Set height/dist based on camera type
						-- TA camera uses "height", Spring camera uses "dist"
						if curCamState.name == "ta" or curCamState.name == "ov" then
							curCamState.height = targetHeight
						elseif curCamState.name == "spring" then
							curCamState.dist = targetHeight
						else
							-- For other cameras (free, etc), try both
							curCamState.height = targetHeight
							curCamState.dist = targetHeight
						end
					end

					Spring.SetCameraState(curCamState, 0.2)
				else
					-- Fallback: just move camera target without zoom change
					Spring.SetCameraTarget(wx, groundHeight, wz, 0.2)
				end
			end

			-- Stop panning, or dragging the world camera
			interactionState.arePanning = false
			if not wasClick then
				interactionState.worldCameraDragging = false
			end
			interactionState.middleMousePressed = false
			interactionState.middleMouseMoved = false
			interactionState.middleMousePressX = 0
			interactionState.middleMousePressY = 0
		elseif interactionState.panToggleMode then
			-- Middle mouse released while in toggle mode (click was outside our window) - ignore
		end
	end

	-- Only stop panning from left button if not in toggle mode AND using leftButtonPansCamera mode
	-- (Don't interfere with left+right button panning which handles its own cleanup above)
	if
		interactionState.arePanning
		and not interactionState.panToggleMode
		and not interactionState.middleMousePressed
		and IsLeftClickPanActive()
		and mButton == 1
	then
		interactionState.arePanning = false
	end

	interactionState.areIncreasingZoom = false
	interactionState.areDecreasingZoom = false
end
