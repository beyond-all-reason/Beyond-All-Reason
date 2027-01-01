-- see alldefs.lua for documentation
local system = VFS.Include("gamedata/system.lua")
local alldefs = require("gamedata/alldefs_post")
local savedefs = require("gamedata/post_save_to_customparams")

local unitDef_Post = alldefs.UnitDef_Post
local saveDefToCustomParams = savedefs.SaveDefToCustomParams

local scavengersEnabled = false
if Spring.GetTeamList then
	local teamList = Spring.GetTeamList()
	for _, teamID in ipairs(teamList) do
		local luaAI = Spring.GetTeamLuaAI(teamID)
		if luaAI and luaAI:find("Scavengers") then
			scavengersEnabled = true
		end
	end
end

local modOptions = Spring.GetModOptions()
if
	modOptions.ruins == "enabled"
	or modOptions.forceallunits == true
	or modOptions.zombies ~= "disabled"
	or (GG and GG.Zombies and GG.Zombies.IdleMode == true)
then
	scavengersEnabled = true
end

local regularUnitDefs = {}
local scavengerUnitDefs = {}

local function normalizeUnitDef(unitDef)
	system.lowerkeys(unitDef)
	table.ensureTable(unitDef, "customparams")
	table.ensureTable(unitDef, "buildoptions")
	table.ensureTable(unitDef, "weapondefs")
	table.ensureTable(unitDef, "weapons")
end

for name, unitDef in pairs(UnitDefs) do
	regularUnitDefs[name] = unitDef
	normalizeUnitDef(unitDef)
end

local function getFilePath(filename, path)
	local files = VFS.DirList(path, "*.lua")
	for i = 1, #files do
		if path .. filename == files[i] then
			return path
		end
	end
	local subdirs = VFS.SubDirs(path)
	for i = 1, #subdirs do
		local result = getFilePath(filename, subdirs[i])
		if result then
			return result
		end
	end
	return false
end

local function bakeUnitDefs()
	for name, unitDef in pairs(regularUnitDefs) do
		-- usable when baking ... keeping subfolder structure
		local filepath = getFilePath(name .. ".lua", "units/")
		if filepath then
			if
				not unitDef.customparams.subfolder
				or string.sub(filepath, 7, #filepath - 1) ~= string.lower(unitDef.customparams.subfolder)
			then
				unitDef.customparams.subfolder = string.sub(filepath, 7, #filepath - 1) -- not that this always gets to be lowercase despite whatever it is in the repo
			end
		end
		saveDefToCustomParams("UnitDefs", name, unitDef)
	end
end

-- Special variant of table.merge:
-- Since nil values are ignored when iterating with keys, here the string 'nil' gets converted to nil
-- Normally an empty table as value will be ignored when merging, but here, it will overwrite with the empty table
local function tableMergeSpecial(t1, t2)
	local newTable = table.copy(t1)

	for k, v in pairs(t2) do
		if type(v) == "table" then
			if next(v) == nil then
				newTable[k] = v
			else
				if type(newTable[k] or false) == "table" then
					newTable[k] = tableMergeSpecial(newTable[k] or {}, t2[k] or {})
				else
					newTable[k] = v
				end
			end
		else
			if v == "nil" then
				newTable[k] = nil
			else
				newTable[k] = v
			end
		end
	end

	return newTable
end

local function getDimensions(scale)
	if not scale then
		return false
	end
	local dimensionsStr = string.split(scale, " ")
	-- string conversion (required for MediaWiki export)
	local dimensions = {}
	for i, v in pairs(dimensionsStr) do
		dimensions[i] = tonumber(v)
	end
	local largest = (dimensions and dimensions[1] and tonumber(dimensions[1])) or 0
	for i = 2, 3 do
		largest = math.max(largest, (dimensions and dimensions[i] and tonumber(dimensions[i])) or 0)
	end
	return dimensions, largest
end

local function isSelectionHeightUnscaled(volumeType)
	local kind = volumeType:sub(1, 1)
	return kind == "b" or (kind == "c" and volumeType:sub(-1) == "y")
end

local function matchSelectionVolumeHeight(ud)
	local collisionType = string.lower(ud.collisionvolumetype or "sphere")
	local selectionType = string.lower(ud.selectionvolumetype or collisionType)
	if not isSelectionHeightUnscaled(selectionType) then
		return
	end

	local col, colMax = getDimensions(ud.collisionvolumescales)
	local sel, selMax = getDimensions(ud.selectionvolumescales)
	-- Recoil uses a model-based volume when all three scales are at most 1.
	if not col or not sel or colMax <= 1 or selMax <= 1 then
		return
	end

	---@type number
	local height = math.max(1, col[2] or 0)
	local kind, axis = collisionType:sub(1, 1), collisionType:sub(-1)
	if kind == "c" and axis ~= "y" then
		-- A horizontal cylinder's two cross-section axes share the larger scale.
		height = math.max(height, col[axis == "x" and 3 or 1] or 0)
	elseif kind == "e" then
		-- Recoil clamps ellipsoid axes to 2% of the largest axis.
		height = math.max(height, colMax * 0.02)
	elseif kind ~= "b" and kind ~= "c" then
		height = colMax
	end

	local x, z = sel[1] or 1, sel[3] or 1
	if height ~= math.max(1, sel[2] or 0) and math.max(x, height, z) > 1 then
		ud.selectionvolumescales = x .. " " .. height .. " " .. z
	end
end

local function enlargeSelectionVolumes()
	local VISUALIZE_SELECTION_VOLUME = false
	local CYL_SCALE = 1.1
	local CYL_LENGTH = 0.85
	local CYL_ADD = 4
	local SEL_SCALE = 1.22
	local STATIC_SEL_SCALE = 1.15

	for name, ud in pairs(UnitDefs) do
		local scale = STATIC_SEL_SCALE
		if ud.maxacc and ud.maxacc > 0 and ud.canmove then
			scale = SEL_SCALE
		end
		if ud.customparams.selectionscalemult then
			scale = ud.customparams.selectionscalemult
		end

		if ud.collisionvolumescales or ud.selectionvolumescales then
			-- Do not override default colvol because it is hard to measure.

			if ud.selectionvolumescales then
				local dim = getDimensions(ud.selectionvolumescales)
				ud.selectionvolumescales = math.ceil(dim[1] * scale)
					.. " "
					.. math.ceil(dim[2] * scale)
					.. " "
					.. math.ceil(dim[3] * scale)
			else
				local size = math.max(ud.footprintx or 0, ud.footprintz or 0) * 15
				if size > 0 then
					local dimensions, largest = getDimensions(ud.collisionvolumescales)
					local x, y, z = size, size, size
					if size > largest then
						ud.selectionvolumeoffsets = ud.selectionvolumeoffsets or "0 0 0"
						ud.selectionvolumetype = ud.selectionvolumetype or "ellipsoid"
					elseif string.lower(ud.collisionvolumetype) == "cylx" then
						ud.selectionvolumeoffsets = ud.selectionvolumeoffsets or ud.collisionvolumeoffsets or "0 0 0"
						x = dimensions[1] * CYL_LENGTH
						y = math.max(dimensions[2], math.min(size, CYL_ADD + dimensions[2] * CYL_SCALE))
						z = math.max(dimensions[3], math.min(size, CYL_ADD + dimensions[3] * CYL_SCALE))
						ud.selectionvolumetype = ud.selectionvolumetype or ud.collisionvolumetype
					elseif string.lower(ud.collisionvolumetype) == "cyly" then
						ud.selectionvolumeoffsets = ud.selectionvolumeoffsets or ud.collisionvolumeoffsets or "0 0 0"
						x = math.max(dimensions[1], math.min(size, CYL_ADD + dimensions[1] * CYL_SCALE))
						y = dimensions[2] * CYL_LENGTH
						z = math.max(dimensions[3], math.min(size, CYL_ADD + dimensions[3] * CYL_SCALE))
						ud.selectionvolumetype = ud.selectionvolumetype or ud.collisionvolumetype
					elseif string.lower(ud.collisionvolumetype) == "cylz" then
						ud.selectionvolumeoffsets = ud.selectionvolumeoffsets or ud.collisionvolumeoffsets or "0 0 0"
						x = math.max(dimensions[1], math.min(size, CYL_ADD + dimensions[1] * CYL_SCALE))
						y = math.max(dimensions[2], math.min(size, CYL_ADD + dimensions[2] * CYL_SCALE))
						z = dimensions[3] * CYL_LENGTH
						ud.selectionvolumetype = ud.selectionvolumetype or ud.collisionvolumetype
					elseif string.lower(ud.collisionvolumetype) == "box" then
						ud.selectionvolumeoffsets = ud.selectionvolumeoffsets or "0 0 0"
						x = dimensions[1]
						y = dimensions[2]
						z = dimensions[3]
						ud.selectionvolumetype = ud.selectionvolumetype or ud.collisionvolumetype
					end
					ud.selectionvolumescales = math.ceil(x * scale)
						.. " "
						.. math.ceil(y * scale)
						.. " "
						.. math.ceil(z * scale)
					local speed = tonumber(ud.speed) or math.abs(tonumber(ud.maxvelocity) or 0)
					if not ud.canfly and speed <= 0 and not ud.customparams.selectionscalemult then
						matchSelectionVolumeHeight(ud)
					end
				end
			end
		else
			ud.customparams.lua_selection_scale = scale -- Scale default colVol units in lua, where we can read their model radius.
		end

		if VISUALIZE_SELECTION_VOLUME then
			if ud.selectionvolumescales then
				ud.collisionvolumeoffsets = ud.selectionvolumeoffsets
				ud.collisionvolumescales = ud.selectionvolumescales
				ud.collisionvolumetype = ud.selectionvolumetype
			end
		end
	end
end

local function preProcessUnitDefs()
	enlargeSelectionVolumes()
end

local function createScavengerUnitDefs()
	local customScavDefs = require("gamedata/scavengers/unitdef_changes")

	for name, unitDef in pairs(UnitDefs) do
		if not string.find(name, "_scav") and not string.find(name, "critter") and not string.find(name, "raptor") then
			local scavName = name .. "_scav"
			if customScavDefs[name] ~= nil then
				scavengerUnitDefs[scavName] = tableMergeSpecial(unitDef, customScavDefs[name])
			else
				scavengerUnitDefs[scavName] = table.copy(unitDef)
			end

			scavengerUnitDefs[scavName].customparams.fromunit = name
		end
	end

	for name, unitDef in pairs(scavengerUnitDefs) do
		UnitDefs[name] = unitDef
	end
end

local function applyAimFromEstimates()
	-- Measure against the unmodified aim piece when regenerating these estimates.
	local roster = modOptions.aimfit_roster
	if roster == true or roster == 1 or roster == "1" then
		return
	end
	-- Where each weapon's muzzle ends up once its script has aimed, so the engine's
	-- pre-aim line-of-fire test does not run from the AimFromWeapon piece (aimFromEstimate
	-- weapon tag). Generated by tools/aimfit, see tools/aimfit/README.md; a value written in
	-- the unit file itself takes precedence, and tweakunits can still override both.
	local estimates = VFS.Include("gamedata/aim_from_estimates.lua")
	for unitName, weapons in pairs(estimates.weapons) do
		local unitDef = UnitDefs[unitName]
		if unitDef and unitDef.weapons then
			for slot, estimate in pairs(weapons) do
				local weapon = unitDef.weapons[slot]
				if weapon and weapon.aimfromestimate == nil then
					weapon.aimfromestimate = estimate
				end
			end
		end
	end
end

-- A tweak that fails is only reported here, in the defs environment, which has no way to
-- reach LuaUI except through the defs it produces. Each failure is stashed on the
-- commander defs - the ones present in every game - so the game info panel can say a tweak
-- was not applied rather than listing it as a setting that took effect.
local tweakFailures = {}
local tweakErrorCarriers = { "armcom", "corcom", "legcom" }

local function recordTweakFailure(name, message)
	-- Tab between the option and its message, newline between records: a Lua error message
	-- carries neither, so the panel can split them apart again.
	tweakFailures[#tweakFailures + 1] = name .. "\t" .. (string.gsub(tostring(message), "%s+", " "))
end

local function publishTweakFailures()
	if #tweakFailures == 0 then
		return
	end

	local text = table.concat(tweakFailures, "\n")
	for _, name in ipairs(tweakErrorCarriers) do
		local unitDef = UnitDefs[name]
		if unitDef then
			unitDef.customparams = unitDef.customparams or {}
			unitDef.customparams.tweak_errors = text
		end
	end
end

-- A value as the tweak records write it: as Lua would (a string in quotes), empty for nothing and "{}" for a table,
-- with no tab or line break inside, since those separate the records.
local function recordValue(v)
	if v == nil then
		return ""
	elseif type(v) == "table" then
		return "{}"
	elseif type(v) == "string" then
		local s = string.gsub(v, "\\", "\\\\")
		s = string.gsub(s, '"', '\\"')
		s = string.gsub(s, "\t", "\\t")
		s = string.gsub(s, "\r", "\\r")
		s = string.gsub(s, "\n", "\\n")
		return '"' .. s .. '"'
	end
	return tostring(v)
end

-- What a tweakunits overwrote, so the game info panel and the unit stats can say what a
-- value used to be rather than only what it is now. This is the one case where the before
-- is knowable cheaply: the tweak is a table, so the paths it sets are the paths to read first.
-- One "path\told\tnew" record per value set.
--
-- It rides on the unit's own customparams because that is where per-unit data belongs and
-- because the defs are the only thing this environment can hand to LuaUI at all.
local function recordOverwritten(unitDef, tweak, path, out)
	for key, value in pairs(tweak) do
		local here = path == "" and tostring(key) or (path .. "." .. tostring(key))
		local current = unitDef and unitDef[key]
		if type(value) == "table" then
			-- A path that opens a sub-table is not a value anyone set; its leaves are.
			recordOverwritten(type(current) == "table" and current or nil, value, here, out)
		elseif type(current) ~= "table" then
			-- Empty means there was nothing there before, which the panel reads as new.
			out[#out + 1] = here .. "\t" .. recordValue(current) .. "\t" .. recordValue(value)
		end
	end
end

-- What a tweakdefs snippet changed. A snippet is code, so the only way to know is to compare
-- every unit with a copy from before it ran - paid for only in a game that sets one.
local function copyUnitDefs()
	local copies = {}
	for name, unitDef in pairs(UnitDefs) do
		if type(unitDef) == "table" then
			copies[name] = table.copy(unitDef)
		end
	end
	return copies
end

local function joinPath(path, key)
	key = string.lower(tostring(key))
	return path == "" and key or (path .. "." .. key)
end

-- The values that differ between a unit's copy from before a snippet and the unit after it,
-- as "path\told\tnew" records (keys lowercased, as the defs have them). A sub-table that came
-- is recorded as its values, one that went as "{}". (A path is only made where something
-- differs: most of a unit does not.)
local function recordChanged(before, after, path, out, depth)
	if depth > 8 then
		return
	end
	for key, old in pairs(before) do
		local new = after[key]
		if old ~= new then
			if type(old) == "table" and type(new) == "table" then
				recordChanged(old, new, joinPath(path, key), out, depth + 1)
			else
				out[#out + 1] = joinPath(path, key) .. "\t" .. recordValue(old) .. "\t" .. recordValue(new)
			end
		end
	end
	for key, new in pairs(after) do
		if before[key] == nil then
			local lower = string.lower(tostring(key))
			local here = joinPath(path, key)
			-- A snippet writing metalCost sets what normalizing later puts in metalcost.
			local old = lower ~= key and before[lower] or nil
			if type(new) == "table" then
				recordChanged(type(old) == "table" and old or {}, new, here, out, depth + 1)
			elseif old ~= new then
				out[#out + 1] = here .. "\t" .. recordValue(old) .. "\t" .. recordValue(new)
			end
		end
	end
end

-- Leaves what a snippet changed on the units it changed, appended per slot: tweakdefs_changed
-- holds "slot\tpath\told\tnew" records, tweakdefs_added the slots that added the unit.
local function recordTweakdefs(slot, before)
	for name, unitDef in pairs(UnitDefs) do
		if type(unitDef) == "table" then
			local was = before[name]
			local changed = {}
			if was then
				recordChanged(was, unitDef, "", changed, 1)
			end
			if not was or #changed > 0 then
				unitDef.customparams = unitDef.customparams or {}
				local cp = unitDef.customparams
				if not was then
					cp.tweakdefs_added = (cp.tweakdefs_added and cp.tweakdefs_added .. "\n" or "") .. slot
				else
					for i = 1, #changed do
						changed[i] = slot .. "\t" .. changed[i]
					end
					cp.tweakdefs_changed = (cp.tweakdefs_changed and cp.tweakdefs_changed .. "\n" or "")
						.. table.concat(changed, "\n")
				end
			end
		end
	end
end

local function preProcessTweakOptions()
	local modOptions = {}
	if BAR.GetModOptionsCopy then
		modOptions = BAR.GetModOptionsCopy()
	end

	--------------------------------------------------------------------------------
	--------------------------------------------------------------------------------
	-- Balance Testing
	--

	local tweaks = {}
	for name, value in pairs(modOptions) do
		local tweakType = name:match("^tweak([a-z]+)%d*$")
		local index = tonumber(name:match("^tweak[a-z]+(%d*)$")) or 0
		if (tweakType == "defs" or tweakType == "units") and value ~= "" then
			table.insert(tweaks, { name = name, type = tweakType, index = index, value = value })
		end
	end

	table.sort(tweaks, function(a, b)
		-- Ensure that tweakunits are processed before tweakdefs
		-- This allows fine-tuning of tweaks using extended capabilities of tweakdefs
		if a.type == 'defs' and b.type == 'units' then
			return false
		elseif a.type == 'units' and b.type == 'defs' then
			return true
		end
		return a.index < b.index
	end)

	local shouldNormalizeUnitDefs = false

	for i = 1, #tweaks do
		local tweak = tweaks[i]
		local name = tweak.name
		if tweak.type == "defs" then
			local decodeSuccess, postsFuncStr = pcall(string.base64Decode, modOptions[name])
			if decodeSuccess then
				local postfunc, err = loadstring(postsFuncStr)
				if err then
					Spring.Echo("Error parsing modoption", name, "from string", postsFuncStr, "Error: " .. err)
					recordTweakFailure(name, err)
				else
					Spring.Echo("Loading " .. name .. " modoption")
					Spring.Echo(postsFuncStr)
					if postfunc then
						local before = copyUnitDefs()
						local success, result = pcall(postfunc)
						if success then
							shouldNormalizeUnitDefs = true -- tweakdefs can add or denormalize units
							recordTweakdefs(name, before)
						else
							Spring.Echo("Error executing tweakdef", name, postsFuncStr, "Error :" .. result)
							recordTweakFailure(name, result)
						end
					end
				end
			else
				Spring.Echo("Error parsing and decoding tweakdef", name, modOptions[name], "Error :" .. postsFuncStr)
				recordTweakFailure(name, postsFuncStr)
			end
		else
			local success, tweakunits, err = pcall(BAR.Utilities.CustomKeyToUsefulTable, modOptions[name])
			if success and not err then
				if type(tweakunits) == "table" then
					Spring.Echo("Loading " .. name .. " modoption")
					for unitName, ud in pairs(UnitDefs) do
						if tweakunits[unitName] then
							Spring.Echo("Loading tweakunits for " .. unitName)
							local lowered = system.lowerkeys(tweakunits[unitName])
							local overwritten = {}
							recordOverwritten(ud, lowered, "", overwritten)
							table.mergeInPlace(ud, lowered, true)
							normalizeUnitDef(ud) -- tweakunits can set required tables to nil
							if #overwritten > 0 then
								-- Appended, not replaced: a later slot can set a path an earlier one
								-- already did, and the first record is the one that predates them all.
								local was = ud.customparams.tweaked_from
								ud.customparams.tweaked_from = (was and was .. "\n" or "")
									.. table.concat(overwritten, "\n")
							end
						end
					end
				end
			else
				Spring.Echo("Failed to parse modoption", name, "with value", modOptions[name])
				recordTweakFailure(name, err or tweakunits)
			end
		end
	end

	if shouldNormalizeUnitDefs then
		for _, unitDef in pairs(UnitDefs) do
			normalizeUnitDef(unitDef)
		end
	end
end

local function postProcessAllUnitDefs()
	for name, unitDef in pairs(UnitDefs) do
		unitDef_Post(name, unitDef)
	end
end

local function postProcessRegularUnitDefs()
	-- nothing to do here yet :-)
end

local function postProcessScavengerUnitDefs()
	local scavPostProcessor = require("gamedata/scavengers/unitdef_post")
	for name, unitDef in pairs(scavengerUnitDefs) do
		unitDef = scavPostProcessor.ScavUnitDef_Post(name, unitDef)
	end
end

local function exportYardmaps()
	for _, unitDef in pairs(UnitDefs) do
		if unitDef.yardmap then
			unitDef.customparams.buildsquare_yardmap = unitDef.yardmap
		end
	end
end

local function processDeprecatedProperties()
	for _, unitDef in pairs(UnitDefs) do
		unitDef.customparams.maxthisunit = unitDef.maxthisunit or unitDef.unitrestricted
		unitDef.maxthisunit = nil
		unitDef.unitrestricted = nil
	end
end

--------------------------------------------------------------
-- UnitDef processing
--------------------------------------------------------------

alldefs.PrebakeUnitDefs()
if SaveDefsToCustomParams then
	bakeUnitDefs()
end

applyAimFromEstimates()
preProcessTweakOptions()
preProcessUnitDefs()
if scavengersEnabled then
	createScavengerUnitDefs()
end
postProcessAllUnitDefs()
postProcessRegularUnitDefs()
postProcessScavengerUnitDefs()
exportYardmaps()
processDeprecatedProperties()
publishTweakFailures()
