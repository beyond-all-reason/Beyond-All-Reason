local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Projectile Effects",
		desc = "Unifies projectile effect CEG spawning",
		version = "1",
		author = "Beherith, Floris, Bluestone",
		date = "2023.11.13",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

--- This gadget replaces: -----
-- luarules\gadgets\fx_depthcharge_splash.lua
-- luarules\gadgets\fx_missile_smoke.lua
-- luarules\gadgets\fx_missile_starburst_liftoff.lua
-- luarules\gadgets\fx_submissile_splash.lua -- which was off anyway
-- Also, it should check whether water is even possibly present on the map, and not even check for those

if not gadgetHandler:IsSyncedCode() then
	return false
end

local GetProjectilePosition = Spring.GetProjectilePosition
local GetProjectileDirection = Spring.GetProjectileDirection
local GetProjectileTimeToLive = Spring.GetProjectileTimeToLive
local GetGroundHeight = Spring.GetGroundHeight
local GetGameFrame = Spring.GetGameFrame
local SpawnCEG = Spring.SpawnCEG
local mathMax = math.max

-- Helpful debug wrapper:
-- SpawnCEG = function(ceg,x,y,z,dx,dy,dz) Spring.Echo(ceg,x,y,z); Spring.SpawnCEG(ceg,x,y,z,dx,dy,dz) end

local gameFrame = 0
local mapHasWater = true

-----------------------------------------------------------------------------------------
local depthCharges = {} --Depthcharges that are above the surface still
local depthChargeWeapons = {} -- initialized conditionally on mapHasWater

-----------------------------------------------------------------------------------------

local missileIDtoProjType = {}
local missileIDtoLifeEnd = {}

-- Scavenger weapons use "-purple" variants of the missile trails: the tag without the suffix, and the suffix
local function splitTrailTag(cegTag)
	local baseTag = string.match(cegTag, "^(.*)%-purple$")
	if baseTag then
		return baseTag, "-purple"
	end
	return cegTag, ""
end

-- cegTag -> smoke once the engine has burnt out
---@type table<string, string?>
local burnoutSmokes = {
	missiletrailsmall = "missiletrailsmall-simple-smoke",
	["missiletrailsmall-simple"] = "missiletrailsmall-simple-smoke",
	["missiletrailsmall-red"] = "missiletrailsmall-red-smoke",
	missiletrailmedium = "missiletrailmedium-smoke",
	["missiletrailmedium-red"] = "missiletrailmedium-smoke",
	missiletraillarge = "missiletraillarge-smoke",
	["missiletraillarge-red"] = "missiletraillarge-smoke",
	missiletrailtiny = "missiletrailtiny-smoke",
	missiletrailaa = "missiletrailaa-smoke",
}

local missileWeapons = {}
for weaponID, weaponDef in pairs(WeaponDefs) do
	if weaponDef.type == "MissileLauncher" and weaponDef.cegTag then
		local trailTag, variant = splitTrailTag(weaponDef.cegTag)
		local smoke = burnoutSmokes[trailTag]
		if smoke then
			missileWeapons[weaponID] = smoke .. variant
		end
	end
end

-----------------------------------------------------------------------------------------
local starbursts = {}
local starburstWeapons = {} -- {wDID = {startHeight, cegName, nofueltime, maxtime,  }}

for weaponID, weaponDef in pairs(WeaponDefs) do
	if weaponDef.type == "StarburstLauncher" and weaponDef.cegTag then
		local trailTag, variant = splitTrailTag(weaponDef.cegTag)
		if trailTag == "missiletrailsmall-starburst" then
			starburstWeapons[weaponDef.id] = {
				0,
				"missiletrailsmall-starburst-vertical" .. variant,
				((weaponDef.uptime + 0.1) * 30),
				((weaponDef.uptime + 0.6) * 30),
				"missilegroundsmall-liftoff",
				60,
				90,
				"missilegroundsmall-liftoff-fire" .. variant,
				25,
				45,
			}
		elseif trailTag == "missiletrailmedium-starburst" then
			starburstWeapons[weaponDef.id] = {
				0,
				"missiletrailmedium-starburst-vertical" .. variant,
				((weaponDef.uptime + 0.1) * 30),
				((weaponDef.uptime + 0.6) * 30),
				"missilegroundmedium-liftoff",
				40,
				60,
				"missilegroundmedium-liftoff-fire" .. variant,
				30,
				40,
			}
		elseif trailTag == "missiletrail-juno" then
			starburstWeapons[weaponDef.id] = {
				0,
				"missiletrail-juno-starburst" .. variant,
				((weaponDef.uptime + 0.1) * 30),
				((weaponDef.uptime + 0.6) * 30),
				"missilegroundlarge-liftoff",
				80,
				120,
				"missilegroundlarge-liftoff-fire" .. variant,
				40,
				80,
			}
		elseif trailTag == "antimissiletrail" then
			starburstWeapons[weaponDef.id] = {
				0,
				"antimissiletrail-starburst" .. variant,
				((weaponDef.uptime + 0.1) * 30),
				((weaponDef.uptime + 0.6) * 30),
				"missilegroundlarge-liftoff",
				80,
				120,
				"missilegroundlarge-liftoff-fire" .. variant,
				40,
				80,
			}
		elseif trailTag == "cruisemissiletrail-emp" then
			starburstWeapons[weaponDef.id] = {
				0,
				"cruisemissiletrail-starburst" .. variant,
				((weaponDef.uptime + 0.1) * 30),
				((weaponDef.uptime + 0.6) * 30),
				"missilegroundlarge-liftoff",
				90,
				166,
				"missilegroundlarge-liftoff-fire" .. variant,
				55,
				120,
			}
		elseif trailTag == "cruisemissiletrail-tacnuke" then
			starburstWeapons[weaponDef.id] = {
				15,
				"cruisemissiletrail-starburst" .. variant,
				((weaponDef.uptime + 0.1) * 30),
				((weaponDef.uptime + 0.6) * 30),
				"missilegroundlarge-liftoff",
				90,
				166,
				"missilegroundlarge-liftoff-fire" .. variant,
				55,
				120,
			}
		elseif trailTag == "NUKETRAIL" then
			starburstWeapons[weaponDef.id] = {
				0,
				"nuketrail-starburst" .. variant,
				((weaponDef.uptime + 0.1) * 30),
				((weaponDef.uptime + 0.6) * 30),
				"missilegroundhuge-liftoff",
				120,
				180,
				"missilegroundhuge-liftoff-fire" .. variant,
				60,
				150,
			}
		end
	end
end

-----------------------------------------------------------------------------------------
local allWatchedWeaponDefIDs = {}
local allWatchedProjectileIDs = {}

local waterIsLava = Spring.GetModOptions().map_waterislava

function gadget:Initialize()
	local minheight, _ = Spring.GetGroundExtremes()
	if minheight > 100 then
		mapHasWater = false
	end
	if mapHasWater then
		for weaponID, weaponDef in pairs(WeaponDefs) do
			if weaponDef.type == "TorpedoLauncher" then
				if
					weaponDef.visuals.modelName == "objects3d/torpedo.s3o"
					or weaponDef.visuals.modelName == "objects3d/cordepthcharge.s3o"
					or weaponDef.visuals.modelName == "objects3d/torpedo.3do"
					or weaponDef.visuals.modelName == "objects3d/depthcharge.3do"
				then
					depthChargeWeapons[weaponID] = waterIsLava and "lavasplash-torpedo" or "splash-torpedo"
				elseif
					weaponDef.visuals.modelName == "objects3d/coradvtorpedo.s3o"
					or weaponDef.visuals.modelName == "objects3d/Advtorpedo.3do"
				then
					depthChargeWeapons[weaponID] = waterIsLava and "lavasplash-tiny" or "splash-tiny"
				else
					depthChargeWeapons[weaponID] = waterIsLava and "lavasplash-torpedo" or "splash-torpedo"
				end
			end
		end
		for wDID, _ in pairs(depthChargeWeapons) do
			gadgetHandler:RegisterProjectile(wDID)
			allWatchedWeaponDefIDs[wDID] = "depthCharge"
		end
	end

	for wDID, _ in pairs(missileWeapons) do
		gadgetHandler:RegisterProjectile(wDID)
		allWatchedWeaponDefIDs[wDID] = "missile"
		--Spring.Echo("Watching for missile",WeaponDefs[wDID].name, wDID)
	end

	for wDID, _ in pairs(starburstWeapons) do
		gadgetHandler:RegisterProjectile(wDID)
		allWatchedWeaponDefIDs[wDID] = "starburst"
	end

	if not next(allWatchedWeaponDefIDs) then
		gadgetHandler:RemoveCallIn("ProjectileCreated")
		gadgetHandler:RemoveCallIn("ProjectileDestroyed")
	end
end

function gadget:ProjectileCreated(proID, proOwnerID, weaponDefID) --pre-opt mean 3.7 us
	--Spring.Echo("gadget:ProjectileCreated",proID, proOwnerID, weaponDefID)
	local watchedWeaponType = allWatchedWeaponDefIDs[weaponDefID]
	allWatchedProjectileIDs[proID] = watchedWeaponType
	if mapHasWater and watchedWeaponType == "depthCharge" then
		local _, y, _ = GetProjectilePosition(proID)
		if y > 0 then
			depthCharges[proID] = depthChargeWeapons[weaponDefID]
		end
	elseif watchedWeaponType == "missile" then
		missileIDtoProjType[proID] = missileWeapons[weaponDefID]
		missileIDtoLifeEnd[proID] = gameFrame - 4 + GetProjectileTimeToLive(proID)
	elseif watchedWeaponType == "starburst" then
		local x, y, z = GetProjectilePosition(proID)
		local groundHeight = mathMax(GetGroundHeight(x, z), 0)
		local gf = GetGameFrame()
		local wData = starburstWeapons[weaponDefID]
		local respawnUpTime = GG.VerticalizeUptimeFrames
		if respawnUpTime ~= nil then
			gf = gf + respawnUpTime - WeaponDefs[weaponDefID].uptime * Game.gameSpeed
		end
		starbursts[proID] = {
			groundHeight + wData[1],
			wData[2],
			gf + wData[3],
			gf + wData[4],

			wData[5],
			groundHeight + wData[6],
			groundHeight + wData[7],

			wData[8],
			groundHeight + wData[9],
			groundHeight + wData[10],
		}
	end
end

function gadget:ProjectileDestroyed(proID) --pre-opt mean 14 us
	local watchedWeaponType = allWatchedProjectileIDs[proID]
	if watchedWeaponType then
		allWatchedProjectileIDs[proID] = nil
		if mapHasWater and watchedWeaponType == "depthCharge" then
			depthCharges[proID] = nil
		elseif watchedWeaponType == "missile" then
			missileIDtoProjType[proID] = nil
			missileIDtoLifeEnd[proID] = nil
		elseif watchedWeaponType == "starburst" then
			starbursts[proID] = nil
		end
	end
end

function gadget:GameFrame(gf)
	gameFrame = gf
	if mapHasWater then
		local removeDepth
		local removeDepthCount = 0
		for proID, CEG in pairs(depthCharges) do
			local x, y, z = GetProjectilePosition(proID)
			if y then
				if y < 0 then
					SpawnCEG(CEG, x, 0, z)
					if not removeDepth then
						removeDepth = {}
					end
					removeDepthCount = removeDepthCount + 1
					removeDepth[removeDepthCount] = proID
				end
			else
				if not removeDepth then
					removeDepth = {}
				end
				removeDepthCount = removeDepthCount + 1
				removeDepth[removeDepthCount] = proID
			end
		end
		for i = 1, removeDepthCount do
			local proID = removeDepth[i]
			depthCharges[proID] = nil
			allWatchedProjectileIDs[proID] = nil
		end
	end

	local removeMissile
	local removeMissileCount = 0
	for proID, missile in pairs(missileIDtoProjType) do
		if gf > missileIDtoLifeEnd[proID] then
			local x, y, z = GetProjectilePosition(proID)
			if y and y > 0 then
				local dirX, dirY, dirZ = GetProjectileDirection(proID)
				SpawnCEG(missile, x, y, z, dirX, dirY, dirZ)
			else
				if not removeMissile then
					removeMissile = {}
				end
				removeMissileCount = removeMissileCount + 1
				removeMissile[removeMissileCount] = proID
			end
		end
	end
	for i = 1, removeMissileCount do
		local proID = removeMissile[i]
		missileIDtoProjType[proID] = nil
		missileIDtoLifeEnd[proID] = nil
		allWatchedProjectileIDs[proID] = nil
	end

	local removeStarburst
	local removeStarburstCount = 0
	for proID, missile in pairs(starbursts) do
		if gf <= missile[4] then
			local x, y, z = GetProjectilePosition(proID)
			if y and y > 0 then
				local dirX, dirY, dirZ = GetProjectileDirection(proID)
				if gf <= missile[3] or gf % 2 == 1 then
					-- add extra missiletrail
					SpawnCEG(missile[2], x, y, z, dirX, dirY, dirZ)
					if y <= missile[6] or (y <= missile[7] and gf % 2 == 1) then
						-- add ground dust
						SpawnCEG(missile[5], x, missile[1], z, dirX, dirY, dirZ)
					end
					if y <= missile[9] or (y <= missile[10] and gf % 2 == 1) then
						--add ground fire
						SpawnCEG(missile[8], x, missile[1], z, dirX, dirY, dirZ)
					end
				end
			else
				if not removeStarburst then
					removeStarburst = {}
				end
				removeStarburstCount = removeStarburstCount + 1
				removeStarburst[removeStarburstCount] = proID
			end
		else
			if not removeStarburst then
				removeStarburst = {}
			end
			removeStarburstCount = removeStarburstCount + 1
			removeStarburst[removeStarburstCount] = proID
		end
	end
	for i = 1, removeStarburstCount do
		local proID = removeStarburst[i]
		starbursts[proID] = nil
		allWatchedProjectileIDs[proID] = nil
	end
end
