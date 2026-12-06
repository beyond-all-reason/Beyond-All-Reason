local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Area Mex",
		desc = "Adds a command to cap mexes in an area.",
		author = "Hobo Joe, Google Frog, NTG, Chojin , Doo, Floris, Tarte, Baldric",
		date = "Oct 23, 2010, (last update: March 3, 2022)",
		license = "GNU GPL, v2 or later",
		handler = true,
		layer = 1,
		enabled = true,
	}
end

local CMD_AREA_MEX = GameCMD.AREA_MEX

local spGetActiveCommand = Spring.GetActiveCommand
local spGetUnitCommands = Spring.GetUnitCommands
local spGetMapDrawMode = Spring.GetMapDrawMode
local spGetUnitPosition = Spring.GetUnitPosition
local spSendCommands = Spring.SendCommands
local taremove = table.remove

local toggledMetal, retoggleLos
local selectedMex
local selectedUnits
local mexConstructors
local mexBuildings
local metalSpots

local metalMap = false

local function setAreaMexType(uDefID)
	selectedMex = -uDefID
end

---Gets the position of the last command in a unit's queue, or nil if the queue is empty
---@param unitID UnitID
---@return number|nil x
---@return number|nil z
local function getLastQueuedPosition(unitID)
	local queue = spGetUnitCommands(unitID, -1)
	if queue and #queue > 0 then
		local lastCmd = queue[#queue]
		if lastCmd.params and #lastCmd.params >= 3 then
			return lastCmd.params[1], lastCmd.params[3]
		end
	end
	return nil, nil
end

---Finds all builders among selected units that can make the specified building, and gets their average position.
---When useQueueEnd is true, uses the position of the last queued command instead of the unit's current position.
---@param units table selected units
---@param constructorIds table<UnitID, ResourceSpotConstructor?> All mex constructors
---@param buildingId UnitDefID Specific mex that we want to build
---@param useQueueEnd boolean Whether to use the end-of-queue position (for shift-queuing)
---@return table { x, z }
local function getAvgPositionOfValidBuilders(units, constructorIds, buildingId, useQueueEnd)
	-- Add highest producing constructors to mainBuilders table + give guard orders to "inferior" constructors
	local builderCount = 0
	local tX, tZ = 0, 0
	for i = 1, #units do
		local id = units[i]
		local constructor = constructorIds[id]
		if constructor then
			-- iterate over constructor options to see if it can make the chosen extractor
			for _, buildable in pairs(constructor.building) do
				if -buildable == buildingId then -- assume that it's a valid extractor based on previous steps
					local x, z
					if useQueueEnd then
						x, z = getLastQueuedPosition(id)
					end
					if not x then
						local _
						x, _, z = spGetUnitPosition(id)
					end
					if z then
						tX, tZ = tX + x, tZ + z
						builderCount = builderCount + 1
					end
				end
			end
		end
	end

	if builderCount == 0 then
		return
	end
	return { x = tX / builderCount, z = tZ / builderCount }
end

---Get all mex spots in an area
---@param x number
---@param z number
---@param radius number
---@return table Array of spots within the specified area
local function getSpotsInArea(x, z, radius)
	local validSpots = {}

	for i = 1, #metalSpots do
		local spot = metalSpots[i]
		local dist = math.distance2dSquared(x, z, spot.x, spot.z)
		if dist < radius * radius then
			validSpots[#validSpots + 1] = spot
		end
	end
	return validSpots
end

local function getAreaSpots(x, z, radius)
	local spots = getSpotsInArea(x, z, radius)
	if WG.skip_allied_upgrade then
		return WG.skip_allied_upgrade.filterOutAlliedSpots(spots, mexBuildings)
	end
	return spots
end

local function getSpotBuildOptions(spot, mex, facing, shift)
	if not (shift and WG.resource_spot_builder.SpotHasExtractorQueued(spot)) then
		return WG.resource_spot_builder.GetExtractorBuildOptions(spot, mex, facing)
	end
end

local function hasOtherBuildableSpot(firstSpot, radius, mex, shift)
	local facing = Spring.GetBuildFacing() or 1
	for _, spot in ipairs(getAreaSpots(firstSpot.x, firstSpot.z, radius)) do
		if spot ~= firstSpot then
			local positions = getSpotBuildOptions(spot, mex, facing, shift)
			if positions and positions[1] then
				return true
			end
		end
	end
	return false
end

local function orderSpots(spots, firstSpot, start, mex, facing, shift)
	local pending, route = {}, {}
	for _, spot in ipairs(spots) do
		local positions, owner = getSpotBuildOptions(spot, mex, facing, shift)
		if positions and positions[1] then
			local site = {
				spot = spot,
				positions = positions,
				owner = owner,
				placement = math.getClosestPosition(spot.x, spot.z, positions),
				remaining = {},
			}
			if spot == firstSpot then
				route[1] = site
			else
				pending[#pending + 1] = site
			end
		end
	end

	local from = route[1] and route[1].spot or start
	while #pending > 0 do
		local bestIndex, bestScore = 1, math.huge
		for i, site in ipairs(pending) do
			local spot = site.spot
			local score = math.distance2dSquared(from.x, from.z, spot.x, spot.z) / spot.worth
			if score < bestScore then
				bestIndex, bestScore = i, score
			end
		end
		local site = taremove(pending, bestIndex)
		route[#route + 1] = site
		from = site.spot
	end
	return route
end

local function distance(a, b)
	return math.sqrt(math.distance2dSquared(a.x, a.z, b.x, b.z))
end

local function nearbyPlacements(route, site, count, width, depth)
	local neighbors = {}
	for i = 1, count do
		local other = route[i]
		local pos = other.placement
		if
			other ~= site
			and pos
			and math.abs(site.spot.x - pos.x) < Game.extractorRadius + width
			and math.abs(site.spot.z - pos.z) < Game.extractorRadius + depth
		then
			neighbors[#neighbors + 1] = pos
		end
	end
	return neighbors
end

local function overlapsPlacement(pos, neighbors, width, depth)
	for _, other in ipairs(neighbors) do
		if math.abs(pos.x - other.x) < width and math.abs(pos.z - other.z) < depth then
			return true
		end
	end
	return false
end

local function setRemainingDistances(site, following)
	local dx, dz = following.spot.x - site.spot.x, following.spot.z - site.spot.z
	local length = math.max(1, math.sqrt(dx * dx + dz * dz))
	local ux, uz = dx / length, dz / length
	-- Project onto the leg between spot centers to get a lower bound for each remaining route.
	local candidates = {}
	for k, pos in ipairs(following.positions) do
		local tail = following.remaining[k] or 0
		local projection = (pos.x - site.spot.x) * ux + (pos.z - site.spot.z) * uz
		candidates[k] = { pos = pos, tail = tail, bound = projection + tail }
	end
	table.sort(candidates, function(a, b)
		return a.bound < b.bound
	end)
	for j, pos in ipairs(site.positions) do
		local projection = (pos.x - site.spot.x) * ux + (pos.z - site.spot.z) * uz
		local best = math.huge
		for _, candidate in ipairs(candidates) do
			if candidate.bound - projection > best + 1e-7 then
				break
			end
			best = math.min(best, distance(pos, candidate.pos) + candidate.tail)
		end
		site.remaining[j] = best
	end
end

---@param mex UnitDefID
local function planPlacements(route, start, mex, facing)
	-- Work backwards: each candidate stores the shortest remaining distance through the ordered spots.
	for i = #route - 1, 1, -1 do
		setRemainingDistances(route[i], route[i + 1])
	end

	local def = assert(UnitDefs[mex])
	local width, depth = def.xsize * Game.squareSize, def.zsize * Game.squareSize
	if facing % 2 == 1 then
		width, depth = depth, width
	end
	-- If central placements overlap, give earlier stops first choice of the available build squares.
	for i, site in ipairs(route) do
		local neighbors = nearbyPlacements(route, site, i - 1, width, depth)
		if overlapsPlacement(site.placement, neighbors, width, depth) then
			site.placement = nil
			local best = math.huge
			for _, pos in ipairs(site.positions) do
				local dist = distance(site.spot, pos)
				if dist < best and not overlapsPlacement(pos, neighbors, width, depth) then
					site.placement, best = pos, dist
				end
			end
		end
	end

	local commands, from = {}, start
	for _, site in ipairs(route) do
		local neighbors = nearbyPlacements(route, site, #route, width, depth)
		local best ---@type { x: number, y: number, z: number }?
		local bestCost = math.huge
		for j, pos in ipairs(site.positions) do
			local cost = distance(from, pos) + (site.remaining[j] or 0)
			if
				(cost < bestCost or (cost == bestCost and pos == site.placement))
				and not overlapsPlacement(pos, neighbors, width, depth)
			then
				best, bestCost = pos, cost
			end
		end
		site.placement = best
		if best then
			commands[#commands + 1] = { mex, best.x, best.y, best.z, facing, site.owner }
			from = best
		end
	end
	return commands
end

local function getSelectedBuilderIDs()
	local builders = {}
	for i = 1, #selectedUnits do
		local unitID = selectedUnits[i]
		if mexConstructors[unitID] then
			builders[#builders + 1] = unitID
		end
	end
	return builders
end

---@return BuildingInfo[]
local function mapCommandsToBuildingInfos(cmds)
	local buildings = {}
	for i = 1, #cmds do
		local cmd = cmds[i]
		---@type BuildingInfo
		local buildingInfo = {}
		buildingInfo.unitDefID = cmd[1]
		buildingInfo.position = { cmd[2], cmd[3], cmd[4] }
		buildingInfo.facing = cmd[5]
		buildings[#buildings + 1] = buildingInfo
	end
	return buildings
end

local function buildArea(cmdX, cmdZ, cmdRadius, mex, shift, firstSpot)
	local start = getAvgPositionOfValidBuilders(selectedUnits, mexConstructors, mex, shift)
	if not start then
		return
	end
	local spots = getAreaSpots(cmdX, cmdZ, cmdRadius)

	local facing = Spring.GetBuildFacing() or 1
	local route = orderSpots(spots, firstSpot, start, mex, facing, shift)
	local sortedCmds = planPlacements(route, start, mex, facing)

	-- WG["build_split"] has to be guarded because it can be disabled in settings
	local isBuildSplitActive = WG.build_split and WG.build_split.isActive()
	if shift and isBuildSplitActive and #sortedCmds > 0 then
		WG.build_split.splitBuildings(getSelectedBuilderIDs(), mapCommandsToBuildingInfos(sortedCmds), { "shift" })
	else
		WG.resource_spot_builder.ApplyPreviewCmds(sortedCmds, mexConstructors, shift)
	end
end

function widget:Initialize()
	if not WG.resource_spot_builder or not WG.resource_spot_finder then
		Spring.Echo("Area Mex: the mex/geo resource spot API is missing, disabling")
		widgetHandler:RemoveWidget()
		return
	end

	metalSpots = WG.resource_spot_finder.metalSpotsList
	metalMap = WG.resource_spot_finder.isMetalMap
	mexBuildings = WG.resource_spot_builder.GetMexBuildings()
	mexConstructors = WG.resource_spot_builder.GetMexConstructors()

	WG.areamex = {}
	WG.areamex.setAreaMexType = setAreaMexType
	if not metalMap then
		WG.areamex.buildArea = buildArea
		WG.areamex.hasOtherBuildableSpot = hasOtherBuildableSpot
	end
end

function widget:Shutdown()
	WG.areamex = nil
end

function widget:CommandNotify(id, params, options)
	if id ~= CMD_AREA_MEX then
		return
	end

	local cmdX, _, cmdZ, cmdRadius = params[1], params[2], params[3], params[4]
	if not cmdRadius or cmdRadius <= 0 then
		return true
	end

	if not selectedMex then
		selectedMex =
			WG.resource_spot_builder.GetBestExtractorFromBuilders(selectedUnits, mexConstructors, mexBuildings)
	end

	local finder = WG.resource_spot_finder ---@type table
	local firstSpot = finder.GetClosestMexSpot(cmdX, cmdZ)
	if firstSpot and not finder.IsMexPositionValid(firstSpot, cmdX, cmdZ) then
		firstSpot = nil
	end
	buildArea(cmdX, cmdZ, cmdRadius, selectedMex, options.shift, firstSpot)
	selectedMex = nil

	if not options.shift then
		if WG.gridmenu then
			WG.gridmenu.clearCategory()
		end
	end
	return true
end

-- Adjust map view mode as needed
function widget:Update(dt)
	local _, cmd, _ = spGetActiveCommand()
	if cmd == CMD_AREA_MEX then
		if spGetMapDrawMode() ~= "metal" then
			if Spring.GetMapDrawMode() == "los" then
				retoggleLos = true
			end
			spSendCommands("ShowMetalMap")
			toggledMetal = true
		end
	else
		if toggledMetal then
			spSendCommands("ShowStandard")
			if retoggleLos then
				Spring.SendCommands("togglelos")
				retoggleLos = nil
			end
			toggledMetal = false
		end
	end
end

function widget:SelectionChanged(sel)
	selectedUnits = sel
end

function widget:CommandsChanged()
	if not metalMap then
		if selectedUnits and #selectedUnits > 0 then
			local customCommands = widgetHandler.customCommands
			for i = 1, #selectedUnits do
				if WG.resource_spot_builder and WG.resource_spot_builder.GetMexConstructors()[selectedUnits[i]] then
					customCommands[#customCommands + 1] = {
						id = CMD_AREA_MEX,
						type = CMDTYPE.ICON_AREA,
						tooltip = "Define an area (with metal spots in it) to make metal extractors in",
						name = "Mex",
						cursor = "areamex",
						action = "areamex",
					}
					return
				end
			end
		end
	end
end
