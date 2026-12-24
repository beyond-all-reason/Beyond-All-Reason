local OverlapLines = require("common/overlap_lines")

local RANGE = 150

describe("overlap_lines", function()
	it("makes a line only for a neighbor whose circle overlaps", function()
		local neighbors = { { x = 301, z = 0 }, { x = 0, z = 0 }, { x = 200, z = 0 } }
		local lines = OverlapLines.getOverlapLines(0, 0, neighbors, RANGE)
		assert.equal(1, #lines)
		assert.equal(neighbors[3], lines[1].neighbor)
	end)

	it("tells which points lie past the line", function()
		local lines = OverlapLines.getOverlapLines(0, 0, { { x = 200, z = 0 } }, RANGE)
		assert.is_false(OverlapLines.isPointPastLines(50, 0, 0, 0, lines))
		assert.is_true(OverlapLines.isPointPastLines(150, 0, 0, 0, lines))
	end)

	it("has no point past a missing or empty list", function()
		assert.is_false(OverlapLines.isPointPastLines(150, 0, 0, 0, nil))
		assert.is_false(OverlapLines.isPointPastLines(150, 0, 0, 0, {}))
	end)

	it("draws the whole circle without lines", function()
		assert.equal(128, #OverlapLines.getDrawingSegments({}, 0, 0, RANGE))
	end)

	it("cuts the circle at the line", function()
		local lines = OverlapLines.getOverlapLines(0, 0, { { x = 200, z = 0 } }, RANGE)
		local segments = OverlapLines.getDrawingSegments(lines, 0, 0, RANGE)
		assert.is_true(#segments > 1 and #segments < 128)
		for _, segment in ipairs(segments) do
			assert.is_true((segment.p1.x + segment.p2.x) / 2 <= 100.01)
		end
	end)
end)
