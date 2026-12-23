local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Fog Diagonal Lines GL4",
		desc = "Sharp screen-space diagonal lines over fog-of-war areas",
		author = "ix",
		date = "2026.04.29",
		license = "GPL V2",
		layer = 0,
		enabled = true,
	}
end

local spEcho = Spring.Echo
local spGetMapDrawMode = Spring.GetMapDrawMode

local LuaShader = gl.LuaShader
local InstanceVBOTable = gl.InstanceVBOTable

-- Tunables
local strength = 0.25 -- 0 = lines off, 1 = full opacity
local lineFreq = 35.94 -- elmos per line cycle (world-space; lines anchor to ground and grow with zoom). Now a true spacing since the shader uses a normalised line direction; was visually ~29.7 before two +10% spacing bumps.
local lineWidth = 0.38 -- 0..1 fraction of cycle that is line; lower = thinner lines + bigger gaps
local lineSharpness = 0.3725 -- smoothstep half-width at the edge (smaller = sharper, auto-widened when zoomed out). 0.3725 == blur slider 0.43 (see sharpnessMin/Max below)
local scrollSpeed = 0.0067 -- cycles per second

-- Subtle animated noise that locally fades the lines for a dynamic feel.
local noiseScale = 512.0 -- elmos per noise cell; larger = bigger, softer blotches
local noiseAmount = 0.46 -- 0 = off, 1 = noise can fully fade lines out
local noiseSpeed = 0.010 -- how fast the noise field drifts

-- Range that the 0..1 "blurriness" settings slider maps lineSharpness onto.
-- The default 0.19 above sits a little below the middle of this range.
local sharpnessMin = 0.05 -- slider at 0 = crisp lines
local sharpnessMax = 0.80 -- slider at 1 = strongly blurred

-- Smoothing tunables (temporal blend toward live engine coverage)
local accumUpdateRate = 2 -- update accumulator every N gameframes
local accumBlendAlpha = 0.18 -- per-update fraction of new coverage; lower = smoother but laggier
local accumFastBlendCount = 6 -- how many fast updates to do on ally team change

local lineColor = { 0.0, 0.0, 0.0 } -- black

local diagShader = nil
local accumShader = nil
local coverageTex = nil
local accumTexX, accumTexY = 0, 0
local pendingUpdates = 0
local accumulating = false -- coverage is only kept up to date while the lines are drawn
local coverageStale = true -- replace the coverage instead of blending into it
local fullScreenQuadVAO = nil

local mapMipScale = 64 -- approx LOS-mip cell size in elmos (8 * 2^losMipLevel with losMipLevel=3)

local diagShaderSourceCache = {
	vssrcpath = "LuaUI/Shaders/fog_diaglines.vert.glsl",
	fssrcpath = "LuaUI/Shaders/fog_diaglines.frag.glsl",
	uniformInt = {
		mapDepths = 0,
		coverageTex = 1,
	},
	uniformFloat = {
		lineColor = { 0, 0, 0, 0.7 },
		lineFreq = lineFreq,
		lineWidth = lineWidth,
		lineSharpness = lineSharpness,
		scrollSpeed = scrollSpeed,
		noiseScale = noiseScale,
		noiseAmount = noiseAmount,
		noiseSpeed = noiseSpeed,
	},
	shaderName = "Fog Diagonal Lines GL4",
	shaderConfig = {},
}

local accumShaderSourceCache = {
	vssrcpath = "LuaUI/Shaders/fog_diaglines_accum.vert.glsl",
	fssrcpath = "LuaUI/Shaders/fog_diaglines_accum.frag.glsl",
	uniformInt = {
		losTex = 0,
		radarTex = 1,
	},
	uniformFloat = {
		blendAlpha = accumBlendAlpha,
	},
	shaderName = "Fog Diagonal Lines Accumulator GL4",
	shaderConfig = {},
}

local function setAccumulating(enable)
	if enable == accumulating then
		return
	end
	accumulating = enable
	if enable then
		coverageStale = true
		widgetHandler:UpdateCallIn("GameFrame")
		widgetHandler:UpdateCallIn("DrawGenesis")
	else
		widgetHandler:RemoveCallIn("GameFrame")
		widgetHandler:RemoveCallIn("DrawGenesis")
	end
end

local function updateAccumulator(count, blendAlpha)
	if not accumShader or not coverageTex then
		return
	end
	gl.DepthMask(false)
	gl.Culling(false)
	gl.DepthTest(false)
	gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
	accumShader:Activate()
	accumShader:SetUniformFloat("blendAlpha", blendAlpha)
	for i = 1, count do
		gl.RenderToTexture(coverageTex, function()
			gl.Texture(0, "$info:los")
			gl.Texture(1, "$info:radar")
			fullScreenQuadVAO:DrawArrays(GL.TRIANGLES)
			gl.Texture(0, false)
			gl.Texture(1, false)
		end)
	end
	accumShader:Deactivate()
end

function widget:Initialize()
	if not gl.CreateShader then
		widgetHandler:RemoveWidget()
		return
	end

	diagShader = LuaShader.CheckShaderUpdates(diagShaderSourceCache) -- this compiles it, nil on failure
	if not diagShader then
		spEcho("Fog Diagonal Lines GL4: failed to compile/initialize main shader")
		widgetHandler:RemoveWidget()
		return
	end

	accumShader = LuaShader.CheckShaderUpdates(accumShaderSourceCache)
	if not accumShader then
		spEcho("Fog Diagonal Lines GL4: failed to compile/initialize accumulator shader")
		widgetHandler:RemoveWidget()
		return
	end

	-- Accumulator runs at the LOS info-texture resolution. Match the engine's
	-- $info:los dimensions so each accumulator texel covers exactly one
	-- LOS-mip cell.
	local losTexInfo = gl.TextureInfo("$info:los")
	accumTexX = losTexInfo and losTexInfo.xsize or math.floor(Game.mapSizeX / mapMipScale)
	accumTexY = losTexInfo and losTexInfo.ysize or math.floor(Game.mapSizeZ / mapMipScale)

	coverageTex = gl.CreateTexture(accumTexX, accumTexY, {
		format = GL.RGBA8,
		fbo = true,
		min_filter = GL.LINEAR,
		mag_filter = GL.LINEAR,
		wrap_s = GL.CLAMP_TO_EDGE,
		wrap_t = GL.CLAMP_TO_EDGE,
	})
	if not coverageTex then
		spEcho("Fog Diagonal Lines GL4: failed to create coverage accumulator texture")
		widgetHandler:RemoveWidget()
		return
	end

	fullScreenQuadVAO = InstanceVBOTable.fillVAOSlots(InstanceVBOTable.MakeTexRectVAO())

	-- DrawWorldPreUnit brings these back once the lines are visible
	widgetHandler:RemoveCallIn("GameFrame")
	widgetHandler:RemoveCallIn("DrawGenesis")
	if strength <= 0.001 then
		widgetHandler:RemoveCallIn("DrawWorldPreUnit")
	end

	WG.fogdiaglines = {
		getStrength = function()
			return strength
		end,
		setStrength = function(value)
			strength = math.max(0, math.min(1, value or 0))
			if strength > 0.001 then
				widgetHandler:UpdateCallIn("DrawWorldPreUnit")
			else
				setAccumulating(false)
				widgetHandler:RemoveCallIn("DrawWorldPreUnit")
			end
		end,
		-- Blurriness slider: 0 = sharp edges, 1 = strongly blurred. Maps linearly
		-- onto lineSharpness (the smoothstep half-width at each line edge).
		getBlurriness = function()
			local range = sharpnessMax - sharpnessMin
			if range <= 0 then
				return 0
			end -- guard against a degenerate (min == max) range
			return (lineSharpness - sharpnessMin) / range
		end,
		setBlurriness = function(value)
			local t = math.max(0, math.min(1, value or 0))
			lineSharpness = sharpnessMin + t * (sharpnessMax - sharpnessMin)
		end,
	}
end

function widget:Shutdown()
	WG.fogdiaglines = nil
	if coverageTex then
		gl.DeleteTexture(coverageTex)
	end
	coverageTex = nil
	if type(diagShader) == "table" then
		diagShader:Finalize()
		diagShader = nil
	end
	if type(accumShader) == "table" then
		accumShader:Finalize()
		accumShader = nil
	end
	fullScreenQuadVAO = nil
end

function widget:PlayerChanged()
	-- New ally team or vision share change → catch up quickly.
	pendingUpdates = math.max(pendingUpdates, accumFastBlendCount)
end

function widget:GameFrame(n)
	if (n % accumUpdateRate) == 0 then
		pendingUpdates = math.max(pendingUpdates, 1)
	end
end

function widget:DrawGenesis()
	if not coverageTex or not accumShader or not fullScreenQuadVAO then
		return
	end
	if coverageStale then
		updateAccumulator(1, 1)
		coverageStale = false
		pendingUpdates = 0
	elseif pendingUpdates > 0 then
		updateAccumulator(pendingUpdates, accumBlendAlpha)
		pendingUpdates = 0
	end
end

function widget:DrawWorldPreUnit()
	if not diagShader or not fullScreenQuadVAO or not coverageTex then
		return
	end
	local visible = strength > 0.001 and spGetMapDrawMode() == "los"
	setAccumulating(visible)
	if not visible or coverageStale then -- the coverage is refreshed in the next DrawGenesis
		return
	end

	gl.Texture(0, "$map_gbuffer_zvaltex")
	gl.Texture(1, coverageTex)

	gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
	gl.Culling(false)
	gl.DepthTest(false)
	gl.DepthMask(false)

	diagShader:Activate()
	diagShader:SetUniformFloat("lineColor", lineColor[1], lineColor[2], lineColor[3], strength)
	diagShader:SetUniformFloat("lineFreq", lineFreq)
	diagShader:SetUniformFloat("lineWidth", lineWidth)
	diagShader:SetUniformFloat("lineSharpness", lineSharpness)
	diagShader:SetUniformFloat("scrollSpeed", scrollSpeed)
	diagShader:SetUniformFloat("noiseScale", noiseScale)
	diagShader:SetUniformFloat("noiseAmount", noiseAmount)
	diagShader:SetUniformFloat("noiseSpeed", noiseSpeed)
	fullScreenQuadVAO:DrawArrays(GL.TRIANGLES)
	diagShader:Deactivate()

	gl.DepthTest(true)
	for i = 0, 1 do
		gl.Texture(i, false)
	end
end

function widget:GetConfigData()
	return { strength = strength, blurriness = WG.fogdiaglines and WG.fogdiaglines.getBlurriness() or nil }
end

function widget:SetConfigData(data)
	if data.strength ~= nil then
		strength = data.strength
	end
	-- blurriness is the 0..1 slider value; map it back onto lineSharpness.
	if data.blurriness ~= nil then
		local t = math.max(0, math.min(1, data.blurriness))
		lineSharpness = sharpnessMin + t * (sharpnessMax - sharpnessMin)
	end
end
