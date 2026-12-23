-- A fake write directory for the file modules, standing in for io, os and VFS.
--
-- The engine's file access is not the host's. io.open only checks that a path is
-- well formed, while os.rename also requires both ends to be inside the write
-- directory, so a write can be allowed where the rename after it is refused.

local Json = VFS.Include("common/luaUtilities/json.lua")

---@return table sandbox
local function newSandbox()
	local sandbox = {
		files = {}, -- path -> contents, the whole directory
		logs = {},

		refuseOpen = nil, -- path io.open will not open
		refuseRename = nil, -- path os.rename will not touch, at either end
		refuseRenameTo = nil, -- path os.rename will not write, though it can move it away
		failWrite = nil, -- path whose writes fail once opened
		failClose = nil, -- path whose close fails
		unreadable = nil, -- path VFS lists but cannot load
	}

	local fakeIo, fakeOs, fakeVfs = {}, {}, {}

	function fakeIo.open(path)
		if sandbox.refuseOpen == path then
			return nil
		end

		-- Opening for writing truncates at once, the same as the real thing.
		sandbox.files[path] = ""

		local handle = {}

		function handle:write(text)
			if sandbox.failWrite == path then
				return nil
			end

			sandbox.files[path] = sandbox.files[path] .. text

			return handle
		end

		function handle:close()
			if sandbox.failClose == path then
				return nil
			end

			return true
		end

		return handle
	end

	function fakeOs.remove(path)
		if sandbox.files[path] == nil then
			return nil
		end

		sandbox.files[path] = nil

		return true
	end

	function fakeOs.rename(from, to)
		if sandbox.refuseRename == from or sandbox.refuseRename == to or sandbox.refuseRenameTo == to then
			return nil
		end

		if sandbox.files[from] == nil then
			return nil
		end

		sandbox.files[to] = sandbox.files[from]
		sandbox.files[from] = nil

		return true
	end

	function fakeVfs.LoadFile(path)
		if sandbox.unreadable == path then
			return nil
		end

		return sandbox.files[path]
	end

	function fakeVfs.FileExists(path)
		return sandbox.files[path] ~= nil
	end

	local env
	env = setmetatable({
		io = fakeIo,
		os = fakeOs,
		VFS = fakeVfs,
		Json = Json,
		Spring = {
			Log = function(_, _, message)
				sandbox.logs[#sandbox.logs + 1] = message
			end,
			Echo = function() end,
		},
	}, { __index = _G })

	function fakeVfs.Include(path)
		local chunk = assert(loadfile(path))
		setfenv(chunk, env)
		return chunk()
	end

	env.require = function(path)
		return fakeVfs.Include(path .. ".lua")
	end

	---Loads a module the way the engine would, into this fake directory.
	---@param path string
	function sandbox:include(path)
		return fakeVfs.Include(path)
	end

	return sandbox
end

return { new = newSandbox, Json = Json }
