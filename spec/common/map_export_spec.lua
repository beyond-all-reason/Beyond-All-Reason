local MapExport = require("common/map_export")

-- An in-memory file system: the export only touches files through the adapter.
---@return table fs
local function memoryFs(files)
	local fs = { files = files, dirs = {} }
	function fs.read(path)
		return fs.files[path]
	end
	function fs.write(path, data)
		fs.files[path] = data
		return true
	end
	function fs.exists(path)
		return fs.files[path] ~= nil
	end
	function fs.mkdir(path)
		fs.dirs[path] = true
	end
	return fs
end

---@return table fs
local function project(extra)
	local files = {
		["p/project.lua"] = [[return {
	kind = "bar-map-project",
	format_version = 1,
	name = "Test Map",
	map = {
		size_x = 4, size_z = 4,
		base_color = { 110, 130, 90 },
		extractor_radius = 80,
		height_range = { min = -50, max = 400 },
		skybox = "sky.dds",
	},
	sections = {
		heightmap = { file = "heightmap.png" },
		minimap = { file = "minimap.png" },
		environment = { file = "environment.lua" },
		startpos = { file = "startpos.lua" },
		features = { file = "features.lua" },
		tileset = { file = "tileset.lua" },
		surface = { file = "surface.png", meta = "surface.lua" },
		lights = { file = "lights.lua" },
		decals = { file = "decals.lua" },
		weather = { file = "weather.lua" },
		metal = { file = "metal.lua" },
		units = { file = "units.lua" },
	},
}]],
		["p/heightmap.png"] = "HEIGHT",
		["p/minimap.png"] = "MINI",
		["p/surface.png"] = "SURF",
		["p/surface.lua"] = 'return { biome = "osemo", slot1 = "a" }',
		["p/environment.lua"] = [[return {
	sunDir = { 0.4, 0.5, -0.7 },
	sunIntensity = 0.8,
	groundAmbientColor = { 0.5, 0.5, 0.5 },
	fogColor = { 0.7, 0.7, 0.8, 0 },
	skybox = "Terraform Brush/SkyBoxes/sky.dds",
	splatTexScales = { 0.02, 0.02, 0.02, 0.02 },
	voidWater = true,
	water = { shoreWaves = false, repeatX = 2 },
	waterColors_absorb = { 0.1, 0.2, 0.3 },
	heightFog = { enabled = true, density = 0.2, fowLayer = true },
	blockout = { { def = "ring_1", yaw = 10, scale = 2 } },
}]],
		["p/startpos.lua"] = [[local startPositions = {
  [1] = { x = 900, z = 100, allyTeam = 1, teamSlot = 1 },
  [2] = { x = 100, z = 900, allyTeam = 0, teamSlot = 1 },
}
return startPositions]],
		["p/features.lua"] = [[local setcfg = {
	unitlist = {},
	buildinglist = {},
	objectlist = {
		{ name = "tree_a", x = 10, z = 20, rot = 0 },
		{ name = "rock_b", x = 30, z = 40, rot = 100, pitch = 5, roll = 0, y = -3, scale = 1.5 },
	},
}
return setcfg]],
		["p/tileset.lua"] = 'return { biome = "osemo", knobs = { exposure = 1.5 } }',
		["p/lights.lua"] = 'return { version = 1, mapName = "Editor Flat", lights = { { type = "point", pos = { 1, 2, 3 } } } }',
		["p/decals.lua"] = 'return { { tex = "crater_a", x = 1, z = 2, sx = 64, sz = 64, rot = 0 } }',
		["p/weather.lua"] = 'return { version = 1, spawners = { { x = 1, z = 2, cegs = { "mist" } } } }',
		["p/metal.lua"] = [[return { squareSize = 16, width = 128, height = 128, spots = {
	{ x = 8, z = 8, mx = 0, mz = 0, amount = 5.100 },
	{ x = 24, z = 8, mx = 1, mz = 0, amount = 2.040 },
} }]],
		["p/units.lua"] = "return {}",
		["Terraform Brush/SkyBoxes/sky.dds"] = "SKY",
	}
	for k, v in pairs(extra or {}) do
		files[k] = v
	end
	return memoryFs(files)
end

---@return table report
local function run(fs, opts)
	opts = opts or {}
	opts.project, opts.out, opts.io = "p", "o", fs
	return MapExport.run(opts)
end

local function archiveTable(fs, rel)
	local text = assert(fs.files["o/archive/" .. rel], "not written: " .. rel)
	return assert(MapExport.loadTable(text, rel))
end

describe("map_export", function()
	describe("fmtNumber", function()
		it("writes numbers that read back the same", function()
			for _, v in ipairs({ 0.02, 96.125, 0.015625, 0.000123456789, -1234.5 }) do
				assert.are.equal(v, tonumber(MapExport.fmtNumber(v)))
			end
		end)

		it("keeps short numbers short", function()
			assert.are.equal("0.02", MapExport.fmtNumber(0.02))
			assert.are.equal("96", MapExport.fmtNumber(96))
		end)
	end)

	describe("fileBase", function()
		it("cleans the name and appends the version", function()
			assert.are.equal("test_map_1_2", MapExport.fileBase("Test Map", "1.2"))
			assert.are.equal("1944_1_0", MapExport.fileBase("1944", "1.0"))
			assert.are.equal("c_te_1", MapExport.fileBase("C\195\180te", "1"))
			assert.are.equal("map", MapExport.fileBase("--"))
		end)

		it("gives names without ASCII letters a base of their own", function()
			local first = MapExport.fileBase("\208\154\208\176\209\128\209\130\208\176", "1.0")
			local second = MapExport.fileBase("\208\158\209\129\209\130\209\128\208\190\208\178 2", "1.0")
			assert.are.equal("map_18258_1_0", first)
			assert.are.equal("map_36143_1_0", second)
		end)
	end)

	describe("serialize", function()
		it("round-trips through loadTable with sorted keys", function()
			local value = { b = 1, a = { 1, 2.5, "x" }, ["not ok"] = true, ["end"] = 2, [0] = { z = -3 } }
			local text = MapExport.serialize(value)
			local back = assert(MapExport.loadTable("return " .. text))
			assert.are.same(value, back)
			assert.are.equal(text, MapExport.serialize(back))
			assert.is_truthy(text:find("a = ", 1, true) < text:find("b = ", 1, true))
		end)
	end)

	describe("carryKeys", function()
		local live = "-- header\nreturn {\n\tversion = 1,\n\tfogStart = 0.5,\n}\n"
		it("adds only the keys the file lacks, and the result loads", function()
			local carried = { version = 9, fogStart = 0.1, heightFog = { brightness = 1, color = { 0.4, 0.5 } } }
			local text = MapExport.carryKeys(live, carried)
			local back = assert(MapExport.loadTable(text))
			assert.are.equal(1, back.version)
			assert.are.equal(0.5, back.fogStart)
			assert.are.same(carried.heightFog, back.heightFog)
			assert.is_truthy(text:find("^%-%- header"))
		end)
		it("leaves the file alone when nothing is missing", function()
			assert.are.equal(live, MapExport.carryKeys(live, { version = 2 }))
			assert.are.equal(live, MapExport.carryKeys(live, nil))
		end)
	end)

	describe("loadTable", function()
		it("gives the file no globals", function()
			local t, err = MapExport.loadTable("os.exit(1) return {}")
			assert.is_nil(t)
			assert.is_truthy(err)
		end)

		it("accepts a byte order mark, comments and leading locals", function()
			local t = MapExport.loadTable("\239\187\191-- note\nlocal a = 3\nreturn { a = a }")
			assert.are.same({ a = 3 }, t)
		end)

		it("says what is wrong with a file it cannot use", function()
			assert.are.same({ nil, "no file" }, { MapExport.loadTable(nil) })
			assert.are.same({ nil, "file does not return a table" }, { MapExport.loadTable("") })
			assert.are.same({ nil, "file does not return a table" }, { MapExport.loadTable("return 1") })
			local t, err = MapExport.loadTable("return {", "@lights.lua")
			assert.is_nil(t)
			assert.is_truthy(err and err:find("lights.lua", 1, true))
		end)
	end)

	describe("run", function()
		---@type table
		local fs
		---@type table
		local report
		before_each(function()
			fs = project()
			report = run(fs, { name = "Test Map", version = "1.2" })
		end)

		it("succeeds and names the archive after the map and version", function()
			assert.is_true(report.ok)
			assert.are.equal("Test Map 1.2", report.name)
			assert.are.equal("test_map_1_2", report.fileBase)
			local mapinfo = archiveTable(fs, "mapinfo.lua")
			-- version inside the name: the engine then keeps the name as is (a "CM12" + "1" safe form)
			assert.are.equal("Test Map 1.2", mapinfo.name)
			assert.are.equal("1.2", mapinfo.version)
			assert.are.equal("maps/test_map_1_2.smf", mapinfo.mapfile)
			assert.are.equal(80, mapinfo.extractorradius)
			assert.are.same({ minheight = -50, maxheight = 400 }, mapinfo.smf)
		end)

		it("writes the environment into mapinfo", function()
			local mapinfo = archiveTable(fs, "mapinfo.lua")
			assert.are.same({ 0.4, 0.5, -0.7, 0.8 }, mapinfo.lighting.sundir)
			assert.are.same({ 0.7, 0.7, 0.8, 0 }, mapinfo.atmosphere.fogcolor)
			assert.are.equal("sky.dds", mapinfo.atmosphere.skybox)
			assert.are.equal("SKY", fs.files["o/archive/maps/sky.dds"])
			assert.is_true(mapinfo.voidwater)
			assert.are.same({ 0.1, 0.2, 0.3 }, mapinfo.water.absorb)
			assert.are.equal(2, mapinfo.water.repeatx)
			assert.are.same({ enabled = true, density = 0.2, fowlayer = true }, mapinfo.custom.atmosphere.heightfog)
		end)

		it("orders start positions by ally team, from team 0", function()
			local mapinfo = archiveTable(fs, "mapinfo.lua")
			assert.are.same({ x = 100, z = 900 }, mapinfo.teams[0].startpos)
			assert.are.same({ x = 900, z = 100 }, mapinfo.teams[1].startpos)
		end)

		it("keeps the feature transform fields", function()
			local set = archiveTable(fs, "mapconfig/featureplacer/set.lua")
			assert.are.equal(2, #set.objectlist)
			assert.are.same(
				{ name = "rock_b", x = 30, z = 40, rot = 100, pitch = 5, roll = 0, y = -3, scale = 1.5 },
				set.objectlist[2]
			)
			assert.are.same({ "rock_b", "tree_a" }, report.references.features)
		end)

		it("marks the tileset section as the renderer switch and carries the surface", function()
			local ts = archiveTable(fs, "mapconfig/tileset/tileset.lua")
			assert.are.equal("tileset", ts.renderer)
			assert.are.equal(MapExport.TILESET_FORMAT_VERSION, ts.format_version)
			assert.are.equal(1.5, ts.knobs.exposure)
			assert.are.equal("mapconfig/tileset/surface.png", ts.surface)
			assert.are.equal("SURF", fs.files["o/archive/mapconfig/tileset/surface.png"])
			assert.are.equal("a", ts.surface_slots.slot1)
			assert.is_nil(ts.surface_v4)
			assert.are.same({}, report.missing)
		end)

		it("writes lights, decals, weather and blockout as their own files", function()
			local lights = archiveTable(fs, "mapconfig/lights.lua")
			assert.is_nil(lights.mapName)
			assert.are.equal(1, #lights.lights)
			assert.are.equal("crater_a", archiveTable(fs, "mapconfig/decals.lua")[1].tex)
			assert.are.same({ "mist" }, archiveTable(fs, "mapconfig/weather.lua").spawners[1].cegs)
			assert.are.same(
				{ { def = "ring_1", yaw = 10, scale = 2 } },
				archiveTable(fs, "mapconfig/blockout.lua").layers
			)
			assert.are.same({ "mist" }, report.references.CEGs)
		end)

		it("hands height, minimap and metal to the binary step", function()
			assert.are.equal("HEIGHT", fs.files["o/compile/heightmap.png"])
			assert.are.equal("MINI", fs.files["o/compile/minimap.png"])
			local json = fs.files["o/compile/compile.json"]
			-- a session with maxMetal 0.02: the amounts are 255 and 102 steps of it
			assert.is_truthy(json:find('"max_metal": 0.02', 1, true))
			assert.is_truthy(json:find("[0, 0, 255]", 1, true))
			assert.is_truthy(json:find("[1, 0, 102]", 1, true))
			assert.are.equal(0.02, archiveTable(fs, "mapinfo.lua").maxmetal)
		end)

		it("leaves units and the binary inputs out of the archive", function()
			assert.is_truthy(report.sections.units:find("mission", 1, true))
			for _, rel in ipairs(report.written) do
				assert.is_falsy(rel:find("heightmap", 1, true))
			end
		end)

		it("is byte-identical on a second run", function()
			local again = project()
			run(again, { name = "Test Map", version = "1.2" })
			for path, data in pairs(fs.files) do
				if path:sub(1, 2) == "o/" then
					assert.are.equal(data, again.files[path], path)
				end
			end
		end)
	end)

	it("fails without a manifest", function()
		local report = run(memoryFs({}))
		assert.is_false(report.ok)
		assert.is_truthy(report.errors[1]:find("project.lua", 1, true))
	end)

	-- adds manifest sections beside the fixture's own
	local function withSections(sections, files)
		local fs = project(files)
		fs.files["p/project.lua"] = fs.files["p/project.lua"]:gsub("sections = {", "sections = {" .. sections, 1)
		return fs
	end

	it("writes the same files for folders with a trailing slash", function()
		local files = { ["p/tileset.lua"] = 'return { ramp = "dusk.png" }', ["lib/Ramps/dusk.png"] = "RAMP" }
		local plain, slashed = project(files), project(files)
		run(plain, { assetDirs = { "lib/Ramps" } })
		local report = MapExport.run({ project = "p/", out = "o/", assetDirs = { "lib/Ramps/" }, io = slashed })
		assert.is_true(report.ok)
		for _, path in ipairs(report.files) do
			assert.is_nil(path:find("//", 1, true))
		end
		assert.are.same(plain.files, slashed.files)
	end)

	it("names the water plane color only while the plane is on", function()
		local function planeColor(water)
			local environment = "return { waterColors_planeColor = { 0.1, 0.2, 0.3 }, water = {%s} }"
			local fs = project({ ["p/environment.lua"] = environment:format(water) })
			run(fs)
			return archiveTable(fs, "mapinfo.lua").water.planecolor
		end
		assert.is_nil(planeColor("hasWaterPlane = false"))
		assert.are.same({ 0.1, 0.2, 0.3 }, planeColor("hasWaterPlane = true"))
		assert.are.same({ 0.1, 0.2, 0.3 }, planeColor(""))
	end)

	describe("broken project files", function()
		local GRASS = '\n\t\tgrass = { file = "grass.tga", config = "grass_config.lua" },'
		local BOXES = '\n\t\tstartboxes = { file = "startboxes.lua" },'
		local withGrass = { ["p/grass.tga"] = "GRASS", ["p/grass_config.lua"] = "return {}" }

		local function failsNaming(section, fs)
			local report = run(fs)
			assert.is_false(report.ok)
			assert.are.equal(1, #report.errors)
			assert.are.equal(1, (report.errors[1]:find(section .. ": ", 1, true)))
			return report
		end

		it("fails on an unreadable environment, startpos or startboxes file", function()
			local report = failsNaming("environment", project({ ["p/environment.lua"] = "return {" }))
			assert.are.same({}, report.notes)
			failsNaming("startpos", project({ ["p/startpos.lua"] = "return {" }))
			failsNaming("startboxes", withSections(BOXES, { ["p/startboxes.lua"] = "return {" }))
		end)

		it("fails when a listed file is absent", function()
			local fs = project()
			fs.files["p/environment.lua"] = nil
			failsNaming("environment", fs)
		end)

		it("keeps the note for a project without an environment", function()
			local fs = project()
			fs.files["p/project.lua"] = fs.files["p/project.lua"]:gsub("environment = {[^}]*},", "")
			local report = run(fs)
			assert.is_true(report.ok)
			assert.is_truthy(report.notes[1]:find("no environment section", 1, true))
		end)

		it("fails on an unreadable surface or grass companion file", function()
			failsNaming("surface", project({ ["p/surface.lua"] = "return {" }))
			local fs = withSections(GRASS, withGrass)
			fs.files["p/grass_config.lua"] = "return {"
			failsNaming("grass", fs)
		end)

		it("lists an absent surface or grass companion file as missing", function()
			local fs = withSections(GRASS, withGrass)
			fs.files["p/surface.lua"], fs.files["p/grass_config.lua"] = nil, nil
			local report = run(fs)
			assert.is_true(report.ok)
			assert.are.same({ "project file surface.lua", "project file grass_config.lua" }, report.missing)
		end)
	end)

	it("carries grass, start boxes, edge extension, diffuse squares and the v4 surface", function()
		local fs = withSections(
			[[

		grass = { file = "grass.tga", config = "grass_config.lua", patch_resolution = 32 },
		startboxes = { file = "startboxes.lua" },
		edge_extension = { file = "edge_extension.lua" },
		diffuse = { square_size = 1024 },]],
			{
				["p/grass.tga"] = "GRASS",
				["p/grass_config.lua"] = 'return { custom = { grassConfig = { grassBladeColorTex = "blades.tga" } } }',
				["p/startboxes.lua"] = "return { { allyTeam = 0 } }",
				["p/edge_extension.lua"] = "return { mirror = true }",
				["p/diffuse/sq_1_0.png"] = "SQUARE",
				["p/surface_v4.png"] = "SURF4",
			}
		)
		local report = run(fs)
		assert.is_true(report.ok)
		assert.are.same({
			grassbladecolortex = "blades.tga",
			grassdisttga = "mapconfig/grass_dist.tga",
			patchresolution = 32,
		}, archiveTable(fs, "mapinfo.lua").custom.grassconfig)
		assert.are.equal("GRASS", fs.files["o/archive/mapconfig/grass_dist.tga"])
		assert.are.same({ { allyTeam = 0 } }, archiveTable(fs, "mapconfig/map_startboxes.lua"))
		assert.are.same({ mirror = true }, archiveTable(fs, "mapconfig/edge_extension.lua"))
		assert.are.equal("SQUARE", fs.files["o/compile/diffuse/sq_1_0.png"])
		assert.is_truthy(report.sections.diffuse:find("1 squares", 1, true))
		assert.are.equal("SURF4", fs.files["o/archive/mapconfig/tileset/surface_v4.png"])
		assert.are.equal(
			"mapconfig/tileset/surface_v4.png",
			archiveTable(fs, "mapconfig/tileset/tileset.lua").surface_v4
		)
	end)

	it("ships the ramp image from the ramp library, or reports it missing", function()
		local tileset = 'return { biome = "osemo", ramp = "dusk.png" }'
		local fs = project({ ["p/tileset.lua"] = tileset, ["lib/Ramps/dusk.png"] = "RAMP" })
		run(fs, { assetDirs = { "lib/Ramps" } })
		local ts = archiveTable(fs, "mapconfig/tileset/tileset.lua")
		assert.are.equal("mapconfig/tileset/ramps/dusk.png", ts.ramp)
		assert.are.equal("RAMP", fs.files["o/archive/mapconfig/tileset/ramps/dusk.png"])

		fs = project({ ["p/tileset.lua"] = tileset })
		local report = run(fs)
		assert.are.equal("dusk.png", archiveTable(fs, "mapconfig/tileset/tileset.lua").ramp)
		assert.is_truthy(report.missing[1]:find("ramp image dusk.png", 1, true))
	end)

	it("ships DNTS textures only for the legacy renderer, a flat detail for the tileset", function()
		local function withDnts(tileset)
			local fs = project({
				["p/assets/dnts/rock.dds"] = "ROCK",
				["p/assets/dnts/noise.png"] = "NOISE",
				["p/splat.png"] = "SPLAT",
			})
			local manifest = fs.files["p/project.lua"]
				:gsub(
					'skybox = "sky.dds",',
					'skybox = "sky.dds",\n\t\tdnts = { textures = { "rock.dds" }, detail = "noise.png" },'
				)
				:gsub("sections = {", 'sections = {\n\t\tsplat = { file = "splat.png" },')
			if not tileset then
				manifest = manifest:gsub('tileset = { file = "tileset.lua" },', "")
			end
			fs.files["p/project.lua"] = manifest
			run(fs)
			return fs, archiveTable(fs, "mapinfo.lua")
		end

		local fs, mapinfo = withDnts(false)
		assert.are.equal("rock.dds", mapinfo.resources.splatdetailnormaltex1)
		assert.are.equal("ROCK", fs.files["o/archive/maps/rock.dds"])

		fs, mapinfo = withDnts(true)
		assert.is_nil(mapinfo.resources.splatdetailnormaltex1)
		assert.is_nil(fs.files["o/archive/maps/rock.dds"])
		-- the engine loads the distribution only with a detail named, and the tileset shader samples it
		-- the binary step encodes the splat to DXT5
		assert.is_truthy(mapinfo.resources.splatdistrtex:find("_splat%.dds$"))
		assert.are.equal("SPLAT", fs.files["o/compile/splat.png"])
		assert.is_truthy(fs.files["o/compile/compile.json"]:find('"dds"', 1, true))
		assert.are.equal("tileset_flat_detail.png", mapinfo.resources.splatdetailtex)
		assert.are.equal("\137PNG", fs.files["o/archive/maps/tileset_flat_detail.png"]:sub(1, 4))
	end)

	it("reports a skybox it cannot find", function()
		local fs = project({ ["Terraform Brush/SkyBoxes/sky.dds"] = false })
		fs.files["Terraform Brush/SkyBoxes/sky.dds"] = nil
		local report = run(fs)
		assert.is_true(report.ok)
		assert.is_truthy(report.missing[1]:find("skybox", 1, true))
	end)
end)
