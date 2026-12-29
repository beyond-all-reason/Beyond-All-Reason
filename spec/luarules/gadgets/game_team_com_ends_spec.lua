local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local COMMANDER, TANK = 1, 2

---@param options { luaAIs: table<integer, string>?, allyTeamOf: table<integer, integer>?, units: table<integer, integer[]>, dying: table<integer, boolean>?, frame: integer?, modOptions: table? }
---dying: the IDs, counted up from 1, of the units in their death animation.
---units: def IDs by team. Team N plays in ally team N unless allyTeamOf says otherwise, Gaia is the last team.
---@return table world killed: teams in the order they died, removed: whether the gadget removed itself
local function load(options)
	local world = { killed = {}, removed = false, frame = options.frame or 9000, units = {}, unitIDs = {} }
	local allyTeamOf, teamList, allyTeamList, teamsOf = {}, {}, {}, {}
	local gaiaTeamID = #options.units + 1

	for teamID = 0, gaiaTeamID do
		local allyTeamID = options.allyTeamOf and options.allyTeamOf[teamID] or teamID
		allyTeamOf[teamID] = allyTeamID
		teamList[#teamList + 1] = teamID
		if not teamsOf[allyTeamID] then
			teamsOf[allyTeamID] = {}
			allyTeamList[#allyTeamList + 1] = allyTeamID
		end
		table.insert(teamsOf[allyTeamID], teamID)
		for _, unitDefID in ipairs(options.units[teamID] or {}) do
			local unitID = #world.unitIDs + 1
			world.unitIDs[unitID] = unitID
			world.units[unitID] = { defID = unitDefID, team = teamID }
		end
	end

	local dead = {}
	local modOptions = options.modOptions or { deathmode = "com" }
	local env = SpecEnv.new({
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
			RemoveGadget = function()
				world.removed = true
			end,
		},
		BAR = { Utilities = {} },
		UnitDefs = {
			[COMMANDER] = { customParams = { iscommander = true } },
			[TANK] = { customParams = {} },
		},
		Spring = {
			GetModOptions = function()
				return modOptions
			end,
			GetGameFrame = function()
				return world.frame
			end,
			GetGaiaTeamID = function()
				return gaiaTeamID
			end,
			GetTeamList = function(allyTeamID)
				return allyTeamID and teamsOf[allyTeamID] or teamList
			end,
			GetAllyTeamList = function()
				return allyTeamList
			end,
			GetTeamLuaAI = function(teamID)
				return options.luaAIs and options.luaAIs[teamID] or ""
			end,
			GetTeamInfo = function(teamID)
				return teamID, 0, dead[teamID] or false, false, "", allyTeamOf[teamID]
			end,
			KillTeam = function(teamID)
				dead[teamID] = true
				world.killed[#world.killed + 1] = teamID
			end,
			GetAllUnits = function()
				return world.unitIDs
			end,
			GetUnitDefID = function(unitID)
				return world.units[unitID].defID
			end,
			GetUnitIsDead = function(unitID)
				return options.dying ~= nil and options.dying[unitID] == true
			end,
			GetUnitTeam = function(unitID)
				return world.units[unitID].team
			end,
			GetUnitAllyTeam = function(unitID)
				return allyTeamOf[world.units[unitID].team]
			end,
			GetUnitPosition = function()
				return 0, 0, 0
			end,
		},
	})
	env.BAR.Utilities.IsPvETeam = SpecEnv.include(env, "common/springUtilities/teamFunctions.lua").IsPvETeam
	SpecEnv.include(env, "luarules/gadgets/game_team_com_ends.lua")
	env.gadget:Initialize()
	world.gadget = env.gadget

	return world
end

describe("game_team_com_ends", function()
	describe("on a LuaRules reload", function()
		it("leaves a PvE team without a commander alive", function()
			for _, luaAI in ipairs({ "RaptorsAI", "ScavengersAI" }) do
				local world = load({ units = { [0] = { COMMANDER }, { TANK } }, luaAIs = { luaAI } })

				assert.are.same({}, world.killed)
				assert.is_false(world.removed)
			end
		end)

		it("leaves the teammates of a PvE team alive", function()
			local world = load({
				units = { [0] = { COMMANDER }, { TANK }, { TANK } },
				luaAIs = { [2] = "ScavengersAI" },
				allyTeamOf = { [1] = 1, [2] = 1, [3] = 2 },
			})

			assert.are.same({}, world.killed)
		end)

		it("destroys a normal ally team without a commander", function()
			local world = load({
				units = { [0] = { COMMANDER }, { TANK }, { TANK }, { COMMANDER }, { TANK } },
				luaAIs = { [4] = "RaptorsAI" },
				allyTeamOf = { [1] = 1, [2] = 1, [3] = 2, [4] = 3, [5] = 4 },
			})

			assert.are.equal(1, world.killed[1])
			assert.are.equal(2, world.killed[2])
			assert.is_nil(world.killed[3])
		end)

		it("destroys an ally team without a commander in every mode that ends teams by commanders", function()
			for _, deathmode in ipairs({ "com", "own_com", "dominion", "builders" }) do
				local world = load({
					units = { [0] = { COMMANDER }, { TANK }, { COMMANDER } },
					modOptions = { deathmode = deathmode },
				})

				assert.is_false(world.removed, deathmode)
				assert.are.same({ 1 }, world.killed, deathmode)
			end
		end)

		it("destroys nobody when it removes itself", function()
			for _, modOptions in ipairs({
				{ deathmode = "killall" },
				{ deathmode = "neverend" },
				{ deathmode = "com", editor_sandbox = "1" },
			}) do
				local world = load({ units = { [0] = { TANK }, { TANK } }, modOptions = modOptions })

				assert.is_true(world.removed)
				assert.are.same({}, world.killed)
			end
		end)
	end)

	it("destroys nobody at the start of a game", function()
		local world = load({ units = { [0] = {}, {} }, frame = 0 })

		assert.are.same({}, world.killed)
	end)

	it("still ends an ally team with its last commander after a reload", function()
		local world = load({ units = { [0] = { COMMANDER }, { COMMANDER }, { TANK } }, luaAIs = { [2] = "RaptorsAI" } })

		world.gadget:UnitDestroyed(2, COMMANDER, 1)
		world.gadget:GameFrame(world.frame + 1)

		assert.are.same({ 1 }, world.killed)
	end)

	it("does not count a commander that is dying during a reload", function()
		local world = load({ units = { [0] = { COMMANDER }, { COMMANDER, COMMANDER } }, dying = { [2] = true } })
		assert.are.same({}, world.killed)

		world.gadget:UnitDestroyed(3, COMMANDER, 1)
		world.gadget:GameFrame(world.frame + 1)

		assert.are.same({ 1 }, world.killed)
	end)
end)
