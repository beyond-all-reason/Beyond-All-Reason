local defaultAreaColor = { 0.5, 0.5, 0.5 }
local attackAreaColor = { 1.0, 0.2, 0.2 }
local unloadAreaColor = { 1.0, 0.8, 0.0 }
local areaColors = {
	ATTACK = attackAreaColor,
	AREA_ATTACK = attackAreaColor,
	AREA_ATTACK_GROUND = { 1.0, 0.0, 0.0 },
	REPAIR = { 1.0, 0.9, 0.2 },
	RECLAIM = { 0.5, 1.0, 0.4 },
	RESTORE = { 0.0, 1.0, 0.0 },
	RESURRECT = { 0.9, 0.5, 1.0 },
	LOAD_UNITS = { 0.4, 0.9, 0.9 },
	UNLOAD_UNIT = unloadAreaColor,
	UNLOAD_UNITS = unloadAreaColor,
	CAPTURE = { 1.0, 1.0, 0.3 },
}

local function getAreaColor(cmdID)
	return areaColors[CMD[cmdID] or GameCMD[cmdID]] or defaultAreaColor
end

local AreaCommandPreview = {}
AreaCommandPreview.__index = AreaCommandPreview

function AreaCommandPreview.New()
	return setmetatable({}, AreaCommandPreview)
end

local function createAreaCylinder()
	local segments = 128
	local step = 2 * math.pi / segments
	gl.BeginEnd(GL.QUAD_STRIP, function()
		for i = 0, segments do
			local angle = (i % segments) * step
			local x, z = math.sin(angle), math.cos(angle)
			gl.Vertex(x, 1, z)
			gl.Vertex(x, 0, z)
		end
	end)
	gl.BeginEnd(GL.TRIANGLE_FAN, function()
		for i = 0, segments - 1 do
			local angle = i * step
			gl.Vertex(math.sin(angle), 1, math.cos(angle))
		end
	end)
	gl.BeginEnd(GL.TRIANGLE_FAN, function()
		for i = segments - 1, 0, -1 do
			local angle = i * step
			gl.Vertex(math.sin(angle), 0, math.cos(angle))
		end
	end)
end

local function drawAreaCylinder(cylinderList, x, z, radius, bottom, top)
	gl.PushMatrix()
	gl.Translate(x, bottom, z)
	gl.Scale(radius, top - bottom, radius)
	gl.CallList(cylinderList)
	gl.PopMatrix()
end

function AreaCommandPreview:DrawWorld(cmdID, x, y, z, radius)
	local color = getAreaColor(cmdID)
	gl.PushAttrib()
	gl.Texture(false)
	gl.Fog(false)
	gl.Color(color[1], color[2], color[3], 0.25)

	if not self.cylinderList and gl.GetFixedState and gl.DepthClamp then
		local _, stencil = gl.GetFixedState("stencil")
		if stencil and stencil.GL_STENCIL_BITS > 0 then
			self.cylinderList = gl.CreateList(createAreaCylinder)
		end
	end
	if self.cylinderList then
		local _, _, minHeight, maxHeight = Spring.GetGroundExtremes()
		gl.Blending(GL.SRC_ALPHA, GL.ONE)
		gl.DepthMask(false)
		gl.Culling(false)
		gl.DepthTest(true)
		gl.DepthClamp(true)
		gl.ColorMask(false, false, false, false)
		gl.StencilTest(true)
		gl.StencilMask(1)
		gl.StencilFunc(GL.ALWAYS, 0, 1)
		gl.StencilOp(GL.KEEP, GL.INCR, GL.KEEP)
		drawAreaCylinder(self.cylinderList, x, z, radius, minHeight - 250, maxHeight + 10000)

		gl.DepthTest(false)
		gl.StencilFunc(GL.NOTEQUAL, 0, 1)
		gl.StencilOp(GL.ZERO, GL.ZERO, GL.ZERO)
		gl.ColorMask(true, true, true, true)
		gl.Culling(GL.FRONT)
		drawAreaCylinder(self.cylinderList, x, z, radius, minHeight - 250, maxHeight + 10000)

		gl.DepthClamp(false)
		gl.StencilTest(false)
		gl.Culling(false)
		gl.DepthTest(true)
		gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
		gl.Color(color[1], color[2], color[3], 0.9)
		gl.LineWidth(2)
		local ground = math.max(0, Spring.GetGroundHeight(x, z))
		gl.BeginEnd(GL.LINES, function()
			gl.Vertex(x, ground, z)
			gl.Vertex(x, ground + 128, z)
		end)
	else
		gl.DepthTest(false)
		gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
		gl.BeginEnd(GL.TRIANGLE_FAN, function()
			gl.Vertex(x, y, z)
			for i = 0, 40 do
				local angle = i * math.pi / 20
				local vx, vz = x + radius * math.cos(angle), z + radius * math.sin(angle)
				gl.Vertex(vx, math.max(0, Spring.GetGroundHeight(vx, vz)), vz)
			end
		end)
	end
	gl.PopAttrib()
end

function AreaCommandPreview:DrawInMiniMap(cmdID, x, z, radius)
	if not self.miniMapList then
		self.miniMapList = gl.CreateList(function()
			gl.BeginEnd(GL.TRIANGLE_FAN, function()
				gl.Vertex(0, 0)
				for i = 0, 128 do
					local angle = i * math.pi / 64
					gl.Vertex(math.sin(angle), math.cos(angle))
				end
			end)
		end)
	end
	if not self.miniMapList then
		return false
	end

	local color = getAreaColor(cmdID)
	local _, _, width, height = Spring.GetMiniMapGeometry()
	gl.PushAttrib()
	gl.PushMatrix()
	gl.Texture(false)
	gl.DepthTest(false)
	gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
	gl.Color(color[1], color[2], color[3], 0.5)
	gl.Translate(width * 0.5, height * 0.5, 0)
	gl.Scale(width, height, 1)
	gl.Rotate(math.deg(Spring.GetMiniMapRotation()), 0, 0, 1)
	gl.Translate(x / Game.mapSizeX - 0.5, 0.5 - z / Game.mapSizeZ, 0)
	gl.Scale(radius / Game.mapSizeX, radius / Game.mapSizeZ, 1)
	gl.CallList(self.miniMapList)
	gl.PopMatrix()
	gl.PopAttrib()
	return true
end

function AreaCommandPreview:Delete()
	if self.cylinderList then
		self.cylinderList = gl.DeleteList(self.cylinderList)
	end
	if self.miniMapList then
		self.miniMapList = gl.DeleteList(self.miniMapList)
	end
end

return AreaCommandPreview
