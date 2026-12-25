-- common/pve_modes.lua only names things that live elsewhere: every name is looked up where it comes from

local lfs = require("lfs")

local PveSpawner = VFS.Include("spec/support/pve_spawner.lua")
local PveSupport = VFS.Include("spec/luarules/pve/support.lua")
local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local DEVOUR = "luarules/gadgets/pve_boss_devour.lua"
local MODES = {
	raptors = {
		spawner = "raptor",
		word = "Raptor",
		options = { raptor_difficulty = "epic", raptor_graceperiodmult = 0.1, raptor_queentimemult = 0.1 },
		-- settings only this mode has
		ownSettings = { "raptorEggs", "useEggs" },
	},
	scavengers = {
		spawner = "scav",
		word = "Scav",
		gadget = "luarules/gadgets/scav_spawner_defense.lua", -- of its own, besides the shared one
		sendEvent = "scavEvent",
		options = { scav_difficulty = "epic", scav_graceperiodmult = 0.1, scav_bosstimemult = 0.1 },
		ownSettings = {
			"burrowOrder",
			"highValueChance",
			"highValueChanceMax",
			"highValueTargets",
			"swarmMode",
			"tierConfiguration",
			"unprocessedScavTurrets",
			"useScum",
		},
	},
}

local function read(path)
	local file = assert(io.open(path, "r"))
	local source = file:read("*a")
	file:close()
	return source
end

local function contains(source, literal)
	return source:find(literal, 1, true) ~= nil
end

-- what a name says once the mode and the way of writing are out of it, where that is not the neutral name
local NEUTRAL = {
	hivecount = "burrowcount",
	hivekills = "burrowkills",
	kills = "unitkills",
	raptorstart = "burrowspawntype",
	scavstart = "burrowspawntype",
}

---"raptorQueensKilled" and "scavBossesKilled" are both "bosseskilled", each only in its own mode
local function neutralName(name, word)
	local short = name:lower():gsub("^pve/?", ""):gsub("^" .. word:lower() .. "_?", "")
	short = short:gsub("queenskilled", "bosseskilled"):gsub("queen", "boss"):gsub("_", "")
	return NEUTRAL[short] or short
end

describe("common.pve_modes", function()
	-- no globals at all: it loads the same in LuaUI, in LuaRules and in a widget
	local modes = VFS.Include("common/pve_modes.lua", {})
	local unitDefs = PveSpawner.realDefs()

	it("lists raptors before scavengers", function()
		assert.are.equal(2, #modes)
		assert.are.equal("raptors", modes[1].name)
		assert.are.equal("scavengers", modes[2].name)
	end)

	for _, mode in ipairs(modes) do
		describe(mode.name, function()
			local source = MODES[mode.name]
			local gadget = source.gadget and read(source.gadget)

			it("names functions of BAR.Utilities", function()
				local utilities = read("common/springUtilities/teamFunctions.lua")
				for _, name in ipairs({ mode.gametype, mode.teamID, mode.allyTeamID }) do
					assert.is_true(contains(utilities, "\t" .. name .. " = function"), name)
				end
				assert.are.equal(1, mode.gametype:find("Is" .. source.word, 1, true))
				assert.are.equal("Get" .. source.word .. "TeamID", mode.teamID)
				assert.are.equal("Get" .. source.word .. "AllyTeamID", mode.allyTeamID)
			end)

			it("gives each name to the neutral name that means the same", function()
				for _, field in ipairs({ "eventTypes", "rulesParams", "modOptions", "notifications" }) do
					for neutral, name in pairs(mode[field]) do
						assert.are.equal(neutral:lower(), neutralName(name, source.word), field)
					end
				end
				for name, neutral in pairs(mode.configNames) do
					local short = name:lower():gsub("queen", "boss"):gsub(source.word:lower(), "", 1)
					short = short
						:gsub("^mins$", "minunits")
						:gsub("^maxs$", "maxunits")
						:gsub("^(m%l%l)bossanger$", "%1anger")
					assert.are.equal(neutral:lower(), short)
				end
			end)

			it("names a Lua AI, a settings file and its options", function()
				local found = false
				for _, ai in ipairs(VFS.Include("luaai.lua")) do
					found = found or ai.name == mode.luaAI
				end
				assert.is_true(found)
				assert.are.equal(1, mode.luaAI:find(source.word, 1, true))
				assert.is_true(VFS.FileExists(mode.config .. ".lua"))
				assert.are.equal("luarules/pve/modes/" .. mode.name, mode.modeFile)

				local options = {}
				for _, option in ipairs(SpecEnv.include(SpecEnv.new(), "modoptions.lua")) do
					options[option.key] = option.type
				end
				local named = {}
				for _, key in pairs(mode.modOptions) do
					assert.is_not_nil(options[key], key)
					named[key] = true
				end
				local prefix = source.spawner .. "_"
				for key in pairs(options) do
					if key:sub(1, #prefix) == prefix and key ~= prefix .. "defense_options" then -- (a heading)
						assert.is_true(named[key], key)
					end
				end
			end)

			it("names notifications that have a sound", function()
				local sounds = read("sounds/voice/config.lua")
				for _, id in pairs(mode.notifications) do
					assert.is_true(contains(sounds, '["' .. id .. '"]'), id)
				end
			end)

			it("names the events the spawner sends", function()
				local sent, named = {}, {}
				for file in lfs.dir("luarules/pve") do
					local code = file:find("%.lua$") and read("luarules/pve/" .. file) or ""
					for name in code:gmatch('pve%.sendEvent%("(%w+)"') do
						sent[mode.eventTypes[name] or name] = true
					end
				end
				for _, eventType in pairs(mode.eventTypes) do
					named[eventType] = true
				end
				assert.are.same(sent, named)
				if gadget then
					assert.is_true(contains(gadget, 'SendToUnsynced("' .. mode.event .. '"'))
					local sentByGadget = {}
					for eventType in gadget:gmatch("%s" .. source.sendEvent .. '%("(%w+)"') do
						sentByGadget[eventType] = true
					end
					assert.are.same(sentByGadget, named)
				end
			end)

			for _, spawner in ipairs({ "shared spawner", gadget and "spawner of its own" }) do
				it("names the rules params that the " .. spawner .. " publishes, with their types", function()
					local game = spawner == "shared spawner"
							and PveSupport.newGame(mode.name, { defs = unitDefs, options = source.options })
						or PveSpawner.newGame(source.spawner, unitDefs, source.options)
					local params, seen = game.rulesParams, {}
					local function look()
						for name, value in pairs(params) do
							seen[name] = type(value)
						end
					end
					local limit = 10 * 60 * 30
					while params.BossFightStarted == 0 and game.frame < limit do
						game:runTo(game.frame + 30)
					end
					game:runTo(game.frame + 60)
					look()
					for _, unitID in ipairs(game:unitsOf(PveSpawner.PVE_TEAM)) do -- burrows and the boss as well
						game:destroyUnit(unitID, game.commanderID)
					end
					look()

					local named = {}
					for neutral, name in pairs(mode.rulesParams) do
						named[name] = mode.rulesParamTypes[neutral] or "number"
					end
					if mode.name == "scavengers" then -- set by its boss as the fight goes on, of any type
						for name in read(DEVOUR):gmatch('SetGameRulesParam%("([%w_]+)"') do
							seen[name] = seen[name] or named[name] or "not named"
						end
					end
					if mode.rulesParams.bossesTotal then
						seen[mode.rulesParams.bossesTotal] = "number" -- set from the second endless round on
						assert.is_true(contains(gadget, '"' .. mode.rulesParams.bossesTotal .. '"'))
						assert.is_true(contains(read("luarules/pve/boss.lua"), 'setRulesParam("bossesTotal"'))
					end
					assert.are.same(seen, named)
				end)
			end

			it("maps every setting that is named after the mode", function()
				local own = {}
				for _, name in ipairs(source.ownSettings) do
					own[name] = true
				end
				local function neutral(settings)
					local names = {}
					for name in pairs(settings) do
						if not own[name] then
							names[mode.configNames[name] or name] = name
						end
					end
					return names
				end

				local config = PveSpawner.loadConfig(source.spawner, unitDefs)
				local other = PveSpawner.loadConfig(source.spawner == "raptor" and "scav" or "raptor", unitDefs)
				local otherMode = modes[mode == modes[1] and 2 or 1]
				local otherOwn = {}
				for _, name in ipairs(MODES[otherMode.name].ownSettings) do
					otherOwn[name] = true
				end

				local names = neutral(config)
				for name in pairs(other) do
					if not otherOwn[name] then
						local neutralName = otherMode.configNames[name] or name
						assert.is_not_nil(names[neutralName], neutralName .. " is not in the " .. mode.name)
					end
				end

				-- every mapped name exists, and no two names end up as one
				local function turretOf(settings)
					local _, turret = next(settings.raptorTurrets or settings.scavTurrets)
					return turret
				end
				local turret = turretOf(config)
				local turretNames, otherTurretNames = {}, {}
				for name in pairs(turret) do
					turretNames[mode.configNames[name] or name] = true
				end
				for name in pairs(turretOf(other)) do
					otherTurretNames[otherMode.configNames[name] or name] = true
				end
				for name in pairs(otherTurretNames) do
					local isShared = turretNames[name] or not name:find("Anger", 1, true)
					assert.is_true(isShared, name .. " is not in a turret row of the " .. mode.name)
				end
				local taken = {}
				for name, neutralName in pairs(mode.configNames) do
					assert.is_true(config[name] ~= nil or turret[name] ~= nil, name)
					assert.is_nil(taken[neutralName], neutralName)
					assert.is_true(config[neutralName] == nil and turret[neutralName] == nil, neutralName)
					taken[neutralName] = true
				end
			end)
		end)
	end
end)
