local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Unit Stencil GL4",
		desc = "A fun approach to minimizing the cost of some fun shaders",
		author = "Beherith",
		date = "2022.03.05",
		license = "GNU GPL, v2 or later",
		layer = 50,
		enabled = true,
		depends = { "gl4" },
	}
end

-- Localized Spring API for performance
local spEcho = Spring.Echo
local spGetViewGeometry = Spring.GetViewGeometry
local spGetFeatureDefID = Spring.GetFeatureDefID
local spValidFeatureID = Spring.ValidFeatureID

-- Key Idea: make a 1/2 or 1/4 sized texture 'stencil buffer' that can be used for units and features.
-- Draw features first at 0.5, then units at 1.0
-- Make this shared the same way screencopy texture is shared, via an api
-- bind and sample this texture if needed for any other method :)
-- It is drawn at the start of the frame when requested the frame before, so its users get this frame's camera and units.
-- Nothing is tracked until the first request, nor again after IDLE_STOP_DELAY without any.

local unitStencilVBO ---@type InstanceVBOTable
local featureStencilVBO ---@type InstanceVBOTable
local unitStencilShader = nil

local unitFeatureStencilTex ---@type string?

local stencilRequested = false
local tracking = false -- whether the instance tables follow the units and features
local lastRequestTime = 0 ---@type number
local changesThisFrame = 0

local unitInstanceData = {} -- unitDefID to the instance template: model mins, maxs and the instData padding
local featureInstanceData = {} -- featureDefID to the instance template, false for features without a usable model
-----------------------------------------------------------------
-- Configuration Constants
-----------------------------------------------------------------
local addRadius = 10
-- changes per frame uploaded one by one, the rest waits for one full upload before drawing
local MIN_SINGLE_UPLOADS = 8
local SINGLE_UPLOAD_SHARE = 0.25 -- or this share of the table, when that is more
local IDLE_STOP_DELAY = 120 -- seconds; long, as refilling the tables on the next request takes a few ms
local TRACKING_CALLINS = {
	"VisibleUnitAdded",
	"VisibleUnitRemoved",
	"VisibleUnitsChanged",
	"FeatureCreated",
	"FeatureDestroyed",
	"DrawGenesis",
}
-----------------------------------------------------------------
-- GL4 Backend Stuff

local LuaShader = gl.LuaShader
local InstanceVBOTable = gl.InstanceVBOTable
local popElementInstance = InstanceVBOTable.popElementInstance
local pushElementInstance = InstanceVBOTable.pushElementInstance

-- Use the geometry shader pipeline when supported, otherwise expand each unit
-- bounding box into its 3 visible faces inside the vertex shader, drawing an
-- instanced template mesh. Set to false to force-test the fallback.
local useGeometryShader = LuaShader.isGeometryShaderSupported

local vsSrc = [[
#version 420
#extension GL_ARB_uniform_buffer_object : require
#extension GL_ARB_shader_storage_buffer_object : require
#extension GL_ARB_shading_language_420pack: require

#line 5000

layout (location = 0) in vec4 unitModelMinXYZ;
layout (location = 1) in vec4 unitModelMaxXYZ;
layout (location = 2) in uvec4 instData;

//__ENGINEUNIFORMBUFFERDEFS__
//__DEFINES__

struct SUniformsBuffer {
    uint composite; //   u8 drawFlag; u8 unused1; u16 id;
    
    uint unused2;
    uint unused3;
    uint unused4;

    float maxHealth;
    float health;
    float unused5;
    float unused6;
    
    vec4 drawPos;
    vec4 speed;
    vec4[4] userDefined; //can't use float[16] because float in arrays occupies 4 * float space
};

layout(std140, binding=1) readonly buffer UniformsBuffer {
    SUniformsBuffer uni[];
}; 

#line 10000

uniform float addRadius = 10;

out DataVS {
	vec4 v_unitModelMinXYZ;
    vec4 v_unitModelMaxXYZ;
    vec4 v_centerPos;
};

void main()
{
	gl_Position = cameraViewProj * vec4(uni[instData.y].drawPos.xyz, 1.0); // We transform this vertex into the center of the model
    v_unitModelMinXYZ = unitModelMinXYZ;
    v_unitModelMaxXYZ = unitModelMaxXYZ;
    v_unitModelMaxXYZ.w = 1.0;
    v_centerPos = vec4(uni[instData.y].drawPos);
    // TODO: calculate radius in screen-space pixels

    // Make no primitives on stuff outside of screen
    if (isSphereVisibleXY(vec4(uni[instData.y].drawPos.xyz, 1.0), addRadius + unitModelMaxXYZ.x + unitModelMaxXYZ.z)) 
    v_unitModelMaxXYZ.w = 0.0; 

    // this checks the drawFlag of whether the unit is actually being drawn 
    // (this is ==1 when then unit is both visible and drawn as a full model (not icon)) 
    if ((uni[instData.y].composite & 0x00000003u) < 1u ) 
    v_unitModelMaxXYZ.w = 0.0; 
}
]]

local gsSrc = [[
#version 330
#extension GL_ARB_uniform_buffer_object : require
#extension GL_ARB_shading_language_420pack: require
//__ENGINEUNIFORMBUFFERDEFS__
//__DEFINES__
layout(points) in;
layout(triangle_strip, max_vertices = 12) out;
#line 20000

uniform float addRadius = 10;

in DataVS {
	vec4 v_unitModelMinXYZ;
    vec4 v_unitModelMaxXYZ;
    vec4 v_centerPos;
} dataIn[];

mat3 rotY;
vec4 centerpos;

void offsetVertex4( float x, float y, float z){
	vec3 primitiveCoords = vec3(x,y,z);
    primitiveCoords*= 1;
	vec3 vecnorm = sign(primitiveCoords);
	gl_Position = cameraViewProj * vec4(centerpos.xyz + rotY * ( vec3(addRadius ,0,addRadius)* vecnorm + primitiveCoords ), 1.0);
	EmitVertex();
}

#line 22000
void main(){
    vec4 Mins =  dataIn[0].v_unitModelMinXYZ;
    vec4 Maxs =  dataIn[0].v_unitModelMaxXYZ;
    if (Maxs.w < 0.5) return;
	centerpos = dataIn[0].v_centerPos;

    vec3 camPos = cameraViewInv[3].xyz ;
	vec3 camDir = normalize(camPos-centerpos.xyz);

    float s = sin(centerpos.w);
	float c = cos(centerpos.w);

    rotY =  mat3(
        c, 0.0, -s,
        0.0, 1.0, 0.0,
        s, 0.0, c);


    // Draw Top Face
    offsetVertex4( Mins.x, Maxs.y,  Mins.z);
    offsetVertex4( Maxs.x, Maxs.y,  Mins.z);
    offsetVertex4( Mins.x, Maxs.y,  Maxs.z);
    offsetVertex4( Maxs.x, Maxs.y,  Maxs.z);
    EndPrimitive();
    
    float leftright = (dot(vec3(c, 0, -s), camDir) < 0) ? Mins.x : Maxs.x;
        offsetVertex4( leftright, Maxs.y,  Mins.z);
        offsetVertex4( leftright, Maxs.y,  Maxs.z);
        offsetVertex4( leftright, Mins.y,  Mins.z);
        offsetVertex4( leftright, Mins.y,  Maxs.z);
        EndPrimitive();

        
    float frontback = (dot(vec3(s, 0, c), camDir) > 0) ? Maxs.z : Mins.z;
        offsetVertex4( Mins.x, Maxs.y,  frontback);
        offsetVertex4( Maxs.x, Maxs.y,  frontback);
        offsetVertex4( Mins.x, Mins.y,  frontback);
        offsetVertex4( Maxs.x, Mins.y,  frontback);
    
    EndPrimitive();
}
]]

local fsSrc = [[
#version 150 compatibility

uniform float stencilColor = 1.0; // 1 if we are stenciling

void main(void)
{
    gl_FragColor = vec4(stencilColor,stencilColor,stencilColor,1.0);
}
]]

-- Non-geometry-shader fallback vertex shader: it expands the unit's bounding box
-- into the same 3 camera-facing faces that the geometry shader emitted, but per
-- vertex over an instanced template mesh (see the fallback VAO setup below).
local vsSrcNoGS = [[
#version 420
#extension GL_ARB_uniform_buffer_object : require
#extension GL_ARB_shader_storage_buffer_object : require
#extension GL_ARB_shading_language_420pack: require

#line 5000

layout (location = 0) in float vinfo; // template vertex index 0..11
layout (location = 1) in vec4 unitModelMinXYZ;
layout (location = 2) in vec4 unitModelMaxXYZ;
layout (location = 3) in uvec4 instData;

//__ENGINEUNIFORMBUFFERDEFS__
//__DEFINES__

struct SUniformsBuffer {
    uint composite; //   u8 drawFlag; u8 unused1; u16 id;

    uint unused2;
    uint unused3;
    uint unused4;

    float maxHealth;
    float health;
    float unused5;
    float unused6;

    vec4 drawPos;
    vec4 speed;
    vec4[4] userDefined;
};

layout(std140, binding=1) readonly buffer UniformsBuffer {
    SUniformsBuffer uni[];
};

#line 10000

uniform float addRadius = 10;

void main()
{
    vec4 drawPos = uni[instData.y].drawPos;
    vec4 Mins = unitModelMinXYZ;
    vec4 Maxs = unitModelMaxXYZ;

    bool culled = false;
    // Make no primitives on stuff outside of screen
    if (isSphereVisibleXY(vec4(drawPos.xyz, 1.0), addRadius + unitModelMaxXYZ.x + unitModelMaxXYZ.z)) culled = true;
    // drawFlag check (==1 when unit is visible and drawn as a full model, not an icon)
    if ((uni[instData.y].composite & 0x00000003u) < 1u) culled = true;

    if (culled) {
        gl_Position = vec4(2.0, 2.0, 2.0, 1.0); // degenerate offscreen
        return;
    }

    vec4 centerpos = drawPos;
    vec3 camPos = cameraViewInv[3].xyz;
    vec3 camDir = normalize(camPos - centerpos.xyz);

    float s = sin(centerpos.w);
    float c = cos(centerpos.w);
    mat3 rotY = mat3(
        c, 0.0, -s,
        0.0, 1.0, 0.0,
        s, 0.0, c);

    float leftright = (dot(vec3(c, 0.0, -s), camDir) < 0.0) ? Mins.x : Maxs.x;
    float frontback = (dot(vec3(s, 0.0,  c), camDir) > 0.0) ? Maxs.z : Mins.z;

    int vid = int(vinfo);
    int face = vid / 4;
    int corner = vid - face * 4;
    vec3 p;
    if (face == 0) { // top face
        float x = ((corner & 1) == 0) ? Mins.x : Maxs.x;
        float z = (corner < 2) ? Mins.z : Maxs.z;
        p = vec3(x, Maxs.y, z);
    } else if (face == 1) { // camera-facing left/right face
        float y = (corner < 2) ? Maxs.y : Mins.y;
        float z = ((corner & 1) == 0) ? Mins.z : Maxs.z;
        p = vec3(leftright, y, z);
    } else { // camera-facing front/back face
        float x = ((corner & 1) == 0) ? Mins.x : Maxs.x;
        float y = (corner < 2) ? Maxs.y : Mins.y;
        p = vec3(x, y, frontback);
    }

    vec3 vecnorm = sign(p);
    gl_Position = cameraViewProj * vec4(centerpos.xyz + rotY * (vec3(addRadius, 0.0, addRadius) * vecnorm + p), 1.0);
}
]]

local function goodbye(reason)
	spEcho("Unit Stencil GL4 widget exiting with reason: " .. reason)
end
local resolution = 4
local vsx, vsy
function widget:ViewResize()
	local GL_R8 = 0x8229
	vsx, vsy = spGetViewGeometry()
	if unitFeatureStencilTex then
		gl.DeleteTexture(unitFeatureStencilTex)
	end
	unitFeatureStencilTex = gl.CreateTexture(vsx / resolution, vsy / resolution, {
		--format = GL.RGBA8,
		format = GL_R8,
		fbo = true,
		min_filter = GL.NEAREST,
		mag_filter = GL.NEAREST,
		wrap_s = GL.CLAMP_TO_EDGE,
		wrap_t = GL.CLAMP_TO_EDGE,
	})
end

-- Builds the static 3-quad (12 vertex) template mesh used by the fallback path
local function makeStencilTemplate()
	local templateVBO = gl.GetVBO(GL.ARRAY_BUFFER, false)
	templateVBO:Define(12, { { id = 0, name = "vinfo", size = 1 } })
	local vertexData = {}
	for v = 0, 11 do
		vertexData[#vertexData + 1] = v
	end
	templateVBO:Upload(vertexData)

	local indexData = {}
	for f = 0, 2 do -- each face is a 4-vertex strip -> 2 triangles
		local b = f * 4
		indexData[#indexData + 1] = b
		indexData[#indexData + 1] = b + 1
		indexData[#indexData + 1] = b + 2
		indexData[#indexData + 1] = b + 2
		indexData[#indexData + 1] = b + 1
		indexData[#indexData + 1] = b + 3
	end
	local indexVBO = gl.GetVBO(GL.ELEMENT_ARRAY_BUFFER, false)
	indexVBO:Define(#indexData)
	indexVBO:Upload(indexData)
	return templateVBO, indexVBO, #indexData
end

-- Attaches a wrapped VAO to a stencil VBO. When the geometry shader is available
-- each instance is a single point; otherwise we draw the template mesh instanced.
local function attachStencilVAO(stencilVBO, templateVBO, indexVBO, indexCount)
	if useGeometryShader then
		stencilVBO.VAO = gl.GetVAO()
		stencilVBO.VAO:AttachVertexBuffer(stencilVBO.instanceVBO)
		InstanceVBOTable.fillVAOSlots(stencilVBO.VAO)
	else
		local realVAO = InstanceVBOTable.makeVAOandAttach(templateVBO, stencilVBO.instanceVBO, indexVBO)
		-- so the resize can find the template mesh when it rebuilds the VAO
		stencilVBO.vertexVBO = templateVBO
		stencilVBO.indexVBO = indexVBO
		local vaoWrapper = {
			realVAO = realVAO,
			indexCount = indexCount,
			DrawArrays = function(self, _primitiveType, instanceCount)
				if instanceCount and instanceCount > 0 then
					self.realVAO:DrawElements(GL.TRIANGLES, self.indexCount, 0, instanceCount)
				end
			end,
			Delete = function(self)
				self.realVAO:Delete()
			end,
		}
		-- the resize will put a plain VAO into this field, keep our wrapper working like DrawPrimitiveAtUnit.lua does
		setmetatable(stencilVBO, {
			__index = function(_, key)
				if key == "VAO" then
					return vaoWrapper
				end
			end,
			__newindex = function(instanceTable, key, value)
				if key == "VAO" then
					vaoWrapper.realVAO = value
				else
					rawset(instanceTable, key, value)
				end
			end,
		})
	end
end

local function makeStencilVBO(name)
	-- In the geometry shader path the instance attributes start at location 0; in
	-- the fallback path location 0 is the template vertex, so they shift up by one.
	if useGeometryShader then
		return InstanceVBOTable.makeInstanceVBOTable({
			{ id = 0, name = "unitModelMinXYZ", size = 4 },
			{ id = 1, name = "unitModelMaxXYZ", size = 4 },
			{ id = 2, name = "instData", size = 4, type = GL.UNSIGNED_INT },
		}, 64, name, 2)
	else
		return InstanceVBOTable.makeInstanceVBOTable({
			{ id = 1, name = "unitModelMinXYZ", size = 4 },
			{ id = 2, name = "unitModelMaxXYZ", size = 4 },
			{ id = 3, name = "instData", size = 4, type = GL.UNSIGNED_INT },
		}, 64, name, 3)
	end
end

local function InitDrawPrimitiveAtUnit(modifiedShaderConf, DPATname)
	local engineUniformBufferDefs = LuaShader.GetEngineUniformBufferDefs()
	vsSrc = vsSrc:gsub("//__ENGINEUNIFORMBUFFERDEFS__", engineUniformBufferDefs)
	vsSrcNoGS = vsSrcNoGS:gsub("//__ENGINEUNIFORMBUFFERDEFS__", engineUniformBufferDefs)
	fsSrc = fsSrc:gsub("//__ENGINEUNIFORMBUFFERDEFS__", engineUniformBufferDefs)
	gsSrc = gsSrc:gsub("//__ENGINEUNIFORMBUFFERDEFS__", engineUniformBufferDefs)
	local shaderName = DPATname .. "Shader GL4"

	local DrawPrimitiveAtUnitShader = LuaShader({
		vertex = vsSrc,
		fragment = fsSrc,
		geometry = gsSrc,
		uniformInt = {
			--DrawPrimitiveAtUnitTexture = 0;
		},
		uniformFloat = {
			addRadius = 1,
			stencilColor = 1,
		},
	}, shaderName)

	local shaderCompiled = DrawPrimitiveAtUnitShader:Initialize()
	useGeometryShader = shaderCompiled

	if not shaderCompiled then
		DrawPrimitiveAtUnitShader = LuaShader({
			vertex = vsSrcNoGS,
			fragment = fsSrc,
			uniformInt = {
				--DrawPrimitiveAtUnitTexture = 0;
			},
			uniformFloat = {
				addRadius = 1,
				stencilColor = 1,
			},
		}, shaderName .. " (NoGS)")
		shaderCompiled = DrawPrimitiveAtUnitShader:Initialize()
		if not shaderCompiled then
			goodbye("Failed to compile " .. DPATname .. " GL4 ")
			return
		end
	end

	local templateVBO, indexVBO, indexCount
	if not useGeometryShader then
		templateVBO, indexVBO, indexCount = makeStencilTemplate()
	end

	unitStencilVBO = makeStencilVBO(DPATname .. "VBO")
	attachStencilVAO(unitStencilVBO, templateVBO, indexVBO, indexCount)

	featureStencilVBO = makeStencilVBO("featurestencil VBO")
	attachStencilVAO(featureStencilVBO, templateVBO, indexVBO, indexCount)
	featureStencilVBO.featureIDs = true
	featureStencilVBO.debugZombies = false -- dead features can be in there, see FlushUploads

	return DrawPrimitiveAtUnitShader
end

-- The 12 values of an instance: model mins, maxs, and the instData the engine fills in from the unit/featureID.
-- pushElementInstance copies them, so one template per def serves every push.
local function UnitInstanceData(unitDefID)
	local data = unitInstanceData[unitDefID]
	if data == nil then
		local model = UnitDefs[unitDefID].model
		data = { model.minx, math.min(0, model.miny), model.minz, 0, model.maxx, model.maxy, model.maxz, 0, 0, 0, 0, 0 }
		unitInstanceData[unitDefID] = data
	end
	return data
end

local function FeatureInstanceData(featureDefID)
	local data = featureInstanceData[featureDefID]
	if data == nil then
		data = false
		local model = FeatureDefs[featureDefID].model
		if model and (model.maxx - model.minx) >= 1 then -- goddamned geovents
			data = { model.minx, model.miny, model.minz, 0, model.maxx, model.maxy, model.maxz, 0, 0, 0, 0, 0 }
		end
		featureInstanceData[featureDefID] = data
	end
	return data
end

-- Whether to leave a change to the full upload before drawing: while nothing draws the stencil, or when this
-- frame has had enough single uploads
local function DeferUpload(instances)
	if instances.dirty or not stencilRequested then
		return true
	end
	changesThisFrame = changesThisFrame + 1
	return changesThisFrame > math.max(MIN_SINGLE_UPLOADS, instances.usedElements * SINGLE_UPLOAD_SHARE)
end

local function FlushUploads()
	changesThisFrame = 0
	if unitStencilVBO.dirty then
		InstanceVBOTable.uploadAllElements(unitStencilVBO)
		unitStencilVBO.dirty = false -- an empty table skips the upload, and with it this
	end
	if featureStencilVBO.dirty then
		-- a dead ID errors the whole upload, and players are not told when an enemy's wreck is gone: drop those first
		local featureIDs = featureStencilVBO.indextoInstanceID
		for i = featureStencilVBO.usedElements, 1, -1 do
			local featureID = featureIDs[i]
			if not spValidFeatureID(featureID) then
				popElementInstance(featureStencilVBO, featureID, true)
			end
		end
		InstanceVBOTable.uploadAllElements(featureStencilVBO)
		featureStencilVBO.dirty = false
	end
end

-- noUpload batches pushes: the whole table is uploaded once, before it is drawn
local function AddUnit(unitID, unitDefID, noUpload)
	pushElementInstance(unitStencilVBO, UnitInstanceData(unitDefID), unitID, true, noUpload, unitID)
end

local function AddFeature(featureID, noUpload)
	local featureDefID = spGetFeatureDefID(featureID)
	local data = featureDefID and FeatureInstanceData(featureDefID)
	if data then
		pushElementInstance(featureStencilVBO, data, featureID, true, noUpload, featureID)
	end
end

function widget:VisibleUnitAdded(unitID, unitDefID)
	AddUnit(unitID, unitDefID, DeferUpload(unitStencilVBO))
end

function widget:VisibleUnitsChanged(extVisibleUnits, extNumVisibleUnits)
	InstanceVBOTable.clearInstanceTable(unitStencilVBO)
	for unitID, unitDefID in pairs(extVisibleUnits) do
		AddUnit(unitID, unitDefID, true)
	end
end

function widget:VisibleUnitRemoved(unitID)
	if unitStencilVBO.instanceIDtoIndex[unitID] then
		popElementInstance(unitStencilVBO, unitID, DeferUpload(unitStencilVBO))
	end
end

function widget:FeatureCreated(featureID, allyTeam)
	AddFeature(featureID, DeferUpload(featureStencilVBO))
end

function widget:FeatureDestroyed(featureID)
	if featureStencilVBO.instanceIDtoIndex[featureID] then
		-- the last feature moves into the free slot: a dead one can error in a single upload, FlushUploads drops it
		local lastFeatureID = featureStencilVBO.indextoInstanceID[featureStencilVBO.usedElements]
		local noUpload = not spValidFeatureID(lastFeatureID) or DeferUpload(featureStencilVBO)
		popElementInstance(featureStencilVBO, featureID, noUpload)
	end
end

local function StartTracking()
	tracking = true
	widget:VisibleUnitsChanged(WG.unittrackerapi and WG.unittrackerapi.visibleUnits or {})
	InstanceVBOTable.clearInstanceTable(featureStencilVBO)
	for _, featureID in ipairs(Spring.GetAllFeatures()) do
		AddFeature(featureID, true)
	end
	for _, callin in ipairs(TRACKING_CALLINS) do
		widgetHandler:UpdateCallIn(callin)
	end
end

-- the tables go stale from here, StartTracking refills them
local function StopTracking()
	tracking = false
	for _, callin in ipairs(TRACKING_CALLINS) do
		widgetHandler:RemoveCallIn(callin)
	end
end

local function DrawMe() -- about 0.025 ms
	-- cleared every time, an empty scene must not keep the last stencil
	gl.Clear(GL.COLOR_BUFFER_BIT, 0, 0, 0, 0)
	local numFeatures, numUnits = featureStencilVBO.usedElements, unitStencilVBO.usedElements
	if numFeatures > 0 or numUnits > 0 then
		gl.Blending(GL.ONE, GL.ZERO)
		gl.Culling(false)
		unitStencilShader:Activate()
		if numFeatures > 0 then
			unitStencilShader:SetUniform("stencilColor", 0.5)
			featureStencilVBO.VAO:DrawArrays(GL.POINTS, numFeatures)
		end
		if numUnits > 0 then
			unitStencilShader:SetUniform("stencilColor", 1.0)
			unitStencilVBO.VAO:DrawArrays(GL.POINTS, numUnits)
		end
		unitStencilShader:Deactivate()
		gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
	end
end

-- The camera and the unit draw positions are already this frame's here, so the users (SSAO in
-- DrawWorldPreParticles) sample this frame's stencil; it used to be drawn in DrawWorld, after them.
-- Not DrawWorldPreUnit: leaving the main framebuffer mid world pass costs ~10 us CPU and ~6 us GPU more.
function widget:DrawGenesis()
	if stencilRequested then
		FlushUploads()
		gl.RenderToTexture(unitFeatureStencilTex, DrawMe)
		stencilRequested = false
		lastRequestTime = os.clock()
	elseif tracking and os.clock() - lastRequestTime > IDLE_STOP_DELAY then
		StopTracking()
	end
end

-- This shows the debug stencil texture
--[[ 
function widget:DrawScreen()
    gl.Color(1,1,1,1)
    gl.Blending(GL.ONE, GL.ZERO)
    gl.Texture(unitFeatureStencilTex)
	gl.TexRect(0, 0, vsx/resolution, vsy/resolution, 0, 0, 1, 1)
end
]]
--

-- The stencil drawn at the start of the next frame, so call this every frame the texture is used
local function GetUnitStencilTexture()
	if not tracking and unitStencilShader then
		StartTracking()
	end
	stencilRequested = true
	return unitFeatureStencilTex
end

function widget:Initialize()
	unitStencilShader = InitDrawPrimitiveAtUnit(nil, "unitStencils")
	if not unitStencilShader then
		widgetHandler:RemoveWidget()
		return
	end
	unitStencilShader:ActivateWith(function()
		unitStencilShader:SetUniformFloatAlways("addRadius", addRadius)
	end)
	widget:ViewResize()

	WG.unitstencilapi = {}
	WG.unitstencilapi.GetUnitStencilTexture = GetUnitStencilTexture
	WG.unitstencilapi.resolution = resolution -- screen pixels per stencil texel
	WG.unitstencilapi.members = {
		ok = "yes",
		vsSrc = vsSrc,
		gsSrc = gsSrc,
		fsSrc = fsSrc,
		unitStencilVBO = unitStencilVBO,
		featureStencilVBO = featureStencilVBO,
	}
	widgetHandler:RegisterGlobal("GetUnitStencilTexture", WG.unitstencilapi.GetUnitStencilTexture)

	StopTracking() -- until the first request
end

function widget:Shutdown()
	gl.DeleteTexture(unitFeatureStencilTex)
	unitFeatureStencilTex = nil
	WG.unitstencilapi = nil
	widgetHandler:DeregisterGlobal("GetUnitStencilTexture")
	if type(unitStencilShader) == "table" then
		unitStencilShader:Finalize()
		unitStencilShader = nil
	end
end
