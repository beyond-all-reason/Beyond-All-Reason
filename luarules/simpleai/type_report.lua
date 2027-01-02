-- type_report.lua -------------------------------------------------------------
-- What SimpleAI makes of the unit types of a faction, for the log and for the specs: how many there are of each kind, which
-- ones have no use for it, and what it needs but cannot build.

-- The lists of ai.BuildOptions, in the order of the report. A type counts for the first one that it is in.
local KINDS = {
	"extractors",
	"generators",
	"converters",
	"factories",
	"turrets",
	"antiAirTurrets",
	"nanoTurrets",
	"radars",
	"energyStorages",
	"metalStorages",
	"army",
	"antiAirUnits",
	"resurrectors",
	"mobileRadars",
}
-- Tables of ai with types that no list has.
local OTHER_KINDS = { "isConstructor", "isScout", "staysBehind", "energyStorageOf", "metalStorageOf" }

---@class SimpleAITypeReport
---@field reachable integer[] unitDefIDs of all that the start unit and what it builds can build, by their numbers
---@field kindOf table<integer, string?> by unitDefID, nil for types without a use
---@field counts table<string, integer> by kind
---@field unused integer[] unitDefIDs without a kind
---@field missing string[] kinds without a type, and "constructor", "advanced constructor" and "scout"

---@param ai SimpleAIContext
return function(ai)
	-- What the start unit and all that it leads to can build, by unitDefID, and the kinds of what a list has.
	local function ReachableFrom(startDefID)
		local listed, reachable = { [startDefID] = true }, { startDefID }
		local kindOf = { [startDefID] = "commander" } ---@type table<integer, string?>
		local i = 1
		while reachable[i] do
			local unitDefID = reachable[i]
			for _, optionDefID in ipairs(UnitDefs[unitDefID].buildOptions) do
				if not listed[optionDefID] then
					listed[optionDefID], reachable[#reachable + 1] = true, optionDefID
				end
			end
			for _, kind in ipairs(KINDS) do
				for _, optionDefID in ipairs((ai.BuildOptions[unitDefID] or {})[kind] or {}) do
					kindOf[optionDefID] = kindOf[optionDefID] or kind
				end
			end
			i = i + 1
		end
		table.sort(reachable)
		return reachable, kindOf
	end

	---@param startDefID integer
	---@return string line
	---@return SimpleAITypeReport
	function ai.DescribeTypes(startDefID)
		local reachable, kindOf = ReachableFrom(startDefID)
		local counts, unused, names, has = {}, {}, {}, {}
		for _, unitDefID in ipairs(reachable) do
			for _, other in ipairs(OTHER_KINDS) do
				kindOf[unitDefID] = kindOf[unitDefID] or (ai[other][unitDefID] and other) or nil
			end
			local kind = kindOf[unitDefID]
			if kind then
				counts[kind] = (counts[kind] or 0) + 1
			else
				unused[#unused + 1], names[#names + 1] = unitDefID, UnitDefs[unitDefID].name
			end
			has["constructor"] = has["constructor"] or ai.isConstructor[unitDefID]
			has["advanced constructor"] = has["advanced constructor"] or ai.isAdvancedConstructor[unitDefID]
			has["scout"] = has["scout"] or ai.isScout[unitDefID]
		end

		local missing, parts = {}, {} ---@type string[], string[]
		for _, need in ipairs({ "constructor", "advanced constructor", "scout" }) do
			missing[#missing + 1] = not has[need] and need or nil
		end
		for _, kind in ipairs(KINDS) do
			parts[#parts + 1] = kind .. " " .. (counts[kind] or 0)
			missing[#missing + 1] = not counts[kind] and kind or nil
		end
		local line = ("%s reaches %d types: %s; without a use %d: %s; missing: %s"):format(
			UnitDefs[startDefID].name,
			#reachable,
			table.concat(parts, ", "),
			#unused,
			table.concat(names, " "),
			missing[1] and table.concat(missing, ", ") or "nothing"
		)
		return line, { reachable = reachable, kindOf = kindOf, counts = counts, unused = unused, missing = missing }
	end
end
