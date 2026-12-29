-- Ambient state that the mission_api modules read at load time, kept out of the shared
-- root spec_helper. new() builds a SpecEnv that holds it, include() loads a module into
-- that env, and registerModules() loads the shared modules the way the gadget does.

local SpecEnv = VFS.Include("spec/support/spec_env.lua")

-- math.bit_and is one of Recoil's MathExtra additions, not standard Lua, so it needs a
-- stand-in here. Engine-side it takes a varargs list and folds it over 24-bit integers.
local function bitAnd(...)
	local result
	for _, value in ipairs({ ... }) do
		if result == nil then
			result = value
		else
			local folded, bit = 0, 1
			while result > 0 and value > 0 do
				if result % 2 == 1 and value % 2 == 1 then
					folded = folded + bit
				end
				result = math.floor(result / 2)
				value = math.floor(value / 2)
				bit = bit * 2
			end
			result = folded
		end
	end
	return result or 0
end

-- Command ids and option bits, as numbered in rts/Sim/Units/CommandAI/Command.h.
-- Modules that key a table by a command id at load fail on a bare `CMD = {}` with
-- "table index is nil", so the ids specs rely on are filled in here.
local function commandIDs()
	return {
		INSERT = 1,
		REMOVE = 2,
		WAIT = 5,
		TIMEWAIT = 6,
		DEATHWAIT = 7,
		SQUADWAIT = 8,
		GATHERWAIT = 9,
		MOVE = 10,
		FIGHT = 16,
		ATTACK = 20,
		GUARD = 25,
		REPAIR = 40,
		LOAD_UNITS = 75,
		RECLAIM = 90,
		MANUALFIRE = 105,
		RESURRECT = 125,
		CAPTURE = 130,
		--
		OPT_META = 4,
		OPT_INTERNAL = 8,
		OPT_RIGHT = 16,
		OPT_SHIFT = 32,
		OPT_CTRL = 64,
		OPT_ALT = 128,
		--
		MOVE_STATE = 50,
		FIRE_STATE = 45,
		MOVESTATE_HOLDPOS = 0,
		MOVESTATE_MANEUVER = 1,
		MOVESTATE_ROAM = 2,
		FIRESTATE_HOLDFIRE = 0,
		FIRESTATE_RETURNFIRE = 1,
		FIRESTATE_FIREATWILL = 2,
		FIRESTATE_FIREATNEUTRAL = 3,
		WAITCODE_TIME = 1,
		WAITCODE_DEATH = 2,
		WAITCODE_SQUAD = 3,
		WAITCODE_GATHER = 4,
	}
end

-- Team layout, for modules that read it once at load rather than per call. Two playing
-- allyTeams and Gaia on its own, which is the arrangement a mission likely runs under.
local function teamLayout()
	return {
		GetGaiaTeamID = function()
			return 2
		end,
		GetAllyTeamList = function()
			return { 0, 1, 2 }
		end,
		GetTeamAllyTeamID = function(teamID)
			return teamID
		end,
	}
end

local function ignoreWrite() end

local MissionSpecEnv = {}

-- GG.Sight's def in specs, apart from any def a spec uses
MissionSpecEnv.SIGHT_UNIT_DEF_ID = 9999

---A SpecEnv holding the mission stubs. Its GG is the spec file's own, which is where
---Builders.MissionApi installs GG['MissionAPI'].
---@param overrides table|nil globals for the env; a table for Spring, CMD or math is
---merged over the mission stubs for it rather than replacing them.
---@return table
function MissionSpecEnv.new(overrides)
	local globals = {
		GG = GG,
		math = { bit_and = bitAnd },
		CMD = commandIDs(),
		Spring = teamLayout(),
		-- A spec that needs defs sets its own on the env.
		UnitDefs = {},
		WeaponDefs = {},
	}

	for name, value in pairs(overrides or {}) do
		local stubs = globals[name]
		if name ~= "GG" and type(stubs) == "table" and type(value) == "table" then
			for key, stub in pairs(value) do
				stubs[key] = stub
			end
		else
			globals[name] = value
		end
	end

	local env = SpecEnv.new(globals)

	env.GG.Sight = env.GG.Sight or { UnitDefID = MissionSpecEnv.SIGHT_UNIT_DEF_ID }
	env.GG.UnitAttributes = {
		SetUnitDefAttribute = ignoreWrite,
		SetUnitAttribute = ignoreWrite,
		SetUnitDefModifier = ignoreWrite,
		SetUnitModifier = ignoreWrite,
		SetUnitDefWeaponAttribute = ignoreWrite,
		SetUnitWeaponAttribute = ignoreWrite,
		SetUnitDefWeaponModifier = ignoreWrite,
		SetUnitWeaponModifier = ignoreWrite,
		WEAPON_DEATH = -1,
		WEAPON_SELFD = -2,
	}

	return env
end

MissionSpecEnv.include = SpecEnv.include

---Load the shared modules into the env, in the order the gadget loads them.
---@param env table
---@return table modules GG['MissionAPI'].Modules
function MissionSpecEnv.registerModules(env)
	local GG = env.GG
	GG["MissionAPI"] = GG["MissionAPI"] or {}
	local modules = GG["MissionAPI"].Modules or {}
	GG["MissionAPI"].Modules = modules
	local function includeModule(path)
		return SpecEnv.include(env, path)
	end
	modules.ParameterTypes = modules.ParameterTypes or includeModule("luarules/mission_api/parameter_types.lua")
	modules.ConditionKinds = modules.ConditionKinds or includeModule("luarules/mission_api/condition_kinds.lua")
	modules.Difficulty = modules.Difficulty or includeModule("luarules/mission_api/difficulty.lua")
	modules.Variables = modules.Variables or includeModule("luarules/mission_api/variables.lua")
	modules.UnitQuery = modules.UnitQuery or includeModule("luarules/mission_api/unit_query.lua")
	modules.SeismicContacts = modules.SeismicContacts or includeModule("luarules/mission_api/seismic_contacts.lua")
	modules.DetectionLevels = modules.DetectionLevels or includeModule("luarules/mission_api/detection_levels.lua")
	modules.Scheduler = modules.Scheduler or includeModule("luarules/mission_api/scheduler.lua")
	modules.Interface = modules.Interface or includeModule("luarules/mission_api/interface.lua")
	modules.AiSignals = modules.AiSignals or includeModule("luarules/mission_api/ai_signals.lua")
	return modules
end

return MissionSpecEnv
