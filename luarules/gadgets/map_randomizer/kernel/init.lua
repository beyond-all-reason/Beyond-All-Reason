-- Kernel entry: the internal API of the map randomizer kernel (loaded through sandbox.lua, see there).
return {
	Prng = include("core/prng.lua"),
	Transform = include("core/chain.lua"),
	Generate = include("core/compose.lua"),
	Recipe = include("core/recipe.lua"),
	Shader = include("core/shader_assemble.lua"),
	Registry = include("core/registry.lua"),
	Resample = include("services/resample.lua"),
	Spots = include("services/spots.lua"),
	Patches = include("services/patches.lua"),
	Relax = include("services/relax.lua"),
	Crease = include("services/crease.lua"),
	Startboxes = include("services/startbox_geometry.lua"),
	State = include("services/state.lua"),
	Scoring = include("scorers/runner.lua"),
	Search = include("core/search.lua"),
	Api = include("api.lua"),
}
