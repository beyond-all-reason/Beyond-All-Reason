local layout = VFS.Include("luaui/Include/hud_layout.lua")
local previousLayout = layout.CLASSIC

local function getMinimapBounds()
	local minimap = WG.minimap ---@type { getHudBounds: function?, getScreenBounds: function? }?
	if minimap then
		local getBounds = minimap.getHudBounds or minimap.getScreenBounds ---@type (fun(): number?, number?, number?, number?)?
		if getBounds then
			return getBounds()
		end
	end
end

local function skip()
	local width, height = Spring.GetViewGeometry()
	return width < 64 or height < 64
end

local function setup()
	previousLayout = Spring.GetConfigInt(layout.CONFIG_KEY, layout.CLASSIC)
end

local function cleanup()
	Spring.SetConfigInt(layout.CONFIG_KEY, previousLayout)
end

local function test()
	local viewWidth, viewHeight = Spring.GetViewGeometry()
	Spring.SetConfigInt(layout.CONFIG_KEY, layout.CLASSIC)
	Test.waitUntil(function()
		return select(4, getMinimapBounds()) == viewHeight
	end, 30)
	local classicOrderX, classicOrderY, orderWidth, orderHeight = WG.ordermenu.getPosition()
	local classicInfoLeft, classicInfoBottom, classicInfoRight, classicInfoTop = WG.info.getRect()

	Spring.SetConfigInt(layout.CONFIG_KEY, layout.ALTERNATIVE)
	Test.waitUntil(function()
		local left, bottom, right, top = getMinimapBounds()
		return left == 0 and bottom == 0 and right > left and top > bottom and top < viewHeight
	end, 30)
	local alternativeOrderX, alternativeOrderY, alternativeWidth, alternativeHeight = WG.ordermenu.getPosition()
	assert(math.abs(alternativeOrderX - (1 - classicOrderX - orderWidth)) < 0.00001)
	assert(alternativeOrderY == classicOrderY and alternativeWidth == orderWidth and alternativeHeight == orderHeight)

	local left, bottom, right, top = WG.info.getRect()
	assert(math.abs(left - (viewWidth - classicInfoRight)) < 1)
	assert(math.abs(right - (viewWidth - classicInfoLeft)) < 1)
	assert(bottom == classicInfoBottom and top == classicInfoTop)

	Spring.SetConfigInt(layout.CONFIG_KEY, layout.CLASSIC)
	Test.waitUntil(function()
		return select(4, getMinimapBounds()) == viewHeight
	end, 30)
end

return { skip = skip, setup = setup, test = test, cleanup = cleanup }
