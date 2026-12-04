-- Synced: the map's start boxes and start positions. Reads the original regions before the search; after the layers
-- it asks the kernel for the transformed ones (plan:startboxes) and puts them where the game and the engine look.

return function(host)
	local common = host.common
	local startboxes = host.api.startboxes

	local StartBoxes = {}

	-- The map's start regions on the ORIGINAL map: one per ally team (its polygon boxes from the game's start box config,
	-- else the engine's start rectangle). Must be called before anything changes the start boxes.
	-- Returns: regions (start region records), startboxConfig (or nil), hasExplicitBoxes.
	local function readRegions()
		local mapWidth, mapHeight = Game.mapSizeX, Game.mapSizeZ
		local gaiaTeamId = Spring.GetGaiaTeamID()
		local gaiaAllyTeamId = gaiaTeamId and select(6, Spring.GetTeamInfo(gaiaTeamId, false))
		local allyTeamIds = {}
		for _, allyTeamId in ipairs(Spring.GetAllyTeamList()) do
			if allyTeamId ~= gaiaAllyTeamId then
				allyTeamIds[#allyTeamIds + 1] = allyTeamId
			end
		end

		-- the game's own start box config (BAR); absent on other games, then only the engine rectangles count
		local okLib, StartboxLib = pcall(require, "luarules/gadgets/include/startbox_utilities")
		local startboxConfig, hasExplicitBoxes
		if okLib and type(StartboxLib) == "table" and StartboxLib.GetConfig then
			local _
			startboxConfig, _, hasExplicitBoxes = StartboxLib.GetConfig()
		end

		local regions = {}
		for _, allyTeamId in ipairs(allyTeamIds) do
			local entry = hasExplicitBoxes and startboxConfig and startboxConfig[allyTeamId]
			if entry and entry.boxes and #entry.boxes > 0 and not entry.wholeMap then
				regions[#regions + 1] = startboxes.ringsRegion(allyTeamId, entry.boxes)
			else
				local boxX1, boxZ1, boxX2, boxZ2 = Spring.GetAllyTeamStartBox(allyTeamId)
				if boxX1 and boxX2 > boxX1 and boxZ2 > boxZ1
					and not (boxX1 <= 0 and boxZ1 <= 0 and boxX2 >= mapWidth and boxZ2 >= mapHeight) then
					regions[#regions + 1] = startboxes.rectRegion(allyTeamId, boxX1, boxZ1, boxX2, boxZ2)
				end
			end
		end
		return regions, startboxConfig, hasExplicitBoxes
	end

	-- Returns what the search and the later transform need: { regions, config, explicit }. A failure is logged and
	-- gives no regions.
	function StartBoxes.read()
		local ok, regions, startboxConfig, hasExplicitBoxes = pcall(readRegions)
		if not ok then
			common.echo("start boxes could not be read: " .. tostring(regions))
			return { regions = {}, config = nil, explicit = nil }
		end
		return { regions = regions, config = startboxConfig, explicit = hasExplicitBoxes }
	end

	-- Start boxes and map-defined start positions follow the transform in mirror pairs (see startbox_geometry.lua),
	-- so neither team gets terrain the other does not.
	-- Params: plan, original = what StartBoxes.read returned before the search.
	-- Returns: a one-line summary for the log.
	function StartBoxes.transform(plan, original)
		local regions, startboxConfig, hasExplicitBoxes = original.regions, original.config, original.explicit
		local mapHeight = Game.mapSizeZ
		local gaiaTeamId = Spring.GetGaiaTeamID()
		local summaryParts = {}
		if #regions > 0 then
			local result = plan:startboxes(regions, { cell = 32 })
			local entries = result.regions
			if hasExplicitBoxes and startboxConfig then
				startboxes.applyToConfig(startboxConfig, entries, mapHeight - 1)
			end

			-- the game's containment helpers read these on every placement; answer from the new shapes
			if GG then
				local originalIsInside = GG.IsInsideStartbox
				local originalBounds = GG.GetStartboxBounds
				local originalPolygons = GG.GetStartboxPolygons
				GG.IsInsideStartbox = function(x, z, allyTeamId)
					local entry = entries[allyTeamId]
					if entry then
						return startboxes.insideRings(entry.rings, x, z)
					end
					if originalIsInside then
						return originalIsInside(x, z, allyTeamId)
					end
				end
				GG.GetStartboxBounds = function(allyTeamId)
					local entry = entries[allyTeamId]
					if entry then
						return entry.bounds[1], entry.bounds[2], entry.bounds[3], entry.bounds[4]
					end
					if originalBounds then
						return originalBounds(allyTeamId)
					end
				end
				GG.GetStartboxPolygons = function(allyTeamId)
					local entry = entries[allyTeamId]
					if entry then
						return entry.rings
					end
					if originalPolygons then
						return originalPolygons(allyTeamId)
					end
				end
			end

			-- the engine clamps/drops placements outside the ally team rectangle, but only choose-in-game uses it
			if Game.startPosType == 2 then
				for allyTeamId, entry in pairs(entries) do
					Spring.SetAllyTeamStartBox(
						allyTeamId, entry.bounds[1], entry.bounds[2], entry.bounds[3], entry.bounds[4]
					)
				end
			end
			Spring.SetGameRulesParam(common.PARAM.BOXES, startboxes.serialize(entries), { public = true })

			local missingCount, infoParts = 0, {}
			for _, region in ipairs(regions) do
				local entry = entries[region.id]
				if entry then
					infoParts[#infoParts + 1] =
						string.format("%d<->%d %d cells", region.id, result.partner[region.id], entry.cells)
				else
					missingCount = missingCount + 1
				end
			end
			summaryParts[#summaryParts + 1] = string.format(
				"boxes (%s): %s%s",
				hasExplicitBoxes and "polygons" or "engine rects",
				table.concat(infoParts, ", "),
				missingCount > 0 and (", " .. missingCount .. " unchanged") or ""
			)
		end

		-- map-defined start positions (fixed / random modes); in choose-in-game the player picks inside the box
		if Game.startPosType ~= 2 then
			local posRegions = {}
			for _, teamId in ipairs(Spring.GetTeamList()) do
				if teamId ~= gaiaTeamId then
					local startX, _, startZ = Spring.GetTeamStartPosition(teamId)
					if startX and startZ and startX > 0 and startZ > 0 then
						posRegions[#posRegions + 1] = startboxes.discRegion(teamId, startX, startZ, 64)
					end
				end
			end
			if #posRegions > 0 then
				local result = plan:startboxes(posRegions, { cell = 32, minCells = 1, fallbackRadius = 0.03 })
				local movedCount = 0
				for teamId, entry in pairs(result.regions) do
					Spring.SetTeamStartPosition(teamId, entry.cx, Spring.GetGroundHeight(entry.cx, entry.cz), entry.cz)
					movedCount = movedCount + 1
				end
				summaryParts[#summaryParts + 1] =
					string.format("%d of %d team start positions moved", movedCount, #posRegions)
			end
		end
		return #summaryParts > 0 and table.concat(summaryParts, "; ") or "nothing to transform"
	end

	return StartBoxes
end
