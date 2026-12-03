-- Map light animation: a light carries a list of kinds, each a pure function of game time.

local sin, cos, rad, floor, abs = math.sin, math.cos, math.rad, math.floor, math.abs
local min, max = math.min, math.max
local TWO_PI = math.pi * 2

local LightAnim = {}

LightAnim.FPS = 30
LightAnim.MAX_KINDS = 8

local MIN_PERIOD, MAX_PERIOD = 0.05, 3600
---@type table<string, boolean>
local AXES = { yaw = true, pitch = true }

-- Fields of each kind in file order: { name, default, min, max }.
-- "axis" is yaw or pitch; "to" and "rate" are three numbers (default per component).
---@type table<string, table[]>
local SCHEMA = {
	rotate = { { "axis" }, { "speed", 20, -3600, 3600 } },
	sweep = { { "axis" }, { "amount", 45, -360, 360 }, { "period", 6, MIN_PERIOD, MAX_PERIOD } },
	move = { { "to", 0 }, { "period", 8, MIN_PERIOD, MAX_PERIOD } },
	float = { { "rate", 0 }, { "reach", 60, 0, 5000 } },
	pulse = { { "amount", 0.5, 0, 1 }, { "period", 2, MIN_PERIOD, MAX_PERIOD } },
	flicker = { { "amount", 0.3, 0, 1 }, { "speed", 8, 0.01, 60 } },
	color = { { "to", 1 }, { "period", 4, MIN_PERIOD, MAX_PERIOD } },
	blink = { { "on", 1, 1 / 30, MAX_PERIOD }, { "off", 1, 0, MAX_PERIOD } },
}
LightAnim.KINDS = { "rotate", "sweep", "move", "float", "pulse", "flicker", "color", "blink" }

---@type table<string, boolean>
local VECTORS = { to = true, rate = true }
-- A float's phase is a shift in time: a full phase is this many frames.
local FLOAT_PHASE_FRAMES = 64 * 30

local function num(v, default)
	local n = tonumber(v)
	if n == nil or n ~= n then
		return default
	end
	return n
end

local function cleanEntry(e)
	local fields = type(e) == "table" and SCHEMA[e.kind]
	if not fields then
		return nil
	end
	local out = { kind = e.kind }
	for i = 1, #fields do
		local f = fields[i]
		local name, v = f[1], e[f[1]]
		if name == "axis" then
			if v ~= nil and not AXES[v] then
				return nil
			end
			out.axis = v or "yaw"
		elseif VECTORS[name] then
			local t = type(v) == "table" and v or {}
			out[name] = { num(t[1], f[2]), num(t[2], f[2]), num(t[3], f[2]) }
		else
			out[name] = max(f[3], min(f[4], num(v, f[2])))
		end
	end
	return out
end

--- A checked copy of an animation list; nil when nothing valid is left.
---@param list any
---@return table[]?
function LightAnim.normalize(list)
	if type(list) ~= "table" then
		return nil
	end
	local out = {}
	for i = 1, #list do
		local e = cleanEntry(list[i])
		if e and #out < LightAnim.MAX_KINDS then
			out[#out + 1] = e
		end
	end
	return out[1] and out or nil
end

--- Phase as a fraction of a cycle, 0 to 1; nil for none.
---@return number?
function LightAnim.normalizePhase(v)
	local p = num(v, 0)
	p = p - floor(p)
	return p ~= 0 and p or nil
end

---@return number dx, number dy, number dz
function LightAnim.direction(pitchDeg, yawDeg)
	local p, y = rad(pitchDeg), rad(yawDeg)
	return cos(p) * sin(y), sin(p), cos(p) * cos(y)
end

-- Where in its cycle a kind is, 0 to 1. The frame is wrapped before the divide,
-- so long games keep full precision.
local function cycle(frame, frac, period, phase)
	local frames = period * LightAnim.FPS
	local u = ((frame % frames) + frac) / frames + phase
	return u - floor(u)
end

-- 0 at the start of a cycle, 1 at half, 0 again at the end.
local function thereAndBack(u)
	return 0.5 - 0.5 * cos(TWO_PI * u)
end

-- A sine at `rate` cycles a second, the frame shifted by `shift`.
local function axisSine(frame, frac, rate, shift)
	if rate == 0 then
		return 0
	end
	local frames = LightAnim.FPS / abs(rate)
	local s = sin(TWO_PI * ((((frame + shift) % frames) + frac) / frames))
	return rate > 0 and s or -s
end

local function hash(i)
	local x = sin((i % 1024) * 12.9898) * 43758.5453
	return x - floor(x)
end

-- Smooth noise, 0 to 1, one new value per unit of n.
local function noise(n)
	local i = floor(n)
	local f = n - i
	local a, b = hash(i), hash(i + 1)
	return a + (b - a) * f * f * (3 - 2 * f)
end

--- The light's state at a game frame plus a fraction of one.
--- Fills x, y, z, pitch, yaw, dx, dy, dz, brightness, r, g, b.
---@param light table a light record: pos, color, brightness, type, pitch, yaw, anim, phase
---@param frame number
---@param frac number?
---@param out table? reused when given
---@return table out
function LightAnim.eval(light, frame, frac, out)
	out = out or {}
	frac = frac or 0
	local pos, c = light.pos, light.color
	local x, y, z = pos[1], pos[2], pos[3]
	local pitch = light.pitch or (light.type == "cone" and -90 or 0)
	local yaw = light.yaw or 0
	local br = light.brightness or 1
	local r, g, b = c[1], c[2], c[3]
	local phase = light.phase or 0
	local anim = light.anim
	for i = 1, anim and #anim or 0 do
		local e = anim[i]
		local kind = e.kind
		if kind == "rotate" then
			local speed = e.speed
			if speed ~= 0 then
				local turn = cycle(frame, frac, 360 / abs(speed), phase) * (speed > 0 and 360 or -360)
				if e.axis == "pitch" then
					pitch = pitch + turn
				else
					yaw = yaw + turn
				end
			end
		elseif kind == "sweep" then
			local turn = e.amount * sin(TWO_PI * cycle(frame, frac, e.period, phase))
			if e.axis == "pitch" then
				pitch = pitch + turn
			else
				yaw = yaw + turn
			end
		elseif kind == "move" then
			local k, to = thereAndBack(cycle(frame, frac, e.period, phase)), e.to
			x, y, z = x + to[1] * k, y + to[2] * k, z + to[3] * k
		elseif kind == "float" then
			local rate, reach, shift = e.rate, e.reach, phase * FLOAT_PHASE_FRAMES
			x = x + reach * axisSine(frame, frac, rate[1], shift)
			y = y + reach * axisSine(frame, frac, rate[2], shift)
			z = z + reach * axisSine(frame, frac, rate[3], shift)
		elseif kind == "pulse" then
			br = br * (1 - e.amount * thereAndBack(cycle(frame, frac, e.period, phase)))
		elseif kind == "flicker" then
			br = br * (1 - e.amount * noise((frame + frac) / LightAnim.FPS * e.speed + phase * 64))
		elseif kind == "color" then
			local k, to = thereAndBack(cycle(frame, frac, e.period, phase)), e.to
			r, g, b = r + (to[1] - r) * k, g + (to[2] - g) * k, b + (to[3] - b) * k
		elseif kind == "blink" then
			local total = e.on + e.off
			if cycle(frame, frac, total, phase) * total >= e.on then
				br = 0
			end
		end
	end
	out.x, out.y, out.z = x, y, z
	out.pitch, out.yaw = pitch, yaw
	out.dx, out.dy, out.dz = LightAnim.direction(pitch, yaw)
	out.brightness = br
	out.r, out.g, out.b = r, g, b
	return out
end

--- A point light whose only kind is a float moves in the lights shader, at no cost a frame.
--- Gives its rate per axis, reach and spawn frame; nil for every other light.
---@return number? rx, number? ry, number? rz, number? reach, number? spawnFrame
function LightAnim.shaderFloat(light)
	local anim = light.anim
	if light.type ~= "point" or not anim or #anim ~= 1 or anim[1].kind ~= "float" or anim[1].reach <= 0 then
		return nil
	end
	local rate = anim[1].rate
	return rate[1], rate[2], rate[3], anim[1].reach, -(light.phase or 0) * FLOAT_PHASE_FRAMES
end

--- The list for a symmetry copy placed through x' = ma x + mb z, z' = mc x + md z.
--- A mirror turns the other way; a move follows the matrix.
---@return table[]?
function LightAnim.transformed(anim, ma, mb, mc, md)
	if not anim then
		return nil
	end
	local mirror = ma * md - mb * mc < 0
	local out = {}
	for i = 1, #anim do
		local e = anim[i]
		local kind = e.kind
		if kind == "move" then
			local to = e.to
			e = { kind = kind, to = { ma * to[1] + mb * to[3], to[2], mc * to[1] + md * to[3] }, period = e.period }
		elseif mirror and e.axis == "yaw" then
			if kind == "rotate" then
				e = { kind = kind, axis = "yaw", speed = -e.speed }
			else
				e = { kind = kind, axis = "yaw", amount = -e.amount, period = e.period }
			end
		end
		out[i] = e
	end
	return out
end

local function fmt(n)
	local s = string.format("%.3f", n):gsub("0+$", ""):gsub("%.$", "")
	return s == "-0" and "0" or s
end

--- The list as Lua source on one line, fields in a fixed order.
---@return string
function LightAnim.format(anim)
	local entries = {}
	for i = 1, #anim do
		local e = anim[i]
		local fields = SCHEMA[e.kind]
		local parts = { string.format("kind = %q", e.kind) }
		for j = 1, #fields do
			local name = fields[j][1]
			local v = e[name]
			if name == "axis" then
				parts[#parts + 1] = string.format("axis = %q", v)
			elseif VECTORS[name] then
				parts[#parts + 1] = string.format("%s = { %s, %s, %s }", name, fmt(v[1]), fmt(v[2]), fmt(v[3]))
			else
				parts[#parts + 1] = name .. " = " .. fmt(v)
			end
		end
		entries[i] = "{ " .. table.concat(parts, ", ") .. " }"
	end
	return "{ " .. table.concat(entries, ", ") .. " }"
end

-- Named looks for the panel: one motion and one glow, each with up to two sliders.
local function slider(key, label, unit, lo, hi, default, places, log)
	return { key = key, label = label, unit = unit, min = lo, max = hi, default = default, places = places, log = log }
end
---@type table<string, table<string, table[]>>
local LOOKS = {
	motion = {
		still = {},
		lighthouse = { slider("turn", "TURN", "\194\176/s", -180, 180, 20, 0) },
		scanner = {
			slider("scanCycle", "CYCLE", " s", 0.5, 60, 6, 1, true),
			slider("scanAngle", "ANGLE", "\194\176", 1, 180, 45, 0),
		},
		drift = {
			slider("driftCycle", "CYCLE", " s", 1, 60, 8, 1, true),
			slider("driftReach", "REACH", "", 10, 2000, 300, 0, true),
		},
		float = {
			slider("floatCycle", "CYCLE", " s", 1, 60, 8, 1, true),
			slider("floatReach", "REACH", "", 5, 1000, 60, 0, true),
		},
	},
	glow = {
		steady = {},
		pulse = {
			slider("pulseCycle", "CYCLE", " s", 0.2, 30, 2, 1, true),
			slider("pulseDepth", "DEPTH", "%", 0, 100, 50, 0),
		},
		flicker = {
			slider("flickerRate", "RATE", "/s", 1, 30, 8, 0),
			slider("flickerDepth", "DEPTH", "%", 0, 100, 30, 0),
		},
	},
}
LightAnim.MOTIONS = { "still", "lighthouse", "scanner", "drift", "float" }
LightAnim.GLOWS = { "steady", "pulse", "flicker" }

local function roundTo(v, places)
	local m = 10 ^ places
	return floor(v * m + 0.5) / m
end

--- A look with every slider at its default, still and steady.
---@return table look
function LightAnim.newLook()
	local look = { motion = "still", glow = "steady" }
	for _, group in pairs(LOOKS) do
		for _, sliders in pairs(group) do
			for i = 1, #sliders do
				look[sliders[i].key] = sliders[i].default
			end
		end
	end
	return look
end

--- The sliders of the look picked in a group ("motion" or "glow"), none to two.
---@return table[]
function LightAnim.lookSliders(look, group)
	local g = LOOKS[group]
	return g and g[look[group]] or {}
end

--- Picks the look of a group; false when there is no such look.
---@return boolean
function LightAnim.setLook(look, group, name)
	local g = LOOKS[group]
	if not (g and g[name]) then
		return false
	end
	look[group] = name
	return true
end

--- A slider position, 0 to 1000, as its value.
---@return number
function LightAnim.sliderValue(slider, pos)
	local t = max(0, min(1, (tonumber(pos) or 0) / 1000))
	local v
	if slider.log then
		v = slider.min * (slider.max / slider.min) ^ t
	else
		v = slider.min + (slider.max - slider.min) * t
	end
	return max(slider.min, min(slider.max, roundTo(v, slider.places)))
end

--- A value as its slider position, 0 to 1000.
---@return integer
function LightAnim.sliderPos(slider, value)
	local v = max(slider.min, min(slider.max, value))
	local t
	if slider.log then
		t = math.log(v / slider.min) / math.log(slider.max / slider.min)
	else
		t = (v - slider.min) / (slider.max - slider.min)
	end
	return floor(t * 1000 + 0.5)
end

---@return string
function LightAnim.valueText(slider, value)
	return string.format("%." .. slider.places .. "f", value) .. slider.unit
end

--- The animation list of a look. Drift runs along the yaw; a point light has no aim to turn.
--- Float wanders level with the ground, its two axes at different rates.
---@return table[]?
function LightAnim.lookAnim(look, yawDeg, lightType)
	local list = {}
	local aims = lightType ~= "point"
	if look.motion == "lighthouse" and aims and look.turn ~= 0 then
		list[#list + 1] = { kind = "rotate", axis = "yaw", speed = look.turn }
	elseif look.motion == "scanner" and aims then
		list[#list + 1] = { kind = "sweep", axis = "yaw", amount = look.scanAngle, period = look.scanCycle }
	elseif look.motion == "drift" then
		local y = rad(yawDeg or 0)
		local reach = look.driftReach
		list[#list + 1] = { kind = "move", to = { sin(y) * reach, 0, cos(y) * reach }, period = look.driftCycle }
	elseif look.motion == "float" then
		local c = look.floatCycle
		list[#list + 1] =
			{ kind = "float", rate = { roundTo(1 / c, 3), 0, roundTo(0.71 / c, 3) }, reach = look.floatReach }
	end
	if look.glow == "pulse" then
		list[#list + 1] = { kind = "pulse", amount = look.pulseDepth / 100, period = look.pulseCycle }
	elseif look.glow == "flicker" then
		list[#list + 1] = { kind = "flicker", amount = look.flickerDepth / 100, speed = look.flickerRate }
	end
	return LightAnim.normalize(list)
end

return LightAnim
