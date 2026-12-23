local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Highlight Commander Wrecks",
		desc = "Show a vertical beam on each dead commander that can be resurrected",
		author = "citrine",
		date = "2024",
		license = "GNU GPL, v2 or later",
		version = 5,
		layer = 0,
		enabled = true,
	}
end

-- configuration

local useTeamColor = true

local CYLINDER_SECTIONS = 16
local CYLINDER_RADIUS = 5
local CYLINDER_HEIGHT = 500

local DEFAULT_OPACITY = 0.5
local DEFAULT_COLOR = { 0.9, 0.5, 1, DEFAULT_OPACITY }

local highlightUnitNames = {}

local SpringGetAllFeatures = Spring.GetAllFeatures
local SpringGetFeatureResurrect = Spring.GetFeatureResurrect
local SpringGetFeatureTeam = Spring.GetFeatureTeam
local SpringGetSpectatingState = Spring.GetSpectatingState
local SpringGetLocalAllyTeamID = Spring.GetLocalAllyTeamID

local _, fullView = SpringGetSpectatingState()
local myAllyTeamID = SpringGetLocalAllyTeamID()

-- GL4

local LuaShader = gl.LuaShader
local InstanceVBOTable = gl.InstanceVBOTable

local pushElementInstance = InstanceVBOTable.pushElementInstance
local popElementInstance = InstanceVBOTable.popElementInstance

local vsSrc = [[
    #version 420
    #line 10000

    //__ENGINEUNIFORMBUFFERDEFS__

    layout (location = 0) in vec3 local_pos;

    layout (location = 1) in vec3 world_pos;
    layout (location = 2) in float radius;
    layout (location = 3) in float height;
    layout (location = 4) in vec4 color;

    out DataVS {
        vec4 vertex_color;
        float local_y;
        float cameraDistance;
    };

    #line 15000
    void main() {
        cameraDistance = length(world_pos.xyz - cameraViewInv[3].xyz);

        float effectiveRadius = radius * clamp(cameraDistance / 4500, 1.0, 2.5);

        vec2 result_pos_xz = local_pos.xz * effectiveRadius + world_pos.xz;
        vec3 result_pos = vec3(result_pos_xz.x, world_pos.y + local_pos.y * height, result_pos_xz.y);

        gl_Position = cameraViewProj * vec4(result_pos, 1.0);

        vertex_color = color;
        local_y = local_pos.y;
    }
]]

local fsSrc = [[
    #version 420
    #line 20000

    in DataVS {
        vec4 vertex_color;
        float local_y;
        float cameraDistance;
    };

    out vec4 output_color;

    #line 25000
    void main() {
        output_color.rgba = vec4(
            vertex_color.rgb,
            clamp(
                vertex_color.a
                * (1 - sqrt(local_y)) // more opacity near the ground
                * clamp(cameraDistance / 4500, 0.25, 1.1), // more opacity from far away
                0.0,
                1.0
            )
        );
    }
]]

local shader
local highlightVBOLayout = {
	{ id = 0, name = "position", size = 3 },
}
---@type InstanceVBOTable?
local instanceVBO = nil
local instanceVBOLayout = {
	{ id = 1, name = "position", size = 3 },
	{ id = 2, name = "radius", size = 1 },
	{ id = 3, name = "height", size = 1 },
	{ id = 4, name = "color", size = 4 },
}

local function makeCylinderVBO(sections)
	local vboData = {}
	for i = 0, sections do
		local theta = 2 * math.pi * i / sections
		local x = math.cos(theta)
		local z = math.sin(theta)

		vboData[#vboData + 1] = x
		vboData[#vboData + 1] = 0
		vboData[#vboData + 1] = z

		vboData[#vboData + 1] = x
		vboData[#vboData + 1] = 1
		vboData[#vboData + 1] = z
	end

	local numVertices = #vboData / 3

	local vbo = gl.GetVBO(GL.ARRAY_BUFFER, true)
	vbo:Define(numVertices, highlightVBOLayout)
	vbo:Upload(vboData)

	return vbo, numVertices
end

---Wraps a vertex buffer in an instance buffer for the wreck highlights.
---@return InstanceVBOTable? instanceTable `nil` when the buffer could not be created.
local function makeInstanceVBO(layout, vertexVBO, numVertices)
	local vbo = InstanceVBOTable.makeInstanceVBOTable(layout, nil, "gfx_highlight_commander_wrecks")
	vbo.vertexVBO = vertexVBO
	vbo.numVertices = numVertices
	vbo.VAO =
		InstanceVBOTable.fillVAOSlots(InstanceVBOTable.makeVAOandAttach(vbo.vertexVBO, vbo.instanceVBO), false, true)
	return vbo
end

local function initGL4()
	local cylinderVBO, cylinderVertices = makeCylinderVBO(CYLINDER_SECTIONS)
	instanceVBO = makeInstanceVBO(instanceVBOLayout, cylinderVBO, cylinderVertices)

	local engineUniformBufferDefs = LuaShader.GetEngineUniformBufferDefs()
	vsSrc = vsSrc:gsub("//__ENGINEUNIFORMBUFFERDEFS__", engineUniformBufferDefs)
	fsSrc = fsSrc:gsub("//__ENGINEUNIFORMBUFFERDEFS__", engineUniformBufferDefs)
	shader = LuaShader({
		vertex = vsSrc,
		fragment = fsSrc,
	}, "gfx_highlight_commander_wrecks")
	local shaderCompiled = shader:Initialize()
	return shaderCompiled
end

-- widget code

local function shouldHighlight(unitName)
	return highlightUnitNames[unitName] or false
end

local function addHighlight(featureID, noUpload)
	local m, _, _, _, _, _ = Spring.GetFeatureResources(featureID)
	if m > 0 then
		local x, y, z = Spring.GetFeaturePosition(featureID)
		y = Spring.GetGroundHeight(x, z) - 50 --account for deformable terrain
		local color = DEFAULT_COLOR
		if useTeamColor then
			local featureTeamID = SpringGetFeatureTeam(featureID)

			if featureTeamID ~= nil and featureTeamID >= 0 then -- -1: belongs to no allyteam
				local r, g, b = Spring.GetTeamColor(featureTeamID)
				if r then
					color = { r, g, b, DEFAULT_OPACITY }
				end
			end
		end
		pushElementInstance(instanceVBO, {
			x,
			y,
			z,
			CYLINDER_RADIUS,
			CYLINDER_HEIGHT,
			unpack(color),
		}, featureID, true, noUpload)
	end
end

local function removeHighlight(featureID, noUpload)
	popElementInstance(instanceVBO, featureID, noUpload)
end

-- on never seen ground under a shroud (WG.shroud): no beam until the ground is seen
local hiddenWrecks = {} ---@type table<integer, true>
local shroudGeneration, shroudRevision = 0, 0

-- missions and scenarios make a wreck resurrectable only after its FeatureCreated: checked in the next Update
local pendingFeatures = {} ---@type table<integer, true>

local function checkAddHighlight(featureID, noUpload)
	local resUnitName = SpringGetFeatureResurrect(featureID)
	if resUnitName ~= nil and shouldHighlight(resUnitName) then
		local shroud = WG.shroud
		if shroud and shroud.active and shroud.isFeatureHidden(featureID) then
			hiddenWrecks[featureID] = true
			return
		end
		addHighlight(featureID, noUpload)
	end
end

local function checkRemoveHighlight(featureID, noUpload)
	if instanceVBO.instanceIDtoIndex[featureID] ~= nil then
		removeHighlight(featureID, noUpload)
	end
end

local function checkAllFeatures()
	if instanceVBO == nil then
		return
	end

	InstanceVBOTable.clearInstanceTable(instanceVBO)
	hiddenWrecks = {}

	for _, featureID in ipairs(SpringGetAllFeatures()) do
		checkAddHighlight(featureID, true)
	end

	InstanceVBOTable.uploadAllElements(instanceVBO)
end

function widget:DrawWorld()
	if Spring.IsGUIHidden() then
		return
	end
	if instanceVBO.usedElements == 0 then
		return
	end

	gl.DepthTest(GL.LEQUAL)
	shader:Activate()
	instanceVBO.VAO:DrawArrays(GL.TRIANGLE_STRIP, instanceVBO.numVertices, 0, instanceVBO.usedElements, 0)
	shader:Deactivate()
end

-- wrecks slide, fall and get pushed by explosions, and there is no callin for it
local function followMovedWrecks()
	local instanceData, step = instanceVBO.instanceData, instanceVBO.instanceStep
	for featureID, index in pairs(instanceVBO.instanceIDtoIndex) do
		local x, _, z = Spring.GetFeaturePosition(featureID)
		local offset = (index - 1) * step
		if x and (instanceData[offset + 1] ~= x or instanceData[offset + 3] ~= z) then
			addHighlight(featureID)
		end
	end
end

local followTimer = 0 ---@type number

function widget:Update(dt)
	local shroud = WG.shroud
	local generation = shroud and shroud.generation or 0
	if generation ~= shroudGeneration then
		-- the shroud may hide wrecks again
		checkAllFeatures()
	elseif shroud and shroud.revision ~= shroudRevision then
		for featureID in pairs(hiddenWrecks) do
			if not shroud.isFeatureHidden(featureID) then
				hiddenWrecks[featureID] = nil
				addHighlight(featureID)
			end
		end
	end
	shroudGeneration, shroudRevision = generation, shroud and shroud.revision or 0

	for featureID in pairs(pendingFeatures) do
		pendingFeatures[featureID] = nil
		checkAddHighlight(featureID)
	end

	followTimer = followTimer + dt
	if followTimer > 0.5 then
		followTimer = 0
		followMovedWrecks()
	end
end

function widget:FeatureCreated(featureID, allyTeamID)
	if (SpringGetFeatureResurrect(featureID) or "") == "" then
		pendingFeatures[featureID] = true
	else
		checkAddHighlight(featureID)
	end
end

function widget:FeatureDestroyed(featureID, allyTeamID)
	pendingFeatures[featureID] = nil
	hiddenWrecks[featureID] = nil
	checkRemoveHighlight(featureID)
end

function widget:PlayerChanged(playerID)
	if playerID ~= Spring.GetLocalPlayerID() then
		return
	end
	local _, newFullView = SpringGetSpectatingState()
	local newAllyTeamID = SpringGetLocalAllyTeamID()
	if newFullView ~= fullView or newAllyTeamID ~= myAllyTeamID then
		fullView, myAllyTeamID = newFullView, newAllyTeamID
		checkAllFeatures()
	end
end

function widget:TeamColorsChanged()
	if useTeamColor and instanceVBO and instanceVBO.usedElements > 0 then
		checkAllFeatures()
	end
end

function widget:Initialize()
	if not gl.CreateShader then
		-- no shader support, so just remove the widget itself, especially for headless
		widgetHandler:RemoveWidget()
		return
	end
	if not initGL4() then
		widgetHandler:RemoveWidget()
		return
	end
	highlightUnitNames = {}
	for _, unitDef in pairs(UnitDefs) do
		if unitDef.customParams.iscommander or unitDef.customParams.isscavcommander then
			highlightUnitNames[unitDef.name] = true
		end
	end

	WG.highlightcomwrecks = {}
	WG.highlightcomwrecks.setUseTeamColor = function(value)
		useTeamColor = value
		checkAllFeatures()
	end
	checkAllFeatures()
end

function widget:Shutdown()
	if instanceVBO and instanceVBO.VAO then
		instanceVBO.VAO:Delete()
	end
	if shader then
		shader:Finalize()
	end
	WG.highlightcomwrecks = nil
end

function widget:GetConfigData()
	return {
		useTeamColor = useTeamColor,
	}
end

function widget:SetConfigData(data)
	if data.useTeamColor ~= nil then
		useTeamColor = data.useTeamColor
	end
end
