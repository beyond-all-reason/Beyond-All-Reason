local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Don't target flyover nukes",
		desc = "Antinukes can target flyover nukes, this gadget ensures that they don't.",
		author = "Beherith",
		date = "2023.11.09",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

if not gadgetHandler:IsSyncedCode() then
	return false --	no unsynced code
end

-- To avoid computing coverage range as an envelope, the terminal stage is defined this way.
local TERMINAL_INTERCEPT_SECONDS = 5.0

-- Localize and pre-compute things
local math_sqrt = math.sqrt
local spGetGameFrame = Spring.GetGameFrame
local spGetUnitDefID = Spring.GetUnitDefID
local spGetProjectileTarget = Spring.GetProjectileTarget
local spGetUnitPosition = Spring.GetUnitPosition
local spGetFeaturePosition = Spring.GetFeaturePosition
local spGetProjectilePosition = Spring.GetProjectilePosition
local spGetProjectileVelocity = Spring.GetProjectileVelocity
local spGetCOBScriptID = Spring.GetCOBScriptID
local spCallCOBScript = Spring.CallCOBScript

local unitTargetType = string.byte("u")
local featureTargetType = string.byte("f")
local groundTargetType = string.byte("g")
local projectileTargetType = string.byte("p")
local terminalInterceptFrames = TERMINAL_INTERCEPT_SECONDS * Game.gameSpeed

local interceptorUnitDefWeapCovSqr = {} ---@type table<number, number?>
local framesUntilDeployedScriptIDs = {} ---@type table<number, integer|false>

local sweepFramesToTarget = {} ---@type table<ProjectileID, number?>
local sweepFramesToDeploy = {} ---@type table<number, number?>
local sweepFrame = -1

local function getLaunchFrames(unitID, weaponNum, hash)
	local scriptID = framesUntilDeployedScriptIDs[hash]
	if scriptID == nil then
		scriptID = spGetCOBScriptID(unitID, "GetFramesUntilDeployedWeapon" .. weaponNum) or false
		framesUntilDeployedScriptIDs[hash] = scriptID
	end
	if not scriptID then
		return terminalInterceptFrames
	end
	local unitWeaponHash = 100000 * weaponNum + unitID
	local framesUntilDeployed = sweepFramesToDeploy[unitWeaponHash]
	if not framesUntilDeployed then
		local _
		_, framesUntilDeployed = spCallCOBScript(unitID, scriptID, 1, 0)
		sweepFramesToDeploy[unitWeaponHash] = framesUntilDeployed
	end
	return terminalInterceptFrames + framesUntilDeployed
end

function gadget:AllowWeaponInterceptTarget(interceptorUnitID, interceptorWeaponID, targetProjectileID)
	--interceptorWeaponID is actually weaponNum, e.g.: gadget:AllowWeaponInterceptTarget(24871, 1, 6540)
	--old method using the below method hammered cache hard:
	--local coverageRange = WeaponDefs[UnitDefs[Spring.GetUnitDefID(interceptorUnitID)].weapons[interceptorWeaponID].weaponDef].coverageRange
	local hash = 100000 * interceptorWeaponID + spGetUnitDefID(interceptorUnitID)

	local frame = spGetGameFrame()
	if frame ~= sweepFrame then
		sweepFrame = frame
		sweepFramesToTarget = {}
		sweepFramesToDeploy = {}
	end
	local framesToTarget = sweepFramesToTarget[targetProjectileID]
	if
		framesToTarget
		and framesToTarget > terminalInterceptFrames
		and framesToTarget > getLaunchFrames(interceptorUnitID, interceptorWeaponID, hash)
	then
		return false
	end

	local targetType, targetID = spGetProjectileTarget(targetProjectileID)
	if targetType == nil then
		return false
	end

	local targetX, targetY, targetZ
	if targetType == unitTargetType then -- unit
		targetX, targetY, targetZ = spGetUnitPosition(targetID)
	elseif targetType == featureTargetType then -- feature
		targetX, targetY, targetZ = spGetFeaturePosition(targetID)
	elseif targetType == projectileTargetType then --PROJECTILE
		targetX, targetY, targetZ = spGetProjectilePosition(targetID)
	elseif targetType == groundTargetType then -- ground
		targetX, targetZ = targetID[1], targetID[3]
	end
	---@cast targetX number
	---@cast targetY number?
	---@cast targetZ number

	if not framesToTarget then
		local projectileX, _, projectileZ = spGetProjectilePosition(targetProjectileID) ---@as number, number, number
		local _, _, _, speed = spGetProjectileVelocity(targetProjectileID)
		local dx, dz = projectileX - targetX, projectileZ - targetZ
		framesToTarget = math_sqrt(dx * dx + dz * dz) / speed
		sweepFramesToTarget[targetProjectileID] = framesToTarget
		if
			framesToTarget > terminalInterceptFrames
			and framesToTarget > getLaunchFrames(interceptorUnitID, interceptorWeaponID, hash)
		then
			return false
		end
	end

	local interceptorX, _, interceptorZ = spGetUnitPosition(interceptorUnitID) ---@as number, number, number
	local dx, dz = interceptorX - targetX, interceptorZ - targetZ
	return dx * dx + dz * dz < interceptorUnitDefWeapCovSqr[hash]
end

function gadget:Initialize()
	for unitDefID, unitDef in pairs(UnitDefs) do
		local weapons = unitDef.weapons
		for weaponNum = 1, #weapons do
			local WeaponDefID = weapons[weaponNum].weaponDef
			local WeaponDef = WeaponDefs[WeaponDefID] ---@as table
			if WeaponDef.coverageRange and WeaponDef.coverageRange > 0 then
				interceptorUnitDefWeapCovSqr[100000 * weaponNum + unitDefID] = WeaponDef.coverageRange
					* WeaponDef.coverageRange
			end
			if WeaponDef.interceptor > 0 and WeaponDef.coverageRange then
				gadgetHandler:RegisterWeaponTarget(WeaponDefID)
			end
		end
	end
end
