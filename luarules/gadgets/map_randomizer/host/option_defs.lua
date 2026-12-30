-- The Map Randomizer lobby options: THE one place that defines their keys, defaults, ranges and allowed values.
--
-- Two readers, both through this file:
--   * BAR.sdd/modoptions.lua appends these entries to its `options` table (see modoptions_snippet.lua), so the lobby
--     shows them;
--   * host/options.lua reads the same entries to take each option's default, range and allowed list values.
-- It is plain data (no functions, no engine calls), so it loads in the engine's modoptions parser as well as in the game
-- and in the tests. A new option = one entry here, plus the line in host/options.lua that hands it to the gadget.
--
-- The entries use the modoptions format (see the comment at the top of BAR's modoptions.lua). You can also set an option
-- by hand in a start script's [modoptions] block, e.g. mr_seed=12345; (hidden options are not shown in the lobby, but they
-- are read all the same).
--   mr_mode       on / off switch for the whole transform. OFF by default; while it is off none of the randomizer's
--                 gadgets or widgets load
--   mr_metal_mult goal of the metal scores as a multiple of the vanilla metal; also the total that the normalising metal
--                 modes (spots + normalize, normalize) scale the map's metal to
--   mr_metal      how the metal is carried over (spot stamping and/or resampling, normalised or not)
--   mr_geo_mult   goal of the geo vent score as a multiple of the vanilla vent count (steers the chain choice only)
--   mr_flatness   multiplier of the final heights around height 0 (-2..2: below 1 = flatter, 0 = flat, negative = inverted)
-- Hidden ones:
--   mr_seed       seed of the transform (0 = random each game)
--   mr_layers     total number of transforms including the closing symmetry (0 = random 1-4)
--   mr_band       half-width of the cross-fade around transform seams, in elmos
--   mr_textures   rebuild the map textures on the GPU so they follow the terrain
--   mr_normals    transform (default) / original / none: what happens to the map's detail normal texture
--   mr_scores     print quality scores of the generated map to the infolog (informational only)

return {
	{
		key = "options_map_randomizer",
		name = "Map Randomizer (Beta)",
		desc = "Applies a seeded, always-symmetric transform to the terrain, metal, features and textures of the map",
		type = "section",
		weight = 0,
	},
	{
		key = "mr_mode",
		name = "Map Randomizer",
		desc = "Apply a seeded symmetry/kaleidoscope transform to the terrain, metal, features, type map, grass and "
			.. "textures. Beta. While this is off, the randomizer's gadgets and widgets are not loaded at all.",
		type = "list",
		def = "off",
		section = "options_map_randomizer",
		items = {
			{ key = "off", name = "Off", desc = "Play the map unchanged" },
			{ key = "on", name = "On", desc = "Transform the map" },
		},
	},
	{
		key = "mr_metal_mult",
		name = "Map Randomizer metal goal",
		desc = "A multiple of the vanilla map's metal. The metal scores (spot count, metal total, spots in the start boxes) "
			.. "aim at it, and the normalising metal modes (spots + normalize, normalize) scale the whole map's metal to "
			.. "this multiple of the original total. 1 = like the vanilla map. The other metal modes only use it as a goal "
			.. "for the chain choice.",
		type = "number",
		def = 1,
		min = 0.25,
		max = 3,
		step = 0.05,
		section = "options_map_randomizer",
	},
	{
		key = "mr_metal",
		name = "Map Randomizer metal",
		desc = "Spots: every metal spot keeps its exact shape wherever the transform shows it. "
			.. "Spots + normalize additionally scales all metal so the map keeps its original total (times the metal goal). "
			.. "Normalize / Raw resample the metal grid.",
		type = "list",
		def = "spots_normalize",
		section = "options_map_randomizer",
		items = {
			{
				key = "spots_normalize",
				name = "Spots + normalize",
				desc = "Spots stamped from the source, then scaled so the total metal is the original times the metal goal",
			},
			{
				key = "spots",
				name = "Spots",
				desc = "Spots stamped unchanged (more copies = more metal)",
			},
			{
				key = "normalize",
				name = "Normalize",
				desc = "Resampled grid, original total times the metal goal",
			},
			{
				key = "raw",
				name = "Raw",
				desc = "Resampled grid as is",
			},
		},
	},
	{
		key = "mr_geo_mult",
		name = "Map Randomizer geothermal goal",
		desc = "The geothermal score aims at this multiple of the vanilla number of geo vents shown. 1 = like the "
			.. "vanilla map, 0 = no goal. It only steers which transform chain is picked: no vent is added or removed.",
		type = "number",
		def = 1,
		min = 0,
		max = 3,
		step = 0.05,
		section = "options_map_randomizer",
	},
	{
		key = "mr_flatness",
		name = "Map Randomizer height multiplier",
		desc = "Multiplies the final heights of the generated map around height 0 (the water level stays where it is): "
			.. "below 1 flattens the terrain, above 1 exaggerates it, 0 is dead flat and a negative value turns the "
			.. "relief upside down (hills become basins, water becomes land). Applied after the transform; metal, "
			.. "features and start positions follow the final ground.",
		type = "number",
		def = 1,
		min = -2,
		max = 2,
		step = 0.05,
		section = "options_map_randomizer",
	},
	{
		key = "mr_seed",
		name = "Map Randomizer seed",
		desc = "0 = random seed each game; 1-16000000 = that seed (the engine's numbers are 32-bit floats, larger seeds would be rounded). "
			.. "The seed is printed in the infolog as '[Map Randomizer] seed N: ...'. A seed does not reproduce the chain on its own: "
			.. "the chain also depends on the map data, so keep the recipe line of the infolog to replay a game offline.",
		type = "number",
		def = 0,
		min = 0,
		max = 16000000,
		step = 1,
		section = "options_map_randomizer",
		hidden = true,
	},
	{
		key = "mr_layers",
		name = "Map Randomizer transform steps",
		desc = "Total number of transforms including the closing symmetry; 0 = random 1-4.",
		type = "number",
		def = 0,
		min = 0,
		max = 6,
		step = 1,
		section = "options_map_randomizer",
		hidden = true,
	},
	{
		key = "mr_band",
		name = "Map Randomizer seam blend (elmos)",
		desc = "Half-width of the cross-fade around transform seams.",
		type = "number",
		def = 192,
		min = 0,
		max = 1024,
		step = 16,
		section = "options_map_randomizer",
		hidden = true,
	},
	{
		key = "mr_textures",
		name = "Map Randomizer textures",
		desc = "Rebuild diffuse/minimap/shading textures on the GPU so they follow the terrain. Off = terrain only.",
		type = "list",
		def = "on",
		section = "options_map_randomizer",
		hidden = true,
		items = {
			{ key = "on", name = "On", desc = "Textures follow the transform" },
			{ key = "off", name = "Off", desc = "Keep the original textures" },
		},
	},
	{
		key = "mr_normals",
		name = "Map Randomizer detail normals",
		desc = "What happens to the map's own detail normal texture ($ssmf_normals). Only used when the map has one.",
		type = "list",
		def = "transform",
		section = "options_map_randomizer",
		hidden = true,
		items = {
			{ key = "transform", name = "Transform", desc = "Turn the detail normals with the terrain" },
			{ key = "original", name = "Original", desc = "Leave the map's detail normals as they are" },
			{ key = "none", name = "None", desc = "No detail normals: only the engine's height-derived normals light the terrain" },
		},
	},
	{
		key = "mr_scores",
		name = "Map Randomizer scores",
		desc = "Print quality scores of the generated map to the infolog (costs a few seconds of load time)",
		type = "list",
		def = "off",
		section = "options_map_randomizer",
		hidden = true,
		items = {
			{ key = "on", name = "On", desc = "Compute and print the scores" },
			{ key = "off", name = "Off", desc = "Do not compute or print scores" },
		},
	},
}
