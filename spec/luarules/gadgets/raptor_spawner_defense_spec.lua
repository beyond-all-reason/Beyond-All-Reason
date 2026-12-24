local PveSpawner = VFS.Include("spec/support/pve_spawner.lua")

local UNITS = PveSpawner.realDefs()
local HIVE = "raptor_hive"
-- the shortest grace period and queen time a host can set; the grace period of this difficulty is four minutes
local OPTIONS = { raptor_difficulty = "epic", raptor_graceperiodmult = 0.1, raptor_queentimemult = 0.1 }
local GRACE_END = 24 * 30
local BOSS_LIMIT = 10 * 60 * 30

describe("raptor spawner", function()
	local game ---@type PveSpawnerGame

	before_each(function()
		game = PveSpawner.newGame("raptor", UNITS, OPTIONS)
	end)

	it("sets the rules params the interface reads before the first game frame", function()
		local params = game.rulesParams
		for _, name in ipairs({
			"raptorQueenTime",
			"raptorGracePeriod",
			"raptorDifficulty",
			"RaptorQueenAngerGain_Base",
		}) do
			assert.is_number(params[name], name)
			assert.is_true(params[name] > 0, name)
		end
		for _, name in ipairs({
			"BossFightStarted",
			"raptorQueenAnger",
			"raptorTechAnger",
			"RaptorQueenAngerGain_Aggression",
			"RaptorQueenAngerGain_Eco",
		}) do
			assert.equal(0, params[name], name)
		end
	end)

	it("places hives in its start box during the grace period, and nothing else", function()
		game:runTo(GRACE_END)
		local hives = game:unitsOf(PveSpawner.PVE_TEAM)
		assert.is_true(#hives > 0)
		local minX, minZ, maxX, maxZ = unpack(PveSpawner.PVE_BOX)
		for _, unitID in ipairs(hives) do
			local hive = game.created[unitID]
			assert.equal(HIVE, hive.name)
			assert.is_true(hive.x >= minX and hive.x <= maxX and hive.z >= minZ and hive.z <= maxZ)
		end
	end)

	it("sends the first wave when the grace period is over", function()
		game:runTo(GRACE_END + 600)
		local raptors, alive, ordered = 0, 0, 0
		for unitID, unit in ipairs(game.created) do
			if unit.team == PveSpawner.PVE_TEAM and unit.name ~= HIVE then
				assert.is_true(unit.frame > GRACE_END)
				raptors = raptors + 1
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
			assert.equal("RaptorEvent", name)
			announced[kind] = announced[kind] or count or true
		end
		assert.is_true(announced.firstWave)
		assert.is_true(announced.wave > 0)
		assert.is_true(raptors >= announced.wave)

		local params = game.rulesParams
		assert.equal(0, params.BossFightStarted)
		assert.is_true(params.raptorTechAnger > 0)
		for _, name in ipairs({ "pveBossInfo", "raptorQueenHealth", "raptorPlayerAggressionLevel" }) do
			assert.is_not_nil(params[name], name)
		end
	end)

	it("counts the hives that are destroyed", function()
		game:runTo(GRACE_END)
		local hives = game:unitsOf(PveSpawner.PVE_TEAM)
		game:destroyUnit(hives[1], game.commanderID)
		assert.equal(1, game.rulesParams.raptorKills)
		assert.equal(1, game.rulesParams.raptor_hiveKills)
		assert.equal(#hives - 1, game.rulesParams.raptor_hiveCount)
	end)

	it("loses the game when its queen is killed", function()
		local params = game.rulesParams
		while params.BossFightStarted == 0 and game.frame < BOSS_LIMIT do
			game:runTo(game.frame + 30)
		end
		assert.equal(1, params.BossFightStarted)
		assert.is_true(params.raptorQueenHealth > 0)
		assert.is_nil(game.deadTeams[PveSpawner.PVE_TEAM])

		for _, unitID in ipairs(game:unitsOf(PveSpawner.PVE_TEAM)) do
			game:destroyUnit(unitID, game.commanderID)
		end
		assert.equal(0, params.BossFightStarted)
		assert.is_true(game.deadTeams[PveSpawner.PVE_TEAM])
		game:runTo(game.frame + 30)
	end)
end)
