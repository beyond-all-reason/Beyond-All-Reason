local versionNumber = "1.6"

local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Easy Facing",
		desc = "[v"
			.. string.format("%s", versionNumber)
			.. "] Enables changing building facing by holding left mouse button. Hold the right mouse button to change facing while queueing.",
		author = "very_bad_soldier",
		date = "2009.08.10",
		license = "GNU GPL v2",
		layer = 0,
		enabled = true,
	}
end

local removeWhenSpec = false -- remove the widget when spectating (or when the game has started and the player is a spectator)

-- Localized Spring API for performance
local spGetGameFrame = Spring.GetGameFrame
local spGetDrawFrame = Spring.GetDrawFrame

-- 1.1 Tweaks by Pako, big thx!

-- CONFIGURATION
local updateInt = 1 -- seconds for the ::update loop
local sens = 40 -- rotate mouse sensitivity - length of mouse movement vector
local drawForAll = false -- draw facing direction also for other buildings than labs

-- Arrow style (matches the buildsquare footprint look: soft fill, pale outline, rounded corners)
local ARROW_FILL_COLOR = { 0.0, 0.85, 0.3, 0.37 }
local ARROW_OUTLINE_COLOR = { 0.66, 1.0, 0.66, 0.45 }
local ARROW_CORNER_RADIUS = 2.6 -- elmos
local ARROW_OUTLINE_WIDTH = 1.0 -- elmos
local ARROW_CHEVRON_DEPTH = 0.45 -- inner chevron position, 0 = at the tip edges, 1 = at the base centre
local ARROW_CHEVRON_WIDTH = 1.5 -- elmos
local ARROW_CHEVRON_BASE_GAP = 5 -- elmos the chevron legs stop short of the flat side
local ARROW_GAP = 2 -- elmos between the building footprint and the arrow's flat side
local PREUNIT_PASS_ALPHA = 0.8 -- opacity multiplier of the base DrawWorldPreUnit pass
local OVERLAY_PASS_ENABLED = true -- redraw the arrow in DrawWorld (on top of units) so it stays faintly visible when covered
local OVERLAY_PASS_ALPHA = 0.3 -- opacity multiplier of the DrawWorld overlay pass
-- Height above the terrain, same as gui_buildsquare_gl4 so the arrow sits on the footprint's surface
local HEIGHT_OFFSET = 0.5
local PREGAME_STARTBOX_HEIGHT_OFFSET = 2.0

--------------------------------------------------------------------------------

local inDrag = false
local mouseDeltaX = 0
local mouseDeltaY = 0
local mouseXStartRotate = 0
local mouseYStartRotate = 0
local mouseXStartDrag = 0
local mouseYStartDrag = 0
local ineffect = false
local gameStarted, lastTimeUpdate

-------------------------------------------------------------------------------

local isntFactory = {}
local unitZsize = {}
local unitFloatOnWater = {}
local unitUnderwater = {}
for udefID, def in ipairs(UnitDefs) do
	unitFloatOnWater[udefID] = def.floatOnWater == true
	unitUnderwater[udefID] = (def.modCategories and def.modCategories.underwater) == true
	if def.isFactory == false or #def.buildOptions == 0 then
		isntFactory[udefID] = true
	else
		-- factories that only build flying units (air labs) have no fixed exit point, so facing is meaningless
		local buildsGroundUnit = false
		for i = 1, #def.buildOptions do
			local buildDef = UnitDefs[def.buildOptions[i]]
			if buildDef and not buildDef.canFly then
				buildsGroundUnit = true
				break
			end
		end
		if not buildsGroundUnit then
			isntFactory[udefID] = true
		end
	end
	unitZsize[udefID] = def.zsize
end

local spGetModKeyState = Spring.GetModKeyState
local spGetGameSeconds = Spring.GetGameSeconds
local spGetActiveCommand = Spring.GetActiveCommand
local spGetMouseState = Spring.GetMouseState
local spTraceScreenRay = Spring.TraceScreenRay
local spGetCameraVectors = Spring.GetCameraVectors
local spWarpMouse = Spring.WarpMouse
local spGetBuildFacing = Spring.GetBuildFacing
local spSetBuildFacing = Spring.SetBuildFacing
local spPos2BuildPos = Spring.Pos2BuildPos
local spSetActiveCommand = Spring.SetActiveCommand
local spGetCmdDescIndex = Spring.GetCmdDescIndex
local spTestBuildOrder = Spring.TestBuildOrder
local spGiveOrder = Spring.GiveOrder
local spGetInvertQueueKey = Spring.GetInvertQueueKey
local spGetGroundHeight = Spring.GetGroundHeight
local spGetWaterPlaneLevel = Spring.GetWaterPlaneLevel

local CMDTYPE_ICON_BUILDING = CMDTYPE.ICON_BUILDING

local floor = math.floor
local atan2 = math.atan2
local pi = math.pi
local sqrt = math.sqrt

local glColor = gl.Color
local glVertex = gl.Vertex
local glBeginEnd = gl.BeginEnd
local glCallList = gl.CallList
local glTexture = gl.Texture
local glUseShader = gl.UseShader
local glUniform = gl.Uniform
local GL_TRIANGLES = GL.TRIANGLES
local GL_QUADS = GL.QUADS

-- Arrow geometry in local units (before the per-building scale): base along x = 0 from z = -32 to 32, tip at x = 24.
local ARROW_BASE_HALF = 32
local ARROW_TIP = 24
local ARROW_QUAD_PADDING = 6 -- keeps the antialiased edge inside the quad
-- The quad is a grid so it can follow the terrain: cells of about 5 elmos on the largest labs, finer than the
-- 8-elmo heightmap.
local ARROW_GRID_X = 8
local ARROW_GRID_Z = 16

local arrowShader
local arrowUniforms = {}
local arrowGridList

-- Draped on the heightmap like gui_buildsquare_gl4's cells: same sampling, waterline and height offset.
local arrowVertexShader = [[
#version 150 compatibility
uniform sampler2D heightmapTex;
uniform vec2 mapSize;
uniform vec4 placement; // base centre x, z; local +x direction in world space, scaled to elmos
uniform float floatOnWater;
uniform float waterLevel;
uniform float heightOffset;
varying vec2 vLocal;

vec2 heightmapUVatWorldPos(vec2 worldpos) {
	vec2 inverseMapSize = vec2(1.0) / mapSize;
	vec2 heightmaptexel = vec2(8.0, 8.0);
	worldpos += vec2(-8.0, -8.0) * (worldpos * inverseMapSize) + vec2(4.0, 4.0);
	vec2 uvhm = clamp(worldpos, heightmaptexel, mapSize - heightmaptexel);
	return uvhm * inverseMapSize;
}

void main() {
	vLocal = gl_Vertex.xz;
	vec2 forward = placement.zw;
	vec2 worldXZ = placement.xy + gl_Vertex.x * forward + gl_Vertex.z * vec2(-forward.y, forward.x);
	float worldY = textureLod(heightmapTex, heightmapUVatWorldPos(worldXZ), 0.0).x;
	worldY = mix(worldY, max(worldY, waterLevel), floatOnWater) + heightOffset;
	gl_Position = gl_ModelViewProjectionMatrix * vec4(worldXZ.x, worldY, worldXZ.y, 1.0);
}
]]

local arrowFragmentShader = [[
#version 150 compatibility
uniform float worldScale; // local units -> elmos
uniform float cornerRadius; // elmos
uniform float outlineWidth; // elmos
uniform float chevronDepth; // 0..1 along the leading-edge distance
uniform float chevronWidth; // elmos
uniform float chevronBaseGap; // elmos the chevron legs stop short of the base
uniform float alphaMultiplier;
uniform vec4 fillColor;
uniform vec4 outlineColor;
varying vec2 vLocal;

const vec2 A = vec2(0.0, -32.0);
const vec2 B = vec2(0.0, 32.0);
const vec2 C = vec2(24.0, 0.0);
// Incenter and inradius of the triangle; the incircle touches the base so the incenter is at (inradius, 0).
const float INRADIUS = 32.0 / 3.0;
const vec2 INCENTER = vec2(INRADIUS, 0.0);
// Inward normals of the two leading edges (A->C and B->C).
const vec2 N_AC = vec2(-0.8, 0.6);
const vec2 N_BC = vec2(-0.8, -0.6);

float sdTriangle(vec2 p, vec2 p0, vec2 p1, vec2 p2) {
	vec2 e0 = p1 - p0, e1 = p2 - p1, e2 = p0 - p2;
	vec2 v0 = p - p0, v1 = p - p1, v2 = p - p2;
	vec2 pq0 = v0 - e0 * clamp(dot(v0, e0) / dot(e0, e0), 0.0, 1.0);
	vec2 pq1 = v1 - e1 * clamp(dot(v1, e1) / dot(e1, e1), 0.0, 1.0);
	vec2 pq2 = v2 - e2 * clamp(dot(v2, e2) / dot(e2, e2), 0.0, 1.0);
	float s = sign(e0.x * e2.y - e0.y * e2.x);
	vec2 d = min(min(vec2(dot(pq0, pq0), s * (v0.x * e0.y - v0.y * e0.x)),
	                 vec2(dot(pq1, pq1), s * (v1.x * e1.y - v1.y * e1.x))),
	                 vec2(dot(pq2, pq2), s * (v2.x * e2.y - v2.y * e2.x)));
	return -sqrt(d.x) * sign(d.y);
}

void main() {
	vec2 p = vLocal;
	// Round the corners without changing the outer extent: shrink the triangle towards its incenter by the
	// radius, then grow the distance field back out by the same amount.
	float radiusLocal = min(cornerRadius / worldScale, INRADIUS * 0.9);
	float shrink = 1.0 - radiusLocal / INRADIUS;
	vec2 a = INCENTER + (A - INCENTER) * shrink;
	vec2 b = INCENTER + (B - INCENTER) * shrink;
	vec2 c = INCENTER + (C - INCENTER) * shrink;
	float edgeDistance = (sdTriangle(p, a, b, c) - radiusLocal) * worldScale; // elmos, negative inside
	float antialias = fwidth(edgeDistance);
	float coverage = 1.0 - smoothstep(0.0, antialias, edgeDistance);
	float outline = smoothstep(-outlineWidth - antialias, -outlineWidth + antialias, edgeDistance);

	// Inner chevron: a band parallel to the two leading edges, measured in local units so it scales with the arrow.
	float leadingDistance = min(dot(p - A, N_AC), dot(p - B, N_BC));
	float maxLeadingDistance = dot(-A, N_AC); // at the base centre
	float chevronCentre = chevronDepth * maxLeadingDistance;
	float chevronDistance = abs(leadingDistance - chevronCentre) * worldScale;
	float chevronAntialias = fwidth(chevronDistance);
	float chevron = 1.0 - smoothstep(chevronWidth * 0.5 - chevronAntialias, chevronWidth * 0.5 + chevronAntialias, chevronDistance);
	// Keep the chevron clear of the outline band so they don't merge into a blob at the base corners.
	chevron *= 1.0 - smoothstep(-outlineWidth * 2.0 - antialias, -outlineWidth * 2.0 + antialias, edgeDistance);
	// ...and stop its legs short of the flat side so the arrow keeps a clean base.
	float baseDistance = p.x * worldScale;
	float baseAntialias = fwidth(baseDistance);
	chevron *= smoothstep(chevronBaseGap - baseAntialias, chevronBaseGap + baseAntialias, baseDistance);

	// The fill gets a touch denser towards the tip so the direction reads even without the outline.
	float tipMix = clamp(p.x / C.x, 0.0, 1.0);
	float fillAlpha = fillColor.a * mix(0.85, 1.15, tipMix);

	float detail = max(outline, chevron * 0.85);
	vec3 color = mix(fillColor.rgb, outlineColor.rgb, detail);
	float alpha = mix(fillAlpha, outlineColor.a, detail);
	gl_FragColor = vec4(color, alpha * coverage * alphaMultiplier);
}
]]

local function initArrowShader()
	if not gl.CreateShader then
		return
	end
	arrowShader = gl.CreateShader({
		vertex = arrowVertexShader,
		fragment = arrowFragmentShader,
		uniformInt = {
			heightmapTex = 0,
		},
		uniformFloat = {
			mapSize = { Game.mapSizeX, Game.mapSizeZ },
			worldScale = 1.0,
			cornerRadius = ARROW_CORNER_RADIUS,
			outlineWidth = ARROW_OUTLINE_WIDTH,
			chevronDepth = ARROW_CHEVRON_DEPTH,
			chevronWidth = ARROW_CHEVRON_WIDTH,
			chevronBaseGap = ARROW_CHEVRON_BASE_GAP,
			alphaMultiplier = 1.0,
			fillColor = ARROW_FILL_COLOR,
			outlineColor = ARROW_OUTLINE_COLOR,
		},
	})
	if not arrowShader then
		Spring.Echo("Easy Facing: arrow shader failed to compile, using the plain triangle: " .. tostring(gl.GetShaderLog()))
		return
	end
	arrowUniforms.worldScale = gl.GetUniformLocation(arrowShader, "worldScale")
	arrowUniforms.alphaMultiplier = gl.GetUniformLocation(arrowShader, "alphaMultiplier")
	arrowUniforms.placement = gl.GetUniformLocation(arrowShader, "placement")
	arrowUniforms.floatOnWater = gl.GetUniformLocation(arrowShader, "floatOnWater")
	arrowUniforms.waterLevel = gl.GetUniformLocation(arrowShader, "waterLevel")
	arrowUniforms.heightOffset = gl.GetUniformLocation(arrowShader, "heightOffset")
end

local function drawArrowGrid()
	local x0, x1 = -ARROW_QUAD_PADDING, ARROW_TIP + ARROW_QUAD_PADDING
	local z0, z1 = -ARROW_BASE_HALF - ARROW_QUAD_PADDING, ARROW_BASE_HALF + ARROW_QUAD_PADDING
	local stepX = (x1 - x0) / ARROW_GRID_X
	local stepZ = (z1 - z0) / ARROW_GRID_Z
	for i = 0, ARROW_GRID_X - 1 do
		local xa = x0 + i * stepX
		local xb = xa + stepX
		for j = 0, ARROW_GRID_Z - 1 do
			local za = z0 + j * stepZ
			local zb = za + stepZ
			glVertex(xa, 0, za)
			glVertex(xa, 0, zb)
			glVertex(xb, 0, zb)
			glVertex(xb, 0, za)
		end
	end
end

local function deleteArrowShader()
	if arrowShader then
		gl.DeleteShader(arrowShader)
		arrowShader = nil
	end
	if arrowGridList then
		gl.DeleteList(arrowGridList)
		arrowGridList = nil
	end
end

local function maybeRemoveSelf()
	if removeWhenSpec and Spring.GetSpectatingState() and (spGetGameFrame() > 0 or gameStarted) then
		widgetHandler:RemoveWidget()
	end
end

---map of reason to unitDefID
---@type table<string, number>
local forceShow = {}

local function getForceShowUnitDefID()
	-- show facing arrow as long as any source wants us to show it (logical OR)
	local reason = next(forceShow, nil)
	return reason and forceShow[reason] or nil
end

-- Traces the cursor the way the build preview does, so the arrow lands on the drawn footprint. In game the engine
-- traces through water to the seabed unless the unit floats; the pregame square uses gui_buildsquare_gl4's trace.
local function traceBuildPosition(unitDefID, mx, my)
	local _, coords
	if spGetGameFrame() > 0 then
		_, coords = spTraceScreenRay(mx, my, true, true, false, not unitFloatOnWater[unitDefID])
	else
		_, coords = spTraceScreenRay(mx, my, true, false, false, unitUnderwater[unitDefID] == true)
	end
	return coords
end

local function getVector2dLen(vector)
	return sqrt((vector[1] * vector[1]) + (vector[2] * vector[2]))
end

local function normalizeVector2d(vector)
	local len = getVector2dLen(vector)
	local normVec = { 0.0, 0.0 }
	normVec[1] = vector[1] / len
	normVec[2] = vector[2] / len
	return normVec
end

-- I currently get all degrees in a range from 0 to 270 and 0 to -90
-- this is a hack to correct this
-- also corrects values > 360
local function normalizeDegreeRange(degree)
	if degree < 0 then
		degree = 360.0 + degree
	elseif degree > 360 then
		degree = degree - 360
	end
	return degree
end

local function getRotationVectors2d(vectorA, vectorB)
	vectorA = normalizeVector2d(vectorA)
	vectorB = normalizeVector2d(vectorB)
	local radian = atan2(vectorA[2], vectorA[1]) - atan2(vectorB[2], vectorB[1])
	local val = (360 * radian) / (2 * pi)
	return normalizeDegreeRange(val)
end

-- returns the rotation degrees between mouse move vector and defined forward vector
local function getMouseFacingDegree(mouseVec)
	local forwVec = { 0.0, 1.0 }
	return getRotationVectors2d(forwVec, mouseVec)
end

local function getFacingByMouseDelta(mouseDeltaX, mouseDeltaY)
	local camVecs = spGetCameraVectors() -- would be cool to update this only on a callin like "onCameraMoved()"

	local mouseMovVec = { mouseDeltaX, mouseDeltaY }
	local mMovVecLen = getVector2dLen(mouseMovVec)

	if mMovVecLen < sens then
		return nil
	end

	local mouseDegree = getMouseFacingDegree(mouseMovVec)

	-- calculate the camera angle
	local camRight2d = { camVecs.right[1], -camVecs.right[3] }
	local camDegree = getMouseFacingDegree(camRight2d) - 90
	camDegree = normalizeDegreeRange(camDegree)

	-- take the camera angle into account here
	mouseDegree = mouseDegree + camDegree
	mouseDegree = normalizeDegreeRange(mouseDegree)

	local newFacing = nil
	if mouseDegree >= 280.0 or mouseDegree < 45.0 then
		newFacing = 2
	elseif mouseDegree >= 45.0 and mouseDegree < 135.0 then
		newFacing = 1
	elseif mouseDegree >= 135.0 and mouseDegree < 225.0 then
		newFacing = 0
	elseif mouseDegree >= 225.0 and mouseDegree < 280.0 then
		newFacing = 3
	else
		newFacing = 0 -- should not happen
	end

	return newFacing
end

--------------------------------------------------------------------------------
-- Left+right chord placement
--
-- With the left button held on a build command the engine's GuiHandler owns the mouse, so it also receives the
-- right button press/release used to rotate the facing. Releasing the right button while the left one is still
-- held makes the engine cancel the build command and drop its pending left click, so the eventual left release
-- places nothing. We can't intercept those events (the engine never asks Lua), so watch the button state instead:
-- restore the build command when the right button comes up mid-chord and issue the placement ourselves when the
-- left button is finally released.

local chordCmdID -- build command active while both buttons were held
local pendingCmdID -- build command to place when the left button is released
local prevLmb = false

local function placePendingBuild(mx, my)
	local _, cmdID, cmdType = spGetActiveCommand()
	if cmdID ~= pendingCmdID or cmdType ~= CMDTYPE_ICON_BUILDING then
		return -- the player switched command in the meantime
	end

	local unitDefID = -cmdID
	local coords = traceBuildPosition(unitDefID, mx, my)
	if not coords then
		return
	end

	local facing = spGetBuildFacing()
	local bx, by, bz = spPos2BuildPos(unitDefID, coords[1], coords[2], coords[3], facing)
	if spTestBuildOrder(unitDefID, bx, by, bz, facing) == 0 then
		return -- blocked: keep the command active, like the engine does on a failed click
	end

	local alt, ctrl, meta, shift = spGetModKeyState()
	local opts = {}
	if alt then
		opts[#opts + 1] = "alt"
	end
	if ctrl then
		opts[#opts + 1] = "ctrl"
	end
	if meta then
		opts[#opts + 1] = "meta"
	end
	if shift then
		opts[#opts + 1] = "shift"
	end
	spGiveOrder(cmdID, { bx, by, bz, facing }, opts)

	-- mirror the engine: the command stays active only while queueing
	if not shift and not spGetInvertQueueKey() then
		spSetActiveCommand(nil)
	end
end

local function trackChordPlacement()
	local mx, my, lmb, _, rmb = spGetMouseState()
	local _, cmdID, cmdType = spGetActiveCommand()
	local buildCmdActive = (cmdType == CMDTYPE_ICON_BUILDING)

	if lmb and rmb then
		if buildCmdActive then
			chordCmdID = cmdID
		end
		-- a right press re-arms the engine's pending click, so it handles a left release during this chord itself
		pendingCmdID = nil
	elseif lmb then
		if chordCmdID then
			-- right button released mid-chord: the engine just cancelled the build command
			if not buildCmdActive then
				local cmdIndex = spGetCmdDescIndex(chordCmdID)
				if cmdIndex and cmdIndex >= 0 then
					spSetActiveCommand(cmdIndex)
				end
			end
			pendingCmdID = chordCmdID
			chordCmdID = nil
		end
	else
		if pendingCmdID and prevLmb and not rmb then
			placePendingBuild(mx, my)
		end
		pendingCmdID = nil
		chordCmdID = nil
	end
	prevLmb = lmb
end

local function manipulateFacing()
	ineffect = false

	-- check if valid command
	local _, cmd_id, cmd_type = spGetActiveCommand()
	if not cmd_id then
		return
	end

	-- check if build command
	if cmd_type ~= 20 then
		return -- quit here if not a build command
	end

	local mx, my, lmb, mmb, rmb = spGetMouseState()
	if lmb and rmb then
		if not inDrag then
			mouseDeltaX = 0
			mouseDeltaY = 0
			mouseXStartRotate = mx
			mouseYStartRotate = my
			mouseXStartDrag = mx
			mouseYStartDrag = my
		end
		inDrag = true
	else
		inDrag = false
	end

	if inDrag then
		local curDeltaX = mx - mouseXStartRotate
		mouseDeltaX = mouseDeltaX + curDeltaX
		local curDeltaY = my - mouseYStartRotate
		mouseDeltaY = mouseDeltaY + curDeltaY

		local newFacing = getFacingByMouseDelta(mouseDeltaX, mouseDeltaY)
		if newFacing ~= nil then
			mouseDeltaX = 0
			mouseDeltaY = 0

			if newFacing ~= spGetBuildFacing() then
				spSetBuildFacing(newFacing)
			end
		end

		if mouseXStartRotate ~= mx or mouseYStartRotate ~= my then
			spWarpMouse(mouseXStartRotate, mouseYStartRotate) -- set old mouse coords to prevent mouse movement
		end
	end
	ineffect = true
end

-- Placement computed once per draw frame in DrawWorldPreUnit; the DrawWorld overlay pass reuses it.
local arrowDrawFrame = -1
local arrowX, arrowZ = 0, 0 -- centre of the arrow's flat side
local arrowForwardX, arrowForwardZ = 0, 1 -- unit vector the arrow points along
local arrowWorldScale = 1
local arrowFloatOnWater = false
local arrowWaterLevel = 0
local arrowHeightOffset = HEIGHT_OFFSET

-- world-space direction of each build facing: 0 south, 1 east, 2 north, 3 west
local facingForwardX = { [0] = 0, 1, 0, -1 }
local facingForwardZ = { [0] = 1, 0, -1, 0 }

local function computeArrowPlacement()
	local forceShowUnitDefID = getForceShowUnitDefID()
	if not ineffect and not forceShowUnitDefID then
		return false
	end

	local _, cmd_id, cmd_type = spGetActiveCommand()
	if cmd_type ~= 20 and not forceShowUnitDefID then
		return false -- quit here if not a build command
	end

	local unitDefID = forceShowUnitDefID or -cmd_id
	if drawForAll == false and isntFactory[unitDefID] then
		return false
	end

	local mx, my = spGetMouseState()
	local _, _, _, shift = spGetModKeyState()
	if shift and inDrag then
		mx = mouseXStartDrag
		my = mouseYStartDrag
	end

	local coords = traceBuildPosition(unitDefID, mx, my)
	if not coords then
		return false
	end

	local facing = spGetBuildFacing()
	local centerX, _, centerZ = spPos2BuildPos(unitDefID, coords[1], coords[2], coords[3], facing)
	local forwardX = facingForwardX[facing] or 0
	local forwardZ = facingForwardZ[facing] or 1
	local transSpace = unitZsize[unitDefID] * 4 --should be ysize but its not there?!?
	local transDistance = transSpace + ARROW_GAP -- footprint edge plus a gap so the arrow doesn't touch the building

	arrowX = centerX + forwardX * transDistance
	arrowZ = centerZ + forwardZ * transDistance
	arrowForwardX = forwardX
	arrowForwardZ = forwardZ
	arrowWorldScale = (transSpace or 70) / 70
	arrowFloatOnWater = unitFloatOnWater[unitDefID] == true
	arrowWaterLevel = spGetWaterPlaneLevel and spGetWaterPlaneLevel() or 0
	if spGetGameFrame() <= 0 and WG.map_startbox ~= nil then
		arrowHeightOffset = PREGAME_STARTBOX_HEIGHT_OFFSET
	else
		arrowHeightOffset = HEIGHT_OFFSET
	end
	return true
end

-- Fallback without the shader: the plain triangle, its corners on the terrain.
local function drawArrowVertex(localX, localZ)
	local scale = arrowWorldScale
	local worldX = arrowX + (localX * arrowForwardX - localZ * arrowForwardZ) * scale
	local worldZ = arrowZ + (localX * arrowForwardZ + localZ * arrowForwardX) * scale
	local worldY = spGetGroundHeight(worldX, worldZ)
	if arrowFloatOnWater and worldY < arrowWaterLevel then
		worldY = arrowWaterLevel
	end
	glVertex(worldX, worldY + arrowHeightOffset, worldZ)
end

local function drawArrowTriangle()
	drawArrowVertex(0, -ARROW_BASE_HALF)
	drawArrowVertex(0, ARROW_BASE_HALF)
	drawArrowVertex(ARROW_TIP, 0)
end

local function drawOrientation(alphaMultiplier)
	gl.DepthTest(false)
	if arrowShader and arrowGridList then
		glTexture(0, "$heightmap")
		glUseShader(arrowShader)
		glUniform(arrowUniforms.worldScale, arrowWorldScale)
		glUniform(arrowUniforms.alphaMultiplier, alphaMultiplier)
		glUniform(
			arrowUniforms.placement,
			arrowX,
			arrowZ,
			arrowForwardX * arrowWorldScale,
			arrowForwardZ * arrowWorldScale
		)
		glUniform(arrowUniforms.floatOnWater, arrowFloatOnWater and 1 or 0)
		glUniform(arrowUniforms.waterLevel, arrowWaterLevel)
		glUniform(arrowUniforms.heightOffset, arrowHeightOffset)
		glCallList(arrowGridList)
		glUseShader(0)
		glTexture(0, false)
	else
		glColor(0.0, 1.0, 0.0, 0.45 * alphaMultiplier)
		glBeginEnd(GL_TRIANGLES, drawArrowTriangle)
		glColor(1.0, 1.0, 1.0, 1.0)
	end
	gl.DepthTest(true)
end

function widget:GameStart()
	gameStarted = true
	maybeRemoveSelf()
end

function widget:PlayerChanged(playerID)
	maybeRemoveSelf()
end

function widget:Initialize()
	if Spring.IsReplay() or spGetGameFrame() > 0 then
		maybeRemoveSelf()
	end

	initArrowShader()
	if arrowShader then
		arrowGridList = gl.CreateList(glBeginEnd, GL_QUADS, drawArrowGrid)
	end

	WG.easyfacing = {}
	WG.easyfacing.setForceShow = function(reason, enabled, unitDefID)
		if enabled then
			forceShow[reason] = unitDefID
		else
			forceShow[reason] = nil
		end
	end
end

function widget:Shutdown()
	deleteArrowShader()
	WG.easyfacing = nil
end

function widget:Update()
	trackChordPlacement()

	local time = floor(spGetGameSeconds())

	-- update timers once every <updateInt> seconds
	if time % updateInt == 0 and time ~= lastTimeUpdate then
		lastTimeUpdate = time
	else
		manipulateFacing()
	end
end

function widget:DrawWorldPreUnit()
	if computeArrowPlacement() then
		arrowDrawFrame = spGetDrawFrame()
		if PREUNIT_PASS_ALPHA > 0 then
			drawOrientation(PREUNIT_PASS_ALPHA)
		end
	end
end

-- Overlay pass: redraws the arrow that DrawWorldPreUnit just drew, on top of units, at reduced opacity so it stays
-- visible when covered. Reuses the placement computed by the pre-unit pass; only the alpha multiplier differs.
function widget:DrawWorld()
	if
		not OVERLAY_PASS_ENABLED
		or OVERLAY_PASS_ALPHA <= 0
		or arrowDrawFrame ~= spGetDrawFrame()
	then
		return
	end
	drawOrientation(OVERLAY_PASS_ALPHA)
end
