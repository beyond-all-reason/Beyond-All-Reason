local lfs = require("lfs")

local SpecEnv = VFS.Include("spec/support/spec_env.lua")

-- Names that are read without being declared in modoptions.lua, on purpose.
local UNDECLARED = {
	-- set by the launcher of a mission, a scenario or the mission editor
	editor_sandbox = true,
	mission_editor_play = true,
	missionoptions = true,
	scenariooptions = true,
	-- a start script key that is no mod option, read by cmd_idle_players.lua
	startpostype = true,
	-- an override of the start position tool, for a start script
	startpos_max_slope = true,
	-- game_battle_royale.lua, a disabled work in progress
	battle_royale_shrinktime = true,
	battle_royale_starttime = true,
	-- PvE spawners
	playableraptors = true,
	pve_rework = true,
	raptor_swarmmode = true,
	scav_swarmmode = true,
	scavspawnarea = true,
}

local ALIASES = { "modOptions", "modoptions", "modOpts" }

local function addLuaFiles(directory, files)
	for name in lfs.dir(directory) do
		local path = directory == "." and name or directory .. "/" .. name
		if name:match("%.lua$") then
			files[#files + 1] = path
		elseif not name:find(".", 1, true) and name ~= "spec" and lfs.attributes(path, "mode") == "directory" then
			-- a submodule is not this game's code
			if not lfs.attributes(path .. "/.git") then
				addLuaFiles(path, files)
			end
		end
	end
	return files
end

local function stripComments(source)
	local parts = {}
	local position = 1
	while true do
		local start = source:find("--", position, true)
		if not start then
			parts[#parts + 1] = source:sub(position)
			return table.concat(parts)
		end
		parts[#parts + 1] = source:sub(position, start - 1)

		local level = source:match("^%[(=*)%[", start + 2)
		if level then
			local _, stop = source:find("]" .. level .. "]", start, true)
			parts[#parts + 1] = source:sub(start, stop):gsub("[^\n]", "")
			position = (stop or #source) + 1
		else
			position = source:find("\n", start, true) or #source + 1
		end
	end
end

local function findReads(source)
	local reads = {}

	local function add(pattern)
		for name, position in source:gmatch(pattern) do
			local _, lineBreaks = source:sub(1, position - 1):gsub("\n", "")
			reads[#reads + 1] = { name = name, line = lineBreaks + 1 }
		end
	end

	source = stripComments(source)
	add("GetModOptions%(%)%s*%.%s*([%w_]+)()")
	add("GetModOptions%(%)%s*or%s*{}%s*%)%s*%.%s*([%w_]+)()")
	add("GetModOption%(%s*[\"']([%w_]+)[\"']()")

	local aliases = {}
	for _, alias in ipairs(ALIASES) do
		aliases[alias] = true
	end
	for alias in source:gmatch("([%w_]+)%s*=[^\n]*GetModOptions%(%)%s*[^%.%s]") do
		aliases[alias] = true
	end
	for alias in pairs(aliases) do
		add("%f[%w_.\"']" .. alias .. "%.([%w_]+)()")
		add("%f[%w_.\"']" .. alias .. "%[[\"']([%w_]+)[\"']%]()")
	end

	return reads
end

describe("mod option names", function()
	it("finds every form of a read", function()
		local names = {}
		for _, read in
			ipairs(findReads([=[
local a = Spring.GetModOptions().one
local b = (Spring.GetModOptions() or {}).two
local c = Spring.GetModOption("three")
local options = Spring.GetModOptions() or {}
local d = options.four or modOptions["five"]
-- modOptions.comment --[[ modOptions.comment
local e = other.modOptions.field --[[
modOptions.comment ]] or modOpts.six
]=]))
		do
			names[read.name] = read.line
		end

		assert.are.same({ one = 1, two = 2, three = 3, four = 5, five = 5, six = 8 }, names)
	end)

	it("are declared in modoptions.lua", function()
		local declared = {}
		for _, option in ipairs(SpecEnv.include(SpecEnv.new(), "modoptions.lua")) do
			declared[option.key] = true
		end

		local undeclared = {}
		local readCount = 0
		for _, path in ipairs(addLuaFiles(".", {})) do
			local source = VFS.LoadFile(path)
			if source:lower():find("modopt", 1, true) then
				for _, read in ipairs(findReads(source)) do
					readCount = readCount + 1
					if not declared[read.name] and not UNDECLARED[read.name] then
						undeclared[#undeclared + 1] = path .. ":" .. read.line .. " " .. read.name
					end
				end
			end
		end
		table.sort(undeclared)

		assert.are.same({}, undeclared)
		assert.is_true(readCount > 0, "found no mod option reads")
	end)
end)
