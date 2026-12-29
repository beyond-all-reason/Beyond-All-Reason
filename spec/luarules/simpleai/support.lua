-- Loads luarules/gadgets/ai_simpleai.lua with the files of luarules/simpleai/ into a world without units, and gives
-- the specs its table `ai`.
--
--   local game = SimpleAISupport.load({ teams = { [0] = "SimpleAI" } })
--   game.ai.AnswerAirAttack(0, 1)
--
-- `ai` accepts only the names that luarules/simpleai/context.lua declares, for reading and for writing. Reading a function
-- before its file has loaded is an error too: a local would keep the nil.

local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local GADGET = "luarules/gadgets/ai_simpleai.lua"
local FOLDER = "luarules/simpleai/"
local CONTEXT = FOLDER .. "context.lua"
local GAIA_TEAM = 9

local SimpleAISupport = { GADGET = GADGET, FOLDER = FOLDER }

---@return table<string, boolean> declared names of the `---@field` lines
---@return table<string, boolean> functions those of them that are functions
local function annotatedNames()
	local names, functions = {}, {}
	for line in io.lines(CONTEXT) do
		local field, fieldType = line:match("^%s*%-%-%-@field ([%w_]+) (%w+)")
		if field then
			names[field] = true
			functions[field] = fieldType == "fun" or nil
		end
	end
	assert(next(functions), CONTEXT)
	return names, functions
end

---The fields that context.lua gives the table are declared; a function needs its `---@field` line as well.
local function onlyDeclared(ai)
	local declared, functions = annotatedNames()
	for name, value in pairs(ai) do
		assert(type(value) ~= "function" or functions[name], name .. " has no @field line in " .. CONTEXT)
		declared[name] = true
	end
	local function check(name)
		if not declared[name] then
			error(("%s does not declare ai.%s"):format(CONTEXT, tostring(name)), 3)
		end
	end
	return setmetatable(ai, {
		__index = function(_, name)
			check(name)
			if functions[name] then
				error(("ai.%s is read before the file that defines it has loaded"):format(name), 2)
			end
		end,
		__newindex = function(_, name, value)
			check(name)
			rawset(ai, name, value)
		end,
	})
end

---@class SimpleAISpecSetup
---@field teams table<integer, string|false> teamID -> its Lua AI, "" for a human, false for an AI on a player's machine
---@field singlePlayer boolean?
---@field unsynced boolean?
---@field teamKeys table<integer, table<string, string>>? teamID -> keys of its start script section, unknown to the engine
---@field modOptions table<string, string>?
---@field spring table<string, function>? more functions of Spring, which SimpleAI takes into locals when it loads

---@class SimpleAISpecGame
---@field gadget table
---@field returned any by the gadget file
---@field ai SimpleAIContext? nil when context.lua was not loaded
---@field files string[] those of luarules/simpleai/ in the order they were loaded
---@field env table

---Runs the main chunk of the gadget, without Initialize.
---@param setup SimpleAISpecSetup
---@return SimpleAISpecGame
function SimpleAISupport.load(setup)
	local game = { files = {} }
	local function nothing() end
	local env = SpecEnv.new({
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return not setup.unsynced
			end,
			UpdateCallIn = nothing,
			RemoveCallIn = nothing,
			AddChatAction = nothing,
		},
		BAR = {
			Utilities = {
				Gametype = {
					IsSinglePlayer = function()
						return setup.singlePlayer or false
					end,
				},
			},
		},
		tracy = { ZoneBeginN = nothing, ZoneEnd = nothing },
		math = {
			clamp = function(value, low, high)
				return math.max(low, math.min(value, high))
			end,
		},
		UnitDefs = {},
		WeaponDefs = {},
		CMD = { STOP = 0, MOVE = 10, FIGHT = 16, DGUN = 105, OPT_ALT = 128, OPT_CTRL = 64, OPT_SHIFT = 32 },
		Game = { windMin = 0, windMax = 20 },
		Spring = {
			GetTeamList = function()
				local teams = { GAIA_TEAM }
				for teamID in pairs(setup.teams) do
					teams[#teams + 1] = teamID
				end
				return teams
			end,
			GetGaiaTeamID = function()
				return GAIA_TEAM
			end,
			GetTeamLuaAI = function(teamID)
				return setup.teams[teamID] or ""
			end,
			GetTeamInfo = function(teamID, getTeamKeys)
				local isAI = setup.teams[teamID] == false
				if getTeamKeys == false then
					return teamID, 0, false, isAI, "", teamID, 1
				end
				return teamID, 0, false, isAI, "", teamID, 1, setup.teamKeys and setup.teamKeys[teamID] or {}
			end,
			GetAllyTeamList = function()
				return {}
			end,
			GetTeamAllyTeamID = function(teamID)
				return teamID
			end,
			GetModOptions = function()
				return setup.modOptions or {}
			end,
			GetGroundExtremes = function()
				return 0, 100, 0, 100
			end,
			GetTeamUnits = function()
				return {}
			end,
			GetTeamUnitDefCount = function()
				return 0
			end,
			GetTeamStartPosition = function()
				return 100, 0, 100, true
			end,
		},
	})
	for name, func in pairs(setup.spring or {}) do
		env.Spring[name] = func
	end
	local include = env.VFS.Include
	env.VFS.Include = function(path, ...)
		local value = include(path, ...)
		if path:sub(1, #FOLDER) == FOLDER then
			game.files[#game.files + 1] = path:sub(#FOLDER + 1)
		end
		if path ~= CONTEXT then
			return value
		end
		return function(...)
			game.ai = onlyDeclared(value(...))
			return game.ai
		end
	end
	game.env = env
	game.returned = SpecEnv.include(env, GADGET)
	game.gadget = env.gadget
	---@cast game SimpleAISpecGame
	return game
end

return SimpleAISupport
