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

local function getAreaColor(cmdID, r, g, b)
	if r ~= nil then
		return r, g, b
	end

	-- Direct callers such as Quick Area Mex can draw without an engine call-in.
	local color = areaColors[CMD[cmdID] or GameCMD[cmdID]] or defaultAreaColor
	return color[1], color[2], color[3]
end

---@class (private) AreaCommandPreview
---@field hasStencil? boolean
---@field hasBuffers? boolean
---@field shader? integer
---@field vertexBuffer? VBO
---@field vertexArray? VAO
local AreaCommandPreview = {}
AreaCommandPreview.__index = AreaCommandPreview

function AreaCommandPreview.New()
	return setmetatable({}, AreaCommandPreview)
end

---@class (private) BufferedAreaCommandPreview: AreaCommandPreview
---@field shader integer
---@field vertexArray VAO
---@field postStart integer
---@field miniMapStart integer
---@field offsetUniform GL
---@field scaleUniform GL
---@field colorUniform GL

local segments = 128

local vertexSource = [[
#version 420 compatibility

layout(location = 0) in vec3 position;
uniform vec3 offset;
uniform vec3 scale;

void main() {
	gl_Position = gl_ModelViewProjectionMatrix * vec4(offset + position * scale, 1.0);
}
]]

local fragmentSource = [[
#version 420 compatibility

uniform vec4 color;
out vec4 fragColor;

void main() {
	fragColor = color;
}
]]

local function makeGeometry()
	local vertices = {}
	local function vertex(x, y, z)
		vertices[#vertices + 1] = x
		vertices[#vertices + 1] = y
		vertices[#vertices + 1] = z
	end

	local ring = {} ---@type table<integer, number[]>
	for i = 0, segments - 1 do
		local angle = i * 2 * math.pi / segments
		ring[i] = { math.sin(angle), math.cos(angle) }
	end
	---@param i integer
	local function cylinderVertex(i, y)
		local point = ring[i % segments]
		vertex(point[1], y, point[2])
	end

	for i = 0, segments - 1 do
		cylinderVertex(i, 1)
		cylinderVertex(i, 0)
		cylinderVertex(i + 1, 1)
		cylinderVertex(i + 1, 1)
		cylinderVertex(i, 0)
		cylinderVertex(i + 1, 0)
	end
	for i = 1, segments - 2 do
		cylinderVertex(0, 1)
		cylinderVertex(i, 1)
		cylinderVertex(i + 1, 1)
		cylinderVertex(0, 0)
		cylinderVertex(i + 1, 0)
		cylinderVertex(i, 0)
	end

	local postStart = #vertices / 3
	vertex(0, 0, 0)
	vertex(0, 1, 0)

	local miniMapStart = #vertices / 3
	vertex(0, 0, 0)
	for i = 0, segments do
		local point = ring[i % segments]
		vertex(point[1], point[2], 0)
	end

	return vertices, postStart, miniMapStart
end

local function initializeBuffers(preview)
	if not (gl.CreateShader and gl.GetVBO and gl.GetVAO) then
		return false
	end

	preview.shader = gl.CreateShader({
		vertex = vertexSource,
		fragment = fragmentSource,
	})
	preview.vertexBuffer = gl.GetVBO(GL.ARRAY_BUFFER, false)
	preview.vertexArray = gl.GetVAO()
	if not (preview.shader and preview.vertexBuffer and preview.vertexArray) then
		return false
	end

	local vertices, postStart, miniMapStart = makeGeometry()
	preview.vertexBuffer:Define(#vertices / 3, { { id = 0, name = "position", size = 3 } })
	preview.vertexBuffer:Upload(vertices)
	preview.vertexArray:AttachVertexBuffer(preview.vertexBuffer)
	gl.InstanceVBOTable.fillVAOSlots(preview.vertexArray)

	preview.postStart = postStart
	preview.miniMapStart = miniMapStart
	preview.offsetUniform = gl.GetUniformLocation(preview.shader, "offset")
	preview.scaleUniform = gl.GetUniformLocation(preview.shader, "scale")
	preview.colorUniform = gl.GetUniformLocation(preview.shader, "color")
	return true
end

local function ensureBuffers(preview)
	if preview.hasBuffers == nil then
		if initializeBuffers(preview) then
			preview.hasBuffers = true
		else
			preview:Delete()
			preview.hasBuffers = false
		end
	end
	return preview.hasBuffers
end

local function drawTerrainFan(x, y, z, radius, r, g, b)
	gl.PushAttrib()
	gl.Texture(false)
	gl.Fog(false)
	gl.Color(r, g, b, 0.25)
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
	gl.PopAttrib()
end

function AreaCommandPreview:DrawWorld(cmdID, x, y, z, radius, r, g, b)
	r, g, b = getAreaColor(cmdID, r, g, b)
	if self.hasStencil == nil then
		local _, stencil
		if type(gl.GetFixedState) == "function" and type(gl.DepthClamp) == "function" then
			_, stencil = gl.GetFixedState("stencil")
		end
		self.hasStencil = stencil ~= nil and stencil.GL_STENCIL_BITS > 0
	end
	if not (self.hasStencil and ensureBuffers(self)) then
		drawTerrainFan(x, y, z, radius, r, g, b)
		return
	end

	---@cast self BufferedAreaCommandPreview
	local _, _, minHeight, maxHeight = Spring.GetGroundExtremes()
	local bottom, top = minHeight - 250, maxHeight + 10000
	gl.PushAttrib()
	gl.UseShader(self.shader)
	gl.Uniform(self.offsetUniform, x, bottom, z)
	gl.Uniform(self.scaleUniform, radius, top - bottom, radius)
	gl.Uniform(self.colorUniform, r, g, b, 0.25)

	-- Mark terrain inside the cylinder, then blend the fill while clearing those stencil bits.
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
	self.vertexArray:DrawArrays(GL.TRIANGLES, self.postStart)

	gl.DepthTest(false)
	gl.StencilFunc(GL.NOTEQUAL, 0, 1)
	gl.StencilOp(GL.ZERO, GL.ZERO, GL.ZERO)
	gl.ColorMask(true, true, true, true)
	gl.Culling(GL.FRONT)
	self.vertexArray:DrawArrays(GL.TRIANGLES, self.postStart)

	gl.StencilTest(false)
	gl.Culling(false)
	gl.DepthClamp(false)
	gl.DepthTest(true)
	gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
	gl.LineWidth(2)
	gl.Uniform(self.offsetUniform, x, math.max(0, Spring.GetGroundHeight(x, z)), z)
	gl.Uniform(self.scaleUniform, 1, 128, 1)
	gl.Uniform(self.colorUniform, r, g, b, 0.9)
	self.vertexArray:DrawArrays(GL.LINES, 2, self.postStart)
	gl.UseShader(0)
	gl.PopAttrib()
end

function AreaCommandPreview:DrawInMiniMap(cmdID, x, z, radius, r, g, b)
	if not ensureBuffers(self) then
		return false
	end

	---@cast self BufferedAreaCommandPreview
	r, g, b = getAreaColor(cmdID, r, g, b)
	local _, _, width, height = Spring.GetMiniMapGeometry()
	gl.PushAttrib()
	gl.PushMatrix()
	gl.DepthTest(false)
	gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
	gl.Translate(width * 0.5, height * 0.5, 0)
	gl.Scale(width, height, 1)
	gl.Rotate(math.deg(Spring.GetMiniMapRotation()), 0, 0, 1)
	gl.Translate(x / Game.mapSizeX - 0.5, 0.5 - z / Game.mapSizeZ, 0)
	gl.Scale(radius / Game.mapSizeX, radius / Game.mapSizeZ, 1)
	gl.UseShader(self.shader)
	gl.Uniform(self.offsetUniform, 0, 0, 0)
	gl.Uniform(self.scaleUniform, 1, 1, 1)
	gl.Uniform(self.colorUniform, r, g, b, 0.5)
	self.vertexArray:DrawArrays(GL.TRIANGLE_FAN, segments + 2, self.miniMapStart)
	gl.UseShader(0)
	gl.PopMatrix()
	gl.PopAttrib()
	return true
end

function AreaCommandPreview:Delete()
	if self.vertexArray then
		self.vertexArray:Delete()
	end
	if self.vertexBuffer then
		self.vertexBuffer:Delete()
	end
	if self.shader then
		gl.DeleteShader(self.shader)
	end
	self.vertexArray, self.vertexBuffer, self.shader, self.hasBuffers = nil, nil, nil, nil
end

return AreaCommandPreview
