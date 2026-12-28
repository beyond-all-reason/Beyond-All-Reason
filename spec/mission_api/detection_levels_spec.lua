local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local TriggerBuilder = VFS.Include("spec/builders/trigger_builder.lua")
local ConditionContextBuilder = VFS.Include("spec/builders/condition_context_builder.lua")
local MissionSpecEnv = require("mission_api.spec_helper")

local env = MissionSpecEnv.new()

-- detection_levels reads the shared SeismicContacts module at load, so it is stubbed first.
local seismicContacts = {}
local seismicContactsModule = {
	IsContact = function(unitID, allyTeamID)
		return seismicContacts[allyTeamID] ~= nil and seismicContacts[allyTeamID][unitID] == true
	end,
}
MissionApiBuilder.new():WithModule("SeismicContacts", seismicContactsModule):Install()

-- LosMask bits, as the engine reports them through Spring.GetUnitLosState(_, _, true).
local INLOS, INRADAR, PREVLOS, CONTRADAR = 1, 2, 4, 8

-- LEVEL in the module: 2^level, over 0:unseen / 1:seismic / 2:radar / 3:typed / 4:vision.
local UNSEEN, SEISMIC, RADAR, IDENTIFIED, VISION = 1, 2, 4, 8, 16

describe("mission_api.detection_levels", function()
	---@type table
	local DetectionLevels
	---@type table<integer, integer>
	local losStatusByAllyTeam

	before_each(function()
		losStatusByAllyTeam = {}
		seismicContacts = {}
		env.Spring.GetUnitLosState = function(_unitID, allyTeamID, _raw)
			return losStatusByAllyTeam[allyTeamID] or 0
		end
		-- Two playing allyTeams and Gaia, which mission_api's spec_helper also assumes.
		env.Spring.GetAllyTeamList = function()
			return { 0, 1, 2 }
		end
		env.Spring.GetGaiaTeamID = function()
			return 2
		end
		env.Spring.GetTeamAllyTeamID = function(teamID)
			return teamID
		end
		-- Tests drive LOS per allyTeam directly, so units are owned by Gaia, which never
		-- senses. Tests about the owner's own vision override this.
		env.Spring.GetUnitAllyTeam = function(_unitID)
			return 2
		end
		-- The module resolves the allyTeam layout at load, so each test reloads it after
		-- the stubs above are in place. The reload also leaves the latch table empty.
		DetectionLevels = MissionSpecEnv.include(env, "luarules/mission_api/detection_levels.lua")
	end)

	describe("detection levels derive from losStatus", function()
		it("reads no bits as unseen", function()
			assert.are.equal(UNSEEN, DetectionLevels.LevelBitOf(100, 0))
		end)

		it("reads INLOS as vision", function()
			losStatusByAllyTeam[0] = INLOS
			assert.are.equal(VISION, DetectionLevels.LevelBitOf(100, 0))
		end)

		it("reads INRADAR alone as unidentified radar", function()
			losStatusByAllyTeam[0] = INRADAR
			assert.are.equal(RADAR, DetectionLevels.LevelBitOf(100, 0))
		end)

		-- Currently unused but should not be wrong, in any case:
		it("reads INRADAR with both memory bits as identified radar", function()
			losStatusByAllyTeam[0] = INRADAR + PREVLOS + CONTRADAR
			assert.are.equal(IDENTIFIED, DetectionLevels.LevelBitOf(100, 0))
		end)

		-- The engine's unit isTyped tests want both bits, not either one.
		it("reads INRADAR with only one memory bit as unidentified", function()
			losStatusByAllyTeam[0] = INRADAR + PREVLOS
			assert.are.equal(RADAR, DetectionLevels.LevelBitOf(100, 0))
		end)

		it("prefers vision over any radar bits held at once", function()
			losStatusByAllyTeam[0] = INLOS + INRADAR + PREVLOS + CONTRADAR
			assert.are.equal(VISION, DetectionLevels.LevelBitOf(100, 0))
		end)
	end)

	describe("seismic detection as the lowest level", function()
		it("reads a contact as seismic EVEN when the engine reports nothing", function()
			seismicContacts[0] = { [100] = true }
			assert.are.equal(SEISMIC, DetectionLevels.LevelBitOf(100, 0))
		end)

		it("is outranked by radar for the same allyTeam", function()
			seismicContacts[0] = { [100] = true }
			losStatusByAllyTeam[0] = INRADAR
			assert.are.equal(RADAR, DetectionLevels.LevelBitOf(100, 0))
		end)
	end)

	describe("without a sensorAllianceName", function()
		-- allyTeams are 0:reference, 1:enemy, 2:gaia
		it("ignores Gaia, which sees plenty and means nothing by it", function()
			losStatusByAllyTeam[2] = INLOS
			assert.are.equal(UNSEEN, DetectionLevels.LevelBitOf(100, nil))
		end)

		it("still reports Gaia when asked for it by name", function()
			losStatusByAllyTeam[2] = INLOS
			assert.are.equal(VISION, DetectionLevels.LevelBitOf(100, 2))
		end)

		it("takes the highest level held by any allyTeam", function()
			losStatusByAllyTeam[0] = INRADAR
			losStatusByAllyTeam[1] = INLOS
			assert.are.equal(VISION, DetectionLevels.LevelBitOf(100, nil))
		end)
	end)

	describe("sensor masks", function()
		it("compiles a single sensor to its own levels", function()
			assert.are.equal(VISION, DetectionLevels.CompileLevelMask({ vision = true }))
			assert.are.equal(SEISMIC, DetectionLevels.CompileLevelMask({ seismic = true }))
		end)

		it("compiles radar to both of its levels", function()
			assert.are.equal(RADAR + IDENTIFIED, DetectionLevels.CompileLevelMask({ radar = true }))
		end)

		-- omitting an enumSet parameter permits every value.
		it("compiles an omitted sensorTypes to any detection at all", function()
			assert.are.equal(SEISMIC + RADAR + IDENTIFIED + VISION, DetectionLevels.CompileLevelMask(nil)) -- TODO: IDENTIFIED sneaks in though it cannot be specified?
		end)

		it("never admits the unseen level", function()
			local mask = DetectionLevels.CompileLevelMask(nil)
			assert.are.equal(0, env.math.bit_and(mask, UNSEEN))
		end)
	end)

	-- The latch is only reachable through the handler, which is the path the triggers take.
	describe("the latch", function()
		local FIRES_ON_DETECTED, FIRES_ON_UNDETECTED = true, false

		---@type table
		local context
		local condition

		before_each(function()
			-- Fresh per test: the compiled level mask caches onto the condition it belongs to.
			condition = TriggerBuilder.new():BuildCondition()
			context = ConditionContextBuilder.new():Build()
			env.Spring.GetUnitDefID = function()
				return 1
			end
		end)

		local function sweep(handler, changedAllyTeamsByUnit)
			DetectionLevels.Update(changedAllyTeamsByUnit, function(_, ...)
				handler(condition, context, ...)
			end)
		end

		local function matchesAnything()
			return true
		end

		it("reports a rise once, however many updates repeat it", function()
			local onDetected = DetectionLevels.NewDetectionUpdate(FIRES_ON_DETECTED, matchesAnything)
			losStatusByAllyTeam[0] = INLOS
			sweep(onDetected, { [100] = { [0] = true } })
			sweep(onDetected, { [100] = { [0] = true } })
			sweep(onDetected, { [100] = { [0] = true } })
			assert.are.equal(1, context.timesFired())
		end)

		it("reports a fall once, and rearms for the next rise", function()
			local onUndetected = DetectionLevels.NewDetectionUpdate(FIRES_ON_UNDETECTED, matchesAnything)
			losStatusByAllyTeam[0] = INLOS
			sweep(onUndetected, { [100] = { [0] = true } }) -- rises, which this trigger does not report
			assert.are.equal(0, context.timesFired())

			losStatusByAllyTeam[0] = nil
			sweep(onUndetected, { [100] = { [0] = true } })
			sweep(onUndetected, { [100] = { [0] = true } })
			assert.are.equal(1, context.timesFired())

			losStatusByAllyTeam[0] = INLOS
			sweep(onUndetected, { [100] = { [0] = true } }) -- rearmed: rises again, still unreported
			losStatusByAllyTeam[0] = nil
			sweep(onUndetected, { [100] = { [0] = true } })
			assert.are.equal(2, context.timesFired())
		end)

		it("names the first allyTeam whose change made the unit rise or fall", function()
			local UNIT_ID, OWNER, GAIA = 100, 0, 2
			env.Spring.GetAllyTeamList = function()
				return { OWNER, 1, GAIA, 3, 4 }
			end
			env.Spring.GetUnitAllyTeam = function()
				return OWNER
			end
			DetectionLevels = MissionSpecEnv.include(env, "luarules/mission_api/detection_levels.lua")

			local function assertAllyTeam(expected, reportsRise, sensorTypes, statusesBefore, statusesAfter)
				local reported
				context.ActivateTriggerForUnit = function(_, _, allyTeamID)
					reported = allyTeamID
				end
				condition = TriggerBuilder.new():WithParameters({ sensorTypes = sensorTypes }):BuildCondition()
				local onDetectionUpdate = DetectionLevels.NewDetectionUpdate(reportsRise, matchesAnything)
				local previousStatuses = {}
				for _, statuses in ipairs({ statusesBefore, statusesAfter }) do
					local changedAllyTeams = { [OWNER] = true }
					for _, allyTeamID in ipairs({ 1, 3, 4 }) do
						changedAllyTeams[allyTeamID] = statuses[allyTeamID] ~= previousStatuses[allyTeamID] or nil
					end
					losStatusByAllyTeam, previousStatuses, reported = table.copy(statuses), statuses, nil
					losStatusByAllyTeam[OWNER] = INLOS
					sweep(onDetectionUpdate, { [UNIT_ID] = changedAllyTeams })
				end
				assert.are.equal(expected, reported)
				DetectionLevels.RemoveUnitLevels(UNIT_ID)
			end

			local radar, vision = { radar = true }, { vision = true }
			assertAllyTeam(3, FIRES_ON_DETECTED, nil, {}, { [3] = INLOS, [4] = INLOS })
			assertAllyTeam(4, FIRES_ON_DETECTED, vision, {}, { [3] = INRADAR, [4] = INLOS })
			assertAllyTeam(4, FIRES_ON_DETECTED, radar, { [4] = INLOS }, { [3] = INRADAR, [4] = INRADAR })
			assertAllyTeam(4, FIRES_ON_UNDETECTED, vision, { [4] = INLOS }, { [3] = INRADAR })
			assertAllyTeam(3, FIRES_ON_UNDETECTED, vision, { [3] = INLOS, [4] = INRADAR }, { [3] = INRADAR })
		end)

		it("removes a dead unit's levels, since a new unit can have the same ID", function()
			local onDetected = DetectionLevels.NewDetectionUpdate(FIRES_ON_DETECTED, matchesAnything)
			local reported
			context.ActivateTriggerForUnit = function(_, _, allyTeamID)
				reported = allyTeamID
			end
			condition = TriggerBuilder.new():WithParameters({ sensorTypes = { vision = true } }):BuildCondition()
			losStatusByAllyTeam[1] = INLOS
			sweep(onDetected, { [100] = { [1] = true } })
			sweep(onDetected, { [101] = { [1] = true } })
			sweep(onDetected, { [100] = { [1] = true } })
			DetectionLevels.Clear(condition, 100)
			DetectionLevels.RemoveUnitLevels(100)

			losStatusByAllyTeam[0] = INRADAR
			sweep(onDetected, { [100] = { [0] = true, [1] = true } })
			assert.are.equal(1, reported)
		end)

		it("does not report a fall for a unit that never rose", function()
			local onUndetected = DetectionLevels.NewDetectionUpdate(FIRES_ON_UNDETECTED, matchesAnything)
			sweep(onUndetected, { [100] = { [0] = true } })
			sweep(onUndetected, { [100] = { [0] = true } })
			assert.are.equal(0, context.timesFired())
		end)

		it("holds each unit's edges apart", function()
			local onDetected = DetectionLevels.NewDetectionUpdate(FIRES_ON_DETECTED, matchesAnything)
			losStatusByAllyTeam[0] = INLOS
			sweep(onDetected, { [100] = { [0] = true }, [101] = { [0] = true } })
			assert.are.equal(2, context.timesFired())
		end)

		it("does not report a unit its own filters reject", function()
			local onDetected = DetectionLevels.NewDetectionUpdate(FIRES_ON_DETECTED, function()
				return false
			end)
			losStatusByAllyTeam[0] = INLOS
			sweep(onDetected, { [100] = { [0] = true } })
			assert.are.equal(0, context.timesFired())
		end)

		it("forgets a unit without reporting, since death is not a loss of detection", function()
			local onUndetected = DetectionLevels.NewDetectionUpdate(FIRES_ON_UNDETECTED, matchesAnything)
			losStatusByAllyTeam[0] = INLOS
			sweep(onUndetected, { [100] = { [0] = true } })
			DetectionLevels.Clear(condition, 100) -- called in UnitDestroyed
			losStatusByAllyTeam[0] = nil
			sweep(onUndetected, { [100] = { [0] = true } })
			assert.are.equal(0, context.timesFired())
		end)
	end)

	-- Every condition of both types runs over the same dirty units, so a sweep resolves each
	-- unit's level once and hands the same answer to all of them.
	describe("the sweep cache", function()
		local FIRES_ON_DETECTED, FIRES_ON_UNDETECTED = true, false

		---@type table
		local context
		local losStateReads

		before_each(function()
			context = ConditionContextBuilder.new():Build()
			env.Spring.GetUnitDefID = function()
				return 1
			end

			losStateReads = 0
			local getUnitLosState = env.Spring.GetUnitLosState
			env.Spring.GetUnitLosState = function(unitID, allyTeamID, raw)
				losStateReads = losStateReads + 1
				return getUnitLosState(unitID, allyTeamID, raw)
			end
		end)

		local function matchesAnything()
			return true
		end

		local function newCondition(parameters)
			return TriggerBuilder.new():WithParameters(parameters):BuildCondition()
		end

		-- The layout is two playing allyTeams, so an unseen unit costs one read of each.
		it("resolves each allyTeam once for the whole sweep", function()
			local onDetected = DetectionLevels.NewDetectionUpdate(FIRES_ON_DETECTED, matchesAnything)
			local onUndetected = DetectionLevels.NewDetectionUpdate(FIRES_ON_UNDETECTED, matchesAnything)

			DetectionLevels.Update({ [100] = { [0] = true } }, function(_, ...)
				onDetected(newCondition(), context, ...)
				onUndetected(newCondition(), context, ...)
			end)

			assert.are.equal(2, losStateReads)
		end)

		it("resolves again in the sweep that follows", function()
			local onDetected = DetectionLevels.NewDetectionUpdate(FIRES_ON_DETECTED, matchesAnything)

			for _ = 1, 2 do
				DetectionLevels.Update({ [100] = { [0] = true } }, function(_, ...)
					onDetected(newCondition(), context, ...)
				end)
			end

			assert.are.equal(4, losStateReads)
		end)

		-- Resolving per allyTeam, rather than per condition, is what shares these two.
		it("shares a named sensorAllianceName with the conditions that name none", function()
			local onDetected = DetectionLevels.NewDetectionUpdate(FIRES_ON_DETECTED, matchesAnything)

			DetectionLevels.Update({ [100] = { [0] = true } }, function(_, ...)
				onDetected(newCondition({ sensorAllianceName = 0 }), context, ...)
				onDetected(newCondition(), context, ...)
			end)

			assert.are.equal(2, losStateReads)
		end)

		it("stops looking once a level cannot be outranked", function()
			local onUndetected = DetectionLevels.NewDetectionUpdate(FIRES_ON_UNDETECTED, matchesAnything)
			losStatusByAllyTeam[0] = INLOS

			DetectionLevels.Update({ [100] = { [0] = true } }, function(_, ...)
				onUndetected(newCondition(), context, ...)
			end)

			assert.are.equal(1, losStateReads)
		end)
	end)
end)
