-- common/brush_masks.lua
--
-- Image masks for the terrain brush: a square greyscale profile that takes the
-- place of a shape's falloff. A mask is the shape "mask-<id>"; ids are letters
-- and digits only, the gadget's message words carry nothing else.
--
-- Data files are raw 16-bit little endian, size x size, row 0 on the north
-- side, 0 at rest and 65535 at the top. Each has an 8-bit PNG beside it for
-- the GPU painters, top row north.
--
-- Options ride the shape word: "mask-crater.f.c20.p150.e10" = flipped, low 20%
-- cut, profile power 1.5, edges faded over 10%.

local floor = math.floor
local abs = math.abs
local max = math.max

local PREFIX = "mask-"

---@type table<string, {file: string, size: integer?, data: number[]?}>
local masks = {
	crater = { file = "common/brush_masks/crater_01.r16" },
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

---Splits "mask-<id>[.options]" into the id and the option table; nil when malformed.
---@return string?, table?
local function parse(shape)
	if not isMask(shape) then
		return nil
	end
	local id, rest = shape:match("^mask%-(%w+)(.*)$")
	if not id or not masks[id] or not rest:match("^[%.%a%d]*$") then
		return nil
	end
	local opts = {}
	for key, num in rest:gmatch("%.(%a)(%d*)") do
		num = tonumber(num)
		if key == "f" then
			opts.flip = true
		elseif key == "c" and num and num > 0 then
			opts.cut = math.min(num, 95) / 100
		elseif key == "p" and num and num > 0 and num ~= 100 then
			opts.gamma = math.min(math.max(num, 10), 1000) / 100
		elseif key == "e" and num and num > 0 then
			opts.edge = math.min(num, 50) / 100
		end
	end
	return id, opts
end

local function loadData(mask)
	if mask.data then
		return true
	end
	local raw = VFS.LoadFile(mask.file)
	local size = raw and floor((#raw / 2) ^ 0.5 + 0.5) or 0
	if not raw or size < 2 or size * size * 2 ~= #raw then
		return false
	end
	mask.data = UnpackU16(raw, 1, size * size)
	mask.size = size
	return true
end

local function load(shape)
	local id, opts = parse(shape)
	local mask = id and masks[id]
	if not mask or not loadData(mask) then
		return false
	end
	-- a view on the shared data with this word's options
	return {
		file = mask.file,
		size = mask.size,
		data = mask.data,
		flip = opts.flip,
		cut = opts.cut,
		gamma = opts.gamma,
		edge = opts.edge,
	}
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

---The shape word for a mask with options; opts = { flip, cut 0..0.95, gamma, edge 0..0.5 }.
---@param shape string
---@param opts table?
---@return string
local function wire(shape, opts)
	if not opts or not isMask(shape) or shape:find(".", 1, true) then
		return shape
	end
	local word = shape
	if opts.flip then
		word = word .. ".f"
	end
	local cut = floor((opts.cut or 0) * 100 + 0.5)
	if cut > 0 then
		word = word .. ".c" .. cut
	end
	local gamma = floor((opts.gamma or 1) * 100 + 0.5)
	if gamma ~= 100 then
		word = word .. ".p" .. gamma
	end
	local edge = floor((opts.edge or 0) * 100 + 0.5)
	if edge > 0 then
		word = word .. ".e" .. edge
	end
	return word
end

---Mask strength 0..1 at (u, v), each -1..1 across the mask; nil outside it.
---@return number?
local function sample(mask, u, v)
	if u < -1 or u > 1 or v < -1 or v > 1 then
		return nil
	end
	local n = mask.size
	local fx = ((mask.flip and -u or u) + 1) * 0.5 * (n - 1)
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
	local s = (north + (south - north) * tz) / 65535
	local cut = mask.cut
	if cut then
		s = s > cut and (s - cut) / (1 - cut) or 0
	end
	if mask.gamma then
		s = s ^ mask.gamma
	end
	local edge = mask.edge
	if edge then
		local t = (1 - max(abs(u), abs(v))) / edge
		if t < 1 then
			s = s * t * t * (3 - 2 * t)
		end
	end
	return s
end

---The 8-bit PNG of a mask, for painters that shape the brush on the GPU; nil for any other shape.
---@param shape any
---@return string?
local function texture(shape)
	local id = parse(shape)
	return id and (masks[id].file:gsub("%.r16$", ".png"))
end

return {
	isMask = isMask,
	get = get,
	sample = sample,
	texture = texture,
	wire = wire,
}
