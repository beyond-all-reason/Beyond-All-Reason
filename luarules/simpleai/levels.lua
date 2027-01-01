-- levels.lua ------------------------------------------------------------------
-- How strong each team plays, and whether it knows where all enemies are.

---@param ai SimpleAIContext
return function(ai)
	-- "Never" and "no limit" are numbers too: 0 or math.huge.
	local DIALS = {
		-- Chance to pass over a due constructor or the most urgent need, and to take any army unit or factory, not the best.
		slip = { easy = 0.25, normal = 0.1, hard = 0 },
		-- Constructors at most, and the metal per second for which a team wants another one, after the first two.
		builders = { easy = 2, normal = 6, hard = 6 },
		builderIncome = { easy = 5, normal = 8, hard = 5 },
		-- How many more it may have while its metal overflows.
		overflowBuilders = { easy = 0, normal = 2, hard = 2 },
		-- Share of the metal storage above which its metal overflows, so that it wants another factory.
		overflow = { easy = 0.8, normal = 0.3, hard = 0.3 },
		-- Metal per second that it needs for each factory it has, before it adds a third one.
		factoryIncome = { easy = 25, normal = 12, hard = 8 },
		-- Frames between two projects of a builder, give or take 30%, or half a turn of the team when that is longer.
		pause = { easy = 300, normal = 120, hard = 0 },
		-- Share of the metal spots per living team that it takes.
		extractors = { easy = 0.25, normal = 1, hard = math.huge },
		-- Metal per second for each construction turret, and how many it wants for each factory at least.
		nano = { easy = 20, normal = 12, hard = 12 },
		nanoPerFactory = { easy = 0, normal = 1, hard = 1 },
		-- Metal per second from which on it wants any of these, 0 = at once. Before that extractors pay more.
		nanoFrom = { easy = 20, normal = 20, hard = 20 },
		-- Constructors at most that it may have more while metal spots are free.
		expand = { easy = 0, normal = 1, hard = 3 },
		-- Metal of its turrets for each metal of all the army units it has built, give or take 20%.
		defence = { easy = 0.6, normal = 0.35, hard = 0.25 },
		-- Frames between a danger and the answer to it, give or take 30%.
		react = { easy = 90, normal = 45, hard = 15 },
		-- Frame of the first attack at the earliest. A third of it is the least time between two.
		firstWave = { easy = 17500, normal = 7200, hard = 0 },
		-- Size of a wave: so many seconds of the metal income, but at least so much metal.
		waveSeconds = { easy = 25, normal = 30, hard = 30 },
		waveMetal = { easy = 250, normal = 500, hard = 500 },
		-- Share of itself at which a wave turns back from a stronger enemy, 0 = never.
		retreat = { easy = 0, normal = 0.35, hard = 0.5 },
		-- Frames until a lost scout is replaced, math.huge = no scout at all.
		scout = { easy = math.huge, normal = 10800, hard = 5400 },
		-- Constructors that reclaim wrecks at once, 0 = none, and how far from the base.
		harvest = { easy = 0, normal = 0, hard = 3 },
		harvestRange = { easy = 0, normal = 1500, hard = 6000 },
		-- Energy per second from which on it wants one energy storage, math.huge = never.
		storeIncome = { easy = 600, normal = 400, hard = 250 },
		-- Gun turrets around the main factory of a rich team, math.huge = no limit, and those that a poor one has as well.
		baseTurrets = { easy = 5, normal = 6, hard = 8 },
		leastTurrets = { easy = 0, normal = 4, hard = 4 },
		-- Extractors with which a base without any gun turret gets a cheap one, whatever its army is worth, math.huge = never.
		firstGun = { easy = 4, normal = 4, hard = 4 },
		-- Gun turrets for each extractor far from the base, 0 = none.
		outposts = { easy = 0.25, normal = 0.5, hard = 0.5 },
		-- Metal in stock above half of the storage counts as income, spread over so many seconds, math.huge = none.
		stockSeconds = { easy = math.huge, normal = math.huge, hard = 60 },
		-- Resurrection bots at most, and how far from the base they go for wrecks, 0 = they only repair.
		bots = { easy = 0, normal = 0, hard = 5 },
		botRange = { easy = 0, normal = 0, hard = 6000 },
		-- Resurrection bots at most of a SimpleDefenderAI, which only repair.
		defenderBots = { easy = 2, normal = 3, hard = 5 },
		-- Share of the way to the enemy up to which builders go for wrecks without cover, 1 = no line.
		front = { easy = 0.4, normal = 0.5, hard = 0.6 },
		-- Strength of allied units at a place for each strength known there that opens it to builders, and lets those that fled
		-- go on there, 0 = no place is opened.
		cover = { easy = 0, normal = 1.5, hard = 1.5 },
		-- Constructors far from the base that get a guard, 0 = none.
		escorts = { easy = 1, normal = 1, hard = 2 },
		-- Share of its health below which an army unit goes away for its repair, 0 = never.
		mend = { easy = 0.2, normal = 0.3, hard = 0.7 },
		-- The same while its wave is in contact with enemies. The lower one of both counts, 1 = always that of `mend`.
		mendInFight = { easy = 1, normal = 1, hard = 1 },
		-- Share of its health below which a wave that won a fight waits there for its repair, 0 = never.
		fieldMend = { easy = 0, normal = 0, hard = 0.8 },
		-- How many times all known enemies the armies of a side must be to attack its base first, math.huge = never.
		finish = { easy = math.huge, normal = 4, hard = 3 },
		-- Radars at most, for a team whose income pays for so many, and mobile ones.
		radars = { easy = 2, normal = 5, hard = 8 },
		mobileRadars = { easy = 0, normal = 0, hard = 1 },
		-- Units or constructors that do nothing but repair, 0 = none.
		menders = { easy = 0, normal = 0, hard = 2 },
		-- Share of a wave that has to be at the place where it gathers.
		gather = { easy = 0.6, normal = 0.6, hard = 0.8 },
		-- Distance of a next target from which on a wave gathers once more on the way, math.huge = never.
		regather = { easy = math.huge, normal = 1800, hard = 1800 },
		-- 1 = units of a longer range stay behind the others, 0 = all go to the same place.
		lines = { easy = 0, normal = 0, hard = 1 },
		-- 1 = nobody marches faster than the slowest one of the wave.
		pace = { easy = 0, normal = 0, hard = 1 },
		-- Move state of army units: 1 = manoeuvre, 2 = roam.
		moveState = { easy = 2, normal = 2, hard = 1 },
		-- Share of the enemies known on the straight way in that a detour must avoid, 0 = a wave never makes one.
		flank = { easy = 0, normal = 0, hard = 0.3 },
		-- 1 = members far from their wave do not count and come back, and lone units and small waves join one near them.
		regroup = { easy = 0, normal = 1, hard = 1 },
		-- 1 = a wave that meets enemies on its march attacks them there.
		contact = { easy = 0, normal = 0, hard = 1 },
		-- Its strength for each strength known around it from which on it does that, 0 = `leave` decides about it. The attack
		-- itself goes on until `leave`.
		marchOdds = { easy = 0, normal = 0, hard = 1 },
		-- So near to its centre a marching wave takes known extractors first, 0 = it passes them.
		loot = { easy = 0, normal = 0, hard = 1000 },
		-- Worth as a target of each metal in a rich field of wrecks that reclaimers can get to, 0 = it is none.
		fieldWorth = { easy = 0, normal = 0, hard = 0.5 },
		-- 1 = a wave without a target holds the outer metal spots, 0 = it falls back.
		hold = { easy = 0, normal = 0, hard = 1 },
		-- 1 = units that reach further than gun turrets stop at their range from a known one, and the others wait for them.
		siege = { easy = 0, normal = 0, hard = 1 },
		-- 1 = members of one line stand side by side and the toughest ones before them, 0 = all go to the same place.
		spread = { easy = 0, normal = 0, hard = 1 },
		-- 1 = a wave forms a line out of reach of the enemies and attacks from there at once, 0 = each one goes by itself.
		lineUp = { easy = 0, normal = 0, hard = 1 },
		-- Strength of a wave for each strength known around it below which all of it leaves, 0 = never, only by `retreat`.
		leave = { easy = 0, normal = 0, hard = 0.7 },
		-- 1 = a wave marches around the range of known turrets.
		route = { easy = 0, normal = 0, hard = 1 },
		-- 1 = a wave that is beaten or has no target waits at the forward point of its team, 0 = it goes home.
		fallback = { easy = 0, normal = 0, hard = 1 },
		-- Frames in which an army forgets the enemy units that it has seen, 0 = it knows only what the side sees or saw there.
		memory = { easy = 0, normal = 0, hard = 7200 },
		-- Strength that a wave needs for each strength of units and of buildings known at its target, 0 = any target.
		marginMobile = { easy = 0, normal = 0.9, hard = 1.3 },
		marginFixed = { easy = 0, normal = 0.9, hard = 1.5 },
		-- 1 = a side that is far ahead keeps as much at home as is known near its base, 0 = a fixed share.
		guard = { easy = 0, normal = 0, hard = 1 },
		-- Strength of all at home whom an alarm calls for each strength of the danger from which on they go there, 0 = always.
		alarmOdds = { easy = 0, normal = 0, hard = 0.7 },
		-- Share of its metal income that a team sends to the one that builds the T2 factory of the side, 0 = it takes no part
		-- in that: it sends nothing, is never that one and gets no constructor from it.
		fund = { easy = 0, normal = 0.25, hard = 0.25 },
		-- 1 = the team that builds that factory goes on with its T1 army, and reclaims its T1 factories to finish it. Then it
		-- looks after the economy and T2, and the others follow later. 0 = it only saves for the factory, without an army.
		-- Off, as sides with it had more T2 but lost 7 of 8 team games against sides without it.
		techRole = { easy = 0, normal = 0, hard = 0 },
		-- 1 = a team with a T2 factory gives a human ally or another AI without one a T2 constructor.
		gift = { easy = 1, normal = 1, hard = 1 },
		-- How many times all known enemy units the army of a team must be to go to T2 alone after one factory, 0 = never.
		leadT2 = { easy = 0, normal = 0, hard = 0 },
	} ---@type table<string, table<string, number>>

	---@class SimpleAILevel
	---@field name string
	---@field [string] number each of the dials

	-- One row per level. The rules read its fields and never ask for a level by name.
	local LEVELS = {} ---@type table<string, SimpleAILevel>
	for _, name in ipairs({ "easy", "normal", "hard" }) do
		LEVELS[name] = { name = name }
		for dial, values in pairs(DIALS) do
			LEVELS[name][dial] = values[name]
		end
	end

	-- The other names leave the choice to the mod option.
	local LEVEL_OF_AI = { SimpleAIEasy = "easy", SimpleAIHard = "hard" } ---@type table<string, string?>

	local levelOf, seesAll, isAdopted = ai.levelOf, ai.seesAll, ai.isAdopted
	local modOptions = Spring.GetModOptions()

	function ai.RenewHarvesting()
		ai.harvesting = false
		for _, level in pairs(levelOf) do -- the order does not matter
			ai.harvesting = ai.harvesting or level.harvest > 0 or level.botRange > 0
		end
	end

	-- Call it after isAdopted is set, which decides the level.
	function ai.SetLevel(teamID)
		seesAll[teamID] = modOptions.simpleai_fullsight == true
		if isAdopted[teamID] then
			levelOf[teamID] = LEVELS.hard
		else
			-- The keys of its section in the start script that the engine does not know. They can hold anything.
			local teamKeys = select(8, Spring.GetTeamInfo(teamID, true)) --[[@as table<string, string?>]]
			local level = teamKeys.simpleai_level
				or LEVEL_OF_AI[Spring.GetTeamLuaAI(teamID)]
				or modOptions.simpleai_level
			levelOf[teamID] = LEVELS[level] or LEVELS.normal
		end
		-- In rows of their own, as other teams share that of the level.
		if ai.isDefenderAI[teamID] then
			-- Its army stays near the turrets that repair, and all of its resurrection bots do nothing else.
			local mend = math.max(levelOf[teamID].mend, 0.35)
			local own = { harvest = 0, botRange = 0, baseTurrets = 12, mend = mend, menders = 0, mobileRadars = 0 }
			own.bots = levelOf[teamID].defenderBots
			levelOf[teamID] = table.merge(levelOf[teamID], own)
		end
		if ai.isDefenderAI[teamID] or isAdopted[teamID] then
			-- What an adopted team has belongs to a player who can come back.
			levelOf[teamID] = table.merge(levelOf[teamID], { fund = 0, gift = 0 })
		end
		ai.RenewHarvesting()
	end

	-- For the dev command.
	function ai.DescribeLevel(teamID)
		return "level " .. levelOf[teamID].name .. ", sees all enemies: " .. (seesAll[teamID] and "yes" or "no")
	end

	for _, teamID in ipairs(ai.SimpleAITeamIDs) do
		ai.SetLevel(teamID)
	end
	ai.LEVELS = LEVELS
end
