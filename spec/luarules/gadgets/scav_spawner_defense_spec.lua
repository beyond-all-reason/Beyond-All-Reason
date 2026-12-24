local PveSpawner = VFS.Include("spec/support/pve_spawner.lua")

local UNITS = PveSpawner.realDefs()
-- the shortest grace period and boss time a host can set; the grace period of this difficulty is two minutes
local OPTIONS = { scav_difficulty = "epic", scav_graceperiodmult = 0.1, scav_bosstimemult = 0.1 }
local GRACE_END = 12 * 30
local BOSS_LIMIT = 10 * 60 * 30

local function isBeacon(unit)
	return unit.name:find("^scavbeacon_") ~= nil
end

describe("scavenger spawner", function()
	local game ---@type PveSpawnerGame

	before_each(function()
		game = PveSpawner.newGame("scav", UNITS, OPTIONS)
	end)

	it("sets the rules params the interface reads before the first game frame", function()
		local params = game.rulesParams
		for _, name in ipairs({ "scavBossTime", "scavGracePeriod", "scavDifficulty", "ScavBossAngerGain_Base" }) do
			assert.is_number(params[name], name)
			assert.is_true(params[name] > 0, name)
		end
		for _, name in ipairs({
			"BossFightStarted",
			"scavBossAnger",
			"scavTechAnger",
			"ScavBossAngerGain_Aggression",
			"ScavBossAngerGain_Eco",
		}) do
			assert.equal(0, params[name], name)
		end
	end)

	it("places beacons during the grace period, and nothing else", function()
		game:runTo(GRACE_END)
		local beacons = game:unitsOf(PveSpawner.PVE_TEAM)
		assert.is_true(#beacons > 0)
		for _, unitID in ipairs(beacons) do
			assert.is_true(isBeacon(game.created[unitID]), game.created[unitID].name)
		end
	end)

	it("sends the first wave when the grace period is over", function()
		game:runTo(GRACE_END + 600)
		local scavengers, alive, ordered = 0, 0, 0
		for unitID, unit in ipairs(game.created) do
			if unit.team == PveSpawner.PVE_TEAM and not isBeacon(unit) then
				assert.is_true(unit.frame > GRACE_END)
				scavengers = scavengers + 1
				local living = game.units[unitID]
				if living and not living.isDead then
					alive = alive + 1
					ordered = ordered + (living.commands > 0 and 1 or 0)
				end
			end
		end
		assert.is_true(alive > 0)
		assert.is_true(ordered >= alive / 2)

		local announced = {}
		for _, event in ipairs(game.events) do
			local name, kind, count = unpack(event)
			assert.equal("ScavEvent", name)
			announced[kind] = announced[kind] or count or true
		end
		assert.is_true(announced.firstWave)
		assert.is_true(announced.wave > 0)
		assert.is_true(scavengers >= announced.wave)

		local params = game.rulesParams
		assert.equal(0, params.BossFightStarted)
		assert.is_true(params.scavTechAnger > 0)
		for _, name in ipairs({ "pveBossInfo", "scavBossHealth", "scavPlayerAggressionLevel" }) do
			assert.is_not_nil(params[name], name)
		end
	end)

	it("counts the beacons that are destroyed", function()
		game:runTo(GRACE_END)
		local beacons = game:unitsOf(PveSpawner.PVE_TEAM)
		game:destroyUnit(beacons[1], game.commanderID)
		assert.equal(1, game.rulesParams.scavKills)
		assert.equal(#beacons - 1, game.rulesParams.scav_hiveCount)
	end)

	it("loses the game when its boss is killed", function()
		local params = game.rulesParams
		while params.BossFightStarted == 0 and game.frame < BOSS_LIMIT do
			game:runTo(game.frame + 30)
		end
		assert.equal(1, params.BossFightStarted)
		assert.is_true(params.scavBossHealth > 0)
		assert.is_nil(game.deadTeams[PveSpawner.PVE_TEAM])

		for _, unitID in ipairs(game:unitsOf(PveSpawner.PVE_TEAM)) do
			game:destroyUnit(unitID, game.commanderID)
		end
		assert.equal(0, params.BossFightStarted)
		assert.is_true(game.deadTeams[PveSpawner.PVE_TEAM])
		game:runTo(game.frame + 30)
	end)
end)
