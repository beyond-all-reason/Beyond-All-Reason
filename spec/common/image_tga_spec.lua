local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local file

local env = SpecEnv.new({
	Spring = { Echo = function() end },
	VFS = {
		LoadFile = function()
			return file
		end,
		UnpackU8 = function(bytes, position)
			return bytes:byte(position)
		end,
		UnpackU16 = function(bytes, position)
			local low, high = bytes:byte(position, position + 1)
			return low and high and low + high * 256
		end,
	},
})
local tga = SpecEnv.include(env, "common/springUtilities/image_tga.lua")

--- The header of a 2x2 image with 8 bits per pixel, and its image ID field.
local function header(imageId)
	return string.char(#imageId, 0, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2, 0, 2, 0, 8, 0) .. imageId
end

describe("LoadTGA", function()
	it("loads the rows of an 8 bit image", function()
		file = header("") .. string.char(1, 2, 3, 4)

		local texture = tga.LoadTGA("image.tga")
		assert.are.equal(1, texture.channels)
		assert.are.same({ 1, 2 }, texture[1])
		assert.are.same({ 3, 4 }, texture[2])
	end)

	it("skips the image ID field", function()
		file = header("grass") .. string.char(1, 2, 3, 4)

		local texture = tga.LoadTGA("image.tga")
		assert.are.same({ 1, 2 }, texture[1])
		assert.are.same({ 3, 4 }, texture[2])
	end)

	it("reports a file that ends inside the header", function()
		file = header(""):sub(1, 10)

		local texture, err = tga.LoadTGA("image.tga")
		assert.is_nil(texture)
		assert.are.equal("Error loading header data.", err)
	end)

	it("reports missing pixel data", function()
		file = header("") .. string.char(1, 2, 3)

		local texture, err = tga.LoadTGA("image.tga")
		assert.is_nil(texture)
		assert.are.equal("Error loading file, size mismatch", err)
	end)
end)
