----------------------------------------------------------------------------------
-- README
-- 1. Format all movedefs consistently, as below, including a list of unit names.
-- 2. Strongly prefer reference values, or reference values with offsets (+/-X).
-- 3. Use consistent moveDef names, as below:
--  > DEFNAME := [Special][Weight class][Mobility]Category[Footprint]
--  > Special := COMMANDER: Commanders | EPIC: T4+ | (RAPTOR|SCAV): Non-player faction
--  > Weight class := S: Small | M: Medium | H: Heavy
--  > Mobility := A: Amphibious | T: All-Terrain | U: Underwater | V: Upright
--  > Category :=  BOT: Bots | BOAT: Ships | HOVER: Hovers | TANK: Vehicles
--  > Footprint := 1–10: Footprint size

----------------------------------------------------------------------------------
-- REFERENCE VALUES

local SPEED_CLASS = Game.speedModClasses ---@type table<string, integer>

local CRUSH = {
	NONE = 0,
	TINY = 5,
	LIGHT = 10, -- default
	SMALL = 18,
	MEDIUM = 25,
	LARGE = 50,
	HEAVY = 250,
	HUGE = 1400,
	MASSIVE = 9999,
	MAXIMUM = 99999, -- arbitrary limit
}

local DEPTH = {
	NONE = 0,
	TICK = 5,
	MIN_SHALLOW = 8, -- default minimum for ships
	SUBMERGED = 15, -- minimum depth for subs and huge ships
	MAX_SHALLOW = 20, -- default maximum for land units
	AMPHIBIOUS = 5000,
	MAXIMUM = 9999, -- arbitrary limit
	DEFAULT = 1000000,
}

local SLOPE = {
	NONE = 0,
	SHORELINE = 7, -- natural shores are ~4 to ~22 degrees
	MINIMUM = 27,
	MODERATE = 33, -- just below angle of repose
	DIFFICULT = 54,
	EXTREME = 75,
	MAXIMUM = 90,
}

local SLOPE_MOD = {
	MINIMUM = 4,
	MODERATE = 18,
	SLOW = 25,
	VERY_SLOW = 36,
	GLACIAL = 42,
	MAXIMUM = 4000,
}

----------------------------------------------------------------------------------
-- MOVE DEFS

---See MoveDef::GetDepthMod
---@class DepthModParams
---@field minheight number? (default = `0`)
---@field maxscale number? [0.01, float::max) (default = `float::max`)
---@field constantcoeff number? (default = `1`)
---@field linearcoeff number? (default = `depthmod` or `0.1`)
---@field quadraticcoeff number? (default = `0`)

---@type DepthModParams
local depthModGeneric = {
	minheight = 4,
	linearcoeff = 0.03,
	maxValue = 0.7, -- TODO: Should be "maxscale" and should be > 1.
}

---@type DepthModParams
local depthModCommanders = {
	maxscale = 1.5,
	quadraticcoeff = (9.9 / 22090) / 2,
	linearcoeff = (0.1 / 470) / 2,
}

---@type DepthModParams
local depthModCrawlingBombs = {
	constantcoeff = 1.5,
	linearcoeff = 0,
}

---@class MoveDefData
---@field footprint integer equal to both `footprintx` and `footprintz`
---@field crushstrength integer mass equivalent for crushing and collisions, in `[0, 1e6)`
---@field maxslope number? slope in degrees, in `[0, 90]`
---@field slopemod number? slope modifier, unitless, in `[4, 4000]`
---@field minwaterdepth integer? in `[-1e6, 1e6]`
---@field maxwaterdepth integer? in `[0, 1e6]`
---@field submarine boolean?
---@field maxwaterslope integer? slope in degrees, in `[0, 90]`; does nothing
---@field badwaterslope integer? slope in degrees, in `[0, 90]`; does nothing
---@field depthmod number? shorthand for DepthModParams.linearcoeff
---@field depthmodparams DepthModParams? used by Tank and KBot only
---@field speedmodclass integer?

---@type table<string, MoveDefData>
local moveDatas = {
	--all arm and core commanders and their decoys
	COMMANDERBOT = {
		crushstrength = CRUSH.LARGE,
		depthmodparams = depthModCommanders,
		footprint = 3,
		maxslope = SLOPE.DIFFICULT,
		maxwaterdepth = DEPTH.AMPHIBIOUS,
		maxwaterslope = SLOPE.EXTREME,
	},

	--corroach corsktl armvader
	ABOTBOMB2 = {
		crushstrength = CRUSH.LARGE,
		footprint = 2,
		maxslope = SLOPE.DIFFICULT,
		maxwaterdepth = DEPTH.AMPHIBIOUS,
		maxwaterslope = SLOPE.EXTREME,
		depthmodparams = depthModCrawlingBombs,
	},

	--critter_crab cormando armaak corcrash armjeth coramph coraak
	ABOT3 = {
		crushstrength = CRUSH.LARGE,
		depthmod = 0,
		footprint = 3,
		maxslope = SLOPE.DIFFICULT,
		maxwaterdepth = DEPTH.AMPHIBIOUS,
		maxwaterslope = SLOPE.EXTREME,
	},

	-- corgarp armbeaver armmar corparrow armprow corseal corsala cormuskrat armcroc armpincer corintr legassistdrone_land corassistdrone armassistdrone legotter corphantom
	ATANK3 = {
		crushstrength = CRUSH.MEDIUM + 5,
		depthmod = 0,
		footprint = 3,
		maxslope = SLOPE.DIFFICULT,
		slopemod = SLOPE_MOD.MODERATE,
		maxwaterdepth = DEPTH.AMPHIBIOUS,
		maxwaterslope = SLOPE.MAXIMUM,
	},

	-- corcs armsjam corpt armdecade armtorps corshark critter_goldfish armcs correcl armrecl  corsupp  corsjam cormls armpt
	BOAT3 = {
		crushstrength = CRUSH.LIGHT - 1,
		footprint = 3,
		maxslope = SLOPE.SHORELINE,
		minwaterdepth = DEPTH.MIN_SHALLOW,
	},
	--armmls armroy armaas corrsub corroy armship coracsub armserp  corpship  corarch
	BOAT4 = {
		crushstrength = CRUSH.LIGHT - 1,
		footprint = 4,
		maxslope = SLOPE.SHORELINE,
		minwaterdepth = DEPTH.MIN_SHALLOW,
	},
	-- cruisers / missile ships / transport ships
	-- armtship cormship corcrus armmship cortship armcrus
	BOAT5 = {
		crushstrength = CRUSH.SMALL - 2,
		footprint = 5,
		maxslope = SLOPE.SHORELINE,
		minwaterdepth = DEPTH.MIN_SHALLOW,
	},
	-- armcarry armdronecarry armepoch corblackhy armbats corbats corcarry cordronecarry corsentinel armtrident coresuppt3
	BOAT9 = {
		crushstrength = CRUSH.HEAVY + 2,
		footprint = 9,
		maxslope = SLOPE.SHORELINE,
		minwaterdepth = DEPTH.MIN_SHALLOW,
	},

	--critter_goldfish coracsub armacsub armserp corrsub armsubk correcl corshark corsub
	UBOAT4 = {
		footprint = 4,
		maxslope = SLOPE.SHORELINE,
		minwaterdepth = DEPTH.SUBMERGED,
		crushstrength = CRUSH.TINY,
		submarine = true,
	},

	--corsh armah armch armsh
	HOVER2 = {
		badslope = SLOPE.MODERATE,
		badwaterslope = SLOPE.MAXIMUM,
		crushstrength = CRUSH.MEDIUM,
		footprint = 2,
		maxslope = SLOPE.MODERATE,
		slopemod = SLOPE_MOD.SLOW,
		maxwaterslope = SLOPE.MAXIMUM,
	},
	--OMG WE HAVE LOOT BOXES! BLAME DAMGAM NOW! damgam dm me with this message !
	-- corch cormh armmh corah corsnap armanac corhal lootboxsilver lootboxbronze legfloat
	HOVER3 = {
		badslope = SLOPE.MODERATE,
		badwaterslope = SLOPE.MAXIMUM,
		crushstrength = CRUSH.MEDIUM,
		footprint = 3,
		maxslope = SLOPE.MODERATE,
		slopemod = SLOPE_MOD.SLOW,
		maxwaterslope = SLOPE.MAXIMUM,
	},
	-- armlun corsok armthover corthovr lootboxgold lootboxplatinum
	HHOVER4 = {
		badslope = SLOPE.MODERATE,
		badwaterslope = SLOPE.MAXIMUM,
		crushstrength = CRUSH.HEAVY + 2,
		footprint = 4,
		maxslope = SLOPE.MODERATE,
		slopemod = SLOPE_MOD.MODERATE,
		maxwaterslope = SLOPE.MAXIMUM,
	},
	-- armamph
	AHOVER2 = {
		badslope = SLOPE.DIFFICULT,
		badwaterslope = SLOPE.MAXIMUM,
		crushstrength = CRUSH.MEDIUM,
		footprint = 2,
		maxslope = SLOPE.DIFFICULT,
		slopemod = SLOPE_MOD.MODERATE,
		maxwaterslope = SLOPE.MAXIMUM,
	},

	-- leganavybattleship
	HOVER7 = {
		badslope = 36,
		badwaterslope = 255,
		crushstrength = 252,
		footprint = 7,
		maxslope = 36,
		slopemod = 18,
		maxwaterslope = 255,
	},

	-- cormlv armmflash corgator legmrv  leghades leghelops armfav corfav armconsul armlatnk cortorch legmrrv
	TANK2 = {
		crushstrength = CRUSH.SMALL,
		footprint = 2,
		maxslope = SLOPE.MINIMUM,
		slopemod = SLOPE_MOD.MODERATE,
		maxwaterdepth = DEPTH.MAX_SHALLOW,
		depthmodparams = depthModGeneric,
	},
	-- armjam corraid armjanus armsam armstump corwolv legcv corsent coreter corcv  cormist legrail legacv armacv armgremlin armmlv
	--armcv armart coracv corlevlr leggat legbar armseer armmart armyork corforge cormabm legvcarry corvrad cormart
	TANK3 = {
		crushstrength = CRUSH.MEDIUM + 5,
		footprint = 3,
		maxslope = SLOPE.MINIMUM,
		slopemod = SLOPE_MOD.MODERATE,
		maxwaterdepth = DEPTH.MAX_SHALLOW,
		depthmodparams = depthModGeneric,
	},

	--corprinter corvac corvacct correap corftiger armbull legsco corvoc armmerl
	MTANK3 = {
		crushstrength = CRUSH.HEAVY,
		footprint = 3,
		maxslope = SLOPE.MINIMUM,
		slopemod = SLOPE_MOD.SLOW,
		maxwaterdepth = DEPTH.MAX_SHALLOW,
		depthmodparams = depthModGeneric,
	},
	-- corgol leginf corban cortrem armmanni armmerl legkeres legmed corsiegebreaker
	HTANK4 = {
		crushstrength = CRUSH.HEAVY + 2,
		footprint = 4,
		maxslope = SLOPE.MINIMUM,
		slopemod = SLOPE_MOD.VERY_SLOW,
		maxwaterdepth = DEPTH.MAX_SHALLOW,
		depthmodparams = depthModGeneric,
	},
	-- armthor
	HTANK7 = {
		crushstrength = CRUSH.HUGE,
		footprint = 7,
		maxslope = SLOPE.MODERATE,
		slopemod = SLOPE_MOD.GLACIAL,
		maxwaterdepth = DEPTH.MAX_SHALLOW,
		depthmodparams = depthModGeneric,
	},

	--armflea critter_ant dice critter_penguinbro critter_penguin critter_duck xmasballs chip
	-- make a suggestion thread critterh
	SBOT2 = {
		crushstrength = CRUSH.TINY,
		footprint = 2,
		maxslope = SLOPE.DIFFICULT,
		maxwaterdepth = DEPTH.TICK,
		depthmodparams = depthModGeneric,
	},
	--cornecro leggob legkark armpw armfark armrectr corak corfast corspy leglob armspy
	BOT2 = {
		crushstrength = CRUSH.SMALL - 3,
		footprint = 2,
		maxslope = SLOPE.DIFFICULT,
		maxwaterdepth = DEPTH.MAX_SHALLOW,
		depthmodparams = depthModGeneric,
	},
	--  armfido leggstr corhrk armmav armfast armzeus
	BOT3 = {
		crushstrength = CRUSH.MEDIUM,
		footprint = 3,
		maxslope = SLOPE.DIFFICULT,
		maxwaterdepth = DEPTH.MAX_SHALLOW,
		depthmodparams = depthModGeneric,
	},

	-- armraz legpede corcat leginc armfboy corsumo legmech cordemon
	HBOT4 = {
		crushstrength = CRUSH.HEAVY + 2,
		footprint = 4,
		maxslope = SLOPE.DIFFICULT,
		maxwaterdepth = DEPTH.MAX_SHALLOW,
		depthmodparams = depthModGeneric,
	},
	-- corshiva armmar legjav
	HABOT5 = {
		crushstrength = CRUSH.HEAVY + 2,
		depthmod = 0,
		footprint = 5,
		maxslope = SLOPE.DIFFICULT,
		maxwaterdepth = DEPTH.AMPHIBIOUS,
		maxwaterslope = SLOPE.MAXIMUM,
	},
	-- armvang corkarg corthermite
	HTBOT6 = {
		crushstrength = CRUSH.HEAVY + 2,
		footprint = 6,
		maxslope = SLOPE.MAXIMUM,
		maxwaterdepth = DEPTH.MAX_SHALLOW,
		depthmodparams = depthModGeneric,
	},
	-- corkorg armbanth legeheatraymech
	VBOT6 = {
		crushstrength = CRUSH.HUGE,
		depthmod = 0,
		footprint = 6,
		maxslope = SLOPE.DIFFICULT,
		maxwaterdepth = DEPTH.AMPHIBIOUS,
		maxwaterslope = SLOPE.DIFFICULT,
	},
	-- corjugg
	HBOT7 = {
		crushstrength = CRUSH.HUGE,
		footprint = 7,
		maxslope = SLOPE.DIFFICULT,
		maxwaterdepth = DEPTH.MAX_SHALLOW,
		depthmodparams = depthModGeneric,
	},
	-- legsrail armscab armsptk cortermite armspid pbr_cube  dbg_sphere_fullmetal _dbgsphere leginfestor
	TBOT3 = {
		crushstrength = CRUSH.SMALL - 3,
		footprint = 3,
		maxwaterdepth = DEPTH.MAX_SHALLOW,
		depthmodparams = depthModGeneric,
	},

	--Raptor Movedefs
	--raptor_queen_easy raptor_queen_normal raptor_queen_hard vc_raptorq raptor_queen_veryhard raptor_queen_epic raptor_matriarch_fire raptor_matriarch_acid raptor_matriarch_basic raptor_matriarch_healer
	--raptor_matriarch_spectre raptor_matriarch_electric
	RAPTORQUEENHOVER = {
		badslope = SLOPE.MODERATE,
		badwaterslope = SLOPE.MAXIMUM,
		crushstrength = CRUSH.MAXIMUM,
		footprint = 4,
		maxslope = SLOPE.MAXIMUM,
		maxwaterslope = SLOPE.MAXIMUM,
		speedmodclass = SPEED_CLASS.Hover,
		overrideunitwaterline = false,
	},
	-- raptor_land_swarmer_heal_t1_v1 raptor_land_swarmer_basic_t4_v2 raptor_land_swarmer_spectre_t4_v1 raptor_land_swarmer_basic_t4_v1 raptor_land_swarmer_emp_t2_v1 raptor_land_swarmer_basic_t1_v1 raptor_land_kamikaze_emp_t2_v1 raptor_land_spiker_basic_t4_v1
	--raptor_land_kamikaze_emp_t4_v1 raptor_land_spiker_basic_t2_v1 raptor_land_swarmer_basic_t3_v2 raptor_land_swarmer_basic_t3_v1 raptor_land_swarmer_basic_t3_v3 raptor_land_swarmer_basic_t2_v4 raptor_land_swarmer_basic_t2_v3 raptor_land_swarmer_basic_t2_v2 raptor_land_swarmer_basic_t2_v1 raptor_land_swarmer_brood_t3_v1 raptor_land_swarmer_brood_t4_v1
	--raptor_land_swarmer_brood_t2_v1 raptor_land_kamikaze_basic_t2_v1 raptor_land_kamikaze_basic_t4_v1  raptor_land_swarmer_fire_t4_v1 raptor_land_swarmer_acids_t2_v1 raptor_land_swarmer_spectre_t3_v1 raptor_land_swarmer_fire_t2_v1 raptorh5 raptor_land_spiker_spectre_t4_v1
	-- raptorh1b
	RAPTORSMALLHOVER = {
		badslope = SLOPE.MODERATE,
		badwaterslope = SLOPE.MAXIMUM,
		crushstrength = CRUSH.MEDIUM,
		footprint = 2,
		maxslope = SLOPE.DIFFICULT,
		slopemod = SLOPE_MOD.MODERATE,
		maxwaterslope = SLOPE.MAXIMUM,
		speedmodclass = SPEED_CLASS.Hover,
		overrideunitwaterline = false,
	},
	-- raptor_land_assault_emp_t2_v1 raptoracidassualt raptor_land_assault_basic_t2_v1 raptor_land_assault_basic_t2_v3 raptor_land_swarmer_basic_t2_v2 raptor_land_assault_spectre_t2_v1
	RAPTORBIGHOVER = {
		badslope = SLOPE.MODERATE,
		badwaterslope = SLOPE.MAXIMUM,
		crushstrength = CRUSH.HEAVY,
		footprint = 3,
		maxslope = SLOPE.DIFFICULT,
		slopemod = SLOPE_MOD.MODERATE,
		maxwaterslope = SLOPE.MAXIMUM,
		speedmodclass = SPEED_CLASS.Hover,
		overrideunitwaterline = false,
	},
	-- raptor_land_assault_spectre_t4_v1 raptora2 raptor_land_assault_basic_t4_v2
	RAPTORBIG2HOVER = {
		badslope = SLOPE.MODERATE,
		badwaterslope = SLOPE.MAXIMUM,
		crushstrength = CRUSH.HUGE + 100,
		footprint = 4,
		maxslope = SLOPE.DIFFICULT,
		slopemod = SLOPE_MOD.MODERATE,
		maxwaterslope = SLOPE.MAXIMUM,
		speedmodclass = SPEED_CLASS.Hover,
		overrideunitwaterline = false,
	},
	-- raptor_allterrain_swarmer_basic_t2_v1 raptor_allterrain_swarmer_basic_t4_v1 raptor_allterrain_swarmer_basic_t3_v1 raptor_allterrain_swarmer_acid_t2_v1 raptor_allterrain_swarmer_fire_t2_v1 raptor_6legged_I raptoreletricalallterrain
	RAPTORALLTERRAINHOVER = {
		crushstrength = CRUSH.LARGE,
		footprint = 2,
		maxslope = SLOPE.MAXIMUM,
		maxwaterdepth = DEPTH.AMPHIBIOUS,
		maxwaterslope = SLOPE.EXTREME,
		speedmodclass = SPEED_CLASS.Hover,
		overrideunitwaterline = false,
	},
	-- raptor_allterrain_arty_basic_t2_v1 raptor_allterrain_arty_acid_t2_v1 raptor_allterrain_arty_acid_t4_v1 raptor_allterrain_arty_emp_t2_v1 raptor_allterrain_arty_emp_t4_v1 raptor_allterrain_arty_brood_t2_v1 raptoracidalllterrrainassual
	--raptor_allterrain_swarmer_emp_t2_v1assualt raptor_allterrain_assault_basic_t2_v1 raptoraallterraina1 raptoraallterrain1c raptoraallterrain1b
	RAPTORALLTERRAINBIGHOVER = {
		crushstrength = CRUSH.HEAVY,
		footprint = 3,
		maxslope = SLOPE.MAXIMUM,
		maxwaterdepth = DEPTH.AMPHIBIOUS,
		maxwaterslope = SLOPE.EXTREME,
		speedmodclass = SPEED_CLASS.Hover,
		overrideunitwaterline = false,
	},
	-- raptor_allterrain_arty_basic_t4_v1 raptor_allterrain_arty_brood_t4_v1 raptorapexallterrainassualt raptorapexallterrainassualtb
	RAPTORALLTERRAINBIG2HOVER = {
		crushstrength = CRUSH.HEAVY,
		footprint = 4,
		maxslope = SLOPE.MAXIMUM,
		maxwaterdepth = DEPTH.AMPHIBIOUS,
		maxwaterslope = SLOPE.EXTREME,
		speedmodclass = SPEED_CLASS.Hover,
		overrideunitwaterline = false,
	},

	-- leghive legfhive armnanotc cornanotc cornanotcplat
	NANO = {
		crushstrength = CRUSH.NONE,
		footprint = 3,
		maxslope = SLOPE.MINIMUM,
		maxwaterdepth = DEPTH.NONE,
	},

	-- armcomboss corcomboss
	SCAVCOMMANDERBOT = {
		crushstrength = CRUSH.LARGE,
		depthmodparams = depthModCommanders,
		footprint = 8,
		maxslope = SLOPE.MAXIMUM,
		maxwaterdepth = DEPTH.MAXIMUM,
		maxwaterslope = SLOPE.MAXIMUM,
	},
	-- scavmist  scavmistxl scavmisstxxl
	SCAVMIST = {
		badwaterslope = SLOPE.MAXIMUM,
		maxslope = SLOPE.MAXIMUM,
		crushstrength = CRUSH.NONE,
		footprint = 2,
		maxwaterslope = SLOPE.MAXIMUM,
		speedmodclass = SPEED_CLASS.Hover,
	},

	-- armpwt4 corakt4 armmeatball armassimilator armlunchbox
	EPICBOT = {
		crushstrength = CRUSH.MASSIVE,
		depthmod = 0,
		footprint = 4,
		maxslope = SLOPE.DIFFICULT,
		maxwaterdepth = DEPTH.MAXIMUM,
		maxwaterslope = SLOPE.EXTREME,
		speedmodclass = SPEED_CLASS.KBot,
	},
	-- armmygalomorph
	EPICBOT5 = {
		crushstrength = CRUSH.MASSIVE,
		depthmod = 0,
		footprint = 5,
		maxslope = SLOPE.DIFFICULT,
		maxwaterdepth = DEPTH.MAX_SHALLOW,
		maxwaterslope = SLOPE.EXTREME,
		speedmodclass = SPEED_CLASS.KBot,
	},
	-- corgolt4 armrattet4
	EPICVEH = {
		crushstrength = CRUSH.MASSIVE,
		depthmod = 0,
		footprint = 5,
		maxslope = SLOPE.DIFFICULT,
		slopemod = SLOPE_MOD.MODERATE,
		maxwaterdepth = DEPTH.MAXIMUM,
		maxwaterslope = SLOPE.EXTREME,
		speedmodclass = SPEED_CLASS.Tank,
	},
	-- corslrpc armdecadet3 armptt2 armpshipt3
	EPICSHIP = {
		crushstrength = CRUSH.MASSIVE,
		footprint = 5,
		maxslope = SLOPE.MAXIMUM,
		minwaterdepth = DEPTH.SUBMERGED,
		maxwaterdepth = DEPTH.MAXIMUM,
		maxwaterslope = SLOPE.MAXIMUM,
		speedmodclass = SPEED_CLASS.Ship,
	},
	-- armvadert4 armsptkt4 corkargenetht4
	EPICALLTERRAIN = {
		crushstrength = CRUSH.MASSIVE,
		depthmod = 0,
		footprint = 5,
		maxslope = SLOPE.MAXIMUM,
		maxwaterdepth = DEPTH.MAXIMUM,
		maxwaterslope = SLOPE.MAXIMUM,
		speedmodclass = SPEED_CLASS.KBot,
	},
	-- armserpt3
	EPICSUBMARINE = {
		footprint = 5,
		minwaterdepth = DEPTH.SUBMERGED,
		maxwaterdepth = DEPTH.MAXIMUM,
		crushstrength = CRUSH.MASSIVE,
		submarine = true,
		speedmodclass = SPEED_CLASS.Ship,
	},
}

--------------------------------------------------------------------------------
-- Final processing / array format
--------------------------------------------------------------------------------

---@class MoveDefCreate
---@field name string
---@field heatmapping boolean
---@field allowrawmovement boolean
---@field allowterraincollisions boolean
---@field footprintx integer
---@field footprintz integer
---@field crushstrength integer mass equivalence for crushing and collisions, in `[0, 1e6)`
---@field maxslope number? slope in degrees, in `[0, 90]`
---@field slopemod number? unitless, derived, in `[4, 4000]`
---@field minwaterdepth integer? in `[-1e6, 1e6]`
---@field maxwaterdepth integer? in `[0, 1e6]`
---@field maxwaterslope integer? slope in degrees, in `[0, 90]`; does nothing
---@field depthmod number?
---@field depthmodparams table?
---@field speedmodclass integer?

---@param moveDef MoveDefCreate
local function setMaxSlope(moveDef)
	if moveDef.maxslope then
		if type(moveDef.name) == "string" and moveDef.name:find("BOT") then
			moveDef.slopemod = SLOPE_MOD.MINIMUM
		end
		---`maxSlope` is multiplied by 1.5 at load, so 60 degrees is its actual "maximum",
		-- so has default value 15 * 1.5 = 22.5 for hovers and 90 for bots/vehicles/ships.
		moveDef.maxslope = moveDef.maxslope / 1.5
	end
end

-- Skip other moveDef validation for special names that ignore the footprint requirement.
local validName = { "^COMMANDER", "^NANO$", "^EPIC", "^RAPTOR", "^SCAV" }

---@param moveDef MoveDefCreate
local function validate(moveDef)
	local name = moveDef.name
	if type(name) ~= "string" then
		return false
	elseif table.any(validName, function(v)
		return name:match(v) ~= nil
	end) then
		return true
	elseif name:match("%d+$") == tostring(moveDef.footprintx) then
		return true
	else
		return false
	end
end

local movedefs = {} ---@type MoveDefCreate[]

for moveName, moveData in pairs(moveDatas) do
	---@type MoveDefCreate
	local moveDef = {
		name = moveName,
		crushstrength = moveData.crushstrength,
		footprintx = moveData.footprint,
		footprintz = moveData.footprint,
		allowrawmovement = true,
		allowterraincollisions = false,
		heatmapping = true,
		--
		depthmod = moveData.depthmod,
		depthmodparams = moveData.depthmodparams,
		maxslope = moveData.maxslope,
		maxwaterdepth = moveData.maxwaterdepth,
		maxwaterslope = moveData.maxwaterslope,
		minwaterdepth = moveData.minwaterdepth,
		slopemod = moveData.slopemod,
		speedmodclass = moveData.speedmodclass,
		submarine = moveData.submarine,
		overrideunitwaterline = moveData.overrideunitwaterline,
	}

	setMaxSlope(moveDef)

	if validate(moveDef) then
		movedefs[#movedefs + 1] = moveDef
	end
end

return movedefs
