-- Lobby / map options (the mr_* mod options), read the same way on both sides of the game.
-- The keys, defaults, ranges and allowed values are NOT written here: they come from host/option_defs.lua, the same
-- file BAR's modoptions.lua uses to show the options in the lobby.

return function(host)
	local floor = math.floor

	-- option_defs.lua is a plain list of modoption entries; index it by key
	local defs = {}
	for _, entry in ipairs(VFS.Include(host.root .. "option_defs.lua")) do
		defs[entry.key] = entry
	end
	host.optionDefs = defs

	-- a map's own option of this name is used as a fallback for the mod option
	local MAP_OPTION_KEYS = { mr_seed = "seed" }

	-- Options come from the game's modoptions (mr_*), falling back to the map's own options, then the default of the
	-- definition. A number is clamped to the definition's min / max, a list value must be one of its items.
	-- Without any option set the transform is ON with a random seed.
	-- Returns: { enabled, seed, layers, band, metalMode, metalMult, geoMult, flatness, textures, normals, scores }
	return function()
		local modOptions = (Spring.GetModOptions and Spring.GetModOptions()) or {}
		local mapOptions = (Spring.GetMapOptions and Spring.GetMapOptions()) or {}

		-- the mod option wins; an unset or empty one falls back to the map option
		local function raw(key)
			local value = modOptions[key]
			if value == nil or value == "" then
				value = mapOptions[MAP_OPTION_KEYS[key] or key]
			end
			return value
		end

		-- the value of an option, checked against its definition
		local function get(key)
			local def = defs[key]
			if not def then
				error("map randomizer: option '" .. tostring(key) .. "' is not defined in host/option_defs.lua", 2)
			end
			local value = raw(key)
			if def.type == "number" then
				value = tonumber(value)
				if value == nil then
					return def.def
				end
				if def.min and value < def.min then
					value = def.min
				end
				if def.max and value > def.max then
					value = def.max
				end
				return value
			end
			for _, item in ipairs(def.items or {}) do
				if item.key == value then
					return value
				end
			end
			return def.def
		end

		return {
			enabled = get("mr_mode") ~= "off",
			seed = floor(get("mr_seed")),
			layers = floor(get("mr_layers")),
			band = get("mr_band"),
			metalMode = get("mr_metal"),
			textures = get("mr_textures") ~= "off",
			normals = get("mr_normals"),
			-- goal multipliers of the metal and geo scores, and a multiplier of the final heights (all 1 = vanilla)
			metalMult = get("mr_metal_mult"),
			geoMult = get("mr_geo_mult"),
			flatness = get("mr_flatness"),
			scores = get("mr_scores") ~= "off",
		}
	end
end
