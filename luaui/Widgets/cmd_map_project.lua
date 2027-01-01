function widget:GetInfo()
	return {
		name = "Map Project",
		desc = "Save and load map projects: one git-friendly folder bundling heightmap, splat, metal, features, decals, lights, environment, weather, grass, start positions and (optionally) the unit loadout",
		author = "PtaQ",
		date = "2026",
		license = "GNU GPL, v2 or later",
		layer = 1000000,
		enabled = false,
	}
end

-- Save and load of map projects. One project = one folder MapProjects/<slug>/
-- with a versioned manifest (project.lua, written last as the commit marker) plus
-- per-section files in the tools' own formats. Serialization is deterministic:
-- git is the history, so re-saving unchanged state changes only `modified`.
--
-- SAVE is a state machine pumped from widget:DrawScreenPost (the env snapshot
-- needs a draw context): heightmap sampling is chunked over ticks, and painter
-- files (splat, surface, diffuse) are requested from their widgets and polled.
--
-- LOAD restarts the engine into a blank map of the recorded size (the UI writes
-- a pointer file), then replays every section in phase order. The pointer keeps
-- a phase journal and is deleted only when the load ends, so a /luaui reload
-- mid-load resumes (every phase is an idempotent replay). The pointer is consumed
-- only when the session matches it (blank-map name, size, map damage, local
-- singleplayer); otherwise it is deleted with an explanation.

-- Engine globals as chunk locals: the CI analyzer counts every bare engine
-- global as an undefined-global finding (same table objects, no behaviour change).
local Spring = Spring
local VFS = VFS
local Echo = Spring.Echo

local PROJECTS_DIR = "MapProjects/"
-- FILE > EXPORT MAP output: Terraform Brush/Exports/<map file base>/ (archive/, compile/, report)
local EXPORTS_DIR = "Terraform Brush/Exports/"
local FORMAT_VERSION = 1
local ELMOS_PER_UNIT = 512
local POINTER_PATH = "Terraform Brush/pending_project.lua"
local ACK_PARAM = "tfb_import_done" -- rules param set by the terraform gadget after $terraform_import_end$

-- Chunk budgets per draw tick (keep the UI responsive during save)
local HEIGHT_ROWS_PER_TICK = 32
local METAL_ROWS_PER_TICK = 128
local SPLAT_TIMEOUT_TICKS = 300

-- Load driver pacing (all in draw-frame ticks unless noted)
local CHEAT_RESEND_TICKS = 150 -- min gap between /cheat sends ("cheat" toggles: never double-send)
local CHEAT_MAX_SENDS = 8 -- then abort loudly
local DNTS_WAIT_TICKS = 300 -- wait for splat normals to appear before splat load
local SPLAT_LOAD_TIMEOUT = 600
local IMPORT_START_TICKS = 300 -- import never went in-flight => decode failed
local ACK_TIMEOUT_FRAMES = 120 -- GAME frames after stream end without sim ack => failed
local DIFFUSE_TIMEOUT_TICKS = 3600 -- full-map diffuse capture/load is many chunked GL ticks
local UNITS_TIMEOUT_TICKS = 300 -- synced units export round-trip
local UNITS_ACK_PARAM = "mpu_ack" -- rules param set by the units gadget after a replace

---@type table?
local heightmapPNG = nil -- lazy require of the shared 16-bit PNG codec
-- Shared with the DIMENSIONS tools: it defines when a world pattern frame is identity.
local MapTransform = VFS.Include("luaui/Include/map_transform.lua")
-- Project -> map archive files; the same module runs without the game in tools/map_export.
local MapExport = VFS.Include("common/map_export.lua")

-- Built by startSave / maybeStartLoad; steps run only while their job exists.
-- Typed as tables so the analyzer does not read the steps' field access as nil.
---@class MapProjectSaveReceipt
---@field slug string
---@field done boolean
---@field ok boolean?
---@field uploadReady boolean?
---@field kept string[]? sections not captured, still there as last saved
---@field missed string[]? sections that failed with nothing saved to fall back on
---@field replaced string[]? sections whose older files were copied to MapProjects/_replaced
---@field left string[]? sections saved without what the old project has of them

---@class MapProjectDntsRecord
---@field textures table<integer, string>
---@field scales table
---@field mults table
---@field diffuse_alpha number?
---@field set string?
---@field detail string?

---@class MapProjectSaveJob
---@field slug string
---@field result MapProjectSaveReceipt
---@field dir string
---@field step integer
---@field cursor table per-step chunk state, reset between steps
---@field sections table[]
---@field skipped table[]
---@field warnings string[]
---@field saveUnits boolean
---@field autosave boolean
---@field internal boolean
---@field uploadBlocked boolean?
---@field prev table? the manifest of the previous save, if any
---@field mapOptions table<string, any>
---@field heightRange { min: number, max: number }?
---@field source { dir: string, own: boolean, loaded: boolean, manifest: table, sections: table }? this session's project as it is on disk
---@field asidePath string start of the names in _replaced
---@field aside table<string, { name: string, copy: string }> by path: files copied there before being written over
---@field empty table<string, boolean> sections known to be empty
---@field kept string[] sections left as last saved
---@field replaced string[] sections whose older files are in _replaced
---@field left string[] sections whose saved version stays behind in the source's folder
---@field diffuse table?
---@field diffuseOnDiskUnloaded boolean?
---@field diffuseStateEmpty boolean?
---@field unitsCount integer?
---@field grassPatchResolution number?
---@field dnts MapProjectDntsRecord?
---@field assetDecals table?
---@field failed string?
---@field minimapSize { w: integer, h: integer }?

---@class MapProjectLoadJob
---@field slug string
---@field dir string
---@field sizeX number
---@field sizeZ number
---@field transform table?
---@field manifest table
---@field phase integer
---@field cursor table per-phase state, reset between phases
---@field loaded table
---@field skipped table
---@field byteWarned table
---@field missingWarned table
---@field autosaveOf string?
---@field transformOf string?
---@field cheatTicks integer?
---@field cheatSends integer?
---@field cheatLastSend integer?

--- `|any`: nil while idle, but the steps only run while their job exists.
---@type MapProjectSaveJob|any
local job = nil -- active save job, nil when idle
---@type MapProjectLoadJob|any
local loadJob = nil -- active load job, nil when idle (never both at once)
---@type { batches: string[], done: boolean, denied: string? }?
local unitsRx = nil -- receive buffer for the synced units export (stepUnits)
---@type table?
local mapLibrary = nil -- unsynced companion queue; Git runs outside the engine

-- The project this session IS: set when a load starts (the session exists to
-- replay that project) and when a save completes. FILE > Save targets it.
---@type string?
local currentSlug = nil

-- Outcome of the most recent save ({ok, slug}) for the UI's "SAVED: <name>"
-- readout, read once saveProgress() stops reporting a running save.
---@type MapProjectSaveReceipt?
local lastSaveInfo = nil
-- Edits reported through WG.MapProject.markDirty since the last save or load.
-- Ignored for a few seconds after either, while the engine's own heightmap
-- updates trickle in.
local dirtyCount = 0
local dirtyGraceUntil = 0.0
-- The folder this session's work was loaded from (a project, a snapshot, a transform's
-- staging copy) or last saved to.
---@type string?
local sourceSlug = nil
-- Sections whose state lives in one tool's Lua: gone with a /luaui reload, or when the
-- tool is switched off and on. The others are engine state or kept by their widget.
local TOOL_OF = {
	splat = "SplatPainter",
	surface = "SurfacePainter",
	tileset = "TilesetTerrain",
	diffuse = "DiffusePainter",
	lights = "LightPlacer",
	startpos = "StartPosTool",
	startboxes = "StartPosTool",
	weather = "WeatherBrush",
	edge_extension = "mapedgeextension",
	grass = "grassgl4",
}
-- Per section, the tool (its WG table) that loaded or saved the source's file, or true for
-- a section without one. Only such a tool being empty means the section is.
---@type table<string, any>
local seen = setmetatable({}, { __mode = "v" })
-- Per markDirty source, the tool that reported the edit.
---@type table<string, any>
local edited = setmetatable({}, { __mode = "v" })
-- A reload before the game had an ID can lose the open project: then a save deletes nothing.
local projectLost = false
-- What the last load could not put on this canvas, carried to every save of the
-- session so open + save never drops data. features: placements whose FeatureDef
-- this session lacks (a captured map's own trees on a blank canvas). metal: the
-- project's amounts by cell (mz * width + mx), which the canvas may clamp at
-- maxMetal * 255 and truncate to maxMetal steps; a cell still within one step of
-- its clamped source is saved as the source. env: the loaded environment.lua, whose keys
-- this build does not write are saved back as they came. /luaui reload reads it back from disk.
---@type { features: table[]?, metal: table<integer, number>?, metalW: integer?, env: table? }
local loadCarry = {}
---@type table?
local envState = nil -- what the terraform UI alone knew of the environment before a /luaui reload
local envRestorePending = false -- until that UI is there to take it back

-- Autosave (Settings > General): snapshots of the open project while it has
-- unsaved changes, in MapProjects/_autosave/<project>-YYYYMMDDHHMM. Settings
-- come from the panel through setAutosave (configureAutosave fills the table).
local AUTOSAVE_DIR = "_autosave"
-- Scratch projects of the map transform (cmd_map_transform.lua). Hidden from the
-- browser like the snapshots and swept once the transformed map is in.
local TRANSFORM_DIR = "_transform"
local autosaveCfg = {}
local autosaveNextAt = 0.0 -- os.clock() of the next attempt
local autosavePruneAt = 0.0 -- os.clock() of the next sweep of old snapshots
local autosaveDirtyMark = 0 -- dirtyCount when the last snapshot started
local autosaveJournal = {} -- slugs written this session; VFS.SubDirs cannot see their folders yet
---@type string?
local autosaveLoadedSlug = nil -- the snapshot this session was opened from, spared by the sweep
---@type table?
local lastAutosaveInfo = nil

----------------------------------------------------------------
-- Small helpers
----------------------------------------------------------------

local function echoP(msg)
	Echo("[Map Project] " .. msg)
end

-- Windows reserved device names make CreateDir fail or produce unusable paths.
local RESERVED_NAMES = {
	con = true,
	prn = true,
	aux = true,
	nul = true,
	com1 = true,
	com2 = true,
	com3 = true,
	com4 = true,
	com5 = true,
	com6 = true,
	com7 = true,
	com8 = true,
	com9 = true,
	lpt1 = true,
	lpt2 = true,
	lpt3 = true,
	lpt4 = true,
	lpt5 = true,
	lpt6 = true,
	lpt7 = true,
	lpt8 = true,
	lpt9 = true,
}

-- A project name may carry folders ("campaign/cm09") so a git clone of a maps
-- repository can sit inside MapProjects/ as a tree. Each segment follows the
-- single-name rules and depth and length are capped. Callers must use the
-- returned normalized slug (forward slashes, no edge separators).
local MAX_SLUG_DEPTH = 4
local function validateSlug(slug)
	if type(slug) ~= "string" or slug == "" then
		return nil, "missing project name"
	end
	slug = slug:gsub("\\", "/"):gsub("^/+", ""):gsub("/+$", "")
	if slug == "" then
		return nil, "missing project name"
	end
	if #slug > 128 then
		return nil, "project path too long (max 128)"
	end
	if slug:find("//", 1, true) then
		return nil, "project path has an empty folder segment"
	end
	local depth = 0
	for seg in slug:gmatch("[^/]+") do
		depth = depth + 1
		if #seg > 64 then
			return nil, "project name segment too long (max 64)"
		end
		-- Spaces are allowed inside a segment (a git clone of a maps repository
		-- keeps its folder names), never at either end: Windows strips trailing
		-- spaces from folder names, so such a slug would never round-trip.
		if not seg:match("^[A-Za-z0-9_%- ]+$") then
			return nil, "project names may only contain letters, digits, spaces, _ and -; / separates folders"
		end
		if seg:sub(1, 1) == " " or seg:sub(-1) == " " then
			return nil, "a folder or project name cannot start or end with a space"
		end
		if rawget(RESERVED_NAMES, seg:lower()) then
			return nil, "'" .. seg .. "' is a reserved Windows device name"
		end
	end
	if depth > MAX_SLUG_DEPTH then
		return nil, "project path too deep (max " .. MAX_SLUG_DEPTH .. " levels)"
	end
	return slug
end

local function isoNow()
	return os.date("!%Y-%m-%dT%H:%M:%SZ")
end

-- Always binary mode: Windows text mode would write CRLF, making project bytes
-- differ across OSes and desync the manifest's recorded sizes from #content.
-- All orchestrator-written text uses LF.
local function writeFile(path, content)
	local f = io.open(path, "wb")
	if not f then
		if job then
			job.uploadBlocked = true
		end
		return nil
	end
	local written = f:write(content)
	local closed = f:close()
	if not written or not closed then
		if job then
			job.uploadBlocked = true
		end
		return nil
	end
	return #content
end

local function fileSize(path)
	local f = io.open(path, "rb")
	if not f then
		return nil
	end
	local size = f:seek("end")
	f:close()
	return size
end

local function readFile(path)
	local f = io.open(path, "rb")
	if not f then
		return nil
	end
	local data = f:read("*a")
	f:close()
	return data
end

-- Byte copy; returns the size written, nil when either end fails.
local function copyFile(from, to)
	local data = readFile(from)
	return data and writeFile(to, data)
end

-- Numbers in the manifest: integers stay integers, floats get fixed precision
-- (deterministic serialization).
local function fmtNum(v)
	if v == math.floor(v) then
		return string.format("%d", v)
	end
	return string.format("%.4f", v)
end

local function basename(path)
	return path:match("([^/\\]+)$") or path
end

-- The tileset shader's ramp library: it is a user widget, which reads raw files only under LuaUI/.
local function rampDir()
	local T = WG.TilesetTerrain
	return (T and T.getRampDir and T.getRampDir()) or "LuaUI/Config/TilesetRamps/"
end

-- Recently opened or saved projects, newest first, read by the Open Project list.
-- It orders RECENT by last touch, and lists folders the VFS snapshot cannot see
-- yet (saved this session, a fresh git clone) when raw io can read their manifest.
local RECENT_PATH = "Terraform Brush/recent_projects.lua"
local RECENT_MAX = 40

local function readRecent()
	local f = io.open(RECENT_PATH, "rb")
	if not f then
		return {}
	end
	local raw = f:read("*a")
	f:close()
	local data = MapExport.loadTable(raw)
	if not data then
		return {}
	end
	local out = {}
	for _, e in ipairs(data) do
		local slug = type(e) == "table" and validateSlug(e.slug) or nil
		if slug then
			out[#out + 1] = { slug = slug, at = tostring(e.at or "") }
		end
	end
	return out
end

local function touchRecent(slug)
	local kept = { { slug = slug, at = isoNow() } }
	for _, e in ipairs(readRecent()) do
		if e.slug ~= slug and #kept < RECENT_MAX then
			kept[#kept + 1] = e
		end
	end
	local parts = { "-- Recently opened or saved map projects, newest first (Terraform Brush).", "return {" }
	for _, e in ipairs(kept) do
		parts[#parts + 1] = string.format("\t{ slug = %q, at = %q },", e.slug, e.at)
	end
	parts[#parts + 1] = "}"
	Spring.CreateDir("Terraform Brush")
	writeFile(RECENT_PATH, table.concat(parts, "\n") .. "\n")
end

-- Generic `return {...}` section file reader (raw io, same VFS-staleness rule).
local function readLuaFile(path)
	local f = io.open(path, "rb")
	if not f then
		return nil, "cannot open"
	end
	local raw = f:read("*a")
	f:close()
	return MapExport.loadTable(raw, "@" .. path)
end

-- Read a previously saved manifest (created timestamp + canonical height range
-- must survive re-saves), or nil. Also the load-side manifest reader.
local function readPrevManifest(dir)
	return (readLuaFile(dir .. "project.lua"))
end

-- TGA header dims (18-byte header: width LE at offset 12, height LE at 14).
-- Used to validate the grass grid against the session before it can misplace
-- every patch.
local function readTGADims(path)
	local f = io.open(path, "rb")
	if not f then
		return nil
	end
	local header = f:read(18)
	f:close()
	if not header or #header < 18 then
		return nil
	end
	local w = header:byte(13) + header:byte(14) * 256
	local h = header:byte(15) + header:byte(16) * 256
	return w, h
end

----------------------------------------------------------------
-- Section reporting
----------------------------------------------------------------

-- The files of each section; diffuse/ is a folder with its own handling.
local SECTION_FILES = {
	heightmap = { "heightmap.png" },
	minimap = { "minimap.png" },
	splat = { "splat.png" },
	surface = { "surface.png", "surface.lua", "surface_v4.png" },
	tileset = { "tileset.lua" },
	metal = { "metal.lua" },
	features = { "features.lua" },
	units = { "units.lua" },
	decals = { "decals.lua" },
	startpos = { "startpos.lua" },
	startboxes = { "startboxes.lua" },
	lights = { "lights.lua" },
	labels = { "labels.lua" },
	environment = { "environment.lua" },
	weather = { "weather.lua" },
	edge_extension = { "edge_extension.lua" },
	grass = { "grass_dist.tga", "grass_config.lua" },
}

local function markSeen(name)
	local tool = TOOL_OF[name]
	seen[name] = tool and WG[tool] or true
end

local function warn(msg, informational)
	job.warnings[#job.warnings + 1] = msg
	if not informational then
		job.uploadBlocked = true
	end
	echoP("WARNING: " .. msg)
end

-- The tool of the section loaded or saved the source's file.
local function held(name)
	local tool = TOOL_OF[name]
	return seen[name] ~= nil and (tool == nil or seen[name] == WG[tool])
end

-- The source has this section on disk, but the tool that should hold it never loaded it.
local function unseen(name)
	return name ~= "minimap" and job.source ~= nil and job.source.sections[name] ~= nil and not held(name)
end

-- As unseen, and nobody edited it either. A compiled map fills these tools with its own
-- content after a reload; that is no work of this session and must not replace the project's.
local function untouched(name)
	return unseen(name) and (edited[name] == nil or edited[name] ~= WG[TOOL_OF[name]])
end

-- Copies a file of the target folder to _replaced before the save changes it.
local function keepAside(name, file)
	local path = job.dir .. file
	if job.aside[path] or not fileSize(path) then
		return
	end
	local copy = job.asidePath .. file
	Spring.CreateDir(copy:match("^(.*)/"))
	if copyFile(path, copy) then
		job.aside[path] = { name = name, copy = copy }
	else
		warn("could not keep a copy of the older " .. file)
	end
end

-- The one rule for writing over or deleting a section: what this session has not loaded is
-- copied aside first. `always`: for a write that keeps less than the tool holds.
local function preserve(name, always)
	local source = job.source
	if not always and source and source.own and source.loaded and held(name) then
		return
	end
	if name ~= "diffuse" then
		for _, file in ipairs(SECTION_FILES[name]) do
			keepAside(name, file)
		end
	elseif not (source and source.own) or seen.diffuseAside ~= WG.DiffusePainter then
		seen.diffuseAside = WG.DiffusePainter -- once per painter: after that it holds what it writes over
		for _, path in ipairs(VFS.DirList(job.dir .. "diffuse/", "*.png", VFS.RAW) or {}) do
			keepAside(name, "diffuse/" .. basename(path))
		end
	end
end

-- Where a step writes its section.
local function sectionPath(name, always)
	preserve(name, always)
	return job.dir .. SECTION_FILES[name][1]
end

local function sectionOk(name, file, bytes, extra)
	local section = { name = name, file = file, bytes = bytes or 0, extra = extra }
	job.sections[#job.sections + 1] = section
	return section
end

local function sectionSkip(name, reason, failed)
	job.skipped[#job.skipped + 1] = { name = name, reason = reason, failed = failed }
	if failed then
		job.uploadBlocked = true
	end
end

-- The tool holds nothing for the section, so the saved files go too, unless it never held them.
local function sectionEmpty(name, reason)
	sectionSkip(name, reason)
	job.empty[name] = not unseen(name)
end

local function findSection(name)
	for _, s in ipairs(job.sections) do
		if s.name == name then
			return s
		end
	end
	return nil
end

-- A section this save did not capture and does not know to be empty stays as last saved: its
-- files and its manifest entry, copied over when the save goes to another folder.
local function carrySection(name)
	local entry = job.source and job.source.sections[name]
	if not (type(entry) == "table" and type(entry.file) == "string") then
		return false
	end
	if not job.source.own then
		preserve(name)
	end
	for _, file in ipairs(SECTION_FILES[name]) do
		local path = job.dir .. file
		local aside = job.aside[path]
		if not job.source.own then
			if not copyFile(job.source.dir .. file, path) then
				os.remove(path)
			end
		elseif aside and readFile(path) ~= readFile(aside.copy) then
			copyFile(aside.copy, path) -- the tool wrote its empty state first
		end
	end
	local bytes = fileSize(job.dir .. entry.file)
	if not bytes then
		return false
	end
	if name == "heightmap" then
		local range = job.source.manifest.map and job.source.manifest.map.height_range
		job.heightRange = range and tonumber(range.min) and tonumber(range.max) and range or nil
	elseif name == "units" then
		job.unitsCount = tonumber(entry.count)
	elseif name == "grass" then
		job.grassPatchResolution = tonumber(entry.patch_resolution)
	end
	sectionOk(name, entry.file, bytes).carried = true
	job.kept[#job.kept + 1] = name
	return true
end

-- The source's diffuse/ images, except the names in `skip`, to another folder. Returns how many.
local function copyDiffuse(to, skip)
	local from, copied = job.source.dir .. "diffuse/", 0
	Spring.CreateDir(to)
	for _, path in ipairs(VFS.DirList(from, "*.png", VFS.RAW) or {}) do
		local name = basename(path)
		if not (skip and skip[name]) and copyFile(from .. name, to .. name) then
			copied = copied + 1
		end
	end
	return copied
end

local function wipeDiffuse()
	for _, path in ipairs(VFS.DirList(job.dir .. "diffuse/", "*.png", VFS.RAW) or {}) do
		os.remove(job.dir .. "diffuse/" .. basename(path))
	end
end

----------------------------------------------------------------
-- Save steps (each returns true when finished; job.cursor holds chunk state)
----------------------------------------------------------------

-- This session's project on disk: where it was loaded from or, with that gone, the project it
-- saves to. Without a readable manifest (a git conflict in it) the files that are there count.
local function findSource()
	for _, fromFiles in ipairs({ false, true }) do
		for _, slug in ipairs({ sourceSlug or false, currentSlug or false }) do
			local dir = slug and (PROJECTS_DIR .. slug .. "/")
			local manifest = dir and readPrevManifest(dir)
			local sections = manifest and type(manifest.sections) == "table" and manifest.sections
			if dir and fromFiles then
				sections = {}
				for name, files in pairs(SECTION_FILES) do
					sections[name] = fileSize(dir .. files[1]) and { file = files[1] } or nil
				end
				local squares = #(VFS.DirList(dir .. "diffuse/", "sq_*.png", VFS.RAW) or {})
				sections.diffuse = squares > 0 and { dir = "diffuse/", squares = squares } or nil
			end
			if sections and next(sections) then
				return {
					dir = dir,
					own = dir == job.dir,
					loaded = slug == sourceSlug,
					manifest = manifest or {},
					sections = sections,
				}
			end
		end
	end
	return nil
end

local function stepPrepare()
	Spring.CreateDir(job.dir .. "assets/decals")
	Spring.CreateDir(job.dir .. "assets/dnts")
	Spring.CreateDir(job.dir .. "mission")

	job.prev = readPrevManifest(job.dir)
	job.source = findSource()
	job.mapOptions = Spring.GetMapOptions() or {}

	local mo = job.mapOptions
	if not (mo.blank_map_x or mo.blank_map_y) then
		warn(
			"current map is not an editor blank map; project will record its state, but loading will replay it onto a flat canvas",
			true
		)
	end
	return true
end

-- Sampling is chunked over ticks and the encode runs in this step's final tick:
-- the pump resets job.cursor between steps, so samples cannot cross a step.
local function stepHeightmap()
	local sq = Game.squareSize
	local c = job.cursor
	if not c.z then
		c.z = 0
		c.idx = 0
		c.heights = {}
		c.minH, c.maxH = math.huge, -math.huge
		c.w = Game.mapSizeX / sq + 1
		c.h = Game.mapSizeZ / sq + 1
		-- the far column and row need the exact read (GetGroundHeight clamps there)
		c.edgeHeight = VFS.Include("common/vertex_height.lua")(Spring.GetGroundHeight)
	end
	if c.z <= Game.mapSizeZ then
		local rows = 0
		local heights, idx = c.heights, c.idx
		local minH, maxH = c.minH, c.maxH
		local GetGroundHeight = Spring.GetGroundHeight
		local edgeHeight = c.edgeHeight
		local mapX, mapZ = Game.mapSizeX, Game.mapSizeZ
		while c.z <= mapZ and rows < HEIGHT_ROWS_PER_TICK do
			local z = c.z
			for x = 0, mapX, sq do
				local gh = (x < mapX and z < mapZ) and GetGroundHeight(x, z) or edgeHeight(x, z)
				if gh < minH then
					minH = gh
				end
				if gh > maxH then
					maxH = gh
				end
				idx = idx + 1
				heights[idx] = gh
			end
			c.z = c.z + sq
			rows = rows + 1
		end
		c.idx, c.minH, c.maxH = idx, minH, maxH
		if c.z <= Game.mapSizeZ then
			return false
		end
		-- Encode next tick. The codec's per-pixel loop is one synchronous call,
		-- so announce the freeze.
		echoP("encoding heightmap PNG (" .. c.w .. "x" .. c.h .. ")...")
		return false
	end
	-- Canonical range: previous manifest range auto-widened to live extremes,
	-- rounded outward to integers so an unchanged terrain re-quantizes to the
	-- exact same PNG bytes. Never clip terrain (silent data loss).
	---@type number
	local minH = math.floor(c.minH)
	---@type number
	local maxH = math.ceil(c.maxH)
	local prevRange = job.prev and job.prev.map and job.prev.map.height_range
	if prevRange and prevRange.min and prevRange.max then
		local widened = minH < prevRange.min or maxH > prevRange.max
		minH = math.min(minH, prevRange.min)
		maxH = math.max(maxH, prevRange.max)
		if widened then
			warn(
				string.format(
					"terrain exceeded the recorded height range; widened to %d..%d (full heightmap diff this save)",
					minH,
					maxH
				),
				true
			)
		end
	end
	if maxH - minH < 1 then
		maxH = minH + 1
	end

	local range = maxH - minH
	local samples = {}
	local floor = math.floor
	for i = 1, c.idx do
		local norm = (c.heights[i] - minH) / range
		if norm < 0 then
			norm = 0
		elseif norm > 1 then
			norm = 1
		end
		samples[i] = floor(norm * 65535 + 0.5)
	end

	---@cast heightmapPNG table
	local png = heightmapPNG.encodeGray16(c.w, c.h, samples, minH, maxH)
	if not png then
		warn("heightmap PNG encode failed; section skipped")
		sectionSkip("heightmap", "encode failed", true)
		return true
	end
	local bytes = writeFile(sectionPath("heightmap"), png)
	if not bytes then
		warn("could not write heightmap.png")
		sectionSkip("heightmap", "write failed", true)
		return true
	end
	job.heightRange = { min = minH, max = maxH }
	sectionOk("heightmap", "heightmap.png", bytes)
	return true
end

local function stepSplat()
	---@type table?
	local sp = WG.SplatPainter
	local c = job.cursor
	if not c.requested then
		local hasState = sp and sp.hasSplatState and sp.hasSplatState()
		local mapHas = sp and sp.hasMapDistribution and sp.hasMapDistribution()
		if not sp then
			sectionSkip("splat", "splat painter not loaded")
			return true
		end
		-- the map's own distribution stands in for paint only where none is saved
		if not (hasState or (mapHas and not unseen("splat"))) then
			sectionEmpty("splat", "no splat paint state (painter unused or blank map without DNTS)")
			return true
		end
		sp.saveSplats(sectionPath("splat"))
		c.requested = true
		c.ticks = 0
		return false
	end
	c.ticks = c.ticks + 1
	if not sp then
		warn("splat painter was turned off during the save")
		sectionSkip("splat", "painter turned off during the save", true)
		return true
	end
	if sp.isSavePending() then
		if c.ticks > SPLAT_TIMEOUT_TICKS then
			warn("splat save timed out (painter draw pump never ran)")
			sectionSkip("splat", "timeout", true)
			return true
		end
		return false
	end
	local bytes = fileSize(job.dir .. "splat.png")
	if bytes then
		sectionOk("splat", "splat.png", bytes)
	else
		sectionSkip("splat", "painter reported done but file missing", true)
	end
	return true
end

-- How many SURFACE variant slots the manifest carries. The painter owns the
-- real number (getState().slotCount); this only has to be >= it, since empty
-- slots serialize as "" and load back as nil.
local MAX_SURFACE_SLOTS = 8

-- SURFACE variant mask (dev_surface_painter.lua): a mask PNG plus surface.lua with
-- biome and slot assignment, without which the channels mean nothing. Same
-- request/poll shape as the splat step. Variant 4 paint goes to a sibling
-- surface_v4.png with no manifest entry; the loader looks for it.
-- The painter is a user widget and its sandbox only reaches loose files under
-- LuaUI/, so the mask is staged there on its way into or out of a project.
local surfaceStage = {
	dir = "LuaUI/Config/TilesetSurface/project_stage/",
	main = "LuaUI/Config/TilesetSurface/project_stage/surface.png",
	v4 = "LuaUI/Config/TilesetSurface/project_stage/surface_v4.png",
}

function surfaceStage.clear()
	os.remove(surfaceStage.main)
	os.remove(surfaceStage.v4)
end

local function stepSurface()
	---@type table?
	local sp = WG.SurfacePainter
	local c = job.cursor
	if not c.requested then
		if not (sp and sp.hasMaskState) then
			sectionSkip("surface", "surface painter not loaded")
			return true
		end
		if not sp.hasMaskState() then
			sectionEmpty("surface", "no surface paint state")
			return true
		end
		-- the painter writes no _v4 without variant 4 paint, so a leftover one
		-- would be copied as this save's
		Spring.CreateDir(surfaceStage.dir)
		surfaceStage.clear()
		sp.saveMask(surfaceStage.main)
		c.requested = true
		c.ticks = 0
		return false
	end
	c.ticks = c.ticks + 1
	if not sp then
		surfaceStage.clear()
		warn("surface painter was turned off during the save")
		sectionSkip("surface", "painter turned off during the save", true)
		return true
	end
	if sp.isSavePending() then
		if c.ticks > SPLAT_TIMEOUT_TICKS then
			warn("surface mask save timed out (painter draw pump never ran)")
			sectionSkip("surface", "timeout", true)
			return true
		end
		return false
	end
	local staged = fileSize(surfaceStage.main)
	local bytes = staged and copyFile(surfaceStage.main, sectionPath("surface"))
	if bytes and not fileSize(surfaceStage.v4) then
		os.remove(job.dir .. "surface_v4.png") -- the loader takes it wherever it finds one
	elseif bytes and not copyFile(surfaceStage.v4, job.dir .. "surface_v4.png") then
		warn("could not copy surface_v4.png into the project; variant 4 paint is not saved")
	end
	surfaceStage.clear()
	if not bytes then
		sectionSkip(
			"surface",
			staged and "could not copy surface.png into the project" or "painter reported done but file missing",
			true
		)
		return true
	end
	local meta = (sp.getPersist and sp.getPersist()) or {}
	-- every slot the painter reports, so this keeps working as slots are added
	local lines = {
		"return {",
		string.format("\tbiome = %q,", tostring(meta.biome or "")),
	}
	for i = 1, MAX_SURFACE_SLOTS do
		lines[#lines + 1] = string.format("\tslot%d = %q,", i, tostring(meta["slot" .. i] or ""))
	end
	-- INFLUENCE profiles (soft altitude / slope bands the painter remembers per
	-- texture), keyed by asset name, sorted for a stable file.
	if type(meta.influence) == "table" and next(meta.influence) then
		local names = {}
		for n, p in pairs(meta.influence) do
			if type(n) == "string" and type(p) == "table" then
				names[#names + 1] = n
			end
		end
		table.sort(names)
		lines[#lines + 1] = "\tinfluence = {"
		for _, n in ipairs(names) do
			local p = meta.influence[n]
			lines[#lines + 1] = string.format(
				"\t\t[%q] = { altOn = %s, altMin = %s, altMax = %s, altFeatherLo = %s, altFeatherHi = %s, "
					.. "slopeOn = %s, slopeMin = %s, slopeMax = %s, slopeFeather = %s },",
				n,
				tostring(p.altOn and true or false),
				fmtNum(tonumber(p.altMin) or 0),
				fmtNum(tonumber(p.altMax) or 0),
				fmtNum(tonumber(p.altFeatherLo) or 0),
				fmtNum(tonumber(p.altFeatherHi) or 0),
				tostring(p.slopeOn and true or false),
				fmtNum(tonumber(p.slopeMin) or 0),
				fmtNum(tonumber(p.slopeMax) or 0),
				fmtNum(tonumber(p.slopeFeather) or 0)
			)
		end
		lines[#lines + 1] = "\t},"
	end
	lines[#lines + 1] = "}"
	lines[#lines + 1] = ""

	if not writeFile(job.dir .. "surface.lua", table.concat(lines, "\n")) then
		warn("surface.lua write failed — the mask will load without slot assignments")
	end
	sectionOk(
		"surface",
		"surface.png",
		bytes,
		(function()
			local n = 0
			for i = 1, MAX_SURFACE_SLOTS do
				if meta["slot" .. i] then
					n = n + 1
				end
			end
			return (n > 0) and (n .. " slot" .. ((n == 1) and "" or "s") .. " assigned") or "no slots assigned"
		end)()
	)
	return true
end

-- Full tileset configuration (knobs, metal-spot style and lights, slot-4 extra
-- layer, ramp, tints, pattern frame), so a project round-trips the TILESET window.
local function stepTileset()
	local T = WG.TilesetTerrain
	if not (T and T.getKnobs and T.getActiveBiome) then
		sectionSkip("tileset", "tileset widget not loaded")
		return true
	end
	local _, _, biomeKey = T.getActiveBiome()
	local lines = {
		"return {",
		string.format("\tbiome = %q,", tostring(biomeKey or "")),
	}
	if T.getActiveMetalStyle then
		local _, _, msKey = T.getActiveMetalStyle()
		lines[#lines + 1] = string.format("\tmetal_style = %q,", tostring(msKey or ""))
	end
	if T.getMetalLights then
		lines[#lines + 1] = string.format("\tmetal_lights = %s,", tostring(T.getMetalLights() and true or false))
	end
	if T.getSlot4State then
		local s4 = T.getSlot4State()
		if s4 and s4.material then
			lines[#lines + 1] = string.format("\tslot4_material = %q,", tostring(s4.material))
		end
	end
	-- HEIGHT TINT ramp image: the gradient's basename, Lua-side state like the
	-- biome key rather than a knob
	if T.getRamp then
		local rampFile = T.getRamp()
		if type(rampFile) == "string" and rampFile:find("^mapconfig/") then
			-- a ramp the loaded map ships: copy it into the ramp library, where the project finds it by name
			local lib = rampDir() .. basename(rampFile)
			if not fileSize(lib) then
				local data = VFS.LoadFile(rampFile, VFS.MAP)
				if data then
					Spring.CreateDir(rampDir())
					writeFile(lib, data)
				end
			end
			rampFile = basename(rampFile)
		end
		if rampFile and rampFile ~= "" then
			lines[#lines + 1] = string.format("\tramp = %q,", tostring(rampFile))
		end
	end
	-- per-texture albedo tints of painted variants (SURFACE > GRADING), sorted
	if T.getSlotTints then
		local tints = T.getSlotTints() or {}
		local names = {}
		for a, c in pairs(tints) do
			if type(a) == "string" and type(c) == "table" then
				names[#names + 1] = a
			end
		end
		table.sort(names)
		if #names > 0 then
			lines[#lines + 1] = "\tslot_tints = {"
			for _, a in ipairs(names) do
				local c = tints[a]
				lines[#lines + 1] = string.format(
					"\t\t[%q] = { %s, %s, %s },",
					a,
					fmtNum(tonumber(c[1]) or 1),
					fmtNum(tonumber(c[2]) or 1),
					fmtNum(tonumber(c[3]) or 1)
				)
			end
			lines[#lines + 1] = "\t},"
		end
	end
	-- World pattern frame (MapTransform:composeFrame): written only when it is
	-- not identity, so an untransformed map carries no key.
	if T.getPatternFrame then
		local m00, m01, m10, m11, tx, tz = T.getPatternFrame()
		if type(m00) == "number" and not MapTransform.isIdentityFrame(m00, m01, m10, m11, tx, tz) then
			lines[#lines + 1] = string.format(
				"\tpattern_frame = { %s, %s, %s, %s, %s, %s },",
				fmtNum(m00),
				fmtNum(m01),
				fmtNum(m10),
				fmtNum(m11),
				fmtNum(tx),
				fmtNum(tz)
			)
		end
	end
	-- keys sorted so repeated saves of unchanged state serialize identically
	-- (project files live in git)
	local knobs = T.getKnobs() or {}
	local keys = {}
	for k, v in pairs(knobs) do
		if type(k) == "string" and type(v) == "number" then
			keys[#keys + 1] = k
		end
	end
	table.sort(keys)
	lines[#lines + 1] = "\tknobs = {"
	for _, k in ipairs(keys) do
		lines[#lines + 1] = string.format("\t\t%s = %s,", k, fmtNum(knobs[k]))
	end
	lines[#lines + 1] = "\t},"
	lines[#lines + 1] = "}"
	lines[#lines + 1] = ""
	local bytes = writeFile(sectionPath("tileset"), table.concat(lines, "\n"))
	if bytes then
		sectionOk("tileset", "tileset.lua", bytes, #keys .. " knobs, biome '" .. tostring(biomeKey) .. "'")
	else
		sectionSkip("tileset", "write failed", true)
	end
	return true
end

-- Baked diffuse capture (per-square PNGs + enabled shading channels). Compiled
-- maps capture every square so external diffuse travels with the project; blank
-- canvases save only painted squares. Layers are not saved, only the baked result.
-- A failed capture must not delete diffuse/ or drop the section: the previous
-- manifest section is carried forward so the loader still sees the old files.
-- Only a genuine "no paint state" marks the folder deletable.
local function diffuseFailSkip(reason, notLoaded)
	local prev = job.source and job.source.sections.diffuse
	if prev or reason ~= "diffuse painter widget not loaded" then
		job.uploadBlocked = true
	end
	if prev and prev.dir then
		if notLoaded then
			warn(reason .. "; keeping the previous save's diffuse files")
		else
			warn("diffuse capture failed (" .. reason .. "); keeping the previous save's diffuse files")
		end
		job.diffuse = {
			full = prev.full or false,
			channels = prev.channels or {},
			squareSize = tonumber(prev.square_size) or 1024,
			count = tonumber(prev.squares) or 0,
		}
		if not job.source.own then
			preserve("diffuse")
			wipeDiffuse()
			if copyDiffuse(job.dir .. "diffuse/") < job.diffuse.count then
				warn("not every diffuse square could be copied from " .. job.source.dir)
			end
		end
		local extra = "carried forward from previous save"
		sectionOk("diffuse", "diffuse/", tonumber(prev.bytes) or 0, extra).carried = true
		job.kept[#job.kept + 1] = "diffuse"
	else
		sectionSkip("diffuse", reason, reason ~= "diffuse painter widget not loaded")
	end
	return true
end

local function stepDiffuse()
	---@type table?
	local dp = WG.DiffusePainter
	local c = job.cursor
	if not c.requested then
		if not (dp and dp.saveProject) then
			return diffuseFailSkip("diffuse painter widget not loaded")
		end
		job.diffuseOnDiskUnloaded = unseen("diffuse")
		local mo = job.mapOptions
		local isBlank = (mo.blank_map_x or mo.blank_map_y) and true or false
		if (isBlank or job.diffuseOnDiskUnloaded) and not (dp.hasProjectState and dp.hasProjectState()) then
			if job.diffuseOnDiskUnloaded then
				-- The painter's empty state says nothing about squares never
				-- loaded, and cleanup would delete them: carry the section forward.
				return diffuseFailSkip(
					"diffuse/ holds "
						.. (tonumber(job.source.sections.diffuse.squares) or 0)
						.. " square(s) this session never loaded",
					true
				)
			end
			sectionSkip("diffuse", "no diffuse paint state")
			job.diffuseStateEmpty = true
			return true
		end
		Spring.CreateDir(job.dir .. "diffuse")
		preserve("diffuse")
		if not dp.saveProject(job.dir .. "diffuse/", not isBlank) then
			return diffuseFailSkip("painter is busy")
		end
		c.requested = true
		c.ticks = 0
		return false
	end
	c.ticks = c.ticks + 1
	if not dp then
		return diffuseFailSkip("diffuse painter was turned off during the save")
	end
	if dp.isProjectSavePending() then
		if c.ticks > DIFFUSE_TIMEOUT_TICKS then
			return diffuseFailSkip("timed out (painter draw pump never finished)")
		end
		return false
	end
	local res = dp.getProjectSaveResult and dp.getProjectSaveResult()
	if not res or res.error or #(res.squares or {}) == 0 then
		return diffuseFailSkip((res and res.error) or "no squares captured")
	end
	-- The loader globs diffuse/, so remove anything this save did not write. The
	-- VFS listing reliably covers files from earlier sessions, not this one.
	local writtenSet = table.toSet(res.squares)
	for _, key in ipairs(res.channels) do
		writtenSet["channel_" .. key .. ".png"] = true
	end
	local existing = VFS.DirList(job.dir .. "diffuse/", "*.png", VFS.RAW) or {}
	local kept = 0
	for _, p in ipairs(existing) do
		local name = basename(p)
		if not writtenSet[name] then
			if job.diffuseOnDiskUnloaded and job.source.own then
				-- Squares this session never loaded are not stale, they are
				-- unseen: leave them for the next load's glob to pick up.
				kept = kept + 1
			else
				os.remove(job.dir .. "diffuse/" .. name)
			end
		end
	end
	if job.diffuseOnDiskUnloaded and not job.source.own then
		kept = copyDiffuse(job.dir .. "diffuse/", writtenSet)
	end
	if kept > 0 then
		warn(string.format("kept %d unloaded diffuse square(s) beside the %d captured", kept, #res.squares))
	end
	local bytes = 0
	for name in pairs(writtenSet) do
		bytes = bytes + (fileSize(job.dir .. "diffuse/" .. name) or 0)
	end
	job.diffuse = {
		full = res.full,
		channels = res.channels,
		squareSize = res.squareSize or 1024,
		count = #res.squares,
		bytes = bytes,
	}
	sectionOk(
		"diffuse",
		"diffuse/",
		bytes,
		#res.squares .. " squares" .. (#res.channels > 0 and (", channels: " .. table.concat(res.channels, " ")) or "")
	).partial = kept
		> 0
	if (res.failed or 0) > 0 then
		warn(res.failed .. " diffuse square(s) failed to capture")
	end
	return true
end

local function stepMetal()
	local METAL_SQ = Game.metalMapSquareSize or 16
	local mmX = math.floor(Game.mapSizeX / METAL_SQ)
	local mmZ = math.floor(Game.mapSizeZ / METAL_SQ)
	local c = job.cursor
	if not c.mz then
		c.mz = 0
		c.spots = 0
		c.lines = {
			"-- Metal map data for map project",
			"-- Generated by Map Project (Metal Brush format)",
			"-- Metalmap size: " .. mmX .. " x " .. mmZ .. "  squareSize: " .. METAL_SQ,
			"return {",
			"  squareSize = " .. METAL_SQ .. ",",
			"  width = " .. mmX .. ",",
			"  height = " .. mmZ .. ",",
			"  spots = {",
		}
	end
	local rows = 0
	local lines = c.lines
	local GetMetalAmount = Spring.GetMetalAmount
	local format = string.format
	-- Untouched cells keep the loaded project's amount (see loadCarry). The cap
	-- comes from the metal gadget ($metal_cap$, sent by the load); without it
	-- the live values are all there is.
	local src = loadCarry.metalW == mmX and loadCarry.metal or nil
	local cap = src and tonumber(Spring.GetGameRulesParam("mb_square_cap"))
	local stepTol = cap and (cap / 255) * 1.001
	while c.mz < mmZ and rows < METAL_ROWS_PER_TICK do
		local mz = c.mz
		for mx = 0, mmX - 1 do
			local amount = GetMetalAmount(mx, mz)
			local was = stepTol and src[mz * mmX + mx]
			if was and math.abs(amount - math.min(was, cap)) <= stepTol then
				amount = was
			end
			if amount > 0.001 then
				local wx = mx * METAL_SQ + METAL_SQ * 0.5
				local wz = mz * METAL_SQ + METAL_SQ * 0.5
				lines[#lines + 1] = format("    {x=%.0f,z=%.0f,mx=%d,mz=%d,amount=%.3f},", wx, wz, mx, mz, amount)
				c.spots = c.spots + 1
			end
		end
		c.mz = c.mz + 1
		rows = rows + 1
	end
	if c.mz < mmZ then
		return false
	end

	if c.spots == 0 then
		sectionEmpty("metal", "no metal on map")
		return true
	end
	lines[#lines + 1] = "  },"
	lines[#lines + 1] = "}"
	local bytes = writeFile(sectionPath("metal"), table.concat(lines, "\n"))
	if bytes then
		sectionOk("metal", "metal.lua", bytes, c.spots .. " spots")
	else
		sectionSkip("metal", "write failed", true)
	end
	return true
end

-- Features come from the feature placer's synced export: unsynced
-- GetFeatureRotation reads a matrix refreshed only for features drawn this frame,
-- so off-screen features would save with zero rotation. The gadget also decides
-- whether a feature is ground-aligned or gizmo-tilted. Same request/poll shape
-- as stepUnits.
local FEATURES_TIMEOUT_TICKS = 300
---@type { entries: table?, err: any, done: boolean }?
local featuresRx = nil

-- Fallback when the synced export is unavailable (it needs /cheat, as does any
-- gizmo transform). Writes 4-field records with no transform tail: unsynced
-- rotation is camera-dependent, so guessing from it is worse than omitting it.
local function writeFeaturesUnsynced(reason)
	local featureIDs = Spring.GetAllFeatures()
	local entries = {}
	for i = 1, #featureIDs do
		local fid = featureIDs[i]
		local defID = Spring.GetFeatureDefID(fid)
		---@type table?
		local def = defID and FeatureDefs[defID]
		---@type number?, number?, number?
		local x, _, z = Spring.GetFeaturePosition(fid)
		if def and x then
			entries[#entries + 1] = { name = def.name, x = x, z = z, rot = Spring.GetFeatureHeading(fid) or 0 }
		end
	end
	for _, e in ipairs(loadCarry.features or {}) do
		entries[#entries + 1] = e -- unspawnable placements from the load
	end
	if #entries == 0 then
		sectionEmpty("features", "no features on map")
		return true
	end
	table.sort(entries, function(a, b)
		if a.name ~= b.name then
			return a.name < b.name
		end
		if a.x ~= b.x then
			return a.x < b.x
		end
		if a.z ~= b.z then
			return a.z < b.z
		end
		return a.rot < b.rot
	end)
	local lines = { "local setcfg = {", "\tunitlist = {},", "\tbuildinglist = {},", "\tobjectlist = {" }
	for _, e in ipairs(entries) do
		lines[#lines + 1] = string.format("\t\t{ name = %q, x = %.1f, z = %.1f, rot = %d },", e.name, e.x, e.z, e.rot)
	end
	lines[#lines + 1] = "\t},"
	lines[#lines + 1] = "}"
	lines[#lines + 1] = "return setcfg"
	local bytes = writeFile(sectionPath("features", true), table.concat(lines, "\n"))
	if bytes then
		warn("features saved without transform data (" .. reason .. ")")
		sectionOk("features", "features.lua", bytes, #entries .. " features")
	else
		sectionSkip("features", "write failed", true)
	end
	return true
end

local function stepFeatures()
	local fp = WG.FeaturePlacer
	if not (fp and fp.requestFeatureData) then
		return writeFeaturesUnsynced("feature placer widget not loaded")
	end

	local c = job.cursor
	if not c.requested then
		featuresRx = nil
		local started = fp.requestFeatureData(function(entries, err)
			featuresRx = { entries = entries, err = err, done = true }
		end)
		if not started then
			-- Refused up front (usually /cheat off, which also means nothing can
			-- have been gizmo-transformed). Write what is readable rather than
			-- dropping the whole section.
			local why = (featuresRx and featuresRx.err) or "export unavailable"
			featuresRx = nil
			return writeFeaturesUnsynced(why)
		end
		c.requested = true
		c.ticks = 0
		return false
	end

	c.ticks = c.ticks + 1
	if not (featuresRx and featuresRx.done) then
		if c.ticks > FEATURES_TIMEOUT_TICKS then
			featuresRx = nil
			return writeFeaturesUnsynced("export timed out")
		end
		return false
	end

	local rx = featuresRx
	featuresRx = nil
	if rx.err or not rx.entries then
		return writeFeaturesUnsynced(tostring(rx.err))
	end

	local entries = rx.entries
	for _, e in ipairs(loadCarry.features or {}) do
		entries[#entries + 1] = e -- unspawnable placements from the load
	end
	if #entries == 0 then
		sectionEmpty("features", "no features on map")
		return true
	end

	-- Feature IDs change every load, so order by content. The comparator must be
	-- total over every written field or saves could swap entries and diff.
	local function num(v)
		return v or 0
	end
	table.sort(entries, function(a, b)
		if a.name ~= b.name then
			return a.name < b.name
		end
		if a.x ~= b.x then
			return a.x < b.x
		end
		if a.z ~= b.z then
			return a.z < b.z
		end
		if a.rot ~= b.rot then
			return a.rot < b.rot
		end
		if num(a.y) ~= num(b.y) then
			return num(a.y) < num(b.y)
		end
		if num(a.pitch) ~= num(b.pitch) then
			return num(a.pitch) < num(b.pitch)
		end
		if num(a.roll) ~= num(b.roll) then
			return num(a.roll) < num(b.roll)
		end
		return (a.scale or 1) < (b.scale or 1)
	end)

	local lines = {
		"local setcfg = {",
		"	unitlist = {},",
		"	buildinglist = {},",
		"	objectlist = {",
	}
	local format = string.format
	for _, e in ipairs(entries) do
		-- Tails appear only when the gadget reports a transform or scale, so an
		-- unedited map writes plain 4-field records.
		local scaleField = e.scale and format(", scale = %.3f", e.scale) or ""
		if e.pitch and e.roll and e.y then
			lines[#lines + 1] = format(
				"		{ name = %q, x = %.1f, z = %.1f, rot = %d, pitch = %.4f, roll = %.4f, y = %.1f%s },",
				e.name,
				e.x,
				e.z,
				e.rot,
				e.pitch,
				e.roll,
				e.y,
				scaleField
			)
		else
			lines[#lines + 1] =
				format("		{ name = %q, x = %.1f, z = %.1f, rot = %d%s },", e.name, e.x, e.z, e.rot, scaleField)
		end
	end
	lines[#lines + 1] = "	},"
	lines[#lines + 1] = "}"
	lines[#lines + 1] = "return setcfg"
	local bytes = writeFile(sectionPath("features"), table.concat(lines, "\n"))
	if bytes then
		sectionOk("features", "features.lua", bytes, #entries .. " features")
	else
		sectionSkip("features", "write failed", true)
	end
	return true
end

-- Shared by the project save and by WG.MapProject.requestUnits: the gadget
-- streams pipe-joined "name x z rot team neutral [mission]" records in batches;
-- `mission` = the mission team number of a Unit Placer MISSION unit (a frozen stand-in
-- the mission editor takes as its loadout), absent for a live unit.
local function parseUnitBatches(batches)
	local entries = {}
	for _, payload in ipairs(batches or {}) do
		for entry in payload:gmatch("[^|]+") do
			local name, x, z, rot, team, neutral, mission = entry:match("^(%S+) (%S+) (%S+) (%S+) (%S+) (%S+) ?(%S*)$")
			x, z = tonumber(x), tonumber(z)
			if name and x and z then
				entries[#entries + 1] = {
					name = name,
					x = x,
					z = z,
					rot = tonumber(rot) or 0,
					team = tonumber(team) or 0,
					neutral = neutral == "1",
					mission = tonumber(mission),
				}
			end
		end
	end
	return entries
end

-- One-shot unit-list read for other widgets (Terraform Brush Capture builds its
-- SVG unit layer from this). Same synced round-trip as the save path, so it sees
-- units outside the player's LOS; refused while a save/load job owns the buffer.
---@type function?
local unitsWaiter = nil
local unitsWaiterTicks = 0

local function requestUnits(callback)
	if type(callback) ~= "function" then
		return false
	end
	if job or loadJob then
		callback(nil, "a project save/load is running")
		return false
	end
	if unitsWaiter then
		callback(nil, "a unit list request is already pending")
		return false
	end
	unitsRx = nil
	unitsWaiter = callback
	unitsWaiterTicks = 0
	Spring.SendLuaRulesMsg("$mpunits_export$")
	return true
end

local function pollUnitsWaiter()
	if not unitsWaiter then
		return
	end
	unitsWaiterTicks = unitsWaiterTicks + 1
	if not (unitsRx and unitsRx.done) then
		if unitsWaiterTicks > UNITS_TIMEOUT_TICKS then
			local cb = unitsWaiter
			unitsWaiter = nil
			cb(nil, "units export timed out (is the Map Project Unit Loadout gadget loaded?)")
		end
		return
	end
	local rx = unitsRx
	unitsRx = nil
	local cb = unitsWaiter
	unitsWaiter = nil
	if rx.denied then
		cb(nil, rx.denied)
	else
		cb(parseUnitBatches(rx.batches))
	end
end

-- Units loadout (opt-in in the Save Project dialog). Collected through the synced
-- gadget cmd_map_project_units.lua because the unsynced unit view is LOS-limited.
-- The gadget streams begin/data/end into globals registered in Initialize and
-- this step polls the buffer.
local function stepUnits()
	if not job.saveUnits then
		if job.prev and job.prev.sections and job.prev.sections.units then
			warn("'save units loadout' was OFF — the previous save's units.lua will be removed", true)
		end
		sectionSkip("units", "'save units loadout' toggle off")
		job.empty.units = true -- the user's choice, asked in the dialog
		return true
	end
	local c = job.cursor
	if not c.requested then
		unitsRx = nil
		Spring.SendLuaRulesMsg("$mpunits_export$")
		c.requested = true
		c.ticks = 0
		return false
	end
	c.ticks = c.ticks + 1
	if not (unitsRx and unitsRx.done) then
		if c.ticks > UNITS_TIMEOUT_TICKS then
			warn("units export timed out (is the Map Project Unit Loadout gadget loaded?)")
			sectionSkip("units", "export timeout", true)
			unitsRx = nil
			return true
		end
		return false
	end
	local rx = unitsRx
	unitsRx = nil
	if rx.denied then
		warn("units export refused: " .. rx.denied)
		sectionSkip("units", rx.denied, true)
		return true
	end
	local entries = parseUnitBatches(rx.batches)
	if #entries == 0 then
		sectionEmpty("units", "no units on map")
		return true
	end
	-- Unit IDs are transient; order by content for deterministic diffs.
	table.sort(entries, function(a, b)
		if a.team ~= b.team then
			return a.team < b.team
		end
		if a.name ~= b.name then
			return a.name < b.name
		end
		if a.x ~= b.x then
			return a.x < b.x
		end
		if a.z ~= b.z then
			return a.z < b.z
		end
		return a.rot < b.rot
	end)
	local lines = {
		"-- Unit loadout for map project (position/team of every unit at save time)",
		"-- Entry fields (name/x/z/rot/team) match scenariooptions.unitloadout",
		"return {",
		"\tversion = 1,",
		"\tunits = {",
	}
	local format = string.format
	for _, e in ipairs(entries) do
		lines[#lines + 1] = format(
			"\t\t{ name = %q, x = %.1f, z = %.1f, rot = %d, team = %d%s },",
			e.name,
			e.x,
			e.z,
			e.rot,
			e.team,
			e.mission and format(", mission = %d", e.mission) or (e.neutral and ", neutral = true" or "")
		)
	end
	lines[#lines + 1] = "\t},"
	lines[#lines + 1] = "}"
	local bytes = writeFile(sectionPath("units"), table.concat(lines, "\n"))
	if bytes then
		job.unitsCount = #entries
		sectionOk("units", "units.lua", bytes, #entries .. " units")
	else
		sectionSkip("units", "write failed", true)
	end
	return true
end

local function stepDecals()
	local dp = WG.DecalPlacer
	if not (dp and dp.saveProject) then
		sectionSkip("decals", "decal placer not loaded")
		return true
	end
	local path = sectionPath("decals")
	local n = dp.saveProject(path)
	if not n then
		sectionSkip("decals", "save failed", true)
	elseif n == 0 then
		os.remove(path)
		sectionEmpty("decals", "no placed decals")
	else
		sectionOk("decals", "decals.lua", fileSize(path), n .. " decals")
	end
	return true
end

local function stepLights()
	local lp = WG.LightPlacer
	if not lp then
		sectionSkip("lights", "light placer not loaded")
		return true
	end
	---@type number
	local count = lp.getPlacedCount and lp.getPlacedCount() or 0
	if count == 0 then
		sectionEmpty("lights", "no placed lights")
		return true
	end
	local path = sectionPath("lights")
	lp.save(path)
	local bytes = fileSize(path)
	if bytes then
		sectionOk("lights", "lights.lua", bytes, count .. " lights")
	else
		sectionSkip("lights", "write failed", true)
	end
	return true
end

local function stepLabels()
	local ml = WG.MapLabels
	if not (ml and ml.saveProject) then
		sectionSkip("labels", "map labels widget not loaded")
		return true
	end
	local path = sectionPath("labels")
	local n = ml.saveProject(path)
	if not n then
		sectionSkip("labels", "save failed", true)
	elseif n == 0 then
		os.remove(path)
		sectionEmpty("labels", "no comments placed")
	else
		sectionOk("labels", "labels.lua", fileSize(path), n .. " comments")
	end
	return true
end

local function stepStartPos()
	local st = WG.StartPosTool
	if not st then
		sectionSkip("startpos", "startpos tool not loaded")
		sectionSkip("startboxes", "startpos tool not loaded")
		return true
	end
	local state = st.getState()
	if untouched("startpos") or (unseen("startpos") and #state.positions == 0) then
		sectionSkip("startpos", "the saved ones were not loaded, and nothing was placed since")
	elseif st.saveStartPositions(nil, sectionPath("startpos")) then
		sectionOk("startpos", "startpos.lua", fileSize(job.dir .. "startpos.lua"))
	else
		sectionSkip("startpos", "write failed", true)
	end
	if untouched("startboxes") or (unseen("startboxes") and #state.startboxes == 0) then
		sectionSkip("startboxes", "the saved ones were not loaded, and nothing was placed since")
	elseif st.saveStartboxes(nil, sectionPath("startboxes")) then
		sectionOk("startboxes", "startboxes.lua", fileSize(job.dir .. "startboxes.lua"))
	else
		sectionSkip("startboxes", "write failed", true)
	end
	return true
end

local function stepEnvironment()
	local ui = WG.TerraformBrushUI
	if not (ui and ui.buildEnvConfigContent) then
		sectionSkip("environment", "terraform UI not loaded")
		return true
	end
	-- A sky the loaded map ships (maps/...) is gone once the project reopens on a canvas: copy it
	-- into the skybox library, where the reopen and the export look a skybox up by name.
	local sky = ui.getCurrentSkybox and ui.getCurrentSkybox()
	if type(sky) == "string" and sky:find("^maps/") and ui.setCurrentSkybox then
		local lib = "Terraform Brush/SkyBoxes/" .. basename(sky)
		if not fileSize(lib) then
			local data = VFS.LoadFile(sky, VFS.MAP)
			if data then
				Spring.CreateDir("Terraform Brush/SkyBoxes")
				writeFile(lib, data)
			end
		end
		if fileSize(lib) then
			ui.setCurrentSkybox(lib)
		end
	end
	local content = ui.buildEnvConfigContent({ nodate = true })
	if type(content) ~= "string" then
		sectionSkip("environment", "snapshot failed", true)
		return true
	end
	content = MapExport.carryKeys(content, loadCarry.env)
	local bytes = writeFile(sectionPath("environment"), content)
	if bytes then
		sectionOk("environment", "environment.lua", bytes)
	else
		sectionSkip("environment", "write failed", true)
	end
	return true
end

local function stepWeather()
	local wb = WG.WeatherBrush
	if not (wb and wb.getPersistentSpawners) then
		sectionSkip("weather", "weather brush not loaded")
		return true
	end
	if untouched("weather") then
		sectionSkip("weather", "the saved weather was not loaded, and none was placed since")
		return true
	end
	local spawners = wb.getPersistentSpawners()
	if #spawners == 0 then
		sectionEmpty("weather", "no persistent weather spawners")
		return true
	end
	-- Absolute frame fields are session-local; persist the configured lifetime in
	-- seconds (-1 = permanent) and rebase at load. Not the time left: that shrinks
	-- by however long the session ran, on every save.
	local now = Spring.GetGameFrame()
	local gameSpeed = Game.gameSpeed or 30
	local format = string.format
	-- Serialize each spawner to its full text block, then sort the blocks:
	-- lexicographic order over ALL fields is a total order, so ties in any
	-- individual field cannot flip entries between sessions.
	local blocks = {}
	for _, s in ipairs(spawners) do
		local persistence = -1
		if s.durationS then
			persistence = math.max(1, math.floor(s.durationS + 0.5))
		elseif s.expireFrame then
			-- an older weather widget without durationS: the time left is all there is
			persistence = math.max(1, math.floor((s.expireFrame - now) / gameSpeed + 0.5))
		end
		local cegParts = {}
		for i = 1, #s.cegs do
			cegParts[i] = format("%q", s.cegs[i])
		end
		blocks[#blocks + 1] = table.concat({
			"\t\t{",
			format("\t\t\tx = %s, z = %s,", fmtNum(s.x), fmtNum(s.z)),
			"\t\t\tcegs = { " .. table.concat(cegParts, ", ") .. " },",
			format("\t\t\tradius = %s,", fmtNum(s.radius)),
			format("\t\t\tcount = %d,", s.count),
			format("\t\t\tshape = %q,", s.shape or "circle"),
			format("\t\t\tangleDeg = %s,", fmtNum(s.angleDeg or 0)),
			format("\t\t\tlengthScale = %s,", fmtNum(s.lengthScale or 1)),
			format("\t\t\taltitude = %s,", fmtNum(s.altitude or 0)),
			format("\t\t\tinterval = %d,", s.interval),
			format("\t\t\trefreshInterval = %d,", s.refreshInterval),
			format("\t\t\tpersistence = %d,", persistence),
			"\t\t},",
		}, "\n")
	end
	table.sort(blocks)
	local lines = {
		"return {",
		"\tversion = 1,",
		"\tspawners = {",
	}
	for _, b in ipairs(blocks) do
		lines[#lines + 1] = b
	end
	lines[#lines + 1] = "\t},"
	lines[#lines + 1] = "}"
	local bytes = writeFile(sectionPath("weather"), table.concat(lines, "\n"))
	if bytes then
		sectionOk("weather", "weather.lua", bytes, #spawners .. " spawners")
	else
		sectionSkip("weather", "write failed", true)
	end
	return true
end

-- The map edge extension's look, when the widget can hand it over. The map pins its style
-- (mapconfig/edge_extension.lua in an export); without the section the widget keeps its own.
local function stepEdgeExtension()
	---@type table?
	local ee = WG.mapedgeextension
	if not (ee and ee.getProjectSettings) then
		sectionSkip("edge_extension", "edge extension widget has no project settings")
		return true
	end
	local settings = ee.getProjectSettings()
	if type(settings) ~= "table" or next(settings) == nil then
		sectionEmpty("edge_extension", "no settings")
		return true
	end
	local path = sectionPath("edge_extension")
	local bytes = writeFile(path, "return " .. MapExport.serialize(settings) .. "\n")
	if bytes then
		sectionOk("edge_extension", "edge_extension.lua", bytes)
	else
		sectionSkip("edge_extension", "write failed", true)
	end
	return true
end

local function stepGrass()
	local api = WG.grassgl4
	if not api then
		sectionSkip("grass", "grass widget not loaded")
		return true
	end
	if untouched("grass") then
		sectionSkip("grass", "the saved grass was not loaded, and none was painted since")
		return true
	end
	if not (api.hasGrass and api.hasGrass()) then
		sectionEmpty("grass", "no grass on map")
		return true
	end
	local tgaPath = sectionPath("grass")
	if not api.saveGrassTGA(tgaPath) then
		sectionSkip("grass", "TGA write failed", true)
		return true
	end
	api.saveGrassConfig(job.dir .. "grass_config.lua", { nodate = true })
	local cfg = api.getConfig and api.getConfig() or {}
	sectionOk("grass", "grass_dist.tga", fileSize(tgaPath), "patchResolution " .. tostring(cfg.patchResolution))
	job.grassPatchResolution = cfg.patchResolution
	return true
end

-- Read a live engine texture into a PNG (needs GL: the save pump runs in
-- DrawScreenPost). Alpha is kept: DNTS normal alpha is the diffuse-blend weight.
local function captureLiveTexture(texName, destPath)
	local info = gl.TextureInfo(texName)
	if not (info and info.xsize and info.xsize > 1) then
		return nil
	end
	local w, h = info.xsize, info.ysize
	local fbo = gl.CreateTexture(w, h, {
		border = false,
		min_filter = GL.NEAREST,
		mag_filter = GL.NEAREST,
		wrap_s = GL.CLAMP_TO_EDGE,
		wrap_t = GL.CLAMP_TO_EDGE,
		fbo = true,
	})
	if not fbo then
		return nil
	end
	---@type boolean?
	local ok
	gl.RenderToTexture(fbo, function()
		gl.Blending(false)
		gl.Texture(0, texName)
		gl.TexRect(-1, -1, 1, 1, 0, 0, 1, 1)
		gl.Texture(0, false)
		gl.Blending(true)
		ok = gl.SaveImage(0, 0, w, h, destPath, { yflip = false, alpha = true })
	end)
	gl.DeleteTexture(fbo)
	return ok and true or false
end

local function stepAssets()
	local mo = job.mapOptions
	-- DNTS set: copy the resolved textures INTO the project (libraries mutate
	-- over months; projects must stay self-contained) and record the resolved
	-- scales/mults so load does not depend on the library.
	---@type MapProjectDntsRecord?
	local dnts = nil
	local seenSource = {} -- dest name -> source path (detects basename collisions across sets)
	for ch = 1, 4 do
		local tex = mo["blank_map_splatdetailnormaltex" .. ch]
		if tex and tex ~= "" then
			dnts = dnts or { textures = {}, scales = {}, mults = {} }
			local name = basename(tex)
			if seenSource[name] and seenSource[name] ~= tex then
				-- Same filename from a different source: keep both, disambiguated
				name = "ch" .. ch .. "_" .. name
			end
			if not seenSource[name] then
				seenSource[name] = tex
				local data = VFS.LoadFile(tex, VFS.RAW_FIRST)
				if not data then
					-- The VFS cannot see a folder created this session (a project
					-- moved or downloaded since the game started), but the file is
					-- there: the engine is drawing it. Raw io reads it.
					local f = io.open(tex, "rb")
					if f then
						data = f:read("*a")
						f:close()
					end
				end
				if not data then
					-- The session references the texture where its project was when
					-- the game started; a rename or a move since then took the file
					-- with it. Look where the open project is now, then in this
					-- project's own copy from an earlier save.
					local candidates = {}
					if currentSlug then
						candidates[#candidates + 1] = PROJECTS_DIR .. currentSlug .. "/assets/dnts/" .. name
					end
					candidates[#candidates + 1] = job.dir .. "assets/dnts/" .. name
					for _, candidate in ipairs(candidates) do
						if candidate ~= tex then
							local f = io.open(candidate, "rb")
							if f then
								data = f:read("*a")
								f:close()
								if data and #data > 0 then
									break
								end
								data = nil
							end
						end
					end
				end
				if data then
					writeFile(job.dir .. "assets/dnts/" .. name, data)
				else
					warn("DNTS texture not readable, not copied: " .. tex)
				end
			end
			dnts.textures[ch] = "assets/dnts/" .. name
			dnts.scales[ch] = tonumber(mo["blank_map_splattexscale" .. ch]) or 0
			dnts.mults[ch] = tonumber(mo["blank_map_splattexmult" .. ch]) or 0
		end
	end
	if dnts then
		dnts.diffuse_alpha = tonumber(mo.blank_map_splatdetailnormaldiffusealpha) or 1
		-- Provenance: the library set folder name, if the path reveals one
		local firstTex = mo.blank_map_splatdetailnormaltex1 or ""
		dnts.set = firstTex:match("([^/\\]+)[/\\][^/\\]+$")
	end

	-- Compiled maps have no blank_map_splat* options (their splat setup is in
	-- mapinfo), so capture the live engine textures: without a dnts record their
	-- splat section cannot load on the blank canvas.
	if not dnts then
		local scR, scG, scB, scA = gl.GetMapRendering("splatTexScales")
		local muR, muG, muB, muA = gl.GetMapRendering("splatTexMults")
		local scales = { scR, scG, scB, scA }
		local mults = { muR, muG, muB, muA }
		for ch = 1, 4 do
			local name = "capture_normals" .. ch .. ".png"
			if captureLiveTexture("$ssmf_splat_normals:" .. (ch - 1), job.dir .. "assets/dnts/" .. name) then
				dnts = dnts or { textures = {}, scales = {}, mults = {} }
				---@cast dnts MapProjectDntsRecord
				dnts.textures[ch] = "assets/dnts/" .. name
				dnts.scales[ch] = tonumber(scales[ch]) or 0
				dnts.mults[ch] = tonumber(mults[ch]) or 0
			end
		end
		-- SSMF maps may modulate a grayscale detail texture instead of or beside
		-- DNTS normals: capture it too. Skip the placeholder a canvas without DNTS
		-- names (buildBlankMapStartScript): the next open names it again.
		local placeholderDetail = mo.blank_map_splatdetailtex == "tf_no_splat_detail.png"
		if
			not placeholderDetail
			and captureLiveTexture("$ssmf_splat_detail", job.dir .. "assets/dnts/capture_detail.png")
		then
			dnts = dnts or { textures = {}, scales = scales, mults = mults }
			---@cast dnts MapProjectDntsRecord
			dnts.detail = "assets/dnts/capture_detail.png"
		end
		---@cast dnts MapProjectDntsRecord?
		if dnts then
			dnts.set = "live-capture"
			dnts.diffuse_alpha = gl.GetMapRendering("splatDetailNormalDiffuseAlpha") and 1 or 0
		elseif findSection("splat") and not placeholderDetail then
			warn(
				"map has a splat distribution but no capturable splat textures — splat.png may not load onto a blank canvas"
			)
		end
	end
	job.dnts = dnts

	-- Decal captures: copy captures REFERENCED by this project's placements into
	-- the project so they survive archive resets. Reference check is a substring
	-- match of the capture name against the serialized decals.lua (placement tex
	-- strings carry the capture name). Install state is whether the capture also
	-- lives in the game archive's decal atlas source.
	job.assetDecals = {}
	---@type string?
	local decalsContent = nil
	do
		local f = io.open(job.dir .. "decals.lua", "rb")
		if f then
			decalsContent = f:read("*a")
			f:close()
		end
	end
	if decalsContent then
		local captures = VFS.DirList("LuaUI/Cache/decal_captures/", "*.png", VFS.RAW) or {}
		for _, path in ipairs(captures) do
			local name = basename(path)
			local nameNoExt = name:gsub("%.png$", "")
			if decalsContent:find(nameNoExt, 1, true) then
				local data = VFS.LoadFile(path, VFS.RAW_FIRST)
				if data then
					writeFile(job.dir .. "assets/decals/" .. name, data)
					job.assetDecals[#job.assetDecals + 1] = {
						name = nameNoExt,
						file = "assets/decals/" .. name,
						installed = VFS.FileExists("bitmaps/decals/" .. name, VFS.MOD) and true or false,
					}
				end
			end
		end
	end
	table.sort(job.assetDecals, function(a, b)
		return a.name < b.name
	end)
	return true
end

-- What this save did not write: kept as last saved, unless the section is known to be empty.
-- Another project that is saved over loses its sections, but nothing is deleted while this
-- session cannot tell what its own project holds.
local function stepCleanupStale()
	local source = job.source
	local isNew = not (sourceSlug or currentSlug or projectLost) -- a canvas never saved
	local replaces = isNew or (source ~= nil and not source.own)
	-- A transform's staging copy goes with the next start: what stays behind there is copied out.
	local staged = source and not job.autosave and source.dir:find(PROJECTS_DIR .. TRANSFORM_DIR .. "/", 1, true) == 1
	local listed = {}
	local function listReplaced(name)
		if not listed[name] then
			listed[name] = true
			job.replaced[#job.replaced + 1] = name
		end
	end
	if staged and job.diffuseOnDiskUnloaded and findSection("diffuse") then
		if copyDiffuse(job.asidePath .. "transformed-diffuse/") > 0 then
			listReplaced("diffuse")
		end
	end
	for name, files in pairs(SECTION_FILES) do
		if findSection(name) then
			if replaces and unseen(name) and staged then
				Spring.CreateDir(PROJECTS_DIR .. "_replaced")
				for _, file in ipairs(files) do
					copyFile(source.dir .. file, job.asidePath .. "transformed-" .. file)
				end
				listReplaced(name)
			elseif replaces and unseen(name) then
				job.left[#job.left + 1] = name
			end
		elseif name == "minimap" then
			os.remove(job.dir .. files[1]) -- an older picture would show terrain the project no longer has
		elseif not (not job.empty[name] and carrySection(name)) and (replaces or (source and job.empty[name])) then
			preserve(name)
			for _, file in ipairs(files) do
				os.remove(job.dir .. file)
			end
		end
	end
	if not findSection("diffuse") then
		if source and not job.diffuseStateEmpty and source.sections.diffuse then
			diffuseFailSkip("the diffuse step stopped")
		elseif replaces or (source and job.diffuseStateEmpty) then
			preserve("diffuse")
			wipeDiffuse()
		end
	end
	for path, aside in pairs(job.aside) do
		if readFile(path) == readFile(aside.copy) then
			os.remove(aside.copy)
		else
			listReplaced(aside.name)
		end
	end
	table.sort(job.replaced)
	table.sort(job.kept)
	table.sort(job.left)
	return true
end

---@class MapProjectManifest
---@field kind "bar-map-project"
---@field format_version integer
---@field name string
---@field created string date time
---@field modified string date time
---@field game_version string|"unknown"
---@field autosave_of string? Only in autosaves: the project the snapshot belongs to, `""` for a canvas without one.
---@field transform_of string? Only in a map transform's staged copy: the project it opens as.
---@field map MapProjectManifestMap
---@field sections MapProjectManifestSections
---@field assets {decals: {name: string, file: string, installed: boolean}[]}
---@field mission {zones: table, markers: table, placeholders: table, notes: string}

---@class MapProjectManifestMap
---@field size_x integer Map units (even, 2-64)
---@field size_z integer Map units (even, 2-64)
---@field base_height number?
---@field base_color ColorRGBi?
---@field extractor_radius number? mex pull radius (mapinfo extractorRadius); absent = the canvas default
---@field height_range {min: integer, max: integer}?
---@field skybox string?
---@field source_map string|"unknown"
---@field dnts DntsSet? Only present when the map has a splat set.

---@class MapProjectManifestSections
---@field heightmap {file: string, version: 1, bytes: integer}
---@field minimap {file: string, version: 1, bytes: integer, width: integer?, height: integer?}
---@field splat {file: string, version: 1, bytes: integer}
---@field surface {file: string, version: 1, bytes: integer, meta:"surface.lua"}
---@field tileset {file: string, version: 1, bytes: integer}
---@field diffuse {dir: "diffuse/", version: 1, bytes: integer, square_size: integer, squares: integer, full: boolean, channels: string[] }
---@field metal {file: string, version: 1, bytes: integer}
---@field features {file: string, version: 1, bytes: integer}
---@field units {file: string, version: 1, bytes: integer, count: integer?}
---@field decals {file: string, version: 1, bytes: integer}
---@field startpos {file: string, version: 1, bytes: integer}
---@field startboxes {file: string, version: 1, bytes: integer}
---@field lights {file: string, version: 1, bytes: integer}
---@field labels {file: string, version: 1, bytes: integer}
---@field environment {file: string, version: 1, bytes: integer}
---@field weather {file: string, version: 1, bytes: integer}
---@field grass {file: string, version: 1, bytes: integer, patch_resolution: integer?, config: "grass_config.lua"}

local function stepManifest()
	local mo = job.mapOptions
	local prev = job.prev
	local created = (prev and prev.created) or isoNow()
	-- The name is the leaf: the folder is where the project is, not what it is
	-- called. A saved name holding a whole path is corrected on re-save.
	local name = prev and prev.name
	if type(name) ~= "string" or name == "" or name:find("/", 1, true) then
		name = job.slug:match("([^/]+)$") or job.slug
	end

	local lines = {
		"return {",
		'\tkind = "bar-map-project",',
		"\tformat_version = " .. FORMAT_VERSION .. ",",
		string.format("\tname = %q,", name),
		string.format("\tcreated = %q,", created),
		string.format("\tmodified = %q,", isoNow()),
		string.format("\tgame_version = %q,", Game.gameVersion or "unknown"),
		"",
		"\tmap = {",
		string.format("\t\tsize_x = %d, size_z = %d,", Game.mapSizeX / ELMOS_PER_UNIT, Game.mapSizeZ / ELMOS_PER_UNIT),
	}
	if job.autosave then
		-- Which project the snapshot belongs to ("" for a canvas without one):
		-- opening it makes that project the Save target again, and the
		-- Autosaves view labels the row with it.
		table.insert(lines, 5, string.format("\tautosave_of = %q,", currentSlug or ""))
	end
	local function add(line)
		lines[#lines + 1] = line
	end

	local baseHeight = tonumber(mo.blank_map_height)
	if baseHeight then
		add(string.format("\t\tbase_height = %s,", fmtNum(baseHeight)))
	end
	local cr, cg, cb = tonumber(mo.blank_map_color_r), tonumber(mo.blank_map_color_g), tonumber(mo.blank_map_color_b)
	if cr and cg and cb then
		add(string.format("\t\tbase_color = { %s, %s, %s },", fmtNum(cr), fmtNum(cg), fmtNum(cb)))
	end
	-- only an explicit per-map choice: a canvas booted on the engine-default radius (500) reopens on
	-- the canvas default instead of carrying it forward
	local mexRadius = tonumber(mo.blank_map_extractorradius)
	if not mexRadius and not (mo.blank_map_x or mo.blank_map_y) then
		-- a real map (compiled or legacy) declares its own radius in mapinfo: the engine's value is it
		mexRadius = tonumber(Game.extractorRadius)
	end
	if mexRadius then
		add(string.format("\t\textractor_radius = %d,", mexRadius))
	end
	if job.heightRange then
		add(string.format("\t\theight_range = { min = %d, max = %d },", job.heightRange.min, job.heightRange.max))
	end
	-- Prefer the runtime pick from the ENVIRONMENT panel over the skybox the
	-- blank canvas was booted with: SetSkyBoxTexture never touches mapOptions,
	-- so mapOptions alone would round-trip the boot skybox forever.
	local ui = WG.TerraformBrushUI
	local liveSkybox = ui and ui.getCurrentSkybox and ui.getCurrentSkybox() or nil
	local skyboxSrc = (liveSkybox and liveSkybox ~= "" and liveSkybox) or mo.blank_map_skybox
	if skyboxSrc and skyboxSrc ~= "" then
		add(string.format("\t\tskybox = %q,", basename(skyboxSrc)))
	end
	add(string.format("\t\tsource_map = %q,", Game.mapName or "unknown"))
	if job.dnts then
		add("\t\tdnts = {")
		if job.dnts.set then
			add(string.format("\t\t\tset = %q,", job.dnts.set))
		end
		add("\t\t\ttextures = {")
		for ch = 1, 4 do
			if job.dnts.textures[ch] then
				add(string.format("\t\t\t\t[%d] = %q,", ch, job.dnts.textures[ch]))
			end
		end
		add("\t\t\t},")
		if job.dnts.detail then
			add(string.format("\t\t\tdetail = %q,", job.dnts.detail))
		end
		local function quad(name, t, fmt)
			add(
				string.format(
					"\t\t\t%s = { %s, %s, %s, %s },",
					name,
					fmt(t[1] or 0),
					fmt(t[2] or 0),
					fmt(t[3] or 0),
					fmt(t[4] or 0)
				)
			)
		end
		-- Exact: a scale like 1/96 does not fit four decimals
		quad("scales", job.dnts.scales, MapExport.fmtNumber)
		quad("mults", job.dnts.mults, fmtNum)
		add(string.format("\t\t\tdiffuse_alpha = %s,", fmtNum(job.dnts.diffuse_alpha)))
		add("\t\t},")
	end
	add("\t},")
	add("")
	add("\tsections = {")
	-- Fixed emission order (deterministic diffs); only sections actually written.
	local order = {
		"heightmap",
		"minimap",
		"splat",
		"surface",
		"tileset",
		"diffuse",
		"metal",
		"features",
		"units",
		"decals",
		"startpos",
		"startboxes",
		"lights",
		"labels",
		"environment",
		"weather",
		"edge_extension",
		"grass",
	}
	for _, name in ipairs(order) do
		local s = findSection(name)
		if s then
			if name == "diffuse" then
				-- Dir-based section: per-square PNGs, discovered by glob at load.
				local d = job.diffuse or {}
				local chParts = {}
				for i, key in ipairs(d.channels or {}) do
					chParts[i] = string.format("%q", key)
				end
				add(
					string.format(
						'\t\tdiffuse = { dir = "diffuse/", version = 1, bytes = %d, square_size = %d, squares = %d, full = %s, channels = { %s } },',
						s.bytes,
						d.squareSize or 1024,
						d.count or 0,
						tostring(d.full or false),
						table.concat(chParts, ", ")
					)
				)
			else
				local extraFields = ""
				if name == "units" and job.unitsCount then
					extraFields = string.format(" count = %d,", job.unitsCount)
				end
				if name == "surface" then
					extraFields = ' meta = "surface.lua",'
				end
				if name == "minimap" and job.minimapSize then
					extraFields = string.format(" width = %d, height = %d,", job.minimapSize.w, job.minimapSize.h)
				end
				if name == "grass" then
					if job.grassPatchResolution then
						extraFields = string.format(" patch_resolution = %d,", job.grassPatchResolution)
					end
					extraFields = extraFields .. ' config = "grass_config.lua",'
				end
				add(
					string.format(
						"\t\t%s = { file = %q, version = 1, bytes = %d,%s },",
						name,
						s.file,
						s.bytes,
						extraFields
					)
				)
			end
		end
	end
	add("\t},")
	add("")
	add("\tassets = {")
	add("\t\tdecals = {")
	for _, d in ipairs(job.assetDecals or {}) do
		add(string.format("\t\t\t{ name = %q, file = %q, installed = %s },", d.name, d.file, tostring(d.installed)))
	end
	add("\t\t},")
	add("\t},")
	add("")
	add("\t-- Reserved for mission tooling (zones/markers/placeholders); additive only.")
	add("\tmission = {")
	add("\t\tzones = {},")
	add("\t\tmarkers = {},")
	add("\t\tplaceholders = {},")
	add('\t\tnotes = "",')
	add("\t},")
	add("}")
	add("")

	if not prev then
		keepAside("project", "project.lua") -- there, but unreadable
	end
	local bytes = writeFile(job.dir .. "project.lua", table.concat(lines, "\n"))
	if not bytes then
		job.failed = "could not write project.lua (the manifest is the commit marker — this save is INVALID)"
	end
	return true
end

-- Minimap thumbnail for the project browsers. The in-game minimap is $minimap
-- times $shading, so a second pass with a multiply blend reproduces it.
-- $minimap is square whatever the map's proportions, so the thumbnail takes the
-- map's aspect. Blit conventions match captureLiveTexture.
local MINIMAP_LONG_EDGE = 512

local function stepMinimap()
	local info = gl.TextureInfo("$minimap")
	if not (info and (info.xsize or 0) > 1) then
		-- Regenerating after a graphics change, or never drawn this session.
		sectionSkip("minimap", "engine minimap texture not ready")
		return true
	end
	local mapX, mapZ = Game.mapSizeX or 0, Game.mapSizeZ or 0
	if mapX <= 0 or mapZ <= 0 then
		sectionSkip("minimap", "map size unavailable")
		return true
	end
	local w, h = MINIMAP_LONG_EDGE, MINIMAP_LONG_EDGE
	if mapX >= mapZ then
		h = math.max(16, math.floor(MINIMAP_LONG_EDGE * mapZ / mapX + 0.5))
	else
		w = math.max(16, math.floor(MINIMAP_LONG_EDGE * mapX / mapZ + 0.5))
	end
	local fbo = gl.CreateTexture(w, h, {
		border = false,
		min_filter = GL.LINEAR,
		mag_filter = GL.LINEAR,
		wrap_s = GL.CLAMP_TO_EDGE,
		wrap_t = GL.CLAMP_TO_EDGE,
		fbo = true,
	})
	if not fbo then
		sectionSkip("minimap", "could not allocate the thumbnail buffer")
		return true
	end
	local path = job.dir .. "minimap.png"
	---@type boolean?
	local ok
	gl.RenderToTexture(fbo, function()
		gl.Blending(false)
		gl.Texture(0, "$minimap")
		gl.TexRect(-1, -1, 1, 1, 0, 0, 1, 1)
		gl.Texture(0, false)
		local shading = gl.TextureInfo("$shading")
		if shading and (shading.xsize or 0) > 1 then
			-- dst * src: the multiply the minimap shader does.
			gl.Blending(GL.DST_COLOR, GL.ZERO)
			gl.Texture(0, "$shading")
			gl.TexRect(-1, -1, 1, 1, 0, 0, 1, 1)
			gl.Texture(0, false)
		end
		gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
		-- No alpha: this is a picture of the map, and a thumbnail with an alpha
		-- channel would only cost bytes in every project and every upload.
		ok = gl.SaveImage(0, 0, w, h, path, { yflip = false, alpha = false })
	end)
	gl.DeleteTexture(fbo)
	if ok then
		job.minimapSize = { w = w, h = h }
		sectionOk("minimap", "minimap.png", fileSize(path), string.format("%dx%d", w, h))
	else
		sectionSkip("minimap", "write failed", true)
	end
	return true
end

local STEPS = {
	{ name = "prepare", run = stepPrepare },
	{ name = "heightmap", run = stepHeightmap },
	{ name = "minimap", run = stepMinimap },
	{ name = "splat", run = stepSplat },
	{ name = "surface", run = stepSurface },
	{ name = "tileset", run = stepTileset },
	{ name = "diffuse", run = stepDiffuse },
	{ name = "metal", run = stepMetal },
	{ name = "features", run = stepFeatures },
	{ name = "units", run = stepUnits },
	{ name = "decals", run = stepDecals },
	{ name = "lights", run = stepLights },
	{ name = "labels", run = stepLabels },
	{ name = "startpos", run = stepStartPos },
	{ name = "environment", run = stepEnvironment },
	{ name = "weather", run = stepWeather },
	{ name = "edge_extension", run = stepEdgeExtension },
	{ name = "grass", run = stepGrass },
	{ name = "cleanup", run = stepCleanupStale }, -- before assets: they follow the decals the project ends up with
	{ name = "assets", run = stepAssets },
	{ name = "manifest", run = stepManifest },
}

----------------------------------------------------------------
-- Job control
----------------------------------------------------------------

local function finishSave()
	-- The returned receipt belongs to THIS job, unlike an idle flag or old manifest.
	job.result.done = true
	job.result.ok = not job.failed
	job.result.uploadReady = not job.failed and not job.uploadBlocked and findSection("heightmap") ~= nil
	job.result.kept = job.kept
	job.result.replaced = job.replaced
	job.result.left = job.left
	job.result.missed = {}
	for _, s in ipairs(job.skipped) do
		if s.failed and not findSection(s.name) then
			table.insert(job.result.missed, s.name)
		end
	end
	if job.internal then
		-- neither receipt: the transform holds its own
	elseif job.autosave then
		lastAutosaveInfo = job.result
	else
		lastSaveInfo = job.result
	end
	if job.failed then
		echoP(
			(
				job.autosave and "AUTOSAVE FAILED for '"
				or (job.internal and "STAGING FAILED for '" or "SAVE FAILED for project '")
			)
				.. job.slug
				.. "': "
				.. job.failed
		)
		job = nil
		return
	end
	-- Any finished save, either kind, starts the autosave interval over.
	autosaveNextAt = os.clock() + (tonumber(autosaveCfg.minutes) or 10) * 60
	if job.internal then
		-- The staging copy is not even a snapshot the user can open: it leaves
		-- no trace at all.
		echoP("staged the session at " .. job.dir)
	elseif job.autosave then
		-- A snapshot changes nothing about the session: the project is still
		-- the Save target and its unsaved changes are still unsaved.
		echoP("autosaved to " .. job.dir)
		autosaveJournal[#autosaveJournal + 1] = job.slug
		autosavePruneAt = os.clock() + 2
	else
		echoP("saved project '" .. job.slug .. "' to " .. job.dir)
		currentSlug = job.slug
		sourceSlug = job.slug
		for _, s in ipairs(job.sections) do
			if not (s.carried or s.partial) then
				markSeen(s.name)
			end
		end
		dirtyCount = 0
		autosaveDirtyMark = 0
		dirtyGraceUntil = os.clock() + 2
		touchRecent(currentSlug)
	end
	for _, s in ipairs(job.skipped) do
		echoP(string.format("  %-12s skipped: %s", s.name, s.reason))
	end
	if #job.kept > 0 then
		echoP("  kept as last saved: " .. table.concat(job.kept, ", "))
	end
	if #job.replaced > 0 then
		echoP("  older files of " .. table.concat(job.replaced, ", ") .. " are at " .. job.asidePath .. "*")
	end
	if #job.left > 0 then
		echoP("  not loaded, so only in " .. job.source.dir .. ": the earlier " .. table.concat(job.left, ", "))
	end
	if #job.warnings > 0 then
		echoP(#job.warnings .. " warning(s) above")
	end
	job = nil
end

-- opts.saveUnits: record the unit loadout (position/team of every unit) into
-- units.lua so a loaded project restores the drafted mission state.
-- Returns accepted, receipt; receipt gains done/ok/uploadReady at completion.
local function startSave(slug, opts)
	if mapLibrary and mapLibrary.isBusy() then
		echoP("cannot save while the map library is transferring a project")
		return false
	end
	if job then
		echoP("a save is already running")
		return false
	end
	if loadJob then
		echoP("cannot save while a project load is running")
		return false
	end
	local ok, err = validateSlug(slug)
	if not ok then
		echoP("cannot save: " .. err)
		return false
	end
	slug = ok
	-- Windows folders ignore case: another spelling of the open project is still that project.
	for _, open in pairs({ current = currentSlug, source = sourceSlug }) do
		if slug:lower() == open:lower() then
			slug = open
		end
	end
	if not heightmapPNG then
		heightmapPNG = require("luaui/Widgets/cmd_terraform_brush_png")
	end
	job = {
		slug = slug,
		result = { slug = slug, done = false },
		dir = PROJECTS_DIR .. slug .. "/",
		step = 1,
		cursor = {},
		sections = {},
		skipped = {},
		-- "." cannot be in a slug, so Team Sync's own copies there never match (and prune) these
		asidePath = PROJECTS_DIR .. "_replaced/saved." .. slug:gsub("/", "__") .. os.date("-%Y%m%d%H%M%S-"),
		aside = {},
		empty = {},
		kept = {},
		replaced = {},
		left = {},
		warnings = {},
		saveUnits = (opts and opts.saveUnits) and true or false,
		autosave = (opts and opts.autosave) and true or false,
		-- Scratch capture for the map transform: a real save of every section,
		-- but not the session's business. It must not become the Save target,
		-- enter the recent list, or clear the unsaved-changes count.
		internal = (opts and opts.internal) and true or false,
	}
	return true, job.result
end

-- Does a project folder with a readable manifest exist? (UI overwrite guard:
-- Save As over an existing project asks for a second click first.)
local function projectExists(slug)
	local ok = validateSlug(slug)
	if not ok then
		return false
	end
	return readPrevManifest(PROJECTS_DIR .. ok .. "/") ~= nil
end

-- Does a saved project include a units section? (UI confirm guard: warns
-- before a toggle-off re-save silently drops a previously saved loadout.)
local function projectHasUnits(slug)
	local ok = validateSlug(slug)
	if not ok then
		return false
	end
	local manifest = readPrevManifest(PROJECTS_DIR .. ok .. "/")
	return (manifest and manifest.sections and manifest.sections.units) and true or false
end

-- One Open Project row. `folder` is the slug's parent path ("" at the root);
-- `last_touched` comes from the recent-projects journal (nil when never
-- opened or saved through this widget).
local function projectEntry(slug, manifest, touchedAt)
	local m = manifest.map or {}
	-- A saved name that carries a path lists by its leaf like every other project.
	local name = manifest.name
	if type(name) ~= "string" or name == "" or name:find("/", 1, true) then
		name = slug:match("([^/]+)$") or slug
	end
	return {
		slug = slug,
		folder = slug:match("^(.*)/[^/]+$") or "",
		name = name,
		size_x = tonumber(m.size_x),
		size_z = tonumber(m.size_z),
		created = manifest.created,
		modified = manifest.modified or manifest.created,
		last_touched = touchedAt,
		format_version = tonumber(manifest.format_version),
	}
end

-- One project's listing entry from its manifest (raw io), or nil. VFS.SubDirs
-- cannot see folders created this session and a download is not in the recent
-- journal, so callers that know the slug ask here.
local function describeProject(slug)
	local ok = validateSlug(slug)
	if not ok then
		return nil
	end
	local manifest = readPrevManifest(PROJECTS_DIR .. ok .. "/")
	if not manifest or manifest.kind ~= "bar-map-project" then
		return nil
	end
	return projectEntry(ok, manifest, nil)
end

-- Folder walk for the listing, MAX_SLUG_DEPTH deep: a folder with project.lua
-- is a project and is not descended into; one without is a container. Hidden
-- folders (".git" in a cloned repository) and names validateSlug rejects are
-- skipped.
local function walkProjects(rel, depth, out, seen, touchedAt)
	local dirs = VFS.SubDirs(PROJECTS_DIR .. (rel ~= "" and (rel .. "/") or ""), "*", VFS.RAW) or {}
	for _, d in ipairs(dirs) do
		local seg = d:match("([^/\\]+)[/\\]*$")
		-- _replaced holds the copies a Team Sync download replaced (newest
		-- three per project), kept for a hand recovery; they are not projects.
		-- _autosave holds the timed snapshots, listed by their own view.
		-- _transform is the map transform's scratch space, alive for one restart.
		if seg and seg:sub(1, 1) ~= "." and seg ~= "_replaced" and seg ~= AUTOSAVE_DIR and seg ~= TRANSFORM_DIR then
			local slug = rel == "" and seg or (rel .. "/" .. seg)
			if validateSlug(slug) then
				local manifest = readPrevManifest(PROJECTS_DIR .. slug .. "/")
				if manifest and manifest.kind == "bar-map-project" then
					seen[slug] = true
					out[#out + 1] = projectEntry(slug, manifest, touchedAt[slug])
				elseif not manifest and depth < MAX_SLUG_DEPTH then
					walkProjects(slug, depth + 1, out, seen, touchedAt)
				end
			end
		end
	end
end

-- Projects with manifest details for the Open Project dialog. VFS.SubDirs walks
-- the folders, manifests are read with raw io, and the recent journal adds
-- projects the VFS snapshot misses (folders created this session). Sorted
-- newest-modified first; the dialog re-sorts.
local function listProjectsDetailed()
	local out, seen, touchedAt = {}, {}, {}
	local recent = readRecent()
	for _, e in ipairs(recent) do
		touchedAt[e.slug] = e.at
	end
	walkProjects("", 1, out, seen, touchedAt)
	for _, e in ipairs(recent) do
		if not seen[e.slug] then
			local manifest = readPrevManifest(PROJECTS_DIR .. e.slug .. "/")
			if manifest and manifest.kind == "bar-map-project" then
				seen[e.slug] = true
				out[#out + 1] = projectEntry(e.slug, manifest, e.at)
			end
		end
	end
	table.sort(out, function(a, b)
		if (a.modified or "") ~= (b.modified or "") then
			return (a.modified or "") > (b.modified or "")
		end
		return a.slug < b.slug
	end)
	return out
end

local function listProjects()
	local found = listProjectsDetailed()
	for _, p in ipairs(found) do
		echoP(
			string.format(
				"  %-24s %sx%s  modified %s",
				p.slug,
				tostring(p.size_x),
				tostring(p.size_z),
				tostring(p.modified)
			)
		)
	end
	if #found == 0 then
		echoP("no projects in " .. PROJECTS_DIR)
	end
	return #found
end

-- Delete a project folder. validateSlug admits only letter/digit/space/_/-
-- segments, so the target is always under PROJECTS_DIR, and a readable manifest
-- is required. Parent folders are left alone. The manifest goes first so a
-- locked file leaves a folder that no longer lists, not a half-deleted project.
local function deleteProject(slug)
	if mapLibrary and mapLibrary.isBusy() then
		echoP("cannot delete while the map library is transferring a project")
		return false
	end
	if job then
		echoP("cannot delete a project while a save is running")
		return false
	end
	if loadJob then
		echoP("cannot delete a project while a load is running")
		return false
	end
	local ok, err = validateSlug(slug)
	if not ok then
		echoP("cannot delete: " .. err)
		return false
	end
	slug = ok
	local dir = PROJECTS_DIR .. slug .. "/"
	if not readPrevManifest(dir) then
		echoP("cannot delete '" .. slug .. "': no readable project.lua in " .. dir)
		return false
	end
	local removed, failed = 0, 0
	if os.remove(dir .. "project.lua") then
		removed = removed + 1
	else
		failed = failed + 1
	end
	for _, path in ipairs(VFS.DirList(dir, "*", VFS.RAW, true) or {}) do
		if os.remove(path) then
			removed = removed + 1
		else
			failed = failed + 1
		end
	end
	-- Deepest first, otherwise a parent is still non-empty when we reach it.
	local subs = VFS.SubDirs(dir, "*", VFS.RAW, true) or {}
	table.sort(subs, function(a, b)
		return #a > #b
	end)
	subs[#subs + 1] = dir
	for _, d in ipairs(subs) do
		os.remove((d:gsub("[/\\]+$", "")))
	end
	-- Leftovers are inert: without project.lua the folder no longer lists, so
	-- report and move on rather than failing the delete.
	if failed > 0 then
		echoP(
			string.format(
				"deleted '%s' (%d files, %d could not be removed — folder may linger in %s)",
				slug,
				removed,
				failed,
				PROJECTS_DIR
			)
		)
	else
		echoP(string.format("deleted project '%s' (%d files)", slug, removed))
	end
	-- The session's Save target is gone; the next Save must ask for a name.
	if currentSlug == slug then
		currentSlug = nil
	end
	return true
end

-- Remove both transform scratch projects and their folder. The browser never
-- shows them, so nothing asks. Runs from Initialize when no load is pending; a
-- new transform wipes its own folders as it starts.
local function clearTransformStaging()
	local removed = 0
	for _, leaf in ipairs({ "source", "staged" }) do
		local slug = TRANSFORM_DIR .. "/" .. leaf
		if readPrevManifest(PROJECTS_DIR .. slug .. "/") and deleteProject(slug) then
			removed = removed + 1
		end
	end
	os.remove(PROJECTS_DIR .. TRANSFORM_DIR)
	return removed
end

-- Delete a folder under MapProjects/ and every project inside it (the browser
-- asks twice). Each project goes through deleteProject's guards, and folders are
-- removed only once empty, so anything unexpected inside stays.
local function deleteFolder(path)
	if mapLibrary and mapLibrary.isBusy() then
		echoP("cannot delete while the map library is transferring a project")
		return false
	end
	if job or loadJob then
		echoP("cannot delete a folder while a save or load is running")
		return false
	end
	local folder, err = validateSlug(path)
	if not folder then
		echoP("cannot delete: " .. tostring(err))
		return false
	end
	local dir = PROJECTS_DIR .. folder .. "/"
	if readPrevManifest(dir) then
		echoP("'" .. folder .. "' is a project, not a folder")
		return false
	end
	local inside = {}
	for _, p in ipairs(listProjectsDetailed()) do
		if p.slug:sub(1, #folder + 1) == (folder .. "/") then
			inside[#inside + 1] = p.slug
		end
	end
	-- Deepest first: a nested project has to go before the folder holding it.
	table.sort(inside, function(a, b)
		return #a > #b
	end)
	local removed = 0
	for _, slug in ipairs(inside) do
		if deleteProject(slug) then
			removed = removed + 1
		end
	end
	if removed < #inside then
		echoP(string.format("deleted %d of %d projects in '%s'; folder kept", removed, #inside, folder))
		return false
	end
	-- Now the empty folders, deepest first. os.remove refuses a non-empty
	-- directory, which is the guard: anything still in there stays.
	local subs = VFS.SubDirs(dir, "*", VFS.RAW, true) or {}
	table.sort(subs, function(a, b)
		return #a > #b
	end)
	subs[#subs + 1] = dir
	for _, d in ipairs(subs) do
		os.remove((d:gsub("[/\\]+$", "")))
	end
	echoP(string.format("deleted folder '%s' (%d project%s)", folder, removed, removed == 1 and "" or "s"))
	return true
end

-- Move a project to another folder under MapProjects/ (browser drag and drop).
-- Both ends pass validateSlug, the source needs a readable manifest and the
-- destination must not exist. os.rename where the filesystem allows it; the copy
-- fallback deletes the source only after every file is written.
local function moveProject(slug, target)
	if mapLibrary and mapLibrary.isBusy() then
		echoP("cannot move while the map library is transferring a project")
		return false
	end
	if job or loadJob then
		echoP("cannot move a project while a save or load is running")
		return false
	end
	local from, fromErr = validateSlug(slug)
	if not from then
		echoP("cannot move: " .. tostring(fromErr))
		return false
	end
	local to, toErr = validateSlug(target)
	if not to then
		echoP("cannot move: " .. tostring(toErr))
		return false
	end
	if from == to then
		return false
	end
	-- A project cannot be moved inside itself.
	if to:sub(1, #from + 1) == (from .. "/") then
		echoP("cannot move '" .. from .. "' into itself")
		return false
	end
	local fromDir = PROJECTS_DIR .. from .. "/"
	local toDir = PROJECTS_DIR .. to .. "/"
	if not readPrevManifest(fromDir) then
		echoP("cannot move '" .. from .. "': no readable project.lua in " .. fromDir)
		return false
	end
	if readPrevManifest(toDir) then
		echoP("cannot move: '" .. to .. "' already exists")
		return false
	end
	-- Parent folders first: CreateDir makes one level at a time.
	local walked = PROJECTS_DIR:gsub("/+$", "")
	for segment in to:gmatch("[^/]+") do
		walked = walked .. "/" .. segment
		Spring.CreateDir(walked)
	end
	local renamed = false
	pcall(function()
		renamed = os.rename(fromDir:gsub("/+$", ""), toDir:gsub("/+$", "")) and true or false
	end)
	if not renamed then
		-- Copy every file across, then take the source down the way delete does.
		local files = VFS.DirList(fromDir, "*", VFS.RAW, true) or {}
		files[#files + 1] = fromDir .. "project.lua"
		local copied, seen, written = 0, {}, {}
		for _, path in ipairs(files) do
			local rel = path:gsub("\\", "/"):sub(#fromDir + 1)
			if rel ~= "" and not seen[rel] then
				seen[rel] = true
				local input = io.open(path, "rb")
				if input then
					local data = input:read("*a")
					input:close()
					local sub = rel:match("^(.*)/[^/]+$")
					if sub then
						local dir = toDir:gsub("/+$", "")
						for segment in sub:gmatch("[^/]+") do
							dir = dir .. "/" .. segment
							Spring.CreateDir(dir)
						end
					end
					local output = io.open(toDir .. rel, "wb")
					if not output then
						echoP("cannot move '" .. from .. "': could not write " .. toDir .. rel)
						-- Take the half-made copy back out: it does not list without
						-- project.lua, but its files would block the next move here.
						for _, done in ipairs(written) do
							os.remove(done)
						end
						return false
					end
					output:write(data)
					output:close()
					written[#written + 1] = toDir .. rel
					copied = copied + 1
				end
			end
		end
		if copied == 0 then
			echoP("cannot move '" .. from .. "': nothing could be read from " .. fromDir)
			return false
		end
		-- The copy is complete, so the source can go. Leftovers are inert: a
		-- folder without project.lua no longer lists.
		os.remove(fromDir .. "project.lua")
		for _, path in ipairs(VFS.DirList(fromDir, "*", VFS.RAW, true) or {}) do
			os.remove(path)
		end
		local subs = VFS.SubDirs(fromDir, "*", VFS.RAW, true) or {}
		table.sort(subs, function(a, b)
			return #a > #b
		end)
		subs[#subs + 1] = fromDir
		for _, d in ipairs(subs) do
			os.remove((d:gsub("[/\\]+$", "")))
		end
	end
	if currentSlug == from then
		currentSlug = to
	end
	if sourceSlug == from then
		sourceSlug = to
	end
	-- The journal addresses projects by slug, so the entry has to follow.
	local kept = {}
	for _, e in ipairs(readRecent()) do
		kept[#kept + 1] = { slug = e.slug == from and to or e.slug, at = e.at }
	end
	local parts = { "-- Recently opened or saved map projects, newest first (Terraform Brush).", "return {" }
	for _, e in ipairs(kept) do
		parts[#parts + 1] = string.format("\t{ slug = %q, at = %q },", e.slug, e.at)
	end
	parts[#parts + 1] = "}"
	Spring.CreateDir("Terraform Brush")
	writeFile(RECENT_PATH, table.concat(parts, "\n") .. "\n")
	echoP(string.format("moved project '%s' to '%s'%s", from, to, renamed and "" or " (copied)"))
	return true
end

-- Rename a project in place: a move within its own folder, and the
-- manifest's name follows, since that is what the browser shows. Returns
-- true and the new slug.
local function renameProject(slug, newLeaf)
	local ok = validateSlug(slug)
	if not ok then
		echoP("cannot rename: bad project path")
		return false
	end
	local leaf = tostring(newLeaf or ""):gsub("^%s+", ""):gsub("%s+$", "")
	if leaf == "" or leaf:find("[/\\]") then
		echoP("cannot rename: the new name must be a single name, not a path")
		return false
	end
	local folder = ok:match("^(.*)/[^/]+$")
	local target = validateSlug((folder and (folder .. "/") or "") .. leaf)
	if not target then
		echoP("cannot rename: '" .. leaf .. "' is not a valid project name")
		return false
	end
	if target == ok then
		return true, target
	end
	if not moveProject(ok, target) then
		return false
	end
	local path = PROJECTS_DIR .. target .. "/project.lua"
	local f = io.open(path, "rb")
	if f then
		local text = f:read("*a")
		f:close()
		-- The name line stepManifest writes; the charset validateSlug allows
		-- has no quotes, so the balanced match is exact.
		local patched, n = text:gsub('\n\tname = %b"",', "\n\tname = " .. string.format("%q", leaf) .. ",", 1)
		if n == 1 then
			local out = io.open(path, "wb")
			if out then
				out:write(patched)
				out:close()
			end
		end
	end
	return true, target
end

----------------------------------------------------------------
-- Autosave
----------------------------------------------------------------

local function configureAutosave(cfg)
	cfg = cfg or {}
	local wasMinutes = autosaveCfg.minutes
	autosaveCfg.enabled = cfg.enabled ~= false
	autosaveCfg.minutes = math.max(1, math.floor(tonumber(cfg.minutes) or 10))
	autosaveCfg.keepDays = math.max(0, tonumber(cfg.keepDays) or 3)
	autosaveCfg.keepLatestDays = math.max(autosaveCfg.keepDays, tonumber(cfg.keepLatestDays) or 10)
	if autosaveCfg.minutes ~= wasMinutes then
		autosaveNextAt = os.clock() + autosaveCfg.minutes * 60
	end
end

-- <project>-YYYYMMDDHHMM -> the project part and the stamp as os.time (local
-- time, the way it was written). nil for a folder that is not one of ours.
local function parseAutosaveLeaf(leaf)
	local base, y, mo, d, h, mi = tostring(leaf):match("^(.+)%-(%d%d%d%d)(%d%d)(%d%d)(%d%d)(%d%d)$")
	if not base then
		return nil
	end
	local stamp = os.time({
		year = tonumber(y) or 0,
		month = tonumber(mo) or 0,
		day = tonumber(d) or 0,
		hour = tonumber(h) or 0,
		min = tonumber(mi) or 0,
		sec = 0,
	})
	return base, stamp
end

-- Every snapshot on disk, newest first: the folder walk plus this session's
-- own writes, whose folders VFS.SubDirs cannot see yet. Entries are shaped
-- like listDetailed's, flat (folder ""), plus the autosave fields.
local function listAutosaves()
	local out, seen = {}, {}
	local function take(slug)
		if seen[slug] then
			return
		end
		local manifest = readPrevManifest(PROJECTS_DIR .. slug .. "/")
		if not manifest or manifest.kind ~= "bar-map-project" then
			return
		end
		seen[slug] = true
		local p = projectEntry(slug, manifest, nil)
		local base, stamp = parseAutosaveLeaf(slug:match("([^/]+)$") or slug)
		out[#out + 1] = {
			slug = p.slug,
			folder = "",
			name = p.name,
			size_x = p.size_x,
			size_z = p.size_z,
			created = p.created,
			modified = p.modified,
			format_version = p.format_version,
			autosave = true,
			autosave_of = type(manifest.autosave_of) == "string" and manifest.autosave_of or "",
			autosave_base = base or p.name,
			autosave_stamp = stamp or 0,
		}
	end
	for _, d in ipairs(VFS.SubDirs(PROJECTS_DIR .. AUTOSAVE_DIR .. "/", "*", VFS.RAW) or {}) do
		local seg = d:match("([^/\\]+)[/\\]*$")
		if seg and validateSlug(AUTOSAVE_DIR .. "/" .. seg) then
			take(AUTOSAVE_DIR .. "/" .. seg)
		end
	end
	for _, slug in ipairs(autosaveJournal) do
		take(slug)
	end
	table.sort(out, function(a, b)
		if a.autosave_stamp ~= b.autosave_stamp then
			return a.autosave_stamp > b.autosave_stamp
		end
		return a.slug < b.slug
	end)
	return out
end

-- Which snapshots to delete: older than keepDays, except the newest of each
-- project, which lives keepLatestDays. Pure, so the spec can pin it down.
local function autosavePrunePlan(entries, now, keepDays, keepLatestDays)
	---@type table<string, number>
	local newestStamp = {}
	---@type table<string, string>
	local newestSlug = {}
	for _, e in ipairs(entries) do
		local base = tostring(e.autosave_base or "")
		local stamp = tonumber(e.autosave_stamp) or 0
		if stamp >= (newestStamp[base] or 0) then
			newestStamp[base] = stamp
			newestSlug[base] = e.slug
		end
	end
	local doomed = {}
	for _, e in ipairs(entries) do
		local base = tostring(e.autosave_base or "")
		local limit = (newestSlug[base] == e.slug) and keepLatestDays or keepDays
		if now - (tonumber(e.autosave_stamp) or 0) > limit * 86400 then
			doomed[#doomed + 1] = e.slug
		end
	end
	return doomed
end

-- Deletes what the plan says, through deleteProject's guards. Never the
-- snapshot this session was opened from, never while a save or load runs.
local function pruneAutosaves()
	local busy = job ~= nil or loadJob ~= nil or (mapLibrary ~= nil and mapLibrary.isBusy())
	if busy then
		return false
	end
	local doomed = autosavePrunePlan(listAutosaves(), os.time(), autosaveCfg.keepDays, autosaveCfg.keepLatestDays)
	local removed = 0
	for _, slug in ipairs(doomed) do
		if slug ~= autosaveLoadedSlug and deleteProject(slug) then
			removed = removed + 1
		end
	end
	if removed > 0 then
		echoP(string.format("autosave: removed %d old snapshot(s)", removed))
	end
	return true
end

-- The name a snapshot carries: the open project's leaf, else the map's name.
local function autosaveBaseName()
	local leaf = currentSlug and currentSlug:match("([^/]+)$") or nil
	if leaf and leaf ~= "" then
		return leaf
	end
	local name = tostring(Game.mapName or "map"):gsub("[^%w_%- ]", "_"):gsub("^%s+", ""):gsub("%s+$", "")
	if name == "" then
		return "map"
	end
	return name
end

-- One snapshot now. force skips the unsaved-changes check (the console
-- action); the timer never does.
local function autosaveNow(force)
	local busy = job ~= nil or loadJob ~= nil or (mapLibrary ~= nil and mapLibrary.isBusy())
	if busy then
		return false, "busy"
	end
	if not force and dirtyCount <= autosaveDirtyMark then
		return false, "no unsaved changes"
	end
	local slug = AUTOSAVE_DIR .. "/" .. autosaveBaseName() .. "-" .. os.date("%Y%m%d%H%M")
	if projectExists(slug) then
		return false, "a snapshot for this minute exists"
	end
	local withUnits = currentSlug ~= nil and projectHasUnits(currentSlug)
	local ok = startSave(slug, { autosave = true, saveUnits = withUnits })
	if not ok then
		return false, "save refused"
	end
	autosaveDirtyMark = dirtyCount
	return true
end

-- The timer. The sweep runs whatever the switch says (retention is a setting
-- too); a snapshot only in an editor session with something to snapshot (a
-- project this session opened or saved, or a New Map canvas), never a normal
-- game, never mid-stroke, never while a save or load runs.
local function autosaveTick()
	local now = os.clock()
	if autosavePruneAt > 0 and now >= autosavePruneAt then
		-- Half an hour between sweeps; a minute when one could not run (a save
		-- or load was in flight), so the startup sweep is not lost to the load.
		autosavePruneAt = now + (pruneAutosaves() and 1800 or 60)
	end
	if not autosaveCfg.enabled or now < autosaveNextAt then
		return
	end
	---@type table?
	local ui = WG.TerraformBrushUI
	local mo = Spring.GetMapOptions() or {}
	local canvas = (mo.blank_map_x or mo.blank_map_y) and true or false
	if not ui or not (currentSlug or canvas) or Spring.GetGameFrame() <= 0 then
		autosaveNextAt = now + 30
		return
	end
	local _, _, lmb, _, rmb = Spring.GetMouseState()
	if lmb or rmb then
		autosaveNextAt = now + 5
		return
	end
	local ok = autosaveNow(false)
	-- Nothing to snapshot yet: look again soon, so the first edit after a
	-- pause is covered within the minute rather than a whole interval later.
	autosaveNextAt = now + (ok and autosaveCfg.minutes * 60 or 30)
end

----------------------------------------------------------------
-- Load: pointer file (restart survivor with phase journal)
----------------------------------------------------------------

-- Raw io only for the pointer: VFS caches stale content for files created or
-- rewritten within a session (pending_newmap.lua does the same).
local function writePointer(t)
	Spring.CreateDir("Terraform Brush")
	-- The transform belongs to the pending load, not the project on disk, so it
	-- rides in the pointer. Only the heightmap phase reads it: masks and tables
	-- were already rewritten in the staging copy.
	local xf = ""
	if type(t.transform) == "table" and type(t.transform.placements) == "table" then
		local x = t.transform
		-- One placement per copy of the old map on the new canvas: two when the
		-- map was doubled with a duplicated half, one otherwise.
		local parts = {}
		for _, p in ipairs(x.placements) do
			parts[#parts + 1] = string.format(
				"{ rot = %d, mirrorX = %s, mirrorZ = %s, fit = %q, anchorX = %d, anchorZ = %d }",
				tonumber(p.rot) or 0,
				p.mirrorX and "true" or "false",
				p.mirrorZ and "true" or "false",
				tostring(p.fit or "stretch"),
				tonumber(p.anchorX) or 0,
				tonumber(p.anchorZ) or 0
			)
		end
		-- fill_height: what ground no placement covers becomes. Absent means
		-- "continue the old border" (the importer clamps).
		local fill = ""
		if tonumber(x.fill_height) then
			fill = string.format(", fill_height = %.3f", tonumber(x.fill_height))
		end
		xf = string.format(
			", transform = { src_x = %d, src_z = %d%s, placements = { %s } }",
			tonumber(x.src_x) or 0,
			tonumber(x.src_z) or 0,
			fill,
			table.concat(parts, ", ")
		)
	end
	local content = string.format(
		"return { path = %q, size_x = %d, size_z = %d, phase = %d, phases = %d%s }\n",
		t.path,
		t.size_x,
		t.size_z,
		t.phase or 0,
		t.phases or 0,
		xf
	)
	return writeFile(POINTER_PATH, content) ~= nil
end

-- The count leaves out spectators, so a map editor session, which runs with no teams, counts
-- as zero. api_permissions gates the same way.
local function isLocalSession()
	local count = BAR.Utilities and BAR.Utilities.GetPlayerCount and BAR.Utilities.GetPlayerCount()

	return count == nil or count <= 1
end

local function readPointer()
	local f = io.open(POINTER_PATH, "r")
	if not f then
		return nil
	end
	local raw = f:read("*a")
	f:close()
	if not raw or raw == "" then
		return nil
	end
	local t = MapExport.loadTable(raw)
	if t and type(t.path) == "string" then
		return t
	end
	return nil
end

local function deletePointer()
	os.remove(POINTER_PATH)
end

----------------------------------------------------------------
-- Load: manifest validation
----------------------------------------------------------------

local function validateManifest(manifest)
	if type(manifest) ~= "table" then
		return nil, "manifest is not a table"
	end
	if manifest.kind ~= "bar-map-project" then
		return nil, "not a map project (kind=" .. tostring(manifest.kind) .. ")"
	end
	local fv = tonumber(manifest.format_version)
	if not fv then
		return nil, "manifest has no format_version"
	end
	if fv > FORMAT_VERSION then
		return nil,
			string.format(
				"project format_version %d is NEWER than this tool understands (%d) — update the game before opening it (re-saving with an older tool would silently lose data)",
				fv,
				FORMAT_VERSION
			)
	end
	local m = manifest.map
	if type(m) ~= "table" then
		return nil, "manifest has no map block"
	end
	local sx, sz = tonumber(m.size_x), tonumber(m.size_z)
	if not sx or not sz then
		return nil, "manifest has no map size"
	end
	if sx < 2 or sx > 64 or sz < 2 or sz > 64 or sx % 2 ~= 0 or sz % 2 ~= 0 then
		return nil,
			string.format(
				"implausible map size %sx%s (need even map units in 2..64)",
				tostring(m.size_x),
				tostring(m.size_z)
			)
	end
	if type(manifest.sections) ~= "table" then
		return nil, "manifest has no sections table"
	end
	-- The format is git-managed and hand-editable: type-check every section
	-- entry (and normalize bytes to a number) so a merge artifact fails with a
	-- clean refusal instead of a raw Lua error mid-open.
	for name, sec in pairs(manifest.sections) do
		if type(sec) ~= "table" then
			return nil, "section '" .. tostring(name) .. "' is not a table"
		end
		if sec.file ~= nil and type(sec.file) ~= "string" then
			return nil, "section '" .. tostring(name) .. "' has a non-string file"
		end
		sec.bytes = tonumber(sec.bytes)
	end
	return true
end

----------------------------------------------------------------
-- Load: phase machinery
----------------------------------------------------------------

local function loadOk(name, detail)
	markSeen(name)
	loadJob.loaded[#loadJob.loaded + 1] = { name = name, detail = detail }
end

local function loadSkip(name, reason)
	loadJob.skipped[#loadJob.skipped + 1] = { name = name, reason = reason }
	echoP("SKIPPED " .. name .. ": " .. reason)
end

-- Resolve a section to its on-disk file. Absent from the manifest => nil, silent
-- (legitimately empty). Listed but missing => loud skip, once (phases re-poll
-- every tick). Byte mismatch => warn and load best-effort.
local function sectionFile(key)
	local sec = loadJob.manifest.sections and loadJob.manifest.sections[key]
	if not (sec and sec.file) then
		return nil
	end
	local path = loadJob.dir .. sec.file
	local size = fileSize(path)
	if not size then
		if not loadJob.missingWarned[key] then
			loadJob.missingWarned[key] = true
			loadSkip(key, "file missing: " .. sec.file)
		end
		return nil
	end
	if sec.bytes and sec.bytes > 0 and size ~= sec.bytes and not loadJob.byteWarned[key] then
		loadJob.byteWarned[key] = true
		echoP(
			string.format(
				"WARNING: %s is %d bytes but the manifest recorded %d (incomplete save?) — loading best-effort",
				sec.file,
				size,
				sec.bytes
			)
		)
	end
	return path, sec
end

-- Phase 1: heightmap. Stream via the terraform importer, then BLOCK on the
-- gadget's sim-side ack (rules param): draw frames say nothing about whether
-- the sim applied the columns, and startpos slope validation + feature ground
-- snap in later phases read the sim-fed height mirror. Pause-aware: while the
-- game frame does not advance the timeout clock does not run.
local function phaseHeightmap(c)
	local path = sectionFile("heightmap")
	if not path then
		return true
	end
	local tb = WG.TerraformBrush
	if not (tb and tb.getImportStatus) then
		loadSkip("heightmap", "terraform brush widget not loaded")
		return true
	end
	if not c.sent then
		if tb.getImportStatus() then
			return false
		end -- another import in flight; wait
		c.ackBase = Spring.GetGameRulesParam(ACK_PARAM) or 0
		c.frameAtSend = Spring.GetGameFrame()
		local range = loadJob.manifest.map and loadJob.manifest.map.height_range
		-- loadJob.transform is set when the session was booted by the map
		-- transform: the PNG is the OLD map's, and the importer resamples it
		-- onto this canvas through that turn/mirror/fit instead of straight.
		tb.importHeightmap(path, range and range.min, range and range.max, loadJob.transform)
		c.sent = true
		c.ticks = 0
		return false
	end
	c.ticks = c.ticks + 1
	local busy = tb.getImportStatus()
	if busy then
		c.sawBusy = true
		c.frameAtEnd = nil
		return false
	end
	local ack = Spring.GetGameRulesParam(ACK_PARAM) or 0
	if ack > c.ackBase then
		-- the tileset shader anchors gravel/plateau placement to the ground
		-- extremes; the import just replaced them wholesale, so re-snapshot
		if WG.TilesetTerrain and WG.TilesetTerrain.refreshHeightRef then
			WG.TilesetTerrain.refreshHeightRef()
		end
		-- same story for the custom heightmap-export range: it was seeded from
		-- the blank canvas, so re-seed it from the project terrain (no-op if
		-- the user hand-typed a range)
		if WG.TerraformBrush and WG.TerraformBrush.reseedExportRange then
			WG.TerraformBrush.reseedExportRange(5)
		end
		loadOk("heightmap", "sim-acknowledged")
		return true
	end
	if not c.sawBusy then
		-- Never seen in flight: the importer rejected the file (its own message
		-- says why). Conclude that only once game frames passed the send, so a
		-- frozen sim cannot journal a false skip.
		if c.ticks > IMPORT_START_TICKS and Spring.GetGameFrame() > (c.frameAtSend or 0) then
			loadSkip("heightmap", "import never started (see the terraform brush messages above)")
			return true
		end
		return false
	end
	local frame = Spring.GetGameFrame()
	if not c.frameAtEnd then
		c.frameAtEnd = frame
		c.ticksAtEnd = c.ticks
	end
	if frame > c.frameAtEnd + ACK_TIMEOUT_FRAMES then
		loadSkip("heightmap", "sim never acknowledged the import (was /cheat disabled mid-stream?)")
		return true
	end
	if frame == c.frameAtEnd and ((c.ticks - c.ticksAtEnd) % 300) == 299 then
		echoP("heightmap: waiting for the sim to apply the import — unpause the game to continue")
	end
	return false
end

-- Phase 2: DNTS + splat. DNTS binding comes from the start script's
-- blank_map_splat* keys plus the terraform widget's force-bind fallback; we
-- only poll for the result because splat distribution is meaningless without
-- the detail normals bound first.
local function phaseDntsSplat(c)
	local m = loadJob.manifest.map or {}
	local hasDnts = type(m.dnts) == "table"
	local splatPath = sectionFile("splat")
	if not splatPath and not hasDnts then
		return true
	end
	if hasDnts and not c.dntsChecked then
		c.ticks = (c.ticks or 0) + 1
		local info = gl.TextureInfo("$ssmf_splat_normals:0")
		if info and info.xsize and info.xsize > 0 then
			c.dntsChecked = true
			loadOk("dnts", "splat normals bound")
		elseif c.ticks > DNTS_WAIT_TICKS then
			c.dntsChecked = true
			loadSkip(
				"dnts",
				"splat normals never appeared (engine honoring blank_map_splat* keys?) — splat visuals may be missing"
			)
		else
			return false
		end
	end
	if not splatPath then
		return true
	end
	-- the tileset shader reads splat.png as its LAYERS mask and needs no DNTS textures
	local tt = WG.TilesetTerrain
	local tilesetOwnsSplat = tt and tt.isActive and tt.isActive()
	if not hasDnts and not tilesetOwnsSplat and not c.noDntsWarned then
		c.noDntsWarned = true
		echoP(
			"WARNING: project has splat.png but no DNTS record — the splat data will load with no textures to modulate"
		)
	end
	local sp = WG.SplatPainter
	if not (sp and sp.loadSplats) then
		loadSkip("splat", "splat painter widget not loaded")
		return true
	end
	if not c.splatRequested then
		if not sp.loadSplats(splatPath) then
			loadSkip("splat", "load request rejected")
			return true
		end
		c.splatRequested = true
		c.splatTicks = 0
		return false
	end
	if sp.isLoadPending() then
		c.splatTicks = c.splatTicks + 1
		if c.splatTicks > SPLAT_LOAD_TIMEOUT then
			loadSkip("splat", "timed out waiting for the painter draw pump")
			return true
		end
		return false
	end
	local result = sp.getLoadResult and sp.getLoadResult()
	if result == "ok" then
		loadOk("splat", nil)
	else
		loadSkip("splat", tostring(result or "no result reported"))
	end
	return true
end

-- Phase 2b: SURFACE variant mask. Restores biome and slot assignment from
-- surface.lua first (the channels only mean something against those), then loads
-- surface.png like the splat phase. Soft-skips without the write-dir widgets
-- (dev_tileset_terrain / dev_surface_painter).
local function phaseSurface(c)
	local maskPath = sectionFile("surface")
	if not maskPath then
		return true
	end
	local sp = WG.SurfacePainter
	if not (sp and sp.loadMask) then
		loadSkip("surface", "surface painter widget not loaded")
		return true
	end
	if not c.surfMetaDone then
		c.surfMetaDone = true
		local meta = readLuaFile(loadJob.dir .. "surface.lua")
		---@type table?
		local T = WG.TilesetTerrain
		if meta and T then
			if meta.biome and meta.biome ~= "" and T.setBiome then
				T.setBiome(meta.biome)
			end
			if sp.applySlots then
				local picks = {}
				for i = 1, MAX_SURFACE_SLOTS do
					local a = meta["slot" .. i]
					picks[i] = (a and a ~= "") and a or nil
				end
				sp.applySlots(picks)
			end
			-- per-texture INFLUENCE profiles (absent key = none)
			if sp.setInfluenceTable then
				sp.setInfluenceTable(meta.influence)
			end
		elseif not T then
			echoP(
				"WARNING: surface.png present but the tileset widget is not loaded — the mask loads with no variants bound"
			)
		end
	end
	if not c.surfRequested then
		-- the painter may only read under LuaUI/: hand it staged copies, the _v4
		-- sibling cleared first so a leftover one cannot load as this project's
		Spring.CreateDir(surfaceStage.dir)
		surfaceStage.clear()
		if not copyFile(maskPath, surfaceStage.main) then
			loadSkip("surface", "could not stage surface.png for the painter")
			return true
		end
		local v4Path = maskPath:gsub("%.png$", "_v4.png")
		if fileSize(v4Path) and not copyFile(v4Path, surfaceStage.v4) then
			echoP("WARNING: could not stage surface_v4.png; variant 4 paint loads empty")
		end
		if not sp.loadMask(surfaceStage.main) then
			surfaceStage.clear()
			loadSkip("surface", "load request rejected")
			return true
		end
		c.surfRequested = true
		c.surfTicks = 0
		return false
	end
	if sp.isLoadPending() then
		c.surfTicks = c.surfTicks + 1
		if c.surfTicks > SPLAT_LOAD_TIMEOUT then
			loadSkip("surface", "timed out waiting for the painter draw pump")
			return true
		end
		return false
	end
	surfaceStage.clear()
	local result = sp.getLoadResult and sp.getLoadResult()
	if result == "ok" then
		loadOk("surface", nil)
	else
		loadSkip("surface", tostring(result or "no result reported"))
	end
	return true
end

-- Tileset tuning (tileset.lua). Runs after the surface phase because setBiome
-- resets biome knobs and the slot-4 material, and the saved values must land on
-- top. Within the phase, biome and metal style reseed knobs, so they go first.
local function phaseTileset(c)
	local path = sectionFile("tileset")
	if not path then
		return true
	end
	local T = WG.TilesetTerrain
	if not T then
		loadSkip("tileset", "tileset widget not loaded")
		return true
	end
	if not c.cfg then
		local data, err = readLuaFile(path)
		if type(data) ~= "table" then
			loadSkip("tileset", "unreadable tileset.lua (" .. tostring(err) .. ")")
			return true
		end
		c.cfg = data
		c.ticks = 0
	end
	local d = c.cfg
	-- setSlot4Material and setPatternFrame attach lazily from the tileset
	-- widget's DrawGenesis; give them a few ticks before applying without them
	local waitSlot4 = d.slot4_material and d.slot4_material ~= "" and not T.setSlot4Material
	local waitFrame = d.pattern_frame and not T.setPatternFrame
	if (waitSlot4 or waitFrame) and c.ticks < 90 then
		c.ticks = c.ticks + 1
		return false
	end
	-- World pattern frame: always applied, before the knobs. A missing key means
	-- never transformed and clears any frame the previous scene left.
	if T.setPatternFrame then
		local f = (type(d.pattern_frame) == "table") and d.pattern_frame or {}
		if not T.setPatternFrame(f[1] or 1, f[2] or 0, f[3] or 0, f[4] or 1, f[5] or 0, f[6] or 0) then
			echoP("WARNING: tileset pattern_frame is not invertible; left as it was")
		end
	end
	if d.biome and d.biome ~= "" and T.setBiome then
		local activeKey
		if T.getActiveBiome then
			local _, _, k = T.getActiveBiome()
			activeKey = k
		end
		if activeKey ~= d.biome then
			T.setBiome(d.biome)
		end
	end
	if d.metal_style and d.metal_style ~= "" and T.setMetalStyle then
		T.setMetalStyle(d.metal_style)
	end
	-- SURFACE > GRADING slot tints: the project's set replaces the live one. The tileset widget keeps tints in
	-- its own config across sessions, so applying on top would leak every tint ever set into every project.
	if T.getSlotTints and T.setSlotTint then
		local live = {}
		for a in pairs(T.getSlotTints() or {}) do
			live[#live + 1] = a
		end
		for _, a in ipairs(live) do
			T.setSlotTint(a, 1, 1, 1)
		end
	end
	if type(d.slot_tints) == "table" and T.setSlotTint then
		for a, col in pairs(d.slot_tints) do
			if type(a) == "string" and type(col) == "table" then
				T.setSlotTint(a, col[1], col[2], col[3])
			end
		end
	end
	-- HEIGHT TINT ramp image: an absent key clears any ramp left over from the
	-- previous scene, so a project without one loads clean
	if T.setRamp then
		T.setRamp((type(d.ramp) == "string") and d.ramp or "")
	end
	local applied, unknown = 0, 0
	if type(d.knobs) == "table" and T.setKnob then
		local live = T.getKnobs() or {}
		for k, v in pairs(d.knobs) do
			if type(v) == "number" then
				if T.setKnob(k, v) then
					applied = applied + 1
				elseif live[k] ~= nil then
					-- knob without a slider spec (setKnob refuses those): write it
					-- straight into the live table; its uniform reads the table
					live[k] = v
					applied = applied + 1
				else
					unknown = unknown + 1
				end
			end
		end
	end
	if d.metal_lights ~= nil and T.setMetalLights then
		T.setMetalLights(d.metal_lights)
	end
	if d.slot4_material and d.slot4_material ~= "" and T.setSlot4Material then
		T.setSlot4Material(d.slot4_material)
	end
	loadOk("tileset", applied .. " knobs" .. ((unknown > 0) and (", " .. unknown .. " unknown skipped") or ""))
	return true
end

-- Phase 3: diffuse. Square PNGs go into the painter's seed and composite
-- textures (later paint bakes over them), channel PNGs into its channel
-- textures. Files are found by glob; the save side keeps diffuse/ exact.
local function phaseDiffuse(c)
	local sec = loadJob.manifest.sections and loadJob.manifest.sections.diffuse
	if not (sec and sec.dir) then
		return true
	end
	local dp = WG.DiffusePainter
	if not (dp and dp.loadProject) then
		loadSkip("diffuse", "diffuse painter widget not loaded")
		return true
	end
	if not c.requested then
		local dir = loadJob.dir .. sec.dir
		local files = VFS.DirList(dir, "*.png", VFS.RAW) or {}
		local sqs, chans, nChans = {}, {}, 0
		for _, p in ipairs(files) do
			local name = p:match("([^/\\]+)$")
			-- NOT `name and name:match(...)`: `and` truncates a multi-return to
			-- its first value, which would silently drop sy.
			local sx, sy
			if name then
				sx, sy = name:match("^sq_(%d+)_(%d+)%.png$")
			end
			if sx and sy then
				sqs[#sqs + 1] = { sx = tonumber(sx), sy = tonumber(sy), path = dir .. name }
			else
				local key = name and name:match("^channel_(%w+)%.png$")
				if key then
					chans[key] = dir .. name
					nChans = nChans + 1
				end
			end
		end
		if #sqs == 0 and nChans == 0 then
			loadSkip("diffuse", "no PNGs found in " .. sec.dir)
			return true
		end
		table.sort(sqs, function(a, b)
			if a.sy ~= b.sy then
				return a.sy < b.sy
			end
			return a.sx < b.sx
		end)
		if not dp.loadProject(sqs, chans) then
			loadSkip("diffuse", "painter is busy")
			return true
		end
		c.requested = true
		c.ticks = 0
		return false
	end
	c.ticks = c.ticks + 1
	if dp.isProjectLoadPending() then
		if c.ticks > DIFFUSE_TIMEOUT_TICKS then
			loadSkip("diffuse", "timed out (painter draw pump never finished)")
			return true
		end
		return false
	end
	local res = dp.getProjectLoadResult and dp.getProjectLoadResult()
	if not res or res.error or ((res.loaded or 0) == 0 and (res.channels or 0) == 0) then
		loadSkip("diffuse", (res and (res.error or ((res.failed or 0) .. " square(s) failed"))) or "no result reported")
	else
		loadOk(
			"diffuse",
			(res.loaded or 0)
				.. " squares"
				.. ((res.channels or 0) > 0 and (", " .. res.channels .. " channel(s)") or "")
		)
		if (res.failed or 0) > 0 then
			echoP("WARNING: " .. res.failed .. " diffuse square(s) failed to load")
		end
	end
	return true
end

-- Remember the amounts of a metal.lua for the save (see loadCarry).
local function carryMetal(data)
	local width = tonumber(data.width)
	local carry = {}
	for _, s in ipairs(data.spots) do
		local mx, mz, amount = tonumber(s.mx), tonumber(s.mz), tonumber(s.amount)
		if width and mx and mz and amount then
			carry[mz * width + mx] = amount
		end
	end
	loadCarry.metal, loadCarry.metalW = carry, width
end

-- The placements of an object list whose FeatureDef this session lacks, and their counts by name.
local function unknownFeatures(list)
	local carried, missing = {}, {}
	for _, f in ipairs(type(list) == "table" and list or {}) do
		if type(f) == "table" and type(f.name) == "string" and not FeatureDefNames[f.name] then
			local x, z = tonumber(f.x), tonumber(f.z)
			if x and z then
				carried[#carried + 1] = {
					name = f.name,
					x = x,
					z = z,
					rot = tonumber(f.rot or f.heading) or 0,
					pitch = tonumber(f.pitch),
					roll = tonumber(f.roll),
					y = tonumber(f.y),
					scale = tonumber(f.scale),
				}
				missing[f.name] = (missing[f.name] or 0) + 1
			end
		end
	end
	return carried, missing
end

-- After a /luaui reload: loadCarry again, from the project on disk.
local function recallCarry()
	local dir = PROJECTS_DIR .. sourceSlug .. "/"
	local metal = readLuaFile(dir .. "metal.lua")
	if metal and type(metal.spots) == "table" then
		carryMetal(metal)
	end
	local features = readLuaFile(dir .. "features.lua")
	if features then
		loadCarry.features = unknownFeatures(features.objectlist or features)
	end
	loadCarry.env = readLuaFile(dir .. "environment.lua")
	envRestorePending = (envState or loadCarry.env) ~= nil
end

-- Phase 4: metal. Direct $metal_clear$/$metal_load$ batching (mirrors the
-- save side: no dependency on the metal brush widget being enabled).
local function phaseMetal(c)
	local path = sectionFile("metal")
	if not path then
		return true
	end
	if not c.spots then
		local data, err = readLuaFile(path)
		if not (data and type(data.spots) == "table") then
			loadSkip("metal", "unreadable metal.lua (" .. tostring(err) .. ")")
			return true
		end
		c.spots = data.spots
		c.i = 1
		-- The gadget publishes this canvas's per-square cap (mb_square_cap), which the
		-- save compares the carried amounts against.
		carryMetal(data)
		Spring.SendLuaRulesMsg("$metal_clear$")
		Spring.SendLuaRulesMsg("$metal_cap$")
		return false
	end
	local parts = {}
	local format = string.format
	local processed = 0
	while c.i <= #c.spots and processed < 400 do
		local s = c.spots[c.i]
		if s.mx and s.mz and s.amount then
			parts[#parts + 1] = s.mx
			parts[#parts + 1] = s.mz
			parts[#parts + 1] = format("%.3f", s.amount)
			if #parts >= 300 then
				Spring.SendLuaRulesMsg("$metal_load$" .. table.concat(parts, " "))
				parts = {}
			end
		end
		c.i = c.i + 1
		processed = processed + 1
	end
	if #parts > 0 then
		Spring.SendLuaRulesMsg("$metal_load$" .. table.concat(parts, " "))
	end
	if c.i > #c.spots then
		-- Say so when the canvas cannot hold the project's metal (a New Map canvas
		-- on an engine that ignores blank_map_maxmetal keeps maxMetal 0.02).
		local cap = tonumber(Spring.GetGameRulesParam("mb_square_cap"))
		local over = 0
		for _, s in ipairs(c.spots) do
			if cap and (tonumber(s.amount) or 0) > cap + 0.001 then
				over = over + 1
			end
		end
		if over > 0 then
			echoP(
				string.format(
					"WARNING: %d metal square(s) exceed this canvas's cap of %s per square: they show clamped, and save back unchanged unless edited",
					over,
					fmtNum(cap)
				)
			)
		end
		loadOk("metal", #c.spots .. " spots")
		return true
	end
	return false
end

-- Phase 5: features. Clear-all first so a resumed replay cannot duplicate.
local function phaseFeatures(c)
	local path = sectionFile("features")
	if not path then
		return true
	end
	local fp = WG.FeaturePlacer
	if not (fp and fp.load) then
		loadSkip("features", "feature placer widget not loaded")
		return true
	end
	-- The gadget skips names this session has no FeatureDef for (a captured map's
	-- own features on a blank canvas). Keep those placements for the save.
	local data = readLuaFile(path)
	local carried, missing = unknownFeatures(data and (data.objectlist or data))
	loadCarry.features = carried
	Spring.SendLuaRulesMsg("$feature_clearall$")
	fp.load(path)
	if #carried > 0 then
		local names = {}
		for name, n in pairs(missing) do
			names[#names + 1] = name .. " x" .. n
		end
		table.sort(names)
		echoP(
			string.format(
				"WARNING: %d feature(s) use defs this game does not have, so they are not shown; saves keep them: %s",
				#carried,
				table.concat(names, ", ")
			)
		)
	end
	loadOk("features", "replaying (applies over the next frames)")
	return true
end

-- Phase 6: units. Streamed to the units gadget, which replaces the map's units
-- in one go (spawn the loadout, then remove the units already there, including
-- the session's fresh commanders). Runs after the acked heightmap so ground snap
-- uses final heights. Completion is a rules-param ack, pause-aware.
local function phaseUnits(c)
	local path = sectionFile("units")
	if not path then
		return true
	end
	if not c.sent then
		local data, err = readLuaFile(path)
		if not (data and type(data.units) == "table") then
			loadSkip("units", "unreadable units.lua (" .. tostring(err) .. ")")
			return true
		end
		-- Build every batch BEFORE sending anything: an all-invalid file must not
		-- leave the gadget with a dangling begin. All messages go out in one tick
		-- so the sim applies the whole replace in a single frame.
		local batches, parts = {}, {}
		local format = string.format
		local count = 0
		for _, u in ipairs(data.units) do
			local x, z = tonumber(u.x), tonumber(u.z)
			if type(u.name) == "string" and x and z then
				count = count + 1
				parts[#parts + 1] = format(
					"%s %.1f %.1f %d %d %d%s",
					u.name,
					x,
					z,
					tonumber(u.rot) or 0,
					tonumber(u.team) or 0,
					u.neutral and 1 or 0,
					tonumber(u.mission) and (" " .. math.floor(tonumber(u.mission))) or ""
				)
				if #parts >= 25 then
					batches[#batches + 1] = table.concat(parts, "|")
					parts = {}
				end
			end
		end
		if #parts > 0 then
			batches[#batches + 1] = table.concat(parts, "|")
		end
		if #batches == 0 then
			loadSkip("units", "no valid entries in units.lua")
			return true
		end
		Spring.SendLuaRulesMsg("$mpunits_begin$")
		for _, b in ipairs(batches) do
			Spring.SendLuaRulesMsg("$mpunits_data$" .. b)
		end
		Spring.SendLuaRulesMsg("$mpunits_end$")
		c.sent = true
		c.ackBase = Spring.GetGameRulesParam(UNITS_ACK_PARAM) or 0
		c.frameAtSend = Spring.GetGameFrame()
		c.ticks = 0
		return false
	end
	local ack = Spring.GetGameRulesParam(UNITS_ACK_PARAM) or 0
	if ack > c.ackBase then
		local spawned = Spring.GetGameRulesParam("mpu_spawned") or 0
		local failed = Spring.GetGameRulesParam("mpu_failed") or 0
		local remapped = Spring.GetGameRulesParam("mpu_remapped") or 0
		loadOk(
			"units",
			spawned
				.. " spawned"
				.. (failed > 0 and (", " .. failed .. " FAILED (unknown def or unit limit)") or "")
				.. (remapped > 0 and (", " .. remapped .. " remapped to Gaia (team missing/dead)") or "")
		)
		return true
	end
	c.ticks = c.ticks + 1
	local frame = Spring.GetGameFrame()
	if frame > c.frameAtSend + ACK_TIMEOUT_FRAMES then
		loadSkip("units", "sim never acknowledged the loadout (was /cheat disabled mid-load?)")
		return true
	end
	if frame == c.frameAtSend and (c.ticks % 300) == 299 then
		echoP("units: waiting for the sim to apply the loadout — unpause the game to continue")
	end
	return false
end

-- Phase 7: decals + lights + map labels (client-side; all need the final heights:
-- light Y and label dots are projected onto the loaded terrain).
local function phaseDecalsLights(c)
	local decalPath = sectionFile("decals")
	if decalPath then
		---@type table?
		local dp = WG.DecalPlacer
		if dp and dp.load then
			for _, a in ipairs((loadJob.manifest.assets and loadJob.manifest.assets.decals) or {}) do
				if a.name and not VFS.FileExists("bitmaps/decals/" .. a.name .. ".png", VFS.MOD) then
					echoP(
						"WARNING: decal capture '"
							.. a.name
							.. "' is not installed in the game archive — copy "
							.. loadJob.dir
							.. tostring(a.file)
							.. " into bitmaps/decals/ and restart to see it"
					)
				end
			end
			if dp.clearAll then
				dp.clearAll()
			end
			dp.load(decalPath)
			loadOk("decals", nil)
		else
			loadSkip("decals", "decal placer widget not loaded")
		end
	end
	local lightPath = sectionFile("lights")
	if lightPath then
		---@type table?
		local lp = WG.LightPlacer
		if lp and lp.load then
			if lp.load(lightPath) then
				loadOk("lights", nil)
			else
				loadSkip("lights", "light placer rejected the file")
			end
		else
			loadSkip("lights", "light placer widget not loaded")
		end
	end
	local labelPath = sectionFile("labels")
	---@type table?
	local ml = WG.MapLabels
	if labelPath then
		if ml and ml.loadProject then
			local ok, n = ml.loadProject(labelPath)
			if ok then
				loadOk("labels", (n or 0) .. " comments")
			else
				loadSkip("labels", "map labels widget rejected the file")
			end
		else
			loadSkip("labels", "map labels widget not loaded")
		end
	elseif ml and ml.clearProject then
		-- No labels section: this project has no comments. The live set is keyed
		-- by map name, which generated canvases share, so clear it rather than
		-- letting the previously opened project's comments show up here.
		local hasSection = loadJob.manifest.sections and loadJob.manifest.sections.labels
		if not hasSection then
			ml.clearProject()
		end
	end
	return true
end

-- Phase 8: environment. Short settle countdown mirrors the New Map env-preset
-- pattern (the water renderer needs a few draw frames after map changes).
local function phaseEnvironment(c)
	local path = sectionFile("environment")
	if not path then
		return true
	end
	local ui = WG.TerraformBrushUI
	if not (ui and ui.applyEnvConfig) then
		loadSkip("environment", "terraform UI widget not loaded")
		return true
	end
	if not c.cfg then
		local data, err = readLuaFile(path)
		if type(data) ~= "table" then
			loadSkip("environment", "unreadable environment.lua (" .. tostring(err) .. ")")
			return true
		end
		c.cfg = data
		loadCarry.env = data
		c.countdown = 15
		return false
	end
	c.countdown = c.countdown - 1
	if c.countdown > 0 then
		return false
	end
	ui.applyEnvConfig(c.cfg)
	loadOk("environment", nil)
	local edgePath = sectionFile("edge_extension")
	---@type table?
	local ee = WG.mapedgeextension
	if edgePath and ee and ee.setProjectSettings then
		local settings, err = readLuaFile(edgePath)
		if type(settings) == "table" then
			ee.setProjectSettings(settings)
			loadOk("edge_extension", nil)
		else
			loadSkip("edge_extension", "unreadable edge_extension.lua (" .. tostring(err) .. ")")
		end
	elseif edgePath then
		loadSkip("edge_extension", "edge extension widget has no project settings")
	end
	return true
end

-- Phase 9: weather. Clear persistent spawners first (idempotent replay), then
-- rebuild each from its serialized entry with rebased timing.
local function phaseWeather(c)
	local path = sectionFile("weather")
	if not path then
		return true
	end
	---@type table?
	local wb = WG.WeatherBrush
	if not (wb and wb.addSpawnerRaw) then
		loadSkip("weather", "weather brush widget not loaded (or too old — needs addSpawnerRaw)")
		return true
	end
	local data, err = readLuaFile(path)
	if not (data and type(data.spawners) == "table") then
		loadSkip("weather", "unreadable weather.lua (" .. tostring(err) .. ")")
		return true
	end
	if wb.clearAllPersistent then
		wb.clearAllPersistent()
	end
	local added = 0
	for _, s in ipairs(data.spawners) do
		if wb.addSpawnerRaw(s) then
			added = added + 1
		end
	end
	loadOk("weather", added .. " of " .. #data.spawners .. " spawners")
	return true
end

-- Phase 10: startpos + startboxes + grass (all need sim-acked terrain: slope
-- validation and patch ground-snap read final heights).
local function phaseStartposGrass(c)
	---@type table?
	local st = WG.StartPosTool
	local posPath = sectionFile("startpos")
	if posPath then
		if st and st.loadStartPositions then
			if st.loadStartPositions(nil, posPath) then
				loadOk("startpos", nil)
			else
				loadSkip("startpos", "startpos tool rejected the file")
			end
		else
			loadSkip("startpos", "startpos tool widget not loaded")
		end
	end
	local boxPath = sectionFile("startboxes")
	if boxPath then
		if st and st.loadStartboxes then
			if st.loadStartboxes(nil, boxPath) then
				loadOk("startboxes", nil)
			else
				loadSkip("startboxes", "startpos tool rejected the file")
			end
		else
			loadSkip("startboxes", "startpos tool widget not loaded")
		end
	end
	local grassPath, grassSec = sectionFile("grass")
	if grassPath then
		local api = WG.grassgl4
		if not (api and api.loadGrass) then
			loadSkip("grass", "grass widget not loaded")
		else
			local cfg = (api.getConfig and api.getConfig()) or {}
			local sessionRes = tonumber(cfg.patchResolution) or 32
			local savedRes = tonumber(grassSec and grassSec.patch_resolution)
			local tw, th = readTGADims(grassPath)
			local ew = math.floor(Game.mapSizeX / sessionRes)
			local eh = math.floor(Game.mapSizeZ / sessionRes)
			if savedRes and savedRes ~= sessionRes then
				loadSkip(
					"grass",
					string.format(
						"patch resolution mismatch (project %d, session %d) — a mismatched grid would misplace every patch",
						savedRes,
						sessionRes
					)
				)
			elseif not tw then
				loadSkip("grass", "cannot read grass_dist.tga header")
			elseif tw ~= ew or th ~= eh then
				loadSkip("grass", string.format("grass grid is %dx%d but this map needs %dx%d", tw, th, ew, eh))
			else
				-- loadGrass side effect: it enters grass dev placement mode,
				-- whose MousePress swallows EVERY world click (no commander
				-- placement, no terraform). Restore the prior mode.
				local wasEdit = api.isEditMode and api.isEditMode() or false
				-- The saved look first: blade sizes decide how the grid's bytes load.
				local gc = grassSec.config and api.applyProjectConfig and readLuaFile(loadJob.dir .. grassSec.config)
				if type(gc) == "table" and type(gc.custom) == "table" then
					api.applyProjectConfig(gc.custom.grassConfig)
				end
				local loaded = api.loadGrass(grassPath)
				if not wasEdit and api.disableEditMode then
					api.disableEditMode()
				end
				if loaded then
					loadOk("grass", tw .. "x" .. th .. " patches grid")
				else
					loadSkip("grass", "grass widget rejected the file")
				end
			end
		end
	end
	return true
end

---@type { name: string, run: function }[]
local LOAD_PHASES = {
	{ name = "heightmap", run = phaseHeightmap },
	{ name = "dnts+splat", run = phaseDntsSplat },
	{ name = "surface", run = phaseSurface },
	{ name = "tileset", run = phaseTileset },
	{ name = "diffuse", run = phaseDiffuse },
	{ name = "metal", run = phaseMetal },
	{ name = "features", run = phaseFeatures },
	{ name = "units", run = phaseUnits },
	{ name = "decals+lights", run = phaseDecalsLights }, -- also map labels
	{ name = "environment", run = phaseEnvironment },
	{ name = "weather", run = phaseWeather },
	{ name = "startpos+grass", run = phaseStartposGrass },
}

local function finishLoad()
	echoP("PROJECT LOAD COMPLETE: '" .. loadJob.slug .. "'")
	if #loadJob.skipped > 0 then
		echoP(#loadJob.skipped .. " section(s) skipped — reasons above")
	end
	deletePointer()
	-- What was loaded from a snapshot differs from the project it belongs to
	-- until it is saved back, so the session starts out with changes; the
	-- timer waits for an edit on top of that before taking the next snapshot.
	local fromAutosave = loadJob.autosaveOf ~= nil
	-- A transform is an unsaved edit of the project it came from, exactly like
	-- a snapshot: the session holds it, the project on disk does not yet.
	local fromTransform = loadJob.transformOf ~= nil
	loadJob = nil
	dirtyCount = (fromAutosave or fromTransform) and 1 or 0
	autosaveDirtyMark = dirtyCount
	dirtyGraceUntil = os.clock() + 8
	autosaveNextAt = os.clock() + (tonumber(autosaveCfg.minutes) or 10) * 60

	-- Leave pregame, or the map is unclickable above the canvas base height. The
	-- engine clips ground rays at GetCurrMaxHeight(), refreshed only per sim frame,
	-- and the load runs in pregame where none run. Pregame ending triggers a full
	-- UpdateHeightBounds(), so starting the game is the cure.
	if Spring.GetGameFrame() <= 0 then
		echoP(
			"starting the game: terrain taller than the canvas base is unclickable in pregame (engine clips ground rays at the last known max height, which only updates once sim frames run)"
		)
		Spring.SendCommands("forcestart")
	end

	-- A loaded project is there to be edited: bring the Terraformer up. The panel
	-- widget owns the how.
	---@type table?
	local ui = WG.TerraformBrushUI
	if ui and ui.openEditor then
		ui.openEditor()
	end
end

local function abortLoad(reason)
	echoP("PROJECT LOAD ABORTED: " .. reason)
	deletePointer()
	loadJob = nil
end

-- One pump tick. Cheat is a precondition checked every tick, not a journaled
-- phase: the synced replay gadgets need it outside map-editor sessions, it resets
-- across restarts and the user can turn it off mid-load. "cheat" toggles, so send
-- only while it is observed off, with a gap so an in-flight send is not doubled.
local function runLoadTick()
	if not Spring.IsCheatingEnabled() then
		local c = loadJob
		c.cheatTicks = (c.cheatTicks or 0) + 1
		if not c.cheatLastSend or (c.cheatTicks - c.cheatLastSend) >= CHEAT_RESEND_TICKS then
			if (c.cheatSends or 0) + 1 > CHEAT_MAX_SENDS then
				abortLoad(
					"could not enable /cheat (required for terrain/metal/feature replay); enable cheats and open the project again"
				)
				return
			end
			-- Route through the terraform widget's shared single-flight window
			-- when it is loaded: "cheat" TOGGLES, so a send of ours landing on
			-- top of one another editor widget already has in flight turns cheat
			-- back OFF. Only count the attempt when a toggle really went out.
			local sent = true
			if type(WG.TerraformEnsureCheat) == "function" then
				sent = WG.TerraformEnsureCheat() and true or false
			else
				Spring.SendCommands("cheat")
			end
			if sent then
				c.cheatSends = (c.cheatSends or 0) + 1
				c.cheatLastSend = c.cheatTicks
			end
		end
		return
	end
	loadJob.cheatTicks, loadJob.cheatLastSend, loadJob.cheatSends = nil, nil, nil

	local phaseIdx = loadJob.phase + 1
	local phase = LOAD_PHASES[phaseIdx]
	if not phase then
		finishLoad()
		return
	end
	local ok, done = pcall(phase.run, loadJob.cursor)
	if not ok then
		echoP("ERROR in load phase '" .. phase.name .. "': " .. tostring(done))
		loadSkip(phase.name, "error: " .. tostring(done))
		done = true
	end
	if done then
		loadJob.phase = phaseIdx
		loadJob.cursor = {}
		-- Journal progress so /luaui reload mid-load resumes here.
		writePointer({
			path = loadJob.dir,
			size_x = loadJob.sizeX,
			size_z = loadJob.sizeZ,
			phase = loadJob.phase,
			phases = #LOAD_PHASES,
		})
		if not LOAD_PHASES[loadJob.phase + 1] then
			finishLoad()
		end
	end
end

-- Consume the pointer at widget init, but only when this session is the blank map
-- the restart was meant to produce. Anything else deletes the pointer with an
-- explanation and touches nothing: a stale pointer must never replay onto the
-- wrong session or survive to a later matching one.
local function maybeStartLoad()
	local ptr = readPointer()
	if not ptr then
		return
	end
	local reasons = {}
	if
		not (
			ptr.size_x
			and ptr.size_z
			and Game.mapSizeX == ptr.size_x * ELMOS_PER_UNIT
			and Game.mapSizeZ == ptr.size_z * ELMOS_PER_UNIT
		)
	then
		reasons[#reasons + 1] = string.format(
			"map size is %dx%d units, pointer wants %sx%s",
			Game.mapSizeX / ELMOS_PER_UNIT,
			Game.mapSizeZ / ELMOS_PER_UNIT,
			tostring(ptr.size_x),
			tostring(ptr.size_z)
		)
	end
	-- Project restarts auto-name their canvas "Editor Flat ...", but accept any
	-- blank-generated map (mapoptions gate) so wizard-named canvases don't trip
	-- a false session mismatch.
	local mo = Spring.GetMapOptions()
	local isBlankCanvas = type(mo) == "table"
		and ((tonumber(mo.blank_map_x) or 0) > 0 or (tonumber(mo.blank_map_y) or 0) > 0)
	if not (isBlankCanvas or (Game.mapName or ""):match("^Editor Flat %d+x%d+")) then
		reasons[#reasons + 1] = "map is '" .. tostring(Game.mapName) .. "', not an editor blank map"
	end
	if Game.mapDamage == false then
		reasons[#reasons + 1] = "map damage is disabled (terrain cannot be replayed)"
	end
	if Spring.IsReplay() then
		reasons[#reasons + 1] = "this is a replay"
	end
	if not isLocalSession() then
		reasons[#reasons + 1] = "not a local singleplayer session"
	end
	if #reasons > 0 then
		deletePointer()
		echoP(
			"PENDING PROJECT LOAD CANCELLED — session mismatch: "
				.. table.concat(reasons, "; ")
				.. ". Pointer removed; open the project again from the FILE menu."
		)
		return
	end
	local manifest = readPrevManifest(ptr.path)
	if not manifest then
		deletePointer()
		echoP("PENDING PROJECT LOAD CANCELLED: cannot read " .. ptr.path .. "project.lua. Pointer removed.")
		return
	end
	local vok, verr = validateManifest(manifest)
	if not vok then
		deletePointer()
		echoP("PENDING PROJECT LOAD CANCELLED: " .. verr .. ". Pointer removed.")
		return
	end
	-- A journal written by a different code version counts phases on a different
	-- list; resuming would silently skip the wrong ones. Phases are idempotent,
	-- so restart from the beginning instead.
	local startPhase = tonumber(ptr.phase) or 0
	if startPhase > 0 and tonumber(ptr.phases) ~= #LOAD_PHASES then
		echoP("phase journal was written by a different version; restarting the load from the beginning")
		startPhase = 0
	end
	-- The pointer's path is PROJECTS_DIR .. slug .. "/". Take the whole slug back
	-- out, folders included, or FILE > Save writes a new root project.
	local pointerSlug = tostring(ptr.path):gsub("\\", "/"):gsub("/+$", "")
	if pointerSlug:sub(1, #PROJECTS_DIR) == PROJECTS_DIR then
		pointerSlug = pointerSlug:sub(#PROJECTS_DIR + 1)
	end
	pointerSlug = validateSlug(pointerSlug) or pointerSlug:match("([^/]+)$") or pointerSlug
	loadJob = {
		slug = pointerSlug,
		dir = ptr.path,
		sizeX = ptr.size_x,
		sizeZ = ptr.size_z,
		transform = (type(ptr.transform) == "table") and ptr.transform or nil,
		manifest = manifest,
		phase = startPhase,
		cursor = {},
		loaded = {},
		skipped = {},
		byteWarned = {},
		missingWarned = {},
	}
	loadCarry.env = nil
	currentSlug = loadJob.slug
	sourceSlug = loadJob.slug
	if startPhase == 0 then
		seen = setmetatable({}, { __mode = "v" })
	end
	-- A snapshot opens as the project it was taken from: FILE > Save writes
	-- back to that project, the snapshot itself is never a Save target, and
	-- the sweep spares it while it is the session's origin. A snapshot of a
	-- canvas that had no project ("") leaves Save asking for a name.
	if type(manifest.autosave_of) == "string" then
		autosaveLoadedSlug = loadJob.slug
		local origin = validateSlug(manifest.autosave_of)
		loadJob.autosaveOf = origin or ""
		currentSlug = origin
		echoP(
			origin and ("this is an autosave of '" .. origin .. "': FILE > Save writes there")
				or "this is an autosave of an unsaved canvas: FILE > Save asks for a name"
		)
	end
	-- A transformed copy opens as the project it came from, like a snapshot; a
	-- canvas with no project still has none.
	if type(manifest.transform_of) == "string" then
		local origin = validateSlug(manifest.transform_of)
		loadJob.transformOf = origin or ""
		currentSlug = origin
		echoP(
			origin and ("transformed map: FILE > Save writes back to '" .. origin .. "'")
				or "transformed map: FILE > Save asks for a name"
		)
	end
	if loadJob.phase > 0 then
		echoP(string.format("resuming project load '%s' at phase %d/%d", loadJob.slug, loadJob.phase + 1, #LOAD_PHASES))
	end
end

----------------------------------------------------------------
-- Load: open (validate + restart), callable from UI and console
----------------------------------------------------------------

-- opts.transform: replay the sections through a map transform (see
-- cmd_map_transform.lua). opts.staging: the project is scratch, so it stays out
-- of the recent list.
local function openProject(slug, opts)
	if mapLibrary and mapLibrary.isBusy() then
		echoP("cannot open while the map library is transferring a project")
		return false
	end
	if job then
		echoP("cannot open a project while a save is running")
		return false
	end
	if loadJob then
		echoP("cannot open a project while a load is running")
		return false
	end
	local ok, err = validateSlug(slug)
	if not ok then
		echoP("cannot open: " .. err)
		return false
	end
	slug = ok
	if not isLocalSession() then
		echoP("cannot open: project loading needs a local singleplayer session")
		return false
	end
	local dir = PROJECTS_DIR .. slug .. "/"
	local manifest = readPrevManifest(dir)
	if not manifest then
		echoP("cannot open '" .. slug .. "': no readable project.lua in " .. dir)
		return false
	end
	local vok, verr = validateManifest(manifest)
	if not vok then
		echoP("cannot open '" .. slug .. "': " .. verr)
		return false
	end
	local ui = WG.TerraformBrushUI
	if not (ui and ui.buildProjectStartScript) then
		echoP("cannot open: the Terraform Brush UI widget is required (it builds the blank-map start script)")
		return false
	end
	local script, serr = ui.buildProjectStartScript(manifest, slug)
	if not script then
		echoP("cannot open '" .. slug .. "': " .. tostring(serr))
		return false
	end
	-- Cheap pre-restart integrity report (sections load best-effort regardless).
	for name, sec in pairs(manifest.sections) do
		if sec.file then
			local size = fileSize(dir .. sec.file)
			if size == nil then
				echoP("WARNING: section '" .. name .. "' file is missing (" .. sec.file .. ") — it will be skipped")
			elseif sec.bytes and sec.bytes > 0 and size ~= sec.bytes then
				echoP("WARNING: section '" .. name .. "' size differs from the manifest (incomplete save?)")
			end
		end
	end
	-- Stale New Map recipes must not fire on the fresh session. REMOVE the
	-- files rather than blanking them: the terraform UI reads an EXISTING but
	-- empty pending_newmap_env.lua as "New Map with Default environment" and
	-- would stomp the project's baked skybox with the first library one.
	Spring.CreateDir("Terraform Brush")
	os.remove("Terraform Brush/pending_newmap.lua")
	os.remove("Terraform Brush/pending_newmap_env.lua")
	local m = manifest.map
	if
		not writePointer({
			path = dir,
			size_x = m.size_x,
			size_z = m.size_z,
			phase = 0,
			phases = #LOAD_PHASES,
			transform = opts and opts.transform or nil,
		})
	then
		echoP("cannot open: failed to write " .. POINTER_PATH)
		return false
	end
	echoP(string.format("restarting into a blank %dx%d map for project '%s'...", m.size_x, m.size_z, slug))
	if not (opts and opts.staging) then
		touchRecent(slug)
	end
	Spring.Restart("", script)
	return true
end

-- Job driver. DrawScreenPost, not DrawScreen: the handler skips DrawScreen while
-- the interface is hidden, which FOCUS MODE does on purpose. Nothing here reads
-- the screen (the thumbnail renders to its own FBO).
function widget:DrawScreenPost()
	if unitsWaiter then
		pollUnitsWaiter()
	end
	if loadJob then
		runLoadTick()
	end
	if not job then
		return
	end
	local step = STEPS[job.step]
	if not step then
		finishSave()
		return
	end
	local ok, done = pcall(step.run)
	if not ok then
		echoP("ERROR in step '" .. step.name .. "': " .. tostring(done))
		if step.name == "manifest" then
			job.failed = "manifest step errored: " .. tostring(done)
		else
			sectionSkip(step.name, "error: " .. tostring(done), true)
		end
		done = true
	end
	if done then
		job.step = job.step + 1
		job.cursor = {}
		if not STEPS[job.step] then
			finishSave()
		end
	end
end

----------------------------------------------------------------
-- Map export
----------------------------------------------------------------

-- The export's file access: plain io inside the write dir, like the project files.
local exportIO = {
	read = function(path)
		local f = io.open(path, "rb")
		if not f then
			-- not in the write dir: a library the game ships, or another data folder's copy
			return VFS.LoadFile(path, VFS.RAW_FIRST)
		end
		local data = f:read("*a")
		f:close()
		return data
	end,
	write = function(path, data)
		return writeFile(path, data) ~= nil
	end,
	exists = function(path)
		return fileSize(path) ~= nil
	end,
	mkdir = function(path)
		Spring.CreateDir(path)
	end,
}

-- FILE > EXPORT MAP: the SAVED project translated to map archive files under EXPORTS_DIR
-- (common/map_export.lua). Unsaved edits are not in it: the panel saves first.
-- opts: { name, version, description, author }. Returns the report, or nil and why.
local function exportProject(slug, opts)
	opts = opts or {}
	if job or loadJob then
		return nil, "a project save or load is running"
	end
	slug = slug or currentSlug
	if not slug then
		return nil, "no project: save the map as a project first"
	end
	local valid, err = validateSlug(slug)
	if not valid then
		return nil, err
	end
	local dir = PROJECTS_DIR .. valid .. "/"
	local manifest = readPrevManifest(dir)
	if not manifest then
		return nil, "no readable project.lua in " .. dir
	end
	local name = (opts.name and opts.name ~= "") and opts.name or manifest.name or valid:match("([^/]+)$")
	local version = (opts.version and opts.version ~= "") and opts.version or "1.0"
	local out = EXPORTS_DIR .. MapExport.fileBase(name, version) .. "/"

	-- A re-export replaces the last one: remove exactly the files it wrote (a raw listing can
	-- miss files written earlier this session), so a section deleted since does not linger.
	local listPath = out .. "export_files.lua"
	local previous = readLuaFile(listPath)
	if type(previous) == "table" then
		for _, path in ipairs(previous) do
			if type(path) == "string" and path:sub(1, #out) == out then
				os.remove(path)
			end
		end
	end
	Spring.CreateDir(out)

	local report = MapExport.run({
		project = dir,
		out = out,
		io = exportIO,
		name = name,
		version = version,
		description = opts.description,
		author = opts.author,
		assetDirs = { "Terraform Brush/SkyBoxes", rampDir() },
	})
	-- What the game can check and the translator cannot: the named feature defs exist.
	local refs = report.references
	for _, kind in ipairs({ "features", "blockout models" }) do
		for _, defName in ipairs(refs[kind] or {}) do
			if not FeatureDefNames[defName] then
				report.missing[#report.missing + 1] = "feature def " .. defName .. " (not in this game)"
			end
		end
	end
	writeFile(out .. "export_report.txt", MapExport.formatReport(report))
	writeFile(listPath, "return " .. MapExport.serialize(report.files) .. "\n")
	report.path = out
	echoP(
		string.format(
			"exported '%s' as %s to %s: %d archive files, %d missing, %d errors",
			valid,
			report.name,
			out,
			#report.written,
			#report.missing,
			#report.errors
		)
	)
	for _, line in ipairs(report.errors) do
		echoP("  export error: " .. line)
	end
	for _, line in ipairs(report.missing) do
		echoP("  missing: " .. line)
	end
	return report
end

----------------------------------------------------------------
-- Widget interface
----------------------------------------------------------------

local function mapProjectAction(_, optLine, params)
	local sub = params and params[1]
	if sub == "save" then
		startSave(params[2], { saveUnits = params[3] == "units" })
	elseif sub == "open" then
		openProject(params[2])
	elseif sub == "list" then
		listProjects()
	elseif sub == "delete" then
		deleteProject(params[2])
	elseif sub == "autosave" then
		local ok, why = autosaveNow(true)
		if not ok then
			echoP("autosave not started: " .. tostring(why))
		end
	elseif sub == "prune" then
		pruneAutosaves()
	elseif sub == "export" then
		-- /mapproject export [version] [project]: the project may hold spaces, so it is the rest
		local slug = params[3] and table.concat(params, " ", 3) or nil
		local report, why = exportProject(slug, { version = params[2] })
		if not report then
			echoP("export not started: " .. tostring(why))
		end
	else
		echoP(
			"usage: /mapproject save <name> [units]  |  /mapproject open <name>  |  /mapproject list  |  /mapproject delete <name>  |  /mapproject autosave  |  /mapproject prune  |  /mapproject export [version] [project]"
		)
	end
end

function widget:Initialize()
	-- Only this widget was switched off and on: the tools still hold what they held.
	if WG.MapProjectSeen then
		seen, edited = WG.MapProjectSeen.seen, WG.MapProjectSeen.edited
		WG.MapProjectSeen = nil
	end
	mapLibrary = require("luaui/Include/map_library").new({
		validateSlug = validateSlug,
		downloaded = touchRecent,
		isProjectBusy = function()
			return job ~= nil or loadJob ~= nil
		end,
	})
	widgetHandler:AddAction("mapproject", mapProjectAction, nil, "t")
	-- A fresh session's opening heightmap updates are not edits.
	dirtyGraceUntil = os.clock() + 8
	configureAutosave({})
	-- The first sweep of old snapshots a minute in, then every half hour.
	autosavePruneAt = os.clock() + 60
	-- Units export round-trip receivers (cmd_map_project_units.lua relays the
	-- synced walk through these; see stepUnits for why collection is synced).
	widgetHandler:RegisterGlobal("mapproject_units_save_begin", function(_count)
		unitsRx = { batches = {}, done = false }
	end)
	widgetHandler:RegisterGlobal("mapproject_units_save_data", function(payload)
		if unitsRx and type(payload) == "string" then
			unitsRx.batches[#unitsRx.batches + 1] = payload
		end
	end)
	widgetHandler:RegisterGlobal("mapproject_units_save_end", function(_count)
		if unitsRx then
			unitsRx.done = true
		end
	end)
	widgetHandler:RegisterGlobal("mapproject_units_save_denied", function(reason)
		unitsRx = { batches = {}, done = true, denied = tostring(reason or "export denied") }
	end)
	WG.MapProject = {
		library = mapLibrary,
		save = startSave,
		validateSlug = validateSlug,
		open = openProject,
		listDetailed = listProjectsDetailed,
		-- openStaged(slug, { transform = ... }): the map transform's restart. The
		-- staged project is scratch (no recent entry), and the transform travels
		-- in the pointer so the heightmap phase can replay through it.
		openStaged = function(slug, opts)
			return openProject(slug, { transform = opts and opts.transform, staging = true })
		end,
		-- One known slug's entry, read from its manifest rather than found by
		-- walking folders, so a project that landed this session is visible.
		describe = describeProject,
		delete = deleteProject,
		deleteFolder = deleteFolder,
		move = moveProject,
		-- rename(slug, newLeaf) -> true, newSlug: a move within the folder,
		-- and the manifest's name follows.
		rename = renameProject,
		hasUnitsSection = projectHasUnits,
		exists = projectExists,
		-- export(slug?, { name, version, description, author }) -> report | nil, why: the saved
		-- project as map archive files (FILE > EXPORT MAP); slug defaults to current().
		export = exportProject,
		exportsDir = EXPORTS_DIR,
		-- Slug of the project this session was loaded from or last saved to
		-- (nil until then): the FILE > Save target.
		current = function()
			return currentSlug
		end,
		-- Unsaved changes. Tools call markDirty when they change the map; the
		-- terraform UI polls the terrain version for the heightmap. Cleared by
		-- a finished save or load.
		markDirty = function(source)
			edited[source] = TOOL_OF[source] and WG[TOOL_OF[source]]
			if loadJob or job or os.clock() < dirtyGraceUntil then
				return
			end
			dirtyCount = dirtyCount + 1
		end,
		isDirty = function()
			return dirtyCount > 0
		end,
		-- (phase, total, phaseName) of the running load, nil when idle: the
		-- status strip draws a LOADING bar from it after the restart.
		loadProgress = function()
			if not loadJob then
				return nil
			end
			local index = math.min((tonumber(loadJob.phase) or 0) + 1, #LOAD_PHASES)
			local entry = LOAD_PHASES[index] or {}
			return index, #LOAD_PHASES, entry.name or ""
		end,
		-- (step, total, stepName, kind) of the running save, nil when idle, for
		-- the status-strip bar; kind is "save" or "autosave".
		saveProgress = function()
			if not job then
				return nil
			end
			local step = math.min(job.step, #STEPS)
			return step, #STEPS, STEPS[step] and STEPS[step].name or "", job.autosave and "autosave" or "save"
		end,
		-- Completed receipt {done, ok, slug, uploadReady}; same object returned by save.
		lastSave = function()
			return lastSaveInfo
		end,
		-- Autosave (Settings > General). setAutosave({enabled, minutes, keepDays,
		-- keepLatestDays}) from the panel; listAutosaves for the Projects
		-- window's Autosaves view; autosaveNow(force) is the console action; the
		-- prune plan is exposed for the spec. lastAutosave is the receipt of the
		-- newest snapshot (the manual receipt in lastSave is never an autosave).
		setAutosave = configureAutosave,
		listAutosaves = listAutosaves,
		autosaveNow = autosaveNow,
		autosavePrunePlan = autosavePrunePlan,
		lastAutosave = function()
			return lastAutosaveInfo
		end,
		-- callback(entries) on success, callback(nil, reason) on failure
		requestUnits = requestUnits,
		isBusy = function()
			return job ~= nil or loadJob ~= nil or mapLibrary.isBusy()
		end,
		isLoading = function()
			return loadJob ~= nil
		end,
	}
	-- A transform's staging folder must outlive its own load: the start script
	-- points the session's DNTS textures there until the map is saved elsewhere.
	-- So it is swept on the next start that is not a project load.
	if not readPointer() then
		-- ... nor one this session still keeps its work in (a /luaui reload before the save)
		if not (sourceSlug and sourceSlug:sub(1, #TRANSFORM_DIR + 1) == TRANSFORM_DIR .. "/") then
			clearTransformStaging()
		end
		-- A compiled map's placements whose feature def this game lacks were skipped by the
		-- feature gadget: carry them into every save of this session, as a project load does.
		local mapSet = "mapconfig/featureplacer/set.lua"
		local ok, set = false, nil
		if VFS.FileExists(mapSet, VFS.MAP) then
			ok, set = pcall(VFS.Include, mapSet, {}, VFS.MAP)
		end
		if ok and type(set) == "table" and set.exporter == "terraform-brush" then
			loadCarry.features = unknownFeatures(set.objectlist)
		end
		if sourceSlug then
			recallCarry()
		end
	end
	maybeStartLoad()
end

function widget:Update(dt)
	if mapLibrary then
		mapLibrary.update(dt)
	end
	if envRestorePending then
		local ui = WG.TerraformBrushUI
		if ui and ui.restoreEnvState then
			ui.restoreEnvState(envState or loadCarry.env)
			envRestorePending = false
		end
	end
	autosaveTick()
end

-- Which project is open, across a /luaui reload of the same game. The tools' own state is
-- gone then, so only the sections without a tool stay marked as seen.
local function gameKey()
	-- Before the start there is no ID, but a /luaui reload stays within one draw frame.
	return Spring.GetGameRulesParam("GameID") or (Game.mapName .. " pregame " .. Spring.GetDrawFrame())
end

function widget:GetConfigData()
	local ui = WG.TerraformBrushUI
	local engineHeld = {}
	for name, by in pairs(seen) do
		if by == true then
			engineHeld[#engineHeld + 1] = name
		end
	end
	return {
		gameID = gameKey(),
		current = currentSlug,
		source = sourceSlug,
		seen = engineHeld,
		dirty = dirtyCount > 0,
		lost = projectLost,
		env = ui and ui.getEnvState and ui.getEnvState() or nil,
	}
end

function widget:SetConfigData(data)
	if data.gameID ~= gameKey() then
		local noID = not data.gameID or data.gameID:find(" pregame ", 1, true)
		projectLost = noID and (data.current or data.source or data.lost) and true or false
		return
	end
	projectLost = data.lost == true
	currentSlug, sourceSlug = data.current, data.source
	for _, name in ipairs(data.seen or {}) do
		seen[name] = true
	end
	dirtyCount = data.dirty and 1 or 0
	envState = data.env
	if sourceSlug and sourceSlug:sub(1, #AUTOSAVE_DIR + 1) == AUTOSAVE_DIR .. "/" then
		autosaveLoadedSlug = sourceSlug
	end
end

function widget:Shutdown()
	WG.MapProject = nil
	WG.MapProjectSeen = { seen = seen, edited = edited } -- a full LuaUI reload starts a new WG
	widgetHandler:RemoveAction("mapproject")
	widgetHandler:DeregisterGlobal("mapproject_units_save_begin")
	widgetHandler:DeregisterGlobal("mapproject_units_save_data")
	widgetHandler:DeregisterGlobal("mapproject_units_save_end")
	widgetHandler:DeregisterGlobal("mapproject_units_save_denied")
	if job then
		echoP("save aborted by widget shutdown — project may be incomplete (no manifest written)")
		job.result.done = true
		job.result.ok = false
		job.result.uploadReady = false
		job = nil
	end
	if loadJob then
		echoP("project load interrupted by widget shutdown — it will resume from the phase journal on reload")
		loadJob = nil
	end
end
