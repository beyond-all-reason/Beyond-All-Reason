---
--- The areas CameraShowsArea waits for, between synced code and the players' cameras: synced code
--- publishes their shapes and keeps who has each in view, api_mission_camera_areas.lua reports each view.
---

local PREFIX = "MissionCameraArea:"
local PATTERN = "^" .. PREFIX .. "(%d+):([01])$"
local AREAS_PARAM = "missionCameraAreas"

local RIM_POINTS = 8
-- Pushed out so the polygon through them holds the whole circle.
local RIM_SCALE = 1 / math.cos(math.pi / RIM_POINTS)

---@class CameraAreaView
---@field players table<integer, true> the playing players whose camera has the area in view
---@field since integer? the frame the area came into view, nil while out of view

-- In the order the clients number them.
local areas = {} ---@type (string|table)[]
local views = {} ---@type CameraAreaView[]
local viewOfArea = {} ---@type table<string|table, CameraAreaView>
local viewOfCondition = {} ---@type table<table, CameraAreaView>
-- The time in view each condition last fired for, as the frame it began.
local firedFor = {} ---@type table<table, integer>
local publishedAreas ---@type string?

---@param areaIndex integer the area's place in the list
---@param inView boolean
---@return string message the Lua rules message that carries the change
local function message(areaIndex, inView)
	return PREFIX .. areaIndex .. ":" .. (inView and "1" or "0")
end

---@param luaRulesMessage string
---@return integer? areaIndex nil for a message that carries no camera area
---@return boolean? inView
local function read(luaRulesMessage)
	local areaIndex, inView = luaRulesMessage:match(PATTERN)
	if areaIndex then
		return tonumber(areaIndex), inView == "1"
	end
end

---The ground points that are all on screen when the whole area is.
---@param area table a rectangle { x1, z1, x2, z2 } or circle { x, z, radius }
---@return number[] points x1, z1, x2, z2, ...
local function getAreaPoints(area)
	if area.x1 then
		return { area.x1, area.z1, area.x2, area.z1, area.x2, area.z2, area.x1, area.z2 }
	end
	local points = { area.x, area.z }
	local radius = area.radius * RIM_SCALE
	for i = 1, RIM_POINTS do
		local angle = 2 * math.pi * i / RIM_POINTS
		points[#points + 1] = area.x + radius * math.cos(angle)
		points[#points + 1] = area.z + radius * math.sin(angle)
	end
	return points
end

local function isPlaying(playerID)
	local _, active, spectator = Spring.GetPlayerInfo(playerID, false)
	return active and not spectator
end

-- An area stays in view until a frame ends in which no player's camera shows it.
local function setInView(view, playerID, inView)
	if inView then
		view.players[playerID] = true
		view.since = view.since or Spring.GetGameFrame()
	else
		view.players[playerID] = nil
	end
end

local function endLostViews()
	for _, view in ipairs(views) do
		if next(view.players) == nil then
			view.since = nil
		end
	end
end

---Conditions that wait for the same area share its view.
---@param condition table
---@param area string|table
local function watch(condition, area)
	local view = viewOfArea[area]
	if not view then
		view = { players = {} }
		areas[#areas + 1] = area
		views[#views + 1] = view
		viewOfArea[area] = view
	end
	viewOfCondition[condition] = view
end

---@param condition table
---@return boolean pending the condition's area is in view and the condition has not fired for it yet
local function isViewPending(condition)
	local since = viewOfCondition[condition].since
	return since ~= nil and firedFor[condition] ~= since
end

---@param condition table
local function setViewFired(condition)
	firedFor[condition] = viewOfCondition[condition].since
end

---Takes a player's camera report; false for a message that is not one.
---@param luaRulesMessage string
---@param playerID integer
---@return boolean
local function receive(luaRulesMessage, playerID)
	local areaIndex, inView = read(luaRulesMessage)
	if not areaIndex then
		return false
	end
	local view = views[areaIndex]
	if view and isPlaying(playerID) then
		setInView(view, playerID, inView)
	end
	return true
end

-- Named areas change shape, and players leave or start spectating without a report: both are
-- caught up on here.
local function update()
	if not areas[1] then
		return
	end
	local resolveArea = GG["MissionAPI"].Modules.Areas.ResolveArea
	local shapes = {}
	for areaIndex, area in ipairs(areas) do
		shapes[areaIndex] = resolveArea(area) or false
	end
	local encoded = Json.encode(shapes)
	if encoded ~= publishedAreas then
		publishedAreas = encoded
		Spring.SetGameRulesParam(AREAS_PARAM, encoded)
	end
	for _, view in ipairs(views) do
		for playerID in pairs(view.players) do
			if not isPlaying(playerID) then
				setInView(view, playerID, false)
			end
		end
	end
end

return {
	-- Game rules param: the shapes as a JSON list, `false` for an area name that has no area.
	AreasParam = AREAS_PARAM,
	UpdateIntervalFrames = math.floor(0.5 * Game.gameSpeed),

	Message = message,
	GetAreaPoints = getAreaPoints,

	Watch = watch,
	Receive = receive,
	Update = update,
	EndLostViews = endLostViews,
	IsViewPending = isViewPending,
	SetViewFired = setViewFired,
}
