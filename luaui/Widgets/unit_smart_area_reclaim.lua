--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--
--  file:    unit_smart_area_reclaim.lua
--  brief:   Area reclaims only metal or energy depending on the center feature
--  original author: Ryan Hileman
--
--  Copyright (C) 2010.
--  Public Domain.
--
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Smart Area Reclaim",
		desc = "Area reclaims only metal or energy depending on the center feature",
		author = "aegis",
		date = "Jun 25, 2010",
		license = "Public Domain",
		layer = 0,
		enabled = true,
	}
end

-- Localized Spring API for performance
local spGetGameFrame = Spring.GetGameFrame

local maxOrdersCheck = 100 -- max amount of orders to check for duplicate orders on units
local maxReclaimOrders = 1000 -- max amount of orders to issue at once

local maxUnits = Game.maxUnits
local GetSelectedUnits = Spring.GetSelectedUnits
local GetUnitDefID = Spring.GetUnitDefID
local GetUnitCommands = Spring.GetUnitCommands
local GetUnitPosition = Spring.GetUnitPosition
local GetFeaturePosition = Spring.GetFeaturePosition
local GetFeatureResources = Spring.GetFeatureResources
local GiveOrderToUnit = Spring.GiveOrderToUnit

local WorldToScreenCoords = Spring.WorldToScreenCoords
local TraceScreenRay = Spring.TraceScreenRay

local sort = table.sort

local RECLAIM = CMD.RECLAIM
local MOVE = CMD.MOVE
local INSERT = CMD.INSERT
local OPT_SHIFT = CMD.OPT_SHIFT
local OPT_ALT = CMD.OPT_ALT

local abs = math.abs
local sqrt = math.sqrt
local atan2 = math.atan2

local gameStarted

local mapSize = math.max(Game.mapSizeX, Game.mapSizeZ)
local reclaimOrders = {}

local unitCanReclaim = {}
local unitCanMove = {}
local unitBuildDistance = {}
for udefID, def in ipairs(UnitDefs) do
	if def.canReclaim then
		unitCanReclaim[udefID] = true
		unitCanMove[udefID] = def.canMove
		unitBuildDistance[udefID] = def.buildDistance
	end
end

local function maybeRemoveSelf()
	if Spring.GetSpectatingState() and (spGetGameFrame() > 0 or gameStarted) then
		widgetHandler:RemoveWidget()
	end
end

function widget:GameStart()
	gameStarted = true
	maybeRemoveSelf()
end

function widget:PlayerChanged()
	maybeRemoveSelf()
end

function widget:Initialize()
	if Spring.IsReplay() or spGetGameFrame() > 0 then
		maybeRemoveSelf()
	end
end

-- appends one unit's items to tList, each time the one closest to the previous; empties rList
local function tsp(rList, tList)
	local dx, dz = 0, 0

	for count = #rList, 1, -1 do
		local closestDist
		local closestIndex

		for i = 1, count do
			local item = rList[i]
			local dist = abs(item[1] - dx) + abs(item[2] - dz)
			if closestDist == nil or dist < closestDist then
				closestDist = dist
				closestIndex = i
			end
		end

		local closestItem = rList[closestIndex]
		dx, dz = closestItem[1], closestItem[2]
		tList[#tList + 1] = closestItem
		rList[closestIndex] = rList[count]
		rList[count] = nil
	end
end

local function stationary(rList)
	local sList = {}
	local sKeys = {}
	local sKeysCount = 0
	for i = 1, #rList do
		local item = rList[i]
		local dx, dz = item[1], item[2]

		local theta = atan2(dx, dz)
		local values = sList[theta]
		if not values then
			sKeysCount = sKeysCount + 1
			sKeys[sKeysCount] = theta
			sList[theta] = { item }
		else
			values[#values + 1] = item
		end
	end

	local oList = {}
	local oListCount = 0
	sort(sKeys)
	for i = 1, #sKeys do
		local theta = sKeys[i]
		local values = sList[theta]
		for j = 1, #values do
			oListCount = oListCount + 1
			oList[oListCount] = values[j]
		end
	end
	return oList
end

local function issue(rList, shift, meta)
	local opts = {}
	local insertPos = {}

	for i = 1, #rList do
		local item = rList[i]
		local uid, fid = item[3], item[4]

		if meta then
			-- insert at the front of the queue, keeping the order computed above
			local pos = insertPos[uid] or 0
			GiveOrderToUnit(uid, INSERT, { pos, RECLAIM, 0, fid + maxUnits }, OPT_ALT)
			insertPos[uid] = pos + 1
		else
			local opt = {}
			if opts[uid] ~= nil or shift then
				opt = OPT_SHIFT
			end

			GiveOrderToUnit(uid, RECLAIM, { fid + maxUnits }, opt)
			opts[uid] = 1
		end
	end
end

-- we use the previous unit loop iterating on cmds to store reclaim orders
-- and return cmds for its original usage
local function storeReclaimOrders(uid)
	local cmds = GetUnitCommands(uid, maxOrdersCheck)

	reclaimOrders[uid] = {}
	local reclaimOrdersCount = 0

	for _, order in pairs(cmds) do
		if order.id == RECLAIM then
			reclaimOrdersCount = reclaimOrdersCount + 1
			reclaimOrders[uid][reclaimOrdersCount] = order.params[1]
		end
	end

	return cmds
end

local function checkNoDuplicateOrder(uid, fid)
	local orderParam = fid + maxUnits

	for _, reclaimParam in pairs(reclaimOrders[uid] or {}) do
		if reclaimParam == orderParam then
			return false
		end
	end

	return true
end

function widget:CommandNotify(id, params, options)
	-- early exit if criteria does not match
	if id ~= RECLAIM then
		return false
	end
	if not params[4] then
		return false
	end

	local x, y, z, r = params[1], params[2], params[3], params[4]

	if r > mapSize / 4 then
		Spring.Log(widget.GetInfo().name, LOG.WARNING, "Smart reclaim area is too large, limiting size")
		r = math.floor(mapSize / 4)
	end

	local mx, my = WorldToScreenCoords(x, y, z)
	local type, originFeatureId = TraceScreenRay(mx, my)

	if type ~= "feature" then
		return false
	end

	local commandHeight = Spring.GetGroundHeight(x, z)

	local mobiles, stationaries = {}, {}

	local rUnits = {} ---@type table<integer, table>
	local rUnitsCount = 0
	local sUnits = GetSelectedUnits()

	-- clear reclaim orders cache
	reclaimOrders = {}

	for i = 1, #sUnits do
		local uid = sUnits[i]
		local udid = GetUnitDefID(uid)
		if unitCanReclaim[udid] then
			if not unitCanMove[udid] then
				stationaries[uid] = unitBuildDistance[udid]
			else
				mobiles[uid] = unitBuildDistance[udid]
			end

			local ux, _, uz = GetUnitPosition(uid)
			if options.shift or options.meta then
				local cmds = storeReclaimOrders(uid)
				-- appended orders start where the queue ends; inserted ones run
				-- first, so those keep the unit's current position
				if options.shift and not options.meta then
					for ci = #cmds, 1, -1 do
						local cmd = cmds[ci]
						if cmd.id == MOVE then
							ux, uz = cmd.params[1], cmd.params[3]
							break
						end
					end
				end
			end
			rUnitsCount = rUnitsCount + 1
			rUnits[rUnitsCount] = { uid = uid, ux = ux, uz = uz, items = {} }
		end
	end

	if #rUnits > 0 then
		local retw, rmtw, retg, rmtg = {}, {}, {}, {}

		-- Sort features by above water, below water, metal value, energy value
		local features = Spring.GetFeaturesInCylinder(x, z, r)
		-- under a shroud, features on never seen ground are left out
		local shroud = WG.shroud
		shroud = shroud and shroud.active and shroud
		local anyHidden = false
		for i = 1, #features, 1 do
			local featureID = features[i]
			local _, featY, _ = GetFeaturePosition(featureID)
			local featM, _, featE = GetFeatureResources(featureID)
			if shroud and shroud.isFeatureHidden(featureID) then
				featY = 0
				anyHidden = true
			end
			if featY < 0 then
				if featM > 0 then
					rmtw[#rmtw + 1] = featureID
				elseif featE > 0 then
					retw[#retw + 1] = featureID
				end
			elseif featY > 0 then
				if featM > 0 then
					rmtg[#rmtg + 1] = featureID
				elseif featE > 0 then
					retg[#retg + 1] = featureID
				end
			end
		end

		local featM, _, featE = GetFeatureResources(originFeatureId)

		local mList, sList = {}, {}
		local mListCount, sListCount = 0, 0
		local filteredFeatures = {}

		-- pick most relevant reclaim type, starting with above ground metal, then energy, then uw
		if #rmtg > 0 and featM > 0 and commandHeight > 0 then
			filteredFeatures = rmtg
		elseif #retg > 0 and featE > 0 and commandHeight > 0 then
			filteredFeatures = retg
		elseif #rmtw > 0 and featM > 0 and commandHeight < 0 then
			filteredFeatures = rmtw
		elseif #retw > 0 and featE > 0 and commandHeight < 0 then
			filteredFeatures = retw
		end

		-- nothing to pick by type: leave it to the engine's own area reclaim, unless that would
		-- take features hidden by the shroud
		if #filteredFeatures == 0 then
			return anyHidden
		end

		for i = 1, #filteredFeatures do
			local fid = filteredFeatures[i]
			if fid ~= nil then
				local fx, _, fz = GetFeaturePosition(fid)
				for ui = 1, #rUnits do
					local unit = rUnits[ui]
					local uid, ux, uz = unit.uid, unit.ux, unit.uz
					local dx, dz = ux - fx, uz - fz
					local item = { dx, dz, uid, fid }
					if mobiles[uid] ~= nil then
						if not (options.shift or options.meta) or checkNoDuplicateOrder(uid, fid) then
							mListCount = mListCount + 1
							unit.items[#unit.items + 1] = item
						end
					elseif stationaries[uid] ~= nil then
						if
							sqrt((dx * dx) + (dz * dz)) <= stationaries[uid]
							and (not (options.shift or options.meta) or checkNoDuplicateOrder(uid, fid))
						then
							sListCount = sListCount + 1
							sList[sListCount] = item
						end
					end
				end
				if mListCount > maxReclaimOrders then
					Spring.Log(
						widget:GetInfo().name,
						LOG.WARNING,
						"Command count exceeded, feature selection may be incomplete"
					)
					break
				end
			end
		end

		for ui = 1, #rUnits do
			tsp(rUnits[ui].items, mList)
		end
		issue(mList, options.shift, options.meta)
		issue(stationary(sList), options.shift, options.meta)

		-- also when nothing was issued: all duplicates or out of a turret's range
		return true
	end
end
