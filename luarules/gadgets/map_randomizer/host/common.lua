-- Shared host constants and helpers (loaded first; every other host module reads them from `host.common`).
-- Host = everything that talks to the engine. The kernel is reached only through `host.api` (kernel/api.lua).

return function(host)
	local Common = {}

	Common.TAG = "[Map Randomizer]"

	-- Prints one log line with the tag.
	function Common.echo(message)
		Spring.Echo(Common.TAG .. " " .. message)
	end

	-- Prints the lines a kernel verb returned.
	function Common.echoLines(lines, prefix)
		for _, line in ipairs(lines) do
			Common.echo((prefix or "") .. line)
		end
	end

	-- Game rules params: how the synced side publishes what it used, so the unsynced side and the widgets can follow.
	Common.PARAM = {
		CFG = "maprand_cfg", -- seed;layers;band;W;H, as one string (the chain itself travels in RECIPE)
		RECIPE = "maprand_recipe", -- the accepted chain as recipe text (kernel/core/recipe.lua); unsynced and widgets parse it
		SIG = "maprand_sig",
		PROBE = "maprand_probe",
		DESC = "maprand_desc",
		BOXES = "maprand_startboxes", -- new start box polygons, applied by the LuaUI widget
		PROTECT = "maprand_protect", -- protected points (metal spots, geo vents) as "x,z,r,blend;..."
		PATCHES = "maprand_patches", -- number of patches synced derived from them, checked by unsynced
		GRASS = "maprand_grass_engine", -- 1 when the engine's own grass map was transformed (the widget then skips)
		ROCK = "maprand_rock", -- coarse nodes the terrain pass reshaped and left steep: drawn as rock (see relax.lua)
		CREASE = "maprand_crease", -- width in elmos of the rounded zone around terrain folds (0 = none), see crease.lua
		FLATNESS = "maprand_flatness", -- the multiplier the final heights got (mr_flatness), the detail normals follow it
		HEIGHTS = "maprand_heights", -- 1 once the heightmap is final (read by the water widget, which reloads the water renderer)
		RETIRED = "maprand_retired", -- per feature: set on an original that was replaced (read by BAR's geo spot widgets)
	}
	Common.MSG_RETIRE = "maprand_retire" -- synced -> unsynced message: a feature to hide until the first frame

	Common.DEFAULT_CREASE_WIDTH = 96 -- used when host/rules.lua has no terrain.creaseWidth

	-- Protected points must stay whole in every copy (see patches.lua): solid radius and blended rim, in elmos.
	-- A mex takes the metal within Game.extractorRadius of its position; one extra metal cell covers the grid rounding
	-- (the resource spot finder pads it the same way). Read at load, not hard-coded, so a game that changes it is followed.
	-- The rim is wide so that the terrain around a redrawn copy can climb to its surroundings on a gentle slope.
	Common.SPOT_BLEND = 96
	Common.GEO_RADIUS, Common.GEO_BLEND = 96, 64

	-- Solid radius of a metal spot. Params: cellSize = metal cell size in elmos.
	function Common.spotRadiusFor(cellSize)
		return (Game.extractorRadius or 90) + cellSize
	end

	return Common
end
