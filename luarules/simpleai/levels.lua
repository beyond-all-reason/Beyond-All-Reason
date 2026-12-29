-- levels.lua ------------------------------------------------------------------
-- How strong each team plays, and what it may do that a player cannot.

---@param ai SimpleAIContext
return function(ai)
	---@class SimpleAILevel
	---@field name string
	---@field slip number chance to pass over a constructor that is due, and to take any army unit or factory instead of the best one
	---@field builders number constructors that a team wants at most
	---@field builderIncome number metal per second for which it wants another one, after the first two
	---@field overflow number share of its metal storage above which a team wants another factory; free metal fills up to 0.25
	---@field factoryIncome number metal per second it needs for each factory that it has, before it adds a third one

	-- One row per level. The rules read its fields and never ask for a level by name, so every row has every field.
	local LEVELS = {
		easy = {
			name = "easy",
			slip = 0.25,
			builders = 2,
			builderIncome = 5,
			overflow = 0.8,
			factoryIncome = 25,
		},
		normal = {
			name = "normal",
			slip = 0.1,
			builders = 6,
			builderIncome = 8,
			overflow = 0.3,
			factoryIncome = 12,
		},
		hard = {
			name = "hard",
			slip = 0,
			builders = 10,
			builderIncome = 5,
			overflow = 0.3,
			factoryIncome = 8,
		},
		-- For the scenarios, which were balanced when units and factories were chosen by chance and constructors were never
		-- counted.
		classic = {
			name = "classic",
			slip = 0.8,
			builders = math.huge,
			builderIncome = 1,
			overflow = 0.24, -- also teams that spend all of their free metal
			factoryIncome = 20,
		},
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
