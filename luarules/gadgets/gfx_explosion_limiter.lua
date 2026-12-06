local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Explosion CEG Limiter",
		desc = "Skips large explosion CEGs that are too dense to prevent GPU driver crashes",
		author = "efrec",
		date = "2026-12-04",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

if not gadgetHandler:IsSyncedCode() then
	return
end

local areaOfEffectMinimum = 450 -- the radius, half of the unitdef files' values
local spacingFrames = 5 -- choose a generously-low value to forget an explosion

local areaOfEffect = {}
local explosionGenerators = {} -- some weapons are using explosion lights way larger than their areas of effect
for weaponDefID, weaponDef in pairs(WeaponDefs) do
	if weaponDef.damageAreaOfEffect >= areaOfEffectMinimum then
		areaOfEffect[weaponDefID] = weaponDef.damageAreaOfEffect
		local explosionGenerator = weaponDef.customParams.explosiongenerator
		if explosionGenerator then
			explosionGenerators[string.lower(explosionGenerator)] = true
		end
	end
end
for weaponDefID, weaponDef in pairs(WeaponDefs) do
	local explosionGenerator = weaponDef.customParams.explosiongenerator
	if explosionGenerator ~= nil and explosionGenerators[string.lower(explosionGenerator)] then
		areaOfEffect[weaponDefID] = weaponDef.damageAreaOfEffect
	end
end

local shownFrame, shownX, shownZ, shownRadius = {}, {}, {}, {} -- all on the same index
local shownFirst, shownLast = 1, 0
local gameFrame = -1

local function hasNearExplosion(x, z, radius)
	for i = shownFirst, shownLast do
		local dx, dz = shownX[i] - x, shownZ[i] - z
		local spacing = (radius + shownRadius[i]) / 3
		if dx * dx + dz * dz < spacing * spacing then
			return true
		end
	end
	return false
end

function gadget:GameFrame(frame)
	while shownFirst <= shownLast and shownFrame[shownFirst] + spacingFrames < frame do
		shownX[shownFirst], shownZ[shownFirst], shownFrame[shownFirst] = nil, nil, nil
		shownRadius[shownFirst] = nil
		shownFirst = shownFirst + 1
	end
	if shownFirst > shownLast then
		shownFirst, shownLast = 1, 0
	end
	gameFrame = frame
end

function gadget:Explosion(weaponDefID, px, py, pz)
	local radius = areaOfEffect[weaponDefID]
	if radius == nil then
		return true
	end
	if hasNearExplosion(px, pz, radius) then
		return true
	end
	shownLast = shownLast + 1
	shownX[shownLast], shownZ[shownLast], shownFrame[shownLast] = px, pz, gameFrame
	shownRadius[shownLast] = radius
	return false
end

function gadget:Initialize()
	for weaponDefID in pairs(areaOfEffect) do
		gadgetHandler:RegisterExplosion(weaponDefID)
	end
end
