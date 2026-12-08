local HudLayout = VFS.Include("luaui/Include/hud_layout.lua")

describe("alternative HUD layout", function()
	it("places the minimap above its timeline at the bottom edge", function()
		assert.are.equal(18, HudLayout.minimapBottom(768, 224, 18, true))
		assert.are.equal(544, HudLayout.minimapBottom(768, 224, 18, false))
		assert.are.equal(0, HudLayout.minimapBottom(768, 224, 0, true))
	end)

	it("mirrors an overflowing menu without shrinking its grid", function()
		assert.are.equal(-17, HudLayout.mirroredLeft(1366, 780, 603))
		assert.are.equal(780, HudLayout.mirroredLeft(1366, -17, 603))
	end)

	it("mirrors the marked classic panels around the viewport midpoint", function()
		for _, layout in ipairs({
			{
				vsx = 1366,
				minimapRight = 246,
				buildWidth = 290,
				infoWidth = 290,
				orderWidth = 290,
				groupsWidth = 125,
				idleBuildersWidth = 350,
				gap = 8,
			},
			{
				vsx = 1920,
				minimapRight = 360,
				buildWidth = 408,
				infoWidth = 408,
				orderWidth = 408,
				groupsWidth = 160,
				idleBuildersWidth = 500,
				gap = 12,
			},
		}) do
			local classicOrderLeft = layout.orderWidth + layout.gap
			local classicGroupsLeft = classicOrderLeft + layout.orderWidth + layout.gap
			local buildLeft = HudLayout.mirroredLeft(layout.vsx, 0, layout.buildWidth)
			local infoLeft = HudLayout.mirroredLeft(layout.vsx, 0, layout.infoWidth)
			local orderLeft = HudLayout.mirroredLeft(layout.vsx, classicOrderLeft, layout.orderWidth)
			local groupsLeft = HudLayout.mirroredLeft(layout.vsx, classicGroupsLeft, layout.groupsWidth)
			local classicIdleBuildersLeft = classicGroupsLeft + layout.groupsWidth + layout.gap
			local idleBuildersLeft =
				HudLayout.mirroredLeft(layout.vsx, classicIdleBuildersLeft, layout.idleBuildersWidth)

			assert.are.equal(layout.vsx - layout.buildWidth, buildLeft)
			assert.are.equal(layout.vsx - layout.infoWidth, infoLeft)
			assert.are.equal(layout.vsx - classicOrderLeft - layout.orderWidth, orderLeft)
			assert.are.equal(layout.vsx - classicGroupsLeft - layout.groupsWidth, groupsLeft)
			assert.are.equal(layout.vsx - classicIdleBuildersLeft - layout.idleBuildersWidth, idleBuildersLeft)
			assert.is_true(groupsLeft >= layout.minimapRight + layout.gap)
			assert.is_true(groupsLeft + layout.groupsWidth + layout.gap <= orderLeft)
			assert.is_true(idleBuildersLeft >= layout.minimapRight + layout.gap)
			assert.is_true(idleBuildersLeft + layout.idleBuildersWidth + layout.gap <= groupsLeft)
		end
	end)

	it("scales a unit-stats panel to the available space above the build menu", function()
		local scale = HudLayout.fitScale(475, 465, 500, 429)

		assert.is_true(scale < 1)
		assert.is_true(475 * scale <= 500 + 0.001)
		assert.is_true(465 * scale <= 429 + 0.001)
		assert.are.equal(1, HudLayout.fitScale(400, 200, 500, 300))
	end)

	it("stacks the music and game-info panels at the top-right without a player list", function()
		local musicBottom = HudLayout.topRightFallbackBottom(768, 22, 2, 1)
		local musicTop = musicBottom + 22
		local gameInfoTop = musicTop + 22
		local hiddenMusicBottom = HudLayout.topRightFallbackBottom(768, 22, 1, 1)

		assert.are.equal(724, musicBottom)
		assert.are.equal(746, musicTop)
		assert.are.equal(768, gameInfoTop)
		assert.are.equal(768, hiddenMusicBottom + 22)
	end)

	it("reserves the bottom controls and top panels from the player-list viewport", function()
		local bottom, height = HudLayout.playerListViewport(1080, 900, 151, 22, 66, 1, 8, 8)

		assert.are.equal(189, bottom)
		assert.are.equal(817, height)
	end)

	it("never returns a negative player-list height when the UI cannot fit", function()
		local bottom, height = HudLayout.playerListViewport(300, 900, 180, 22, 120, 1.4, 8, 8)

		assert.is_true(bottom > 0)
		assert.are.equal(0, height)
	end)

	it("keeps only rows intersecting the scrolled viewport", function()
		local rows, offsets = HudLayout.visibleRows(
			{ "above", "first", "second", "third", "below" },
			{ 0, 10, 30, 50, 80 },
			25,
			30,
			20
		)

		assert.are.same({ "first", "second", "third" }, rows)
		assert.are.same({ -15, 5, 25 }, offsets)
	end)
end)
