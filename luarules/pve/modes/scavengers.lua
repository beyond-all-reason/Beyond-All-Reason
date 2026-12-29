-- scavengers.lua --------------------------------------------------------------
-- What only scavengers do: they capture what stands in their scum, replace what joins them by its _scav version, and
-- send waves that go by how strong they are next to the players.

local SetListUtilities = require("common/SetList")
local WorkQueue = require("luarules/gadgets/include/work_queue")

---@alias ScavSwaps table<UnitDefID, UnitDefID|false|nil> what replaces a unit; false: it is only removed, nil: it stays

---@param pve PveContext
return function(pve)
	local GetUnitPosition = Spring.GetUnitPosition
	local GetUnitHealth = Spring.GetUnitHealth
	local GetUnitDefID = Spring.GetUnitDefID
	local GetUnitRulesParam = Spring.GetUnitRulesParam
	local SetUnitHealth = Spring.SetUnitHealth
	local SpawnCEG = Spring.SpawnCEG

	local mRandom = math.random
	local mathAbs = math.abs
	local mathCeil = math.ceil
	local mathClamp = math.clamp
	local mathMax = math.max
	local mathMin = math.min
	local mathSqrt = math.sqrt

	local CAPTURE_PERIOD = 28 -- frames in which each unit is looked at once
	local SWAPS_PER_FRAME = 3 -- captures and replacements
	local MAX_SWAP_DELAY = 27 -- frames

	local mode = pve.mode
	local pveTeamID = pve.pveTeamID

	--------------------------------------------------------------------------------
	-- Replacement by _scav units
	--------------------------------------------------------------------------------

	local function getSwap(def, override)
		if def.customParams.isscavenger or override == "null" then
			return nil
		end
		local swapDef = UnitDefNames[override or def.name .. "_scav"] ---@type UnitDef?
		if swapDef then
			return swapDef.id
		elseif override then
			return false -- "delete"
		end
	end

	local isScavenger = {}
	local swapWhenCreated = {} ---@type ScavSwaps
	local swapWhenCaptured = {} ---@type ScavSwaps
	local captureProgressBase = {}
	for unitDefID, def in ipairs(UnitDefs) do
		local customParams = def.customParams
		isScavenger[unitDefID] = customParams.isscavenger and true or nil
		swapWhenCreated[unitDefID] = getSwap(def, customParams.scav_swap_override_created)
		swapWhenCaptured[unitDefID] = getSwap(def, customParams.scav_swap_override_captured)
		captureProgressBase[unitDefID] = 0.016667 * (3 / mathCeil(mathSqrt(mathSqrt(def.health))))
	end

	-- When the turn of a unit comes: one of the PvE team is replaced, one of another team is captured.
	local swapQueue = WorkQueue.newQueue("pveSwapQueue", SWAPS_PER_FRAME, MAX_SWAP_DELAY)
	local waitingSwaps = {} ---@type table<UnitID, ScavSwaps?> units in swapQueue
	mode.queues = { swapQueue }

	local function requestSwap(unitID, swaps)
		if not waitingSwaps[unitID] then
			WorkQueue.push(swapQueue, unitID)
		end
		waitingSwaps[unitID] = swaps
	end

	function mode.forgetUnit(unitID)
		waitingSwaps[unitID] = nil
	end

	function mode.onUnitJoined(unitID, unitDefID, wasCaptured)
		if not wasCaptured then
			local _, maxHealth = GetUnitHealth(unitID)
			SetUnitHealth(unitID, maxHealth --[[@as number]])
		end
		if isScavenger[unitDefID] then
			GG.ScavengersSpawnEffectUnitID(unitID)
			return false
		end
		local swaps = wasCaptured and swapWhenCaptured or swapWhenCreated
		if swaps[unitDefID] == nil then
			return false
		end
		requestSwap(unitID, swaps)
		return true
	end

	function mode.rebuild()
		for _, unitID in ipairs(Spring.GetTeamUnits(pveTeamID) or {}) do
			local unitDefID = GetUnitDefID(unitID)
			-- Nothing tells how it joined. When one of the two lets it stay, it may be there for good.
			if swapWhenCreated[unitDefID] ~= nil and swapWhenCaptured[unitDefID] ~= nil then
				requestSwap(unitID, swapWhenCaptured)
			end
		end
	end

	--------------------------------------------------------------------------------
	-- Capture
	--------------------------------------------------------------------------------

	local captureCandidates = SetListUtilities.NewSetList() --[[@as SetList]]
	pve.captureCandidates = captureCandidates

	local function showCapture(unitID, captureLevel)
		SendToUnsynced("unitCaptureFrame", unitID, captureLevel)
		GG.ScavengersSpawnEffectUnitID(unitID)
		GG.addUnitToCaptureDecay(unitID)
	end

	-- Slow for units with much health, faster with tech anger, and much faster for damaged units.
	local function captureInScum(unitID)
		local x, y, z = GetUnitPosition(unitID)
		if not x or not GG.IsPosInRaptorScum(x, y, z) then
			return
		end
		local health, maxHealth, _, captureLevel = GetUnitHealth(unitID)
		---@cast health number
		---@cast maxHealth number
		---@cast captureLevel number
		local captureProgress = captureProgressBase[GetUnitDefID(unitID)] * mathMax(0.1, pve.techAnger / 100)
		if health < maxHealth then
			captureProgress = captureProgress / mathMax(0.000001, (health / maxHealth) ^ 3)
		end
		captureLevel = captureLevel + mathMin(0.05, captureProgress)
		if captureLevel >= 0.99 then
			requestSwap(unitID, swapWhenCaptured)
			return
		end
		SetUnitHealth(unitID, { capture = captureLevel })
		SpawnCEG("scaspawn-trail", x, y, z, 0, 0, 0)
		if mRandom() <= 0.1 then
			SpawnCEG("scavmist", x, y + 100, z, 0, 0, 0)
		end
		showCapture(unitID, captureLevel)
	end

	local function captureUnit(unitID)
		if not pve.takeUnit(unitID) then
			return -- it is found again
		end
		local x, y, z = GetUnitPosition(unitID)
		---@cast x number
		---@cast y number
		---@cast z number
		SpawnCEG("scavmist", x, y + 100, z, 0, 0, 0)
		SpawnCEG("scavradiation", x, y + 100, z, 0, 0, 0)
		if GG.SpawnEnvironmentalLightning then
			GG.SpawnEnvironmentalLightning("scavradiation", x, y + 100, z)
		else
			SpawnCEG("scavradiation-lightning", x, y + 100, z, 0, 0, 0)
		end
		local _, maxHealth = GetUnitHealth(unitID)
		SetUnitHealth(unitID, { capture = 0.95, health = maxHealth })
		showCapture(unitID, 0.95)
	end

	local function swapUnit(unitID)
		local swaps = waitingSwaps[unitID]
		if not swaps then
			return 0 -- dead or given away since then, and another unit can have its ID
		end
		waitingSwaps[unitID] = nil
		if not pve.isPveUnit(unitID) then
			captureUnit(unitID)
			return
		end
		local swapDefID = swaps[GetUnitDefID(unitID)]
		if swapDefID == nil then
			return 0 -- it waited for its capture and was given to the PvE team, where it can stay
		end
		pve.replaceUnit(unitID, swapDefID or nil)
		if pve.isPveUnit(unitID) then -- no free slot for the other one
			requestSwap(unitID, swaps)
		end
	end

	function mode.GameFrame(frame)
		if pve.gameOver then
			return
		end
		tracy.ZoneBeginN("pveCapture")
		local list = captureCandidates.list
		-- Not WorkQueue.sweep: neighbours in the list are often in one base, and would all be captured in the same frame.
		for i = frame % CAPTURE_PERIOD + 1, #list, CAPTURE_PERIOD do
			captureInScum(list[i])
		end
		tracy.ZoneEnd()
		WorkQueue.drain(swapQueue, swapUnit)
	end

	--------------------------------------------------------------------------------
	-- Difficulty, burrows, bosses
	--------------------------------------------------------------------------------

	-- The scale goes from the maximum to the minimum while the ratio of the powers goes from the lower to the upper one.
	local lowerScavPowerRatio = 1 / 6
	local upperScavPowerRatio = 1 / 2
	local minDynamicDifficulty = 0.85
	local maxDynamicDifficulty = 1.05

	local dynamicDifficultyClamped, peakScavPower
	local loggedDifficulty = 0 ---@type number
	Spring.SetLogSectionFilterLevel("Dynamic Difficulty", LOG.INFO)

	function mode.difficultyScale()
		peakScavPower = GG.PowerLib.TeamPeakPower(pveTeamID) or 0
		local totalPlayerTeamPower = GG.PowerLib.TotalPlayerTeamsPower() or 0
		if peakScavPower == 0 or totalPlayerTeamPower == 0 then
			return nil
		end
		local ratio = peakScavPower / totalPlayerTeamPower
		local dynamicDifficulty = (upperScavPowerRatio - ratio) / (upperScavPowerRatio - lowerScavPowerRatio)
		dynamicDifficultyClamped = minDynamicDifficulty
			+ mathClamp(dynamicDifficulty, 0, 1) * (maxDynamicDifficulty - minDynamicDifficulty)

		if mathAbs(dynamicDifficultyClamped - loggedDifficulty) >= 0.01 then
			loggedDifficulty = dynamicDifficultyClamped
			local message = "Scavengers dynamicDifficultyClamped:  " .. dynamicDifficultyClamped
			Spring.Log("Dynamic Difficulty", LOG.INFO, message)
		end
		return dynamicDifficultyClamped
	end

	function mode.onBurrowSpawned(burrowID, x, y, z)
		SpawnCEG("commander-spawn-alwaysvisible", x, y, z, 0, 0, 0)
		if GG.SpawnEnvironmentalLightning then
			GG.SpawnEnvironmentalLightning("commanderspawn", x, y, z)
		end
		Spring.PlaySoundFile("commanderspawn-mono", 0.15, x, y, z, 0, 0, 0, "sfx")
		GG.ComSpawnDefoliate(x, y, z)
	end

	-- A jump away from its meal costs the boss most of its hunger, and it gets no other order while it eats.
	function mode.isBusy(unitID)
		return GetUnitRulesParam(unitID, "scavboss_eating") == 1
			or (GetUnitRulesParam(unitID, "scavboss_feed_state") or 0) > 0
			or GetUnitRulesParam(unitID, "scavboss_venting") == 1
			or GetUnitRulesParam(unitID, "scavboss_burnout") == 1
	end
end
