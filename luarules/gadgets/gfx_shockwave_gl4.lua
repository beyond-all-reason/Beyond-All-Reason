local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Shockwave GL4",
		desc = "Draws the barshockwave ground flash of weapon explosions from a BC7 sheet",
		author = "efrec",
		date = "2026-12-17",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

-- Keep in step with gamedata/explosions_post.lua.
local function isShockwaveGroundFlash(spawner)
	return type(spawner) == "table"
		and spawner.class == "CSimpleGroundFlash"
		and type(spawner.properties) == "table"
		and spawner.properties.texture == "barshockwave"
end

-- Read before explosions_post.lua removes the shockwaves.
local function loadEffectDefinitions()
	local system = VFS.Include("gamedata/system.lua")
	local definitions = {}
	for _, filename in ipairs(VFS.DirList("effects/", "*.lua", nil, true)) do
		local environment = setmetatable({}, { __index = system }) ---@as table
		environment._G = environment
		local success, effects = pcall(VFS.Include, filename, environment)
		if success and type(effects) == "table" then
			for name, effect in pairs(effects) do
				if type(name) == "string" and type(effect) == "table" then
					definitions[name:lower()] = effect
				end
			end
		end
	end
	return definitions
end

---@return table<string, table[]?> shockwaveGroundFlashes CEG name to its shockwave spawners
local function getShockwaveGroundFlashes(definitions)
	local shockwaveGroundFlashes = {}
	for name, definition in pairs(definitions) do
		for _, spawner in pairs(definition) do
			if isShockwaveGroundFlash(spawner) and (spawner.count or 1) > 0 then
				local spawners = shockwaveGroundFlashes[name] or {}
				spawners[#spawners + 1] = spawner
				shockwaveGroundFlashes[name] = spawners
			end
		end
	end
	return shockwaveGroundFlashes
end

local function getCegName(explosionGenerator)
	return type(explosionGenerator) == "string" and explosionGenerator:lower():match("^custom:(.+)$") or nil
end

local function getExplosionGeneratorName(weaponDef)
	return getCegName(weaponDef.customParams.explosion_generator)
end

---@return table[] spawners
local function getShockwaveCegSpawners(definition, shockwaveGroundFlashes)
	local spawners = {}
	for _, spawner in pairs(definition or {}) do
		if
			type(spawner) == "table"
			and spawner.class == "CExpGenSpawner"
			and type(spawner.properties) == "table"
			and (spawner.count or 1) > 0
			and shockwaveGroundFlashes[getCegName(spawner.properties.explosiongenerator)]
		then
			spawners[#spawners + 1] = spawner
		end
	end
	return spawners
end

if gadgetHandler:IsSyncedCode() then
	local SendToUnsynced = SendToUnsynced

	local explosions, explosionValueCount = {}, 0

	function gadget:Explosion(weaponDefID, px, py, pz)
		local n = explosionValueCount
		explosions[n + 1] = px
		explosions[n + 2] = py
		explosions[n + 3] = pz
		explosions[n + 4] = weaponDefID
		explosionValueCount = n + 4
	end

	function gadget:GameFramePost()
		if explosionValueCount > 0 then
			SendToUnsynced("shockwave_explosions", explosions, explosionValueCount)
			explosions, explosionValueCount = {}, 0
		end
	end

	function gadget:Initialize()
		local definitions = loadEffectDefinitions()
		local shockwaveGroundFlashes = getShockwaveGroundFlashes(definitions)
		local registeredCount = 0
		for weaponDefID, weaponDef in pairs(WeaponDefs) do
			local cegName = getExplosionGeneratorName(weaponDef)
			if
				shockwaveGroundFlashes[cegName]
				or #getShockwaveCegSpawners(definitions[cegName], shockwaveGroundFlashes) > 0
			then
				gadgetHandler:RegisterExplosion(weaponDefID)
				registeredCount = registeredCount + 1
			end
		end
		if registeredCount == 0 then
			gadgetHandler:RemoveGadget()
		end
	end
else
	local SHEET_TEXTURE = "bitmaps/default/BARshockwave1.dds"
	local MAP_DEPTH_TEXTURE = "$map_gbuffer_zvaltex"
	local INSTANCE_VISIBLE_INDEX = 19

	local math_floor = math.floor
	local math_max = math.max
	local math_random = math.random
	local math_sqrt = math.sqrt
	local DEGREES_TO_RADIANS = math.pi / 180

	local spGetGameFrame = Spring.GetGameFrame
	local spGetGroundHeight = Spring.GetGroundHeight
	local spGetLocalAllyTeamID = Spring.GetLocalAllyTeamID
	local spGetSpectatingState = Spring.GetSpectatingState
	local spIsPosInAirLos = Spring.IsPosInAirLos

	local glBlending = gl.Blending
	local glDepthMask = gl.DepthMask
	local glDepthTest = gl.DepthTest
	local glPolygonOffset = gl.PolygonOffset
	local glTexture = gl.Texture

	local GL_ONE = GL.ONE
	local GL_ONE_MINUS_SRC_ALPHA = GL.ONE_MINUS_SRC_ALPHA
	local GL_SRC_ALPHA = GL.SRC_ALPHA

	local LuaShader = gl.LuaShader
	local InstanceVBOTable = gl.InstanceVBOTable
	local pushElementInstance = InstanceVBOTable.pushElementInstance
	local popElementInstance = InstanceVBOTable.popElementInstance

	local gameSpeed = Game.gameSpeed

	local shockwavesByWeaponDefID = {}
	local shockwaveChainsByWeaponDefID = {}
	local colormapColors = {}

	local shockwaveShader ---@type LuaShaderInstance
	local shockwaveVBO ---@type InstanceVBOTable
	local isSoftened = false
	local isVoidGround, isVoidWater = false, false
	local liveShockwaves = {}
	local delayedExplosions = {}

	local myAllyTeamID = spGetLocalAllyTeamID()
	local isFullView = select(2, spGetSpectatingState())

	local vsSrc = [[
#version 420
#extension GL_ARB_uniform_buffer_object : require
#extension GL_ARB_shading_language_420pack: require
#line 10000

//__DEFINES__
//__ENGINEUNIFORMBUFFERDEFS__

layout (location = 0) in vec4 position_xy_uv;
layout (location = 1) in vec4 positionAndBirthFrame;
layout (location = 2) in vec4 normalAndTtl;
layout (location = 3) in vec4 rotationAndSize; // radians and frames
layout (location = 4) in vec4 animationAndGrowth; // a negative period plays back and forth
layout (location = 5) in vec4 colormapAndVisibility;

//__COLORMAP_COLORS__

out DataVS {
	vec4 frameUVs;
	float frameBlend;
	vec4 colormapColor;
	vec3 worldPosition;
	noperspective vec2 screenUV;
	float viewDepth;
};

vec4 getColormapColor(float age, int first, int count)
{
	if (age >= 1.0) {
		return COLORMAP_COLORS[first + count - 1];
	}
	float position = max(age, 0.0) * float(count - 1);
	int index = int(position);
	return mix(COLORMAP_COLORS[first + index], COLORMAP_COLORS[first + min(index + 1, count - 1)], position - float(index));
}

void main()
{
	if (colormapAndVisibility.z < 0.5) {
		gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
		return;
	}

	float elapsedFrames = timeInfo.x - positionAndBirthFrame.w;
	float time = elapsedFrames + timeInfo.w;
	// The engine updates a ground flash once in the frame it spawns.
	float updates = elapsedFrames + 1.0;
	float smoothUpdates = time + 1.0;

	vec3 normal = normalAndTtl.xyz;
	vec3 side1 = normalize(cross(normal, vec3(1.0, 0.0, 0.0)));
	vec3 side2 = cross(side1, normal);
	float size = rotationAndSize.w + animationAndGrowth.w * smoothUpdates;
	float angle = rotationAndSize.x + (rotationAndSize.y + rotationAndSize.z * time) * time;
	vec3 corner = (side1 * position_xy_uv.x + side2 * position_xy_uv.y) * size;
	corner = corner * cos(angle) + cross(normal, corner) * sin(angle);

	worldPosition = positionAndBirthFrame.xyz + corner;
	gl_Position = cameraViewProj * vec4(worldPosition, 1.0);
	screenUV = gl_Position.xy / gl_Position.w * 0.5 + 0.5;
	viewDepth = (cameraView * vec4(worldPosition, 1.0)).z;

	float columns = animationAndGrowth.x;
	float rows = animationAndGrowth.y;
	float period = abs(animationAndGrowth.z);
	float progress = 0.0;
	if (period > 0.0) {
		progress = (animationAndGrowth.z < 0.0)
			? 1.0 - abs(mod(time, 2.0 * period) / period - 1.0)
			: mod(time, period) / period;
	}
	float frame = fract(progress) * (columns * rows - 1.0);
	float frame0 = floor(frame);
	float frame1 = frame0 + 1.0;
	vec4 cells = vec4(mod(frame0, columns), floor(frame0 / columns), mod(frame1, columns), floor(frame1 / columns));
	frameUVs = (position_xy_uv.zwzw + cells) / vec4(columns, rows, columns, rows);
	frameBlend = fract(frame);

	float age = updates / normalAndTtl.w;
	colormapColor = getColormapColor(age, int(colormapAndVisibility.x), int(colormapAndVisibility.y));
}
]]

	local fsSrc = [[
#version 420
#extension GL_ARB_uniform_buffer_object : require
#extension GL_ARB_shading_language_420pack: require
#line 20000

//__DEFINES__
//__ENGINEUNIFORMBUFFERDEFS__

uniform sampler2D sheetTex;
uniform sampler2D mapDepthTex;

in DataVS {
	vec4 frameUVs;
	float frameBlend;
	vec4 colormapColor;
	vec3 worldPosition;
	noperspective vec2 screenUV;
	float viewDepth;
};

out vec4 fragColor;

void main()
{
	vec4 color = mix(texture(sheetTex, frameUVs.xy), texture(sheetTex, frameUVs.zw), frameBlend) * colormapColor;

	float fogDistance = length(worldPosition - cameraViewInv[3].xyz);
	float fogFactor = clamp((fogParams.y - fogDistance) * fogParams.w, 0.0, 1.0);
	color.rgb = mix(color.rgb, fogColor.rgb * color.a, 1.0 - fogFactor);

#if SOFTEN == 1
	float mapDepth = texture(mapDepthTex, screenUV).x;
	#if DEPTH_CLIP01 == 0
		mapDepth = mapDepth * 2.0 - 1.0;
	#endif
	float mapViewDepth = -cameraProj[3][2] / (cameraProj[2][2] + mapDepth);
	color *= pow(smoothstep(-float(SOFTEN_DISTANCE), 0.0, viewDepth - mapViewDepth), float(SOFTEN_EXPONENT));
#endif

	if (color.a <= 0.01) {
		discard;
	}
	fragColor = color;
}
]]

	local function parseExpression(value)
		if type(value) == "number" then
			return { value }
		end
		if type(value) ~= "string" then
			return nil
		end
		local expression = { 0.0 }
		for token in value:gmatch("%S+") do
			if token:sub(1, 1) == "r" then
				local range = tonumber(token:sub(2))
				if not range then
					return nil
				end
				expression[#expression + 1] = range
			else
				local constant = tonumber(token)
				if not constant then
					return nil
				end
				expression[1] = expression[1] + constant
			end
		end
		return expression
	end

	local function parseVector(value)
		if type(value) ~= "string" then
			return nil
		end
		local vector = {}
		for component in (value .. ","):gmatch("([^,]*),") do
			local expression = parseExpression(component)
			if not expression then
				return nil
			end
			vector[#vector + 1] = expression
		end
		return #vector == 3 and vector or nil
	end

	local function evaluateExpression(expression)
		local value = expression[1]
		for i = 2, #expression do
			value = value + expression[i] * math_random()
		end
		return value
	end

	---@return integer? colormapFirstColor nil when the colormap has fewer than two colors
	---@return integer colormapColorCount
	local function addColormap(colormap, colormapFirstColors, colormapColorCounts)
		if colormapFirstColors[colormap] then
			return colormapFirstColors[colormap], colormapColorCounts[colormap]
		end
		local values = {}
		for token in tostring(colormap):gmatch("%S+") do
			values[#values + 1] = tonumber(token)
		end
		local colorCount = math_floor(#values / 4)
		if colorCount < 2 then
			return nil, 0
		end
		local firstColor = (#colormapColors / 4) ---@as integer
		for i = 1, colorCount * 4 do
			colormapColors[#colormapColors + 1] = values[i]
		end
		colormapFirstColors[colormap] = firstColor
		colormapColorCounts[colormap] = colorCount
		return firstColor, colorCount
	end

	local function parseShockwave(spawner, colormapFirstColors, colormapColorCounts)
		local properties = {}
		for key, value in pairs(spawner.properties) do
			properties[key:lower()] = value
		end
		local colormapFirstColor, colormapColorCount =
			addColormap(properties.colormap, colormapFirstColors, colormapColorCounts)
		local shockwave = {
			count = spawner.count or 1,
			ground = spawner.ground == true,
			water = spawner.water == true,
			voidground = spawner.voidground == true,
			voidwater = spawner.voidwater == true,
			air = spawner.air == true,
			underwater = spawner.underwater == true,
			size = parseExpression(properties.size or 0),
			sizeGrowth = parseExpression(properties.sizegrowth or 0),
			ttl = parseExpression(properties.ttl or 0),
			pos = parseVector(properties.pos or "0, 0, 0"),
			rotParams = parseVector(properties.rotparams or "0, 0, 0"),
			animParams = parseVector(properties.animparams or "1, 1, 0"),
			colormapFirstColor = colormapFirstColor,
			colormapColorCount = colormapColorCount,
		}
		for _, key in ipairs({ "size", "sizeGrowth", "ttl", "pos", "rotParams", "animParams", "colormapFirstColor" }) do
			if shockwave[key] == nil then
				return nil
			end
		end
		return shockwave
	end

	local function parseShockwaveChain(spawner, shockwavesByCegName)
		local properties = {}
		for key, value in pairs(spawner.properties) do
			properties[key:lower()] = value
		end
		local chain = {
			count = spawner.count or 1,
			ground = spawner.ground == true,
			water = spawner.water == true,
			voidground = spawner.voidground == true,
			voidwater = spawner.voidwater == true,
			air = spawner.air == true,
			underwater = spawner.underwater == true,
			delay = parseExpression(properties.delay or 0),
			pos = parseVector(properties.pos or "0, 0, 0"),
			shockwaves = shockwavesByCegName[getCegName(properties.explosiongenerator)],
		}
		if chain.delay == nil or chain.pos == nil then
			return nil
		end
		return chain
	end

	-- Lua cannot see unit or shield hits.
	local function getExplosionSurface(height, groundHeight)
		local altitude = height - groundHeight
		if altitude < -20 then
			return nil
		elseif height >= 5 then
			if altitude >= 20 then
				return "air"
			end
			return isVoidGround and "voidground" or "ground"
		elseif height > -5 then
			if groundHeight > -2 then
				return isVoidGround and "voidground" or "ground"
			end
			return isVoidWater and "voidwater" or "water"
		end
		return (not isVoidWater) and "underwater" or nil
	end

	-- The camera term in the engine's version cancels out.
	local function getGroundFlashNormal(x, z, quadSize)
		quadSize = math_max(quadSize, 1)
		local height0 = spGetGroundHeight(x + quadSize, z)
		local height1 = spGetGroundHeight(x - quadSize, z)
		local height2 = spGetGroundHeight(x, z + quadSize)
		local height3 = spGetGroundHeight(x, z - quadSize)

		local ax, ay, az = -quadSize, height2 - height0, quadSize
		local bx, by, bz = -quadSize, height3 - height0, -quadSize
		local n0x, n0y, n0z = ay * bz - az * by, az * bx - ax * bz, ax * by - ay * bx
		local length0 = math_sqrt(n0x * n0x + n0y * n0y + n0z * n0z)
		ax, ay, az = quadSize, height3 - height1, -quadSize
		bx, by, bz = quadSize, height2 - height1, quadSize
		local n1x, n1y, n1z = ay * bz - az * by, az * bx - ax * bz, ax * by - ay * bx
		local length1 = math_sqrt(n1x * n1x + n1y * n1y + n1z * n1z)

		local nx = n0x / length0 + n1x / length1
		local ny = n0y / length0 + n1y / length1
		local nz = n0z / length0 + n1z / length1
		local length = math_sqrt(nx * nx + ny * ny + nz * nz) -- never 0
		return nx / length, ny / length, nz / length
	end

	local function isShockwaveVisible(x, y, z)
		return isFullView or spIsPosInAirLos(x, y, z, myAllyTeamID)
	end

	local function spawnShockwave(shockwave, explosionX, explosionZ, birthFrame)
		local ttl = math_floor(evaluateExpression(shockwave.ttl))
		if ttl <= 0 then
			return
		end
		local size = evaluateExpression(shockwave.size)
		local sizeGrowth = evaluateExpression(shockwave.sizeGrowth)
		local x = explosionX + evaluateExpression(shockwave.pos[1])
		local z = explosionZ + evaluateExpression(shockwave.pos[3])
		local y = spGetGroundHeight(x, z) + 1
		local normalX, normalY, normalZ = getGroundFlashNormal(x, z, size + sizeGrowth * ttl)
		local rotParams, animParams = shockwave.rotParams, shockwave.animParams
		local visible = isShockwaveVisible(x, y, z)

		local instance = {
			x,
			y,
			z,
			birthFrame,
			normalX,
			normalY,
			normalZ,
			ttl,
			evaluateExpression(rotParams[3]) * DEGREES_TO_RADIANS,
			evaluateExpression(rotParams[1]) * DEGREES_TO_RADIANS / gameSpeed,
			evaluateExpression(rotParams[2]) * DEGREES_TO_RADIANS / (gameSpeed * gameSpeed),
			size,
			evaluateExpression(animParams[1]),
			evaluateExpression(animParams[2]),
			evaluateExpression(animParams[3]),
			sizeGrowth,
			shockwave.colormapFirstColor,
			shockwave.colormapColorCount,
			visible and 1 or 0,
			0,
		}
		local instanceID = pushElementInstance(shockwaveVBO, instance)
		liveShockwaves[#liveShockwaves + 1] = {
			instanceID = instanceID,
			instance = instance,
			x = x,
			y = y,
			z = z,
			-- The engine updates a ground flash once in the frame it spawns.
			expireFrame = birthFrame + ttl - 1,
			visible = visible,
		}
	end

	local function spawnExplosionShockwaves(shockwaves, x, y, z, birthFrame)
		local surface = getExplosionSurface(y, spGetGroundHeight(x, z))
		if surface == nil then
			return
		end
		for _, shockwave in ipairs(shockwaves) do
			if shockwave[surface] then
				for _ = 1, shockwave.count do
					spawnShockwave(shockwave, x, z, birthFrame)
				end
			end
		end
	end

	local function spawnShockwaves(_, explosions, explosionValueCount)
		local frame = spGetGameFrame()
		for i = 1, explosionValueCount, 4 do
			local x, y, z, weaponDefID = explosions[i], explosions[i + 1], explosions[i + 2], explosions[i + 3]
			local shockwaves = shockwavesByWeaponDefID[weaponDefID]
			if shockwaves then
				spawnExplosionShockwaves(shockwaves, x, y, z, frame)
			end
			local chains = shockwaveChainsByWeaponDefID[weaponDefID]
			if chains then
				local surface = getExplosionSurface(y, spGetGroundHeight(x, z))
				for _, chain in ipairs(chains) do
					if surface and chain[surface] then
						for _ = 1, chain.count do
							local pos = chain.pos
							local spawnX = x + evaluateExpression(pos[1])
							local spawnY = y + evaluateExpression(pos[2])
							local spawnZ = z + evaluateExpression(pos[3])
							local spawnFrame = frame + math_max(math_floor(evaluateExpression(chain.delay)), 0)
							if spawnFrame == frame then
								spawnExplosionShockwaves(chain.shockwaves, spawnX, spawnY, spawnZ, frame)
							else
								delayedExplosions[#delayedExplosions + 1] = {
									shockwaves = chain.shockwaves,
									x = spawnX,
									y = spawnY,
									z = spawnZ,
									spawnFrame = spawnFrame,
								}
							end
						end
					end
				end
			end
		end
		return true
	end

	local function updateShockwaveVisibility(liveShockwave)
		local visible = isShockwaveVisible(liveShockwave.x, liveShockwave.y, liveShockwave.z)
		if visible ~= liveShockwave.visible then
			liveShockwave.visible = visible
			liveShockwave.instance[INSTANCE_VISIBLE_INDEX] = visible and 1 or 0
			pushElementInstance(shockwaveVBO, liveShockwave.instance, liveShockwave.instanceID, true)
		end
	end

	local function initGL4()
		local colormapConstants = {}
		for i = 1, #colormapColors, 4 do
			colormapConstants[#colormapConstants + 1] = string.format(
				"vec4(%.4f, %.4f, %.4f, %.4f)",
				colormapColors[i],
				colormapColors[i + 1],
				colormapColors[i + 2],
				colormapColors[i + 3]
			)
		end
		local colormapDeclaration = string.format(
			"const vec4 COLORMAP_COLORS[%d] = vec4[%d](%s);",
			#colormapConstants,
			#colormapConstants,
			table.concat(colormapConstants, ", ")
		)

		local mapDepthInfo = gl.TextureInfo(MAP_DEPTH_TEXTURE)
		isSoftened = Spring.GetConfigInt("SoftParticles", 1) > 0 and mapDepthInfo ~= nil and mapDepthInfo.xsize > 0

		shockwaveShader = LuaShader.CheckShaderUpdates({
			vsSrc = vsSrc:gsub("//__COLORMAP_COLORS__", colormapDeclaration),
			fsSrc = fsSrc,
			shaderName = "ShockwaveGL4",
			uniformInt = { sheetTex = 0, mapDepthTex = 1 },
			uniformFloat = {},
			-- The engine's soft-particle settings for ground flashes.
			shaderConfig = {
				SOFTEN = isSoftened and 1 or 0,
				SOFTEN_DISTANCE = 350.0,
				SOFTEN_EXPONENT = 8.0,
				DEPTH_CLIP01 = Platform.glSupportClipSpaceControl and 1 or 0,
			},
			forceupdate = true,
		})
		if not shockwaveShader then
			return false
		end

		local quadVBO, vertexCount = InstanceVBOTable.makeRectVBO(-1, -1, 1, 1, 0, 0, 1, 1, "shockwaveQuadVBO")
		shockwaveVBO = InstanceVBOTable.makeInstanceVBOTable({
			{ id = 1, name = "positionAndBirthFrame", size = 4 },
			{ id = 2, name = "normalAndTtl", size = 4 },
			{ id = 3, name = "rotationAndSize", size = 4 },
			{ id = 4, name = "animationAndGrowth", size = 4 },
			{ id = 5, name = "colormapAndVisibility", size = 4 },
		}, 64, "shockwaveVBO")
		if not quadVBO or not shockwaveVBO then
			return false
		end
		shockwaveVBO.numVertices = vertexCount
		shockwaveVBO.vertexVBO = quadVBO
		shockwaveVBO.VAO = shockwaveVBO:makeVAOandAttach(quadVBO, shockwaveVBO.instanceVBO)
		shockwaveVBO.primitiveType = GL.TRIANGLES

		-- Load now instead of stalling the first explosion.
		gl.DeleteList(gl.CreateList(function()
			glTexture(0, SHEET_TEXTURE)
			glTexture(0, false)
		end))
		return true
	end

	function gadget:PlayerChanged()
		myAllyTeamID = spGetLocalAllyTeamID()
		isFullView = select(2, spGetSpectatingState())
		for i = 1, #liveShockwaves do
			updateShockwaveVisibility(liveShockwaves[i])
		end
	end

	function gadget:GameFrame(frame)
		for i = #delayedExplosions, 1, -1 do
			local delayedExplosion = delayedExplosions[i] ---@as table
			if frame >= delayedExplosion.spawnFrame then
				spawnExplosionShockwaves(
					delayedExplosion.shockwaves,
					delayedExplosion.x,
					delayedExplosion.y,
					delayedExplosion.z,
					frame
				)
				delayedExplosions[i] = delayedExplosions[#delayedExplosions]
				delayedExplosions[#delayedExplosions] = nil
			end
		end
		for i = #liveShockwaves, 1, -1 do
			local liveShockwave = liveShockwaves[i] ---@as table
			if frame >= liveShockwave.expireFrame then
				popElementInstance(shockwaveVBO, liveShockwave.instanceID)
				liveShockwaves[i] = liveShockwaves[#liveShockwaves]
				liveShockwaves[#liveShockwaves] = nil
			else
				updateShockwaveVisibility(liveShockwave)
			end
		end
	end

	function gadget:DrawWorldPreUnit()
		if shockwaveVBO.usedElements == 0 then
			return
		end
		glBlending(GL_SRC_ALPHA, GL_ONE)
		glDepthMask(false)
		glDepthTest(not isSoftened)
		glPolygonOffset(-20, -1000)
		glTexture(0, SHEET_TEXTURE)
		if isSoftened then
			glTexture(1, MAP_DEPTH_TEXTURE)
		end
		shockwaveShader:Activate()
		shockwaveVBO:draw()
		shockwaveShader:Deactivate()
		glTexture(0, false)
		glTexture(1, false)
		glPolygonOffset(false)
		glBlending(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA)
		glDepthMask(true)
		glDepthTest(false)
	end

	function gadget:Initialize()
		local definitions = loadEffectDefinitions()
		local shockwaveGroundFlashes = getShockwaveGroundFlashes(definitions)
		local colormapFirstColors, colormapColorCounts = {}, {}
		local shockwavesByCegName = {}
		for cegName, spawners in pairs(shockwaveGroundFlashes) do
			local shockwaves = {}
			for _, spawner in ipairs(spawners) do
				local shockwave = parseShockwave(spawner, colormapFirstColors, colormapColorCounts)
				if shockwave then
					shockwaves[#shockwaves + 1] = shockwave
				else
					Spring.Log(gadget:GetInfo().name, LOG.WARNING, "cannot read the shockwave in CEG " .. cegName)
				end
			end
			shockwavesByCegName[cegName] = shockwaves
		end
		local chainsByCegName = {}
		for weaponDefID, weaponDef in pairs(WeaponDefs) do
			local cegName = getExplosionGeneratorName(weaponDef)
			if shockwavesByCegName[cegName] then
				shockwavesByWeaponDefID[weaponDefID] = shockwavesByCegName[cegName]
			end
			if cegName and chainsByCegName[cegName] == nil then
				local chains = {}
				for _, spawner in ipairs(getShockwaveCegSpawners(definitions[cegName], shockwaveGroundFlashes)) do
					local chain = parseShockwaveChain(spawner, shockwavesByCegName)
					if chain then
						chains[#chains + 1] = chain
					else
						Spring.Log(
							gadget:GetInfo().name,
							LOG.WARNING,
							"cannot read the CExpGenSpawner in CEG " .. cegName
						)
					end
				end
				chainsByCegName[cegName] = chains
			end
			if cegName and #chainsByCegName[cegName] > 0 then
				shockwaveChainsByWeaponDefID[weaponDefID] = chainsByCegName[cegName]
			end
		end
		isVoidGround = gl.GetMapRendering("voidGround")
		isVoidWater = gl.GetMapRendering("voidWater")

		if (next(shockwavesByWeaponDefID) == nil and next(shockwaveChainsByWeaponDefID) == nil) or not initGL4() then
			gadgetHandler:RemoveGadget()
			return
		end
		gadgetHandler:AddSyncAction("shockwave_explosions", spawnShockwaves)
	end

	function gadget:Shutdown()
		gadgetHandler.RemoveSyncAction("shockwave_explosions")
		if shockwaveVBO --[[@as any?]] then
			shockwaveVBO:Delete()
		end
	end
end
