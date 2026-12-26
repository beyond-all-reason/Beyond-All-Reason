-- raptors.lua -----------------------------------------------------------------
-- What only raptors do: they drop eggs that players can reclaim, and nobody can give them units.

local SetListUtilities = require("common/SetList")
local WorkQueue = require("luarules/gadgets/include/work_queue")

---@class RaptorConfig : PveConfig
---@field useEggs boolean
---@field raptorEggs table<string, string> unit name -> egg color; a random color for the others

---@class RaptorEgg what a unit drops
---@field name string feature name without its color
---@field color string|nil random when nil
---@field chance number
---@field metal integer also its energy

---@param pve PveContext
return function(pve)
	local mode = pve.mode
	mode.refuseTransfers = true

	local config = pve.config --[[@as RaptorConfig]]
	if not config.useEggs then
		return
	end

	local GetUnitDefID = Spring.GetUnitDefID
	local GetUnitPosition = Spring.GetUnitPosition
	local GetUnitTeam = Spring.GetUnitTeam
	local CreateFeature = Spring.CreateFeature
	local SetFeatureMoveCtrl = Spring.SetFeatureMoveCtrl
	local SetFeatureVelocity = Spring.SetFeatureVelocity
	local SetFeatureResources = Spring.SetFeatureResources
	local SetFeatureHealth = Spring.SetFeatureHealth
	local GetFeatureHealth = Spring.GetFeatureHealth
	local GetFeatureDefID = Spring.GetFeatureDefID

	local mRandom = math.random
	local mathCeil = math.ceil

	local EGGS_PER_FRAME = 4
	local MAX_EGG_DELAY = 60 -- frames
	-- A small egg has 2000 health: it lasts three minutes on average
	local DECAY_PERIOD = 108 -- frames
	local DECAY_DAMAGE = 80 -- of every second egg each period

	local raptorEggColors =
		{ "pink", "white", "red", "blue", "darkgreen", "purple", "green", "yellow", "darkred", "acidgreen" }

	local pveTeamID, pveAllyTeamID = pve.pveTeamID, pve.pveAllyTeamID
	local eggQueue = WorkQueue.newQueue("pveEggQueue", EGGS_PER_FRAME, MAX_EGG_DELAY)
	local eggSweep = WorkQueue.newSweep("pveEggSweep", DECAY_PERIOD)
	local aliveEggs = SetListUtilities.NewSetList()
	mode.queues = { eggQueue }

	local eggOfDef = {} ---@type table<UnitDefID, RaptorEgg>
	for unitDefID, def in ipairs(UnitDefs) do
		local metal = mathCeil(def.metalCost)
		local size, chance = "s", 0.33
		if metal > 7500 then
			size, chance = "l", 1
			metal = mathCeil(metal * 0.33)
		elseif metal > 1500 then
			size, chance = "m", 0.66
			metal = mathCeil(metal * 0.66)
		end
		local color = config.raptorEggs[def.name]
		eggOfDef[unitDefID] = {
			name = "raptor_egg_" .. size .. "_",
			color = color ~= "" and color or nil,
			chance = chance,
			metal = metal,
		}
	end

	local function dropEgg(unitID, unitDefID)
		local egg = eggOfDef[unitDefID]
		if mRandom() <= egg.chance then
			local x, y, z = GetUnitPosition(unitID)
			WorkQueue.push(eggQueue, { egg = egg, x = x, y = y, z = z })
		end
	end
	mode.onUnitDestroyed = dropEgg

	-- onUnitDestroyed ends with the game. Those that die with the team or after it leave their egg too.
	function mode.forgetUnit(unitID)
		if pve.gameOver and GetUnitTeam(unitID) == pveTeamID then
			dropEgg(unitID, GetUnitDefID(unitID))
		end
	end

	local function spawnRandomEgg(drop)
		local egg = drop.egg
		local metal = egg.metal
		local color = egg.color or raptorEggColors[mRandom(1, #raptorEggColors)]
		local heading = mRandom(-32768, 32767)
		local eggID = CreateFeature(egg.name .. color, drop.x, drop.y + 20, drop.z, heading, pveTeamID)
		if eggID then
			SetFeatureMoveCtrl(eggID, false, 1, 1, 1, 1, 1, 1, 1, 1, 1)
			SetFeatureVelocity(eggID, mRandom(-30, 30) * 0.01, mRandom(150, 350) * 0.01, mRandom(-30, 30) * 0.01)
			SetFeatureResources(eggID, metal, metal, metal * 10, 1, metal, metal)
		end
	end

	local function decayRandomEgg(eggID)
		if mRandom(1, 2) == 1 then
			local health = GetFeatureHealth(eggID) --[[@as number]]
			SetFeatureHealth(eggID, health - DECAY_DAMAGE, true)
		end
	end

	function mode.GameFrame()
		WorkQueue.drain(eggQueue, spawnRandomEgg) -- also after the end, for the last queen and all that die with her
		if not pve.gameOver then
			WorkQueue.sweep(eggSweep, aliveEggs.list, decayRandomEgg)
		end
	end

	local function onFeatureCreated(featureID, allyTeamID)
		if allyTeamID == pveAllyTeamID then
			local featureDef = FeatureDefs[GetFeatureDefID(featureID)] --[[@as { name: string }]]
			if featureDef.name:find("raptor_egg", 1, true) then
				aliveEggs:Add(featureID)
			end
		end
	end
	mode.onFeatureCreated = onFeatureCreated

	function mode.onFeatureDestroyed(featureID)
		aliveEggs:Remove(featureID)
	end

	function mode.rebuild()
		for _, featureID in ipairs(Spring.GetAllFeatures()) do
			onFeatureCreated(featureID, Spring.GetFeatureAllyTeam(featureID))
		end
	end
end
