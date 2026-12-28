local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local files = {}

local function unpackBytes(bytes)
	local value = 0
	for i = #bytes, 1, -1 do
		value = value * 256 + bytes:byte(i)
	end
	return value
end

local env = SpecEnv.new({
	Spring = { Echo = function() end },
	VFS = {
		LoadFile = function(path)
			return files[path]
		end,
		UnpackU16 = unpackBytes,
		UnpackU32 = unpackBytes,
	},
})
env.VFS.FileExists = function(path)
	return files[path] ~= nil
end
SpecEnv.include(env, "common/wav.lua")

local function u16(value)
	return string.char(value % 256, math.floor(value / 256))
end

local function u32(value)
	return u16(value % 65536) .. u16(math.floor(value / 65536))
end

local function chunk(id, size)
	return id .. u32(size) .. string.rep("\0", size + size % 2)
end

-- PCM, 2 channels, 16 bits, 100 samples per second: 400 bytes per second
local FORMAT_CHUNK = "fmt " .. u32(16) .. u16(1) .. u16(2) .. u32(100) .. u32(400) .. u16(4) .. u16(16)

local function wav(...)
	local body = "WAVE" .. FORMAT_CHUNK .. table.concat({ ... })
	return "RIFF" .. u32(#body) .. body
end

describe("ReadWAV", function()
	it("reads the format and the length of a file with audio only", function()
		files["plain.wav"] = wav(chunk("data", 800))

		assert.are.same({ NumChannels = 2, SampleRate = 100, BitsPerSample = 16, Length = 2 }, env.ReadWAV("plain.wav"))
	end)

	it("does not count a chunk after the audio", function()
		files["after.wav"] = wav(chunk("data", 800), chunk("LIST", 400))

		assert.are.equal(2, env.ReadWAV("after.wav").Length)
	end)

	it("does not count a chunk before the audio, nor its pad byte", function()
		files["before.wav"] = wav(chunk("LIST", 25), chunk("data", 800))

		assert.are.equal(2, env.ReadWAV("before.wav").Length)
	end)

	it("returns nil for a file that is not a RIFF wave", function()
		files["other.wav"] = "OggS" .. string.rep("\0", 60)

		assert.is_nil(env.ReadWAV("other.wav"))
	end)
end)
