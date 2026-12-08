local HudLayout = {}

HudLayout.CONFIG_KEY = "UILayoutMode"
HudLayout.CLASSIC = 0
HudLayout.ALTERNATIVE = 1

function HudLayout.isAlternative()
	return Spring.GetConfigInt(HudLayout.CONFIG_KEY, HudLayout.CLASSIC) == HudLayout.ALTERNATIVE
end

function HudLayout.minimapBottom(viewHeight, mapHeight, stripHeight, alternative)
	return alternative and stripHeight or viewHeight - mapHeight
end

function HudLayout.minimapRight()
	if WG.minimap and WG.minimap.getHeight() > 0 then
		local getBounds = WG.minimap.getHudBounds or WG.minimap.getScreenBounds ---@type (fun(): number?, number?, number?, number?)?
		if getBounds then
			return select(3, getBounds()) or 0
		end
	end
	return 0
end

function HudLayout.mirroredLeft(vsx, classicLeft, panelWidth)
	return vsx - classicLeft - panelWidth
end

function HudLayout.fitScale(panelWidth, panelHeight, availableWidth, availableHeight)
	if panelWidth <= 0 or panelHeight <= 0 then
		return 1
	end

	return math.max(0, math.min(1, availableWidth / panelWidth, availableHeight / panelHeight))
end

function HudLayout.topRightFallbackBottom(vsy, panelHeight, panelCount, widgetScale)
	return vsy - (panelHeight * panelCount * widgetScale)
end

function HudLayout.playerListViewport(
	vsy,
	contentHeight,
	bottomHeight,
	controlsHeight,
	topPanelsHeight,
	widgetScale,
	padding,
	gap
)
	local bottomLimit = bottomHeight + controlsHeight + padding + gap
	local topLimit = vsy - topPanelsHeight - padding
	local availableHeight = math.max(0, (topLimit - bottomLimit) / widgetScale)
	local height = math.min(contentHeight, availableHeight)

	return topLimit - (height * widgetScale), height
end

function HudLayout.visibleRows(rows, offsets, scrollOffset, viewportHeight, overscan)
	local visibleRows = {}
	local visibleOffsets = {} ---@type number[]
	local firstOffset = scrollOffset - overscan
	local lastOffset = scrollOffset + viewportHeight + overscan

	for index, offset in ipairs(offsets) do
		if offset >= firstOffset and offset <= lastOffset then
			visibleRows[#visibleRows + 1] = rows[index]
			visibleOffsets[#visibleOffsets + 1] = offset - scrollOffset
		end
	end

	return visibleRows, visibleOffsets
end

return HudLayout
