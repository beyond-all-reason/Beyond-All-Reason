-- Footprints the tractor beam gadget and unload preview test drop spots with; never spawned or drawn.
if not Spring.GetModOptions().beta_tractorbeam then
	return {}
end

local padFootprints = { [4] = true, [6] = true, [8] = true, [10] = true, [12] = true }
-- UnitDefs is available when the postprocessor adds pads for final, tweaked footprints.
for _, def in pairs(UnitDefs or {}) do
	padFootprints[math.max(1, def.footprintx or 1, def.footprintz or 1)] = true
end

local function padDef(footprint, amphib)
	local rows = {}
	for i = 1, footprint do
		rows[i] = string.rep("o", footprint)
	end
	return {
		buildpic = "ARMFUS.DDS",
		buildtime = 1,
		energycost = 0,
		metalcost = 0,
		health = 1,
		footprintx = footprint,
		footprintz = footprint,
		yardmap = table.concat(rows, " "),
		maxacc = 0,
		maxdec = 0,
		maxslope = 15,
		maxwaterdepth = amphib and 10000 or 12,
		floater = amphib or nil,
		objectname = "dbg_sphere.s3o",
		seismicsignature = 0,
		customparams = {
			subfolder = "other",
		},
	}
end

local defs = {}
for size in pairs(padFootprints) do
	defs["unloadsize" .. size] = padDef(size, false)
	defs["unloadsize" .. size .. "_amphib"] = padDef(size, true)
end
return defs
