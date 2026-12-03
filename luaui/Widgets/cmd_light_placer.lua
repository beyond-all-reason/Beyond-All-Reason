function widget:GetInfo()
	return {
		name = "Light Placer",
		desc = "Brush tool for placing, arranging, and removing deferred GL4 lights on the map",
		author = "PtaQ",
		date = "2026",
		license = "GNU GPL, v2 or later",
		layer = 1000000,
		enabled = false,
	}
end

----------------------------------------------------------------
-- Localize engine calls
----------------------------------------------------------------
local Echo = Spring.Echo
local GetMouseState = Spring.GetMouseState
local GetModKeyState = Spring.GetModKeyState
local GetKeyState = Spring.GetKeyState
local TraceScreenRay = Spring.TraceScreenRay
local GetGroundHeight = Spring.GetGroundHeight

local glColor = gl.Color
local glLineWidth = gl.LineWidth
local glBeginEnd = gl.BeginEnd
local glVertex = gl.Vertex
local glDepthTest = gl.DepthTest
local GL_LINES = GL.LINES
local GL_LINE_LOOP = GL.LINE_LOOP

----------------------------------------------------------------
-- Constants
----------------------------------------------------------------
local SAVE_DIR = "lightmaps/"

local CIRCLE_SEGMENTS = 48
local DEFAULT_RADIUS = 200
local MIN_RADIUS = 8
local MAX_RADIUS = 2000
local RADIUS_STEP = 8
local ROTATION_STEP = 3
local COLOR_STEP = 0.05
local BRIGHTNESS_STEP = 0.1
local LIGHT_RADIUS_STEP = 10
local ELEVATION_STEP = 5
local KEYSYMS_SPACE = 0x20

local floor = math.floor
local max = math.max
local min = math.min
local cos = math.cos
local sin = math.sin
local pi = math.pi
local sqrt = math.sqrt
local rad = math.rad

local BrushShapes = require("common/brush_shapes")
local LightAnim = VFS.Include("luaui/Include/light_anim.lua")

----------------------------------------------------------------
-- Light type defaults
----------------------------------------------------------------
local LIGHT_DEFAULTS = {
	point = {
		radius = 300,
		color = { 1.0, 0.9, 0.7 },
		brightness = 0.5,
		modelfactor = 1.0,
		specular = 1.0,
		scattering = 1.0,
		lensflare = 0.0,
	},
	cone = {
		radius = 500,
		color = { 1.0, 0.95, 0.8 },
		brightness = 0.5,
		modelfactor = 1.0,
		specular = 1.0,
		scattering = 1.0,
		lensflare = 0.0,
		theta = 0.5, -- half-angle radians (~28 degrees)
		pitch = -90, -- degrees, pointing straight down by default
		yaw = 0,
		roll = 0,
	},
	beam = {
		radius = 200,
		color = { 0.8, 0.9, 1.0 },
		brightness = 0.5,
		modelfactor = 1.0,
		specular = 1.0,
		scattering = 1.0,
		lensflare = 0.0,
		beamLength = 300,
		pitch = 0,
		yaw = 0,
		roll = 0,
	},
}

----------------------------------------------------------------
-- State
----------------------------------------------------------------
---@class LightPlacerState
---@field active boolean
---@field mode string? `"point"`, `"scatter"` or `"remove"`.
---@field lightType string `"point"`, `"cone"` or `"beam"`.
---@field shape string
---@field radius number
---@field rotation number
---@field lightCount number
---@field cadence number
---@field distribution string
---@field lightRadius number
---@field color [number, number, number]
---@field brightness number
---@field modelfactor number
---@field specular number
---@field scattering number
---@field lensflare number
---@field pitch number
---@field yaw number
---@field roll number
---@field theta number
---@field beamLength number
---@field elevation number
---@field soft boolean SOFT look: no haze, no shine, elevation tied to the radius.
---@field anim table[]? Animation list new lights get.
---@field look table The panel's look (LightAnim.newLook) the list is made from.
---@field phase number? 0 to 1, shifts the animation of new lights.
---@field randomPhase boolean Each new light gets its own phase.
---@field dragging boolean
---@field dragAction string? `"place"` or `"remove"` during a drag.
---@field placeTimer number
local lp = {
	active = false,
	mode = nil, -- "point", "scatter", "remove"
	lightType = "point", -- "point", "cone", "beam"
	shape = "circle",
	radius = DEFAULT_RADIUS,
	rotation = 0,
	lightCount = 5,
	cadence = 1, -- 1-1000 logarithmic (higher = faster); 1 = one stamp every 2 s
	distribution = "random", -- "random", "regular", "clustered"

	-- Light parameters (current)
	lightRadius = 300,
	color = { 1.0, 0.9, 0.7 },
	brightness = 0.5,
	modelfactor = 1.0,
	specular = 1.0,
	scattering = 1.0,
	lensflare = 0.0,

	-- Cone/beam direction (Euler angles in degrees)
	pitch = -45,
	yaw = 0,
	roll = 0,

	-- Cone specific
	theta = 0.5,

	-- Beam specific
	beamLength = 300,

	-- Elevation offset above ground
	elevation = 20,

	soft = false,
	anim = nil,
	look = LightAnim.newLook(),
	phase = nil,
	randomPhase = false,

	dragging = false,
	dragAction = nil,
	placeTimer = 0,
}

-- What the panel shows of the look: per group its name and sliders (label, text, pos).
---@type table<string, table>
local lookUI = { motion = {}, glow = {} }
local animFromLook = true
local lookYaw, lookType

local function refreshLookUI()
	for group, ui in pairs(lookUI) do
		local sliders = LightAnim.lookSliders(lp.look, group)
		ui.name = lp.look[group]
		for i = 1, 2 do
			local s = sliders[i]
			local v = s and lp.look[s.key]
			ui[i] = s and { label = s.label, text = LightAnim.valueText(s, v), pos = LightAnim.sliderPos(s, v) } or nil
		end
	end
end
refreshLookUI()

local function applyLook()
	animFromLook = true
	lookYaw, lookType = lp.yaw, lp.lightType
	lp.anim = LightAnim.lookAnim(lp.look, lp.yaw, lp.lightType)
	refreshLookUI()
end

-- The list new lights get. A look's list follows the light type, and a drift the yaw.
local function currentAnim()
	if animFromLook and (lookType ~= lp.lightType or (lp.look.motion == "drift" and lookYaw ~= lp.yaw)) then
		applyLook()
	end
	return lp.anim
end

-- SOFT: no glow ball in the air, no streak, and high enough that the ground
-- under the light does not burn to a dot.
---@type number[]?
local softBefore
local function applySoft()
	lp.scattering, lp.specular = 0, 0
	lp.elevation = max(0, min(2000, floor(lp.lightRadius / 3 + 0.5)))
end

local function setSoft(on)
	on = on and true or false
	if on == lp.soft then
		return
	end
	lp.soft = on
	if lp.soft then
		softBefore = { lp.scattering, lp.specular, lp.elevation }
		applySoft()
	elseif softBefore then
		lp.scattering, lp.specular, lp.elevation = softBefore[1], softBefore[2], softBefore[3]
		softBefore = nil
	end
end

-- A value set by hand that SOFT holds ends SOFT; the other values stay.
local function leaveSoft()
	lp.soft = false
	softBefore = nil
end

local function setLightRadiusValue(v)
	lp.lightRadius = max(10, min(5000, v))
	if lp.soft then
		applySoft()
	end
end

local function setElevationValue(v)
	lp.elevation = max(0, min(2000, v))
	leaveSoft()
end

-- Cursor preview light (removed on deactivate)
---@type {id: integer?, shape: string?}
local previewLight = { id = nil, shape = nil }
-- Last-applied preview params; the cursor is quantized to whole elmos so
-- sub-elmo jitter does not rebuild the light.
---@class LightPreviewLast
---@field valid boolean
---@field x number?
---@field z number?
---@field lightType string?
---@field r number?
---@field g number?
---@field b number?
---@field brightness number?
---@field lightRadius number?
---@field pitch number?
---@field yaw number?
---@field theta number?
---@field elevation number?
---@field beamLength number?
---@field modelfactor number?
---@field specular number?
---@field scattering number?
---@field anim table[]?
---@field phase number?
local previewLast = { valid = false }

-- Armed preset: MousePress places the whole preset at the cursor, and the
-- preview shows all its lights following the cursor.
---@type table?
local pendingPreset = nil -- presetData (with .lights array) or nil
---@type {shape: string, id: integer}[]
local presetPreviewLights = {} -- array of { shape, id }
---@type {valid: boolean, x: number?, z: number?, count: integer?, elevation: number?}
local presetPreviewLast = { valid = false }

----------------------------------------------------------------
-- Builtin presets
----------------------------------------------------------------
local BUILTIN_PRESETS = {
	{
		name = "Fireflies",
		desc = "20 small warm yellow-green point lights scattered loosely",
		lights = (function()
			local t = {}
			for i = 1, 20 do
				local angle = (i / 20) * 2 * pi + (i % 3) * 0.4
				local dist = 60 + (i * 23) % 160
				t[i] = {
					type = "point",
					offsetX = cos(angle) * dist,
					offsetZ = sin(angle) * dist,
					radius = 25 + (i % 5) * 8,
					color = { 0.6 + (i % 3) * 0.1, 0.8, 0.25 + (i % 4) * 0.05 },
					brightness = 0.15 + (i % 4) * 0.05,
					modelfactor = 1,
					specular = 0.1,
					scattering = 0.8,
					lensflare = 0.15,
				}
			end
			return t
		end)(),
	},
	{
		name = "Campfire",
		desc = "1 large warm orange core + 5 small red-orange embers",
		lights = {
			{
				type = "point",
				offsetX = 0,
				offsetZ = 0,
				radius = 120,
				color = { 1.0, 0.55, 0.15 },
				brightness = 1.5,
				modelfactor = 1,
				specular = 0.5,
				scattering = 1.2,
				lensflare = 0.3,
			},
			{
				type = "point",
				offsetX = 20,
				offsetZ = 15,
				radius = 35,
				color = { 1.0, 0.3, 0.1 },
				brightness = 0.6,
				modelfactor = 1,
				specular = 0.2,
				scattering = 0.5,
				lensflare = 0,
			},
			{
				type = "point",
				offsetX = -25,
				offsetZ = 10,
				radius = 30,
				color = { 1.0, 0.35, 0.08 },
				brightness = 0.5,
				modelfactor = 1,
				specular = 0.2,
				scattering = 0.5,
				lensflare = 0,
			},
			{
				type = "point",
				offsetX = 5,
				offsetZ = -20,
				radius = 32,
				color = { 1.0, 0.4, 0.12 },
				brightness = 0.55,
				modelfactor = 1,
				specular = 0.2,
				scattering = 0.5,
				lensflare = 0,
			},
			{
				type = "point",
				offsetX = -15,
				offsetZ = -18,
				radius = 28,
				color = { 1.0, 0.32, 0.1 },
				brightness = 0.4,
				modelfactor = 1,
				specular = 0.15,
				scattering = 0.4,
				lensflare = 0,
			},
			{
				type = "point",
				offsetX = 30,
				offsetZ = -5,
				radius = 30,
				color = { 1.0, 0.38, 0.1 },
				brightness = 0.5,
				modelfactor = 1,
				specular = 0.2,
				scattering = 0.5,
				lensflare = 0,
			},
		},
	},
	{
		name = "Spotlight Stage",
		desc = "3 colored cone lights at 120-degree spacing pointing down",
		lights = {
			{
				type = "cone",
				offsetX = 0,
				offsetZ = -80,
				radius = 300,
				color = { 1.0, 0.2, 0.2 },
				brightness = 2.0,
				modelfactor = 1,
				specular = 1.0,
				scattering = 0.3,
				lensflare = 0.5,
				theta = 0.3,
				pitch = -80,
				yaw = 0,
				roll = 0,
			},
			{
				type = "cone",
				offsetX = 69,
				offsetZ = 40,
				radius = 300,
				color = { 0.2, 1.0, 0.2 },
				brightness = 2.0,
				modelfactor = 1,
				specular = 1.0,
				scattering = 0.3,
				lensflare = 0.5,
				theta = 0.3,
				pitch = -80,
				yaw = 120,
				roll = 0,
			},
			{
				type = "cone",
				offsetX = -69,
				offsetZ = 40,
				radius = 300,
				color = { 0.2, 0.3, 1.0 },
				brightness = 2.0,
				modelfactor = 1,
				specular = 1.0,
				scattering = 0.3,
				lensflare = 0.5,
				theta = 0.3,
				pitch = -80,
				yaw = 240,
				roll = 0,
			},
		},
	},
	{
		name = "Bioluminescent Pool",
		desc = "8 teal point lights in a ring pattern",
		lights = (function()
			local t = {}
			for i = 1, 8 do
				local angle = (i / 8) * 2 * pi
				t[i] = {
					type = "point",
					offsetX = cos(angle) * 100,
					offsetZ = sin(angle) * 100,
					radius = 60,
					color = { 0.1, 0.7, 0.65 },
					brightness = 0.6,
					modelfactor = 1,
					specular = 0.3,
					scattering = 1.2,
					lensflare = 0.1,
				}
			end
			return t
		end)(),
	},
}

----------------------------------------------------------------
-- Placed lights tracking
----------------------------------------------------------------
---@type table<integer, table?>
local placedLights = {} -- { [instanceID] = lightDef }
---@type {action: string, lights: table[]}[]
local undoStack = {} -- { { action="add"|"remove", lights={...} }, ... }
---@type {action: string, lights: table[]}[]
local redoStack = {}
local MAX_UNDO = 100

----------------------------------------------------------------
-- Utility: Euler angles to direction vector
----------------------------------------------------------------
local eulerToDirection = LightAnim.direction

----------------------------------------------------------------
-- Utility: Beam endpoint from position, angles, and length
----------------------------------------------------------------
local function beamEndpoint(px, py, pz, pitchDeg, yawDeg, length)
	local dx, dy, dz = eulerToDirection(pitchDeg, yawDeg)
	return px + dx * length, py + dy * length, pz + dz * length
end

----------------------------------------------------------------
-- Utility: shape containment test
----------------------------------------------------------------
local function isInsideShape(dx, dz, radius, shape, rotDeg)
	-- Shared point-in-shape test (common/brush_shapes.lua); the light placer only
	-- offers circle and square.
	return (BrushShapes.isInside(dx, dz, radius, shape, rotDeg))
end

----------------------------------------------------------------
-- Utility: generate scatter positions
----------------------------------------------------------------
local function generateScatterPositions(cx, cz, radius, count, shape, rotDeg, distribution)
	local positions = {}
	if distribution == "random" then
		local attempts = 0
		while #positions < count and attempts < count * 10 do
			local dx = (math.random() * 2 - 1) * radius
			local dz = (math.random() * 2 - 1) * radius
			if isInsideShape(dx, dz, radius, shape, rotDeg) then
				positions[#positions + 1] = { cx + dx, cz + dz }
			end
			attempts = attempts + 1
		end
	elseif distribution == "regular" then
		local spacing = radius * 2 / max(math.ceil(sqrt(count)), 1)
		local halfR = radius
		local placed = 0
		local gz = -halfR
		while gz <= halfR and placed < count do
			local gx = -halfR
			while gx <= halfR and placed < count do
				if isInsideShape(gx, gz, radius, shape, rotDeg) then
					positions[#positions + 1] = { cx + gx, cz + gz }
					placed = placed + 1
				end
				gx = gx + spacing
			end
			gz = gz + spacing
		end
	elseif distribution == "clustered" then
		local clusterCount = max(floor(count / 4), 1)
		local perCluster = max(floor(count / clusterCount), 1)
		for _ = 1, clusterCount do
			local cdx = (math.random() * 2 - 1) * radius * 0.6
			local cdz = (math.random() * 2 - 1) * radius * 0.6
			if isInsideShape(cdx, cdz, radius, shape, rotDeg) then
				for _ = 1, perCluster do
					local ox = cdx + (math.random() * 2 - 1) * radius * 0.25
					local oz = cdz + (math.random() * 2 - 1) * radius * 0.25
					if isInsideShape(ox, oz, radius, shape, rotDeg) then
						positions[#positions + 1] = { cx + ox, cz + oz }
					end
				end
			end
		end
	end
	return positions
end

----------------------------------------------------------------
-- Spawn one GL4 deferred light for a definition at a world position and
-- return its instance id. Placed lights, the cursor preview and the preset
-- ghosts all spawn here.
----------------------------------------------------------------
local function spawnLight(api, def, px, py, pz)
	local br = def.brightness
	local r, g, b = def.color[1] * br, def.color[2] * br, def.color[3] * br
	local ltype = def.type
	if ltype == "point" then
		return api.AddPointLight(
			nil,
			nil,
			nil,
			nil,
			px,
			py,
			pz,
			def.radius,
			r,
			g,
			b,
			1.0,
			0,
			0,
			0,
			0,
			def.modelfactor,
			def.specular,
			def.scattering,
			def.lensflare,
			nil,
			0,
			1,
			0
		)
	elseif ltype == "cone" then
		local dx, dy, dz = eulerToDirection(def.pitch or -90, def.yaw or 0)
		return api.AddConeLight(
			nil,
			nil,
			nil,
			nil,
			px,
			py,
			pz,
			def.radius,
			r,
			g,
			b,
			1.0,
			dx,
			dy,
			dz,
			def.theta or 0.5,
			0,
			def.modelfactor,
			def.specular,
			def.scattering,
			def.lensflare,
			nil,
			0,
			1,
			0
		)
	elseif ltype == "beam" then
		local ex, ey, ez = beamEndpoint(px, py, pz, def.pitch or 0, def.yaw or 0, def.beamLength or 300)
		return api.AddBeamLight(
			nil,
			nil,
			nil,
			nil,
			px,
			py,
			pz,
			def.radius,
			r,
			g,
			b,
			1.0,
			ex,
			ey,
			ez,
			def.radius,
			0,
			def.modelfactor,
			def.specular,
			def.scattering,
			def.lensflare,
			nil,
			0,
			1,
			0
		)
	end
	return nil
end

-- Hands a spawned light that carries an animation to the animator widget.
-- The light needs its pos.
local function trackAnimated(instanceID, light)
	---@type table?
	local animator = WG.LightAnimator
	if animator and light.anim then
		animator.track(instanceID, light)
	end
end

---@type table?
local animatorSeen

local function untrackAnimated(instanceID)
	---@type table?
	local animator = WG.LightAnimator
	if animator then
		animator.untrack(instanceID)
	end
end

-- A copy of a light definition with the fields the spawn reads filled in.
-- Built-in presets and every file the tool writes carry them all; a hand-written
-- preset may leave some out.
local function withLightDefaults(l)
	return {
		type = l.type or "point",
		radius = l.radius or 200,
		color = l.color or { 1, 1, 1 },
		brightness = l.brightness or 1,
		modelfactor = l.modelfactor or 1,
		specular = l.specular or 1,
		scattering = l.scattering or 1,
		lensflare = l.lensflare or 0,
		pitch = l.pitch,
		yaw = l.yaw,
		roll = l.roll,
		theta = l.theta,
		beamLength = l.beamLength,
		elevation = l.elevation,
		anim = LightAnim.normalize(l.anim),
		phase = LightAnim.normalizePhase(l.phase),
	}
end

----------------------------------------------------------------
-- Add one GL4 deferred light and track it. absY places it at that height
-- instead of elevation above the ground (the clone tool pastes lights before
-- the pasted terrain has reached the ground).
----------------------------------------------------------------
local function addOneLight(px, pz, lightDef, absY)
	local lightsAPI = WG.lightsgl4
	if not lightsAPI then
		return nil
	end
	-- Fields the definition leaves out get the same defaults as the preset ghost,
	-- so a light lands looking like its ghost and records every field.
	lightDef = withLightDefaults(lightDef)

	local py = GetGroundHeight(px, pz)
	if not py then
		py = 0
	end
	-- Per-light elevation (e.g. from a save) wins over the live slider.
	local elevation = lightDef.elevation or lp.elevation
	py = absY or (py + elevation)

	local instanceID = spawnLight(lightsAPI, lightDef, px, py, pz)
	if instanceID then
		local record = {
			instanceID = instanceID,
			type = lightDef.type,
			pos = { px, py, pz },
			radius = lightDef.radius,
			color = { lightDef.color[1], lightDef.color[2], lightDef.color[3] },
			brightness = lightDef.brightness,
			modelfactor = lightDef.modelfactor,
			specular = lightDef.specular,
			scattering = lightDef.scattering,
			lensflare = lightDef.lensflare,
			pitch = lightDef.pitch,
			yaw = lightDef.yaw,
			roll = lightDef.roll,
			theta = lightDef.theta,
			beamLength = lightDef.beamLength,
			elevation = elevation,
			anim = lightDef.anim,
			phase = lightDef.phase,
		}
		placedLights[instanceID] = record
		trackAnimated(instanceID, record)
		return record
	end
	return nil
end

----------------------------------------------------------------
-- Remove a placed light from the deferred renderer
----------------------------------------------------------------
local function removeOneLight(instanceID)
	local lightsAPI = WG.lightsgl4
	if not lightsAPI then
		return
	end
	local record = placedLights[instanceID]
	if not record then
		return
	end

	local lightShape
	if record.type == "point" then
		lightShape = "point"
	elseif record.type == "cone" then
		lightShape = "cone"
	elseif record.type == "beam" then
		lightShape = "beam"
	end
	untrackAnimated(instanceID)
	lightsAPI.RemoveLight(lightShape, instanceID, nil)
	placedLights[instanceID] = nil
end

----------------------------------------------------------------
-- Build current light definition from state
----------------------------------------------------------------
local function buildLightDef()
	return {
		type = lp.lightType,
		radius = lp.lightRadius,
		color = { lp.color[1], lp.color[2], lp.color[3] },
		brightness = lp.brightness,
		modelfactor = lp.modelfactor,
		specular = lp.specular,
		scattering = lp.scattering,
		lensflare = lp.lensflare,
		pitch = lp.pitch,
		yaw = lp.yaw,
		roll = lp.roll,
		theta = lp.theta,
		beamLength = lp.beamLength,
		anim = currentAnim(),
		phase = lp.phase,
	}
end

----------------------------------------------------------------
-- Undo / Redo
----------------------------------------------------------------
-- While placeSymmetric fans one stamp out to its copies, their entries gather
-- here and land as one undo step.
---@type {action: string?, lights: table[]}?
local undoGroup = nil

local function pushUndo(action, lights)
	if undoGroup then
		undoGroup.action = action
		for _, rec in ipairs(lights) do
			undoGroup.lights[#undoGroup.lights + 1] = rec
		end
		return
	end
	if #undoStack >= MAX_UNDO then
		table.remove(undoStack, 1)
	end
	undoStack[#undoStack + 1] = { action = action, lights = lights }
	redoStack = {}
	-- Every light edit passes here: the project has unsaved changes.
	---@type table?
	local mp = WG.MapProject
	if mp and mp.markDirty then
		mp.markDirty("lights")
	end
end

local function echoHistory(step, entry, left)
	local name = entry.action == "add" and "Add" or "Remove"
	Echo(string.format("[Light Placer] %s: %s %d light(s) (%d left)", step, name, #entry.lights, left))
end

local function doUndo()
	if #undoStack == 0 then
		Echo("[Light Placer] Nothing to undo")
		return
	end
	local entry = undoStack[#undoStack]
	undoStack[#undoStack] = nil

	if entry.action == "add" then
		local removed = {}
		for _, rec in ipairs(entry.lights) do
			if placedLights[rec.instanceID] then
				removed[#removed + 1] = placedLights[rec.instanceID]
				removeOneLight(rec.instanceID)
			end
		end
		redoStack[#redoStack + 1] = { action = "add", lights = removed }
	elseif entry.action == "remove" then
		local restored = {}
		for _, rec in ipairs(entry.lights) do
			local newRec = addOneLight(rec.pos[1], rec.pos[3], rec)
			if newRec then
				restored[#restored + 1] = newRec
			end
		end
		redoStack[#redoStack + 1] = { action = "remove", lights = restored }
	end
	echoHistory("Undo", entry, #undoStack)
end

local function doRedo()
	if #redoStack == 0 then
		Echo("[Light Placer] Nothing to redo")
		return
	end
	local entry = redoStack[#redoStack]
	redoStack[#redoStack] = nil

	if entry.action == "add" then
		-- Redo an add: place again the lights undo removed
		local restored = {}
		for _, rec in ipairs(entry.lights) do
			local newRec = addOneLight(rec.pos[1], rec.pos[3], rec)
			if newRec then
				restored[#restored + 1] = newRec
			end
		end
		undoStack[#undoStack + 1] = { action = "add", lights = restored }
	elseif entry.action == "remove" then
		-- Redo a remove: remove again the lights undo restored
		local removed = {}
		for _, rec in ipairs(entry.lights) do
			if placedLights[rec.instanceID] then
				removed[#removed + 1] = placedLights[rec.instanceID]
				removeOneLight(rec.instanceID)
			end
		end
		undoStack[#undoStack + 1] = { action = "remove", lights = removed }
	end
	echoHistory("Redo", entry, #redoStack)
end

----------------------------------------------------------------
-- Place lights (scatter or point mode). A symmetry copy passes the matrix
-- (x' = ma x + mb z, z' = mc x + md z) that maps the original onto it: the
-- scatter layout and a cone or beam aim are turned or mirrored with it.
----------------------------------------------------------------
local function placeAtPosition(worldX, worldZ, ma, mb, mc, md)
	local lightDef = buildLightDef()
	local added = {}
	if ma and lightDef.type ~= "point" then
		local y = rad(lightDef.yaw or 0)
		local sx, sz = sin(y), cos(y)
		lightDef.yaw = math.deg(math.atan2(ma * sx + mb * sz, mc * sx + md * sz)) % 360
	end
	if ma then
		lightDef.anim = LightAnim.transformed(lightDef.anim, ma, mb, mc, md)
	end
	local randomPhase = lp.randomPhase and lightDef.anim ~= nil

	if lp.mode == "point" then
		if randomPhase then
			lightDef.phase = math.random()
		end
		local rec = addOneLight(worldX, worldZ, lightDef)
		if rec then
			added[#added + 1] = rec
		end
	elseif lp.mode == "scatter" then
		local positions =
			generateScatterPositions(worldX, worldZ, lp.radius, lp.lightCount, lp.shape, lp.rotation, lp.distribution)
		for _, pos in ipairs(positions) do
			if ma then
				local dx, dz = pos[1] - worldX, pos[2] - worldZ
				pos[1], pos[2] = worldX + ma * dx + mb * dz, worldZ + mc * dx + md * dz
			end
			if randomPhase then
				lightDef.phase = math.random()
			end
			local rec = addOneLight(pos[1], pos[2], lightDef)
			if rec then
				added[#added + 1] = rec
			end
		end
	end

	if #added > 0 then
		pushUndo("add", added)
	end
end

----------------------------------------------------------------
-- Remove lights within brush area
----------------------------------------------------------------
local function removeAtPosition(worldX, worldZ, ma, mb, mc, md)
	local removed = {}
	for _, rec in pairs(placedLights) do
		local dx = rec.pos[1] - worldX
		local dz = rec.pos[3] - worldZ
		if ma then
			-- back into the original brush's frame (the matrix is orthogonal)
			dx, dz = ma * dx + mc * dz, mb * dx + md * dz
		end
		if isInsideShape(dx, dz, lp.radius, lp.shape, lp.rotation) then
			removed[#removed + 1] = rec
		end
	end
	if #removed > 0 then
		for _, rec in ipairs(removed) do
			removeOneLight(rec.instanceID)
		end
		pushUndo("remove", removed)
	end
end

-- The matrix that maps the original brush onto a symmetry copy: a turn by the
-- copy's extra rotation, or for a mirror copy a reflection across the axis
-- halfway between the two rotations. Nothing for the original itself.
local function copyMatrix(p, rot)
	local pr = p.rot or rot
	if p.mirror then
		local t = rad(pr + rot)
		local c2, s2 = cos(t), sin(t)
		return c2, s2, s2, -c2
	end
	if pr == rot then
		return nil
	end
	local t = rad(pr - rot)
	local c, s = cos(t), sin(t)
	return c, -s, s, c
end

-- Apply the TerraformBrush grid snap and symmetric fan-out to a placement call;
-- each copy gets its copyMatrix, and all copies are one undo step.
local function placeSymmetric(fn, cx, cz)
	local tb = WG.TerraformBrush
	local rot = lp.rotation or 0
	if tb and tb.getState then
		local st = tb.getState()
		if st.angleSnap then
			rot = st.rotationDeg or rot
		end
		if st.gridSnap and tb.snapWorld then
			cx, cz = tb.snapWorld(cx, cz, rot)
		end
		if st.symmetryActive and tb.getSymmetricPositions then
			local positions = tb.getSymmetricPositions(cx, cz, rot)
			if positions and #positions > 0 then
				undoGroup = { lights = {} }
				-- A copy that errors must not leave the group open: every later
				-- undo entry would gather into it and never reach the stack.
				local ok, err = pcall(function()
					for _, p in ipairs(positions) do
						fn(p.x, p.z, copyMatrix(p, rot))
					end
				end)
				local group = undoGroup
				undoGroup = nil
				if group and group.action then
					pushUndo(group.action, group.lights)
				end
				if not ok then
					error(err, 0)
				end
				return
			end
		end
	end
	fn(cx, cz)
end

----------------------------------------------------------------
-- Save / Load
----------------------------------------------------------------
local function getMapName()
	local mapName = Game.mapName or "unknown"
	return mapName:gsub("[^%w_%-]", "_")
end

-- The animation fields of a light as file lines; empty for a still light.
local function animLines(l)
	if not l.anim then
		return ""
	end
	local text = "\t\t\tanim = " .. LightAnim.format(l.anim) .. ",\n"
	if l.phase then
		text = text .. string.format("\t\t\tphase = %.3f,\n", l.phase)
	end
	return text
end

local function save(explicitPath)
	local lightList = {}
	for _, rec in pairs(placedLights) do
		lightList[#lightList + 1] = {
			type = rec.type,
			pos = { rec.pos[1], rec.pos[2], rec.pos[3] },
			radius = rec.radius,
			color = { rec.color[1], rec.color[2], rec.color[3] },
			brightness = rec.brightness,
			modelfactor = rec.modelfactor,
			specular = rec.specular,
			scattering = rec.scattering,
			lensflare = rec.lensflare,
			pitch = rec.pitch,
			yaw = rec.yaw,
			roll = rec.roll,
			theta = rec.theta,
			beamLength = rec.beamLength,
			elevation = rec.elevation,
			anim = rec.anim,
			phase = rec.phase,
		}
	end

	local filename = explicitPath
	if not filename then
		local timestamp = os.date("%Y%m%d_%H%M%S")
		Spring.CreateDir(SAVE_DIR)
		filename = SAVE_DIR .. getMapName() .. "_lights_" .. timestamp .. ".lua"
	end

	-- placedLights is keyed by transient instance id (hash order): serialize each
	-- light, then sort the blocks so repeated saves of one scene produce identical
	-- bytes (project files are diffed in git).
	local blocks = {}
	local animated = false
	for _, l in ipairs(lightList) do
		animated = animated or l.anim ~= nil
		local b = { "\t\t{\n" }
		b[#b + 1] = string.format("\t\t\ttype = %q,\n", l.type)
		b[#b + 1] = string.format("\t\t\tpos = { %.1f, %.1f, %.1f },\n", l.pos[1], l.pos[2], l.pos[3])
		b[#b + 1] = string.format("\t\t\tradius = %.1f,\n", l.radius)
		b[#b + 1] = string.format("\t\t\tcolor = { %.3f, %.3f, %.3f },\n", l.color[1], l.color[2], l.color[3])
		b[#b + 1] = string.format("\t\t\tbrightness = %.2f,\n", l.brightness)
		b[#b + 1] = string.format("\t\t\tmodelfactor = %.2f,\n", l.modelfactor)
		b[#b + 1] = string.format("\t\t\tspecular = %.2f,\n", l.specular)
		b[#b + 1] = string.format("\t\t\tscattering = %.2f,\n", l.scattering)
		b[#b + 1] = string.format("\t\t\tlensflare = %.2f,\n", l.lensflare)
		if l.pitch then
			b[#b + 1] = string.format("\t\t\tpitch = %.1f,\n", l.pitch)
		end
		if l.yaw then
			b[#b + 1] = string.format("\t\t\tyaw = %.1f,\n", l.yaw)
		end
		if l.roll then
			b[#b + 1] = string.format("\t\t\troll = %.1f,\n", l.roll)
		end
		if l.theta then
			b[#b + 1] = string.format("\t\t\ttheta = %.3f,\n", l.theta)
		end
		if l.beamLength then
			b[#b + 1] = string.format("\t\t\tbeamLength = %.1f,\n", l.beamLength)
		end
		if l.elevation then
			b[#b + 1] = string.format("\t\t\televation = %.1f,\n", l.elevation)
		end
		b[#b + 1] = animLines(l)
		b[#b + 1] = "\t\t},\n"
		blocks[#blocks + 1] = table.concat(b)
	end
	table.sort(blocks)

	-- Still lights keep version 1, so their files do not change.
	local lines = {
		"return {\n",
		animated and "\tversion = 2,\n" or "\tversion = 1,\n",
		string.format("\tmapName = %q,\n", Game.mapName or "unknown"),
		"\tlights = {\n",
	}
	for _, b in ipairs(blocks) do
		lines[#lines + 1] = b
	end
	lines[#lines + 1] = "\t},\n"
	lines[#lines + 1] = "}\n"

	local content = table.concat(lines)
	local file = io.open(filename, "w")
	if file then
		file:write(content)
		file:close()
		Echo("[LightPlacer] Saved " .. #lightList .. " lights to " .. filename)
	else
		Echo("[LightPlacer] Error: could not write to " .. filename)
	end
	return filename
end

local function clearAllLights()
	local removed = {}
	for _, rec in pairs(placedLights) do
		removed[#removed + 1] = rec
	end
	for _, rec in ipairs(removed) do
		removeOneLight(rec.instanceID)
	end
	if #removed > 0 then
		pushUndo("remove", removed)
	end
end

local function listSaves()
	local files = {}
	local found = VFS.DirList(SAVE_DIR, "*.lua", VFS.RAW) or {}
	for _, path in ipairs(found) do
		files[#files + 1] = path
	end
	return files
end

local function load(filename)
	-- If no filename given, load most recent save
	if not filename then
		local saves = listSaves()
		if #saves == 0 then
			Echo("[LightPlacer] No saved light files found")
			return false
		end
		filename = saves[#saves] -- most recent (alphabetically last = most recent timestamp)
	end

	local chunk, err = loadfile(filename)
	if not chunk then
		Echo("[LightPlacer] Error loading " .. filename .. ": " .. tostring(err))
		return false
	end
	setfenv(chunk, {})
	local data = chunk()
	if not data or not data.lights then
		Echo("[LightPlacer] Invalid light file format: " .. filename)
		return false
	end

	-- Clear existing lights first
	clearAllLights()
	undoStack = {}
	redoStack = {}

	local added = {}
	for _, l in ipairs(data.lights) do
		local rec = addOneLight(l.pos[1], l.pos[3], l)
		if rec then
			added[#added + 1] = rec
		end
	end

	if #added > 0 then
		pushUndo("add", added)
	end

	Echo("[LightPlacer] Loaded " .. #added .. " lights from " .. filename)
	return true
end

----------------------------------------------------------------
-- Save / Load user presets
----------------------------------------------------------------
local PRESET_DIR = "lightmaps/presets/"

local function saveUserPreset(presetName)
	if not presetName or presetName == "" then
		return nil
	end

	-- Sanitize name
	local safeName = presetName:gsub("[^%w_%-]", "_")
	Spring.CreateDir(PRESET_DIR)
	local filename = PRESET_DIR .. safeName .. ".lua"

	-- Collect all currently placed lights
	local lightList = {}
	-- Find center of mass to store relative positions
	local sumX, sumZ, count = 0, 0, 0
	for _, rec in pairs(placedLights) do
		sumX = sumX + rec.pos[1]
		sumZ = sumZ + rec.pos[3]
		count = count + 1
	end
	if count == 0 then
		Echo("[LightPlacer] No lights to save as preset")
		return nil
	end
	local centerX = sumX / count
	local centerZ = sumZ / count

	for _, rec in pairs(placedLights) do
		lightList[#lightList + 1] = {
			type = rec.type,
			offsetX = rec.pos[1] - centerX,
			offsetZ = rec.pos[3] - centerZ,
			radius = rec.radius,
			color = { rec.color[1], rec.color[2], rec.color[3] },
			brightness = rec.brightness,
			modelfactor = rec.modelfactor,
			specular = rec.specular,
			scattering = rec.scattering,
			lensflare = rec.lensflare,
			pitch = rec.pitch,
			yaw = rec.yaw,
			roll = rec.roll,
			theta = rec.theta,
			beamLength = rec.beamLength,
			elevation = rec.elevation,
			anim = rec.anim,
			phase = rec.phase,
		}
	end

	local lines = { "return {\n", "\tversion = 1,\n", string.format("\tname = %q,\n", presetName), "\tlights = {\n" }
	for _, l in ipairs(lightList) do
		lines[#lines + 1] = "\t\t{\n"
		lines[#lines + 1] = string.format("\t\t\ttype = %q,\n", l.type)
		lines[#lines + 1] = string.format("\t\t\toffsetX = %.1f,\n", l.offsetX)
		lines[#lines + 1] = string.format("\t\t\toffsetZ = %.1f,\n", l.offsetZ)
		lines[#lines + 1] = string.format("\t\t\tradius = %.1f,\n", l.radius)
		lines[#lines + 1] = string.format("\t\t\tcolor = { %.3f, %.3f, %.3f },\n", l.color[1], l.color[2], l.color[3])
		lines[#lines + 1] = string.format("\t\t\tbrightness = %.2f,\n", l.brightness)
		lines[#lines + 1] = string.format("\t\t\tmodelfactor = %.2f,\n", l.modelfactor)
		lines[#lines + 1] = string.format("\t\t\tspecular = %.2f,\n", l.specular)
		lines[#lines + 1] = string.format("\t\t\tscattering = %.2f,\n", l.scattering)
		lines[#lines + 1] = string.format("\t\t\tlensflare = %.2f,\n", l.lensflare)
		if l.pitch then
			lines[#lines + 1] = string.format("\t\t\tpitch = %.1f,\n", l.pitch)
		end
		if l.yaw then
			lines[#lines + 1] = string.format("\t\t\tyaw = %.1f,\n", l.yaw)
		end
		if l.roll then
			lines[#lines + 1] = string.format("\t\t\troll = %.1f,\n", l.roll)
		end
		if l.theta then
			lines[#lines + 1] = string.format("\t\t\ttheta = %.3f,\n", l.theta)
		end
		if l.beamLength then
			lines[#lines + 1] = string.format("\t\t\tbeamLength = %.1f,\n", l.beamLength)
		end
		if l.elevation then
			lines[#lines + 1] = string.format("\t\t\televation = %.1f,\n", l.elevation)
		end
		lines[#lines + 1] = animLines(l)
		lines[#lines + 1] = "\t\t},\n"
	end
	lines[#lines + 1] = "\t},\n"
	lines[#lines + 1] = "}\n"

	local content = table.concat(lines)
	local file = io.open(filename, "w")
	if file then
		file:write(content)
		file:close()
		Echo("[LightPlacer] Saved user preset '" .. presetName .. "' (" .. #lightList .. " lights)")
		return filename
	else
		Echo("[LightPlacer] Error: could not write preset to " .. filename)
		return nil
	end
end

local function listUserPresets()
	local presets = {}
	local found = VFS.DirList(PRESET_DIR, "*.lua", VFS.RAW) or {}
	for _, path in ipairs(found) do
		local name = path:match("([^/\\]+)%.lua$")
		if name then
			presets[#presets + 1] = { name = name, path = path }
		end
	end
	return presets
end

local function placePreset(presetData, worldX, worldZ)
	if not presetData or not presetData.lights then
		return
	end
	local added = {}
	for _, l in ipairs(presetData.lights) do
		local rec = addOneLight(worldX + (l.offsetX or 0), worldZ + (l.offsetZ or 0), l)
		if rec then
			added[#added + 1] = rec
		end
	end
	if #added > 0 then
		pushUndo("add", added)
	end
end

local function loadPresetFile(filename)
	local chunk, err = loadfile(filename)
	if not chunk then
		Echo("[LightPlacer] Error loading preset: " .. tostring(err))
		return nil
	end
	setfenv(chunk, {})
	return chunk()
end

----------------------------------------------------------------
-- Apply defaults when switching light type
----------------------------------------------------------------
local function applyLightTypeDefaults(lightType)
	local defaults = LIGHT_DEFAULTS[lightType]
	if not defaults then
		return
	end
	lp.lightType = lightType
	lp.lightRadius = defaults.radius
	lp.color = { defaults.color[1], defaults.color[2], defaults.color[3] }
	lp.brightness = defaults.brightness
	lp.modelfactor = defaults.modelfactor
	lp.specular = defaults.specular
	lp.scattering = defaults.scattering
	lp.lensflare = defaults.lensflare
	if defaults.theta then
		lp.theta = defaults.theta
	end
	if defaults.pitch then
		lp.pitch = defaults.pitch
	end
	if defaults.yaw then
		lp.yaw = defaults.yaw
	end
	if defaults.roll then
		lp.roll = defaults.roll
	end
	if defaults.beamLength then
		lp.beamLength = defaults.beamLength
	end
	if lp.soft then
		applySoft()
	end
end

----------------------------------------------------------------
-- Preview light: live GL4 light that follows the cursor
----------------------------------------------------------------
local function removePreviewLight()
	if not previewLight.id then
		return
	end
	untrackAnimated(previewLight.id)
	local api = WG.lightsgl4
	if api and api.RemoveLight then
		api.RemoveLight(previewLight.shape, previewLight.id, nil)
	end
	previewLight.id = nil
	previewLight.shape = nil
	previewLast.valid = false
end

local function updatePreviewLight(worldX, worldZ)
	local api = WG.lightsgl4
	if not api then
		removePreviewLight()
		return
	end
	-- Compare plain values instead of building a format string every frame; the
	-- cursor is quantized to whole elmos so sub-elmo jitter does not rebuild.
	local qx = floor(worldX + 0.5)
	local qz = floor(worldZ + 0.5)
	local pl = previewLast
	if
		pl.valid
		and pl.x == qx
		and pl.z == qz
		and pl.lightType == lp.lightType
		and pl.r == lp.color[1]
		and pl.g == lp.color[2]
		and pl.b == lp.color[3]
		and pl.brightness == lp.brightness
		and pl.lightRadius == lp.lightRadius
		and pl.pitch == lp.pitch
		and pl.yaw == lp.yaw
		and pl.theta == lp.theta
		and pl.elevation == lp.elevation
		and pl.beamLength == lp.beamLength
		and pl.modelfactor == lp.modelfactor
		and pl.specular == lp.specular
		and pl.scattering == lp.scattering
		and pl.anim == currentAnim()
		and pl.phase == lp.phase
	then
		return
	end
	removePreviewLight()
	local py = (GetGroundHeight(worldX, worldZ) or 0) + lp.elevation
	local def = buildLightDef()
	local id = spawnLight(api, def, worldX, py, worldZ)
	if id then
		def.pos = { worldX, py, worldZ }
		trackAnimated(id, def)
		previewLight.id = id
		previewLight.shape = lp.lightType
		local pl2 = previewLast
		pl2.valid = true
		pl2.x, pl2.z = qx, qz
		pl2.lightType = lp.lightType
		pl2.r, pl2.g, pl2.b = lp.color[1], lp.color[2], lp.color[3]
		pl2.brightness = lp.brightness
		pl2.lightRadius = lp.lightRadius
		pl2.pitch, pl2.yaw = lp.pitch, lp.yaw
		pl2.theta = lp.theta
		pl2.elevation = lp.elevation
		pl2.beamLength = lp.beamLength
		pl2.modelfactor, pl2.specular, pl2.scattering = lp.modelfactor, lp.specular, lp.scattering
		pl2.anim, pl2.phase = lp.anim, lp.phase
	end
end

----------------------------------------------------------------
-- Preset preview: preview lights for all lights in a pending preset
----------------------------------------------------------------
local function removePresetPreviewLights()
	presetPreviewLast.valid = false
	-- DrawWorld's inactive branch calls this every frame: skip the table
	-- allocation when there is nothing to remove.
	if #presetPreviewLights == 0 then
		return
	end
	local api = WG.lightsgl4
	if api and api.RemoveLight then
		for _, p in ipairs(presetPreviewLights) do
			untrackAnimated(p.id)
			api.RemoveLight(p.shape, p.id, nil)
		end
	end
	presetPreviewLights = {}
end

local function updatePresetPreviewLights(worldX, worldZ)
	if not pendingPreset or not pendingPreset.lights then
		removePresetPreviewLights()
		return
	end
	local api = WG.lightsgl4
	if not api then
		removePresetPreviewLights()
		return
	end
	-- Plain value comparison, cursor quantized to whole elmos
	local qx = floor(worldX + 0.5)
	local qz = floor(worldZ + 0.5)
	local pp = presetPreviewLast
	if
		pp.valid
		and pp.x == qx
		and pp.z == qz
		and pp.count == #pendingPreset.lights
		and pp.elevation == lp.elevation
		and #presetPreviewLights > 0
	then
		return
	end
	removePresetPreviewLights()
	for _, l in ipairs(pendingPreset.lights) do
		local px = worldX + (l.offsetX or 0)
		local pz = worldZ + (l.offsetZ or 0)
		-- Same elevation rule as addOneLight, so the preview sits where the lights land
		local py = (GetGroundHeight(px, pz) or 0) + (l.elevation or lp.elevation)
		local def = withLightDefaults(l)
		local id = spawnLight(api, def, px, py, pz)
		if id then
			def.pos = { px, py, pz }
			trackAnimated(id, def)
			presetPreviewLights[#presetPreviewLights + 1] = { shape = def.type, id = id }
		end
	end
	presetPreviewLast.valid = true
	presetPreviewLast.x, presetPreviewLast.z = qx, qz
	presetPreviewLast.count = #pendingPreset.lights
	presetPreviewLast.elevation = lp.elevation
end

local function setPendingPreset(preset)
	pendingPreset = preset
	removePresetPreviewLights()
	removePreviewLight()
end

local function clearPendingPreset()
	pendingPreset = nil
	removePresetPreviewLights()
end

----------------------------------------------------------------
-- Draw: cursor preview circle + ghost light indicator
----------------------------------------------------------------
local function drawBrushCircle(worldX, worldZ)
	if not worldX then
		return
	end
	local gy = GetGroundHeight(worldX, worldZ) or 0

	glDepthTest(true)
	glLineWidth(2)

	if lp.mode == "remove" then
		glColor(1, 0.3, 0.3, 0.8)
	else
		glColor(lp.color[1], lp.color[2], lp.color[3], 0.8)
	end

	-- Brush outline
	if lp.mode == "scatter" or lp.mode == "remove" then
		local r = lp.radius
		if lp.shape == "square" then
			-- Axis-aligned square rotated by the brush rotation.
			local rotRad = rad(lp.rotation or 0)
			local c, s = cos(rotRad), sin(rotRad)
			local corners = { { -r, -r }, { r, -r }, { r, r }, { -r, r } }
			glBeginEnd(GL_LINE_LOOP, function()
				for i = 1, #corners do
					local lx, lz = corners[i][1], corners[i][2]
					local px = worldX + lx * c - lz * s
					local pz = worldZ + lx * s + lz * c
					local py = GetGroundHeight(px, pz) or gy
					glVertex(px, py + 2, pz)
				end
			end)
		else
			glBeginEnd(GL_LINE_LOOP, function()
				for i = 0, CIRCLE_SEGMENTS - 1 do
					local angle = (i / CIRCLE_SEGMENTS) * 2 * pi
					local px = worldX + cos(angle) * r
					local pz = worldZ + sin(angle) * r
					local py = GetGroundHeight(px, pz) or gy
					glVertex(px, py + 2, pz)
				end
			end)
		end
	end

	-- Light radius indicator for point mode
	if lp.mode == "point" then
		local lr = lp.lightRadius
		glColor(lp.color[1], lp.color[2], lp.color[3], 0.4)
		glBeginEnd(GL_LINE_LOOP, function()
			for i = 0, CIRCLE_SEGMENTS - 1 do
				local angle = (i / CIRCLE_SEGMENTS) * 2 * pi
				local px = worldX + cos(angle) * lr
				local pz = worldZ + sin(angle) * lr
				local py = GetGroundHeight(px, pz) or gy
				glVertex(px, py + 2, pz)
			end
		end)
	end

	-- Direction indicator for cone/beam
	if lp.lightType == "cone" then
		local dx, dy, dz = eulerToDirection(lp.pitch, lp.yaw)
		local reach = lp.lightRadius * 0.6
		local rimR = reach * math.tan(lp.theta)
		local tipX, tipY, tipZ = worldX, gy + lp.elevation, worldZ
		local rimCX = tipX + dx * reach
		local rimCY = tipY + dy * reach
		local rimCZ = tipZ + dz * reach
		-- Build two perpendicular vectors to direction
		local px, py2, pz
		if math.abs(dx) < 0.9 then
			-- cross (1,0,0) x (dx,dy,dz) = (0,-dz,dy)
			px, py2, pz = 0, -dz, dy
		else
			-- cross (0,1,0) x (dx,dy,dz) = (dz,0,-dx)
			px, py2, pz = dz, 0, -dx
		end
		local pl = sqrt(px * px + py2 * py2 + pz * pz)
		if pl > 0.001 then
			px = px / pl
			py2 = py2 / pl
			pz = pz / pl
		end
		local qx = dy * pz - dz * py2
		local qy = dz * px - dx * pz
		local qz = dx * py2 - dy * px
		-- Cone rim circle
		glColor(lp.color[1], lp.color[2], lp.color[3], 0.45)
		glLineWidth(2)
		glBeginEnd(GL_LINE_LOOP, function()
			for i = 0, CIRCLE_SEGMENTS - 1 do
				local a = (i / CIRCLE_SEGMENTS) * 2 * pi
				local c, s = cos(a), sin(a)
				glVertex(
					rimCX + (px * c + qx * s) * rimR,
					rimCY + (py2 * c + qy * s) * rimR,
					rimCZ + (pz * c + qz * s) * rimR
				)
			end
		end)
		-- 4 edge lines from tip to rim
		glColor(1, 1, 0, 0.7)
		glLineWidth(3)
		glBeginEnd(GL_LINES, function()
			for k = 0, 3 do
				local a = (k / 4) * 2 * pi
				local c, s = cos(a), sin(a)
				glVertex(tipX, tipY, tipZ)
				glVertex(
					rimCX + (px * c + qx * s) * rimR,
					rimCY + (py2 * c + qy * s) * rimR,
					rimCZ + (pz * c + qz * s) * rimR
				)
			end
		end)
	elseif lp.lightType == "beam" then
		local dx, dy, dz = eulerToDirection(lp.pitch, lp.yaw)
		local len = lp.beamLength
		local tipX, tipY, tipZ = worldX, gy + lp.elevation, worldZ
		local endX = tipX + dx * len
		local endY = tipY + dy * len
		local endZ = tipZ + dz * len
		-- Main beam axis
		glColor(1, 1, 0, 0.7)
		glLineWidth(3)
		glBeginEnd(GL_LINES, function()
			glVertex(tipX, tipY, tipZ)
			glVertex(endX, endY, endZ)
		end)
		-- Small cross at start
		local cr = min(20, lp.lightRadius * 0.1)
		glColor(lp.color[1], lp.color[2], lp.color[3], 0.5)
		glLineWidth(2)
		glBeginEnd(GL_LINES, function()
			glVertex(tipX - cr, tipY, tipZ)
			glVertex(tipX + cr, tipY, tipZ)
			glVertex(tipX, tipY, tipZ - cr)
			glVertex(tipX, tipY, tipZ + cr)
		end)
		-- End marker
		glBeginEnd(GL_LINES, function()
			glVertex(endX - cr, endY, endZ)
			glVertex(endX + cr, endY, endZ)
			glVertex(endX, endY, endZ - cr)
			glVertex(endX, endY, endZ + cr)
		end)
	end

	-- Elevation indicator: vertical line from ground to light height + small cross
	if lp.elevation > 2 then
		local elY = gy + lp.elevation
		glColor(1, 1, 1, 0.5)
		glLineWidth(1)
		-- Vertical stalk
		glBeginEnd(GL_LINES, function()
			glVertex(worldX, gy + 2, worldZ)
			glVertex(worldX, elY, worldZ)
		end)
		-- Small horizontal cross at elevated height
		local crossSize = min(30, lp.elevation * 0.3)
		glColor(lp.color[1], lp.color[2], lp.color[3], 0.7)
		glLineWidth(2)
		glBeginEnd(GL_LINES, function()
			glVertex(worldX - crossSize, elY, worldZ)
			glVertex(worldX + crossSize, elY, worldZ)
			glVertex(worldX, elY, worldZ - crossSize)
			glVertex(worldX, elY, worldZ + crossSize)
		end)
	end

	glColor(1, 1, 1, 1)
	glLineWidth(1)
	glDepthTest(false)
end

----------------------------------------------------------------
-- Widget callins
----------------------------------------------------------------
function widget:Initialize()
	-- Save dirs are created at save time, not at load for every player.

	WG.LightPlacer = {
		getState = function()
			return {
				active = lp.active,
				mode = lp.mode,
				lightType = lp.lightType,
				shape = lp.shape,
				radius = lp.radius,
				rotation = lp.rotation,
				lightCount = lp.lightCount,
				cadence = lp.cadence,
				distribution = lp.distribution,
				lightRadius = lp.lightRadius,
				color = lp.color,
				brightness = lp.brightness,
				modelfactor = lp.modelfactor,
				specular = lp.specular,
				scattering = lp.scattering,
				lensflare = lp.lensflare,
				pitch = lp.pitch,
				yaw = lp.yaw,
				roll = lp.roll,
				theta = lp.theta,
				beamLength = lp.beamLength,
				elevation = lp.elevation,
				soft = lp.soft,
				anim = lp.anim,
				look = lookUI,
				phase = lp.phase,
				randomPhase = lp.randomPhase,
				undoCount = #undoStack,
				redoCount = #redoStack,
			}
		end,

		deactivate = function()
			lp.active = false
			lp.mode = nil
			lp.dragging = false
			removePreviewLight()
			clearPendingPreset()
		end,

		setMode = function(m)
			lp.mode = m
			lp.active = (m ~= nil)
		end,
		setLightType = function(t)
			applyLightTypeDefaults(t)
		end,
		setShape = function(s)
			lp.shape = s
		end,
		setRadius = function(r)
			lp.radius = max(MIN_RADIUS, min(MAX_RADIUS, r))
		end,
		setLightCount = function(n)
			lp.lightCount = max(1, min(500, n))
		end,
		setCadence = function(v)
			lp.cadence = max(1, min(1000, floor(tonumber(v) or 1)))
		end,
		setDistribution = function(d)
			lp.distribution = d
		end,

		setLightRadius = function(r)
			setLightRadiusValue(r)
		end,
		setColor = function(r, g, b)
			lp.color = { r, g, b }
		end,
		setBrightness = function(v)
			lp.brightness = max(0.01, min(50, v))
		end,

		setPitch = function(v)
			lp.pitch = max(-90, min(90, v))
		end,
		setYaw = function(v)
			lp.yaw = v % 360
		end,
		setTheta = function(v)
			lp.theta = max(0.05, min(1.5, v))
		end,
		setBeamLength = function(v)
			lp.beamLength = max(10, min(5000, v))
		end,
		setElevation = function(v)
			setElevationValue(v)
		end,
		-- Glow ball in the air around the light, 0 to 2.
		setScattering = function(v)
			lp.scattering = max(0, min(2, v))
			if lp.scattering > 0 then
				leaveSoft()
			end
		end,
		-- Shine streak towards the camera, 0 to 2.
		setSpecular = function(v)
			lp.specular = max(0, min(2, v))
			if lp.specular > 0 then
				leaveSoft()
			end
		end,
		-- How strongly models take the light next to the ground, 0 to 3.
		setModelFactor = function(v)
			lp.modelfactor = max(0, min(3, v))
		end,
		setSoft = setSoft,
		-- The animation list new lights get (see luaui/Include/light_anim.lua); nil for still.
		setAnim = function(list)
			lp.look.motion, lp.look.glow = "still", "steady"
			refreshLookUI()
			animFromLook = false
			lp.anim = LightAnim.normalize(list)
		end,
		-- A named look: group "motion" (still, lighthouse, scanner, drift) or "glow" (steady, pulse, flicker).
		setLook = function(group, name)
			if LightAnim.setLook(lp.look, group, name) then
				applyLook()
			end
		end,
		-- Slider `index` (1 or 2) of the group's look, at a position 0 to 1000.
		setLookSlider = function(group, index, pos)
			local s = LightAnim.lookSliders(lp.look, group)[index]
			if s then
				lp.look[s.key] = LightAnim.sliderValue(s, pos)
				applyLook()
			end
		end,
		setPhase = function(v)
			lp.phase = LightAnim.normalizePhase(v)
		end,
		setRandomPhase = function(on)
			lp.randomPhase = on and true or false
		end,
		-- An animation list turned or mirrored by a 2x2 matrix, for pasted copies.
		transformAnim = LightAnim.transformed,

		undo = doUndo,
		redo = doRedo,
		save = save,
		load = load,
		listSaves = listSaves,
		clearAll = clearAllLights,

		saveUserPreset = saveUserPreset,
		listUserPresets = listUserPresets,
		loadPresetFile = loadPresetFile,
		placePreset = placePreset,
		getBuiltinPresets = function()
			return BUILTIN_PRESETS
		end,

		setPendingPreset = setPendingPreset,
		clearPendingPreset = clearPendingPreset,

		getPlacedCount = function()
			local n = 0
			for _ in pairs(placedLights) do
				n = n + 1
			end
			return n
		end,

		-- Copies of every placed light record (pos, elevation, colour and the
		-- rest of its definition), for the clone tool.
		getPlacedLights = function()
			local out = {}
			for _, rec in pairs(placedLights) do
				local copy = {}
				for k, v in pairs(rec) do
					copy[k] = v
				end
				copy.pos = { rec.pos[1], rec.pos[2], rec.pos[3] }
				copy.color = { rec.color[1], rec.color[2], rec.color[3] }
				out[#out + 1] = copy
			end
			return out
		end,
		-- Places a list of { x, z, y, def } (def = a light record, y = absolute
		-- height or nil for def.elevation above the ground) as one undo step.
		addLights = function(list)
			local added = {}
			for _, item in ipairs(list or {}) do
				local rec = addOneLight(item.x, item.z, item.def, item.y)
				if rec then
					added[#added + 1] = rec
				end
			end
			if #added > 0 then
				pushUndo("add", added)
			end
			return #added
		end,
	}
end

function widget:Shutdown()
	removePreviewLight()
	removePresetPreviewLights()
	-- Remove all placed lights from the renderer
	for instanceID in pairs(placedLights) do
		removeOneLight(instanceID)
	end
	placedLights = {}
	WG.LightPlacer = nil
end

function widget:IsAbove(x, y)
	return false
end

local function isOverLightsUI(mx, my)
	local tfUI = WG.TerraformBrushUI
	if not tfUI then
		return false
	end
	local function overBounds(b)
		if not b then
			return false
		end
		return mx >= b.left and mx <= b.right and my >= b.bottomY and my <= b.topY
	end
	if overBounds(tfUI.getPanelBounds and tfUI.getPanelBounds()) then
		return true
	end
	if overBounds(tfUI.getLightLibraryBounds and tfUI.getLightLibraryBounds()) then
		return true
	end
	return false
end

function widget:MousePress(mx, my, button)
	if not lp.active or not lp.mode then
		return false
	end
	if button ~= 1 and button ~= 3 then
		return false
	end
	if isOverLightsUI(mx, my) then
		return true
	end

	-- Defer to measure tool when active
	do
		local tb = WG.TerraformBrush
		local st = tb and tb.getState and tb.getState() or nil
		if st and st.measureActive then
			return false
		end
		-- Defer to symmetry origin drag so terraform can grab the drag
		if st and st.symmetryActive then
			if st.symmetryPlacingOrigin or st.symmetryHoveringOrigin or st.symmetryDraggingOrigin then
				return false
			end
		end
	end

	local _, coords = TraceScreenRay(mx, my, true)
	if not coords then
		return false
	end

	local worldX, _, worldZ = coords[1], coords[2], coords[3]

	if button == 1 then
		-- An armed preset places whole at the cursor and stays armed for more
		-- drops; right click or Esc clears it.
		if pendingPreset then
			placePreset(pendingPreset, worldX, worldZ)
			lp.dragging = false
			return true
		end
		if lp.mode == "remove" then
			placeSymmetric(removeAtPosition, worldX, worldZ)
		else
			placeSymmetric(placeAtPosition, worldX, worldZ)
		end
		lp.dragging = true
		lp.dragAction = lp.mode == "remove" and "remove" or "place"
		lp.placeTimer = 0
		return true
	elseif button == 3 then
		-- Right click clears an armed preset, otherwise removes at the cursor
		if pendingPreset then
			clearPendingPreset()
			return true
		end
		placeSymmetric(removeAtPosition, worldX, worldZ)
		lp.dragging = true
		lp.dragAction = "remove"
		lp.placeTimer = 0
		return true
	end

	return false
end

function widget:MouseRelease(mx, my, button)
	if lp.dragging then
		lp.dragging = false
		lp.dragAction = nil
		return true
	end
	return false
end

function widget:Update(dt)
	-- The animator widget loading late or again starts empty: hand the lights over.
	if WG.LightAnimator ~= animatorSeen then
		animatorSeen = WG.LightAnimator
		for instanceID, rec in pairs(placedLights) do
			trackAnimated(instanceID, rec)
		end
	end
	if not lp.active or not lp.dragging then
		return
	end
	if lp.mode ~= "scatter" and lp.dragAction ~= "remove" then
		return
	end

	lp.placeTimer = lp.placeTimer + dt
	-- Cadence: higher is faster; one step every 2 / cadence seconds, the same
	-- interval FEATURES, UNITS, WEATHER and DECALS use.
	local interval = max(0.03, 2.0 / lp.cadence)
	if lp.placeTimer < interval then
		return
	end
	lp.placeTimer = lp.placeTimer - interval

	local mx, my = GetMouseState()
	local _, coords = TraceScreenRay(mx, my, true)
	if not coords then
		return
	end

	if lp.dragAction == "remove" then
		placeSymmetric(removeAtPosition, coords[1], coords[3])
	else
		placeSymmetric(placeAtPosition, coords[1], coords[3])
	end
end

function widget:DrawWorld()
	if not lp.active or not lp.mode then
		removePreviewLight()
		removePresetPreviewLights()
		return
	end

	local mx, my = GetMouseState()
	local worldX, worldZ

	-- Real ground position under cursor (if any)
	local _, coords = TraceScreenRay(mx, my, true)
	if coords then
		worldX, worldZ = coords[1], coords[3]
	end

	-- Animated unmouse: slide the brush to the parked spot while the cursor is over
	-- the terraform panel or the light library, and back when it leaves.
	do
		local tb = WG.TerraformBrush
		local tfUI = WG.TerraformBrushUI
		local function overBounds(b)
			if not b then
				return false
			end
			return mx >= b.left and mx <= b.right and my >= b.bottomY and my <= b.topY
		end
		local libBounds = tfUI and tfUI.getLightLibraryBounds and tfUI.getLightLibraryBounds()
		local overLib = overBounds(libBounds)
		if tb and tb.animateUnmouse then
			-- The shared animateUnmouse only knows the main panel, so over the light
			-- library supply a parked position derived from the library's bounds.
			if overLib and not overBounds(tfUI and tfUI.getPanelBounds and tfUI.getPanelBounds()) then
				local vsx, vsy = Spring.GetViewGeometry()
				local cx = floor(vsx * 0.5)
				if cx >= libBounds.left - 30 and cx <= libBounds.right + 30 then
					cx = floor(libBounds.left * 0.5)
				end
				local cy = floor(vsy * 0.5)
				local _, ccoords = TraceScreenRay(cx, cy, true)
				if ccoords then
					worldX, worldZ = ccoords[1], ccoords[3]
				end
			else
				worldX, worldZ = tb.animateUnmouse("lightPlacer", worldX, worldZ, lp.radius, 1.0)
			end
		end
	end

	if not worldX then
		removePreviewLight()
		removePresetPreviewLights()
		return
	end

	do
		local tb2 = WG.TerraformBrush
		local st2 = tb2 and tb2.getState and tb2.getState()
		if st2 and (st2.symmetryHoveringOrigin or st2.symmetryDraggingOrigin) then
			removePreviewLight()
			removePresetPreviewLights()
			return
		end
	end

	-- Armed preset preview: show all preset lights at cursor; suppress regular preview
	if pendingPreset and lp.mode ~= "remove" then
		removePreviewLight()
		updatePresetPreviewLights(worldX, worldZ)
		drawBrushCircle(worldX, worldZ)
		return
	end

	removePresetPreviewLights()

	-- Live preview light at cursor (skip in remove mode)
	if lp.mode ~= "remove" then
		updatePreviewLight(worldX, worldZ)
	else
		removePreviewLight()
	end

	drawBrushCircle(worldX, worldZ)
end

function widget:KeyPress(key, mods, isRepeat)
	if not lp.active then
		return false
	end

	-- Escape = deactivate
	if key == 0x1B then
		if pendingPreset then
			clearPendingPreset()
			return true
		end
		lp.active = false
		lp.mode = nil
		lp.dragging = false
		return true
	end

	-- Ctrl+Z / Ctrl+Shift+Z for undo/redo, Ctrl+Y also redo
	if mods.ctrl and (key == 0x7A or key == 0x5A) then -- z/Z
		if mods.shift then
			doRedo()
		else
			doUndo()
		end
		return true
	end
	if mods.ctrl and (key == 0x79 or key == 0x59) then -- y/Y
		doRedo()
		return true
	end

	-- Space is held for brightness scrolling: swallow the key
	if key == KEYSYMS_SPACE then
		return true
	end

	-- Bracket keys [ / ] with modifiers matching scroll conventions:
	--   Ctrl+[/]     = Brush radius   (matches Ctrl+Scroll)
	--   Alt+[/]      = Rotation       (matches Alt+Scroll)
	--   Shift+[/]    = Elevation      (matches Shift+Scroll)
	--   Space+[/]    = Brightness     (matches Space+Scroll)
	if key == 91 or key == 93 then -- [ or ]
		local increase = (key == 93)
		local spaceHeld = GetKeyState(KEYSYMS_SPACE)

		if mods.ctrl then
			if lp.mode == "point" then
				local step = increase and LIGHT_RADIUS_STEP or -LIGHT_RADIUS_STEP
				setLightRadiusValue(lp.lightRadius + step)
			else
				local step = increase and RADIUS_STEP or -RADIUS_STEP
				lp.radius = max(MIN_RADIUS, min(MAX_RADIUS, lp.radius + step))
			end
			return true
		elseif mods.alt then
			if increase then
				lp.rotation = (lp.rotation + ROTATION_STEP) % 360
			else
				lp.rotation = (lp.rotation - ROTATION_STEP) % 360
			end
			return true
		elseif mods.shift then
			local step = increase and ELEVATION_STEP or -ELEVATION_STEP
			setElevationValue(lp.elevation + step)
			return true
		elseif spaceHeld then
			if increase then
				lp.brightness = min(50, lp.brightness + BRIGHTNESS_STEP)
			else
				lp.brightness = max(0.01, lp.brightness - BRIGHTNESS_STEP)
			end
			return true
		end
	end

	return false
end

---@return boolean
function widget:MouseWheel(up, value)
	if not lp.active then
		return false
	end
	do
		local mx, my = GetMouseState()
		if isOverLightsUI(mx, my) then
			return false
		end
	end

	local alt, ctrl, _, shift = GetModKeyState()

	-- R/G/B held + scroll = adjust individual color channels
	local rHeld = GetKeyState(0x72) -- r
	local gHeld = GetKeyState(0x67) -- g
	local bHeld = GetKeyState(0x62) -- b
	local delta = up and COLOR_STEP or -COLOR_STEP

	if rHeld then
		lp.color[1] = max(0, min(1, lp.color[1] + delta))
		return true
	elseif gHeld then
		lp.color[2] = max(0, min(1, lp.color[2] + delta))
		return true
	elseif bHeld then
		lp.color[3] = max(0, min(1, lp.color[3] + delta))
		return true
	end

	-- Ctrl+Alt+Scroll = pitch (up toward horizontal 0, down toward straight down -90)
	if ctrl and alt then
		local dir = up and 5 or -5
		lp.pitch = max(-90, min(90, lp.pitch + dir))
		return true
	end

	-- Alt+Scroll = yaw (rotate direction horizontally)
	if alt and not ctrl then
		local dir = up and 10 or -10
		lp.yaw = ((lp.yaw + dir) % 360 + 360) % 360
		return true
	end

	-- Shift+Scroll = elevation offset above ground
	if shift and not ctrl then
		local step = up and ELEVATION_STEP or -ELEVATION_STEP
		setElevationValue(lp.elevation + step)
		return true
	end

	-- Space+Scroll = brightness
	local spaceHeld = GetKeyState(KEYSYMS_SPACE)
	if spaceHeld then
		if up then
			lp.brightness = min(50, lp.brightness + BRIGHTNESS_STEP)
		else
			lp.brightness = max(0.01, lp.brightness - BRIGHTNESS_STEP)
		end
		return true
	end

	-- Ctrl+Scroll = light radius in point mode (visible circle), brush radius otherwise
	if ctrl then
		if lp.mode == "point" then
			local step = up and LIGHT_RADIUS_STEP or -LIGHT_RADIUS_STEP
			setLightRadiusValue(lp.lightRadius + step)
		else
			local step = up and RADIUS_STEP or -RADIUS_STEP
			lp.radius = max(MIN_RADIUS, min(MAX_RADIUS, lp.radius + step))
		end
		return true
	end

	return false
end
