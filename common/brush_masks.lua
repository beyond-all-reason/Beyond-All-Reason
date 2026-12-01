-- common/brush_masks.lua
--
-- Image masks for the terrain brush: a square greyscale profile that takes the
-- place of a shape's falloff. A mask is the shape "mask-<id>"; ids are letters
-- and digits only, the gadget's message words carry nothing else.
--
-- Data files are raw 16-bit little endian, size x size, row 0 on the north
-- side, 0 at rest and 65535 at the top.

local floor = math.floor

local PREFIX = "mask-"

---@type table<string, {file: string, size: integer?, data: number[]?}>
local masks = {
	crater = { file = "common/brush_masks/crater_01.r16" },
	hills = { file = "common/brush_masks/hills_01.r16" },
	ridge = { file = "common/brush_masks/ridge_01.r16" },
	plateau = { file = "common/brush_masks/plateau_01.r16" },
	talus = { file = "common/brush_masks/talus_01.r16" },
	terrace = { file = "common/brush_masks/terrace_01.r16" },
}

-- shape -> loaded mask, or false when there is none
---@type table<string, any>
local byShape = {}

local UnpackU16 = VFS.UnpackU16 --[[@as fun(str: string, pos: integer, count: integer): number[] ]]

---@param shape any
---@return boolean
local function isMask(shape)
	return type(shape) == "string" and shape:sub(1, #PREFIX) == PREFIX
end

local function load(shape)
	if not isMask(shape) then
		return false
	end
	local mask = masks[shape:sub(#PREFIX + 1)]
	if not mask then
		return false
	end
	local raw = VFS.LoadFile(mask.file)
	local size = raw and floor((#raw / 2) ^ 0.5 + 0.5) or 0
	if not raw or size < 2 or size * size * 2 ~= #raw then
		return false
	end
	mask.data = UnpackU16(raw, 1, size * size)
	mask.size = size
	return mask
end

---The mask behind a shape name, loaded on first use; nil for any other shape.
---@param shape any
local function get(shape)
	local mask = byShape[shape]
	if mask == nil then
		mask = load(shape)
		byShape[shape] = mask
	end
	return mask or nil
end

---Mask strength 0..1 at (u, v), each -1..1 across the mask; nil outside it.
---@return number?
local function sample(mask, u, v)
	if u < -1 or u > 1 or v < -1 or v > 1 then
		return nil
	end
	local n = mask.size
	local fx = (u + 1) * 0.5 * (n - 1)
	local fz = (v + 1) * 0.5 * (n - 1)
	local x0 = floor(fx)
	local z0 = floor(fz)
	if x0 > n - 2 then
		x0 = n - 2
	end
	if z0 > n - 2 then
		z0 = n - 2
	end
	local tx, tz = fx - x0, fz - z0
	local d = mask.data
	local i = z0 * n + x0 + 1
	local north = d[i] + (d[i + 1] - d[i]) * tx
	local south = d[i + n] + (d[i + n + 1] - d[i + n]) * tx
	return (north + (south - north) * tz) / 65535
end

return {
	isMask = isMask,
	get = get,
	sample = sample,
}
