-- Registry of the transforms: the explicit, ordered list of files under transforms/.
-- Adding a transform = adding its file here (order matters: it is the order of the GLSL helpers in the shader and of
-- the kinds in the tables below).
--   Registry.list        ordered array of the transform tables
--   Registry.byName      name -> transform (= desc.kind of its descriptors)
--   Registry.byKindId    shader kind code -> transform that owns it (a kind code can be shared, see below)
-- Two transforms may use the same kindId only if the later one declares glslSharedWith = "<name of the first>"
-- (reflect and rotate share kind 1 and one GLSL branch).

local NAMES = { "reflect", "rotate", "nfold", "tile", "wallpaper", "warp", "zoom", "patch", "displace" }

-- kind codes used by core/chain.lua and core/shader_assemble.lua themselves (select is a combinator, not a transform)
local RESERVED_KIND_IDS = { [6] = "select" }

local Registry = { list = {}, byName = {}, byKindId = {} }

for index, name in ipairs(NAMES) do
	local transform = include("transforms/" .. name .. ".lua")
	if type(transform) ~= "table" then
		error("map randomizer registry: transforms/" .. name .. ".lua must return a table")
	end
	if transform.name ~= name then
		error("map randomizer registry: transforms/" .. name .. ".lua declares name '" .. tostring(transform.name) .. "'")
	end
	if Registry.byName[name] then
		error("map randomizer registry: duplicate transform name '" .. name .. "'")
	end
	local kindId = transform.kindId
	if type(kindId) ~= "number" then
		error("map randomizer registry: transform '" .. name .. "' has no numeric kindId")
	end
	if RESERVED_KIND_IDS[kindId] then
		error("map randomizer registry: transform '" .. name .. "' uses the kindId " .. kindId .. " reserved for "
			.. RESERVED_KIND_IDS[kindId])
	end
	local owner = Registry.byKindId[kindId]
	if owner then
		if transform.glslSharedWith ~= owner.name then
			error("map randomizer registry: duplicate kindId " .. kindId .. " in '" .. name .. "' and '" .. owner.name
				.. "' (not declared as shared)")
		end
	else
		if transform.glslSharedWith then
			error("map randomizer registry: transform '" .. name .. "' shares its glsl with '"
				.. tostring(transform.glslSharedWith) .. "' but does not share its kindId")
		end
		Registry.byKindId[kindId] = transform
	end
	if transform.make and not (type(transform.draws) == "number" and transform.draws >= 1 and transform.draws % 1 == 0) then
		error("map randomizer registry: transform '" .. name .. "' has a make but no integer draws (its number of unit draws)")
	end
	Registry.byName[name] = transform
	Registry.list[index] = transform
end

return Registry
