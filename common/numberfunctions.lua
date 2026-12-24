if not math.int_min then
	---The smallest integer value that is represented accurately in-sequence in float32.
	---@type integer
	math.int_min = -16777216
end

if not math.int_max then
	---The largest integer value that is represented accurately in-sequence in float32.
	---@type integer
	math.int_max = 16777216
end

if not math.isInRect then
	---@param x number
	---@param y number
	---@param BLcornerX number
	---@param BLcornerY number
	---@param TRcornerX number
	---@param TRcornerY number
	---@return boolean
	function math.isInRect(x, y, BLcornerX, BLcornerY, TRcornerX, TRcornerY)
		return x >= BLcornerX and x <= TRcornerX and y >= BLcornerY and y <= TRcornerY
	end
end

if not math.cross_product then
	function math.cross_product(px, pz, ax, az, bx, bz)
		return ((px - bx) * (az - bz) - (ax - bx) * (pz - bz))
	end
end

if not math.closestPointOnCircle then
	---@param centerX number
	---@param centerZ number
	---@param radius number
	---@param targetX number
	---@param targetZ number
	---@return number x
	---@return number z
	function math.closestPointOnCircle(centerX, centerZ, radius, targetX, targetZ)
		local dx = targetX - centerX
		local dz = targetZ - centerZ
		local dist = math.diag(dx, dz)
		if dist == 0 then
			-- Target is exactly at center; choose arbitrary point on circle
			return centerX + radius, centerZ
		end
		local scale = radius / dist
		local closestX = centerX + dx * scale
		local closestZ = centerZ + dz * scale
		return closestX, closestZ
	end
end

if not math.isPointInRectangle then
	---Check if a point is inside a rectangle.
	---@param x number
	---@param z number
	---@param rectangle {x1: number, z1: number, x2: number, z2: number}
	---@return boolean
	function math.isPointInRectangle(x, z, rectangle)
		return x >= rectangle.x1 and x <= rectangle.x2 and z >= rectangle.z1 and z <= rectangle.z2
	end
end

if not math.isPointInCircle then
	---Check if a point is inside a circle.
	---@param x number
	---@param z number
	---@param circle {x: number, z: number, radius: number}
	---@return boolean
	function math.isPointInCircle(x, z, circle)
		local dx, dz = x - circle.x, z - circle.z
		return dx * dx + dz * dz <= circle.radius * circle.radius
	end
end

if not math.isPointInArea then
	---Check if a point is inside an area. Dispatches to `math.isPointInRectangle`
	---or `math.isPointInCircle` based on the shape of the area.
	---@param x number
	---@param z number
	---@param area {x1: number, z1: number, x2: number, z2: number}|{x: number, z: number, radius: number}
	---@return boolean
	function math.isPointInArea(x, z, area)
		if area.x1 then
			return math.isPointInRectangle(x, z, area)
		else
			return math.isPointInCircle(x, z, area)
		end
	end
end

if not math.distance2dSquared then
	---@param x1 number
	---@param z1 number
	---@param x2 number
	---@param z2 number
	---@return number
	function math.distance2dSquared(x1, z1, x2, z2)
		local x = x1 - x2
		local z = z1 - z2
		return x * x + z * z
	end
end

if not math.distance2d then
	---@param x1 number
	---@param z1 number
	---@param x2 number
	---@param z2 number
	---@return number
	function math.distance2d(x1, z1, x2, z2)
		return math.diag(x1 - x2, z1 - z2)
	end
end

if not math.distance3dSquared then
	---@param x1 number
	---@param y1 number
	---@param z1 number
	---@param x2 number
	---@param y2 number
	---@param z2 number
	---@return number
	function math.distance3dSquared(x1, y1, z1, x2, y2, z2)
		local x = x1 - x2
		local y = y1 - y2
		local z = z1 - z2
		return x * x + y * y + z * z
	end
end

if not math.distance3d then
	---@param x1 number
	---@param y1 number
	---@param z1 number
	---@param x2 number
	---@param y2 number
	---@param z2 number
	---@return number
	function math.distance3d(x1, y1, z1, x2, y2, z2)
		return math.diag(x1 - x2, y1 - y2, z1 - z2)
	end
end

if not math.getClosestPosition then
	---Gets the closest position out of a list to given coordinates. 2d.
	---@param x number
	---@param z number
	---@param positions {x:number, z:number}[] must have fields .x and .z
	---@return {x:number, z:number}? position
	function math.getClosestPosition(x, z, positions)
		if not (x and z and positions and positions[1]) then
			return
		end
		local bestPos
		local bestDist = math.huge
		for i = 1, #positions do
			local pos = positions[i]
			local dx, dz = x - pos.x, z - pos.z
			local dist = dx * dx + dz * dz
			if dist < bestDist then
				bestPos = pos
				bestDist = dist
			end
		end
		return bestPos
	end
end

if not math.clampRadians then
	local twoPi = 2 * math.pi
	--- Wrap a radian angle into (-pi, pi]
	---@param r number radian value to wrap
	---@return number wrapped radian value
	function math.clampRadians(r)
		local ret = r % twoPi
		if ret > math.pi then
			ret = ret - twoPi
		end
		return ret
	end
end

if not math.quadraticRoots then
	---@param a number
	---@param b number
	---@param c number
	---@return number? root1 nil when the roots are complex
	---@return number? root2
	function math.quadraticRoots(a, b, c)
		local discriminant = b * b - 4 * a * c
		if discriminant < 0 then
			return
		end
		discriminant = math.sqrt(discriminant)
		return (-b + discriminant) / (2 * a), (-b - discriminant) / (2 * a)
	end
end
