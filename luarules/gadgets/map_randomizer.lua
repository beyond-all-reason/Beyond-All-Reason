--------------------------------------------------------------------------------
-- Map Randomizer
--
-- Applies one seeded composite transform (symmetry, kaleidoscope, tiling, warp...) to every layer of a map:
-- heightmap, metal, type map, grass, features, start boxes and (unsynced) textures.
--
-- Layout (see docs/CONTRACT.md):
--   kernel/   the geometry and scoring library: game agnostic, sandboxed, reached ONLY through kernel/api.lua
--   host/     everything that talks to the engine: options, layers, features, start boxes, the two sides, the GL driver
--   this file the entry point: guard, gadget layer, loads the kernel and the host, hands each side its call-ins
--------------------------------------------------------------------------------

--------------------------------------------------------------------------------
-- Gadget layer
--------------------------------------------------------------------------------

-- Gadgets a map ships to write its metal at load (e.g. Rosetta's map_lua_resource_spots.lua stamps the spots of
-- mapconfig/map_resource_spot_layout.lua with SetMetalAmount, a random map generator...) must run before the transform.
-- Otherwise they stamp the ORIGINAL positions on top of the transformed metal: mexes where the terrain no longer fits.
--
-- Scans the map's gadgets that mention SetMetalAmount and takes the highest "layer = N" they declare.
-- Returns: the gadget layer for this gadget (one above the highest such layer, or -100 if there is none).
local function layerAfterMapMetalGadgets()
	local layer = -100
	for _, path in ipairs(VFS.DirList("luarules/gadgets", "*.lua", VFS.MAP) or {}) do
		if not path:find("mapgen_v2", 1, true) and not path:find("map_randomizer", 1, true) then
			local text = VFS.LoadFile(path, VFS.MAP)
			if text and text:find("SetMetalAmount", 1, true) then
				layer = math.max(layer, (tonumber(text:match("layer%s*=%s*(%-?%d+)")) or 0) + 1)
			end
		end
	end
	return layer
end

-- Standard gadget metadata; only the layer is computed (see layerAfterMapMetalGadgets).
function gadget:GetInfo()
	return {
		name = "Map Randomizer",
		desc = "Seeded composite transform (symmetry, kaleidoscope, tiling, warp...) applied to every layer of any map",
		author = "Doo",
		date = "2026",
		layer = layerAfterMapMetalGadgets(),
		enabled = true,
	}
end

--------------------------------------------------------------------------------
-- Guard, kernel and host
--------------------------------------------------------------------------------

-- A map that ships its own copy of this gadget (map_randomizer.lua, or the older mapgen_v2.lua) keeps priority;
-- the two must not both run.
if
	VFS.FileExists("luarules/gadgets/map_randomizer.lua", VFS.MAP)
	or VFS.FileExists("luarules/gadgets/mapgen_v2.lua", VFS.MAP)
then
	Spring.Echo("[Map Randomizer] map ships its own copy, the portable copy stays off")
	return false
end

-- The kernel is loaded in a sandbox: it has no access to Spring, gl or VFS. Everything in host/ is engine code and
-- loads plainly. The host reaches the kernel only through host.api (kernel/api.lua).
local KERNEL_ROOT = "luarules/gadgets/map_randomizer/kernel/"
local HOST_ROOT = "luarules/gadgets/map_randomizer/host/"

local host = { root = HOST_ROOT }

-- Host files see the same globals this gadget does: a gadget's own environment carries gadgetHandler, GG and gadget,
-- which a plain VFS.Include would not give them.
local hostEnv = setmetatable({ gadget = gadget, gadgetHandler = gadgetHandler, GG = GG }, { __index = _G })

-- Loads one host module (host/<name>.lua), which is a function of the host table.
function host.load(name)
	return VFS.Include(HOST_ROOT .. name .. ".lua", hostEnv)(host)
end

-- The randomizer is OFF unless the lobby option mr_mode says on: then this gadget is not loaded at all (nothing of the
-- kernel is read either), on both sides of the game.
host.readOptions = host.load("options")
if not host.readOptions().enabled then
	return false
end

local Sandbox = VFS.Include(KERNEL_ROOT .. "sandbox.lua")
local kernel = Sandbox.run(KERNEL_ROOT, "init.lua", function(path, env)
	return VFS.Include(path, env)
end)
host.api = kernel.Api

host.common = host.load("common")
if gadgetHandler:IsSyncedCode() then
	VFS.Include(HOST_ROOT .. "synced.lua", hostEnv)(host, gadget)
else
	VFS.Include(HOST_ROOT .. "unsynced.lua", hostEnv)(host, gadget)
end
