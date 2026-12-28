-- levels.lua ------------------------------------------------------------------
-- How strong each team plays, and what it may do that a player cannot.

---@param ai SimpleAIContext
return function(ai)
	---@class SimpleAILevel
	---@field name string

	-- One row per level. The rules read its fields and never ask for a level by name, so every row has every field.
	local LEVELS = {
		easy = { name = "easy" },
		normal = { name = "normal" },
		hard = { name = "hard" },
		classic = { name = "classic" }, -- for the scenarios that were balanced before there were levels
	} ---@type table<string, SimpleAILevel>

	-- The other names leave the choice to the mod option.
	local LEVEL_OF_AI = { SimpleAIEasy = "easy", SimpleAIHard = "hard", SimpleCheaterAI = "hard" } ---@type table<string, string?>

	---@class SimpleAICheats
	---@field gift boolean metal and energy are topped up for free
	---@field dgunEnergy boolean d-gun shots cost it nothing, so it orders several at once
	---@field seesAll boolean acts on enemies that its side does not see
	local CHEATER = { gift = true, dgunEnergy = true, seesAll = true } ---@type SimpleAICheats
	-- Allies could take what an adopted team has again and again.
	local ADOPTED = { gift = false, dgunEnergy = false, seesAll = true } ---@type SimpleAICheats
	local CHEAT_NAMES = { "gift", "dgunEnergy", "seesAll" }

	local levelOf, cheatsOf, isAdopted = ai.levelOf, ai.cheatsOf, ai.isAdopted

	---@return string? levelName from the start script, which can hold anything
	local function ChosenLevel(teamID)
		-- The keys of its section in the start script that the engine does not know.
		local teamKeys = select(8, Spring.GetTeamInfo(teamID, true)) --[[@as table<string, string?>]]
		return teamKeys.simpleai_level
			or LEVEL_OF_AI[Spring.GetTeamLuaAI(teamID)]
			or Spring.GetModOptions().simpleai_level
	end

	-- Call it after isAdopted is set, which decides the level and the cheats.
	function ai.SetLevel(teamID)
		if isAdopted[teamID] then
			levelOf[teamID], cheatsOf[teamID] = LEVELS.hard, ADOPTED
		else
			levelOf[teamID], cheatsOf[teamID] = LEVELS[ChosenLevel(teamID)] or LEVELS.normal, CHEATER
		end
	end

	-- For the dev command.
	function ai.DescribeLevel(teamID)
		local cheats = {}
		for _, name in ipairs(CHEAT_NAMES) do
			if cheatsOf[teamID][name] then
				cheats[#cheats + 1] = name
			end
		end
		return "level " .. levelOf[teamID].name .. ", cheats: " .. (cheats[1] and table.concat(cheats, ", ") or "none")
	end

	for _, teamID in ipairs(ai.SimpleAITeamIDs) do
		ai.SetLevel(teamID)
	end
	ai.LEVELS = LEVELS
end
