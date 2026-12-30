-- Kernel loader. The kernel (everything under kernel/) is game agnostic: it must never touch the engine.
-- Sandbox.run loads the kernel's files with a whitelisted environment, so a file that tries to use Spring, gl, GL, VFS,
-- os, io, debug, print, require or any other global simply fails at load time with an "attempt to ... nil value".
--
-- Inside the kernel every file gets one extra function, include(relativePath), which loads another kernel file
-- (path relative to the kernel root, e.g. include("common/mathx.lua")) once and returns what it returned.
--
-- This file itself is loaded plainly by the host (it does not touch the engine either):
--   local Sandbox = VFS.Include("luarules/gadgets/map_randomizer/kernel/sandbox.lua")
--   local kernel = Sandbox.run("luarules/gadgets/map_randomizer/kernel/", "init.lua",
--                              function(path, env) return VFS.Include(path, env) end)
-- Tests pass their own loadFn (for example loadfile(path, "t", env) in Lua 5.4).

local Sandbox = {}

-- globals every kernel file may use (the standard library, minus everything that reaches outside)
local SAFE_GLOBALS = {
	"assert", "error", "ipairs", "pairs", "next", "pcall", "select", "setmetatable", "getmetatable",
	"tonumber", "tostring", "type", "unpack", "rawget", "rawset", "rawequal", "math", "string", "table",
}

-- root: kernel directory path ending in "/"; entry: file to load first (relative); loadFn(path, env) -> chunk result.
-- Returns whatever the entry file returns.
function Sandbox.run(root, entry, loadFn)
	local cache = {}
	local loading = {}
	local include

	local function newEnv()
		local env = {}
		for i = 1, #SAFE_GLOBALS do
			local name = SAFE_GLOBALS[i]
			env[name] = _G[name]
		end
		env.unpack = env.unpack or table.unpack
		env.include = include
		return env
	end

	include = function(relativePath)
		local cached = cache[relativePath]
		if cached ~= nil then
			return cached
		end
		if loading[relativePath] then
			error("kernel include cycle at " .. relativePath, 2)
		end
		loading[relativePath] = true
		local result = loadFn(root .. relativePath, newEnv())
		loading[relativePath] = nil
		if result == nil then
			error("kernel file returned nothing: " .. relativePath, 2)
		end
		cache[relativePath] = result
		return result
	end

	return include(entry)
end

return Sandbox
