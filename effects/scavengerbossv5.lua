local TRAIL_SCALE = 3

local SCALED_KEYS =
	{ "size", "sizegrowth", "particlesize", "particlesizespread", "length", "particlespeed", "particlespeedspread" }

local function scaleValue(value, factor)
	if type(value) == "number" then
		return value * factor
	end
	if type(value) == "string" and value:match("^[%d%.%sr%-]+$") then
		return (value:gsub("%d+%.?%d*", function(n)
			return tostring((tonumber(n) or 0) * factor)
		end))
	end
	return value
end

local function scaled(def, factor)
	---@type table
	local copy = table.copy(def)
	for _, emitter in pairs(copy) do
		local props = type(emitter) == "table" and emitter.properties
		if props then
			for _, key in ipairs(SCALED_KEYS) do
				if props[key] ~= nil then
					props[key] = scaleValue(props[key], factor)
				end
			end
			if props.ttl ~= nil then
				props.ttl = scaleValue(props.ttl, 1 + (factor - 1) * 0.5)
			end
		end
	end
	return copy
end

local BLAST_SCALE = 0.85
local BLAST_KEYS = { "particlesize", "particlespeed", "particlespeedspread", "size", "sizegrowth" }

local function scaledBlast(def, factor)
	---@type table
	local copy = table.copy(def)
	for _, emitter in pairs(copy) do
		local props = type(emitter) == "table" and emitter.properties
		if props then
			for _, key in ipairs(BLAST_KEYS) do
				if type(props[key]) == "number" then
					props[key] = props[key] * factor
				end
			end
			if type(props.ttl) == "number" then
				props.ttl = math.floor(props.ttl * (1 + (factor - 1) * 0.5))
			end
		end
	end
	return copy
end

local RAIL_FLASH = {
	brightflare = 0.35,
	brightflareslow = 0.6,
	brightflareslowair = 0.6,
	airflash_anim = 0.6,
	groundflash_white = 0.5,
	groundflash_large = 0.6,
}

local function dimmed(def, factors)
	---@type table
	local copy = table.copy(def)
	for name, factor in pairs(factors) do
		local props = copy[name] and copy[name].properties
		if props and type(props.size) == "number" then
			props.size = math.floor(props.size * factor)
		end
	end
	return copy
end

local cannons = VFS.Include("effects/cannons.lua")
local nukes = VFS.Include("effects/nukes.lua")
local shells = VFS.Include("effects/genericshellexplosion.lua")
local STREAM_HIT_SCALE, STREAM_TURBO_HIT_SCALE = 1.5, 2.25
local RAIN_HIT_SCALE = 1.5
local BLAST_LOOK_STEP = 10
local FIRE_ZONE_SIZE, FIRE_ZONE_SECONDS = 1330, 13.5
local FIRE_ZONE_GLOW = "0.6 0.15 1 0.3"
local FIRE_ZONE_PULSE_SECONDS, FIRE_ZONE_PULSE_START = 2, 0.05
local STAR_ARM_SIZE, STAR_ARM_FRAMES = 1200, 9
local STAR_LOCK_SECONDS, STAR_LOCK_GLOW_STEPS = 7.5, 12
-- each sheet tile holds the arm at 480 of 512 pixels so the next tile's tip does not bleed in
local STAR_FLOW_ANIM, STAR_FLOW_TILE_FILL = "4,4,58", 480 / 512

local effects = {
	["scavbossrail-trail"] = scaled(cannons["railgun-epic"], TRAIL_SCALE),
	scavbossrailhit = dimmed(nukes.newnukecor, RAIL_FLASH),
	scavbossstreamhit = scaledBlast(shells["genericshellexplosion-huge"], STREAM_HIT_SCALE),
	scavbossstreamhitturbo = scaledBlast(shells["genericshellexplosion-huge-bomb"], STREAM_TURBO_HIT_SCALE),
	scavbossrainhit = scaledBlast(shells["genericshellexplosion-large-bomb"], RAIN_HIT_SCALE),
}

for look = BLAST_LOOK_STEP, 100, BLAST_LOOK_STEP do
	local scale = BLAST_SCALE * look / 100
	local blast = scaledBlast(nukes.newnukehuge, scale)
	blast.nukefloor.properties.explosiongenerator = "custom:scavbossblastfloor" .. look
	effects["scavbossblast" .. look] = blast
	effects["scavbossblastfloor" .. look] = scaledBlast(nukes["newnukehuge-floor"], scale)
end

effects.scavbossstararm = {
	arm = {
		class = [[CSimpleGroundFlash]],
		count = 1,
		air = true,
		ground = true,
		water = true,
		properties = {
			alwaysvisible = true,
			colormap = [[0.8 0.3 1 0.01   0.8 0.3 1 1   0.8 0.3 1 1   0.8 0.3 1 0.01]],
			rotParams = [[0, 0, 0 d1]],
			size = STAR_ARM_SIZE,
			sizegrowth = 0,
			ttl = STAR_ARM_FRAMES,
			texture = [[scavbossstararm]],
		},
	},
}

effects.scavbossstarlock = {
	arm = {
		class = [[CSimpleGroundFlash]],
		count = 1,
		air = true,
		ground = true,
		water = true,
		properties = {
			alwaysvisible = true,
			animParams = STAR_FLOW_ANIM,
			colormap = string.rep("0.8 0.3 1 1   ", STAR_LOCK_GLOW_STEPS) .. "0.8 0.3 1 0.01",
			rotParams = [[0, 0, 0 d1]],
			size = STAR_ARM_SIZE / STAR_FLOW_TILE_FILL,
			sizegrowth = 0,
			ttl = STAR_LOCK_SECONDS * 30,
			texture = [[scavbossstarflow]],
		},
	},
}

local fireZoneColors = { "0.6 0.15 1 0.01" }
for _ = 1, FIRE_ZONE_SECONDS * 2 - 1 do
	fireZoneColors[#fireZoneColors + 1] = FIRE_ZONE_GLOW
end
fireZoneColors[#fireZoneColors + 1] = "0.6 0.15 1 0.01"

effects.scavbossfirezone = {
	zone = {
		class = [[CSimpleGroundFlash]],
		count = 1,
		air = true,
		ground = true,
		water = true,
		properties = {
			alwaysvisible = true,
			colormap = table.concat(fireZoneColors, "   "),
			rotParams = [[0, 0, 0 d1]],
			size = FIRE_ZONE_SIZE,
			sizegrowth = 0,
			ttl = FIRE_ZONE_SECONDS * 30,
			texture = [[scavbossfirezone]],
		},
	},
}

effects.scavbossfirezonepulse = {
	pulse = {
		class = [[CSimpleGroundFlash]],
		count = 1,
		air = true,
		ground = true,
		water = true,
		properties = {
			alwaysvisible = true,
			colormap = [[0.6 0.15 1 0.7   0.6 0.15 1 0.6   0.6 0.15 1 0.45   0.6 0.15 1 0.01]],
			rotParams = [[0, 0, 0 d1]],
			size = FIRE_ZONE_SIZE * FIRE_ZONE_PULSE_START,
			sizegrowth = FIRE_ZONE_SIZE * (1 - FIRE_ZONE_PULSE_START) / (FIRE_ZONE_PULSE_SECONDS * 30),
			ttl = FIRE_ZONE_PULSE_SECONDS * 30,
			texture = [[scavbossfirezone]],
		},
	},
}

local BURN_CLOUD_CLEAR = "0 0 0 0.01"
local BURN_CLOUD_PEAK, BURN_CLOUD_LOW = "0.13 0.02 0.27 0.60", "0.08 0.012 0.16 0.36"
local BURN_CLOUD_BODY =
	table.concat({ BURN_CLOUD_CLEAR, BURN_CLOUD_LOW, BURN_CLOUD_PEAK, BURN_CLOUD_LOW, BURN_CLOUD_CLEAR }, "   ")
local BURN_CLOUD_WISP = BURN_CLOUD_CLEAR .. "   0.5 0.15 0.9 0.05   0.25 0.06 0.5 0.03   " .. BURN_CLOUD_CLEAR

-- every size is multiplied by the damage the puff is spawned with
local BURN_CLOUD_SCALED_RANGE = "d1 y0 %d r%d x0"

local function burnCloudPuff(puff)
	local spread = BURN_CLOUD_SCALED_RANGE:format(-puff.spread, puff.spread * 2)
	local lift = BURN_CLOUD_SCALED_RANGE:format(puff.lift[1], puff.lift[2])
	return {
		usedefaultexplosions = false,
		puff = {
			air = true,
			class = [[CSimpleParticleSystem]],
			count = 1,
			ground = true,
			water = true,
			underwater = true,
			properties = {
				airdrag = 0.97,
				colormap = puff.colormap,
				directional = false,
				emitrot = puff.emitrot,
				emitrotspread = puff.emitrotspread,
				emitvector = puff.emitvector or [[0, 1, 0]],
				gravity = puff.gravity or [[-0.01 r0.02, 0.01 r0.01, -0.01 r0.02]],
				numparticles = 1,
				particlelife = puff.life,
				particlelifespread = puff.lifeSpread,
				particlesize = "d" .. puff.size,
				particlesizespread = "d" .. puff.sizeSpread,
				particlespeed = "d" .. puff.speed,
				particlespeedspread = "d" .. puff.speedSpread,
				pos = spread .. ", " .. lift .. ", " .. spread,
				rotParams = [[-25 r50, 0, -180 r360]],
				sizegrowth = "d" .. puff.sizeGrowth,
				sizemod = 1,
				texture = puff.texture,
				alwaysvisible = true,
			},
		},
	}
end

effects.scavbossburncloudbody = burnCloudPuff({
	spread = 60,
	lift = { 15, 50 },
	colormap = BURN_CLOUD_BODY,
	texture = [[smoke_puff]],
	size = 120,
	sizeSpread = 100,
	sizeGrowth = 0.8,
	life = 50,
	lifeSpread = 30,
	speed = 0.5,
	speedSpread = 2.0,
	emitrot = 90,
	emitrotspread = 15,
})

effects.scavbossburncloudbank = burnCloudPuff({
	colormap = BURN_CLOUD_BODY,
	texture = [[fogdirty]],
	size = 190,
	sizeSpread = 90,
	sizeGrowth = 0.5,
	life = 65,
	lifeSpread = 30,
	speed = 0.2,
	speedSpread = 0.8,
	emitrot = 90,
	emitrotspread = 10,
	spread = 80,
	lift = { 10, 30 },
})

effects.scavbossburncloudedge = burnCloudPuff({
	spread = 60,
	lift = { 15, 50 },
	colormap = BURN_CLOUD_BODY,
	texture = [[smoke_puff2]],
	size = 150,
	sizeSpread = 90,
	sizeGrowth = 1.1,
	life = 45,
	lifeSpread = 25,
	speed = 1.2,
	speedSpread = 1.6,
	emitvector = [[dir]],
	emitrot = 0,
	emitrotspread = 35,
})

effects.scavbossburncloudwisp = burnCloudPuff({
	spread = 60,
	lift = { 15, 50 },
	colormap = BURN_CLOUD_WISP,
	texture = [[smoke_puff]],
	size = 45,
	sizeSpread = 45,
	sizeGrowth = 0.6,
	life = 35,
	lifeSpread = 25,
	speed = 2,
	speedSpread = 3,
	emitrot = 0,
	emitrotspread = 25,
	gravity = [[-0.01 r0.02, 0.03 r0.02, -0.01 r0.02]],
})

return effects
