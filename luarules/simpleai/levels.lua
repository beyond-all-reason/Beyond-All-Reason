-- levels.lua ------------------------------------------------------------------
-- How strong each team plays, and what it may do that a player cannot.

---@param ai SimpleAIContext
return function(ai)
	-- "Never" and "no limit" are numbers too: 0 or math.huge. Classic is for the scenarios, which were balanced when units
	-- and factories were chosen by chance and constructors were never counted.
	local DIALS = {
		-- Chance to pass over a due constructor or the most urgent need, and to take any army unit or factory, not the best.
		slip = { easy = 0.25, normal = 0.1, hard = 0, classic = 0.8 },
		-- Constructors at most, and the metal per second for which a team wants another one, after the first two.
		builders = { easy = 2, normal = 6, hard = 6, classic = 30 },
		builderIncome = { easy = 5, normal = 8, hard = 8, classic = 3 },
		-- Share of the metal storage above which it wants another factory. Free metal fills up to 0.25.
		overflow = { easy = 0.8, normal = 0.3, hard = 0.3, classic = 0.24 },
		-- Metal per second that it needs for each factory it has, before it adds a third one.
		factoryIncome = { easy = 25, normal = 12, hard = 8, classic = 13 },
		-- Frames between two projects of a builder, give or take 30%, or half a turn of the team when that is longer.
		pause = { easy = 300, normal = 45, hard = 0, classic = 0 },
		-- Share of the metal spots per living team that it takes.
		extractors = { easy = 0.25, normal = 1, hard = math.huge, classic = math.huge },
		-- Metal per second for each construction turret.
		nano = { easy = math.huge, normal = 12, hard = 8, classic = 60 },
		-- Metal of its turrets for each metal of all the army units it has built, give or take 20%.
		defence = { easy = 0.6, normal = 0.35, hard = 0.25, classic = 2 },
		-- Frames between a danger and the answer to it, give or take 30%.
		react = { easy = 90, normal = 45, hard = 15, classic = 0 },
		-- Frame of the first attack at the earliest. A third of it is the least time between two.
		firstWave = { easy = 17500, normal = 7200, hard = 0, classic = 7200 },
		-- Size of a wave: so many seconds of the metal income, but at least so much metal.
		waveSeconds = { easy = 25, normal = 30, hard = 30, classic = 0 },
		waveMetal = { easy = 250, normal = 500, hard = 500, classic = 250 },
		-- Strength that a wave needs for each strength known at its target, 0 = any target.
		odds = { easy = 0, normal = 0.9, hard = 1, classic = 0 },
		-- Share of itself at which a wave turns back from a stronger enemy, 0 = never.
		retreat = { easy = 0, normal = 0.35, hard = 0.5, classic = 0 },
		-- Frames until a lost scout is replaced, math.huge = no scout at all.
		scout = { easy = math.huge, normal = 10800, hard = 5400, classic = math.huge },
	} ---@type table<string, table<string, number>>

	---@class SimpleAILevel
	---@field name string
	---@field [string] number each of the dials

	-- One row per level. The rules read its fields and never ask for a level by name.
	local LEVELS = {} ---@type table<string, SimpleAILevel>
	for _, name in ipairs({ "easy", "normal", "hard", "classic" }) do
		LEVELS[name] = { name = name }
		for dial, values in pairs(DIALS) do
			LEVELS[name][dial] = values[name]
		end
	end

	-- The other names leave the choice to the mod option.
	local LEVEL_OF_AI = { SimpleAIEasy = "easy", SimpleAIHard = "hard", SimpleCheaterAI = "hard" } ---@type table<string, string?>

	---@class SimpleAICheats
	---@field gift boolean it gets free metal and energy at a limited rate while it is short of them
	---@field dgunEnergy boolean d-gun shots cost it nothing, so it orders several at once
	---@field seesAll boolean acts on enemies that its side does not see
	local CHEATER = { gift = true, dgunEnergy = true, seesAll = true } ---@type SimpleAICheats
	-- Allies could take what an adopted team has again and again.
	local ADOPTED = { gift = false, dgunEnergy = false, seesAll = true } ---@type SimpleAICheats
	local CHEAT_NAMES = { "gift", "dgunEnergy", "seesAll" }

	local levelOf, cheatsOf, giftScale, isAdopted = ai.levelOf, ai.cheatsOf, ai.giftScale, ai.isAdopted

	-- Call it after isAdopted is set, which decides the level and the cheats.
	function ai.SetLevel(teamID)
		-- The keys of its section in the start script that the engine does not know. They can hold anything.
		local teamKeys = select(8, Spring.GetTeamInfo(teamID, true)) --[[@as table<string, string?>]]
		giftScale[teamID] = tonumber(teamKeys.simpleai_gift) or 1
		if isAdopted[teamID] then
			levelOf[teamID], cheatsOf[teamID] = LEVELS.hard, ADOPTED
		else
			local level = teamKeys.simpleai_level
				or LEVEL_OF_AI[Spring.GetTeamLuaAI(teamID)]
				or Spring.GetModOptions().simpleai_level
			levelOf[teamID], cheatsOf[teamID] = LEVELS[level] or LEVELS.normal, CHEATER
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
