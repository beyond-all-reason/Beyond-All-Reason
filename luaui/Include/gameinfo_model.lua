-- What the game info panel shows (gui_gameinfo.lua draws it): the game, the map, every modoption that is set and
-- the decoded tweaks, grouped into blocks under the categories of its column, each row with what it says and its
-- tooltip; and the rows a view of them lists. A window requires this once (each require is a model of its own):
--   model.loadLabels()             the strings: before building, and again at a language change
--   model.buildContent()           reads the game: model.categories, model.blocks
--   model.layoutCode(o)            the tweaks' source as code rows for the list's width
--   model.rebuildRows(searchText)  model.rows (and model.rowsGen bumped) for model.selectedCategory, the search and
--                                  model.changedOnly
--   model.listUnits(strip)         the units a tweak listing names, for the strip of pictures over it
--   model.copyRows(from, to), model.codeRange()   source to the clipboard, and the rows of it listed
--   model.rehostText()             this game's map and changed settings as lobby commands (!map, !bset)
--   model.unitCategory(unitDefID)  the category a unit's block is listed under
--   model.readReclaimable()        the map's wrecks, once the game has loaded them
--   model.changedCount()           how much of the game is not the way it ships
-- An info row with a picture names a unit (row.picture, its unitDefID); a block marked derived lists what the game
-- worked out from its settings rather than a setting, and stays out of what rehostText hands over.

local Search = require("luaui/Include/search")
-- Tweaks arrive minified, as one enormous line; this lays them out again. Wanted rather
-- than required: the engine lists the game's files once at start, so a file added since is
-- invisible until the next one, and a hard include would take the whole panel down on a
-- /luaui reload rather than costing it only the formatting.
local okSource, LuaSource = pcall(VFS.Include, "luaui/Include/lua_source.lua")
if not okSource then
	LuaSource = nil
end

local mathFloor = math.floor
local mathMax = math.max
local mathMin = math.min
local tableInsert = table.insert

local model = {
	L = {},
	-- every row the panel can show, grouped into blocks; a block is one heading and the rows
	-- under it, and belongs to one category
	blocks = {},
	categories = {},
	-- what the list shows right now: the rows the category, the search and the filter left
	rows = {},
	-- bumped by rebuildRows, so a window knows the list behind it changed
	rowsGen = 0,
	-- the category picked, by its key, never its translated title, so a language change cannot
	-- strand it against titles that have all moved; nil is the All entry
	---@type string?
	selectedCategory = nil,
	changedOnly = false,
}
local L = model.L

local colorTitle = "\255\235\235\235"
local colorDim = "\255\160\160\160"
local colorCode = "\255\170\185\200"
-- Decoded tweaks are source, and source is far easier to scan in colour. Keyed by the kind
-- lua_source lexed each token as; a kind with no entry here reads as a plain name.
local codeColors = {
	comment = "\255\125\140\155",
	keyword = "\255\198\146\234",
	string = "\255\180\215\140",
	number = "\255\240\165\125",
	call = "\255\130\170\245",
	op = "\255\135\185\205",
	-- Commas, dots and brackets are most of any source; tinting them like the arithmetic
	-- turns the highlighting into noise, so they stay close to the plain text.
	punct = "\255\140\148\156",
}
model.codeColors = codeColors

local blocks = {}
local categories = {}
local categoryIndex = {}
-- what the picture after a buildoptions entry takes out of its line, in characters
local optionChars = 0

----------------------------------------------------------------
-- The game's own settings
----------------------------------------------------------------

local raptorsEnabled = BAR.Utilities.Gametype.IsRaptors()
local scavengersEnabled = BAR.Utilities.Gametype.IsScavengers()

local tidal = Game.tidal
local map_tidal = Spring.GetModOptions().map_tidal
local reclaimableMetal = 0
local reclaimableEnergy = 0

if map_tidal == "unchanged" then
elseif map_tidal == "low" then
	tidal = 13
elseif map_tidal == "medium" then
	tidal = 18
elseif map_tidal == "high" then
	tidal = 23
end

if Spring.GetTidal then
	tidal = Spring.GetTidal()
end

-- The gamemode sections only describe the gamemode that is running: outside it their
-- options are inert, and listing sixty of them buries the ones that do something.
local function sectionApplies(section)
	if section == "raptor_defense_options" then
		return raptorsEnabled
	end
	if section == "scav_defense_options" then
		return scavengersEnabled
	end
	return true
end

-- modoptions.lua carries the options, the sections they are grouped under, and the
-- defaults every value is compared against.
local optionDefs = {}
local sectionOrder = {}
local sectionNames = {}
local declared = require("modoptions") ---@type table[]
for _, o in ipairs(declared) do
	if o.type == "section" then
		sectionOrder[#sectionOrder + 1] = o.key
		sectionNames[o.key] = o.name
	elseif o.key ~= "sub_header" then
		-- A key can be declared by two sections - raptors and scavengers both carry
		-- initialbox - and the one whose gamemode is running is the one that owns it.
		if not optionDefs[o.key] or sectionApplies(o.section) then
			optionDefs[o.key] = {
				name = o.name,
				desc = o.desc,
				def = o.def,
				min = o.min,
				max = o.max,
				section = o.section,
			}
		end
	end
end

local modoptions = BAR.GetModOptionsCopy() ---@type table<string, any>

-- options that aren't worth listing: modoptions.lua layout helpers and values fed by
-- spads/lobby
---@type table<string, boolean>
local ignoredModoptions = {
	sub_header = true,
	dummyboolfeelfreetotouch = true,
}
local function isIgnoredModoption(key)
	return ignoredModoptions[key] or string.sub(key, 1, 5) == "date_"
end

-- Map metadata the lobby fills in: listed, but not something a player needs flagged, so
-- it stays out of the change count and the changed-only filter.
local unflaggedModoptions = {
	mapmetadata_startpos = true,
	mapmetadata_startboxes_set = true,
	mapmetadata_startbox_override = true,
}

-- What puts an option in the Map category instead of the section it was declared under.
-- Matched on the key, so an option added later lands there without this list growing.
local mapOptionMarkers = { "map", "startpos", "startbox", "start_boxes" }
local function isMapOption(key)
	for i = 1, #mapOptionMarkers do
		if string.find(key, mapOptionMarkers[i], 1, true) then
			return true
		end
	end
	return false
end

-- The numbered tweak slots (tweakdefs, tweakdefs1 .. tweakdefs29) each get their own
-- block, so a game using several of them shows which snippet came from where.
local function tweakSlot(key)
	local kind, n = string.match(key, "^(tweak[du]%a+)(%d*)$")
	if kind ~= "tweakdefs" and kind ~= "tweakunits" then
		return nil
	end
	return kind, tonumber(n) or 0
end

local function stripColorCodes(str)
	return (string.gsub(str, "\255...", ""))
end

-- modoption names/descriptions live in language/<lang>/interface.json under the
-- 'modoptions' namespace, the (english) texts inside modoptions.lua are the fallback for
-- options that aren't translated yet
local function getModoptionName(key)
	local default = optionDefs[key] and optionDefs[key].name
	default = default and stripColorCodes(default) or key
	-- a few names are multi line (lobby layout), here they are shown on a single row
	return (string.gsub(BAR.I18N("modoptions." .. key .. ".name", { default = default }), "%s*\n%s*", " "))
end

local function getSectionName(key)
	local default = sectionNames[key] and stripColorCodes(sectionNames[key]) or key
	return BAR.I18N("modoptions." .. key .. ".name", { default = default })
end

local function appendTooltipLine(str, line)
	return (str ~= "" and str .. "\n" or "") .. line
end

-- description, allowed range, and (when the option isn't at its default) the value it
-- normally has
local function getModoptionTooltipText(key, showDefault)
	local option = optionDefs[key]
	local str =
		BAR.I18N("modoptions." .. key .. ".desc", { default = option and stripColorCodes(option.desc or "") or "" })
	if option then
		if option.min and option.max then
			str = appendTooltipLine(
				str,
				colorDim .. BAR.I18N("ui.gameInfo.range") .. ": " .. colorTitle .. option.min .. "  -  " .. option.max
			)
		end
		if showDefault and option.def ~= nil then
			str = appendTooltipLine(
				str,
				colorDim .. BAR.I18N("ui.gameInfo.default") .. ": " .. colorTitle .. tostring(option.def)
			)
		end
	end
	return (str ~= "" and str .. "\n\n" or "") .. colorDim .. key
end

-- Lua's reserved words. A field named after one cannot be written as a bare name.
local reservedWords = "and break do else elseif end false for function if in local nil not or "
	.. "repeat return then true until while"
local luaKeywords = {}
for word in string.gmatch(reservedWords, "%S+") do
	luaKeywords[word] = true
end

-- A value written the way Lua would have it, not the way it prints. Tweakunits is rebuilt
-- from a parsed table rather than listed as it arrived, and what is rebuilt here is meant
-- to be copied back into a file - so a string needs its quotes, and whatever is inside them
-- needs escaping.
local function luaValue(v)
	if type(v) ~= "string" then
		return tostring(v)
	end

	local str = string.gsub(v, "\\", "\\\\")
	str = string.gsub(str, '"', '\\"')
	-- A literal newline or tab would also break the one-line-per-field layout.
	str = string.gsub(str, "\n", "\\n")
	str = string.gsub(str, "\r", "\\r")
	str = string.gsub(str, "\t", "\\t")

	return '"' .. str .. '"'
end

local function valueKind(v)
	if type(v) == "number" then
		return "number"
	elseif type(v) == "boolean" then
		return "keyword"
	end

	return "string"
end

-- The key of a field: a bare name where Lua allows one, in brackets where it does not -
-- a number, or anything that is not a plain identifier.
local function addKeyParts(k, parts)
	if type(k) == "string" and string.find(k, "^[%a_][%w_]*$") and not luaKeywords[k] then
		parts[#parts + 1] = { s = k, k = "name" }

		return
	end

	parts[#parts + 1] = { s = "[", k = "punct" }
	parts[#parts + 1] = { s = luaValue(k), k = valueKind(k) }
	parts[#parts + 1] = { s = "]", k = "punct" }
end

-- What a tweakunits overwrote on this unit: the paths it set, against the values that were
-- there before. gamedata/unitdefs_post.lua records it while it still can - the before only
-- exists in the defs environment, and only until the tweak is applied. A record is
-- "path\told\tnew" (a game from before the new value was recorded has "path\told").
local function overwrittenFor(name)
	local def = UnitDefNames[name]
	local recorded = def and def.customParams and def.customParams.tweaked_from
	if not recorded then
		return nil
	end

	local out = {}
	for line in string.gmatch(recorded, "[^\n]+") do
		local path, value = string.match(line, "^([^\t]*)\t([^\t]*)")
		-- First wins: the slots were applied in order, so the earliest record for a path is
		-- the one that predates all of them.
		if path and out[path] == nil then
			out[path] = value
		end
	end

	return out
end

-- What a value used to be, and how far it moved when both ends are numbers. The percentage
-- is of the old value, so a metalcost going 380 to 520 reads as +37%. Left off when it
-- rounds to nothing, where it would say less than the two numbers already do, and when the
-- old value was zero, which nothing can be a percentage of.
local function changeNote(old, new)
	if old == "" then
		return L.wasNew
	end

	local note = L.was .. " " .. old
	local before = tonumber(old)
	if before and before ~= 0 and type(new) == "number" then
		local pct = (new - before) / before * 100
		-- Away from zero on a half, so a drop and a rise of the same size round alike.
		pct = pct >= 0 and mathFloor(pct + 0.5) or -mathFloor(-pct + 0.5)
		if pct ~= 0 then
			note = note .. string.format(" (%+d%%)", pct)
		end
	end

	return note
end

-- What a tweakdefs snippet changed comes back as the values unitdefs_post.lua recorded: these stand for a value it
-- took away (listed as nil) and one that is a table (listed as {}).
local REMOVED = {}
local SUBTABLE = {}
local unescapes = { n = "\n", t = "\t", r = "\r", ['"'] = '"', ["\\"] = "\\" }

-- A recorded value as the Lua value it was written from.
local function recordedValue(s)
	if s == "" then
		return REMOVED
	elseif s == "{}" then
		return SUBTABLE
	elseif s == "true" or s == "false" then
		return s == "true"
	end
	local quoted = string.match(s, '^"(.*)"$')
	if quoted then
		return (string.gsub(quoted, "\\(.)", unescapes))
	end
	return tonumber(s) or s
end

-- A table's keys in a fixed order: numbers first and counting up, then names alphabetically.
local function sortedKeys(t)
	local keys = {}
	for k in pairs(t) do
		keys[#keys + 1] = k
	end
	table.sort(keys, function(a, b)
		local ta, tb = type(a), type(b)
		if ta ~= tb then
			return ta < tb
		elseif ta == "number" or ta == "string" then
			return a < b
		end
		return tostring(a) < tostring(b)
	end)
	return keys
end

-- Flattens a tweakunits def table into one source line per field, in the shape
-- lua_source.format hands back - parts carrying their own kind - so both kinds of tweak
-- lay out and colour through the same code. Every field is separated the way Lua needs it:
-- what is listed here is source someone can take away, not a readout of it.
local function collectDefLines(t, lines, depth, path, was)
	if depth > 10 then
		lines[#lines + 1] = { depth = depth, parts = { { s = "...", k = "comment" } } }
		return
	end
	for _, k in ipairs(sortedKeys(t)) do
		local v = t[k]
		local parts = {}
		addKeyParts(k, parts)
		parts[#parts + 1] = { s = " = ", k = "op" }
		-- Lowercased, because that is how the defs pass had the keys when it read the values
		-- this is about to be compared against.
		local here = string.lower(tostring(k))
		if path ~= "" then
			here = path .. "." .. here
		end
		if type(v) == "table" and v ~= REMOVED and v ~= SUBTABLE then
			parts[#parts + 1] = { s = "{", k = "punct" }
			lines[#lines + 1] = { depth = depth, parts = parts }
			collectDefLines(v, lines, depth + 1, here, was)
			lines[#lines + 1] = { depth = depth, parts = { { s = "},", k = "punct" } } }
		else
			if v == REMOVED then
				parts[#parts + 1] = { s = "nil", k = "keyword" }
			elseif v == SUBTABLE then
				parts[#parts + 1] = { s = "{}", k = "punct" }
			else
				parts[#parts + 1] = { s = luaValue(v), k = valueKind(v) }
			end
			parts[#parts + 1] = { s = ",", k = "punct" }
			-- Said as a comment, so the line still reads as the source it is and still copies
			-- as source. An empty record means there was nothing there before.
			local old = was and was[here]
			if old then
				parts[#parts + 1] = { s = "  -- " .. changeNote(old, v), k = "comment" }
			end
			-- A build option is a unit's name, and a name is not what most people know a unit
			-- by, so the line ends in a picture of the unit it adds.
			local option = path == "buildoptions" and type(v) == "string" and UnitDefNames[string.lower(v)]
			lines[#lines + 1] = { depth = depth, parts = parts, optionUnitDefID = option and option.id or nil }
		end
	end
end

-- A tweak that compiles can still throw while the game applies it, and that happens in the
-- defs environment, which is built before LuaUI exists and can say nothing to it except
-- through the defs it produces. gamedata/unitdefs_post.lua leaves what went wrong on the
-- commander defs, and this is where it is picked back up.
local function loadDefsTweakFailures()
	local failures = {}
	for _, name in ipairs({ "armcom", "corcom", "legcom" }) do
		local def = UnitDefNames and UnitDefNames[name]
		local recorded = def and def.customParams and def.customParams.tweak_errors
		if recorded then
			for line in string.gmatch(recorded, "[^\n]+") do
				local key, message = string.match(line, "^([^\t]+)\t(.*)$")
				if key then
					failures[key] = message
				end
			end

			return failures
		end
	end

	return failures
end

local defsTweakFailures = loadDefsTweakFailures()

-- A scavenger unit is a copy of its base unit made after the tweaks, records and all: listed beside it, it would only
-- say the same again (outside a scavengers game it is not even built).
local function isScavCopy(name)
	return not scavengersEnabled and string.sub(name, -5) == "_scav"
end

-- What each tweakdefs snippet changed, by its modoption key: the units it changed, each with its "path\told\tnew"
-- records, and the units it added. gamedata/unitdefs_post.lua compares every unit before and after a snippet runs and
-- leaves the differences on the units (customparams tweakdefs_changed, "slot\tpath\told\tnew" per record, and
-- tweakdefs_added, the slots); a snippet is code, so there is no other way to know.
local function loadTweakdefsEffects()
	local effects = {}
	local function effectOf(slot)
		local effect = effects[slot]
		if not effect then
			effect = { changed = {}, added = {} }
			effects[slot] = effect
		end
		return effect
	end
	for id, def in pairs(UnitDefs) do
		local cp = def.customParams
		if cp and (cp.tweakdefs_changed or cp.tweakdefs_added) and not isScavCopy(def.name) then
			local perSlot = {}
			for line in string.gmatch(cp.tweakdefs_changed or "", "[^\n]+") do
				local slot, path, old, new = string.match(line, "^([^\t]*)\t([^\t]*)\t([^\t]*)\t([^\t]*)$")
				if slot then
					local records = perSlot[slot]
					if not records then
						records = {}
						perSlot[slot] = records
						local changed = effectOf(slot).changed
						changed[#changed + 1] = { id = id, name = def.name, records = records }
					end
					records[#records + 1] = { path = path, old = old, new = new }
				end
			end
			for slot in string.gmatch(cp.tweakdefs_added or "", "[^\n]+") do
				local added = effectOf(slot).added
				added[#added + 1] = { id = id, name = def.name }
			end
		end
	end
	local byName = function(a, b)
		return a.name < b.name
	end
	for _, effect in pairs(effects) do
		table.sort(effect.changed, byName)
		table.sort(effect.added, byName)
	end
	return effects
end

local tweakdefsEffects = loadTweakdefsEffects()

-- The most units a snippet's effects list: one that touches every unit in the game would otherwise list them all.
local EFFECT_UNITS = 150

-- What a tweakdefs snippet changed, as source lines in the shape of a tweakunits listing: a block per unit with the
-- values as they are now, each saying what it was, then the units it added. The values come back from the records, so
-- what is listed is what the snippet did rather than what it says.
local function effectLines(effect)
	local lines = {}
	local function own(from, id, name)
		for i = from, #lines do
			lines[i].ownerUnitDefID = id
			lines[i].ownerName = name
		end
	end
	local listed = 0
	for _, unitEffect in ipairs(effect.changed) do
		if listed >= EFFECT_UNITS then
			break
		end
		listed = listed + 1
		local tree, was = {}, {}
		for _, record in ipairs(unitEffect.records) do
			local keys = {}
			for key in string.gmatch(record.path, "[^%.]+") do
				keys[#keys + 1] = tonumber(key) or key
			end
			local node = tree
			for i = 1, #keys - 1 do
				local nextNode = node[keys[i]]
				if nextNode == nil then
					nextNode = {}
					node[keys[i]] = nextNode
				end
				node = (type(nextNode) == "table" and nextNode ~= REMOVED and nextNode ~= SUBTABLE) and nextNode or nil
				if not node then
					break
				end
			end
			if node and #keys > 0 then
				node[keys[#keys]] = recordedValue(record.new)
				was[record.path] = record.old
			end
		end
		local from = #lines + 1
		lines[from] = {
			depth = 0,
			unitDefID = unitEffect.id,
			parts = { { s = unitEffect.name, k = "call" }, { s = " = ", k = "op" }, { s = "{", k = "punct" } },
		}
		collectDefLines(tree, lines, 1, "", was)
		lines[#lines + 1] = { depth = 0, parts = { { s = "},", k = "punct" } } }
		own(from, unitEffect.id, unitEffect.name)
	end
	for _, unitAdded in ipairs(effect.added) do
		if listed >= EFFECT_UNITS then
			break
		end
		listed = listed + 1
		lines[#lines + 1] = {
			depth = 0,
			unitDefID = unitAdded.id,
			parts = { { s = unitAdded.name, k = "call" }, { s = "  -- " .. L.addedUnit, k = "comment" } },
		}
		own(#lines, unitAdded.id, unitAdded.name)
	end
	local more = #effect.changed + #effect.added - listed
	if more > 0 then
		lines[#lines + 1] = {
			depth = 0,
			parts = { { s = "-- " .. BAR.I18N("ui.gameInfo.moreUnits", { count = more }), k = "comment" } },
		}
	end
	return lines
end

-- Tabs draw as nothing, so tab-indented source would come out flush left. The formatter
-- decides all the indentation anyway; this only matters for the tabs inside string
-- literals and comments, which it passes through.
local function untab(str)
	return (string.gsub(str, "\t", "    "))
end

-- A tweak is whatever the lobby put in the script, so the formatter is never trusted to
-- cope with it: anything it cannot read is listed as it arrived rather than taking the
-- panel down with it. The same path runs when the formatter is not there at all, which is
-- what a /luaui reload sees until the game is started again.
local function formatSource(str)
	str = untab(str)

	if LuaSource then
		local ok, lines = pcall(LuaSource.format, str)
		if ok then
			return lines
		end
	end

	local raw = {}
	for _, line in ipairs(string.lines(str)) do
		if string.find(line, "%S") then
			raw[#raw + 1] = { depth = 0, parts = { { s = line, k = "name" } } }
		end
	end

	return raw
end

-- The decoded contents of one tweak slot, laid out, and what went wrong with it if
-- anything did. tweakdefs is a lua snippet, which is pretty-printed; tweakunits is a lua
-- table, which reads better rebuilt than printed as it was written.
--
-- A tweak that does not decode, or does not compile, is broken in a way the game will not
-- have applied - so it is said so, plainly, rather than left looking like a setting that
-- took effect.
local function decodeTweak(kind, value)
	if kind == "tweakdefs" then
		local ok, decoded = pcall(string.base64Decode, value)
		if not ok then
			return {}, BAR.I18N("ui.gameInfo.decodefailed")
		end
		-- Compiled, never run: this is the same load the game does before applying the
		-- snippet, so a snippet that fails here is one the game rejected too.
		local _, compileError = loadstring(decoded, "tweakdefs")

		return formatSource(decoded), compileError, decoded
	end

	local ok, decoded = pcall(string.base64Decode, (string.gsub(value, "_", "=")))
	if not ok then
		return {}, BAR.I18N("ui.gameInfo.decodefailed")
	end

	local parsed, tweaks = pcall(BAR.Utilities.SafeLuaTableParser, decoded)
	if parsed and type(tweaks) == "table" then
		local lines = {}
		for _, name in ipairs(sortedKeys(tweaks)) do
			local ud = tweaks[name]
			if type(ud) == "table" and UnitDefNames[name] then
				local from = #lines + 1
				lines[#lines + 1] = {
					depth = 0,
					-- What the picture beside this block is of.
					unitDefID = UnitDefNames[name].id,
					parts = { { s = name, k = "call" }, { s = " = ", k = "op" }, { s = "{", k = "punct" } },
				}
				collectDefLines(ud, lines, 1, "", overwrittenFor(name))
				-- Comma included: each unit is a field of the tweakunits table, and a listing
				-- someone copies has to be the source it came from rather than a look at it.
				lines[#lines + 1] = { depth = 0, parts = { { s = "},", k = "punct" } } }

				-- Every line of the block remembers whose it is, not only the one that opens
				-- it: a search keeps the lines that matched and throws the rest away, and a
				-- `metalcost = 520` on its own says nothing about which unit it belongs to.
				for i = from, #lines do
					lines[i].ownerUnitDefID = UnitDefNames[name].id
					lines[i].ownerName = name
				end
			end
		end
		return lines
	end

	-- Not a table after all, so it is treated as a snippet and checked like one.
	local _, compileError = loadstring(decoded, "tweakunits")

	return formatSource(decoded), compileError or (not parsed and tostring(tweaks) or nil), decoded
end

----------------------------------------------------------------
-- Content
----------------------------------------------------------------

-- An error message, as the words it is made of, so a long one wraps rather than being cut
-- off at the column.
local function messageParts(str)
	local parts = {}
	for word in string.gmatch(tostring(str), "%S+") do
		parts[#parts + 1] = { s = (#parts > 0 and " " or "") .. word, k = "name" }
	end

	return parts
end

-- A Lua error as people read it: "Line 3: ..." for the chunk name in front of it (the game's is the source's first
-- line, cut short).
local function readableError(message)
	local line, rest = string.match(tostring(message), "^%[string .-%]:(%d+):%s*(.*)$")
	if line then
		return BAR.I18N("ui.gameInfo.failedAtLine", { line = line, message = rest })
	end
	return tostring(message)
end

-- The lines of a broken tweak's listing (formatted source: each knows the byte its first token starts at) that the game
-- stopped at, marked (errorLine); answers the first one's index. A snippet that does not compile is placed at the token
-- the parser gave up at; one that threw while it ran says only its line number, which points somewhere only in source
-- written in lines of its own (minified source is all line 1).
local function markFailedLines(source, decoded, message, chunkname)
	if not (decoded and LuaSource and LuaSource.errorAt) then
		return nil
	end
	local from, to = LuaSource.errorAt(decoded, chunkname), nil
	if from then
		to = from
	else
		local lineNo = tonumber(string.match(tostring(message), "%]:(%d+):"))
		if not lineNo or not string.find(decoded, "\n", 1, true) then
			return nil
		end
		local start = 1
		for _ = 2, lineNo do
			local nl = string.find(decoded, "\n", start, true)
			if not nl then
				return nil
			end
			start = nl + 1
		end
		from, to = start, (string.find(decoded, "\n", start, true) or (#decoded + 1)) - 1
	end
	-- the lines starting in from..to, else the one from lies inside
	local first, last, before
	for i, line in ipairs(source) do
		local at = line.at
		if at then
			if at <= from then
				before = i
			end
			if at >= from and at <= to then
				first, last = first or i, i
			end
		end
	end
	first, last = first or before, last or before
	-- a source line the listing spread over many says no more than the message does
	if not first or last - first > 3 then
		return nil
	end
	for i = first, last do
		source[i].errorLine = true
	end
	return first
end

-- Lights the column entry a broken tweak sits under, so a failure is visible without
-- having to open the category to find it.
local function markCategoryFailed(key)
	local category = categoryIndex[key]
	if category then
		category.failed = true
		category.fitGen = nil
	end
end

-- Counts adjustments against the category a block belongs to, so the column can say how
-- much of what it lists is not the way the game ships.
local function countChanges(block, n)
	local category = categoryIndex[block.category]
	if category then
		category.changes = category.changes + n
	end
end

-- kind: what the block's rows are - "info" (facts about the game, its map and its teams), "setting" (the lobby's
-- options and tweaks) or "result" (what the settings did, worked out from them). A category is in the column's
-- group of its first block's kind: "info", or "settings" for the rest.
local function addBlock(categoryKey, categoryLabel, title, kind)
	local block = {
		category = categoryKey,
		title = title,
		titleLower = string.lower(title),
		kind = kind,
		header = { type = "header", name = title, kind = kind },
		entries = {},
	}
	blocks[#blocks + 1] = block

	if not categoryIndex[categoryKey] then
		local category = {
			key = categoryKey,
			label = categoryLabel,
			lower = string.lower(categoryLabel),
			changes = 0,
			group = kind == "info" and "info" or "settings",
		}
		categoryIndex[categoryKey] = category
		categories[#categories + 1] = category
	end

	return block
end

-- A fact read off the map or the engine: never "adjusted", so it carries no default to
-- compare against and drops out under the changed-only filter.
local function addInfo(block, name, value, tooltip)
	value = tostring(value)
	block.entries[#block.entries + 1] = {
		type = "info",
		name = name,
		value = value,
		nameLower = string.lower(name),
		search = string.lower(name .. " " .. value),
		tooltip = tooltip,
	}
end

local function addOption(block, key, value)
	local option = optionDefs[key]
	-- An option modoptions.lua does not declare has no default to compare against, so it
	-- counts as adjusted: it was set by something outside the game's own list.
	local changed = not unflaggedModoptions[key] and not (option and value == option.def)
	if changed then
		countChanges(block, 1)
	end

	local name = getModoptionName(key)
	-- the value as the lobby has it (a switch is 1 or 0 there), for rehostText; none for an option the game does not
	-- declare, which a lobby would refuse
	local lobbyValue = option and (value == true and "1" or value == false and "0" or tostring(value)) or nil
	value = tostring(value)
	-- What the option would have been, shown beside what it is. An empty default says
	-- nothing worth the room.
	local default = changed and option and option.def ~= nil and tostring(option.def) or nil
	block.entries[#block.entries + 1] = {
		type = "option",
		key = key,
		lobbyValue = lobbyValue,
		name = name,
		value = value,
		default = default ~= "" and default or nil,
		changed = changed,
		nameLower = string.lower(name),
		search = string.lower(name .. " " .. key .. " " .. value),
		tooltip = { title = name, text = getModoptionTooltipText(key, changed) },
	}
end

local function sortEntries(block)
	table.sort(block.entries, function(a, b)
		if a.nameLower == b.nameLower then
			return a.name < b.name
		end
		return a.nameLower < b.nameLower
	end)
end

local function startPosLabel()
	if Game.startPosType == 0 then
		return BAR.I18N("ui.gameInfo.startPosFixed")
	elseif Game.startPosType == 1 then
		return BAR.I18N("ui.gameInfo.startPosRandom")
	end
	return BAR.I18N("ui.gameInfo.startPosChoose")
end

-- How much of the map lies under water, or under lava on a lava map, at the start: a share of a grid of the heights
-- (the original ones, before anything was built or blasted). Worked out once.
local coverage
local function readCoverage()
	if coverage then
		return coverage
	end
	local height = Spring.GetGroundOrigHeight or Spring.GetGroundHeight
	local sizeX, sizeZ = Game.mapSizeX, Game.mapSizeZ
	if not (height and sizeX and sizeZ) then
		return {}
	end
	coverage = {}
	local lava = BAR.Lava and BAR.Lava.isLavaMap == true
	local level = lava and tonumber(BAR.Lava.level) or 0
	local steps, under = 64, 0
	for i = 0, steps - 1 do
		local x = (i + 0.5) * sizeX / steps
		for j = 0, steps - 1 do
			if height(x, (j + 0.5) * sizeZ / steps) < level then
				under = under + 1
			end
		end
	end
	coverage.lava = lava
	coverage.share = under / (steps * steps)
	return coverage
end

local function percent(share)
	local pct = share * 100
	-- a sliver still reads as some, never as none
	if pct > 0 and pct < 1 then
		return "<1%"
	end
	return string.format("%d%%", mathFloor(pct + 0.5))
end

-- What the map holds: its metal spots (or that it is a metal map), the metal they give together, its geothermal vents,
-- and how much of it is water or lava. The spots are resource_spot_finder's, which has them once the game has loaded.
local function addMapFacts(block)
	local spots = WG and WG.resource_spot_finder
	if spots then
		if spots.isMetalMap then
			addInfo(block, L.metalSpots, L.metalMap)
		elseif spots.metalSpotsList then
			local total = 0
			for _, spot in ipairs(spots.metalSpotsList) do
				total = total + (spot.worth or 0)
			end
			addInfo(block, L.metalSpots, #spots.metalSpotsList)
			addInfo(block, L.spotMetal, string.format("%.1f", total / 1000))
		end
		if spots.geoSpotsList then
			addInfo(block, L.geoVents, #spots.geoSpotsList)
		end
	end
	local c = readCoverage()
	if c.share then
		addInfo(block, c.lava and L.lava or L.water, percent(c.share))
	end
end

-- What the map itself says, as opposed to the options set over it. With model.mapPreview set (a window that draws
-- one), a picture of the map with its start boxes comes first.
local function buildMapInfo(block)
	if model.mapPreview then
		block.entries[1] = { type = "preview", name = Game.mapName, search = string.lower(Game.mapName) }
	end
	-- The description can run to a paragraph, so it is the row's tooltip rather than a
	-- value shortened to nothing beside the name.
	addInfo(
		block,
		L.map,
		Game.mapName,
		Game.mapDescription and Game.mapDescription ~= "" and { title = Game.mapName, text = Game.mapDescription }
			or nil
	)
	addInfo(block, BAR.I18N("ui.gameInfo.size"), Game.mapX .. " x " .. Game.mapY)
	addInfo(block, BAR.I18N("ui.gameInfo.startPositions"), startPosLabel())
	addInfo(block, BAR.I18N("ui.gameInfo.gravity"), Game.gravity)
	addInfo(block, BAR.I18N("ui.gameInfo.hardness"), Game.mapHardness)
	addInfo(block, BAR.I18N("ui.gameInfo.tidalStrength"), tidal)
	addInfo(
		block,
		BAR.I18N("ui.gameInfo.windStrength"),
		Game.windMin == Game.windMax and Game.windMin or (Game.windMin .. "  -  " .. Game.windMax)
	)
	addInfo(block, BAR.I18N("ui.gameInfo.waterDamage"), Game.waterDamage)
	addMapFacts(block)
	addInfo(block, BAR.I18N("ui.gameInfo.reclaimableMetal"), reclaimableMetal)
	addInfo(block, BAR.I18N("ui.gameInfo.reclaimableEnergy"), reclaimableEnergy)
end

-- A team as people know it: its AI's name, or its leader's.
local function teamName(teamID, isAI, leader)
	if isAI and Spring.GetAIInfo then
		local _, name = Spring.GetAIInfo(teamID)
		if name and name ~= "" then
			return name
		end
	end
	local luaAI = Spring.GetTeamLuaAI and Spring.GetTeamLuaAI(teamID)
	if luaAI and luaAI ~= "" then
		return luaAI
	end
	local name = leader and leader >= 0 and Spring.GetPlayerInfo(leader, false)
	return name or tostring(teamID)
end

-- How the teams line up ("4 v 4", or a free-for-all), who plays and who watches, the AIs and their versions, and the
-- teams whose income the lobby multiplied: a multiplier is a setting, the one part of this counted as a change.
local function buildTeams(block)
	local gaia = Spring.GetGaiaTeamID()
	local sizes, allyTeams, ais, incomes = {}, {}, {}, {}
	for _, teamID in ipairs(Spring.GetTeamList()) do
		if teamID ~= gaia then
			local _, leader, _, isAI, _, allyTeam, incomeMultiplier = Spring.GetTeamInfo(teamID, false)
			if allyTeam then
				if not sizes[allyTeam] then
					sizes[allyTeam] = 0
					allyTeams[#allyTeams + 1] = allyTeam
				end
				sizes[allyTeam] = sizes[allyTeam] + 1
				local luaAI = Spring.GetTeamLuaAI and Spring.GetTeamLuaAI(teamID)
				local ai = isAI or (luaAI and luaAI ~= "")
				if ai then
					ais[#ais + 1] = { teamID = teamID, name = teamName(teamID, isAI, leader), luaAI = luaAI }
				end
				if incomeMultiplier and math.abs(incomeMultiplier - 1) > 0.0005 then
					incomes[#incomes + 1] = { name = teamName(teamID, ai, leader), multiplier = incomeMultiplier }
				end
			end
		end
	end
	table.sort(allyTeams)

	local layout
	local allOne = true
	local counts = {}
	for i, allyTeam in ipairs(allyTeams) do
		counts[i] = tostring(sizes[allyTeam])
		allOne = allOne and sizes[allyTeam] == 1
	end
	if #allyTeams > 2 and allOne then
		layout = BAR.I18N("ui.gameInfo.freeForAll", { count = #allyTeams })
	else
		layout = table.concat(counts, " v ")
	end
	if layout ~= "" then
		addInfo(block, L.layout, layout)
	end

	local players, spectators = 0, 0
	for _, playerID in ipairs(Spring.GetPlayerList()) do
		local _, _, spectator = Spring.GetPlayerInfo(playerID, false)
		if spectator then
			spectators = spectators + 1
		else
			players = players + 1
		end
	end
	addInfo(block, L.players, players)
	addInfo(block, L.spectators, spectators)

	for _, ai in ipairs(ais) do
		local shortName, version
		if Spring.GetAIInfo then
			shortName, version = select(4, Spring.GetAIInfo(ai.teamID))
			-- what the engine answers for an AI another player hosts
			shortName = shortName ~= "UNKNOWN" and shortName or nil
			version = version ~= "UNKNOWN" and version or nil
		end
		local what = shortName and shortName ~= "" and shortName or ai.luaAI or ""
		if version and version ~= "" and not string.find(version, "^<") then
			what = what .. " " .. version
		end
		addInfo(block, ai.name, what ~= "" and what or L.ai)
	end

	for _, income in ipairs(incomes) do
		local name = BAR.I18N("ui.gameInfo.income", { name = income.name })
		local value = string.format("%d%%", mathFloor(income.multiplier * 100 + 0.5))
		block.entries[#block.entries + 1] = {
			type = "option",
			name = name,
			value = value,
			default = "100%",
			changed = true,
			nameLower = string.lower(name),
			search = string.lower(name .. " " .. value),
			tooltip = { title = name, text = L.incomeHint },
		}
		countChanges(block, 1)
	end
end

-- The units the game's settings took out of it (unit restrictions: customparams.modoption_blocked), as rows naming
-- each with its picture. Worked out from the settings, which are counted already, so these are not.
local function addDisabledUnits(categoryKey, categoryLabel)
	local units = {}
	for id, def in pairs(UnitDefs) do
		local cp = def.customParams
		if cp and cp.modoption_blocked and not isScavCopy(def.name) then
			units[#units + 1] = id
		end
	end
	if #units == 0 then
		return
	end
	local block = addBlock(categoryKey, categoryLabel, L.disabledUnits, "result")
	block.derived = true
	for _, id in ipairs(units) do
		local def = UnitDefs[id]
		local name = def.translatedHumanName or def.humanName or def.name
		block.entries[#block.entries + 1] = {
			type = "info",
			name = name,
			value = def.name,
			picture = id,
			changed = true,
			nameLower = string.lower(name),
			search = string.lower(name .. " " .. def.name),
			tooltip = { title = name, text = def.translatedTooltip or def.tooltip or "" },
		}
	end
	sortEntries(block)
end

-- Splits every modoption that is set into the block it belongs to, then hands each block
-- its rows. Options are claimed in order of how specific their home is - the map, then a
-- tweak slot, then the section they were declared under - so none can appear twice.
function model.buildContent()
	blocks = {}
	categories = {}
	categoryIndex = {}

	-- The All entry stands for no filter at all, so it is the one category with no key and
	-- is placed by hand rather than by a block asking for it.
	categories[1] = { label = L.all }

	local gameBlock = addBlock("game", L.game, L.game, "info")
	addInfo(gameBlock, L.game, Game.gameName)
	addInfo(gameBlock, BAR.I18N("ui.gameInfo.version"), Game.gameVersion)
	addInfo(gameBlock, BAR.I18N("ui.gameInfo.mutator"), Game.gameMutator)
	addInfo(
		gameBlock,
		BAR.I18N("ui.gameInfo.engine"),
		(Game and Game.version) or (Engine and Engine.version) or BAR.I18N("ui.gameInfo.engineVersionError")
	)

	local mapInfoBlock = addBlock("map", L.map, L.map, "info")
	buildMapInfo(mapInfoBlock)
	buildTeams(addBlock("teams", L.teams, L.teams, "info"))
	-- the map's options first among the settings (a category of their own: the map's is facts), dropped below if
	-- the map has none
	local mapSettingsBlock = addBlock("mapsettings", L.mapSettings, L.mapSettings, "setting")

	-- The section modoptions.lua titles "Other" is the same bucket as the one leftovers go
	-- to, so it takes them rather than a second entry of the same name appearing beside it.
	local otherSection
	for _, key in ipairs(sectionOrder) do
		if getSectionName(key) == L.other then
			otherSection = key
		end
	end

	local sectionKeys = {}
	local tweakSlots = {}
	local leftovers = {}
	for key, value in pairs(modoptions) do
		if not isIgnoredModoption(key) then
			local option = optionDefs[key]
			if option and not sectionApplies(option.section) then
			-- another gamemode's option, inert here
			elseif isMapOption(key) then
				addOption(mapSettingsBlock, key, value)
			else
				local kind, slot = tweakSlot(key)
				if kind then
					-- Sixty of these are declared and all but a handful are empty, so a slot
					-- earns a block only once something has been put in it.
					if value ~= "" and not (option and value == option.def) then
						tweakSlots[#tweakSlots + 1] = { kind = kind, slot = slot, key = key, value = value }
					end
				elseif option and sectionNames[option.section] and option.section ~= otherSection then
					local keys = sectionKeys[option.section]
					if not keys then
						keys = {}
						sectionKeys[option.section] = keys
					end
					keys[#keys + 1] = key
				else
					leftovers[#leftovers + 1] = key
				end
			end
		end
	end

	sortEntries(mapSettingsBlock)
	if #mapSettingsBlock.entries == 0 and blocks[#blocks] == mapSettingsBlock then
		blocks[#blocks] = nil
		categories[#categories] = nil
		categoryIndex.mapsettings = nil
	end

	-- The units the restrictions took out go under the section those options are declared in.
	local restrictions = optionDefs.unit_restrictions_noair and optionDefs.unit_restrictions_noair.section
	local disabledListed = false

	-- Sections in the order modoptions.lua declares them, so the column reads the way the
	-- lobby's own tabs do rather than in whatever order the values came back in.
	for _, section in ipairs(sectionOrder) do
		local keys = sectionKeys[section]
		if keys then
			local title = getSectionName(section)
			local block = addBlock(section, title, title, "setting")
			for _, key in ipairs(keys) do
				addOption(block, key, modoptions[key])
			end
			sortEntries(block)
			if section == restrictions then
				addDisabledUnits(section, title)
				disabledListed = true
			end
		end
	end

	-- The bucket for everything unclaimed, before the tweaks: those are a thing apart, and
	-- they belong at the bottom of the column rather than in the middle of the sections.
	if #leftovers > 0 then
		local block = addBlock("other", L.other, L.other, "setting")
		for _, key in ipairs(leftovers) do
			addOption(block, key, modoptions[key])
		end
		sortEntries(block)
	end
	if not disabledListed then
		addDisabledUnits("other", L.other)
	end

	-- The order the game applies them in, which gamedata/unitdefs_post.lua sorts for on
	-- purpose: tweakunits first, then tweakdefs over the top of it, so a tweakdefs can
	-- fine-tune what a tweakunits set. Reading them in that order is reading what happened.
	-- Within a kind it is slot order, not key order: "tweakdefs10" sorts before
	-- "tweakdefs2" as a string.
	table.sort(tweakSlots, function(a, b)
		if a.kind == b.kind then
			return a.slot < b.slot
		end
		return a.kind == "tweakunits"
	end)
	for _, tweak in ipairs(tweakSlots) do
		local label = tweak.kind == "tweakdefs" and L.tweakDefs or L.tweakUnits
		local block = addBlock(tweak.kind, label, getModoptionName(tweak.key), "setting")
		block.optionKey, block.optionValue = tweak.key, tweak.value -- (as the lobby has it, for rehostText)
		-- Kept as source lines rather than turned into rows here: how much of a line fits
		-- is a question about the column, so layoutCodeBlocks answers it once that exists.
		local source, failure, decoded = decodeTweak(tweak.kind, tweak.value)
		---@cast source table
		block.source = source
		-- A slot counts per unit it changed, which is what a reader is counting: the units a
		-- tweakunits names, the units a tweakdefs turned out to change. A snippet the game
		-- left no record of counts as the one thing that was changed however long it runs.
		local units = 0
		for _, line in ipairs(source) do
			if line.unitDefID then
				units = units + 1
			end
		end
		-- What the game reported when it tried to apply the tweak outranks anything worked
		-- out from the source here: it is what actually happened rather than what should.
		failure = defsTweakFailures[tweak.key] or failure
		local effect = not failure and tweak.kind == "tweakdefs" and tweakdefsEffects[tweak.key]
		local effectUnits = effect and (#effect.changed + #effect.added) or 0
		countChanges(block, effectUnits > 0 and 0 or mathMax(1, units))
		if failure then
			-- Said at every level the eye lands on: the column entry, the heading, and a
			-- line of its own carrying what the game actually reported.
			markCategoryFailed(tweak.kind)
			block.header.failed = true
			block.header.name = block.title .. "  -  " .. L.tweakFailed
			local failedLine = markFailedLines(source, decoded, failure, tweak.kind)
			-- (the message's click shows that line: one further down once the message is in front of it)
			tableInsert(source, 1, {
				depth = 0,
				failed = true,
				parts = messageParts(readableError(failure)),
				jumpLine = failedLine and failedLine + 1,
			})
		end
		-- What the snippet did, under what it says: the units it changed, each value with
		-- what it was, as a tweakunits listing would put them.
		if effectUnits > 0 then
			---@cast effect table
			local effects = addBlock(tweak.kind, label, block.title .. "  -  " .. L.tweakEffects, "result")
			effects.derived = true
			effects.source = effectLines(effect)
			countChanges(effects, effectUnits)
		end
	end

	-- All stands for every category at once, so its count is theirs added up. Summed here
	-- rather than counted alongside them: it is the same adjustments, not more of them.
	local total = 0
	for i = 2, #categories do
		total = total + categories[i].changes
	end
	categories[1].changes = total
	model.blocks, model.categories = blocks, categories
end

----------------------------------------------------------------
-- The rows
----------------------------------------------------------------

-- Indent per block level, and the extra step a line that had to be broken carries, so a
-- continuation is never mistaken for a statement of its own.
local codeIndent = "  "
local codeContinue = "    "

-- One formatted line as its own text, indent and all, with nothing wrapped. This is what a
-- copy hands over: the column's wrapping is a fact about the panel, not about the source,
-- and source pasted back in pieces is not the code it came from.
local function sourceText(line)
	local parts = {}
	for i, part in ipairs(line.parts) do
		parts[i] = i == 1 and (string.gsub(part.s, "^ ", "")) or part.s
	end

	return string.rep(codeIndent, mathMin(line.depth, 12)) .. table.concat(parts)
end
-- Rebuilds the list from the blocks, honouring the category picked, the search and the
-- changed-only filter. A block whose heading matches the search shows all of its rows,
-- so hunting for a category by name works the way hunting for an option does.
function model.rebuildRows(searchText)
	local rows = {}
	model.rows = rows
	model.rowsGen = model.rowsGen + 1

	local selectedCategory, changedOnly = model.selectedCategory, model.changedOnly
	local query = Search.query(searchText)
	for _, block in ipairs(blocks) do
		if not selectedCategory or block.category == selectedCategory then
			-- A block whose own heading matches keeps every row under it, so searching for a
			-- section's name shows the section rather than emptying it.
			local blockMatch = Search.claims(query, block.titleLower)
			local first = #rows
			-- The unit whose opening line is the last one shown. A line still under that one
			-- needs no introduction; a line whose opening was filtered away has to name the
			-- unit itself, since on its own it is a value with nothing to belong to.
			local shownOwner
			for _, entry in ipairs(block.entries) do
				if (not changedOnly or entry.changed) and (blockMatch or Search.matches(query, entry.search)) then
					if entry.unitDefID then
						shownOwner = entry.ownerUnitDefID
						entry.needsOwner = nil
					else
						entry.needsOwner = (entry.ownerLabel and entry.ownerUnitDefID ~= shownOwner) or nil
					end
					rows[#rows + 1] = entry
				end
			end
			if #rows > first then
				tableInsert(rows, first + 1, block.header)
			end
		end
	end

	-- How many rows of its own block each opening row has under its picture, itself included.
	-- A block shows at least three unfiltered, but a search can leave it one or two, and a
	-- picture three rows tall would then run down over the next unit's. Under a search none
	-- goes past two: the results are a list of matches, not the blocks, and pictures at full
	-- size down it read as the blocks again.
	local maxRows = string.find(searchText or "", "%S") and 2 or 3
	for i = 1, #rows do
		local row = rows[i]
		if row.unitDefID then
			local k = 1
			while k < maxRows do
				local below = rows[i + k]
				if not (below and below.srcBlock == row.srcBlock and below.ownerUnitDefID == row.ownerUnitDefID) then
					break
				end
				k = k + 1
			end
			row.pictureRows = k
		end
	end
end

-- The units a tweakunits listing names, one per unit per slot in listing order, each with the
-- first row of that unit the list kept - which under a search can be a line rather than the
-- opening: strip.ids and strip.rows filled (reused between calls). Answers how many, and the
-- first row of each unit per block and overall (a buildoptions picture jumps through these).
function model.listUnits(s)
	local n = 0
	local rows = model.rows
	local selectedCategory, changedOnly = model.selectedCategory, model.changedOnly
	-- The tweak categories (a tweakdefs one lists the units its snippets changed), and All while
	-- only changes are listed: that view is mostly the tweaks, and a unit block is as hard to
	-- find in it as it is in a tweak one.
	local listed = selectedCategory == "tweakunits"
		or selectedCategory == "tweakdefs"
		or (selectedCategory == nil and changedOnly)
	-- The first row of each unit the list shows, per block and overall. Kept whatever the
	-- category, since a buildoptions picture jumps to the unit it names through these too.
	local blockRows, anyRow = {}, {}
	for i = 1, #rows do
		local row = rows[i]
		local id = row.ownerUnitDefID
		if id then
			local named = blockRows[row.srcBlock]
			if not named then
				named = {}
				blockRows[row.srcBlock] = named
			end
			if not named[id] then
				named[id] = i
				anyRow[id] = anyRow[id] or i
				if listed then
					n = n + 1
					s.ids[n] = id
					s.rows[n] = i
				end
			end
		end
	end
	-- Under All the list is shared with every other category, so a strip of a unit or three
	-- would cost more room than the scrolling it saves.
	if selectedCategory == nil and n < 4 then
		n = 0
	end

	return n, blockRows, anyRow
end

-- Puts the rows' source on the clipboard, a whole line at a time and in the order it is
-- listed. Answers whether there was anything to copy.
function model.copyRows(from, to)
	local rows = model.rows
	local out = {}
	local lastBlock, lastLine
	for i = from, to do
		local row = rows[i]
		-- One entry per source line: a line the column wrapped is several rows here, and all
		-- of them point back at the one line they came from.
		if row and row.srcBlock and (row.srcBlock ~= lastBlock or row.srcLine ~= lastLine) then
			lastBlock, lastLine = row.srcBlock, row.srcLine
			out[#out + 1] = sourceText(row.srcBlock.source[row.srcLine])
		end
	end

	if #out == 0 then
		return false
	end

	Spring.SetClipboard(table.concat(out, "\n"))

	return true
end

-- This game's map and settings as lobby commands, one a line: "!map <name>", then "!bset <key> <value>" for every
-- setting not at its default (a tweak as it arrived), and the custom start boxes. Pasted into a lobby's chat they host
-- a game with the same settings: Chobby sends each line as a command of its own, a skirmish room applies them itself
-- (it reads only lowercase "!bset "). Left out: what a lobby sets another way (teams, AIs, income bonuses), what the
-- game worked out from the settings, and options modoptions.lua does not declare (the autohost would refuse them).
function model.rehostText()
	local out = { "!map " .. Game.mapName }
	local function bset(key, value)
		if value and value ~= "" and not string.find(value, "[\r\n]") then
			out[#out + 1] = "!bset " .. key .. " " .. value
		end
	end
	for _, block in ipairs(blocks) do
		if not block.derived then
			if block.optionKey then
				bset(block.optionKey, block.optionValue)
			else
				for _, entry in ipairs(block.entries) do
					if entry.lobbyValue and (entry.changed or entry.key == "mapmetadata_startbox_override") then
						bset(entry.key, entry.lobbyValue)
					end
				end
			end
		end
	end
	return table.concat(out, "\n")
end

-- The category a unit is listed under: a tweakunits block that names it first, then any other block of source that
-- does (what a snippet changed), then a row with its picture (a unit the restrictions took out). nil when none does.
function model.unitCategory(unitDefID)
	local source, info
	for _, block in ipairs(blocks) do
		if block.source then
			for _, line in ipairs(block.source) do
				if line.unitDefID == unitDefID then
					if block.category == "tweakunits" then
						return block.category
					end
					source = source or block.category
					break
				end
			end
		elseif not info then
			for _, entry in ipairs(block.entries) do
				if entry.picture == unitDefID then
					info = block.category
					break
				end
			end
		end
	end
	return source or info
end

-- Every row of source the list is showing, as the first and last; nil when it shows none. In
-- a tweak category that is the whole snippet, which is what someone reaching for select-all is
-- after.
function model.codeRange()
	local rows = model.rows
	local first, last
	for i = 1, #rows do
		if rows[i].type == "code" then
			first = first or i
			last = i
		end
	end

	return first, last
end

-- A unit's name, cut to the column reserved for it and padded out to it, so the source
-- beside it starts at the same place on every line however long the names are.
local function ownerLabel(name, width)
	if #name > width - 2 then
		name = string.sub(name, 1, width - 4) .. ".."
	end

	return name .. string.rep(" ", width - #name)
end

-- Greedy fill of one formatted source line into the code column: broken between tokens
-- where it can be, and mid-token where a single one is wider than the column, so nothing
-- is lost to a ".." at the edge.
local function wrapSource(line, budget, out, gutter, block, srcLine, ownerWidth)
	-- Capped: source the formatter could not balance (an unclosed `do`, say) would
	-- otherwise indent until there is no column left to write in.
	local indent = string.rep(codeIndent, mathMin(line.depth, 12))
	local cont = indent .. codeContinue
	-- A line ending in a picture keeps room for it, so the picture is never pushed out past
	-- the edge of the column.
	if line.optionUnitDefID then
		budget = mathMax(8, budget - optionChars)
	end
	-- Only the row the block opens on carries the picture; the rows it wraps onto must not
	-- draw a second one over the first.
	local unitDefID = line.unitDefID
	local label = (line.ownerName and (ownerWidth or 0) > 0) and ownerLabel(line.ownerName, ownerWidth) or nil
	-- Two copies of the line: what it measures as, and what it draws as. Colour codes are
	-- four bytes the renderer never draws, so counting them against the column would wrap
	-- the source far short of the edge.
	local plain, painted = indent, indent
	local empty = true
	local lastColor
	-- What the units the line is about are called, so a search for a unit finds its lines by the name players know
	-- it by, not only by its def name.
	local names = ""
	for _, id in ipairs({ line.ownerUnitDefID or false, line.optionUnitDefID or false }) do
		local def = id and UnitDefs[id]
		if def then
			names = names .. " " .. string.lower(def.translatedHumanName or def.humanName or "")
		end
	end

	local function emit()
		out[#out + 1] = {
			type = "code",
			name = painted,
			plain = plain,
			failed = line.failed,
			errorLine = line.errorLine, -- the line the game stopped at
			jumpLine = line.jumpLine, -- (on the failure's message) its index in the block's source
			unitDefID = unitDefID,
			gutter = gutter,
			-- Whose block this line is inside, and its name ready to put in front of the line
			-- on the rows where a search has left nothing else to say so.
			ownerUnitDefID = line.ownerUnitDefID,
			ownerLabel = label,
			-- Where this row came from, so a copy can hand back whole source lines rather than
			-- the pieces the column had to break them into.
			srcBlock = block,
			srcLine = srcLine,
			-- The slot is only listed at all because it is set, so its lines are part of what
			-- was adjusted and stay under the changed-only filter.
			changed = true,
			search = string.lower(plain) .. names,
		}
		unitDefID = nil
		plain, painted = cont, cont
		empty, lastColor = true, nil
	end

	local function add(str, color)
		plain = plain .. str
		-- Only where it changes: a run of the same kind is one code, not one per token.
		painted = painted .. (color ~= lastColor and color or "") .. str
		lastColor = color
		empty = false
	end

	for _, part in ipairs(line.parts) do
		local color = codeColors[part.k] or colorCode
		local piece = empty and (string.gsub(part.s, "^ ", "")) or part.s
		if not empty and #plain + #piece > budget then
			emit()
			piece = (string.gsub(part.s, "^ ", ""))
		end

		-- Still over on its own - a long string, or a path inside a comment - so it is cut
		-- where it lands rather than left to be clipped.
		while #plain + #piece > budget do
			local take = budget - #plain
			if take < 1 then
				break
			end
			-- Never mid-character: half a UTF-8 sequence draws as a replacement glyph.
			while take > 1 and string.find(string.sub(piece, take + 1, take + 1), "^[\128-\191]") do
				take = take - 1
			end
			add(string.sub(piece, 1, take), color)
			piece = string.sub(piece, take + 1)
			emit()
		end

		add(piece, color)
	end

	if not empty then
		emit()
	end

	-- After the last of the line's rows, which is where its text ends.
	if line.optionUnitDefID and out[#out] then
		out[#out].optionUnitDefID = line.optionUnitDefID
	end
end

-- Code blocks become rows here rather than at build time, since how much of a line fits is
-- a question about the panel's width. The code face is monospaced, so that is a count of
-- characters rather than a measurement per line. o: charW (a character's width), column (the
-- list's room for source), iconSize (a block's picture), ownerChars (the most of a unit's name
-- kept in front of a line), optionChars (what the picture after a buildoptions entry takes).
function model.layoutCode(o)
	optionChars = o.optionChars
	for _, block in ipairs(blocks) do
		if block.source then
			-- Tweakunits name the units they change, so those blocks get a gutter down their
			-- left for the pictures and the source moves over to make room. A tweak that
			-- named nothing the game knows has no pictures to show and keeps the full width.
			local gutter = 0
			-- Room for the longest name in the block, since a search can put any of them in
			-- front of a line. Reserved whether or not one is showing: the column then stays
			-- where it is while a search is typed, instead of the source reflowing per key.
			local owner = 0
			for _, line in ipairs(block.source) do
				if line.unitDefID then
					gutter = o.iconSize
				end
				if line.ownerName then
					owner = mathMax(owner, mathMin(#line.ownerName, o.ownerChars))
				end
			end
			if owner > 0 then
				owner = owner + 2
			end

			local budget = mathMax(24, mathFloor((o.column - gutter) / o.charW) - owner)
			block.entries = {}
			for i, line in ipairs(block.source) do
				wrapSource(line, budget, block.entries, gutter, block, i, owner)
			end
		end
	end
end

function model.loadLabels()
	L.title = BAR.I18N("ui.gameInfo.title")
	L.all = BAR.I18N("ui.gameInfo.all")
	L.other = BAR.I18N("categories.other")
	L.search = BAR.I18N("ui.gameInfo.search")
	L.changedOnly = BAR.I18N("ui.gameInfo.changedOnly")
	L.tweakFailed = BAR.I18N("ui.gameInfo.tweakFailed")
	L.was = BAR.I18N("ui.gameInfo.was")
	L.wasNew = BAR.I18N("ui.gameInfo.wasNew")
	-- No title: it would only name the panel the hint is already inside, where an option's
	-- tooltip has a name of its own worth heading.
	L.copyHint = { text = BAR.I18N("ui.gameInfo.copyHint") }
	L.game = BAR.I18N("ui.gameInfo.game")
	L.map = BAR.I18N("ui.gameInfo.map")
	L.mapSettings = BAR.I18N("ui.gameInfo.mapSettings")
	L.tweakEffects = BAR.I18N("ui.gameInfo.tweakEffects")
	L.addedUnit = BAR.I18N("ui.gameInfo.addedUnit")
	L.disabledUnits = BAR.I18N("ui.gameInfo.disabledUnits")
	L.teams = BAR.I18N("ui.gameInfo.teams")
	L.layout = BAR.I18N("ui.gameInfo.layout")
	L.players = BAR.I18N("ui.gameInfo.players")
	L.spectators = BAR.I18N("ui.gameInfo.spectators")
	L.ai = BAR.I18N("ui.gameInfo.ai")
	L.incomeHint = BAR.I18N("ui.gameInfo.incomeHint")
	L.metalSpots = BAR.I18N("ui.gameInfo.metalSpots")
	L.metalMap = BAR.I18N("ui.gameInfo.metalMap")
	L.spotMetal = BAR.I18N("ui.gameInfo.spotMetal")
	L.geoVents = BAR.I18N("ui.gameInfo.geoVents")
	L.water = BAR.I18N("ui.gameInfo.water")
	L.lava = BAR.I18N("ui.gameInfo.lava")
	L.copyRehost = BAR.I18N("ui.gameInfo.copyRehost")
	L.copied = BAR.I18N("ui.gameInfo.copied")
	L.rehostHint = { title = BAR.I18N("ui.gameInfo.rehostTitle"), text = BAR.I18N("ui.gameInfo.rehostHint") }
	-- what a block is (its heading's tag) and the column's groups, the same words
	L.kinds = {
		info = BAR.I18N("ui.gameInfo.info"),
		setting = BAR.I18N("ui.gameInfo.lobbySettings"),
		result = BAR.I18N("ui.gameInfo.result"),
	}
	L.groups = { info = L.kinds.info, settings = L.kinds.setting }
	L.kindHints = {
		info = { title = L.kinds.info, text = BAR.I18N("ui.gameInfo.infoHint") },
		setting = { title = L.kinds.setting, text = BAR.I18N("ui.gameInfo.lobbySettingsHint") },
		result = { title = L.kinds.result, text = BAR.I18N("ui.gameInfo.resultHint") },
	}
	L.groupHints = { info = L.kindHints.info, settings = L.kindHints.setting }
	L.startBoxes = BAR.I18N("ui.gameInfo.startBoxes")
	L.failedLineHint = { text = BAR.I18N("ui.gameInfo.failedLineHint") }
	L.tweakDefs = getModoptionName("tweakdefs")
	L.tweakUnits = getModoptionName("tweakunits")
end

local spGetAllFeatures = Spring.GetAllFeatures
local spGetFeatureResources = Spring.GetFeatureResources
local spGetFeatureTeam = Spring.GetFeatureTeam
local gaiaTeamId = Spring.GetGaiaTeamID()

-- The wrecks and trees the map starts with, for the map's reclaimable totals: read once the
-- game has loaded them, before the content is built again. Read later in a game, it is what
-- is left of them, as far as the player sees.
function model.readReclaimable()
	reclaimableMetal, reclaimableEnergy = 0, 0
	for _, featureID in ipairs(spGetAllFeatures()) do
		local metal, _, energy = spGetFeatureResources(featureID)
		if spGetFeatureTeam(featureID) == gaiaTeamId then
			reclaimableMetal = reclaimableMetal + metal
			reclaimableEnergy = reclaimableEnergy + energy
		end
	end
end

-- The same total the column's All entry shows, so a badge and the panel can never disagree
-- about how much of this game is not the way it ships.
function model.changedCount()
	return categories[1] and categories[1].changes or 0
end

return model
