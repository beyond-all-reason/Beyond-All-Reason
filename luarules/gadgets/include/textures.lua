---@param texturePath string
---@return string texturePath
---@return float4 textureCoords
local function getExplosionsAtlasTexture(texturePath)
	local atlasInfo = gl.TextureInfo("$explosions")
	if atlasInfo == nil or atlasInfo.target ~= GL.TEXTURE_2D then
		return texturePath, { 0, 0, 1, 1 }
	end

	local fileName = texturePath:match("([^/]+)%.%w+$")
	local pixels = fileName and gl.GetEngineAtlasTextures("$explosions")[fileName:lower()]
	if not pixels then
		return texturePath, { 0, 0, 1, 1 }
	end

	local atlasWidth, atlasHeight = atlasInfo.xsize, atlasInfo.ysize
	local x1, x2, y1, y2 = pixels[1], pixels[2], pixels[3], pixels[4]
	return "$explosions", { x1 / atlasWidth, y1 / atlasHeight, (x2 - x1 + 1) / atlasWidth, (y2 - y1 + 1) / atlasHeight }
end

return {
	GetExplosionsAtlasTexture = getExplosionsAtlasTexture,
}
