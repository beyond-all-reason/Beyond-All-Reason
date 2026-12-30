if Spring.GetModOptions().teamcolors_anonymous_mode ~= "disabled" then
	return
end

local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Hats",
		desc = "Handles cosmetic-only hat behaviour",
		author = "Beherith",
		date = "2020",
		license = "GNU GPL, v2 or later",
		layer = 1000,
		enabled = true,
	}
end

local DEBUG = false

function gadget:GameID(gameID)
	-- make sure gameID is a string because i'm not actually sure
	cachedGameID = tostring(gameID)
	-- Initialise this madness
	local FakeRandomSeed = ""
	-- because yes
	for i = 1, 1000 do
		-- Check if the next character in the game ID is a number
		if tonumber(string.sub(cachedGameID, i, i)) then
			-- Make sure the number we are creating doesn't grow beyond the 32bit integrer limits
			if
				(not tonumber(FakeRandomSeed))
				or i <= 8
				or (i > 8 and tonumber(FakeRandomSeed .. tonumber(string.sub(cachedGameID, i, i))) < 10)
			then
				-- Add the next character that is for sure a number
				FakeRandomSeed = FakeRandomSeed .. tonumber(string.sub(cachedGameID, i, i))
			else
				-- Oh so we're about to break the 32 bit integrer, let's end it here
				break
			end
		end
	end
	-- Turn this abomination string into an actual number
	FakeRandomSeed = tonumber(FakeRandomSeed)
	-- A loaded save has a new gameID; preserve its restored synced RNG state.
	if Spring.GetGameFrame() <= 0 then
		math.randomseed(FakeRandomSeed)
	end
end

---@type table<integer,string[]>
local PlayerCosmeticList = {
	[439] = { -- Goopy
		"FightNightHat", -- Fight Night 1v1 and Master's League winner
		"ArmadaNationWarsUSLeftShoulder", -- Nation Wars 2026 1st Place
		"CortexNationWarsUSLeftShoulder", -- Nation Wars 2026 1st Place
	},
	[641] = { -- ZLO
		"LegionChampionHat", -- Legion Fight Night winner
	},
	[915] = { -- PRO_rANDY
		"SilverMedalNecklace", -- Last Season Top2 Finisher
	},
	[975] = { -- StarDoM
		"FightNightHat", -- Fight Night 1v1 and Master's League winner
	},
	[1332] = { -- Flash
		"SilverMedalNecklace", -- Last Season Top2 Finisher
	},
	[1830] = { -- TM_Zow
		"ArmadaNationWarsUSLeftShoulder", -- Nation Wars 2026 1st Place
		"CortexNationWarsUSLeftShoulder", -- Nation Wars 2026 1st Place
	},
	[2377] = { -- Therxyy
		"FightNightHat", -- Fight Night 1v1 and Master's League winner
	},
	[3778] = { -- PRO_che
		"ArmadaNationWarsGERLeftShoulder", -- Nation Wars 2026 3rd Place
		"CortexNationWarsGERLeftShoulder", -- Nation Wars 2026 3rd Place
	},
	[8069] = { -- BRRRRRRRRRRRRRRRRRRR
		"ArmadaNationWarsEECLeftShoulder", -- Nation Wars 2026 2nd Place
		"CortexNationWarsEECLeftShoulder", -- Nation Wars 2026 2nd Place
	},
	[9133] = { -- TM_DDDDDDDD
		"VikingHat", -- Omega Series 5 Winner
	},
	[42178] = { -- [pretor]
		"LegionChampionHat", -- Legion Fight Night winner
	},
	[49494] = { -- TM_Spodie99
		"VikingHat", -- Omega Series 5 Winner
	},
	[50820] = { -- Emre
		"GoldMedalNecklace", -- Last Season Top1 Finisher
	},
	[52043] = { -- scag
		"ArmadaNationWarsEECLeftShoulder", -- Nation Wars 2026 2nd Place
		"CortexNationWarsEECLeftShoulder", -- Nation Wars 2026 2nd Place
	},
	[53682] = { -- PROt_Fiddler112
		"BronzeMedalNecklace", -- Last Season Top3 Finisher
	},
	[59340] = { -- TM_MightySheep, TM_Austin
		"VikingHat", -- Omega Series 5 Winner
		"ArmadaNationWarsUSLeftShoulder", -- Nation Wars 2026 1st Place
		"CortexNationWarsUSLeftShoulder", -- Nation Wars 2026 1st Place
	},
	[64215] = { -- PRO_RevanXFL
		"ArmadaNationWarsGERLeftShoulder", -- Nation Wars 2026 3rd Place
		"CortexNationWarsGERLeftShoulder", -- Nation Wars 2026 3rd Place
	},
	[70311] = { -- PRO_BTCV
		"FightNightHat", -- Fight Night 1v1 and Master's League winner
		"BronzeMedalNecklace", -- Last Season Top3 Finisher
	},
	[82263] = { -- TM_autopilot
		"VikingHat", -- Omega Series 5 Winner
		"FightNightHat", -- Fight Night 1v1 and Master's League winner
		"KingCrownHat",
		"BronzeMedalNecklace", -- Last Season Top3 Finisher
	},
	[82811] = { -- TM_SlickLikeVik
		"VikingHat", -- Omega Series 5 Winner
		"ArmadaNationWarsEECLeftShoulder", -- Nation Wars 2026 2nd Place
		"CortexNationWarsEECLeftShoulder", -- Nation Wars 2026 2nd Place
	},
	[88808] = { -- Shadowisper
		"PirateHat", -- "give it to shadow he deserves it"
	},
	[116414] = { -- [APM]random_variable
		"ArmadaNationWarsGERLeftShoulder", -- Nation Wars 2026 3rd Place
		"CortexNationWarsGERLeftShoulder", -- Nation Wars 2026 3rd Place
	},
	[119539] = { -- [Stud]Lovish, BM_LegionAbuse[Stud]
		"LegionChampionHat", -- Legion Fight Night winner
		"ArmadaNationWarsUSLeftShoulder", -- Nation Wars 2026 1st Place
		"CortexNationWarsUSLeftShoulder", -- Nation Wars 2026 1st Place
	},
	[134481] = { -- [APM]Blxssom
		"ArmadaNationWarsGERLeftShoulder", -- Nation Wars 2026 3rd Place
		"CortexNationWarsGERLeftShoulder", -- Nation Wars 2026 3rd Place
	},
	[139738] = { -- [DmE]FlyingDuck
		"FightNightHat", -- Fight Night 1v1 and Master's League winner
	},
	[139750] = { -- TM_Sashkorin
		"VikingHat", -- Omega Series 5 Winner
		"ArmadaNationWarsEECLeftShoulder", -- Nation Wars 2026 2nd Place
		"CortexNationWarsEECLeftShoulder", -- Nation Wars 2026 2nd Place
	},
	[142011] = { -- [BAC]OutlawElite
		"BronzeMedalNecklace", -- Last Season Top3 Finisher
	},
	[144092] = { -- [DmE]Wraxell
		"LegionChampionHat", -- Legion Fight Night winner
	},
	[151863] = { -- Blodir
		"GoldMedalNecklace", -- Last Season Top1 Finisher
	},
	[168232] = { -- Leohvm
		"ArmadaNationWarsGERLeftShoulder", -- Nation Wars 2026 3rd Place
		"CortexNationWarsGERLeftShoulder", -- Nation Wars 2026 3rd Place
	},
	[252507] = { -- BM_akumar6
		"ArmadaNationWarsUSLeftShoulder", -- Nation Wars 2026 1st Place
		"CortexNationWarsUSLeftShoulder", -- Nation Wars 2026 1st Place
	},
	[266170] = { -- HuK
		"ArmadaNationWarsUSLeftShoulder", -- Nation Wars 2026 1st Place
		"CortexNationWarsUSLeftShoulder", -- Nation Wars 2026 1st Place
	},
	[390411] = { -- vixatry
		"ArmadaNationWarsEECLeftShoulder", -- Nation Wars 2026 2nd Place
		"CortexNationWarsEECLeftShoulder", -- Nation Wars 2026 2nd Place
	},
	[401928] = { -- RAM_Noctis
		"ArmadaNationWarsGERLeftShoulder", -- Nation Wars 2026 3rd Place
		"CortexNationWarsGERLeftShoulder", -- Nation Wars 2026 3rd Place
	},
	[495517] = { -- OKS[MADO]
		"ArmadaNationWarsEECLeftShoulder", -- Nation Wars 2026 2nd Place
		"CortexNationWarsEECLeftShoulder", -- Nation Wars 2026 2nd Place
	},

	[9999999999] = { -- Debug
		"HalloweenPumpkinHat",
		"HalloweenWitchHat",
		"HalloweenWitchBroom",
		"HalloweenFredMask",
		"HalloweenLegMask",
		"XmasSantaHat",
		"XmasReindeerHat",
		"XmasSantaBag",
		"FightNightHat",
		"LegionChampionHat",
		"VikingHat",
		"KingCrownHat",
		"ArmadaNationWarsGERLeftShoulder",
		"ArmadaNationWarsEECLeftShoulder",
		"ArmadaNationWarsUSLeftShoulder",
		"CortexNationWarsGERLeftShoulder",
		"CortexNationWarsEECLeftShoulder",
		"CortexNationWarsUSLeftShoulder",
		"BronzeMedalNecklace",
		"SilverMedalNecklace",
		"GoldMedalNecklace",
	},
}

local HalloweenCosmeticList = {
	"HalloweenPumpkinHat",
	"HalloweenWitchHat",
	"HalloweenWitchBroom",
	"HalloweenFredMask",
	"HalloweenLegMask",
}

local XmasCosmeticList = {
	"XmasSantaHat",
	"XmasReindeerHat",
	"XmasSantaBag",
}

-- Cosmetic Defs

---A single cosmetic that can be attached to a commander.
---@class CosmeticDefinition
---@field slot "hat"|"rightshoulder"|"leftshoulder"|"necklace"|"belt" Attaches to the `<slot>cosmeticpoint` piece.
---@field implementation "unit"|"baked" `unit` attaches a separate unit, `baked` uses model parts baked into the model.
---@field faction {arm: boolean, cor: boolean, leg: boolean} Factions the cosmetic is offered to.
---@field conflictsWith string[] Names of cosmetics that cannot be worn alongside this one.
---@field unitDefID UnitDefID? Unit to attach; set only for the `unit` implementation.
---@field scriptCall string? LUS function that reveals the baked parts; set only for the `baked` implementation.

---@type table<string, CosmeticDefinition>
local CosmeticDefinitions = {

	------------------------------------------
	-- Hats
	------------------------------------------

	HalloweenPumpkinHat = {
		name = "HalloweenPumpkinHat",
		slot = "hat",
		implementation = "unit",
		unitDefID = UnitDefNames.cor_hat_halloween_pumpkin and UnitDefNames.cor_hat_halloween_pumpkin.id,
		faction = { arm = true, cor = true, leg = true },
		conflictsWith = { "HalloweenWitchBroom" },
	},

	HalloweenWitchHat = {
		name = "HalloweenWitchHat",
		slot = "hat",
		implementation = "unit",
		unitDefID = UnitDefNames.arm_hat_halloween_witch and UnitDefNames.arm_hat_halloween_witch.id,
		faction = { arm = true, cor = true, leg = true },
		conflictsWith = {},
	},

	HalloweenFredMask = {
		name = "HalloweenFredMask",
		slot = "hat",
		implementation = "unit",
		unitDefID = UnitDefNames.cor_hat_halloween_mask and UnitDefNames.cor_hat_halloween_mask.id,
		faction = { arm = true, cor = true, leg = true },
		conflictsWith = { "HalloweenWitchBroom" },
	},

	HalloweenLegMask = {
		name = "HalloweenLegMask",
		slot = "hat",
		implementation = "unit",
		unitDefID = UnitDefNames.leg_hat_halloween_mask and UnitDefNames.leg_hat_halloween_mask.id,
		faction = { arm = true, cor = false, leg = true },
		conflictsWith = { "HalloweenWitchBroom" },
	},

	XmasSantaHat = {
		name = "XmasSantaHat",
		slot = "hat",
		implementation = "unit",
		unitDefID = UnitDefNames.arm_hat_xmas_santa and UnitDefNames.arm_hat_xmas_santa.id,
		faction = { arm = true, cor = true, leg = true },
		conflictsWith = {},
	},

	XmasReindeerHat = {
		name = "XmasReindeerHat",
		slot = "hat",
		implementation = "unit",
		unitDefID = UnitDefNames.cor_hat_xmas_reindeer and UnitDefNames.cor_hat_xmas_reindeer.id,
		faction = { arm = true, cor = true, leg = true },
		conflictsWith = { "XmasSantaBag" },
	},

	FightNightHat = {
		name = "FightNightHat",
		slot = "hat",
		implementation = "unit",
		unitDefID = UnitDefNames.cor_hat_fightnight and UnitDefNames.cor_hat_fightnight.id,
		faction = { arm = true, cor = true, leg = true },
		conflictsWith = {},
	},

	LegionChampionHat = {
		name = "LegionChampionHat",
		slot = "hat",
		implementation = "unit",
		unitDefID = UnitDefNames.cor_hat_legfn and UnitDefNames.cor_hat_legfn.id,
		faction = { arm = true, cor = true, leg = true },
		conflictsWith = {},
	},

	VikingHat = {
		name = "VikingHat",
		slot = "hat",
		implementation = "unit",
		unitDefID = UnitDefNames.cor_hat_viking and UnitDefNames.cor_hat_viking.id,
		faction = { arm = true, cor = true, leg = true },
		conflictsWith = {},
	},

	PirateHat = {
		name = "PirateHat",
		slot = "hat",
		implementation = "unit",
		unitDefID = UnitDefNames.cor_hat_pirate and UnitDefNames.cor_hat_pirate.id,
		faction = { arm = true, cor = true, leg = true },
		conflictsWith = {},
	},

	GnomeHat = {
		name = "GnomeHat",
		slot = "hat",
		implementation = "unit",
		unitDefID = UnitDefNames.cor_hat_gnome and UnitDefNames.cor_hat_gnome.id,
		faction = { arm = true, cor = true, leg = true },
		conflictsWith = {},
	},

	KingCrownHat = {
		name = "KingCrownHat",
		slot = "hat",
		implementation = "baked",
		scriptCall = "ShowCrown",
		faction = { arm = true, cor = true, leg = false }, -- we don't have this for Legion :/
		conflictsWith = {},
	},

	------------------------------------------
	-- Right Shoulder
	------------------------------------------

	------------------------------------------
	-- Left Shoulder
	------------------------------------------

	ArmadaNationWarsGERLeftShoulder = {
		name = "ArmadaNationWarsGERLeftShoulder",
		slot = "leftshoulder",
		implementation = "unit",
		unitDefID = UnitDefNames.arm_leftshoulder_nationwars_ger and UnitDefNames.arm_leftshoulder_nationwars_ger.id,
		faction = { arm = true, cor = false, leg = false },
		conflictsWith = {},
	},

	ArmadaNationWarsEECLeftShoulder = {
		name = "ArmadaNationWarsEECLeftShoulder",
		slot = "leftshoulder",
		implementation = "unit",
		unitDefID = UnitDefNames.arm_leftshoulder_nationwars_eec and UnitDefNames.arm_leftshoulder_nationwars_eec.id,
		faction = { arm = true, cor = false, leg = false },
		conflictsWith = {},
	},

	ArmadaNationWarsUSLeftShoulder = {
		name = "ArmadaNationWarsUSLeftShoulder",
		slot = "leftshoulder",
		implementation = "unit",
		unitDefID = UnitDefNames.arm_leftshoulder_nationwars_us and UnitDefNames.arm_leftshoulder_nationwars_us.id,
		faction = { arm = true, cor = false, leg = false },
		conflictsWith = {},
	},

	CortexNationWarsGERLeftShoulder = {
		name = "CortexNationWarsGERLeftShoulder",
		slot = "leftshoulder",
		implementation = "unit",
		unitDefID = UnitDefNames.cor_leftshoulder_nationwars_ger and UnitDefNames.cor_leftshoulder_nationwars_ger.id,
		faction = { arm = false, cor = true, leg = false },
		conflictsWith = {},
	},

	CortexNationWarsEECLeftShoulder = {
		name = "CortexNationWarsEECLeftShoulder",
		slot = "leftshoulder",
		implementation = "unit",
		unitDefID = UnitDefNames.cor_leftshoulder_nationwars_eec and UnitDefNames.cor_leftshoulder_nationwars_eec.id,
		faction = { arm = false, cor = true, leg = false },
		conflictsWith = {},
	},

	CortexNationWarsUSLeftShoulder = {
		name = "CortexNationWarsUSLeftShoulder",
		slot = "leftshoulder",
		implementation = "unit",
		unitDefID = UnitDefNames.cor_leftshoulder_nationwars_us and UnitDefNames.cor_leftshoulder_nationwars_us.id,
		faction = { arm = false, cor = true, leg = false },
		conflictsWith = {},
	},

	------------------------------------------
	-- Necklaces
	------------------------------------------

	HalloweenWitchBroom = {
		name = "HalloweenWitchBroom",
		slot = "necklace",
		implementation = "unit",
		unitDefID = UnitDefNames.arm_necklace_halloween_broom and UnitDefNames.arm_necklace_halloween_broom.id,
		faction = { arm = true, cor = true, leg = true },
		conflictsWith = { "HalloweenPumpkinHat", "HalloweenFredMask", "HalloweenLegMask" },
	},

	XmasSantaBag = {
		name = "XmasSantaBag",
		slot = "necklace",
		implementation = "unit",
		unitDefID = UnitDefNames.arm_necklace_xmas_santabag and UnitDefNames.arm_necklace_xmas_santabag.id,
		faction = { arm = true, cor = false, leg = false },
		conflictsWith = { "XmasReindeerHat" },
	},

	BronzeMedalNecklace = {
		name = "BronzeMedalNecklace",
		slot = "necklace",
		implementation = "baked",
		scriptCall = "ShowMedalBronze",
		faction = { arm = true, cor = true, leg = false }, -- we don't have this for Legion :/
		conflictsWith = {},
	},

	SilverMedalNecklace = {
		name = "SilverMedalNecklace",
		slot = "necklace",
		implementation = "baked",
		scriptCall = "ShowMedalSilver",
		faction = { arm = true, cor = true, leg = false }, -- we don't have this for Legion :/
		conflictsWith = {},
	},

	GoldMedalNecklace = {
		name = "GoldMedalNecklace",
		slot = "necklace",
		implementation = "baked",
		scriptCall = "ShowMedalGold",
		faction = { arm = true, cor = true, leg = false }, -- we don't have this for Legion :/
		conflictsWith = {},
	},

	------------------------------------------
	-- Belts
	------------------------------------------
}

---@type table<UnitDefID, string>
local CosmeticUnitDefIDToPiece = {}
for _, def in pairs(CosmeticDefinitions) do
	if def.implementation == "unit" then
		CosmeticUnitDefIDToPiece[def.unitDefID] = def.slot .. "cosmeticpoint"
	end
end

-- We need to keep track of all hats unitdefs, and watch what happens to them
-- hats, can be equipped by capturing them -- or by being given one?
--    if a commando captures a hat, it is destroyed
--    if a hat is already present on a commander, then it is destroyed
-- if the wearer dies, detach the hat
-- decoys?
--  if decoys can't wear hats, then it becomes obvious
--  so decoys will be able to wear hats
-- giving:
-- wearer loses hat if given comm with hat
-- hats should not prevent game end! as they aren't real units
-- attachunit somehow does not pass the direction, and passes the position of the piece attached to it about 1 frame late
-- consider manually repositioning hats then? could start to get expensive
-- You can't pick up allied hats
-- Hats should not prevent game ending if they are the only unit left.
-- e.g. dying comms should give hats to gaia

-- Notes:
-- hat wearing units must have unitdef holdsteady = true to give the piece orientations
-- hats have nonzero mass and can stop commanders from being able to use T1 transports (see 5c4b8a3)
-- hat pos is 1 frame off :/

if not gadgetHandler:IsSyncedCode() then
	return
end

local unitsWearingHats = {} -- key unitID of wearer, value unitID of hat

local Hats = {} -- key of unitID of hat, value of wearer unitID

local spGetUnitHealth = Spring.GetUnitHealth
local spSetUnitArmored = Spring.SetUnitArmored
local spGetPlayerList = Spring.GetPlayerList
local spGetPlayerInfo = Spring.GetPlayerInfo
local spGetTeamUnits = Spring.GetTeamUnits
local spGetUnitDefID = Spring.GetUnitDefID
local spGetUnitPosition = Spring.GetUnitPosition
local spCreateUnit = Spring.CreateUnit
local SendToUnsynced = SendToUnsynced
local spGetUnitRulesParam = Spring.GetUnitRulesParam
local function spGetUnitScriptEnv(unitID)
	local unitScript = Spring.UnitScript
	if unitScript and unitScript.GetScriptEnv then
		return unitScript.GetScriptEnv(unitID)
	end
	return nil
end
local spCallAsUnit = Spring.UnitScript.CallAsUnit
local spGetCOBScriptID = Spring.GetCOBScriptID
local spCallCOBScript = Spring.CallCOBScript
local spGetGaiaTeamID = Spring.GetGaiaTeamID
local stringSub = string.sub

local unitDefCanWearHats = {}
local unitDefHat = {}
for udid, ud in pairs(UnitDefs) do
	if ud.customParams.canwearcosmetics and not ud.customParams.isscavenger then
		unitDefCanWearHats[udid] = true
	end
	if ud.customParams.subfolder and ud.customParams.subfolder == "other/hats" then
		unitDefHat[udid] = true
	end
end

--local function MatchPlayer(awardees, name, accountID)
--	if awardees[name] or (accountID and awardees[accountID]) then
--		return true
--	end
--	return false
--end

local spawnWarpInFrame = Game.spawnWarpInFrame
local spawnAwardsProcessed = false

local function UpdateGameFrameCallIn()
	if spawnAwardsProcessed and next(unitsWearingHats) == nil then
		gadgetHandler:RemoveCallIn("GameFrame")
	else
		gadgetHandler:UpdateCallIn("GameFrame")
	end
end

local function CreateAndGiveHat(hatDefID, unitPosX, unitPosY, unitPosZ, teamID)
	local createdHatID = spCreateUnit(hatDefID, unitPosX, unitPosY, unitPosZ, 0, teamID)
	if createdHatID then
		gadget:UnitGiven(createdHatID, hatDefID, teamID)
	end
end

function gadget:GameFrame(gf)
	if gf == spawnWarpInFrame and not spawnAwardsProcessed then
		for _, playerID in ipairs(spGetPlayerList() or {}) do
			local accountID = nil
			local playerName, _, spec, teamID, _, _, _, _, _, _, accountInfo = spGetPlayerInfo(playerID)
			if accountInfo and accountInfo.accountid then
				accountID = tonumber(accountInfo.accountid)
			end

			if DEBUG then
				accountID = 9999999999
			end
			local teamUnits = spGetTeamUnits(teamID)
			if not spec and teamUnits and teamUnits[1] then
				-- Process Player
				local playerCosmeticOptions =
					{ hat = {}, rightshoulder = {}, leftshoulder = {}, necklace = {}, belt = {} }
				local playerFaction = stringSub(UnitDefs[spGetUnitDefID(teamUnits[1])].name, 1, 3)
				local createdCosmetics = {}

				-- Collect all possible cosmetics for this player
				if PlayerCosmeticList[accountID] then
					for i = 1, #PlayerCosmeticList[accountID] do
						local cosmetic = PlayerCosmeticList[accountID][i]
						if CosmeticDefinitions[cosmetic] and CosmeticDefinitions[cosmetic].faction[playerFaction] then
							playerCosmeticOptions[CosmeticDefinitions[cosmetic].slot][#playerCosmeticOptions[CosmeticDefinitions[cosmetic].slot] + 1] =
								CosmeticDefinitions[cosmetic]
						end
					end
				end

				if BAR.Utilities.Gametype.GetCurrentHolidays().halloween then
					for i = 1, #HalloweenCosmeticList do
						local cosmetic = HalloweenCosmeticList[i]
						if CosmeticDefinitions[cosmetic] and CosmeticDefinitions[cosmetic].faction[playerFaction] then
							playerCosmeticOptions[CosmeticDefinitions[cosmetic].slot][#playerCosmeticOptions[CosmeticDefinitions[cosmetic].slot] + 1] =
								CosmeticDefinitions[cosmetic]
						end
					end
				end

				if BAR.Utilities.Gametype.GetCurrentHolidays().xmas then
					for i = 1, #XmasCosmeticList do
						local cosmetic = XmasCosmeticList[i]
						if CosmeticDefinitions[cosmetic] and CosmeticDefinitions[cosmetic].faction[playerFaction] then
							playerCosmeticOptions[CosmeticDefinitions[cosmetic].slot][#playerCosmeticOptions[CosmeticDefinitions[cosmetic].slot] + 1] =
								CosmeticDefinitions[cosmetic]
						end
					end
				end

				-- Randomly pick the cosmetics from available options
				local slots = { "hat", "rightshoulder", "leftshoulder", "necklace", "belt" }
				table.shuffle(slots)
				for _, slot in ipairs(slots) do
					local list = playerCosmeticOptions[slot]
					if #list > 0 then
						local candidates = {}
						for c = 1, #list do
							local cosmetic = list[c]
							local blocked = false
							for k = 1, #cosmetic.conflictsWith do
								if createdCosmetics[cosmetic.conflictsWith[k]] then
									blocked = true
									break
								end
							end
							if not blocked then
								candidates[#candidates + 1] = cosmetic
							end
						end

						if #candidates > 0 then
							local cosmetic = candidates[math.random(1, #candidates)]

							if cosmetic.implementation == "unit" then
								local units = spGetTeamUnits(teamID) or {}
								for k = 1, #units do
									if not unitDefHat[spGetUnitDefID(units[k])] then
										local unitPosX, unitPosY, unitPosZ = spGetUnitPosition(units[k])
										CreateAndGiveHat(cosmetic.unitDefID, unitPosX, unitPosY, unitPosZ, teamID)
										createdCosmetics[cosmetic.name] = true
									end
								end
							elseif cosmetic.implementation == "baked" then
								local units = spGetTeamUnits(teamID) or {}
								for k = 1, #units do
									local unitID = units[k]
									local unitDefID = spGetUnitDefID(unitID)
									if not unitDefHat[unitDefID] then
										if stringSub(UnitDefs[unitDefID].name, 1, 3) == "arm" then
											local scriptEnv = spGetUnitScriptEnv(unitID)
											if scriptEnv then
												if scriptEnv[cosmetic.scriptCall] then
													spCallAsUnit(unitID, scriptEnv[cosmetic.scriptCall], true)
												end
											end
										else
											if spGetCOBScriptID(unitID, cosmetic.scriptCall) then
												spCallCOBScript(unitID, cosmetic.scriptCall, 0)
												createdCosmetics[cosmetic.name] = true
											end
										end
									end
								end
							end
						end
					end
				end
			end
		end
		spawnAwardsProcessed = true
		UpdateGameFrameCallIn()
	end

	-- periodically update hat health	(damage gets applied instantly at gadget:UnitDamaged anyway)
	if gf % 61 == 1 and next(unitsWearingHats) ~= nil then
		for unitID, _ in pairs(unitsWearingHats) do
			for _, hatID in pairs(unitsWearingHats[unitID]) do
				local health, maxHealth = spGetUnitHealth(unitID)
				local hatHealth, hatMaxHealth = spGetUnitHealth(hatID)
				if health and maxHealth and hatMaxHealth then
					Spring.SetUnitHealth(hatID, (health / maxHealth) * hatMaxHealth)
				else
					unitsWearingHats[unitID] = nil
				end
			end
		end
		UpdateGameFrameCallIn()
	end
end

--Spring.GetUnitPiecePosDir

--( number unitID, number pieceNum ) -> nil | number posX, number posY, number posZ,
-- number dirX, number dirZ, number dirY

--Returns piece position and direction in world space. The direction (dirX, dirY, dirZ) is not necessarily normalized. The position is defined as the position of the first vertex of the piece and it defines direction as the direction in which the line --from the first vertex to the second vertex points. -> e.g. hats need two null vertices

function gadget:UnitCreated(unitID, unitDefID, unitTeam, builderID)
	-- for unitID reuse, just in case
	if unitDefHat[unitDefID] then
		if DEBUG then
			Spring.Echo("hat created", unitID, unitDefID, unitTeam, builderID)
		end
		Hats[unitID] = -1
		Spring.SetUnitNeutral(unitID, true)
		spSetUnitArmored(unitID, true, 0)
		Spring.SetUnitBlocking(unitID, false, false, false, false) -- non blocking while dying
		Spring.SetUnitNoMinimap(unitID, true)
	end

	if unitDefCanWearHats[unitDefID] then
		unitsWearingHats[unitID] = {}
	end
end

function gadget:UnitDestroyed(unitID, unitDefID, teamID, attackerID, attackerDefID, attackerTeamID)
	if Hats[unitID] ~= nil then
		if DEBUG then
			Spring.Echo("A hat was destroyed", unitID, unitDefID, teamID, attackerID, attackerDefID, attackerTeamID)
		end
		Hats[unitID] = nil
	end
	if unitsWearingHats[unitID] ~= nil then
		for _, hatID in pairs(unitsWearingHats[unitID]) do
			if DEBUG then
				Spring.Echo(
					"A hat wearing unit was destroyed, freeing hat",
					unitID,
					unitDefID,
					teamID,
					attackerID,
					attackerDefID,
					attackerTeamID
				)
			end
			if spGetUnitRulesParam(unitID, "remove_decorations") == 1 then
				Spring.DestroyUnit(hatID)
			else
				Spring.UnitDetachFromAir(hatID)
				Spring.UnitDetach(hatID)
				Hats[hatID] = -1
				Spring.SetUnitNoSelect(hatID, false)
				SendToUnsynced("setUnitNoGroup", hatID, false)
				Spring.TransferUnit(hatID, spGetGaiaTeamID()) -- ( number unitID,  number newTeamID [, boolean given = true ] ) -> nil if given=false, the unit is captured
				local px, py, pz = Spring.GetUnitPosition(unitID)
				if px and pz then
					Spring.SetUnitPosition(hatID, px + 32, pz + 32)
				end
			end
		end
		UpdateGameFrameCallIn()
		unitsWearingHats[unitID] = nil
	end
end

function gadget:UnitGiven(unitID, unitDefID, unitTeam)
	if unitsWearingHats[unitID] then
		for _, hatID in pairs(unitsWearingHats[unitID]) do
			if DEBUG then
				Spring.Echo("A hat wearing unit was given, destroying hat", unitID, unitDefID, unitTeam, hatID)
			end
			Spring.DestroyUnit(hatID)
		end
		unitsWearingHats[unitID] = nil
	end
	if Hats[unitID] then
		local hatID = unitID
		if unitTeam == spGetGaiaTeamID() then
			if DEBUG then
				Spring.Echo("A hat was given back to gaia", hatID, unitDefID, unitTeam, spGetGaiaTeamID())
			end
			return
		end

		if DEBUG then
			Spring.Echo("A hat was given, finding a wearer", hatID, unitDefID, unitTeam)
		end
		-- find nearest commander and attach hat onto him?
		local hx, hy, hz = Spring.GetUnitPosition(hatID)
		if hx then
			for ct, nearunitID in pairs(Spring.GetUnitsInCylinder(hx, hz, 200, unitTeam)) do
				local neardefID = Spring.GetUnitDefID(nearunitID)
				if unitDefCanWearHats[neardefID] then
					if DEBUG then
						Spring.Echo("Found a wearer", nearunitID, hatID, unitDefID, unitTeam)
					end

					local pieceMap = Spring.GetUnitPieceMap(nearunitID)
					local hatPoint = nil
					for pieceName, pieceNum in pairs(pieceMap) do
						if
							CosmeticUnitDefIDToPiece[unitDefID]
							and pieceName:find(CosmeticUnitDefIDToPiece[unitDefID], nil, true)
						then
							hatPoint = pieceNum
							break
						end
					end

					if DEBUG then
						Spring.Echo("Found a point", nearunitID, hatPoint)
					end

					--Spring.MoveCtrl.Enable(unitID)
					if hatPoint then
						Spring.UnitAttach(nearunitID, hatID, hatPoint, true)
					end
					Spring.SetUnitNoDraw(hatID, false)
					Spring.SetUnitNoSelect(hatID, true)
					SendToUnsynced("setUnitNoGroup", hatID, true)
					--Spring.MoveCtrl.Disable(unitID)
					--Spring.SetUnitLoadingTransport(unitID, nearunitID)

					unitsWearingHats[nearunitID][hatID] = hatID
					Hats[hatID] = nearunitID
					UpdateGameFrameCallIn()
					return
				end
			end
		end
		if DEBUG then
			Spring.Echo("Hat was given, but found no one to put it onto, destroying", hatID)
		end
		Spring.DestroyUnit(hatID)
	end
end

-- also damage the hat
function gadget:UnitDamaged(unitID, unitDefID, unitTeam, damage, paralyzer)
	if unitsWearingHats[unitID] then
		local health, maxHealth = spGetUnitHealth(unitID)
		for _, hatID in pairs(unitsWearingHats[unitID]) do
			local hatHealth, hatMaxHealth = spGetUnitHealth(hatID)
			if hatHealth and health and maxHealth and hatMaxHealth then
				Spring.SetUnitHealth(hatID, (health / maxHealth) * hatMaxHealth)
			end
		end
	end
end

-- also cloak hat
function gadget:UnitCloaked(unitID, unitDefID, unitTeam)
	if unitsWearingHats[unitID] then
		if DEBUG then
			Spring.Echo(unitsWearingHats[unitID])
		end
		for _, hatID in pairs(unitsWearingHats[unitID]) do
			if DEBUG then
				Spring.Echo(hatID)
			end
			Spring.SetUnitCloak(hatID, 1)
		end
	end
end

function gadget:UnitDecloaked(unitID, unitDefID, unitTeam)
	if unitsWearingHats[unitID] then
		for _, hatID in pairs(unitsWearingHats[unitID]) do
			if DEBUG then
				Spring.Echo(hatID)
			end
			Spring.SetUnitCloak(hatID, 0)
		end
	end
end
