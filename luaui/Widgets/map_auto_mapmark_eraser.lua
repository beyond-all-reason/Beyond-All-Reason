local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Auto mapmark eraser",
		desc = "Erases points after a period of time.",
		author = "Shaman, Floris",
		date = "24 Sept 2022",
		license = "",
		layer = 0,
		enabled = true,
	}
end

local mathFloor = math.floor

-- Spring.MarkerErasePosition takes every mark within this distance, whoever placed it and however new it is
local ERASE_RADIUS = 100
-- A mark waits for newer ones nearby, but at most this many erase times (a spot pinged on and on)
local MAX_POSTPONEMENT = 2

local eraseTime = 60
local frame = Spring.GetGameFrame()
local pointsToErase = {} -- [frame] = { { x, y, z, playerID, due = frame, spec = placed by a spectator }, ... }
---@type table<number, table?>
local cells = {} -- the same points by position
local recentlyErased = {}
local erasing = false

local function getCellKey(cx, cz)
	return cx * 10000 + cz
end

local function isSpectator(playerID)
	local _, _, spec = Spring.GetPlayerInfo(playerID, false)
	return spec == true
end

local function addPoint(point, eraseFrame)
	local points = pointsToErase[eraseFrame]
	if points then
		points[#points + 1] = point
	else
		pointsToErase[eraseFrame] = { point }
	end
end

local function addToCell(point)
	local key = getCellKey(mathFloor(point[1] / ERASE_RADIUS), mathFloor(point[3] / ERASE_RADIUS))
	local cell = cells[key]
	if cell then
		cell[#cell + 1] = point
	else
		cells[key] = { point }
	end
end

-- An erase only takes marks of its sender's side (spectators or players), or all of them when spec is nil
local function isTakenBy(point, x, z, spec)
	local dx, dz = point[1] - x, point[3] - z
	return dx * dx + dz * dz < ERASE_RADIUS * ERASE_RADIUS and (spec == nil or point.spec == spec)
end

-- The frame the newest mark that would be erased along at this position is due, if that is still to come
local function getNewerDueFrame(x, z, spec, currentFrame)
	local cx, cz = mathFloor(x / ERASE_RADIUS), mathFloor(z / ERASE_RADIUS)
	local newest ---@type number?
	for ix = cx - 1, cx + 1 do
		for iz = cz - 1, cz + 1 do
			local cell = cells[getCellKey(ix, iz)]
			if cell then
				for i = 1, #cell do
					local point = cell[i]
					if point.due > (newest or currentFrame) and isTakenBy(point, x, z, spec) then
						newest = point.due
					end
				end
			end
		end
	end
	return newest
end

local function forgetErased(x, z, spec)
	local cx, cz = mathFloor(x / ERASE_RADIUS), mathFloor(z / ERASE_RADIUS)
	for ix = cx - 1, cx + 1 do
		for iz = cz - 1, cz + 1 do
			local key = getCellKey(ix, iz)
			local cell = cells[key]
			if cell then
				local kept = {}
				for i = 1, #cell do
					local point = cell[i]
					if point.erased or isTakenBy(point, x, z, spec) then
						point.erased = true
					else
						kept[#kept + 1] = point
					end
				end
				cells[key] = kept[1] and kept or nil
			end
		end
	end
end

function widget:Initialize()
	WG.autoeraser = {}
	WG.autoeraser.getEraseTime = function()
		return eraseTime
	end
	WG.autoeraser.setEraseTime = function(value)
		eraseTime = value
	end
	WG.autoeraser.getRecentlyErased = function(value) -- so mapmarks fx widget can call this and won't activate on auto erasing
		return recentlyErased
	end
	WG.autoeraser.isErasing = function() -- true while our own erase is dispatched to MapDrawCmd
		return erasing
	end
end

function widget:MapDrawCmd(playerID, cmdType, px, py, pz, arg1, arg2, arg3, arg4) -- cmdType can be 'erase', 'point', or 'line', arg1 is the text or line length(?)
	if cmdType == "erase" then
		-- our own erases are forgotten in GameFrame
		if not erasing then
			forgetErased(px, pz, isSpectator(playerID))
		end
	-- ignored players' marks are never drawn, erasing there would only clear other marks nearby
	elseif not (WG.ignoreList and WG.ignoreList.isPlayerIgnored(playerID)) then
		local f = frame + (eraseTime * 30)
		local point = { px, py, pz, playerID, due = f, spec = isSpectator(playerID) }
		addPoint(point, f)
		addToCell(point)
	end
end

function widget:GameFrame(f)
	frame = f
	local points = pointsToErase[f]
	if points then
		pointsToErase[f] = nil
		for i = 1, #points do
			local point = points[i]
			if not point.erased then
				local x, y, z, playerID = point[1], point[2], point[3], point[4]
				local spec
				if not Spring.GetSpectatingState() then -- as a spectator we erase the marks of both
					spec = point.spec
					-- the engine goes by the sender's current side: an ally who died since no longer matches his own marks
					if isSpectator(playerID) ~= spec then
						playerID = Spring.GetLocalPlayerID()
					end
				end
				local lastFrame = point.due + MAX_POSTPONEMENT * eraseTime * 30
				local newerDueFrame = f < lastFrame and getNewerDueFrame(x, z, spec, f)
				if newerDueFrame then
					addPoint(point, math.min(newerDueFrame, lastFrame))
				else
					erasing = true
					Spring.MarkerErasePosition(x, y, z, nil, true, playerID, true)
					erasing = false
					point.erased = true
					forgetErased(x, z, spec)
					recentlyErased[#recentlyErased + 1] = { f, x, y, z }
				end
			end
		end
	end
	if f % 30 == 0 then
		local newRecentlyErased = {}
		for i, params in ipairs(recentlyErased) do
			if params[1] + 10 > f then
				newRecentlyErased[#newRecentlyErased + 1] = params
			end
		end
		recentlyErased = newRecentlyErased
	end
end

function widget:GetConfigData()
	return {
		eraseTime = eraseTime,
		pointsToErase = pointsToErase,
		version = 1,
	}
end

function widget:SetConfigData(data)
	if data.version and data.eraseTime ~= nil then
		eraseTime = data.eraseTime
	end
	if data.pointsToErase ~= nil and Spring.GetGameFrame() > 0 then
		pointsToErase, cells = {}, {}
		for f, points in pairs(data.pointsToErase) do
			for _, point in ipairs(points) do
				if not point.erased then
					-- older configs only have the position and the player
					point.due = point.due or f
					if point.spec == nil then
						point.spec = isSpectator(point[4])
					end
					addPoint(point, f)
					addToCell(point)
				end
			end
		end
	end
end

function widget:ClearMapMarks()
	pointsToErase = {}
	cells = {}
	recentlyErased = {}
end
