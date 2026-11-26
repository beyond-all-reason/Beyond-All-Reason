--- A placement grid that can be moved, turned and scaled: the maths of snapping to it.
---
--- Pure. Grid coordinates (u, v) count cells from the origin; `rot` turns the grid the way
--- an engine heading turns a model, so a feature at heading `rot` sits square on it.

local SnapGrid = {}

local floor, abs, max, min = math.floor, math.abs, math.max, math.min
local sin, cos, rad, deg = math.sin, math.cos, math.rad, math.deg
local atan2 = math.atan2

SnapGrid.MIN_CELL, SnapGrid.MAX_CELL = 4, 2048
SnapGrid.MAX_SUB, SnapGrid.MAX_MAJOR = 16, 64
SnapGrid.TARGETS = { center = true, corner = true, edge = true, all = true }
SnapGrid.STEPS = { block = true, cell = true, sub = true }

local DEFAULTS = {
	ox = 0,
	oz = 0,
	rot = 0,
	cellX = 64,
	cellZ = 64,
	linked = true,
	sub = 1,
	major = 1,
	target = "center",
	step = "cell",
	plane = false,
	elevation = 0,
	levelStep = 0,
	overlap = 0,
	alignYaw = true,
	yawStep = 90,
	randomTurns = false,
	oneEach = true,
	opacity = 0.6,
}
SnapGrid.DEFAULTS = DEFAULTS

local function round(v)
	return floor(v + 0.5)
end

local function clampNumber(v, lo, hi, fallback)
	v = tonumber(v)
	if not v or v ~= v then
		return fallback
	end
	return max(lo, min(hi, v))
end

--- A complete grid from any table: missing or bad fields take the defaults.
function SnapGrid.new(t)
	t = type(t) == "table" and t or {}
	local g = {}
	g.ox = clampNumber(t.ox, -1e6, 1e6, DEFAULTS.ox)
	g.oz = clampNumber(t.oz, -1e6, 1e6, DEFAULTS.oz)
	g.rot = (clampNumber(t.rot, -1e6, 1e6, DEFAULTS.rot) % 360 + 360) % 360
	g.cellX = clampNumber(t.cellX, SnapGrid.MIN_CELL, SnapGrid.MAX_CELL, DEFAULTS.cellX)
	g.cellZ = clampNumber(t.cellZ, SnapGrid.MIN_CELL, SnapGrid.MAX_CELL, DEFAULTS.cellZ)
	g.linked = t.linked == nil and DEFAULTS.linked or t.linked == true
	if g.linked then
		g.cellZ = g.cellX
	end
	g.sub = round(clampNumber(t.sub, 1, SnapGrid.MAX_SUB, DEFAULTS.sub))
	g.major = round(clampNumber(t.major, 1, SnapGrid.MAX_MAJOR, DEFAULTS.major))
	g.target = SnapGrid.TARGETS[t.target] and t.target or DEFAULTS.target
	g.step = SnapGrid.STEPS[t.step] and t.step or DEFAULTS.step
	g.plane = t.plane == true
	g.elevation = clampNumber(t.elevation, -5000, 20000, DEFAULTS.elevation)
	g.levelStep = clampNumber(t.levelStep, 0, 2048, DEFAULTS.levelStep)
	g.overlap = clampNumber(t.overlap, 0, 256, DEFAULTS.overlap)
	g.alignYaw = t.alignYaw == nil and DEFAULTS.alignYaw or t.alignYaw == true
	g.yawStep = clampNumber(t.yawStep, 0, 180, DEFAULTS.yawStep)
	g.randomTurns = t.randomTurns == true
	g.oneEach = t.oneEach == nil and DEFAULTS.oneEach or t.oneEach == true
	g.opacity = clampNumber(t.opacity, 0.05, 1, DEFAULTS.opacity)
	return g
end

--- Grid to world as x = a*u + b*v + tx, z = c*u + d*v + tz.
function SnapGrid.matrix(g)
	local r = rad(g.rot)
	local cs, sn = cos(r), sin(r)
	return g.cellX * cs, g.cellZ * sn, -g.cellX * sn, g.cellZ * cs, g.ox, g.oz
end

--- World to grid, same layout as matrix().
function SnapGrid.inverse(g)
	local a, b, c, d, tx, tz = SnapGrid.matrix(g)
	local det = a * d - b * c
	local ia, ib, ic, id = d / det, -b / det, -c / det, a / det
	return ia, ib, ic, id, -(ia * tx + ib * tz), -(ic * tx + id * tz)
end

function SnapGrid.toWorld(g, u, v)
	local a, b, c, d, tx, tz = SnapGrid.matrix(g)
	return a * u + b * v + tx, c * u + d * v + tz
end

function SnapGrid.toGrid(g, x, z)
	local a, b, c, d, tx, tz = SnapGrid.inverse(g)
	return a * x + b * z + tx, c * x + d * z + tz
end

--- Cells one snap step spans: a block, a cell, or a part of a cell.
function SnapGrid.stepSize(g)
	if g.step == "block" then
		return g.major
	elseif g.step == "sub" then
		return 1 / g.sub
	end
	return 1
end

local function snapAxis(c, s, onLine)
	if onLine then
		return round(c / s) * s
	end
	return (floor(c / s) + 0.5) * s
end

--- Nearest snap point in grid coordinates. A span in steps makes "center" footprint
--- aware: an even span centres on a line, an odd one in a cell.
function SnapGrid.snapUV(g, u, v, spanU, spanV)
	local s = SnapGrid.stepSize(g)
	local target = g.target
	if target == "corner" then
		return snapAxis(u, s, true), snapAxis(v, s, true)
	elseif target == "all" then
		return snapAxis(u, s * 0.5, true), snapAxis(v, s * 0.5, true)
	elseif target == "edge" then
		local u1, v1 = snapAxis(u, s, true), snapAxis(v, s, false)
		local u2, v2 = snapAxis(u, s, false), snapAxis(v, s, true)
		local d1 = (u1 - u) * (u1 - u) + (v1 - v) * (v1 - v)
		local d2 = (u2 - u) * (u2 - u) + (v2 - v) * (v2 - v)
		if d1 <= d2 then
			return u1, v1
		end
		return u2, v2
	end
	local evenU = spanU and round(spanU) % 2 == 0
	local evenV = spanV and round(spanV) % 2 == 0
	return snapAxis(u, s, evenU), snapAxis(v, s, evenV)
end

--- Nearest snap point in world coordinates, plus its grid coordinates.
function SnapGrid.snap(g, x, z, spanU, spanV)
	local u, v = SnapGrid.toGrid(g, x, z)
	u, v = SnapGrid.snapUV(g, u, v, spanU, spanV)
	local sx, sz = SnapGrid.toWorld(g, u, v)
	return sx, sz, u, v
end

--- Steps a footprint of this pitch covers along each grid axis, at least one.
function SnapGrid.span(g, pitchX, pitchZ, quarterTurned)
	if quarterTurned then
		pitchX, pitchZ = pitchZ, pitchX
	end
	local s = SnapGrid.stepSize(g)
	local su = max(1, round(pitchX / (g.cellX * s)))
	local sv = max(1, round(pitchZ / (g.cellZ * s)))
	return su, sv
end

--- Nearest point of the lattice through (au, av) with the given stride, and its index.
function SnapGrid.lattice(au, av, strideU, strideV, u, v)
	local i = round((u - au) / strideU)
	local j = round((v - av) / strideV)
	return au + i * strideU, av + j * strideV, i, j
end

--- Lattice indices a straight drag from (i1, j1) to (i2, j2) passes, in order.
function SnapGrid.lineCells(i1, j1, i2, j2)
	local cells = {}
	local n = max(abs(i2 - i1), abs(j2 - j1))
	if n == 0 then
		cells[1] = { i1, j1 }
		return cells
	end
	local seen = {}
	for k = 0, n do
		local i = round(i1 + (i2 - i1) * k / n)
		local j = round(j1 + (j2 - j1) * k / n)
		local key = i .. ":" .. j
		if not seen[key] then
			seen[key] = true
			cells[#cells + 1] = { i, j }
		end
	end
	return cells
end

--- Every lattice index in the box between two corners, row by row, up to `limit`.
function SnapGrid.rectCells(i1, j1, i2, j2, limit)
	local cells = {}
	local iLo, iHi = min(i1, i2), max(i1, i2)
	local jLo, jHi = min(j1, j2), max(j1, j2)
	for j = jLo, jHi do
		for i = iLo, iHi do
			if limit and #cells >= limit then
				return cells, true
			end
			cells[#cells + 1] = { i, j }
		end
	end
	return cells, false
end

--- The yaw (degrees, heading-wise) nearest `yaw` that sits on the grid's turn step.
function SnapGrid.snapYaw(g, yaw)
	local step = g.yawStep
	if not step or step <= 0 then
		return yaw
	end
	return (g.rot + round((yaw - g.rot) / step) * step) % 360
end

--- How many steps of yawStep `yaw` is turned from the grid; odd on a 90 step = quarter turned.
function SnapGrid.quarterTurned(g, yaw)
	local turns = round(((yaw - g.rot) % 360) / 90)
	return turns % 2 == 1
end

--- Height on the grid's levels: the elevation plus whole level steps.
function SnapGrid.snapHeight(g, y)
	if not g.levelStep or g.levelStep <= 0 then
		return y
	end
	return g.elevation + round((y - g.elevation) / g.levelStep) * g.levelStep
end

--- Cell size that tiles assets of this size edge to edge, less the overlap they share.
function SnapGrid.fitCell(sizeX, sizeZ, overlap)
	overlap = overlap or 0
	local cx = max(SnapGrid.MIN_CELL, min(SnapGrid.MAX_CELL, sizeX - overlap))
	local cz = max(SnapGrid.MIN_CELL, min(SnapGrid.MAX_CELL, sizeZ - overlap))
	return cx, cz
end

--- Origin and turn from an axis drawn on the map, from (x1, z1) toward (x2, z2).
function SnapGrid.fromAxis(x1, z1, x2, z2)
	local dx, dz = x2 - x1, z2 - z1
	if dx * dx + dz * dz < 1e-6 then
		return x1, z1, nil
	end
	return x1, z1, (deg(atan2(dx, dz)) % 360 + 360) % 360
end

--- Moves the origin by whole cells so it lands nearest (x, z): same lines, tidy numbers.
function SnapGrid.recentre(g, x, z)
	local u, v = SnapGrid.toGrid(g, x, z)
	return SnapGrid.toWorld(g, round(u), round(v))
end

return SnapGrid
