-- Polygon math utilities: containment tests, startbox checks and convex hulls.
-- Used by both synced gadgets and unsynced widgets.

local PolygonLib = {}

--- Point-in-polygon test using the ray-casting (crossing number) algorithm.
--- Handles convex and concave polygons correctly.
--- Half-open: for an axis-aligned box, points on the min X / min Y edges are inside, on the max X / max Y edges outside.
--- @param x number X coordinate
--- @param y number Y coordinate
--- @param vertices table array of {x, y} vertex pairs defining the polygon
--- @return boolean true if the point is inside the polygon
function PolygonLib.PointInPolygon(x, y, vertices)
	local n = #vertices
	if n < 3 then
		return false
	end

	local inside = false
	local j = n
	for i = 1, n do
		local xi, yi = vertices[i][1], vertices[i][2]
		local xj, yj = vertices[j][1], vertices[j][2]

		if (yi > y) ~= (yj > y) then
			local intersectX = xj + (y - yj) * (xi - xj) / (yi - yj)
			if x < intersectX then
				inside = not inside
			end
		end

		j = i
	end

	return inside
end

--- PointInPolygon for vertices stored as {x=, z=}.
--- @param x number X coordinate
--- @param z number Z coordinate
--- @param vertices table array of {x=, z=} vertices
--- @return boolean true if the point is inside the polygon
function PolygonLib.PointInPolygonXZ(x, z, vertices)
	local n = #vertices
	if n < 3 then
		return false
	end

	local inside = false
	local j = n
	for i = 1, n do
		local xi, zi = vertices[i].x, vertices[i].z
		local xj, zj = vertices[j].x, vertices[j].z

		if (zi > z) ~= (zj > z) then
			local intersectX = xj + (z - zj) * (xi - xj) / (zi - zj)
			if x < intersectX then
				inside = not inside
			end
		end

		j = i
	end

	return inside
end

--- Check if a point is inside any polygon of a startbox entry.
--- A startbox entry may contain multiple disjoint polygons (entry.boxes).
--- @param x number X coordinate
--- @param y number Y coordinate
--- @param entry table startbox config entry with entry.boxes = {polygon1, polygon2, ...}
--- @return boolean true if the point is inside any sub-polygon
function PolygonLib.PointInStartbox(x, y, entry)
	if not entry or not entry.boxes then
		return false
	end

	for i = 1, #entry.boxes do
		if PolygonLib.PointInPolygon(x, y, entry.boxes[i]) then
			return true
		end
	end

	return false
end

--- Compute the axis-aligned bounding box of all sub-polygons in a startbox entry.
--- @param entry table startbox config entry with entry.boxes = {polygon1, polygon2, ...}
--- @return number, number, number, number xmin, ymin, xmax, ymax
function PolygonLib.GetStartboxBounds(entry)
	if not entry or not entry.boxes then
		return 0, 0, 0, 0
	end

	local xmin, ymin = math.huge, math.huge
	local xmax, ymax = -math.huge, -math.huge

	for i = 1, #entry.boxes do
		local polygon = entry.boxes[i]
		for j = 1, #polygon do
			local vx, vy = polygon[j][1], polygon[j][2]
			if vx < xmin then
				xmin = vx
			end
			if vx > xmax then
				xmax = vx
			end
			if vy < ymin then
				ymin = vy
			end
			if vy > ymax then
				ymax = vy
			end
		end
	end

	return xmin, ymin, xmax, ymax
end

--- Convex hull (Andrew's monotone chain). Points on a hull edge are dropped.
--- @param points table array of {x=, z=} points, left unsorted
--- @return table hull the same point tables, counter-clockwise with z up; `points` itself under 3 points
function PolygonLib.ConvexHull(points)
	local n = #points
	if n < 3 then
		return points
	end
	local sorted = {}
	for i = 1, n do
		sorted[i] = points[i]
	end
	table.sort(sorted, function(a, b)
		if a.x == b.x then
			return a.z < b.z
		end
		return a.x < b.x
	end)
	local function cross(o, a, b)
		return (a.x - o.x) * (b.z - o.z) - (a.z - o.z) * (b.x - o.x)
	end
	local lower = {}
	for i = 1, n do
		while #lower >= 2 and cross(lower[#lower - 1], lower[#lower], sorted[i]) <= 0 do
			lower[#lower] = nil
		end
		lower[#lower + 1] = sorted[i]
	end
	local upper = {}
	for i = n, 1, -1 do
		while #upper >= 2 and cross(upper[#upper - 1], upper[#upper], sorted[i]) <= 0 do
			upper[#upper] = nil
		end
		upper[#upper + 1] = sorted[i]
	end
	lower[#lower] = nil
	upper[#upper] = nil
	for i = 1, #upper do
		lower[#lower + 1] = upper[i]
	end
	return lower
end

return PolygonLib
