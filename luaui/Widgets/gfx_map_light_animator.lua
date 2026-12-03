local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Map Light Animator",
		desc = "Moves the map lights that carry an animation list (rotate, sweep, move, pulse, flicker, color, blink)",
		author = "PtaQ",
		date = "2026-11-29",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

-- Whoever owns a light (the light placer, a map's lights loader) spawns it and hands it
-- over with track(); each draw frame the light is rewritten in place under its own id.
-- A point light that only floats is written once: the lights shader moves it.

local LightAnim = VFS.Include("luaui/Include/light_anim.lua")

local spGetGameFrame = Spring.GetGameFrame
local spGetFrameTimeOffset = Spring.GetFrameTimeOffset
local spGetGameSpeed = Spring.GetGameSpeed
local spGetTimer = Spring.GetTimer
local spDiffTimers = Spring.DiffTimers
local evalLight = LightAnim.eval
local FPS = LightAnim.FPS

---@type table<any, {light: table, spawnFrame: number}>
local tracked = {}
local trackedCount = 0
---@type table<any, boolean>
local inShader = {}
local shaderCount = 0
---@type table?
local api
local state = {}
local lastFrame, lastFrac

-- Frames the animation ran on the wall clock while the game was paused.
local playPaused = false
---@type number
local pausedFrames = 0
---@type any
local pausedAt

local function clear()
	tracked = {}
	trackedCount = 0
	inShader = {}
	shaderCount = 0
end

-- The renderer reloading drops every light: writing one again would bring back a ghost.
local function checkRenderer()
	local now = WG.lightsgl4
	if now ~= api then
		api = now
		clear()
	end
	return api
end

local function animTime()
	local frame, frac = spGetGameFrame(), spGetFrameTimeOffset() or 0
	if not playPaused then
		return frame, frac
	end
	local _, _, paused = spGetGameSpeed()
	if paused then
		pausedAt = pausedAt or spGetTimer()
		return frame, frac + pausedFrames + spDiffTimers(spGetTimer(), pausedAt) * FPS
	end
	if pausedAt then
		pausedFrames = pausedFrames + spDiffTimers(spGetTimer(), pausedAt) * FPS
		pausedAt = nil
	end
	return frame, frac + pausedFrames
end

local function write(lights, id, entry, s)
	local l = entry.light
	local br = s.brightness
	local r, g, b = s.r * br, s.g * br, s.b * br
	local radius = l.radius or 200
	local mf, sp, sc, lf = l.modelfactor or 1, l.specular or 1, l.scattering or 1, l.lensflare or 0
	local x, y, z = s.x, s.y, s.z
	local spawn = entry.spawnFrame
	if l.type == "cone" then
		local theta = l.theta or 0.5
		lights.AddConeLight(
			id,
			nil,
			nil,
			nil,
			x,
			y,
			z,
			radius,
			r,
			g,
			b,
			1,
			s.dx,
			s.dy,
			s.dz,
			theta,
			0,
			mf,
			sp,
			sc,
			lf,
			spawn,
			0,
			1,
			0
		)
	elseif l.type == "beam" then
		local len = l.beamLength or 300
		local ex, ey, ez = x + s.dx * len, y + s.dy * len, z + s.dz * len
		lights.AddBeamLight(
			id,
			nil,
			nil,
			nil,
			x,
			y,
			z,
			radius,
			r,
			g,
			b,
			1,
			ex,
			ey,
			ez,
			radius,
			0,
			mf,
			sp,
			sc,
			lf,
			spawn,
			0,
			1,
			0
		)
	else
		lights.AddPointLight(id, nil, nil, nil, x, y, z, radius, r, g, b, 1, 0, 0, 0, 0, mf, sp, sc, lf, spawn, 0, 1, 0)
	end
end

--- Stops animating a light. Call it before the light is removed.
local function untrack(id)
	if id == nil then
		return
	end
	if tracked[id] then
		tracked[id] = nil
		trackedCount = trackedCount - 1
	end
	if inShader[id] then
		inShader[id] = nil
		shaderCount = shaderCount - 1
	end
end

--- Animates a spawned light from now on. `light` is its record (type, pos, color,
--- brightness, radius, pitch, yaw, theta, beamLength, anim, phase), kept by reference.
---@return boolean tracked
local function track(id, light)
	local lights = checkRenderer()
	if not (lights and id and type(light) == "table" and light.anim) then
		return false
	end
	untrack(id)
	local rx, ry, rz, reach, spawn = LightAnim.shaderFloat(light)
	if rx then
		local pos, c, br = light.pos, light.color, light.brightness or 1
		local mf, sp, sc, lf = light.modelfactor or 1, light.specular or 1, light.scattering or 1, light.lensflare or 0
		local radius = light.radius or 200
		-- the second colour slot of a point light is its motion: rate per axis, minus the reach
		lights.AddPointLight(
			id,
			nil,
			nil,
			nil,
			pos[1],
			pos[2],
			pos[3],
			radius,
			c[1] * br,
			c[2] * br,
			c[3] * br,
			1,
			rx,
			ry,
			rz,
			-reach,
			mf,
			sp,
			sc,
			lf,
			spawn,
			0,
			1,
			0
		)
		inShader[id] = true
		shaderCount = shaderCount + 1
		return true
	end
	trackedCount = trackedCount + 1
	local entry = { light = light, spawnFrame = spGetGameFrame() }
	tracked[id] = entry
	local frame, frac = animTime()
	write(lights, id, entry, evalLight(light, frame, frac, state))
	return true
end

function widget:Initialize()
	WG.LightAnimator = {
		track = track,
		untrack = untrack,
		-- lights rewritten every frame, and lights the shader moves
		count = function()
			return trackedCount
		end,
		shaderCount = function()
			return shaderCount
		end,
		-- true: lights keep moving on the wall clock while the game is paused
		setPlayPaused = function(on)
			playPaused = on and true or false
		end,
		getPlayPaused = function()
			return playPaused
		end,
	}
end

function widget:Shutdown()
	WG.LightAnimator = nil
end

function widget:Update()
	if trackedCount == 0 then
		return
	end
	local lights = checkRenderer()
	if not lights then
		return
	end
	local frame, frac = animTime()
	if frame == lastFrame and frac == lastFrac then
		return
	end
	lastFrame, lastFrac = frame, frac
	for id, entry in pairs(tracked) do
		write(lights, id, entry, evalLight(entry.light, frame, frac, state))
	end
end
